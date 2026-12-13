#!/usr/bin/env python3
"""
Progressive Delivery Simulator
Supports canary deployments, blue-green deployments,
automated promotion, health checks, and automatic rollback.

Python 3.9+
"""

from __future__ import annotations

import argparse
import csv
import sys
from dataclasses import dataclass
from enum import Enum
from typing import List


class Strategy(str, Enum):
    CANARY = "canary"
    BLUE_GREEN = "blue-green"


class DeploymentStatus(str, Enum):
    IN_PROGRESS = "IN_PROGRESS"
    PROMOTED = "PROMOTED"
    ROLLED_BACK = "ROLLED_BACK"


@dataclass(frozen=True)
class Thresholds:
    max_error_rate: float = 2.0
    max_latency_ms: float = 500.0
    min_requests: int = 100


@dataclass(frozen=True)
class Observation:
    error_rate_pct: float
    p95_latency_ms: float
    requests: int

    def validate(self) -> None:
        if not 0 <= self.error_rate_pct <= 100:
            raise ValueError("Error rate must be between 0 and 100.")
        if not 0 <= self.p95_latency_ms <= 10_000_000:
            raise ValueError("Latency must be between 0 and 10,000,000 ms.")
        if not 0 <= self.requests <= 2_147_483_647:
            raise ValueError("Invalid request count.")


@dataclass
class Deployment:
    strategy: Strategy
    thresholds: Thresholds
    status: DeploymentStatus = DeploymentStatus.IN_PROGRESS
    traffic_percentage: int = 0
    stage: int = 0

    @property
    def stages(self) -> List[int]:
        if self.strategy == Strategy.CANARY:
            return [5, 25, 50, 100]
        return [0, 100]

    def evaluate(self, observation: Observation) -> bool:
        observation.validate()

        failures = []

        if observation.requests < self.thresholds.min_requests:
            failures.append("Insufficient requests")

        if observation.error_rate_pct > self.thresholds.max_error_rate:
            failures.append("Error rate exceeds threshold")

        if observation.p95_latency_ms > self.thresholds.max_latency_ms:
            failures.append("Latency exceeds threshold")

        print(
            f"Metrics: errors={observation.error_rate_pct:.2f}%, "
            f"p95={observation.p95_latency_ms:.2f}ms, "
            f"requests={observation.requests}"
        )

        if failures:
            self.rollback()
            for failure in failures:
                print(f"FAILED: {failure}")
            return False

        print("Health checks passed.")
        return True

    def rollback(self) -> None:
        self.status = DeploymentStatus.ROLLED_BACK
        self.traffic_percentage = 0
        print("AUTOMATIC ROLLBACK: Previous stable version restored.")

    def run(self, observations: List[Observation]) -> None:
        if self.status != DeploymentStatus.IN_PROGRESS:
            raise RuntimeError("Deployment has already been processed.")

        if len(observations) != len(self.stages):
            raise ValueError(
                f"{self.strategy.value} requires exactly "
                f"{len(self.stages)} observations."
            )

        print(f"\nStarting {self.strategy.value} deployment.")

        for index, observation in enumerate(observations):
            target = self.stages[index]

            print(f"\nStage {index + 1}: target traffic = {target}%")

            if not self.evaluate(observation):
                return

            self.traffic_percentage = target
            self.stage = index + 1

            print(f"Traffic successfully shifted to {target}%.")

        self.status = DeploymentStatus.PROMOTED
        self.traffic_percentage = 100
        print("\nAUTOMATIC PROMOTION SUCCESSFUL.")
        print("New application version is fully deployed.")

    def report(self) -> None:
        print("\n========== DEPLOYMENT REPORT ==========")
        print(f"Strategy: {self.strategy.value}")
        print(f"Status: {self.status.value}")
        print(f"Completed stages: {self.stage}")
        print(f"Final traffic: {self.traffic_percentage}%")
        print("=======================================")


def read_observations() -> List[Observation]:
    observations = []

    print(
        "Enter one observation per line: "
        "error_rate_pct,p95_latency_ms,requests"
    )
    print("Finish input with EOF (Ctrl+Z on Windows, Ctrl+D on Unix).")

    reader = csv.reader(sys.stdin)

    for line_number, row in enumerate(reader, start=1):
        if not row:
            continue

        if len(row) != 3:
            raise ValueError(f"Line {line_number}: expected 3 values.")

        try:
            observation = Observation(
                error_rate_pct=float(row[0].strip()),
                p95_latency_ms=float(row[1].strip()),
                requests=int(row[2].strip())
            )
            observation.validate()
            observations.append(observation)
        except (ValueError, OverflowError) as exc:
            raise ValueError(
                f"Invalid input on line {line_number}: {exc}"
            ) from exc

    return observations


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Progressive delivery deployment simulator."
    )
    parser.add_argument(
        "--strategy",
        choices=[strategy.value for strategy in Strategy],
        required=True
    )
    parser.add_argument("--max-errors", type=float, default=2.0)
    parser.add_argument("--max-latency", type=float, default=500.0)
    parser.add_argument("--min-requests", type=int, default=100)

    args = parser.parse_args()

    try:
        if not 0 <= args.max_errors <= 100:
            raise ValueError("Maximum errors must be between 0 and 100.")

        if not 0 <= args.max_latency <= 10_000_000:
            raise ValueError("Invalid maximum latency.")

        if not 1 <= args.min_requests <= 2_147_483_647:
            raise ValueError("Minimum requests must be positive.")

        observations = read_observations()

        deployment = Deployment(
            strategy=Strategy(args.strategy),
            thresholds=Thresholds(
                max_error_rate=args.max_errors,
                max_latency_ms=args.max_latency,
                min_requests=args.min_requests
            )
        )

        deployment.run(observations)
        deployment.report()

        return (
            0 if deployment.status == DeploymentStatus.PROMOTED
            else 1
        )

    except (ValueError, RuntimeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
