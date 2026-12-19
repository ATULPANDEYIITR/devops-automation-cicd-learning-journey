"use strict";
/** Day 116: Self-Service Infrastructure. Synthetic data; no cloud APIs are contacted. */
const assert=require("node:assert/strict");
const THRESHOLD=10;
const OBSERVATIONS=[
  {
    "name": "dev-environment",
    "scope": "development",
    "signal": 2,
    "state": "HEALTHY",
    "context": "template completed with standard policy"
  },
  {
    "name": "staging-database",
    "scope": "staging",
    "signal": 18,
    "state": "DEGRADED",
    "context": "quota and configuration validation failures"
  },
  {
    "name": "preview-stack",
    "scope": "preview",
    "signal": 0,
    "state": "HEALTHY",
    "context": "ephemeral environment created successfully"
  },
  {
    "name": "test-cluster",
    "scope": "testing",
    "signal": 9,
    "state": "WATCH",
    "context": "failure rate approaches the alert threshold"
  }
];

function validate(row){
  if(!row.name||!row.scope||!row.state) throw new Error("name, scope and state are required");
  if(!Number.isFinite(Number(row.signal))||Number(row.signal)<0) throw new Error("invalid signal");
}
function needsAttention(row){ validate(row); return row.signal >= THRESHOLD; }
function evaluate(rows){ return rows.map(row=>({...row,needs_attention:needsAttention(row)})); }
function summarize(rows){
  return rows.reduce((acc,row)=>{acc[row.state]=(acc[row.state]||0)+1;return acc;},{});
}
function main(){
  const results=evaluate(OBSERVATIONS);
  assert.equal(results.length,OBSERVATIONS.length);
  assert.ok(results.every(row=>typeof row.needs_attention==="boolean"));
  console.log("Day 116 - Self-Service Infrastructure");
  console.log("Metric: failed self-service provisioning percentage; review when signal >= "+THRESHOLD);
  for(const row of results) console.log(`[${row.needs_attention?"REVIEW":"OK"}] ${row.name} (${row.scope}): ${row.signal} - ${row.context}`);
  console.log("Summary by state:",summarize(OBSERVATIONS));
  if(process.argv.includes("--json")) console.log(JSON.stringify({day:116,threshold:THRESHOLD,results,summary:summarize(OBSERVATIONS)},null,2));
}
if(require.main===module) main();
module.exports={THRESHOLD,OBSERVATIONS,needsAttention,evaluate,summarize};
