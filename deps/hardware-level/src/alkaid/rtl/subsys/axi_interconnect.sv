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

// -----------------------------------------------------------------------------
// Dedicated mems-style AXI-Lite interconnect
// -----------------------------------------------------------------------------
// Master 0: read-only AXI-Lite master, normally used by instruction fetch.
// Master 1: read/write AXI-Lite master, normally used by data/system accesses.
//
// This version keeps the top-level AXI-Lite port style of axi_interconnect, but
// the internal arbitration/counting structure follows mems:
//   * M0 and M1 share IMEM/ITCM read channel, with M1 priority.
//   * M1 can access IMEM/DMEM/Debug/APB/CLINT/PLIC.
//   * R/W/B routing is selected by per-slave outstanding counters and one-hot
//     priority registers.
//   * No RAM is instantiated internally; IMEM/DMEM are exported as AXI-Lite
//     slave-side ports.
// -----------------------------------------------------------------------------
module axi_interconnect #(
    parameter int C_AXI_ID_WIDTH   = 2,   // kept for top-level parameter compatibility
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32
) (
    // 全局信号
    input wire clk,
    input wire rst_n,

    // Master 0 接口：只读 AXI-Lite
    input  wire [C_AXI_ADDR_WIDTH-1:0] M0_AXI_ARADDR,
    input  wire [                 2:0] M0_AXI_ARPROT,
    input  wire                       M0_AXI_ARVALID,
    output wire                       M0_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] M0_AXI_RDATA,
    output wire [                 1:0] M0_AXI_RRESP,
    output wire                       M0_AXI_RVALID,
    input  wire                       M0_AXI_RREADY,

    // Master 1 接口：读写 AXI-Lite
    input  wire [C_AXI_ADDR_WIDTH-1:0]     M1_AXI_AWADDR,
    input  wire [                 2:0]     M1_AXI_AWPROT,
    input  wire                           M1_AXI_AWVALID,
    output wire                           M1_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     M1_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] M1_AXI_WSTRB,
    input  wire                           M1_AXI_WVALID,
    output wire                           M1_AXI_WREADY,
    output wire [                 1:0]     M1_AXI_BRESP,
    output wire                           M1_AXI_BVALID,
    input  wire                           M1_AXI_BREADY,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     M1_AXI_ARADDR,
    input  wire [                 2:0]     M1_AXI_ARPROT,
    input  wire                           M1_AXI_ARVALID,
    output wire                           M1_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     M1_AXI_RDATA,
    output wire [                 1:0]     M1_AXI_RRESP,
    output wire                           M1_AXI_RVALID,
    input  wire                           M1_AXI_RREADY,

    // APB AXI-Lite 接口
    output wire                                  OM0_AXI_ACLK,
    output wire                                  OM0_AXI_ARESETN,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM0_AXI_AWADDR,
    output wire [                         2 : 0] OM0_AXI_AWPROT,
    output wire                                  OM0_AXI_AWVALID,
    input  wire                                  OM0_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0]     OM0_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0]     OM0_AXI_WSTRB,
    output wire                                  OM0_AXI_WVALID,
    input  wire                                  OM0_AXI_WREADY,
    input  wire [                         1 : 0] OM0_AXI_BRESP,
    input  wire                                  OM0_AXI_BVALID,
    output wire                                  OM0_AXI_BREADY,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM0_AXI_ARADDR,
    output wire [                         2 : 0] OM0_AXI_ARPROT,
    output wire                                  OM0_AXI_ARVALID,
    input  wire                                  OM0_AXI_ARREADY,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0]     OM0_AXI_RDATA,
    input  wire [                         1 : 0] OM0_AXI_RRESP,
    input  wire                                  OM0_AXI_RVALID,
    output wire                                  OM0_AXI_RREADY,

    // CLINT AXI-Lite 接口
    output wire                                  OM1_AXI_ACLK,
    output wire                                  OM1_AXI_ARESETN,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM1_AXI_AWADDR,
    output wire [                         2 : 0] OM1_AXI_AWPROT,
    output wire                                  OM1_AXI_AWVALID,
    input  wire                                  OM1_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0]     OM1_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0]     OM1_AXI_WSTRB,
    output wire                                  OM1_AXI_WVALID,
    input  wire                                  OM1_AXI_WREADY,
    input  wire [                         1 : 0] OM1_AXI_BRESP,
    input  wire                                  OM1_AXI_BVALID,
    output wire                                  OM1_AXI_BREADY,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM1_AXI_ARADDR,
    output wire [                         2 : 0] OM1_AXI_ARPROT,
    output wire                                  OM1_AXI_ARVALID,
    input  wire                                  OM1_AXI_ARREADY,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0]     OM1_AXI_RDATA,
    input  wire [                         1 : 0] OM1_AXI_RRESP,
    input  wire                                  OM1_AXI_RVALID,
    output wire                                  OM1_AXI_RREADY,

    // PLIC AXI-Lite 接口
    output wire                                  OM2_AXI_ACLK,
    output wire                                  OM2_AXI_ARESETN,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM2_AXI_AWADDR,
    output wire [                         2 : 0] OM2_AXI_AWPROT,
    output wire                                  OM2_AXI_AWVALID,
    input  wire                                  OM2_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0]     OM2_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0]     OM2_AXI_WSTRB,
    output wire                                  OM2_AXI_WVALID,
    input  wire                                  OM2_AXI_WREADY,
    input  wire [                         1 : 0] OM2_AXI_BRESP,
    input  wire                                  OM2_AXI_BVALID,
    output wire                                  OM2_AXI_BREADY,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM2_AXI_ARADDR,
    output wire [                         2 : 0] OM2_AXI_ARPROT,
    output wire                                  OM2_AXI_ARVALID,
    input  wire                                  OM2_AXI_ARREADY,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0]     OM2_AXI_RDATA,
    input  wire [                         1 : 0] OM2_AXI_RRESP,
    input  wire                                  OM2_AXI_RVALID,
    output wire                                  OM2_AXI_RREADY,

    // IMEM/ITCM AXI-Lite 接口
    output wire [C_AXI_ADDR_WIDTH-1:0]     IMEM_AXI_AWADDR,
    output wire [                 2:0]     IMEM_AXI_AWPROT,
    output wire                           IMEM_AXI_AWVALID,
    input  wire                           IMEM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     IMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] IMEM_AXI_WSTRB,
    output wire                           IMEM_AXI_WVALID,
    input  wire                           IMEM_AXI_WREADY,
    input  wire [                 1:0]     IMEM_AXI_BRESP,
    input  wire                           IMEM_AXI_BVALID,
    output wire                           IMEM_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0]     IMEM_AXI_ARADDR,
    output wire [                 2:0]     IMEM_AXI_ARPROT,
    output wire                           IMEM_AXI_ARVALID,
    input  wire                           IMEM_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     IMEM_AXI_RDATA,
    input  wire [                 1:0]     IMEM_AXI_RRESP,
    input  wire                           IMEM_AXI_RVALID,
    output wire                           IMEM_AXI_RREADY,

    // DMEM/DTCM AXI-Lite 接口
    output wire [C_AXI_ADDR_WIDTH-1:0]     DMEM_AXI_AWADDR,
    output wire [                 2:0]     DMEM_AXI_AWPROT,
    output wire                           DMEM_AXI_AWVALID,
    input  wire                           DMEM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     DMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DMEM_AXI_WSTRB,
    output wire                           DMEM_AXI_WVALID,
    input  wire                           DMEM_AXI_WREADY,
    input  wire [                 1:0]     DMEM_AXI_BRESP,
    input  wire                           DMEM_AXI_BVALID,
    output wire                           DMEM_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DMEM_AXI_ARADDR,
    output wire [                 2:0]     DMEM_AXI_ARPROT,
    output wire                           DMEM_AXI_ARVALID,
    input  wire                           DMEM_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     DMEM_AXI_RDATA,
    input  wire [                 1:0]     DMEM_AXI_RRESP,
    input  wire                           DMEM_AXI_RVALID,
    output wire                           DMEM_AXI_RREADY,

    // Debug Module AXI-Lite 接口
    output wire [C_AXI_ADDR_WIDTH-1:0]     DM_AXI_AWADDR,
    output wire [                 2:0]     DM_AXI_AWPROT,
    output wire                           DM_AXI_AWVALID,
    input  wire                           DM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     DM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DM_AXI_WSTRB,
    output wire                           DM_AXI_WVALID,
    input  wire                           DM_AXI_WREADY,
    input  wire [                 1:0]     DM_AXI_BRESP,
    input  wire                           DM_AXI_BVALID,
    output wire                           DM_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DM_AXI_ARADDR,
    output wire [                 2:0]     DM_AXI_ARPROT,
    output wire                           DM_AXI_ARVALID,
    input  wire                           DM_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     DM_AXI_RDATA,
    input  wire [                 1:0]     DM_AXI_RRESP,
    input  wire                           DM_AXI_RVALID,
    output wire                           DM_AXI_RREADY
);

    localparam int AXI_STRB_WIDTH = C_AXI_DATA_WIDTH / 8;
    localparam logic [1:0] AXI_RESP_OKAY = 2'b00;

    // 保留参数 ABI，避免未使用参数告警。
    wire unused_axi_id_width = (C_AXI_ID_WIDTH != 0);
    wire unused_axi_resp_okay = |AXI_RESP_OKAY;

    // -------------------------------------------------------------------------
    // Address map：优先使用 axi_interconnect 命名，缺省回退到 mems 命名。
    // -------------------------------------------------------------------------
