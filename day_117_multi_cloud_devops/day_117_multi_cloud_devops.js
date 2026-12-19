"use strict";
/** Day 117: Multi-Cloud DevOps. Synthetic data; no cloud APIs are contacted. */
const assert=require("node:assert/strict");
const THRESHOLD=250;
const OBSERVATIONS=[
  {
    "name": "aws-primary",
    "scope": "aws/us-east",
    "signal": 120,
    "state": "HEALTHY",
    "context": "primary region within latency objective"
  },
  {
    "name": "azure-secondary",
    "scope": "azure/west-europe",
    "signal": 290,
    "state": "DEGRADED",
    "context": "inter-cloud route adds latency"
  },
  {
    "name": "gcp-analytics",
    "scope": "gcp/europe-west",
    "signal": 180,
    "state": "HEALTHY",
    "context": "analytics workload meets target"
  },
  {
    "name": "cross-cloud-replica",
    "scope": "aws-to-azure",
    "signal": 410,
    "state": "SLOW",
    "context": "replication path needs capacity review"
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
  console.log("Day 117 - Multi-Cloud DevOps");
  console.log("Metric: cross-cloud request latency in milliseconds; review when signal >= "+THRESHOLD);
  for(const row of results) console.log(`[${row.needs_attention?"REVIEW":"OK"}] ${row.name} (${row.scope}): ${row.signal} - ${row.context}`);
  console.log("Summary by state:",summarize(OBSERVATIONS));
  if(process.argv.includes("--json")) console.log(JSON.stringify({day:117,threshold:THRESHOLD,results,summary:summarize(OBSERVATIONS)},null,2));
}
if(require.main===module) main();
module.exports={THRESHOLD,OBSERVATIONS,needsAttention,evaluate,summarize};
