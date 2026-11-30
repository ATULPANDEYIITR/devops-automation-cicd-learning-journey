/*
===============================================================================
INFRASTRUCTURE AS CODE MANAGEMENT DATABASE
Terraform Infrastructure Provisioning + Ansible Configuration Automation
PostgreSQL 15+

Domain:
    Organizations
    Repositories
    Environments
    Terraform resources
    Infrastructure plans
    Infrastructure runs
    Ansible inventories
    Managed hosts
    Configuration tasks
    Configuration runs
    Drift detection
    Infrastructure policies
    Deployment audit

The database separates desired infrastructure state, observed infrastructure
state, and host configuration state.

The script is designed for a dedicated database and creates the iac schema.
===============================================================================
*/

BEGIN;

CREATE SCHEMA IF NOT EXISTS iac;

SET search_path TO iac, public;


-- ============================================================================
-- ENUMERATIONS
-- ============================================================================

CREATE TYPE resource_action AS ENUM (
    'CREATE',
    'UPDATE',
    'DELETE',
    'REPLACE',
    'NO_CHANGE'
);

CREATE TYPE deployment_status AS ENUM (
    'PLANNED',
    'APPROVED',
    'RUNNING',
    'SUCCEEDED',
    'FAILED',
    'CANCELLED'
);

CREATE TYPE configuration_status AS ENUM (
    'PENDING',
    'RUNNING',
    'APPLIED',
    'FAILED',
    'SKIPPED'
);

CREATE TYPE drift_status AS ENUM (
    'IN_SYNC',
    'DRIFTED',
    'UNKNOWN'
);

CREATE TYPE task_type AS ENUM (
    'PACKAGE_INSTALL',
    'SERVICE_START',
    'SERVICE_STOP',
    'FILE_CONFIGURATION',
    'USER_MANAGEMENT',
    'SECURITY_HARDENING'
);


-- ============================================================================
-- ORGANIZATIONS AND PROJECTS
-- ============================================================================

CREATE TABLE organizations (
    organization_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organization_name VARCHAR(150) NOT NULL UNIQUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT organization_name_not_empty
        CHECK (LENGTH(TRIM(organization_name)) > 0)
);


CREATE TABLE repositories (
    repository_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    organization_id BIGINT NOT NULL
        REFERENCES organizations(organization_id),

    repository_name VARCHAR(150) NOT NULL,
    repository_url TEXT NOT NULL,
    default_branch VARCHAR(100) NOT NULL DEFAULT 'main',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (organization_id, repository_name),

    CHECK (repository_name <> ''),
    CHECK (default_branch <> '')
);


CREATE TABLE environments (
    environment_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    repository_id BIGINT NOT NULL
        REFERENCES repositories(repository_id),

    environment_name VARCHAR(50) NOT NULL,
    cloud_provider VARCHAR(50) NOT NULL,
    region VARCHAR(100) NOT NULL,

    is_production BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (repository_id, environment_name),

    CHECK (environment_name <> ''),
    CHECK (region <> '')
);


-- ============================================================================
-- TERRAFORM RESOURCE MODEL
-- ============================================================================

CREATE TABLE terraform_resources (
    resource_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),

    resource_address VARCHAR(300) NOT NULL,
    resource_type VARCHAR(150) NOT NULL,

    desired_attributes JSONB NOT NULL DEFAULT '{}'::JSONB,
    observed_attributes JSONB NOT NULL DEFAULT '{}'::JSONB,

    current_action resource_action NOT NULL DEFAULT 'NO_CHANGE',

    drift_state drift_status NOT NULL DEFAULT 'UNKNOWN',

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (environment_id, resource_address),

    CHECK (resource_address <> ''),
    CHECK (resource_type <> ''),
    CHECK (jsonb_typeof(desired_attributes) = 'object'),
    CHECK (jsonb_typeof(observed_attributes) = 'object')
);


CREATE TABLE resource_dependencies (
    resource_id BIGINT NOT NULL
        REFERENCES terraform_resources(resource_id)
        ON DELETE CASCADE,

    depends_on_resource_id BIGINT NOT NULL
        REFERENCES terraform_resources(resource_id)
        ON DELETE CASCADE,

    PRIMARY KEY (resource_id, depends_on_resource_id),

    CHECK (resource_id <> depends_on_resource_id)
);


-- ============================================================================
-- TERRAFORM PLAN AND DEPLOYMENT RUNS
-- ============================================================================

CREATE TABLE infrastructure_plans (
    plan_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),

    plan_reference UUID NOT NULL UNIQUE DEFAULT gen_random_uuid(),

    plan_hash CHAR(64) NOT NULL,

    status deployment_status NOT NULL DEFAULT 'PLANNED',

    resources_to_create INTEGER NOT NULL DEFAULT 0,
    resources_to_update INTEGER NOT NULL DEFAULT 0,
    resources_to_delete INTEGER NOT NULL DEFAULT 0,
    resources_to_replace INTEGER NOT NULL DEFAULT 0,

    plan_document JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    approved_at TIMESTAMPTZ,

    CHECK (resources_to_create >= 0),
    CHECK (resources_to_update >= 0),
    CHECK (resources_to_delete >= 0),
    CHECK (resources_to_replace >= 0),
    CHECK (jsonb_typeof(plan_document) = 'object')
);


CREATE TABLE infrastructure_runs (
    run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    plan_id BIGINT NOT NULL
        REFERENCES infrastructure_plans(plan_id),

    execution_number INTEGER NOT NULL,

    status deployment_status NOT NULL DEFAULT 'PLANNED',

    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,

    error_message TEXT,

    UNIQUE (plan_id, execution_number),

    CHECK (execution_number > 0),
    CHECK (
        completed_at IS NULL
        OR started_at IS NULL
        OR completed_at >= started_at
    )
);


