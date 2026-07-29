#!/usr/bin/env python3
"""Read a URG text dashboard and enforce one named aggregate metric."""

from __future__ import annotations

import argparse
from pathlib import Path
import re


def read_summary(text: str) -> dict[str, str]:
    """Return the aggregate URG row without assuming optional columns exist."""

    summary_match = re.search(
        r"^Total Coverage Summary\s*$([\s\S]*?)(?:^-{3,}\s*$|\Z)",
        text,
        re.MULTILINE,
    )
    if not summary_match:
        return {}

    lines = [
        line.split()
        for line in summary_match.group(1).splitlines()
        if line.strip()
    ]
    for index, columns in enumerate(lines[:-1]):
        names = [column.lower() for column in columns]
        if not names or names[0] != "score":
            continue
        values = lines[index + 1]
        summary: dict[str, str] = {}
        value_index = 0
        for name in names:
            if value_index >= len(values):
                return {}
            value = values[value_index]
            if not re.fullmatch(r"(?:[0-9]+(?:\.[0-9]+)?|--)", value):
                return {}
            summary[name] = value
            value_index += 1
            if (
                value_index < len(values)
                and re.fullmatch(r"[0-9]+/[0-9]+", values[value_index])
            ):
                summary[f"{name}_ratio"] = values[value_index]
                value_index += 1
        if value_index != len(values):
            return {}
        return summary
    return {}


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
    summary = read_summary(text)
    if not summary:
        print(f"FAIL: coverage summary not found in {args.dashboard}")
        return 1
    raw = summary.get(args.metric, "--")
    if raw == "--":
        print(f"FAIL: {args.metric} coverage is unavailable")
        return 1
    value = float(raw)
    passed = value >= args.minimum
    ratio = summary.get(f"{args.metric}_ratio")
    ratio_text = f", {ratio}" if ratio else ""
    print(
        f"{'PASS' if passed else 'FAIL'}: {args.metric} coverage "
        f"{value:.2f}%{ratio_text} (minimum {args.minimum:.2f}%)"
    )
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
