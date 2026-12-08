-- ================================================================
-- KUBERNETES CI/CD RELATIONAL WORKFLOW
-- PostgreSQL 14+
--
-- Models:
-- Repositories, branches, commits, build pipelines, artifacts,
-- container images, vulnerability scans, deployment environments,
-- Kubernetes clusters, deployments, rollout checks and rollback.
--
-- The database represents a CI/CD governance and audit system.
-- It does not directly replace the Kubernetes API server.
-- ================================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS cicd;

SET search_path TO cicd, public;

-- ================================================================
-- ENUM TYPES
-- ================================================================

CREATE TYPE pipeline_status AS ENUM (
    'PENDING',
    'RUNNING',
    'SUCCEEDED',
    'FAILED',
    'CANCELLED'
);

CREATE TYPE pipeline_stage AS ENUM (
    'VALIDATION',
    'BUILD',
    'TEST',
    'SECURITY_SCAN',
    'PUBLISH',
    'DEPLOY',
    'VERIFY',
    'COMPLETE'
);

CREATE TYPE deployment_status AS ENUM (
    'PENDING',
    'PROGRESSING',
    'READY',
    'FAILED',
    'ROLLED_BACK'
);

CREATE TYPE environment_type AS ENUM (
    'DEVELOPMENT',
    'STAGING',
    'PRODUCTION'
);

CREATE TYPE scan_status AS ENUM (
    'PENDING',
    'COMPLETED',
    'FAILED'
);

CREATE TYPE check_status AS ENUM (
    'PENDING',
    'RUNNING',
    'PASSED',
    'FAILED',
    'SKIPPED'
);

-- ================================================================
-- REPOSITORY DOMAIN
-- ================================================================

CREATE TABLE repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_name VARCHAR(100) NOT NULL UNIQUE,
    owner_name VARCHAR(100) NOT NULL,
    default_branch VARCHAR(100) NOT NULL DEFAULT 'main',
    visibility VARCHAR(20) NOT NULL DEFAULT 'PRIVATE'
        CHECK (visibility IN ('PRIVATE', 'PUBLIC', 'INTERNAL')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE branches (
    branch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id) ON DELETE CASCADE,
    branch_name VARCHAR(200) NOT NULL,
    protected BOOLEAN NOT NULL DEFAULT FALSE,
    head_commit_sha VARCHAR(64),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(repository_id, branch_name)
);

CREATE TABLE commits (
    commit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id) ON DELETE CASCADE,
    branch_id BIGINT NOT NULL
        REFERENCES branches(branch_id) ON DELETE CASCADE,
    commit_sha VARCHAR(64) NOT NULL,
    author_name VARCHAR(150) NOT NULL,
    commit_message TEXT NOT NULL,
    committed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(repository_id, commit_sha),
    UNIQUE(commit_id, branch_id)
);

ALTER TABLE branches
ADD CONSTRAINT fk_branch_head_commit
FOREIGN KEY (head_commit_sha)
REFERENCES commits(commit_sha)
DEFERRABLE INITIALLY DEFERRED;

CREATE INDEX idx_commits_branch_date
ON commits(branch_id, committed_at DESC);

-- ================================================================
-- PIPELINE CONFIGURATION
-- ================================================================

CREATE TABLE pipeline_definitions (
    pipeline_definition_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id) ON DELETE CASCADE,
    pipeline_name VARCHAR(150) NOT NULL,
    configuration_version INTEGER NOT NULL DEFAULT 1
        CHECK (configuration_version > 0),
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    UNIQUE(repository_id, pipeline_name)
);

CREATE TABLE pipeline_runs (
    pipeline_run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline_definition_id BIGINT NOT NULL
        REFERENCES pipeline_definitions(pipeline_definition_id),
    commit_id BIGINT NOT NULL
        REFERENCES commits(commit_id),
    status pipeline_status NOT NULL DEFAULT 'PENDING',
    current_stage pipeline_stage,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    failure_reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (
        completed_at IS NULL
        OR started_at IS NULL
        OR completed_at >= started_at
    )
);

CREATE INDEX idx_pipeline_runs_status
ON pipeline_runs(status, created_at DESC);

