-- Day 116: Self-Service Infrastructure | PostgreSQL exercise
-- Metric: failed self-service provisioning percentage; review when signal >= 10.
CREATE TABLE IF NOT EXISTS day_116_self_service_infrastructure_records(
 record_id VARCHAR(120) PRIMARY KEY,
 scope VARCHAR(160) NOT NULL,
 signal DOUBLE PRECISION NOT NULL CHECK(signal>=0),
 state VARCHAR(60) NOT NULL,
 context TEXT NOT NULL,
 observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
-- Synthetic idempotent sample set.
INSERT INTO day_116_self_service_infrastructure_records(record_id,scope,signal,state,context) VALUES
('dev-environment','development',2,'HEALTHY','template completed with standard policy'),
('staging-database','staging',18,'DEGRADED','quota and configuration validation failures'),
('preview-stack','preview',0,'HEALTHY','ephemeral environment created successfully'),
('test-cluster','testing',9,'WATCH','failure rate approaches the alert threshold')
ON CONFLICT(record_id) DO NOTHING;
-- Inspect the evidence.
SELECT record_id,scope,signal,state,context,observed_at FROM day_116_self_service_infrastructure_records
ORDER BY observed_at,record_id;
-- Apply the same threshold as the four programs.
SELECT record_id,scope,signal,state,context FROM day_116_self_service_infrastructure_records
WHERE signal >= 10 ORDER BY signal DESC,record_id;
-- Summarize and index common review fields.
SELECT state,COUNT(*) AS records,ROUND(AVG(signal)::numeric,2) AS avg_signal
FROM day_116_self_service_infrastructure_records GROUP BY state ORDER BY records DESC,state;
CREATE INDEX IF NOT EXISTS idx_day_116_self_service_infrastructure_records_signal_state ON day_116_self_service_infrastructure_records(signal,state);
