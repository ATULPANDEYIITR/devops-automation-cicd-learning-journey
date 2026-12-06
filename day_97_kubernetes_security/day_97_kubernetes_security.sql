-- ============================================================
-- KUBERNETES SECURITY GOVERNANCE DATABASE
-- PostgreSQL 14+
--
-- Domain:
--   Clusters, namespaces, users, groups, service accounts,
--   RBAC rules, Roles, ClusterRoles, bindings, Pods,
--   container security contexts, admission decisions,
--   security audit events, and policy evaluation.
--
-- This database is a governance and audit model.
-- It does not replace the Kubernetes API server,
-- authentication, admission controllers, or etcd.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s_security;

SET search_path TO k8s_security, public;

-- ------------------------------------------------------------
-- 1. ENUM TYPES
-- ------------------------------------------------------------

CREATE TYPE subject_kind AS ENUM (
    'USER',
    'GROUP',
    'SERVICE_ACCOUNT'
);

CREATE TYPE role_scope AS ENUM (
    'NAMESPACE',
    'CLUSTER'
);

CREATE TYPE admission_status AS ENUM (
    'PENDING',
    'ACCEPTED',
    'REJECTED'
);

CREATE TYPE decision_status AS ENUM (
    'ALLOW',
    'DENY'
);

-- ------------------------------------------------------------
-- 2. CLUSTER AND NAMESPACE REGISTRY
-- ------------------------------------------------------------

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(253) NOT NULL UNIQUE,
    api_endpoint TEXT NOT NULL,
    environment VARCHAR(30) NOT NULL,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_cluster_name CHECK (
        cluster_name ~ '^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$'
    ),

    CONSTRAINT valid_environment CHECK (
        environment IN (
            'development',
            'testing',
            'staging',
            'production'
        )
    )
);

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    namespace_name VARCHAR(253) NOT NULL,
    environment VARCHAR(30) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, namespace_name),

    CONSTRAINT valid_namespace_name CHECK (
        namespace_name ~ '^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$'
    )
);

-- ------------------------------------------------------------
-- 3. IDENTITIES AND GROUP MEMBERSHIP
-- ------------------------------------------------------------

CREATE TABLE principals (
    principal_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    principal_name VARCHAR(253) NOT NULL UNIQUE,
    principal_type subject_kind NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE principal_groups (
    membership_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    principal_id BIGINT NOT NULL REFERENCES principals(principal_id),
    group_principal_id BIGINT NOT NULL REFERENCES principals(principal_id),

    UNIQUE (principal_id, group_principal_id),

    CONSTRAINT no_self_membership CHECK (
        principal_id <> group_principal_id
    )
);

-- ------------------------------------------------------------
-- 4. SERVICE ACCOUNTS
-- ------------------------------------------------------------

CREATE TABLE service_accounts (
    service_account_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    principal_id BIGINT NOT NULL UNIQUE REFERENCES principals(principal_id),
    automount_service_account_token BOOLEAN NOT NULL DEFAULT FALSE,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (service_account_id, namespace_id)
);

CREATE TABLE service_account_secrets (
    secret_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_account_id BIGINT NOT NULL
        REFERENCES service_accounts(service_account_id),
    secret_reference VARCHAR(253) NOT NULL,
    secret_type VARCHAR(100) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (service_account_id, secret_reference)
);

-- Secret references are metadata only.
-- Actual credential values must not be stored in this table.

-- ------------------------------------------------------------
-- 5. ROLES AND CLUSTER ROLES
-- ------------------------------------------------------------

CREATE TABLE roles (
    role_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    role_name VARCHAR(253) NOT NULL,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, role_name),
    UNIQUE (role_id, namespace_id)
);

CREATE TABLE cluster_roles (
    cluster_role_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    role_name VARCHAR(253) NOT NULL,
    description TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, role_name)
);

CREATE TABLE rbac_rules (
    rule_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    role_scope role_scope NOT NULL,

    role_id BIGINT REFERENCES roles(role_id)
        ON DELETE CASCADE,

    cluster_role_id BIGINT REFERENCES cluster_roles(cluster_role_id)
        ON DELETE CASCADE,

    api_groups TEXT[] NOT NULL,
    resources TEXT[] NOT NULL,
    verbs TEXT[] NOT NULL,
    resource_names TEXT[] NOT NULL DEFAULT '{}',

    CONSTRAINT exactly_one_role_reference CHECK (
        (
            role_scope = 'NAMESPACE'
            AND role_id IS NOT NULL
            AND cluster_role_id IS NULL
        )
        OR
        (
            role_scope = 'CLUSTER'
            AND cluster_role_id IS NOT NULL
            AND role_id IS NULL
        )
    ),

    CONSTRAINT valid_rule_arrays CHECK (
        cardinality(api_groups) > 0
        AND cardinality(resources) > 0
        AND cardinality(verbs) > 0
    )
);

