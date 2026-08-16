#!/usr/bin/env python3
"""在主机上调度 riscv-dv 随机指令生成、Spike 参考模型和 Alkaid 系统回归。

Python、随机指令生成器、编译工具、Spike 参考模型和构建程序在主机执行。VCS 通过已经安装的主机入口调用，每个仿真可执行程序只能通过 verif/scripts/run_simv.sh 启动。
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
from typing import IO


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
RANDOM_GENERATOR = VERIF / "scripts/random_instruction_generator.py"
RANDOM_CONFIG = VERIF / "tb_conf/random_programs.json"
PROGRAM_RUNTIME = VERIF / "programs/program_runtime.S"
PROGRAM_LINKER = VERIF / "riscv_dv/link.ld"
GCC_WRAPPER = VERIF / "scripts/riscv_gcc_wrapper.py"
TOOLCHAIN = ROOT / "deps/software-level/bin/gcc_open/bin"
OBJCOPY = TOOLCHAIN / "riscv64-unknown-elf-objcopy"
NM = TOOLCHAIN / "riscv64-unknown-elf-nm"
SPIKE = VERIF / "tools/spike/bin/spike"
SPLIT_MEMORY = ROOT / "deps/tools/split_memory.py"
COMPARE = ROOT / "deps/tools/compare_spike_signature.py"
COVERAGE_CHECK = VERIF / "scripts/check_urg_coverage.py"
RUN_URG = VERIF / "scripts/run_urg.sh"
SYSTEM_RUNNER = VERIF / "scripts/system_case_runner.py"
CORE_HIER = VERIF / "coverage/core.cm_hier"
CORE_FUNCTIONAL_HIER = VERIF / "coverage/core_functional.cm_hier"
SUITE = ROOT / "deps/tools/alkaid_coverage_suite.json"
SUITE_CONFIG = json.loads(SUITE.read_text())
DEFAULT_TESTS = ",".join(SUITE_CONFIG["riscv_dv_tests"])
FOCUSED_TESTS = SUITE_CONFIG["focused_tests"]
TASK_PREFIX_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.\-/]*$")
ACTIVE_REGRESSION_TASK_ID = ""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
        help="regression output; defaults to <build-root>/riscv_dv/regression",
    )
    parser.add_argument(
        "--build-root",
        type=Path,
        default=ROOT / "build/verif",
        help="isolated verification build root for one pipeline profile",
    )
    parser.add_argument(
        "--pipeline-stages",
        type=int,
        choices=(3, 4, 5),
        default=5,
        help="Alkaid pipeline profile to elaborate (3, 4 or 5)",
    )
    parser.add_argument(
        "--test",
        default=DEFAULT_TESTS,
        help=(
            "comma-separated riscv-dv program identifiers; the default is the "
            "complete implemented-ISA suite"
        ),
    )
    parser.add_argument(
        "--focused-test",
        action="append",
        default=[],
        help=(
            "focused system check name; repeat or use comma-separated names. "
            "The selected --test set must include each focused test's "
            "generated-program prerequisite."
        ),
    )
    parser.add_argument(
        "--iterations",
        type=int,
        default=0,
        help="override iterations per selected test; zero uses the configuration value",
    )
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument(
        "--resume",
        action="store_true",
        help="reuse already generated and compiled ELF files in --output",
    )
    parser.add_argument(
        "--system-precompiled",
        action="store_true",
        help=(
            "reuse the system simulator prepared by the parent Make target; "
            "avoids concurrent writers when suites share one profile build root"
        ),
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
        help="minimum system functional group coverage (default: 99)",
    )
    parser.add_argument(
        "--minimum-core-line-coverage",
        type=float,
        default=0.0,
        help=(
            "optional minimum raw VCS/URG functional-core line coverage; "
            "zero disables the gate (default: 0)"
        ),
    )
    parser.add_argument(
        "--run-name-prefix",
        default="",
        help=(
            "optional alphanumeric/underscore prefix for system-run names; "
            "use this for independent random-program rounds"
        ),
    )
    parser.add_argument(
        "--task-prefix",
        default="",
        help=(
            "optional regression task prefix, for example p3; completed "
            "comparison and focused tests emit REGRESSION_TASK_* events"
        ),
    )
    return parser.parse_args()


def normalized_task_prefix(value: str) -> str:
    prefix = value.strip().strip("/")
    if not prefix:
        return ""
    if not TASK_PREFIX_RE.fullmatch(prefix):
        raise RuntimeError(
            "--task-prefix may contain only letters, digits, dot, underscore, "
            "dash and slash"
        )
    return prefix


def regression_passed_tasks() -> frozenset[str]:
    path_text = os.environ.get("REGRESSION_RESUME_STATE", "").strip()
    if not path_text:
        return frozenset()
    try:
        contents = json.loads(Path(path_text).read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return frozenset()
    passed = contents.get("passed_tasks") if isinstance(contents, dict) else None
    if not isinstance(passed, list):
        return frozenset()
    return frozenset(item for item in passed if isinstance(item, str))


def selected_focused_tests(
    requested_values: list[str], pipeline_stages: int
) -> tuple[dict[str, str], bool]:
    """选择聚焦系统测试，并在没有明确选择时保留默认集合。"""

    active = dict(FOCUSED_TESTS)
    requested = [
        name.strip()
        for value in requested_values
        for name in value.split(",")
        if name.strip()
    ]
    if not requested:
        return active, False
    if len(set(requested)) != len(requested):
        raise RuntimeError("--focused-test contains duplicate names")
    unavailable = [name for name in requested if name not in active]
    if unavailable:
        raise RuntimeError(
            "--focused-test is unavailable for this pipeline profile: "
            + ", ".join(unavailable)
        )
    return {name: active[name] for name in requested}, True


def regression_task_id(prefix: str, category: str, name: str) -> str:
    return f"{prefix}/{category}/{name}" if prefix else ""


def emit_regression_task(task_id: str, status: str) -> None:
    if task_id:
        print(f"REGRESSION_TASK_{status}: {task_id}", flush=True)


def begin_regression_task(prefix: str, category: str, name: str) -> str:
    """将一个仿真独立任务标记为运行中，直至取得通过或失败结果。"""

    global ACTIVE_REGRESSION_TASK_ID
    task_id = regression_task_id(prefix, category, name)
    ACTIVE_REGRESSION_TASK_ID = task_id
    emit_regression_task(task_id, "RUN")
    return task_id


def finish_regression_task(task_id: str, status: str = "PASS") -> None:
    global ACTIVE_REGRESSION_TASK_ID
    emit_regression_task(task_id, status)
    if ACTIVE_REGRESSION_TASK_ID == task_id:
        ACTIVE_REGRESSION_TASK_ID = ""


def fail_active_regression_task() -> None:
    global ACTIVE_REGRESSION_TASK_ID
    if ACTIVE_REGRESSION_TASK_ID:
        emit_regression_task(ACTIVE_REGRESSION_TASK_ID, "FAIL")
        ACTIVE_REGRESSION_TASK_ID = ""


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


def source_digest(paths: list[Path]) -> str:
    """计算随机程序生成与编译输入文件的摘要。"""

    digest = hashlib.sha256()
    for source in paths:
        digest.update(str(source.resolve().relative_to(ROOT)).encode("utf-8"))
        digest.update(b"\0")
        digest.update(source.read_bytes())
        digest.update(b"\0")
    return digest.hexdigest()


def compile_random_program(
    source: Path,
    elf: Path,
    log: IO[str],
    *,
    architecture: str,
    abi: str,
) -> None:
    """将一份随机汇编程序编译为整核仿真和 Spike 共用的 ELF。"""

    run(
        [
            str(GCC_WRAPPER),
            f"-march={architecture}",
            f"-mabi={abi}",
            "-nostdlib",
            "-nostartfiles",
            "-static",
            "-mcmodel=medany",
            "-fno-pic",
            "-mno-relax",
            "-msmall-data-limit=0",
            "-ffreestanding",
            "-fno-builtin",
            str(source),
            str(PROGRAM_RUNTIME),
            "-Wl,--gc-sections",
            "-T",
            str(PROGRAM_LINKER),
            "-lgcc",
            "-o",
            str(elf),
        ],
        log,
    )


def test_record(
    configured_tests: dict[str, object], test_name: str
) -> dict[str, object]:
    """返回并检查一个随机指令程序的完整配置。"""

    record = configured_tests.get(test_name)
    if not isinstance(record, dict):
        raise RuntimeError(f"invalid riscv-dv test record: {test_name}")
    required_strings = ("riscv_dv_test", "kind", "feature_set", "arch", "abi")
    for field in required_strings:
        if not isinstance(record.get(field), str) or not record[field]:
            raise RuntimeError(f"{test_name}: missing string field {field}")
    iterations = record.get("iterations")
    if not isinstance(iterations, int) or iterations <= 0:
        raise RuntimeError(f"{test_name}: iterations must be positive")
    if record["feature_set"] not in {"base", "rv32_full", "rv64_full"}:
        raise RuntimeError(f"{test_name}: unsupported feature_set")
    return record


def feature_build_root(build_root: Path, feature_set: str) -> Path:
    """返回指定指令功能配置使用的系统构建目录。"""

    if feature_set == "base":
        return build_root
    return build_root / f"feature_{feature_set}"


def symbol_address(elf: Path, symbol: str) -> int:
    """返回 ELF 中指定符号的地址。"""

    output = subprocess.check_output([str(NM), "-n", str(elf)], text=True)
    for line in output.splitlines():
        fields = line.split()
        if len(fields) >= 3 and fields[-1] == symbol:
            return int(fields[0], 16)
    raise RuntimeError(f"symbol {symbol} not found in {elf}")


def tohost_address(elf: Path) -> int:
    """返回程序完成状态区域的地址。"""

    return symbol_address(elf, "tohost")


def require_tools() -> None:
    required = [
        RANDOM_GENERATOR,
        RANDOM_CONFIG,
        PROGRAM_RUNTIME,
        PROGRAM_LINKER,
        GCC_WRAPPER,
        OBJCOPY,
        NM,
        SPIKE,
        SPLIT_MEMORY,
        COMPARE,
        SUITE,
        CORE_HIER,
        CORE_FUNCTIONAL_HIER,
        SYSTEM_RUNNER,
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
    if "SYSTEM_CHECK_PASS" not in text:
        failures.append("missing SYSTEM_CHECK_PASS")
    if "SYSTEM_CHECK_FAIL" in text:
        failures.append("system self-check failed")
    if failures:
        raise RuntimeError(f"{path}: " + ", ".join(failures))


def main() -> int:
    args = parse_args()
    args.task_prefix = normalized_task_prefix(args.task_prefix)
    passed_tasks = regression_passed_tasks() if args.resume else frozenset()
    require_tools()
    profile_skipped_tests: list[str] = []
    run_name_prefix = args.run_name_prefix.strip()
    if run_name_prefix and not re.fullmatch(r"[A-Za-z0-9_]+", run_name_prefix):
        raise RuntimeError(
            "--run-name-prefix may contain only letters, digits and underscores"
        )

    def system_run_name(base: str) -> str:
        return f"{run_name_prefix}_{base}" if run_name_prefix else base

    build_root = args.build_root.resolve()
    output = (
        args.output.resolve()
        if args.output is not None
        else build_root / "riscv_dv/regression"
    )
    output.mkdir(parents=True, exist_ok=True)
    log_dir = build_root / "logs"
    log_dir.mkdir(parents=True, exist_ok=True)
    orchestration_log = log_dir / f"riscv_dv_seed_{args.seed}.txt"

    host_env = os.environ.copy()
    host_env.update(
        {
            "RISCV_GCC": str(GCC_WRAPPER),
            "RISCV_OBJCOPY": str(OBJCOPY),
            "PIPELINE_STAGES": str(args.pipeline_stages),
            "VERIF_BUILD_ROOT": str(build_root),
        }
    )

    random_source_digest = source_digest(
        [RANDOM_GENERATOR, RANDOM_CONFIG, PROGRAM_RUNTIME, PROGRAM_LINKER]
    )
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
        "pipeline_stages": args.pipeline_stages,
        "build_root": str(build_root),
        "seed_mode": "configured_iterations" if args.iterations == 0 else "override_iterations",
        "iterations_override": args.iterations,
        "test_selection": args.test,
        "focused_test_selection": args.focused_test,
        "profile_skipped_tests": profile_skipped_tests,
        "run_name_prefix": run_name_prefix,
        "regression_task_prefix": args.task_prefix,
        "random_generator": str(RANDOM_GENERATOR),
        "random_source_digest": random_source_digest,
        "spike_commit": git_head(VERIF / "vendor/riscv-isa-sim"),
        "tests": [],
        "focused_tests": [],
    }

    with orchestration_log.open("w") as log:
        assembly_dir = output / "asm_test"
        assembly_dir.mkdir(parents=True, exist_ok=True)
        config = json.loads(RANDOM_CONFIG.read_text(encoding="utf-8"))
        configured_tests = config.get("tests")
        if (
            not isinstance(config, dict)
            or config.get("schema") != "alkaid.random-programs.v2"
            or not isinstance(configured_tests, dict)
            or not configured_tests
        ):
            raise RuntimeError(
                f"invalid random-program configuration: {RANDOM_CONFIG}"
            )
        selected_test_names = (
            list(configured_tests)
            if args.test == "all"
            else [name.strip() for name in args.test.split(",") if name.strip()]
        )
        unknown_tests = sorted(
            set(selected_test_names).difference(configured_tests)
        )
        if unknown_tests:
            raise RuntimeError(
                "unknown riscv-dv program identifiers: " + ", ".join(unknown_tests)
            )
        if args.iterations < 0:
            raise RuntimeError("--iterations cannot be negative")
        selected_records = {
            name: test_record(configured_tests, name)
            for name in selected_test_names
        }
        manifest["test_definitions"] = selected_records
        active_feature_sets = sorted(
            {str(record["feature_set"]) for record in selected_records.values()}
        )
        manifest["system_compile_vdbs"] = [
            str(feature_build_root(build_root, feature_set) / "system/compile.vdb")
            for feature_set in active_feature_sets
        ]
        for test_index, test_name in enumerate(selected_test_names):
            record = selected_records[test_name]
            configured_iterations = int(record["iterations"])
            iterations = args.iterations or configured_iterations
            for iteration in range(iterations):
                program_name = f"{test_name}_{iteration}"
                source = assembly_dir / f"{program_name}.S"
                elf = assembly_dir / f"{program_name}.o"
                task_id = regression_task_id(
                    args.task_prefix, "system/riscv_dv", program_name
                )
                if (
                    args.resume
                    and task_id in passed_tasks
                    and source.is_file()
                    and elf.is_file()
                ):
                    continue
                generated_seed = args.seed + test_index * 1_000_003 + iteration
                run(
                    [
                        sys.executable,
                        str(RANDOM_GENERATOR),
                        "--config",
                        str(RANDOM_CONFIG),
                        "--test",
                        test_name,
                        "--seed",
                        str(generated_seed),
                        "--output",
                        str(source),
                    ],
                    log,
                    env=host_env,
                )
                compile_random_program(
                    source,
                    elf,
                    log,
                    architecture=str(record["arch"]),
                    abi=str(record["abi"]),
                )
        if not args.system_precompiled:
            for feature_set in active_feature_sets:
                run(
                    [
                        sys.executable,
                        str(SYSTEM_RUNNER),
                        "compile",
                        "--build-root",
                        str(feature_build_root(build_root, feature_set)),
                        "--pipeline-stages",
                        str(args.pipeline_stages),
                        "--feature-set",
                        feature_set,
                    ],
                    log,
                    env=host_env,
                )

        selected_tests = (
            None
            if args.test == "all"
            else {name.strip() for name in args.test.split(",") if name.strip()}
        )
        elfs = []
        for candidate in sorted(assembly_dir.glob("*.o")):
            match = re.match(r"(.+)_([0-9]+)$", candidate.stem)
            if match and (
                selected_tests is None or match.group(1) in selected_tests
            ):
                elfs.append(candidate)
        if not elfs:
            raise RuntimeError(f"no generated ELF files found under {assembly_dir}")
        expected_elf_names = {
            f"{name}_{iteration}"
            for name, record in selected_records.items()
            for iteration in range(args.iterations or int(record["iterations"]))
        }
        actual_elf_names = {elf.stem for elf in elfs}
        if actual_elf_names != expected_elf_names:
            raise RuntimeError(
                "riscv-dv ELF inventory mismatch: "
                f"missing={sorted(expected_elf_names - actual_elf_names)} "
                f"extra={sorted(actual_elf_names - expected_elf_names)}"
            )

        # 差分报告目录只保存当前调用生成的结果，续跑默认回归前必须删除先前可选压力测试留下的报告，防止旧报告被误认为当前结果。
        diff_dir = output / "diff"
        diff_dir.mkdir(parents=True, exist_ok=True)
        if not args.resume:
            for stale_report in diff_dir.glob("*.txt"):
                stale_report.unlink()

        by_test: dict[str, Path] = {}
        coverage_vdbs: list[Path] = []
        coverage_vdbs_by_feature: dict[str, list[Path]] = {}
        for elf in elfs:
            name = elf.stem
            match = re.match(r"(.+)_([0-9]+)$", name)
            if not match:
                raise RuntimeError(f"unexpected generated ELF name: {elf.name}")
            test_name = match.group(1)
            record = selected_records[test_name]
            feature_set = str(record["feature_set"])
            test_build_root = feature_build_root(build_root, feature_set)
            by_test.setdefault(test_name, elf)
            task_id = regression_task_id(
                args.task_prefix, "system/riscv_dv", name
            )

            tohost = tohost_address(elf)
            signature = symbol_address(elf, "program_signature")
            spike_dir = output / "spike"
            spike_dir.mkdir(parents=True, exist_ok=True)
            spike_log = spike_dir / f"{name}.log"
            run_name = system_run_name(f"riscv_dv_{name}_system")
            rtl_log = test_build_root / "system/runs" / run_name / "run.log"
            diff_report = output / "diff" / f"{name}.txt"
            vdb = rtl_log.parent / "test.vdb"
            if (
                task_id in passed_tasks
                and spike_log.is_file()
                and rtl_log.is_file()
                and diff_report.is_file()
                and vdb.is_dir()
                and diff_report.read_text(errors="replace").startswith("PASS:")
            ):
                validate_system_log(rtl_log)
                coverage_vdbs.append(vdb)
                coverage_vdbs_by_feature.setdefault(feature_set, []).append(vdb)
                manifest["tests"].append(
                    {
                        "name": name,
                        "program_id": test_name,
                        "riscv_dv_test": record["riscv_dv_test"],
                        "feature_set": feature_set,
                        "architecture": record["arch"],
                        "abi": record["abi"],
                        "run_name": run_name,
                        "elf": str(elf),
                        "tohost": f"0x{tohost:08x}",
                        "signature": f"0x{signature:08x}",
                        "signature_words": 8,
                        "spike_log": str(spike_log),
                        "rtl_log": str(rtl_log),
                        "diff_report": str(diff_report),
                        "resumed": True,
                    }
                )
                continue

            task_id = begin_regression_task(
                args.task_prefix, "system/riscv_dv", name
            )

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

            run(
                [
                    str(SPIKE),
                    f"--isa={record['arch']}",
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

            run(
                [
                    sys.executable,
                    str(SYSTEM_RUNNER),
                    "run",
                    "--precompiled",
                    "--build-root",
                    str(test_build_root),
                    "--pipeline-stages",
                    str(args.pipeline_stages),
                    "--feature-set",
                    feature_set,
                    "--image-prefix",
                    str(elf.with_suffix("")),
                    "--tohost",
                    f"0x{tohost:08x}",
                    "--run-name",
                    run_name,
                    "--focus",
                    "alkaid_core_system_test",
                    "--timeout-seconds",
                    str(args.rtl_timeout),
                    "--debug-arg",
                    "+mem_write_dbg",
                    "--debug-arg",
                    f"+mem_write_start={signature:08x}",
                    "--debug-arg",
                    f"+mem_write_end={signature + 31:08x}",
                ],
                log,
                env=host_env,
                timeout=args.rtl_timeout + 30,
            )
            validate_system_log(rtl_log)
            run(
                [
                    sys.executable,
                    str(COMPARE),
                    "--spike-log",
                    str(spike_log),
                    "--rtl-log",
                    str(rtl_log),
                    "--signature-base",
                    f"0x{signature:08x}",
                    "--signature-words",
                    "8",
                    "--report",
                    str(diff_report),
                ],
                log,
                env=host_env,
            )
            coverage_vdbs.append(vdb)
            coverage_vdbs_by_feature.setdefault(feature_set, []).append(
                vdb
            )
            manifest["tests"].append(
                {
                    "name": name,
                    "program_id": test_name,
                    "riscv_dv_test": record["riscv_dv_test"],
                    "feature_set": feature_set,
                    "architecture": record["arch"],
                    "abi": record["abi"],
                    "run_name": run_name,
                    "elf": str(elf),
                    "tohost": f"0x{tohost:08x}",
                    "signature": f"0x{signature:08x}",
                    "signature_words": 8,
                    "spike_log": str(spike_log),
                    "rtl_log": str(rtl_log),
                    "diff_report": str(diff_report),
                }
            )
            finish_regression_task(task_id)

        active_focused_tests, explicit_focused_selection = selected_focused_tests(
            args.focused_test, args.pipeline_stages
        )
        missing_focused_programs = sorted(
            set(active_focused_tests.values()).difference(by_test)
        )
        if explicit_focused_selection and missing_focused_programs:
            raise RuntimeError(
                "selected --test set does not provide focused-program input: "
                + ", ".join(missing_focused_programs)
            )
        if not missing_focused_programs:
            for focus_name, generated_test in active_focused_tests.items():
                if generated_test not in by_test:
                    raise RuntimeError(
                        f"{generated_test} is required by focused test {focus_name}"
                    )
                elf = by_test[generated_test]
                tohost = tohost_address(elf)
                signature = symbol_address(elf, "program_signature")
                run_name = system_run_name(f"riscv_dv_focus_{focus_name}")
                task_id = regression_task_id(
                    args.task_prefix, "system/focused", focus_name
                )
                focus_log = build_root / "system/runs" / run_name / "run.log"
                focus_vdb = focus_log.parent / "test.vdb"
                if (
                    task_id in passed_tasks
                    and focus_log.is_file()
                    and focus_vdb.is_dir()
                ):
                    validate_system_log(focus_log)
                    coverage_vdbs.append(focus_vdb)
                    coverage_vdbs_by_feature.setdefault("base", []).append(
                        focus_vdb
                    )
                    manifest["focused_tests"].append(
                        {
                            "focus": focus_name,
                            "generated_test": generated_test,
                            "run_name": run_name,
                            "rtl_log": str(focus_log),
                            "resumed": True,
                        }
                    )
                    continue

                task_id = begin_regression_task(
                    args.task_prefix, "system/focused", focus_name
                )
                run(
                    [
                        sys.executable,
                        str(SYSTEM_RUNNER),
                        "run",
                        "--precompiled",
                        "--build-root",
                        str(build_root),
                        "--pipeline-stages",
                        str(args.pipeline_stages),
                        "--image-prefix",
                        str(elf.with_suffix("")),
                        "--tohost",
                        f"0x{tohost:08x}",
                        "--run-name",
                        run_name,
                        "--focus",
                        focus_name,
                        "--timeout-seconds",
                        str(args.rtl_timeout),
                        "--debug-arg",
                        "+mem_write_dbg",
                        "--debug-arg",
                        f"+mem_write_start={signature:08x}",
                        "--debug-arg",
                        f"+mem_write_end={signature + 31:08x}",
                    ],
                    log,
                    env=host_env,
                    timeout=args.rtl_timeout + 30,
                )
                coverage_vdbs.append(focus_vdb)
                coverage_vdbs_by_feature.setdefault("base", []).append(
                    focus_vdb
                )
                validate_system_log(focus_log)
                manifest["focused_tests"].append(
                    {
                        "focus": focus_name,
                        "generated_test": generated_test,
                        "run_name": run_name,
                        "rtl_log": str(focus_log),
                    }
                )
                finish_regression_task(task_id)

        primary_feature_set = (
            "base"
            if "base" in coverage_vdbs_by_feature
            else sorted(coverage_vdbs_by_feature)[0]
        )
        primary_build_root = feature_build_root(build_root, primary_feature_set)
        primary_coverage_vdbs = coverage_vdbs_by_feature[primary_feature_set]
        coverage_report = output / "coverage/system"
        if coverage_report.exists():
            shutil.rmtree(coverage_report)
        coverage_report.parent.mkdir(parents=True, exist_ok=True)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-dir",
                str(primary_build_root / "system/compile.vdb"),
                *map(str, primary_coverage_vdbs),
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
                str(primary_build_root / "system/compile.vdb"),
                *map(str, primary_coverage_vdbs),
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
        obsolete_adjusted_report = output / "coverage/core_functional_adjusted"
        if obsolete_adjusted_report.exists():
            shutil.rmtree(obsolete_adjusted_report)
        functional_core_report = output / "coverage/core_functional_raw"
        if functional_core_report.exists():
            shutil.rmtree(functional_core_report)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-dir",
                str(primary_build_root / "system/compile.vdb"),
                *map(str, primary_coverage_vdbs),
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
                str(COVERAGE_CHECK),
                "--dashboard",
                str(coverage_report / "dashboard.txt"),
                "--metric",
                "group",
                "--minimum",
                str(args.minimum_coverage),
                "--exclude-group",
                "pipeline_cg",
            ],
            log,
            env=host_env,
        )
        run(
            [
                sys.executable,
                str(COVERAGE_CHECK),
                "--dashboard",
                str(functional_core_report / "dashboard.txt"),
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
            "functional_core_hierarchy": str(CORE_FUNCTIONAL_HIER),
            "minimum_functional_group": args.minimum_coverage,
            "dashboard_feature_set": primary_feature_set,
            "minimum_raw_core_line": (
                args.minimum_core_line_coverage
            ),
            "vdbs_by_feature_set": {
                feature_set: [str(path) for path in paths]
                for feature_set, paths in sorted(coverage_vdbs_by_feature.items())
            },
        }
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
        fail_active_regression_task()
        print(
            f"FAIL: command exited with status {error.returncode}: "
            f"{' '.join(error.cmd)}",
            file=sys.stderr,
        )
        raise SystemExit(error.returncode)
    except subprocess.TimeoutExpired as error:
        fail_active_regression_task()
        print(f"FAIL: command timed out: {' '.join(error.cmd)}", file=sys.stderr)
        raise SystemExit(124)
    except (FileNotFoundError, RuntimeError) as error:
        fail_active_regression_task()
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
