defmodule KvStore do
  @moduledoc """
  Public API for the key-value store.

  Each function takes an optional `server` (a pid or registered name) and
  defaults to the store started by the application, `KvStore.Server`.
  Keys and values can be any Elixir term.
  """

  @server KvStore.Server

  @doc """
  Returns `{:ok, value}` for a stored key, or `:error` if it is missing.

      iex> KvStore.put(:greeting, "hello")
      :ok
      iex> KvStore.get(:greeting)
      {:ok, "hello"}
      iex> KvStore.get(:missing)
      :error
  """
  def get(server \\ @server, key), do: GenServer.call(server, {:get, key})

  @doc "Stores `value` under `key`, replacing any previous value."
  def put(server \\ @server, key, value), do: GenServer.call(server, {:put, key, value})

  @doc "Removes `key`. Deleting a missing key is not an error."
  def delete(server \\ @server, key), do: GenServer.call(server, {:delete, key})
end
