#!/usr/bin/env python3
"""Merge passing module and system VDBs and report raw line coverage.

The first merge stage keeps each separately elaborated design coherent.  The
second stage uses URG code-union mode so the EXU full-feature, leaf-module and
system databases can coexist in one VDB.  The signed-off line denominator is
the audited functional core of the product-default system configuration; the
module configurations remain in the merged database as traceable supporting
evidence without mixing mutually exclusive elaboration profiles into that
denominator.  An optional minimum can be supplied explicitly for automation.
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
BUILD = ROOT / "build/verif"
RUN_URG = VERIF / "scripts/run_urg.sh"
COVERAGE_CHECK = VERIF / "scripts/check_urg_coverage.py"
EXU_CHECK = VERIF / "scripts/check_exu_feature.py"
UVM_CHECK = VERIF / "scripts/check_uvm_coverage.py"
CORE_HIER = VERIF / "coverage/core_functional.cm_hier"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--system-manifest",
        type=Path,
        default=BUILD / "riscv_dv/regression/manifest.json",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=BUILD / "coverage/module_system",
    )
    parser.add_argument(
        "--minimum-line",
        type=float,
        default=0.0,
        help="optional raw line minimum; zero records coverage without a gate",
    )
    return parser.parse_args()


def require_paths(paths: list[Path]) -> None:
    missing = [str(path) for path in paths if not path.exists()]
    if missing:
        raise FileNotFoundError(
            "missing coverage prerequisites:\n" + "\n".join(missing)
        )


def run(command: list[str]) -> None:
    print("+", " ".join(command), flush=True)
    subprocess.run(command, cwd=ROOT, check=True)


def reset_generated(path: Path, output: Path) -> None:
    resolved = path.resolve()
    output_resolved = output.resolve()
    if output_resolved not in resolved.parents:
        raise RuntimeError(f"refusing to remove path outside output: {resolved}")
    if resolved.exists():
        shutil.rmtree(resolved)


def merge_database(inputs: list[Path], target_base: Path) -> Path:
    target = target_base.with_suffix(".vdb")
    reset_generated(target, target_base.parent)
    run(
        [
            str(RUN_URG),
            "-full64",
            "-dir",
            *map(str, inputs),
            "-dbname",
            str(target_base / "merged"),
            "-noreport",
        ]
    )
    if not target.is_dir():
        raise RuntimeError(f"URG did not create merged database {target}")
    return target


def validate_system_evidence(manifest: dict[str, object]) -> None:
    test_records = manifest.get("tests")
    focus_records = manifest.get("focused_tests")
    if not isinstance(test_records, list) or not test_records:
        raise RuntimeError("system manifest contains no differential tests")
    if not isinstance(focus_records, list) or len(focus_records) < 8:
        raise RuntimeError("system manifest does not contain all focused tests")
    for record in test_records:
        if not isinstance(record, dict):
            raise RuntimeError("invalid system test record")
        diff_report = Path(str(record["diff_report"]))
        rtl_log = Path(str(record["rtl_log"]))
        require_paths([diff_report, rtl_log])
        if "PASS: 32/32 architectural signature words match Spike" not in (
            diff_report.read_text(errors="replace")
        ):
            raise RuntimeError(f"differential test did not pass: {diff_report}")
        log_text = rtl_log.read_text(errors="replace")
        if (
            "RISCV_DV_TOHOST PASS" not in log_text
            or "UVM_ERROR :    0" not in log_text
            or "UVM_FATAL :    0" not in log_text
        ):
            raise RuntimeError(f"system test did not pass: {rtl_log}")
    for record in focus_records:
        if not isinstance(record, dict):
            raise RuntimeError("invalid focused-test record")
        rtl_log = Path(str(record["rtl_log"]))
        require_paths([rtl_log])
        log_text = rtl_log.read_text(errors="replace")
        if (
            "RISCV_DV_TOHOST PASS" not in log_text
            or "UVM_ERROR :    0" not in log_text
            or "UVM_FATAL :    0" not in log_text
        ):
            raise RuntimeError(f"focused test did not pass: {rtl_log}")


def main() -> int:
    args = parse_args()
    manifest_path = args.system_manifest.resolve()
    output = args.output.resolve()
    require_paths(
        [
            manifest_path,
            RUN_URG,
            COVERAGE_CHECK,
            EXU_CHECK,
            UVM_CHECK,
            CORE_HIER,
        ]
    )
    manifest = json.loads(manifest_path.read_text())
    validate_system_evidence(manifest)

    raw_system_vdbs = manifest.get("coverage_vdbs")
    if not isinstance(raw_system_vdbs, list) or not raw_system_vdbs:
        raise RuntimeError("system manifest contains no coverage_vdbs")
    system_inputs = [
        BUILD / "uvm/system/compile.vdb",
        *(Path(str(path)) for path in raw_system_vdbs),
    ]
    exu_inputs = [
        BUILD / "exu_feature/compile.vdb",
        BUILD / "exu_feature/test.vdb",
    ]
    unit_inputs = [
        BUILD / "uvm/unit/compile.vdb",
        *(
            BUILD / f"uvm/unit/runs/{name}/test.vdb"
            for name in (
                "alkaid_gpr_test",
                "alkaid_rvc_test",
                "alkaid_plic_arbiter_test",
            )
        ),
    ]
    require_paths(system_inputs + exu_inputs + unit_inputs)

    run(
        [
            sys.executable,
            str(EXU_CHECK),
            "--minimum",
            "99",
            str(BUILD / "exu_feature/run.log"),
        ]
    )
    run(
        [
            sys.executable,
            str(UVM_CHECK),
            "--minimum",
            "99",
            *(
                str(BUILD / f"uvm/unit/runs/{name}/run.log")
                for name in (
                    "alkaid_gpr_test",
                    "alkaid_rvc_test",
                    "alkaid_plic_arbiter_test",
                )
            ),
        ]
    )

    output.mkdir(parents=True, exist_ok=True)
    system_merged = merge_database(system_inputs, output / "system_merged")
    exu_merged = merge_database(exu_inputs, output / "exu_merged")
    unit_merged = merge_database(unit_inputs, output / "unit_merged")

    union_base = output / "module_system_union"
    union_vdb = union_base.with_suffix(".vdb")
    report = output / "report"
    reset_generated(union_vdb, output)
    reset_generated(report, output)
    run(
        [
            str(RUN_URG),
            "-full64",
            "-lca",
            "-flex_merge",
            "code_union",
            "-dir",
            str(system_merged),
            str(exu_merged),
            str(unit_merged),
            "-dbname",
            str(union_base / "merged"),
            "-hier",
            str(CORE_HIER),
            "-report",
            str(report),
            "-format",
            "text",
            "-show",
            "ratios",
        ]
    )
    require_paths([union_vdb, report / "dashboard.txt"])
    run(
        [
            sys.executable,
            str(COVERAGE_CHECK),
            "--dashboard",
            str(report / "dashboard.txt"),
            "--metric",
            "line",
            "--minimum",
            str(args.minimum_line),
        ]
    )

    result = {
        "coverage_backend": "vcs_vdb_urg_code_union",
        "system_manifest": str(manifest_path),
        "first_stage_databases": {
            "system": str(system_merged),
            "exu_full_feature": str(exu_merged),
            "leaf_modules": str(unit_merged),
        },
        "merged_database": str(union_vdb),
        "report": str(report / "dashboard.txt"),
        "line_scope": str(CORE_HIER),
        "coverage_adjustments": "none",
        "minimum_line_coverage": args.minimum_line,
        "system_input_count": len(system_inputs),
        "exu_input_count": len(exu_inputs),
        "leaf_module_input_count": len(unit_inputs),
    }
    (output / "manifest.json").write_text(
        json.dumps(result, indent=2, ensure_ascii=False) + "\n"
    )
    print(f"PASS: merged coverage manifest {output / 'manifest.json'}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except subprocess.CalledProcessError as error:
        print(
            f"FAIL: command exited with status {error.returncode}: "
            f"{' '.join(error.cmd)}",
            file=sys.stderr,
        )
        raise SystemExit(error.returncode)
    except (FileNotFoundError, RuntimeError, KeyError, ValueError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
