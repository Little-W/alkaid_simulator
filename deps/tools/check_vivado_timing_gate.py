#!/usr/bin/env python3
"""Fail a pre-implementation build when its constrained synth WNS is too low."""

from __future__ import annotations

import argparse
import re
from pathlib import Path


def read_wns(report: Path) -> float:
    text = report.read_text(encoding="utf-8", errors="replace")
    summary = re.search(
        r"\| Design Timing Summary.*?^\s*([-+]?\d+(?:\.\d+)?)\s+"
        r"[-+]?\d+(?:\.\d+)?\s+\d+\s+\d+",
        text,
        flags=re.MULTILINE | re.DOTALL,
    )
    if summary is None:
        raise ValueError("could not locate the Design Timing Summary WNS")
    return float(summary.group(1))


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("report", type=Path)
    parser.add_argument("--minimum-wns", type=float, default=-1.0)
    parser.add_argument("--label", default="Timing gate")
    args = parser.parse_args()

    wns = read_wns(args.report)
    print(
        f"{args.label}: WNS={wns:+.3f} ns, "
        f"required >= {args.minimum_wns:+.3f} ns"
    )
    if wns < args.minimum_wns:
        print(f"{args.label} failed.")
        return 1
    print(f"{args.label} passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
