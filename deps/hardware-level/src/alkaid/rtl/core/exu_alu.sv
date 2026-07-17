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
    parameter bit ENABLE_ZBS  = 1'b0
) (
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

    function automatic [`REG_DATA_WIDTH-1:0] reverse_bits;
        input [`REG_DATA_WIDTH-1:0] data;
        integer i;
        begin
            for (i = 0; i < `REG_DATA_WIDTH; i = i + 1) begin
                reverse_bits[i] = data[`REG_DATA_WIDTH-1-i];
            end
        end
    endfunction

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
    wire [`REG_DATA_WIDTH-1:0] slt_res =
        {{(`REG_DATA_WIDTH-1){1'b0}}, compare_lt_signed};
    wire [`REG_DATA_WIDTH-1:0] sltu_res =
        {{(`REG_DATA_WIDTH-1){1'b0}}, compare_lt_unsigned};
    wire [`REG_DATA_WIDTH-1:0] min_res =
        compare_lt_signed ? alu_op1 : mux_op2;
    wire [`REG_DATA_WIDTH-1:0] max_res =
        compare_lt_signed ? mux_op2 : alu_op1;
    wire [`REG_DATA_WIDTH-1:0] minu_res =
        compare_lt_unsigned ? alu_op1 : mux_op2;
    wire [`REG_DATA_WIDTH-1:0] maxu_res =
        compare_lt_unsigned ? mux_op2 : alu_op1;

    // 复用左移器实现 SLL/SRL/SRA，右移通过位反转进入同一个 barrel shifter。
    wire        op_shift = (op_sll | op_srl | op_sra) & ~op_word;
    wire [`REG_DATA_WIDTH-1:0] shifter_src =
        (op_srl | op_sra) ? reverse_bits(alu_op1) : alu_op1;
    wire [`REG_DATA_WIDTH-1:0] shifter_in1 =
        {`REG_DATA_WIDTH{op_shift}} & shifter_src;
    wire [SHAMT_WIDTH-1:0] shifter_in2 =
        {SHAMT_WIDTH{op_shift}} & shamt;
    wire [`REG_DATA_WIDTH-1:0] shifter_res = shifter_in1 << shifter_in2;
    wire [`REG_DATA_WIDTH-1:0] sll_res = shifter_res;
    wire [`REG_DATA_WIDTH-1:0] srl_res = reverse_bits(shifter_res);
    wire [`REG_DATA_WIDTH-1:0] shift_mask =
        ~({`REG_DATA_WIDTH{1'b1}} >> shifter_in2);
    wire [`REG_DATA_WIDTH-1:0] sra_res =
        (srl_res & ~shift_mask) |
        ({`REG_DATA_WIDTH{alu_op1[`REG_DATA_WIDTH-1]}} & shift_mask);

    wire [`REG_DATA_WIDTH-1:0] xor_res = alu_op1 ^ mux_op2;
    wire [`REG_DATA_WIDTH-1:0] or_res = alu_op1 | mux_op2;
    wire [`REG_DATA_WIDTH-1:0] and_res = alu_op1 & mux_op2;
    wire [`REG_DATA_WIDTH-1:0] andn_res = alu_op1 & ~mux_op2;
    wire [`REG_DATA_WIDTH-1:0] orn_res = alu_op1 | ~mux_op2;
    wire [`REG_DATA_WIDTH-1:0] xnor_res = ~(alu_op1 ^ mux_op2);
    wire [SHAMT_WIDTH-1:0] neg_shamt = ~shamt + {{(SHAMT_WIDTH-1){1'b0}}, 1'b1};
    wire [`REG_DATA_WIDTH-1:0] rol_res = (alu_op1 << shamt) | (alu_op1 >> neg_shamt);
    wire [`REG_DATA_WIDTH-1:0] ror_res = (alu_op1 >> shamt) | (alu_op1 << neg_shamt);
    wire [`REG_DATA_WIDTH-1:0] clz_res =
        {{(`REG_DATA_WIDTH-7){1'b0}}, count_leading_zeros(alu_op1)};
    wire [`REG_DATA_WIDTH-1:0] ctz_res =
        {{(`REG_DATA_WIDTH-7){1'b0}}, count_trailing_zeros(alu_op1)};
    wire [`REG_DATA_WIDTH-1:0] cpop_res =
        {{(`REG_DATA_WIDTH-7){1'b0}}, count_ones(alu_op1)};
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
    wire [31:0] word_res32 =
        op_rol ? word_rol_res :
        op_ror ? word_ror_res :
        op_clz ? word_clz_res :
        op_ctz ? word_ctz_res :
        op_cpop ? word_cpop_res :
        op_sll ? word_sll_res :
        op_srl ? word_srl_res :
        op_sra ? word_sra_res :
        adder_res[31:0];
    wire [`REG_DATA_WIDTH-1:0] word_res = (`REG_DATA_WIDTH == 64) ? {{32{word_res32[31]}}, word_res32} : word_res32;

    wire [`REG_DATA_WIDTH-1:0] normal_res =
        op_shift_add ? adder_res[`REG_DATA_WIDTH-1:0] :
        op_andn ? andn_res :
        op_orn ? orn_res :
        op_xnor ? xnor_res :
        op_clz ? clz_res :
        op_ctz ? ctz_res :
        op_cpop ? cpop_res :
        op_min ? min_res :
        op_max ? max_res :
        op_minu ? minu_res :
        op_maxu ? maxu_res :
        op_sext_b ? sext_b_res :
        op_sext_h ? sext_h_res :
        op_zext_h ? zext_h_res :
        op_orc_b ? orc_b_res :
        op_rev8 ? rev8_res :
        op_rol ? rol_res :
        op_ror ? ror_res :
        op_bset ? bset_res :
        op_bclr ? bclr_res :
        op_binv ? binv_res :
        op_bext ? bext_res :
        (op_add | op_sub | op_auipc | op_jump) ? adder_res[`REG_DATA_WIDTH-1:0] :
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

    wire [`REG_DATA_WIDTH-1:0] alu_res_raw = op_word ? word_res : normal_res;
    wire alu_result_write_active =
        (int_assert_i != `INT_ASSERT) && req_alu_i && reg_we_i;
    wire [`REG_DATA_WIDTH-1:0] alu_res =
        alu_result_write_active ? alu_res_raw : `ZeroWord;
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

    // 结果直接输出
    assign result_o    = alu_res;
    assign agu_forward_result_o = agu_forward_res;
    assign agu_forward_valid_o = alu_result_write_active && agu_forward_op;
    assign compare_eq_o = compare_eq;
    assign compare_lt_signed_o = compare_lt_signed;
    assign compare_lt_unsigned_o = compare_lt_unsigned;
    assign reg_we_o    = alu_r_we;
    assign reg_waddr_o = alu_r_waddr;
    assign commit_id_o = commit_id_i;

endmodule