CREATE INDEX idx_pipeline_runs_commit
ON pipeline_runs(commit_id, created_at DESC);

CREATE TABLE pipeline_stage_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline_run_id BIGINT NOT NULL
        REFERENCES pipeline_runs(pipeline_run_id) ON DELETE CASCADE,
    stage pipeline_stage NOT NULL,
    status check_status NOT NULL,
    event_message TEXT,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX idx_pipeline_events_run_time
ON pipeline_stage_events(pipeline_run_id, occurred_at);

-- ================================================================
-- BUILD ARTIFACTS AND CONTAINER IMAGES
-- ================================================================

CREATE TABLE build_artifacts (
    artifact_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline_run_id BIGINT NOT NULL UNIQUE
        REFERENCES pipeline_runs(pipeline_run_id),
    artifact_name VARCHAR(200) NOT NULL,
    artifact_version VARCHAR(100) NOT NULL,
    checksum VARCHAR(128) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE container_images (
    image_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    artifact_id BIGINT NOT NULL
        REFERENCES build_artifacts(artifact_id),
    registry VARCHAR(255) NOT NULL,
    image_name VARCHAR(200) NOT NULL,
    image_tag VARCHAR(128) NOT NULL,
    image_digest VARCHAR(71) NOT NULL,
    published BOOLEAN NOT NULL DEFAULT FALSE,
    published_at TIMESTAMPTZ,
    UNIQUE(registry, image_name, image_tag),
    UNIQUE(registry, image_name, image_digest),
    CHECK (image_digest ~ '^sha256:[a-f0-9]{64}$')
);

CREATE INDEX idx_images_digest
ON container_images(image_digest);

-- ================================================================
-- SECURITY SCANNING
-- ================================================================

CREATE TABLE vulnerability_scans (
    scan_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id),
    status scan_status NOT NULL DEFAULT 'PENDING',
    critical_count INTEGER NOT NULL DEFAULT 0 CHECK (critical_count >= 0),
    high_count INTEGER NOT NULL DEFAULT 0 CHECK (high_count >= 0),
    medium_count INTEGER NOT NULL DEFAULT 0 CHECK (medium_count >= 0),
    low_count INTEGER NOT NULL DEFAULT 0 CHECK (low_count >= 0),
    scanner_version VARCHAR(50) NOT NULL,
    completed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX idx_scans_image_status
ON vulnerability_scans(image_id, status);

-- ================================================================
-- KUBERNETES ENVIRONMENTS AND CLUSTERS
-- ================================================================

CREATE TABLE deployment_environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    environment_name VARCHAR(100) NOT NULL UNIQUE,
    environment environment_type NOT NULL,
    namespace VARCHAR(63) NOT NULL,
    minimum_ready_replicas INTEGER NOT NULL DEFAULT 1
        CHECK (minimum_ready_replicas > 0),
    require_security_scan BOOLEAN NOT NULL DEFAULT TRUE,
    allow_medium_vulnerabilities BOOLEAN NOT NULL DEFAULT FALSE,
    UNIQUE(environment_name, namespace)
);

CREATE TABLE kubernetes_clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(150) NOT NULL UNIQUE,
    api_endpoint TEXT NOT NULL,
    region VARCHAR(100) NOT NULL,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE environment_clusters (
    environment_id BIGINT NOT NULL
        REFERENCES deployment_environments(environment_id),
    cluster_id BIGINT NOT NULL
        REFERENCES kubernetes_clusters(cluster_id),
    PRIMARY KEY(environment_id, cluster_id)
);

-- ================================================================
-- DEPLOYMENT POLICIES
-- ================================================================

CREATE TABLE deployment_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    environment_id BIGINT NOT NULL
        REFERENCES deployment_environments(environment_id),
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),
    required_branch VARCHAR(100) NOT NULL DEFAULT 'main',
    require_passing_tests BOOLEAN NOT NULL DEFAULT TRUE,
    require_successful_security_scan BOOLEAN NOT NULL DEFAULT TRUE,
    require_immutable_image BOOLEAN NOT NULL DEFAULT TRUE,
    maximum_critical_vulnerabilities INTEGER NOT NULL DEFAULT 0
        CHECK (maximum_critical_vulnerabilities >= 0),
    maximum_high_vulnerabilities INTEGER NOT NULL DEFAULT 0
        CHECK (maximum_high_vulnerabilities >= 0),
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    UNIQUE(environment_id, repository_id)
);

