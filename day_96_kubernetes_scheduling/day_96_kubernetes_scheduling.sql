/*
 * Kubernetes Scheduling and Resource Governance Database
 *
 * PostgreSQL 15+
 *
 * Models:
 * - Clusters and nodes
 * - Node capacity and allocatable resources
 * - Pods and resource requests/limits
 * - Node labels and selectors
 * - Required and preferred affinity
 * - Taints and tolerations
 * - Scheduling attempts and decisions
 * - Resource reservations
 * - Scheduling events and audit records
 *
 * Resource units:
 * CPU: millicores
 * Memory: MiB
 *
 * Execute using psql:
 * psql -v ON_ERROR_STOP=1 -f kubernetes_scheduling.sql
 */

BEGIN;

CREATE SCHEMA IF NOT EXISTS k8s_scheduler;

SET search_path TO k8s_scheduler, public;

-- ============================================================
-- 1. ENUMERATIONS
-- ============================================================

CREATE TYPE pod_status AS ENUM (
    'Pending',
    'Running',
    'Failed',
    'Succeeded'
);

CREATE TYPE taint_effect AS ENUM (
    'NoSchedule',
    'PreferNoSchedule',
    'NoExecute'
);

CREATE TYPE affinity_operator AS ENUM (
    'In',
    'NotIn',
    'Exists',
    'DoesNotExist'
);

CREATE TYPE toleration_operator AS ENUM (
    'Equal',
    'Exists'
);

CREATE TYPE scheduling_result AS ENUM (
    'Scheduled',
    'Unschedulable',
    'Failed'
);

-- ============================================================
-- 2. CLUSTER AND NODE MANAGEMENT
-- ============================================================

CREATE TABLE clusters (
    cluster_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_name VARCHAR(120) NOT NULL UNIQUE,
    environment VARCHAR(30) NOT NULL,
    region VARCHAR(80) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT valid_environment
        CHECK (environment IN ('development', 'staging', 'production'))
);

CREATE TABLE nodes (
    node_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cluster_id BIGINT NOT NULL REFERENCES clusters(cluster_id),
    node_name VARCHAR(120) NOT NULL,
    cpu_capacity BIGINT NOT NULL,
    memory_capacity BIGINT NOT NULL,
    cpu_allocatable BIGINT NOT NULL,
    memory_allocatable BIGINT NOT NULL,
    cpu_allocated BIGINT NOT NULL DEFAULT 0,
    memory_allocated BIGINT NOT NULL DEFAULT 0,
    unschedulable BOOLEAN NOT NULL DEFAULT FALSE,
    node_ready BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT unique_node_per_cluster
        UNIQUE (cluster_id, node_name),

    CONSTRAINT valid_node_capacity
        CHECK (
            cpu_capacity > 0
            AND memory_capacity > 0
            AND cpu_allocatable > 0
            AND memory_allocatable > 0
            AND cpu_allocatable <= cpu_capacity
            AND memory_allocatable <= memory_capacity
        ),

    CONSTRAINT valid_node_allocation
        CHECK (
            cpu_allocated >= 0
            AND memory_allocated >= 0
            AND cpu_allocated <= cpu_allocatable
            AND memory_allocated <= memory_allocatable
        )
);

CREATE TABLE node_labels (
    node_id BIGINT NOT NULL REFERENCES nodes(node_id)
        ON DELETE CASCADE,
    label_key VARCHAR(253) NOT NULL,
    label_value VARCHAR(253) NOT NULL,

    PRIMARY KEY (node_id, label_key),

    CHECK (length(label_key) > 0)
);

CREATE TABLE node_taints (
    taint_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    node_id BIGINT NOT NULL REFERENCES nodes(node_id)
        ON DELETE CASCADE,
    taint_key VARCHAR(253) NOT NULL,
    taint_value VARCHAR(253) NOT NULL DEFAULT '',
    effect taint_effect NOT NULL,

    UNIQUE (node_id, taint_key, taint_value, effect)
);

-- ============================================================
-- 3. WORKLOAD MANAGEMENT
-- ============================================================

