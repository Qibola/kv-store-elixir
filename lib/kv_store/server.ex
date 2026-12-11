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

  @default_sweep_interval 1_000

  @doc """
  Starts the server. Pass `name: nil` for an unnamed process (handy in
  tests); by default it registers as `KvStore.Server`.

  `:sweep_interval` sets how often, in milliseconds, expired keys are
  deleted from the table (default #{@default_sweep_interval}).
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
    schedule_sweep(interval)
    {:ok, %{table: new_table(opts[:table_name]), sweep_interval: interval}}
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

  @impl true
  def handle_info(:sweep, state) do
    sweep(state.table)
    schedule_sweep(state.sweep_interval)
    {:noreply, state}
  end

  # Only a plain atom name can double as an ETS table name; nil and
  # {:via, ...} or {:global, ...} names get an unnamed table.
  defp new_table(name) when is_atom(name) and not is_nil(name),
    do: :ets.new(name, [:set, :protected, :named_table, read_concurrency: true])

  defp new_table(_name), do: :ets.new(__MODULE__, [:set, :protected, read_concurrency: true])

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
end
