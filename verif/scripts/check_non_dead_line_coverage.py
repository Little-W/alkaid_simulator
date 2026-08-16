#!/usr/bin/env python3
"""检查产品配置未命中源码行是否由补充用例全部执行。"""

from __future__ import annotations

import argparse
from collections import defaultdict
import json
from pathlib import Path
import re


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--baseline-report",
        type=Path,
        required=True,
        help="产品配置的URG modinfo.txt",
    )
    parser.add_argument(
        "--report",
        type=Path,
        action="append",
        required=True,
        help="补充用例的URG modinfo.txt，可重复指定",
    )
    parser.add_argument(
        "--union-report",
        type=Path,
        help="可选的合并结果URG modinfo.txt；指定后要求其中没有未命中项",
    )
    parser.add_argument(
        "--waive",
        action="append",
        default=[],
        metavar="MODULE:LINE",
        help="当前产品配置明确关闭的源码行",
    )
    parser.add_argument(
        "--allow-waive-not-in-baseline",
        action="store_true",
        help="允许补充用例专门覆盖当前基线未列出的配置分支",
    )
    parser.add_argument("--output", type=Path)
    return parser.parse_args()


def read_module_lines(path: Path) -> dict[str, dict[int, int]]:
    """读取模块定义的line计数，同名配置的多段记录取最大命中次数。"""

    if not path.is_file():
        raise FileNotFoundError(path)
    modules: dict[str, dict[int, int]] = {}
    current_module: str | None = None
    module_header = re.compile(r"^Line Coverage for Module : (.+?)\s*$")
    coverage_header = re.compile(r"^[A-Za-z]+ Coverage for ")
    line_record = re.compile(r"^\s*(\d+)\s+(\d+)/(\d+)(?:\s|$)")

    for text_line in path.read_text(errors="replace").splitlines():
        header_match = module_header.match(text_line)
        if header_match is not None:
            current_module = header_match.group(1).strip()
            modules.setdefault(current_module, {})
            continue
        if text_line.startswith("Line Coverage for Module self-instances"):
            continue
        if coverage_header.match(text_line):
            current_module = None
            continue
        if current_module is None:
            continue
        record_match = line_record.match(text_line)
        if record_match is None:
            continue
        source_line = int(record_match.group(1))
        covered = int(record_match.group(2))
        old_value = modules[current_module].get(source_line, 0)
        modules[current_module][source_line] = max(old_value, covered)
    return modules


def canonical_module(module_name: str) -> str:
    """去掉URG附加的参数展开说明，保留RTL模块名。"""

    name = module_name.split(" ( parameter", 1)[0]
    return re.sub(r"\s*\([^()]*\)$", "", name).strip()


def find_uncovered_lines(
    modules: dict[str, dict[int, int]]
) -> set[tuple[str, int]]:
    """返回模块定义报告中计数为零的源码行。"""

    return {
        (canonical_module(module_name), source_line)
        for module_name, line_counts in modules.items()
        for source_line, covered in line_counts.items()
        if covered == 0
    }


def target_is_covered(
    target: tuple[str, int],
    modules: dict[str, dict[int, int]],
) -> bool:
    """检查指定模块源码行是否在一个补充报告中命中。"""

    target_module, source_line = target
    return any(
        canonical_module(module_name) == target_module
        and line_counts.get(source_line, 0) > 0
        for module_name, line_counts in modules.items()
    )


