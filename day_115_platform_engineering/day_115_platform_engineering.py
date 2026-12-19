"""Day 115: Platform Engineering learning lab.

Metric: developer platform request lead time in minutes. Flag records when signal >= 30.
This deterministic exercise uses synthetic observations, not live infrastructure.
"""
from collections import Counter
from dataclasses import dataclass
import argparse
import json
import math

THRESHOLD = 30
RAW = [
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
    parser=argparse.ArgumentParser(description="Day 115: Platform Engineering")
    parser.add_argument("--json",action="store_true",help="emit machine-readable output")
    args=parser.parse_args()
    results=evaluate(OBSERVATIONS)
    if args.json:
        print(json.dumps({"day":115,"threshold":THRESHOLD,"results":results,
                          "summary":summarize(OBSERVATIONS)},indent=2))
        return
    print("Day 115 - Platform Engineering")
    print("Metric: developer platform request lead time in minutes; review when signal >= " + str(THRESHOLD))
    for row in results:
        print(f"[{'REVIEW' if row['needs_attention'] else 'OK'}] {row['name']} ({row['scope']}): {row['signal']} - {row['context']}")
    print("Summary by state:",summarize(OBSERVATIONS))
    print("Synthetic policy output only; production actions require appropriate controls.")

if __name__=="__main__": main()
