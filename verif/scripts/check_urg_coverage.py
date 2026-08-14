#!/usr/bin/env python3
"""读取 URG 文本摘要，并检查指定范围的一项覆盖率。"""

from __future__ import annotations

import argparse
from pathlib import Path
import re


def read_summary(text: str, title: str) -> dict[str, str]:
    """读取指定摘要行，不假定可选覆盖率列一定存在。"""

    summary_match = re.search(
        rf"^{re.escape(title)}\s*$([\s\S]*?)(?:^-{{3,}}\s*$|\Z)",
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
        "--scope",
        choices=["total", "module-definition"],
        default="total",
    )
    parser.add_argument(
        "--metric",
        choices=["score", "line", "cond", "toggle", "fsm", "branch", "assert", "group"],
        required=True,
    )
    parser.add_argument("--minimum", type=float, default=99.0)
    parser.add_argument(
        "--exclude-group",
        action="append",
        default=[],
        help=(
            "when checking group coverage, exclude group names containing "
            "this string (repeatable; useful for profile-matrix bins)"
        ),
    )
    args = parser.parse_args()

    text = args.dashboard.read_text(errors="replace")
    if args.metric == "group" and args.exclude_group:
        groups_path = args.dashboard.parent / "groups.txt"
        if not groups_path.is_file():
            print(f"FAIL: group detail report not found: {groups_path}")
            return 1
        group_rows: list[tuple[float, str]] = []
        in_group_table = False
        for line in groups_path.read_text(errors="replace").splitlines():
            if "COMMENT NAME" in line:
                in_group_table = True
                continue
            if not in_group_table:
                continue
            fields = line.split()
            if len(fields) < 9:
                continue
            try:
                score = float(fields[0])
                instance_score = float(fields[1])
            except ValueError:
                continue
            # URG's group table ends with the covergroup name.  Keep the
            # instance score because it is the value used by the total group
            # summary when each group has the default weight of one.
            name = fields[-1]
            group_rows.append((instance_score, name))
        kept = [
            score
            for score, name in group_rows
            if not any(pattern in name for pattern in args.exclude_group)
        ]
        if not kept:
            print("FAIL: no groups remain after exclusions")
            return 1
        minimum = min(kept)
        passed = minimum >= args.minimum
        print(
            f"{'PASS' if passed else 'FAIL'}: group coverage excluding "
            f"{len(group_rows) - len(kept)} group(s), minimum observed "
            f"{minimum:.2f}% (minimum {args.minimum:.2f}%)"
        )
        return 0 if passed else 1

    title = (
        "Total Coverage Summary"
        if args.scope == "total"
        else "Total Module Definition Coverage Summary"
    )
    summary = read_summary(text, title)
    if not summary:
        print(
            f"FAIL: {args.scope} coverage summary not found in "
            f"{args.dashboard}"
        )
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
        f"{'PASS' if passed else 'FAIL'}: {args.scope} "
        f"{args.metric} coverage "
        f"{value:.2f}%{ratio_text} (minimum {args.minimum:.2f}%)"
    )
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