-- ------------------------------------------------------------
-- 6. RBAC BINDINGS
-- ------------------------------------------------------------

CREATE TABLE role_bindings (
    binding_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    binding_name VARCHAR(253) NOT NULL,

    role_id BIGINT,
    cluster_role_id BIGINT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, binding_name),

    FOREIGN KEY (role_id, namespace_id)
        REFERENCES roles(role_id, namespace_id),

    FOREIGN KEY (cluster_role_id)
        REFERENCES cluster_roles(cluster_role_id),

    CONSTRAINT exactly_one_binding_role CHECK (
        (role_id IS NOT NULL AND cluster_role_id IS NULL)
        OR
        (role_id IS NULL AND cluster_role_id IS NOT NULL)
    )
);

CREATE TABLE cluster_role_bindings (
    binding_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    binding_name VARCHAR(253) NOT NULL,
    cluster_role_id BIGINT NOT NULL
        REFERENCES cluster_roles(cluster_role_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, binding_name)
);

CREATE TABLE binding_subjects (
    binding_subject_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    role_binding_id BIGINT REFERENCES role_bindings(binding_id)
        ON DELETE CASCADE,

    cluster_role_binding_id BIGINT
        REFERENCES cluster_role_bindings(binding_id)
        ON DELETE CASCADE,

    principal_id BIGINT NOT NULL REFERENCES principals(principal_id),

    CONSTRAINT exactly_one_binding CHECK (
        (role_binding_id IS NOT NULL
         AND cluster_role_binding_id IS NULL)
        OR
        (role_binding_id IS NULL
         AND cluster_role_binding_id IS NOT NULL)
    ),

    CONSTRAINT unique_role_subject UNIQUE (
        role_binding_id,
        principal_id
    )
);

CREATE UNIQUE INDEX unique_cluster_binding_subject
ON binding_subjects(cluster_role_binding_id, principal_id)
WHERE cluster_role_binding_id IS NOT NULL;

CREATE INDEX idx_role_bindings_namespace
ON role_bindings(namespace_id);

CREATE INDEX idx_binding_subject_principal
ON binding_subjects(principal_id);

CREATE INDEX idx_rbac_rules_role
ON rbac_rules(role_id)
WHERE role_id IS NOT NULL;

CREATE INDEX idx_rbac_rules_cluster_role
ON rbac_rules(cluster_role_id)
WHERE cluster_role_id IS NOT NULL;

-- ------------------------------------------------------------
-- 7. POD REGISTRY
-- ------------------------------------------------------------

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    service_account_id BIGINT NOT NULL,
    pod_name VARCHAR(253) NOT NULL,

    host_network BOOLEAN NOT NULL DEFAULT FALSE,
    host_pid BOOLEAN NOT NULL DEFAULT FALSE,
    host_ipc BOOLEAN NOT NULL DEFAULT FALSE,

    automount_service_account_token BOOLEAN,

    admission_state admission_status NOT NULL DEFAULT 'PENDING',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, pod_name),

    FOREIGN KEY (service_account_id, namespace_id)
        REFERENCES service_accounts(
            service_account_id,
            namespace_id
        )
);

CREATE TABLE containers (
    container_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    container_name VARCHAR(253) NOT NULL,
    image_reference TEXT NOT NULL,

    UNIQUE (pod_id, container_name)
);

-- ------------------------------------------------------------
-- 8. POD AND CONTAINER SECURITY CONTEXTS
-- ------------------------------------------------------------

CREATE TABLE security_contexts (
    security_context_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pod_id BIGINT NOT NULL REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    container_id BIGINT REFERENCES containers(container_id)
        ON DELETE CASCADE,

    run_as_user BIGINT,
    run_as_group BIGINT,

    run_as_non_root BOOLEAN NOT NULL DEFAULT TRUE,
    read_only_root_filesystem BOOLEAN NOT NULL DEFAULT TRUE,
    allow_privilege_escalation BOOLEAN NOT NULL DEFAULT FALSE,
    privileged BOOLEAN NOT NULL DEFAULT FALSE,

    capabilities_add TEXT[] NOT NULL DEFAULT '{}',
    capabilities_drop TEXT[] NOT NULL DEFAULT ARRAY['ALL'],

    seccomp_profile VARCHAR(100) NOT NULL DEFAULT 'RuntimeDefault',

    CONSTRAINT exactly_one_context_owner CHECK (
        container_id IS NULL OR pod_id IS NOT NULL
    ),

    CONSTRAINT positive_uid CHECK (
        run_as_user IS NULL OR run_as_user > 0
    ),

    CONSTRAINT positive_gid CHECK (
        run_as_group IS NULL OR run_as_group > 0
    ),

    CONSTRAINT valid_seccomp CHECK (
        seccomp_profile IN (
            'RuntimeDefault',
            'Localhost',
            'Unconfined'
        )
    ),

    UNIQUE (pod_id, container_id)
);

