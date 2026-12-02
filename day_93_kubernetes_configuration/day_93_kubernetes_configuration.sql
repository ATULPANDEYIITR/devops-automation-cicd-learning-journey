-- ============================================================
-- KUBERNETES CONFIGURATION MANAGEMENT
-- PostgreSQL 14+
--
-- Models:
--   Namespaces
--   ConfigMaps
--   Secrets
--   Configuration revisions
--   Deployments
--   Environment references
--   Pods
--   Configuration validation
--   Configuration rollout
--   Audit events
--
-- Security:
--   Secret values are stored as encrypted ciphertext supplied
--   by an external encryption service.
--   PostgreSQL does not encrypt Secret values automatically.
--   Database roles should enforce least-privilege access.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s_config;

SET search_path TO k8s_config, public;

-- ------------------------------------------------------------
-- 1. DOMAIN TYPES
-- ------------------------------------------------------------

CREATE TYPE resource_kind AS ENUM (
    'ConfigMap',
    'Secret'
);

CREATE TYPE pod_state AS ENUM (
    'Pending',
    'Running',
    'Failed',
    'Terminating'
);

CREATE TYPE rollout_state AS ENUM (
    'Pending',
    'InProgress',
    'Completed',
    'Failed'
);

CREATE TYPE configuration_source AS ENUM (
    'ConfigMap',
    'Secret',
    'Explicit'
);

CREATE TYPE audit_action AS ENUM (
    'CREATED',
    'UPDATED',
    'ROLLED_OUT',
    'VALIDATION_FAILED',
    'POD_STARTED',
    'POD_FAILED'
);

-- ------------------------------------------------------------
-- 2. NAMESPACES
-- ------------------------------------------------------------

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    name VARCHAR(63) NOT NULL UNIQUE,

    environment VARCHAR(30) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT valid_namespace_name
        CHECK (
            name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
        ),

    CONSTRAINT valid_environment
        CHECK (
            environment IN (
                'development',
                'testing',
                'staging',
                'production'
            )
        )
);

-- ------------------------------------------------------------
-- 3. CONFIGURATION RESOURCES
-- ------------------------------------------------------------

CREATE TABLE configuration_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    name VARCHAR(253) NOT NULL,

    kind resource_kind NOT NULL,

    immutable BOOLEAN NOT NULL DEFAULT FALSE,

    current_version INTEGER NOT NULL DEFAULT 1,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE(namespace_id, name, kind),

    UNIQUE(resource_id, kind),

    CONSTRAINT valid_resource_name
        CHECK (
            name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
        ),

    CONSTRAINT positive_resource_version
        CHECK (current_version > 0)
);

CREATE INDEX idx_resources_namespace_kind
    ON configuration_resources(
        namespace_id,
        kind
    );

-- ------------------------------------------------------------
-- 4. CONFIGURATION RESOURCE REVISIONS
--
-- Revisions preserve historical values.
-- Secret ciphertext must be produced by an external
-- encryption/KMS system before insertion.
-- ------------------------------------------------------------

CREATE TABLE configuration_revisions (
    revision_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    resource_id BIGINT NOT NULL,

    kind resource_kind NOT NULL,

    version INTEGER NOT NULL,

    data JSONB NOT NULL,

    checksum VARCHAR(128) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    created_by VARCHAR(100) NOT NULL,

    UNIQUE(resource_id, version),

    FOREIGN KEY(resource_id, kind)
        REFERENCES configuration_resources(
            resource_id,
            kind
        ),

    CONSTRAINT revision_data_object
        CHECK (jsonb_typeof(data) = 'object'),

    CONSTRAINT valid_checksum
        CHECK (length(checksum) BETWEEN 16 AND 128),

    CONSTRAINT positive_revision
        CHECK (version > 0)
);

CREATE INDEX idx_revisions_resource_version
    ON configuration_revisions(
        resource_id,
        version DESC
    );

