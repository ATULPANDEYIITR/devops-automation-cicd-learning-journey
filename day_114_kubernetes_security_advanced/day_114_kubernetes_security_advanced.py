"""Day 114: Kubernetes Security Advanced.

Metric: admission or runtime policy violation count. Review when signal >= 1.
This deterministic lab uses synthetic data and makes no production changes.
"""
from collections import Counter
from dataclasses import dataclass
import argparse
import json
import math

THRESHOLD = 1
RAW_RECORDS = [
  {
    "name": "privileged-pod",
    "scope": "payments-namespace",
    "signal": 2,
    "state": "DENY",
    "context": "privileged container and host namespace requested"
  },
  {
    "name": "restricted-pod",
    "scope": "catalog-namespace",
    "signal": 0,
    "state": "ALLOW",
    "context": "restricted security context satisfies policy"
  },
  {
    "name": "unbounded-workload",
    "scope": "batch-namespace",
    "signal": 1,
    "state": "DENY",
    "context": "resource limits are missing"
  },
  {
    "name": "signed-image",
    "scope": "platform-namespace",
    "signal": 0,
    "state": "ALLOW",
    "context": "image signature and identity are accepted"
  }
]

@dataclass(frozen=True)
class Observation:
    name: str
    scope: str
    signal: float
    state: str
    context: str

    def validate(self) -> None:
        if not self.name or not self.scope or not self.state:
            raise ValueError("name, scope and state are required")
        if not math.isfinite(float(self.signal)) or self.signal < 0:
            raise ValueError(f"invalid signal for {self.name}")

OBSERVATIONS = [Observation(**item) for item in RAW_RECORDS]

def needs_attention(record: Observation) -> bool:
    """Apply the explicit threshold; investigate a flag rather than auto-remediating."""
    record.validate()
    return record.signal >= THRESHOLD

def evaluate(records):
    return [
        {"name": item.name, "scope": item.scope, "signal": item.signal,
         "state": item.state, "needs_attention": needs_attention(item),
         "context": item.context}
        for item in records
    ]

def summarize(records):
    """Count records by source state so that operators can compare categories."""
    return dict(Counter(item.state for item in records))

def main():
    parser = argparse.ArgumentParser(description="Day 114: Kubernetes Security Advanced learning lab")
    parser.add_argument("--json", action="store_true", help="emit machine-readable output")
    args = parser.parse_args()
    results = evaluate(OBSERVATIONS)
    if args.json:
        print(json.dumps({"day": 114, "threshold": THRESHOLD,
                          "results": results, "summary": summarize(OBSERVATIONS)}, indent=2))
        return
    print("Day 114: Kubernetes Security Advanced")
    print("Metric: admission or runtime policy violation count; review when signal >= " + str(THRESHOLD))
    for row in results:
        status = "REVIEW" if row["needs_attention"] else "OK"
        print(f"[{status}] {row['name']} ({row['scope']}): {row['signal']} - {row['context']}")
    print("Summary by state:", summarize(OBSERVATIONS))
    print("A review flag is evidence for human triage, not an automatic production action.")

if __name__ == "__main__":
    main()
