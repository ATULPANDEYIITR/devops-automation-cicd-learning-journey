"use strict";
/** Day 119: Enterprise DevOps Architecture. Uses synthetic data only. */
const assert=require("node:assert/strict");
const THRESHOLD=15;
const OBSERVATIONS=[
  {
    "name": "payments-release",
    "scope": "payments-domain",
    "signal": 21,
    "state": "ELEVATED",
    "context": "release required emergency remediation"
  },
  {
    "name": "customer-portal",
    "scope": "digital-channel",
    "signal": 8,
    "state": "NORMAL",
    "context": "release passed verification"
  },
  {
    "name": "data-platform",
    "scope": "analytics-domain",
    "signal": 17,
    "state": "ELEVATED",
    "context": "configuration drift caused rollback"
  },
  {
    "name": "identity-release",
    "scope": "shared-services",
    "signal": 4,
    "state": "NORMAL",
    "context": "small batch with automated checks"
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
  console.log("Day 119 - Enterprise DevOps Architecture");
  console.log("Metric: change failure rate percentage; review when signal >= "+THRESHOLD);
  for(const row of results) console.log(`[${row.needs_attention?"REVIEW":"OK"}] ${row.name} (${row.scope}): ${row.signal} - ${row.context}`);
  console.log("Summary by state:",summarize(OBSERVATIONS));
  if(process.argv.includes("--json")) console.log(JSON.stringify({day:119,threshold:THRESHOLD,results,summary:summarize(OBSERVATIONS)},null,2));
}
if(require.main===module)main();
module.exports={THRESHOLD,OBSERVATIONS,needsAttention,evaluate,summarize};