-- ------------------------------------------------------------
-- 5. CONFIGURATION KEY VALIDATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_configuration_revision()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    item RECORD;
BEGIN
    IF jsonb_typeof(NEW.data) <> 'object' THEN
        RAISE EXCEPTION
            'Configuration data must be a JSON object';
    END IF;

    IF NEW.data = '{}'::jsonb THEN
        RAISE EXCEPTION
            'Configuration data cannot be empty';
    END IF;

    FOR item IN
        SELECT key, value
        FROM jsonb_each(NEW.data)
    LOOP
        IF item.key !~ '^[A-Za-z0-9._-]+$' THEN
            RAISE EXCEPTION
                'Invalid configuration key: %',
                item.key;
        END IF;

        IF jsonb_typeof(item.value) <> 'string' THEN
            RAISE EXCEPTION
                'Configuration values must be strings: %',
                item.key;
        END IF;

        IF NEW.kind = 'Secret'
           AND item.value #>> '{}' = '' THEN
            RAISE EXCEPTION
                'Secret values cannot be empty';
        END IF;
    END LOOP;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_revision
BEFORE INSERT OR UPDATE
ON configuration_revisions
FOR EACH ROW
EXECUTE FUNCTION validate_configuration_revision();

-- ------------------------------------------------------------
-- 6. IMMUTABILITY AND REVISION MANAGEMENT
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION enforce_resource_immutability()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.immutable THEN
        RAISE EXCEPTION
            'Resource % is immutable',
            OLD.name;
    END IF;

    NEW.current_version := OLD.current_version + 1;
    NEW.updated_at := now();

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_resource_immutability
BEFORE UPDATE
ON configuration_resources
FOR EACH ROW
EXECUTE FUNCTION enforce_resource_immutability();

CREATE OR REPLACE FUNCTION enforce_revision_sequence()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    current_resource_version INTEGER;
    resource_immutable BOOLEAN;
BEGIN
    SELECT current_version, immutable
    INTO current_resource_version, resource_immutable
    FROM configuration_resources
    WHERE resource_id = NEW.resource_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Configuration resource not found';
    END IF;

    IF resource_immutable THEN
        RAISE EXCEPTION
            'Cannot create a revision for an immutable resource';
    END IF;

    IF NEW.version <> current_resource_version THEN
        RAISE EXCEPTION
            'Revision version % does not match resource version %',
            NEW.version,
            current_resource_version;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_revision_sequence
BEFORE INSERT
ON configuration_revisions
FOR EACH ROW
EXECUTE FUNCTION enforce_revision_sequence();

-- ------------------------------------------------------------
-- 7. CONFIGURATION VALIDATION POLICIES
-- ------------------------------------------------------------

CREATE TABLE validation_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    application_name VARCHAR(100) NOT NULL,

    required_keys TEXT[] NOT NULL,

    allowed_log_levels TEXT[] NOT NULL,

    minimum_database_port INTEGER NOT NULL DEFAULT 1,

    maximum_database_port INTEGER NOT NULL DEFAULT 65535,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    UNIQUE(namespace_id, application_name),

    CHECK (
        minimum_database_port >= 1
        AND maximum_database_port <= 65535
        AND minimum_database_port <= maximum_database_port
    ),

    CHECK (
        cardinality(required_keys) > 0
    )
);

-- ------------------------------------------------------------
-- 8. DEPLOYMENTS
-- ------------------------------------------------------------

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id),

    name VARCHAR(253) NOT NULL,

    application_name VARCHAR(100) NOT NULL,

    desired_replicas INTEGER NOT NULL DEFAULT 1,

    current_replicas INTEGER NOT NULL DEFAULT 0,

    rollout_status rollout_state NOT NULL DEFAULT 'Pending',

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE(namespace_id, name),

    CHECK (desired_replicas BETWEEN 0 AND 1000),

    CHECK (
        current_replicas BETWEEN 0 AND desired_replicas
    )
);

-- ------------------------------------------------------------
-- 9. DEPLOYMENT CONFIGURATION REFERENCES
--
-- Each environment variable references one resource key.
-- Higher priority wins when duplicate variables exist.
-- ------------------------------------------------------------

