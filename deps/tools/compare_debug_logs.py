#!/usr/bin/env python3
"""对比两份 CPU debug 日志并定位首次行为差异。

脚本会识别以 `Cycle:` 开头的日志行并提取结构化字段。它会先按完全
相同的记录做对齐，然后在前方搜索高置信度的重同步锚点，避免因为
插入或缺失记录而产生误导性的逐行差异。
"""

from __future__ import annotations

import argparse
import re
import sys
from contextlib import redirect_stdout
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import List, Optional, Sequence, Tuple


CYCLE_RE = re.compile(
    r"^Cycle:\s*(?P<cycle>\d+),\s*PC:\s*(?P<pc>0x[0-9a-fA-F]+),\s*"
    r"Inst:\s*(?P<inst>0x[0-9a-fA-F]+),\s*Reg:\s*(?P<reg>x\d+),\s*"
    r"Data:\s*(?P<data>0x[0-9a-fA-F]+)\s*$"
)

LOAD_MNEMONICS = {"lb", "lh", "lw", "lbu", "lhu"}
STORE_MNEMONICS = {"sb", "sh", "sw"}
BRANCH_MNEMONICS = {"beq", "bne", "blt", "bge", "bltu", "bgeu"}
JUMP_MNEMONICS = {"jal", "jalr"}


@dataclass(frozen=True)
class DebugRecord:
    line_no: int
    cycle: int
    pc: str
    inst: str
    reg: str
    data: str
    raw: str

    @property
    def strong_key(self) -> Tuple[str, str, str, str]:
        return (self.pc.lower(), self.inst.lower(), self.reg.lower(), self.data.lower())

    @property
    def pc_int(self) -> int:
        return int(self.pc, 16)

    @property
    def inst_int(self) -> int:
        return int(self.inst, 16)

    @property
    def medium_key(self) -> Tuple[str, str]:
        return (self.pc.lower(), self.inst.lower())

    @property
    def weak_key(self) -> Tuple[str]:
        return (self.pc.lower(),)


@dataclass
class ParsedLog:
    path: Path
    header_lines: List[Tuple[int, str]]
    records: List[DebugRecord]
    trailing_lines: List[Tuple[int, str]]


@dataclass(frozen=True)
class DecodedInstruction:
    mnemonic: str
    operands: str = ""
    note: str = ""

    @property
    def text(self) -> str:
        parts = [self.mnemonic]
        if self.operands:
            parts.append(self.operands)
        text = " ".join(parts)
        if self.note:
            text += f" [{self.note}]"
        return text


@dataclass(frozen=True)
class DivergenceBlock:
    index: int
    ref_start: int
    ref_end: int
    test_start: int
    test_end: int
    anchor_key: str = ""
    anchor_score: int = 0

    @property
    def ref_span(self) -> int:
        return max(0, self.ref_end - self.ref_start)

    @property
    def test_span(self) -> int:
        return max(0, self.test_end - self.test_start)

    @property
    def span(self) -> int:
        return max(self.ref_span, self.test_span)


def parse_log(path: Path) -> ParsedLog:
    header_lines: List[Tuple[int, str]] = []
    trailing_lines: List[Tuple[int, str]] = []
    records: List[DebugRecord] = []

    saw_cycle = False
    lines = path.read_text(errors="replace").splitlines()
    for line_no, line in enumerate(lines, 1):
        match = CYCLE_RE.match(line)
        if match:
            saw_cycle = True
            records.append(
                DebugRecord(
                    line_no=line_no,
                    cycle=int(match.group("cycle")),
                    pc=match.group("pc"),
                    inst=match.group("inst"),
                    reg=match.group("reg"),
                    data=match.group("data"),
                    raw=line,
                )
            )
        elif not saw_cycle:
            header_lines.append((line_no, line))
        else:
            trailing_lines.append((line_no, line))

    return ParsedLog(path=path, header_lines=header_lines, records=records, trailing_lines=trailing_lines)


def render_decoded_record(record: DebugRecord) -> str:
    decoded = decode_instruction(record.inst_int, record.pc_int)
    return f"行 {record.line_no:>6}，周期 {record.cycle:>8}：{record.raw} ｜ 解码：{decoded.text}"


def instruction_fields(inst: int) -> Tuple[int, int, int, int, int, int]:
    opcode = inst & 0x7F
    rd = (inst >> 7) & 0x1F
    funct3 = (inst >> 12) & 0x7
    rs1 = (inst >> 15) & 0x1F
    rs2 = (inst >> 20) & 0x1F
    funct7 = (inst >> 25) & 0x7F
    return opcode, rd, funct3, rs1, rs2, funct7


def diff_fields(left: DebugRecord, right: DebugRecord) -> List[Tuple[str, str, str]]:
    decoded_left = decode_instruction(left.inst_int, left.pc_int).text
    decoded_right = decode_instruction(right.inst_int, right.pc_int).text
    pairs = [
        ("Cycle", str(left.cycle), str(right.cycle)),
        ("PC", left.pc, right.pc),
        ("Inst", left.inst, right.inst),
        ("解码", decoded_left, decoded_right),
        ("Reg", left.reg, right.reg),
        ("Data", left.data, right.data),
    ]
    return [(name, l, r) for name, l, r in pairs if l != r]