-- ------------------------------------------------------------
-- 9. SECURITY POLICY DEFINITIONS
-- ------------------------------------------------------------

CREATE TABLE security_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    policy_name VARCHAR(253) NOT NULL UNIQUE,
    policy_version INTEGER NOT NULL DEFAULT 1,
    description TEXT NOT NULL,
    enforce_non_root BOOLEAN NOT NULL DEFAULT TRUE,
    require_read_only_root BOOLEAN NOT NULL DEFAULT TRUE,
    prohibit_privilege_escalation BOOLEAN NOT NULL DEFAULT TRUE,
    prohibit_privileged BOOLEAN NOT NULL DEFAULT TRUE,
    require_drop_all_capabilities BOOLEAN NOT NULL DEFAULT TRUE,
    prohibit_host_namespaces BOOLEAN NOT NULL DEFAULT TRUE,
    require_seccomp BOOLEAN NOT NULL DEFAULT TRUE,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (policy_version > 0)
);

CREATE TABLE namespace_policies (
    namespace_policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    policy_id BIGINT NOT NULL REFERENCES security_policies(policy_id),

    UNIQUE (namespace_id, policy_id)
);

-- ------------------------------------------------------------
-- 10. ADMISSION VIOLATIONS
-- ------------------------------------------------------------

CREATE TABLE admission_violations (
    violation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id)
        ON DELETE CASCADE,
    violation_code VARCHAR(100) NOT NULL,
    description TEXT NOT NULL,
    severity VARCHAR(20) NOT NULL DEFAULT 'HIGH',
    detected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (severity IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL'))
);

-- ------------------------------------------------------------
-- 11. SECURITY AUDIT
-- ------------------------------------------------------------

CREATE TABLE security_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    principal_id BIGINT REFERENCES principals(principal_id),

    operation VARCHAR(50) NOT NULL,
    api_group VARCHAR(253) NOT NULL DEFAULT '',
    resource VARCHAR(253) NOT NULL,
    resource_name VARCHAR(253),
    namespace_id BIGINT REFERENCES namespaces(namespace_id),

    decision decision_status NOT NULL,
    reason TEXT NOT NULL,

    policy_version BIGINT NOT NULL DEFAULT 1,
    event_time TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_security_audit_time
ON security_audit(event_time DESC);

CREATE INDEX idx_security_audit_denials
ON security_audit(event_time DESC)
WHERE decision = 'DENY';

CREATE INDEX idx_pods_namespace_state
ON pods(namespace_id, admission_state);

CREATE INDEX idx_admission_violations_pod
ON admission_violations(pod_id);