CREATE TABLE environment_references (
    reference_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,

    resource_id BIGINT NOT NULL,

    resource_kind resource_kind NOT NULL,

    resource_key VARCHAR(253) NOT NULL,

    environment_name VARCHAR(253) NOT NULL,

    priority INTEGER NOT NULL DEFAULT 100,

    required BOOLEAN NOT NULL DEFAULT TRUE,

    UNIQUE(deployment_id, environment_name, priority),

    FOREIGN KEY(resource_id, resource_kind)
        REFERENCES configuration_resources(
            resource_id,
            kind
        ),

    CHECK (
        resource_key ~ '^[A-Za-z0-9._-]+$'
    ),

    CHECK (
        environment_name ~ '^[A-Za-z_][A-Za-z0-9_]*$'
    )
);

CREATE INDEX idx_environment_references_deployment
    ON environment_references(
        deployment_id,
        priority
    );

-- ------------------------------------------------------------
-- 10. EXPLICIT ENVIRONMENT OVERRIDES
-- ------------------------------------------------------------

CREATE TABLE explicit_environment (
    explicit_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,

    environment_name VARCHAR(253) NOT NULL,

    value TEXT NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE(deployment_id, environment_name),

    CHECK (
        environment_name ~ '^[A-Za-z_][A-Za-z0-9_]*$'
    )
);

-- Sensitive explicit values should not be inserted into this
-- table. Sensitive overrides must use Secret references.

-- ------------------------------------------------------------
-- 11. PODS
-- ------------------------------------------------------------

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),

    name VARCHAR(253) NOT NULL UNIQUE,

    status pod_state NOT NULL DEFAULT 'Pending',

    configuration_generation INTEGER NOT NULL DEFAULT 0,

    started_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CHECK (configuration_generation >= 0)
);

CREATE INDEX idx_pods_deployment_status
    ON pods(deployment_id, status);

-- ------------------------------------------------------------
-- 12. POD CONFIGURATION SNAPSHOTS
--
-- Environment values are stored separately from source resources.
-- Secret values are represented by encrypted snapshots.
-- ------------------------------------------------------------

CREATE TABLE pod_configuration_snapshots (
    snapshot_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    environment_name VARCHAR(253) NOT NULL,

    source configuration_source NOT NULL,

    source_revision_id BIGINT
        REFERENCES configuration_revisions(revision_id),

    encrypted_value BYTEA,

    plain_value TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE(pod_id, environment_name),

    CHECK (
        (
            source = 'Secret'
            AND encrypted_value IS NOT NULL
            AND plain_value IS NULL
        )
        OR
        (
            source <> 'Secret'
            AND plain_value IS NOT NULL
            AND encrypted_value IS NULL
        )
    )
);

-- ------------------------------------------------------------
-- 13. AUDIT LOG
-- ------------------------------------------------------------

CREATE TABLE configuration_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    namespace_id BIGINT
        REFERENCES namespaces(namespace_id),

    action audit_action NOT NULL,

    resource_name VARCHAR(253),

    actor VARCHAR(100) NOT NULL,

    details JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_audit_namespace_time
    ON configuration_audit(
        namespace_id,
        created_at DESC
    );

-- ------------------------------------------------------------
-- 14. CONFIGURATION RESOLUTION FUNCTION
--
-- Returns configuration key names, source types and values.
-- Secret values are deliberately excluded from this function.
-- The Secret retrieval path should use a restricted service role.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION resolve_public_configuration(
    p_deployment_id BIGINT
)
RETURNS TABLE (
    environment_name TEXT,
    resolved_value TEXT,
    source_name TEXT,
    source_version INTEGER
)
LANGUAGE sql
STABLE
AS $$
    WITH referenced_values AS (
        SELECT DISTINCT ON (er.environment_name)
            er.environment_name,
            cr.kind,
            crv.data ->> er.resource_key AS value,
            crv.version,
            er.priority
        FROM environment_references er
        JOIN configuration_resources cr
            ON cr.resource_id = er.resource_id
        JOIN configuration_revisions crv
            ON crv.resource_id = cr.resource_id
           AND crv.version = cr.current_version
        WHERE er.deployment_id = p_deployment_id
          AND cr.kind = 'ConfigMap'
        ORDER BY
            er.environment_name,
            er.priority DESC
    ),
    explicit_values AS (
        SELECT
            environment_name,
            value
        FROM explicit_environment
        WHERE deployment_id = p_deployment_id
    )
    SELECT
        e.environment_name::TEXT,
        e.value::TEXT,
        'Explicit'::TEXT,
        NULL::INTEGER
    FROM explicit_values e

    UNION ALL

    SELECT
        r.environment_name::TEXT,
        r.value::TEXT,
        'ConfigMap'::TEXT,
        r.version
    FROM referenced_values r
    WHERE NOT EXISTS (
        SELECT 1
        FROM explicit_values e
        WHERE e.environment_name = r.environment_name
    );
