#!/usr/bin/env python3
"""Fail a regression when a UVM log is dirty or below its functional target."""

from __future__ import annotations

import argparse
from pathlib import Path
import re


COVERAGE_RE = re.compile(r"functional coverage\s*=\s*([0-9]+(?:\.[0-9]+)?)%")
ERROR_RE = re.compile(r"UVM_ERROR\s*:\s*(\d+)")
FATAL_RE = re.compile(r"UVM_FATAL\s*:\s*(\d+)")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--minimum", type=float, default=99.0)
    parser.add_argument("logs", type=Path, nargs="+")
    args = parser.parse_args()
    failed = False
    for path in args.logs:
        text = path.read_text(errors="replace")
        coverages = [float(value) for value in COVERAGE_RE.findall(text)]
        errors = [int(value) for value in ERROR_RE.findall(text)]
        fatals = [int(value) for value in FATAL_RE.findall(text)]
        coverage = coverages[-1] if coverages else -1.0
        clean = bool(errors and fatals and errors[-1] == 0 and fatals[-1] == 0)
        passed = clean and coverage >= args.minimum
        print(
            f"{'PASS' if passed else 'FAIL'} {path}: "
            f"functional={coverage:.2f}% UVM_ERROR="
            f"{errors[-1] if errors else 'missing'} UVM_FATAL="
            f"{fatals[-1] if fatals else 'missing'}"
        )
        failed |= not passed
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