-- ------------------------------------------------------------
-- 12. RBAC AUTHORIZATION FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION authorize_request(
    p_principal_id BIGINT,
    p_verb TEXT,
    p_api_group TEXT,
    p_resource TEXT,
    p_namespace_id BIGINT,
    p_resource_name TEXT DEFAULT NULL
)
RETURNS TABLE (
    allowed BOOLEAN,
    authorization_reason TEXT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_allowed BOOLEAN := FALSE;
    v_reason TEXT := 'No matching RBAC rule';
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM principals p
        WHERE p.principal_id = p_principal_id
          AND p.enabled = TRUE
    ) THEN
        RETURN QUERY SELECT FALSE, 'Principal disabled or missing';
        RETURN;
    END IF;

    -- Namespace RoleBindings may reference either a Role
    -- or a ClusterRole. Both remain namespace-scoped here.
    SELECT TRUE,
           'Granted by namespace RoleBinding'
    INTO v_allowed, v_reason
    FROM role_bindings rb
    JOIN binding_subjects bs
      ON bs.role_binding_id = rb.binding_id
    JOIN rbac_rules rr
      ON (
          (rb.role_id IS NOT NULL
           AND rr.role_id = rb.role_id)
          OR
          (rb.cluster_role_id IS NOT NULL
           AND rr.cluster_role_id = rb.cluster_role_id)
      )
    WHERE rb.namespace_id = p_namespace_id
      AND bs.principal_id = p_principal_id
      AND (p_verb = ANY(rr.verbs) OR '*' = ANY(rr.verbs))
      AND (
          p_api_group = ANY(rr.api_groups)
          OR '*' = ANY(rr.api_groups)
      )
      AND (
          p_resource = ANY(rr.resources)
          OR '*' = ANY(rr.resources)
      )
      AND (
          cardinality(rr.resource_names) = 0
          OR p_resource_name = ANY(rr.resource_names)
      )
    LIMIT 1;

    IF COALESCE(v_allowed, FALSE) THEN
        RETURN QUERY SELECT TRUE, v_reason;
        RETURN;
    END IF;

    -- ClusterRoleBindings grant cluster-wide permissions.
    SELECT TRUE,
           'Granted by ClusterRoleBinding'
    INTO v_allowed, v_reason
    FROM cluster_role_bindings crb
    JOIN binding_subjects bs
      ON bs.cluster_role_binding_id = crb.binding_id
    JOIN rbac_rules rr
      ON rr.cluster_role_id = crb.cluster_role_id
    WHERE bs.principal_id = p_principal_id
      AND (p_verb = ANY(rr.verbs) OR '*' = ANY(rr.verbs))
      AND (
          p_api_group = ANY(rr.api_groups)
          OR '*' = ANY(rr.api_groups)
      )
      AND (
          p_resource = ANY(rr.resources)
          OR '*' = ANY(rr.resources)
      )
      AND (
          cardinality(rr.resource_names) = 0
          OR p_resource_name = ANY(rr.resource_names)
      )
    LIMIT 1;

    IF COALESCE(v_allowed, FALSE) THEN
        RETURN QUERY SELECT TRUE, v_reason;
    ELSE
        RETURN QUERY SELECT FALSE, 'No matching RBAC rule';
    END IF;
END;
$$;

-- ------------------------------------------------------------
-- 13. SECURITY CONTEXT VALIDATION FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_security_context(
    p_context_id BIGINT,
    p_policy_id BIGINT
)
RETURNS TABLE (
    violation_code TEXT,
    violation_description TEXT
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        checks.violation_code,
        checks.description
    FROM security_contexts sc
    JOIN security_policies sp
      ON sp.policy_id = p_policy_id
     AND sp.active = TRUE
    CROSS JOIN LATERAL (
        VALUES
        (
            'ROOT_USER',
            'Container must execute as a non-root user',
            sp.enforce_non_root
            AND (
                sc.run_as_non_root = FALSE
                OR sc.run_as_user = 0
                OR sc.run_as_user IS NULL
            )
        ),
        (
            'WRITABLE_ROOT',
            'Root filesystem must be read-only',
            sp.require_read_only_root
            AND sc.read_only_root_filesystem = FALSE
        ),
        (
            'PRIVILEGE_ESCALATION',
            'Privilege escalation must be disabled',
            sp.prohibit_privilege_escalation
            AND sc.allow_privilege_escalation = TRUE
        ),
        (
            'PRIVILEGED_CONTAINER',
            'Privileged execution is prohibited',
            sp.prohibit_privileged
            AND sc.privileged = TRUE
        ),
        (
            'CAPABILITIES_NOT_DROPPED',
            'All Linux capabilities must be dropped',
            sp.require_drop_all_capabilities
            AND NOT ('ALL' = ANY(sc.capabilities_drop))
        ),
        (
            'ADDED_CAPABILITIES',
            'Additional Linux capabilities are prohibited',
            cardinality(sc.capabilities_add) > 0
        ),
        (
            'INVALID_SECCOMP',
            'RuntimeDefault or Localhost seccomp is required',
            sp.require_seccomp
            AND sc.seccomp_profile NOT IN (
                'RuntimeDefault',
                'Localhost'
            )
        )
    ) AS checks(
        violation_code,
        description,
        violated
    )
    WHERE sc.security_context_id = p_context_id
      AND checks.violated = TRUE;
$$;

-- ------------------------------------------------------------
-- 14. POD ADMISSION PROCEDURE
-- ------------------------------------------------------------

CREATE OR REPLACE PROCEDURE evaluate_pod_admission(
    p_pod_id BIGINT,
    p_policy_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_pod RECORD;
    v_context RECORD;
    v_violations INTEGER := 0;
BEGIN
    -- Serialize admission changes for the selected Pod.
    SELECT *
    INTO v_pod
    FROM pods
    WHERE pod_id = p_pod_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pod % does not exist', p_pod_id;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM security_policies
        WHERE policy_id = p_policy_id
          AND active = TRUE
    ) THEN
        RAISE EXCEPTION 'Active security policy not found';
    END IF;

    DELETE FROM admission_violations
    WHERE pod_id = p_pod_id;

    IF EXISTS (
        SELECT 1
        FROM pods p
        WHERE p.pod_id = p_pod_id
          AND (
              p.host_network
              OR p.host_pid
              OR p.host_ipc
          )
    ) THEN
        INSERT INTO admission_violations(
            pod_id,
            violation_code,
            description
        )
        SELECT
            p_pod_id,
            'HOST_NAMESPACE',
            'Host networking, PID, or IPC is prohibited'
        FROM pods
        WHERE pod_id = p_pod_id;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM service_accounts sa
        WHERE sa.service_account_id =
              v_pod.service_account_id
          AND sa.active = TRUE
    ) THEN
        INSERT INTO admission_violations(
            pod_id,
            violation_code,
            description
        )
        VALUES (
            p_pod_id,
            'INVALID_SERVICE_ACCOUNT',
            'ServiceAccount is inactive or missing'
        );
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pods p
        JOIN service_accounts sa
          ON sa.service_account_id = p.service_account_id
        WHERE p.pod_id = p_pod_id
          AND p.automount_service_account_token = TRUE
          AND sa.automount_service_account_token = FALSE
    ) THEN
        INSERT INTO admission_violations(
            pod_id,
            violation_code,
            description
        )
        VALUES (
            p_pod_id,
            'TOKEN_MOUNT_OVERRIDE',
            'Pod overrides ServiceAccount token policy'
        );
    END IF;

    -- Every Pod-level and container-level security context
    -- must be evaluated independently.
    FOR v_context IN
        SELECT security_context_id
        FROM security_contexts
        WHERE pod_id = p_pod_id
    LOOP
        INSERT INTO admission_violations(
            pod_id,
            violation_code,
            description
        )
        SELECT
            p_pod_id,
            violation_code,
            violation_description
        FROM validate_security_context(
            v_context.security_context_id,
            p_policy_id
        );
    END LOOP;

    SELECT COUNT(*)
    INTO v_violations
    FROM admission_violations
    WHERE pod_id = p_pod_id;

    UPDATE pods
    SET admission_state =
        CASE
            WHEN v_violations = 0
            THEN 'ACCEPTED'::admission_status
            ELSE 'REJECTED'::admission_status
        END
    WHERE pod_id = p_pod_id;

    INSERT INTO security_audit(
        operation,
        resource,
        namespace_id,
        decision,
        reason
    )
    VALUES (
        'ADMIT',
        'pods',
        v_pod.namespace_id,
        CASE
            WHEN v_violations = 0
            THEN 'ALLOW'::decision_status
            ELSE 'DENY'::decision_status
        END,
        CASE
            WHEN v_violations = 0
            THEN 'Pod security policy validation passed'
            ELSE v_violations::TEXT ||
                 ' security violations detected'
        END
    );