`ifdef IMEM_BASE_ADDR
    localparam logic [C_AXI_ADDR_WIDTH-1:0] IMEM_BASE_ADDR_L = `IMEM_BASE_ADDR;
`else
    localparam logic [C_AXI_ADDR_WIDTH-1:0] IMEM_BASE_ADDR_L = `ITCM_BASE_ADDR;
`endif

`ifdef IMEM_ADDR_WIDTH
    localparam int unsigned IMEM_ADDR_WIDTH_L = `IMEM_ADDR_WIDTH;
`else
    localparam int unsigned IMEM_ADDR_WIDTH_L = `ITCM_ADDR_WIDTH;
`endif

`ifdef DMEM_BASE_ADDR
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DMEM_BASE_ADDR_L = `DMEM_BASE_ADDR;
`else
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DMEM_BASE_ADDR_L = `DTCM_BASE_ADDR;
`endif

`ifdef DMEM_ADDR_WIDTH
    localparam int unsigned DMEM_ADDR_WIDTH_L = `DMEM_ADDR_WIDTH;
`else
    localparam int unsigned DMEM_ADDR_WIDTH_L = `DTCM_ADDR_WIDTH;
`endif

`ifdef DM_BASE_ADDR
    localparam logic HAS_DM_L = 1'b1;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DM_BASE_ADDR_L = `DM_BASE_ADDR;
`elsif DEBUG_BASE_ADDR
    localparam logic HAS_DM_L = 1'b1;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DM_BASE_ADDR_L = `DEBUG_BASE_ADDR;
`else
    localparam logic HAS_DM_L = 1'b0;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DM_BASE_ADDR_L = '0;
`endif

`ifdef DM_ADDR_WIDTH
    localparam int unsigned DM_ADDR_WIDTH_L = `DM_ADDR_WIDTH;
`elsif DM_AXI_ADDR_WIDTH
    localparam int unsigned DM_ADDR_WIDTH_L = `DM_AXI_ADDR_WIDTH;
`elsif DEBUG_ADDR_WIDTH
    localparam int unsigned DM_ADDR_WIDTH_L = `DEBUG_ADDR_WIDTH;
`else
    localparam int unsigned DM_ADDR_WIDTH_L = 12;
`endif

    localparam logic [C_AXI_ADDR_WIDTH-1:0] APB_BASE_ADDR_L   = `APB_BASE_ADDR;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] CLINT_BASE_ADDR_L = `CLINT_BASE_ADDR;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] PLIC_BASE_ADDR_L  = `PLIC_BASE_ADDR;

`ifdef APB_ADDR_WIDTH
    localparam int unsigned APB_ADDR_WIDTH_L = `APB_ADDR_WIDTH;
`elsif APB_AXI_ADDR_WIDTH
    localparam int unsigned APB_ADDR_WIDTH_L = `APB_AXI_ADDR_WIDTH;
`else
    localparam int unsigned APB_ADDR_WIDTH_L = 16;
`endif

`ifdef CLINT_ADDR_WIDTH
    localparam int unsigned CLINT_ADDR_WIDTH_L = `CLINT_ADDR_WIDTH;
`elsif CLINT_AXI_ADDR_WIDTH
    localparam int unsigned CLINT_ADDR_WIDTH_L = `CLINT_AXI_ADDR_WIDTH;
`else
    localparam int unsigned CLINT_ADDR_WIDTH_L = 16;
`endif

`ifdef PLIC_ADDR_WIDTH
    localparam int unsigned PLIC_ADDR_WIDTH_L = `PLIC_ADDR_WIDTH;
`elsif PLIC_AXI_ADDR_WIDTH
    localparam int unsigned PLIC_ADDR_WIDTH_L = `PLIC_AXI_ADDR_WIDTH;
`else
    localparam int unsigned PLIC_ADDR_WIDTH_L = 20;
