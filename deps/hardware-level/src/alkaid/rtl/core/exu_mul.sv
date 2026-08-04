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
    input wire mul_op_clmul_i,
    input wire mul_op_clmulh_i,
    input wire mul_op_clmulr_i,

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

    // Zbc shares the existing MUL writeback port.  Each registered iteration
    // consumes a 16-bit multiplier chunk, so RV32 completes in two cycles and
    // RV64 in four.  The chunk XOR tree stays entirely between local Zbc
    // registers, avoiding a full-width carry-less multiplier on the P5
    // execution-to-writeback path.
    localparam integer ZBC_CHUNK_BITS = 16;
    localparam integer ZBC_CHUNKS = `REG_DATA_WIDTH / ZBC_CHUNK_BITS;
    localparam integer ZBC_COUNT_WIDTH = (`REG_DATA_WIDTH == 64) ? 2 : 1;
    localparam [ZBC_COUNT_WIDTH-1:0] ZBC_LAST_COUNT = ZBC_CHUNKS - 1;
    reg zbc_busy_q;
    reg zbc_valid_q;
    reg [ZBC_COUNT_WIDTH-1:0] zbc_count_q;
    reg [(2*`REG_DATA_WIDTH)-1:0] zbc_acc_q;
    reg [(2*`REG_DATA_WIDTH)-1:0] zbc_multiplicand_q;
    reg [`REG_DATA_WIDTH-1:0] zbc_multiplier_q;
    reg [`REG_DATA_WIDTH-1:0] zbc_result_q;
    reg [`REG_ADDR_WIDTH-1:0] zbc_waddr_q;
    reg [`COMMIT_ID_WIDTH-1:0] zbc_commit_id_q;
    reg zbc_ticket_valid_q;
    reg zbc_op_clmulh_q;
    reg zbc_op_clmulr_q;

    wire zbc_request_kind = mul_op_clmul_i | mul_op_clmulh_i | mul_op_clmulr_i;
    wire zbc_request = req_mul_i && !int_assert_i && zbc_request_kind;
    wire normal_mul_request = req_mul_i && !int_assert_i && !zbc_request_kind;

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

    // Do not begin a Zbc operation until the normal multiplier and its local
    // throughput buffer are empty.  This gives the two implementations one
    // unambiguous owner of the shared writeback interface.
    wire zbc_start = zbc_request && !zbc_busy_q && !zbc_valid_q &&
                     !mul_valid && !buffer_req_valid && mul_input_ready;
    wire is_mul_op = normal_mul_request && !zbc_busy_q;
    // Keep the 16 partial products in a balanced XOR tree.  Constant shifts
    // are wiring, and the four reduction levels are local to the Zbc engine.
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term0  = zbc_multiplier_q[0]  ? zbc_multiplicand_q        : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term1  = zbc_multiplier_q[1]  ? (zbc_multiplicand_q << 1)  : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term2  = zbc_multiplier_q[2]  ? (zbc_multiplicand_q << 2)  : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term3  = zbc_multiplier_q[3]  ? (zbc_multiplicand_q << 3)  : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term4  = zbc_multiplier_q[4]  ? (zbc_multiplicand_q << 4)  : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term5  = zbc_multiplier_q[5]  ? (zbc_multiplicand_q << 5)  : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term6  = zbc_multiplier_q[6]  ? (zbc_multiplicand_q << 6)  : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term7  = zbc_multiplier_q[7]  ? (zbc_multiplicand_q << 7)  : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term8  = zbc_multiplier_q[8]  ? (zbc_multiplicand_q << 8)  : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term9  = zbc_multiplier_q[9]  ? (zbc_multiplicand_q << 9)  : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term10 = zbc_multiplier_q[10] ? (zbc_multiplicand_q << 10) : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term11 = zbc_multiplier_q[11] ? (zbc_multiplicand_q << 11) : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term12 = zbc_multiplier_q[12] ? (zbc_multiplicand_q << 12) : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term13 = zbc_multiplier_q[13] ? (zbc_multiplicand_q << 13) : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term14 = zbc_multiplier_q[14] ? (zbc_multiplicand_q << 14) : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_term15 = zbc_multiplier_q[15] ? (zbc_multiplicand_q << 15) : {(2*`REG_DATA_WIDTH){1'b0}};
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor01 = zbc_term0 ^ zbc_term1;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor23 = zbc_term2 ^ zbc_term3;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor45 = zbc_term4 ^ zbc_term5;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor67 = zbc_term6 ^ zbc_term7;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor89 = zbc_term8 ^ zbc_term9;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor1011 = zbc_term10 ^ zbc_term11;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor1213 = zbc_term12 ^ zbc_term13;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor1415 = zbc_term14 ^ zbc_term15;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor0123 = zbc_xor01 ^ zbc_xor23;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor4567 = zbc_xor45 ^ zbc_xor67;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor891011 = zbc_xor89 ^ zbc_xor1011;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_xor12131415 = zbc_xor1213 ^ zbc_xor1415;
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_chunk_product =
        (zbc_xor0123 ^ zbc_xor4567) ^ (zbc_xor891011 ^ zbc_xor12131415);
    wire [(2*`REG_DATA_WIDTH)-1:0] zbc_acc_next = zbc_acc_q ^ zbc_chunk_product;
    wire zbc_last_cycle = (zbc_count_q == ZBC_LAST_COUNT);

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
        (is_mul_op || buffer_req_valid);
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
    wire zbc_stall = (zbc_request && !zbc_start) ||
                     (normal_mul_request && zbc_busy_q);
    assign mul_stall_flag_o = zbc_stall || ((AREA_OPT || SINGLE_CYCLE_RV32) ?
        (is_mul_op && !mul_input_ready) :
        (is_mul_op && buffer_req_valid && !buffer_send));

    // The response is held until WBU accepts it, matching the normal MUL
    // handshake.  A clmulr result is the carry-less product shifted right by
    // XLEN-1, as specified by Zbc.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            zbc_busy_q         <= 1'b0;
            zbc_valid_q        <= 1'b0;
            zbc_count_q        <= {ZBC_COUNT_WIDTH{1'b0}};
            zbc_acc_q          <= {(2*`REG_DATA_WIDTH){1'b0}};
            zbc_multiplicand_q <= {(2*`REG_DATA_WIDTH){1'b0}};
            zbc_multiplier_q   <= {`REG_DATA_WIDTH{1'b0}};
            zbc_result_q       <= {`REG_DATA_WIDTH{1'b0}};
            zbc_waddr_q        <= {`REG_ADDR_WIDTH{1'b0}};
            zbc_commit_id_q    <= {`COMMIT_ID_WIDTH{1'b0}};
            zbc_ticket_valid_q <= 1'b0;
            zbc_op_clmulh_q    <= 1'b0;
            zbc_op_clmulr_q    <= 1'b0;
        end else if (zbc_start) begin
            zbc_busy_q         <= 1'b1;
            zbc_valid_q        <= 1'b0;
            zbc_count_q        <= {ZBC_COUNT_WIDTH{1'b0}};
            zbc_acc_q          <= {(2*`REG_DATA_WIDTH){1'b0}};
            zbc_multiplicand_q <= {{`REG_DATA_WIDTH{1'b0}}, current_reg1_rdata_mux};
            zbc_multiplier_q   <= current_reg2_rdata_mux;
            zbc_waddr_q        <= reg_waddr_i;
            zbc_commit_id_q    <= commit_id_i;
            zbc_ticket_valid_q <= stage3_ticket_valid_i;
            zbc_op_clmulh_q    <= mul_op_clmulh_i;
            zbc_op_clmulr_q    <= mul_op_clmulr_i;
        end else if (zbc_busy_q && !zbc_valid_q) begin
            if (zbc_last_cycle) begin
                zbc_valid_q <= 1'b1;
                if (zbc_op_clmulh_q) begin
                    zbc_result_q <= zbc_acc_next[(2*`REG_DATA_WIDTH)-1:`REG_DATA_WIDTH];
                end else if (zbc_op_clmulr_q) begin
                    zbc_result_q <= zbc_acc_next[(2*`REG_DATA_WIDTH)-2:`REG_DATA_WIDTH-1];
                end else begin
                    zbc_result_q <= zbc_acc_next[`REG_DATA_WIDTH-1:0];
                end
            end else begin
                zbc_acc_q          <= zbc_acc_next;
                zbc_multiplicand_q <= zbc_multiplicand_q << ZBC_CHUNK_BITS;
                zbc_multiplier_q   <= zbc_multiplier_q >> ZBC_CHUNK_BITS;
                zbc_count_q        <= zbc_count_q + 1'b1;
            end
        end else if (zbc_valid_q && wb_ready) begin
            zbc_busy_q         <= 1'b0;
            zbc_valid_q        <= 1'b0;
            zbc_ticket_valid_q <= 1'b0;
        end
    end

    wire response_valid = zbc_valid_q ? 1'b1 : mul_valid;
    wire [`REG_DATA_WIDTH-1:0] response_wdata = zbc_valid_q ? zbc_result_q : mul_result;
    wire [`REG_ADDR_WIDTH-1:0] response_waddr = zbc_valid_q ? zbc_waddr_q : mul_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] response_commit_id =
        zbc_valid_q ? zbc_commit_id_q : mul_commit_id;

    // 结果写回
    assign reg_wdata_o = response_wdata;
    assign reg_waddr_o = response_waddr;
    assign commit_id_o = response_commit_id;
    // rd=x0 requests are executed for normal MUL pipeline timing, but IDU does
    // not allocate them a scoreboard/commit entry.  Suppress their completion
    // so a younger long-latency instruction cannot inherit the unallocated ID.
    assign reg_we_o = response_valid &&
                      (COMPACT_STAGE3_WADDR ? stage3_ticket_valid_o :
                       (response_waddr != `ZeroReg));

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

    assign stage3_ticket_valid_o = zbc_valid_q ?
        (COMPACT_STAGE3_WADDR && zbc_ticket_valid_q) :
        (SINGLE_CYCLE_RV32 && mul_valid && stage3_ticket_valid_q);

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
