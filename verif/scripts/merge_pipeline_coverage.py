#!/usr/bin/env python3
"""Merge profile verification databases and enforce coverage gates.

Each profile is compiled and run in an isolated build root.  This script only
consumes the resulting VDBs; it never reuses a compile database from another
profile.  The merged database keeps functional groups.  In ``all`` mode the
line gate uses the raw module-definition source union; in ``soc`` mode the
profile-local SoC code report may use its generated waiver list.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[2]
RUN_URG = ROOT / "verif/scripts/run_urg.sh"
CHECK_URG = ROOT / "verif/scripts/check_urg_coverage.py"
OWNED_SOC_HIER_GENERATOR = (
    ROOT / "verif/scripts/generate_owned_soc_hierarchy.py"
)
OWNED_SOC_HIER_FILENAME = "owned_soc.cm_hier"
OWNED_SOC_HIER_AUDIT_FILENAME = "owned_soc_hierarchy.json"
MERGE_ALL_SOC_TOP = "alkaid_system_uvm_top.u_tb.alkaid_soc_top_0"
PROFILE_SOC_TOP = "alkaid_soc_top"
SOC_WAIVER_METRICS = ("line", "cond", "branch", "fsm", "tgl", "assert")
SOC_WAIVER_METRIC_ARG = "+".join(SOC_WAIVER_METRICS)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--build-root",
        action="append",
        type=Path,
        required=True,
        help=(
            "isolated profile root; repeat for p3/p4/p5 in all mode, "
            "or pass one profile in soc mode"
        ),
    )
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument(
        "--mode",
        choices=("all", "soc"),
        default="all",
        help=(
            "all merges p3/p4/p5 without waivers; soc checks one profile "
            "with its own SoC waiver"
        ),
    )
    return parser.parse_args()


def run(command: list[str], cwd: Path = ROOT) -> None:
    print("+", " ".join(map(str, command)), flush=True)
    subprocess.run(command, cwd=cwd, check=True)


def reset(path: Path, parent: Path) -> None:
    resolved = path.resolve()
    root = parent.resolve()
    if root not in resolved.parents:
        raise RuntimeError(f"refusing to remove path outside output: {resolved}")
    if resolved.exists():
        shutil.rmtree(resolved)


def check_report(report: Path, metric: str) -> None:
    run(
        [
            sys.executable,
            str(CHECK_URG),
            "--dashboard",
            str(report / "dashboard.txt"),
            "--metric",
            metric,
            "--minimum",
            "100",
        ]
    )


def generate_owned_soc_hierarchy(
    vdb: Path, output: Path, top: str, *, require_all_owned_modules: bool
) -> tuple[Path, Path]:
    """Generate exact external-IP tree exclusions for this elaborated VDB."""

    hierarchy = output / OWNED_SOC_HIER_FILENAME
    audit = output / OWNED_SOC_HIER_AUDIT_FILENAME
    command = [
        sys.executable,
        str(OWNED_SOC_HIER_GENERATOR),
        "--vdb",
        str(vdb),
        "--top",
        top,
        "--output",
        str(hierarchy),
        "--audit-report",
        str(audit),
    ]
    if require_all_owned_modules:
        command.append("--require-all-owned-modules")
    run(command)
    if not hierarchy.is_file() or not audit.is_file():
        raise RuntimeError(
            "owned SoC hierarchy generator did not create its outputs"
        )
    return hierarchy, audit


def main() -> int:
    args = parse_args()
    roots = [path.resolve() for path in args.build_root]
    profile_names = {path.name for path in roots}
    if args.mode == "all":
        if len(roots) != 3 or profile_names != {"p3", "p4", "p5"}:
            raise RuntimeError("all mode requires exactly p3, p4 and p5 build roots")
    elif len(roots) != 1 or roots[0].name not in {"p3", "p4", "p5"}:
        raise RuntimeError("soc mode requires exactly one p3, p4 or p5 build root")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    # A failed re-merge must not leave an older manifest that lets a Verdi
    # target present stale coverage as the current final result.
    (output / "manifest.json").unlink(missing_ok=True)
    if not OWNED_SOC_HIER_GENERATOR.is_file():
        raise FileNotFoundError(OWNED_SOC_HIER_GENERATOR)

    multi_vdbs: list[Path] = []
    soc_vdbs: list[Path] = []
    soc_waiver_lists: list[Path] = []
    for root in sorted(roots, key=lambda path: path.name):
        module_system = root / "coverage/module_system"
        if args.mode == "all":
            manifest_path = module_system / "manifest_multi.json"
            multi_vdb = module_system / "module_system_multi.vdb"
            required_paths = [manifest_path, multi_vdb]
        else:
            manifest_path = module_system / "manifest.json"
            multi_vdb = None
            required_paths = [
                manifest_path,
                module_system / "soc_line_waivers.elfilelist",
            ]
        for required in required_paths:
            if not required.exists():
                raise FileNotFoundError(required)
        try:
            manifest = json.loads(manifest_path.read_text())
        except json.JSONDecodeError as error:
            raise RuntimeError(f"invalid JSON in {manifest_path}: {error}") from error
        expected = int(root.name[1:])
        # Do not infer profile metadata from the directory name.  A missing
        # field can otherwise make an old or copied manifest look current.
        pipeline_stages = manifest.get("pipeline_stages")
        if isinstance(pipeline_stages, bool) or not isinstance(pipeline_stages, int):
            raise RuntimeError(f"pipeline_stages missing or invalid in {manifest_path}")
        if pipeline_stages != expected:
            raise RuntimeError(f"pipeline metadata mismatch in {manifest_path}")
        expected_variant = "multi" if args.mode == "all" else "soc"
        if manifest.get("variant") != expected_variant:
            raise RuntimeError(f"manifest variant mismatch in {manifest_path}")
        if args.mode == "all":
            assert multi_vdb is not None
            merged_database = manifest.get("merged_database")
            if not isinstance(merged_database, str) or not merged_database:
                raise RuntimeError(f"multi merged database missing in {manifest_path}")
            manifest_vdb = Path(merged_database)
            if not manifest_vdb.is_absolute():
                manifest_vdb = (root / manifest_vdb).resolve()
            if manifest_vdb != multi_vdb.resolve():
                raise RuntimeError(
                    f"multi merged database mismatch in {manifest_path}: "
                    f"{manifest_vdb} != {multi_vdb.resolve()}"
                )
            multi_vdbs.append(multi_vdb)
        else:
            merged_database = manifest.get("merged_database")
            if not isinstance(merged_database, str) or not merged_database:
                raise RuntimeError(f"SoC merged database missing in {manifest_path}")
            soc_vdb = Path(merged_database)
            if not soc_vdb.is_absolute():
                soc_vdb = (root / soc_vdb).resolve()
            waiver_list = module_system / "soc_line_waivers.elfilelist"
            if not soc_vdb.exists():
                raise FileNotFoundError(soc_vdb)
            soc_vdbs.append(soc_vdb)
            soc_waiver_lists.append(waiver_list)
    # The matrix mode owns the cross-profile code_union and functional gate.
    # A SoC invocation is intentionally profile-local. Its audited waiver
    # list applies to code metrics only; the 100% gate below remains line.
    report_multi: Path | None = None
    if args.mode == "all":
        merged_base = output / "pipeline_matrix"
        reset(merged_base.with_suffix(".vdb"), output)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-lca",
                "-flex_merge",
                "code_union",
                "-dir",
                *map(str, multi_vdbs),
                "-dbname",
                str(merged_base / "merged"),
                "-noreport",
            ]
        )
        merged_vdb = merged_base.with_suffix(".vdb")
        if not merged_vdb.is_dir():
            raise RuntimeError(f"URG did not create {merged_vdb}")

        report_multi = output / "report_multi"
        reset(report_multi, output)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-dir",
                str(merged_vdb),
                "-report",
                str(report_multi),
                "-format",
                "text",
                "-show",
                "ratios",
            ]
        )
        check_report(report_multi, "group")
    else:
        merged_vdb = soc_vdbs[0]

    hierarchy, hierarchy_audit = generate_owned_soc_hierarchy(
        merged_vdb,
        output,
        MERGE_ALL_SOC_TOP if args.mode == "all" else PROFILE_SOC_TOP,
        require_all_owned_modules=args.mode == "all",
    )

    # merge_all reports the source/module-definition union from the complete
    # configuration VDB.  This keeps statements from p3/p4/p5 and the
    # independent multiplier configurations in one raw code union; no
    # exclusion file is loaded.  merge_soc keeps the profile-local SoC view;
    # its waiver list applies only to code metrics, never functional groups.
    report_line = output / "report_line"
    reset(report_line, output)
    line_vdb = merged_vdb
    line_command = [
        str(RUN_URG),
        "-full64",
        "-dir",
        str(line_vdb),
        "-hier",
        str(hierarchy),
    ]
    if args.mode == "soc":
        line_command += [
            "-elfilelist",
            str(soc_waiver_lists[0]),
            "-excl_propagation",
            "-excl_strict",
        ]
    line_command += [
        "-metric",
        SOC_WAIVER_METRIC_ARG if args.mode == "soc" else "line",
        "-report",
        str(report_line),
        "-format", "text", "-show", "ratios",
    ]
    run(line_command)
    if args.mode == "all":
        run(
            [
                sys.executable,
                str(CHECK_URG),
                "--dashboard",
                str(report_line / "dashboard.txt"),
                "--scope",
                "module-definition",
                "--metric",
                "line",
                "--minimum",
                "100",
            ]
        )
    else:
        check_report(report_line, "line")

    result = {
        "coverage_backend": (
            "vcs_vdb_urg_reference"
            if args.mode == "soc"
            else "vcs_vdb_urg_code_union"
        ),
        "pipeline_profiles": [int(root.name[1:]) for root in roots],
        "input_databases": [
            str(path) for path in (multi_vdbs if args.mode == "all" else soc_vdbs)
        ],
        "merged_database": str(merged_vdb),
        "line_scope": str(hierarchy),
        "owned_hierarchy_audit": str(hierarchy_audit),
        "line_report": str(report_line / "dashboard.txt"),
        "function_report": (
            str(report_multi / "dashboard.txt") if report_multi is not None else None
        ),
        "line_coverage": (
            "100.00% (SoC waiver view)"
            if args.mode == "soc"
            else "100.00% (all profiles, raw module-definition union)"
        ),
        "function_coverage": (
            "100.00% (merged UVM functional groups)"
            if args.mode == "all"
            else None
        ),
        "profile_manifests": [
            str(
                root
                / "coverage/module_system/"
                / ("manifest_multi.json" if args.mode == "all" else "manifest.json")
            )
            for root in roots
        ],
    }
    manifest_path = output / "manifest.json"
    manifest_path.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n")
    print(f"PASS: pipeline coverage manifest {manifest_path}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (FileNotFoundError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
