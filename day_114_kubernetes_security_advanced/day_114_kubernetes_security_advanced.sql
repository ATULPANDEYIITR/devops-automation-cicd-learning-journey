-- Day 114: Kubernetes Security Advanced | PostgreSQL learning exercise
-- Metric: admission or runtime policy violation count; review when signal >= 1.
-- Synthetic evidence only. Use a disposable learning database.

CREATE TABLE IF NOT EXISTS day_114_kubernetes_security_advanced_records (
    record_id VARCHAR(120) PRIMARY KEY,
    scope VARCHAR(160) NOT NULL,
    signal DOUBLE PRECISION NOT NULL CHECK (signal >= 0),
    state VARCHAR(60) NOT NULL,
    context TEXT NOT NULL,
    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Repeatable seed data: record IDs make repeated runs idempotent.
INSERT INTO day_114_kubernetes_security_advanced_records (record_id, scope, signal, state, context)
VALUES
    ('privileged-pod', 'payments-namespace', 2, 'DENY', 'privileged container and host namespace requested'),
    ('restricted-pod', 'catalog-namespace', 0, 'ALLOW', 'restricted security context satisfies policy'),
    ('unbounded-workload', 'batch-namespace', 1, 'DENY', 'resource limits are missing'),
    ('signed-image', 'platform-namespace', 0, 'ALLOW', 'image signature and identity are accepted')
ON CONFLICT (record_id) DO NOTHING;

-- Inspect the evidence before applying policy.
SELECT record_id, scope, signal, state, context, observed_at
FROM day_114_kubernetes_security_advanced_records
ORDER BY observed_at, record_id;

-- Apply the same threshold implemented in the four source examples.
SELECT record_id, scope, signal, state, context
FROM day_114_kubernetes_security_advanced_records
WHERE signal >= 1
ORDER BY signal DESC, record_id;

-- Summarize the distribution for operational review.
SELECT state, COUNT(*) AS record_count,
       ROUND(AVG(signal)::numeric, 2) AS average_signal
FROM day_114_kubernetes_security_advanced_records
GROUP BY state
ORDER BY record_count DESC, state;

-- Index the fields used by the threshold and state review.
CREATE INDEX IF NOT EXISTS idx_day_114_kubernetes_security_advanced_records_signal_state
    ON day_114_kubernetes_security_advanced_records (signal, state);