-- ================================================================
-- PIPELINE STATUS CHECKS
-- ================================================================

CREATE TABLE status_checks (
    status_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline_run_id BIGINT NOT NULL
        REFERENCES pipeline_runs(pipeline_run_id) ON DELETE CASCADE,
    check_name VARCHAR(150) NOT NULL,
    status check_status NOT NULL DEFAULT 'PENDING',
    duration_ms BIGINT CHECK (duration_ms IS NULL OR duration_ms >= 0),
    failure_message TEXT,
    checked_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(pipeline_run_id, check_name)
);

CREATE INDEX idx_status_checks_run_status
ON status_checks(pipeline_run_id, status);

-- ================================================================
-- KUBERNETES DEPLOYMENTS
-- ================================================================

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline_run_id BIGINT NOT NULL
        REFERENCES pipeline_runs(pipeline_run_id),
    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id),
    environment_id BIGINT NOT NULL
        REFERENCES deployment_environments(environment_id),
    cluster_id BIGINT NOT NULL
        REFERENCES kubernetes_clusters(cluster_id),
    application_name VARCHAR(100) NOT NULL,
    deployment_revision INTEGER NOT NULL CHECK (deployment_revision > 0),
    desired_replicas INTEGER NOT NULL CHECK (desired_replicas > 0),
    ready_replicas INTEGER NOT NULL DEFAULT 0,
    status deployment_status NOT NULL DEFAULT 'PENDING',
    previous_deployment_id BIGINT
        REFERENCES deployments(deployment_id),
    started_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    completed_at TIMESTAMPTZ,
    failure_reason TEXT,

    CHECK (ready_replicas >= 0),
    CHECK (ready_replicas <= desired_replicas),
    CHECK (
        completed_at IS NULL
        OR completed_at >= started_at
    ),

    UNIQUE(environment_id, application_name, deployment_revision)
);

CREATE INDEX idx_deployments_application
ON deployments(environment_id, application_name, deployment_revision DESC);

CREATE INDEX idx_deployments_status
ON deployments(status, started_at DESC);

CREATE TABLE rollout_checks (
    rollout_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id) ON DELETE CASCADE,
    check_name VARCHAR(150) NOT NULL,
    passed BOOLEAN NOT NULL,
    observed_value TEXT,
    expected_value TEXT,
    checked_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ================================================================
-- PIPELINE INTEGRITY TRIGGERS
-- ================================================================

CREATE OR REPLACE FUNCTION validate_pipeline_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status IN ('SUCCEEDED', 'FAILED', 'CANCELLED')
       AND NEW.status <> OLD.status THEN
        RAISE EXCEPTION
            'Terminal pipeline status cannot be changed from %',
            OLD.status;
    END IF;

    IF OLD.status = 'PENDING'
       AND NEW.status NOT IN ('PENDING', 'RUNNING', 'CANCELLED', 'FAILED') THEN
        RAISE EXCEPTION 'Invalid pipeline transition.';
    END IF;

    IF OLD.status = 'RUNNING'
       AND NEW.status NOT IN ('RUNNING', 'SUCCEEDED', 'FAILED', 'CANCELLED') THEN
        RAISE EXCEPTION 'Invalid pipeline transition.';
    END IF;

    IF NEW.status = 'RUNNING' AND NEW.started_at IS NULL THEN
        NEW.started_at := CURRENT_TIMESTAMP;
    END IF;

    IF NEW.status IN ('SUCCEEDED', 'FAILED', 'CANCELLED')
       AND NEW.completed_at IS NULL THEN
        NEW.completed_at := CURRENT_TIMESTAMP;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_pipeline_transition
BEFORE UPDATE ON pipeline_runs
FOR EACH ROW
EXECUTE FUNCTION validate_pipeline_transition();

