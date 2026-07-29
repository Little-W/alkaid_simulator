#!/usr/bin/env python3
"""Run the Alkaid riscv-dv regression on the host Verilator model.

The riscv-dv generator, GCC/binutils, Spike, Verilator RTL model and all
result checking run from the host.  The generator may use the repository's
VCS passthrough configuration, but the generated architectural tests are
executed by the Verilator model built through the top-level Makefile.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from typing import IO, Callable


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
VERILATOR_COVERAGE = shutil.which("verilator_coverage")
MAKEFILE = ROOT / "Makefile"
MODEL_BUILD = ROOT / "build/riscv_dv_verilator"
UVM_MODEL_BUILD = ROOT / "build/riscv_dv_uvm"
SUITE = ROOT / "deps/tools/alkaid_coverage_suite.json"
CORE_LINE_EXCLUSIONS = (
    VERIF / "coverage/verilator_core_line_exclusions.json"
)
SUITE_CONFIG = json.loads(SUITE.read_text())
DEFAULT_TESTS = ",".join(SUITE_CONFIG["riscv_dv_tests"])
FOCUSED_TESTS = SUITE_CONFIG["focused_tests"]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
    )
    parser.add_argument(
        "--uvm",
        action="store_true",
        help="run the repository UVM environment on the host Verilator build",
    )
    parser.add_argument("--test", default=DEFAULT_TESTS)
    parser.add_argument("--iterations", type=int, default=1)
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument(
        "--resume",
        action="store_true",
        help="reuse generated and compiled ELF files under --output",
    )
    parser.add_argument("--rtl-timeout", type=int, default=180)
    parser.add_argument(
        "--minimum-core-line-coverage",
        type=float,
        default=98.0,
        help=(
            "audited Verilator core-RTL line coverage gate "
            "(default: 98)"
        ),
    )
    parser.add_argument(
        "--core-line-exclusions",
        type=Path,
        default=CORE_LINE_EXCLUSIONS,
        help=(
            "strict, source-hash-pinned exclusions used only for the "
            "adjusted core line metric"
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


def validate_verilator_log(path: Path, *, expect_uvm: bool = False) -> None:
    text = path.read_text(errors="replace")
    failures: list[str] = []
    if "RISCV_DV_TOHOST PASS" not in text:
        failures.append("missing RISCV_DV_TOHOST PASS")
    if "RISCV_DV_TOHOST FAIL" in text:
        failures.append("tohost reported failure")
    if "PC stuck detection" in text:
        failures.append("PC stuck detector fired")
    if expect_uvm:
        for severity in ("UVM_ERROR", "UVM_FATAL"):
            matches = re.findall(rf"{severity}\s*:\s*(\d+)", text)
            if not matches:
                failures.append(f"missing {severity} summary")
            elif int(matches[-1]) != 0:
                failures.append(f"{severity}={matches[-1]}")
    if failures:
        raise RuntimeError(f"{path}: " + ", ".join(failures))


def lcov_export_stats(
    info: Path,
    source_filter: Callable[[str], bool],
) -> dict[str, float | int]:
    """Summarize the LCOV interchange export.

    Verilator maps several native coverage-point types into LCOV DA/BRDA
    records.  These values are useful for source annotation, but they are not
    the authoritative native line/branch metrics used by the coverage gate.
    """
    lines_total = 0
    lines_hit = 0
    branches_total = 0
    branches_hit = 0
    include_source = False

    for raw_line in info.read_text(errors="replace").splitlines():
        if raw_line.startswith("SF:"):
            include_source = source_filter(raw_line[3:])
        elif include_source and raw_line.startswith("DA:"):
            fields = raw_line[3:].split(",")
            lines_total += 1
            if len(fields) >= 2 and int(fields[1]) > 0:
                lines_hit += 1
        elif include_source and raw_line.startswith("BRDA:"):
            fields = raw_line[5:].split(",")
            branches_total += 1
            if len(fields) >= 4 and fields[3] != "-" and int(fields[3]) > 0:
                branches_hit += 1

    def percent(hit: int, total: int) -> float:
        return 100.0 if total == 0 else 100.0 * hit / total

    return {
        "da_hit": lines_hit,
        "da_total": lines_total,
        "da_percent": percent(lines_hit, lines_total),
        "brda_hit": branches_hit,
        "brda_total": branches_total,
        "brda_percent": percent(branches_hit, branches_total),
    }


def verilator_native_coverage_stats(
    data: Path,
    source_filter: Callable[[str], bool],
    hierarchy_filter: Callable[[str], bool] = lambda _: True,
) -> dict[str, dict[str, float | int]]:
    """Summarize native Verilator coverage points by their ``t`` attribute.

    The SystemC::Coverage text format stores each point as a ``C`` record.
    Attributes are separated by SOH (0x01), keys and values by STX (0x02),
    and the execution count follows the final quote.  Parsing the native
    format preserves the distinction between line, branch, expression and
    toggle points that is lost in the LCOV interchange export.
    """

    totals: dict[str, int] = {}
    hits: dict[str, int] = {}

    for line_number, raw_line in enumerate(
        data.read_text(errors="replace").splitlines(),
        start=1,
    ):
        if not raw_line.startswith("C '"):
            continue
        try:
            attributes_text, count_text = raw_line[3:].rsplit("' ", 1)
            count = int(count_text)
        except (ValueError, TypeError) as error:
            raise RuntimeError(
                f"{data}:{line_number}: malformed Verilator coverage record"
            ) from error

        attributes: dict[str, str] = {}
        for field in attributes_text.split("\x01"):
            if "\x02" not in field:
                continue
            key, value = field.split("\x02", 1)
            attributes[key] = value

        source = attributes.get("f")
        point_type = attributes.get("t")
        if source is None or point_type is None:
            raise RuntimeError(
                f"{data}:{line_number}: coverage record has no source/type"
            )
        hierarchy = attributes.get("h", "")
        if not source_filter(source) or not hierarchy_filter(hierarchy):
            continue
        totals[point_type] = totals.get(point_type, 0) + 1
        if count > 0:
            hits[point_type] = hits.get(point_type, 0) + 1

    summary: dict[str, dict[str, float | int]] = {}
    for point_type in sorted(totals):
        total = totals[point_type]
        hit = hits.get(point_type, 0)
        summary[point_type] = {
            "hit": hit,
            "total": total,
            "percent": 100.0 if total == 0 else 100.0 * hit / total,
        }
    return summary


def audited_core_line_coverage(
    data: Path,
    exclusions_path: Path,
) -> dict[str, object]:
    """Apply strict line-only exclusions while preserving the raw database.

    Every exclusion is pinned to the complete RTL source hash, must resolve to
    at least one native line point, and must match only uncovered points.  A
    covered, stale or duplicate exclusion is an error and forces re-audit.
    """

    config = json.loads(exclusions_path.read_text())
    if config.get("schema") != "alkaid-verilator-core-line-exclusions-v1":
        raise RuntimeError(
            f"unsupported Verilator exclusion schema: {exclusions_path}"
        )
    scope = config.get("scope")
    if not isinstance(scope, dict) or scope.get("metric") != "line":
        raise RuntimeError(
            f"{exclusions_path}: exclusions must be scoped to line coverage"
        )
    source_contains = str(scope.get("source_contains", ""))
    hierarchy_contains = str(scope.get("hierarchy_contains", ""))
    strict = config.get("strict") is True
    if not strict:
        raise RuntimeError(
            f"{exclusions_path}: strict mode must be enabled"
        )

    rules = config.get("rules")
    if not isinstance(rules, list) or not rules:
        raise RuntimeError(f"{exclusions_path}: no exclusion rules")

    exclusion_by_key: dict[
        tuple[str, int, str],
        dict[str, object],
    ] = {}
    audited_files: dict[str, str] = {}
    for rule in rules:
        if not isinstance(rule, dict):
            raise RuntimeError(f"{exclusions_path}: malformed exclusion rule")
        rule_id = rule.get("id")
        relative_file = rule.get("file")
        expected_hash = rule.get("file_sha256")
        lines = rule.get("lines")
        point_kinds = rule.get("point_kinds", {})
        if (
            not isinstance(rule_id, str)
            or not isinstance(relative_file, str)
            or not isinstance(expected_hash, str)
            or not isinstance(lines, list)
            or not lines
            or not isinstance(point_kinds, dict)
        ):
            raise RuntimeError(
                f"{exclusions_path}: incomplete exclusion rule {rule!r}"
            )
        source_path = ROOT / relative_file
        if not source_path.is_file():
            raise RuntimeError(
                f"{exclusions_path}: excluded RTL file is missing: "
                f"{relative_file}"
            )
        actual_hash = hashlib.sha256(source_path.read_bytes()).hexdigest()
        if actual_hash != expected_hash:
            raise RuntimeError(
                f"{exclusions_path}: source hash changed for {relative_file}; "
                "re-audit its exclusions"
            )
        prior_hash = audited_files.setdefault(relative_file, expected_hash)
        if prior_hash != expected_hash:
            raise RuntimeError(
                f"{exclusions_path}: inconsistent hashes for {relative_file}"
            )
        for line in lines:
            if not isinstance(line, int) or line <= 0:
                raise RuntimeError(
                    f"{exclusions_path}: invalid line in rule {rule_id}"
                )
            configured_kinds = point_kinds.get(str(line), ["*"])
            if (
                not isinstance(configured_kinds, list)
                or not configured_kinds
                or not all(
                    isinstance(kind, str) and kind
                    for kind in configured_kinds
                )
            ):
                raise RuntimeError(
                    f"{exclusions_path}: invalid point_kinds for "
                    f"{relative_file}:{line}"
                )
            for kind in configured_kinds:
                key = (relative_file, line, kind)
                if key in exclusion_by_key:
                    raise RuntimeError(
                        f"{exclusions_path}: duplicate exclusion for "
                        f"{relative_file}:{line}:{kind}"
                    )
                exclusion_by_key[key] = rule

    raw_total = 0
    raw_hit = 0
    excluded_points = 0
    matched_keys: set[tuple[str, int, str]] = set()
    uncovered_after_exclusions: list[dict[str, object]] = []
    applied: dict[str, dict[str, object]] = {}

    for line_number, raw_line in enumerate(
        data.read_text(errors="replace").splitlines(),
        start=1,
    ):
        if not raw_line.startswith("C '"):
            continue
        try:
            attributes_text, count_text = raw_line[3:].rsplit("' ", 1)
            count = int(count_text)
        except ValueError as error:
            raise RuntimeError(
                f"{data}:{line_number}: malformed Verilator coverage record"
            ) from error
        attributes: dict[str, str] = {}
        for field in attributes_text.split("\x01"):
            if "\x02" in field:
                key, value = field.split("\x02", 1)
                attributes[key] = value
        source = attributes.get("f", "")
        hierarchy = attributes.get("h", "")
        if (
            attributes.get("t") != "line"
            or source_contains not in source
            or hierarchy_contains not in hierarchy
        ):
            continue
        raw_total += 1
        if count > 0:
            raw_hit += 1

        relative_source: str | None = None
        for candidate in audited_files:
            if source.endswith(candidate):
                relative_source = candidate
                break
        source_line = int(attributes.get("l", "0"))
        point_kind = attributes.get("o", "")
        exclusion_key: tuple[str, int, str] | None = None
        rule: dict[str, object] | None = None
        if relative_source is not None:
            exact_key = (relative_source, source_line, point_kind)
            wildcard_key = (relative_source, source_line, "*")
            if exact_key in exclusion_by_key:
                exclusion_key = exact_key
                rule = exclusion_by_key[exact_key]
            elif wildcard_key in exclusion_by_key:
                exclusion_key = wildcard_key
                rule = exclusion_by_key[wildcard_key]
        if rule is not None:
            if count > 0:
                raise RuntimeError(
                    f"{exclusions_path}: strict exclusion "
                    f"{relative_source}:{source_line} is now covered; "
                    "remove or re-audit it"
                )
            matched_keys.add(exclusion_key)
            excluded_points += 1
            rule_id = str(rule["id"])
            record = applied.setdefault(
                rule_id,
                {
                    "id": rule_id,
                    "file": rule["file"],
                    "lines": [],
                    "points": [],
                    "category": rule.get("category", ""),
                    "reason": rule.get("reason", ""),
                    "excluded_points": 0,
                },
            )
            record["excluded_points"] = (
                int(record["excluded_points"]) + 1
            )
            record_lines = record["lines"]
            assert isinstance(record_lines, list)
            if source_line not in record_lines:
                record_lines.append(source_line)
            record_points = record["points"]
            assert isinstance(record_points, list)
            point = {"line": source_line, "kind": point_kind}
            if point not in record_points:
                record_points.append(point)
        elif count == 0:
            uncovered_after_exclusions.append(
                {
                    "source": source,
                    "line": source_line,
                    "kind": attributes.get("o", ""),
                    "hierarchy": hierarchy,
                }
            )

    missing_keys = sorted(set(exclusion_by_key) - matched_keys)
    if missing_keys:
        formatted = ", ".join(
            f"{source}:{line}:{kind}"
            for source, line, kind in missing_keys
        )
        raise RuntimeError(
            f"{exclusions_path}: stale exclusions matched no native point: "
            f"{formatted}"
        )
    adjusted_total = raw_total - excluded_points
    adjusted_percent = (
        100.0
        if adjusted_total == 0
        else 100.0 * raw_hit / adjusted_total
    )
    return {
        "metric": "line",
        "scope": "core RTL instances under .u_core",
        "policy": (
            "raw native Verilator points minus strict source-hash-pinned "
            "uncovered exclusions; raw coverage.dat is unchanged"
        ),
        "exclusions": str(exclusions_path),
        "raw": {
            "hit": raw_hit,
            "total": raw_total,
            "percent": (
                100.0 if raw_total == 0 else 100.0 * raw_hit / raw_total
            ),
        },
        "adjusted": {
            "hit": raw_hit,
            "total": adjusted_total,
            "percent": adjusted_percent,
        },
        "excluded_points": excluded_points,
        "applied_rules": sorted(applied.values(), key=lambda item: item["id"]),
        "uncovered_after_exclusions": uncovered_after_exclusions,
    }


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
        MAKEFILE,
    ]
    missing = [str(path) for path in required if not path.exists()]
    if VERILATOR_COVERAGE is None:
        missing.append("verilator_coverage")
    if missing:
        raise FileNotFoundError(
            "missing Verilator regression prerequisites:\n"
            + "\n".join(missing)
        )


def main() -> int:
    args = parse_args()
    require_tools()
    backend = "uvm-verilator" if args.uvm else "verilator"
    default_output = ROOT / (
        "build/riscv_dv/uvm_regression"
        if args.uvm
        else "build/riscv_dv/verilator_regression"
    )
    output = (args.output or default_output).resolve()
    model_build = UVM_MODEL_BUILD if args.uvm else MODEL_BUILD
    compile_target = (
        "alkaid_uvm_compile" if args.uvm else "riscv_dv_verilator_compile"
    )
    run_target = "alkaid_uvm_run" if args.uvm else "riscv_dv_verilator_run"
    output.mkdir(parents=True, exist_ok=True)
    log_dir = ROOT / "build/logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    orchestration_log = (
        log_dir / f"riscv_dv_{backend}_seed_{args.seed}.txt"
    )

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

    test_records: list[dict[str, str]] = []
    manifest: dict[str, object] = {
        "backend": backend,
        "coverage_backend": {
            "collector": "verilator",
            "database_format": "coverage.dat",
            "reporter": "verilator_coverage",
            "interchange_format": "lcov",
            "gate_source": "native coverage.dat point type",
        },
        "host_orchestration": True,
        "seed": args.seed,
        "seed_mode": "seed" if args.iterations == 1 else "start_seed",
        "iterations": args.iterations,
        "test_selection": args.test,
        "riscv_dv_commit": git_head(RISCV_DV),
        "spike_commit": git_head(VERIF / "vendor/riscv-isa-sim"),
        "tests": test_records,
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
                + ["--steps", "gcc_compile", "--noclean"],
                log,
                env=host_env,
            )

        run(
            ["make", "-f", str(MAKEFILE), compile_target],
            log,
            env=host_env,
            timeout=900,
        )

        assembly_dir = output / "asm_test"
        selected_tests = (
            None
            if args.test == "all"
            else {name.strip() for name in args.test.split(",") if name.strip()}
        )
        elfs: list[Path] = []
        for candidate in sorted(assembly_dir.glob("alkaid_*.o")):
            match = re.match(r"(.+)_([0-9]+)$", candidate.stem)
            if match and (
                selected_tests is None or match.group(1) in selected_tests
            ):
                elfs.append(candidate)
        if not elfs:
            raise RuntimeError(f"no generated ELF files found under {assembly_dir}")

        diff_dir = output / "diff"
        diff_dir.mkdir(parents=True, exist_ok=True)
        for stale_report in diff_dir.glob("*.txt"):
            stale_report.unlink()

        coverage_files: list[Path] = []
        by_test: dict[str, Path] = {}
        for elf in elfs:
            name = elf.stem
            match = re.match(r"(.+)_([0-9]+)$", name)
            if not match:
                raise RuntimeError(f"unexpected generated ELF name: {elf.name}")
            by_test.setdefault(match.group(1), elf)
            verilog = elf.with_suffix(".verilog")
            run(
                [str(OBJCOPY), "-O", "verilog", str(elf), str(verilog)],
                log,
                env=host_env,
            )
            run(
                [sys.executable, str(SPLIT_MEMORY), "--force", str(verilog)],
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

            run_name = f"riscv_dv_{name}"
            run(
                [
                    "make",
                    "-f",
                    str(MAKEFILE),
                    run_target,
                    f"RISCV_DV_IMAGE={elf.with_suffix('')}",
                    f"RISCV_DV_TOHOST={tohost:08x}",
                    f"RISCV_DV_RUN_NAME={run_name}",
                    f"RISCV_DV_TIMEOUT={args.rtl_timeout}s",
                    *(
                        ["ALKAID_UVM_TEST=alkaid_core_system_test"]
                        if args.uvm
                        else []
                    ),
                ],
                log,
                env=host_env,
                timeout=args.rtl_timeout + 900,
            )
            run_dir = model_build / "runs" / run_name
            rtl_log = run_dir / "run.log"
            validate_verilator_log(rtl_log, expect_uvm=args.uvm)

            diff_report = diff_dir / f"{name}.txt"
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
            coverage_file = run_dir / "coverage.dat"
            if not coverage_file.exists():
                raise RuntimeError(
                    f"Verilator coverage data was not written: {coverage_file}"
                )
            coverage_files.append(coverage_file)
            test_records.append(
                {
                    "name": name,
                    "elf": str(elf),
                    "tohost": f"0x{tohost:08x}",
                    "spike_log": str(spike_log),
                    "rtl_log": str(rtl_log),
                    "diff_report": str(diff_report),
                    "coverage_data": str(coverage_file),
                }
            )

        if args.uvm and set(FOCUSED_TESTS.values()).issubset(by_test):
            focused_records = manifest["focused_tests"]
            assert isinstance(focused_records, list)
            for test_class, generated_test in FOCUSED_TESTS.items():
                elf = by_test[generated_test]
                tohost = tohost_address(elf)
                run_name = f"riscv_dv_focus_{test_class}"
                run(
                    [
                        "make",
                        "-f",
                        str(MAKEFILE),
                        run_target,
                        f"RISCV_DV_IMAGE={elf.with_suffix('')}",
                        f"RISCV_DV_TOHOST={tohost:08x}",
                        f"RISCV_DV_RUN_NAME={run_name}",
                        f"RISCV_DV_TIMEOUT={args.rtl_timeout}s",
                        f"ALKAID_UVM_TEST={test_class}",
                    ],
                    log,
                    env=host_env,
                    timeout=args.rtl_timeout + 900,
                )
                run_dir = model_build / "runs" / run_name
                rtl_log = run_dir / "run.log"
                validate_verilator_log(rtl_log, expect_uvm=True)
                coverage_file = run_dir / "coverage.dat"
                if not coverage_file.exists():
                    raise RuntimeError(
                        "Verilator coverage data was not written: "
                        f"{coverage_file}"
                    )
                coverage_files.append(coverage_file)
                focused_records.append(
                    {
                        "test_class": test_class,
                        "generated_test": generated_test,
                        "rtl_log": str(rtl_log),
                        "coverage_data": str(coverage_file),
                    }
                )

        coverage_dir = output / "coverage"
        if coverage_dir.exists():
            shutil.rmtree(coverage_dir)
        coverage_dir.mkdir(parents=True)
        merged_data = coverage_dir / "merged.dat"
        merged_info = coverage_dir / "merged.info"
        run(
            [
                str(VERILATOR_COVERAGE),
                "--write",
                str(merged_data),
                *map(str, coverage_files),
            ],
            log,
            env=host_env,
        )
        run(
            [
                str(VERILATOR_COVERAGE),
                "--write-info",
                str(merged_info),
                str(merged_data),
            ],
            log,
            env=host_env,
        )
        run(
            [
                str(VERILATOR_COVERAGE),
                "--annotate",
                str(coverage_dir / "annotated"),
                str(merged_data),
            ],
            log,
            env=host_env,
        )

        all_native_stats = verilator_native_coverage_stats(
            merged_data,
            lambda source: "/rtl/" in source,
        )
        core_native_stats = verilator_native_coverage_stats(
            merged_data,
            lambda source: "/rtl/" in source,
            lambda hierarchy: ".u_core" in hierarchy,
        )
        all_lcov_stats = lcov_export_stats(
            merged_info,
            lambda source: "/rtl/" in source,
        )
        core_lcov_stats = lcov_export_stats(
            merged_info,
            lambda source: "/rtl/core/" in source,
        )
        coverage_summary = {
            "semantics": {
                "authoritative": (
                    "native coverage.dat points grouped by Verilator t "
                    "attribute; core scope is selected by .u_core hierarchy"
                ),
                "lcov": (
                    "interchange/annotation only; DA and BRDA can combine "
                    "multiple native point types, and core selection is only "
                    "a source-directory approximation"
                ),
            },
            "all_rtl": {
                "native": all_native_stats,
                "lcov_export": all_lcov_stats,
            },
            "core_rtl": {
                "native": core_native_stats,
                "lcov_export": core_lcov_stats,
            },
        }
        exclusions_path = args.core_line_exclusions.resolve()
        if not exclusions_path.is_file():
            raise FileNotFoundError(
                f"Verilator core line exclusions not found: "
                f"{exclusions_path}"
            )
        line_signoff = audited_core_line_coverage(
            merged_data,
            exclusions_path,
        )
        exclusion_report = coverage_dir / "core_line_exclusion_report.json"
        exclusion_report.write_text(
            json.dumps(line_signoff, indent=2, ensure_ascii=False) + "\n"
        )
        coverage_summary["core_rtl"]["line_signoff"] = line_signoff
        summary_path = coverage_dir / "summary.json"
        summary_path.write_text(
            json.dumps(coverage_summary, indent=2) + "\n"
        )
        adjusted_line = line_signoff["adjusted"]
        if not isinstance(adjusted_line, dict):
            raise RuntimeError(
                "Verilator adjusted core line coverage is malformed"
            )
        if (
            float(adjusted_line["percent"])
            < args.minimum_core_line_coverage
        ):
            raise RuntimeError(
                "Verilator audited core RTL line coverage "
                f"{adjusted_line['percent']:.2f}% is below "
                f"{args.minimum_core_line_coverage:.2f}%"
            )
        manifest["coverage"] = {
            "merged_data": str(merged_data),
            "lcov_info": str(merged_info),
            "summary": str(summary_path),
            "core_line_exclusion_report": str(exclusion_report),
            **coverage_summary,
        }

    manifest_path = output / "manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n"
    )
    print(
        f"PASS: {len(test_records)} {backend}/Spike differential tests"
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
