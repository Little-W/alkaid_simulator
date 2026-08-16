#!/usr/bin/env python3
"""构建并运行 RV32IM 裸机程序回归。

指令自检、编译矩阵和定向程序集合共用该运行器。每个源文件都使用当前 Alkaid RV32IM 链接布局进行编译，随后分别在 Spike 参考模型和系统级寄存器传输仿真中执行。通过检查要求程序在结束前写入自检结果，系统测试平台观察到通过状态的 tohost 写入，并且 Spike 与被测设计的八个签名字完全一致。

生成的清单记录每个覆盖率数据库的准确路径，使覆盖率合并步骤能够直接读取程序运行结果，而不需要推测运行名称。
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from collections import deque
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import threading
import time
from typing import Any, Iterable


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
SYSTEM_RUNNER = VERIF / "scripts/system_case_runner.py"
LINKER = VERIF / "riscv_dv/link.ld"
RUNTIME = VERIF / "programs/program_runtime.S"
PROGRAM_INCLUDE = VERIF / "programs"
TOOLCHAIN = ROOT / "deps/software-level/bin/gcc_open/bin"
GCC = TOOLCHAIN / "riscv64-unknown-elf-gcc"
OBJCOPY = TOOLCHAIN / "riscv64-unknown-elf-objcopy"
NM = TOOLCHAIN / "riscv64-unknown-elf-nm"
SPIKE = VERIF / "tools/spike/bin/spike"
SPLIT_MEMORY = ROOT / "deps/tools/split_memory.py"
COMPARE = ROOT / "deps/tools/compare_spike_signature.py"
TERMINAL_OUTPUT = False
PIPELINE_EVENT_LOCK = threading.Lock()

SELF_CHECK_MAGIC = 0x5E1F_C0DE
SOURCE_SUFFIXES = {".c", ".S", ".s"}
TASK_PREFIX_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.\-/]*$")
SPIKE_MEM_RE = re.compile(
    rb"\bmem\s+0x(?P<addr>[0-9a-fA-F]+)\s+0x(?P<data>[0-9a-fA-F]+)"
)


class ProgramError(RuntimeError):
    """表示能够稳定复现的程序构建或执行故障。"""


@dataclass(frozen=True)
class ProgramArtifacts:
    """记录一个程序源文件生成的全部结果文件。"""

    source: str
    source_digest: str
    build_digest: str
    case_dir: str
    elf: str
    image_prefix: str
    spike_log: str
    rtl_log: str
    diff_report: str
    vdb: str
    tohost: str
    selfcheck_result: str
    signature_base: str


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Build and run a self-checking RV32IM program suite"
    )
    sources = parser.add_argument_group("program selection")
    sources.add_argument(
        "--program-dir",
        type=Path,
        action="append",
        default=[],
        help="directory to discover direct .c/.S/.s program sources (repeatable)",
    )
    sources.add_argument(
        "--source",
        type=Path,
        action="append",
        default=[],
        help="explicit .c/.S/.s program source (repeatable)",
    )
    sources.add_argument(
        "--extra-source",
        type=Path,
        action="append",
        default=[],
        help="extra source linked into every program (repeatable)",
    )
    parser.add_argument(
        "--suite",
        default="programs",
        help="stable suite label used for output and RTL run names",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
        help="suite artifact directory (default: <build-root>/programs/<suite>)",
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
        help="Alkaid pipeline profile to elaborate",
    )
    parser.add_argument(
        "--compiler-profile",
        default="O2",
        help="compiler-profile label for the supplied compiler flags",
    )
    parser.add_argument(
        "--cflags",
        action="append",
        default=[],
        help=(
            "one shell-style compiler flag string; repeatable.  When omitted, "
            "-O2 is used.  Use --cflags='-O3 -fno-inline' when the value "
            "starts with a dash"
        ),
    )
    parser.add_argument(
        "--arch",
        default="rv32im_zicsr",
        help="RISC-V ISA passed to GCC and Spike",
    )
    parser.add_argument("--abi", default="ilp32")
    parser.add_argument("--runtime", type=Path, default=RUNTIME)
    parser.add_argument("--linker", type=Path, default=LINKER)
    parser.add_argument("--include-dir", type=Path, default=PROGRAM_INCLUDE)
    parser.add_argument("--compiler", type=Path, default=GCC)
    parser.add_argument("--objcopy", type=Path, default=OBJCOPY)
    parser.add_argument("--nm", type=Path, default=NM)
    parser.add_argument("--spike", type=Path, default=SPIKE)
    parser.add_argument("--rtl-timeout", type=int, default=180)
    parser.add_argument(
        "--jobs",
        type=int,
        default=int(os.environ.get("PROGRAM_JOBS", "3")),
        help="number of program cases to execute in parallel",
    )
    parser.add_argument(
        "--show-output",
        action="store_true",
        help="also print each command's detailed log after it completes",
    )
    parser.add_argument(
        "--signature-words",
        type=int,
        default=8,
        help="number of program_signature words checked against Spike",
    )
    parser.add_argument(
        "--selfcheck-magic",
        type=lambda value: int(value, 0),
        default=SELF_CHECK_MAGIC,
        help="passing value written to program_selfcheck_result",
    )
    parser.add_argument(
        "--compile-only",
        action="store_true",
        help="compile and split images without invoking Spike or VCS",
    )
    parser.add_argument(
        "--system-precompiled",
        action="store_true",
        help=(
            "reuse the system simulator prepared by the parent Make target; "
            "this is required when several suites share one profile build root"
        ),
    )
    parser.add_argument(
        "--system-feature-set",
        choices=("base", "bitmanip", "rv32_full", "rv64_full"),
        default="base",
        help="select the declared system configuration used by this program suite",
    )
    parser.add_argument(
        "--task-prefix",
        default="",
        help=(
            "optional pipeline task prefix, for example p3; completed sources "
            "emit PIPELINE_TASK_PASS/FAIL events below this prefix"
        ),
    )
    return parser.parse_args()


def timestamp() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def program_build_digest(
    args: argparse.Namespace,
    source: Path,
    extra_sources: list[Path],
    program_flags: list[str],
) -> str:
    """计算所有可能改变程序可执行文件或仿真运行名称的输入摘要。

    程序源文件通常会包含测试集合目录中的头文件，例如 sort_harness.h。如果只计算当前编译单元的摘要，修改头文件后仍可能复用旧的覆盖率数据库名称，即使生成的可执行文件已经改变。清单保留源文件摘要用于追查输入，同时使用该完整构建摘要确定结果目录和系统运行名称。
    """

    digest = hashlib.sha256()
    suite_headers = sorted(
        (
            path.resolve()
            for path in source.parent.iterdir()
            if path.is_file() and path.suffix in {".h", ".hh", ".hpp", ".inc"}
        ),
        key=str,
    )
    common_headers = sorted(
        (
            path.resolve()
            for path in args.include_dir.iterdir()
            if path.is_file() and path.suffix in {".h", ".hh", ".hpp", ".inc"}
        ),
        key=str,
    )
    inputs = [
        source.resolve(),
        *sorted((path.resolve() for path in extra_sources), key=str),
        args.runtime.resolve(),
        args.linker.resolve(),
        *common_headers,
        *suite_headers,
    ]
    seen: set[Path] = set()
    for path in inputs:
        if path in seen:
            continue
        seen.add(path)
        digest.update(str(path).encode("utf-8"))
        digest.update(b"\0")
        digest.update(path.read_bytes())
        digest.update(b"\0")
    for value in (args.arch, args.abi, args.compiler_profile, *program_flags):
        digest.update(value.encode("utf-8"))
        digest.update(b"\0")
    return digest.hexdigest()


def json_write(path: Path, contents: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(contents, indent=2, ensure_ascii=False) + "\n")


def command_text(command: Iterable[object]) -> str:
    return shlex.join([str(item) for item in command])


def run_logged(
    command: list[str],
    log_path: Path,
    *,
    timeout: int | None = None,
    env: dict[str, str] | None = None,
) -> None:
    """运行一条主机命令，并将全部输出保存到当前用例日志。"""

    log_path.parent.mkdir(parents=True, exist_ok=True)
    command_line = command_text(command)
    with log_path.open("a", encoding="utf-8") as log:
        log.write(f"+ {command_line}\n")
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
    if TERMINAL_OUTPUT and result.stdout:
        print(result.stdout, end="", flush=True)
    if result.returncode:
        raise ProgramError(
            f"command exited with status {result.returncode}: {command_line}"
        )


def run_spike_signature_trace(
    args: argparse.Namespace,
    elf: Path,
    spike_log: Path,
    driver_log: Path,
    *,
    capture_start: int,
    capture_end: int,
    timeout: int | None,
) -> None:
    """运行 Spike，并且只保留程序完成区域的存储访问记录。

    Spike 的 --log-commits 输出包含每条已经提交的指令，完整排序矩阵可能因此产生数吉字节日志，而架构结果检查只需要程序完成状态写入和签名字。该函数将 Spike 记录发送到标准错误输出并持续读取，只保存与寄存器传输级监视器相同的数据紧耦合存储区间内的存储访问。后续比较仍要求 Spike 和被测设计提供全部签名字；该处理只删除与检查无关的提交记录。
    """

    command = [
        str(args.spike),
        f"--isa={args.arch}",
        "--priv=m",
        "--log-commits",
        "-l",
        "--log=/dev/stderr",
        str(elf),
    ]
    command_line = command_text(command)
    retained = 0
    reader_errors: list[BaseException] = []
    trace_tail: deque[bytes] = deque(maxlen=32)

    spike_log.parent.mkdir(parents=True, exist_ok=True)
    driver_log.parent.mkdir(parents=True, exist_ok=True)
    with driver_log.open("w", encoding="utf-8") as driver, spike_log.open(
        "wb"
    ) as filtered_trace:
        driver.write(f"+ {command_line}\n")
        filtered_trace.write(
            (
                "# Filtered Spike commit trace: retaining memory observations "
                f"in 0x{capture_start:08x}..0x{capture_end:08x}\n"
            ).encode("ascii")
        )
        driver.flush()
        filtered_trace.flush()
        try:
            process = subprocess.Popen(
                command,
                cwd=ROOT,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
            )
        except OSError as error:
            raise ProgramError(
                f"failed to start Spike: {command_line}: {error}"
            ) from error

        def drain_trace() -> None:
            nonlocal retained
            assert process.stdout is not None
            try:
                for line in process.stdout:
                    trace_tail.append(line)
                    match = SPIKE_MEM_RE.search(line)
                    if match is None:
                        continue
                    address = int(match.group("addr"), 16)
                    if capture_start <= address <= capture_end:
                        filtered_trace.write(line)
                        retained += 1
            except BaseException as error:  # Preserve the original process result.
                reader_errors.append(error)

        reader = threading.Thread(target=drain_trace, name="spike-trace-drain")
        reader.start()
        timed_out = False
        try:
            return_code = process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            timed_out = True
            process.kill()
            return_code = process.wait()
        reader.join()
        filtered_trace.flush()
        driver.write(
            "SPIKE_SIGNATURE_CAPTURE "
            f"retained_mem_events={retained} exit_status={return_code}\n"
        )
        if timed_out or return_code != 0 or reader_errors:
            driver.write("Spike terminal trace tail (not retained in spike.log):\n")
            driver.write(b"".join(trace_tail).decode("utf-8", errors="replace"))
            if trace_tail and not trace_tail[-1].endswith(b"\n"):
                driver.write("\n")
        driver.flush()

    if reader_errors:
        raise ProgramError(
            f"failed while filtering Spike trace: {reader_errors[0]}"
        ) from reader_errors[0]
    if timed_out:
        raise subprocess.TimeoutExpired(command, timeout)
    if return_code:
        raise ProgramError(
            f"command exited with status {return_code}: {command_line}"
        )


def symbol_address(nm: Path, elf: Path, symbol: str) -> int:
    output = subprocess.check_output([str(nm), "-n", str(elf)], text=True)
    for line in output.splitlines():
        fields = line.split()
        if len(fields) >= 3 and fields[-1] == symbol:
            try:
                return int(fields[0], 16)
            except ValueError as error:
                raise ProgramError(
                    f"invalid address for {symbol} in {elf}: {line}"
                ) from error
    raise ProgramError(f"required symbol {symbol!r} was not found in {elf}")


def collect_sources(args: argparse.Namespace) -> list[Path]:
    discovered: list[Path] = []
    for directory in args.program_dir:
        directory = directory.resolve()
        if not directory.is_dir():
            raise ProgramError(f"program directory does not exist: {directory}")
        discovered.extend(
            source.resolve()
            for source in sorted(directory.iterdir())
            if source.is_file() and source.suffix in SOURCE_SUFFIXES
        )
    for source in args.source:
        source = source.resolve()
        if not source.is_file() or source.suffix not in SOURCE_SUFFIXES:
            raise ProgramError(f"unsupported program source: {source}")
        discovered.append(source)
    if not discovered:
        raise ProgramError("no program sources selected")

    unique: dict[str, Path] = {}
    for source in discovered:
        name = source.stem
        if name in unique and unique[name] != source:
            raise ProgramError(
                f"duplicate program name {name!r}: {unique[name]} and {source}"
            )
        unique[name] = source
    return [unique[name] for name in sorted(unique)]


def cflags(args: argparse.Namespace) -> list[str]:
    if not args.cflags:
        return ["-O2"]
    return [flag for item in args.cflags for flag in shlex.split(item)]


def safe_name(value: str) -> str:
    result = re.sub(r"[^A-Za-z0-9_]+", "_", value).strip("_")
    if not result:
        raise ProgramError(f"cannot form a run name from {value!r}")
    return result


def normalized_task_prefix(value: str) -> str:
    """检查批量回归进度协议使用的稳定任务前缀。"""

    prefix = value.strip().strip("/")
    if not prefix:
        return ""
    if not TASK_PREFIX_RE.fullmatch(prefix):
        raise ProgramError(
            "--task-prefix may contain only letters, digits, dot, underscore, "
            "dash and slash"
        )
    return prefix


def system_runner_command(args: argparse.Namespace, action: str) -> list[str]:
    """生成系统仿真编译或运行程序的基础参数。"""

    return [
        sys.executable,
        str(SYSTEM_RUNNER),
        action,
        "--pipeline-stages",
        str(args.pipeline_stages),
        "--build-root",
        str(args.build_root.resolve()),
        "--feature-set",
        args.system_feature_set,
    ]


def pipeline_task_id(prefix: str, suite: str, source_name: str) -> str:
    if not prefix:
        return ""
    # 构建目标将优化配置保存在同一个测试集合标识中，例如 sort_O2_noinline；任务计划则将测试类别和配置写成两个路径部分，因此这里保留第一个下划线之后的完整配置名称。
    if suite.startswith("sort_"):
        suite = "sort/" + suite[len("sort_") :]
    elif suite.startswith("boundary_"):
        suite = "boundary/" + suite[len("boundary_") :]
    elif suite.startswith("asm_"):
        suite = "asm/" + suite[len("asm_") :]
    elif suite.startswith("isa_"):
        suite = "isa/" + suite[len("isa_") :]
    return f"{prefix}/program/{suite}/{source_name}"


def emit_pipeline_task(task_id: str, status: str) -> None:
    """为一个程序源文件输出一条可以由进度程序读取的终止事件。

    COMPILED 表示快速排序编译矩阵中的独立任务已经成功完成，因此按通过事件输出并附带状态说明。该事件与面向用户的源文件结果行相互独立，只由 run_pipeline_coverage.py 读取。
    """

    if not task_id:
        return
    event = (
        "RUN"
        if status == "RUN"
        else ("PASS" if status in {"PASS", "COMPILED"} else "FAIL")
    )
    detail = " state=COMPILED" if status == "COMPILED" else ""
    with PIPELINE_EVENT_LOCK:
        print(f"PIPELINE_TASK_{event}: {task_id}{detail}", flush=True)


def require_files(paths: Iterable[Path]) -> None:
    missing = [str(path) for path in paths if not path.is_file()]
    if missing:
        raise ProgramError("missing prerequisites:\n" + "\n".join(missing))


def validate_rtl_log(
    log_path: Path, *, result_addr: int, passing_magic: int
) -> None:
    if not log_path.is_file():
        raise ProgramError(f"RTL log was not created: {log_path}")
    text = log_path.read_text(encoding="utf-8", errors="replace")
    failures: list[str] = []
    if "RISCV_DV_TOHOST PASS" not in text:
        failures.append("missing passing tohost write")
    if "RISCV_DV_TOHOST FAIL" in text:
        failures.append("testbench observed failing tohost data")
    if "PC stuck detection" in text:
        failures.append("PC stuck detector fired")
    result_pattern = re.compile(
        r"MEM_WRITE_DBG\s+addr=0x"
        + re.escape(f"{result_addr:08x}")
        + r"\s+data=0x"
        + re.escape(f"{passing_magic & 0xffff_ffff:08x}")
        + r"\s+strb=0x[fF]\b",
        re.IGNORECASE,
    )
    if not result_pattern.search(text):
        failures.append(
            "missing passing program_selfcheck_result memory write "
            f"at 0x{result_addr:08x}"
        )
    if "SYSTEM_CHECK_PASS" not in text:
        failures.append("missing SYSTEM_CHECK_PASS")
    if "SYSTEM_CHECK_FAIL" in text:
        failures.append("system self-check failed")
    if failures:
        raise ProgramError(f"{log_path}: " + ", ".join(failures))


def compile_program(
    args: argparse.Namespace,
    source: Path,
    case_dir: Path,
    program_flags: list[str],
    extra_sources: list[Path],
) -> tuple[Path, Path, int, int, int]:
    """编译一个程序，并生成指令紧耦合存储和数据紧耦合存储的镜像文件。"""

    compile_log = case_dir / "compile.log"
    elf = case_dir / "program.elf"
    verilog = case_dir / "program.verilog"
    image_prefix = verilog.with_suffix("")
    command = [
        str(args.compiler),
        f"-march={args.arch}",
        f"-mabi={args.abi}",
        "-nostdlib",
        "-nostartfiles",
        "-static",
        "-mcmodel=medany",
        "-fno-pic",
        "-mno-relax",
        "-msmall-data-limit=0",
        "-ffreestanding",
        "-fno-builtin",
        "-fno-common",
        "-ffunction-sections",
        "-fdata-sections",
        *program_flags,
        f"-I{args.include_dir.resolve()}",
        str(source),
        *map(str, extra_sources),
        str(args.runtime.resolve()),
        "-Wl,--gc-sections",
        f"-Wl,-Map,{case_dir / 'program.map'}",
        "-T",
        str(args.linker.resolve()),
        "-lgcc",
        "-o",
        str(elf),
    ]
    run_logged(command, compile_log)
    run_logged(
        [str(args.objcopy), "-O", "verilog", str(elf), str(verilog)],
        compile_log,
    )
    run_logged(
        [sys.executable, str(SPLIT_MEMORY), "--force", str(verilog)],
        compile_log,
    )
    for suffix in ("_itcm.verilog", "_dtcm.verilog"):
        image = case_dir / f"program{suffix}"
        if not image.is_file():
            raise ProgramError(f"memory splitter did not create {image}")
    return (
        elf,
        image_prefix,
        symbol_address(args.nm, elf, "tohost"),
        symbol_address(args.nm, elf, "program_selfcheck_result"),
        symbol_address(args.nm, elf, "program_signature"),
    )


def run_program(
    args: argparse.Namespace,
    source: Path,
    source_digest: str,
    build_digest: str,
    case_dir: Path,
    artifacts: tuple[Path, Path, int, int, int],
) -> ProgramArtifacts:
    elf, image_prefix, tohost, result_addr, signature_base = artifacts
    spike_log = case_dir / "spike.log"
    rtl_driver_log = case_dir / "rtl_driver.log"
    diff_report = case_dir / "spike_rtl_signature.txt"
    run_name = safe_name(
        f"program_{args.suite}_p{args.pipeline_stages}_{source.stem}_"
        f"{build_digest[:12]}"
    )
    vdb = (
        args.build_root.resolve() / "system/runs" / run_name / "test.vdb"
    )
    rtl_log = vdb.parent / "run.log"
    debug_start = min(tohost, result_addr, signature_base)
    debug_end = max(
        tohost + 3,
        result_addr + 3,
        signature_base + args.signature_words * 4 - 1,
    )

    run_spike_signature_trace(
        args,
        elf,
        spike_log,
        case_dir / "spike_driver.log",
        capture_start=debug_start,
        capture_end=debug_end,
        timeout=args.rtl_timeout,
    )

    run_logged(
        [
            *system_runner_command(args, "run"),
            "--precompiled",
            "--image-prefix",
            str(image_prefix),
            "--tohost",
            f"0x{tohost:08x}",
            "--run-name",
            run_name,
            "--focus",
            "alkaid_core_system_test",
            "--debug-arg",
            "+mem_write_dbg",
            "--debug-arg",
            f"+mem_write_start={debug_start:08x}",
            "--debug-arg",
            f"+mem_write_end={debug_end:08x}",
            "--timeout-seconds",
            str(args.rtl_timeout),
        ],
        rtl_driver_log,
        timeout=args.rtl_timeout + 30,
    )
    validate_rtl_log(
        rtl_log, result_addr=result_addr, passing_magic=args.selfcheck_magic
    )
    if not vdb.is_dir():
        raise ProgramError(f"RTL program VDB was not created: {vdb}")
    run_logged(
        [
            sys.executable,
            str(COMPARE),
            "--spike-log",
            str(spike_log),
            "--rtl-log",
            str(rtl_log),
            "--signature-base",
            f"0x{signature_base:08x}",
            "--signature-words",
            str(args.signature_words),
            "--report",
            str(diff_report),
        ],
        case_dir / "diff_driver.log",
    )
    return ProgramArtifacts(
        source=str(source),
        source_digest=source_digest,
        build_digest=build_digest,
        case_dir=str(case_dir),
        elf=str(elf),
        image_prefix=str(image_prefix),
        spike_log=str(spike_log),
        rtl_log=str(rtl_log),
        diff_report=str(diff_report),
        vdb=str(vdb),
        tohost=f"0x{tohost:08x}",
        selfcheck_result=f"0x{result_addr:08x}",
        signature_base=f"0x{signature_base:08x}",
    )


def main() -> int:
    global TERMINAL_OUTPUT
    args = parse_args()
    args.task_prefix = normalized_task_prefix(args.task_prefix)
    if args.jobs <= 0:
        raise ProgramError("--jobs must be positive")
    TERMINAL_OUTPUT = args.show_output
    args.build_root = args.build_root.resolve()
    args.include_dir = args.include_dir.resolve()
    args.runtime = args.runtime.resolve()
    args.linker = args.linker.resolve()
    # 编译工具固定使用当前仓库中的工具目录。这里保留仓库内的绝对路径，不展开其内部目录结构。
    args.compiler = args.compiler.absolute()
    args.objcopy = args.objcopy.absolute()
    args.nm = args.nm.absolute()
    args.spike = args.spike.resolve()
    if args.signature_words <= 0:
        raise ProgramError("--signature-words must be positive")
    suite = safe_name(args.suite)
    if suite != args.suite:
        raise ProgramError(
            f"--suite must contain only letters, digits or underscore: {args.suite!r}"
        )
    sources = collect_sources(args)
    extra_sources = [source.resolve() for source in args.extra_source]
    require_files(
        [
            args.compiler,
            args.objcopy,
            args.nm,
            args.runtime,
            args.linker,
            args.include_dir / "program_check.h",
            SPLIT_MEMORY,
            SYSTEM_RUNNER,
            *extra_sources,
        ]
        + ([] if args.compile_only else [args.spike, COMPARE])
    )
    output = (
        args.output.resolve()
        if args.output is not None
        else args.build_root / "programs" / suite
    )
    output.mkdir(parents=True, exist_ok=True)
    program_root = output / "programs"
    program_root.mkdir(parents=True, exist_ok=True)
    program_flags = cflags(args)

    manifest: dict[str, Any] = {
        "schema": "alkaid.program-regress.v1",
        "created_at": timestamp(),
        "suite": suite,
        "pipeline_stages": args.pipeline_stages,
        "build_root": str(args.build_root),
        "output": str(output),
        "architecture": args.arch,
        "abi": args.abi,
        "compiler": str(args.compiler),
        "compiler_profile": args.compiler_profile,
        "compiler_flags": program_flags,
        "runtime": str(args.runtime),
        "runtime_digest": sha256_file(args.runtime),
        "linker": str(args.linker),
        "linker_digest": sha256_file(args.linker),
        "selfcheck_magic": f"0x{args.selfcheck_magic & 0xffff_ffff:08x}",
        "signature_words": args.signature_words,
        "compile_only": args.compile_only,
        "system_feature_set": args.system_feature_set,
        "programs": [],
        "coverage_vdbs": [],
    }

    master_log = output / "orchestration.log"
    if not args.compile_only and not args.system_precompiled:
        try:
            run_logged(
                system_runner_command(args, "compile"),
                master_log,
            )
        except (ProgramError, subprocess.TimeoutExpired) as error:
            manifest["status"] = "FAIL"
            manifest["error"] = str(error)
            json_write(output / "manifest.json", manifest)
            print(f"FAIL: system compilation failed; manifest {output / 'manifest.json'}")
            return 1

    def process_source(source: Path) -> dict[str, Any]:
        started = time.monotonic()
        source_digest = sha256_file(source)
        build_digest = program_build_digest(
            args, source, extra_sources, program_flags
        )
        case_dir = program_root / source.stem
        case_dir.mkdir(parents=True, exist_ok=True)
        record: dict[str, Any] = {
            "name": source.stem,
            "source": str(source),
            "source_digest": source_digest,
            "build_digest": build_digest,
            "compiler_profile": args.compiler_profile,
            "compiler_flags": program_flags,
            "started_at": timestamp(),
        }
        task_id = pipeline_task_id(args.task_prefix, suite, source.stem)
        if task_id:
            record["pipeline_task_id"] = task_id
        emit_pipeline_task(task_id, "RUN")
        try:
            artifacts = compile_program(
                args, source, case_dir, program_flags, extra_sources
            )
            record["elf"] = str(artifacts[0])
            record["image_prefix"] = str(artifacts[1])
            record["tohost"] = f"0x{artifacts[2]:08x}"
            record["selfcheck_result"] = f"0x{artifacts[3]:08x}"
            record["signature_base"] = f"0x{artifacts[4]:08x}"
            if args.compile_only:
                record["status"] = "COMPILED"
            else:
                result = run_program(
                    args,
                    source,
                    source_digest,
                    build_digest,
                    case_dir,
                    artifacts,
                )
                record.update(asdict(result))
                record["status"] = "PASS"
                manifest["coverage_vdbs"].append(result.vdb)
        except (OSError, ProgramError, subprocess.TimeoutExpired) as error:
            record["status"] = "FAIL"
            record["error"] = str(error)
        record["elapsed_seconds"] = round(time.monotonic() - started, 3)
        record["finished_at"] = timestamp()
        json_write(case_dir / "result.json", record)
        return record

    failures = 0
    completed = 0
    total = len(sources)
    print(f"PROGRAM_PROGRESS 0/{total} [                    ]", flush=True)
    with ThreadPoolExecutor(max_workers=min(args.jobs, total)) as executor:
        futures = [executor.submit(process_source, source) for source in sources]
        for future in as_completed(futures):
            record = future.result()
            manifest["programs"].append(record)
            completed += 1
            failures += int(record["status"] == "FAIL")
            filled = int(20 * completed / total)
            bar = "#" * filled + "." * (20 - filled)
            print(
                f"{record['status']}: {record['name']} "
                f"({record['elapsed_seconds']:.3f}s)"
                f"  | PROGRAM_PROGRESS {completed}/{total} [{bar}]",
                flush=True,
            )
            emit_pipeline_task(str(record.get("pipeline_task_id", "")), str(record["status"]))
    manifest["programs"].sort(key=lambda item: str(item.get("name", "")))

    manifest["status"] = "PASS" if failures == 0 else "FAIL"
    manifest["passed_programs"] = sum(
        1 for result in manifest["programs"] if result["status"] == "PASS"
    )
    manifest["compiled_programs"] = sum(
        1 for result in manifest["programs"] if result["status"] == "COMPILED"
    )
    manifest["failed_programs"] = failures
    manifest["finished_at"] = timestamp()
    json_write(output / "manifest.json", manifest)
    status = "PASS" if failures == 0 else "FAIL"
    print(
        f"{status}: program suite {suite} "
        f"programs={len(sources)} coverage_vdbs={len(manifest['coverage_vdbs'])} "
        f"manifest={output / 'manifest.json'}"
    )
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ProgramError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
