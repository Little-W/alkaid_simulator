#!/usr/bin/env python3
"""Check the self-checking EXU-level feature regression log."""

from __future__ import annotations

import argparse
from pathlib import Path
import re


PASS_RE = re.compile(r"EXU_FEATURE_TEST_PASS pass=(\d+) fail=0")
COVERAGE_RE = re.compile(r"EXU_FUNCTIONAL_COVERAGE\s+([0-9]+(?:\.[0-9]+)?)%")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("log", type=Path)
    parser.add_argument("--minimum", type=float, default=99.0)
    args = parser.parse_args()

    text = args.log.read_text(errors="replace")
    pass_match = PASS_RE.search(text)
    coverage_match = COVERAGE_RE.search(text)
    problems: list[str] = []
    if pass_match is None:
        problems.append("missing EXU_FEATURE_TEST_PASS")
    if "EXU_FEATURE_TEST_FAIL" in text:
        problems.append("EXU_FEATURE_TEST_FAIL is present")
    if coverage_match is None:
        problems.append("missing EXU_FUNCTIONAL_COVERAGE")
    elif float(coverage_match.group(1)) < args.minimum:
        problems.append(
            f"functional coverage {coverage_match.group(1)}% "
            f"is below {args.minimum:.2f}%"
        )

    if problems:
        raise SystemExit(f"FAIL {args.log}: " + "; ".join(problems))

    assert pass_match is not None
    assert coverage_match is not None
    print(
        f"PASS {args.log}: checks={pass_match.group(1)} "
        f"functional={coverage_match.group(1)}%"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
