#!/usr/bin/env python3

from __future__ import annotations

import argparse
import os
import re
import shutil
import sys
from pathlib import Path


CONFIG_RE = re.compile(r"^(?:# )?CONFIG_([A-Za-z0-9_]+)(?: is not set|=.*)$")
CUSTOM_TAIL_MARKER = "/* Minimal simulator profile: keep the full RT-Thread BSP small enough for on-chip memory. */"
SKIP_NAMES = {
    ".config",
    ".config.old",
    ".sconsign.dblite",
    "rtconfig.h",
    "rtthread.bin",
}


def config_key(line: str) -> str | None:
    match = CONFIG_RE.match(line.strip())
    if match is None:
        return None
    return match.group(1)


def should_skip(entry: Path) -> bool:
    if entry.name in SKIP_NAMES:
        return True
    if entry.name == "__pycache__":
        return True
    if entry.name.startswith("build"):
        return True
    return False


def symlink_tree(source_bsp: Path, work_dir: Path) -> None:
    work_dir.mkdir(parents=True, exist_ok=True)

    for entry in source_bsp.iterdir():
        if should_skip(entry):
            continue
        target = work_dir / entry.name
        resolved = entry.resolve()
        if target.is_symlink() and target.resolve() == resolved:
            continue
        if target.exists() or target.is_symlink():
            if target.is_dir() and not target.is_symlink():
                shutil.rmtree(target)
            else:
                target.unlink()
        target.symlink_to(resolved, target_is_directory=entry.is_dir())


def link_coremark_dir(rt_thread_root: Path, work_dir: Path) -> None:
    target = work_dir / "coremark"
    resolved = (rt_thread_root.parent / "rt-thread-nano" / "components" / "CoreMark").resolve()
    if target.is_symlink() and target.resolve() == resolved:
        return
    if target.exists() or target.is_symlink():
        if target.is_dir() and not target.is_symlink():
            shutil.rmtree(target)
        else:
            target.unlink()
    target.symlink_to(resolved, target_is_directory=True)


def apply_overlay(config_path: Path, overlay_path: Path) -> None:
    base_lines = config_path.read_text(encoding="utf-8").splitlines(keepends=True)
    overlay_lines = overlay_path.read_text(encoding="utf-8").splitlines()

    replacements: dict[str, str] = {}
    order: list[str] = []
    for raw_line in overlay_lines:
        stripped = raw_line.strip()
        key = config_key(stripped)
        if key is None:
            continue
        replacements[key] = raw_line.rstrip("\n") + "\n"
        order.append(key)

    if not replacements:
        return

    output_lines: list[str] = []
    applied: set[str] = set()
    for line in base_lines:
        key = config_key(line)
        if key is not None and key in replacements:
            output_lines.append(replacements[key])
            applied.add(key)
            continue
        output_lines.append(line)

    missing = [key for key in order if key not in applied]
    if missing and output_lines and output_lines[-1].strip():
        output_lines.append("\n")
    for key in missing:
        output_lines.append(replacements[key])

    config_path.write_text("".join(output_lines), encoding="utf-8")


def generate_rtconfig(rt_thread_root: Path, work_dir: Path) -> None:
    sys.path.insert(0, str(rt_thread_root / "tools"))
    from env_utility import mk_rtconfig

    old_cwd = Path.cwd()
    os.chdir(work_dir)
    try:
        mk_rtconfig(".config")
    finally:
        os.chdir(old_cwd)


def extract_custom_tail(source_rtconfig: Path) -> str:
    lines = source_rtconfig.read_text(encoding="utf-8").splitlines(keepends=True)
    start = None
    end = None
    for index, line in enumerate(lines):
        if CUSTOM_TAIL_MARKER in line:
            start = index
            break
    if start is None:
        return ""
    for index in range(len(lines) - 1, -1, -1):
        if lines[index].strip() == "#endif":
            end = index
            break
    if end is None or start >= end:
        return ""
    return "".join(lines[start:end]).rstrip() + "\n"


def append_custom_tail(rtconfig_path: Path, custom_tail: str) -> None:
    if not custom_tail:
        return

    lines = rtconfig_path.read_text(encoding="utf-8").splitlines(keepends=True)
    footer = "#endif\n"
    if lines and lines[-1].strip() == "#endif":
        footer = lines.pop()
    if lines and lines[-1].strip():
        lines.append("\n")
    lines.append(custom_tail)
    lines.append(footer)
    rtconfig_path.write_text("".join(lines), encoding="utf-8")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Prepare an isolated RT-Thread BSP workdir")
    parser.add_argument("--source-bsp", required=True, type=Path)
    parser.add_argument("--work-dir", required=True, type=Path)
    parser.add_argument("--rt-thread-root", required=True, type=Path)
    parser.add_argument("--overlay-config", type=Path)
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    source_bsp = args.source_bsp.resolve()
    work_dir = args.work_dir.resolve()
    rt_thread_root = args.rt_thread_root.resolve()

    symlink_tree(source_bsp, work_dir)
    link_coremark_dir(rt_thread_root, work_dir)
    shutil.copy2(source_bsp / ".config", work_dir / ".config")

    if args.overlay_config is not None:
        apply_overlay(work_dir / ".config", args.overlay_config.resolve())

    generate_rtconfig(rt_thread_root, work_dir)
    append_custom_tail(work_dir / "rtconfig.h", extract_custom_tail(source_bsp / "rtconfig.h"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
