-- Day 112: Supply Chain Security | PostgreSQL learning exercise
-- Metric: artifact risk score from 0 (low) to 100 (high); review when signal >= 70.
-- Synthetic evidence only. Use a disposable learning database.

CREATE TABLE IF NOT EXISTS day_112_supply_chain_security_records (
    record_id VARCHAR(120) PRIMARY KEY,
    scope VARCHAR(160) NOT NULL,
    signal DOUBLE PRECISION NOT NULL CHECK (signal >= 0),
    state VARCHAR(60) NOT NULL,
    context TEXT NOT NULL,
    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Repeatable seed data: record IDs make repeated runs idempotent.
INSERT INTO day_112_supply_chain_security_records (record_id, scope, signal, state, context)
VALUES
    ('release-api', 'api-service', 88, 'UNVERIFIED', 'provenance statement is missing'),
    ('release-web', 'web-frontend', 24, 'VERIFIED', 'signed artifact and build attestation found'),
    ('release-worker', 'async-worker', 73, 'REVIEW', 'dependency inventory contains an unresolved item'),
    ('release-cli', 'deployment-cli', 12, 'VERIFIED', 'digest and signature match expected values')
ON CONFLICT (record_id) DO NOTHING;

-- Inspect the evidence before applying policy.
SELECT record_id, scope, signal, state, context, observed_at
FROM day_112_supply_chain_security_records
ORDER BY observed_at, record_id;

-- Apply the same threshold implemented in the four source examples.
SELECT record_id, scope, signal, state, context
FROM day_112_supply_chain_security_records
WHERE signal >= 70
ORDER BY signal DESC, record_id;

-- Summarize the distribution for operational review.
SELECT state, COUNT(*) AS record_count,
       ROUND(AVG(signal)::numeric, 2) AS average_signal
FROM day_112_supply_chain_security_records
GROUP BY state
ORDER BY record_count DESC, state;

-- Index the fields used by the threshold and state review.
CREATE INDEX IF NOT EXISTS idx_day_112_supply_chain_security_records_signal_state
    ON day_112_supply_chain_security_records (signal, state);
