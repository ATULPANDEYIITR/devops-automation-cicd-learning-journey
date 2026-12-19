-- Day 117: Multi-Cloud DevOps | PostgreSQL exercise
-- Metric: cross-cloud request latency in milliseconds; review when signal >= 250.
CREATE TABLE IF NOT EXISTS day_117_multi_cloud_devops_records(
 record_id VARCHAR(120) PRIMARY KEY,
 scope VARCHAR(160) NOT NULL,
 signal DOUBLE PRECISION NOT NULL CHECK(signal>=0),
 state VARCHAR(60) NOT NULL,
 context TEXT NOT NULL,
 observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
-- Synthetic idempotent sample set.
INSERT INTO day_117_multi_cloud_devops_records(record_id,scope,signal,state,context) VALUES
('aws-primary','aws/us-east',120,'HEALTHY','primary region within latency objective'),
('azure-secondary','azure/west-europe',290,'DEGRADED','inter-cloud route adds latency'),
('gcp-analytics','gcp/europe-west',180,'HEALTHY','analytics workload meets target'),
('cross-cloud-replica','aws-to-azure',410,'SLOW','replication path needs capacity review')
ON CONFLICT(record_id) DO NOTHING;
-- Inspect the evidence.
SELECT record_id,scope,signal,state,context,observed_at FROM day_117_multi_cloud_devops_records
ORDER BY observed_at,record_id;
-- Apply the same threshold as the four programs.
SELECT record_id,scope,signal,state,context FROM day_117_multi_cloud_devops_records
WHERE signal >= 250 ORDER BY signal DESC,record_id;
-- Summarize and index common review fields.
SELECT state,COUNT(*) AS records,ROUND(AVG(signal)::numeric,2) AS avg_signal
FROM day_117_multi_cloud_devops_records GROUP BY state ORDER BY records DESC,state;
CREATE INDEX IF NOT EXISTS idx_day_117_multi_cloud_devops_records_signal_state ON day_117_multi_cloud_devops_records(signal,state);
