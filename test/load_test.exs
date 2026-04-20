# Velo Load Test Script
#
# Simulates concurrent clients submitting votes over WebSocket.
#
# Usage:
#   mix run test/load_test.exs                           # defaults: 1000 clients
#   mix run test/load_test.exs --clients 100000 --rate 5 --duration 30
#
# Options:
#   --clients   Number of simulated clients (default: 1_000)
#   --rate      Votes per second per client (default: 2)
#   --duration  Test duration in seconds (default: 10)
#   --entities  Number of candidate entities (default: 5)

defmodule Velo.LoadTest do
  @moduledoc false
  require Logger

  def run(opts) do
    clients = Keyword.get(opts, :clients, 1_000)
    rate = Keyword.get(opts, :rate, 2)
    duration = Keyword.get(opts, :duration, 10)
    entities = Keyword.get(opts, :entities, 5)
    interval_ms = trunc(1_000 / rate)

    entity_ids = for i <- 1..entities, do: "candidate_#{i}"

    Logger.info("""
    === Velo Load Test ===
    Clients:    #{clients}
    Rate:       #{rate} votes/sec/client
    Duration:   #{duration}s
    Entities:   #{entities}
    Expected:   ~#{clients * rate * duration} total votes
    """)

    start_time = System.monotonic_time(:millisecond)
    counters = :counters.new(3, [:write_concurrency])
    # 1 = accepted, 2 = backpressure, 3 = errors

    tasks =
      for client_id <- 1..clients do
        Task.async(fn ->
          run_client(client_id, entity_ids, interval_ms, duration * 1_000, counters)
        end)
      end

    # Wait for all clients to finish
    Task.await_many(tasks, (duration + 30) * 1_000)

    elapsed_ms = System.monotonic_time(:millisecond) - start_time
    accepted = :counters.get(counters, 1)
    backpressured = :counters.get(counters, 2)
    errors = :counters.get(counters, 3)
    throughput = if elapsed_ms > 0, do: trunc(accepted / (elapsed_ms / 1_000)), else: 0

    # Get final snapshot
    snapshot = Velo.snapshot()

    Logger.info("""

    === Results ===
    Duration:       #{elapsed_ms}ms
    Accepted:       #{accepted}
    Backpressure:   #{backpressured}
    Errors:         #{errors}
    Throughput:     #{throughput} votes/sec
    In-memory sum:  #{snapshot.total_votes}
    DB rows:        #{snapshot.metrics.db_rows}
    Queue depth:    #{snapshot.metrics.queue_depth}
    """)
  end

  defp run_client(client_id, entity_ids, interval_ms, duration_ms, counters) do
    deadline = System.monotonic_time(:millisecond) + duration_ms
    user_id = "load-user-#{client_id}"

    run_loop(user_id, entity_ids, interval_ms, deadline, counters)
  end

  defp run_loop(user_id, entity_ids, interval_ms, deadline, counters) do
    if System.monotonic_time(:millisecond) >= deadline do
      :ok
    else
      entity_id = Enum.random(entity_ids)

      payload = %{
        user_id: user_id,
        entity_id: entity_id,
        timestamp: System.system_time(:millisecond),
        schema_version: 1,
        payload: %{source: "load_test"}
      }

      case Velo.ingest_vote(payload) do
        {:ok, _} -> :counters.add(counters, 1, 1)
        {:error, :backpressure} -> :counters.add(counters, 2, 1)
        {:error, _} -> :counters.add(counters, 3, 1)
      end

      Process.sleep(interval_ms)
      run_loop(user_id, entity_ids, interval_ms, deadline, counters)
    end
  end
end

# Parse CLI args
{opts, _} =
  OptionParser.parse!(System.argv(),
    strict: [clients: :integer, rate: :integer, duration: :integer, entities: :integer]
  )

Velo.LoadTest.run(opts)
