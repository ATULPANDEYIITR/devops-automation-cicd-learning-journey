# Progressive Delivery: Canary, Blue-Green and Automated Promotion

## 1. Project Overview

Progressive Delivery is a software deployment approach that releases application changes gradually while continuously monitoring application health.

Instead of deploying a new application version to every user simultaneously, progressive delivery controls how much production traffic reaches the new version.

This project implements three important deployment capabilities:

1. Canary deployment
2. Blue-green deployment
3. Automated promotion and rollback

The project provides five independent implementations using Python, JavaScript, C++17, Java 17, and PostgreSQL.

The implementations use the same deployment stages, monitoring metrics, validation rules, and promotion conditions.

## 2. Problem Statement

Traditional application deployment can introduce production failures when a new version contains bugs, performance problems, compatibility issues, or unexpected infrastructure behavior.

Deploying directly to all production users increases the potential impact of these failures.

Progressive delivery addresses this problem by introducing controlled traffic distribution and automated health evaluation.

The deployment system must:

- Release application versions gradually.
- Monitor error rates and application latency.
- Verify that sufficient requests have been observed.
- Automatically promote healthy releases.
- Stop deployments when health conditions fail.
- Restore traffic to the previous stable version.
- Maintain deployment status and audit information.

## 3. Deployment Strategies

### 3.1 Canary Deployment

Canary deployment gradually introduces a new application version to a small percentage of production traffic.

This implementation uses four stages.

| Stage | New version traffic |
|---|---:|
| Stage 1 | 5% |
| Stage 2 | 25% |
| Stage 3 | 50% |
| Stage 4 | 100% |

At each stage, the deployment system evaluates application health.

If the health checks pass, traffic increases to the next stage.

If any health check fails, the deployment is rolled back.

Example:

- Existing version: v1.0
- New version: v2.0
- Initial traffic: 100% to v1.0
- Canary traffic: 5% to v2.0
- Subsequent traffic: 25%, 50%, and 100%

The previous stable version remains available until promotion is completed.

### 3.2 Blue-Green Deployment

Blue-green deployment maintains two application environments.

| Environment | Responsibility |
|---|---|
| Blue | Existing stable application |
| Green | New application version |

The new application is deployed to the green environment while the blue environment continues serving production traffic.

This implementation evaluates two stages:

| Stage | New version traffic |
|---|---:|
| Stage 1 | 0% |
| Stage 2 | 100% |

The green environment must pass its health evaluation before production traffic switches to it.

If validation fails, the existing blue environment remains active.

If validation succeeds, traffic switches to green.

A real blue-green system must also verify environment readiness, compatibility, and routing configuration before switching traffic.

## 4. Automated Promotion Logic

The deployment engine evaluates three monitoring metrics.

### 4.1 Error Rate

Error rate measures the percentage of requests that fail.

Formula:

Error Rate (%) = (Failed Requests / Total Requests) × 100

Default maximum permitted error rate:

2%.

### 4.2 P95 Latency

P95 latency represents the response time below which 95% of observed requests complete.

Default maximum permitted P95 latency:

500 milliseconds.

### 4.3 Minimum Request Volume

A deployment should not be promoted based on insufficient monitoring data.

Default minimum request volume:

100 requests per stage.

### 4.4 Health Evaluation

All three conditions must pass.

| Metric | Default requirement |
|---|---|
| Error rate | ≤ 2% |
| P95 latency | ≤ 500 ms |
| Request count | ≥ 100 |

A deployment stage passes only when all conditions are satisfied.

The implementation uses strict threshold comparisons. Values equal to the configured limits are accepted.

### 4.5 Automated Promotion

When a stage passes:

1. Record monitoring results.
2. Update the deployment traffic percentage.
3. Update the completed stage.
4. Continue to the next stage.
5. Mark the deployment as PROMOTED after the final stage.

### 4.6 Automatic Rollback

When any health condition fails:

1. Identify the failed health conditions.
2. Record the failed observation.
3. Set deployment status to ROLLED_BACK.
4. Restore the previous stable traffic configuration.
5. Stop further promotion.

The simulator represents restoration by setting new-version traffic to 0%.

In production, rollback requires an actual routing or infrastructure operation.

## 5. Project Architecture

The project follows a common deployment-control architecture.

