#!/usr/bin/env python3
"""合并各流水线配置的验证数据库，并执行覆盖率通过检查。

每个配置都在隔离的构建根目录中完成编译和运行。本程序只读取生成的覆盖率数据库，绝不复用其它配置的编译数据库；合并数据库保留功能覆盖组。all 模式使用原始模块定义源码合并结果检查代码行覆盖率，soc 模式则允许当前配置的片上系统代码报告使用自动生成的排除列表。
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys

from generate_soc_line_waivers import (
    describe_target as describe_soc_waiver_target,
    waiver_evidence_targets_for_pipeline,
    waiver_groups_for_pipeline,
)
from merge_module_system_coverage import verify_multi_covers_soc_waivers


ROOT = Path(__file__).resolve().parents[2]
RUN_URG = ROOT / "verif/scripts/run_urg.sh"
CHECK_URG = ROOT / "verif/scripts/check_urg_coverage.py"
OWNED_SOC_HIER_GENERATOR = (
    ROOT / "verif/scripts/generate_owned_soc_hierarchy.py"
)
OWNED_SOC_HIER_FILENAME = "owned_soc.cm_hier"
OWNED_SOC_HIER_AUDIT_FILENAME = "owned_soc_hierarchy.json"
VERDI_SOC_HIER_FILENAME = "verdi_soc.cm_hier"
RAW_MULTI_SOC_WAIVER_AUDIT_FILENAME = "raw_multi_soc_waiver_audit.json"
MERGE_ALL_SOC_TOP = "alkaid_system_tb_top.u_tb.alkaid_soc_top_0"
PROFILE_SOC_TOP = "alkaid_soc_top"
SOC_WAIVER_METRICS = ("line", "cond", "branch", "fsm", "tgl", "assert")
SOC_WAIVER_METRIC_ARG = "+".join(SOC_WAIVER_METRICS)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--build-root",
        action="append",
        type=Path,
        required=True,
        help=(
            "isolated profile root; repeat for p3/p4/p5 in all mode, "
            "or pass one profile in soc mode"
        ),
    )
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument(
        "--mode",
        choices=("all", "soc"),
        default="all",
        help=(
            "all merges p3/p4/p5 without waivers; soc checks one profile "
            "with its own SoC waiver"
        ),
    )
    parser.add_argument(
        "--coverage-min",
        action="store_true",
        help="读取精简覆盖率回归的单配置合并结果",
    )
    return parser.parse_args()


def run(command: list[str], cwd: Path = ROOT) -> None:
    print("+", " ".join(map(str, command)), flush=True)
    subprocess.run(command, cwd=cwd, check=True)


def reset(path: Path, parent: Path) -> None:
    resolved = path.resolve()
    root = parent.resolve()
    if root not in resolved.parents:
        raise RuntimeError(f"refusing to remove path outside output: {resolved}")
    if resolved.exists():
        shutil.rmtree(resolved)


def check_report(report: Path, metric: str) -> None:
    run(
        [
            sys.executable,
            str(CHECK_URG),
            "--dashboard",
            str(report / "dashboard.txt"),
            "--metric",
            metric,
            "--minimum",
            "100",
        ]
    )


def generate_owned_soc_hierarchy(
    vdb: Path, output: Path, top: str, *, require_all_owned_modules: bool
) -> tuple[Path, Path]:
    """针对当前展开设计生成精确的外部外设模块层次排除项。"""

    hierarchy = output / OWNED_SOC_HIER_FILENAME
    audit = output / OWNED_SOC_HIER_AUDIT_FILENAME
    verdi_hierarchy = output / VERDI_SOC_HIER_FILENAME
    command = [
        sys.executable,
        str(OWNED_SOC_HIER_GENERATOR),
        "--vdb",
        str(vdb),
        "--top",
        top,
        "--output",
        str(hierarchy),
        "--verdi-output",
        str(verdi_hierarchy),
        "--audit-report",
        str(audit),
    ]
    if require_all_owned_modules:
        command.append("--require-all-owned-modules")
    run(command)
    if (
        not hierarchy.is_file()
        or not verdi_hierarchy.is_file()
        or not audit.is_file()
    ):
        raise RuntimeError(
            "SoC hierarchy generator did not create all required outputs"
        )
    return hierarchy, audit


def prepare_raw_multi_soc_waiver_audit(
    output: Path, pipeline_profiles: list[int]
) -> Path:
    """为不使用排除数据的配置矩阵覆盖率数据库生成逐源码目标检查文件。

    每个配置的片上系统排除文件只用于产品报告，其中可以合理记录该配置未执行的代码。merge_all 不能复用或修改这些文件，否则原始配置矩阵将依赖调整后的报告。这里单独生成已经批准的目标清单，并由 verify_multi_covers_soc_waivers 根据跨配置原始 modinfo.txt 报告填写执行状态。
    """

    if not pipeline_profiles:
        raise RuntimeError("cannot audit waiver targets without pipeline profiles")

    targets: dict[tuple[str, int], dict[str, object]] = {}
    for pipeline_stages in sorted(set(pipeline_profiles)):
        groups = waiver_groups_for_pipeline(pipeline_stages)
        for module_name, source_line in waiver_evidence_targets_for_pipeline(
            pipeline_stages
        ):
            description = describe_soc_waiver_target(
                module_name, source_line, groups
            )
            key = (module_name, source_line)
            existing = targets.get(key)
            if existing is None:
                targets[key] = {
                    "module": module_name,
                    "line": source_line,
                    "pipeline_profiles": [pipeline_stages],
                    **description,
                }
                continue
            for field, value in description.items():
                if existing.get(field) != value:
                    raise RuntimeError(
                        "conflicting waiver description fields for "
                        f"{module_name}:{source_line} across profiles"
                    )
            profiles = existing["pipeline_profiles"]
            if not isinstance(profiles, list):
                raise RuntimeError(
                    "invalid generated waiver profile list for "
                    f"{module_name}:{source_line}"
                )
            profiles.append(pipeline_stages)

    if not targets:
        raise RuntimeError("no approved SoC waiver targets were available")
    audit_path = output / RAW_MULTI_SOC_WAIVER_AUDIT_FILENAME
    audit = {
        "schema": "alkaid.raw_multi_soc_waiver_audit.v1",
        "audit_scope": "raw_cross_profile_multi_vdb",
        "pipeline_profiles": sorted(set(pipeline_profiles)),
        "coverage_adjustments": "none",
        "waiver_status": "not_loaded",
        "targets": [
            targets[key]
            for key in sorted(targets)
        ],
    }
    audit_path.write_text(json.dumps(audit, indent=2, ensure_ascii=False) + "\n")
    return audit_path


def main() -> int:
    args = parse_args()
    roots = [path.resolve() for path in args.build_root]
    profile_names = {path.name for path in roots}
    if args.mode == "all":
        if len(roots) != 3 or profile_names != {"p3", "p4", "p5"}:
            raise RuntimeError("all mode requires exactly p3, p4 and p5 build roots")
    elif len(roots) != 1 or roots[0].name not in {"p3", "p4", "p5"}:
        raise RuntimeError("soc mode requires exactly one p3, p4 or p5 build root")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    # 合并失败后不能保留旧清单，否则 Verdi 目标可能把过期覆盖率显示为当前最终结果。
    (output / "manifest.json").unlink(missing_ok=True)
    if not OWNED_SOC_HIER_GENERATOR.is_file():
        raise FileNotFoundError(OWNED_SOC_HIER_GENERATOR)

    multi_vdbs: list[Path] = []
    soc_vdbs: list[Path] = []
    soc_waiver_lists: list[Path] = []
    for root in sorted(roots, key=lambda path: path.name):
        module_system_directory = (
            "module_system_min" if args.coverage_min else "module_system"
        )
        module_system = root / "coverage" / module_system_directory
        if args.mode == "all":
            manifest_path = module_system / "manifest_multi.json"
            multi_vdb = module_system / "module_system_multi.vdb"
            required_paths = [manifest_path, multi_vdb]
        else:
            manifest_path = module_system / "manifest.json"
            multi_vdb = None
            required_paths = [
                manifest_path,
                module_system / "soc_line_waivers.elfilelist",
            ]
        for required in required_paths:
            if not required.exists():
                raise FileNotFoundError(required)
        try:
            manifest = json.loads(manifest_path.read_text())
        except json.JSONDecodeError as error:
            raise RuntimeError(f"invalid JSON in {manifest_path}: {error}") from error
        expected = int(root.name[1:])
        # 不能根据目录名称推测流水线配置字段，否则缺少字段的旧清单或复制清单可能被误认为当前结果。
        pipeline_stages = manifest.get("pipeline_stages")
        if isinstance(pipeline_stages, bool) or not isinstance(pipeline_stages, int):
            raise RuntimeError(f"pipeline_stages missing or invalid in {manifest_path}")
        if pipeline_stages != expected:
            raise RuntimeError(f"pipeline_stages field mismatch in {manifest_path}")
        expected_variant = "multi" if args.mode == "all" else "soc"
        if manifest.get("variant") != expected_variant:
            raise RuntimeError(f"manifest variant mismatch in {manifest_path}")
        expected_scope = "coverage_min" if args.coverage_min else "complete"
        actual_scope = manifest.get("coverage_scope")
        allowed_scopes = (
            {expected_scope} if args.coverage_min else {None, expected_scope}
        )
        if actual_scope not in allowed_scopes:
            raise RuntimeError(
                f"coverage_scope mismatch in {manifest_path}: "
                f"expected {expected_scope}"
            )
        if args.mode == "all":
            # module_system_multi.vdb 必须是 merge_all 的跨配置原始输入，不能仅根据路径推断该属性，否则应用过排除数据的单配置报告可能被复制到多配置命名目录并混入最终结果。coverage_adjustments 和 waiver_status 都是必填来源字段；缺少 waiver_status 的旧清单不能作为 merge_all 原始输入。
            if manifest.get("coverage_adjustments") != "none":
                raise RuntimeError(
                    "merge_all requires an explicitly raw/no-waiver multi "
                    f"manifest: {manifest_path}"
                )
            waiver_status = manifest.get("waiver_status")
            if waiver_status != "not_loaded":
                raise RuntimeError(
                    "merge_all requires waiver_status=not_loaded in "
                    f"{manifest_path}"
                )
            program_matrix_validation = manifest.get("program_matrix_validation")
            inventory = (
                program_matrix_validation.get("inventory")
                if isinstance(program_matrix_validation, dict)
                else None
            )
            allowed_inventories = (
                {"coverage_min"}
                if args.coverage_min
                else {None, "complete"}
            )
            if (
                not isinstance(program_matrix_validation, dict)
                or program_matrix_validation.get("status") != "PASS"
                or inventory not in allowed_inventories
            ):
                raise RuntimeError(
                    "merge_all requires a passing program inventory for the "
                    "selected coverage mode "
                    f"validation in {manifest_path}"
                )
            assert multi_vdb is not None
            merged_database = manifest.get("merged_database")
            if not isinstance(merged_database, str) or not merged_database:
                raise RuntimeError(f"multi merged database missing in {manifest_path}")
            manifest_vdb = Path(merged_database)
            if not manifest_vdb.is_absolute():
                manifest_vdb = (root / manifest_vdb).resolve()
            if manifest_vdb != multi_vdb.resolve():
                raise RuntimeError(
                    f"multi merged database mismatch in {manifest_path}: "
                    f"{manifest_vdb} != {multi_vdb.resolve()}"
                )
            multi_vdbs.append(multi_vdb)
        else:
            merged_database = manifest.get("merged_database")
            if not isinstance(merged_database, str) or not merged_database:
                raise RuntimeError(f"SoC merged database missing in {manifest_path}")
            soc_vdb = Path(merged_database)
            if not soc_vdb.is_absolute():
                soc_vdb = (root / soc_vdb).resolve()
            waiver_list = module_system / "soc_line_waivers.elfilelist"
            if not soc_vdb.exists():
                raise FileNotFoundError(soc_vdb)
            soc_vdbs.append(soc_vdb)
            soc_waiver_lists.append(waiver_list)
    # 配置矩阵模式负责跨配置源码合并和功能覆盖检查。片上系统模式只处理一个配置，其经过检查的排除列表仅作用于代码覆盖指标，下方百分之百检查仍针对代码行覆盖率。
    report_multi: Path | None = None
    raw_multi_soc_waiver_audit: Path | None = None
    if args.mode == "all":
        merged_base = output / "pipeline_matrix"
        reset(merged_base.with_suffix(".vdb"), output)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-lca",
                "-flex_merge",
                "code_union",
                "-dir",
                *map(str, multi_vdbs),
                "-dbname",
                str(merged_base / "merged"),
                "-noreport",
            ]
        )
        merged_vdb = merged_base.with_suffix(".vdb")
        if not merged_vdb.is_dir():
            raise RuntimeError(f"URG did not create {merged_vdb}")

        report_multi = output / "report_multi"
        reset(report_multi, output)
        run(
            [
                str(RUN_URG),
                "-full64",
                "-dir",
                str(merged_vdb),
                "-report",
                str(report_multi),
                "-format",
                "text",
                "-show",
                "ratios",
            ]
        )
        check_report(report_multi, "group")
        # 如果零权重或隐藏的功能覆盖组未达到目标，只检查加权总计百分之百仍不充分。这里再次使用明细解析程序并指定一个不会命中的排除名称，要求报告中的每个功能覆盖组实例都达到百分之百。
        run(
            [
                sys.executable,
                str(CHECK_URG),
                "--dashboard",
                str(report_multi / "dashboard.txt"),
                "--metric",
                "group",
                "--minimum",
                "100",
                "--exclude-group",
                "__merge_all_no_exclusion__",
            ]
        )
    else:
        merged_vdb = soc_vdbs[0]

    hierarchy, hierarchy_audit = generate_owned_soc_hierarchy(
        merged_vdb,
        output,
        MERGE_ALL_SOC_TOP if args.mode == "all" else PROFILE_SOC_TOP,
        require_all_owned_modules=args.mode == "all",
    )
    verdi_hierarchy = output / VERDI_SOC_HIER_FILENAME

    # merge_all 根据完整配置覆盖率数据库生成源码与模块定义合并报告，使 p3、p4、p5 以及独立乘法器配置中的语句进入同一个原始代码结果，并且不加载任何排除文件。merge_soc 保留当前配置的片上系统视图，其排除列表只作用于代码覆盖指标，不作用于功能覆盖组。
    report_line = output / "report_line"
    reset(report_line, output)
    line_vdb = merged_vdb
    line_command = [
        str(RUN_URG),
        "-full64",
        "-dir",
        str(line_vdb),
        "-hier",
        str(hierarchy),
    ]
    if args.mode == "soc":
        line_command += [
            "-elfilelist",
            str(soc_waiver_lists[0]),
            "-excl_propagation",
            "-excl_strict",
        ]
    line_command += [
        "-metric",
        SOC_WAIVER_METRIC_ARG if args.mode == "soc" else "line",
        "-report",
        str(report_line),
        "-format", "text", "-show", "ratios",
    ]
    run(line_command)
    if args.mode == "all":
        # 最终原始配置矩阵必须同时满足层次实例总计和模块定义合并结果百分之百，只检查模块定义可能隐藏未覆盖的参数化实例。
        check_report(report_line, "line")
        run(
            [
                sys.executable,
                str(CHECK_URG),
                "--dashboard",
                str(report_line / "dashboard.txt"),
                "--scope",
                "module-definition",
                "--metric",
                "line",
                "--minimum",
                "100",
            ]
        )
        raw_modinfo = report_line / "modinfo.txt"
        if not raw_modinfo.is_file():
            raise RuntimeError(
                f"merge_all raw line report did not create {raw_modinfo}"
            )
        raw_multi_soc_waiver_audit = prepare_raw_multi_soc_waiver_audit(
            output, [int(root.name[1:]) for root in roots]
        )
        verify_multi_covers_soc_waivers(
            raw_multi_soc_waiver_audit, raw_modinfo
        )
    else:
        check_report(report_line, "line")

    result = {
        "coverage_backend": (
            "vcs_vdb_urg_reference"
            if args.mode == "soc"
            else "vcs_vdb_urg_code_union"
        ),
        "coverage_scope": "coverage_min" if args.coverage_min else "complete",
        "pipeline_profiles": [int(root.name[1:]) for root in roots],
        "input_databases": [
            str(path) for path in (multi_vdbs if args.mode == "all" else soc_vdbs)
        ],
        "merged_database": str(merged_vdb),
        "line_scope": str(hierarchy),
        "verdi_hierarchy": str(verdi_hierarchy),
        "owned_hierarchy_audit": str(hierarchy_audit),
        "raw_multi_soc_waiver_audit": (
            str(raw_multi_soc_waiver_audit)
            if raw_multi_soc_waiver_audit is not None
            else None
        ),
        "line_report": str(report_line / "dashboard.txt"),
        "function_report": (
            str(report_multi / "dashboard.txt") if report_multi is not None else None
        ),
        "line_coverage": (
            "100.00% (SoC waiver view)"
            if args.mode == "soc"
            else (
                "100.00% (all profiles, raw hierarchy total and "
                "module-definition union)"
            )
        ),
        "function_coverage": (
            "100.00% (merged functional groups)"
            if args.mode == "all"
            else None
        ),
        "profile_manifests": [
            str(
                root
                / "coverage"
                / ("module_system_min" if args.coverage_min else "module_system")
                / ("manifest_multi.json" if args.mode == "all" else "manifest.json")
            )
            for root in roots
        ],
    }
    manifest_path = output / "manifest.json"
    manifest_path.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n")
    print(f"PASS: pipeline coverage manifest {manifest_path}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (FileNotFoundError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