CREATE OR REPLACE FUNCTION validate_deployment_state()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status IN ('READY', 'FAILED', 'ROLLED_BACK')
       AND NEW.status <> OLD.status THEN
        RAISE EXCEPTION
            'Terminal deployment state cannot be changed.';
    END IF;

    IF NEW.status = 'READY'
       AND NEW.ready_replicas <> NEW.desired_replicas THEN
        RAISE EXCEPTION
            'A deployment cannot be READY until all desired replicas are ready.';
    END IF;

    IF NEW.status = 'READY' AND NEW.completed_at IS NULL THEN
        NEW.completed_at := CURRENT_TIMESTAMP;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_deployment_state
BEFORE UPDATE ON deployments
FOR EACH ROW
EXECUTE FUNCTION validate_deployment_state();

-- ================================================================
-- DEPLOYMENT ELIGIBILITY FUNCTION
-- ================================================================

CREATE OR REPLACE FUNCTION deployment_eligibility(
    p_pipeline_run_id BIGINT,
    p_environment_id BIGINT
)
RETURNS TABLE (
    eligible BOOLEAN,
    reason TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_policy deployment_policies%ROWTYPE;
    v_environment deployment_environments%ROWTYPE;
    v_branch TEXT;
    v_pipeline_status pipeline_status;
    v_critical INTEGER := 0;
    v_high INTEGER := 0;
    v_medium INTEGER := 0;
    v_failed_checks INTEGER := 0;
    v_total_checks INTEGER := 0;
    v_scan_status scan_status;
    v_image_published BOOLEAN;
BEGIN
    SELECT *
    INTO v_environment
    FROM deployment_environments
    WHERE environment_id = p_environment_id;

    IF NOT FOUND THEN
        RETURN QUERY SELECT FALSE, 'Environment does not exist';
        RETURN;
    END IF;

    SELECT p.*
    INTO v_policy
    FROM deployment_policies p
    JOIN pipeline_runs r
      ON r.pipeline_run_id = p_pipeline_run_id
    JOIN pipeline_definitions d
      ON d.pipeline_definition_id = r.pipeline_definition_id
    WHERE p.environment_id = p_environment_id
      AND p.repository_id = d.repository_id
      AND p.enabled = TRUE;

    IF NOT FOUND THEN
        RETURN QUERY SELECT FALSE, 'No active deployment policy';
        RETURN;
    END IF;

    SELECT r.status, b.branch_name
    INTO v_pipeline_status, v_branch
    FROM pipeline_runs r
    JOIN commits c ON c.commit_id = r.commit_id
    JOIN branches b ON b.branch_id = c.branch_id
    WHERE r.pipeline_run_id = p_pipeline_run_id;

    IF v_pipeline_status <> 'SUCCEEDED' THEN
        RETURN QUERY SELECT FALSE, 'Pipeline has not succeeded';
        RETURN;
    END IF;

    IF v_branch <> v_policy.required_branch THEN
        RETURN QUERY SELECT FALSE, 'Source branch violates deployment policy';
        RETURN;
    END IF;

    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE status <> 'PASSED')
    INTO v_total_checks, v_failed_checks
    FROM status_checks
    WHERE pipeline_run_id = p_pipeline_run_id;

    IF v_policy.require_passing_tests
       AND (v_total_checks = 0 OR v_failed_checks > 0) THEN
        RETURN QUERY SELECT FALSE, 'Required status checks failed or missing';
        RETURN;
    END IF;

    SELECT i.published
    INTO v_image_published
    FROM container_images i
    JOIN build_artifacts a ON a.artifact_id = i.artifact_id
    WHERE a.pipeline_run_id = p_pipeline_run_id
    ORDER BY i.image_id DESC
    LIMIT 1;

    IF NOT FOUND OR NOT v_image_published THEN
        RETURN QUERY SELECT FALSE, 'Container image is not published';
        RETURN;
    END IF;

    SELECT s.status,
           s.critical_count,
           s.high_count,
           s.medium_count
    INTO v_scan_status, v_critical, v_high, v_medium
    FROM vulnerability_scans s
    JOIN container_images i ON i.image_id = s.image_id
    JOIN build_artifacts a ON a.artifact_id = i.artifact_id
    WHERE a.pipeline_run_id = p_pipeline_run_id
    ORDER BY s.created_at DESC
    LIMIT 1;

    IF v_policy.require_successful_security_scan
       OR v_environment.require_security_scan THEN

        IF v_scan_status IS DISTINCT FROM 'COMPLETED' THEN
            RETURN QUERY SELECT FALSE, 'Security scan incomplete';
            RETURN;
        END IF;

        IF v_critical > v_policy.maximum_critical_vulnerabilities
           OR v_high > v_policy.maximum_high_vulnerabilities THEN
            RETURN QUERY SELECT FALSE, 'Security vulnerability threshold exceeded';
            RETURN;
        END IF;

        IF NOT v_environment.allow_medium_vulnerabilities
           AND v_medium > 0 THEN
            RETURN QUERY SELECT FALSE, 'Medium vulnerability policy violation';
            RETURN;
        END IF;
    END IF;

    RETURN QUERY SELECT TRUE, 'All deployment policy conditions satisfied';
