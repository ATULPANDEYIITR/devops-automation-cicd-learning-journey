-- ============================================================
-- KUBERNETES OBJECT MANAGEMENT DATABASE
-- PostgreSQL 15+
--
-- Domain:
-- Cluster -> Namespace -> Deployment -> ReplicaSet -> Pod
-- Service -> selector-based discovery of ready Pods
--
-- The database models desired state, observed state, ownership,
-- reconciliation, service discovery, and operational reporting.
-- ============================================================

BEGIN;

CREATE SCHEMA IF NOT EXISTS kube;

SET search_path TO kube, public;

-- ============================================================
-- ENUMERATED TYPES
-- ============================================================

CREATE TYPE pod_phase AS ENUM (
    'Pending',
    'Running',
    'Succeeded',
    'Failed',
    'Unknown'
);

CREATE TYPE service_type AS ENUM (
    'ClusterIP',
    'NodePort',
    'LoadBalancer'
);

CREATE TYPE deployment_strategy AS ENUM (
    'Recreate',
    'RollingUpdate'
);

CREATE TYPE object_lifecycle AS ENUM (
    'Active',
    'Terminating',
    'Deleted'
);

-- ============================================================
-- CLUSTERS AND NAMESPACES
-- ============================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(63) NOT NULL UNIQUE,
    kubernetes_version VARCHAR(30) NOT NULL,
    environment VARCHAR(30) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT valid_cluster_name
        CHECK (cluster_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$')
);

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    namespace_name VARCHAR(63) NOT NULL,
    lifecycle object_lifecycle NOT NULL DEFAULT 'Active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(cluster_id, namespace_name),

    CONSTRAINT valid_namespace_name
        CHECK (
            namespace_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
        )
);

-- ============================================================
-- LABELS
-- Labels are key-value metadata used for selection.
-- ============================================================

CREATE TABLE object_labels (
    label_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    object_kind VARCHAR(20) NOT NULL,
    object_name VARCHAR(253) NOT NULL,
    label_key VARCHAR(253) NOT NULL,
    label_value VARCHAR(63) NOT NULL,

    CONSTRAINT valid_label_kind
        CHECK (
            object_kind IN (
                'Deployment',
                'ReplicaSet',
                'Pod',
                'Service'
            )
        ),

    UNIQUE (
        namespace_id,
        object_kind,
        object_name,
        label_key
    )
);

CREATE INDEX idx_object_labels_lookup
ON object_labels (
    namespace_id,
    object_kind,
    label_key,
    label_value
);

-- ============================================================
-- CONTAINERS
-- ============================================================

CREATE TABLE containers (
    container_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    container_name VARCHAR(63) NOT NULL,
    image VARCHAR(500) NOT NULL,
    container_port INTEGER NOT NULL,
    cpu_request_millicores INTEGER NOT NULL DEFAULT 100,
    memory_request_mib INTEGER NOT NULL DEFAULT 128,
    cpu_limit_millicores INTEGER,
    memory_limit_mib INTEGER,

    UNIQUE(container_name),

    CHECK (container_port BETWEEN 1 AND 65535),
    CHECK (cpu_request_millicores >= 0),
    CHECK (memory_request_mib >= 0),
    CHECK (
        cpu_limit_millicores IS NULL OR
        cpu_limit_millicores >= cpu_request_millicores
    ),
    CHECK (
        memory_limit_mib IS NULL OR
        memory_limit_mib >= memory_request_mib
    ),
    CHECK (image <> '')
);

-- ============================================================
-- DEPLOYMENTS
-- A Deployment stores the desired application state.
-- ============================================================

