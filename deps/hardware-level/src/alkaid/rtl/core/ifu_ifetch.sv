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
    parameter bit ENABLE_C = 1'b0
) (

    input wire clk,
    input wire rst_n,

    input wire                        resolved_jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] resolved_jump_addr_i,
    input wire                        interrupt_jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] interrupt_jump_addr_i,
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

    assign pc_nxt = fast_redirect_fire_i ?
        fast_redirect_next_addr_i :
        interrupt_jump_flag_i ? interrupt_jump_addr_i :
        resolved_jump_flag_i ? resolved_jump_addr_i :
        predict_jump_flag_i ? predict_jump_addr_i :
        (stall_pc_actual) ? pc_o :  // 暂停（包括AXI未就绪的情况）
        pc_next_seq;  // 下一取指地址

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
    assign pc_next_o = pc_nxt;
    // pc_r is the only wide predictor-recovery state written by the raw
    // redirect.  Its shallow sequential successor is therefore sourced
    // entirely by the registered IFU PC boundary in the following cycle.
    assign pc_sequential_o = pc_next_seq;
    assign normal_recovery_valid_o = normal_recovery_valid_r;

endmodule
