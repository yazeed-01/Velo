defmodule Velo do
  @moduledoc """
  Public API for vote ingestion and aggregate reads.
  """

  alias Velo.Aggregation.Router
  alias Velo.Ingestion.Validator
  alias Velo.Persistence.EventProducer

  @spec ingest_vote(map()) :: {:ok, map()} | {:error, term()}
  def ingest_vote(payload) when is_map(payload) do
    with {:ok, event} <- Validator.normalize(payload),
         :ok <- EventProducer.push_event(event),
         :ok <- Router.dispatch_vote(event) do
      Velo.Telemetry.emit_ingested(event)
      Velo.SystemMetrics.increment_ingest()
      {:ok, %{status: "accepted", event_id: event.event_id}}
    else
      :backpressure ->
        Velo.Telemetry.emit_rejected(payload, :backpressure)
        {:error, :backpressure}

      {:error, reason} = error ->
        Velo.Telemetry.emit_rejected(payload, reason)
        error
    end
  end

  @spec snapshot() :: map()
  def snapshot do
    vote_snapshot = Router.snapshot()
    metrics = Velo.SystemMetrics.snapshot()

    Map.merge(vote_snapshot, %{metrics: metrics})
  end
end
