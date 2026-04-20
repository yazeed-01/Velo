defmodule Velo.Aggregation.CounterStore do
  @moduledoc """
  Lock-free, ETS-backed in-memory vote counter.

  Replaces the previous 32-shard GenServer architecture. Instead of routing
  votes through process mailboxes, this uses a single ETS table with
  `write_concurrency: true` and `read_concurrency: true`. Each vote is
  counted via `:ets.update_counter/4` which is an atomic, lock-free
  operation at the BEAM level.

  At 1M+ concurrent connections, this eliminates the GenServer mailbox
  bottleneck entirely — millions of processes can increment counters
  simultaneously without contending on any single process.
  """

  use GenServer

  @table :velo_vote_counts

  ## Public API — all calls go directly to ETS, no message passing

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Atomically increment the vote count for `entity_id` by `amount`.
  This is a direct ETS operation — no process mailbox involved.
  """
  @spec increment(binary(), non_neg_integer()) :: non_neg_integer()
  def increment(entity_id, amount \\ 1) when is_binary(entity_id) and amount > 0 do
    :ets.update_counter(@table, entity_id, {2, amount}, {entity_id, 0})
  end

  @doc """
  Returns the current count for a single entity.
  """
  @spec get(binary()) :: non_neg_integer()
  def get(entity_id) when is_binary(entity_id) do
    case :ets.lookup(@table, entity_id) do
      [{^entity_id, count}] -> count
      [] -> 0
    end
  end

  @doc """
  Returns a snapshot of all entity counts and totals.
  Runs in the calling process — no cross-process calls.
  """
  @spec snapshot() :: map()
  def snapshot do
    entries = :ets.tab2list(@table)

    totals =
      Enum.into(entries, %{}, fn {entity_id, count} ->
        {entity_id, count}
      end)

    total_votes = Enum.reduce(entries, 0, fn {_id, count}, acc -> acc + count end)

    %{
      totals: totals,
      total_votes: total_votes,
      entity_count: length(entries)
    }
  end

  @doc """
  Resets all counters. Primarily used for testing.
  """
  @spec reset() :: :ok
  def reset do
    :ets.delete_all_objects(@table)
    :ok
  end

  ## GenServer — only exists to own the ETS table

  @impl true
  def init(_opts) do
    table =
      :ets.new(@table, [
        :set,
        :public,
        :named_table,
        write_concurrency: true,
        read_concurrency: true
      ])

    {:ok, %{table: table}}
  end
end
