#!/usr/bin/env python3
"""Read a URG text dashboard and enforce one named aggregate metric."""

from __future__ import annotations

import argparse
from pathlib import Path
import re


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dashboard", type=Path, required=True)
    parser.add_argument(
        "--metric",
        choices=["score", "line", "cond", "toggle", "fsm", "branch", "assert", "group"],
        required=True,
    )
    parser.add_argument("--minimum", type=float, default=99.0)
    args = parser.parse_args()

    text = args.dashboard.read_text(errors="replace")
    match = re.search(
        r"Total Coverage Summary\s+"
        r"SCORE\s+LINE\s+COND\s+TOGGLE\s+FSM\s+BRANCH\s+ASSERT\s+GROUP\s+"
        r"([0-9.]+|--)\s+([0-9.]+|--)\s+([0-9.]+|--)\s+"
        r"([0-9.]+|--)\s+([0-9.]+|--)\s+([0-9.]+|--)\s+"
        r"([0-9.]+|--)\s+([0-9.]+|--)",
        text,
        re.DOTALL,
    )
    if not match:
        print(f"FAIL: coverage summary not found in {args.dashboard}")
        return 1
    names = ["score", "line", "cond", "toggle", "fsm", "branch", "assert", "group"]
    raw = dict(zip(names, match.groups(), strict=True))[args.metric]
    if raw == "--":
        print(f"FAIL: {args.metric} coverage is unavailable")
        return 1
    value = float(raw)
    passed = value >= args.minimum
    print(
        f"{'PASS' if passed else 'FAIL'}: {args.metric} coverage "
        f"{value:.2f}% (minimum {args.minimum:.2f}%)"
    )
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
