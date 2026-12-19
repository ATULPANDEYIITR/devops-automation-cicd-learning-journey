-- Day 111: DevSecOps | PostgreSQL learning exercise
-- Metric: security finding severity rank (1=low through 5=critical); review when signal >= 4.
-- All observations are synthetic. Use a disposable database for this exercise.

CREATE TABLE IF NOT EXISTS day_111_devsecops_records (
    record_id VARCHAR(120) PRIMARY KEY,
    scope VARCHAR(160) NOT NULL,
    signal DOUBLE PRECISION NOT NULL CHECK (signal >= 0),
    state VARCHAR(60) NOT NULL,
    context TEXT NOT NULL,
    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Idempotent seed: re-running the script will not duplicate sample records.
INSERT INTO day_111_devsecops_records (record_id, scope, signal, state, context)
VALUES
    ('dependency-audit', 'dependencies', 5, 'CRITICAL', 'known critical dependency advisory'),
    ('secret-scan', 'source-repository', 4, 'HIGH', 'possible credential pattern needs verification'),
    ('sast-review', 'application-code', 2, 'LOW', 'low-severity static analysis observation'),
    ('container-policy', 'build-image', 3, 'MEDIUM', 'base image requires routine patch review')
ON CONFLICT (record_id) DO NOTHING;

-- A. Inspect raw evidence before interpreting it.
SELECT record_id, scope, signal, state, context, observed_at
FROM day_111_devsecops_records
ORDER BY observed_at, record_id;

-- B. Apply the same review threshold implemented in the four language examples.
SELECT record_id, scope, signal, state, context
FROM day_111_devsecops_records
WHERE signal >= 4
ORDER BY signal DESC, record_id;

-- C. Summarize the observations by state for operational reporting.
SELECT state, COUNT(*) AS record_count, ROUND(AVG(signal)::numeric, 2) AS average_signal
FROM day_111_devsecops_records
GROUP BY state
ORDER BY record_count DESC, state;

-- D. Support the common threshold-and-state investigation query.
CREATE INDEX IF NOT EXISTS idx_day_111_devsecops_records_signal_state
    ON day_111_devsecops_records (signal, state);

-- Discussion: decide which dimensions (service, environment, region, owner, time)
-- should be indexed or filtered in a real system; avoid unnecessary high-cardinality indexes.
