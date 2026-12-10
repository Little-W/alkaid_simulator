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
// 模块名称：axi_lite_rw_cache_ram
// 模块功能与架构说明：
//   DCache（读写直写缓存）数据存储阵列，支持 1 路直接映射或 2 路组相联，
//   并支持按字节写使能（WSTRB）的部分字节更新。
//   - 每一路采用独立上升沿同步读写存储阵列，可移植自动推断为带字节写使能的 BRAM。
//   - 读口在时钟上升沿锁存目标组所有路的数据字，供下一拍命中选择使用。
//   - 写口由控制器统一复用：读未命中填充时 write_strb_i 为全 1（整字写入）；
//     写通提交命中时仅按 write_strb_i 置 1 的字节通道更新对应字节。
// =============================================================================
module axi_lite_rw_cache_ram #(
    parameter int CACHE_WAYS       = 1,                                      // 相联路数（支持 1 或 2）
    parameter int SET_COUNT        = 64,                                     // 缓存组数（必须为 2 的幂）
    parameter int C_AXI_DATA_WIDTH = 32,                                     // AXI 数据字宽（32 或 64 位）
    parameter int INDEX_WIDTH      = $clog2(SET_COUNT),                      // 组索引位宽
    parameter int WAY_INDEX_WIDTH  = (CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1 // 路编号位宽
) (
    input  logic                                    clk,            // 系统时钟
    input  logic                                    read_enable_i,  // 同步读使能（高有效）
    input  logic [INDEX_WIDTH-1:0]                  read_index_i,   // 读组索引
    output logic [CACHE_WAYS*C_AXI_DATA_WIDTH-1:0]  read_data_o,    // 各路并行同步读出数据拼接向量
    input  logic                                    write_enable_i, // 写使能（读填充或写通提交）
    input  logic [INDEX_WIDTH-1:0]                  write_index_i,  // 写组索引
    input  logic [WAY_INDEX_WIDTH-1:0]              write_way_i,    // 写目标路编号
    input  logic [C_AXI_DATA_WIDTH-1:0]             write_data_i,   // 写数据字
    input  logic [(C_AXI_DATA_WIDTH/8)-1:0]         write_strb_i    // 字节写使能掩码（每比特对应 1 字节）
);
    localparam int BYTE_LANES = C_AXI_DATA_WIDTH / 8;

    generate
        for (genvar way = 0; way < CACHE_WAYS; way = way + 1) begin : gen_way
            // 单路带字节写使能的同步数据阵列与读出打拍寄存器
            logic [C_AXI_DATA_WIDTH-1:0] data_q [0:SET_COUNT-1];
            logic [C_AXI_DATA_WIDTH-1:0] read_data_q;
            logic                        way_write_enable;

            assign way_write_enable = write_enable_i &&
                                      (write_way_i == WAY_INDEX_WIDTH'(way));
            assign read_data_o[way*C_AXI_DATA_WIDTH +: C_AXI_DATA_WIDTH] = read_data_q;

            // 上升沿同步读出
            always_ff @(posedge clk) begin
                if (read_enable_i) begin
                    read_data_q <= data_q[read_index_i];
                end
            end

            // 上升沿按字节掩码同步写入（读填充时全 1，部分字节写命中时仅更新有效字节）
            always_ff @(posedge clk) begin
                if (way_write_enable) begin
                    for (int byte_lane = 0; byte_lane < BYTE_LANES; byte_lane = byte_lane + 1) begin
                        if (write_strb_i[byte_lane]) begin
                            data_q[write_index_i][byte_lane*8 +: 8] <=
                                write_data_i[byte_lane*8 +: 8];
                        end
                    end
                end
            end
        end
    endgenerate

`ifndef SYNTHESIS
    initial begin
        if (((CACHE_WAYS != 1) && (CACHE_WAYS != 2)) ||
            (SET_COUNT < 2) ||
            ((SET_COUNT & (SET_COUNT - 1)) != 0) ||
            (SET_COUNT > 8192) ||
            (C_AXI_DATA_WIDTH < 8)) begin
            $fatal(1, "Unsupported read-write cache data geometry");
        end
    end
`endif
endmodule

`default_nettype wire
