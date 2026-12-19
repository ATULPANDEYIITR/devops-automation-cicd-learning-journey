"use strict";
/**
 * Day 113: Container Security Scanning
 * Metric: critical or high vulnerability count. Review when signal >= 1.
 * Uses synthetic data only; no registry or cloud API is contacted.
 */
const assert = require("node:assert/strict");
const THRESHOLD = 1;
const OBSERVATIONS = [
  {
    "name": "api-image",
    "scope": "registry/api:1.4",
    "signal": 3,
    "state": "BLOCK",
    "context": "critical package vulnerability detected"
  },
  {
    "name": "web-image",
    "scope": "registry/web:2.1",
    "signal": 0,
    "state": "PASS",
    "context": "no critical or high findings in sample"
  },
  {
    "name": "worker-image",
    "scope": "registry/worker:3.0",
    "signal": 1,
    "state": "REVIEW",
    "context": "one high finding requires triage"
  },
  {
    "name": "agent-image",
    "scope": "registry/agent:1.8",
    "signal": 0,
    "state": "PASS",
    "context": "base image meets the sample threshold"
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
  console.log("Day 113: Container Security Scanning");
  console.log("Metric: critical or high vulnerability count; review when signal >= " + THRESHOLD);
  for (const row of results) {
    console.log(`[${row.needs_attention ? "REVIEW" : "OK"}] ${row.name} (${row.scope}): ${row.signal} - ${row.context}`);
  }
  console.log("Summary by state:", summarize(OBSERVATIONS));
  if (process.argv.includes("--json")) {
    console.log(JSON.stringify({day:113, threshold:THRESHOLD, results, summary:summarize(OBSERVATIONS)}, null, 2));
  }
}
if (require.main === module) main();
module.exports = {THRESHOLD, OBSERVATIONS, needsAttention, evaluate, summarize};
