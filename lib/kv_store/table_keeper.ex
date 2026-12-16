defmodule KvStore.TableKeeper do
  @moduledoc """
  Holds a store's ETS table while its `KvStore.Server` is down.

  An ETS table is deleted when the process that owns it exits. To keep
  data across server crashes, the keeper creates the table, names itself
  the table's *heir*, and hands ownership to the server. If the server
  dies, ETS gives the table back to the keeper, and the restarted server
  claims it again with `claim/1`. The keeper does no other work, so it is
  very unlikely to crash itself.
  """

  use GenServer

  @doc """
  Starts the keeper. `:table_name` names the ETS table (an atom, or `nil`
  for an unnamed table); `:name` registers the keeper process. With
  `:snapshot_path`, the new table is filled from that snapshot file, if
  it exists.
  """
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.fetch!(opts, :name))
  end

  @doc """
  Gives the table to the calling process and returns it. The keeper stays
  the heir, so the table comes back if the caller dies.
  """
  def claim(keeper), do: GenServer.call(keeper, :claim)

  @impl true
  def init(opts) do
    table = KvStore.Server.new_table(opts[:table_name], [{:heir, self(), :returned}])

    case KvStore.Server.load_snapshot(table, opts[:snapshot_path]) do
      {:ok, table} -> {:ok, table}
      {:error, reason} -> {:stop, reason}
    end
  end

  @impl true
  def handle_call(:claim, {pid, _tag}, table) do
    await_ownership(table)
    true = :ets.give_away(table, pid, :claimed)
    {:reply, table, table}
  end

  # The table comes back with an ETS-TRANSFER message when an owner dies.
  @impl true
  def handle_info({:"ETS-TRANSFER", table, _from, :returned}, table), do: {:noreply, table}

  # A restarted server can ask for the table before the transfer from its
  # dead predecessor has reached the keeper, so wait for it here.
  defp await_ownership(table) do
    if :ets.info(table, :owner) != self() do
      receive do
        {:"ETS-TRANSFER", ^table, _from, :returned} -> :ok
      after
        5_000 -> exit(:table_not_returned)
      end
    end
  end
end
