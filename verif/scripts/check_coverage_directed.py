#!/usr/bin/env python3
"""检查定向覆盖率用例日志。"""

from __future__ import annotations

import argparse
from pathlib import Path
import re


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--module", required=True)
    parser.add_argument("--minimum", type=int, required=True)
    parser.add_argument("log", type=Path)
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    text = args.log.read_text(errors="replace")
    match = re.search(
        rf"COV_CASE_PASS module={re.escape(args.module)} "
        r"pass=(\d+) fail=(\d+)",
        text,
    )
    if match is None:
        print(f"FAIL: {args.log} 缺少通过标记")
        return 1
    passed = int(match.group(1))
    failed = int(match.group(2))
    if passed < args.minimum or failed != 0:
        print(
            f"FAIL: {args.log} checks={passed} failed={failed}"
        )
        return 1
    if "$fatal" in text or "COV_FAIL" in text:
        print(f"FAIL: {args.log} 含失败记录")
        return 1
    print(f"PASS: {args.log} checks={passed} failed={failed}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
