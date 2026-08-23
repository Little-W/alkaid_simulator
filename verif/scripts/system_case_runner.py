#!/usr/bin/env python3
"""根据系统配置和文件清单直接编译或运行整核仿真。"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import fcntl
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
from typing import Any

from rtl_case_runner import (
    COVERAGE_METRICS,
    ROOT,
    RUN_SIMV,
    RtlCaseError,
    collect_filelists,
    remove_generated,
    repository_path,
    run_command,
    validate_filelist,
)


DEFAULT_CONFIG = ROOT / "verif" / "tb_conf" / "system_case.json"
BSP_DIR = ROOT / "deps" / "software-level" / "bsp"
BSP_MAKEFILE = BSP_DIR / "bsp.mk"
RTTHREAD_ROOT = ROOT / "deps" / "software-level" / "rt-thread"
RTTHREAD_BSP_DIR = RTTHREAD_ROOT / "bsp"
RTTHREAD_MAKEFILE = RTTHREAD_ROOT / "rt_thread.mk"
RISCV_NM = (
    ROOT
    / "deps"
    / "software-level"
    / "bin"
    / "gcc_open"
    / "bin"
    / "riscv64-unknown-elf-nm"
)
RISCV_READELF = RISCV_NM.with_name("riscv64-unknown-elf-readelf")
RUN_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]*$")
HEX_RE = re.compile(r"^(?:0x)?[0-9a-fA-F]+$")
ASSERTION_FAILURE_RE = re.compile(
    r"(?:^[^\n]*:\s+started at\s+\S+\s+failed at\s+\S+\s*$"
    r"|^Error:\s+\"[^\"]+\",\s+\d+:[^\n]*:\s+at time\s+\S+\s*$"
    r"|^%Error:[^\n]*Assertion failed[^\n]*$)",
    re.IGNORECASE | re.MULTILINE,
)


class SystemCaseError(RuntimeError):
    """表示整核仿真配置或运行参数无效。"""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "action",
        choices=("validate", "compile", "run", "bsp-run", "rtthread-run",
                 "coremark-run", "rtthread-coremark-compare"),
    )
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("--build-root", type=Path, required=True)
    parser.add_argument("--pipeline-stages", type=int, choices=(3, 4, 5), required=True)
    parser.add_argument(
        "--feature-set",
        choices=("base", "bitmanip", "rv32_full", "single_rv32_full",
                 "dual_rv32_full", "single_rv32_perf", "dual_rv32_perf",
                 "single_rv32_perf_noc", "single_rv32_perf_c_hw_noc_sw",
                 "dual_rv32_perf_c_hw_noc_sw",
                 "rv64_full", "rv32_misaligned"),
        default="base",
    )
    parser.add_argument("--precompiled", action="store_true")
    parser.add_argument("--tool", choices=("vcs", "verilator"), default="vcs")
    parser.add_argument("--image-prefix", type=Path)
    parser.add_argument("--tohost")
    parser.add_argument("--run-name", default="alkaid_system")
    parser.add_argument("--focus", default="alkaid_core_system_test")
    parser.add_argument("--timeout-seconds", type=int, default=180)
    parser.add_argument("--debug-arg", action="append", default=[])
    parser.add_argument(
        "--minimum-coremark-score",
        type=float,
        default=0.0,
        help="要求 COREMARK_SMP_SCORE 在 100MHz 下达到的最低 Iterations/Sec",
    )
    parser.add_argument(
        "--minimum-coremark-speedup",
        type=float,
        default=1.70,
        help="同 ISA/flag 的双核 CoreMark 相对单核的最低加速比",
    )
    parser.add_argument(
        "--coremark-profile",
        default="baremetal_p5_perf_tage",
        help="system_case.json 中登记的裸机 CoreMark make 配置",
    )
    parser.add_argument(
        "--rtthread-app",
        choices=("smp_smoke", "coremark_smp"),
        default="smp_smoke",
    )
    parser.add_argument(
        "--rtthread-hart-count",
        type=int,
        choices=(1, 2),
        default=2,
        help="RT-Thread Env 配置、BSP 链接和仿真的 hart 数量",
    )
    parser.add_argument(
        "--bsp-source-dir",
        type=Path,
        help="bsp-run 使用的仓库内裸机程序源码目录",
    )
    parser.add_argument(
        "--bsp-hart-count",
        type=int,
        choices=(1, 2),
        default=1,
        help="bsp-run 编译的 hart 数量",
    )
    return parser.parse_args()


def read_config(path: Path) -> dict[str, Any]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise SystemCaseError(f"无法读取系统配置 {path}: {error}") from error
    if not isinstance(data, dict) or data.get("schema") != "alkaid.system-case.v1":
        raise SystemCaseError(f"系统配置格式无效: {path}")
    return data


def expand(value: str, profile: int) -> str:
    return value.replace("{profile}", str(profile))


def config_digest(
    config_path: Path,
    filelist: Path,
    sources: list[Path],
    profile: int,
    feature_set: str,
    tool: str,
) -> str:
    digest = hashlib.sha256()
    digest.update(
        f"profile={profile}\0feature={feature_set}\0tool={tool}\0".encode("utf-8")
    )
    filelists = sorted(set(collect_filelists(filelist)))
    for path in [config_path, *filelists, *sorted(set(sources))]:
        digest.update(str(path.resolve().relative_to(ROOT)).encode("utf-8"))
        digest.update(b"\0")
        digest.update(path.read_bytes())
        digest.update(b"\0")
    return digest.hexdigest()


def compile_system(
    config: dict[str, Any],
    *,
    config_path: Path,
    build_root: Path,
    profile: int,
    feature_set: str,
    tool: str,
) -> Path:
    filelist_value = config.get("filelist")
    top = config.get("top")
    if not isinstance(filelist_value, str) or not isinstance(top, str):
        raise SystemCaseError("系统配置必须提供 filelist 和 top")
    filelist = repository_path(filelist_value, kind="文件清单")
    sources = validate_filelist(filelist)
    feature_defines = config.get("feature_defines")
    if not isinstance(feature_defines, dict) or not isinstance(
        feature_defines.get(feature_set), list
    ):
        raise SystemCaseError(f"系统配置缺少功能集合 {feature_set}")
    system_build = build_root / "system"
    system_build.mkdir(parents=True, exist_ok=True)
    compile_vdb = system_build / "compile.vdb"
    compile_args = config.get("compile_args", [])
    defines = config.get("defines", [])
    if not isinstance(compile_args, list) or not all(isinstance(item, str) for item in compile_args):
        raise SystemCaseError("compile_args 必须是字符串数组")
    if not isinstance(defines, list) or not all(isinstance(item, str) for item in defines):
        raise SystemCaseError("defines 必须是字符串数组")
    expanded_defines = [expand(item, profile) for item in defines]
    # Feature profiles may intentionally override a common parameter (for
    # example the verified performance BPU). Keep the feature value last
    # without emitting duplicate +define entries.
    for feature_define in feature_defines[feature_set]:
        define_key = feature_define.split("=", 1)[0]
        expanded_defines = [
            item for item in expanded_defines
            if item.split("=", 1)[0] != define_key
        ]
        expanded_defines.append(feature_define)
    manifest_path = system_build / "compile_manifest.json"
    remove_generated(manifest_path, build_root)

    if tool == "vcs":
        simv = system_build / "simv"
        mdir = system_build / "vcs_simv.csrc"
        for path in (simv, system_build / "simv.daidir", compile_vdb, mdir):
            remove_generated(path, build_root)
        mdir.mkdir(parents=True, exist_ok=True)
        command = [
            "vcs",
            "-full64",
            "-sverilog",
            "-timescale=1ns/1ps",
            "-debug_access+all",
            "+vcs+lic+wait",
            "-cm",
            str(config.get("coverage_metrics", COVERAGE_METRICS)),
            "-cm_instr",
            "strict_check",
            f"-Mdir={mdir}",
            "-cm_dir",
            str(compile_vdb),
            "-l",
            str(system_build / "compile.log"),
            *compile_args,
            *("+define+" + item for item in expanded_defines),
            "-f",
            str(filelist),
            "-top",
            top,
            "-o",
            str(simv),
        ]
    else:
        object_dir = system_build / "verilator_obj"
        remove_generated(object_dir, build_root)
        simv = object_dir / f"V{top}"
        command = [
            "verilator",
            "--binary",
            "--timing",
            "--timescale",
            "1ns/1ps",
            "--sv",
            "--Wno-fatal",
            "--Wno-WIDTH",
            "--Wno-CASEINCOMPLETE",
            "--Wno-UNOPTFLAT",
            "--Wno-TIMESCALEMOD",
            "-j",
            "4",
            "--top-module",
            top,
            "--Mdir",
            str(object_dir),
            *("+define+" + item for item in expanded_defines),
            "-f",
            str(filelist),
        ]
    run_command(command, cwd=ROOT, log_path=system_build / "compile_driver.log")
    input_digest = config_digest(
        config_path, filelist, sources, profile, feature_set, tool
    )
    manifest = {
        "schema": "alkaid.system-compile.v1",
        "generated_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "status": "PASS",
        "pipeline_stages": profile,
        "feature_set": feature_set,
        "tool": tool,
        "config": str(config_path),
        "filelist": str(filelist),
        "top": top,
        "source_count": len(set(sources)),
        "input_sha256": input_digest,
        "simv": str(simv),
        "compile_vdb": str(compile_vdb) if tool == "vcs" else "",
    }
    manifest_path.write_text(
        json.dumps(manifest, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    return simv


def require_precompiled(
    config: dict[str, Any],
    *,
    config_path: Path,
    build_root: Path,
    profile: int,
    feature_set: str,
    tool: str,
) -> Path:
    system_build = build_root / "system"
    manifest_path = system_build / "compile_manifest.json"
    if not manifest_path.is_file():
        raise SystemCaseError(
            f"预编译整核仿真器不存在: {manifest_path}; 请先执行 compile"
        )
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    simv_value = manifest.get("simv")
    if not isinstance(simv_value, str):
        raise SystemCaseError(f"预编译清单缺少仿真器路径: {manifest_path}")
    simv = Path(simv_value).resolve()
    try:
        simv.relative_to(build_root.resolve())
    except ValueError as error:
        raise SystemCaseError(f"预编译仿真器超出构建目录: {simv}") from error
    if not simv.is_file():
        raise SystemCaseError(f"预编译仿真器不存在: {simv}")
    if manifest.get("status") != "PASS":
        raise SystemCaseError(f"预编译清单不是通过状态: {manifest_path}")
    if (
        manifest.get("pipeline_stages") != profile
        or manifest.get("feature_set") != feature_set
        or manifest.get("tool") != tool
    ):
        raise SystemCaseError(f"预编译清单的流水线配置或功能集合不匹配: {manifest_path}")
    filelist = repository_path(str(config["filelist"]), kind="文件清单")
    sources = validate_filelist(filelist)
    expected_digest = config_digest(
        config_path, filelist, sources, profile, feature_set, tool
    )
    if manifest.get("input_sha256") != expected_digest:
        raise SystemCaseError(f"预编译清单的源码摘要已失效: {manifest_path}")
    return simv


def run_system(args: argparse.Namespace, config: dict[str, Any], config_path: Path) -> Path:
    if args.image_prefix is None or args.tohost is None:
        raise SystemCaseError("run 必须提供 --image-prefix 和 --tohost")
    if not RUN_NAME_RE.fullmatch(args.run_name):
        raise SystemCaseError("--run-name 只能包含字母、数字、点、下划线和连字符")
    if not HEX_RE.fullmatch(args.tohost):
        raise SystemCaseError("--tohost 必须是十六进制地址")
    if args.timeout_seconds <= 0:
        raise SystemCaseError("--timeout-seconds 必须是正整数")
    build_root = args.build_root.resolve()
    simv = (
        require_precompiled(
            config,
            config_path=config_path,
            build_root=build_root,
            profile=args.pipeline_stages,
            feature_set=args.feature_set,
            tool=args.tool,
        )
        if args.precompiled
        else compile_system(
            config,
            config_path=config_path,
            build_root=build_root,
            profile=args.pipeline_stages,
            feature_set=args.feature_set,
            tool=args.tool,
        )
    )
    image_prefix = args.image_prefix.resolve()
    for suffix in ("_itcm.verilog", "_dtcm.verilog"):
        image = Path(str(image_prefix) + suffix)
        if not image.is_file():
            raise SystemCaseError(f"程序镜像不存在: {image}")
    run_dir = build_root / "system" / "runs" / args.run_name
    run_dir.mkdir(parents=True, exist_ok=True)
    test_vdb = run_dir / "test.vdb"
    remove_generated(test_vdb, build_root)
    debug_args = args.debug_arg or ["+commit_dbg", "+mem_write_dbg"]
    if not all(isinstance(item, str) and item.startswith("+") for item in debug_args):
        raise SystemCaseError("--debug-arg 必须使用加号开头的仿真参数")
    run_log = run_dir / "run.log"
    common_run_args = [
        f"+SYSTEM_FOCUS={args.focus}",
        f"+itcm_init={image_prefix}",
        f"+tohost_addr={args.tohost.removeprefix('0x')}",
        *debug_args,
    ]
    if args.tool == "vcs":
        command = [
            "timeout",
            "--foreground",
            str(args.timeout_seconds),
            str(RUN_SIMV),
            str(simv),
            *common_run_args,
            "+ntb_random_seed=1",
            "-cm",
            str(config.get("coverage_metrics", COVERAGE_METRICS)),
            "-cm_name",
            args.run_name,
            "-cm_dir",
            str(test_vdb),
            "-l",
            str(run_log),
            "-no_save",
        ]
        run_command(command, cwd=run_dir, log_path=run_dir / "driver.log")
    else:
        command = [
            "timeout",
            "--foreground",
            str(args.timeout_seconds),
            "stdbuf",
            "-oL",
            str(simv),
            *common_run_args,
        ]
        run_command(command, cwd=run_dir, log_path=run_log)
    text = run_log.read_text(encoding="utf-8", errors="replace")
    failures = []
    if "RISCV_DV_TOHOST PASS" not in text:
        failures.append("缺少 RISCV_DV_TOHOST PASS")
    if "SYSTEM_CHECK_PASS" not in text:
        failures.append("缺少 SYSTEM_CHECK_PASS")
    if "SYSTEM_CHECK_FAIL" in text:
        failures.append("出现 SYSTEM_CHECK_FAIL")
    if "PC stuck detection" in text:
        failures.append("程序计数器停止变化")
    if ASSERTION_FAILURE_RE.search(text) is not None:
        failures.append("出现 SystemVerilog assertion 失败")
    if args.minimum_coremark_score > 0.0:
        score_match = re.search(
            r"^COREMARK_SMP_SCORE:.*ITERATIONS_PER_SEC_AT_100MHZ=([0-9]+(?:\.[0-9]+)?)$",
            text,
            re.MULTILINE,
        )
        if score_match is None:
            failures.append("缺少 COREMARK_SMP_SCORE")
        elif float(score_match.group(1)) < args.minimum_coremark_score:
            failures.append(
                f"CoreMark 分数 {score_match.group(1)} 低于 "
                f"{args.minimum_coremark_score:.4f}"
            )
    if failures:
        raise SystemCaseError(f"{run_log}: " + "，".join(failures))
    return test_vdb if args.tool == "vcs" else run_log


def build_bsp_program(args: argparse.Namespace) -> tuple[Path, str]:
    """通过仓库 BSP Makefile 构建配置登记的裸机系统程序。"""

    if args.bsp_source_dir is None:
        raise SystemCaseError("bsp-run 必须提供 --bsp-source-dir")
    source_dir = args.bsp_source_dir.resolve()
    try:
        source_dir.relative_to(ROOT)
    except ValueError as error:
        raise SystemCaseError(f"BSP 程序目录必须位于仓库内: {source_dir}") from error
    if not source_dir.is_dir():
        raise SystemCaseError(f"BSP 程序目录不存在: {source_dir}")
    if not any(source_dir.glob("*.c")) and not any(source_dir.glob("*.S")):
        raise SystemCaseError(f"BSP 程序目录没有 C 或汇编源码: {source_dir}")
    if args.bsp_hart_count > 1 and args.feature_set != "dual_rv32_full":
        raise SystemCaseError("双 hart BSP 必须使用 dual_rv32_full 功能集合")

    feature_make_vars = {
        "base": (),
        "bitmanip": ("ENABLE_ZBA=1", "ENABLE_ZBB=1", "ENABLE_ZBS=1", "ENABLE_ZBC=1"),
        "rv32_full": (
            "ENABLE_A=1", "ENABLE_C=1", "ENABLE_ZBA=1", "ENABLE_ZBB=1",
            "ENABLE_ZBS=1", "ENABLE_ZBC=1",
        ),
        "dual_rv32_full": (
            "ENABLE_A=1", "ENABLE_C=1", "ENABLE_ZBA=1", "ENABLE_ZBB=1",
            "ENABLE_ZBS=1", "ENABLE_ZBC=1",
        ),
    }
    if args.feature_set not in feature_make_vars:
        raise SystemCaseError(
            f"bsp-run 暂不支持功能集合 {args.feature_set}; 仅支持 RV32 BSP"
        )

    program_build = args.build_root.resolve() / "program"
    program_build.mkdir(parents=True, exist_ok=True)
    elf = program_build / "main.elf"
    command = [
        "make",
        "-B",
        "-f",
        str(BSP_MAKEFILE),
        f"SIM_ROOT_DIR={ROOT}",
        f"BSP_DIR={BSP_DIR}",
        f"C_SRC_DIR={source_dir}",
        f"BUILD_DIR={program_build}",
        f"TARGET={elf}",
        f"ALKAID_HART_COUNT={args.bsp_hart_count}",
        *feature_make_vars[args.feature_set],
    ]
    run_command(command, cwd=ROOT, log_path=program_build / "build.log")
    if not elf.is_file():
        raise SystemCaseError(f"BSP 构建未生成 ELF: {elf}")
    nm_result = subprocess.run(
        [str(RISCV_NM), "-n", str(elf)],
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )
    (program_build / "nm.log").write_text(nm_result.stdout, encoding="utf-8")
    if nm_result.returncode != 0:
        raise SystemCaseError(f"无法读取 BSP ELF 符号: {program_build / 'nm.log'}")
    tohost_match = re.search(
        r"^([0-9a-fA-F]+)\s+[A-Za-z]\s+tohost$", nm_result.stdout, re.MULTILINE
    )
    if tohost_match is None:
        raise SystemCaseError(f"BSP ELF 缺少 tohost 符号: {elf}")
    return program_build / "main", tohost_match.group(1)


def run_baremetal_coremark(
    args: argparse.Namespace, config: dict[str, Any]
) -> Path:
    """运行配置登记的裸机 CoreMark，并检查性能、ISA、flag 与 CRC 契约。"""

    profiles = config.get("coremark_make_profiles")
    if not isinstance(profiles, dict):
        raise SystemCaseError("系统配置缺少 coremark_make_profiles")
    profile = profiles.get(args.coremark_profile)
    if not isinstance(profile, dict):
        raise SystemCaseError(f"未知 CoreMark 配置 {args.coremark_profile}")

    expected_pipeline = profile.get("pipeline_stages")
    if expected_pipeline != args.pipeline_stages:
        raise SystemCaseError(
            f"CoreMark 配置 {args.coremark_profile} 要求 P{expected_pipeline}，"
            f"当前为 P{args.pipeline_stages}"
        )
    sim_tool = profile.get("sim_tool")
    make_vars = profile.get("make_vars")
    if not isinstance(sim_tool, str) or not sim_tool:
        raise SystemCaseError("CoreMark 配置缺少 sim_tool")
    if args.timeout_seconds <= 0:
        raise SystemCaseError("--timeout-seconds 必须是正整数")
    if not isinstance(make_vars, dict) or not make_vars:
        raise SystemCaseError("CoreMark 配置缺少 make_vars")
    protected_vars = {"BUILD_DIR", "PIPELINE_STAGES", "SIM_TOOL"}
    for key, value in make_vars.items():
        if (
            not isinstance(key, str)
            or re.fullmatch(r"[A-Z][A-Z0-9_]*", key) is None
            or key in protected_vars
            or not isinstance(value, (str, int, float))
        ):
            raise SystemCaseError(f"CoreMark make 变量无效: {key}={value!r}")

    minimum_score = profile.get("minimum_score")
    expected_flags = profile.get("expected_compiler_flags")
    expected_isa = profile.get("expected_elf_isa")
    expected_crcs = profile.get("expected_crcs")
    if not isinstance(minimum_score, (int, float)) or minimum_score <= 0:
        raise SystemCaseError("CoreMark 配置的 minimum_score 必须为正数")
    if not isinstance(expected_flags, str) or not expected_flags:
        raise SystemCaseError("CoreMark 配置缺少 expected_compiler_flags")
    if not isinstance(expected_isa, str) or not expected_isa:
        raise SystemCaseError("CoreMark 配置缺少 expected_elf_isa")
    if not isinstance(expected_crcs, dict) or set(expected_crcs) != {
        "crclist", "crcmatrix", "crcstate", "crcfinal"
    }:
        raise SystemCaseError("CoreMark 配置必须登记四项 expected_crcs")

    build_root = args.build_root.resolve()
    coremark_build = build_root / "coremark"
    coremark_build.mkdir(parents=True, exist_ok=True)
    run_log = build_root / "coremark.log"
    command = [
        "timeout",
        "--foreground",
        str(args.timeout_seconds),
        "make",
        "coremark",
        f"BUILD_DIR={coremark_build}",
        f"SIM_TOOL={sim_tool}",
        f"PIPELINE_STAGES={args.pipeline_stages}",
        *(f"{key}={value}" for key, value in make_vars.items()),
    ]
    run_command(command, cwd=ROOT, log_path=run_log)
    text = run_log.read_text(encoding="utf-8", errors="replace")

    def require_match(pattern: str, description: str) -> re.Match[str]:
        match = re.search(pattern, text, re.MULTILINE)
        if match is None:
            raise SystemCaseError(f"{run_log}: 缺少 {description}")
        return match

    ticks = int(
        require_match(r"^Total ticks\s+:\s+(\d+)$", "Total ticks").group(1)
    )
    score = float(
        require_match(
            r"^Iterations/Sec\s+:\s+([0-9]+(?:\.[0-9]+)?)$",
            "Iterations/Sec",
        ).group(1)
    )
    compiler_flags = " ".join(
        require_match(r"^Compiler flags\s+:\s+(.+)$", "Compiler flags")
        .group(1)
        .split()
    )
    if score < float(minimum_score):
        raise SystemCaseError(
            f"CoreMark 分数 {score:.6f} 低于 {float(minimum_score):.6f}: {run_log}"
        )
    if compiler_flags != " ".join(expected_flags.split()):
        raise SystemCaseError(
            f"CoreMark 编译 flag 漂移: actual={compiler_flags!r}; "
            f"expected={expected_flags!r}"
        )
    if "Program Done Loop Reached" not in text:
        raise SystemCaseError(f"CoreMark 未正常到达结束循环: {run_log}")

    actual_crcs: dict[str, str] = {}
    for name, expected in expected_crcs.items():
        if (
            not isinstance(expected, str)
            or re.fullmatch(r"[0-9a-fA-F]{4}", expected) is None
        ):
            raise SystemCaseError(f"CoreMark 配置 CRC 无效: {name}={expected!r}")
        actual = require_match(
            rf"^\[0\]{re.escape(name)}\s+:\s+0x([0-9a-fA-F]{{4}})$",
            name,
        ).group(1).lower()
        actual_crcs[name] = actual
        if actual != expected.lower():
            raise SystemCaseError(
                f"CoreMark {name} 错误: actual={actual}; expected={expected.lower()}"
            )

    elf = coremark_build / "coremark_tmp" / "test"
    if not elf.is_file():
        raise SystemCaseError(f"CoreMark ELF 不存在: {elf}")
    attributes = subprocess.run(
        [str(RISCV_READELF), "-A", str(elf)],
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )
    attributes_log = build_root / "coremark_elf_attributes.log"
    attributes_log.write_text(attributes.stdout, encoding="utf-8")
    if attributes.returncode != 0:
        raise SystemCaseError(f"无法读取 CoreMark ELF ISA: {attributes_log}")
    isa_match = re.search(r'Tag_RISCV_arch:\s*"([^"]+)"', attributes.stdout)
    if isa_match is None or isa_match.group(1) != expected_isa:
        actual_isa = isa_match.group(1) if isa_match is not None else "<missing>"
        raise SystemCaseError(
            f"CoreMark ELF ISA 漂移: actual={actual_isa}; expected={expected_isa}"
        )

    report = {
        "schema": "alkaid.baremetal-coremark-performance.v1",
        "generated_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "status": "PASS",
        "profile": args.coremark_profile,
        "pipeline_stages": args.pipeline_stages,
        "sim_tool": sim_tool,
        "make_vars": make_vars,
        "ticks": ticks,
        "score_iterations_per_second": score,
        "minimum_score": float(minimum_score),
        "compiler_flags": compiler_flags,
        "elf_isa": isa_match.group(1),
        "crcs": actual_crcs,
        "run_log": str(run_log),
    }
    report_path = build_root / "coremark_report.json"
    report_path.write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    print(
        "COREMARK_PERF_GATE: "
        f"PROFILE={args.coremark_profile} TICKS={ticks} SCORE={score:.6f} "
        f"MINIMUM={float(minimum_score):.6f} ISA={isa_match.group(1)}"
    )
    return report_path


def build_rtthread_program(args: argparse.Namespace) -> tuple[Path, str]:
    """使用 RT-Thread Env/Kconfig 配置并构建登记的 SMP 程序。"""

    if args.rtthread_app == "coremark_smp":
        expected_features = (
            ("single_rv32_perf", "single_rv32_perf_noc",
             "single_rv32_perf_c_hw_noc_sw")
            if args.rtthread_hart_count == 1
            else ("dual_rv32_perf", "dual_rv32_perf_c_hw_noc_sw")
        )
    else:
        expected_features = ((
            "single_rv32_full"
            if args.rtthread_hart_count == 1
            else "dual_rv32_full"
        ),)
    if args.feature_set not in expected_features:
        raise SystemCaseError(
            f"RT-Thread {args.rtthread_hart_count} hart 必须使用 "
            f"{'/'.join(expected_features)} 功能集合"
        )
    enable_c = args.feature_set not in (
        "single_rv32_perf_noc", "single_rv32_perf_c_hw_noc_sw",
        "dual_rv32_perf_c_hw_noc_sw"
    )
    program_build = args.build_root.resolve() / "program"
    program_build.mkdir(parents=True, exist_ok=True)
    elf = program_build / "rtthread.elf"
    env_root = program_build / "env"
    packages_dir = env_root / "packages"
    packages_dir.mkdir(parents=True, exist_ok=True)
    lock_dir = ROOT / "build" / "verif" / ".locks"
    lock_dir.mkdir(parents=True, exist_ok=True)

    # RT-Thread 的 SCons 构建目录位于 BSP 内。通过仓库级锁避免并行登记
    # 用例切换 UP/SMP 选项时互相覆盖对象。Runner 只更改用户选择
    # RT_USING_SMP/RT_CPUS_NR，其余依赖始终由 Env pyconfig 解析。
    with (lock_dir / "rtthread_scons.lock").open("w", encoding="utf-8") as lock:
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        config_path = RTTHREAD_BSP_DIR / ".config"
        rtconfig_path = RTTHREAD_BSP_DIR / "rtconfig.h"
        original_config = config_path.read_text(encoding="utf-8")
        original_rtconfig = rtconfig_path.read_text(encoding="utf-8")
        selected_config = original_config
        if args.rtthread_hart_count == 1:
            selected_config = selected_config.replace(
                "CONFIG_RT_USING_SMP=y", "# CONFIG_RT_USING_SMP is not set"
            ).replace("CONFIG_RT_CPUS_NR=2", "CONFIG_RT_CPUS_NR=1")
        else:
            selected_config = selected_config.replace(
                "# CONFIG_RT_USING_SMP is not set", "CONFIG_RT_USING_SMP=y"
            ).replace("CONFIG_RT_CPUS_NR=1", "CONFIG_RT_CPUS_NR=2")
        config_path.write_text(selected_config, encoding="utf-8")
        try:
            env_command = [
                "env",
                f"ENV_ROOT={env_root}",
                f"PKGS_DIR={packages_dir}",
                f"RTT_ROOT={RTTHREAD_ROOT}",
                f"SIM_ROOT_DIR={ROOT}",
                f"BSP_DIR={BSP_DIR}",
                f"ALKAID_RTTHREAD_ENABLE_C={int(enable_c)}",
                str(ROOT / "verif/scripts/run_rtthread_scons.sh"),
                "--pyconfig-silent",
            ]
            run_command(
                env_command,
                cwd=RTTHREAD_BSP_DIR,
                log_path=program_build / "env_config.log",
            )
            (RTTHREAD_BSP_DIR / ".config.old").unlink(missing_ok=True)
            build_command = [
                "make",
                "-B",
                "-f",
                str(RTTHREAD_MAKEFILE),
                f"SIM_ROOT_DIR={ROOT}",
                f"RT_THREAD_ROOT={RTTHREAD_ROOT}",
                f"BSP_DIR={BSP_DIR}",
                f"BUILD_DIR={program_build}",
                f"TARGET={elf}",
                f"RTTHREAD_APP={args.rtthread_app}",
                f"RTTHREAD_ENABLE_C={int(enable_c)}",
                f"SCONS={ROOT / 'verif/scripts/run_rtthread_scons.sh'}",
            ]
            run_command(
                build_command, cwd=ROOT, log_path=program_build / "build.log"
            )
        finally:
            config_path.write_text(original_config, encoding="utf-8")
            rtconfig_path.write_text(original_rtconfig, encoding="utf-8")
            (RTTHREAD_BSP_DIR / ".config.old").unlink(missing_ok=True)
            fcntl.flock(lock.fileno(), fcntl.LOCK_UN)

    if not elf.is_file():
        raise SystemCaseError(f"RT-Thread 构建未生成 ELF: {elf}")
    nm_result = subprocess.run(
        [str(RISCV_NM), "-n", str(elf)],
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )
    (program_build / "nm.log").write_text(nm_result.stdout, encoding="utf-8")
    if nm_result.returncode != 0:
        raise SystemCaseError(f"无法读取 RT-Thread ELF 符号: {program_build / 'nm.log'}")

    def require_symbol(name: str) -> str:
        match = re.search(
            rf"^([0-9a-fA-F]+)\s+[A-Za-z]\s+{re.escape(name)}$",
            nm_result.stdout,
            re.MULTILINE,
        )
        if match is None:
            raise SystemCaseError(f"RT-Thread ELF 缺少 {name} 符号: {elf}")
        return match.group(1)

    tohost = require_symbol("tohost")
    if not any(item.startswith("+sim_timeout_cycles=")
               for item in args.debug_arg):
        args.debug_arg.append("+sim_timeout_cycles=5000000")
    if args.rtthread_app == "coremark_smp":
        args.debug_arg.extend(
            [
                f"+coremark_start_pc={require_symbol('start_time')}",
                f"+coremark_stop_pc={require_symbol('stop_time')}",
                f"+coremark_thread_count={args.rtthread_hart_count}",
                f"+coremark_total_iterations={args.rtthread_hart_count}",
            ]
        )
    return program_build / "main", tohost


def extract_coremark_metrics(run_log: Path) -> dict[str, Any]:
    text = run_log.read_text(encoding="utf-8", errors="replace")
    match = re.search(
        r"^COREMARK_SMP_SCORE: THREADS=(\d+) ITERATIONS=(\d+) CYCLES=(\d+) "
        r"ITERATIONS_PER_SEC_AT_100MHZ=([0-9]+(?:\.[0-9]+)?)$",
        text,
        re.MULTILINE,
    )
    if match is None:
        raise SystemCaseError(f"缺少 COREMARK_SMP_SCORE: {run_log}")

    def counter_line(prefix: str) -> dict[str, int]:
        line_match = re.search(rf"^{re.escape(prefix)}: (.+)$", text, re.MULTILINE)
        if line_match is None:
            return {}
        return {
            key: int(value)
            for key, value in re.findall(r"([a-z0-9_]+)=([0-9]+)", line_match.group(1))
        }

    thread_count = int(match.group(1))
    cache_config = counter_line("COREMARK_CACHE_CONFIG")
    cache_metrics: dict[str, dict[str, dict[str, int | float]]] = {}
    cache_stats_present = bool(counter_line("TIMED_CACHE_HART0_ICACHE"))
    if cache_stats_present and not cache_config:
        raise SystemCaseError(f"缺少 CoreMark Cache 配置记录: {run_log}")
    for hart in range(thread_count if cache_stats_present else 0):
        hart_metrics: dict[str, dict[str, int | float]] = {}
        for cache_name, log_name in (
            ("icache", "ICACHE"),
            ("lsu_l0_cache", "LSU_L0"),
            ("dcache", "DCACHE"),
        ):
            counters = counter_line(f"TIMED_CACHE_HART{hart}_{log_name}")
            required = {"accesses", "hits", "misses", "forced_sync"}
            if not required.issubset(counters):
                raise SystemCaseError(
                    f"缺少 hart{hart} {cache_name} 计时统计: {run_log}"
                )
            if counters["accesses"] != counters["hits"] + counters["misses"]:
                raise SystemCaseError(
                    f"hart{hart} {cache_name} 命中与未命中计数不一致: {run_log}"
                )
            accesses = counters["accesses"]
            hart_metrics[cache_name] = {
                **counters,
                "hit_rate": counters["hits"] / accesses if accesses else 0.0,
                "forced_sync_rate_per_access": (
                    counters["forced_sync"] / accesses if accesses else 0.0
                ),
            }
        cache_metrics[f"hart{hart}"] = hart_metrics

    cache_aggregate: dict[str, dict[str, int | float]] = {}
    for cache_name in (
        ("icache", "lsu_l0_cache", "dcache")
        if cache_stats_present
        else ()
    ):
        accesses = sum(
            int(hart_metrics[cache_name]["accesses"])
            for hart_metrics in cache_metrics.values()
        )
        hits = sum(
            int(hart_metrics[cache_name]["hits"])
            for hart_metrics in cache_metrics.values()
        )
        misses = sum(
            int(hart_metrics[cache_name]["misses"])
            for hart_metrics in cache_metrics.values()
        )
        forced_sync = sum(
            int(hart_metrics[cache_name]["forced_sync"])
            for hart_metrics in cache_metrics.values()
        )
        cache_aggregate[cache_name] = {
            "accesses": accesses,
            "hits": hits,
            "misses": misses,
            "forced_sync": forced_sync,
            "hit_rate": hits / accesses if accesses else 0.0,
            "forced_sync_rate_per_access": (
                forced_sync / accesses if accesses else 0.0
            ),
        }

    return {
        "threads": thread_count,
        "iterations": int(match.group(2)),
        "cycles": int(match.group(3)),
        "score_iterations_per_second_at_100mhz": float(match.group(4)),
        "timed_lsu": counter_line("TIMED_LSU_DETAIL"),
        "timed_ifu": counter_line("TIMED_IFU_DETAIL"),
        "timed_branch": counter_line("TIMED_BRANCH_METRIC"),
        "timed_branch_mispredict": counter_line("TIMED_BRANCH_MISPRED_METRIC"),
        "timed_cache": {
            "config": cache_config,
            "per_hart": cache_metrics,
            "aggregate": cache_aggregate,
        },
    }


def read_coremark_build_contract(program_build: Path) -> tuple[str, str]:
    build_log = program_build / "build.log"
    text = build_log.read_text(encoding="utf-8", errors="replace")
    match = re.search(r"^COREMARK_COMPILE_CONTRACT=(.+)$", text, re.MULTILINE)
    if match is None:
        raise SystemCaseError(f"缺少 CoreMark 编译契约: {build_log}")
    contract = " ".join(match.group(1).split())

    elf = program_build / "rtthread.elf"
    result = subprocess.run(
        [str(RISCV_READELF), "-A", str(elf)],
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )
    attributes_log = program_build / "elf_attributes.log"
    attributes_log.write_text(result.stdout, encoding="utf-8")
    if result.returncode != 0:
        raise SystemCaseError(f"无法读取 ELF ISA 属性: {attributes_log}")
    isa_match = re.search(r'Tag_RISCV_arch:\s*"([^"]+)"', result.stdout)
    if isa_match is None:
        raise SystemCaseError(f"ELF 缺少 Tag_RISCV_arch: {attributes_log}")
    return contract, isa_match.group(1)


def run_coremark_comparison(
    args: argparse.Namespace, config: dict[str, Any], config_path: Path
) -> Path:
    """使用相同编译/链接 flag 和 ISA 分别运行 UP/SMP CoreMark。"""

    results: dict[str, dict[str, Any]] = {}
    contracts: dict[str, str] = {}
    isa_attributes: dict[str, str] = {}
    for label, hart_count, feature_set in (
        ("up", 1, "single_rv32_perf_c_hw_noc_sw"),
        ("smp", 2, "dual_rv32_perf_c_hw_noc_sw"),
    ):
        run_args = argparse.Namespace(**vars(args))
        run_args.build_root = args.build_root.resolve() / label
        run_args.feature_set = feature_set
        run_args.rtthread_app = "coremark_smp"
        run_args.rtthread_hart_count = hart_count
        run_args.run_name = f"rtthread_coremark_{label}"
        run_args.image_prefix = None
        run_args.tohost = None
        run_args.precompiled = False
        run_args.minimum_coremark_score = 0.0
        run_args.debug_arg = list(args.debug_arg)

        run_args.image_prefix, run_args.tohost = build_rtthread_program(run_args)
        contract, isa = read_coremark_build_contract(
            run_args.build_root / "program"
        )
        run_log = run_system(run_args, config, config_path)
        metrics = extract_coremark_metrics(run_log)
        if not metrics["timed_cache"]["aggregate"]:
            raise SystemCaseError(f"CoreMark {label} 缺少 Cache 计时统计: {run_log}")
        contracts[label] = contract
        isa_attributes[label] = isa
        results[label] = {
            "hart_count": hart_count,
            "feature_set": feature_set,
            "run_log": str(run_log),
            "compile_contract": contract,
            "elf_isa": isa,
            **metrics,
        }

    if contracts["up"] != contracts["smp"]:
        raise SystemCaseError(
            "CoreMark UP/SMP 编译或链接 flag 不一致; "
            f"UP={contracts['up']!r}; SMP={contracts['smp']!r}"
        )
    if isa_attributes["up"] != isa_attributes["smp"]:
        raise SystemCaseError(
            "CoreMark UP/SMP ELF ISA 不一致; "
            f"UP={isa_attributes['up']}; SMP={isa_attributes['smp']}"
        )

    up_cache_config = {
        key: value
        for key, value in results["up"]["timed_cache"]["config"].items()
        if key != "hart_count"
    }
    smp_cache_config = {
        key: value
        for key, value in results["smp"]["timed_cache"]["config"].items()
        if key != "hart_count"
    }
    if up_cache_config != smp_cache_config:
        raise SystemCaseError(
            "CoreMark UP/SMP Cache或乒乓缓存参数不一致; "
            f"UP={up_cache_config}; SMP={smp_cache_config}"
        )

    up_score = results["up"]["score_iterations_per_second_at_100mhz"]
    if up_score < args.minimum_coremark_score:
        raise SystemCaseError(
            f"CoreMark 单核分数 {up_score:.4f} 低于 "
            f"{args.minimum_coremark_score:.4f}"
        )

    speedup = results["smp"]["score_iterations_per_second_at_100mhz"] / results[
        "up"
    ]["score_iterations_per_second_at_100mhz"]
    parallel_efficiency = speedup / 2.0
    cycle_overhead = results["smp"]["cycles"] / results["up"]["cycles"] - 1.0
    if speedup < args.minimum_coremark_speedup:
        raise SystemCaseError(
            f"CoreMark 双核加速比 {speedup:.4f} 低于 "
            f"{args.minimum_coremark_speedup:.4f}"
        )

    report = {
        "schema": "alkaid.coremark-fair-comparison.v1",
        "generated_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "status": "PASS",
        "compile_flags_match": True,
        "elf_isa_match": True,
        "cache_parameters_match": True,
        "minimum_speedup": args.minimum_coremark_speedup,
        "minimum_single_score": args.minimum_coremark_score,
        "speedup": speedup,
        "parallel_efficiency": parallel_efficiency,
        "cycle_overhead": cycle_overhead,
        "results": results,
    }
    report_path = args.build_root.resolve() / "coremark_comparison.json"
    report_path.write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8"
    )
    print(
        "COREMARK_FAIR_COMPARE: "
        f"UP={results['up']['score_iterations_per_second_at_100mhz']:.4f} "
        f"SMP={results['smp']['score_iterations_per_second_at_100mhz']:.4f} "
        f"SPEEDUP={speedup:.4f} EFFICIENCY={parallel_efficiency:.4f} "
        f"CYCLE_OVERHEAD={cycle_overhead:.4f} FLAGS_MATCH=1 ISA_MATCH=1"
    )
    return report_path


def main() -> int:
    args = parse_args()
    config_path = args.config.resolve()
    try:
        config_path.relative_to(ROOT)
        config = read_config(config_path)
        build_root = args.build_root.resolve()
        build_root.mkdir(parents=True, exist_ok=True)
        if args.action == "validate":
            filelist_value = config.get("filelist")
            if not isinstance(filelist_value, str):
                raise SystemCaseError("系统配置必须提供 filelist")
            filelist = repository_path(filelist_value, kind="文件清单")
            sources = validate_filelist(filelist)
            feature_defines = config.get("feature_defines")
            if not isinstance(feature_defines, dict) or not isinstance(
                feature_defines.get(args.feature_set), list
            ):
                raise SystemCaseError(f"系统配置缺少功能集合 {args.feature_set}")
            print(
                f"PASS: system config p{args.pipeline_stages} "
                f"feature={args.feature_set} sources={len(set(sources))}"
            )
        elif args.action == "compile":
            compile_system(
                config,
                config_path=config_path,
                build_root=build_root,
                profile=args.pipeline_stages,
                feature_set=args.feature_set,
                tool=args.tool,
            )
            print(
                f"PASS: system compile tool={args.tool} "
                f"p{args.pipeline_stages} feature={args.feature_set}"
            )
        elif args.action == "bsp-run":
            args.image_prefix, args.tohost = build_bsp_program(args)
            vdb = run_system(args, config, config_path)
            print(
                f"PASS: BSP system run p{args.pipeline_stages} "
                f"harts={args.bsp_hart_count} vdb={vdb}"
            )
        elif args.action == "rtthread-run":
            args.image_prefix, args.tohost = build_rtthread_program(args)
            result = run_system(args, config, config_path)
            print(
                f"PASS: RT-Thread system run tool={args.tool} "
                f"app={args.rtthread_app} p{args.pipeline_stages} result={result}"
            )
        elif args.action == "coremark-run":
            report = run_baremetal_coremark(args, config)
            print(
                f"PASS: bare-metal CoreMark performance gate "
                f"p{args.pipeline_stages} report={report}"
            )
        elif args.action == "rtthread-coremark-compare":
            report = run_coremark_comparison(args, config, config_path)
            print(
                f"PASS: RT-Thread fair CoreMark comparison "
                f"p{args.pipeline_stages} report={report}"
            )
        else:
            vdb = run_system(args, config, config_path)
            print(f"PASS: system run p{args.pipeline_stages} vdb={vdb}")
        return 0
    except (OSError, RtlCaseError, SystemCaseError, json.JSONDecodeError) as error:
        print(f"FAIL: system {args.action}: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
