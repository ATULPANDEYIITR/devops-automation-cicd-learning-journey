"""Day 108: Centralized Logging learning lab.

Metric: severity rank (1=TRACE, 2=DEBUG, 3=INFO, 4=WARN, 5=ERROR, 6=CRITICAL)
Review rule: signal >= 5 severity rank
The observations are synthetic and deliberately small enough to inspect.
"""
from collections import Counter
from dataclasses import dataclass
import argparse
import json
import math

THRESHOLD = 5
RECORDS = [
    {
        "name": "api-gateway",
        "scope": "production",
        "signal": 6,
        "state": "CRITICAL",
        "context": "upstream connection pool exhausted"
    },
    {
        "name": "worker-retry",
        "scope": "production",
        "signal": 4,
        "state": "WARN",
        "context": "retry count approaching limit"
    },
    {
        "name": "auth-failure",
        "scope": "production",
        "signal": 5,
        "state": "ERROR",
        "context": "token validation failures increased"
    },
    {
        "name": "health-probe",
        "scope": "staging",
        "signal": 2,
        "state": "DEBUG",
        "context": "readiness probe completed"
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
    """Return True when the configured centralized logging review threshold is crossed."""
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
    parser = argparse.ArgumentParser(description="Day 108: Centralized Logging")
    parser.add_argument("--json", action="store_true", help="write machine-readable results")
    args = parser.parse_args()
    for record in OBSERVATIONS:
        record.validate()
    results = evaluate(OBSERVATIONS)
    if args.json:
        print(json.dumps({"day": 108, "threshold": THRESHOLD, "results": results,
                          "summary": summarize(OBSERVATIONS)}, indent=2))
        return
    print(f"Day 108 - Centralized Logging")
    print(f"Metric: severity rank (1=TRACE, 2=DEBUG, 3=INFO, 4=WARN, 5=ERROR, 6=CRITICAL); review when signal >= {THRESHOLD}")
    for item in results:
        marker = "[REVIEW]" if item["needs_attention"] else "[OK]"
        print(f'{marker} {item["name"]} ({item["scope"]}): {item["signal"]} - {item["context"]}')
    print("Summary by state:", summarize(OBSERVATIONS))
    print("Reminder: a review flag requests human investigation; it is not an automatic remediation.")

if __name__ == "__main__":
    main()