END;
$$;

-- ================================================================
-- PIPELINE REPORTING VIEW
-- ================================================================

CREATE OR REPLACE VIEW pipeline_execution_report AS
SELECT
    r.pipeline_run_id,
    repo.repository_name,
    b.branch_name,
    c.commit_sha,
    r.status AS pipeline_status,
    r.current_stage,
    r.started_at,
    r.completed_at,
    COUNT(DISTINCT sc.status_check_id) AS total_checks,
    COUNT(DISTINCT sc.status_check_id)
        FILTER (WHERE sc.status = 'PASSED') AS passed_checks,
    COUNT(DISTINCT d.deployment_id) AS deployments
FROM pipeline_runs r
JOIN pipeline_definitions pd
    ON pd.pipeline_definition_id = r.pipeline_definition_id
JOIN repositories repo
    ON repo.repository_id = pd.repository_id
JOIN commits c
    ON c.commit_id = r.commit_id
JOIN branches b
    ON b.branch_id = c.branch_id
LEFT JOIN status_checks sc
    ON sc.pipeline_run_id = r.pipeline_run_id
LEFT JOIN deployments d
    ON d.pipeline_run_id = r.pipeline_run_id
GROUP BY
    r.pipeline_run_id,
    repo.repository_name,
    b.branch_name,
    c.commit_sha,
    r.status,
    r.current_stage,
    r.started_at,
    r.completed_at;

-- ================================================================
-- SAMPLE DATA
-- ================================================================

INSERT INTO repositories (
    repository_name, owner_name, default_branch, visibility
)
VALUES
    ('payment-api', 'platform-team', 'main', 'PRIVATE'),
    ('inventory-api', 'platform-team', 'main', 'PRIVATE');

INSERT INTO branches (
    repository_id, branch_name, protected
)
SELECT repository_id, 'main', TRUE
FROM repositories;

INSERT INTO branches (
    repository_id, branch_name, protected
)
SELECT repository_id, 'feature/inventory-cache', FALSE
FROM repositories
WHERE repository_name = 'inventory-api';

INSERT INTO commits (
    repository_id,
    branch_id,
    commit_sha,
    author_name,
    commit_message
)
SELECT
    r.repository_id,
    b.branch_id,
    'a1b2c3d4e5f6',
    'platform-engineer',
    'Initial production application release'
FROM repositories r
JOIN branches b ON b.repository_id = r.repository_id
WHERE r.repository_name = 'payment-api'
AND b.branch_name = 'main';

INSERT INTO commits (
    repository_id,
    branch_id,
    commit_sha,
    author_name,
    commit_message
)
SELECT
    r.repository_id,
    b.branch_id,
    'b1c2d3e4f5a6',
    'developer',
    'Inventory caching feature'
FROM repositories r
JOIN branches b ON b.repository_id = r.repository_id
WHERE r.repository_name = 'inventory-api'
AND b.branch_name = 'feature/inventory-cache';

