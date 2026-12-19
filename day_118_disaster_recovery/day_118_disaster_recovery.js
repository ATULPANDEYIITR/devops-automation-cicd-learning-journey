"use strict";
/** Day 118: Disaster Recovery. Uses synthetic data only. */
const assert=require("node:assert/strict");
const THRESHOLD=60;
const OBSERVATIONS=[
  {
    "name": "primary-database",
    "scope": "database",
    "signal": 38,
    "state": "WITHIN_RTO",
    "context": "restore completed inside the 60-minute objective"
  },
  {
    "name": "object-storage",
    "scope": "object-store",
    "signal": 92,
    "state": "RTO_BREACH",
    "context": "recovery took longer than objective"
  },
  {
    "name": "identity-service",
    "scope": "identity",
    "signal": 54,
    "state": "WATCH",
    "context": "recovery close to the objective boundary"
  },
  {
    "name": "message-broker",
    "scope": "messaging",
    "signal": 21,
    "state": "WITHIN_RTO",
    "context": "replica promoted and backlog replayed"
  }
];

function validate(row){
  if(!row.name||!row.scope||!row.state) throw new Error("name, scope and state are required");
  if(!Number.isFinite(Number(row.signal))||Number(row.signal)<0) throw new Error("invalid signal");
}
function needsAttention(row){validate(row);return row.signal >= THRESHOLD;}
function evaluate(records){return records.map(row=>({...row,needs_attention:needsAttention(row)}));}
function summarize(records){
  return records.reduce((counts,row)=>{counts[row.state]=(counts[row.state]||0)+1;return counts;},{});
}
function main(){
  const results=evaluate(OBSERVATIONS);
  assert.equal(results.length,OBSERVATIONS.length);
  assert.ok(results.every(row=>typeof row.needs_attention==="boolean"));
  console.log("Day 118 - Disaster Recovery");
  console.log("Metric: observed recovery time in minutes; review when signal >= "+THRESHOLD);
  for(const row of results) console.log(`[${row.needs_attention?"REVIEW":"OK"}] ${row.name} (${row.scope}): ${row.signal} - ${row.context}`);
  console.log("Summary by state:",summarize(OBSERVATIONS));
  if(process.argv.includes("--json")) console.log(JSON.stringify({day:118,threshold:THRESHOLD,results,summary:summarize(OBSERVATIONS)},null,2));
}
if(require.main===module)main();
module.exports={THRESHOLD,OBSERVATIONS,needsAttention,evaluate,summarize};
