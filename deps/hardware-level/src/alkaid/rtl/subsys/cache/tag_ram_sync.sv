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

// 本模块提供一个只读端口和一个读写复用端口
// 读请求端口在下降沿采样地址，使标签比较结果可在下一上升沿寄存
// 更新检查端口与写端口使用上升沿
module tag_ram_sync #(
    parameter int SET_COUNT = 64,
    parameter int DATA_WIDTH = 8,
    parameter int INDEX_WIDTH = $clog2(SET_COUNT)
) (
    input  wire clk,
    input  wire read_enable_i,
    input  wire [INDEX_WIDTH-1:0] read_index_i,
    output wire [DATA_WIDTH-1:0] read_data_o,
    input  wire read_b_enable_i,
    input  wire [INDEX_WIDTH-1:0] read_b_index_i,
    output wire [DATA_WIDTH-1:0] read_b_data_o,
    input  wire write_enable_i,
    input  wire [INDEX_WIDTH-1:0] write_index_i,
    input  wire [DATA_WIDTH-1:0] write_data_i
);
    (* ram_style = "block" *)
    logic [DATA_WIDTH-1:0] data_q [0:SET_COUNT-1];
    logic [DATA_WIDTH-1:0] read_data_q;
    logic [DATA_WIDTH-1:0] read_b_data_q;

    assign read_data_o = read_data_q;
    assign read_b_data_o = read_b_data_q;

    always_ff @(negedge clk) begin
        if (read_enable_i) begin
            read_data_q <= data_q[read_index_i];
        end
    end

    always_ff @(posedge clk) begin
        if (write_enable_i) begin
            data_q[write_index_i] <= write_data_i;
        end else if (read_b_enable_i) begin
            read_b_data_q <= data_q[read_b_index_i];
        end
    end

`ifndef SYNTHESIS
    initial begin
        if ((SET_COUNT < 2) ||
            ((SET_COUNT & (SET_COUNT - 1)) != 0) ||
            (SET_COUNT > 2048) || (DATA_WIDTH < 1)) begin
            $fatal(1, "Unsupported synchronous tag RAM geometry");
        end
    end
`endif
endmodule
