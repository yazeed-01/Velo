defmodule Velo.Telemetry do
  @moduledoc """
  Emits telemetry events for core system operations.
  """

  @spec emit_ingested(map()) :: :ok
  def emit_ingested(event) do
    :telemetry.execute(
      [:velo, :vote, :ingested],
      %{count: 1},
      %{entity_id: event.entity_id, schema_version: event.schema_version}
    )
  end

  @spec emit_rejected(map() | term(), term()) :: :ok
  def emit_rejected(payload, reason) do
    :telemetry.execute(
      [:velo, :vote, :rejected],
      %{count: 1},
      %{reason: reason, payload_type: payload_type(payload)}
    )
  end

  @spec emit_broadcast(map()) :: :ok
  def emit_broadcast(snapshot) do
    :telemetry.execute(
      [:velo, :broadcast, :snapshot],
      %{count: 1},
      %{entities: snapshot.entity_count, total_votes: snapshot.total_votes}
    )
  end

  @spec emit_backpressure(atom(), non_neg_integer()) :: :ok
  def emit_backpressure(reason, queue_depth) do
    :telemetry.execute(
      [:velo, :ingest, :backpressure],
      %{count: 1},
      %{reason: reason, queue_depth: queue_depth}
    )
  end

  @spec emit_flush_failure(term(), non_neg_integer()) :: :ok
  def emit_flush_failure(reason, batch_size) do
    :telemetry.execute(
      [:velo, :flush, :failure],
      %{count: 1},
      %{reason: reason, batch_size: batch_size}
    )
  end

  defp payload_type(%{}), do: :map
  defp payload_type(_), do: :invalid
end
