#!/usr/bin/env python3
"""Run the fixed RV64 P5 PERF cache/FIFO regression, preserving real UART output.

This is a one-iteration simulation regression, not an official >=10 s CoreMark
qualification. The score comes from CoreMark itself, never the TB cycle estimate.
"""

import argparse
from datetime import datetime, timezone
from decimal import Decimal
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import signal
import subprocess
import sys
import time


BASELINE_PATH = Path(__file__).resolve().parents[1] / "verif/baselines/coremark_rv64_p5_perf_cachepp.json"
BASELINE = json.loads(BASELINE_PATH.read_text())
FLOOR = Decimal(BASELINE["minimum_iterations_sec"])
CRC = BASELINE["expected_crc"]
CONFIG = {key: str(value) for key, value in BASELINE["config"].items()}
CLOCK_MHZ = int(BASELINE["simulation_clock_mhz"])
SOURCE_PATHS = [
    "Makefile", "make.conf", "deps/hardware-level/Makefile", "deps/hardware-level/src/alkaid",
    "deps/software-level/test/coremark", "deps/software-level/bsp", "c_src",
    "deps/tools/split_memory.sh", "deps/tools/BinToMem.py",
    "verif/baselines/coremark_rv64_p5_perf_cachepp.json",
]


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args])


def source_fingerprint(root):
    """Hash actual build-input bytes, including newly added source files."""
    digest = hashlib.sha256()
    names = git(root, "ls-files", "--cached", "--others", "--exclude-standard", "-z", "--", *SOURCE_PATHS)
    for name in sorted(set(names.split(b"\0"))):
        if not name:
            continue
        path = root / os.fsdecode(name)
        digest.update(name + b"\0")
        digest.update(path.read_bytes() if path.is_file() else b"<missing>")
        digest.update(b"\0")
    return digest.hexdigest()


def toolchain_fingerprint(toolchain):
    """Record the pinned compiler and the actual backend/library used for RV64."""
    gcc = toolchain / "bin/riscv64-unknown-elf-gcc"
    files = [toolchain / "bin" / f"riscv64-unknown-elf-{tool}" for tool in ("gcc", "as", "ld", "objcopy", "objdump")]
    for option in ("-print-prog-name=cc1", "-print-libgcc-file-name"):
        path = subprocess.check_output([
            str(gcc), f"-march={CONFIG['DEFAULT_RISCV_ARCH']}", f"-mabi={CONFIG['DEFAULT_RISCV_ABI']}", option
        ], text=True).strip()
        files.append(Path(path))
    return {
        "gcc_version": subprocess.check_output([str(gcc), "--version"], text=True).splitlines()[0],
        "files": {str(path.resolve()): hashlib.sha256(path.read_bytes()).hexdigest() for path in files},
    }


def parse_output(raw):
    def last(pattern):
        matches = re.findall(pattern, raw, re.MULTILINE)
        return matches[-1] if matches else None

    result = {
        "iterations_sec": last(r"^Iterations/Sec\s*:\s*([0-9.]+)\s*$"),
        "total_ticks": last(r"^Total ticks\s*:\s*(\d+)\s*$"),
        "iterations": last(r"^Iterations\s*:\s*(\d+)\s*$"),
        "total_seconds": last(r"^Total time \(secs\)\s*:\s*([0-9.]+)\s*$"),
        "compiler_version": last(r"^Compiler version\s*:\s*(.+)$"),
        "compiler_flags": last(r"^Compiler flags\s*:\s*(.+)$"),
        "branch_accuracy_percent": last(r"TIMED_BRANCH_SNAPSHOT:.*accuracy=([0-9.]+)%"),
        "crc": {key: last(r"^\[0\]" + key + r"\s*:\s*0x([0-9a-fA-F]+)\s*$") for key in CRC},
        "program_finished": "[INFO] Program finished." in raw,
        "qualification_warning": "Must execute for at least 10 secs" in raw,
    }
    result["official_qualified_result"] = False
    result["measurement_kind"] = "one-iteration simulation regression"
    result["cache_stats_scope"] = "cacheable demand reads from reset through testbench finish; bypasses excluded"
    caches = []
    for line in re.findall(r"^CACHE_RW_STATS:.*$", raw, re.MULTILINE):
        counts = {key: int(value) for key, value in re.findall(r"(\w+)=(\d+)", line)}
        if counts.get("requests", 0):
            counts["hit_percent"] = str(Decimal(100) * counts["hits"] / counts["requests"])
        caches.append(counts)
    result["dcache_stats"] = caches
    if result["iterations_sec"]:
        score = Decimal(result["iterations_sec"])
        result["iterations_per_mhz"] = f"{score / CLOCK_MHZ:.8f}"
        result["score_delta"] = str(score - FLOOR)
    return result


