/**
 * Day 109: Distributed Tracing
 * Synthetic operational observations; no production API or service is contacted.
 * Metric: span duration in milliseconds. Review when signal >= 500.
 */
"use strict";

const THRESHOLD = 500;
const OBSERVATIONS = [
  {
    "name": "checkout-trace",
    "scope": "checkout-service",
    "signal": 920,
    "state": "SLOW",
    "context": "database span dominates end-to-end latency"
  },
  {
    "name": "catalog-trace",
    "scope": "catalog-service",
    "signal": 180,
    "state": "OK",
    "context": "cache hit; short service span"
  },
  {
    "name": "payment-trace",
    "scope": "payment-service",
    "signal": 640,
    "state": "SLOW",
    "context": "external provider call is slow"
  },
  {
    "name": "profile-trace",
    "scope": "profile-service",
    "signal": 410,
    "state": "WATCH",
    "context": "near the latency objective"
  }
];

function validate(record) {
  if (!record.name || !record.scope || !record.state) {
    throw new Error("name, scope and state are required");
  }
  if (!Number.isFinite(Number(record.signal)) || Number(record.signal) < 0) {
    throw new Error(`Invalid signal for ${record.name}: ${record.signal}`);
  }
}

function needsAttention(record) {
  // Keep this policy in one function so it can be unit-tested and reviewed.
  validate(record);
  return record.signal >= THRESHOLD;
}

function evaluate(records) {
  return records.map((record) => ({
    name: record.name,
    scope: record.scope,
    signal: record.signal,
    state: record.state,
    needs_attention: needsAttention(record),
    context: record.context,
  }));
}

function summarize(records) {
  return records.reduce((counts, record) => {
    counts[record.state] = (counts[record.state] || 0) + 1;
    return counts;
  }, {});
}

function main() {
  const results = evaluate(OBSERVATIONS);
  if (process.argv.includes("--json")) {
    console.log(JSON.stringify({ day: 109, threshold: THRESHOLD, results,
      summary: summarize(OBSERVATIONS) }, null, 2));
    return;
  }
  console.log("Day 109 - Distributed Tracing");
  console.log("Metric: span duration in milliseconds; review when signal >= " + THRESHOLD);
  for (const item of results) {
    const marker = item.needs_attention ? "[REVIEW]" : "[OK]";
    console.log(`${marker} ${item.name} (${item.scope}): ${item.signal} - ${item.context}`);
  }
  console.log("Summary by state:", summarize(OBSERVATIONS));
  console.log("A review flag requests human investigation, not automatic remediation.");
}

if (require.main === module) main();
module.exports = { THRESHOLD, OBSERVATIONS, needsAttention, evaluate, summarize };
