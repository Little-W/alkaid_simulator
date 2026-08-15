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

// 本模块保存 ICache 各路的标签和有效位，并为控制器提供当前组的异步比较数据
module axi_lite_read_cache_tag_valid_ram #(
    parameter int CACHE_WAYS = 1,
    parameter int SET_COUNT = 64,
    parameter int TAG_WIDTH = 8,
    parameter int INDEX_WIDTH = $clog2(SET_COUNT),
    parameter int WAY_INDEX_WIDTH = (CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1
) (
    input  wire clk,
    input  wire [INDEX_WIDTH-1:0] read_index_i,
    output wire [CACHE_WAYS*TAG_WIDTH-1:0] read_tags_o,
    output wire [CACHE_WAYS-1:0] read_valids_o,
    input  wire clear_enable_i,
    input  wire [INDEX_WIDTH-1:0] clear_index_i,
    input  wire write_enable_i,
    input  wire [INDEX_WIDTH-1:0] write_index_i,
    input  wire [TAG_WIDTH-1:0] write_tag_i,
    input  wire [WAY_INDEX_WIDTH-1:0] write_way_i
);
    (* ram_style = "distributed" *)
    logic [TAG_WIDTH:0] entry_q [0:CACHE_WAYS-1][0:SET_COUNT-1];

    generate
        for (genvar way = 0; way < CACHE_WAYS; way = way + 1) begin : gen_read_way
            assign read_tags_o[way*TAG_WIDTH +: TAG_WIDTH] =
                entry_q[way][read_index_i][TAG_WIDTH-1:0];
            assign read_valids_o[way] = entry_q[way][read_index_i][TAG_WIDTH];
        end
    endgenerate

    always_ff @(posedge clk) begin
        if (clear_enable_i) begin
            for (int way = 0; way < CACHE_WAYS; way = way + 1) begin
                entry_q[way][clear_index_i] <= '0;
            end
        end else if (write_enable_i) begin
            entry_q[write_way_i][write_index_i] <= {1'b1, write_tag_i};
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (((CACHE_WAYS != 1) && (CACHE_WAYS != 2)) ||
            (SET_COUNT < 2) ||
            ((SET_COUNT & (SET_COUNT - 1)) != 0) || TAG_WIDTH < 1) begin
            $fatal(1, "Unsupported read-cache tag geometry");
        end
    end
`endif
endmodule
