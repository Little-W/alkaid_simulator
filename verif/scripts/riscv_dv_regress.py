#!/usr/bin/env python3
"""Run host-orchestrated riscv-dv, Spike and Alkaid UVM regression.

Python, riscv-dv, GCC/binutils, Spike and Make run on the host.  VCS is called
through the installed host passthrough, while each simv is launched only through
verif/scripts/run_simv.sh.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from typing import IO


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
RISCV_DV = VERIF / "vendor/riscv-dv"
TARGET = VERIF / "riscv_dv/target/alkaid"
TESTLIST = TARGET / "testlist.yaml"
SIMULATOR_YAML = VERIF / "riscv_dv/simulator.yaml"
GCC_WRAPPER = VERIF / "scripts/riscv_gcc_wrapper.py"
TOOLCHAIN = ROOT / "deps/software-level/bin/gcc_open/bin"
OBJCOPY = TOOLCHAIN / "riscv64-unknown-elf-objcopy"
NM = TOOLCHAIN / "riscv64-unknown-elf-nm"
SPIKE = VERIF / "tools/spike/bin/spike"
SPLIT_MEMORY = ROOT / "deps/tools/split_memory.py"
COMPARE = ROOT / "deps/tools/compare_spike_signature.py"
COVERAGE_CHECK = VERIF / "scripts/check_urg_coverage.py"
LINE_EXCLUSION_TOOL = VERIF / "scripts/generate_urg_line_exclusions.py"
RUN_URG = VERIF / "scripts/run_urg.sh"
MAKEFILE = VERIF / "Makefile"
CORE_HIER = VERIF / "coverage/core.cm_hier"
CORE_FUNCTIONAL_HIER = VERIF / "coverage/core_functional.cm_hier"
CORE_LINE_EXCLUSION_POLICY = (
    VERIF / "coverage/vcs_core_line_exclusions.json"
)
CORE_LINE_EXCLUSION_FILE = VERIF / "coverage/vcs_core_line_exclusions.el"
SUITE = ROOT / "deps/tools/alkaid_coverage_suite.json"
SUITE_CONFIG = json.loads(SUITE.read_text())
DEFAULT_TESTS = ",".join(SUITE_CONFIG["riscv_dv_tests"])
FOCUSED_TESTS = SUITE_CONFIG["focused_tests"]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "build/verif/riscv_dv/regression",
    )
    parser.add_argument(
        "--test",
        default=DEFAULT_TESTS,
        help=(
            "comma-separated riscv-dv tests; the default is the passing RV32IM "
            "suite (use 'all' to include experimental illegal/EBREAK stress)"
        ),
    )
    parser.add_argument(
        "--iterations",
        type=int,
        default=1,
        help="iterations per selected test",
    )
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument(
        "--resume",
        action="store_true",
        help="reuse already generated and compiled ELF files in --output",
    )
    parser.add_argument(
        "--rtl-timeout",
        type=int,
        default=180,
        help="seconds allowed for each system simv",
    )
    parser.add_argument(
        "--minimum-coverage",
        type=float,
        default=99.0,
        help="minimum UVM functional group coverage (default: 99)",
    )
    parser.add_argument(
        "--minimum-core-line-coverage",
        type=float,
        default=98.0,
        help=(
            "minimum audited VCS/URG functional-core line coverage "
            "(default: 98)"
        ),
    )
    return parser.parse_args()


def run(
    command: list[str],
    log: IO[str],
    *,
    env: dict[str, str] | None = None,
    timeout: int | None = None,
) -> None:
    print("+", " ".join(command))
    log.write("+ " + " ".join(command) + "\n")
    log.flush()
    result = subprocess.run(
        command,
        cwd=ROOT,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        check=False,
        timeout=timeout,
    )
    log.write(result.stdout)
    log.flush()
    if result.returncode:
        raise subprocess.CalledProcessError(result.returncode, command)


def git_head(path: Path) -> str:
    return subprocess.check_output(
        ["git", "-C", str(path), "rev-parse", "HEAD"],
        text=True,
    ).strip()


def tohost_address(elf: Path) -> int:
    output = subprocess.check_output([str(NM), "-n", str(elf)], text=True)
    for line in output.splitlines():
        fields = line.split()
        if len(fields) >= 3 and fields[-1] == "tohost":
            return int(fields[0], 16)
    raise RuntimeError(f"tohost symbol not found in {elf}")


def require_tools() -> None:
    required = [
        RISCV_DV / "run.py",
        GCC_WRAPPER,
        OBJCOPY,
        NM,
        SPIKE,
        SPLIT_MEMORY,
        COMPARE,
        SUITE,
        CORE_HIER,
        CORE_FUNCTIONAL_HIER,
        CORE_LINE_EXCLUSION_POLICY,
        CORE_LINE_EXCLUSION_FILE,
        LINE_EXCLUSION_TOOL,
        MAKEFILE,
    ]
    missing = [str(path) for path in required if not path.exists()]
    if missing:
        raise FileNotFoundError("missing prerequisites:\n" + "\n".join(missing))


def validate_system_log(path: Path) -> None:
    text = path.read_text(errors="replace")
    failures: list[str] = []
    if "RISCV_DV_TOHOST PASS" not in text:
        failures.append("missing RISCV_DV_TOHOST PASS")
    if "PC stuck detection" in text:
        failures.append("PC stuck detector fired")
    for severity in ("UVM_ERROR", "UVM_FATAL"):
        matches = re.findall(rf"{severity}\s*:\s*(\d+)", text)
        if not matches:
            failures.append(f"missing {severity} summary")
        elif int(matches[-1]) != 0:
            failures.append(f"{severity}={matches[-1]}")
    if failures:
        raise RuntimeError(f"{path}: " + ", ".join(failures))


def main() -> int:
    args = parse_args()
    require_tools()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    log_dir = ROOT / "build/verif/logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    orchestration_log = log_dir / f"riscv_dv_seed_{args.seed}.txt"

    host_env = os.environ.copy()
    host_env.update(
        {
            "RISCV_DV_ROOT": str(RISCV_DV),
            "RISCV_GCC": str(GCC_WRAPPER),
            "RISCV_OBJCOPY": str(OBJCOPY),
        }
    )

    riscv_dv_base = [
        sys.executable,
        str(RISCV_DV / "run.py"),
        "--custom_target",
        str(TARGET),
        "--testlist",
        str(TESTLIST),
        "--simulator_yaml",
        str(SIMULATOR_YAML),
        "--test",
        args.test,
        "--iterations",
        str(args.iterations),
        "--output",
        str(output),
        "--isa",
        "rv32im",
        "--mabi",
        "ilp32",
    ]

    manifest: dict[str, object] = {
        "backend": "vcs",
        "coverage_backend": {
            "collector": "vcs",
            "database_format": "vdb",
            "reporter": "urg",
        },
        "host_orchestration": True,
        "simv_passthrough": str(VERIF / "scripts/run_simv.sh"),
        "seed": args.seed,
        "seed_mode": "seed" if args.iterations == 1 else "start_seed",
        "iterations": args.iterations,
        "test_selection": args.test,
        "riscv_dv_commit": git_head(RISCV_DV),
        "spike_commit": git_head(VERIF / "vendor/riscv-isa-sim"),
        "tests": [],
        "focused_tests": [],
    }

    with orchestration_log.open("w") as log:
        if not args.resume:
            run(
                riscv_dv_base
                + [
                    "--simulator",
                    "vcs",
                    "--steps",
                    "gen",
                    (
                        "--seed"
                        if args.iterations == 1
                        else "--start_seed"
                    ),
                    str(args.seed),
                ],
                log,
                env=host_env,
            )
            run(
                riscv_dv_base
                + [
                    "--steps",
                    "gcc_compile",
                    "--noclean",
                ],
                log,
                env=host_env,
            )
        run(
            ["make", "-f", str(MAKEFILE), "system-compile"],
            log,
            env=host_env,
        )

        assembly_dir = output / "asm_test"
        selected_tests = (
            None
            if args.test == "all"
            else {name.strip() for name in args.test.split(",") if name.strip()}
        )
        elfs = []
        for candidate in sorted(assembly_dir.glob("alkaid_*.o")):
            match = re.match(r"(.+)_([0-9]+)$", candidate.stem)
            if match and (
                selected_tests is None or match.group(1) in selected_tests
            ):
                elfs.append(candidate)
        if not elfs:
            raise RuntimeError(f"no generated ELF files found under {assembly_dir}")

        # Keep the diff directory scoped to this invocation.  In particular,
        # a resumed default regression must not leave reports from an earlier
        # optional stress run looking like members of the current result set.
        diff_dir = output / "diff"
        diff_dir.mkdir(parents=True, exist_ok=True)
        for stale_report in diff_dir.glob("*.txt"):
            stale_report.unlink()

        by_test: dict[str, Path] = {}
        coverage_vdbs: list[Path] = []
        for elf in elfs:
            name = elf.stem
            match = re.match(r"(.+)_([0-9]+)$", name)
            if not match:
                raise RuntimeError(f"unexpected generated ELF name: {elf.name}")
            test_name = match.group(1)
            by_test.setdefault(test_name, elf)

            verilog = elf.with_suffix(".verilog")
            run(
                [str(OBJCOPY), "-O", "verilog", str(elf), str(verilog)],
                log,
                env=host_env,
            )
            run(
                [
                    sys.executable,
                    str(SPLIT_MEMORY),
                    "--force",
                    str(verilog),
                ],
                log,
                env=host_env,
            )

            tohost = tohost_address(elf)
            spike_dir = output / "spike"
            spike_dir.mkdir(parents=True, exist_ok=True)
            spike_log = spike_dir / f"{name}.log"
            run(
                [
                    str(SPIKE),
                    "--isa=rv32im_zicsr_zifencei",
                    "--priv=m",
                    "--log-commits",
                    "-l",
                    f"--log={spike_log}",
                    str(elf),
                ],
                log,
                env=host_env,
                timeout=args.rtl_timeout,
            )

            run_name = f"riscv_dv_{name}_system"
            run(
                [
                    "make",
                    "-f",
                    str(MAKEFILE),
                    "system-run",
                    f"IMAGE_PREFIX={elf.with_suffix('')}",
                    f"TOHOST={tohost:08x}",
                    f"RUN_NAME={run_name}",
                    "UVM_TEST=alkaid_core_system_test",
                    f"SIM_TIMEOUT={args.rtl_timeout}s",
                ],
                log,
                env=host_env,
                timeout=args.rtl_timeout + 30,
            )
            rtl_log = (
                ROOT
                / "build/verif/uvm/system/runs"
                / run_name
                / "run.log"
            )
            validate_system_log(rtl_log)
            diff_report = output / "diff" / f"{name}.txt"
            run(
                [
                    sys.executable,
                    str(COMPARE),
                    "--spike-log",
                    str(spike_log),
                    "--rtl-log",
                    str(rtl_log),
                    "--report",
                    str(diff_report),
                ],
                log,
                env=host_env,
            )
            coverage_vdbs.append(rtl_log.parent / "test.vdb")
            manifest["tests"].append(
                {
                    "name": name,
                    "elf": str(elf),
                    "tohost": f"0x{tohost:08x}",
                    "spike_log": str(spike_log),
                    "rtl_log": str(rtl_log),
                    "diff_report": str(diff_report),
                }
            )

        if set(FOCUSED_TESTS.values()).issubset(by_test):
            for uvm_test, generated_test in FOCUSED_TESTS.items():
                if generated_test not in by_test:
                    raise RuntimeError(
                        f"{generated_test} is required by focused test {uvm_test}"
                    )
                elf = by_test[generated_test]
                tohost = tohost_address(elf)
                run_name = f"riscv_dv_focus_{uvm_test}"
                run(
                    [
                        "make",
                        "-f",
                        str(MAKEFILE),
                        "system-run",
                        f"IMAGE_PREFIX={elf.with_suffix('')}",
                        f"TOHOST={tohost:08x}",
                        f"RUN_NAME={run_name}",
                        f"UVM_TEST={uvm_test}",
                        f"SIM_TIMEOUT={args.rtl_timeout}s",
                    ],
                    log,
                    env=host_env,
                    timeout=args.rtl_timeout + 30,
                )
                coverage_vdbs.append(
                    ROOT / "build/verif/uvm/system/runs" / run_name / "test.vdb"
                )
                focus_log = (
                    ROOT
                    / "build/verif/uvm/system/runs"
                    / run_name
                    / "run.log"
                )
                validate_system_log(focus_log)
                manifest["focused_tests"].append(
                    {
                        "uvm_test": uvm_test,
                        "generated_test": generated_test,
                        "rtl_log": str(focus_log),
                    }
                )

        coverage_report = output / "coverage/system"
        if coverage_report.exists():
            shutil.rmtree(coverage_report)
        coverage_report.parent.mkdir(parents=True, exist_ok=True)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-dir",
                str(ROOT / "build/verif/uvm/system/compile.vdb"),
                *map(str, coverage_vdbs),
                "-report",
                str(coverage_report),
                "-format",
                "text",
            ],
            log,
            env=host_env,
        )
        core_coverage_report = output / "coverage/core"
        if core_coverage_report.exists():
            shutil.rmtree(core_coverage_report)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-dir",
                str(ROOT / "build/verif/uvm/system/compile.vdb"),
                *map(str, coverage_vdbs),
                "-hier",
                str(CORE_HIER),
                "-report",
                str(core_coverage_report),
                "-format",
                "text",
            ],
            log,
            env=host_env,
        )
        functional_core_report = output / "coverage/core_functional_raw"
        if functional_core_report.exists():
            shutil.rmtree(functional_core_report)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-dir",
                str(ROOT / "build/verif/uvm/system/compile.vdb"),
                *map(str, coverage_vdbs),
                "-hier",
                str(CORE_FUNCTIONAL_HIER),
                "-report",
                str(functional_core_report),
                "-format",
                "text",
            ],
            log,
            env=host_env,
        )
        run(
            [
                sys.executable,
                str(LINE_EXCLUSION_TOOL),
                "--policy",
                str(CORE_LINE_EXCLUSION_POLICY),
                "--validate-elfile",
                str(CORE_LINE_EXCLUSION_FILE),
            ],
            log,
            env=host_env,
        )
        adjusted_core_report = output / "coverage/core_functional_adjusted"
        if adjusted_core_report.exists():
            shutil.rmtree(adjusted_core_report)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-dir",
                str(ROOT / "build/verif/uvm/system/compile.vdb"),
                *map(str, coverage_vdbs),
                "-hier",
                str(CORE_FUNCTIONAL_HIER),
                "-elfile",
                str(CORE_LINE_EXCLUSION_FILE),
                "-excl_strict",
                "-report",
                str(adjusted_core_report),
                "-format",
                "text",
            ],
            log,
            env=host_env,
        )
        run(
            [
                sys.executable,
                str(COVERAGE_CHECK),
                "--dashboard",
                str(coverage_report / "dashboard.txt"),
                "--metric",
                "group",
                "--minimum",
                str(args.minimum_coverage),
            ],
            log,
            env=host_env,
        )
        run(
            [
                sys.executable,
                str(COVERAGE_CHECK),
                "--dashboard",
                str(adjusted_core_report / "dashboard.txt"),
                "--metric",
                "line",
                "--minimum",
                str(args.minimum_core_line_coverage),
            ],
            log,
            env=host_env,
        )
        manifest["coverage"] = {
            "system_raw_dashboard": str(
                coverage_report / "dashboard.txt"
            ),
            "core_with_probes_raw_dashboard": str(
                core_coverage_report / "dashboard.txt"
            ),
            "functional_core_raw_dashboard": str(
                functional_core_report / "dashboard.txt"
            ),
            "functional_core_adjusted_dashboard": str(
                adjusted_core_report / "dashboard.txt"
            ),
            "functional_core_hierarchy": str(CORE_FUNCTIONAL_HIER),
            "line_exclusion_policy": str(CORE_LINE_EXCLUSION_POLICY),
            "line_exclusion_file": str(CORE_LINE_EXCLUSION_FILE),
            "minimum_functional_group": args.minimum_coverage,
            "minimum_adjusted_core_line": (
                args.minimum_core_line_coverage
            ),
        }
        # Retain the original top-level keys for consumers written before the
        # raw/adjusted VCS coverage split was introduced.
        manifest["coverage_dashboard"] = str(
            coverage_report / "dashboard.txt"
        )
        manifest["core_coverage_dashboard"] = str(
            core_coverage_report / "dashboard.txt"
        )
        manifest["coverage_vdbs"] = [str(path) for path in coverage_vdbs]

    manifest_path = output / "manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n"
    )
    print(f"PASS: manifest {manifest_path}")
    print(f"PASS: orchestration log {orchestration_log}")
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
    except subprocess.TimeoutExpired as error:
        print(f"FAIL: command timed out: {' '.join(error.cmd)}", file=sys.stderr)
        raise SystemExit(124)
    except (FileNotFoundError, RuntimeError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
