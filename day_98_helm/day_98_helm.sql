/*
 * HELM CHARTS, TEMPLATES, VALUES AND RELEASE MANAGEMENT
 *
 * PostgreSQL 15+
 *
 * Models:
 *   Organizations
 *   Users and roles
 *   Helm repositories
 *   Charts and chart versions
 *   Chart templates
 *   Default values
 *   Environment-specific values
 *   Kubernetes environments
 *   Helm releases and revisions
 *   Release overrides
 *   Deployment checks
 *   Approval records
 *   Release policies
 *   Release eligibility
 *   Upgrade and rollback operations
 *   Audit history
 *
 * The schema is an operational governance model.
 * Actual Helm rendering and Kubernetes API execution are performed
 * by a deployment service outside PostgreSQL.
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS helm_governance;

SET search_path TO helm_governance, public;

CREATE EXTENSION IF NOT EXISTS pgcrypto;


/* =========================================================
   1. ORGANIZATIONS, USERS AND REPOSITORY ROLES
   ========================================================= */

CREATE TABLE organizations (
    organization_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_name VARCHAR(150) NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE users (
    user_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id UUID NOT NULL
        REFERENCES organizations(organization_id),
    username VARCHAR(100) NOT NULL,
    email VARCHAR(254) NOT NULL,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (organization_id, username),
    UNIQUE (organization_id, email)
);

CREATE TABLE organization_roles (
    role_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organization_id UUID NOT NULL
        REFERENCES organizations(organization_id),
    user_id UUID NOT NULL
        REFERENCES users(user_id),

    role_name VARCHAR(30) NOT NULL CHECK (
        role_name IN (
            'ADMIN',
            'CHART_MAINTAINER',
            'RELEASE_MANAGER',
            'REVIEWER',
            'DEPLOYER',
            'AUDITOR'
        )
    ),

    assigned_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (organization_id, user_id, role_name)
);


/* =========================================================
   2. HELM REPOSITORIES AND CHARTS
   ========================================================= */

CREATE TABLE helm_repositories (
    repository_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    organization_id UUID NOT NULL
        REFERENCES organizations(organization_id),

    repository_name VARCHAR(150) NOT NULL,
    repository_url TEXT NOT NULL,
    repository_type VARCHAR(20) NOT NULL DEFAULT 'OCI'
        CHECK (repository_type IN ('OCI', 'HTTP')),

    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (organization_id, repository_name),
    UNIQUE (organization_id, repository_url)
);

CREATE TABLE charts (
    chart_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    repository_id UUID NOT NULL
        REFERENCES helm_repositories(repository_id),

    chart_name VARCHAR(100) NOT NULL,
    description TEXT,

    api_version VARCHAR(10) NOT NULL DEFAULT 'v2'
        CHECK (api_version = 'v2'),

    chart_type VARCHAR(20) NOT NULL DEFAULT 'application'
        CHECK (chart_type IN ('application', 'library')),

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (repository_id, chart_name)
);

CREATE TABLE chart_versions (
    chart_version_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    chart_id UUID NOT NULL
        REFERENCES charts(chart_id),

    version VARCHAR(50) NOT NULL,
    app_version VARCHAR(100) NOT NULL,

    digest VARCHAR(128) NOT NULL,

    validation_status VARCHAR(20) NOT NULL DEFAULT 'PENDING'
        CHECK (
            validation_status IN (
                'PENDING',
                'VALID',
                'INVALID'
            )
        ),

    published_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (chart_id, version),
    UNIQUE (chart_id, digest),

    CHECK (length(version) > 0),
    CHECK (length(app_version) > 0)
);


/* =========================================================
   3. CHART TEMPLATES AND VALUES
   ========================================================= */

CREATE TABLE chart_templates (
    template_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    chart_version_id UUID NOT NULL
        REFERENCES chart_versions(chart_version_id)
        ON DELETE CASCADE,

    template_path VARCHAR(300) NOT NULL,

    resource_kind VARCHAR(50) NOT NULL,

    template_content TEXT NOT NULL,

    content_digest VARCHAR(128) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (chart_version_id, template_path)
);

CREATE TABLE chart_values (
    values_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    chart_version_id UUID NOT NULL
        REFERENCES chart_versions(chart_version_id)
        ON DELETE CASCADE,

    values_type VARCHAR(20) NOT NULL
        CHECK (
            values_type IN (
                'DEFAULT',
                'SCHEMA'
            )
        ),

    values_document JSONB NOT NULL,

    content_digest VARCHAR(128),

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (chart_version_id, values_type),

    CHECK (jsonb_typeof(values_document) = 'object')
);

CREATE TABLE deployment_environments (
    environment_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    organization_id UUID NOT NULL
        REFERENCES organizations(organization_id),

    environment_name VARCHAR(30) NOT NULL
        CHECK (
            environment_name IN (
                'DEVELOPMENT',
                'STAGING',
                'PRODUCTION'
            )
        ),

    namespace_name VARCHAR(63) NOT NULL,

    cluster_identifier VARCHAR(150) NOT NULL,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (organization_id, environment_name),
    UNIQUE (
        organization_id,
        cluster_identifier,
        namespace_name
    )
);

CREATE TABLE environment_values (
    environment_values_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    chart_id UUID NOT NULL REFERENCES charts(chart_id),

    environment_id UUID NOT NULL
        REFERENCES deployment_environments(environment_id),

    values_document JSONB NOT NULL,

    version_number INTEGER NOT NULL DEFAULT 1
        CHECK (version_number > 0),

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (chart_id, environment_id, version_number),

    CHECK (jsonb_typeof(values_document) = 'object')
);


/* =========================================================
   4. RELEASE GOVERNANCE POLICIES
   ========================================================= */

CREATE TABLE release_policies (
    policy_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    environment_id UUID NOT NULL
        REFERENCES deployment_environments(environment_id),

    minimum_replicas INTEGER NOT NULL DEFAULT 1
        CHECK (minimum_replicas BETWEEN 1 AND 100),

    required_approvals INTEGER NOT NULL DEFAULT 0
        CHECK (required_approvals BETWEEN 0 AND 20),

    require_pinned_image BOOLEAN NOT NULL DEFAULT TRUE,

    require_resource_limits BOOLEAN NOT NULL DEFAULT TRUE,

    require_successful_checks BOOLEAN NOT NULL DEFAULT TRUE,

    require_manifest_validation BOOLEAN NOT NULL DEFAULT TRUE,

    prohibit_mutable_tags BOOLEAN NOT NULL DEFAULT TRUE,

    require_audit_record BOOLEAN NOT NULL DEFAULT TRUE,

    enabled BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (environment_id)
);


/* =========================================================
   5. HELM RELEASES AND REVISIONS
   ========================================================= */

CREATE TABLE helm_releases (
    release_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    chart_id UUID NOT NULL REFERENCES charts(chart_id),

    environment_id UUID NOT NULL
        REFERENCES deployment_environments(environment_id),

    release_name VARCHAR(53) NOT NULL,

    created_by UUID NOT NULL REFERENCES users(user_id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (environment_id, release_name)
);

CREATE TABLE release_revisions (
    revision_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    release_id UUID NOT NULL
        REFERENCES helm_releases(release_id),

    chart_version_id UUID NOT NULL
        REFERENCES chart_versions(chart_version_id),

    revision_number INTEGER NOT NULL
        CHECK (revision_number > 0),

    release_status VARCHAR(20) NOT NULL DEFAULT 'PENDING'
        CHECK (
            release_status IN (
                'PENDING',
                'DEPLOYED',
                'FAILED',
                'SUPERSEDED',
                'UNINSTALLED',
                'ROLLED_BACK'
            )
        ),

    values_snapshot JSONB NOT NULL,

    manifest_digest VARCHAR(128),

    description TEXT,

    rollback_target_revision INTEGER,

    initiated_by UUID NOT NULL REFERENCES users(user_id),

    started_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    completed_at TIMESTAMPTZ,

    UNIQUE (release_id, revision_number),

    CHECK (jsonb_typeof(values_snapshot) = 'object'),

    CHECK (
        rollback_target_revision IS NULL
        OR rollback_target_revision > 0
    ),

    CHECK (
        completed_at IS NULL
        OR completed_at >= started_at
    )
);

CREATE TABLE release_value_overrides (
    override_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    revision_id UUID NOT NULL
        REFERENCES release_revisions(revision_id)
        ON DELETE CASCADE,

    override_source VARCHAR(20) NOT NULL
        CHECK (
            override_source IN (
                'CLI',
                'ENVIRONMENT',
                'FILE',
                'AUTOMATION'
            )
        ),

    override_document JSONB NOT NULL,

    applied_order INTEGER NOT NULL
        CHECK (applied_order > 0),

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    UNIQUE (revision_id, applied_order),

    CHECK (jsonb_typeof(override_document) = 'object')
);


/* =========================================================
   6. AUTOMATED DEPLOYMENT CHECKS
   ========================================================= */

CREATE TABLE release_checks (
    check_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    revision_id UUID NOT NULL
        REFERENCES release_revisions(revision_id)
        ON DELETE CASCADE,

    check_name VARCHAR(100) NOT NULL,

    check_category VARCHAR(30) NOT NULL
        CHECK (
            check_category IN (
                'CHART_LINT',
                'TEMPLATE_RENDER',
                'SCHEMA_VALIDATION',
                'SECURITY_SCAN',
                'MANIFEST_VALIDATION',
                'DEPLOYMENT_TEST',
                'POLICY'
            )
        ),

    check_status VARCHAR(20) NOT NULL DEFAULT 'UNKNOWN'
        CHECK (
            check_status IN (
                'PASSED',
                'FAILED',
                'UNKNOWN',
                'SKIPPED'
            )
        ),

    details TEXT,

    executed_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    duration_ms BIGINT CHECK (duration_ms >= 0),

    UNIQUE (revision_id, check_name)
);


/* =========================================================
   7. RELEASE APPROVALS
   ========================================================= */

CREATE TABLE release_approvals (
    approval_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    revision_id UUID NOT NULL
        REFERENCES release_revisions(revision_id)
        ON DELETE CASCADE,

    reviewer_id UUID NOT NULL
        REFERENCES users(user_id),

    decision VARCHAR(25) NOT NULL
        CHECK (
            decision IN (
                'APPROVED',
                'CHANGES_REQUESTED',
                'COMMENTED',
                'DISMISSED'
            )
        ),

    authorized BOOLEAN NOT NULL DEFAULT FALSE,

    stale BOOLEAN NOT NULL DEFAULT FALSE,

    reviewed_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    review_comment TEXT,

    UNIQUE (revision_id, reviewer_id)
);


/* =========================================================
   8. RELEASE AUDIT
   ========================================================= */

CREATE TABLE release_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    revision_id UUID REFERENCES release_revisions(revision_id),

    actor_id UUID REFERENCES users(user_id),

    action VARCHAR(50) NOT NULL,

    old_status VARCHAR(20),

    new_status VARCHAR(20),

    details JSONB NOT NULL DEFAULT '{}'::jsonb,

    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CHECK (jsonb_typeof(details) = 'object')
);


/* =========================================================
   9. INDEXES
   ========================================================= */

CREATE INDEX idx_chart_versions_chart
    ON chart_versions(chart_id, published_at DESC);

CREATE INDEX idx_release_environment
    ON helm_releases(environment_id, release_name);

CREATE INDEX idx_revision_history
    ON release_revisions(release_id, revision_number DESC);

CREATE INDEX idx_revision_status
    ON release_revisions(release_status, started_at DESC);

CREATE INDEX idx_release_checks
    ON release_checks(revision_id, check_status);

CREATE INDEX idx_release_approvals
    ON release_approvals(revision_id, decision)
    WHERE authorized = TRUE AND stale = FALSE;

CREATE INDEX idx_release_audit_time
    ON release_audit(created_at DESC);

CREATE INDEX idx_values_document
    ON environment_values USING GIN(values_document);


/* =========================================================
   10. IMMUTABILITY AND STATUS VALIDATION
   ========================================================= */

CREATE OR REPLACE FUNCTION prevent_revision_snapshot_change()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.release_id <> OLD.release_id
       OR NEW.chart_version_id <> OLD.chart_version_id
       OR NEW.revision_number <> OLD.revision_number
       OR NEW.values_snapshot <> OLD.values_snapshot
       OR NEW.initiated_by <> OLD.initiated_by THEN

        RAISE EXCEPTION
            'Release revision identity and values snapshot are immutable';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_revision_snapshot_immutable
BEFORE UPDATE ON release_revisions
FOR EACH ROW
EXECUTE FUNCTION prevent_revision_snapshot_change();


CREATE OR REPLACE FUNCTION validate_revision_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.release_status = OLD.release_status THEN
        RETURN NEW;
    END IF;

    IF OLD.release_status = 'PENDING'
       AND NEW.release_status IN ('DEPLOYED', 'FAILED') THEN
        RETURN NEW;
    END IF;

    IF OLD.release_status = 'DEPLOYED'
       AND NEW.release_status IN ('SUPERSEDED', 'UNINSTALLED') THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION
        'Invalid release transition: % -> %',
        OLD.release_status,
        NEW.release_status;
END;
$$;

CREATE TRIGGER trg_revision_status_transition
BEFORE UPDATE OF release_status ON release_revisions
FOR EACH ROW
EXECUTE FUNCTION validate_revision_transition();


CREATE OR REPLACE FUNCTION audit_revision_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO release_audit (
        revision_id,
        actor_id,
        action,
        old_status,
        new_status,
        details
    )
    VALUES (
        NEW.revision_id,
        NEW.initiated_by,
        'REVISION_STATUS_CHANGED',
        OLD.release_status,
        NEW.release_status,
        jsonb_build_object(
            'revision_number', NEW.revision_number,
            'chart_version_id', NEW.chart_version_id
        )
    );

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_revision_audit
AFTER UPDATE OF release_status ON release_revisions
FOR EACH ROW
WHEN (OLD.release_status IS DISTINCT FROM NEW.release_status)
EXECUTE FUNCTION audit_revision_changes();


/* =========================================================
   11. EFFECTIVE APPROVAL FUNCTION
   ========================================================= */

CREATE OR REPLACE FUNCTION effective_approval_count(
    p_revision_id UUID
)
RETURNS INTEGER
LANGUAGE sql
STABLE
AS $$
    SELECT COUNT(DISTINCT reviewer_id)::INTEGER
    FROM release_approvals
    WHERE revision_id = p_revision_id
      AND authorized = TRUE
      AND stale = FALSE
      AND decision = 'APPROVED';
$$;


/* =========================================================
   12. RELEASE ELIGIBILITY FUNCTION
   ========================================================= */

CREATE OR REPLACE FUNCTION evaluate_release_eligibility(
    p_revision_id UUID
)
RETURNS TABLE (
    eligible BOOLEAN,
    reasons TEXT[]
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_release helm_releases%ROWTYPE;
    v_revision release_revisions%ROWTYPE;
    v_environment deployment_environments%ROWTYPE;
    v_policy release_policies%ROWTYPE;
    v_chart chart_versions%ROWTYPE;

    v_replicas INTEGER;
    v_image_tag TEXT;
    v_limits JSONB;

    v_approval_count INTEGER;
    v_failed_checks INTEGER;

    v_reasons TEXT[] := ARRAY[]::TEXT[];
BEGIN
    SELECT *
    INTO v_revision
    FROM release_revisions
    WHERE revision_id = p_revision_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Release revision not found';
    END IF;

    SELECT *
    INTO v_release
    FROM helm_releases
    WHERE release_id = v_revision.release_id;

    SELECT *
    INTO v_environment
    FROM deployment_environments
    WHERE environment_id = v_release.environment_id;

    SELECT *
    INTO v_policy
    FROM release_policies
    WHERE environment_id = v_environment.environment_id
      AND enabled = TRUE;

    IF NOT FOUND THEN
        v_reasons := array_append(
            v_reasons,
            'No active release policy'
        );
    END IF;

    SELECT *
    INTO v_chart
    FROM chart_versions
    WHERE chart_version_id = v_revision.chart_version_id;

    IF v_chart.validation_status <> 'VALID' THEN
        v_reasons := array_append(
            v_reasons,
            'Chart validation has not passed'
        );
    END IF;

    v_replicas := COALESCE(
        (v_revision.values_snapshot ->> 'replicaCount')::INTEGER,
        0
    );

    IF v_replicas < 1 OR v_replicas > 100 THEN
        v_reasons := array_append(
            v_reasons,
            'Invalid replica count'
        );
    ELSIF FOUND AND v_policy.minimum_replicas > v_replicas THEN
        v_reasons := array_append(
            v_reasons,
            'Replica count is below environment minimum'
        );
    END IF;

    v_image_tag :=
        v_revision.values_snapshot
        -> 'image'
        ->> 'tag';

    IF v_policy.prohibit_mutable_tags
       AND v_image_tag IN ('latest', 'stable') THEN
        v_reasons := array_append(
            v_reasons,
            'Mutable image tag prohibited'
        );
    END IF;

    v_limits :=
        v_revision.values_snapshot
        -> 'resources'
        -> 'limits';

    IF v_policy.require_resource_limits
       AND (
           v_limits IS NULL
           OR COALESCE(v_limits ->> 'cpu', '') = ''
           OR COALESCE(v_limits ->> 'memory', '') = ''
       ) THEN
        v_reasons := array_append(
            v_reasons,
            'CPU and memory limits are required'
        );
    END IF;

    IF v_policy.require_manifest_validation
       AND NOT EXISTS (
           SELECT 1
           FROM release_checks
           WHERE revision_id = p_revision_id
             AND check_category = 'MANIFEST_VALIDATION'
             AND check_status = 'PASSED'
       ) THEN
        v_reasons := array_append(
            v_reasons,
            'Manifest validation has not passed'
        );
    END IF;

    IF v_policy.require_successful_checks THEN
        SELECT COUNT(*)
        INTO v_failed_checks
        FROM release_checks
        WHERE revision_id = p_revision_id
          AND check_status <> 'PASSED';

        IF v_failed_checks > 0
           OR NOT EXISTS (
               SELECT 1
               FROM release_checks
               WHERE revision_id = p_revision_id
           ) THEN
            v_reasons := array_append(
                v_reasons,
                'One or more automated checks failed or are missing'
            );
        END IF;
    END IF;

    v_approval_count :=
        effective_approval_count(p_revision_id);

    IF v_policy.required_approvals > v_approval_count THEN
        v_reasons := array_append(
            v_reasons,
            'Insufficient authorized approvals'
        );
    END IF;

    eligible := cardinality(v_reasons) = 0;
    reasons := v_reasons;

    RETURN NEXT;
END;
$$;


/* =========================================================
   13. RELEASE ELIGIBILITY VIEW
   ========================================================= */

CREATE OR REPLACE VIEW release_eligibility_report AS
SELECT
    r.release_name,
    e.environment_name,
    rv.revision_number,
    rv.release_status,
    cv.version AS chart_version,
    cv.app_version,
    rv.started_at,
    effective_approval_count(rv.revision_id)
        AS approval_count,
    result.eligible,
    result.reasons

FROM release_revisions rv

JOIN helm_releases r
    ON r.release_id = rv.release_id

JOIN deployment_environments e
    ON e.environment_id = r.environment_id

JOIN chart_versions cv
    ON cv.chart_version_id = rv.chart_version_id

CROSS JOIN LATERAL
    evaluate_release_eligibility(rv.revision_id) result;


/* =========================================================
   14. TRANSACTIONAL RELEASE CREATION PROCEDURE
   ========================================================= */

CREATE OR REPLACE PROCEDURE create_release_revision(
    p_release_id UUID,
    p_chart_version_id UUID,
    p_actor_id UUID,
    p_values JSONB,
    p_description TEXT,
    INOUT p_revision_id UUID DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_next_revision INTEGER;
    v_chart_id UUID;
BEGIN
    IF jsonb_typeof(p_values) <> 'object' THEN
        RAISE EXCEPTION 'Values must be a JSON object';
    END IF;

    PERFORM 1
    FROM helm_releases
    WHERE release_id = p_release_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Unknown release';
    END IF;

    SELECT chart_id
    INTO v_chart_id
    FROM helm_releases
    WHERE release_id = p_release_id;

    PERFORM 1
    FROM chart_versions
    WHERE chart_version_id = p_chart_version_id
      AND chart_id = v_chart_id
      AND validation_status = 'VALID';

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Chart version is invalid or belongs to another chart';
    END IF;

    SELECT COALESCE(MAX(revision_number), 0) + 1
    INTO v_next_revision
    FROM release_revisions
    WHERE release_id = p_release_id;

    INSERT INTO release_revisions (
        release_id,
        chart_version_id,
        revision_number,
        release_status,
        values_snapshot,
        description,
        initiated_by
    )
    VALUES (
        p_release_id,
        p_chart_version_id,
        v_next_revision,
        'PENDING',
        p_values,
        p_description,
        p_actor_id
    )
    RETURNING revision_id INTO p_revision_id;

    INSERT INTO release_audit (
        revision_id,
        actor_id,
        action,
        new_status,
        details
    )
    VALUES (
        p_revision_id,
        p_actor_id,
        'RELEASE_REVISION_CREATED',
        'PENDING',
        jsonb_build_object(
            'revision_number', v_next_revision,
            'description', p_description
        )
    );
END;
$$;


/* =========================================================
   15. TRANSACTIONAL DEPLOYMENT APPROVAL PROCEDURE
   ========================================================= */

CREATE OR REPLACE PROCEDURE approve_release(
    p_revision_id UUID,
    p_reviewer_id UUID,
    p_comment TEXT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_organization_id UUID;
    v_release_id UUID;
    v_status TEXT;
    v_authorized BOOLEAN;
BEGIN
    SELECT r.release_id,
           o.organization_id,
           rv.release_status

    INTO v_release_id,
         v_organization_id,
         v_status

    FROM release_revisions rv

    JOIN helm_releases r
        ON r.release_id = rv.release_id

    JOIN charts c
        ON c.chart_id = r.chart_id

    JOIN helm_repositories hr
        ON hr.repository_id = c.repository_id

    JOIN organizations o
        ON o.organization_id = hr.organization_id

    WHERE rv.revision_id = p_revision_id
    FOR UPDATE OF rv;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Unknown release revision';
    END IF;

    IF v_status <> 'PENDING' THEN
        RAISE EXCEPTION
            'Only pending revisions can receive approvals';
    END IF;

    SELECT EXISTS (
        SELECT 1
        FROM organization_roles
        WHERE organization_id = v_organization_id
          AND user_id = p_reviewer_id
          AND role_name IN (
              'REVIEWER',
              'RELEASE_MANAGER',
              'ADMIN'
          )
    )
    INTO v_authorized;

    INSERT INTO release_approvals (
        revision_id,
        reviewer_id,
        decision,
        authorized,
        stale,
        review_comment
    )
    VALUES (
        p_revision_id,
        p_reviewer_id,
        'APPROVED',
        v_authorized,
        FALSE,
        p_comment
    )
    ON CONFLICT (revision_id, reviewer_id)
    DO UPDATE SET
        decision = 'APPROVED',
        authorized = EXCLUDED.authorized,
        stale = FALSE,
        reviewed_at = now(),
        review_comment = EXCLUDED.review_comment;

    INSERT INTO release_audit (
        revision_id,
        actor_id,
        action,
        details
    )
    VALUES (
        p_revision_id,
        p_reviewer_id,
        'APPROVAL_RECORDED',
        jsonb_build_object(
            'authorized', v_authorized
        )
    );
END;
$$;


/* =========================================================
   16. TRANSACTIONAL DEPLOYMENT FINALIZATION
   ========================================================= */

CREATE OR REPLACE PROCEDURE finalize_release(
    p_revision_id UUID,
    p_actor_id UUID
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_eligible BOOLEAN;
    v_reasons TEXT[];
    v_release_id UUID;
    v_previous_revision UUID;
BEGIN
    SELECT release_id
    INTO v_release_id
    FROM release_revisions
    WHERE revision_id = p_revision_id
      AND release_status = 'PENDING'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Revision is not pending';
    END IF;

    SELECT eligible, reasons
    INTO v_eligible, v_reasons
    FROM evaluate_release_eligibility(p_revision_id);

    IF NOT v_eligible THEN
        RAISE EXCEPTION
            'Release rejected: %',
            array_to_string(v_reasons, '; ');
    END IF;

    UPDATE release_revisions
    SET release_status = 'DEPLOYED',
        completed_at = now()
    WHERE revision_id = p_revision_id;

    UPDATE release_revisions
    SET release_status = 'SUPERSEDED'
    WHERE release_id = v_release_id
      AND revision_id <> p_revision_id
      AND release_status = 'DEPLOYED';

    INSERT INTO release_audit (
        revision_id,
        actor_id,
        action,
        new_status
    )
    VALUES (
        p_revision_id,
        p_actor_id,
        'RELEASE_DEPLOYED',
        'DEPLOYED'
    );
END;
$$;


/* =========================================================
   17. SAMPLE ORGANIZATION AND USERS
   ========================================================= */

INSERT INTO organizations (
    organization_name
)
VALUES
    ('Enterprise Platform Engineering');

INSERT INTO users (
    organization_id,
    username,
    email
)
SELECT
    organization_id,
    sample.username,
    sample.email
FROM organizations
CROSS JOIN (
    VALUES
        ('platform-admin', 'admin@example.com'),
        ('chart-maintainer', 'maintainer@example.com'),
        ('release-manager', 'manager@example.com'),
        ('reviewer-one', 'reviewer1@example.com'),
        ('reviewer-two', 'reviewer2@example.com'),
        ('deployment-operator', 'operator@example.com'),
        ('unauthorized-user', 'unauthorized@example.com')
) AS sample(username, email);

INSERT INTO organization_roles (
    organization_id,
    user_id,
    role_name
)
SELECT
    o.organization_id,
    u.user_id,
    role_data.role_name
FROM organizations o
JOIN users u
    ON u.organization_id = o.organization_id
JOIN (
    VALUES
        ('platform-admin', 'ADMIN'),
        ('chart-maintainer', 'CHART_MAINTAINER'),
        ('release-manager', 'RELEASE_MANAGER'),
        ('reviewer-one', 'REVIEWER'),
        ('reviewer-two', 'REVIEWER'),
        ('deployment-operator', 'DEPLOYER')
) AS role_data(username, role_name)
    ON role_data.username = u.username;


/* =========================================================
   18. SAMPLE HELM REPOSITORY AND CHART
   ========================================================= */

INSERT INTO helm_repositories (
    organization_id,
    repository_name,
    repository_url,
    repository_type
)
SELECT
    organization_id,
    'enterprise-oci',
    'oci://registry.example.com/helm',
    'OCI'
FROM organizations;

INSERT INTO charts (
    repository_id,
    chart_name,
    description
)
SELECT
    repository_id,
    'enterprise-web',
    'Enterprise web application Helm chart'
FROM helm_repositories;

INSERT INTO chart_versions (
    chart_id,
    version,
    app_version,
    digest,
    validation_status,
    published_at
)
SELECT
    chart_id,
    '1.0.0',
    '2.4.0',
    encode(
        digest('enterprise-web-1.0.0', 'sha256'),
        'hex'
    ),
    'VALID',
    now()
FROM charts;

INSERT INTO chart_templates (
    chart_version_id,
    template_path,
    resource_kind,
    template_content,
    content_digest
)
SELECT
    chart_version_id,
    template.path,
    template.kind,
    template.content,
    encode(
        digest(template.content, 'sha256'),
        'hex'
    )
FROM chart_versions
CROSS JOIN (
    VALUES
        (
            'templates/deployment.yaml',
            'Deployment',
            'apiVersion: apps/v1'
        ),
        (
            'templates/service.yaml',
            'Service',
            'apiVersion: v1'
        ),
        (
            'templates/configmap.yaml',
            'ConfigMap',
            'apiVersion: v1'
        )
) AS template(path, kind, content);

INSERT INTO chart_values (
    chart_version_id,
    values_type,
    values_document
)
SELECT
    chart_version_id,
    'DEFAULT',
    '{
        "replicaCount": 2,
        "image": {
            "repository": "nginx",
            "tag": "1.27",
            "pullPolicy": "IfNotPresent"
        },
        "service": {
            "type": "ClusterIP",
            "port": 80,
            "targetPort": 8080
        },
        "environment": "development",
        "resources": {
            "requests": {
                "cpu": "100m",
                "memory": "128Mi"
            },
            "limits": {
                "cpu": "500m",
                "memory": "256Mi"
            }
        }
    }'::jsonb
FROM chart_versions;


/* =========================================================
   19. ENVIRONMENTS AND POLICIES
   ========================================================= */

INSERT INTO deployment_environments (
    organization_id,
    environment_name,
    namespace_name,
    cluster_identifier
)
SELECT
    organization_id,
    environment.environment_name,
    environment.namespace_name,
    environment.cluster_identifier
FROM organizations
CROSS JOIN (
    VALUES
        ('DEVELOPMENT', 'development', 'cluster-dev'),
        ('STAGING', 'staging', 'cluster-staging'),
        ('PRODUCTION', 'production', 'cluster-prod')
) AS environment(
    environment_name,
    namespace_name,
    cluster_identifier
);

INSERT INTO release_policies (
    environment_id,
    minimum_replicas,
    required_approvals,
    require_pinned_image,
    require_resource_limits,
    require_successful_checks,
    require_manifest_validation,
    prohibit_mutable_tags
)
SELECT
    environment_id,
    CASE environment_name
        WHEN 'DEVELOPMENT' THEN 1
        WHEN 'STAGING' THEN 2
        ELSE 3
    END,
    CASE environment_name
        WHEN 'DEVELOPMENT' THEN 0
        WHEN 'STAGING' THEN 1
        ELSE 2
    END,
    TRUE,
    TRUE,
    TRUE,
    TRUE,
    TRUE
FROM deployment_environments;


/* =========================================================
   20. ENVIRONMENT-SPECIFIC VALUES
   ========================================================= */

INSERT INTO environment_values (
    chart_id,
    environment_id,
    values_document
)
SELECT
    c.chart_id,
    e.environment_id,
    CASE e.environment_name
        WHEN 'DEVELOPMENT' THEN
            '{
                "replicaCount": 2,
                "environment": "development"
            }'::jsonb

        WHEN 'STAGING' THEN
            '{
                "replicaCount": 2,
                "environment": "staging"
            }'::jsonb

        ELSE
            '{
                "replicaCount": 3,
                "environment": "production"
            }'::jsonb
    END
FROM charts c
CROSS JOIN deployment_environments e;


/* =========================================================
   21. SAMPLE RELEASES
   ========================================================= */

INSERT INTO helm_releases (
    chart_id,
    environment_id,
    release_name,
    created_by
)
SELECT
    c.chart_id,
    e.environment_id,
    'enterprise-web',
    u.user_id
FROM charts c
JOIN helm_repositories hr
    ON hr.repository_id = c.repository_id
JOIN organizations o
    ON o.organization_id = hr.organization_id
JOIN deployment_environments e
    ON e.organization_id = o.organization_id
JOIN users u
    ON u.organization_id = o.organization_id
   AND u.username = 'deployment-operator';


/* =========================================================
   22. SAMPLE RELEASE REVISIONS
   ========================================================= */

INSERT INTO release_revisions (
    release_id,
    chart_version_id,
    revision_number,
    release_status,
    values_snapshot,
    description,
    initiated_by,
    completed_at
)
SELECT
    r.release_id,
    cv.chart_version_id,
    sample.revision_number,
    sample.release_status,
    sample.values_snapshot::jsonb,
    sample.description,
    operator_user.user_id,
    CASE
        WHEN sample.release_status IN (
            'DEPLOYED',
            'FAILED',
            'SUPERSEDED'
        )
        THEN now()
        ELSE NULL
    END
FROM helm_releases r
JOIN charts c
    ON c.chart_id = r.chart_id
JOIN chart_versions cv
    ON cv.chart_id = c.chart_id
JOIN helm_repositories hr
    ON hr.repository_id = c.repository_id
JOIN organizations o
    ON o.organization_id = hr.organization_id
JOIN users operator_user
    ON operator_user.organization_id = o.organization_id
   AND operator_user.username = 'deployment-operator'
CROSS JOIN (
    VALUES
        (
            1,
            'SUPERSEDED',
            '{
                "replicaCount": 2,
                "image": {
                    "repository": "nginx",
                    "tag": "1.27"
                },
                "environment": "development",
                "resources": {
                    "requests": {
                        "cpu": "100m",
                        "memory": "128Mi"
                    },
                    "limits": {
                        "cpu": "500m",
                        "memory": "256Mi"
                    }
                }
            }',
            'Initial successful development deployment'
        ),
        (
            2,
            'DEPLOYED',
            '{
                "replicaCount": 3,
                "image": {
                    "repository": "nginx",
                    "tag": "1.28"
                },
                "environment": "development",
                "resources": {
                    "requests": {
                        "cpu": "100m",
                        "memory": "128Mi"
                    },
                    "limits": {
                        "cpu": "500m",
                        "memory": "256Mi"
                    }
                }
            }',
            'Successful development upgrade'
        ),
        (
            3,
            'PENDING',
            '{
                "replicaCount": 4,
                "image": {
                    "repository": "nginx",
                    "tag": "1.29"
                },
                "environment": "development",
                "resources": {
                    "requests": {
                        "cpu": "100m",
                        "memory": "128Mi"
                    },
                    "limits": {
                        "cpu": "500m",
                        "memory": "256Mi"
                    }
                }
            }',
            'Pending deployment awaiting automated validation'
        )
) AS sample(
    revision_number,
    release_status,
    values_snapshot,
    description
)
WHERE r.release_name = 'enterprise-web'
  AND r.environment_id = (
      SELECT environment_id
      FROM deployment_environments
      WHERE environment_name = 'DEVELOPMENT'
  );


