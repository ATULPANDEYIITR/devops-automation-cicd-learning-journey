"use strict";
/** Day 115: Platform Engineering. Synthetic data; no cloud APIs are contacted. */
const assert=require("node:assert/strict");
const THRESHOLD=30;
const OBSERVATIONS=[
  {
    "name": "golden-path-api",
    "scope": "service-template",
    "signal": 12,
    "state": "ON_TRACK",
    "context": "standard service template provisioned"
  },
  {
    "name": "custom-cluster",
    "scope": "cluster-request",
    "signal": 74,
    "state": "SLOW",
    "context": "manual approvals create a queue"
  },
  {
    "name": "preview-env",
    "scope": "preview-environment",
    "signal": 18,
    "state": "ON_TRACK",
    "context": "environment created from a reusable template"
  },
  {
    "name": "database-request",
    "scope": "database-service",
    "signal": 42,
    "state": "SLOW",
    "context": "team waits for a manual ticket"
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
  console.log("Day 115 - Platform Engineering");
  console.log("Metric: developer platform request lead time in minutes; review when signal >= "+THRESHOLD);
  for(const row of results) console.log(`[${row.needs_attention?"REVIEW":"OK"}] ${row.name} (${row.scope}): ${row.signal} - ${row.context}`);
  console.log("Summary by state:",summarize(OBSERVATIONS));
  if(process.argv.includes("--json")) console.log(JSON.stringify({day:115,threshold:THRESHOLD,results,summary:summarize(OBSERVATIONS)},null,2));
}
if(require.main===module) main();
module.exports={THRESHOLD,OBSERVATIONS,needsAttention,evaluate,summarize};