`endif

    function automatic logic hit_region(
        input logic [C_AXI_ADDR_WIDTH-1:0] addr,
        input logic [C_AXI_ADDR_WIDTH-1:0] base,
        input int unsigned                 low_addr_bits
    );
        logic [C_AXI_ADDR_WIDTH-1:0] mask;
        begin
            if (low_addr_bits >= C_AXI_ADDR_WIDTH) begin
                mask = '0;
            end else if (low_addr_bits == 0) begin
                mask = '1;
            end else begin
                mask = ({C_AXI_ADDR_WIDTH{1'b1}} << low_addr_bits);
            end
            hit_region = ((addr & mask) == (base & mask));
        end
    endfunction

    // 地址解码逻辑
    wire is_m0_imem_r = hit_region(M0_AXI_ARADDR, IMEM_BASE_ADDR_L, IMEM_ADDR_WIDTH_L);

    wire is_m1_imem_r  = hit_region(M1_AXI_ARADDR, IMEM_BASE_ADDR_L,  IMEM_ADDR_WIDTH_L);
    wire is_m1_dmem_r  = hit_region(M1_AXI_ARADDR, DMEM_BASE_ADDR_L,  DMEM_ADDR_WIDTH_L);
    wire is_m1_dm_r    = HAS_DM_L && hit_region(M1_AXI_ARADDR, DM_BASE_ADDR_L,    DM_ADDR_WIDTH_L);
    wire is_m1_apb_r   = hit_region(M1_AXI_ARADDR, APB_BASE_ADDR_L,   APB_ADDR_WIDTH_L);
    wire is_m1_clint_r = hit_region(M1_AXI_ARADDR, CLINT_BASE_ADDR_L, CLINT_ADDR_WIDTH_L);
    wire is_m1_plic_r  = hit_region(M1_AXI_ARADDR, PLIC_BASE_ADDR_L,  PLIC_ADDR_WIDTH_L);

    wire is_m1_imem_w  = hit_region(M1_AXI_AWADDR, IMEM_BASE_ADDR_L,  IMEM_ADDR_WIDTH_L);
    wire is_m1_dmem_w  = hit_region(M1_AXI_AWADDR, DMEM_BASE_ADDR_L,  DMEM_ADDR_WIDTH_L);
    wire is_m1_dm_w    = HAS_DM_L && hit_region(M1_AXI_AWADDR, DM_BASE_ADDR_L,    DM_ADDR_WIDTH_L);
    wire is_m1_apb_w   = hit_region(M1_AXI_AWADDR, APB_BASE_ADDR_L,   APB_ADDR_WIDTH_L);
    wire is_m1_clint_w = hit_region(M1_AXI_AWADDR, CLINT_BASE_ADDR_L, CLINT_ADDR_WIDTH_L);
    wire is_m1_plic_w  = hit_region(M1_AXI_AWADDR, PLIC_BASE_ADDR_L,  PLIC_ADDR_WIDTH_L);

    // ==================== 主机间仲裁逻辑（M0 vs M1 对 IMEM）====================
    wire m0_has_imem_ar_req;
    wire m1_has_imem_ar_req;
    wire m0_imem_ar_grant;
    wire m1_imem_ar_grant;

    // ==================== 从机选择逻辑（M1 对各从机）====================
    wire m1_has_dmem_ar_req;
    wire m1_has_dm_ar_req;
    wire m1_has_apb_ar_req;
    wire m1_has_clint_ar_req;
    wire m1_has_plic_ar_req;
    wire m1_dmem_ar_grant;
    wire m1_dm_ar_grant;
    wire m1_apb_ar_grant;
    wire m1_clint_ar_grant;
    wire m1_plic_ar_grant;

    // ==================== 读数据通道仲裁 ====================
    wire m0_select_imem_r;
    wire m1_select_imem_r;
    wire m1_select_dmem_r;
    wire m1_select_dm_r;
    wire m1_select_apb_r;
    wire m1_select_clint_r;
    wire m1_select_plic_r;
    wire m0_imem_rready;
    wire m1_imem_rready;
    wire m1_dmem_rready;
    wire m1_dm_rready;
    wire m1_apb_rready;
    wire m1_clint_rready;
    wire m1_plic_rready;

    // ==================== 写事务仲裁逻辑 ====================
    wire m1_has_imem_aw_req;
    wire m1_has_dmem_aw_req;
    wire m1_has_dm_aw_req;
    wire m1_has_apb_aw_req;
    wire m1_has_clint_aw_req;
    wire m1_has_plic_aw_req;
    wire m1_imem_aw_grant;
    wire m1_dmem_aw_grant;
    wire m1_dm_aw_grant;
    wire m1_apb_aw_grant;
    wire m1_clint_aw_grant;
    wire m1_plic_aw_grant;
    wire m1_select_imem_w;
    wire m1_select_dmem_w;
    wire m1_select_dm_w;
    wire m1_select_apb_w;
    wire m1_select_clint_w;
    wire m1_select_plic_w;
    wire m1_select_imem_b;
    wire m1_select_dmem_b;
    wire m1_select_dm_b;
    wire m1_select_apb_b;
    wire m1_select_clint_b;
    wire m1_select_plic_b;

    // ==================== outstanding计数器和事务信号分组 ====================
    // ----------- R通道（读）相关 -----------
    wire [3:0] m0_imem_r_outstanding_cnt;
    wire [3:0] m1_imem_r_outstanding_cnt;
    wire [3:0] m1_dmem_r_outstanding_cnt;
    wire [3:0] m1_dm_r_outstanding_cnt;
    wire [3:0] m1_apb_r_outstanding_cnt;
    wire [3:0] m1_clint_r_outstanding_cnt;
    wire [3:0] m1_plic_r_outstanding_cnt;

    wire m0_has_active_imem_r = m0_imem_r_outstanding_cnt > 0;
    wire m1_has_active_imem_r = m1_imem_r_outstanding_cnt > 0;
    wire m1_has_active_dmem_r = m1_dmem_r_outstanding_cnt > 0;
    wire m1_has_active_dm_r = m1_dm_r_outstanding_cnt > 0;
    wire m1_has_active_apb_r = m1_apb_r_outstanding_cnt > 0;
    wire m1_has_active_clint_r = m1_clint_r_outstanding_cnt > 0;
    wire m1_has_active_plic_r = m1_plic_r_outstanding_cnt > 0;

    wire m0_imem_ar_trans = M0_AXI_ARVALID && M0_AXI_ARREADY && is_m0_imem_r;
    wire m0_imem_r_trans  = M0_AXI_RVALID && M0_AXI_RREADY;

    wire m1_imem_ar_trans  = M1_AXI_ARVALID && M1_AXI_ARREADY && is_m1_imem_r;
    wire m1_dmem_ar_trans  = M1_AXI_ARVALID && M1_AXI_ARREADY && is_m1_dmem_r;
    wire m1_dm_ar_trans    = M1_AXI_ARVALID && M1_AXI_ARREADY && is_m1_dm_r;
    wire m1_apb_ar_trans   = M1_AXI_ARVALID && M1_AXI_ARREADY && is_m1_apb_r;
    wire m1_clint_ar_trans = M1_AXI_ARVALID && M1_AXI_ARREADY && is_m1_clint_r;
    wire m1_plic_ar_trans  = M1_AXI_ARVALID && M1_AXI_ARREADY && is_m1_plic_r;

    wire m1_imem_r_trans  = M1_AXI_RVALID && M1_AXI_RREADY && m1_select_imem_r;
    wire m1_dmem_r_trans  = M1_AXI_RVALID && M1_AXI_RREADY && m1_select_dmem_r;
    wire m1_dm_r_trans    = M1_AXI_RVALID && M1_AXI_RREADY && m1_select_dm_r;
    wire m1_apb_r_trans   = M1_AXI_RVALID && M1_AXI_RREADY && m1_select_apb_r;
    wire m1_clint_r_trans = M1_AXI_RVALID && M1_AXI_RREADY && m1_select_clint_r;
    wire m1_plic_r_trans  = M1_AXI_RVALID && M1_AXI_RREADY && m1_select_plic_r;

    // ----------- W通道（写数据）相关 -----------
    wire [3:0] m1_imem_w_outstanding_cnt;
    wire [3:0] m1_dmem_w_outstanding_cnt;
    wire [3:0] m1_dm_w_outstanding_cnt;
    wire [3:0] m1_apb_w_outstanding_cnt;
    wire [3:0] m1_clint_w_outstanding_cnt;
    wire [3:0] m1_plic_w_outstanding_cnt;

    wire m1_has_active_imem_w = m1_imem_w_outstanding_cnt > 0;
    wire m1_has_active_dmem_w = m1_dmem_w_outstanding_cnt > 0;
    wire m1_has_active_dm_w = m1_dm_w_outstanding_cnt > 0;
    wire m1_has_active_apb_w = m1_apb_w_outstanding_cnt > 0;
    wire m1_has_active_clint_w = m1_clint_w_outstanding_cnt > 0;
    wire m1_has_active_plic_w = m1_plic_w_outstanding_cnt > 0;

    wire m1_imem_aw_trans  = M1_AXI_AWVALID && M1_AXI_AWREADY && is_m1_imem_w;
    wire m1_dmem_aw_trans  = M1_AXI_AWVALID && M1_AXI_AWREADY && is_m1_dmem_w;
    wire m1_dm_aw_trans    = M1_AXI_AWVALID && M1_AXI_AWREADY && is_m1_dm_w;
    wire m1_apb_aw_trans   = M1_AXI_AWVALID && M1_AXI_AWREADY && is_m1_apb_w;
    wire m1_clint_aw_trans = M1_AXI_AWVALID && M1_AXI_AWREADY && is_m1_clint_w;
    wire m1_plic_aw_trans  = M1_AXI_AWVALID && M1_AXI_AWREADY && is_m1_plic_w;

    wire m1_imem_w_trans  = M1_AXI_WVALID && IMEM_AXI_WREADY && m1_select_imem_w;
    wire m1_dmem_w_trans  = M1_AXI_WVALID && DMEM_AXI_WREADY && m1_select_dmem_w;
    wire m1_dm_w_trans    = M1_AXI_WVALID && DM_AXI_WREADY   && m1_select_dm_w;
    wire m1_apb_w_trans   = M1_AXI_WVALID && OM0_AXI_WREADY  && m1_select_apb_w;
    wire m1_clint_w_trans = M1_AXI_WVALID && OM1_AXI_WREADY  && m1_select_clint_w;
    wire m1_plic_w_trans  = M1_AXI_WVALID && OM2_AXI_WREADY  && m1_select_plic_w;

    // ----------- B通道（写响应）相关 -----------
    wire [3:0] m1_imem_b_outstanding_cnt;
    wire [3:0] m1_dmem_b_outstanding_cnt;
    wire [3:0] m1_dm_b_outstanding_cnt;
    wire [3:0] m1_apb_b_outstanding_cnt;
    wire [3:0] m1_clint_b_outstanding_cnt;
    wire [3:0] m1_plic_b_outstanding_cnt;

    wire m1_has_active_imem_b = m1_imem_b_outstanding_cnt > 0;
    wire m1_has_active_dmem_b = m1_dmem_b_outstanding_cnt > 0;
    wire m1_has_active_dm_b = m1_dm_b_outstanding_cnt > 0;
    wire m1_has_active_apb_b = m1_apb_b_outstanding_cnt > 0;
    wire m1_has_active_clint_b = m1_clint_b_outstanding_cnt > 0;
    wire m1_has_active_plic_b = m1_plic_b_outstanding_cnt > 0;

    wire m1_imem_b_trans  = IMEM_AXI_BVALID && M1_AXI_BREADY && m1_select_imem_b;
    wire m1_dmem_b_trans  = DMEM_AXI_BVALID && M1_AXI_BREADY && m1_select_dmem_b;
    wire m1_dm_b_trans    = DM_AXI_BVALID   && M1_AXI_BREADY && m1_select_dm_b;
    wire m1_apb_b_trans   = OM0_AXI_BVALID  && M1_AXI_BREADY && m1_select_apb_b;
    wire m1_clint_b_trans = OM1_AXI_BVALID  && M1_AXI_BREADY && m1_select_clint_b;
    wire m1_plic_b_trans  = OM2_AXI_BVALID  && M1_AXI_BREADY && m1_select_plic_b;

    // ==================== outstanding计数器更新逻辑 ====================
    wire [3:0] m0_imem_r_outstanding_cnt_nxt;
    wire [3:0] m1_imem_r_outstanding_cnt_nxt;
    wire [3:0] m1_dmem_r_outstanding_cnt_nxt;
    wire [3:0] m1_dm_r_outstanding_cnt_nxt;
    wire [3:0] m1_apb_r_outstanding_cnt_nxt;
    wire [3:0] m1_clint_r_outstanding_cnt_nxt;
    wire [3:0] m1_plic_r_outstanding_cnt_nxt;

    wire [3:0] m1_imem_w_outstanding_cnt_nxt;
    wire [3:0] m1_dmem_w_outstanding_cnt_nxt;
    wire [3:0] m1_dm_w_outstanding_cnt_nxt;
    wire [3:0] m1_apb_w_outstanding_cnt_nxt;
    wire [3:0] m1_clint_w_outstanding_cnt_nxt;
    wire [3:0] m1_plic_w_outstanding_cnt_nxt;

    wire [3:0] m1_imem_b_outstanding_cnt_nxt;
    wire [3:0] m1_dmem_b_outstanding_cnt_nxt;
    wire [3:0] m1_dm_b_outstanding_cnt_nxt;
    wire [3:0] m1_apb_b_outstanding_cnt_nxt;
    wire [3:0] m1_clint_b_outstanding_cnt_nxt;
    wire [3:0] m1_plic_b_outstanding_cnt_nxt;

    function automatic [3:0] cnt_nxt(
        input [3:0] cnt,
        input       inc_trans,
        input       dec_trans
    );
        begin
            cnt_nxt = ({4{ inc_trans & ~dec_trans}} & (cnt + 4'd1)) |
                      ({4{~inc_trans &  dec_trans}} & (cnt - 4'd1)) |
                      ({4{(inc_trans & dec_trans) | (~inc_trans & ~dec_trans)}} & cnt);
        end
    endfunction

    assign m0_imem_r_outstanding_cnt_nxt  = cnt_nxt(m0_imem_r_outstanding_cnt,  m0_imem_ar_trans,  m0_imem_r_trans);
    assign m1_imem_r_outstanding_cnt_nxt  = cnt_nxt(m1_imem_r_outstanding_cnt,  m1_imem_ar_trans,  m1_imem_r_trans);
    assign m1_dmem_r_outstanding_cnt_nxt  = cnt_nxt(m1_dmem_r_outstanding_cnt,  m1_dmem_ar_trans,  m1_dmem_r_trans);
    assign m1_dm_r_outstanding_cnt_nxt    = cnt_nxt(m1_dm_r_outstanding_cnt,    m1_dm_ar_trans,    m1_dm_r_trans);
    assign m1_apb_r_outstanding_cnt_nxt   = cnt_nxt(m1_apb_r_outstanding_cnt,   m1_apb_ar_trans,   m1_apb_r_trans);
    assign m1_clint_r_outstanding_cnt_nxt = cnt_nxt(m1_clint_r_outstanding_cnt, m1_clint_ar_trans, m1_clint_r_trans);
    assign m1_plic_r_outstanding_cnt_nxt  = cnt_nxt(m1_plic_r_outstanding_cnt,  m1_plic_ar_trans,  m1_plic_r_trans);

    assign m1_imem_w_outstanding_cnt_nxt  = cnt_nxt(m1_imem_w_outstanding_cnt,  m1_imem_aw_trans,  m1_imem_w_trans);
    assign m1_dmem_w_outstanding_cnt_nxt  = cnt_nxt(m1_dmem_w_outstanding_cnt,  m1_dmem_aw_trans,  m1_dmem_w_trans);
    assign m1_dm_w_outstanding_cnt_nxt    = cnt_nxt(m1_dm_w_outstanding_cnt,    m1_dm_aw_trans,    m1_dm_w_trans);
    assign m1_apb_w_outstanding_cnt_nxt   = cnt_nxt(m1_apb_w_outstanding_cnt,   m1_apb_aw_trans,   m1_apb_w_trans);
    assign m1_clint_w_outstanding_cnt_nxt = cnt_nxt(m1_clint_w_outstanding_cnt, m1_clint_aw_trans, m1_clint_w_trans);
    assign m1_plic_w_outstanding_cnt_nxt  = cnt_nxt(m1_plic_w_outstanding_cnt,  m1_plic_aw_trans,  m1_plic_w_trans);

    assign m1_imem_b_outstanding_cnt_nxt  = cnt_nxt(m1_imem_b_outstanding_cnt,  m1_imem_aw_trans,  m1_imem_b_trans);
    assign m1_dmem_b_outstanding_cnt_nxt  = cnt_nxt(m1_dmem_b_outstanding_cnt,  m1_dmem_aw_trans,  m1_dmem_b_trans);
    assign m1_dm_b_outstanding_cnt_nxt    = cnt_nxt(m1_dm_b_outstanding_cnt,    m1_dm_aw_trans,    m1_dm_b_trans);
    assign m1_apb_b_outstanding_cnt_nxt   = cnt_nxt(m1_apb_b_outstanding_cnt,   m1_apb_aw_trans,   m1_apb_b_trans);
    assign m1_clint_b_outstanding_cnt_nxt = cnt_nxt(m1_clint_b_outstanding_cnt, m1_clint_aw_trans, m1_clint_b_trans);
    assign m1_plic_b_outstanding_cnt_nxt  = cnt_nxt(m1_plic_b_outstanding_cnt,  m1_plic_aw_trans,  m1_plic_b_trans);

    wire m1_has_active_imem_r_nxt  = (m1_imem_r_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dmem_r_nxt  = (m1_dmem_r_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dm_r_nxt    = (m1_dm_r_outstanding_cnt_nxt    > 0);
    wire m1_has_active_apb_r_nxt   = (m1_apb_r_outstanding_cnt_nxt   > 0);
    wire m1_has_active_clint_r_nxt = (m1_clint_r_outstanding_cnt_nxt > 0);
    wire m1_has_active_plic_r_nxt  = (m1_plic_r_outstanding_cnt_nxt  > 0);

    wire m1_has_active_imem_w_nxt  = (m1_imem_w_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dmem_w_nxt  = (m1_dmem_w_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dm_w_nxt    = (m1_dm_w_outstanding_cnt_nxt    > 0);
    wire m1_has_active_apb_w_nxt   = (m1_apb_w_outstanding_cnt_nxt   > 0);
    wire m1_has_active_clint_w_nxt = (m1_clint_w_outstanding_cnt_nxt > 0);
    wire m1_has_active_plic_w_nxt  = (m1_plic_w_outstanding_cnt_nxt  > 0);

    wire m1_has_active_imem_b_nxt  = (m1_imem_b_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dmem_b_nxt  = (m1_dmem_b_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dm_b_nxt    = (m1_dm_b_outstanding_cnt_nxt    > 0);
    wire m1_has_active_apb_b_nxt   = (m1_apb_b_outstanding_cnt_nxt   > 0);
    wire m1_has_active_clint_b_nxt = (m1_clint_b_outstanding_cnt_nxt > 0);
    wire m1_has_active_plic_b_nxt  = (m1_plic_b_outstanding_cnt_nxt  > 0);

    // ==================== 优先级跟踪寄存器 ====================
    // bit0: IMEM, bit1: DMEM, bit2: DM, bit3: APB, bit4: CLINT, bit5: PLIC
    reg [5:0] m1_slave_sel_r;
    reg [5:0] m1_slave_sel_b;
    reg [5:0] m1_slave_sel_w;

    wire [5:0] m1_active_r = {
        m1_has_active_plic_r,
        m1_has_active_clint_r,
        m1_has_active_apb_r,
        m1_has_active_dm_r,
        m1_has_active_dmem_r,
        m1_has_active_imem_r
    };
    wire [5:0] m1_active_w = {
        m1_has_active_plic_w,
        m1_has_active_clint_w,
        m1_has_active_apb_w,
        m1_has_active_dm_w,
        m1_has_active_dmem_w,
        m1_has_active_imem_w
    };
    wire [5:0] m1_active_b = {
        m1_has_active_plic_b,
        m1_has_active_clint_b,
        m1_has_active_apb_b,
        m1_has_active_dm_b,
        m1_has_active_dmem_b,
        m1_has_active_imem_b
    };

    wire [5:0] m1_active_r_nxt = {
        m1_has_active_plic_r_nxt,
        m1_has_active_clint_r_nxt,
        m1_has_active_apb_r_nxt,
        m1_has_active_dm_r_nxt,
        m1_has_active_dmem_r_nxt,
        m1_has_active_imem_r_nxt
    };
    wire [5:0] m1_active_w_nxt = {
        m1_has_active_plic_w_nxt,
        m1_has_active_clint_w_nxt,
        m1_has_active_apb_w_nxt,
        m1_has_active_dm_w_nxt,
        m1_has_active_dmem_w_nxt,
        m1_has_active_imem_w_nxt
    };
    wire [5:0] m1_active_b_nxt = {
        m1_has_active_plic_b_nxt,
        m1_has_active_clint_b_nxt,
        m1_has_active_apb_b_nxt,
        m1_has_active_dm_b_nxt,
        m1_has_active_dmem_b_nxt,
        m1_has_active_imem_b_nxt
    };

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_slave_sel_r <= 6'b000001;
        end else begin
            case (m1_active_r_nxt)
                6'b000000: m1_slave_sel_r <= 6'b000000;
                6'b000001: m1_slave_sel_r <= 6'b000001;
                6'b000010: m1_slave_sel_r <= 6'b000010;
                6'b000100: m1_slave_sel_r <= 6'b000100;
                6'b001000: m1_slave_sel_r <= 6'b001000;
                6'b010000: m1_slave_sel_r <= 6'b010000;
                6'b100000: m1_slave_sel_r <= 6'b100000;
                default:   m1_slave_sel_r <= m1_slave_sel_r;
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_slave_sel_b <= 6'b000001;
        end else begin
            case (m1_active_b_nxt)
                6'b000000: m1_slave_sel_b <= 6'b000000;
                6'b000001: m1_slave_sel_b <= 6'b000001;
                6'b000010: m1_slave_sel_b <= 6'b000010;
                6'b000100: m1_slave_sel_b <= 6'b000100;
                6'b001000: m1_slave_sel_b <= 6'b001000;
                6'b010000: m1_slave_sel_b <= 6'b010000;
                6'b100000: m1_slave_sel_b <= 6'b100000;
                default:   m1_slave_sel_b <= m1_slave_sel_b;
            endcase
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_slave_sel_w <= 6'b000001;
        end else begin
            case (m1_active_w_nxt)
                6'b000000: m1_slave_sel_w <= 6'b000000;
                6'b000001: m1_slave_sel_w <= 6'b000001;
                6'b000010: m1_slave_sel_w <= 6'b000010;
                6'b000100: m1_slave_sel_w <= 6'b000100;
                6'b001000: m1_slave_sel_w <= 6'b001000;
                6'b010000: m1_slave_sel_w <= 6'b010000;
                6'b100000: m1_slave_sel_w <= 6'b100000;
                default:   m1_slave_sel_w <= m1_slave_sel_w;
            endcase
        end
    end

    // ==================== outstanding计数器寄存器实例化 ====================
    gnrl_dfflr #(.DW(4)) m0_imem_r_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m0_imem_r_outstanding_cnt_nxt),  .qout(m0_imem_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_imem_r_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_imem_r_outstanding_cnt_nxt),  .qout(m1_imem_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dmem_r_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dmem_r_outstanding_cnt_nxt),  .qout(m1_dmem_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dm_r_cnt_dfflr    (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dm_r_outstanding_cnt_nxt),    .qout(m1_dm_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_apb_r_cnt_dfflr   (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_apb_r_outstanding_cnt_nxt),   .qout(m1_apb_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_clint_r_cnt_dfflr (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_clint_r_outstanding_cnt_nxt), .qout(m1_clint_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_plic_r_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_plic_r_outstanding_cnt_nxt),  .qout(m1_plic_r_outstanding_cnt));

    gnrl_dfflr #(.DW(4)) m1_imem_w_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_imem_w_outstanding_cnt_nxt),  .qout(m1_imem_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dmem_w_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dmem_w_outstanding_cnt_nxt),  .qout(m1_dmem_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dm_w_cnt_dfflr    (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dm_w_outstanding_cnt_nxt),    .qout(m1_dm_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_apb_w_cnt_dfflr   (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_apb_w_outstanding_cnt_nxt),   .qout(m1_apb_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_clint_w_cnt_dfflr (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_clint_w_outstanding_cnt_nxt), .qout(m1_clint_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_plic_w_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_plic_w_outstanding_cnt_nxt),  .qout(m1_plic_w_outstanding_cnt));

    gnrl_dfflr #(.DW(4)) m1_imem_b_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_imem_b_outstanding_cnt_nxt),  .qout(m1_imem_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dmem_b_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dmem_b_outstanding_cnt_nxt),  .qout(m1_dmem_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dm_b_cnt_dfflr    (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dm_b_outstanding_cnt_nxt),    .qout(m1_dm_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_apb_b_cnt_dfflr   (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_apb_b_outstanding_cnt_nxt),   .qout(m1_apb_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_clint_b_cnt_dfflr (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_clint_b_outstanding_cnt_nxt), .qout(m1_clint_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_plic_b_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_plic_b_outstanding_cnt_nxt),  .qout(m1_plic_b_outstanding_cnt));

    // ==================== M0读响应FIFO，照搬mems中的缓存思想 ====================
    localparam int RDATA_FIFO_DEPTH = 4;
    localparam int RDATA_FIFO_ADDR_WIDTH = $clog2(RDATA_FIFO_DEPTH);

    reg [C_AXI_DATA_WIDTH-1:0] m0_rdata_rdata [RDATA_FIFO_DEPTH-1:0];
    reg [1:0]                  m0_rdata_rresp [RDATA_FIFO_DEPTH-1:0];
    reg [RDATA_FIFO_ADDR_WIDTH-1:0] m0_rdata_wr_ptr;
    reg [RDATA_FIFO_ADDR_WIDTH-1:0] m0_rdata_rd_ptr;
    reg [RDATA_FIFO_ADDR_WIDTH:0]   m0_rdata_count;

    wire m0_rdata_empty = (m0_rdata_count == 0);
    wire m0_rdata_full  = (m0_rdata_count == RDATA_FIFO_DEPTH);
    wire m0_rdata_all_cached = ({1'b0, m0_rdata_count} == m0_imem_r_outstanding_cnt);

    wire m0_rdata_push = IMEM_AXI_RVALID && m0_select_imem_r &&
                         ((!M0_AXI_RREADY) || (m0_rdata_count > 0));
    wire m0_rdata_pop = !m0_rdata_empty && M0_AXI_RREADY;

    integer fifo_i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m0_rdata_wr_ptr <= '0;
            m0_rdata_rd_ptr <= '0;
            m0_rdata_count  <= '0;
            for (fifo_i = 0; fifo_i < RDATA_FIFO_DEPTH; fifo_i = fifo_i + 1) begin
                m0_rdata_rdata[fifo_i] <= '0;
                m0_rdata_rresp[fifo_i] <= '0;
            end
        end else begin
            if (m0_rdata_push && m0_rdata_pop) begin
                m0_rdata_rdata[m0_rdata_wr_ptr] <= IMEM_AXI_RDATA;
                m0_rdata_rresp[m0_rdata_wr_ptr] <= IMEM_AXI_RRESP;
                m0_rdata_wr_ptr <= (m0_rdata_wr_ptr == RDATA_FIFO_DEPTH - 1) ? '0 : m0_rdata_wr_ptr + 1'b1;
                m0_rdata_rd_ptr <= (m0_rdata_rd_ptr == RDATA_FIFO_DEPTH - 1) ? '0 : m0_rdata_rd_ptr + 1'b1;
            end else if (m0_rdata_push && !m0_rdata_full) begin
                m0_rdata_rdata[m0_rdata_wr_ptr] <= IMEM_AXI_RDATA;
                m0_rdata_rresp[m0_rdata_wr_ptr] <= IMEM_AXI_RRESP;
                m0_rdata_wr_ptr <= (m0_rdata_wr_ptr == RDATA_FIFO_DEPTH - 1) ? '0 : m0_rdata_wr_ptr + 1'b1;
                m0_rdata_count <= m0_rdata_count + 1'b1;
            end else if (m0_rdata_pop) begin
                m0_rdata_rd_ptr <= (m0_rdata_rd_ptr == RDATA_FIFO_DEPTH - 1) ? '0 : m0_rdata_rd_ptr + 1'b1;
                m0_rdata_count <= m0_rdata_count - 1'b1;
            end
        end
    end

    // ==================== 主机间仲裁逻辑（M0 vs M1 对 IMEM）====================
    assign m0_has_imem_ar_req = M0_AXI_ARVALID && is_m0_imem_r;
    assign m1_has_imem_ar_req = M1_AXI_ARVALID && is_m1_imem_r;

    // M1 has no read IDs, so responses from different slaves cannot be
    // reordered back into request order. Keep multiple reads in flight only
    // while they target the currently selected slave.
    wire m1_read_idle = (m1_active_r == 6'b0);
    wire m1_can_issue_imem_r  = m1_read_idle || m1_slave_sel_r[0];
    wire m1_can_issue_dmem_r  = m1_read_idle || m1_slave_sel_r[1];
    wire m1_can_issue_dm_r    = m1_read_idle || m1_slave_sel_r[2];
    wire m1_can_issue_apb_r   = m1_read_idle || m1_slave_sel_r[3];
    wire m1_can_issue_clint_r = m1_read_idle || m1_slave_sel_r[4];
    wire m1_can_issue_plic_r  = m1_read_idle || m1_slave_sel_r[5];

    // M1优先；M0只有在M1没有同目标请求且M1没有IMEM读未完成事务时才能发起。
    assign m0_imem_ar_grant = m0_has_imem_ar_req && !m1_has_imem_ar_req && !m1_has_active_imem_r;
    assign m1_imem_ar_grant = m1_has_imem_ar_req && m1_can_issue_imem_r;

    // ==================== 从机选择逻辑（M1 对各从机）====================
    assign m1_has_dmem_ar_req  = M1_AXI_ARVALID && is_m1_dmem_r;
    assign m1_has_dm_ar_req    = M1_AXI_ARVALID && is_m1_dm_r;
    assign m1_has_apb_ar_req   = M1_AXI_ARVALID && is_m1_apb_r;
    assign m1_has_clint_ar_req = M1_AXI_ARVALID && is_m1_clint_r;
    assign m1_has_plic_ar_req  = M1_AXI_ARVALID && is_m1_plic_r;

    assign m1_dmem_ar_grant  = m1_has_dmem_ar_req && m1_can_issue_dmem_r;
    assign m1_dm_ar_grant    = m1_has_dm_ar_req && m1_can_issue_dm_r;
    assign m1_apb_ar_grant   = m1_has_apb_ar_req && m1_can_issue_apb_r;
    assign m1_clint_ar_grant = m1_has_clint_ar_req && m1_can_issue_clint_r;
    assign m1_plic_ar_grant  = m1_has_plic_ar_req && m1_can_issue_plic_r;

    // ==================== 读数据通道仲裁 ====================
    assign m0_select_imem_r = m0_has_active_imem_r && !m1_select_imem_r;
    assign m1_select_imem_r = m1_slave_sel_r[0] && m1_has_active_imem_r && m0_rdata_all_cached;
    assign m1_select_dmem_r = m1_slave_sel_r[1] && m1_has_active_dmem_r;
    assign m1_select_dm_r   = m1_slave_sel_r[2] && m1_has_active_dm_r;
    assign m1_select_apb_r  = m1_slave_sel_r[3] && m1_has_active_apb_r;
    assign m1_select_clint_r= m1_slave_sel_r[4] && m1_has_active_clint_r;
    assign m1_select_plic_r = m1_slave_sel_r[5] && m1_has_active_plic_r;

    assign m0_imem_rready = ((m0_select_imem_r && M0_AXI_RREADY) || m0_rdata_push) &&
                            !(m0_rdata_full && !M0_AXI_RREADY);
    assign m1_imem_rready = m1_select_imem_r && M1_AXI_RREADY;
    assign m1_dmem_rready = m1_select_dmem_r && M1_AXI_RREADY;
    assign m1_dm_rready   = m1_select_dm_r   && M1_AXI_RREADY;
    assign m1_apb_rready  = m1_select_apb_r  && M1_AXI_RREADY;
    assign m1_clint_rready= m1_select_clint_r&& M1_AXI_RREADY;
    assign m1_plic_rready = m1_select_plic_r && M1_AXI_RREADY;

    // ==================== 写事务仲裁逻辑 ====================
    assign m1_has_imem_aw_req  = M1_AXI_AWVALID && is_m1_imem_w;
    assign m1_has_dmem_aw_req  = M1_AXI_AWVALID && is_m1_dmem_w;
    assign m1_has_dm_aw_req    = M1_AXI_AWVALID && is_m1_dm_w;
    assign m1_has_apb_aw_req   = M1_AXI_AWVALID && is_m1_apb_w;
    assign m1_has_clint_aw_req = M1_AXI_AWVALID && is_m1_clint_w;
    assign m1_has_plic_aw_req  = M1_AXI_AWVALID && is_m1_plic_w;

    // AXI-Lite has no transaction IDs. Multiple writes may remain in flight
    // only while they target the same slave, otherwise B responses could be
    // returned to M1 in a different order from the requests.
    wire m1_write_response_idle = (m1_active_b == 6'b0);
    wire m1_write_data_idle = (m1_active_w == 6'b0);
    wire m1_can_issue_imem_w =
        (m1_write_response_idle || m1_slave_sel_b[0]) &&
        (m1_write_data_idle || m1_slave_sel_w[0]);
    wire m1_can_issue_dmem_w =
        (m1_write_response_idle || m1_slave_sel_b[1]) &&
        (m1_write_data_idle || m1_slave_sel_w[1]);
    wire m1_can_issue_dm_w =
        (m1_write_response_idle || m1_slave_sel_b[2]) &&
        (m1_write_data_idle || m1_slave_sel_w[2]);
    wire m1_can_issue_apb_w =
        (m1_write_response_idle || m1_slave_sel_b[3]) &&
        (m1_write_data_idle || m1_slave_sel_w[3]);
    wire m1_can_issue_clint_w =
        (m1_write_response_idle || m1_slave_sel_b[4]) &&
        (m1_write_data_idle || m1_slave_sel_w[4]);
    wire m1_can_issue_plic_w =
        (m1_write_response_idle || m1_slave_sel_b[5]) &&
        (m1_write_data_idle || m1_slave_sel_w[5]);

    assign m1_imem_aw_grant  = m1_has_imem_aw_req && m1_can_issue_imem_w;
    assign m1_dmem_aw_grant  = m1_has_dmem_aw_req && m1_can_issue_dmem_w;
    assign m1_dm_aw_grant    = m1_has_dm_aw_req && m1_can_issue_dm_w;
    assign m1_apb_aw_grant   = m1_has_apb_aw_req && m1_can_issue_apb_w;
    assign m1_clint_aw_grant = m1_has_clint_aw_req && m1_can_issue_clint_w;
    assign m1_plic_aw_grant  = m1_has_plic_aw_req && m1_can_issue_plic_w;

    // 这里使用 aw_trans 而不是单纯 aw_grant，避免AXI-Lite AW未握手但W先握手导致计数器下溢。
    assign m1_select_imem_w  = (m1_slave_sel_w[0] && m1_has_active_imem_w)  || (!m1_active_w && m1_imem_aw_trans);
    assign m1_select_dmem_w  = (m1_slave_sel_w[1] && m1_has_active_dmem_w)  || (!m1_active_w && m1_dmem_aw_trans);
    assign m1_select_dm_w    = (m1_slave_sel_w[2] && m1_has_active_dm_w)    || (!m1_active_w && m1_dm_aw_trans);
    assign m1_select_apb_w   = (m1_slave_sel_w[3] && m1_has_active_apb_w)   || (!m1_active_w && m1_apb_aw_trans);
    assign m1_select_clint_w = (m1_slave_sel_w[4] && m1_has_active_clint_w) || (!m1_active_w && m1_clint_aw_trans);
    assign m1_select_plic_w  = (m1_slave_sel_w[5] && m1_has_active_plic_w)  || (!m1_active_w && m1_plic_aw_trans);

    assign m1_select_imem_b  = (m1_slave_sel_b[0] && m1_has_active_imem_b)  || (!m1_active_b && m1_imem_aw_trans);
    assign m1_select_dmem_b  = (m1_slave_sel_b[1] && m1_has_active_dmem_b)  || (!m1_active_b && m1_dmem_aw_trans);
    assign m1_select_dm_b    = (m1_slave_sel_b[2] && m1_has_active_dm_b)    || (!m1_active_b && m1_dm_aw_trans);
    assign m1_select_apb_b   = (m1_slave_sel_b[3] && m1_has_active_apb_b)   || (!m1_active_b && m1_apb_aw_trans);
    assign m1_select_clint_b = (m1_slave_sel_b[4] && m1_has_active_clint_b) || (!m1_active_b && m1_clint_aw_trans);
    assign m1_select_plic_b  = (m1_slave_sel_b[5] && m1_has_active_plic_b)  || (!m1_active_b && m1_plic_aw_trans);

    // ==================== 端口连接信号 ====================
    assign OM0_AXI_ACLK    = clk;
    assign OM0_AXI_ARESETN = rst_n;
    assign OM1_AXI_ACLK    = clk;
    assign OM1_AXI_ARESETN = rst_n;
    assign OM2_AXI_ACLK    = clk;
    assign OM2_AXI_ARESETN = rst_n;

    // 读地址通道
    assign IMEM_AXI_ARADDR  = m1_imem_ar_grant ? M1_AXI_ARADDR : (m0_imem_ar_grant ? M0_AXI_ARADDR : '0);
    assign IMEM_AXI_ARPROT  = m1_imem_ar_grant ? M1_AXI_ARPROT : (m0_imem_ar_grant ? M0_AXI_ARPROT : '0);
    assign IMEM_AXI_ARVALID = m1_imem_ar_grant ? M1_AXI_ARVALID : (m0_imem_ar_grant ? M0_AXI_ARVALID : 1'b0);

    assign DMEM_AXI_ARADDR  = M1_AXI_ARADDR;
    assign DMEM_AXI_ARPROT  = M1_AXI_ARPROT;
    assign DMEM_AXI_ARVALID = m1_dmem_ar_grant;

    assign DM_AXI_ARADDR    = M1_AXI_ARADDR;
    assign DM_AXI_ARPROT    = M1_AXI_ARPROT;
    assign DM_AXI_ARVALID   = m1_dm_ar_grant;

    assign OM0_AXI_ARADDR   = M1_AXI_ARADDR;
    assign OM0_AXI_ARPROT   = M1_AXI_ARPROT;
    assign OM0_AXI_ARVALID  = m1_apb_ar_grant;

    assign OM1_AXI_ARADDR   = M1_AXI_ARADDR;
    assign OM1_AXI_ARPROT   = M1_AXI_ARPROT;
    assign OM1_AXI_ARVALID  = m1_clint_ar_grant;

    assign OM2_AXI_ARADDR   = M1_AXI_ARADDR;
    assign OM2_AXI_ARPROT   = M1_AXI_ARPROT;
    assign OM2_AXI_ARVALID  = m1_plic_ar_grant;

    assign M0_AXI_ARREADY = is_m0_imem_r ? (IMEM_AXI_ARREADY && m0_imem_ar_grant) : 1'b0;
    assign M1_AXI_ARREADY = (m1_imem_ar_grant  && IMEM_AXI_ARREADY) ||
                            (m1_dmem_ar_grant  && DMEM_AXI_ARREADY) ||
                            (m1_dm_ar_grant    && DM_AXI_ARREADY)   ||
                            (m1_apb_ar_grant   && OM0_AXI_ARREADY)  ||
                            (m1_clint_ar_grant && OM1_AXI_ARREADY)  ||
                            (m1_plic_ar_grant  && OM2_AXI_ARREADY);

    // 读响应通道
    assign M0_AXI_RDATA  = !m0_rdata_empty ? m0_rdata_rdata[m0_rdata_rd_ptr] : IMEM_AXI_RDATA;
    assign M0_AXI_RRESP  = !m0_rdata_empty ? m0_rdata_rresp[m0_rdata_rd_ptr] : IMEM_AXI_RRESP;
    assign M0_AXI_RVALID = !m0_rdata_empty || (IMEM_AXI_RVALID && m0_select_imem_r);

    assign IMEM_AXI_RREADY = m0_imem_rready || m1_imem_rready;
    assign DMEM_AXI_RREADY = m1_dmem_rready;
    assign DM_AXI_RREADY   = m1_dm_rready;
    assign OM0_AXI_RREADY  = m1_apb_rready;
    assign OM1_AXI_RREADY  = m1_clint_rready;
    assign OM2_AXI_RREADY  = m1_plic_rready;

    assign M1_AXI_RDATA = m1_select_imem_r  ? IMEM_AXI_RDATA :
                          m1_select_dmem_r  ? DMEM_AXI_RDATA :
                          m1_select_dm_r    ? DM_AXI_RDATA :
                          m1_select_apb_r   ? OM0_AXI_RDATA :
                          m1_select_clint_r ? OM1_AXI_RDATA :
                          m1_select_plic_r  ? OM2_AXI_RDATA : '0;

    assign M1_AXI_RRESP = m1_select_imem_r  ? IMEM_AXI_RRESP :
                          m1_select_dmem_r  ? DMEM_AXI_RRESP :
                          m1_select_dm_r    ? DM_AXI_RRESP :
                          m1_select_apb_r   ? OM0_AXI_RRESP :
                          m1_select_clint_r ? OM1_AXI_RRESP :
                          m1_select_plic_r  ? OM2_AXI_RRESP : 2'b00;

    assign M1_AXI_RVALID = m1_select_imem_r  ? IMEM_AXI_RVALID :
                           m1_select_dmem_r  ? DMEM_AXI_RVALID :
                           m1_select_dm_r    ? DM_AXI_RVALID :
                           m1_select_apb_r   ? OM0_AXI_RVALID :
                           m1_select_clint_r ? OM1_AXI_RVALID :
                           m1_select_plic_r  ? OM2_AXI_RVALID : 1'b0;

    // 写地址通道
    assign IMEM_AXI_AWADDR  = M1_AXI_AWADDR;
    assign IMEM_AXI_AWPROT  = M1_AXI_AWPROT;
    assign IMEM_AXI_AWVALID = m1_imem_aw_grant;

    assign DMEM_AXI_AWADDR  = M1_AXI_AWADDR;
    assign DMEM_AXI_AWPROT  = M1_AXI_AWPROT;
    assign DMEM_AXI_AWVALID = m1_dmem_aw_grant;

    assign DM_AXI_AWADDR    = M1_AXI_AWADDR;
    assign DM_AXI_AWPROT    = M1_AXI_AWPROT;
    assign DM_AXI_AWVALID   = m1_dm_aw_grant;

    assign OM0_AXI_AWADDR   = M1_AXI_AWADDR;
    assign OM0_AXI_AWPROT   = M1_AXI_AWPROT;
    assign OM0_AXI_AWVALID  = m1_apb_aw_grant;

    assign OM1_AXI_AWADDR   = M1_AXI_AWADDR;
    assign OM1_AXI_AWPROT   = M1_AXI_AWPROT;
    assign OM1_AXI_AWVALID  = m1_clint_aw_grant;

    assign OM2_AXI_AWADDR   = M1_AXI_AWADDR;
    assign OM2_AXI_AWPROT   = M1_AXI_AWPROT;
    assign OM2_AXI_AWVALID  = m1_plic_aw_grant;

    assign M1_AXI_AWREADY = (m1_imem_aw_grant  && IMEM_AXI_AWREADY) ||
                            (m1_dmem_aw_grant  && DMEM_AXI_AWREADY) ||
                            (m1_dm_aw_grant    && DM_AXI_AWREADY)   ||
                            (m1_apb_aw_grant   && OM0_AXI_AWREADY)  ||
                            (m1_clint_aw_grant && OM1_AXI_AWREADY)  ||
                            (m1_plic_aw_grant  && OM2_AXI_AWREADY);

    // 写数据通道
    assign IMEM_AXI_WDATA  = M1_AXI_WDATA;
    assign IMEM_AXI_WSTRB  = M1_AXI_WSTRB;
    assign IMEM_AXI_WVALID = M1_AXI_WVALID && m1_select_imem_w;

    assign DMEM_AXI_WDATA  = M1_AXI_WDATA;
    assign DMEM_AXI_WSTRB  = M1_AXI_WSTRB;
    assign DMEM_AXI_WVALID = M1_AXI_WVALID && m1_select_dmem_w;

    assign DM_AXI_WDATA    = M1_AXI_WDATA;
    assign DM_AXI_WSTRB    = M1_AXI_WSTRB;
    assign DM_AXI_WVALID   = M1_AXI_WVALID && m1_select_dm_w;

    assign OM0_AXI_WDATA   = M1_AXI_WDATA;
    assign OM0_AXI_WSTRB   = M1_AXI_WSTRB;
    assign OM0_AXI_WVALID  = M1_AXI_WVALID && m1_select_apb_w;

    assign OM1_AXI_WDATA   = M1_AXI_WDATA;
    assign OM1_AXI_WSTRB   = M1_AXI_WSTRB;
    assign OM1_AXI_WVALID  = M1_AXI_WVALID && m1_select_clint_w;

    assign OM2_AXI_WDATA   = M1_AXI_WDATA;
    assign OM2_AXI_WSTRB   = M1_AXI_WSTRB;
    assign OM2_AXI_WVALID  = M1_AXI_WVALID && m1_select_plic_w;

    assign M1_AXI_WREADY = (m1_select_imem_w  && IMEM_AXI_WREADY) ||
                           (m1_select_dmem_w  && DMEM_AXI_WREADY) ||
                           (m1_select_dm_w    && DM_AXI_WREADY)   ||
                           (m1_select_apb_w   && OM0_AXI_WREADY)  ||
                           (m1_select_clint_w && OM1_AXI_WREADY)  ||
                           (m1_select_plic_w  && OM2_AXI_WREADY);

    // 写响应通道
    assign IMEM_AXI_BREADY = M1_AXI_BREADY && m1_select_imem_b;
    assign DMEM_AXI_BREADY = M1_AXI_BREADY && m1_select_dmem_b;
    assign DM_AXI_BREADY   = M1_AXI_BREADY && m1_select_dm_b;
    assign OM0_AXI_BREADY  = M1_AXI_BREADY && m1_select_apb_b;
    assign OM1_AXI_BREADY  = M1_AXI_BREADY && m1_select_clint_b;
    assign OM2_AXI_BREADY  = M1_AXI_BREADY && m1_select_plic_b;

    assign M1_AXI_BRESP = m1_select_imem_b  ? IMEM_AXI_BRESP :
                          m1_select_dmem_b  ? DMEM_AXI_BRESP :
                          m1_select_dm_b    ? DM_AXI_BRESP :
                          m1_select_apb_b   ? OM0_AXI_BRESP :
                          m1_select_clint_b ? OM1_AXI_BRESP :
                          m1_select_plic_b  ? OM2_AXI_BRESP : 2'b00;

    assign M1_AXI_BVALID = m1_select_imem_b  ? IMEM_AXI_BVALID :
                           m1_select_dmem_b  ? DMEM_AXI_BVALID :
                           m1_select_dm_b    ? DM_AXI_BVALID :
                           m1_select_apb_b   ? OM0_AXI_BVALID :
                           m1_select_clint_b ? OM1_AXI_BVALID :
                           m1_select_plic_b  ? OM2_AXI_BVALID : 1'b0;

endmodule