/* =========================================================
   23. SAMPLE AUTOMATED CHECKS
   ========================================================= */

INSERT INTO release_checks (
    revision_id,
    check_name,
    check_category,
    check_status,
    details,
    duration_ms
)
SELECT
    rv.revision_id,
    check_data.check_name,
    check_data.check_category,
    check_data.check_status,
    check_data.details,
    check_data.duration_ms
FROM release_revisions rv
CROSS JOIN (
    VALUES
        (
            'chart-lint',
            'CHART_LINT',
            'PASSED',
            'Chart metadata and structure valid',
            120
        ),
        (
            'template-render',
            'TEMPLATE_RENDER',
            'PASSED',
            'Templates rendered successfully',
            240
        ),
        (
            'schema-validation',
            'SCHEMA_VALIDATION',
            'PASSED',
            'Values satisfy configuration requirements',
            85
        ),
        (
            'security-scan',
            'SECURITY_SCAN',
            'PASSED',
            'Container security scan completed',
            3200
        ),
        (
            'manifest-validation',
            'MANIFEST_VALIDATION',
            'PASSED',
            'Rendered manifests validated',
            450
        )
) AS check_data(
    check_name,
    check_category,
    check_status,
    details,
    duration_ms
)
WHERE rv.revision_number IN (1, 2)
  AND rv.release_status IN ('SUPERSEDED', 'DEPLOYED');