INSERT INTO commits (
    repository_id,
    branch_id,
    commit_sha,
    author_name,
    commit_message
)
SELECT
    r.repository_id,
    b.branch_id,
    'c1d2e3f4a5b6',
    'release-engineer',
    'Inventory production release'
FROM repositories r
JOIN branches b ON b.repository_id = r.repository_id
WHERE r.repository_name = 'inventory-api'
AND b.branch_name = 'main';

UPDATE branches b
SET head_commit_sha = c.commit_sha
FROM commits c
WHERE b.branch_id = c.branch_id;

INSERT INTO pipeline_definitions (
    repository_id, pipeline_name
)
SELECT repository_id, 'kubernetes-production-pipeline'
FROM repositories;

INSERT INTO deployment_environments (
    environment_name,
    environment,
    namespace,
    minimum_ready_replicas,
    require_security_scan,
    allow_medium_vulnerabilities
)
VALUES
    ('development', 'DEVELOPMENT', 'development', 1, TRUE, TRUE),
    ('staging', 'STAGING', 'staging', 2, TRUE, TRUE),
    ('production', 'PRODUCTION', 'production', 3, TRUE, FALSE);

INSERT INTO kubernetes_clusters (
    cluster_name, api_endpoint, region
)
VALUES
    ('dev-cluster', 'https://dev.example.com', 'ap-south-1'),
    ('production-cluster', 'https://prod.example.com', 'ap-south-1');

INSERT INTO environment_clusters
SELECT e.environment_id, c.cluster_id
FROM deployment_environments e
CROSS JOIN kubernetes_clusters c
WHERE (e.environment = 'DEVELOPMENT' AND c.cluster_name = 'dev-cluster')
   OR (e.environment = 'PRODUCTION' AND c.cluster_name = 'production-cluster');

INSERT INTO deployment_policies (
    environment_id,
    repository_id,
    required_branch,
    require_passing_tests,
    require_successful_security_scan,
    require_immutable_image,
    maximum_critical_vulnerabilities,
    maximum_high_vulnerabilities
)
SELECT
    e.environment_id,
    r.repository_id,
    'main',
    TRUE,
    TRUE,
    TRUE,
    0,
    0
FROM deployment_environments e
CROSS JOIN repositories r
WHERE e.environment = 'PRODUCTION';

INSERT INTO pipeline_runs (
    pipeline_definition_id,
    commit_id,
    status,
    current_stage,
    started_at
)
SELECT
    pd.pipeline_definition_id,
    c.commit_id,
    'RUNNING',
    'BUILD',
    CURRENT_TIMESTAMP
FROM pipeline_definitions pd
JOIN repositories r
    ON r.repository_id = pd.repository_id
JOIN commits c
    ON c.repository_id = r.repository_id
WHERE r.repository_name = 'payment-api';

-- Record the first pipeline as successful.
UPDATE pipeline_runs
SET status = 'SUCCEEDED',
    current_stage = 'COMPLETE'
WHERE pipeline_run_id = 1;

INSERT INTO pipeline_runs (
    pipeline_definition_id,
    commit_id,
    status,
    current_stage,
    started_at
)
SELECT
    pd.pipeline_definition_id,
    c.commit_id,
    'FAILED',
    'TEST',
    CURRENT_TIMESTAMP
FROM pipeline_definitions pd
JOIN repositories r
    ON r.repository_id = pd.repository_id
JOIN commits c
    ON c.repository_id = r.repository_id
WHERE r.repository_name = 'inventory-api'
AND c.commit_sha = 'b1c2d3e4f5a6';

UPDATE pipeline_runs
SET failure_reason = 'Integration test failed'
WHERE pipeline_run_id = 2;

-- ================================================================
-- STATUS CHECK RECORDS
-- ================================================================

INSERT INTO status_checks (
    pipeline_run_id, check_name, status, duration_ms
)
VALUES
    (1, 'unit-tests', 'PASSED', 1200),
    (1, 'integration-tests', 'PASSED', 2500),
    (1, 'container-tests', 'PASSED', 1800),
    (1, 'manifest-validation', 'PASSED', 400),
    (2, 'unit-tests', 'PASSED', 1100),
    (2, 'integration-tests', 'FAILED', 2200),
    (2, 'container-tests', 'SKIPPED', NULL);

