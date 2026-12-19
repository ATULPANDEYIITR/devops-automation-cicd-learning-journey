# Day 112: Supply Chain Security

**Level:** Expert  
**Roadmap focus:** SBOM, provenance, artifact signing, attestations, trusted build inputs and release verification

## Learning objectives

This lab develops a practical understanding of supply chain security. You will learn the key concepts, follow the operational workflow, run a small policy evaluation in four programming languages, query the same sample evidence in PostgreSQL, and identify the controls needed before production use.

## Core concepts

1. A software supply chain includes source repositories, maintainers, dependencies, build runners, build definitions, artifact registries and deployment identities. A compromise in any link can affect the final release.

2. An SBOM inventories components and versions. Provenance records where, how and by whom an artifact was built. An attestation binds claims to a specific artifact digest so consumers can verify the evidence.

3. Sign immutable artifact digests and verify signatures and trusted identities before deployment. Pin dependencies, protect build workflows, isolate runners and keep signing keys out of source code.

## Reference workflow

`Source commit → dependency resolution → isolated build → SBOM generation → provenance attestation → artifact digest and signature → registry → deployment-time verification.`

The workflow is a reference architecture, not an active integration. All code in this folder is a deterministic simulation using synthetic records. No real registry, Kubernetes cluster, signing service, cloud account or production environment is accessed.

## Policy exercise

The sample signal measures **artifact risk score from 0 (low) to 100 (high)**. The lab marks a record for review when **signal >= 70**. Every implementation validates its input, applies the same threshold and reports the context. A review result is a request for a person to inspect evidence, not automatic permission to block a release or change a running system.

The threshold is intentionally simple so you can compare results across languages. A production policy also needs a unit, scope, data freshness rules, exception owner, expiry, evidence retention and a process for handling false positives.

## Files

| File | Purpose |
|---|---|
| `day_112_supply_chain_security.py` | Python dataclass, input validation, threshold evaluator, summary and optional JSON output. |
| `day_112_supply_chain_security.js` | Node.js implementation with reusable functions and assertions. |
| `day_112_supply_chain_security.cpp` | C++17 implementation using a typed record, standard containers and validation. |
| `day_112_supply_chain_security.java` | Java 11+ implementation with immutable records and state aggregation. |
| `day_112_supply_chain_security.sql` | PostgreSQL table, idempotent sample inserts, policy query, summary and index. |
| `README.md` | Concept explanation, run commands, guided lab and completion checklist. |

## Run the examples

Run commands from this directory. Python 3.10+ and Node.js 18+ use standard libraries only. C++ requires a C++17 compiler such as `g++`; Java requires JDK 11 or later. SQL targets PostgreSQL.

```bash
python day_112_supply_chain_security.py
python day_112_supply_chain_security.py --json
node day_112_supply_chain_security.js
node day_112_supply_chain_security.js --json
g++ -std=c++17 -O2 day_112_supply_chain_security.cpp -o demo && ./demo
javac day_112_supply_chain_security.java && java day_112_supply_chain_security
```

Execute the SQL using a disposable PostgreSQL database, for example:
`psql -d YOUR_LEARNING_DATABASE -f day_112_supply_chain_security.sql`.
Do not put credentials on the command line or commit connection strings.

## Guided lab

1. Explain what each sample field means and why the metric is relevant to supply chain security.
2. Add two synthetic records immediately below and above the threshold. Verify that all language implementations make the same decision.
3. Add an environment, owner or policy-version field and decide how it should affect reporting.
4. Test empty input, missing values, negative values and duplicate record IDs. Document which cases should be rejected or safely ignored.
5. Compare the SQL query result with each program's output and investigate any mismatch.
6. Describe which real platform components would generate the evidence and which team would own a review.

## Production-readiness checklist

- Define the threat or reliability model and the boundaries of the system being evaluated.
- Validate evidence and record its source, timestamp, version and integrity.
- Use least-privilege service identities, protected credentials and auditable access.
- Make scanning, validation and reporting repeatable; handle retries, duplicate data and unavailable dependencies.
- Document severity, remediation owner, exception approval, exception expiry and evidence needed to close a finding.
- Test policy boundaries and failure modes in CI before using the gate on a production release.
- Separate detection from remediation; require explicit approval and a tested rollback path for high-impact changes.

## Completion criteria

- [ ] Explain the main concepts and reference workflow without reading the source code.
- [ ] Run Python, Node.js, C++17 and Java examples successfully.
- [ ] Execute the PostgreSQL schema and queries in a disposable database.
- [ ] Confirm that all implementations use the same metric, threshold and sample records.
- [ ] Complete the guided lab and record one production limitation.

## Review questions

1. How could an incomplete, stale or misleading source of evidence cause a false pass?
2. How should a policy behave if the scanner, registry, admission service or evidence store is unavailable?
3. Which exceptions are acceptable, who can approve them and how will expiry be enforced?
4. What information must be preserved to reproduce the decision during an audit or incident?

**Safety note:** This public learning lab uses synthetic data. Never commit tokens, passwords, private keys, customer information or production connection strings.