/* The third revision intentionally contains failed checks. */

INSERT INTO release_checks (
    revision_id,
    check_name,
    check_category,
    check_status,
    details
)
SELECT
    revision_id,
    'security-scan',
    'SECURITY_SCAN',
    'FAILED',
    'Critical image vulnerability detected'
FROM release_revisions
WHERE revision_number = 3
  AND release_status = 'PENDING';


INSERT INTO release_checks (
    revision_id,
    check_name,
    check_category,
    check_status,
    details
)
SELECT
    revision_id,
    'manifest-validation',
    'MANIFEST_VALIDATION',
    'PASSED',
    'Kubernetes manifest validation passed'
FROM release_revisions
WHERE revision_number = 3
  AND release_status = 'PENDING';


/* =========================================================
   24. SAMPLE REVIEW APPROVALS
   ========================================================= */

INSERT INTO release_approvals (
    revision_id,
    reviewer_id,
    decision,
    authorized,
    stale,
    review_comment
)
SELECT
    rv.revision_id,
    u.user_id,
    'APPROVED',
    TRUE,
    FALSE,
    'Reviewed the deployment configuration'
FROM release_revisions rv
JOIN helm_releases r
    ON r.release_id = rv.release_id
JOIN charts c
    ON c.chart_id = r.chart_id
