#!/usr/bin/env python3
"""Compare a riscv-dv architectural signature produced by Spike and RTL.

This checker is simulator-independent and is shared by the top-level
Verilator regression and the UVM/VCS regression.
"""

from __future__ import annotations

import argparse
from collections import Counter
from pathlib import Path
import re
import sys


SPIKE_MEM_RE = re.compile(
    r"\bmem\s+0x(?P<addr>[0-9a-fA-F]+)\s+0x(?P<data>[0-9a-fA-F]+)"
)
RTL_MEM_RE = re.compile(
    r"MEM_WRITE_DBG\s+addr=0x(?P<addr>[0-9a-fA-F]+)\s+"
    r"data=0x(?P<data>[0-9a-fA-F]+)\s+strb=0x(?P<strb>[0-9a-fA-F]+)"
)
SPIKE_GPR_RE = re.compile(
    r"core\s+\d+:\s+\d+\s+0x(?P<pc>[0-9a-fA-F]+)\s+"
    r"\(0x(?P<inst>[0-9a-fA-F]+)\)\s+x(?P<rd>\d+)\s+"
    r"0x(?P<data>[0-9a-fA-F]+)"
)
RTL_COMMIT_RE = re.compile(
    r"COMMIT_DBG\s+.*?pc=0x(?P<pc>[0-9a-fA-F]+)\s+"
    r"inst=0x(?P<inst>[0-9a-fA-F]+)\s+we=(?P<we>[01])\s+"
    r"rd=x(?P<rd>\d+)\s+data=0x(?P<data>[0-9a-fA-F]+)"
)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--spike-log", type=Path, required=True)
    parser.add_argument("--rtl-log", type=Path, required=True)
    parser.add_argument("--signature-base", type=lambda x: int(x, 0),
                        default=0x8000_0000)
    parser.add_argument("--signature-words", type=int, default=32)
    parser.add_argument("--report", type=Path)
    return parser.parse_args()


def signature_from_spike(text: str, base: int, words: int) -> dict[int, int]:
    result: dict[int, int] = {}
    end = base + words * 4
    for match in SPIKE_MEM_RE.finditer(text):
        addr = int(match["addr"], 16)
        if base <= addr < end and (addr - base) % 4 == 0:
            result[addr] = int(match["data"], 16) & 0xFFFF_FFFF
    return result


def signature_from_rtl(text: str, base: int, words: int) -> dict[int, int]:
    result: dict[int, int] = {}
    end = base + words * 4
    for match in RTL_MEM_RE.finditer(text):
        addr = int(match["addr"], 16)
        strb = int(match["strb"], 16)
        if base <= addr < end and (addr - base) % 4 == 0 and strb == 0xF:
            result[addr] = int(match["data"], 16) & 0xFFFF_FFFF
    return result


def event_overlap(spike_text: str, rtl_text: str) -> tuple[int, int, int]:
    """Return exact GPR-result overlap as diagnostic evidence.

    Completion is intentionally treated as an unordered multiset: Alkaid may
    complete independent M-extension operations out of issue order.  The
    architectural signature below remains the pass/fail oracle.
    """
    spike_events = Counter(
        (
            int(m["pc"], 16),
            int(m["inst"], 16),
            int(m["rd"]),
            int(m["data"], 16) & 0xFFFF_FFFF,
        )
        for m in SPIKE_GPR_RE.finditer(spike_text)
        if int(m["pc"], 16) >= 0x8000_0000 and int(m["rd"]) != 0
    )
    rtl_events = Counter()
    for match in RTL_COMMIT_RE.finditer(rtl_text):
        inst = int(match["inst"], 16)
        # When WAW filtering suppresses a physical write, WBU's output rd may
        # be zero.  The instruction still has a valid computed result.
        rd = int(match["rd"]) if match["we"] == "1" else (inst >> 7) & 0x1F
        if rd != 0:
            rtl_events[
                (
                    int(match["pc"], 16),
                    inst,
                    rd,
                    int(match["data"], 16) & 0xFFFF_FFFF,
                )
            ] += 1
    return (
        sum((spike_events & rtl_events).values()),
        sum(spike_events.values()),
        sum(rtl_events.values()),
    )


def main() -> int:
    args = parse_args()
    spike_text = args.spike_log.read_text(errors="replace")
    rtl_text = args.rtl_log.read_text(errors="replace")
    spike_sig = signature_from_spike(
        spike_text, args.signature_base, args.signature_words
    )
    rtl_sig = signature_from_rtl(
        rtl_text, args.signature_base, args.signature_words
    )

    lines: list[str] = []
    failed = False
    if "RISCV_DV_TOHOST PASS" not in rtl_text:
        lines.append("FAIL: RTL did not report RISCV_DV_TOHOST PASS")
        failed = True

    expected_addresses = [
        args.signature_base + index * 4
        for index in range(args.signature_words)
    ]
    for addr in expected_addresses:
        if addr not in spike_sig:
            lines.append(f"FAIL: Spike signature missing address 0x{addr:08x}")
            failed = True
        if addr not in rtl_sig:
            lines.append(f"FAIL: RTL signature missing address 0x{addr:08x}")
            failed = True
        if addr in spike_sig and addr in rtl_sig and spike_sig[addr] != rtl_sig[addr]:
            lines.append(
                f"FAIL: signature[0x{addr:08x}] "
                f"Spike=0x{spike_sig[addr]:08x} RTL=0x{rtl_sig[addr]:08x}"
            )
            failed = True

    matched, spike_count, rtl_count = event_overlap(spike_text, rtl_text)
    lines.append(
        "GPR event diagnostic: "
        f"exact-overlap={matched} Spike={spike_count} RTL={rtl_count}"
    )
    if not failed:
        lines.insert(
            0,
            f"PASS: {args.signature_words}/{args.signature_words} "
            "architectural signature words match Spike",
        )

    report = "\n".join(lines) + "\n"
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(report)
    sys.stdout.write(report)
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
