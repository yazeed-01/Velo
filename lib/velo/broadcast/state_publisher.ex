defmodule Velo.Broadcast.StatePublisher do
  @moduledoc """
  Periodically publishes vote snapshots over PubSub.

  Now reads directly from ETS (CounterStore) and :counters (SystemMetrics)
  instead of making cross-process GenServer.call chains. The entire broadcast
  tick completes in microseconds.
  """
  use GenServer

  alias Velo.Aggregation.CounterStore

  @topic "dashboard:live"

  def topic, do: @topic

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    interval = Application.get_env(:velo, :vote_broadcast_interval_ms, 250)
    schedule_tick(interval)
    {:ok, %{interval_ms: interval}}
  end

  @impl true
  def handle_info(:tick, state) do
    # Both calls are lock-free reads — no GenServer.call involved
    snapshot = CounterStore.snapshot()
    metrics = Velo.SystemMetrics.snapshot()

    payload = %{
      type: :snapshot,
      at: DateTime.utc_now(),
      totals: snapshot.totals,
      total_votes: snapshot.total_votes,
      entity_count: snapshot.entity_count,
      connected_users: metrics.connected_users,
      db_rows: metrics.db_rows,
      queue_depth: metrics.queue_depth,
      ingest_count: metrics.ingest_count,
      backpressure_count: metrics.backpressure_count,
      flush_failures: metrics.flush_failures
    }

    Phoenix.PubSub.broadcast(Velo.PubSub, @topic, {:dashboard_snapshot, payload})
    Velo.Telemetry.emit_broadcast(snapshot)

    schedule_tick(state.interval_ms)
    {:noreply, state}
  end

  defp schedule_tick(interval) do
    Process.send_after(self(), :tick, interval)
  end
end