JOIN helm_repositories hr
    ON hr.repository_id = c.repository_id
JOIN organizations o
    ON o.organization_id = hr.organization_id
JOIN users u
    ON u.organization_id = o.organization_id
WHERE rv.revision_number = 2
  AND rv.release_status = 'DEPLOYED'
  AND u.username = 'reviewer-one';


/* An unauthorized approval is recorded but never counted. */

INSERT INTO release_approvals (
    revision_id,
    reviewer_id,
    decision,
    authorized,
    stale,
    review_comment
)
SELECT
    rv.revision_id,
    u.user_id,
    'APPROVED',
    FALSE,
    FALSE,
    'Approval recorded for audit; reviewer lacks authorization'
FROM release_revisions rv
JOIN helm_releases r
    ON r.release_id = rv.release_id
JOIN charts c
    ON c.chart_id = r.chart_id
JOIN helm_repositories hr
    ON hr.repository_id = c.repository_id
JOIN organizations o
    ON o.organization_id = hr.organization_id
JOIN users u
    ON u.organization_id = o.organization_id
WHERE rv.revision_number = 3
  AND rv.release_status = 'PENDING'
  AND u.username = 'unauthorized-user';


/* =========================================================
   25. RETRIEVAL: CHART CATALOGUE
   ========================================================= */

