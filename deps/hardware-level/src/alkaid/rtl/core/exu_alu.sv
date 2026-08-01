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
module exu_alu #(
    parameter bit ENABLE_RV64 = 1'b0,
    parameter bit ENABLE_ZBA  = 1'b0,
    parameter bit ENABLE_ZBB  = 1'b0,
    parameter bit ENABLE_ZBS  = 1'b0,
    // P3 resolves every destination through the ticket-tag map in WBU.  Do
    // not keep a parallel five-bit direct-result sidecar in that profile.
    parameter bit COMPACT_STAGE3_WADDR = 1'b0
) (
    input wire rst_n,

    // ALU
    input  wire                        req_alu_i,
    input  wire                        hazard_stall_i,  // 来自HDU的冒险暂停信号
    input  wire [ `REG_DATA_WIDTH-1:0] alu_op1_i,
    input  wire [ `REG_DATA_WIDTH-1:0] alu_op2_i,
    input  wire [   `ALU_OP_WIDTH-1:0] alu_op_info_i,   // 统一的ALU操作信息信号
    input  wire [`ALU_RESULT_SEL_WIDTH-1:0] alu_result_sel_i,
    input  wire [                 4:0] alu_rd_i,
    input  wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,     // ALU指令ID
    // 前递控制信号
    input  wire                        alu_pass_op1_i,
    input  wire                        alu_pass_op2_i,
    input  wire [ `REG_DATA_WIDTH-1:0] alu_result_bypass_op1_i,
    input  wire [ `REG_DATA_WIDTH-1:0] alu_result_bypass_op2_i,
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
    output wire [ `REG_DATA_WIDTH-1:0] agu_forward_result_o,
    output wire                        agu_forward_valid_o,
    output wire                        compare_eq_o,
    output wire                        compare_lt_signed_o,
    output wire                        compare_lt_unsigned_o,
    output wire                        reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o   // 输出指令ID
);

    localparam int SHAMT_WIDTH = (`REG_DATA_WIDTH == 64) ? 6 : 5;

    wire [`REG_DATA_WIDTH-1:0] mux_op1 =
        alu_pass_op1_i ? alu_result_bypass_op1_i : alu_op1_i;
    wire [`REG_DATA_WIDTH-1:0] mux_op2 =
        alu_pass_op2_i ? alu_result_bypass_op2_i : alu_op2_i;

    function automatic [31:0] reverse_bits32;
        input [31:0] data;
        integer i;
        begin
            for (i = 0; i < 32; i = i + 1) begin
                reverse_bits32[i] = data[31-i];
            end
        end
    endfunction

    function automatic [`REG_DATA_WIDTH-1:0] reverse_bytes;
        input [`REG_DATA_WIDTH-1:0] data;
        integer i;
        begin
            for (i = 0; i < (`REG_DATA_WIDTH / 8); i = i + 1) begin
                reverse_bytes[i*8 +: 8] = data[`REG_DATA_WIDTH-8-(i*8) +: 8];
            end
        end
    endfunction

    function automatic [`REG_DATA_WIDTH-1:0] or_combine_bytes;
        input [`REG_DATA_WIDTH-1:0] data;
        integer i;
        begin
            for (i = 0; i < (`REG_DATA_WIDTH / 8); i = i + 1) begin
                or_combine_bytes[i*8 +: 8] = (|data[i*8 +: 8]) ? 8'hff : 8'h00;
            end
        end
    endfunction

    function automatic [6:0] count_leading_zeros;
        input [`REG_DATA_WIDTH-1:0] data;
        integer i;
        reg found_one;
        begin
            count_leading_zeros = 7'd0;
            found_one = 1'b0;
            for (i = 0; i < `REG_DATA_WIDTH; i = i + 1) begin
                if (!found_one) begin
                    if (data[`REG_DATA_WIDTH-1-i]) begin
                        found_one = 1'b1;
                    end else begin
                        count_leading_zeros = count_leading_zeros + 7'd1;
                    end
                end
            end
        end
    endfunction

    function automatic [6:0] count_trailing_zeros;
        input [`REG_DATA_WIDTH-1:0] data;
        integer i;
        reg found_one;
        begin
            count_trailing_zeros = 7'd0;
            found_one = 1'b0;
            for (i = 0; i < `REG_DATA_WIDTH; i = i + 1) begin
                if (!found_one) begin
                    if (data[i]) begin
                        found_one = 1'b1;
                    end else begin
                        count_trailing_zeros = count_trailing_zeros + 7'd1;
                    end
                end
            end
        end
    endfunction

    function automatic [6:0] count_ones;
        input [`REG_DATA_WIDTH-1:0] data;
        integer i;
        begin
            count_ones = 7'd0;
            for (i = 0; i < `REG_DATA_WIDTH; i = i + 1) begin
                count_ones = count_ones + {6'b0, data[i]};
            end
        end
    endfunction

    function automatic [5:0] count_leading_zeros32;
        input [31:0] data;
        integer i;
        reg found_one;
        begin
            count_leading_zeros32 = 6'd0;
            found_one = 1'b0;
            for (i = 0; i < 32; i = i + 1) begin
                if (!found_one) begin
                    if (data[31-i]) begin
                        found_one = 1'b1;
                    end else begin
                        count_leading_zeros32 = count_leading_zeros32 + 6'd1;
                    end
                end
            end
        end
    endfunction

    function automatic [5:0] count_trailing_zeros32;
        input [31:0] data;
        integer i;
        reg found_one;
        begin
            count_trailing_zeros32 = 6'd0;
            found_one = 1'b0;
            for (i = 0; i < 32; i = i + 1) begin
                if (!found_one) begin
                    if (data[i]) begin
                        found_one = 1'b1;
                    end else begin
                        count_trailing_zeros32 = count_trailing_zeros32 + 6'd1;
                    end
                end
            end
        end
    endfunction

    function automatic [5:0] count_ones32;
        input [31:0] data;
        integer i;
        begin
            count_ones32 = 6'd0;
            for (i = 0; i < 32; i = i + 1) begin
                count_ones32 = count_ones32 + {5'b0, data[i]};
            end
        end
    endfunction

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
    wire        op_word;
    wire        op_zext32;
    wire        op_sh1add;
    wire        op_sh2add;
    wire        op_sh3add;
    wire        op_andn;
    wire        op_orn;
    wire        op_xnor;
    wire        op_clz;
    wire        op_ctz;
    wire        op_cpop;
    wire        op_min;
    wire        op_max;
    wire        op_minu;
    wire        op_maxu;
    wire        op_sext_b;
    wire        op_sext_h;
    wire        op_zext_h;
    wire        op_orc_b;
    wire        op_rev8;
    wire        op_rol;
    wire        op_ror;
    wire        op_bset;
    wire        op_bext;
    wire        op_bclr;
    wire        op_binv;

    generate
        if (`REG_DATA_WIDTH == 64) begin : gen_rv64_word_ops
            assign op_word = alu_op_info_i[`ALU_OP_WORD];
            assign op_zext32 = alu_op_info_i[`ALU_OP_ZEXT32];
        end else begin : gen_rv32_word_ops
            assign op_word = 1'b0;
            assign op_zext32 = 1'b0;
        end
    endgenerate

    generate
        if (ENABLE_ZBA) begin : gen_zba_ops
            assign op_sh1add = alu_op_info_i[`ALU_OP_SH1ADD];
            assign op_sh2add = alu_op_info_i[`ALU_OP_SH2ADD];
            assign op_sh3add = alu_op_info_i[`ALU_OP_SH3ADD];
        end else begin : gen_no_zba_ops
            assign op_sh1add = 1'b0;
            assign op_sh2add = 1'b0;
            assign op_sh3add = 1'b0;
        end
    endgenerate

    generate
        if (ENABLE_ZBB) begin : gen_zbb_ops
            assign op_andn = alu_op_info_i[`ALU_OP_ANDN];
            assign op_orn = alu_op_info_i[`ALU_OP_ORN];
            assign op_xnor = alu_op_info_i[`ALU_OP_XNOR];
            assign op_clz = alu_op_info_i[`ALU_OP_CLZ];
            assign op_ctz = alu_op_info_i[`ALU_OP_CTZ];
            assign op_cpop = alu_op_info_i[`ALU_OP_CPOP];
            assign op_min = alu_op_info_i[`ALU_OP_MIN];
            assign op_max = alu_op_info_i[`ALU_OP_MAX];
            assign op_minu = alu_op_info_i[`ALU_OP_MINU];
            assign op_maxu = alu_op_info_i[`ALU_OP_MAXU];
            assign op_sext_b = alu_op_info_i[`ALU_OP_SEXT_B];
            assign op_sext_h = alu_op_info_i[`ALU_OP_SEXT_H];
            assign op_zext_h = alu_op_info_i[`ALU_OP_ZEXT_H];
            assign op_orc_b = alu_op_info_i[`ALU_OP_ORC_B];
            assign op_rev8 = alu_op_info_i[`ALU_OP_REV8];
            assign op_rol = alu_op_info_i[`ALU_OP_ROL];
            assign op_ror = alu_op_info_i[`ALU_OP_ROR];
        end else begin : gen_no_zbb_ops
            assign op_andn = 1'b0;
            assign op_orn = 1'b0;
            assign op_xnor = 1'b0;
            assign op_clz = 1'b0;
            assign op_ctz = 1'b0;
            assign op_cpop = 1'b0;
            assign op_min = 1'b0;
            assign op_max = 1'b0;
            assign op_minu = 1'b0;
            assign op_maxu = 1'b0;
            assign op_sext_b = 1'b0;
            assign op_sext_h = 1'b0;
            assign op_zext_h = 1'b0;
            assign op_orc_b = 1'b0;
            assign op_rev8 = 1'b0;
            assign op_rol = 1'b0;
            assign op_ror = 1'b0;
        end
    endgenerate

    generate
        if (ENABLE_ZBS) begin : gen_zbs_ops
            assign op_bset = alu_op_info_i[`ALU_OP_BSET];
            assign op_bext = alu_op_info_i[`ALU_OP_BEXT];
            assign op_bclr = alu_op_info_i[`ALU_OP_BCLR];
            assign op_binv = alu_op_info_i[`ALU_OP_BINV];
        end else begin : gen_no_zbs_ops
            assign op_bset = 1'b0;
            assign op_bext = 1'b0;
            assign op_bclr = 1'b0;
            assign op_binv = 1'b0;
        end
    endgenerate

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

    // 复用一条加法/减法链处理 add/sub、slt/sltu、jump/auipc 和 Zba shNadd。
    wire        op_compare = op_slt | op_sltu | op_min | op_max | op_minu | op_maxu;
    wire        op_shift_add = op_sh1add | op_sh2add | op_sh3add;
    wire [`REG_DATA_WIDTH-1:0] adder_base_op1 =
        op_sh3add ? (alu_op1 << 3) :
        op_sh2add ? (alu_op1 << 2) :
        op_sh1add ? (alu_op1 << 1) :
        alu_op1;
    wire        adder_sub = op_sub | op_compare;
    wire [`REG_DATA_WIDTH-1:0] adder_in2 = adder_sub ? ~mux_op2 : mux_op2;
    wire [`REG_DATA_WIDTH:0] adder_res =
        {1'b0, adder_base_op1} + {1'b0, adder_in2} + {{`REG_DATA_WIDTH{1'b0}}, adder_sub};

    wire        op1_sign = alu_op1[`REG_DATA_WIDTH-1];
    wire        op2_sign = mux_op2[`REG_DATA_WIDTH-1];
    wire        signs_differ = op1_sign ^ op2_sign;
    wire        compare_eq = ~|(alu_op1 ^ mux_op2);
    wire        compare_lt_signed;
    wire        compare_lt_unsigned;
    generate
        if (`REG_DATA_WIDTH == 64) begin : gen_rv64_compare
            wire [`REG_DATA_WIDTH:0] compare_sub_res =
                {1'b0, alu_op1} + {1'b0, ~mux_op2} + {{`REG_DATA_WIDTH{1'b0}}, 1'b1};
            assign compare_lt_signed = signs_differ ? op1_sign : compare_sub_res[`REG_DATA_WIDTH-1];
            assign compare_lt_unsigned = ~compare_sub_res[`REG_DATA_WIDTH];
        end else begin : gen_rv32_compare
            assign compare_lt_signed = signs_differ ? op1_sign : adder_res[`REG_DATA_WIDTH-1];
            assign compare_lt_unsigned = ~adder_res[`REG_DATA_WIDTH];
        end
    endgenerate
    // Map the variable shifts as two radix-4 mux stages followed by one
    // radix-2/radix-4 stage.  A native ``<<``/``>>`` expression is commonly
    // implemented as five/six serial 2:1 mux levels on 7-series devices.
    // Each radix-4 stage below needs four data inputs and two select inputs,
    // so one result bit fits exactly in a LUT6.  This keeps bypassed ALU data
    // to three LUT levels without changing the combinational interface.
    logic [`REG_DATA_WIDTH-1:0] sll_radix4_lo;
    logic [`REG_DATA_WIDTH-1:0] sll_radix4_hi;
    logic [`REG_DATA_WIDTH-1:0] srl_radix4_lo;
    logic [`REG_DATA_WIDTH-1:0] srl_radix4_hi;
    logic signed [`REG_DATA_WIDTH-1:0] sra_radix4_lo;
    logic signed [`REG_DATA_WIDTH-1:0] sra_radix4_hi;

    always_comb begin
        unique case (shamt[1:0])
            2'd0: begin
                sll_radix4_lo = alu_op1;
                srl_radix4_lo = alu_op1;
                sra_radix4_lo = $signed(alu_op1);
            end
            2'd1: begin
                sll_radix4_lo = alu_op1 << 1;
                srl_radix4_lo = alu_op1 >> 1;
                sra_radix4_lo = $signed(alu_op1) >>> 1;
            end
            2'd2: begin
                sll_radix4_lo = alu_op1 << 2;
                srl_radix4_lo = alu_op1 >> 2;
                sra_radix4_lo = $signed(alu_op1) >>> 2;
            end
            default: begin
                sll_radix4_lo = alu_op1 << 3;
                srl_radix4_lo = alu_op1 >> 3;
                sra_radix4_lo = $signed(alu_op1) >>> 3;
            end
        endcase
    end

    always_comb begin
        unique case (shamt[3:2])
            2'd0: begin
                sll_radix4_hi = sll_radix4_lo;
                srl_radix4_hi = srl_radix4_lo;
                sra_radix4_hi = sra_radix4_lo;
            end
            2'd1: begin
                sll_radix4_hi = sll_radix4_lo << 4;
                srl_radix4_hi = srl_radix4_lo >> 4;
                sra_radix4_hi = sra_radix4_lo >>> 4;
            end
            2'd2: begin
                sll_radix4_hi = sll_radix4_lo << 8;
                srl_radix4_hi = srl_radix4_lo >> 8;
                sra_radix4_hi = sra_radix4_lo >>> 8;
            end
            default: begin
                sll_radix4_hi = sll_radix4_lo << 12;
                srl_radix4_hi = srl_radix4_lo >> 12;
                sra_radix4_hi = sra_radix4_lo >>> 12;
            end
        endcase
    end

    logic [`REG_DATA_WIDTH-1:0] sll_res;
    logic [`REG_DATA_WIDTH-1:0] srl_res;
    logic signed [`REG_DATA_WIDTH-1:0] sra_res;
    generate
        if (`REG_DATA_WIDTH == 64) begin : gen_radix4_shift64
            always_comb begin
                unique case (shamt[5:4])
                    2'd0: begin
                        sll_res = sll_radix4_hi;
                        srl_res = srl_radix4_hi;
                        sra_res = sra_radix4_hi;
                    end
                    2'd1: begin
                        sll_res = sll_radix4_hi << 16;
                        srl_res = srl_radix4_hi >> 16;
                        sra_res = sra_radix4_hi >>> 16;
                    end
                    2'd2: begin
                        sll_res = sll_radix4_hi << 32;
                        srl_res = srl_radix4_hi >> 32;
                        sra_res = sra_radix4_hi >>> 32;
                    end
                    default: begin
                        sll_res = sll_radix4_hi << 48;
                        srl_res = srl_radix4_hi >> 48;
                        sra_res = sra_radix4_hi >>> 48;
                    end
                endcase
            end
        end else begin : gen_radix4_shift32
            always_comb begin
                if (shamt[4]) begin
                    sll_res = sll_radix4_hi << 16;
                    srl_res = srl_radix4_hi >> 16;
                    sra_res = sra_radix4_hi >>> 16;
                end else begin
                    sll_res = sll_radix4_hi;
                    srl_res = srl_radix4_hi;
                    sra_res = sra_radix4_hi;
                end
            end
        end
    endgenerate

    wire [`REG_DATA_WIDTH-1:0] xor_res = alu_op1 ^ mux_op2;
    wire [`REG_DATA_WIDTH-1:0] or_res = alu_op1 | mux_op2;
    wire [`REG_DATA_WIDTH-1:0] and_res = alu_op1 & mux_op2;
    wire [`REG_DATA_WIDTH-1:0] andn_res = alu_op1 & ~mux_op2;
    wire [`REG_DATA_WIDTH-1:0] orn_res = alu_op1 | ~mux_op2;
    wire [`REG_DATA_WIDTH-1:0] xnor_res = ~(alu_op1 ^ mux_op2);
    // Rotate with the same radix-4 topology.  This avoids the old pair of
    // full barrel shifters, negate-shamt carry chain and final OR tree.
    logic [`REG_DATA_WIDTH-1:0] rol_radix4_lo;
    logic [`REG_DATA_WIDTH-1:0] rol_radix4_hi;
    logic [`REG_DATA_WIDTH-1:0] ror_radix4_lo;
    logic [`REG_DATA_WIDTH-1:0] ror_radix4_hi;
    always_comb begin
        unique case (shamt[1:0])
            2'd0: begin
                rol_radix4_lo = alu_op1;
                ror_radix4_lo = alu_op1;
            end
            2'd1: begin
                rol_radix4_lo = {alu_op1[`REG_DATA_WIDTH-2:0], alu_op1[`REG_DATA_WIDTH-1]};
                ror_radix4_lo = {alu_op1[0], alu_op1[`REG_DATA_WIDTH-1:1]};
            end
            2'd2: begin
                rol_radix4_lo = {alu_op1[`REG_DATA_WIDTH-3:0], alu_op1[`REG_DATA_WIDTH-1:`REG_DATA_WIDTH-2]};
                ror_radix4_lo = {alu_op1[1:0], alu_op1[`REG_DATA_WIDTH-1:2]};
            end
            default: begin
                rol_radix4_lo = {alu_op1[`REG_DATA_WIDTH-4:0], alu_op1[`REG_DATA_WIDTH-1:`REG_DATA_WIDTH-3]};
                ror_radix4_lo = {alu_op1[2:0], alu_op1[`REG_DATA_WIDTH-1:3]};
            end
        endcase
    end
    always_comb begin
        unique case (shamt[3:2])
            2'd0: begin
                rol_radix4_hi = rol_radix4_lo;
                ror_radix4_hi = ror_radix4_lo;
            end
            2'd1: begin
                rol_radix4_hi = {rol_radix4_lo[`REG_DATA_WIDTH-5:0], rol_radix4_lo[`REG_DATA_WIDTH-1:`REG_DATA_WIDTH-4]};
                ror_radix4_hi = {ror_radix4_lo[3:0], ror_radix4_lo[`REG_DATA_WIDTH-1:4]};
            end
            2'd2: begin
                rol_radix4_hi = {rol_radix4_lo[`REG_DATA_WIDTH-9:0], rol_radix4_lo[`REG_DATA_WIDTH-1:`REG_DATA_WIDTH-8]};
                ror_radix4_hi = {ror_radix4_lo[7:0], ror_radix4_lo[`REG_DATA_WIDTH-1:8]};
            end
            default: begin
                rol_radix4_hi = {rol_radix4_lo[`REG_DATA_WIDTH-13:0], rol_radix4_lo[`REG_DATA_WIDTH-1:`REG_DATA_WIDTH-12]};
                ror_radix4_hi = {ror_radix4_lo[11:0], ror_radix4_lo[`REG_DATA_WIDTH-1:12]};
            end
        endcase
    end
    logic [`REG_DATA_WIDTH-1:0] rol_res;
    logic [`REG_DATA_WIDTH-1:0] ror_res;
    generate
        if (`REG_DATA_WIDTH == 64) begin : gen_radix4_rotate64
            always_comb begin
                unique case (shamt[5:4])
                    2'd0: begin
                        rol_res = rol_radix4_hi;
                        ror_res = ror_radix4_hi;
                    end
                    2'd1: begin
                        rol_res = {rol_radix4_hi[47:0], rol_radix4_hi[63:48]};
                        ror_res = {ror_radix4_hi[15:0], ror_radix4_hi[63:16]};
                    end
                    2'd2: begin
                        rol_res = {rol_radix4_hi[31:0], rol_radix4_hi[63:32]};
                        ror_res = {ror_radix4_hi[31:0], ror_radix4_hi[63:32]};
                    end
                    default: begin
                        rol_res = {rol_radix4_hi[15:0], rol_radix4_hi[63:16]};
                        ror_res = {ror_radix4_hi[47:0], ror_radix4_hi[63:48]};
                    end
                endcase
            end
        end else begin : gen_radix4_rotate32
            always_comb begin
                if (shamt[4]) begin
                    rol_res = {rol_radix4_hi[15:0], rol_radix4_hi[31:16]};
                    ror_res = {ror_radix4_hi[15:0], ror_radix4_hi[31:16]};
                end else begin
                    rol_res = rol_radix4_hi;
                    ror_res = ror_radix4_hi;
                end
            end
        end
    endgenerate

    wire [5:0] clz32_lo;
    wire [5:0] ctz32_lo;
    wire [5:0] cpop32_lo;
    wire [5:0] clz32_hi;
    wire [5:0] ctz32_hi;
    wire [5:0] cpop32_hi;
    wire [6:0] clz_count;
    wire [6:0] ctz_count;
    wire [6:0] cpop_count;
    exu_alu_bitcount32 u_bitcount_lo (
        .data_i(alu_op1[31:0]),
        .clz_o(clz32_lo),
        .ctz_o(ctz32_lo),
        .cpop_o(cpop32_lo)
    );
    generate
        if (`REG_DATA_WIDTH == 64) begin : gen_bitcount64
            exu_alu_bitcount32 u_bitcount_hi (
                .data_i(alu_op1[63:32]),
                .clz_o(clz32_hi),
                .ctz_o(ctz32_hi),
                .cpop_o(cpop32_hi)
            );
            assign clz_count = (|alu_op1[63:32]) ?
                {1'b0, clz32_hi} :
                (7'd32 + {1'b0, clz32_lo});
            assign ctz_count = (|alu_op1[31:0]) ?
                {1'b0, ctz32_lo} :
                (7'd32 + {1'b0, ctz32_hi});
            assign cpop_count =
                {1'b0, cpop32_lo} + {1'b0, cpop32_hi};
        end else begin : gen_bitcount32_tieoff
            assign clz32_hi = 6'd32;
            assign ctz32_hi = 6'd32;
            assign cpop32_hi = 6'd0;
            assign clz_count = {1'b0, clz32_lo};
            assign ctz_count = {1'b0, ctz32_lo};
            assign cpop_count = {1'b0, cpop32_lo};
        end
    endgenerate
    wire [`REG_DATA_WIDTH-1:0] clz_res =
        {{(`REG_DATA_WIDTH-7){1'b0}}, clz_count};
    wire [`REG_DATA_WIDTH-1:0] ctz_res =
        {{(`REG_DATA_WIDTH-7){1'b0}}, ctz_count};
    wire [`REG_DATA_WIDTH-1:0] cpop_res =
        {{(`REG_DATA_WIDTH-7){1'b0}}, cpop_count};
    wire [`REG_DATA_WIDTH-1:0] sext_b_res = {{(`REG_DATA_WIDTH-8){alu_op1[7]}}, alu_op1[7:0]};
    wire [`REG_DATA_WIDTH-1:0] orc_b_res = or_combine_bytes(alu_op1);
    wire [`REG_DATA_WIDTH-1:0] rev8_res = reverse_bytes(alu_op1);
    wire [`REG_DATA_WIDTH-1:0] sext_h_res = {{(`REG_DATA_WIDTH-16){alu_op1[15]}}, alu_op1[15:0]};
    wire [`REG_DATA_WIDTH-1:0] zext_h_res = {{(`REG_DATA_WIDTH-16){1'b0}}, alu_op1[15:0]};
    wire [`REG_DATA_WIDTH-1:0] bit_one = {{(`REG_DATA_WIDTH-1){1'b0}}, 1'b1};
    wire [`REG_DATA_WIDTH-1:0] bit_mask = bit_one << shamt;
    wire [`REG_DATA_WIDTH-1:0] bset_res = alu_op1 | bit_mask;
    wire [`REG_DATA_WIDTH-1:0] bclr_res = alu_op1 & ~bit_mask;
    wire [`REG_DATA_WIDTH-1:0] binv_res = alu_op1 ^ bit_mask;
    wire [`REG_DATA_WIDTH-1:0] bext_res = {{(`REG_DATA_WIDTH-1){1'b0}}, alu_op1[shamt]};
    wire [31:0] word_op1 = mux_op1[31:0];
    wire [4:0]  word_shamt = mux_op2[4:0];
    wire        word_shift_op = op_word & (op_sll | op_srl | op_sra);
    wire [31:0] word_shifter_src =
        (op_srl | op_sra) ? reverse_bits32(word_op1) : word_op1;
    wire [31:0] word_shifter_in1 = {32{word_shift_op}} & word_shifter_src;
    wire [4:0]  word_shifter_in2 = {5{word_shift_op}} & word_shamt;
    wire [31:0] word_shifter_res = word_shifter_in1 << word_shifter_in2;
    wire [31:0] word_sll_res = word_shifter_res;
    wire [31:0] word_srl_res = reverse_bits32(word_shifter_res);
    wire [31:0] word_shift_mask = ~(32'hffff_ffff >> word_shifter_in2);
    wire [31:0] word_sra_res =
        (word_srl_res & ~word_shift_mask) | ({32{word_op1[31]}} & word_shift_mask);
    wire [4:0]  word_neg_shamt = ~word_shamt + 5'd1;
    wire [31:0] word_rol_res = (word_op1 << word_shamt) | (word_op1 >> word_neg_shamt);
    wire [31:0] word_ror_res = (word_op1 >> word_shamt) | (word_op1 << word_neg_shamt);
    wire [31:0] word_clz_res = {26'b0, count_leading_zeros32(word_op1)};
    wire [31:0] word_ctz_res = {26'b0, count_trailing_zeros32(word_op1)};
    wire [31:0] word_cpop_res = {26'b0, count_ones32(word_op1)};
    // The result function is encoded and registered at the dispatch boundary.
    // A binary mux maps to a shallow LUT tree; the previous one-hot mask/OR
    // network put up to ten LUT/net stages after the shared carry chain.
    logic [31:0] word_res32;
    always_comb begin
        unique case (alu_result_sel_i)
            `ALU_RESULT_ADDER: word_res32 = adder_res[31:0];
            `ALU_RESULT_SLL:   word_res32 = word_sll_res;
            `ALU_RESULT_SRL:   word_res32 = word_srl_res;
            `ALU_RESULT_SRA:   word_res32 = word_sra_res;
            `ALU_RESULT_CLZ:   word_res32 = word_clz_res;
            `ALU_RESULT_CTZ:   word_res32 = word_ctz_res;
            `ALU_RESULT_CPOP:  word_res32 = word_cpop_res;
            `ALU_RESULT_ROL:   word_res32 = word_rol_res;
            `ALU_RESULT_ROR:   word_res32 = word_ror_res;
            default:           word_res32 = 32'b0;
        endcase
    end
    wire [`REG_DATA_WIDTH-1:0] word_res = (`REG_DATA_WIDTH == 64) ? {{32{word_res32[31]}}, word_res32} : word_res32;

    // ADD/SUB/AUIPC/JAL and Zba shift-adds all use the registered ADDER
    // selector.  They dominate dependent-ALU traffic, so keep the carry-chain
    // result out of the large rare-operation mux.  Otherwise a bypassed
    // operand traverses the carry chain and then several levels of the full
    // Zb result selector before it can be captured by the bypass bank.
    //
    // The explicit final select is behaviorally identical to the two case
    // arms it replaces and does not add state or execution latency.
    wire normal_fast_adder =
        alu_result_sel_i == `ALU_RESULT_ADDER;
    wire normal_fast_lui =
        alu_result_sel_i == `ALU_RESULT_LUI;
    wire normal_fast_shift =
        (alu_result_sel_i == `ALU_RESULT_SLL) ||
        (alu_result_sel_i == `ALU_RESULT_SRL) ||
        (alu_result_sel_i == `ALU_RESULT_SRA);
    wire normal_fast_compare =
        (alu_result_sel_i == `ALU_RESULT_SLT) ||
        (alu_result_sel_i == `ALU_RESULT_SLTU) ||
        (alu_result_sel_i == `ALU_RESULT_MIN) ||
        (alu_result_sel_i == `ALU_RESULT_MAX) ||
        (alu_result_sel_i == `ALU_RESULT_MINU) ||
        (alu_result_sel_i == `ALU_RESULT_MAXU);
    wire normal_fast_bitcount =
        (alu_result_sel_i == `ALU_RESULT_CLZ) ||
        (alu_result_sel_i == `ALU_RESULT_CTZ) ||
        (alu_result_sel_i == `ALU_RESULT_CPOP);

    // A dependent shift already crosses the bypass mux and every barrel-
    // shifter stage.  Selecting it inside the full Zb result table added the
    // depth of a roughly 30-way mux before the next bypass-bank register.
    // Keep the three base shifts in a small final lane; the registered result
    // selector still defines the result, so this is an exact combinational
    // refactor and does not change execution latency.
    logic [`REG_DATA_WIDTH-1:0] normal_shift_res;
    always_comb begin
        unique case (alu_result_sel_i)
            `ALU_RESULT_SLL: normal_shift_res = sll_res;
            `ALU_RESULT_SRL: normal_shift_res = srl_res;
            default:         normal_shift_res = sra_res;
        endcase
    end

    // Factor the six compare operations around their three real decisions
    // instead of selecting six complete result words.  For every result bit,
    // the signed/unsigned choice settles independently of operand data and
    // the remaining set/min/max function fits in one LUT after the shared
    // subtract result.  This removes one post-carry result-mux level without
    // changing the combinational interface or execution latency.
    wire normal_compare_unsigned =
        (alu_result_sel_i == `ALU_RESULT_SLTU) ||
        (alu_result_sel_i == `ALU_RESULT_MINU) ||
        (alu_result_sel_i == `ALU_RESULT_MAXU);
    wire normal_compare_set =
        (alu_result_sel_i == `ALU_RESULT_SLT) ||
        (alu_result_sel_i == `ALU_RESULT_SLTU);
    wire normal_compare_max =
        (alu_result_sel_i == `ALU_RESULT_MAX) ||
        (alu_result_sel_i == `ALU_RESULT_MAXU);
    wire normal_compare_lt = normal_compare_unsigned ?
        compare_lt_unsigned : compare_lt_signed;
    wire normal_compare_select_op1 =
        normal_compare_lt ^ normal_compare_max;
    wire [`REG_DATA_WIDTH-1:0] normal_compare_operand =
        normal_compare_select_op1 ? alu_op1 : mux_op2;
    wire [`REG_DATA_WIDTH-1:0] normal_compare_res =
        normal_compare_set ?
            {{(`REG_DATA_WIDTH-1){1'b0}}, normal_compare_lt} :
            normal_compare_operand;

    // CLZ/CTZ/CPOP are the deepest non-carry operations in the synthesized
    // feedback cone.  Select the three balanced-tree outputs locally instead
    // of sending them through the much larger rare-operation table.
    logic [`REG_DATA_WIDTH-1:0] normal_bitcount_res;
    always_comb begin
        unique case (alu_result_sel_i)
            `ALU_RESULT_CLZ:  normal_bitcount_res = clz_res;
            `ALU_RESULT_CTZ:  normal_bitcount_res = ctz_res;
            default:          normal_bitcount_res = cpop_res;
        endcase
    end

    logic [`REG_DATA_WIDTH-1:0] normal_rare_res;
    always_comb begin
        unique case (alu_result_sel_i)
            `ALU_RESULT_XOR:    normal_rare_res = xor_res;
            `ALU_RESULT_OR:     normal_rare_res = or_res;
            `ALU_RESULT_AND:    normal_rare_res = and_res;
            `ALU_RESULT_ANDN:   normal_rare_res = andn_res;
            `ALU_RESULT_SEXT_H: normal_rare_res = sext_h_res;
            `ALU_RESULT_ZEXT_H: normal_rare_res = zext_h_res;
            `ALU_RESULT_BSET:   normal_rare_res = bset_res;
            `ALU_RESULT_BEXT:   normal_rare_res = bext_res;
            `ALU_RESULT_BCLR:   normal_rare_res = bclr_res;
            `ALU_RESULT_BINV:   normal_rare_res = binv_res;
            `ALU_RESULT_ORN:    normal_rare_res = orn_res;
            `ALU_RESULT_XNOR:   normal_rare_res = xnor_res;
            `ALU_RESULT_SEXT_B: normal_rare_res = sext_b_res;
            `ALU_RESULT_ORC_B:  normal_rare_res = orc_b_res;
            `ALU_RESULT_REV8:   normal_rare_res = rev8_res;
            `ALU_RESULT_ROL:    normal_rare_res = rol_res;
            `ALU_RESULT_ROR:    normal_rare_res = ror_res;
            default:            normal_rare_res = `ZeroWord;
        endcase
    end

    // Collapse the three timing-sensitive families to a compact two-bit lane
    // token before selecting their wide results.  For each result bit this is
    // a four-data/two-select mux, which fits in one LUT6.  In particular, the
    // dependent ADD/SUB/shift-add carry result no longer passes through a
    // masked three-lane OR and then a second group OR before the bypass/WBU
    // registers.  Compare and bitcount retain the same one-LUT final select,
    // while the less timing-sensitive LUI/shift/rare operations share the
    // fourth candidate.  This is a purely combinational refactor of the
    // registered result selector and adds neither state nor execution latency.
    localparam logic [1:0] NORMAL_FAMILY_ADDER   = 2'd0;
    localparam logic [1:0] NORMAL_FAMILY_COMPARE = 2'd1;
    localparam logic [1:0] NORMAL_FAMILY_COUNT   = 2'd2;
    localparam logic [1:0] NORMAL_FAMILY_MISC    = 2'd3;

    wire [1:0] normal_result_family =
        normal_fast_adder ? NORMAL_FAMILY_ADDER :
        normal_fast_compare ? NORMAL_FAMILY_COMPARE :
        normal_fast_bitcount ? NORMAL_FAMILY_COUNT :
        NORMAL_FAMILY_MISC;
    wire [`REG_DATA_WIDTH-1:0] normal_misc_res =
        ({`REG_DATA_WIDTH{normal_fast_lui}} & mux_op2) |
        ({`REG_DATA_WIDTH{normal_fast_shift}} & normal_shift_res) |
        normal_rare_res;

    logic [`REG_DATA_WIDTH-1:0] normal_res;
    always_comb begin
        unique case (normal_result_family)
            NORMAL_FAMILY_ADDER:
                normal_res = adder_res[`REG_DATA_WIDTH-1:0];
            NORMAL_FAMILY_COMPARE:
                normal_res = normal_compare_res;
            NORMAL_FAMILY_COUNT:
                normal_res = normal_bitcount_res;
            default:
                normal_res = normal_misc_res;
        endcase
    end

    // In the compact RV32/base-ISA profile, the registered result selector
    // can only carry the base ALU encodings while an ALU action is valid.
    // Keep a parameter-specialized result fabric for that profile so the
    // unreachable Zb/word result trees (rotates, bit counts, bit mask/extract
    // and their large rare-operation mux) are physically removed.  The
    // extension/performance profiles retain the original fabric unchanged.
    wire [`REG_DATA_WIDTH-1:0] alu_res_raw;
    generate
        if (!ENABLE_RV64 && !ENABLE_ZBA && !ENABLE_ZBB && !ENABLE_ZBS) begin : gen_rv32_base_result
            wire base_fast_adder =
                alu_result_sel_i == `ALU_RESULT_ADDER;
            wire base_fast_lui =
                alu_result_sel_i == `ALU_RESULT_LUI;
            wire base_fast_shift =
                (alu_result_sel_i == `ALU_RESULT_SLL) ||
                (alu_result_sel_i == `ALU_RESULT_SRL) ||
                (alu_result_sel_i == `ALU_RESULT_SRA);
            wire base_fast_compare =
                (alu_result_sel_i == `ALU_RESULT_SLT) ||
                (alu_result_sel_i == `ALU_RESULT_SLTU);

            logic [`REG_DATA_WIDTH-1:0] base_shift_res;
            always_comb begin
                unique case (alu_result_sel_i)
                    `ALU_RESULT_SLL: base_shift_res = sll_res;
                    `ALU_RESULT_SRL: base_shift_res = srl_res;
                    default:         base_shift_res = sra_res;
                endcase
            end

            wire base_compare_unsigned =
                alu_result_sel_i == `ALU_RESULT_SLTU;
            wire base_compare_lt = base_compare_unsigned ?
                compare_lt_unsigned : compare_lt_signed;
            wire [`REG_DATA_WIDTH-1:0] base_compare_res =
                {{(`REG_DATA_WIDTH-1){1'b0}}, base_compare_lt};

            logic [`REG_DATA_WIDTH-1:0] base_rare_res;
            always_comb begin
                unique case (alu_result_sel_i)
                    `ALU_RESULT_XOR: base_rare_res = xor_res;
                    `ALU_RESULT_OR:  base_rare_res = or_res;
                    `ALU_RESULT_AND: base_rare_res = and_res;
                    default:         base_rare_res = `ZeroWord;
                endcase
            end

            wire [`REG_DATA_WIDTH-1:0] base_misc_res =
                ({`REG_DATA_WIDTH{base_fast_lui}} & mux_op2) |
                ({`REG_DATA_WIDTH{base_fast_shift}} & base_shift_res) |
                base_rare_res;

            localparam logic [1:0] BASE_FAMILY_ADDER   = 2'd0;
            localparam logic [1:0] BASE_FAMILY_COMPARE = 2'd1;
            localparam logic [1:0] BASE_FAMILY_MISC    = 2'd2;
            wire [1:0] base_result_family =
                base_fast_adder ? BASE_FAMILY_ADDER :
                base_fast_compare ? BASE_FAMILY_COMPARE :
                BASE_FAMILY_MISC;

            logic [`REG_DATA_WIDTH-1:0] base_res;
            always_comb begin
                unique case (base_result_family)
                    BASE_FAMILY_ADDER:
                        base_res = adder_res[`REG_DATA_WIDTH-1:0];
                    BASE_FAMILY_COMPARE:
                        base_res = base_compare_res;
                    default:
                        base_res = base_misc_res;
                endcase
            end

            assign alu_res_raw = base_res;
        end else begin : gen_full_result
            assign alu_res_raw = op_word ? word_res : normal_res;
        end
    endgenerate
    wire alu_result_write_active =
        (int_assert_i != `INT_ASSERT) && req_alu_i && reg_we_i;
    wire agu_forward_op = op_add | op_sub | op_lui | op_auipc | op_shift_add;
    wire [`REG_DATA_WIDTH-1:0] agu_forward_res =
        op_lui ? mux_op2 : adder_res[`REG_DATA_WIDTH-1:0];

    // 所有算术逻辑操作都需要写回寄存器
    // 如果misaligned_fetch_i为1，则忽略op_jump
    wire alu_r_we = !(int_assert_i) && (req_alu_i) && reg_we_i;

    // 目标寄存器地址逻辑
    wire [4:0] alu_r_waddr = (int_assert_i == `INT_ASSERT || misaligned_fetch_i) ? 5'b0 : alu_rd_i;

    // 握手失败时输出stall信号
    assign alu_stall_o = reg_we_o & ~wb_ready_i;

    // Payload consumers are qualified by reg_we_o.  Keep that valid bit off
    // the wide result bus so dependent ALU feedback does not traverse a final
    // zeroing mux before reaching the bypass bank.
    assign result_o    = alu_res_raw;
    assign agu_forward_result_o = agu_forward_res;
    assign agu_forward_valid_o = alu_result_write_active && agu_forward_op;
    assign compare_eq_o = compare_eq;
    assign compare_lt_signed_o = compare_lt_signed;
    assign compare_lt_unsigned_o = compare_lt_unsigned;
    assign reg_we_o    = alu_r_we;
    assign reg_waddr_o = COMPACT_STAGE3_WADDR ? `ZeroReg : alu_r_waddr;
    assign commit_id_o = commit_id_i;

endmodule

// Balanced 32-bit leading/trailing-zero and population counters.  Each
// leading/trailing-zero level combines two equal-size groups, so operand data
// crosses five LUT-sized decisions instead of the linear priority chain
// inferred from an imperative found-one loop.  Population count uses the same
// balanced reduction shape.
module exu_alu_bitcount32 (
    input  wire [31:0] data_i,
    output wire [5:0]  clz_o,
    output wire [5:0]  ctz_o,
    output wire [5:0]  cpop_o
);

    wire [15:0] clz_v2;
    wire [15:0] ctz_v2;
    wire         clz_c2 [0:15];
    wire         ctz_c2 [0:15];
    wire [1:0]   pop2   [0:15];

    genvar i;
    generate
        for (i = 0; i < 16; i = i + 1) begin : gen_pair_count
            assign clz_v2[i] = |data_i[(i*2) +: 2];
            assign ctz_v2[i] = clz_v2[i];
            assign clz_c2[i] = !data_i[(i*2)+1];
            assign ctz_c2[i] = !data_i[i*2];
            assign pop2[i] = {1'b0, data_i[i*2]} +
                             {1'b0, data_i[(i*2)+1]};
        end
    endgenerate

    wire [7:0] clz_v4;
    wire [7:0] ctz_v4;
    wire [1:0] clz_c4 [0:7];
    wire [1:0] ctz_c4 [0:7];
    wire [2:0] pop4   [0:7];
    generate
        for (i = 0; i < 8; i = i + 1) begin : gen_quad_count
            assign clz_v4[i] = clz_v2[(i*2)+1] | clz_v2[i*2];
            assign ctz_v4[i] = ctz_v2[i*2] | ctz_v2[(i*2)+1];
            assign clz_c4[i] = clz_v2[(i*2)+1] ?
                {1'b0, clz_c2[(i*2)+1]} : {1'b1, clz_c2[i*2]};
            assign ctz_c4[i] = ctz_v2[i*2] ?
                {1'b0, ctz_c2[i*2]} : {1'b1, ctz_c2[(i*2)+1]};
            assign pop4[i] = {1'b0, pop2[i*2]} +
                             {1'b0, pop2[(i*2)+1]};
        end
    endgenerate

    wire [3:0] clz_v8;
    wire [3:0] ctz_v8;
    wire [2:0] clz_c8 [0:3];
    wire [2:0] ctz_c8 [0:3];
    wire [3:0] pop8   [0:3];
    generate
        for (i = 0; i < 4; i = i + 1) begin : gen_oct_count
            assign clz_v8[i] = clz_v4[(i*2)+1] | clz_v4[i*2];
            assign ctz_v8[i] = ctz_v4[i*2] | ctz_v4[(i*2)+1];
            assign clz_c8[i] = clz_v4[(i*2)+1] ?
                {1'b0, clz_c4[(i*2)+1]} : {1'b1, clz_c4[i*2]};
            assign ctz_c8[i] = ctz_v4[i*2] ?
                {1'b0, ctz_c4[i*2]} : {1'b1, ctz_c4[(i*2)+1]};
            assign pop8[i] = {1'b0, pop4[i*2]} +
                             {1'b0, pop4[(i*2)+1]};
        end
    endgenerate

    wire [1:0] clz_v16;
    wire [1:0] ctz_v16;
    wire [3:0] clz_c16 [0:1];
    wire [3:0] ctz_c16 [0:1];
    wire [4:0] pop16   [0:1];
    generate
        for (i = 0; i < 2; i = i + 1) begin : gen_half_count
            assign clz_v16[i] = clz_v8[(i*2)+1] | clz_v8[i*2];
            assign ctz_v16[i] = ctz_v8[i*2] | ctz_v8[(i*2)+1];
            assign clz_c16[i] = clz_v8[(i*2)+1] ?
                {1'b0, clz_c8[(i*2)+1]} : {1'b1, clz_c8[i*2]};
            assign ctz_c16[i] = ctz_v8[i*2] ?
                {1'b0, ctz_c8[i*2]} : {1'b1, ctz_c8[(i*2)+1]};
            assign pop16[i] = {1'b0, pop8[i*2]} +
                              {1'b0, pop8[(i*2)+1]};
        end
    endgenerate

    wire clz_v32 = clz_v16[1] | clz_v16[0];
    wire ctz_v32 = ctz_v16[0] | ctz_v16[1];
    wire [4:0] clz_c32 = clz_v16[1] ?
        {1'b0, clz_c16[1]} : {1'b1, clz_c16[0]};
    wire [4:0] ctz_c32 = ctz_v16[0] ?
        {1'b0, ctz_c16[0]} : {1'b1, ctz_c16[1]};

    assign clz_o = clz_v32 ? {1'b0, clz_c32} : 6'd32;
    assign ctz_o = ctz_v32 ? {1'b0, ctz_c32} : 6'd32;
    assign cpop_o = {1'b0, pop16[0]} + {1'b0, pop16[1]};

endmodule
