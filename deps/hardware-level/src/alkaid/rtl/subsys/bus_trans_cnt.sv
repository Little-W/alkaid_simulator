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

`default_nettype none

`include "defines.svh"

// =============================================================================
// 模块名称：bus_trans_cnt
// 功能说明：AXI 在途事务计数器，记录当前尚未完成的事务总数，并同步输出本拍寄存值与
//           组合次态值，供上级仲裁逻辑在本周期判断通道忙状态及是否允许新事务进入。
// =============================================================================
module bus_trans_cnt #(
    parameter int COUNTER_WIDTH = 4  // 在途事务计数器位宽
) (
    input  wire                     clk,                        // 系统时钟
    input  wire                     rst_n,                      // 低有效异步复位

    // 事务发起/完成脉冲（同拍同时拉高时净变化为 0）
    input  wire                     transaction_start,          // 事务开始握手脉冲
    input  wire                     transaction_end,            // 事务完成握手脉冲

    // 当前寄存态与组合次态在途事务指示
    output wire [COUNTER_WIDTH-1:0] outstanding_count,          // 当前在途事务计数（寄存态）
    output wire [COUNTER_WIDTH-1:0] outstanding_count_nxt,      // 下一拍在途事务计数（组合次态）
    output wire                     has_active_transaction,     // 当前是否存在在途事务
    output wire                     has_active_transaction_nxt  // 下一拍是否存在在途事务
);

    // -------------------------------------------------------------------------
    // 内部组合控制信号声明
    // -------------------------------------------------------------------------
    logic counter_inc;   // 仅发起事务：计数加 1
    logic counter_dec;   // 仅完成事务：计数减 1
    logic counter_keep;  // 同时发起/完成或均无效：计数保持

    // -------------------------------------------------------------------------
    // 次态计数与在途忙标志组合计算
    // -------------------------------------------------------------------------
    assign counter_inc  = transaction_start & ~transaction_end;
    assign counter_dec  = ~transaction_start & transaction_end;
    assign counter_keep = (transaction_start & transaction_end) |
                          (~transaction_start & ~transaction_end);

    assign outstanding_count_nxt =
        ({COUNTER_WIDTH{counter_inc}}  & (outstanding_count + {{COUNTER_WIDTH-1{1'b0}}, 1'b1})) |
        ({COUNTER_WIDTH{counter_dec}}  & (outstanding_count - {{COUNTER_WIDTH-1{1'b0}}, 1'b1})) |
        ({COUNTER_WIDTH{counter_keep}} & outstanding_count);

    // 当前或次态计数大于零时，分别将对应的活跃标志置位
    assign has_active_transaction     = (outstanding_count > 0);
    assign has_active_transaction_nxt = (outstanding_count_nxt > 0);

    // -------------------------------------------------------------------------
    // 在途计数寄存器实例（复位清零，每拍锁存次态计数）
    // -------------------------------------------------------------------------
    gnrl_dfflr #(
        .DW (COUNTER_WIDTH)
    ) counter_dfflr (
        .clk   (clk),
        .rst_n (rst_n),
        .lden  (1'b1),
        .dnxt  (outstanding_count_nxt),
        .qout  (outstanding_count)
    );

endmodule

`default_nettype wire