Application Deployment → Traffic Distribution → Monitoring → Health Evaluation → Promotion or Rollback.

The deployment controller maintains:

- Deployment strategy
- Application version
- Traffic percentage
- Current deployment stage
- Error-rate threshold
- Latency threshold
- Minimum request volume
- Deployment status

The monitoring component supplies observations to the controller.

The controller evaluates observations and determines whether the release can progress.

## 6. Implementation Details

### 6.1 Python

File: progressive_delivery.py

Implementation features:

- Dataclasses for deployment configuration and monitoring observations.
- Enumerations for deployment strategies and statuses.
- Input validation.
- CSV-based monitoring input.
- Automated promotion.
- Automatic rollback.
- Command-line configuration.
- Exception handling.

Execution:

python progressive_delivery.py --strategy canary

Example with custom thresholds:

python progressive_delivery.py --strategy canary --max-errors 2 --max-latency 500 --min-requests 100

### 6.2 JavaScript

File: progressive_delivery.js

Implementation features:

- ES6 classes.
- Immutable strategy and status definitions.
- Asynchronous standard-input processing.
- Structured monitoring observations.
- Command-line argument validation.
- Automated health evaluation.
- Deployment state management.
- Error handling.

Execution:

node progressive_delivery.js --strategy canary

Blue-green execution:

node progressive_delivery.js --strategy blue-green

### 6.3 C++17

File: progressive_delivery.cpp

Implementation features:

- Enumerations for deployment states.
- Structures for thresholds and observations.
- Encapsulated deployment controller.
- STL vectors for stage management.
- Input parsing and validation.
- Exception-based error handling.
- Automated promotion and rollback.

Compilation:

g++ -std=c++17 -O2 -Wall -Wextra -pedantic progressive_delivery.cpp -o progressive_delivery

Execution:

./progressive_delivery --strategy canary

On Windows:

progressive_delivery.exe --strategy canary

### 6.4 Java 17

File: ProgressiveDelivery.java

Implementation features:

- Java records for immutable configuration and observations.
- Enumerations for deployment states.
- Encapsulated deployment controller.
- Switch expressions.
- Buffered input processing.
- Validation and exception handling.
- Automated promotion and rollback.

Compilation:

javac --release 17 ProgressiveDelivery.java

Execution:

java ProgressiveDelivery --strategy canary

Blue-green execution:

java ProgressiveDelivery --strategy blue-green

### 6.5 PostgreSQL

File: progressive_delivery.sql

The SQL implementation provides persistent deployment management.

Database components:

| Component | Responsibility |
|---|---|
| deployment | Deployment configuration and status |
| deployment_observation | Stage monitoring results |
| deployment_audit | Deployment event history |
| create_deployment() | Creates deployment records |
| evaluate_deployment_stage() | Evaluates and promotes deployment stages |
| deployment_report | Provides deployment summaries |
| deployment_event_history | Provides audit history |

Important database features:

- Primary and foreign key constraints.
- Check constraints.
- Unique constraints.
- Indexed deployment queries.
- Transaction-safe stage evaluation.
- Row-level locking.
- Automatic timestamp maintenance.
- Persistent audit records.

Execute:

psql -U postgres -d progressive_delivery_db -f progressive_delivery.sql

The database and user must exist before executing the script.

Example deployment:

SELECT progressive_delivery.create_deployment(
    'payment-api',
    'v2.0.0',
    'canary'
);

Evaluate the first stage:

SELECT *
FROM progressive_delivery.evaluate_deployment_stage(
    1,
    0.5,
    200,
    1000
);

Inspect deployment status:

SELECT *
FROM progressive_delivery.deployment_report;

Inspect deployment history:

SELECT *
FROM progressive_delivery.deployment_event_history
ORDER BY event_timestamp;

## 7. Input Format

All four executable application implementations accept monitoring observations through standard input.

Each observation contains three comma-separated values:

error_rate_pct,p95_latency_ms,requests

Example canary input:

0.5,200,1000
0.7,220,2000
0.8,250,3000
0.9,270,5000

Example blue-green input:

0.4,180,1000
0.6,210,2000

For Windows PowerShell, an example execution is:

python progressive_delivery.py --strategy canary

Enter the four observations, one per line.

Press Ctrl+Z followed by Enter to finish input.

