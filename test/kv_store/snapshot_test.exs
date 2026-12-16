defmodule KvStore.SnapshotTest do
  use ExUnit.Case, async: true

  alias KvStore.Snapshot

  # Each test gets its own empty directory under tmp/.
  @moduletag :tmp_dir

  defp new_table, do: :ets.new(:snapshot_test, [:set, :public])

  defp start_store(name, path, extra \\ []) do
    opts = [name: name, sweep_interval: :infinity, snapshot_path: path] ++ extra
    # Temporary, so a killed store stays down instead of restarting.
    start_supervised(Supervisor.child_spec({KvStore.Store, opts}, id: name, restart: :temporary))
  end

  describe "save/2 and load/2" do
    test "round-trip keys, values and remaining ttls", %{tmp_dir: dir} do
      path = Path.join(dir, "store.snapshot")
      now = System.monotonic_time(:millisecond)
      source = new_table()
      :ets.insert(source, [{"a", 1, :infinity}, {:b, %{x: [2]}, now + 60_000}])

      assert Snapshot.save(source, path) == {:ok, 2}

      target = new_table()
      assert Snapshot.load(target, path) == {:ok, 2}
      assert [{"a", 1, :infinity}] = :ets.lookup(target, "a")
      assert [{:b, %{x: [2]}, expires_at}] = :ets.lookup(target, :b)
      assert expires_at > now and expires_at <= System.monotonic_time(:millisecond) + 60_000
    end

    test "expired rows are not saved", %{tmp_dir: dir} do
      path = Path.join(dir, "store.snapshot")
      now = System.monotonic_time(:millisecond)
      source = new_table()
      :ets.insert(source, [{"live", 1, :infinity}, {"dead", 2, now - 1}])

      assert Snapshot.save(source, path) == {:ok, 1}
      target = new_table()
      assert Snapshot.load(target, path) == {:ok, 1}
      assert :ets.lookup(target, "dead") == []
    end

    test "saving replaces the file and leaves no temp file behind", %{tmp_dir: dir} do
      path = Path.join([dir, "nested", "store.snapshot"])
      table = new_table()
      :ets.insert(table, {"a", 1, :infinity})
      {:ok, 1} = Snapshot.save(table, path)
      :ets.delete(table, "a")
      {:ok, 0} = Snapshot.save(table, path)

      assert File.ls!(Path.dirname(path)) == ["store.snapshot"]
      assert Snapshot.load(new_table(), path) == {:ok, 0}
    end

    test "a missing file loads nothing", %{tmp_dir: dir} do
      assert Snapshot.load(new_table(), Path.join(dir, "nope")) == {:ok, 0}
    end

    test "a file that isn't a snapshot is an error", %{tmp_dir: dir} do
      garbage = Path.join(dir, "garbage")
      File.write!(garbage, "not a snapshot")
      other_term = Path.join(dir, "other_term")
      File.write!(other_term, :erlang.term_to_binary({:something, :else}))

      assert Snapshot.load(new_table(), garbage) == {:error, :invalid_snapshot}
      assert Snapshot.load(new_table(), other_term) == {:error, :invalid_snapshot}
    end
  end

  describe "stores with a snapshot path" do
    test "KvStore.snapshot/1 needs a snapshot path" do
      pid = start_supervised!({KvStore.Server, name: nil, sweep_interval: :infinity})
      assert KvStore.snapshot(pid) == {:error, :no_snapshot_path}
    end

    test "a clean shutdown saves, and the next start loads", %{test: test, tmp_dir: dir} do
      name = :"kv_#{test}"
      path = Path.join(dir, "store.snapshot")
      {:ok, _} = start_store(name, path)
      :ok = KvStore.put(name, "a", 1)
      :ok = KvStore.put(name, "b", 2, ttl: 60_000)

      :ok = stop_supervised(name)
      assert File.exists?(path)

      {:ok, _} = start_store(name, path)
      assert KvStore.get(name, "a") == {:ok, 1}
      assert KvStore.get(name, "b") == {:ok, 2}
    end

    test "an explicit snapshot survives a killed store", %{test: test, tmp_dir: dir} do
      name = :"kv_#{test}"
      path = Path.join(dir, "store.snapshot")
      {:ok, sup} = start_store(name, path)
      :ok = KvStore.put(name, "kept", 1)
      assert KvStore.snapshot(name) == {:ok, 1}
      :ok = KvStore.put(name, "lost", 2)

      # A kill skips terminate/2, so only the explicit snapshot is on disk.
      ref = Process.monitor(sup)
      Process.exit(sup, :kill)
      assert_receive {:DOWN, ^ref, :process, ^sup, :killed}
      # Its children exit through their links a moment later; wait for the table.
      assert eventually(fn -> :ets.info(name) == :undefined end)

      {:ok, _} = start_store(name, path)
      assert KvStore.get(name, "kept") == {:ok, 1}
      assert KvStore.get(name, "lost") == :error
    end

    test "a bare server loads and saves its own snapshot", %{tmp_dir: dir} do
      path = Path.join(dir, "store.snapshot")
      opts = [name: nil, sweep_interval: :infinity, snapshot_path: path]
      pid = start_supervised!({KvStore.Server, opts}, id: :first)
      :ok = KvStore.put(pid, "a", 1)
      :ok = stop_supervised(:first)

      pid = start_supervised!({KvStore.Server, opts}, id: :second)
      assert KvStore.get(pid, "a") == {:ok, 1}
    end

    test "the snapshot timer saves on its own", %{test: test, tmp_dir: dir} do
      name = :"kv_#{test}"
      path = Path.join(dir, "store.snapshot")
      {:ok, _} = start_store(name, path, snapshot_interval: 10)
      :ok = KvStore.put(name, "a", 1)

      assert eventually(fn -> Snapshot.load(new_table(), path) == {:ok, 1} end)
    end

    test "a corrupt snapshot stops the store from starting", %{test: test, tmp_dir: dir} do
      name = :"kv_#{test}"
      path = Path.join(dir, "store.snapshot")
      File.write!(path, "corrupt")

      assert {:error, {{:shutdown, {:failed_to_start_child, _, reason}}, _}} =
               start_store(name, path)

      assert reason == {:snapshot_load_failed, path, :invalid_snapshot}
    end
  end

  defp eventually(check, tries \\ 100) do
    cond do
      check.() -> true
      tries == 0 -> false
      true -> eventually_after_sleep(check, tries)
    end
  end

  defp eventually_after_sleep(check, tries) do
    Process.sleep(5)
    eventually(check, tries - 1)
  end
end
