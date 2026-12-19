# Day 110: SRE Fundamentals

**Level:** Expert  
**Roadmap focus:** SLIs, SLOs, SLAs, error budgets, toil reduction and reliability decisions

## Learning objectives

By the end of this lab, you should be able to explain the core architecture behind sre fundamentals, identify the data and control-flow required to operate it, interpret a small operational dataset, and distinguish an educational policy check from a production implementation.

## Why this topic matters

1. An SLI is a measured indicator of user experience, such as successful requests divided by valid requests. An SLO is the target for that indicator over a defined window.

2. An SLA is an external commitment with consequences. It is not interchangeable with an internal SLO. An error budget is the tolerated unreliability implied by the SLO.

3. Burn rate helps teams see how quickly budget is consumed. When the budget is exhausted, prioritize reliability work and reduce risky changes rather than treating the target as a vanity metric.

## Reference workflow

`Define user journey → choose SLI → set SLO and window → measure good/total events → calculate budget and burn → make release decisions.`

The examples model one narrow, reviewable decision so that the same observations can be inspected in multiple languages and queried in SQL. They do not connect to a live sre fundamentals product or cloud account.

## Metric and sample policy

The synthetic metric is **observed availability percentage**. The demonstration flags a record when **signal < 99.9**. A `REVIEW` result is a prompt for an operator to inspect supporting evidence. It is not authorization to block a customer, delete a resource, deploy code or change production state automatically.

The sample contains 4 observations across these states: OK, WATCH, BREACH. Compare the input, threshold and result across implementations. The rule is intentionally simple; real policies need a documented unit, time window, scope, owner, exception process and false-positive review.

## Files and implementation roles

| File | What to inspect |
|---|---|
| `day_110_sre_fundamentals.py` | Typed observation model, input validation, threshold function, summary and optional JSON output. |
| `day_110_sre_fundamentals.js` | Node.js equivalent with explicit validation, reusable functions and JSON mode. |
| `day_110_sre_fundamentals.cpp` | C++17 struct, vector, map, finite-number validation and policy evaluator. |
| `day_110_sre_fundamentals.java` | Java observation class, immutable sample list, threshold evaluation and summary. |
| `day_110_sre_fundamentals.sql` | PostgreSQL schema, repeatable synthetic inserts, threshold query, aggregation and index. |
| `README.md` | Concepts, workflow, execution guide, lab tasks and production checklist. |

## Run the examples

Run commands from this folder. The first four examples use standard language libraries only.

```bash
python day_110_sre_fundamentals.py
python day_110_sre_fundamentals.py --json
node day_110_sre_fundamentals.js
node day_110_sre_fundamentals.js --json
g++ -std=c++17 -O2 day_110_sre_fundamentals.cpp -o demo && ./demo
javac day_110_sre_fundamentals.java && java day_110_sre_fundamentals
```

Run the SQL file with `psql -d YOUR_LEARNING_DATABASE -f day_110_sre_fundamentals.sql` after creating a disposable PostgreSQL database. Do not place passwords on a command line or commit connection strings.

## Guided hands-on lab

1. Explain each sample record in plain language. Identify the signal unit, scope, state and evidence context.
2. Add a fifth synthetic record just below the threshold and a sixth just above it. Re-run all languages and verify the comparison boundary.
3. Change one sample state without changing its signal. Explain why policy evaluation and source classification are separate concepts.
4. Add an environment or owner attribute. Group the result by that attribute and explain which team should receive a review.
5. Test an empty dataset, a missing name, a negative signal and a non-finite number. Decide which cases should fail validation and which should be quarantined.
6. Compare the SQL threshold result with the four program outputs. Investigate any mismatch before changing the policy.

## Production design checklist

- Define the system boundary, data source, metric unit, timestamp semantics and owner.
- Authenticate collectors and services; apply least privilege and rotate credentials.
- Validate external input and protect logs, traces, artifacts and dashboards from leaking secrets or personal data.
- Make ingestion and automation resilient to retries, duplicates, partial failure and delayed data.
- Add unit, integration and policy-boundary tests; document alert routing and escalation ownership.
- Record policy version, decision evidence, exceptions and expiry dates for auditability.
- Add dashboards and operational health checks for the platform itself, not only the workloads it observes.
- Require approval and a tested rollback/recovery path before high-impact remediation.

## Completion criteria

- [ ] Explain the concepts in the roadmap focus without relying on the code.
- [ ] Run the Python, Node.js, C++17 and Java examples.
- [ ] Execute the PostgreSQL exercise and explain each query.
- [ ] Verify that all five implementations use the same threshold and sample observations.
- [ ] Complete the guided lab and record one production limitation that the demo does not solve.

## Review questions

1. What failure modes or blind spots could make the signal misleading?
2. How should the design behave when the source is unavailable, delayed, duplicated or inconsistent?
3. Which decisions can be automated safely, and which require a human approval or escalation?
4. What evidence should be retained so another engineer can reproduce and audit the decision?

**Safety note:** This repository is a learning exercise using synthetic data. Never commit access tokens, passwords, private keys, real customer records or production connection strings.
