# Day 118: Disaster Recovery

**Level:** Extreme Advanced  
**Roadmap focus:** Backup, replication, recovery time objective (RTO), recovery point objective (RPO), failover and restore testing

## Learning objectives

By completing this day, you should be able to explain the purpose and operating model of disaster recovery, identify its major controls and dependencies, interpret a small synthetic dataset, and describe how a production implementation would be tested and governed.

## Core concepts

1. RTO is the maximum tolerable time to restore a service after disruption. RPO is the maximum tolerable data-loss window measured in time. They are separate objectives and must be derived from business impact and dependency analysis.

2. Backups are useful only when they are isolated, protected from unauthorized deletion, monitored and periodically restored. Replication improves recovery speed but can copy corruption or deletion, so it is not a replacement for recoverable backups.

3. A recovery plan identifies service tiers, dependency order, decision authority, communication channels, runbooks, failover criteria and a controlled return to normal. Tabletop exercises and restore tests expose gaps that documentation alone cannot find.

## Reference workflow

`Business impact analysis → set RTO/RPO per service → design backup and replication → protect recovery credentials → test restore and failover → measure achieved RTO/RPO → improve runbooks.`

The workflow is a study reference, not a live service integration. The code examples are deterministic simulations. They do not access a cloud account, create infrastructure, trigger a failover, deploy a workload or change any production system.

## Metric and policy simulation

The lab uses **observed recovery time in minutes** and flags records when **signal >= 60**. The four program implementations and PostgreSQL exercise share the same observations and threshold. A REVIEW flag asks an operator to interpret supporting evidence; it does not automatically perform a consequential action.

Real systems need an agreed unit, service scope, time window, data source, owner, exception process and evidence-retention policy. Thresholds must be derived from business and technical requirements rather than copied blindly from this sample.

## Files in this folder

| File | Purpose |
|---|---|
| `day_118_disaster_recovery.py` | Python dataclass, validation, evaluator, state summary and optional JSON output. |
| `day_118_disaster_recovery.js` | Node.js evaluator with reusable functions and assertions. |
| `day_118_disaster_recovery.cpp` | C++17 implementation using a typed observation structure and standard containers. |
| `day_118_disaster_recovery.java` | Java 11+ implementation with immutable observations and summary reporting. |
| `day_118_disaster_recovery.sql` | PostgreSQL schema, idempotent synthetic inserts, filter, aggregation and index. |
| `README.md` | Concepts, workflow, run commands, guided lab and production checklist. |

## Run commands

Run from this directory. Python 3.10+ and Node.js 18+ need only standard libraries. C++ requires a C++17 compiler and Java requires JDK 11 or later.

```bash
python day_118_disaster_recovery.py
python day_118_disaster_recovery.py --json
node day_118_disaster_recovery.js
node day_118_disaster_recovery.js --json
g++ -std=c++17 -O2 day_118_disaster_recovery.cpp -o demo && ./demo
javac day_118_disaster_recovery.java && java day_118_disaster_recovery
```

Run `day_118_disaster_recovery.sql` against a disposable PostgreSQL database:
`psql -d YOUR_LEARNING_DATABASE -f day_118_disaster_recovery.sql`.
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
