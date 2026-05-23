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

// 算术逻辑单元 - 采用复用设计
module exu_alu (
    input wire clk,   // 添加时钟信号
    input wire rst_n,

    // ALU
    input  wire                        req_alu_i,
    input  wire                        hazard_stall_i,  // 来自HDU的冒险暂停信号
    input  wire [ `REG_DATA_WIDTH-1:0] alu_op1_i,
    input  wire [ `REG_DATA_WIDTH-1:0] alu_op2_i,
    input  wire [   `ALU_OP_WIDTH-1:0] alu_op_info_i,   // 统一的ALU操作信息信号
    input  wire [                 4:0] alu_rd_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,     // ALU指令ID
    // 前递控制信号
    input  wire                        alu_pass_op1_i,
    input  wire                        alu_pass_op2_i,
    // 握手信号和控制
    input  wire                        wb_ready_i,      // 写回单元准备好接收ALU结果
    input  wire                        reg_we_i,        // ALU结果写回寄存器使能
    output wire                        alu_stall_o,     // ALU暂停信号

    // 中断信号
    input wire int_assert_i,

    // misaligned_fetch输入信号
    input wire misaligned_fetch_i,

    // 结果输出
    output wire [ `REG_DATA_WIDTH-1:0] result_o,
    output wire                        reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,   // 输出指令ID
    output wire [ `REG_DATA_WIDTH-1:0] alu_result_bypass_o  // ALU结果旁路输出
);

    localparam int SHAMT_WIDTH = (`REG_DATA_WIDTH == 64) ? 6 : 5;

    // 增加写回数据寄存器
    reg [`REG_DATA_WIDTH-1:0] last_result_reg;

    // ALU操作数选择 - 支持前递
    wire [`REG_DATA_WIDTH-1:0] mux_op1 = alu_pass_op1_i ? last_result_reg : alu_op1_i;
    wire [`REG_DATA_WIDTH-1:0] mux_op2 = alu_pass_op2_i ? last_result_reg : alu_op2_i;

    // ALU运算类型选择(包括R与I类型)
    wire        op_add = alu_op_info_i[`ALU_OP_ADD];
    wire        op_sub = alu_op_info_i[`ALU_OP_SUB];
    wire        op_sll = alu_op_info_i[`ALU_OP_SLL];
    wire        op_slt = alu_op_info_i[`ALU_OP_SLT];
    wire        op_sltu = alu_op_info_i[`ALU_OP_SLTU];
    wire        op_xor = alu_op_info_i[`ALU_OP_XOR];
    wire        op_srl = alu_op_info_i[`ALU_OP_SRL];
    wire        op_sra = alu_op_info_i[`ALU_OP_SRA];
    wire        op_or = alu_op_info_i[`ALU_OP_OR];
    wire        op_and = alu_op_info_i[`ALU_OP_AND];
    wire        op_lui = alu_op_info_i[`ALU_OP_LUI];
    wire        op_auipc = alu_op_info_i[`ALU_OP_AUIPC];
    wire        op_jump = alu_op_info_i[`ALU_OP_JUMP];
    wire        op_word = alu_op_info_i[`ALU_OP_WORD];
    wire        op_zext32 = alu_op_info_i[`ALU_OP_ZEXT32];
    wire        op_sh1add = alu_op_info_i[`ALU_OP_SH1ADD];
    wire        op_sh2add = alu_op_info_i[`ALU_OP_SH2ADD];
    wire        op_sh3add = alu_op_info_i[`ALU_OP_SH3ADD];
    wire        op_andn = alu_op_info_i[`ALU_OP_ANDN];
    wire        op_min = alu_op_info_i[`ALU_OP_MIN];
    wire        op_max = alu_op_info_i[`ALU_OP_MAX];
    wire        op_minu = alu_op_info_i[`ALU_OP_MINU];
    wire        op_maxu = alu_op_info_i[`ALU_OP_MAXU];
    wire        op_sext_h = alu_op_info_i[`ALU_OP_SEXT_H];
    wire        op_zext_h = alu_op_info_i[`ALU_OP_ZEXT_H];
    wire        op_bset = alu_op_info_i[`ALU_OP_BSET];
    wire        op_bext = alu_op_info_i[`ALU_OP_BEXT];
    wire        op_mul = alu_op_info_i[`ALU_OP_MUL];

    wire [`REG_DATA_WIDTH-1:0] zext32_op1;
    generate
        if (`REG_DATA_WIDTH == 64) begin : gen_zext32_64
            assign zext32_op1 = {32'b0, mux_op1[31:0]};
        end else begin : gen_zext32_32
            assign zext32_op1 = mux_op1;
        end
    endgenerate

    wire [`REG_DATA_WIDTH-1:0] alu_op1 = op_zext32 ? zext32_op1 : mux_op1;

    wire [SHAMT_WIDTH-1:0] shamt = mux_op2[SHAMT_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] addsub_res = op_sub ? (alu_op1 - mux_op2) : (alu_op1 + mux_op2);
    wire [`REG_DATA_WIDTH-1:0] xor_res = alu_op1 ^ mux_op2;
    wire [`REG_DATA_WIDTH-1:0] or_res = alu_op1 | mux_op2;
    wire [`REG_DATA_WIDTH-1:0] and_res = alu_op1 & mux_op2;
    wire [`REG_DATA_WIDTH-1:0] andn_res = alu_op1 & ~mux_op2;
    wire [`REG_DATA_WIDTH-1:0] sll_res = alu_op1 << shamt;
    wire [`REG_DATA_WIDTH-1:0] srl_res = alu_op1 >> shamt;
    wire [`REG_DATA_WIDTH-1:0] sra_res = $signed(alu_op1) >>> shamt;
    wire [`REG_DATA_WIDTH-1:0] slt_res = {{(`REG_DATA_WIDTH-1){1'b0}}, ($signed(alu_op1) < $signed(mux_op2))};
    wire [`REG_DATA_WIDTH-1:0] sltu_res = {{(`REG_DATA_WIDTH-1){1'b0}}, (alu_op1 < mux_op2)};
    wire [`REG_DATA_WIDTH-1:0] sh1add_res = (alu_op1 << 1) + mux_op2;
    wire [`REG_DATA_WIDTH-1:0] sh2add_res = (alu_op1 << 2) + mux_op2;
    wire [`REG_DATA_WIDTH-1:0] sh3add_res = (alu_op1 << 3) + mux_op2;
    wire signed [`REG_DATA_WIDTH-1:0] signed_op1 = alu_op1;
    wire signed [`REG_DATA_WIDTH-1:0] signed_op2 = mux_op2;
    wire [`REG_DATA_WIDTH-1:0] min_res = (signed_op1 < signed_op2) ? alu_op1 : mux_op2;
    wire [`REG_DATA_WIDTH-1:0] max_res = (signed_op1 < signed_op2) ? mux_op2 : alu_op1;
    wire [`REG_DATA_WIDTH-1:0] minu_res = (alu_op1 < mux_op2) ? alu_op1 : mux_op2;
    wire [`REG_DATA_WIDTH-1:0] maxu_res = (alu_op1 < mux_op2) ? mux_op2 : alu_op1;
    wire [`REG_DATA_WIDTH-1:0] sext_h_res = {{(`REG_DATA_WIDTH-16){alu_op1[15]}}, alu_op1[15:0]};
    wire [`REG_DATA_WIDTH-1:0] zext_h_res = {{(`REG_DATA_WIDTH-16){1'b0}}, alu_op1[15:0]};
    wire [`REG_DATA_WIDTH-1:0] bset_res = alu_op1 | (`REG_DATA_WIDTH'h1 << shamt);
    wire [`REG_DATA_WIDTH-1:0] bext_res = {{(`REG_DATA_WIDTH-1){1'b0}}, ((alu_op1 >> shamt) & `REG_DATA_WIDTH'h1)};
    wire [`REG_DATA_WIDTH-1:0] mul_res = alu_op1 * mux_op2;

    wire [31:0] word_op1 = mux_op1[31:0];
    wire [31:0] word_op2 = mux_op2[31:0];
    wire [4:0]  word_shamt = mux_op2[4:0];
    wire [31:0] word_addsub_res = op_sub ? (word_op1 - word_op2) : (word_op1 + word_op2);
    wire [31:0] word_sll_res = word_op1 << word_shamt;
    wire [31:0] word_srl_res = word_op1 >> word_shamt;
    wire [31:0] word_sra_res = $signed(word_op1) >>> word_shamt;
    wire [31:0] word_mul_res = word_op1 * word_op2;
    wire [31:0] word_res32 =
        op_mul ? word_mul_res :
        op_sll ? word_sll_res :
        op_srl ? word_srl_res :
        op_sra ? word_sra_res :
        word_addsub_res;
    wire [`REG_DATA_WIDTH-1:0] word_res = (`REG_DATA_WIDTH == 64) ? {{32{word_res32[31]}}, word_res32} : word_res32;

    wire [`REG_DATA_WIDTH-1:0] normal_res =
        op_sh1add ? sh1add_res :
        op_sh2add ? sh2add_res :
        op_sh3add ? sh3add_res :
        op_andn ? andn_res :
        op_min ? min_res :
        op_max ? max_res :
        op_minu ? minu_res :
        op_maxu ? maxu_res :
        op_sext_h ? sext_h_res :
        op_zext_h ? zext_h_res :
        op_bset ? bset_res :
        op_bext ? bext_res :
        op_mul ? mul_res :
        (op_add | op_sub | op_auipc | op_jump) ? addsub_res :
        op_xor  ? xor_res :
        op_or   ? or_res :
        op_and  ? and_res :
        op_sll  ? sll_res :
        op_srl  ? srl_res :
        op_sra  ? sra_res :
        op_slt  ? slt_res :
        op_sltu ? sltu_res :
        op_lui  ? mux_op2 :
        `ZeroWord;

    wire [`REG_DATA_WIDTH-1:0] alu_res =
        ((int_assert_i == `INT_ASSERT) || !req_alu_i) ? `ZeroWord :
        op_word ? word_res : normal_res;

    // 所有算术逻辑操作都需要写回寄存器
    // 如果misaligned_fetch_i为1，则忽略op_jump
    wire alu_r_we = !(int_assert_i) && (req_alu_i) && reg_we_i;

    // 目标寄存器地址逻辑
    wire [4:0] alu_r_waddr = (int_assert_i == `INT_ASSERT || misaligned_fetch_i) ? 5'b0 : alu_rd_i;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            last_result_reg <= '0;
        end else if (reg_we_o & wb_ready_i) begin
            last_result_reg <= alu_res;
        end
    end

    // 握手失败时输出stall信号
    assign alu_stall_o = reg_we_o & ~wb_ready_i;

    // 结果直接输出
    assign result_o    = alu_res;
    assign reg_we_o    = alu_r_we;
    assign reg_waddr_o = alu_r_waddr;
    assign commit_id_o = commit_id_i;
    assign alu_result_bypass_o = last_result_reg;  // ALU结果旁路输出

endmodule
