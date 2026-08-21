#!/usr/bin/env python3
"""读取 verif/tb_conf 中的用例配置，并列出或运行明确选择的验证用例。

配置记录为每个可独立运行的测试提供唯一名称。运行器为每个所选用例建立隔离的构建目录、持久日志、简洁终端状态和受限的主机并行任务。配置命令采用声明式参数，不使用命令行脚本文本；运行器只接受构建目标或仓库内的 Python 程序，并且始终通过参数数组直接启动子进程。
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
import json
import os
from pathlib import Path
import re
import shlex
import string
import subprocess
import sys
import threading
import time
from typing import Any


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
DEFAULT_REGISTRY_DIR = VERIF / "tb_conf"
CASE_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.\-/]*$")
TOP_MODULE_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_$]*$")
FORMATTER = string.Formatter()
PRINT_LOCK = threading.Lock()
PYTHON_BACKEND_SCRIPTS = {
    "program_regress": "verif/scripts/program_regress.py",
    "riscv_dv": "verif/scripts/riscv_dv_regress.py",
    "rtl_case": "verif/scripts/rtl_case_runner.py",
    "system_case": "verif/scripts/system_case_runner.py",
}


class CaseRegistryError(RuntimeError):
    """表示用例配置格式错误或用例选择无效。"""


@dataclass(frozen=True)
class VerificationCase:
    """表示配置文件中一个可独立运行的验证操作。"""

    case_id: str
    category: str
    description: str
    profiles: tuple[int, ...]
    backend: dict[str, Any]
    registry: Path
    execution_scope: str


@dataclass(frozen=True)
class CatalogCase:
    """表示 list_case 输出的一个确定流水线配置和用例组合。"""

    numeric_id: int
    name: str
    case: VerificationCase
    profile: int


@dataclass(frozen=True)
class RunSpec:
    catalog: CatalogCase
    case: VerificationCase
    profile: int
    command: tuple[str, ...]
    build_root: Path
    log_path: Path


@dataclass(frozen=True)
class CaseResult:
    spec: RunSpec
    status: str
    elapsed_seconds: float
    error: str = ""


class ProgressConsole:
    """串行输出简洁状态，并在终端底部保留实时进度行。"""

    def __init__(self, total: int, verbose: bool) -> None:
        self.total = total
        self.verbose = verbose
        self.done = 0
        self.passed = 0
        self.failed = 0
        self.active = 0
        self.started = False

    def _clear_progress(self) -> None:
        if self.started:
            print("\r" + (" " * 160) + "\r", end="", flush=True)
            self.started = False

    def _show_progress(self, *, final: bool = False) -> None:
        filled = 20 if final and self.failed == 0 else min(
            20, 20 * self.done // max(1, self.total)
        )
        bar = "#" * filled + "." * (20 - filled)
        if final:
            label = (
                f"PASS {self.done}/{self.total}"
                if self.failed == 0
                else f"FAIL {self.done}/{self.total}"
            )
        else:
            label = (
                f"done={self.done}/{self.total} pass={self.passed} "
                f"fail={self.failed} active={self.active}"
            )
        print(f"\rCASE_PROGRESS [{bar}] {label}", end="", flush=True)
        self.started = True

    def task_started(self) -> None:
        with PRINT_LOCK:
            self.active += 1
            self._show_progress()

    def detail(self, spec: RunSpec, line: str) -> None:
        if not self.verbose:
            return
        with PRINT_LOCK:
            self._clear_progress()
            prefix = f"[{spec.catalog.numeric_id} {spec.catalog.name}]"
            print(f"{prefix} {line.rstrip()}", flush=True)
            self._show_progress()

    def task_finished(self, result: CaseResult) -> None:
        with PRINT_LOCK:
            self.active = max(0, self.active - 1)
            self.done += 1
            if result.status == "PASS":
                self.passed += 1
            else:
                self.failed += 1
            self._clear_progress()
            line = (
                f"{result.status}: {result.spec.catalog.numeric_id} "
                f"{result.spec.catalog.name} "
                f"({result.elapsed_seconds:.3f}s) log={result.spec.log_path}"
            )
            if result.error:
                line += f" error={result.error}"
            print(line, flush=True)
            self._show_progress()

    def finish(self) -> None:
        with PRINT_LOCK:
            self._clear_progress()
            self._show_progress(final=True)
            print()


def registry_paths(values: list[Path]) -> list[Path]:
    if values:
        paths = [path.resolve() for path in values]
    else:
        paths = []
        for candidate in sorted(DEFAULT_REGISTRY_DIR.glob("*.json")):
            try:
                contents = json.loads(candidate.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as error:
                raise CaseRegistryError(
                    f"cannot inspect registry candidate {candidate}: {error}"
                ) from error
            if (
                isinstance(contents, dict)
                and contents.get("schema")
                == "alkaid.verification-case-registry.v1"
            ):
                paths.append(candidate.resolve())
    if not paths:
        raise CaseRegistryError(
            f"no JSON registry files found under {DEFAULT_REGISTRY_DIR}"
        )
    missing = [str(path) for path in paths if not path.is_file()]
    if missing:
        raise CaseRegistryError("registry file does not exist: " + ", ".join(missing))
    return paths


def validate_backend(backend: Any, registry: Path, case_id: str) -> dict[str, Any]:
    if not isinstance(backend, dict):
        raise CaseRegistryError(f"{registry}: {case_id}: backend must be an object")
    kind = backend.get("type")
    if kind == "rtl_case":
        filelist = backend.get("filelist")
        top = backend.get("top")
        tool = backend.get("tool", "vcs")
        if not isinstance(filelist, str) or not filelist.endswith(".f"):
            raise CaseRegistryError(
                f"{registry}: {case_id}: rtl_case filelist must end in .f"
            )
        if not isinstance(top, str) or TOP_MODULE_RE.fullmatch(top) is None:
            raise CaseRegistryError(
                f"{registry}: {case_id}: rtl_case top module is invalid"
            )
        if tool not in {"vcs", "verilator"}:
            raise CaseRegistryError(
                f"{registry}: {case_id}: rtl_case tool must be vcs or verilator"
            )
        for list_name in (
            "defines",
            "compile_args",
            "run_args",
            "checkers",
            "report_checkers",
            "required_env",
        ):
            value = backend.get(list_name, [])
            if not isinstance(value, list):
                raise CaseRegistryError(
                    f"{registry}: {case_id}: {list_name} must be an array"
                )
        required_env = backend.get("required_env", [])
        if not all(
            isinstance(name, str)
            and re.fullmatch(r"[A-Z][A-Z0-9_]*", name) is not None
            for name in required_env
        ) or len(set(required_env)) != len(required_env):
            raise CaseRegistryError(
                f"{registry}: {case_id}: required_env must be unique uppercase names"
            )
    elif kind == "python" or kind in PYTHON_BACKEND_SCRIPTS:
        script = backend.get("script", PYTHON_BACKEND_SCRIPTS.get(kind))
        arguments = backend.get("args", [])
        if not isinstance(script, str) or not script.endswith(".py"):
            raise CaseRegistryError(
                f"{registry}: {case_id}: python backend script is invalid"
            )
        if not isinstance(arguments, list) or not all(
            isinstance(argument, (str, int, float)) for argument in arguments
        ):
            raise CaseRegistryError(
                f"{registry}: {case_id}: python backend args must be a scalar list"
            )
    else:
        raise CaseRegistryError(
            f"{registry}: {case_id}: unsupported backend type {kind!r}"
        )
    return dict(backend)


def resolve_backend(
    backend: Any,
    presets: Any,
    registry: Path,
    case_id: str,
) -> dict[str, Any]:
    """将配置文件中的公共 RTL 参数与用例专用参数合并。"""

    if not isinstance(backend, dict) or backend.get("type") != "rtl_case":
        return validate_backend(backend, registry, case_id)
    preset_name = backend.get("preset")
    if preset_name is None:
        return validate_backend(backend, registry, case_id)
    if not isinstance(preset_name, str) or not isinstance(presets, dict):
        raise CaseRegistryError(
            f"{registry}: {case_id}: rtl_case preset is invalid"
        )
    preset = presets.get(preset_name)
    if not isinstance(preset, dict):
        raise CaseRegistryError(
            f"{registry}: {case_id}: rtl_case preset {preset_name!r} does not exist"
        )
    merged = {**preset, **backend}
    merged.pop("preset", None)
    merged["type"] = "rtl_case"
    return validate_backend(merged, registry, case_id)


def load_registry(paths: list[Path]) -> list[VerificationCase]:
    cases: list[VerificationCase] = []
    seen_ids: dict[str, Path] = {}
    for path in paths:
        try:
            contents = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as error:
            raise CaseRegistryError(f"cannot read {path}: {error}") from error
        records = contents.get("cases") if isinstance(contents, dict) else None
        if not isinstance(records, list) or not records:
            raise CaseRegistryError(f"{path}: cases must be a nonempty array")
        default_profiles = parse_profiles_from_record(
            contents.get("profiles", contents.get("default_profiles", [3, 4, 5])),
            path,
            "registry",
        )
        rtl_presets = contents.get("rtl_presets", {})
        for record in records:
            if not isinstance(record, dict):
                raise CaseRegistryError(f"{path}: every case must be an object")
            case_id = record.get("id")
            category = record.get("category", "")
            description = record.get("description", "")
            if not isinstance(case_id, str) or not CASE_ID_RE.fullmatch(case_id):
                raise CaseRegistryError(f"{path}: invalid case id {case_id!r}")
            if case_id in seen_ids:
                raise CaseRegistryError(
                    f"duplicate case id {case_id!r} in {path} and {seen_ids[case_id]}"
                )
            if not isinstance(category, str) or not category:
                raise CaseRegistryError(f"{path}: {case_id}: category is required")
            if not isinstance(description, str) or not description:
                raise CaseRegistryError(f"{path}: {case_id}: description is required")
            profiles = parse_profiles_from_record(
                record.get("profiles", list(default_profiles)), path, case_id
            )
            scope = record.get("execution_scope", "isolated")
            if scope not in {"isolated", "profile"}:
                raise CaseRegistryError(
                    f"{path}: {case_id}: execution_scope must be isolated or profile"
                )
            cases.append(
                VerificationCase(
                    case_id=case_id,
                    category=category,
                    description=description,
                    profiles=profiles,
                    backend=resolve_backend(
                        record.get("backend"), rtl_presets, path, case_id
                    ),
                    registry=path,
                    execution_scope=scope,
                )
            )
            seen_ids[case_id] = path
    return sorted(cases, key=lambda case: case.case_id)


def parse_profiles_from_record(
    value: Any, registry: Path, subject: str
) -> tuple[int, ...]:
    if not isinstance(value, list) or not value:
        raise CaseRegistryError(f"{registry}: {subject}: profiles must be a nonempty list")
    if not all(isinstance(profile, int) and profile in (3, 4, 5) for profile in value):
        raise CaseRegistryError(
            f"{registry}: {subject}: profiles must contain only 3, 4, or 5"
        )
    if len(set(value)) != len(value):
        raise CaseRegistryError(f"{registry}: {subject}: profiles contains duplicates")
    return tuple(value)


def build_catalog(cases: list[VerificationCase]) -> list[CatalogCase]:
    """将逻辑用例展开为稳定且便于输入的配置编号。

    数字编号使用“流水线级数乘以 1000 再加顺序号”的规则，名称中也包含相同配置，因此 list_case 输出的任意一列都可以用于运行用例。
    """

    catalog: list[CatalogCase] = []
    for profile in (3, 4, 5):
        supported = [case for case in cases if profile in case.profiles]
        if len(supported) >= 1000:
            raise CaseRegistryError(
                f"profile p{profile} has too many cases for the numeric ID range"
            )
        for ordinal, case in enumerate(supported, start=1):
            catalog.append(
                CatalogCase(
                    numeric_id=profile * 1000 + ordinal,
                    name=f"p{profile}/{case.case_id}",
                    case=case,
                    profile=profile,
                )
            )
    return catalog


def select_catalog(values: list[str], catalog: list[CatalogCase]) -> list[CatalogCase]:
    selectors = split_case_values(values)
    if not selectors:
        raise CaseRegistryError("run requires at least one case ID or name")

    by_numeric_id = {str(entry.numeric_id): entry for entry in catalog}
    by_name = {entry.name: entry for entry in catalog}
    by_logical_name: dict[str, list[CatalogCase]] = {}
    for entry in catalog:
        by_logical_name.setdefault(entry.case.case_id, []).append(entry)

    selected: list[CatalogCase] = []
    missing: list[str] = []
    for selector in selectors:
        entry = by_numeric_id.get(selector) or by_name.get(selector)
        if entry is None and selector in by_logical_name:
            candidates = by_logical_name[selector]
            entry = next(
                (candidate for candidate in candidates if candidate.profile == 5),
                candidates[0],
            )
        if entry is None:
            missing.append(selector)
        elif entry not in selected:
            selected.append(entry)
    if missing:
        raise CaseRegistryError("unknown case ID or name: " + ", ".join(missing))
    return selected


def split_case_values(values: list[str]) -> list[str]:
    return [
        item.strip()
        for value in values
        for item in value.split(",")
        if item.strip()
    ]


def case_slug(case_id: str) -> str:
    return case_id.replace("/", "__")


def format_value(value: str, context: dict[str, str], where: str) -> str:
    try:
        fields = [field for _, field, _, _ in FORMATTER.parse(value) if field]
    except ValueError as error:
        raise CaseRegistryError(f"{where}: invalid placeholder syntax: {error}") from error
    for field in fields:
        if field not in context or any(character in field for character in ".[{"):
            raise CaseRegistryError(f"{where}: unsupported placeholder {{{field}}}")
    try:
        return value.format_map(context)
    except (KeyError, ValueError) as error:
        raise CaseRegistryError(f"{where}: cannot expand placeholders: {error}") from error


def ensure_repository_script(script: str, case: VerificationCase) -> Path:
    path = (ROOT / script).resolve()
    try:
        path.relative_to(ROOT)
    except ValueError as error:
        raise CaseRegistryError(
            f"{case.registry}: {case.case_id}: Python script escapes repository"
        ) from error
    if not path.is_file():
        raise CaseRegistryError(
            f"{case.registry}: {case.case_id}: Python script does not exist: {path}"
        )
    return path


def make_run_spec(
    catalog_case: CatalogCase,
    base_build_root: Path,
    jobs: int,
) -> RunSpec:
    case = catalog_case.case
    profile = catalog_case.profile
    slug = case_slug(case.case_id)
    if case.execution_scope == "profile":
        build_root = base_build_root / f"p{profile}"
    else:
        build_root = base_build_root / "cases" / f"p{profile}" / slug
    build_root = build_root.resolve()
    log_path = (
        base_build_root.resolve()
        / "case_manager"
        / "logs"
        / f"p{profile}"
        / f"{slug}.log"
    )
    context = {
        "profile": str(profile),
        "build_root": str(build_root),
        "base_build_root": str(base_build_root.resolve()),
        "case_id": case.case_id,
        "case_slug": slug,
        "jobs": str(jobs),
    }
    backend = case.backend
    if backend["type"] == "rtl_case":
        script = ensure_repository_script(PYTHON_BACKEND_SCRIPTS["rtl_case"], case)
        command = [
            sys.executable,
            str(script),
            "--registry",
            str(case.registry),
            "--case-id",
            case.case_id,
            "--profile",
            str(profile),
            "--build-root",
            str(build_root),
        ]
    else:
        default_script = PYTHON_BACKEND_SCRIPTS.get(backend["type"])
        script = ensure_repository_script(
            str(backend.get("script", default_script)),
            case,
        )
        command = [sys.executable, str(script)]
        command.extend(
            format_value(str(argument), context, case.case_id)
            for argument in backend.get("args", [])
        )
    return RunSpec(
        catalog=catalog_case,
        case=case,
        profile=profile,
        command=tuple(command),
        build_root=build_root,
        log_path=log_path,
    )


def run_spec(spec: RunSpec, console: ProgressConsole) -> CaseResult:
    console.task_started()
    started = time.monotonic()
    try:
        spec.build_root.mkdir(parents=True, exist_ok=True)
        spec.log_path.parent.mkdir(parents=True, exist_ok=True)
        child_env = os.environ.copy()
        # 独立用例不属于完整回归，因此不能把完整回归的任务事件设置传递给子进程。
        child_env.pop("REGRESSION_TASK_PREFIX", None)
        child_env.pop("REGRESSION_TASK_EVENTS", None)
        child_env.pop("REGRESSION_RESUME", None)
        child_env.pop("REGRESSION_RESUME_STATE", None)
        command_line = shlex.join(spec.command)
        with spec.log_path.open("w", encoding="utf-8") as log:
            log.write(f"+ {command_line}\n")
            log.write(f"+ case={spec.case.case_id} profile={spec.profile}\n")
            log.flush()
            process = subprocess.Popen(
                spec.command,
                cwd=ROOT,
                env=child_env,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                bufsize=1,
            )
            assert process.stdout is not None
            for line in process.stdout:
                log.write(line)
                log.flush()
                console.detail(spec, line)
            return_code = process.wait()
        elapsed = round(time.monotonic() - started, 3)
        return CaseResult(
            spec=spec,
            status="PASS" if return_code == 0 else "FAIL",
            elapsed_seconds=elapsed,
            error="" if return_code == 0 else f"exit={return_code}",
        )
    except OSError as error:
        return CaseResult(
            spec=spec,
            status="FAIL",
            elapsed_seconds=round(time.monotonic() - started, 3),
            error=str(error),
        )


def print_case_list(catalog: list[CatalogCase], as_json: bool) -> None:
    if as_json:
        json.dump(
            [
                {
                    "id": entry.numeric_id,
                    "name": entry.name,
                }
                for entry in catalog
            ],
            sys.stdout,
            indent=2,
            ensure_ascii=False,
        )
        print()
        return
    print("ID\tNAME")
    for entry in catalog:
        print(f"{entry.numeric_id}\t{entry.name}")


def add_registry_option(parser: argparse.ArgumentParser) -> None:
    parser.add_argument(
        "--registry",
        type=Path,
        action="append",
        default=[],
        help="JSON registry file; repeatable (default: every verif/tb_conf/*.json)",
    )


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="list or run registered Alkaid verification cases"
    )
    commands = parser.add_subparsers(dest="command", required=True)
    list_parser = commands.add_parser("list", help="list registered case IDs")
    add_registry_option(list_parser)
    list_parser.add_argument("--json", action="store_true", help="emit JSON")

    run_parser = commands.add_parser("run", help="run one or more case IDs")
    add_registry_option(run_parser)
    run_parser.add_argument(
        "--case",
        action="append",
        default=[],
        help="numeric ID or name; repeat or use comma-separated selectors",
    )
    run_parser.add_argument(
        "--build-root",
        type=Path,
        default=ROOT / "build/verif",
        help="base directory for isolated case build roots and logs",
    )
    run_parser.add_argument(
        "--jobs",
        type=int,
        default=min(8, max(1, os.cpu_count() or 1)),
        help="maximum independently isolated cases running concurrently",
    )
    run_parser.add_argument(
        "--verbose",
        action="store_true",
        help="mirror detailed child output to the terminal as well as its log",
    )
    run_parser.add_argument(
        "--dry-run",
        action="store_true",
        help="validate selection and print argv commands without launching them",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        cases = load_registry(registry_paths(args.registry))
        catalog = build_catalog(cases)
        if args.command == "list":
            try:
                print_case_list(catalog, args.json)
            except BrokenPipeError:
                # 列表被管道下游提前关闭时，按正常截断输出处理。
                return 0
            return 0

        if args.jobs <= 0:
            raise CaseRegistryError("--jobs must be positive")
        selected = select_catalog(args.case, catalog)
        base_build_root = args.build_root.resolve()
        specs = [
            make_run_spec(entry, base_build_root, args.jobs)
            for entry in selected
        ]
        if args.dry_run:
            for spec in specs:
                print(
                    f"DRY_RUN: {spec.catalog.numeric_id} {spec.catalog.name}: "
                    f"{shlex.join(spec.command)}"
                )
            print(f"CASE_DRY_RUN count={len(specs)}")
            return 0

        console = ProgressConsole(total=len(specs), verbose=args.verbose)
        results: list[CaseResult] = []
        with ThreadPoolExecutor(max_workers=min(args.jobs, len(specs))) as executor:
            futures = [executor.submit(run_spec, spec, console) for spec in specs]
            for future in as_completed(futures):
                result = future.result()
                results.append(result)
                console.task_finished(result)
        console.finish()
        failures = [result for result in results if result.status != "PASS"]
        if failures:
            print(
                "FAIL: case run completed with failures: "
                + ", ".join(
                    f"{result.spec.catalog.numeric_id} {result.spec.catalog.name}"
                    for result in failures
                )
            )
            return 1
        print(f"PASS: case run completed; cases={len(results)}/{len(specs)}")
        return 0
    except CaseRegistryError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
