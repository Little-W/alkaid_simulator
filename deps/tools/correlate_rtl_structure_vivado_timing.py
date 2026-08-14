#!/usr/bin/env python3
"""Compare structural RTL endpoints with a deduplicated Vivado timing report.

The RTL structure checker intentionally models source-level combinational
paths; Vivado reports a placed and technology-mapped path.  They are not
interchangeable.  This tool makes the difference measurable after each
candidate synthesis: it records endpoint-family coverage, full
launch-to-endpoint matches, rank agreement where it exists, and every
unmatched Vivado family.

It consumes the text report produced by ``dedup_vivado_timing_paths.py`` and
the JSON produced by ``analyze_rtl_structure.py``.  No Vivado installation or
third-party Python package is required to review an already completed run.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any, Iterable


SUMMARY_RE = re.compile(
    r"^\s*(?P<original_index>\d+)\s+"
    r"dup=(?P<duplicates>\d+)\s+"
    r"slack=\s*(?P<slack>[+-]?\d+(?:\.\d+)?)ns\s+"
    r"delay=\s*(?P<delay>[+-]?\d+(?:\.\d+)?)ns\s+"
    r"logic=\s*(?P<logic>[+-]?\d+(?:\.\d+)?)ns\s+"
    r"route=\s*(?P<route>[+-]?\d+(?:\.\d+)?)ns\s+"
    r"route_ratio=\s*(?P<route_ratio>[+-]?\d+(?:\.\d+)?)\s+"
    r"levels=\s*(?P<levels>\d+)\s+"
    r"class=(?P<path_class>\S+)\s+"
    r"(?P<source>.+?)\s+->\s+(?P<destination>.+?)\s*$"
)

BIT_RE = re.compile(r"\[\d+\]|__BRA__\d+__KET__")
# Vivado appends ``_reg`` to a synthesized register cell.  Do not discard
# ``_q``: it is a meaningful RTL state-name suffix (for example ``query_pc_q``)
# and removing it would conflate it with the next-state/data signal.
REGISTER_RE = re.compile(r"_reg$")
PIN_NAMES = {"C", "D", "CE", "R", "S", "CLR", "PRE"}
ROOT_SEGMENTS = {
    "alkaid_soc_top",
    "alkaid_soc_t1_i",
    "alkaid_soc_0",
    "inst",
}


def read_json(path: Path) -> dict[str, Any]:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ValueError(f"cannot read JSON {path}: {exc}") from exc


def parse_vivado_summary(path: Path) -> list[dict[str, Any]]:
    """Parse the compact summary emitted by the repository dedup helper."""
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError as exc:
        raise ValueError(f"cannot read Vivado timing report {path}: {exc}") from exc

    paths = []
    for line in lines:
        match = SUMMARY_RE.match(line)
        if not match:
            continue
        values = match.groupdict()
        paths.append({
            "rank": len(paths) + 1,
            "original_index": int(values["original_index"]),
            "duplicates": int(values["duplicates"]),
            "slack_ns": float(values["slack"]),
            "delay_ns": float(values["delay"]),
            "logic_ns": float(values["logic"]),
            "route_ns": float(values["route"]),
            "route_ratio": float(values["route_ratio"]),
            "logic_levels": int(values["levels"]),
            "path_class": values["path_class"],
            "source": values["source"],
            "destination": values["destination"],
        })
    if not paths:
        raise ValueError(
            f"{path} does not contain a recognisable 'Unique path summary'; "
            "run deps/tools/dedup_vivado_timing_paths.py first"
        )
    return paths


def canonical_segments(name: str) -> tuple[str, ...]:
    """Normalize hierarchy spelling without erasing meaningful instance names."""
    text = name.strip().replace("\\", "")
    # Vivado prepends the block-design wrappers.  Everything below ``inst``
    # is the elaborated RTL hierarchy that can be compared with Verilator.
    inst_match = re.search(r"(?:^|/)inst/(?P<tail>.+)$", text)
    if inst_match:
        text = inst_match.group("tail")
    text = text.replace("/", ".")
    raw_segments = [part for part in text.split(".") if part]
    segments = []
    for raw in raw_segments:
        token = BIT_RE.sub("", raw)
        token = REGISTER_RE.sub("", token)
        token = token.strip("_")
        if not token or token in ROOT_SEGMENTS or token in PIN_NAMES:
            continue
        # Generate names are implementation scaffolding.  Retaining regular
        # child-instance names still keeps u_ifu/u_exu and the enclosing block in
        # the comparison key.
        if token.startswith("gen_"):
            continue
        segments.append(token)
    return tuple(segments)


def tail_overlap(left: Iterable[str], right: Iterable[str]) -> int:
    left_items = tuple(left)
    right_items = tuple(right)
    count = 0
    while count < len(left_items) and count < len(right_items):
        if left_items[-1 - count] != right_items[-1 - count]:
            break
        count += 1
    return count


def endpoint_match_strength(structural_name: str, vivado_name: str) -> tuple[str, int]:
    """Classify endpoint-name agreement while rejecting leaf-only collisions."""
    structural = canonical_segments(structural_name)
    vivado = canonical_segments(vivado_name)
    shared_tail = tail_overlap(structural, vivado)
    if not structural or not vivado or structural[-1] != vivado[-1]:
        return "none", 0
    if shared_tail >= 3:
        return "hierarchy", shared_tail
    if shared_tail >= 2:
        return "module_leaf", shared_tail
    return "leaf_only", shared_tail


def source_match_strength(structural_name: str, vivado_name: str) -> tuple[str, int]:
    return endpoint_match_strength(structural_name, vivado_name)


def select_top_module(structure: dict[str, Any], requested_top: str | None) -> dict[str, Any]:
    modules = structure.get("modules", [])
    top = requested_top or structure.get("top")
    if top:
        found = next((item for item in modules if item.get("name") == top), None)
        if found:
            return found
    if modules:
        return modules[0]
    raise ValueError("structure JSON contains no module reports")


def structural_endpoint_catalog(module: dict[str, Any]) -> list[dict[str, Any]]:
    timing_paths = module.get("combination", {}).get("timing_paths", {})
    catalog = timing_paths.get("endpoint_catalog")
    if isinstance(catalog, list):
        return catalog
    # Schema v1 has only the detailed subset.  It remains usable, but the
    # report explicitly marks coverage as limited rather than silently
    # claiming no structural counterpart exists.
    paths = timing_paths.get("paths", [])
    if isinstance(paths, list):
        return paths
    raise ValueError("structure JSON has no combination.timing_paths catalog")


def group_vivado_paths(paths: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Fold bit-replicated Vivado endpoints into an endpoint family."""
    groups: dict[tuple[str, ...], list[dict[str, Any]]] = defaultdict(list)
    for path in paths:
        key = canonical_segments(path["destination"])
        groups[key].append(path)
    result = []
    for key, members in groups.items():
        representative = min(members, key=lambda item: (item["slack_ns"], item["rank"]))
        result.append({
            "endpoint_family": ".".join(key),
            "representative": representative,
            "member_count": len(members),
            "member_ranks": [item["rank"] for item in members],
        })
    result.sort(key=lambda item: (item["representative"]["slack_ns"], item["representative"]["rank"]))
    for rank, item in enumerate(result, start=1):
        item["family_rank"] = rank
    return result


