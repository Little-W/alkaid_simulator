#!/usr/bin/env python3
"""Alkaid RV32/RV64 6-LUT 组合逻辑深度 (LTP) 与组合环 (SCC) 审查脚本。

使用 sv2v + Yosys (`abc -fast -lut 6; scc; ltp -noff`) 对 5 个代表性配置进行
一键综合与组合逻辑深度检查：
  - rv32_bm_core            (阈值 <= 10, SCC == 0)
  - rv64_bm_core            (阈值 <= 12, SCC == 0)
  - rv64imac_sup_core       (阈值 <= 12, SCC == 0)
  - rv64imac_sup_sv39_mmu   (阈值 <= 12, SCC == 0)
  - rv64imac_sup_sv39_core  (阈值 <= 12, SCC == 0)
"""

import glob
import os
import re
import shutil
import subprocess
import sys


SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, "..", ".."))
RTL = os.path.join(ROOT, "deps", "hardware-level", "src", "alkaid", "rtl")
CORE_DIR = os.path.join(RTL, "core")
MMU_DIR = os.path.join(RTL, "mmu")
UTILS_DIR = os.path.join(RTL, "utils")
WORK = os.environ.get("LTP_WORK_DIR", os.path.join(ROOT, "build", "ltp_audit"))


def find_sv2v() -> str:
    env_bin = os.environ.get("SV2V")
    if env_bin and os.path.isfile(env_bin):
        return env_bin
    in_path = shutil.which("sv2v")
    if in_path:
        return in_path
    fallback = "/tmp/sv2v_bin/sv2v-Linux/sv2v"
    if os.path.isfile(fallback):
        return fallback
    raise FileNotFoundError("sv2v not found in PATH or SV2V env var")


