# Infrastructure as Code: Terraform and Ansible

## Project Overview

This project implements an Infrastructure as Code (IaC) management model combining Terraform infrastructure provisioning with Ansible configuration automation.

The implementation demonstrates how infrastructure resources, deployment dependencies, configuration requirements, security policies, execution states, and infrastructure drift can be managed through a structured automation workflow.

The central architectural distinction is between infrastructure provisioning and configuration management.

- Terraform defines and provisions infrastructure resources.
- Ansible configures operating systems, packages, services, and application environments.
- Infrastructure governance determines which changes are permitted.
- Drift detection compares desired configuration with observed state.
- Deployment orchestration coordinates provisioning and configuration.

The project includes five independent technical implementations using Python, JavaScript, C++17, Java 17, and PostgreSQL.

## 1. Infrastructure as Code

Infrastructure as Code represents infrastructure through machine-readable configuration rather than relying exclusively on manual administration.

Traditional infrastructure management frequently involves manually creating virtual machines, configuring networks, installing packages, and starting services.

IaC replaces much of this repetitive work with declarative definitions and automated execution.

The main benefits include:

- Repeatable infrastructure provisioning.
- Consistent environment configuration.
- Version-controlled infrastructure definitions.
- Automated deployment.
- Reduced configuration inconsistency.
- Auditable infrastructure changes.
- Infrastructure recovery and recreation.
- Improved deployment reproducibility.

### Declarative and imperative approaches

| Characteristic | Declarative | Imperative |
|---|---|---|
| Main concern | Desired state | Execution instructions |
| Description | What should exist | How to perform operations |
| State comparison | Central mechanism | Depends on implementation |
| Typical example | Terraform | Shell automation |
| Configuration management | Desired configuration | Explicit commands |

Terraform primarily uses a declarative model. Ansible supports both declarative task definitions and procedural task sequencing.

## 2. Terraform: Infrastructure Provisioning

<text></text>

Terraform is an infrastructure provisioning and lifecycle management system.

It uses configuration files to describe resources such as:

- Virtual private clouds.
- Subnets.
- Virtual machines.
- Security groups.
- Storage resources.
- Databases.
- Load balancers.
- Cloud identities.
- Network gateways.

### 2.1 Terraform configuration architecture

A typical Terraform project contains the following files:

| File | Responsibility |
|---|---|
| `main.tf` | Primary infrastructure resources |
| `variables.tf` | Input variables |
| `outputs.tf` | Exported resource information |
| `providers.tf` | Provider configuration |
| `versions.tf` | Terraform and provider constraints |
| `terraform.tfvars` | Environment-specific variable values |
| `.terraform.lock.hcl` | Provider dependency selections |

Terraform configuration is normally written in HashiCorp Configuration Language (HCL).

### 2.2 Core Terraform concepts

**Provider**

A provider is an integration that allows Terraform to manage an external platform.

Examples include AWS, Azure, Google Cloud, Kubernetes, and other supported infrastructure systems.

**Resource**

A resource represents an infrastructure object managed by Terraform.

Examples include an EC2 instance, a virtual network, or a subnet.

**Data source**

A data source retrieves information about an existing external resource without necessarily managing its lifecycle.

**Variable**

Variables provide configurable inputs to infrastructure definitions.

**Output**

Outputs expose selected values from Terraform-managed infrastructure.

**State**

Terraform state records the relationship between configuration and managed infrastructure objects.

State is essential for determining which resources Terraform manages and for calculating changes.

### 2.3 Terraform workflow

The typical infrastructure workflow is:

`terraform init`

Initializes the working directory and retrieves provider dependencies.

`terraform fmt`

Formats Terraform configuration.

`terraform validate`

Checks configuration structure and internal consistency.

`terraform plan`

Calculates proposed infrastructure changes.

`terraform apply`

Executes an approved infrastructure plan.

`terraform show`

Displays information about a plan or current state.

`terraform destroy`

Destroys managed infrastructure according to the generated destruction plan.

### 2.4 Terraform execution lifecycle

The project models these resource actions:

| Action | Meaning |
|---|---|
| CREATE | Provision a new resource |
| UPDATE | Modify an existing resource |
| DELETE | Remove an existing resource |
| REPLACE | Destroy and recreate a resource |
| NO_CHANGE | No modification required |

