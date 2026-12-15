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

`timescale 1 ns / 1 ps
`include "defines.svh"

// ============================================================================
// 模块名称: clint
// 功能描述: 核心本地中断控制器（Core Local Interruptor）
//           1. 接收同步异常（ECALL/EBREAK/非法指令/非对齐/访问异常/页错误）、
//              MRET/SRET 及 M/S 态外部、定时器、软件中断请求；
//           2. 在 ENABLE_SUPERVISOR=1 时实现 RISC-V M/S/U 异常/中断委托
//              （medeleg/mideleg）、中断使能优先级裁决、SRET/MRET 特权级切换
//              与 mstatus.MPRV 硬件清零；
//           3. 驱动多拍 CSR 状态机写回 M/S 异常寄存器，并输出跳转脉冲与目标 PC；
//           4. 例化 clint_swi 提供 AXI4-Full 映射的 msip/mtime/mtimecmp 寄存器。
// ============================================================================
`default_nettype none

module clint #(
    parameter int PIPELINE_STAGES   = 5,                // 流水线级数（3/4/5）
    parameter bit ENABLE_SUPERVISOR = `HAS_SUPERVISOR   // S/U 特权级与异常委托使能
) (
    input  wire                                clk,
    input  wire                                rst_n,

    // 来自 IDU/Core 的指令与系统操作信息
    input  wire [`INST_ADDR_WIDTH-1:0]         inst_addr_i,
    input  wire [ `REG_DATA_WIDTH-1:0]         inst_data_i,          // 非法指令编码内容
    input  wire                                inst_valid_i,         // 指令有效标志
    input  wire                                inst_len_2_i,         // 压缩指令（2 字节）标志

    // 来自 EXU 的跳转与原子忙状态
    input  wire                                jump_flag_i,
    input  wire [`INST_ADDR_WIDTH-1:0]         jump_addr_i,
    input  wire                                atom_opt_busy_i,      // 记分牌/原子操作忙标志

    // 同步异常与系统指令请求
    input  wire                                sys_op_ecall_i,
    input  wire                                sys_op_ebreak_i,
    input  wire                                sys_op_mret_i,
    input  wire                                illegal_inst_i,
    input  wire                                misaligned_load_i,
    input  wire                                misaligned_store_i,
    input  wire                                misaligned_fetch_i,

    // 外部中断输入（来自 PLIC M 态上下文）
    input  wire                                ext_int_req_i,

    // 来自控制单元的停顿标志
    input  wire [   `CU_BUS_WIDTH-1:0]         stall_flag_i,

    // 来自 CSR 的机器态关键寄存器
    input  wire [ `REG_DATA_WIDTH-1:0]         data_i,
    input  wire [ `REG_DATA_WIDTH-1:0]         csr_mtvec,
    input  wire [ `REG_DATA_WIDTH-1:0]         csr_mepc,
    input  wire [ `REG_DATA_WIDTH-1:0]         csr_mstatus,
    input  wire [ `REG_DATA_WIDTH-1:0]         csr_mie,

    // EXU 停顿标志
    input  wire                                exu_stall_i,
    // EXU/WBU 在途 CSR 写期间阻塞异步中断采样，消除 CSR 关中断生效前的 2 拍竞争窗口
    input  wire                                csr_irq_hold_i,

    // 监管态与 MMU 异常扩展输入（带默认值以兼容现有 M-only SoC 顶层）
    input  wire [1:0]                          cur_priv_i,    // 当前特权级
    input  wire                                sys_op_sret_i,       // SRET 指令请求
    input  wire                                inst_access_fault_i,       // 取指访问异常（原因码 1）
    input  wire                                load_access_fault_i,       // 加载访问异常（原因码 5）
    input  wire                                store_access_fault_i,       // 存储/AMO 访问异常（原因码 7）
    input  wire                                inst_page_fault_i,       // 取指页错误（原因码 12）
    input  wire                                load_page_fault_i,       // 加载页错误（原因码 13）
    input  wire                                store_page_fault_i,       // 存储/AMO 页错误（原因码 15）
    input  wire [ `REG_DATA_WIDTH-1:0]         fault_addr_i,  // 访问/页错误地址（写入 xtval）
    input  wire [ `REG_DATA_WIDTH-1:0]         csr_stvec,  // stvec 监管异常向量基址
    input  wire [ `REG_DATA_WIDTH-1:0]         csr_sepc,  // sepc 监管异常返回地址
    input  wire [ `REG_DATA_WIDTH-1:0]         csr_medeleg,  // medeleg 同步异常委托寄存器
    input  wire [ `REG_DATA_WIDTH-1:0]         csr_mideleg,  // mideleg 中断委托寄存器
    input  wire [ `REG_DATA_WIDTH-1:0]         csr_mip,  // mip 中断挂起视图

    // 输出到 CSR 的写入接口与特权级更新接口
    output wire                                we_o,
    output wire [ `BUS_ADDR_WIDTH-1:0]         waddr_o,
    output wire [ `BUS_ADDR_WIDTH-1:0]         raddr_o,
    output wire [ `REG_DATA_WIDTH-1:0]         data_o,
    output wire                                priv_we_o,            // 特权级写使能
    output wire [1:0]                          priv_next_o,          // 下一特权级
    output wire [63:0]                         mtime_o,              // 64 位实时计数器（供 CSR time 使用）
    output wire                                timer_irq_o,          // 机器定时器中断挂起（供 mip.MTIP 使用）
    output wire                                soft_irq_o,           // 机器软件中断挂起（供 mip.MSIP 使用）

    // 输出到 EXU/IFU 的中断跳转与断言信号
    output wire [`INST_ADDR_WIDTH-1:0]         int_addr_o,
    output wire                                int_jump_o,
    output wire                                int_assert_o,

    // clint_swi 的 AXI4-Full 从接口
    input  wire                                S_AXI_ACLK,
    input  wire                                S_AXI_ARESETN,
    input  wire [   `BUS_ID_WIDTH-1:0]         S_AXI_AWID,
    input  wire [  `CLINT_AXI_ADDR_WIDTH-1:0]  S_AXI_AWADDR,
    input  wire [7:0]                          S_AXI_AWLEN,
    input  wire [2:0]                          S_AXI_AWSIZE,
    input  wire [1:0]                          S_AXI_AWBURST,
    input  wire                                S_AXI_AWLOCK,
    input  wire [3:0]                          S_AXI_AWCACHE,
    input  wire [2:0]                          S_AXI_AWPROT,
    input  wire [3:0]                          S_AXI_AWQOS,
    input  wire                                S_AXI_AWVALID,
    output wire                                S_AXI_AWREADY,
    input  wire [  `CLINT_AXI_DATA_WIDTH-1:0]  S_AXI_WDATA,
    input  wire [(`CLINT_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                                S_AXI_WLAST,
    input  wire                                S_AXI_WVALID,
    output wire                                S_AXI_WREADY,
    output wire [   `BUS_ID_WIDTH-1:0]         S_AXI_BID,
    output wire [1:0]                          S_AXI_BRESP,
    output wire                                S_AXI_BVALID,
    input  wire                                S_AXI_BREADY,
    input  wire [   `BUS_ID_WIDTH-1:0]         S_AXI_ARID,
    input  wire [  `CLINT_AXI_ADDR_WIDTH-1:0]  S_AXI_ARADDR,
    input  wire [7:0]                          S_AXI_ARLEN,
    input  wire [2:0]                          S_AXI_ARSIZE,
    input  wire [1:0]                          S_AXI_ARBURST,
    input  wire                                S_AXI_ARLOCK,
    input  wire [3:0]                          S_AXI_ARCACHE,
    input  wire [2:0]                          S_AXI_ARPROT,
    input  wire [3:0]                          S_AXI_ARQOS,
    input  wire                                S_AXI_ARVALID,
    output wire                                S_AXI_ARREADY,
    output wire [   `BUS_ID_WIDTH-1:0]         S_AXI_RID,
    output wire [  `CLINT_AXI_DATA_WIDTH-1:0]  S_AXI_RDATA,
    output wire [1:0]                          S_AXI_RRESP,
    output wire                                S_AXI_RLAST,
    output wire                                S_AXI_RVALID,
    input  wire                                S_AXI_RREADY
);

    localparam bit SUP_EN = ENABLE_SUPERVISOR;

    // 吸收未直接使用端口，避免 Verilator lint 警告
    logic unused_clint_inputs;
    assign unused_clint_inputs = (^stall_flag_i) ^ (^data_i) ^ S_AXI_ACLK ^ S_AXI_ARESETN ^
                                 (^csr_stvec) ^ (^csr_sepc) ^ (^csr_medeleg) ^
                                 (^csr_mideleg) ^ (^csr_mip) ^ (^fault_addr_i) ^
                                 (^cur_priv_i) ^ sys_op_sret_i ^
                                 inst_access_fault_i ^ load_access_fault_i ^ store_access_fault_i ^
                                 inst_page_fault_i ^ load_page_fault_i ^ store_page_fault_i;

    // ------------------------------------------------------------------------
    // 1. 中断/异常 CSR 写回状态机定义
    // ------------------------------------------------------------------------
    typedef enum logic [6:0] {
        S_INT_IDLE         = 7'b0000001,
        S_INT_MEPC         = 7'b0001000,
        S_INT_MSTATUS      = 7'b0010000,
        S_INT_MTVAL        = 7'b0100000,
        S_INT_MCAUSE       = 7'b1000000,
        S_INT_MSTATUS_MRET = 7'b0000011,
        S_INT_MSTATUS_SRET = 7'b0000101
    } int_state_e;

    int_state_e int_state;

    // 恢复 PC 三路候选寄存器与进入异常时的特权级锁存
    logic [`INST_ADDR_WIDTH-1:0] saved_inst_pc;
    logic [`INST_ADDR_WIDTH-1:0] saved_next_pc;
    logic [`INST_ADDR_WIDTH-1:0] saved_jump_pc;
    logic [1:0]                  trap_priv_r;

    // 单比特异常与中断原因采样寄存器
    logic cause_ecall_r;
    logic cause_ebreak_r;
    logic cause_misaligned_load_r;
    logic cause_misaligned_store_r;
    logic cause_illegal_inst_r;
    logic cause_inst_access_fault_r;
    logic cause_load_access_fault_r;
    logic cause_store_access_fault_r;
    logic cause_inst_page_fault_r;
    logic cause_load_page_fault_r;
    logic cause_store_page_fault_r;
    logic cause_ext_irq_r;
    logic cause_timer_irq_r;
    logic cause_soft_irq_r;
    logic cause_sext_irq_r;
    logic cause_stimer_irq_r;
    logic cause_ssoft_irq_r;

    // 待处理异常 / MRET / SRET 锁存标志
    logic misaligned_fetch_pending_q;
    logic other_trap_pending_q;
    logic mret_pending_q;
    logic sret_pending_q;

    logic cause_misaligned_fetch_r;
    assign cause_misaligned_fetch_r = misaligned_fetch_pending_q;

    // ECALL 原因码按特权级映射（U=8, S=9, M=11）
    logic [3:0] ecall_cause_code;
    assign ecall_cause_code =
        !SUP_EN                ? 4'd11 :
        (trap_priv_r == `PRIV_U) ? 4'd8  :
        (trap_priv_r == `PRIV_S) ? 4'd9  : 4'd11;

    // 异常/中断优先级编码（严格遵循 RISC-V 特权规范优先级：
    // 异常优先于中断；中断按 MEI > MSI > MTI > SEI > SSI > STI）
    logic cause_exception_r;
    logic cause_interrupt_r;
    logic [3:0] cause_code_r;
    logic [`REG_DATA_WIDTH-1:0] cause;

    assign cause_exception_r = cause_inst_page_fault_r || cause_inst_access_fault_r ||
                               cause_misaligned_fetch_r || cause_illegal_inst_r ||
                               cause_ebreak_r || cause_ecall_r ||
                               cause_misaligned_load_r || cause_load_access_fault_r ||
                               cause_load_page_fault_r ||
                               cause_misaligned_store_r || cause_store_access_fault_r ||
                               cause_store_page_fault_r;
    assign cause_interrupt_r = !cause_exception_r &&
                               (cause_ext_irq_r || cause_soft_irq_r || cause_timer_irq_r ||
                                cause_sext_irq_r || cause_ssoft_irq_r || cause_stimer_irq_r);
    assign cause_code_r =
        cause_inst_page_fault_r    ? 4'd12 :
        cause_inst_access_fault_r  ? 4'd1  :
        cause_misaligned_fetch_r   ? 4'd0  :
        cause_illegal_inst_r       ? 4'd2  :
        cause_ebreak_r             ? 4'd3  :
        cause_ecall_r              ? ecall_cause_code :
        cause_misaligned_load_r    ? 4'd4  :
        cause_load_access_fault_r  ? 4'd5  :
        cause_load_page_fault_r    ? 4'd13 :
        cause_misaligned_store_r   ? 4'd6  :
        cause_store_access_fault_r ? 4'd7  :
        cause_store_page_fault_r   ? 4'd15 :
        cause_ext_irq_r            ? 4'd11 :
        cause_soft_irq_r           ? 4'd3  :
        cause_timer_irq_r          ? 4'd7  :
        cause_sext_irq_r           ? 4'd9  :
        cause_ssoft_irq_r          ? 4'd1  :
        cause_stimer_irq_r         ? 4'd5  : 4'd0;
    assign cause = {cause_interrupt_r, {(`REG_DATA_WIDTH-5){1'b0}}, cause_code_r};

    // 异常/中断委托至 S 模式判定（仅在原特权级非 M 态且对应 deleg 位为 1 时委托）
    logic [15:0] mideleg_lo16;
    logic [15:0] medeleg_lo16;
    assign mideleg_lo16 = csr_mideleg[15:0];
    assign medeleg_lo16 = csr_medeleg[15:0];
    logic trap_to_s;
    assign trap_to_s = SUP_EN && (trap_priv_r != `PRIV_M) &&
                       (cause_interrupt_r ? mideleg_lo16[cause_code_r] : medeleg_lo16[cause_code_r]);

    logic                       jump_flag_r;
    logic [`REG_DATA_WIDTH-1:0] mtval_reg;

    // ------------------------------------------------------------------------
    // 2. 中断使能与事件有效判定
    // ------------------------------------------------------------------------
    logic timer_irq;
    logic soft_irq;
    assign timer_irq_o = timer_irq;
    assign soft_irq_o  = soft_irq;

    logic global_int_en;
    logic m_irq_global_en;
    logic s_irq_global_en;
    logic take_mei;
    logic take_msi;
    logic take_mti;
    logic take_sei;
    logic take_ssi;
    logic take_sti;

    assign global_int_en   = (csr_mstatus[3] == 1'b1);
    // RISC-V 特权规范：目标为 M 态的中断在 S/U 态恒使能，在 M 态受 mstatus.MIE 门控；
    // 目标为 S 态的中断在 U 态恒使能，在 S 态受 sstatus.SIE 门控，在 M 态恒禁止。
    assign m_irq_global_en = SUP_EN ? ((cur_priv_i != `PRIV_M) || csr_mstatus[3]) : global_int_en;
    assign s_irq_global_en = SUP_EN && ((cur_priv_i == `PRIV_U) ||
                                        ((cur_priv_i == `PRIV_S) && csr_mstatus[1]));

    assign take_mei = (ext_int_req_i & csr_mie[11]) && m_irq_global_en;
    assign take_msi = (soft_irq      & csr_mie[3])  && m_irq_global_en;
    assign take_mti = (timer_irq     & csr_mie[7])  && m_irq_global_en;
    assign take_sei = SUP_EN && (csr_mip[9] & csr_mie[9]) &&
                      (csr_mideleg[9] ? s_irq_global_en : m_irq_global_en);
    assign take_ssi = SUP_EN && (csr_mip[1] & csr_mie[1]) &&
                      (csr_mideleg[1] ? s_irq_global_en : m_irq_global_en);
    assign take_sti = SUP_EN && (csr_mip[5] & csr_mie[5]) &&
                      (csr_mideleg[5] ? s_irq_global_en : m_irq_global_en);

    logic other_exception_req;
    logic fetch_fault_req;
    logic int_env_valid;
    logic int_req;
    logic misaligned_fetch_valid;
    logic fetch_fault_valid;
    logic other_exception_valid;
    logic int_valid;
    logic mret_req_valid;
    logic sret_req_valid;

    assign fetch_fault_req        = SUP_EN && (inst_access_fault_i || inst_page_fault_i);
    assign other_exception_req    = sys_op_ecall_i || sys_op_ebreak_i || illegal_inst_i ||
                                    misaligned_load_i || misaligned_store_i ||
                                    (SUP_EN && (load_access_fault_i || store_access_fault_i ||
                                                load_page_fault_i   || store_page_fault_i));
    assign int_env_valid          = !atom_opt_busy_i;
    assign int_req                = take_mei | take_msi | take_mti | take_sei | take_ssi | take_sti;
    assign misaligned_fetch_valid = misaligned_fetch_i && !exu_stall_i;
    assign fetch_fault_valid      = fetch_fault_req && !exu_stall_i;
    assign other_exception_valid  = other_exception_req && !exu_stall_i && inst_valid_i;
    assign mret_req_valid         = sys_op_mret_i && !exu_stall_i && inst_valid_i;
    assign sret_req_valid         = SUP_EN && sys_op_sret_i && !exu_stall_i && inst_valid_i;
    // 禁止异步中断与 MRET/SRET、同步异常或在途 CSR 写同拍抢占：
    // 既防止中断将 mepc/sepc 误锁存为 MRET/SRET 之后的顺序 PC，也避免在 CSR 关中断写回前误触发中断
    assign int_valid              = int_req && int_env_valid && !exu_stall_i && !csr_irq_hold_i && inst_valid_i &&
                                    !mret_req_valid && !sret_req_valid &&
                                    !other_exception_req && !fetch_fault_req && !misaligned_fetch_i;

    logic [`INST_ADDR_WIDTH-1:0] saved_pc;
    assign saved_pc = cause[`REG_DATA_WIDTH-1] ?
                      (jump_flag_r ? saved_jump_pc : saved_next_pc) :
                      saved_inst_pc;

    logic trap_pending_q;
    logic pending_any_q;
    logic clint_state_idle;
    logic clint_idle;
    logic pending_release;
    logic int_assert_q;

    assign trap_pending_q   = misaligned_fetch_pending_q || other_trap_pending_q;
    assign pending_any_q    = trap_pending_q || mret_pending_q || sret_pending_q;
    assign clint_state_idle = (int_state == S_INT_IDLE);
    assign clint_idle       = clint_state_idle && !pending_any_q;
    // 异常/中断/MRET/SRET 进入待处理态后，恢复 PC 与异常原因已锁存且 int_assert_o 已屏蔽后续发射，
    // pending_release 仅需等待在途原子/写缓冲排空，彻底与 jump_flag_i 解耦。
    assign pending_release  = int_assert_q && !atom_opt_busy_i;
    assign int_assert_o     = int_assert_q;

    // ------------------------------------------------------------------------
    // 3. 上下文与待处理状态寄存
    // ------------------------------------------------------------------------
    // 32+32 分段进位选择计算顺序下一 PC（避免 64 位行波进位链进入 clint 关键路径）
    logic [`INST_ADDR_WIDTH-1:0] saved_next_pc_comb;
    generate
        if (`INST_ADDR_WIDTH == 64) begin : gen_saved_next_pc_64
            logic [32:0] npc_lo_sum;
            logic [31:0] npc_hi_inc;
            assign npc_lo_sum         = {1'b0, inst_addr_i[31:0]} + (inst_len_2_i ? 33'd2 : 33'd4);
            assign npc_hi_inc         = inst_addr_i[63:32] + 32'd1;
            assign saved_next_pc_comb = {npc_lo_sum[32] ? npc_hi_inc : inst_addr_i[63:32], npc_lo_sum[31:0]};
        end else begin : gen_saved_next_pc_32
            assign saved_next_pc_comb = inst_addr_i + (inst_len_2_i ? `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4);
        end
    endgenerate
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            saved_inst_pc <= `ZeroWord;
            saved_next_pc <= `ZeroWord;
            saved_jump_pc <= `ZeroWord;
            jump_flag_r   <= 1'b0;
            trap_priv_r   <= `PRIV_M;
        end else if (clint_idle) begin
            saved_inst_pc <= inst_addr_i;
            saved_next_pc <= saved_next_pc_comb;
            saved_jump_pc <= jump_addr_i;
            jump_flag_r   <= jump_flag_i;
            trap_priv_r   <= SUP_EN ? cur_priv_i : `PRIV_M;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            misaligned_fetch_pending_q <= 1'b0;
            other_trap_pending_q       <= 1'b0;
        end else if (clint_idle) begin
            misaligned_fetch_pending_q <= misaligned_fetch_valid;
            other_trap_pending_q       <= fetch_fault_valid || other_exception_valid || int_valid;
        end else if ((int_state == S_INT_MCAUSE) ||
                     (int_state == S_INT_MSTATUS_MRET) ||
                     (int_state == S_INT_MSTATUS_SRET)) begin
            misaligned_fetch_pending_q <= 1'b0;
            other_trap_pending_q       <= 1'b0;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mret_pending_q <= 1'b0;
            sret_pending_q <= 1'b0;
        end else if (clint_idle) begin
            mret_pending_q <= mret_req_valid;
            sret_pending_q <= sret_req_valid;
        end else if (pending_release) begin
            mret_pending_q <= 1'b0;
            sret_pending_q <= 1'b0;
        end
    end

    // 寄存 int_assert_o（与 clint_state_idle && pending_any_q 周期级严格等价），
    // 消除高扇出中断冲刷信号发射端 2 级 LUT 延迟，缓解 CLINT->Core->BPU 关键路径
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            int_assert_q <= 1'b0;
        end else if (clint_idle) begin
            int_assert_q <= misaligned_fetch_valid || fetch_fault_valid ||
                            other_exception_valid || int_valid ||
                            mret_req_valid || sret_req_valid;
        end else if (pending_release) begin
            int_assert_q <= 1'b0;
        end
    end

    // 中断/异常写回状态机跳转
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            int_state <= S_INT_IDLE;
        end else begin
            case (int_state)
                S_INT_IDLE: begin
                    if (pending_release) begin
                        if (trap_pending_q) begin
                            int_state <= S_INT_MEPC;
                        end else if (SUP_EN && sret_pending_q) begin
                            int_state <= S_INT_MSTATUS_SRET;
                        end else begin
                            int_state <= S_INT_MSTATUS_MRET;
                        end
                    end else begin
                        int_state <= S_INT_IDLE;
                    end
                end
                S_INT_MEPC:         int_state <= S_INT_MSTATUS;
                // 陷入时无条件更新 mtval/stval（clint_idle 已对中断/ecall/ebreak 等将 mtval_reg 清零）
                S_INT_MSTATUS:      int_state <= S_INT_MTVAL;
                S_INT_MTVAL:        int_state <= S_INT_MCAUSE;
                S_INT_MCAUSE:       int_state <= S_INT_IDLE;
                S_INT_MSTATUS_MRET: int_state <= S_INT_IDLE;
                S_INT_MSTATUS_SRET: int_state <= S_INT_IDLE;
                default:            int_state <= S_INT_IDLE;
            endcase
        end
    end

    // 异常/中断原因位采样
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cause_ecall_r              <= 1'b0;
            cause_ebreak_r             <= 1'b0;
            cause_misaligned_load_r    <= 1'b0;
            cause_misaligned_store_r   <= 1'b0;
            cause_illegal_inst_r       <= 1'b0;
            cause_inst_access_fault_r  <= 1'b0;
            cause_load_access_fault_r  <= 1'b0;
            cause_store_access_fault_r <= 1'b0;
            cause_inst_page_fault_r    <= 1'b0;
            cause_load_page_fault_r    <= 1'b0;
            cause_store_page_fault_r   <= 1'b0;
            cause_ext_irq_r            <= 1'b0;
            cause_timer_irq_r          <= 1'b0;
            cause_soft_irq_r           <= 1'b0;
            cause_sext_irq_r           <= 1'b0;
            cause_stimer_irq_r         <= 1'b0;
            cause_ssoft_irq_r          <= 1'b0;
        end else if (clint_idle) begin
            cause_ecall_r              <= sys_op_ecall_i;
            cause_ebreak_r             <= sys_op_ebreak_i;
            cause_misaligned_load_r    <= misaligned_load_i;
            cause_misaligned_store_r   <= misaligned_store_i;
            cause_illegal_inst_r       <= illegal_inst_i;
            cause_inst_access_fault_r  <= SUP_EN && inst_access_fault_i;
            cause_load_access_fault_r  <= SUP_EN && load_access_fault_i;
            cause_store_access_fault_r <= SUP_EN && store_access_fault_i;
            cause_inst_page_fault_r    <= SUP_EN && inst_page_fault_i;
            cause_load_page_fault_r    <= SUP_EN && load_page_fault_i;
            cause_store_page_fault_r   <= SUP_EN && store_page_fault_i;
            cause_ext_irq_r            <= take_mei;
            cause_timer_irq_r          <= take_mti;
            cause_soft_irq_r           <= take_msi;
            cause_sext_irq_r           <= take_sei;
            cause_stimer_irq_r         <= take_sti;
            cause_ssoft_irq_r          <= take_ssi;
        end
    end

    // 保存异常附加值（mtval / stval）
    // 上游 core_top 已为取指页/访问异常直接提供精确 fault_addr_i（含跨页 PC+2），
    // 消除 64 位 (fault_addr_i != 0) 6 级 CARRY4 比较链，将 mtval_reg 输入压缩至 <= 2 级 LUT
    logic mtval_sel_fault_addr;
    logic mtval_sel_inst_data;

    assign mtval_sel_fault_addr =
        SUP_EN && (inst_page_fault_i || inst_access_fault_i ||
                   (!illegal_inst_i &&
                    (load_page_fault_i || store_page_fault_i ||
                     load_access_fault_i || store_access_fault_i ||
                     misaligned_load_i || misaligned_store_i ||
                     misaligned_fetch_i)));
    assign mtval_sel_inst_data =
        illegal_inst_i && !(SUP_EN && (inst_page_fault_i || inst_access_fault_i));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mtval_reg <= `ZeroWord;
        end else if (clint_idle) begin
            mtval_reg <= mtval_sel_fault_addr ? fault_addr_i :
                         mtval_sel_inst_data  ? inst_data_i  :
                                                `ZeroWord;
        end
    end

    // ------------------------------------------------------------------------
    // 4. CSR 写端口与特权级更新输出
    // ------------------------------------------------------------------------
    logic                       we_q;
    logic [11:0]                waddr_r;
    logic [`REG_DATA_WIDTH-1:0] data_q;
    logic                       priv_we_q;
    logic [1:0]                 priv_next_q;

    assign we_o        = we_q;
    assign waddr_o     = {{(`BUS_ADDR_WIDTH-12){1'b0}}, waddr_r};
    assign raddr_o     = `ZeroWord;
    assign data_o      = data_q;
    assign priv_we_o   = SUP_EN ? priv_we_q   : 1'b0;
    assign priv_next_o = SUP_EN ? priv_next_q : `PRIV_M;

    // 预计算 M/S 异常入口与 MRET/SRET 的 mstatus 下一态
    logic [`REG_DATA_WIDTH-1:0] mstatus_on_mtrap;
    logic [`REG_DATA_WIDTH-1:0] mstatus_on_strap;
    logic [`REG_DATA_WIDTH-1:0] mstatus_on_mret;
    logic [`REG_DATA_WIDTH-1:0] mstatus_on_sret;
    logic [1:0]                 mret_target_priv;
    logic [1:0]                 sret_target_priv;

    assign mret_target_priv = csr_mstatus[12:11];
    assign sret_target_priv = {1'b0, csr_mstatus[8]};

    always_comb begin
        // M 态异常入口：MPP <= trap_priv_r, MPIE <= MIE, MIE <= 0
        mstatus_on_mtrap       = csr_mstatus;
        mstatus_on_mtrap[7]    = csr_mstatus[3];
        mstatus_on_mtrap[3]    = 1'b0;
        if (SUP_EN) begin
            mstatus_on_mtrap[12:11] = trap_priv_r;
        end

        // S 态异常入口：SPP <= trap_priv_r[0], SPIE <= SIE, SIE <= 0
        mstatus_on_strap       = csr_mstatus;
        mstatus_on_strap[8]    = trap_priv_r[0];
        mstatus_on_strap[5]    = csr_mstatus[1];
        mstatus_on_strap[1]    = 1'b0;

        // MRET：MIE <= MPIE, MPIE <= 1, MPP <= U(00), 若返回特权级 != M 则清零 MPRV
        mstatus_on_mret        = csr_mstatus;
        mstatus_on_mret[3]     = csr_mstatus[7];
        mstatus_on_mret[7]     = 1'b1;
        if (SUP_EN) begin
            mstatus_on_mret[12:11] = `PRIV_U;
            if (mret_target_priv != `PRIV_M) begin
                mstatus_on_mret[17] = 1'b0;
            end
        end

        // SRET：SIE <= SPIE, SPIE <= 1, SPP <= 0, 硬件清零 MPRV
        mstatus_on_sret        = csr_mstatus;
        mstatus_on_sret[1]     = csr_mstatus[5];
        mstatus_on_sret[5]     = 1'b1;
        mstatus_on_sret[8]     = 1'b0;
        mstatus_on_sret[17]    = 1'b0;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            we_q        <= `WriteDisable;
            waddr_r     <= 12'd0;
            data_q      <= `ZeroWord;
            priv_we_q   <= 1'b0;
            priv_next_q <= `PRIV_M;
        end else begin
            priv_we_q <= 1'b0;
            case (int_state)
                S_INT_MEPC: begin
                    we_q    <= `WriteEnable;
                    waddr_r <= trap_to_s ? `CSR_SEPC : `CSR_MEPC;
                    data_q  <= saved_pc;
                end
                S_INT_MSTATUS: begin
                    we_q        <= `WriteEnable;
                    waddr_r     <= `CSR_MSTATUS;
                    data_q      <= trap_to_s ? mstatus_on_strap : mstatus_on_mtrap;
                    priv_we_q   <= SUP_EN;
                    priv_next_q <= trap_to_s ? `PRIV_S : `PRIV_M;
                end
                S_INT_MTVAL: begin
                    we_q    <= `WriteEnable;
                    waddr_r <= trap_to_s ? `CSR_STVAL : `CSR_MTVAL;
                    data_q  <= mtval_reg;
                end
                S_INT_MCAUSE: begin
                    we_q    <= `WriteEnable;
                    waddr_r <= trap_to_s ? `CSR_SCAUSE : `CSR_MCAUSE;
                    data_q  <= cause;
                end
                S_INT_MSTATUS_MRET: begin
                    we_q        <= `WriteEnable;
                    waddr_r     <= `CSR_MSTATUS;
                    data_q      <= mstatus_on_mret;
                    priv_we_q   <= SUP_EN;
                    priv_next_q <= mret_target_priv;
                end
                S_INT_MSTATUS_SRET: begin
                    we_q        <= `WriteEnable;
                    waddr_r     <= `CSR_MSTATUS;
                    data_q      <= mstatus_on_sret;
                    priv_we_q   <= SUP_EN;
                    priv_next_q <= sret_target_priv;
                end
                default: begin
                    we_q <= `WriteDisable;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // 5. 异常/中断跳转脉冲与目标地址输出（按流水级数 generate 分离并支持 mtvec/stvec）
    // ------------------------------------------------------------------------
    logic [`INST_ADDR_WIDTH-1:0] active_tvec;
    logic [`INST_ADDR_WIDTH-1:0] trap_vector_addr;
    logic [`INST_ADDR_WIDTH-1:0] release_target_addr;
    logic [`INST_ADDR_WIDTH-1:0] int_addr_q;
    logic                        int_jump_q;

    assign active_tvec = trap_to_s ? csr_stvec : csr_mtvec;
    assign trap_vector_addr =
        (cause_interrupt_r && (active_tvec[1:0] == 2'b01)) ?
            ({active_tvec[`INST_ADDR_WIDTH-1:2], 2'b00} +
             {{(`INST_ADDR_WIDTH-6){1'b0}}, cause_code_r, 2'b00}) :
            {active_tvec[`INST_ADDR_WIDTH-1:2], 2'b00};
    assign release_target_addr =
        trap_pending_q ? trap_vector_addr :
        ((SUP_EN && sret_pending_q) ? csr_sepc : csr_mepc);

    assign int_addr_o = int_addr_q;
    assign int_jump_o = int_jump_q;

    generate
        if (PIPELINE_STAGES >= 4) begin : gen_int_jump_deep_pipe
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    int_jump_q <= `INT_DEASSERT;
                    int_addr_q <= `ZeroWord;
                end else if (pending_release) begin
                    int_jump_q <= 1'b0;
                    int_addr_q <= release_target_addr;
                end else if ((int_state == S_INT_MCAUSE) ||
                             (int_state == S_INT_MSTATUS_MRET) ||
                             (int_state == S_INT_MSTATUS_SRET)) begin
                    int_jump_q <= 1'b1;
                end else begin
                    int_jump_q <= `INT_DEASSERT;
                    // 四级和五级在状态机完成前保留已经保存的目标地址
                    if (int_state == S_INT_IDLE) begin
                        int_addr_q <= `ZeroWord;
                    end
                end
            end
        end else begin : gen_int_jump_stage3
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    int_jump_q <= `INT_DEASSERT;
                    int_addr_q <= `ZeroWord;
                end else if (pending_release) begin
                    int_jump_q <= 1'b1;
                    int_addr_q <= release_target_addr;
                end else begin
                    int_jump_q <= `INT_DEASSERT;
                    int_addr_q <= `ZeroWord;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 6. 定时器与软件中断 AXI4-Full 从端实例化
    // ------------------------------------------------------------------------
    clint_swi #(
        .C_S_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(`CLINT_AXI_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(`CLINT_AXI_ADDR_WIDTH)
    ) u_clint_swi (
        .S_AXI_ACLK   (clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWID   (S_AXI_AWID),
        .S_AXI_AWADDR (S_AXI_AWADDR),
        .S_AXI_AWLEN  (S_AXI_AWLEN),
        .S_AXI_AWSIZE (S_AXI_AWSIZE),
        .S_AXI_AWBURST(S_AXI_AWBURST),
        .S_AXI_AWLOCK (S_AXI_AWLOCK),
        .S_AXI_AWCACHE(S_AXI_AWCACHE),
        .S_AXI_AWPROT (S_AXI_AWPROT),
        .S_AXI_AWQOS  (S_AXI_AWQOS),
        .S_AXI_AWVALID(S_AXI_AWVALID),
        .S_AXI_AWREADY(S_AXI_AWREADY),
        .S_AXI_WDATA  (S_AXI_WDATA),
        .S_AXI_WSTRB  (S_AXI_WSTRB),
        .S_AXI_WLAST  (S_AXI_WLAST),
        .S_AXI_WVALID (S_AXI_WVALID),
        .S_AXI_WREADY (S_AXI_WREADY),
        .S_AXI_BID    (S_AXI_BID),
        .S_AXI_BRESP  (S_AXI_BRESP),
        .S_AXI_BVALID (S_AXI_BVALID),
        .S_AXI_BREADY (S_AXI_BREADY),
        .S_AXI_ARID   (S_AXI_ARID),
        .S_AXI_ARADDR (S_AXI_ARADDR),
        .S_AXI_ARLEN  (S_AXI_ARLEN),
        .S_AXI_ARSIZE (S_AXI_ARSIZE),
        .S_AXI_ARBURST(S_AXI_ARBURST),
        .S_AXI_ARLOCK (S_AXI_ARLOCK),
        .S_AXI_ARCACHE(S_AXI_ARCACHE),
        .S_AXI_ARPROT (S_AXI_ARPROT),
        .S_AXI_ARQOS  (S_AXI_ARQOS),
        .S_AXI_ARVALID(S_AXI_ARVALID),
        .S_AXI_ARREADY(S_AXI_ARREADY),
        .S_AXI_RID    (S_AXI_RID),
        .S_AXI_RDATA  (S_AXI_RDATA),
        .S_AXI_RRESP  (S_AXI_RRESP),
        .S_AXI_RLAST  (S_AXI_RLAST),
        .S_AXI_RVALID (S_AXI_RVALID),
        .S_AXI_RREADY (S_AXI_RREADY),
        .timer_irq    (timer_irq),
        .soft_irq     (soft_irq),
        .mtime_o      (mtime_o)
    );

endmodule

`default_nettype wire
