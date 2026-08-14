#!/usr/bin/env python3
"""从SoC原始报告生成只包含未命中源码行的URG waiver文件。"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re


CHECKSUM_RE = re.compile(r'^// CHECKSUM: "[0-9]+ [0-9]+"$')
MODULE_ANNOTATION_RE = re.compile(
    r'^// ANNOTATION: "ModuleName: (.*)"$'
)
MODULE_RE = re.compile(r"^// MODULE: (.*)$")
SOURCE_RE = re.compile(
    r'^// ANNOTATION: "(?:FileName: )?(.*?)(?:, )?LineNumber: ?([0-9]+)"$'
)
BLOCK_RE = re.compile(r'^// Block ([0-9]+) "([0-9]+)" "(.*)"$')

# URG writes one exclusion template per metric.  A source annotation is
# followed by all coverable objects belonging to that source line; selecting
# the complete chunk keeps vector/state/transition records consistent.
METRIC_RECORD_PREFIXES = {
    "line": ("Block ",),
    "cond": ("Condition ",),
    "branch": ("Branch ",),
    "fsm": ("Fsm ", "State ", "Transition "),
    "tgl": ("Toggle ",),
    "assert": ("Assert ",),
    "group": (
        "Covergroup ",
        "Coverpoint ",
        "Cross ",
        "Bin ",
        "Group ",
    ),
}

METRIC_EXCLUSION_ORDER = ("line", "cond", "branch", "fsm", "tgl", "assert")


def line_set(*ranges: tuple[int, int]) -> frozenset[int]:
    """展开闭区间，便于审核每类waiver的源码行。"""

    return frozenset(
        source_line
        for first, last in ranges
        for source_line in range(first, last + 1)
    )


WAIVER_GROUPS = (
    {
        "module": "core_top",
        "lines": line_set((540, 541)),
        "feature": "P3同步陷阱保持寄存器的非P3分支",
        "affected_signals": "stage3_trap_hold_q、stage3_trap_mret_q",
        "reason": (
            "当前产品配置为PIPELINE_STAGES=3，该分支由参数常量关闭；"
            "P4/P5配置保留并在矩阵原始报告中执行。"
        ),
        "multi_evidence": (
            "P4/P5系统配置保留PIPELINE_STAGES!=3分支并执行对应时钟更新。"
        ),
    },
    {
        "module": "core_top",
        "lines": line_set((542, 548)),
        "feature": "P3同步陷阱保持寄存器的P3专用处理",
        "affected_signals": "stage3_trap_hold_q、stage3_trap_mret_q",
        "reason": (
            "P4/P5产品配置由参数常量关闭P3陷阱保持处理；"
            "P3原始报告保留并执行该分支。"
        ),
        "multi_evidence": (
            "P3系统配置执行陷阱保持、CSR完成和MRET选择分支。"
        ),
    },
    {
        "module": "dispatch",
        "lines": line_set((875, 875), (877, 879)),
        "feature": "P3直接执行请求消费状态",
        "affected_signals": "stage3_issue_consumed_q",
        "reason": (
            "P4/P5产品配置不使用P3直接执行请求消费寄存器；"
            "相关条件由参数常量关闭。"
        ),
        "multi_evidence": (
            "P3定向系统测试执行重定向、ID推进和当前请求消费分支。"
        ),
    },
    {
        "module": "exu_mul",
        "lines": line_set((252, 255)),
        "feature": "P3 RV32单周期乘法票据状态",
        "affected_signals": "stage3_ticket_valid_q",
        "reason": (
            "P4/P5乘法器不采用P3 RV32单周期输出票据；"
            "SINGLE_CYCLE_RV32参数为关闭状态。"
        ),
        "multi_evidence": (
            "P3 RV32单周期乘法测试执行输入票据保存与写回清除。"
        ),
    },
    {
        "module": "exu_alu",
        "lines": line_set((650, 654), (653, 657)),
        "feature": "RV64 word位计数与循环移位结果选择",
        "affected_signals": (
            "word_res32、word_clz_res、word_ctz_res、word_cpop_res、"
            "word_rol_res、word_ror_res"
        ),
        "reason": (
            "产品SoC使用XLEN=32，译码器不会提交RV64 word类选择值。"
        ),
        "multi_evidence": (
            "EXU全功能测试配置保留word结果逻辑，并从公开输入执行对应"
            "选择值。"
        ),
    },
    {
        "module": "exu_alu",
        "lines": line_set((736, 737), (739, 740), (798, 798), (801, 801)),
        "feature": "CLZ、CTZ与CPOP结果选择",
        "affected_signals": (
            "normal_bitcount_res、normal_result_family、normal_res"
        ),
        "reason": (
            "产品SoC关闭Zbb，译码器不会提交位计数结果选择值。"
        ),
        "multi_evidence": (
            "EXU全功能测试配置启用Zbb并执行CLZ、CTZ和CPOP。"
        ),
    },
    {
        "module": "exu_alu",
        "lines": line_set((748, 761), (752, 764)),
        "feature": "Zba、Zbb与Zbs扩展结果选择",
        "affected_signals": (
            "normal_rare_res及ANDN、SEXT_H、ZEXT_H、BSET、BEXT、"
            "BCLR、BINV、ORN、XNOR、SEXT_B、ORC_B、REV8、ROL、ROR结果"
        ),
        "reason": (
            "产品SoC关闭Zba、Zbb和Zbs，译码器不会提交这些扩展选择值。"
        ),
        "multi_evidence": (
            "EXU全功能测试配置启用Zba、Zbb和Zbs并执行全部结果类型。"
        ),
    },
    {
        "module": "exu_lsu",
        "lines": line_set((797, 802), (823, 823), (830, 835)),
        "feature": "非对齐load第二拍数据保存",
        "affected_signals": (
            "split_load_first_data_q、split_load_second_data_q、"
            "split_load_index_q、split_load_type_q、split_load_rd_addr_q、"
            "split_load_commit_id_q"
        ),
        "reason": (
            "产品SoC关闭ENABLE_MISALIGNED_DATA，不会产生第二拍保存事件。"
        ),
        "multi_evidence": (
            "EXU全功能与LSU状态恢复测试启用非对齐访存并执行第二拍保存。"
        ),
    },
    {
        "module": "exu_lsu",
        "lines": frozenset({1350, 1352, 1387, 1389}),
        "feature": "hot-cache与非对齐load写回数据选择",
        "affected_signals": (
            "current_reg_wdata、hot_load_data、split_load_result"
        ),
        "reason": (
            "产品SoC关闭ENABLE_LSU_HOT_CACHE和ENABLE_MISALIGNED_DATA，"
            "只会选择普通load数据。"
        ),
        "multi_evidence": (
            "EXU全功能测试启用hot cache与非对齐访存并执行两种写回选择。"
        ),
    },
    {
        "module": "exu_lsu",
        "lines": frozenset(
            {
                1423,
                1464,
                1465,
                1466,
                1467,
                1468,
                1469,
                1474,
                1475,
                1476,
                1477,
                1479,
                *range(1425, 1429),
                *range(1433, 1437),
                1438,
            }
        ),
        "feature": "输入请求FIFO独立push与pop",
        "affected_signals": (
            "input_fifo_wr_ptr、input_fifo_rd_ptr、input_fifo_count、"
            "input_fifo_empty、input_fifo_full"
        ),
        "reason": (
            "产品SoC的固定DTCM响应及当前系统激励不会形成独立反压所需的"
            "FIFO push-only与pop-only状态。"
        ),
        "multi_evidence": (
            "LSU状态恢复测试从公开接口控制请求与响应时序，执行两类状态。"
        ),
    },
    {
        "module": "exu_lsu",
        "lines": line_set((1541, 1542), (1584, 1585)),
        "feature": "写FIFO第二项数据与字节使能保存",
        "affected_signals": "write_fifo1_data、write_fifo1_strb",
        "reason": (
            "产品SoC的固定DTCM写响应不会使写请求积累到FIFO第二项。"
        ),
        "multi_evidence": (
            "LSU状态恢复测试施加写通道反压并写入FIFO第二项。"
        ),
    },
    {
        "module": "exu_lsu",
        "lines": line_set(
            (1559, 1561), (1565, 1567), (1571, 1572),
            (1602, 1604), (1608, 1610), (1614, 1615)
        ),
        "feature": "写FIFO独立及同时push/pop",
        "affected_signals": (
            "write_fifo_wr_ptr、write_fifo_rd_ptr、write_fifo_count"
        ),
        "reason": (
            "产品SoC的固定DTCM写通道不会形成三类反压时序组合。"
        ),
        "multi_evidence": (
            "LSU状态恢复测试从公开接口分别执行push、pop和同时push/pop。"
        ),
    },
    {
        "module": "exu_lsu",
        "lines": line_set(
            (1588, 1589), (1593, 1594), (1631, 1632), (1636, 1637)
        ),
        "feature": "待处理写响应计数增加与减少",
        "affected_signals": (
            "write_resp_count、write_addr_fire、write_resp_fire"
        ),
        "reason": (
            "产品SoC的固定DTCM响应不形成地址接收与响应返回分离的状态。"
        ),
        "multi_evidence": (
            "LSU状态恢复测试独立控制地址接收和响应返回并执行计数变化。"
        ),
    },
)


def describe_target(module_name: str, source_line: int) -> dict[str, str]:
    """返回当前waiver目标的功能、受影响信号、原因和补充测试说明。"""

    matches = [
        group
        for group in WAIVER_GROUPS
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
        "--metric-template",
        action="append",
        default=[],
        metavar="METRIC=PATH",
        help=(
            "additional full_exclusions template; repeat for cond, branch, "
            "fsm, tgl, assert or group"
        ),
    )
    return parser.parse_args()


def parse_metric_templates(values: list[str]) -> dict[str, Path]:
    """Parse repeated ``METRIC=PATH`` arguments and reject ambiguity."""

    templates: dict[str, Path] = {}
    supported = set(METRIC_EXCLUSION_ORDER)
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
    if not targets:
        raise RuntimeError(f"{path}: 原始报告中没有未命中源码行")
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
    target_groups: list[set[tuple[str, int]]],
    output: Path,
) -> list[dict[str, object]]:
    """从URG模板中启用指定模块源码行的全部基础块。"""

    template_text = template_path.read_text(errors="replace")
    if "Format Version: 2" not in template_text:
        raise RuntimeError(f"{template_path}: 不支持的URG waiver格式")

    selected_sections: list[str] = []
    selected_blocks: list[dict[str, object]] = []
    matched_targets: set[tuple[str, int]] = set()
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
            matched_targets.add(target)
            selected_blocks.append(
                {
                    "module": module_name,
                    "source": source_path,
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

    represented_targets = set(matched_targets)
    for target_group in target_groups:
        if target_group & matched_targets:
            represented_targets.update(target_group)
    missing_targets = sorted(targets - represented_targets)
    if missing_targets:
        missing_text = ", ".join(
            f"{module_name}:{source_line}"
            for module_name, source_line in missing_targets
        )
        raise RuntimeError(
            f"{template_path}: 未找到以下waiver目标: {missing_text}"
        )
    output.parent.mkdir(parents=True, exist_ok=True)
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
    return selected_blocks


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
    matched_targets: set[tuple[str, int]] = set()
    selected_object_count = 0
    sections = re.split(r"\n(?=// CHECKSUM:)", template_text)
    for section in sections:
        lines = section.splitlines()
        if not lines or CHECKSUM_RE.match(lines[0]) is None:
            continue

        module_annotation = ""
        module_record = ""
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
        if not module_name or not module_record:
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
            selected_chunks.append((annotation, object_lines))
            matched_targets.add(target)
            selected_object_count += len(object_lines)
        if not selected_chunks:
            continue

        active_section = [
            _uncomment(lines[0]),
            _uncomment(module_annotation),
            _uncomment(module_record),
        ]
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
        "target_count": len(matched_targets),
        "selected_object_count": selected_object_count,
            "targets": [
                {"module": module_name, "line": line_number}
                for module_name, line_number in sorted(matched_targets)
        ],
    }


def main() -> int:
    args = parse_args()
    report = args.report.resolve()
    template = args.template.resolve()
    evidence_path = args.evidence.resolve()
    output = args.output.resolve()
    audit_report = args.audit_report.resolve()
    metric_templates = parse_metric_templates(args.metric_template)
    targets, target_groups = read_uncovered_lines(report)
    # Only configuration-specific branches with an explicit review record may
    # be waived.  Other profile-specific misses remain visible in raw reports
    # and are expected to be covered by the pipeline matrix.
    supported = {
        (group["module"], source_line)
        for group in WAIVER_GROUPS
        for source_line in group["lines"]
    }
    targets &= supported
    target_groups = [group & targets for group in target_groups if group & targets]
    evidence = require_supplemental_evidence(targets, evidence_path)
    descriptions = {
        (module_name, source_line): describe_target(
            module_name, source_line
        )
        for module_name, source_line in targets
    }
    selected_blocks = generate_elfile(
        template, targets, target_groups, output
    )
    source_targets = collect_target_source_lines(template, targets)
    metric_elfiles: dict[str, dict[str, object]] = {
        "line": {
            "file": str(output),
            "template": str(template),
            "metric": "line",
            "status": "generated",
            "target_count": len(targets),
            "selected_object_count": len(selected_blocks),
            "targets": [
                {"module": module_name, "line": source_line}
                for module_name, source_line in sorted(targets)
            ],
        }
    }
    for metric in METRIC_EXCLUSION_ORDER[1:]:
        metric_template = metric_templates.get(metric)
        if metric_template is None:
            continue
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
            }

    elfilelist = output.with_name(f"{output.stem}.elfilelist")
    elfilelist.write_text(
        "".join(
            f"{metric_elfiles[metric]['file']}\n"
            for metric in METRIC_EXCLUSION_ORDER
            if metric in metric_elfiles and "file" in metric_elfiles[metric]
        )
    )
    audit = {
        "schema": "alkaid-soc-line-waivers-v2",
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