A resource replacement is particularly important because some infrastructure attributes cannot be modified in place.

For example, changing an immutable virtual machine attribute may require replacement instead of a normal update.

Production environments should explicitly govern destructive and replacement operations.

## 3. Terraform Dependency Management

Infrastructure resources are not independent.

A virtual machine may depend on a subnet, while the subnet depends on a virtual network.

The logical relationship is:

`Virtual Network → Subnet → Network Interface → Virtual Machine`

Terraform evaluates resource dependencies to determine a valid execution order.

Dependencies can be inferred from references between resources or explicitly expressed through `depends_on`.

### Dependency graph

The Python, JavaScript, C++17, and Java implementations contain a dependency-resolution algorithm.

They use topological sorting based on Kahn's algorithm.

The algorithm maintains:

- An indegree value for every resource.
- A collection of dependent resources.
- A queue of resources with no outstanding dependencies.
- An ordered execution result.

A resource becomes eligible for processing when all its dependencies have been processed.

**Complexity**

For a graph with V resources and E dependency relationships:

- Time complexity: O(V + E).
- Space complexity: O(V + E).

A cycle indicates an invalid dependency graph.

For example:

`Resource A → Resource B → Resource A`

Neither resource can be processed first. The implementations detect this condition and reject the dependency structure.

Terraform itself performs its own dependency analysis. The additional algorithms in this project provide an independent educational model of the underlying dependency-management problem.

## 4. Terraform State and Infrastructure Drift

Terraform state is not simply a configuration file.

It represents Terraform's record of managed resources and their associated attributes.

The desired infrastructure configuration and observed infrastructure can differ.

For example:

| Attribute | Desired | Observed |
|---|---|---|
| Instance type | `t3.micro` | `t3.small` |
| Network CIDR | `10.20.0.0/16` | `10.20.0.0/16` |
| Subnet CIDR | `10.20.1.0/24` | `10.20.1.0/24` |

The instance type discrepancy indicates a potential infrastructure change outside the intended configuration.

Terraform can detect certain forms of drift through refresh and planning operations.

A plan must be reviewed before applying corrective changes.

### State management requirements

Production Terraform state should be protected through:

- Remote state storage.
- State locking where supported.
- Encryption at rest.
- Restricted access.
- Versioning and recovery.
- Controlled state modifications.
- Secure handling of sensitive values.

State files can contain sensitive infrastructure information and must not be committed to public repositories.

The `.terraform/` directory, local state files, plan files, and sensitive variable files should be excluded from version control where appropriate.

## 5. Ansible: Configuration Automation

Ansible manages configuration on existing or newly provisioned hosts.

It is particularly useful for operating system configuration, package installation, service management, user administration, and security hardening.

Unlike Terraform, Ansible does not primarily manage cloud infrastructure resource lifecycles.

### 5.1 Ansible architecture

The main components include:

| Component | Responsibility |
|---|---|
| Control node | Executes Ansible automation |
| Managed node | Receives configuration |
| Inventory | Defines managed hosts |
| Group | Organizes hosts |
| Playbook | Defines configuration workflows |
| Play | Associates hosts with tasks |
| Task | Performs an individual operation |
| Module | Implements an operation |
| Role | Organizes reusable automation |
| Variables | Supply configuration values |
| Handler | Executes actions triggered by task changes |

Ansible normally communicates with Linux managed hosts through SSH.

Windows systems can be managed through supported Windows connection methods.

### 5.2 Inventory management

An inventory identifies the systems that Ansible can manage.

The project uses two application hosts:

| Host | Private IP | Groups |
|---|---|---|
| application-01 | 10.20.1.10 | application, production |
| application-02 | 10.20.1.11 | application, production |

The Python and JavaScript implementations generate dynamic inventory structures.

The Java implementation groups hosts through an inventory service.

The C++ implementation validates hostname uniqueness, IP uniqueness, and group membership.

Inventory validation prevents ambiguous host identities and incorrect configuration targeting.

### 5.3 Configuration tasks

The sample environment defines the following requirements:

- Install Nginx.
- Install curl.
- Start Nginx.
- Maintain the desired service state.

The intended configuration relationship is:

`Inventory → Host Group → Managed Host → Configuration Task`

The configuration engine applies missing requirements and maintains the resulting state.

