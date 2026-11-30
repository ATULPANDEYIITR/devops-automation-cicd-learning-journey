/*
=====================================================================
KUBERNETES FUNDAMENTALS
PostgreSQL cluster architecture and workload management database
=====================================================================

Models:
- Clusters
- Control-plane components
- Worker nodes
- Namespaces
- Container images
- Pods
- Pod resource requirements
- Deployments
- ReplicaSets
- Services
- Service selectors
- Pod labels
- Scheduling
- Status checks
- Node failures
- Pod recovery
- Cluster events
- Resource allocation
- Workload reconciliation

PostgreSQL: 15+

The database represents Kubernetes control-plane state.
It is an educational relational model, not a replacement for etcd
or the Kubernetes API server.
*/


BEGIN;

CREATE SCHEMA IF NOT EXISTS kube_lab;

SET search_path TO kube_lab, public;


-- =================================================================
-- 1. ENUMERATED TYPES
-- =================================================================

CREATE TYPE node_status AS ENUM (
    'Ready',
    'NotReady',
    'SchedulingDisabled'
);

CREATE TYPE pod_status AS ENUM (
    'Pending',
    'Running',
    'Failed',
    'Succeeded',
    'Terminating'
);

CREATE TYPE component_status AS ENUM (
    'Healthy',
    'Unhealthy'
);

CREATE TYPE deployment_status AS ENUM (
    'Active',
    'Updating',
    'Degraded'
);

CREATE TYPE replica_set_status AS ENUM (
    'Active',
    'Scaling',
    'Inactive'
);

CREATE TYPE service_type AS ENUM (
    'ClusterIP',
    'NodePort',
    'LoadBalancer'
);

CREATE TYPE event_severity AS ENUM (
    'Normal',
    'Warning',
    'Critical'
);


-- =================================================================
-- 2. CLUSTERS
-- =================================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_name VARCHAR(120) NOT NULL UNIQUE,

    environment VARCHAR(30) NOT NULL,

    kubernetes_version VARCHAR(30) NOT NULL,

    region VARCHAR(80) NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (environment IN (
        'development',
        'testing',
        'staging',
        'production'
    ))
);


-- =================================================================
-- 3. CONTROL PLANE
-- =================================================================

CREATE TABLE control_plane_components (
    component_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id)
        ON DELETE CASCADE,

    component_name VARCHAR(80) NOT NULL,

    component_status component_status NOT NULL
        DEFAULT 'Healthy',

    endpoint VARCHAR(255),

    last_health_check TIMESTAMPTZ
        NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, component_name),

    CHECK (component_name IN (
        'kube-apiserver',
        'etcd',
        'kube-scheduler',
        'kube-controller-manager',
        'cloud-controller-manager'
    ))
);


-- =================================================================
-- 4. NAMESPACES
-- =================================================================

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id)
        ON DELETE CASCADE,

    namespace_name VARCHAR(63) NOT NULL,

    purpose TEXT,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, namespace_name)
);


-- =================================================================
-- 5. WORKER NODES
-- =================================================================

CREATE TABLE worker_nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id)
        ON DELETE CASCADE,

    node_name VARCHAR(120) NOT NULL,

    node_role VARCHAR(30) NOT NULL DEFAULT 'worker',

    node_status node_status NOT NULL DEFAULT 'Ready',

    cpu_capacity_millicores INTEGER NOT NULL,

    memory_capacity_mb INTEGER NOT NULL,

    kubelet_version VARCHAR(30) NOT NULL,

    architecture VARCHAR(30) NOT NULL DEFAULT 'amd64',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    last_heartbeat TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (cluster_id, node_name),

    CHECK (node_role IN ('worker', 'control-plane')),

    CHECK (cpu_capacity_millicores > 0),

    CHECK (memory_capacity_mb > 0)
);


-- =================================================================
-- 6. CONTAINER IMAGES
-- =================================================================

CREATE TABLE container_images (
    image_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    registry VARCHAR(255) NOT NULL,

    repository VARCHAR(255) NOT NULL,

    tag VARCHAR(128) NOT NULL,

    digest VARCHAR(128),

    verified BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (registry, repository, tag),

    CHECK (repository <> ''),

    CHECK (tag <> ''),

    CHECK (
        digest IS NULL OR digest ~ '^sha256:[a-f0-9]{64}$'
    )
);


-- =================================================================
-- 7. DEPLOYMENTS
-- =================================================================

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id)
        ON DELETE CASCADE,

    deployment_name VARCHAR(120) NOT NULL,

    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id),

    desired_replicas INTEGER NOT NULL DEFAULT 1,

    generation INTEGER NOT NULL DEFAULT 1,

    deployment_status deployment_status
        NOT NULL DEFAULT 'Active',

    cpu_request_millicores INTEGER NOT NULL,

    memory_request_mb INTEGER NOT NULL,

    max_surge INTEGER NOT NULL DEFAULT 1,

    max_unavailable INTEGER NOT NULL DEFAULT 0,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, deployment_name),

    CHECK (desired_replicas >= 0),

    CHECK (generation > 0),

    CHECK (cpu_request_millicores > 0),

    CHECK (memory_request_mb > 0),

    CHECK (max_surge >= 0),

    CHECK (max_unavailable >= 0)
);


-- =================================================================
-- 8. REPLICASETS
-- =================================================================

CREATE TABLE replica_sets (
    replica_set_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id)
        ON DELETE CASCADE,

    replica_set_name VARCHAR(150) NOT NULL UNIQUE,

    revision INTEGER NOT NULL,

    desired_replicas INTEGER NOT NULL,

    replica_set_status replica_set_status
        NOT NULL DEFAULT 'Active',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (deployment_id, revision),

    CHECK (revision > 0),

    CHECK (desired_replicas >= 0)
);


