#!/usr/bin/env python3
"""合并已经通过的模块级与系统级覆盖率数据库。

产品配置版本使用单独编译的片上系统寄存器传输级数据库作为参考设计，只保留产品配置中的设计模块；多配置版本则保留各参数配置、测试平台和功能覆盖定义。
"""

from __future__ import annotations

import argparse
from collections import defaultdict
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

from generate_owned_soc_hierarchy import (
    Instance as HierarchyInstance,
    is_external_peripheral_source,
    read_instances as read_hierarchy_instances,
)
from generate_soc_line_waivers import waiver_evidence_targets_for_pipeline
from rtl_case_runner import (
    digest_inputs as rtl_case_digest_inputs,
    read_case as read_rtl_case,
    repository_path as rtl_repository_path,
    validate_filelist as validate_rtl_filelist,
)


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
BUILD = Path(os.environ.get("VERIF_BUILD_ROOT", ROOT / "build/verif")).resolve()
PIPELINE_STAGES = int(os.environ.get("PIPELINE_STAGES", "5"))
RTL_ROOT = ROOT / "deps/hardware-level/src/alkaid/rtl"
RUN_URG = VERIF / "scripts/run_urg.sh"
COVERAGE_CHECK = VERIF / "scripts/check_urg_coverage.py"
EXU_CHECK = VERIF / "scripts/check_exu_feature.py"
DIRECTED_CHECK = VERIF / "scripts/check_coverage_directed.py"
NON_DEAD_LINE_CHECK = (
    VERIF / "scripts/check_non_dead_line_coverage.py"
)
SOC_WAIVER_GENERATOR = VERIF / "scripts/generate_soc_line_waivers.py"
SOC_HIER_GENERATOR = VERIF / "scripts/generate_owned_soc_hierarchy.py"
SOC_HIER_TOP = "alkaid_soc_top"
SOC_HIER_FILENAME = "owned_soc.cm_hier"
SOC_HIER_AUDIT_FILENAME = "owned_soc_hierarchy.json"
SOC_VERDI_HIER_FILENAME = "verdi_soc.cm_hier"
SOC_IMPORT_AUDIT_FILENAME = "owned_soc_import_roots.json"
SOC_REFERENCE = BUILD / "coverage/soc_reference"
DIRECTED_CASE_MINIMUMS = {
    "reg_wb_fifo": 11,
    "ifu_axi_master": 6,
    "dispatch_pipe": 3,
    "dispatch": 2,
    "dispatch_hot_cache": 17,
    "hdu": 7,
    "sbpu": 12,
    "enhanced_bpu": 10,
    "axi2apb": 1,
    "axi_buffer_cache": 1,
    "axi_buffer_cache_overlap": 1,
    "axi_interconnect": 1,
    "axi_interconnect_p2": 1,
    "clint_mmio": 1,
    "gnrl_ram_axi": 1,
    "ifu_c_stream": 1,
    "ifu_enhanced_recovery": 1,
    "jyd_perip": 1,
    "owned_leaf": 1,
    "pdram_axi": 1,
    "plic_mmio": 1,
    "recovery_interface": 1,
    "simple_axi_ram": 1,
}
DIRECTED_CASE_MODULES = {
    "reg_wb_fifo": ("reg_wb_fifo",),
    "ifu_axi_master": ("ifu_axi_master",),
    "dispatch_pipe": ("dispatch_pipe", "hot_cache_pending_match"),
    "dispatch": ("dispatch",),
    "dispatch_hot_cache": ("dispatch",),
    "hdu": ("hdu",),
    "sbpu": ("sbpu",),
    "enhanced_bpu": ("enhanced_bpu",),
    "axi2apb": ("axi2apb",),
    "axi_buffer_cache": (
        "alkaid_axi_pingpong_stage",
        "axi_pingpong_pipeline",
        "axi_lite_read_pingpong",
        "axi_lite_pingpong",
        "axi_lite_cache",
        "axi_lite_rw_cache",
        "axi_lite_ro_cache",
        "axi_lite_cache_outstanding_fifo",
    ),
    "axi_buffer_cache_overlap": (
        "axi_lite_cache",
        "axi_lite_ro_cache",
        "axi_lite_cache_outstanding_fifo",
    ),
    "axi_interconnect": ("axi_interconnect",),
    "axi_interconnect_p2": ("axi_interconnect",),
    "clint_mmio": ("clint_swi", "clint"),
    "gnrl_ram_axi": ("gnrl_ram_axi",),
    "ifu_c_stream": ("ifu_c_stream",),
    "ifu_enhanced_recovery": ("ifu",),
    "jyd_perip": ("jyd_perip_apb", "jyd_display_seg", "jyd_seg7"),
    "owned_leaf": (
        "bus_trans_cnt",
        "gnrl_ram",
        "gnrl_ram_pseudo_dual",
        "gnrl_ram_4r1w_async",
        "reg_wb_ticket_fifo",
        "e203_clkgate",
    ),
    "pdram_axi": (
        "pdram_axi_controller",
        "gnrl_ram_pseudo_dual_axi",
        "gnrl_ram_pseudo_dual",
    ),
    "plic_mmio": ("plic", "plic_top"),
    "recovery_interface": ("exu_bru", "ifu_ifetch"),
    "simple_axi_ram": ("simple_axi_ram",),
}
DIRECTED_CASE_TOPS = {
    name: f"{name}_cov_tb" for name in DIRECTED_CASE_MINIMUMS
}
DIRECTED_CASE_TOPS.update(
    {
        "axi_buffer_cache_overlap": "axi_buffer_cache_cov_tb",
        "axi_interconnect_p2": "axi_interconnect_cov_tb",
    }
)
DIRECTED_CASE_CHECK_MODULES = {
    "axi_buffer_cache_overlap": "axi_buffer_cache",
    "axi_interconnect_p2": "axi_interconnect",
}
MUL_RV64_MINIMUM = 55
MUL_AREA_RECOVERY_MINIMUM = 7
MUL_RV32_SINGLE_MINIMUM = 2
RVC_RV64_MINIMUM = 7
PERF_PROBE_MINIMUM = 20
SOC_WAIVER_METRICS = ("line", "cond", "branch", "fsm", "tgl", "assert")
SOC_WAIVER_METRIC_ARG = "+".join(SOC_WAIVER_METRICS)
# 产品报告和 Verdi 还要显示功能覆盖组；功能覆盖组不属于排除列表。
SOC_REPORT_METRIC_ARG = SOC_WAIVER_METRIC_ARG + "+group"

# merge_all 使用固定的裸机程序清单。该清单直接保存在覆盖率合并程序中，不从可覆盖的构建变量推导，从而防止缩小后的开发矩阵被当作最终 p3、p4 和 p5 覆盖率输入；开发目标和聚焦测试不会启用这项完整性检查。
PROGRAM_REGRESS_SCHEMA = "alkaid.program-regress.v1"
FINAL_PROGRAM_MATRIX_PROFILES = (
    "O0",
    "O1",
    "O2",
    "O3",
    "Os",
    "Og",
    "O2_noinline",
    "O3_app_unroll",
)
FINAL_PROGRAM_PROFILE_FLAGS = {
    "O0": ("-O0",),
    "O1": ("-O1",),
    "O2": ("-O2",),
    "O3": ("-O3",),
    "Os": ("-Os",),
    "Og": ("-Og",),
    "O2_noinline": ("-O2", "-fno-inline", "-fno-inline-functions"),
    "O3_app_unroll": ("-O3", "-funroll-loops"),
}
FINAL_PROGRAM_SOURCES = {
    "sort": {
        "bubble_sort": VERIF / "programs/sort/bubble_sort.c",
        "heap_sort": VERIF / "programs/sort/heap_sort.c",
        "insertion_sort": VERIF / "programs/sort/insertion_sort.c",
        "merge_sort": VERIF / "programs/sort/merge_sort.c",
        "quick_sort": VERIF / "programs/sort/quick_sort.c",
        "radix_sort": VERIF / "programs/sort/radix_sort.c",
        "selection_sort": VERIF / "programs/sort/selection_sort.c",
        "shell_sort": VERIF / "programs/sort/shell_sort.c",
    },
}
# 下列固定清单分别描述明确的 C 极限条件集合和汇编集合。独立的 limit 清单用于确认 22 个命名程序在 O2 配置下全部完成。
FINAL_PROGRAM_SOURCES.update(
    {
        "boundary": {
            name: VERIF / "programs/boundary" / f"{name}.c"
            for name in (
                "alu_edges",
                "branch_predictor_pressure",
                "completion_broadcast_edges",
                "completion_concurrency_edges",
                "csr_counter_edges",
                "csr_trap_edges",
                "early_alu_edges",
                "ebreak_trap_edges",
                "exception_stress",
                "hazard_edges",
                "hot_token_edges",
                "lsu_queue_token_edges",
                "memory_edges",
                "mmio_dtcm_order_edges",
                "muldiv_edges",
                "pipeline_drain_edges",
                "pipeline_edges",
                "producer_token_edges",
                "trap_lsu_token_edges",
                "trap_pipeline_edges",
                "writeback_pressure",
            )
        },
        "boundary_extra": {
            name: VERIF / "programs/boundary" / f"{name}.c"
            for name in (
                "alu_branch_edges",
                "csr_edges",
                "dependency_memory_edges",
            )
        },
        "boundary_extra_bitmanip": {
            "bitmanip_pressure": VERIF / "programs/boundary/bitmanip_pressure.c"
        },
        "limit": {
            name: VERIF / "programs/boundary" / f"{name}.c"
            for name in (
                "alu_edges",
                "branch_predictor_pressure",
                "completion_broadcast_edges",
                "completion_concurrency_edges",
                "coverage_closure_edges",
                "csr_counter_edges",
                "csr_trap_edges",
                "early_alu_edges",
                "ebreak_trap_edges",
                "exception_stress",
                "hazard_edges",
                "hot_token_edges",
                "lsu_queue_token_edges",
                "memory_edges",
                "mmio_dtcm_order_edges",
                "muldiv_edges",
                "pipeline_drain_edges",
                "pipeline_edges",
                "producer_token_edges",
                "trap_lsu_token_edges",
                "trap_pipeline_edges",
                "writeback_pressure",
            )
        },
        "asm_base": {
            name: VERIF / "programs/asm" / f"{name}.S"
            for name in (
                "sw_address_alias",
                "sw_address_boundary",
                "sw_control_sequence",
                "sw_data_boundary",
                "sw_dense_stress",
                "sw_dependency_boundary",
                "sw_div_fence_independent",
                "sw_endian_readback",
                "sw_fence_div_repro",
                "sw_fence_stall",
                "sw_forwarding_alu",
                "sw_forwarding_alu_extended",
                "sw_forwarding_csr",
                "sw_forwarding_load",
                "sw_forwarding_mul_div",
                "sw_immediate_boundary",
                "sw_immediate_matrix",
                "sw_jalr_lui_bypass",
                "sw_load_bypass_operands",
                "sw_load_interlock",
                "sw_mul_div_edge_results",
                "sw_producer_window",
                "sw_register_matrix",
                "sw_self_modify_exec",
                "sw_stress",
                "sw_subword_readback_matrix",
                "sw_unsigned_branch_jalr",
                "sw_fpu_fs_off_illegal",
            )
        },
        "asm_bitmanip": {
            name: VERIF / "programs/asm" / f"{name}.S"
            for name in (
                "sw_bitmanip_address_data",
                "sw_bitmanip_immediate",
                "sw_forwarding_bitmanip",
                "sw_dual_issue",
            )
        },
        "asm_misaligned": {
            name: VERIF / "programs/asm" / f"{name}.S"
            for name in (
                "sw_misaligned_boundaries",
                "sw_misaligned_boundary",
                "sw_misaligned_forwarding_mix",
                "sw_misaligned_half_readback",
                "sw_misaligned_loadback",
                "sw_misaligned_negative",
                "sw_misaligned_overlap",
            )
        },
        "isa_rv32": {
            name: VERIF / "programs/isa" / f"{name}.S"
            for name in (
                "rv32a_selfcheck",
                "rv32c_selfcheck",
            )
        },
        "isa_rv64": {
            name: VERIF / "programs/isa" / f"{name}.S"
            for name in (
                "rv64_bitmanip_selfcheck",
                "rv64a_selfcheck",
                "rv64c_selfcheck",
                "rv64i_zicsr_zifencei_selfcheck",
                "rv64m_selfcheck",
            )
        },
    }
)
# 该定向汇编程序使用独立清单，仅在 p4 和 p5 运行。
FINAL_X0_PROGRAM_SOURCE = VERIF / "programs/boundary/x0_load_commit_id.S"
RANDOM_PROGRAM_CONFIG = VERIF / "tb_conf/random_programs.json"
RANDOM_PROGRAM_CONTENTS = json.loads(RANDOM_PROGRAM_CONFIG.read_text(encoding="utf-8"))
FINAL_SYSTEM_TEST_DEFINITIONS = RANDOM_PROGRAM_CONTENTS["tests"]
FINAL_SYSTEM_TESTS = tuple(FINAL_SYSTEM_TEST_DEFINITIONS)
PROGRAM_RUNTIME = VERIF / "programs/program_runtime.S"
PROGRAM_LINKER = VERIF / "riscv_dv/link.ld"
PROGRAM_INCLUDE = VERIF / "programs"
MODULE_CASE_REGISTRY = VERIF / "tb_conf/pipeline_module_cases.json"
MEMORY_PATH_CASE_REGISTRY = VERIF / "tb_conf/memory_path_cases.json"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--variant",
        choices=("soc", "multi"),
        default="soc",
        help="soc只保留产品RTL，multi保留多配置和testbench",
    )
    parser.add_argument(
        "--module-manifest",
        type=Path,
        default=BUILD / "coverage/module_cases/manifest.json",
        help="由直接 RTL 用例运行器生成的模块级结果清单",
    )
    parser.add_argument(
        "--memory-manifest",
        type=Path,
        default=BUILD / "coverage/memory_path_cases/manifest.json",
        help="由直接 RTL 用例运行器生成的访存配置结果清单",
    )
    parser.add_argument(
        "--system-manifest",
        type=Path,
        default=BUILD / "riscv_dv/regression/manifest.json",
    )
    parser.add_argument(
        "--program-manifest",
        type=Path,
        action="append",
        default=[],
        help=(
            "passing bare-metal program manifest to merge into system "
            "coverage; repeat for random-program, sort and "
            "directed limit suites"
        ),
    )
    inventory_group = parser.add_mutually_exclusive_group()
    inventory_group.add_argument(
        "--require-complete-program-matrix",
        action="store_true",
        help=(
            "require the fixed merge_all program inventory: random-program, "
            "and sort/limit manifests for all eight "
            "compiler profiles"
        ),
    )
    inventory_group.add_argument(
        "--require-coverage-min-programs",
        action="store_true",
        help="要求精简覆盖率回归所需的固定程序集合完整",
    )
    parser.add_argument(
        "--coverage-min",
        action="store_true",
        help="接受每类随机指令程序只执行一次的精简覆盖率结果",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=BUILD / "coverage/module_system",
    )
    parser.add_argument(
        "--minimum-line",
        type=float,
        default=94.5,
        help="SoC参考设计中CPU核心实例的最低值，默认94.5",
    )
    parser.add_argument(
        "--minimum-module-line",
        type=float,
        default=94.5,
        help="SoC参考设计中CPU核心模块定义的最低值，默认94.5",
    )
    parser.add_argument(
        "--waiver-only",
        action="store_true",
        help=(
            "reuse an existing SoC union VDB to rebuild the raw report and "
            "metric waiver files without rerunning simulations or VDB merges"
        ),
    )
    return parser.parse_args()