-- ============================================================================
-- INFRASTRUCTURE GOVERNANCE POLICIES
-- ============================================================================

CREATE TABLE infrastructure_policies (
    policy_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),

    policy_name VARCHAR(150) NOT NULL,

    allow_deletion BOOLEAN NOT NULL DEFAULT FALSE,
    allow_replacement BOOLEAN NOT NULL DEFAULT FALSE,
    require_approval BOOLEAN NOT NULL DEFAULT TRUE,

    restricted_resource_types TEXT[] NOT NULL DEFAULT '{}',

    maximum_resources INTEGER NOT NULL DEFAULT 500,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (environment_id, policy_name),

    CHECK (maximum_resources > 0)
);


CREATE TABLE policy_evaluations (
    evaluation_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    plan_id BIGINT NOT NULL
        REFERENCES infrastructure_plans(plan_id),

    policy_id BIGINT NOT NULL
        REFERENCES infrastructure_policies(policy_id),

    passed BOOLEAN NOT NULL,

    violations JSONB NOT NULL DEFAULT '[]'::JSONB,

    evaluated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (jsonb_typeof(violations) = 'array')
);


-- ============================================================================
-- ANSIBLE INVENTORY AND HOSTS
-- ============================================================================

CREATE TABLE ansible_inventories (
    inventory_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),

    inventory_name VARCHAR(150) NOT NULL,

    inventory_version INTEGER NOT NULL DEFAULT 1,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (environment_id, inventory_name),

    CHECK (inventory_version > 0)
);


CREATE TABLE managed_hosts (
    host_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    inventory_id BIGINT NOT NULL
        REFERENCES ansible_inventories(inventory_id),

    hostname VARCHAR(150) NOT NULL,
    private_ip INET NOT NULL,

    ansible_user VARCHAR(100) NOT NULL DEFAULT 'automation',

    host_group VARCHAR(100) NOT NULL,

    configuration_state configuration_status
        NOT NULL DEFAULT 'PENDING',

    last_configured_at TIMESTAMPTZ,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (inventory_id, hostname),
    UNIQUE (inventory_id, private_ip),

    CHECK (hostname <> ''),
    CHECK (host_group <> '')
);


CREATE TABLE host_groups (
    group_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    inventory_id BIGINT NOT NULL
        REFERENCES ansible_inventories(inventory_id),

    group_name VARCHAR(100) NOT NULL,

    UNIQUE (inventory_id, group_name)
);


CREATE TABLE host_group_members (
    group_id BIGINT NOT NULL
        REFERENCES host_groups(group_id)
        ON DELETE CASCADE,

    host_id BIGINT NOT NULL
        REFERENCES managed_hosts(host_id)
        ON DELETE CASCADE,

    PRIMARY KEY (group_id, host_id)
);


-- ============================================================================
-- ANSIBLE CONFIGURATION TASKS
-- ============================================================================

CREATE TABLE configuration_tasks (
    task_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    inventory_id BIGINT NOT NULL
        REFERENCES ansible_inventories(inventory_id),

    task_name VARCHAR(150) NOT NULL,

    task_category task_type NOT NULL,

    target_group VARCHAR(100) NOT NULL,

    desired_state JSONB NOT NULL,

    execution_order INTEGER NOT NULL DEFAULT 100,

    idempotent BOOLEAN NOT NULL DEFAULT TRUE,

    active BOOLEAN NOT NULL DEFAULT TRUE,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    UNIQUE (inventory_id, task_name),

    CHECK (execution_order >= 0),
    CHECK (jsonb_typeof(desired_state) = 'object')
);


CREATE TABLE configuration_runs (
    configuration_run_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    inventory_id BIGINT NOT NULL
        REFERENCES ansible_inventories(inventory_id),

    infrastructure_run_id BIGINT
        REFERENCES infrastructure_runs(run_id),

    execution_number INTEGER NOT NULL,

    status deployment_status NOT NULL DEFAULT 'PLANNED',

    started_at TIMESTAMPTZ,
    completed_at TIMESTAMPTZ,

    CHECK (execution_number > 0),
    UNIQUE (inventory_id, execution_number)
);


CREATE TABLE configuration_task_results (
    result_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    configuration_run_id BIGINT NOT NULL
        REFERENCES configuration_runs(configuration_run_id),

    task_id BIGINT NOT NULL
        REFERENCES configuration_tasks(task_id),

    host_id BIGINT NOT NULL
        REFERENCES managed_hosts(host_id),

    status configuration_status NOT NULL,

    changed BOOLEAN NOT NULL DEFAULT FALSE,

    execution_output TEXT,

    error_message TEXT,

    executed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);


-- ============================================================================
-- HOST CONFIGURATION STATE
-- ============================================================================

CREATE TABLE host_packages (
    host_id BIGINT NOT NULL
        REFERENCES managed_hosts(host_id)
        ON DELETE CASCADE,

    package_name VARCHAR(150) NOT NULL,

    desired BOOLEAN NOT NULL DEFAULT TRUE,
    installed BOOLEAN NOT NULL DEFAULT FALSE,

    version VARCHAR(100),

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    PRIMARY KEY (host_id, package_name)
);


CREATE TABLE host_services (
    host_id BIGINT NOT NULL
        REFERENCES managed_hosts(host_id)
        ON DELETE CASCADE,

    service_name VARCHAR(150) NOT NULL,

    desired_running BOOLEAN NOT NULL DEFAULT TRUE,
    observed_running BOOLEAN NOT NULL DEFAULT FALSE,

    enabled_at_boot BOOLEAN NOT NULL DEFAULT TRUE,

    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    PRIMARY KEY (host_id, service_name)
);


