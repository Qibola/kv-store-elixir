defmodule KvStore.Server do
  @moduledoc """
  A GenServer that owns the key-value data in a plain map.

  Every read and write goes through the process mailbox, so calls are
  serialized and the server is the single source of truth. Use the
  functions in `KvStore` rather than calling this module directly.
  """

  use GenServer

  @doc """
  Starts the server. Pass `name: nil` for an unnamed process (handy in
  tests); by default it registers as `KvStore.Server`.
  """
  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    gen_opts = if name, do: [name: name], else: []
    GenServer.start_link(__MODULE__, opts, gen_opts)
  end

  @impl true
  def init(_opts), do: {:ok, %{}}

  @impl true
  def handle_call({:get, key}, _from, data) do
    # Map.fetch/2 already returns {:ok, value} or :error.
    {:reply, Map.fetch(data, key), data}
  end

  def handle_call({:put, key, value}, _from, data) do
    {:reply, :ok, Map.put(data, key, value)}
  end

  def handle_call({:delete, key}, _from, data) do
    {:reply, :ok, Map.delete(data, key)}
  end
end
