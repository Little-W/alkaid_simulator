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

// ============================================================================
// 模块名称：gnrl_dfflr
// 功能说明：带异步低有效复位与加载使能的基础 D 触发器
// ============================================================================
module gnrl_dfflr #(
    parameter DW = 32  // 数据位宽
) (
    input  wire          clk,    // 系统时钟
    input  wire          rst_n,  // 低有效异步复位

    input  wire          lden,   // 加载使能信号
    input  wire [DW-1:0] dnxt,   // 下一拍输入数据
    output wire [DW-1:0] qout    // 寄存输出数据
);

    // ========================================================================
    // 1. 内部状态寄存器与时序逻辑
    // ========================================================================
    logic [DW-1:0] qout_r;  // 打拍输出寄存器

    // 带异步低有效复位和加载使能的基础寄存器
    always_ff @(posedge clk or negedge rst_n) begin : DFFLR_PROC
        if (!rst_n) begin
            qout_r <= {DW{1'b0}};
        end else if (lden) begin
            qout_r <= #1 dnxt;
        end
    end

    // ========================================================================
    // 2. 输出连接
    // ========================================================================
    assign qout = qout_r;

endmodule

// ============================================================================
// 模块名称：gnrl_dfflr_dmux
// 功能说明：带异步低有效复位的显式 D 输入选择寄存器，适合保存较晚确定的窄控制状态；
//           更新条件由普通组合逻辑选择 D 输入，不直接驱动专用 CE 引脚，便于综合器局部复制
// ============================================================================
module gnrl_dfflr_dmux #(
    parameter DW = 32  // 数据位宽
) (
    input  wire          clk,    // 系统时钟
    input  wire          rst_n,  // 低有效异步复位

    input  wire          lden,   // 加载使能信号（经显式 D 端多路选择）
    input  wire [DW-1:0] dnxt,   // 下一拍输入数据
    output wire [DW-1:0] qout    // 寄存输出数据
);

    // ========================================================================
    // 1. 内部状态寄存器与时序逻辑
    // ========================================================================
    logic [DW-1:0] qout_r;  // 打拍输出寄存器

    // 使用显式保持值描述写入条件，接口与已有实例保持兼容
    always_ff @(posedge clk or negedge rst_n) begin : DFFLR_DMUX_PROC
        if (!rst_n) begin
            qout_r <= {DW{1'b0}};
        end else begin
            qout_r <= #1 (lden ? dnxt : qout_r);
        end
    end

    // ========================================================================
    // 2. 输出连接
    // ========================================================================
    assign qout = qout_r;

endmodule

// ============================================================================
// 模块名称：gnrl_dffl
// 功能说明：带加载使能、无复位的同步 D 触发器，适用于由独立 valid 位保护的流水线数据通路
// ============================================================================
module gnrl_dffl #(
    parameter DW = 32  // 数据位宽
) (
    input  wire          clk,   // 系统时钟

    input  wire          lden,  // 加载使能信号
    input  wire [DW-1:0] dnxt,  // 下一拍输入数据
    output wire [DW-1:0] qout   // 寄存输出数据
);

    // ========================================================================
    // 1. 内部状态寄存器与时序逻辑
    // ========================================================================
    logic [DW-1:0] qout_r;  // 打拍输出寄存器（无复位）

    // 仅带加载使能的同步寄存器，适用于无需复位的数据通路
    always_ff @(posedge clk) begin : DFFL_PROC
        if (lden) begin
            qout_r <= #1 dnxt;
        end
    end

    // ========================================================================
    // 2. 输出连接
    // ========================================================================
    assign qout = qout_r;

endmodule

// ============================================================================
// 模块名称：gnrl_dffl_dmux
// 功能说明：无复位的显式 D 输入选择寄存器，用于保存由有效位保护的数据通路字段；
//           较晚的背压条件留在普通数据逻辑中，不广播到专用 CE/置位/复位引脚
// ============================================================================
module gnrl_dffl_dmux #(
    parameter DW = 32  // 数据位宽
) (
    input  wire          clk,   // 系统时钟

    input  wire          lden,  // 加载使能信号（经显式 D 端多路选择）
    input  wire [DW-1:0] dnxt,  // 下一拍输入数据
    output wire [DW-1:0] qout   // 寄存输出数据
);

    // ========================================================================
    // 1. 内部状态寄存器与时序逻辑
    // ========================================================================
    logic [DW-1:0] qout_r;  // 打拍输出寄存器（无复位）

    // 同步寄存器的显式数据选择形式，功能与 gnrl_dffl 相同
    always_ff @(posedge clk) begin : DFFL_DMUX_PROC
        qout_r <= #1 (lden ? dnxt : qout_r);
    end

    // ========================================================================
    // 2. 输出连接
    // ========================================================================
    assign qout = qout_r;

endmodule

// ============================================================================
// 模块名称：gnrl_dff
// 功能说明：无加载使能的异步低有效复位 D 触发器，每个时钟上升沿无条件采样输入
// ============================================================================
module gnrl_dff #(
    parameter DW = 32  // 数据位宽
) (
    input  wire          clk,    // 系统时钟
    input  wire          rst_n,  // 低有效异步复位

    input  wire [DW-1:0] dnxt,   // 下一拍输入数据
    output wire [DW-1:0] qout    // 寄存输出数据
);

    // ========================================================================
    // 1. 内部状态寄存器与时序逻辑
    // ========================================================================
    logic [DW-1:0] qout_r;  // 打拍输出寄存器

    // 无加载使能的异步复位寄存器，时钟到达时总是采样输入
    always_ff @(posedge clk or negedge rst_n) begin : DFF_PROC
        if (!rst_n) begin
            qout_r <= {DW{1'b0}};
        end else begin
            qout_r <= #1 dnxt;
        end
    end

    // ========================================================================
    // 2. 输出连接
    // ========================================================================
    assign qout = qout_r;

endmodule

`default_nettype wire
