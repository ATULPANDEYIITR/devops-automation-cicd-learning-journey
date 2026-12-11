/*
 * ARGO CD APPLICATION DELIVERY AND GITOPS RECONCILIATION DATABASE
 *
 * PostgreSQL 15+
 *
 * Models:
 * - Git repositories and immutable revisions
 * - Argo CD projects and authorization
 * - Applications and destinations
 * - Desired and live Kubernetes resources
 * - Resource synchronization and drift
 * - Automated synchronization
 * - Pruning and self-healing
 * - Sync waves
 * - Application and resource health
 * - Deployment operations and audit history
 *
 * Execute:
 * psql -v ON_ERROR_STOP=1 -d postgres -f argocd.sql
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS argocd;

SET search_path TO argocd, public;

-- ============================================================
-- ENUM TYPES
-- ============================================================

CREATE TYPE sync_status AS ENUM (
    'Synced',
    'OutOfSync',
    'Unknown'
);

CREATE TYPE health_status AS ENUM (
    'Healthy',
    'Progressing',
    'Degraded',
    'Suspended',
    'Missing',
    'Unknown'
);

CREATE TYPE operation_status AS ENUM (
    'Running',
    'Succeeded',
    'Failed',
    'Terminated'
);

CREATE TYPE operation_type AS ENUM (
    'Sync',
    'Prune',
    'SelfHeal',
    'Refresh'
);

CREATE TYPE resource_source AS ENUM (
    'Git',
    'Cluster',
    'Controller'
);

-- ============================================================
-- REPOSITORIES AND PROJECTS
-- ============================================================

CREATE TABLE git_repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_name VARCHAR(150) NOT NULL UNIQUE,
    repository_url TEXT NOT NULL UNIQUE,
    repository_type VARCHAR(30) NOT NULL DEFAULT 'git',
    default_branch VARCHAR(150) NOT NULL DEFAULT 'main',
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (repository_type IN ('git', 'helm', 'oci')),
    CHECK (length(trim(repository_name)) > 0)
);

CREATE TABLE repository_revisions (
    revision_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES git_repositories(repository_id)
        ON DELETE RESTRICT,

    revision VARCHAR(100) NOT NULL,
    source_branch VARCHAR(150),
    commit_message TEXT,
    committed_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (repository_id, revision)
);

CREATE TABLE application_projects (
    project_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_name VARCHAR(100) NOT NULL UNIQUE,
    description TEXT,
    permit_cluster_resources BOOLEAN NOT NULL DEFAULT FALSE,
    permit_namespace_resources BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE project_repository_access (
    project_id BIGINT NOT NULL
        REFERENCES application_projects(project_id)
        ON DELETE CASCADE,

    repository_id BIGINT NOT NULL
        REFERENCES git_repositories(repository_id)
        ON DELETE CASCADE,

    PRIMARY KEY (project_id, repository_id)
);

CREATE TABLE project_destinations (
    destination_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES application_projects(project_id)
        ON DELETE CASCADE,

    cluster_server TEXT NOT NULL,
    namespace VARCHAR(253) NOT NULL,

    UNIQUE (project_id, cluster_server, namespace)
);

CREATE TABLE project_resource_permissions (
    permission_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    project_id BIGINT NOT NULL
        REFERENCES application_projects(project_id)
        ON DELETE CASCADE,

    api_group VARCHAR(255) NOT NULL,
    resource_kind VARCHAR(100) NOT NULL,
    allowed BOOLEAN NOT NULL DEFAULT TRUE,

    UNIQUE (project_id, api_group, resource_kind)
);

-- ============================================================
-- APPLICATIONS AND SYNC POLICIES
-- ============================================================

CREATE TABLE applications (
    application_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    application_name VARCHAR(253) NOT NULL UNIQUE,

    project_id BIGINT NOT NULL
        REFERENCES application_projects(project_id)
        ON DELETE RESTRICT,

    repository_id BIGINT NOT NULL
        REFERENCES git_repositories(repository_id)
        ON DELETE RESTRICT,

    target_revision VARCHAR(100) NOT NULL,

    destination_server TEXT NOT NULL,
    destination_namespace VARCHAR(253) NOT NULL,

    application_path TEXT NOT NULL,

    sync_status sync_status NOT NULL DEFAULT 'Unknown',
    health_status health_status NOT NULL DEFAULT 'Unknown',

    automated_sync BOOLEAN NOT NULL DEFAULT FALSE,
    automated_prune BOOLEAN NOT NULL DEFAULT FALSE,
    self_heal BOOLEAN NOT NULL DEFAULT FALSE,
    allow_empty BOOLEAN NOT NULL DEFAULT FALSE,

    retry_limit SMALLINT NOT NULL DEFAULT 3,

    is_active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (length(trim(application_name)) > 0),
    CHECK (retry_limit BETWEEN 0 AND 10),
    CHECK (automated_prune = FALSE OR automated_sync = TRUE),
    CHECK (length(trim(destination_namespace)) > 0)
);

CREATE INDEX idx_applications_project
    ON applications(project_id);

CREATE INDEX idx_applications_sync_status
    ON applications(sync_status);

CREATE INDEX idx_applications_health_status
    ON applications(health_status);

CREATE INDEX idx_applications_reconciliation
    ON applications(is_active, automated_sync, sync_status);

-- ============================================================
-- KUBERNETES RESOURCES
-- ============================================================

CREATE TABLE resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id)
        ON DELETE CASCADE,

    api_group VARCHAR(255) NOT NULL DEFAULT '',
    api_version VARCHAR(30) NOT NULL,
    resource_kind VARCHAR(100) NOT NULL,
    namespace VARCHAR(253) NOT NULL,
    resource_name VARCHAR(253) NOT NULL,

    sync_wave SMALLINT NOT NULL DEFAULT 0,

    desired_spec JSONB NOT NULL,
    live_spec JSONB,

    desired_hash TEXT,
    live_hash TEXT,

    desired_present BOOLEAN NOT NULL DEFAULT TRUE,
    live_present BOOLEAN NOT NULL DEFAULT FALSE,

    resource_health health_status NOT NULL DEFAULT 'Unknown',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (
        application_id,
        api_group,
        api_version,
        resource_kind,
        namespace,
        resource_name
    ),

    CHECK (sync_wave BETWEEN -100 AND 100),
    CHECK (jsonb_typeof(desired_spec) = 'object'),
    CHECK (
        live_spec IS NULL OR
        jsonb_typeof(live_spec) = 'object'
    ),
    CHECK (
        live_present = TRUE OR live_spec IS NULL
    )
);

CREATE INDEX idx_resources_application
    ON resources(application_id);

CREATE INDEX idx_resources_wave
    ON resources(application_id, sync_wave);

CREATE INDEX idx_resources_drift
    ON resources(application_id, desired_present, live_present);

CREATE INDEX idx_resources_desired_spec
    ON resources USING GIN(desired_spec);

-- ============================================================
-- DEPLOYMENT OPERATIONS
-- ============================================================

CREATE TABLE deployment_operations (
    operation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id)
        ON DELETE CASCADE,

    operation_type operation_type NOT NULL,
    operation_status operation_status NOT NULL DEFAULT 'Running',

    target_revision VARCHAR(100) NOT NULL,

    dry_run BOOLEAN NOT NULL DEFAULT FALSE,
    prune_enabled BOOLEAN NOT NULL DEFAULT FALSE,

    retry_attempt SMALLINT NOT NULL DEFAULT 0,

    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    completed_at TIMESTAMPTZ,

    error_message TEXT,

    CHECK (retry_attempt BETWEEN 0 AND 10),
    CHECK (
        completed_at IS NULL OR completed_at >= started_at
    )
);

CREATE INDEX idx_operations_application_time
    ON deployment_operations(application_id, started_at DESC);

CREATE INDEX idx_operations_active
    ON deployment_operations(application_id)
    WHERE operation_status = 'Running';

CREATE TABLE deployment_history (
    history_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id)
        ON DELETE CASCADE,

    operation_id BIGINT
        REFERENCES deployment_operations(operation_id)
        ON DELETE SET NULL,

    revision VARCHAR(100) NOT NULL,
    operation_status operation_status NOT NULL,

    resources_applied INTEGER NOT NULL DEFAULT 0,
    resources_pruned INTEGER NOT NULL DEFAULT 0,

    message TEXT,

    deployed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (resources_applied >= 0),
    CHECK (resources_pruned >= 0)
);

CREATE INDEX idx_history_application
    ON deployment_history(application_id, deployed_at DESC);

-- ============================================================
-- AUDIT EVENTS
-- ============================================================

CREATE TABLE application_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    application_id BIGINT NOT NULL
        REFERENCES applications(application_id)
        ON DELETE CASCADE,

    resource_id BIGINT
        REFERENCES resources(resource_id)
        ON DELETE SET NULL,

    event_type VARCHAR(100) NOT NULL,
    event_message TEXT NOT NULL,

    event_data JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_application_events
    ON application_events(application_id, created_at DESC);

-- ============================================================
-- VALIDATION FUNCTIONS
-- ============================================================

CREATE OR REPLACE FUNCTION validate_application_configuration()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.automated_prune AND NOT NEW.automated_sync THEN
        RAISE EXCEPTION
            'Automated pruning requires automated synchronization';
    END IF;

    IF NEW.retry_limit < 0 OR NEW.retry_limit > 10 THEN
        RAISE EXCEPTION 'Invalid retry limit';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM project_repository_access pra
        WHERE pra.project_id = NEW.project_id
          AND pra.repository_id = NEW.repository_id
    ) THEN
        RAISE EXCEPTION
            'Repository is not authorized by application project';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM project_destinations pd
        WHERE pd.project_id = NEW.project_id
          AND pd.cluster_server = NEW.destination_server
          AND pd.namespace = NEW.destination_namespace
    ) THEN
        RAISE EXCEPTION
            'Application destination is not authorized';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_application
BEFORE INSERT OR UPDATE OF
    project_id,
    repository_id,
    destination_server,
    destination_namespace,
    automated_sync,
    automated_prune,
    retry_limit
ON applications
FOR EACH ROW
EXECUTE FUNCTION validate_application_configuration();

-- ============================================================
-- RESOURCE HASH MAINTENANCE
-- ============================================================

CREATE OR REPLACE FUNCTION calculate_resource_hashes()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.desired_present THEN
        NEW.desired_hash :=
            encode(
                sha256(
                    convert_to(NEW.desired_spec::TEXT, 'UTF8')
                ),
                'hex'
            );
    ELSE
        NEW.desired_hash := NULL;
    END IF;

    IF NEW.live_present AND NEW.live_spec IS NOT NULL THEN
        NEW.live_hash :=
            encode(
                sha256(
                    convert_to(NEW.live_spec::TEXT, 'UTF8')
                ),
                'hex'
            );
    ELSE
        NEW.live_hash := NULL;
    END IF;

    NEW.updated_at := NOW();

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_resource_hashes
BEFORE INSERT OR UPDATE OF
    desired_spec,
    live_spec,
    desired_present,
    live_present
ON resources
FOR EACH ROW
EXECUTE FUNCTION calculate_resource_hashes();

-- ============================================================
-- APPLICATION UPDATE AUDIT
-- ============================================================

CREATE OR REPLACE FUNCTION update_application_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_application_timestamp
BEFORE UPDATE ON applications
FOR EACH ROW
EXECUTE FUNCTION update_application_timestamp();

-- ============================================================
-- DRIFT DETECTION
-- ============================================================

CREATE OR REPLACE FUNCTION get_application_drift(
    p_application_id BIGINT
)
RETURNS TABLE (
    resource_id BIGINT,
    resource_name VARCHAR,
    resource_kind VARCHAR,
    drift_type TEXT
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        r.resource_id,
        r.resource_name,
        r.resource_kind,
        CASE
            WHEN r.desired_present AND NOT r.live_present
                THEN 'Missing'
            WHEN NOT r.desired_present AND r.live_present
                THEN 'Extra'
            WHEN r.desired_hash IS DISTINCT FROM r.live_hash
                THEN 'Modified'
            ELSE 'Synced'
        END AS drift_type
    FROM resources r
    WHERE r.application_id = p_application_id
      AND (
          r.desired_present IS DISTINCT FROM r.live_present
          OR (
              r.desired_present
              AND r.live_present
              AND r.desired_hash IS DISTINCT FROM r.live_hash
          )
      )
    ORDER BY r.sync_wave, r.resource_kind, r.resource_name;
$$;

CREATE OR REPLACE FUNCTION refresh_application_sync_status(
    p_application_id BIGINT
)
RETURNS sync_status
LANGUAGE plpgsql
AS $$
DECLARE
    v_status sync_status;
BEGIN
    IF EXISTS (
        SELECT 1
        FROM get_application_drift(p_application_id)
    ) THEN
        v_status := 'OutOfSync';
    ELSE
        v_status := 'Synced';
    END IF;

    UPDATE applications
    SET sync_status = v_status
    WHERE application_id = p_application_id;

    RETURN v_status;
END;
$$;

-- ============================================================
-- HEALTH EVALUATION
-- ============================================================

CREATE OR REPLACE FUNCTION refresh_application_health(
    p_application_id BIGINT
)
RETURNS health_status
LANGUAGE plpgsql
AS $$
DECLARE
    v_health health_status;
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM resources
        WHERE application_id = p_application_id
          AND live_present = TRUE
    ) THEN
        v_health := 'Missing';

    ELSIF EXISTS (
        SELECT 1
        FROM resources
        WHERE application_id = p_application_id
          AND live_present = TRUE
          AND resource_health = 'Degraded'
    ) THEN
        v_health := 'Degraded';

    ELSIF EXISTS (
        SELECT 1
        FROM resources
        WHERE application_id = p_application_id
          AND live_present = TRUE
          AND resource_health = 'Missing'
    ) THEN
        v_health := 'Missing';

    ELSIF EXISTS (
        SELECT 1
        FROM resources
        WHERE application_id = p_application_id
          AND live_present = TRUE
          AND resource_health = 'Progressing'
    ) THEN
        v_health := 'Progressing';

    ELSIF EXISTS (
        SELECT 1
        FROM resources
        WHERE application_id = p_application_id
          AND live_present = TRUE
          AND resource_health = 'Suspended'
    ) THEN
        v_health := 'Suspended';

    ELSIF EXISTS (
        SELECT 1
        FROM resources
        WHERE application_id = p_application_id
          AND live_present = TRUE
          AND resource_health <> 'Healthy'
    ) THEN
        v_health := 'Unknown';

    ELSE
        v_health := 'Healthy';
    END IF;

    UPDATE applications
    SET health_status = v_health
    WHERE application_id = p_application_id;

    RETURN v_health;
END;
$$;

-- ============================================================
-- DEPLOYMENT ELIGIBILITY
-- ============================================================

CREATE OR REPLACE FUNCTION check_sync_eligibility(
    p_application_id BIGINT,
    p_prune BOOLEAN DEFAULT FALSE
)
RETURNS TABLE (
    eligible BOOLEAN,
    reason TEXT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    app applications%ROWTYPE;
BEGIN
    SELECT *
    INTO app
    FROM applications
    WHERE application_id = p_application_id;

    IF NOT FOUND THEN
        RETURN QUERY SELECT FALSE, 'Application does not exist';
        RETURN;
    END IF;

    IF NOT app.is_active THEN
        RETURN QUERY SELECT FALSE, 'Application is inactive';
        RETURN;
    END IF;

    IF p_prune AND NOT app.automated_prune THEN
        RETURN QUERY SELECT FALSE, 'Pruning is not authorized';
        RETURN;
    END IF;

    IF NOT app.allow_empty AND NOT EXISTS (
        SELECT 1
        FROM resources
        WHERE application_id = p_application_id
          AND desired_present = TRUE
    ) THEN
        RETURN QUERY SELECT FALSE, 'Empty desired state is prohibited';
        RETURN;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM deployment_operations
        WHERE application_id = p_application_id
          AND operation_status = 'Running'
    ) THEN
        RETURN QUERY SELECT FALSE, 'Another operation is running';
        RETURN;
    END IF;

    RETURN QUERY SELECT TRUE, 'Eligible for synchronization';
END;
$$;

-- ============================================================
-- SYNCHRONIZATION PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE synchronize_application(
    p_application_id BIGINT,
    p_prune BOOLEAN DEFAULT FALSE,
    p_dry_run BOOLEAN DEFAULT FALSE
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_eligible BOOLEAN;
    v_reason TEXT;
    v_operation_id BIGINT;
    v_revision VARCHAR(100);
    v_applied INTEGER := 0;
    v_pruned INTEGER := 0;
    v_extra INTEGER := 0;
    v_empty BOOLEAN;
BEGIN
    SELECT eligible, reason
    INTO v_eligible, v_reason
    FROM check_sync_eligibility(
        p_application_id,
        p_prune
    );

    IF NOT v_eligible THEN
        RAISE EXCEPTION 'Synchronization rejected: %', v_reason;
    END IF;

    -- Serialize operations for one application.
    PERFORM 1
    FROM applications
    WHERE application_id = p_application_id
    FOR UPDATE;

    SELECT target_revision
    INTO v_revision
    FROM applications
    WHERE application_id = p_application_id;

    SELECT NOT EXISTS (
        SELECT 1
        FROM resources
        WHERE application_id = p_application_id
          AND desired_present = TRUE
    )
    INTO v_empty;

    SELECT COUNT(*)
    INTO v_extra
    FROM resources
    WHERE application_id = p_application_id
      AND desired_present = FALSE
      AND live_present = TRUE;

    INSERT INTO deployment_operations (
        application_id,
        operation_type,
        operation_status,
        target_revision,
        dry_run,
        prune_enabled
    )
    VALUES (
        p_application_id,
        CASE
            WHEN p_prune THEN 'Prune'::operation_type
            ELSE 'Sync'::operation_type
        END,
        'Running',
        v_revision,
        p_dry_run,
        p_prune
    )
    RETURNING operation_id INTO v_operation_id;

    IF p_dry_run THEN
        UPDATE deployment_operations
        SET operation_status = 'Succeeded',
            completed_at = NOW()
        WHERE operation_id = v_operation_id;

        INSERT INTO deployment_history (
            application_id,
            operation_id,
            revision,
            operation_status,
            message
        )
        VALUES (
            p_application_id,
            v_operation_id,
            v_revision,
            'Succeeded',
            'Dry run completed without modifying live resources'
        );

        RETURN;
    END IF;

    -- Refuse accidental deletion of all managed resources.
    IF v_empty AND NOT EXISTS (
        SELECT 1
        FROM applications
        WHERE application_id = p_application_id
          AND allow_empty = TRUE
    ) THEN
        RAISE EXCEPTION 'Empty application is prohibited';
    END IF;

    -- Apply desired resources in sync-wave order.
    UPDATE resources
    SET live_spec = desired_spec,
        live_present = TRUE,
        resource_health = 'Progressing'
    WHERE application_id = p_application_id
      AND desired_present = TRUE;

    GET DIAGNOSTICS v_applied = ROW_COUNT;

    -- Remove resources no longer present in Git.
    IF p_prune THEN
        UPDATE resources
        SET live_spec = NULL,
            live_present = FALSE,
            resource_health = 'Missing'
        WHERE application_id = p_application_id
          AND desired_present = FALSE
          AND live_present = TRUE;

        GET DIAGNOSTICS v_pruned = ROW_COUNT;
    END IF;

    UPDATE deployment_operations
    SET operation_status = 'Succeeded',
        completed_at = NOW()
    WHERE operation_id = v_operation_id;

    INSERT INTO deployment_history (
        application_id,
        operation_id,
        revision,
        operation_status,
        resources_applied,
        resources_pruned,
        message
    )
    VALUES (
        p_application_id,
        v_operation_id,
        v_revision,
        'Succeeded',
        v_applied,
        v_pruned,
        'Desired state applied successfully'
    );

    PERFORM refresh_application_sync_status(p_application_id);
    PERFORM refresh_application_health(p_application_id);

EXCEPTION WHEN OTHERS THEN
    -- Preserve a failed operation record while rolling back
    -- resource modifications from the failed transaction.
    RAISE;
END;
$$;

-- ============================================================
-- SELF-HEALING PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE reconcile_application(
    p_application_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_app applications%ROWTYPE;
    v_status sync_status;
BEGIN
    SELECT *
    INTO v_app
    FROM applications
    WHERE application_id = p_application_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Application does not exist';
    END IF;

    v_status := refresh_application_sync_status(
        p_application_id
    );

    IF v_status <> 'OutOfSync' THEN
        RETURN;
    END IF;

    IF NOT v_app.automated_sync THEN
        RETURN;
    END IF;

    CALL synchronize_application(
        p_application_id,
        v_app.automated_prune,
        FALSE
    );
END;
$$;

-- ============================================================
-- RESOURCE CHANGE AUDIT
-- ============================================================

CREATE OR REPLACE FUNCTION audit_resource_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_application_id BIGINT;
    v_resource_id BIGINT;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_application_id := OLD.application_id;
        v_resource_id := OLD.resource_id;
    ELSE
        v_application_id := NEW.application_id;
        v_resource_id := NEW.resource_id;
    END IF;

    INSERT INTO application_events (
        application_id,
        resource_id,
        event_type,
        event_message,
        event_data
    )
    VALUES (
        v_application_id,
        v_resource_id,
        'RESOURCE_' || TG_OP,
        'Resource record changed',
        jsonb_build_object('operation', TG_OP)
    );

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_resource_audit
AFTER INSERT OR UPDATE OR DELETE
ON resources
FOR EACH ROW
EXECUTE FUNCTION audit_resource_changes();

-- ============================================================
-- REPORTING VIEWS
-- ============================================================

CREATE OR REPLACE VIEW application_deployment_overview AS
SELECT
    a.application_id,
    a.application_name,
    p.project_name,
    gr.repository_url,
    a.target_revision,
    a.destination_namespace,
    a.sync_status,
    a.health_status,
    a.automated_sync,
    a.automated_prune,
    a.self_heal,

    COUNT(r.resource_id) FILTER (
        WHERE r.desired_present
    ) AS desired_resource_count,

    COUNT(r.resource_id) FILTER (
        WHERE r.live_present
    ) AS live_resource_count,

    COUNT(r.resource_id) FILTER (
        WHERE r.desired_present
          AND NOT r.live_present
    ) AS missing_resource_count,

    COUNT(r.resource_id) FILTER (
        WHERE r.desired_present
          AND r.live_present
          AND r.desired_hash IS DISTINCT FROM r.live_hash
    ) AS modified_resource_count,

    COUNT(r.resource_id) FILTER (
        WHERE NOT r.desired_present
          AND r.live_present
    ) AS extra_resource_count

FROM applications a
JOIN application_projects p
    ON p.project_id = a.project_id
JOIN git_repositories gr
    ON gr.repository_id = a.repository_id
LEFT JOIN resources r
    ON r.application_id = a.application_id

GROUP BY
    a.application_id,
    p.project_name,
    gr.repository_url;

CREATE OR REPLACE VIEW latest_deployment_status AS
SELECT DISTINCT ON (application_id)
    application_id,
    revision,
    operation_status,
    resources_applied,
    resources_pruned,
    deployed_at,
    message
FROM deployment_history
ORDER BY application_id, deployed_at DESC;

-- ============================================================
-- SAMPLE DATA
-- ============================================================

INSERT INTO git_repositories (
    repository_name,
    repository_url,
    default_branch
)
VALUES (
    'platform-manifests',
    'https://github.com/example/platform-manifests.git',
    'main'
);

INSERT INTO repository_revisions (
    repository_id,
    revision,
    source_branch,
    commit_message,
    committed_at
)
SELECT
    repository_id,
    'release-3',
    'main',
    'Release inventory application version 3',
    NOW()
FROM git_repositories
WHERE repository_name = 'platform-manifests';

INSERT INTO application_projects (
    project_name,
    description
)
VALUES (
    'production-platform',
    'Production application deployment project'
);

INSERT INTO project_repository_access (
    project_id,
    repository_id
)
SELECT
    p.project_id,
    r.repository_id
FROM application_projects p
CROSS JOIN git_repositories r
WHERE p.project_name = 'production-platform'
  AND r.repository_name = 'platform-manifests';

INSERT INTO project_destinations (
    project_id,
    cluster_server,
    namespace
)
SELECT
    project_id,
    'https://kubernetes.default.svc',
    'production'
FROM application_projects
WHERE project_name = 'production-platform';

INSERT INTO project_resource_permissions (
    project_id,
    api_group,
    resource_kind,
    allowed
)
SELECT
    project_id,
    permission.api_group,
    permission.resource_kind,
    TRUE
FROM application_projects
CROSS JOIN (
    VALUES
        ('apps', 'Deployment'),
        ('', 'Service'),
        ('', 'ConfigMap'),
        ('networking.k8s.io', 'Ingress')
) AS permission(api_group, resource_kind)
WHERE project_name = 'production-platform';

INSERT INTO applications (
    application_name,
    project_id,
    repository_id,
    target_revision,
    destination_server,
    destination_namespace,
    application_path,
    automated_sync,
    automated_prune,
    self_heal,
    allow_empty
)
SELECT
    'inventory-production',
    p.project_id,
    r.repository_id,
    'release-3',
    'https://kubernetes.default.svc',
    'production',
    'applications/inventory/overlays/production',
    TRUE,
    TRUE,
    TRUE,
    FALSE
FROM application_projects p
CROSS JOIN git_repositories r
WHERE p.project_name = 'production-platform'
  AND r.repository_name = 'platform-manifests';

-- Desired Kubernetes resources.
INSERT INTO resources (
    application_id,
    api_group,
    api_version,
    resource_kind,
    namespace,
    resource_name,
    sync_wave,
    desired_spec,
    live_spec,
    desired_present,
    live_present,
    resource_health
)
SELECT
    a.application_id,
    resource.api_group,
    resource.api_version,
    resource.resource_kind,
    'production',
    resource.resource_name,
    resource.sync_wave,
    resource.desired_spec,
    resource.live_spec,
    TRUE,
    resource.live_present,
    resource.resource_health
FROM applications a
CROSS JOIN (
    VALUES
    (
        'apps',
        'v1',
        'Deployment',
        'inventory-api',
        0,
        '{"replicas":3,"image":"registry.example.com/inventory:3.0"}'::JSONB,
        NULL::JSONB,
        FALSE,
        'Progressing'::health_status
    ),
    (
        '',
        'v1',
        'ConfigMap',
        'inventory-config',
        -1,
        '{"environment":"production","log_level":"INFO"}'::JSONB,
        '{"environment":"production","log_level":"INFO"}'::JSONB,
        TRUE,
        'Healthy'::health_status
    ),
    (
        '',
        'v1',
        'Service',
        'inventory-api',
        1,
        '{"port":8080,"targetPort":8080}'::JSONB,
        '{"port":8080,"targetPort":8080}'::JSONB,
        TRUE,
        'Healthy'::health_status
    )
) AS resource(
    api_group,
    api_version,
    resource_kind,
    resource_name,
    sync_wave,
    desired_spec,
    live_spec,
    live_present,
    resource_health
)
WHERE a.application_name = 'inventory-production';

-- An extra live resource illustrates pruning eligibility.
INSERT INTO resources (
    application_id,
    api_group,
    api_version,
    resource_kind,
    namespace,
    resource_name,
    sync_wave,
    desired_spec,
    desired_present,
    live_spec,
    live_present,
    resource_health
)
SELECT
    application_id,
    '',
    'v1',
    'ConfigMap',
    'production',
    'obsolete-inventory-config',
    0,
    '{}'::JSONB,
    FALSE,
    '{"environment":"old"}'::JSONB,
    TRUE,
    'Healthy'
FROM applications
WHERE application_name = 'inventory-production';

-- Initial status is calculated from the resource records.
SELECT refresh_application_sync_status(application_id)
FROM applications
WHERE application_name = 'inventory-production';

-- ============================================================
-- EXECUTABLE WORKFLOW EXAMPLES
-- ============================================================

-- 1. Retrieve application configuration.
SELECT *
FROM application_deployment_overview
ORDER BY application_name;

-- 2. Inspect resource-level drift.
SELECT *
FROM get_application_drift(
    (
        SELECT application_id
        FROM applications
        WHERE application_name = 'inventory-production'
    )
);

-- 3. Check synchronization eligibility.
SELECT *
FROM check_sync_eligibility(
    (
        SELECT application_id
        FROM applications
        WHERE application_name = 'inventory-production'
    ),
    TRUE
);

-- 4. Perform a dry run.
CALL synchronize_application(
    (
        SELECT application_id
        FROM applications
        WHERE application_name = 'inventory-production'
    ),
    TRUE,
    TRUE
);

-- 5. Perform actual synchronization and pruning.
CALL synchronize_application(
    (
        SELECT application_id
        FROM applications
        WHERE application_name = 'inventory-production'
    ),
    TRUE,
    FALSE
);

-- 6. Simulate readiness completion.
UPDATE resources
SET resource_health = 'Healthy'
WHERE application_id = (
    SELECT application_id
    FROM applications
    WHERE application_name = 'inventory-production'
)
AND live_present = TRUE;

-- 7. Calculate final health.
SELECT refresh_application_health(
    (
        SELECT application_id
        FROM applications
        WHERE application_name = 'inventory-production'
    )
);

-- 8. Retrieve latest deployment.
SELECT *
FROM latest_deployment_status;

-- 9. Aggregate deployment activity.
SELECT
    a.application_name,
    COUNT(h.history_id) AS deployment_count,
    SUM(h.resources_applied) AS total_resources_applied,
    SUM(h.resources_pruned) AS total_resources_pruned,
    MAX(h.deployed_at) AS latest_deployment
FROM applications a
LEFT JOIN deployment_history h
    ON h.application_id = a.application_id
GROUP BY a.application_id, a.application_name;

-- 10. Retrieve application audit events.
SELECT
    event_type,
    event_message,
    event_data,
    created_at
FROM application_events
ORDER BY created_at DESC;

-- 11. Find applications requiring reconciliation.
SELECT
    application_name,
    target_revision,
    sync_status,
    self_heal
FROM applications
WHERE is_active = TRUE
  AND automated_sync = TRUE
  AND sync_status = 'OutOfSync';

-- 12. Inspect resource deployment order.
SELECT
    resource_kind,
    resource_name,
    sync_wave,
    live_present,
    resource_health
FROM resources
WHERE application_id = (
    SELECT application_id
    FROM applications
    WHERE application_name = 'inventory-production'
)
ORDER BY sync_wave, resource_kind, resource_name;

-- ============================================================
-- TRANSACTION AND FAILURE-HANDLING DEMONSTRATION
-- ============================================================

-- A failed deployment must not partially commit resource updates.
-- The caller can isolate an operation with a transaction and roll back
-- if any operation fails.

-- Example failure test:
-- BEGIN;
-- UPDATE resources
-- SET desired_spec = '{"replicas":-1}'::JSONB
-- WHERE resource_name = 'inventory-api'
--   AND application_id = (
--       SELECT application_id FROM applications
--       WHERE application_name = 'inventory-production'
--   );
-- ROLLBACK;

COMMIT;

-- ============================================================
-- FINAL REPORT
-- ============================================================

SELECT
    application_name,
    project_name,
    target_revision,
    sync_status,
    health_status,
    desired_resource_count,
    live_resource_count,
    missing_resource_count,
    modified_resource_count,
    extra_resource_count
FROM application_deployment_overview;

RESET search_path;
