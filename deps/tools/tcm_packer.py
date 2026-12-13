#!/usr/bin/env python3
"""
2-pass greedy TCM auto-packer for Alkaid SoC.

Analyzes section sizes from a GNU ld .map file and/or ELF binary (plus optional
execution profile weights), greedily assigns hot/priority code sections to ITCM
and data/bss/rodata sections to DTCM within configured budgets, and emits a
linker placement fragment (tcm_auto_place.ld) spilling overflow sections to SRAM.
"""

import argparse
import re
import struct
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Optional, Tuple


@dataclass
class SectionItem:
    name: str
    size: int
    kind: str  # 'code', 'rodata', 'data', 'bss'
    obj: str = ""
    weight: float = 0.0
    pinned: Optional[str] = None  # 'itcm', 'dtcm', 'sram', or None


def parse_size(text: str) -> int:
    s = text.strip().upper()
    mult = 1
    if s.endswith("KB"):
        mult = 1024
        s = s[:-2]
    elif s.endswith("K"):
        mult = 1024
        s = s[:-1]
    elif s.endswith("MB"):
        mult = 1024 * 1024
        s = s[:-2]
    elif s.endswith("M"):
        mult = 1024 * 1024
        s = s[:-1]
    return int(s, 0) * mult


def classify_section(name: str) -> Optional[Tuple[str, Optional[str]]]:
    """Return (kind, pinned_region) or None if non-allocatable."""
    if name == ".init" or name.startswith(".init."):
        return ("code", "itcm")
    if name.startswith(".itcm.text"):
        return ("code", "itcm")
    if name.startswith(".itcm.rodata"):
        return ("rodata", "itcm")
    if name.startswith(".sram.text"):
        return ("code", "sram")
    if name.startswith(".sram.rodata"):
        return ("rodata", "sram")
    if name.startswith(".sram.data") or name.startswith(".tohost") or name.startswith(".fromhost"):
        return ("data", "sram")
    if name.startswith(".sram.bss"):
        return ("bss", "sram")
    if name.startswith(".dtcm.data"):
        return ("data", "dtcm")
    if name.startswith(".dtcm.bss"):
        return ("bss", "dtcm")
    if name == ".text" or name.startswith(".text."):
        return ("code", None)
    if name in (".rodata", ".srodata", ".rdata") or name.startswith((".rodata.", ".srodata.")):
        return ("rodata", None)
    if name in (".data", ".sdata") or name.startswith((".data.", ".sdata.")):
        return ("data", None)
    if name in (".bss", ".sbss") or name.startswith((".bss.", ".sbss.")):
        return ("bss", None)
    return None


def parse_map_file(map_path: Path) -> List[SectionItem]:
    items: List[SectionItem] = []
    # Matches standard GNU ld input section lines:
    #  .text.foo   0x08000100   0x48 build/foo.o
    # Or wrapped 2-line entries where section name is alone on line 1.
    single_re = re.compile(
        r"^\s+(\.[A-Za-z0-9_$.+-]+)\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)\s+(\S.*)$"
    )
    name_only_re = re.compile(r"^\s+(\.[A-Za-z0-9_$.+-]+)\s*$")
    cont_re = re.compile(r"^\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)\s+(\S.*)$")

    pending_name: Optional[str] = None
    in_mem_map = False

    with open(map_path, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            if "Linker script and memory map" in line:
                in_mem_map = True
                continue
            if not in_mem_map:
                continue

            m = single_re.match(line)
            if m:
                sec_name, _addr, size_hex, obj = m.groups()
                pending_name = None
                size = int(size_hex, 16)
                if size > 0:
                    cls = classify_section(sec_name)
                    if cls:
                        items.append(SectionItem(sec_name, size, cls[0], obj.strip(), 0.0, cls[1]))
                continue

            if pending_name:
                mc = cont_re.match(line)
                if mc:
                    _addr, size_hex, obj = mc.groups()
                    size = int(size_hex, 16)
                    if size > 0:
                        cls = classify_section(pending_name)
                        if cls:
                            items.append(SectionItem(pending_name, size, cls[0], obj.strip(), 0.0, cls[1]))
                pending_name = None
                continue

            mn = name_only_re.match(line)
            if mn:
                pending_name = mn.group(1)

    return items


def parse_elf_sections(elf_path: Path) -> List[SectionItem]:
    data = elf_path.read_bytes()
    if len(data) < 52 or data[:4] != b"\x7fELF":
        raise ValueError(f"Invalid ELF file: {elf_path}")

    ei_class = data[4]
    sh_entries = []
    if ei_class == 1:  # ELF32
        (e_shoff,) = struct.unpack_from("<I", data, 32)
        e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 46)
        for i in range(e_shnum):
            off = e_shoff + i * e_shentsize
            sh_name, sh_type, sh_flags, sh_addr, sh_offset, sh_size = struct.unpack_from(
                "<IIIIII", data, off
            )
            sh_entries.append((sh_name, sh_flags, sh_offset, sh_size))
    elif ei_class == 2:  # ELF64
        (e_shoff,) = struct.unpack_from("<Q", data, 40)
        e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 58)
        for i in range(e_shnum):
            off = e_shoff + i * e_shentsize
            sh_name, sh_type, sh_flags, sh_addr, sh_offset, sh_size = struct.unpack_from(
                "<IIQQQQ", data, off
            )
            sh_entries.append((sh_name, sh_flags, sh_offset, sh_size))
    else:
        raise ValueError(f"Unsupported ELF class: {ei_class}")

    if e_shstrndx >= len(sh_entries):
        return []
    _, _, strtab_off, strtab_size = sh_entries[e_shstrndx]
    strtab = data[strtab_off : strtab_off + strtab_size]

    items: List[SectionItem] = []
    for sh_name, sh_flags, _sh_offset, sh_size in sh_entries:
        if sh_size == 0 or (sh_flags & 0x2) == 0:  # SHF_ALLOC == 0x2
            continue
        end = strtab.find(b"\x00", sh_name)
        sec_name = strtab[sh_name:end].decode("utf-8", errors="ignore")
        cls = classify_section(sec_name)
        if cls:
            items.append(SectionItem(sec_name, sh_size, cls[0], "", 0.0, cls[1]))
    return items