CREATE TABLE deployments (
    deployment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    deployment_name VARCHAR(63) NOT NULL,
    desired_replicas INTEGER NOT NULL,
    observed_replicas INTEGER NOT NULL DEFAULT 0,
    ready_replicas INTEGER NOT NULL DEFAULT 0,
    available_replicas INTEGER NOT NULL DEFAULT 0,
    generation BIGINT NOT NULL DEFAULT 1,
    observed_generation BIGINT NOT NULL DEFAULT 0,
    strategy deployment_strategy NOT NULL DEFAULT 'RollingUpdate',
    max_surge INTEGER NOT NULL DEFAULT 1,
    max_unavailable INTEGER NOT NULL DEFAULT 0,
    lifecycle object_lifecycle NOT NULL DEFAULT 'Active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(namespace_id, deployment_name),

    CHECK (
        deployment_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),
    CHECK (desired_replicas >= 0),
    CHECK (observed_replicas >= 0),
    CHECK (ready_replicas >= 0),
    CHECK (available_replicas >= 0),
    CHECK (generation > 0),
    CHECK (observed_generation >= 0),
    CHECK (max_surge >= 0),
    CHECK (max_unavailable >= 0),
    CHECK (ready_replicas <= observed_replicas),
    CHECK (available_replicas <= observed_replicas)
);

-- ============================================================
-- DEPLOYMENT POD TEMPLATES
-- ============================================================

CREATE TABLE deployment_containers (
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id) ON DELETE CASCADE,
    container_id BIGINT NOT NULL REFERENCES containers(container_id),
    container_order INTEGER NOT NULL DEFAULT 0,

    PRIMARY KEY(deployment_id, container_id),
    UNIQUE(deployment_id, container_order)
);

-- ============================================================
-- REPLICASETS
-- A ReplicaSet maintains the requested number of matching Pods.
-- ============================================================

CREATE TABLE replica_sets (
    replicaset_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    deployment_id BIGINT NOT NULL
        REFERENCES deployments(deployment_id) ON DELETE CASCADE,
    replicaset_name VARCHAR(63) NOT NULL,
    revision INTEGER NOT NULL,
    desired_replicas INTEGER NOT NULL,
    current_replicas INTEGER NOT NULL DEFAULT 0,
    ready_replicas INTEGER NOT NULL DEFAULT 0,
    generation BIGINT NOT NULL DEFAULT 1,
    lifecycle object_lifecycle NOT NULL DEFAULT 'Active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(deployment_id, replicaset_name),
    UNIQUE(deployment_id, revision),

    CHECK (desired_replicas >= 0),
    CHECK (current_replicas >= 0),
    CHECK (ready_replicas >= 0),
    CHECK (ready_replicas <= current_replicas),
    CHECK (revision > 0)
);

CREATE INDEX idx_replicaset_deployment
ON replica_sets(deployment_id, revision DESC);

-- ============================================================
-- PODS
-- Pods are the smallest deployable workload units.
-- ============================================================

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    replicaset_id BIGINT REFERENCES replica_sets(replicaset_id),
    pod_name VARCHAR(63) NOT NULL,
    pod_ip INET,
    phase pod_phase NOT NULL DEFAULT 'Pending',
    ready BOOLEAN NOT NULL DEFAULT FALSE,
    restart_count INTEGER NOT NULL DEFAULT 0,
    node_name VARCHAR(253),
    lifecycle object_lifecycle NOT NULL DEFAULT 'Active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    started_at TIMESTAMPTZ,
    deleted_at TIMESTAMPTZ,

    UNIQUE(namespace_id, pod_name),

    CHECK (
        pod_name ~ '^[a-z0-9]([-a-z0-9]*[a-z0-9])?$'
    ),
    CHECK (restart_count >= 0),
    CHECK (
        NOT ready OR phase = 'Running'
    ),
    CHECK (
        phase <> 'Running' OR pod_ip IS NOT NULL
    )
);

CREATE INDEX idx_pods_replicaset
ON pods(replicaset_id);

CREATE INDEX idx_pods_ready
ON pods(namespace_id, phase, ready)
WHERE ready = TRUE AND lifecycle = 'Active';

CREATE INDEX idx_pods_ip
ON pods(pod_ip);

-- ============================================================
-- POD CONTAINERS
-- ============================================================

CREATE TABLE pod_containers (
    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id) ON DELETE CASCADE,
    container_id BIGINT NOT NULL REFERENCES containers(container_id),
    container_status VARCHAR(20) NOT NULL DEFAULT 'Waiting',
    container_restart_count INTEGER NOT NULL DEFAULT 0,

    PRIMARY KEY(pod_id, container_id),

    CHECK (
        container_status IN (
            'Waiting',
            'Running',
            'Terminated'
        )
    ),
    CHECK (container_restart_count >= 0)
);

