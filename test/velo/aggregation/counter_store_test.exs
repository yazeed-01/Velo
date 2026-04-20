defmodule Velo.Aggregation.CounterStoreTest do
  use ExUnit.Case, async: true

  alias Velo.Aggregation.CounterStore

  setup do
    CounterStore.reset()
    :ok
  end

  test "increment creates a new entry and returns updated count" do
    assert CounterStore.increment("candidate_a") == 1
    assert CounterStore.increment("candidate_a") == 2
    assert CounterStore.increment("candidate_a", 5) == 7
  end

  test "get returns 0 for unknown entity" do
    assert CounterStore.get("nonexistent") == 0
  end

  test "get returns current count" do
    CounterStore.increment("candidate_b", 42)
    assert CounterStore.get("candidate_b") == 42
  end

  test "snapshot returns all entity counts and totals" do
    CounterStore.increment("alpha", 10)
    CounterStore.increment("beta", 20)
    CounterStore.increment("gamma", 30)

    snapshot = CounterStore.snapshot()

    assert snapshot.totals["alpha"] == 10
    assert snapshot.totals["beta"] == 20
    assert snapshot.totals["gamma"] == 30
    assert snapshot.total_votes == 60
    assert snapshot.entity_count == 3
  end

  test "concurrent increments are correct" do
    entity = "concurrent_entity"
    tasks_count = 100
    increments_per_task = 1_000

    tasks =
      for _ <- 1..tasks_count do
        Task.async(fn ->
          for _ <- 1..increments_per_task do
            CounterStore.increment(entity)
          end
        end)
      end

    Task.await_many(tasks, 30_000)

    expected = tasks_count * increments_per_task
    assert CounterStore.get(entity) == expected
  end

  test "reset clears all counters" do
    CounterStore.increment("to_clear", 100)
    assert CounterStore.get("to_clear") == 100

    CounterStore.reset()
    assert CounterStore.get("to_clear") == 0

    snapshot = CounterStore.snapshot()
    assert snapshot.total_votes == 0
    assert snapshot.entity_count == 0
  end
end