def main() -> int:
    sv2v_bin = find_sv2v()
    yosys_bin = shutil.which("yosys")
    if not yosys_bin:
        print("Error: yosys not found in PATH", file=sys.stderr)
        return 2

    core_files = sorted(glob.glob(os.path.join(CORE_DIR, "*.sv")))
    mmu_files = sorted(glob.glob(os.path.join(MMU_DIR, "*.sv")))
    utils_files = [
        os.path.join(UTILS_DIR, "gnrl_dff.sv"),
        os.path.join(UTILS_DIR, "reg_wb_fifo.sv"),
        os.path.join(UTILS_DIR, "gnrl_ram_1r1w_async.sv"),
        os.path.join(UTILS_DIR, "gnrl_ram_2r1w_async.sv"),
        os.path.join(UTILS_DIR, "gnrl_ram_4r1w_async.sv"),
    ]
    all_core_srcs = core_files + mmu_files + utils_files

    configs = [
        ("rv32_bm_core", "core_top", all_core_srcs, 10,
         ["XLEN=32", "ENABLE_SUPERVISOR=0", "ENABLE_MMU_SV39=0"],
         {"ENABLE_RV64": 0, "ENABLE_C": 0, "ENABLE_A": 0, "ENABLE_SUPERVISOR": 0, "ENABLE_MMU_SV39": 0}),
        ("rv64_bm_core", "core_top", all_core_srcs, 12,
         ["XLEN=64", "ALKAID_RV64", "ENABLE_SUPERVISOR=0", "ENABLE_MMU_SV39=0"],
         {"ENABLE_RV64": 1, "ENABLE_C": 0, "ENABLE_A": 0, "ENABLE_SUPERVISOR": 0, "ENABLE_MMU_SV39": 0}),
        ("rv64imac_sup_core", "core_top", all_core_srcs, 12,
         ["XLEN=64", "ALKAID_RV64", "ENABLE_C=1", "ALKAID_ENABLE_C", "ENABLE_A=1", "ALKAID_ENABLE_A",
          "ENABLE_SUPERVISOR=1", "ALKAID_ENABLE_SUPERVISOR", "ENABLE_MMU_SV39=0"],
         {"ENABLE_RV64": 1, "ENABLE_C": 1, "ENABLE_A": 1, "ENABLE_SUPERVISOR": 1, "ENABLE_MMU_SV39": 0}),
        ("rv64imac_sup_sv39_mmu", "mmu_top", mmu_files, 12,
         ["XLEN=64", "ALKAID_RV64", "ENABLE_C=1", "ALKAID_ENABLE_C", "ENABLE_A=1", "ALKAID_ENABLE_A",
          "ENABLE_SUPERVISOR=1", "ALKAID_ENABLE_SUPERVISOR", "ENABLE_MMU_SV39=1", "ALKAID_ENABLE_MMU_SV39",
          "ENABLE_TLB_COALESCING=1"],
         {"ENABLE_TLB_COALESCING": 1}),
        ("rv64imac_sup_sv39_core", "core_top", all_core_srcs, 12,
         ["XLEN=64", "ALKAID_RV64", "ENABLE_C=1", "ALKAID_ENABLE_C", "ENABLE_A=1", "ALKAID_ENABLE_A",
          "ENABLE_SUPERVISOR=1", "ALKAID_ENABLE_SUPERVISOR", "ENABLE_MMU_SV39=1", "ALKAID_ENABLE_MMU_SV39",
          "ENABLE_TLB_COALESCING=1"],
         {"ENABLE_RV64": 1, "ENABLE_C": 1, "ENABLE_A": 1, "ENABLE_SUPERVISOR": 1, "ENABLE_MMU_SV39": 1,
          "ENABLE_TLB_COALESCING": 1}),
    ]

    os.makedirs(WORK, exist_ok=True)
    targets = sys.argv[1:] if len(sys.argv) > 1 else [c[0] for c in configs]

    failed = False
    for name, top, srcs, max_ltp, defs, params in configs:
        if name not in targets:
            continue
        v_out = os.path.join(WORK, f"{name}.v")
        cmd_sv2v = [sv2v_bin, f"-I{CORE_DIR}", f"-I{MMU_DIR}"] + [f"-D{d}" for d in defs] + srcs + ["-w", v_out]
        r = subprocess.run(cmd_sv2v, capture_output=True, text=True)
        if r.returncode != 0:
            print(f"[{name}] sv2v FAILED:\n{r.stderr[:2000]}", flush=True)
            failed = True
            continue
        chp = " ".join([f"-set {k} {v}" for k, v in params.items()])
        ys_cmd = (
            f"read_verilog {v_out}; chparam {chp} {top}; hierarchy -check -top {top}; "
            f"proc; flatten; opt; techmap; abc -fast -lut 6; opt_clean; stat; scc; ltp -noff"
        )
        r2 = subprocess.run([yosys_bin, "-p", ys_cmd], capture_output=True, text=True)
        log_out = os.path.join(WORK, f"{name}.log")
        with open(log_out, "w") as f:
            f.write(r2.stdout + "\n" + r2.stderr)
        if r2.returncode != 0:
            print(f"[{name}] yosys FAILED:\n{r2.stderr[-1500:]}", flush=True)
            failed = True
            continue
        out = r2.stdout
        luts = sum(int(m.group(1)) for m in re.finditer(r"^\s+\$(?:lut)\s+(\d+)", out, re.M))
        dffs = sum(int(m.group(1)) for m in re.finditer(r"^\s+\$(?:_)?(?:D|SD|AD|ALD)FF\S*\s+(\d+)", out, re.M))
        scc_m = re.search(r"Found (\d+) SCCs\.", out)
        scc = int(scc_m.group(1)) if scc_m else -1
        ltp_m = re.search(r"Longest topological path in .*? \(length=(\d+)\):", out)
        ltp = int(ltp_m.group(1)) if ltp_m else -1
        ok = (0 <= ltp <= max_ltp) and (scc == 0)
        status = "PASS" if ok else "FAIL"
        if not ok:
            failed = True
        print(
            f"{name:24s} | top={top:8s} | LTP={ltp:3d} (<= {max_ltp:2d}) | "
            f"LUT6={luts:6d} | DFF={dffs:5d} | SCC={scc} | {status}",
            flush=True,
        )

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
