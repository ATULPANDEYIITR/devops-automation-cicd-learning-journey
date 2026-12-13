/*
 * ============================================================
 * PROGRESSIVE DELIVERY MANAGEMENT SYSTEM
 * PostgreSQL 14+
 *
 * Features:
 * 1. Canary deployment
 * 2. Blue-green deployment
 * 3. Automated health evaluation
 * 4. Automatic traffic promotion
 * 5. Automatic rollback
 * 6. Deployment history and audit trail
 *
 * Run this script inside a dedicated database or schema.
 * ============================================================
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS progressive_delivery;

SET search_path TO progressive_delivery, public;


-- ============================================================
-- 1. DEPLOYMENT CONFIGURATION
-- ============================================================

CREATE TABLE IF NOT EXISTS deployment (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_name VARCHAR(150) NOT NULL,
    version VARCHAR(100) NOT NULL,

    strategy VARCHAR(20) NOT NULL
        CHECK (strategy IN ('canary', 'blue-green')),

    status VARCHAR(20) NOT NULL DEFAULT 'IN_PROGRESS'
        CHECK (
            status IN (
                'IN_PROGRESS',
                'PROMOTED',
                'ROLLED_BACK'
            )
        ),

    max_error_rate NUMERIC(6,3) NOT NULL DEFAULT 2.0
        CHECK (max_error_rate BETWEEN 0 AND 100),

    max_latency_ms NUMERIC(12,3) NOT NULL DEFAULT 500
        CHECK (max_latency_ms BETWEEN 0 AND 10000000),

    min_requests INTEGER NOT NULL DEFAULT 100
        CHECK (min_requests >= 1),

    current_traffic INTEGER NOT NULL DEFAULT 0
        CHECK (current_traffic BETWEEN 0 AND 100),

    current_stage INTEGER NOT NULL DEFAULT 0
        CHECK (current_stage >= 0),

    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (
        status <> 'PROMOTED'
        OR current_traffic = 100
    ),

    CHECK (
        status <> 'ROLLED_BACK'
        OR current_traffic = 0
    ),

    UNIQUE (application_name, version)
);


-- ============================================================
-- 2. DEPLOYMENT STAGE OBSERVATIONS
-- ============================================================

CREATE TABLE IF NOT EXISTS deployment_observation (
    observation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployment(deployment_id)
        ON DELETE RESTRICT,

    stage_number INTEGER NOT NULL
        CHECK (stage_number > 0),

    target_traffic INTEGER NOT NULL
        CHECK (target_traffic BETWEEN 0 AND 100),

    error_rate NUMERIC(6,3) NOT NULL
        CHECK (error_rate BETWEEN 0 AND 100),

    p95_latency_ms NUMERIC(12,3) NOT NULL
        CHECK (p95_latency_ms BETWEEN 0 AND 10000000),

    request_count INTEGER NOT NULL
        CHECK (request_count >= 0),

    health_passed BOOLEAN NOT NULL,

    failure_reason TEXT,

    observed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    UNIQUE (deployment_id, stage_number)
);


-- ============================================================
-- 3. DEPLOYMENT AUDIT LOG
-- ============================================================

CREATE TABLE IF NOT EXISTS deployment_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployment(deployment_id)
        ON DELETE RESTRICT,

    event_type VARCHAR(40) NOT NULL,

    previous_status VARCHAR(20),
    new_status VARCHAR(20),

    traffic_percentage INTEGER
        CHECK (traffic_percentage BETWEEN 0 AND 100),

    description TEXT NOT NULL,

    event_timestamp TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);


CREATE INDEX IF NOT EXISTS idx_deployment_status
    ON deployment(status);

CREATE INDEX IF NOT EXISTS idx_deployment_application
    ON deployment(application_name);

CREATE INDEX IF NOT EXISTS idx_observation_deployment
    ON deployment_observation(deployment_id, stage_number);

CREATE INDEX IF NOT EXISTS idx_audit_deployment
    ON deployment_audit(deployment_id, event_timestamp);


-- ============================================================
-- 4. AUTOMATIC TIMESTAMP MAINTENANCE
-- ============================================================

CREATE OR REPLACE FUNCTION update_deployment_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_deployment_timestamp
ON deployment;

CREATE TRIGGER trg_deployment_timestamp
BEFORE UPDATE ON deployment
FOR EACH ROW
EXECUTE FUNCTION update_deployment_timestamp();


-- ============================================================
-- 5. CREATE A DEPLOYMENT
-- ============================================================

CREATE OR REPLACE FUNCTION create_deployment(
    p_application_name VARCHAR,
    p_version VARCHAR,
    p_strategy VARCHAR,
    p_max_error_rate NUMERIC DEFAULT 2.0,
    p_max_latency_ms NUMERIC DEFAULT 500,
    p_min_requests INTEGER DEFAULT 100
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_deployment_id BIGINT;
BEGIN
    IF p_application_name IS NULL
       OR LENGTH(TRIM(p_application_name)) = 0 THEN
        RAISE EXCEPTION 'Application name is required.';
    END IF;

    IF p_version IS NULL
       OR LENGTH(TRIM(p_version)) = 0 THEN
        RAISE EXCEPTION 'Version is required.';
    END IF;

    IF p_strategy NOT IN ('canary', 'blue-green') THEN
        RAISE EXCEPTION 'Unsupported deployment strategy.';
    END IF;

    IF p_max_error_rate IS NULL
       OR p_max_error_rate NOT BETWEEN 0 AND 100 THEN
        RAISE EXCEPTION 'Invalid error rate threshold.';
    END IF;

    IF p_max_latency_ms IS NULL
       OR p_max_latency_ms NOT BETWEEN 0 AND 10000000 THEN
        RAISE EXCEPTION 'Invalid latency threshold.';
    END IF;

    IF p_min_requests IS NULL OR p_min_requests < 1 THEN
        RAISE EXCEPTION 'Minimum requests must be positive.';
    END IF;

    INSERT INTO deployment (
        application_name,
        version,
        strategy,
        max_error_rate,
        max_latency_ms,
        min_requests
    )
    VALUES (
        TRIM(p_application_name),
        TRIM(p_version),
        p_strategy,
        p_max_error_rate,
        p_max_latency_ms,
        p_min_requests
    )
    RETURNING deployment_id INTO v_deployment_id;

    INSERT INTO deployment_audit (
        deployment_id,
        event_type,
        new_status,
        traffic_percentage,
        description
    )
    VALUES (
        v_deployment_id,
        'DEPLOYMENT_CREATED',
        'IN_PROGRESS',
        0,
        'New progressive delivery deployment created.'
    );

    RETURN v_deployment_id;
END;
$$;


-- ============================================================
-- 6. AUTOMATED HEALTH EVALUATION AND TRAFFIC PROMOTION
-- ============================================================

CREATE OR REPLACE FUNCTION evaluate_deployment_stage(
    p_deployment_id BIGINT,
    p_error_rate NUMERIC,
    p_p95_latency_ms NUMERIC,
    p_request_count INTEGER
)
RETURNS TABLE (
    result_status VARCHAR,
    resulting_traffic INTEGER,
    completed_stage INTEGER,
    health_message TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_deployment deployment%ROWTYPE;
    v_target_traffic INTEGER;
    v_next_stage INTEGER;
    v_expected_stages INTEGER;
    v_previous_status VARCHAR;
    v_failure TEXT := '';
    v_health_passed BOOLEAN;
BEGIN
    IF p_deployment_id IS NULL THEN
        RAISE EXCEPTION 'Deployment ID is required.';
    END IF;

    IF p_error_rate IS NULL
       OR p_error_rate NOT BETWEEN 0 AND 100 THEN
        RAISE EXCEPTION 'Invalid error rate.';
    END IF;

    IF p_p95_latency_ms IS NULL
       OR p_p95_latency_ms NOT BETWEEN 0 AND 10000000 THEN
        RAISE EXCEPTION 'Invalid latency.';
    END IF;

    IF p_request_count IS NULL OR p_request_count < 0 THEN
        RAISE EXCEPTION 'Invalid request count.';
    END IF;

    /*
     * Lock deployment row to prevent concurrent stage
     * promotion and duplicate processing.
     */
    SELECT *
    INTO v_deployment
    FROM deployment
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment % not found.', p_deployment_id;
    END IF;

    IF v_deployment.status <> 'IN_PROGRESS' THEN
        RAISE EXCEPTION
            'Deployment cannot be modified. Current status: %',
            v_deployment.status;
    END IF;

    v_expected_stages :=
        CASE
            WHEN v_deployment.strategy = 'canary' THEN 4
            ELSE 2
        END;

    v_next_stage := v_deployment.current_stage + 1;

    IF v_next_stage > v_expected_stages THEN
        RAISE EXCEPTION 'All deployment stages have been processed.';
    END IF;

    /*
     * Canary: 5%, 25%, 50%, 100%.
     * Blue-green: 0%, 100%.
     */
    IF v_deployment.strategy = 'canary' THEN
        v_target_traffic :=
            CASE v_next_stage
                WHEN 1 THEN 5
                WHEN 2 THEN 25
                WHEN 3 THEN 50
                WHEN 4 THEN 100
            END;
    ELSE
        v_target_traffic :=
            CASE v_next_stage
                WHEN 1 THEN 0
                WHEN 2 THEN 100
            END;
    END IF;

    /*
     * Evaluate all three health conditions.
     */
    IF p_request_count < v_deployment.min_requests THEN
        v_failure := 'Insufficient requests';
    END IF;

    IF p_error_rate > v_deployment.max_error_rate THEN
        v_failure :=
            CONCAT_WS('; ', NULLIF(v_failure, ''),
                      'Error rate exceeds threshold');
    END IF;

    IF p_p95_latency_ms > v_deployment.max_latency_ms THEN
        v_failure :=
            CONCAT_WS('; ', NULLIF(v_failure, ''),
                      'Latency exceeds threshold');
    END IF;

    v_health_passed := (v_failure = '');

    INSERT INTO deployment_observation (
        deployment_id,
        stage_number,
        target_traffic,
        error_rate,
        p95_latency_ms,
        request_count,
        health_passed,
        failure_reason
    )
    VALUES (
        p_deployment_id,
        v_next_stage,
        v_target_traffic,
        p_error_rate,
        p_p95_latency_ms,
        p_request_count,
        v_health_passed,
        NULLIF(v_failure, '')
    );

    v_previous_status := v_deployment.status;

    IF NOT v_health_passed THEN

        /*
         * Roll back traffic to the previous stable version.
         */
        UPDATE deployment
        SET
            status = 'ROLLED_BACK',
            current_traffic = 0,
            current_stage = v_next_stage
        WHERE deployment_id = p_deployment_id;

        INSERT INTO deployment_audit (
            deployment_id,
            event_type,
            previous_status,
            new_status,
            traffic_percentage,
            description
        )
        VALUES (
            p_deployment_id,
            'AUTOMATIC_ROLLBACK',
            v_previous_status,
            'ROLLED_BACK',
            0,
            v_failure
        );

        RETURN QUERY
        SELECT
            'ROLLED_BACK'::VARCHAR,
            0,
            v_next_stage,
            v_failure;

        RETURN;
    END IF;

    /*
     * Promote traffic after passing health checks.
     */
    UPDATE deployment
    SET
        current_traffic = v_target_traffic,
        current_stage = v_next_stage,
        status =
            CASE
                WHEN v_next_stage = v_expected_stages
                THEN 'PROMOTED'
                ELSE 'IN_PROGRESS'
            END
    WHERE deployment_id = p_deployment_id;

    INSERT INTO deployment_audit (
        deployment_id,
        event_type,
        previous_status,
        new_status,
        traffic_percentage,
        description
    )
    VALUES (
        p_deployment_id,
        CASE
            WHEN v_next_stage = v_expected_stages
            THEN 'AUTOMATIC_PROMOTION'
            ELSE 'STAGE_PROMOTED'
        END,
        v_previous_status,
        CASE
            WHEN v_next_stage = v_expected_stages
            THEN 'PROMOTED'
            ELSE 'IN_PROGRESS'
        END,
        v_target_traffic,
        CASE
            WHEN v_next_stage = v_expected_stages
            THEN 'All health checks passed. Deployment fully promoted.'
            ELSE 'Stage health checks passed. Traffic promoted.'
        END
    );

    RETURN QUERY
    SELECT
        CASE
            WHEN v_next_stage = v_expected_stages
            THEN 'PROMOTED'::VARCHAR
            ELSE 'IN_PROGRESS'::VARCHAR
        END,
        v_target_traffic,
        v_next_stage,
        CASE
            WHEN v_next_stage = v_expected_stages
            THEN 'All stages completed successfully.'
            ELSE 'Health checks passed. Ready for next stage.'
        END;
