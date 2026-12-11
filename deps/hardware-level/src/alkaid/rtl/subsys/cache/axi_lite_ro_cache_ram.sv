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
// 模块名称：axi_lite_ro_cache_ram
// 模块功能与架构说明：
//   ICache（只读缓存）数据存储阵列，支持 1 路直接映射或 2 路组相联。
//   - 每一路均实例化为独立的单写口、单读口上升沿同步 RAM（伪双口结构），
//     采用可移植同步读写写法，综合工具可自动推断为块 RAM（BRAM）。
//   - 所有路并行按 read_index_i 读取，读数据在时钟上升沿锁存到 read_data_q，
//     在下一完整时钟周期内保持稳定，供控制器与锁存后的 Tag 命中结果配对。
//   - 写端口仅在读未命中返回填充（Fill）时按 write_way_i 选中目标路写入整字。
// =============================================================================
module axi_lite_ro_cache_ram #(
    parameter int CACHE_WAYS       = 1,                                      // 相联路数（支持 1 或 2）
    parameter int SET_COUNT        = 64,                                     // 缓存组数（必须为 2 的幂）
    parameter int C_AXI_DATA_WIDTH = 32,                                     // AXI 数据字宽（32 或 64 位）
    parameter int INDEX_WIDTH      = $clog2(SET_COUNT),                      // 组索引位宽
    parameter int WAY_INDEX_WIDTH  = (CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1 // 路编号位宽
) (
    input  wire                                     clk,            // 系统时钟
    input  wire                                     read_enable_i,  // 同步读使能（高有效）
    input  wire  [INDEX_WIDTH-1:0]                  read_index_i,   // 读组索引
    output logic [CACHE_WAYS*C_AXI_DATA_WIDTH-1:0]  read_data_o,    // 各路并行同步读出数据拼接向量
    input  wire                                     write_enable_i, // 填充写使能（高有效）
    input  wire  [INDEX_WIDTH-1:0]                  write_index_i,  // 填充写组索引
    input  wire  [WAY_INDEX_WIDTH-1:0]              write_way_i,    // 填充目标路编号（1 路模式下固定为 0）
    input  wire  [C_AXI_DATA_WIDTH-1:0]             write_data_i    // 填充写入的整字指令数据
);
    // 按路展开独立同步数据 RAM，实现可移植 BRAM 推断
    generate
        for (genvar way = 0; way < CACHE_WAYS; way = way + 1) begin : gen_read_way
            // 单路数据阵列与同步读出寄存器（打一拍输出）
            logic [C_AXI_DATA_WIDTH-1:0] data_q [0:SET_COUNT-1];
            logic [C_AXI_DATA_WIDTH-1:0] read_data_q;
            logic                        way_write_enable;

            assign way_write_enable = write_enable_i &&
                                      (write_way_i == WAY_INDEX_WIDTH'(way));
            assign read_data_o[way*C_AXI_DATA_WIDTH +: C_AXI_DATA_WIDTH] = read_data_q;

            // 上升沿同步读出：锁存当前组的数据字
            always_ff @(posedge clk) begin
                if (read_enable_i) begin
                    read_data_q <= data_q[read_index_i];
                end
            end

            // 上升沿同步写入：仅向命中的填充路写入完整数据字
            always_ff @(posedge clk) begin
                if (way_write_enable) begin
                    data_q[write_index_i] <= write_data_i;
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
            $fatal(1, "Unsupported read-cache data geometry");
        end
    end
`endif
endmodule

`default_nettype wire
