-- ============================================================
-- KUBERNETES PRODUCTION-STYLE ORCHESTRATION DATABASE
-- PostgreSQL 15+
--
-- Models:
-- Clusters, nodes, namespaces, quotas, deployments,
-- ReplicaSets, pods, container images, services,
-- service endpoints, events, health checks, releases,
-- scaling operations, and audit records.
--
-- The database is an orchestration inventory and audit model.
-- It is not a replacement for the Kubernetes API server,
-- etcd, scheduler, or controller manager.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s;

SET search_path TO k8s, public;

-- ------------------------------------------------------------
-- ENUM TYPES
-- ------------------------------------------------------------

CREATE TYPE node_status AS ENUM (
    'READY',
    'NOT_READY',
    'CORDONED',
    'DRAINING',
    'TERMINATED'
);

CREATE TYPE pod_phase AS ENUM (
    'PENDING',
    'RUNNING',
    'SUCCEEDED',
    'FAILED',
    'TERMINATING'
);

CREATE TYPE deployment_phase AS ENUM (
    'PENDING',
    'PROGRESSING',
    'AVAILABLE',
    'DEGRADED',
    'FAILED'
);

CREATE TYPE release_status AS ENUM (
    'CREATED',
    'RUNNING',
    'SUCCEEDED',
    'FAILED',
    'ROLLED_BACK'
);

CREATE TYPE health_status AS ENUM (
    'UNKNOWN',
    'HEALTHY',
    'UNHEALTHY'
);

CREATE TYPE event_severity AS ENUM (
    'INFO',
    'WARNING',
    'ERROR'
);

-- ------------------------------------------------------------
-- CLUSTERS
-- ------------------------------------------------------------

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(120) NOT NULL UNIQUE,
    environment VARCHAR(30) NOT NULL
        CHECK (
            environment IN (
                'development',
                'staging',
                'production'
            )
        ),
    region VARCHAR(80) NOT NULL,
    kubernetes_version VARCHAR(30) NOT NULL,
    api_endpoint TEXT NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ------------------------------------------------------------
-- WORKER NODES
-- ------------------------------------------------------------

CREATE TABLE nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    node_name VARCHAR(120) NOT NULL,
    status node_status NOT NULL DEFAULT 'READY',
    cpu_capacity_millicores INTEGER NOT NULL
        CHECK (cpu_capacity_millicores > 0),
    memory_capacity_mib INTEGER NOT NULL
        CHECK (memory_capacity_mib > 0),
    cpu_allocatable_millicores INTEGER NOT NULL
        CHECK (
            cpu_allocatable_millicores >= 0
            AND cpu_allocatable_millicores <= cpu_capacity_millicores
        ),
    memory_allocatable_mib INTEGER NOT NULL
        CHECK (
            memory_allocatable_mib >= 0
            AND memory_allocatable_mib <= memory_capacity_mib
        ),
    availability_zone VARCHAR(80),
    labels JSONB NOT NULL DEFAULT '{}'::JSONB,
    last_heartbeat TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(cluster_id, node_name)
);

CREATE INDEX idx_nodes_cluster_status
ON nodes(cluster_id, status);

-- ------------------------------------------------------------
-- NAMESPACES AND RESOURCE QUOTAS
-- ------------------------------------------------------------

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    namespace_name VARCHAR(120) NOT NULL,
    environment VARCHAR(30) NOT NULL,
    cpu_quota_millicores INTEGER NOT NULL
        CHECK (cpu_quota_millicores > 0),
    memory_quota_mib INTEGER NOT NULL
        CHECK (memory_quota_mib > 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(cluster_id, namespace_name),
    UNIQUE(namespace_id, cluster_id)
);

CREATE INDEX idx_namespaces_cluster
ON namespaces(cluster_id, namespace_name);

-- ------------------------------------------------------------
-- APPLICATION CONTAINER IMAGES
-- ------------------------------------------------------------

CREATE TABLE container_images (
    image_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    registry VARCHAR(255) NOT NULL,
    repository VARCHAR(255) NOT NULL,
    tag VARCHAR(120),
    digest VARCHAR(100),
    verified BOOLEAN NOT NULL DEFAULT FALSE,
    scan_status VARCHAR(30) NOT NULL DEFAULT 'PENDING'
        CHECK (
            scan_status IN (
                'PENDING',
                'PASSED',
                'FAILED'
            )
        ),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (
        tag IS NOT NULL OR digest IS NOT NULL
    ),
    CHECK (
        digest IS NULL OR digest ~ '^sha256:[a-f0-9]{64}$'
    ),
    UNIQUE(registry, repository, tag, digest)
);

