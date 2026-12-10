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
// 模块名称：axi_lite_rw_cache_tag_valid_ram
// 模块功能与架构说明：
//   DCache（读写直写缓存）标签与有效位阵列封装模块。
//   - 每路实例化一个双读口 tag_ram_sync，打包存储 {valid, tag}（共 TAG_WIDTH + 1 位）。
//   - 读端口 A（read_bram_index_i）：服务普通读请求探测，与数据 BRAM 读同拍采样。
//   - 读端口 B（write_probe_index_i）：服务写事务探测，判断写地址是否命中及选择替换路。
//   - 写端口：失效清零（clear_enable_i）优先于正常标签写入（write_enable_i）。
// =============================================================================
module axi_lite_rw_cache_tag_valid_ram #(
    parameter int CACHE_WAYS      = 1,                                      // 相联路数（支持 1 或 2）
    parameter int SET_COUNT       = 64,                                     // 缓存组数（必须为 2 的幂）
    parameter int TAG_WIDTH       = 8,                                      // 标签位宽
    parameter int INDEX_WIDTH     = $clog2(SET_COUNT),                      // 组索引位宽
    parameter int WAY_INDEX_WIDTH = (CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1 // 路编号位宽
) (
    input  logic                             clk,                  // 系统时钟
    input  logic                             read_enable_i,        // 读请求探测使能
    input  logic [INDEX_WIDTH-1:0]           read_bram_index_i,    // 读请求组索引
    output logic [CACHE_WAYS*TAG_WIDTH-1:0]  read_bram_tags_o,     // 读请求各路标签输出
    output logic [CACHE_WAYS-1:0]            read_bram_valids_o,   // 读请求各路有效位输出
    input  logic                             write_probe_enable_i, // 写探测使能
    input  logic [INDEX_WIDTH-1:0]           write_probe_index_i,  // 写探测组索引
    output logic [CACHE_WAYS*TAG_WIDTH-1:0]  write_probe_tags_o,   // 写探测各路标签输出
    output logic [CACHE_WAYS-1:0]            write_probe_valids_o, // 写探测各路有效位输出
    input  logic                             clear_enable_i,       // 失效扫描逐组清零使能（优先于写）
    input  logic [INDEX_WIDTH-1:0]           clear_index_i,        // 失效扫描清零组索引
    input  logic                             write_enable_i,       // 读填充/写提交标签写使能
    input  logic [INDEX_WIDTH-1:0]           write_index_i,        // 标签写组索引
    input  logic [TAG_WIDTH-1:0]             write_tag_i,          // 写入标签值
    input  logic [WAY_INDEX_WIDTH-1:0]       write_way_i           // 写入目标路编号
);
    // 存储项位宽：最高位为有效位 valid，低 TAG_WIDTH 位为标签 tag
    localparam int ENTRY_WIDTH = TAG_WIDTH + 1;

    generate
        for (genvar way = 0; way < CACHE_WAYS; way = way + 1) begin : gen_way
            logic                   entry_write_enable;
            logic [INDEX_WIDTH-1:0] entry_write_index;
            logic [ENTRY_WIDTH-1:0] entry_write_data;
            logic [ENTRY_WIDTH-1:0] read_bram_entry;
            logic [ENTRY_WIDTH-1:0] write_probe_entry;

            // 失效清零优先于正常标签写入，清零时所有路对应组统一置 0
            assign entry_write_enable = clear_enable_i ||
                                        (write_enable_i &&
                                         (write_way_i == WAY_INDEX_WIDTH'(way)));
            assign entry_write_index  = clear_enable_i ? clear_index_i : write_index_i;
            assign entry_write_data   = clear_enable_i ? '0 : {1'b1, write_tag_i};

            tag_ram_sync #(
                .SET_COUNT   (SET_COUNT),
                .DATA_WIDTH  (ENTRY_WIDTH),
                .INDEX_WIDTH (INDEX_WIDTH)
            ) u_tag_bram (
                .clk             (clk),
                .read_enable_i   (read_enable_i),
                .read_index_i    (read_bram_index_i),
                .read_data_o     (read_bram_entry),
                .read_b_enable_i (write_probe_enable_i),
                .read_b_index_i  (write_probe_index_i),
                .read_b_data_o   (write_probe_entry),
                .write_enable_i  (entry_write_enable),
                .write_index_i   (entry_write_index),
                .write_data_i    (entry_write_data)
            );

            // 拆分读请求与写探测两个端口的标签与有效位
            assign read_bram_tags_o[way*TAG_WIDTH +: TAG_WIDTH]   = read_bram_entry[TAG_WIDTH-1:0];
            assign read_bram_valids_o[way]                        = read_bram_entry[TAG_WIDTH];
            assign write_probe_tags_o[way*TAG_WIDTH +: TAG_WIDTH] = write_probe_entry[TAG_WIDTH-1:0];
            assign write_probe_valids_o[way]                      = write_probe_entry[TAG_WIDTH];
        end
    endgenerate

`ifndef SYNTHESIS
    initial begin
        if (((CACHE_WAYS != 1) && (CACHE_WAYS != 2)) ||
            (SET_COUNT < 2) ||
            ((SET_COUNT & (SET_COUNT - 1)) != 0) ||
            (SET_COUNT > 8192) ||
            (TAG_WIDTH < 1)) begin
            $fatal(1, "Unsupported read-write cache tag geometry");
        end
    end
`endif
endmodule

`default_nettype wire