## 6. Ansible Idempotency

Idempotency is one of the most important properties of configuration management.

An operation is idempotent when executing it repeatedly produces the same intended final state.

For example:

- Installing an already-installed package should not introduce another installation change.
- Starting an already-running service should not introduce another service-state change.
- Applying an already-correct file configuration should not rewrite the file unnecessarily.

Consider the following execution:

| Execution | Package installation | Service startup |
|---|---:|---:|
| First | 2 changes | 2 changes |
| Second | 0 changes | 0 changes |
| Third | 0 changes | 0 changes |

The implementations maintain desired and observed state separately.

The Ansible simulation checks the difference before performing an operation.

This is different from executing an unconditional installation or service-start command every time.

In real Ansible playbooks, modules such as `package`, `service`, `copy`, `file`, and `user` provide state-oriented operations.

## 7. Terraform and Ansible Integration

Terraform and Ansible solve different infrastructure management problems.

Their integration allows infrastructure provisioning to precede host configuration.

### 7.1 Integrated deployment workflow

`Infrastructure Repository`

↓

`Terraform Configuration`

↓

`Terraform Initialization`

↓

`Terraform Validation`

↓

`Terraform Plan`

↓

`Infrastructure Policy Evaluation`

↓

`Approval`

↓

`Terraform Apply`

↓

`Resource Outputs`

↓

`Ansible Inventory Generation`

↓

`Ansible Configuration`

↓

`Configuration Validation`

↓

`Drift Detection`

↓

`Deployment Audit`

### 7.2 Infrastructure outputs and Ansible inventory

Terraform can expose information needed by Ansible.

Examples include:

- Instance identifiers.
- Private IP addresses.
- Public IP addresses.
- DNS names.
- Network information.
- Environment identifiers.

These values can be exported through Terraform outputs.

Ansible can consume the resulting inventory through static inventory files or dynamic inventory integrations.

The configuration workflow should not begin until required infrastructure resources are available and their connection details have been validated.

### 7.3 Execution ordering

Terraform should generally provision the required resources before Ansible configures the managed systems.

This ordering prevents configuration tasks from targeting hosts that do not yet exist.

A failed infrastructure deployment should prevent dependent configuration execution.

A failed Ansible run should be reported separately from a successful Terraform apply.

The two execution results should not be treated as one indistinguishable success state.

## 8. Infrastructure Governance and Security

Infrastructure automation requires controls beyond successful execution.

A deployment can be technically valid while violating organizational security requirements.

The project includes a policy model that evaluates resource changes before provisioning.

### 8.1 Infrastructure policy examples

| Policy | Purpose |
|---|---|
| Restricted resource types | Prevent prohibited infrastructure |
| Deletion approval | Require authorization for destructive changes |
| Replacement approval | Control resource recreation |
| Resource limits | Prevent excessive provisioning |
| Environment separation | Restrict production access |
| Audit logging | Preserve deployment history |

The implementations demonstrate policies for restricted resource types and destructive changes.

### 8.2 Sensitive information

Credentials should not be hardcoded into Terraform configuration or Ansible playbooks.

Appropriate controls include:

- Environment-based secret injection.
- Secure secret-management systems.
- Restricted Terraform state access.
- Ansible Vault for supported encrypted variables.
- Short-lived cloud credentials.
- Least-privilege execution identities.
- Restricted SSH access.
- Credential rotation.

Sensitive information must also be excluded from debug output, audit events, and deployment reports.

### 8.3 Terraform security

Terraform execution should use restricted cloud identities.

Production deployments should use reviewed plans and controlled approval workflows.

Remote state access should be restricted to authorized deployment identities.

Provider versions should be controlled through version constraints and the dependency lock file.

### 8.4 Ansible security

Ansible execution should use dedicated automation identities.

SSH access should be restricted.

Privilege escalation should be limited to tasks requiring administrative access.

Sensitive variables should be protected.

Production inventories should be separated from development and testing inventories.

## 9. Python Implementation

The Python implementation models the deployment workflow using dataclasses, enumerations, collections, exceptions, and standard-library utilities.

### Main components

