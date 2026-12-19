-- Day 109: Distributed Tracing | PostgreSQL learning exercise
-- Metric: span duration in milliseconds; review when signal >= 500.
-- All observations are synthetic. Use a disposable database for this exercise.

CREATE TABLE IF NOT EXISTS day_109_distributed_tracing_records (
    record_id VARCHAR(120) PRIMARY KEY,
    scope VARCHAR(160) NOT NULL,
    signal DOUBLE PRECISION NOT NULL CHECK (signal >= 0),
    state VARCHAR(60) NOT NULL,
    context TEXT NOT NULL,
    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Idempotent seed: re-running the script will not duplicate sample records.
INSERT INTO day_109_distributed_tracing_records (record_id, scope, signal, state, context)
VALUES
    ('checkout-trace', 'checkout-service', 920, 'SLOW', 'database span dominates end-to-end latency'),
    ('catalog-trace', 'catalog-service', 180, 'OK', 'cache hit; short service span'),
    ('payment-trace', 'payment-service', 640, 'SLOW', 'external provider call is slow'),
    ('profile-trace', 'profile-service', 410, 'WATCH', 'near the latency objective')
ON CONFLICT (record_id) DO NOTHING;

-- A. Inspect raw evidence before interpreting it.
SELECT record_id, scope, signal, state, context, observed_at
FROM day_109_distributed_tracing_records
ORDER BY observed_at, record_id;

-- B. Apply the same review threshold implemented in the four language examples.
SELECT record_id, scope, signal, state, context
FROM day_109_distributed_tracing_records
WHERE signal >= 500
ORDER BY signal DESC, record_id;

-- C. Summarize the observations by state for operational reporting.
SELECT state, COUNT(*) AS record_count, ROUND(AVG(signal)::numeric, 2) AS average_signal
FROM day_109_distributed_tracing_records
GROUP BY state
ORDER BY record_count DESC, state;

-- D. Support the common threshold-and-state investigation query.
CREATE INDEX IF NOT EXISTS idx_day_109_distributed_tracing_records_signal_state
    ON day_109_distributed_tracing_records (signal, state);

-- Discussion: decide which dimensions (service, environment, region, owner, time)
-- should be indexed or filtered in a real system; avoid unnecessary high-cardinality indexes.
