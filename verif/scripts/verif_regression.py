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

from generate_soc_line_waivers import waiver_evidence_targets_for_pipeline
import rtl_case_runner


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
RTL_RUNNER = VERIF / "scripts/rtl_case_runner.py"
SYSTEM_RUNNER = VERIF / "scripts/system_case_runner.py"
PROGRAM_RUNNER = VERIF / "scripts/program_regress.py"
RISCV_DV_RUNNER = VERIF / "scripts/riscv_dv_regress.py"
MODULE_MERGER = VERIF / "scripts/merge_module_system_coverage.py"
PIPELINE_MERGER = VERIF / "scripts/merge_pipeline_coverage.py"
SOC_HIERARCHY_GENERATOR = VERIF / "scripts/generate_owned_soc_hierarchy.py"
RUN_VERDI = VERIF / "scripts/run_verdi_cov.sh"
MODULE_REGISTRY = VERIF / "tb_conf/pipeline_module_cases.json"
MEMORY_PATH_REGISTRY = VERIF / "tb_conf/memory_path_cases.json"
SOC_REGISTRY = VERIF / "tb_conf/pipeline_soc_cases.json"
PROGRAM_REGISTRY = VERIF / "tb_conf/pipeline_program_cases.json"
LIMIT_REGISTRY = VERIF / "tb_conf/pipeline_limit_cases.json"
ASM_REGISTRY = VERIF / "tb_conf/pipeline_asm_cases.json"
ISA_REGISTRY = VERIF / "tb_conf/pipeline_isa_cases.json"
BOUNDARY_EXTRA_REGISTRY = VERIF / "tb_conf/pipeline_boundary_extra_cases.json"
X0_REGISTRY = VERIF / "tb_conf/x0_load_commit_id_cases.json"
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
RESUME_PASSED_TASKS: frozenset[str] = frozenset()
RTL_INPUT_DIGESTS: dict[tuple[Path, str], str] = {}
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
        default=os.environ.get("REGRESSION_STAGES", "3 4 5"),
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
    if parse_bool(os.environ.get("REGRESSION_TASK_EVENTS", "0")):
        print(f"REGRESSION_TASK_{status}: {task_id}", flush=True)


def resume_enabled() -> bool:
    return parse_bool(os.environ.get("REGRESSION_RESUME", "0"))