def best_structural_match(
    vivado: dict[str, Any],
    catalog: list[dict[str, Any]],
) -> dict[str, Any] | None:
    choices = []
    for structural in catalog:
        end = structural.get("end", {}).get("qualified_name", "")
        endpoint_strength, endpoint_tail = endpoint_match_strength(end, vivado["destination"])
        if endpoint_strength == "none":
            continue
        start = structural.get("start", {}).get("qualified_name", "")
        source_strength, source_tail = source_match_strength(start, vivado["source"])
        # A known source + endpoint is a complete path match.  Endpoint-only is
        # still useful as endpoint-family coverage, but never treated as a
        # timing-model correlation.
        source_score = {"none": 0, "leaf_only": 1, "module_leaf": 2, "hierarchy": 3}[source_strength]
        endpoint_score = {"leaf_only": 1, "module_leaf": 2, "hierarchy": 3}[endpoint_strength]
        choices.append((
            source_score,
            endpoint_score,
            source_tail,
            endpoint_tail,
            -int(structural.get("rank", 10**9)),
            structural,
            source_strength,
            endpoint_strength,
        ))
    if not choices:
        return None
    choices.sort(reverse=True, key=lambda item: item[:5])
    _, _, source_tail, endpoint_tail, _, structural, source_strength, endpoint_strength = choices[0]
    return {
        "structural": structural,
        "source_match": source_strength,
        "source_tail_overlap": source_tail,
        "endpoint_match": endpoint_strength,
        "endpoint_tail_overlap": endpoint_tail,
        # Require at least three matching hierarchy segments at both ends.
        # A same-module leaf such as ``valid`` is too ambiguous to certify a
        # physical start-to-end path.
        "full_path_match": source_strength == "hierarchy"
        and endpoint_strength == "hierarchy",
    }