-- ================================================================
-- FIRST SUCCESSFUL IMAGE AND SECURITY SCAN
-- ================================================================

INSERT INTO build_artifacts (
    pipeline_run_id,
    artifact_name,
    artifact_version,
    checksum
)
VALUES (
    1,
    'payment-api',
    '1.0.0',
    repeat('a', 64)
);

INSERT INTO container_images (
    artifact_id,
    registry,
    image_name,
    image_tag,
    image_digest,
    published,
    published_at
)
VALUES (
    1,
    'registry.example.com',
    'payment-api',
    '1.0.0',
    'sha256:' || repeat('b', 64),
    TRUE,
    CURRENT_TIMESTAMP
);

INSERT INTO vulnerability_scans (
    image_id,
    status,
    critical_count,
    high_count,
    medium_count,
    low_count,
    scanner_version,
    completed_at
)
VALUES (
    1,
    'COMPLETED',
    0,
    0,
    0,
    2,
    'scanner-2.1',
    CURRENT_TIMESTAMP
);

-- ================================================================
-- FIRST KUBERNETES DEPLOYMENT
-- ================================================================

INSERT INTO deployments (
    pipeline_run_id,
    image_id,
    environment_id,
    cluster_id,
    application_name,
    deployment_revision,
    desired_replicas,
    ready_replicas,
    status,
    completed_at
)
SELECT
    1,
    i.image_id,
    e.environment_id,
    c.cluster_id,
    'payment-api',
    1,
    3,
    3,
    'READY',
    CURRENT_TIMESTAMP
FROM container_images i
JOIN deployment_environments e
    ON e.environment = 'PRODUCTION'
JOIN kubernetes_clusters c
    ON c.cluster_name = 'production-cluster';

INSERT INTO rollout_checks (
    deployment_id,
    check_name,
    passed,
    observed_value,
    expected_value
)
VALUES
    (1, 'replica-readiness', TRUE, '3/3', '3/3'),
    (1, 'service-health', TRUE, 'HTTP 200', 'HTTP 200'),
    (1, 'pod-availability', TRUE, '3 available', '3 available');

-- ================================================================
-- ELIGIBILITY AND REPORTING QUERIES
-- ================================================================

-- 1. Inspect pipeline execution.
SELECT *
FROM pipeline_execution_report
ORDER BY pipeline_run_id;

-- 2. Inspect required automated checks.
SELECT
    pipeline_run_id,
    check_name,
    status,
    duration_ms,
    failure_message
FROM status_checks
ORDER BY pipeline_run_id, check_name;

-- 3. Evaluate production deployment eligibility.
SELECT *
FROM deployment_eligibility(1, 3);

-- 4. Identify failed or incomplete pipeline runs.
SELECT
    pipeline_run_id,
    status,
    current_stage,
    failure_reason
FROM pipeline_runs
WHERE status IN ('FAILED', 'CANCELLED');

-- 5. Calculate pipeline success rates.
SELECT
    status,
    COUNT(*) AS run_count,
    ROUND(
        100.0 * COUNT(*) / SUM(COUNT(*)) OVER (),
        2
    ) AS percentage
FROM pipeline_runs
GROUP BY status
ORDER BY run_count DESC;

-- 6. Deployment history.
SELECT
    application_name,
    deployment_revision,
    status,
    desired_replicas,
    ready_replicas,
    started_at
FROM deployments
ORDER BY application_name, deployment_revision DESC;

-- 7. Vulnerability exposure report.
SELECT
    i.image_name,
    i.image_tag,
    s.status,
    s.critical_count,
    s.high_count,
    s.medium_count,
    s.low_count
FROM vulnerability_scans s
JOIN container_images i ON i.image_id = s.image_id
ORDER BY s.created_at DESC;

-- ================================================================
-- TRANSACTIONAL DEPLOYMENT REGISTRATION PROCEDURE
-- ================================================================