def validate(result, minimum_cache_hit_percent=None):
    errors = []
    if not result["program_finished"]:
        errors.append("CoreMark completion marker missing")
    if result["crc"] != CRC:
        errors.append(f"CRC mismatch: {result['crc']}")
    score = result["iterations_sec"]
    if score is None or Decimal(score) < FLOOR:
        errors.append(f"score {score} below {FLOOR}")
    if result["iterations"] != "1":
        errors.append("regression must execute exactly one iteration")
    if result["branch_accuracy_percent"] is None:
        errors.append("timed branch accuracy missing")
    caches = result["dcache_stats"]
    if not caches and minimum_cache_hit_percent is None:
        return errors
    if len(caches) != 1:
        errors.append(f"expected one DCache statistics record, got {len(caches)}")
    else:
        cache = caches[0]
        if cache.get("entries") != 4096 or cache.get("ways") != 2:
            errors.append("DCache geometry mismatch")
        if cache.get("requests", 0) != cache.get("hits", 0) + cache.get("miss", 0):
            errors.append("cache hit/miss counters do not sum to requests")
        if minimum_cache_hit_percent is not None and Decimal(cache.get("hit_percent", "0")) < minimum_cache_hit_percent:
            errors.append(f"DCache hit percentage {cache.get('hit_percent')} below {minimum_cache_hit_percent}")
    return errors


