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

/*
 16x16 分段流水乘法器。
 RV32 使用 4 个 partial product 并在 s2 后寄存归约输出；RV64 使用 16 个 partial
 product，并增加一级 row-sum 寄存器，避免单个 64x64 乘法器和过长累加链。
*/
module mul #(
    // 默认面积配置在RV32下复用一个DSP完成四次16x16部分积计算，
    // 并增加一个具有弹性缓冲的17x17低位快速DSP。
    parameter bit AREA_OPT = 1'b0,
    // 默认RV64实现不变；该参数允许验证分段RV64实现。
    parameter bit USE_SEGMENTED_RV64 = 1'b0,
    // P3 has a relaxed clock target and retains the normal EX->WBU result
    // boundary.  In RV32 it can therefore use one registered, full-product
    // DSP result instead of the iterative/fast-low control machine.
    parameter bit SINGLE_CYCLE_RV32 = 1'b0,
    // P3 retains only the transport ID; WBU retrieves rd from HDU's tag map.
    parameter bit COMPACT_STAGE3_WADDR = 1'b0
) (
    input wire clk,
    input wire rst_n,

    // 来自执行单元的输入
    input wire [ `REG_DATA_WIDTH-1:0] multiplicand_i,  // 被乘数
    input wire [ `REG_DATA_WIDTH-1:0] multiplier_i,    // 乘数
    // Compact request token used only to clock the fast DSP operand
    // registers. It may also cover a request which takes the slow lane;
    // writing unused operands is harmless and keeps the DSP clock enables
    // independent of the wide fast-lane classification.
    input wire                        operand_capture_i,
    input wire                        valid_in,        // 输入有效信号
    input wire                        ctrl_ready_i,    // 控制器准备好信号
    input wire [                 3:0] op_i,            // 操作类型（指令编码）
    input wire [ `REG_ADDR_WIDTH-1:0] reg_waddr_i,     // 写回地址
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,     // 提交ID

    // 输出到执行单元
    output logic [ `REG_DATA_WIDTH-1:0] result_o,     // 乘法结果
    output logic                        valid_o,      // 结果有效信号
    output logic [ `REG_ADDR_WIDTH-1:0] reg_waddr_o,  // 写回地址输出
    output logic [`COMMIT_ID_WIDTH-1:0] commit_id_o,  // 提交ID输出
    output wire                         ready_o,      // 输入接收就绪
    // The RV32 fast and slow lanes have different availability conditions.
    // Publish both compact state-only tokens so a buffered request can test
    // readiness without feeding its wide operand data back into global stall.
    output wire                         fast_ready_o,
    output wire                         slow_ready_o
);

    generate
        if ((`REG_DATA_WIDTH == 64) && !USE_SEGMENTED_RV64) begin : gen_rv64_iter
            localparam int CHUNK_WIDTH = 16;
            localparam int PRODUCT_WIDTH = 128;
            localparam int PART_WIDTH = 32;

            localparam [1:0] ST_IDLE = 2'd0;
            localparam [1:0] ST_ITER = 2'd1;
            localparam [1:0] ST_RESULT = 2'd2;

            reg [1:0] state_q;
            reg [3:0] op_q;
            reg result_sign_q;
            reg [`REG_ADDR_WIDTH-1:0] reg_waddr_q;
            reg [`COMMIT_ID_WIDTH-1:0] commit_id_q;
            reg [63:0] multiplicand_abs_q;
            reg [63:0] multiplier_abs_q;
            reg [PRODUCT_WIDTH-1:0] product_acc_q;
            reg [1:0] row_q;
            reg [1:0] col_q;

            wire op_mulh = (op_i == 4'b0010);
            wire op_mulhsu = (op_i == 4'b0100);
            wire mcand_signed = op_mulh | op_mulhsu;
            wire mplier_signed = op_mulh;
            wire mcand_is_neg = mcand_signed & multiplicand_i[63];
            wire mplier_is_neg = mplier_signed & multiplier_i[63];
            wire [63:0] multiplicand_abs =
                mcand_is_neg ? (~multiplicand_i + 64'd1) : multiplicand_i;
            wire [63:0] multiplier_abs =
                mplier_is_neg ? (~multiplier_i + 64'd1) : multiplier_i;

            function automatic [63:0] sext32;
                input [31:0] data;
                begin
                    sext32 = 64'($signed(data));
                end
            endfunction

            function automatic [31:0] low32_from_parts;
                input [PART_WIDTH-1:0] p00;
                input [PART_WIDTH-1:0] p01;
                input [PART_WIDTH-1:0] p10;
                logic [17:0] mid_sum;
                begin
                    mid_sum          = {2'b0, p00[31:16]} + {2'b0, p01[15:0]} + {2'b0, p10[15:0]};
                    low32_from_parts = {mid_sum[15:0], p00[15:0]};
                end
            endfunction

            function automatic [31:0] low32_from_operands;
                input [63:0] multiplicand;
                input [63:0] multiplier;
                logic [PART_WIDTH-1:0] p00;
                logic [PART_WIDTH-1:0] p01;
                logic [PART_WIDTH-1:0] p10;
                begin
                    p00 = multiplicand[15:0] * multiplier[15:0];
                    p01 = multiplicand[15:0] * multiplier[31:16];
                    p10 = multiplicand[31:16] * multiplier[15:0];
                    low32_from_operands = low32_from_parts(p00, p01, p10);
                end
            endfunction

            function automatic [15:0] select_chunk64;
                input [63:0] data;
                input [1:0] idx;
                begin
                    unique case (idx)
                        2'd0: select_chunk64 = data[15:0];
                        2'd1: select_chunk64 = data[31:16];
                        2'd2: select_chunk64 = data[47:32];
                        default: select_chunk64 = data[63:48];
                    endcase
                end
            endfunction

            function automatic [PRODUCT_WIDTH-1:0] extend_part64;
                input [PART_WIDTH-1:0] part;
                input [2:0] shift_chunks;
                begin
                    unique case (shift_chunks)
                        3'd0: extend_part64 = {96'b0, part};
                        3'd1: extend_part64 = {80'b0, part, 16'b0};
                        3'd2: extend_part64 = {64'b0, part, 32'b0};
                        3'd3: extend_part64 = {48'b0, part, 48'b0};
                        3'd4: extend_part64 = {32'b0, part, 64'b0};
                        3'd5: extend_part64 = {16'b0, part, 80'b0};
                        default: extend_part64 = {part, 96'b0};
                    endcase
                end
            endfunction

            function automatic [PRODUCT_WIDTH-1:0] restore_sign64;
                input logic sign;
                input logic [PRODUCT_WIDTH-1:0] product_abs;
                begin
                    restore_sign64 = sign ? (~product_abs + 128'd1) : product_abs;
                end
            endfunction

            function automatic [63:0] select_result64;
                input logic [3:0] op;
                input logic [PRODUCT_WIDTH-1:0] product;
                begin
                    unique case (op)
                        4'b0001: select_result64 = product[63:0];
                        4'b0011: select_result64 = sext32(product[31:0]);
                        4'b0010, 4'b0100, 4'b1000: select_result64 = product[127:64];
                        default: select_result64 = `ZeroWord;
                    endcase
                end
            endfunction

            wire fast_low_op = (op_i == 4'b0011);
            wire input_fire = valid_in && ready_o;
            wire [63:0] fast_low_result =
                sext32(low32_from_operands(multiplicand_i, multiplier_i));
            wire [15:0] iter_multiplicand_chunk = select_chunk64(multiplicand_abs_q, row_q);
            wire [15:0] iter_multiplier_chunk = select_chunk64(multiplier_abs_q, col_q);
            wire [PART_WIDTH-1:0] iter_part_product =
                iter_multiplicand_chunk * iter_multiplier_chunk;
            wire [PRODUCT_WIDTH-1:0] iter_part_ext =
                extend_part64(iter_part_product, {1'b0, row_q} + {1'b0, col_q});
            wire [PRODUCT_WIDTH-1:0] product_acc_next = product_acc_q + iter_part_ext;
            wire last_iter = (row_q == 2'd3) && (col_q == 2'd3);

            assign fast_ready_o = (state_q == ST_IDLE) && ctrl_ready_i;
            assign slow_ready_o = fast_ready_o;
            assign ready_o = fast_ready_o;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    state_q <= ST_IDLE;
                    valid_o <= 1'b0;
                end else begin
                    if (valid_o && ctrl_ready_i) begin
                        valid_o <= 1'b0;
                    end

                    unique case (state_q)
                        ST_IDLE: begin
                            if (input_fire) begin
                                if (fast_low_op) begin
                                    valid_o <= 1'b1;
                                end else begin
                                    valid_o <= 1'b0;
                                    state_q <= ST_ITER;
                                end
                            end
                        end

                        ST_ITER: begin
                            if (last_iter) begin
                                state_q <= ST_RESULT;
                            end
                        end

                        ST_RESULT: begin
                            valid_o <= 1'b1;
                            state_q <= ST_IDLE;
                        end

                        default: begin
                            state_q <= ST_IDLE;
                            valid_o <= 1'b0;
                        end
                    endcase
                end
            end

            always_ff @(posedge clk) begin
                unique case (state_q)
                    ST_IDLE: begin
                        if (input_fire) begin
                            if (fast_low_op) begin
                                result_o    <= fast_low_result;
                                reg_waddr_o <= reg_waddr_i;
                                commit_id_o <= commit_id_i;
                            end else begin
                                reg_waddr_q        <= reg_waddr_i;
                                commit_id_q        <= commit_id_i;
                                op_q               <= op_i;
                                result_sign_q      <= mcand_is_neg ^ mplier_is_neg;
                                multiplicand_abs_q <= multiplicand_abs;
                                multiplier_abs_q   <= multiplier_abs;
                                product_acc_q      <= {PRODUCT_WIDTH{1'b0}};
                                row_q              <= 2'd0;
                                col_q              <= 2'd0;
                            end
                        end
                    end

                    ST_ITER: begin
                        product_acc_q <= product_acc_next;
                        if (col_q == 2'd3) begin
                            row_q <= row_q + 2'd1;
                            col_q <= 2'd0;
                        end else begin
                            col_q <= col_q + 2'd1;
                        end
                    end

                    ST_RESULT: begin
                        logic [PRODUCT_WIDTH-1:0] product_signed;

                        product_signed = restore_sign64(result_sign_q, product_acc_q);
                        result_o    <= select_result64(op_q, product_signed);
                        reg_waddr_o <= reg_waddr_q;
                        commit_id_o <= commit_id_q;
                    end

                    default: begin
                    end
                endcase
            end
        end else if (SINGLE_CYCLE_RV32 && (`REG_DATA_WIDTH == 32)) begin : gen_rv32_single_cycle
            // Form the signedness-selected operands before one 33x33 signed
            // product.  Unsigned RV32 operands are positive in this 33-bit
            // representation, while signed operands retain their sign bit.
            // All four RV32 M-extension variants therefore share exactly one
            // combinational multiplier/DSP fabric; only the result slice is
            // selected after the product register.
            wire op_mulh = (op_i == 4'b0010);
            wire op_mulhsu = (op_i == 4'b0100);
            wire signed [32:0] multiplicand_ext =
                (op_mulh || op_mulhsu) ?
                    $signed({multiplicand_i[31], multiplicand_i}) :
                    $signed({1'b0, multiplicand_i});
            wire signed [32:0] multiplier_ext =
                op_mulh ? $signed({multiplier_i[31], multiplier_i}) :
                    $signed({1'b0, multiplier_i});
            wire signed [65:0] product_ext = multiplicand_ext * multiplier_ext;
            wire [63:0] product_bits = product_ext[63:0];
            assign ready_o = ctrl_ready_i;
            assign fast_ready_o = ctrl_ready_i;
            assign slow_ready_o = ctrl_ready_i;

            wire input_fire = valid_in && ready_o;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    valid_o <= 1'b0;
                end else if (ctrl_ready_i) begin
                    valid_o <= input_fire;
                    if (input_fire) begin
                        unique case (op_i)
                            4'b0001: result_o <= product_bits[31:0];
                            4'b0011: result_o <= product_bits[31:0];
                            4'b0010,
                            4'b0100,
                            4'b1000: result_o <= product_bits[63:32];
                            default: result_o <= `ZeroWord;
                        endcase
                        reg_waddr_o <= COMPACT_STAGE3_WADDR ?
                                       `ZeroReg : reg_waddr_i;
                        commit_id_o <= commit_id_i;
                    end
                end
            end
        end else if (AREA_OPT) begin : gen_rv32_area_iter
            // Keep all four iterative phases in one encoded state region.
            // The phase bits now directly select the two radix-2^16 chunks,
            // removing the four equality terms that used to feed each DSP
            // operand mux.  IDLE/HOLD/WAIT remain outside that region.
            localparam [2:0] ST_IDLE = 3'b000;
            localparam [2:0] ST_HOLD = 3'b001;
            localparam [2:0] ST_WAIT = 3'b010;
            localparam [2:0] ST_P00  = 3'b100;
            localparam [2:0] ST_P01  = 3'b101;
            localparam [2:0] ST_P10  = 3'b110;
            localparam [2:0] ST_P11  = 3'b111;

            reg [2:0] state_q;
            reg high_result_q;
            // Preselect the multiplicand at the phase boundary instead of
            // putting state_q[1] on the iterative DSP A input.  P00/P01 use
            // the registered low chunk; the P01 edge loads the already
            // registered signed high chunk for P10/P11.  This keeps the
            // original four-cycle schedule while allowing the current chunk
            // register to sit next to (or map into) the DSP input register.
            reg signed [16:0] iter_multiplicand_q;
            reg signed [16:0] high_multiplicand_q;
            // Preserve both radix-2^16 multiplier chunks while presenting a
            // separately registered chunk to the iterative DSP.  Only this
            // 17-bit register drives the DSP B input; the phase-select mux is
            // moved onto its D input at the preceding phase boundary.
            reg [15:0] multiplier_low_q;
            reg signed [16:0] multiplier_high_q;
            reg signed [16:0] iter_multiplier_q;
            // Keep the raw DSP column result in its register.  Radix
            // alignment is selected on the C-input side in the following
            // phase, so the multiplier-to-register recurrence has neither a
            // B-input phase mux nor a post-multiply shift/full-result mux.
            reg signed [33:0] column_sum_q;
            // A second DSP handles the common low-half case when both
            // operands fit a signed or unsigned 16-bit value.  This elastic
            // stage is kept separate from the iterative DSP so wide MUL and
            // all high-half operations still share the original engine.
            reg fast_valid_q;
            reg signed [16:0] fast_multiplicand_q;
            reg signed [16:0] fast_multiplier_q;
            // The metadata slot is shared by the fast stage and the one
            // iterative request.  Only one of them can be accepted on an
            // edge, and the iterative engine blocks all following inputs
            // until its result has retired.
            reg [`REG_ADDR_WIDTH-1:0] input_reg_waddr_q;
            reg [`COMMIT_ID_WIDTH-1:0] input_commit_id_q;

            wire op_mulh = (op_i == 4'b0010);
            wire op_mulhsu = (op_i == 4'b0100);
            wire low_result_op =
                (op_i == 4'b0001) || (op_i == 4'b0011);
            wire multiplicand_sext16 =
                (multiplicand_i[31:16] == {16{multiplicand_i[15]}});
            wire multiplier_sext16 =
                (multiplier_i[31:16] == {16{multiplier_i[15]}});
            wire multiplicand_zext16 =
                (multiplicand_i[31:16] == 16'b0);
            wire multiplier_zext16 =
                (multiplier_i[31:16] == 16'b0);
            wire fast_low_op =
                low_result_op &&
                (multiplicand_sext16 || multiplicand_zext16) &&
                (multiplier_sext16 || multiplier_zext16);
            wire signed [16:0] fast_low_multiplicand =
                multiplicand_sext16 ?
                    {multiplicand_i[15], multiplicand_i[15:0]} :
                    {1'b0, multiplicand_i[15:0]};
            wire signed [16:0] fast_low_multiplier =
                multiplier_sext16 ?
                    {multiplier_i[15], multiplier_i[15:0]} :
                    {1'b0, multiplier_i[15:0]};
            wire signed [33:0] fast_product =
                fast_multiplicand_q * fast_multiplier_q;
            wire fast_stage_ready = !fast_valid_q || ctrl_ready_i;

            assign fast_ready_o =
                (state_q == ST_IDLE) && fast_stage_ready;
            // Publish the same state-only acceptance token for both lanes.
            // A slow request which arrives while the shared output is busy is
            // retained in the existing iterative operand registers and waits
            // in ST_WAIT.  Consequently the wide fast/slow classification no
            // longer feeds MUL ready, EXU stall, or the global ID hold cone.
            assign slow_ready_o = fast_ready_o;
            assign ready_o = fast_ready_o;

            wire input_fire = valid_in && ready_o;
            wire fast_input_fire = input_fire && fast_low_op;
            wire slow_input_fire = input_fire && !fast_low_op;
            wire signed [33:0] iter_part_product =
                iter_multiplicand_q * iter_multiplier_q;
            // Odd phases consume the signed radix-2^16 carry of the previous
            // raw sum; even phases consume the complete cross-column sum.
            // state_q[0] is exactly the odd-phase bit for P01/P11.
            wire signed [33:0] column_carry =
                state_q[0] ? (column_sum_q >>> 16) : column_sum_q;
            wire signed [33:0] column_sum_next =
                iter_part_product + column_carry;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    state_q <= ST_IDLE;
                    valid_o <= 1'b0;
                    fast_valid_q <= 1'b0;
                end else begin
                    // Advance and refill the fast lane on the same edge.  A
                    // free fast stage may also absorb one request while the
                    // writeback slot is stalled.
                    if (fast_stage_ready) begin
                        fast_valid_q <= fast_input_fire;
                    end

                    // Fast results use the shared output register.  Slow
                    // requests are accepted only after older fast results
                    // have retired, preserving issue order across lanes.
                    if (ctrl_ready_i) begin
                        valid_o <= 1'b0;
                        if ((state_q == ST_IDLE) && fast_valid_q) begin
                            valid_o <= 1'b1;
                        end
                    end

                    case (state_q)
                        ST_IDLE: begin
                            if (ctrl_ready_i && fast_valid_q) begin
                                result_o <= fast_product[31:0];
                                reg_waddr_o <= input_reg_waddr_q;
                                commit_id_o <= input_commit_id_q;
                            end

                            if (slow_input_fire) begin
                                high_result_q <=
                                    (op_i == 4'b0010) ||
                                    (op_i == 4'b0100) ||
                                    (op_i == 4'b1000);
                                iter_multiplicand_q <= $signed({
                                    1'b0, multiplicand_i[15:0]
                                });
                                high_multiplicand_q <= $signed({
                                    (op_mulh || op_mulhsu) &&
                                        multiplicand_i[31],
                                    multiplicand_i[31:16]
                                });
                                multiplier_low_q <= multiplier_i[15:0];
                                multiplier_high_q <= $signed({
                                    op_mulh && multiplier_i[31],
                                    multiplier_i[31:16]
                                });
                                iter_multiplier_q <= $signed({
                                    1'b0, multiplier_i[15:0]
                                });
                                column_sum_q <= 34'sd0;
                                // Starting the DSP phases is safe only after
                                // every older output has left the shared result
                                // register.  The request itself is already
                                // accepted and captured on this edge.
                                state_q <= (!fast_valid_q && ctrl_ready_i) ?
                                           ST_P00 : ST_WAIT;
                            end
                        end

                        ST_WAIT: begin
                            if (ctrl_ready_i) begin
                                state_q <= ST_P00;
                            end
                        end

                        ST_P00: begin
                            column_sum_q <= column_sum_next;
                            result_o[15:0] <= column_sum_next[15:0];
                            iter_multiplier_q <= multiplier_high_q;
                            state_q <= ST_P01;
                        end

                        ST_P01: begin
                            column_sum_q <= column_sum_next;
                            iter_multiplicand_q <= high_multiplicand_q;
                            iter_multiplier_q <= $signed({
                                1'b0, multiplier_low_q
                            });
                            state_q <= ST_P10;
                        end

                        ST_P10: begin
                            column_sum_q <= column_sum_next;
                            result_o[31:16] <= column_sum_next[15:0];
                            iter_multiplier_q <= multiplier_high_q;
                            state_q <= ST_P11;
                        end

                        ST_P11: begin
                            if (high_result_q) begin
                                result_o <= column_sum_next[31:0];
                            end
                            reg_waddr_o <= input_reg_waddr_q;
                            commit_id_o <= input_commit_id_q;
                            valid_o <= 1'b1;
                            state_q <= ST_HOLD;
                        end

                        ST_HOLD: begin
                            if (ctrl_ready_i) begin
                                valid_o <= 1'b0;
                                state_q <= ST_IDLE;
                            end
                        end

                        default: begin
                            state_q <= ST_IDLE;
                            valid_o <= 1'b0;
                            fast_valid_q <= 1'b0;
                        end
                    endcase
                end
            end

            always_ff @(posedge clk) begin
                // Keep wide fast/slow classification off the inferred DSP
                // clock enable, matching the throughput implementation.
                if (operand_capture_i && fast_stage_ready) begin
                    fast_multiplicand_q <= fast_low_multiplicand;
                    fast_multiplier_q <= fast_low_multiplier;
                end

                if (input_fire) begin
                    input_reg_waddr_q <= reg_waddr_i;
                    input_commit_id_q <= commit_id_i;
                end
            end
        end else begin : gen_segmented
            localparam int CHUNK_WIDTH = 16;
            localparam int CHUNK_COUNT = `REG_DATA_WIDTH / CHUNK_WIDTH;
            localparam int PART_COUNT = CHUNK_COUNT * CHUNK_COUNT;
            localparam int PRODUCT_WIDTH = 2 * `REG_DATA_WIDTH;
            // Every chunk carries an explicit sign-extension bit.  This lets
            // signed high-half operations use a direct radix-2^16 expansion
            // instead of taking a full-width absolute value before the DSPs.
            localparam int PART_WIDTH = 2 * (CHUNK_WIDTH + 1);

            localparam [1:0] ST_IDLE = 2'd0;
            localparam [1:0] ST_MUL = 2'd1;
            localparam [1:0] ST_ROW = 2'd2;
            localparam [1:0] ST_RESULT = 2'd3;

            reg [1:0] state_q;
            reg [3:0] op_q;
            reg [`REG_ADDR_WIDTH-1:0] reg_waddr_q;
            reg [`COMMIT_ID_WIDTH-1:0] commit_id_q;
            // Fast low multiplies use a one-entry elastic input stage.  Keeping
            // the 17-bit operands here breaks the dispatch payload -> DSP ->
            // result register path while still allowing one request per cycle.
            reg fast_valid_q;
            reg signed [16:0] fast_multiplicand_q;
            reg signed [16:0] fast_multiplier_q;
            reg [`REG_ADDR_WIDTH-1:0] fast_reg_waddr_q;
            reg [`COMMIT_ID_WIDTH-1:0] fast_commit_id_q;
            // Slow/high-half operations first terminate the raw operands in
            // local chunk registers.  Signedness is applied independently to
            // the most-significant chunk on the following cycle.  Besides
            // preserving the existing pipeline, this avoids a bypass-fed
            // 32-bit absolute-value carry chain on the DSP input register.
            reg slow_mcand_signed_q;
            reg slow_mplier_signed_q;
            reg [CHUNK_WIDTH-1:0] slow_multiplicand_chunk_q[0:CHUNK_COUNT-1];
            reg [CHUNK_WIDTH-1:0] slow_multiplier_chunk_q[0:CHUNK_COUNT-1];
            reg signed [PART_WIDTH-1:0] part_product_q[0:PART_COUNT-1];
            reg [PRODUCT_WIDTH-1:0] row_sum_q[0:CHUNK_COUNT-1];

            wire op_mulh = (op_i == 4'b0010);
            wire op_mulhsu = (op_i == 4'b0100);
            wire mcand_signed = op_mulh | op_mulhsu;
            wire mplier_signed = op_mulh;
            function automatic [`REG_DATA_WIDTH-1:0] sext32;
                input [31:0] data;
                begin
                    sext32 = `REG_DATA_WIDTH'($signed(data));
                end
            endfunction

            function automatic signed [CHUNK_WIDTH:0] extend_operand_chunk;
                input [CHUNK_WIDTH-1:0] chunk;
                input logic is_high_chunk;
                input logic operand_signed;
                logic sign_bit;
                begin
                    sign_bit = is_high_chunk && operand_signed &&
                               chunk[CHUNK_WIDTH-1];
                    extend_operand_chunk = $signed({sign_bit, chunk});
                end
            endfunction

            function automatic signed [PART_WIDTH-1:0] multiply_chunks;
                input [CHUNK_WIDTH-1:0] left_chunk;
                input logic left_is_high;
                input logic left_signed;
                input [CHUNK_WIDTH-1:0] right_chunk;
                input logic right_is_high;
                input logic right_signed;
                logic signed [CHUNK_WIDTH:0] left_operand;
                logic signed [CHUNK_WIDTH:0] right_operand;
                begin
                    left_operand = extend_operand_chunk(
                        left_chunk, left_is_high, left_signed);
                    right_operand = extend_operand_chunk(
                        right_chunk, right_is_high, right_signed);
                    multiply_chunks = left_operand * right_operand;
                end
            endfunction

            function automatic [PRODUCT_WIDTH-1:0] extend_part;
                input logic signed [PART_WIDTH-1:0] part;
                input int unsigned shift_chunks;
                logic signed [PRODUCT_WIDTH-1:0] part_ext;
                begin
                    part_ext = {{(PRODUCT_WIDTH-PART_WIDTH){part[PART_WIDTH-1]}},
                                part};
                    extend_part = part_ext <<< (shift_chunks * CHUNK_WIDTH);
                end
            endfunction

            function automatic [`REG_DATA_WIDTH-1:0] select_result;
                input logic [3:0] op;
                input logic [PRODUCT_WIDTH-1:0] product;
                begin
                    case (op)
                        4'b0001: select_result = product[`REG_DATA_WIDTH-1:0];
                        4'b0011: select_result = sext32(product[31:0]);
                        4'b0010, 4'b0100, 4'b1000: select_result = product[PRODUCT_WIDTH-1:`REG_DATA_WIDTH];
                        default: select_result = `ZeroWord;
                    endcase
                end
            endfunction

            wire low_result_op =
                ((`REG_DATA_WIDTH == 32) && ((op_i == 4'b0001) || (op_i == 4'b0011))) ||
                ((`REG_DATA_WIDTH == 64) && (op_i == 4'b0011));
            wire multiplicand_sext16 =
                (multiplicand_i[`REG_DATA_WIDTH-1:16] ==
                 {(`REG_DATA_WIDTH-16){multiplicand_i[15]}});
            wire multiplier_sext16 =
                (multiplier_i[`REG_DATA_WIDTH-1:16] ==
                 {(`REG_DATA_WIDTH-16){multiplier_i[15]}});
            wire multiplicand_zext16 =
                (multiplicand_i[`REG_DATA_WIDTH-1:16] ==
                 {(`REG_DATA_WIDTH-16){1'b0}});
            wire multiplier_zext16 =
                (multiplier_i[`REG_DATA_WIDTH-1:16] ==
                 {(`REG_DATA_WIDTH-16){1'b0}});
            wire fast_low_op =
                low_result_op &&
                (multiplicand_sext16 || multiplicand_zext16) &&
                (multiplier_sext16 || multiplier_zext16);
            wire input_fire = valid_in && ready_o;
            wire signed [16:0] fast_low_multiplicand =
                multiplicand_sext16 ?
                    {multiplicand_i[15], multiplicand_i[15:0]} :
                    {1'b0, multiplicand_i[15:0]};
            wire signed [16:0] fast_low_multiplier =
                multiplier_sext16 ?
                    {multiplier_i[15], multiplier_i[15:0]} :
                    {1'b0, multiplier_i[15:0]};
            wire signed [33:0] fast_product =
                fast_multiplicand_q * fast_multiplier_q;

            // ctrl_ready_i means that the output register is empty or is being
            // consumed this cycle.  The input stage can be refilled on the same
            // edge on which its previous request advances to the output.
            wire fast_stage_ready = !fast_valid_q || ctrl_ready_i;
            assign fast_ready_o = (state_q == ST_IDLE) && fast_stage_ready;
            assign slow_ready_o =
                (state_q == ST_IDLE) && !fast_valid_q && ctrl_ready_i;
            assign ready_o = fast_low_op ? fast_ready_o : slow_ready_o;
            wire fast_input_fire = input_fire && fast_low_op;
            wire slow_input_fire = input_fire && !fast_low_op;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    state_q <= ST_IDLE;
                    valid_o <= 1'b0;
                    fast_valid_q <= 1'b0;
                end else begin
                    // Elastic fast stage: advance and refill on the same edge.
                    if (fast_stage_ready) begin
                        fast_valid_q <= fast_input_fire;
                    end

                    // Retire or replace the output slot whenever it is ready.
                    if (ctrl_ready_i) begin
                        valid_o <= 1'b0;
                        if ((state_q == ST_IDLE) && fast_valid_q) begin
                            valid_o <= 1'b1;
                        end
                    end

                    unique case (state_q)
                        ST_IDLE: begin
                            if (slow_input_fire) begin
                                state_q <= ST_MUL;
                            end
                        end

                        ST_MUL: begin
                            state_q <= (`REG_DATA_WIDTH == 64) ? ST_ROW : ST_RESULT;
                        end

                        ST_ROW: begin
                            state_q <= ST_RESULT;
                        end

                        ST_RESULT: begin
                            valid_o <= 1'b1;
                            state_q <= ST_IDLE;
                        end

                        default: begin
                            state_q <= ST_IDLE;
                            valid_o <= 1'b0;
                        end
                    endcase
                end
            end

            always_ff @(posedge clk) begin
                // fast_input_fire includes sext/zext checks over both wide
                // operands. Do not put that data classification on the
                // inferred DSP CEs. Every accepted fast request is covered by
                // operand_capture_i, while an extra capture remains invisible
                // unless fast_valid_q is set.
                if (operand_capture_i && fast_stage_ready) begin
                    fast_multiplicand_q <= fast_low_multiplicand;
                    fast_multiplier_q   <= fast_low_multiplier;
                end

                if (fast_input_fire) begin
                    fast_reg_waddr_q    <= reg_waddr_i;
                    fast_commit_id_q    <= commit_id_i;
                end

                unique case (state_q)
                    ST_IDLE: begin
                        if (ctrl_ready_i && fast_valid_q) begin
                            result_o <= (`REG_DATA_WIDTH == 64) ?
                                        sext32(fast_product[31:0]) :
                                        fast_product[31:0];
                            reg_waddr_o <= fast_reg_waddr_q;
                            commit_id_o <= fast_commit_id_q;
                        end

                        if (slow_input_fire) begin
                            reg_waddr_q   <= reg_waddr_i;
                            commit_id_q   <= commit_id_i;
                            op_q          <= op_i;
                            slow_mcand_signed_q <= mcand_signed;
                            slow_mplier_signed_q <= mplier_signed;
                            for (int unsigned chunk = 0; chunk < CHUNK_COUNT; chunk++) begin
                                slow_multiplicand_chunk_q[chunk] <=
                                    multiplicand_i[(chunk*CHUNK_WIDTH)+:CHUNK_WIDTH];
                                slow_multiplier_chunk_q[chunk] <=
                                    multiplier_i[(chunk*CHUNK_WIDTH)+:CHUNK_WIDTH];
                            end
                        end
                    end

                    ST_MUL: begin
                        for (int unsigned row = 0; row < CHUNK_COUNT; row++) begin
                            for (int unsigned col = 0; col < CHUNK_COUNT; col++) begin
                                part_product_q[(row*CHUNK_COUNT)+col] <=
                                    multiply_chunks(
                                        slow_multiplicand_chunk_q[row],
                                        row == (CHUNK_COUNT-1),
                                        slow_mcand_signed_q,
                                        slow_multiplier_chunk_q[col],
                                        col == (CHUNK_COUNT-1),
                                        slow_mplier_signed_q);
                            end
                        end
                    end

                    ST_ROW: begin
                        for (int unsigned row = 0; row < CHUNK_COUNT; row++) begin
                            logic [PRODUCT_WIDTH-1:0] row_sum;

                            row_sum = {PRODUCT_WIDTH{1'b0}};
                            for (int unsigned col = 0; col < CHUNK_COUNT; col++) begin
                                row_sum = row_sum +
                                    extend_part(part_product_q[(row*CHUNK_COUNT)+col], row + col);
                            end
                            row_sum_q[row] <= row_sum;
                        end
                    end

                    ST_RESULT: begin
                        logic [PRODUCT_WIDTH-1:0] product;

                        product = {PRODUCT_WIDTH{1'b0}};
                        if (`REG_DATA_WIDTH == 64) begin
                            for (int unsigned row = 0; row < CHUNK_COUNT; row++) begin
                                product = product + row_sum_q[row];
                            end
                        end else begin
                            for (int unsigned row = 0; row < CHUNK_COUNT; row++) begin
                                for (int unsigned col = 0; col < CHUNK_COUNT; col++) begin
                                    product = product +
                                        extend_part(part_product_q[(row*CHUNK_COUNT)+col], row + col);
                                end
                            end
                        end

                        result_o    <= select_result(op_q, product);
                        reg_waddr_o <= reg_waddr_q;
                        commit_id_o <= commit_id_q;
                    end

                    default: begin
                    end
                endcase
            end
        end
    endgenerate

endmodule
