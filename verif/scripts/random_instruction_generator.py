#!/usr/bin/env python3
"""按照固定种子生成当前处理器支持的 riscv-dv 随机指令程序。"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import random
import re
import sys


ROOT = Path(__file__).resolve().parents[2]
DEFAULT_CONFIG = ROOT / "verif/tb_conf/random_programs.json"
RISCV_DV_ROOT = ROOT / "verif/riscv_dv/generator"
RISCV_DV_TESTLISTS = (
    RISCV_DV_ROOT / "yaml/base_testlist.yaml",
    RISCV_DV_ROOT / "target/rv32imc/testlist.yaml",
    RISCV_DV_ROOT / "target/rv32imcb/testlist.yaml",
    RISCV_DV_ROOT / "target/rv32imafdc/testlist.yaml",
    RISCV_DV_ROOT / "target/multi_harts/testlist.yaml",
)
NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]*$")
TEST_ENTRY_RE = re.compile(r"^\s*-\s+test:\s*([A-Za-z0-9_.-]+)\s*$", re.MULTILINE)
REGISTERS = ("s0", "s1", "s2", "s3", "s4", "s5", "s6", "s7")
COMPRESSED_REGISTERS = ("s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5")
REQUIRED_MAJOR_TESTS = {
    "riscv_arithmetic_basic_test",
    "riscv_rand_instr_test",
    "riscv_jump_stress_test",
    "riscv_loop_test",
    "riscv_rand_jump_test",
    "riscv_mmu_stress_test",
    "riscv_no_fence_test",
    "riscv_illegal_instr_test",
    "riscv_ebreak_test",
    "riscv_full_interrupt_test",
    "riscv_csr_test",
    "riscv_unaligned_load_store_test",
    "riscv_non_compressed_instr_test",
    "riscv_hint_instr_test",
    "riscv_b_ext_test",
    "riscv_machine_mode_rand_test",
    "riscv_invalid_csr_test",
    "riscv_amo_test",
    "riscv_single_hart_test",
}


class GeneratorError(RuntimeError):
    """表示随机程序配置或输出参数无效。"""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("--test", required=True)
    parser.add_argument("--seed", type=int, required=True)
    parser.add_argument("--output", type=Path, required=True)
    return parser.parse_args()


def read_config(path: Path) -> dict[str, object]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or data.get("schema") != "alkaid.random-programs.v2":
        raise GeneratorError(f"随机程序配置格式无效: {path}")
    tests = data.get("tests")
    if not isinstance(tests, dict) or not tests:
        raise GeneratorError(f"随机程序配置没有测试项: {path}")
    for prefix in ("rv32_", "rv64_"):
        configured_classes = {
            str(record.get("riscv_dv_test"))
            for name, record in tests.items()
            if isinstance(name, str)
            and name.startswith(prefix)
            and isinstance(record, dict)
        }
        missing_classes = sorted(REQUIRED_MAJOR_TESTS - configured_classes)
        if missing_classes:
            raise GeneratorError(
                f"{prefix[:-1]} 随机程序缺少 riscv-dv 主要测试类别: "
                + ", ".join(missing_classes)
            )
    return data


def known_riscv_dv_tests() -> set[str]:
    """读取仓库内 riscv-dv 清单列出的测试类别。"""

    result: set[str] = set()
    for testlist in RISCV_DV_TESTLISTS:
        if not testlist.is_file():
            raise GeneratorError(f"缺少 riscv-dv 测试清单: {testlist}")
        result.update(TEST_ENTRY_RE.findall(testlist.read_text(encoding="utf-8")))
    return result


def register_triplet(rng: random.Random, index: int) -> tuple[str, str, str]:
    destination = REGISTERS[index % len(REGISTERS)]
    source_a = REGISTERS[rng.randrange(len(REGISTERS))]
    source_b = REGISTERS[rng.randrange(len(REGISTERS))]
    return destination, source_a, source_b


def arithmetic_i_instruction(rng: random.Random, index: int, xlen: int) -> list[str]:
    destination, source_a, source_b = register_triplet(rng, index)
    operations = ["add", "sub", "xor", "or", "and", "sll", "srl", "sra", "slt", "sltu"]
    if xlen == 64:
        operations.extend(("addw", "subw", "sllw", "srlw", "sraw"))
    operation = rng.choice(operations)
    return [f"    {operation} {destination}, {source_a}, {source_b}"]


def multiply_instruction(rng: random.Random, index: int, xlen: int) -> list[str]:
    destination, source_a, source_b = register_triplet(rng, index)
    operations = ["mul", "mulh", "mulhsu", "mulhu", "div", "divu", "rem", "remu"]
    if xlen == 64:
        operations.extend(("mulw", "divw", "divuw", "remw", "remuw"))
    return [f"    {rng.choice(operations)} {destination}, {source_a}, {source_b}"]


def immediate_instruction(rng: random.Random, index: int, xlen: int) -> list[str]:
    destination = REGISTERS[index % len(REGISTERS)]
    source = REGISTERS[rng.randrange(len(REGISTERS))]
    operations = ["addi", "xori", "ori", "andi", "slti", "sltiu"]
    if xlen == 64:
        operations.append("addiw")
    immediate = rng.randint(-2048, 2047)
    return [f"    {rng.choice(operations)} {destination}, {source}, {immediate}"]


def shift_instruction(rng: random.Random, index: int, xlen: int) -> list[str]:
    destination = REGISTERS[index % len(REGISTERS)]
    source = REGISTERS[rng.randrange(len(REGISTERS))]
    operation = rng.choice(("slli", "srli", "srai"))
    return [f"    {operation} {destination}, {source}, {rng.randrange(xlen)}"]


def memory_instruction(rng: random.Random, index: int, xlen: int) -> list[str]:
    word_offset = (index * 4) % 1536
    half_offset = (index * 2) % 1536
    byte_offset = index % 1536
    source = REGISTERS[index % len(REGISTERS)]
    destination = REGISTERS[(index + 3) % len(REGISTERS)]
    alternatives = [
        [f"    sw {source}, {word_offset}(s10)", f"    lw {destination}, {word_offset}(s10)"],
        [f"    sh {source}, {half_offset}(s10)", f"    lh {destination}, {half_offset}(s10)"],
        [f"    sh {source}, {half_offset}(s10)", f"    lhu {destination}, {half_offset}(s10)"],
        [f"    sb {source}, {byte_offset}(s10)", f"    lb {destination}, {byte_offset}(s10)"],
        [f"    sb {source}, {byte_offset}(s10)", f"    lbu {destination}, {byte_offset}(s10)"],
    ]
    if xlen == 64:
        double_offset = (index * 8) % 1536
        alternatives.extend(
            (
                [f"    sd {source}, {double_offset}(s10)", f"    ld {destination}, {double_offset}(s10)"],
                [f"    sw {source}, {word_offset}(s10)", f"    lwu {destination}, {word_offset}(s10)"],
            )
        )
    return alternatives[index % len(alternatives)]


def branch_block(rng: random.Random, index: int) -> list[str]:
    value = rng.randint(-2048, 2047)
    different = value + 1 if value < 2047 else value - 1
    return [
        f"    li t0, {value}",
        f"    li t1, {value}",
        f"    beq t0, t1, .Lbranch_taken_{index}",
        "    addi s0, s0, 1",
        f".Lbranch_taken_{index}:",
        f"    li t1, {different}",
        f"    bne t0, t1, .Lbranch_not_equal_{index}",
        "    addi s1, s1, 1",
        f".Lbranch_not_equal_{index}:",
        f"    blt t0, t1, .Lbranch_less_{index}",
        "    addi s2, s2, 1",
        f".Lbranch_less_{index}:",
        f"    bge t1, t0, .Lbranch_greater_equal_{index}",
        "    addi s3, s3, 1",
        f".Lbranch_greater_equal_{index}:",
        f"    bltu t0, t1, .Lbranch_less_unsigned_{index}",
        "    addi s4, s4, 1",
        f".Lbranch_less_unsigned_{index}:",
        f"    bgeu t1, t0, .Lbranch_greater_equal_unsigned_{index}",
        "    addi s5, s5, 1",
        f".Lbranch_greater_equal_unsigned_{index}:",
        f"    jal t2, .Ljal_target_{index}",
        "    addi s2, s2, 1",
        f".Ljal_target_{index}:",
        f"    la t3, .Ljalr_target_{index}",
        "    jalr t4, 0(t3)",
        "    addi s3, s3, 1",
        f".Ljalr_target_{index}:",
    ]


def loop_block(rng: random.Random, index: int) -> list[str]:
    iterations = rng.randrange(1, 17)
    return [
        f"    li t0, {iterations}",
        f".Lloop_{index}:",
        f"    addi s{index % 8}, s{index % 8}, 1",
        "    addi t0, t0, -1",
        f"    bnez t0, .Lloop_{index}",
    ]


def csr_block(rng: random.Random, index: int, xlen: int) -> list[str]:
    value = rng.getrandbits(xlen)
    mask = rng.randrange(1, 32)
    return [
        f"    li t0, 0x{value:0{xlen // 4}x}",
        "    csrrw t1, mscratch, t0",
        "    csrrwi t1, mscratch, 7",
        f"    csrrsi t2, mscratch, {mask}",
        f"    csrrci t3, mscratch, {mask}",
        "    csrrc t3, mscratch, t0",
        "    csrrs t4, mscratch, zero",
        f"    xor s{index % 8}, s{index % 8}, t4",
    ]


def atomic_block(rng: random.Random, index: int, xlen: int) -> list[str]:
    destination = REGISTERS[index % len(REGISTERS)]
    operation = rng.choice(("amoswap", "amoadd", "amoxor", "amoand", "amoor", "amomin", "amomax", "amominu", "amomaxu"))
    width = "d" if xlen == 64 and index % 3 == 0 else "w"
    offset = ((index * (8 if width == "d" else 4)) % 1024)
    return [
        f"    addi t5, s10, {offset}",
        f"    li t6, 0x{rng.getrandbits(12):03x}",
        f"    {operation}.{width} {destination}, t6, (t5)",
    ]


def compressed_block(rng: random.Random, index: int, xlen: int) -> list[str]:
    destination = COMPRESSED_REGISTERS[index % len(COMPRESSED_REGISTERS)]
    source = COMPRESSED_REGISTERS[(index + 1) % len(COMPRESSED_REGISTERS)]
    immediate = rng.choice(tuple(range(-32, 0)) + tuple(range(1, 32)))
    lines = [
        f"    c.addi {destination}, {immediate}",
        f"    c.xor {destination}, {source}",
        f"    c.slli {destination}, {rng.randrange(1, xlen)}",
    ]
    if xlen == 64 and index % 2:
        lines.append(f"    c.addiw {destination}, {immediate}")
    return lines


def bitmanip_block(rng: random.Random, index: int, xlen: int) -> list[str]:
    destination, source_a, source_b = register_triplet(rng, index)
    binary = ("sh1add", "sh2add", "sh3add", "andn", "orn", "xnor", "min", "max", "minu", "maxu", "rol", "ror", "bset", "bext", "bclr", "binv", "clmul", "clmulr", "clmulh")
    unary = ("clz", "ctz", "cpop", "sext.b", "sext.h", "zext.h", "orc.b", "rev8")
    if index % 4 == 0:
        return [f"    {rng.choice(unary)} {destination}, {source_a}"]
    if xlen == 64 and index % 7 == 0:
        return [f"    add.uw {destination}, {source_a}, {source_b}"]
    return [f"    {rng.choice(binary)} {destination}, {source_a}, {source_b}"]


def hint_block(index: int) -> list[str]:
    return [
        "    addi zero, zero, 0",
        "    slli zero, zero, 0",
        f"    addi s{index % 8}, s{index % 8}, 0",
    ]


def fence_block(rng: random.Random, index: int, xlen: int) -> list[str]:
    """生成存储顺序指令和取指同步指令，并在前后执行整数运算。"""

    lines = arithmetic_i_instruction(rng, index, xlen)
    lines.append("    fence rw, rw" if index % 2 == 0 else "    fence.i")
    lines.extend(immediate_instruction(rng, index + 1, xlen))
    return lines


def invalid_csr_block(index: int) -> list[str]:
    """访问没有实现的控制寄存器，以检查非法指令异常处理。"""

    csr_address = 0x7C0 + (index % 32)
    return [f"    csrr t1, 0x{csr_address:03x}"]


def unaligned_load_store_block(rng: random.Random, index: int, xlen: int) -> list[str]:
    """生成跨自然对齐位置的 load/store 访问。"""

    base_offset = (index * 16) % 1024
    value = rng.getrandbits(32)
    lines = [
        f"    li t0, 0x{value:08x}",
        f"    sw t0, {base_offset}(s10)",
        f"    sw t0, {base_offset + 4}(s10)",
        f"    lw t1, {base_offset + 1}(s10)",
        f"    sh t1, {base_offset + 3}(s10)",
        f"    lh t2, {base_offset + 1}(s10)",
    ]
    if xlen == 32:
        lines.extend(
            (
                f"    bnez s8, .Lunaligned_checked_{index}",
                "    srli t3, t0, 8",
                "    slli t4, t0, 24",
                "    or t3, t3, t4",
                f"    beq t1, t3, .Lunaligned_word_ok_{index}",
                "    addi s9, s9, 1",
                f".Lunaligned_word_ok_{index}:",
                "    srli t3, t0, 8",
                "    slli t3, t3, 16",
                "    srai t3, t3, 16",
                f"    beq t2, t3, .Lunaligned_checked_{index}",
                "    addi s9, s9, 1",
                f".Lunaligned_checked_{index}:",
            )
        )
    if xlen == 64:
        lines.extend(
            (
                f"    sd t0, {base_offset + 8}(s10)",
                f"    sd t0, {base_offset + 16}(s10)",
                f"    ld t3, {base_offset + 9}(s10)",
                f"    bnez s8, .Lunaligned_checked_{index}",
                "    add.uw t4, t0, zero",
                "    srli t5, t4, 8",
                "    slli t4, t4, 24",
                "    or t4, t4, t5",
                "    sext.w t4, t4",
                f"    beq t1, t4, .Lunaligned_word_ok_{index}",
                "    addi s9, s9, 1",
                f".Lunaligned_word_ok_{index}:",
                "    srli t4, t0, 8",
                "    slli t4, t4, 48",
                "    srai t4, t4, 48",
                f"    beq t2, t4, .Lunaligned_half_ok_{index}",
                "    addi s9, s9, 1",
                f".Lunaligned_half_ok_{index}:",
                "    srli t4, t0, 8",
                "    slli t5, t0, 56",
                "    or t4, t4, t5",
                f"    beq t3, t4, .Lunaligned_checked_{index}",
                "    addi s9, s9, 1",
                f".Lunaligned_checked_{index}:",
            )
        )
    return lines


def unaligned_completion_check(item_count: int, xlen: int) -> list[str]:
    """检查硬件完成或异常恢复两种合法结果，并统一最终签名。"""

    exceptions_per_item = 4 if xlen == 64 else 3
    return [
        "    beqz s8, .Lunaligned_result_normalized",
        f"    li t0, {item_count * exceptions_per_item}",
        "    beq s8, t0, .Lunaligned_result_normalized",
        "    addi s9, s9, 1",
        ".Lunaligned_result_normalized:",
        "    li s8, 0",
    ]


def interrupt_setup() -> list[str]:
    """安装机器模式中断处理程序，并清零中断计数与失败计数。"""

    return [
        "    la t0, random_interrupt_handler",
        "    csrw mtvec, t0",
        "    li s8, 0",
        "    li s9, 0",
    ]


def interrupt_block(index: int) -> list[str]:
    """触发一次机器软件中断，并等待处理程序完成。"""

    expected_count = index + 1
    return [
        "    li t0, 8",
        "    csrs mie, t0",
        "    csrs mstatus, t0",
        "    li t1, 0x02000000",
        "    li t2, 1",
        "    sw t2, 0(t1)",
        "    li t3, 4096",
        f"    li t4, {expected_count}",
        f".Linterrupt_wait_{index}:",
        f"    beq s8, t4, .Linterrupt_done_{index}",
        "    addi t3, t3, -1",
        f"    bnez t3, .Linterrupt_wait_{index}",
        "    addi s9, s9, 1",
        f".Linterrupt_done_{index}:",
        "    csrc mie, t0",
    ]


def exception_setup() -> list[str]:
    return [
        "    la t0, random_trap_handler",
        "    csrw mtvec, t0",
        "    li s8, 0",
    ]


def exception_block(kind: str, index: int) -> list[str]:
    if kind == "illegal":
        return ["    .word 0xffffffff"]
    if kind == "ebreak":
        return ["    ebreak"]
    return ["    .word 0xffffffff"] if index % 2 == 0 else ["    ebreak"]


def mixed_instruction(rng: random.Random, index: int, xlen: int) -> list[str]:
    selector = rng.randrange(12)
    if selector < 3:
        return arithmetic_i_instruction(rng, index, xlen)
    if selector < 5:
        return multiply_instruction(rng, index, xlen)
    if selector < 7:
        return immediate_instruction(rng, index, xlen)
    if selector == 7:
        return shift_instruction(rng, index, xlen)
    if selector < 11:
        return memory_instruction(rng, index, xlen)
    return branch_block(rng, index)


def generate_body(kind: str, count: int, rng: random.Random, xlen: int) -> list[str]:
    lines: list[str] = []
    divisors = {
        "branch_jump": 12,
        "random_jump": 12,
        "loop": 5,
        "load_store_stress": 2,
        "csr": 6,
        "illegal": 1,
        "ebreak": 1,
        "atomic": 3,
        "compressed": 3,
        "bitmanip": 1,
        "hint": 3,
        "fence": 3,
        "invalid_csr": 1,
        "unaligned_load_store": 6,
        "interrupt": 100,
    }
    item_count = max(1, count // divisors.get(kind, 1))
    for index in range(item_count):
        if kind == "arithmetic_i":
            lines.extend(arithmetic_i_instruction(rng, index, xlen))
        elif kind in {"mixed", "mixed_no_fence", "mixed_no_compressed"}:
            lines.extend(mixed_instruction(rng, index, xlen))
        elif kind in {"branch_jump", "random_jump"}:
            lines.extend(branch_block(rng, index))
        elif kind == "loop":
            lines.extend(loop_block(rng, index))
        elif kind == "load_store_stress":
            lines.extend(memory_instruction(rng, index, xlen))
        elif kind == "csr":
            lines.extend(csr_block(rng, index, xlen))
        elif kind in {"illegal", "ebreak"}:
            lines.extend(exception_block(kind, index))
        elif kind == "atomic":
            lines.extend(atomic_block(rng, index, xlen))
        elif kind == "compressed":
            lines.extend(compressed_block(rng, index, xlen))
        elif kind == "bitmanip":
            lines.extend(bitmanip_block(rng, index, xlen))
        elif kind == "hint":
            lines.extend(hint_block(index))
        elif kind == "fence":
            lines.extend(fence_block(rng, index, xlen))
        elif kind == "invalid_csr":
            lines.extend(invalid_csr_block(index))
        elif kind == "unaligned_load_store":
            lines.extend(unaligned_load_store_block(rng, index, xlen))
        elif kind == "interrupt":
            lines.extend(interrupt_block(index))
        else:
            raise GeneratorError(f"不支持的随机程序类别: {kind}")
    return lines


def generate_program(test_name: str, kind: str, count: int, seed: int, xlen: int) -> str:
    rng = random.Random(seed)
    lines = [
        "    .section .text",
        "    .align 2",
        "    .globl main",
        "    .type main, @function",
        "main:",
        "    la s10, random_buffer",
    ]
    if kind != "mixed_no_fence":
        lines.append("    fence")
    initial_registers = REGISTERS
    if kind == "compressed":
        # 压缩寄存器编码还会访问 a0 至 a5，程序开始前必须写入确定值。
        initial_registers += COMPRESSED_REGISTERS[2:]
    for register in initial_registers:
        value = rng.getrandbits(xlen)
        lines.append(f"    li {register}, 0x{value:0{xlen // 4}x}")
    lines.extend(("    li s8, 0", "    li s9, 0"))
    if kind in {"illegal", "ebreak", "invalid_csr", "unaligned_load_store"}:
        lines.extend(exception_setup())
    if kind == "interrupt":
        lines.extend(interrupt_setup())
    if kind == "compressed":
        lines.append("    .option rvc")
    lines.extend(generate_body(kind, count, rng, xlen))
    if kind == "unaligned_load_store":
        lines.extend(unaligned_completion_check(max(1, count // 6), xlen))
    lines.extend(
        [
            "    xor a2, s0, s1",
            "    xor a2, a2, s2",
            "    xor a2, a2, s3",
            "    xor a2, a2, s4",
            "    xor a2, a2, s5",
            "    xor a2, a2, s6",
            "    xor a2, a2, s7",
            "    xor a2, a2, s8",
            "    mv a0, s9",
            f"    li a1, {count}",
            "    call program_finish",
            "1:  j 1b",
            "    .size main, .-main",
        ]
    )
    if kind in {"illegal", "ebreak", "invalid_csr", "unaligned_load_store"}:
        lines.extend(
            [
                "    .align 2",
                "random_trap_handler:",
                "    csrr t0, mepc",
                "    addi t0, t0, 4",
                "    csrw mepc, t0",
                "    addi s8, s8, 1",
                "    mret",
            ]
        )
    if kind == "interrupt":
        interrupt_cause = "0x8000000000000003" if xlen == 64 else "0x80000003"
        lines.extend(
            [
                "    .align 2",
                "random_interrupt_handler:",
                "    csrr t0, mcause",
                f"    li t1, {interrupt_cause}",
                "    beq t0, t1, .Linterrupt_expected",
                "    addi s9, s9, 1",
                ".Linterrupt_expected:",
                "    li t2, 0x02000000",
                "    sw zero, 0(t2)",
                "    addi s8, s8, 1",
                "    mret",
            ]
        )
    lines.extend(
        [
            "    .section .bss",
            "    .align 4",
            "random_buffer:",
            "    .space 2048",
            "",
        ]
    )
    return "\n".join(lines)


def main() -> int:
    args = parse_args()
    try:
        if not NAME_RE.fullmatch(args.test):
            raise GeneratorError("测试名称包含不支持的字符")
        config = read_config(args.config.resolve())
        tests = config["tests"]
        assert isinstance(tests, dict)
        record = tests.get(args.test)
        if not isinstance(record, dict):
            raise GeneratorError(f"随机程序配置中没有测试项 {args.test}")
        kind = record.get("kind")
        count = record.get("instruction_count")
        architecture = record.get("arch")
        test_class = record.get("riscv_dv_test")
        if not isinstance(kind, str):
            raise GeneratorError(f"测试项 {args.test} 的 kind 无效")
        if not isinstance(count, int) or count <= 0:
            raise GeneratorError(f"测试项 {args.test} 的 instruction_count 无效")
        if not isinstance(architecture, str) or not architecture.startswith(("rv32", "rv64")):
            raise GeneratorError(f"测试项 {args.test} 的 arch 无效")
        if not isinstance(test_class, str) or test_class not in known_riscv_dv_tests():
            raise GeneratorError(f"测试项 {args.test} 未引用仓库中的 riscv-dv 测试类别")
        xlen = 64 if architecture.startswith("rv64") else 32
        output = args.output.resolve()
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(
            generate_program(args.test, kind, count, args.seed, xlen),
            encoding="utf-8",
        )
        print(
            f"PASS: riscv-dv test={test_class} program={args.test} seed={args.seed} "
            f"instructions={count} xlen={xlen} output={output}"
        )
        return 0
    except (GeneratorError, OSError, json.JSONDecodeError) as error:
        print(f"FAIL: 随机指令程序生成失败: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
