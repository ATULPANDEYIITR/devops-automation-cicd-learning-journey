"use strict";
/** Day 120: Capstone Project. Uses synthetic data only. */
const assert=require("node:assert/strict");
const THRESHOLD=90;
const OBSERVATIONS=[
  {
    "name": "build-stage",
    "scope": "CI-pipeline",
    "signal": 96,
    "state": "READY",
    "context": "tests and quality gates passed"
  },
  {
    "name": "security-stage",
    "scope": "security-gates",
    "signal": 72,
    "state": "BLOCKED",
    "context": "image scan and provenance checks incomplete"
  },
  {
    "name": "gitops-stage",
    "scope": "deployment-sync",
    "signal": 94,
    "state": "READY",
    "context": "desired state reconciled successfully"
  },
  {
    "name": "recovery-stage",
    "scope": "recovery-test",
    "signal": 84,
    "state": "REVIEW",
    "context": "restore evidence needs improvement"
  }
];

function validate(row){
  if(!row.name||!row.scope||!row.state) throw new Error("name, scope and state are required");
  if(!Number.isFinite(Number(row.signal))||Number(row.signal)<0) throw new Error("invalid signal");
}
function needsAttention(row){validate(row);return row.signal < THRESHOLD;}
function evaluate(records){return records.map(row=>({...row,needs_attention:needsAttention(row)}));}
function summarize(records){
  return records.reduce((counts,row)=>{counts[row.state]=(counts[row.state]||0)+1;return counts;},{});
}
function main(){
  const results=evaluate(OBSERVATIONS);
  assert.equal(results.length,OBSERVATIONS.length);
  assert.ok(results.every(row=>typeof row.needs_attention==="boolean"));
  console.log("Day 120 - Capstone Project");
  console.log("Metric: release readiness score from 0 to 100; review when signal < "+THRESHOLD);
  for(const row of results) console.log(`[${row.needs_attention?"REVIEW":"OK"}] ${row.name} (${row.scope}): ${row.signal} - ${row.context}`);
  console.log("Summary by state:",summarize(OBSERVATIONS));
  if(process.argv.includes("--json")) console.log(JSON.stringify({day:120,threshold:THRESHOLD,results,summary:summarize(OBSERVATIONS)},null,2));
}
if(require.main===module)main();
module.exports={THRESHOLD,OBSERVATIONS,needsAttention,evaluate,summarize};
