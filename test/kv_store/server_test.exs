defmodule KvStore.ServerTest do
  use ExUnit.Case, async: true

  setup do
    server = start_supervised!({KvStore.Server, name: nil})
    %{server: server}
  end

  test "get returns :error for a missing key", %{server: server} do
    assert KvStore.get(server, "nope") == :error
  end

  test "put then get returns the value", %{server: server} do
    assert KvStore.put(server, "a", 1) == :ok
    assert KvStore.get(server, "a") == {:ok, 1}
  end

  test "put overwrites an existing value", %{server: server} do
    :ok = KvStore.put(server, "a", 1)
    :ok = KvStore.put(server, "a", 2)
    assert KvStore.get(server, "a") == {:ok, 2}
  end

  test "stores any term as key or value, including nil", %{server: server} do
    :ok = KvStore.put(server, {:user, 42}, %{name: "Ada"})
    :ok = KvStore.put(server, :empty, nil)
    assert KvStore.get(server, {:user, 42}) == {:ok, %{name: "Ada"}}
    assert KvStore.get(server, :empty) == {:ok, nil}
  end

  test "delete removes a key and is idempotent", %{server: server} do
    :ok = KvStore.put(server, "a", 1)
    assert KvStore.delete(server, "a") == :ok
    assert KvStore.get(server, "a") == :error
    assert KvStore.delete(server, "a") == :ok
  end

  test "separate servers keep separate data", %{server: server} do
    other = start_supervised!({KvStore.Server, name: nil}, id: :other)
    :ok = KvStore.put(server, "a", 1)
    assert KvStore.get(other, "a") == :error
  end
end
