-- Day 118: Disaster Recovery | PostgreSQL learning exercise
-- Metric: observed recovery time in minutes; review when signal >= 60.
-- Synthetic sample data only; run in a disposable database.
CREATE TABLE IF NOT EXISTS day_118_disaster_recovery_records(
 record_id VARCHAR(120) PRIMARY KEY,
 scope VARCHAR(160) NOT NULL,
 signal DOUBLE PRECISION NOT NULL CHECK(signal>=0),
 state VARCHAR(60) NOT NULL,
 context TEXT NOT NULL,
 observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO day_118_disaster_recovery_records(record_id,scope,signal,state,context) VALUES
('primary-database','database',38,'WITHIN_RTO','restore completed inside the 60-minute objective'),
('object-storage','object-store',92,'RTO_BREACH','recovery took longer than objective'),
('identity-service','identity',54,'WATCH','recovery close to the objective boundary'),
('message-broker','messaging',21,'WITHIN_RTO','replica promoted and backlog replayed')
ON CONFLICT(record_id) DO NOTHING;
-- Inspect captured evidence.
SELECT record_id,scope,signal,state,context,observed_at FROM day_118_disaster_recovery_records
ORDER BY observed_at,record_id;
-- Apply the same policy threshold as the four language examples.
SELECT record_id,scope,signal,state,context FROM day_118_disaster_recovery_records
WHERE signal >= 60 ORDER BY signal DESC,record_id;
-- Summarize state distribution and create an index for review queries.
SELECT state,COUNT(*) AS record_count,ROUND(AVG(signal)::numeric,2) AS average_signal
FROM day_118_disaster_recovery_records GROUP BY state ORDER BY record_count DESC,state;
CREATE INDEX IF NOT EXISTS idx_day_118_disaster_recovery_records_signal_state ON day_118_disaster_recovery_records(signal,state);
