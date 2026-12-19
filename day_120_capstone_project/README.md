# Day 120: Capstone Project

**Level:** Extreme Advanced  
**Roadmap focus:** Build an end-to-end DevSecOps + GitOps + Kubernetes + IaC platform

## Learning objectives

By completing this day, you should be able to explain the purpose and operating model of capstone project, identify its major controls and dependencies, interpret a small synthetic dataset, and describe how a production implementation would be tested and governed.

## Core concepts

1. The capstone integrates source control, code review, CI automation, testing, container build, vulnerability scanning, SBOM and artifact provenance, IaC, Kubernetes delivery and GitOps reconciliation into one controlled release path.

2. Use Git as the desired-state source of truth for environments. Separate build-time artifact creation from deploy-time promotion, pin artifacts by immutable digest, and require policy checks before production sync.

3. Treat the platform as an operational system: define SLOs, dashboards, alert routes, rollback, backup/restore, access boundaries and audit evidence. A successful demo must show reproducible deployments and recovery, not only a green pipeline.

## Reference workflow

`Commit and review → CI tests → build immutable image → scan and attest → publish signed artifact → Terraform/IaC environment → GitOps sync to Kubernetes → observe SLOs → exercise rollback and recovery.`

The workflow is a study reference, not a live service integration. The code examples are deterministic simulations. They do not access a cloud account, create infrastructure, trigger a failover, deploy a workload or change any production system.

## Metric and policy simulation

The lab uses **release readiness score from 0 to 100** and flags records when **signal < 90**. The four program implementations and PostgreSQL exercise share the same observations and threshold. A REVIEW flag asks an operator to interpret supporting evidence; it does not automatically perform a consequential action.

Real systems need an agreed unit, service scope, time window, data source, owner, exception process and evidence-retention policy. Thresholds must be derived from business and technical requirements rather than copied blindly from this sample.

## Files in this folder

| File | Purpose |
|---|---|
| `day_120_capstone_project.py` | Python dataclass, validation, evaluator, state summary and optional JSON output. |
| `day_120_capstone_project.js` | Node.js evaluator with reusable functions and assertions. |
| `day_120_capstone_project.cpp` | C++17 implementation using a typed observation structure and standard containers. |
| `day_120_capstone_project.java` | Java 11+ implementation with immutable observations and summary reporting. |
| `day_120_capstone_project.sql` | PostgreSQL schema, idempotent synthetic inserts, filter, aggregation and index. |
| `README.md` | Concepts, workflow, run commands, guided lab and production checklist. |

## Run commands

Run from this directory. Python 3.10+ and Node.js 18+ need only standard libraries. C++ requires a C++17 compiler and Java requires JDK 11 or later.

```bash
python day_120_capstone_project.py
python day_120_capstone_project.py --json
node day_120_capstone_project.js
node day_120_capstone_project.js --json
g++ -std=c++17 -O2 day_120_capstone_project.cpp -o demo && ./demo
javac day_120_capstone_project.java && java day_120_capstone_project
```

Run `day_120_capstone_project.sql` against a disposable PostgreSQL database:
`psql -d YOUR_LEARNING_DATABASE -f day_120_capstone_project.sql`.
Never put credentials in source files, shell history or Git.

## Guided lab

1. Describe each input record and the operational meaning of its signal.
2. Add records just below and above the threshold; check that every language returns the same decision.
3. Add a service owner, environment or recovery tier and explain how reporting should change.
4. Test missing fields, negative values, duplicate IDs and unavailable dependencies. Decide when to reject, retry or escalate.
5. Compare the PostgreSQL query output to the program output and resolve any discrepancy.
6. Write a short runbook describing who receives a REVIEW result, what evidence they inspect and how closure is recorded.

## Production-readiness checklist

- Document architecture boundaries, service owners, dependencies and business impact.
- Define measurable service objectives and explicit success/failure criteria.
- Use least privilege, protected credentials, auditable access and separation of duties.
- Automate only repeatable, reversible operations; gate high-impact changes with approvals.
- Test backup/restore, rollback, failover and recovery procedures in controlled exercises.
- Monitor the health of the automation platform and its external dependencies.
- Preserve evidence, decision history, policy versions and exception expiry.
- Review results after incidents and feed lessons back into the platform backlog.

## Completion criteria

- [ ] Explain the day's concepts and reference workflow.
- [ ] Execute Python, Node.js, C++17 and Java examples.
- [ ] Run the PostgreSQL exercise and compare its results with all four implementations.
- [ ] Complete the guided lab and document at least one failure mode.
- [ ] Explain which production controls are required before operational adoption.

## Review questions

1. What assumptions does this sample make about measurement quality and freshness?
2. Which failure modes could produce a false sense of safety?
3. Which activities can be automated, and which require an accountable human decision?
4. What evidence would an independent reviewer need to verify the system's effectiveness?

**Safety note:** This learning repository uses synthetic data. Never commit credentials, access tokens, private keys, customer records or production connection strings.