-- ============================================================================
-- DRIFT MANAGEMENT
-- ============================================================================

CREATE TABLE drift_reports (
    drift_report_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),

    resource_id BIGINT
        REFERENCES terraform_resources(resource_id),

    host_id BIGINT
        REFERENCES managed_hosts(host_id),

    component VARCHAR(30) NOT NULL,

    drift_detected BOOLEAN NOT NULL,

    expected_state JSONB NOT NULL,
    actual_state JSONB NOT NULL,

    detected_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (component IN ('TERRAFORM', 'ANSIBLE')),

    CHECK (
        resource_id IS NOT NULL
        OR host_id IS NOT NULL
    ),

    CHECK (jsonb_typeof(expected_state) = 'object'),
    CHECK (jsonb_typeof(actual_state) = 'object')
);


-- ============================================================================
-- AUDIT LOG
-- ============================================================================

CREATE TABLE deployment_audit (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    environment_id BIGINT NOT NULL
        REFERENCES environments(environment_id),

    component VARCHAR(30) NOT NULL,

    operation VARCHAR(100) NOT NULL,

    status VARCHAR(30) NOT NULL,

    details JSONB NOT NULL DEFAULT '{}'::JSONB,

    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CHECK (component IN ('TERRAFORM', 'ANSIBLE', 'GOVERNANCE')),

    CHECK (jsonb_typeof(details) = 'object')
);


-- ============================================================================
-- PERFORMANCE INDEXES
-- ============================================================================

CREATE INDEX idx_resources_environment
    ON terraform_resources(environment_id);

CREATE INDEX idx_resources_drift
    ON terraform_resources(drift_state);

CREATE INDEX idx_plans_environment_status
    ON infrastructure_plans(environment_id, status);

CREATE INDEX idx_runs_status
    ON infrastructure_runs(status);

CREATE INDEX idx_hosts_inventory_group
    ON managed_hosts(inventory_id, host_group);

CREATE INDEX idx_configuration_results_run
    ON configuration_task_results(configuration_run_id, status);

CREATE INDEX idx_drift_environment_date
    ON drift_reports(environment_id, detected_at DESC);

CREATE INDEX idx_audit_environment_date
    ON deployment_audit(environment_id, created_at DESC);

CREATE INDEX idx_plan_document
    ON infrastructure_plans USING GIN(plan_document);


-- ============================================================================
-- AUDIT TRIGGER
-- ============================================================================

CREATE OR REPLACE FUNCTION update_modified_timestamp()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at = NOW();
    RETURN NEW;
END;
$$;


CREATE TRIGGER trg_resource_updated
BEFORE UPDATE ON terraform_resources
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();


CREATE TRIGGER trg_package_updated
BEFORE UPDATE ON host_packages
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();


CREATE TRIGGER trg_service_updated
BEFORE UPDATE ON host_services
FOR EACH ROW
EXECUTE FUNCTION update_modified_timestamp();


-- ============================================================================
-- PLAN POLICY EVALUATION FUNCTION
-- ============================================================================

