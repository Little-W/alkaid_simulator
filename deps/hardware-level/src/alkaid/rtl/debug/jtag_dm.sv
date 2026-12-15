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
// 模块名称: jtag_dm
// 功能描述: RISC-V 调试模块 (Debug Spec v0.13.2)，面向单核 Alkaid 处理器：
//           1. 核运行控制：dmcontrol / dmstatus / hartinfo（haltreq、resumereq、
//              ndmreset、resethaltreq、ackhavereset）；
//           2. 抽象指令（Abstract Command）：支持 Access Register（cmdtype=0）
//              读写全部 32 位 GPR（0x1000..0x101F）与 CSR（0x0000..0x0FFF），
//              并通过 2 拍读等待（ABS_RD_WAIT）对齐 150 MHz 双向寄存切片时序，
//              同时支持 postexec 触发程序缓存执行；
//           3. 简单程序缓存（Program Buffer）：progbuf0..progbuf3（4 条指令 + 隐式 ebreak）；
//           4. 系统总线访问主控（SBA Master）：通过 AXI4-Full 主口直接读写片上
//              SRAM / ITCM / DTCM / BootROM / APB / CLINT / PLIC。
// ============================================================================
module jtag_dm #(
    parameter int ABITS      = 7,
    parameter int ID_WIDTH   = `BUS_ID_WIDTH,
    parameter int ADDR_WIDTH = `BUS_ADDR_WIDTH,
    parameter int DATA_WIDTH = `BUS_DATA_WIDTH
) (
    // 系统时钟与低有效上电复位（ndmreset 不复位 DM 本体）
    input  wire                        clk,
    input  wire                        rst_n,

    // DMI 从端接口（连接 jtag_dtm）
    input  wire                        dmi_req_valid_i,
    output wire                        dmi_req_ready_o,
    input  wire [ABITS-1:0]            dmi_req_addr_i,
    input  wire [31:0]                 dmi_req_data_i,
    input  wire [1:0]                  dmi_req_op_i,

    output wire                        dmi_resp_valid_o,
    output wire [31:0]                 dmi_resp_data_o,
    output wire [1:0]                  dmi_resp_op_o,

    // 处理器核调试控制与状态接口
    output wire                        ndmreset_o,
    output wire                        dbg_halt_req_o,
    output wire                        dbg_resume_req_o,
    output wire                        dbg_resethaltreq_o,
    input  wire                        core_halted_i,
    input  wire                        core_resume_ack_i,

    // 抽象指令直接访问 GPR 接口（仅在 core_halted_i=1 时有效）
    output wire                        dbg_gpr_we_o,
    output wire [4:0]                  dbg_gpr_addr_o,
    output wire [31:0]                 dbg_gpr_wdata_o,
    input  wire [31:0]                 dbg_gpr_rdata_i,

    // 抽象指令直接访问 CSR 接口（含 dcsr/dpc/dscratch0/dscratch1 及机器模式 CSR）
    output wire                        dbg_csr_we_o,
    output wire [11:0]                 dbg_csr_addr_o,
    output wire [31:0]                 dbg_csr_wdata_o,
    input  wire [31:0]                 dbg_csr_rdata_i,

    // 简单 Program Buffer 接口（4 条 32 位指令 + 运行/完成握手）
    output wire                        dbg_progbuf_run_o,
    input  wire                        dbg_progbuf_done_i,
    output wire [31:0]                 dbg_progbuf0_o,
    output wire [31:0]                 dbg_progbuf1_o,
    output wire [31:0]                 dbg_progbuf2_o,
    output wire [31:0]                 dbg_progbuf3_o,

    // System Bus Access (SBA) AXI4-Full 主端接口
    output wire [ID_WIDTH-1:0]         SBA_AXI_AWID,
    output wire [ADDR_WIDTH-1:0]       SBA_AXI_AWADDR,
    output wire [7:0]                  SBA_AXI_AWLEN,
    output wire [2:0]                  SBA_AXI_AWSIZE,
    output wire [1:0]                  SBA_AXI_AWBURST,
    output wire                        SBA_AXI_AWLOCK,
    output wire [3:0]                  SBA_AXI_AWCACHE,
    output wire [2:0]                  SBA_AXI_AWPROT,
    output wire [3:0]                  SBA_AXI_AWQOS,
    output wire                        SBA_AXI_AWVALID,
    input  wire                        SBA_AXI_AWREADY,
    output wire [DATA_WIDTH-1:0]       SBA_AXI_WDATA,
    output wire [(DATA_WIDTH/8)-1:0]   SBA_AXI_WSTRB,
    output wire                        SBA_AXI_WLAST,
    output wire                        SBA_AXI_WVALID,
    input  wire                        SBA_AXI_WREADY,
    input  wire [ID_WIDTH-1:0]         SBA_AXI_BID,
    input  wire [1:0]                  SBA_AXI_BRESP,
    input  wire                        SBA_AXI_BVALID,
    output wire                        SBA_AXI_BREADY,
    output wire [ID_WIDTH-1:0]         SBA_AXI_ARID,
    output wire [ADDR_WIDTH-1:0]       SBA_AXI_ARADDR,
    output wire [7:0]                  SBA_AXI_ARLEN,
    output wire [2:0]                  SBA_AXI_ARSIZE,
    output wire [1:0]                  SBA_AXI_ARBURST,
    output wire                        SBA_AXI_ARLOCK,
    output wire [3:0]                  SBA_AXI_ARCACHE,
    output wire [2:0]                  SBA_AXI_ARPROT,
    output wire [3:0]                  SBA_AXI_ARQOS,
    output wire                        SBA_AXI_ARVALID,
    input  wire                        SBA_AXI_ARREADY,
    input  wire [ID_WIDTH-1:0]         SBA_AXI_RID,
    input  wire [DATA_WIDTH-1:0]       SBA_AXI_RDATA,
    input  wire [1:0]                  SBA_AXI_RRESP,
    input  wire                        SBA_AXI_RLAST,
    input  wire                        SBA_AXI_RVALID,
    output wire                        SBA_AXI_RREADY
);

    // ========================================================================
    // 1. DMI 寄存器地址与错误码常量
    // ========================================================================
    localparam logic [6:0] DM_DATA0        = 7'h04;
    localparam logic [6:0] DM_DATA1        = 7'h05;
    localparam logic [6:0] DM_DMCONTROL    = 7'h10;
    localparam logic [6:0] DM_DMSTATUS     = 7'h11;
    localparam logic [6:0] DM_HARTINFO     = 7'h12;
    localparam logic [6:0] DM_ABSTRACTCS   = 7'h16;
    localparam logic [6:0] DM_COMMAND      = 7'h17;
    localparam logic [6:0] DM_ABSTRACTAUTO = 7'h18;
    localparam logic [6:0] DM_PROGBUF0     = 7'h20;
    localparam logic [6:0] DM_PROGBUF1     = 7'h21;
    localparam logic [6:0] DM_PROGBUF2     = 7'h22;
    localparam logic [6:0] DM_PROGBUF3     = 7'h23;
    localparam logic [6:0] DM_SBCS         = 7'h38;
    localparam logic [6:0] DM_SBADDRESS0   = 7'h39;
    localparam logic [6:0] DM_SBDATA0      = 7'h3C;

    localparam logic [1:0] DMI_OP_READ     = 2'b01;
    localparam logic [1:0] DMI_OP_WRITE    = 2'b10;
    localparam logic [1:0] DMI_RESP_OK     = 2'b00;

    localparam logic [2:0] CMDERR_NONE        = 3'd0;
    localparam logic [2:0] CMDERR_BUSY        = 3'd1;
    localparam logic [2:0] CMDERR_UNSUPPORTED = 3'd2;
    localparam logic [2:0] CMDERR_HALTRESUME  = 3'd4;

    localparam logic [2:0] SBERR_NONE         = 3'd0;
    localparam logic [2:0] SBERR_BADADDR      = 3'd2;
    localparam logic [2:0] SBERR_UNSUPPORTED  = 3'd4;

    // ========================================================================
    // 2. DM 核心控制寄存器与抽象指令状态机（含 150 MHz 双向寄存拍数对齐）
    // ========================================================================
    logic        dmactive_q;
    logic        ndmreset_q;
    logic        haltreq_q;
    logic        resethaltreq_q;
    logic        resume_req_pulse_q;
    logic        resumeack_q;
    logic        havereset_q;

    logic [31:0] data0_q;
    logic [31:0] data1_q;
    logic [31:0] progbuf_q [0:3];
    logic [2:0]  cmderr_q;

    // 抽象指令状态机：
    //   ABS_IDLE    : 空闲态，等待 DM_COMMAND 写入；
    //   ABS_RD_WAIT : 读 GPR/CSR 时的 2 拍流水等待（匹配 150 MHz 前向地址寄存
    //                 + 核内反向读数据寄存，确保 ABS_EXEC 采样时数据已稳定）；
    //   ABS_EXEC    : 执行 GPR/CSR 写入或采样读回数据，并在 postexec=1 时启动 ProgBuf；
    //   ABS_PROGBUF : 等待处理器核执行完 Program Buffer 并返回 dbg_progbuf_done_i。
    typedef enum logic [1:0] {
        ABS_IDLE    = 2'd0,
        ABS_EXEC    = 2'd1,
        ABS_PROGBUF = 2'd2,
        ABS_RD_WAIT = 2'd3
    } abs_state_e;

    abs_state_e  abs_state_q;
    logic [1:0]  abs_rd_wait_q;
    logic [31:0] abs_cmd_q;
    logic        dbg_gpr_we_q;
    logic [4:0]  dbg_gpr_addr_q;
    logic [31:0] dbg_gpr_wdata_q;
    logic        dbg_csr_we_q;
    logic [11:0] dbg_csr_addr_q;
    logic [31:0] dbg_csr_wdata_q;
    logic        dbg_progbuf_run_q;

    // ========================================================================
    // 3. System Bus Access (SBA) 寄存器与 AXI4 主端状态机
    // ========================================================================
    logic        sbbusyerror_q;
    logic        sbreadonaddr_q;
    logic [2:0]  sbaccess_q;
    logic        sbautoincrement_q;
    logic        sbreadondata_q;
    logic [2:0]  sberror_q;
    logic [31:0] sbaddress0_q;
    logic [31:0] sbdata0_q;

    // SBA AXI4-Full 单笔事务状态机：
    //   SBA_IDLE    : 空闲态；
    //   SBA_WR_ADDR : 并发驱动 AW/W 通道直至两侧均握手完成（独立记录 sba_aw_done_q / sba_w_done_q）；
    //   SBA_WR_RESP : 等待 B 通道写响应并按需递增 sbaddress0_q；
    //   SBA_RD_ADDR : 驱动 AR 通道直至地址握手完成；
    //   SBA_RD_DATA : 等待 R 通道读回数据、按字节偏移提取并按需递增 sbaddress0_q。
    typedef enum logic [2:0] {
        SBA_IDLE    = 3'd0,
        SBA_WR_ADDR = 3'd1,
        SBA_WR_RESP = 3'd2,
        SBA_RD_ADDR = 3'd3,
        SBA_RD_DATA = 3'd4
    } sba_state_e;

    sba_state_e  sba_state_q;
    logic        sba_aw_done_q;
    logic        sba_w_done_q;
    logic [31:0] sba_tx_addr_q;
    logic [31:0] sba_tx_data_q;
    logic [2:0]  sba_tx_size_q;

    logic        sbbusy;
    logic        abs_busy;
    assign sbbusy   = (sba_state_q != SBA_IDLE);
    assign abs_busy = (abs_state_q != ABS_IDLE);

    // 组合生成状态寄存器读值
    logic [31:0] dmstatus_rdata;
    logic [31:0] dmcontrol_rdata;
    logic [31:0] hartinfo_rdata;
    logic [31:0] abstractcs_rdata;
    logic [31:0] sbcs_rdata;

    assign dmcontrol_rdata = {
        haltreq_q,
        1'b0,
        1'b0,
        1'b0,
        1'b0,
        1'b0,
        10'd0,
        10'd0,
        2'd0,
        1'b0,
        1'b0,
        ndmreset_q,
        dmactive_q
    };

    assign dmstatus_rdata = {
        9'd0,
        1'b1,                          // impebreak = 1（progbuf3 之后隐式执行 ebreak）
        2'd0,
        havereset_q,                   // allhavereset
        havereset_q,                   // anyhavereset
        resumeack_q,                   // allresumeack
        resumeack_q,                   // anyresumeack
        1'b0,                          // allnonexistent
        1'b0,                          // anynonexistent
        ndmreset_q,                    // allunavail
        ndmreset_q,                    // anyunavail
        !core_halted_i && !ndmreset_q, // allrunning
        !core_halted_i && !ndmreset_q, // anyrunning
        core_halted_i && !ndmreset_q,  // allhalted
        core_halted_i && !ndmreset_q,  // anyhalted
        1'b1,                          // authenticated = 1
        3'd0,
        4'd2                           // version = 2 (v0.13)
    };

    assign hartinfo_rdata = {
        8'd0,
        4'd2,  // nscratch = 2 (dscratch0/dscratch1)
        3'd0,
        1'b0,  // dataaccess = 0
        4'd0,  // datasize = 0
        12'd0  // dataaddr = 0
    };

    assign abstractcs_rdata = {
        3'd0,
        5'd4,      // progbufsize = 4
        11'd0,
        abs_busy,  // busy[12]
        1'b0,
        cmderr_q,  // cmderr[10:8]
        4'd0,
        4'd2       // datacount = 2
    };

    assign sbcs_rdata = {
        3'd1,              // sbversion = 1
        6'd0,
        sbbusyerror_q,     // [22]
        sbbusy,            // [21]
        sbreadonaddr_q,    // [20]
        sbaccess_q,        // [19:17]
        sbautoincrement_q, // [16]
        sbreadondata_q,    // [15]
        sberror_q,         // [14:12]
        7'd32,             // sbasize = 32
        1'b0,              // sbaccess128
        1'b0,              // sbaccess64
        1'b1,              // sbaccess32
        1'b1,              // sbaccess16
        1'b1               // sbaccess8
    };

    // DMI 响应通道（单拍应答）
    logic        dmi_resp_valid_q;
    logic [31:0] dmi_resp_data_q;
    logic [1:0]  dmi_resp_op_q;

    assign dmi_req_ready_o  = 1'b1;
    assign dmi_resp_valid_o = dmi_resp_valid_q;
    assign dmi_resp_data_o  = dmi_resp_data_q;
    assign dmi_resp_op_o    = dmi_resp_op_q;

    // 地址自增步长
    logic [31:0] sba_inc_bytes;
    always_comb begin
        case (sba_tx_size_q)
            3'd0:    sba_inc_bytes = 32'd1;
            3'd1:    sba_inc_bytes = 32'd2;
            default: sba_inc_bytes = 32'd4;
        endcase
    end

    // SBA 写字节掩码与数据对齐（仅支持 32-bit 总线窄传输对齐）
    logic [3:0]  sba_wstrb_32;
    logic [31:0] sba_wdata_32;
    always_comb begin
        case (sba_tx_size_q)
            3'd0: begin
                sba_wstrb_32 = 4'b0001 << sba_tx_addr_q[1:0];
                sba_wdata_32 = {4{sba_tx_data_q[7:0]}};
            end
            3'd1: begin
                sba_wstrb_32 = sba_tx_addr_q[1] ? 4'b1100 : 4'b0011;
                sba_wdata_32 = {2{sba_tx_data_q[15:0]}};
            end
            default: begin
                sba_wstrb_32 = 4'b1111;
                sba_wdata_32 = sba_tx_data_q;
            end
        endcase
    end

    // SBA 读数据按字节偏移右移提取
    logic [31:0] sba_rdata_extracted;
    always_comb begin
        case (sba_tx_size_q)
            3'd0: begin
                case (sba_tx_addr_q[1:0])
                    2'd0: sba_rdata_extracted = {24'd0, SBA_AXI_RDATA[7:0]};
                    2'd1: sba_rdata_extracted = {24'd0, SBA_AXI_RDATA[15:8]};
                    2'd2: sba_rdata_extracted = {24'd0, SBA_AXI_RDATA[23:16]};
                    2'd3: sba_rdata_extracted = {24'd0, SBA_AXI_RDATA[31:24]};
                endcase
            end
            3'd1: begin
                sba_rdata_extracted = sba_tx_addr_q[1] ?
                    {16'd0, SBA_AXI_RDATA[31:16]} :
                    {16'd0, SBA_AXI_RDATA[15:0]};
            end
            default: begin
                sba_rdata_extracted = SBA_AXI_RDATA[31:0];
            end
        endcase
    end

    // ========================================================================
    // 4. 主时序逻辑：DMI 读写、抽象指令、Program Buffer 与 SBA 状态机
    // ========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dmactive_q         <= 1'b0;
            ndmreset_q         <= 1'b0;
            haltreq_q          <= 1'b0;
            resethaltreq_q     <= 1'b0;
            resume_req_pulse_q <= 1'b0;
            resumeack_q        <= 1'b0;
            havereset_q        <= 1'b1;
            data0_q            <= 32'd0;
            data1_q            <= 32'd0;
            progbuf_q[0]       <= 32'h0000_0013; // nop
            progbuf_q[1]       <= 32'h0000_0013;
            progbuf_q[2]       <= 32'h0000_0013;
            progbuf_q[3]       <= 32'h0000_0013;
            cmderr_q           <= CMDERR_NONE;
            abs_state_q        <= ABS_IDLE;
            abs_rd_wait_q      <= 2'd0;
            abs_cmd_q          <= 32'd0;
            dbg_gpr_we_q       <= 1'b0;
            dbg_gpr_addr_q     <= 5'd0;
            dbg_gpr_wdata_q    <= 32'd0;
            dbg_csr_we_q       <= 1'b0;
            dbg_csr_addr_q     <= 12'd0;
            dbg_csr_wdata_q    <= 32'd0;
            dbg_progbuf_run_q  <= 1'b0;
            sbbusyerror_q      <= 1'b0;
            sbreadonaddr_q     <= 1'b0;
            sbaccess_q         <= 3'd2; // 默认 32 位访问
            sbautoincrement_q  <= 1'b0;
            sbreadondata_q     <= 1'b0;
            sberror_q          <= SBERR_NONE;
            sbaddress0_q       <= 32'd0;
            sbdata0_q          <= 32'd0;
            sba_state_q        <= SBA_IDLE;
            sba_aw_done_q      <= 1'b0;
            sba_w_done_q       <= 1'b0;
            sba_tx_addr_q      <= 32'd0;
            sba_tx_data_q      <= 32'd0;
            sba_tx_size_q      <= 3'd2;
            dmi_resp_valid_q   <= 1'b0;
            dmi_resp_data_q    <= 32'd0;
            dmi_resp_op_q      <= DMI_RESP_OK;
        end else begin
            // 单拍脉冲默认清零
            resume_req_pulse_q <= 1'b0;
            dbg_gpr_we_q       <= 1'b0;
            dbg_csr_we_q       <= 1'b0;
            dbg_progbuf_run_q  <= 1'b0;
            dmi_resp_valid_q   <= 1'b0;

            // 记录核复位与恢复应答状态
            if (ndmreset_q) begin
                havereset_q <= 1'b1;
                resumeack_q <= 1'b0;
            end
            if (core_resume_ack_i) begin
                resumeack_q <= 1'b1;
            end

            // ---- 抽象指令执行状态机 ----
            case (abs_state_q)
                ABS_RD_WAIT: begin
                    // 等待 1 拍前向地址寄存 + 1 拍核内读数据寄存（共 2 拍）后采样
                    if (abs_rd_wait_q == 2'd0) begin
                        abs_state_q <= ABS_EXEC;
                    end else begin
                        abs_rd_wait_q <= abs_rd_wait_q - 2'd1;
                    end
                end

                ABS_EXEC: begin
                    // 检查 regno 范围并执行一次 GPR/CSR 读写（若 transfer=1）
                    if (abs_cmd_q[17]) begin
                        if (abs_cmd_q[15:5] == 11'h080) begin
                            // GPR 0x1000..0x101F
                            if (abs_cmd_q[16]) begin
                                // Write GPR
                                dbg_gpr_we_q    <= 1'b1;
                                dbg_gpr_addr_q  <= abs_cmd_q[4:0];
                                dbg_gpr_wdata_q <= data0_q;
                            end else begin
                                // Read GPR（dbg_gpr_addr_q 已在发起拍驱动，经 2 拍对齐后直接采样）
                                data0_q <= dbg_gpr_rdata_i;
                            end
                        end else if (abs_cmd_q[15:12] == 4'h0) begin
                            // CSR 0x0000..0x0FFF
                            if (abs_cmd_q[16]) begin
                                dbg_csr_we_q    <= 1'b1;
                                dbg_csr_addr_q  <= abs_cmd_q[11:0];
                                dbg_csr_wdata_q <= data0_q;
                            end else begin
                                data0_q <= dbg_csr_rdata_i;
                            end
                        end else begin
                            cmderr_q <= CMDERR_UNSUPPORTED;
                        end
                    end

                    // 若请求 postexec 且无错，则触发 Program Buffer 执行
                    if (abs_cmd_q[18] &&
                        (!abs_cmd_q[17] ||
                         (abs_cmd_q[15:5] == 11'h080) ||
                         (abs_cmd_q[15:12] == 4'h0))) begin
                        dbg_progbuf_run_q <= 1'b1;
                        abs_state_q       <= ABS_PROGBUF;
                    end else begin
                        abs_state_q <= ABS_IDLE;
                    end
                end

                ABS_PROGBUF: begin
                    if (dbg_progbuf_done_i) begin
                        abs_state_q <= ABS_IDLE;
                    end
                end

                default: begin
                end
            endcase

            // ---- System Bus Access (SBA) AXI4 主端状态机 ----
            case (sba_state_q)
                SBA_WR_ADDR: begin
                    if (SBA_AXI_AWVALID && SBA_AXI_AWREADY) begin
                        sba_aw_done_q <= 1'b1;
                    end
                    if (SBA_AXI_WVALID && SBA_AXI_WREADY) begin
                        sba_w_done_q <= 1'b1;
                    end
                    if ((sba_aw_done_q || (SBA_AXI_AWVALID && SBA_AXI_AWREADY)) &&
                        (sba_w_done_q  || (SBA_AXI_WVALID  && SBA_AXI_WREADY))) begin
                        sba_state_q <= SBA_WR_RESP;
                    end
                end

                SBA_WR_RESP: begin
                    if (SBA_AXI_BVALID) begin
                        if (SBA_AXI_BRESP != 2'b00) begin
                            sberror_q <= SBERR_BADADDR;
                        end else if (sbautoincrement_q) begin
                            sbaddress0_q <= sbaddress0_q + sba_inc_bytes;
                        end
                        sba_state_q <= SBA_IDLE;
                    end
                end

                SBA_RD_ADDR: begin
                    if (SBA_AXI_ARVALID && SBA_AXI_ARREADY) begin
                        sba_state_q <= SBA_RD_DATA;
                    end
                end

                SBA_RD_DATA: begin
                    if (SBA_AXI_RVALID) begin
                        if (SBA_AXI_RRESP != 2'b00) begin
                            sberror_q <= SBERR_BADADDR;
                        end else begin
                            sbdata0_q <= sba_rdata_extracted;
                            if (sbautoincrement_q) begin
                                sbaddress0_q <= sbaddress0_q + sba_inc_bytes;
                            end
                        end
                        sba_state_q <= SBA_IDLE;
                    end
                end

                default: begin
                end
            endcase

            // ---- DMI 读写请求处理 ----
            if (dmi_req_valid_i) begin
                dmi_resp_valid_q <= 1'b1;
                dmi_resp_op_q    <= DMI_RESP_OK;
                dmi_resp_data_q  <= 32'd0;

                if (dmi_req_op_i == DMI_OP_READ) begin
                    case (dmi_req_addr_i)
                        DM_DATA0:        dmi_resp_data_q <= data0_q;
                        DM_DATA1:        dmi_resp_data_q <= data1_q;
                        DM_DMCONTROL:    dmi_resp_data_q <= dmcontrol_rdata;
                        DM_DMSTATUS:     dmi_resp_data_q <= dmstatus_rdata;
                        DM_HARTINFO:     dmi_resp_data_q <= hartinfo_rdata;
                        DM_ABSTRACTCS:   dmi_resp_data_q <= abstractcs_rdata;
                        DM_ABSTRACTAUTO: dmi_resp_data_q <= 32'd0;
                        DM_PROGBUF0:     dmi_resp_data_q <= progbuf_q[0];
                        DM_PROGBUF1:     dmi_resp_data_q <= progbuf_q[1];
                        DM_PROGBUF2:     dmi_resp_data_q <= progbuf_q[2];
                        DM_PROGBUF3:     dmi_resp_data_q <= progbuf_q[3];
                        DM_SBCS:         dmi_resp_data_q <= sbcs_rdata;
                        DM_SBADDRESS0:   dmi_resp_data_q <= sbaddress0_q;
                        DM_SBDATA0: begin
                            dmi_resp_data_q <= sbdata0_q;
                            if (sbbusy) begin
                                sbbusyerror_q <= 1'b1;
                            end else if (sbreadondata_q && (sberror_q == SBERR_NONE) && !sbbusyerror_q) begin
                                if (sbaccess_q <= 3'd2) begin
                                    sba_state_q   <= SBA_RD_ADDR;
                                    sba_tx_addr_q <= sbaddress0_q;
                                    sba_tx_size_q <= sbaccess_q;
                                end else begin
                                    sberror_q <= SBERR_UNSUPPORTED;
                                end
                            end
                        end
                        default:         dmi_resp_data_q <= 32'd0;
                    endcase
                end else if (dmi_req_op_i == DMI_OP_WRITE) begin
                    if (dmi_req_addr_i == DM_DMCONTROL) begin
                        dmactive_q <= dmi_req_data_i[0];
                        if (!dmi_req_data_i[0]) begin
                            // dmactive=0 时软复位 DM 内部状态
                            ndmreset_q     <= 1'b0;
                            haltreq_q      <= 1'b0;
                            resethaltreq_q <= 1'b0;
                            resumeack_q    <= 1'b0;
                            cmderr_q       <= CMDERR_NONE;
                            abs_state_q    <= ABS_IDLE;
                            abs_rd_wait_q  <= 2'd0;
                            sbbusyerror_q  <= 1'b0;
                            sberror_q      <= SBERR_NONE;
                        end else begin
                            ndmreset_q <= dmi_req_data_i[1];
                            haltreq_q  <= dmi_req_data_i[31];
                            if (dmi_req_data_i[3]) begin
                                resethaltreq_q <= 1'b1;
                            end else if (dmi_req_data_i[2]) begin
                                resethaltreq_q <= 1'b0;
                            end
                            if (dmi_req_data_i[28]) begin
                                havereset_q <= 1'b0;
                            end
                            if (dmi_req_data_i[30] && !dmi_req_data_i[31]) begin
                                resumeack_q        <= 1'b0;
                                resume_req_pulse_q <= 1'b1;
                            end
                        end
                    end else if (dmactive_q) begin
                        case (dmi_req_addr_i)
                            DM_DATA0: begin
                                if (abs_busy) begin
                                    if (cmderr_q == CMDERR_NONE) cmderr_q <= CMDERR_BUSY;
                                end else begin
                                    data0_q <= dmi_req_data_i;
                                end
                            end

                            DM_DATA1: begin
                                if (abs_busy) begin
                                    if (cmderr_q == CMDERR_NONE) cmderr_q <= CMDERR_BUSY;
                                end else begin
                                    data1_q <= dmi_req_data_i;
                                end
                            end

                            DM_ABSTRACTCS: begin
                                if (abs_busy) begin
                                    if (cmderr_q == CMDERR_NONE) cmderr_q <= CMDERR_BUSY;
                                end else begin
                                    cmderr_q <= cmderr_q & ~dmi_req_data_i[10:8];
                                end
                            end

                            DM_COMMAND: begin
                                if (abs_busy) begin
                                    if (cmderr_q == CMDERR_NONE) cmderr_q <= CMDERR_BUSY;
                                end else if (cmderr_q == CMDERR_NONE) begin
                                    if (!core_halted_i) begin
                                        cmderr_q <= CMDERR_HALTRESUME;
                                    end else if ((dmi_req_data_i[31:24] != 8'h00) ||
                                                 (dmi_req_data_i[17] && (dmi_req_data_i[22:20] != 3'd2))) begin
                                        cmderr_q <= CMDERR_UNSUPPORTED;
                                    end else begin
                                        abs_cmd_q <= dmi_req_data_i;
                                        // 读操作需等待 2 拍（前向地址寄存 + 核内读回寄存），写/仅 postexec 直接进入 ABS_EXEC
                                        if (dmi_req_data_i[17] && !dmi_req_data_i[16]) begin
                                            abs_state_q   <= ABS_RD_WAIT;
                                            abs_rd_wait_q <= 2'd1;
                                        end else begin
                                            abs_state_q   <= ABS_EXEC;
                                        end
                                        // 提前送出 GPR/CSR 读地址，待核内流水线对齐后在 ABS_EXEC 采样返回数据
                                        dbg_gpr_addr_q <= dmi_req_data_i[4:0];
                                        dbg_csr_addr_q <= dmi_req_data_i[11:0];
                                    end
                                end
                            end

                            DM_PROGBUF0: begin
                                if (!abs_busy) progbuf_q[0] <= dmi_req_data_i;
                                else if (cmderr_q == CMDERR_NONE) cmderr_q <= CMDERR_BUSY;
                            end
                            DM_PROGBUF1: begin
                                if (!abs_busy) progbuf_q[1] <= dmi_req_data_i;
                                else if (cmderr_q == CMDERR_NONE) cmderr_q <= CMDERR_BUSY;
                            end
                            DM_PROGBUF2: begin
                                if (!abs_busy) progbuf_q[2] <= dmi_req_data_i;
                                else if (cmderr_q == CMDERR_NONE) cmderr_q <= CMDERR_BUSY;
                            end
                            DM_PROGBUF3: begin
                                if (!abs_busy) progbuf_q[3] <= dmi_req_data_i;
                                else if (cmderr_q == CMDERR_NONE) cmderr_q <= CMDERR_BUSY;
                            end

                            DM_SBCS: begin
                                if (dmi_req_data_i[22]) sbbusyerror_q <= 1'b0;
                                sberror_q         <= sberror_q & ~dmi_req_data_i[14:12];
                                sbreadonaddr_q    <= dmi_req_data_i[20];
                                sbaccess_q        <= dmi_req_data_i[19:17];
                                sbautoincrement_q <= dmi_req_data_i[16];
                                sbreadondata_q    <= dmi_req_data_i[15];
                            end

                            DM_SBADDRESS0: begin
                                if (sbbusy) begin
                                    sbbusyerror_q <= 1'b1;
                                end else begin
                                    sbaddress0_q <= dmi_req_data_i;
                                    if (sbreadonaddr_q && (sberror_q == SBERR_NONE) && !sbbusyerror_q) begin
                                        if (sbaccess_q <= 3'd2) begin
                                            sba_state_q   <= SBA_RD_ADDR;
                                            sba_tx_addr_q <= dmi_req_data_i;
                                            sba_tx_size_q <= sbaccess_q;
                                        end else begin
                                            sberror_q <= SBERR_UNSUPPORTED;
                                        end
                                    end
                                end
                            end

                            DM_SBDATA0: begin
                                if (sbbusy) begin
                                    sbbusyerror_q <= 1'b1;
                                end else if ((sberror_q == SBERR_NONE) && !sbbusyerror_q) begin
                                    sbdata0_q <= dmi_req_data_i;
                                    if (sbaccess_q <= 3'd2) begin
                                        sba_state_q   <= SBA_WR_ADDR;
                                        sba_aw_done_q <= 1'b0;
                                        sba_w_done_q  <= 1'b0;
                                        sba_tx_addr_q <= sbaddress0_q;
                                        sba_tx_data_q <= dmi_req_data_i;
                                        sba_tx_size_q <= sbaccess_q;
                                    end else begin
                                        sberror_q <= SBERR_UNSUPPORTED;
                                    end
                                end
                            end

                            default: begin
                            end
                        endcase
                    end
                end
            end
        end
    end

    // ========================================================================
    // 5. 输出端口连接与 SBA AXI4-Full 主端驱动
    // ========================================================================
    assign ndmreset_o         = ndmreset_q;
    assign dbg_halt_req_o     = haltreq_q;
    assign dbg_resume_req_o   = resume_req_pulse_q;
    assign dbg_resethaltreq_o = resethaltreq_q;

    assign dbg_gpr_we_o       = dbg_gpr_we_q;
    assign dbg_gpr_addr_o     = dbg_gpr_addr_q;
    assign dbg_gpr_wdata_o    = dbg_gpr_wdata_q;

    assign dbg_csr_we_o       = dbg_csr_we_q;
    assign dbg_csr_addr_o     = dbg_csr_addr_q;
    assign dbg_csr_wdata_o    = dbg_csr_wdata_q;

    assign dbg_progbuf_run_o  = dbg_progbuf_run_q;
    assign dbg_progbuf0_o     = progbuf_q[0];
    assign dbg_progbuf1_o     = progbuf_q[1];
    assign dbg_progbuf2_o     = progbuf_q[2];
    assign dbg_progbuf3_o     = progbuf_q[3];

    // SBA AXI4-Full 主端驱动（经 axi_m1_dbg_mux S1 双向寄存切片接入系统互连）
    assign SBA_AXI_AWID    = {ID_WIDTH{1'b0}};
    assign SBA_AXI_AWADDR  = {{(ADDR_WIDTH-32){1'b0}}, sba_tx_addr_q};
    assign SBA_AXI_AWLEN   = 8'd0;
    assign SBA_AXI_AWSIZE  = sba_tx_size_q;
    assign SBA_AXI_AWBURST = 2'b01; // INCR
    assign SBA_AXI_AWLOCK  = 1'b0;
    assign SBA_AXI_AWCACHE = 4'b0000;
    assign SBA_AXI_AWPROT  = 3'b000;
    assign SBA_AXI_AWQOS   = 4'b0000;
    assign SBA_AXI_AWVALID = (sba_state_q == SBA_WR_ADDR) && !sba_aw_done_q;

    assign SBA_AXI_WDATA   = {{(DATA_WIDTH-32){1'b0}}, sba_wdata_32};
    assign SBA_AXI_WSTRB   = {{((DATA_WIDTH/8)-4){1'b0}}, sba_wstrb_32};
    assign SBA_AXI_WLAST   = 1'b1;
    assign SBA_AXI_WVALID  = (sba_state_q == SBA_WR_ADDR) && !sba_w_done_q;
    assign SBA_AXI_BREADY  = (sba_state_q == SBA_WR_RESP);

    assign SBA_AXI_ARID    = {ID_WIDTH{1'b0}};
    assign SBA_AXI_ARADDR  = {{(ADDR_WIDTH-32){1'b0}}, sba_tx_addr_q};
    assign SBA_AXI_ARLEN   = 8'd0;
    assign SBA_AXI_ARSIZE  = sba_tx_size_q;
    assign SBA_AXI_ARBURST = 2'b01;
    assign SBA_AXI_ARLOCK  = 1'b0;
    assign SBA_AXI_ARCACHE = 4'b0000;
    assign SBA_AXI_ARPROT  = 3'b000;
    assign SBA_AXI_ARQOS   = 4'b0000;
    assign SBA_AXI_ARVALID = (sba_state_q == SBA_RD_ADDR);
    assign SBA_AXI_RREADY  = (sba_state_q == SBA_RD_DATA);

    // 显式吸收未用高位信号以保持零 Lint 告警
    logic unused_sba_signals;
    assign unused_sba_signals = (^SBA_AXI_BID) ^ (^SBA_AXI_RID) ^ SBA_AXI_RLAST;

endmodule

`default_nettype wire
