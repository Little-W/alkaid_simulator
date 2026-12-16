#!/usr/bin/env python3
"""
RISCV-DV-Style Random RV64IMAC Instruction Stream Generator & Golden Reference Simulator
for Alkaid P8 Core Verification (verif/p8_tb/dv/).

Profiles (modeled on Google RISCV-DV):
  - riscv_arithmetic_basic_test : Dense RAW/WAW/WAR chains (ALU, ALU-W, MUL/DIV/REM, RVC)
  - riscv_rand_instr_test       : Mixed ALU + Load/Store aliasing + MUL/DIV + branches/loops + RVC
  - riscv_load_store_hazard_test: Heavy STLF + partial-overlap + 4-bank conflict + loop stress

For each seed, this script:
  1. Generates a deterministic RV64IMAC assembly program (.S) using a PRNG seeded by --seed.
  2. Executes the exact program in the built-in RV64IMAC architectural golden simulator.
  3. Computes the exact golden values of all 31 GPRs (x1..x31) and the IEEE CRC32 over
     all 31 GPRs + the 512-byte scratch RAM region (0x8010_0000 .. 0x8010_01FF).
  4. Emits a self-checking epilogue in the .S file that:
       - Spills x1..x31 without clobbering any register
       - Checks each GPR against the golden table (fails with (reg_idx << 1) | 1)
       - Computes IEEE CRC32 over x1..x31 + 512B scratch RAM (fails with (0x40 << 1) | 1)
       - Prints PASS message over UART and writes 1 to tohost (0x1000_0008).
"""

import argparse
import os
import random
import struct
import zlib
from dataclasses import dataclass
from typing import List, Tuple, Optional

MASK64 = 0xFFFFFFFFFFFFFFFF
MASK32 = 0xFFFFFFFF
SCRATCH_BASE = 0x80100000
SCRATCH_SIZE = 512  # 64 doublewords: 0x8010_0000 .. 0x8010_01FF

# Base pointer registers kept constant during random body so all memory ops stay in-bounds:
#   x2 (sp) = SCRATCH_BASE (for 32-bit loads/stores)
#   x8 (s0) = SCRATCH_BASE (for RVC c.ld/c.sd/c.lw/c.sw)
BASE_REG_32 = 2
BASE_REG_RVC = 8
RESERVED_REGS = {0, BASE_REG_32, BASE_REG_RVC}

# Writable registers
WRITABLE_REGS = [r for r in range(1, 32) if r not in RESERVED_REGS]
RVC_WRITABLE_REGS = [r for r in range(8, 16) if r not in RESERVED_REGS]  # x9..x15

PROFILES = [
    "riscv_rand_instr_test",
    "riscv_arithmetic_basic_test",
    "riscv_load_store_hazard_test",
]


def u64(x: int) -> int:
    return x & MASK64


def s64(x: int) -> int:
    x &= MASK64
    return x - (1 << 64) if (x & (1 << 63)) else x


def u32(x: int) -> int:
    return x & MASK32


def s32(x: int) -> int:
    x &= MASK32
    return x - (1 << 32) if (x & (1 << 31)) else x


def sext32(x: int) -> int:
    return u64(s32(x))


def sext16(x: int) -> int:
    x &= 0xFFFF
    return u64(x - 0x10000 if (x & 0x8000) else x)


def sext8(x: int) -> int:
    x &= 0xFF
    return u64(x - 0x100 if (x & 0x80) else x)


