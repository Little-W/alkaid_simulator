/*
 The MIT License (MIT)

 Copyright (c) 2026 Yusen Wang @yusen.w@qq.com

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

// ============================================================================
// 模块名称：gnrl_ram_2r1w_async
// 功能说明：两读一写异步读通用存储阵列
//   1. 写端在时钟上升沿同步更新存储单元，两个读端组合异步返回各自地址的数据
//   2. 不包含复位、读写同址旁路或厂商属性，上述策略由调用方按具体用途定义
// ============================================================================
module gnrl_ram_2r1w_async #(
    parameter int DATA_WIDTH = 32,                // 数据位宽
    parameter int ADDR_WIDTH = 8,                 // 地址位宽
    parameter int DEPTH      = (1 << ADDR_WIDTH)  // 存储深度
) (
    input  wire                  clk,             // 系统时钟
    input  wire                  write_enable_i,  // 写使能
    input  wire [ADDR_WIDTH-1:0] write_addr_i,    // 写地址
    input  wire [DATA_WIDTH-1:0] write_data_i,    // 写数据
    input  wire [ADDR_WIDTH-1:0] read0_addr_i,    // 读端口 0 地址
    output wire [DATA_WIDTH-1:0] read0_data_o,    // 读端口 0 异步输出数据
    input  wire [ADDR_WIDTH-1:0] read1_addr_i,    // 读端口 1 地址
    output wire [DATA_WIDTH-1:0] read1_data_o     // 读端口 1 异步输出数据
);

    // ========================================================================
    // 1. 存储阵列定义（保持标准分布式 RAM 综合推断模板）
    // ========================================================================
    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // ========================================================================
    // 2. 同步写与双端口异步读逻辑
    // ========================================================================
    always_ff @(posedge clk) begin
        if (write_enable_i) begin
            mem[write_addr_i] <= write_data_i;
        end
    end

    assign read0_data_o = mem[read0_addr_i];
    assign read1_data_o = mem[read1_addr_i];

endmodule

`default_nettype wire
