-- Day 110: SRE Fundamentals | PostgreSQL learning exercise
-- Metric: observed availability percentage; review when signal < 99.9.
-- All observations are synthetic. Use a disposable database for this exercise.

CREATE TABLE IF NOT EXISTS day_110_sre_fundamentals_records (
    record_id VARCHAR(120) PRIMARY KEY,
    scope VARCHAR(160) NOT NULL,
    signal DOUBLE PRECISION NOT NULL CHECK (signal >= 0),
    state VARCHAR(60) NOT NULL,
    context TEXT NOT NULL,
    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Idempotent seed: re-running the script will not duplicate sample records.
INSERT INTO day_110_sre_fundamentals_records (record_id, scope, signal, state, context)
VALUES
    ('availability-24h', 'last-24h', 99.97, 'OK', 'availability within objective'),
    ('availability-7d', 'last-7d', 99.88, 'WATCH', 'slightly below the 99.9 percent objective'),
    ('availability-30d', 'last-30d-identity', 99.5, 'BREACH', 'error budget consumed faster than planned'),
    ('availability-catalog', 'last-30d-catalog', 99.995, 'OK', 'strong availability; review latency too')
ON CONFLICT (record_id) DO NOTHING;

-- A. Inspect raw evidence before interpreting it.
SELECT record_id, scope, signal, state, context, observed_at
FROM day_110_sre_fundamentals_records
ORDER BY observed_at, record_id;

-- B. Apply the same review threshold implemented in the four language examples.
SELECT record_id, scope, signal, state, context
FROM day_110_sre_fundamentals_records
WHERE signal < 99.9
ORDER BY signal DESC, record_id;

-- C. Summarize the observations by state for operational reporting.
SELECT state, COUNT(*) AS record_count, ROUND(AVG(signal)::numeric, 2) AS average_signal
FROM day_110_sre_fundamentals_records
GROUP BY state
ORDER BY record_count DESC, state;

-- D. Support the common threshold-and-state investigation query.
CREATE INDEX IF NOT EXISTS idx_day_110_sre_fundamentals_records_signal_state
    ON day_110_sre_fundamentals_records (signal, state);

-- Discussion: decide which dimensions (service, environment, region, owner, time)
-- should be indexed or filtered in a real system; avoid unnecessary high-cardinality indexes.