-- ============================================================
-- REPLICASET SELECTORS
-- ============================================================

CREATE TABLE replicaset_selectors (
    replicaset_id BIGINT NOT NULL
        REFERENCES replica_sets(replicaset_id) ON DELETE CASCADE,
    label_key VARCHAR(253) NOT NULL,
    label_value VARCHAR(63) NOT NULL,

    PRIMARY KEY(replicaset_id, label_key)
);

-- ============================================================
-- SERVICES
-- Services provide stable network access to matching Pods.
-- ============================================================

CREATE TABLE services (
    service_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    service_name VARCHAR(63) NOT NULL,
    service_type service_type NOT NULL DEFAULT 'ClusterIP',
    cluster_ip INET,
    service_port INTEGER NOT NULL,
    target_port INTEGER NOT NULL,
    node_port INTEGER,
    lifecycle object_lifecycle NOT NULL DEFAULT 'Active',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(namespace_id, service_name),

    CHECK (service_port BETWEEN 1 AND 65535),
    CHECK (target_port BETWEEN 1 AND 65535),
    CHECK (
        node_port IS NULL OR
        node_port BETWEEN 30000 AND 32767
    ),
    CHECK (
        service_type <> 'NodePort' OR node_port IS NOT NULL
    )
);

CREATE TABLE service_selectors (
    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,
    label_key VARCHAR(253) NOT NULL,
    label_value VARCHAR(63) NOT NULL,

    PRIMARY KEY(service_id, label_key)
);

CREATE INDEX idx_service_selector_lookup
ON service_selectors(label_key, label_value);

-- ============================================================
-- SERVICE ENDPOINTS
-- ============================================================

CREATE TABLE service_endpoints (
    endpoint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    service_id BIGINT NOT NULL
        REFERENCES services(service_id) ON DELETE CASCADE,
    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id) ON DELETE CASCADE,
    endpoint_ip INET NOT NULL,
    target_port INTEGER NOT NULL,
    ready BOOLEAN NOT NULL DEFAULT TRUE,
    last_updated TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE(service_id, pod_id),

    CHECK (target_port BETWEEN 1 AND 65535)
);

CREATE INDEX idx_endpoints_ready
ON service_endpoints(service_id, ready);

-- ============================================================
-- POD LABELS
-- ============================================================

CREATE TABLE pod_labels (
    pod_id BIGINT NOT NULL
        REFERENCES pods(pod_id) ON DELETE CASCADE,
    label_key VARCHAR(253) NOT NULL,
    label_value VARCHAR(63) NOT NULL,

    PRIMARY KEY(pod_id, label_key)
);

CREATE INDEX idx_pod_labels_selector
ON pod_labels(label_key, label_value, pod_id);

-- ============================================================
-- EVENTS
-- ============================================================

CREATE TABLE object_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    object_kind VARCHAR(20) NOT NULL,
    object_name VARCHAR(253) NOT NULL,
    event_type VARCHAR(40) NOT NULL,
    reason VARCHAR(100) NOT NULL,
    message TEXT NOT NULL,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_object_events_history
ON object_events(namespace_id, occurred_at DESC);

-- ============================================================
-- TRIGGER: VALIDATE POD READINESS
-- ============================================================

CREATE OR REPLACE FUNCTION validate_pod_readiness()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.ready AND NEW.phase <> 'Running' THEN
        RAISE EXCEPTION
            'A Pod must be Running before it can be Ready';
    END IF;

    IF NEW.phase = 'Running' AND NEW.pod_ip IS NULL THEN
        RAISE EXCEPTION
            'A Running Pod must have an IP address';
    END IF;

    IF NEW.lifecycle = 'Deleted' THEN
        NEW.ready := FALSE;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_pod_readiness
BEFORE INSERT OR UPDATE ON pods
FOR EACH ROW
EXECUTE FUNCTION validate_pod_readiness();

-- ============================================================
-- TRIGGER: UPDATE TIMESTAMP
-- ============================================================

CREATE OR REPLACE FUNCTION update_deployment_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := NOW();
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_deployment_timestamp
BEFORE UPDATE ON deployments
FOR EACH ROW
EXECUTE FUNCTION update_deployment_timestamp();

