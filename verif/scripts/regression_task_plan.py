#!/usr/bin/env python3
"""根据声明式用例配置生成完整回归的独立任务计划。"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import sys
from typing import Any


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
MODULE_REGISTRY = VERIF / "tb_conf/pipeline_module_cases.json"
MEMORY_PATH_REGISTRY = VERIF / "tb_conf/memory_path_cases.json"
SYSTEM_REGISTRY = VERIF / "tb_conf/pipeline_system_cases.json"
PROGRAM_REGISTRY = VERIF / "tb_conf/pipeline_program_cases.json"
LIMIT_REGISTRY = VERIF / "tb_conf/pipeline_limit_cases.json"
ASM_REGISTRY = VERIF / "tb_conf/pipeline_asm_cases.json"
ISA_REGISTRY = VERIF / "tb_conf/pipeline_isa_cases.json"
BOUNDARY_EXTRA_REGISTRY = VERIF / "tb_conf/pipeline_boundary_extra_cases.json"
X0_REGISTRY = VERIF / "tb_conf/x0_load_commit_id_cases.json"
RANDOM_PROGRAM_CONFIG = VERIF / "tb_conf/random_programs.json"
REGRESSION_INPUT_FILES = (
    ROOT / "Makefile",
    ROOT / "make.conf",
    ROOT / "deps/hardware-level/Makefile",
    ROOT / "deps/tools/alkaid_coverage_suite.json",
    VERIF / "Makefile",
)
REGRESSION_INPUT_DIRECTORIES = (
    ROOT / "deps/hardware-level/src/alkaid",
    ROOT / "deps/tools",
    VERIF / "coverage",
    VERIF / "data",
    VERIF / "include",
    VERIF / "programs",
    VERIF / "riscv_dv",
    VERIF / "scripts",
    VERIF / "tb",
    VERIF / "tb_conf",
)


class TaskPlanError(RuntimeError):
    """表示用例配置无法生成唯一且完整的任务计划。"""


def parse_profiles(value: str) -> tuple[int, ...]:
    raw = [item for item in re.split(r"[\s,]+", value.strip()) if item]
    try:
        profiles = tuple(int(item) for item in raw)
    except ValueError as error:
        raise TaskPlanError("--stages 只能包含 3、4 或 5") from error
    if not profiles or any(profile not in (3, 4, 5) for profile in profiles):
        raise TaskPlanError("--stages 只能包含 3、4 或 5")
    if len(set(profiles)) != len(profiles):
        raise TaskPlanError("--stages 不能包含重复配置")
    return profiles


def read_cases(path: Path) -> list[dict[str, Any]]:
    try:
        contents = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise TaskPlanError(f"无法读取用例配置 {path}: {error}") from error
    records = contents.get("cases") if isinstance(contents, dict) else None
    if not isinstance(records, list):
        raise TaskPlanError(f"用例配置缺少 cases 数组: {path}")
    return [dict(record) for record in records]


def random_program_iterations() -> dict[str, int]:
    """读取完整 riscv-dv 回归中每个程序类别的运行次数。"""

    try:
        contents = json.loads(RANDOM_PROGRAM_CONFIG.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise TaskPlanError(
            f"无法读取随机指令程序配置 {RANDOM_PROGRAM_CONFIG}: {error}"
        ) from error
    records = contents.get("tests") if isinstance(contents, dict) else None
    if not isinstance(records, dict) or not records:
        raise TaskPlanError("随机指令程序配置缺少 tests 对象")
    result: dict[str, int] = {}
    for name, record in records.items():
        iterations = record.get("iterations") if isinstance(record, dict) else None
        if not isinstance(iterations, int) or iterations <= 0:
            raise TaskPlanError(f"随机指令程序 {name} 的运行次数无效")
        result[str(name)] = iterations
    return result


def task(task_id: str, category: str, label: str) -> dict[str, str]:
    return {"id": task_id, "category": category, "label": label}


def regression_input_paths() -> list[Path]:
    """返回会改变回归结果或任务执行方式的仓库文件。"""

    paths = [path for path in REGRESSION_INPUT_FILES if path.is_file()]
    for directory in REGRESSION_INPUT_DIRECTORIES:
        if not directory.is_dir():
            continue
        paths.extend(
            path
            for path in directory.rglob("*")
            if path.is_file()
            and "__pycache__" not in path.parts
            and path.suffix not in {".pyc", ".pyo"}
        )
    return sorted(set(paths), key=lambda path: str(path.relative_to(ROOT)))


def regression_input_digest() -> tuple[str, int]:
    """计算回归输入摘要，防止设计或用例变化后复用旧通过状态。"""

    digest = hashlib.sha256()
    paths = regression_input_paths()
    for path in paths:
        relative = path.relative_to(ROOT).as_posix()
        digest.update(relative.encode("utf-8"))
        digest.update(b"\0")
        with path.open("rb") as source:
            for block in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(block)
        digest.update(b"\0")
    return digest.hexdigest(), len(paths)


def stable_plan_digest(
    profiles: tuple[int, ...],
    tasks: list[dict[str, str]],
    input_digest: str,
    coverage: bool,
    coverage_min: bool = False,
) -> str:
    """计算不受生成时间影响的任务计划摘要。"""

    payload = json.dumps(
        {
            "profiles": list(profiles),
            "tasks": tasks,
            "input_digest": input_digest,
            "coverage": coverage,
            "coverage_min": coverage_min,
        },
        ensure_ascii=False,
        sort_keys=True,
        separators=(",", ":"),
    ).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


def source_name(record: dict[str, Any]) -> str:
    arguments = record.get("backend", {}).get("args", [])
    if not isinstance(arguments, list):
        raise TaskPlanError(f"程序用例参数无效: {record.get('id')}")
    strings = [str(value) for value in arguments]
    try:
        source = strings[strings.index("--source") + 1]
    except (ValueError, IndexError) as error:
        raise TaskPlanError(f"程序用例缺少源码: {record.get('id')}") from error
    return Path(source).stem


def build_profile_tasks(
    profile: int,
    *,
    include_coverage: bool = True,
    coverage_min: bool = False,
) -> list[dict[str, str]]:
    tasks: list[dict[str, str]] = []
    module_records = [
        record
        for record in read_cases(MODULE_REGISTRY)
        if profile in record.get("profiles", [3, 4, 5])
        and record.get("pipeline", True) is not False
    ]
    for record in module_records:
        case_id = str(record["id"])
        tasks.append(task(f"p{profile}/{case_id}", "module", case_id))

    for record in read_cases(MEMORY_PATH_REGISTRY):
        if profile not in record.get("profiles", [3, 4, 5]):
            continue
        case_id = str(record["id"])
        tasks.append(task(f"p{profile}/{case_id}", "memory", case_id))

    configured_iterations = random_program_iterations()
    for record in read_cases(SYSTEM_REGISTRY):
        if profile not in record.get("profiles", [3, 4, 5]):
            continue
        case_id = str(record["id"])
        if case_id.startswith("system/riscv_dv/"):
            name = case_id.rsplit("/", 1)[-1]
            if name not in configured_iterations:
                raise TaskPlanError(f"系统用例没有随机指令程序配置: {case_id}")
            iterations = 1 if coverage_min else configured_iterations[name]
            for iteration in range(iterations):
                item_id = f"{case_id}_{iteration}"
                tasks.append(task(f"p{profile}/{item_id}", "system", item_id))
        else:
            tasks.append(task(f"p{profile}/{case_id}", "system", case_id))

    for record in read_cases(LIMIT_REGISTRY):
        name = source_name(record)
        task_id = f"p{profile}/program/limit/{name}"
        tasks.append(task(task_id, "program", task_id))

    for record in read_cases(ASM_REGISTRY):
        name = source_name(record)
        arguments = record.get("backend", {}).get("args", [])
        strings = [str(value) for value in arguments]
        if "--system-feature-set" not in strings:
            group = "base"
        else:
            feature_index = strings.index("--system-feature-set")
            if feature_index + 1 >= len(strings):
                raise TaskPlanError(f"汇编用例缺少系统功能集合: {record['id']}")
            feature_set = strings[feature_index + 1]
            group = {
                "bitmanip": "bitmanip",
                "rv32_misaligned": "misaligned",
            }.get(feature_set)
            if group is None:
                raise TaskPlanError(
                    f"汇编用例使用未知系统功能集合: {record['id']} {feature_set}"
                )
        task_id = f"p{profile}/program/asm/{group}/{name}"
        tasks.append(task(task_id, "program", task_id))

    for record in read_cases(ISA_REGISTRY):
        if profile not in record.get("profiles", [3, 4, 5]):
            continue
        name = source_name(record)
        category = str(record.get("category", ""))
        if category == "program.isa.rv32":
            width = "rv32"
        elif category == "program.isa.rv64":
            width = "rv64"
        else:
            raise TaskPlanError(f"指令集用例类别无效: {record.get('id')}")
        task_id = f"p{profile}/program/isa/{width}/{name}"
        tasks.append(task(task_id, "program", task_id))

    if not coverage_min:
        program_records = [
            record
            for record in read_cases(PROGRAM_REGISTRY)
            if record.get("category") in {"program.sort", "program.boundary"}
        ]
        for record in program_records:
            task_id = f"p{profile}/{record['id']}"
            tasks.append(task(task_id, "program", task_id))

    for record in read_cases(BOUNDARY_EXTRA_REGISTRY):
        if profile not in record.get("profiles", [3, 4, 5]):
            continue
        task_id = f"p{profile}/{record['id']}"
        tasks.append(task(task_id, "program", task_id))

    for record in read_cases(X0_REGISTRY):
        if profile not in record.get("profiles", [3, 4, 5]):
            continue
        task_id = f"p{profile}/{record['id']}"
        tasks.append(task(task_id, "program", task_id))

    if include_coverage:
        for suffix, category in (
            ("soc/reference", "soc"),
            ("merge/soc", "merge"),
            ("merge/multi", "merge"),
        ):
            task_id = f"p{profile}/{suffix}"
            tasks.append(task(task_id, category, task_id))
    return tasks


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--stages", default="3 4 5")
    coverage_group = parser.add_mutually_exclusive_group()
    coverage_group.add_argument(
        "--coverage",
        action="store_true",
        help="include SoC reference collection and coverage merge tasks",
    )
    coverage_group.add_argument(
        "--coverage-min",
        action="store_true",
        help="生成只保留覆盖率所需项目的精简任务计划",
    )
    parser.add_argument("--expect-count", type=int)
    args = parser.parse_args()
    profiles = parse_profiles(args.stages)
    include_coverage = args.coverage or args.coverage_min
    tasks = [
        item
        for profile in profiles
        for item in build_profile_tasks(
            profile,
            include_coverage=include_coverage,
            coverage_min=args.coverage_min,
        )
    ]
    if include_coverage and set(profiles) == {3, 4, 5}:
        tasks.append(task("merge/all", "merge", "merge/all"))
    identifiers = [item["id"] for item in tasks]
    duplicates = sorted(
        identifier
        for identifier in set(identifiers)
        if identifiers.count(identifier) > 1
    )
    if duplicates:
        raise TaskPlanError("任务名称重复: " + ", ".join(duplicates))
    if args.expect_count is not None and len(tasks) != args.expect_count:
        raise TaskPlanError(
            f"任务数量为 {len(tasks)}，预期数量为 {args.expect_count}"
        )
    input_digest, input_file_count = regression_input_digest()
    plan_digest = stable_plan_digest(
        profiles,
        tasks,
        input_digest,
        include_coverage,
        args.coverage_min,
    )
    output = args.output.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(
        json.dumps(
            {
                "schema": "alkaid.regression-task-plan.v1",
                "generated_at": datetime.now(timezone.utc)
                .replace(microsecond=0)
                .isoformat(),
                "profiles": list(profiles),
                "coverage": include_coverage,
                "coverage_min": args.coverage_min,
                "task_count": len(tasks),
                "input_digest": input_digest,
                "input_file_count": input_file_count,
                "plan_digest": plan_digest,
                "tasks": tasks,
            },
            indent=2,
            ensure_ascii=False,
        )
        + "\n",
        encoding="utf-8",
    )
    print(f"PASS: task plan count={len(tasks)} output={output}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except TaskPlanError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
