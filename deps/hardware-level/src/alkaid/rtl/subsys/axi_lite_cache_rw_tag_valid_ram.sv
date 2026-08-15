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

// 本模块保存 DCache 的标签和有效位，并向控制器提供当前组的异步比较结果
module axi_lite_cache_rw_tag_valid_ram #(
    parameter int SET_COUNT = 64,
    parameter int TAG_WIDTH = 8,
    parameter int INDEX_WIDTH = $clog2(SET_COUNT)
) (
    input  wire clk,
    input  wire [INDEX_WIDTH-1:0] read_index_i,
    output wire [TAG_WIDTH-1:0] read_tag_o,
    output wire read_valid_o,
    input  wire clear_enable_i,
    input  wire [INDEX_WIDTH-1:0] clear_index_i,
    input  wire write_enable_i,
    input  wire [INDEX_WIDTH-1:0] write_index_i,
    input  wire [TAG_WIDTH-1:0] write_tag_i,
    input  wire write_valid_i
);
    // 标签比较位于控制路径，采用 distributed RAM 减少 BRAM 端口占用
    (* ram_style = "distributed" *)
    logic [TAG_WIDTH:0] entry_q [0:SET_COUNT-1];

    assign read_tag_o = entry_q[read_index_i][TAG_WIDTH-1:0];
    assign read_valid_o = entry_q[read_index_i][TAG_WIDTH];

    always_ff @(posedge clk) begin
        if (clear_enable_i) begin
            entry_q[clear_index_i] <= '0;
        end else if (write_enable_i) begin
            entry_q[write_index_i] <= {write_valid_i, write_tag_i};
        end
    end

`ifndef SYNTHESIS
    initial begin
        if ((SET_COUNT < 2) ||
            ((SET_COUNT & (SET_COUNT - 1)) != 0) ||
            (SET_COUNT > 1024) || TAG_WIDTH < 1) begin
            $fatal(1, "Unsupported read-write cache tag geometry");
        end
    end
`endif
endmodule