-- =================================================================
-- 9. PODS
-- =================================================================

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id)
        ON DELETE CASCADE,

    replica_set_id BIGINT
        REFERENCES replica_sets(replica_set_id)
        ON DELETE SET NULL,

    node_id BIGINT
        REFERENCES worker_nodes(node_id)
        ON DELETE SET NULL,

    pod_uid UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),

    pod_name VARCHAR(120) NOT NULL,

    image_id BIGINT NOT NULL
        REFERENCES container_images(image_id),

    pod_status pod_status NOT NULL DEFAULT 'Pending',

    cpu_request_millicores INTEGER NOT NULL,

    memory_request_mb INTEGER NOT NULL,

    restart_count INTEGER NOT NULL DEFAULT 0,

    readiness_status BOOLEAN NOT NULL DEFAULT FALSE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    started_at TIMESTAMPTZ,

    terminated_at TIMESTAMPTZ,

    UNIQUE (namespace_id, pod_name),

    CHECK (cpu_request_millicores > 0),

    CHECK (memory_request_mb > 0),

    CHECK (restart_count >= 0)
);


-- =================================================================
-- 10. POD LABELS
-- =================================================================

CREATE TABLE pod_labels (
    label_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    label_key VARCHAR(128) NOT NULL,

    label_value VARCHAR(255) NOT NULL,

    UNIQUE (pod_id, label_key),

    CHECK (label_key <> '')
);


-- =================================================================
-- 11. SERVICES
-- =================================================================

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    namespace_id BIGINT NOT NULL
        REFERENCES namespaces(namespace_id)
        ON DELETE CASCADE,

    service_name VARCHAR(120) NOT NULL,

    service_type service_type NOT NULL DEFAULT 'ClusterIP',

    cluster_ip INET,

    service_port INTEGER NOT NULL,

    target_port INTEGER NOT NULL,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (namespace_id, service_name),

    CHECK (service_port BETWEEN 1 AND 65535),

    CHECK (target_port BETWEEN 1 AND 65535)
);


-- =================================================================
-- 12. SERVICE SELECTORS
-- =================================================================

CREATE TABLE service_selectors (
    selector_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    service_id BIGINT NOT NULL
        REFERENCES services(service_id)
        ON DELETE CASCADE,

    label_key VARCHAR(128) NOT NULL,

    label_value VARCHAR(255) NOT NULL,

    UNIQUE (service_id, label_key)
);


-- =================================================================
-- 13. NODE RESOURCE ALLOCATION
-- =================================================================

CREATE TABLE node_resource_allocations (
    allocation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    node_id BIGINT NOT NULL
        REFERENCES worker_nodes(node_id)
        ON DELETE CASCADE,

    pod_id BIGINT NOT NULL UNIQUE
        REFERENCES pods(pod_id)
        ON DELETE CASCADE,

    allocated_cpu_millicores INTEGER NOT NULL,

    allocated_memory_mb INTEGER NOT NULL,

    allocated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (allocated_cpu_millicores > 0),

    CHECK (allocated_memory_mb > 0)
);


-- =================================================================
-- 14. CLUSTER EVENTS
-- =================================================================

CREATE TABLE cluster_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    cluster_id BIGINT NOT NULL
        REFERENCES clusters(cluster_id)
        ON DELETE CASCADE,

    node_id BIGINT
        REFERENCES worker_nodes(node_id)
        ON DELETE SET NULL,

    pod_id BIGINT
        REFERENCES pods(pod_id)
        ON DELETE SET NULL,

    event_type VARCHAR(100) NOT NULL,

    severity event_severity NOT NULL DEFAULT 'Normal',

    event_message TEXT NOT NULL,

    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);


-- =================================================================
-- 15. PERFORMANCE INDEXES
-- =================================================================

CREATE INDEX idx_nodes_cluster_status
    ON worker_nodes(cluster_id, node_status);

CREATE INDEX idx_pods_namespace_status
    ON pods(namespace_id, pod_status);

CREATE INDEX idx_pods_node_status
    ON pods(node_id, pod_status);

CREATE INDEX idx_pods_replicaset
    ON pods(replica_set_id);

CREATE INDEX idx_labels_lookup
    ON pod_labels(label_key, label_value, pod_id);

CREATE INDEX idx_services_namespace
    ON services(namespace_id);

CREATE INDEX idx_events_cluster_time
    ON cluster_events(cluster_id, occurred_at DESC);

CREATE INDEX idx_deployments_status
    ON deployments(deployment_status);

CREATE INDEX idx_allocations_node
    ON node_resource_allocations(node_id);


-- =================================================================
-- 16. CONTROL PLANE HEALTH FUNCTION
-- =================================================================