def main() -> int:
    args = parse_args()
    baseline_path = args.baseline_report.resolve()
    union_path = (
        args.union_report.resolve()
        if args.union_report is not None
        else None
    )
    report_paths = [path.resolve() for path in args.report]
    baseline_modules = read_module_lines(baseline_path)
    union_modules = (
        read_module_lines(union_path)
        if union_path is not None
        else {}
    )
    report_data = {
        str(path): read_module_lines(path)
        for path in report_paths
    }

    targets = find_uncovered_lines(baseline_modules)
    waived_targets: set[tuple[str, int]] = set()
    for item in args.waive:
        try:
            module_name, line_text = item.split(":", 1)
            waived_targets.add((canonical_module(module_name), int(line_text)))
        except ValueError as error:
            raise ValueError(f"invalid --waive target: {item}") from error
    unknown_waivers = waived_targets - targets
    if unknown_waivers and not args.allow_waive_not_in_baseline:
        formatted = ", ".join(
            f"{module}:{line}" for module, line in sorted(unknown_waivers)
        )
        raise ValueError(
            f"waiver target is not an uncovered baseline line: {formatted}"
        )
    targets -= waived_targets
    missing_targets: list[tuple[str, int]] = []
    evidence: dict[str, list[str]] = {}
    module_totals: dict[str, int] = defaultdict(int)
    module_covered: dict[str, int] = defaultdict(int)
    for target in sorted(targets):
        module_name, source_line = target
        module_totals[module_name] += 1
        hit_reports = [
            report_name
            for report_name, modules in report_data.items()
            if target_is_covered(target, modules)
        ]
        if hit_reports:
            module_covered[module_name] += 1
            evidence[f"{module_name}:{source_line}"] = hit_reports
        else:
            missing_targets.append(target)

    # 单配置排除项仍须在另一个受支持配置中具有执行记录。结果清单保留这些记录，但补充用例数量不重复计算这些目标。
    waived_missing: list[tuple[str, int]] = []
    for target in sorted(waived_targets):
        module_name, source_line = target
        hit_reports = [
            report_name
            for report_name, modules in report_data.items()
            if target_is_covered(target, modules)
        ]
        if hit_reports:
            evidence[f"{module_name}:{source_line}"] = hit_reports
        else:
            waived_missing.append(target)

    union_missing = (
        find_uncovered_lines(union_modules)
        if union_path is not None
        else set()
    )
    covered_count = len(targets) - len(missing_targets)
    result = {
        "baseline_report": str(baseline_path),
        "reports": list(report_data),
        "union_report": str(union_path) if union_path is not None else None,
        "coverage_adjustments": "none",
        "target_count": len(targets),
        "covered_count": covered_count,
        "missing_count": len(missing_targets),
        "waived_missing_count": len(waived_missing),
        "waived_count": len(waived_targets),
        "waived": [
            {"module": module_name, "line": source_line}
            for module_name, source_line in sorted(waived_targets)
        ],
        "missing_targets": [
            {"module": module_name, "line": source_line}
            for module_name, source_line in missing_targets
        ],
        "waived_missing": [
            {"module": module_name, "line": source_line}
            for module_name, source_line in waived_missing
        ],
        "module_results": [
            {
                "module": module_name,
                "target_count": module_totals[module_name],
                "covered_count": module_covered[module_name],
            }
            for module_name in sorted(module_totals)
        ],
        "evidence": evidence,
        "union_uncovered_count": (
            len(union_missing) if union_path is not None else None
        ),
        "union_uncovered": [
            {"module": module_name, "line": source_line}
            for module_name, source_line in sorted(union_missing)
        ],
    }
    if args.output is not None:
        output = args.output.resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(
            json.dumps(result, indent=2, ensure_ascii=False) + "\n"
        )

    for module_name in sorted(module_totals):
        print(
            f"{module_name}: {module_covered[module_name]}/"
            f"{module_totals[module_name]}"
        )
    if missing_targets:
        print(f"FAIL: 补充用例仍有{len(missing_targets)}个目标未命中")
        for module_name, source_line in missing_targets:
            print(f"  {module_name}:{source_line}")
        return 1
    if waived_missing:
        print("FAIL: waiver目标缺少其他配置的执行记录")
        for module_name, source_line in waived_missing:
            print(f"  {module_name}:{source_line}")
        return 1
    if union_path is not None and union_missing:
        print(f"FAIL: 合并模块定义仍有{len(union_missing)}个未命中项")
        for module_name, source_line in sorted(union_missing):
            print(f"  {module_name}:{source_line}")
        return 1
    print(f"PASS: 产品配置未命中项{covered_count}/{len(targets)}全部命中")
    if union_path is not None:
        print("PASS: 合并模块定义未命中项为0")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (FileNotFoundError, OSError, ValueError) as error:
        print(f"FAIL: {error}")
        raise SystemExit(1)