-- ------------------------------------------------------------
-- DEPLOYMENTS
-- ------------------------------------------------------------

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    deployment_name VARCHAR(150) NOT NULL,
    desired_replicas INTEGER NOT NULL DEFAULT 1
        CHECK (desired_replicas > 0),
    available_replicas INTEGER NOT NULL DEFAULT 0
        CHECK (available_replicas >= 0),
    cpu_request_millicores INTEGER NOT NULL
        CHECK (cpu_request_millicores > 0),
    memory_request_mib INTEGER NOT NULL
        CHECK (memory_request_mib > 0),
    max_surge INTEGER NOT NULL DEFAULT 1
        CHECK (max_surge >= 0),
    max_unavailable INTEGER NOT NULL DEFAULT 0
        CHECK (max_unavailable >= 0),
    revision INTEGER NOT NULL DEFAULT 1
        CHECK (revision > 0),
    phase deployment_phase NOT NULL DEFAULT 'PENDING',
    selector JSONB NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(namespace_id, deployment_name),
    UNIQUE(deployment_id, namespace_id),
    CHECK (max_surge + max_unavailable > 0),
    CHECK (available_replicas <= desired_replicas)
);

CREATE INDEX idx_deployments_namespace_phase
ON deployments(namespace_id, phase);

-- ------------------------------------------------------------
-- DEPLOYMENT REVISIONS
-- ------------------------------------------------------------

CREATE TABLE deployment_revisions (
    revision_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),
    revision_number INTEGER NOT NULL CHECK (revision_number > 0),
    image_id BIGINT NOT NULL REFERENCES container_images(image_id),
    desired_replicas INTEGER NOT NULL CHECK (desired_replicas > 0),
    configuration JSONB NOT NULL DEFAULT '{}'::JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(deployment_id, revision_number)
);

CREATE INDEX idx_deployment_revisions_history
ON deployment_revisions(deployment_id, revision_number DESC);

-- ------------------------------------------------------------
-- REPLICASETS
-- ------------------------------------------------------------

CREATE TABLE replicasets (
    replicaset_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),
    revision_id BIGINT NOT NULL
        REFERENCES deployment_revisions(revision_id),
    replica_count INTEGER NOT NULL CHECK (replica_count >= 0),
    ready_replicas INTEGER NOT NULL DEFAULT 0
        CHECK (ready_replicas >= 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(deployment_id, revision_id),
    CHECK (ready_replicas <= replica_count)
);

-- ------------------------------------------------------------
-- PODS
-- ------------------------------------------------------------

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    deployment_id BIGINT NOT NULL,
    replicaset_id BIGINT NOT NULL REFERENCES replicasets(replicaset_id),
    node_id BIGINT REFERENCES nodes(node_id),
    pod_name VARCHAR(180) NOT NULL UNIQUE,
    phase pod_phase NOT NULL DEFAULT 'PENDING',
    cpu_request_millicores INTEGER NOT NULL
        CHECK (cpu_request_millicores > 0),
    memory_request_mib INTEGER NOT NULL
        CHECK (memory_request_mib > 0),
    restart_count INTEGER NOT NULL DEFAULT 0
        CHECK (restart_count >= 0),
    ready BOOLEAN NOT NULL DEFAULT FALSE,
    labels JSONB NOT NULL DEFAULT '{}'::JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    started_at TIMESTAMPTZ,
    UNIQUE(pod_id, namespace_id),
    FOREIGN KEY(deployment_id, namespace_id)
        REFERENCES deployments(deployment_id, namespace_id),
    CHECK (
        NOT ready OR phase = 'RUNNING'
    ),
    CHECK (
        phase <> 'RUNNING' OR node_id IS NOT NULL
    )
);

CREATE INDEX idx_pods_deployment_phase
ON pods(deployment_id, phase);

CREATE INDEX idx_pods_node_phase
ON pods(node_id, phase);

CREATE INDEX idx_pods_namespace_ready
ON pods(namespace_id, ready);

CREATE INDEX idx_pods_labels
ON pods USING GIN(labels);

-- ------------------------------------------------------------
-- SERVICES
-- ------------------------------------------------------------

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    service_name VARCHAR(150) NOT NULL,
    service_type VARCHAR(30) NOT NULL DEFAULT 'ClusterIP'
        CHECK (
            service_type IN (
                'ClusterIP',
                'NodePort',
                'LoadBalancer',
                'ExternalName'
            )
        ),
    selector JSONB NOT NULL,
    service_port INTEGER NOT NULL
        CHECK (service_port BETWEEN 1 AND 65535),
    target_port INTEGER NOT NULL
        CHECK (target_port BETWEEN 1 AND 65535),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(namespace_id, service_name)
);