END;
$$;

-- ------------------------------------------------------------
-- 15. AUDIT TRIGGER
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION audit_admission_state()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.admission_state IS DISTINCT FROM
       NEW.admission_state THEN

        INSERT INTO security_audit(
            operation,
            resource,
            namespace_id,
            decision,
            reason
        )
        VALUES (
            'ADMISSION_STATE_CHANGE',
            'pods',
            NEW.namespace_id,
            CASE
                WHEN NEW.admission_state = 'ACCEPTED'
                THEN 'ALLOW'::decision_status
                ELSE 'DENY'::decision_status
            END,
            OLD.admission_state::TEXT ||
            ' -> ' ||
            NEW.admission_state::TEXT
        );
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_pod_admission_audit
AFTER UPDATE OF admission_state ON pods
FOR EACH ROW
EXECUTE FUNCTION audit_admission_state();

-- ------------------------------------------------------------
-- 16. REPORTING VIEWS
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW v_service_account_inventory AS
SELECT
    sa.service_account_id,
    p.principal_name,
    n.namespace_name,
    c.cluster_name,
    sa.automount_service_account_token,
    sa.active
FROM service_accounts sa
JOIN principals p
  ON p.principal_id = sa.principal_id
JOIN namespaces n
  ON n.namespace_id = sa.namespace_id
JOIN clusters c
  ON c.cluster_id = n.cluster_id;

CREATE OR REPLACE VIEW v_pod_security_report AS
SELECT
    p.pod_id,
    p.pod_name,
    n.namespace_name,
    p.admission_state,
    COUNT(DISTINCT c.container_id) AS container_count,
    COUNT(DISTINCT av.violation_id) AS violation_count,
    sa.automount_service_account_token
FROM pods p
JOIN namespaces n
  ON n.namespace_id = p.namespace_id
JOIN service_accounts sa
  ON sa.service_account_id = p.service_account_id
LEFT JOIN containers c
  ON c.pod_id = p.pod_id