def spearman_rho(pairs: list[tuple[int, int]]) -> float | None:
    """Return a simple rank-order score when at least two full paths match."""
    if len(pairs) < 2:
        return None
    # Families are unique at this point, so no tie correction is needed.
    ordered_left = {value: rank for rank, value in enumerate(sorted({item[0] for item in pairs}), start=1)}
    ordered_right = {value: rank for rank, value in enumerate(sorted({item[1] for item in pairs}), start=1)}
    count = len(pairs)
    distance = sum((ordered_left[left] - ordered_right[right]) ** 2 for left, right in pairs)
    return 1.0 - (6.0 * distance) / (count * (count * count - 1))


def correlation_payload(
    structure: dict[str, Any],
    vivado_paths: list[dict[str, Any]],
    top_n: int,
    structure_top: str | None,
) -> dict[str, Any]:
    module = select_top_module(structure, structure_top)
    timing_paths = module.get("combination", {}).get("timing_paths", {})
    catalog = structural_endpoint_catalog(module)
    selected = vivado_paths[:top_n]
    families = group_vivado_paths(selected)
    matches = []
    full_rank_pairs = []
    endpoint_only_families = 0
    full_path_families = 0

    for family in families:
        vivado = family["representative"]
        match = best_structural_match(vivado, catalog)
        record = {
            "family_rank": family["family_rank"],
            "endpoint_family": family["endpoint_family"],
            "vivado_member_count": family["member_count"],
            "vivado_member_ranks": family["member_ranks"],
            "vivado": vivado,
            "match": match,
        }
        if match:
            endpoint_only_families += 1
            if match["full_path_match"]:
                full_path_families += 1
                full_rank_pairs.append((vivado["rank"], int(match["structural"].get("rank", 0))))
        matches.append(record)

    family_count = len(families)
    endpoint_coverage = endpoint_only_families / family_count if family_count else 0.0
    full_path_coverage = full_path_families / family_count if family_count else 0.0
    # A structure model earns a "calibrated" result only if the actual
    # launch-to-endpoint path, not merely a repeated destination register,
    # matches most Vivado endpoint families.
    if family_count and full_path_coverage >= 0.75 and len(full_rank_pairs) >= 2:
        calibration = "strong"
    elif full_path_families:
        calibration = "partial"
    else:
        calibration = "not_calibrated"

    unmatched = [item for item in matches if item["match"] is None]
    endpoint_only = [
        item
        for item in matches
        if item["match"] is not None and not item["match"]["full_path_match"]
    ]
    return {
        "schema_version": 1,
        "structure_top": module.get("name"),
        "structural_timing_path_schema_version": timing_paths.get("schema_version"),
        "vivado_paths_available": len(vivado_paths),
        "vivado_paths_compared": len(selected),
        "vivado_endpoint_families_compared": family_count,
        "structural_endpoint_catalog_count": len(catalog),
        "structural_detailed_path_count": len(timing_paths.get("paths", [])),
        "structural_catalog_complete": "endpoint_catalog" in timing_paths,
        "endpoint_family_coverage": endpoint_coverage,
        "full_path_coverage": full_path_coverage,
        "full_path_match_count": full_path_families,
        "endpoint_only_match_count": len(endpoint_only),
        "unmatched_family_count": len(unmatched),
        "rank_spearman_rho": spearman_rho(full_rank_pairs),
        "calibration": calibration,
        "limitations": [
            "RTL structural depth is a source-level operator estimate; Vivado delay includes technology realization and placement/routing.",
            "Endpoint-only agreement is coverage of a destination family, not proof that the source-level path predicts Vivado timing.",
            "Use inputs generated from the same RTL snapshot, parameters, top module, clock constraint, and AreaOptimized_high synthesis run.",
        ],
        "families": matches,
        "unmatched_families": unmatched,
        "endpoint_only_families": endpoint_only,
    }


def text_or_dash(value: Any) -> str:
    return "—" if value is None or value == "" else str(value)


