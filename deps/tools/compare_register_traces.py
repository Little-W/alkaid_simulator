#!/usr/bin/env python3
"""对比两份寄存器写回跟踪日志，定位数值偏移的起点。

脚本只分析 `Cycle:` 开头的写回记录，并按寄存器拆分成独立序列。
对每个寄存器，先寻找完全匹配前缀，再在前方窗口中寻找重同步点，
从而给出“哪一个寄存器、从第几次写回、哪条记录开始出现偏移”。
"""

from __future__ import annotations

import argparse
import re
import sys
from contextlib import redirect_stdout
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Tuple


CYCLE_RE = re.compile(
    r"^Cycle:\s*(?P<cycle>\d+),\s*PC:\s*(?P<pc>0x[0-9a-fA-F]+),\s*"
    r"Inst:\s*(?P<inst>0x[0-9a-fA-F]+),\s*Reg:\s*(?P<reg>x\d+),\s*"
    r"Data:\s*(?P<data>0x[0-9a-fA-F]+)\s*$"
)


@dataclass(frozen=True)
class WriteRecord:
    line_no: int
    cycle: int
    pc: str
    inst: str
    reg: str
    data: str
    raw: str

    @property
    def reg_index(self) -> int:
        return int(self.reg[1:])

    @property
    def value_int(self) -> int:
        return int(self.data, 16)

    @property
    def signature(self) -> Tuple[str, str, str]:
        return (self.pc.lower(), self.inst.lower(), self.data.lower())


@dataclass
class ParsedTrace:
    path: Path
    records: List[WriteRecord]
    prefix_lines: List[Tuple[int, str]]


@dataclass(frozen=True)
class TraceMismatch:
    reg: str
    ref_pos: int
    test_pos: int
    ref_record: Optional[WriteRecord]
    test_record: Optional[WriteRecord]
    matched_prefix: int
    resync_ref_pos: Optional[int] = None
    resync_test_pos: Optional[int] = None
    resync_score: int = 0
    missing_side: str = ""


def parse_trace(path: Path) -> ParsedTrace:
    records: List[WriteRecord] = []
    prefix_lines: List[Tuple[int, str]] = []
    saw_cycle = False

    for line_no, line in enumerate(path.read_text(errors="replace").splitlines(), 1):
        match = CYCLE_RE.match(line)
        if match:
            saw_cycle = True
            reg = match.group("reg")
            if reg != "x0":
                records.append(
                    WriteRecord(
                        line_no=line_no,
                        cycle=int(match.group("cycle")),
                        pc=match.group("pc"),
                        inst=match.group("inst"),
                        reg=reg,
                        data=match.group("data"),
                        raw=line,
                    )
                )
        elif not saw_cycle:
            prefix_lines.append((line_no, line))

    return ParsedTrace(path=path, records=records, prefix_lines=prefix_lines)


def reg_name(index: int) -> str:
    return f"x{index}"


def format_record(record: WriteRecord) -> str:
    return f"行 {record.line_no:>6}，周期 {record.cycle:>8}：{record.raw}"


def format_context(records: Sequence[WriteRecord], index: int, radius: int) -> List[str]:
    start = max(0, index - radius)
    end = min(len(records), index + radius + 1)
    lines: List[str] = []
    for pos in range(start, end):
        prefix = "=>" if pos == index else "  "
        lines.append(f"{prefix} {format_record(records[pos])}")
    return lines


def build_reg_map(records: Sequence[WriteRecord]) -> Dict[str, List[WriteRecord]]:
    reg_map: Dict[str, List[WriteRecord]] = {}
    for record in records:
        reg_map.setdefault(record.reg, []).append(record)
    return reg_map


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


def find_anchor(
    ref: Sequence[WriteRecord],
    test: Sequence[WriteRecord],
    ref_start: int,
    test_start: int,
    lookahead: int,
    context: int,
) -> Optional[Tuple[int, int, int]]:
    ref_end = min(len(ref), ref_start + lookahead)
    test_end = min(len(test), test_start + lookahead)

    best: Optional[Tuple[int, int, int]] = None
    for ref_pos in range(ref_start, ref_end):
        ref_sig = ref[ref_pos].signature
        for test_pos in range(test_start, test_end):
            if test[test_pos].signature != ref_sig:
                continue

            score = 0
            for delta in range(-context, context + 1):
                ref_i = ref_pos + delta
                test_i = test_pos + delta
                if ref_i < 0 or test_i < 0:
                    continue
                if ref_i >= len(ref) or test_i >= len(test):
                    continue
                if ref[ref_i].signature == test[test_i].signature:
                    score += 1

            candidate = (ref_pos, test_pos, score)
            if best is None or score > best[2] or (score == best[2] and (ref_pos + test_pos) < (best[0] + best[1])):
                best = candidate

    if best is not None and best[2] > 0:
        return best
    return None


