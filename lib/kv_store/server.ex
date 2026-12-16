defmodule KvStore.Server do
  @moduledoc """
  A GenServer that owns the key-value data in an ETS table.

  Writes go through the process mailbox, so they are serialized and the
  server stays the single writer. The table is `:protected`: any process
  may read it, but only the server may change it. When the server is
  registered under a name, the table gets the same name and `read/2`
  looks keys up directly, without messaging the server. Use the functions
  in `KvStore` rather than calling this module directly.

  Each row is `{key, value, expires_at}`, where `expires_at` is a
  monotonic time in milliseconds or `:infinity`. Reads treat an expired
  row as missing, and the server deletes expired rows on a timer.
  """

  use GenServer

  require Logger

  @default_sweep_interval 1_000

  @doc """
  Starts the server. Pass `name: nil` for an unnamed process (handy in
  tests); by default it registers as `KvStore.Server`.

  `:sweep_interval` sets how often, in milliseconds, expired keys are
  deleted from the table (default #{@default_sweep_interval}).

  `:keeper` names a `KvStore.TableKeeper` to take the table from, so the
  data outlives this process. `KvStore.Store` sets it; without it the
  server creates its own table, which dies with the server.

  `:snapshot_path` names a file to save the table to (see
  `KvStore.Snapshot`). A server without a keeper loads it on start (with
  a keeper, the keeper loads it when it creates the table). The server
  saves it on `KvStore.snapshot/1`, on a clean shutdown, and every
  `:snapshot_interval` milliseconds if that is set (default `:infinity`,
  no timer).
  """
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    gen_opts = if name, do: [name: name], else: []
    GenServer.start_link(__MODULE__, Keyword.put(opts, :table_name, name), gen_opts)
  end

  @doc """
  Looks up `key`, returning `{:ok, value}` or `:error`.

  For a server registered under an atom name this reads the ETS table in
  the calling process. A pid has no table name to look up, so it falls
  back to asking the server, which reads the same table.
  """
  def read(server, key) when is_atom(server), do: lookup(server, key)
  def read(server, key), do: GenServer.call(server, {:get, key})

  defp now, do: System.monotonic_time(:millisecond)

  @impl true
  def init(opts) do
    interval = Keyword.get(opts, :sweep_interval, @default_sweep_interval)
    snapshot_path = opts[:snapshot_path]
    snapshot_interval = Keyword.get(opts, :snapshot_interval, :infinity)

    table_result =
      case opts[:keeper] do
        nil -> new_table(opts[:table_name]) |> load_snapshot(snapshot_path)
        keeper -> {:ok, KvStore.TableKeeper.claim(keeper)}
      end

    case table_result do
      {:ok, table} ->
        # Trap exits so a supervisor shutdown runs terminate/2 and saves.
        if snapshot_path, do: Process.flag(:trap_exit, true)
        schedule_sweep(interval)
        schedule_snapshot(snapshot_path && snapshot_interval)

        {:ok,
         %{
           table: table,
           sweep_interval: interval,
           snapshot_path: snapshot_path,
           snapshot_interval: snapshot_interval
         }}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @doc false
  # Loads a snapshot into a freshly created table. A snapshot that exists
  # but can't be read stops startup, rather than starting empty and later
  # overwriting it.
  def load_snapshot(table, nil), do: {:ok, table}

  def load_snapshot(table, path) do
    case KvStore.Snapshot.load(table, path) do
      {:ok, _count} -> {:ok, table}
      {:error, reason} -> {:error, {:snapshot_load_failed, path, reason}}
    end
  end

  @impl true
  def handle_call({:get, key}, _from, state) do
    {:reply, lookup(state.table, key), state}
  end

  def handle_call({:put, key, value, ttl}, _from, state) do
    true = :ets.insert(state.table, {key, value, expires_at(ttl)})
    {:reply, :ok, state}
  end

  def handle_call({:delete, key}, _from, state) do
    true = :ets.delete(state.table, key)
    {:reply, :ok, state}
  end

  def handle_call(:snapshot, _from, %{snapshot_path: nil} = state) do
    {:reply, {:error, :no_snapshot_path}, state}
  end

  def handle_call(:snapshot, _from, state) do
    {:reply, KvStore.Snapshot.save(state.table, state.snapshot_path), state}
  end

  @impl true
  def handle_info(:sweep, state) do
    sweep(state.table)
    schedule_sweep(state.sweep_interval)
    {:noreply, state}
  end

  def handle_info(:snapshot, state) do
    case KvStore.Snapshot.save(state.table, state.snapshot_path) do
      {:ok, _count} -> :ok
      {:error, reason} -> Logger.warning("kv_store snapshot failed: #{inspect(reason)}")
    end

    schedule_snapshot(state.snapshot_interval)
    {:noreply, state}
  end

  # Sent when the keeper hands over the table; ownership is already ours.
  def handle_info({:"ETS-TRANSFER", table, _from, :claimed}, %{table: table} = state),
    do: {:noreply, state}

  # Trapped exit from the supervisor (or another linked process): stop.
  def handle_info({:EXIT, _pid, reason}, state), do: {:stop, reason, state}

  # Saves a final snapshot on a clean stop. A crash skips it, since the
  # table survives in the keeper anyway.
  @impl true
  def terminate(reason, %{snapshot_path: path} = state) when is_binary(path) do
    if clean_exit?(reason), do: KvStore.Snapshot.save(state.table, path)
    :ok
  end

  def terminate(_reason, _state), do: :ok

  defp clean_exit?(reason), do: reason in [:normal, :shutdown] or match?({:shutdown, _}, reason)

  @doc false
  # Creates a store table. Only a plain atom name can double as an ETS
  # table name; nil and {:via, ...} or {:global, ...} names get an
  # unnamed table. `extra` adds ETS options, such as an heir.
  def new_table(name, extra \\ [])

  def new_table(name, extra) when is_atom(name) and not is_nil(name),
    do: :ets.new(name, [:set, :protected, :named_table, read_concurrency: true] ++ extra)

  def new_table(_name, extra),
    do: :ets.new(__MODULE__, [:set, :protected, read_concurrency: true] ++ extra)

  defp lookup(table, key) do
    case :ets.lookup(table, key) do
      [{_key, value, expires_at}] -> if live?(expires_at, now()), do: {:ok, value}, else: :error
      [] -> :error
    end
  end

  defp expires_at(:infinity), do: :infinity
  defp expires_at(ttl), do: now() + ttl

  # Integers sort before atoms in Erlang term order, so :infinity is
  # always later than any timestamp.
  defp live?(expires_at, now), do: expires_at > now

  # Deletes every row whose expires_at is a number not after now.
  defp sweep(table) do
    spec = [
      {{:_, :_, :"$1"}, [{:is_integer, :"$1"}, {:"=<", :"$1", now()}], [true]}
    ]

    :ets.select_delete(table, spec)
  end

  defp schedule_sweep(:infinity), do: :ok
  defp schedule_sweep(interval), do: Process.send_after(self(), :sweep, interval)

  defp schedule_snapshot(interval) when interval in [nil, :infinity], do: :ok
  defp schedule_snapshot(interval), do: Process.send_after(self(), :snapshot, interval)
end
