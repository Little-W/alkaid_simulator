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
// 模块名称：gnrl_ram_4r1w_async
// 功能说明：四读一写异步读双 Bank 存储阵列
//   1. 为每个读端提供独立的双 Bank 副本，并在全部副本上同步执行写入
//   2. 双 Bank 将每个底层阵列深度减半，避免异步读被综合工具改写为同步读 RAM
//   3. 不处理复位、读写同址旁路和厂商属性，由调用方按具体存储器用途定义
// ============================================================================
module gnrl_ram_4r1w_async #(
    parameter int DATA_WIDTH = 32,                // 数据位宽
    parameter int ADDR_WIDTH = 8,                 // 地址位宽
    parameter int DEPTH      = (1 << ADDR_WIDTH)  // 存储总深度
) (
    input  wire                  clk,             // 系统时钟
    input  wire                  write_enable_i,  // 写使能
    input  wire [ADDR_WIDTH-1:0] write_addr_i,    // 写地址
    input  wire [DATA_WIDTH-1:0] write_data_i,    // 写数据
    input  wire [ADDR_WIDTH-1:0] read0_addr_i,    // 读端口 0 地址
    output wire [DATA_WIDTH-1:0] read0_data_o,    // 读端口 0 异步输出数据
    input  wire [ADDR_WIDTH-1:0] read1_addr_i,    // 读端口 1 地址
    output wire [DATA_WIDTH-1:0] read1_data_o,    // 读端口 1 异步输出数据
    input  wire [ADDR_WIDTH-1:0] read2_addr_i,    // 读端口 2 地址
    output wire [DATA_WIDTH-1:0] read2_data_o,    // 读端口 2 异步输出数据
    input  wire [ADDR_WIDTH-1:0] read3_addr_i,    // 读端口 3 地址
    output wire [DATA_WIDTH-1:0] read3_data_o     // 读端口 3 异步输出数据
);

    // ========================================================================
    // 1. 局部参数与双 Bank 存储阵列定义
    // ========================================================================
    localparam int BANK_ADDR_WIDTH = (ADDR_WIDTH > 1) ? (ADDR_WIDTH - 1) : 1;
    localparam int BANK_DEPTH      = (DEPTH + 1) / 2;

    logic [DATA_WIDTH-1:0] mem0_bank0 [0:BANK_DEPTH-1];
    logic [DATA_WIDTH-1:0] mem0_bank1 [0:BANK_DEPTH-1];
    logic [DATA_WIDTH-1:0] mem1_bank0 [0:BANK_DEPTH-1];
    logic [DATA_WIDTH-1:0] mem1_bank1 [0:BANK_DEPTH-1];
    logic [DATA_WIDTH-1:0] mem2_bank0 [0:BANK_DEPTH-1];
    logic [DATA_WIDTH-1:0] mem2_bank1 [0:BANK_DEPTH-1];
    logic [DATA_WIDTH-1:0] mem3_bank0 [0:BANK_DEPTH-1];
    logic [DATA_WIDTH-1:0] mem3_bank1 [0:BANK_DEPTH-1];

    logic write_bank;

    // ========================================================================
    // 2. Bank 选择与同步写逻辑
    // ========================================================================
    assign write_bank = write_addr_i[ADDR_WIDTH-1];

    always_ff @(posedge clk) begin
        if (write_enable_i) begin
            if (write_bank) begin
                mem0_bank1[write_addr_i[BANK_ADDR_WIDTH-1:0]] <= write_data_i;
                mem1_bank1[write_addr_i[BANK_ADDR_WIDTH-1:0]] <= write_data_i;
                mem2_bank1[write_addr_i[BANK_ADDR_WIDTH-1:0]] <= write_data_i;
                mem3_bank1[write_addr_i[BANK_ADDR_WIDTH-1:0]] <= write_data_i;
            end else begin
                mem0_bank0[write_addr_i[BANK_ADDR_WIDTH-1:0]] <= write_data_i;
                mem1_bank0[write_addr_i[BANK_ADDR_WIDTH-1:0]] <= write_data_i;
                mem2_bank0[write_addr_i[BANK_ADDR_WIDTH-1:0]] <= write_data_i;
                mem3_bank0[write_addr_i[BANK_ADDR_WIDTH-1:0]] <= write_data_i;
            end
        end
    end

    // ========================================================================
    // 3. 四端口异步读输出选择
    // ========================================================================
    assign read0_data_o = read0_addr_i[ADDR_WIDTH-1] ?
        mem0_bank1[read0_addr_i[BANK_ADDR_WIDTH-1:0]] :
        mem0_bank0[read0_addr_i[BANK_ADDR_WIDTH-1:0]];
    assign read1_data_o = read1_addr_i[ADDR_WIDTH-1] ?
        mem1_bank1[read1_addr_i[BANK_ADDR_WIDTH-1:0]] :
        mem1_bank0[read1_addr_i[BANK_ADDR_WIDTH-1:0]];
    assign read2_data_o = read2_addr_i[ADDR_WIDTH-1] ?
        mem2_bank1[read2_addr_i[BANK_ADDR_WIDTH-1:0]] :
        mem2_bank0[read2_addr_i[BANK_ADDR_WIDTH-1:0]];
    assign read3_data_o = read3_addr_i[ADDR_WIDTH-1] ?
        mem3_bank1[read3_addr_i[BANK_ADDR_WIDTH-1:0]] :
        mem3_bank0[read3_addr_i[BANK_ADDR_WIDTH-1:0]];

endmodule

`default_nettype wire
