/**
 * Day 108: Centralized Logging
 * Synthetic operational observations; no production API or service is contacted.
 * Metric: severity rank (1=TRACE, 2=DEBUG, 3=INFO, 4=WARN, 5=ERROR, 6=CRITICAL). Review when signal >= 5.
 */
"use strict";

const THRESHOLD = 5;
const OBSERVATIONS = [
  {
    "name": "api-gateway",
    "scope": "production",
    "signal": 6,
    "state": "CRITICAL",
    "context": "upstream connection pool exhausted"
  },
  {
    "name": "worker-retry",
    "scope": "production",
    "signal": 4,
    "state": "WARN",
    "context": "retry count approaching limit"
  },
  {
    "name": "auth-failure",
    "scope": "production",
    "signal": 5,
    "state": "ERROR",
    "context": "token validation failures increased"
  },
  {
    "name": "health-probe",
    "scope": "staging",
    "signal": 2,
    "state": "DEBUG",
    "context": "readiness probe completed"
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
    console.log(JSON.stringify({ day: 108, threshold: THRESHOLD, results,
      summary: summarize(OBSERVATIONS) }, null, 2));
    return;
  }
  console.log("Day 108 - Centralized Logging");
  console.log("Metric: severity rank (1=TRACE, 2=DEBUG, 3=INFO, 4=WARN, 5=ERROR, 6=CRITICAL); review when signal >= " + THRESHOLD);
  for (const item of results) {
    const marker = item.needs_attention ? "[REVIEW]" : "[OK]";
    console.log(`${marker} ${item.name} (${item.scope}): ${item.signal} - ${item.context}`);
  }
  console.log("Summary by state:", summarize(OBSERVATIONS));
  console.log("A review flag requests human investigation, not automatic remediation.");
}

if (require.main === module) main();
module.exports = { THRESHOLD, OBSERVATIONS, needsAttention, evaluate, summarize };
