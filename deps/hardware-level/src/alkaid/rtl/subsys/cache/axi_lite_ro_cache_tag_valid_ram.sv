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
// 模块名称：axi_lite_ro_cache_tag_valid_ram
// 模块功能与架构说明：
//   ICache（只读缓存）标签与有效位阵列封装模块。
//   - 每路实例化一个 tag_ram_sync，打包存储 {valid, tag}（共 TAG_WIDTH + 1 位）。
//   - 读操作采用组合读，供控制器在数据 BRAM 发起读的同一上升沿直接比较并锁存命中。
//   - 写操作在失效清零（clear_enable_i）与读未命中填充（write_enable_i）之间仲裁：
//     失效清零优先级高于填充，清零时所有路同时将 clear_index_i 对应项写为全 0。
// =============================================================================
module axi_lite_ro_cache_tag_valid_ram #(
    parameter int CACHE_WAYS      = 1,                                      // 相联路数（支持 1 或 2）
    parameter int SET_COUNT       = 64,                                     // 缓存组数（必须为 2 的幂）
    parameter int TAG_WIDTH       = 8,                                      // 标签位宽
    parameter int INDEX_WIDTH     = $clog2(SET_COUNT),                      // 组索引位宽
    parameter int WAY_INDEX_WIDTH = (CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1 // 路编号位宽
) (
    input  wire                              clk,            // 系统时钟
    input  wire                              read_enable_i,  // 读请求使能
    input  wire  [INDEX_WIDTH-1:0]           read_index_i,   // 读请求组索引
    output logic [CACHE_WAYS*TAG_WIDTH-1:0]  read_tags_o,    // 各路读出标签拼接向量
    output logic [CACHE_WAYS-1:0]            read_valids_o,  // 各路读出有效位向量
    input  wire                              clear_enable_i, // 失效扫描逐组清零使能（高有效，优先于填充）
    input  wire  [INDEX_WIDTH-1:0]           clear_index_i,  // 失效扫描当前清零组索引
    input  wire                              write_enable_i, // 填充写使能（高有效）
    input  wire  [INDEX_WIDTH-1:0]           write_index_i,  // 填充写组索引
    input  wire  [TAG_WIDTH-1:0]             write_tag_i,    // 填充写入标签
    input  wire  [WAY_INDEX_WIDTH-1:0]       write_way_i     // 填充目标路编号
);
    // 存储项位宽：最高位为有效位 valid，低 TAG_WIDTH 位为标签 tag
    localparam int ENTRY_WIDTH = TAG_WIDTH + 1;

    generate
        for (genvar way = 0; way < CACHE_WAYS; way = way + 1) begin : gen_read_way
            logic                   entry_write_enable;
            logic [INDEX_WIDTH-1:0] entry_write_index;
            logic [ENTRY_WIDTH-1:0] entry_write_data;
            logic [ENTRY_WIDTH-1:0] read_entry;
            /* verilator lint_off UNUSEDSIGNAL */
            logic [ENTRY_WIDTH-1:0] unused_read_b_data;
            /* verilator lint_on UNUSEDSIGNAL */

            // 失效清零优先于正常填充：清零期间覆盖所有路的对应组为无效（全 0）
            assign entry_write_enable = clear_enable_i ||
                                        (write_enable_i &&
                                         (write_way_i == WAY_INDEX_WIDTH'(way)));
            assign entry_write_index  = clear_enable_i ? clear_index_i : write_index_i;
            assign entry_write_data   = clear_enable_i ? '0 : {1'b1, write_tag_i};

            tag_ram_sync #(
                .SET_COUNT   (SET_COUNT),
                .DATA_WIDTH  (ENTRY_WIDTH),
                .INDEX_WIDTH (INDEX_WIDTH)
            ) u_tag_ram_sync (
                .clk             (clk),
                .read_enable_i   (read_enable_i),
                .read_index_i    (read_index_i),
                .read_data_o     (read_entry),
                .read_b_enable_i (1'b0),
                .read_b_index_i  ('0),
                .read_b_data_o   (unused_read_b_data),
                .write_enable_i  (entry_write_enable),
                .write_index_i   (entry_write_index),
                .write_data_i    (entry_write_data)
            );

            // 拆分打包项为标签与有效位输出
            assign read_tags_o[way*TAG_WIDTH +: TAG_WIDTH] = read_entry[TAG_WIDTH-1:0];
            assign read_valids_o[way]                      = read_entry[TAG_WIDTH];
        end
    endgenerate

`ifndef SYNTHESIS
    initial begin
        if (((CACHE_WAYS != 1) && (CACHE_WAYS != 2)) ||
            (SET_COUNT < 2) ||
            ((SET_COUNT & (SET_COUNT - 1)) != 0) ||
            (SET_COUNT > 8192) ||
            (TAG_WIDTH < 1)) begin
            $fatal(1, "Unsupported read-cache tag geometry");
        end
    end
`endif
endmodule

`default_nettype wire