def compare_reg_streams(
    reg: str,
    ref_stream: Sequence[WriteRecord],
    test_stream: Sequence[WriteRecord],
    lookahead: int,
    context: int,
) -> Optional[TraceMismatch]:
    if not ref_stream and not test_stream:
        return None

    if not ref_stream:
        return TraceMismatch(
            reg=reg,
            ref_pos=0,
            test_pos=0,
            ref_record=None,
            test_record=test_stream[0],
            matched_prefix=0,
            missing_side="参考",
        )

    if not test_stream:
        return TraceMismatch(
            reg=reg,
            ref_pos=0,
            test_pos=0,
            ref_record=ref_stream[0],
            test_record=None,
            matched_prefix=0,
            missing_side="测试",
        )

    ref_pos = 0
    test_pos = 0
    prefix = 0

    while ref_pos < len(ref_stream) and test_pos < len(test_stream):
        if ref_stream[ref_pos].signature != test_stream[test_pos].signature:
            break
        ref_pos += 1
        test_pos += 1
        prefix += 1

    if ref_pos == len(ref_stream) and test_pos == len(test_stream):
        return None

    if ref_pos == len(ref_stream):
        return TraceMismatch(
            reg=reg,
            ref_pos=max(0, ref_pos - 1),
            test_pos=test_pos,
            ref_record=ref_stream[-1] if ref_stream else None,
            test_record=test_stream[test_pos] if test_pos < len(test_stream) else test_stream[-1],
            matched_prefix=prefix,
            missing_side="参考",
        )

    if test_pos == len(test_stream):
        return TraceMismatch(
            reg=reg,
            ref_pos=ref_pos,
            test_pos=max(0, test_pos - 1),
            ref_record=ref_stream[ref_pos] if ref_pos < len(ref_stream) else ref_stream[-1],
            test_record=test_stream[-1] if test_stream else None,
            matched_prefix=prefix,
            missing_side="测试",
        )

    anchor = find_anchor(ref_stream, test_stream, ref_pos, test_pos, lookahead, context)
    if anchor is not None:
        ref_anchor, test_anchor, score = anchor
        return TraceMismatch(
            reg=reg,
            ref_pos=ref_pos,
            test_pos=test_pos,
            ref_record=ref_stream[ref_pos],
            test_record=test_stream[test_pos],
            matched_prefix=prefix,
            resync_ref_pos=ref_anchor,
            resync_test_pos=test_anchor,
            resync_score=score,
        )

    return TraceMismatch(
        reg=reg,
        ref_pos=ref_pos,
        test_pos=test_pos,
        ref_record=ref_stream[ref_pos],
        test_record=test_stream[test_pos],
        matched_prefix=prefix,
    )


def summarize_mismatch(trace_ref: ParsedTrace, trace_test: ParsedTrace, mismatch: TraceMismatch, context: int) -> None:
    reg = mismatch.reg
    ref_stream = [record for record in trace_ref.records if record.reg == reg]
    test_stream = [record for record in trace_test.records if record.reg == reg]

    print()
    print(f"寄存器 {reg} 出现数值偏移")
    print(f"  参考写回次数：{len(ref_stream)}，测试写回次数：{len(test_stream)}")

    if mismatch.missing_side:
        print(f"  该寄存器仅出现在{mismatch.missing_side}侧。")
        if mismatch.missing_side == "参考" and mismatch.test_record is not None:
            print(f"  测试首条记录：{format_record(mismatch.test_record)}")
        if mismatch.missing_side == "测试" and mismatch.ref_record is not None:
            print(f"  参考首条记录：{format_record(mismatch.ref_record)}")
        return

    print(f"  首次偏移位置：参考第 {mismatch.ref_pos + 1} 次写回 / 测试第 {mismatch.test_pos + 1} 次写回")
    if mismatch.ref_record is not None:
        print(f"  参考记录：{format_record(mismatch.ref_record)}")
        print(f"  参考值：{mismatch.ref_record.data}")
    if mismatch.test_record is not None:
        print(f"  测试记录：{format_record(mismatch.test_record)}")
        print(f"  测试值：{mismatch.test_record.data}")

    if mismatch.resync_ref_pos is not None and mismatch.resync_test_pos is not None:
        print(f"  重同步锚点：参考第 {mismatch.resync_ref_pos + 1} 次写回 / 测试第 {mismatch.resync_test_pos + 1} 次写回，评分 {mismatch.resync_score}")

    print()
    print("  参考侧局部上下文：")
    for line in format_context(ref_stream, mismatch.ref_pos, context):
        print(f"    {line}")

    print()
    print("  测试侧局部上下文：")
    for line in format_context(test_stream, mismatch.test_pos, context):
        print(f"    {line}")


