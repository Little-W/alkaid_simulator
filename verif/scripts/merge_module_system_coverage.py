#!/usr/bin/env python3
"""合并已通过的模块级与系统级VDB。

soc版本以单独编译的SoC RTL数据库作为参考设计，只保留产品配置RTL；
multi版本保留各参数配置、testbench和功能覆盖定义。
"""

from __future__ import annotations

import argparse
from collections import defaultdict
import gzip
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
BUILD = ROOT / "build/verif"
RTL_ROOT = ROOT / "deps/hardware-level/src/alkaid/rtl"
RUN_URG = VERIF / "scripts/run_urg.sh"
COVERAGE_CHECK = VERIF / "scripts/check_urg_coverage.py"
EXU_CHECK = VERIF / "scripts/check_exu_feature.py"
UVM_CHECK = VERIF / "scripts/check_uvm_coverage.py"
DIRECTED_CHECK = VERIF / "scripts/check_coverage_directed.py"
NON_DEAD_LINE_CHECK = (
    VERIF / "scripts/check_non_dead_line_coverage.py"
)
SOC_WAIVER_GENERATOR = VERIF / "scripts/generate_soc_line_waivers.py"
SOC_CORE_HIER = VERIF / "coverage/soc_core.cm_hier"
SOC_REFERENCE = BUILD / "coverage/soc_reference"
DIRECTED_CASE_MINIMUMS = {
    "reg_wb_fifo": 11,
    "ifu_axi_master": 6,
    "dispatch_pipe": 3,
    "dispatch": 2,
    "hdu": 7,
    "sbpu": 12,
}
MUL_RV64_MINIMUM = 55
MUL_AREA_RECOVERY_MINIMUM = 7


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--variant",
        choices=("soc", "multi"),
        default="soc",
        help="soc只保留产品RTL，multi保留多配置和testbench",
    )
    parser.add_argument(
        "--system-manifest",
        type=Path,
        default=BUILD / "riscv_dv/regression/manifest.json",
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
    return parser.parse_args()


def require_paths(paths: list[Path]) -> None:
    missing = [str(path) for path in paths if not path.exists()]
    if missing:
        raise FileNotFoundError(
            "missing coverage prerequisites:\n" + "\n".join(missing)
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
    """生成保留所有设计配置和testbench定义的数据库。"""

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
) -> Path:
    """把指定RTL模块的覆盖数据导入SoC参考设计。"""

    target = target_base.with_suffix(".vdb")
    reset_generated(target, target_base.parent)
    run_logged(
        [
            str(RUN_URG),
            "-full64",
            "-lca",
            "-flex_merge",
            "reference",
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
        ],
        log,
    )
    if not target.is_dir():
        raise RuntimeError(f"URG did not create mapped database {target}")
    inspect_soc_rtl_design(target)
    return target


def read_gzip_xml(path: Path) -> ET.Element:
    """读取VDB中的gzip XML文件。"""

    with gzip.open(path, "rb") as stream:
        return ET.parse(stream).getroot()


def inspect_design(vdb: Path) -> dict[str, object]:
    """读取VDB的顶层、模块和源文件清单。"""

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
    """确认VDB只有一个SoC顶层，并且源码文件全部来自RTL目录。"""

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
    """确认多配置VDB同时保留SoC、模块测试顶层和验证源码。"""

    inventory = inspect_design(vdb)
    top_instances = inventory["top_instances"]
    module_names = inventory["module_names"]
    source_paths = inventory["source_paths"]
    assert isinstance(top_instances, list)
    assert isinstance(module_names, list)
    assert isinstance(source_paths, list)
    required_tops = {
        "alkaid_system_uvm_top",
        "alkaid_unit_tb",
        "exu_feature_tb",
        "mul_rv64_tb",
        "mul_rv64_segmented_tb",
        "mul_area_recovery_tb",
        *(
            f"{module_name}_cov_tb"
            for module_name in DIRECTED_CASE_MINIMUMS
        ),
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


def validate_system_evidence(manifest: dict[str, object]) -> None:
    test_records = manifest.get("tests")
    focus_records = manifest.get("focused_tests")
    if not isinstance(test_records, list) or not test_records:
        raise RuntimeError("system manifest contains no differential tests")
    if not isinstance(focus_records, list) or len(focus_records) < 8:
        raise RuntimeError("system manifest does not contain all focused tests")
    for record in test_records:
        if not isinstance(record, dict):
            raise RuntimeError("invalid system test record")
        diff_report = Path(str(record["diff_report"]))
        rtl_log = Path(str(record["rtl_log"]))
        require_paths([diff_report, rtl_log])
        if "PASS: 32/32 architectural signature words match Spike" not in (
            diff_report.read_text(errors="replace")
        ):
            raise RuntimeError(f"differential test did not pass: {diff_report}")
        log_text = rtl_log.read_text(errors="replace")
        if (
            "RISCV_DV_TOHOST PASS" not in log_text
            or "UVM_ERROR :    0" not in log_text
            or "UVM_FATAL :    0" not in log_text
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
            or "UVM_ERROR :    0" not in log_text
            or "UVM_FATAL :    0" not in log_text
        ):
            raise RuntimeError(f"focused test did not pass: {rtl_log}")


def canonical_module(module_name: str) -> str:
    """去掉URG附加的参数展开说明。"""

    return module_name.split(" ( parameter", 1)[0]


def read_module_line_counts(path: Path) -> dict[str, dict[int, int]]:
    """读取模块定义line计数，同名配置的多段记录取最大值。"""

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


def verify_multi_covers_soc_waivers(
    waiver_audit: Path, multi_modinfo: Path
) -> dict[str, object]:
    """确认SoC waiver的每个源码行在multi原始报告中均已执行。"""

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


def generate_soc_line_waiver(
    *,
    vdb: Path,
    raw_report: Path,
    evidence_manifest: Path,
    output: Path,
) -> dict[str, Path]:
    """生成waiver文件，并用独立URG报告确认line达到100%。"""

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
            str(SOC_CORE_HIER),
            "-metric",
            "line",
            "-dump",
            "full_exclusions",
            "line",
            "-report",
            str(waiver_work / "template_report"),
            "-format",
            "text",
            "-show",
            "ratios",
        ],
        cwd=waiver_work,
    )
    template = waiver_work / "fullexclude_module.line"
    elfile = output / "soc_line_waivers.el"
    audit_report = output / "soc_line_waivers.json"
    require_paths([template, raw_report / "modinfo.txt", evidence_manifest])
    run(
        [
            sys.executable,
            str(SOC_WAIVER_GENERATOR),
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
    )

    waived_report = output / "report_waived"
    reset_generated(waived_report, output)
    run(
        [
            str(RUN_URG),
            "-full64",
            "-dir",
            str(vdb),
            "-hier",
            str(SOC_CORE_HIER),
            "-metric",
            "line",
            "-elfile",
            str(elfile),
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
        "audit_report": audit_report,
        "waived_report": waived_report / "dashboard.txt",
    }


def main() -> int:
    args = parse_args()
    manifest_path = args.system_manifest.resolve()
    output = args.output.resolve()
    require_paths(
        [
            manifest_path,
            RUN_URG,
            COVERAGE_CHECK,
            EXU_CHECK,
            UVM_CHECK,
            DIRECTED_CHECK,
            NON_DEAD_LINE_CHECK,
            SOC_WAIVER_GENERATOR,
            SOC_CORE_HIER,
            *(
                [
                    SOC_REFERENCE / "compile.vdb",
                    SOC_REFERENCE / "test.vdb",
                    SOC_REFERENCE / "report/modlist.txt",
                ]
                if args.variant == "soc"
                else []
            ),
            BUILD / "mul_rv64/run.log",
            BUILD / "coverage/mul_rv64/report/dashboard.txt",
            BUILD / "mul_rv64_segmented/run.log",
            BUILD / "coverage/mul_rv64_segmented/report/dashboard.txt",
            BUILD / "mul_area_recovery/run.log",
            BUILD / "coverage/mul_area_recovery/report/dashboard.txt",
            BUILD / "coverage_directed/exu_lsu_state_recovery/run.log",
            BUILD
            / "coverage/coverage_directed/exu_lsu_state_recovery"
            / "report/dashboard.txt",
        ]
    )
    manifest = json.loads(manifest_path.read_text())
    validate_system_evidence(manifest)

    raw_system_vdbs = manifest.get("coverage_vdbs")
    if not isinstance(raw_system_vdbs, list) or not raw_system_vdbs:
        raise RuntimeError("system manifest contains no coverage_vdbs")
    system_inputs = [
        BUILD / "uvm/system/compile.vdb",
        *(Path(str(path)) for path in raw_system_vdbs),
    ]
    soc_reference_inputs = [
        SOC_REFERENCE / "compile.vdb",
        SOC_REFERENCE / "test.vdb",
    ]
    exu_inputs = [
        BUILD / "exu_feature/compile.vdb",
        BUILD / "exu_feature/test.vdb",
        BUILD / "coverage_directed/exu_lsu_state_recovery/test.vdb",
    ]
    unit_inputs = [
        BUILD / "uvm/unit/compile.vdb",
        *(
            BUILD / f"uvm/unit/runs/{name}/test.vdb"
            for name in (
                "alkaid_gpr_test",
                "alkaid_rvc_test",
                "alkaid_plic_arbiter_test",
            )
        ),
    ]
    directed_inputs = {
        name: [
            BUILD / f"coverage_directed/{name}/compile.vdb",
            BUILD / f"coverage_directed/{name}/test.vdb",
        ]
        for name in DIRECTED_CASE_MINIMUMS
    }
    multiplier_inputs = {
        "rv64_default": [
            BUILD / "mul_rv64/compile.vdb",
            BUILD / "mul_rv64/test.vdb",
        ],
        "rv64_segmented": [
            BUILD / "mul_rv64_segmented/compile.vdb",
            BUILD / "mul_rv64_segmented/test.vdb",
        ],
        "area_recovery": [
            BUILD / "mul_area_recovery/compile.vdb",
            BUILD / "mul_area_recovery/test.vdb",
        ],
    }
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
    )

    run(
        [
            sys.executable,
            str(EXU_CHECK),
            "--minimum",
            "99",
            str(BUILD / "exu_feature/run.log"),
        ]
    )
    run(
        [
            sys.executable,
            str(EXU_CHECK),
            "--minimum",
            "99",
            str(
                BUILD
                / "coverage_directed/exu_lsu_state_recovery/run.log"
            ),
        ]
    )
    run(
        [
            sys.executable,
            str(UVM_CHECK),
            "--minimum",
            "99",
            *(
                str(BUILD / f"uvm/unit/runs/{name}/run.log")
                for name in (
                    "alkaid_gpr_test",
                    "alkaid_rvc_test",
                    "alkaid_plic_arbiter_test",
                )
            ),
        ]
    )
    for name, minimum in DIRECTED_CASE_MINIMUMS.items():
        run(
            [
                sys.executable,
                str(DIRECTED_CHECK),
                "--module",
                name,
                "--minimum",
                str(minimum),
                str(BUILD / f"coverage_directed/{name}/run.log"),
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
            str(BUILD / "mul_rv64/run.log"),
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
            str(BUILD / "mul_rv64_segmented/run.log"),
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
            str(BUILD / "mul_area_recovery/run.log"),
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
    unit_merged = merge_database(unit_inputs, output / "unit_merged")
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

    if args.variant == "multi":
        multi_inputs = [
            system_merged,
            exu_merged,
            unit_merged,
            *directed_merged.values(),
            *multiplier_merged.values(),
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
        waiver_coverage = verify_multi_covers_soc_waivers(
            output / "soc_line_waivers.json",
            multi_report / "modinfo.txt",
        )
        multi_result = {
            "coverage_backend": "vcs_vdb_urg_code_union",
            "variant": "multi",
            "system_manifest": str(manifest_path),
            "first_stage_databases": {
                "system": str(system_merged),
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
            "coverage_adjustments": "none",
            "soc_waiver_coverage": waiver_coverage,
            "input_database_count": len(multi_inputs),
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
        "system_core",
        soc_reference_merged,
        [system_merged],
        ["core_top"],
        output / "soc_with_system",
    )
    mapped_vdb = import_step(
        "exu_mul_buffer",
        mapped_vdb,
        [exu_merged],
        ["exu_mul"],
        output / "soc_with_exu",
    )
    for name, database in directed_merged.items():
        mapped_vdb = import_step(
            f"directed_{name}",
            mapped_vdb,
            [database],
            [name],
            output / f"soc_with_directed_{name}",
        )
    mapped_vdb = import_step(
        "multiplier_area_recovery",
        mapped_vdb,
        [multiplier_merged["area_recovery"]],
        ["mul"],
        output / "module_system_union",
    )

    union_vdb = mapped_vdb
    report = output / "report"
    reset_generated(report, output)
    run(
        [
            str(RUN_URG),
            "-full64",
            "-dir",
            str(union_vdb),
            "-hier",
            str(SOC_CORE_HIER),
            "-report",
            str(report),
            "-format",
            "text",
            "-show",
            "ratios",
        ]
    )
    require_paths([union_vdb, report / "dashboard.txt"])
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
    run(
        [
            sys.executable,
            str(NON_DEAD_LINE_CHECK),
            "--baseline-report",
            str(
                BUILD
                / "riscv_dv/regression/coverage/core_functional_raw"
                / "modinfo.txt"
            ),
            "--report",
            str(BUILD / "coverage/exu/report/modinfo.txt"),
            "--report",
            str(
                BUILD
                / "coverage/coverage_directed/exu_lsu_state_recovery"
                / "report/modinfo.txt"
            ),
            "--report",
            str(BUILD / "coverage/mul_rv64_segmented/report/modinfo.txt"),
            "--report",
            str(BUILD / "coverage/mul_area_recovery/report/modinfo.txt"),
            *(
                item
                for name in DIRECTED_CASE_MINIMUMS
                for item in (
                    "--report",
                    str(
                        BUILD
                        / "coverage/coverage_directed"
                        / name
                        / "report/modinfo.txt"
                    ),
                )
            ),
            "--output",
            str(non_dead_manifest),
        ]
    )
    non_dead_result = json.loads(non_dead_manifest.read_text())
    audited_covered = int(non_dead_result["covered_count"])
    audited_total = int(non_dead_result["target_count"])
    waiver_result = generate_soc_line_waiver(
        vdb=union_vdb,
        raw_report=report,
        evidence_manifest=non_dead_manifest,
        output=output,
    )

    result = {
        "coverage_backend": "vcs_vdb_urg_reference_map",
        "variant": "soc",
        "system_manifest": str(manifest_path),
        "first_stage_databases": {
            "soc_rtl_reference": str(soc_reference_merged),
            "system": str(system_merged),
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
        "report": str(report / "dashboard.txt"),
        "line_scope": str(SOC_CORE_HIER),
        "raw_coverage_adjustments": "none",
        "verdi_line_waiver": str(waiver_result["elfile"]),
        "waiver_audit_report": str(waiver_result["audit_report"]),
        "waived_report": str(waiver_result["waived_report"]),
        "waived_product_instance_line_coverage": "100.00%",
        "waived_module_definition_line_coverage": "100.00%",
        "audited_non_dead_source_lines": (
            f"{audited_covered}/{audited_total}"
        ),
        "non_dead_line_manifest": str(non_dead_manifest),
        "rv64_multiplier_evidence": {
            "run_log": str(BUILD / "mul_rv64/run.log"),
            "coverage_report": str(
                BUILD / "coverage/mul_rv64/report/dashboard.txt"
            ),
            "merged_with_rv32_module_system": False,
        },
        "rv64_segmented_multiplier_evidence": {
            "run_log": str(BUILD / "mul_rv64_segmented/run.log"),
            "coverage_report": str(
                BUILD / "coverage/mul_rv64_segmented/report/dashboard.txt"
            ),
            "merged_with_rv32_module_system": False,
        },
        "area_multiplier_recovery_evidence": {
            "run_log": str(BUILD / "mul_area_recovery/run.log"),
            "coverage_report": str(
                BUILD / "coverage/mul_area_recovery/report/dashboard.txt"
            ),
            "merged_with_rv32_module_system": True,
        },
        "exu_lsu_state_recovery_evidence": {
            "run_log": str(
                BUILD / "coverage_directed/exu_lsu_state_recovery/run.log"
            ),
            "coverage_report": str(
                BUILD
                / "coverage/coverage_directed/exu_lsu_state_recovery"
                / "report/dashboard.txt"
            ),
        },
        "minimum_product_instance_line_coverage": args.minimum_line,
        "minimum_module_definition_line_coverage": (
            args.minimum_module_line
        ),
        "system_input_count": len(system_inputs),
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
