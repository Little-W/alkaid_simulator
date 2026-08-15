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

// 本模块保存 DCache 的标签和有效位。
//
// 正式标签阵列使用同步读的 BRAM。DCache 不再复制一张 1K 项的异步标签表，
// 因而不会为了 LSU 的旁路预测把互连的高扇出返回路径接到分布式 RAM。
module axi_lite_cache_rw_tag_valid_ram #(
    parameter int SET_COUNT = 64,
    parameter int TAG_WIDTH = 8,
    parameter int INDEX_WIDTH = $clog2(SET_COUNT)
) (
    input  wire clk,
    input  wire read_enable_i,
    input  wire [INDEX_WIDTH-1:0] read_bram_index_i,
    output wire [TAG_WIDTH-1:0] read_bram_tag_o,
    output wire read_bram_valid_o,
    input  wire clear_enable_i,
    input  wire [INDEX_WIDTH-1:0] clear_index_i,
    input  wire write_enable_i,
    input  wire [INDEX_WIDTH-1:0] write_index_i,
    input  wire [TAG_WIDTH-1:0] write_tag_i,
    input  wire write_valid_i
);
    // 在同步 RAM 中额外保存一位奇偶校验，使 1K×(TAG+2) 标签阵列稳定推断为
    // BRAM；校验错误按未命中处理。tag_ram_sync 与 ICache 共用同一 BRAM 模板。
    localparam int ENTRY_WIDTH = TAG_WIDTH + 2;
    wire [ENTRY_WIDTH-1:0] read_bram_entry;
    wire bram_write_enable = clear_enable_i || write_enable_i;
    wire [INDEX_WIDTH-1:0] bram_write_index = clear_enable_i ?
        clear_index_i : write_index_i;
    wire [ENTRY_WIDTH-1:0] bram_write_data = clear_enable_i ?
        '0 : {^write_tag_i, write_valid_i, write_tag_i};

    tag_ram_sync #(
        .SET_COUNT   (SET_COUNT),
        .DATA_WIDTH  (ENTRY_WIDTH),
        .INDEX_WIDTH (INDEX_WIDTH)
    ) u_tag_bram (
        .clk          (clk),
        .read_enable_i(read_enable_i),
        .read_index_i (read_bram_index_i),
        .read_data_o  (read_bram_entry),
        .write_enable_i(bram_write_enable),
        .write_index_i (bram_write_index),
        .write_data_i  (bram_write_data)
    );

    assign read_bram_tag_o = read_bram_entry[TAG_WIDTH-1:0];
    assign read_bram_valid_o = read_bram_entry[TAG_WIDTH] &&
        (read_bram_entry[TAG_WIDTH+1] == ^read_bram_entry[TAG_WIDTH-1:0]);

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
