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
//   1. 完成 CSRRW/CSRRS/CSRRC（含立即数变体）的新值计算与写使能输出；
//   2. 当 ENABLE_SUPERVISOR=1 时，在执行级使用实时特权级 cur_priv_i 及
//      mstatus.TVM / mcounteren / scounteren 复核 CSR 访问合法性，若违规则
//      拉高 csr_illegal_o 并屏蔽 csr_we_o 与 csr_reg_we_o。
// ============================================================================
module exu_csr_unit #(
    parameter bit ENABLE_RV64       = 1'b0,            // RV64 模式使能
    parameter bit ENABLE_SUPERVISOR = `HAS_SUPERVISOR  // S/U 特权级检查使能
) (
    input  wire                        clk,                  // 时钟信号（组合单元保留接口）
    input  wire                        rst_n,                // 异步低有效复位（组合单元保留接口）
    input  wire                        req_csr_i,            // CSR 指令执行请求
    input  wire [`REG_DATA_WIDTH-1:0]  csr_op1_i,            // CSR 操作数（rs1 或零扩展 zimm）
    input  wire                        csr_csrrw_i,          // CSRRW/CSRRWI 标志
    input  wire                        csr_csrrs_i,          // CSRRS/CSRRSI 标志
    input  wire                        csr_csrrc_i,          // CSRRC/CSRRCI 标志
    input  wire [`REG_DATA_WIDTH-1:0]  csr_rdata_i,          // CSR 当前读出值
    input  wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,          // 当前指令提交编号
    input  wire                        csr_we_i,             // CSR 写使能输入
    input  wire                        csr_reg_we_i,         // 通用寄存器写使能输入
    input  wire [`BUS_ADDR_WIDTH-1:0]  csr_waddr_i,          // CSR 写地址输入
    input  wire [`REG_ADDR_WIDTH-1:0]  reg_waddr_i,          // 目的通用寄存器地址输入
    input  wire                        wb_ready_i,           // WBU 写回就绪信号
    input  wire                        int_assert_i,         // CLINT 中断/异常冲刷标志
    input  wire [1:0]                  cur_priv_i, // 当前特权级
    input  wire                        csr_mstatus_tvm_i,   // mstatus.TVM
    input  wire [2:0]                  csr_mcounteren_i,   // mcounteren[2:0]
    input  wire [2:0]                  csr_scounteren_i,   // scounteren[2:0]
    input  wire                        csr_seip_sw_i,      // mip.SEIP 软件可写位（供 CSRRS/CSRRC RMW 使用）
    output wire                        csr_stall_o,          // CSR 单元暂停请求（WBU 满时拉高）
    output wire [`REG_DATA_WIDTH-1:0]  csr_wdata_o,          // 计算后的 CSR 写数据
    output wire                        csr_we_o,             // 门控后的 CSR 写使能
    output wire [`BUS_ADDR_WIDTH-1:0]  csr_waddr_o,          // CSR 写地址输出
    output wire [`REG_DATA_WIDTH-1:0]  reg_wdata_o,          // 写回通用寄存器的旧 CSR 值
    output wire [`REG_ADDR_WIDTH-1:0]  reg_waddr_o,          // 目的通用寄存器地址输出
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,          // 提交编号透传输出
    output wire                        csr_reg_we_o,         // 门控后的通用寄存器写使能
    output wire                        csr_illegal_o         // EX 级实时 CSR 特权/门控违规标志
);

    // ========================================================================
    // 1. 保留端口吸收（避免未引用端口触发 lint 告警）
    //    注：预译码独热标志中 csr_csrrw_i/csr_csrrs_i 未命中时默认走 CSRRC 分支
    // ========================================================================
    logic unused_csr_unit_inputs;
    assign unused_csr_unit_inputs = clk ^ rst_n ^ csr_csrrc_i ^
                                    (^cur_priv_i) ^ csr_mstatus_tvm_i ^
                                    (^csr_mcounteren_i) ^ (^csr_scounteren_i) ^ csr_seip_sw_i;

    // 执行级实时 CSR 特权级与 TVM / counteren 检查
    logic [11:0] csr_addr_low;
    logic        csr_priv_viol;
    logic        csr_tvm_viol;
    logic        csr_is_cy;
    logic        csr_is_tm;
    logic        csr_is_ir;
    logic        csr_cnt_viol;
    logic        csr_illegal_int;

    assign csr_addr_low = csr_waddr_i[11:0];
    assign csr_priv_viol = ENABLE_SUPERVISOR && (cur_priv_i < csr_addr_low[9:8]);
    assign csr_tvm_viol  = ENABLE_SUPERVISOR && (cur_priv_i == `PRIV_S) &&
                           csr_mstatus_tvm_i && (csr_addr_low == `CSR_SATP);
    assign csr_is_cy     = (csr_addr_low == `CSR_CYCLE) ||
                           (!ENABLE_RV64 && (csr_addr_low == `CSR_CYCLEH));
    assign csr_is_tm     = (csr_addr_low == `CSR_TIME) ||
                           (!ENABLE_RV64 && (csr_addr_low == `CSR_TIMEH));
    assign csr_is_ir     = (csr_addr_low == `CSR_INSTRET) ||
                           (!ENABLE_RV64 && (csr_addr_low == `CSR_INSTRETH));
    assign csr_cnt_viol  = ENABLE_SUPERVISOR && (
        ((cur_priv_i == `PRIV_S) &&
         ((csr_is_cy && !csr_mcounteren_i[0]) ||
          (csr_is_tm && !csr_mcounteren_i[1]) ||
          (csr_is_ir && !csr_mcounteren_i[2]))) ||
        ((cur_priv_i == `PRIV_U) &&
         ((csr_is_cy && !(csr_mcounteren_i[0] && csr_scounteren_i[0])) ||
          (csr_is_tm && !(csr_mcounteren_i[1] && csr_scounteren_i[1])) ||
          (csr_is_ir && !(csr_mcounteren_i[2] && csr_scounteren_i[2]))))
    );
    assign csr_illegal_int = ENABLE_SUPERVISOR && req_csr_i &&
                             (csr_priv_viol || csr_tvm_viol || csr_cnt_viol);

    // 仅在有效 CSR 请求、未被中断取消且未发生特权违规时对外置位写使能
    logic csr_exec_en;
    assign csr_exec_en = req_csr_i && !int_assert_i && !csr_illegal_int;

    // RISC-V 特权规范 §3.1.9：读 mip 返回 seip_sw | seip_i（写回 rd），
    // 但 CSRRS/CSRRC 读-改-写仅使用软件可写位 seip_sw，忽略外部引脚 seip_i，
    // 避免在 PLIC seip_i==1 期间执行 csrs/csrc mip 误将 seip_sw 永久锁死为 1。
    logic [`REG_DATA_WIDTH-1:0] csr_rmw_rdata;
    always_comb begin
        csr_rmw_rdata = csr_rdata_i;
        if (ENABLE_SUPERVISOR && (csr_addr_low == `CSR_MIP)) begin
            csr_rmw_rdata[9] = csr_seip_sw_i;
        end
    end

    // 精简三选一 CSR 新值计算（CSRRW / CSRRS / CSRRC），去除多余零门控
    assign csr_wdata_o   = csr_csrrw_i ? csr_op1_i :
                           csr_csrrs_i ? (csr_rmw_rdata | csr_op1_i) :
                                         (csr_rmw_rdata & ~csr_op1_i);

    // 通用寄存器写回旧 CSR 值直接透传，由 csr_reg_we_o 门控有效性
    assign reg_wdata_o   = csr_rdata_i;
    assign csr_we_o      = csr_exec_en && csr_we_i;
    assign csr_reg_we_o  = csr_exec_en && csr_reg_we_i;
    assign csr_waddr_o   = csr_waddr_i;
    assign reg_waddr_o   = reg_waddr_i;
    assign commit_id_o   = commit_id_i;
    assign csr_stall_o   = req_csr_i && !csr_illegal_int && !wb_ready_i;
    assign csr_illegal_o = csr_illegal_int;

endmodule

`default_nettype wire
