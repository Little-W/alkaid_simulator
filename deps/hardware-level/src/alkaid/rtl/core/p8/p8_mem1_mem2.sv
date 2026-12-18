`default_nettype none

// ============================================================================
// Module: p8_mem1_mem2
// Description: MEM1 / MEM2 memory pipeline wrapper for the 8-stage superscalar
//              p8 core. Combines:
//              - D-TLB translation interface (1-port or 2-port via P_NUM_MEM)
//              - Banked VIPT L1D Cache (u_l1_dcache_4bank)
//              - Compact Store Buffer (u_store_buffer, default P_SBUF_DEPTH=2)
//              - Non-blocking Load Buffer / MSHR (u_mshr)
//              - Sub-word load sign/zero extraction (LB/LH/LW/LD/LBU/LHU/LWU)
//              - Registered MEM2 wakeup, WB completion, and replay outputs
// ============================================================================
module p8_mem1_mem2 #(
    parameter int          P_NUM_SETS        = 64,
    parameter int          P_NUM_WAYS        = 4,
    parameter int          P_NUM_BANKS       = 1,
    parameter int unsigned P_NUM_MEM         = 1,
    parameter int          P_SBUF_DEPTH      = 2,
    parameter int          P_MSHR_DEPTH      = 2,
    parameter int          P_WAITER_DEPTH    = 4,
    parameter bit          P_ENABLE_PREFETCH = 1'b0,
    parameter int          P_PA_W            = p8_pkg::p_pa_w,
    parameter int          P_XLEN            = p8_pkg::p_xlen,
    parameter int          P_TAG_W           = 4,
    parameter int          P_AXI_ID_W        = 4,
    parameter int          P_ROB_DEPTH       = 12
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,

    // Pipeline control
    input  wire logic                   i_flush,
    input  wire logic                   i_kill_valid,
    input  wire logic [P_ROB_DEPTH-1:0] i_kill_tag_mask,
    input  wire logic                   i_invalidate_all,

    // MEM1 Port 0 Request (from AGU0: Load or Store)
    input  wire logic                   i_m1_p0_valid,
    input  wire logic                   i_m1_p0_is_load,
    input  wire logic                   i_m1_p0_is_store,
    input  wire logic [P_XLEN-1:0]      i_m1_p0_va,
    input  wire logic [P_XLEN-1:0]      i_m1_p0_st_data,
    input  wire logic [2:0]             i_m1_p0_mem_size,
    input  wire logic                   i_m1_p0_mem_unsigned,
    input  wire logic [4:0]             i_m1_p0_rd,
    input  wire logic                   i_m1_p0_rd_we,
    input  wire logic [P_TAG_W-1:0]     i_m1_p0_tag,

    // MEM1 Port 1 Request (from AGU1: Load or Store)
    input  wire logic                   i_m1_p1_valid,
    input  wire logic                   i_m1_p1_is_load,
    input  wire logic                   i_m1_p1_is_store,
    input  wire logic [P_XLEN-1:0]      i_m1_p1_va,
    input  wire logic [P_XLEN-1:0]      i_m1_p1_st_data,
    input  wire logic [2:0]             i_m1_p1_mem_size,
    input  wire logic                   i_m1_p1_mem_unsigned,
    input  wire logic [4:0]             i_m1_p1_rd,
    input  wire logic                   i_m1_p1_rd_we,
    input  wire logic [P_TAG_W-1:0]     i_m1_p1_tag,

    // D-TLB Translation Port 0 (MEM1)
    output logic                        o_dtlb0_valid,
    output logic [P_XLEN-1:0]           o_dtlb0_va,
    output logic                        o_dtlb0_is_store,
    input  wire logic                   i_dtlb0_hit,
    input  wire logic [P_PA_W-1:0]      i_dtlb0_pa,
    input  wire logic                   i_dtlb0_fault,
    input  wire logic [3:0]             i_dtlb0_exc_cause,

    // D-TLB Translation Port 1 (MEM1)
    output logic                        o_dtlb1_valid,
    output logic [P_XLEN-1:0]           o_dtlb1_va,
    output logic                        o_dtlb1_is_store,
    input  wire logic                   i_dtlb1_hit,
    input  wire logic [P_PA_W-1:0]      i_dtlb1_pa,
    input  wire logic                   i_dtlb1_fault,
    input  wire logic [3:0]             i_dtlb1_exc_cause,

    // ROB head ID for age-ordered store-to-load disambiguation
    input  wire logic [P_TAG_W-1:0]     i_rob_head_id,

    // In-order WB Store Commit Marking (up to 3-wide)
    input  wire logic                   i_commit0_valid,
    input  wire logic [P_TAG_W-1:0]     i_commit0_id,
    input  wire logic                   i_commit1_valid,
    input  wire logic [P_TAG_W-1:0]     i_commit1_id,
    input  wire logic                   i_commit2_valid,
    input  wire logic [P_TAG_W-1:0]     i_commit2_id,

    // Registered MEM2 Wakeup / WB / Replay Outputs - Port 0
    output logic                        o_wakeup0_valid,
    output logic [P_TAG_W-1:0]          o_wakeup0_tag,
    output logic [4:0]                  o_wakeup0_rd,
    output logic [P_XLEN-1:0]           o_wakeup0_data,

    output logic                        o_wb0_valid,
    output logic [P_TAG_W-1:0]          o_wb0_tag,
    output logic [4:0]                  o_wb0_rd,
    output logic                        o_wb0_rd_we,
    output logic [P_XLEN-1:0]           o_wb0_data,
    output logic                        o_wb0_exc_valid,
    output logic [3:0]                  o_wb0_exc_cause,
    output logic [P_XLEN-1:0]           o_wb0_tval,

    output logic                        o_replay0_valid,
    output logic [P_TAG_W-1:0]          o_replay0_tag,

    // Registered MEM2 Wakeup / WB / Replay Outputs - Port 1
    output logic                        o_wakeup1_valid,
    output logic [P_TAG_W-1:0]          o_wakeup1_tag,
    output logic [4:0]                  o_wakeup1_rd,
    output logic [P_XLEN-1:0]           o_wakeup1_data,

    output logic                        o_wb1_valid,
    output logic [P_TAG_W-1:0]          o_wb1_tag,
    output logic [4:0]                  o_wb1_rd,
    output logic                        o_wb1_rd_we,
    output logic [P_XLEN-1:0]           o_wb1_data,
    output logic                        o_wb1_exc_valid,
    output logic [3:0]                  o_wb1_exc_cause,
    output logic [P_XLEN-1:0]           o_wb1_tval,

    output logic                        o_replay1_valid,
    output logic [P_TAG_W-1:0]          o_replay1_tag,

    // Registered Async Wakeup / WB Output (MSHR Early Restart & MMIO Load Return)
    output logic                        o_async_wakeup_valid,
    output logic [P_TAG_W-1:0]          o_async_wakeup_tag,
    output logic [4:0]                  o_async_wakeup_rd,
    output logic [P_XLEN-1:0]           o_async_wakeup_data,

    output logic                        o_async_wb_valid,
    output logic [P_TAG_W-1:0]          o_async_wb_tag,
    output logic [4:0]                  o_async_wb_rd,
    output logic                        o_async_wb_rd_we,
    output logic [P_XLEN-1:0]           o_async_wb_data,
    output logic                        o_async_wb_exc_valid,
    output logic [3:0]                  o_async_wb_exc_cause,

    // AXI4-Full Master Read Channel (MSHR 8-beat INCR Refill)
    output logic                        o_mshr_axi_arvalid,
    input  wire logic                   i_mshr_axi_arready,
    output logic [P_AXI_ID_W-1:0]       o_mshr_axi_arid,
    output logic [P_PA_W-1:0]           o_mshr_axi_araddr,
    output logic [7:0]                  o_mshr_axi_arlen,
    output logic [2:0]                  o_mshr_axi_arsize,
    output logic [1:0]                  o_mshr_axi_arburst,

    input  wire logic                   i_mshr_axi_rvalid,
    output logic                        o_mshr_axi_rready,
    input  wire logic [P_AXI_ID_W-1:0]  i_mshr_axi_rid,
    input  wire logic [63:0]            i_mshr_axi_rdata,
    input  wire logic [1:0]             i_mshr_axi_rresp,
    input  wire logic                   i_mshr_axi_rlast,

    // AXI4-Full Master Read Channel (MMIO Non-Cacheable Single-Beat)
    output logic                        o_mmio_axi_arvalid,
    input  wire logic                   i_mmio_axi_arready,
    output logic [P_AXI_ID_W-1:0]       o_mmio_axi_arid,
    output logic [P_PA_W-1:0]           o_mmio_axi_araddr,
    output logic [7:0]                  o_mmio_axi_arlen,
    output logic [2:0]                  o_mmio_axi_arsize,
    output logic [1:0]                  o_mmio_axi_arburst,

    input  wire logic                   i_mmio_axi_rvalid,
    output logic                        o_mmio_axi_rready,
    input  wire logic [P_AXI_ID_W-1:0]  i_mmio_axi_rid,
    input  wire logic [63:0]            i_mmio_axi_rdata,
    input  wire logic [1:0]             i_mmio_axi_rresp,
    input  wire logic                   i_mmio_axi_rlast,

    // AXI4-Full Master Write Channel (Write-Through & MMIO Single-Beat)
    output logic                        o_axi_awvalid,
    input  wire logic                   i_axi_awready,
    output logic [P_AXI_ID_W-1:0]       o_axi_awid,
    output logic [P_PA_W-1:0]           o_axi_awaddr,
    output logic [7:0]                  o_axi_awlen,
    output logic [2:0]                  o_axi_awsize,
    output logic [1:0]                  o_axi_awburst,

    output logic                        o_axi_wvalid,
    input  wire logic                   i_axi_wready,
    output logic [63:0]                 o_axi_wdata,
    output logic [7:0]                  o_axi_wstrb,
    output logic                        o_axi_wlast,

    input  wire logic                   i_axi_bvalid,
    output logic                        o_axi_bready,
    input  wire logic [P_AXI_ID_W-1:0]  i_axi_bid,
    input  wire logic [1:0]             i_axi_bresp,

    // Status outputs (for fence / serialize)
    output logic                        o_sbuf_full,
    output logic                        o_sbuf_empty,
    output logic                        o_st_replay_pend,
    output logic                        o_mshr_full,
    output logic                        o_mshr_busy,
    output logic                        o_mmio_busy,

    // Optional early MEM1->MEM2 speculative load wakeup outputs (for 2-cycle Load->Use)
    output logic                        o_early_wakeup0_valid,
    output logic [P_TAG_W-1:0]          o_early_wakeup0_tag,
    output logic [4:0]                  o_early_wakeup0_rd,
    output logic                        o_early_wakeup1_valid,
    output logic [P_TAG_W-1:0]          o_early_wakeup1_tag,
    output logic [4:0]                  o_early_wakeup1_rd,

    // Store drain snoop output (for AMO LR/SC reservation invalidation)
    output logic                        o_snoop_st_valid,
    output logic [P_PA_W-1:0]           o_snoop_st_paddr
);

    localparam int p_bus_w     = 64;
    localparam int p_mmio_hi_w = P_PA_W - 31;
    localparam logic [3:0] p_exc_load_access_fault = 4'd5;

    // -------------------------------------------------------------------------
    // Submodule Boundary Signals: u_store_buffer
    // -------------------------------------------------------------------------
    logic                 sbuf_i_flush;
    logic                 sbuf_i_alloc_valid;
    logic                 sbuf_o_alloc_ready;
    logic [P_PA_W-1:0]    sbuf_i_alloc_pa;
    logic [p_bus_w-1:0]   sbuf_i_alloc_data;
    logic [7:0]           sbuf_i_alloc_mask;
    logic [P_TAG_W-1:0]   sbuf_i_alloc_commit_id;
    logic                 sbuf_i_alloc_is_mmio;

    logic                 sbuf_i_ld0_valid;
    logic [P_PA_W-1:0]    sbuf_i_ld0_pa;
    logic [7:0]           sbuf_i_ld0_mask;
    logic                 sbuf_o_ld0_fwd_valid;
    logic [7:0]           sbuf_o_ld0_fwd_mask;
    logic [p_bus_w-1:0]   sbuf_o_ld0_fwd_data;
    logic                 sbuf_o_ld0_partial_replay;

    logic                 sbuf_i_ld1_valid;
    logic [P_PA_W-1:0]    sbuf_i_ld1_pa;
    logic [7:0]           sbuf_i_ld1_mask;
    logic [P_TAG_W-1:0]   sbuf_i_ld1_commit_id;
    logic                 sbuf_o_ld1_fwd_valid;
    logic [7:0]           sbuf_o_ld1_fwd_mask;
    logic [p_bus_w-1:0]   sbuf_o_ld1_fwd_data;
    logic                 sbuf_o_ld1_partial_replay;

    logic                 sbuf_i_commit0_valid;
    logic [P_TAG_W-1:0]   sbuf_i_commit0_id;
    logic                 sbuf_i_commit1_valid;
    logic [P_TAG_W-1:0]   sbuf_i_commit1_id;
    logic                 sbuf_i_commit2_valid;
    logic [P_TAG_W-1:0]   sbuf_i_commit2_id;

    logic                 sbuf_o_drain_valid;
    logic                 sbuf_i_drain_ready;
    logic [P_PA_W-1:0]    sbuf_o_drain_pa;
    logic [p_bus_w-1:0]   sbuf_o_drain_data;
    logic [7:0]           sbuf_o_drain_mask;
    logic                 sbuf_o_drain_is_mmio;

    logic                 sbuf_o_full;
    logic                 sbuf_o_empty;
    logic                 sbuf_o_has_uncommitted;

    logic                 unused_sbuf_has_uncommitted;
    assign unused_sbuf_has_uncommitted = sbuf_o_has_uncommitted;

    // -------------------------------------------------------------------------
    // Submodule Boundary Signals: u_mshr
    // -------------------------------------------------------------------------
    logic                   mshr_i_flush;
    logic                   mshr_i_kill_valid;
    logic [P_ROB_DEPTH-1:0] mshr_i_kill_tag_mask;
    logic                   mshr_i_pf_allow;
    logic                   mshr_i_miss_valid;
    logic                   mshr_o_miss_ready;
    logic [P_PA_W-1:0]      mshr_i_miss_pa;
    logic [P_TAG_W-1:0]     mshr_i_miss_tag;
    logic [4:0]             mshr_i_miss_rd;
    logic                   mshr_i_miss_rd_we;
    logic [2:0]             mshr_i_miss_mem_size;
    logic                   mshr_i_miss_mem_unsigned;

    logic                   mshr_o_wakeup_valid;
    logic [p_bus_w-1:0]     mshr_o_wakeup_data;
    logic [P_TAG_W-1:0]     mshr_o_wakeup_tag;
    logic [4:0]             mshr_o_wakeup_rd;
    logic                   mshr_o_wakeup_rd_we;
    logic [2:0]             mshr_o_wakeup_byte_offset;
    logic [2:0]             mshr_o_wakeup_mem_size;
    logic                   mshr_o_wakeup_mem_unsigned;
    logic                   mshr_o_wakeup_err;

    logic                   mshr_o_refill_valid;
    logic                   mshr_i_refill_ready;
    logic [P_PA_W-1:0]      mshr_o_refill_pa;
    logic [2:0]             mshr_o_refill_beat;
    logic [p_bus_w-1:0]     mshr_o_refill_data;
    logic                   mshr_o_refill_last;

    logic                   mshr_o_axi_arvalid;
    logic                   mshr_i_axi_arready;
    logic [P_AXI_ID_W-1:0]  mshr_o_axi_arid;
    logic [P_PA_W-1:0]      mshr_o_axi_araddr;
    logic [7:0]             mshr_o_axi_arlen;
    logic [2:0]             mshr_o_axi_arsize;
    logic [1:0]             mshr_o_axi_arburst;

    logic                   mshr_i_axi_rvalid;
    logic                   mshr_o_axi_rready;
    logic [P_AXI_ID_W-1:0]  mshr_i_axi_rid;
    logic [p_bus_w-1:0]     mshr_i_axi_rdata;
    logic [1:0]             mshr_i_axi_rresp;
    logic                   mshr_i_axi_rlast;

    logic                   mshr_o_mshr_full;
    logic                   mshr_o_mshr_busy;

    // -------------------------------------------------------------------------
    // Submodule Boundary Signals: u_l1_dcache_4bank
    // -------------------------------------------------------------------------
    logic                   dcache_i_flush;
    logic                   dcache_i_invalidate_all;

    logic                   dcache_i_ld0_valid;
    logic [8:0]             dcache_i_ld0_va_idx;
    logic [P_PA_W-1:0]      dcache_i_ld0_pa;
    logic                   dcache_o_ld0_s2_valid;
    logic                   dcache_o_ld0_s2_hit;
    logic                   dcache_o_ld0_s2_miss;
    logic                   dcache_o_ld0_s2_bank_conflict;
    logic                   dcache_o_ld0_s2_is_mmio;
    logic [p_bus_w-1:0]     dcache_o_ld0_s2_data;

    logic                   dcache_i_ld1_valid;
    logic [8:0]             dcache_i_ld1_va_idx;
    logic [P_PA_W-1:0]      dcache_i_ld1_pa;
    logic                   dcache_o_ld1_s2_valid;
    logic                   dcache_o_ld1_s2_hit;
    logic                   dcache_o_ld1_s2_miss;
    logic                   dcache_o_ld1_s2_bank_conflict;
    logic                   dcache_o_ld1_s2_is_mmio;
    logic [p_bus_w-1:0]     dcache_o_ld1_s2_data;

    logic                   dcache_i_st_valid;
    logic                   dcache_o_st_ready;
    logic [P_PA_W-1:0]      dcache_i_st_pa;
    logic [p_bus_w-1:0]     dcache_i_st_data;
    logic [7:0]             dcache_i_st_mask;
    logic                   dcache_i_st_is_mmio;

    logic                   dcache_i_refill_valid;
    logic                   dcache_o_refill_ready;
    logic [P_PA_W-1:0]      dcache_i_refill_pa;
    logic [2:0]             dcache_i_refill_beat;
    logic [p_bus_w-1:0]     dcache_i_refill_data;
    logic                   dcache_i_refill_last;

    logic                   dcache_i_mmio_ld_valid;
    logic                   dcache_o_mmio_ld_ready;
    logic [P_PA_W-1:0]      dcache_i_mmio_ld_pa;
    logic [2:0]             dcache_i_mmio_ld_mem_size;
    logic                   dcache_i_mmio_ld_mem_unsigned;
    logic [P_TAG_W-1:0]     dcache_i_mmio_ld_tag;
    logic [4:0]             dcache_i_mmio_ld_rd;
    logic                   dcache_i_mmio_ld_rd_we;

    logic                   dcache_o_mmio_ld_resp_valid;
    logic [p_bus_w-1:0]     dcache_o_mmio_ld_resp_data;
    logic [P_TAG_W-1:0]     dcache_o_mmio_ld_resp_tag;
    logic [4:0]             dcache_o_mmio_ld_resp_rd;
    logic                   dcache_o_mmio_ld_resp_rd_we;
    logic [2:0]             dcache_o_mmio_ld_resp_byte_offset;
    logic [2:0]             dcache_o_mmio_ld_resp_mem_size;
    logic                   dcache_o_mmio_ld_resp_mem_unsigned;
    logic                   dcache_o_mmio_ld_resp_err;

    logic                   dcache_o_mmio_axi_arvalid;
    logic                   dcache_i_mmio_axi_arready;
    logic [P_AXI_ID_W-1:0]  dcache_o_mmio_axi_arid;
    logic [P_PA_W-1:0]      dcache_o_mmio_axi_araddr;
    logic [7:0]             dcache_o_mmio_axi_arlen;
    logic [2:0]             dcache_o_mmio_axi_arsize;
    logic [1:0]             dcache_o_mmio_axi_arburst;

    logic                   dcache_i_mmio_axi_rvalid;
    logic                   dcache_o_mmio_axi_rready;
    logic [P_AXI_ID_W-1:0]  dcache_i_mmio_axi_rid;
    logic [p_bus_w-1:0]     dcache_i_mmio_axi_rdata;
    logic [1:0]             dcache_i_mmio_axi_rresp;
    logic                   dcache_i_mmio_axi_rlast;

    logic                   dcache_o_axi_awvalid;
    logic                   dcache_i_axi_awready;
    logic [P_AXI_ID_W-1:0]  dcache_o_axi_awid;
    logic [P_PA_W-1:0]      dcache_o_axi_awaddr;
    logic [7:0]             dcache_o_axi_awlen;
    logic [2:0]             dcache_o_axi_awsize;
    logic [1:0]             dcache_o_axi_awburst;

    logic                   dcache_o_axi_wvalid;
    logic                   dcache_i_axi_wready;
    logic [p_bus_w-1:0]     dcache_o_axi_wdata;
    logic [7:0]             dcache_o_axi_wstrb;
    logic                   dcache_o_axi_wlast;

    logic                   dcache_i_axi_bvalid;
    logic                   dcache_o_axi_bready;
    logic [P_AXI_ID_W-1:0]  dcache_i_axi_bid;
    logic [1:0]             dcache_i_axi_bresp;

    logic                   dcache_o_mmio_busy;

    logic unused_dcache_ld0_s2_valid;
    logic unused_dcache_ld1_s2_valid;
    assign unused_dcache_ld0_s2_valid = dcache_o_ld0_s2_valid;
    assign unused_dcache_ld1_s2_valid = dcache_o_ld1_s2_valid;

    // -------------------------------------------------------------------------
    // MEM1 Stage (Port 0): Byte-Mask Generation, Store Lane Replication, D-TLB
    // -------------------------------------------------------------------------
    logic [7:0]         m1_p0_mask;
    logic [p_bus_w-1:0] m1_p0_st_aligned;

    generate
        if (P_XLEN == 64) begin : g_st_align_p0_64
            always_comb begin
                m1_p0_mask       = 8'hFF;
                m1_p0_st_aligned = i_m1_p0_st_data;

                case (i_m1_p0_mem_size[1:0])
                    2'd0: begin
                        m1_p0_mask       = 8'b0000_0001 << i_m1_p0_va[2:0];
                        m1_p0_st_aligned = {8{i_m1_p0_st_data[7:0]}};
                    end
                    2'd1: begin
                        m1_p0_mask       = 8'b0000_0011 << {i_m1_p0_va[2:1], 1'b0};
                        m1_p0_st_aligned = {4{i_m1_p0_st_data[15:0]}};
                    end
                    2'd2: begin
                        m1_p0_mask       = 8'b0000_1111 << {i_m1_p0_va[2], 2'b00};
                        m1_p0_st_aligned = {2{i_m1_p0_st_data[31:0]}};
                    end
                    2'd3: begin
                        m1_p0_mask       = 8'hFF;
                        m1_p0_st_aligned = i_m1_p0_st_data;
                    end
                endcase
            end
        end
        else begin : g_st_align_p0_32
            always_comb begin
                m1_p0_mask       = 8'b0000_1111 << {i_m1_p0_va[2], 2'b00};
                m1_p0_st_aligned = {2{i_m1_p0_st_data[31:0]}};

                case (i_m1_p0_mem_size[1:0])
                    2'd0: begin
                        m1_p0_mask       = 8'b0000_0001 << i_m1_p0_va[2:0];
                        m1_p0_st_aligned = {8{i_m1_p0_st_data[7:0]}};
                    end
                    2'd1: begin
                        m1_p0_mask       = 8'b0000_0011 << {i_m1_p0_va[2:1], 1'b0};
                        m1_p0_st_aligned = {4{i_m1_p0_st_data[15:0]}};
                    end
                    2'd2: begin
                        m1_p0_mask       = 8'b0000_1111 << {i_m1_p0_va[2], 2'b00};
                        m1_p0_st_aligned = {2{i_m1_p0_st_data[31:0]}};
                    end
                    2'd3: begin
                        m1_p0_mask       = 8'b0000_1111 << {i_m1_p0_va[2], 2'b00};
                        m1_p0_st_aligned = {2{i_m1_p0_st_data[31:0]}};
                    end
                endcase
            end
        end
    endgenerate

    // D-TLB Port 0 Outputs
    assign o_dtlb0_valid    = i_m1_p0_valid && (i_m1_p0_is_load || i_m1_p0_is_store);
    assign o_dtlb0_va       = i_m1_p0_va;
    assign o_dtlb0_is_store = i_m1_p0_is_store;

    logic m1_p0_is_mmio;
    logic m1_p0_is_st_raw;
    logic m1_p0_v_nk;
    logic m1_p0_st_req;
    logic m1_p0_st_alloc_ok;
    logic m1_p0_ld_ok_d;

    assign m1_p0_is_mmio     = (i_dtlb0_pa[P_PA_W-1:31] == {p_mmio_hi_w{1'b0}});
    assign m1_p0_is_st_raw   = i_m1_p0_valid && i_m1_p0_is_store;
    assign m1_p0_v_nk        = i_m1_p0_valid && (!(i_kill_valid && i_kill_tag_mask[i_m1_p0_tag]));
    assign m1_p0_st_req      = m1_p0_v_nk && i_m1_p0_is_store && i_dtlb0_hit && (!i_dtlb0_fault) && (!i_flush);
    assign m1_p0_st_alloc_ok = m1_p0_st_req && sbuf_o_alloc_ready;
    assign m1_p0_ld_ok_d     = m1_p0_v_nk && i_m1_p0_is_load && i_dtlb0_hit && (!i_dtlb0_fault);

    // -------------------------------------------------------------------------
    // MEM1 -> MEM2 Pipeline Registers (Port 0)
    // -------------------------------------------------------------------------
    logic               m2_p0_valid_q;
    logic               m2_p0_is_store_q;
    logic [P_PA_W-1:0]  m2_p0_pa_q;
    logic [P_XLEN-1:0]  m2_p0_va_q;
    logic [2:0]         m2_p0_mem_size_q;
    logic               m2_p0_mem_unsigned_q;
    logic [4:0]         m2_p0_rd_q;
    logic               m2_p0_rd_we_q;
    logic [P_TAG_W-1:0] m2_p0_tag_q;
    logic               m2_p0_tlb_hit_q;
    logic               m2_p0_tlb_fault_q;
    logic [3:0]         m2_p0_exc_cause_q;
    logic               m2_p0_st_alloc_ok_q;
    logic               m2_p0_ld_ok_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m2_p0_valid_q       <= 1'b0;
            m2_p0_is_store_q    <= 1'b0;
            m2_p0_tlb_hit_q     <= 1'b0;
            m2_p0_tlb_fault_q   <= 1'b0;
            m2_p0_st_alloc_ok_q <= 1'b0;
            m2_p0_ld_ok_q       <= 1'b0;
        end
        else if (i_flush) begin
            m2_p0_valid_q       <= 1'b0;
            m2_p0_ld_ok_q       <= 1'b0;
        end
        else begin
            m2_p0_valid_q       <= m1_p0_v_nk;
            m2_p0_is_store_q    <= i_m1_p0_is_store;
            m2_p0_tlb_hit_q     <= i_dtlb0_hit;
            m2_p0_tlb_fault_q   <= i_dtlb0_fault;
            m2_p0_st_alloc_ok_q <= m1_p0_st_alloc_ok;
            m2_p0_ld_ok_q       <= m1_p0_ld_ok_d;
        end
    end

    always_ff @(posedge clk) begin
        m2_p0_pa_q           <= i_dtlb0_pa;
        m2_p0_va_q           <= i_m1_p0_va;
        m2_p0_mem_size_q     <= i_m1_p0_mem_size;
        m2_p0_mem_unsigned_q <= i_m1_p0_mem_unsigned;
        m2_p0_rd_q           <= i_m1_p0_rd;
        m2_p0_rd_we_q        <= i_m1_p0_rd_we;
        m2_p0_tag_q          <= i_m1_p0_tag;
        m2_p0_exc_cause_q    <= i_dtlb0_exc_cause;
    end

    // -------------------------------------------------------------------------
    // MEM2 Stage (Port 0): STLF Merge, Sub-Word Extraction & Resolution
    // -------------------------------------------------------------------------
    logic [p_bus_w-1:0] m2_p0_raw_dw;
    logic [P_XLEN-1:0]  m2_p0_ext_data;

    genvar g_rdw0;
    generate
        for (g_rdw0 = 0; g_rdw0 < 8; g_rdw0 = g_rdw0 + 1) begin : g_p0_raw_dw
            assign m2_p0_raw_dw[g_rdw0*8 +: 8] =
                sbuf_o_ld0_fwd_mask[g_rdw0] ? sbuf_o_ld0_fwd_data[g_rdw0*8 +: 8] :
                                              dcache_o_ld0_s2_data[g_rdw0*8 +: 8];
        end
    endgenerate

    logic [31:0] p0_ext_word;
    logic [15:0] p0_ext_half;
    logic [7:0]  p0_ext_byte;
    logic        p0_sign_bit;

    assign p0_ext_word = m2_p0_pa_q[2] ? m2_p0_raw_dw[63:32] : m2_p0_raw_dw[31:0];
    assign p0_ext_half = m2_p0_pa_q[1] ? p0_ext_word[31:16]  : p0_ext_word[15:0];
    assign p0_ext_byte = m2_p0_pa_q[0] ? p0_ext_half[15:8]   : p0_ext_half[7:0];
    assign p0_sign_bit = (!m2_p0_mem_unsigned_q) &&
                         (m2_p0_mem_size_q[1] ? p0_ext_word[31] :
                          m2_p0_mem_size_q[0] ? p0_ext_half[15] : p0_ext_byte[7]);

    generate
        if (P_XLEN == 64) begin : g_p0_ext_64
            assign m2_p0_ext_data[7:0]   = p0_ext_byte;
            assign m2_p0_ext_data[15:8]  = (m2_p0_mem_size_q[1:0] == 2'd0) ? {8{p0_sign_bit}}  : p0_ext_half[15:8];
            assign m2_p0_ext_data[31:16] = m2_p0_mem_size_q[1]             ? p0_ext_word[31:16] : {16{p0_sign_bit}};
            assign m2_p0_ext_data[63:32] = (m2_p0_mem_size_q[1:0] == 2'd3) ? m2_p0_raw_dw[63:32] : {32{p0_sign_bit}};
        end
        else begin : g_p0_ext_32
            assign m2_p0_ext_data[7:0]   = p0_ext_byte;
            assign m2_p0_ext_data[15:8]  = (m2_p0_mem_size_q[1:0] == 2'd0) ? {8{p0_sign_bit}}  : p0_ext_half[15:8];
            assign m2_p0_ext_data[31:16] = m2_p0_mem_size_q[1]             ? p0_ext_word[31:16] : {16{p0_sign_bit}};
        end
    endgenerate

    // 1-cycle pipeline register between MEM2 miss detection and u_mshr allocation
    logic               miss_pipe_valid_q;
    logic [P_PA_W-1:0]  miss_pipe_pa_q;
    logic [P_TAG_W-1:0] miss_pipe_tag_q;
    logic [4:0]         miss_pipe_rd_q;
    logic               miss_pipe_rd_we_q;
    logic [2:0]         miss_pipe_mem_size_q;
    logic               miss_pipe_mem_unsigned_q;

    logic m2_p0_not_killed;
    logic m2_p0_active;
    logic m2_p0_fault;
    logic m2_p0_tlb_miss;
    logic m2_p0_ld_ok;
    logic m2_p0_ld_fwd_hit;
    logic m2_p0_ld_cache_hit;
    logic m2_p0_ld_hit;
    logic m2_p0_ld_mmio_req;
    logic m2_p0_ld_miss_req;
    logic m2_p0_st_done;
    logic m2_p0_replay;
    logic m2_p0_wb_fire;
    logic m2_p0_ld_ok_nokill;
    logic m2_p0_wakeup_fire;

    assign m2_p0_not_killed   = !(i_kill_valid && i_kill_tag_mask[m2_p0_tag_q]);
    assign m2_p0_active       = m2_p0_valid_q && (!i_flush) && m2_p0_not_killed;
    assign m2_p0_fault        = m2_p0_active && m2_p0_tlb_hit_q && m2_p0_tlb_fault_q;
    assign m2_p0_tlb_miss     = m2_p0_active && (!m2_p0_tlb_hit_q);
    assign m2_p0_ld_ok        = m2_p0_ld_ok_q && (!i_flush) && m2_p0_not_killed;

    assign m2_p0_ld_fwd_hit   = m2_p0_ld_ok && sbuf_o_ld0_fwd_valid && (!dcache_o_ld0_s2_is_mmio);
    assign m2_p0_ld_cache_hit = m2_p0_ld_ok && (!sbuf_o_ld0_fwd_valid) && dcache_o_ld0_s2_hit;
    assign m2_p0_ld_hit       = m2_p0_ld_fwd_hit || m2_p0_ld_cache_hit;

    assign m2_p0_ld_mmio_req  = m2_p0_ld_ok && dcache_o_ld0_s2_is_mmio && sbuf_o_empty;
    assign m2_p0_ld_miss_req  = m2_p0_ld_ok && (!sbuf_o_ld0_fwd_valid) && (!sbuf_o_ld0_partial_replay) && dcache_o_ld0_s2_miss;

    assign m2_p0_st_done      = m2_p0_active && m2_p0_is_store_q && m2_p0_tlb_hit_q && (!m2_p0_tlb_fault_q) && m2_p0_st_alloc_ok_q;

    assign m2_p0_replay =
        m2_p0_tlb_miss ||
        (m2_p0_ld_ok && sbuf_o_ld0_partial_replay && (!dcache_o_ld0_s2_hit)) ||
        (m2_p0_ld_ok && (!sbuf_o_ld0_fwd_valid) && dcache_o_ld0_s2_bank_conflict) ||
        (m2_p0_ld_ok && dcache_o_ld0_s2_is_mmio && ((!sbuf_o_empty) || (!dcache_o_mmio_ld_ready))) ||
        (m2_p0_ld_miss_req && (mshr_o_mshr_full || (miss_pipe_valid_q && mshr_o_mshr_busy))) ||
        (m2_p0_active && m2_p0_is_store_q && m2_p0_tlb_hit_q && (!m2_p0_tlb_fault_q) && (!m2_p0_st_alloc_ok_q));

    assign m2_p0_wb_fire     = m2_p0_fault || m2_p0_ld_hit || m2_p0_st_done;
    assign m2_p0_ld_ok_nokill = m2_p0_ld_ok_q && (!i_flush);
    assign m2_p0_wakeup_fire  = m2_p0_ld_ok_nokill && m2_p0_rd_we_q
                             && ((sbuf_o_ld0_fwd_valid && (!dcache_o_ld0_s2_is_mmio))
                                 || ((!sbuf_o_ld0_fwd_valid) && dcache_o_ld0_s2_hit));

    // -------------------------------------------------------------------------
    // Port 1 Pipeline & Arbitration (Optional: gated off when P_NUM_MEM == 1)
    // -------------------------------------------------------------------------
    logic               p1_st_replay_pend;
    logic               p1_m1_is_store_raw;
    logic               miss_pipe_enq;
    logic [P_PA_W-1:0]  miss_mux_pa;
    logic [P_TAG_W-1:0] miss_mux_tag;
    logic [4:0]         miss_mux_rd;
    logic               miss_mux_rd_we;
    logic [2:0]         miss_mux_mem_size;
    logic               miss_mux_mem_unsigned;

    generate
        if (P_NUM_MEM > 1) begin : g_p1
            logic [7:0]         m1_p1_mask;
            logic [p_bus_w-1:0] m1_p1_st_aligned;

            if (P_XLEN == 64) begin : g_st_align_p1_64
                always_comb begin
                    m1_p1_mask       = 8'hFF;
                    m1_p1_st_aligned = i_m1_p1_st_data;

                    case (i_m1_p1_mem_size[1:0])
                        2'd0: begin
                            m1_p1_mask       = 8'b0000_0001 << i_m1_p1_va[2:0];
                            m1_p1_st_aligned = {8{i_m1_p1_st_data[7:0]}};
                        end
                        2'd1: begin
                            m1_p1_mask       = 8'b0000_0011 << {i_m1_p1_va[2:1], 1'b0};
                            m1_p1_st_aligned = {4{i_m1_p1_st_data[15:0]}};
                        end
                        2'd2: begin
                            m1_p1_mask       = 8'b0000_1111 << {i_m1_p1_va[2], 2'b00};
                            m1_p1_st_aligned = {2{i_m1_p1_st_data[31:0]}};
                        end
                        2'd3: begin
                            m1_p1_mask       = 8'hFF;
                            m1_p1_st_aligned = i_m1_p1_st_data;
                        end
                    endcase
                end
            end
            else begin : g_st_align_p1_32
                always_comb begin
                    m1_p1_mask       = 8'b0000_1111 << {i_m1_p1_va[2], 2'b00};
                    m1_p1_st_aligned = {2{i_m1_p1_st_data[31:0]}};

                    case (i_m1_p1_mem_size[1:0])
                        2'd0: begin
                            m1_p1_mask       = 8'b0000_0001 << i_m1_p1_va[2:0];
                            m1_p1_st_aligned = {8{i_m1_p1_st_data[7:0]}};
                        end
                        2'd1: begin
                            m1_p1_mask       = 8'b0000_0011 << {i_m1_p1_va[2:1], 1'b0};
                            m1_p1_st_aligned = {4{i_m1_p1_st_data[15:0]}};
                        end
                        2'd2: begin
                            m1_p1_mask       = 8'b0000_1111 << {i_m1_p1_va[2], 2'b00};
                            m1_p1_st_aligned = {2{i_m1_p1_st_data[31:0]}};
                        end
                        2'd3: begin
                            m1_p1_mask       = 8'b0000_1111 << {i_m1_p1_va[2], 2'b00};
                            m1_p1_st_aligned = {2{i_m1_p1_st_data[31:0]}};
                        end
                    endcase
                end
            end

            assign o_dtlb1_valid      = i_m1_p1_valid && (i_m1_p1_is_load || i_m1_p1_is_store);
            assign o_dtlb1_va         = i_m1_p1_va;
            assign o_dtlb1_is_store   = i_m1_p1_is_store;
            assign p1_m1_is_store_raw = i_m1_p1_valid && i_m1_p1_is_store;

            logic m1_p1_is_mmio;
            logic m1_p1_v_nk;
            logic m1_p1_st_req;
            logic m1_p1_st_alloc_ok;
            logic [7:0] m1_st_ld_mask_and;
            logic       m1_same_cycle_dw_match;
            logic       m1_p1_same_cyc_ok;
            logic [7:0] m1_p1_same_cyc_mask_d;
            logic       m1_same_cycle_st_ld_hazard;
            logic       m1_p1_ld_ok_d;

            assign m1_p1_is_mmio     = (i_dtlb1_pa[P_PA_W-1:31] == {p_mmio_hi_w{1'b0}});
            assign m1_p1_v_nk        = i_m1_p1_valid && (!(i_kill_valid && i_kill_tag_mask[i_m1_p1_tag]));
            assign m1_p1_st_req      = m1_p1_v_nk && i_m1_p1_is_store && i_dtlb1_hit && (!i_dtlb1_fault) && (!i_flush);
            assign m1_p1_st_alloc_ok = m1_p1_st_req && (!m1_p0_is_st_raw) && sbuf_o_alloc_ready;

            assign m1_st_ld_mask_and      = m1_p0_mask & m1_p1_mask;
            assign m1_same_cycle_dw_match =
                m1_p0_st_req && i_m1_p1_valid && i_m1_p1_is_load && i_dtlb1_hit && (!i_dtlb1_fault) &&
                (i_dtlb0_pa[P_PA_W-1:3] == i_dtlb1_pa[P_PA_W-1:3]);
            assign m1_p1_same_cyc_ok      =
                m1_same_cycle_dw_match && m1_p0_st_alloc_ok && (!m1_p0_is_mmio) && (|m1_st_ld_mask_and);
            assign m1_p1_same_cyc_mask_d  = m1_p1_same_cyc_ok ? m1_st_ld_mask_and : 8'h00;

            assign m1_same_cycle_st_ld_hazard =
                (m1_same_cycle_dw_match && (|m1_st_ld_mask_and) && (!m1_p1_same_cyc_ok)) ||
                (m1_p0_v_nk && i_m1_p0_is_store && (!i_dtlb0_hit) && i_m1_p1_valid && i_m1_p1_is_load && i_dtlb1_hit && (!i_dtlb1_fault));

            assign m1_p1_ld_ok_d = m1_p1_v_nk && i_m1_p1_is_load && i_dtlb1_hit && (!i_dtlb1_fault) && (!m1_same_cycle_st_ld_hazard);

            // Store Buffer alloc mux (P0 > P1)
            assign sbuf_i_alloc_valid     = m1_p0_st_req || (m1_p1_st_req && (!m1_p0_is_st_raw));
            assign sbuf_i_alloc_pa        = m1_p0_st_req ? i_dtlb0_pa       : i_dtlb1_pa;
            assign sbuf_i_alloc_data      = m1_p0_st_req ? m1_p0_st_aligned : m1_p1_st_aligned;
            assign sbuf_i_alloc_mask      = m1_p0_st_req ? m1_p0_mask       : m1_p1_mask;
            assign sbuf_i_alloc_commit_id = m1_p0_st_req ? i_m1_p0_tag      : i_m1_p1_tag;
            assign sbuf_i_alloc_is_mmio   = m1_p0_st_req ? m1_p0_is_mmio    : m1_p1_is_mmio;

            assign sbuf_i_ld1_valid       = i_m1_p1_valid && i_m1_p1_is_load && i_dtlb1_hit && (!i_dtlb1_fault);
            assign sbuf_i_ld1_pa          = i_dtlb1_pa;
            assign sbuf_i_ld1_mask        = m1_p1_mask;
            assign sbuf_i_ld1_commit_id   = i_m1_p1_tag;

            assign dcache_i_ld1_valid     = i_m1_p1_valid && i_m1_p1_is_load;
            assign dcache_i_ld1_va_idx    = i_m1_p1_va[11:3];
            assign dcache_i_ld1_pa        = i_dtlb1_pa;

            // MEM1 -> MEM2 Pipeline Registers (Port 1)
            logic               m2_p1_valid_q;
            logic               m2_p1_is_load_q;
            logic               m2_p1_is_store_q;
            logic [P_PA_W-1:0]  m2_p1_pa_q;
            logic [P_XLEN-1:0]  m2_p1_va_q;
            logic [2:0]         m2_p1_mem_size_q;
            logic               m2_p1_mem_unsigned_q;
            logic [4:0]         m2_p1_rd_q;
            logic               m2_p1_rd_we_q;
            logic [P_TAG_W-1:0] m2_p1_tag_q;
            logic               m2_p1_tlb_hit_q;
            logic               m2_p1_tlb_fault_q;
            logic [3:0]         m2_p1_exc_cause_q;
            logic               m2_p1_st_alloc_ok_q;
            logic               m2_p1_st_ld_hazard_q;
            logic [7:0]         m2_p1_mask_q;
            logic [7:0]         m2_p1_same_cyc_fwd_q;
            logic [p_bus_w-1:0] m2_p1_same_cyc_fwd_data_q;
            logic               m2_p1_ld_ok_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    m2_p1_valid_q        <= 1'b0;
                    m2_p1_is_load_q      <= 1'b0;
                    m2_p1_is_store_q     <= 1'b0;
                    m2_p1_tlb_hit_q      <= 1'b0;
                    m2_p1_tlb_fault_q    <= 1'b0;
                    m2_p1_st_alloc_ok_q  <= 1'b0;
                    m2_p1_st_ld_hazard_q <= 1'b0;
                    m2_p1_same_cyc_fwd_q <= 8'b0;
                    m2_p1_ld_ok_q        <= 1'b0;
                end
                else if (i_flush) begin
                    m2_p1_valid_q        <= 1'b0;
                    m2_p1_st_ld_hazard_q <= 1'b0;
                    m2_p1_same_cyc_fwd_q <= 8'b0;
                    m2_p1_ld_ok_q        <= 1'b0;
                end
                else begin
                    m2_p1_valid_q        <= m1_p1_v_nk;
                    m2_p1_is_load_q      <= i_m1_p1_is_load;
                    m2_p1_is_store_q     <= i_m1_p1_is_store;
                    m2_p1_tlb_hit_q      <= i_dtlb1_hit;
                    m2_p1_tlb_fault_q    <= i_dtlb1_fault;
                    m2_p1_st_alloc_ok_q  <= m1_p1_st_alloc_ok;
                    m2_p1_st_ld_hazard_q <= m1_same_cycle_st_ld_hazard;
                    m2_p1_same_cyc_fwd_q <= m1_p1_same_cyc_mask_d;
                    m2_p1_ld_ok_q        <= m1_p1_ld_ok_d;
                end
            end

            always_ff @(posedge clk) begin
                m2_p1_mask_q              <= m1_p1_mask;
                m2_p1_same_cyc_fwd_data_q <= m1_p0_st_aligned;
                m2_p1_pa_q                <= i_dtlb1_pa;
                m2_p1_va_q                <= i_m1_p1_va;
                m2_p1_mem_size_q          <= i_m1_p1_mem_size;
                m2_p1_mem_unsigned_q      <= i_m1_p1_mem_unsigned;
                m2_p1_rd_q                <= i_m1_p1_rd;
                m2_p1_rd_we_q             <= i_m1_p1_rd_we;
                m2_p1_tag_q               <= i_m1_p1_tag;
                m2_p1_exc_cause_q         <= i_dtlb1_exc_cause;
            end

            logic [p_bus_w-1:0] m2_p1_raw_dw;
            logic [P_XLEN-1:0]  m2_p1_ext_data;

            for (genvar g_rdw1 = 0; g_rdw1 < 8; g_rdw1 = g_rdw1 + 1) begin : g_p1_raw_dw
                assign m2_p1_raw_dw[g_rdw1*8 +: 8] =
                    m2_p1_same_cyc_fwd_q[g_rdw1] ? m2_p1_same_cyc_fwd_data_q[g_rdw1*8 +: 8] :
                    sbuf_o_ld1_fwd_mask[g_rdw1]  ? sbuf_o_ld1_fwd_data[g_rdw1*8 +: 8]       :
                                                   dcache_o_ld1_s2_data[g_rdw1*8 +: 8];
            end

            logic [31:0] p1_ext_word;
            logic [15:0] p1_ext_half;
            logic [7:0]  p1_ext_byte;
            logic        p1_sign_bit;

            assign p1_ext_word = m2_p1_pa_q[2] ? m2_p1_raw_dw[63:32] : m2_p1_raw_dw[31:0];
            assign p1_ext_half = m2_p1_pa_q[1] ? p1_ext_word[31:16]  : p1_ext_word[15:0];
            assign p1_ext_byte = m2_p1_pa_q[0] ? p1_ext_half[15:8]   : p1_ext_half[7:0];
            assign p1_sign_bit = (!m2_p1_mem_unsigned_q) &&
                                 (m2_p1_mem_size_q[1] ? p1_ext_word[31] :
                                  m2_p1_mem_size_q[0] ? p1_ext_half[15] : p1_ext_byte[7]);

            if (P_XLEN == 64) begin : g_p1_ext_64
                assign m2_p1_ext_data[7:0]   = p1_ext_byte;
                assign m2_p1_ext_data[15:8]  = (m2_p1_mem_size_q[1:0] == 2'd0) ? {8{p1_sign_bit}}  : p1_ext_half[15:8];
                assign m2_p1_ext_data[31:16] = m2_p1_mem_size_q[1]             ? p1_ext_word[31:16] : {16{p1_sign_bit}};
                assign m2_p1_ext_data[63:32] = (m2_p1_mem_size_q[1:0] == 2'd3) ? m2_p1_raw_dw[63:32] : {32{p1_sign_bit}};
            end
            else begin : g_p1_ext_32
                assign m2_p1_ext_data[7:0]   = p1_ext_byte;
                assign m2_p1_ext_data[15:8]  = (m2_p1_mem_size_q[1:0] == 2'd0) ? {8{p1_sign_bit}}  : p1_ext_half[15:8];
                assign m2_p1_ext_data[31:16] = m2_p1_mem_size_q[1]             ? p1_ext_word[31:16] : {16{p1_sign_bit}};
            end

            logic m2_p1_not_killed;
            logic m2_p1_active;
            logic m2_p1_fault;
            logic m2_p1_tlb_miss;
            logic m2_p1_ld_ok;
            logic [7:0] m2_p1_comb_fwd_mask;
            logic       m2_p1_any_fwd;
            logic       m2_p1_sbuf_partial;
            logic       unused_sbuf_ld1_flags;
            logic m2_p1_ld_fwd_hit;
            logic m2_p1_ld_cache_hit;
            logic m2_p1_ld_hit;
            logic m2_p1_ld_mmio_req;
            logic m2_p1_ld_miss_req;
            logic m2_p1_st_done;
            logic m2_p1_replay;
            logic m2_p1_wb_fire;
            logic m2_p1_ld_ok_nokill;
            logic m2_p1_wakeup_fire;

            assign unused_sbuf_ld1_flags = sbuf_o_ld1_fwd_valid ^ sbuf_o_ld1_partial_replay;
            assign m2_p1_not_killed      = !(i_kill_valid && i_kill_tag_mask[m2_p1_tag_q]);
            assign m2_p1_active          = m2_p1_valid_q && (!i_flush) && m2_p1_not_killed;
            assign m2_p1_fault           = m2_p1_active && m2_p1_tlb_hit_q && m2_p1_tlb_fault_q;
            assign m2_p1_tlb_miss        = m2_p1_active && (!m2_p1_tlb_hit_q);
            assign m2_p1_ld_ok           = m2_p1_ld_ok_q && (!i_flush) && m2_p1_not_killed;

            assign m2_p1_comb_fwd_mask   = m2_p1_same_cyc_fwd_q | sbuf_o_ld1_fwd_mask;
            assign m2_p1_any_fwd         = (|m2_p1_comb_fwd_mask) && (m2_p1_comb_fwd_mask == m2_p1_mask_q);
            assign m2_p1_sbuf_partial    = (|m2_p1_comb_fwd_mask) && (m2_p1_comb_fwd_mask != m2_p1_mask_q);

            assign m2_p1_ld_fwd_hit      = m2_p1_ld_ok && m2_p1_any_fwd && (!dcache_o_ld1_s2_is_mmio);
            assign m2_p1_ld_cache_hit    = m2_p1_ld_ok && (!m2_p1_any_fwd) && dcache_o_ld1_s2_hit;
            assign m2_p1_ld_hit          = m2_p1_ld_fwd_hit || m2_p1_ld_cache_hit;

            assign m2_p1_ld_mmio_req     = m2_p1_ld_ok && dcache_o_ld1_s2_is_mmio && sbuf_o_empty && (!m2_p0_ld_mmio_req);
            assign m2_p1_ld_miss_req     = m2_p1_ld_ok && (!m2_p1_any_fwd) && (!m2_p1_sbuf_partial) && dcache_o_ld1_s2_miss;
            assign m2_p1_st_done         = m2_p1_active && m2_p1_is_store_q && m2_p1_tlb_hit_q && (!m2_p1_tlb_fault_q) && m2_p1_st_alloc_ok_q;

            assign m2_p1_replay =
                m2_p1_tlb_miss ||
                (m2_p1_active && m2_p1_is_load_q && m2_p1_tlb_hit_q && (!m2_p1_tlb_fault_q) && m2_p1_st_ld_hazard_q) ||
                (m2_p1_ld_ok && m2_p1_sbuf_partial && (!dcache_o_ld1_s2_hit)) ||
                (m2_p1_ld_ok && (!m2_p1_any_fwd) && dcache_o_ld1_s2_bank_conflict) ||
                (m2_p1_ld_ok && dcache_o_ld1_s2_is_mmio && ((!sbuf_o_empty) || m2_p0_ld_mmio_req || (!dcache_o_mmio_ld_ready))) ||
                (m2_p1_ld_miss_req && (m2_p0_ld_miss_req || mshr_o_mshr_full || (miss_pipe_valid_q && mshr_o_mshr_busy))) ||
                (m2_p1_active && m2_p1_is_store_q && m2_p1_tlb_hit_q && (!m2_p1_tlb_fault_q) && (!m2_p1_st_alloc_ok_q));

            assign m2_p1_wb_fire      = m2_p1_fault || m2_p1_ld_hit || m2_p1_st_done;
            assign m2_p1_ld_ok_nokill = m2_p1_ld_ok_q && (!i_flush);
            assign m2_p1_wakeup_fire  = m2_p1_ld_ok_nokill && m2_p1_rd_we_q
                                     && ((m2_p1_any_fwd && (!dcache_o_ld1_s2_is_mmio))
                                         || ((!m2_p1_any_fwd) && dcache_o_ld1_s2_hit));

            // MSHR miss mux (P0 > P1)
            assign miss_pipe_enq         = (!i_flush) && (!mshr_o_mshr_full) && (!(miss_pipe_valid_q && mshr_o_mshr_busy))
                                        && (m2_p0_ld_miss_req || m2_p1_ld_miss_req);
            assign miss_mux_pa           = m2_p0_ld_miss_req ? m2_p0_pa_q           : m2_p1_pa_q;
            assign miss_mux_tag          = m2_p0_ld_miss_req ? m2_p0_tag_q          : m2_p1_tag_q;
            assign miss_mux_rd           = m2_p0_ld_miss_req ? m2_p0_rd_q           : m2_p1_rd_q;
            assign miss_mux_rd_we        = m2_p0_ld_miss_req ? m2_p0_rd_we_q        : m2_p1_rd_we_q;
            assign miss_mux_mem_size     = m2_p0_ld_miss_req ? m2_p0_mem_size_q     : m2_p1_mem_size_q;
            assign miss_mux_mem_unsigned = m2_p0_ld_miss_req ? m2_p0_mem_unsigned_q : m2_p1_mem_unsigned_q;

            // MMIO load dispatch mux (P0 > P1)
            assign dcache_i_mmio_ld_valid        = m2_p0_ld_mmio_req || m2_p1_ld_mmio_req;
            assign dcache_i_mmio_ld_pa           = m2_p0_ld_mmio_req ? m2_p0_pa_q           : m2_p1_pa_q;
            assign dcache_i_mmio_ld_mem_size     = m2_p0_ld_mmio_req ? m2_p0_mem_size_q     : m2_p1_mem_size_q;
            assign dcache_i_mmio_ld_mem_unsigned = m2_p0_ld_mmio_req ? m2_p0_mem_unsigned_q : m2_p1_mem_unsigned_q;
            assign dcache_i_mmio_ld_tag          = m2_p0_ld_mmio_req ? m2_p0_tag_q          : m2_p1_tag_q;
            assign dcache_i_mmio_ld_rd           = m2_p0_ld_mmio_req ? m2_p0_rd_q           : m2_p1_rd_q;
            assign dcache_i_mmio_ld_rd_we        = m2_p0_ld_mmio_req ? m2_p0_rd_we_q        : m2_p1_rd_we_q;

            logic               replay1_valid_q;
            logic [P_TAG_W-1:0] replay1_tag_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    replay1_valid_q <= 1'b0;
                end
                else if (i_flush) begin
                    replay1_valid_q <= 1'b0;
                end
                else begin
                    replay1_valid_q <= m2_p1_replay;
                end
            end

            always_ff @(posedge clk) begin
                replay1_tag_q <= m2_p1_tag_q;
            end

            assign o_wakeup1_valid       = m2_p1_wakeup_fire;
            assign o_wakeup1_tag         = m2_p1_tag_q;
            assign o_wakeup1_rd          = m2_p1_rd_q;
            assign o_wakeup1_data        = m2_p1_ext_data;

            assign o_wb1_valid           = m2_p1_wb_fire;
            assign o_wb1_tag             = m2_p1_tag_q;
            assign o_wb1_rd              = m2_p1_rd_q;
            assign o_wb1_rd_we           = m2_p1_ld_hit && m2_p1_rd_we_q;
            assign o_wb1_data            = m2_p1_ext_data;
            assign o_wb1_exc_valid       = m2_p1_fault;
            assign o_wb1_exc_cause       = m2_p1_exc_cause_q;
            assign o_wb1_tval            = m2_p1_va_q;
            assign o_replay1_valid       = replay1_valid_q;
            assign o_replay1_tag         = replay1_tag_q;

            assign o_early_wakeup1_valid =
                m2_p1_ld_ok && m2_p1_rd_we_q && (!dcache_o_ld1_s2_is_mmio) && (!dcache_o_ld1_s2_bank_conflict);
            assign o_early_wakeup1_tag   = m2_p1_tag_q;
            assign o_early_wakeup1_rd    = m2_p1_rd_q;

            assign p1_st_replay_pend     = m2_p1_valid_q && m2_p1_is_store_q && (!m2_p1_st_alloc_ok_q) && (!m2_p1_fault);
        end
        else begin : g_no_p1
            logic unused_p1_inputs;
            assign unused_p1_inputs = i_m1_p1_valid ^ i_m1_p1_is_load ^ i_m1_p1_is_store
                                    ^ (^i_m1_p1_va) ^ (^i_m1_p1_st_data) ^ (^i_m1_p1_mem_size)
                                    ^ i_m1_p1_mem_unsigned ^ (^i_m1_p1_rd) ^ i_m1_p1_rd_we ^ (^i_m1_p1_tag)
                                    ^ i_dtlb1_hit ^ (^i_dtlb1_pa) ^ i_dtlb1_fault ^ (^i_dtlb1_exc_cause)
                                    ^ m1_p0_is_st_raw
                                    ^ sbuf_o_ld1_fwd_valid ^ (^sbuf_o_ld1_fwd_mask) ^ (^sbuf_o_ld1_fwd_data)
                                    ^ sbuf_o_ld1_partial_replay
                                    ^ dcache_o_ld1_s2_hit ^ dcache_o_ld1_s2_miss
                                    ^ dcache_o_ld1_s2_bank_conflict ^ dcache_o_ld1_s2_is_mmio
                                    ^ (^dcache_o_ld1_s2_data);

            assign o_dtlb1_valid      = 1'b0;
            assign o_dtlb1_va         = '0;
            assign o_dtlb1_is_store   = 1'b0;
            assign p1_m1_is_store_raw = 1'b0;

            // Direct Port 0 Store Buffer alloc (zero muxes!)
            assign sbuf_i_alloc_valid     = m1_p0_st_req;
            assign sbuf_i_alloc_pa        = i_dtlb0_pa;
            assign sbuf_i_alloc_data      = m1_p0_st_aligned;
            assign sbuf_i_alloc_mask      = m1_p0_mask;
            assign sbuf_i_alloc_commit_id = i_m1_p0_tag;
            assign sbuf_i_alloc_is_mmio   = m1_p0_is_mmio;

            assign sbuf_i_ld1_valid       = 1'b0;
            assign sbuf_i_ld1_pa          = '0;
            assign sbuf_i_ld1_mask        = 8'h00;
            assign sbuf_i_ld1_commit_id   = '0;

            assign dcache_i_ld1_valid     = 1'b0;
            assign dcache_i_ld1_va_idx    = '0;
            assign dcache_i_ld1_pa        = '0;

            // Direct Port 0 MSHR miss (zero muxes!)
            assign miss_pipe_enq          = (!i_flush) && (!mshr_o_mshr_full) && (!(miss_pipe_valid_q && mshr_o_mshr_busy))
                                         && m2_p0_ld_miss_req;
            assign miss_mux_pa            = m2_p0_pa_q;
            assign miss_mux_tag           = m2_p0_tag_q;
            assign miss_mux_rd            = m2_p0_rd_q;
            assign miss_mux_rd_we         = m2_p0_rd_we_q;
            assign miss_mux_mem_size      = m2_p0_mem_size_q;
            assign miss_mux_mem_unsigned  = m2_p0_mem_unsigned_q;

            // Direct Port 0 MMIO load dispatch (zero muxes!)
            assign dcache_i_mmio_ld_valid        = m2_p0_ld_mmio_req;
            assign dcache_i_mmio_ld_pa           = m2_p0_pa_q;
            assign dcache_i_mmio_ld_mem_size     = m2_p0_mem_size_q;
            assign dcache_i_mmio_ld_mem_unsigned = m2_p0_mem_unsigned_q;
            assign dcache_i_mmio_ld_tag          = m2_p0_tag_q;
            assign dcache_i_mmio_ld_rd           = m2_p0_rd_q;
            assign dcache_i_mmio_ld_rd_we        = m2_p0_rd_we_q;

            assign o_wakeup1_valid       = 1'b0;
            assign o_wakeup1_tag         = '0;
            assign o_wakeup1_rd          = '0;
            assign o_wakeup1_data        = '0;

            assign o_wb1_valid           = 1'b0;
            assign o_wb1_tag             = '0;
            assign o_wb1_rd              = '0;
            assign o_wb1_rd_we           = 1'b0;
            assign o_wb1_data            = '0;
            assign o_wb1_exc_valid       = 1'b0;
            assign o_wb1_exc_cause       = '0;
            assign o_wb1_tval            = '0;
            assign o_replay1_valid       = 1'b0;
            assign o_replay1_tag         = '0;

            assign o_early_wakeup1_valid = 1'b0;
            assign o_early_wakeup1_tag   = '0;
            assign o_early_wakeup1_rd    = '0;

            assign p1_st_replay_pend     = 1'b0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Async Return Sub-Word Extraction (Shared MSHR / MMIO Load Return)
    // -------------------------------------------------------------------------
    logic               async_src_valid;
    logic [p_bus_w-1:0] async_src_data;
    logic [P_TAG_W-1:0] async_src_tag;
    logic [4:0]         async_src_rd;
    logic               async_src_rd_we;
    logic [2:0]         async_src_byte_offset;
    logic [2:0]         async_src_mem_size;
    logic               async_src_mem_unsigned;
    logic               async_src_err;

    assign async_src_valid        = mshr_o_wakeup_valid || dcache_o_mmio_ld_resp_valid;
    assign async_src_data         = '0;
    assign async_src_tag          = mshr_o_wakeup_valid ? mshr_o_wakeup_tag          : dcache_o_mmio_ld_resp_tag;
    assign async_src_rd           = mshr_o_wakeup_valid ? mshr_o_wakeup_rd           : dcache_o_mmio_ld_resp_rd;
    assign async_src_rd_we        = mshr_o_wakeup_valid ? mshr_o_wakeup_rd_we        : dcache_o_mmio_ld_resp_rd_we;
    assign async_src_byte_offset  = mshr_o_wakeup_valid ? mshr_o_wakeup_byte_offset  : dcache_o_mmio_ld_resp_byte_offset;
    assign async_src_mem_size     = mshr_o_wakeup_valid ? mshr_o_wakeup_mem_size     : dcache_o_mmio_ld_resp_mem_size;
    assign async_src_mem_unsigned = mshr_o_wakeup_valid ? mshr_o_wakeup_mem_unsigned : dcache_o_mmio_ld_resp_mem_unsigned;
    assign async_src_err          = mshr_o_wakeup_valid ? mshr_o_wakeup_err          : dcache_o_mmio_ld_resp_err;

    logic unused_async_mem_size_hi;
    assign unused_async_mem_size_hi = async_src_mem_size[2] ^ (^async_src_data);

    logic [31:0]       async_ext_word;
    logic [15:0]       async_ext_half;
    logic [7:0]        async_ext_byte;
    logic              async_sign_bit;
    logic              async_is_dw;
    logic [P_XLEN-1:0] async_ext_data;

    // Fuse MSHR/MMIO select + word-lane select into 1 LUT6/bit (saves 64 LUTs)
    always_comb begin
        case ({mshr_o_wakeup_valid, async_src_byte_offset[2]})
            2'b11:   async_ext_word = mshr_o_wakeup_data[63:32];
            2'b10:   async_ext_word = mshr_o_wakeup_data[31:0];
            2'b01:   async_ext_word = dcache_o_mmio_ld_resp_data[63:32];
            default: async_ext_word = dcache_o_mmio_ld_resp_data[31:0];
        endcase
    end
    assign async_ext_half = async_src_byte_offset[1] ? async_ext_word[31:16] : async_ext_word[15:0];
    assign async_ext_byte = async_src_byte_offset[0] ? async_ext_half[15:8]  : async_ext_half[7:0];
    assign async_sign_bit = (!async_src_mem_unsigned) &&
                            (async_src_mem_size[1] ? async_ext_word[31] :
                             async_src_mem_size[0] ? async_ext_half[15] : async_ext_byte[7]);
    assign async_is_dw    = (async_src_mem_size[1:0] == 2'd3);

    generate
        if (P_XLEN == 64) begin : g_async_ext_64
            assign async_ext_data[7:0]   = async_ext_byte;
            assign async_ext_data[15:8]  = (async_src_mem_size[1:0] == 2'd0) ? {8{async_sign_bit}}  : async_ext_half[15:8];
            assign async_ext_data[31:16] = async_src_mem_size[1]             ? async_ext_word[31:16] : {16{async_sign_bit}};
            assign async_ext_data[63:32] = async_is_dw
                ? (mshr_o_wakeup_valid ? mshr_o_wakeup_data[63:32] : dcache_o_mmio_ld_resp_data[63:32])
                : {32{async_sign_bit}};
        end
        else begin : g_async_ext_32
            assign async_ext_data[7:0]   = async_ext_byte;
            assign async_ext_data[15:8]  = (async_src_mem_size[1:0] == 2'd0) ? {8{async_sign_bit}}  : async_ext_half[15:8];
            assign async_ext_data[31:16] = async_src_mem_size[1]             ? async_ext_word[31:16] : {16{async_sign_bit}};
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Registered MEM2 Replay0 & Async Output Registers
    // -------------------------------------------------------------------------
    logic               replay0_valid_q;
    logic [P_TAG_W-1:0] replay0_tag_q;

    logic               async_wakeup_valid_q;
    logic               async_wb_valid_q;
    logic [P_TAG_W-1:0] async_tag_q;
    logic [4:0]         async_rd_q;
    logic               async_wb_rd_we_q;
    logic [P_XLEN-1:0]  async_data_q;
    logic               async_wb_exc_valid_q;
    logic [3:0]         async_wb_exc_cause_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            replay0_valid_q      <= 1'b0;
            async_wakeup_valid_q <= 1'b0;
            async_wb_valid_q     <= 1'b0;
        end
        else if (i_flush) begin
            replay0_valid_q      <= 1'b0;
            async_wakeup_valid_q <= 1'b0;
            async_wb_valid_q     <= 1'b0;
        end
        else begin
            replay0_valid_q      <= m2_p0_replay;
            async_wakeup_valid_q <= async_src_valid && (!(i_kill_valid && i_kill_tag_mask[async_src_tag])) && async_src_rd_we && (!async_src_err);
            async_wb_valid_q     <= async_src_valid && (!(i_kill_valid && i_kill_tag_mask[async_src_tag]));
        end
    end

    always_ff @(posedge clk) begin
        replay0_tag_q        <= m2_p0_tag_q;
        async_tag_q          <= async_src_tag;
        async_rd_q           <= async_src_rd;
        async_data_q         <= async_ext_data;
        async_wb_rd_we_q     <= async_src_rd_we && (!async_src_err);
        async_wb_exc_valid_q <= async_src_err;
        async_wb_exc_cause_q <= p_exc_load_access_fault;
    end

    // -------------------------------------------------------------------------
    // 1-Cycle Pipeline Registers: MSHR Miss & Refill
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            miss_pipe_valid_q <= 1'b0;
        end
        else begin
            miss_pipe_valid_q <= miss_pipe_enq;
        end
    end

    always_ff @(posedge clk) begin
        miss_pipe_pa_q           <= miss_mux_pa;
        miss_pipe_tag_q          <= miss_mux_tag;
        miss_pipe_rd_q           <= miss_mux_rd;
        miss_pipe_rd_we_q        <= miss_mux_rd_we;
        miss_pipe_mem_size_q     <= miss_mux_mem_size;
        miss_pipe_mem_unsigned_q <= miss_mux_mem_unsigned;
    end

    logic               refill_pipe_valid_q;
    logic [P_PA_W-1:0]  refill_pipe_pa_q;
    logic [2:0]         refill_pipe_beat_q;
    logic [p_bus_w-1:0] refill_pipe_data_q;
    logic               refill_pipe_last_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            refill_pipe_valid_q <= 1'b0;
        end
        else if (i_invalidate_all) begin
            refill_pipe_valid_q <= 1'b0;
        end
        else begin
            refill_pipe_valid_q <= mshr_o_refill_valid;
        end
    end

    always_ff @(posedge clk) begin
        refill_pipe_pa_q   <= mshr_o_refill_pa;
        refill_pipe_beat_q <= mshr_o_refill_beat;
        refill_pipe_data_q <= mshr_o_refill_data;
        refill_pipe_last_q <= mshr_o_refill_last;
    end

    // -------------------------------------------------------------------------
    // Explicit Hierarchy-Boundary Connectivity (assigns)
    // -------------------------------------------------------------------------
    assign sbuf_i_flush          = i_flush;
    assign sbuf_i_ld0_valid      = i_m1_p0_valid && i_m1_p0_is_load && i_dtlb0_hit && (!i_dtlb0_fault);
    assign sbuf_i_ld0_pa         = i_dtlb0_pa;
    assign sbuf_i_ld0_mask       = m1_p0_mask;

    assign sbuf_i_commit0_valid  = i_commit0_valid;
    assign sbuf_i_commit0_id     = i_commit0_id;
    assign sbuf_i_commit1_valid  = i_commit1_valid;
    assign sbuf_i_commit1_id     = i_commit1_id;
    assign sbuf_i_commit2_valid  = i_commit2_valid;
    assign sbuf_i_commit2_id     = i_commit2_id;

    logic unused_mshr_miss_ready;
    assign unused_mshr_miss_ready   = mshr_o_miss_ready;

    assign sbuf_i_drain_ready       = dcache_o_st_ready && (!(mshr_o_mshr_busy || refill_pipe_valid_q || miss_pipe_valid_q));

    assign mshr_i_flush             = i_flush;
    assign mshr_i_kill_valid        = i_kill_valid;
    assign mshr_i_kill_tag_mask     = i_kill_tag_mask;
    assign mshr_i_pf_allow          = sbuf_o_empty && dcache_o_st_ready && (!(i_m1_p0_valid && i_m1_p0_is_store)) && (!p1_m1_is_store_raw);
    assign mshr_i_miss_valid        = miss_pipe_valid_q;
    assign mshr_i_miss_pa           = miss_pipe_pa_q;
    assign mshr_i_miss_tag          = miss_pipe_tag_q;
    assign mshr_i_miss_rd           = miss_pipe_rd_q;
    assign mshr_i_miss_rd_we        = miss_pipe_rd_we_q;
    assign mshr_i_miss_mem_size     = miss_pipe_mem_size_q;
    assign mshr_i_miss_mem_unsigned = miss_pipe_mem_unsigned_q;

    assign mshr_i_refill_ready      = dcache_o_refill_ready;

    assign o_mshr_axi_arvalid       = mshr_o_axi_arvalid && dcache_o_st_ready;
    assign mshr_i_axi_arready       = i_mshr_axi_arready && dcache_o_st_ready;
    assign o_mshr_axi_arid          = mshr_o_axi_arid;
    assign o_mshr_axi_araddr        = mshr_o_axi_araddr;
    assign o_mshr_axi_arlen         = mshr_o_axi_arlen;
    assign o_mshr_axi_arsize        = mshr_o_axi_arsize;
    assign o_mshr_axi_arburst       = mshr_o_axi_arburst;

    assign mshr_i_axi_rvalid        = i_mshr_axi_rvalid;
    assign o_mshr_axi_rready        = mshr_o_axi_rready;
    assign mshr_i_axi_rid           = i_mshr_axi_rid;
    assign mshr_i_axi_rdata         = i_mshr_axi_rdata;
    assign mshr_i_axi_rresp         = i_mshr_axi_rresp;
    assign mshr_i_axi_rlast         = i_mshr_axi_rlast;

    // L1D Cache boundary
    assign dcache_i_flush           = i_flush;
    assign dcache_i_invalidate_all  = i_invalidate_all;

    assign dcache_i_ld0_valid       = i_m1_p0_valid && i_m1_p0_is_load;
    assign dcache_i_ld0_va_idx      = i_m1_p0_va[11:3];
    assign dcache_i_ld0_pa          = i_dtlb0_pa;

    assign dcache_i_st_valid        = sbuf_o_drain_valid && (!(mshr_o_mshr_busy || refill_pipe_valid_q || miss_pipe_valid_q));
    assign dcache_i_st_pa           = sbuf_o_drain_pa;
    assign o_snoop_st_valid         = dcache_i_st_valid && dcache_o_st_ready;
    assign o_snoop_st_paddr         = sbuf_o_drain_pa;
    assign dcache_i_st_data         = sbuf_o_drain_data;
    assign dcache_i_st_mask         = sbuf_o_drain_mask;
    assign dcache_i_st_is_mmio      = sbuf_o_drain_is_mmio;

    assign dcache_i_refill_valid    = refill_pipe_valid_q;
    assign dcache_i_refill_pa       = refill_pipe_pa_q;
    assign dcache_i_refill_beat     = refill_pipe_beat_q;
    assign dcache_i_refill_data     = refill_pipe_data_q;
    assign dcache_i_refill_last     = refill_pipe_last_q;

    assign o_mmio_axi_arvalid       = dcache_o_mmio_axi_arvalid;
    assign dcache_i_mmio_axi_arready = i_mmio_axi_arready;
    assign o_mmio_axi_arid          = dcache_o_mmio_axi_arid;
    assign o_mmio_axi_araddr        = dcache_o_mmio_axi_araddr;
    assign o_mmio_axi_arlen         = dcache_o_mmio_axi_arlen;
    assign o_mmio_axi_arsize        = dcache_o_mmio_axi_arsize;
    assign o_mmio_axi_arburst       = dcache_o_mmio_axi_arburst;

    assign dcache_i_mmio_axi_rvalid = i_mmio_axi_rvalid;
    assign o_mmio_axi_rready        = dcache_o_mmio_axi_rready;
    assign dcache_i_mmio_axi_rid    = i_mmio_axi_rid;
    assign dcache_i_mmio_axi_rdata  = i_mmio_axi_rdata;
    assign dcache_i_mmio_axi_rresp  = i_mmio_axi_rresp;
    assign dcache_i_mmio_axi_rlast  = i_mmio_axi_rlast;

    assign o_axi_awvalid            = dcache_o_axi_awvalid;
    assign dcache_i_axi_awready     = i_axi_awready;
    assign o_axi_awid               = dcache_o_axi_awid;
    assign o_axi_awaddr             = dcache_o_axi_awaddr;
    assign o_axi_awlen              = dcache_o_axi_awlen;
    assign o_axi_awsize             = dcache_o_axi_awsize;
    assign o_axi_awburst            = dcache_o_axi_awburst;

    assign o_axi_wvalid             = dcache_o_axi_wvalid;
    assign dcache_i_axi_wready      = i_axi_wready;
    assign o_axi_wdata              = dcache_o_axi_wdata;
    assign o_axi_wstrb              = dcache_o_axi_wstrb;
    assign o_axi_wlast              = dcache_o_axi_wlast;

    assign dcache_i_axi_bvalid      = i_axi_bvalid;
    assign o_axi_bready             = dcache_o_axi_bready;
    assign dcache_i_axi_bid         = i_axi_bid;
    assign dcache_i_axi_bresp       = i_axi_bresp;

    // Top-level outputs (Port 0, Async, Status)
    assign o_wakeup0_valid       = m2_p0_wakeup_fire;
    assign o_wakeup0_tag         = m2_p0_tag_q;
    assign o_wakeup0_rd          = m2_p0_rd_q;
    assign o_wakeup0_data        = m2_p0_ext_data;

    assign o_wb0_valid           = m2_p0_wb_fire;
    assign o_wb0_tag             = m2_p0_tag_q;
    assign o_wb0_rd              = m2_p0_rd_q;
    assign o_wb0_rd_we           = m2_p0_ld_hit && m2_p0_rd_we_q;
    assign o_wb0_data            = m2_p0_ext_data;
    assign o_wb0_exc_valid       = m2_p0_fault;
    assign o_wb0_exc_cause       = m2_p0_exc_cause_q;
    assign o_wb0_tval            = m2_p0_va_q;
    assign o_replay0_valid       = replay0_valid_q;
    assign o_replay0_tag         = replay0_tag_q;

    assign o_async_wakeup_valid  = async_wakeup_valid_q;
    assign o_async_wakeup_tag    = async_tag_q;
    assign o_async_wakeup_rd     = async_rd_q;
    assign o_async_wakeup_data   = async_data_q;

    assign o_async_wb_valid      = async_wb_valid_q;
    assign o_async_wb_tag        = async_tag_q;
    assign o_async_wb_rd         = async_rd_q;
    assign o_async_wb_rd_we      = async_wb_rd_we_q;
    assign o_async_wb_data       = async_data_q;
    assign o_async_wb_exc_valid  = async_wb_exc_valid_q;
    assign o_async_wb_exc_cause  = async_wb_exc_cause_q;

    assign o_sbuf_full           = sbuf_o_full;
    assign o_sbuf_empty          = sbuf_o_empty;
    assign o_st_replay_pend      = (m2_p0_valid_q && m2_p0_is_store_q && (!m2_p0_st_alloc_ok_q) && (!m2_p0_fault))
                                || p1_st_replay_pend;
    assign o_mshr_full           = mshr_o_mshr_full;
    assign o_mshr_busy           = mshr_o_mshr_busy || refill_pipe_valid_q || miss_pipe_valid_q;
    assign o_mmio_busy           = dcache_o_mmio_busy;

    assign o_early_wakeup0_valid =
        m2_p0_ld_ok && m2_p0_rd_we_q && (!dcache_o_ld0_s2_is_mmio) && (!dcache_o_ld0_s2_bank_conflict);
    assign o_early_wakeup0_tag   = m2_p0_tag_q;
    assign o_early_wakeup0_rd    = m2_p0_rd_q;

    // -------------------------------------------------------------------------
    // Submodule Instances
    // -------------------------------------------------------------------------
    p8_store_buffer #(
        .P_SBUF_DEPTH     (P_SBUF_DEPTH),
        .P_NUM_LOAD_PORTS (P_NUM_MEM),
        .P_PA_W           (P_PA_W),
        .P_XLEN           (P_XLEN),
        .P_TAG_W          (P_TAG_W),
        .P_ROB_DEPTH      (P_ROB_DEPTH)
    ) u_store_buffer (
        .clk                  (clk),
        .rst_n                (rst_n),
        .i_flush              (sbuf_i_flush),

        .i_alloc_valid        (sbuf_i_alloc_valid),
        .o_alloc_ready        (sbuf_o_alloc_ready),
        .i_alloc_pa           (sbuf_i_alloc_pa),
        .i_alloc_data         (sbuf_i_alloc_data),
        .i_alloc_mask         (sbuf_i_alloc_mask),
        .i_alloc_commit_id    (sbuf_i_alloc_commit_id),
        .i_alloc_is_mmio      (sbuf_i_alloc_is_mmio),

        .i_rob_head_id        (i_rob_head_id),

        .i_ld0_valid          (sbuf_i_ld0_valid),
        .i_ld0_pa             (sbuf_i_ld0_pa),
        .i_ld0_mask           (sbuf_i_ld0_mask),
        .i_ld0_commit_id      (i_m1_p0_tag),
        .o_ld0_fwd_valid      (sbuf_o_ld0_fwd_valid),
        .o_ld0_fwd_mask       (sbuf_o_ld0_fwd_mask),
        .o_ld0_fwd_data       (sbuf_o_ld0_fwd_data),
        .o_ld0_partial_replay (sbuf_o_ld0_partial_replay),

        .i_ld1_valid          (sbuf_i_ld1_valid),
        .i_ld1_pa             (sbuf_i_ld1_pa),
        .i_ld1_mask           (sbuf_i_ld1_mask),
        .i_ld1_commit_id      (sbuf_i_ld1_commit_id),
        .o_ld1_fwd_valid      (sbuf_o_ld1_fwd_valid),
        .o_ld1_fwd_mask       (sbuf_o_ld1_fwd_mask),
        .o_ld1_fwd_data       (sbuf_o_ld1_fwd_data),
        .o_ld1_partial_replay (sbuf_o_ld1_partial_replay),

        .i_commit0_valid      (sbuf_i_commit0_valid),
        .i_commit0_id         (sbuf_i_commit0_id),
        .i_commit1_valid      (sbuf_i_commit1_valid),
        .i_commit1_id         (sbuf_i_commit1_id),
        .i_commit2_valid      (sbuf_i_commit2_valid),
        .i_commit2_id         (sbuf_i_commit2_id),

        .o_drain_valid        (sbuf_o_drain_valid),
        .i_drain_ready        (sbuf_i_drain_ready),
        .o_drain_pa           (sbuf_o_drain_pa),
        .o_drain_data         (sbuf_o_drain_data),
        .o_drain_mask         (sbuf_o_drain_mask),
        .o_drain_is_mmio      (sbuf_o_drain_is_mmio),

        .o_full               (sbuf_o_full),
        .o_empty              (sbuf_o_empty),
        .o_has_uncommitted    (sbuf_o_has_uncommitted)
    );

    p8_mshr #(
        .P_MSHR_DEPTH      (P_MSHR_DEPTH),
        .P_WAITER_DEPTH    (P_WAITER_DEPTH),
        .P_ENABLE_PREFETCH (P_ENABLE_PREFETCH),
        .P_PA_W            (P_PA_W),
        .P_XLEN            (P_XLEN),
        .P_TAG_W           (P_TAG_W),
        .P_ROB_DEPTH       (P_ROB_DEPTH),
        .P_AXI_ID_W        (P_AXI_ID_W)
    ) u_mshr (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .i_flush               (mshr_i_flush),
        .i_kill_valid          (mshr_i_kill_valid),
        .i_kill_tag_mask       (mshr_i_kill_tag_mask),
        .i_pf_allow            (mshr_i_pf_allow),

        .i_miss_valid          (mshr_i_miss_valid),
        .o_miss_ready          (mshr_o_miss_ready),
        .i_miss_pa             (mshr_i_miss_pa),
        .i_miss_tag            (mshr_i_miss_tag),
        .i_miss_rd             (mshr_i_miss_rd),
        .i_miss_rd_we          (mshr_i_miss_rd_we),
        .i_miss_mem_size       (mshr_i_miss_mem_size),
        .i_miss_mem_unsigned   (mshr_i_miss_mem_unsigned),

        .o_wakeup_valid        (mshr_o_wakeup_valid),
        .o_wakeup_data         (mshr_o_wakeup_data),
        .o_wakeup_tag          (mshr_o_wakeup_tag),
        .o_wakeup_rd           (mshr_o_wakeup_rd),
        .o_wakeup_rd_we        (mshr_o_wakeup_rd_we),
        .o_wakeup_byte_offset  (mshr_o_wakeup_byte_offset),
        .o_wakeup_mem_size     (mshr_o_wakeup_mem_size),
        .o_wakeup_mem_unsigned (mshr_o_wakeup_mem_unsigned),
        .o_wakeup_err          (mshr_o_wakeup_err),

        .o_refill_valid        (mshr_o_refill_valid),
        .i_refill_ready        (mshr_i_refill_ready),
        .o_refill_pa           (mshr_o_refill_pa),
        .o_refill_beat         (mshr_o_refill_beat),
        .o_refill_data         (mshr_o_refill_data),
        .o_refill_last         (mshr_o_refill_last),

        .o_axi_arvalid         (mshr_o_axi_arvalid),
        .i_axi_arready         (mshr_i_axi_arready),
        .o_axi_arid            (mshr_o_axi_arid),
        .o_axi_araddr          (mshr_o_axi_araddr),
        .o_axi_arlen           (mshr_o_axi_arlen),
        .o_axi_arsize          (mshr_o_axi_arsize),
        .o_axi_arburst         (mshr_o_axi_arburst),

        .i_axi_rvalid          (mshr_i_axi_rvalid),
        .o_axi_rready          (mshr_o_axi_rready),
        .i_axi_rid             (mshr_i_axi_rid),
        .i_axi_rdata           (mshr_i_axi_rdata),
        .i_axi_rresp           (mshr_i_axi_rresp),
        .i_axi_rlast           (mshr_i_axi_rlast),

        .o_mshr_full           (mshr_o_mshr_full),
        .o_mshr_busy           (mshr_o_mshr_busy)
    );

    p8_l1_dcache_4bank #(
        .P_NUM_SETS  (P_NUM_SETS),
        .P_NUM_WAYS  (P_NUM_WAYS),
        .P_NUM_BANKS (P_NUM_BANKS),
        .P_NUM_RD    (P_NUM_MEM),
        .P_PA_W      (P_PA_W),
        .P_XLEN      (P_XLEN),
        .P_TAG_W     (P_TAG_W),
        .P_AXI_ID_W  (P_AXI_ID_W)
    ) u_l1_dcache_4bank (
        .clk                         (clk),
        .rst_n                       (rst_n),
        .i_flush                     (dcache_i_flush),
        .i_invalidate_all            (dcache_i_invalidate_all),

        .i_ld0_valid                 (dcache_i_ld0_valid),
        .i_ld0_va_idx                (dcache_i_ld0_va_idx),
        .i_ld0_pa                    (dcache_i_ld0_pa),
        .o_ld0_s2_valid              (dcache_o_ld0_s2_valid),
        .o_ld0_s2_hit                (dcache_o_ld0_s2_hit),
        .o_ld0_s2_miss               (dcache_o_ld0_s2_miss),
        .o_ld0_s2_bank_conflict      (dcache_o_ld0_s2_bank_conflict),
        .o_ld0_s2_is_mmio            (dcache_o_ld0_s2_is_mmio),
        .o_ld0_s2_data               (dcache_o_ld0_s2_data),

        .i_ld1_valid                 (dcache_i_ld1_valid),
        .i_ld1_va_idx                (dcache_i_ld1_va_idx),
        .i_ld1_pa                    (dcache_i_ld1_pa),
        .o_ld1_s2_valid              (dcache_o_ld1_s2_valid),
        .o_ld1_s2_hit                (dcache_o_ld1_s2_hit),
        .o_ld1_s2_miss               (dcache_o_ld1_s2_miss),
        .o_ld1_s2_bank_conflict      (dcache_o_ld1_s2_bank_conflict),
        .o_ld1_s2_is_mmio            (dcache_o_ld1_s2_is_mmio),
        .o_ld1_s2_data               (dcache_o_ld1_s2_data),

        .i_st_valid                  (dcache_i_st_valid),
        .o_st_ready                  (dcache_o_st_ready),
        .i_st_pa                     (dcache_i_st_pa),
        .i_st_data                   (dcache_i_st_data),
        .i_st_mask                   (dcache_i_st_mask),
        .i_st_is_mmio                (dcache_i_st_is_mmio),

        .i_refill_valid              (dcache_i_refill_valid),
        .o_refill_ready              (dcache_o_refill_ready),
        .i_refill_pa                 (dcache_i_refill_pa),
        .i_refill_beat               (dcache_i_refill_beat),
        .i_refill_data               (dcache_i_refill_data),
        .i_refill_last               (dcache_i_refill_last),

        .i_mmio_ld_valid             (dcache_i_mmio_ld_valid),
        .o_mmio_ld_ready             (dcache_o_mmio_ld_ready),
        .i_mmio_ld_pa                (dcache_i_mmio_ld_pa),
        .i_mmio_ld_mem_size          (dcache_i_mmio_ld_mem_size),
        .i_mmio_ld_mem_unsigned      (dcache_i_mmio_ld_mem_unsigned),
        .i_mmio_ld_tag               (dcache_i_mmio_ld_tag),
        .i_mmio_ld_rd                (dcache_i_mmio_ld_rd),
        .i_mmio_ld_rd_we             (dcache_i_mmio_ld_rd_we),

        .o_mmio_ld_resp_valid        (dcache_o_mmio_ld_resp_valid),
        .o_mmio_ld_resp_data         (dcache_o_mmio_ld_resp_data),
        .o_mmio_ld_resp_tag          (dcache_o_mmio_ld_resp_tag),
        .o_mmio_ld_resp_rd           (dcache_o_mmio_ld_resp_rd),
        .o_mmio_ld_resp_rd_we        (dcache_o_mmio_ld_resp_rd_we),
        .o_mmio_ld_resp_byte_offset  (dcache_o_mmio_ld_resp_byte_offset),
        .o_mmio_ld_resp_mem_size     (dcache_o_mmio_ld_resp_mem_size),
        .o_mmio_ld_resp_mem_unsigned (dcache_o_mmio_ld_resp_mem_unsigned),
        .o_mmio_ld_resp_err          (dcache_o_mmio_ld_resp_err),

        .o_mmio_axi_arvalid          (dcache_o_mmio_axi_arvalid),
        .i_mmio_axi_arready          (dcache_i_mmio_axi_arready),
        .o_mmio_axi_arid             (dcache_o_mmio_axi_arid),
        .o_mmio_axi_araddr           (dcache_o_mmio_axi_araddr),
        .o_mmio_axi_arlen            (dcache_o_mmio_axi_arlen),
        .o_mmio_axi_arsize           (dcache_o_mmio_axi_arsize),
        .o_mmio_axi_arburst          (dcache_o_mmio_axi_arburst),

        .i_mmio_axi_rvalid           (dcache_i_mmio_axi_rvalid),
        .o_mmio_axi_rready           (dcache_o_mmio_axi_rready),
        .i_mmio_axi_rid              (dcache_i_mmio_axi_rid),
        .i_mmio_axi_rdata            (dcache_i_mmio_axi_rdata),
        .i_mmio_axi_rresp            (dcache_i_mmio_axi_rresp),
        .i_mmio_axi_rlast            (dcache_i_mmio_axi_rlast),

        .o_axi_awvalid               (dcache_o_axi_awvalid),
        .i_axi_awready               (dcache_i_axi_awready),
        .o_axi_awid                  (dcache_o_axi_awid),
        .o_axi_awaddr                (dcache_o_axi_awaddr),
        .o_axi_awlen                 (dcache_o_axi_awlen),
        .o_axi_awsize                (dcache_o_axi_awsize),
        .o_axi_awburst               (dcache_o_axi_awburst),

        .o_axi_wvalid                (dcache_o_axi_wvalid),
        .i_axi_wready                (dcache_i_axi_wready),
        .o_axi_wdata                 (dcache_o_axi_wdata),
        .o_axi_wstrb                 (dcache_o_axi_wstrb),
        .o_axi_wlast                 (dcache_o_axi_wlast),

        .i_axi_bvalid                (dcache_i_axi_bvalid),
        .o_axi_bready                (dcache_o_axi_bready),
        .i_axi_bid                   (dcache_i_axi_bid),
        .i_axi_bresp                 (dcache_i_axi_bresp),

        .o_mmio_busy                 (dcache_o_mmio_busy)
    );

endmodule


`default_nettype wire
