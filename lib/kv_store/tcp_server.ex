defmodule KvStore.TcpServer do
  @moduledoc """
  Serves a store over TCP using `KvStore.Protocol`.

  The server listens on 127.0.0.1 only, so the store is never reachable
  from other machines. One linked acceptor process waits for clients;
  each accepted client gets its own process under a `Task.Supervisor`, so
  a slow or crashing client never blocks the others or the listener.
  """

  use GenServer
  require Logger

  @doc """
  Starts the listener.

  Options:

    * `:port` - TCP port to listen on (required). `0` picks a free
      ephemeral port; read it back with `port/1`.
    * `:store` - the store to serve (default `KvStore.Server`).
    * `:task_supervisor` - where client processes run (default
      `KvStore.ConnectionSupervisor`, started by the application).
    * `:name` - registered name for this process (optional).
  """
  def start_link(opts) do
    gen_opts = Keyword.take(opts, [:name])
    GenServer.start_link(__MODULE__, opts, gen_opts)
  end

  @doc "Returns the port the server is listening on."
  def port(server), do: GenServer.call(server, :port)

  @impl true
  def init(opts) do
    port = Keyword.fetch!(opts, :port)
    store = Keyword.get(opts, :store, KvStore.Server)
    sup = Keyword.get(opts, :task_supervisor, KvStore.ConnectionSupervisor)

    listen_opts = [:binary, ip: {127, 0, 0, 1}, packet: :line, active: false, reuseaddr: true]

    case :gen_tcp.listen(port, listen_opts) do
      {:ok, socket} ->
        acceptor = spawn_link(fn -> accept_loop(socket, store, sup) end)
        {:ok, %{socket: socket, acceptor: acceptor}}

      {:error, reason} ->
        {:stop, {:listen_failed, reason}}
    end
  end

  @impl true
  def handle_call(:port, _from, state) do
    {:ok, port} = :inet.port(state.socket)
    {:reply, port, state}
  end

  # Runs in the acceptor process. If the listen socket closes (the server
  # stopped), accept fails and this process exits along with the server.
  defp accept_loop(socket, store, sup) do
    {:ok, client} = :gen_tcp.accept(socket)

    # The task waits for :go so it only reads once it owns the socket.
    task = fn ->
      receive do
        :go -> serve(client, store)
      end
    end

    case Task.Supervisor.start_child(sup, task) do
      {:ok, pid} ->
        :ok = :gen_tcp.controlling_process(client, pid)
        send(pid, :go)

      {:error, reason} ->
        :gen_tcp.close(client)
        Logger.warning("could not start client: #{inspect(reason)}")
    end

    accept_loop(socket, store, sup)
  end

  # Runs in a per-client task: one reply for each request line until the
  # client disconnects.
  defp serve(client, store) do
    case :gen_tcp.recv(client, 0) do
      {:ok, line} ->
        case :gen_tcp.send(client, KvStore.Protocol.handle_line(line, store)) do
          :ok -> serve(client, store)
          {:error, _closed} -> :gen_tcp.close(client)
        end

      {:error, _closed} ->
        :gen_tcp.close(client)
    end
  end
end
