`default_nettype none

// ============================================================================
// Module: p8_mem_bridge
// Description: Memory & MMU bridge for the Alkaid P8 (8-stage, 3-wide
//              superscalar RV32/RV64IMAC) core.
//              - Supports independent external SoC AXI data width
//                (P_AXI_DATA_W = 32, 64, or 128) while keeping internal P8
//                L1I/L1D/MSHR/MMIO/AMO datapaths at 64-bit.
//              - P_AXI_DATA_W == 64: zero-overhead direct wire pass-through.
//              - Instruction Side (M0): Routes p8_if1_if2 64-bit AXI4-Full
//                read master (including 8-beat INCR bursts, ARLEN=7) to
//                core_top M0_AXI_*, with ID/address/data width adaptation and
//                clean ITCM direct-port tie-off.
//              - Data Side (M1): Arbitrates p8_mem1_mem2 MSHR 8-beat refills,
//                MMIO single-beat strong-order reads, AMO reads, and mmu_top
//                PTW reads onto M1_AXI_AR/R (PTW passes external P_AXI_DATA_W
//                directly to mmu_top), routes Store Buffer / AMO writes onto
//                M1_AXI_AW/W/B with in-flight write tracking for PTW/MMIO
//                ordering, and cleanly ties off DTCM direct ports.
//              - TLB Adapter: Adapts p8_if1_if2 IF1/IF2 I-TLB and p8_mem1_mem2
//                dual-port MEM1 D-TLB to mmu_top's single-port I-TLB / D-TLB
//                with 2->1 round-robin D-TLB arbitration and zero-cycle direct
//                pass-through bypass when ENABLE_MMU_SV39=0, satp.MODE==0, or
//                effective privilege is M-mode.
// ============================================================================
module p8_mem_bridge #(
    parameter int P_XLEN             = 64,
    parameter int P_PA_W             = 56,
    parameter int P_AXI_ADDR_W       = 64,
    parameter int P_AXI_DATA_W       = 64,
    parameter int P_CORE_ID_W        = 4,
    parameter int P_BUS_ID_W         = 4,
    parameter int P_ITCM_ADDR_W      = 17,
    parameter int P_DTCM_ADDR_W      = 16,
    parameter bit P_ENABLE_MMU_SV39  = 1'b1,
    parameter bit P_ENABLE_LINUX_SOC = 1'b1
) (
    input  wire logic                         clk,
    input  wire logic                         rst_n,

    // ------------------------------------------------------------------------
    // Core Privilege / CSR / Flush Control
    // ------------------------------------------------------------------------
    input  wire logic                         i_if_redirect_valid,
    input  wire logic                         i_if_fb_busy,
    output logic                         o_itlb_miss_replay_valid,
    output logic [P_XLEN-1:0]            o_itlb_miss_replay_pc,
    input  wire logic                         i_mem_flush,
    input  wire logic                         i_lsu_write_busy,
    output logic                         o_wr_busy,
    input  wire logic [1:0]                   i_cur_priv,
    input  wire logic [63:0]                  i_satp,
    input  wire logic                         i_mstatus_mprv,
    input  wire logic [1:0]                   i_mstatus_mpp,
    input  wire logic                         i_mmu_sfence_busy,

    // ------------------------------------------------------------------------
    // p8_if1_if2 I-TLB Interface (IF1 request -> IF2 response)
    // ------------------------------------------------------------------------
    input  wire logic                         i_if_itlb_req_valid,
    input  wire logic [P_XLEN-1:0]            i_if_itlb_req_vaddr,
    output logic                         o_if_itlb_req_ready,
    output logic                         o_if_itlb_resp_valid,
    output logic [P_PA_W-1:0]            o_if_itlb_resp_paddr,
    output logic                         o_if_itlb_resp_exc_valid,
    output logic [3:0]                   o_if_itlb_resp_exc_cause,

    // ------------------------------------------------------------------------
    // p8_if1_if2 64-bit AXI4 Read Master (L1I refill, ARLEN=7)
    // ------------------------------------------------------------------------
    input  wire logic [P_CORE_ID_W-1:0]       i_if_axi_arid,
    input  wire logic [P_PA_W-1:0]            i_if_axi_araddr,
    input  wire logic [7:0]                   i_if_axi_arlen,
    input  wire logic [2:0]                   i_if_axi_arsize,
    input  wire logic [1:0]                   i_if_axi_arburst,
    input  wire logic                         i_if_axi_arvalid,
    output logic                         o_if_axi_arready,

    output logic [P_CORE_ID_W-1:0]       o_if_axi_rid,
    output logic [63:0]                  o_if_axi_rdata,
    output logic [1:0]                   o_if_axi_rresp,
    output logic                         o_if_axi_rlast,
    output logic                         o_if_axi_rvalid,
    input  wire logic                         i_if_axi_rready,

    // ------------------------------------------------------------------------
    // p8_mem1_mem2 2-Port D-TLB Interface (MEM1 same-cycle lookup)
    // ------------------------------------------------------------------------
    input  wire logic                         i_dtlb0_valid,
    input  wire logic [P_XLEN-1:0]            i_dtlb0_va,
    input  wire logic                         i_dtlb0_is_store,
    output logic                         o_dtlb0_hit,
    output logic [P_PA_W-1:0]            o_dtlb0_pa,
    output logic                         o_dtlb0_fault,
    output logic [3:0]                   o_dtlb0_exc_cause,

    input  wire logic                         i_dtlb1_valid,
    input  wire logic [P_XLEN-1:0]            i_dtlb1_va,
    input  wire logic                         i_dtlb1_is_store,
    output logic                         o_dtlb1_hit,
    output logic [P_PA_W-1:0]            o_dtlb1_pa,
    output logic                         o_dtlb1_fault,
    output logic [3:0]                   o_dtlb1_exc_cause,

    // ------------------------------------------------------------------------
    // p8_mem1_mem2 MSHR 64-bit AXI4 Read Master (8-beat INCR refill)
    // ------------------------------------------------------------------------
    input  wire logic                         i_mshr_axi_arvalid,
    output logic                         o_mshr_axi_arready,
    input  wire logic [P_CORE_ID_W-1:0]       i_mshr_axi_arid,
    input  wire logic [P_PA_W-1:0]            i_mshr_axi_araddr,
    input  wire logic [7:0]                   i_mshr_axi_arlen,
    input  wire logic [2:0]                   i_mshr_axi_arsize,
    input  wire logic [1:0]                   i_mshr_axi_arburst,

    output logic                         o_mshr_axi_rvalid,
    input  wire logic                         i_mshr_axi_rready,
    output logic [P_CORE_ID_W-1:0]       o_mshr_axi_rid,
    output logic [63:0]                  o_mshr_axi_rdata,
    output logic [1:0]                   o_mshr_axi_rresp,
    output logic                         o_mshr_axi_rlast,

    // ------------------------------------------------------------------------
    // p8_mem1_mem2 MMIO 64-bit AXI4 Read Master (single-beat strong-order)
    // ------------------------------------------------------------------------
    input  wire logic                         i_mmio_axi_arvalid,
    output logic                         o_mmio_axi_arready,
    input  wire logic [P_CORE_ID_W-1:0]       i_mmio_axi_arid,
    input  wire logic [P_PA_W-1:0]            i_mmio_axi_araddr,
    input  wire logic [7:0]                   i_mmio_axi_arlen,
    input  wire logic [2:0]                   i_mmio_axi_arsize,
    input  wire logic [1:0]                   i_mmio_axi_arburst,

    output logic                         o_mmio_axi_rvalid,
    input  wire logic                         i_mmio_axi_rready,
    output logic [P_CORE_ID_W-1:0]       o_mmio_axi_rid,
    output logic [63:0]                  o_mmio_axi_rdata,
    output logic [1:0]                   o_mmio_axi_rresp,
    output logic                         o_mmio_axi_rlast,

    // ------------------------------------------------------------------------
    // p8_mem1_mem2 Store Buffer / MMIO 64-bit AXI4 Write Master
    // ------------------------------------------------------------------------
    input  wire logic                         i_st_axi_awvalid,
    output logic                         o_st_axi_awready,
    input  wire logic [P_CORE_ID_W-1:0]       i_st_axi_awid,
    input  wire logic [P_PA_W-1:0]            i_st_axi_awaddr,
    input  wire logic [7:0]                   i_st_axi_awlen,
    input  wire logic [2:0]                   i_st_axi_awsize,
    input  wire logic [1:0]                   i_st_axi_awburst,

    input  wire logic                         i_st_axi_wvalid,
    output logic                         o_st_axi_wready,
    input  wire logic [63:0]                  i_st_axi_wdata,
    input  wire logic [7:0]                   i_st_axi_wstrb,
    input  wire logic                         i_st_axi_wlast,

    output logic                         o_st_axi_bvalid,
    input  wire logic                         i_st_axi_bready,
    output logic [P_CORE_ID_W-1:0]       o_st_axi_bid,
    output logic [1:0]                   o_st_axi_bresp,

    // ------------------------------------------------------------------------
    // p8_amo_unit 64-bit AXI4 Read/Write Master (single-beat)
    // ------------------------------------------------------------------------
    input  wire logic                         i_amo_axi_arvalid,
    output logic                         o_amo_axi_arready,
    input  wire logic [P_CORE_ID_W-1:0]       i_amo_axi_arid,
    input  wire logic [P_PA_W-1:0]            i_amo_axi_araddr,
    input  wire logic [7:0]                   i_amo_axi_arlen,
    input  wire logic [2:0]                   i_amo_axi_arsize,
    input  wire logic [1:0]                   i_amo_axi_arburst,

    output logic                         o_amo_axi_rvalid,
    input  wire logic                         i_amo_axi_rready,
    output logic [P_CORE_ID_W-1:0]       o_amo_axi_rid,
    output logic [63:0]                  o_amo_axi_rdata,
    output logic [1:0]                   o_amo_axi_rresp,
    output logic                         o_amo_axi_rlast,

    input  wire logic                         i_amo_axi_awvalid,
    output logic                         o_amo_axi_awready,
    input  wire logic [P_CORE_ID_W-1:0]       i_amo_axi_awid,
    input  wire logic [P_PA_W-1:0]            i_amo_axi_awaddr,
    input  wire logic [7:0]                   i_amo_axi_awlen,
    input  wire logic [2:0]                   i_amo_axi_awsize,
    input  wire logic [1:0]                   i_amo_axi_awburst,

    input  wire logic                         i_amo_axi_wvalid,
    output logic                         o_amo_axi_wready,
    input  wire logic [63:0]                  i_amo_axi_wdata,
    input  wire logic [7:0]                   i_amo_axi_wstrb,
    input  wire logic                         i_amo_axi_wlast,

    output logic                         o_amo_axi_bvalid,
    input  wire logic                         i_amo_axi_bready,
    output logic [P_CORE_ID_W-1:0]       o_amo_axi_bid,
    output logic [1:0]                   o_amo_axi_bresp,

    // ------------------------------------------------------------------------
    // mmu_top IFU I-TLB / LSU D-TLB / PTW AXI4 Interfaces
    // ------------------------------------------------------------------------
    output logic                         o_mmu_ifu_req_valid,
    output logic [63:0]                  o_mmu_ifu_req_va,
    input  wire logic                         i_mmu_ifu_resp_valid,
    input  wire logic [63:0]                  i_mmu_ifu_resp_pa,
    input  wire logic                         i_mmu_ifu_resp_fault,
    input  wire logic [3:0]                   i_mmu_ifu_resp_fault_cause,
    input  wire logic                         i_mmu_ifu_stall,

    output logic                         o_mmu_lsu_req_valid,
    output logic [63:0]                  o_mmu_lsu_req_va,
    output logic [1:0]                   o_mmu_lsu_req_acc_type,
    output logic                         o_mmu_lsu_ex_hold,
    input  wire logic                         i_mmu_lsu_resp_valid,
    input  wire logic [63:0]                  i_mmu_lsu_resp_pa,
    input  wire logic                         i_mmu_lsu_resp_fault,
    input  wire logic [3:0]                   i_mmu_lsu_resp_fault_cause,
    input  wire logic                         i_mmu_lsu_stall,

    input  wire logic [P_BUS_ID_W-1:0]        i_ptw_axi_arid,
    input  wire logic [P_AXI_ADDR_W-1:0]      i_ptw_axi_araddr,
    input  wire logic [7:0]                   i_ptw_axi_arlen,
    input  wire logic [2:0]                   i_ptw_axi_arsize,
    input  wire logic [1:0]                   i_ptw_axi_arburst,
    input  wire logic                         i_ptw_axi_arlock,
    input  wire logic [3:0]                   i_ptw_axi_arcache,
    input  wire logic [2:0]                   i_ptw_axi_arprot,
    input  wire logic                         i_ptw_axi_arvalid,
    output logic                         o_ptw_axi_arready,

    output logic [P_BUS_ID_W-1:0]        o_ptw_axi_rid,
    output logic [P_AXI_DATA_W-1:0]      o_ptw_axi_rdata,
    output logic [1:0]                   o_ptw_axi_rresp,
    output logic                         o_ptw_axi_rlast,
    output logic                         o_ptw_axi_rvalid,
    input  wire logic                         i_ptw_axi_rready,

    // ------------------------------------------------------------------------
    // SoC M0_AXI4-Full Instruction Read Master
    // ------------------------------------------------------------------------
    output logic [P_BUS_ID_W-1:0]        o_m0_axi_arid,
    output logic [P_AXI_ADDR_W-1:0]      o_m0_axi_araddr,
    output logic [7:0]                   o_m0_axi_arlen,
    output logic [2:0]                   o_m0_axi_arsize,
    output logic [1:0]                   o_m0_axi_arburst,
    output logic                         o_m0_axi_arlock,
    output logic [3:0]                   o_m0_axi_arcache,
    output logic [2:0]                   o_m0_axi_arprot,
    output logic [3:0]                   o_m0_axi_arqos,
    output logic                         o_m0_axi_arvalid,
    input  wire logic                         i_m0_axi_arready,

    input  wire logic [P_BUS_ID_W-1:0]        i_m0_axi_rid,
    input  wire logic [P_AXI_DATA_W-1:0]      i_m0_axi_rdata,
    input  wire logic [1:0]                   i_m0_axi_rresp,
    input  wire logic                         i_m0_axi_rlast,
    input  wire logic                         i_m0_axi_rvalid,
    output logic                         o_m0_axi_rready,

    // ------------------------------------------------------------------------
    // SoC M1_AXI4-Full Data Read/Write Master
    // ------------------------------------------------------------------------
    output logic [P_BUS_ID_W-1:0]        o_m1_axi_awid,
    output logic [P_AXI_ADDR_W-1:0]      o_m1_axi_awaddr,
    output logic [7:0]                   o_m1_axi_awlen,
    output logic [2:0]                   o_m1_axi_awsize,
    output logic [1:0]                   o_m1_axi_awburst,
    output logic                         o_m1_axi_awlock,
    output logic [3:0]                   o_m1_axi_awcache,
    output logic [2:0]                   o_m1_axi_awprot,
    output logic [3:0]                   o_m1_axi_awqos,
    output logic                         o_m1_axi_awvalid,
    input  wire logic                         i_m1_axi_awready,

    output logic [P_AXI_DATA_W-1:0]      o_m1_axi_wdata,
    output logic [(P_AXI_DATA_W/8)-1:0]  o_m1_axi_wstrb,
    output logic                         o_m1_axi_wlast,
    output logic                         o_m1_axi_wvalid,
    input  wire logic                         i_m1_axi_wready,

    input  wire logic [P_BUS_ID_W-1:0]        i_m1_axi_bid,
    input  wire logic [1:0]                   i_m1_axi_bresp,
    input  wire logic                         i_m1_axi_bvalid,
    output logic                         o_m1_axi_bready,

    output logic [P_BUS_ID_W-1:0]        o_m1_axi_arid,
    output logic [P_AXI_ADDR_W-1:0]      o_m1_axi_araddr,
    output logic [7:0]                   o_m1_axi_arlen,
    output logic [2:0]                   o_m1_axi_arsize,
    output logic [1:0]                   o_m1_axi_arburst,
    output logic                         o_m1_axi_arlock,
    output logic [3:0]                   o_m1_axi_arcache,
    output logic [2:0]                   o_m1_axi_arprot,
    output logic [3:0]                   o_m1_axi_arqos,
    output logic                         o_m1_axi_arvalid,
    input  wire logic                         i_m1_axi_arready,

    input  wire logic [P_BUS_ID_W-1:0]        i_m1_axi_rid,
    input  wire logic [P_AXI_DATA_W-1:0]      i_m1_axi_rdata,
    input  wire logic [1:0]                   i_m1_axi_rresp,
    input  wire logic                         i_m1_axi_rlast,
    input  wire logic                         i_m1_axi_rvalid,
    output logic                         o_m1_axi_rready,

    // ------------------------------------------------------------------------
    // SoC ITCM / DTCM Direct Ports (cleanly tied off; P8 L1I/L1D use M0/M1 AXI)
    // ------------------------------------------------------------------------
    output logic                         o_itcm_req,
    output logic [P_ITCM_ADDR_W-1:0]     o_itcm_addr,
    input  wire logic                         i_itcm_gnt,
    input  wire logic [P_AXI_DATA_W-1:0]      i_itcm_rdata,
    input  wire logic                         i_itcm_rvalid,

    output logic                         o_dtcm_re,
    output logic [P_DTCM_ADDR_W-1:0]     o_dtcm_raddr,
    input  wire logic [P_AXI_DATA_W-1:0]      i_dtcm_rdata,
    input  wire logic                         i_dtcm_rvalid,
    output logic                         o_dtcm_we,
    output logic [(P_AXI_DATA_W/8)-1:0]  o_dtcm_wstrb,
    output logic [P_DTCM_ADDR_W-1:0]     o_dtcm_waddr,
    output logic [P_AXI_DATA_W-1:0]      o_dtcm_wdata,
    input  wire logic                         i_dtcm_gnt,
    input  wire logic                         i_dtcm_axi_rd_busy
);

    // ------------------------------------------------------------------------
    // Local parameters
    // ------------------------------------------------------------------------
    localparam logic [1:0] p_priv_m           = 2'b11;
    localparam logic [3:0] p_satp_mode_sv39   = 4'd8;
    localparam logic [1:0] p_acc_load         = 2'b01;
    localparam logic [1:0] p_acc_store        = 2'b10;
    localparam logic [3:0] p_axi_cache_norm   = 4'b0010;
    localparam logic [3:0] p_axi_cache_dev    = 4'b0000;
    localparam logic [2:0] p_axi_prot_inst    = 3'b100;
    localparam logic [2:0] p_axi_prot_data    = 3'b000;
    localparam int         p_mmio_hi_w        = P_PA_W - 31;
    localparam int         p_vpn_hi           = (P_XLEN >= 39) ? 38 : (P_XLEN - 1);

    // ------------------------------------------------------------------------
    // Types / Enums
    // ------------------------------------------------------------------------
    typedef enum logic [2:0] {
        M1_SRC_NONE = 3'd0,
        M1_SRC_MSHR = 3'd1,
        M1_SRC_MMIO = 3'd2,
        M1_SRC_PTW  = 3'd3,
        M1_SRC_AMO  = 3'd4
    } m1_rd_src_t;

    typedef enum logic [1:0] {
        M1_RD_IDLE = 2'd0,
        M1_RD_AR   = 2'd1,
        M1_RD_R    = 2'd2
    } m1_rd_state_t;

    // ------------------------------------------------------------------------
    // Helper functions for ID, PA, and VA width adaptation
    // ------------------------------------------------------------------------
    function automatic logic [P_BUS_ID_W-1:0] core_to_bus_id(
        input logic [P_CORE_ID_W-1:0] cid
    );
        logic [P_BUS_ID_W-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < P_BUS_ID_W; b = b + 1) begin
                if (b < P_CORE_ID_W) begin
                    res[b] = cid[b];
                end
            end
            core_to_bus_id = res;
        end
    endfunction

    function automatic logic [P_AXI_ADDR_W-1:0] pa_to_axi_addr(
        input logic [P_PA_W-1:0] pa
    );
        logic [P_AXI_ADDR_W-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < P_AXI_ADDR_W; b = b + 1) begin
                if (b < P_PA_W) begin
                    res[b] = pa[b];
                end
            end
            pa_to_axi_addr = res;
        end
    endfunction

    function automatic logic [63:0] va_to_64(
        input logic [P_XLEN-1:0] va
    );
        logic [63:0] res;
        begin
            res = 64'd0;
            for (int b = 0; b < 64; b = b + 1) begin
                if (b < P_XLEN) begin
                    res[b] = va[b];
                end
            end
            va_to_64 = res;
        end
    endfunction

    function automatic logic [P_PA_W-1:0] va_to_pa(
        input logic [P_XLEN-1:0] va
    );
        logic [P_PA_W-1:0] res;
        begin
            res = '0;
            for (int b = 0; b < P_PA_W; b = b + 1) begin
                if (b < P_XLEN) begin
                    res[b] = va[b];
                end
            end
            va_to_pa = res;
        end
    endfunction

    // ------------------------------------------------------------------------
    // Unused inputs / parameter tie-off
    // ------------------------------------------------------------------------
    logic unused_tieoff;
    assign unused_tieoff = P_ENABLE_LINUX_SOC ^
                           (^i_satp[59:0]) ^
                           (^i_mmu_ifu_resp_pa[63:P_PA_W]) ^
                           (^i_mmu_lsu_resp_pa[63:P_PA_W]) ^ (^i_mmu_lsu_resp_pa[11:0]) ^
                           (^i_m0_axi_rid) ^
                           (^i_m1_axi_bid) ^
                           i_itcm_gnt ^ (^i_itcm_rdata) ^ i_itcm_rvalid ^
                           (^i_dtcm_rdata) ^ i_dtcm_rvalid ^ i_dtcm_gnt ^ i_dtcm_axi_rd_busy;

    // ------------------------------------------------------------------------
    // Direct ITCM / DTCM Tie-Off (P8 L1I & L1D route cleanly via M0/M1 AXI4)
    // ------------------------------------------------------------------------
    assign o_itcm_req   = 1'b0;
    assign o_itcm_addr  = '0;
    assign o_dtcm_re    = 1'b0;
    assign o_dtcm_raddr = '0;
    assign o_dtcm_we    = 1'b0;
    assign o_dtcm_wstrb = '0;
    assign o_dtcm_waddr = '0;
    assign o_dtcm_wdata = '0;

    // ========================================================================
    // 1. Instruction Side (M0_AXI4 Read Bridge with Width Adaptation)
    // ========================================================================
    generate
        if (P_AXI_DATA_W == 64) begin : g_m0_w64
            // Zero-overhead direct pass-through (identical to 64-bit native bridge)
            logic [P_CORE_ID_W-1:0] m0_arid_q;
            logic                   m0_ar_fire;

            assign m0_ar_fire = i_if_axi_arvalid && i_m0_axi_arready;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    m0_arid_q <= '0;
                end
                else if (m0_ar_fire) begin
                    m0_arid_q <= i_if_axi_arid;
                end
            end

            assign o_m0_axi_arid    = core_to_bus_id(i_if_axi_arid);
            assign o_m0_axi_araddr  = pa_to_axi_addr(i_if_axi_araddr);
            assign o_m0_axi_arlen   = i_if_axi_arlen;
            assign o_m0_axi_arsize  = i_if_axi_arsize;
            assign o_m0_axi_arburst = i_if_axi_arburst;
            assign o_m0_axi_arlock  = 1'b0;
            assign o_m0_axi_arcache = p_axi_cache_norm;
            assign o_m0_axi_arprot  = p_axi_prot_inst;
            assign o_m0_axi_arqos   = 4'b0000;
            assign o_m0_axi_arvalid = i_if_axi_arvalid;
            assign o_if_axi_arready = i_m0_axi_arready;

            assign o_if_axi_rid     = m0_arid_q;
            assign o_if_axi_rdata   = i_m0_axi_rdata;
            assign o_if_axi_rresp   = i_m0_axi_rresp;
            assign o_if_axi_rlast   = i_m0_axi_rlast;
            assign o_if_axi_rvalid  = i_m0_axi_rvalid;
            assign o_m0_axi_rready  = i_if_axi_rready;
        end
        else if (P_AXI_DATA_W == 32) begin : g_m0_w32
            // Narrow 32-bit external AXI bus -> 64-bit internal L1I:
            // - ARSIZE == 3 (64-bit beats): double burst length ({arlen[6:0], 1'b1}),
            //   ARSIZE = 2, pack pairs of 32-bit RDATA beats into 64-bit beats.
            // - ARSIZE <= 2 (<=32-bit single beat): pass through 1-beat 32-bit and
            //   lane-place via addr[2].
            logic [P_CORE_ID_W-1:0] m0_arid_q;
            logic                   m0_rd_active_q;
            logic                   m0_rd_pack_q;
            logic                   m0_rd_addr2_q;
            logic                   m0_rd_odd_q;
            logic [31:0]            m0_rd_lo_q;
            logic [1:0]             m0_rd_rresp_lo_q;

            logic                   m0_is_pack;
            logic                   m0_ar_fire;
            logic                   m0_r_fire;

            assign m0_is_pack = (i_if_axi_arsize == 3'd3);
            assign m0_ar_fire = o_m0_axi_arvalid && i_m0_axi_arready;
            assign m0_r_fire  = m0_rd_active_q && i_m0_axi_rvalid && o_m0_axi_rready;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    m0_arid_q        <= '0;
                    m0_rd_active_q   <= 1'b0;
                    m0_rd_pack_q     <= 1'b0;
                    m0_rd_addr2_q    <= 1'b0;
                    m0_rd_odd_q      <= 1'b0;
                    m0_rd_lo_q       <= 32'd0;
                    m0_rd_rresp_lo_q <= 2'b00;
                end
                else begin
                    if (m0_ar_fire) begin
                        m0_arid_q      <= i_if_axi_arid;
                        m0_rd_active_q <= 1'b1;
                        m0_rd_pack_q   <= m0_is_pack;
                        m0_rd_addr2_q  <= i_if_axi_araddr[2];
                        m0_rd_odd_q    <= 1'b0;
                    end
                    else if (m0_r_fire) begin
                        if (m0_rd_pack_q) begin
                            if (!m0_rd_odd_q) begin
                                m0_rd_lo_q       <= i_m0_axi_rdata;
                                m0_rd_rresp_lo_q <= i_m0_axi_rresp;
                                if (i_m0_axi_rlast) begin
                                    m0_rd_active_q <= 1'b0;
                                    m0_rd_odd_q    <= 1'b0;
                                end
                                else begin
                                    m0_rd_odd_q <= 1'b1;
                                end
                            end
                            else begin
                                m0_rd_odd_q <= 1'b0;
                                if (i_m0_axi_rlast) begin
                                    m0_rd_active_q <= 1'b0;
                                end
                            end
                        end
                        else if (i_m0_axi_rlast) begin
                            m0_rd_active_q <= 1'b0;
                        end
                    end
                end
            end

            assign o_m0_axi_arid    = core_to_bus_id(i_if_axi_arid);
            assign o_m0_axi_araddr  = pa_to_axi_addr(i_if_axi_araddr);
            assign o_m0_axi_arlen   = m0_is_pack ? {i_if_axi_arlen[6:0], 1'b1} : i_if_axi_arlen;
            assign o_m0_axi_arsize  = m0_is_pack ? 3'd2 : i_if_axi_arsize;
            assign o_m0_axi_arburst = i_if_axi_arburst;
            assign o_m0_axi_arlock  = 1'b0;
            assign o_m0_axi_arcache = p_axi_cache_norm;
            assign o_m0_axi_arprot  = p_axi_prot_inst;
            assign o_m0_axi_arqos   = 4'b0000;
            assign o_m0_axi_arvalid = i_if_axi_arvalid && (!m0_rd_active_q);
            assign o_if_axi_arready = i_m0_axi_arready && (!m0_rd_active_q);

            assign o_if_axi_rid     = m0_arid_q;
            assign o_if_axi_rdata   = m0_rd_pack_q  ? {i_m0_axi_rdata, m0_rd_lo_q} :
                                      m0_rd_addr2_q ? {i_m0_axi_rdata, 32'd0}      :
                                                      {32'd0, i_m0_axi_rdata};
            assign o_if_axi_rresp   = (m0_rd_pack_q && (m0_rd_rresp_lo_q != 2'b00)) ?
                                      m0_rd_rresp_lo_q : i_m0_axi_rresp;
            assign o_if_axi_rlast   = i_m0_axi_rlast;
            assign o_if_axi_rvalid  = m0_rd_active_q && i_m0_axi_rvalid &&
                                      ((!m0_rd_pack_q) || m0_rd_odd_q);
            assign o_m0_axi_rready  = m0_rd_active_q &&
                                      ((m0_rd_pack_q && (!m0_rd_odd_q)) ? 1'b1 : i_if_axi_rready);
        end
        else begin : g_m0_w128
            // Wide 128-bit external AXI bus -> 64-bit internal L1I:
            // - Aligned even-beat 64-bit bursts (e.g. 64B refill ARLEN=7, ARSIZE=3):
            //   halve burst length (ARLEN=3, ARSIZE=4) and unpack each 128-bit beat
            //   into 2x64-bit internal beats.
            // - Single-beat reads: lane-extract [127:64] or [63:0] via addr[3].
            logic [P_CORE_ID_W-1:0] m0_arid_q;
            logic                   m0_rd_active_q;
            logic                   m0_rd_unpack_q;
            logic                   m0_rd_addr3_q;
            logic                   m0_rd_hi_vld_q;
            logic [63:0]            m0_rd_hi_data_q;
            logic [1:0]             m0_rd_hi_rresp_q;
            logic                   m0_rd_hi_rlast_q;

            logic                   m0_is_widen;
            logic                   m0_ar_fire;

            assign m0_is_widen = (i_if_axi_arsize == 3'd3) && i_if_axi_arlen[0] && (!i_if_axi_araddr[3]);
            assign m0_ar_fire  = o_m0_axi_arvalid && i_m0_axi_arready;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    m0_arid_q        <= '0;
                    m0_rd_active_q   <= 1'b0;
                    m0_rd_unpack_q   <= 1'b0;
                    m0_rd_addr3_q    <= 1'b0;
                    m0_rd_hi_vld_q   <= 1'b0;
                    m0_rd_hi_data_q  <= 64'd0;
                    m0_rd_hi_rresp_q <= 2'b00;
                    m0_rd_hi_rlast_q <= 1'b0;
                end
                else begin
                    if (m0_ar_fire) begin
                        m0_arid_q      <= i_if_axi_arid;
                        m0_rd_active_q <= 1'b1;
                        m0_rd_unpack_q <= m0_is_widen;
                        m0_rd_addr3_q  <= i_if_axi_araddr[3];
                        m0_rd_hi_vld_q <= 1'b0;
                    end
                    else if (m0_rd_active_q) begin
                        if (m0_rd_unpack_q) begin
                            if (m0_rd_hi_vld_q) begin
                                if (i_if_axi_rready) begin
                                    m0_rd_hi_vld_q <= 1'b0;
                                    if (m0_rd_hi_rlast_q) begin
                                        m0_rd_active_q <= 1'b0;
                                    end
                                end
                            end
                            else if (i_m0_axi_rvalid && i_if_axi_rready) begin
                                m0_rd_hi_data_q  <= i_m0_axi_rdata[127:64];
                                m0_rd_hi_rresp_q <= i_m0_axi_rresp;
                                m0_rd_hi_rlast_q <= i_m0_axi_rlast;
                                m0_rd_hi_vld_q   <= 1'b1;
                            end
                        end
                        else if (i_m0_axi_rvalid && i_if_axi_rready && i_m0_axi_rlast) begin
                            m0_rd_active_q <= 1'b0;
                        end
                    end
                end
            end

            assign o_m0_axi_arid    = core_to_bus_id(i_if_axi_arid);
            assign o_m0_axi_araddr  = pa_to_axi_addr(i_if_axi_araddr);
            assign o_m0_axi_arlen   = m0_is_widen ? {1'b0, i_if_axi_arlen[7:1]} : i_if_axi_arlen;
            assign o_m0_axi_arsize  = m0_is_widen ? 3'd4 : i_if_axi_arsize;
            assign o_m0_axi_arburst = i_if_axi_arburst;
            assign o_m0_axi_arlock  = 1'b0;
            assign o_m0_axi_arcache = p_axi_cache_norm;
            assign o_m0_axi_arprot  = p_axi_prot_inst;
            assign o_m0_axi_arqos   = 4'b0000;
            assign o_m0_axi_arvalid = i_if_axi_arvalid && (!m0_rd_active_q);
            assign o_if_axi_arready = i_m0_axi_arready && (!m0_rd_active_q);

            assign o_if_axi_rid     = m0_arid_q;
            assign o_if_axi_rdata   = (m0_rd_unpack_q && m0_rd_hi_vld_q) ? m0_rd_hi_data_q       :
                                      m0_rd_unpack_q                     ? i_m0_axi_rdata[63:0]   :
                                      m0_rd_addr3_q                      ? i_m0_axi_rdata[127:64] :
                                                                           i_m0_axi_rdata[63:0];
            assign o_if_axi_rresp   = (m0_rd_unpack_q && m0_rd_hi_vld_q) ? m0_rd_hi_rresp_q : i_m0_axi_rresp;
            assign o_if_axi_rlast   = m0_rd_unpack_q ? (m0_rd_hi_vld_q && m0_rd_hi_rlast_q) : i_m0_axi_rlast;
            assign o_if_axi_rvalid  = m0_rd_active_q &&
                                      ((m0_rd_unpack_q && m0_rd_hi_vld_q) ? 1'b1 : i_m0_axi_rvalid);
            assign o_m0_axi_rready  = m0_rd_active_q &&
                                      ((m0_rd_unpack_q && m0_rd_hi_vld_q) ? 1'b0 : i_if_axi_rready);
        end
    endgenerate

    // ========================================================================
    // 2. Data Side Write Path (Store Buffer / MMIO / AMO -> M1_AXI AW/W/B)
    // ========================================================================
    logic [P_CORE_ID_W-1:0] m1_wr_awid_q;
    logic [1:0]             m1_wr_out_q;
    logic                   m1_wr_is_amo_q;
    logic [7:0]             m1_wr_is_amo_rep_q;
    logic                   m1_wr_amo_start;
    logic                   m1_wr_sel_amo;
    logic [7:0]             m1_wr_sel_amo_rep;
    logic                   m1_wr_adapter_busy;
    logic                   m1_aw_fire;
    logic                   m1_b_fire;
    logic                   m1_wr_busy;
    logic                   st_wr_is_mmio;
    logic                   amo_wr_is_mmio;
    logic                   m1_wr_is_mmio;

    logic                   wr_awvalid;
    logic [P_CORE_ID_W-1:0] wr_awid;
    logic [P_PA_W-1:0]      wr_awaddr;
    logic [7:0]             wr_awlen;
    logic [2:0]             wr_awsize;
    logic [1:0]             wr_awburst;
    logic                   wr_wvalid;
    logic [63:0]            wr_wdata;
    logic [7:0]             wr_wstrb;
    logic                   wr_wlast;

    assign m1_wr_amo_start = (m1_wr_out_q == 2'd0) && (!m1_wr_adapter_busy)
                          && (!i_st_axi_awvalid) && (!i_st_axi_wvalid)
                          && (i_amo_axi_awvalid || i_amo_axi_wvalid);

    assign m1_wr_sel_amo   = m1_wr_is_amo_q || m1_wr_amo_start;

    genvar g_ws;
    generate
        for (g_ws = 0; g_ws < 8; g_ws = g_ws + 1) begin : g_wr_sel_rep
            assign m1_wr_sel_amo_rep[g_ws] = m1_wr_is_amo_rep_q[g_ws] || m1_wr_amo_start;
        end
    endgenerate

    assign wr_awvalid          = m1_wr_sel_amo_rep[0] ? i_amo_axi_awvalid : i_st_axi_awvalid;
    assign wr_awid             = m1_wr_sel_amo_rep[0] ? i_amo_axi_awid    : i_st_axi_awid;
    assign wr_awlen            = m1_wr_sel_amo_rep[0] ? i_amo_axi_awlen   : i_st_axi_awlen;
    assign wr_awsize           = m1_wr_sel_amo_rep[0] ? i_amo_axi_awsize  : i_st_axi_awsize;
    assign wr_awburst          = m1_wr_sel_amo_rep[0] ? i_amo_axi_awburst : i_st_axi_awburst;
    assign wr_wvalid           = m1_wr_sel_amo_rep[0] ? i_amo_axi_wvalid  : i_st_axi_wvalid;
    assign wr_wstrb            = m1_wr_sel_amo_rep[0] ? i_amo_axi_wstrb   : i_st_axi_wstrb;
    assign wr_wlast            = m1_wr_sel_amo_rep[0] ? i_amo_axi_wlast   : i_st_axi_wlast;

    assign wr_awaddr[15:0]          = m1_wr_sel_amo_rep[1] ? i_amo_axi_awaddr[15:0]          : i_st_axi_awaddr[15:0];
    assign wr_awaddr[31:16]         = m1_wr_sel_amo_rep[2] ? i_amo_axi_awaddr[31:16]         : i_st_axi_awaddr[31:16];
    assign wr_awaddr[P_PA_W-1:32]   = m1_wr_sel_amo_rep[3] ? i_amo_axi_awaddr[P_PA_W-1:32]   : i_st_axi_awaddr[P_PA_W-1:32];

    assign wr_wdata[15:0]           = m1_wr_sel_amo_rep[4] ? i_amo_axi_wdata[15:0]           : i_st_axi_wdata[15:0];
    assign wr_wdata[31:16]          = m1_wr_sel_amo_rep[5] ? i_amo_axi_wdata[31:16]          : i_st_axi_wdata[31:16];
    assign wr_wdata[47:32]          = m1_wr_sel_amo_rep[6] ? i_amo_axi_wdata[47:32]          : i_st_axi_wdata[47:32];
    assign wr_wdata[63:48]          = m1_wr_sel_amo_rep[7] ? i_amo_axi_wdata[63:48]          : i_st_axi_wdata[63:48];

    assign m1_b_fire      = i_m1_axi_bvalid && o_m1_axi_bready;
    assign st_wr_is_mmio  = (i_st_axi_awaddr[P_PA_W-1:31]  == {p_mmio_hi_w{1'b0}});
    assign amo_wr_is_mmio = (i_amo_axi_awaddr[P_PA_W-1:31] == {p_mmio_hi_w{1'b0}});
    assign m1_wr_is_mmio  = m1_wr_sel_amo_rep[0] ? amo_wr_is_mmio : st_wr_is_mmio;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_wr_awid_q       <= '0;
            m1_wr_out_q        <= 2'd0;
            m1_wr_is_amo_q     <= 1'b0;
            m1_wr_is_amo_rep_q <= 8'h00;
        end
        else begin
            if (m1_aw_fire) begin
                m1_wr_awid_q <= wr_awid;
            end

            if (m1_wr_amo_start) begin
                m1_wr_is_amo_q     <= 1'b1;
                m1_wr_is_amo_rep_q <= 8'hFF;
            end
            else if (m1_b_fire && (m1_wr_out_q == 2'd1)) begin
                m1_wr_is_amo_q     <= 1'b0;
                m1_wr_is_amo_rep_q <= 8'h00;
            end

            if (m1_aw_fire && (!m1_b_fire) && (m1_wr_out_q != 2'd3)) begin
                m1_wr_out_q <= m1_wr_out_q + 2'd1;
            end
            else if ((!m1_aw_fire) && m1_b_fire && (m1_wr_out_q != 2'd0)) begin
                m1_wr_out_q <= m1_wr_out_q - 2'd1;
            end
        end
    end

    assign m1_wr_busy       = (m1_wr_out_q != 2'd0) || m1_wr_adapter_busy
                           || i_st_axi_awvalid || i_st_axi_wvalid
                           || i_amo_axi_awvalid || i_amo_axi_wvalid;
    assign o_wr_busy        = m1_wr_busy;

    generate
        if (P_AXI_DATA_W == 64) begin : g_m1_wr_w64
            // Zero-overhead direct pass-through (identical to 64-bit native bridge)
            assign m1_wr_adapter_busy = 1'b0;
            assign m1_aw_fire         = wr_awvalid && i_m1_axi_awready;

            assign o_m1_axi_awid      = core_to_bus_id(wr_awid);
            assign o_m1_axi_awaddr    = pa_to_axi_addr(wr_awaddr);
            assign o_m1_axi_awlen     = wr_awlen;
            assign o_m1_axi_awsize    = wr_awsize;
            assign o_m1_axi_awburst   = wr_awburst;
            assign o_m1_axi_awlock    = 1'b0;
            assign o_m1_axi_awcache   = m1_wr_is_mmio ? p_axi_cache_dev : p_axi_cache_norm;
            assign o_m1_axi_awprot    = p_axi_prot_data;
            assign o_m1_axi_awqos     = 4'b0000;
            assign o_m1_axi_awvalid   = wr_awvalid;
            assign o_st_axi_awready   = (!m1_wr_sel_amo) && i_m1_axi_awready;
            assign o_amo_axi_awready  = m1_wr_sel_amo && i_m1_axi_awready;

            assign o_m1_axi_wdata     = wr_wdata;
            assign o_m1_axi_wstrb     = wr_wstrb;
            assign o_m1_axi_wlast     = wr_wlast;
            assign o_m1_axi_wvalid    = wr_wvalid;
            assign o_st_axi_wready    = (!m1_wr_sel_amo) && i_m1_axi_wready;
            assign o_amo_axi_wready   = m1_wr_sel_amo && i_m1_axi_wready;
        end
        else if (P_AXI_DATA_W == 32) begin : g_m1_wr_w32
            // Narrow 32-bit external AXI write adapter:
            // - AWSIZE <= 2 (<=32-bit): issue 1-beat 32-bit selecting active half
            //   (addr[2] or wstrb[7:4] != 0).
            // - AWSIZE == 3 (64-bit): split each 64-bit beat into 2x32-bit beats
            //   (AWLEN = {awlen[6:0], 1'b1}, AWSIZE = 2).
            logic                   wr32_aw_vld_q;
            logic                   wr32_aw_sent_q;
            logic                   wr32_w_vld_q;
            logic                   wr32_w_hi_q;
            logic                   wr32_w_done_q;
            logic [P_CORE_ID_W-1:0] wr32_awid_q;
            logic [P_PA_W-1:0]      wr32_awaddr_q;
            logic [7:0]             wr32_awlen_q;
            logic [2:0]             wr32_awsize_q;
            logic [1:0]             wr32_awburst_q;
            logic                   wr32_is_mmio_q;
            logic                   wr32_split_q;
            logic [63:0]            wr32_wdata_q;
            logic [7:0]             wr32_wstrb_q;
            logic                   wr32_wlast_q;

            logic                   wr32_in_awready;
            logic                   wr32_in_wready;
            logic                   wr32_in_aw_fire;
            logic                   wr32_in_w_fire;
            logic                   wr32_ext_aw_fire;
            logic                   wr32_ext_w_fire;
            logic                   wr32_w_beat_done;
            logic                   wr32_w_last_done;
            logic                   wr32_aw_complete;
            logic                   wr32_w_complete;
            logic                   wr32_sel_hi;

            assign wr32_in_awready    = (!wr32_aw_vld_q) && (m1_wr_out_q != 2'd3);
            assign wr32_in_wready     = (!wr32_w_vld_q)  && (!wr32_w_done_q);
            assign wr32_in_aw_fire    = wr_awvalid && wr32_in_awready;
            assign wr32_in_w_fire     = wr_wvalid  && wr32_in_wready;

            assign wr32_ext_aw_fire   = o_m1_axi_awvalid && i_m1_axi_awready;
            assign wr32_ext_w_fire    = o_m1_axi_wvalid  && i_m1_axi_wready;
            assign wr32_w_beat_done   = wr32_ext_w_fire && ((!wr32_split_q) || wr32_w_hi_q);
            assign wr32_w_last_done   = wr32_w_beat_done && wr32_wlast_q;
            assign wr32_aw_complete   = wr32_aw_sent_q || wr32_ext_aw_fire;
            assign wr32_w_complete    = wr32_w_done_q  || wr32_w_last_done;

            assign wr32_sel_hi        = wr32_split_q ? wr32_w_hi_q :
                                        (wr32_awaddr_q[2] || (wr32_wstrb_q[7:4] != 4'b0000));

            assign m1_wr_adapter_busy = wr32_aw_vld_q || wr32_w_vld_q;
            assign m1_aw_fire         = wr32_in_aw_fire;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    wr32_aw_vld_q  <= 1'b0;
                    wr32_aw_sent_q <= 1'b0;
                    wr32_w_vld_q   <= 1'b0;
                    wr32_w_hi_q    <= 1'b0;
                    wr32_w_done_q  <= 1'b0;
                    wr32_awid_q    <= '0;
                    wr32_awaddr_q  <= '0;
                    wr32_awlen_q   <= 8'd0;
                    wr32_awsize_q  <= 3'd0;
                    wr32_awburst_q <= 2'b01;
                    wr32_is_mmio_q <= 1'b0;
                    wr32_split_q   <= 1'b0;
                    wr32_wdata_q   <= 64'd0;
                    wr32_wstrb_q   <= 8'h00;
                    wr32_wlast_q   <= 1'b0;
                end
                else begin
                    if (wr32_in_aw_fire) begin
                        wr32_aw_vld_q  <= 1'b1;
                        wr32_aw_sent_q <= 1'b0;
                        wr32_awid_q    <= wr_awid;
                        wr32_awaddr_q  <= wr_awaddr;
                        wr32_awlen_q   <= wr_awlen;
                        wr32_awsize_q  <= wr_awsize;
                        wr32_awburst_q <= wr_awburst;
                        wr32_is_mmio_q <= m1_wr_is_mmio;
                        wr32_split_q   <= (wr_awsize == 3'd3);
                    end
                    else if (wr32_aw_vld_q) begin
                        if (wr32_aw_complete && wr32_w_complete) begin
                            wr32_aw_vld_q  <= 1'b0;
                            wr32_aw_sent_q <= 1'b0;
                            wr32_w_done_q  <= 1'b0;
                        end
                        else begin
                            if (wr32_ext_aw_fire) begin
                                wr32_aw_sent_q <= 1'b1;
                            end
                            if (wr32_w_last_done) begin
                                wr32_w_done_q <= 1'b1;
                            end
                        end
                    end

                    if (wr32_in_w_fire) begin
                        wr32_w_vld_q <= 1'b1;
                        wr32_w_hi_q  <= 1'b0;
                        wr32_wdata_q <= wr_wdata;
                        wr32_wstrb_q <= wr_wstrb;
                        wr32_wlast_q <= wr_wlast;
                    end
                    else if (wr32_w_beat_done) begin
                        wr32_w_vld_q <= 1'b0;
                        wr32_w_hi_q  <= 1'b0;
                    end
                    else if (wr32_ext_w_fire && wr32_split_q && (!wr32_w_hi_q)) begin
                        wr32_w_hi_q <= 1'b1;
                    end
                end
            end

            assign o_m1_axi_awid      = core_to_bus_id(wr32_awid_q);
            assign o_m1_axi_awaddr    = pa_to_axi_addr(wr32_awaddr_q);
            assign o_m1_axi_awlen     = wr32_split_q ? {wr32_awlen_q[6:0], 1'b1} : wr32_awlen_q;
            assign o_m1_axi_awsize    = wr32_split_q ? 3'd2 : wr32_awsize_q;
            assign o_m1_axi_awburst   = wr32_awburst_q;
            assign o_m1_axi_awlock    = 1'b0;
            assign o_m1_axi_awcache   = wr32_is_mmio_q ? p_axi_cache_dev : p_axi_cache_norm;
            assign o_m1_axi_awprot    = p_axi_prot_data;
            assign o_m1_axi_awqos     = 4'b0000;
            assign o_m1_axi_awvalid   = wr32_aw_vld_q && (!wr32_aw_sent_q);
            assign o_st_axi_awready   = (!m1_wr_sel_amo) && wr32_in_awready;
            assign o_amo_axi_awready  = m1_wr_sel_amo && wr32_in_awready;

            assign o_m1_axi_wdata     = wr32_sel_hi ? wr32_wdata_q[63:32] : wr32_wdata_q[31:0];
            assign o_m1_axi_wstrb     = wr32_sel_hi ? wr32_wstrb_q[7:4]   : wr32_wstrb_q[3:0];
            assign o_m1_axi_wlast     = wr32_split_q ? (wr32_wlast_q && wr32_w_hi_q) : wr32_wlast_q;
            assign o_m1_axi_wvalid    = wr32_aw_vld_q && wr32_w_vld_q;
            assign o_st_axi_wready    = (!m1_wr_sel_amo) && wr32_in_wready;
            assign o_amo_axi_wready   = m1_wr_sel_amo && wr32_in_wready;
        end
        else begin : g_m1_wr_w128
            // Wide 128-bit external AXI write adapter:
            // Place 64-bit data/strb onto [127:64] or [63:0] via addr[3],
            // handling simultaneous or skewed AW/W handshakes cleanly.
            logic wr128_aw_done_q;
            logic wr128_addr3_q;
            logic wr128_aw_fire;
            logic wr128_w_fire;
            logic wr128_w_last_fire;
            logic wr128_w_allow;
            logic wr128_sel_hi;

            assign wr128_w_allow      = wr_awvalid || wr128_aw_done_q;
            assign wr128_aw_fire      = o_m1_axi_awvalid && i_m1_axi_awready;
            assign wr128_w_fire       = o_m1_axi_wvalid  && i_m1_axi_wready;
            assign wr128_w_last_fire  = wr128_w_fire && wr_wlast;
            assign wr128_sel_hi       = wr128_aw_done_q ? wr128_addr3_q : wr_awaddr[3];

            assign m1_wr_adapter_busy = wr128_aw_done_q;
            assign m1_aw_fire         = wr128_aw_fire;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    wr128_aw_done_q <= 1'b0;
                    wr128_addr3_q   <= 1'b0;
                end
                else begin
                    if (wr128_aw_fire && (!wr128_w_last_fire)) begin
                        wr128_aw_done_q <= 1'b1;
                        wr128_addr3_q   <= wr128_w_fire ? (!wr_awaddr[3]) : wr_awaddr[3];
                    end
                    else if (wr128_w_last_fire) begin
                        wr128_aw_done_q <= 1'b0;
                    end
                    else if (wr128_aw_done_q && wr128_w_fire) begin
                        wr128_addr3_q   <= !wr128_addr3_q;
                    end
                end
            end

            assign o_m1_axi_awid      = core_to_bus_id(wr_awid);
            assign o_m1_axi_awaddr    = pa_to_axi_addr(wr_awaddr);
            assign o_m1_axi_awlen     = wr_awlen;
            assign o_m1_axi_awsize    = wr_awsize;
            assign o_m1_axi_awburst   = wr_awburst;
            assign o_m1_axi_awlock    = 1'b0;
            assign o_m1_axi_awcache   = m1_wr_is_mmio ? p_axi_cache_dev : p_axi_cache_norm;
            assign o_m1_axi_awprot    = p_axi_prot_data;
            assign o_m1_axi_awqos     = 4'b0000;
            assign o_m1_axi_awvalid   = wr_awvalid && (!wr128_aw_done_q);
            assign o_st_axi_awready   = (!m1_wr_sel_amo) && (!wr128_aw_done_q) && i_m1_axi_awready;
            assign o_amo_axi_awready  = m1_wr_sel_amo && (!wr128_aw_done_q) && i_m1_axi_awready;

            assign o_m1_axi_wdata     = wr128_sel_hi ? {wr_wdata, 64'd0}  : {64'd0, wr_wdata};
            assign o_m1_axi_wstrb     = wr128_sel_hi ? {wr_wstrb, 8'h00}  : {8'h00, wr_wstrb};
            assign o_m1_axi_wlast     = wr_wlast;
            assign o_m1_axi_wvalid    = wr_wvalid && wr128_w_allow;
            assign o_st_axi_wready    = (!m1_wr_sel_amo) && wr128_w_allow && i_m1_axi_wready;
            assign o_amo_axi_wready   = m1_wr_sel_amo && wr128_w_allow && i_m1_axi_wready;
        end
    endgenerate

    assign o_st_axi_bvalid  = (!m1_wr_is_amo_q) && i_m1_axi_bvalid;
    assign o_st_axi_bid     = m1_wr_awid_q;
    assign o_st_axi_bresp   = i_m1_axi_bresp;

    assign o_amo_axi_bvalid = m1_wr_is_amo_q && i_m1_axi_bvalid;
    assign o_amo_axi_bid    = m1_wr_awid_q;
    assign o_amo_axi_bresp  = i_m1_axi_bresp;

    assign o_m1_axi_bready  = m1_wr_is_amo_q ? i_amo_axi_bready : i_st_axi_bready;

    // ========================================================================
    // 3. Data Side Read Arbiter (MSHR / MMIO / PTW / AMO -> M1_AXI)
    // ========================================================================
    m1_rd_state_t           m1_rd_state_q;
    m1_rd_state_t           m1_rd_state_nxt;
    m1_rd_src_t             m1_rd_src_q;
    m1_rd_src_t             m1_rd_src_nxt;
    logic [1:0]             m1_rr_turn_q;
    logic [1:0]             m1_rr_turn_nxt;
    logic [P_CORE_ID_W-1:0] m1_rd_arid_q;

    logic                   mshr_req_elig;
    logic                   mmio_req_elig;
    logic                   ptw_req_elig;
    logic                   amo_req_elig;
    logic                   amo_rd_is_mmio;
    m1_rd_src_t             idle_grant;
    m1_rd_src_t             ar_sel;
    logic                   m1_ar_fire;
    logic                   m1_r_last_fire;

    // Strong-order MMIO and AMO reads wait for in-flight AXI writes to complete.
    // PTW reads wait for both Store Buffer writes and in-flight AXI writes.
    assign mshr_req_elig  = i_mshr_axi_arvalid;
    assign mmio_req_elig  = i_mmio_axi_arvalid && (!m1_wr_busy);
    assign ptw_req_elig   = i_ptw_axi_arvalid  && (!m1_wr_busy) && (!i_lsu_write_busy);
    assign amo_req_elig   = i_amo_axi_arvalid  && (!m1_wr_busy);
    assign amo_rd_is_mmio = (i_amo_axi_araddr[P_PA_W-1:31] == {p_mmio_hi_w{1'b0}});

    // Round-robin selection in IDLE (0: MSHR > MMIO > PTW, 1: MMIO > PTW > MSHR, 2: PTW > MSHR > MMIO; AMO serialized)
    always_comb begin
        idle_grant = M1_SRC_NONE;

        if (amo_req_elig) begin
            idle_grant = M1_SRC_AMO;
        end
        else case (m1_rr_turn_q)
            2'd0: begin
                if (mshr_req_elig) begin
                    idle_grant = M1_SRC_MSHR;
                end
                else if (mmio_req_elig) begin
                    idle_grant = M1_SRC_MMIO;
                end
                else if (ptw_req_elig) begin
                    idle_grant = M1_SRC_PTW;
                end
            end

            2'd1: begin
                if (mmio_req_elig) begin
                    idle_grant = M1_SRC_MMIO;
                end
                else if (ptw_req_elig) begin
                    idle_grant = M1_SRC_PTW;
                end
                else if (mshr_req_elig) begin
                    idle_grant = M1_SRC_MSHR;
                end
            end

            default: begin
                if (ptw_req_elig) begin
                    idle_grant = M1_SRC_PTW;
                end
                else if (mshr_req_elig) begin
                    idle_grant = M1_SRC_MSHR;
                end
                else if (mmio_req_elig) begin
                    idle_grant = M1_SRC_MMIO;
                end
            end
        endcase
    end

    assign ar_sel     = (m1_rd_state_q == M1_RD_IDLE) ? idle_grant  :
                        (m1_rd_state_q == M1_RD_AR)   ? m1_rd_src_q :
                                                        M1_SRC_NONE;
    assign m1_ar_fire = (ar_sel != M1_SRC_NONE) && i_m1_axi_arready;

    // Next-state logic (3-part FSM)
    always_comb begin
        m1_rd_state_nxt = m1_rd_state_q;
        m1_rd_src_nxt   = m1_rd_src_q;
        m1_rr_turn_nxt  = m1_rr_turn_q;

        case (m1_rd_state_q)
            M1_RD_IDLE: begin
                if (idle_grant != M1_SRC_NONE) begin
                    m1_rd_src_nxt   = idle_grant;
                    m1_rd_state_nxt = i_m1_axi_arready ? M1_RD_R : M1_RD_AR;

                    case (idle_grant)
                        M1_SRC_MSHR: m1_rr_turn_nxt = 2'd1;
                        M1_SRC_MMIO: m1_rr_turn_nxt = 2'd2;
                        M1_SRC_PTW:  m1_rr_turn_nxt = 2'd0;
                        default:     m1_rr_turn_nxt = 2'd0;
                    endcase
                end
            end

            M1_RD_AR: begin
                if (i_m1_axi_arready) begin
                    m1_rd_state_nxt = M1_RD_R;
                end
            end

            M1_RD_R: begin
                if (m1_r_last_fire) begin
                    m1_rd_state_nxt = M1_RD_IDLE;
                end
            end

            default: begin
                m1_rd_state_nxt = M1_RD_IDLE;
            end
        endcase
    end

    // State registers
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_rd_state_q <= M1_RD_IDLE;
            m1_rd_src_q   <= M1_SRC_NONE;
            m1_rr_turn_q  <= 2'd0;
            m1_rd_arid_q  <= '0;
        end
        else begin
            m1_rd_state_q <= m1_rd_state_nxt;
            m1_rd_src_q   <= m1_rd_src_nxt;
            m1_rr_turn_q  <= m1_rr_turn_nxt;

            if (m1_ar_fire) begin
                if (ar_sel == M1_SRC_MSHR) begin
                    m1_rd_arid_q <= i_mshr_axi_arid;
                end
                else if (ar_sel == M1_SRC_MMIO) begin
                    m1_rd_arid_q <= i_mmio_axi_arid;
                end
                else if (ar_sel == M1_SRC_AMO) begin
                    m1_rd_arid_q <= i_amo_axi_arid;
                end
            end
        end
    end

    assign o_mshr_axi_arready = (ar_sel == M1_SRC_MSHR) && i_m1_axi_arready;
    assign o_mmio_axi_arready = (ar_sel == M1_SRC_MMIO) && i_m1_axi_arready;
    assign o_ptw_axi_arready  = (ar_sel == M1_SRC_PTW)  && i_m1_axi_arready;
    assign o_amo_axi_arready  = (ar_sel == M1_SRC_AMO)  && i_m1_axi_arready;

    // M1 AR / R Channel Width Adaptation (PTW always passes through at P_AXI_DATA_W)
    generate
        if (P_AXI_DATA_W == 64) begin : g_m1_rd_w64
            // Zero-overhead direct pass-through (identical to 64-bit native bridge)
            assign m1_r_last_fire = (m1_rd_state_q == M1_RD_R) && i_m1_axi_rvalid &&
                                    o_m1_axi_rready && i_m1_axi_rlast;

            always_comb begin
                o_m1_axi_arid    = '0;
                o_m1_axi_araddr  = '0;
                o_m1_axi_arlen   = 8'd0;
                o_m1_axi_arsize  = 3'd3;
                o_m1_axi_arburst = 2'b01;
                o_m1_axi_arlock  = 1'b0;
                o_m1_axi_arcache = p_axi_cache_norm;
                o_m1_axi_arprot  = p_axi_prot_data;
                o_m1_axi_arqos   = 4'b0000;
                o_m1_axi_arvalid = 1'b0;

                case (ar_sel)
                    M1_SRC_MSHR: begin
                        o_m1_axi_arid    = core_to_bus_id(i_mshr_axi_arid);
                        o_m1_axi_araddr  = pa_to_axi_addr(i_mshr_axi_araddr);
                        o_m1_axi_arlen   = i_mshr_axi_arlen;
                        o_m1_axi_arsize  = i_mshr_axi_arsize;
                        o_m1_axi_arburst = i_mshr_axi_arburst;
                        o_m1_axi_arlock  = 1'b0;
                        o_m1_axi_arcache = p_axi_cache_norm;
                        o_m1_axi_arprot  = p_axi_prot_data;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    M1_SRC_MMIO: begin
                        o_m1_axi_arid    = core_to_bus_id(i_mmio_axi_arid);
                        o_m1_axi_araddr  = pa_to_axi_addr(i_mmio_axi_araddr);
                        o_m1_axi_arlen   = i_mmio_axi_arlen;
                        o_m1_axi_arsize  = i_mmio_axi_arsize;
                        o_m1_axi_arburst = i_mmio_axi_arburst;
                        o_m1_axi_arlock  = 1'b0;
                        o_m1_axi_arcache = p_axi_cache_dev;
                        o_m1_axi_arprot  = p_axi_prot_data;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    M1_SRC_PTW: begin
                        o_m1_axi_arid    = i_ptw_axi_arid;
                        o_m1_axi_araddr  = i_ptw_axi_araddr;
                        o_m1_axi_arlen   = i_ptw_axi_arlen;
                        o_m1_axi_arsize  = i_ptw_axi_arsize;
                        o_m1_axi_arburst = i_ptw_axi_arburst;
                        o_m1_axi_arlock  = i_ptw_axi_arlock;
                        o_m1_axi_arcache = i_ptw_axi_arcache;
                        o_m1_axi_arprot  = i_ptw_axi_arprot;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    M1_SRC_AMO: begin
                        o_m1_axi_arid    = core_to_bus_id(i_amo_axi_arid);
                        o_m1_axi_araddr  = pa_to_axi_addr(i_amo_axi_araddr);
                        o_m1_axi_arlen   = i_amo_axi_arlen;
                        o_m1_axi_arsize  = i_amo_axi_arsize;
                        o_m1_axi_arburst = i_amo_axi_arburst;
                        o_m1_axi_arlock  = 1'b0;
                        o_m1_axi_arcache = amo_rd_is_mmio ? p_axi_cache_dev : p_axi_cache_norm;
                        o_m1_axi_arprot  = p_axi_prot_data;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    default: begin
                        o_m1_axi_arvalid = 1'b0;
                    end
                endcase
            end

            assign o_mshr_axi_rid    = m1_rd_arid_q;
            assign o_mshr_axi_rdata  = i_m1_axi_rdata;
            assign o_mshr_axi_rresp  = i_m1_axi_rresp;
            assign o_mshr_axi_rlast  = i_m1_axi_rlast;
            assign o_mshr_axi_rvalid = (m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_MSHR) && i_m1_axi_rvalid;

            assign o_mmio_axi_rid    = m1_rd_arid_q;
            assign o_mmio_axi_rdata  = i_m1_axi_rdata;
            assign o_mmio_axi_rresp  = i_m1_axi_rresp;
            assign o_mmio_axi_rlast  = i_m1_axi_rlast;
            assign o_mmio_axi_rvalid = (m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_MMIO) && i_m1_axi_rvalid;

            assign o_ptw_axi_rid     = i_m1_axi_rid;
            assign o_ptw_axi_rdata   = i_m1_axi_rdata;
            assign o_ptw_axi_rresp   = i_m1_axi_rresp;
            assign o_ptw_axi_rlast   = i_m1_axi_rlast;
            assign o_ptw_axi_rvalid  = (m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_PTW)  && i_m1_axi_rvalid;

            assign o_amo_axi_rid     = m1_rd_arid_q;
            assign o_amo_axi_rdata   = i_m1_axi_rdata;
            assign o_amo_axi_rresp   = i_m1_axi_rresp;
            assign o_amo_axi_rlast   = i_m1_axi_rlast;
            assign o_amo_axi_rvalid  = (m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_AMO)  && i_m1_axi_rvalid;

            assign o_m1_axi_rready   =
                ((m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_MSHR)) ? i_mshr_axi_rready :
                ((m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_MMIO)) ? i_mmio_axi_rready :
                ((m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_PTW))  ? i_ptw_axi_rready  :
                ((m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_AMO))  ? i_amo_axi_rready  :
                                                                               1'b0;
        end
        else if (P_AXI_DATA_W == 32) begin : g_m1_rd_w32
            // Narrow 32-bit external AXI read adapter for MSHR / MMIO / AMO;
            // PTW passes through natively at 32-bit without packing.
            logic        m1_rd_pack_q;
            logic        m1_rd_addr2_q;
            logic        m1_rd_odd_q;
            logic [31:0] m1_rd_lo_q;
            logic [1:0]  m1_rd_rresp_lo_q;

            logic        m1_core_rready;
            logic        m1_core_rvalid;
            logic [63:0] m1_core_rdata;
            logic [1:0]  m1_core_rresp;
            logic        m1_r_fire;

            assign m1_core_rready =
                (m1_rd_src_q == M1_SRC_MSHR) ? i_mshr_axi_rready :
                (m1_rd_src_q == M1_SRC_MMIO) ? i_mmio_axi_rready :
                (m1_rd_src_q == M1_SRC_AMO)  ? i_amo_axi_rready  :
                                               1'b0;

            assign m1_r_fire      = (m1_rd_state_q == M1_RD_R) && i_m1_axi_rvalid && o_m1_axi_rready;
            assign m1_r_last_fire = m1_r_fire && i_m1_axi_rlast;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    m1_rd_pack_q     <= 1'b0;
                    m1_rd_addr2_q    <= 1'b0;
                    m1_rd_odd_q      <= 1'b0;
                    m1_rd_lo_q       <= 32'd0;
                    m1_rd_rresp_lo_q <= 2'b00;
                end
                else begin
                    if (m1_ar_fire) begin
                        m1_rd_odd_q <= 1'b0;
                        case (ar_sel)
                            M1_SRC_MSHR: begin
                                m1_rd_pack_q  <= (i_mshr_axi_arsize == 3'd3);
                                m1_rd_addr2_q <= i_mshr_axi_araddr[2];
                            end
                            M1_SRC_MMIO: begin
                                m1_rd_pack_q  <= (i_mmio_axi_arsize == 3'd3);
                                m1_rd_addr2_q <= i_mmio_axi_araddr[2];
                            end
                            M1_SRC_AMO: begin
                                m1_rd_pack_q  <= (i_amo_axi_arsize == 3'd3);
                                m1_rd_addr2_q <= i_amo_axi_araddr[2];
                            end
                            default: begin
                                m1_rd_pack_q  <= 1'b0;
                                m1_rd_addr2_q <= 1'b0;
                            end
                        endcase
                    end
                    else if (m1_r_fire && m1_rd_pack_q) begin
                        if (!m1_rd_odd_q) begin
                            m1_rd_lo_q       <= i_m1_axi_rdata;
                            m1_rd_rresp_lo_q <= i_m1_axi_rresp;
                            m1_rd_odd_q      <= !i_m1_axi_rlast;
                        end
                        else begin
                            m1_rd_odd_q <= 1'b0;
                        end
                    end
                end
            end

            always_comb begin
                o_m1_axi_arid    = '0;
                o_m1_axi_araddr  = '0;
                o_m1_axi_arlen   = 8'd0;
                o_m1_axi_arsize  = 3'd2;
                o_m1_axi_arburst = 2'b01;
                o_m1_axi_arlock  = 1'b0;
                o_m1_axi_arcache = p_axi_cache_norm;
                o_m1_axi_arprot  = p_axi_prot_data;
                o_m1_axi_arqos   = 4'b0000;
                o_m1_axi_arvalid = 1'b0;

                case (ar_sel)
                    M1_SRC_MSHR: begin
                        o_m1_axi_arid    = core_to_bus_id(i_mshr_axi_arid);
                        o_m1_axi_araddr  = pa_to_axi_addr(i_mshr_axi_araddr);
                        o_m1_axi_arlen   = (i_mshr_axi_arsize == 3'd3) ? {i_mshr_axi_arlen[6:0], 1'b1} : i_mshr_axi_arlen;
                        o_m1_axi_arsize  = (i_mshr_axi_arsize == 3'd3) ? 3'd2 : i_mshr_axi_arsize;
                        o_m1_axi_arburst = i_mshr_axi_arburst;
                        o_m1_axi_arlock  = 1'b0;
                        o_m1_axi_arcache = p_axi_cache_norm;
                        o_m1_axi_arprot  = p_axi_prot_data;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    M1_SRC_MMIO: begin
                        o_m1_axi_arid    = core_to_bus_id(i_mmio_axi_arid);
                        o_m1_axi_araddr  = pa_to_axi_addr(i_mmio_axi_araddr);
                        o_m1_axi_arlen   = (i_mmio_axi_arsize == 3'd3) ? {i_mmio_axi_arlen[6:0], 1'b1} : i_mmio_axi_arlen;
                        o_m1_axi_arsize  = (i_mmio_axi_arsize == 3'd3) ? 3'd2 : i_mmio_axi_arsize;
                        o_m1_axi_arburst = i_mmio_axi_arburst;
                        o_m1_axi_arlock  = 1'b0;
                        o_m1_axi_arcache = p_axi_cache_dev;
                        o_m1_axi_arprot  = p_axi_prot_data;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    M1_SRC_PTW: begin
                        o_m1_axi_arid    = i_ptw_axi_arid;
                        o_m1_axi_araddr  = i_ptw_axi_araddr;
                        o_m1_axi_arlen   = i_ptw_axi_arlen;
                        o_m1_axi_arsize  = i_ptw_axi_arsize;
                        o_m1_axi_arburst = i_ptw_axi_arburst;
                        o_m1_axi_arlock  = i_ptw_axi_arlock;
                        o_m1_axi_arcache = i_ptw_axi_arcache;
                        o_m1_axi_arprot  = i_ptw_axi_arprot;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    M1_SRC_AMO: begin
                        o_m1_axi_arid    = core_to_bus_id(i_amo_axi_arid);
                        o_m1_axi_araddr  = pa_to_axi_addr(i_amo_axi_araddr);
                        o_m1_axi_arlen   = (i_amo_axi_arsize == 3'd3) ? {i_amo_axi_arlen[6:0], 1'b1} : i_amo_axi_arlen;
                        o_m1_axi_arsize  = (i_amo_axi_arsize == 3'd3) ? 3'd2 : i_amo_axi_arsize;
                        o_m1_axi_arburst = i_amo_axi_arburst;
                        o_m1_axi_arlock  = 1'b0;
                        o_m1_axi_arcache = amo_rd_is_mmio ? p_axi_cache_dev : p_axi_cache_norm;
                        o_m1_axi_arprot  = p_axi_prot_data;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    default: begin
                        o_m1_axi_arvalid = 1'b0;
                    end
                endcase
            end

            assign m1_core_rdata  = m1_rd_pack_q  ? {i_m1_axi_rdata, m1_rd_lo_q} :
                                    m1_rd_addr2_q ? {i_m1_axi_rdata, 32'd0}      :
                                                    {32'd0, i_m1_axi_rdata};
            assign m1_core_rresp  = (m1_rd_pack_q && (m1_rd_rresp_lo_q != 2'b00)) ?
                                    m1_rd_rresp_lo_q : i_m1_axi_rresp;
            assign m1_core_rvalid = (m1_rd_state_q == M1_RD_R) && i_m1_axi_rvalid &&
                                    ((!m1_rd_pack_q) || m1_rd_odd_q);

            assign o_mshr_axi_rid    = m1_rd_arid_q;
            assign o_mshr_axi_rdata  = m1_core_rdata;
            assign o_mshr_axi_rresp  = m1_core_rresp;
            assign o_mshr_axi_rlast  = i_m1_axi_rlast;
            assign o_mshr_axi_rvalid = m1_core_rvalid && (m1_rd_src_q == M1_SRC_MSHR);

            assign o_mmio_axi_rid    = m1_rd_arid_q;
            assign o_mmio_axi_rdata  = m1_core_rdata;
            assign o_mmio_axi_rresp  = m1_core_rresp;
            assign o_mmio_axi_rlast  = i_m1_axi_rlast;
            assign o_mmio_axi_rvalid = m1_core_rvalid && (m1_rd_src_q == M1_SRC_MMIO);

            assign o_ptw_axi_rid     = i_m1_axi_rid;
            assign o_ptw_axi_rdata   = i_m1_axi_rdata;
            assign o_ptw_axi_rresp   = i_m1_axi_rresp;
            assign o_ptw_axi_rlast   = i_m1_axi_rlast;
            assign o_ptw_axi_rvalid  = (m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_PTW) && i_m1_axi_rvalid;

            assign o_amo_axi_rid     = m1_rd_arid_q;
            assign o_amo_axi_rdata   = m1_core_rdata;
            assign o_amo_axi_rresp   = m1_core_rresp;
            assign o_amo_axi_rlast   = i_m1_axi_rlast;
            assign o_amo_axi_rvalid  = m1_core_rvalid && (m1_rd_src_q == M1_SRC_AMO);

            assign o_m1_axi_rready   =
                (m1_rd_state_q != M1_RD_R)      ? 1'b0             :
                (m1_rd_src_q == M1_SRC_PTW)     ? i_ptw_axi_rready :
                (m1_rd_pack_q && (!m1_rd_odd_q)) ? 1'b1            :
                                                  m1_core_rready;
        end
        else begin : g_m1_rd_w128
            // Wide 128-bit external AXI read adapter for MSHR / MMIO / AMO;
            // PTW passes through natively at 128-bit without unpacking.
            logic        m1_rd_unpack_q;
            logic        m1_rd_addr3_q;
            logic        m1_rd_hi_vld_q;
            logic [63:0] m1_rd_hi_data_q;
            logic [1:0]  m1_rd_hi_rresp_q;
            logic        m1_rd_hi_rlast_q;

            logic        mshr_is_widen;
            logic        mmio_is_widen;
            logic        amo_is_widen;
            logic        m1_core_rready;
            logic        m1_core_rvalid;
            logic [63:0] m1_core_rdata;
            logic [1:0]  m1_core_rresp;
            logic        m1_core_rlast;

            assign mshr_is_widen  = (i_mshr_axi_arsize == 3'd3) && i_mshr_axi_arlen[0] && (!i_mshr_axi_araddr[3]);
            assign mmio_is_widen  = (i_mmio_axi_arsize == 3'd3) && i_mmio_axi_arlen[0] && (!i_mmio_axi_araddr[3]);
            assign amo_is_widen   = (i_amo_axi_arsize  == 3'd3) && i_amo_axi_arlen[0]  && (!i_amo_axi_araddr[3]);

            assign m1_core_rready =
                (m1_rd_src_q == M1_SRC_MSHR) ? i_mshr_axi_rready :
                (m1_rd_src_q == M1_SRC_MMIO) ? i_mmio_axi_rready :
                (m1_rd_src_q == M1_SRC_AMO)  ? i_amo_axi_rready  :
                                               1'b0;

            assign m1_r_last_fire = (m1_rd_state_q == M1_RD_R) &&
                                    (m1_rd_unpack_q ?
                                        (m1_rd_hi_vld_q && m1_rd_hi_rlast_q && m1_core_rready) :
                                        (i_m1_axi_rvalid && o_m1_axi_rready && i_m1_axi_rlast));

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    m1_rd_unpack_q   <= 1'b0;
                    m1_rd_addr3_q    <= 1'b0;
                    m1_rd_hi_vld_q   <= 1'b0;
                    m1_rd_hi_data_q  <= 64'd0;
                    m1_rd_hi_rresp_q <= 2'b00;
                    m1_rd_hi_rlast_q <= 1'b0;
                end
                else begin
                    if (m1_ar_fire) begin
                        m1_rd_hi_vld_q <= 1'b0;
                        case (ar_sel)
                            M1_SRC_MSHR: begin
                                m1_rd_unpack_q <= mshr_is_widen;
                                m1_rd_addr3_q  <= i_mshr_axi_araddr[3];
                            end
                            M1_SRC_MMIO: begin
                                m1_rd_unpack_q <= mmio_is_widen;
                                m1_rd_addr3_q  <= i_mmio_axi_araddr[3];
                            end
                            M1_SRC_AMO: begin
                                m1_rd_unpack_q <= amo_is_widen;
                                m1_rd_addr3_q  <= i_amo_axi_araddr[3];
                            end
                            default: begin
                                m1_rd_unpack_q <= 1'b0;
                                m1_rd_addr3_q  <= 1'b0;
                            end
                        endcase
                    end
                    else if ((m1_rd_state_q == M1_RD_R) && m1_rd_unpack_q) begin
                        if (m1_rd_hi_vld_q) begin
                            if (m1_core_rready) begin
                                m1_rd_hi_vld_q <= 1'b0;
                            end
                        end
                        else if (i_m1_axi_rvalid && m1_core_rready) begin
                            m1_rd_hi_data_q  <= i_m1_axi_rdata[127:64];
                            m1_rd_hi_rresp_q <= i_m1_axi_rresp;
                            m1_rd_hi_rlast_q <= i_m1_axi_rlast;
                            m1_rd_hi_vld_q   <= 1'b1;
                        end
                    end
                end
            end

            always_comb begin
                o_m1_axi_arid    = '0;
                o_m1_axi_araddr  = '0;
                o_m1_axi_arlen   = 8'd0;
                o_m1_axi_arsize  = 3'd3;
                o_m1_axi_arburst = 2'b01;
                o_m1_axi_arlock  = 1'b0;
                o_m1_axi_arcache = p_axi_cache_norm;
                o_m1_axi_arprot  = p_axi_prot_data;
                o_m1_axi_arqos   = 4'b0000;
                o_m1_axi_arvalid = 1'b0;

                case (ar_sel)
                    M1_SRC_MSHR: begin
                        o_m1_axi_arid    = core_to_bus_id(i_mshr_axi_arid);
                        o_m1_axi_araddr  = pa_to_axi_addr(i_mshr_axi_araddr);
                        o_m1_axi_arlen   = mshr_is_widen ? {1'b0, i_mshr_axi_arlen[7:1]} : i_mshr_axi_arlen;
                        o_m1_axi_arsize  = mshr_is_widen ? 3'd4 : i_mshr_axi_arsize;
                        o_m1_axi_arburst = i_mshr_axi_arburst;
                        o_m1_axi_arlock  = 1'b0;
                        o_m1_axi_arcache = p_axi_cache_norm;
                        o_m1_axi_arprot  = p_axi_prot_data;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    M1_SRC_MMIO: begin
                        o_m1_axi_arid    = core_to_bus_id(i_mmio_axi_arid);
                        o_m1_axi_araddr  = pa_to_axi_addr(i_mmio_axi_araddr);
                        o_m1_axi_arlen   = mmio_is_widen ? {1'b0, i_mmio_axi_arlen[7:1]} : i_mmio_axi_arlen;
                        o_m1_axi_arsize  = mmio_is_widen ? 3'd4 : i_mmio_axi_arsize;
                        o_m1_axi_arburst = i_mmio_axi_arburst;
                        o_m1_axi_arlock  = 1'b0;
                        o_m1_axi_arcache = p_axi_cache_dev;
                        o_m1_axi_arprot  = p_axi_prot_data;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    M1_SRC_PTW: begin
                        o_m1_axi_arid    = i_ptw_axi_arid;
                        o_m1_axi_araddr  = i_ptw_axi_araddr;
                        o_m1_axi_arlen   = i_ptw_axi_arlen;
                        o_m1_axi_arsize  = i_ptw_axi_arsize;
                        o_m1_axi_arburst = i_ptw_axi_arburst;
                        o_m1_axi_arlock  = i_ptw_axi_arlock;
                        o_m1_axi_arcache = i_ptw_axi_arcache;
                        o_m1_axi_arprot  = i_ptw_axi_arprot;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    M1_SRC_AMO: begin
                        o_m1_axi_arid    = core_to_bus_id(i_amo_axi_arid);
                        o_m1_axi_araddr  = pa_to_axi_addr(i_amo_axi_araddr);
                        o_m1_axi_arlen   = amo_is_widen ? {1'b0, i_amo_axi_arlen[7:1]} : i_amo_axi_arlen;
                        o_m1_axi_arsize  = amo_is_widen ? 3'd4 : i_amo_axi_arsize;
                        o_m1_axi_arburst = i_amo_axi_arburst;
                        o_m1_axi_arlock  = 1'b0;
                        o_m1_axi_arcache = amo_rd_is_mmio ? p_axi_cache_dev : p_axi_cache_norm;
                        o_m1_axi_arprot  = p_axi_prot_data;
                        o_m1_axi_arvalid = 1'b1;
                    end

                    default: begin
                        o_m1_axi_arvalid = 1'b0;
                    end
                endcase
            end

            assign m1_core_rdata  = (m1_rd_unpack_q && m1_rd_hi_vld_q) ? m1_rd_hi_data_q       :
                                    m1_rd_unpack_q                     ? i_m1_axi_rdata[63:0]   :
                                    m1_rd_addr3_q                      ? i_m1_axi_rdata[127:64] :
                                                                         i_m1_axi_rdata[63:0];
            assign m1_core_rresp  = (m1_rd_unpack_q && m1_rd_hi_vld_q) ? m1_rd_hi_rresp_q : i_m1_axi_rresp;
            assign m1_core_rlast  = m1_rd_unpack_q ? (m1_rd_hi_vld_q && m1_rd_hi_rlast_q) : i_m1_axi_rlast;
            assign m1_core_rvalid = (m1_rd_state_q == M1_RD_R) &&
                                    ((m1_rd_unpack_q && m1_rd_hi_vld_q) ? 1'b1 : i_m1_axi_rvalid);

            assign o_mshr_axi_rid    = m1_rd_arid_q;
            assign o_mshr_axi_rdata  = m1_core_rdata;
            assign o_mshr_axi_rresp  = m1_core_rresp;
            assign o_mshr_axi_rlast  = m1_core_rlast;
            assign o_mshr_axi_rvalid = m1_core_rvalid && (m1_rd_src_q == M1_SRC_MSHR);

            assign o_mmio_axi_rid    = m1_rd_arid_q;
            assign o_mmio_axi_rdata  = m1_core_rdata;
            assign o_mmio_axi_rresp  = m1_core_rresp;
            assign o_mmio_axi_rlast  = m1_core_rlast;
            assign o_mmio_axi_rvalid = m1_core_rvalid && (m1_rd_src_q == M1_SRC_MMIO);

            assign o_ptw_axi_rid     = i_m1_axi_rid;
            assign o_ptw_axi_rdata   = i_m1_axi_rdata;
            assign o_ptw_axi_rresp   = i_m1_axi_rresp;
            assign o_ptw_axi_rlast   = i_m1_axi_rlast;
            assign o_ptw_axi_rvalid  = (m1_rd_state_q == M1_RD_R) && (m1_rd_src_q == M1_SRC_PTW) && i_m1_axi_rvalid;

            assign o_amo_axi_rid     = m1_rd_arid_q;
            assign o_amo_axi_rdata   = m1_core_rdata;
            assign o_amo_axi_rresp   = m1_core_rresp;
            assign o_amo_axi_rlast   = m1_core_rlast;
            assign o_amo_axi_rvalid  = m1_core_rvalid && (m1_rd_src_q == M1_SRC_AMO);

            assign o_m1_axi_rready   =
                (m1_rd_state_q != M1_RD_R)          ? 1'b0             :
                (m1_rd_src_q == M1_SRC_PTW)         ? i_ptw_axi_rready :
                (m1_rd_unpack_q && m1_rd_hi_vld_q)  ? 1'b0             :
                                                      m1_core_rready;
        end
    endgenerate

    // ========================================================================
    // 4. TLB Adapter (I-TLB IF1->IF2 & 2->1 D-TLB with Bare/M-mode Bypass)
    // ========================================================================
    logic [3:0] satp_mode;
    logic       satp_mmu_on;
    logic [1:0] lsu_eff_priv;
    logic       ifu_sv39_en;
    logic       lsu_sv39_en;

    assign satp_mode    = i_satp[63:60];
    assign satp_mmu_on  = (P_XLEN == 64) ? (satp_mode == p_satp_mode_sv39) : i_satp[31];
    assign lsu_eff_priv = ((i_cur_priv == p_priv_m) && i_mstatus_mprv) ? i_mstatus_mpp : i_cur_priv;
    assign ifu_sv39_en  = P_ENABLE_MMU_SV39 && satp_mmu_on && (i_cur_priv != p_priv_m);
    assign lsu_sv39_en  = P_ENABLE_MMU_SV39 && satp_mmu_on && (lsu_eff_priv != p_priv_m);

    // ------------------------------------------------------------------------
    // 4a. I-TLB Adapter: 1-cycle IF1->IF2 registered lookup into mmu_top
    // ------------------------------------------------------------------------
    localparam int p_xlen_slices = (P_XLEN + 15) / 16;

    logic                     itlb_if2_valid_q;
    logic [P_XLEN-1:0]        itlb_if2_va_q;
    logic                     itlb_if2_stall;
    logic                     itlb_miss_seen_q;
    logic [p_xlen_slices-1:0] itlb_miss_seen_rep_q;
    logic                     itlb_miss_done_q;
    logic                     itlb_if2_load_base;

    assign itlb_if2_stall     = itlb_if2_valid_q && ifu_sv39_en && i_mmu_ifu_stall;
    assign itlb_if2_load_base = i_if_itlb_req_valid && (!i_mmu_sfence_busy) && (!itlb_if2_stall);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            itlb_if2_valid_q     <= 1'b0;
            itlb_miss_seen_q     <= 1'b0;
            itlb_miss_seen_rep_q <= '0;
            itlb_miss_done_q     <= 1'b0;
        end
        else if (i_if_redirect_valid) begin
            itlb_if2_valid_q     <= 1'b0;
            itlb_miss_seen_q     <= 1'b0;
            itlb_miss_seen_rep_q <= '0;
            itlb_miss_done_q     <= 1'b0;
        end
        else begin
            if (itlb_if2_load_base && (!itlb_miss_seen_q)) begin
                itlb_if2_valid_q <= 1'b1;
            end

            if (itlb_if2_valid_q && ifu_sv39_en && i_mmu_ifu_stall) begin
                itlb_miss_seen_q     <= 1'b1;
                itlb_miss_seen_rep_q <= {p_xlen_slices{1'b1}};
            end
            else if (itlb_miss_seen_q && i_mmu_ifu_resp_valid && (!i_mmu_ifu_stall)) begin
                if (i_mmu_ifu_resp_fault) begin
                    itlb_miss_seen_q     <= 1'b0;
                    itlb_miss_seen_rep_q <= '0;
                end
                else begin
                    itlb_miss_done_q <= 1'b1;
                end
            end
        end
    end

    genvar g_itlb;
    generate
        for (g_itlb = 0; g_itlb < p_xlen_slices; g_itlb = g_itlb + 1) begin : g_itlb_va_slice
            localparam int p_lo = g_itlb * 16;
            localparam int p_hi = ((p_lo + 15) < P_XLEN) ? (p_lo + 15) : (P_XLEN - 1);
            logic slice_load;

            assign slice_load = (!i_if_redirect_valid) && itlb_if2_load_base && (!itlb_miss_seen_rep_q[g_itlb]);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    itlb_if2_va_q[p_hi:p_lo] <= '0;
                end
                else if (slice_load) begin
                    itlb_if2_va_q[p_hi:p_lo] <= i_if_itlb_req_vaddr[p_hi:p_lo];
                end
            end
        end
    endgenerate

    // Ready depends only on registered IF2 state & mmu_top outputs (zero combinational loop)
    assign o_if_itlb_req_ready      = (!i_mmu_sfence_busy) && (!itlb_if2_stall) && (!itlb_miss_seen_q);
    assign o_itlb_miss_replay_valid = itlb_miss_done_q && (!i_if_fb_busy);
    assign o_itlb_miss_replay_pc    = itlb_if2_va_q;

    assign o_mmu_ifu_req_valid      = itlb_if2_valid_q && ifu_sv39_en;
    assign o_mmu_ifu_req_va         = va_to_64(itlb_if2_va_q);

    assign o_if_itlb_resp_valid     = ifu_sv39_en ? (itlb_if2_valid_q && i_mmu_ifu_resp_valid) :
                                                    itlb_if2_valid_q;
    assign o_if_itlb_resp_paddr     = ifu_sv39_en ? i_mmu_ifu_resp_pa[P_PA_W-1:0] :
                                                    va_to_pa(itlb_if2_va_q);
    assign o_if_itlb_resp_exc_valid = ifu_sv39_en ? (itlb_if2_valid_q && i_mmu_ifu_resp_fault) :
                                                    1'b0;
    assign o_if_itlb_resp_exc_cause = ifu_sv39_en ? i_mmu_ifu_resp_fault_cause :
                                                    4'd0;

    // ------------------------------------------------------------------------
    // 4b. D-TLB Adapter: 2->1 Round-Robin Arbitration + Direct Bypass
    // ------------------------------------------------------------------------
    logic                     dtlb_rr_q;
    logic [p_xlen_slices-1:0] dtlb_rr_rep_q;
    logic                     dtlb_miss_pend_q;
    logic [p_xlen_slices-1:0] dtlb_miss_pend_rep_q;
    logic [P_XLEN-1:0]        dtlb_miss_va_q;
    logic [1:0]               dtlb_miss_acc_q;
    logic                     dtlb_fault_pend_q;
    logic [p_vpn_hi:12]       dtlb_fault_vpn_q;
    logic [1:0]               dtlb_fault_acc_q;
    logic [3:0]               dtlb_fault_cause_q;

    logic                     dtlb_sel_p0;
    logic                     dtlb_sel_p1;
    logic                     dtlb_any_req;
    logic [P_XLEN-1:0]        dtlb_arb_va;
    logic [P_XLEN-1:0]        dtlb_req_va;
    logic [1:0]               dtlb_arb_acc;
    logic [1:0]               dtlb0_acc;
    logic [1:0]               dtlb1_acc;
    logic                     dtlb_p0_match_pend;
    logic                     dtlb_p1_match_pend;
    logic                     dtlb_p0_match_fault;
    logic                     dtlb_p1_match_fault;
    logic                     dtlb_p0_sv39_hit;
    logic                     dtlb_p1_sv39_hit;

    assign dtlb0_acc    = i_dtlb0_is_store ? p_acc_store : p_acc_load;
    assign dtlb1_acc    = i_dtlb1_is_store ? p_acc_store : p_acc_load;

    assign dtlb_sel_p0  = i_dtlb0_valid && ((!i_dtlb1_valid) || (!dtlb_rr_q));
    assign dtlb_sel_p1  = i_dtlb1_valid && ((!i_dtlb0_valid) ||   dtlb_rr_q);
    assign dtlb_any_req = dtlb_sel_p0 || dtlb_sel_p1;

    assign dtlb_arb_acc = dtlb_sel_p1 ? dtlb1_acc : dtlb0_acc;

    genvar g_dtlb;
    generate
        for (g_dtlb = 0; g_dtlb < p_xlen_slices; g_dtlb = g_dtlb + 1) begin : g_dtlb_va_slice
            localparam int p_lo = g_dtlb * 16;
            localparam int p_hi = ((p_lo + 15) < P_XLEN) ? (p_lo + 15) : (P_XLEN - 1);
            logic slice_sel_p1;

            assign slice_sel_p1 = i_dtlb1_valid && ((!i_dtlb0_valid) || dtlb_rr_rep_q[g_dtlb]);
            assign dtlb_arb_va[p_hi:p_lo] = slice_sel_p1 ? i_dtlb1_va[p_hi:p_lo] : i_dtlb0_va[p_hi:p_lo];
            assign dtlb_req_va[p_hi:p_lo] = dtlb_miss_pend_rep_q[g_dtlb] ? dtlb_miss_va_q[p_hi:p_lo] : dtlb_arb_va[p_hi:p_lo];

            // dtlb_miss_va_q is only consumed when dtlb_miss_pend_q == 1'b1;
            // capturing dtlb_arb_va whenever !dtlb_miss_pend_q decouples the
            // 64-bit register enable from satp/priv/fault-match/stall logic.
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    dtlb_miss_va_q[p_hi:p_lo] <= '0;
                end
                else if (!dtlb_miss_pend_rep_q[g_dtlb]) begin
                    dtlb_miss_va_q[p_hi:p_lo] <= dtlb_arb_va[p_hi:p_lo];
                end
            end
        end
    endgenerate

    // Hold a stalled Sv39/Sv32 D-TLB miss steady on mmu_top until response arrives or flush;
    // latch undelivered page faults so a replaying load/store cannot livelock against PTW.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dtlb_rr_q            <= 1'b0;
            dtlb_rr_rep_q        <= '0;
            dtlb_miss_pend_q     <= 1'b0;
            dtlb_miss_pend_rep_q <= '0;
            dtlb_miss_acc_q      <= p_acc_load;
            dtlb_fault_pend_q    <= 1'b0;
            dtlb_fault_vpn_q     <= '0;
            dtlb_fault_acc_q     <= p_acc_load;
            dtlb_fault_cause_q   <= 4'd0;
        end
        else begin
            if (lsu_sv39_en && (!dtlb_miss_pend_q) && i_dtlb0_valid && i_dtlb1_valid) begin
                dtlb_rr_q     <= !dtlb_rr_q;
                dtlb_rr_rep_q <= ~dtlb_rr_rep_q;
            end

            if (!dtlb_miss_pend_q) begin
                dtlb_miss_acc_q <= dtlb_arb_acc;
            end

            if (i_mem_flush || (!lsu_sv39_en)) begin
                dtlb_miss_pend_q     <= 1'b0;
                dtlb_miss_pend_rep_q <= '0;
                dtlb_fault_pend_q    <= 1'b0;
            end
            else begin
                if (dtlb_fault_pend_q && (dtlb_p0_match_fault || dtlb_p1_match_fault)) begin
                    dtlb_fault_pend_q <= 1'b0;
                end

                if (dtlb_miss_pend_q) begin
                    if (i_mmu_lsu_resp_valid) begin
                        dtlb_miss_pend_q     <= 1'b0;
                        dtlb_miss_pend_rep_q <= '0;
                        if (i_mmu_lsu_resp_fault && (!dtlb_p0_match_pend) && (!dtlb_p1_match_pend)) begin
                            dtlb_fault_pend_q  <= 1'b1;
                            dtlb_fault_vpn_q   <= dtlb_miss_va_q[p_vpn_hi:12];
                            dtlb_fault_acc_q   <= dtlb_miss_acc_q;
                            dtlb_fault_cause_q <= i_mmu_lsu_resp_fault_cause;
                        end
                    end
                end
                else if (dtlb_any_req && (!(dtlb_p0_match_fault || dtlb_p1_match_fault)) && i_mmu_lsu_stall) begin
                    dtlb_miss_pend_q     <= 1'b1;
                    dtlb_miss_pend_rep_q <= {p_xlen_slices{1'b1}};
                end
            end
        end
    end

    assign dtlb_p0_match_fault = dtlb_fault_pend_q && i_dtlb0_valid &&
                                 (i_dtlb0_va[p_vpn_hi:12] == dtlb_fault_vpn_q) &&
                                 (dtlb0_acc == dtlb_fault_acc_q);
    assign dtlb_p1_match_fault = dtlb_fault_pend_q && i_dtlb1_valid &&
                                 (i_dtlb1_va[p_vpn_hi:12] == dtlb_fault_vpn_q) &&
                                 (dtlb1_acc == dtlb_fault_acc_q);

    assign o_mmu_lsu_req_valid    = lsu_sv39_en && (dtlb_miss_pend_q || (dtlb_any_req && (!(dtlb_p0_match_fault || dtlb_p1_match_fault))));
    assign o_mmu_lsu_req_va       = va_to_64(dtlb_req_va);
    assign o_mmu_lsu_req_acc_type = dtlb_miss_pend_q ? dtlb_miss_acc_q : dtlb_arb_acc;
    assign o_mmu_lsu_ex_hold      = 1'b0;

    // If a replayed MEM1 request matches the completing pending miss, deliver immediately
    assign dtlb_p0_match_pend = dtlb_miss_pend_q && i_dtlb0_valid &&
                                (i_dtlb0_va[p_vpn_hi:12] == dtlb_miss_va_q[p_vpn_hi:12]) &&
                                (dtlb0_acc == dtlb_miss_acc_q);
    assign dtlb_p1_match_pend = dtlb_miss_pend_q && i_dtlb1_valid &&
                                (i_dtlb1_va[p_vpn_hi:12] == dtlb_miss_va_q[p_vpn_hi:12]) &&
                                (dtlb1_acc == dtlb_miss_acc_q);

    assign dtlb_p0_sv39_hit = i_mmu_lsu_resp_valid &&
                              (dtlb_miss_pend_q ? dtlb_p0_match_pend : dtlb_sel_p0);
    assign dtlb_p1_sv39_hit = i_mmu_lsu_resp_valid &&
                              (dtlb_miss_pend_q ? dtlb_p1_match_pend : dtlb_sel_p1);

    // Port 0 D-TLB response (0-cycle bypass when !lsu_sv39_en)
    assign o_dtlb0_hit       = lsu_sv39_en ? (dtlb_p0_match_fault || dtlb_p0_sv39_hit) : i_dtlb0_valid;
    assign o_dtlb0_pa        = lsu_sv39_en ? {i_mmu_lsu_resp_pa[P_PA_W-1:12], i_dtlb0_va[11:0]} :
                                             va_to_pa(i_dtlb0_va);
    assign o_dtlb0_fault     = lsu_sv39_en ? (dtlb_p0_match_fault || (dtlb_p0_sv39_hit && i_mmu_lsu_resp_fault)) : 1'b0;
    assign o_dtlb0_exc_cause = lsu_sv39_en ? (dtlb_p0_match_fault ? dtlb_fault_cause_q : i_mmu_lsu_resp_fault_cause) : 4'd0;

    // Port 1 D-TLB response (0-cycle bypass when !lsu_sv39_en)
    assign o_dtlb1_hit       = lsu_sv39_en ? (dtlb_p1_match_fault || dtlb_p1_sv39_hit) : i_dtlb1_valid;
    assign o_dtlb1_pa        = lsu_sv39_en ? {i_mmu_lsu_resp_pa[P_PA_W-1:12], i_dtlb1_va[11:0]} :
                                             va_to_pa(i_dtlb1_va);
    assign o_dtlb1_fault     = lsu_sv39_en ? (dtlb_p1_match_fault || (dtlb_p1_sv39_hit && i_mmu_lsu_resp_fault)) : 1'b0;
    assign o_dtlb1_exc_cause = lsu_sv39_en ? (dtlb_p1_match_fault ? dtlb_fault_cause_q : i_mmu_lsu_resp_fault_cause) : 4'd0;

endmodule

`default_nettype wire