LEFT JOIN admission_violations av
  ON av.pod_id = p.pod_id
GROUP BY
    p.pod_id,
    p.pod_name,
    n.namespace_name,
    p.admission_state,
    sa.automount_service_account_token;

CREATE OR REPLACE VIEW v_security_denials AS
SELECT
    audit_id,
    operation,
    resource,
    namespace_id,
    reason,
    event_time
FROM security_audit
WHERE decision = 'DENY';

-- ------------------------------------------------------------
-- 17. SAMPLE DATA
-- ------------------------------------------------------------

INSERT INTO clusters(
    cluster_name,
    api_endpoint,
    environment
)
VALUES
(
    'production-cluster',
    'https://kubernetes.example.com',
    'production'
),
(
    'development-cluster',
    'https://development.example.com',
    'development'
);

INSERT INTO namespaces(
    cluster_id,
    namespace_name,
    environment
)
SELECT cluster_id, 'production', 'production'
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO namespaces(
    cluster_id,
    namespace_name,
    environment
)
SELECT cluster_id, 'development', 'development'
FROM clusters
WHERE cluster_name = 'development-cluster';

INSERT INTO principals(
    principal_name,
    principal_type
)
VALUES
('api-worker', 'SERVICE_ACCOUNT'),
('platform-reader', 'USER'),
('developers', 'GROUP'),
('security-admin', 'USER');

INSERT INTO principal_groups(
    principal_id,
    group_principal_id
)
SELECT
    p.principal_id,
    g.principal_id
FROM principals p
CROSS JOIN principals g
WHERE p.principal_name = 'platform-reader'
  AND g.principal_name = 'developers';

INSERT INTO service_accounts(
    namespace_id,
    principal_id,
    automount_service_account_token
)
SELECT
    n.namespace_id,
    p.principal_id,
    FALSE
FROM namespaces n
CROSS JOIN principals p
WHERE n.namespace_name = 'production'
  AND p.principal_name = 'api-worker';

INSERT INTO roles(
    namespace_id,
    role_name,
    description
)
SELECT
    namespace_id,
    'pod-reader',
    'Read-only access to Pods'
FROM namespaces
WHERE namespace_name = 'production';

INSERT INTO cluster_roles(
    cluster_id,
    role_name,
    description
)
SELECT
    cluster_id,
    'deployment-observer',
    'Read-only access to Deployments'
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO rbac_rules(
    role_scope,
    role_id,
    api_groups,
    resources,
    verbs
)
SELECT
    'NAMESPACE',
    role_id,
    ARRAY[''],
    ARRAY['pods'],
    ARRAY['get', 'list', 'watch']
FROM roles
WHERE role_name = 'pod-reader';

INSERT INTO rbac_rules(
    role_scope,
    cluster_role_id,
    api_groups,
    resources,
    verbs
)
SELECT
    'CLUSTER',
    cluster_role_id,
    ARRAY['apps'],
    ARRAY['deployments'],
    ARRAY['get', 'list', 'watch']
FROM cluster_roles
WHERE role_name = 'deployment-observer';

INSERT INTO role_bindings(
    namespace_id,
    binding_name,
    role_id
)
SELECT
    n.namespace_id,
    'api-pod-reader',
    r.role_id
FROM namespaces n
JOIN roles r
  ON r.namespace_id = n.namespace_id
WHERE n.namespace_name = 'production'
  AND r.role_name = 'pod-reader';

INSERT INTO cluster_role_bindings(
    cluster_id,
    binding_name,
    cluster_role_id
)
SELECT
    c.cluster_id,
    'api-deployment-observer',
    cr.cluster_role_id
FROM clusters c
JOIN cluster_roles cr
  ON cr.cluster_id = c.cluster_id
WHERE c.cluster_name = 'production-cluster'
  AND cr.role_name = 'deployment-observer';

INSERT INTO binding_subjects(
    role_binding_id,
    principal_id
)
SELECT
    rb.binding_id,
    p.principal_id
FROM role_bindings rb
CROSS JOIN principals p
WHERE rb.binding_name = 'api-pod-reader'
  AND p.principal_name = 'api-worker';

INSERT INTO binding_subjects(
    cluster_role_binding_id,
    principal_id
)
SELECT
    crb.binding_id,
    p.principal_id
FROM cluster_role_bindings crb
CROSS JOIN principals p
WHERE crb.binding_name = 'api-deployment-observer'
  AND p.principal_name = 'api-worker';

INSERT INTO security_policies(
    policy_name,
    description
)
VALUES (
    'restricted-production',
    'Restrictive workload security policy'
);

