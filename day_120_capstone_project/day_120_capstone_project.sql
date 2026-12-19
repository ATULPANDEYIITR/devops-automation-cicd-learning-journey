-- Day 120: Capstone Project | PostgreSQL learning exercise
-- Metric: release readiness score from 0 to 100; review when signal < 90.
-- Synthetic sample data only; run in a disposable database.
CREATE TABLE IF NOT EXISTS day_120_capstone_project_records(
 record_id VARCHAR(120) PRIMARY KEY,
 scope VARCHAR(160) NOT NULL,
 signal DOUBLE PRECISION NOT NULL CHECK(signal>=0),
 state VARCHAR(60) NOT NULL,
 context TEXT NOT NULL,
 observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO day_120_capstone_project_records(record_id,scope,signal,state,context) VALUES
('build-stage','CI-pipeline',96,'READY','tests and quality gates passed'),
('security-stage','security-gates',72,'BLOCKED','image scan and provenance checks incomplete'),
('gitops-stage','deployment-sync',94,'READY','desired state reconciled successfully'),
('recovery-stage','recovery-test',84,'REVIEW','restore evidence needs improvement')
ON CONFLICT(record_id) DO NOTHING;
-- Inspect captured evidence.
SELECT record_id,scope,signal,state,context,observed_at FROM day_120_capstone_project_records
ORDER BY observed_at,record_id;
-- Apply the same policy threshold as the four language examples.
SELECT record_id,scope,signal,state,context FROM day_120_capstone_project_records
WHERE signal < 90 ORDER BY signal DESC,record_id;
-- Summarize state distribution and create an index for review queries.
SELECT state,COUNT(*) AS record_count,ROUND(AVG(signal)::numeric,2) AS average_signal
FROM day_120_capstone_project_records GROUP BY state ORDER BY record_count DESC,state;
CREATE INDEX IF NOT EXISTS idx_day_120_capstone_project_records_signal_state ON day_120_capstone_project_records(signal,state);
