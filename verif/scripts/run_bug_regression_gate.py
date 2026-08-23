#!/usr/bin/env python3
"""Run the named must-pass regressions associated with repaired RTL defects."""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from typing import Any


ROOT = Path(__file__).resolve().parents[2]
DEFAULT_MANIFEST = ROOT / "verif/tb_conf/bug_regression_gate.json"
CASE_MANAGER = ROOT / "verif/scripts/verif_case_manager.py"
EXPECTED_SCHEMA = "alkaid.bug-regression-gate.v1"


class GateConfigurationError(ValueError):
    """Raised when the must-pass manifest is malformed."""


def load_manifest(path: Path) -> dict[str, Any]:
    try:
        contents = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise GateConfigurationError(f"cannot read gate manifest {path}: {error}") from error
    if not isinstance(contents, dict) or contents.get("schema") != EXPECTED_SCHEMA:
        raise GateConfigurationError(
            f"{path}: schema must be {EXPECTED_SCHEMA}"
        )
    groups = contents.get("groups")
    if not isinstance(groups, dict) or not groups:
        raise GateConfigurationError(f"{path}: groups must be a non-empty object")
    return contents


def selectors_for_groups(
    manifest: dict[str, Any], requested_groups: list[str]
) -> list[tuple[str, str]]:
    groups = manifest["groups"]
    selected_groups = list(groups) if "all" in requested_groups else requested_groups
    unknown = [name for name in selected_groups if name not in groups]
    if unknown:
        raise GateConfigurationError("unknown gate group: " + ", ".join(unknown))

    selectors: list[tuple[str, str]] = []
    seen: set[str] = set()
    for group_name in selected_groups:
        group = groups[group_name]
        if not isinstance(group, dict) or not isinstance(group.get("cases"), list):
            raise GateConfigurationError(f"group {group_name}: cases must be a list")
        for index, case in enumerate(group["cases"]):
            if not isinstance(case, dict):
                raise GateConfigurationError(
                    f"group {group_name} case {index}: entry must be an object"
                )
            case_id = case.get("id")
            profiles = case.get("profiles")
            if not isinstance(case_id, str) or not case_id:
                raise GateConfigurationError(
                    f"group {group_name} case {index}: id must be a non-empty string"
                )
            if (
                not isinstance(profiles, list)
                or not profiles
                or any(not isinstance(profile, int) or profile <= 0 for profile in profiles)
            ):
                raise GateConfigurationError(
                    f"group {group_name} case {case_id}: profiles must contain positive integers"
                )
            for profile in profiles:
                selector = f"p{profile}/{case_id}"
                if selector in seen:
                    raise GateConfigurationError(f"duplicate gate selector: {selector}")
                seen.add(selector)
                selectors.append((selector, str(case.get("reason", ""))))
    return selectors


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Run the stable-name must-pass regressions for repaired defects."
    )
    parser.add_argument(
        "--manifest", type=Path, default=DEFAULT_MANIFEST,
        help="must-pass manifest path",
    )
    parser.add_argument(
        "--group", action="append", default=[],
        help="group to run; repeatable; default: all",
    )
    parser.add_argument(
        "--build-root", type=Path, default=ROOT / "build/verif/bug-regression",
        help="isolated case build root",
    )
    parser.add_argument(
        "--jobs", type=int, default=max(1, os.cpu_count() or 1),
        help="maximum concurrently running cases",
    )
    parser.add_argument("--list", action="store_true", help="print selected cases and exit")
    parser.add_argument("--dry-run", action="store_true", help="validate and print commands")
    parser.add_argument("--verbose", action="store_true", help="mirror child logs")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    if args.jobs <= 0:
        print("ERROR: --jobs must be positive", file=sys.stderr)
        return 2
    try:
        manifest = load_manifest(args.manifest.resolve())
        selectors = selectors_for_groups(manifest, args.group or ["all"])
    except GateConfigurationError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 2

    if args.list:
        for selector, reason in selectors:
            print(f"{selector}\t{reason}")
        return 0

    command = [
        sys.executable,
        str(CASE_MANAGER),
        "run",
        "--build-root",
        str(args.build_root.resolve()),
        "--jobs",
        str(args.jobs),
    ]
    for selector, _ in selectors:
        command.extend(["--case", selector])
    if args.dry_run:
        command.append("--dry-run")
    if args.verbose:
        command.append("--verbose")
    return subprocess.run(command, cwd=ROOT, check=False).returncode


if __name__ == "__main__":
    raise SystemExit(main())
