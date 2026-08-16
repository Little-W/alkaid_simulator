#!/usr/bin/env python3
"""使用声明式用例配置执行批量回归、覆盖率合并和查看操作。"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import threading
from typing import Any, Callable

from generate_soc_line_waivers import waiver_targets_for_pipeline


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
RTL_RUNNER = VERIF / "scripts/rtl_case_runner.py"
SYSTEM_RUNNER = VERIF / "scripts/system_case_runner.py"
PROGRAM_RUNNER = VERIF / "scripts/program_regress.py"
RISCV_DV_RUNNER = VERIF / "scripts/riscv_dv_regress.py"
MODULE_MERGER = VERIF / "scripts/merge_module_system_coverage.py"
PIPELINE_MERGER = VERIF / "scripts/merge_pipeline_coverage.py"
RUN_VERDI = VERIF / "scripts/run_verdi_cov.sh"
MODULE_REGISTRY = VERIF / "tb_conf/pipeline_module_cases.json"
SOC_REGISTRY = VERIF / "tb_conf/pipeline_soc_cases.json"
PROGRAM_REGISTRY = VERIF / "tb_conf/pipeline_program_cases.json"
LIMIT_REGISTRY = VERIF / "tb_conf/pipeline_limit_cases.json"
ASM_REGISTRY = VERIF / "tb_conf/pipeline_asm_cases.json"
ISA_REGISTRY = VERIF / "tb_conf/pipeline_isa_cases.json"
PIPELINE_PROFILES = (3, 4, 5)
COMPILER_PROFILES = (
    "O0",
    "O1",
    "O2",
    "O3",
    "Os",
    "Og",
    "O2_noinline",
    "O3_app_unroll",
)
PRINT_LOCK = threading.Lock()
LICENSE_ERROR_RE = re.compile(
    r"license|licensed feature|checkout failed|no valid vcs|lic_error",
    re.IGNORECASE,
)


class RegressionError(RuntimeError):
    """表示批量回归参数、配置或结果不符合要求。"""


def timestamp() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def parse_bool(value: str) -> bool:
    return value.strip().lower() in {"1", "true", "yes", "on"}


def env_int(name: str, default: int) -> int:
    raw = os.environ.get(name, str(default)).strip()
    try:
        value = int(raw)
    except ValueError as error:
        raise RegressionError(f"{name} 必须是整数") from error
    if value <= 0:
        raise RegressionError(f"{name} 必须是正整数")
    return value


def parse_profiles(value: str) -> tuple[int, ...]:
    parts = [item for item in re.split(r"[\s,]+", value.strip()) if item]
    try:
        profiles = tuple(int(item) for item in parts)
    except ValueError as error:
        raise RegressionError("流水线配置只能使用 3、4 或 5") from error
    if not profiles or any(profile not in PIPELINE_PROFILES for profile in profiles):
        raise RegressionError("流水线配置只能使用 3、4 或 5")
    if len(set(profiles)) != len(profiles):
        raise RegressionError("流水线配置不能重复")
    return profiles


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("action")
    parser.add_argument(
        "--pipeline-stages",
        type=int,
        choices=PIPELINE_PROFILES,
        default=int(os.environ.get("PIPELINE_STAGES", "5")),
    )
    parser.add_argument(
        "--stages",
        default=os.environ.get("PIPELINE_COVERAGE_STAGES", "3 4 5"),
    )
    parser.add_argument(
        "--build-root",
        type=Path,
        default=Path(os.environ.get("VERIF_BUILD_ROOT", ROOT / "build/verif")),
    )
    parser.add_argument(
        "--jobs",
        type=int,
        default=env_int("PARALLEL_JOBS", os.cpu_count() or 8),
    )
    parser.add_argument("--verbose", action="store_true")
    return parser.parse_args()


def read_registry(path: Path) -> list[dict[str, Any]]:
    try:
        contents = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise RegressionError(f"无法读取用例配置 {path}: {error}") from error
    records = contents.get("cases") if isinstance(contents, dict) else None
    if not isinstance(records, list):
        raise RegressionError(f"用例配置缺少 cases 数组: {path}")
    return [dict(record) for record in records]


def emit_task(status: str, task_id: str) -> None:
    if parse_bool(os.environ.get("PIPELINE_TASK_EVENTS", "0")):
        print(f"PIPELINE_TASK_{status}: {task_id}", flush=True)


def show_output(label: str, output: str, verbose: bool) -> None:
    with PRINT_LOCK:
        for line in output.splitlines():
            if line.startswith("PIPELINE_TASK_"):
                print(line, flush=True)
            elif verbose:
                print(f"[{label}] {line}", flush=True)
            elif re.search(r"\b(?:PASS|FAIL)(?=[:\s]|$)", line):
                print(f"[{label}] {line}", flush=True)


def run_command(
    command: list[str],
    *,
    label: str,
    verbose: bool,
    environment: dict[str, str] | None = None,
    retry_license: bool = False,
) -> None:
    attempts = env_int("VCS_LICENSE_RETRIES", 3) if retry_license else 1
    for attempt in range(1, attempts + 1):
        process = subprocess.Popen(
            command,
            cwd=ROOT,
            env=environment,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
        )
        assert process.stdout is not None
        captured: list[str] = []
        for line in process.stdout:
            captured.append(line)
            show_output(label, line, verbose)
        return_code = process.wait()
        output = "".join(captured)
        if return_code == 0:
            with PRINT_LOCK:
                print(f"PASS: {label}", flush=True)
            return
        retry = retry_license and LICENSE_ERROR_RE.search(output)
        if retry and attempt < attempts:
            with PRINT_LOCK:
                print(
                    f"RETRY: {label} 许可证暂不可用，执行第 {attempt + 1} 次尝试",
                    flush=True,
                )
            continue
        tail = "\n".join(output.splitlines()[-40:])
        raise RegressionError(
            f"{label} 失败，退出状态为 {return_code}\n{tail}"
        )


def run_parallel(
    operations: list[tuple[str, Callable[[], None]]], jobs: int
) -> None:
    failures: list[str] = []
    with ThreadPoolExecutor(max_workers=min(jobs, max(1, len(operations)))) as pool:
        futures = {pool.submit(operation): label for label, operation in operations}
        for future in as_completed(futures):
            label = futures[future]
            try:
                future.result()
            except Exception as error:  # noqa: BLE001
                failures.append(f"{label}: {error}")
                with PRINT_LOCK:
                    print(f"FAIL: {label}: {error}", file=sys.stderr, flush=True)
    if failures:
        raise RegressionError("批量任务失败:\n" + "\n".join(failures))


def profile_build_root(profile: int) -> Path:
    return ROOT / f"build/verif/pipelines/p{profile}"


def case_slug(case_id: str) -> str:
    return case_id.replace("/", "__")


def run_rtl_cases(
    *,
    profile: int,
    build_root: Path,
    jobs: int,
    verbose: bool,
    category: str | None = None,
    pipeline_only: bool = True,
    write_collection: bool = False,
) -> list[dict[str, Any]]:
    records = [
        record
        for record in read_registry(MODULE_REGISTRY)
        if profile in record.get("profiles", [3, 4, 5])
        and (category is None or record.get("category") == category)
        and (not pipeline_only or record.get("pipeline", True) is not False)
    ]
    results: list[dict[str, Any]] = []
    result_lock = threading.Lock()

    def operation(record: dict[str, Any]) -> None:
        case_id = str(record["id"])
        task_id = f"p{profile}/{case_id}"
        case_root = build_root / "coverage/module_cases" / case_slug(case_id)
        emit_task("RUN", task_id)
        try:
            run_command(
                [
                    sys.executable,
                    str(RTL_RUNNER),
                    "--registry",
                    str(MODULE_REGISTRY),
                    "--case-id",
                    case_id,
                    "--profile",
                    str(profile),
                    "--build-root",
                    str(case_root),
                ],
                label=f"p{profile} {case_id}",
                verbose=verbose,
                retry_license=False,
            )
            manifest_path = case_root / "manifest.json"
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            with result_lock:
                results.append(
                    {
                        "case_id": case_id,
                        "category": record.get("category"),
                        "manifest": str(manifest_path),
                        "tool": manifest.get("tool"),
                        "outputs": manifest.get("outputs", {}),
                    }
                )
            emit_task("PASS", task_id)
        except Exception:
            emit_task("FAIL", task_id)
            raise

    run_parallel(
        [(str(record["id"]), lambda record=record: operation(record)) for record in records],
        jobs,
    )
    results.sort(key=lambda record: str(record["case_id"]))
    if write_collection:
        output = build_root / "coverage/module_cases/manifest.json"
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(
            json.dumps(
                {
                    "schema": "alkaid.rtl-case-collection.v1",
                    "generated_at": timestamp(),
                    "status": "PASS",
                    "pipeline_stages": profile,
                    "registry": str(MODULE_REGISTRY),
                    "case_count": len(results),
                    "cases": results,
                },
                indent=2,
                ensure_ascii=False,
            )
            + "\n",
            encoding="utf-8",
        )
    return results


def run_soc_reference(profile: int, build_root: Path, verbose: bool) -> None:
    case_id = "soc/reference"
    task_id = f"p{profile}/{case_id}"
    emit_task("RUN", task_id)
    try:
        run_command(
            [
                sys.executable,
                str(RTL_RUNNER),
                "--registry",
                str(SOC_REGISTRY),
                "--case-id",
                case_id,
                "--profile",
                str(profile),
                "--build-root",
                str(build_root / "coverage/soc_reference"),
            ],
            label=f"p{profile} {case_id}",
            verbose=verbose,
            retry_license=False,
        )
        emit_task("PASS", task_id)
    except Exception:
        emit_task("FAIL", task_id)
        raise


def compile_system(
    profile: int,
    build_root: Path,
    verbose: bool,
    *,
    feature_set: str = "base",
) -> None:
    run_command(
        [
            sys.executable,
            str(SYSTEM_RUNNER),
            "compile",
            "--pipeline-stages",
            str(profile),
            "--build-root",
            str(build_root),
            "--feature-set",
            feature_set,
        ],
        label=f"p{profile} system compile {feature_set}",
        verbose=verbose,
        retry_license=False,
    )


def argument_value(arguments: list[Any], option: str) -> str:
    strings = [str(value) for value in arguments]
    for index, value in enumerate(strings):
        if value == option and index + 1 < len(strings):
            return strings[index + 1]
        if value.startswith(option + "="):
            return value.split("=", 1)[1]
    raise RegressionError(f"用例参数缺少 {option}")


def program_records(path: Path, category: str) -> list[dict[str, Any]]:
    return [record for record in read_registry(path) if record.get("category") == category]


def program_command(
    *,
    profile: int,
    build_root: Path,
    suite_kind: str,
    compiler_profile: str = "O2",
    compile_only: bool = False,
    task_events: bool = False,
    output_root: Path | None = None,
) -> list[str]:
    result_root = output_root if output_root is not None else build_root
    feature_set = "base"
    architecture = "rv32im_zicsr"
    abi = "ilp32"
    timeout = 180
    if suite_kind == "limit":
        records = program_records(LIMIT_REGISTRY, "program.limit")
        suite = "limit"
        output = result_root / "programs/limit"
        architecture = "rv32im_zicsr_zifencei"
        timeout = 600
    elif suite_kind in {"asm_base", "asm_bitmanip"}:
        records = program_records(ASM_REGISTRY, "program.asm")
        selected_bitmanip = suite_kind == "asm_bitmanip"
        records = [
            record
            for record in records
            if ("--system-feature-set" in record["backend"]["args"])
            == selected_bitmanip
        ]
        suite = suite_kind
        output = result_root / f"programs/asm/{'bitmanip' if selected_bitmanip else 'base'}"
        architecture = (
            "rv32im_zicsr_zifencei_zba_zbb_zbs_zbc"
            if selected_bitmanip
            else "rv32im_zicsr_zifencei"
        )
        timeout = 600
        feature_set = "bitmanip" if selected_bitmanip else "base"
    elif suite_kind in {"sort", "boundary"}:
        category = f"program.{suite_kind}"
        records = [
            record
            for record in program_records(PROGRAM_REGISTRY, category)
            if str(record["id"]).startswith(
                f"program/{suite_kind}/{compiler_profile}/"
            )
        ]
        suite = f"{suite_kind}_{compiler_profile}"
        output = result_root / f"programs/{suite_kind}/{compiler_profile}"
        timeout = 600
        if suite_kind == "boundary":
            architecture = "rv32im_zicsr_zifencei"
    elif suite_kind in {"isa_rv32", "isa_rv64"}:
        width = "rv32" if suite_kind == "isa_rv32" else "rv64"
        records = program_records(ISA_REGISTRY, f"program.isa.{width}")
        suite = suite_kind
        output = result_root / f"programs/isa/{width}"
        feature_set = f"{width}_full"
        architecture = (
            "rv32imac_zba_zbb_zbc_zbs_zicsr_zifencei"
            if width == "rv32"
            else "rv64imac_zba_zbb_zbc_zbs_zicsr_zifencei"
        )
        abi = "ilp32" if width == "rv32" else "lp64"
        timeout = 600
    else:
        raise RegressionError(f"未知程序集合 {suite_kind}")
    if not records:
        raise RegressionError(f"程序集合为空: {suite_kind} {compiler_profile}")
    first_arguments = records[0]["backend"]["args"]
    cflags = argument_value(first_arguments, "--cflags")
    command = [
        sys.executable,
        str(PROGRAM_RUNNER),
        "--jobs",
        "1",
        "--suite",
        suite,
        "--build-root",
        str(build_root),
        "--output",
        str(output),
        "--pipeline-stages",
        str(profile),
        "--compiler-profile",
        compiler_profile,
        "--cflags=" + cflags,
        "--arch",
        architecture,
        "--abi",
        abi,
        "--rtl-timeout",
        str(timeout),
    ]
    for record in records:
        command.extend(
            ["--source", argument_value(record["backend"]["args"], "--source")]
        )
    if feature_set != "base":
        command.extend(["--system-feature-set", feature_set])
    if compile_only:
        command.append("--compile-only")
    else:
        command.append("--system-precompiled")
    if task_events:
        command.extend(["--task-prefix", f"p{profile}"])
    return command


def run_program_suite(
    *,
    profile: int,
    build_root: Path,
    suite_kind: str,
    compiler_profile: str = "O2",
    compile_only: bool = False,
    task_events: bool = False,
    verbose: bool,
    output_root: Path | None = None,
) -> None:
    run_command(
        program_command(
            profile=profile,
            build_root=build_root,
            suite_kind=suite_kind,
            compiler_profile=compiler_profile,
            compile_only=compile_only,
            task_events=task_events,
            output_root=output_root,
        ),
        label=f"p{profile} program {suite_kind} {compiler_profile}",
        verbose=verbose,
    )


def run_riscv_dv(
    profile: int,
    build_root: Path,
    verbose: bool,
    *,
    task_events: bool = False,
) -> None:
    command = [
        sys.executable,
        str(RISCV_DV_RUNNER),
        "--pipeline-stages",
        str(profile),
        "--build-root",
        str(build_root),
        "--minimum-coverage",
        "0",
        "--minimum-core-line-coverage",
        "0",
        "--system-precompiled",
    ]
    if task_events:
        command.extend(["--task-prefix", f"p{profile}"])
    run_command(command, label=f"p{profile} riscv-dv", verbose=verbose)


def run_system_workloads(
    profile: int,
    build_root: Path,
    jobs: int,
    verbose: bool,
    *,
    task_events: bool = False,
) -> None:
    run_parallel(
        [
            (
                "base compile",
                lambda: compile_system(profile, build_root, verbose),
            ),
            (
                "bitmanip compile",
                lambda: compile_system(
                    profile,
                    build_root / "feature_bitmanip",
                    verbose,
                    feature_set="bitmanip",
                ),
            ),
            (
                "RV32 complete ISA compile",
                lambda: compile_system(
                    profile,
                    build_root / "feature_rv32_full",
                    verbose,
                    feature_set="rv32_full",
                ),
            ),
            (
                "RV64 complete ISA compile",
                lambda: compile_system(
                    profile,
                    build_root / "feature_rv64_full",
                    verbose,
                    feature_set="rv64_full",
                ),
            ),
        ],
        min(4, jobs),
    )
    operations: list[tuple[str, Callable[[], None]]] = [
        (
            "riscv-dv",
            lambda: run_riscv_dv(
                profile, build_root, verbose, task_events=task_events
            ),
        ),
        (
            "limit",
            lambda: run_program_suite(
                profile=profile,
                build_root=build_root,
                suite_kind="limit",
                task_events=task_events,
                verbose=verbose,
            ),
        ),
        (
            "assembly base",
            lambda: run_program_suite(
                profile=profile,
                build_root=build_root,
                suite_kind="asm_base",
                task_events=task_events,
                verbose=verbose,
            ),
        ),
        (
            "assembly bitmanip",
            lambda: run_program_suite(
                profile=profile,
                build_root=build_root / "feature_bitmanip",
                suite_kind="asm_bitmanip",
                task_events=task_events,
                verbose=verbose,
                output_root=build_root,
            ),
        ),
        (
            "RV32 ISA",
            lambda: run_program_suite(
                profile=profile,
                build_root=build_root / "feature_rv32_full",
                suite_kind="isa_rv32",
                task_events=task_events,
                verbose=verbose,
                output_root=build_root,
            ),
        ),
        (
            "RV64 ISA",
            lambda: run_program_suite(
                profile=profile,
                build_root=build_root / "feature_rv64_full",
                suite_kind="isa_rv64",
                task_events=task_events,
                verbose=verbose,
                output_root=build_root,
            ),
        ),
    ]
    for compiler_profile in COMPILER_PROFILES:
        operations.append(
            (
                f"sort {compiler_profile}",
                lambda compiler_profile=compiler_profile: run_program_suite(
                    profile=profile,
                    build_root=build_root,
                    suite_kind="sort",
                    compiler_profile=compiler_profile,
                    compile_only=True,
                    task_events=task_events,
                    verbose=verbose,
                ),
            )
        )
    run_parallel(operations, jobs)


def program_manifests(build_root: Path) -> list[Path]:
    manifests = [
        build_root / "programs/limit/manifest.json",
        build_root / "programs/asm/base/manifest.json",
        build_root / "programs/asm/bitmanip/manifest.json",
        build_root / "programs/isa/rv32/manifest.json",
        build_root / "programs/isa/rv64/manifest.json",
    ]
    manifests.extend(
        build_root / f"programs/sort/{profile}/manifest.json"
        for profile in COMPILER_PROFILES
    )
    return manifests


def merge_profile(
    profile: int,
    build_root: Path,
    variant: str,
    verbose: bool,
    *,
    task_events: bool = False,
) -> None:
    task_id = f"p{profile}/merge/{variant}"
    emit_task("RUN", task_id)
    environment = os.environ.copy()
    environment["PIPELINE_STAGES"] = str(profile)
    environment["VERIF_BUILD_ROOT"] = str(build_root)
    command = [
        sys.executable,
        str(MODULE_MERGER),
        "--variant",
        variant,
        "--system-manifest",
        str(build_root / "riscv_dv/regression/manifest.json"),
        "--module-manifest",
        str(build_root / "coverage/module_cases/manifest.json"),
        "--minimum-line",
        "0",
        "--minimum-module-line",
        "0",
    ]
    for manifest in program_manifests(build_root):
        command.extend(["--program-manifest", str(manifest)])
    if variant == "multi":
        command.append("--require-complete-program-matrix")
    try:
        run_command(
            command,
            label=f"p{profile} merge {variant}",
            verbose=verbose,
            environment=environment,
            retry_license=True,
        )
        emit_task("PASS", task_id)
    except Exception:
        emit_task("FAIL", task_id)
        raise


def merge_all(verbose: bool, *, task_events: bool = False) -> None:
    task_id = "merge/all"
    emit_task("RUN", task_id)
    try:
        run_command(
            [
                sys.executable,
                str(PIPELINE_MERGER),
                "--mode",
                "all",
                *(
                    item
                    for profile in PIPELINE_PROFILES
                    for item in (
                        "--build-root",
                        str(profile_build_root(profile)),
                    )
                ),
                "--output",
                str(ROOT / "build/verif/coverage/merge_all"),
            ],
            label="merge_all",
            verbose=verbose,
            retry_license=True,
        )
        emit_task("PASS", task_id)
    except Exception:
        emit_task("FAIL", task_id)
        raise


def run_profiles(
    profiles: tuple[int, ...],
    jobs: int,
    function: Callable[[int, Path, int], None],
) -> None:
    per_profile_jobs = max(1, jobs // len(profiles))
    run_parallel(
        [
            (
                f"p{profile}",
                lambda profile=profile: function(
                    profile, profile_build_root(profile), per_profile_jobs
                ),
            )
            for profile in profiles
        ],
        min(len(profiles), jobs),
    )


def open_verdi(action: str, profile: int, build_root: Path) -> None:
    metrics = [
        "-metric",
        "line",
        "-metric",
        "cond",
        "-metric",
        "branch",
        "-metric",
        "fsm",
        "-metric",
        "tgl",
        "-metric",
        "assert",
        "-metric",
        "group",
        "-group",
        "ratio",
    ]
    gui_conf = ROOT / "build/verif/verdi_cov/vdCov.conf"
    if action == "merge-all-verdi":
        coverage_root = ROOT / "build/verif/coverage/merge_all"
        command = [
            str(RUN_VERDI),
            "-cov",
            "-covdir",
            str(coverage_root / "pipeline_matrix.vdb"),
            *metrics,
            "-guiConf",
            str(gui_conf),
            "-hier",
            str(coverage_root / "owned_soc.cm_hier"),
        ]
    else:
        coverage_root = build_root / "coverage/module_system"
        command = [
            str(RUN_VERDI),
            "-cov",
            "-covdir",
            str(coverage_root / "module_system_union_rv32_single.vdb"),
            *metrics,
            "-guiConf",
            str(gui_conf),
            "-hier",
            str(coverage_root / "owned_soc.cm_hier"),
        ]
        if action in {"merge-soc-verdi", "module-system-coverage-verdi"}:
            command.extend(
                [
                    "-elfilelist",
                    str(coverage_root / "soc_line_waivers.elfilelist"),
                    "-excl_propagation",
                    "-excl_strict",
                ]
            )
    subprocess.run(command, cwd=ROOT, check=True)


def run_pipeline(args: argparse.Namespace, profiles: tuple[int, ...]) -> None:
    task_events = True

    def collect(profile: int, build_root: Path, local_jobs: int) -> None:
        run_rtl_cases(
            profile=profile,
            build_root=build_root,
            jobs=local_jobs,
            verbose=args.verbose,
            write_collection=True,
        )
        run_soc_reference(profile, build_root, args.verbose)
        run_system_workloads(
            profile,
            build_root,
            local_jobs,
            args.verbose,
            task_events=task_events,
        )

    run_profiles(profiles, args.jobs, collect)
    run_profiles(
        profiles,
        args.jobs,
        lambda profile, build_root, _jobs: merge_profile(
            profile,
            build_root,
            "soc",
            args.verbose,
            task_events=task_events,
        ),
    )
    run_profiles(
        profiles,
        args.jobs,
        lambda profile, build_root, _jobs: merge_profile(
            profile,
            build_root,
            "multi",
            args.verbose,
            task_events=task_events,
        ),
    )
    if set(profiles) == set(PIPELINE_PROFILES):
        merge_all(args.verbose, task_events=task_events)


def main() -> int:
    args = parse_args()
    if args.jobs <= 0:
        raise RegressionError("--jobs 必须是正整数")
    profiles = parse_profiles(args.stages)
    build_root = args.build_root.resolve()
    action = args.action

    if action in {"all", "module-coverage"}:
        run_rtl_cases(
            profile=args.pipeline_stages,
            build_root=build_root,
            jobs=args.jobs,
            verbose=args.verbose,
            write_collection=True,
        )
        if action == "all":
            compile_system(args.pipeline_stages, build_root, args.verbose)
    elif action in {"unit-regress", "unit-coverage"}:
        run_rtl_cases(
            profile=args.pipeline_stages,
            build_root=build_root,
            jobs=args.jobs,
            verbose=args.verbose,
            category="module.unit",
            pipeline_only=False,
        )
    elif action in {
        "coverage-directed-regress",
        "coverage-directed-coverage",
    }:
        run_rtl_cases(
            profile=args.pipeline_stages,
            build_root=build_root,
            jobs=args.jobs,
            verbose=args.verbose,
            category="module.directed",
            pipeline_only=False,
        )
    elif action == "non-dead-line-coverage":
        module_results = run_rtl_cases(
            profile=args.pipeline_stages,
            build_root=build_root,
            jobs=args.jobs,
            verbose=args.verbose,
            write_collection=True,
        )
        compile_system(args.pipeline_stages, build_root, args.verbose)
        run_riscv_dv(args.pipeline_stages, build_root, args.verbose)
        baseline = (
            build_root
            / "riscv_dv/regression/coverage/core_functional_raw/modinfo.txt"
        )
        checker = VERIF / "scripts/check_non_dead_line_coverage.py"
        command = [
            sys.executable,
            str(checker),
            "--baseline-report",
            str(baseline),
        ]
        for record in module_results:
            if record.get("tool") != "vcs":
                continue
            dashboard = Path(str(record["outputs"]["dashboard"]))
            command.extend(["--report", str(dashboard.parent / "modinfo.txt")])
        for module_name, source_line in waiver_targets_for_pipeline(
            args.pipeline_stages
        ):
            command.extend(["--waive", f"{module_name}:{source_line}"])
        command.extend(
            [
                "--output",
                str(build_root / "coverage/module_cases/non_dead_line_manifest.json"),
            ]
        )
        run_command(
            command,
            label=f"p{args.pipeline_stages} non-dead line check",
            verbose=args.verbose,
        )
    elif action == "riscv-dv-system-coverage":
        compile_system(args.pipeline_stages, build_root, args.verbose)
        run_riscv_dv(args.pipeline_stages, build_root, args.verbose)
    elif action == "program-limit":
        compile_system(args.pipeline_stages, build_root, args.verbose)
        run_program_suite(
            profile=args.pipeline_stages,
            build_root=build_root,
            suite_kind="limit",
            verbose=args.verbose,
        )
    elif action == "program-asm":
        run_parallel(
            [
                (
                    "base",
                    lambda: compile_system(
                        args.pipeline_stages, build_root, args.verbose
                    ),
                ),
                (
                    "bitmanip",
                    lambda: compile_system(
                        args.pipeline_stages,
                        build_root / "feature_bitmanip",
                        args.verbose,
                        feature_set="bitmanip",
                    ),
                ),
            ],
            min(2, args.jobs),
        )
        run_parallel(
            [
                (
                    "asm base",
                    lambda: run_program_suite(
                        profile=args.pipeline_stages,
                        build_root=build_root,
                        suite_kind="asm_base",
                        verbose=args.verbose,
                    ),
                ),
                (
                    "asm bitmanip",
                    lambda: run_program_suite(
                        profile=args.pipeline_stages,
                        build_root=build_root / "feature_bitmanip",
                        suite_kind="asm_bitmanip",
                        verbose=args.verbose,
                        output_root=build_root,
                    ),
                ),
            ],
            min(2, args.jobs),
        )
    elif action == "program-isa":
        run_parallel(
            [
                (
                    "RV32 complete ISA compile",
                    lambda: compile_system(
                        args.pipeline_stages,
                        build_root / "feature_rv32_full",
                        args.verbose,
                        feature_set="rv32_full",
                    ),
                ),
                (
                    "RV64 complete ISA compile",
                    lambda: compile_system(
                        args.pipeline_stages,
                        build_root / "feature_rv64_full",
                        args.verbose,
                        feature_set="rv64_full",
                    ),
                ),
            ],
            min(2, args.jobs),
        )
        run_parallel(
            [
                (
                    "RV32 ISA",
                    lambda: run_program_suite(
                        profile=args.pipeline_stages,
                        build_root=build_root / "feature_rv32_full",
                        suite_kind="isa_rv32",
                        verbose=args.verbose,
                        output_root=build_root,
                    ),
                ),
                (
                    "RV64 ISA",
                    lambda: run_program_suite(
                        profile=args.pipeline_stages,
                        build_root=build_root / "feature_rv64_full",
                        suite_kind="isa_rv64",
                        verbose=args.verbose,
                        output_root=build_root,
                    ),
                ),
            ],
            min(2, args.jobs),
        )
    elif action in {"program-sort-matrix", "program-compiler-matrix"}:
        compile_system(args.pipeline_stages, build_root, args.verbose)
        run_parallel(
            [
                (
                    profile,
                    lambda profile=profile: run_program_suite(
                        profile=args.pipeline_stages,
                        build_root=build_root,
                        suite_kind="sort",
                        compiler_profile=profile,
                        verbose=args.verbose,
                    ),
                )
                for profile in COMPILER_PROFILES
            ],
            args.jobs,
        )
    elif action == "program-boundary-matrix":
        compile_system(args.pipeline_stages, build_root, args.verbose)
        run_parallel(
            [
                (
                    profile,
                    lambda profile=profile: run_program_suite(
                        profile=args.pipeline_stages,
                        build_root=build_root,
                        suite_kind="boundary",
                        compiler_profile=profile,
                        verbose=args.verbose,
                    ),
                )
                for profile in COMPILER_PROFILES
            ],
            args.jobs,
        )
    elif action in {
        "program-limit-pipelines",
        "program-asm-pipelines",
        "program-isa-pipelines",
        "program-sort-pipelines",
        "program-boundary-pipelines",
        "program-compiler-matrix-pipelines",
    }:
        base_action = action.removesuffix("-pipelines")
        run_profiles(
            profiles,
            args.jobs,
            lambda profile, profile_root, local_jobs: subprocess.run(
                [
                    sys.executable,
                    str(Path(__file__).resolve()),
                    base_action,
                    "--pipeline-stages",
                    str(profile),
                    "--build-root",
                    str(profile_root),
                    "--jobs",
                    str(local_jobs),
                    *( ["--verbose"] if args.verbose else [] ),
                ],
                cwd=ROOT,
                check=True,
            ),
        )
    elif action == "module-system-coverage":
        run_rtl_cases(
            profile=args.pipeline_stages,
            build_root=build_root,
            jobs=args.jobs,
            verbose=args.verbose,
            write_collection=True,
        )
        run_soc_reference(args.pipeline_stages, build_root, args.verbose)
        run_system_workloads(
            args.pipeline_stages, build_root, args.jobs, args.verbose
        )
        merge_profile(args.pipeline_stages, build_root, "soc", args.verbose)
    elif action in {"module-system-merge-existing", "merge_profile_multi"}:
        variant = (
            "multi"
            if action == "merge_profile_multi"
            else os.environ.get("COVERAGE_VARIANT", "soc")
        )
        merge_profile(args.pipeline_stages, build_root, variant, args.verbose)
    elif action == "module-system-waiver-refresh":
        environment = os.environ.copy()
        environment["PIPELINE_STAGES"] = str(args.pipeline_stages)
        environment["VERIF_BUILD_ROOT"] = str(build_root)
        run_command(
            [
                sys.executable,
                str(MODULE_MERGER),
                "--variant",
                "soc",
                "--waiver-only",
                "--minimum-line",
                "0",
                "--minimum-module-line",
                "0",
            ],
            label=f"p{args.pipeline_stages} waiver refresh",
            verbose=args.verbose,
            environment=environment,
            retry_license=True,
        )
    elif action in {
        "module-system-coverage-verdi",
        "merge-all-verdi",
        "merge-soc-verdi",
        "merge-soc-raw-verdi",
    }:
        open_verdi(action, args.pipeline_stages, build_root)
    elif action == "pipeline-module-coverage":
        run_profiles(
            profiles,
            args.jobs,
            lambda profile, profile_root, local_jobs: run_rtl_cases(
                profile=profile,
                build_root=profile_root,
                jobs=local_jobs,
                verbose=args.verbose,
                write_collection=True,
            ),
        )
    elif action == "pipeline-system-coverage":
        run_profiles(
            profiles,
            args.jobs,
            lambda profile, profile_root, local_jobs: run_system_workloads(
                profile, profile_root, local_jobs, args.verbose
            ),
        )
    elif action == "pipeline-soc-reference-coverage":
        run_profiles(
            profiles,
            args.jobs,
            lambda profile, profile_root, _jobs: run_soc_reference(
                profile, profile_root, args.verbose
            ),
        )
    elif action in {"pipeline-multi-collection", "pipeline-collection"}:
        run_profiles(
            profiles,
            args.jobs,
            lambda profile, profile_root, local_jobs: (
                run_rtl_cases(
                    profile=profile,
                    build_root=profile_root,
                    jobs=local_jobs,
                    verbose=args.verbose,
                    write_collection=True,
                ),
                run_system_workloads(
                    profile, profile_root, local_jobs, args.verbose
                ),
                (
                    run_soc_reference(profile, profile_root, args.verbose)
                    if action == "pipeline-collection"
                    else None
                ),
            ),
        )
    elif action in {"merge-soc-existing", "merge_soc"}:
        if action == "merge_soc":
            run_profiles(
                profiles,
                args.jobs,
                lambda profile, profile_root, local_jobs: (
                    run_rtl_cases(
                        profile=profile,
                        build_root=profile_root,
                        jobs=local_jobs,
                        verbose=args.verbose,
                        write_collection=True,
                    ),
                    run_soc_reference(profile, profile_root, args.verbose),
                    run_system_workloads(
                        profile, profile_root, local_jobs, args.verbose
                    ),
                ),
            )
        run_profiles(
            profiles,
            args.jobs,
            lambda profile, profile_root, _jobs: merge_profile(
                profile, profile_root, "soc", args.verbose
            ),
        )
    elif action in {"merge-all-existing", "merge_all", "pipeline-coverage-merge"}:
        if action == "merge_all":
            run_profiles(
                profiles,
                args.jobs,
                lambda profile, profile_root, local_jobs: (
                    run_rtl_cases(
                        profile=profile,
                        build_root=profile_root,
                        jobs=local_jobs,
                        verbose=args.verbose,
                        write_collection=True,
                    ),
                    run_system_workloads(
                        profile, profile_root, local_jobs, args.verbose
                    ),
                ),
            )
        run_profiles(
            PIPELINE_PROFILES,
            args.jobs,
            lambda profile, profile_root, _jobs: merge_profile(
                profile, profile_root, "multi", args.verbose
            ),
        )
        merge_all(args.verbose)
    elif action == "merge_all_vdb":
        merge_all(args.verbose)
    elif action in {"pipeline-coverage", "pipeline-coverage-run"}:
        run_pipeline(args, profiles)
    elif action == "clean-generated":
        print(f"生成结果位于 {build_root}，如需删除请明确指定目录。")
    else:
        raise RegressionError(f"不支持的全局操作: {action}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RegressionError, subprocess.CalledProcessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
