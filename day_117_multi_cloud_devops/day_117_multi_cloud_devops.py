"""Day 117: Multi-Cloud DevOps learning lab.

Metric: cross-cloud request latency in milliseconds. Flag records when signal >= 250.
This deterministic exercise uses synthetic observations, not live infrastructure.
"""
from collections import Counter
from dataclasses import dataclass
import argparse
import json
import math

THRESHOLD = 250
RAW = [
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
]

@dataclass(frozen=True)
class Observation:
    name: str
    scope: str
    signal: float
    state: str
    context: str

    def validate(self):
        if not self.name or not self.scope or not self.state:
            raise ValueError("name, scope and state are required")
        if not math.isfinite(float(self.signal)) or self.signal < 0:
            raise ValueError("signal must be finite and non-negative")

OBSERVATIONS = [Observation(**row) for row in RAW]

def needs_attention(row: Observation) -> bool:
    """Apply the review policy. A flag asks for investigation, not auto-remediation."""
    row.validate()
    return row.signal >= THRESHOLD

def evaluate(rows):
    return [{"name":r.name,"scope":r.scope,"signal":r.signal,"state":r.state,
             "needs_attention":needs_attention(r),"context":r.context} for r in rows]

def summarize(rows):
    return dict(Counter(row.state for row in rows))

def main():
    parser=argparse.ArgumentParser(description="Day 117: Multi-Cloud DevOps")
    parser.add_argument("--json",action="store_true",help="emit machine-readable output")
    args=parser.parse_args()
    results=evaluate(OBSERVATIONS)
    if args.json:
        print(json.dumps({"day":117,"threshold":THRESHOLD,"results":results,
                          "summary":summarize(OBSERVATIONS)},indent=2))
        return
    print("Day 117 - Multi-Cloud DevOps")
    print("Metric: cross-cloud request latency in milliseconds; review when signal >= " + str(THRESHOLD))
    for row in results:
        print(f"[{'REVIEW' if row['needs_attention'] else 'OK'}] {row['name']} ({row['scope']}): {row['signal']} - {row['context']}")
    print("Summary by state:",summarize(OBSERVATIONS))
    print("Synthetic policy output only; production actions require appropriate controls.")

if __name__=="__main__": main()
