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

// PC寄存器模块
module ifu_ifetch #(
    parameter bit ENABLE_C = 1'b0,
    parameter bit ENABLE_DIRECT_PC_BANK = 1'b0
) (

    input wire clk,
    input wire rst_n,

    input wire                        resolved_jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] resolved_jump_addr_i,
    input wire                        cond_taken_redirect_i,
    input wire                        cond_rollback_redirect_i,
    input wire [`INST_ADDR_WIDTH-1:0] cond_taken_addr_i,
    input wire [`INST_ADDR_WIDTH-1:0] cond_rollback_addr_i,
    input wire                        interrupt_jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] interrupt_jump_addr_i,
    input wire                        direct_predict_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] direct_predict_addr_i,
    input wire                        predict_jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] predict_jump_addr_i,
    input wire                        fast_redirect_fire_i,
    input wire [`INST_ADDR_WIDTH-1:0] fast_redirect_next_addr_i,
    // Non-alternate recovery indication.  This is captured beside pc_r so
    // late redirect control cannot reach the predictor payload registers in
    // the same cycle in which the architectural PC is repaired.
    input wire                        normal_recovery_fire_i,
    input wire                        stall_pc_i,    // PC暂停信号
    input wire                        axi_arready_i, // AXI读地址通道准备好信号

    output wire [`INST_ADDR_WIDTH-1:0] pc_o,  // PC指针
    output wire [`INST_ADDR_WIDTH-1:0] pc_next_o,
    output wire [`INST_ADDR_WIDTH-1:0] pc_sequential_o,
    output wire                        normal_recovery_valid_o,
    // 输出：非对齐取指信号
    output wire pc_misaligned_o
);

    // PC寄存器和下一个PC值
    reg  [`INST_ADDR_WIDTH-1:0] pc_r;
    reg                         normal_recovery_valid_r;
    wire [`INST_ADDR_WIDTH-1:0] pc_nxt;
    wire [`INST_ADDR_WIDTH-1:0] normal_pc_nxt;

    // 计算实际的PC暂停信号：原有暂停信号或AXI未就绪
    wire                        stall_pc_actual = stall_pc_i || !axi_arready_i;
    // 根据控制信号计算下一个PC值
    wire [`INST_ADDR_WIDTH-1:0] pc_next_seq;

    generate
        if (ENABLE_C) begin : gen_c_pc_step
            wire [`INST_ADDR_WIDTH-1:0] pc_next_word =
                {pc_o[`INST_ADDR_WIDTH-1:2] + {{(`INST_ADDR_WIDTH-3){1'b0}}, 1'b1}, 2'b00};

            assign pc_next_seq = pc_next_word;
            assign pc_misaligned_o = pc_o[0];
        end else begin : gen_rv32_pc_step
            assign pc_next_seq = pc_o + `INST_ADDR_WIDTH'd4;
            assign pc_misaligned_o = |pc_o[1:0];
        end
    endgenerate

    // The raw IMEM response, prediction target, and resolved branch direction
    // arrive late.  In the P5 banked profile their possible data successors
    // are captured continuously; only a small bank selector consumes the late
    // decision.  On the following cycle the normal bank resumes from the
    // selected visible bank, so no fetch stage or prediction latency is added.
    wire direct_predict_accept =
        direct_predict_flag_i &&
        !fast_redirect_fire_i && !interrupt_jump_flag_i &&
        !cond_rollback_redirect_i && !cond_taken_redirect_i &&
        !resolved_jump_flag_i;

    assign normal_pc_nxt = fast_redirect_fire_i ?
        fast_redirect_next_addr_i :
        interrupt_jump_flag_i ? interrupt_jump_addr_i :
        cond_rollback_redirect_i ? cond_rollback_addr_i :
        cond_taken_redirect_i ? cond_taken_addr_i :
        resolved_jump_flag_i ? resolved_jump_addr_i :
        predict_jump_flag_i ? predict_jump_addr_i :
        (stall_pc_actual) ? pc_o :  // 暂停（包括AXI未就绪的情况）
        pc_next_seq;  // 下一取指地址
    assign pc_nxt =
        direct_predict_accept ? direct_predict_addr_i : normal_pc_nxt;

    generate
        if (ENABLE_DIRECT_PC_BANK) begin : gen_direct_pc_bank
            localparam logic [1:0] PC_BANK_NORMAL = 2'b00;
            localparam logic [1:0] PC_BANK_PRED   = 2'b01;
            localparam logic [1:0] PC_BANK_TAKEN  = 2'b10;
            localparam logic [1:0] PC_BANK_ROLLBK = 2'b11;

            reg [`INST_ADDR_WIDTH-1:0] predict_pc_r;
            reg [`INST_ADDR_WIDTH-1:0] cond_taken_pc_r;
            reg [`INST_ADDR_WIDTH-1:0] cond_rollback_pc_r;
            reg [1:0] pc_bank_sel_r;

            // The normal bank only consumes early/registered successors.
            // Conditional and prediction data live in the parallel banks.
            //
            // With no prediction request, the prediction bank samples the
            // visible PC.  AXI backpressure can therefore select that bank as
            // a hold copy without a fifth 32-bit register bank.  Redirect and
            // prediction requests retain priority over this fallback, while
            // the late readiness decision changes only the narrow selector.
            wire [`INST_ADDR_WIDTH-1:0] background_pc_nxt =
                fast_redirect_fire_i ? fast_redirect_next_addr_i :
                interrupt_jump_flag_i ? interrupt_jump_addr_i :
                resolved_jump_flag_i ? resolved_jump_addr_i :
                pc_next_seq;

            reg [1:0] pc_bank_sel_nxt;
            always_comb begin
                pc_bank_sel_nxt = PC_BANK_NORMAL;
                if (fast_redirect_fire_i || interrupt_jump_flag_i) begin
                    pc_bank_sel_nxt = PC_BANK_NORMAL;
                end else if (cond_rollback_redirect_i) begin
                    pc_bank_sel_nxt = PC_BANK_ROLLBK;
                end else if (cond_taken_redirect_i) begin
                    pc_bank_sel_nxt = PC_BANK_TAKEN;
                end else if (resolved_jump_flag_i) begin
                    pc_bank_sel_nxt = PC_BANK_NORMAL;
                end else if (direct_predict_flag_i ||
                             predict_jump_flag_i ||
                             stall_pc_actual) begin
                    pc_bank_sel_nxt = PC_BANK_PRED;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    pc_r <= `PC_RESET_ADDR;
                    pc_bank_sel_r <= PC_BANK_NORMAL;
                    normal_recovery_valid_r <= 1'b0;
                end else begin
                    pc_r <= background_pc_nxt;
                    pc_bank_sel_r <= pc_bank_sel_nxt;
                    normal_recovery_valid_r <= normal_recovery_fire_i;
                end
            end

            always_ff @(posedge clk) begin
                predict_pc_r <= direct_predict_flag_i ?
                    direct_predict_addr_i :
                    predict_jump_flag_i ? predict_jump_addr_i : pc_o;
                cond_taken_pc_r <= cond_taken_addr_i;
                cond_rollback_pc_r <= cond_rollback_addr_i;
            end

            reg [`INST_ADDR_WIDTH-1:0] banked_pc;
            always_comb begin
                case (pc_bank_sel_r)
                    PC_BANK_PRED:   banked_pc = predict_pc_r;
                    PC_BANK_TAKEN:  banked_pc = cond_taken_pc_r;
                    PC_BANK_ROLLBK: banked_pc = cond_rollback_pc_r;
                    default:        banked_pc = pc_r;
                endcase
            end
            assign pc_o = banked_pc;
        end else begin : gen_single_pc_bank
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    pc_r <= `PC_RESET_ADDR;
                    normal_recovery_valid_r <= 1'b0;
                end else begin
                    pc_r <= pc_nxt;
                    normal_recovery_valid_r <= normal_recovery_fire_i;
                end
            end

            assign pc_o = pc_r;
        end
    endgenerate

    assign pc_next_o = pc_nxt;
    // pc_r is the only wide predictor-recovery state written by the raw
    // redirect.  Its shallow sequential successor is therefore sourced
    // entirely by the registered IFU PC boundary in the following cycle.
    assign pc_sequential_o = pc_next_seq;
    assign normal_recovery_valid_o = normal_recovery_valid_r;

endmodule
