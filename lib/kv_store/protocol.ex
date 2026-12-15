defmodule KvStore.Protocol do
  @moduledoc """
  The line-based text protocol spoken by `KvStore.TcpServer`.

  Each request is one line, and each gets one reply line:

      PING                       -> PONG
      GET <key>                  -> VALUE <value> | NOT_FOUND
      PUT <key> <value>          -> OK
      PUTEX <key> <ttl_ms> <value> -> OK
      DELETE <key>               -> OK

  Command words are case-insensitive. Keys cannot contain spaces; a value
  is the rest of the line, so it may. Keys and values arrive as strings.
  Anything else gets `ERROR <reason>`.

  Parsing (`parse/1`) is pure, so it can be tested without a socket;
  `handle_line/2` parses a line, runs it against a store and builds the
  reply.
  """

  @type command ::
          :ping
          | {:get, String.t()}
          | {:put, String.t(), String.t(), pos_integer() | :infinity}
          | {:delete, String.t()}

  @doc """
  Parses one request line (with or without its line ending).

      iex> KvStore.Protocol.parse("PUT greeting hello world\\r\\n")
      {:ok, {:put, "greeting", "hello world", :infinity}}
      iex> KvStore.Protocol.parse("putex session 5000 abc")
      {:ok, {:put, "session", "abc", 5000}}
      iex> KvStore.Protocol.parse("GET")
      {:error, "usage: GET <key>"}
  """
  @spec parse(String.t()) :: {:ok, command()} | {:error, String.t()}
  def parse(line) do
    line = String.trim_trailing(line, "\n") |> String.trim_trailing("\r")

    case String.split(line, " ", parts: 2) do
      [word | rest] -> parse_command(String.upcase(word), List.first(rest, ""))
    end
  end

  defp parse_command("PING", ""), do: {:ok, :ping}
  defp parse_command("PING", _args), do: {:error, "usage: PING"}

  defp parse_command("GET", args) do
    case split_key(args, 1) do
      [key] -> {:ok, {:get, key}}
      _ -> {:error, "usage: GET <key>"}
    end
  end

  defp parse_command("PUT", args) do
    case split_key(args, 2) do
      [key, value] -> {:ok, {:put, key, value, :infinity}}
      _ -> {:error, "usage: PUT <key> <value>"}
    end
  end

  defp parse_command("PUTEX", args) do
    with [key, ttl, value] <- split_key(args, 3),
         {ttl, ""} when ttl > 0 <- Integer.parse(ttl) do
      {:ok, {:put, key, value, ttl}}
    else
      _ -> {:error, "usage: PUTEX <key> <ttl_ms> <value>"}
    end
  end

  defp parse_command("DELETE", args) do
    case split_key(args, 1) do
      [key] -> {:ok, {:delete, key}}
      _ -> {:error, "usage: DELETE <key>"}
    end
  end

  defp parse_command("", _args), do: {:error, "empty command"}
  defp parse_command(word, _args), do: {:error, "unknown command #{word}"}

  # Splits into exactly `count` non-empty parts. A value (the last part of
  # PUT and PUTEX) may hold spaces; a lone key may not.
  defp split_key(args, 1) do
    if args != "" and not String.contains?(args, " "), do: [args], else: :invalid
  end

  defp split_key(args, count) do
    parts = String.split(args, " ", parts: count)
    if length(parts) == count and "" not in parts, do: parts, else: :invalid
  end

  @doc """
  Parses `line`, runs it against `store` and returns the reply line,
  ending in `\\r\\n`.
  """
  @spec handle_line(String.t(), GenServer.server()) :: String.t()
  def handle_line(line, store) do
    reply =
      case parse(line) do
        {:ok, command} -> run(command, store)
        {:error, reason} -> "ERROR " <> reason
      end

    reply <> "\r\n"
  end

  defp run(:ping, _store), do: "PONG"

  defp run({:get, key}, store) do
    case KvStore.get(store, key) do
      {:ok, value} -> "VALUE " <> to_text(value)
      :error -> "NOT_FOUND"
    end
  end

  defp run({:put, key, value, ttl}, store) do
    :ok = KvStore.put(store, key, value, ttl: ttl)
    "OK"
  end

  defp run({:delete, key}, store) do
    :ok = KvStore.delete(store, key)
    "OK"
  end

  # Values put from Elixir can be any term; send those as inspect output
  # so one reply never spans several lines.
  defp to_text(value) when is_binary(value) do
    if String.contains?(value, ["\r", "\n"]), do: inspect(value), else: value
  end

  defp to_text(value), do: inspect(value)
end
