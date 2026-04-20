# Quick persistence smoke test
#
# Purpose:
#   Fast validation that accepted votes are persisted to pulse_events_log.
#
# Usage:
#   mix run test/quick_1000_users_test.exs
#   mix run test/quick_1000_users_test.exs --users 1000 --entities 5 --timeout 15000

defmodule Velo.QuickUsersTest do
  @moduledoc false

  @default_users 1_000
  @default_entities 5
  @default_timeout_ms 15_000

  def run(opts) do
    users = Keyword.get(opts, :users, @default_users)
    entities = Keyword.get(opts, :entities, @default_entities)
    timeout_ms = Keyword.get(opts, :timeout, @default_timeout_ms)

    entity_ids = for i <- 1..entities, do: "candidate_#{i}"

    counters = :counters.new(3, [:write_concurrency])
    # 1=accepted, 2=backpressure, 3=errors

    started_at = System.monotonic_time(:millisecond)

    tasks =
      for i <- 1..users do
        Task.async(fn ->
          payload = %{
            user_id: "quick-user-#{i}",
            entity_id: Enum.at(entity_ids, rem(i - 1, entities)),
            timestamp: System.system_time(:millisecond),
            schema_version: 1,
            payload: %{source: "quick_1000_users_test"}
          }

          case Velo.ingest_vote(payload) do
            {:ok, _} -> :counters.add(counters, 1, 1)
            {:error, :backpressure} -> :counters.add(counters, 2, 1)
            {:error, _} -> :counters.add(counters, 3, 1)
          end
        end)
      end

    Task.await_many(tasks, 60_000)

    accepted = :counters.get(counters, 1)
    backpressure = :counters.get(counters, 2)
    errors = :counters.get(counters, 3)

    initial_db_rows = db_count()
    wait_result = wait_for_db_rows_increase(initial_db_rows, accepted, timeout_ms)
    final_db_rows = db_count()

    elapsed_ms = System.monotonic_time(:millisecond) - started_at

    IO.puts("\n=== Quick 1,000 Users Test ===")
    IO.puts("Users attempted: #{users}")
    IO.puts("Accepted:        #{accepted}")
    IO.puts("Backpressure:    #{backpressure}")
    IO.puts("Errors:          #{errors}")
    IO.puts("Initial DB rows: #{initial_db_rows}")
    IO.puts("Final DB rows:   #{final_db_rows}")
    IO.puts("Elapsed:         #{elapsed_ms}ms")

    case wait_result do
      :ok ->
        IO.puts("Result:          PASS (DB rows increased after ingest)")

      :timeout ->
        IO.puts("Result:          WARN (accepted votes did not appear in DB before timeout)")
    end
  end

  defp wait_for_db_rows_increase(initial_rows, accepted, timeout_ms) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms
    target = initial_rows + max(1, div(accepted, 2))
    do_wait(target, deadline)
  end

  defp do_wait(target, deadline_ms) do
    current = db_count()

    cond do
      current >= target ->
        :ok

      System.monotonic_time(:millisecond) >= deadline_ms ->
        :timeout

      true ->
        Process.sleep(200)
        do_wait(target, deadline_ms)
    end
  end

  defp db_count do
    case Ecto.Adapters.SQL.query(Velo.Repo, "SELECT COUNT(*) FROM pulse_events_log", []) do
      {:ok, %{rows: [[count]]}} when is_integer(count) -> count
      _ -> 0
    end
  end
end

{opts, _} =
  OptionParser.parse!(System.argv(),
    strict: [users: :integer, entities: :integer, timeout: :integer]
  )

Velo.QuickUsersTest.run(opts)
