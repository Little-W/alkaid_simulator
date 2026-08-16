#!/usr/bin/env python3
"""从SoC原始报告生成只包含未命中源码行的URG waiver文件。"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re


# 代码覆盖指标模板同时包含模块校验值和指标校验值，实例级断言模板则可能只包含模块校验值。
CHECKSUM_RE = re.compile(r'^// CHECKSUM: "[0-9]+(?: [0-9]+)?"$')
MODULE_ANNOTATION_RE = re.compile(
    r'^// ANNOTATION: "ModuleName: (.*)"$'
)
MODULE_RE = re.compile(r"^// MODULE: (.*)$")
# 断言的完整排除模板可能按实例生成，而不是按模块生成。此类模板仍包含 ModuleName 说明，但使用 INSTANCE 记录代替 MODULE 记录；必须保留该记录，使一个源码行的排除设置也能作用于该行的断言对象。
INSTANCE_RE = re.compile(r"^// INSTANCE: (.*)$")
SOURCE_RE = re.compile(
    r'^// ANNOTATION: "(?:FileName: )?(.*?)(?:, )?LineNumber: ?([0-9]+)"$'
)
BLOCK_RE = re.compile(r'^// Block ([0-9]+) "([0-9]+)" "(.*)"$')

# 覆盖率报告生成工具为每个指标写入独立排除模板。源码位置说明之后依次列出该源码行的全部可覆盖对象，选择完整记录段可以保证向量、状态和转换记录保持一致。
METRIC_RECORD_PREFIXES = {
    "line": ("Block ",),
    "cond": ("Condition ",),
    "branch": ("Branch ",),
    "fsm": ("Fsm ", "State ", "Transition "),
    "tgl": ("Toggle ",),
    "assert": ("Assert ",),
}

METRIC_EXCLUSION_ORDER = ("line", "cond", "branch", "fsm", "tgl", "assert")
SUPPORTED_PIPELINE_STAGES = frozenset({3, 4, 5})


def line_set(*ranges: tuple[int, int]) -> frozenset[int]:
    """展开闭区间，便于审核每类waiver的源码行。"""

    return frozenset(
        source_line
        for first, last in ranges
        for source_line in range(first, last + 1)
    )


WAIVER_GROUPS = (
    {
        "module": "exu_alu",
        "lines": line_set((564, 568), (647, 648), (705, 705)),
        "feature": "RV32基础配置关闭的word和位计数结果选择",
        "affected_signals": "word_res32、normal_bitcount_res、normal_res",
        "reason": (
            "所有产品配置固定ENABLE_RV64=0且ENABLE_ZBB=0；"
            "译码器不会产生这些结果选择编码。"
        ),
        "multi_evidence": (
            "EXU全功能和LSU状态恢复测试启用相应ISA扩展，并执行word和位计数结果。"
        ),
        "inactive_pipeline_stages": SUPPORTED_PIPELINE_STAGES,
    },
    {
        "module": "exu_alu",
        "lines": line_set((660, 673)),
        "feature": "关闭Zba、Zbb和Zbs时的扩展结果选择",
        "affected_signals": (
            "normal_rare_res及ANDN、SEXT_H、ZEXT_H、BSET、BEXT、"
            "BCLR、BINV、ORN、XNOR、SEXT_B、ORC_B、REV8、ROL、ROR结果"
        ),
        "reason": (
            "所有产品配置固定ENABLE_ZBA=0、ENABLE_ZBB=0和ENABLE_ZBS=0；"
            "译码器不会产生这些扩展结果选择编码。"
        ),
        "multi_evidence": (
            "EXU全功能和LSU状态恢复测试启用Zba、Zbb和Zbs，并执行全部结果类型。"
        ),
        "inactive_pipeline_stages": SUPPORTED_PIPELINE_STAGES,
    },
    {
        "module": "exu_lsu",
        "lines": line_set((908, 908), (916, 921)),
        "feature": "非对齐读取的第二拍结果保存",
        "affected_signals": (
            "split_load_ticket_valid_q、split_load_first_data_q、"
            "split_load_second_data_q、split_load_index_q、split_load_type_q、"
            "split_load_rd_addr_q、split_load_commit_id_q"
        ),
        "reason": (
            "所有产品配置固定ENABLE_MISALIGNED_DATA=0，"
            "split_load_capture不会有效。"
        ),
        "multi_evidence": (
            "EXU全功能和LSU状态恢复测试启用非对齐访存，并执行第二拍结果保存。"
        ),
        "inactive_pipeline_stages": SUPPORTED_PIPELINE_STAGES,
    },
    {
        "module": "exu_lsu",
        "lines": line_set((1464, 1464), (1466, 1466)),
        "feature": "关闭热缓存和非对齐访存时的读取写回数据选择",
        "affected_signals": "current_reg_wdata、hot_load_data、split_load_result",
        "reason": (
            "所有产品配置固定ENABLE_LSU_HOT_CACHE=0且ENABLE_MISALIGNED_DATA=0，"
            "热缓存命中和拆分读取写回均不会发生。"
        ),
        "multi_evidence": (
            "EXU全功能和LSU状态恢复测试同时覆盖热缓存命中和拆分读取写回。"
        ),
        "inactive_pipeline_stages": SUPPORTED_PIPELINE_STAGES,
    },
)


def waiver_groups_for_pipeline(
    pipeline_stages: int,
) -> tuple[dict[str, object], ...]:
    """Return only code that is inactive in the requested product profile."""

    if pipeline_stages not in SUPPORTED_PIPELINE_STAGES:
        raise ValueError(
            "pipeline_stages must be one of "
            + ", ".join(map(str, sorted(SUPPORTED_PIPELINE_STAGES)))
        )
    return tuple(
        group
        for group in WAIVER_GROUPS
        if pipeline_stages in group["inactive_pipeline_stages"]
    )


def waiver_targets_for_pipeline(
    pipeline_stages: int,
) -> tuple[tuple[str, int], ...]:
    """Return audited source targets for one product pipeline profile."""

    targets = {
        (str(group["module"]), source_line)
        for group in waiver_groups_for_pipeline(pipeline_stages)
        for source_line in group["lines"]
    }
    return tuple(sorted(targets))


def describe_target(
    module_name: str,
    source_line: int,
    groups: tuple[dict[str, object], ...],
) -> dict[str, str]:
    """返回当前waiver目标的功能、受影响信号、原因和补充测试说明。"""

    matches = [
        group
        for group in groups
        if group["module"] == module_name
        and source_line in group["lines"]
    ]
    if len(matches) != 1:
        raise RuntimeError(
            f"{module_name}:{source_line}: 缺少唯一的waiver原因说明"
        )
    group = matches[0]
    return {
        key: str(group[key])
        for key in (
            "feature",
            "affected_signals",
            "reason",
            "multi_evidence",
        )
    }


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--report", type=Path, required=True)
    parser.add_argument("--template", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--audit-report", type=Path, required=True)
    parser.add_argument(
        "--pipeline-stages",
        type=int,
        choices=sorted(SUPPORTED_PIPELINE_STAGES),
        required=True,
        help="product pipeline profile used to make the raw report",
    )
    parser.add_argument(
        "--metric-template",
        action="append",
        default=[],
        metavar="METRIC=PATH",
        help=(
            "full_exclusions template; provide exactly one for each of "
            "cond, branch, fsm, tgl and assert"
        ),
    )
    return parser.parse_args()


def parse_metric_templates(values: list[str]) -> dict[str, Path]:
    """Parse repeated ``METRIC=PATH`` arguments and reject ambiguity."""

    templates: dict[str, Path] = {}
    supported = set(METRIC_EXCLUSION_ORDER[1:])
    for value in values:
        metric, separator, path_text = value.partition("=")
        metric = metric.strip().lower()
        path_text = path_text.strip()
        if not separator or metric not in supported or not path_text:
            raise RuntimeError(
                "--metric-template must use METRIC=PATH for "
                + ", ".join(METRIC_EXCLUSION_ORDER)
            )
        if metric in templates:
            raise RuntimeError(f"重复的metric template: {metric}")
        templates[metric] = Path(path_text).resolve()
    missing = [
        metric
        for metric in METRIC_EXCLUSION_ORDER[1:]
        if metric not in templates
    ]
    if missing:
        raise RuntimeError(
            "本次URG缺少完整metric template: " + ", ".join(missing)
        )
    return templates


def canonical_module(module_name: str) -> str:
    """去掉URG附加的参数说明。"""

    return module_name.split(" ( parameter", 1)[0]


def read_uncovered_lines(
    path: Path,
) -> tuple[set[tuple[str, int]], list[set[tuple[str, int]]]]:
    """读取模块定义中计数为零的源码行。"""

    if not path.is_file():
        raise FileNotFoundError(path)
    targets: set[tuple[str, int]] = set()
    groups: list[set[tuple[str, int]]] = []
    current_group: set[tuple[str, int]] = set()
    current_module: str | None = None
    module_header = re.compile(r"^Line Coverage for Module : (.+?)\s*$")
    coverage_header = re.compile(r"^[A-Za-z]+ Coverage for ")
    line_record = re.compile(r"^\s*(\d+)\s+(\d+)/(\d+)(?:\s|$)")

    def finish_group() -> None:
        if current_group:
            groups.append(set(current_group))
            current_group.clear()

    for text_line in path.read_text(errors="replace").splitlines():
        header_match = module_header.match(text_line)
        if header_match is not None:
            finish_group()
            current_module = canonical_module(
                header_match.group(1).strip()
            )
            continue
        if text_line.startswith("Line Coverage for Module self-instances"):
            finish_group()
            continue
        if coverage_header.match(text_line):
            finish_group()
            current_module = None
            continue
        if current_module is None:
            continue
        record_match = line_record.match(text_line)
        if record_match is None:
            continue
        target = (current_module, int(record_match.group(1)))
        if int(record_match.group(2)) == 0:
            targets.add(target)
            current_group.add(target)
        else:
            finish_group()
    finish_group()
    return targets, groups


def require_supplemental_evidence(
    targets: set[tuple[str, int]], evidence_path: Path
) -> dict[str, list[str]]:
    """确认每个waiver目标都已由其他配置执行。"""

    evidence_data = json.loads(evidence_path.read_text())
    raw_evidence = evidence_data.get("evidence")
    if not isinstance(raw_evidence, dict):
        raise RuntimeError(f"{evidence_path}: 缺少补充测试记录")

    selected: dict[str, list[str]] = {}
    missing: list[str] = []
    for module_name, source_line in sorted(targets):
        key = f"{module_name}:{source_line}"
        reports = raw_evidence.get(key)
        if (
            not isinstance(reports, list)
            or not reports
            or not all(isinstance(item, str) for item in reports)
        ):
            missing.append(key)
            continue
        selected[key] = reports
    if missing:
        raise RuntimeError(
            "以下waiver目标没有其他配置的执行记录: "
            + ", ".join(missing)
        )
    return selected


def generate_elfile(
    template_path: Path,
    targets: set[tuple[str, int]],
    output: Path,
) -> dict[str, object]:
    """Select every line object located on an approved source line.

    A full-exclusions template can contain several objects for one source
    line.  They are all retained.  Conversely, no adjacent source line is
    inferred from a basic-block grouping: the audit and the exclusion file
    always name the same source line as the raw-report target.
    """

    template_text = template_path.read_text(errors="replace")
    if "Format Version: 2" not in template_text:
        raise RuntimeError(f"{template_path}: 不支持的URG waiver格式")

    selected_sections: list[str] = []
    selected_blocks: list[dict[str, object]] = []
    selected_targets: set[tuple[str, int]] = set()
    selected_locations: set[tuple[str, str, int]] = set()
    sections = re.split(r"\n(?=// CHECKSUM:)", template_text)
    for section in sections:
        lines = section.splitlines()
        if not lines or CHECKSUM_RE.match(lines[0]) is None:
            continue

        module_annotation = ""
        module_record = ""
        module_name = ""
        for text_line in lines:
            annotation_match = MODULE_ANNOTATION_RE.match(text_line)
            if annotation_match is not None:
                module_annotation = text_line
                module_name = canonical_module(
                    annotation_match.group(1).strip()
                )
            module_match = MODULE_RE.match(text_line)
            if module_match is not None:
                module_record = text_line
        if not module_name or not module_record:
            continue

        selected_pairs: list[tuple[str, str]] = []
        source_annotation = ""
        source_path = ""
        source_line = 0
        for text_line in lines:
            source_match = SOURCE_RE.match(text_line)
            if source_match is not None:
                source_annotation = text_line
                source_path = source_match.group(1)
                source_line = int(source_match.group(2))
                continue
            block_match = BLOCK_RE.match(text_line)
            if block_match is None:
                continue
            target = (module_name, source_line)
            if target not in targets:
                continue
            selected_pairs.append(
                (
                    source_annotation.removeprefix("// "),
                    text_line.removeprefix("// "),
                )
            )
            normalized_source = normalize_source_path(source_path)
            selected_targets.add(target)
            selected_locations.add(
                (module_name, normalized_source, source_line)
            )
            selected_blocks.append(
                {
                    "module": module_name,
                    "source": normalized_source,
                    "line": source_line,
                    "block": int(block_match.group(1)),
                    "block_checksum": block_match.group(2),
                    "signature": block_match.group(3),
                }
            )

        if not selected_pairs:
            continue
        active_section = [
            lines[0].removeprefix("// "),
            module_annotation.removeprefix("// "),
            module_record.removeprefix("// "),
        ]
        for source_record, block_record in selected_pairs:
            active_section.extend([source_record, block_record])
        selected_sections.append("\n".join(active_section))

    output.parent.mkdir(parents=True, exist_ok=True)
    if selected_sections:
        output.write_text(
            "\n".join(
                [
                    "// Alkaid SoC产品配置line coverage waiver",
                    "// 仅包含SoC原始报告中未命中且已由其他配置执行的源码行。",
                    "// 每次生成时使用当前VDB的URG checksum。",
                    "",
                    *selected_sections,
                    "",
                ]
            )
        )
        status = "generated"
    else:
        output.unlink(missing_ok=True)
        status = "no_matching_objects"
    source_records = [
        {"module": module, "source": source, "line": line}
        for module, source, line in sorted(selected_locations)
    ]
    return {
        "file": str(output) if status == "generated" else None,
        "template": str(template_path),
        "metric": "line",
        "status": status,
        "target_count": len(targets),
        "template_object_target_count": len(selected_targets),
        "matched_target_count": len(selected_targets),
        "selected_object_count": len(selected_blocks),
        # targets 字段为现有检查文件的读取程序保留，下列两个明确字段使源码行一致性检查可以直接审阅。
        "targets": [
            {"module": module_name, "line": source_line}
            for module_name, source_line in sorted(selected_targets)
        ],
        "template_object_targets": source_records,
        "selected_targets": source_records,
        "selected_blocks": selected_blocks,
    }


def normalize_source_path(source_path: str) -> str:
    """Normalize template paths before comparing two coverage metrics."""

    return str(Path(source_path).resolve())


def collect_target_source_lines(
    template_path: Path, targets: set[tuple[str, int]]
) -> set[tuple[str, int]]:
    """Find the exact RTL source locations represented by line targets."""

    source_targets: set[tuple[str, int]] = set()
    for section in re.split(
        r"\n(?=// CHECKSUM:)", template_path.read_text(errors="replace")
    ):
        lines = section.splitlines()
        if not lines or CHECKSUM_RE.match(lines[0]) is None:
            continue
        module_name = ""
        for template_line in lines:
            annotation_match = MODULE_ANNOTATION_RE.match(template_line)
            if annotation_match is not None:
                module_name = canonical_module(
                    annotation_match.group(1).strip()
                )
                break
        if not module_name:
            continue
        for template_line in lines:
            source_match = SOURCE_RE.match(template_line)
            if source_match is None:
                continue
            source_path = normalize_source_path(source_match.group(1))
            source_line = int(source_match.group(2))
            if (module_name, source_line) in targets:
                source_targets.add((source_path, source_line))
    return source_targets


def _uncomment(template_line: str) -> str:
    """Remove the comment marker used by URG full_exclusions templates."""

    if template_line.startswith("// "):
        return template_line[3:]
    if template_line.startswith("//"):
        return template_line[2:].lstrip()
    return template_line


def _is_metric_record(template_line: str, metric: str) -> bool:
    """Return whether a template line is a coverable object record."""

    text = _uncomment(template_line).strip()
    return any(
        text.startswith(prefix)
        for prefix in METRIC_RECORD_PREFIXES[metric]
    )


def generate_metric_elfile(
    template_path: Path,
    targets: set[tuple[str, int]],
    source_targets: set[tuple[str, int]],
    metric: str,
    output: Path,
) -> dict[str, object] | None:
    """Generate a metric-specific exclusion file for the same source lines.

    Not every RTL line has an object in every metric.  In that case no file is
    emitted; line/condition/branch propagation still handles the common code
    coverage case without creating an invalid empty exclusion database.
    """

    if metric not in METRIC_RECORD_PREFIXES:
        raise ValueError(f"unsupported exclusion metric: {metric}")
    template_text = template_path.read_text(errors="replace")
    if "Format Version: 2" not in template_text:
        raise RuntimeError(f"{template_path}: 不支持的URG waiver格式")

    selected_sections: list[str] = []
    template_object_locations: set[tuple[str, str, int]] = set()
    selected_locations: set[tuple[str, str, int]] = set()
    matched_targets: set[tuple[str, int]] = set()
    selected_object_count = 0
    sections = re.split(r"\n(?=// CHECKSUM:)", template_text)
    for section in sections:
        lines = section.splitlines()
        if not lines or CHECKSUM_RE.match(lines[0]) is None:
            continue

        module_annotation = ""
        module_record = ""
        instance_record = ""
        module_name = ""
        for template_line in lines:
            annotation_match = MODULE_ANNOTATION_RE.match(template_line)
            if annotation_match is not None:
                module_annotation = template_line
                module_name = canonical_module(
                    annotation_match.group(1).strip()
                )
            module_match = MODULE_RE.match(template_line)
            if module_match is not None:
                module_record = template_line
                # 模块级断言记录可以省略 ModuleName 说明，其 MODULE 记录仍足以确定该源码行所属的模块。
                if not module_name:
                    module_name = canonical_module(module_match.group(1).strip())
            instance_match = INSTANCE_RE.match(template_line)
            if instance_match is not None:
                instance_record = template_line
        object_owner = module_record or instance_record
        if not module_name or not object_owner:
            continue

        chunks: list[tuple[int, str, str, list[str]]] = []
        source_line = 0
        source_path = ""
        source_annotation = ""
        records: list[str] = []

        def finish_chunk() -> None:
            if source_annotation:
                chunks.append(
                    (
                        source_line,
                        source_path,
                        source_annotation,
                        list(records),
                    )
                )

        for template_line in lines:
            source_match = SOURCE_RE.match(template_line)
            if source_match is not None:
                finish_chunk()
                source_annotation = template_line
                source_path = normalize_source_path(source_match.group(1))
                source_line = int(source_match.group(2))
                records = []
                continue
            if source_annotation and _is_metric_record(template_line, metric):
                records.append(template_line)
        finish_chunk()

        selected_chunks: list[tuple[str, list[str]]] = []
        for line_number, chunk_source, annotation, object_lines in chunks:
            target = (module_name, line_number)
            source_target = (chunk_source, line_number)
            if (
                target not in targets
                or source_target not in source_targets
                or not object_lines
            ):
                continue
            location = (module_name, chunk_source, line_number)
            template_object_locations.add(location)
            selected_chunks.append((annotation, object_lines))
            matched_targets.add(target)
            selected_locations.add(location)
            selected_object_count += len(object_lines)
        if not selected_chunks:
            continue

        active_section = [_uncomment(lines[0])]
        if module_annotation:
            active_section.append(_uncomment(module_annotation))
        active_section.append(_uncomment(object_owner))
        for annotation, object_lines in selected_chunks:
            active_section.append(_uncomment(annotation))
            active_section.extend(_uncomment(item) for item in object_lines)
        selected_sections.append("\n".join(active_section))

    output.parent.mkdir(parents=True, exist_ok=True)
    if not selected_sections:
        output.unlink(missing_ok=True)
        return None
    output.write_text(
        "\n".join(
            [
                f"// Alkaid SoC product {metric} coverage waiver",
                "// Objects are selected by the audited SoC source-line targets.",
                "",
                *selected_sections,
                "",
            ]
        )
    )
    return {
        "file": str(output),
        "template": str(template_path),
        "metric": metric,
        "status": "generated",
        "target_count": len(targets),
        "template_object_target_count": len(template_object_locations),
        "matched_target_count": len(matched_targets),
        "selected_object_count": selected_object_count,
        "targets": [
            {"module": module_name, "line": line_number}
            for module_name, line_number in sorted(matched_targets)
        ],
        "template_object_targets": [
            {"module": module_name, "source": source, "line": line_number}
            for module_name, source, line_number in sorted(template_object_locations)
        ],
        "selected_targets": [
            {"module": module_name, "source": source, "line": line_number}
            for module_name, source, line_number in sorted(selected_locations)
        ],
    }


def verify_metric_target_scope(
    metric_elfiles: dict[str, dict[str, object]],
    targets: set[tuple[str, int]],
) -> None:
    """Prove every metric selection stays on the approved source locations."""

    expected_metrics = set(METRIC_EXCLUSION_ORDER)
    actual_metrics = set(metric_elfiles)
    unexpected_metrics = actual_metrics - expected_metrics
    missing_metrics = expected_metrics - actual_metrics
    if unexpected_metrics or missing_metrics:
        details: list[str] = []
        if unexpected_metrics:
            details.append("unsupported=" + ", ".join(sorted(unexpected_metrics)))
        if missing_metrics:
            details.append("missing=" + ", ".join(sorted(missing_metrics)))
        raise RuntimeError(
            "invalid waiver metric inventory: " + "; ".join(details)
        )
    for metric, record in metric_elfiles.items():
        raw_targets = record.get("targets", [])
        if not isinstance(raw_targets, list):
            raise RuntimeError(f"{metric}: invalid waiver target list")
        selected: set[tuple[str, int]] = set()
        for target in raw_targets:
            if not isinstance(target, dict):
                raise RuntimeError(f"{metric}: invalid waiver target")
            module_name = target.get("module")
            source_line = target.get("line")
            if not isinstance(module_name, str) or not isinstance(
                source_line, int
            ):
                raise RuntimeError(f"{metric}: invalid waiver source location")
            selected.add((module_name, source_line))
        unexpected = selected - targets
        if unexpected:
            formatted = ", ".join(
                f"{module_name}:{source_line}"
                for module_name, source_line in sorted(unexpected)
            )
            raise RuntimeError(
                f"{metric}: exclusion includes a non-approved source line: "
                + formatted
            )
        status = record.get("status")
        if status not in {"generated", "no_matching_objects"}:
            raise RuntimeError(f"{metric}: invalid waiver metric status {status!r}")
        source_sets: dict[str, set[tuple[str, str, int]]] = {}
        for field in ("template_object_targets", "selected_targets"):
            raw_locations = record.get(field, [])
            if not isinstance(raw_locations, list):
                raise RuntimeError(f"{metric}: invalid {field} list")
            locations: set[tuple[str, str, int]] = set()
            for location in raw_locations:
                if not isinstance(location, dict):
                    raise RuntimeError(f"{metric}: invalid {field} record")
                module_name = location.get("module")
                source = location.get("source")
                source_line = location.get("line")
                if (
                    not isinstance(module_name, str)
                    or not isinstance(source, str)
                    or not isinstance(source_line, int)
                ):
                    raise RuntimeError(f"{metric}: invalid source location")
                if (module_name, source_line) not in targets:
                    raise RuntimeError(
                        f"{metric}: source location is outside approved line set"
                    )
                locations.add((module_name, normalize_source_path(source), source_line))
            source_sets[field] = locations
        template_locations = source_sets["template_object_targets"]
        selected_locations = source_sets["selected_targets"]
        if status == "generated":
            if template_locations != selected_locations:
                raise RuntimeError(
                    f"{metric}: same-source-line waiver selection is incomplete"
                )
            if {
                (module_name, source_line)
                for module_name, _source, source_line in selected_locations
            } != selected:
                raise RuntimeError(
                    f"{metric}: selected source locations and metric targets differ"
                )
        elif selected or template_locations or selected_locations:
            raise RuntimeError(
                f"{metric}: no_matching_objects contains selected objects"
            )
        if metric == "line" and selected != targets:
            missing = sorted(targets - selected)
            raise RuntimeError(
                "line: no full-exclusion object for approved source line(s): "
                + ", ".join(
                    f"{module_name}:{source_line}"
                    for module_name, source_line in missing
                )
            )


def main() -> int:
    args = parse_args()
    report = args.report.resolve()
    template = args.template.resolve()
    evidence_path = args.evidence.resolve()
    output = args.output.resolve()
    audit_report = args.audit_report.resolve()
    metric_templates = parse_metric_templates(args.metric_template)
    targets, target_groups = read_uncovered_lines(report)
    profile_groups = waiver_groups_for_pipeline(args.pipeline_stages)
    # 只有具有明确审阅记录且由配置参数关闭的代码分支可以排除。其它配置中的未命中项必须保留在原始报告中，并由流水线配置矩阵执行对应测试。
    supported = {
        (group["module"], source_line)
        for group in profile_groups
        for source_line in group["lines"]
    }
    targets &= supported
    target_groups = [group & targets for group in target_groups if group & targets]
    evidence = require_supplemental_evidence(targets, evidence_path)
    descriptions = {
        (module_name, source_line): describe_target(
            module_name, source_line, profile_groups
        )
        for module_name, source_line in targets
    }
    line_record = generate_elfile(template, targets, output)
    if line_record.get("status") != "generated":
        if targets:
            raise RuntimeError("line: no full-exclusion object for approved targets")
        # 当前配置没有需要排除的参数关闭代码。这里保留空文件以维持构建命令和 Verdi 命令的稳定路径，但不会把该文件加入实际排除文件列表。
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text("// No SoC coverage waiver is needed for this profile.\n")
        line_record["file"] = str(output)
    selected_blocks = line_record.get("selected_blocks", [])
    if not isinstance(selected_blocks, list):
        raise RuntimeError("line: invalid selected block inventory")
    raw_line_locations = line_record.get("selected_targets", [])
    if not isinstance(raw_line_locations, list):
        raise RuntimeError("line: invalid selected source inventory")
    source_targets: set[tuple[str, int]] = set()
    for location in raw_line_locations:
        if not isinstance(location, dict):
            raise RuntimeError("line: invalid selected source record")
        source = location.get("source")
        source_line = location.get("line")
        if not isinstance(source, str) or not isinstance(source_line, int):
            raise RuntimeError("line: invalid selected source location")
        source_targets.add((normalize_source_path(source), source_line))
    metric_elfiles: dict[str, dict[str, object]] = {"line": line_record}
    for metric in METRIC_EXCLUSION_ORDER[1:]:
        metric_template = metric_templates[metric]
        metric_output = output.with_name(
            f"{output.stem}.{metric}{output.suffix}"
        )
        metric_record = generate_metric_elfile(
            metric_template,
            targets,
            source_targets,
            metric,
            metric_output,
        )
        if metric_record is not None:
            metric_elfiles[metric] = metric_record
        else:
            metric_elfiles[metric] = {
                "metric": metric,
                "template": str(metric_template),
                "status": "no_matching_objects",
                "target_count": len(targets),
                "matched_target_count": 0,
                "selected_object_count": 0,
                "targets": [],
                "template_object_targets": [],
                "selected_targets": [],
            }

    verify_metric_target_scope(metric_elfiles, targets)

    elfilelist = output.with_name(f"{output.stem}.elfilelist")
    elfilelist.write_text(
        "".join(
            f"{metric_elfiles[metric]['file']}\n"
            for metric in METRIC_EXCLUSION_ORDER
            if (
                metric in metric_elfiles
                and metric_elfiles[metric].get("status") == "generated"
                and isinstance(metric_elfiles[metric].get("file"), str)
            )
        )
    )
    audit = {
        "schema": "alkaid-soc-line-waivers-v2",
        "pipeline_stages": args.pipeline_stages,
        "raw_report": str(report),
        "template": str(template),
        "elfile": str(output),
        "metric": "line",
        "elfilelist": str(elfilelist),
        "metric_elfiles": metric_elfiles,
        "requested_metric_templates": {
            metric: str(path) for metric, path in metric_templates.items()
        },
        "target_count": len(targets),
        "selected_block_count": len(selected_blocks),
        "source_target_count": len(source_targets),
        "targets": [
            {
                "module": module_name,
                "line": source_line,
                "supplemental_reports": evidence[
                    f"{module_name}:{source_line}"
                ],
                **descriptions[(module_name, source_line)],
            }
            for module_name, source_line in sorted(targets)
        ],
        "selected_blocks": selected_blocks,
    }
    audit_report.parent.mkdir(parents=True, exist_ok=True)
    audit_report.write_text(
        json.dumps(audit, indent=2, ensure_ascii=False) + "\n"
    )
    print(
        f"PASS: generated {len(targets)} SoC line waiver targets "
        f"({len(selected_blocks)} blocks) in {output}"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (
        FileNotFoundError,
        OSError,
        RuntimeError,
        json.JSONDecodeError,
    ) as error:
        print(f"FAIL: {error}")
        raise SystemExit(1)