SELECT
    c.chart_name,
    cv.version,
    cv.app_version,
    cv.validation_status,
    hr.repository_name
FROM charts c
JOIN chart_versions cv
    ON cv.chart_id = c.chart_id
JOIN helm_repositories hr
    ON hr.repository_id = c.repository_id
ORDER BY c.chart_name, cv.published_at DESC;


/* =========================================================
   26. RETRIEVAL: TEMPLATES
   ========================================================= */

SELECT
    c.chart_name,
    cv.version,
    ct.template_path,
    ct.resource_kind,
    ct.content_digest
FROM chart_templates ct
JOIN chart_versions cv
    ON cv.chart_version_id = ct.chart_version_id
JOIN charts c
    ON c.chart_id = cv.chart_id
ORDER BY c.chart_name, ct.template_path;


/* =========================================================
   27. VALUES MERGING
   ========================================================= */

SELECT
    c.chart_name,
    e.environment_name,
    base.values_document AS default_values,
    overrides.values_document AS environment_overrides,
    base.values_document || overrides.values_document
        AS merged_top_level_values
FROM charts c
JOIN chart_versions cv
    ON cv.chart_id = c.chart_id
JOIN chart_values base
    ON base.chart_version_id = cv.chart_version_id
   AND base.values_type = 'DEFAULT'