def compare_traces(
    trace_ref: ParsedTrace,
    trace_test: ParsedTrace,
    lookahead: int,
    context: int,
    top: int,
    register_filter: Optional[Sequence[str]] = None,
) -> int:
    print(f"参考日志：{trace_ref.path}")
    print(f"测试日志：{trace_test.path}")

    if trace_ref.prefix_lines or trace_test.prefix_lines:
        header_diff = first_line_diff(trace_ref.prefix_lines, trace_test.prefix_lines)
        if header_diff is not None:
            (ref_line, ref_text), (test_line, test_text) = header_diff
            print()
            print("在第一条 Cycle 记录之前发现非寄存器写回杂讯差异，但它不会参与寄存器偏移分析：")
            print(f"  参考 行 {ref_line}：{ref_text}")
            print(f"  测试 行 {test_line}：{test_text}")

    ref_map = build_reg_map(trace_ref.records)
    test_map = build_reg_map(trace_test.records)
    ref_counts = {reg: len(stream) for reg, stream in ref_map.items()}
    test_counts = {reg: len(stream) for reg, stream in test_map.items()}

    regs = sorted(set(ref_map.keys()) | set(test_map.keys()), key=lambda name: int(name[1:]))
    if register_filter:
        filter_set = {reg.lower() for reg in register_filter}
        regs = [reg for reg in regs if reg.lower() in filter_set]

    mismatches: List[TraceMismatch] = []
    for reg in regs:
        ref_stream = ref_map.get(reg, [])
        test_stream = test_map.get(reg, [])
        mismatch = compare_reg_streams(reg, ref_stream, test_stream, lookahead, context)
        if mismatch is not None:
            mismatches.append(mismatch)

    if not mismatches:
        print()
        print("所有寄存器写回序列完全一致。")
        return 0

    mismatches.sort(key=lambda item: (item.ref_pos, item.test_pos, int(item.reg[1:])))
    print()
    print(f"共有 {len(mismatches)} 个寄存器出现偏移。")

    biggest = max(
        mismatches,
        key=lambda item: (
            abs(item.ref_pos - item.test_pos),
            abs(ref_counts.get(item.reg, 0) - test_counts.get(item.reg, 0)),
            -int(item.reg[1:]),
        ),
    )
    print(
        f"最先需要关注的寄存器是 {biggest.reg}，"
        f"偏移起点在参考第 {biggest.ref_pos + 1} 次写回、测试第 {biggest.test_pos + 1} 次写回。"
    )

    show_count = min(top, len(mismatches))
    for mismatch in mismatches[:show_count]:
        summarize_mismatch(trace_ref, trace_test, mismatch, context)

    if len(mismatches) > show_count:
        print()
        print(f"其余 {len(mismatches) - show_count} 个寄存器的详细上下文已省略。")

    return 1


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="对比两份寄存器写回跟踪日志，定位数值偏移起点。")
    parser.add_argument("reference", type=Path, help="参考模型寄存器跟踪日志")
    parser.add_argument("test", type=Path, help="测试版本寄存器跟踪日志")
    parser.add_argument(
        "--register",
        dest="registers",
        action="append",
        help="只分析指定寄存器，可以重复使用，例如 --register x10 --register x11",
    )
    parser.add_argument("--lookahead", type=int, default=256, help="向前搜索多少次写回来寻找重同步锚点。")
    parser.add_argument("--context", type=int, default=4, help="在偏移点附近显示多少次写回的上下文。")
    parser.add_argument("--top", type=int, default=8, help="最多展示多少个发生偏移的寄存器。")
    parser.add_argument("--report-file", type=Path, default=None, help="将完整输出保存到指定文件。")
    parser.add_argument("--append-report", action="store_true", help="与 --report-file 一起使用时追加写入。")
    return parser.parse_args(argv)


class TeeStream:
    def __init__(self, *streams):
        self._streams = streams

    def write(self, text: str) -> int:
        for stream in self._streams:
            stream.write(text)
        return len(text)

    def flush(self) -> None:
        for stream in self._streams:
            stream.flush()


def main(argv: Sequence[str]) -> int:
    args = parse_args(argv)
    trace_ref = parse_trace(args.reference)
    trace_test = parse_trace(args.test)

    if args.report_file is not None:
        args.report_file.parent.mkdir(parents=True, exist_ok=True)
        mode = "a" if args.append_report else "w"
        with args.report_file.open(mode, encoding="utf-8") as report_stream:
            with redirect_stdout(TeeStream(sys.stdout, report_stream)):
                return compare_traces(
                    trace_ref,
                    trace_test,
                    lookahead=args.lookahead,
                    context=args.context,
                    top=args.top,
                    register_filter=args.registers,
                )

    return compare_traces(
        trace_ref,
        trace_test,
        lookahead=args.lookahead,
        context=args.context,
        top=args.top,
        register_filter=args.registers,
    )


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))