def load_resume_passed_tasks() -> frozenset[str]:
    path_text = os.environ.get("REGRESSION_RESUME_STATE", "").strip()
    if not path_text or not resume_enabled():
        return frozenset()
    try:
        contents = json.loads(Path(path_text).read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return frozenset()
    passed = contents.get("passed_tasks") if isinstance(contents, dict) else None
    if not isinstance(passed, list):
        return frozenset()
    return frozenset(item for item in passed if isinstance(item, str))


def resume_has_artifact(task_id: str, path: Path) -> bool:
    return task_id in RESUME_PASSED_TASKS and path.exists()


def current_rtl_input_digest(registry: Path, case_id: str) -> str:
    """返回当前 RTL 用例的配置、文件清单和源码摘要。"""

    key = (registry.resolve(), case_id)
    cached = RTL_INPUT_DIGESTS.get(key)
    if cached is not None:
        return cached
    record = rtl_case_runner.read_case(key[0], case_id)
    filelist_value = record["backend"].get("filelist")
    if not isinstance(filelist_value, str):
        raise RegressionError(f"RTL 用例缺少文件清单: {case_id}")
    filelist = rtl_case_runner.repository_path(filelist_value, kind="文件清单")
    sources = rtl_case_runner.validate_filelist(filelist)
    digest = rtl_case_runner.digest_inputs(key[0], filelist, sources)
    RTL_INPUT_DIGESTS[key] = digest
    return digest


def read_passing_rtl_manifest(
    path: Path,
    *,
    case_id: str,
    profile: int,
    input_digest: str | None = None,
) -> dict[str, Any] | None:
    """读取能够继续用于结果清单和覆盖率合并的 RTL 用例结果。"""

    try:
        contents = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return None
    if (
        not isinstance(contents, dict)
        or contents.get("schema") != "alkaid.rtl-case-result.v1"
        or contents.get("status") != "PASS"
        or contents.get("case_id") != case_id
        or contents.get("profile") != profile
        or (
            input_digest is not None
            and contents.get("input_sha256") != input_digest
        )
    ):
        return None
    outputs = contents.get("outputs")
    if not isinstance(outputs, dict):
        return None
    test_vdb = outputs.get("test_vdb")
    if not isinstance(test_vdb, str) or not Path(test_vdb).is_dir():
        return None
    return contents


def show_output(label: str, output: str, verbose: bool) -> None:
    with PRINT_LOCK:
        for line in output.splitlines():
            if line.startswith("REGRESSION_TASK_"):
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


def coverage_min_profile_build_root(profile: int) -> Path:
    """返回精简覆盖率回归使用的独立配置构建目录。"""

    return ROOT / f"build/verif/pipelines_cov_min/p{profile}"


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
    registries: tuple[Path, ...] = (MODULE_REGISTRY,),
    collection_directory: str = "module_cases",
) -> list[dict[str, Any]]:
    records = [
        (registry, record)
        for registry in registries
        for record in read_registry(registry)
        if profile in record.get("profiles", [3, 4, 5])
        and (category is None or record.get("category") == category)
        and (
            registry != MODULE_REGISTRY
            or not pipeline_only
            or record.get("pipeline", True) is not False
        )
    ]
    case_ids = [str(record["id"]) for _registry, record in records]
    duplicates = sorted(
        case_id for case_id in set(case_ids) if case_ids.count(case_id) > 1
    )
    if duplicates:
        raise RegressionError("RTL 用例名称重复: " + ", ".join(duplicates))
    results: list[dict[str, Any]] = []
    result_lock = threading.Lock()

    def operation(registry: Path, record: dict[str, Any]) -> None:
        case_id = str(record["id"])
        task_id = f"p{profile}/{case_id}"
        case_root = (
            build_root / "coverage" / collection_directory / case_slug(case_id)
        )
        manifest_path = case_root / "manifest.json"
        if resume_has_artifact(task_id, manifest_path):
            manifest = read_passing_rtl_manifest(
                manifest_path,
                case_id=case_id,
                profile=profile,
                input_digest=current_rtl_input_digest(registry, case_id),
            )
            if manifest is not None:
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
                return
        emit_task("RUN", task_id)
        try:
            run_command(
                [
                    sys.executable,
                    str(RTL_RUNNER),
                    "--registry",
                    str(registry),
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
        [
            (
                str(record["id"]),
                lambda registry=registry, record=record: operation(
                    registry, record
                ),
            )
            for registry, record in records
        ],
        jobs,
    )
    results.sort(key=lambda record: str(record["case_id"]))
    if write_collection:
        output = build_root / "coverage" / collection_directory / "manifest.json"
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(
            json.dumps(
                {
                    "schema": "alkaid.rtl-case-collection.v1",
                    "generated_at": timestamp(),
                    "status": "PASS",
                    "pipeline_stages": profile,
                    "registry": (
                        str(registries[0]) if len(registries) == 1 else None
                    ),
                    "registries": [str(registry) for registry in registries],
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
    manifest_path = build_root / "coverage/soc_reference/manifest.json"
    if resume_has_artifact(task_id, manifest_path):
        manifest = read_passing_rtl_manifest(
            manifest_path,
            case_id=case_id,
            profile=profile,
            input_digest=current_rtl_input_digest(SOC_REGISTRY, case_id),
        )
        if manifest is not None:
            return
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


def run_complete_rtl_collection(
    profile: int, build_root: Path, jobs: int, verbose: bool
) -> None:
    """运行模块用例和访存配置用例，并分别写入完整结果清单。"""

    run_rtl_cases(
        profile=profile,
        build_root=build_root,
        jobs=jobs,
        verbose=verbose,
        write_collection=True,
    )
    run_rtl_cases(
        profile=profile,
        build_root=build_root,
        jobs=jobs,
        verbose=verbose,
        write_collection=True,
        registries=(MEMORY_PATH_REGISTRY,),
        collection_directory="memory_path_cases",
    )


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
    elif suite_kind in {"asm_base", "asm_bitmanip", "asm_misaligned"}:
        records = program_records(ASM_REGISTRY, "program.asm")
        selected_feature_set = {
            "asm_base": "base",
            "asm_bitmanip": "bitmanip",
            "asm_misaligned": "rv32_misaligned",
        }[suite_kind]

        def record_feature_set(record: dict[str, Any]) -> str:
            arguments = [str(value) for value in record["backend"]["args"]]
            if "--system-feature-set" not in arguments:
                return "base"
            index = arguments.index("--system-feature-set")
            if index + 1 >= len(arguments):
                raise RegressionError(
                    f"汇编用例缺少系统功能集合: {record.get('id')}"
                )
            return arguments[index + 1]

        records = [
            record
            for record in records
            if record_feature_set(record) == selected_feature_set
        ]
        suite = suite_kind
        output = result_root / f"programs/asm/{selected_feature_set}"
        architecture = (
            "rv32im_zicsr_zifencei_zba_zbb_zbs_zbc"
            if selected_feature_set == "bitmanip"
            else "rv32im_zicsr_zifencei"
        )
        timeout = 600
        feature_set = selected_feature_set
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
    elif suite_kind == "x0":
        records = program_records(X0_REGISTRY, "program.boundary")
        suite = "x0_load_commit_id"
        output = result_root / "programs/boundary/x0_load_commit_id"
        timeout = 180
    elif suite_kind in {"boundary_extra", "boundary_extra_bitmanip"}:
        records = program_records(
            BOUNDARY_EXTRA_REGISTRY, "program.boundary.extra"
        )
        selected_feature_set = (
            "bitmanip"
            if suite_kind == "boundary_extra_bitmanip"
            else "base"
        )

        def record_feature_set(record: dict[str, Any]) -> str:
            arguments = [str(value) for value in record["backend"]["args"]]
            if "--system-feature-set" not in arguments:
                return "base"
            index = arguments.index("--system-feature-set")
            if index + 1 >= len(arguments):
                raise RegressionError(
                    f"边界用例缺少系统功能集合: {record.get('id')}"
                )
            return arguments[index + 1]

        records = [
            record
            for record in records
            if record_feature_set(record) == selected_feature_set
        ]
        suite = suite_kind
        output = result_root / "programs/boundary/extra"
        if selected_feature_set == "bitmanip":
            output = result_root / "programs/boundary/extra_bitmanip"
        architecture = (
            "rv32im_zicsr_zifencei_zba_zbb_zbs_zbc"
            if selected_feature_set == "bitmanip"
            else "rv32im_zicsr_zifencei"
        )
        timeout = 600
        feature_set = selected_feature_set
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
    if resume_enabled():
        command.append("--resume")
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
    iterations: int = 0,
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
    if iterations > 0:
        command.extend(["--iterations", str(iterations)])
    if task_events:
        command.extend(["--task-prefix", f"p{profile}"])
    if resume_enabled():
        command.append("--resume")
    run_command(command, label=f"p{profile} riscv-dv", verbose=verbose)


def run_system_workloads(
    profile: int,
    build_root: Path,
    jobs: int,
    verbose: bool,
    *,
    task_events: bool = False,
    coverage_min: bool = False,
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
                "RV32 misaligned compile",
                lambda: compile_system(
                    profile,
                    build_root / "feature_rv32_misaligned",
                    verbose,
                    feature_set="rv32_misaligned",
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
        min(5, jobs),
    )
    operations: list[tuple[str, Callable[[], None]]] = [
        (
            "riscv-dv",
            lambda: run_riscv_dv(
                profile,
                build_root,
                verbose,
                task_events=task_events,
                iterations=1 if coverage_min else 0,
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
            "assembly misaligned",
            lambda: run_program_suite(
                profile=profile,
                build_root=build_root / "feature_rv32_misaligned",
                suite_kind="asm_misaligned",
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
    if not coverage_min:
        for compiler_profile in COMPILER_PROFILES:
            operations.append(
                (
                    f"sort {compiler_profile}",
                    lambda compiler_profile=compiler_profile: run_program_suite(
                        profile=profile,
                        build_root=build_root,
                        suite_kind="sort",
                        compiler_profile=compiler_profile,
                        task_events=task_events,
                        verbose=verbose,
                    ),
                )
            )
        for compiler_profile in COMPILER_PROFILES:
            operations.append(
                (
                    f"boundary {compiler_profile}",
                    lambda compiler_profile=compiler_profile: run_program_suite(
                        profile=profile,
                        build_root=build_root,
                        suite_kind="boundary",
                        compiler_profile=compiler_profile,
                        task_events=task_events,
                        verbose=verbose,
                    ),
                )
            )
    operations.append(
        (
            "boundary extra",
            lambda: run_program_suite(
                profile=profile,
                build_root=build_root,
                suite_kind="boundary_extra",
                task_events=task_events,
                verbose=verbose,
            ),
        )
    )
    operations.append(
        (
            "boundary bitmanip extra",
            lambda: run_program_suite(
                profile=profile,
                build_root=build_root / "feature_bitmanip",
                suite_kind="boundary_extra_bitmanip",
                task_events=task_events,
                verbose=verbose,
                output_root=build_root,
            ),
        )
    )
    if profile in (4, 5):
        operations.append(
            (
                "x0 load completion",
                lambda: run_program_suite(
                    profile=profile,
                    build_root=build_root,
                    suite_kind="x0",
                    task_events=task_events,
                    verbose=verbose,
                ),
            )
        )
    run_parallel(operations, jobs)


def program_manifests(
    build_root: Path, profile: int, *, coverage_min: bool = False
) -> list[Path]:
    manifests = [
        build_root / "programs/limit/manifest.json",
        build_root / "programs/asm/base/manifest.json",
        build_root / "programs/asm/bitmanip/manifest.json",
        build_root / "programs/asm/rv32_misaligned/manifest.json",
        build_root / "programs/isa/rv32/manifest.json",
        build_root / "programs/isa/rv64/manifest.json",
        ]
    if not coverage_min:
        manifests.extend(
            build_root / f"programs/sort/{compiler_profile}/manifest.json"
            for compiler_profile in COMPILER_PROFILES
        )
        manifests.extend(
            build_root / f"programs/boundary/{compiler_profile}/manifest.json"
            for compiler_profile in COMPILER_PROFILES
        )
    manifests.append(build_root / "programs/boundary/extra/manifest.json")
    manifests.append(
        build_root / "programs/boundary/extra_bitmanip/manifest.json"
    )
    if profile in (4, 5):
        manifests.append(
            build_root / "programs/boundary/x0_load_commit_id/manifest.json"
        )
    return manifests


def merge_profile(
    profile: int,
    build_root: Path,
    variant: str,
    verbose: bool,
    *,
    task_events: bool = False,
    coverage_min: bool = False,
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
        "--memory-manifest",
        str(build_root / "coverage/memory_path_cases/manifest.json"),
        "--minimum-line",
        "0",
        "--minimum-module-line",
        "0",
        "--output",
        str(
            build_root
            / "coverage"
            / ("module_system_min" if coverage_min else "module_system")
        ),
    ]
    for manifest in program_manifests(
        build_root, profile, coverage_min=coverage_min
    ):
        command.extend(["--program-manifest", str(manifest)])
    if variant == "multi":
        command.append(
            "--require-coverage-min-programs"
            if coverage_min
            else "--require-complete-program-matrix"
        )
    if coverage_min:
        command.append("--coverage-min")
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


def merge_all(
    verbose: bool,
    *,
    task_events: bool = False,
    coverage_min: bool = False,
) -> None:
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
                        str(
                            coverage_min_profile_build_root(profile)
                            if coverage_min
                            else profile_build_root(profile)
                        ),
                    )
                ),
                "--output",
                str(
                    ROOT
                    / "build/verif/coverage"
                    / ("merge_all_min" if coverage_min else "merge_all")
                ),
                *(["--coverage-min"] if coverage_min else []),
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
    *,
    build_root_function: Callable[[int], Path] = profile_build_root,
) -> None:
    per_profile_jobs = max(1, jobs // len(profiles))
    run_parallel(
        [
            (
                f"p{profile}",
                lambda profile=profile: function(
                    profile, build_root_function(profile), per_profile_jobs
                ),
            )
            for profile in profiles
        ],
        min(len(profiles), jobs),
    )


def ensure_verdi_hierarchy(
    vdb: Path,
    coverage_root: Path,
    top: str,
) -> Path:
    """依据当前 VDB 重新生成只供 Verdi 浏览的 SoC 层级文件。"""

    verdi_hierarchy = coverage_root / "verdi_soc.cm_hier"
    command = [
        sys.executable,
        str(SOC_HIERARCHY_GENERATOR),
        "--vdb",
        str(vdb),
        "--top",
        top,
        "--output",
        str(coverage_root / "owned_soc.cm_hier"),
        "--verdi-output",
        str(verdi_hierarchy),
        "--audit-report",
        str(coverage_root / "owned_soc_hierarchy.json"),
    ]
    subprocess.run(command, cwd=ROOT, check=True)
    if not verdi_hierarchy.is_file():
        raise RegressionError(
            f"Verdi 层级文件未生成: {verdi_hierarchy}"
        )
    return verdi_hierarchy


def open_verdi(action: str, profile: int, build_root: Path) -> None:
    # URG 使用一个组合指标表达式；重复传递 -metric 可能只显示最后一项。
    metrics = [
        "-metric",
        "line+fsm+cond+tgl+branch+assert+group",
        "-group",
        "ratio",
    ]
    gui_conf = ROOT / "build/verif/verdi_cov/vdCov.conf"
    if action == "merge-all-verdi":
        coverage_root = ROOT / "build/verif/coverage/merge_all"
        covdir = coverage_root / "pipeline_matrix.vdb"
        hierarchy = ensure_verdi_hierarchy(
            covdir,
            coverage_root,
            "alkaid_system_tb_top.u_tb.alkaid_soc_top_0",
        )
        command = [
            str(RUN_VERDI),
            "-cov",
            "-covdir",
            str(covdir),
            *metrics,
            "-guiConf",
            str(gui_conf),
            "-hier",
            str(hierarchy),
        ]
    else:
        coverage_base = build_root / "coverage"
        complete_root = coverage_base / "module_system"
        minimum_root = coverage_base / "module_system_min"
        # 精简覆盖率回归使用独立目录；显式传入该构建根目录时优先打开
        # 已完成的精简结果，避免把截图命令指向旧的完整回归结果。
        coverage_root = (
            minimum_root
            if minimum_root.is_dir() and not complete_root.is_dir()
            else complete_root
        )
        covdir = coverage_root / "module_system_union_rv32_single.vdb"
        hierarchy = ensure_verdi_hierarchy(covdir, coverage_root, "alkaid_soc_top")
        command = [
            str(RUN_VERDI),
            "-cov",
            "-covdir",
            str(covdir),
            *metrics,
            "-guiConf",
            str(gui_conf),
            "-hier",
            str(hierarchy),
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


def run_regression(
    args: argparse.Namespace,
    profiles: tuple[int, ...],
    *,
    collect_coverage: bool,
    coverage_min: bool = False,
) -> None:
    task_events = True
    build_root_function = (
        coverage_min_profile_build_root if coverage_min else profile_build_root
    )

    def collect(profile: int, build_root: Path, local_jobs: int) -> None:
        run_complete_rtl_collection(
            profile, build_root, local_jobs, args.verbose
        )
        if collect_coverage:
            run_soc_reference(profile, build_root, args.verbose)
        run_system_workloads(
            profile,
            build_root,
            local_jobs,
            args.verbose,
            task_events=task_events,
            coverage_min=coverage_min,
        )

    run_profiles(
        profiles,
        args.jobs,
        collect,
        build_root_function=build_root_function,
    )
    if not collect_coverage:
        return
    run_profiles(
        profiles,
        args.jobs,
        lambda profile, build_root, _jobs: merge_profile(
            profile,
            build_root,
            "soc",
            args.verbose,
            task_events=task_events,
            coverage_min=coverage_min,
        ),
        build_root_function=build_root_function,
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
            coverage_min=coverage_min,
        ),
        build_root_function=build_root_function,
    )
    if set(profiles) == set(PIPELINE_PROFILES):
        merge_all(
            args.verbose,
            task_events=task_events,
            coverage_min=coverage_min,
        )


def main() -> int:
    global RESUME_PASSED_TASKS
    args = parse_args()
    RESUME_PASSED_TASKS = load_resume_passed_tasks()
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
        for module_name, source_line in waiver_evidence_targets_for_pipeline(
            args.pipeline_stages
        ):
            command.extend(["--waive", f"{module_name}:{source_line}"])
        command.extend(
            [
                "--allow-waive-not-in-baseline",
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
        operations = [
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
        ]
        operations.append(
            (
                "boundary extra",
                lambda: run_program_suite(
                    profile=args.pipeline_stages,
                    build_root=build_root,
                    suite_kind="boundary_extra",
                    verbose=args.verbose,
                ),
            )
        )
        if args.pipeline_stages in (4, 5):
            operations.append(
                (
                    "x0 load completion",
                    lambda: run_program_suite(
                        profile=args.pipeline_stages,
                        build_root=build_root,
                        suite_kind="x0",
                        verbose=args.verbose,
                    ),
                )
            )
        run_parallel(operations, args.jobs)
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
        run_complete_rtl_collection(
            args.pipeline_stages, build_root, args.jobs, args.verbose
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
                run_complete_rtl_collection(
                    profile, profile_root, local_jobs, args.verbose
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
                    run_complete_rtl_collection(
                        profile, profile_root, local_jobs, args.verbose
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
    elif action in {"merge-all-existing", "merge_all"}:
        if action == "merge_all":
            run_profiles(
                profiles,
                args.jobs,
                lambda profile, profile_root, local_jobs: (
                    run_complete_rtl_collection(
                        profile, profile_root, local_jobs, args.verbose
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
    elif action == "run-regression":
        run_regression(args, profiles, collect_coverage=False)
    elif action == "run-regression-cov":
        run_regression(args, profiles, collect_coverage=True)
    elif action == "run-regression-cov-min":
        run_regression(
            args,
            profiles,
            collect_coverage=True,
            coverage_min=True,
        )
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