| Component | Responsibility |
|---|---|
| `Resource` | Represents a Terraform resource |
| `InfrastructurePlan` | Stores proposed infrastructure changes |
| `TerraformPlanManager` | Processes Terraform plan JSON |
| `InfrastructurePolicy` | Evaluates infrastructure restrictions |
| `AnsibleInventory` | Validates and exports inventory |
| `ManagedHost` | Represents desired and observed host state |
| `AnsibleConfigurationEngine` | Performs idempotent configuration |
| `DeploymentOrchestrator` | Coordinates provisioning and configuration |

### Advanced mechanisms

The script includes:

- Terraform plan JSON parsing.
- Resource action classification.
- Dependency graph validation.
- Topological ordering.
- Restricted resource detection.
- Ansible inventory generation.
- Configuration convergence.
- Drift detection.
- Idempotency verification.
- Deployment audit records.
- Optional Terraform command execution.

The optional command execution uses `subprocess.run` without shell interpretation.

This reduces command-injection risk when command arguments are controlled.

The sample workflow uses simulated infrastructure execution and does not create real cloud resources.

## 10. JavaScript Implementation

The JavaScript implementation uses Node.js capabilities to model an event-driven infrastructure deployment service.

### Main components

| Component | Responsibility |
|---|---|
| `InfrastructurePlan` | Maintains proposed changes |
| `DependencyGraph` | Resolves infrastructure dependencies |
| `TerraformPolicy` | Evaluates provisioning restrictions |
| `DeploymentController` | Coordinates deployment state |
| `ManagedHost` | Maintains host configuration |
| `InventoryManager` | Generates Ansible inventory |
| `ConfigurationEngine` | Executes asynchronous configuration |
| `executeCommand` | Runs approved external tools |

### Event-driven architecture

The controller uses `EventEmitter` to represent important deployment events.

Examples include:

- Infrastructure provisioned.
- Configuration completed.
- Deployment failed.

This separation makes it possible to extend the architecture with monitoring, notification, and external deployment integrations.

### Concurrent configuration

The configuration engine supports bounded concurrency.

Instead of configuring every host sequentially, multiple hosts can be processed concurrently.

A concurrency limit controls the number of simultaneous configuration operations.

Each host retains an independent success or failure result.

This approach is useful for larger inventories where unrestricted parallel execution could overload the control node or managed systems.

The implementation is a simulation. It does not establish SSH connections or execute real Ansible playbooks.

## 11. C++17 Implementation

The C++17 implementation focuses on resource validation, dependency management, policy evaluation, and efficient state representation.

### Main components

| Component | Responsibility |
|---|---|
| `Resource` | Infrastructure resource structure |
| `Host` | Managed host structure |
| `ResourceValidator` | Validates infrastructure definitions |
| `DependencyManager` | Resolves dependency graphs |
| `InfrastructurePolicy` | Evaluates governance restrictions |
| `TerraformEngine` | Models provisioning |
| `InventoryManager` | Validates Ansible inventory |
| `ConfigurationEngine` | Maintains host configuration |
| `DeploymentManager` | Coordinates the complete workflow |

### Engineering decisions

STL containers are selected according to their responsibilities.

- `vector` stores ordered resources and execution history.
- `unordered_map` stores graph and dependency relationships.
- `unordered_set` validates uniqueness efficiently.
- `set` maintains unique configuration values.
- `map` stores structured resource attributes.

The implementation uses exceptions for invalid dependencies, prohibited infrastructure operations, and configuration failures.

The configuration engine uses set insertion to determine whether a change is necessary.

An existing element produces no additional configuration change.

This provides a straightforward model of idempotent automation.

## 12. Java 17 Implementation

The Java implementation uses an enterprise-oriented service architecture.

It separates infrastructure domain models, policies, provisioning, inventory management, configuration execution, and audit responsibilities.

### Main components

| Component | Responsibility |
|---|---|
| `Resource` | Immutable infrastructure resource record |
| `InfrastructurePlan` | Validated deployment plan |
| `DependencyResolver` | Resolves infrastructure dependencies |
| `ResourcePolicy` | Defines governance evaluation |
| `ProductionPolicy` | Implements production restrictions |
| `TerraformService` | Controls infrastructure provisioning |
| `ManagedHost` | Represents a managed host |
| `InventoryService` | Validates inventory membership |
| `AnsibleService` | Applies configuration requirements |
| `AuditService` | Records deployment events |
| `DeploymentService` | Coordinates services |