def stop_group(process):
    """Only terminate the new session created for this script's own make."""
    if process.poll() is not None:
        return
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        process.wait()
        return
    try:
        process.wait(timeout=3)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        process.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-root", type=Path, help="new output directory; existing directories are never overwritten")
    parser.add_argument("--timeout", type=int, default=600, help="build plus run host timeout in seconds")
    parser.add_argument("--compile-jobs", type=int, default=1)
    parser.add_argument("--require-cache-hit-percent", type=Decimal, help="add an independent cache hit floor (e.g. 98); default checks performance/CRC only")
    parser.add_argument("--check-log", type=Path, help="parse and check an existing raw log without starting a simulation")
    args = parser.parse_args()
    if args.require_cache_hit_percent is not None and (
        not args.require_cache_hit_percent.is_finite() or not (0 < args.require_cache_hit_percent <= 100)
    ):
        parser.error("cache hit percentage must be greater than 0 and at most 100")
    if args.check_log:
        result = parse_output(args.check_log.read_text(errors="replace"))
        result["errors"] = validate(result, args.require_cache_hit_percent)
        result["configuration_verified"] = False
        result["verification_scope"] = "log-only; current RTL and configuration are not verified"
        result["raw_log_sha256"] = hashlib.sha256(args.check_log.read_bytes()).hexdigest()
        result["status"] = "FAIL_LOG_ONLY" if result["errors"] else "PASS_LOG_ONLY"
        print(json.dumps(result, indent=2))
        return bool(result["errors"])
    if args.timeout <= 0 or args.compile_jobs <= 0:
        parser.error("timeout and compile jobs must be positive")
    root = Path(__file__).resolve().parents[1]
    revision = git(root, "rev-parse", "HEAD").decode().strip()
    timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    output = (args.output_root or root / "build" / "coremark_rv64_cache_gate" / f"{revision[:8]}_{timestamp}").resolve()
    # flock persists in this wrapper only, with no stale-file PID interpretation.
    (root / "build").mkdir(exist_ok=True)
    lock = (root / "build" / ".coremark_rv64_cache_gate.lock").open("a")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        parser.error("another RV64 cache gate process holds the live execution lock")
    output.mkdir(parents=True, exist_ok=False)
    diff = git(root, "diff", "--binary", "HEAD", "--", *SOURCE_PATHS)
    (output / "source.diff").write_bytes(diff)
    untracked = [os.fsdecode(name) for name in git(
        root, "ls-files", "--others", "--exclude-standard", "-z", "--", *SOURCE_PATHS
    ).split(b"\0") if name]
    source_sha = source_fingerprint(root)
    toolchain = root / "deps/software-level/bin/gcc_open"
    toolchain_info = toolchain_fingerprint(toolchain)
    command = [
        "make", "-C", str(root), "coremark", f"SIM_ROOT_DIR={root}", f"BUILD_DIR={output}",
        "DUMPWAVE=0", "SIM_TOOL=verilator5", "PC_WRITE_TOHOST=0", "BRANCH_STATS=1",
        f"RISCV_GCC_ROOT={toolchain}", "USE_OPEN_GNU_GCC=1", "COMPILE_PREFIX=riscv64-unknown-elf-",
        f"VERILATOR_COMPILE_JOBS={args.compile_jobs}", "SIM_OPTIONS_COMMON=+define+ALKAID_CACHE_STATS",
        "TEST_PLUSARGS=+branch_stats_live +coremark_metric_on_pc",
        *[f"{key}={value}" for key, value in CONFIG.items()],
    ]
    manifest = {
        "revision": revision, "source_sha256": source_sha,
        "source_diff_sha256": hashlib.sha256(diff).hexdigest(), "source_dirty": bool(diff or untracked),
        "untracked_source_files": untracked,
        "toolchain": toolchain_info,
        "source_fingerprint_paths": SOURCE_PATHS, "config": CONFIG,
        "simulation_clock_mhz": CLOCK_MHZ, "score_floor": str(FLOOR), "expected_crc": CRC,
        "require_dcache_hit_percent": str(args.require_cache_hit_percent) if args.require_cache_hit_percent is not None else None,
        "command": command, "started_utc": timestamp,
        "measurement_kind": "one-iteration simulation regression; not an official qualified CoreMark result",
    }
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    (output / "command.txt").write_text(shlex.join(command) + "\n")
    print(f"Output: {output}\nSource SHA256: {source_sha}", flush=True)
    raw_path = output / "coremark_raw_full.log"
    started = time.monotonic()
    complete_at = None
    stop_reason = "natural_exit"
    process = None
    try:
        with raw_path.open("w") as log:
            process = subprocess.Popen(command, cwd=root, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
            print(f"Tracked make/session PID: {process.pid}", flush=True)
            while process.poll() is None:
                raw = raw_path.read_text(errors="replace")
                result = parse_output(raw)
                if result["program_finished"] and result["iterations_sec"] and all(result["crc"].values()):
                    complete_at = complete_at or time.monotonic()
                    # Allow the TB's done-loop $finish to emit final cache stats.
                    # If it does not finish, fail the cache gate rather than invent stats.
                    if time.monotonic() - complete_at > 5:
                        stop_reason = "stopped_after_uart_completion"
                        stop_group(process)
                        break
                if time.monotonic() - started >= args.timeout:
                    stop_reason = "host_timeout"
                    stop_group(process)
                    break
                time.sleep(0.25)
    finally:
        if process is not None:
            stop_group(process)
    result = parse_output(raw_path.read_text(errors="replace"))
    result.update({"revision": revision, "source_sha256": source_sha,
                   "source_diff_sha256": manifest["source_diff_sha256"], "raw_log": str(raw_path),
                   "stop_reason": stop_reason, "process_exit": process.returncode,
                   "elapsed_host_seconds": round(time.monotonic() - started, 3)})
    errors = validate(result, args.require_cache_hit_percent)
    if stop_reason == "host_timeout":
        errors.append("host timeout")
    if source_fingerprint(root) != source_sha:
        errors.append("source files changed during build/run; snapshot is not stable")
    if toolchain_fingerprint(toolchain) != toolchain_info:
        errors.append("toolchain changed during build/run")
    if stop_reason == "natural_exit" and process.returncode != 0:
        errors.append(f"make failed with exit {process.returncode}")
    result["errors"] = errors
    result["status"] = "FAIL" if errors else "PASS_SIMULATION_REGRESSION"
    result["raw_log_sha256"] = hashlib.sha256(raw_path.read_bytes()).hexdigest()
    firmware = output / "coremark_tmp" / "test"
    if firmware.is_file():
        result["firmware_elf_sha256"] = hashlib.sha256(firmware.read_bytes()).hexdigest()
    (output / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps(result, indent=2), flush=True)
    return bool(errors)


if __name__ == "__main__":
    # Ensure a wrapper termination also cleans up only its own make session.
    signal.signal(signal.SIGTERM, lambda signum, frame: sys.exit(128 + signum))
    sys.exit(main())