def validate_directed_case_inventory() -> None:
    """检查内部构建文件使用的定向用例清单是否在此处得到完整描述。"""

    cases = set(DIRECTED_CASE_MINIMUMS)
    for label, inventory in (
        ("module map", DIRECTED_CASE_MODULES),
        ("top map", DIRECTED_CASE_TOPS),
    ):
        missing = sorted(cases - set(inventory))
        extra = sorted(set(inventory) - cases)
        if missing or extra:
            details = []
            if missing:
                details.append("missing=" + ", ".join(missing))
            if extra:
                details.append("extra=" + ", ".join(extra))
            raise RuntimeError(
                f"directed {label} does not match case inventory: "
                + "; ".join(details)
            )
    for name, modules in DIRECTED_CASE_MODULES.items():
        if not modules:
            raise RuntimeError(f"directed case {name} has no RTL modules")
    unknown_check_modules = sorted(
        set(DIRECTED_CASE_CHECK_MODULES) - cases
    )
    if unknown_check_modules:
        raise RuntimeError(
            "directed check-module map has unknown cases: "
            + ", ".join(unknown_check_modules)
        )


def require_paths(paths: list[Path]) -> None:
    missing = [str(path) for path in paths if not path.exists()]
    if missing:
        raise FileNotFoundError(
            "missing coverage prerequisites:\n" + "\n".join(missing)
        )


def read_rtl_case_collection(
    path: Path,
    *,
    registry_path: Path,
    collection_directory: str,
    collection_name: str,
    pipeline_only: bool,
) -> dict[str, dict[str, object]]:
    """检查直接 RTL 用例结果清单，并返回每个用例的明确输出路径。"""

    resolved = path.resolve()
    require_paths([resolved, registry_path])
    contents = json.loads(resolved.read_text(encoding="utf-8"))
    if (
        not isinstance(contents, dict)
        or contents.get("schema") != "alkaid.rtl-case-collection.v1"
        or contents.get("status") != "PASS"
        or contents.get("pipeline_stages") != PIPELINE_STAGES
    ):
        raise RuntimeError(f"invalid {collection_name} case collection: {resolved}")
    registry = json.loads(registry_path.read_text(encoding="utf-8"))
    registry_cases = registry.get("cases") if isinstance(registry, dict) else None
    if not isinstance(registry_cases, list):
        raise RuntimeError(f"invalid {collection_name} case registry: {registry_path}")
    expected = {
        str(record["id"]): record
        for record in registry_cases
        if isinstance(record, dict)
        and PIPELINE_STAGES in record.get("profiles", [3, 4, 5])
        and (not pipeline_only or record.get("pipeline", True) is not False)
    }
    raw_records = contents.get("cases")
    if not isinstance(raw_records, list):
        raise RuntimeError(f"{collection_name} case collection has no cases: {resolved}")
    actual: dict[str, dict[str, object]] = {}
    for raw_record in raw_records:
        if not isinstance(raw_record, dict):
            raise RuntimeError(f"invalid {collection_name} case record: {resolved}")
        case_id = raw_record.get("case_id")
        if not isinstance(case_id, str) or case_id in actual:
            raise RuntimeError(
                f"duplicate or invalid {collection_name} case ID: {case_id!r}"
            )
        manifest_value = raw_record.get("manifest")
        if not isinstance(manifest_value, str):
            raise RuntimeError(
                f"{collection_name} case is missing its result manifest: {case_id}"
            )
        manifest_path = Path(manifest_value).resolve()
        require_paths([manifest_path])
        try:
            manifest_path.relative_to(
                (BUILD / "coverage" / collection_directory).resolve()
            )
        except ValueError as error:
            raise RuntimeError(
                f"{collection_name} case result is outside the active profile root: {manifest_path}"
            ) from error
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        if (
            not isinstance(manifest, dict)
            or manifest.get("status") != "PASS"
            or manifest.get("case_id") != case_id
            or manifest.get("profile") != PIPELINE_STAGES
        ):
            raise RuntimeError(
                f"{collection_name} case result did not pass: {manifest_path}"
            )
        declared_case = read_rtl_case(registry_path, case_id)
        backend = declared_case["backend"]
        filelist = rtl_repository_path(str(backend["filelist"]), kind="文件清单")
        sources = validate_rtl_filelist(filelist)
        expected_digest = rtl_case_digest_inputs(
            registry_path, filelist, sources
        )
        if manifest.get("input_sha256") != expected_digest:
            raise RuntimeError(
                f"{collection_name} case result is stale: {manifest_path}"
            )
        outputs = manifest.get("outputs")
        if not isinstance(outputs, dict):
            raise RuntimeError(
                f"{collection_name} case result has no outputs: {manifest_path}"
            )
        if manifest.get("tool") == "vcs":
            required_output_names = (
                "compile_vdb",
                "test_vdb",
                "run_log",
                "dashboard",
            )
            output_paths: list[Path] = []
            for output_name in required_output_names:
                output_value = outputs.get(output_name)
                if not isinstance(output_value, str) or not output_value:
                    raise RuntimeError(
                        f"{collection_name} case output {output_name} is missing: {manifest_path}"
                    )
                output_paths.append(Path(output_value).resolve())
            require_paths(output_paths)
        actual[case_id] = {
            **raw_record,
            "manifest_contents": manifest,
            "outputs": outputs,
        }
    if set(actual) != set(expected):
        missing = sorted(set(expected) - set(actual))
        extra = sorted(set(actual) - set(expected))
        raise RuntimeError(
            f"{collection_name} case collection does not match the active profile: "
            f"missing={missing} extra={extra}"
        )
    if contents.get("case_count") != len(actual):
        raise RuntimeError(
            f"{collection_name} case count is inconsistent: {resolved}"
        )
    return actual


def read_module_case_collection(path: Path) -> dict[str, dict[str, object]]:
    """检查模块级结果清单，同时保持原有的严格用例集合要求。"""

    return read_rtl_case_collection(
        path,
        registry_path=MODULE_CASE_REGISTRY,
        collection_directory="module_cases",
        collection_name="module",
        pipeline_only=True,
    )


def read_memory_path_case_collection(
    path: Path,
) -> dict[str, dict[str, object]]:
    """检查当前流水线配置下全部九项访存配置结果。"""

    return read_rtl_case_collection(
        path,
        registry_path=MEMORY_PATH_CASE_REGISTRY,
        collection_directory="memory_path_cases",
        collection_name="memory path",
        pipeline_only=False,
    )


def run(command: list[str], cwd: Path = ROOT) -> None:
    print("+", " ".join(command), flush=True)
    subprocess.run(command, cwd=cwd, check=True)