def classify_difference(left: DebugRecord, right: DebugRecord) -> List[str]:
    hints: List[str] = []
    if left.pc == right.pc and left.inst != right.inst:
        hints.append("同一 PC 上取到不同指令，优先检查取指、跳转、分支冲刷或指令存储内容。")
    if left.inst == right.inst and left.pc != right.pc:
        hints.append("指令相同但 PC 不同，优先检查控制流分叉、分支预测或跳转目标。")
    if left.pc == right.pc and left.inst == right.inst and left.data != right.data:
        hints.append("PC 和指令都相同，但写回数据不同，优先检查执行单元或结果旁路。")
    if left.pc == right.pc and left.inst == right.inst and left.reg != right.reg:
        hints.append("PC 和指令都相同，但写回寄存器不同，优先检查写回通路或译码。")
    if left.cycle != right.cycle:
        hints.append("周期号不同通常只是进度差异，不应单独作为功能差异依据。")
    if not hints:
        hints.append("当前差异涉及多个字段，建议结合上下文继续判断。")
    return hints


def reg_name(index: int) -> str:
    return f"x{index}"


def hex32(value: int) -> str:
    return f"0x{value & 0xFFFFFFFF:08x}"


def sign_extend(value: int, bits: int) -> int:
    sign_bit = 1 << (bits - 1)
    mask = (1 << bits) - 1
    value &= mask
    return (value ^ sign_bit) - sign_bit


def format_signed_imm(value: int) -> str:
    return str(value)


CSR_NAMES = {
    0x001: "fflags",
    0x002: "frm",
    0x003: "fcsr",
    0x300: "mstatus",
    0x301: "misa",
    0x304: "mie",
    0x305: "mtvec",
    0x340: "mscratch",
    0x341: "mepc",
    0x342: "mcause",
    0x343: "mtval",
    0x344: "mip",
    0xB00: "mcycle",
    0xB02: "minstret",
    0xB80: "mcycleh",
    0xB82: "minstreth",
    0xC00: "cycle",
    0xC01: "time",
    0xC02: "instret",
    0xC80: "cycleh",
    0xC81: "timeh",
    0xC82: "instreth",
}


def csr_name(csr: int) -> str:
    return CSR_NAMES.get(csr, f"csr[0x{csr:03x}]")