CREATE OR REPLACE PROCEDURE register_deployment(
    p_pipeline_run_id BIGINT,
    p_environment_id BIGINT,
    p_cluster_id BIGINT,
    p_application_name VARCHAR,
    p_desired_replicas INTEGER
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_eligible BOOLEAN;
    v_reason TEXT;
    v_image_id BIGINT;
    v_revision INTEGER;
    v_previous_id BIGINT;
    v_minimum_replicas INTEGER;
BEGIN
    IF p_desired_replicas < 1 THEN
        RAISE EXCEPTION 'Desired replicas must be positive';
    END IF;

    SELECT eligible, reason
    INTO v_eligible, v_reason
    FROM deployment_eligibility(
        p_pipeline_run_id,
        p_environment_id
    );

    IF NOT v_eligible THEN
        RAISE EXCEPTION 'Deployment rejected: %', v_reason;
    END IF;

    SELECT minimum_ready_replicas
    INTO v_minimum_replicas
    FROM deployment_environments
    WHERE environment_id = p_environment_id;

    IF p_desired_replicas < v_minimum_replicas THEN
        RAISE EXCEPTION 'Replica count is below environment policy';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM environment_clusters
        WHERE environment_id = p_environment_id
          AND cluster_id = p_cluster_id
    ) THEN
        RAISE EXCEPTION 'Cluster is not authorized for environment';
    END IF;

    SELECT i.image_id
    INTO v_image_id
    FROM container_images i
    JOIN build_artifacts a ON a.artifact_id = i.artifact_id
    WHERE a.pipeline_run_id = p_pipeline_run_id
      AND i.published = TRUE
    ORDER BY i.image_id DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Published image does not exist';
    END IF;

    PERFORM 1
    FROM deployments
    WHERE environment_id = p_environment_id
      AND application_name = p_application_name
    ORDER BY deployment_revision DESC
    LIMIT 1
    FOR UPDATE;

    SELECT deployment_id, deployment_revision
    INTO v_previous_id, v_revision
    FROM deployments
    WHERE environment_id = p_environment_id
      AND application_name = p_application_name
    ORDER BY deployment_revision DESC
    LIMIT 1;

    IF NOT FOUND THEN
        v_revision := 0;
        v_previous_id := NULL;
    END IF;

    INSERT INTO deployments (
        pipeline_run_id,
        image_id,
        environment_id,
        cluster_id,
        application_name,
        deployment_revision,
        desired_replicas,
        ready_replicas,
        status,
        previous_deployment_id
    )
    VALUES (
        p_pipeline_run_id,
        v_image_id,
        p_environment_id,
        p_cluster_id,
        p_application_name,
        v_revision + 1,
        p_desired_replicas,
        0,
        'PROGRESSING',
        v_previous_id
    );

END;
$$;

-- Example of a successful transactional deployment registration.
BEGIN;

CALL register_deployment(
    1,
    3,
    2,
    'payment-api',
    3
);

COMMIT;

-- ================================================================
-- ROLLBACK HISTORY QUERY
-- ================================================================

SELECT
    current.deployment_id AS current_deployment,
    current.application_name,
    current.deployment_revision AS current_revision,
    previous.deployment_id AS previous_deployment,
    previous.deployment_revision AS previous_revision,
    previous.status AS previous_status
FROM deployments current
LEFT JOIN deployments previous
    ON previous.deployment_id = current.previous_deployment_id
ORDER BY current.deployment_id;

-- ================================================================
-- OPERATIONAL OBSERVABILITY
-- ================================================================

CREATE OR REPLACE VIEW deployment_health_report AS
SELECT
    e.environment_name,
    d.application_name,
    d.deployment_revision,
    d.status,
    d.desired_replicas,
    d.ready_replicas,
    ROUND(
        100.0 * d.ready_replicas /
        NULLIF(d.desired_replicas, 0),
        2
    ) AS readiness_percentage,
    i.image_name,
    i.image_digest,
    d.started_at
FROM deployments d
JOIN deployment_environments e
    ON e.environment_id = d.environment_id
JOIN container_images i
    ON i.image_id = d.image_id;

SELECT *
FROM deployment_health_report
ORDER BY started_at DESC;

COMMIT;
