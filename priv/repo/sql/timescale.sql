CREATE TABLE IF NOT EXISTS pulse_events_log (
    event_id UUID NOT NULL,
    user_id TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    payload JSONB,
    inserted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (event_id, inserted_at)
);

SELECT create_hypertable(
    'pulse_events_log',
    'inserted_at',
    if_not_exists => TRUE,
    chunk_time_interval => INTERVAL '7 days'
);

ALTER TABLE pulse_events_log SET (timescaledb.compress);
SELECT add_compression_policy('pulse_events_log', INTERVAL '30 days', if_not_exists => TRUE);

CREATE MATERIALIZED VIEW IF NOT EXISTS pulse_aggregates
WITH (timescaledb.continuous) AS
SELECT
    time_bucket('1 second', inserted_at) AS bucket,
    entity_id,
    COUNT(*) AS total_count
FROM pulse_events_log
GROUP BY bucket, entity_id
WITH NO DATA;

SELECT add_continuous_aggregate_policy(
    'pulse_aggregates',
    start_offset => INTERVAL '10 seconds',
    end_offset => INTERVAL '0 seconds',
    schedule_interval => INTERVAL '1 second',
    if_not_exists => TRUE
);