@lru_cache(maxsize=8192)
def decode_instruction(inst: int, pc: int) -> DecodedInstruction:
    opcode = inst & 0x7F
    rd = (inst >> 7) & 0x1F
    funct3 = (inst >> 12) & 0x7
    rs1 = (inst >> 15) & 0x1F
    rs2 = (inst >> 20) & 0x1F
    funct7 = (inst >> 25) & 0x7F

    imm_i = sign_extend(inst >> 20, 12)
    imm_s = sign_extend(((inst >> 25) << 5) | ((inst >> 7) & 0x1F), 12)
    imm_b = sign_extend(
        ((inst >> 31) << 12)
        | (((inst >> 7) & 0x1) << 11)
        | (((inst >> 25) & 0x3F) << 5)
        | (((inst >> 8) & 0xF) << 1),
        13,
    )
    imm_u = inst & 0xFFFFF000
    imm_j = sign_extend(
        ((inst >> 31) << 20)
        | (((inst >> 12) & 0xFF) << 12)
        | (((inst >> 20) & 0x1) << 11)
        | (((inst >> 21) & 0x3FF) << 1),
        21,
    )

    if opcode == 0x37:
        return DecodedInstruction("lui", f"{reg_name(rd)}, {hex32(imm_u)}")
    if opcode == 0x17:
        return DecodedInstruction("auipc", f"{reg_name(rd)}, {hex32(imm_u)}")
    if opcode == 0x6F:
        return DecodedInstruction("jal", f"{reg_name(rd)}, {hex32(pc + imm_j)}", f"offset={imm_j}")
    if opcode == 0x67:
        if funct3 == 0:
            return DecodedInstruction("jalr", f"{reg_name(rd)}, {format_signed_imm(imm_i)}({reg_name(rs1)})")
        return DecodedInstruction("unknown", hex32(inst))
    if opcode == 0x63:
        branch_mnemonics = {0: "beq", 1: "bne", 4: "blt", 5: "bge", 6: "bltu", 7: "bgeu"}
        mnemonic = branch_mnemonics.get(funct3)
        if mnemonic is not None:
            return DecodedInstruction(mnemonic, f"{reg_name(rs1)}, {reg_name(rs2)}, {hex32(pc + imm_b)}", f"offset={imm_b}")
        return DecodedInstruction("unknown", hex32(inst))
    if opcode == 0x03:
        load_mnemonics = {0: "lb", 1: "lh", 2: "lw", 4: "lbu", 5: "lhu"}
        mnemonic = load_mnemonics.get(funct3)
        if mnemonic is not None:
            return DecodedInstruction(mnemonic, f"{reg_name(rd)}, {format_signed_imm(imm_i)}({reg_name(rs1)})")
        return DecodedInstruction("unknown", hex32(inst))
    if opcode == 0x23:
        store_mnemonics = {0: "sb", 1: "sh", 2: "sw"}
        mnemonic = store_mnemonics.get(funct3)
        if mnemonic is not None:
            return DecodedInstruction(mnemonic, f"{reg_name(rs2)}, {format_signed_imm(imm_s)}({reg_name(rs1)})")
        return DecodedInstruction("unknown", hex32(inst))
    if opcode == 0x13:
        immediate_mnemonics = {0: "addi", 2: "slti", 3: "sltiu", 4: "xori", 6: "ori", 7: "andi"}
        mnemonic = immediate_mnemonics.get(funct3)
        if mnemonic is not None:
            return DecodedInstruction(mnemonic, f"{reg_name(rd)}, {reg_name(rs1)}, {format_signed_imm(imm_i)}")
        if funct3 == 1:
            return DecodedInstruction("slli", f"{reg_name(rd)}, {reg_name(rs1)}, {(inst >> 20) & 0x1F}")
        if funct3 == 5:
            shamt = (inst >> 20) & 0x1F
            if funct7 == 0x00:
                return DecodedInstruction("srli", f"{reg_name(rd)}, {reg_name(rs1)}, {shamt}")
            if funct7 == 0x20:
                return DecodedInstruction("srai", f"{reg_name(rd)}, {reg_name(rs1)}, {shamt}")
        return DecodedInstruction("unknown", hex32(inst))
    if opcode == 0x33:
        if funct7 == 0x00:
            rtype_mnemonics = {0: "add", 1: "sll", 2: "slt", 3: "sltu", 4: "xor", 5: "srl", 6: "or", 7: "and"}
            mnemonic = rtype_mnemonics.get(funct3)
            if mnemonic is not None:
                return DecodedInstruction(mnemonic, f"{reg_name(rd)}, {reg_name(rs1)}, {reg_name(rs2)}")
        if funct7 == 0x20:
            if funct3 == 0:
                return DecodedInstruction("sub", f"{reg_name(rd)}, {reg_name(rs1)}, {reg_name(rs2)}")
            if funct3 == 5:
                return DecodedInstruction("sra", f"{reg_name(rd)}, {reg_name(rs1)}, {reg_name(rs2)}")
        if funct7 == 0x01:
            m_mnemonics = {0: "mul", 1: "mulh", 2: "mulhsu", 3: "mulhu", 4: "div", 5: "divu", 6: "rem", 7: "remu"}
            mnemonic = m_mnemonics.get(funct3)
            if mnemonic is not None:
                return DecodedInstruction(mnemonic, f"{reg_name(rd)}, {reg_name(rs1)}, {reg_name(rs2)}")
        return DecodedInstruction("unknown", hex32(inst))
    if opcode == 0x0F:
        if funct3 == 0:
            pred = (inst >> 24) & 0xF
            succ = (inst >> 20) & 0xF
            return DecodedInstruction("fence", f"pred=0x{pred:x}, succ=0x{succ:x}")
        if funct3 == 1:
            return DecodedInstruction("fence.i")
        return DecodedInstruction("unknown", hex32(inst))
    if opcode == 0x73:
        csr = (inst >> 20) & 0xFFF
        if funct3 == 0:
            trap_mnemonics = {0x000: "ecall", 0x001: "ebreak", 0x102: "sret", 0x105: "wfi", 0x302: "mret"}
            mnemonic = trap_mnemonics.get(csr)
            return DecodedInstruction(mnemonic if mnemonic is not None else "system", hex32(inst))
        csr_mnemonics = {1: "csrrw", 2: "csrrs", 3: "csrrc", 5: "csrrwi", 6: "csrrsi", 7: "csrrci"}
        mnemonic = csr_mnemonics.get(funct3)
        if mnemonic is None:
            return DecodedInstruction("unknown", hex32(inst))
        csr_label = csr_name(csr)
        if funct3 in (1, 2, 3):
            return DecodedInstruction(mnemonic, f"{reg_name(rd)}, {csr_label}, {reg_name(rs1)}")
        return DecodedInstruction(mnemonic, f"{reg_name(rd)}, {csr_label}, {rs1}")
    if opcode == 0x2F:
        amo_mnemonics = {
            0x02: "lr.w",
            0x03: "sc.w",
            0x01: "amoswap.w",
            0x00: "amoadd.w",
            0x04: "amoxor.w",
            0x0C: "amoand.w",
            0x08: "amoor.w",
            0x10: "amomin.w",
            0x14: "amomax.w",
            0x18: "amominu.w",
            0x1C: "amomaxu.w",
        }
        mnemonic = amo_mnemonics.get((inst >> 27) & 0x1F)
        if mnemonic is not None:
            if mnemonic == "lr.w":
                return DecodedInstruction(mnemonic, f"{reg_name(rd)}, ({reg_name(rs1)})")
            return DecodedInstruction(mnemonic, f"{reg_name(rd)}, {reg_name(rs2)}, ({reg_name(rs1)})")
        return DecodedInstruction("unknown", hex32(inst))
    return DecodedInstruction("unknown", hex32(inst))