-- ============================================================
-- VALIDATE REPLICASET SELECTOR AGAINST POD LABELS
-- ============================================================

CREATE OR REPLACE FUNCTION pod_matches_replicaset(
    p_replicaset_id BIGINT,
    p_pod_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT
        EXISTS (
            SELECT 1
            FROM replicaset_selectors
            WHERE replicaset_id = p_replicaset_id
        )
        AND NOT EXISTS (
            SELECT 1
            FROM replicaset_selectors s
            LEFT JOIN pod_labels l
                ON l.pod_id = p_pod_id
               AND l.label_key = s.label_key
               AND l.label_value = s.label_value
            WHERE s.replicaset_id = p_replicaset_id
              AND l.pod_id IS NULL
        );
$$;

-- ============================================================
-- SERVICE DISCOVERY FUNCTION
-- Finds ready Pods whose labels satisfy every selector entry.
-- ============================================================

CREATE OR REPLACE FUNCTION discover_service_endpoints(
    p_service_id BIGINT
)
RETURNS TABLE (
    pod_name VARCHAR,
    endpoint_ip INET,
    target_port INTEGER
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        p.pod_name::VARCHAR,
        p.pod_ip,
        s.target_port
    FROM services s
    JOIN pods p
      ON p.namespace_id = s.namespace_id
    WHERE s.service_id = p_service_id
      AND s.lifecycle = 'Active'
      AND p.lifecycle = 'Active'
      AND p.phase = 'Running'
      AND p.ready = TRUE
      AND EXISTS (
          SELECT 1
          FROM service_selectors ss
          WHERE ss.service_id = s.service_id
      )
      AND NOT EXISTS (
          SELECT 1
          FROM service_selectors ss
          LEFT JOIN pod_labels pl
            ON pl.pod_id = p.pod_id
           AND pl.label_key = ss.label_key
           AND pl.label_value = ss.label_value
          WHERE ss.service_id = s.service_id
            AND pl.pod_id IS NULL
      )
    ORDER BY p.pod_name;
$$;

-- ============================================================
-- DEPLOYMENT STATUS VIEW
-- ============================================================

CREATE OR REPLACE VIEW deployment_status AS
SELECT
    d.deployment_id,
    n.namespace_name,
    d.deployment_name,
    d.desired_replicas,
    COUNT(p.pod_id) FILTER (
        WHERE p.lifecycle = 'Active'
    ) AS actual_replicas,
    COUNT(p.pod_id) FILTER (
        WHERE p.lifecycle = 'Active'
          AND p.ready
          AND p.phase = 'Running'
    ) AS ready_replicas,
    d.generation,
    d.observed_generation,
    CASE
        WHEN COUNT(p.pod_id) FILTER (
            WHERE p.lifecycle = 'Active'
              AND p.ready
              AND p.phase = 'Running'
        ) = d.desired_replicas
        THEN 'Available'
        WHEN COUNT(p.pod_id) FILTER (
            WHERE p.lifecycle = 'Active'
              AND p.ready
              AND p.phase = 'Running'
        ) > 0
        THEN 'Progressing'
        ELSE 'Degraded'
    END AS condition
FROM deployments d
JOIN namespaces n
    ON n.namespace_id = d.namespace_id
LEFT JOIN replica_sets rs
    ON rs.deployment_id = d.deployment_id
LEFT JOIN pods p
    ON p.replicaset_id = rs.replicaset_id
GROUP BY
    d.deployment_id,
    n.namespace_name,
    d.deployment_name,
    d.desired_replicas,
    d.generation,
    d.observed_generation;

-- ============================================================
-- RECONCILIATION PROCEDURE
-- Creates missing Pods or removes excess Pods.
-- This procedure uses a row lock to serialize Deployment updates.
-- ============================================================

CREATE OR REPLACE PROCEDURE reconcile_deployment(
    p_deployment_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_deployment deployments%ROWTYPE;
    v_rs replica_sets%ROWTYPE;
    v_actual INTEGER;
    v_missing INTEGER;
    v_pod_id BIGINT;
    v_pod_name VARCHAR(63);
    v_pod_ip INET;
    v_namespace_id BIGINT;
BEGIN
    SELECT *
    INTO v_deployment
    FROM deployments
    WHERE deployment_id = p_deployment_id
      AND lifecycle = 'Active'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active Deployment not found: %',
            p_deployment_id;
    END IF;

    v_namespace_id := v_deployment.namespace_id;

    FOR v_rs IN
        SELECT *
        FROM replica_sets
        WHERE deployment_id = p_deployment_id
          AND lifecycle = 'Active'
        ORDER BY revision
        FOR UPDATE
    LOOP
        SELECT COUNT(*)
        INTO v_actual
        FROM pods
        WHERE replicaset_id = v_rs.replicaset_id
          AND lifecycle = 'Active';

        v_missing := v_rs.desired_replicas - v_actual;

        IF v_missing > 0 THEN
            FOR i IN 1..v_missing LOOP
                v_pod_name :=
                    v_rs.replicaset_name ||
                    '-pod-' ||
                    substr(md5(random()::TEXT), 1, 8);

                v_pod_ip := (
                    '10.244.0.' ||
                    (20 + floor(random() * 200)::INTEGER)::TEXT
                )::INET;

                INSERT INTO pods (
                    namespace_id,
                    replicaset_id,
                    pod_name,
                    pod_ip,
                    phase,
                    ready,
                    started_at
                )
                VALUES (
                    v_namespace_id,
                    v_rs.replicaset_id,
                    v_pod_name,
                    v_pod_ip,
                    'Running',
                    TRUE,
                    NOW()
                )
                RETURNING pod_id INTO v_pod_id;

                -- Copy template container definitions.
                INSERT INTO pod_containers (
                    pod_id,
                    container_id,
                    container_status
                )
                SELECT
                    v_pod_id,
                    dc.container_id,
                    'Running'
                FROM deployment_containers dc
                WHERE dc.deployment_id = p_deployment_id;

                -- Copy template labels.
                INSERT INTO pod_labels (
                    pod_id,
                    label_key,
                    label_value
                )
                SELECT
                    v_pod_id,
                    label_key,
                    label_value
                FROM object_labels
                WHERE namespace_id = v_namespace_id
                  AND object_kind = 'Deployment'
                  AND object_name = v_deployment.deployment_name;

                INSERT INTO object_events (
                    namespace_id,
                    object_kind,
                    object_name,
                    event_type,
                    reason,
                    message
                )
                VALUES (
                    v_namespace_id,
                    'Pod',
                    v_pod_name,
                    'Normal',
                    'Scheduled',
                    'Pod created by Deployment reconciliation'
                );
            END LOOP;
        ELSIF v_missing < 0 THEN
            FOR v_pod_id IN
                SELECT pod_id
                FROM pods
                WHERE replicaset_id = v_rs.replicaset_id
                  AND lifecycle = 'Active'
                ORDER BY ready ASC, created_at DESC
                LIMIT ABS(v_missing)
                FOR UPDATE
            LOOP
                UPDATE pods
                SET lifecycle = 'Deleted',
                    ready = FALSE,
                    deleted_at = NOW()
                WHERE pod_id = v_pod_id;
            END LOOP;
        END IF;

        UPDATE replica_sets
        SET current_replicas = (
                SELECT COUNT(*)
                FROM pods
                WHERE replicaset_id = v_rs.replicaset_id
                  AND lifecycle = 'Active'
            ),
            ready_replicas = (
                SELECT COUNT(*)
                FROM pods
                WHERE replicaset_id = v_rs.replicaset_id
                  AND lifecycle = 'Active'
                  AND phase = 'Running'
                  AND ready
            )
        WHERE replicaset_id = v_rs.replicaset_id;
    END LOOP;

    UPDATE deployments
    SET observed_replicas = COALESCE((
            SELECT SUM(current_replicas)
            FROM replica_sets
            WHERE deployment_id = p_deployment_id
              AND lifecycle = 'Active'
        ), 0),
        ready_replicas = COALESCE((
            SELECT SUM(ready_replicas)
            FROM replica_sets
            WHERE deployment_id = p_deployment_id
              AND lifecycle = 'Active'
        ), 0),
        available_replicas = COALESCE((
            SELECT SUM(ready_replicas)
            FROM replica_sets
            WHERE deployment_id = p_deployment_id
              AND lifecycle = 'Active'
        ), 0),
        observed_generation = generation
    WHERE deployment_id = p_deployment_id;
END;
$$;

-- ============================================================
-- ELIGIBILITY FUNCTION
-- Determines whether a Deployment has achieved its desired state.
-- ============================================================

CREATE OR REPLACE FUNCTION deployment_is_available(
    p_deployment_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT
        d.ready_replicas = d.desired_replicas
        AND d.observed_generation = d.generation
    FROM deployments d
    WHERE d.deployment_id = p_deployment_id
      AND d.lifecycle = 'Active';
$$;

-- ============================================================
-- SAMPLE DATA
-- ============================================================

INSERT INTO clusters (
    cluster_name,
    kubernetes_version,
    environment
)
VALUES (
    'production-cluster',
    '1.32.0',
    'production'
);

INSERT INTO namespaces (
    cluster_id,
    namespace_name
)
SELECT cluster_id, 'production'
FROM clusters
WHERE cluster_name = 'production-cluster';

INSERT INTO containers (
    container_name,
    image,
    container_port,
    cpu_request_millicores,
    memory_request_mib,
    cpu_limit_millicores,
    memory_limit_mib
)
VALUES
(
    'web',
    'nginx:1.27',
    8080,
    100,
    128,
    500,
    512
),
(
    'api',
    'nginx:1.27',
    8081,
    200,
    256,
    1000,
    1024
);

INSERT INTO deployments (
    namespace_id,
    deployment_name,
    desired_replicas,
    strategy,
    max_surge,
    max_unavailable
)
SELECT
    namespace_id,
    'web-app',
    3,
    'RollingUpdate',
    1,
    0
FROM namespaces
WHERE namespace_name = 'production';

INSERT INTO deployment_containers (
    deployment_id,
    container_id,
    container_order
)
SELECT
    d.deployment_id,
    c.container_id,
    0
FROM deployments d
JOIN containers c
    ON c.container_name = 'web'
WHERE d.deployment_name = 'web-app';

INSERT INTO object_labels (
    namespace_id,
    object_kind,
    object_name,
    label_key,
    label_value
)
SELECT
    namespace_id,
    'Deployment',
    'web-app',
    label_key,
    label_value
FROM namespaces
CROSS JOIN (
    VALUES
        ('app', 'web'),
        ('tier', 'frontend')
) AS labels(label_key, label_value)
WHERE namespace_name = 'production';

INSERT INTO replica_sets (
    deployment_id,
    replicaset_name,
    revision,
    desired_replicas
)
SELECT
    deployment_id,
    'web-app-rs-1',
    1,
    3
FROM deployments
WHERE deployment_name = 'web-app';

INSERT INTO replicaset_selectors (
    replicaset_id,
    label_key,
    label_value
)
SELECT
    rs.replicaset_id,
    labels.label_key,
    labels.label_value
FROM replica_sets rs
CROSS JOIN (
    VALUES
        ('app', 'web'),
        ('tier', 'frontend')
) AS labels(label_key, label_value)
WHERE rs.replicaset_name = 'web-app-rs-1';

INSERT INTO pods (
    namespace_id,
    replicaset_id,
    pod_name,
    pod_ip,
    phase,
    ready,
    node_name,
    started_at
)
SELECT
    n.namespace_id,
    rs.replicaset_id,
    sample.pod_name,
    sample.pod_ip::INET,
    sample.phase::pod_phase,
    sample.ready,
    sample.node_name,
    NOW()
FROM namespaces n
JOIN replica_sets rs
    ON rs.replicaset_name = 'web-app-rs-1'
CROSS JOIN (
    VALUES
        ('web-app-pod-001', '10.244.0.21', 'Running', TRUE, 'worker-1'),
        ('web-app-pod-002', '10.244.0.22', 'Running', TRUE, 'worker-2'),
        ('web-app-pod-003', '10.244.0.23', 'Running', TRUE, 'worker-1')
) AS sample(pod_name, pod_ip, phase, ready, node_name)
WHERE n.namespace_name = 'production';

INSERT INTO pod_labels (
    pod_id,
    label_key,
    label_value
)
SELECT
    p.pod_id,
    labels.label_key,
    labels.label_value
FROM pods p
CROSS JOIN (
    VALUES
        ('app', 'web'),
        ('tier', 'frontend')
) AS labels(label_key, label_value);

INSERT INTO pod_containers (
    pod_id,
    container_id,
    container_status
)
SELECT
    p.pod_id,
    c.container_id,
    'Running'
FROM pods p
CROSS JOIN containers c
WHERE c.container_name = 'web';

UPDATE replica_sets
SET current_replicas = 3,
    ready_replicas = 3
WHERE replicaset_name = 'web-app-rs-1';

UPDATE deployments
SET observed_replicas = 3,
    ready_replicas = 3,
    available_replicas = 3,
    observed_generation = generation
WHERE deployment_name = 'web-app';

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
    'web-service',
    'ClusterIP',
    '10.96.0.20',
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
    s.service_id,
    labels.label_key,
    labels.label_value
FROM services s
CROSS JOIN (
    VALUES
        ('app', 'web'),
        ('tier', 'frontend')
) AS labels(label_key, label_value)
WHERE s.service_name = 'web-service';

INSERT INTO service_endpoints (
    service_id,
    pod_id,
    endpoint_ip,
    target_port,
    ready
)
SELECT
    s.service_id,
    p.pod_id,
    p.pod_ip,
    s.target_port,
    TRUE
FROM services s
JOIN pods p
    ON p.namespace_id = s.namespace_id
WHERE s.service_name = 'web-service'
  AND p.ready
  AND p.phase = 'Running'
  AND p.lifecycle = 'Active';

-- ============================================================
-- QUERY 1: RETRIEVE DEPLOYMENT STATE
-- ============================================================

SELECT *
FROM deployment_status
ORDER BY namespace_name, deployment_name;

-- ============================================================
-- QUERY 2: RETRIEVE PODS AND OWNERSHIP
-- ============================================================

SELECT
    p.pod_name,
    p.pod_ip,
    p.phase,
    p.ready,
    p.restart_count,
    rs.replicaset_name,
    d.deployment_name
FROM pods p
LEFT JOIN replica_sets rs
    ON rs.replicaset_id = p.replicaset_id
LEFT JOIN deployments d
    ON d.deployment_id = rs.deployment_id
ORDER BY p.pod_name;

-- ============================================================
-- QUERY 3: SERVICE ENDPOINT DISCOVERY
-- ============================================================

SELECT *
FROM discover_service_endpoints(
    (
        SELECT service_id
        FROM services
        WHERE service_name = 'web-service'
    )
);

-- ============================================================
-- QUERY 4: VALIDATE REPLICASET OWNERSHIP
-- ============================================================

SELECT
    p.pod_name,
    rs.replicaset_name,
    pod_matches_replicaset(rs.replicaset_id, p.pod_id)
        AS selector_matches
FROM pods p
JOIN replica_sets rs
    ON rs.replicaset_id = p.replicaset_id;

-- ============================================================
-- QUERY 5: AGGREGATE POD PHASES
-- ============================================================

SELECT
    phase,
    COUNT(*) AS pod_count,
    COUNT(*) FILTER (WHERE ready) AS ready_count
FROM pods
WHERE lifecycle = 'Active'
GROUP BY phase
ORDER BY phase;

-- ============================================================
-- QUERY 6: DEPLOYMENT ELIGIBILITY
-- ============================================================

SELECT
    deployment_name,
    desired_replicas,
    ready_replicas,
    generation,
    observed_generation,
    deployment_is_available(deployment_id) AS is_available
FROM deployments;

-- ============================================================
-- QUERY 7: SERVICE WITHOUT READY ENDPOINTS
-- ============================================================

SELECT
    s.service_name
FROM services s
WHERE s.lifecycle = 'Active'
  AND NOT EXISTS (
      SELECT 1
      FROM service_endpoints e
      JOIN pods p ON p.pod_id = e.pod_id
      WHERE e.service_id = s.service_id
        AND e.ready
        AND p.ready
        AND p.phase = 'Running'
        AND p.lifecycle = 'Active'
  );

-- ============================================================
-- QUERY 8: RESOURCE REQUEST AGGREGATION
-- ============================================================

SELECT
    d.deployment_name,
    SUM(c.cpu_request_millicores) AS cpu_per_pod_millicores,
    SUM(c.memory_request_mib) AS memory_per_pod_mib,
    d.desired_replicas,
    SUM(c.cpu_request_millicores) * d.desired_replicas
        AS total_cpu_millicores,
    SUM(c.memory_request_mib) * d.desired_replicas
        AS total_memory_mib
FROM deployments d
JOIN deployment_containers dc
    ON dc.deployment_id = d.deployment_id
JOIN containers c
    ON c.container_id = dc.container_id
GROUP BY d.deployment_id, d.deployment_name, d.desired_replicas;

-- ============================================================
-- QUERY 9: REPLICASET REVISION HISTORY
-- ============================================================

SELECT
    d.deployment_name,
    rs.replicaset_name,
    rs.revision,
    rs.desired_replicas,
    rs.current_replicas,
    rs.ready_replicas,
    rs.created_at
FROM deployments d
JOIN replica_sets rs
    ON rs.deployment_id = d.deployment_id
ORDER BY d.deployment_name, rs.revision DESC;

-- ============================================================
-- QUERY 10: CTE-BASED SERVICE HEALTH REPORT
-- ============================================================

WITH endpoint_counts AS (
    SELECT
        s.service_id,
        s.service_name,
        COUNT(e.endpoint_id) FILTER (
            WHERE e.ready AND p.ready
        ) AS ready_endpoints
    FROM services s
    LEFT JOIN service_endpoints e
        ON e.service_id = s.service_id
    LEFT JOIN pods p
        ON p.pod_id = e.pod_id
    GROUP BY s.service_id, s.service_name
)
SELECT
    service_name,
    ready_endpoints,
    CASE
        WHEN ready_endpoints = 0 THEN 'Unavailable'
        ELSE 'Available'
    END AS service_status
FROM endpoint_counts;

-- ============================================================
-- TRANSACTION: SCALE DEPLOYMENT
-- The operation is atomic.
-- ============================================================

BEGIN;

UPDATE deployments
SET desired_replicas = 4,
    generation = generation + 1
WHERE deployment_name = 'web-app'
  AND lifecycle = 'Active';

UPDATE replica_sets
SET desired_replicas = 4
WHERE replicaset_name = 'web-app-rs-1';

CALL reconcile_deployment(
    (
        SELECT deployment_id
        FROM deployments
        WHERE deployment_name = 'web-app'
    )
);

COMMIT;

-- ============================================================
-- VERIFY SCALING RESULT
-- ============================================================

SELECT *
FROM deployment_status
WHERE deployment_name = 'web-app';

-- ============================================================
-- FAILURE SIMULATION
-- Mark a Pod as Failed and remove its readiness.
-- ============================================================

UPDATE pods
SET phase = 'Failed',
    ready = FALSE
WHERE pod_name = 'web-app-pod-001';

-- The failed Pod must not be discovered as a ready endpoint.
SELECT *
FROM discover_service_endpoints(
    (
        SELECT service_id
        FROM services
        WHERE service_name = 'web-service'
    )
);

-- ============================================================
-- RECONCILIATION AFTER FAILURE
-- ============================================================

BEGIN;

CALL reconcile_deployment(
    (
        SELECT deployment_id
        FROM deployments
        WHERE deployment_name = 'web-app'
    )
);

COMMIT;

-- ============================================================
-- POST-RECONCILIATION REPORT
-- ============================================================

SELECT *
FROM deployment_status
WHERE deployment_name = 'web-app';

-- ============================================================
-- OPERATIONAL EXCEPTION REPORT
-- ============================================================

SELECT
    d.deployment_name,
    d.desired_replicas,
    d.ready_replicas,
    d.observed_generation,
    d.generation,
    CASE
        WHEN d.observed_generation <> d.generation
            THEN 'Controller has not observed latest generation'
        WHEN d.ready_replicas < d.desired_replicas
            THEN 'Insufficient ready replicas'
        ELSE 'Healthy'
    END AS diagnostic
FROM deployments d;

COMMIT;
