"""Day 111: DevSecOps learning lab.

Metric: security finding severity rank (1=low through 5=critical)
Review rule: signal >= 4 severity rank
The observations are synthetic and deliberately small enough to inspect.
"""
from collections import Counter
from dataclasses import dataclass
import argparse
import json
import math

THRESHOLD = 4
RECORDS = [
    {
        "name": "dependency-audit",
        "scope": "dependencies",
        "signal": 5,
        "state": "CRITICAL",
        "context": "known critical dependency advisory"
    },
    {
        "name": "secret-scan",
        "scope": "source-repository",
        "signal": 4,
        "state": "HIGH",
        "context": "possible credential pattern needs verification"
    },
    {
        "name": "sast-review",
        "scope": "application-code",
        "signal": 2,
        "state": "LOW",
        "context": "low-severity static analysis observation"
    },
    {
        "name": "container-policy",
        "scope": "build-image",
        "signal": 3,
        "state": "MEDIUM",
        "context": "base image requires routine patch review"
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
    """Return True when the configured devsecops review threshold is crossed."""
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
    parser = argparse.ArgumentParser(description="Day 111: DevSecOps")
    parser.add_argument("--json", action="store_true", help="write machine-readable results")
    args = parser.parse_args()
    for record in OBSERVATIONS:
        record.validate()
    results = evaluate(OBSERVATIONS)
    if args.json:
        print(json.dumps({"day": 111, "threshold": THRESHOLD, "results": results,
                          "summary": summarize(OBSERVATIONS)}, indent=2))
        return
    print(f"Day 111 - DevSecOps")
    print(f"Metric: security finding severity rank (1=low through 5=critical); review when signal >= {THRESHOLD}")
    for item in results:
        marker = "[REVIEW]" if item["needs_attention"] else "[OK]"
        print(f'{marker} {item["name"]} ({item["scope"]}): {item["signal"]} - {item["context"]}')
    print("Summary by state:", summarize(OBSERVATIONS))
    print("Reminder: a review flag requests human investigation; it is not an automatic remediation.")

if __name__ == "__main__":
    main()
