#!/usr/bin/env python3
"""对比两份 CPU debug 日志并定位首次行为差异。

脚本会识别以 `Cycle:` 开头的日志行并提取结构化字段。它会先按完全
相同的记录做对齐，然后在前方搜索高置信度的重同步锚点，避免因为
插入或缺失记录而产生误导性的逐行差异。
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import List, Optional, Sequence, Tuple


CYCLE_RE = re.compile(
    r"^Cycle:\s*(?P<cycle>\d+),\s*PC:\s*(?P<pc>0x[0-9a-fA-F]+),\s*"
    r"Inst:\s*(?P<inst>0x[0-9a-fA-F]+),\s*Reg:\s*(?P<reg>x\d+),\s*"
    r"Data:\s*(?P<data>0x[0-9a-fA-F]+)\s*$"
)


@dataclass(frozen=True)
class DebugRecord:
    line_no: int
    cycle: int
    pc: str
    inst: str
    reg: str
    data: str
    raw: str

    @property
    def strong_key(self) -> Tuple[str, str, str, str]:
        return (self.pc.lower(), self.inst.lower(), self.reg.lower(), self.data.lower())

    @property
    def medium_key(self) -> Tuple[str, str]:
        return (self.pc.lower(), self.inst.lower())

    @property
    def weak_key(self) -> Tuple[str]:
        return (self.pc.lower(),)


@dataclass
class ParsedLog:
    path: Path
    header_lines: List[Tuple[int, str]]
    records: List[DebugRecord]
    trailing_lines: List[Tuple[int, str]]


def parse_log(path: Path) -> ParsedLog:
    header_lines: List[Tuple[int, str]] = []
    trailing_lines: List[Tuple[int, str]] = []
    records: List[DebugRecord] = []

    saw_cycle = False
    lines = path.read_text(errors="replace").splitlines()
    for line_no, line in enumerate(lines, 1):
        match = CYCLE_RE.match(line)
        if match:
            saw_cycle = True
            records.append(
                DebugRecord(
                    line_no=line_no,
                    cycle=int(match.group("cycle")),
                    pc=match.group("pc"),
                    inst=match.group("inst"),
                    reg=match.group("reg"),
                    data=match.group("data"),
                    raw=line,
                )
            )
        elif not saw_cycle:
            header_lines.append((line_no, line))
        else:
            trailing_lines.append((line_no, line))

    return ParsedLog(path=path, header_lines=header_lines, records=records, trailing_lines=trailing_lines)


def first_line_diff(
    left: Sequence[Tuple[int, str]], right: Sequence[Tuple[int, str]]
) -> Optional[Tuple[Tuple[int, str], Tuple[int, str]]]:
    limit = min(len(left), len(right))
    for index in range(limit):
        if left[index][1] != right[index][1]:
            return left[index], right[index]
    if len(left) != len(right):
        if len(left) > len(right):
            return left[limit], (-1, "<EOF>")
        return (-1, "<EOF>"), right[limit]
    return None


def record_matches(left: DebugRecord, right: DebugRecord) -> bool:
    return left.strong_key == right.strong_key


def format_record(record: DebugRecord) -> str:
    return f"行 {record.line_no:>6}，周期 {record.cycle:>8}：{record.raw}"


def format_context(records: Sequence[DebugRecord], index: int, radius: int) -> List[str]:
    start = max(0, index - radius)
    end = min(len(records), index + radius + 1)
    lines: List[str] = []
    for offset in range(start, end):
        prefix = "=>" if offset == index else "  "
        lines.append(f"{prefix} {format_record(records[offset])}")
    return lines


def build_index(records: Sequence[DebugRecord], start: int, end: int, key_name: str) -> dict:
    index = {}
    for position in range(start, end):
        record = records[position]
        if key_name == "strong":
            key = record.strong_key
        elif key_name == "medium":
            key = record.medium_key
        else:
            key = record.weak_key
        index.setdefault(key, []).append(position)
    return index


def find_anchor(
    left: Sequence[DebugRecord],
    right: Sequence[DebugRecord],
    left_start: int,
    right_start: int,
    lookahead: int,
    context: int,
) -> Optional[Tuple[int, int, str, int]]:
    search_left_end = min(len(left), left_start + lookahead)
    search_right_end = min(len(right), right_start + lookahead)

    for key_name in ("strong", "medium", "weak"):
        right_index = build_index(right, right_start, search_right_end, key_name)
        best: Optional[Tuple[int, int, str, int]] = None

        for left_pos in range(left_start, search_left_end):
            left_record = left[left_pos]
            if key_name == "strong":
                key = left_record.strong_key
            elif key_name == "medium":
                key = left_record.medium_key
            else:
                key = left_record.weak_key

            candidate_positions = right_index.get(key, [])
            for right_pos in candidate_positions:
                neighborhood = 0
                for delta in range(-context, context + 1):
                    left_i = left_pos + delta
                    right_i = right_pos + delta
                    if left_i < 0 or right_i < 0:
                        continue
                    if left_i >= len(left) or right_i >= len(right):
                        continue
                    if record_matches(left[left_i], right[right_i]):
                        neighborhood += 1

                gap = (left_pos - left_start) + (right_pos - right_start)
                candidate = (left_pos, right_pos, key_name, neighborhood)

                if best is None:
                    best = candidate
                    continue

                best_gap = (best[0] - left_start) + (best[1] - right_start)
                if neighborhood > best[3] or (neighborhood == best[3] and gap < best_gap):
                    best = candidate

        if best is not None and best[3] > 0:
            return best

    return None


def compare_logs(ref: ParsedLog, test: ParsedLog, lookahead: int, context: int) -> int:
    print(f"参考日志：{ref.path}")
    print(f"测试日志：{test.path}")

    if ref.header_lines or test.header_lines:
        header_diff = first_line_diff(ref.header_lines, test.header_lines)
        if header_diff is not None:
            (ref_line, ref_text), (test_line, test_text) = header_diff
            print()
            print("在第一条 Cycle 记录之前发现头部差异：")
            print(f"  参考 行 {ref_line}：{ref_text}")
            print(f"  测试 行 {test_line}：{test_text}")

    if not ref.records or not test.records:
        print()
        print("有一份日志未找到 Cycle 记录，改为原始文本对比。")
        raw_ref = list(enumerate(ref.path.read_text(errors="replace").splitlines(), 1))
        raw_test = list(enumerate(test.path.read_text(errors="replace").splitlines(), 1))
        raw_diff = first_line_diff(raw_ref, raw_test)
        if raw_diff is None:
            print("两份日志完全一致。")
            return 0
        (ref_line, ref_text), (test_line, test_text) = raw_diff
        print(f"原始文本首次差异出现在参考行 {ref_line} / 测试行 {test_line}：")
        print(f"  参考：{ref_text}")
        print(f"  测试：{test_text}")
        return 1

    prefix = 0
    while prefix < len(ref.records) and prefix < len(test.records):
        if not record_matches(ref.records[prefix], test.records[prefix]):
            break
        prefix += 1

    if prefix == len(ref.records) and prefix == len(test.records):
        print()
        print("Cycle 记录完全一致。")
        return 0

    print()
    print(f"完全匹配前缀长度：{prefix} 条记录")
    if prefix > 0:
        print("最后一条匹配记录：")
        print(f"  参考：{format_record(ref.records[prefix - 1])}")
        print(f"  测试：{format_record(test.records[prefix - 1])}")

    if prefix < len(ref.records) and prefix < len(test.records):
        print()
        print("首次完全不一致：")
        print(f"  参考：{format_record(ref.records[prefix])}")
        print(f"  测试：{format_record(test.records[prefix])}")

        anchor = find_anchor(ref.records, test.records, prefix, prefix, lookahead, context)
        if anchor is not None:
            left_pos, right_pos, key_name, neighborhood = anchor
            print()
            print("找到重同步锚点：")
            print(f"  键值：{key_name}")
            print(f"  参考：{format_record(ref.records[left_pos])}")
            print(f"  测试：{format_record(test.records[right_pos])}")
            print(f"  评分：局部窗口内有 {neighborhood} 条记录匹配")
            print(f"  偏移：参考前进 {left_pos - prefix} 条记录，测试前进 {right_pos - prefix} 条记录")

            print()
            print(f"参考记录 #{left_pos} 附近的局部上下文：")
            for line in format_context(ref.records, left_pos, context):
                print(f"  {line}")

            print()
            print(f"测试记录 #{right_pos} 附近的局部上下文：")
            for line in format_context(test.records, right_pos, context):
                print(f"  {line}")
        else:
            print()
            print(f"在接下来的 {lookahead} 条记录中未找到可用的重同步锚点。")
            print("这两份日志很可能从这里开始永久分叉。")

    elif prefix < len(ref.records):
        print()
        print("测试日志比参考日志先结束。")
        print(f"参考的下一条记录：{format_record(ref.records[prefix])}")
    else:
        print()
        print("参考日志比测试日志先结束。")
        print(f"测试的下一条记录：{format_record(test.records[prefix])}")

    return 1


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="对比两份 CPU debug 日志并定位首次差异。",
    )
    parser.add_argument("reference", type=Path, help="参考模型 debug 日志")
    parser.add_argument("test", type=Path, help="测试版本 debug 日志")
    parser.add_argument(
        "--lookahead",
        type=int,
        default=200,
        help="向前搜索多少条 Cycle 记录来寻找重同步锚点。",
    )
    parser.add_argument(
        "--context",
        type=int,
        default=3,
        help="在差异点附近显示多少条局部上下文记录。",
    )
    return parser.parse_args(argv)


def main(argv: Sequence[str]) -> int:
    args = parse_args(argv)
    reference = parse_log(args.reference)
    test = parse_log(args.test)
    return compare_logs(reference, test, lookahead=args.lookahead, context=args.context)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
