`include "defines.svh"

/*
 * RVC 指令展开器
 *
 * 取指级将 16 位压缩指令在此转换成内部统一使用的 32 位 RV 指令编码展开器
 * 只包含组合逻辑，因此不能保存上一条指令的状态；所有保留编码均输出 INST_NONE，
 * 交由后续非法指令处理
 *
 * 使用局部编码函数可以把立即数的位拼接集中在本模块，减少译码级重复的拼接逻辑
 * 设计目标是维持很短的组合延迟，同时避免为少量 RV64 指令复制完整译码器
 */
`default_nettype none

module rvc_decompressor #(
    parameter bit ENABLE_RV64 = 1'b0
) (
    input  wire  [15:0] inst_i, // 16 位 RVC 压缩指令输入
    output wire  [31:0] inst_o  // 解压后的 32 位标准指令输出
);
    // 提取 RVC 压缩指令公共字段与压缩寄存器索引（x8..x15）
    logic [1:0] op;
    logic [2:0] funct3;
    logic [4:0] rd;
    logic [4:0] rs1;
    logic [4:0] rs2;
    logic [4:0] rd_p;
    logic [4:0] rs1_p;
    logic [4:0] rs2_p;

    assign op     = inst_i[1:0];
    assign funct3 = inst_i[15:13];
    assign rd     = inst_i[11:7];
    assign rs1    = inst_i[11:7];
    assign rs2    = inst_i[6:2];
    assign rd_p   = {2'b01, inst_i[4:2]};
    assign rs1_p  = {2'b01, inst_i[9:7]};
    assign rs2_p  = {2'b01, inst_i[4:2]};

    // 以下函数仅负责生成标准 32 位格式，不判断指令的具体功能
    function automatic [31:0] enc_i;
        input [11:0] imm;
        input [4:0]  rs1_f;
        input [2:0]  funct3_f;
        input [4:0]  rd_f;
        input [6:0]  opcode_f;
        begin
            enc_i = {imm, rs1_f, funct3_f, rd_f, opcode_f};
        end
    endfunction

    function automatic [31:0] enc_r;
        input [6:0]  funct7_f;
        input [4:0]  rs2_f;
        input [4:0]  rs1_f;
        input [2:0]  funct3_f;
        input [4:0]  rd_f;
        input [6:0]  opcode_f;
        begin
            enc_r = {funct7_f, rs2_f, rs1_f, funct3_f, rd_f, opcode_f};
        end
    endfunction

    function automatic [31:0] enc_s;
        input [11:0] imm;
        input [4:0]  rs2_f;
        input [4:0]  rs1_f;
        input [2:0]  funct3_f;
        begin
            enc_s = {imm[11:5], rs2_f, rs1_f, funct3_f, imm[4:0], 7'b0100011};
        end
    endfunction

    function automatic [31:0] enc_b;
        input [12:0] imm;
        input [4:0]  rs2_f;
        input [4:0]  rs1_f;
        input [2:0]  funct3_f;
        begin
            enc_b = {imm[12], imm[10:5], rs2_f, rs1_f, funct3_f,
                     imm[4:1], imm[11], 7'b1100011};
        end
    endfunction

    function automatic [31:0] enc_u;
        input [19:0] imm;
        input [4:0]  rd_f;
        input [6:0]  opcode_f;
        begin
            enc_u = {imm, rd_f, opcode_f};
        end
    endfunction

    function automatic [31:0] enc_j;
        input [20:0] imm;
        input [4:0]  rd_f;
        begin
            enc_j = {imm[20], imm[10:1], imm[11], imm[19:12], rd_f, 7'b1101111};
        end
    endfunction

    // 压缩指令的立即数字段分散在不同位段，先分别拼好以减少 case 分支复杂度
    logic [11:0] imm_addi;
    assign imm_addi = {{6{inst_i[12]}}, inst_i[12], inst_i[6:2]};
    logic [11:0] imm_addi4spn;
    assign imm_addi4spn =
        {2'b00, inst_i[10:7], inst_i[12:11], inst_i[5], inst_i[6], 2'b00};
    logic [11:0] imm_addi16sp;
    assign imm_addi16sp =
        {{3{inst_i[12]}}, inst_i[4:3], inst_i[5], inst_i[2], inst_i[6], 4'b0000};
    logic [19:0] imm_lui;
    assign imm_lui =
        {{14{inst_i[12]}}, inst_i[12], inst_i[6:2]};
    logic [11:0] imm_lw;
    assign imm_lw =
        {5'b00000, inst_i[5], inst_i[12:10], inst_i[6], 2'b00};
    logic [11:0] imm_ld;
    assign imm_ld =
        {4'b0000, inst_i[6:5], inst_i[12:10], 3'b000};
    logic [11:0] imm_lwsp;
    assign imm_lwsp =
        {4'b0000, inst_i[3:2], inst_i[12], inst_i[6:4], 2'b00};
    logic [11:0] imm_ldsp;
    assign imm_ldsp =
        {3'b000, inst_i[4:2], inst_i[12], inst_i[6:5], 3'b000};
    logic [11:0] imm_swsp;
    assign imm_swsp =
        {4'b0000, inst_i[8:7], inst_i[12:9], 2'b00};
    logic [11:0] imm_sdsp;
    assign imm_sdsp =
        {3'b000, inst_i[9:7], inst_i[12:10], 3'b000};
    logic [20:0] imm_j;
    assign imm_j =
        {{9{inst_i[12]}}, inst_i[12], inst_i[8], inst_i[10:9], inst_i[6],
         inst_i[7], inst_i[2], inst_i[11], inst_i[5:3], 1'b0};
    logic [12:0] imm_b;
    assign imm_b =
        {{4{inst_i[12]}}, inst_i[12], inst_i[6:5], inst_i[2],
         inst_i[11:10], inst_i[4:3], 1'b0};
    logic [11:0] shamt;
    assign shamt =
        {6'b000000, inst_i[12], inst_i[6:2]};

    // 三个象限并行单级译码 + 顶层 4 选 1 复用，消除四层嵌套 case/if-else 导致的 8 级 LUT6 串行链
    logic [31:0] inst_q1_arith;
    logic [31:0] inst_q2_misc;

    // 预计算零判断标志，缩短嵌套条件路径
    logic addi4spn_nz;
    logic rd_nz;
    logic rd_is_sp;
    logic rs2_z;
    logic rs1_nz;
    assign addi4spn_nz = (inst_i[12:5] != 8'b0);
    assign rd_nz       = (rd != 5'd0);
    assign rd_is_sp    = (rd == 5'd2);
    assign rs2_z       = (rs2 == 5'd0);
    assign rs1_nz      = (rs1 != 5'd0);

    // 显式二叉 2:1 复用树（杜绝 Yosys 将 case 展成串行 $pmux），4:1 严格 1 级 LUT6
    function automatic [31:0] mux4(
        input [1:0]  sel,
        input [31:0] d0,
        input [31:0] d1,
        input [31:0] d2,
        input [31:0] d3
    );
        mux4 = sel[1] ? (sel[0] ? d3 : d2) : (sel[0] ? d1 : d0);
    endfunction

    // 将所有非法编码零判断（addi4spn_nz / rd_nz / rs1_nz）移至并行合法位，数据路径不再被零判断拖慢
    logic        v_q0_lo, v_q0_hi;
    logic        v_q1_lo, v_q1_hi;
    logic        v_q2_lo, v_q2_hi;
    logic        v_lo_half, v_hi_half, rvc_valid;
    logic [31:0] q0_lo, q0_hi;
    logic [31:0] q1_lo, q1_hi;
    logic [31:0] q2_lo, q2_hi;
    logic [31:0] q1_ar_lo, q1_ar_hi, inst_q1_arith_r;
    logic [31:0] q2_m_lo, q2_m_hi;
    logic [31:0] inst_lo_half, inst_hi_half;

    assign v_q0_lo = (funct3[1:0] == 2'b00) ? addi4spn_nz :
                     (funct3[1:0] == 2'b10) ? 1'b1 :
                     (funct3[1:0] == 2'b11) ? ENABLE_RV64 : 1'b0;
    assign v_q0_hi = (funct3[1:0] == 2'b10) ? 1'b1 :
                     (funct3[1:0] == 2'b11) ? ENABLE_RV64 : 1'b0;
    assign v_q1_lo = (funct3[1:0] != 2'b11) || rd_nz;
    assign v_q1_hi = !((funct3[1:0] == 2'b00) && (inst_i[11:10] == 2'b11) &&
                       inst_i[12] && (inst_i[6] || !ENABLE_RV64));
    assign v_q2_lo = (funct3[1:0] == 2'b00) ? 1'b1 :
                     (funct3[1:0] == 2'b10) ? rd_nz :
                     (funct3[1:0] == 2'b11) ? (ENABLE_RV64 && rd_nz) : 1'b0;
    assign v_q2_hi = (funct3[1:0] == 2'b00) ? (inst_i[12] || !rs2_z || rs1_nz) :
                     (funct3[1:0] == 2'b10) ? 1'b1 :
                     (funct3[1:0] == 2'b11) ? ENABLE_RV64 : 1'b0;

    assign v_lo_half = op[1] ? (op[0] ? 1'b0 : v_q2_lo) : (op[0] ? v_q1_lo : v_q0_lo);
    assign v_hi_half = op[1] ? (op[0] ? 1'b0 : v_q2_hi) : (op[0] ? v_q1_hi : v_q0_hi);
    assign rvc_valid = funct3[2] ? v_hi_half : v_lo_half;

    assign q0_lo = funct3[1] ? (funct3[0] ? enc_i(imm_ld, rs1_p, 3'b011, rd_p, 7'b0000011)
                                          : enc_i(imm_lw, rs1_p, 3'b010, rd_p, 7'b0000011))
                             : enc_i(imm_addi4spn, 5'd2, 3'b000, rd_p, 7'b0010011);
    assign q0_hi = funct3[0] ? enc_s(imm_ld, rs2_p, rs1_p, 3'b011)
                             : enc_s(imm_lw, rs2_p, rs1_p, 3'b010);

    assign q1_ar_lo = mux4(inst_i[6:5],
                           enc_r(7'b0100000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0110011),
                           enc_r(7'b0000000, rs2_p, rs1_p, 3'b100, rs1_p, 7'b0110011),
                           enc_r(7'b0000000, rs2_p, rs1_p, 3'b110, rs1_p, 7'b0110011),
                           enc_r(7'b0000000, rs2_p, rs1_p, 3'b111, rs1_p, 7'b0110011));
    assign q1_ar_hi = inst_i[5] ? enc_r(7'b0000000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0111011)
                                : enc_r(7'b0100000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0111011);
    assign inst_q1_arith_r = inst_i[12] ? q1_ar_hi : q1_ar_lo;
    assign inst_q1_arith   = mux4(inst_i[11:10],
                                  enc_i({6'b000000, inst_i[12], inst_i[6:2]}, rs1_p, 3'b101, rs1_p, 7'b0010011),
                                  enc_i({6'b010000, inst_i[12], inst_i[6:2]}, rs1_p, 3'b101, rs1_p, 7'b0010011),
                                  enc_i(imm_addi, rs1_p, 3'b111, rs1_p, 7'b0010011),
                                  inst_q1_arith_r);

    assign q1_lo = mux4(funct3[1:0],
                        enc_i(imm_addi, rs1, 3'b000, rd, 7'b0010011),
                        ENABLE_RV64 ? enc_i(imm_addi, rs1, 3'b000, rd, 7'b0011011) : enc_j(imm_j, 5'd1),
                        enc_i(imm_addi, 5'd0, 3'b000, rd, 7'b0010011),
                        rd_is_sp ? enc_i(imm_addi16sp, 5'd2, 3'b000, 5'd2, 7'b0010011)
                                 : enc_u(imm_lui, rd, 7'b0110111));
    assign q1_hi = mux4(funct3[1:0],
                        inst_q1_arith,
                        enc_j(imm_j, 5'd0),
                        enc_b(imm_b, 5'd0, rs1_p, 3'b000),
                        enc_b(imm_b, 5'd0, rs1_p, 3'b001));

    assign q2_m_lo = rs2_z ? enc_i(12'b0, rs1, 3'b000, 5'd0, 7'b1100111)
                           : enc_r(7'b0000000, rs2, 5'd0, 3'b000, rd, 7'b0110011);
    assign q2_m_hi = rs2_z ? (rs1_nz ? enc_i(12'b0, rs1, 3'b000, 5'd1, 7'b1100111) : `INST_EBREAK)
                           : enc_r(7'b0000000, rs2, rd, 3'b000, rd, 7'b0110011);
    assign inst_q2_misc = inst_i[12] ? q2_m_hi : q2_m_lo;

    assign q2_lo = funct3[1] ? (funct3[0] ? enc_i(imm_ldsp, 5'd2, 3'b011, rd, 7'b0000011)
                                          : enc_i(imm_lwsp, 5'd2, 3'b010, rd, 7'b0000011))
                             : enc_i(shamt, rs1, 3'b001, rd, 7'b0010011);
    assign q2_hi = funct3[1] ? (funct3[0] ? enc_s(imm_sdsp, rs2, 5'd2, 3'b011)
                                          : enc_s(imm_swsp, rs2, 5'd2, 3'b010))
                             : inst_q2_misc;

    logic [31:0] inst_raw;
    assign inst_lo_half = mux4(op, q0_lo, q1_lo, q2_lo, `INST_NONE);
    assign inst_hi_half = mux4(op, q0_hi, q1_hi, q2_hi, `INST_NONE);
    assign inst_raw     = funct3[2] ? inst_hi_half : inst_lo_half;
    // 非法压缩指令输出 INST_NONE(32'h0)，保证 mtval 与非法指令异常语义完全一致
    assign inst_o       = rvc_valid ? inst_raw : `INST_NONE;

endmodule

`default_nettype wire