def is_branch_or_jump(record: DebugRecord) -> bool:
    return instruction_mnemonic(record) in (BRANCH_MNEMONICS | JUMP_MNEMONICS)


def instruction_mnemonic(record: DebugRecord) -> str:
    return decode_instruction(record.inst_int, record.pc_int).mnemonic


def is_load(record: DebugRecord) -> bool:
    return instruction_mnemonic(record) in LOAD_MNEMONICS


def is_store(record: DebugRecord) -> bool:
    return instruction_mnemonic(record) in STORE_MNEMONICS


def load_base_register(record: DebugRecord) -> Optional[int]:
    opcode, _rd, funct3, rs1, _rs2, _funct7 = instruction_fields(record.inst_int)
    if opcode == 0x03 and funct3 in {0, 1, 2, 4, 5}:
        return rs1
    return None


def load_offset(record: DebugRecord) -> Optional[int]:
    opcode, _rd, funct3, _rs1, _rs2, _funct7 = instruction_fields(record.inst_int)
    if opcode != 0x03 or funct3 not in {0, 1, 2, 4, 5}:
        return None
    return sign_extend(record.inst_int >> 20, 12)


def store_base_register(record: DebugRecord) -> Optional[int]:
    opcode, _rd, funct3, rs1, _rs2, _funct7 = instruction_fields(record.inst_int)
    if opcode == 0x23 and funct3 in {0, 1, 2}:
        return rs1
    return None


def store_offset(record: DebugRecord) -> Optional[int]:
    opcode, _rd, funct3, _rs1, _rs2, _funct7 = instruction_fields(record.inst_int)
    if opcode != 0x23 or funct3 not in {0, 1, 2}:
        return None
    imm_s = ((record.inst_int >> 25) << 5) | ((record.inst_int >> 7) & 0x1F)
    return sign_extend(imm_s, 12)


def find_previous_write(records: Sequence[DebugRecord], start_index: int, reg_index: int) -> Optional[int]:
    if reg_index == 0:
        return None
    target = reg_name(reg_index)
    for index in range(start_index - 1, -1, -1):
        if records[index].reg == target:
            return index
    return None


def find_previous_store_candidates(
    records: Sequence[DebugRecord],
    start_index: int,
    base_reg: Optional[int],
    offset: Optional[int],
    lookback: int,
    limit: int,
) -> List[Tuple[int, bool, bool]]:
    window_start = max(0, start_index - lookback)
    candidates: List[Tuple[int, bool, bool]] = []
    for index in range(start_index - 1, window_start - 1, -1):
        record = records[index]
        if not is_store(record):
            continue
        same_base = base_reg is not None and store_base_register(record) == base_reg
        same_offset = offset is not None and store_offset(record) == offset
        candidates.append((index, same_base, same_offset))

    candidates.sort(key=lambda item: (1 if item[1] else 0, 1 if item[2] else 0, -item[0]), reverse=True)
    return candidates[:limit]


def branch_window_summary(records: Sequence[DebugRecord], center_index: int, radius: int) -> List[str]:
    start = max(0, center_index - radius)
    end = min(len(records), center_index + radius + 1)
    lines: List[str] = []
    for index in range(start, end):
        record = records[index]
        if not is_branch_or_jump(record):
            continue
        lines.append(
            f"行 {record.line_no:>6}，周期 {record.cycle:>8}：{record.pc} ｜ {decode_instruction(record.inst_int, record.pc_int).text} ｜ 写回 {record.reg}={record.data}"
        )
    return lines if lines else ["（窗口内未发现分支/跳转指令）"]


def report_branch_window(title: str, records: Sequence[DebugRecord], center_index: int, radius: int) -> None:
    print()
    print(title)
    for line in branch_window_summary(records, center_index, radius):
        print(f"  {line}")


def report_branch_mismatch_window(
    ref_records: Sequence[DebugRecord],
    test_records: Sequence[DebugRecord],
    index: int,
    context: int,
) -> None:
    branch_radius = max(32, context * 6)
    ref_branches = [line for line in branch_window_summary(ref_records, index, branch_radius) if "未发现" not in line]
    test_branches = [line for line in branch_window_summary(test_records, index, branch_radius) if "未发现" not in line]

    print()
    print(f"  差异点附近的分支/跳转比较窗口（前后 {branch_radius} 条）：")
    print("  参考侧：")
    for line in ref_branches:
        print(f"    {line}")
    print("  测试侧：")
    for line in test_branches:
        print(f"    {line}")

    if ref_branches and test_branches and ref_branches != test_branches:
        print("  分支/跳转序列已经出现偏差，这通常意味着控制流更早就分叉了。")
    elif not ref_branches and not test_branches:
        print("  该窗口内没有分支/跳转指令。")


