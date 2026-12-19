"""Day 109: Distributed Tracing learning lab.

Metric: span duration in milliseconds
Review rule: signal >= 500 milliseconds
The observations are synthetic and deliberately small enough to inspect.
"""
from collections import Counter
from dataclasses import dataclass
import argparse
import json
import math

THRESHOLD = 500
RECORDS = [
    {
        "name": "checkout-trace",
        "scope": "checkout-service",
        "signal": 920,
        "state": "SLOW",
        "context": "database span dominates end-to-end latency"
    },
    {
        "name": "catalog-trace",
        "scope": "catalog-service",
        "signal": 180,
        "state": "OK",
        "context": "cache hit; short service span"
    },
    {
        "name": "payment-trace",
        "scope": "payment-service",
        "signal": 640,
        "state": "SLOW",
        "context": "external provider call is slow"
    },
    {
        "name": "profile-trace",
        "scope": "profile-service",
        "signal": 410,
        "state": "WATCH",
        "context": "near the latency objective"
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
        """Reject incomplete or non-finite data before applying an operational rule."""
        if not self.name or not self.scope or not self.state:
            raise ValueError("name, scope and state are required")
        if not math.isfinite(float(self.signal)) or self.signal < 0:
            raise ValueError(f"invalid signal for {self.name}: {self.signal}")

OBSERVATIONS = [Observation(**item) for item in RECORDS]

def needs_attention(record: Observation) -> bool:
    """Return True when the configured distributed tracing review threshold is crossed."""
    record.validate()
    return record.signal >= THRESHOLD

def summarize(records):
    """Count event states; in production this is commonly grouped by service and time window."""
    return dict(Counter(record.state for record in records))

def evaluate(records):
    results = []
    for record in records:
        review = needs_attention(record)
        results.append({
            "name": record.name,
            "scope": record.scope,
            "signal": record.signal,
            "state": record.state,
            "needs_attention": review,
            "decision": "REVIEW" if review else "OK",
            "context": record.context,
        })
    return results

def main():
    parser = argparse.ArgumentParser(description="Day 109: Distributed Tracing")
    parser.add_argument("--json", action="store_true", help="write machine-readable results")
    args = parser.parse_args()
    for record in OBSERVATIONS:
        record.validate()
    results = evaluate(OBSERVATIONS)
    if args.json:
        print(json.dumps({"day": 109, "threshold": THRESHOLD, "results": results,
                          "summary": summarize(OBSERVATIONS)}, indent=2))
        return
    print(f"Day 109 - Distributed Tracing")
    print(f"Metric: span duration in milliseconds; review when signal >= {THRESHOLD}")
    for item in results:
        marker = "[REVIEW]" if item["needs_attention"] else "[OK]"
        print(f'{marker} {item["name"]} ({item["scope"]}): {item["signal"]} - {item["context"]}')
    print("Summary by state:", summarize(OBSERVATIONS))
    print("Reminder: a review flag requests human investigation; it is not an automatic remediation.")

if __name__ == "__main__":
    main()
