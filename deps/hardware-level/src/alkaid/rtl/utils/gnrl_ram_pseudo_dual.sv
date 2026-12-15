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

`include "defines.svh"
`default_nettype none

// ============================================================================
// 模块名称：gnrl_ram_pseudo_dual
// 功能说明：伪双端口同步读 RAM（独立读写地址，读端固定同步一拍延迟）
//   1. 写端在 we_i 有效时按 we_mask_i 逐字节更新 waddr_i 指定的数据字
//   2. 读端在每个时钟上升沿采样 raddr_i 指定的数据字，并在 data_o 延后一拍输出
//   3. 保持纯 RTL 块 RAM 综合推断模板，不绑定厂商属性
// ============================================================================
module gnrl_ram_pseudo_dual #(
    parameter ADDR_WIDTH = 16,         // 字节地址宽度
    parameter DATA_WIDTH = 32,         // 数据位宽
    parameter INIT_MEM   = 1,          // 是否初始化内存（1：初始化，0：不初始化）
    parameter INIT_FILE  = "prog.mem"  // 初始化文件路径
) (
    input  wire                      clk,        // 系统时钟
    input  wire                      rst_n,      // 低有效异步复位（预留兼容接口）

    // ---------------- 独立写端口 ----------------
    input  wire                      we_i,       // 写使能
    input  wire [(DATA_WIDTH/8)-1:0] we_mask_i,  // 字节写掩码
    input  wire [ADDR_WIDTH-1:0]     waddr_i,    // 写字节地址
    input  wire [DATA_WIDTH-1:0]     data_i,     // 写数据

    // ---------------- 独立读端口 ----------------
    input  wire [ADDR_WIDTH-1:0]     raddr_i,    // 读字节地址
    output wire [DATA_WIDTH-1:0]     data_o      // 同步读输出数据（固定一拍延迟）
);

    // ========================================================================
    // 1. 局部参数与存储阵列定义（保留标准块 RAM 综合推断模板）
    // ========================================================================
    // ADDR_OFFSET 表示一个数据字的字节偏移位数，用于将字节地址转换为存储阵列索引
    localparam ADDR_OFFSET = $clog2(DATA_WIDTH / 8);

    // DEPTH 由字地址位数计算得到，使存储阵列容量随地址和数据宽度参数一起变化
    localparam DEPTH = (1 << (ADDR_WIDTH - ADDR_OFFSET));

    // mem_r 为纯 RTL 伪双端口存储阵列，不绑定特定平台综合属性
    logic [DATA_WIDTH-1:0]             mem_r [0:DEPTH-1];
    logic [ADDR_WIDTH-ADDR_OFFSET-1:0] rword_addr;  // 读端口字索引
    logic [ADDR_WIDTH-ADDR_OFFSET-1:0] wword_addr;  // 写端口字索引
    logic [DATA_WIDTH-1:0]             data_r;      // 同步读输出打拍寄存器

    initial begin
        // 未指定初始化镜像时，验证平台通过层次路径初始化 mem_r；
        // 此处不主动清零，避免 0 时刻并发 initial 块竞争擦除已加载镜像。
        if (INIT_MEM) begin
            $readmemh(INIT_FILE, mem_r);
        end
    end

    // ========================================================================
    // 2. 读写字地址换算与同步读写逻辑
    // ========================================================================
    assign rword_addr = raddr_i[ADDR_WIDTH-1:ADDR_OFFSET];
    assign wword_addr = waddr_i[ADDR_WIDTH-1:ADDR_OFFSET];

    // 仅在 we_i 有效时更新写地址对应的数据字，并逐字节应用写掩码
    always_ff @(posedge clk) begin
        if (we_i == 1'b1) begin
            for (int i = 0; i < DATA_WIDTH / 8; i++) begin
                if (we_mask_i[i]) begin
                    mem_r[wword_addr][i*8+:8] <= data_i[i*8+:8];
                end
            end
        end
    end

    // data_r 在时钟沿采样读地址对应的数据字，使 data_o 保持固定一拍同步读延迟
    always_ff @(posedge clk) begin
        data_r <= mem_r[rword_addr];
    end

    assign data_o = data_r;

endmodule

`default_nettype wire
