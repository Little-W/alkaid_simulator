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

    // ALU操作数选择 - 支持前递
    localparam int SHAMT_W = (`REG_DATA_WIDTH == 64) ? 6 : 5;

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

    // 指令分类信号 - 便于复用运算器
    wire        op_addsub = op_add | op_sub;  // 加减法操作
    wire        op_shift = op_sll | op_srl | op_sra;  // 移位操作
    wire        op_logic = op_xor | op_or | op_and;  // 逻辑操作
    wire        op_compare = op_slt | op_sltu;  // 比较操作
    wire        op_mvop2 = op_lui;  // 直接使用操作数2

    wire [SHAMT_W-1:0] shamt = mux_op2[SHAMT_W-1:0];
    wire [4:0] shamt_word = mux_op2[4:0];
    wire signed [`REG_DATA_WIDTH-1:0] mux_op1_signed = $signed(mux_op1);
    wire [31:0] word_sll = mux_op1[31:0] << shamt_word;
    wire [31:0] word_srl = mux_op1[31:0] >> shamt_word;
    wire [31:0] word_sra = $signed(mux_op1[31:0]) >>> shamt_word;
    wire [(2*`REG_DATA_WIDTH)-1:0] sra_ext = {{`REG_DATA_WIDTH{mux_op1[`REG_DATA_WIDTH-1]}}, mux_op1};
    wire [`REG_DATA_WIDTH-1:0] sra_full = sra_ext >> shamt;

    wire [`REG_DATA_WIDTH-1:0] sll_res = op_word ? {{(`REG_DATA_WIDTH-32){word_sll[31]}}, word_sll} :
                                                   (mux_op1 << shamt);
    wire [`REG_DATA_WIDTH-1:0] srl_res = op_word ? {{(`REG_DATA_WIDTH-32){word_srl[31]}}, word_srl} :
                                                   (mux_op1 >> shamt);
    wire [`REG_DATA_WIDTH-1:0] sra_res = op_word ? {{(`REG_DATA_WIDTH-32){word_sra[31]}}, word_sra} :
                                                   sra_full;

    //////////////////////////////////////////////////////////////
    // 2. 实现加减法器 - 统一处理加减法和比较操作
    //////////////////////////////////////////////////////////////
    wire [`REG_DATA_WIDTH-1:0] adder_in1;
    wire [`REG_DATA_WIDTH-1:0] adder_in2;
    wire adder_cin;
    wire [`REG_DATA_WIDTH:0] adder_res;

    // 标识无符号操作
    wire op_unsigned = op_sltu;

    // 加减法操作 - 复用于加减法、比较、地址计算等
    wire adder_op = op_addsub | op_compare | op_auipc | op_jump;

    // 操作数选择 - 使用门控优化
    // 无符号操作时不进行符号扩展
    assign adder_in1 = {`REG_DATA_WIDTH{adder_op}} & mux_op1;
    assign adder_in2 = {`REG_DATA_WIDTH{adder_op}} & (op_sub | op_compare ? ~mux_op2 : mux_op2);
    assign adder_cin = adder_op & (op_sub | op_compare);

    // 执行加法运算
    assign adder_res = {1'b0, adder_in1} + {1'b0, adder_in2} + {{`REG_DATA_WIDTH{1'b0}}, adder_cin};

    //////////////////////////////////////////////////////////////
    // 3. 实现逻辑运算单元 - XOR, OR, AND
    //////////////////////////////////////////////////////////////
    wire [`REG_DATA_WIDTH-1:0] xor_res = {`REG_DATA_WIDTH{op_xor}} & (mux_op1 ^ mux_op2);
    wire [`REG_DATA_WIDTH-1:0] or_res = {`REG_DATA_WIDTH{op_or}} & (mux_op1 | mux_op2);
    wire [`REG_DATA_WIDTH-1:0] and_res = {`REG_DATA_WIDTH{op_and}} & (mux_op1 & mux_op2);

    //////////////////////////////////////////////////////////////
    // 4. 实现比较运算结果
    //////////////////////////////////////////////////////////////
    // 有符号比较结果: mux_op1 < mux_op2
    // 对于有符号比较，需要考虑两种情况：
    // 1. 如果两个操作数符号不同，则负数 < 正数
    // 2. 如果两个操作数符号相同，则比较减法结果的符号位
    wire op1_sign = op_word ? mux_op1[31] : mux_op1[`REG_DATA_WIDTH-1];
    wire op2_sign = op_word ? mux_op2[31] : mux_op2[`REG_DATA_WIDTH-1];
    wire signs_differ = op1_sign != op2_sign;

    // 当符号不同时，op1为负数则op1<op2
    // 当符号相同时，检查减法结果的符号位
    wire is_lt_signed = signs_differ ? op1_sign : (op_word ? adder_res[31] : adder_res[`REG_DATA_WIDTH-1]);

    // 无符号比较结果: mux_op1 < mux_op2
    // 对于无符号比较，直接检查加法器的进位输出
    // 注意：进行减法运算时为(A + ~B + 1)，如果结果有进位，则表示A >= B
    // 如果无进位(adder_res[32]=0)，则表示发生借位，即A < B
    wire is_lt_unsigned = ~adder_res[`REG_DATA_WIDTH];

    // 生成比较结果，将最低位设置为比较结果，高位全为0
    wire [`REG_DATA_WIDTH-1:0] slt_res = {{(`REG_DATA_WIDTH-1){1'b0}}, is_lt_signed};
    wire [`REG_DATA_WIDTH-1:0] sltu_res = {{(`REG_DATA_WIDTH-1){1'b0}}, is_lt_unsigned};

    //////////////////////////////////////////////////////////////
    // 5. LUI操作结果 - 直接使用操作数2
    //////////////////////////////////////////////////////////////
    wire [`REG_DATA_WIDTH-1:0] lui_res = mux_op2;

    //////////////////////////////////////////////////////////////
    // 6. 结果选择器 - 根据操作类型选择最终结果
    //////////////////////////////////////////////////////////////
    wire [`REG_DATA_WIDTH-1:0] base_adder_res = adder_res[`REG_DATA_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] word_adder_res = {{(`REG_DATA_WIDTH-32){base_adder_res[31]}}, base_adder_res[31:0]};
    wire [`REG_DATA_WIDTH-1:0] alu_addsub_res = op_word ? word_adder_res : base_adder_res;
    wire [`REG_DATA_WIDTH-1:0] alu_res =
        ({`REG_DATA_WIDTH{int_assert_i == `INT_ASSERT}} & {`REG_DATA_WIDTH{1'b0}}) |
        ({`REG_DATA_WIDTH{!req_alu_i}} & {`REG_DATA_WIDTH{1'b0}}) |
        ({`REG_DATA_WIDTH{op_add | op_auipc | op_jump}} & alu_addsub_res) |
        ({`REG_DATA_WIDTH{op_sub}} & alu_addsub_res) |
        ({`REG_DATA_WIDTH{op_xor}} & xor_res) |
        ({`REG_DATA_WIDTH{op_or}} & or_res) |
        ({`REG_DATA_WIDTH{op_and}} & and_res) |
        ({`REG_DATA_WIDTH{op_sll}} & sll_res) |
        ({`REG_DATA_WIDTH{op_srl}} & srl_res) |
        ({`REG_DATA_WIDTH{op_sra}} & sra_res) |
        ({`REG_DATA_WIDTH{op_slt}} & slt_res) |
        ({`REG_DATA_WIDTH{op_sltu}} & sltu_res) |
        ({`REG_DATA_WIDTH{op_lui}} & lui_res);

    // 所有算术逻辑操作都需要写回寄存器
    // 如果misaligned_fetch_i为1，则忽略op_jump
    wire alu_r_we = !(int_assert_i) && (req_alu_i) && reg_we_i;

    // 目标寄存器地址逻辑
    wire [4:0] alu_r_waddr = (int_assert_i == `INT_ASSERT || misaligned_fetch_i) ? 5'b0 : alu_rd_i;

    // 增加写回数据寄存器
    reg [`REG_DATA_WIDTH-1:0] last_result_reg;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            last_result_reg <= '0;
        end else if (reg_we_o & wb_ready_i) begin
            last_result_reg <= alu_res;
        end
    end

`ifdef DEBUG_RV64_SRLIW
    always_ff @(posedge clk) begin
        if (rst_n && req_alu_i && op_srl && op_word) begin
            $display("DEBUG_SRLIW op1=%h op2=%h shamt=%0d res=%h", mux_op1, mux_op2, shamt_word, srl_res);
        end
    end
`endif

    // 握手失败时输出stall信号
    assign alu_stall_o = reg_we_o & ~wb_ready_i;

    // 结果直接输出
    assign result_o    = alu_res;
    assign reg_we_o    = alu_r_we;
    assign reg_waddr_o = alu_r_waddr;
    assign commit_id_o = commit_id_i;
    assign alu_result_bypass_o = last_result_reg;  // ALU结果旁路输出

endmodule
