"""Day 112: Supply Chain Security.

Metric: artifact risk score from 0 (low) to 100 (high). Review when signal >= 70.
This deterministic lab uses synthetic data and makes no production changes.
"""
from collections import Counter
from dataclasses import dataclass
import argparse
import json
import math

THRESHOLD = 70
RAW_RECORDS = [
  {
    "name": "release-api",
    "scope": "api-service",
    "signal": 88,
    "state": "UNVERIFIED",
    "context": "provenance statement is missing"
  },
  {
    "name": "release-web",
    "scope": "web-frontend",
    "signal": 24,
    "state": "VERIFIED",
    "context": "signed artifact and build attestation found"
  },
  {
    "name": "release-worker",
    "scope": "async-worker",
    "signal": 73,
    "state": "REVIEW",
    "context": "dependency inventory contains an unresolved item"
  },
  {
    "name": "release-cli",
    "scope": "deployment-cli",
    "signal": 12,
    "state": "VERIFIED",
    "context": "digest and signature match expected values"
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
    parser = argparse.ArgumentParser(description="Day 112: Supply Chain Security learning lab")
    parser.add_argument("--json", action="store_true", help="emit machine-readable output")
    args = parser.parse_args()
    results = evaluate(OBSERVATIONS)
    if args.json:
        print(json.dumps({"day": 112, "threshold": THRESHOLD,
                          "results": results, "summary": summarize(OBSERVATIONS)}, indent=2))
        return
    print("Day 112: Supply Chain Security")
    print("Metric: artifact risk score from 0 (low) to 100 (high); review when signal >= " + str(THRESHOLD))
    for row in results:
        status = "REVIEW" if row["needs_attention"] else "OK"
        print(f"[{status}] {row['name']} ({row['scope']}): {row['signal']} - {row['context']}")
    print("Summary by state:", summarize(OBSERVATIONS))
    print("A review flag is evidence for human triage, not an automatic production action.")

if __name__ == "__main__":
    main()