### Domain modeling

Java records provide immutable resource and audit representations.

Interfaces separate policy contracts from individual policy implementations.

Enums represent infrastructure and configuration lifecycle states.

Collections represent dependencies, packages, services, and inventory membership.

The service architecture makes it possible to replace the sample policy implementation with additional enterprise rules without changing the resource domain model.

### State transitions

The Terraform service models:

`PLANNED → APPLYING → PROVISIONED`

A provisioning failure transitions to:

`APPLYING → FAILED`

Ansible execution is permitted only after successful provisioning.

This explicit separation prevents invalid execution sequences.

## 13. PostgreSQL Database Architecture

The PostgreSQL implementation provides a relational model for infrastructure and configuration automation.

The database stores the desired infrastructure state, observed infrastructure state, configuration requirements, deployment executions, and audit history.

### 13.1 Main database entities

| Table | Responsibility |
|---|---|
| `organizations` | Organizational ownership |
| `repositories` | Infrastructure repositories |
| `environments` | Deployment environments |
| `terraform_resources` | Managed infrastructure resources |
| `resource_dependencies` | Resource dependency relationships |
| `infrastructure_plans` | Proposed Terraform changes |
| `infrastructure_runs` | Provisioning executions |
| `infrastructure_policies` | Governance rules |
| `policy_evaluations` | Policy evaluation results |
| `ansible_inventories` | Managed inventory definitions |
| `managed_hosts` | Managed infrastructure hosts |
| `host_groups` | Inventory grouping |
| `host_group_members` | Host-to-group relationships |
| `configuration_tasks` | Ansible task definitions |
| `configuration_runs` | Configuration executions |
| `configuration_task_results` | Individual task results |
| `host_packages` | Desired and observed package state |
| `host_services` | Desired and observed service state |
| `drift_reports` | Infrastructure and configuration discrepancies |
| `deployment_audit` | Deployment event history |

### 13.2 Referential integrity

Primary keys uniquely identify records.

Foreign keys maintain relationships between repositories, environments, resources, plans, hosts, and configuration runs.

Unique constraints prevent duplicate resource addresses within an environment and duplicate host identities within an inventory.

Check constraints reject invalid resource attributes and execution values.

### 13.3 JSONB

JSONB is used for flexible infrastructure attributes and configuration definitions.

Terraform resources can have different attribute structures depending on their resource type.

Storing all resource attributes in fixed relational columns would make the schema unnecessarily rigid.

JSONB provides structured storage while allowing PostgreSQL queries and indexes.

### 13.4 Governance functions

The database implements `evaluate_infrastructure_plan()`.

It checks:

- Resource count limits.
- Prohibited deletions.
- Prohibited replacements.
- Restricted resource types.
- Environment-policy compatibility.

The function returns a decision and a structured list of violations.

The `approve_infrastructure_plan` procedure records the policy result and updates the plan state.

The `start_infrastructure_run` procedure creates an execution record only for an approved plan.

The `complete_infrastructure_run` procedure records success or failure.

These procedures model deployment governance and execution tracking. They do not execute Terraform themselves.

### 13.5 Views

`infrastructure_drift_summary` aggregates resource drift by environment.

`ansible_host_status` summarizes package and service configuration across managed hosts.

These views simplify reporting and prevent repeated aggregation logic in application queries.

### 13.6 Transactions

The schema uses transactions to protect related database modifications.

For example, an infrastructure run should not be recorded as successfully completed while its associated plan remains in an inconsistent state.

The sample workflow demonstrates transactional plan approval and execution tracking.

Production implementations should also consider transaction isolation, concurrent deployment attempts, advisory locks, and idempotency keys.

## 14. Terraform and Ansible: Technical Distinctions

The two tools should not be treated as interchangeable.

| Dimension | Terraform | Ansible |
|---|---|---|
| Primary responsibility | Infrastructure provisioning | Configuration automation |
| Main model | Declarative infrastructure | Task-based configuration |
| Typical target | Cloud resources and infrastructure APIs | Operating systems and managed hosts |
| Main artifact | Terraform configuration | Ansible playbooks |
| State mechanism | Terraform state | Host configuration and task results |
| Dependency management | Resource dependency graph | Task and play ordering |
| Typical execution | Plan and apply | Playbook execution |
| Drift handling | Infrastructure plan and refresh | Configuration inspection and convergence |
| Typical output | Infrastructure resources | Configured systems |

