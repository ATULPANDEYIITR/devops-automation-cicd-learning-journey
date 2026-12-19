-- Day 115: Platform Engineering | PostgreSQL exercise
-- Metric: developer platform request lead time in minutes; review when signal >= 30.
CREATE TABLE IF NOT EXISTS day_115_platform_engineering_records(
 record_id VARCHAR(120) PRIMARY KEY,
 scope VARCHAR(160) NOT NULL,
 signal DOUBLE PRECISION NOT NULL CHECK(signal>=0),
 state VARCHAR(60) NOT NULL,
 context TEXT NOT NULL,
 observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
-- Synthetic idempotent sample set.
INSERT INTO day_115_platform_engineering_records(record_id,scope,signal,state,context) VALUES
('golden-path-api','service-template',12,'ON_TRACK','standard service template provisioned'),
('custom-cluster','cluster-request',74,'SLOW','manual approvals create a queue'),
('preview-env','preview-environment',18,'ON_TRACK','environment created from a reusable template'),
('database-request','database-service',42,'SLOW','team waits for a manual ticket')
ON CONFLICT(record_id) DO NOTHING;
-- Inspect the evidence.
SELECT record_id,scope,signal,state,context,observed_at FROM day_115_platform_engineering_records
ORDER BY observed_at,record_id;
-- Apply the same threshold as the four programs.
SELECT record_id,scope,signal,state,context FROM day_115_platform_engineering_records
WHERE signal >= 30 ORDER BY signal DESC,record_id;
-- Summarize and index common review fields.
SELECT state,COUNT(*) AS records,ROUND(AVG(signal)::numeric,2) AS avg_signal
FROM day_115_platform_engineering_records GROUP BY state ORDER BY records DESC,state;
CREATE INDEX IF NOT EXISTS idx_day_115_platform_engineering_records_signal_state ON day_115_platform_engineering_records(signal,state);