END;
$$;


-- ============================================================
-- 7. DEPLOYMENT REPORT
-- ============================================================

CREATE OR REPLACE VIEW deployment_report AS
SELECT
    d.deployment_id,
    d.application_name,
    d.version,
    d.strategy,
    d.status,
    d.current_stage,
    d.current_traffic,
    d.max_error_rate,
    d.max_latency_ms,
    d.min_requests,
    d.created_at,
    d.updated_at,
    COUNT(o.observation_id) AS evaluated_stages,
    COUNT(o.observation_id) FILTER (
        WHERE o.health_passed
    ) AS successful_stages,
    COUNT(o.observation_id) FILTER (
        WHERE NOT o.health_passed
    ) AS failed_stages,
    MAX(o.error_rate) AS maximum_observed_error_rate,
    MAX(o.p95_latency_ms) AS maximum_observed_latency
FROM deployment d
LEFT JOIN deployment_observation o
    ON o.deployment_id = d.deployment_id
GROUP BY d.deployment_id;


-- ============================================================
-- 8. AUDIT REPORT
-- ============================================================

CREATE OR REPLACE VIEW deployment_event_history AS
SELECT
    a.audit_id,
    a.deployment_id,
    d.application_name,
    d.version,
    a.event_type,
    a.previous_status,
    a.new_status,
    a.traffic_percentage,
    a.description,
    a.event_timestamp