CREATE INDEX idx_services_namespace
ON services(namespace_id);

-- ------------------------------------------------------------
-- SERVICE ENDPOINT SNAPSHOTS
-- ------------------------------------------------------------

CREATE TABLE service_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_id BIGINT NOT NULL REFERENCES services(service_id),
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id),
    ready BOOLEAN NOT NULL DEFAULT FALSE,
    observed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(service_id, pod_id)
);

CREATE INDEX idx_service_endpoints_ready
ON service_endpoints(service_id, ready);

-- ------------------------------------------------------------
-- HEALTH CHECK HISTORY
-- ------------------------------------------------------------

CREATE TABLE health_checks (
    health_check_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id),
    check_type VARCHAR(20) NOT NULL
        CHECK (
            check_type IN (
                'LIVENESS',
                'READINESS',
                'STARTUP'
            )
        ),
    status health_status NOT NULL,
    response_time_ms INTEGER
        CHECK (
            response_time_ms IS NULL OR response_time_ms >= 0
        ),
    failure_reason TEXT,
    checked_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_health_checks_pod_time
ON health_checks(pod_id, checked_at DESC);

-- ------------------------------------------------------------
-- RELEASE OPERATIONS
-- ------------------------------------------------------------

CREATE TABLE releases (
    release_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id),
    source_revision_id BIGINT
        REFERENCES deployment_revisions(revision_id),
    target_revision_id BIGINT NOT NULL
        REFERENCES deployment_revisions(revision_id),
    status release_status NOT NULL DEFAULT 'CREATED',
    initiated_by VARCHAR(150) NOT NULL,
    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,
    error_message TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (
        completed_at IS NULL OR started_at IS NOT NULL
    )
);

CREATE INDEX idx_releases_deployment_time
ON releases(deployment_id, created_at DESC);

-- ------------------------------------------------------------
-- CLUSTER EVENTS
-- ------------------------------------------------------------

CREATE TABLE cluster_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    namespace_id BIGINT REFERENCES namespaces(namespace_id),
    pod_id BIGINT REFERENCES pods(pod_id),
    node_id BIGINT REFERENCES nodes(node_id),
    event_type VARCHAR(100) NOT NULL,
    severity event_severity NOT NULL DEFAULT 'INFO',
    message TEXT NOT NULL,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_cluster_events_time
ON cluster_events(cluster_id, occurred_at DESC);

CREATE INDEX idx_cluster_events_severity
ON cluster_events(severity, occurred_at DESC);

-- ------------------------------------------------------------
-- AUDIT LOG
-- ------------------------------------------------------------

