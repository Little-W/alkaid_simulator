#!/usr/bin/env python3
"""Generate a minimal URG line exclusion file from an audited policy.

URG's ``-dump full_exclusions line`` output contains every excludable basic
block.  This tool keeps only the blocks explicitly named by the policy and
uncomments those block records for use with ``urg -elfile``.  Complete source
hashes make a policy stale as soon as any audited RTL file changes.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[2]
SCHEMA = "alkaid-vcs-core-line-exclusions-v1"
CHECKSUM_RE = re.compile(r'^// CHECKSUM: "[0-9]+ [0-9]+"$')
MODULE_RE = re.compile(r'^// ANNOTATION: "ModuleName: (.*)"$')
INSTANCE_RE = re.compile(r"^// INSTANCE: (.*)$")
SOURCE_RE = re.compile(
    r'^// ANNOTATION: "FileName: (.*), LineNumber: ([0-9]+)"$'
)
BLOCK_RE = re.compile(r'^// Block ([0-9]+) "([0-9]+)" "(.*)"$')
ACTIVE_CHECKSUM_RE = re.compile(r'^CHECKSUM: "[0-9]+ [0-9]+"$')
ACTIVE_MODULE_RE = re.compile(r'^ANNOTATION: "ModuleName: (.*)"$')
ACTIVE_INSTANCE_RE = re.compile(r"^INSTANCE: (.*)$")
ACTIVE_SOURCE_RE = re.compile(
    r'^ANNOTATION: "FileName: (.*), LineNumber: ([0-9]+)"$'
)
ACTIVE_BLOCK_RE = re.compile(r'^Block ([0-9]+) "([0-9]+)" "(.*)"$')


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--policy", type=Path, required=True)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--template", type=Path)
    mode.add_argument("--validate-elfile", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--audit-report", type=Path)
    return parser.parse_args()


def load_policy(path: Path) -> tuple[dict[str, object], list[dict[str, object]]]:
    policy = json.loads(path.read_text())
    if policy.get("schema") != SCHEMA:
        raise RuntimeError(f"{path}: unsupported policy schema")
    if policy.get("strict") is not True:
        raise RuntimeError(f"{path}: strict mode must be enabled")
    scope = policy.get("scope")
    if (
        not isinstance(scope, dict)
        or scope.get("metric") != "line"
        or scope.get("backend") != "vcs-vdb-urg"
    ):
        raise RuntimeError(f"{path}: invalid backend or metric scope")
    rules = policy.get("rules")
    if not isinstance(rules, list) or not rules:
        raise RuntimeError(f"{path}: no exclusion rules")

    seen_ids: set[str] = set()
    for rule in rules:
        if not isinstance(rule, dict):
            raise RuntimeError(f"{path}: malformed exclusion rule")
        rule_id = rule.get("id")
        relative_file = rule.get("file")
        expected_hash = rule.get("file_sha256")
        lines = rule.get("lines")
        if (
            not isinstance(rule_id, str)
            or not rule_id
            or not isinstance(relative_file, str)
            or not relative_file
            or not isinstance(expected_hash, str)
            or not re.fullmatch(r"[0-9a-f]{64}", expected_hash)
            or not isinstance(lines, list)
            or not lines
            or not all(isinstance(line, int) and line > 0 for line in lines)
        ):
            raise RuntimeError(f"{path}: incomplete rule {rule!r}")
        if rule_id in seen_ids:
            raise RuntimeError(f"{path}: duplicate rule id {rule_id}")
        seen_ids.add(rule_id)
        source = ROOT / relative_file
        if not source.is_file():
            raise RuntimeError(f"{path}: missing RTL source {relative_file}")
        actual_hash = hashlib.sha256(source.read_bytes()).hexdigest()
        if actual_hash != expected_hash:
            raise RuntimeError(
                f"{path}: source hash changed for {relative_file}; "
                "re-audit the URG exclusions"
            )
        for optional in ("module_contains", "instance_contains"):
            value = rule.get(optional)
            if value is not None and (
                not isinstance(value, str) or not value
            ):
                raise RuntimeError(
                    f"{path}: {optional} must be a non-empty string"
                )
    return policy, rules


def select_rule(
    rules: list[dict[str, object]],
    *,
    module: str,
    instance: str,
    source: str,
    source_line: int,
) -> dict[str, object] | None:
    matches: list[dict[str, object]] = []
    for rule in rules:
        relative_file = str(rule["file"])
        lines = rule["lines"]
        assert isinstance(lines, list)
        if not source.endswith(relative_file) or source_line not in lines:
            continue
        module_contains = rule.get("module_contains")
        if (
            isinstance(module_contains, str)
            and module_contains not in module
        ):
            continue
        instance_contains = rule.get("instance_contains")
        if (
            isinstance(instance_contains, str)
            and instance_contains not in instance
        ):
            continue
        matches.append(rule)
    if len(matches) > 1:
        ids = ", ".join(str(rule["id"]) for rule in matches)
        raise RuntimeError(
            f"multiple exclusion rules match {source}:{source_line} "
            f"({module}, {instance}): {ids}"
        )
    return matches[0] if matches else None


def require_all_policy_points(
    policy_path: Path,
    rules: list[dict[str, object]],
    matched_lines: dict[str, set[int]],
) -> None:
    missing_points: list[str] = []
    for rule in rules:
        rule_id = str(rule["id"])
        requested_lines = rule["lines"]
        assert isinstance(requested_lines, list)
        for line in sorted(set(requested_lines) - matched_lines[rule_id]):
            missing_points.append(f"{rule_id}:{line}")
    if missing_points:
        raise RuntimeError(
            f"{policy_path}: policy points matched no URG blocks: "
            + ", ".join(missing_points)
        )


def validate_elfile(
    path: Path,
    policy_path: Path,
    policy: dict[str, object],
    rules: list[dict[str, object]],
) -> int:
    expected_hash = policy.get("elfile_sha256")
    if (
        not isinstance(expected_hash, str)
        or not re.fullmatch(r"[0-9a-f]{64}", expected_hash)
    ):
        raise RuntimeError(
            f"{policy_path}: elfile_sha256 is required for validation"
        )
    actual_hash = hashlib.sha256(path.read_bytes()).hexdigest()
    if actual_hash != expected_hash:
        raise RuntimeError(
            f"{path}: exclusion file hash changed; regenerate and re-audit it"
        )

    matched_lines: dict[str, set[int]] = {
        str(rule["id"]): set() for rule in rules
    }
    module = ""
    instance = ""
    source = ""
    source_line = 0
    active_blocks = 0
    seen_blocks: set[tuple[str, str, int, int]] = set()
    for line_number, line in enumerate(
        path.read_text(errors="replace").splitlines(),
        start=1,
    ):
        if ACTIVE_CHECKSUM_RE.match(line):
            module = ""
            instance = ""
            source = ""
            source_line = 0
            continue
        module_match = ACTIVE_MODULE_RE.match(line)
        if module_match:
            module = module_match.group(1)
            continue
        instance_match = ACTIVE_INSTANCE_RE.match(line)
        if instance_match:
            instance = instance_match.group(1)
            continue
        source_match = ACTIVE_SOURCE_RE.match(line)
        if source_match:
            source = source_match.group(1)
            source_line = int(source_match.group(2))
            continue
        block_match = ACTIVE_BLOCK_RE.match(line)
        if not block_match:
            continue
        if not module or not instance or not source or source_line <= 0:
            raise RuntimeError(
                f"{path}:{line_number}: incomplete active URG block context"
            )
        rule = select_rule(
            rules,
            module=module,
            instance=instance,
            source=source,
            source_line=source_line,
        )
        if rule is None:
            raise RuntimeError(
                f"{path}:{line_number}: active block is not in the policy"
            )
        block_id = int(block_match.group(1))
        block_key = (instance, source, source_line, block_id)
        if block_key in seen_blocks:
            raise RuntimeError(
                f"{path}:{line_number}: duplicate active URG block"
            )
        seen_blocks.add(block_key)
        matched_lines[str(rule["id"])].add(source_line)
        active_blocks += 1

    if active_blocks == 0:
        raise RuntimeError(f"{path}: no active URG exclusion blocks")
    require_all_policy_points(policy_path, rules, matched_lines)
    print(
        f"PASS: validated {active_blocks} source-hash-pinned URG "
        f"line exclusions in {path}"
    )
    return 0


def main() -> int:
    args = parse_args()
    policy_path = args.policy.resolve()
    policy, rules = load_policy(policy_path)
    if args.validate_elfile is not None:
        if args.output is not None or args.audit_report is not None:
            raise RuntimeError(
                "--output/--audit-report are only valid with --template"
            )
        return validate_elfile(
            args.validate_elfile.resolve(),
            policy_path,
            policy,
            rules,
        )
    if args.output is None or args.audit_report is None:
        raise RuntimeError(
            "--template requires --output and --audit-report"
        )
    assert args.template is not None
    template = args.template.resolve()
    output = args.output.resolve()
    audit_report = args.audit_report.resolve()

    text = template.read_text(errors="replace")
    if "Format Version: 2" not in text:
        raise RuntimeError(f"{template}: unsupported URG exclusion format")

    selected_sections: list[str] = []
    matched: dict[str, list[dict[str, object]]] = {
        str(rule["id"]): [] for rule in rules
    }
    matched_lines: dict[str, set[int]] = {
        str(rule["id"]): set() for rule in rules
    }
    sections = re.split(r"\n(?=// CHECKSUM:)", text)
    for section in sections:
        lines = section.splitlines()
        if not lines or not CHECKSUM_RE.match(lines[0]):
            continue
        module = ""
        instance = ""
        for line in lines:
            module_match = MODULE_RE.match(line)
            if module_match:
                module = module_match.group(1)
            instance_match = INSTANCE_RE.match(line)
            if instance_match:
                instance = instance_match.group(1)
        if not module or not instance:
            continue

        kept_pairs: list[tuple[str, str]] = []
        source_annotation = ""
        source = ""
        source_line = 0
        for line in lines:
            source_match = SOURCE_RE.match(line)
            if source_match:
                source_annotation = line
                source = source_match.group(1)
                source_line = int(source_match.group(2))
                continue
            block_match = BLOCK_RE.match(line)
            if not block_match:
                continue
            rule = select_rule(
                rules,
                module=module,
                instance=instance,
                source=source,
                source_line=source_line,
            )
            if rule is None:
                continue
            uncommented = line.removeprefix("// ")
            kept_pairs.append((source_annotation, uncommented))
            rule_id = str(rule["id"])
            matched_lines[rule_id].add(source_line)
            matched[rule_id].append(
                {
                    "module": module,
                    "instance": instance,
                    "source": source,
                    "line": source_line,
                    "block": int(block_match.group(1)),
                    "block_checksum": block_match.group(2),
                    "signature": block_match.group(3),
                }
            )

        if not kept_pairs:
            continue
        section_header = [
            lines[0].removeprefix("// "),
            f'ANNOTATION: "ModuleName: {module}"',
            f"INSTANCE: {instance}",
        ]
        section_body: list[str] = []
        for annotation, block in kept_pairs:
            section_body.extend(
                [annotation.removeprefix("// "), block]
            )
        selected_sections.append(
            "\n".join(section_header + section_body).rstrip()
        )

    require_all_policy_points(policy_path, rules, matched_lines)

    selected_count = sum(len(hits) for hits in matched.values())
    output_text = "\n".join(
        [
            "// Alkaid audited VCS/URG core line exclusions",
            "// Generated from: " + str(template),
            "// Policy: " + str(policy_path),
            "// Only the explicitly audited Block records below are active.",
            "",
            *selected_sections,
            "",
        ]
    )
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(output_text)
    output_hash = hashlib.sha256(output.read_bytes()).hexdigest()
    audit = {
        "schema": SCHEMA,
        "template": str(template),
        "policy": str(policy_path),
        "output": str(output),
        "output_sha256": output_hash,
        "selected_blocks": selected_count,
        "rules": [
            {
                "id": str(rule["id"]),
                "category": rule.get("category", ""),
                "reason": rule.get("reason", ""),
                "matched_blocks": matched[str(rule["id"])],
            }
            for rule in rules
        ],
    }
    audit_report.parent.mkdir(parents=True, exist_ok=True)
    audit_report.write_text(
        json.dumps(audit, indent=2, ensure_ascii=False) + "\n"
    )
    print(
        f"PASS: generated {selected_count} audited URG line exclusions "
        f"in {output}"
    )
    print(f"PASS: audit report {audit_report}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (FileNotFoundError, RuntimeError, json.JSONDecodeError) as error:
        print(f"FAIL: {error}")
        raise SystemExit(1)
