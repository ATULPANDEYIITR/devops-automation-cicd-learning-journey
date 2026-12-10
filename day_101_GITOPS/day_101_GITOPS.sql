/*
===============================================================================
GITOPS: DECLARATIVE DEPLOYMENT AND RECONCILIATION DATABASE
===============================================================================

PostgreSQL 15+

Models:
1. Git repositories
2. Repository branches
3. Immutable Git revisions
4. Applications
5. Declarative manifests
6. Desired resources
7. Cluster resources
8. Deployment policies
9. Reconciliation operations
10. Drift detection
11. Health checks
12. Deployment history
13. Rollback records
14. Audit events

The database separates desired state from actual cluster state.

Git remains the authoritative source of desired configuration.
The cluster resource tables represent observed infrastructure state.

Sensitive configuration values must be stored in an external
secret manager rather than ordinary Git manifests.
===============================================================================
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS gitops;

SET search_path TO gitops, public;

-- ============================================================================
-- ENUM TYPES
-- ============================================================================

CREATE TYPE resource_kind AS ENUM (
    'Deployment',
    'Service',
    'ConfigMap',
    'Ingress'
);

CREATE TYPE sync_mode AS ENUM (
    'manual',
    'automatic'
);

CREATE TYPE deployment_status AS ENUM (
    'pending',
    'reconciling',
    'healthy',
    'degraded',
    'failed',
    'rolled_back'
);

CREATE TYPE change_type AS ENUM (
    'created',
    'updated',
    'deleted',
    'unchanged'
);

CREATE TYPE reconciliation_trigger AS ENUM (
    'git_commit',
    'scheduled',
    'manual',
    'drift_detection',
    'rollback'
);

CREATE TYPE check_status AS ENUM (
    'pending',
    'passed',
    'failed',
    'unknown'
);

-- ============================================================================
-- REPOSITORIES
-- ============================================================================

CREATE TABLE repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_name VARCHAR(150) NOT NULL UNIQUE,

    repository_url TEXT NOT NULL UNIQUE,

    provider VARCHAR(30) NOT NULL DEFAULT 'git',

    default_branch VARCHAR(100) NOT NULL DEFAULT 'main',

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT repository_name_valid
        CHECK (
            repository_name ~ '^[a-zA-Z0-9._-]+$'
        ),

    CONSTRAINT repository_url_valid
        CHECK (
            repository_url LIKE 'https://%'
        )
);

-- ============================================================================
-- BRANCHES
-- ============================================================================

CREATE TABLE branches (
    branch_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),

    branch_name VARCHAR(100) NOT NULL,

    protected BOOLEAN NOT NULL DEFAULT TRUE,

    head_commit_id VARCHAR(64),

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(repository_id, branch_name)
);

CREATE INDEX idx_branches_repository
    ON branches(repository_id);

-- ============================================================================
-- GIT REVISIONS
-- ============================================================================

CREATE TABLE git_revisions (
    revision_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    branch_id BIGINT NOT NULL
        REFERENCES branches(branch_id),

    commit_hash VARCHAR(64) NOT NULL,

    parent_commit_hash VARCHAR(64),

    commit_message TEXT NOT NULL,

    author_name VARCHAR(150) NOT NULL,

    manifest_hash VARCHAR(64) NOT NULL,

    committed_at TIMESTAMPTZ NOT NULL,

    UNIQUE(branch_id, commit_hash),

    CONSTRAINT commit_hash_valid
        CHECK (
            commit_hash ~ '^[a-fA-F0-9]{7,64}$'
        ),

    CONSTRAINT manifest_hash_valid
        CHECK (
            manifest_hash ~ '^[a-fA-F0-9]{64}$'
        )
);

CREATE INDEX idx_revisions_branch_time
    ON git_revisions(branch_id, committed_at DESC);

CREATE INDEX idx_revisions_commit_hash
    ON git_revisions(commit_hash);

ALTER TABLE branches
    ADD CONSTRAINT branch_head_revision_fk
    FOREIGN KEY (branch_id, head_commit_id)
    REFERENCES git_revisions(branch_id, commit_hash)
    DEFERRABLE INITIALLY DEFERRED;

-- ============================================================================
-- APPLICATIONS
-- ============================================================================

CREATE TABLE applications (
    application_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),

    application_name VARCHAR(150) NOT NULL,

    branch_id BIGINT NOT NULL
        REFERENCES branches(branch_id),

    manifest_path TEXT NOT NULL,

    target_cluster VARCHAR(150) NOT NULL,

    target_namespace VARCHAR(100) NOT NULL,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(repository_id, application_name),

    CONSTRAINT namespace_valid
        CHECK (
            target_namespace ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$'
        )
);

CREATE INDEX idx_applications_branch
    ON applications(branch_id);

CREATE INDEX idx_applications_cluster
    ON applications(target_cluster, target_namespace);

-- ============================================================================
-- DEPLOYMENT POLICIES
-- ============================================================================

CREATE TABLE deployment_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL UNIQUE
        REFERENCES applications(application_id),

    sync_mode sync_mode NOT NULL DEFAULT 'automatic',

    automatic_pruning BOOLEAN NOT NULL DEFAULT TRUE,

    self_healing BOOLEAN NOT NULL DEFAULT TRUE,

    require_healthy_resources BOOLEAN NOT NULL DEFAULT TRUE,

    require_pinned_images BOOLEAN NOT NULL DEFAULT TRUE,

    maximum_replicas INTEGER NOT NULL DEFAULT 100,

    retry_limit INTEGER NOT NULL DEFAULT 3,

    retry_delay_seconds INTEGER NOT NULL DEFAULT 5,

    allow_manual_override BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (maximum_replicas BETWEEN 0 AND 10000),

    CHECK (retry_limit BETWEEN 0 AND 20),

    CHECK (retry_delay_seconds BETWEEN 0 AND 3600)
);

-- ============================================================================
-- DECLARATIVE MANIFESTS
-- ============================================================================

CREATE TABLE manifests (
    manifest_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    revision_id BIGINT NOT NULL
        REFERENCES git_revisions(revision_id),

    manifest_path TEXT NOT NULL,

    manifest_content JSONB NOT NULL,

    validation_passed BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(application_id, revision_id, manifest_path),

    CHECK (jsonb_typeof(manifest_content) = 'object')
);

CREATE INDEX idx_manifests_revision
    ON manifests(revision_id);

CREATE INDEX idx_manifests_content
    ON manifests USING GIN(manifest_content);

-- ============================================================================
-- DESIRED RESOURCES
-- ============================================================================

CREATE TABLE desired_resources (
    desired_resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    manifest_id BIGINT NOT NULL
        REFERENCES manifests(manifest_id),

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    kind resource_kind NOT NULL,

    resource_name VARCHAR(150) NOT NULL,

    namespace VARCHAR(100) NOT NULL,

    specification JSONB NOT NULL,

    specification_hash VARCHAR(64) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(manifest_id, kind, resource_name, namespace),

    CHECK (jsonb_typeof(specification) = 'object'),

    CHECK (namespace <> '')
);

CREATE INDEX idx_desired_application
    ON desired_resources(application_id, manifest_id);

CREATE INDEX idx_desired_resource_identity
    ON desired_resources(namespace, kind, resource_name);

CREATE INDEX idx_desired_specification
    ON desired_resources USING GIN(specification);

-- ============================================================================
-- ACTUAL CLUSTER RESOURCES
-- ============================================================================

CREATE TABLE cluster_resources (
    cluster_resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    kind resource_kind NOT NULL,

    resource_name VARCHAR(150) NOT NULL,

    namespace VARCHAR(100) NOT NULL,

    actual_specification JSONB NOT NULL,

    actual_hash VARCHAR(64) NOT NULL,

    last_observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(application_id, kind, resource_name, namespace),

    CHECK (jsonb_typeof(actual_specification) = 'object')
);

CREATE INDEX idx_cluster_application
    ON cluster_resources(application_id);

CREATE INDEX idx_cluster_identity
    ON cluster_resources(namespace, kind, resource_name);

-- ============================================================================
-- RECONCILIATION OPERATIONS
-- ============================================================================

CREATE TABLE reconciliation_runs (
    reconciliation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    revision_id BIGINT NOT NULL
        REFERENCES git_revisions(revision_id),

    trigger_type reconciliation_trigger NOT NULL,

    status deployment_status NOT NULL DEFAULT 'pending',

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    completed_at TIMESTAMPTZ,

    error_message TEXT,

    attempt_number INTEGER NOT NULL DEFAULT 1,

    CHECK (attempt_number > 0),

    CHECK (
        completed_at IS NULL OR completed_at >= started_at
    )
);

CREATE INDEX idx_reconciliation_application
    ON reconciliation_runs(application_id, started_at DESC);

CREATE INDEX idx_reconciliation_status
    ON reconciliation_runs(status)
    WHERE status IN ('pending', 'reconciling', 'failed');

-- ============================================================================
-- RESOURCE CHANGE HISTORY
-- ============================================================================

CREATE TABLE resource_changes (
    change_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    reconciliation_id BIGINT NOT NULL
        REFERENCES reconciliation_runs(reconciliation_id),

    desired_resource_id BIGINT
        REFERENCES desired_resources(desired_resource_id),

    kind resource_kind NOT NULL,

    resource_name VARCHAR(150) NOT NULL,

    namespace VARCHAR(100) NOT NULL,

    change change_type NOT NULL,

    previous_hash VARCHAR(64),

    desired_hash VARCHAR(64),

    changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_resource_changes_run
    ON resource_changes(reconciliation_id);

CREATE INDEX idx_resource_changes_identity
    ON resource_changes(namespace, kind, resource_name);

-- ============================================================================
-- HEALTH CHECKS
-- ============================================================================

CREATE TABLE health_checks (
    health_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    reconciliation_id BIGINT NOT NULL
        REFERENCES reconciliation_runs(reconciliation_id),

    resource_name VARCHAR(150) NOT NULL,

    check_name VARCHAR(150) NOT NULL,

    status check_status NOT NULL DEFAULT 'pending',

    desired_value INTEGER,

    observed_value INTEGER,

    message TEXT,

    checked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (
        desired_value IS NULL OR desired_value >= 0
    ),

    CHECK (
        observed_value IS NULL OR observed_value >= 0
    )
);

CREATE INDEX idx_health_checks_run
    ON health_checks(reconciliation_id, status);

-- ============================================================================
-- DRIFT DETECTION
-- ============================================================================

CREATE TABLE drift_events (
    drift_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    desired_resource_id BIGINT
        REFERENCES desired_resources(desired_resource_id),

    cluster_resource_id BIGINT
        REFERENCES cluster_resources(cluster_resource_id),

    resource_name VARCHAR(150) NOT NULL,

    namespace VARCHAR(100) NOT NULL,

    drift_type VARCHAR(30) NOT NULL,

    desired_hash VARCHAR(64),

    actual_hash VARCHAR(64),

    detected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    healed_at TIMESTAMPTZ,

    CHECK (
        drift_type IN ('missing', 'modified', 'unexpected')
    )
);

CREATE INDEX idx_drift_application
    ON drift_events(application_id, detected_at DESC);

CREATE INDEX idx_unhealed_drift
    ON drift_events(application_id)
    WHERE healed_at IS NULL;

-- ============================================================================
-- DEPLOYMENT AUDIT
-- ============================================================================

CREATE TABLE deployment_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id),

    reconciliation_id BIGINT
        REFERENCES reconciliation_runs(reconciliation_id),

    event_type VARCHAR(100) NOT NULL,

    actor VARCHAR(150) NOT NULL,

    details JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (jsonb_typeof(details) = 'object')
);

CREATE INDEX idx_audit_application_time
    ON deployment_audit(application_id, created_at DESC);

-- ============================================================================
-- VALIDATION FUNCTION
-- ============================================================================

CREATE OR REPLACE FUNCTION validate_manifest(
    p_application_id BIGINT,
    p_manifest_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE plpgsql
AS $$
DECLARE
    v_namespace TEXT;
    v_max_replicas INTEGER;
    v_count INTEGER;
BEGIN
    SELECT
        a.target_namespace,
        p.maximum_replicas
    INTO
        v_namespace,
        v_max_replicas
    FROM applications a
    JOIN deployment_policies p
        ON p.application_id = a.application_id
    WHERE a.application_id = p_application_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Application or deployment policy not found.';
    END IF;

    SELECT COUNT(*)
    INTO v_count
    FROM desired_resources
    WHERE manifest_id = p_manifest_id
      AND application_id = p_application_id;

    IF v_count = 0 THEN
        RAISE EXCEPTION
            'Manifest contains no desired resources.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM desired_resources
        WHERE manifest_id = p_manifest_id
          AND application_id = p_application_id
          AND namespace <> v_namespace
    ) THEN
        RAISE EXCEPTION
            'Manifest contains unauthorized namespace.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM desired_resources
        WHERE manifest_id = p_manifest_id
          AND kind = 'Deployment'
          AND (
              COALESCE(
                  (specification->>'replicas')::INTEGER,
                  1
              ) < 0
              OR
              COALESCE(
                  (specification->>'replicas')::INTEGER,
                  1
              ) > v_max_replicas
          )
    ) THEN
        RAISE EXCEPTION
            'Deployment replica count violates policy.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM desired_resources
        WHERE manifest_id = p_manifest_id
          AND kind = 'Deployment'
          AND (
              specification->>'image' IS NULL
              OR specification->>'image' = ''
              OR specification->>'image' LIKE '%:latest'
          )
    ) THEN
        RAISE EXCEPTION
            'Deployment image is missing or mutable.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM desired_resources
        WHERE manifest_id = p_manifest_id
          AND kind = 'Deployment'
          AND (
              CASE
                  WHEN specification ? 'replicas'
                   AND jsonb_typeof(
                       specification->'replicas'
                   ) <> 'number'
                  THEN TRUE
                  ELSE FALSE
              END
          )
    ) THEN
        RAISE EXCEPTION
            'Replica count must be numeric.';
    END IF;

    UPDATE manifests
    SET validation_passed = TRUE
    WHERE manifest_id = p_manifest_id
      AND application_id = p_application_id;

    RETURN TRUE;
END;
$$;

-- ============================================================================
-- DRIFT DETECTION VIEW
-- ============================================================================

CREATE OR REPLACE VIEW resource_drift AS
SELECT
    d.application_id,
    d.desired_resource_id,
    d.kind,
    d.resource_name,
    d.namespace,
    d.specification_hash AS desired_hash,
    c.cluster_resource_id,
    c.actual_hash,
    CASE
        WHEN c.cluster_resource_id IS NULL
            THEN 'missing'
        WHEN c.actual_hash <> d.specification_hash
            THEN 'modified'
        ELSE 'synchronized'
    END AS drift_status
FROM desired_resources d
LEFT JOIN cluster_resources c
    ON c.application_id = d.application_id
   AND c.kind = d.kind
   AND c.resource_name = d.resource_name
   AND c.namespace = d.namespace;

-- ============================================================================
-- RECONCILIATION PROCEDURE
-- ============================================================================
-- Serializes reconciliation per application using an advisory lock.
-- Uses a transaction savepoint to recover from deployment failures.
-- The actual cluster mutation is represented by cluster_resources.
-- A production controller must coordinate these records with the
-- Kubernetes API and reconcile external API outcomes.

CREATE OR REPLACE PROCEDURE reconcile_application(
    p_application_id BIGINT,
    p_revision_id BIGINT,
    p_trigger reconciliation_trigger DEFAULT 'git_commit'
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_manifest_id BIGINT;
    v_policy deployment_policies%ROWTYPE;
    v_run_id BIGINT;
    v_resource RECORD;
    v_existing cluster_resources%ROWTYPE;
    v_change change_type;
    v_desired_ids TEXT[];
BEGIN
    PERFORM pg_advisory_xact_lock(p_application_id);

    SELECT *
    INTO v_policy
    FROM deployment_policies
    WHERE application_id = p_application_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Deployment policy not found.';
    END IF;

    SELECT manifest_id
    INTO v_manifest_id
    FROM manifests
    WHERE application_id = p_application_id
      AND revision_id = p_revision_id
    ORDER BY created_at DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Manifest not found for requested revision.';
    END IF;

    PERFORM validate_manifest(
        p_application_id,
        v_manifest_id
    );

    INSERT INTO reconciliation_runs (
        application_id,
        revision_id,
        trigger_type,
        status
    )
    VALUES (
        p_application_id,
        p_revision_id,
        p_trigger,
        'reconciling'
    )
    RETURNING reconciliation_id INTO v_run_id;

    SAVEPOINT deployment_changes;

    BEGIN
        SELECT ARRAY_AGG(
            kind::TEXT || '/' ||
            namespace || '/' ||
            resource_name
        )
        INTO v_desired_ids
        FROM desired_resources
        WHERE manifest_id = v_manifest_id;

        FOR v_resource IN
            SELECT *
            FROM desired_resources
            WHERE manifest_id = v_manifest_id
            ORDER BY kind, resource_name
        LOOP
            SELECT *
            INTO v_existing
            FROM cluster_resources
            WHERE application_id = p_application_id
              AND kind = v_resource.kind
              AND resource_name = v_resource.resource_name
              AND namespace = v_resource.namespace
            FOR UPDATE;

            IF NOT FOUND THEN
                v_change := 'created';

                INSERT INTO cluster_resources (
                    application_id,
                    kind,
                    resource_name,
                    namespace,
                    actual_specification,
                    actual_hash
                )
                VALUES (
                    p_application_id,
                    v_resource.kind,
                    v_resource.resource_name,
                    v_resource.namespace,
                    v_resource.specification,
                    v_resource.specification_hash
                );

            ELSIF v_existing.actual_hash <>
                  v_resource.specification_hash THEN

                v_change := 'updated';

                UPDATE cluster_resources
                SET
                    actual_specification =
                        v_resource.specification,
                    actual_hash =
                        v_resource.specification_hash,
                    last_observed_at = NOW()
                WHERE cluster_resource_id =
                    v_existing.cluster_resource_id;

            ELSE
                v_change := 'unchanged';

                UPDATE cluster_resources
                SET last_observed_at = NOW()
                WHERE cluster_resource_id =
                    v_existing.cluster_resource_id;
            END IF;

            INSERT INTO resource_changes (
                reconciliation_id,
                desired_resource_id,
                kind,
                resource_name,
                namespace,
                change,
                previous_hash,
                desired_hash
            )
            VALUES (
                v_run_id,
                v_resource.desired_resource_id,
                v_resource.kind,
                v_resource.resource_name,
                v_resource.namespace,
                v_change,
                CASE
                    WHEN v_change = 'created' THEN NULL
                    ELSE v_existing.actual_hash
                END,
                v_resource.specification_hash
            );

            -- Deployment availability is evaluated separately.
            IF v_resource.kind = 'Deployment' THEN
                INSERT INTO health_checks (
                    reconciliation_id,
                    resource_name,
                    check_name,
                    status,
                    desired_value,
                    observed_value,
                    message
                )
                VALUES (
                    v_run_id,
                    v_resource.resource_name,
                    'replica_availability',
                    CASE
                        WHEN COALESCE(
                            (v_resource.specification->>
                                'availableReplicas')::INTEGER,
                            COALESCE(
                                (v_resource.specification->>
                                    'replicas')::INTEGER,
                                1
                            )
                        ) >= COALESCE(
                            (v_resource.specification->>
                                'replicas')::INTEGER,
                            1
                        )
                        THEN 'passed'
                        ELSE 'failed'
                    END,
                    COALESCE(
                        (v_resource.specification->>
                            'replicas')::INTEGER,
                        1
                    ),
                    COALESCE(
                        (v_resource.specification->>
                            'availableReplicas')::INTEGER,
                        COALESCE(
                            (v_resource.specification->>
                                'replicas')::INTEGER,
                            1
                        )
                    ),
                    'Replica availability evaluation'
                );
            END IF;
        END LOOP;

        -- Prune only resources owned by this application.
        IF v_policy.automatic_pruning THEN

            WITH deleted AS (
                DELETE FROM cluster_resources c
                WHERE c.application_id = p_application_id
                  AND NOT EXISTS (
                      SELECT 1
                      FROM desired_resources d
                      WHERE d.manifest_id = v_manifest_id
                        AND d.kind = c.kind
                        AND d.resource_name = c.resource_name
                        AND d.namespace = c.namespace
                  )
                RETURNING c.kind, c.resource_name, c.namespace,
                          c.actual_hash
            )
            INSERT INTO resource_changes (
                reconciliation_id,
                kind,
                resource_name,
                namespace,
                change,
                previous_hash
            )
            SELECT
                v_run_id,
                kind,
                resource_name,
                namespace,
                'deleted',
                actual_hash
            FROM deleted;
        END IF;

        IF v_policy.require_healthy_resources AND EXISTS (
            SELECT 1
            FROM health_checks
            WHERE reconciliation_id = v_run_id
              AND status = 'failed'
        ) THEN
            RAISE EXCEPTION
                'Health checks failed. Deployment cannot be marked healthy.';
        END IF;

        UPDATE reconciliation_runs
        SET
            status = 'healthy',
            completed_at = NOW()
        WHERE reconciliation_id = v_run_id;

        INSERT INTO deployment_audit (
            application_id,
            reconciliation_id,
            event_type,
            actor,
            details
        )
        VALUES (
            p_application_id,
            v_run_id,
            'deployment_healthy',
            SESSION_USER,
            jsonb_build_object(
                'revision_id', p_revision_id,
                'trigger', p_trigger
            )
        );

    EXCEPTION WHEN OTHERS THEN
        ROLLBACK TO SAVEPOINT deployment_changes;

        UPDATE reconciliation_runs
        SET
            status = 'failed',
            completed_at = NOW(),
            error_message = SQLERRM
        WHERE reconciliation_id = v_run_id;

        INSERT INTO deployment_audit (
            application_id,
            reconciliation_id,
            event_type,
            actor,
            details
        )
        VALUES (
            p_application_id,
            v_run_id,
            'deployment_failed',
            SESSION_USER,
            jsonb_build_object(
                'error', SQLERRM,
                'revision_id', p_revision_id
            )
        );
    END;
END;
$$;

-- ============================================================================
-- SEED DATA
-- ============================================================================

INSERT INTO repositories (
    repository_name,
    repository_url,
    default_branch
)
VALUES (
    'platform-gitops',
    'https://git.example.com/platform/gitops.git',
    'main'
);

INSERT INTO branches (
    repository_id,
    branch_name,
    protected
)
SELECT
    repository_id,
    'main',
    TRUE
FROM repositories
WHERE repository_name = 'platform-gitops';

INSERT INTO applications (
    repository_id,
    application_name,
    branch_id,
    manifest_path,
    target_cluster,
    target_namespace
)
SELECT
    r.repository_id,
    'payment-api',
    b.branch_id,
    'applications/payment-api',
    'production-cluster',
    'production'
FROM repositories r
JOIN branches b
    ON b.repository_id = r.repository_id
WHERE r.repository_name = 'platform-gitops'
  AND b.branch_name = 'main';

INSERT INTO deployment_policies (
    application_id,
    sync_mode,
    automatic_pruning,
    self_healing,
    require_healthy_resources,
    require_pinned_images,
    maximum_replicas,
    retry_limit,
    retry_delay_seconds
)
SELECT
    application_id,
    'automatic',
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    100,
    3,
    5
FROM applications
WHERE application_name = 'payment-api';

INSERT INTO git_revisions (
    branch_id,
    commit_hash,
    parent_commit_hash,
    commit_message,
    author_name,
    manifest_hash,
    committed_at
)
SELECT
    branch_id,
    'a1234567890abcdef1234567890abcdef1234567',
    NULL,
    'Initial payment API deployment',
    'Platform Engineering',
    REPEAT('a', 64),
    NOW() - INTERVAL '2 hours'
FROM branches
WHERE branch_name = 'main';

INSERT INTO git_revisions (
    branch_id,
    commit_hash,
    parent_commit_hash,
    commit_message,
    author_name,
    manifest_hash,
    committed_at
)
SELECT
    branch_id,
    'b1234567890abcdef1234567890abcdef1234567',
    'a1234567890abcdef1234567890abcdef1234567',
    'Scale payment API to five replicas',
    'Platform Engineering',
    REPEAT('b', 64),
    NOW() - INTERVAL '1 hour'
FROM branches
WHERE branch_name = 'main';

UPDATE branches
SET head_commit_id =
    'b1234567890abcdef1234567890abcdef1234567'
WHERE branch_name = 'main';

-- First manifest: three-replica deployment.

INSERT INTO manifests (
    application_id,
    revision_id,
    manifest_path,
    manifest_content
)
SELECT
    a.application_id,
    r.revision_id,
    'applications/payment-api',
    jsonb_build_object(
        'application', 'payment-api',
        'namespace', 'production',
        'replicas', 3,
        'image', 'registry.example.com/payment:v1.0.0'
    )
FROM applications a
JOIN branches b ON b.branch_id = a.branch_id
JOIN git_revisions r ON r.branch_id = b.branch_id
WHERE a.application_name = 'payment-api'
  AND r.commit_hash =
      'a1234567890abcdef1234567890abcdef1234567';

-- Second manifest: five-replica deployment.

INSERT INTO manifests (
    application_id,
    revision_id,
    manifest_path,
    manifest_content
)
SELECT
    a.application_id,
    r.revision_id,
    'applications/payment-api',
    jsonb_build_object(
        'application', 'payment-api',
        'namespace', 'production',
        'replicas', 5,
        'image', 'registry.example.com/payment:v1.1.0'
    )
FROM applications a
JOIN branches b ON b.branch_id = a.branch_id
JOIN git_revisions r ON r.branch_id = b.branch_id
WHERE a.application_name = 'payment-api'
  AND r.commit_hash =
      'b1234567890abcdef1234567890abcdef1234567';

-- Desired resources for the first revision.

INSERT INTO desired_resources (
    manifest_id,
    application_id,
    kind,
    resource_name,
    namespace,
    specification,
    specification_hash
)
SELECT
    m.manifest_id,
    a.application_id,
    'Deployment',
    'payment-api',
    'production',
    jsonb_build_object(
        'replicas', 3,
        'availableReplicas', 3,
        'image', 'registry.example.com/payment:v1.0.0',
        'port', 8080
    ),
    REPEAT('c', 64)
FROM manifests m
JOIN applications a
    ON a.application_id = m.application_id
JOIN git_revisions r
    ON r.revision_id = m.revision_id
WHERE r.commit_hash =
    'a1234567890abcdef1234567890abcdef1234567';

INSERT INTO desired_resources (
    manifest_id,
    application_id,
    kind,
    resource_name,
    namespace,
    specification,
    specification_hash
)
SELECT
    m.manifest_id,
    a.application_id,
    'Service',
    'payment-service',
    'production',
    jsonb_build_object(
        'port', 80,
        'targetPort', 8080
    ),
    REPEAT('d', 64)
FROM manifests m
JOIN applications a
    ON a.application_id = m.application_id
JOIN git_revisions r
    ON r.revision_id = m.revision_id
WHERE r.commit_hash =
    'a1234567890abcdef1234567890abcdef1234567';

-- Desired resources for the second revision.

INSERT INTO desired_resources (
    manifest_id,
    application_id,
    kind,
    resource_name,
    namespace,
    specification,
    specification_hash
)
SELECT
    m.manifest_id,
    a.application_id,
    'Deployment',
    'payment-api',
    'production',
    jsonb_build_object(
        'replicas', 5,
        'availableReplicas', 5,
        'image', 'registry.example.com/payment:v1.1.0',
        'port', 8080
    ),
    REPEAT('e', 64)
FROM manifests m
JOIN applications a
    ON a.application_id = m.application_id
JOIN git_revisions r
    ON r.revision_id = m.revision_id
WHERE r.commit_hash =
    'b1234567890abcdef1234567890abcdef1234567';

INSERT INTO desired_resources (
    manifest_id,
    application_id,
    kind,
    resource_name,
    namespace,
    specification,
    specification_hash
)
SELECT
    m.manifest_id,
    a.application_id,
    'Service',
    'payment-service',
    'production',
    jsonb_build_object(
        'port', 80,
        'targetPort', 8080
    ),
    REPEAT('d', 64)
FROM manifests m
JOIN applications a
    ON a.application_id = m.application_id
JOIN git_revisions r
    ON r.revision_id = m.revision_id
WHERE r.commit_hash =
    'b1234567890abcdef1234567890abcdef1234567';

-- Simulated cluster state initially differs from the latest Git state.

INSERT INTO cluster_resources (
    application_id,
    kind,
    resource_name,
    namespace,
    actual_specification,
    actual_hash
)
SELECT
    application_id,
    'Deployment',
    'payment-api',
    'production',
    jsonb_build_object(
        'replicas', 3,
        'availableReplicas', 3,
        'image', 'registry.example.com/payment:v1.0.0',
        'port', 8080
    ),
    REPEAT('c', 64)
FROM applications
WHERE application_name = 'payment-api';

INSERT INTO cluster_resources (
    application_id,
    kind,
    resource_name,
    namespace,
    actual_specification,
    actual_hash
)
SELECT
    application_id,
    'Service',
    'payment-service',
    'production',
    jsonb_build_object(
        'port', 80,
        'targetPort', 8080
    ),
    REPEAT('d', 64)
FROM applications
WHERE application_name = 'payment-api';

COMMIT;

-- ============================================================================
-- OPERATIONAL QUERIES
-- ============================================================================

-- 1. Retrieve repositories and their applications.

SELECT
    r.repository_name,
    r.repository_url,
    b.branch_name,
    a.application_name,
    a.target_cluster,
    a.target_namespace
FROM repositories r
JOIN branches b
    ON b.repository_id = r.repository_id
JOIN applications a
    ON a.branch_id = b.branch_id
ORDER BY r.repository_name, a.application_name;

-- 2. Retrieve Git revision history.

SELECT
    r.repository_name,
    b.branch_name,
    g.commit_hash,
    g.commit_message,
    g.author_name,
    g.committed_at
FROM git_revisions g
JOIN branches b ON b.branch_id = g.branch_id
JOIN repositories r ON r.repository_id = b.repository_id
ORDER BY g.committed_at DESC;

-- 3. Validate both application manifests.

SELECT
    m.manifest_id,
    r.commit_hash,
    validate_manifest(
        m.application_id,
        m.manifest_id
    ) AS valid
FROM manifests m
JOIN git_revisions r
    ON r.revision_id = m.revision_id
ORDER BY m.manifest_id;

-- 4. Compare desired state against actual cluster state.

SELECT
    application_id,
    kind,
    resource_name,
    namespace,
    desired_hash,
    actual_hash,
    drift_status
FROM resource_drift
ORDER BY application_id, resource_name;

-- 5. Determine deployment eligibility.

SELECT
    a.application_name,
    b.branch_name,
    g.commit_hash,
    m.validation_passed,
    p.sync_mode,
    CASE
        WHEN a.enabled = FALSE THEN 'INELIGIBLE'
        WHEN m.validation_passed = FALSE THEN 'INELIGIBLE'
        WHEN p.sync_mode = 'manual'
            THEN 'MANUAL_APPROVAL_REQUIRED'
        ELSE 'ELIGIBLE_FOR_AUTOMATIC_SYNC'
    END AS eligibility
FROM applications a
JOIN branches b ON b.branch_id = a.branch_id
JOIN git_revisions g ON g.branch_id = b.branch_id
JOIN manifests m
    ON m.application_id = a.application_id
   AND m.revision_id = g.revision_id
JOIN deployment_policies p
    ON p.application_id = a.application_id
WHERE g.commit_hash =
    'b1234567890abcdef1234567890abcdef1234567';

-- 6. Execute reconciliation for the latest Git revision.
-- The procedure records success or failure.
-- It does not directly call a Kubernetes API.

CALL reconcile_application(
    (
        SELECT application_id
        FROM applications
        WHERE application_name = 'payment-api'
    ),
    (
        SELECT revision_id
        FROM git_revisions
        WHERE commit_hash =
            'b1234567890abcdef1234567890abcdef1234567'
    ),
    'git_commit'
);

-- 7. Inspect deployment history.

SELECT
    rr.reconciliation_id,
    a.application_name,
    g.commit_hash,
    rr.trigger_type,
    rr.status,
    rr.started_at,
    rr.completed_at,
    rr.error_message
FROM reconciliation_runs rr
JOIN applications a
    ON a.application_id = rr.application_id
JOIN git_revisions g
    ON g.revision_id = rr.revision_id
ORDER BY rr.started_at DESC;

-- 8. Resource-level deployment report.

SELECT
    rr.reconciliation_id,
    rc.resource_name,
    rc.kind,
    rc.change,
    rc.previous_hash,
    rc.desired_hash,
    rc.changed_at
FROM resource_changes rc
JOIN reconciliation_runs rr
    ON rr.reconciliation_id = rc.reconciliation_id
ORDER BY rr.reconciliation_id DESC, rc.change_id;

-- 9. Health-check aggregation.

SELECT
    reconciliation_id,
    COUNT(*) AS total_checks,
    COUNT(*) FILTER (
        WHERE status = 'passed'
    ) AS passed_checks,
    COUNT(*) FILTER (
        WHERE status = 'failed'
    ) AS failed_checks,
    CASE
        WHEN COUNT(*) FILTER (
            WHERE status = 'failed'
        ) = 0
        THEN 'HEALTHY'
        ELSE 'DEGRADED'
    END AS health_status
FROM health_checks
GROUP BY reconciliation_id
ORDER BY reconciliation_id DESC;

-- 10. Find applications requiring attention.

SELECT
    a.application_name,
    COUNT(d.drift_id) AS unresolved_drift_events
FROM applications a
LEFT JOIN drift_events d
    ON d.application_id = a.application_id
   AND d.healed_at IS NULL
GROUP BY a.application_id, a.application_name
HAVING COUNT(d.drift_id) > 0
ORDER BY unresolved_drift_events DESC;

-- 11. Deployment success and failure statistics.

SELECT
    application_id,
    COUNT(*) AS total_deployments,
    COUNT(*) FILTER (
        WHERE status = 'healthy'
    ) AS successful_deployments,
    COUNT(*) FILTER (
        WHERE status = 'failed'
    ) AS failed_deployments,
    ROUND(
        100.0 *
        COUNT(*) FILTER (WHERE status = 'healthy') /
        NULLIF(COUNT(*), 0),
        2
    ) AS success_percentage
FROM reconciliation_runs
GROUP BY application_id;

-- 12. Inspect current cluster resources.

SELECT
    a.application_name,
    c.kind,
    c.resource_name,
    c.namespace,
    c.actual_specification,
    c.actual_hash,
    c.last_observed_at
FROM cluster_resources c
JOIN applications a
    ON a.application_id = c.application_id
ORDER BY a.application_name, c.resource_name;

-- 13. Audit trail.

SELECT
    a.application_name,
    da.event_type,
    da.actor,
    da.details,
    da.created_at
FROM deployment_audit da
JOIN applications a
    ON a.application_id = da.application_id
ORDER BY da.created_at DESC;

-- 14. Retrieve the previous known healthy revision for rollback analysis.

SELECT DISTINCT ON (rr.application_id)
    a.application_name,
    g.commit_hash,
    g.commit_message,
    rr.completed_at
FROM reconciliation_runs rr
JOIN git_revisions g
    ON g.revision_id = rr.revision_id
JOIN applications a
    ON a.application_id = rr.application_id
WHERE rr.status = 'healthy'
ORDER BY
    rr.application_id,
    rr.completed_at DESC;

-- ============================================================================
-- END OF GITOPS DATABASE IMPLEMENTATION
-- ============================================================================
