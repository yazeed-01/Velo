defmodule VeloWeb.VoteChannel do
  use Phoenix.Channel

  @impl true
  def join("votes:lobby", _payload, socket) do
    Velo.SystemMetrics.increment_connected_users()
    {:ok, %{status: "connected"}, socket}
  end

  @impl true
  def terminate(_reason, _socket) do
    Velo.SystemMetrics.decrement_connected_users()
    :ok
  end

  @impl true
  def handle_in("submit_vote", payload, socket) do
    case Velo.ingest_vote(payload) do
      {:ok, result} ->
        {:reply, {:ok, result}, socket}

      {:error, :backpressure} ->
        {:reply, {:error, %{status: "backpressure", reason: "queue_or_db_pressure"}}, socket}

      {:error, reason} ->
        {:reply, {:error, %{status: "rejected", reason: inspect(reason)}}, socket}
    end
  end
end