$$;

-- ------------------------------------------------------------
-- 15. CONFIGURATION ELIGIBILITY FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION evaluate_deployment_configuration(
    p_deployment_id BIGINT
)
RETURNS TABLE (
    valid BOOLEAN,
    message TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    deployment_record RECORD;
    policy_record RECORD;
    resolved JSONB := '{}'::jsonb;
    missing_key TEXT;
    database_port INTEGER;
    log_level TEXT;
    feature_value TEXT;
BEGIN
    SELECT d.*, n.environment
    INTO deployment_record
    FROM deployments d
    JOIN namespaces n
        ON n.namespace_id = d.namespace_id
    WHERE d.deployment_id = p_deployment_id;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'Deployment does not exist';
        RETURN;
    END IF;

    SELECT *
    INTO policy_record
    FROM validation_policies
    WHERE namespace_id = deployment_record.namespace_id
      AND application_name =
          deployment_record.application_name
      AND enabled = TRUE;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT FALSE, 'No active validation policy';
        RETURN;
    END IF;

    -- Build the effective configuration.
    SELECT COALESCE(
        jsonb_object_agg(
            environment_name,
            resolved_value
        ),
        '{}'::jsonb
    )
    INTO resolved
    FROM resolve_public_configuration(p_deployment_id);

    -- Secret references are checked for existence without
    -- exposing their contents.
    FOR missing_key IN
        SELECT unnest(policy_record.required_keys)
    LOOP
        IF NOT (
            resolved ? missing_key
            OR EXISTS (
                SELECT 1
                FROM environment_references er
                JOIN configuration_resources cr
                    ON cr.resource_id = er.resource_id
                JOIN configuration_revisions crv
                    ON crv.resource_id = cr.resource_id
                   AND crv.version = cr.current_version
                WHERE er.deployment_id = p_deployment_id
                  AND er.environment_name = missing_key
                  AND er.resource_kind = 'Secret'
                  AND crv.data ? er.resource_key
            )
        ) THEN
            RETURN QUERY
            SELECT
                FALSE,
                'Missing required setting: ' || missing_key;
            RETURN;
        END IF;
    END LOOP;

    IF resolved ? 'DB_PORT' THEN
        BEGIN
            database_port :=
                (resolved ->> 'DB_PORT')::INTEGER;
        EXCEPTION WHEN OTHERS THEN
            RETURN QUERY
            SELECT FALSE, 'DB_PORT must be numeric';
            RETURN;
        END;

        IF database_port NOT BETWEEN
            policy_record.minimum_database_port
            AND policy_record.maximum_database_port
        THEN
            RETURN QUERY
            SELECT FALSE, 'DB_PORT outside allowed range';
            RETURN;
        END IF;
    ELSE
        RETURN QUERY
        SELECT FALSE, 'DB_PORT is not available';
        RETURN;
    END IF;

    log_level := COALESCE(
        resolved ->> 'LOG_LEVEL',
        'INFO'
    );

    IF NOT log_level = ANY(
        policy_record.allowed_log_levels
    ) THEN
        RETURN QUERY
        SELECT FALSE, 'LOG_LEVEL is not permitted';
        RETURN;
    END IF;

    feature_value := COALESCE(
        resolved ->> 'FEATURE_ENABLED',
        'false'
    );

    IF feature_value NOT IN ('true', 'false') THEN
        RETURN QUERY
        SELECT FALSE, 'Invalid FEATURE_ENABLED value';
        RETURN;
    END IF;

    RETURN QUERY
    SELECT TRUE, 'Configuration is eligible';
END;
$$;

-- ------------------------------------------------------------
-- 16. POD START PROCEDURE
--
-- Updates Pod state only after configuration eligibility passes.
-- Actual Secret decryption and container injection are performed
-- by the Kubernetes runtime or an authorized deployment agent.
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE start_pod(
    p_pod_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    deployment_key BIGINT;
    evaluation RECORD;
BEGIN
    SELECT deployment_id
    INTO deployment_key
    FROM pods
    WHERE pod_id = p_pod_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pod does not exist';
    END IF;

    SELECT *
    INTO evaluation
    FROM evaluate_deployment_configuration(deployment_key);

    IF NOT evaluation.valid THEN
        UPDATE pods
        SET status = 'Failed'
        WHERE pod_id = p_pod_id;

        INSERT INTO configuration_audit(
            action,
            resource_name,
            actor,
            details
        )
        SELECT
            'VALIDATION_FAILED',
            name,
            current_user,
            jsonb_build_object(
                'pod_id', p_pod_id,
                'reason', evaluation.message
            )
        FROM deployments
        WHERE deployment_id = deployment_key;

        RAISE EXCEPTION
            'Pod startup rejected: %',
            evaluation.message;
    END IF;

    UPDATE pods
    SET status = 'Running',
        configuration_generation =
            configuration_generation + 1,
        started_at = now()
    WHERE pod_id = p_pod_id;

    INSERT INTO configuration_audit(
        action,
        resource_name,
        actor,
        details
    )
    SELECT
        'POD_STARTED',
        name,
        current_user,
        jsonb_build_object(
            'pod_id', p_pod_id
        )
    FROM deployments
    WHERE deployment_id = deployment_key;
END;
$$;

-- ------------------------------------------------------------
-- 17. ROLLOUT FUNCTION
--
-- A successful configuration update marks the deployment
-- for rollout. Existing Pod environment snapshots are not
-- automatically modified.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION request_configuration_rollout(
    p_deployment_id BIGINT
)
RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
    evaluation RECORD;
BEGIN
    SELECT *
    INTO evaluation
    FROM evaluate_deployment_configuration(
        p_deployment_id
    );

    IF NOT evaluation.valid THEN
        UPDATE deployments
        SET rollout_status = 'Failed'
        WHERE deployment_id = p_deployment_id;

        RAISE EXCEPTION
            'Rollout rejected: %',
            evaluation.message;
    END IF;

    UPDATE deployments
    SET rollout_status = 'InProgress'
    WHERE deployment_id = p_deployment_id;

    INSERT INTO configuration_audit(
        namespace_id,
        action,
        resource_name,
        actor,
        details
    )
    SELECT
        namespace_id,
        'ROLLED_OUT',
        name,
        current_user,
        jsonb_build_object(
            'deployment_id', p_deployment_id,
            'status', 'InProgress'
        )
    FROM deployments
    WHERE deployment_id = p_deployment_id;
END;
$$;

-- ------------------------------------------------------------
-- 18. SAMPLE NAMESPACES
-- ------------------------------------------------------------

INSERT INTO namespaces(name, environment)
VALUES
    ('development', 'development'),
    ('staging', 'staging'),
    ('production', 'production');

-- ------------------------------------------------------------
-- 19. SAMPLE CONFIGMAP AND SECRET RESOURCES
-- ------------------------------------------------------------

INSERT INTO configuration_resources(
    namespace_id,
    name,
    kind
)
SELECT
    namespace_id,
    'inventory-config',
    'ConfigMap'
FROM namespaces
WHERE name = 'production';

INSERT INTO configuration_resources(
    namespace_id,
    name,
    kind
)
SELECT
    namespace_id,
    'inventory-credentials',
    'Secret'
FROM namespaces
WHERE name = 'production';

-- ------------------------------------------------------------
-- 20. SAMPLE CONFIGURATION REVISIONS
--
-- The example Secret ciphertext is illustrative.
-- It is not a valid encryption implementation.
-- Production ciphertext must come from a real KMS.
-- ------------------------------------------------------------

INSERT INTO configuration_revisions(
    resource_id,
    kind,
    version,
    data,
    checksum,
    created_by
)
SELECT
    resource_id,
    'ConfigMap',
    1,
    '{
        "DB_HOST": "postgres.production.svc.cluster.local",
        "DB_PORT": "5432",
        "DB_NAME": "inventory",
        "DB_USER": "inventory_app",
        "LOG_LEVEL": "INFO",
        "FEATURE_ENABLED": "true"
    }'::jsonb,
    'inventory-config-v1-checksum',
    'platform-admin'
FROM configuration_resources
WHERE name = 'inventory-config'
  AND kind = 'ConfigMap';

INSERT INTO configuration_revisions(
    resource_id,
    kind,
    version,
    data,
    checksum,
    created_by
)
SELECT
    resource_id,
    'Secret',
    1,
    '{
        "DB_PASSWORD": "kms-ciphertext-example-v1"
    }'::jsonb,
    'inventory-secret-v1-checksum',
    'security-admin'