JOIN environment_values overrides
    ON overrides.chart_id = c.chart_id
JOIN deployment_environments e
    ON e.environment_id = overrides.environment_id;


/* =========================================================
   28. VALIDATION: JSON VALUES
   ========================================================= */

SELECT
    revision_number,
    CASE
        WHEN jsonb_typeof(values_snapshot) = 'object'
         AND COALESCE(
             (values_snapshot ->> 'replicaCount')::INTEGER,
             0
         ) BETWEEN 1 AND 100
         AND COALESCE(
             values_snapshot -> 'image' ->> 'repository',
             ''
         ) <> ''
        THEN 'VALID'
        ELSE 'INVALID'
    END AS validation_result
FROM release_revisions
ORDER BY revision_number;


/* =========================================================
   29. AGGREGATION: RELEASE STATUS
   ========================================================= */

SELECT
    e.environment_name,
    rv.release_status,
    COUNT(*) AS revision_count
FROM release_revisions rv
JOIN helm_releases r
    ON r.release_id = rv.release_id
JOIN deployment_environments e
    ON e.environment_id = r.environment_id
GROUP BY e.environment_name, rv.release_status
ORDER BY e.environment_name, rv.release_status;


/* =========================================================
   30. EVALUATION: AUTOMATED CHECKS
   ========================================================= */