CREATE OR REPLACE FUNCTION evaluate_infrastructure_plan(
    p_plan_id BIGINT,
    p_policy_id BIGINT
)
RETURNS TABLE (
    policy_passed BOOLEAN,
    violation_list JSONB
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_plan infrastructure_plans%ROWTYPE;
    v_policy infrastructure_policies%ROWTYPE;
    v_environment BIGINT;
    v_violations JSONB := '[]'::JSONB;
    v_total_resources INTEGER;
BEGIN

    SELECT *
    INTO v_plan
    FROM infrastructure_plans
    WHERE plan_id = p_plan_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan % does not exist', p_plan_id;
    END IF;

    SELECT *
    INTO v_policy
    FROM infrastructure_policies
    WHERE policy_id = p_policy_id
      AND active = TRUE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Active policy % not found', p_policy_id;
    END IF;

    IF v_plan.environment_id <> v_policy.environment_id THEN
        RAISE EXCEPTION 'Plan and policy environments do not match';
    END IF;

    v_environment := v_plan.environment_id;

    v_total_resources :=
        v_plan.resources_to_create +
        v_plan.resources_to_update +
        v_plan.resources_to_delete +
        v_plan.resources_to_replace;

    IF v_total_resources > v_policy.maximum_resources THEN
        v_violations := v_violations || jsonb_build_array(
            'Maximum infrastructure resource limit exceeded'
        );
    END IF;

    IF (
        v_plan.resources_to_delete > 0
        AND NOT v_policy.allow_deletion
    ) THEN
        v_violations := v_violations || jsonb_build_array(
            'Resource deletion is prohibited'
        );
    END IF;

    IF (
        v_plan.resources_to_replace > 0
        AND NOT v_policy.allow_replacement
    ) THEN
        v_violations := v_violations || jsonb_build_array(
            'Resource replacement is prohibited'
        );
    END IF;

    IF EXISTS (
        SELECT 1
        FROM terraform_resources r
        WHERE r.environment_id = v_environment
          AND r.resource_type = ANY(
              v_policy.restricted_resource_types
          )
          AND r.current_action <> 'NO_CHANGE'
    ) THEN
        v_violations := v_violations || jsonb_build_array(
            'Restricted resource type detected'
        );
    END IF;

    RETURN QUERY
    SELECT
        jsonb_array_length(v_violations) = 0,
        v_violations;
END;
$$;


-- ============================================================================
-- PLAN APPROVAL PROCEDURE
-- ============================================================================

CREATE OR REPLACE PROCEDURE approve_infrastructure_plan(
    p_plan_id BIGINT,
    p_policy_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_passed BOOLEAN;
    v_violations JSONB;
    v_environment BIGINT;
BEGIN

    SELECT environment_id
    INTO v_environment
    FROM infrastructure_plans
    WHERE plan_id = p_plan_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan not found';
    END IF;

    SELECT policy_passed, violation_list
    INTO v_passed, v_violations
    FROM evaluate_infrastructure_plan(
        p_plan_id,
        p_policy_id
    );

    INSERT INTO policy_evaluations (
        plan_id,
        policy_id,
        passed,
        violations
    )
    VALUES (
        p_plan_id,
        p_policy_id,
        v_passed,
        v_violations
    );

    IF NOT v_passed THEN
        UPDATE infrastructure_plans
        SET status = 'FAILED'
        WHERE plan_id = p_plan_id;

        INSERT INTO deployment_audit (
            environment_id,
            component,
            operation,
            status,
            details
        )
        VALUES (
            v_environment,
            'GOVERNANCE',
            'PLAN_APPROVAL',
            'REJECTED',
            jsonb_build_object(
                'plan_id', p_plan_id,
                'violations', v_violations
            )
        );

        RETURN;
    END IF;

    UPDATE infrastructure_plans
    SET
        status = 'APPROVED',
        approved_at = NOW()
    WHERE plan_id = p_plan_id
      AND status = 'PLANNED';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Only planned infrastructure can be approved';
    END IF;

    INSERT INTO deployment_audit (
        environment_id,
        component,
        operation,
        status,
        details
    )
    VALUES (
        v_environment,
        'GOVERNANCE',
        'PLAN_APPROVAL',
        'APPROVED',
        jsonb_build_object('plan_id', p_plan_id)
    );
END;
$$;


-- ============================================================================
-- DEPLOYMENT EXECUTION PROCEDURE
-- ============================================================================

CREATE OR REPLACE PROCEDURE start_infrastructure_run(
    p_plan_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_environment BIGINT;
    v_run_number INTEGER;
    v_run_id BIGINT;
BEGIN

    SELECT environment_id
    INTO v_environment
    FROM infrastructure_plans
    WHERE plan_id = p_plan_id
      AND status = 'APPROVED'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Plan must be approved before execution';
    END IF;

    SELECT COALESCE(MAX(execution_number), 0) + 1
    INTO v_run_number
    FROM infrastructure_runs
    WHERE plan_id = p_plan_id;

    INSERT INTO infrastructure_runs (
        plan_id,
        execution_number,
        status,
        started_at
    )
    VALUES (
        p_plan_id,
        v_run_number,
        'RUNNING',
        NOW()
    )
    RETURNING run_id INTO v_run_id;

    UPDATE infrastructure_plans
    SET status = 'RUNNING'
    WHERE plan_id = p_plan_id;

    INSERT INTO deployment_audit (
        environment_id,
        component,
        operation,
        status,
        details
    )
    VALUES (
        v_environment,
        'TERRAFORM',
        'INFRASTRUCTURE_APPLY',
        'RUNNING',
        jsonb_build_object(
            'plan_id', p_plan_id,
            'run_id', v_run_id
        )
    );
END;
$$;


-- ============================================================================
-- DEPLOYMENT COMPLETION PROCEDURE
-- ============================================================================

CREATE OR REPLACE PROCEDURE complete_infrastructure_run(
    p_run_id BIGINT,
    p_success BOOLEAN,
    p_error_message TEXT DEFAULT NULL
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_plan_id BIGINT;
    v_environment BIGINT;
    v_status deployment_status;
BEGIN

    SELECT
        r.plan_id,
        p.environment_id,
        r.status
    INTO
        v_plan_id,
        v_environment,
        v_status
    FROM infrastructure_runs r
    JOIN infrastructure_plans p
        ON p.plan_id = r.plan_id
    WHERE r.run_id = p_run_id
    FOR UPDATE OF r, p;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Infrastructure run not found';
    END IF;

    IF v_status <> 'RUNNING' THEN
        RAISE EXCEPTION 'Only running executions can be completed';
    END IF;

    UPDATE infrastructure_runs
    SET
        status = CASE
            WHEN p_success THEN 'SUCCEEDED'::deployment_status
            ELSE 'FAILED'::deployment_status
        END,
        completed_at = NOW(),
        error_message = p_error_message
    WHERE run_id = p_run_id;

    UPDATE infrastructure_plans
    SET status = CASE
        WHEN p_success THEN 'SUCCEEDED'::deployment_status
        ELSE 'FAILED'::deployment_status
    END
    WHERE plan_id = v_plan_id;

    INSERT INTO deployment_audit (
        environment_id,
        component,
        operation,
        status,
        details
    )
    VALUES (
        v_environment,
        'TERRAFORM',
        'INFRASTRUCTURE_APPLY',
        CASE WHEN p_success THEN 'SUCCESS' ELSE 'FAILED' END,
        jsonb_build_object(
            'run_id', p_run_id,
            'error', p_error_message
        )
    );
END;
$$;


-- ============================================================================
-- ANSIBLE CONFIGURATION ELIGIBILITY
-- ============================================================================

CREATE OR REPLACE FUNCTION configuration_eligibility(
    p_inventory_id BIGINT
)
RETURNS TABLE (
    hostname VARCHAR,
    eligible BOOLEAN,
    reason TEXT
)
LANGUAGE sql
AS $$
    SELECT
        h.hostname,
        (
            i.active
            AND e.environment_id IS NOT NULL
            AND h.configuration_state <> 'RUNNING'
        ) AS eligible,
        CASE
            WHEN NOT i.active THEN 'Inventory is inactive'
            WHEN e.environment_id IS NULL THEN 'Environment unavailable'
            WHEN h.configuration_state = 'RUNNING'
                THEN 'Host already has a running configuration'
            ELSE 'Eligible for configuration'
        END AS reason
    FROM managed_hosts h
    JOIN ansible_inventories i
        ON i.inventory_id = h.inventory_id
    JOIN environments e
        ON e.environment_id = i.environment_id
    WHERE h.inventory_id = p_inventory_id;
$$;


-- ============================================================================
-- DRIFT REPORTING VIEW
-- ============================================================================

CREATE OR REPLACE VIEW infrastructure_drift_summary AS
SELECT
    e.environment_name,
    e.cloud_provider,
    COUNT(DISTINCT r.resource_id) FILTER (
        WHERE r.drift_state = 'DRIFTED'
    ) AS drifted_resources,

    COUNT(DISTINCT r.resource_id) FILTER (
        WHERE r.drift_state = 'IN_SYNC'
    ) AS synchronized_resources,

    COUNT(DISTINCT r.resource_id) FILTER (
        WHERE r.drift_state = 'UNKNOWN'
    ) AS unknown_resources

FROM environments e
LEFT JOIN terraform_resources r
    ON r.environment_id = e.environment_id
GROUP BY
    e.environment_id,
    e.environment_name,
    e.cloud_provider;


-- ============================================================================
-- ANSIBLE HOST STATUS VIEW
-- ============================================================================

CREATE OR REPLACE VIEW ansible_host_status AS
SELECT
    i.inventory_name,
    h.hostname,
    h.private_ip,
    h.host_group,
    h.configuration_state,

    COUNT(DISTINCT p.package_name) FILTER (
        WHERE p.desired = TRUE AND p.installed = TRUE
    ) AS installed_desired_packages,

    COUNT(DISTINCT p.package_name) FILTER (
        WHERE p.desired = TRUE AND p.installed = FALSE
    ) AS missing_packages,

    COUNT(DISTINCT s.service_name) FILTER (
        WHERE s.desired_running = TRUE
          AND s.observed_running = FALSE
    ) AS stopped_services

FROM managed_hosts h
JOIN ansible_inventories i
    ON i.inventory_id = h.inventory_id
LEFT JOIN host_packages p
    ON p.host_id = h.host_id
LEFT JOIN host_services s
    ON s.host_id = h.host_id
GROUP BY
    i.inventory_name,
    h.host_id,
    h.hostname,
    h.private_ip,
    h.host_group,
    h.configuration_state;


-- ============================================================================
-- SAMPLE ORGANIZATION AND REPOSITORY
-- ============================================================================

INSERT INTO organizations (organization_name)
VALUES ('Infrastructure Engineering')
RETURNING organization_id;


INSERT INTO repositories (
    organization_id,
    repository_name,
    repository_url,
    default_branch
)
SELECT
    organization_id,
    'terraform-ansible-platform',
    'https://example.org/infrastructure/terraform-ansible-platform',
    'main'
FROM organizations
WHERE organization_name = 'Infrastructure Engineering';


INSERT INTO environments (
    repository_id,
    environment_name,
    cloud_provider,
    region,
    is_production
)
SELECT
    repository_id,
    'production',
    'AWS',
    'ap-south-1',
    TRUE
FROM repositories
WHERE repository_name = 'terraform-ansible-platform';


-- ============================================================================
-- TERRAFORM RESOURCES
-- ============================================================================

INSERT INTO terraform_resources (
    environment_id,
    resource_address,
    resource_type,
    desired_attributes,
    observed_attributes,
    current_action,
    drift_state
)
SELECT
    environment_id,
    'aws_vpc.main',
    'aws_vpc',
    '{"cidr_block":"10.20.0.0/16"}'::JSONB,
    '{"cidr_block":"10.20.0.0/16"}'::JSONB,
    'NO_CHANGE',
    'IN_SYNC'
FROM environments
WHERE environment_name = 'production';


INSERT INTO terraform_resources (
    environment_id,
    resource_address,
    resource_type,
    desired_attributes,
    observed_attributes,
    current_action,
    drift_state
)
SELECT
    environment_id,
    'aws_subnet.application',
    'aws_subnet',
    '{"cidr_block":"10.20.1.0/24"}'::JSONB,
    '{"cidr_block":"10.20.1.0/24"}'::JSONB,
    'NO_CHANGE',
    'IN_SYNC'
FROM environments
WHERE environment_name = 'production';


INSERT INTO terraform_resources (
    environment_id,
    resource_address,
    resource_type,
    desired_attributes,
    observed_attributes,
    current_action,
    drift_state
)
SELECT
    environment_id,
    'aws_instance.application',
    'aws_instance',
    '{"instance_type":"t3.micro"}'::JSONB,
    '{"instance_type":"t3.small"}'::JSONB,
    'UPDATE',
    'DRIFTED'
FROM environments
WHERE environment_name = 'production';


-- ============================================================================
-- RESOURCE DEPENDENCIES
-- ============================================================================

INSERT INTO resource_dependencies (
    resource_id,
    depends_on_resource_id
)
SELECT
    child.resource_id,
    parent.resource_id
FROM terraform_resources child
JOIN terraform_resources parent
    ON parent.environment_id = child.environment_id
WHERE child.resource_address = 'aws_subnet.application'
  AND parent.resource_address = 'aws_vpc.main';


INSERT INTO resource_dependencies (
    resource_id,
    depends_on_resource_id
)
SELECT
    child.resource_id,
    parent.resource_id
FROM terraform_resources child
JOIN terraform_resources parent
    ON parent.environment_id = child.environment_id
WHERE child.resource_address = 'aws_instance.application'
  AND parent.resource_address = 'aws_subnet.application';


-- ============================================================================
-- INFRASTRUCTURE POLICY
-- ============================================================================

INSERT INTO infrastructure_policies (
    environment_id,
    policy_name,
    allow_deletion,
    allow_replacement,
    require_approval,
    restricted_resource_types,
    maximum_resources
)
SELECT
    environment_id,
    'production-protection',
    FALSE,
    FALSE,
    TRUE,
    ARRAY['aws_iam_access_key', 'aws_db_instance'],
    100
FROM environments
WHERE environment_name = 'production';


-- ============================================================================
-- INFRASTRUCTURE PLAN
-- ============================================================================

INSERT INTO infrastructure_plans (
    environment_id,
    plan_hash,
    resources_to_create,
    resources_to_update,
    resources_to_delete,
    resources_to_replace,
    plan_document
)
SELECT
    environment_id,
    repeat('a', 64),
    0,
    1,
    0,
    0,
    '{
        "format_version":"1.2",
        "terraform_version":"1.9.0",
        "resource_changes":[
            {
                "address":"aws_instance.application",
                "type":"aws_instance",
                "change":{
                    "actions":["update"]
                }
            }
        ]
    }'::JSONB
FROM environments
WHERE environment_name = 'production';


-- ============================================================================
-- PLAN APPROVAL
-- ============================================================================

CALL approve_infrastructure_plan(
    (
        SELECT plan_id
        FROM infrastructure_plans
        WHERE plan_hash = repeat('a', 64)
    ),
    (
        SELECT policy_id
        FROM infrastructure_policies
        WHERE policy_name = 'production-protection'
    )
);


-- ============================================================================
-- TERRAFORM EXECUTION TRANSACTION
-- ============================================================================

DO $$
DECLARE
    v_plan_id BIGINT;
    v_run_id BIGINT;
BEGIN

    SELECT plan_id
    INTO v_plan_id
    FROM infrastructure_plans
    WHERE plan_hash = repeat('a', 64);

    CALL start_infrastructure_run(v_plan_id);

    SELECT run_id
    INTO v_run_id
    FROM infrastructure_runs
    WHERE plan_id = v_plan_id
    ORDER BY execution_number DESC
    LIMIT 1;

    CALL complete_infrastructure_run(
        v_run_id,
        TRUE,
        NULL
    );

END;
$$;


-- ============================================================================
-- ANSIBLE INVENTORY
-- ============================================================================

INSERT INTO ansible_inventories (
    environment_id,
    inventory_name
)
SELECT
    environment_id,
    'production-inventory'
FROM environments
WHERE environment_name = 'production';


INSERT INTO managed_hosts (
    inventory_id,
    hostname,
    private_ip,
    ansible_user,
    host_group
)
SELECT
    inventory_id,
    'application-01',
    '10.20.1.10'::INET,
    'automation',
    'application'
FROM ansible_inventories
WHERE inventory_name = 'production-inventory';


INSERT INTO managed_hosts (
    inventory_id,
    hostname,
    private_ip,
    ansible_user,
    host_group
)
SELECT
    inventory_id,
    'application-02',
    '10.20.1.11'::INET,
    'automation',
    'application'
FROM ansible_inventories
WHERE inventory_name = 'production-inventory';


-- ============================================================================
-- HOST GROUP MEMBERSHIP
-- ============================================================================

INSERT INTO host_groups (
    inventory_id,
    group_name
)
SELECT
    inventory_id,
    'application'
FROM ansible_inventories
WHERE inventory_name = 'production-inventory';


INSERT INTO host_groups (
    inventory_id,
    group_name
)
SELECT
    inventory_id,
    'production'
FROM ansible_inventories
WHERE inventory_name = 'production-inventory';


INSERT INTO host_group_members (
    group_id,
    host_id
)
SELECT
    g.group_id,
    h.host_id
FROM host_groups g
JOIN managed_hosts h
    ON h.inventory_id = g.inventory_id
WHERE g.group_name = 'application';


INSERT INTO host_group_members (
    group_id,
    host_id
)
SELECT
    g.group_id,
    h.host_id
FROM host_groups g
JOIN managed_hosts h
    ON h.inventory_id = g.inventory_id
WHERE g.group_name = 'production';


-- ============================================================================
-- ANSIBLE CONFIGURATION TASK DEFINITIONS
-- ============================================================================

INSERT INTO configuration_tasks (
    inventory_id,
    task_name,
    task_category,
    target_group,
    desired_state,
    execution_order,
    idempotent
)
SELECT
    inventory_id,
    'install-nginx',
    'PACKAGE_INSTALL',
    'application',
    '{"package":"nginx","state":"present"}'::JSONB,
    10,
    TRUE
FROM ansible_inventories
WHERE inventory_name = 'production-inventory';


INSERT INTO configuration_tasks (
    inventory_id,
    task_name,
    task_category,
    target_group,
    desired_state,
    execution_order,
    idempotent
)
SELECT
    inventory_id,
    'start-nginx',
    'SERVICE_START',
    'application',
    '{"service":"nginx","state":"started","enabled":true}'::JSONB,
    20,
    TRUE
FROM ansible_inventories
WHERE inventory_name = 'production-inventory';


INSERT INTO configuration_tasks (
    inventory_id,
    task_name,
    task_category,
    target_group,
    desired_state,
    execution_order,
    idempotent
)
SELECT
    inventory_id,
    'install-curl',
    'PACKAGE_INSTALL',
    'application',
    '{"package":"curl","state":"present"}'::JSONB,
    30,
    TRUE
FROM ansible_inventories
WHERE inventory_name = 'production-inventory';


-- ============================================================================
-- OBSERVED PACKAGE STATE
-- ============================================================================

INSERT INTO host_packages (
    host_id,
    package_name,
    desired,
    installed,
    version
)
SELECT
    host_id,
    'nginx',
    TRUE,
    TRUE,
    '1.24'
FROM managed_hosts
WHERE hostname = 'application-01';


INSERT INTO host_packages (
    host_id,
    package_name,
    desired,
    installed,
    version
)
SELECT
    host_id,
    'curl',
    TRUE,
    FALSE,
    NULL
FROM managed_hosts
WHERE hostname = 'application-01';


INSERT INTO host_packages (
    host_id,
    package_name,
    desired,
    installed,
    version
)
SELECT
    host_id,
    'nginx',
    TRUE,
    TRUE,
    '1.24'
FROM managed_hosts
WHERE hostname = 'application-02';


INSERT INTO host_packages (
    host_id,
    package_name,
    desired,
    installed,
    version
)
SELECT
    host_id,
    'curl',
    TRUE,
    TRUE,
    '8.5'
FROM managed_hosts
WHERE hostname = 'application-02';


-- ============================================================================
-- OBSERVED SERVICE STATE
-- ============================================================================

INSERT INTO host_services (
    host_id,
    service_name,
    desired_running,
    observed_running,
    enabled_at_boot
)
SELECT
    host_id,
    'nginx',
    TRUE,
    TRUE,
    TRUE
FROM managed_hosts
WHERE hostname = 'application-01';


INSERT INTO host_services (
    host_id,
    service_name,
    desired_running,
    observed_running,
    enabled_at_boot
)
SELECT
    host_id,
    'nginx',
    TRUE,
    FALSE,
    TRUE
FROM managed_hosts
WHERE hostname = 'application-02';


-- ============================================================================
-- SAMPLE DRIFT REPORT
-- ============================================================================

INSERT INTO drift_reports (
    environment_id,
    resource_id,
    component,
    drift_detected,
    expected_state,
    actual_state
)
SELECT
    r.environment_id,
    r.resource_id,
    'TERRAFORM',
    TRUE,
    r.desired_attributes,
    r.observed_attributes
FROM terraform_resources r
WHERE r.resource_address = 'aws_instance.application';


INSERT INTO drift_reports (
    environment_id,
    host_id,
    component,
    drift_detected,
    expected_state,
    actual_state
)
SELECT
    i.environment_id,
    h.host_id,
    'ANSIBLE',
    TRUE,
    '{"nginx":"running"}'::JSONB,
    '{"nginx":"stopped"}'::JSONB
FROM managed_hosts h
JOIN ansible_inventories i
    ON i.inventory_id = h.inventory_id
WHERE h.hostname = 'application-02';


-- ============================================================================
-- SAMPLE CONFIGURATION RUN
-- ============================================================================

INSERT INTO configuration_runs (
    inventory_id,
    infrastructure_run_id,
    execution_number,
    status,
    started_at
)
SELECT
    i.inventory_id,
    r.run_id,
    1,
    'SUCCEEDED',
    NOW()
FROM ansible_inventories i
CROSS JOIN infrastructure_runs r
WHERE i.inventory_name = 'production-inventory'
  AND r.status = 'SUCCEEDED';


INSERT INTO configuration_task_results (
    configuration_run_id,
    task_id,
    host_id,
    status,
    changed,
    execution_output
)
SELECT
    cr.configuration_run_id,
    t.task_id,
    h.host_id,
    'APPLIED',
    TRUE,
    'nginx package installed'
FROM configuration_runs cr
JOIN ansible_inventories i
    ON i.inventory_id = cr.inventory_id
JOIN configuration_tasks t
    ON t.inventory_id = i.inventory_id
JOIN managed_hosts h
    ON h.inventory_id = i.inventory_id
WHERE cr.execution_number = 1
  AND t.task_name = 'install-nginx';


-- ============================================================================
-- SAMPLE AUDIT EVENTS
-- ============================================================================

INSERT INTO deployment_audit (
    environment_id,
    component,
    operation,
    status,
    details
)
SELECT
    environment_id,
    'TERRAFORM',
    'PLAN_VALIDATION',
    'SUCCESS',
    '{"validation":"passed","plan":"production"}'::JSONB
FROM environments
WHERE environment_name = 'production';


INSERT INTO deployment_audit (
    environment_id,
    component,
    operation,
    status,
    details
)
SELECT
    environment_id,
    'ANSIBLE',
    'CONFIGURATION',
    'SUCCESS',
    '{"inventory":"production-inventory","hosts":2}'::JSONB
FROM environments
WHERE environment_name = 'production';


COMMIT;


-- ============================================================================
-- QUERY 1: TERRAFORM RESOURCE RETRIEVAL
-- ============================================================================

SELECT
    e.environment_name,
    r.resource_address,
    r.resource_type,
    r.current_action,
    r.drift_state,
    r.desired_attributes,
    r.observed_attributes
FROM terraform_resources r
JOIN environments e
    ON e.environment_id = r.environment_id
ORDER BY r.resource_address;


-- ============================================================================
-- QUERY 2: DEPENDENCY GRAPH
-- ============================================================================

SELECT
    child.resource_address AS dependent_resource,
    parent.resource_address AS prerequisite_resource
FROM resource_dependencies d
JOIN terraform_resources child
    ON child.resource_id = d.resource_id
JOIN terraform_resources parent
    ON parent.resource_id = d.depends_on_resource_id
ORDER BY child.resource_address;


-- ============================================================================
-- QUERY 3: TERRAFORM PLAN AGGREGATION
-- ============================================================================

SELECT
    e.environment_name,
    p.status,
    SUM(p.resources_to_create) AS total_creates,
    SUM(p.resources_to_update) AS total_updates,
    SUM(p.resources_to_delete) AS total_deletes,
    SUM(p.resources_to_replace) AS total_replacements
FROM infrastructure_plans p
JOIN environments e
    ON e.environment_id = p.environment_id
GROUP BY e.environment_name, p.status;


-- ============================================================================
-- QUERY 4: ANSIBLE HOST CONFIGURATION REPORT
-- ============================================================================

SELECT *
FROM ansible_host_status
ORDER BY inventory_name, hostname;


-- ============================================================================
-- QUERY 5: CONFIGURATION ELIGIBILITY
-- ============================================================================

SELECT *
FROM configuration_eligibility(
    (
        SELECT inventory_id
        FROM ansible_inventories
        WHERE inventory_name = 'production-inventory'
    )
);


-- ============================================================================
-- QUERY 6: INFRASTRUCTURE DRIFT AGGREGATION
-- ============================================================================

SELECT *
FROM infrastructure_drift_summary;


-- ============================================================================
-- QUERY 7: PACKAGE DRIFT
-- ============================================================================

SELECT
    h.hostname,
    p.package_name,
    p.desired,
    p.installed,
    CASE
        WHEN p.desired AND NOT p.installed
            THEN 'MISSING'
        WHEN NOT p.desired AND p.installed
            THEN 'UNEXPECTED'
        ELSE 'IN_SYNC'
    END AS package_drift
FROM host_packages p
JOIN managed_hosts h
    ON h.host_id = p.host_id
WHERE p.desired <> p.installed
ORDER BY h.hostname, p.package_name;


-- ============================================================================
-- QUERY 8: SERVICE DRIFT
-- ============================================================================

SELECT
    h.hostname,
    s.service_name,
    s.desired_running,
    s.observed_running,
    CASE
        WHEN s.desired_running AND NOT s.observed_running
            THEN 'SERVICE_STOPPED'
        WHEN NOT s.desired_running AND s.observed_running
            THEN 'UNEXPECTEDLY_RUNNING'
        ELSE 'IN_SYNC'
    END AS service_drift
FROM host_services s
JOIN managed_hosts h
    ON h.host_id = s.host_id
WHERE s.desired_running <> s.observed_running;


-- ============================================================================
-- QUERY 9: GOVERNANCE EVALUATION
-- ============================================================================

SELECT *
FROM evaluate_infrastructure_plan(
    (
        SELECT plan_id
        FROM infrastructure_plans
        WHERE plan_hash = repeat('a', 64)
    ),
    (
        SELECT policy_id
        FROM infrastructure_policies
        WHERE policy_name = 'production-protection'
    )
);


-- ============================================================================
-- QUERY 10: DEPLOYMENT HISTORY
-- ============================================================================

SELECT
    p.plan_id,
    p.status AS plan_status,
    r.run_id,
    r.execution_number,
    r.status AS execution_status,
    r.started_at,
    r.completed_at,
    r.error_message
FROM infrastructure_plans p
LEFT JOIN infrastructure_runs r
    ON r.plan_id = p.plan_id
ORDER BY p.plan_id, r.execution_number;


-- ============================================================================
-- QUERY 11: AUDIT REPORT
-- ============================================================================

SELECT
    a.created_at,
    e.environment_name,
    a.component,
    a.operation,
    a.status,
    a.details
FROM deployment_audit a
JOIN environments e
    ON e.environment_id = a.environment_id
ORDER BY a.created_at DESC;


-- ============================================================================
-- QUERY 12: CONFIGURATION FAILURE ANALYSIS
-- ============================================================================

SELECT
    t.task_name,
    h.hostname,
    result.status,
    result.error_message,
    result.executed_at
FROM configuration_task_results result
JOIN configuration_tasks t
    ON t.task_id = result.task_id
JOIN managed_hosts h
    ON h.host_id = result.host_id
WHERE result.status = 'FAILED'
ORDER BY result.executed_at DESC;


-- ============================================================================
-- QUERY 13: IDEMPOTENCY REPORT
-- ============================================================================

SELECT
    i.inventory_name,
    t.task_name,
    COUNT(*) AS execution_count,
    COUNT(*) FILTER (
        WHERE result.changed = TRUE
    ) AS executions_with_changes,
    COUNT(*) FILTER (
        WHERE result.changed = FALSE
    ) AS executions_without_changes
FROM configuration_task_results result
JOIN configuration_runs cr
    ON cr.configuration_run_id = result.configuration_run_id
JOIN ansible_inventories i
    ON i.inventory_id = cr.inventory_id
JOIN configuration_tasks t
    ON t.task_id = result.task_id
GROUP BY i.inventory_name, t.task_name;


-- ============================================================================
-- QUERY 14: ENVIRONMENT GOVERNANCE OVERVIEW
-- ============================================================================

SELECT
    e.environment_name,
    e.cloud_provider,
    e.region,
    p.policy_name,
    p.allow_deletion,
    p.allow_replacement,
    p.require_approval,
    p.maximum_resources
FROM environments e
JOIN infrastructure_policies p
    ON p.environment_id = e.environment_id
WHERE p.active = TRUE
ORDER BY e.environment_name;
