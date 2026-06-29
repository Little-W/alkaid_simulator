#!/usr/bin/env python3
"""Deduplicate Vivado report_timing path reports.

Vivado often emits repeated rise/fall variants for the same endpoint pair.  This
tool keeps the first path for each key, which is also the worst one when the
input report is sorted by slack, and annotates how many duplicates were folded
into it.
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable


PATH_START_RE = re.compile(r"^Slack \((?P<status>[^)]+)\)\s*:\s*(?P<slack>[-+]?\d+(?:\.\d+)?)ns")
DATA_DELAY_RE = re.compile(
    r"Data Path Delay:\s*(?P<delay>[-+]?\d+(?:\.\d+)?)ns\s*"
    r"\(logic\s*(?P<logic>[-+]?\d+(?:\.\d+)?)ns.*"
    r"route\s*(?P<route>[-+]?\d+(?:\.\d+)?)ns"
)
LOGIC_LEVEL_RE = re.compile(r"Logic Levels:\s*(?P<levels>\d+)")


@dataclass
class TimingPath:
    block: list[str]
    index: int
    slack: str = "NA"
    status: str = "NA"
    source: str = "UNKNOWN_SOURCE"
    destination: str = "UNKNOWN_DESTINATION"
    path_group: str = "UNKNOWN_GROUP"
    path_type: str = "UNKNOWN_TYPE"
    data_delay: str = "NA"
    logic_delay: str = "NA"
    route_delay: str = "NA"
    logic_levels: str = "NA"


def split_report(lines: list[str]) -> tuple[list[str], list[list[str]]]:
    header: list[str] = []
    blocks: list[list[str]] = []
    current: list[str] | None = None

    for line in lines:
        if PATH_START_RE.match(line):
            if current is not None:
                blocks.append(current)
            current = [line]
        elif current is None:
            header.append(line)
        else:
            current.append(line)

    if current is not None:
        blocks.append(current)

    return header, blocks


def parse_path(block: list[str], index: int) -> TimingPath:
    timing_path = TimingPath(block=block, index=index)

    start_match = PATH_START_RE.match(block[0])
    if start_match:
        timing_path.status = start_match.group("status")
        timing_path.slack = start_match.group("slack")

    for line in block:
        stripped = line.strip()
        if stripped.startswith("Source:"):
            timing_path.source = stripped.split(":", 1)[1].strip()
        elif stripped.startswith("Destination:"):
            timing_path.destination = stripped.split(":", 1)[1].strip()
        elif stripped.startswith("Path Group:"):
            timing_path.path_group = stripped.split(":", 1)[1].strip()
        elif stripped.startswith("Path Type:"):
            timing_path.path_type = stripped.split(":", 1)[1].strip()

        delay_match = DATA_DELAY_RE.search(stripped)
        if delay_match:
            timing_path.data_delay = delay_match.group("delay")
            timing_path.logic_delay = delay_match.group("logic")
            timing_path.route_delay = delay_match.group("route")

        levels_match = LOGIC_LEVEL_RE.search(stripped)
        if levels_match:
            timing_path.logic_levels = levels_match.group("levels")

    return timing_path


def normalize_endpoint(endpoint: str) -> str:
    endpoint = re.sub(r"\[\d+\]", "[]", endpoint)
    endpoint = re.sub(r"_[0-9]+(?=[/\]])", "_N", endpoint)
    return endpoint


def make_key(timing_path: TimingPath, key_mode: str) -> tuple[str, ...]:
    if key_mode == "endpoint":
        return (
            timing_path.path_group,
            timing_path.path_type,
            timing_path.source,
            timing_path.destination,
        )
    if key_mode == "structural":
        return (
            timing_path.path_group,
            timing_path.path_type,
            normalize_endpoint(timing_path.source),
            normalize_endpoint(timing_path.destination),
        )
    raise ValueError(f"unsupported key mode: {key_mode}")


def format_summary_line(timing_path: TimingPath, duplicate_count: int) -> str:
    return (
        f"{timing_path.index:5d}  dup={duplicate_count:<4d} "
        f"slack={timing_path.slack:>8s}ns  "
        f"delay={timing_path.data_delay:>8s}ns  "
        f"logic={timing_path.logic_delay:>8s}ns  "
        f"route={timing_path.route_delay:>8s}ns  "
        f"levels={timing_path.logic_levels:>4s}  "
        f"{timing_path.source} -> {timing_path.destination}\n"
    )


def deduplicate_report(input_path: Path, output_path: Path, key_mode: str) -> tuple[int, int]:
    lines = input_path.read_text(errors="replace").splitlines(keepends=True)
    header, blocks = split_report(lines)
    timing_paths = [parse_path(block, index + 1) for index, block in enumerate(blocks)]

    unique: list[TimingPath] = []
    counts: dict[tuple[str, ...], int] = {}
    seen: dict[tuple[str, ...], TimingPath] = {}

    for timing_path in timing_paths:
        key = make_key(timing_path, key_mode)
        counts[key] = counts.get(key, 0) + 1
        if key not in seen:
            seen[key] = timing_path
            unique.append(timing_path)

    output_path.parent.mkdir(parents=True, exist_ok=True)
    with output_path.open("w") as out:
        out.write("Deduplicated Vivado timing path report\n")
        out.write("======================================\n\n")
        out.write(f"Input report: {input_path}\n")
        out.write(f"Dedup key: {key_mode} (path_group, path_type, source, destination)\n")
        out.write(f"Total paths: {len(timing_paths)}\n")
        out.write(f"Unique paths: {len(unique)}\n")
        out.write(f"Removed duplicates: {len(timing_paths) - len(unique)}\n\n")

        if unique:
            out.write("Unique path summary\n")
            out.write("-------------------\n")
            for timing_path in unique:
                out.write(format_summary_line(timing_path, counts[make_key(timing_path, key_mode)]))
            out.write("\n")

        out.write("Full unique paths\n")
        out.write("-----------------\n\n")
        if header:
            out.writelines(header)
            if not header[-1].endswith("\n"):
                out.write("\n")

        for timing_path in unique:
            duplicate_count = counts[make_key(timing_path, key_mode)]
            out.write(
                f"\n# Dedup path {timing_path.index}: duplicates={duplicate_count} "
                f"key={key_mode}\n"
            )
            out.writelines(timing_path.block)
            if timing_path.block and not timing_path.block[-1].endswith("\n"):
                out.write("\n")

    return len(timing_paths), len(unique)


def default_output_path(input_path: Path, suffix: str) -> Path:
    return input_path.with_name(f"{input_path.stem}{suffix}{input_path.suffix or '.rpt'}")


def expand_inputs(inputs: Iterable[str]) -> list[Path]:
    expanded: list[Path] = []
    for raw_path in inputs:
        path = Path(raw_path)
        if path.is_dir():
            expanded.extend(
                sorted(
                    candidate
                    for candidate in path.rglob("*timing_paths*.rpt")
                    if "_dedup" not in candidate.stem
                )
            )
        else:
            expanded.append(path)
    return expanded


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("inputs", nargs="+", help="Vivado timing path report file or directory")
    parser.add_argument(
        "-o",
        "--output",
        help="Output report path. Only valid when processing one input file.",
    )
    parser.add_argument(
        "--key-mode",
        choices=("endpoint", "structural"),
        default="endpoint",
        help="Deduplication key. 'structural' also collapses numeric bit indices.",
    )
    parser.add_argument(
        "--suffix",
        default="_dedup",
        help="Suffix used when --output is not provided.",
    )
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    input_paths = expand_inputs(args.inputs)
    if not input_paths:
        print("No timing path reports found.", file=sys.stderr)
        return 1

    if args.output and len(input_paths) != 1:
        print("--output is only valid with one input file.", file=sys.stderr)
        return 2

    status = 0
    for input_path in input_paths:
        if not input_path.is_file():
            print(f"Skipping missing report: {input_path}", file=sys.stderr)
            status = 1
            continue

        output_path = Path(args.output) if args.output else default_output_path(input_path, args.suffix)
        try:
            total_paths, unique_paths = deduplicate_report(input_path, output_path, args.key_mode)
        except OSError as exc:
            print(f"Failed to process {input_path}: {exc}", file=sys.stderr)
            status = 1
            continue

        print(f"{input_path} -> {output_path} ({unique_paths}/{total_paths} unique paths)")

    return status


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
