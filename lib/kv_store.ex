defmodule KvStore do
  @moduledoc """
  Public API for the key-value store.

  Each function takes an optional `server` (a pid or registered name) and
  defaults to the store started by the application, `KvStore.Server`.
  Keys and values can be any Elixir term.
  """

  @server KvStore.Server

  @doc """
  Returns `{:ok, value}` for a stored key, or `:error` if it is missing
  or has expired.

      iex> KvStore.put(:greeting, "hello")
      :ok
      iex> KvStore.get(:greeting)
      {:ok, "hello"}
      iex> KvStore.get(:missing)
      :error
  """
  def get(server \\ @server, key), do: KvStore.Server.read(server, key)

  @doc "Stores `value` under `key` with no expiry, replacing any previous value."
  def put(server \\ @server, key, value), do: put(server, key, value, [])

  @doc """
  Stores `value` under `key` with options, replacing any previous value
  and expiry.

  Options:

    * `:ttl` - time to live in milliseconds, a positive integer, or
      `:infinity` (the default). Once it passes, `get/2` returns `:error`.

      iex> KvStore.put(KvStore.Server, :session, "abc", ttl: 60_000)
      :ok
      iex> KvStore.get(:session)
      {:ok, "abc"}
  """
  def put(server, key, value, opts) do
    ttl = Keyword.get(opts, :ttl, :infinity)

    unless ttl == :infinity or (is_integer(ttl) and ttl > 0) do
      raise ArgumentError,
            "expected :ttl to be a positive integer or :infinity, got: #{inspect(ttl)}"
    end

    GenServer.call(server, {:put, key, value, ttl})
  end

  @doc "Removes `key`. Deleting a missing key is not an error."
  def delete(server \\ @server, key), do: GenServer.call(server, {:delete, key})

  @doc """
  Saves the store to its `:snapshot_path` now. Returns `{:ok, count}`
  with the number of keys written, or `{:error, :no_snapshot_path}` if the
  store was started without one.
  """
  def snapshot(server \\ @server), do: GenServer.call(server, :snapshot)
end
