/**
 * Day 111: DevSecOps
 * Synthetic operational observations; no production API or service is contacted.
 * Metric: security finding severity rank (1=low through 5=critical). Review when signal >= 4.
 */
"use strict";

const THRESHOLD = 4;
const OBSERVATIONS = [
  {
    "name": "dependency-audit",
    "scope": "dependencies",
    "signal": 5,
    "state": "CRITICAL",
    "context": "known critical dependency advisory"
  },
  {
    "name": "secret-scan",
    "scope": "source-repository",
    "signal": 4,
    "state": "HIGH",
    "context": "possible credential pattern needs verification"
  },
  {
    "name": "sast-review",
    "scope": "application-code",
    "signal": 2,
    "state": "LOW",
    "context": "low-severity static analysis observation"
  },
  {
    "name": "container-policy",
    "scope": "build-image",
    "signal": 3,
    "state": "MEDIUM",
    "context": "base image requires routine patch review"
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
    console.log(JSON.stringify({ day: 111, threshold: THRESHOLD, results,
      summary: summarize(OBSERVATIONS) }, null, 2));
    return;
  }
  console.log("Day 111 - DevSecOps");
  console.log("Metric: security finding severity rank (1=low through 5=critical); review when signal >= " + THRESHOLD);
  for (const item of results) {
    const marker = item.needs_attention ? "[REVIEW]" : "[OK]";
    console.log(`${marker} ${item.name} (${item.scope}): ${item.signal} - ${item.context}`);
  }
  console.log("Summary by state:", summarize(OBSERVATIONS));
  console.log("A review flag requests human investigation, not automatic remediation.");
}

if (require.main === module) main();
module.exports = { THRESHOLD, OBSERVATIONS, needsAttention, evaluate, summarize };
