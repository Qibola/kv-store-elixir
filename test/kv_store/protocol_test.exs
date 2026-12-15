defmodule KvStore.ProtocolTest do
  use ExUnit.Case, async: true
  doctest KvStore.Protocol

  alias KvStore.Protocol

  test "parses each command" do
    assert Protocol.parse("PING\r\n") == {:ok, :ping}
    assert Protocol.parse("GET k\n") == {:ok, {:get, "k"}}
    assert Protocol.parse("PUT k v") == {:ok, {:put, "k", "v", :infinity}}
    assert Protocol.parse("PUTEX k 100 v w") == {:ok, {:put, "k", "v w", 100}}
    assert Protocol.parse("Delete k") == {:ok, {:delete, "k"}}
  end

  test "rejects malformed requests" do
    assert Protocol.parse("") == {:error, "empty command"}
    assert Protocol.parse("PING extra") == {:error, "usage: PING"}
    assert Protocol.parse("GET a b") == {:error, "usage: GET <key>"}
    assert Protocol.parse("PUT k") == {:error, "usage: PUT <key> <value>"}
    assert Protocol.parse("PUT k ") == {:error, "usage: PUT <key> <value>"}
    assert Protocol.parse("PUTEX k 0 v") == {:error, "usage: PUTEX <key> <ttl_ms> <value>"}
    assert Protocol.parse("PUTEX k 5x v") == {:error, "usage: PUTEX <key> <ttl_ms> <value>"}
    assert Protocol.parse("NOPE") == {:error, "unknown command NOPE"}
  end
end