def report_load_trace(
    ref_records: Sequence[DebugRecord],
    test_records: Sequence[DebugRecord],
    index: int,
) -> None:
    ref_record = ref_records[index]
    test_record = test_records[index]

    ref_opcode, ref_rd, ref_funct3, ref_rs1, _ref_rs2, _ref_funct7 = instruction_fields(ref_record.inst_int)
    test_opcode, test_rd, test_funct3, test_rs1, _test_rs2, _test_funct7 = instruction_fields(test_record.inst_int)

    if not (ref_opcode == 0x03 and test_opcode == 0x03 and ref_funct3 in {0, 1, 2, 4, 5} and test_funct3 in {0, 1, 2, 4, 5}):
        return

    print()
    print("负载指令追踪：")
    print(f"  参考侧当前 load：{render_decoded_record(ref_record)}")
    print(f"  测试侧当前 load：{render_decoded_record(test_record)}")
    print(f"  当前 load 目标寄存器：参考 {reg_name(ref_rd)} / 测试 {reg_name(test_rd)}")
    print(f"  当前 load 基址寄存器：参考 {reg_name(ref_rs1)} / 测试 {reg_name(test_rs1)}")

    ref_load_off = load_offset(ref_record)
    test_load_off = load_offset(test_record)
    if ref_load_off is not None or test_load_off is not None:
        print(
            f"  当前 load 偏移量：参考 {ref_load_off if ref_load_off is not None else '未知'} / 测试 {test_load_off if test_load_off is not None else '未知'}"
        )

    store_lookback = 180
    ref_store_candidates = find_previous_store_candidates(ref_records, index, ref_rs1, ref_load_off, store_lookback, 6)
    test_store_candidates = find_previous_store_candidates(test_records, index, test_rs1, test_load_off, store_lookback, 6)

    print()
    print(f"  向前回溯最近的 store 候选（最多 {store_lookback} 条内，优先同基址/同偏移）：")
    if ref_store_candidates:
        print("    参考：")
        for store_index, same_base, same_offset in ref_store_candidates:
            tags: List[str] = []
            if same_base:
                tags.append("同基址")
            if same_offset:
                tags.append("同偏移")
            suffix = f"（{'，'.join(tags)}）" if tags else ""
            print(f"      {render_decoded_record(ref_records[store_index])}{suffix}")
    else:
        print("    参考：未找到可用的 store 候选")

    if test_store_candidates:
        print("    测试：")
        for store_index, same_base, same_offset in test_store_candidates:
            tags: List[str] = []
            if same_base:
                tags.append("同基址")
            if same_offset:
                tags.append("同偏移")
            suffix = f"（{'，'.join(tags)}）" if tags else ""
            print(f"      {render_decoded_record(test_records[store_index])}{suffix}")
    else:
        print("    测试：未找到可用的 store 候选")

    ref_prev_rd = find_previous_write(ref_records, index, ref_rd)
    test_prev_rd = find_previous_write(test_records, index, test_rd)
    if ref_prev_rd is not None or test_prev_rd is not None:
        print()
        print("  追踪目标寄存器的上一次写回：")
        if ref_prev_rd is not None:
            print(f"    参考：{render_decoded_record(ref_records[ref_prev_rd])}")
        else:
            print("    参考：未找到更早的写回记录")
        if test_prev_rd is not None:
            print(f"    测试：{render_decoded_record(test_records[test_prev_rd])}")
        else:
            print("    测试：未找到更早的写回记录")

    ref_prev_rs1 = find_previous_write(ref_records, index, ref_rs1)
    test_prev_rs1 = find_previous_write(test_records, index, test_rs1)
    if ref_prev_rs1 is not None or test_prev_rs1 is not None:
        print()
        print("  追踪基址寄存器的上一次写回：")
        if ref_prev_rs1 is not None:
            print(f"    参考：{render_decoded_record(ref_records[ref_prev_rs1])}")
        else:
            print("    参考：未找到更早的写回记录")
        if test_prev_rs1 is not None:
            print(f"    测试：{render_decoded_record(test_records[test_prev_rs1])}")
        else:
            print("    测试：未找到更早的写回记录")

    branch_radius = 32
    report_branch_window(f"  参考侧 load 周围的分支/跳转窗口（前后 {branch_radius} 条）：", ref_records, index, branch_radius)
    report_branch_window(f"  测试侧 load 周围的分支/跳转窗口（前后 {branch_radius} 条）：", test_records, index, branch_radius)


def build_index(records: Sequence[DebugRecord], start: int, end: int, key_name: str) -> dict:
    index = {}
    for position in range(start, end):
        record = records[position]
        if key_name == "strong":
            key = record.strong_key
        elif key_name == "medium":
            key = record.medium_key
        else:
            key = record.weak_key
        index.setdefault(key, []).append(position)
    return index


