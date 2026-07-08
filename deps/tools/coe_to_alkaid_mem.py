#!/usr/bin/env python3
"""Convert JYD COE instruction/data images to Alkaid split byte memories."""

from __future__ import annotations

import argparse
import re
from pathlib import Path


def read_coe_words(path: Path) -> list[int]:
    words: list[int] = []
    for line in path.read_text().splitlines():
        words.extend(int(token, 16) for token in re.findall(r"\b[0-9a-fA-F]{8}\b", line))
    return words


def patch_loop_bound_words(words: list[int], loop_limit: int) -> int:
    """Patch `li rd, 79` pseudo-instructions to reduce JYD 80-iteration loops."""
    if loop_limit >= 80:
        return 0
    if loop_limit < 1:
        raise SystemExit("--loop-limit must be in the range 1..80")

    old_imm = 79
    new_imm = loop_limit - 1
    patched = 0
    for idx, word in enumerate(words):
        opcode = word & 0x7f
        funct3 = (word >> 12) & 0x7
        rs1 = (word >> 15) & 0x1f
        imm = (word >> 20) & 0xfff
        if opcode == 0x13 and funct3 == 0 and rs1 == 0 and imm == old_imm:
            rd = (word >> 7) & 0x1f
            words[idx] = (new_imm << 20) | (rd << 7) | 0x13
            patched += 1
    return patched


def write_split_bytes(path: Path, words: list[int]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w") as fout:
        fout.write("@00000000\n")
        for word in words:
            for byte in word.to_bytes(4, byteorder="little"):
                fout.write(f"{byte:02x}\n")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--irom", required=True, type=Path)
    parser.add_argument("--dram", required=True, type=Path)
    parser.add_argument("--out-prefix", required=True, type=Path)
    parser.add_argument("--loop-limit", default=80, type=int)
    args = parser.parse_args()

    irom_words = read_coe_words(args.irom)
    dram_words = read_coe_words(args.dram)
    if not irom_words:
        raise SystemExit(f"no instruction words found in {args.irom}")

    patched_words = patch_loop_bound_words(irom_words, args.loop_limit)
    write_split_bytes(args.out_prefix.with_name(args.out_prefix.name + "_itcm.verilog"), irom_words)
    write_split_bytes(args.out_prefix.with_name(args.out_prefix.name + "_dtcm.verilog"), dram_words)
    print(
        f"JYD image: {len(irom_words) * 4} ITCM bytes, "
        f"{len(dram_words) * 4} DTCM bytes, "
        f"loop_limit={args.loop_limit}, patched_loop_bounds={patched_words}"
    )


if __name__ == "__main__":
    main()
