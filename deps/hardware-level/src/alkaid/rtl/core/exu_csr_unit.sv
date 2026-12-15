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

`include "defines.svh"

// ============================================================================
// 模块名称：exu_csr_unit
// 功能说明：EXU 侧 CSR 组合执行单元
// 设计要点：
//   1. 接收译码级预译码的 CSR 操作独热标志（CSRRW/CSRRS/CSRRC，含立即数变体），
//      在单级组合数据通路内完成写回新值计算（覆盖写 / 按位置位 / 按位清零）。
//   2. 数据通路不做冗余零门控，写回有效性由 csr_we_o 与 csr_reg_we_o 统一受
//      req_csr_i 与 int_assert_i 门控，缩短关键路径并减少 LUT 开销。
// ============================================================================
module exu_csr_unit (
    input  wire                        clk,          // 时钟信号（组合单元保留接口）
    input  wire                        rst_n,        // 异步低有效复位（组合单元保留接口）
    input  wire                        req_csr_i,    // CSR 指令执行请求
    input  wire [`REG_DATA_WIDTH-1:0]  csr_op1_i,    // CSR 操作数（rs1 或零扩展 zimm）
    input  wire                        csr_csrrw_i,  // 预译码 CSRRW/CSRRWI 标志
    input  wire                        csr_csrrs_i,  // 预译码 CSRRS/CSRRSI 标志
    input  wire                        csr_csrrc_i,  // 预译码 CSRRC/CSRRCI 标志
    input  wire [`REG_DATA_WIDTH-1:0]  csr_rdata_i,  // CSR 当前读出值
    input  wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,  // 当前指令提交编号
    input  wire                        csr_we_i,     // CSR 写使能输入
    input  wire                        csr_reg_we_i, // 通用寄存器写使能输入
    input  wire [`BUS_ADDR_WIDTH-1:0]  csr_waddr_i,  // CSR 写地址输入
    input  wire [`REG_ADDR_WIDTH-1:0]  reg_waddr_i,  // 目的通用寄存器地址输入
    input  wire                        wb_ready_i,   // WBU 写回就绪信号
    input  wire                        int_assert_i, // CLINT 中断/异常冲刷标志
    output wire                        csr_stall_o,  // CSR 单元暂停请求（WBU 满时拉高）
    output wire [`REG_DATA_WIDTH-1:0]  csr_wdata_o,  // 计算后的 CSR 写数据
    output wire                        csr_we_o,     // 门控后的 CSR 写使能
    output wire [`BUS_ADDR_WIDTH-1:0]  csr_waddr_o,  // CSR 写地址输出
    output wire [`REG_DATA_WIDTH-1:0]  reg_wdata_o,  // 写回通用寄存器的旧 CSR 值
    output wire [`REG_ADDR_WIDTH-1:0]  reg_waddr_o,  // 目的通用寄存器地址输出
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,  // 提交编号透传输出
    output wire                        csr_reg_we_o  // 门控后的通用寄存器写使能
);

    // ========================================================================
    // 1. 保留端口吸收（避免未引用端口触发 lint 告警）
    //    注：预译码独热标志中 csr_csrrw_i/csr_csrrs_i 未命中时默认走 CSRRC 分支
    // ========================================================================
    logic unused_csr_unit_inputs;

    assign unused_csr_unit_inputs = clk ^ rst_n ^ csr_csrrc_i;

    // ========================================================================
    // 2. CSR 预译码新值计算与写使能门控
    // ========================================================================
    logic                       csr_exec_en;
    logic [`REG_DATA_WIDTH-1:0] csr_wdata_comb;

    // 仅在有效 CSR 请求且未被中断/异常冲刷取消时允许写使能生效
    assign csr_exec_en = req_csr_i && !int_assert_i;

    // 基于译码级预译码标志的三选一新值运算：
    //   - CSRRW/CSRRWI：直接写入 csr_op1_i
    //   - CSRRS/CSRRSI：原值与 csr_op1_i 按位或（置位）
    //   - CSRRC/CSRRCI：原值与 ~csr_op1_i 按位与（清零）
    assign csr_wdata_comb =
        csr_csrrw_i ? csr_op1_i :
        csr_csrrs_i ? (csr_rdata_i | csr_op1_i) :
                      (csr_rdata_i & ~csr_op1_i);

    // ========================================================================
    // 3. 输出驱动（数据与地址直接透传，有效性由使能信号统一门控）
    // ========================================================================
    assign csr_wdata_o  = csr_wdata_comb;
    assign reg_wdata_o  = csr_rdata_i;
    assign csr_we_o     = csr_exec_en && csr_we_i;
    assign csr_reg_we_o = csr_exec_en && csr_reg_we_i;
    assign csr_waddr_o  = csr_waddr_i;
    assign reg_waddr_o  = reg_waddr_i;
    assign commit_id_o  = commit_id_i;
    assign csr_stall_o  = req_csr_i && !wb_ready_i;

endmodule

`default_nettype wire
