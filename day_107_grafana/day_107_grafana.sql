/*
=========================================================
GRAFANA DASHBOARDS, ALERTS AND VISUALIZATION
PostgreSQL 14+

Features:
1. Metric storage
2. Metric validation
3. Dashboard aggregation
4. Service-level statistics
5. Alert threshold configuration
6. Alert evaluation
7. Grafana-compatible SQL queries
8. Time-series visualization
=========================================================
*/

-- =====================================================
-- 1. CREATE SCHEMA
-- =====================================================

CREATE SCHEMA IF NOT EXISTS monitoring;

SET search_path TO monitoring, public;


-- =====================================================
-- 2. METRIC COLLECTION TABLE
-- =====================================================

CREATE TABLE IF NOT EXISTS metrics (

    metric_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    service_name VARCHAR(100) NOT NULL,

    response_time_ms NUMERIC(12, 3) NOT NULL,

    status_code INTEGER NOT NULL,

    cpu_usage NUMERIC(5, 2) NOT NULL,

    memory_usage NUMERIC(5, 2) NOT NULL,

    CONSTRAINT valid_service_name
        CHECK (LENGTH(TRIM(service_name)) > 0),

    CONSTRAINT valid_response_time
        CHECK (response_time_ms >= 0),

    CONSTRAINT valid_status_code
        CHECK (status_code BETWEEN 100 AND 599),

    CONSTRAINT valid_cpu_usage
        CHECK (cpu_usage BETWEEN 0 AND 100),

    CONSTRAINT valid_memory_usage
        CHECK (memory_usage BETWEEN 0 AND 100)
);


-- =====================================================
-- 3. INDEXES FOR TIME-SERIES QUERIES
-- =====================================================

CREATE INDEX IF NOT EXISTS idx_metrics_recorded_at
ON metrics (recorded_at DESC);

CREATE INDEX IF NOT EXISTS idx_metrics_service_time
ON metrics (service_name, recorded_at DESC);


-- =====================================================
-- 4. ALERT THRESHOLD CONFIGURATION
-- =====================================================

CREATE TABLE IF NOT EXISTS alert_thresholds (

    threshold_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    metric_name VARCHAR(50) NOT NULL UNIQUE,

    threshold_value NUMERIC(12, 3) NOT NULL,

    severity VARCHAR(20) NOT NULL,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    CONSTRAINT valid_metric_name
        CHECK (
            metric_name IN (
                'response_time',
                'error_rate',
                'cpu_usage',
                'memory_usage'
            )
        ),

    CONSTRAINT valid_threshold
        CHECK (threshold_value >= 0),

    CONSTRAINT valid_severity
        CHECK (
            severity IN (
                'INFO',
                'WARNING',
                'CRITICAL'
            )
        ),

    CONSTRAINT valid_percentage_threshold
        CHECK (
            metric_name NOT IN (
                'error_rate',
                'cpu_usage',
                'memory_usage'
            )
            OR threshold_value <= 100
        )
);


-- =====================================================
-- 5. INSERT DEFAULT THRESHOLDS
-- =====================================================

INSERT INTO alert_thresholds (
    metric_name,
    threshold_value,
    severity
)
VALUES
    ('response_time', 500, 'WARNING'),
    ('error_rate', 5, 'CRITICAL'),
    ('cpu_usage', 80, 'WARNING'),
    ('memory_usage', 85, 'WARNING')

ON CONFLICT (metric_name)
DO NOTHING;


-- =====================================================
-- 6. SAMPLE METRIC COLLECTION
-- =====================================================

INSERT INTO metrics (
    recorded_at,
    service_name,
    response_time_ms,
    status_code,
    cpu_usage,
    memory_usage
)
VALUES

(
    '2026-12-16 10:00:00+00',
    'api-service',
    120,
    200,
    45,
    60
),

(
    '2026-12-16 10:01:00+00',
    'api-service',
    650,
    500,
    85,
    75
),

(
    '2026-12-16 10:02:00+00',
    'database',
    300,
    200,
    70,
    90
),

(
    '2026-12-16 10:03:00+00',
    'database',
    700,
    503,
    90,
    95
),

(
    '2026-12-16 10:04:00+00',
    'api-service',
    250,
    200,
    55,
    65
);


-- =====================================================
-- 7. OVERALL DASHBOARD VIEW
-- =====================================================

CREATE OR REPLACE VIEW dashboard_overview AS

SELECT

    COUNT(*) AS total_requests,

    ROUND(
        AVG(response_time_ms),
        2
    ) AS average_response_time_ms,

    ROUND(
        COUNT(*) FILTER (
            WHERE status_code >= 500
        )::NUMERIC
        / NULLIF(COUNT(*), 0) * 100,
        2
    ) AS error_rate_percent,

    ROUND(
        AVG(cpu_usage),
        2
    ) AS average_cpu_usage,

    ROUND(
        AVG(memory_usage),
        2
    ) AS average_memory_usage

FROM metrics;


-- =====================================================
-- 8. SERVICE-LEVEL DASHBOARD VIEW
-- =====================================================

