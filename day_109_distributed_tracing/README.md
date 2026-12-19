# Day 109: Distributed Tracing

**Level:** Expert  
**Roadmap focus:** OpenTelemetry, trace context propagation, spans, sampling and service dependency analysis

## Learning objectives

By the end of this lab, you should be able to explain the core architecture behind distributed tracing, identify the data and control-flow required to operate it, interpret a small operational dataset, and distinguish an educational policy check from a production implementation.

## Why this topic matters

1. A trace represents one end-to-end request. Spans represent timed operations and form a parent-child tree across services.

2. Trace context (trace ID and span ID) must propagate across HTTP, messaging and asynchronous boundaries. OpenTelemetry provides vendor-neutral APIs, SDKs and collector pipelines.

3. Sampling controls cost, but tail sampling can preserve slow or error traces. Avoid putting credentials or personal data in span attributes.

## Reference workflow

`Instrument service → create span → propagate W3C trace context → export OTLP → collector → trace backend → inspect critical path.`

The examples model one narrow, reviewable decision so that the same observations can be inspected in multiple languages and queried in SQL. They do not connect to a live distributed tracing product or cloud account.

## Metric and sample policy

The synthetic metric is **span duration in milliseconds**. The demonstration flags a record when **signal >= 500**. A `REVIEW` result is a prompt for an operator to inspect supporting evidence. It is not authorization to block a customer, delete a resource, deploy code or change production state automatically.

The sample contains 4 observations across these states: SLOW, OK, WATCH. Compare the input, threshold and result across implementations. The rule is intentionally simple; real policies need a documented unit, time window, scope, owner, exception process and false-positive review.

## Files and implementation roles

| File | What to inspect |
|---|---|
| `day_109_distributed_tracing.py` | Typed observation model, input validation, threshold function, summary and optional JSON output. |
| `day_109_distributed_tracing.js` | Node.js equivalent with explicit validation, reusable functions and JSON mode. |
| `day_109_distributed_tracing.cpp` | C++17 struct, vector, map, finite-number validation and policy evaluator. |
| `day_109_distributed_tracing.java` | Java observation class, immutable sample list, threshold evaluation and summary. |
| `day_109_distributed_tracing.sql` | PostgreSQL schema, repeatable synthetic inserts, threshold query, aggregation and index. |
| `README.md` | Concepts, workflow, execution guide, lab tasks and production checklist. |

## Run the examples

Run commands from this folder. The first four examples use standard language libraries only.

```bash
python day_109_distributed_tracing.py
python day_109_distributed_tracing.py --json
node day_109_distributed_tracing.js
node day_109_distributed_tracing.js --json
g++ -std=c++17 -O2 day_109_distributed_tracing.cpp -o demo && ./demo
javac day_109_distributed_tracing.java && java day_109_distributed_tracing
```

Run the SQL file with `psql -d YOUR_LEARNING_DATABASE -f day_109_distributed_tracing.sql` after creating a disposable PostgreSQL database. Do not place passwords on a command line or commit connection strings.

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
