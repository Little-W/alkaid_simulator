#!/usr/bin/env python3
"""逐项检查已审核的可执行源码行是否至少被一个正式用例命中。"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
from pathlib import Path
import re


@dataclass(frozen=True)
class TargetGroup:
    """描述同一模块配置下需要执行的源码行。"""

    name: str
    module_pattern: re.Pattern[str]
    lines: tuple[int, ...]


def line_range(first: int, last: int) -> tuple[int, ...]:
    return tuple(range(first, last + 1))


TARGET_GROUPS = (
    TargetGroup(
        "exu_alu_full_feature",
        re.compile(r"^exu_alu$"),
        line_range(650, 654)
        + line_range(736, 737)
        + line_range(748, 761)
        + (798,),
    ),
    TargetGroup(
        "exu_lsu_full_feature_and_queue",
        re.compile(r"^exu_lsu$"),
        line_range(797, 802)
        + (1350, 1352, 1423)
        + line_range(1425, 1428)
        + line_range(1433, 1436)
        + (1438,)
        + line_range(1541, 1542)
        + line_range(1559, 1561)
        + line_range(1565, 1567)
        + line_range(1571, 1572)
        + line_range(1588, 1589)
        + line_range(1593, 1594),
    ),
    TargetGroup(
        "exu_lsu_power_on_state_recovery",
        re.compile(r"^exu_lsu$"),
        (1829,),
    ),
    TargetGroup(
        "dispatch_pipe_hot_cache_stale",
        re.compile(r"^dispatch_pipe$"),
        (522,),
    ),
    TargetGroup(
        "ifu_fast_redirect_and_error",
        re.compile(r"^ifu_axi_master$"),
        line_range(266, 272) + (282,),
    ),
    TargetGroup(
        "reg_wb_fifo_depth1",
        re.compile(
            r"^reg_wb_fifo \( parameter "
            r"FIFO_DEPTH=1,FIFO_PTR_WIDTH=0 \)$"
        ),
        line_range(72, 75) + line_range(99, 100),
    ),
    TargetGroup(
        "reg_wb_fifo_depth2",
        re.compile(
            r"^reg_wb_fifo \( parameter "
            r"FIFO_DEPTH=2,FIFO_PTR_WIDTH=1 \)$"
        ),
        line_range(133, 135)
        + line_range(145, 147)
        + line_range(153, 158)
        + (180, 189),
    ),
    TargetGroup(
        "dispatch_delayed_lsu_payload",
        re.compile(r"^dispatch$"),
        (425, 426),
    ),
    TargetGroup(
        "exu_mul_request_buffer",
        re.compile(r"^exu_mul$"),
        line_range(194, 197)
        + line_range(199, 202)
        + line_range(208, 213),
    ),
    TargetGroup(
        "mul_segmented_low_result_selects_and_invalid_op",
        re.compile(r"^mul$"),
        (454, 504, 505, 507),
    ),
    TargetGroup(
        "hdu_owner_recovery",
        re.compile(r"^hdu$"),
        (400, 404, 435),
    ),
)

REVIEWED_UNREACHABLE_LINES = {
    ("mul", 398),
    ("mul", 399),
    ("mul", 585),
    ("mul", 656),
    ("mul", 659),
    ("mul", 660),
    ("mul", 661),
    ("mul", 664),
    ("mul", 673),
    ("mul", 674),
}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--report",
        type=Path,
        action="append",
        required=True,
        help="URG modinfo.txt，可重复指定",
    )
    parser.add_argument(
        "--union-report",
        type=Path,
        help="合并VDB的modinfo.txt，用于检查是否仍有未审核项",
    )
    parser.add_argument("--output", type=Path)
    return parser.parse_args()


def read_module_lines(path: Path) -> dict[str, dict[int, int]]:
    """读取模块定义的 line 计数，同名配置的多段记录取最大命中次数。"""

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


def find_uncovered_lines(
    modules: dict[str, dict[int, int]]
) -> set[tuple[str, int]]:
    """返回模块定义报告中计数为零的源码行。"""

    return {
        (module_name.split(" ( parameter", 1)[0], source_line)
        for module_name, line_counts in modules.items()
        for source_line, covered in line_counts.items()
        if covered == 0
    }


def main() -> int:
    args = parse_args()
    report_data = {
        str(path.resolve()): read_module_lines(path.resolve())
        for path in args.report
    }
    group_results: list[dict[str, object]] = []
    total = 0
    covered_total = 0

    for group in TARGET_GROUPS:
        missing: list[int] = []
        evidence: dict[str, list[int]] = {}
        for source_line in group.lines:
            total += 1
            line_reports: list[str] = []
            for report_name, modules in report_data.items():
                hit = any(
                    group.module_pattern.fullmatch(module_name)
                    and line_counts.get(source_line, 0) > 0
                    for module_name, line_counts in modules.items()
                )
                if hit:
                    line_reports.append(report_name)
            if line_reports:
                covered_total += 1
                evidence[str(source_line)] = line_reports
            else:
                missing.append(source_line)
        group_results.append(
            {
                "name": group.name,
                "target_count": len(group.lines),
                "covered_count": len(group.lines) - len(missing),
                "missing_lines": missing,
                "evidence": evidence,
            }
        )

    result = {
        "reports": list(report_data),
        "coverage_adjustments": "none",
        "target_count": total,
        "covered_count": covered_total,
        "missing_count": total - covered_total,
        "groups": group_results,
    }
    unexpected_union_missing: set[tuple[str, int]] = set()
    reviewed_union_missing: set[tuple[str, int]] = set()
    if args.union_report is not None:
        union_modules = read_module_lines(args.union_report.resolve())
        union_missing = find_uncovered_lines(union_modules)
        reviewed_union_missing = (
            union_missing & REVIEWED_UNREACHABLE_LINES
        )
        unexpected_union_missing = (
            union_missing - REVIEWED_UNREACHABLE_LINES
        )
        result["union_report"] = str(args.union_report.resolve())
        result["union_uncovered_count"] = len(union_missing)
        result["reviewed_unreachable_count"] = len(
            reviewed_union_missing
        )
        result["unexpected_union_missing"] = [
            {"module": module, "line": source_line}
            for module, source_line in sorted(unexpected_union_missing)
        ]
    if args.output is not None:
        output = args.output.resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(
            json.dumps(result, indent=2, ensure_ascii=False) + "\n"
        )

    for group_result in group_results:
        print(
            f"{group_result['name']}: "
            f"{group_result['covered_count']}/"
            f"{group_result['target_count']}"
        )
        if group_result["missing_lines"]:
            print(f"  未命中: {group_result['missing_lines']}")
    if covered_total != total:
        print(
            f"FAIL: 可执行审核项 {covered_total}/{total}，"
            f"仍有 {total - covered_total} 项未命中"
        )
        return 1
    if unexpected_union_missing:
        print(
            "FAIL: 合并模块定义仍有未审核的未命中项 "
            f"{sorted(unexpected_union_missing)}"
        )
        return 1
    print(f"PASS: 可执行审核项 {covered_total}/{total} 全部命中")
    if args.union_report is not None:
        print(
            "PASS: 合并模块定义的剩余未命中项均属于"
            f"{len(reviewed_union_missing)}个已审核不可达项"
        )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (FileNotFoundError, OSError, ValueError) as error:
        print(f"FAIL: {error}")
        raise SystemExit(1)
