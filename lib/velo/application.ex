defmodule Velo.Application do
  @moduledoc """
  Hierarchical supervision tree for Velo.

  Boot order matters:
  1. Repo — database pool must be available first
  2. PubSub — messaging backbone
  3. CounterStore — ETS table for vote counters
  4. SystemMetrics — :counters for lock-free metrics
  5. EventPipeline — Broadway for DB persistence (needs Repo)
  6. Endpoint — HTTP/WebSocket server (needs PubSub, CounterStore)
  7. StatePublisher — periodic broadcast (needs PubSub, CounterStore, Metrics)
  """

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      # Data layer
      Velo.Repo,

      # Messaging
      {Phoenix.PubSub, name: Velo.PubSub},

      # In-memory state (lock-free)
      Velo.Aggregation.CounterStore,
      Velo.SystemMetrics,

      # Persistence pipeline
      Velo.Persistence.EventPipeline,

      # Web layer
      VeloWeb.Endpoint,

      # Periodic broadcast
      Velo.Broadcast.StatePublisher
    ]

    opts = [strategy: :one_for_one, name: Velo.Supervisor]
    result = Supervisor.start_link(children, opts)

    # Seed the db_rows counter from the real DB count so the dashboard
    # doesn't start at 0 if rows already exist.
    Task.start(fn -> seed_db_rows_counter() end)

    result
  end

  @impl true
  def config_change(changed, _new, removed) do
    VeloWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  defp seed_db_rows_counter do
    case Ecto.Adapters.SQL.query(Velo.Repo, "SELECT COUNT(*) FROM pulse_events_log", []) do
      {:ok, %{rows: [[count]]}} when is_integer(count) ->
        Velo.SystemMetrics.set_db_rows(count)
      _ ->
        :ok
    end
  rescue
    _ -> :ok
  end
end
