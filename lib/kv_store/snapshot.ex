defmodule KvStore.Snapshot do
  @moduledoc """
  Saves a store's ETS table to disk and loads it back.

  Expiry times in the table are monotonic milliseconds, which mean nothing
  after the VM restarts. A snapshot therefore stores each key's
  *remaining* time to live instead, and loading turns it back into a
  deadline on the new clock. Keys that have already expired are left out
  of the file, and keys whose time runs out between save and load are
  skipped when loading.

  The file is the store's rows in `:erlang.term_to_binary/1` format. It is
  written to a temporary file first and then renamed over the old one, so
  a crash mid-write never leaves a half-written snapshot behind. Only load
  snapshots you wrote yourself: decoding can create atoms.
  """

  @version 1

  @doc """
  Writes every live row of `table` to `path`, creating its directory if
  needed. Returns `{:ok, count}` with the number of keys saved.
  """
  @spec save(:ets.table(), Path.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def save(table, path) do
    now = now()

    rows =
      for {key, value, expires_at} <- :ets.tab2list(table),
          ttl = remaining(expires_at, now),
          ttl != :expired,
          do: {key, value, ttl}

    tmp = path <> ".tmp"
    binary = :erlang.term_to_binary({:kv_store_snapshot, @version, rows})

    with :ok <- File.mkdir_p(Path.dirname(path)),
         :ok <- File.write(tmp, binary),
         :ok <- File.rename(tmp, path) do
      {:ok, length(rows)}
    end
  end

  @doc """
  Inserts the rows saved at `path` into `table`. A missing file is not an
  error: it loads nothing. Returns `{:ok, count}` with the number of keys
  loaded, or `{:error, reason}` if the file can't be read or isn't a
  snapshot.
  """
  @spec load(:ets.table(), Path.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def load(table, path) do
    with {:ok, binary} <- File.read(path),
         {:ok, rows} <- decode(binary) do
      now = now()

      rows =
        for {key, value, ttl} <- rows, ttl == :infinity or ttl > 0 do
          {key, value, deadline(ttl, now)}
        end

      true = :ets.insert(table, rows)
      {:ok, length(rows)}
    else
      {:error, :enoent} -> {:ok, 0}
      error -> error
    end
  end

  defp decode(binary) do
    case :erlang.binary_to_term(binary) do
      {:kv_store_snapshot, @version, rows} when is_list(rows) -> {:ok, rows}
      _ -> {:error, :invalid_snapshot}
    end
  rescue
    ArgumentError -> {:error, :invalid_snapshot}
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp remaining(:infinity, _now), do: :infinity
  defp remaining(expires_at, now) when expires_at > now, do: expires_at - now
  defp remaining(_expires_at, _now), do: :expired

  defp deadline(:infinity, _now), do: :infinity
  defp deadline(ttl, now), do: now + ttl
end
