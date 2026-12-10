defmodule KvStore.Server do
  @moduledoc """
  A GenServer that owns the key-value data in an ETS table.

  Writes go through the process mailbox, so they are serialized and the
  server stays the single writer. The table is `:protected`: any process
  may read it, but only the server may change it. When the server is
  registered under a name, the table gets the same name and `read/2`
  looks keys up directly, without messaging the server. Use the functions
  in `KvStore` rather than calling this module directly.
  """

  use GenServer

  @doc """
  Starts the server. Pass `name: nil` for an unnamed process (handy in
  tests); by default it registers as `KvStore.Server`.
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

  @impl true
  def init(opts) do
    {:ok, new_table(opts[:table_name])}
  end

  @impl true
  def handle_call({:get, key}, _from, table) do
    {:reply, lookup(table, key), table}
  end

  def handle_call({:put, key, value}, _from, table) do
    true = :ets.insert(table, {key, value})
    {:reply, :ok, table}
  end

  def handle_call({:delete, key}, _from, table) do
    true = :ets.delete(table, key)
    {:reply, :ok, table}
  end

  # Only a plain atom name can double as an ETS table name; nil and
  # {:via, ...} or {:global, ...} names get an unnamed table.
  defp new_table(name) when is_atom(name) and not is_nil(name),
    do: :ets.new(name, [:set, :protected, :named_table, read_concurrency: true])

  defp new_table(_name), do: :ets.new(__MODULE__, [:set, :protected, read_concurrency: true])

  defp lookup(table, key) do
    case :ets.lookup(table, key) do
      [{_key, value}] -> {:ok, value}
      [] -> :error
    end
  end
end
