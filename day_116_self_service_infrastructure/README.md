# Day 116: Self-Service Infrastructure

**Level:** Extreme Advanced  
**Roadmap focus:** Developer portals, service catalogs, templates, approvals and automated provisioning

## Learning objectives

Understand how self-service infrastructure improves developer delivery and operational consistency. This lab introduces the key concepts, maps a reference workflow, evaluates synthetic sample data in four languages, and queries the same evidence in PostgreSQL.

## Core concepts

1. Self-service turns infrastructure requests into a documented interface with a service catalog, reusable templates, policy checks, approvals and auditable provisioning.

2. Templates should encode safe defaults for network boundaries, identity, tagging, budgets, backup, observability and lifecycle. Version templates and provide a migration path for existing consumers.

3. Self-service is not unrestricted access. Apply role-based entitlements, quotas, cost controls, approval workflows for sensitive resources, expiration for ephemeral environments and automated cleanup.

## Reference workflow

`Developer portal request → identity and entitlement check → schema validation → policy and quota evaluation → approval if needed → IaC execution → status and audit record.`

This is a learning design, not a live deployment. The examples do not access cloud accounts, provision infrastructure, create developer accounts or modify resources. All observations are synthetic.

## Measurement and policy exercise

The sample metric is **failed self-service provisioning percentage**. The code marks an observation for review when **signal >= 10**. The Python, Node.js, C++17, Java and PostgreSQL examples share the same sample observations and threshold. A review flag means inspect the evidence and operating context; it does not perform a production action.

Real implementations need a documented unit, scope, time window, owner, data-freshness requirement, entitlement model and exception process.

## Files

| File | Purpose |
|---|---|
| `day_116_self_service_infrastructure.py` | Python dataclass, validation, threshold evaluation, aggregation and JSON output. |
| `day_116_self_service_infrastructure.js` | Node.js functions with validation and smoke assertions. |
| `day_116_self_service_infrastructure.cpp` | C++17 structures, validation, map-based aggregation and evaluator. |
| `day_116_self_service_infrastructure.java` | Java 11+ observation model, policy function and state summary. |
| `day_116_self_service_infrastructure.sql` | PostgreSQL schema, repeatable sample inserts, filter query, summary and index. |
| `README.md` | Concepts, workflow, execution guide, exercises and production checklist. |

## Run the examples

Run from this directory. Python 3.10+ and Node.js 18+ require no third-party packages. C++ requires a C++17 compiler and Java requires JDK 11 or later.

```bash
python day_116_self_service_infrastructure.py
python day_116_self_service_infrastructure.py --json
node day_116_self_service_infrastructure.js
node day_116_self_service_infrastructure.js --json
g++ -std=c++17 -O2 day_116_self_service_infrastructure.cpp -o demo && ./demo
javac day_116_self_service_infrastructure.java && java day_116_self_service_infrastructure
```

Run `day_116_self_service_infrastructure.sql` in a disposable PostgreSQL database. Keep passwords and connection strings out of shell history and Git.

## Guided lab

1. Describe the input, its owner, the unit and the policy threshold.
2. Add values just below and above the threshold and check all five implementations for consistent results.
3. Simulate a missing field or unavailable downstream dependency. Decide whether the request should fail closed, fail open or enter a review queue, and justify the decision.
4. Add an owner/team dimension and group results so operational responsibility is explicit.
5. Explain how you would measure developer experience, successful provisioning, platform adoption or cross-cloud service quality using a real telemetry system.
6. Add an audit record for policy version, request identity, approval and completion status.

## Production design checklist

- Treat internal services and platform capabilities as products with documented service levels and support ownership.
- Use least-privilege identity, scoped roles, quotas, budgets and policy-as-code.
- Version templates and modules; test upgrades and preserve backward compatibility.
- Make provisioning idempotent, observable, recoverable and safe to retry.
- Keep clear audit events for who requested what, which policy ran, who approved and what was created.
- Monitor both user-facing workload health and platform control-plane health.
- Test failure, quota exhaustion, credential expiry, regional outages and rollback procedures.

## Completion criteria

- [ ] Explain the core concepts and reference workflow.
- [ ] Run Python, Node.js, C++17 and Java examples successfully.
- [ ] Execute the PostgreSQL exercise and compare its output with the programs.
- [ ] Complete the guided exercises and describe one production trade-off.
- [ ] Identify the team responsible for ownership, reliability, security and support.

## Review questions

1. Which developer tasks should have a paved road, and where should teams be allowed to customize?
2. How do you balance autonomy with security, compliance and cost control?
3. What happens when the platform control plane or a cloud provider is unavailable?
4. Which service-level indicators reveal whether the platform is actually reducing developer friction?

**Safety note:** Synthetic learning data only. Never commit tokens, passwords, private keys, customer data or cloud connection strings.