FROM deployment_audit a
JOIN deployment d
    ON d.deployment_id = a.deployment_id;


COMMIT;


-- ============================================================
-- 9. EXECUTION EXAMPLE
-- ============================================================

/*
 * Create a canary deployment:
 *
 * SELECT create_deployment(
 *     'payment-api',
 *     'v2.0.0',
 *     'canary'
 * );
 *
 * Assume the returned deployment ID is 1.
 *
 * Stage 1: 5% traffic
 *
 * SELECT * FROM evaluate_deployment_stage(
 *     1, 0.5, 200, 1000
 * );
 *
 * Stage 2: 25% traffic
 *
 * SELECT * FROM evaluate_deployment_stage(
 *     1, 0.7, 220, 2000
 * );
 *
 * Stage 3: 50% traffic
 *
 * SELECT * FROM evaluate_deployment_stage(
 *     1, 0.8, 250, 3000
 * );
 *
 * Stage 4: 100% traffic
 *
 * SELECT * FROM evaluate_deployment_stage(
 *     1, 0.9, 270, 5000
 * );
 *
 * Check deployment:
 *
 * SELECT * FROM deployment_report;
 *
 * Check event history:
 *
 * SELECT * FROM deployment_event_history
 * ORDER BY event_timestamp;
 *
 * Create a blue-green deployment:
 *
 * SELECT create_deployment(
 *     'inventory-api',
 *     'v3.0.0',
 *     'blue-green'
 * );
 */