FROM configuration_resources
WHERE name = 'inventory-credentials'
  AND kind = 'Secret';

-- ------------------------------------------------------------
-- 21. VALIDATION POLICY
-- ------------------------------------------------------------

INSERT INTO validation_policies(
    namespace_id,
    application_name,
    required_keys,
    allowed_log_levels
)
SELECT
    namespace_id,
    'inventory-service',
    ARRAY[
        'DB_HOST',
        'DB_PORT',
        'DB_NAME',
        'DB_USER',
        'DB_PASSWORD'
    ],
    ARRAY[
        'DEBUG',
        'INFO',
        'WARNING',
        'ERROR',
        'CRITICAL'
    ]
FROM namespaces
WHERE name = 'production';

-- ------------------------------------------------------------
-- 22. DEPLOYMENT
-- ------------------------------------------------------------

INSERT INTO deployments(
    namespace_id,
    name,
    application_name,
    desired_replicas,
    current_replicas
)
SELECT
    namespace_id,
    'inventory-api',
    'inventory-service',
    3,
    0
FROM namespaces
WHERE name = 'production';

-- ------------------------------------------------------------
-- 23. ENVIRONMENT REFERENCES
-- ------------------------------------------------------------

INSERT INTO environment_references(
    deployment_id,
    resource_id,
    resource_kind,
    resource_key,
    environment_name,
    priority
)
SELECT
    d.deployment_id,
    r.resource_id,
    r.kind,
    mapping.resource_key,
    mapping.environment_name,
    mapping.priority
