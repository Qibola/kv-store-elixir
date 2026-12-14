defmodule KvStore.SupervisionTest do
  use ExUnit.Case, async: true

  setup context do
    name = :"kv_#{context.test}"
    start_supervised!({KvStore.Store, name: name, sweep_interval: :infinity})
    %{name: name, keeper: Module.concat(name, Keeper)}
  end

  # Kills a registered process and waits until its supervisor has
  # started a replacement under the same name. Returns the new pid.
  defp kill_and_await_restart(name) do
    old = Process.whereis(name)
    ref = Process.monitor(old)
    Process.exit(old, :kill)
    assert_receive {:DOWN, ^ref, :process, ^old, :killed}
    eventually(fn -> Process.whereis(name) not in [nil, old] end)
    Process.whereis(name)
  end

  defp eventually(check, tries \\ 100) do
    cond do
      check.() ->
        :ok

      tries == 0 ->
        flunk("condition never became true")

      true ->
        Process.sleep(5)
        eventually(check, tries - 1)
    end
  end

  test "a crashed server restarts with its data intact", %{name: name} do
    :ok = KvStore.put(name, "a", 1)
    :ok = KvStore.put(name, "b", 2, ttl: 60_000)

    new_pid = kill_and_await_restart(name)

    assert KvStore.get(name, "a") == {:ok, 1}
    assert KvStore.get(name, "b") == {:ok, 2}
    assert KvStore.get(new_pid, "a") == {:ok, 1}
    assert :ets.info(name, :owner) == new_pid
  end

  test "the restarted server accepts writes", %{name: name} do
    :ok = KvStore.put(name, "a", 1)
    kill_and_await_restart(name)

    :ok = KvStore.put(name, "a", 10)
    :ok = KvStore.delete(name, "missing")
    assert KvStore.get(name, "a") == {:ok, 10}
  end

  test "data survives repeated server crashes", %{name: name} do
    for n <- 1..3 do
      :ok = KvStore.put(name, n, n)
      kill_and_await_restart(name)
    end

    assert Enum.map(1..3, &KvStore.get(name, &1)) == [{:ok, 1}, {:ok, 2}, {:ok, 3}]
  end

  test "a crashed keeper restarts the store with an empty table", %{name: name, keeper: keeper} do
    :ok = KvStore.put(name, "a", 1)
    old_server = Process.whereis(name)

    kill_and_await_restart(keeper)
    eventually(fn -> Process.whereis(name) not in [nil, old_server] end)

    assert KvStore.get(name, "a") == :error
    :ok = KvStore.put(name, "a", 2)
    assert KvStore.get(name, "a") == {:ok, 2}
  end

  test "the application supervises the default store" do
    assert Process.whereis(KvStore.Server) in Enum.map(
             Supervisor.which_children(KvStore.Server.Supervisor),
             fn {_id, pid, _type, _mods} -> pid end
           )
  end
end