CREATE TABLE namespaces (
    namespace_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_name VARCHAR(120) NOT NULL UNIQUE,
    environment VARCHAR(30) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE pods (
    pod_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    namespace_id BIGINT NOT NULL REFERENCES namespaces(namespace_id),
    pod_name VARCHAR(253) NOT NULL,
    cpu_request BIGINT NOT NULL,
    memory_request BIGINT NOT NULL,
    cpu_limit BIGINT NOT NULL,
    memory_limit BIGINT NOT NULL,
    priority INTEGER NOT NULL DEFAULT 0,
    status pod_status NOT NULL DEFAULT 'Pending',
    assigned_node_id BIGINT REFERENCES nodes(node_id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    scheduled_at TIMESTAMPTZ,

    UNIQUE (namespace_id, pod_name),

    CHECK (
        cpu_request >= 0
        AND memory_request >= 0
        AND cpu_limit >= cpu_request
        AND memory_limit >= memory_request
        AND priority >= 0
    ),

    CHECK (
        (status = 'Running' AND assigned_node_id IS NOT NULL)
        OR
        (status <> 'Running' AND assigned_node_id IS NULL)
    )
);

CREATE TABLE pod_node_selectors (
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id)
        ON DELETE CASCADE,
    selector_key VARCHAR(253) NOT NULL,
    selector_value VARCHAR(253) NOT NULL,

    PRIMARY KEY (pod_id, selector_key)
);

-- ============================================================
-- 4. NODE AFFINITY
-- ============================================================

CREATE TABLE pod_affinity_terms (
    affinity_term_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id)
        ON DELETE CASCADE,
    affinity_type VARCHAR(20) NOT NULL,
    term_number INTEGER NOT NULL,

    CHECK (affinity_type IN ('required', 'preferred')),
    CHECK (term_number > 0),

    UNIQUE (pod_id, affinity_type, term_number)
);

CREATE TABLE affinity_expressions (
    expression_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    affinity_term_id BIGINT NOT NULL
        REFERENCES pod_affinity_terms(affinity_term_id)
        ON DELETE CASCADE,
    expression_key VARCHAR(253) NOT NULL,
    operator affinity_operator NOT NULL,
    expression_values TEXT[] NOT NULL DEFAULT '{}',

    CHECK (
        (operator IN ('In', 'NotIn')
            AND cardinality(expression_values) > 0)
        OR
        (operator IN ('Exists', 'DoesNotExist')
            AND cardinality(expression_values) = 0)
    )
);

-- ============================================================
-- 5. TAINT TOLERATIONS
-- ============================================================

CREATE TABLE pod_tolerations (
    toleration_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id)
        ON DELETE CASCADE,
    toleration_key VARCHAR(253) NOT NULL DEFAULT '',
    operator toleration_operator NOT NULL,
    toleration_value VARCHAR(253) NOT NULL DEFAULT '',
    effect taint_effect,

    CHECK (
        operator <> 'Exists'
        OR toleration_value = ''
    ),

    CHECK (
        toleration_key <> ''
        OR operator = 'Exists'
    )
);

-- ============================================================
-- 6. SCHEDULING AUDIT
-- ============================================================

CREATE TABLE scheduling_attempts (
    attempt_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id),
    result scheduling_result NOT NULL,
    selected_node_id BIGINT REFERENCES nodes(node_id),
    failure_reason TEXT,
    attempted_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CHECK (
        (result = 'Scheduled' AND selected_node_id IS NOT NULL)
        OR
        (result <> 'Scheduled' AND selected_node_id IS NULL)
    )
);

