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

// 乘法控制单元 - 管理流水线乘法器
module exu_mul #(
    parameter bit AREA_OPT = 1'b0,
    // P3 can replace the RV32 iterative multiplier by a registered full
    // product while keeping the external EX/WBU handshake unchanged.
    parameter bit SINGLE_CYCLE_RV32 = 1'b0,
    // In the P3 ticket profile HDU, rather than this producer, owns rd.
    parameter bit COMPACT_STAGE3_WADDR = 1'b0
) (
    input wire clk,
    input wire rst_n,
    input wire wb_ready,

    // 指令和操作数输入
    input wire [ `REG_ADDR_WIDTH-1:0] reg_waddr_i,
    input wire [ `REG_DATA_WIDTH-1:0] reg1_rdata_i,
    input wire [ `REG_DATA_WIDTH-1:0] reg2_rdata_i,
    // 旁路输入和选择信号
    input wire [ `REG_DATA_WIDTH-1:0] alu_result_bypass_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_result_bypass_op2_i,
    input wire                        mul_pass_op1_i,
    input wire                        mul_pass_op2_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    // P3 dispatch allocates a tag only for an architecturally owned request.
    // Capture that one-bit proof beside the registered P3 multiplier result.
    input wire                        stage3_ticket_valid_i,

    // 译码输入
    input wire req_mul_i,
    input wire mul_op_mul_i,
    input wire mul_op_mulh_i,
    input wire mul_op_mulhsu_i,
    input wire mul_op_mulhu_i,

    // 中断信号
    input wire int_assert_i,

    // 控制输出
    output wire mul_stall_flag_o,

    // 寄存器写回接口
    output wire [ `REG_DATA_WIDTH-1:0] reg_wdata_o,
    output wire                        reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire                        stage3_ticket_valid_o
);

    // 乘法器输出信号
    wire [`REG_DATA_WIDTH-1:0] mul_result;
    wire mul_valid;
    wire [`REG_ADDR_WIDTH-1:0] mul_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id;
    wire mul_input_ready;
    wire mul_fast_input_ready;
    wire mul_slow_input_ready;

    wire [3:0] mul_op_mux;
    wire ctrl_ready;
    wire mul_valid_in;
    wire [`REG_DATA_WIDTH-1:0] mul_multiplicand;
    wire [`REG_DATA_WIDTH-1:0] mul_multiplier;
    reg stage3_ticket_valid_q;

    // 直接使用输入的总乘法信号
    wire is_mul_op = req_mul_i && !int_assert_i;

    // Buffer寄存器定义
    reg [`REG_ADDR_WIDTH-1:0] waddr_buffer;
    reg [`REG_DATA_WIDTH-1:0] multiplicand_buffer;
    reg [`REG_DATA_WIDTH-1:0] multiplier_buffer;
    reg [`COMMIT_ID_WIDTH-1:0] commit_id_buffer;
    reg [3:0] mul_op_buffer;  // 4位：mul_op_mulhu_i, mul_op_mulhsu_i, mul_op_mulh_i, mul_op_mul_i
    reg buffer_fast_low;
    reg buffer_req_valid;
    reg buffer_sel_op1;
    reg buffer_sel_op2;
    reg buffer_sel_meta;

    // Buffer数据选择
    wire use_buffer = buffer_req_valid;
    // 旁路mux
    wire [`REG_DATA_WIDTH-1:0] current_reg1_rdata_mux =
        mul_pass_op1_i ? alu_result_bypass_op1_i : reg1_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] current_reg2_rdata_mux =
        mul_pass_op2_i ? alu_result_bypass_op2_i : reg2_rdata_i;
    wire current_uses_bypass = is_mul_op && (mul_pass_op1_i || mul_pass_op2_i);
    wire [3:0] current_mul_op_data =
        {mul_op_mulhu_i, mul_op_mulhsu_i, mul_op_mulh_i, mul_op_mul_i};
    wire current_low_result_op =
        ((`REG_DATA_WIDTH == 32) &&
         ((current_mul_op_data == 4'b0001) || (current_mul_op_data == 4'b0011))) ||
        ((`REG_DATA_WIDTH == 64) && (current_mul_op_data == 4'b0011));
    wire current_multiplicand_sext16 =
        (current_reg1_rdata_mux[`REG_DATA_WIDTH-1:16] ==
         {(`REG_DATA_WIDTH-16){current_reg1_rdata_mux[15]}});
    wire current_multiplier_sext16 =
        (current_reg2_rdata_mux[`REG_DATA_WIDTH-1:16] ==
         {(`REG_DATA_WIDTH-16){current_reg2_rdata_mux[15]}});
    wire current_multiplicand_zext16 =
        (current_reg1_rdata_mux[`REG_DATA_WIDTH-1:16] ==
         {(`REG_DATA_WIDTH-16){1'b0}});
    wire current_multiplier_zext16 =
        (current_reg2_rdata_mux[`REG_DATA_WIDTH-1:16] ==
         {(`REG_DATA_WIDTH-16){1'b0}});
    wire current_fast_low_op = !AREA_OPT && !SINGLE_CYCLE_RV32 &&
        current_low_result_op &&
        (current_multiplicand_sext16 || current_multiplicand_zext16) &&
        (current_multiplier_sext16 || current_multiplier_zext16);
    // A bypass-fed fast17 request now terminates at the multiplier's local
    // operand registers, so it no longer needs the extra EXU buffer cycle.
    // Keep buffering wide/high-half bypass requests to avoid recreating a
    // bypass -> segmented partial-product timing path.
    // The iterative area engine exposes state-only readiness and captures all
    // operands at its input boundary.  Its caller can therefore hold a busy
    // request in the dispatch register instead of duplicating the complete
    // request in this local throughput buffer.
    wire current_requires_buffer = !AREA_OPT && !SINGLE_CYCLE_RV32 &&
        current_uses_bypass && !current_fast_low_op;
    wire current_direct_send = is_mul_op && !current_requires_buffer;
    wire [`REG_DATA_WIDTH-1:0] reg1_rdata_mux =
        (AREA_OPT || SINGLE_CYCLE_RV32) ? current_reg1_rdata_mux :
        (buffer_sel_op1 ? multiplicand_buffer : current_reg1_rdata_mux);
    wire [`REG_DATA_WIDTH-1:0] reg2_rdata_mux =
        (AREA_OPT || SINGLE_CYCLE_RV32) ? current_reg2_rdata_mux :
        (buffer_sel_op2 ? multiplier_buffer : current_reg2_rdata_mux);
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_mux =
        (AREA_OPT || SINGLE_CYCLE_RV32) ? reg_waddr_i :
        (buffer_sel_meta ? waddr_buffer : reg_waddr_i);
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_mux =
        (AREA_OPT || SINGLE_CYCLE_RV32) ? commit_id_i :
        (buffer_sel_meta ? commit_id_buffer : commit_id_i);
    wire [3:0] mul_op_mux_data =
        (AREA_OPT || SINGLE_CYCLE_RV32) ? current_mul_op_data :
        (buffer_sel_meta ? mul_op_buffer : current_mul_op_data);

    // 乘法器输入
    assign mul_op_mux       = mul_op_mux_data;
    assign mul_multiplicand = reg1_rdata_mux;
    assign mul_multiplier   = reg2_rdata_mux;

    // 状态式乘法器控制逻辑
    wire ctrl_stall = mul_valid & ~wb_ready;
    assign ctrl_ready = !ctrl_stall;
    // Once a request is buffered, its fast/slow classification is registered
    // beside the operands.  Select readiness from that one-bit token instead
    // of re-decoding the wide buffered/current operand mux.  This preserves
    // the multiplier handshake while terminating the bypass-data -> MUL-ready
    // -> EXU-stall feedback at a local register boundary.
    wire buffer_input_ready = buffer_fast_low ?
        mul_fast_input_ready : mul_slow_input_ready;
    wire buffer_send = buffer_req_valid && buffer_input_ready;
    assign mul_valid_in = (AREA_OPT || SINGLE_CYCLE_RV32) ?
        (is_mul_op && mul_input_ready) :
        (buffer_req_valid ? buffer_send :
         (current_direct_send && mul_input_ready));

    // This broad token clocks only the multiplier's local DSP operands. A
    // real fast request is always either the current MUL request or the
    // buffered request; extra captures for waiting/slow requests have no
    // architectural effect. Keeping operand-dependent fast/slow
    // classification out of this token removes wide bypass data from the DSP
    // clock-enable cone.
    wire mul_operand_capture = (AREA_OPT || SINGLE_CYCLE_RV32) ? is_mul_op :
        (req_mul_i || buffer_req_valid);
    wire buffer_write_en =
        !AREA_OPT && !SINGLE_CYCLE_RV32 && is_mul_op &&
        ((!buffer_req_valid && !mul_input_ready) ||
         (!buffer_req_valid && current_requires_buffer) ||
         (buffer_req_valid && buffer_send));

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            buffer_req_valid <= 1'b0;
            buffer_sel_op1   <= 1'b0;
            buffer_sel_op2   <= 1'b0;
            buffer_sel_meta  <= 1'b0;
        end else if (buffer_write_en) begin
            buffer_req_valid <= 1'b1;
            buffer_sel_op1   <= 1'b1;
            buffer_sel_op2   <= 1'b1;
            buffer_sel_meta  <= 1'b1;
        end else if (buffer_send) begin
            buffer_req_valid <= 1'b0;
            buffer_sel_op1   <= 1'b0;
            buffer_sel_op2   <= 1'b0;
            buffer_sel_meta  <= 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (buffer_write_en) begin
            waddr_buffer        <= reg_waddr_i;
            multiplicand_buffer <= current_reg1_rdata_mux;
            multiplier_buffer   <= current_reg2_rdata_mux;
            commit_id_buffer    <= commit_id_i;
            mul_op_buffer       <= {mul_op_mulhu_i, mul_op_mulhsu_i, mul_op_mulh_i, mul_op_mul_i};
            buffer_fast_low     <= current_fast_low_op;
        end
    end

    // The area profile holds the current dispatch payload until the iterative
    // engine is ready.  The throughput profile retains its one-entry queue.
    assign mul_stall_flag_o = (AREA_OPT || SINGLE_CYCLE_RV32) ?
        (is_mul_op && !mul_input_ready) :
        (is_mul_op && buffer_req_valid && !buffer_send);

    // 结果写回
    assign reg_wdata_o = mul_result;
    assign reg_waddr_o = mul_waddr;
    assign commit_id_o = mul_commit_id;
    // rd=x0 requests are executed for normal MUL pipeline timing, but IDU does
    // not allocate them a scoreboard/commit entry.  Suppress their completion
    // so a younger long-latency instruction cannot inherit the unallocated ID.
    assign reg_we_o = mul_valid &&
                      (COMPACT_STAGE3_WADDR ? stage3_ticket_valid_o :
                       (mul_waddr != `ZeroReg));

    // Only the P3 RV32 single-cycle implementation has a result that crosses
    // this module's registered output boundary.  Its ticket must follow the
    // same valid/ready lifetime; P4/P5 deliberately retain their old paths.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stage3_ticket_valid_q <= 1'b0;
        end else if (SINGLE_CYCLE_RV32) begin
            if (mul_valid_in) begin
                stage3_ticket_valid_q <= stage3_ticket_valid_i;
            end else if (mul_valid && wb_ready) begin
                stage3_ticket_valid_q <= 1'b0;
            end
        end else begin
            stage3_ticket_valid_q <= 1'b0;
        end
    end

    assign stage3_ticket_valid_o = SINGLE_CYCLE_RV32 && mul_valid &&
                                   stage3_ticket_valid_q;

    mul #(
        .AREA_OPT(AREA_OPT),
        .SINGLE_CYCLE_RV32(SINGLE_CYCLE_RV32),
        .COMPACT_STAGE3_WADDR(COMPACT_STAGE3_WADDR)
    ) u_mul (
        .clk           (clk),
        .rst_n         (rst_n),
        .multiplicand_i(mul_multiplicand),
        .multiplier_i  (mul_multiplier),
        .operand_capture_i(mul_operand_capture),
        .valid_in      (mul_valid_in),
        .ctrl_ready_i  (ctrl_ready),
        .op_i          (mul_op_mux),
        .reg_waddr_i   (reg_waddr_mux),
        .commit_id_i   (commit_id_mux),
        .result_o      (mul_result),
        .valid_o       (mul_valid),
        .reg_waddr_o   (mul_waddr),
        .commit_id_o   (mul_commit_id),
        .ready_o       (mul_input_ready),
        .fast_ready_o  (mul_fast_input_ready),
        .slow_ready_o  (mul_slow_input_ready)
    );


endmodule
