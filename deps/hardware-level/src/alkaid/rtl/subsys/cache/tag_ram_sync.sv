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

// =============================================================================
// 模块名称：tag_ram_sync
// 模块功能与架构说明：
//   通用标签/有效位（Tag + Valid）存储单元，采用“双组合读口 + 单上升沿同步写口”
//   的可移植存储推断风格（自动映射到分布式 LUTRAM，无需绑定厂商综合属性）。
//   - 读端口 A（read_index_i -> read_data_o）：供 ICache/DCache 读请求在发起
//     数据 BRAM 读的同一上升沿完成 Tag 比较与命中锁存，避免半周期时序约束。
//   - 读端口 B（read_b_index_i -> read_b_data_o）：供 DCache 写回探测（Write Probe）
//     并发查询目标地址的 Tag/Valid，ICache 中不启用该端口。
//   - 写端口（write_enable_i / write_index_i / write_data_i）：上升沿同步写入，
//     用于缓存填充（Fill）或失效逐组清零（Invalidate Clear）。
// =============================================================================
module tag_ram_sync #(
    parameter int SET_COUNT   = 64,                 // 缓存组数（必须为 [2, 8192] 范围内的 2 的幂）
    parameter int DATA_WIDTH  = 8,                  // 每项位宽（通常为 TAG_WIDTH + 1 位 Valid）
    parameter int INDEX_WIDTH = $clog2(SET_COUNT)   // 组索引位宽
) (
    input  wire                    clk,             // 系统时钟
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire                    read_enable_i,   // 读端口 A 事务使能标记（组合读不门控输出，保留端口兼容性）
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire  [INDEX_WIDTH-1:0] read_index_i,    // 读端口 A 组索引
    output logic [DATA_WIDTH-1:0]  read_data_o,     // 读端口 A 组合输出数据（{valid, tag}）
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire                    read_b_enable_i, // 读端口 B 事务使能标记（组合读不门控输出，保留端口兼容性）
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire  [INDEX_WIDTH-1:0] read_b_index_i,  // 读端口 B 组索引（DCache 写探测用）
    output logic [DATA_WIDTH-1:0]  read_b_data_o,   // 读端口 B 组合输出数据（{valid, tag}）
    input  wire                    write_enable_i,  // 写使能（高有效，上升沿写入）
    input  wire  [INDEX_WIDTH-1:0] write_index_i,   // 写目标组索引
    input  wire  [DATA_WIDTH-1:0]  write_data_i     // 写数据（填充时为 {1'b1, tag}，清零时为全 0）
);
    // 可移植分布式 RAM 存储阵列：异步读 + 同步写，综合工具可自动推断为 LUTRAM
    logic [DATA_WIDTH-1:0] data_q [0:SET_COUNT-1];

    // 组合读出两个端口的标签项：不以 read_enable_i 门控输出，
    // 确保控制器在单拍探测窗口内始终能稳定完成 Tag 比较与锁存。
    assign read_data_o   = data_q[read_index_i];
    assign read_b_data_o = data_q[read_b_index_i];

    // 上升沿同步写入
    always_ff @(posedge clk) begin
        if (write_enable_i) begin
            data_q[write_index_i] <= write_data_i;
        end
    end

`ifndef SYNTHESIS
    initial begin
        if ((SET_COUNT < 2) ||
            ((SET_COUNT & (SET_COUNT - 1)) != 0) ||
            (SET_COUNT > 8192) ||
            (DATA_WIDTH < 1)) begin
            $fatal(1, "Unsupported synchronous tag RAM geometry");
        end
    end
`endif
endmodule

`default_nettype wire