CREATE TABLE audit_logs (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    actor VARCHAR(150) NOT NULL,
    action VARCHAR(100) NOT NULL,
    resource_type VARCHAR(80) NOT NULL,
    resource_id BIGINT,
    old_values JSONB,
    new_values JSONB,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_audit_resource
ON audit_logs(resource_type, resource_id, occurred_at DESC);

-- ------------------------------------------------------------
-- RESOURCE ACCOUNTING FUNCTION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION namespace_resource_usage(
    p_namespace_id BIGINT
)
RETURNS TABLE (
    used_cpu_millicores BIGINT,
    used_memory_mib BIGINT,
    running_pods BIGINT
)
LANGUAGE SQL
STABLE
AS $$
    SELECT
        COALESCE(SUM(cpu_request_millicores), 0),
        COALESCE(SUM(memory_request_mib), 0),
        COUNT(*)
    FROM pods
    WHERE namespace_id = p_namespace_id
      AND phase IN ('PENDING', 'RUNNING');
$$;

-- ------------------------------------------------------------
-- NAMESPACE ADMISSION TRIGGER
--
-- Locks the namespace row to serialize quota checks.
-- This protects concurrent pod admissions from exceeding
-- the namespace's resource quota.
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION enforce_namespace_quota()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_cpu_quota INTEGER;
    v_memory_quota INTEGER;
    v_used_cpu BIGINT;
    v_used_memory BIGINT;
BEGIN
    IF NEW.phase NOT IN ('PENDING', 'RUNNING') THEN
        RETURN NEW;
    END IF;

    SELECT cpu_quota_millicores, memory_quota_mib
    INTO v_cpu_quota, v_memory_quota
    FROM namespaces
    WHERE namespace_id = NEW.namespace_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Namespace % does not exist',
            NEW.namespace_id;
    END IF;

    SELECT
        COALESCE(SUM(cpu_request_millicores), 0),
        COALESCE(SUM(memory_request_mib), 0)
    INTO v_used_cpu, v_used_memory
    FROM pods
    WHERE namespace_id = NEW.namespace_id
      AND phase IN ('PENDING', 'RUNNING')
      AND (
          TG_OP = 'INSERT'
          OR pod_id <> NEW.pod_id
      );

    IF v_used_cpu + NEW.cpu_request_millicores > v_cpu_quota THEN
        RAISE EXCEPTION
            'CPU quota exceeded: used %, requested %, quota %',
            v_used_cpu,
            NEW.cpu_request_millicores,
            v_cpu_quota;
    END IF;

    IF v_used_memory + NEW.memory_request_mib > v_memory_quota THEN
        RAISE EXCEPTION
            'Memory quota exceeded: used %, requested %, quota %',
            v_used_memory,
            NEW.memory_request_mib,
            v_memory_quota;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_namespace_quota
BEFORE INSERT OR UPDATE OF
    namespace_id,
    phase,
    cpu_request_millicores,
    memory_request_mib
ON pods
FOR EACH ROW
EXECUTE FUNCTION enforce_namespace_quota();

-- ------------------------------------------------------------
-- POD STATE TRANSITION VALIDATION
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION validate_pod_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF OLD.phase = 'SUCCEEDED'
           AND NEW.phase <> 'SUCCEEDED' THEN
            RAISE EXCEPTION
                'Succeeded pods cannot transition to another phase';
        END IF;

        IF OLD.phase = 'TERMINATING'
           AND NEW.phase NOT IN ('TERMINATING', 'FAILED') THEN
            RAISE EXCEPTION
                'Invalid transition from TERMINATING';
        END IF;

        IF OLD.phase = 'FAILED'
           AND NEW.phase NOT IN ('FAILED', 'TERMINATING') THEN
            RAISE EXCEPTION
                'Failed pod requires replacement, not direct restart';
        END IF;
    END IF;

    IF NEW.ready AND NEW.phase <> 'RUNNING' THEN
        RAISE EXCEPTION
            'Only running pods can be ready';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_pod_state
BEFORE UPDATE ON pods
FOR EACH ROW
EXECUTE FUNCTION validate_pod_transition();

-- ------------------------------------------------------------
-- AUDIT DEPLOYMENT CHANGES
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION audit_deployment_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        INSERT INTO audit_logs (
            actor,
            action,
            resource_type,
            resource_id,
            old_values,
            new_values
        )
        VALUES (
            CURRENT_USER,
            'DEPLOYMENT_UPDATED',
            'DEPLOYMENT',
            NEW.deployment_id,
            to_jsonb(OLD),
            to_jsonb(NEW)
        );

        NEW.updated_at = NOW();
        RETURN NEW;
    END IF;

    INSERT INTO audit_logs (
        actor,
        action,
        resource_type,
        resource_id,
        new_values
    )
    VALUES (
        CURRENT_USER,
        'DEPLOYMENT_CREATED',
        'DEPLOYMENT',
        NEW.deployment_id,
        to_jsonb(NEW)
    );

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_deployment_audit
AFTER INSERT OR UPDATE ON deployments
FOR EACH ROW
EXECUTE FUNCTION audit_deployment_changes();

-- ------------------------------------------------------------
-- DEPLOYMENT ELIGIBILITY VIEW
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW deployment_health AS
SELECT
    d.deployment_id,
    d.deployment_name,
    n.namespace_name,
    d.desired_replicas,
    d.available_replicas,
    COUNT(p.pod_id) FILTER (
        WHERE p.phase = 'RUNNING'
    ) AS running_pods,
    COUNT(p.pod_id) FILTER (
        WHERE p.ready = TRUE
    ) AS ready_pods,
    COUNT(p.pod_id) FILTER (
        WHERE p.phase = 'FAILED'
    ) AS failed_pods,
    d.phase,
    CASE
        WHEN COUNT(p.pod_id) FILTER (
            WHERE p.ready = TRUE
        ) >= d.desired_replicas
        THEN TRUE
        ELSE FALSE
    END AS replicas_satisfied
FROM deployments d
JOIN namespaces n
    ON n.namespace_id = d.namespace_id
LEFT JOIN pods p
    ON p.deployment_id = d.deployment_id
GROUP BY
    d.deployment_id,
    d.deployment_name,
    n.namespace_name,
    d.desired_replicas,
    d.available_replicas,
    d.phase;

-- ------------------------------------------------------------
-- SERVICE DISCOVERY VIEW
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW ready_service_endpoints AS
SELECT
    s.service_id,
    s.service_name,
    n.namespace_name,
    p.pod_name,
    nd.node_name,
    s.service_port,
    s.target_port
FROM services s
JOIN namespaces n
    ON n.namespace_id = s.namespace_id
JOIN pods p
    ON p.namespace_id = s.namespace_id
JOIN nodes nd
    ON nd.node_id = p.node_id
WHERE p.phase = 'RUNNING'
  AND p.ready = TRUE
  AND NOT EXISTS (
      SELECT 1
      FROM jsonb_each_text(s.selector) selector
      WHERE p.labels ->> selector.key IS DISTINCT FROM selector.value
  );

-- ------------------------------------------------------------
-- QUOTA REPORT
-- ------------------------------------------------------------

CREATE OR REPLACE VIEW namespace_quota_report AS
SELECT
    n.namespace_id,
    n.namespace_name,
    n.cpu_quota_millicores,
    n.memory_quota_mib,
    COALESCE(SUM(p.cpu_request_millicores) FILTER (
        WHERE p.phase IN ('PENDING', 'RUNNING')
    ), 0) AS used_cpu_millicores,
    COALESCE(SUM(p.memory_request_mib) FILTER (
        WHERE p.phase IN ('PENDING', 'RUNNING')
    ), 0) AS used_memory_mib,
    COUNT(p.pod_id) FILTER (
        WHERE p.phase = 'RUNNING'
    ) AS running_pods
FROM namespaces n
LEFT JOIN pods p
    ON p.namespace_id = n.namespace_id
GROUP BY
    n.namespace_id,
    n.namespace_name,
    n.cpu_quota_millicores,
    n.memory_quota_mib;

-- ------------------------------------------------------------
-- FUNCTION: REGISTER A RELEASE
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION register_release(
    p_deployment_id BIGINT,
    p_target_revision_id BIGINT,
    p_actor VARCHAR
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_source_revision BIGINT;
    v_release_id BIGINT;
BEGIN
    IF p_actor IS NULL OR LENGTH(TRIM(p_actor)) = 0 THEN
        RAISE EXCEPTION 'Release actor is required';
    END IF;

    PERFORM 1
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Deployment not found';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM deployment_revisions
        WHERE revision_id = p_target_revision_id
          AND deployment_id = p_deployment_id
    ) THEN
        RAISE EXCEPTION
            'Target revision does not belong to deployment';
    END IF;

    SELECT revision_id
    INTO v_source_revision
    FROM deployment_revisions
    WHERE deployment_id = p_deployment_id
    ORDER BY revision_number DESC
    LIMIT 1;

    INSERT INTO releases (
        deployment_id,
        source_revision_id,
        target_revision_id,
        status,
        initiated_by
    )
    VALUES (
        p_deployment_id,
        v_source_revision,
        p_target_revision_id,
        'CREATED',
        p_actor
    )
    RETURNING release_id INTO v_release_id;

    RETURN v_release_id;
END;
$$;

-- ------------------------------------------------------------
-- FUNCTION: DETERMINE DEPLOYMENT ELIGIBILITY
-- ------------------------------------------------------------

CREATE OR REPLACE FUNCTION deployment_is_eligible(
    p_deployment_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
AS $$
    SELECT
        d.available_replicas >= d.desired_replicas
        AND d.phase = 'AVAILABLE'
        AND NOT EXISTS (
            SELECT 1
            FROM pods p
            WHERE p.deployment_id = d.deployment_id
              AND p.phase = 'RUNNING'
              AND (
                  p.node_id IS NULL
                  OR NOT EXISTS (
                      SELECT 1
                      FROM nodes nd
                      WHERE nd.node_id = p.node_id
                        AND nd.status = 'READY'
                  )
              )
        )
    FROM deployments d
    WHERE d.deployment_id = p_deployment_id;
$$;

-- ------------------------------------------------------------
-- SAMPLE PRODUCTION CLUSTER
-- ------------------------------------------------------------

INSERT INTO clusters (
    cluster_name,
    environment,
    region,
    kubernetes_version,
    api_endpoint
)
VALUES (
    'production-cluster',
    'production',
    'ap-south-1',
    '1.32.0',
    'https://kubernetes.example.internal'
);

INSERT INTO nodes (
    cluster_id,
    node_name,
    status,
    cpu_capacity_millicores,
    memory_capacity_mib,
    cpu_allocatable_millicores,
    memory_allocatable_mib,
    availability_zone,
    labels,
    last_heartbeat
)
SELECT
    cluster_id,
    node_name,
    'READY',
    cpu,
    memory,
    cpu,
    memory,
    zone,
    labels,
    NOW()
FROM clusters
CROSS JOIN (
    VALUES
        (
            'worker-01',
            4000,
            8192,
            'ap-south-1a',
            '{"role":"worker","tier":"general"}'::JSONB
        ),
        (
            'worker-02',
            4000,
            8192,
            'ap-south-1b',
            '{"role":"worker","tier":"general"}'::JSONB
        ),
        (
            'worker-03',
            8000,
            16384,
            'ap-south-1c',
            '{"role":"worker","tier":"compute"}'::JSONB
        )
) AS inventory(node_name, cpu, memory, zone, labels)
WHERE cluster_name = 'production-cluster';

INSERT INTO namespaces (
    cluster_id,
    namespace_name,
    environment,
    cpu_quota_millicores,
    memory_quota_mib
)
SELECT
    cluster_id,
    'production',
    'production',
    12000,
    30000
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO container_images (
    registry,
    repository,
    tag,
    verified,
    scan_status
)
VALUES
(
    'registry.example.com',
    'payment-api',
    '1.0.0',
    TRUE,
    'PASSED'
),
(
    'registry.example.com',
    'payment-api',
    '2.0.0',
    TRUE,
    'PASSED'
),
(
    'registry.example.com',
    'payment-api',
    '3.0.0',
    FALSE,
    'PENDING'
);

-- ------------------------------------------------------------
-- CREATE INITIAL DEPLOYMENT AND REVISION
-- ------------------------------------------------------------

INSERT INTO deployments (
    namespace_id,
    deployment_name,
    desired_replicas,
    available_replicas,
    cpu_request_millicores,
    memory_request_mib,
    max_surge,
    max_unavailable,
    revision,
    phase,
    selector
)
SELECT
    namespace_id,
    'payment-api',
    3,
    3,
    500,
    512,
    1,
    0,
    1,
    'AVAILABLE',
    '{"app":"payment-api"}'::JSONB
FROM namespaces
WHERE namespace_name = 'production';

INSERT INTO deployment_revisions (
    deployment_id,
    revision_number,
    image_id,
    desired_replicas,
    configuration
)
SELECT
    d.deployment_id,
    1,
    i.image_id,
    3,
    '{"port":8080,"strategy":"RollingUpdate"}'::JSONB
FROM deployments d
CROSS JOIN container_images i
WHERE d.deployment_name = 'payment-api'
  AND i.repository = 'payment-api'
  AND i.tag = '1.0.0';

INSERT INTO replicasets (
    deployment_id,
    revision_id,
    replica_count,
    ready_replicas
)
SELECT
    deployment_id,
    revision_id,
    3,
    3
FROM deployment_revisions
WHERE revision_number = 1;

-- ------------------------------------------------------------
-- CREATE THREE RUNNING PODS
-- ------------------------------------------------------------

INSERT INTO pods (
    namespace_id,
    deployment_id,
    replicaset_id,
    node_id,
    pod_name,
    phase,
    cpu_request_millicores,
    memory_request_mib,
    ready,
    labels,
    started_at
)
SELECT
    ns.namespace_id,
    d.deployment_id,
    rs.replicaset_id,
    nd.node_id,
    pod.pod_name,
    'RUNNING',
    500,
    512,
    TRUE,
    '{"app":"payment-api","tier":"backend","revision":"1"}'::JSONB,
    NOW()
FROM namespaces ns
JOIN deployments d
    ON d.namespace_id = ns.namespace_id
JOIN replicasets rs
    ON rs.deployment_id = d.deployment_id
JOIN (
    VALUES
        ('payment-api-1', 'worker-01'),
        ('payment-api-2', 'worker-02'),
        ('payment-api-3', 'worker-03')
) AS pod(pod_name, node_name)
    ON TRUE
JOIN clusters c
    ON c.cluster_id = ns.cluster_id
JOIN nodes nd
    ON nd.cluster_id = c.cluster_id
   AND nd.node_name = pod.node_name
WHERE ns.namespace_name = 'production'
  AND d.deployment_name = 'payment-api';

-- ------------------------------------------------------------
-- SERVICE CONFIGURATION
-- ------------------------------------------------------------

INSERT INTO services (
    namespace_id,
    service_name,
    service_type,
    selector,
    service_port,
    target_port
)
SELECT
    namespace_id,
    'payment-service',
    'ClusterIP',
    '{"app":"payment-api"}'::JSONB,
    80,
    8080
FROM namespaces
WHERE namespace_name = 'production';

-- ------------------------------------------------------------
-- SAMPLE HEALTH CHECKS
-- ------------------------------------------------------------

INSERT INTO health_checks (
    pod_id,
    check_type,
    status,
    response_time_ms
)
SELECT
    pod_id,
    check_type,
    'HEALTHY',
    response_time
FROM pods
CROSS JOIN (
    VALUES
        ('READINESS', 12),
        ('LIVENESS', 8),
        ('STARTUP', 15)
) AS checks(check_type, response_time)
WHERE pod_name LIKE 'payment-api-%';

-- ------------------------------------------------------------
-- SAMPLE CLUSTER EVENTS
-- ------------------------------------------------------------

INSERT INTO cluster_events (
    cluster_id,
    namespace_id,
    event_type,
    severity,
    message
)
SELECT
    c.cluster_id,
    n.namespace_id,
    'DeploymentAvailable',
    'INFO',
    'Payment API reached three available replicas'
FROM clusters c
JOIN namespaces n
    ON n.cluster_id = c.cluster_id
WHERE c.cluster_name = 'production-cluster';

-- ------------------------------------------------------------
-- SAMPLE RELEASE RECORD
-- ------------------------------------------------------------

INSERT INTO deployment_revisions (
    deployment_id,
    revision_number,
    image_id,
    desired_replicas,
    configuration
)
SELECT
    d.deployment_id,
    2,
    i.image_id,
    3,
    '{"port":8080,"strategy":"RollingUpdate"}'::JSONB
FROM deployments d
CROSS JOIN container_images i
WHERE d.deployment_name = 'payment-api'
  AND i.repository = 'payment-api'
  AND i.tag = '2.0.0';

SELECT register_release(
    d.deployment_id,
    r.revision_id,
    'release-manager'
)
FROM deployments d
JOIN deployment_revisions r
    ON r.deployment_id = d.deployment_id
WHERE d.deployment_name = 'payment-api'
  AND r.revision_number = 2;

-- ------------------------------------------------------------
-- QUERY 1: CLUSTER INVENTORY
-- ------------------------------------------------------------

SELECT
    c.cluster_name,
    c.environment,
    c.region,
    c.kubernetes_version,
    COUNT(n.node_id) AS total_nodes,
    COUNT(n.node_id) FILTER (
        WHERE n.status = 'READY'
    ) AS ready_nodes
FROM clusters c
LEFT JOIN nodes n
    ON n.cluster_id = c.cluster_id
GROUP BY
    c.cluster_id,
    c.cluster_name,
    c.environment,
    c.region,
    c.kubernetes_version;

-- ------------------------------------------------------------
-- QUERY 2: DEPLOYMENT HEALTH
-- ------------------------------------------------------------

SELECT *
FROM deployment_health
ORDER BY namespace_name, deployment_name;

-- ------------------------------------------------------------
-- QUERY 3: NAMESPACE QUOTA UTILIZATION
-- ------------------------------------------------------------

SELECT
    namespace_name,
    used_cpu_millicores,
    cpu_quota_millicores,
    ROUND(
        100.0 * used_cpu_millicores /
        cpu_quota_millicores,
        2
    ) AS cpu_utilization_percent,
    used_memory_mib,
    memory_quota_mib,
    ROUND(
        100.0 * used_memory_mib /
        memory_quota_mib,
        2
    ) AS memory_utilization_percent,
    running_pods
FROM namespace_quota_report;

-- ------------------------------------------------------------
-- QUERY 4: SERVICE ENDPOINT DISCOVERY
-- ------------------------------------------------------------

SELECT *
FROM ready_service_endpoints
ORDER BY namespace_name, service_name, pod_name;

-- ------------------------------------------------------------
-- QUERY 5: NODE RESOURCE UTILIZATION
-- ------------------------------------------------------------

SELECT
    node_name,
    status,
    cpu_capacity_millicores,
    cpu_allocatable_millicores,
    cpu_capacity_millicores -
        cpu_allocatable_millicores AS allocated_cpu,
    memory_capacity_mib,
    memory_allocatable_mib,
    memory_capacity_mib -
        memory_allocatable_mib AS allocated_memory
FROM nodes
ORDER BY node_name;

-- ------------------------------------------------------------
-- QUERY 6: LATEST HEALTH CHECK PER POD
-- ------------------------------------------------------------

WITH ranked_checks AS (
    SELECT
        hc.*,
        ROW_NUMBER() OVER (
            PARTITION BY hc.pod_id, hc.check_type
            ORDER BY hc.checked_at DESC
        ) AS rank_number
    FROM health_checks hc
)
SELECT
    p.pod_name,
    rc.check_type,
    rc.status,
    rc.response_time_ms,
    rc.checked_at
FROM ranked_checks rc
JOIN pods p
    ON p.pod_id = rc.pod_id
WHERE rc.rank_number = 1
ORDER BY p.pod_name, rc.check_type;

-- ------------------------------------------------------------
-- QUERY 7: DEPLOYMENT ELIGIBILITY
-- ------------------------------------------------------------

SELECT
    deployment_id,
    deployment_name,
    deployment_is_eligible(deployment_id) AS eligible_for_completion
FROM deployments;

-- ------------------------------------------------------------
-- QUERY 8: RELEASE HISTORY
-- ------------------------------------------------------------

SELECT
    r.release_id,
    d.deployment_name,
    r.status,
    r.initiated_by,
    source.revision_number AS source_revision,
    target.revision_number AS target_revision,
    r.created_at
FROM releases r
JOIN deployments d
    ON d.deployment_id = r.deployment_id
LEFT JOIN deployment_revisions source
    ON source.revision_id = r.source_revision_id
JOIN deployment_revisions target
    ON target.revision_id = r.target_revision_id
ORDER BY r.created_at DESC;

-- ------------------------------------------------------------
-- QUERY 9: FAILURE EVENTS
-- ------------------------------------------------------------

SELECT
    event_type,
    severity,
    message,
    occurred_at
FROM cluster_events
WHERE severity IN ('WARNING', 'ERROR')
ORDER BY occurred_at DESC;

-- ------------------------------------------------------------
-- QUERY 10: RESOURCE-INTENSIVE DEPLOYMENTS
-- ------------------------------------------------------------

SELECT
    d.deployment_name,
    n.namespace_name,
    d.desired_replicas,
    d.cpu_request_millicores * d.desired_replicas
        AS total_requested_cpu,
    d.memory_request_mib * d.desired_replicas
        AS total_requested_memory
FROM deployments d
JOIN namespaces n
    ON n.namespace_id = d.namespace_id
ORDER BY total_requested_memory DESC;

-- ------------------------------------------------------------
-- DEMONSTRATE FAILED ADMISSION
--
-- The exception is captured inside a savepoint so that the
-- remainder of the SQL transaction remains usable.
-- ------------------------------------------------------------

SAVEPOINT quota_test;

DO $$
DECLARE
    v_namespace BIGINT;
    v_deployment BIGINT;
    v_replicaset BIGINT;
    v_node BIGINT;
BEGIN
    SELECT namespace_id
    INTO v_namespace
    FROM namespaces
    WHERE namespace_name = 'production';

    SELECT deployment_id
    INTO v_deployment
    FROM deployments
    WHERE deployment_name = 'payment-api';

    SELECT replicaset_id
    INTO v_replicaset
    FROM replicasets
    WHERE deployment_id = v_deployment
    LIMIT 1;

    SELECT node_id
    INTO v_node
    FROM nodes
    WHERE node_name = 'worker-01';

    BEGIN
        INSERT INTO pods (
            namespace_id,
            deployment_id,
            replicaset_id,
            node_id,
            pod_name,
            phase,
            cpu_request_millicores,
            memory_request_mib,
            ready,
            labels
        )
        VALUES (
            v_namespace,
            v_deployment,
            v_replicaset,
            v_node,
            'quota-failure-test',
            'RUNNING',
            11000,
            1000,
            TRUE,
            '{"app":"quota-test"}'::JSONB
        );

        RAISE NOTICE 'Unexpected admission success';

    EXCEPTION
        WHEN OTHERS THEN
            RAISE NOTICE 'Expected admission failure: %',
                SQLERRM;
    END;
END;
$$;

RELEASE SAVEPOINT quota_test;

-- ------------------------------------------------------------
-- TRANSACTIONAL RELEASE STATE CHANGE
-- ------------------------------------------------------------

SAVEPOINT release_test;

UPDATE releases
SET
    status = 'RUNNING',
    started_at = NOW()
WHERE release_id = (
    SELECT release_id
    FROM releases
    ORDER BY release_id DESC
    LIMIT 1
)
AND status = 'CREATED';

UPDATE releases
SET
    status = 'SUCCEEDED',
    completed_at = NOW()
WHERE release_id = (
    SELECT release_id
    FROM releases
    ORDER BY release_id DESC
    LIMIT 1
)
AND status = 'RUNNING';

RELEASE SAVEPOINT release_test;

-- ------------------------------------------------------------
-- FINAL AUDIT REPORT
-- ------------------------------------------------------------

SELECT
    actor,
    action,
    resource_type,
    resource_id,
    occurred_at
FROM audit_logs
ORDER BY occurred_at DESC;

COMMIT;
