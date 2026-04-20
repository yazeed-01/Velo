defmodule Velo.SystemMetrics do
  @moduledoc """
  Lock-free runtime counters using `:counters` with `write_concurrency`.

  At 1M+ concurrent connections, a GenServer mailbox becomes a bottleneck
  because it serializes all metric updates through a single process. This
  module uses OTP's `:counters` module which performs hardware-level atomic
  operations — zero message passing, zero process contention, unlimited
  concurrent writes.

  Counter indices:
    1 — connected_users
    2 — db_rows
    3 — queue_depth
    4 — ingest_count
    5 — backpressure_count
    6 — flush_failures
  """

  use GenServer

  @counter_count 6

  # Counter index constants
  @connected_users 1
  @db_rows 2
  @queue_depth 3
  @ingest_count 4
  @backpressure_count 5
  @flush_failures 6

  ## Public API — all calls go directly to :counters, no message passing

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @spec set_connected_users(non_neg_integer()) :: :ok
  def set_connected_users(count) when is_integer(count) and count >= 0 do
    set_counter(@connected_users, count)
  end

  @spec increment_connected_users() :: :ok
  def increment_connected_users do
    :counters.add(ref(), @connected_users, 1)
  end

  @spec decrement_connected_users() :: :ok
  def decrement_connected_users do
    :counters.sub(ref(), @connected_users, 1)
  end

  @spec set_db_rows(non_neg_integer()) :: :ok
  def set_db_rows(count) when is_integer(count) and count >= 0 do
    set_counter(@db_rows, count)
  end

  @spec add_db_rows(non_neg_integer()) :: :ok
  def add_db_rows(count) when is_integer(count) and count >= 0 do
    :counters.add(ref(), @db_rows, count)
  end

  @spec set_queue_depth(non_neg_integer()) :: :ok
  def set_queue_depth(count) when is_integer(count) and count >= 0 do
    set_counter(@queue_depth, count)
  end

  @spec increment_ingest(non_neg_integer()) :: :ok
  def increment_ingest(count \\ 1) when is_integer(count) and count >= 0 do
    :counters.add(ref(), @ingest_count, count)
  end

  @spec increment_backpressure(non_neg_integer()) :: :ok
  def increment_backpressure(count \\ 1) when is_integer(count) and count >= 0 do
    :counters.add(ref(), @backpressure_count, count)
  end

  @spec increment_flush_failures(non_neg_integer()) :: :ok
  def increment_flush_failures(count \\ 1) when is_integer(count) and count >= 0 do
    :counters.add(ref(), @flush_failures, count)
  end

  @spec snapshot() :: map()
  def snapshot do
    c = ref()

    %{
      connected_users: max(:counters.get(c, @connected_users), 0),
      db_rows: max(:counters.get(c, @db_rows), 0),
      queue_depth: max(:counters.get(c, @queue_depth), 0),
      ingest_count: max(:counters.get(c, @ingest_count), 0),
      backpressure_count: max(:counters.get(c, @backpressure_count), 0),
      flush_failures: max(:counters.get(c, @flush_failures), 0)
    }
  end

  @spec reset() :: :ok
  def reset do
    set_counter(@connected_users, 0)
    set_counter(@db_rows, 0)
    set_counter(@queue_depth, 0)
    set_counter(@ingest_count, 0)
    set_counter(@backpressure_count, 0)
    set_counter(@flush_failures, 0)
    :ok
  end

  ## GenServer — only used to own the counters reference in :persistent_term

  @impl true
  def init(_opts) do
    counters = :counters.new(@counter_count, [:write_concurrency])
    :persistent_term.put({__MODULE__, :ref}, counters)
    {:ok, %{}}
  end

  ## Private helpers

  defp ref do
    :persistent_term.get({__MODULE__, :ref})
  end

  defp set_counter(index, value) do
    c = ref()
    current = :counters.get(c, index)
    diff = value - current
    if diff != 0, do: :counters.add(c, index, diff)
    :ok
  end
end
