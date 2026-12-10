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

// ============================================================================
// 模块名称：exu_bypass_bank
// 功能说明：EXU 本地结果旁路寄存器组与条件分支快速比较单元
// 设计要点：
//   1. 寄存最近完成的 ALU（双 Bank 乒乓）、LSU 与 MUL 结果，供执行级指令直接
//      前递，缩短寄存器堆回写相关停顿。
//   2. 复用 ALU/LSU 预选数据通路给本地条件分支比较器，消除重复 2:1 选择树。
//   3. RV32 本地条件分支比较采用 4 组并行字节比较 + 两级平衡归约，缩短进位链。
// ============================================================================
module exu_bypass_bank #(
    parameter bit ENABLE_MISALIGNED_DATA      = 1'b0,                  // 非对齐访存使能
    parameter bit USE_ASSOC_BYPASS_SELECT     = ENABLE_MISALIGNED_DATA,// 结合型旁路选择树使能
    // P3/P4 复用 ALU 比较标志，仅在保留本地分支比较器时生成下方比较电路
    parameter bit ENABLE_LOCAL_BRANCH_COMPARE = 1'b1
) (
    input  logic                         clk,                     // 系统时钟
    input  logic                         rst_n,                   // 低有效异步复位

    // 各执行单元写回旁路银行的写端口
    input  logic                         alu_write_en_i,          // ALU 旁路写使能
    input  logic                         alu_write_bank_i,        // ALU 双 Bank 写选择
    input  logic [`REG_DATA_WIDTH-1:0]   alu_write_data_i,        // ALU 旁路写入数据
    input  logic                         lsu_write_en_i,          // LSU 旁路写使能
    input  logic [`REG_DATA_WIDTH-1:0]   lsu_write_data_i,        // LSU 旁路写入数据
    input  logic                         mul_write_en_i,          // MUL 旁路写使能
    input  logic [`REG_DATA_WIDTH-1:0]   mul_write_data_i,        // MUL 旁路写入数据

    // 操作数 1/2 旁路来源编码与 ALU Bank 选择
    input  logic [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_i,        // op1 旁路源（NONE/ALU/LSU/MUL）
    input  logic [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_i,        // op2 旁路源（NONE/ALU/LSU/MUL）
    input  logic                         bypass_bank_op1_i,       // op1 读取 ALU Bank 号
    input  logic                         bypass_bank_op2_i,       // op2 读取 ALU Bank 号

    // 本地条件分支比较输入
    input  logic [`REG_DATA_WIDTH-1:0]   branch_raw_op1_i,        // 未旁路分支源操作数 1
    input  logic [`REG_DATA_WIDTH-1:0]   branch_raw_op2_i,        // 未旁路分支源操作数 2
    input  logic [1:0]                   branch_compare_mode_i,   // 分支比较模式（00无/01等/10有符号小/11无符号小）
    input  logic                         branch_compare_invert_i, // 分支比较结果取反标志

    // 旁路输出与分支判定输出
    output logic [`REG_DATA_WIDTH-1:0]   bypass_data_op1_o,       // op1 旁路输出数据
    output logic [`REG_DATA_WIDTH-1:0]   bypass_data_op2_o,       // op2 旁路输出数据
    output logic [`REG_DATA_WIDTH-1:0]   lsu_bypass_data_o,       // LSU 最近一次写回旁路数据
    output logic                         cond_branch_taken_o,     // 本地条件分支跳转判定结果
    output logic                         alu_bypass_bank_o        // 当前 ALU 写 Bank 透传
);

    // ========================================================================
    // 1. 旁路打拍寄存器组（ALU 双 Bank、LSU 单 Bank、MUL 单 Bank）
    // ========================================================================
    logic [`REG_DATA_WIDTH-1:0] alu_bank0;
    logic [`REG_DATA_WIDTH-1:0] alu_bank1;
    logic [`REG_DATA_WIDTH-1:0] lsu_bank0;
    logic [7:0]                 lsu_bank0_lo;
    logic [7:0]                 lsu_bank0_byte1;
    logic [`REG_DATA_WIDTH-17:0] lsu_bank0_hi;
    logic [`REG_DATA_WIDTH-1:0] mul_bank0;

    assign alu_bypass_bank_o = alu_write_bank_i;

    always_ff @(posedge clk) begin
        if (alu_write_en_i) begin
            if (alu_write_bank_i) begin
                alu_bank1 <= alu_write_data_i;
            end else begin
                alu_bank0 <= alu_write_data_i;
            end
        end

        if (lsu_write_en_i) begin
            lsu_bank0_lo <= lsu_write_data_i[7:0];
            lsu_bank0_hi <= lsu_write_data_i[`REG_DATA_WIDTH-1:16];
        end

        if (mul_write_en_i) begin
            mul_bank0 <= mul_write_data_i;
        end
    end

    // 仅对字节 1 保留异步复位以配合浅层 LSU 读格式化路径，其余数据位免复位以节省布线资源
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lsu_bank0_byte1 <= 8'b0;
        end else if (lsu_write_en_i) begin
            lsu_bank0_byte1 <= lsu_write_data_i[15:8];
        end
    end

    assign lsu_bank0         = {lsu_bank0_hi, lsu_bank0_byte1, lsu_bank0_lo};
    assign lsu_bypass_data_o = lsu_bank0;

    // ========================================================================
    // 2. 共享预选数据通路（ALU Bank 选通与 LSU/ALU 预选复用）
    // ========================================================================
    logic [`REG_DATA_WIDTH-1:0] alu_data_op1;
    logic [`REG_DATA_WIDTH-1:0] alu_data_op2;
    logic [`REG_DATA_WIDTH-1:0] lsu_or_alu_op1;
    logic [`REG_DATA_WIDTH-1:0] lsu_or_alu_op2;

    assign alu_data_op1   = bypass_bank_op1_i ? alu_bank1 : alu_bank0;
    assign alu_data_op2   = bypass_bank_op2_i ? alu_bank1 : alu_bank0;
    assign lsu_or_alu_op1 = bypass_src_op1_i[1] ? lsu_bank0 : alu_data_op1;
    assign lsu_or_alu_op2 = bypass_src_op2_i[1] ? lsu_bank0 : alu_data_op2;

    // ========================================================================
    // 3. 本地条件分支快速比较器（复用 lsu_or_alu_op1/2，消除重复选择器）
    // ========================================================================
    generate
        if (ENABLE_LOCAL_BRANCH_COMPARE) begin : gen_local_branch_compare
            // HDU 保证 MUL->Branch 在写回前停顿，因此分支前递来源仅含 NONE/ALU/LSU
            logic [`REG_DATA_WIDTH-1:0] branch_compare_op1;
            logic [`REG_DATA_WIDTH-1:0] branch_compare_op2;
            logic                       branch_compare_eq;
            logic                       branch_compare_lt_signed;
            logic                       branch_compare_lt_unsigned;

            assign branch_compare_op1 =
                (|bypass_src_op1_i) ? lsu_or_alu_op1 : branch_raw_op1_i;
            assign branch_compare_op2 =
                (|bypass_src_op2_i) ? lsu_or_alu_op2 : branch_raw_op2_i;

            if (`REG_DATA_WIDTH == 32) begin : gen_balanced_branch_compare_rv32
                // RV32：4 字节并行比较 + 两级平衡归约，避免 32 位串行进位链
                logic [3:0] branch_byte_eq;
                logic [3:0] branch_byte_lt_unsigned;
                logic       branch_hi_eq;
                logic       branch_lo_eq;
                logic       branch_hi_lt_unsigned;
                logic       branch_lo_lt_unsigned;
                logic       branch_signs_differ;
                logic       branch_msb_byte_lt_signed;
                logic       branch_hi_lt_signed;

                assign branch_byte_eq[3] = branch_compare_op1[31:24] == branch_compare_op2[31:24];
                assign branch_byte_eq[2] = branch_compare_op1[23:16] == branch_compare_op2[23:16];
                assign branch_byte_eq[1] = branch_compare_op1[15:8]  == branch_compare_op2[15:8];
                assign branch_byte_eq[0] = branch_compare_op1[7:0]   == branch_compare_op2[7:0];

                assign branch_byte_lt_unsigned[3] = branch_compare_op1[31:24] < branch_compare_op2[31:24];
                assign branch_byte_lt_unsigned[2] = branch_compare_op1[23:16] < branch_compare_op2[23:16];
                assign branch_byte_lt_unsigned[1] = branch_compare_op1[15:8]  < branch_compare_op2[15:8];
                assign branch_byte_lt_unsigned[0] = branch_compare_op1[7:0]   < branch_compare_op2[7:0];

                assign branch_hi_eq          = branch_byte_eq[3] & branch_byte_eq[2];
                assign branch_lo_eq          = branch_byte_eq[1] & branch_byte_eq[0];
                assign branch_hi_lt_unsigned = branch_byte_lt_unsigned[3] |
                                               (branch_byte_eq[3] & branch_byte_lt_unsigned[2]);
                assign branch_lo_lt_unsigned = branch_byte_lt_unsigned[1] |
                                               (branch_byte_eq[1] & branch_byte_lt_unsigned[0]);

                assign branch_signs_differ       = branch_compare_op1[31] ^ branch_compare_op2[31];
                assign branch_msb_byte_lt_signed = branch_signs_differ ? branch_compare_op1[31] :
                                                                         branch_byte_lt_unsigned[3];
                assign branch_hi_lt_signed       = branch_msb_byte_lt_signed |
                                                   (branch_byte_eq[3] & branch_byte_lt_unsigned[2]);

                assign branch_compare_eq          = branch_hi_eq & branch_lo_eq;
                assign branch_compare_lt_unsigned = branch_hi_lt_unsigned |
                                                    (branch_hi_eq & branch_lo_lt_unsigned);
                assign branch_compare_lt_signed   = branch_hi_lt_signed |
                                                    (branch_hi_eq & branch_lo_lt_unsigned);
            end else begin : gen_legacy_branch_compare_other_width
                // RV64：通用宽度减法比较器
                logic [`REG_DATA_WIDTH:0] branch_compare_sub;
                logic                     branch_compare_signs_differ;

                assign branch_compare_sub = {1'b0, branch_compare_op1} - {1'b0, branch_compare_op2};
                assign branch_compare_signs_differ =
                    branch_compare_op1[`REG_DATA_WIDTH-1] ^ branch_compare_op2[`REG_DATA_WIDTH-1];

                assign branch_compare_eq          = ~|(branch_compare_op1 ^ branch_compare_op2);
                assign branch_compare_lt_signed   = branch_compare_signs_differ ?
                    branch_compare_op1[`REG_DATA_WIDTH-1] :
                    branch_compare_sub[`REG_DATA_WIDTH-1];
                assign branch_compare_lt_unsigned = branch_compare_sub[`REG_DATA_WIDTH];
            end

            // 6 输入单级 LUT6 完成模式选择与可选取反
            logic cond_branch_taken;
            always_comb begin
                unique case (branch_compare_mode_i)
                    2'b01:   cond_branch_taken = branch_compare_eq          ^ branch_compare_invert_i;
                    2'b10:   cond_branch_taken = branch_compare_lt_signed   ^ branch_compare_invert_i;
                    2'b11:   cond_branch_taken = branch_compare_lt_unsigned ^ branch_compare_invert_i;
                    default: cond_branch_taken = 1'b0;
                endcase
            end
            assign cond_branch_taken_o = cond_branch_taken;
        end else begin : gen_no_local_branch_compare
            assign cond_branch_taken_o = 1'b0;
        end
    endgenerate

    // ========================================================================
    // 4. 操作数 1/2 最终旁路数据选择
    // ========================================================================
    generate
        if (USE_ASSOC_BYPASS_SELECT) begin : gen_assoc_bypass_select
            // 结合型 2 级选择树，复用 lsu_or_alu_op1/2 降低非对齐配置路径拥塞
            logic [`REG_DATA_WIDTH-1:0] src1_op1_data;
            logic [`REG_DATA_WIDTH-1:0] src1_op2_data;

            assign src1_op1_data     = bypass_src_op1_i[1] ? mul_bank0 : alu_data_op1;
            assign src1_op2_data     = bypass_src_op2_i[1] ? mul_bank0 : alu_data_op2;
            assign bypass_data_op1_o = bypass_src_op1_i[0] ? src1_op1_data : lsu_or_alu_op1;
            assign bypass_data_op2_o = bypass_src_op2_i[0] ? src1_op2_data : lsu_or_alu_op2;
        end else begin : gen_legacy_bypass_select
            assign bypass_data_op1_o = bypass_src_op1_i[1] ?
                (bypass_src_op1_i[0] ? mul_bank0 : lsu_bank0) : alu_data_op1;
            assign bypass_data_op2_o = bypass_src_op2_i[1] ?
                (bypass_src_op2_i[0] ? mul_bank0 : lsu_bank0) : alu_data_op2;
        end
    endgenerate

endmodule
