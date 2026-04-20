defmodule VeloWeb.HealthController do
  use Phoenix.Controller, formats: [:json]

  def health(conn, _params) do
    json(conn, %{status: "ok"})
  end

  def ready(conn, _params) do
    db_ready = db_ready?()
    metrics = Velo.SystemMetrics.snapshot()
    buffer_depth = safe_buffer_depth()

    ready = db_ready and metrics.flush_failures < 10

    status_code = if ready, do: 200, else: 503

    conn
    |> Plug.Conn.put_status(status_code)
    |> json(%{
      status: if(ready, do: "ready", else: "not_ready"),
      checks: %{
        db: db_ready,
        buffer_depth: buffer_depth,
        queue_hard_limit: Application.get_env(:velo, :queue_hard_limit, 150_000),
        flush_failures: metrics.flush_failures,
        ingest_count: metrics.ingest_count,
        backpressure_count: metrics.backpressure_count
      }
    })
  end

  defp db_ready? do
    case Ecto.Adapters.SQL.query(Velo.Repo, "SELECT 1", []) do
      {:ok, _} -> true
      _ -> false
    end
  rescue
    _ -> false
  end

  defp safe_buffer_depth do
    Velo.Persistence.EventProducer.buffer_depth()
  rescue
    _ -> -1
  end
end