def load_profile_weights(profile_path: Optional[Path]) -> Dict[str, float]:
    weights: Dict[str, float] = {}
    if not profile_path or not profile_path.is_file():
        return weights
    with open(profile_path, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split()
            if len(parts) >= 2:
                try:
                    weights[parts[0]] = float(parts[1])
                except ValueError:
                    pass
    return weights


def dedup_and_weight(items: List[SectionItem], weights: Dict[str, float]) -> List[SectionItem]:
    merged: Dict[str, SectionItem] = {}
    for it in items:
        if it.name in merged:
            merged[it.name].size += it.size
        else:
            merged[it.name] = SectionItem(it.name, it.size, it.kind, it.obj, 0.0, it.pinned)

    for name, it in merged.items():
        # Match either full section name or stripped function/object suffix (e.g. .text.foo -> foo)
        short = name.split(".", 2)[-1] if name.count(".") >= 2 else name
        w = weights.get(name, weights.get(short, 0.0))
        if w == 0.0:
            # Default heuristic: startup/hot/small functions get higher density priority
            if name.startswith((".init", ".text.startup", ".itcm.", ".dtcm.")):
                w = 1e9
            elif name.startswith((".sdata", ".sbss", ".srodata")):
                w = 1e6
            else:
                w = 1.0
        it.weight = w
    return list(merged.values())


def greedy_pack(
    items: List[SectionItem],
    itcm_budget: int,
    dtcm_budget: int,
    stack_reserve: int,
) -> Tuple[Dict[str, List[SectionItem]], Dict[str, int]]:
    placed: Dict[str, List[SectionItem]] = {
        "itcm_code": [],
        "itcm_rodata": [],
        "dtcm_data": [],
        "dtcm_bss": [],
        "sram_code": [],
        "sram_rodata": [],
        "sram_data": [],
        "sram_bss": [],
    }
    used = {"itcm": 0, "dtcm": stack_reserve, "sram": 0}
    dtcm_avail = max(0, dtcm_budget - stack_reserve)

    # Pass 1: Pinned sections
    unpinned_code: List[SectionItem] = []
    unpinned_data: List[SectionItem] = []

    for it in items:
        aligned = (it.size + 7) & ~7
        if it.pinned == "itcm":
            key = "itcm_code" if it.kind == "code" else "itcm_rodata"
            placed[key].append(it)
            used["itcm"] += aligned
        elif it.pinned == "dtcm":
            key = "dtcm_bss" if it.kind == "bss" else "dtcm_data"
            placed[key].append(it)
            used["dtcm"] += aligned
        elif it.pinned == "sram":
            placed[f"sram_{it.kind}"].append(it)
            used["sram"] += aligned
        else:
            if it.kind == "code":
                unpinned_code.append(it)
            else:
                unpinned_data.append(it)

    # Pass 2: Greedy value-density packing (highest weight/byte first, tie-break smaller size)
    unpinned_code.sort(key=lambda x: (-x.weight / max(1, x.size), x.size, x.name))
    for it in unpinned_code:
        aligned = (it.size + 7) & ~7
        if used["itcm"] + aligned <= itcm_budget:
            placed["itcm_code"].append(it)
            used["itcm"] += aligned
        else:
            placed["sram_code"].append(it)
            used["sram"] += aligned

    unpinned_data.sort(key=lambda x: (-x.weight / max(1, x.size), x.size, x.name))
    for it in unpinned_data:
        aligned = (it.size + 7) & ~7
        if (used["dtcm"] - stack_reserve) + aligned <= dtcm_avail:
            key = "dtcm_bss" if it.kind == "bss" else "dtcm_data"
            placed[key].append(it)
            used["dtcm"] += aligned
        else:
            placed[f"sram_{it.kind}"].append(it)
            used["sram"] += aligned

    return placed, used


def emit_linker_fragment(
    out_path: Path,
    placed: Dict[str, List[SectionItem]],
    used: Dict[str, int],
    itcm_budget: int,
    dtcm_budget: int,
    stack_reserve: int,
) -> None:
    lines: List[str] = [
        "/* Auto-generated by deps/tools/tcm_packer.py (2-pass greedy TCM placement) */",
        f"/* ITCM budget: {itcm_budget} B, estimated used: {used['itcm']} B */",
        f"/* DTCM budget: {dtcm_budget} B (stack reserve: {stack_reserve} B), estimated used: {used['dtcm']} B */",
        f"/* SRAM overflow estimated used: {used['sram']} B */",
        "",
        "SECTIONS",
        "{",
    ]

    def emit_sec(sec_name: str, entries: List[SectionItem], region: str, noload: bool = False) -> None:
        if not entries:
            return
        attr = " (NOLOAD)" if noload else ""
        lines.append(f"  {sec_name}{attr} :")
        lines.append("  {")
        lines.append("    . = ALIGN(8);")
        for it in entries:
            lines.append(f"    *({it.name}) /* {it.size} B */")
        lines.append("    . = ALIGN(8);")
        if noload:
            lines.append(f"  }} >{region}")
        else:
            lines.append(f"  }} >{region} AT>{region}")
        lines.append("")

    emit_sec(".tcm_auto.itcm.text", placed["itcm_code"], "itcm")
    emit_sec(".tcm_auto.itcm.rodata", placed["itcm_rodata"], "itcm")
    emit_sec(".tcm_auto.dtcm.data", placed["dtcm_data"], "dtcm")
    emit_sec(".tcm_auto.dtcm.bss", placed["dtcm_bss"], "dtcm", noload=True)
    emit_sec(".tcm_auto.sram.text", placed["sram_code"], "sram")
    emit_sec(".tcm_auto.sram.rodata", placed["sram_rodata"], "sram")
    emit_sec(".tcm_auto.sram.data", placed["sram_data"], "sram")
    emit_sec(".tcm_auto.sram.bss", placed["sram_bss"], "sram", noload=True)

    lines.append("}")
    lines.append("")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines), encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="2-pass greedy TCM auto-packer generating tcm_auto_place.ld"
    )
    parser.add_argument("--itcm-budget", default="32K", help="ITCM budget (default: 32K)")
    parser.add_argument("--dtcm-budget", default="16K", help="DTCM budget (default: 16K)")
    parser.add_argument("--stack-reserve", default="4K", help="DTCM stack reserve (default: 4K)")
    parser.add_argument("--map", dest="map_file", help="GNU ld .map file from pass-1 link")
    parser.add_argument("--elf", dest="elf_file", help="ELF file from pass-1 link")
    parser.add_argument("--profile", dest="profile_file", help="Optional hot-section weight file")
    parser.add_argument("-o", "--output", default="tcm_auto_place.ld", help="Output LD fragment path")
    args = parser.parse_args()

    if not args.map_file and not args.elf_file:
        print("Error: Provide --map and/or --elf input", file=sys.stderr)
        return 1

    itcm_budget = parse_size(args.itcm_budget)
    dtcm_budget = parse_size(args.dtcm_budget)
    stack_reserve = parse_size(args.stack_reserve)

    items: List[SectionItem] = []
    if args.map_file:
        items.extend(parse_map_file(Path(args.map_file)))
    if args.elf_file and not items:
        items.extend(parse_elf_sections(Path(args.elf_file)))

    weights = load_profile_weights(Path(args.profile_file) if args.profile_file else None)
    merged = dedup_and_weight(items, weights)
    placed, used = greedy_pack(merged, itcm_budget, dtcm_budget, stack_reserve)

    out_path = Path(args.output)
    emit_linker_fragment(out_path, placed, used, itcm_budget, dtcm_budget, stack_reserve)

    print(f"Generated {out_path}:")
    print(f"  ITCM: {used['itcm']} / {itcm_budget} bytes ({len(placed['itcm_code']) + len(placed['itcm_rodata'])} sections)")
    print(f"  DTCM: {used['dtcm']} / {dtcm_budget} bytes incl. {stack_reserve}B stack ({len(placed['dtcm_data']) + len(placed['dtcm_bss'])} sections)")
    print(f"  SRAM: {used['sram']} bytes overflow ({sum(len(placed[k]) for k in ('sram_code', 'sram_rodata', 'sram_data', 'sram_bss'))} sections)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