SELECT
    rv.revision_number,
    rc.check_name,
    rc.check_category,
    rc.check_status,
    rc.details
FROM release_checks rc
JOIN release_revisions rv
    ON rv.revision_id = rc.revision_id
ORDER BY rv.revision_number, rc.check_name;


/* =========================================================
   31. EVALUATION: RELEASE ELIGIBILITY
   ========================================================= */

SELECT *
FROM release_eligibility_report
ORDER BY release_name, revision_number;


/* =========================================================
   32. CTE: RELEASE HISTORY AND CHECK COUNTS
   ========================================================= */

WITH check_summary AS (
    SELECT
        revision_id,
        COUNT(*) AS total_checks,
        COUNT(*) FILTER (
            WHERE check_status = 'PASSED'
        ) AS passed_checks,
        COUNT(*) FILTER (
            WHERE check_status = 'FAILED'
        ) AS failed_checks
    FROM release_checks
    GROUP BY revision_id
)
SELECT
    r.release_name,
    rv.revision_number,
    rv.release_status,
    COALESCE(cs.total_checks, 0) AS total_checks,
    COALESCE(cs.passed_checks, 0) AS passed_checks,
    COALESCE(cs.failed_checks, 0) AS failed_checks
FROM release_revisions rv
JOIN helm_releases r
    ON r.release_id = rv.release_id
