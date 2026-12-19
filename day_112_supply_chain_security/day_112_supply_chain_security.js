"use strict";
/**
 * Day 112: Supply Chain Security
 * Metric: artifact risk score from 0 (low) to 100 (high). Review when signal >= 70.
 * Uses synthetic data only; no registry or cloud API is contacted.
 */
const assert = require("node:assert/strict");
const THRESHOLD = 70;
const OBSERVATIONS = [
  {
    "name": "release-api",
    "scope": "api-service",
    "signal": 88,
    "state": "UNVERIFIED",
    "context": "provenance statement is missing"
  },
  {
    "name": "release-web",
    "scope": "web-frontend",
    "signal": 24,
    "state": "VERIFIED",
    "context": "signed artifact and build attestation found"
  },
  {
    "name": "release-worker",
    "scope": "async-worker",
    "signal": 73,
    "state": "REVIEW",
    "context": "dependency inventory contains an unresolved item"
  },
  {
    "name": "release-cli",
    "scope": "deployment-cli",
    "signal": 12,
    "state": "VERIFIED",
    "context": "digest and signature match expected values"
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
  console.log("Day 112: Supply Chain Security");
  console.log("Metric: artifact risk score from 0 (low) to 100 (high); review when signal >= " + THRESHOLD);
  for (const row of results) {
    console.log(`[${row.needs_attention ? "REVIEW" : "OK"}] ${row.name} (${row.scope}): ${row.signal} - ${row.context}`);
  }
  console.log("Summary by state:", summarize(OBSERVATIONS));
  if (process.argv.includes("--json")) {
    console.log(JSON.stringify({day:112, threshold:THRESHOLD, results, summary:summarize(OBSERVATIONS)}, null, 2));
  }
}
if (require.main === module) main();
module.exports = {THRESHOLD, OBSERVATIONS, needsAttention, evaluate, summarize};
