"""Day 118: Disaster Recovery.

Metric: observed recovery time in minutes. Flag records when signal >= 60.
This deterministic example uses synthetic observations, not live infrastructure.
"""
from collections import Counter
from dataclasses import dataclass
import argparse
import json
import math

THRESHOLD = 60
RAW_RECORDS = [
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
    return record.signal >= THRESHOLD

def evaluate(records):
    return [{"name":r.name,"scope":r.scope,"signal":r.signal,"state":r.state,
             "needs_attention":needs_attention(r),"context":r.context} for r in records]

def summarize(records):
    return dict(Counter(item.state for item in records))

def main():
    parser=argparse.ArgumentParser(description="Day 118: Disaster Recovery")
    parser.add_argument("--json",action="store_true",help="emit machine-readable output")
    args=parser.parse_args()
    results=evaluate(OBSERVATIONS)
    if args.json:
        print(json.dumps({"day":118,"threshold":THRESHOLD,"results":results,
                          "summary":summarize(OBSERVATIONS)},indent=2))
        return
    print("Day 118 - Disaster Recovery")
    print("Metric: observed recovery time in minutes; review when signal >= " + str(THRESHOLD))
    for item in results:
        state="REVIEW" if item["needs_attention"] else "OK"
        print(f"[{state}] {item['name']} ({item['scope']}): {item['signal']} - {item['context']}")
    print("Summary by state:",summarize(OBSERVATIONS))
    print("A review decision is not an automated production action.")

if __name__=="__main__": main()