For Unix-based systems, press Ctrl+D.

## 8. Validation and Error Handling

The implementations validate:

- Supported deployment strategies.
- Valid error-rate percentages.
- Non-negative latency measurements.
- Valid request counts.
- Positive minimum request thresholds.
- Valid deployment stage counts.
- Required command-line arguments.
- Numeric input formats.
- Deployment state transitions.

Invalid monitoring observations are rejected.

A deployment cannot be promoted after rollback.

A completed deployment cannot be processed again.

The SQL implementation also protects deployment-stage evaluation through row-level locking and database constraints.

## 9. Complexity Analysis

Let:

- n = Number of deployment stages.
- m = Number of monitoring metrics evaluated per stage.

The implementations evaluate three metrics at each stage.

Time complexity:

O(n × m)

Since m = 3, this simplifies to:

O(n)

Space complexity:

O(n)

The application implementations store the supplied stage observations and maintain a fixed-size stage configuration.

The PostgreSQL implementation stores deployment observations and audit events persistently.

For the implemented strategies:

- Canary: n = 4.
- Blue-green: n = 2.

Therefore, deployment evaluation requires constant work for these fixed strategies.

## 10. Security and Reliability Considerations

A production-grade progressive delivery controller must consider several additional requirements.

### Authentication and Authorization

Only authorized deployment controllers should be permitted to promote or roll back application versions.

Use role-based access control and service identities.

### Monitoring Integrity

Monitoring data must come from trusted observability systems.

Avoid accepting unauthenticated or unverified health observations.

### Traffic Management

Production traffic distribution should be implemented through infrastructure such as:

- Kubernetes Services.
- Ingress controllers.
- Service meshes.
- API gateways.
- Cloud load balancers.

### Deployment Isolation

Canary environments should have appropriate resource limits and isolation.

### Rollback Reliability

The previous stable application version must remain available during the rollout.

Rollback should also account for database compatibility, configuration changes, and external dependencies.

### Auditability

Every deployment decision should include:

- Deployment identifier.
- Application version.
- Evaluation stage.
- Monitoring observations.
- Promotion or rollback decision.
- Timestamp.
- Failure reason.

### Database Security

The PostgreSQL implementation should be deployed using a restricted database role.

Production deployments should also use encrypted connections, credential management, backups, and appropriate schema permissions.

## 11. Important Production Considerations

This project implements a deployment decision simulator and database-backed deployment state manager. It does not independently deploy applications or modify actual production traffic.

A production implementation requires integration with:

- Kubernetes or another deployment platform.
- Prometheus or an equivalent monitoring system.
- Grafana or an observability dashboard.
- An ingress controller or service mesh.
- CI/CD automation.
- An artifact registry.
- A secrets management system.

Automated promotion should also support:

- Monitoring windows.
- Minimum sample sizes.
- Statistical confidence checks.
- Baseline comparisons.
- Business-critical SLO evaluation.
- Deployment timeouts.
- Manual approval gates.
- Concurrency controls.
- Idempotent infrastructure operations.

A production rollback must verify that the previous version is operational before declaring recovery successful.

The simulator's traffic percentages represent desired routing states, not actual load-balancer configuration.

## 12. Learning Outcomes

This project demonstrates:

1. Progressive delivery architecture.
2. Canary deployment strategies.
3. Blue-green deployment strategies.
4. Traffic shifting.
5. Automated deployment promotion.
6. Health-based rollback.
7. Monitoring-driven release decisions.
8. State-machine design.
9. Database-backed deployment tracking.
10. Transaction management and concurrency control.
11. Cross-language software engineering.
12. CI/CD and production reliability concepts.

## 13. Final Project Structure

progressive-delivery/

    progressive_delivery.py
    progressive_delivery.js
    progressive_delivery.cpp
    ProgressiveDelivery.java
    progressive_delivery.sql
    README.md

## 14. Conclusion

Progressive delivery reduces deployment risk by introducing application changes gradually and validating application health before increasing production traffic.

Canary deployment provides controlled exposure to a new application version, while blue-green deployment provides an environment-switching approach.

Automated promotion and rollback make deployment decisions consistent, measurable, and repeatable.

The five implementations provide a common foundation for understanding deployment orchestration, monitoring-driven release management, and production reliability engineering.
