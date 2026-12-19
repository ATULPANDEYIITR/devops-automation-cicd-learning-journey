"use strict";
/**
 * Day 114: Kubernetes Security Advanced
 * Metric: admission or runtime policy violation count. Review when signal >= 1.
 * Uses synthetic data only; no registry or cloud API is contacted.
 */
const assert = require("node:assert/strict");
const THRESHOLD = 1;
const OBSERVATIONS = [
  {
    "name": "privileged-pod",
    "scope": "payments-namespace",
    "signal": 2,
    "state": "DENY",
    "context": "privileged container and host namespace requested"
  },
  {
    "name": "restricted-pod",
    "scope": "catalog-namespace",
    "signal": 0,
    "state": "ALLOW",
    "context": "restricted security context satisfies policy"
  },
  {
    "name": "unbounded-workload",
    "scope": "batch-namespace",
    "signal": 1,
    "state": "DENY",
    "context": "resource limits are missing"
  },
  {
    "name": "signed-image",
    "scope": "platform-namespace",
    "signal": 0,
    "state": "ALLOW",
    "context": "image signature and identity are accepted"
  }
];

function validate(record) {
  if (!record.name || !record.scope || !record.state) {
    throw new Error("name, scope and state are required");
  }
  if (!Number.isFinite(Number(record.signal)) || Number(record.signal) < 0) {
    throw new Error("signal must be a finite, non-negative number");
  }
}
function needsAttention(record) {
  validate(record);
  return record.signal >= THRESHOLD;
}
function evaluate(records) {
  return records.map((record) => ({...record, needs_attention: needsAttention(record)}));
}
function summarize(records) {
  return records.reduce((result, record) => {
    result[record.state] = (result[record.state] || 0) + 1;
    return result;
  }, {});
}
function main() {
  const results = evaluate(OBSERVATIONS);
  assert.equal(results.length, OBSERVATIONS.length, "every input must be evaluated");
  assert.ok(results.every((row) => typeof row.needs_attention === "boolean"));
  console.log("Day 114: Kubernetes Security Advanced");
  console.log("Metric: admission or runtime policy violation count; review when signal >= " + THRESHOLD);
  for (const row of results) {
    console.log(`[${row.needs_attention ? "REVIEW" : "OK"}] ${row.name} (${row.scope}): ${row.signal} - ${row.context}`);
  }
  console.log("Summary by state:", summarize(OBSERVATIONS));
  if (process.argv.includes("--json")) {
    console.log(JSON.stringify({day:114, threshold:THRESHOLD, results, summary:summarize(OBSERVATIONS)}, null, 2));
  }
}
if (require.main === module) main();
module.exports = {THRESHOLD, OBSERVATIONS, needsAttention, evaluate, summarize};
