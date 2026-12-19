-- Day 119: Enterprise DevOps Architecture | PostgreSQL learning exercise
-- Metric: change failure rate percentage; review when signal >= 15.
-- Synthetic sample data only; run in a disposable database.
CREATE TABLE IF NOT EXISTS day_119_enterprise_devops_architecture_records(
 record_id VARCHAR(120) PRIMARY KEY,
 scope VARCHAR(160) NOT NULL,
 signal DOUBLE PRECISION NOT NULL CHECK(signal>=0),
 state VARCHAR(60) NOT NULL,
 context TEXT NOT NULL,
 observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO day_119_enterprise_devops_architecture_records(record_id,scope,signal,state,context) VALUES
('payments-release','payments-domain',21,'ELEVATED','release required emergency remediation'),
('customer-portal','digital-channel',8,'NORMAL','release passed verification'),
('data-platform','analytics-domain',17,'ELEVATED','configuration drift caused rollback'),
('identity-release','shared-services',4,'NORMAL','small batch with automated checks')
ON CONFLICT(record_id) DO NOTHING;
-- Inspect captured evidence.
SELECT record_id,scope,signal,state,context,observed_at FROM day_119_enterprise_devops_architecture_records
ORDER BY observed_at,record_id;
-- Apply the same policy threshold as the four language examples.
SELECT record_id,scope,signal,state,context FROM day_119_enterprise_devops_architecture_records
WHERE signal >= 15 ORDER BY signal DESC,record_id;
-- Summarize state distribution and create an index for review queries.
SELECT state,COUNT(*) AS record_count,ROUND(AVG(signal)::numeric,2) AS average_signal
FROM day_119_enterprise_devops_architecture_records GROUP BY state ORDER BY record_count DESC,state;
CREATE INDEX IF NOT EXISTS idx_day_119_enterprise_devops_architecture_records_signal_state ON day_119_enterprise_devops_architecture_records(signal,state);
