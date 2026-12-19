"""Day 120: Capstone Project.

Metric: release readiness score from 0 to 100. Flag records when signal < 90.
This deterministic example uses synthetic observations, not live infrastructure.
"""
from collections import Counter
from dataclasses import dataclass
import argparse
import json
import math

THRESHOLD = 90
RAW_RECORDS = [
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

OBSERVATIONS = [Observation(**record) for record in RAW_RECORDS]

def needs_attention(record: Observation) -> bool:
    """Apply a transparent threshold; review flags require human interpretation."""
    record.validate()
    return record.signal < THRESHOLD

def evaluate(records):
    return [{"name":r.name,"scope":r.scope,"signal":r.signal,"state":r.state,
             "needs_attention":needs_attention(r),"context":r.context} for r in records]

def summarize(records):
    return dict(Counter(item.state for item in records))

def main():
    parser=argparse.ArgumentParser(description="Day 120: Capstone Project")
    parser.add_argument("--json",action="store_true",help="emit machine-readable output")
    args=parser.parse_args()
    results=evaluate(OBSERVATIONS)
    if args.json:
        print(json.dumps({"day":120,"threshold":THRESHOLD,"results":results,
                          "summary":summarize(OBSERVATIONS)},indent=2))
        return
    print("Day 120 - Capstone Project")
    print("Metric: release readiness score from 0 to 100; review when signal < " + str(THRESHOLD))
    for item in results:
        state="REVIEW" if item["needs_attention"] else "OK"
        print(f"[{state}] {item['name']} ({item['scope']}): {item['signal']} - {item['context']}")
    print("Summary by state:",summarize(OBSERVATIONS))
    print("A review decision is not an automated production action.")

if __name__=="__main__": main()