def find_anchor(
    left: Sequence[DebugRecord],
    right: Sequence[DebugRecord],
    left_start: int,
    right_start: int,
    lookahead: int,
    context: int,
) -> Optional[Tuple[int, int, str, int]]:
    search_left_end = min(len(left), left_start + lookahead)
    search_right_end = min(len(right), right_start + lookahead)

    for key_name in ("strong", "medium", "weak"):
        right_index = build_index(right, right_start, search_right_end, key_name)
        best: Optional[Tuple[int, int, str, int]] = None

        for left_pos in range(left_start, search_left_end):
            left_record = left[left_pos]
            if key_name == "strong":
                key = left_record.strong_key
            elif key_name == "medium":
                key = left_record.medium_key
            else:
                key = left_record.weak_key

            for right_pos in right_index.get(key, []):
                neighborhood = 0
                for delta in range(-context, context + 1):
                    left_i = left_pos + delta
                    right_i = right_pos + delta
                    if left_i < 0 or right_i < 0:
                        continue
                    if left_i >= len(left) or right_i >= len(right):
                        continue
                    if record_matches(left[left_i], right[right_i]):
                        neighborhood += 1

                candidate = (left_pos, right_pos, key_name, neighborhood)
                if best is None:
                    best = candidate
                    continue

                best_gap = (best[0] - left_start) + (best[1] - right_start)
                gap = (left_pos - left_start) + (right_pos - right_start)
                if neighborhood > best[3] or (neighborhood == best[3] and gap < best_gap):
                    best = candidate

        if best is not None and best[3] > 0:
            return best

    return None


def collect_divergence_blocks(
    ref_records: Sequence[DebugRecord],
    test_records: Sequence[DebugRecord],
    lookahead: int,
    context: int,
) -> List[DivergenceBlock]:
    blocks: List[DivergenceBlock] = []
    ref_pos = 0
    test_pos = 0

    while ref_pos < len(ref_records) and test_pos < len(test_records):
        while ref_pos < len(ref_records) and test_pos < len(test_records) and record_matches(ref_records[ref_pos], test_records[test_pos]):
            ref_pos += 1
            test_pos += 1

        if ref_pos >= len(ref_records) or test_pos >= len(test_records):
            break

        anchor = find_anchor(ref_records, test_records, ref_pos, test_pos, lookahead, context)
        if anchor is None:
            blocks.append(
                DivergenceBlock(
                    index=len(blocks) + 1,
                    ref_start=ref_pos,
                    ref_end=len(ref_records),
                    test_start=test_pos,
                    test_end=len(test_records),
                )
            )
            break

        left_anchor, right_anchor, key_name, neighborhood = anchor
        if left_anchor == ref_pos and right_anchor == test_pos:
            blocks.append(
                DivergenceBlock(
                    index=len(blocks) + 1,
                    ref_start=ref_pos,
                    ref_end=len(ref_records),
                    test_start=test_pos,
                    test_end=len(test_records),
                    anchor_key=key_name,
                    anchor_score=neighborhood,
                )
            )
            break

        blocks.append(
            DivergenceBlock(
                index=len(blocks) + 1,
                ref_start=ref_pos,
                ref_end=left_anchor,
                test_start=test_pos,
                test_end=right_anchor,
                anchor_key=key_name,
                anchor_score=neighborhood,
            )
        )
        ref_pos = left_anchor
        test_pos = right_anchor

    if not blocks and (ref_pos < len(ref_records) or test_pos < len(test_records)):
        blocks.append(
            DivergenceBlock(
                index=1,
                ref_start=ref_pos,
                ref_end=len(ref_records),
                test_start=test_pos,
                test_end=len(test_records),
            )
        )

    return blocks


