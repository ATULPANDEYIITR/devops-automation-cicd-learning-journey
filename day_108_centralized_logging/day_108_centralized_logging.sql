-- Day 108: Centralized Logging | PostgreSQL learning exercise
-- Metric: severity rank (1=TRACE, 2=DEBUG, 3=INFO, 4=WARN, 5=ERROR, 6=CRITICAL); review when signal >= 5.
-- All observations are synthetic. Use a disposable database for this exercise.

CREATE TABLE IF NOT EXISTS day_108_centralized_logging_records (
    record_id VARCHAR(120) PRIMARY KEY,
    scope VARCHAR(160) NOT NULL,
    signal DOUBLE PRECISION NOT NULL CHECK (signal >= 0),
    state VARCHAR(60) NOT NULL,
    context TEXT NOT NULL,
    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Idempotent seed: re-running the script will not duplicate sample records.
INSERT INTO day_108_centralized_logging_records (record_id, scope, signal, state, context)
VALUES
    ('api-gateway', 'production', 6, 'CRITICAL', 'upstream connection pool exhausted'),
    ('worker-retry', 'production', 4, 'WARN', 'retry count approaching limit'),
    ('auth-failure', 'production', 5, 'ERROR', 'token validation failures increased'),
    ('health-probe', 'staging', 2, 'DEBUG', 'readiness probe completed')
ON CONFLICT (record_id) DO NOTHING;

-- A. Inspect raw evidence before interpreting it.
SELECT record_id, scope, signal, state, context, observed_at
FROM day_108_centralized_logging_records
ORDER BY observed_at, record_id;

-- B. Apply the same review threshold implemented in the four language examples.
SELECT record_id, scope, signal, state, context
FROM day_108_centralized_logging_records
WHERE signal >= 5
ORDER BY signal DESC, record_id;

-- C. Summarize the observations by state for operational reporting.
SELECT state, COUNT(*) AS record_count, ROUND(AVG(signal)::numeric, 2) AS average_signal
FROM day_108_centralized_logging_records
GROUP BY state
ORDER BY record_count DESC, state;

-- D. Support the common threshold-and-state investigation query.
CREATE INDEX IF NOT EXISTS idx_day_108_centralized_logging_records_signal_state
    ON day_108_centralized_logging_records (signal, state);

-- Discussion: decide which dimensions (service, environment, region, owner, time)
-- should be indexed or filtered in a real system; avoid unnecessary high-cardinality indexes.
