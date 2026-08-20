#!/usr/bin/env python3
"""Generate a SoC coverage hierarchy that excludes third-party peripheral IP.

The generated file starts from one concrete SoC instance and removes only the
instances whose module source comes from the external peripheral IP trees.  It
does not exclude ``perip_top.sv`` or any other source under ``rtl/perips``.
Reading the VDB design data makes the output configuration-specific and avoids
hierarchy directives for instances that were not elaborated.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import gzip
import json
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[2]
DEFAULT_RTL_ROOT = ROOT / "deps/hardware-level/src/alkaid/rtl"
EXTERNAL_PERIPHERAL_DIRS = (
    Path("perips/apb_adv_timer"),
    Path("perips/apb_gpio"),
    Path("perips/apb_i2c"),
    Path("perips/apb_spi_master"),
    Path("perips/apb_uart"),
)
MODULE_DECLARATION_RE = re.compile(
    r"^\s*module\s+(?:(?:automatic|static)\s+)?"
    r"(?P<name>[A-Za-z_][A-Za-z0-9_$]*)\b",
    re.MULTILINE,
)


@dataclass(frozen=True)
class Instance:
    """One elaborated Verilog module instance from a VDB design file."""

    instance_id: str
    parent_id: str
    name: str
    module: str
    source: Path | None


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Generate an owned-SoC URG hierarchy from an elaborated VDB."
        )
    )
    parser.add_argument("--vdb", type=Path, required=True)
    parser.add_argument(
        "--top",
        required=True,
        help="exact elaborated SoC instance path to include",
    )
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument(
        "--verdi-output",
        type=Path,
        default=None,
        help="可选的 Verdi 层级文件；只保留 SoC 实例树，不添加模块定义",
    )
    parser.add_argument(
        "--audit-report",
        type=Path,
        default=None,
        help="optional JSON inventory of generated exclusion directives",
    )
    parser.add_argument(
        "--rtl-root",
        type=Path,
        default=DEFAULT_RTL_ROOT,
        help="RTL root used to identify the external peripheral IP directories",
    )
    parser.add_argument(
        "--require-all-owned-modules",
        action="store_true",
        help=(
            "fail when an owned RTL module declaration is not elaborated in "
            "the VDB; intended for the final cross-profile union"
        ),
    )
    return parser.parse_args()


def read_gzip_xml(path: Path) -> ET.Element:
    if not path.is_file():
        raise FileNotFoundError(path)
    with gzip.open(path, "rb") as stream:
        return ET.parse(stream).getroot()


def read_source_paths(path: Path) -> dict[str, Path]:
    root = read_gzip_xml(path)
    result: dict[str, Path] = {}
    for element in root.findall(".//fileinfo"):
        file_id = element.attrib.get("id")
        source_name = element.attrib.get("name")
        if file_id is None or source_name is None:
            continue
        result[file_id] = Path(source_name).resolve()
    if not result:
        raise RuntimeError(f"no source paths found in {path}")
    return result


def definition_source(
    definition: ET.Element, source_paths: dict[str, Path]
) -> Path | None:
    """Return the first source file recorded for an elaborated definition."""

    for location in definition.findall("srclocmult"):
        file_id = location.attrib.get("file_id")
        if file_id is not None and file_id in source_paths:
            return source_paths[file_id]
    return None


def read_instances(vdb: Path) -> dict[str, Instance]:
    database = vdb.resolve()
    design_path = database / "snps/coverage/db/design/verilog.design.xml"
    source_path = database / "snps/coverage/db/auxiliary/verilog.sourceinfo.xml"
    source_paths = read_source_paths(source_path)
    design = read_gzip_xml(design_path)

    instances: dict[str, Instance] = {}
    for definition in design.findall(".//srcdef"):
        if definition.attrib.get("type") != "module":
            continue
        module = definition.attrib.get("name")
        if not module:
            continue
        source = definition_source(definition, source_paths)
        for element in definition.findall("srcinst"):
            instance_id = element.attrib.get("id")
            parent_id = element.attrib.get("pid")
            name = element.attrib.get("name")
            if instance_id is None or parent_id is None or name is None:
                continue
            if instance_id in instances:
                raise RuntimeError(
                    f"duplicate VDB instance id {instance_id} in {design_path}"
                )
            instances[instance_id] = Instance(
                instance_id=instance_id,
                parent_id=parent_id,
                name=name,
                module=module,
                source=source,
            )
    if not instances:
        raise RuntimeError(f"no Verilog module instances found in {design_path}")
    return instances


def instance_path(instance_id: str, instances: dict[str, Instance]) -> str:
    names: list[str] = []
    seen: set[str] = set()
    current_id = instance_id
    while current_id != "-1":
        if current_id in seen:
            raise RuntimeError(f"cycle in VDB instance hierarchy at {current_id}")
        seen.add(current_id)
        current = instances.get(current_id)
        if current is None:
            raise RuntimeError(
                f"VDB instance {instance_id} references missing parent {current_id}"
            )
        names.append(current.name)
        current_id = current.parent_id
    return ".".join(reversed(names))


def is_external_peripheral_source(source: Path | None, rtl_root: Path) -> bool:
    if source is None:
        return False
    try:
        relative = source.resolve().relative_to(rtl_root)
    except ValueError:
        return False
    return any(relative.is_relative_to(directory) for directory in EXTERNAL_PERIPHERAL_DIRS)


def is_owned_rtl_source(source: Path | None, rtl_root: Path) -> bool:
    """Return whether a source belongs to the owned RTL coverage scope."""

    if source is None:
        return False
    try:
        source.resolve().relative_to(rtl_root)
    except ValueError:
        return False
    return not is_external_peripheral_source(source, rtl_root)


def expected_owned_modules(rtl_root: Path) -> dict[str, set[Path]]:
    """Inventory owned module declarations in the checked-in RTL tree.

    VCS sourceinfo records every compiled file, even when a parameter setting
    does not elaborate a definition.  The final raw union must therefore be
    checked against declaration names rather than sourceinfo alone.
    """

    expected: dict[str, set[Path]] = {}
    for source in sorted(rtl_root.rglob("*")):
        if source.suffix not in {".sv", ".v"}:
            continue
        if not source.is_file() or not is_owned_rtl_source(source, rtl_root):
            continue
        for match in MODULE_DECLARATION_RE.finditer(
            source.read_text(errors="replace")
        ):
            expected.setdefault(match.group("name"), set()).add(
                source.resolve()
            )
    if not expected:
        raise RuntimeError(f"no owned module declarations found under {rtl_root}")
    return expected


def elaborated_owned_modules(
    instances: dict[str, Instance], rtl_root: Path
) -> dict[str, set[Path]]:
    """Inventory owned module definitions instantiated in an elaborated VDB."""

    elaborated: dict[str, set[Path]] = {}
    for instance in instances.values():
        if not is_owned_rtl_source(instance.source, rtl_root):
            continue
        assert instance.source is not None
        elaborated.setdefault(instance.module, set()).add(
            instance.source.resolve()
        )
    return elaborated


def missing_owned_modules(
    instances: dict[str, Instance], rtl_root: Path
) -> list[dict[str, object]]:
    """Return checked-in owned module definitions absent from this VDB."""

    expected = expected_owned_modules(rtl_root)
    elaborated = elaborated_owned_modules(instances, rtl_root)
    missing: list[dict[str, object]] = []
    for module_name, source_paths in sorted(expected.items()):
        present_sources = elaborated.get(module_name, set())
        absent_sources = sorted(source_paths - present_sources)
        if absent_sources:
            missing.append(
                {
                    "module": module_name,
                    "source_files": [str(path) for path in absent_sources],
                }
            )
    return missing


def owned_module_names(
    instances: dict[str, Instance], rtl_root: Path
) -> list[str]:
    """Return every owned RTL definition that is available in this VDB.

    ``+tree`` retains the product hierarchy.  ``+module`` adds owned
    definitions that were exercised by a configuration or a module test but
    are not instantiated by the default SoC parameter setting.
    """

    return sorted(
        {
            instance.module
            for instance in instances.values()
            if is_owned_rtl_source(instance.source, rtl_root)
        }
    )


def under_tree(path: str, root: str) -> bool:
    return path == root or path.startswith(root + ".")


def select_exclusion_roots(
    instances: dict[str, Instance], top: str, rtl_root: Path
) -> list[tuple[str, Instance]]:
    paths = {
        instance_id: instance_path(instance_id, instances)
        for instance_id in instances
    }
    if top not in set(paths.values()):
        raise RuntimeError(f"requested SoC top is absent from VDB: {top}")

    candidates = sorted(
        (
            (path, instances[instance_id])
            for instance_id, path in paths.items()
            if under_tree(path, top)
            and is_external_peripheral_source(instances[instance_id].source, rtl_root)
        ),
        key=lambda item: (item[0].count("."), item[0]),
    )

    roots: list[tuple[str, Instance]] = []
    for path, instance in candidates:
        if any(under_tree(path, existing_path) for existing_path, _ in roots):
            continue
        roots.append((path, instance))
    return roots


def write_output(
    path: Path,
    top: str,
    owned_modules: list[str],
    exclusions: list[tuple[str, Instance]],
) -> None:
    lines = [f"+tree {top}"]
    lines.extend(f"+module {module_name}" for module_name in owned_modules)
    lines.extend(f"-tree {instance_path}" for instance_path, _ in exclusions)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("\n".join(lines) + "\n")


def write_verdi_output(
    path: Path,
    top: str,
    exclusions: list[tuple[str, Instance]],
) -> None:
    """写出只用于 Verdi 浏览的 SoC 实例层级文件。"""

    write_output(path, top, [], exclusions)


def write_audit(
    path: Path,
    *,
    vdb: Path,
    top: str,
    rtl_root: Path,
    instances: dict[str, Instance],
    exclusions: list[tuple[str, Instance]],
) -> None:
    expected_modules = expected_owned_modules(rtl_root)
    elaborated_modules = elaborated_owned_modules(instances, rtl_root)
    included_modules = owned_module_names(instances, rtl_root)
    missing_modules = missing_owned_modules(instances, rtl_root)
    payload = {
        "vdb": str(vdb.resolve()),
        "top": top,
        "rtl_root": str(rtl_root.resolve()),
        "external_source_directories": [
            str(directory) for directory in EXTERNAL_PERIPHERAL_DIRS
        ],
        "excluded_instance_count": len(exclusions),
        "excluded_instances": [
            {
                "path": instance_path,
                "module": instance.module,
                "source": str(instance.source) if instance.source else None,
            }
            for instance_path, instance in exclusions
        ],
        "included_owned_module_count": len(included_modules),
        "included_owned_modules": included_modules,
        "owned_module_declaration_count": len(expected_modules),
        "elaborated_owned_module_count": len(elaborated_modules),
        "missing_owned_module_count": len(missing_modules),
        "missing_owned_modules": missing_modules,
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2) + "\n")


def main() -> int:
    args = parse_args()
    vdb = args.vdb.resolve()
    output = args.output.resolve()
    rtl_root = args.rtl_root.resolve()
    instances = read_instances(vdb)
    exclusions = select_exclusion_roots(instances, args.top, rtl_root)
    write_output(
        output,
        args.top,
        owned_module_names(instances, rtl_root),
        exclusions,
    )
    if args.verdi_output is not None:
        write_verdi_output(
            args.verdi_output.resolve(),
            args.top,
            exclusions,
        )
    if args.audit_report is not None:
        write_audit(
            args.audit_report.resolve(),
            vdb=vdb,
            top=args.top,
            rtl_root=rtl_root,
            instances=instances,
            exclusions=exclusions,
        )
    missing_modules = missing_owned_modules(instances, rtl_root)
    if args.require_all_owned_modules and missing_modules:
        names = ", ".join(
            str(record["module"]) for record in missing_modules
        )
        raise RuntimeError(
            "final VDB does not elaborate all owned RTL modules: " + names
        )
    print(
        "PASS: generated owned SoC hierarchy "
        f"{output} ({len(exclusions)} external instance trees excluded)"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ET.ParseError, OSError, RuntimeError, ValueError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        raise SystemExit(1)