def markdown_report(payload: dict[str, Any], structure_path: Path, vivado_path: Path) -> str:
    lines = [
        "# RTL structure ↔ Vivado timing correlation",
        "",
        "This compares structural endpoint families with the deduplicated Vivado timing report. It is deliberately not a replacement for post-route STA.",
        "",
        "## Inputs",
        "",
        f"- Structural report: `{structure_path}`",
        f"- Vivado deduplicated timing report: `{vivado_path}`",
        f"- Top module: `{payload.get('structure_top', '')}`",
        "",
        "## Result",
        "",
        f"- Calibration: **{payload.get('calibration', 'unknown')}**",
        f"- Vivado paths compared: {payload.get('vivado_paths_compared', 0)} across {payload.get('vivado_endpoint_families_compared', 0)} endpoint families.",
        f"- Structural catalog: {payload.get('structural_endpoint_catalog_count', 0)} endpoints; full catalog available: `{payload.get('structural_catalog_complete', False)}`.",
        f"- Endpoint-family coverage: {payload.get('endpoint_family_coverage', 0.0):.1%}; full start-to-end coverage: {payload.get('full_path_coverage', 0.0):.1%}.",
        f"- Rank Spearman rho (full-path matches only): {text_or_dash(payload.get('rank_spearman_rho'))}.",
        "",
        "A destination-only match means the structure checker sees the same register family, but does **not** claim that it reconstructed the Vivado start point, end point, or routed delay.",
        "",
        "## Vivado endpoint-family comparison",
        "",
        "| Family | Vivado rank(s) | Slack | Levels | Source → destination | Structural rank/depth | Match |",
        "| --- | --- | ---: | ---: | --- | --- | --- |",
    ]
    for item in payload.get("families", []):
        vivado = item["vivado"]
        match = item.get("match")
        if match:
            structural = match["structural"]
            structure_text = f"{structural.get('rank', '?')}/{structural.get('depth', '?')}"
            match_text = f"endpoint={match['endpoint_match']}, source={match['source_match']}"
        else:
            structure_text = "—"
            match_text = "unmatched"
        lines.append(
            "| `{family}` | {ranks} | {slack:+.3f} ns | {levels} | `{source}` → `{destination}` | {structure} | {match} |".format(
                family=item.get("endpoint_family", ""),
                ranks=", ".join(str(rank) for rank in item.get("vivado_member_ranks", [])),
                slack=float(vivado["slack_ns"]),
                levels=vivado["logic_levels"],
                source=vivado["source"],
                destination=vivado["destination"],
                structure=structure_text,
                match=match_text,
            )
        )
    if not payload.get("families"):
        lines.append("| — | — | — | — | — | — | — |")

    endpoint_only = payload.get("endpoint_only_families", [])
    if endpoint_only:
        lines.extend(["", "## Endpoint-only matches requiring path review", ""])
        for item in endpoint_only:
            match = item["match"]
            lines.append(
                "- `{family}`: Vivado launch `{source}` does not match structural launch `{structural_source}`; only destination family `{destination}` overlaps.".format(
                    family=item.get("endpoint_family", ""),
                    source=item["vivado"]["source"],
                    structural_source=match["structural"].get("start", {}).get("qualified_name", ""),
                    destination=item["vivado"]["destination"],
                )
            )
    unmatched = payload.get("unmatched_families", [])
    if unmatched:
        lines.extend(["", "## Vivado families absent from the structural endpoint catalog", ""])
        for item in unmatched:
            lines.append(
                "- `{family}`: `{source}` → `{destination}`".format(
                    family=item.get("endpoint_family", ""),
                    source=item["vivado"]["source"],
                    destination=item["vivado"]["destination"],
                )
            )
    lines.extend(["", "## Interpretation", ""])
    for limitation in payload.get("limitations", []):
        lines.append(f"- {limitation}")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--structure", type=Path, required=True, help="RTL structure JSON")
    parser.add_argument("--vivado-timing", type=Path, required=True, help="deduplicated Vivado timing-path report")
    parser.add_argument("--output", type=Path, required=True, help="correlation JSON output")
    parser.add_argument("--markdown", type=Path, required=True, help="human-readable Markdown output")
    parser.add_argument("--top", type=int, default=20, help="Vivado deduplicated paths to compare (default: 20)")
    parser.add_argument("--structure-top", default=None, help="override structure JSON top module")
    args = parser.parse_args()
    if args.top < 1:
        parser.error("--top must be positive")
    try:
        structure = read_json(args.structure)
        vivado_paths = parse_vivado_summary(args.vivado_timing)
        payload = correlation_payload(structure, vivado_paths, args.top, args.structure_top)
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    payload["inputs"] = {
        "structure": str(args.structure),
        "vivado_timing": str(args.vivado_timing),
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.markdown.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    args.markdown.write_text(markdown_report(payload, args.structure, args.vivado_timing), encoding="utf-8")
    print(
        "wrote {output}; calibration={calibration}; endpoint-family={endpoint:.1%}; full-path={path:.1%}".format(
            output=args.output,
            calibration=payload["calibration"],
            endpoint=payload["endpoint_family_coverage"],
            path=payload["full_path_coverage"],
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