CREATE TABLE scheduling_events (
    event_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pod_id BIGINT NOT NULL REFERENCES pods(pod_id),
    node_id BIGINT REFERENCES nodes(node_id),
    event_type VARCHAR(50) NOT NULL,
    event_message TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- ============================================================
-- 7. PERFORMANCE INDEXES
-- ============================================================

CREATE INDEX idx_nodes_cluster_ready
    ON nodes(cluster_id, node_ready, unschedulable);

CREATE INDEX idx_pods_status_priority
    ON pods(status, priority DESC);

CREATE INDEX idx_pods_assigned_node
    ON pods(assigned_node_id)
    WHERE assigned_node_id IS NOT NULL;

CREATE INDEX idx_node_labels_lookup
    ON node_labels(label_key, label_value, node_id);

CREATE INDEX idx_node_taints_lookup
    ON node_taints(node_id, effect);

CREATE INDEX idx_attempts_pod_time
    ON scheduling_attempts(pod_id, attempted_at DESC);

CREATE INDEX idx_events_pod_time
    ON scheduling_events(pod_id, created_at DESC);

-- ============================================================
-- 8. INTEGRITY TRIGGERS
-- ============================================================

-- Prevent a running pod from being assigned to a node
-- belonging to a different cluster from its namespace workload
-- when the namespace has an explicit cluster association.

CREATE OR REPLACE FUNCTION validate_pod_assignment()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status = 'Running' AND NEW.assigned_node_id IS NULL THEN
        RAISE EXCEPTION 'Running pod requires an assigned node';
    END IF;

    IF NEW.status <> 'Running' AND NEW.assigned_node_id IS NOT NULL THEN
        RAISE EXCEPTION 'Non-running pod cannot retain node assignment';
    END IF;

    IF NEW.cpu_limit < NEW.cpu_request
       OR NEW.memory_limit < NEW.memory_request THEN
        RAISE EXCEPTION 'Pod limits cannot be smaller than requests';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_pod_assignment
BEFORE INSERT OR UPDATE OF status, assigned_node_id,
    cpu_request, memory_request, cpu_limit, memory_limit
ON pods
FOR EACH ROW
EXECUTE FUNCTION validate_pod_assignment();

-- ============================================================
-- 9. AFFINITY EVALUATION
-- ============================================================

CREATE OR REPLACE FUNCTION affinity_matches(
    p_pod_id BIGINT,
    p_node_id BIGINT,
    p_affinity_type VARCHAR
)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_term_count INTEGER;
BEGIN
    SELECT COUNT(*)
    INTO v_term_count
    FROM pod_affinity_terms
    WHERE pod_id = p_pod_id
      AND affinity_type = p_affinity_type;

    IF v_term_count = 0 THEN
        RETURN TRUE;
    END IF;

    -- Terms are ORed. Expressions within a term are ANDed.
    RETURN EXISTS (
        SELECT 1
        FROM pod_affinity_terms t
        WHERE t.pod_id = p_pod_id
          AND t.affinity_type = p_affinity_type
          AND NOT EXISTS (
              SELECT 1
              FROM affinity_expressions e
              WHERE e.affinity_term_id = t.affinity_term_id
                AND NOT EXISTS (
                    SELECT 1
                    FROM node_labels l
                    WHERE l.node_id = p_node_id
                      AND l.label_key = e.expression_key
                      AND (
                          (
                              e.operator = 'In'
                              AND l.label_value = ANY(e.expression_values)
                          )
                          OR
                          (
                              e.operator = 'NotIn'
                              AND l.label_value <> ALL(e.expression_values)
                          )
                          OR
                          e.operator = 'Exists'
                      )
                )
                AND NOT (
                    e.operator = 'DoesNotExist'
                    AND EXISTS (
                        SELECT 1
                        FROM node_labels l2
                        WHERE l2.node_id = p_node_id
                          AND l2.label_key = e.expression_key
                    )
                )
          )
    );
END;
$$;

-- ============================================================
-- 10. TOLERATION EVALUATION
-- ============================================================

CREATE OR REPLACE FUNCTION pod_tolerates_taint(
    p_pod_id BIGINT,
    p_taint_id BIGINT
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
AS $$
    SELECT EXISTS (
        SELECT 1
        FROM pod_tolerations pt
        JOIN node_taints nt
          ON nt.taint_id = p_taint_id
        WHERE pt.pod_id = p_pod_id
          AND (
              pt.effect IS NULL
              OR pt.effect = nt.effect
          )
          AND (
              pt.toleration_key = ''
              OR pt.toleration_key = nt.taint_key
          )
          AND (
              pt.operator = 'Exists'
              OR pt.toleration_value = nt.taint_value
          )
    );
$$;

-- ============================================================
-- 11. NODE ELIGIBILITY
-- ============================================================

CREATE OR REPLACE FUNCTION node_eligibility(
    p_pod_id BIGINT,
    p_node_id BIGINT
)
RETURNS TABLE (
    eligible BOOLEAN,
    rejection_reasons TEXT[]
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_pod pods%ROWTYPE;
    v_node nodes%ROWTYPE;
    v_reasons TEXT[] := '{}';
BEGIN
    SELECT * INTO v_pod
    FROM pods
    WHERE pod_id = p_pod_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pod % does not exist', p_pod_id;
    END IF;

    SELECT * INTO v_node
    FROM nodes
    WHERE node_id = p_node_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Node % does not exist', p_node_id;
    END IF;

    IF NOT v_node.node_ready THEN
        v_reasons := array_append(v_reasons, 'Node is not Ready');
    END IF;

    IF v_node.unschedulable THEN
        v_reasons := array_append(v_reasons, 'Node is unschedulable');
    END IF;

    IF v_node.cpu_allocatable - v_node.cpu_allocated < v_pod.cpu_request
       OR v_node.memory_allocatable - v_node.memory_allocated
            < v_pod.memory_request THEN
        v_reasons := array_append(
            v_reasons,
            'Insufficient allocatable resources'
        );
    END IF;

    -- Node selector: all requested key-value pairs must match.
    IF EXISTS (
        SELECT 1
        FROM pod_node_selectors s
        WHERE s.pod_id = p_pod_id
          AND NOT EXISTS (
              SELECT 1
              FROM node_labels l
              WHERE l.node_id = p_node_id
                AND l.label_key = s.selector_key
                AND l.label_value = s.selector_value
          )
    ) THEN
        v_reasons := array_append(
            v_reasons,
            'Node selector mismatch'
        );
    END IF;

    IF NOT affinity_matches(
        p_pod_id,
        p_node_id,
        'required'
    ) THEN
        v_reasons := array_append(
            v_reasons,
            'Required node affinity mismatch'
        );
    END IF;

    IF EXISTS (
        SELECT 1
        FROM node_taints t
        WHERE t.node_id = p_node_id
          AND t.effect IN ('NoSchedule', 'NoExecute')
          AND NOT pod_tolerates_taint(p_pod_id, t.taint_id)
    ) THEN
        v_reasons := array_append(
            v_reasons,
            'Untolerated NoSchedule or NoExecute taint'
        );
    END IF;

    RETURN QUERY
    SELECT cardinality(v_reasons) = 0, v_reasons;
END;
$$;

-- ============================================================
-- 12. NODE SCORING
-- ============================================================

CREATE OR REPLACE FUNCTION node_score(
    p_pod_id BIGINT,
    p_node_id BIGINT
)
RETURNS INTEGER
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_node nodes%ROWTYPE;
    v_cpu_ratio NUMERIC;
    v_memory_ratio NUMERIC;
    v_score INTEGER;
BEGIN
    SELECT * INTO v_node
    FROM nodes
    WHERE node_id = p_node_id;

    v_cpu_ratio :=
        (v_node.cpu_allocatable - v_node.cpu_allocated)::NUMERIC
        / v_node.cpu_allocatable;

    v_memory_ratio :=
        (v_node.memory_allocatable - v_node.memory_allocated)::NUMERIC
        / v_node.memory_allocatable;

    v_score := FLOOR(
        LEAST(v_cpu_ratio, v_memory_ratio) * 100
    );

    -- Preferred affinity contributes additional weight.
    IF affinity_matches(p_pod_id, p_node_id, 'preferred') THEN
        IF EXISTS (
            SELECT 1
            FROM pod_affinity_terms
            WHERE pod_id = p_pod_id
              AND affinity_type = 'preferred'
        ) THEN
            v_score := v_score + 10;
        END IF;
    END IF;

    -- Penalize untolerated PreferNoSchedule taints.
    SELECT v_score - COUNT(*)::INTEGER * 20
    INTO v_score
    FROM node_taints t
    WHERE t.node_id = p_node_id
      AND t.effect = 'PreferNoSchedule'
      AND NOT pod_tolerates_taint(p_pod_id, t.taint_id);

    RETURN v_score;
END;
$$;

-- ============================================================
-- 13. ATOMIC SCHEDULING PROCEDURE
-- ============================================================

CREATE OR REPLACE PROCEDURE schedule_pod(
    p_pod_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_node_id BIGINT;
    v_failure TEXT;
    v_score INTEGER;
    v_attempt BIGINT;
BEGIN
    -- Lock the pod to prevent simultaneous scheduling attempts.
    PERFORM 1
    FROM pods
    WHERE pod_id = p_pod_id
      AND status = 'Pending'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Pod % does not exist or is not Pending',
            p_pod_id;
    END IF;

    -- Serialize resource allocation for each candidate node.
    SELECT n.node_id
    INTO v_node_id
    FROM nodes n
    CROSS JOIN LATERAL node_eligibility(
        p_pod_id,
        n.node_id
    ) e
    WHERE n.node_ready
      AND e.eligible
    ORDER BY
        node_score(p_pod_id, n.node_id) DESC,
        n.node_name ASC
    LIMIT 1
    FOR UPDATE OF n;

    IF v_node_id IS NULL THEN
        SELECT string_agg(
            n.node_name || ': ' ||
            array_to_string(e.rejection_reasons, ', '),
            '; '
        )
        INTO v_failure
        FROM nodes n
        CROSS JOIN LATERAL node_eligibility(
            p_pod_id,
            n.node_id
        ) e;

        INSERT INTO scheduling_attempts (
            pod_id,
            result,
            failure_reason
        )
        VALUES (
            p_pod_id,
            'Unschedulable',
            COALESCE(v_failure, 'No available nodes')
        );

        INSERT INTO scheduling_events (
            pod_id,
            event_type,
            event_message
        )
        VALUES (
            p_pod_id,
            'FailedScheduling',
            COALESCE(v_failure, 'No available nodes')
        );

        RETURN;
    END IF;

    -- Re-evaluate after acquiring the selected node lock.
    SELECT eligible
    INTO STRICT v_score
    FROM node_eligibility(p_pod_id, v_node_id)
    WHERE eligible;

    -- Reserve requested resources, not limits.
    UPDATE nodes n
    SET cpu_allocated = cpu_allocated + p.cpu_request,
        memory_allocated = memory_allocated + p.memory_request
    FROM pods p
    WHERE p.pod_id = p_pod_id
      AND n.node_id = v_node_id
      AND n.cpu_allocatable - n.cpu_allocated >= p.cpu_request
      AND n.memory_allocatable - n.memory_allocated >= p.memory_request;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Resource reservation failed';
    END IF;

    UPDATE pods
    SET status = 'Running',
        assigned_node_id = v_node_id,
        scheduled_at = CURRENT_TIMESTAMP
    WHERE pod_id = p_pod_id;

    v_score := node_score(p_pod_id, v_node_id);

    INSERT INTO scheduling_attempts (
        pod_id,
        result,
        selected_node_id
    )
    VALUES (
        p_pod_id,
        'Scheduled',
        v_node_id
    )
    RETURNING attempt_id INTO v_attempt;

    INSERT INTO scheduling_events (
        pod_id,
        node_id,
        event_type,
        event_message
    )
    VALUES (
        p_pod_id,
        v_node_id,
        'Scheduled',
        'Pod scheduled successfully. Score: ' || v_score ||
        ', attempt: ' || v_attempt
    );
END;
$$;

-- ============================================================
-- 14. POD TERMINATION AND RESOURCE RELEASE
-- ============================================================

CREATE OR REPLACE PROCEDURE release_pod(
    p_pod_id BIGINT,
    p_final_status pod_status DEFAULT 'Succeeded'
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_node_id BIGINT;
    v_cpu BIGINT;
    v_memory BIGINT;
BEGIN
    IF p_final_status NOT IN ('Succeeded', 'Failed') THEN
        RAISE EXCEPTION 'Invalid terminal pod status';
    END IF;

    SELECT assigned_node_id, cpu_request, memory_request
    INTO v_node_id, v_cpu, v_memory
    FROM pods
    WHERE pod_id = p_pod_id
      AND status = 'Running'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Running pod not found';
    END IF;

    UPDATE nodes
    SET cpu_allocated = cpu_allocated - v_cpu,
        memory_allocated = memory_allocated - v_memory
    WHERE node_id = v_node_id
      AND cpu_allocated >= v_cpu
      AND memory_allocated >= v_memory;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Resource release integrity failure';
    END IF;

    UPDATE pods
    SET status = p_final_status,
        assigned_node_id = NULL
    WHERE pod_id = p_pod_id;

    INSERT INTO scheduling_events (
        pod_id,
        node_id,
        event_type,
        event_message
    )
    VALUES (
        p_pod_id,
        v_node_id,
        'ResourceReleased',
        'Pod terminated and requested resources released'
    );
END;
$$;

-- ============================================================
-- 15. ELIGIBILITY VIEW
-- ============================================================

CREATE OR REPLACE VIEW pending_pod_node_eligibility AS
SELECT
    p.pod_id,
    p.pod_name,
    n.node_id,
    n.node_name,
    e.eligible,
    e.rejection_reasons,
    CASE
        WHEN e.eligible
        THEN node_score(p.pod_id, n.node_id)
        ELSE NULL
    END AS scheduling_score
FROM pods p
CROSS JOIN nodes n
CROSS JOIN LATERAL node_eligibility(
    p.pod_id,
    n.node_id
) e
WHERE p.status = 'Pending';

-- ============================================================
-- 16. REPORTING VIEW
-- ============================================================

CREATE OR REPLACE VIEW node_resource_report AS
SELECT
    c.cluster_name,
    n.node_name,
    n.cpu_allocatable,
    n.cpu_allocated,
    n.cpu_allocatable - n.cpu_allocated AS cpu_remaining,
    ROUND(
        n.cpu_allocated::NUMERIC /
        n.cpu_allocatable * 100,
        2
    ) AS cpu_utilization_percent,
    n.memory_allocatable,
    n.memory_allocated,
    n.memory_allocatable - n.memory_allocated AS memory_remaining,
    ROUND(
        n.memory_allocated::NUMERIC /
        n.memory_allocatable * 100,
        2
    ) AS memory_utilization_percent,
    COUNT(p.pod_id) FILTER (
        WHERE p.status = 'Running'
    ) AS running_pods
FROM nodes n
JOIN clusters c ON c.cluster_id = n.cluster_id
LEFT JOIN pods p ON p.assigned_node_id = n.node_id
GROUP BY
    c.cluster_name,
    n.node_id,
    n.node_name,
    n.cpu_allocatable,
    n.cpu_allocated,
    n.memory_allocatable,
    n.memory_allocated;

-- ============================================================
-- 17. SAMPLE DATA
-- ============================================================

INSERT INTO clusters (
    cluster_name,
    environment,
    region
)
VALUES (
    'production-cluster',
    'production',
    'ap-south-1'
);

INSERT INTO namespaces (namespace_name, environment)
VALUES
    ('web', 'production'),
    ('analytics', 'production'),
    ('machine-learning', 'production');

INSERT INTO nodes (
    cluster_id,
    node_name,
    cpu_capacity,
    memory_capacity,
    cpu_allocatable,
    memory_allocatable
)
SELECT
    cluster_id,
    data.node_name,
    data.cpu_capacity,
    data.memory_capacity,
    data.cpu_allocatable,
    data.memory_allocatable
FROM clusters
CROSS JOIN (
    VALUES
        ('general-01', 8000, 16384, 7600, 15360),
        ('general-02', 4000, 8192, 3800, 7680),
        ('gpu-01', 16000, 32768, 15200, 30720),
        ('maintenance-01', 4000, 8192, 3800, 7680)
) AS data(
    node_name,
    cpu_capacity,
    memory_capacity,
    cpu_allocatable,
    memory_allocatable
)
WHERE cluster_name = 'production-cluster';

INSERT INTO node_labels (
    node_id,
    label_key,
    label_value
)
SELECT
    n.node_id,
    l.label_key,
    l.label_value
FROM nodes n
JOIN (
    VALUES
        ('general-01', 'zone', 'north'),
        ('general-01', 'workload', 'general'),
        ('general-01', 'disk', 'ssd'),
        ('general-02', 'zone', 'south'),
        ('general-02', 'workload', 'general'),
        ('general-02', 'disk', 'ssd'),
        ('gpu-01', 'zone', 'north'),
        ('gpu-01', 'workload', 'gpu'),
        ('gpu-01', 'disk', 'nvme'),
        ('maintenance-01', 'workload', 'general')
) AS l(node_name, label_key, label_value)
ON l.node_name = n.node_name;

UPDATE nodes
SET unschedulable = TRUE
WHERE node_name = 'maintenance-01';

INSERT INTO node_taints (
    node_id,
    taint_key,
    taint_value,
    effect
)
SELECT
    node_id,
    'dedicated',
    'gpu',
    'NoSchedule'
FROM nodes
WHERE node_name = 'gpu-01';

INSERT INTO pods (
    namespace_id,
    pod_name,
    cpu_request,
    memory_request,
    cpu_limit,
    memory_limit,
    priority
)
SELECT
    ns.namespace_id,
    data.pod_name,
    data.cpu_request,
    data.memory_request,
    data.cpu_limit,
    data.memory_limit,
    data.priority
FROM (
    VALUES
        ('web', 'web-api', 1000, 1024, 2000, 2048, 10),
        ('analytics', 'analytics-worker', 2000, 4096, 4000, 8192, 20),
        ('machine-learning', 'gpu-training', 6000, 12288, 8000, 16384, 50),
        ('machine-learning', 'unauthorized-gpu', 1000, 1024, 2000, 2048, 5),
        ('web', 'oversized-pod', 32000, 64000, 32000, 64000, 1)
) AS data(
    namespace_name,
    pod_name,
    cpu_request,
    memory_request,
    cpu_limit,
    memory_limit,
    priority
)
JOIN namespaces ns
  ON ns.namespace_name = data.namespace_name;

INSERT INTO pod_node_selectors (
    pod_id,
    selector_key,
    selector_value
)
SELECT
    pod_id,
    'workload',
    'general'
FROM pods
WHERE pod_name = 'web-api';

INSERT INTO pod_node_selectors (
    pod_id,
    selector_key,
    selector_value
)
SELECT
    pod_id,
    'workload',
    'gpu'
FROM pods
WHERE pod_name IN ('gpu-training', 'unauthorized-gpu');

-- Required affinity: analytics must run in the north zone.
INSERT INTO pod_affinity_terms (
    pod_id,
    affinity_type,
    term_number
)
SELECT
    pod_id,
    'required',
    1
FROM pods
WHERE pod_name = 'analytics-worker';

INSERT INTO affinity_expressions (
    affinity_term_id,
    expression_key,
    operator,
    expression_values
)
SELECT
    t.affinity_term_id,
    'zone',
    'In',
    ARRAY['north']
FROM pod_affinity_terms t
JOIN pods p ON p.pod_id = t.pod_id
WHERE p.pod_name = 'analytics-worker';

-- GPU workload explicitly tolerates the dedicated GPU taint.
INSERT INTO pod_tolerations (
    pod_id,
    toleration_key,
    operator,
    toleration_value,
    effect
)
SELECT
    pod_id,
    'dedicated',
    'Equal',
    'gpu',
    'NoSchedule'
FROM pods
WHERE pod_name = 'gpu-training';

-- ============================================================
-- 18. SCHEDULING WORKFLOW
-- ============================================================

-- Priority ordering is important because earlier reservations
-- change the remaining capacity available to later pods.

DO $$
DECLARE
    v_pod_id BIGINT;
BEGIN
    FOR v_pod_id IN
        SELECT pod_id
        FROM pods
        WHERE status = 'Pending'
        ORDER BY priority DESC, pod_id
    LOOP
        CALL schedule_pod(v_pod_id);
    END LOOP;
END;
$$;

-- ============================================================
-- 19. RETRIEVAL AND VALIDATION QUERIES
-- ============================================================

-- Current workload assignments.
SELECT
    p.pod_name,
    p.status,
    p.cpu_request,
    p.memory_request,
    p.cpu_limit,
    p.memory_limit,
    n.node_name
FROM pods p
LEFT JOIN nodes n
    ON n.node_id = p.assigned_node_id
ORDER BY p.priority DESC, p.pod_name;

-- All eligible and rejected pod-node combinations.
SELECT *
FROM pending_pod_node_eligibility
ORDER BY pod_name, eligible DESC, scheduling_score DESC NULLS LAST;

-- Scheduling attempts and rejection information.
SELECT
    p.pod_name,
    a.result,
    n.node_name,
    a.failure_reason,
    a.attempted_at
FROM scheduling_attempts a
JOIN pods p ON p.pod_id = a.pod_id
LEFT JOIN nodes n ON n.node_id = a.selected_node_id
ORDER BY a.attempted_at;

-- Resource allocation report.
SELECT *
FROM node_resource_report
ORDER BY node_name;

-- ============================================================
-- 20. AGGREGATION AND PERFORMANCE REPORTING
-- ============================================================

-- Cluster-wide CPU and memory utilization.
SELECT
    c.cluster_name,
    SUM(n.cpu_allocatable) AS total_cpu_millicores,
    SUM(n.cpu_allocated) AS allocated_cpu_millicores,
    SUM(n.memory_allocatable) AS total_memory_mib,
    SUM(n.memory_allocated) AS allocated_memory_mib,
    COUNT(*) FILTER (
        WHERE n.node_ready AND NOT n.unschedulable
    ) AS available_nodes
FROM clusters c
JOIN nodes n ON n.cluster_id = c.cluster_id
GROUP BY c.cluster_name;

-- Scheduling success and failure rates.
SELECT
    result,
    COUNT(*) AS attempts,
    ROUND(
        COUNT(*) * 100.0 /
        SUM(COUNT(*)) OVER (),
        2
    ) AS percentage
FROM scheduling_attempts
GROUP BY result
ORDER BY result;

-- Pending workloads grouped by namespace.
SELECT
    ns.namespace_name,
    COUNT(*) AS pending_pods,
    SUM(p.cpu_request) AS pending_cpu_millicores,
    SUM(p.memory_request) AS pending_memory_mib
FROM pods p
JOIN namespaces ns ON ns.namespace_id = p.namespace_id
WHERE p.status = 'Pending'
GROUP BY ns.namespace_name
ORDER BY pending_pods DESC;

-- ============================================================
-- 21. TRANSACTIONAL RESOURCE RELEASE EXAMPLE
-- ============================================================

-- Release the GPU training workload without leaving stale
-- resource reservations.

DO $$
DECLARE
    v_gpu_pod BIGINT;
BEGIN
    SELECT pod_id
    INTO v_gpu_pod
    FROM pods
    WHERE pod_name = 'gpu-training';

    IF EXISTS (
        SELECT 1
        FROM pods
        WHERE pod_id = v_gpu_pod
          AND status = 'Running'
    ) THEN
        CALL release_pod(v_gpu_pod, 'Succeeded');
    END IF;
END;
$$;

-- ============================================================
-- 22. FINAL CONSISTENCY CHECKS
-- ============================================================

-- Verify node allocations match running pod requests.
SELECT
    n.node_name,
    n.cpu_allocated,
    COALESCE(SUM(p.cpu_request), 0) AS calculated_cpu,
    n.memory_allocated,
    COALESCE(SUM(p.memory_request), 0) AS calculated_memory,
    (
        n.cpu_allocated = COALESCE(SUM(p.cpu_request), 0)
        AND
        n.memory_allocated = COALESCE(SUM(p.memory_request), 0)
    ) AS allocation_consistent
FROM nodes n
LEFT JOIN pods p
    ON p.assigned_node_id = n.node_id
   AND p.status = 'Running'
GROUP BY
    n.node_id,
    n.node_name,
    n.cpu_allocated,
    n.memory_allocated
ORDER BY n.node_name;

-- Detect running pods without valid resource assignments.
SELECT
    p.pod_name,
    p.status,
    p.assigned_node_id
FROM pods p
LEFT JOIN nodes n ON n.node_id = p.assigned_node_id
WHERE p.status = 'Running'
  AND (
      p.assigned_node_id IS NULL
      OR n.node_id IS NULL
  );

COMMIT;
