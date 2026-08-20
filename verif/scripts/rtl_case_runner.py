#!/usr/bin/env python3
"""根据用例配置和文件清单直接编译、运行并检查 RTL 用例。"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
from typing import Any


ROOT = Path(__file__).resolve().parents[2]
RUN_SIMV = ROOT / "verif" / "scripts" / "run_simv.sh"
RUN_URG = ROOT / "verif" / "scripts" / "run_urg.sh"
COVERAGE_METRICS = "line+cond+branch+fsm+tgl+assert"
PLACEHOLDER_RE = re.compile(r"\{([A-Za-z_][A-Za-z0-9_]*)\}")
LICENSE_ERROR_RE = re.compile(
    r"license|licensed feature|checkout failed|no valid vcs|lic_error",
    re.IGNORECASE,
)


class RtlCaseError(RuntimeError):
    """表示 RTL 用例配置或执行结果不符合要求。"""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--registry", type=Path, required=True)
    parser.add_argument("--case-id", required=True)
    parser.add_argument("--profile", type=int, choices=(3, 4, 5), required=True)
    parser.add_argument("--build-root", type=Path, required=True)
    parser.add_argument("--validate-only", action="store_true")
    return parser.parse_args()


def read_case(path: Path, case_id: str) -> dict[str, Any]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise RtlCaseError(f"无法读取用例配置 {path}: {error}") from error
    records = data.get("cases") if isinstance(data, dict) else None
    if not isinstance(records, list):
        raise RtlCaseError(f"用例配置缺少 cases 数组: {path}")
    matches = [record for record in records if record.get("id") == case_id]
    if len(matches) != 1:
        raise RtlCaseError(f"用例配置中无法唯一确定 {case_id}: {path}")
    record = dict(matches[0])
    backend = record.get("backend")
    if not isinstance(backend, dict) or backend.get("type") != "rtl_case":
        raise RtlCaseError(f"{case_id} 不是直接 RTL 用例")
    preset_name = backend.get("preset")
    if preset_name is not None:
        presets = data.get("rtl_presets")
        if not isinstance(preset_name, str) or not isinstance(presets, dict):
            raise RtlCaseError(f"{case_id} 的公共参数名称无效")
        preset = presets.get(preset_name)
        if not isinstance(preset, dict):
            raise RtlCaseError(f"{case_id} 引用了不存在的公共参数 {preset_name}")
        backend = {**preset, **backend}
        backend.pop("preset", None)
        backend["type"] = "rtl_case"
    record["backend"] = backend
    return record


def repository_path(value: str, *, kind: str) -> Path:
    path = (ROOT / value).resolve()
    try:
        path.relative_to(ROOT)
    except ValueError as error:
        raise RtlCaseError(f"{kind} 路径超出仓库: {value}") from error
    if kind == "目录":
        if not path.is_dir():
            raise RtlCaseError(f"目录不存在: {path}")
    elif not path.is_file():
        raise RtlCaseError(f"{kind} 不存在: {path}")
    return path


def expand(value: str, context: dict[str, str]) -> str:
    fields = set(PLACEHOLDER_RE.findall(value))
    unknown = sorted(fields - context.keys())
    if unknown:
        raise RtlCaseError(f"配置包含未知占位符: {', '.join(unknown)}")
    return value.format_map(context)


def string_list(value: Any, name: str) -> list[str]:
    if value is None:
        return []
    if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
        raise RtlCaseError(f"{name} 必须是字符串数组")
    return list(value)


def required_environment_context(backend: dict[str, Any]) -> dict[str, str]:
    """Resolve explicitly declared external verification dependencies.

    Source under the repository remains validated through the regular filelist.
    Third-party VIP dependencies are deliberately opt-in per case, so a normal
    module regression neither depends on nor discovers a workstation-local
    installation by accident.
    """

    names = backend.get("required_env", [])
    if not isinstance(names, list) or not all(
        isinstance(name, str) and re.fullmatch(r"[A-Z][A-Z0-9_]*", name)
        for name in names
    ):
        raise RtlCaseError("required_env 必须是大写环境变量名数组")
    if len(set(names)) != len(names):
        raise RtlCaseError("required_env 不能包含重复项")

    context: dict[str, str] = {}
    for name in names:
        value = os.environ.get(name)
        if not value:
            raise RtlCaseError(f"缺少验证依赖环境变量: {name}")
        path = Path(value).expanduser().resolve()
        if not path.is_dir():
            raise RtlCaseError(f"{name} 不是有效目录: {path}")
        context[f"env_{name}"] = str(path)
    return context


def validate_filelist(path: Path, visited: set[Path] | None = None) -> list[Path]:
    """检查文件清单引用，并返回其中的仓库源码文件。"""

    visited = visited or set()
    path = path.resolve()
    if path in visited:
        return []
    visited.add(path)
    sources: list[Path] = []
    for line_number, raw_line in enumerate(
        path.read_text(encoding="utf-8").splitlines(), start=1
    ):
        line = raw_line.split("//", 1)[0].split("#", 1)[0].strip()
        if not line:
            continue
        try:
            tokens = shlex.split(line)
        except ValueError as error:
            raise RtlCaseError(f"{path}:{line_number}: {error}") from error
        index = 0
        while index < len(tokens):
            token = tokens[index]
            if token == "-f":
                index += 1
                if index >= len(tokens):
                    raise RtlCaseError(f"{path}:{line_number}: -f 缺少文件")
                nested = repository_path(tokens[index], kind="文件清单")
                sources.extend(validate_filelist(nested, visited))
            elif token.startswith("-f") and len(token) > 2:
                nested = repository_path(token[2:], kind="文件清单")
                sources.extend(validate_filelist(nested, visited))
            elif token.startswith("+incdir+"):
                for directory in token[len("+incdir+") :].split("+"):
                    repository_path(directory, kind="目录")
            elif token.endswith((".sv", ".v", ".svh", ".vh")):
                sources.append(repository_path(token, kind="源码文件"))
            index += 1
    if not sources:
        raise RtlCaseError(f"文件清单没有源码: {path}")
    return sources


def collect_filelists(path: Path, visited: set[Path] | None = None) -> list[Path]:
    """返回顶层文件清单及其递归引用的全部文件清单。"""

    visited = visited or set()
    path = path.resolve()
    if path in visited:
        return []
    visited.add(path)
    result = [path]
    for line_number, raw_line in enumerate(
        path.read_text(encoding="utf-8").splitlines(), start=1
    ):
        line = raw_line.split("//", 1)[0].split("#", 1)[0].strip()
        if not line:
            continue
        try:
            tokens = shlex.split(line)
        except ValueError as error:
            raise RtlCaseError(f"{path}:{line_number}: {error}") from error
        index = 0
        while index < len(tokens):
            token = tokens[index]
            nested_value: str | None = None
            if token == "-f":
                index += 1
                if index >= len(tokens):
                    raise RtlCaseError(f"{path}:{line_number}: -f 缺少文件")
                nested_value = tokens[index]
            elif token.startswith("-f") and len(token) > 2:
                nested_value = token[2:]
            if nested_value is not None:
                nested = repository_path(nested_value, kind="文件清单")
                result.extend(collect_filelists(nested, visited))
            index += 1
    return result


def remove_generated(path: Path, build_root: Path) -> None:
    resolved = path.resolve()
    try:
        resolved.relative_to(build_root.resolve())
    except ValueError as error:
        raise RtlCaseError(f"拒绝清理构建目录之外的路径: {resolved}") from error
    if resolved.is_dir():
        shutil.rmtree(resolved)
    elif resolved.exists():
        resolved.unlink()


def run_command(command: list[str], *, cwd: Path, log_path: Path) -> None:
    log_path.parent.mkdir(parents=True, exist_ok=True)
    compiler_cache = ROOT / "build" / "verif" / ".ccache"
    compiler_cache_temp = compiler_cache / "tmp"
    compiler_cache_temp.mkdir(parents=True, exist_ok=True)
    environment = os.environ.copy()
    environment["CCACHE_DIR"] = str(compiler_cache)
    environment["CCACHE_TEMPDIR"] = str(compiler_cache_temp)
    try:
        attempts = int(os.environ.get("VCS_LICENSE_RETRIES", "3"))
    except ValueError as error:
        raise RtlCaseError("VCS_LICENSE_RETRIES 必须是整数") from error
    if attempts <= 0:
        raise RtlCaseError("VCS_LICENSE_RETRIES 必须是正整数")
    print("+ " + shlex.join(command), flush=True)
    for attempt in range(1, attempts + 1):
        captured: list[str] = []
        with log_path.open("w", encoding="utf-8") as log:
            if attempt > 1:
                log.write(f"第 {attempt} 次执行\n")
            process = subprocess.Popen(
                command,
                cwd=cwd,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                bufsize=1,
                env=environment,
            )
            assert process.stdout is not None
            for line in process.stdout:
                captured.append(line)
                log.write(line)
                log.flush()
                print(line, end="", flush=True)
            return_code = process.wait()
        if return_code == 0:
            return
        if (
            attempt < attempts
            and LICENSE_ERROR_RE.search("".join(captured)) is not None
        ):
            print(
                f"RETRY: 许可证暂不可用，执行第 {attempt + 1} 次尝试",
                flush=True,
            )
            continue
        raise RtlCaseError(
            f"命令退出状态为 {return_code}: {shlex.join(command)}; 日志={log_path}"
        )


def run_checkers(
    checkers: Any,
    *,
    context: dict[str, str],
    cwd: Path,
    build_root: Path,
) -> None:
    if checkers is None:
        return
    if not isinstance(checkers, list):
        raise RtlCaseError("checkers 必须是数组")
    for checker in checkers:
        if not isinstance(checker, dict):
            raise RtlCaseError("checker 必须是对象")
        checker_type = checker.get("type")
        if checker_type == "python":
            script_value = checker.get("script")
            if not isinstance(script_value, str):
                raise RtlCaseError("Python 检查器缺少 script")
            script = repository_path(script_value, kind="Python 检查器")
            arguments = [
                expand(item, context)
                for item in string_list(checker.get("args"), "checker.args")
            ]
            name = script.stem
            run_command(
                [sys.executable, str(script), *arguments],
                cwd=cwd,
                log_path=build_root / f"check_{name}.log",
            )
        elif checker_type == "regex":
            file_value = checker.get("file")
            pattern = checker.get("pattern")
            if not isinstance(file_value, str) or not isinstance(pattern, str):
                raise RtlCaseError("正则检查器必须提供 file 和 pattern")
            file_path = Path(expand(file_value, context)).resolve()
            try:
                file_path.relative_to(build_root.resolve())
            except ValueError as error:
                raise RtlCaseError(f"正则检查文件超出构建目录: {file_path}") from error
            contents = file_path.read_text(encoding="utf-8", errors="replace")
            if re.search(pattern, contents, re.MULTILINE) is None:
                raise RtlCaseError(f"文件未出现要求的内容: {file_path}: {pattern}")
        else:
            raise RtlCaseError(f"不支持的检查器类型: {checker_type!r}")


def digest_inputs(config_path: Path, filelist: Path, sources: list[Path]) -> str:
    digest = hashlib.sha256()
    for path in [
        config_path,
        *sorted(set(collect_filelists(filelist))),
        *sorted(set(sources)),
    ]:
        relative = path.resolve().relative_to(ROOT)
        digest.update(str(relative).encode("utf-8"))
        digest.update(b"\0")
        digest.update(path.read_bytes())
        digest.update(b"\0")
    return digest.hexdigest()


def run_vcs_case(
    backend: dict[str, Any],
    *,
    filelist: Path,
    context: dict[str, str],
    build_root: Path,
) -> dict[str, str]:
    top = backend["top"]
    coverage_name = backend.get("coverage_name", top)
    simv = build_root / "simv"
    compile_vdb = build_root / "compile.vdb"
    test_vdb = build_root / "test.vdb"
    report_dir = build_root / "report"
    compile_log = build_root / "compile.log"
    run_log = build_root / "run.log"
    mdir = build_root / "vcs_simv.csrc"
    for path in (
        simv,
        Path(f"{simv}.daidir"),
        compile_vdb,
        test_vdb,
        report_dir,
        mdir,
    ):
        remove_generated(path, build_root)
    mdir.mkdir(parents=True, exist_ok=True)
    command = [
        "vcs",
        "-full64",
        "-sverilog",
        "-timescale=1ns/1ps",
        "+vcs+lic+wait",
        "-cm",
        COVERAGE_METRICS,
        "-cm_instr",
        "strict_check",
        f"-Mdir={mdir}",
        "-cm_dir",
        str(compile_vdb),
    ]
    if backend.get("debug_access", False):
        command.append("-debug_access+all")
    command.extend(
        expand(item, context)
        for item in string_list(backend.get("compile_args"), "compile_args")
    )
    for define in string_list(backend.get("defines"), "defines"):
        command.append("+define+" + expand(define, context))
    command.extend(["-f", str(filelist), "-top", top, "-o", str(simv)])
    run_command(command, cwd=ROOT, log_path=compile_log)

    run_args = [
        expand(item, context)
        for item in string_list(backend.get("run_args"), "run_args")
    ]
    sim_command = [
        str(RUN_SIMV),
        str(simv),
        *run_args,
        "-cm",
        COVERAGE_METRICS,
        "-cm_name",
        coverage_name,
        "-cm_dir",
        str(test_vdb),
        "-l",
        str(run_log),
        "-no_save",
    ]
    timeout_seconds = backend.get("timeout_seconds")
    if timeout_seconds is not None:
        if not isinstance(timeout_seconds, int) or timeout_seconds <= 0:
            raise RtlCaseError("timeout_seconds 必须是正整数")
        sim_command = ["timeout", "--foreground", str(timeout_seconds), *sim_command]
    run_command(sim_command, cwd=ROOT, log_path=build_root / "sim_driver.log")

    local_context = {
        **context,
        "simv": str(simv),
        "compile_vdb": str(compile_vdb),
        "test_vdb": str(test_vdb),
        "report_dir": str(report_dir),
        "dashboard": str(report_dir / "dashboard.txt"),
        "compile_log": str(compile_log),
        "run_log": str(run_log),
    }
    run_checkers(
        backend.get("checkers"),
        context=local_context,
        cwd=ROOT,
        build_root=build_root,
    )

    if backend.get("urg", True):
        urg_command = [
            str(RUN_URG),
            "-full64",
            "-dir",
            str(compile_vdb),
            str(test_vdb),
        ]
        hierarchy = backend.get("hierarchy")
        if hierarchy is not None:
            if not isinstance(hierarchy, str):
                raise RtlCaseError("hierarchy 必须是路径字符串")
            hierarchy_path = repository_path(hierarchy, kind="层级文件")
            urg_command.extend(["-hier", str(hierarchy_path)])
        urg_command.extend(["-report", str(report_dir), "-format", "text", "-show", "ratios"])
        run_command(urg_command, cwd=ROOT, log_path=build_root / "urg.log")
        run_checkers(
            backend.get("report_checkers"),
            context=local_context,
            cwd=ROOT,
            build_root=build_root,
        )
    return local_context


def run_verilator_case(
    backend: dict[str, Any],
    *,
    filelist: Path,
    context: dict[str, str],
    build_root: Path,
) -> dict[str, str]:
    top = backend["top"]
    object_dir = build_root / "obj_dir"
    remove_generated(object_dir, build_root)
    command = [
        "verilator",
        "--binary",
        "--timing",
        "--timescale",
        "1ns/1ps",
        "--sv",
        "--Wno-fatal",
        "--top-module",
        top,
        "--Mdir",
        str(object_dir),
    ]
    command.extend(
        expand(item, context)
        for item in string_list(backend.get("compile_args"), "compile_args")
    )
    for define in string_list(backend.get("defines"), "defines"):
        command.append("+define+" + expand(define, context))
    command.extend(["-f", str(filelist)])
    run_command(command, cwd=ROOT, log_path=build_root / "compile.log")
    binary = object_dir / f"V{top}"
    run_log = build_root / "run.log"
    run_command(
        [
            str(binary),
            *[
                expand(item, context)
                for item in string_list(backend.get("run_args"), "run_args")
            ],
        ],
        cwd=ROOT,
        log_path=run_log,
    )
    local_context = {
        **context,
        "simv": str(binary),
        "compile_log": str(build_root / "compile.log"),
        "run_log": str(run_log),
        "report_dir": "",
        "dashboard": "",
        "compile_vdb": "",
        "test_vdb": "",
    }
    run_checkers(
        backend.get("checkers"),
        context=local_context,
        cwd=ROOT,
        build_root=build_root,
    )
    return local_context


def main() -> int:
    args = parse_args()
    registry = args.registry.resolve()
    try:
        registry.relative_to(ROOT)
    except ValueError as error:
        print(f"FAIL: 用例配置超出仓库: {registry}", file=sys.stderr)
        return 2
    try:
        record = read_case(registry, args.case_id)
        if args.profile not in record.get("profiles", [3, 4, 5]):
            raise RtlCaseError(f"{args.case_id} 不支持 p{args.profile}")
        backend = record["backend"]
        filelist_value = backend.get("filelist")
        top = backend.get("top")
        tool = backend.get("tool", "vcs")
        if not isinstance(filelist_value, str) or not filelist_value.endswith(".f"):
            raise RtlCaseError("直接 RTL 用例必须提供 .f 文件清单")
        if not isinstance(top, str) or re.fullmatch(r"[A-Za-z_][A-Za-z0-9_$]*", top) is None:
            raise RtlCaseError("直接 RTL 用例必须提供合法的顶层模块名")
        if tool not in {"vcs", "verilator"}:
            raise RtlCaseError(f"不支持的 RTL 工具: {tool}")
        build_root = args.build_root.resolve()
        build_root.mkdir(parents=True, exist_ok=True)
        filelist = repository_path(filelist_value, kind="文件清单")
        sources = validate_filelist(filelist)
        context = {
            "root": str(ROOT),
            "profile": str(args.profile),
            "pipeline_stage_define": (
                "PIPELINE_STAGES_3"
                if args.profile == 3
                else "PIPELINE_STAGES_NON3"
            ),
            "build_root": str(build_root),
            "case_id": args.case_id,
        }
        context.update(required_environment_context(backend))
        if args.validate_only:
            print(
                f"PASS: {args.case_id} p{args.profile} 配置有效，"
                f"源码文件数量为 {len(set(sources))}"
            )
            return 0
        remove_generated(build_root / "manifest.json", build_root)
        result_context = (
            run_vcs_case(
                backend,
                filelist=filelist,
                context=context,
                build_root=build_root,
            )
            if tool == "vcs"
            else run_verilator_case(
                backend,
                filelist=filelist,
                context=context,
                build_root=build_root,
            )
        )
        manifest = {
            "schema": "alkaid.rtl-case-result.v1",
            "generated_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
            "status": "PASS",
            "case_id": args.case_id,
            "profile": args.profile,
            "tool": tool,
            "registry": str(registry),
            "filelist": str(filelist),
            "top": top,
            "input_sha256": digest_inputs(registry, filelist, sources),
            "source_count": len(set(sources)),
            "outputs": result_context,
        }
        (build_root / "manifest.json").write_text(
            json.dumps(manifest, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        print(f"PASS: {args.case_id} p{args.profile}")
        return 0
    except (OSError, RtlCaseError, subprocess.SubprocessError) as error:
        print(f"FAIL: {args.case_id} p{args.profile}: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