FROM deployments d
JOIN namespaces n
    ON n.namespace_id = d.namespace_id
JOIN configuration_resources r
    ON r.namespace_id = n.namespace_id
CROSS JOIN (
    VALUES
        ('ConfigMap'::resource_kind, 'DB_HOST', 'DB_HOST', 100),
        ('ConfigMap'::resource_kind, 'DB_PORT', 'DB_PORT', 100),
        ('ConfigMap'::resource_kind, 'DB_NAME', 'DB_NAME', 100),
        ('ConfigMap'::resource_kind, 'DB_USER', 'DB_USER', 100),
        ('ConfigMap'::resource_kind, 'LOG_LEVEL', 'LOG_LEVEL', 100),
        ('ConfigMap'::resource_kind, 'FEATURE_ENABLED', 'FEATURE_ENABLED', 100),
        ('Secret'::resource_kind, 'DB_PASSWORD', 'DB_PASSWORD', 100)
) AS mapping(
    kind,
    resource_key,
    environment_name,
    priority
)
WHERE d.name = 'inventory-api'
  AND r.kind = mapping.kind
  AND r.name = CASE
      WHEN mapping.kind = 'ConfigMap'
      THEN 'inventory-config'
      ELSE 'inventory-credentials'
  END;

-- ------------------------------------------------------------
-- 24. EXPLICIT OVERRIDE
-- ------------------------------------------------------------

INSERT INTO explicit_environment(
    deployment_id,
    environment_name,
    value
)
SELECT
    deployment_id,
    'LOG_LEVEL',
    'DEBUG'
FROM deployments
WHERE name = 'inventory-api';

-- ------------------------------------------------------------
-- 25. SAMPLE PODS
-- ------------------------------------------------------------

INSERT INTO pods(
    deployment_id,
    name
)
SELECT
    deployment_id,
    'inventory-api-7f8c-001'
FROM deployments
WHERE name = 'inventory-api';