def div_trunc_signed(a: int, b: int, bits: int) -> Tuple[int, int]:
    """Exact RISC-V signed division/remainder (truncation toward zero + edge cases)."""
    min_val = -(1 << (bits - 1))
    mask = (1 << bits) - 1
    if b == 0:
        return (-1, a)
    if a == min_val and b == -1:
        return (min_val, 0)
    # Truncation toward zero
    sign_q = -1 if ((a < 0) ^ (b < 0)) else 1
    q = sign_q * (abs(a) // abs(b))
    r = a - q * b
    return (q & mask, r & mask)


def div_unsigned(a: int, b: int, bits: int) -> Tuple[int, int]:
    """Exact RISC-V unsigned division/remainder."""
    mask = (1 << bits) - 1
    a &= mask
    b &= mask
    if b == 0:
        return (mask, a)
    return ((a // b) & mask, (a % b) & mask)


@dataclass
class Insn:
    op: str
    rd: int = 0
    rs1: int = 0
    rs2: int = 0
    imm: int = 0
    target: Optional[str] = None
    label: Optional[str] = None
    is_rvc: bool = False

    def to_asm(self) -> str:
        if self.op == "LABEL":
            return f"{self.label}:"
        if self.op in ("add", "sub", "xor", "or", "and", "slt", "sltu", "sll", "srl", "sra",
                       "addw", "subw", "sllw", "srlw", "sraw",
                       "mul", "mulh", "mulhsu", "mulhu", "mulw",
                       "div", "divu", "rem", "remu", "divw", "divuw", "remw", "remuw"):
            return f"    {self.op:<8s} x{self.rd}, x{self.rs1}, x{self.rs2}"
        if self.op in ("addi", "xori", "ori", "andi", "slti", "sltiu",
                       "slli", "srli", "srai", "addiw", "slliw", "srliw", "sraiw"):
            return f"    {self.op:<8s} x{self.rd}, x{self.rs1}, {self.imm}"
        if self.op == "lui":
            return f"    lui      x{self.rd}, {self.imm}"
        if self.op in ("lb", "lbu", "lh", "lhu", "lw", "lwu", "ld"):
            return f"    {self.op:<8s} x{self.rd}, {self.imm}(x{self.rs1})"
        if self.op in ("sb", "sh", "sw", "sd"):
            return f"    {self.op:<8s} x{self.rs2}, {self.imm}(x{self.rs1})"
        if self.op in ("beq", "bne", "blt", "bge", "bltu", "bgeu"):
            return f"    {self.op:<8s} x{self.rs1}, x{self.rs2}, {self.target}"
        if self.op == "jal_skip":
            return f"    jal      x0, {self.target}"
        # RVC instructions
        if self.op in ("c.addi", "c.addiw", "c.li", "c.slli", "c.srli", "c.srai", "c.andi"):
            return f"    {self.op:<8s} x{self.rd}, {self.imm}"
        if self.op in ("c.add", "c.sub", "c.xor", "c.or", "c.and", "c.mv", "c.addw", "c.subw"):
            return f"    {self.op:<8s} x{self.rd}, x{self.rs2}"
        if self.op in ("c.ld", "c.lw"):
            return f"    {self.op:<8s} x{self.rd}, {self.imm}(x{self.rs1})"
        if self.op in ("c.sd", "c.sw"):
            return f"    {self.op:<8s} x{self.rs2}, {self.imm}(x{self.rs1})"
        if self.op in ("c.beqz", "c.bnez"):
            return f"    {self.op:<8s} x{self.rs1}, {self.target}"
        if self.op == "c.j":
            return f"    c.j      {self.target}"
        raise ValueError(f"Unknown op: {self.op}")


class RV64IMACGoldenSim:
    """Exact architectural RV64IMAC simulator for generated instruction streams."""

    def __init__(self, init_regs: List[int], init_mem: bytearray):
        assert len(init_regs) == 32
        assert len(init_mem) == SCRATCH_SIZE
        self.x = [u64(v) for v in init_regs]
        self.x[0] = 0
        self.mem = bytearray(init_mem)
        self.dyn_insns = 0

    def _read_mem(self, addr: int, size: int) -> int:
        off = addr - SCRATCH_BASE
        assert 0 <= off and off + size <= SCRATCH_SIZE, f"OOB load addr=0x{addr:x} size={size}"
        assert (off % size) == 0, f"Misaligned load off={off} size={size}"
        return int.from_bytes(self.mem[off:off + size], "little", signed=False)

    def _write_mem(self, addr: int, size: int, val: int) -> None:
        off = addr - SCRATCH_BASE
        assert 0 <= off and off + size <= SCRATCH_SIZE, f"OOB store addr=0x{addr:x} size={size}"
        assert (off % size) == 0, f"Misaligned store off={off} size={size}"
        self.mem[off:off + size] = (val & ((1 << (8 * size)) - 1)).to_bytes(size, "little")

    def run(self, insns: List[Insn], max_steps: int = 200000) -> int:
        label_map = {}
        for idx, ins in enumerate(insns):
            if ins.op == "LABEL":
                label_map[ins.label] = idx

        pc = 0
        n = len(insns)
        while pc < n:
            ins = insns[pc]
            if ins.op == "LABEL":
                pc += 1
                continue

            self.dyn_insns += 1
            if self.dyn_insns > max_steps:
                raise RuntimeError("Golden simulator exceeded max_steps (possible infinite loop)")

            op = ins.op
            rd, rs1, rs2, imm = ins.rd, ins.rs1, ins.rs2, ins.imm
            v1 = self.x[rs1]
            v2 = self.x[rs2]
            next_pc = pc + 1
            res = None

            # --- 64-bit ALU R-type ---
            if op == "add" or op == "c.add":
                res = u64(v1 + v2)
            elif op == "sub" or op == "c.sub":
                res = u64(v1 - v2)
            elif op == "xor" or op == "c.xor":
                res = u64(v1 ^ v2)
            elif op == "or" or op == "c.or":
                res = u64(v1 | v2)
            elif op == "and" or op == "c.and":
                res = u64(v1 & v2)
            elif op == "slt":
                res = 1 if s64(v1) < s64(v2) else 0
            elif op == "sltu":
                res = 1 if v1 < v2 else 0
            elif op == "sll":
                res = u64(v1 << (v2 & 0x3F))
            elif op == "srl":
                res = u64(v1 >> (v2 & 0x3F))
            elif op == "sra":
                res = u64(s64(v1) >> (v2 & 0x3F))
            # --- 64-bit ALU I-type ---
            elif op == "addi" or op == "c.addi":
                res = u64(v1 + imm)
            elif op == "xori":
                res = u64(v1 ^ u64(imm))
            elif op == "ori":
                res = u64(v1 | u64(imm))
            elif op == "andi" or op == "c.andi":
                res = u64(v1 & u64(imm))
            elif op == "slti":
                res = 1 if s64(v1) < imm else 0
            elif op == "sltiu":
                res = 1 if v1 < u64(imm) else 0
            elif op == "slli" or op == "c.slli":
                res = u64(v1 << (imm & 0x3F))
            elif op == "srli" or op == "c.srli":
                res = u64(v1 >> (imm & 0x3F))
            elif op == "srai" or op == "c.srai":
                res = u64(s64(v1) >> (imm & 0x3F))
            elif op == "lui":
                res = sext32(imm << 12)
            elif op == "c.li":
                res = u64(imm)
            elif op == "c.mv":
                res = v2
            # --- 32-bit ALU-W ---
            elif op == "addw" or op == "c.addw":
                res = sext32(u32(v1) + u32(v2))
            elif op == "subw" or op == "c.subw":
                res = sext32(u32(v1) - u32(v2))
            elif op == "sllw":
                res = sext32(u32(v1) << (v2 & 0x1F))
            elif op == "srlw":
                res = sext32(u32(v1) >> (v2 & 0x1F))
            elif op == "sraw":
                res = sext32(s32(v1) >> (v2 & 0x1F))
            elif op == "addiw" or op == "c.addiw":
                res = sext32(u32(v1) + imm)
            elif op == "slliw":
                res = sext32(u32(v1) << (imm & 0x1F))
            elif op == "srliw":
                res = sext32(u32(v1) >> (imm & 0x1F))
            elif op == "sraiw":
                res = sext32(s32(v1) >> (imm & 0x1F))
            # --- RV64M ---
            elif op == "mul":
                res = u64(s64(v1) * s64(v2))
            elif op == "mulh":
                res = u64((s64(v1) * s64(v2)) >> 64)
            elif op == "mulhsu":
                res = u64((s64(v1) * v2) >> 64)
            elif op == "mulhu":
                res = u64((v1 * v2) >> 64)
            elif op == "mulw":
                res = sext32(s32(v1) * s32(v2))
            elif op == "div":
                q, _ = div_trunc_signed(s64(v1), s64(v2), 64)
                res = u64(q)
            elif op == "rem":
                _, r = div_trunc_signed(s64(v1), s64(v2), 64)
                res = u64(r)
            elif op == "divu":
                q, _ = div_unsigned(v1, v2, 64)
                res = u64(q)
            elif op == "remu":
                _, r = div_unsigned(v1, v2, 64)
                res = u64(r)
            elif op == "divw":
                q, _ = div_trunc_signed(s32(v1), s32(v2), 32)
                res = sext32(q)
            elif op == "remw":
                _, r = div_trunc_signed(s32(v1), s32(v2), 32)
                res = sext32(r)
            elif op == "divuw":
                q, _ = div_unsigned(u32(v1), u32(v2), 32)
                res = sext32(q)
            elif op == "remuw":
                _, r = div_unsigned(u32(v1), u32(v2), 32)
                res = sext32(r)
            # --- Loads ---
            elif op == "lb":
                res = sext8(self._read_mem(u64(v1 + imm), 1))
            elif op == "lbu":
                res = u64(self._read_mem(u64(v1 + imm), 1))
            elif op == "lh":
                res = sext16(self._read_mem(u64(v1 + imm), 2))
            elif op == "lhu":
                res = u64(self._read_mem(u64(v1 + imm), 2))
            elif op == "lw" or op == "c.lw":
                res = sext32(self._read_mem(u64(v1 + imm), 4))
            elif op == "lwu":
                res = u64(self._read_mem(u64(v1 + imm), 4))
            elif op == "ld" or op == "c.ld":
                res = u64(self._read_mem(u64(v1 + imm), 8))
            # --- Stores ---
            elif op == "sb":
                self._write_mem(u64(v1 + imm), 1, v2)
            elif op == "sh":
                self._write_mem(u64(v1 + imm), 2, v2)
            elif op == "sw" or op == "c.sw":
                self._write_mem(u64(v1 + imm), 4, v2)
            elif op == "sd" or op == "c.sd":
                self._write_mem(u64(v1 + imm), 8, v2)
            # --- Branches & Jumps ---
            elif op == "beq":
                if v1 == v2:
                    next_pc = label_map[ins.target]
            elif op == "bne":
                if v1 != v2:
                    next_pc = label_map[ins.target]
            elif op == "blt":
                if s64(v1) < s64(v2):
                    next_pc = label_map[ins.target]
            elif op == "bge":
                if s64(v1) >= s64(v2):
                    next_pc = label_map[ins.target]
            elif op == "bltu":
                if v1 < v2:
                    next_pc = label_map[ins.target]
            elif op == "bgeu":
                if v1 >= v2:
                    next_pc = label_map[ins.target]
            elif op == "c.beqz":
                if v1 == 0:
                    next_pc = label_map[ins.target]
            elif op == "c.bnez":
                if v1 != 0:
                    next_pc = label_map[ins.target]
            elif op == "jal_skip" or op == "c.j":
                next_pc = label_map[ins.target]
            else:
                raise ValueError(f"Unhandled instruction in golden sim: {ins}")

            if res is not None and rd != 0:
                self.x[rd] = u64(res)

            pc = next_pc

        return self.dyn_insns


class RiscvDvGenerator:
    """RISCV-DV-style random RV64IMAC instruction stream generator."""

    def __init__(self, seed: int, profile: str):
        self.seed = seed
        self.profile = profile
        self.rng = random.Random(seed * 0x9E3779B9 + hash(profile) & 0xFFFFFFFF)
        self.label_counter = 0

    def new_label(self, prefix: str = "L") -> str:
        self.label_counter += 1
        return f"{prefix}_{self.seed}_{self.label_counter}"

    def _pick_reg(self, pool: List[int], hot_pool: Optional[List[int]] = None, hot_prob: float = 0.6) -> int:
        if hot_pool and self.rng.random() < hot_prob:
            return self.rng.choice(hot_pool)
        return self.rng.choice(pool)

    def _gen_alu_insn(self, writable: List[int], hot: List[int], allow_rvc: bool = True) -> Insn:
        rvc_w = [r for r in RVC_WRITABLE_REGS if r in writable]
        if allow_rvc and rvc_w and self.rng.random() < 0.28:
            kind = self.rng.choice(["c.addi", "c.addiw", "c.li", "c.add", "c.sub", "c.xor",
                                    "c.or", "c.and", "c.slli", "c.srli", "c.srai", "c.andi",
                                    "c.mv", "c.addw", "c.subw"])
            if kind in ("c.addi", "c.addiw"):
                rd = self._pick_reg(writable, hot)
                imm = self.rng.choice([i for i in range(-32, 32) if i != 0])
                return Insn(kind, rd=rd, rs1=rd, imm=imm, is_rvc=True)
            if kind == "c.li":
                rd = self._pick_reg(writable, hot)
                imm = self.rng.randint(-32, 31)
                return Insn(kind, rd=rd, imm=imm, is_rvc=True)
            if kind == "c.slli":
                rd = self._pick_reg(writable, hot)
                imm = self.rng.randint(1, 63)
                return Insn(kind, rd=rd, rs1=rd, imm=imm, is_rvc=True)
            if kind in ("c.add", "c.mv"):
                rd = self._pick_reg(writable, hot)
                rs2 = self._pick_reg(writable, hot)
                return Insn(kind, rd=rd, rs1=rd, rs2=rs2, is_rvc=True)
            if kind in ("c.sub", "c.xor", "c.or", "c.and", "c.addw", "c.subw"):
                rd = self.rng.choice(rvc_w)
                rs2 = self.rng.choice(rvc_w)
                return Insn(kind, rd=rd, rs1=rd, rs2=rs2, is_rvc=True)
            if kind in ("c.srli", "c.srai"):
                rd = self.rng.choice(rvc_w)
                imm = self.rng.randint(1, 63)
                return Insn(kind, rd=rd, rs1=rd, imm=imm, is_rvc=True)
            if kind == "c.andi":
                rd = self.rng.choice(rvc_w)
                imm = self.rng.randint(-32, 31)
                return Insn(kind, rd=rd, rs1=rd, imm=imm, is_rvc=True)

        cat = self.rng.random()
        if cat < 0.45:
            op = self.rng.choice(["add", "sub", "xor", "or", "and", "slt", "sltu", "sll", "srl", "sra"])
            rd = self._pick_reg(writable, hot)
            rs1 = self._pick_reg(writable, hot)
            rs2 = self._pick_reg(writable, hot)
            return Insn(op, rd=rd, rs1=rs1, rs2=rs2)
        elif cat < 0.72:
            op = self.rng.choice(["addi", "xori", "ori", "andi", "slti", "sltiu", "slli", "srli", "srai"])
            rd = self._pick_reg(writable, hot)
            rs1 = self._pick_reg(writable, hot)
            if op in ("slli", "srli", "srai"):
                imm = self.rng.randint(0, 63)
            else:
                imm = self.rng.randint(-2048, 2047)
            return Insn(op, rd=rd, rs1=rs1, imm=imm)
        elif cat < 0.96:
            op = self.rng.choice(["addw", "subw", "sllw", "srlw", "sraw", "addiw", "slliw", "srliw", "sraiw"])
            rd = self._pick_reg(writable, hot)
            rs1 = self._pick_reg(writable, hot)
            if op in ("addw", "subw", "sllw", "srlw", "sraw"):
                rs2 = self._pick_reg(writable, hot)
                return Insn(op, rd=rd, rs1=rs1, rs2=rs2)
            elif op == "addiw":
                imm = self.rng.randint(-2048, 2047)
                return Insn(op, rd=rd, rs1=rs1, imm=imm)
            else:
                imm = self.rng.randint(0, 31)
                return Insn(op, rd=rd, rs1=rs1, imm=imm)
        else:
            rd = self._pick_reg(writable, hot)
            imm = self.rng.randint(0, 0xFFFFF)
            return Insn("lui", rd=rd, imm=imm)

    def _gen_muldiv_insn(self, writable: List[int], hot: List[int]) -> Insn:
        if self.rng.random() < 0.65:
            op = self.rng.choice(["mul", "mulh", "mulhsu", "mulhu", "mulw"])
        else:
            op = self.rng.choice(["div", "divu", "rem", "remu", "divw", "divuw", "remw", "remuw"])
        rd = self._pick_reg(writable, hot)
        rs1 = self._pick_reg(writable, hot)
        # Occasionally divide by x0 to stress div-by-zero edge case
        if op.startswith(("div", "rem")) and self.rng.random() < 0.08:
            rs2 = 0
        else:
            rs2 = self._pick_reg(writable, hot)
        return Insn(op, rd=rd, rs1=rs1, rs2=rs2)

    def _gen_mem_insn(self, writable: List[int], hot: List[int], mode: str = "mixed") -> Insn:
        """Generate naturally-aligned load/store inside [0, SCRATCH_SIZE)."""
        rvc_w = [r for r in RVC_WRITABLE_REGS if r in writable]
        is_store = self.rng.random() < 0.45

        if mode == "bank0":
            # 4-bank conflict storm: offsets 0, 32, 64, 96, 128, 160, 192, 224 (all bank 0)
            # or bank 1: 8, 40, 72, 104, 136, 168, 200, 232
            bank = self.rng.choice([0, 8])
            base_off = bank + 32 * self.rng.randint(0, 7)
            size_choice = self.rng.choice([8, 8, 4, 2, 1])
            sub_off = self.rng.randrange(0, 8, size_choice)
            off = base_off + sub_off
        elif mode == "hot_stlf":
            # Tight 16-byte hot STLF + partial-overlap window [0..15] or [64..79]
            win = self.rng.choice([0, 64])
            size_choice = self.rng.choice([1, 2, 4, 8])
            off = win + self.rng.randrange(0, 16, size_choice)
        else:
            size_choice = self.rng.choice([1, 2, 4, 8])
            off = self.rng.randrange(0, SCRATCH_SIZE, size_choice)

        # Optionally emit RVC c.ld/c.sd/c.lw/c.sw when offset and register fit
        if rvc_w and self.rng.random() < 0.22:
            if size_choice == 8 and off <= 248:
                r = self.rng.choice(rvc_w)
                if is_store:
                    return Insn("c.sd", rs1=BASE_REG_RVC, rs2=r, imm=off, is_rvc=True)
                else:
                    return Insn("c.ld", rd=r, rs1=BASE_REG_RVC, imm=off, is_rvc=True)
            if size_choice == 4 and off <= 124:
                r = self.rng.choice(rvc_w)
                if is_store:
                    return Insn("c.sw", rs1=BASE_REG_RVC, rs2=r, imm=off, is_rvc=True)
                else:
                    return Insn("c.lw", rd=r, rs1=BASE_REG_RVC, imm=off, is_rvc=True)

        if is_store:
            op = {1: "sb", 2: "sh", 4: "sw", 8: "sd"}[size_choice]
            rs2 = self._pick_reg(writable, hot)
            return Insn(op, rs1=BASE_REG_32, rs2=rs2, imm=off)
        else:
            op = {
                1: self.rng.choice(["lb", "lbu"]),
                2: self.rng.choice(["lh", "lhu"]),
                4: self.rng.choice(["lw", "lwu"]),
                8: "ld",
            }[size_choice]
            rd = self._pick_reg(writable, hot)
            return Insn(op, rd=rd, rs1=BASE_REG_32, imm=off)

    def _gen_body_block(self, count: int, writable: List[int], allow_branches: bool = True) -> List[Insn]:
        insns: List[Insn] = []
        hot = self.rng.sample(writable, k=min(5, len(writable)))
        i = 0
        while i < count:
            if i % 16 == 0:
                hot = self.rng.sample(writable, k=min(5, len(writable)))

            r = self.rng.random()

            # Occasional short forward branch or unconditional skip (with speculative shadow!)
            if allow_branches and (count - i) >= 5 and r < (0.08 if self.profile == "riscv_rand_instr_test" else 0.04):
                skip_len = self.rng.randint(1, 4)
                lbl = self.new_label("fwd")
                rvc_w = [reg for reg in RVC_WRITABLE_REGS if reg in writable]
                btype = self.rng.random()
                if btype < 0.72:
                    bop = self.rng.choice(["beq", "bne", "blt", "bge", "bltu", "bgeu"])
                    rs1 = self._pick_reg(writable, hot)
                    rs2 = self._pick_reg(writable, hot)
                    insns.append(Insn(bop, rs1=rs1, rs2=rs2, target=lbl))
                elif btype < 0.90 and rvc_w:
                    bop = self.rng.choice(["c.beqz", "c.bnez"])
                    rs1 = self.rng.choice(rvc_w)
                    insns.append(Insn(bop, rs1=rs1, target=lbl, is_rvc=True))
                else:
                    if self.rng.random() < 0.5:
                        insns.append(Insn("jal_skip", target=lbl))
                    else:
                        insns.append(Insn("c.j", target=lbl, is_rvc=True))
                i += 1
                # Emit shadow instructions inside the forward-branch skip window
                for _ in range(skip_len):
                    if self.profile == "riscv_load_store_hazard_test":
                        insns.append(self._gen_mem_insn(writable, hot, mode="hot_stlf"))
                    else:
                        insns.append(self._gen_alu_insn(writable, hot))
                    i += 1
                insns.append(Insn("LABEL", label=lbl))
                continue

            if self.profile == "riscv_arithmetic_basic_test":
                # Dense RAW/WAW/WAR arithmetic + occasional WAW overwrite of slow MUL/DIV
                if r < 0.16:
                    md = self._gen_muldiv_insn(writable, hot)
                    insns.append(md)
                    i += 1
                    # 35% chance to immediately WAW-overwrite md.rd with a fast ALU op!
                    if i < count and self.rng.random() < 0.35:
                        insns.append(Insn("addi", rd=md.rd, rs1=self._pick_reg(writable, hot),
                                          imm=self.rng.randint(-128, 127)))
                        i += 1
                elif r < 0.24:
                    insns.append(self._gen_mem_insn(writable, hot, mode="mixed"))
                    i += 1
                else:
                    insns.append(self._gen_alu_insn(writable, hot))
                    i += 1

            elif self.profile == "riscv_load_store_hazard_test":
                # Heavy STLF + partial overlap + 4-bank conflict storm
                if r < 0.42:
                    insns.append(self._gen_mem_insn(writable, hot, mode="hot_stlf"))
                elif r < 0.72:
                    insns.append(self._gen_mem_insn(writable, hot, mode="bank0"))
                elif r < 0.80:
                    insns.append(self._gen_muldiv_insn(writable, hot))
                else:
                    insns.append(self._gen_alu_insn(writable, hot))
                i += 1

            else:  # riscv_rand_instr_test
                if r < 0.50:
                    insns.append(self._gen_alu_insn(writable, hot))
                elif r < 0.72:
                    mode = self.rng.choice(["hot_stlf", "bank0", "mixed"])
                    insns.append(self._gen_mem_insn(writable, hot, mode=mode))
                elif r < 0.88:
                    insns.append(self._gen_muldiv_insn(writable, hot))
                else:
                    # WAW stress: load followed immediately by fast ALU to same rd
                    ld = self._gen_mem_insn(writable, hot, mode="bank0")
                    insns.append(ld)
                    if ld.rd != 0 and i + 1 < count:
                        insns.append(Insn("addi", rd=ld.rd, rs1=self._pick_reg(writable, hot),
                                          imm=self.rng.randint(-64, 63)))
                        i += 1
                i += 1

        return insns

    def generate(self) -> Tuple[List[int], bytearray, List[Insn]]:
        # 1. Deterministic initial register and scratch memory state
        init_regs = [0] * 32
        for r in range(1, 32):
            if r in (BASE_REG_32, BASE_REG_RVC):
                init_regs[r] = SCRATCH_BASE
            else:
                init_regs[r] = self.rng.getrandbits(64)
        init_mem = bytearray(self.rng.getrandbits(8) for _ in range(SCRATCH_SIZE))

        # 2. Generate straight-line + forward-branch + bounded backward-loop blocks
        #    Target ~1,600 - 2,100 dynamic instructions per seed.
        insns: List[Insn] = []

        # Block 1: Initial straight-line + forward branches (~350 static insns)
        insns.extend(self._gen_body_block(350, WRITABLE_REGS, allow_branches=True))

        # 8 bounded backward loops (each 10..16 iterations * ~14 insns = ~1,200..1,600 dynamic insns)
        for loop_idx in range(8):
            cnt_reg = self.rng.choice(WRITABLE_REGS)
            loop_writable = [r for r in WRITABLE_REGS if r != cnt_reg]
            iters = self.rng.randint(10, 16)
            lbl = self.new_label(f"loop{loop_idx}")

            # Initialize loop counter
            insns.append(Insn("addi", rd=cnt_reg, rs1=0, imm=iters))
            insns.append(Insn("LABEL", label=lbl))
            # Loop body (10..15 ops)
            insns.extend(self._gen_body_block(self.rng.randint(10, 15), loop_writable, allow_branches=True))
            # Decrement and backward branch
            insns.append(Insn("addi", rd=cnt_reg, rs1=cnt_reg, imm=-1))
            insns.append(Insn("bne", rs1=cnt_reg, rs2=0, target=lbl))

        # Final straight-line + forward branches (~250 static insns)
        insns.extend(self._gen_body_block(250, WRITABLE_REGS, allow_branches=True))

        return init_regs, init_mem, insns


def compute_golden_crc32(final_regs: List[int], final_mem: bytearray) -> int:
    """IEEE CRC32 over 512B scratch RAM (0..511) followed by x1..x31 (512..759)."""
    buf = bytearray(final_mem)
    for r in range(1, 32):
        buf.extend(struct.pack("<Q", u64(final_regs[r])))
    return zlib.crc32(buf) & 0xFFFFFFFF


def emit_assembly(
    out_path: str,
    seed: int,
    profile: str,
    init_regs: List[int],
    init_mem: bytearray,
    insns: List[Insn],
    final_regs: List[int],
    golden_crc32: int,
    dyn_insns: int,
) -> None:
    lines: List[str] = []
    lines.append(f"/*")
    lines.append(f" * Auto-generated RISCV-DV-style RV64IMAC Random Test")
    lines.append(f" * Seed         : {seed}")
    lines.append(f" * Profile      : {profile}")
    lines.append(f" * Dynamic Insns: {dyn_insns}")
    lines.append(f" * Golden CRC32 : 0x{golden_crc32:08X}")
    lines.append(f" */")
    lines.append("")
    lines.append("    .equ UART_TX_ADDR,  0x10000000")
    lines.append("    .equ TOHOST_ADDR,   0x10000008")
    lines.append(f"    .equ SCRATCH_BASE,  0x{SCRATCH_BASE:08X}")
    lines.append("")
    lines.append('    .section .text.init, "ax", @progbits')
    lines.append("    .global _start")
    lines.append("")
    lines.append("_start:")
    lines.append("    csrw    mie, zero")
    lines.append("    csrw    mstatus, zero")
    lines.append("    la      t0, default_trap_handler")
    lines.append("    csrw    mtvec, t0")
    lines.append("")
    lines.append("    /* Initialize 512B scratch RAM from .rodata init_mem_table */")
    lines.append("    la      t0, init_mem_table")
    lines.append("    li      t1, SCRATCH_BASE")
    lines.append("    li      t2, 64")
    lines.append("1:")
    lines.append("    ld      t3, 0(t0)")
    lines.append("    sd      t3, 0(t1)")
    lines.append("    addi    t0, t0, 8")
    lines.append("    addi    t1, t1, 8")
    lines.append("    addi    t2, t2, -1")
    lines.append("    bnez    t2, 1b")
    lines.append("")
    lines.append("    /* Initialize all 31 GPRs (x1..x31) from init_reg_table */")
    lines.append("    la      x31, init_reg_table")
    for r in range(1, 31):
        lines.append(f"    ld      x{r}, {(r - 1) * 8}(x31)")
    lines.append(f"    ld      x31, {30 * 8}(x31)")
    lines.append("")
    lines.append("    /* === BEGIN RANDOM RV64IMAC INSTRUCTION STREAM === */")
    lines.append("    .option push")
    lines.append("    .option rvc")
    lines.append("    .balign 16")

    rvc_mode = True
    for ins in insns:
        if ins.op == "LABEL":
            lines.append(ins.to_asm())
            continue
        if ins.is_rvc and not rvc_mode:
            lines.append("    .option rvc")
            rvc_mode = True
        elif (not ins.is_rvc) and rvc_mode:
            lines.append("    .option norvc")
            rvc_mode = False
        lines.append(ins.to_asm())

    lines.append("    .option pop")
    lines.append("    /* === END RANDOM RV64IMAC INSTRUCTION STREAM === */")
    lines.append("")
    lines.append("    /* Spill all 31 GPRs to SCRATCH_BASE + 512..759 using unmodified base x2 */")
    for r in range(1, 32):
        lines.append(f"    sd      x{r}, {512 + (r - 1) * 8}(x2)")
    lines.append("")
    lines.append("    /* Step 1: Verify every GPR x1..x31 against golden_reg_table */")
    lines.append("    addi    t0, x2, 512             /* actual GPR dump */")
    lines.append("    la      t1, golden_reg_table    /* expected GPRs */")
    lines.append("    li      t2, 1                   /* reg index 1..31 */")
    lines.append("    li      t3, 32")
    lines.append("check_gpr_loop:")
    lines.append("    ld      t4, 0(t0)")
    lines.append("    ld      t5, 0(t1)")
    lines.append("    bne     t4, t5, fail_gpr")
    lines.append("    addi    t0, t0, 8")
    lines.append("    addi    t1, t1, 8")
    lines.append("    addi    t2, t2, 1")
    lines.append("    blt     t2, t3, check_gpr_loop")
    lines.append("")
    lines.append("    /* Step 2: Compute IEEE CRC32 over 512B scratch RAM + 248B GPR dump (760 bytes) */")
    lines.append("    li      t0, SCRATCH_BASE")
    lines.append("    li      t1, 760                 /* total bytes */")
    lines.append("    li      a0, 0xFFFFFFFF          /* crc = ~0 */")
    lines.append("    li      a1, 0xEDB88320          /* reflected IEEE poly */")
    lines.append("crc_byte_loop:")
    lines.append("    lbu     t2, 0(t0)")
    lines.append("    xor     a0, a0, t2")
    lines.append("    li      t3, 8")
    lines.append("crc_bit_loop:")
    lines.append("    andi    t4, a0, 1")
    lines.append("    srliw   a0, a0, 1")
    lines.append("    beqz    t4, crc_no_xor")
    lines.append("    xor     a0, a0, a1")
    lines.append("crc_no_xor:")
    lines.append("    addi    t3, t3, -1")
    lines.append("    bnez    t3, crc_bit_loop")
    lines.append("    addi    t0, t0, 1")
    lines.append("    addi    t1, t1, -1")
    lines.append("    bnez    t1, crc_byte_loop")
    lines.append("")
    lines.append("    /* Finalize CRC32: crc = (~crc) & 0xFFFFFFFF */")
    lines.append("    not     a0, a0")
    lines.append("    li      t5, 0xFFFFFFFF")
    lines.append("    and     a0, a0, t5")
    lines.append(f"    li      t6, 0x{golden_crc32:08X}")
    lines.append("    bne     a0, t6, fail_crc")
    lines.append("")
    lines.append("    /* PASS: Print message to UART and write 1 to tohost */")
    lines.append("    la      s0, pass_msg")
    lines.append("    li      s1, UART_TX_ADDR")
    lines.append("2:")
    lines.append("    lbu     t0, 0(s0)")
    lines.append("    beqz    t0, 3f")
    lines.append("    sb      t0, 0(s1)")
    lines.append("    addi    s0, s0, 1")
    lines.append("    j       2b")
    lines.append("3:")
    lines.append("    li      t0, TOHOST_ADDR")
    lines.append("    li      t1, 1")
    lines.append("    sd      t1, 0(t0)")
    lines.append("4:")
    lines.append("    j       4b")
    lines.append("")
    lines.append("fail_gpr:")
    lines.append("    slli    t1, t2, 1               /* (reg_idx << 1) | 1 */")
    lines.append("    ori     t1, t1, 1")
    lines.append("    li      t0, TOHOST_ADDR")
    lines.append("    sd      t1, 0(t0)")
    lines.append("1:  j       1b")
    lines.append("")
    lines.append("fail_crc:")
    lines.append("    li      t1, 0x81                /* (0x40 << 1) | 1 = scratch/CRC mismatch */")
    lines.append("    li      t0, TOHOST_ADDR")
    lines.append("    sd      t1, 0(t0)")
    lines.append("1:  j       1b")
    lines.append("")
    lines.append("    .balign 4")
    lines.append("default_trap_handler:")
    lines.append("    li      t0, TOHOST_ADDR")
    lines.append("    li      t1, 0xDEAD")
    lines.append("    sd      t1, 0(t0)")
    lines.append("1:  j       1b")
    lines.append("")
    lines.append("    .section .rodata")
    lines.append("    .balign 8")
    lines.append("init_reg_table:")
    for r in range(1, 32):
        lines.append(f"    .quad   0x{u64(init_regs[r]):016X}  /* init x{r} */")
    lines.append("")
    lines.append("    .balign 8")
    lines.append("golden_reg_table:")
    for r in range(1, 32):
        lines.append(f"    .quad   0x{u64(final_regs[r]):016X}  /* golden x{r} */")
    lines.append("")
    lines.append("    .balign 8")
    lines.append("init_mem_table:")
    for off in range(0, SCRATCH_SIZE, 8):
        val = int.from_bytes(init_mem[off:off + 8], "little")
        lines.append(f"    .quad   0x{val:016X}")
    lines.append("")
    lines.append("pass_msg:")
    lines.append(f'    .asciz  "RAND_SEED_{seed} ({profile}, {dyn_insns} insns, CRC32=0x{golden_crc32:08X}) PASS\\n"')
    lines.append("")

    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    with open(out_path, "w") as f:
        f.write("\n".join(lines))


def main() -> None:
    parser = argparse.ArgumentParser(description="RISCV-DV-style RV64IMAC generator & golden reference")
    parser.add_argument("--seed", type=int, default=0, help="Random seed")
    parser.add_argument("--profile", type=str, default=None, choices=PROFILES,
                        help="Test profile (defaults to seed %% 3)")
    parser.add_argument("--out", type=str, required=True, help="Output .S assembly path")
    args = parser.parse_args()

    profile = args.profile if args.profile is not None else PROFILES[args.seed % len(PROFILES)]
    gen = RiscvDvGenerator(args.seed, profile)
    init_regs, init_mem, insns = gen.generate()

    sim = RV64IMACGoldenSim(init_regs, init_mem)
    dyn_insns = sim.run(insns)
    golden_crc = compute_golden_crc32(sim.x, sim.mem)

    emit_assembly(
        out_path=args.out,
        seed=args.seed,
        profile=profile,
        init_regs=init_regs,
        init_mem=init_mem,
        insns=insns,
        final_regs=sim.x,
        golden_crc32=golden_crc,
        dyn_insns=dyn_insns,
    )
    print(f"[GEN] seed={args.seed} profile={profile} dyn_insns={dyn_insns} golden_crc32=0x{golden_crc:08X} -> {args.out}")


if __name__ == "__main__":
    main()