def run_logged(command: list[str], log: Path) -> None:
    """执行命令并把详细输出写入生成目录。"""

    print("+", " ".join(command), f"> {log}", flush=True)
    log.parent.mkdir(parents=True, exist_ok=True)
    log.unlink(missing_ok=True)
    completed = subprocess.run(
        command,
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    log.write_text(completed.stdout)
    if completed.returncode != 0:
        tail = completed.stdout.splitlines()[-80:]
        print("\n".join(tail), file=sys.stderr)
        raise subprocess.CalledProcessError(
            completed.returncode, command
        )


def reset_generated(path: Path, output: Path) -> None:
    resolved = path.resolve()
    output_resolved = output.resolve()
    if output_resolved not in resolved.parents:
        raise RuntimeError(f"refusing to remove path outside output: {resolved}")
    if resolved.exists():
        shutil.rmtree(resolved)


def merge_database(inputs: list[Path], target_base: Path) -> Path:
    target = target_base.with_suffix(".vdb")
    reset_generated(target, target_base.parent)
    run(
        [
            str(RUN_URG),
            "-full64",
            "-dir",
            *map(str, inputs),
            "-dbname",
            str(target_base / "merged"),
            "-noreport",
        ]
    )
    if not target.is_dir():
        raise RuntimeError(f"URG did not create merged database {target}")
    return target


def merge_code_union(
    inputs: list[Path], target_base: Path, log: Path
) -> Path:
    """生成保留全部设计配置和测试平台定义的覆盖率数据库。"""

    target = target_base.with_suffix(".vdb")
    reset_generated(target, target_base.parent)
    run_logged(
        [
            str(RUN_URG),
            "-full64",
            "-lca",
            "-flex_merge",
            "code_union",
            "-dir",
            *map(str, inputs),
            "-dbname",
            str(target_base / "merged"),
            "-noreport",
        ],
        log,
    )
    if not target.is_dir():
        raise RuntimeError(f"URG did not create code-union database {target}")
    return target


def import_module_coverage(
    reference: Path,
    inputs: list[Path],
    module_names: list[str],
    target_base: Path,
    log: Path,
    metric: str | None = None,
) -> Path:
    """把指定寄存器传输级模块的覆盖数据导入片上系统参考设计。"""

    target = target_base.with_suffix(".vdb")
    reset_generated(target, target_base.parent)
    command = [
            str(RUN_URG),
            "-full64",
            "-lca",
            "-flex_merge",
            "reference",
        ]
    if metric is not None:
        command += ["-metric", metric]
    command += [
            "-dir",
            str(reference),
            *map(str, inputs),
            *(
                item
                for module_name in module_names
                for item in ("-map", module_name)
            ),
            "-dbname",
            str(target_base / "merged"),
            "-noreport",
        ]
    run_logged(
        command,
        log,
    )
    if not target.is_dir():
        raise RuntimeError(f"URG did not create mapped database {target}")
    inspect_soc_rtl_design(target)
    return target


def owned_soc_import_roots(
    reference: Path, system: Path
) -> list[dict[str, object]]:
    """返回已经展开的片上系统顶层及其直接自研子模块。

    只导入 core_top 只能带入处理器核的程序执行活动，片上系统封装、存储器、中断控制器、总线和外设封装模块仍会保留参考仿真值。这里同时选择片上系统顶层和直接子模块，每个所选模块通过覆盖率工具的模块导入功能携带完整展开层次；后续层次报告仅删除准确识别的外部外设模块实例。
    """

    reference_instances = read_hierarchy_instances(reference)
    system_instances = read_hierarchy_instances(system)
    top_instances = [
        instance
        for instance in reference_instances.values()
        if instance.module == SOC_HIER_TOP and instance.parent_id == "-1"
    ]
    if len(top_instances) != 1:
        raise RuntimeError(
            "SoC reference must contain exactly one top instance "
            f"of {SOC_HIER_TOP}; found {len(top_instances)}"
        )

    top = top_instances[0]
    children = [
        instance
        for instance in reference_instances.values()
        if instance.parent_id == top.instance_id
    ]
    if not children:
        raise RuntimeError(
            f"SoC reference {reference} has no children below {SOC_HIER_TOP}"
        )
    # alkaid_soc_top 本身包含自研连接逻辑和配置逻辑。只导入其子模块会使这些源码行停留在单独参考仿真的结果，并导致产品报告遗漏一个自研寄存器传输级模块定义，因此顶层模块必须与其自研子模块一同加入源码和模块清单。
    roots = [top, *children]

    rtl_root = RTL_ROOT.resolve()
    system_sources: dict[str, set[Path]] = defaultdict(set)
    for instance in system_instances.values():
        if instance.source is not None:
            system_sources[instance.module].add(instance.source.resolve())

    selected: dict[str, dict[str, object]] = {}
    excluded_external: list[HierarchyInstance] = []
    invalid_sources: list[str] = []
    missing_system_modules: list[str] = []
    for instance in roots:
        source = instance.source
        if source is None:
            invalid_sources.append(
                f"{instance.name} ({instance.module}): no source"
            )
            continue
        source = source.resolve()
        if source != rtl_root and rtl_root not in source.parents:
            invalid_sources.append(
                f"{instance.name} ({instance.module}): {source}"
            )
            continue
        if is_external_peripheral_source(source, rtl_root):
            excluded_external.append(instance)
            continue
        if source not in system_sources.get(instance.module, set()):
            missing_system_modules.append(
                f"{instance.name} ({instance.module}): {source}"
            )
            continue
        record = selected.setdefault(
            instance.module,
            {
                "module": instance.module,
                "source": str(source),
                "instances": [],
            },
        )
        instances = record["instances"]
        assert isinstance(instances, list)
        instances.append(instance.name)

    if invalid_sources:
        raise RuntimeError(
            "SoC reference contains non-RTL direct children:\n"
            + "\n".join(sorted(invalid_sources))
        )
    if missing_system_modules:
        raise RuntimeError(
            "system coverage VDB is missing owned SoC root modules:\n"
            + "\n".join(sorted(missing_system_modules))
        )
    if not selected:
        raise RuntimeError("no owned SoC roots were available for reference map")
    if "core_top" not in selected:
        raise RuntimeError("owned SoC root selection does not contain core_top")

    result = []
    for module_name in sorted(selected):
        record = selected[module_name]
        instances = record["instances"]
        assert isinstance(instances, list)
        record["instances"] = sorted(str(name) for name in instances)
        result.append(record)
    external_modules = sorted(
        {instance.module for instance in excluded_external}
    )
    if external_modules:
        print(
            "INFO: external direct SoC roots are not map-imported: "
            + ", ".join(external_modules)
        )
    return result


def write_owned_soc_import_audit(
    path: Path,
    *,
    reference: Path,
    system: Path,
    roots: list[dict[str, object]],
) -> None:
    """保存当前配置清单所使用的参考设计导入根模块。"""

    payload = {
        "reference_vdb": str(reference.resolve()),
        "system_vdb": str(system.resolve()),
        "top": SOC_HIER_TOP,
        "selected_root_module_count": len(roots),
        "selected_root_modules": roots,
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2) + "\n")


def read_gzip_xml(path: Path) -> ET.Element:
    """读取覆盖率数据库中经过压缩的可扩展标记语言文件。"""

    with gzip.open(path, "rb") as stream:
        return ET.parse(stream).getroot()


def inspect_design(vdb: Path) -> dict[str, object]:
    """读取覆盖率数据库中的顶层实例、模块和源文件清单。"""

    database = vdb.resolve()
    design_file = (
        database / "snps/coverage/db/design/verilog.design.xml"
    )
    source_file = (
        database / "snps/coverage/db/auxiliary/verilog.sourceinfo.xml"
    )
    require_paths([design_file, source_file])

    design = read_gzip_xml(design_file)
    top_instances = sorted(
        {
            element.attrib["name"]
            for element in design.findall(".//srcinst")
            if element.attrib.get("pid") == "-1"
        }
    )
    module_names = sorted(
        {
            element.attrib["name"]
            for element in design.findall(".//srcdef")
            if element.attrib.get("type") == "module"
        }
    )
    source_info = read_gzip_xml(source_file)
    source_paths = sorted(
        {
            Path(element.attrib["name"]).resolve()
            for element in source_info.findall(".//fileinfo")
        }
    )
    if not source_paths:
        raise RuntimeError("merged VDB contains no source files")
    return {
        "top_instances": top_instances,
        "module_names": module_names,
        "source_paths": source_paths,
    }


def inspect_soc_rtl_design(vdb: Path) -> dict[str, object]:
    """确认覆盖率数据库只有一个片上系统顶层，并且全部源码文件都来自寄存器传输级设计目录。"""

    inventory = inspect_design(vdb)
    top_instances = inventory["top_instances"]
    module_names = inventory["module_names"]
    source_paths = inventory["source_paths"]
    assert isinstance(top_instances, list)
    assert isinstance(module_names, list)
    assert isinstance(source_paths, list)
    if top_instances != ["alkaid_soc_top"]:
        raise RuntimeError(
            "merged VDB top-level design is not SoC RTL only: "
            + ", ".join(top_instances)
        )
    if "alkaid_soc_top" not in module_names:
        raise RuntimeError("merged VDB does not contain alkaid_soc_top")

    rtl_root = RTL_ROOT.resolve()
    invalid_sources = [
        source
        for source in source_paths
        if source != rtl_root and rtl_root not in source.parents
    ]
    if invalid_sources:
        raise RuntimeError(
            "merged VDB contains non-RTL sources:\n"
            + "\n".join(map(str, invalid_sources))
        )

    print(
        "PASS: merged VDB contains only alkaid_soc_top RTL "
        f"({len(module_names)} modules, {len(source_paths)} source files)"
    )
    return {
        "top": top_instances[0],
        "module_names": module_names,
        "source_file_count": len(source_paths),
    }


def inspect_multi_design(vdb: Path) -> dict[str, object]:
    """确认多配置覆盖率数据库同时保留片上系统、模块测试顶层和验证源码。"""

    inventory = inspect_design(vdb)
    top_instances = inventory["top_instances"]
    module_names = inventory["module_names"]
    source_paths = inventory["source_paths"]
    assert isinstance(top_instances, list)
    assert isinstance(module_names, list)
    assert isinstance(source_paths, list)
    required_tops = {
        "alkaid_system_tb_top",
        "gpr_cov_tb",
        "rvc_unit_cov_tb",
        "plic_priority_arbiter_cov_tb",
        "exu_feature_tb",
        "mul_rv64_tb",
        "mul_rv64_segmented_tb",
        "mul_area_recovery_tb",
        "mul_rv32_single_tb",
        "rvc_rv64_cov_tb",
        "exu_perf_probe_cov_tb",
        *(DIRECTED_CASE_TOPS.values()),
    }
    missing_tops = sorted(required_tops - set(top_instances))
    if missing_tops:
        raise RuntimeError(
            "multi VDB is missing required tops: "
            + ", ".join(missing_tops)
        )
    if "alkaid_soc_top" not in module_names:
        raise RuntimeError("multi VDB does not contain alkaid_soc_top")
    rtl_root = RTL_ROOT.resolve()
    verif_root = VERIF.resolve()
    rtl_sources = [
        source for source in source_paths if rtl_root in source.parents
    ]
    verification_sources = [
        source for source in source_paths if verif_root in source.parents
    ]
    if not rtl_sources or not verification_sources:
        raise RuntimeError(
            "multi VDB does not contain both RTL and verification sources"
        )
    print(
        "PASS: multi VDB retains configuration and testbench designs "
        f"({len(top_instances)} tops, {len(module_names)} modules, "
        f"{len(source_paths)} source files)"
    )
    return {
        "top_instances": top_instances,
        "module_names": module_names,
        "source_file_count": len(source_paths),
        "rtl_source_file_count": len(rtl_sources),
        "verification_source_file_count": len(verification_sources),
    }


def validate_system_evidence(
    manifest: dict[str, object], *, coverage_min: bool = False
) -> None:
    test_records = manifest.get("tests")
    focus_records = manifest.get("focused_tests")
    manifest_pipeline_stages = manifest.get("pipeline_stages")
    skipped_tests = manifest.get("profile_skipped_tests", [])
    if not isinstance(skipped_tests, list) or not all(
        isinstance(test, str) for test in skipped_tests
    ):
        raise RuntimeError("system manifest has an invalid profile_skipped_tests list")
    allowed_skips: set[str] = set()
    if set(skipped_tests) != allowed_skips or len(skipped_tests) != len(allowed_skips):
        raise RuntimeError("system manifest has an unexpected profile test exclusion")
    required_focus_count = 8 - len(allowed_skips)
    selected_tests = {
        item for item in str(manifest.get("test_selection", "")).split(",") if item
    }
    if selected_tests != set(FINAL_SYSTEM_TESTS):
        raise RuntimeError("system manifest test_selection is incomplete")
    expected_iterations_override = 1 if coverage_min else 0
    if manifest.get("iterations_override") != expected_iterations_override:
        raise RuntimeError(
            "system manifest random-program iteration setting does not match "
            "the selected coverage mode"
        )
    if manifest.get("test_definitions") != FINAL_SYSTEM_TEST_DEFINITIONS:
        raise RuntimeError("system manifest test definitions do not match current configuration")
    if not isinstance(test_records, list) or not test_records:
        raise RuntimeError("system manifest contains no riscv-dv tests")
    expected_tests = set(FINAL_SYSTEM_TESTS) - allowed_skips
    expected_names = {
        f"{test_name}_{iteration}"
        for test_name in expected_tests
        for iteration in range(
            1
            if coverage_min
            else int(FINAL_SYSTEM_TEST_DEFINITIONS[test_name]["iterations"])
        )
    }
    actual_names = {
        str(record.get("name", ""))
        for record in test_records
        if isinstance(record, dict)
    }
    if actual_names != expected_names:
        raise RuntimeError(
            "system manifest does not contain the complete riscv-dv suite: "
            f"missing={sorted(expected_names - actual_names)} "
            f"extra={sorted(actual_names - expected_names)}"
        )
    if not isinstance(focus_records, list) or len(focus_records) < required_focus_count:
        raise RuntimeError("system manifest does not contain all focused tests")
    for record in test_records:
        if not isinstance(record, dict):
            raise RuntimeError("invalid system test record")
        program_id = str(record.get("program_id", ""))
        definition = FINAL_SYSTEM_TEST_DEFINITIONS.get(program_id)
        if not isinstance(definition, dict):
            raise RuntimeError(f"unknown riscv-dv program record: {program_id}")
        for manifest_field, definition_field in (
            ("riscv_dv_test", "riscv_dv_test"),
            ("feature_set", "feature_set"),
            ("architecture", "arch"),
            ("abi", "abi"),
        ):
            if record.get(manifest_field) != definition.get(definition_field):
                raise RuntimeError(
                    f"riscv-dv program field mismatch: {program_id} {manifest_field}"
                )
        diff_report = Path(str(record["diff_report"]))
        rtl_log = Path(str(record["rtl_log"]))
        require_paths([diff_report, rtl_log])
        feature_root = {
            "base": BUILD,
            "rv32_full": BUILD / "feature_rv32_full",
            "rv64_full": BUILD / "feature_rv64_full",
        }[str(definition["feature_set"])]
        _require_path_within(
            rtl_log,
            feature_root / "system/runs",
            f"{program_id}: RTL log",
        )
        signature = record.get("signature")
        if (
            not isinstance(signature, str)
            or not re.fullmatch(r"0x[0-9a-fA-F]+", signature)
            or record.get("signature_words") != 8
        ):
            raise RuntimeError(f"invalid signature fields: {program_id}")
        if "PASS: 8/8 architectural signature words match Spike" not in (
            diff_report.read_text(errors="replace")
        ):
            raise RuntimeError(f"Spike comparison did not pass: {diff_report}")
        log_text = rtl_log.read_text(errors="replace")
        if (
            "RISCV_DV_TOHOST PASS" not in log_text
            or "SYSTEM_CHECK_PASS" not in log_text
            or "SYSTEM_CHECK_FAIL" in log_text
        ):
            raise RuntimeError(f"system test did not pass: {rtl_log}")
    for record in focus_records:
        if not isinstance(record, dict):
            raise RuntimeError("invalid focused-test record")
        rtl_log = Path(str(record["rtl_log"]))
        require_paths([rtl_log])
        log_text = rtl_log.read_text(errors="replace")
        if (
            "RISCV_DV_TOHOST PASS" not in log_text
            or "SYSTEM_CHECK_PASS" not in log_text
            or "SYSTEM_CHECK_FAIL" in log_text
        ):
            raise RuntimeError(f"focused test did not pass: {rtl_log}")
    expected_vdbs = {
        (Path(str(record["rtl_log"])).resolve().parent / "test.vdb").resolve()
        for record in [*test_records, *focus_records]
        if isinstance(record, dict)
    }
    actual_vdbs = {
        Path(path).resolve()
        for path in manifest.get("coverage_vdbs", [])
        if isinstance(path, str)
    }
    if actual_vdbs != expected_vdbs:
        raise RuntimeError("system manifest coverage VDB inventory mismatch")
    require_paths(sorted(expected_vdbs, key=str))


