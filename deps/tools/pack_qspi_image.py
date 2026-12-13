#!/usr/bin/env python3
"""
Pack a RISC-V ELF executable's PT_LOAD segments into an Alkaid "ALKB" QSPI Flash image.

Image layout (little-endian, 32-byte aligned payloads):
  Offset 0x00 (32 bytes): Header
    [0x00] uint32 magic      = 0x414C4B42 ("ALKB")
    [0x04] uint32 version    = 1
    [0x08] uint32 entry_pc   = ELF entry point
    [0x0C] uint32 seg_count  = number of PT_LOAD segments with p_filesz > 0
    [0x10] uint32 crc32      = IEEE CRC32 over descriptors + padded payloads
    [0x14] uint32 reserved[3]= 0, 0, 0
  Offset 0x20 (16 * seg_count bytes): Segment descriptors
    [+0x0] uint32 flash_off  = byte offset in Flash image (32-byte aligned)
    [+0x4] uint32 dst_addr   = destination physical/load address (p_paddr or p_vaddr)
    [+0x8] uint32 load_size  = exact byte count to copy (p_filesz)
    [+0xC] uint32 flags      = ELF p_flags
  Payloads follow starting at align_up(0x20 + 16 * seg_count, 32), each 32-byte aligned.
"""

import argparse
import struct
import sys
import zlib
from pathlib import Path
from typing import List, Tuple

ALKB_MAGIC = 0x414C4B42
ALKB_VERSION = 1
PT_LOAD = 1
ALIGN_BYTES = 32


def align_up(val: int, align: int = ALIGN_BYTES) -> int:
    return (val + align - 1) & ~(align - 1)


def parse_elf_load_segments(elf_bytes: bytes) -> Tuple[int, List[Tuple[int, int, bytes]]]:
    """Parse ELF32 or ELF64 little-endian PT_LOAD segments.

    Returns (entry_pc, [(dst_addr, flags, payload_bytes), ...]).
    """
    if len(elf_bytes) < 52 or elf_bytes[:4] != b"\x7fELF":
        raise ValueError("Input file is not a valid ELF binary")

    ei_class = elf_bytes[4]
    ei_data = elf_bytes[5]
    if ei_data != 1:
        raise ValueError(f"Only little-endian ELF is supported (EI_DATA={ei_data})")

    segments: List[Tuple[int, int, bytes]] = []

    if ei_class == 1:  # ELF32
        e_entry, e_phoff = struct.unpack_from("<II", elf_bytes, 24)
        e_phentsize, e_phnum = struct.unpack_from("<HH", elf_bytes, 42)
        for i in range(e_phnum):
            off = e_phoff + i * e_phentsize
            p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, p_flags, _p_align = (
                struct.unpack_from("<IIIIIIII", elf_bytes, off)
            )
            if p_type == PT_LOAD and p_filesz > 0:
                dst_addr = p_paddr if p_paddr != 0 else p_vaddr
                payload = elf_bytes[p_offset : p_offset + p_filesz]
                if len(payload) != p_filesz:
                    raise ValueError(f"Truncated ELF segment {i}")
                segments.append((dst_addr & 0xFFFFFFFF, p_flags, payload))
    elif ei_class == 2:  # ELF64
        e_entry, e_phoff = struct.unpack_from("<QQ", elf_bytes, 24)
        e_phentsize, e_phnum = struct.unpack_from("<HH", elf_bytes, 54)
        for i in range(e_phnum):
            off = e_phoff + i * e_phentsize
            p_type, p_flags, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz, _p_align = (
                struct.unpack_from("<IIQQQQQQ", elf_bytes, off)
            )
            if p_type == PT_LOAD and p_filesz > 0:
                dst_addr = p_paddr if p_paddr != 0 else p_vaddr
                payload = elf_bytes[p_offset : p_offset + p_filesz]
                if len(payload) != p_filesz:
                    raise ValueError(f"Truncated ELF segment {i}")
                segments.append((dst_addr & 0xFFFFFFFF, p_flags, payload))
    else:
        raise ValueError(f"Unsupported ELF class: {ei_class}")

    return e_entry & 0xFFFFFFFF, segments


def build_alkb_image(entry_pc: int, segments: List[Tuple[int, int, bytes]]) -> Tuple[bytes, int, List[Tuple[int, int, int, int]]]:
    seg_count = len(segments)
    desc_end = 0x20 + 16 * seg_count
    cur_off = align_up(desc_end, ALIGN_BYTES)

    descriptors = bytearray()
    payload_blob = bytearray(cur_off - desc_end)  # zero padding between descriptors and first payload
    meta: List[Tuple[int, int, int, int]] = []

    for dst_addr, flags, payload in segments:
        flash_off = cur_off
        load_size = len(payload)
        descriptors.extend(struct.pack("<IIII", flash_off, dst_addr, load_size, flags))
        meta.append((flash_off, dst_addr, load_size, flags))

        padded_size = align_up(load_size, ALIGN_BYTES)
        payload_blob.extend(payload)
        payload_blob.extend(b"\x00" * (padded_size - load_size))
        cur_off += padded_size

    body = bytes(descriptors) + bytes(payload_blob)
    crc = zlib.crc32(body) & 0xFFFFFFFF

    header = struct.pack(
        "<IIIIIIII",
        ALKB_MAGIC,
        ALKB_VERSION,
        entry_pc,
        seg_count,
        crc,
        0,
        0,
        0,
    )
    image = header + body
    return image, crc, meta


def write_byte_hex(image: bytes, hex_path: Path) -> None:
    with open(hex_path, "w", encoding="utf-8") as f:
        for b in image:
            f.write(f"{b:02x}\n")


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Pack ELF PT_LOAD segments into an ALKB QSPI Flash image (.bin + .hex)"
    )
    parser.add_argument("elf_file", help="Input RISC-V ELF file")
    parser.add_argument("-o", "--output", help="Output .bin path (default: <elf_stem>_qspi.bin)")
    parser.add_argument("--hex", help="Output byte-per-line .hex path for $readmemh (default: alongside .bin)")
    args = parser.parse_args()

    elf_path = Path(args.elf_file)
    if not elf_path.is_file():
        print(f"Error: ELF file not found: {elf_path}", file=sys.stderr)
        return 1

    if args.output:
        bin_path = Path(args.output)
    else:
        bin_path = elf_path.with_name(f"{elf_path.stem}_qspi.bin")

    if args.hex:
        hex_path = Path(args.hex)
    else:
        hex_path = bin_path.with_suffix(".hex")

    entry_pc, segments = parse_elf_load_segments(elf_path.read_bytes())
    image, crc, meta = build_alkb_image(entry_pc, segments)

    bin_path.parent.mkdir(parents=True, exist_ok=True)
    hex_path.parent.mkdir(parents=True, exist_ok=True)
    bin_path.write_bytes(image)
    write_byte_hex(image, hex_path)

    print(f"Packed ALKB QSPI image from {elf_path}:")
    print(f"  Entry PC  : 0x{entry_pc:08x}")
    print(f"  Segments  : {len(meta)}")
    print(f"  CRC32     : 0x{crc:08x}")
    print(f"  Image size: {len(image)} bytes")
    for idx, (flash_off, dst_addr, load_size, flags) in enumerate(meta):
        print(f"    [{idx}] flash=0x{flash_off:06x} -> dst=0x{dst_addr:08x} size={load_size} flags=0x{flags:x}")
    print(f"  BIN output: {bin_path}")
    print(f"  HEX output: {hex_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