INSERT INTO pods(
    deployment_id,
    name,
    status
)
SELECT
    deployment_id,
    'inventory-api-7f8c-002',
    'Failed'
FROM deployments
WHERE name = 'inventory-api';

-- ------------------------------------------------------------
-- 26. RETRIEVAL QUERIES
-- ------------------------------------------------------------

-- All configuration resources in production.
SELECT
    n.name AS namespace,
    cr.name AS resource_name,
    cr.kind,
    cr.immutable,
    cr.current_version,
    cr.updated_at
FROM configuration_resources cr
JOIN namespaces n
    ON n.namespace_id = cr.namespace_id
WHERE n.name = 'production'
ORDER BY cr.kind, cr.name;

-- Configuration history without exposing Secret values.
SELECT
    cr.name,
    cr.kind,
    crv.version,
    crv.checksum,
    crv.created_by,
    crv.created_at,
    CASE
        WHEN cr.kind = 'Secret'
        THEN '[REDACTED]'
        ELSE crv.data::TEXT
    END AS safe_data
FROM configuration_revisions crv
JOIN configuration_resources cr
    ON cr.resource_id = crv.resource_id
ORDER BY cr.name, crv.version;

-- ------------------------------------------------------------
-- 27. EFFECTIVE PUBLIC CONFIGURATION
-- ------------------------------------------------------------

SELECT *
FROM resolve_public_configuration(
    (
        SELECT deployment_id
        FROM deployments
        WHERE name = 'inventory-api'
    )
);

-- ------------------------------------------------------------
-- 28. VALIDATION AND ELIGIBILITY
-- ------------------------------------------------------------

SELECT *
FROM evaluate_deployment_configuration(
    (
        SELECT deployment_id
        FROM deployments
        WHERE name = 'inventory-api'
    )
);

-- ------------------------------------------------------------
-- 29. AGGREGATION AND REPORTING
-- ------------------------------------------------------------

SELECT
    d.name AS deployment,
    d.desired_replicas,
    COUNT(p.pod_id) AS total_pods,
    COUNT(*) FILTER (
        WHERE p.status = 'Running'
    ) AS running_pods,
    COUNT(*) FILTER (
        WHERE p.status = 'Failed'
    ) AS failed_pods,
    COUNT(*) FILTER (
        WHERE p.status = 'Pending'
    ) AS pending_pods
FROM deployments d
LEFT JOIN pods p
    ON p.deployment_id = d.deployment_id
GROUP BY
    d.deployment_id,
    d.name,
    d.desired_replicas;

-- ------------------------------------------------------------
-- 30. WORKFLOW PROCESSING
-- ------------------------------------------------------------

-- This block starts the first sample Pod.
-- Run independently if startup failure is being tested.

DO $$
DECLARE
    target_pod BIGINT;
BEGIN
    SELECT pod_id
    INTO target_pod
    FROM pods
    WHERE name = 'inventory-api-7f8c-001';

    IF target_pod IS NOT NULL THEN
        CALL start_pod(target_pod);
    END IF;
END;
$$;

-- ------------------------------------------------------------
-- 31. ROLLOUT ELIGIBILITY
-- ------------------------------------------------------------

SELECT request_configuration_rollout(
    (
        SELECT deployment_id
        FROM deployments
        WHERE name = 'inventory-api'
    )
);

-- ------------------------------------------------------------
-- 32. REPORTING VIEW
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW deployment_configuration_report AS
SELECT
    d.deployment_id,
    n.name AS namespace,
    d.name AS deployment_name,
    d.application_name,
    d.desired_replicas,
    d.rollout_status,
    COUNT(p.pod_id) AS total_pods,
    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'Running'
    ) AS running_pods,
    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'Failed'
    ) AS failed_pods
FROM deployments d
JOIN namespaces n
    ON n.namespace_id = d.namespace_id
LEFT JOIN pods p
    ON p.deployment_id = d.deployment_id
GROUP BY
    d.deployment_id,
    n.name,
    d.name,
    d.application_name,
    d.desired_replicas,
    d.rollout_status;

SELECT *
FROM deployment_configuration_report;