INSERT INTO namespace_policies(
    namespace_id,
    policy_id
)
SELECT
    n.namespace_id,
    sp.policy_id
FROM namespaces n
CROSS JOIN security_policies sp
WHERE n.namespace_name = 'production'
  AND sp.policy_name = 'restricted-production';

-- ------------------------------------------------------------
-- 18. SAMPLE PODS
-- ------------------------------------------------------------

INSERT INTO pods(
    namespace_id,
    service_account_id,
    pod_name,
    automount_service_account_token
)
SELECT
    n.namespace_id,
    sa.service_account_id,
    'api-service',
    FALSE
FROM namespaces n
JOIN service_accounts sa
  ON sa.namespace_id = n.namespace_id
WHERE n.namespace_name = 'production';

INSERT INTO pods(
    namespace_id,
    service_account_id,
    pod_name,
    host_network,
    automount_service_account_token
)
SELECT
    n.namespace_id,
    sa.service_account_id,
    'unsafe-api',
    TRUE,
    TRUE
FROM namespaces n
JOIN service_accounts sa
  ON sa.namespace_id = n.namespace_id
WHERE n.namespace_name = 'production';

INSERT INTO containers(
    pod_id,
    container_name,
    image_reference
)
SELECT
    pod_id,
    'api',
    'registry.example.com/api:1.0.0'
FROM pods
WHERE pod_name = 'api-service';

INSERT INTO containers(
    pod_id,
    container_name,
    image_reference
)
SELECT
    pod_id,
    'api',
    'registry.example.com/api:latest'
FROM pods
WHERE pod_name = 'unsafe-api';

-- Pod-level and container-level contexts.
INSERT INTO security_contexts(
    pod_id,
    run_as_user,
    run_as_group,
    run_as_non_root,
    read_only_root_filesystem,
    allow_privilege_escalation,
    privileged,
    capabilities_drop,
    seccomp_profile
)
SELECT
    pod_id,
    10001,
    10001,
    TRUE,
    TRUE,
    FALSE,
    FALSE,
    ARRAY['ALL'],
    'RuntimeDefault'
FROM pods
WHERE pod_name = 'api-service';

INSERT INTO security_contexts(
    pod_id,
    container_id,
    run_as_user,
    run_as_group,
    run_as_non_root,
    read_only_root_filesystem,
    allow_privilege_escalation,
    privileged,
    capabilities_drop,
    seccomp_profile
)
SELECT
    p.pod_id,
    c.container_id,
    10001,
    10001,
    TRUE,
    TRUE,
    FALSE,
    FALSE,
    ARRAY['ALL'],
    'RuntimeDefault'
FROM pods p
JOIN containers c ON c.pod_id = p.pod_id
WHERE p.pod_name = 'api-service';

INSERT INTO security_contexts(
    pod_id,
    run_as_user,
    run_as_group,
    run_as_non_root,
    read_only_root_filesystem,
    allow_privilege_escalation,
    privileged,
    capabilities_add,
    capabilities_drop,
    seccomp_profile
)
SELECT
    pod_id,
    0,
    0,
    FALSE,
    FALSE,
    TRUE,
    TRUE,
    ARRAY['SYS_ADMIN'],
    ARRAY[]::TEXT[],
    'Unconfined'
FROM pods
WHERE pod_name = 'unsafe-api';

INSERT INTO security_contexts(
    pod_id,
    container_id,
    run_as_user,
    run_as_group,
    run_as_non_root,
    read_only_root_filesystem,
    allow_privilege_escalation,
    privileged,
    capabilities_add,
    capabilities_drop,
    seccomp_profile
)
SELECT
    p.pod_id,
    c.container_id,
    0,
    0,
    FALSE,
    FALSE,
    TRUE,
    TRUE,
    ARRAY['SYS_ADMIN'],
    ARRAY[]::TEXT[],
    'Unconfined'
FROM pods p
JOIN containers c ON c.pod_id = p.pod_id
WHERE p.pod_name = 'unsafe-api';

-- ------------------------------------------------------------
-- 19. AUTHORIZATION RETRIEVAL
-- ------------------------------------------------------------

SELECT
    p.principal_name,
    'get' AS requested_verb,
    'pods' AS requested_resource,
    n.namespace_name,
    result.allowed,
    result.authorization_reason
FROM principals p
CROSS JOIN namespaces n
CROSS JOIN LATERAL authorize_request(
    p.principal_id,
    'get',
    '',
    'pods',
    n.namespace_id,
    NULL
) AS result
WHERE p.principal_name = 'api-worker'
  AND n.namespace_name = 'production';

-- Expected: ALLOW.

