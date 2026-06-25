/*         
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com
                                                                         
 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:
                                                                         
 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.
                                                                         
 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

// 译码模块
// 纯组合逻辑电路
module idu_decode (
    input wire rst_n,

    // from if_id
    input wire [`INST_DATA_WIDTH-1:0] inst_i,       // 指令内容
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,  // 指令地址
    input wire                        inst_valid_i,

    // to regs
    output wire [`REG_ADDR_WIDTH-1:0] reg1_raddr_o,  // 读通用寄存器1地址
    output wire [`REG_ADDR_WIDTH-1:0] reg2_raddr_o,  // 读通用寄存器2地址

    output wire rs1_re_o,
    output wire rs2_re_o,

    // to ex
    output wire [ `REG_DATA_WIDTH-1:0] dec_imm_o,       // 立即数
    output wire [    `DECINFO_WIDTH-1:0] dec_info_bus_o,  // 译码信息  [18:0] 
    output wire [  `INST_ADDR_WIDTH-1:0] inst_addr_o,     // 指令地址
    output wire                          reg_we_o,        // 写通用寄存器标志
    output wire [   `REG_ADDR_WIDTH-1:0] reg_waddr_o,     // 写通用寄存器地址
    output wire                          csr_we_o,        // 写CSR寄存器标志
    output wire                          illegal_inst_o,
    output wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_o    // ex单元类型输出
);

    assign inst_addr_o = inst_addr_i;

    wire [31:0] inst = inst_i;
    //取出指令域
    wire [6:0] opcode = inst_i[6:0];
    wire [2:0] funct3 = inst_i[14:12];
    wire [6:0] funct7 = inst_i[31:25];
    wire [5:0] funct6 = inst_i[31:26];
    wire [4:0] funct5 = inst_i[31:27];
    wire [4:0] rd = inst_i[11:7];
    wire [4:0] rs1 = inst_i[19:15];
    wire [4:0] rs2 = inst_i[24:20];
    wire rs2_00000 = (rs2 == 5'b00000);
    wire rs2_00001 = (rs2 == 5'b00001);
    wire rs2_00010 = (rs2 == 5'b00010);
    wire rs2_00100 = (rs2 == 5'b00100);
    wire rs2_00101 = (rs2 == 5'b00101);
    wire rs2_00111 = (rs2 == 5'b00111);
    wire rs2_11000 = (rs2 == 5'b11000);
    // 指令中的立即数，拓展到XLEN
    wire [31:0] inst_u_type_imm32 = {inst[31:12], 12'b0};
    wire [63:0] inst_u_type_imm64 = {{32{inst_u_type_imm32[31]}}, inst_u_type_imm32};
    wire [63:0] inst_j_type_imm64 = {{44{inst[31]}}, inst[19:12], inst[20], inst[30:21], 1'b0};
    wire [63:0] inst_jr_type_imm64 = {{52{inst[31]}}, inst[31:20]};
    wire [63:0] inst_b_type_imm64 = {{52{inst[31]}}, inst[7], inst[30:25], inst[11:8], 1'b0};
    wire [63:0] inst_s_type_imm64 = {{52{inst[31]}}, inst[31:25], inst[11:7]};
    wire [63:0] inst_i_type_imm64 = {{52{inst[31]}}, inst[31:20]};
    wire [`REG_DATA_WIDTH-1:0] inst_u_type_imm = inst_u_type_imm64[`REG_DATA_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] inst_j_type_imm = inst_j_type_imm64[`REG_DATA_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] inst_jr_type_imm = inst_jr_type_imm64[`REG_DATA_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] inst_b_type_imm = inst_b_type_imm64[`REG_DATA_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] inst_s_type_imm = inst_s_type_imm64[`REG_DATA_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] inst_i_type_imm = inst_i_type_imm64[`REG_DATA_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] inst_csr_type_imm = {{(`REG_DATA_WIDTH-5){1'b0}}, inst[19:15]};
    wire [`REG_DATA_WIDTH-1:0] inst_shift_type_imm = {{(`REG_DATA_WIDTH-6){1'b0}}, inst[25:20]};
    wire [`REG_DATA_WIDTH-1:0] inst_shiftw_type_imm = {{(`REG_DATA_WIDTH-5){1'b0}}, inst[24:20]};

    // 指令opcode域的取值
    wire opcode_0110111 = (opcode == 7'b0110111);
    wire opcode_0010111 = (opcode == 7'b0010111);
    wire opcode_1101111 = (opcode == 7'b1101111);
    wire opcode_1100111 = (opcode == 7'b1100111);
    wire opcode_1100011 = (opcode == 7'b1100011);
    wire opcode_0000011 = (opcode == 7'b0000011);
    wire opcode_0100011 = (opcode == 7'b0100011);
    wire opcode_0010011 = (opcode == 7'b0010011);
    wire opcode_0011011 = (opcode == 7'b0011011);
    wire opcode_0110011 = (opcode == 7'b0110011);
    wire opcode_0111011 = (opcode == 7'b0111011);
    wire opcode_0001111 = (opcode == 7'b0001111);
    wire opcode_0101111 = (opcode == 7'b0101111);
    wire opcode_1110011 = (opcode == 7'b1110011);

    // 指令funct3域的取值
    wire funct3_000 = (funct3 == 3'b000);
    wire funct3_001 = (funct3 == 3'b001);
    wire funct3_010 = (funct3 == 3'b010);
    wire funct3_011 = (funct3 == 3'b011);
    wire funct3_100 = (funct3 == 3'b100);
    wire funct3_101 = (funct3 == 3'b101);
    wire funct3_110 = (funct3 == 3'b110);
    wire funct3_111 = (funct3 == 3'b111);

    // 指令funct7域的取值
    wire funct7_0000000 = (funct7 == 7'b0000000);
    wire funct7_0000100 = (funct7 == 7'b0000100);
    wire funct7_0000101 = (funct7 == 7'b0000101);
    wire funct7_0010100 = (funct7 == 7'b0010100);
    wire funct7_0010000 = (funct7 == 7'b0010000);
    wire funct7_0100000 = (funct7 == 7'b0100000);
    wire funct7_0100100 = (funct7 == 7'b0100100);
    wire funct7_0110100 = (funct7 == 7'b0110100);
    wire funct7_0110000 = (funct7 == 7'b0110000);
    wire funct7_0110101 = (funct7 == 7'b0110101);
    wire funct7_0000001 = (funct7 == 7'b0000001);
    wire funct6_000000 = (funct6 == 6'b000000);
    wire funct6_000010 = (funct6 == 6'b000010);
    wire funct6_001010 = (funct6 == 6'b001010);
    wire funct6_010000 = (funct6 == 6'b010000);
    wire funct6_010010 = (funct6 == 6'b010010);
    wire funct6_011010 = (funct6 == 6'b011010);
    wire funct6_011000 = (funct6 == 6'b011000);

    // 译码出具体指令控制信号
    wire inst_lui = opcode_0110111;
    wire inst_auipc = opcode_0010111;
    wire inst_jal = opcode_1101111;
    wire inst_jalr = opcode_1100111 & funct3_000;
    wire inst_beq = opcode_1100011 & funct3_000;
    wire inst_bne = opcode_1100011 & funct3_001;
    wire inst_blt = opcode_1100011 & funct3_100;
    wire inst_bge = opcode_1100011 & funct3_101;
    wire inst_bltu = opcode_1100011 & funct3_110;
    wire inst_bgeu = opcode_1100011 & funct3_111;
    wire inst_lb = opcode_0000011 & funct3_000;
    wire inst_lh = opcode_0000011 & funct3_001;
    wire inst_lw = opcode_0000011 & funct3_010;
    wire inst_lwu = `IS_RV64 & opcode_0000011 & funct3_110;
    wire inst_ld = `IS_RV64 & opcode_0000011 & funct3_011;
    wire inst_lbu = opcode_0000011 & funct3_100;
    wire inst_lhu = opcode_0000011 & funct3_101;
    wire inst_sb = opcode_0100011 & funct3_000;
    wire inst_sh = opcode_0100011 & funct3_001;
    wire inst_sw = opcode_0100011 & funct3_010;
    wire inst_sd = `IS_RV64 & opcode_0100011 & funct3_011;
    wire inst_addi = opcode_0010011 & funct3_000;
    wire inst_slti = opcode_0010011 & funct3_010;
    wire inst_sltiu = opcode_0010011 & funct3_011;
    wire inst_xori = opcode_0010011 & funct3_100;
    wire inst_ori = opcode_0010011 & funct3_110;
    wire inst_andi = opcode_0010011 & funct3_111;
    wire inst_slli = opcode_0010011 & funct3_001 & (`IS_RV64 ? funct6_000000 : funct7_0000000);
    wire inst_srli = opcode_0010011 & funct3_101 & (`IS_RV64 ? funct6_000000 : funct7_0000000);
    wire inst_srai = opcode_0010011 & funct3_101 & (`IS_RV64 ? funct6_010000 : funct7_0100000);
    wire inst_addiw = `IS_RV64 & opcode_0011011 & funct3_000;
    wire inst_slliw = `IS_RV64 & opcode_0011011 & funct3_001 & funct7_0000000;
    wire inst_srliw = `IS_RV64 & opcode_0011011 & funct3_101 & funct7_0000000;
    wire inst_sraiw = `IS_RV64 & opcode_0011011 & funct3_101 & funct7_0100000;
    wire inst_add = opcode_0110011 & funct3_000 & funct7_0000000;
    wire inst_sub = opcode_0110011 & funct3_000 & funct7_0100000;
    wire inst_sll = opcode_0110011 & funct3_001 & funct7_0000000;
    wire inst_slt = opcode_0110011 & funct3_010 & funct7_0000000;
    wire inst_sltu = opcode_0110011 & funct3_011 & funct7_0000000;
    wire inst_xor = opcode_0110011 & funct3_100 & funct7_0000000;
    wire inst_srl = opcode_0110011 & funct3_101 & funct7_0000000;
    wire inst_sra = opcode_0110011 & funct3_101 & funct7_0100000;
    wire inst_or = opcode_0110011 & funct3_110 & funct7_0000000;
    wire inst_and = opcode_0110011 & funct3_111 & funct7_0000000;
    wire inst_addw = `IS_RV64 & opcode_0111011 & funct3_000 & funct7_0000000;
    wire inst_subw = `IS_RV64 & opcode_0111011 & funct3_000 & funct7_0100000;
    wire inst_sllw = `IS_RV64 & opcode_0111011 & funct3_001 & funct7_0000000;
    wire inst_srlw = `IS_RV64 & opcode_0111011 & funct3_101 & funct7_0000000;
    wire inst_sraw = `IS_RV64 & opcode_0111011 & funct3_101 & funct7_0100000;
    wire inst_slli_uw = `HAS_ZBA_RV64 & opcode_0011011 & funct3_001 & funct6_000010;
    wire inst_add_uw = `HAS_ZBA_RV64 & opcode_0111011 & funct3_000 & funct7_0000100;
    wire inst_sh1add = `HAS_ZBA & opcode_0110011 & funct3_010 & funct7_0010000;
    wire inst_sh2add = `HAS_ZBA & opcode_0110011 & funct3_100 & funct7_0010000;
    wire inst_sh3add = `HAS_ZBA & opcode_0110011 & funct3_110 & funct7_0010000;
    wire inst_sh1add_uw = `HAS_ZBA_RV64 & opcode_0111011 & funct3_010 & funct7_0010000;
    wire inst_sh2add_uw = `HAS_ZBA_RV64 & opcode_0111011 & funct3_100 & funct7_0010000;
    wire inst_sh3add_uw = `HAS_ZBA_RV64 & opcode_0111011 & funct3_110 & funct7_0010000;
    wire inst_andn = `HAS_ZBB & opcode_0110011 & funct3_111 & funct7_0100000;
    wire inst_orn = `HAS_ZBB & opcode_0110011 & funct3_110 & funct7_0100000;
    wire inst_xnor = `HAS_ZBB & opcode_0110011 & funct3_100 & funct7_0100000;
    wire inst_clz = `HAS_ZBB & opcode_0010011 & funct3_001 & funct7_0110000 & rs2_00000;
    wire inst_ctz = `HAS_ZBB & opcode_0010011 & funct3_001 & funct7_0110000 & rs2_00001;
    wire inst_cpop = `HAS_ZBB & opcode_0010011 & funct3_001 & funct7_0110000 & rs2_00010;
    wire inst_clzw = `HAS_ZBB_RV64 & opcode_0011011 & funct3_001 & funct7_0110000 & rs2_00000;
    wire inst_ctzw = `HAS_ZBB_RV64 & opcode_0011011 & funct3_001 & funct7_0110000 & rs2_00001;
    wire inst_cpopw = `HAS_ZBB_RV64 & opcode_0011011 & funct3_001 & funct7_0110000 & rs2_00010;
    wire inst_min = `HAS_ZBB & opcode_0110011 & funct3_100 & funct7_0000101;
    wire inst_minu = `HAS_ZBB & opcode_0110011 & funct3_101 & funct7_0000101;
    wire inst_max = `HAS_ZBB & opcode_0110011 & funct3_110 & funct7_0000101;
    wire inst_maxu = `HAS_ZBB & opcode_0110011 & funct3_111 & funct7_0000101;
    wire inst_orc_b = `HAS_ZBB & opcode_0010011 & funct3_101 & funct7_0010100 & rs2_00111;
    wire inst_rev8 = `HAS_ZBB & opcode_0010011 & funct3_101 &
                     (`IS_RV64 ? funct7_0110101 : funct7_0110100) & rs2_11000;
    wire inst_rol = `HAS_ZBB & opcode_0110011 & funct3_001 & funct7_0110000;
    wire inst_ror = `HAS_ZBB & opcode_0110011 & funct3_101 & funct7_0110000;
    wire inst_rolw = `HAS_ZBB_RV64 & opcode_0111011 & funct3_001 & funct7_0110000;
    wire inst_rorw = `HAS_ZBB_RV64 & opcode_0111011 & funct3_101 & funct7_0110000;
    wire inst_rori = `HAS_ZBB & opcode_0010011 & funct3_101 &
                     (`IS_RV64 ? funct6_011000 : funct7_0110000);
    wire inst_roriw = `HAS_ZBB_RV64 & opcode_0011011 & funct3_101 & funct7_0110000;
    wire inst_sext_b = `HAS_ZBB & opcode_0010011 & funct3_001 & funct7_0110000 & rs2_00100;
    wire inst_sext_h = `HAS_ZBB & opcode_0010011 & funct3_001 & funct7_0110000 & rs2_00101;
    wire inst_zext_h = `HAS_ZBB & (`IS_RV64 ? opcode_0111011 : opcode_0110011) &
                       funct3_100 & funct7_0000100 & rs2_00000;
    wire inst_bset = `HAS_ZBS & opcode_0110011 & funct3_001 & funct7_0010100;
    wire inst_bext = `HAS_ZBS & opcode_0110011 & funct3_101 & funct7_0100100;
    wire inst_bseti = `HAS_ZBS & opcode_0010011 & funct3_001 &
                      (`IS_RV64 ? funct6_001010 : funct7_0010100);
    wire inst_bexti = `HAS_ZBS & opcode_0010011 & funct3_101 &
                      (`IS_RV64 ? funct6_010010 : funct7_0100100);
    wire inst_bclr = `HAS_ZBS & opcode_0110011 & funct3_001 & funct7_0100100;
    wire inst_bclri = `HAS_ZBS & opcode_0010011 & funct3_001 &
                      (`IS_RV64 ? funct6_010010 : funct7_0100100);
    wire inst_binv = `HAS_ZBS & opcode_0110011 & funct3_001 & funct7_0110100;
    wire inst_binvi = `HAS_ZBS & opcode_0010011 & funct3_001 &
                      (`IS_RV64 ? funct6_011010 : funct7_0110100);
    wire inst_fence = opcode_0001111 & funct3_000;
    wire inst_ecall = (inst == `INST_ECALL);
    wire inst_ebreak = (inst == `INST_EBREAK);
    wire inst_fence_i = opcode_0001111 & funct3_001;
    wire inst_csrrw = opcode_1110011 & funct3_001;
    wire inst_csrrs = opcode_1110011 & funct3_010;
    wire inst_csrrc = opcode_1110011 & funct3_011;
    wire inst_csrrwi = opcode_1110011 & funct3_101;
    wire inst_csrrsi = opcode_1110011 & funct3_110;
    wire inst_csrrci = opcode_1110011 & funct3_111;
    wire inst_mul_type = opcode_0110011 | (`IS_RV64 & opcode_0111011);
    wire inst_div_type = opcode_0110011 | (`IS_RV64 & opcode_0111011);
    wire inst_mulw = `IS_RV64 & opcode_0111011 & funct3_000 & funct7_0000001;
    wire inst_divw = `IS_RV64 & opcode_0111011 & funct3_100 & funct7_0000001;
    wire inst_divuw = `IS_RV64 & opcode_0111011 & funct3_101 & funct7_0000001;
    wire inst_remw = `IS_RV64 & opcode_0111011 & funct3_110 & funct7_0000001;
    wire inst_remuw = `IS_RV64 & opcode_0111011 & funct3_111 & funct7_0000001;
    wire inst_mul_low = opcode_0110011 & funct3_000 & funct7_0000001;
    wire inst_mul = inst_mul_low | inst_mulw;
    wire inst_mulh = opcode_0110011 & funct3_001 & funct7_0000001;
    wire inst_mulhsu = opcode_0110011 & funct3_010 & funct7_0000001;
    wire inst_mulhu = opcode_0110011 & funct3_011 & funct7_0000001;
    wire inst_div = inst_div_type & funct3_100 & funct7_0000001;
    wire inst_divu = inst_div_type & funct3_101 & funct7_0000001;
    wire inst_rem = inst_div_type & funct3_110 & funct7_0000001;
    wire inst_remu = inst_div_type & funct3_111 & funct7_0000001;
    wire inst_nop = (inst == `INST_NOP);
    wire inst_wfi = (inst == `INST_WFI);
    wire inst_mret = (inst == `INST_MRET);
    wire inst_dret = (inst == `INST_DRET);
    wire inst_sret = (inst == 32'h10200073);
    wire inst_sfence_vma = opcode_1110011 & funct3_000 & (funct7 == 7'b0001001);
`ifdef ALKAID_ENABLE_A
    wire amo_width_w = funct3_010;
    wire amo_width_d = `HAS_A_RV64 & funct3_011;
    wire inst_amo_width_valid = amo_width_w | amo_width_d;
    wire inst_lr = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                   (funct5 == 5'b00010) & rs2_00000;
    wire inst_sc = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                   (funct5 == 5'b00011);
    wire inst_amoswap = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                        (funct5 == 5'b00001);
    wire inst_amoadd = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                       (funct5 == 5'b00000);
    wire inst_amoxor = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                       (funct5 == 5'b00100);
    wire inst_amoand = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                       (funct5 == 5'b01100);
    wire inst_amoor = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                      (funct5 == 5'b01000);
    wire inst_amomin = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                       (funct5 == 5'b10000);
    wire inst_amomax = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                       (funct5 == 5'b10100);
    wire inst_amominu = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                        (funct5 == 5'b11000);
    wire inst_amomaxu = `HAS_A & opcode_0101111 & inst_amo_width_valid &
                        (funct5 == 5'b11100);
    wire inst_type_amo_rmw = inst_amoswap | inst_amoadd | inst_amoxor |
                             inst_amoand | inst_amoor | inst_amomin |
                             inst_amomax | inst_amominu | inst_amomaxu;
    wire inst_type_atomic = inst_lr | inst_sc | inst_type_amo_rmw;
    wire inst_amo_d = inst_type_atomic & amo_width_d;
    wire inst_amo_w = inst_type_atomic & amo_width_w;
`else
    wire inst_amo_width_valid = 1'b0;
    wire inst_lr = 1'b0;
    wire inst_sc = 1'b0;
    wire inst_amoswap = 1'b0;
    wire inst_amoadd = 1'b0;
    wire inst_amoxor = 1'b0;
    wire inst_amoand = 1'b0;
    wire inst_amoor = 1'b0;
    wire inst_amomin = 1'b0;
    wire inst_amomax = 1'b0;
    wire inst_amominu = 1'b0;
    wire inst_amomaxu = 1'b0;
    wire inst_type_amo_rmw = 1'b0;
    wire inst_type_atomic = 1'b0;
    wire inst_amo_d = 1'b0;
    wire inst_amo_w = 1'b0;
`endif

    // 将指令分类 - 提前计算常用指令类型分组，避免重复判断
    wire inst_type_load = inst_lb | inst_lh | inst_lw | inst_lbu | inst_lhu | inst_lwu | inst_ld;
    wire inst_type_store = inst_sb | inst_sh | inst_sw | inst_sd;
    wire inst_type_branch = inst_beq | inst_bne | inst_blt | inst_bge | inst_bltu | inst_bgeu;
    wire inst_type_op_imm = inst_addi | inst_slti | inst_sltiu | inst_xori | inst_ori | inst_andi |
                            inst_slli | inst_srli | inst_srai;
    wire inst_type_op = inst_add | inst_sub | inst_sll | inst_slt | inst_sltu | inst_xor |
                        inst_srl | inst_sra | inst_or | inst_and;
    wire inst_type_op_imm_32 = inst_addiw | inst_slliw | inst_srliw | inst_sraiw;
    wire inst_type_op_32 = inst_addw | inst_subw | inst_sllw | inst_srlw | inst_sraw;
    wire inst_type_op_imm_zba = inst_slli_uw;
    wire inst_type_op_zba = inst_add_uw | inst_sh1add | inst_sh2add | inst_sh3add |
                             inst_sh1add_uw | inst_sh2add_uw | inst_sh3add_uw;
    wire inst_type_op_imm_zbb = inst_clz | inst_ctz | inst_cpop |
                                inst_clzw | inst_ctzw | inst_cpopw |
                                inst_orc_b | inst_rev8 | inst_rori | inst_roriw |
                                inst_sext_b | inst_sext_h | inst_zext_h;
    wire inst_type_op_zbb = inst_andn | inst_orn | inst_xnor |
                            inst_min | inst_max | inst_minu | inst_maxu |
                            inst_rol | inst_ror | inst_rolw | inst_rorw;
    wire inst_type_op_zbs = inst_bset | inst_bext | inst_bclr | inst_binv;
    wire inst_type_op_imm_zbs = inst_bseti | inst_bexti | inst_bclri | inst_binvi;
    wire inst_type_op_mul_low = 1'b0;
    wire inst_type_csr = inst_csrrw | inst_csrrs | inst_csrrc | inst_csrrwi | inst_csrrsi | inst_csrrci;
    wire unsupported_csr = inst_type_csr && !`MISA_S_SUPPORT && (inst[29:28] == 2'b01);

    // 优化乘除法类型指令判断，避免重复逻辑
    wire inst_type_mul = inst_mul | inst_mulh | inst_mulhsu | inst_mulhu;
    wire inst_type_div = inst_div | inst_divu | inst_rem | inst_remu;
    wire inst_type_muldiv = inst_type_mul | inst_type_div;

    // 立即数指令分组
    wire inst_i_type = inst_addi | inst_addiw | inst_slti | inst_sltiu | inst_xori | inst_ori | inst_andi | inst_type_load | inst_jalr;
    wire inst_shift_i_type = inst_slli | inst_srli | inst_srai | inst_slli_uw | inst_rori |
                             inst_bseti | inst_bexti | inst_bclri | inst_binvi;
    wire inst_shiftw_i_type = inst_slliw | inst_srliw | inst_sraiw | inst_roriw;
    wire inst_csr_i_type = inst_csrrwi | inst_csrrsi | inst_csrrci;

    // 立即数控制信号优化
    wire inst_sel_u_imm = inst_lui | inst_auipc;
    wire inst_sel_j_imm = inst_jal;
    wire inst_sel_jr_imm = inst_jalr;
    wire inst_sel_b_imm = inst_type_branch;
    wire inst_sel_s_imm = inst_type_store;
    wire inst_sel_i_imm = inst_i_type;
    wire inst_sel_csr_imm = inst_csr_i_type;
    wire inst_sel_shift_imm = inst_shift_i_type;
    wire inst_sel_shiftw_imm = inst_shiftw_i_type;

    // 立即数选择
    assign dec_imm_o = ({`REG_DATA_WIDTH{inst_sel_u_imm}} & inst_u_type_imm) |
                       ({`REG_DATA_WIDTH{inst_sel_j_imm}} & inst_j_type_imm) |
                       ({`REG_DATA_WIDTH{inst_sel_jr_imm}} & inst_jr_type_imm) |
                       ({`REG_DATA_WIDTH{inst_sel_b_imm}} & inst_b_type_imm) |
                       ({`REG_DATA_WIDTH{inst_sel_s_imm}} & inst_s_type_imm) |
                       ({`REG_DATA_WIDTH{inst_sel_i_imm}} & inst_i_type_imm) |
                       ({`REG_DATA_WIDTH{inst_sel_csr_imm}} & inst_csr_type_imm) |
                       ({`REG_DATA_WIDTH{inst_sel_shift_imm}} & inst_shift_type_imm) |
                       ({`REG_DATA_WIDTH{inst_sel_shiftw_imm}} & inst_shiftw_type_imm);

    wire [`DECINFO_ALU_BUS_WIDTH-1:0] dec_alu_info_bus;
    assign dec_alu_info_bus[`DECINFO_GRP_BUS]    = `DECINFO_GRP_ALU;
    assign dec_alu_info_bus[`DECINFO_ALU_LUI]    = inst_lui;
    assign dec_alu_info_bus[`DECINFO_ALU_AUIPC]  = inst_auipc;
    assign dec_alu_info_bus[`DECINFO_ALU_ADD]    = inst_add | inst_addi | inst_addw | inst_addiw | inst_add_uw;
    assign dec_alu_info_bus[`DECINFO_ALU_SUB]    = inst_sub | inst_subw;
    assign dec_alu_info_bus[`DECINFO_ALU_SLL]    = inst_sll | inst_slli | inst_sllw | inst_slliw | inst_slli_uw;
    assign dec_alu_info_bus[`DECINFO_ALU_SLT]    = inst_slt | inst_slti;
    assign dec_alu_info_bus[`DECINFO_ALU_SLTU]   = inst_sltu | inst_sltiu;
    assign dec_alu_info_bus[`DECINFO_ALU_XOR]    = (inst_xor | inst_xori);
    assign dec_alu_info_bus[`DECINFO_ALU_SRL]    = inst_srl | inst_srli | inst_srlw | inst_srliw;
    assign dec_alu_info_bus[`DECINFO_ALU_SRA]    = inst_sra | inst_srai | inst_sraw | inst_sraiw;
    assign dec_alu_info_bus[`DECINFO_ALU_OR]     = inst_or | inst_ori;
    assign dec_alu_info_bus[`DECINFO_ALU_AND]    = inst_and | inst_andi;
    assign dec_alu_info_bus[`DECINFO_ALU_OP2IMM] = opcode_0010011 | opcode_0011011 | inst_lui | inst_auipc;
    assign dec_alu_info_bus[`DECINFO_ALU_OP1PC]  = inst_auipc;
    assign dec_alu_info_bus[`DECINFO_ALU_WORD]   = inst_addiw | inst_slliw | inst_srliw | inst_sraiw |
                                                   inst_addw | inst_subw | inst_sllw | inst_srlw | inst_sraw |
                                                   inst_clzw | inst_ctzw | inst_cpopw |
                                                   inst_rolw | inst_rorw | inst_roriw;
    assign dec_alu_info_bus[`DECINFO_ALU_ZEXT32] = inst_slli_uw | inst_add_uw |
                                                   inst_sh1add_uw | inst_sh2add_uw | inst_sh3add_uw;
    assign dec_alu_info_bus[`DECINFO_ALU_SH1ADD] = inst_sh1add | inst_sh1add_uw;
    assign dec_alu_info_bus[`DECINFO_ALU_SH2ADD] = inst_sh2add | inst_sh2add_uw;
    assign dec_alu_info_bus[`DECINFO_ALU_SH3ADD] = inst_sh3add | inst_sh3add_uw;
    assign dec_alu_info_bus[`DECINFO_ALU_ANDN]   = inst_andn;
`ifdef ALKAID_ENABLE_ZBB
    assign dec_alu_info_bus[`DECINFO_ALU_ORN]    = inst_orn;
    assign dec_alu_info_bus[`DECINFO_ALU_XNOR]   = inst_xnor;
    assign dec_alu_info_bus[`DECINFO_ALU_CLZ]    = inst_clz | inst_clzw;
    assign dec_alu_info_bus[`DECINFO_ALU_CTZ]    = inst_ctz | inst_ctzw;
    assign dec_alu_info_bus[`DECINFO_ALU_CPOP]   = inst_cpop | inst_cpopw;
`endif
    assign dec_alu_info_bus[`DECINFO_ALU_MIN]    = inst_min;
    assign dec_alu_info_bus[`DECINFO_ALU_MAX]    = inst_max;
    assign dec_alu_info_bus[`DECINFO_ALU_MINU]   = inst_minu;
    assign dec_alu_info_bus[`DECINFO_ALU_MAXU]   = inst_maxu;
`ifdef ALKAID_ENABLE_ZBB
    assign dec_alu_info_bus[`DECINFO_ALU_SEXT_B] = inst_sext_b;
`endif
    assign dec_alu_info_bus[`DECINFO_ALU_SEXT_H] = inst_sext_h;
    assign dec_alu_info_bus[`DECINFO_ALU_ZEXT_H] = inst_zext_h;
`ifdef ALKAID_ENABLE_ZBB
    assign dec_alu_info_bus[`DECINFO_ALU_ORC_B]  = inst_orc_b;
    assign dec_alu_info_bus[`DECINFO_ALU_REV8]   = inst_rev8;
    assign dec_alu_info_bus[`DECINFO_ALU_ROL]    = inst_rol | inst_rolw;
    assign dec_alu_info_bus[`DECINFO_ALU_ROR]    = inst_ror | inst_rorw | inst_rori | inst_roriw;
`endif
    assign dec_alu_info_bus[`DECINFO_ALU_BSET]   = inst_bset | inst_bseti;
    assign dec_alu_info_bus[`DECINFO_ALU_BEXT]   = inst_bext | inst_bexti;
    assign dec_alu_info_bus[`DECINFO_ALU_BCLR]   = inst_bclr | inst_bclri;
    assign dec_alu_info_bus[`DECINFO_ALU_BINV]   = inst_binv | inst_binvi;

    wire [`DECINFO_BJP_BUS_WIDTH-1:0] dec_bjp_info_bus;
    assign dec_bjp_info_bus[`DECINFO_GRP_BUS]    = `DECINFO_GRP_BJP;
    assign dec_bjp_info_bus[`DECINFO_BJP_JUMP]   = inst_jal | inst_jalr;
    assign dec_bjp_info_bus[`DECINFO_BJP_BEQ]    = inst_beq;
    assign dec_bjp_info_bus[`DECINFO_BJP_BNE]    = inst_bne;
    assign dec_bjp_info_bus[`DECINFO_BJP_BLT]    = inst_blt;
    assign dec_bjp_info_bus[`DECINFO_BJP_BGE]    = inst_bge;
    assign dec_bjp_info_bus[`DECINFO_BJP_BLTU]   = inst_bltu;
    assign dec_bjp_info_bus[`DECINFO_BJP_BGEU]   = inst_bgeu;
    assign dec_bjp_info_bus[`DECINFO_BJP_OP1RS1] = inst_jalr;

    wire [`DECINFO_MULDIV_BUS_WIDTH-1:0] dec_muldiv_info_bus;
    assign dec_muldiv_info_bus[`DECINFO_GRP_BUS]       = `DECINFO_GRP_MULDIV;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_MUL]    = inst_mul;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_MULH]   = inst_mulh | inst_mulw;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_MULHSU] = inst_mulhsu;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_MULHU]  = inst_mulhu;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_DIV]    = inst_div;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_DIVU]   = inst_divu;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_REM]    = inst_rem;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_REMU]   = inst_remu;

    assign dec_muldiv_info_bus[`DECINFO_MULDIV_OP_MUL] = inst_type_mul;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_OP_DIV] = inst_type_div;
    assign dec_muldiv_info_bus[`DECINFO_MULDIV_WORD]   = inst_mulw | inst_divw | inst_divuw | inst_remw | inst_remuw;

    wire [`DECINFO_CSR_BUS_WIDTH-1:0] dec_csr_info_bus;
    assign dec_csr_info_bus[`DECINFO_GRP_BUS]     = `DECINFO_GRP_CSR;
    assign dec_csr_info_bus[`DECINFO_CSR_CSRRW]   = inst_csrrw | inst_csrrwi;
    assign dec_csr_info_bus[`DECINFO_CSR_CSRRS]   = inst_csrrs | inst_csrrsi;
    assign dec_csr_info_bus[`DECINFO_CSR_CSRRC]   = inst_csrrc | inst_csrrci;
    assign dec_csr_info_bus[`DECINFO_CSR_RS1IMM]  = inst_csrrwi | inst_csrrsi | inst_csrrci;
    assign dec_csr_info_bus[`DECINFO_CSR_CSRADDR] = inst[31:20];

    wire [`DECINFO_MEM_BUS_WIDTH-1:0] dec_mem_info_bus;
    assign dec_mem_info_bus[`DECINFO_GRP_BUS]      = `DECINFO_GRP_MEM;
    assign dec_mem_info_bus[`DECINFO_MEM_LB]       = inst_lb;
    assign dec_mem_info_bus[`DECINFO_MEM_LH]       = inst_lh;
`ifdef ALKAID_ENABLE_A
    assign dec_mem_info_bus[`DECINFO_MEM_LW]       = inst_lw | inst_amo_w;
`else
    assign dec_mem_info_bus[`DECINFO_MEM_LW]       = inst_lw;
`endif
    assign dec_mem_info_bus[`DECINFO_MEM_LBU]      = inst_lbu;
    assign dec_mem_info_bus[`DECINFO_MEM_LHU]      = inst_lhu;
    assign dec_mem_info_bus[`DECINFO_MEM_LWU]      = inst_lwu;
`ifdef ALKAID_ENABLE_A
    assign dec_mem_info_bus[`DECINFO_MEM_LD]       = inst_ld | inst_amo_d;
`else
    assign dec_mem_info_bus[`DECINFO_MEM_LD]       = inst_ld;
`endif
    assign dec_mem_info_bus[`DECINFO_MEM_SB]       = inst_sb;
    assign dec_mem_info_bus[`DECINFO_MEM_SH]       = inst_sh;
`ifdef ALKAID_ENABLE_A
    assign dec_mem_info_bus[`DECINFO_MEM_SW]       = inst_sw | (inst_amo_w & ~inst_lr);
    assign dec_mem_info_bus[`DECINFO_MEM_SD]       = inst_sd | (inst_amo_d & ~inst_lr);
`else
    assign dec_mem_info_bus[`DECINFO_MEM_SW]       = inst_sw;
    assign dec_mem_info_bus[`DECINFO_MEM_SD]       = inst_sd;
`endif
    // 直接使用之前定义的类型信号
`ifdef ALKAID_ENABLE_A
    assign dec_mem_info_bus[`DECINFO_MEM_OP_LOAD]  = inst_type_load | inst_lr | inst_type_amo_rmw;
    assign dec_mem_info_bus[`DECINFO_MEM_OP_STORE] = inst_type_store | inst_sc | inst_type_amo_rmw;
    assign dec_mem_info_bus[`DECINFO_MEM_WORD64]   = inst_lwu | inst_ld | inst_sd | inst_amo_d;
    assign dec_mem_info_bus[`DECINFO_MEM_AMO]      = inst_type_atomic;
    assign dec_mem_info_bus[`DECINFO_MEM_LR]       = inst_lr;
    assign dec_mem_info_bus[`DECINFO_MEM_SC]       = inst_sc;
    assign dec_mem_info_bus[`DECINFO_MEM_AMOSWAP]  = inst_amoswap;
    assign dec_mem_info_bus[`DECINFO_MEM_AMOADD]   = inst_amoadd;
    assign dec_mem_info_bus[`DECINFO_MEM_AMOXOR]   = inst_amoxor;
    assign dec_mem_info_bus[`DECINFO_MEM_AMOAND]   = inst_amoand;
    assign dec_mem_info_bus[`DECINFO_MEM_AMOOR]    = inst_amoor;
    assign dec_mem_info_bus[`DECINFO_MEM_AMOMIN]   = inst_amomin;
    assign dec_mem_info_bus[`DECINFO_MEM_AMOMAX]   = inst_amomax;
    assign dec_mem_info_bus[`DECINFO_MEM_AMOMINU]  = inst_amominu;
    assign dec_mem_info_bus[`DECINFO_MEM_AMOMAXU]  = inst_amomaxu;
    assign dec_mem_info_bus[`DECINFO_MEM_AMO_D]    = inst_amo_d;
`else
    assign dec_mem_info_bus[`DECINFO_MEM_OP_LOAD]  = inst_type_load;
    assign dec_mem_info_bus[`DECINFO_MEM_OP_STORE] = inst_type_store;
    assign dec_mem_info_bus[`DECINFO_MEM_WORD64]   = inst_lwu | inst_ld | inst_sd;
`endif

    wire [`DECINFO_SYS_BUS_WIDTH-1:0] dec_sys_info_bus;
    assign dec_sys_info_bus[`DECINFO_GRP_BUS]    = `DECINFO_GRP_SYS;
    assign dec_sys_info_bus[`DECINFO_SYS_ECALL]  = inst_ecall;
    assign dec_sys_info_bus[`DECINFO_SYS_EBREAK] = inst_ebreak;
    assign dec_sys_info_bus[`DECINFO_SYS_NOP]    = inst_nop | inst_wfi;  // WFI作为NOP处理
    assign dec_sys_info_bus[`DECINFO_SYS_MRET]   = inst_mret;
    assign dec_sys_info_bus[`DECINFO_SYS_DRET]   = inst_dret;
    assign dec_sys_info_bus[`DECINFO_SYS_FENCE]  = inst_fence | inst_fence_i;

    // 操作码逻辑优化
    wire op_alu = inst_lui | inst_auipc | inst_type_op_imm | inst_type_op |
                  inst_type_op_imm_32 | inst_type_op_32 | inst_type_op_imm_zba | inst_type_op_zba |
                  inst_type_op_imm_zbb | inst_type_op_zbb | inst_type_op_zbs |
                  inst_type_op_imm_zbs;
    wire op_bjp = inst_jal | inst_jalr | inst_type_branch;
    wire op_muldiv = inst_type_muldiv;
    wire op_csr = inst_type_csr && !unsupported_csr;
    wire op_sys = inst_ebreak | inst_ecall | inst_nop | inst_wfi | inst_mret | inst_fence | inst_fence_i | inst_dret;
    wire op_mem = inst_type_load | inst_type_store | inst_type_atomic;
    wire valid_inst = op_alu | op_bjp | op_muldiv | op_csr | op_sys | op_mem;

    wire [`DECINFO_WIDTH-1:0] dec_alu_info_ext    = dec_alu_info_bus;
    wire [`DECINFO_WIDTH-1:0] dec_bjp_info_ext    = dec_bjp_info_bus;
    wire [`DECINFO_WIDTH-1:0] dec_muldiv_info_ext = dec_muldiv_info_bus;
    wire [`DECINFO_WIDTH-1:0] dec_csr_info_ext    = dec_csr_info_bus;
    wire [`DECINFO_WIDTH-1:0] dec_mem_info_ext    = dec_mem_info_bus;
    wire [`DECINFO_WIDTH-1:0] dec_sys_info_ext    = dec_sys_info_bus;

    assign dec_info_bus_o = ({`DECINFO_WIDTH{op_alu}} & dec_alu_info_ext) |
                            ({`DECINFO_WIDTH{op_bjp}} & dec_bjp_info_ext) |
                            ({`DECINFO_WIDTH{op_muldiv}} & dec_muldiv_info_ext) |
                            ({`DECINFO_WIDTH{op_csr}} & dec_csr_info_ext) |
                            ({`DECINFO_WIDTH{op_mem}} & dec_mem_info_ext) |
                            ({`DECINFO_WIDTH{op_sys}} & dec_sys_info_ext);


    // 是否需要访问rs1寄存器 - 优化为使用指令类型判断
    wire access_rs1 = (~inst_lui) & (~inst_auipc) & (~inst_jal) & 
                      (~inst_ecall) & (~inst_ebreak) & (~inst_csr_i_type) & 
                      (~inst_nop) & (~inst_wfi) & (~inst_fence) & (~inst_fence_i) & (~inst_mret);

    assign reg1_raddr_o = access_rs1 ? rs1 : 5'h0;
    assign rs1_re_o     = access_rs1 && (rs1 != 0);

    // 是否需要访问rs2寄存器
    wire access_rs2 = inst_type_op | inst_type_op_32 | inst_type_op_zba | inst_type_op_zbb |
                      inst_type_op_zbs |
                      inst_type_muldiv | inst_type_store | inst_type_branch |
                      inst_sc | inst_type_amo_rmw;

    assign reg2_raddr_o = access_rs2 ? rs2 : 5'h0;
    assign rs2_re_o     = access_rs2 && (rs2 != 0);

    // 是否需要访问rd寄存器，优化逻辑：
    // 1. 只有真正需要写回的指令才会置位access_rd
    // 2. 当rd=x0时不进行写回操作（RISC-V架构规定）
    wire rd_not_zero = (rd != 5'h0);
    wire access_rd = (inst_lui | inst_auipc | inst_jal | inst_jalr | 
                     inst_type_load | inst_type_op_imm | inst_type_op_imm_32 | inst_type_op |
                     inst_type_op_32 | inst_type_op_imm_zba | inst_type_op_zba |
                     inst_type_op_imm_zbb | inst_type_op_zbb | inst_type_op_zbs |
                     inst_type_op_imm_zbs |
                     inst_type_muldiv | inst_type_atomic |
                     op_csr) & rd_not_zero;

    assign reg_waddr_o = access_rd ? rd : 5'h0;
    assign reg_we_o    = access_rd;

    assign csr_we_o    = op_csr;

    // 增加对非法移位量和RV64专属指令的检测
    wire rv32_illegal_64_opcode = !`IS_RV64 & (
        opcode_0011011 |
        opcode_0111011 |
        (opcode_0000011 & (funct3_011 | funct3_110)) |
        (opcode_0100011 & funct3_011) |
        (opcode_0101111 & funct3_011)
    );
`ifdef ALKAID_ENABLE_A
    wire amo_illegal = opcode_0101111 &&
                       (!inst_amo_width_valid ||
                        ((funct5 == 5'b00010) && !rs2_00000) ||
                        !(inst_lr | inst_sc | inst_type_amo_rmw));
`else
    wire amo_illegal = 1'b0;
`endif
    wire rv32_opimm_zbb_special = inst_clz | inst_ctz | inst_cpop |
                                  inst_orc_b | inst_rev8 | inst_rori |
                                  inst_sext_b | inst_sext_h;
    wire rv32_opimm_zbs_special = inst_bseti | inst_bexti | inst_bclri | inst_binvi;
    wire slli_illegal_shamt = !`IS_RV64 & opcode_0010011 & funct3_001 &
                              ~(funct7_0000000 | rv32_opimm_zbb_special | rv32_opimm_zbs_special);
    wire sri_illegal_shamt = !`IS_RV64 & opcode_0010011 & funct3_101 &
                             ~(funct7_0000000 | funct7_0100000 |
                               rv32_opimm_zbb_special | rv32_opimm_zbs_special);
    wire rv64_opimm_zbb_special = inst_clz | inst_ctz | inst_cpop |
                                  inst_orc_b | inst_rev8 | inst_rori |
                                  inst_sext_b | inst_sext_h;
    wire rv64_shift_illegal = `IS_RV64 & opcode_0010011 &
                              ~(rv64_opimm_zbb_special | inst_bseti | inst_bexti |
                                inst_bclri | inst_binvi) &
                              ((funct3_001 & ~funct6_000000) |
                               (funct3_101 & ~(funct6_000000 | funct6_010000)));

    // 增加非法指令检测输出
    assign illegal_inst_o = (
        (inst_valid_i && !valid_inst)
        || rv32_illegal_64_opcode
        || slli_illegal_shamt
        || sri_illegal_shamt
        || rv64_shift_illegal
        || amo_illegal
        || unsupported_csr
        || (!`MISA_S_SUPPORT && (inst_sret || inst_sfence_vma))
    );

    // ex_info_bus_o类型编码
    assign ex_info_bus_o =
        op_alu        ? `EX_INFO_ALU   :
        inst_type_mul ? `EX_INFO_MUL   :
        inst_type_div ? `EX_INFO_DIV   :
        op_csr        ? `EX_INFO_CSR   :
        op_bjp        ? `EX_INFO_BJP   :
        (inst_type_load | inst_type_atomic) ? `EX_INFO_LOAD :
        `EX_INFO_OTHER; // 默认设置为其他类型

endmodule