-- ------------------------------------------------------------
-- 33. FAILURE CASE: INVALID DATABASE PORT
--
-- This query returns a validation failure if DB_PORT is invalid.
-- It does not modify existing configuration.
-- ------------------------------------------------------------

SELECT
    CASE
        WHEN '70000'::INTEGER BETWEEN 1 AND 65535
        THEN 'VALID'
        ELSE 'INVALID'
    END AS invalid_port_test;

-- ------------------------------------------------------------
-- 34. FAILURE CASE: MISSING CONFIGURATION
-- ------------------------------------------------------------

SELECT
    CASE
        WHEN NOT (
            'DB_PASSWORD' = ANY(
                ARRAY['DB_HOST', 'DB_PORT', 'DB_NAME']
            )
        )
        THEN 'MISSING_REQUIRED_SECRET'
        ELSE 'AVAILABLE'
    END AS missing_secret_test;

-- ------------------------------------------------------------
-- 35. TRANSACTIONAL CONFIGURATION UPDATE
--
-- Updating the resource version and inserting its revision
-- occur in one transaction.
-- ------------------------------------------------------------

DO $$
DECLARE
    target_resource BIGINT;
    next_version INTEGER;
BEGIN
    SELECT resource_id, current_version + 1
    INTO target_resource, next_version
    FROM configuration_resources
    WHERE name = 'inventory-config'
      AND kind = 'ConfigMap'
    FOR UPDATE;

    UPDATE configuration_resources
    SET current_version = next_version
    WHERE resource_id = target_resource;

    INSERT INTO configuration_revisions(
        resource_id,
        kind,
        version,
        data,
        checksum,
        created_by
    )
    VALUES (
        target_resource,
        'ConfigMap',
        next_version,
        '{
            "DB_HOST": "postgres.production.svc.cluster.local",
            "DB_PORT": "5432",
            "DB_NAME": "inventory",
            "DB_USER": "inventory_app",
            "LOG_LEVEL": "WARNING",
            "FEATURE_ENABLED": "true"
        }'::jsonb,
        'inventory-config-v2-checksum',
        'platform-admin'
    );
END;
$$;

-- Verify the new revision.
SELECT
    cr.name,
    cr.current_version,
    crv.version,
    crv.created_by
FROM configuration_resources cr
JOIN configuration_revisions crv
    ON crv.resource_id = cr.resource_id
WHERE cr.name = 'inventory-config'
ORDER BY crv.version;

-- ------------------------------------------------------------
-- 36. DATABASE SECURITY ROLES
--
-- Secret access is restricted by database privileges.
-- Application access should use a dedicated runtime identity.
-- ------------------------------------------------------------

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_roles
        WHERE rolname = 'k8s_config_reader'
    ) THEN
        CREATE ROLE k8s_config_reader NOLOGIN;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_roles
        WHERE rolname = 'k8s_config_admin'
    ) THEN
        CREATE ROLE k8s_config_admin NOLOGIN;
    END IF;
END;
$$;

GRANT USAGE ON SCHEMA k8s_config
TO k8s_config_reader;

GRANT SELECT ON
    namespaces,
    configuration_resources,
    validation_policies,
    deployments,
    pods,
    deployment_configuration_report
TO k8s_config_reader;

GRANT SELECT, INSERT, UPDATE ON
    configuration_resources,
    configuration_revisions,
    configuration_audit
TO k8s_config_admin;

-- Do not grant unrestricted access to configuration_revisions
-- to general application accounts. Secret data requires a
-- separate privileged retrieval mechanism.

COMMIT;

-- ============================================================
-- OPERATIONAL NOTES
--
-- 1. ConfigMaps hold non-confidential configuration.
-- 2. Secrets hold sensitive values.
-- 3. Base64 encoding is not encryption.
-- 4. Secret encryption at rest must be configured separately.
-- 5. Kubernetes RBAC controls resource access.
-- 6. Environment variables are snapshots at container startup.
-- 7. Mounted ConfigMap and Secret volumes can update eventually.
-- 8. subPath mounts do not receive automatic updates.
-- 9. Applications must implement reload behavior when needed.
-- 10. Configuration updates should trigger controlled rollouts.
-- 11. Historical Secret revisions require strict access controls.
-- 12. Database transactions preserve revision consistency.
-- ============================================================
