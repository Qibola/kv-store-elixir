defmodule KvStore.EtsReadsTest do
  use ExUnit.Case, async: true

  # Each test gets its own named server; the name doubles as the ETS table.
  setup context do
    name = :"kv_#{context.test}"
    pid = start_supervised!({KvStore.Server, name: name})
    %{name: name, pid: pid}
  end

  test "a named server gets an ETS table with the same name", %{name: name, pid: pid} do
    assert :ets.info(name, :owner) == pid
    assert :ets.info(name, :protection) == :protected
  end

  test "reads by name skip the server's mailbox", %{name: name, pid: pid} do
    :ok = KvStore.put(name, "a", 1)

    # A suspended GenServer cannot answer calls, so a successful read
    # proves the lookup ran in this test process.
    :ok = :sys.suspend(pid)
    assert KvStore.get(name, "a") == {:ok, 1}
    assert KvStore.get(name, "missing") == :error
    :ok = :sys.resume(pid)
  end

  test "a write is visible to the next read", %{name: name} do
    :ok = KvStore.put(name, "a", 1)
    assert KvStore.get(name, "a") == {:ok, 1}
    :ok = KvStore.delete(name, "a")
    assert KvStore.get(name, "a") == :error
  end

  test "other processes cannot write the table directly", %{name: name} do
    assert_raise ArgumentError, fn -> :ets.insert(name, {"a", 1}) end
  end

  test "reads by pid still work through the server", %{name: name, pid: pid} do
    :ok = KvStore.put(name, "a", 1)
    assert KvStore.get(pid, "a") == {:ok, 1}
  end
end
