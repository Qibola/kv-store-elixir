defmodule KvStore.ExpiryTest do
  use ExUnit.Case, async: true

  # The timer sweep is turned off so each test decides when to sweep.
  setup context do
    name = :"kv_#{context.test}"
    pid = start_supervised!({KvStore.Server, name: name, sweep_interval: :infinity})
    %{name: name, pid: pid}
  end

  # Waits past a short TTL. 1 ms TTLs with a 5 ms wait keep the suite fast.
  defp let_expire, do: Process.sleep(5)

  test "a key with a long ttl is readable", %{name: name} do
    :ok = KvStore.put(name, "a", 1, ttl: 60_000)
    assert KvStore.get(name, "a") == {:ok, 1}
  end

  test "a key is gone once its ttl passes, by name and by pid", %{name: name, pid: pid} do
    :ok = KvStore.put(name, "a", 1, ttl: 1)
    let_expire()
    assert KvStore.get(name, "a") == :error
    assert KvStore.get(pid, "a") == :error
  end

  test "keys without a ttl never expire", %{name: name} do
    :ok = KvStore.put(name, "a", 1)
    :ok = KvStore.put(name, "b", 2, ttl: :infinity)
    let_expire()
    assert KvStore.get(name, "a") == {:ok, 1}
    assert KvStore.get(name, "b") == {:ok, 2}
  end

  test "a new put replaces the old expiry", %{name: name} do
    :ok = KvStore.put(name, "a", 1, ttl: 1)
    :ok = KvStore.put(name, "a", 2)
    let_expire()
    assert KvStore.get(name, "a") == {:ok, 2}
  end

  test "a list value is stored as a value, not read as options", %{name: name} do
    :ok = KvStore.put(name, "a", ttl: 1)
    let_expire()
    assert KvStore.get(name, "a") == {:ok, [ttl: 1]}
  end

  test "the sweep deletes expired rows and keeps live ones", %{name: name, pid: pid} do
    :ok = KvStore.put(name, "old", 1, ttl: 1)
    :ok = KvStore.put(name, "fresh", 2, ttl: 60_000)
    :ok = KvStore.put(name, "forever", 3)
    let_expire()

    send(pid, :sweep)
    # A call after the message makes sure the sweep has run.
    :sys.get_state(pid)

    assert :ets.info(name, :size) == 2
    assert KvStore.get(name, "fresh") == {:ok, 2}
    assert KvStore.get(name, "forever") == {:ok, 3}
  end

  test "the server sweeps on its own timer" do
    pid =
      start_supervised!({KvStore.Server, name: :kv_timer_sweep, sweep_interval: 10}, id: :timer)

    :ok = KvStore.put(pid, "a", 1, ttl: 1)
    Process.sleep(50)
    assert :ets.info(:kv_timer_sweep, :size) == 0
  end

  test "rejects a ttl that is not a positive integer", %{name: name} do
    for bad <- [0, -5, 1.5, :soon] do
      assert_raise ArgumentError, fn -> KvStore.put(name, "a", 1, ttl: bad) end
    end
  end
end
