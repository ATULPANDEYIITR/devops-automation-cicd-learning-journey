/*
 * Prometheus Metrics Collection Database
 *
 * PostgreSQL 14+
 *
 * Features:
 * - Metric registry.
 * - Counter, Gauge and Histogram storage.
 * - Metric observations.
 * - Metric aggregation.
 * - PromQL-inspired query operations.
 * - Input validation and transactional updates.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS monitoring;

CREATE TABLE IF NOT EXISTS monitoring.metric_registry (
    metric_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    metric_name VARCHAR(200) NOT NULL UNIQUE,

    metric_type VARCHAR(20) NOT NULL,

    help_text TEXT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_metric_type
        CHECK (
            metric_type IN ('counter', 'gauge', 'histogram')
        ),

    CONSTRAINT valid_metric_name
        CHECK (
            metric_name ~ '^[a-zA-Z_:][a-zA-Z0-9_:]*$'
        ),

    CONSTRAINT valid_help_text
        CHECK (
            help_text !~ E'[\r\n]'
        )
);

CREATE TABLE IF NOT EXISTS monitoring.metric_samples (
    sample_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    metric_id BIGINT NOT NULL
        REFERENCES monitoring.metric_registry(metric_id)
        ON DELETE CASCADE,

    metric_value DOUBLE PRECISION NOT NULL,

    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT finite_metric_value
        CHECK (
            metric_value NOT IN (
                'Infinity'::DOUBLE PRECISION,
                '-Infinity'::DOUBLE PRECISION,
                'NaN'::DOUBLE PRECISION
            )
        )
);

CREATE INDEX IF NOT EXISTS idx_metric_samples_metric_time
ON monitoring.metric_samples (
    metric_id,
    observed_at DESC
);

CREATE OR REPLACE FUNCTION monitoring.register_metric(
    p_name VARCHAR,
    p_type VARCHAR,
    p_help TEXT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_metric_id BIGINT;
BEGIN
    IF p_name IS NULL
       OR p_name !~ '^[a-zA-Z_:][a-zA-Z0-9_:]*$' THEN
        RAISE EXCEPTION 'Invalid metric name';
    END IF;

    IF p_type NOT IN ('counter', 'gauge', 'histogram') THEN
        RAISE EXCEPTION 'Unsupported metric type';
    END IF;

    IF p_help IS NULL OR p_help ~ E'[\r\n]' THEN
        RAISE EXCEPTION 'Invalid metric help text';
    END IF;

    INSERT INTO monitoring.metric_registry (
        metric_name,
        metric_type,
        help_text
    )
    VALUES (
        p_name,
        p_type,
        p_help
    )
    RETURNING metric_id INTO v_metric_id;

    RETURN v_metric_id;

EXCEPTION
    WHEN unique_violation THEN
        RAISE EXCEPTION 'Metric already registered: %', p_name;
END;
$$;

CREATE OR REPLACE FUNCTION monitoring.record_metric(
    p_name VARCHAR,
    p_value DOUBLE PRECISION
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    v_metric_id BIGINT;
    v_metric_type VARCHAR;
    v_previous DOUBLE PRECISION;
BEGIN
    IF p_value IS NULL
       OR p_value IN (
           'Infinity'::DOUBLE PRECISION,
           '-Infinity'::DOUBLE PRECISION,
           'NaN'::DOUBLE PRECISION
       ) THEN
        RAISE EXCEPTION 'Metric value must be finite';
    END IF;

    SELECT metric_id, metric_type
    INTO v_metric_id, v_metric_type
    FROM monitoring.metric_registry
    WHERE metric_name = p_name
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Metric not registered: %', p_name;
    END IF;

    IF v_metric_type = 'counter' AND p_value < 0 THEN
        RAISE EXCEPTION 'Counter increments cannot be negative';
    END IF;

    IF v_metric_type = 'histogram' AND p_value < 0 THEN
        RAISE EXCEPTION 'Histogram observations cannot be negative';
    END IF;

    IF v_metric_type = 'gauge' THEN
        INSERT INTO monitoring.metric_samples (
            metric_id,
            metric_value
        )
        VALUES (
            v_metric_id,
            p_value
        );

    ELSE
        INSERT INTO monitoring.metric_samples (
            metric_id,
            metric_value
        )
        VALUES (
            v_metric_id,
            p_value
        );
    END IF;
END;
$$;

CREATE OR REPLACE VIEW monitoring.metric_summary AS
SELECT
    r.metric_id,
    r.metric_name,
    r.metric_type,
    COUNT(s.sample_id) AS sample_count,
    COALESCE(SUM(s.metric_value), 0) AS total_value,
    COALESCE(AVG(s.metric_value), 0) AS average_value,
    MAX(s.observed_at) AS last_observed_at
FROM monitoring.metric_registry r
LEFT JOIN monitoring.metric_samples s
    ON r.metric_id = s.metric_id
GROUP BY
    r.metric_id,
    r.metric_name,
    r.metric_type;

CREATE OR REPLACE FUNCTION monitoring.query_metric(
    p_name VARCHAR,
    p_start TIMESTAMPTZ DEFAULT NOW() - INTERVAL '1 hour',
    p_end TIMESTAMPTZ DEFAULT NOW()
)
RETURNS TABLE (
    metric_name VARCHAR,
    metric_type VARCHAR,
    sample_count BIGINT,
    total_value DOUBLE PRECISION,
    average_value DOUBLE PRECISION,
    latest_value DOUBLE PRECISION
)
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
    IF p_start IS NULL OR p_end IS NULL OR p_start > p_end THEN
        RAISE EXCEPTION 'Invalid query time range';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM monitoring.metric_registry r
        WHERE r.metric_name = p_name
    ) THEN
        RAISE EXCEPTION 'Metric not found: %', p_name;
    END IF;

    RETURN QUERY
    SELECT
        r.metric_name,
        r.metric_type,
        COUNT(s.sample_id)::BIGINT,
        COALESCE(SUM(s.metric_value), 0),
        COALESCE(AVG(s.metric_value), 0),
        (
            SELECT latest.metric_value
            FROM monitoring.metric_samples latest
            WHERE latest.metric_id = r.metric_id
              AND latest.observed_at BETWEEN p_start AND p_end
            ORDER BY latest.observed_at DESC, latest.sample_id DESC
            LIMIT 1
        )
    FROM monitoring.metric_registry r
    LEFT JOIN monitoring.metric_samples s
        ON s.metric_id = r.metric_id
       AND s.observed_at BETWEEN p_start AND p_end
    WHERE r.metric_name = p_name
    GROUP BY r.metric_id, r.metric_name, r.metric_type;
END;
$$;

-- Register example application metrics.

SELECT monitoring.register_metric(
    'http_requests_total',
    'counter',
    'Total HTTP requests'
);

SELECT monitoring.register_metric(
    'active_connections',
    'gauge',
    'Currently active connections'
);

SELECT monitoring.register_metric(
    'request_duration_seconds',
    'histogram',
    'Request duration observations'
);

-- Record example metric samples.

SELECT monitoring.record_metric(
    'http_requests_total',
    10
);

SELECT monitoring.record_metric(
    'active_connections',
    5
);

SELECT monitoring.record_metric(
    'request_duration_seconds',
    0.12
);

SELECT monitoring.record_metric(
    'request_duration_seconds',
    0.25
);

-- Display registered metrics.

SELECT *
FROM monitoring.metric_registry
ORDER BY metric_id;

-- Display aggregated metrics.

SELECT *
FROM monitoring.metric_summary
ORDER BY metric_name;

-- Query an individual metric.

SELECT *
FROM monitoring.query_metric(
    'http_requests_total',
    NOW() - INTERVAL '1 hour',
    NOW()
);

COMMIT;