LEFT JOIN check_summary cs
    ON cs.revision_id = rv.revision_id
ORDER BY rv.revision_number;


/* =========================================================
   33. REPORTING: EFFECTIVE APPROVAL COUNTS
   ========================================================= */

SELECT
    rv.revision_number,
    rv.release_status,
    effective_approval_count(rv.revision_id)
        AS valid_approvals,
    COUNT(ra.approval_id) FILTER (
        WHERE ra.authorized = FALSE
    ) AS unauthorized_approvals,
    COUNT(ra.approval_id) FILTER (
        WHERE ra.stale = TRUE
    ) AS stale_approvals
FROM release_revisions rv
LEFT JOIN release_approvals ra
    ON ra.revision_id = rv.revision_id
GROUP BY rv.revision_id
ORDER BY rv.revision_number;


/* =========================================================
   34. TRANSACTION EXAMPLE: CREATE A NEW REVISION
   ========================================================= */

DO $$
DECLARE
    v_release_id UUID;
    v_chart_version_id UUID;
    v_actor_id UUID;
    v_revision_id UUID;
BEGIN
    SELECT release_id
    INTO v_release_id
    FROM helm_releases
    WHERE release_name = 'enterprise-web'
      AND environment_id = (
          SELECT environment_id
          FROM deployment_environments
          WHERE environment_name = 'DEVELOPMENT'
      );

    SELECT cv.chart_version_id
    INTO v_chart_version_id
    FROM chart_versions cv
    JOIN charts c ON c.chart_id = cv.chart_id
    WHERE c.chart_name = 'enterprise-web'
      AND cv.version = '1.0.0';

    SELECT user_id
    INTO v_actor_id
    FROM users
    WHERE username = 'deployment-operator';

    CALL create_release_revision(
        v_release_id,
        v_chart_version_id,
        v_actor_id,
        '{
            "replicaCount": 5,
            "image": {
                "repository": "nginx",
                "tag": "1.30"
            },
            "environment": "development",
            "resources": {
                "requests": {
                    "cpu": "100m",
                    "memory": "128Mi"
                },
                "limits": {
                    "cpu": "500m",
                    "memory": "256Mi"
                }
            }
        }'::jsonb,
        'New development release revision',
        v_revision_id
    );

    RAISE NOTICE 'Created revision: %', v_revision_id;
END;
$$;


/* =========================================================
   35. WORKFLOW PROCESSING
   ========================================================= */

-- The pending revision is deliberately not finalized because
-- the earlier example demonstrates a failed security check.
-- Finalization is rejected unless every configured condition passes.

SELECT
    revision_number,
    release_status,
    result.eligible,
    result.reasons
FROM release_revisions rv
CROSS JOIN LATERAL
    evaluate_release_eligibility(rv.revision_id) result
ORDER BY revision_number;


/* =========================================================
   36. RELEASE HISTORY REPORT
   ========================================================= */

SELECT
    r.release_name,
    e.environment_name,
    rv.revision_number,
    cv.version AS chart_version,
    rv.release_status,
    rv.started_at,
    rv.completed_at,
    rv.description
FROM release_revisions rv
JOIN helm_releases r
    ON r.release_id = rv.release_id
JOIN deployment_environments e
    ON e.environment_id = r.environment_id
JOIN chart_versions cv
    ON cv.chart_version_id = rv.chart_version_id
ORDER BY
    r.release_name,
    rv.revision_number DESC;


/* =========================================================
   37. AUDIT HISTORY
   ========================================================= */

SELECT
    audit_id,
    revision_id,
    action,
    old_status,
    new_status,
    details,
    created_at
FROM release_audit
ORDER BY created_at DESC;


/*
 * TRANSACTION AND CONCURRENCY NOTES
 *
 * 1. create_release_revision locks the release row before
 *    allocating a revision number.
 *
 * 2. Revision identity and configuration snapshots are immutable.
 *
 * 3. Approval decisions are distinct from automated checks.
 *
 * 4. Unauthorized approvals remain auditable but are not counted.
 *
 * 5. finalize_release must run in a transaction. If eligibility
 *    fails, PostgreSQL raises an exception and the transaction
 *    must be rolled back.
 *
 * 6. A deployment worker should call Helm and Kubernetes outside
 *    the database transaction. It should report the result back
 *    using a controlled state transition.
 *
 * 7. Production systems should add role-based SQL permissions,
 *    secret isolation, external secret management and an
 *    idempotent deployment-worker protocol.
 *
 * 8. The JSONB concatenation above is a top-level merge.
 *    Recursive Helm values merging must be performed by Helm
 *    or an equivalent recursive merge implementation.
 */

COMMIT;
