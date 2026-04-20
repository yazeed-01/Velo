defmodule Velo.Aggregation.Router do
  @moduledoc """
  Routes events to the ETS-backed counter store and builds global snapshots.

  This is dramatically simplified from the previous shard-based router.
  There is no shard routing, no dynamic supervisor, no registry lookups.
  Votes go directly to ETS atomic counters.
  """

  alias Velo.Aggregation.CounterStore

  @spec dispatch_vote(map()) :: :ok
  def dispatch_vote(%{entity_id: entity_id}) do
    CounterStore.increment(entity_id)
    :ok
  end

  @spec snapshot() :: map()
  def snapshot do
    CounterStore.snapshot()
  end
end
