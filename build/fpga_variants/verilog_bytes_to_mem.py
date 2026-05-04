#!/usr/bin/env python3
import argparse
from pathlib import Path


def parse_objcopy_verilog(path: Path) -> dict[int, int]:
    data: dict[int, int] = {}
    addr = 0
    for raw in path.read_text().splitlines():
        line = raw.strip()
        if not line:
            continue
        if line.startswith("@"):
            addr = int(line[1:], 16)
            continue
        for token in line.split():
            data[addr] = int(token, 16) & 0xFF
            addr += 1
    return data


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("src", type=Path)
    parser.add_argument("dst", type=Path)
    parser.add_argument("--bits", type=int, choices=(32, 64), required=True)
    args = parser.parse_args()

    data = parse_objcopy_verilog(args.src)
    bytes_per_word = args.bits // 8
    if data:
        max_addr = max(data)
        word_count = (max_addr // bytes_per_word) + 1
    else:
        word_count = 0

    args.dst.parent.mkdir(parents=True, exist_ok=True)
    with args.dst.open("w") as out:
        for word_idx in range(word_count):
            value = 0
            base = word_idx * bytes_per_word
            for byte_idx in range(bytes_per_word):
                value |= data.get(base + byte_idx, 0) << (8 * byte_idx)
            out.write(f"{value:0{bytes_per_word * 2}x}\n")


if __name__ == "__main__":
    main()