### Important distinction

Terraform can provision a virtual machine without installing the required application packages.

Ansible can configure a virtual machine without necessarily creating the cloud infrastructure on which it runs.

Combining them provides a more complete automation workflow.

## 15. Deployment Failure Scenarios

Infrastructure automation must account for partial failures.

| Failure | Possible consequence | Control |
|---|---|---|
| Invalid Terraform configuration | Planning fails | Validation |
| Dependency cycle | Invalid resource execution order | Graph validation |
| Cloud API failure | Provisioning incomplete | Execution failure handling |
| State locking conflict | Concurrent state modification risk | State locking |
| Invalid inventory | Incorrect host targeting | Inventory validation |
| SSH connection failure | Host configuration unavailable | Connection failure reporting |
| Package installation failure | Incomplete host configuration | Task-level failure handling |
| Service startup failure | Application unavailable | Service verification |
| Configuration drift | Desired and actual states differ | Drift detection |
| Unauthorized resource deletion | Infrastructure loss | Governance policy |
| Sensitive state exposure | Credential or infrastructure disclosure | Access control and encryption |

### Partial deployment considerations

Terraform and Ansible do not form one automatically atomic transaction.

A Terraform apply can succeed while Ansible configuration fails.

In that situation, the infrastructure may exist but remain incompletely configured.

A production orchestration system should preserve both execution results, support safe retries, and provide explicit recovery procedures.

Re-running configuration is generally preferable to unnecessarily recreating successfully provisioned infrastructure.

## 16. Execution Requirements

### Python

- Python 3.10 or later.
- Standard library only.
- No external Python packages required.

Execution file: `main.py`

Run using `python main.py`.

### JavaScript

- Node.js 18 or later.
- Standard library only.
- No npm installation required.

Execution file: `iac-automation.js`

Run using `node iac-automation.js`.

### C++17

- C++17-compatible compiler.
- Standard library only.

Compile using `g++ -std=c++17 -O2 -Wall -Wextra -pedantic main.cpp -o iac_engine`.

Run using `./iac_engine`.

### Java 17

- JDK 17 or later.
- No third-party dependencies.

Execution file: `IaCManagementSystem.java`

Compile using `javac IaCManagementSystem.java`.

Run using `java IaCManagementSystem`.

### PostgreSQL

- PostgreSQL 15 or later.
- Permission to create the `iac` schema and database objects.

Execute the SQL file against a dedicated database using a PostgreSQL client.

The script creates the schema, domain objects, functions, procedures, triggers, indexes, views, sample records, and reporting queries.

## 17. Implementation Scope and Limitations

The five implementations deliberately model infrastructure automation from different engineering perspectives.

They are educational implementations rather than a production Terraform and Ansible deployment platform.

| Capability | Python | JavaScript | C++17 | Java 17 | PostgreSQL |
|---|---|---|---|---|---|
| Resource modeling | Yes | Yes | Yes | Yes | Yes |
| Dependency validation | Yes | Yes | Yes | Yes | Relationships |
| Policy evaluation | Yes | Yes | Yes | Yes | Yes |
| Inventory management | Yes | Yes | Yes | Yes | Yes |
| Configuration convergence | Yes | Yes | Yes | Yes | State model |
| Drift detection | Yes | Yes | Yes | Yes | Yes |
| Audit records | Yes | Yes | Yes | Yes | Yes |
| External tool integration | Optional Terraform | Generic command runner | No | No | No |
| Persistent state | No | No | No | No | Yes |
| Real cloud provisioning | No | No | No | No | No |
| Real Ansible execution | No | No | No | No | No |

The sample applications simulate provisioning and configuration changes.

The optional Python and JavaScript command execution components provide controlled interfaces for external automation tools, but a production deployment must also implement authentication, secure credentials, output validation, execution authorization, and recovery controls.

The PostgreSQL procedures manage deployment records and governance decisions. They are not substitutes for Terraform state management or Ansible execution.

The implementations establish a common architectural principle: infrastructure provisioning, configuration management, policy enforcement, state tracking, and deployment auditing should remain distinct responsibilities connected through a controlled execution workflow.
