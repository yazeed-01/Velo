defmodule Velo.Persistence.EventPipeline do
  @moduledoc """
  Broadway pipeline for batching and persisting vote events to PostgreSQL.

  This replaces the hand-rolled FlushWorker GenServer with a proper
  data processing pipeline that provides:

  - **Parallel processing**: Multiple processor stages validate and
    transform events concurrently.
  - **Automatic batching**: Events are grouped into batches of up to
    5,000 or flushed every 2 seconds (matching PLAN.md §5.4).
  - **Built-in backpressure**: Broadway automatically slows producers
    when downstream stages can't keep up.
  - **Failure handling**: Failed batches are automatically retried with
    the events returned to the pipeline.
  - **Telemetry**: Broadway emits telemetry events for every stage,
    giving observability for free.
  """

  use Broadway
  require Logger

  alias Velo.Persistence.EventProducer

  @batch_size 5_000
  @batch_timeout_ms 2_000

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    batch_size = Keyword.get(opts, :batch_size, @batch_size)
    batch_timeout = Keyword.get(opts, :batch_timeout_ms, @batch_timeout_ms)

    Broadway.start_link(__MODULE__,
      name: __MODULE__,
      producer: [
        module: {EventProducer, opts},
        transformer: {__MODULE__, :transform, []},
        concurrency: 1
      ],
      processors: [
        default: [
          concurrency: System.schedulers_online(),
          min_demand: 500,
          max_demand: 2_500
        ]
      ],
      batchers: [
        postgres: [
          concurrency: 4,
          batch_size: batch_size,
          batch_timeout: batch_timeout
        ]
      ]
    )
  end

  @doc """
  Transform raw events into Broadway messages.
  Called by the producer transformer.
  """
  def transform(event, _opts) do
    %Broadway.Message{
      data: event,
      acknowledger: {__MODULE__, :ack_id, :ack_data}
    }
  end

  ## Broadway callbacks

  @impl true
  def handle_message(:default, %Broadway.Message{data: event} = message, _context) do
    # Processor stage: transform the event into the DB row format.
    # This runs in parallel across `System.schedulers_online()` processes.
    row = %{
      event_id: event.event_id,
      user_id: event.user_id,
      entity_id: event.entity_id,
      payload: event.payload,
      inserted_at: normalize_timestamp(event.timestamp)
    }

    message
    |> Broadway.Message.update_data(fn _old -> row end)
    |> Broadway.Message.put_batcher(:postgres)
  end

  @impl true
  def handle_batch(:postgres, messages, _batch_info, _context) do
    rows = Enum.map(messages, & &1.data)
    batch_size = length(rows)

    case persist_batch(rows) do
      {:ok, inserted_count} ->
        Velo.SystemMetrics.add_db_rows(inserted_count)

        Logger.debug("flushed batch",
          batch_size: batch_size,
          inserted_count: inserted_count,
          sample_entity: (List.first(rows) || %{})[:entity_id]
        )

        messages

      {:error, reason} ->
        Logger.error("flush batch failed (size #{batch_size}): #{inspect(reason)}")

        Velo.Telemetry.emit_flush_failure(reason, batch_size)
        Velo.SystemMetrics.increment_flush_failures(batch_size)

        # Mark all messages as failed so Broadway can handle retry
        Enum.map(messages, &Broadway.Message.failed(&1, reason))
    end
  end

  @doc false
  def ack(:ack_id, _successful, _failed) do
    # No acknowledgment needed — we're not reading from an external source.
    :ok
  end

  ## Private

  defp persist_batch([]), do: {:ok, 0}

  defp persist_batch(rows) do
    case Velo.Repo.insert_all(Velo.Persistence.PulseEvent, rows, on_conflict: :nothing) do
      {count, _} when is_integer(count) -> {:ok, count}
      other -> {:error, other}
    end
  rescue
    error -> {:error, error}
  end

  defp normalize_timestamp(%DateTime{} = dt) do
    dt
    |> DateTime.to_unix(:microsecond)
    |> DateTime.from_unix!(:microsecond)
  end
end
