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
// 模块名称: jtag_dm_top
// 功能描述: JTAG DTM + RISC-V Debug Module 顶层封装。
//           1. 上游通过 jtag_dtm 在 150 MHz 系统时钟域对 JTAG 引脚过采样并完成
//              TAP 状态机与 DMI 协议转换，避免独立 TCK 时钟域及异步 FIFO；
//           2. 内部以单驱动 DMI 总线连接 jtag_dm，实现核运行控制、抽象指令访问
//              GPR/CSR、Program Buffer 执行与 System Bus Access (SBA) 主控；
//           3. 对外输出至处理器核调试接口（配套 150 MHz 双向寄存切片与 2 拍读对齐）
//              以及 SBA AXI4-Full 主端接口（接入 axi_m1_dbg_mux S1 双向寄存切片）。
// ============================================================================
module jtag_dm_top #(
    parameter logic [31:0] IDCODE_VALUE = 32'h1E20_0A6D,
    parameter int          ID_WIDTH     = `BUS_ID_WIDTH,
    parameter int          ADDR_WIDTH   = `BUS_ADDR_WIDTH,
    parameter int          DATA_WIDTH   = `BUS_DATA_WIDTH
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // JTAG 外部引脚
    input  wire                        jtag_tck_i,
    input  wire                        jtag_tms_i,
    input  wire                        jtag_tdi_i,
    output wire                        jtag_tdo_o,
    input  wire                        jtag_trst_n_i,

    // 处理器核调试控制与状态接口
    output wire                        ndmreset_o,
    output wire                        dbg_halt_req_o,
    output wire                        dbg_resume_req_o,
    output wire                        dbg_resethaltreq_o,
    input  wire                        core_halted_i,
    input  wire                        core_resume_ack_i,

    // 抽象指令直接访问 GPR/CSR 接口
    output wire                        dbg_gpr_we_o,
    output wire [4:0]                  dbg_gpr_addr_o,
    output wire [31:0]                 dbg_gpr_wdata_o,
    input  wire [31:0]                 dbg_gpr_rdata_i,

    output wire                        dbg_csr_we_o,
    output wire [11:0]                 dbg_csr_addr_o,
    output wire [31:0]                 dbg_csr_wdata_o,
    input  wire [31:0]                 dbg_csr_rdata_i,

    // Program Buffer 接口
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
    // 1. 内部参数与 DMI 互联信号（jtag_dtm <-> jtag_dm 单时钟域同步握手）
    // ========================================================================
    localparam int ABITS = 7;

    logic             dmi_req_valid;
    logic             dmi_req_ready;
    logic [ABITS-1:0] dmi_req_addr;
    logic [31:0]      dmi_req_data;
    logic [1:0]       dmi_req_op;
    logic             dmi_resp_valid;
    logic [31:0]      dmi_resp_data;
    logic [1:0]       dmi_resp_op;

    // ========================================================================
    // 2. JTAG 传输模块例化（150 MHz 系统时钟域过采样 TAP + DMI 主端）
    // ========================================================================
    jtag_dtm #(
        .IDCODE_VALUE(IDCODE_VALUE),
        .ABITS       (ABITS)
    ) u_jtag_dtm (
        .clk             (clk),
        .rst_n           (rst_n),
        .jtag_tck_i      (jtag_tck_i),
        .jtag_tms_i      (jtag_tms_i),
        .jtag_tdi_i      (jtag_tdi_i),
        .jtag_tdo_o      (jtag_tdo_o),
        .jtag_trst_n_i   (jtag_trst_n_i),
        .dmi_req_valid_o (dmi_req_valid),
        .dmi_req_ready_i (dmi_req_ready),
        .dmi_req_addr_o  (dmi_req_addr),
        .dmi_req_data_o  (dmi_req_data),
        .dmi_req_op_o    (dmi_req_op),
        .dmi_resp_valid_i(dmi_resp_valid),
        .dmi_resp_data_i (dmi_resp_data),
        .dmi_resp_op_i   (dmi_resp_op)
    );

    // ========================================================================
    // 3. RISC-V 调试模块例化（DMI 从端 + 抽象指令/ProgBuf + SBA AXI4 主端）
    // ========================================================================
    jtag_dm #(
        .ABITS     (ABITS),
        .ID_WIDTH  (ID_WIDTH),
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH)
    ) u_jtag_dm (
        .clk               (clk),
        .rst_n             (rst_n),
        .dmi_req_valid_i   (dmi_req_valid),
        .dmi_req_ready_o   (dmi_req_ready),
        .dmi_req_addr_i    (dmi_req_addr),
        .dmi_req_data_i    (dmi_req_data),
        .dmi_req_op_i      (dmi_req_op),
        .dmi_resp_valid_o  (dmi_resp_valid),
        .dmi_resp_data_o   (dmi_resp_data),
        .dmi_resp_op_o     (dmi_resp_op),
        .ndmreset_o        (ndmreset_o),
        .dbg_halt_req_o    (dbg_halt_req_o),
        .dbg_resume_req_o  (dbg_resume_req_o),
        .dbg_resethaltreq_o(dbg_resethaltreq_o),
        .core_halted_i     (core_halted_i),
        .core_resume_ack_i (core_resume_ack_i),
        .dbg_gpr_we_o      (dbg_gpr_we_o),
        .dbg_gpr_addr_o    (dbg_gpr_addr_o),
        .dbg_gpr_wdata_o   (dbg_gpr_wdata_o),
        .dbg_gpr_rdata_i   (dbg_gpr_rdata_i),
        .dbg_csr_we_o      (dbg_csr_we_o),
        .dbg_csr_addr_o    (dbg_csr_addr_o),
        .dbg_csr_wdata_o   (dbg_csr_wdata_o),
        .dbg_csr_rdata_i   (dbg_csr_rdata_i),
        .dbg_progbuf_run_o (dbg_progbuf_run_o),
        .dbg_progbuf_done_i(dbg_progbuf_done_i),
        .dbg_progbuf0_o    (dbg_progbuf0_o),
        .dbg_progbuf1_o    (dbg_progbuf1_o),
        .dbg_progbuf2_o    (dbg_progbuf2_o),
        .dbg_progbuf3_o    (dbg_progbuf3_o),
        .SBA_AXI_AWID      (SBA_AXI_AWID),
        .SBA_AXI_AWADDR    (SBA_AXI_AWADDR),
        .SBA_AXI_AWLEN     (SBA_AXI_AWLEN),
        .SBA_AXI_AWSIZE    (SBA_AXI_AWSIZE),
        .SBA_AXI_AWBURST   (SBA_AXI_AWBURST),
        .SBA_AXI_AWLOCK    (SBA_AXI_AWLOCK),
        .SBA_AXI_AWCACHE   (SBA_AXI_AWCACHE),
        .SBA_AXI_AWPROT    (SBA_AXI_AWPROT),
        .SBA_AXI_AWQOS     (SBA_AXI_AWQOS),
        .SBA_AXI_AWVALID   (SBA_AXI_AWVALID),
        .SBA_AXI_AWREADY   (SBA_AXI_AWREADY),
        .SBA_AXI_WDATA     (SBA_AXI_WDATA),
        .SBA_AXI_WSTRB     (SBA_AXI_WSTRB),
        .SBA_AXI_WLAST     (SBA_AXI_WLAST),
        .SBA_AXI_WVALID    (SBA_AXI_WVALID),
        .SBA_AXI_WREADY    (SBA_AXI_WREADY),
        .SBA_AXI_BID       (SBA_AXI_BID),
        .SBA_AXI_BRESP     (SBA_AXI_BRESP),
        .SBA_AXI_BVALID    (SBA_AXI_BVALID),
        .SBA_AXI_BREADY    (SBA_AXI_BREADY),
        .SBA_AXI_ARID      (SBA_AXI_ARID),
        .SBA_AXI_ARADDR    (SBA_AXI_ARADDR),
        .SBA_AXI_ARLEN     (SBA_AXI_ARLEN),
        .SBA_AXI_ARSIZE    (SBA_AXI_ARSIZE),
        .SBA_AXI_ARBURST   (SBA_AXI_ARBURST),
        .SBA_AXI_ARLOCK    (SBA_AXI_ARLOCK),
        .SBA_AXI_ARCACHE   (SBA_AXI_ARCACHE),
        .SBA_AXI_ARPROT    (SBA_AXI_ARPROT),
        .SBA_AXI_ARQOS     (SBA_AXI_ARQOS),
        .SBA_AXI_ARVALID   (SBA_AXI_ARVALID),
        .SBA_AXI_ARREADY   (SBA_AXI_ARREADY),
        .SBA_AXI_RID       (SBA_AXI_RID),
        .SBA_AXI_RDATA     (SBA_AXI_RDATA),
        .SBA_AXI_RRESP     (SBA_AXI_RRESP),
        .SBA_AXI_RLAST     (SBA_AXI_RLAST),
        .SBA_AXI_RVALID    (SBA_AXI_RVALID),
        .SBA_AXI_RREADY    (SBA_AXI_RREADY)
    );

endmodule

`default_nettype wire
