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
module ifu_ifetch (

    input wire clk,
    input wire rst_n,

    input wire                        jump_flag_i,   // 跳转标志
    input wire [`INST_ADDR_WIDTH-1:0] jump_addr_i,   // 跳转地址
    input wire                        fast_redirect_fire_i,
    input wire [`INST_ADDR_WIDTH-1:0] fast_redirect_next_addr_i,
    input wire                        stall_pc_i,    // PC暂停信号
    input wire                        axi_arready_i, // AXI读地址通道准备好信号

    output wire [`INST_ADDR_WIDTH-1:0] pc_o,  // PC指针
    // 输出：非对齐取指信号
    output wire pc_misaligned_o
);

    // PC寄存器和下一个PC值
    reg  [`INST_ADDR_WIDTH-1:0] pc_r;
    wire [`INST_ADDR_WIDTH-1:0] pc_nxt;

    // 计算实际的PC暂停信号：原有暂停信号或AXI未就绪
    wire                        stall_pc_actual = stall_pc_i || !axi_arready_i;
    // 根据控制信号计算下一个PC值
`ifdef ALKAID_ENABLE_C
    wire [`INST_ADDR_WIDTH-1:0] pc_next_word =
        {pc_o[`INST_ADDR_WIDTH-1:2] + {{(`INST_ADDR_WIDTH-3){1'b0}}, 1'b1}, 2'b00};
    assign pc_nxt = fast_redirect_fire_i ?
        fast_redirect_next_addr_i :
        (jump_flag_i == `JumpEnable) ? jump_addr_i :  // 跳转
        (stall_pc_actual) ? pc_o :  // 暂停（包括AXI未就绪的情况）
        pc_next_word;  // 下一取指字

    // C扩展开启时允许半字对齐取指。
    assign pc_misaligned_o = pc_o[0];
`else
    wire [`INST_ADDR_WIDTH-1:0] pc_next_sequential =
        pc_o + (pc_o[2] ? `INST_ADDR_WIDTH'd4 : `INST_ADDR_WIDTH'd8);

    assign pc_nxt = fast_redirect_fire_i ?
        fast_redirect_next_addr_i :
        (jump_flag_i == `JumpEnable) ? jump_addr_i :  // 跳转
        (stall_pc_actual) ? pc_o :  // 暂停（包括AXI未就绪的情况）
        pc_next_sequential;  // RV32 no-C: fetch up to two 32-bit instructions.

    // C扩展关闭时仍要求32-bit对齐。
    assign pc_misaligned_o = |pc_o[1:0];
`endif

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) pc_r <= `PC_RESET_ADDR;
        else pc_r <= pc_nxt;
    end

    assign pc_o = pc_r;

endmodule