CREATE OR REPLACE FUNCTION kube_lab.cluster_control_plane_healthy(
    p_cluster_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
AS $$
    SELECT
        EXISTS (
            SELECT 1
            FROM clusters
            WHERE cluster_id = p_cluster_id
        )
        AND NOT EXISTS (
            SELECT 1
            FROM control_plane_components
            WHERE cluster_id = p_cluster_id
              AND component_status <> 'Healthy'
        )
        AND (
            SELECT COUNT(*)
            FROM control_plane_components
            WHERE cluster_id = p_cluster_id
              AND component_name IN (
                  'kube-apiserver',
                  'etcd',
                  'kube-scheduler',
                  'kube-controller-manager'
              )
        ) = 4;
$$;


-- =================================================================
-- 17. RESOURCE UTILIZATION FUNCTION
-- =================================================================

CREATE OR REPLACE FUNCTION kube_lab.node_resource_usage(
    p_node_id BIGINT
)
RETURNS TABLE (
    node_id BIGINT,
    allocated_cpu BIGINT,
    available_cpu BIGINT,
    allocated_memory BIGINT,
    available_memory BIGINT
)
LANGUAGE SQL
STABLE
AS $$
    SELECT
        n.node_id,

        COALESCE(SUM(a.allocated_cpu_millicores), 0)::BIGINT,

        (
            n.cpu_capacity_millicores -
            COALESCE(SUM(a.allocated_cpu_millicores), 0)
        )::BIGINT,

        COALESCE(SUM(a.allocated_memory_mb), 0)::BIGINT,

        (
            n.memory_capacity_mb -
            COALESCE(SUM(a.allocated_memory_mb), 0)
        )::BIGINT

    FROM worker_nodes n

    LEFT JOIN node_resource_allocations a
        ON a.node_id = n.node_id

    WHERE n.node_id = p_node_id

    GROUP BY
        n.node_id,
        n.cpu_capacity_millicores,
        n.memory_capacity_mb;
$$;


-- =================================================================
-- 18. NODE ALLOCATION VALIDATION TRIGGER
-- =================================================================

CREATE OR REPLACE FUNCTION kube_lab.validate_node_allocation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_node worker_nodes%ROWTYPE;
    v_cpu BIGINT;
    v_memory BIGINT;
    v_existing_cpu BIGINT;
    v_existing_memory BIGINT;
BEGIN
    SELECT *
    INTO v_node
    FROM worker_nodes
    WHERE node_id = NEW.node_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Worker node does not exist';
    END IF;

    IF v_node.node_status <> 'Ready' THEN
        RAISE EXCEPTION
            'Node % is not schedulable',
            v_node.node_name;
    END IF;

    SELECT
        COALESCE(SUM(allocated_cpu_millicores), 0),
        COALESCE(SUM(allocated_memory_mb), 0)
    INTO
        v_existing_cpu,
        v_existing_memory
    FROM node_resource_allocations
    WHERE node_id = NEW.node_id
      AND allocation_id <> COALESCE(NEW.allocation_id, -1);

    v_cpu :=
        v_existing_cpu + NEW.allocated_cpu_millicores;

    v_memory :=
        v_existing_memory + NEW.allocated_memory_mb;

    IF v_cpu > v_node.cpu_capacity_millicores THEN
        RAISE EXCEPTION
            'CPU capacity exceeded on node %',
            v_node.node_name;
    END IF;

    IF v_memory > v_node.memory_capacity_mb THEN
        RAISE EXCEPTION
            'Memory capacity exceeded on node %',
            v_node.node_name;
    END IF;

    RETURN NEW;
END;
$$;


CREATE TRIGGER trg_validate_node_allocation
BEFORE INSERT OR UPDATE
ON node_resource_allocations
FOR EACH ROW
EXECUTE FUNCTION kube_lab.validate_node_allocation();


-- =================================================================
-- 19. POD STATUS TRANSITION VALIDATION
-- =================================================================

CREATE OR REPLACE FUNCTION kube_lab.validate_pod_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE'
       AND OLD.pod_status <> NEW.pod_status THEN

        IF OLD.pod_status = 'Pending'
           AND NEW.pod_status NOT IN (
               'Running',
               'Failed',
               'Terminating'
           ) THEN
            RAISE EXCEPTION 'Invalid Pending transition';
        END IF;

        IF OLD.pod_status = 'Running'
           AND NEW.pod_status NOT IN (
               'Failed',
               'Succeeded',
               'Terminating'
           ) THEN
            RAISE EXCEPTION 'Invalid Running transition';
        END IF;

        IF OLD.pod_status = 'Failed'
           AND NEW.pod_status NOT IN (
               'Pending',
               'Terminating'
           ) THEN
            RAISE EXCEPTION 'Invalid Failed transition';
        END IF;

        IF OLD.pod_status IN (
            'Succeeded',
            'Terminating'
        ) THEN
            RAISE EXCEPTION
                'Terminal pod state cannot be reversed';
        END IF;
    END IF;

    IF NEW.pod_status = 'Running' THEN
        NEW.started_at = COALESCE(NEW.started_at, NOW());
        NEW.readiness_status = TRUE;
    END IF;

    IF NEW.pod_status IN ('Failed', 'Terminating') THEN
        NEW.readiness_status = FALSE;
    END IF;

    IF NEW.pod_status IN ('Succeeded', 'Terminating') THEN
        NEW.terminated_at = COALESCE(
            NEW.terminated_at,
            NOW()
        );
    END IF;

    RETURN NEW;
END;
$$;


CREATE TRIGGER trg_validate_pod_transition
BEFORE UPDATE
ON pods
FOR EACH ROW
EXECUTE FUNCTION kube_lab.validate_pod_transition();


-- =================================================================
-- 20. UPDATED TIMESTAMP TRIGGER
-- =================================================================

CREATE OR REPLACE FUNCTION kube_lab.update_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;


CREATE TRIGGER trg_deployment_timestamp
BEFORE UPDATE
ON deployments
FOR EACH ROW
EXECUTE FUNCTION kube_lab.update_timestamp();


-- =================================================================
-- 21. POD SCHEDULING FUNCTION
-- =================================================================

CREATE OR REPLACE FUNCTION kube_lab.schedule_pod(
    p_pod_id BIGINT
)
RETURNS BIGINT
LANGUAGE plpgsql
AS $$
DECLARE
    v_pod pods%ROWTYPE;
    v_node_id BIGINT;
BEGIN
    SELECT *
    INTO v_pod
    FROM pods
    WHERE pod_id = p_pod_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pod % does not exist', p_pod_id;
    END IF;

    IF v_pod.pod_status <> 'Pending' THEN
        RAISE EXCEPTION
            'Only Pending pods can be scheduled';
    END IF;

    IF NOT kube_lab.cluster_control_plane_healthy(
        (
            SELECT cluster_id
            FROM namespaces
            WHERE namespace_id = v_pod.namespace_id
        )
    ) THEN
        RAISE EXCEPTION 'Control plane is unhealthy';
    END IF;

    -- First-fit scheduling ordered by remaining capacity.
    SELECT n.node_id
    INTO v_node_id
    FROM worker_nodes n

    CROSS JOIN LATERAL (
        SELECT
            COALESCE(SUM(a.allocated_cpu_millicores), 0)
                AS used_cpu,
            COALESCE(SUM(a.allocated_memory_mb), 0)
                AS used_memory
        FROM node_resource_allocations a
        WHERE a.node_id = n.node_id
    ) usage

    WHERE n.cluster_id = (
        SELECT cluster_id
        FROM namespaces
        WHERE namespace_id = v_pod.namespace_id
    )
      AND n.node_status = 'Ready'

      AND usage.used_cpu + v_pod.cpu_request_millicores
            <= n.cpu_capacity_millicores

      AND usage.used_memory + v_pod.memory_request_mb
            <= n.memory_capacity_mb

    ORDER BY
        (
            n.cpu_capacity_millicores
            - usage.used_cpu
            - v_pod.cpu_request_millicores
        ),
        n.node_name

    LIMIT 1
    FOR UPDATE OF n SKIP LOCKED;

    IF v_node_id IS NULL THEN
        RAISE EXCEPTION
            'No eligible worker node for pod %',
            v_pod.pod_name;
    END IF;

    UPDATE pods
    SET node_id = v_node_id
    WHERE pod_id = p_pod_id;

    INSERT INTO node_resource_allocations (
        node_id,
        pod_id,
        allocated_cpu_millicores,
        allocated_memory_mb
    )
    VALUES (
        v_node_id,
        p_pod_id,
        v_pod.cpu_request_millicores,
        v_pod.memory_request_mb
    );

    UPDATE pods
    SET pod_status = 'Running'
    WHERE pod_id = p_pod_id;

    INSERT INTO cluster_events (
        cluster_id,
        node_id,
        pod_id,
        event_type,
        severity,
        event_message
    )
    SELECT
        n.cluster_id,
        v_node_id,
        p_pod_id,
        'Scheduled',
        'Normal',
        'Pod scheduled on ' || n.node_name
    FROM worker_nodes n
    WHERE n.node_id = v_node_id;

    RETURN v_node_id;
END;
$$;


-- =================================================================
-- 22. DEPLOYMENT RECONCILIATION PROCEDURE
-- =================================================================

CREATE OR REPLACE PROCEDURE kube_lab.reconcile_deployment(
    p_deployment_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_deployment deployments%ROWTYPE;
    v_current INTEGER;
    v_index INTEGER;
    v_pod_id BIGINT;
    v_cluster_id BIGINT;
    v_namespace_id BIGINT;
BEGIN
    SELECT *
    INTO v_deployment
    FROM deployments
    WHERE deployment_id = p_deployment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Deployment % does not exist',
            p_deployment_id;
    END IF;

    SELECT namespace_id
    INTO v_namespace_id
    FROM namespaces
    WHERE namespace_id = v_deployment.namespace_id;

    SELECT cluster_id
    INTO v_cluster_id
    FROM namespaces
    WHERE namespace_id = v_namespace_id;

    IF NOT kube_lab.cluster_control_plane_healthy(v_cluster_id) THEN
        RAISE EXCEPTION 'Control plane is unhealthy';
    END IF;

    SELECT COUNT(*)
    INTO v_current
    FROM pods p
    JOIN replica_sets rs
        ON rs.replica_set_id = p.replica_set_id
    WHERE rs.deployment_id = p_deployment_id
      AND p.pod_status = 'Running';

    IF v_current < v_deployment.desired_replicas THEN

        FOR v_index IN
            1..(v_deployment.desired_replicas - v_current)
        LOOP
            INSERT INTO pods (
                namespace_id,
                replica_set_id,
                image_id,
                pod_name,
                pod_status,
                cpu_request_millicores,
                memory_request_mb
            )
            SELECT
                v_deployment.namespace_id,
                rs.replica_set_id,
                v_deployment.image_id,
                v_deployment.deployment_name
                    || '-replica-'
                    || (
                        SELECT COUNT(*) + 1
                        FROM pods existing
                        WHERE existing.replica_set_id =
                            rs.replica_set_id
                    ),
                'Pending',
                v_deployment.cpu_request_millicores,
                v_deployment.memory_request_mb
            FROM replica_sets rs
            WHERE rs.deployment_id = p_deployment_id
              AND rs.replica_set_status = 'Active'
            ORDER BY rs.revision DESC
            LIMIT 1
            RETURNING pod_id INTO v_pod_id;

            IF v_pod_id IS NULL THEN
                RAISE EXCEPTION
                    'No active ReplicaSet for deployment %',
                    p_deployment_id;
            END IF;

            PERFORM kube_lab.schedule_pod(v_pod_id);
        END LOOP;

    ELSIF v_current > v_deployment.desired_replicas THEN

        FOR v_pod_id IN
            SELECT p.pod_id
            FROM pods p
            JOIN replica_sets rs
                ON rs.replica_set_id = p.replica_set_id
            WHERE rs.deployment_id = p_deployment_id
              AND p.pod_status = 'Running'
            ORDER BY p.created_at DESC
            LIMIT (v_current - v_deployment.desired_replicas)
            FOR UPDATE OF p
        LOOP
            DELETE FROM node_resource_allocations
            WHERE pod_id = v_pod_id;

            UPDATE pods
            SET pod_status = 'Terminating'
            WHERE pod_id = v_pod_id;
        END LOOP;

    END IF;

    UPDATE deployments
    SET deployment_status = 'Active'
    WHERE deployment_id = p_deployment_id;

    INSERT INTO cluster_events (
        cluster_id,
        event_type,
        severity,
        event_message
    )
    VALUES (
        v_cluster_id,
        'DeploymentReconciled',
        'Normal',
        'Deployment reconciliation completed: '
            || v_deployment.deployment_name
    );
END;
$$;


-- =================================================================
-- 23. SERVICE ENDPOINT VIEW
-- =================================================================

CREATE OR REPLACE VIEW kube_lab.service_endpoints AS
SELECT
    s.service_id,
    s.service_name,
    n.namespace_name,
    p.pod_id,
    p.pod_name,
    wn.node_name,
    s.service_port,
    s.target_port,
    p.pod_status

FROM services s

JOIN namespaces n
    ON n.namespace_id = s.namespace_id

JOIN pods p
    ON p.namespace_id = s.namespace_id

LEFT JOIN worker_nodes wn
    ON wn.node_id = p.node_id

WHERE p.pod_status = 'Running'
  AND p.readiness_status = TRUE

  AND NOT EXISTS (
      SELECT 1
      FROM service_selectors selector

      WHERE selector.service_id = s.service_id

        AND NOT EXISTS (
            SELECT 1
            FROM pod_labels label
            WHERE label.pod_id = p.pod_id
              AND label.label_key = selector.label_key
              AND label.label_value = selector.label_value
        )
  );


-- =================================================================
-- 24. NODE CAPACITY REPORT VIEW
-- =================================================================

CREATE OR REPLACE VIEW kube_lab.node_capacity_report AS
SELECT
    n.node_id,
    c.cluster_name,
    n.node_name,
    n.node_status,

    n.cpu_capacity_millicores,

    COALESCE(
        SUM(a.allocated_cpu_millicores),
        0
    ) AS allocated_cpu_millicores,

    n.cpu_capacity_millicores -
    COALESCE(
        SUM(a.allocated_cpu_millicores),
        0
    ) AS available_cpu_millicores,

    n.memory_capacity_mb,

    COALESCE(
        SUM(a.allocated_memory_mb),
        0
    ) AS allocated_memory_mb,

    n.memory_capacity_mb -
    COALESCE(
        SUM(a.allocated_memory_mb),
        0
    ) AS available_memory_mb,

    COUNT(a.allocation_id) AS scheduled_pods

FROM worker_nodes n

JOIN clusters c
    ON c.cluster_id = n.cluster_id

LEFT JOIN node_resource_allocations a
    ON a.node_id = n.node_id

GROUP BY
    n.node_id,
    c.cluster_name,
    n.node_name,
    n.node_status,
    n.cpu_capacity_millicores,
    n.memory_capacity_mb;


-- =================================================================
-- 25. DEPLOYMENT HEALTH REPORT VIEW
-- =================================================================

CREATE OR REPLACE VIEW kube_lab.deployment_health_report AS
SELECT
    d.deployment_id,
    ns.namespace_name,
    d.deployment_name,
    d.desired_replicas,

    COUNT(p.pod_id) FILTER (
        WHERE p.pod_status = 'Running'
    ) AS running_replicas,

    COUNT(p.pod_id) FILTER (
        WHERE p.pod_status = 'Pending'
    ) AS pending_replicas,

    COUNT(p.pod_id) FILTER (
        WHERE p.pod_status = 'Failed'
    ) AS failed_replicas,

    d.deployment_status,

    CASE
        WHEN COUNT(p.pod_id) FILTER (
            WHERE p.pod_status = 'Running'
        ) = d.desired_replicas
        THEN 'Healthy'
        ELSE 'Degraded'
    END AS observed_health

FROM deployments d

JOIN namespaces ns
    ON ns.namespace_id = d.namespace_id

LEFT JOIN replica_sets rs
    ON rs.deployment_id = d.deployment_id

LEFT JOIN pods p
    ON p.replica_set_id = rs.replica_set_id

GROUP BY
    d.deployment_id,
    ns.namespace_name,
    d.deployment_name,
    d.desired_replicas,
    d.deployment_status;


-- =================================================================
-- 26. SAMPLE CLUSTER
-- =================================================================

INSERT INTO clusters (
    cluster_name,
    environment,
    kubernetes_version,
    region
)
VALUES (
    'production-cluster',
    'production',
    '1.32.0',
    'ap-south-1'
);

INSERT INTO clusters (
    cluster_name,
    environment,
    kubernetes_version,
    region
)
VALUES (
    'development-cluster',
    'development',
    '1.32.0',
    'ap-south-1'
);


-- =================================================================
-- 27. CONTROL PLANE COMPONENTS
-- =================================================================

INSERT INTO control_plane_components (
    cluster_id,
    component_name,
    component_status,
    endpoint
)
SELECT
    cluster_id,
    component,
    'Healthy',
    'https://control-plane.internal'
FROM clusters
CROSS JOIN (
    VALUES
        ('kube-apiserver'),
        ('etcd'),
        ('kube-scheduler'),
        ('kube-controller-manager')
) AS components(component)
WHERE cluster_name = 'production-cluster';


INSERT INTO control_plane_components (
    cluster_id,
    component_name,
    component_status
)
SELECT
    cluster_id,
    component,
    CASE
        WHEN component = 'etcd'
        THEN 'Unhealthy'::component_status
        ELSE 'Healthy'::component_status
    END
FROM clusters
CROSS JOIN (
    VALUES
        ('kube-apiserver'),
        ('etcd'),
        ('kube-scheduler'),
        ('kube-controller-manager')
) AS components(component)
WHERE cluster_name = 'development-cluster';


-- =================================================================
-- 28. NAMESPACES
-- =================================================================

INSERT INTO namespaces (
    cluster_id,
    namespace_name,
    purpose
)
SELECT
    cluster_id,
    'production',
    'Production application workloads'
FROM clusters
WHERE cluster_name = 'production-cluster';


INSERT INTO namespaces (
    cluster_id,
    namespace_name,
    purpose
)
SELECT
    cluster_id,
    'monitoring',
    'Cluster monitoring workloads'
FROM clusters
WHERE cluster_name = 'production-cluster';


-- =================================================================
-- 29. WORKER NODES
-- =================================================================

INSERT INTO worker_nodes (
    cluster_id,
    node_name,
    node_role,
    node_status,
    cpu_capacity_millicores,
    memory_capacity_mb,
    kubelet_version
)
SELECT
    cluster_id,
    'worker-01',
    'worker',
    'Ready',
    4000,
    8192,
    'v1.32.0'
FROM clusters
WHERE cluster_name = 'production-cluster';


INSERT INTO worker_nodes (
    cluster_id,
    node_name,
    node_role,
    node_status,
    cpu_capacity_millicores,
    memory_capacity_mb,
    kubelet_version
)
SELECT
    cluster_id,
    'worker-02',
    'worker',
    'Ready',
    4000,
    8192,
    'v1.32.0'
FROM clusters
WHERE cluster_name = 'production-cluster';


INSERT INTO worker_nodes (
    cluster_id,
    node_name,
    node_role,
    node_status,
    cpu_capacity_millicores,
    memory_capacity_mb,
    kubelet_version
)
SELECT
    cluster_id,
    'worker-dev-01',
    'worker',
    'Ready',
    2000,
    4096,
    'v1.32.0'
FROM clusters
WHERE cluster_name = 'development-cluster';


-- =================================================================
-- 30. CONTAINER IMAGES
-- =================================================================

INSERT INTO container_images (
    registry,
    repository,
    tag,
    verified
)
VALUES
(
    'registry.example.internal',
    'inventory-api',
    '1.0',
    TRUE
),
(
    'registry.example.internal',
    'inventory-api',
    '2.0',
    TRUE
),
(
    'registry.example.internal',
    'nginx',
    '1.27',
    TRUE
),
(
    'docker.io',
    'busybox',
    '1.36',
    TRUE
);


-- =================================================================
-- 31. DEPLOYMENT
-- =================================================================

INSERT INTO deployments (
    namespace_id,
    deployment_name,
    image_id,
    desired_replicas,
    cpu_request_millicores,
    memory_request_mb
)
SELECT
    ns.namespace_id,
    'inventory-api',
    image.image_id,
    3,
    500,
    512

FROM namespaces ns

JOIN clusters c
    ON c.cluster_id = ns.cluster_id

JOIN container_images image
    ON image.repository = 'inventory-api'
   AND image.tag = '1.0'

WHERE ns.namespace_name = 'production'
  AND c.cluster_name = 'production-cluster';


-- =================================================================
-- 32. REPLICASET
-- =================================================================

INSERT INTO replica_sets (
    deployment_id,
    replica_set_name,
    revision,
    desired_replicas
)
SELECT
    deployment_id,
    'inventory-api-rs-1',
    1,
    3
FROM deployments
WHERE deployment_name = 'inventory-api';


-- =================================================================
-- 33. SERVICE
-- =================================================================

INSERT INTO services (
    namespace_id,
    service_name,
    service_type,
    cluster_ip,
    service_port,
    target_port
)
SELECT
    namespace_id,
    'inventory-service',
    'ClusterIP',
    '10.96.0.10',
    80,
    8080
FROM namespaces
WHERE namespace_name = 'production';


INSERT INTO service_selectors (
    service_id,
    label_key,
    label_value
)
SELECT
    service_id,
    'app',
    'inventory-api'
FROM services
WHERE service_name = 'inventory-service';


-- =================================================================
-- 34. CREATE SAMPLE PODS
-- =================================================================

INSERT INTO pods (
    namespace_id,
    replica_set_id,
    image_id,
    pod_name,
    pod_status,
    cpu_request_millicores,
    memory_request_mb
)
SELECT
    ns.namespace_id,
    rs.replica_set_id,
    image.image_id,
    pod_name,
    'Pending',
    500,
    512

FROM namespaces ns

JOIN clusters c
    ON c.cluster_id = ns.cluster_id

JOIN replica_sets rs
    ON rs.replica_set_name = 'inventory-api-rs-1'

JOIN container_images image
    ON image.repository = 'inventory-api'
   AND image.tag = '1.0'

CROSS JOIN (
    VALUES
        ('inventory-api-1'),
        ('inventory-api-2'),
        ('inventory-api-3')
) AS sample_pods(pod_name)

WHERE ns.namespace_name = 'production'
  AND c.cluster_name = 'production-cluster';


-- =================================================================
-- 35. POD LABELS
-- =================================================================

INSERT INTO pod_labels (
    pod_id,
    label_key,
    label_value
)
SELECT
    pod_id,
    'app',
    'inventory-api'
FROM pods;


INSERT INTO pod_labels (
    pod_id,
    label_key,
    label_value
)
SELECT
    pod_id,
    'tier',
    'backend'
FROM pods;


INSERT INTO pod_labels (
    pod_id,
    label_key,
    label_value
)
SELECT
    pod_id,
    'environment',
    'production'
FROM pods;


-- =================================================================
-- 36. SCHEDULE PODS
-- =================================================================

DO $$
DECLARE
    v_pod_id BIGINT;
BEGIN
    FOR v_pod_id IN
        SELECT p.pod_id
        FROM pods p
        JOIN namespaces ns
            ON ns.namespace_id = p.namespace_id
        WHERE ns.namespace_name = 'production'
        ORDER BY p.pod_id
    LOOP
        PERFORM kube_lab.schedule_pod(v_pod_id);
    END LOOP;
END;
$$;


-- =================================================================
-- 37. CLUSTER EVENT RECORDS
-- =================================================================

INSERT INTO cluster_events (
    cluster_id,
    event_type,
    severity,
    event_message
)
SELECT
    cluster_id,
    'ClusterInitialized',
    'Normal',
    'Production Kubernetes cluster initialized'
FROM clusters
WHERE cluster_name = 'production-cluster';


-- =================================================================
-- 38. NODE FAILURE SIMULATION
-- =================================================================

-- Demonstrates how a node failure changes pod state and
-- releases its recorded resource allocations.

CREATE OR REPLACE PROCEDURE kube_lab.simulate_node_failure(
    p_node_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_cluster_id BIGINT;
    v_node_name TEXT;
    v_pod RECORD;
BEGIN
    SELECT cluster_id, node_name
    INTO v_cluster_id, v_node_name
    FROM worker_nodes
    WHERE node_id = p_node_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Node does not exist';
    END IF;

    UPDATE worker_nodes
    SET node_status = 'NotReady'
    WHERE node_id = p_node_id;

    FOR v_pod IN
        SELECT pod_id
        FROM pods
        WHERE node_id = p_node_id
          AND pod_status = 'Running'
        FOR UPDATE
    LOOP
        DELETE FROM node_resource_allocations
        WHERE pod_id = v_pod.pod_id;

        UPDATE pods
        SET pod_status = 'Failed',
            restart_count = restart_count + 1
        WHERE pod_id = v_pod.pod_id;
    END LOOP;

    INSERT INTO cluster_events (
        cluster_id,
        node_id,
        event_type,
        severity,
        event_message
    )
    VALUES (
        v_cluster_id,
        p_node_id,
        'NodeFailure',
        'Critical',
        'Node became NotReady: ' || v_node_name
    );
END;
$$;


-- =================================================================
-- 39. POD RECOVERY PROCEDURE
-- =================================================================

CREATE OR REPLACE PROCEDURE kube_lab.recover_failed_pod(
    p_pod_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_cluster_id BIGINT;
    v_node_id BIGINT;
BEGIN
    SELECT c.cluster_id
    INTO v_cluster_id
    FROM pods p
    JOIN namespaces ns
        ON ns.namespace_id = p.namespace_id
    JOIN clusters c
        ON c.cluster_id = ns.cluster_id
    WHERE p.pod_id = p_pod_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pod does not exist';
    END IF;

    IF NOT kube_lab.cluster_control_plane_healthy(v_cluster_id) THEN
        RAISE EXCEPTION 'Control plane is unhealthy';
    END IF;

    UPDATE pods
    SET pod_status = 'Pending',
        readiness_status = FALSE
    WHERE pod_id = p_pod_id
      AND pod_status = 'Failed';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pod is not in Failed state';
    END IF;

    v_node_id := kube_lab.schedule_pod(p_pod_id);

    INSERT INTO cluster_events (
        cluster_id,
        node_id,
        pod_id,
        event_type,
        severity,
        event_message
    )
    VALUES (
        v_cluster_id,
        v_node_id,
        p_pod_id,
        'PodRecovered',
        'Normal',
        'Failed pod successfully rescheduled'
    );
END;
$$;


-- =================================================================
-- 40. CONTROL PLANE VALIDATION
-- =================================================================

SELECT
    cluster_name,
    kube_lab.cluster_control_plane_healthy(cluster_id)
        AS control_plane_healthy
FROM clusters
ORDER BY cluster_id;


-- =================================================================
-- 41. NODE CAPACITY REPORT
-- =================================================================

SELECT *
FROM kube_lab.node_capacity_report
ORDER BY cluster_name, node_name;


-- =================================================================
-- 42. DEPLOYMENT HEALTH REPORT
-- =================================================================

SELECT *
FROM kube_lab.deployment_health_report
ORDER BY deployment_name;


-- =================================================================
-- 43. SERVICE ENDPOINT RETRIEVAL
-- =================================================================

SELECT *
FROM kube_lab.service_endpoints
ORDER BY service_name, pod_name;


-- =================================================================
-- 44. POD RETRIEVAL
-- =================================================================

SELECT
    p.pod_id,
    p.pod_name,
    ns.namespace_name,
    p.pod_status,
    wn.node_name,
    p.cpu_request_millicores,
    p.memory_request_mb,
    p.restart_count,
    p.readiness_status

FROM pods p

JOIN namespaces ns
    ON ns.namespace_id = p.namespace_id

LEFT JOIN worker_nodes wn
    ON wn.node_id = p.node_id

ORDER BY p.pod_id;


-- =================================================================
-- 45. CTE: RESOURCE UTILIZATION
-- =================================================================

WITH node_usage AS (
    SELECT
        node_id,
        cluster_name,
        node_name,
        cpu_capacity_millicores,
        allocated_cpu_millicores,
        memory_capacity_mb,
        allocated_memory_mb
    FROM kube_lab.node_capacity_report
),
utilization AS (
    SELECT
        *,
        ROUND(
            allocated_cpu_millicores::NUMERIC
            / NULLIF(cpu_capacity_millicores, 0) * 100,
            2
        ) AS cpu_utilization_percent,

        ROUND(
            allocated_memory_mb::NUMERIC
            / NULLIF(memory_capacity_mb, 0) * 100,
            2
        ) AS memory_utilization_percent
    FROM node_usage
)
SELECT *
FROM utilization
ORDER BY cpu_utilization_percent DESC;


-- =================================================================
-- 46. AGGREGATION: POD DISTRIBUTION
-- =================================================================

SELECT
    c.cluster_name,
    ns.namespace_name,
    p.pod_status,
    COUNT(*) AS pod_count

FROM pods p

JOIN namespaces ns
    ON ns.namespace_id = p.namespace_id

JOIN clusters c
    ON c.cluster_id = ns.cluster_id

GROUP BY
    c.cluster_name,
    ns.namespace_name,
    p.pod_status

ORDER BY
    c.cluster_name,
    ns.namespace_name,
    p.pod_status;


-- =================================================================
-- 47. VALIDATION: UNSCHEDULED PODS
-- =================================================================

SELECT
    pod_id,
    pod_name,
    pod_status,
    cpu_request_millicores,
    memory_request_mb

FROM pods

WHERE pod_status = 'Pending'
   OR (
       pod_status = 'Running'
       AND node_id IS NULL
   );


-- =================================================================
-- 48. VALIDATION: NODE RESOURCE CAPACITY
-- =================================================================

SELECT
    node_name,
    cpu_capacity_millicores,
    allocated_cpu_millicores,
    memory_capacity_mb,
    allocated_memory_mb

FROM kube_lab.node_capacity_report

WHERE allocated_cpu_millicores > cpu_capacity_millicores
   OR allocated_memory_mb > memory_capacity_mb;


-- =================================================================
-- 49. EVALUATION: DEPLOYMENT REPLICA COMPLIANCE
-- =================================================================

SELECT
    d.deployment_name,
    d.desired_replicas,

    COUNT(p.pod_id) FILTER (
        WHERE p.pod_status = 'Running'
    ) AS actual_running,

    CASE
        WHEN COUNT(p.pod_id) FILTER (
            WHERE p.pod_status = 'Running'
        ) = d.desired_replicas
        THEN 'Compliant'
        ELSE 'ReplicaMismatch'
    END AS reconciliation_result

FROM deployments d

LEFT JOIN replica_sets rs
    ON rs.deployment_id = d.deployment_id

LEFT JOIN pods p
    ON p.replica_set_id = rs.replica_set_id

GROUP BY
    d.deployment_id,
    d.deployment_name,
    d.desired_replicas;


-- =================================================================
-- 50. EVALUATION: SCHEDULING ELIGIBILITY
-- =================================================================

SELECT
    n.node_name,
    n.node_status,

    n.cpu_capacity_millicores -
        COALESCE(SUM(a.allocated_cpu_millicores), 0)
        AS free_cpu_millicores,

    n.memory_capacity_mb -
        COALESCE(SUM(a.allocated_memory_mb), 0)
        AS free_memory_mb,

    CASE
        WHEN n.node_status = 'Ready'
         AND n.cpu_capacity_millicores -
             COALESCE(SUM(a.allocated_cpu_millicores), 0) >= 500
         AND n.memory_capacity_mb -
             COALESCE(SUM(a.allocated_memory_mb), 0) >= 512
        THEN 'Eligible'
        ELSE 'Ineligible'
    END AS scheduling_eligibility

FROM worker_nodes n

LEFT JOIN node_resource_allocations a
    ON a.node_id = n.node_id

GROUP BY
    n.node_id,
    n.node_name,
    n.node_status,
    n.cpu_capacity_millicores,
    n.memory_capacity_mb;


-- =================================================================
-- 51. FAILURE CASE: OVERSIZED ALLOCATION
-- =================================================================

-- This transaction deliberately attempts to allocate excessive
-- resources. The trigger rejects the allocation and the transaction
-- is rolled back.

DO $$
DECLARE
    v_node_id BIGINT;
    v_pod_id BIGINT;
BEGIN
    SELECT node_id
    INTO v_node_id
    FROM worker_nodes
    WHERE node_name = 'worker-01';

    SELECT pod_id
    INTO v_pod_id
    FROM pods
    ORDER BY pod_id
    LIMIT 1;

    BEGIN
        INSERT INTO node_resource_allocations (
            node_id,
            pod_id,
            allocated_cpu_millicores,
            allocated_memory_mb
        )
        VALUES (
            v_node_id,
            v_pod_id,
            100000,
            100000
        );

        RAISE EXCEPTION
            'Expected allocation validation failure did not occur';

    EXCEPTION
        WHEN unique_violation THEN
            RAISE NOTICE
                'Allocation rejected by uniqueness constraint';

        WHEN raise_exception THEN
            RAISE NOTICE
                'Allocation rejected: %',
                SQLERRM;
    END;
END;
$$;


-- =================================================================
-- 52. TRANSACTIONAL DEPLOYMENT SCALING
-- =================================================================

-- Demonstrates atomic workload reconciliation.
-- All changes succeed together or are rolled back.

BEGIN;

UPDATE deployments
SET desired_replicas = 4
WHERE deployment_name = 'inventory-api';

CALL kube_lab.reconcile_deployment(
    (
        SELECT deployment_id
        FROM deployments
        WHERE deployment_name = 'inventory-api'
    )
);

COMMIT;


-- =================================================================
-- 53. FAILURE CASE: CONTROL PLANE UNHEALTHY
-- =================================================================

-- The development cluster has an unhealthy etcd component.
-- Its API-dependent scheduling operation must be rejected.

DO $$
DECLARE
    v_cluster_id BIGINT;
BEGIN
    SELECT cluster_id
    INTO v_cluster_id
    FROM clusters
    WHERE cluster_name = 'development-cluster';

    IF kube_lab.cluster_control_plane_healthy(v_cluster_id) THEN
        RAISE EXCEPTION
            'Expected unhealthy control plane';
    ELSE
        RAISE NOTICE
            'Development cluster correctly identified as unhealthy';
    END IF;
END;
$$;


-- =================================================================
-- 54. OPERATIONAL EVENT REPORT
-- =================================================================

SELECT
    c.cluster_name,
    e.event_type,
    e.severity,
    e.event_message,
    e.occurred_at

FROM cluster_events e

JOIN clusters c
    ON c.cluster_id = e.cluster_id

ORDER BY e.occurred_at DESC;


-- =================================================================
-- 55. RESTART COUNT REPORT
-- =================================================================

SELECT
    pod_name,
    restart_count,
    pod_status

FROM pods

WHERE restart_count > 0

ORDER BY restart_count DESC;


-- =================================================================
-- 56. CLUSTER SUMMARY
-- =================================================================

SELECT
    c.cluster_name,

    COUNT(DISTINCT n.node_id) AS total_nodes,

    COUNT(DISTINCT p.pod_id) AS total_pods,

    COUNT(DISTINCT d.deployment_id) AS total_deployments,

    COUNT(DISTINCT s.service_id) AS total_services,

    COUNT(DISTINCT p.pod_id) FILTER (
        WHERE p.pod_status = 'Running'
    ) AS running_pods,

    COUNT(DISTINCT p.pod_id) FILTER (
        WHERE p.pod_status = 'Failed'
    ) AS failed_pods

FROM clusters c

LEFT JOIN worker_nodes n
    ON n.cluster_id = c.cluster_id

LEFT JOIN namespaces ns
    ON ns.cluster_id = c.cluster_id

LEFT JOIN pods p
    ON p.namespace_id = ns.namespace_id

LEFT JOIN deployments d
    ON d.namespace_id = ns.namespace_id

LEFT JOIN services s
    ON s.namespace_id = ns.namespace_id

GROUP BY c.cluster_id, c.cluster_name

ORDER BY c.cluster_name;


-- =================================================================
-- 57. FINAL DATABASE INTEGRITY CHECK
-- =================================================================

DO $$
DECLARE
    v_invalid_count BIGINT;
BEGIN
    SELECT COUNT(*)
    INTO v_invalid_count
    FROM pods p
    LEFT JOIN node_resource_allocations a
        ON a.pod_id = p.pod_id

    WHERE p.pod_status = 'Running'
      AND (
          p.node_id IS NULL
          OR a.pod_id IS NULL
          OR a.node_id <> p.node_id
      );

    IF v_invalid_count > 0 THEN
        RAISE EXCEPTION
            'Cluster integrity check failed: % invalid running pods',
            v_invalid_count;
    END IF;

    RAISE NOTICE
        'Cluster database integrity validation passed';
END;
$$;


COMMIT;
