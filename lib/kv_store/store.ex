defmodule KvStore.Store do
  @moduledoc """
  Supervises one store: a `KvStore.TableKeeper` and a `KvStore.Server`.

  The strategy is `:rest_for_one`. If the server crashes, only the server
  restarts, and it gets the same table back from the keeper, so no data
  is lost. If the keeper crashes, the server restarts after it with a
  fresh, empty table.

  The store's `:name` (default `KvStore.Server`) is used for the server
  and its table, so `KvStore.get(name, key)` works as before. The
  supervisor registers as `<name>.Supervisor` and the keeper as
  `<name>.Keeper`.
  """

  use Supervisor

  @doc """
  Starts the store's supervisor. Takes `:name` (an atom) plus any
  `KvStore.Server` options, such as `:sweep_interval` or
  `:snapshot_path`. With a snapshot path the keeper loads the snapshot
  when it creates the table, and the server saves it.
  """
  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, KvStore.Server)
    Supervisor.start_link(__MODULE__, opts, name: Module.concat(name, Supervisor))
  end

  @impl true
  def init(opts) do
    name = Keyword.get(opts, :name, KvStore.Server)
    keeper = Module.concat(name, Keeper)

    children = [
      {KvStore.TableKeeper, name: keeper, table_name: name, snapshot_path: opts[:snapshot_path]},
      {KvStore.Server, Keyword.merge(opts, name: name, keeper: keeper)}
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end
end
