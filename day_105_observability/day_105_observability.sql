/*
    OBSERVABILITY PLATFORM
    PostgreSQL 15+

    Components:
    1. Structured application logs
    2. Counter, gauge, and histogram metrics
    3. Distributed traces and spans
    4. Telemetry aggregation
    5. Query views and reporting functions

    Security:
    - Parameterized database functions.
    - Input validation.
    - Constraints and foreign keys.
    - Restricted application permissions.
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS observability;

CREATE TABLE IF NOT EXISTS observability.services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_name VARCHAR(128) NOT NULL UNIQUE,
    environment VARCHAR(64) NOT NULL DEFAULT 'development',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_service_name
        CHECK (BTRIM(service_name) <> '')
);

CREATE TABLE IF NOT EXISTS observability.logs (
    log_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES observability.services(service_id),

    timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    level VARCHAR(10) NOT NULL,

    message TEXT NOT NULL,

    attributes JSONB NOT NULL DEFAULT '{}'::jsonb,

    CONSTRAINT valid_log_level
        CHECK (
            level IN (
                'DEBUG',
                'INFO',
                'WARNING',
                'ERROR',
                'CRITICAL'
            )
        ),

    CONSTRAINT valid_log_message
        CHECK (
            LENGTH(BTRIM(message)) BETWEEN 1 AND 10000
        ),

    CONSTRAINT valid_log_attributes
        CHECK (
            jsonb_typeof(attributes) = 'object'
        )
);

CREATE TABLE IF NOT EXISTS observability.metric_definitions (
    metric_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES observability.services(service_id),

    metric_name VARCHAR(128) NOT NULL,

    metric_type VARCHAR(20) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_metric_name
        CHECK (BTRIM(metric_name) <> ''),

    CONSTRAINT valid_metric_type
        CHECK (
            metric_type IN (
                'counter',
                'gauge',
                'histogram'
            )
        ),

    UNIQUE (service_id, metric_name, metric_type)
);

CREATE TABLE IF NOT EXISTS observability.metric_samples (
    sample_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    metric_id BIGINT NOT NULL
        REFERENCES observability.metric_definitions(metric_id)
        ON DELETE CASCADE,

    recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    metric_value DOUBLE PRECISION NOT NULL,

    labels JSONB NOT NULL DEFAULT '{}'::jsonb,

    CONSTRAINT finite_metric_value
        CHECK (
            metric_value > '-Infinity'::FLOAT8
            AND metric_value < 'Infinity'::FLOAT8
        ),

    CONSTRAINT valid_metric_labels
        CHECK (
            jsonb_typeof(labels) = 'object'
        )
);

CREATE TABLE IF NOT EXISTS observability.traces (
    trace_id VARCHAR(64) PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES observability.services(service_id),

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    trace_attributes JSONB NOT NULL DEFAULT '{}'::jsonb,

    CONSTRAINT valid_trace_id
        CHECK (
            trace_id ~ '^[a-fA-F0-9]{16,64}$'
        )
);

CREATE TABLE IF NOT EXISTS observability.spans (
    span_id VARCHAR(32) PRIMARY KEY,

    trace_id VARCHAR(64) NOT NULL
        REFERENCES observability.traces(trace_id)
        ON DELETE CASCADE,

    parent_span_id VARCHAR(32),

    operation VARCHAR(128) NOT NULL,

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    ended_at TIMESTAMPTZ,

    status VARCHAR(20) NOT NULL DEFAULT 'IN_PROGRESS',

    attributes JSONB NOT NULL DEFAULT '{}'::jsonb,

    CONSTRAINT valid_span_id
        CHECK (span_id ~ '^[a-fA-F0-9]{16,32}$'),

    CONSTRAINT valid_operation
        CHECK (BTRIM(operation) <> ''),

    CONSTRAINT valid_span_status
        CHECK (
            status IN (
                'IN_PROGRESS',
                'OK',
                'ERROR'
            )
        ),

    CONSTRAINT valid_span_duration
        CHECK (
            ended_at IS NULL OR ended_at >= started_at
        ),

    CONSTRAINT valid_span_attributes
        CHECK (
            jsonb_typeof(attributes) = 'object'
        ),

    CONSTRAINT no_self_parent
        CHECK (
            parent_span_id IS NULL
            OR parent_span_id <> span_id
        ),

    CONSTRAINT valid_parent_span
        FOREIGN KEY (parent_span_id)
        REFERENCES observability.spans(span_id)
        DEFERRABLE INITIALLY DEFERRED
);

CREATE INDEX IF NOT EXISTS idx_logs_service_time
    ON observability.logs(service_id, timestamp DESC);

CREATE INDEX IF NOT EXISTS idx_logs_level
    ON observability.logs(level, timestamp DESC);

CREATE INDEX IF NOT EXISTS idx_logs_attributes
    ON observability.logs USING GIN(attributes);

CREATE INDEX IF NOT EXISTS idx_metrics_service
    ON observability.metric_definitions(service_id, metric_name);

CREATE INDEX IF NOT EXISTS idx_metric_samples_time
    ON observability.metric_samples(metric_id, recorded_at DESC);

CREATE INDEX IF NOT EXISTS idx_metric_samples_labels
    ON observability.metric_samples USING GIN(labels);

CREATE INDEX IF NOT EXISTS idx_spans_trace
    ON observability.spans(trace_id, started_at);

CREATE INDEX IF NOT EXISTS idx_spans_parent
    ON observability.spans(parent_span_id);

CREATE OR REPLACE FUNCTION observability.register_service(
    p_service_name VARCHAR,
    p_environment VARCHAR DEFAULT 'development'
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_service_id BIGINT;
BEGIN
    IF p_service_name IS NULL
       OR LENGTH(BTRIM(p_service_name)) = 0
       OR LENGTH(p_service_name) > 128 THEN
        RAISE EXCEPTION 'Invalid service name.';
    END IF;

    IF p_environment IS NULL
       OR LENGTH(BTRIM(p_environment)) = 0
       OR LENGTH(p_environment) > 64 THEN
        RAISE EXCEPTION 'Invalid environment.';
    END IF;

    INSERT INTO observability.services (
        service_name,
        environment
    )
    VALUES (
        p_service_name,
        p_environment
    )
    ON CONFLICT (service_name)
    DO UPDATE SET environment = EXCLUDED.environment
    RETURNING service_id INTO v_service_id;

    RETURN v_service_id;
END;
$$;

CREATE OR REPLACE FUNCTION observability.write_log(
    p_service_id BIGINT,
    p_level VARCHAR,
    p_message TEXT,
    p_attributes JSONB DEFAULT '{}'::jsonb
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_log_id BIGINT;
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM observability.services
        WHERE service_id = p_service_id
    ) THEN
        RAISE EXCEPTION 'Service does not exist.';
    END IF;

    IF p_level NOT IN (
        'DEBUG', 'INFO', 'WARNING', 'ERROR', 'CRITICAL'
    ) THEN
        RAISE EXCEPTION 'Invalid log level.';
    END IF;

    IF p_message IS NULL
       OR LENGTH(BTRIM(p_message)) = 0
       OR LENGTH(p_message) > 10000 THEN
        RAISE EXCEPTION 'Invalid log message.';
    END IF;

    IF p_attributes IS NULL
       OR jsonb_typeof(p_attributes) <> 'object'
       OR (
           SELECT COUNT(*)
           FROM jsonb_object_keys(p_attributes)
       ) > 50 THEN
        RAISE EXCEPTION 'Invalid log attributes.';
    END IF;

    INSERT INTO observability.logs (
        service_id,
        level,
        message,
        attributes
    )
    VALUES (
        p_service_id,
        p_level,
        p_message,
        p_attributes
    )
    RETURNING log_id INTO v_log_id;

    RETURN v_log_id;
END;
$$;

CREATE OR REPLACE FUNCTION observability.register_metric(
    p_service_id BIGINT,
    p_metric_name VARCHAR,
    p_metric_type VARCHAR
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_metric_id BIGINT;
BEGIN
    IF p_metric_name IS NULL
       OR LENGTH(BTRIM(p_metric_name)) = 0
       OR LENGTH(p_metric_name) > 128 THEN
        RAISE EXCEPTION 'Invalid metric name.';
    END IF;

    IF p_metric_type NOT IN (
        'counter', 'gauge', 'histogram'
    ) THEN
        RAISE EXCEPTION 'Invalid metric type.';
    END IF;

    INSERT INTO observability.metric_definitions (
        service_id,
        metric_name,
        metric_type
    )
    VALUES (
        p_service_id,
        p_metric_name,
        p_metric_type
    )
    ON CONFLICT (service_id, metric_name, metric_type)
    DO UPDATE SET metric_name = EXCLUDED.metric_name
    RETURNING metric_id INTO v_metric_id;

    RETURN v_metric_id;
END;
$$;

CREATE OR REPLACE FUNCTION observability.record_metric(
    p_metric_id BIGINT,
    p_value DOUBLE PRECISION,
    p_labels JSONB DEFAULT '{}'::jsonb
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_type VARCHAR;
    v_sample_id BIGINT;
    v_previous DOUBLE PRECISION;
BEGIN
    IF p_value IS NULL
       OR p_value <= '-Infinity'::FLOAT8
       OR p_value >= 'Infinity'::FLOAT8 THEN
        RAISE EXCEPTION 'Metric value must be finite.';
    END IF;

    IF p_labels IS NULL
       OR jsonb_typeof(p_labels) <> 'object'
       OR (
           SELECT COUNT(*)
           FROM jsonb_object_keys(p_labels)
       ) > 20 THEN
        RAISE EXCEPTION 'Invalid metric labels.';
    END IF;

    SELECT metric_type
    INTO v_type
    FROM observability.metric_definitions
    WHERE metric_id = p_metric_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Metric does not exist.';
    END IF;

    IF v_type = 'counter' THEN
        IF p_value < 0 THEN
            RAISE EXCEPTION 'Counter increments cannot be negative.';
        END IF;

        SELECT metric_value
        INTO v_previous
        FROM observability.metric_samples
        WHERE metric_id = p_metric_id
          AND labels = p_labels
        ORDER BY recorded_at DESC, sample_id DESC
        LIMIT 1;

        p_value := COALESCE(v_previous, 0) + p_value;
    END IF;

    INSERT INTO observability.metric_samples (
        metric_id,
        metric_value,
        labels
    )
    VALUES (
        p_metric_id,
        p_value,
        p_labels
    )
    RETURNING sample_id INTO v_sample_id;

    RETURN v_sample_id;
END;
$$;

CREATE OR REPLACE FUNCTION observability.start_trace(
    p_trace_id VARCHAR,
    p_service_id BIGINT,
    p_attributes JSONB DEFAULT '{}'::jsonb
)
RETURNS VARCHAR
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_trace_id IS NULL
       OR p_trace_id !~ '^[a-fA-F0-9]{16,64}$' THEN
        RAISE EXCEPTION 'Invalid trace ID.';
    END IF;

    INSERT INTO observability.traces (
        trace_id,
        service_id,
        trace_attributes
    )
    VALUES (
        p_trace_id,
        p_service_id,
        COALESCE(p_attributes, '{}'::jsonb)
    );

    RETURN p_trace_id;
END;
$$;

CREATE OR REPLACE FUNCTION observability.start_span(
    p_span_id VARCHAR,
    p_trace_id VARCHAR,
    p_operation VARCHAR,
    p_parent_span_id VARCHAR DEFAULT NULL,
    p_attributes JSONB DEFAULT '{}'::jsonb
)
RETURNS VARCHAR
LANGUAGE plpgsql
AS $$
DECLARE
    v_parent_trace VARCHAR;
BEGIN
    IF p_span_id IS NULL
       OR p_span_id !~ '^[a-fA-F0-9]{16,32}$' THEN
        RAISE EXCEPTION 'Invalid span ID.';
    END IF;

    IF p_operation IS NULL
       OR LENGTH(BTRIM(p_operation)) = 0
       OR LENGTH(p_operation) > 128 THEN
        RAISE EXCEPTION 'Invalid operation.';
    END IF;

    IF p_parent_span_id IS NOT NULL THEN
        SELECT trace_id
        INTO v_parent_trace
        FROM observability.spans
        WHERE span_id = p_parent_span_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Parent span does not exist.';
        END IF;

        IF v_parent_trace <> p_trace_id THEN
            RAISE EXCEPTION 'Parent trace ID mismatch.';
        END IF;
    END IF;

    INSERT INTO observability.spans (
        span_id,
        trace_id,
        parent_span_id,
        operation,
        attributes
    )
    VALUES (
        p_span_id,
        p_trace_id,
        p_parent_span_id,
        p_operation,
        COALESCE(p_attributes, '{}'::jsonb)
    );

    RETURN p_span_id;
END;
$$;

CREATE OR REPLACE FUNCTION observability.end_span(
    p_span_id VARCHAR,
    p_status VARCHAR DEFAULT 'OK'
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_status NOT IN ('OK', 'ERROR') THEN
        RAISE EXCEPTION 'Invalid span status.';
    END IF;

    UPDATE observability.spans
    SET
        ended_at = NOW(),
        status = p_status
    WHERE span_id = p_span_id
      AND ended_at IS NULL
      AND status = 'IN_PROGRESS';

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Span does not exist or has already ended.';
    END IF;
END;
$$;

CREATE OR REPLACE VIEW observability.metric_summary AS
SELECT
    d.metric_id,
    s.service_name,
    d.metric_name,
    d.metric_type,
    COUNT(m.sample_id) AS sample_count,
    COALESCE(SUM(m.metric_value), 0) AS total_value,
    AVG(m.metric_value) AS average_value,
    MIN(m.metric_value) AS minimum_value,
    MAX(m.metric_value) AS maximum_value,
    MAX(m.recorded_at) AS last_recorded_at
FROM observability.metric_definitions d
JOIN observability.services s
    ON s.service_id = d.service_id
LEFT JOIN observability.metric_samples m
    ON m.metric_id = d.metric_id
GROUP BY
    d.metric_id,
    s.service_name,
    d.metric_name,
    d.metric_type;

CREATE OR REPLACE VIEW observability.trace_summary AS
SELECT
    t.trace_id,
    s.service_name,
    t.started_at,
    COUNT(sp.span_id) AS span_count,
    COUNT(*) FILTER (
        WHERE sp.status = 'ERROR'
    ) AS error_span_count,
    MAX(sp.ended_at) AS completed_at,
    MAX(sp.ended_at) - MIN(sp.started_at) AS trace_duration
FROM observability.traces t
JOIN observability.services s
    ON s.service_id = t.service_id
LEFT JOIN observability.spans sp
    ON sp.trace_id = t.trace_id
GROUP BY
    t.trace_id,
    s.service_name,
    t.started_at;

CREATE OR REPLACE VIEW observability.error_logs AS
SELECT
    l.log_id,
    s.service_name,
    l.timestamp,
    l.level,
    l.message,
    l.attributes
FROM observability.logs l
JOIN observability.services s
    ON s.service_id = l.service_id
WHERE l.level IN ('ERROR', 'CRITICAL');

-- Demonstration dataset.

DO $$
DECLARE
    v_service BIGINT;
    v_counter BIGINT;
    v_gauge BIGINT;
    v_histogram BIGINT;
    v_trace VARCHAR := 'abcdef0123456789abcdef0123456789';
BEGIN
    v_service := observability.register_service(
        'observability-demo',
        'development'
    );

    PERFORM observability.write_log(
        v_service,
        'INFO',
        'Application started',
        '{"environment": "development"}'::jsonb
    );

    PERFORM observability.write_log(
        v_service,
        'WARNING',
        'High response latency detected',
        '{"endpoint": "/api/orders"}'::jsonb
    );

    v_counter := observability.register_metric(
        v_service,
        'http_requests_total',
        'counter'
    );

    v_gauge := observability.register_metric(
        v_service,
        'active_connections',
        'gauge'
    );

    v_histogram := observability.register_metric(
        v_service,
        'request_duration_ms',
        'histogram'
    );

    PERFORM observability.record_metric(
        v_counter,
        1,
        '{"method": "GET", "status": "200"}'::jsonb
    );

    PERFORM observability.record_metric(
        v_counter,
        1,
        '{"method": "POST", "status": "500"}'::jsonb
    );

    PERFORM observability.record_metric(
        v_gauge,
        12
    );

    PERFORM observability.record_metric(v_histogram, 120);
    PERFORM observability.record_metric(v_histogram, 150);
    PERFORM observability.record_metric(v_histogram, 180);
    PERFORM observability.record_metric(v_histogram, 220);
    PERFORM observability.record_metric(v_histogram, 300);

    PERFORM observability.start_trace(
        v_trace,
        v_service
    );

    PERFORM observability.start_span(
        '1111111111111111',
        v_trace,
        'handle_request'
    );

    PERFORM observability.start_span(
        '2222222222222222',
        v_trace,
        'database_query',
        '1111111111111111'
    );

    PERFORM observability.end_span(
        '2222222222222222',
        'OK'
    );

    PERFORM observability.end_span(
        '1111111111111111',
        'OK'
    );
END;
$$;

COMMIT;

-- Reporting queries.

SELECT *
FROM observability.logs
ORDER BY timestamp DESC;

SELECT *
FROM observability.metric_summary
ORDER BY metric_name;

SELECT *
FROM observability.trace_summary
ORDER BY started_at DESC;

SELECT *
FROM observability.error_logs
ORDER BY timestamp DESC;

-- Production access example:
-- Grant access only to a dedicated application role.
--
-- REVOKE ALL ON SCHEMA observability FROM PUBLIC;
-- GRANT USAGE ON SCHEMA observability TO observability_app;
-- GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA observability
--     TO observability_app;
-- GRANT SELECT ON ALL TABLES IN SCHEMA observability
--     TO observability_app;
--
-- Use a separate migration owner and configure default privileges.
