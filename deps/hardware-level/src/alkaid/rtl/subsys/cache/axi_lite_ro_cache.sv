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
// 模块名称：axi_lite_ro_cache
// 模块功能与架构说明：
//   只读 AXI-Lite 缓存（ICache）结构顶层，仅负责纯连线集成三个子模块：
//   - u_ctrl          ：读请求控制、命中仲裁、未命中/响应队列与失效扫描 FSM；
//   - u_tag_valid_ram ：分布式 LUTRAM 标签与有效位阵列；
//   - u_data_ram      ：同步 BRAM 指令数据阵列。
// =============================================================================
module axi_lite_ro_cache #(
    parameter int CACHE_WAYS                               = 1,    // 相联路数（1 或 2）
    parameter int CACHE_ENTRIES                            = 64,   // 总缓存行数（所有路合计，2 的幂）
    parameter int OUTSTANDING_DEPTH                        = 2,    // 读未命中与响应队列深度（1~4）
    /* verilator lint_off UNUSEDPARAM */
    parameter bit ENABLE_PREFETCH                          = 1'b0, // 预留接口参数（只读缓存按需取指，不启用预取）
    /* verilator lint_on UNUSEDPARAM */
    parameter int C_AXI_DATA_WIDTH                         = 32,   // AXI 数据字宽（32 或 64 位）
    parameter int C_AXI_ADDR_WIDTH                         = 32,   // AXI 地址位宽
    parameter int CACHE_ADDR_WIDTH                         = 18,   // 可缓存地址窗口位宽
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = '0    // 可缓存地址基址
) (
    input  logic                        clk,          // 系统时钟
    input  logic                        rst_n,        // 低有效异步复位
    input  logic                        invalidate_i, // 全表失效脉冲

    // 上游从端 AXI-Lite 读通道
    input  logic [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,  // 上游读地址
    input  logic [2:0]                  S_AXI_ARPROT,  // 上游读保护属性
    input  logic                        S_AXI_ARVALID, // 上游读地址有效
    output logic                        S_AXI_ARREADY, // 上游读地址就绪
    output logic [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,   // 上游读数据
    output logic [1:0]                  S_AXI_RRESP,   // 上游读响应码
    output logic                        S_AXI_RVALID,  // 上游读响应有效
    input  logic                        S_AXI_RREADY,  // 上游读响应就绪

    // 下游主端 AXI-Lite 读通道
    output logic [C_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,  // 下游读地址
    output logic [2:0]                  M_AXI_ARPROT,  // 下游读保护属性
    output logic                        M_AXI_ARVALID, // 下游读地址有效
    input  logic                        M_AXI_ARREADY, // 下游读地址就绪
    input  logic [C_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,   // 下游读数据
    input  logic [1:0]                  M_AXI_RRESP,   // 下游读响应码
    input  logic                        M_AXI_RVALID,  // 下游读响应有效
    output logic                        M_AXI_RREADY   // 下游读响应就绪
);
    localparam int BYTE_BITS       = $clog2(C_AXI_DATA_WIDTH / 8);
    localparam int SET_COUNT       = CACHE_ENTRIES / CACHE_WAYS;
    localparam int INDEX_WIDTH     = $clog2(SET_COUNT);
    localparam int TAG_WIDTH       = CACHE_ADDR_WIDTH - BYTE_BITS - INDEX_WIDTH;
    localparam int WAY_INDEX_WIDTH = (CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1;

    // 控制器与存储阵列之间的互连信号
    logic                                    cache_read_enable;
    logic [INDEX_WIDTH-1:0]                  cache_read_index;
    logic [CACHE_WAYS*C_AXI_DATA_WIDTH-1:0]  cache_read_data;
    logic [CACHE_WAYS*TAG_WIDTH-1:0]         cache_read_tags;
    logic [CACHE_WAYS-1:0]                   cache_read_valids;
    logic                                    tag_clear_enable;
    logic [INDEX_WIDTH-1:0]                  tag_clear_index;
    logic                                    cache_fill_enable;
    logic [INDEX_WIDTH-1:0]                  cache_fill_index;
    logic [TAG_WIDTH-1:0]                    cache_fill_tag;
    logic [WAY_INDEX_WIDTH-1:0]              cache_fill_way;

    axi_lite_ro_cache_ctrl #(
        .CACHE_WAYS        (CACHE_WAYS),
        .CACHE_ENTRIES     (CACHE_ENTRIES),
        .OUTSTANDING_DEPTH (OUTSTANDING_DEPTH),
        .C_AXI_DATA_WIDTH  (C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH  (C_AXI_ADDR_WIDTH),
        .CACHE_ADDR_WIDTH  (CACHE_ADDR_WIDTH),
        .CACHE_BASE_ADDR   (CACHE_BASE_ADDR)
    ) u_ctrl (
        .clk                 (clk),
        .rst_n               (rst_n),
        .invalidate_i        (invalidate_i),
        .S_AXI_ARADDR        (S_AXI_ARADDR),
        .S_AXI_ARPROT        (S_AXI_ARPROT),
        .S_AXI_ARVALID       (S_AXI_ARVALID),
        .S_AXI_ARREADY       (S_AXI_ARREADY),
        .S_AXI_RDATA         (S_AXI_RDATA),
        .S_AXI_RRESP         (S_AXI_RRESP),
        .S_AXI_RVALID        (S_AXI_RVALID),
        .S_AXI_RREADY        (S_AXI_RREADY),
        .M_AXI_ARADDR        (M_AXI_ARADDR),
        .M_AXI_ARPROT        (M_AXI_ARPROT),
        .M_AXI_ARVALID       (M_AXI_ARVALID),
        .M_AXI_ARREADY       (M_AXI_ARREADY),
        .M_AXI_RDATA         (M_AXI_RDATA),
        .M_AXI_RRESP         (M_AXI_RRESP),
        .M_AXI_RVALID        (M_AXI_RVALID),
        .M_AXI_RREADY        (M_AXI_RREADY),
        .cache_read_enable_o (cache_read_enable),
        .cache_read_index_o  (cache_read_index),
        .cache_read_data_i   (cache_read_data),
        .cache_read_tags_i   (cache_read_tags),
        .cache_read_valids_i (cache_read_valids),
        .tag_clear_enable_o  (tag_clear_enable),
        .tag_clear_index_o   (tag_clear_index),
        .cache_fill_enable_o (cache_fill_enable),
        .cache_fill_index_o  (cache_fill_index),
        .cache_fill_tag_o    (cache_fill_tag),
        .cache_fill_way_o    (cache_fill_way)
    );

    axi_lite_ro_cache_tag_valid_ram #(
        .CACHE_WAYS      (CACHE_WAYS),
        .SET_COUNT       (SET_COUNT),
        .TAG_WIDTH       (TAG_WIDTH),
        .INDEX_WIDTH     (INDEX_WIDTH),
        .WAY_INDEX_WIDTH (WAY_INDEX_WIDTH)
    ) u_tag_valid_ram (
        .clk            (clk),
        .read_enable_i  (cache_read_enable),
        .read_index_i   (cache_read_index),
        .read_tags_o    (cache_read_tags),
        .read_valids_o  (cache_read_valids),
        .clear_enable_i (tag_clear_enable),
        .clear_index_i  (tag_clear_index),
        .write_enable_i (cache_fill_enable),
        .write_index_i  (cache_fill_index),
        .write_tag_i    (cache_fill_tag),
        .write_way_i    (cache_fill_way)
    );

    axi_lite_ro_cache_ram #(
        .CACHE_WAYS       (CACHE_WAYS),
        .SET_COUNT        (SET_COUNT),
        .C_AXI_DATA_WIDTH (C_AXI_DATA_WIDTH),
        .INDEX_WIDTH      (INDEX_WIDTH),
        .WAY_INDEX_WIDTH  (WAY_INDEX_WIDTH)
    ) u_data_ram (
        .clk            (clk),
        .read_enable_i  (cache_read_enable),
        .read_index_i   (cache_read_index),
        .read_data_o    (cache_read_data),
        .write_enable_i (cache_fill_enable),
        .write_index_i  (cache_fill_index),
        .write_way_i    (cache_fill_way),
        .write_data_i   (M_AXI_RDATA)
    );
endmodule

`default_nettype wire
