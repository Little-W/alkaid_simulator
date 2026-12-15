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

// ============================================================================
// 模块名称：csr
// 功能说明：控制与状态寄存器（CSR）模块
//   1. 为 EXU 提供单周期 CSR 读写端口，并维护上一拍 EXU 写回前递历史及别名
//      寄存器（mstatus/sstatus、mie/sie、mip/sip）同拍写前递；
//   2. 为 CLINT 提供专用硬件异常寄存器写通道（支持 M 态 mepc/mstatus/mtval/
//      mcause 及 S 态 sepc/scause/stval）与特权级更新端口；
//   3. 当 ENABLE_SUPERVISOR=1 时，完整实现 RISC-V M/S/U 特权级状态机、
//      mstatus/sstatus、medeleg/mideleg、mie/sie、mip/sip、stvec/sepc/scause/
//      stval/sscratch/scounteren/senvcfg/menvcfg、satp(Sv39 WARL)、最小 PMP
//      (pmpcfg0, pmpaddr0..3) 及基于外部 mtime_i 的 time/timeh 计数器；
//   4. 当 ENABLE_SUPERVISOR=0 时，保持原有纯 M 模式 RV32/RV64 行为与面积不变。
// ============================================================================
`default_nettype none

module csr #(
    parameter bit ENABLE_RV64       = 1'b0,             // RV64 模式使能（0: RV32 含高 32 位计数器；1: RV64 64 位单计数器）
    parameter bit ENABLE_SUPERVISOR = `HAS_SUPERVISOR   // S/U 特权级与监管态 CSR 使能
) (
    input  wire                            clk,               // 时钟信号
    input  wire                            rst_n,             // 异步低有效复位

    // 来自 EXU/WBU 的 CSR 读写端口
    input  wire                            we_i,              // EXU CSR 写使能
    input  wire [`BUS_ADDR_WIDTH-1:0]      raddr_i,           // EXU CSR 读地址（低 12 位有效）
    input  wire [`CSR_READ_SEL_WIDTH-1:0]  rsel_i,            // 预译码 CSR 读选择编码
    input  wire [`BUS_ADDR_WIDTH-1:0]      waddr_i,           // EXU CSR 写地址（低 12 位有效）
    input  wire [`REG_DATA_WIDTH-1:0]      data_i,            // EXU CSR 写数据

    // 来自 CLINT 的异常处理 CSR 写端口
    input  wire                            clint_we_i,        // CLINT CSR 写使能
    input  wire [`BUS_ADDR_WIDTH-1:0]      clint_raddr_i,     // CLINT CSR 读地址（保留接口，当前未使用）
    input  wire [`BUS_ADDR_WIDTH-1:0]      clint_waddr_i,     // CLINT CSR 写地址（低 12 位有效）
    input  wire [`REG_DATA_WIDTH-1:0]      clint_data_i,      // CLINT CSR 写数据

    // 来自 CLINT 的特权级更新端口（ENABLE_SUPERVISOR=1 时生效）
    input  wire                            clint_priv_we_i,    // CLINT 特权级更新使能
    input  wire [1:0]                      clint_priv_next_i, // CLINT 下一特权级

    // 外部实时计数器与硬件中断挂起输入（ENABLE_SUPERVISOR=1 时生效）
    input  wire [63:0]                     mtime_i,   // 来自 CLINT 的 64 位 mtime
    input  wire                            meip_i,    // 机器外部中断挂起（PLIC）
    input  wire                            mtip_i,    // 机器定时器中断挂起（CLINT）
    input  wire                            msip_i,    // 机器软件中断挂起（CLINT）
    input  wire                            seip_i,    // 监管外部中断挂起（PLIC）

    input  wire                            inst_valid_i,      // 指令退休有效脉冲（驱动 minstret 递增）

    // 输出到 CLINT 的 CSR 状态直连端口
    output wire [`REG_DATA_WIDTH-1:0]      clint_data_o,      // CLINT CSR 读数据（CLINT 直读专用端口，恒为 0）
    output wire [`REG_DATA_WIDTH-1:0]      clint_csr_mtvec,   // mtvec 异常向量基址
    output wire [`REG_DATA_WIDTH-1:0]      clint_csr_mepc,    // mepc 异常返回地址
    output wire [`REG_DATA_WIDTH-1:0]      clint_csr_mstatus, // mstatus 机器状态寄存器
    output wire [`REG_DATA_WIDTH-1:0]      clint_csr_mie,     // mie 中断使能寄存器
    output wire [`REG_DATA_WIDTH-1:0]      clint_csr_stvec,   // stvec 监管异常向量基址
    output wire [`REG_DATA_WIDTH-1:0]      clint_csr_sepc,    // sepc 监管异常返回地址
    output wire [`REG_DATA_WIDTH-1:0]      clint_csr_medeleg, // medeleg 同步异常委托寄存器
    output wire [`REG_DATA_WIDTH-1:0]      clint_csr_mideleg, // mideleg 中断委托寄存器
    output wire [`REG_DATA_WIDTH-1:0]      clint_csr_mip,     // mip 中断挂起视图

    // 输出到流水线与 MMU 的特权级及关键 CSR 字段
    output wire [1:0]                      cur_priv_o,        // 当前特权级（2'b11=M, 2'b01=S, 2'b00=U）
    output wire [`REG_DATA_WIDTH-1:0]      csr_satp_o,        // satp 地址翻译与保护寄存器
    output wire                            csr_mstatus_mprv_o,// mstatus.MPRV
    output wire [1:0]                      csr_mstatus_mpp_o, // mstatus.MPP
    output wire                            csr_mstatus_sum_o, // mstatus.SUM
    output wire                            csr_mstatus_mxr_o, // mstatus.MXR
    output wire                            csr_mstatus_tvm_o, // mstatus.TVM
    output wire                            csr_mstatus_tw_o,  // mstatus.TW
    output wire                            csr_mstatus_tsr_o, // mstatus.TSR
    output wire [2:0]                      csr_mcounteren_o,  // mcounteren[2:0]
    output wire [2:0]                      csr_scounteren_o,  // scounteren[2:0]
    output wire                            csr_seip_sw_o,     // mip.SEIP 软件可写位（含同拍前递，供 CSRRS/CSRRC RMW 使用）

    // 输出到 EXU 的 CSR 读数据
    output wire [`REG_DATA_WIDTH-1:0]      data_o             // EXU CSR 读数据（含同拍及上一拍写前递）
);

    // ------------------------------------------------------------------------
    // 1. 内部寄存器声明与常量掩码（保留仿真探针信号名：cycle/cycleh/mcycle/minstret 等）
    // ------------------------------------------------------------------------
    localparam bit SUP_EN = ENABLE_SUPERVISOR;

    // mstatus / sstatus / medeleg / mideleg / mie 掩码定义
    // mstatus 可写位：SIE(1), MIE(3), SPIE(5), MPIE(7), SPP(8), MPP(12:11),
    //                 MPRV(17), SUM(18), MXR(19), TVM(20), TW(21), TSR(22)
    localparam logic [`REG_DATA_WIDTH-1:0] MSTATUS_WMASK =
        `REG_DATA_WIDTH'h007E_19AA;
    // sstatus 可写位：SIE(1), SPIE(5), SPP(8), SUM(18), MXR(19)
    localparam logic [`REG_DATA_WIDTH-1:0] SSTATUS_WMASK =
        `REG_DATA_WIDTH'h000C_0122;
    // medeleg 可写位：支持异常码 0..9, 12, 13, 15（bit 11 ECALL-M 不可委托）
    localparam logic [`REG_DATA_WIDTH-1:0] MEDELEG_WMASK =
        `REG_DATA_WIDTH'h0000_B3FF;
    // mideleg 可写位：SSIP(1), STIP(5), SEIP(9)
    localparam logic [`REG_DATA_WIDTH-1:0] MIDELEG_WMASK =
        `REG_DATA_WIDTH'h0000_0222;
    // mie 可写位：SSIE(1), MSIE(3), STIE(5), MTIE(7), SEIE(9), MEIE(11)
    localparam logic [`REG_DATA_WIDTH-1:0] MIE_WMASK =
        `REG_DATA_WIDTH'h0000_0AAA;

    logic [`REG_DATA_WIDTH-1:0] mcycle;       // 周期计数器低位（RV64 下为全 64 位）
    logic [`REG_DATA_WIDTH-1:0] mcycleh;      // 周期计数器高位（仅 RV32 有效）
    logic [`REG_DATA_WIDTH-1:0] cycle;        // cycle 只读别名（仿真探针保留名）
    logic [`REG_DATA_WIDTH-1:0] cycleh;       // cycleh 只读别名（仿真探针保留名）
    logic [`REG_DATA_WIDTH-1:0] minstret;     // 退休指令计数器低位
    logic [`REG_DATA_WIDTH-1:0] minstreth;    // 退休指令计数器高位（仅 RV32 有效）
    logic [`REG_DATA_WIDTH-1:0] time_val;     // time 读值（SUP_EN 时来自外部 mtime_i）
    logic [`REG_DATA_WIDTH-1:0] timeh_val;    // timeh 读值（仅 RV32 有效）

    logic [`REG_DATA_WIDTH-1:0] mtvec;        // M 态异常入口地址寄存器
    logic [`REG_DATA_WIDTH-1:0] mcause;       // M 态异常原因寄存器
    logic [`REG_DATA_WIDTH-1:0] mepc;         // M 态异常程序计数器
    logic [`REG_DATA_WIDTH-1:0] mie;          // 机器中断使能寄存器
    logic [`REG_DATA_WIDTH-1:0] mstatus;      // 机器状态寄存器（存储基体）
    logic [`REG_DATA_WIDTH-1:0] mscratch;     // 机器临时寄存器
    logic [`REG_DATA_WIDTH-1:0] mtval;        // 机器异常附加值寄存器
    logic [`REG_DATA_WIDTH-1:0] medeleg;      // 同步异常委托寄存器（仅 S 模式启用）
    logic [`REG_DATA_WIDTH-1:0] mideleg;      // 中断委托寄存器（仅 S 模式启用）

    // S 模式与虚拟内存 / PMP 寄存器（仅 ENABLE_SUPERVISOR=1 时例化触发器）
    logic [1:0]                 cur_priv;     // 当前特权级（复位为 M 态 2'b11）
    logic [`REG_DATA_WIDTH-1:0] stvec;        // S 态异常入口地址寄存器
    logic [`REG_DATA_WIDTH-1:0] sscratch;     // S 态临时寄存器
    logic [`REG_DATA_WIDTH-1:0] sepc;         // S 态异常程序计数器
    logic [`REG_DATA_WIDTH-1:0] scause;       // S 态异常原因寄存器
    logic [`REG_DATA_WIDTH-1:0] stval;        // S 态异常附加值寄存器
    logic [`REG_DATA_WIDTH-1:0] satp;         // 地址翻译与保护寄存器
    logic [2:0]                 scounteren_bits; // scounteren 有效位 [2:0]
    logic                       seip_sw;      // mip.SEIP 软件可写位
    logic                       stip_sw;      // mip.STIP 软件可写位
    logic                       ssip_sw;      // mip.SSIP 软件可写位
    logic [`REG_DATA_WIDTH-1:0] pmpcfg0;      // 最小 PMP 配置寄存器 0
    logic [`REG_DATA_WIDTH-1:0] pmpaddr0;     // 最小 PMP 地址寄存器 0
    logic [`REG_DATA_WIDTH-1:0] pmpaddr1;     // 最小 PMP 地址寄存器 1
    logic [`REG_DATA_WIDTH-1:0] pmpaddr2;     // 最小 PMP 地址寄存器 2
    logic [`REG_DATA_WIDTH-1:0] pmpaddr3;     // 最小 PMP 地址寄存器 3

    logic [2:0]                 mcounteren_bits;     // mcounteren 有效位 [2:0]
    logic [2:0]                 mcountinhibit_bits;  // mcountinhibit 有效位 [2:0]

    // 只读常量 CSR（SUP_EN=1 时自动置位 misa.S 与 misa.U）
    localparam logic MISA_S_BIT = SUP_EN ? 1'b1 : `MISA_S_SUPPORT;
    localparam logic MISA_U_BIT = SUP_EN ? 1'b1 : `MISA_U_SUPPORT;
    localparam logic [`REG_DATA_WIDTH-1:0] MISA_VAL = {
        `MISA_MXL,
        {(`REG_DATA_WIDTH - 28){1'b0}},
        `MISA_Z_SUPPORT,
        `MISA_Y_SUPPORT,
        `MISA_X_SUPPORT,
        `MISA_W_SUPPORT,
        `MISA_V_SUPPORT,
        MISA_U_BIT,
        `MISA_T_SUPPORT,
        MISA_S_BIT,
        `MISA_R_SUPPORT,
        `MISA_Q_SUPPORT,
        `MISA_P_SUPPORT,
        `MISA_O_SUPPORT,
        `MISA_N_SUPPORT,
        `MISA_M_SUPPORT,
        `MISA_L_SUPPORT,
        `MISA_K_SUPPORT,
        `MISA_J_SUPPORT,
        `MISA_I_SUPPORT,
        `MISA_H_SUPPORT,
        `MISA_G_SUPPORT,
        `MISA_F_SUPPORT,
        `MISA_E_SUPPORT,
        `MISA_D_SUPPORT,
        `MISA_C_SUPPORT,
        `MISA_B_SUPPORT,
        `MISA_A_SUPPORT
    };

    logic [`REG_DATA_WIDTH-1:0] mcounteren;
    logic [`REG_DATA_WIDTH-1:0] scounteren;
    logic [`REG_DATA_WIDTH-1:0] mcountinhibit;
    assign mcounteren    = {{(`REG_DATA_WIDTH - 3){1'b0}}, mcounteren_bits};
    assign scounteren    = {{(`REG_DATA_WIDTH - 3){1'b0}}, scounteren_bits};
    assign mcountinhibit = {{(`REG_DATA_WIDTH - 3){1'b0}}, mcountinhibit_bits};

    // 截断为 12 位标准 CSR 地址，消除高位未使用比较逻辑
    logic [`CSR_ADDR_WIDTH-1:0] exu_raddr;
    logic [`CSR_ADDR_WIDTH-1:0] exu_waddr;
    logic [`CSR_ADDR_WIDTH-1:0] clint_waddr;
    assign exu_raddr   = raddr_i[`CSR_ADDR_WIDTH-1:0];
    assign exu_waddr   = waddr_i[`CSR_ADDR_WIDTH-1:0];
    assign clint_waddr = clint_waddr_i[`CSR_ADDR_WIDTH-1:0];

    // 显式吸收保留未用的高位地址、CLINT 读地址及配置关闭时的可选输入，避免 lint 警告
    logic unused_csr_signals;
    assign unused_csr_signals = (^raddr_i[`BUS_ADDR_WIDTH-1:`CSR_ADDR_WIDTH]) ^
                                (^waddr_i[`BUS_ADDR_WIDTH-1:`CSR_ADDR_WIDTH]) ^
                                (^clint_waddr_i[`BUS_ADDR_WIDTH-1:`CSR_ADDR_WIDTH]) ^
                                (^clint_raddr_i) ^
                                clint_priv_we_i ^ (^clint_priv_next_i) ^
                                (^mtime_i) ^ meip_i ^ mtip_i ^ msip_i ^ seip_i;

    // ------------------------------------------------------------------------
    // 2. mstatus / sstatus / mip / sip / satp 视图与 WARL 规范化函数
    // ------------------------------------------------------------------------
    // RV64/RV32 兼容掩码常量（避免 RV32 下静态位选越界）
    localparam logic [`REG_DATA_WIDTH-1:0] MSTATUS_XL_MASK  = ENABLE_RV64 ?
        `REG_DATA_WIDTH'(64'h0000_000F_0000_0000) : `REG_DATA_WIDTH'(32'h0);
    localparam logic [`REG_DATA_WIDTH-1:0] MSTATUS_XL_VAL   = ENABLE_RV64 ?
        `REG_DATA_WIDTH'(64'h0000_000A_0000_0000) : `REG_DATA_WIDTH'(32'h0);
    localparam logic [`REG_DATA_WIDTH-1:0] SSTATUS_UXL_MASK = ENABLE_RV64 ?
        `REG_DATA_WIDTH'(64'h0000_0003_0000_0000) : `REG_DATA_WIDTH'(32'h0);
    localparam logic [`REG_DATA_WIDTH-1:0] SSTATUS_UXL_VAL  = ENABLE_RV64 ?
        `REG_DATA_WIDTH'(64'h0000_0002_0000_0000) : `REG_DATA_WIDTH'(32'h0);
    localparam logic [`REG_DATA_WIDTH-1:0] PMPADDR_MASK     = ENABLE_RV64 ?
        `REG_DATA_WIDTH'(64'h003F_FFFF_FFFF_FFFF) : `REG_DATA_WIDTH'(32'hFFFF_FFFF);

    // 规范化 mstatus 写入值（含 RV64 只读 UXL/SXL=2'b10 及 MPP WARL 规则）
    function automatic logic [`REG_DATA_WIDTH-1:0] normalize_mstatus(
        input logic [`REG_DATA_WIDTH-1:0] value
    );
        logic [`REG_DATA_WIDTH-1:0] norm_val;
        begin
            if (SUP_EN) begin
                norm_val = value & MSTATUS_WMASK;
                // MPP 为 WARL：不支持 2'b10，钳位为 2'b00 (U)
                if (norm_val[12:11] == 2'b10) begin
                    norm_val[12:11] = 2'b00;
                end
                // RV64 下 UXL[33:32]=2'b10, SXL[35:34]=2'b10 只读硬连线
                if (ENABLE_RV64) begin
                    norm_val = (norm_val & ~MSTATUS_XL_MASK) | MSTATUS_XL_VAL;
                end
            end else begin
                norm_val = value;
                if (!MISA_S_BIT && !MISA_U_BIT) begin
                    norm_val[12:11] = 2'b11;
                end
            end
            normalize_mstatus = norm_val;
        end
    endfunction

    // 由 mstatus 派生 sstatus 读视图
    function automatic logic [`REG_DATA_WIDTH-1:0] extract_sstatus(
        input logic [`REG_DATA_WIDTH-1:0] mstatus_val
    );
        logic [`REG_DATA_WIDTH-1:0] s_val;
        begin
            s_val = mstatus_val & SSTATUS_WMASK;
            if (SUP_EN && ENABLE_RV64) begin
                s_val = (s_val & ~SSTATUS_UXL_MASK) | SSTATUS_UXL_VAL; // UXL = 64-bit RO
            end
            extract_sstatus = s_val;
        end
    endfunction

    // 规范化 mstatus 读视图（确保复位后首拍即反映 RV64 UXL/SXL=2'b10）
    logic [`REG_DATA_WIDTH-1:0] mstatus_view;
    logic [`REG_DATA_WIDTH-1:0] sstatus_view;
    always_comb begin
        mstatus_view = mstatus;
        if (SUP_EN && ENABLE_RV64) begin
            mstatus_view = (mstatus_view & ~MSTATUS_XL_MASK) | MSTATUS_XL_VAL;
        end
        sstatus_view = SUP_EN ? extract_sstatus(mstatus_view) : `ZeroWord;
    end

    // mip / sip 实时组合视图
    logic [`REG_DATA_WIDTH-1:0] mip_view;
    logic [`REG_DATA_WIDTH-1:0] sip_view;
    logic [`REG_DATA_WIDTH-1:0] sie_view;
    always_comb begin
        mip_view = `ZeroWord;
        if (SUP_EN) begin
            mip_view[11] = meip_i;
            mip_view[9]  = seip_sw | seip_i;
            mip_view[7]  = mtip_i;
            mip_view[5]  = stip_sw;
            mip_view[3]  = msip_i;
            mip_view[1]  = ssip_sw;
        end
        sip_view = SUP_EN ? (mip_view & mideleg) : `ZeroWord;
        sie_view = SUP_EN ? (mie & mideleg) : `ZeroWord;
    end

    // ------------------------------------------------------------------------
    // 3. EXU 与 CLINT 写地址译码
    // ------------------------------------------------------------------------
    logic exu_we_active;
    logic clint_we_active;
    assign exu_we_active   = (we_i == `WriteEnable);
    assign clint_we_active = (clint_we_i == `WriteEnable);

    // EXU 写命中译码
    logic exu_wr_mcycle;
    logic exu_wr_mcycleh;
    logic exu_wr_minstret;
    logic exu_wr_minstreth;
    logic exu_wr_mtvec;
    logic exu_wr_mcause;
    logic exu_wr_mepc;
    logic exu_wr_mie;
    logic exu_wr_mstatus;
    logic exu_wr_mscratch;
    logic exu_wr_mtval;
    logic exu_wr_mcountinhibit;
    logic exu_wr_medeleg;
    logic exu_wr_mideleg;
    logic exu_wr_mcounteren;
    logic exu_wr_mip;
    logic exu_wr_sstatus;
    logic exu_wr_sie;
    logic exu_wr_stvec;
    logic exu_wr_scounteren;
    logic exu_wr_sscratch;
    logic exu_wr_sepc;
    logic exu_wr_scause;
    logic exu_wr_stval;
    logic exu_wr_sip;
    logic exu_wr_satp;
    logic exu_wr_pmpcfg0;
    logic exu_wr_pmpaddr0;
    logic exu_wr_pmpaddr1;
    logic exu_wr_pmpaddr2;
    logic exu_wr_pmpaddr3;

    assign exu_wr_mcycle        = exu_we_active && (exu_waddr == `CSR_MCYCLE);
    assign exu_wr_mcycleh       = !ENABLE_RV64 && exu_we_active && (exu_waddr == `CSR_MCYCLEH);
    assign exu_wr_minstret      = exu_we_active && (exu_waddr == `CSR_MINSTRET);
    assign exu_wr_minstreth     = !ENABLE_RV64 && exu_we_active && (exu_waddr == `CSR_MINSTRETH);
    assign exu_wr_mtvec         = exu_we_active && (exu_waddr == `CSR_MTVEC);
    assign exu_wr_mcause        = exu_we_active && (exu_waddr == `CSR_MCAUSE);
    assign exu_wr_mepc          = exu_we_active && (exu_waddr == `CSR_MEPC);
    assign exu_wr_mie           = exu_we_active && (exu_waddr == `CSR_MIE);
    assign exu_wr_mstatus       = exu_we_active && (exu_waddr == `CSR_MSTATUS);
    assign exu_wr_mscratch      = exu_we_active && (exu_waddr == `CSR_MSCRATCH);
    assign exu_wr_mtval         = exu_we_active && (exu_waddr == `CSR_MTVAL);
    assign exu_wr_mcountinhibit = exu_we_active && (exu_waddr == `CSR_MCOUNTINHIBIT);
    assign exu_wr_medeleg       = (SUP_EN || MISA_S_BIT) && exu_we_active && (exu_waddr == `CSR_MEDELEG);
    assign exu_wr_mideleg       = (SUP_EN || MISA_S_BIT) && exu_we_active && (exu_waddr == `CSR_MIDELEG);
    assign exu_wr_mcounteren    = (SUP_EN || MISA_S_BIT || MISA_U_BIT) && exu_we_active &&
                                  (exu_waddr == `CSR_MCOUNTEREN);
    assign exu_wr_mip           = SUP_EN && exu_we_active && (exu_waddr == `CSR_MIP);
    assign exu_wr_sstatus       = SUP_EN && exu_we_active && (exu_waddr == `CSR_SSTATUS);
    assign exu_wr_sie           = SUP_EN && exu_we_active && (exu_waddr == `CSR_SIE);
    assign exu_wr_stvec         = SUP_EN && exu_we_active && (exu_waddr == `CSR_STVEC);
    assign exu_wr_scounteren    = SUP_EN && exu_we_active && (exu_waddr == `CSR_SCOUNTEREN);
    assign exu_wr_sscratch      = SUP_EN && exu_we_active && (exu_waddr == `CSR_SSCRATCH);
    assign exu_wr_sepc          = SUP_EN && exu_we_active && (exu_waddr == `CSR_SEPC);
    assign exu_wr_scause        = SUP_EN && exu_we_active && (exu_waddr == `CSR_SCAUSE);
    assign exu_wr_stval         = SUP_EN && exu_we_active && (exu_waddr == `CSR_STVAL);
    assign exu_wr_satp          = SUP_EN && ENABLE_RV64 && exu_we_active && (exu_waddr == `CSR_SATP);
    assign exu_wr_sip           = SUP_EN && exu_we_active && (exu_waddr == `CSR_SIP);
    assign exu_wr_pmpcfg0       = SUP_EN && exu_we_active && (exu_waddr == `CSR_PMPCFG0);
    assign exu_wr_pmpaddr0      = SUP_EN && exu_we_active && (exu_waddr == `CSR_PMPADDR0);
    assign exu_wr_pmpaddr1      = SUP_EN && exu_we_active && (exu_waddr == `CSR_PMPADDR1);
    assign exu_wr_pmpaddr2      = SUP_EN && exu_we_active && (exu_waddr == `CSR_PMPADDR2);
    assign exu_wr_pmpaddr3      = SUP_EN && exu_we_active && (exu_waddr == `CSR_PMPADDR3);

    // CLINT 写译码：支持 M 态 4 寄存器与 S 态 3 寄存器（sepc/scause/stval）
    logic clint_wr_mepc;
    logic clint_wr_mstatus;
    logic clint_wr_mtval;
    logic clint_wr_mcause;
    logic clint_wr_sepc;
    logic clint_wr_scause;
    logic clint_wr_stval;

    assign clint_wr_mepc    = clint_we_active && (clint_waddr == `CSR_MEPC);
    assign clint_wr_mstatus = clint_we_active && (clint_waddr == `CSR_MSTATUS);
    assign clint_wr_mtval   = clint_we_active && (clint_waddr == `CSR_MTVAL);
    assign clint_wr_mcause  = clint_we_active && (clint_waddr == `CSR_MCAUSE);
    assign clint_wr_sepc    = SUP_EN && clint_we_active && (clint_waddr == `CSR_SEPC);
    assign clint_wr_scause  = SUP_EN && clint_we_active && (clint_waddr == `CSR_SCAUSE);
    assign clint_wr_stval   = SUP_EN && clint_we_active && (clint_waddr == `CSR_STVAL);

    // satp 写合法性检查（RV64 Sv39：仅允许 MODE=0(Bare) 或 MODE=8(Sv39)，其余整次写忽略）
    logic                       satp_write_legal;
    logic [`REG_DATA_WIDTH-1:0] satp_write_val;
    generate
        if (SUP_EN && ENABLE_RV64) begin : gen_satp_warl_rv64
            logic [3:0] satp_mode_in;
            assign satp_mode_in     = data_i[63:60];
            assign satp_write_legal = (satp_mode_in == 4'd0) || (satp_mode_in == 4'd8);
            // ASID 有效 8 位 [51:44]，高 8 位 [59:52] 硬连线为 0，PPN 为 [43:0]
            assign satp_write_val   = {satp_mode_in, 8'h00, data_i[51:44], data_i[43:0]};
        end else begin : gen_satp_warl_disabled
            assign satp_write_legal = 1'b0;
            assign satp_write_val   = `ZeroWord;
        end
    endgenerate

    // pmpaddr 掩码（RV64 下低 54 位有效，RV32 下全 32 位有效）
    function automatic logic [`REG_DATA_WIDTH-1:0] normalize_pmpaddr(
        input logic [`REG_DATA_WIDTH-1:0] value
    );
        logic [`REG_DATA_WIDTH-1:0] p_val;
        begin
            p_val = value & PMPADDR_MASK;
            normalize_pmpaddr = p_val;
        end
    endfunction

    // 各寄存器下一拍写值计算（同步用于寄存器更新与同拍读前递）
    localparam bit C_EXT_EN = `MISA_C_SUPPORT;

    logic [`REG_DATA_WIDTH-1:0] mstatus_exu_next;
    logic [`REG_DATA_WIDTH-1:0] mstatus_clint_next;
    logic [`REG_DATA_WIDTH-1:0] mie_exu_next;
    logic [`REG_DATA_WIDTH-1:0] medeleg_exu_next;
    logic [`REG_DATA_WIDTH-1:0] mideleg_exu_next;
    logic [`REG_DATA_WIDTH-1:0] mtvec_exu_next;
    logic [`REG_DATA_WIDTH-1:0] mepc_exu_next;
    logic [`REG_DATA_WIDTH-1:0] mepc_clint_next;
    logic [`REG_DATA_WIDTH-1:0] stvec_exu_next;
    logic [`REG_DATA_WIDTH-1:0] sepc_exu_next;
    logic [`REG_DATA_WIDTH-1:0] sepc_clint_next;
    logic                       seip_sw_next;
    logic                       stip_sw_next;
    logic                       ssip_sw_next;
    logic [`REG_DATA_WIDTH-1:0] mip_next_view;

    assign mstatus_exu_next   = exu_wr_mstatus ? normalize_mstatus(data_i) :
                                (exu_wr_sstatus ?
                                    normalize_mstatus((mstatus_view & ~SSTATUS_WMASK) | (data_i & SSTATUS_WMASK)) :
                                    mstatus_view);
    assign mstatus_clint_next = normalize_mstatus(clint_data_i);

    assign mie_exu_next       = exu_wr_mie ? (SUP_EN ? (data_i & MIE_WMASK) : data_i) :
                                (exu_wr_sie ? ((mie & ~mideleg) | (data_i & mideleg & MIE_WMASK)) : mie);

    assign medeleg_exu_next   = SUP_EN ? (data_i & MEDELEG_WMASK) : data_i;
    assign mideleg_exu_next   = SUP_EN ? (data_i & MIDELEG_WMASK) : data_i;
    // mtvec/stvec WARL：屏蔽保留模式位 bit[1]，仅支持 Direct(00) 与 Vectored(01)
    assign mtvec_exu_next     = {data_i[`REG_DATA_WIDTH-1:2], 1'b0, data_i[0]};
    assign stvec_exu_next     = {data_i[`REG_DATA_WIDTH-1:2], 1'b0, data_i[0]};
    // mepc/sepc 对齐掩码：支持 C 扩展时清零 bit[0]，否则清零 bit[1:0]
    assign mepc_exu_next      = C_EXT_EN ? {data_i[`REG_DATA_WIDTH-1:1], 1'b0} :
                                           {data_i[`REG_DATA_WIDTH-1:2], 2'b00};
    assign mepc_clint_next    = C_EXT_EN ? {clint_data_i[`REG_DATA_WIDTH-1:1], 1'b0} :
                                           {clint_data_i[`REG_DATA_WIDTH-1:2], 2'b00};
    assign sepc_exu_next      = C_EXT_EN ? {data_i[`REG_DATA_WIDTH-1:1], 1'b0} :
                                           {data_i[`REG_DATA_WIDTH-1:2], 2'b00};
    assign sepc_clint_next    = C_EXT_EN ? {clint_data_i[`REG_DATA_WIDTH-1:1], 1'b0} :
                                           {clint_data_i[`REG_DATA_WIDTH-1:2], 2'b00};

    // mip/sip 软件可写挂起位下一态
    assign seip_sw_next = exu_wr_mip ? data_i[9] : seip_sw;
    assign stip_sw_next = exu_wr_mip ? data_i[5] : stip_sw;
    assign ssip_sw_next = exu_wr_mip ? data_i[1] :
                          ((exu_wr_sip && mideleg[1]) ? data_i[1] : ssip_sw);

    always_comb begin
        mip_next_view = `ZeroWord;
        if (SUP_EN) begin
            mip_next_view[11] = meip_i;
            mip_next_view[9]  = seip_sw_next | seip_i;
            mip_next_view[7]  = mtip_i;
            mip_next_view[5]  = stip_sw_next;
            mip_next_view[3]  = msip_i;
            mip_next_view[1]  = ssip_sw_next;
        end
    end

    // EXU/CLINT 规范化写数据（用于非别名寄存器的同拍及上一拍前递）
    logic [`REG_DATA_WIDTH-1:0] csr_exu_write_data;
    logic [`REG_DATA_WIDTH-1:0] csr_clint_write_data;

    // 采用扁平 case(exu_waddr) 替代长 if/else-if 优先级链，压缩 EXU 写回前递组合深度
    always_comb begin
        csr_exu_write_data = data_i;
        if (exu_we_active) begin
            case (exu_waddr)
                `CSR_MSTATUS:       csr_exu_write_data = mstatus_exu_next;
                `CSR_SSTATUS:       csr_exu_write_data = SUP_EN ? extract_sstatus(mstatus_exu_next) : data_i;
                `CSR_MIE:           csr_exu_write_data = mie_exu_next;
                `CSR_SIE:           csr_exu_write_data = SUP_EN ? (mie_exu_next & mideleg) : data_i;
                `CSR_MTVEC:         csr_exu_write_data = mtvec_exu_next;
                `CSR_MEPC:          csr_exu_write_data = mepc_exu_next;
                `CSR_MEDELEG:       csr_exu_write_data = (SUP_EN || MISA_S_BIT) ? medeleg_exu_next : data_i;
                `CSR_MIDELEG:       csr_exu_write_data = (SUP_EN || MISA_S_BIT) ? mideleg_exu_next : data_i;
                `CSR_STVEC:         csr_exu_write_data = SUP_EN ? stvec_exu_next : data_i;
                `CSR_SEPC:          csr_exu_write_data = SUP_EN ? sepc_exu_next : data_i;
                `CSR_SATP:          csr_exu_write_data = (SUP_EN && ENABLE_RV64) ? satp_write_val : data_i;
                `CSR_MCOUNTINHIBIT: csr_exu_write_data = {{(`REG_DATA_WIDTH - 3){1'b0}}, data_i[2], 1'b0, data_i[0]};
                `CSR_MCOUNTEREN:    csr_exu_write_data = (SUP_EN || MISA_S_BIT || MISA_U_BIT) ?
                                                         {{(`REG_DATA_WIDTH - 3){1'b0}}, data_i[2:0]} : data_i;
                `CSR_SCOUNTEREN:    csr_exu_write_data = SUP_EN ? {{(`REG_DATA_WIDTH - 3){1'b0}}, data_i[2:0]} : data_i;
                `CSR_PMPADDR0,
                `CSR_PMPADDR1,
                `CSR_PMPADDR2,
                `CSR_PMPADDR3:      csr_exu_write_data = SUP_EN ? normalize_pmpaddr(data_i) : data_i;
                default:            csr_exu_write_data = data_i;
            endcase
        end
    end

    assign csr_clint_write_data = clint_wr_mstatus ? mstatus_clint_next :
                                  (clint_wr_mepc   ? mepc_clint_next    :
                                  (clint_wr_sepc   ? sepc_clint_next    : clint_data_i));

    // 仅当写入目标为本模块实际实现的非易失寄存器时才记录写回历史
    // 注：mip/sip 含实时硬件中断位，不进入静态历史前递；mstatus/sstatus/mie/sie 在
    //     同拍前递时按别名组精确路由，跨拍直接读取最新触发器值即可。
    logic csr_exu_write_accepted;
    logic csr_clint_write_accepted;
    assign csr_exu_write_accepted =
        exu_wr_mcycle | exu_wr_mcycleh | exu_wr_minstret | exu_wr_minstreth |
        exu_wr_mtvec  | exu_wr_mcause  | exu_wr_mepc     | exu_wr_mscratch  |
        exu_wr_mtval  | exu_wr_mcountinhibit | exu_wr_medeleg | exu_wr_mideleg |
        exu_wr_mcounteren | exu_wr_stvec | exu_wr_scounteren | exu_wr_sscratch |
        exu_wr_sepc   | exu_wr_scause  | exu_wr_stval    |
        (exu_wr_satp && satp_write_legal) |
        exu_wr_pmpcfg0 | exu_wr_pmpaddr0 | exu_wr_pmpaddr1 | exu_wr_pmpaddr2 | exu_wr_pmpaddr3 |
        (!SUP_EN && (exu_wr_mstatus | exu_wr_mie));

    assign csr_clint_write_accepted =
        clint_wr_mepc | clint_wr_mstatus | clint_wr_mtval | clint_wr_mcause |
        clint_wr_sepc | clint_wr_scause  | clint_wr_stval;

    // ------------------------------------------------------------------------
    // 4. 上一拍 EXU 写回历史寄存器（地址收窄为 12 位，供背靠背 CSR 读前递）
    // ------------------------------------------------------------------------
    logic                       csr_wb_history_valid;
    logic [`CSR_ADDR_WIDTH-1:0] csr_wb_history_addr;
    logic [`REG_DATA_WIDTH-1:0] csr_wb_history_data;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            csr_wb_history_valid <= 1'b0;
            csr_wb_history_addr  <= {`CSR_ADDR_WIDTH{1'b0}};
            csr_wb_history_data  <= `ZeroWord;
        end else begin
            csr_wb_history_valid <= csr_exu_write_accepted;
            if (csr_exu_write_accepted) begin
                csr_wb_history_addr <= exu_waddr;
                csr_wb_history_data <= csr_exu_write_data;
            end
        end
    end

    // ------------------------------------------------------------------------
    // 5. 特权级寄存器与直连状态输出
    // ------------------------------------------------------------------------
    generate
        if (SUP_EN) begin : gen_priv_reg
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    cur_priv <= `PRIV_M;
                end else if (clint_priv_we_i) begin
                    cur_priv <= clint_priv_next_i;
                end
            end
        end else begin : gen_priv_fixed_m
            assign cur_priv = `PRIV_M;
        end
    endgenerate

    assign cur_priv_o        = cur_priv;
    assign clint_csr_mtvec   = mtvec;
    assign clint_csr_mepc    = mepc;
    assign clint_csr_mstatus = mstatus_view;
    assign clint_csr_mie     = mie;
    assign clint_csr_stvec   = stvec;
    assign clint_csr_sepc    = sepc;
    assign clint_csr_medeleg = medeleg;
    assign clint_csr_mideleg = mideleg;
    assign clint_csr_mip     = mip_view;

    assign csr_satp_o         = satp;
    assign csr_mstatus_mprv_o = SUP_EN ? mstatus_view[17]    : 1'b0;
    assign csr_mstatus_mpp_o  = SUP_EN ? mstatus_view[12:11] : `PRIV_M;
    assign csr_mstatus_sum_o  = SUP_EN ? mstatus_view[18]    : 1'b0;
    assign csr_mstatus_mxr_o  = SUP_EN ? mstatus_view[19]    : 1'b0;
    assign csr_mstatus_tvm_o  = SUP_EN ? mstatus_view[20]    : 1'b0;
    assign csr_mstatus_tw_o   = SUP_EN ? mstatus_view[21]    : 1'b0;
    assign csr_mstatus_tsr_o  = SUP_EN ? mstatus_view[22]    : 1'b0;
    assign csr_mcounteren_o   = mcounteren_bits;
    assign csr_scounteren_o   = scounteren_bits;
    assign csr_seip_sw_o      = SUP_EN ? seip_sw_next : 1'b0;

    // ------------------------------------------------------------------------
    // 6. 性能计数器（mcycle / minstret / time，高 32 位按 RV32/RV64 隔离）
    // ------------------------------------------------------------------------
    logic inhibit_cy;
    logic inhibit_ir;
    assign inhibit_cy = mcountinhibit_bits[0];  // CY 位：禁止 mcycle 递增
    assign inhibit_ir = mcountinhibit_bits[2];  // IR 位：禁止 minstret 递增

    // mcycle / minstret 递增器：RV64 使用 4x16-bit 并行进位选择递增，将 64 位 +1 压缩至 <=7 级 6-LUT
    logic                       mcycle_carry;
    logic [`REG_DATA_WIDTH-1:0] mcycle_inc;
    logic [`REG_DATA_WIDTH-1:0] mcycle_next;
    logic                       minstret_carry;
    logic [`REG_DATA_WIDTH-1:0] minstret_inc;
    logic [`REG_DATA_WIDTH-1:0] minstret_next;

    generate
        if (`REG_DATA_WIDTH == 64) begin : gen_rv64_fast_counters
            logic [3:0] cy_all1;
            logic [2:0] cy_cin;
            logic [15:0] cy_s0, cy_s1, cy_s2, cy_s3;
            assign cy_all1[0] = &mcycle[15:0];
            assign cy_all1[1] = &mcycle[31:16];
            assign cy_all1[2] = &mcycle[47:32];
            assign cy_all1[3] = &mcycle[63:48];
            assign cy_cin[0]  = cy_all1[0];
            assign cy_cin[1]  = cy_all1[0] & cy_all1[1];
            assign cy_cin[2]  = cy_all1[0] & cy_all1[1] & cy_all1[2];
            assign cy_s0      = mcycle[15:0]  + 16'd1;
            assign cy_s1      = mcycle[31:16] + 16'd1;
            assign cy_s2      = mcycle[47:32] + 16'd1;
            assign cy_s3      = mcycle[63:48] + 16'd1;
            assign mcycle_inc = {
                cy_cin[2] ? cy_s3 : mcycle[63:48],
                cy_cin[1] ? cy_s2 : mcycle[47:32],
                cy_cin[0] ? cy_s1 : mcycle[31:16],
                cy_s0
            };
            assign mcycle_carry = &cy_all1;

            logic [3:0] ir_all1;
            logic [2:0] ir_cin;
            logic [15:0] ir_s0, ir_s1, ir_s2, ir_s3;
            assign ir_all1[0] = &minstret[15:0];
            assign ir_all1[1] = &minstret[31:16];
            assign ir_all1[2] = &minstret[47:32];
            assign ir_all1[3] = &minstret[63:48];
            assign ir_cin[0]  = ir_all1[0];
            assign ir_cin[1]  = ir_all1[0] & ir_all1[1];
            assign ir_cin[2]  = ir_all1[0] & ir_all1[1] & ir_all1[2];
            assign ir_s0      = minstret[15:0]  + 16'd1;
            assign ir_s1      = minstret[31:16] + 16'd1;
            assign ir_s2      = minstret[47:32] + 16'd1;
            assign ir_s3      = minstret[63:48] + 16'd1;
            assign minstret_inc = {
                ir_cin[2] ? ir_s3 : minstret[63:48],
                ir_cin[1] ? ir_s2 : minstret[47:32],
                ir_cin[0] ? ir_s1 : minstret[31:16],
                ir_s0
            };
            assign minstret_carry = inst_valid_i && (&ir_all1);
        end else begin : gen_rv32_counters
            assign mcycle_inc     = mcycle + {{(`REG_DATA_WIDTH - 1){1'b0}}, 1'b1};
            assign mcycle_carry   = (&mcycle);
            assign minstret_inc   = minstret + {{(`REG_DATA_WIDTH - 1){1'b0}}, 1'b1};
            assign minstret_carry = inst_valid_i && (&minstret);
        end
    endgenerate

    assign mcycle_next  = exu_wr_mcycle ? data_i :
                          (inhibit_cy   ? mcycle : mcycle_inc);

    assign minstret_next = exu_wr_minstret ? data_i :
                           ((inst_valid_i && !inhibit_ir) ? minstret_inc : minstret);

    gnrl_dff #(
        .DW(`REG_DATA_WIDTH)
    ) mcycle_dff (
        .clk  (clk),
        .rst_n(rst_n),
        .dnxt (mcycle_next),
        .qout (mcycle)
    );

    gnrl_dff #(
        .DW(`REG_DATA_WIDTH)
    ) minstret_dff (
        .clk  (clk),
        .rst_n(rst_n),
        .dnxt (minstret_next),
        .qout (minstret)
    );

    generate
        if (ENABLE_RV64) begin : gen_rv64_counter_alias
            assign mcycleh   = `ZeroWord;
            assign minstreth = `ZeroWord;
            assign time_val  = SUP_EN ? mtime_i : mcycle;
            assign timeh_val = `ZeroWord;
        end else begin : gen_rv32_counter_high
            logic                       mcycleh_inc;
            logic [`REG_DATA_WIDTH-1:0] mcycleh_base;
            logic [`REG_DATA_WIDTH-1:0] mcycleh_next;

            assign mcycleh_inc  = mcycle_carry && !inhibit_cy;
            assign mcycleh_base = exu_wr_mcycleh ? data_i : mcycleh;
            assign mcycleh_next = mcycleh_inc ?
                (mcycleh_base + {{(`REG_DATA_WIDTH - 1){1'b0}}, 1'b1}) : mcycleh_base;

            logic                       instret_overflow;
            logic [`REG_DATA_WIDTH-1:0] minstreth_base;
            logic [`REG_DATA_WIDTH-1:0] minstreth_next;

            assign instret_overflow = minstret_carry && !inhibit_ir;
            assign minstreth_base   = exu_wr_minstreth ? data_i : minstreth;
            assign minstreth_next   = instret_overflow ?
                (minstreth_base + {{(`REG_DATA_WIDTH - 1){1'b0}}, 1'b1}) : minstreth_base;

            gnrl_dff #(
                .DW(`REG_DATA_WIDTH)
            ) mcycleh_dff (
                .clk  (clk),
                .rst_n(rst_n),
                .dnxt (mcycleh_next),
                .qout (mcycleh)
            );

            gnrl_dff #(
                .DW(`REG_DATA_WIDTH)
            ) minstreth_dff (
                .clk  (clk),
                .rst_n(rst_n),
                .dnxt (minstreth_next),
                .qout (minstreth)
            );

            assign time_val  = SUP_EN ? mtime_i[31:0]  : mcycle;
            assign timeh_val = SUP_EN ? mtime_i[63:32] : mcycleh;
        end
    endgenerate

    assign cycle  = mcycle;
    assign cycleh = mcycleh;

    // ------------------------------------------------------------------------
    // 7. 机器模式 CSR 触发器（EXU 写优先于 CLINT 写）
    // ------------------------------------------------------------------------
    logic                       mcause_we;
    logic [`REG_DATA_WIDTH-1:0] mcause_next;
    logic                       mepc_we;
    logic [`REG_DATA_WIDTH-1:0] mepc_next;
    logic                       mstatus_we;
    logic [`REG_DATA_WIDTH-1:0] mstatus_next;
    logic                       mtval_we;
    logic [`REG_DATA_WIDTH-1:0] mtval_next;
    logic                       mie_we;

    assign mcause_we    = exu_wr_mcause  || clint_wr_mcause;
    assign mcause_next  = exu_wr_mcause  ? data_i : clint_data_i;

    assign mepc_we      = exu_wr_mepc    || clint_wr_mepc;
    assign mepc_next    = exu_wr_mepc    ? mepc_exu_next : mepc_clint_next;

    assign mstatus_we   = exu_wr_mstatus || exu_wr_sstatus || clint_wr_mstatus;
    assign mstatus_next = (exu_wr_mstatus || exu_wr_sstatus) ? mstatus_exu_next : mstatus_clint_next;

    assign mtval_we     = exu_wr_mtval   || clint_wr_mtval;
    assign mtval_next   = exu_wr_mtval   ? data_i : clint_data_i;

    assign mie_we       = exu_wr_mie     || exu_wr_sie;

    gnrl_dfflr #(
        .DW(`REG_DATA_WIDTH)
    ) mtvec_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (exu_wr_mtvec),
        .dnxt (mtvec_exu_next),
        .qout (mtvec)
    );

    gnrl_dfflr #(
        .DW(`REG_DATA_WIDTH)
    ) mcause_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (mcause_we),
        .dnxt (mcause_next),
        .qout (mcause)
    );

    gnrl_dfflr #(
        .DW(`REG_DATA_WIDTH)
    ) mepc_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (mepc_we),
        .dnxt (mepc_next),
        .qout (mepc)
    );

    gnrl_dfflr #(
        .DW(`REG_DATA_WIDTH)
    ) mie_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (mie_we),
        .dnxt (mie_exu_next),
        .qout (mie)
    );

    gnrl_dfflr #(
        .DW(`REG_DATA_WIDTH)
    ) mstatus_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (mstatus_we),
        .dnxt (mstatus_next),
        .qout (mstatus)
    );

    gnrl_dfflr #(
        .DW(`REG_DATA_WIDTH)
    ) mscratch_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (exu_wr_mscratch),
        .dnxt (data_i),
        .qout (mscratch)
    );

    gnrl_dfflr #(
        .DW(`REG_DATA_WIDTH)
    ) mtval_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (mtval_we),
        .dnxt (mtval_next),
        .qout (mtval)
    );

    generate
        if (SUP_EN || MISA_S_BIT) begin : gen_deleg_csr
            gnrl_dfflr #(
                .DW(`REG_DATA_WIDTH)
            ) medeleg_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_medeleg),
                .dnxt (medeleg_exu_next),
                .qout (medeleg)
            );

            gnrl_dfflr #(
                .DW(`REG_DATA_WIDTH)
            ) mideleg_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_mideleg),
                .dnxt (mideleg_exu_next),
                .qout (mideleg)
            );
        end else begin : gen_no_deleg_csr
            assign medeleg = `ZeroWord;
            assign mideleg = `ZeroWord;
        end
    endgenerate

    generate
        if (SUP_EN || MISA_S_BIT || MISA_U_BIT) begin : gen_counteren_csr
            gnrl_dfflr #(
                .DW(3)
            ) mcounteren_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_mcounteren),
                .dnxt (data_i[2:0]),
                .qout (mcounteren_bits)
            );
        end else begin : gen_no_counteren_csr
            assign mcounteren_bits = 3'b0;
        end
    endgenerate

    // mcountinhibit[1]（TM 位）按规范硬连线为 0
    gnrl_dfflr #(
        .DW(3)
    ) mcountinhibit_dfflr (
        .clk  (clk),
        .rst_n(rst_n),
        .lden (exu_wr_mcountinhibit),
        .dnxt ({data_i[2], 1'b0, data_i[0]}),
        .qout (mcountinhibit_bits)
    );

    // ------------------------------------------------------------------------
    // 8. S 模式、satp 与最小 PMP 触发器（仅 ENABLE_SUPERVISOR=1 时例化）
    // ------------------------------------------------------------------------
    generate
        if (SUP_EN) begin : gen_supervisor_csrs
            logic                       sepc_we;
            logic [`REG_DATA_WIDTH-1:0] sepc_next;
            logic                       scause_we;
            logic [`REG_DATA_WIDTH-1:0] scause_next;
            logic                       stval_we;
            logic [`REG_DATA_WIDTH-1:0] stval_next;
            logic                       satp_we;
            logic                       mip_sw_we;

            assign sepc_we     = exu_wr_sepc   || clint_wr_sepc;
            assign sepc_next   = exu_wr_sepc   ? sepc_exu_next : sepc_clint_next;
            assign scause_we   = exu_wr_scause || clint_wr_scause;
            assign scause_next = exu_wr_scause ? data_i        : clint_data_i;
            assign stval_we    = exu_wr_stval  || clint_wr_stval;
            assign stval_next  = exu_wr_stval  ? data_i        : clint_data_i;
            assign satp_we     = exu_wr_satp   && satp_write_legal;
            assign mip_sw_we   = exu_wr_mip    || exu_wr_sip;

            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) stvec_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_stvec),
                .dnxt (stvec_exu_next),
                .qout (stvec)
            );

            gnrl_dfflr #(.DW(3)) scounteren_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_scounteren),
                .dnxt (data_i[2:0]),
                .qout (scounteren_bits)
            );

            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) sscratch_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_sscratch),
                .dnxt (data_i),
                .qout (sscratch)
            );

            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) sepc_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (sepc_we),
                .dnxt (sepc_next),
                .qout (sepc)
            );

            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) scause_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (scause_we),
                .dnxt (scause_next),
                .qout (scause)
            );

            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) stval_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (stval_we),
                .dnxt (stval_next),
                .qout (stval)
            );

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    seip_sw <= 1'b0;
                    stip_sw <= 1'b0;
                    ssip_sw <= 1'b0;
                end else if (mip_sw_we) begin
                    seip_sw <= seip_sw_next;
                    stip_sw <= stip_sw_next;
                    ssip_sw <= ssip_sw_next;
                end
            end

            if (ENABLE_RV64) begin : gen_satp_dff
                gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) satp_dfflr (
                    .clk  (clk),
                    .rst_n(rst_n),
                    .lden (satp_we),
                    .dnxt (satp_write_val),
                    .qout (satp)
                );
            end else begin : gen_satp_zero
                assign satp = `ZeroWord;
            end

            // OpenSBI 所需的最小 PMP 寄存器（WARL 可读写）
            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) pmpcfg0_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_pmpcfg0),
                .dnxt (data_i),
                .qout (pmpcfg0)
            );

            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) pmpaddr0_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_pmpaddr0),
                .dnxt (normalize_pmpaddr(data_i)),
                .qout (pmpaddr0)
            );

            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) pmpaddr1_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_pmpaddr1),
                .dnxt (normalize_pmpaddr(data_i)),
                .qout (pmpaddr1)
            );

            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) pmpaddr2_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_pmpaddr2),
                .dnxt (normalize_pmpaddr(data_i)),
                .qout (pmpaddr2)
            );

            gnrl_dfflr #(.DW(`REG_DATA_WIDTH)) pmpaddr3_dfflr (
                .clk  (clk),
                .rst_n(rst_n),
                .lden (exu_wr_pmpaddr3),
                .dnxt (normalize_pmpaddr(data_i)),
                .qout (pmpaddr3)
            );
        end else begin : gen_no_supervisor_csrs
            assign stvec           = `ZeroWord;
            assign scounteren_bits = 3'b0;
            assign sscratch        = `ZeroWord;
            assign sepc            = `ZeroWord;
            assign scause          = `ZeroWord;
            assign stval           = `ZeroWord;
            assign satp            = `ZeroWord;
            assign seip_sw         = 1'b0;
            assign stip_sw         = 1'b0;
            assign ssip_sw         = 1'b0;
            assign pmpcfg0         = `ZeroWord;
            assign pmpaddr0        = `ZeroWord;
            assign pmpaddr1        = `ZeroWord;
            assign pmpaddr2        = `ZeroWord;
            assign pmpaddr3        = `ZeroWord;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 9. 扁平化 CSR 读多路选择器与写前递输出
    // ------------------------------------------------------------------------
    logic [`REG_DATA_WIDTH-1:0] csr_mcycleh_rdata;
    logic [`REG_DATA_WIDTH-1:0] csr_minstreth_rdata;
    logic [`REG_DATA_WIDTH-1:0] csr_timeh_rdata;

    generate
        if (ENABLE_RV64) begin : gen_rv64_high_counter_reads
            assign csr_mcycleh_rdata   = `ZeroWord;
            assign csr_minstreth_rdata = `ZeroWord;
            assign csr_timeh_rdata     = `ZeroWord;
        end else begin : gen_rv32_high_counter_reads
            assign csr_mcycleh_rdata   = mcycleh;
            assign csr_minstreth_rdata = minstreth;
            assign csr_timeh_rdata     = timeh_val;
        end
    endgenerate

    logic [`REG_DATA_WIDTH-1:0] csr_reg_rdata;

    generate
        if (`ENABLE_CSR_READ_PREDECODE) begin : gen_predecoded_exu_csr_read
            // 预译码读选择
            always_comb begin
                case (rsel_i)
                    `CSR_READ_MCYCLE,
                    `CSR_READ_CYCLE:         csr_reg_rdata = mcycle;
                    `CSR_READ_TIME:          csr_reg_rdata = time_val;
                    `CSR_READ_MCYCLEH,
                    `CSR_READ_CYCLEH:        csr_reg_rdata = csr_mcycleh_rdata;
                    `CSR_READ_TIMEH:         csr_reg_rdata = csr_timeh_rdata;
                    `CSR_READ_MINSTRET,
                    `CSR_READ_INSTRET:       csr_reg_rdata = minstret;
                    `CSR_READ_MINSTRETH,
                    `CSR_READ_INSTRETH:      csr_reg_rdata = csr_minstreth_rdata;
                    `CSR_READ_MTVEC:         csr_reg_rdata = mtvec;
                    `CSR_READ_MCAUSE:        csr_reg_rdata = mcause;
                    `CSR_READ_MEPC:          csr_reg_rdata = mepc;
                    `CSR_READ_MIE:           csr_reg_rdata = mie;
                    `CSR_READ_MIP:           csr_reg_rdata = mip_view;
                    `CSR_READ_MSTATUS:       csr_reg_rdata = mstatus_view;
                    `CSR_READ_MSCRATCH:      csr_reg_rdata = mscratch;
                    `CSR_READ_MISA:          csr_reg_rdata = MISA_VAL;
                    `CSR_READ_MEDELEG:       csr_reg_rdata = medeleg;
                    `CSR_READ_MIDELEG:       csr_reg_rdata = mideleg;
                    `CSR_READ_MTVAL:         csr_reg_rdata = mtval;
                    `CSR_READ_MCOUNTEREN:    csr_reg_rdata = mcounteren;
                    `CSR_READ_MCOUNTINHIBIT: csr_reg_rdata = mcountinhibit;
                    `CSR_READ_SSTATUS:       csr_reg_rdata = sstatus_view;
                    `CSR_READ_SIE:           csr_reg_rdata = sie_view;
                    `CSR_READ_STVEC:         csr_reg_rdata = stvec;
                    `CSR_READ_SCOUNTEREN:    csr_reg_rdata = scounteren;
                    `CSR_READ_SSCRATCH:      csr_reg_rdata = sscratch;
                    `CSR_READ_SEPC:          csr_reg_rdata = sepc;
                    `CSR_READ_SCAUSE:        csr_reg_rdata = scause;
                    `CSR_READ_STVAL:         csr_reg_rdata = stval;
                    `CSR_READ_SIP:           csr_reg_rdata = sip_view;
                    `CSR_READ_SATP:          csr_reg_rdata = satp;
                    `CSR_READ_PMPCFG0:       csr_reg_rdata = pmpcfg0;
                    `CSR_READ_PMPADDR0:      csr_reg_rdata = pmpaddr0;
                    `CSR_READ_PMPADDR1:      csr_reg_rdata = pmpaddr1;
                    `CSR_READ_PMPADDR2:      csr_reg_rdata = pmpaddr2;
                    `CSR_READ_PMPADDR3:      csr_reg_rdata = pmpaddr3;
                    default:                 csr_reg_rdata = `ZeroWord;
                endcase
            end
        end else begin : gen_address_exu_csr_read
            // 地址直接译码读选择
            always_comb begin
                case (exu_raddr)
                    `CSR_MCYCLE,
                    `CSR_CYCLE:         csr_reg_rdata = mcycle;
                    `CSR_TIME:          csr_reg_rdata = time_val;
                    `CSR_MCYCLEH,
                    `CSR_CYCLEH:        csr_reg_rdata = csr_mcycleh_rdata;
                    `CSR_TIMEH:         csr_reg_rdata = csr_timeh_rdata;
                    `CSR_MINSTRET,
                    `CSR_INSTRET:       csr_reg_rdata = minstret;
                    `CSR_MINSTRETH,
                    `CSR_INSTRETH:      csr_reg_rdata = csr_minstreth_rdata;
                    `CSR_MTVEC:         csr_reg_rdata = mtvec;
                    `CSR_MCAUSE:        csr_reg_rdata = mcause;
                    `CSR_MEPC:          csr_reg_rdata = mepc;
                    `CSR_MIE:           csr_reg_rdata = mie;
                    `CSR_MIP:           csr_reg_rdata = mip_view;
                    `CSR_MSTATUS:       csr_reg_rdata = mstatus_view;
                    `CSR_MSCRATCH:      csr_reg_rdata = mscratch;
                    `CSR_MISA:          csr_reg_rdata = MISA_VAL;
                    `CSR_MEDELEG:       csr_reg_rdata = medeleg;
                    `CSR_MIDELEG:       csr_reg_rdata = mideleg;
                    `CSR_MTVAL:         csr_reg_rdata = mtval;
                    `CSR_MCOUNTEREN:    csr_reg_rdata = mcounteren;
                    `CSR_MCOUNTINHIBIT: csr_reg_rdata = mcountinhibit;
                    `CSR_SSTATUS:       csr_reg_rdata = sstatus_view;
                    `CSR_SIE:           csr_reg_rdata = sie_view;
                    `CSR_STVEC:         csr_reg_rdata = stvec;
                    `CSR_SCOUNTEREN:    csr_reg_rdata = scounteren;
                    `CSR_SSCRATCH:      csr_reg_rdata = sscratch;
                    `CSR_SEPC:          csr_reg_rdata = sepc;
                    `CSR_SCAUSE:        csr_reg_rdata = scause;
                    `CSR_STVAL:         csr_reg_rdata = stval;
                    `CSR_SIP:           csr_reg_rdata = sip_view;
                    `CSR_SATP:          csr_reg_rdata = satp;
                    `CSR_PMPCFG0:       csr_reg_rdata = pmpcfg0;
                    `CSR_PMPADDR0:      csr_reg_rdata = pmpaddr0;
                    `CSR_PMPADDR1:      csr_reg_rdata = pmpaddr1;
                    `CSR_PMPADDR2:      csr_reg_rdata = pmpaddr2;
                    `CSR_PMPADDR3:      csr_reg_rdata = pmpaddr3;
                    default:            csr_reg_rdata = `ZeroWord;
                endcase
            end
        end
    endgenerate

    // 前递优先级：别名组同拍写 > EXU 同拍写 > CLINT 同拍写 > 上一拍 EXU 写历史 > CSR 寄存器值
    logic csr_live_write_match;
    logic csr_live_clint_write_match;
    logic csr_history_write_match;

    assign csr_live_write_match       = csr_exu_write_accepted   && (exu_waddr == exu_raddr);
    assign csr_live_clint_write_match = csr_clint_write_accepted && (clint_waddr == exu_raddr);
    assign csr_history_write_match    = csr_wb_history_valid     && (csr_wb_history_addr == exu_raddr);

    // 两级并行前递选择器：先通过 case(exu_raddr) 并行判定监管态别名寄存器前递，再与普通前递汇聚
    logic                       csr_alias_fwd_hit;
    logic [`REG_DATA_WIDTH-1:0] csr_alias_fwd_data;
    logic [`REG_DATA_WIDTH-1:0] csr_base_fwd_data;
    logic [`REG_DATA_WIDTH-1:0] data_o_int;

    always_comb begin
        csr_alias_fwd_hit  = 1'b0;
        csr_alias_fwd_data = `ZeroWord;
        if (SUP_EN) begin
            case (exu_raddr)
                `CSR_MSTATUS: begin
                    if (exu_wr_mstatus || exu_wr_sstatus) begin
                        csr_alias_fwd_hit  = 1'b1;
                        csr_alias_fwd_data = mstatus_exu_next;
                    end
                end
                `CSR_SSTATUS: begin
                    if (exu_wr_mstatus || exu_wr_sstatus) begin
                        csr_alias_fwd_hit  = 1'b1;
                        csr_alias_fwd_data = extract_sstatus(mstatus_exu_next);
                    end else if (clint_wr_mstatus) begin
                        csr_alias_fwd_hit  = 1'b1;
                        csr_alias_fwd_data = extract_sstatus(mstatus_clint_next);
                    end
                end
                `CSR_MIE: begin
                    if (exu_wr_mie || exu_wr_sie) begin
                        csr_alias_fwd_hit  = 1'b1;
                        csr_alias_fwd_data = mie_exu_next;
                    end
                end
                `CSR_SIE: begin
                    if (exu_wr_mie || exu_wr_sie) begin
                        csr_alias_fwd_hit  = 1'b1;
                        csr_alias_fwd_data = mie_exu_next & mideleg;
                    end
                end
                `CSR_MIP: begin
                    if (exu_wr_mip || exu_wr_sip) begin
                        csr_alias_fwd_hit  = 1'b1;
                        csr_alias_fwd_data = mip_next_view;
                    end
                end
                `CSR_SIP: begin
                    if (exu_wr_mip || exu_wr_sip) begin
                        csr_alias_fwd_hit  = 1'b1;
                        csr_alias_fwd_data = mip_next_view & mideleg;
                    end
                end
                default: begin
                    csr_alias_fwd_hit  = 1'b0;
                    csr_alias_fwd_data = `ZeroWord;
                end
            endcase
        end
    end

    always_comb begin
        if (csr_live_write_match) begin
            csr_base_fwd_data = csr_exu_write_data;
        end else if (csr_live_clint_write_match) begin
            csr_base_fwd_data = csr_clint_write_data;
        end else if (csr_history_write_match) begin
            csr_base_fwd_data = csr_wb_history_data;
        end else begin
            csr_base_fwd_data = csr_reg_rdata;
        end
    end

    assign data_o_int = csr_alias_fwd_hit ? csr_alias_fwd_data : csr_base_fwd_data;

    assign data_o       = data_o_int;
    assign clint_data_o = `ZeroWord;

endmodule

`default_nettype wire