def _string_list(value: object, field: str, manifest: Path) -> list[str]:
    """读取配置文件中的字符串列表，并在格式错误时指出具体清单。"""

    if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
        raise RuntimeError(f"{manifest}: {field} must be a list of strings")
    return list(value)


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _expected_program_build_digest(
    source: Path,
    compiler_profile: str,
    compiler_flags: list[str],
    architecture: str = "rv32im_zicsr",
    abi: str = "ilp32",
) -> str:
    """按照 program_regress.py 的规则计算最终程序集合的结果标识。

    最终程序集合不使用附加源文件，因此这里根据编译单元、运行时代码、链接脚本、公共检查头文件和测试集合内头文件重新计算相同摘要。修改影响被测设计执行的程序或测试框架后，旧覆盖率数据库将无法继续作为有效输入。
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
            for path in PROGRAM_INCLUDE.iterdir()
            if path.is_file() and path.suffix in {".h", ".hh", ".hpp", ".inc"}
        ),
        key=str,
    )
    inputs = [
        source.resolve(),
        PROGRAM_RUNTIME.resolve(),
        PROGRAM_LINKER.resolve(),
        *common_headers,
        *suite_headers,
    ]
    seen: set[Path] = set()
    for input_path in inputs:
        if input_path in seen:
            continue
        seen.add(input_path)
        digest.update(str(input_path).encode("utf-8"))
        digest.update(b"\0")
        digest.update(input_path.read_bytes())
        digest.update(b"\0")
    for value in (
        architecture,
        abi,
        compiler_profile,
        *compiler_flags,
    ):
        digest.update(value.encode("utf-8"))
        digest.update(b"\0")
    return digest.hexdigest()


def _require_path_within(path: Path, root: Path, description: str) -> None:
    """拒绝解析后位于当前流水线配置构建根目录之外的最终输入。"""

    try:
        path.resolve().relative_to(root.resolve())
    except ValueError as error:
        raise RuntimeError(
            f"{description} is outside the active profile build root: {path}"
        ) from error


def _expected_final_program_manifest(identity: str) -> Path:
    """返回一个程序集合在固定最终矩阵中的清单位置。"""

    program_root = BUILD / "programs"
    if identity == "limit":
        return program_root / "limit" / "manifest.json"
    if identity == "asm:base":
        return program_root / "asm" / "base" / "manifest.json"
    if identity == "asm:bitmanip":
        return program_root / "asm" / "bitmanip" / "manifest.json"
    if identity == "asm:misaligned":
        return program_root / "asm" / "rv32_misaligned" / "manifest.json"
    if identity == "isa:rv32":
        return program_root / "isa" / "rv32" / "manifest.json"
    if identity == "isa:rv64":
        return program_root / "isa" / "rv64" / "manifest.json"
    if identity == "x0":
        return program_root / "boundary" / "x0_load_commit_id" / "manifest.json"
    if identity == "boundary:extra":
        return program_root / "boundary" / "extra" / "manifest.json"
    if identity == "boundary:extra_bitmanip":
        return program_root / "boundary" / "extra_bitmanip" / "manifest.json"
    kind, separator, profile = identity.partition(":")
    if (
        separator != ":"
        or kind not in {"sort", "boundary"}
        or profile not in FINAL_PROGRAM_MATRIX_PROFILES
    ):
        raise RuntimeError(f"unknown final program manifest identity: {identity}")
    return program_root / kind / profile / "manifest.json"


def _validate_final_program_manifest_location(
    contents: dict[str, object], path: Path, identity: str
) -> None:
    """确认最终程序结果位于当前 p3、p4 或 p5 构建根目录中。

    只检查清单字段无法阻止把复制后的 p5 覆盖率数据库写入 p3 清单，因此最终矩阵在接受任何覆盖率输入前会同时固定清单路径、构建根目录和输出根目录。
    """

    expected_manifest = _expected_final_program_manifest(identity).resolve()
    if path.resolve() != expected_manifest:
        raise RuntimeError(
            f"{identity} manifest path mismatch: {path} != {expected_manifest}"
        )
    feature_roots = {
        "asm:bitmanip": BUILD / "feature_bitmanip",
        "asm:misaligned": BUILD / "feature_rv32_misaligned",
        "boundary:extra_bitmanip": BUILD / "feature_bitmanip",
        "isa:rv32": BUILD / "feature_rv32_full",
        "isa:rv64": BUILD / "feature_rv64_full",
    }
    expected_build_root = feature_roots.get(identity, BUILD)
    build_root = contents.get("build_root")
    if (
        not isinstance(build_root, str)
        or Path(build_root).resolve() != expected_build_root.resolve()
    ):
        raise RuntimeError(
            f"{path}: build_root does not match expected program build root"
        )
    output = contents.get("output")
    if (
        not isinstance(output, str)
        or Path(output).resolve() != expected_manifest.parent
    ):
        raise RuntimeError(
            f"{path}: output does not match its fixed final-matrix directory"
        )


def _validate_final_program_vdb_location(
    vdb: Path, manifest: Path, identity: str
) -> None:
    """确认每个程序覆盖率数据库都来自独立的系统运行目录。"""

    feature_roots = {
        "asm:bitmanip": BUILD / "feature_bitmanip",
        "asm:misaligned": BUILD / "feature_rv32_misaligned",
        "boundary:extra_bitmanip": BUILD / "feature_bitmanip",
        "isa:rv32": BUILD / "feature_rv32_full",
        "isa:rv64": BUILD / "feature_rv64_full",
    }
    runs_root = (feature_roots.get(identity, BUILD) / "system/runs").resolve()
    _require_path_within(vdb, runs_root, f"{manifest}: program VDB")
    relative = vdb.resolve().relative_to(runs_root)
    if len(relative.parts) != 2 or relative.name != "test.vdb":
        raise RuntimeError(
            f"{manifest}: program VDB is not a dedicated system run: {vdb}"
        )


def _program_manifest_identity(contents: dict[str, object], path: Path) -> str:
    """返回一个清单在固定程序矩阵中表示的唯一身份。"""

    schema = contents.get("schema")
    if schema != PROGRAM_REGRESS_SCHEMA:
        raise RuntimeError(f"{path}: unsupported program manifest schema {schema!r}")
    suite = contents.get("suite")
    if suite == "limit":
        return "limit"
    if suite == "asm_base":
        return "asm:base"
    if suite == "asm_bitmanip":
        return "asm:bitmanip"
    if suite == "asm_misaligned":
        return "asm:misaligned"
    if suite == "isa_rv32":
        return "isa:rv32"
    if suite == "isa_rv64":
        return "isa:rv64"
    if suite == "x0_load_commit_id":
        return "x0"
    if suite == "boundary_extra":
        return "boundary:extra"
    if suite == "boundary_extra_bitmanip":
        return "boundary:extra_bitmanip"
    if not isinstance(suite, str):
        raise RuntimeError(f"{path}: program suite is missing")
    for kind in ("sort", "boundary"):
        prefix = f"{kind}_"
        if suite.startswith(prefix):
            profile = suite.removeprefix(prefix)
            if profile in FINAL_PROGRAM_MATRIX_PROFILES:
                return f"{kind}:{profile}"
    raise RuntimeError(f"{path}: suite is not part of the final program matrix: {suite!r}")


def _validate_program_regress_manifest(
    contents: dict[str, object],
    path: Path,
    *,
    suite: str,
    compiler_profile: str,
    expected_sources: dict[str, Path],
    allow_compile_only: bool = False,
    architecture: str = "rv32im_zicsr",
    abi: str = "ilp32",
) -> None:
    """检查最终集合中的一个自检程序清单。"""

    if contents.get("schema") != PROGRAM_REGRESS_SCHEMA:
        raise RuntimeError(f"{path}: unexpected program-regress schema")
    if contents.get("suite") != suite:
        raise RuntimeError(f"{path}: expected suite {suite!r}")
    if contents.get("compiler_profile") != compiler_profile:
        raise RuntimeError(
            f"{path}: expected compiler profile {compiler_profile!r}"
        )
    expected_flags = list(FINAL_PROGRAM_PROFILE_FLAGS[compiler_profile])
    if _string_list(contents.get("compiler_flags"), "compiler_flags", path) != expected_flags:
        raise RuntimeError(f"{path}: compiler flags do not match {compiler_profile}")
    compile_only = contents.get("compile_only") is True
    if compile_only and not allow_compile_only:
        raise RuntimeError(f"{path}: compile-only result cannot enter merge_all")
    if not compile_only and contents.get("compile_only") is not False:
        raise RuntimeError(f"{path}: invalid compile_only flag")
    if contents.get("architecture") != architecture or contents.get("abi") != abi:
        raise RuntimeError(f"{path}: unexpected program ABI or ISA")
    if contents.get("signature_words") != 8:
        raise RuntimeError(f"{path}: expected eight signature words")
    manifest_pipeline_stages = contents.get("pipeline_stages")
    if (
        isinstance(manifest_pipeline_stages, bool)
        or not isinstance(manifest_pipeline_stages, int)
    ):
        raise RuntimeError(f"{path}: invalid pipeline_stages")
    runtime = contents.get("runtime")
    if (
        not isinstance(runtime, str)
        or Path(runtime).resolve() != PROGRAM_RUNTIME.resolve()
        or contents.get("runtime_digest") != _sha256_file(PROGRAM_RUNTIME)
    ):
        raise RuntimeError(f"{path}: runtime identity does not match current source")
    linker = contents.get("linker")
    if (
        not isinstance(linker, str)
        or Path(linker).resolve() != PROGRAM_LINKER.resolve()
        or contents.get("linker_digest") != _sha256_file(PROGRAM_LINKER)
    ):
        raise RuntimeError(f"{path}: linker identity does not match current source")

    programs = contents.get("programs")
    if not isinstance(programs, list) or len(programs) != len(expected_sources):
        raise RuntimeError(f"{path}: incomplete program list for {suite}")
    records: dict[str, dict[str, object]] = {}
    for record in programs:
        if not isinstance(record, dict):
            raise RuntimeError(f"{path}: invalid program record")
        name = record.get("name")
        if not isinstance(name, str) or name in records:
            raise RuntimeError(f"{path}: duplicate or invalid program name")
        records[name] = record
    if set(records) != set(expected_sources):
        raise RuntimeError(
            f"{path}: program names do not match {suite}: "
            + ", ".join(sorted(records))
        )
    program_vdbs: set[Path] = set()
    for name, expected_source in expected_sources.items():
        record = records[name]
        source = record.get("source")
        if not isinstance(source, str) or Path(source).resolve() != expected_source.resolve():
            raise RuntimeError(f"{path}: {name} source does not match final matrix")
        if record.get("source_digest") != _sha256_file(expected_source):
            raise RuntimeError(f"{path}: {name} source digest is stale")
        expected_build_digest = _expected_program_build_digest(
            expected_source, compiler_profile, expected_flags, architecture, abi
        )
        if record.get("build_digest") != expected_build_digest:
            raise RuntimeError(f"{path}: {name} build digest is stale")
        expected_status = "COMPILED" if compile_only else "PASS"
        if record.get("status") != expected_status:
            raise RuntimeError(f"{path}: {name} did not pass")
        if record.get("compiler_profile") != compiler_profile:
            raise RuntimeError(f"{path}: {name} compiler profile mismatch")
        if _string_list(record.get("compiler_flags"), "program compiler_flags", path) != expected_flags:
            raise RuntimeError(f"{path}: {name} compiler flags mismatch")
        raw_vdb = record.get("vdb")
        if compile_only:
            if raw_vdb is not None:
                raise RuntimeError(f"{path}: {name} compile-only record has a VDB")
            continue
        if not isinstance(raw_vdb, str):
            raise RuntimeError(f"{path}: {name} is missing its VDB")
        feature_roots = {
            "asm_bitmanip": BUILD / "feature_bitmanip",
            "asm_misaligned": BUILD / "feature_rv32_misaligned",
            "boundary_extra_bitmanip": BUILD / "feature_bitmanip",
            "isa_rv32": BUILD / "feature_rv32_full",
            "isa_rv64": BUILD / "feature_rv64_full",
        }
        expected_run_build = feature_roots.get(suite, BUILD)
        expected_vdb = (
            expected_run_build
            / "system/runs"
            / (
                f"program_{suite}_p{manifest_pipeline_stages}_{name}_"
                f"{expected_build_digest[:12]}"
            )
            / "test.vdb"
        ).resolve()
        actual_vdb = Path(raw_vdb).resolve()
        if actual_vdb != expected_vdb:
            raise RuntimeError(
                f"{path}: {name} VDB path does not match current program build"
            )
        program_vdbs.add(actual_vdb)
    coverage_vdbs = {Path(item).resolve() for item in _string_list(
        contents.get("coverage_vdbs"), "coverage_vdbs", path
    )}
    expected_vdb_count = 0 if compile_only else len(expected_sources)
    if coverage_vdbs != program_vdbs or len(coverage_vdbs) != expected_vdb_count:
        raise RuntimeError(f"{path}: coverage VDB list does not match program records")
    passed_key = "compiled_programs" if compile_only else "passed_programs"
    if contents.get(passed_key) != len(expected_sources) or contents.get("failed_programs") != 0:
        raise RuntimeError(f"{path}: program pass summary is incomplete")


def validate_complete_program_matrix(
    manifest_contents: list[tuple[Path, dict[str, object]]],
    *,
    pipeline_stages: int,
    coverage_min: bool = False,
) -> dict[str, object]:
    """确认最终裸机程序集合完整，并且每项源程序与固定清单一致。"""

    expected_ids = {
        "limit",
        "asm:base",
        "asm:bitmanip",
        "asm:misaligned",
        "isa:rv32",
        "isa:rv64",
    }
    if not coverage_min:
        expected_ids.update(
            f"{kind}:{profile}"
            for kind in ("sort", "boundary")
            for profile in FINAL_PROGRAM_MATRIX_PROFILES
        )
    expected_ids.add("boundary:extra")
    expected_ids.add("boundary:extra_bitmanip")
    if pipeline_stages in (4, 5):
        expected_ids.add("x0")
    by_identity: dict[str, tuple[Path, dict[str, object]]] = {}
    for path, contents in manifest_contents:
        identity = _program_manifest_identity(contents, path)
        if identity in by_identity:
            raise RuntimeError(f"duplicate final program manifest identity {identity}")
        by_identity[identity] = (path, contents)
    if set(by_identity) != expected_ids:
        missing = sorted(expected_ids - set(by_identity))
        extra = sorted(set(by_identity) - expected_ids)
        details = []
        if missing:
            details.append("missing=" + ", ".join(missing))
        if extra:
            details.append("extra=" + ", ".join(extra))
        raise RuntimeError("final program matrix mismatch: " + "; ".join(details))

    for identity, (path, contents) in by_identity.items():
        _validate_final_program_manifest_location(contents, path, identity)
        for raw_vdb in _string_list(
            contents.get("coverage_vdbs"), "coverage_vdbs", path
        ):
            _validate_final_program_vdb_location(Path(raw_vdb), path, identity)

    limit_path, limit_manifest = by_identity["limit"]
    _validate_program_regress_manifest(
        limit_manifest,
        limit_path,
        suite="limit",
        compiler_profile="O2",
        expected_sources=FINAL_PROGRAM_SOURCES["limit"],
        architecture="rv32im_zicsr_zifencei",
    )
    asm_base_path, asm_base_manifest = by_identity["asm:base"]
    _validate_program_regress_manifest(
        asm_base_manifest,
        asm_base_path,
        suite="asm_base",
        compiler_profile="O2",
        expected_sources=FINAL_PROGRAM_SOURCES["asm_base"],
        architecture="rv32im_zicsr_zifencei",
    )
    asm_bitmanip_path, asm_bitmanip_manifest = by_identity["asm:bitmanip"]
    _validate_program_regress_manifest(
        asm_bitmanip_manifest,
        asm_bitmanip_path,
        suite="asm_bitmanip",
        compiler_profile="O2",
        expected_sources=FINAL_PROGRAM_SOURCES["asm_bitmanip"],
        architecture="rv32im_zicsr_zifencei_zba_zbb_zbs_zbc",
    )
    asm_misaligned_path, asm_misaligned_manifest = by_identity["asm:misaligned"]
    _validate_program_regress_manifest(
        asm_misaligned_manifest,
        asm_misaligned_path,
        suite="asm_misaligned",
        compiler_profile="O2",
        expected_sources=FINAL_PROGRAM_SOURCES["asm_misaligned"],
        architecture="rv32im_zicsr_zifencei",
    )
    isa_rv32_path, isa_rv32_manifest = by_identity["isa:rv32"]
    _validate_program_regress_manifest(
        isa_rv32_manifest,
        isa_rv32_path,
        suite="isa_rv32",
        compiler_profile="O2",
        expected_sources=FINAL_PROGRAM_SOURCES["isa_rv32"],
        architecture="rv32imac_zba_zbb_zbc_zbs_zicsr_zifencei",
    )
    isa_rv64_path, isa_rv64_manifest = by_identity["isa:rv64"]
    _validate_program_regress_manifest(
        isa_rv64_manifest,
        isa_rv64_path,
        suite="isa_rv64",
        compiler_profile="O2",
        expected_sources=FINAL_PROGRAM_SOURCES["isa_rv64"],
        architecture="rv64imac_zba_zbb_zbc_zbs_zicsr_zifencei",
        abi="lp64",
    )
    if not coverage_min:
        for kind in ("sort", "boundary"):
            for profile in FINAL_PROGRAM_MATRIX_PROFILES:
                path, contents = by_identity[f"{kind}:{profile}"]
                _validate_program_regress_manifest(
                    contents,
                    path,
                    suite=f"{kind}_{profile}",
                    compiler_profile=profile,
                    expected_sources=FINAL_PROGRAM_SOURCES[kind],
                )
    extra_path, extra_manifest = by_identity["boundary:extra"]
    _validate_program_regress_manifest(
        extra_manifest,
        extra_path,
        suite="boundary_extra",
        compiler_profile="O2",
        expected_sources=FINAL_PROGRAM_SOURCES["boundary_extra"],
        architecture="rv32im_zicsr_zifencei",
    )
    bitmanip_extra_path, bitmanip_extra_manifest = by_identity[
        "boundary:extra_bitmanip"
    ]
    _validate_program_regress_manifest(
        bitmanip_extra_manifest,
        bitmanip_extra_path,
        suite="boundary_extra_bitmanip",
        compiler_profile="O2",
        expected_sources=FINAL_PROGRAM_SOURCES["boundary_extra_bitmanip"],
        architecture="rv32im_zicsr_zifencei_zba_zbb_zbs_zbc",
    )
    if pipeline_stages in (4, 5):
        x0_path, x0_manifest = by_identity["x0"]
        _validate_program_regress_manifest(
            x0_manifest,
            x0_path,
            suite="x0_load_commit_id",
            compiler_profile="O2",
            expected_sources={"x0_load_commit_id": FINAL_X0_PROGRAM_SOURCE},
        )
    return {
        "status": "PASS",
        "inventory": "coverage_min" if coverage_min else "complete",
        "required_identities": sorted(expected_ids),
        "compiler_profiles": (
            ["O2"] if coverage_min else list(FINAL_PROGRAM_MATRIX_PROFILES)
        ),
        "manifest_count": len(manifest_contents),
    }


def read_program_coverage_manifests(
    manifests: list[Path],
    *,
    pipeline_stages: int,
    require_complete_matrix: bool = False,
    require_coverage_min_programs: bool = False,
) -> tuple[list[Path], list[dict[str, object]], dict[str, object]]:
    """检查外部程序集合清单，并返回清单中列出的覆盖率数据库。

    每个所选程序集合已经检查程序结果、Spike 比较结果和系统级寄存器传输仿真状态。覆盖率合并仍会在读取数据库前检查持久清单，防止中断的编译矩阵被误认为完整系统覆盖率输入。
    """

    if not manifests:
        raise RuntimeError("no bare-metal program manifests were supplied")

    vdbs: list[Path] = []
    records: list[dict[str, object]] = []
    seen_vdbs: set[Path] = set()
    seen_manifests: set[Path] = set()
    manifest_contents: list[tuple[Path, dict[str, object]]] = []
    for requested_path in manifests:
        path = requested_path.resolve()
        if path in seen_manifests:
            raise RuntimeError(f"duplicate program manifest argument: {path}")
        seen_manifests.add(path)
        require_paths([path])
        contents = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(contents, dict):
            raise RuntimeError(f"invalid program manifest: {path}")
        if contents.get("status") != "PASS":
            raise RuntimeError(f"program manifest did not pass: {path}")
        manifest_stages = contents.get("pipeline_stages")
        if manifest_stages != pipeline_stages:
            raise RuntimeError(
                f"program manifest pipeline mismatch: {path}: "
                f"expected p{pipeline_stages}, got {manifest_stages!r}"
            )
        manifest_contents.append((path, contents))
        raw_vdbs = contents.get("coverage_vdbs")
        if not isinstance(raw_vdbs, list) or (
            not raw_vdbs and contents.get("compile_only") is not True
        ):
            raise RuntimeError(f"program manifest contains no coverage_vdbs: {path}")

        manifest_vdbs: list[str] = []
        for raw_vdb in raw_vdbs:
            if not isinstance(raw_vdb, str):
                raise RuntimeError(f"invalid program VDB path in {path}: {raw_vdb!r}")
            vdb = Path(raw_vdb).resolve()
            require_paths([vdb])
            if vdb in seen_vdbs:
                raise RuntimeError(
                    "duplicate system coverage VDB across program manifests: "
                    f"{vdb}"
                )
            seen_vdbs.add(vdb)
            vdbs.append(vdb)
            manifest_vdbs.append(str(vdb))
        records.append(
            {
                "manifest": str(path),
                "schema": contents.get("schema"),
                "suite": contents.get("suite", "unspecified"),
                "pipeline_stages": manifest_stages,
                "coverage_vdbs": manifest_vdbs,
            }
        )

    matrix_validation: dict[str, object] = {"status": "not_requested"}
    if require_complete_matrix or require_coverage_min_programs:
        matrix_validation = validate_complete_program_matrix(
            manifest_contents,
            pipeline_stages=pipeline_stages,
            coverage_min=require_coverage_min_programs,
        )

    print(
        "PASS: program manifests supplied "
        f"{len(vdbs)} unique system VDBs from {len(records)} suites"
    )
    if require_complete_matrix or require_coverage_min_programs:
        print(
            "PASS: selected final program inventory is complete for the "
            "requested coverage mode"
        )
    return vdbs, records, matrix_validation


def canonical_module(module_name: str) -> str:
    """删除覆盖率报告生成工具附加的参数展开说明。"""

    name = module_name.split(" ( parameter", 1)[0]
    return re.sub(r"\s*\([^()]*\)$", "", name).strip()


def read_module_line_counts(path: Path) -> dict[str, dict[int, int]]:
    """读取模块定义代码行计数，并对同名配置的多段记录取最大值。"""

    if not path.is_file():
        raise FileNotFoundError(path)
    modules: dict[str, dict[int, int]] = {}
    current_module: str | None = None
    module_header = re.compile(r"^Line Coverage for Module : (.+?)\s*$")
    coverage_header = re.compile(r"^[A-Za-z]+ Coverage for ")
    line_record = re.compile(r"^\s*(\d+)\s+(\d+)/(\d+)(?:\s|$)")

    for text_line in path.read_text(errors="replace").splitlines():
        header_match = module_header.match(text_line)
        if header_match is not None:
            current_module = header_match.group(1).strip()
            modules.setdefault(current_module, {})
            continue
        if text_line.startswith("Line Coverage for Module self-instances"):
            continue
        if coverage_header.match(text_line):
            current_module = None
            continue
        if current_module is None:
            continue
        record_match = line_record.match(text_line)
        if record_match is None:
            continue
        source_line = int(record_match.group(1))
        covered = int(record_match.group(2))
        previous = modules[current_module].get(source_line, 0)
        modules[current_module][source_line] = max(previous, covered)
    return modules


def profile_waiver_targets_in_baseline(
    baseline_report: Path,
) -> tuple[tuple[str, int], ...]:
    """返回当前配置批准的排除目标，并要求补充用例提供执行记录。

    某些 SoC 专属模块不会出现在指令程序的基线数据库中，例如 CLINT
    的直接中断目标分支。它们仍然必须由定向模块用例执行，不能因为基线
    缺少模块定义而跳过补充记录。
    """

    del baseline_report
    return waiver_evidence_targets_for_pipeline(PIPELINE_STAGES)


def verify_multi_covers_soc_waivers(
    waiver_audit: Path, multi_modinfo: Path
) -> dict[str, object]:
    """确认片上系统排除清单中的每个源码行都已在跨配置原始报告中执行。"""

    require_paths([waiver_audit, multi_modinfo])
    audit = json.loads(waiver_audit.read_text())
    raw_targets = audit.get("targets")
    if not isinstance(raw_targets, list) or not raw_targets:
        raise RuntimeError(f"{waiver_audit}: 缺少waiver目标")
    module_lines = read_module_line_counts(multi_modinfo)
    module_totals: dict[str, int] = defaultdict(int)
    module_covered: dict[str, int] = defaultdict(int)
    missing: list[dict[str, object]] = []

    for target in raw_targets:
        if not isinstance(target, dict):
            raise RuntimeError(f"{waiver_audit}: waiver目标格式错误")
        module_name = target.get("module")
        source_line = target.get("line")
        if not isinstance(module_name, str) or not isinstance(
            source_line, int
        ):
            raise RuntimeError(f"{waiver_audit}: waiver模块或行号格式错误")
        for field in (
            "feature",
            "affected_signals",
            "reason",
            "multi_evidence",
        ):
            if not isinstance(target.get(field), str):
                raise RuntimeError(
                    f"{waiver_audit}: {module_name}:{source_line}"
                    f"缺少{field}"
                )

        module_totals[module_name] += 1
        hit_definitions = sorted(
            definition
            for definition, line_counts in module_lines.items()
            if canonical_module(definition) == module_name
            and line_counts.get(source_line, 0) > 0
        )
        target["multi_covered"] = bool(hit_definitions)
        target["multi_hit_module_definitions"] = hit_definitions
        if hit_definitions:
            module_covered[module_name] += 1
        else:
            missing.append(
                {"module": module_name, "line": source_line}
            )

    target_count = len(raw_targets)
    covered_count = target_count - len(missing)
    module_results = [
        {
            "module": module_name,
            "target_count": module_totals[module_name],
            "covered_count": module_covered[module_name],
        }
        for module_name in sorted(module_totals)
    ]
    result = {
        "report": str(multi_modinfo),
        "coverage_adjustments": "none",
        "target_count": target_count,
        "covered_count": covered_count,
        "missing_count": len(missing),
        "missing_targets": missing,
        "module_results": module_results,
    }
    audit["multi_coverage"] = result
    waiver_audit.write_text(
        json.dumps(audit, indent=2, ensure_ascii=False) + "\n"
    )
    if missing:
        missing_text = ", ".join(
            f"{item['module']}:{item['line']}" for item in missing
        )
        raise RuntimeError(
            "multi VDB未命中以下SoC waiver目标: " + missing_text
        )
    print(
        "PASS: multi raw report covers every SoC waiver target "
        f"({covered_count}/{target_count})"
    )
    return result


def generate_soc_hierarchy(vdb: Path, output: Path) -> tuple[Path, Path]:
    """生成当前配置中自研片上系统模块的报告层次文件。"""

    hierarchy = output / SOC_HIER_FILENAME
    audit = output / SOC_HIER_AUDIT_FILENAME
    verdi_hierarchy = output / SOC_VERDI_HIER_FILENAME
    run(
        [
            sys.executable,
            str(SOC_HIER_GENERATOR),
            "--vdb",
            str(vdb),
            "--top",
            SOC_HIER_TOP,
            "--output",
            str(hierarchy),
            "--verdi-output",
            str(verdi_hierarchy),
            "--audit-report",
            str(audit),
        ]
    )
    require_paths([hierarchy, verdi_hierarchy, audit])
    return hierarchy, audit


def generate_soc_line_waiver(
    *,
    vdb: Path,
    hierarchy: Path,
    raw_report: Path,
    evidence_manifest: Path,
    output: Path,
) -> dict[str, object]:
    """为同一个源码行上的每种代码覆盖指标生成排除记录。

    覆盖率报告生成工具能够把源码行排除传递给可追溯到该行的条件和分支对象。有限状态机、翻转和断言对象需要各自指标对应的排除记录，因此当前配置报告会把全部可用模板加入同一个排除文件列表。
    """

    waiver_work = output / "soc_waiver"
    reset_generated(waiver_work, output)
    waiver_work.mkdir(parents=True)
    run(
        [
            str(RUN_URG),
            "-full64",
            "-dir",
            str(vdb),
            "-hier",
            str(hierarchy),
            "-metric",
            SOC_WAIVER_METRIC_ARG,
            "-dump",
            "full_exclusions",
            SOC_WAIVER_METRIC_ARG,
            "-report",
            str(waiver_work / "template_report"),
            "-format",
            "text",
            "-show",
            "ratios",
        ],
        cwd=waiver_work,
    )
    templates = {
        metric: waiver_work / f"fullexclude_module.{metric}"
        for metric in SOC_WAIVER_METRICS
    }
    template = templates["line"]
    elfile = output / "soc_line_waivers.el"
    audit_report = output / "soc_line_waivers.json"
    require_paths(
        [
            template,
            *templates.values(),
            raw_report / "modinfo.txt",
            evidence_manifest,
        ]
    )
    generator_command = [
        sys.executable,
        str(SOC_WAIVER_GENERATOR),
        "--pipeline-stages",
        str(PIPELINE_STAGES),
        "--report",
        str(raw_report / "modinfo.txt"),
        "--template",
        str(template),
        "--evidence",
        str(evidence_manifest),
        "--output",
        str(elfile),
        "--audit-report",
        str(audit_report),
    ]
    for metric in SOC_WAIVER_METRICS[1:]:
        metric_template = templates[metric]
        generator_command.extend(
            ["--metric-template", f"{metric}={metric_template}"]
        )
    run(generator_command)

    elfilelist = output / "soc_line_waivers.elfilelist"
    require_paths([elfilelist])

    waived_report = output / "report_waived"
    reset_generated(waived_report, output)
    run(
        [
            str(RUN_URG),
            "-full64",
            "-dir",
            str(vdb),
            "-hier",
            str(hierarchy),
            "-metric",
            SOC_REPORT_METRIC_ARG,
            "-elfilelist",
            str(elfilelist),
            "-excl_propagation",
            "-excl_strict",
            "-report",
            str(waived_report),
            "-format",
            "text",
            "-show",
            "ratios",
        ]
    )
    for scope in ("total", "module-definition"):
        run(
            [
                sys.executable,
                str(COVERAGE_CHECK),
                "--dashboard",
                str(waived_report / "dashboard.txt"),
                "--scope",
                scope,
                "--metric",
                "line",
                "--minimum",
                "100",
            ]
        )
    return {
        "elfile": elfile,
        "elfilelist": elfilelist,
        "audit_report": audit_report,
        "waived_report": waived_report / "dashboard.txt",
    }


def generate_soc_raw_report(
    vdb: Path, output: Path, hierarchy: Path
) -> Path:
    """生成未应用排除设置且包含全部可用代码覆盖指标的片上系统报告。"""

    report = output / "report"
    reset_generated(report, output)
    run(
        [
            str(RUN_URG),
            "-full64",
            "-dir",
            str(vdb),
            "-hier",
            str(hierarchy),
            "-metric",
            SOC_REPORT_METRIC_ARG,
            "-report",
            str(report),
            "-format",
            "text",
            "-show",
            "ratios",
        ]
    )
    require_paths([report / "dashboard.txt", report / "modinfo.txt"])
    return report


def refresh_soc_waiver_only(
    args: argparse.Namespace, output: Path
) -> int:
    """根据已有且已经通过的片上系统覆盖率数据库刷新当前配置的排除文件。"""

    if args.variant != "soc":
        raise RuntimeError("--waiver-only requires --variant soc")
    union_vdb = output / "module_system_union_rv32_single.vdb"
    evidence_manifest = output / "non_dead_line_manifest.json"
    require_paths(
        [
            RUN_URG,
            COVERAGE_CHECK,
            SOC_WAIVER_GENERATOR,
            SOC_HIER_GENERATOR,
            union_vdb,
            evidence_manifest,
        ]
    )
    hierarchy, hierarchy_audit = generate_soc_hierarchy(union_vdb, output)
    verdi_hierarchy = output / SOC_VERDI_HIER_FILENAME
    report = generate_soc_raw_report(union_vdb, output, hierarchy)
    design = inspect_soc_rtl_design(union_vdb)
    for scope, minimum in (
        ("total", args.minimum_line),
        ("module-definition", args.minimum_module_line),
    ):
        run(
            [
                sys.executable,
                str(COVERAGE_CHECK),
                "--dashboard",
                str(report / "dashboard.txt"),
                "--scope",
                scope,
                "--metric",
                "line",
                "--minimum",
                str(minimum),
            ]
        )
    waiver_result = generate_soc_line_waiver(
        vdb=union_vdb,
        hierarchy=hierarchy,
        raw_report=report,
        evidence_manifest=evidence_manifest,
        output=output,
    )

    manifest_path = output / "manifest.json"
    manifest: dict[str, object] = {}
    if manifest_path.is_file():
        loaded = json.loads(manifest_path.read_text())
        if not isinstance(loaded, dict):
            raise RuntimeError(f"{manifest_path}: invalid coverage manifest")
        manifest = loaded
    manifest.update(
        {
            "variant": "soc",
            "pipeline_stages": PIPELINE_STAGES,
            "merged_database": str(union_vdb),
            "merged_database_design": "soc_rtl_only",
            "design_top": design["top"],
            "design_module_count": len(design["module_names"]),
            "design_source_file_count": design["source_file_count"],
            "report": str(report / "dashboard.txt"),
            "line_scope": str(hierarchy),
            "verdi_hierarchy": str(verdi_hierarchy),
            "owned_hierarchy_audit": str(hierarchy_audit),
            "waiver_metrics": list(SOC_WAIVER_METRICS),
            "raw_coverage_adjustments": "none",
            "verdi_line_waiver": str(waiver_result["elfile"]),
            "verdi_waiver_elfilelist": str(waiver_result["elfilelist"]),
            "waiver_audit_report": str(waiver_result["audit_report"]),
            "waived_report": str(waiver_result["waived_report"]),
            "waived_product_instance_line_coverage": "100.00%",
            "waived_module_definition_line_coverage": "100.00%",
            "waiver_refresh_only": True,
        }
    )
    manifest_path.write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n"
    )
    print(f"PASS: refreshed SoC waiver manifest {manifest_path}")
    return 0


def main() -> int:
    args = parse_args()
    if args.require_coverage_min_programs and not args.coverage_min:
        raise RuntimeError(
            "the coverage-minimum program inventory requires --coverage-min"
        )
    if (
        args.variant == "multi"
        and args.coverage_min
        and not args.require_coverage_min_programs
    ):
        raise RuntimeError(
            "coverage-minimum multi merge requires its fixed program inventory"
        )
    validate_directed_case_inventory()
    module_manifest_path = args.module_manifest.resolve()
    memory_manifest_path = args.memory_manifest.resolve()
    manifest_path = args.system_manifest.resolve()
    output = args.output.resolve()
    if args.waiver_only:
        return refresh_soc_waiver_only(args, output)
    required_paths = [
        module_manifest_path,
        memory_manifest_path,
        manifest_path,
        RUN_URG,
        COVERAGE_CHECK,
        EXU_CHECK,
        DIRECTED_CHECK,
        NON_DEAD_LINE_CHECK,
    ]
    if args.variant == "soc":
        required_paths += [
            SOC_WAIVER_GENERATOR,
            SOC_HIER_GENERATOR,
            SOC_REFERENCE / "compile.vdb",
            SOC_REFERENCE / "test.vdb",
            SOC_REFERENCE / "report/modlist.txt",
        ]
    require_paths(required_paths)
    module_cases = read_module_case_collection(module_manifest_path)
    memory_cases = read_memory_path_case_collection(memory_manifest_path)

    def case_outputs(case_id: str) -> dict[str, object]:
        record = module_cases.get(case_id)
        if record is None:
            raise RuntimeError(f"module case is missing: {case_id}")
        outputs = record.get("outputs")
        if not isinstance(outputs, dict):
            raise RuntimeError(f"module case has invalid outputs: {case_id}")
        return outputs

    def case_path(case_id: str, output_name: str) -> Path:
        value = case_outputs(case_id).get(output_name)
        if not isinstance(value, str) or not value:
            raise RuntimeError(
                f"module case {case_id} has no {output_name} output"
            )
        return Path(value).resolve()

    def case_vdbs(case_id: str) -> list[Path]:
        return [
            case_path(case_id, "compile_vdb"),
            case_path(case_id, "test_vdb"),
        ]
    manifest = json.loads(manifest_path.read_text())
    validate_system_evidence(manifest, coverage_min=args.coverage_min)
    (
        program_vdbs,
        program_manifest_records,
        program_matrix_validation,
    ) = read_program_coverage_manifests(
        args.program_manifest,
        pipeline_stages=PIPELINE_STAGES,
        require_complete_matrix=args.require_complete_program_matrix,
        require_coverage_min_programs=args.require_coverage_min_programs,
    )

    raw_system_vdbs = manifest.get("coverage_vdbs")
    if not isinstance(raw_system_vdbs, list) or not raw_system_vdbs:
        raise RuntimeError("system manifest contains no coverage_vdbs")
    raw_system_compile_vdbs = manifest.get("system_compile_vdbs")
    if (
        not isinstance(raw_system_compile_vdbs, list)
        or not raw_system_compile_vdbs
        or not all(isinstance(path, str) for path in raw_system_compile_vdbs)
    ):
        raise RuntimeError("system manifest contains no system_compile_vdbs")
    system_compile_vdbs = [
        Path(path).resolve() for path in raw_system_compile_vdbs
    ]
    require_paths(system_compile_vdbs)
    expected_system_compile_vdbs = {
        (BUILD / "system/compile.vdb").resolve(),
        (BUILD / "feature_rv32_full/system/compile.vdb").resolve(),
        (BUILD / "feature_rv64_full/system/compile.vdb").resolve(),
    }
    if set(system_compile_vdbs) != expected_system_compile_vdbs:
        raise RuntimeError("system manifest compile VDB inventory mismatch")
    baseline_system_vdbs = [Path(str(path)).resolve() for path in raw_system_vdbs]
    memory_vdbs = [
        Path(str(record["outputs"][output_name])).resolve()
        for record in memory_cases.values()
        for output_name in ("compile_vdb", "test_vdb")
    ]
    require_paths(memory_vdbs)
    duplicate_system_vdbs = set(baseline_system_vdbs).intersection(program_vdbs)
    if duplicate_system_vdbs:
        duplicate_text = ", ".join(
            str(path) for path in sorted(duplicate_system_vdbs, key=str)
        )
        raise RuntimeError(
            "program coverage VDB duplicates a baseline system VDB: "
            f"{duplicate_text}"
        )
    system_inputs = [
        *system_compile_vdbs,
        *baseline_system_vdbs,
        *program_vdbs,
        *memory_vdbs,
    ]
    soc_reference_inputs = [
        SOC_REFERENCE / "compile.vdb",
        SOC_REFERENCE / "test.vdb",
    ]
    exu_case_ids = (
        "module/special/exu_feature",
        "module/special/exu_lsu_state_recovery",
    )
    exu_inputs = [
        path for case_id in exu_case_ids for path in case_vdbs(case_id)
    ]
    unit_case_ids = (
        "module/unit/alkaid_gpr_test",
        "module/unit/alkaid_rvc_test",
        "module/unit/alkaid_plic_arbiter_test",
        "module/unit/csr_forward",
    )
    unit_inputs = [
        path for case_id in unit_case_ids for path in case_vdbs(case_id)
    ]
    # 混合多个不同顶层模块的覆盖率数据库只保留首个设计定义，控制与状态寄存器用例必须使用原始编译和仿真数据库。
    csr_forward_inputs = case_vdbs("module/unit/csr_forward")
    directed_inputs = {
        name: case_vdbs(f"module/directed/{name}")
        for name in DIRECTED_CASE_MINIMUMS
    }
    multiplier_inputs = {
        "rv64_default": case_vdbs("module/special/mul_rv64"),
        "rv64_segmented": case_vdbs(
            "module/special/mul_rv64_segmented"
        ),
        "area_recovery": case_vdbs(
            "module/special/mul_area_recovery"
        ),
        "rv32_single": case_vdbs("module/special/mul_rv32_single"),
    }
    rvc_inputs = case_vdbs("module/special/rvc_rv64")
    perf_probe_inputs = case_vdbs("module/special/perf_probe")
    require_paths(
        (
            soc_reference_inputs
            if args.variant == "soc"
            else []
        )
        + system_inputs
        + exu_inputs
        + unit_inputs
        + [
            path
            for case_inputs in directed_inputs.values()
            for path in case_inputs
        ]
        + [
            path
            for case_inputs in multiplier_inputs.values()
            for path in case_inputs
        ]
        + rvc_inputs
        + perf_probe_inputs
    )

    run(
        [
            sys.executable,
            str(EXU_CHECK),
            "--minimum",
            "99",
            str(case_path("module/special/exu_feature", "run_log")),
        ]
    )
    run(
        [
            sys.executable,
            str(EXU_CHECK),
            "--minimum",
            "99",
            str(
                case_path(
                    "module/special/exu_lsu_state_recovery", "run_log"
                )
            ),
        ]
    )
    for case_id in unit_case_ids:
        run(
            [
                sys.executable,
                str(DIRECTED_CHECK),
                "--module",
                case_id.rsplit("/", 1)[-1].removeprefix("alkaid_").removesuffix("_test"),
                "--minimum",
                "1",
                str(case_path(case_id, "run_log")),
            ]
        )
    for name, minimum in DIRECTED_CASE_MINIMUMS.items():
        run(
            [
                sys.executable,
                str(DIRECTED_CHECK),
                "--module",
                DIRECTED_CASE_CHECK_MODULES.get(name, name),
                "--minimum",
                str(minimum),
                str(case_path(f"module/directed/{name}", "run_log")),
            ]
        )
    run(
        [
            sys.executable,
            str(DIRECTED_CHECK),
            "--module",
            "mul_rv64",
            "--minimum",
            str(MUL_RV64_MINIMUM),
            str(case_path("module/special/mul_rv64", "run_log")),
        ]
    )
    run(
        [
            sys.executable,
            str(DIRECTED_CHECK),
            "--module",
            "mul_rv64_segmented",
            "--minimum",
            str(MUL_RV64_MINIMUM),
            str(
                case_path("module/special/mul_rv64_segmented", "run_log")
            ),
        ]
    )
    run(
        [
            sys.executable,
            str(DIRECTED_CHECK),
            "--module",
            "mul_area_recovery",
            "--minimum",
            str(MUL_AREA_RECOVERY_MINIMUM),
            str(
                case_path("module/special/mul_area_recovery", "run_log")
            ),
        ]
    )
    run(
        [
            sys.executable,
            str(DIRECTED_CHECK),
            "--module",
            "mul_rv32_single",
            "--minimum",
            str(MUL_RV32_SINGLE_MINIMUM),
            str(case_path("module/special/mul_rv32_single", "run_log")),
        ]
    )
    run(
        [
            sys.executable,
            str(DIRECTED_CHECK),
            "--module",
            "rvc_rv64",
            "--minimum",
            str(RVC_RV64_MINIMUM),
            str(case_path("module/special/rvc_rv64", "run_log")),
        ]
    )
    run(
        [
            sys.executable,
            str(DIRECTED_CHECK),
            "--module",
            "perf_probe",
            "--minimum",
            str(PERF_PROBE_MINIMUM),
            str(case_path("module/special/perf_probe", "run_log")),
        ]
    )

    output.mkdir(parents=True, exist_ok=True)
    soc_reference_merged: Path | None = None
    if args.variant == "soc":
        soc_reference_merged = merge_database(
            soc_reference_inputs, output / "soc_reference_merged"
        )
        inspect_soc_rtl_design(soc_reference_merged)
    system_merged = merge_database(system_inputs, output / "system_merged")
    exu_merged = merge_database(exu_inputs, output / "exu_merged")
    # 单元用例使用不同的顶层设计，普通数据库合并会丢弃首个设计以外的模块；
    # 使用设计联合保留通用寄存器、压缩指令、平台中断控制器和控制与状态寄存器用例。
    unit_merged = merge_code_union(
        unit_inputs,
        output / "unit_merged",
        output / "logs/merge_unit.log",
    )
    directed_merged = {
        name: merge_database(
            case_inputs, output / f"directed_{name}_merged"
        )
        for name, case_inputs in directed_inputs.items()
    }
    multiplier_merged = {
        name: merge_database(
            case_inputs, output / f"multiplier_{name}_merged"
        )
        for name, case_inputs in multiplier_inputs.items()
    }
    rvc_merged = merge_database(rvc_inputs, output / "rvc_rv64_merged")
    perf_probe_merged = merge_database(
        perf_probe_inputs, output / "perf_probe_merged"
    )

    if args.variant == "multi":
        multi_inputs = [
            system_merged,
            exu_merged,
            unit_merged,
            *directed_merged.values(),
            *multiplier_merged.values(),
            rvc_merged,
            perf_probe_merged,
        ]
        multi_vdb = merge_code_union(
            multi_inputs,
            output / "module_system_multi",
            output / "logs/merge_multi.log",
        )
        multi_report = output / "report_multi"
        reset_generated(multi_report, output)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-dir",
                str(multi_vdb),
                "-report",
                str(multi_report),
                "-format",
                "text",
                "-show",
                "ratios",
            ]
        )
        require_paths(
            [
                multi_vdb,
                multi_report / "dashboard.txt",
                multi_report / "modinfo.txt",
            ]
        )
        multi_design = inspect_multi_design(multi_vdb)
        # 单个配置的多设计报告与其它流水线配置相互独立。只有构建最终跨配置原始合并结果时，才检查片上系统排除目标在其它配置中的执行记录。
        waiver_coverage = {
            "status": "deferred_to_cross_profile_union",
            "checked": False,
        }
        multi_result = {
            "coverage_backend": "vcs_vdb_urg_code_union",
            "coverage_scope": (
                "coverage_min" if args.coverage_min else "complete"
            ),
            "variant": "multi",
            "pipeline_stages": PIPELINE_STAGES,
            "module_case_manifest": str(module_manifest_path),
            "memory_path_case_manifest": str(memory_manifest_path),
            "system_manifest": str(manifest_path),
            "program_coverage_manifests": program_manifest_records,
            "program_matrix_validation": program_matrix_validation,
            "first_stage_databases": {
                "system": str(system_merged),
                "program_system_vdbs": list(map(str, program_vdbs)),
                "memory_path_vdbs": list(map(str, memory_vdbs)),
                "exu_full_feature": str(exu_merged),
                "leaf_modules": str(unit_merged),
                "coverage_directed": {
                    name: str(path)
                    for name, path in directed_merged.items()
                },
                "multiplier_configurations": {
                    name: str(path)
                    for name, path in multiplier_merged.items()
                },
                "rvc_configurations": {
                    "rv64": str(rvc_merged),
                },
                "performance_probe": str(perf_probe_merged),
            },
            "merged_database": str(multi_vdb),
            "merged_database_design": (
                "multi_configuration_with_testbench"
            ),
            "merged_input_databases": list(map(str, multi_inputs)),
            "design_tops": multi_design["top_instances"],
            "design_top_count": len(multi_design["top_instances"]),
            "design_module_count": len(multi_design["module_names"]),
            "design_source_file_count": (
                multi_design["source_file_count"]
            ),
            "rtl_source_file_count": (
                multi_design["rtl_source_file_count"]
            ),
            "verification_source_file_count": (
                multi_design["verification_source_file_count"]
            ),
            "report": str(multi_report / "dashboard.txt"),
            # merge_all 在接受一个配置的覆盖率数据库前会检查这些来源字段。coverage_adjustments 字段继续兼容已有清单，waiver_status 字段则明确记录新清单是否加载排除数据。
            "coverage_adjustments": "none",
            "waiver_status": "not_loaded",
            "soc_waiver_coverage": waiver_coverage,
            "input_database_count": len(multi_inputs),
            "program_system_vdb_count": len(program_vdbs),
            "memory_path_vdb_count": len(memory_vdbs),
        }
        multi_manifest = output / "manifest_multi.json"
        multi_manifest.write_text(
            json.dumps(multi_result, indent=2, ensure_ascii=False) + "\n"
        )
        print(f"PASS: merged coverage manifest {multi_manifest}")
        return 0

    if soc_reference_merged is None:
        raise RuntimeError("SoC coverage reference was not generated")
    import_records: list[dict[str, object]] = []
    system_root_records = owned_soc_import_roots(
        soc_reference_merged, system_merged
    )
    system_root_modules = [
        str(record["module"]) for record in system_root_records
    ]
    system_import_audit = output / SOC_IMPORT_AUDIT_FILENAME
    write_owned_soc_import_audit(
        system_import_audit,
        reference=soc_reference_merged,
        system=system_merged,
        roots=system_root_records,
    )

    def import_step(
        name: str,
        reference: Path,
        inputs: list[Path],
        modules: list[str],
        target_base: Path,
    ) -> Path:
        result = import_module_coverage(
            reference,
            inputs,
            modules,
            target_base,
            output / "logs" / f"import_{name}.log",
        )
        import_records.append(
            {
                "name": name,
                "inputs": list(map(str, inputs)),
                "modules": modules,
                "output": str(result),
            }
        )
        return result

    mapped_vdb = import_step(
        "system_owned_soc",
        soc_reference_merged,
        [system_merged],
        system_root_modules,
        output / "soc_with_system",
    )
    mapped_vdb = import_step(
        "exu_mul_buffer",
        mapped_vdb,
        [exu_merged],
        ["exu", "exu_alu", "exu_lsu", "exu_mul"],
        output / "soc_with_exu",
    )
    # 控制与状态寄存器的独立定向用例例化完整 csr 模块。将其覆盖数据导入片上系统的同名模块，
    # 使控制与状态寄存器地址选择和写后读前递由定向测试记录，而不是停留在独立测试层次。
    mapped_vdb = import_step(
        "unit_csr",
        mapped_vdb,
        csr_forward_inputs,
        ["csr"],
        output / "soc_with_unit_csr",
    )
    reference_module_names = {
        instance.module
        for instance in read_hierarchy_instances(soc_reference_merged).values()
    }
    for name, database in directed_merged.items():
        source_module_names = {
            instance.module
            for instance in read_hierarchy_instances(database).values()
        }
        candidate_modules = list(DIRECTED_CASE_MODULES[name])
        mapped_modules = [
            module_name
            for module_name in candidate_modules
            if module_name in reference_module_names
            and module_name in source_module_names
        ]
        if not mapped_modules:
            import_records.append(
                {
                    "name": f"directed_{name}",
                    "inputs": [str(database)],
                    "modules": [],
                    "candidate_modules": candidate_modules,
                    "status": "not_elaborated_in_soc_reference",
                }
            )
            continue
        mapped_vdb = import_step(
            f"directed_{name}",
            mapped_vdb,
            [database],
            mapped_modules,
            output / f"soc_with_directed_{name}",
        )
    mapped_vdb = import_step(
        "multiplier_area_recovery",
        mapped_vdb,
        [multiplier_merged["area_recovery"]],
        ["mul"],
        output / "module_system_union",
    )
    mapped_vdb = import_step(
        "multiplier_rv32_single",
        mapped_vdb,
        [multiplier_merged["rv32_single"]],
        ["mul"],
        output / "module_system_union_rv32_single",
    )

    union_vdb = mapped_vdb
    hierarchy, hierarchy_audit = generate_soc_hierarchy(union_vdb, output)
    verdi_hierarchy = output / SOC_VERDI_HIER_FILENAME
    report = generate_soc_raw_report(union_vdb, output, hierarchy)
    require_paths([union_vdb])
    final_design = inspect_soc_rtl_design(union_vdb)
    run(
        [
            sys.executable,
            str(COVERAGE_CHECK),
            "--dashboard",
            str(report / "dashboard.txt"),
            "--scope",
            "total",
            "--metric",
            "line",
            "--minimum",
            str(args.minimum_line),
        ]
    )
    run(
        [
            sys.executable,
            str(COVERAGE_CHECK),
            "--dashboard",
            str(report / "dashboard.txt"),
            "--scope",
            "module-definition",
            "--metric",
            "line",
            "--minimum",
            str(args.minimum_module_line),
        ]
    )
    non_dead_manifest = output / "non_dead_line_manifest.json"
    non_dead_baseline = (
        BUILD / "riscv_dv/regression/coverage/core_functional_raw/modinfo.txt"
    )
    profile_waivers = profile_waiver_targets_in_baseline(
        non_dead_baseline
    )
    # 补充记录可以来自其它流水线配置的模块定向用例。指令程序数据库
    # 不例化全部 SoC 模块，因此仅加入其它配置的模块报告无法检查 CLINT
    # 等只在模块用例中出现的配置分支。
    supplemental_profile_reports: list[Path] = []
    for stage in (3, 4, 5):
        if stage == PIPELINE_STAGES:
            continue
        other_manifest = (
            BUILD.parent
            / f"p{stage}"
            / "coverage/module_cases/manifest.json"
        )
        if not other_manifest.is_file():
            continue
        other_data = json.loads(other_manifest.read_text())
        other_cases = other_data.get("cases", [])
        if not isinstance(other_cases, list):
            raise RuntimeError(f"invalid module case list: {other_manifest}")
        for other_case in other_cases:
            if not isinstance(other_case, dict):
                continue
            other_outputs = other_case.get("outputs")
            if not isinstance(other_outputs, dict):
                continue
            dashboard = other_outputs.get("dashboard")
            if isinstance(dashboard, str) and dashboard:
                supplemental_profile_reports.append(
                    Path(dashboard).resolve().parent / "modinfo.txt"
                )
    run(
        [
            sys.executable,
            str(NON_DEAD_LINE_CHECK),
            "--baseline-report",
            str(non_dead_baseline),
            *(
                item
                for record in module_cases.values()
                if record.get("tool") == "vcs"
                for item in (
                    "--report",
                    str(
                        Path(str(record["outputs"]["dashboard"]))
                        .resolve()
                        .parent
                        / "modinfo.txt"
                    ),
                )
            ),
            *(
                item
                for report_path in supplemental_profile_reports
                for item in ("--report", str(report_path))
            ),
            *(
                item
                for stage in (3, 4, 5)
                if stage != PIPELINE_STAGES
                for item in (
                    "--report",
                    str(
                        BUILD.parent
                        / f"p{stage}"
                        / "riscv_dv/regression/coverage/core_functional_raw"
                        / "modinfo.txt"
                    ),
                )
            ),
            *(
                item
                # 该检查读取 URG 的 modinfo 行覆盖对象。连续赋值等物理源码行
                # 会归并为一个对象，因而只能审计实际可选的 waiver 对象行。
                for module_name, source_line in profile_waivers
                for item in ("--waive", f"{module_name}:{source_line}")
            ),
            "--allow-waive-not-in-baseline",
            "--output",
            str(non_dead_manifest),
        ]
    )
    non_dead_result = json.loads(non_dead_manifest.read_text())
    audited_covered = int(non_dead_result["covered_count"])
    audited_total = int(non_dead_result["target_count"])
    waiver_result = generate_soc_line_waiver(
        vdb=union_vdb,
        hierarchy=hierarchy,
        raw_report=report,
        evidence_manifest=non_dead_manifest,
        output=output,
    )

    result = {
        "coverage_backend": "vcs_vdb_urg_reference_map",
        "coverage_scope": "coverage_min" if args.coverage_min else "complete",
        "variant": "soc",
        "pipeline_stages": PIPELINE_STAGES,
        "module_case_manifest": str(module_manifest_path),
        "memory_path_case_manifest": str(memory_manifest_path),
        "system_manifest": str(manifest_path),
        "program_coverage_manifests": program_manifest_records,
        "program_matrix_validation": program_matrix_validation,
        "first_stage_databases": {
            "soc_rtl_reference": str(soc_reference_merged),
            "system": str(system_merged),
            "program_system_vdbs": list(map(str, program_vdbs)),
            "memory_path_vdbs": list(map(str, memory_vdbs)),
            "exu_full_feature": str(exu_merged),
            "leaf_modules": str(unit_merged),
            "coverage_directed": {
                name: str(path)
                for name, path in directed_merged.items()
            },
            "multiplier_configurations": {
                name: str(path)
                for name, path in multiplier_merged.items()
            },
        },
        "merged_database": str(union_vdb),
        "merged_database_design": "soc_rtl_only",
        "design_top": final_design["top"],
        "design_module_count": len(final_design["module_names"]),
        "design_source_file_count": final_design["source_file_count"],
        "coverage_imports": import_records,
        "owned_system_import_roots": str(system_import_audit),
        "report": str(report / "dashboard.txt"),
        "line_scope": str(hierarchy),
        "verdi_hierarchy": str(verdi_hierarchy),
        "owned_hierarchy_audit": str(hierarchy_audit),
        "waiver_metrics": list(SOC_WAIVER_METRICS),
        "raw_coverage_adjustments": "none",
        "verdi_line_waiver": str(waiver_result["elfile"]),
        "verdi_waiver_elfilelist": str(waiver_result["elfilelist"]),
        "waiver_audit_report": str(waiver_result["audit_report"]),
        "waived_report": str(waiver_result["waived_report"]),
        "waived_product_instance_line_coverage": "100.00%",
        "waived_module_definition_line_coverage": "100.00%",
        "audited_non_dead_source_lines": (
            f"{audited_covered}/{audited_total}"
        ),
        "non_dead_line_manifest": str(non_dead_manifest),
        "rv64_multiplier_evidence": {
            "run_log": str(case_path("module/special/mul_rv64", "run_log")),
            "coverage_report": str(
                case_path("module/special/mul_rv64", "dashboard")
            ),
            "merged_with_rv32_module_system": False,
        },
        "rv64_segmented_multiplier_evidence": {
            "run_log": str(
                case_path("module/special/mul_rv64_segmented", "run_log")
            ),
            "coverage_report": str(
                case_path(
                    "module/special/mul_rv64_segmented", "dashboard"
                )
            ),
            "merged_with_rv32_module_system": False,
        },
        "area_multiplier_recovery_evidence": {
            "run_log": str(
                case_path("module/special/mul_area_recovery", "run_log")
            ),
            "coverage_report": str(
                case_path(
                    "module/special/mul_area_recovery", "dashboard"
                )
            ),
            "merged_with_rv32_module_system": True,
        },
        "exu_lsu_state_recovery_evidence": {
            "run_log": str(
                case_path(
                    "module/special/exu_lsu_state_recovery", "run_log"
                )
            ),
            "coverage_report": str(
                case_path(
                    "module/special/exu_lsu_state_recovery", "dashboard"
                )
            ),
        },
        "minimum_product_instance_line_coverage": args.minimum_line,
        "minimum_module_definition_line_coverage": (
            args.minimum_module_line
        ),
        "system_input_count": len(system_inputs),
        "program_system_vdb_count": len(program_vdbs),
        "exu_input_count": len(exu_inputs),
        "leaf_module_input_count": len(unit_inputs),
        "coverage_directed_input_count": sum(
            len(case_inputs)
            for case_inputs in directed_inputs.values()
        ),
        "multiplier_configuration_input_count": sum(
            len(case_inputs)
            for case_inputs in multiplier_inputs.values()
        ),
        "performance_probe_input_count": len(perf_probe_inputs),
    }
    (output / "manifest.json").write_text(
        json.dumps(result, indent=2, ensure_ascii=False) + "\n"
    )
    print(f"PASS: merged coverage manifest {output / 'manifest.json'}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except subprocess.CalledProcessError as error:
        print(
            f"FAIL: command exited with status {error.returncode}: "
            f"{' '.join(error.cmd)}",
            file=sys.stderr,
        )
        raise SystemExit(error.returncode)
    except (FileNotFoundError, RuntimeError, KeyError, ValueError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