def summarize_span(records: Sequence[DebugRecord], start: int, end: int, limit: int) -> List[str]:
    if start >= end:
        return ["（无）"]

    span = list(range(start, end))
    if len(span) <= limit:
        selected = span
    else:
        head = span[: max(1, limit // 2)]
        tail = span[-max(1, limit - len(head)) :]
        selected = head + tail

    lines = [f"共 {end - start} 条记录："]
    for index in selected:
        lines.append(f"- {render_decoded_record(records[index])}")
    if len(selected) < len(span):
        lines.append(f"- …… 还有 {len(span) - len(selected)} 条未显示")
    return lines


def report_block_context(
    ref_records: Sequence[DebugRecord],
    test_records: Sequence[DebugRecord],
    block: DivergenceBlock,
    context: int,
    span: int,
) -> None:
    print()
    print(f"  差异块 #{block.index}：")
    print(
        f"    参考区间：记录 {block.ref_start} -> {block.ref_end}，跨度 {block.ref_span}；"
        f" 测试区间：记录 {block.test_start} -> {block.test_end}，跨度 {block.test_span}"
    )
    if block.anchor_key:
        print(f"    重同步锚点：{block.anchor_key}，评分 {block.anchor_score}")

    if block.ref_start < len(ref_records) and block.test_start < len(test_records):
        ref_head = ref_records[block.ref_start]
        test_head = test_records[block.test_start]

        print("    块起点记录：")
        print(f"      参考：{render_decoded_record(ref_head)}")
        print(f"      测试：{render_decoded_record(test_head)}")

        diffs = diff_fields(ref_head, test_head)
        if diffs:
            print("    起点字段差异：")
            for name, left_value, right_value in diffs:
                print(f"      {name}：{left_value}  ->  {right_value}")

        print("    起点初步判断：")
        for hint in classify_difference(ref_head, test_head):
            print(f"      - {hint}")

        report_branch_mismatch_window(ref_records, test_records, block.ref_start, context)

        if is_load(ref_head) and is_load(test_head):
            report_load_trace(ref_records, test_records, block.ref_start)

    print()
    print(f"    参考侧局部上下文（前后 {context} 条）：")
    for line in format_context(ref_records, block.ref_start, context):
        print(f"      {line}")

    print()
    print(f"    测试侧局部上下文（前后 {context} 条）：")
    for line in format_context(test_records, block.test_start, context):
        print(f"      {line}")

    print()
    print("    参考侧差异区间摘要：")
    for line in summarize_span(ref_records, block.ref_start, block.ref_end, span):
        print(f"      {line}")

    print()
    print("    测试侧差异区间摘要：")
    for line in summarize_span(test_records, block.test_start, block.test_end, span):
        print(f"      {line}")


def compare_logs(ref: ParsedLog, test: ParsedLog, lookahead: int, context: int, span: int) -> int:
    print(f"参考日志：{ref.path}")
    print(f"测试日志：{test.path}")

    if not ref.records or not test.records:
        print()
        print("有一份日志未找到 Cycle 记录，改为原始文本对比。")
        raw_ref = list(enumerate(ref.path.read_text(errors="replace").splitlines(), 1))
        raw_test = list(enumerate(test.path.read_text(errors="replace").splitlines(), 1))
        raw_diff = first_line_diff(raw_ref, raw_test)
        if raw_diff is None:
            print("两份日志完全一致。")
            return 0
        (ref_line, ref_text), (test_line, test_text) = raw_diff
        print(f"原始文本首次差异出现在参考行 {ref_line} / 测试行 {test_line}：")
        print(f"  参考：{ref_text}")
        print(f"  测试：{test_text}")
        return 1

    blocks = collect_divergence_blocks(ref.records, test.records, lookahead, context)
    if not blocks:
        print()
        print("Cycle 记录完全一致。")
        return 0

    prefix = 0
    while prefix < len(ref.records) and prefix < len(test.records) and record_matches(ref.records[prefix], test.records[prefix]):
        prefix += 1

    print()
    print(f"完全匹配前缀长度：{prefix} 条记录")
    if prefix > 0:
        print("最后一条匹配记录：")
        print(f"  参考：{render_decoded_record(ref.records[prefix - 1])}")
        print(f"  测试：{render_decoded_record(test.records[prefix - 1])}")

    print()
    print(f"发现 {len(blocks)} 处差异区间。")
    biggest = max(blocks, key=lambda item: (item.span, item.ref_span, item.test_span))
    print(
        f"其中最需要关注的是差异块 #{biggest.index}，"
        f"参考跨度 {biggest.ref_span}，测试跨度 {biggest.test_span}。"
    )

    max_blocks = 8
    shown_blocks = blocks[:max_blocks]
    if len(blocks) > max_blocks:
        print(f"仅展示前 {max_blocks} 处差异区间，更多区间已省略。")

    for block in shown_blocks:
        report_block_context(ref.records, test.records, block, context, span)

    if biggest not in shown_blocks:
        print()
        print("重点大规模不一致位置：")
        report_block_context(ref.records, test.records, biggest, max(context, 8), max(span, 2 * context))

    if blocks[-1].ref_end < len(ref.records):
        print()
        print("参考日志在差异区间之后还有剩余记录：")
        for line in summarize_span(ref.records, blocks[-1].ref_end, len(ref.records), span):
            print(f"  {line}")

    if blocks[-1].test_end < len(test.records):
        print()
        print("测试日志在差异区间之后还有剩余记录：")
        for line in summarize_span(test.records, blocks[-1].test_end, len(test.records), span):
            print(f"  {line}")

    return 1


def first_line_diff(
    left: Sequence[Tuple[int, str]], right: Sequence[Tuple[int, str]]
) -> Optional[Tuple[Tuple[int, str], Tuple[int, str]]]:
    limit = min(len(left), len(right))
    for index in range(limit):
        if left[index][1] != right[index][1]:
            return left[index], right[index]
    if len(left) != len(right):
        if len(left) > len(right):
            return left[limit], (-1, "<EOF>")
        return (-1, "<EOF>"), right[limit]
    return None


def record_matches(left: DebugRecord, right: DebugRecord) -> bool:
    return left.strong_key == right.strong_key


def format_record(record: DebugRecord) -> str:
    return f"行 {record.line_no:>6}，周期 {record.cycle:>8}：{record.raw}"


def format_context(records: Sequence[DebugRecord], index: int, radius: int) -> List[str]:
    start = max(0, index - radius)
    end = min(len(records), index + radius + 1)
    lines: List[str] = []
    for offset in range(start, end):
        prefix = "=>" if offset == index else "  "
        lines.append(f"{prefix} {render_decoded_record(records[offset])}")
    return lines


def build_index(records: Sequence[DebugRecord], start: int, end: int, key_name: str) -> dict:
    index = {}
    for position in range(start, end):
        record = records[position]
        if key_name == "strong":
            key = record.strong_key
        elif key_name == "medium":
            key = record.medium_key
        else:
            key = record.weak_key
        index.setdefault(key, []).append(position)
    return index


def find_anchor(
    left: Sequence[DebugRecord],
    right: Sequence[DebugRecord],
    left_start: int,
    right_start: int,
    lookahead: int,
    context: int,
) -> Optional[Tuple[int, int, str, int]]:
    search_left_end = min(len(left), left_start + lookahead)
    search_right_end = min(len(right), right_start + lookahead)

    for key_name in ("strong", "medium", "weak"):
        right_index = build_index(right, right_start, search_right_end, key_name)
        best: Optional[Tuple[int, int, str, int]] = None

        for left_pos in range(left_start, search_left_end):
            left_record = left[left_pos]
            if key_name == "strong":
                key = left_record.strong_key
            elif key_name == "medium":
                key = left_record.medium_key
            else:
                key = left_record.weak_key

            candidate_positions = right_index.get(key, [])
            for right_pos in candidate_positions:
                neighborhood = 0
                for delta in range(-context, context + 1):
                    left_i = left_pos + delta
                    right_i = right_pos + delta
                    if left_i < 0 or right_i < 0:
                        continue
                    if left_i >= len(left) or right_i >= len(right):
                        continue
                    if record_matches(left[left_i], right[right_i]):
                        neighborhood += 1

                gap = (left_pos - left_start) + (right_pos - right_start)
                candidate = (left_pos, right_pos, key_name, neighborhood)

                if best is None:
                    best = candidate
                    continue

                best_gap = (best[0] - left_start) + (best[1] - right_start)
                if neighborhood > best[3] or (neighborhood == best[3] and gap < best_gap):
                    best = candidate

        if best is not None and best[3] > 0:
            return best

    return None


def parse_args(argv: Sequence[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="对比两份 CPU debug 日志并定位差异。")
    parser.add_argument("reference", type=Path, nargs="?", help="参考模型 debug 日志")
    parser.add_argument("test", type=Path, nargs="?", help="测试版本 debug 日志")
    parser.add_argument(
        "--pair",
        action="append",
        nargs=2,
        metavar=("REFERENCE", "TEST"),
        help="一次添加一组参考/测试日志对，可重复使用多次。",
    )
    parser.add_argument("--lookahead", type=int, default=400, help="向前搜索多少条 Cycle 记录来寻找重同步锚点。")
    parser.add_argument("--context", type=int, default=6, help="在差异点附近显示多少条局部上下文记录。")
    parser.add_argument("--span", type=int, default=24, help="显示差异区间摘要时最多展示多少条记录。")
    parser.add_argument("--report-file", type=Path, default=None, help="将完整对比输出保存到指定文件。")
    parser.add_argument("--append-report", action="store_true", help="与 --report-file 一起使用时追加写入，而不是覆盖。")
    return parser.parse_args(argv)


class TeeStream:
    def __init__(self, *streams):
        self._streams = streams

    def write(self, text: str) -> int:
        for stream in self._streams:
            stream.write(text)
        return len(text)

    def flush(self) -> None:
        for stream in self._streams:
            stream.flush()


def compare_many_logs(pairs: Sequence[Tuple[Path, Path]], args: argparse.Namespace) -> int:
    exit_code = 0
    for index, (ref_path, test_path) in enumerate(pairs, 1):
        print()
        print(f"========== 比对第 {index} 组日志 ==========")
        ref_log = parse_log(ref_path)
        test_log = parse_log(test_path)
        exit_code = max(exit_code, compare_logs(ref_log, test_log, args.lookahead, args.context, args.span))
    return exit_code


def main(argv: Sequence[str]) -> int:
    args = parse_args(argv)

    pairs: List[Tuple[Path, Path]] = []
    if args.pair:
        pairs.extend((Path(ref), Path(test)) for ref, test in args.pair)
    elif args.reference is not None and args.test is not None:
        pairs.append((args.reference, args.test))
    else:
        raise SystemExit("请提供一对位置参数 reference/test，或者使用可重复的 --pair REFERENCE TEST。")

    if args.report_file is not None:
        args.report_file.parent.mkdir(parents=True, exist_ok=True)
        mode = "a" if args.append_report else "w"
        with args.report_file.open(mode, encoding="utf-8") as report_stream:
            with redirect_stdout(TeeStream(sys.stdout, report_stream)):
                return compare_many_logs(pairs, args)

    return compare_many_logs(pairs, args)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
