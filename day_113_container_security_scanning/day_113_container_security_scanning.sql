-- Day 113: Container Security Scanning | PostgreSQL learning exercise
-- Metric: critical or high vulnerability count; review when signal >= 1.
-- Synthetic evidence only. Use a disposable learning database.

CREATE TABLE IF NOT EXISTS day_113_container_security_scanning_records (
    record_id VARCHAR(120) PRIMARY KEY,
    scope VARCHAR(160) NOT NULL,
    signal DOUBLE PRECISION NOT NULL CHECK (signal >= 0),
    state VARCHAR(60) NOT NULL,
    context TEXT NOT NULL,
    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Repeatable seed data: record IDs make repeated runs idempotent.
INSERT INTO day_113_container_security_scanning_records (record_id, scope, signal, state, context)
VALUES
    ('api-image', 'registry/api:1.4', 3, 'BLOCK', 'critical package vulnerability detected'),
    ('web-image', 'registry/web:2.1', 0, 'PASS', 'no critical or high findings in sample'),
    ('worker-image', 'registry/worker:3.0', 1, 'REVIEW', 'one high finding requires triage'),
    ('agent-image', 'registry/agent:1.8', 0, 'PASS', 'base image meets the sample threshold')
ON CONFLICT (record_id) DO NOTHING;

-- Inspect the evidence before applying policy.
SELECT record_id, scope, signal, state, context, observed_at
FROM day_113_container_security_scanning_records
ORDER BY observed_at, record_id;

-- Apply the same threshold implemented in the four source examples.
SELECT record_id, scope, signal, state, context
FROM day_113_container_security_scanning_records
WHERE signal >= 1
ORDER BY signal DESC, record_id;

-- Summarize the distribution for operational review.
SELECT state, COUNT(*) AS record_count,
       ROUND(AVG(signal)::numeric, 2) AS average_signal
FROM day_113_container_security_scanning_records
GROUP BY state
ORDER BY record_count DESC, state;

-- Index the fields used by the threshold and state review.
CREATE INDEX IF NOT EXISTS idx_day_113_container_security_scanning_records_signal_state
    ON day_113_container_security_scanning_records (signal, state);
