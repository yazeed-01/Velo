defmodule Velo.Persistence.EventProducer do
  @moduledoc """
  Custom Broadway producer that accepts pushed events from the ingestion layer.

  Events are pushed into an internal buffer via `push_events/1`. Broadway
  processors pull from this buffer via the standard GenStage demand protocol.
  When the buffer exceeds `max_buffer_size`, new pushes return `:backpressure`
  instead of accepting the event — this is the primary flow control mechanism.
  """

  use GenStage
  require Logger

  @default_max_buffer 150_000

  ## Public API

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenStage.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Push a single event into the producer buffer.
  Returns `:ok` if accepted, `:backpressure` if the buffer is full.
  This is a non-blocking cast — the caller never waits.
  """
  @spec push_event(map()) :: :ok | :backpressure | {:error, :producer_not_running}
  def push_event(event) do
    with {:ok, pid} <- producer_pid() do
      GenStage.call(pid, {:push, event})
    end
  end

  @doc """
  Returns the current buffer depth.
  """
  @spec buffer_depth() :: non_neg_integer()
  def buffer_depth do
    case producer_pid() do
      {:ok, pid} -> GenStage.call(pid, :buffer_depth)
      {:error, :producer_not_running} -> 0
    end
  end

  @spec running?() :: boolean()
  def running? do
    match?({:ok, _pid}, producer_pid())
  end

  ## GenStage callbacks

  @impl true
  def init(opts) do
    max_buffer = Keyword.get(opts, :max_buffer_size,
      Application.get_env(:velo, :queue_hard_limit, @default_max_buffer))

    :persistent_term.put({__MODULE__, :pid}, self())

    {:producer, %{
      queue: :queue.new(),
      demand: 0,
      depth: 0,
      max_buffer: max_buffer
    }}
  end

  @impl true
  def terminate(_reason, _state) do
    :persistent_term.erase({__MODULE__, :pid})
    :ok
  end

  @impl true
  def handle_call({:push, event}, _from, state) do
    if state.depth >= state.max_buffer do
      Velo.SystemMetrics.increment_backpressure()
      Velo.Telemetry.emit_backpressure(:queue_hard_limit, state.depth)
      {:reply, :backpressure, [], state}
    else
      queue = :queue.in(event, state.queue)
      new_depth = state.depth + 1
      Velo.SystemMetrics.set_queue_depth(new_depth)
      new_state = %{state | queue: queue, depth: new_depth}
      dispatch_events(new_state, :ok)
    end
  end

  @impl true
  def handle_call(:buffer_depth, _from, state) do
    {:reply, state.depth, [], state}
  end

  @impl true
  def handle_demand(incoming_demand, state) do
    new_state = %{state | demand: state.demand + incoming_demand}
    dispatch_events(new_state, nil)
  end

  ## Private

  defp dispatch_events(%{demand: demand} = state, reply) when demand > 0 do
    {events, queue, taken} = take_from_queue(state.queue, demand, [])
    new_depth = state.depth - taken
    Velo.SystemMetrics.set_queue_depth(max(new_depth, 0))

    new_state = %{state |
      queue: queue,
      demand: demand - taken,
      depth: max(new_depth, 0)
    }

    case reply do
      nil -> {:noreply, Enum.reverse(events), new_state}
      val -> {:reply, val, Enum.reverse(events), new_state}
    end
  end

  defp dispatch_events(state, nil), do: {:noreply, [], state}
  defp dispatch_events(state, val), do: {:reply, val, [], state}

  defp take_from_queue(queue, 0, acc), do: {acc, queue, length(acc)}

  defp take_from_queue(queue, n, acc) do
    case :queue.out(queue) do
      {{:value, item}, rest} -> take_from_queue(rest, n - 1, [item | acc])
      {:empty, rest} -> {acc, rest, length(acc)}
    end
  end

  defp producer_pid do
    pid =
      case :persistent_term.get({__MODULE__, :pid}, nil) do
        pid when is_pid(pid) -> pid
        _ -> Process.whereis(__MODULE__)
      end

    if is_pid(pid) and Process.alive?(pid) do
      {:ok, pid}
    else
      {:error, :producer_not_running}
    end
  end
end
