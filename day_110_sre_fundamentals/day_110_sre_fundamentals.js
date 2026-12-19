/**
 * Day 110: SRE Fundamentals
 * Synthetic operational observations; no production API or service is contacted.
 * Metric: observed availability percentage. Review when signal < 99.9.
 */
"use strict";

const THRESHOLD = 99.9;
const OBSERVATIONS = [
  {
    "name": "availability-24h",
    "scope": "last-24h",
    "signal": 99.97,
    "state": "OK",
    "context": "availability within objective"
  },
  {
    "name": "availability-7d",
    "scope": "last-7d",
    "signal": 99.88,
    "state": "WATCH",
    "context": "slightly below the 99.9 percent objective"
  },
  {
    "name": "availability-30d",
    "scope": "last-30d-identity",
    "signal": 99.5,
    "state": "BREACH",
    "context": "error budget consumed faster than planned"
  },
  {
    "name": "availability-catalog",
    "scope": "last-30d-catalog",
    "signal": 99.995,
    "state": "OK",
    "context": "strong availability; review latency too"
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
  return record.signal < THRESHOLD;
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
    console.log(JSON.stringify({ day: 110, threshold: THRESHOLD, results,
      summary: summarize(OBSERVATIONS) }, null, 2));
    return;
  }
  console.log("Day 110 - SRE Fundamentals");
  console.log("Metric: observed availability percentage; review when signal < " + THRESHOLD);
  for (const item of results) {
    const marker = item.needs_attention ? "[REVIEW]" : "[OK]";
    console.log(`${marker} ${item.name} (${item.scope}): ${item.signal} - ${item.context}`);
  }
  console.log("Summary by state:", summarize(OBSERVATIONS));
  console.log("A review flag requests human investigation, not automatic remediation.");
}

if (require.main === module) main();
module.exports = { THRESHOLD, OBSERVATIONS, needsAttention, evaluate, summarize };
