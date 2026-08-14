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


ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verif"
BUILD = Path(os.environ.get("VERIF_BUILD_ROOT", ROOT / "build/verif")).resolve()
PIPELINE_STAGES = int(os.environ.get("PIPELINE_STAGES", "5"))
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
SOC_HIER_GENERATOR = VERIF / "scripts/generate_owned_soc_hierarchy.py"
SOC_HIER_TOP = "alkaid_soc_top"
SOC_HIER_FILENAME = "owned_soc.cm_hier"
SOC_HIER_AUDIT_FILENAME = "owned_soc_hierarchy.json"
SOC_IMPORT_AUDIT_FILENAME = "owned_soc_import_roots.json"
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
MUL_RV32_SINGLE_MINIMUM = 2
RVC_RV64_MINIMUM = 7
PERF_PROBE_MINIMUM = 20
SOC_WAIVER_METRICS = ("line", "cond", "branch", "fsm", "tgl", "assert")
SOC_WAIVER_METRIC_ARG = "+".join(SOC_WAIVER_METRICS)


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
    parser.add_argument(
        "--waiver-only",
        action="store_true",
        help=(
            "reuse an existing SoC union VDB to rebuild the raw report and "
            "metric waiver files without rerunning simulations or VDB merges"
        ),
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
    metric: str | None = None,
) -> Path:
    """把指定RTL模块的覆盖数据导入SoC参考设计。"""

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
    """Return the owned direct children of the elaborated SoC top.

    Mapping just ``core_top`` imports architectural-program activity for the
    CPU, but leaves the self-owned SoC wrapper, memory, interrupt, bus, and
    peripheral-wrapper modules at their reference-run values.  Select the
    direct children of the actual SoC instance instead.  Each selected module
    carries its complete elaborated subtree through URG's module map.  The
    hierarchy report later removes only exact external peripheral IP trees.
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
    roots = [
        instance
        for instance in reference_instances.values()
        if instance.parent_id == top.instance_id
    ]
    if not roots:
        raise RuntimeError(
            f"SoC reference {reference} has no children below {SOC_HIER_TOP}"
        )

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
    """Persist the selected reference-map roots for the profile manifest."""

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
        "mul_rv32_single_tb",
        "rvc_rv64_cov_tb",
        "exu_perf_probe_cov_tb",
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


def generate_soc_hierarchy(vdb: Path, output: Path) -> tuple[Path, Path]:
    """Generate the configuration-specific owned-SoC report hierarchy."""

    hierarchy = output / SOC_HIER_FILENAME
    audit = output / SOC_HIER_AUDIT_FILENAME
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
            "--audit-report",
            str(audit),
        ]
    )
    require_paths([hierarchy, audit])
    return hierarchy, audit


def generate_soc_line_waiver(
    *,
    vdb: Path,
    hierarchy: Path,
    raw_report: Path,
    evidence_manifest: Path,
    output: Path,
) -> dict[str, object]:
    """Generate same-source-line exclusions for every code metric.

    URG's line propagation covers condition/branch objects that it can trace
    back to a line.  FSM, toggle, and assertion objects need their own
    metric-specific exclusion records, so all available templates are loaded
    into one exclusion list for the profile-local report.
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
    require_paths([template, raw_report / "modinfo.txt", evidence_manifest])
    generator_command = [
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
    for metric in SOC_WAIVER_METRICS[1:]:
        metric_template = templates[metric]
        if metric_template.is_file():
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
            SOC_WAIVER_METRIC_ARG,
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
    """Write the unadjusted SoC report with every available code metric."""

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
            SOC_WAIVER_METRIC_ARG,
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
    """Refresh a profile-local waiver from a passing, pre-existing SoC VDB."""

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
    manifest_path = args.system_manifest.resolve()
    output = args.output.resolve()
    if args.waiver_only:
        return refresh_soc_waiver_only(args, output)
    required_paths = [
        manifest_path,
        RUN_URG,
        COVERAGE_CHECK,
        EXU_CHECK,
        UVM_CHECK,
        DIRECTED_CHECK,
        NON_DEAD_LINE_CHECK,
        BUILD / "mul_rv64/run.log",
        BUILD / "coverage/mul_rv64/report/dashboard.txt",
        BUILD / "mul_rv64_segmented/run.log",
        BUILD / "coverage/mul_rv64_segmented/report/dashboard.txt",
        BUILD / "mul_area_recovery/run.log",
        BUILD / "coverage/mul_area_recovery/report/dashboard.txt",
        BUILD / "mul_rv32_single/run.log",
        BUILD / "coverage/mul_rv32_single/report/dashboard.txt",
        BUILD / "rvc_rv64/run.log",
        BUILD / "coverage/rvc_rv64/report/dashboard.txt",
        BUILD / "perf_probe/run.log",
        BUILD / "coverage/perf_probe/report/dashboard.txt",
        BUILD / "coverage_directed/exu_lsu_state_recovery/run.log",
        BUILD
        / "coverage/coverage_directed/exu_lsu_state_recovery"
        / "report/dashboard.txt",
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
        "rv32_single": [
            BUILD / "mul_rv32_single/compile.vdb",
            BUILD / "mul_rv32_single/test.vdb",
        ],
    }
    rvc_inputs = [
        BUILD / "rvc_rv64/compile.vdb",
        BUILD / "rvc_rv64/test.vdb",
    ]
    perf_probe_inputs = [
        BUILD / "perf_probe/compile.vdb",
        BUILD / "perf_probe/test.vdb",
    ]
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
    run(
        [
            sys.executable,
            str(DIRECTED_CHECK),
            "--module",
            "mul_rv32_single",
            "--minimum",
            str(MUL_RV32_SINGLE_MINIMUM),
            str(BUILD / "mul_rv32_single/run.log"),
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
            str(BUILD / "rvc_rv64/run.log"),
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
            str(BUILD / "perf_probe/run.log"),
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
        # A profile-local multi report is intentionally independent of the
        # other pipeline configurations.  SoC waiver evidence is checked only
        # when the final cross-profile raw union is built.
        waiver_coverage = {
            "status": "deferred_to_cross_profile_union",
            "checked": False,
        }
        multi_result = {
            "coverage_backend": "vcs_vdb_urg_code_union",
            "variant": "multi",
            "pipeline_stages": PIPELINE_STAGES,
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
        ["exu_alu", "exu_lsu", "exu_mul"],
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
    mapped_vdb = import_step(
        "multiplier_rv32_single",
        mapped_vdb,
        [multiplier_merged["rv32_single"]],
        ["mul"],
        output / "module_system_union_rv32_single",
    )

    union_vdb = mapped_vdb
    hierarchy, hierarchy_audit = generate_soc_hierarchy(union_vdb, output)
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
            str(BUILD / "coverage/mul_rv64/report/modinfo.txt"),
            "--report",
            str(BUILD / "coverage/mul_area_recovery/report/modinfo.txt"),
            "--report",
            str(BUILD / "coverage/mul_rv32_single/report/modinfo.txt"),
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
            *(
                item
                for stage in (3, 4, 5)
                if stage != PIPELINE_STAGES
                for item in (
                    "--report",
                    str(
                        ROOT
                        / f"build/verif/pipelines/p{stage}"
                        / "riscv_dv/regression/coverage/core_functional_raw"
                        / "modinfo.txt"
                    ),
                )
            ),
            *(
                item
                for target in (
                    ("core_top:540", 3),
                    ("core_top:541", 3),
                    ("core_top:542", 4),
                    ("core_top:543", 4),
                    ("core_top:544", 4),
                    ("core_top:545", 4),
                    ("core_top:546", 4),
                    ("core_top:547", 4),
                    ("core_top:548", 4),
                    ("dispatch:875", 4),
                    ("dispatch:877", 4),
                    ("dispatch:878", 4),
                    ("dispatch:879", 4),
                    ("exu_mul:252", 4),
                    ("exu_mul:253", 4),
                    ("exu_mul:254", 4),
                    ("exu_mul:255", 4),
                )
                if (PIPELINE_STAGES == 3 and target[1] == 3)
                or (PIPELINE_STAGES != 3 and target[1] == 4)
                for item in ("--waive", target[0])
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
        hierarchy=hierarchy,
        raw_report=report,
        evidence_manifest=non_dead_manifest,
        output=output,
    )

    result = {
        "coverage_backend": "vcs_vdb_urg_reference_map",
        "variant": "soc",
        "pipeline_stages": PIPELINE_STAGES,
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
        "owned_system_import_roots": str(system_import_audit),
        "report": str(report / "dashboard.txt"),
        "line_scope": str(hierarchy),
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