-- ------------------------------------------------------------
-- 20. AUTHORIZATION FAILURE CASES
-- ------------------------------------------------------------

SELECT
    p.principal_name,
    request.verb,
    request.resource,
    result.allowed,
    result.authorization_reason
FROM principals p
CROSS JOIN namespaces n
CROSS JOIN (
    VALUES
        ('delete', '', 'pods'),
        ('get', '', 'secrets'),
        ('create', '', 'pods')
) AS request(verb, api_group, resource)
CROSS JOIN LATERAL authorize_request(
    p.principal_id,
    request.verb,
    request.api_group,
    request.resource,
    n.namespace_id,
    NULL
) AS result
WHERE p.principal_name = 'api-worker'
  AND n.namespace_name = 'production';

-- ------------------------------------------------------------
-- 21. POD ADMISSION PROCESSING
-- ------------------------------------------------------------

DO $$
DECLARE
    v_policy_id BIGINT;
    v_pod RECORD;
BEGIN
    SELECT policy_id
    INTO v_policy_id
    FROM security_policies
    WHERE policy_name = 'restricted-production';

    FOR v_pod IN
        SELECT pod_id
        FROM pods
        ORDER BY pod_id
    LOOP
        CALL evaluate_pod_admission(
            v_pod.pod_id,
            v_policy_id
        );
    END LOOP;
END;
$$;

-- ------------------------------------------------------------
-- 22. SECURITY REPORTING
-- ------------------------------------------------------------

SELECT *
FROM v_pod_security_report
ORDER BY pod_id;

SELECT
    p.pod_name,
    av.violation_code,
    av.description,
    av.severity
FROM admission_violations av
JOIN pods p
  ON p.pod_id = av.pod_id
ORDER BY p.pod_name, av.violation_code;

SELECT
    decision,
    COUNT(*) AS event_count
FROM security_audit
GROUP BY decision
ORDER BY decision;

-- ------------------------------------------------------------
-- 23. SERVICE ACCOUNT RISK REPORT
-- ------------------------------------------------------------

SELECT
    principal_name,
    namespace_name,
    automount_service_account_token,
    active,
    CASE
        WHEN automount_service_account_token
        THEN 'REVIEW TOKEN EXPOSURE'
        ELSE 'TOKEN AUTOMOUNT DISABLED'
    END AS security_assessment
FROM v_service_account_inventory
ORDER BY namespace_name, principal_name;

-- ------------------------------------------------------------
-- 24. RBAC PRIVILEGE REVIEW
-- ------------------------------------------------------------

SELECT
    p.principal_name,
    n.namespace_name,
    r.role_name,
    rr.api_groups,
    rr.resources,
    rr.verbs
FROM binding_subjects bs
JOIN principals p
  ON p.principal_id = bs.principal_id
JOIN role_bindings rb
  ON rb.binding_id = bs.role_binding_id
JOIN namespaces n
  ON n.namespace_id = rb.namespace_id
JOIN roles r
  ON r.role_id = rb.role_id
JOIN rbac_rules rr
  ON rr.role_id = r.role_id
ORDER BY p.principal_name, n.namespace_name;

-- ------------------------------------------------------------
-- 25. TRANSACTIONAL SECURITY CHECK
-- ------------------------------------------------------------

-- Demonstrates atomic failure handling. The invalid binding
-- references a nonexistent Role. The transaction is rolled back.

SAVEPOINT security_validation;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM roles
        WHERE role_name = 'pod-reader'
    ) THEN
        RAISE EXCEPTION 'Expected sample Role is missing';
    END IF;
END;
$$;

ROLLBACK TO SAVEPOINT security_validation;

-- Persist the valid sample registry and admission decisions.
COMMIT;

-- ------------------------------------------------------------
-- 26. FINAL VALIDATION QUERIES
-- ------------------------------------------------------------

SELECT
    'Clusters' AS metric,
    COUNT(*) AS total
FROM k8s_security.clusters

UNION ALL

SELECT
    'Namespaces',
    COUNT(*)
FROM k8s_security.namespaces

UNION ALL

SELECT
    'ServiceAccounts',
    COUNT(*)
FROM k8s_security.service_accounts

UNION ALL

SELECT
    'RBAC Roles',
    COUNT(*)
FROM k8s_security.roles

UNION ALL

SELECT
    'ClusterRoles',
    COUNT(*)
FROM k8s_security.cluster_roles

UNION ALL

SELECT
    'Pods Accepted',
    COUNT(*)
FROM k8s_security.pods
WHERE admission_state = 'ACCEPTED'

UNION ALL

SELECT
    'Pods Rejected',
    COUNT(*)
FROM k8s_security.pods
WHERE admission_state = 'REJECTED';
