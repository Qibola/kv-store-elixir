defmodule KvStore.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        # The default store: its server and table are named KvStore.Server.
        KvStore.Store,
        # Runs one process per TCP client.
        {Task.Supervisor, name: KvStore.ConnectionSupervisor}
      ] ++ tcp_children(System.get_env("KV_STORE_PORT"))

    opts = [strategy: :one_for_one, name: KvStore.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # The TCP listener only starts when KV_STORE_PORT is set, so tests and
  # `iex -S mix` don't grab a port.
  defp tcp_children(nil), do: []

  defp tcp_children(port) do
    [{KvStore.TcpServer, port: String.to_integer(port), name: KvStore.TcpServer}]
  end
end
