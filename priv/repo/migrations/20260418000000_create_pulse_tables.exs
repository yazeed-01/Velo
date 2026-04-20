defmodule Velo.Repo.Migrations.CreatePulseTables do
  use Ecto.Migration

  def up do
    execute("CREATE EXTENSION IF NOT EXISTS timescaledb;")

    execute("""
    CREATE TABLE IF NOT EXISTS pulse_events_log (
      event_id UUID NOT NULL,
      user_id TEXT NOT NULL,
      entity_id TEXT NOT NULL,
      payload JSONB,
      inserted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
      PRIMARY KEY (event_id, inserted_at)
    );
    """)

    execute("""
    SELECT create_hypertable(
      'pulse_events_log',
      'inserted_at',
      if_not_exists => TRUE,
      chunk_time_interval => INTERVAL '7 days'
    );
    """)
  end

  def down do
    execute("DROP TABLE IF EXISTS pulse_events_log;")
  end
end