CREATE OR REPLACE VIEW service_dashboard AS

SELECT

    service_name,

    COUNT(*) AS total_requests,

    ROUND(
        AVG(response_time_ms),
        2
    ) AS average_response_time_ms,

    ROUND(
        COUNT(*) FILTER (
            WHERE status_code >= 500
        )::NUMERIC
        / NULLIF(COUNT(*), 0) * 100,
        2
    ) AS error_rate_percent,

    ROUND(
        AVG(cpu_usage),
        2
    ) AS average_cpu_usage,

    ROUND(
        AVG(memory_usage),
        2
    ) AS average_memory_usage

FROM metrics

GROUP BY service_name;


-- =====================================================
-- 9. TIME-SERIES VISUALIZATION QUERY
-- Grafana: Time series panel
-- =====================================================

SELECT

    recorded_at AS time,

    service_name,

    ROUND(
        AVG(response_time_ms),
        2
    ) AS average_response_time_ms

FROM metrics

WHERE
    $__timeFilter(recorded_at)

GROUP BY
    recorded_at,
    service_name

ORDER BY
    recorded_at ASC;


-- =====================================================
-- 10. ERROR RATE VISUALIZATION QUERY
-- Grafana: Stat / Time series panel
-- =====================================================

SELECT

    recorded_at AS time,

    ROUND(
        COUNT(*) FILTER (
            WHERE status_code >= 500
        )::NUMERIC
        / NULLIF(COUNT(*), 0) * 100,
        2
    ) AS error_rate_percent

FROM metrics

WHERE
    $__timeFilter(recorded_at)

GROUP BY
    recorded_at

ORDER BY
    recorded_at ASC;


-- =====================================================
-- 11. CPU AND MEMORY VISUALIZATION QUERY
-- Grafana: Time series panel
-- =====================================================

SELECT

    recorded_at AS time,

    service_name,

    ROUND(AVG(cpu_usage), 2) AS cpu_usage,

    ROUND(AVG(memory_usage), 2) AS memory_usage

FROM metrics

WHERE
    $__timeFilter(recorded_at)

GROUP BY
    recorded_at,
    service_name

ORDER BY
    recorded_at ASC;


-- =====================================================
-- 12. ALERT EVALUATION VIEW
-- =====================================================

CREATE OR REPLACE VIEW active_alerts AS

WITH overall_metrics AS (

    SELECT
        AVG(response_time_ms) AS response_time,

        COUNT(*) FILTER (
            WHERE status_code >= 500
        )::NUMERIC
        / NULLIF(COUNT(*), 0) * 100 AS error_rate,

        AVG(cpu_usage) AS cpu_usage,

        AVG(memory_usage) AS memory_usage

    FROM metrics
)

SELECT

    t.metric_name,

    CASE t.metric_name

        WHEN 'response_time'
            THEN o.response_time

        WHEN 'error_rate'
            THEN o.error_rate

        WHEN 'cpu_usage'
            THEN o.cpu_usage

        WHEN 'memory_usage'
            THEN o.memory_usage

    END AS actual_value,

    t.threshold_value,

    t.severity,

    'THRESHOLD_EXCEEDED' AS alert_status

FROM alert_thresholds t

CROSS JOIN overall_metrics o

WHERE

    t.enabled = TRUE

    AND CASE t.metric_name

        WHEN 'response_time'
            THEN o.response_time

        WHEN 'error_rate'
            THEN o.error_rate

        WHEN 'cpu_usage'
            THEN o.cpu_usage

        WHEN 'memory_usage'
            THEN o.memory_usage

    END > t.threshold_value;


-- =====================================================
-- 13. ALERT HISTORY TABLE
-- =====================================================

CREATE TABLE IF NOT EXISTS alert_history (

    alert_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    metric_name VARCHAR(50) NOT NULL,

    actual_value NUMERIC(12, 3) NOT NULL,

    threshold_value NUMERIC(12, 3) NOT NULL,

    severity VARCHAR(20) NOT NULL,

    triggered_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);


-- =====================================================
-- 14. ALERT GENERATION PROCEDURE
-- =====================================================

CREATE OR REPLACE PROCEDURE generate_alerts()

LANGUAGE plpgsql

AS $$

BEGIN

    INSERT INTO alert_history (
        metric_name,
        actual_value,
        threshold_value,
        severity
    )

    SELECT

        metric_name,

        actual_value,

        threshold_value,

        severity

    FROM active_alerts;

END;

$$;


-- =====================================================
-- 15. DASHBOARD EXECUTION
-- =====================================================

-- Overall statistics
SELECT * FROM dashboard_overview;

-- Individual service statistics
SELECT * FROM service_dashboard;

-- Currently active alerts
SELECT * FROM active_alerts;

-- Generate alert history records
CALL generate_alerts();

-- Historical alerts
SELECT *
FROM alert_history
ORDER BY triggered_at DESC;

-- Grafana dashboard query:
-- Use PostgreSQL as a Grafana data source.
-- Replace $__timeFilter with the Grafana time-range
-- macro in queries executed by Grafana.
