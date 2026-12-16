`default_nettype none

// ============================================================================
// Module: p8_l1_dcache_4bank
// Description: Configurable 4-Bank L1 Data Cache for the 8-stage, 3-wide
//              superscalar A520 core (default 16KB, 4-Way, 64B line, VIPT
//              zero-alias on 4KB page).
//              - 4x 64-bit single-port SRAM banks interleaved by addr[4:3],
//                supporting 2x Load or 1x Load + 1x Store concurrently
//                without dual-port SRAM.
//              - Write-Through store drain updates matching L1D bank on hit
//                and writes through via AXI4-Full write channel.
//              - Strictly in-order MMIO non-cacheable bypass path when
//                PA < 64'h8000_0000.
// ============================================================================
module p8_l1_dcache_4bank #(
    parameter int P_NUM_SETS   = 64,
    parameter int P_NUM_WAYS   = 4,
    parameter int P_PA_W       = p8_pkg::p_pa_w,
    parameter int P_XLEN       = p8_pkg::p_xlen,
    parameter int P_TAG_W      = 4,
    parameter int P_AXI_ID_W   = 4
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,

    // Global control
    input  wire logic                   i_flush,
    input  wire logic                   i_invalidate_all,

    // Load Port 0 (MEM1 VIPT request -> MEM2 hit/miss/data)
    input  wire logic                   i_ld0_valid,
    input  wire logic [8:0]             i_ld0_va_idx,      // VA[11:3]: set[11:6], half[5], bank[4:3]
    input  wire logic [P_PA_W-1:0]      i_ld0_pa,          // Translated PA (for MEM2 tag compare)
    output logic                   o_ld0_s2_valid,
    output logic                   o_ld0_s2_hit,
    output logic                   o_ld0_s2_miss,
    output logic                   o_ld0_s2_bank_conflict,
    output logic                   o_ld0_s2_is_mmio,
    output logic [63:0]            o_ld0_s2_data,

    // Load Port 1 (MEM1 VIPT request -> MEM2 hit/miss/data)
    input  wire logic                   i_ld1_valid,
    input  wire logic [8:0]             i_ld1_va_idx,      // VA[11:3]: set[11:6], half[5], bank[4:3]
    input  wire logic [P_PA_W-1:0]      i_ld1_pa,          // Translated PA (for MEM2 tag compare)
    output logic                   o_ld1_s2_valid,
    output logic                   o_ld1_s2_hit,
    output logic                   o_ld1_s2_miss,
    output logic                   o_ld1_s2_bank_conflict,
    output logic                   o_ld1_s2_is_mmio,
    output logic [63:0]            o_ld1_s2_data,

    // Retired Store Drain Port (from Store Buffer -> L1D write-update + AXI write-through / MMIO)
    input  wire logic                   i_st_valid,
    output logic                   o_st_ready,
    input  wire logic [P_PA_W-1:0]      i_st_pa,
    input  wire logic [63:0]            i_st_data,
    input  wire logic [7:0]             i_st_mask,
    input  wire logic                   i_st_is_mmio,

    // Cache Line Refill Port (from MSHR, 8x 64-bit beats)
    input  wire logic                   i_refill_valid,
    output logic                   o_refill_ready,
    input  wire logic [P_PA_W-1:0]      i_refill_pa,
    input  wire logic [2:0]             i_refill_beat,
    input  wire logic [63:0]            i_refill_data,
    input  wire logic                   i_refill_last,

    // Strictly In-Order MMIO Non-Cacheable Load Bypass Interface
    input  wire logic                   i_mmio_ld_valid,
    output logic                   o_mmio_ld_ready,
    input  wire logic [P_PA_W-1:0]      i_mmio_ld_pa,
    input  wire logic [2:0]             i_mmio_ld_mem_size,
    input  wire logic                   i_mmio_ld_mem_unsigned,
    input  wire logic [P_TAG_W-1:0]     i_mmio_ld_tag,
    input  wire logic [4:0]             i_mmio_ld_rd,
    input  wire logic                   i_mmio_ld_rd_we,

    output logic                   o_mmio_ld_resp_valid,
    output logic [63:0]            o_mmio_ld_resp_data,
    output logic [P_TAG_W-1:0]     o_mmio_ld_resp_tag,
    output logic [4:0]             o_mmio_ld_resp_rd,
    output logic                   o_mmio_ld_resp_rd_we,
    output logic [2:0]             o_mmio_ld_resp_byte_offset,
    output logic [2:0]             o_mmio_ld_resp_mem_size,
    output logic                   o_mmio_ld_resp_mem_unsigned,
    output logic                   o_mmio_ld_resp_err,

    // AXI4-Full Master Read Channel (MMIO non-cacheable single-beat loads)
    output logic                   o_mmio_axi_arvalid,
    input  wire logic                   i_mmio_axi_arready,
    output logic [P_AXI_ID_W-1:0]  o_mmio_axi_arid,
    output logic [P_PA_W-1:0]      o_mmio_axi_araddr,
    output logic [7:0]             o_mmio_axi_arlen,
    output logic [2:0]             o_mmio_axi_arsize,
    output logic [1:0]             o_mmio_axi_arburst,

    input  wire logic                   i_mmio_axi_rvalid,
    output logic                   o_mmio_axi_rready,
    input  wire logic [P_AXI_ID_W-1:0]  i_mmio_axi_rid,
    input  wire logic [63:0]            i_mmio_axi_rdata,
    input  wire logic [1:0]             i_mmio_axi_rresp,
    input  wire logic                   i_mmio_axi_rlast,

    // AXI4-Full Master Write Channel (Write-Through & MMIO single-beat stores)
    output logic                   o_axi_awvalid,
    input  wire logic                   i_axi_awready,
    output logic [P_AXI_ID_W-1:0]  o_axi_awid,
    output logic [P_PA_W-1:0]      o_axi_awaddr,
    output logic [7:0]             o_axi_awlen,
    output logic [2:0]             o_axi_awsize,
    output logic [1:0]             o_axi_awburst,

    output logic                   o_axi_wvalid,
    input  wire logic                   i_axi_wready,
    output logic [63:0]            o_axi_wdata,
    output logic [7:0]             o_axi_wstrb,
    output logic                   o_axi_wlast,

    input  wire logic                   i_axi_bvalid,
    output logic                   o_axi_bready,
    input  wire logic [P_AXI_ID_W-1:0]  i_axi_bid,
    input  wire logic [1:0]             i_axi_bresp,

    // Status
    output logic                   o_mmio_busy
);

    localparam int p_num_banks   = 4;
    localparam int p_set_w       = $clog2(P_NUM_SETS);        // 6
    localparam int p_way_w       = $clog2(P_NUM_WAYS);        // 2
    localparam int p_bank_depth  = P_NUM_SETS * 2;            // 128 (set + half-line)
    localparam int p_bank_addr_w = p_set_w + 1;               // 7
    localparam int p_tag_lsb     = p_set_w + 6;               // 12 (4KB VIPT page boundary)
    localparam int p_bus_w       = 64;
    localparam int p_tag_w       = P_PA_W - p_tag_lsb;        // 44
    localparam int p_mmio_hi_w   = P_PA_W - 31;               // 25 (PA < 0x8000_0000)

    logic unused_xlen_param;
    assign unused_xlen_param = (P_XLEN == 0);

    localparam logic [7:0] p_axi_len_1beat  = 8'd0;
    localparam logic [2:0] p_axi_size_8b    = 3'd3;
    localparam logic [1:0] p_axi_burst_incr   = 2'b01;
    localparam logic [2:0] p_st_wr_starve_max = 3'd7;

    // Explicitly mark unused lower PA bits / AXI response metadata
    logic [2:0]            unused_ld0_pa_lo;
    logic [2:0]            unused_ld1_pa_lo;
    logic [5:0]            unused_refill_pa_lo;
    logic [P_AXI_ID_W-1:0] unused_mmio_rid;
    logic                  unused_mmio_rlast;
    logic [P_AXI_ID_W-1:0] unused_axi_bid;
    logic [1:0]            unused_axi_bresp;

    assign unused_ld0_pa_lo    = i_ld0_pa[2:0];
    assign unused_ld1_pa_lo    = i_ld1_pa[2:0];
    assign unused_refill_pa_lo = i_refill_pa[5:0];
    assign unused_mmio_rid     = i_mmio_axi_rid;
    assign unused_mmio_rlast   = i_mmio_axi_rlast;
    assign unused_axi_bid      = i_axi_bid;
    assign unused_axi_bresp    = i_axi_bresp;

    // -------------------------------------------------------------------------
    // Address Decoding (VIPT zero-alias: VA[11:3] == PA[11:3])
    // -------------------------------------------------------------------------
    logic [p_set_w-1:0]       ld0_set;
    logic [p_bank_addr_w-1:0] ld0_bank_addr;
    logic [1:0]               ld0_bank;
    logic [p_tag_w-1:0]       ld0_pa_tag;
    logic                     ld0_is_mmio;

    logic [p_set_w-1:0]       ld1_set;
    logic [p_bank_addr_w-1:0] ld1_bank_addr;
    logic [1:0]               ld1_bank;
    logic [p_tag_w-1:0]       ld1_pa_tag;
    logic                     ld1_is_mmio;

    logic [p_set_w-1:0]       refill_set;
    logic [p_bank_addr_w-1:0] refill_bank_addr;
    logic [1:0]               refill_bank;
    logic [p_tag_w-1:0]       refill_tag;

    assign ld0_set       = i_ld0_va_idx[8:3];
    assign ld0_bank_addr = i_ld0_va_idx[8:2]; // {set[5:0], half_line}
    assign ld0_bank      = i_ld0_va_idx[1:0]; // addr[4:3]
    assign ld0_pa_tag    = i_ld0_pa[P_PA_W-1:p_tag_lsb];
    assign ld0_is_mmio   = (i_ld0_pa[P_PA_W-1:31] == {p_mmio_hi_w{1'b0}});

    assign ld1_set       = i_ld1_va_idx[8:3];
    assign ld1_bank_addr = i_ld1_va_idx[8:2];
    assign ld1_bank      = i_ld1_va_idx[1:0];
    assign ld1_pa_tag    = i_ld1_pa[P_PA_W-1:p_tag_lsb];
    assign ld1_is_mmio   = (i_ld1_pa[P_PA_W-1:31] == {p_mmio_hi_w{1'b0}});

    assign refill_set       = i_refill_pa[p_tag_lsb-1:6];
    assign refill_bank_addr = {refill_set, i_refill_beat[2]};
    assign refill_bank      = i_refill_beat[1:0];
    assign refill_tag       = i_refill_pa[P_PA_W-1:p_tag_lsb];

    // -------------------------------------------------------------------------
    // Valid Bits, Replacement Way Pointer, and Tag Arrays
    // -------------------------------------------------------------------------
    logic [P_NUM_SETS-1:0] valid_q [0:P_NUM_WAYS-1];
    logic [p_way_w-1:0]    rr_way_q [0:P_NUM_SETS-1];
    logic [p_tag_w-1:0]    tag_ram  [0:P_NUM_WAYS-1][0:P_NUM_SETS-1];

    // Victim way selection for refill (prefer invalid way, else round-robin)
    logic [p_way_w-1:0]    refill_way_q;
    logic [p_way_w-1:0]    victim_way_comb;
    logic                  has_invalid_way;
    logic [p_way_w-1:0]    refill_way_eff;

    always_comb begin
        has_invalid_way = 1'b0;
        victim_way_comb = rr_way_q[refill_set];

        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
            if ((!valid_q[w][refill_set]) && (!has_invalid_way)) begin
                has_invalid_way = 1'b1;
                victim_way_comb = p_way_w'(w);
            end
        end
    end

    assign refill_way_eff = (i_refill_beat == 3'd0) ? victim_way_comb : refill_way_q;
    assign o_refill_ready = 1'b1;

    // -------------------------------------------------------------------------
    // Strictly In-Order MMIO & Write-Through Store FSM
    // -------------------------------------------------------------------------
    typedef enum logic [2:0] {
        AXI_IDLE      = 3'd0,
        AXI_ST_PROBE  = 3'd1,
        AXI_ST_ISSUE  = 3'd2,
        AXI_ST_BWAIT  = 3'd3,
        AXI_MMIO_AR   = 3'd4,
        AXI_MMIO_R    = 3'd5
    } axi_state_t;

    axi_state_t axi_state_q;
    axi_state_t axi_state_nxt;

    // Latched store drain transaction
    logic [P_PA_W-1:0]      st_pa_q;
    logic [p_bus_w-1:0]     st_data_q;
    logic [7:0]             st_mask_q;
    logic                   st_is_mmio_q;
    logic                   st_aw_done_q;
    logic                   st_w_done_q;
    logic                   st_cache_wr_pend_q;
    (* keep *) logic [3:0]  st_wr_pend_dp_q [0:p_num_banks-1];
    logic [p_way_w-1:0]     st_cache_wr_way_q;
    logic [2:0]             st_wr_starve_q;

    // Latched MMIO load transaction
    logic [P_PA_W-1:0]      mmio_pa_q;
    logic [2:0]             mmio_size_q;
    logic                   mmio_unsigned_q;
    logic [P_TAG_W-1:0]     mmio_tag_q;
    logic [4:0]             mmio_rd_q;
    logic                   mmio_rd_we_q;

    // Registered MMIO load response
    logic                   mmio_resp_valid_q;
    logic [p_bus_w-1:0]     mmio_resp_data_q;
    logic [P_TAG_W-1:0]     mmio_resp_tag_q;
    logic [4:0]             mmio_resp_rd_q;
    logic                   mmio_resp_rd_we_q;
    logic [2:0]             mmio_resp_byte_offset_q;
    logic [2:0]             mmio_resp_size_q;
    logic                   mmio_resp_unsigned_q;
    logic                   mmio_resp_err_q;

    // Store tag probe (registered on accept -> checked in AXI_ST_PROBE)
    // Refill duplicate-tag probe (unconditional tag read on beat 0 -> 4-bit dup vec latched on beat 0+1 -> invalidates stale duplicate way on beat 7)
    logic [p_tag_w-1:0]     refill_probe_tag_q   [0:P_NUM_WAYS-1];
    logic [p_tag_w-1:0]     refill_tag_d1_q;
    logic                   refill_probe_check_q;
    logic [P_NUM_WAYS-1:0]  refill_probe_valid_q;
    logic [P_NUM_WAYS-1:0]  refill_dup_vec;
    logic [P_NUM_WAYS-1:0]  refill_dup_vec_q;

    genvar g_rp;
    generate
        for (g_rp = 0; g_rp < P_NUM_WAYS; g_rp = g_rp + 1) begin : g_refill_probe
            assign refill_dup_vec[g_rp] =
                refill_probe_valid_q[g_rp] &&
                (refill_probe_tag_q[g_rp] == refill_tag_d1_q) &&
                (p_way_w'(g_rp) != refill_way_q);
        end
    endgenerate

    logic [p_tag_w-1:0]     st_probe_tag_q   [0:P_NUM_WAYS-1];
    logic [P_NUM_WAYS-1:0]  st_probe_valid_q;
    logic [P_NUM_WAYS-1:0]  st_probe_hit_vec;
    logic                   st_probe_hit;
    logic [p_way_w-1:0]     st_probe_hit_way;

    genvar g_sp;
    generate
        for (g_sp = 0; g_sp < P_NUM_WAYS; g_sp = g_sp + 1) begin : g_st_probe
            assign st_probe_hit_vec[g_sp] =
                st_probe_valid_q[g_sp] && (st_probe_tag_q[g_sp] == st_pa_q[P_PA_W-1:p_tag_lsb]);
        end
    endgenerate

    always_comb begin
        st_probe_hit     = 1'b0;
        st_probe_hit_way = '0;
        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
            if (st_probe_hit_vec[w]) begin
                st_probe_hit     = 1'b1;
                st_probe_hit_way = p_way_w'(w);
            end
        end
    end

    // Store drain has priority over MMIO load in AXI_IDLE to guarantee strict ordering
    logic st_accept;
    logic mmio_ld_accept;
    logic st_aw_fire;
    logic st_w_fire;
    logic st_b_fire;
    logic mmio_ar_fire;
    logic mmio_r_fire;
    logic st_bank_wr_grant;

    assign o_st_ready      = (axi_state_q == AXI_IDLE) && (!st_cache_wr_pend_q);
    assign o_mmio_ld_ready = (axi_state_q == AXI_IDLE) && (!st_cache_wr_pend_q) && (!i_st_valid);
    assign o_mmio_busy     =
        (axi_state_q == AXI_MMIO_AR) ||
        (axi_state_q == AXI_MMIO_R)  ||
        (((axi_state_q == AXI_ST_ISSUE) || (axi_state_q == AXI_ST_BWAIT)) && st_is_mmio_q);

    assign st_accept      = i_st_valid && o_st_ready;
    assign mmio_ld_accept = i_mmio_ld_valid && o_mmio_ld_ready && (!i_flush);

    assign st_aw_fire   = o_axi_awvalid && i_axi_awready;
    assign st_w_fire    = o_axi_wvalid && i_axi_wready;
    assign st_b_fire    = (axi_state_q == AXI_ST_BWAIT) && i_axi_bvalid && o_axi_bready;
    assign mmio_ar_fire = o_mmio_axi_arvalid && i_mmio_axi_arready;
    assign mmio_r_fire  = (axi_state_q == AXI_MMIO_R) && i_mmio_axi_rvalid && o_mmio_axi_rready;

    // 3-Part AXI FSM: Next-state logic
    always_comb begin
        axi_state_nxt = axi_state_q;

        case (axi_state_q)
            AXI_IDLE: begin
                if (st_accept) begin
                    if (i_st_is_mmio) begin
                        axi_state_nxt = AXI_ST_ISSUE;
                    end
                    else begin
                        axi_state_nxt = AXI_ST_PROBE;
                    end
                end
                else if (mmio_ld_accept) begin
                    axi_state_nxt = AXI_MMIO_AR;
                end
            end

            AXI_ST_PROBE: begin
                axi_state_nxt = AXI_ST_ISSUE;
            end

            AXI_ST_ISSUE: begin
                if ((st_aw_done_q || st_aw_fire) && (st_w_done_q || st_w_fire)) begin
                    axi_state_nxt = AXI_ST_BWAIT;
                end
            end

            AXI_ST_BWAIT: begin
                if (st_b_fire) begin
                    axi_state_nxt = AXI_IDLE;
                end
            end

            AXI_MMIO_AR: begin
                if (mmio_ar_fire) begin
                    axi_state_nxt = AXI_MMIO_R;
                end
            end

            AXI_MMIO_R: begin
                if (mmio_r_fire) begin
                    axi_state_nxt = AXI_IDLE;
                end
            end

            default: begin
                axi_state_nxt = AXI_IDLE;
            end
        endcase
    end

    // 3-Part AXI FSM: Outputs
    assign o_axi_awvalid = (axi_state_q == AXI_ST_ISSUE) && (!st_aw_done_q);
    assign o_axi_awid    = '0;
    assign o_axi_awaddr  = st_pa_q;
    assign o_axi_awlen   = p_axi_len_1beat;
    assign o_axi_awsize  = p_axi_size_8b;
    assign o_axi_awburst = p_axi_burst_incr;

    assign o_axi_wvalid  = (axi_state_q == AXI_ST_ISSUE) && (!st_w_done_q);
    assign o_axi_wdata   = st_data_q;
    assign o_axi_wstrb   = st_mask_q;
    assign o_axi_wlast   = 1'b1;

    assign o_axi_bready  = (axi_state_q == AXI_ST_BWAIT);

    assign o_mmio_axi_arvalid = (axi_state_q == AXI_MMIO_AR);
    assign o_mmio_axi_arid    = '0;
    assign o_mmio_axi_araddr  = mmio_pa_q;
    assign o_mmio_axi_arlen   = p_axi_len_1beat;
    assign o_mmio_axi_arsize  = mmio_size_q;
    assign o_mmio_axi_arburst = p_axi_burst_incr;

    assign o_mmio_axi_rready  = (axi_state_q == AXI_MMIO_R);

    // -------------------------------------------------------------------------
    // 4-Bank Single-Port SRAM Arbitration (MEM1)
    // Priority per bank: Refill Write > Load 0 Read > Load 1 Read > Store Write
    // (with 8-cycle anti-starvation override for pending Store Cache Write).
    // - Allows 2x Load (distinct banks OR same DW broadcast) or 1x Load + 1x
    //   Store concurrently without bank conflict.
    // - Pending/probing Store PA matches are forwarded byte-wise in MEM2
    //   (no load conflict replay required).
    // -------------------------------------------------------------------------
    logic ld0_cache_req;
    logic ld1_cache_req;
    logic ld0_ld1_bank_conflict;
    logic ld0_conflict;
    logic ld1_conflict;
    logic ld0_grant;
    logic ld1_grant;

    logic [1:0]               st_wr_bank;
    logic [p_bank_addr_w-1:0] st_wr_bank_addr;
    logic                     st_cache_hazard;
    logic                     st_wr_force;
    logic                     ld0_st_pa_match;
    logic                     ld1_st_pa_match;

    assign ld0_cache_req = i_ld0_valid && (!ld0_is_mmio) && (!i_flush);
    assign ld1_cache_req = i_ld1_valid && (!ld1_is_mmio) && (!i_flush);

    assign st_wr_bank      = st_pa_q[4:3];
    assign st_wr_bank_addr = st_pa_q[p_tag_lsb-1:5];
    assign st_cache_hazard = (axi_state_q == AXI_ST_PROBE) || st_cache_wr_pend_q;
    assign st_wr_force     = st_cache_wr_pend_q && (st_wr_starve_q == p_st_wr_starve_max);

    assign ld0_st_pa_match = (i_ld0_pa[P_PA_W-1:3] == st_pa_q[P_PA_W-1:3]);
    assign ld1_st_pa_match = (i_ld1_pa[P_PA_W-1:3] == st_pa_q[P_PA_W-1:3]);

    // Same-bank dual loads targeting the same DW (set + half-line + bank)
    // share the single SRAM read across all ways without conflict.
    assign ld0_ld1_bank_conflict =
        ld0_cache_req && (ld0_bank == ld1_bank) && (ld0_bank_addr != ld1_bank_addr);

    assign ld0_conflict =
        ld0_cache_req &&
        ((i_refill_valid && (refill_bank == ld0_bank)) ||
         (st_wr_force && (st_wr_bank == ld0_bank)));
    assign ld0_grant    = ld0_cache_req && (!ld0_conflict);

    assign ld1_conflict =
        ld1_cache_req &&
        ((i_refill_valid && (refill_bank == ld1_bank)) ||
         (st_wr_force && (st_wr_bank == ld1_bank)) ||
         ld0_ld1_bank_conflict);
    assign ld1_grant    = ld1_cache_req && (!ld1_conflict);

    assign st_bank_wr_grant =
        st_cache_wr_pend_q &&
        (!(i_refill_valid && (refill_bank == st_wr_bank))) &&
        (st_wr_force ||
         ((!(ld0_grant && (ld0_bank == st_wr_bank))) &&
          (!(ld1_grant && (ld1_bank == st_wr_bank)))));

    // Per-bank single-port SRAM arrays (4 banks x P_NUM_WAYS ways x 128 x 64-bit)
    logic [p_bus_w-1:0] bank_rdata_q [0:p_num_banks-1][0:P_NUM_WAYS-1];

    genvar g_b;
    genvar g_w;
    genvar g_ds;
    genvar g_byte;
    generate
        for (g_b = 0; g_b < p_num_banks; g_b = g_b + 1) begin : g_bank
            logic                     b_refill_sel;
            logic                     b_ld0_sel;
            logic                     b_ld1_sel;
            logic                     b_st_sel;

            logic [p_bank_addr_w-1:0] b_addr;
            logic [p_bus_w-1:0]       b_wdata;
            assign b_refill_sel = i_refill_valid && (refill_bank == 2'(g_b));
            assign b_ld0_sel    = ld0_grant && (ld0_bank == 2'(g_b));
            assign b_ld1_sel    = ld1_grant && (ld1_bank == 2'(g_b));
            assign b_st_sel     = st_bank_wr_grant && (st_wr_bank == 2'(g_b));

            for (g_ds = 0; g_ds < 4; g_ds = g_ds + 1) begin : g_wdata_slice
                logic b_st_data_sel;
                assign b_st_data_sel          = st_wr_pend_dp_q[g_b][g_ds] && (!b_refill_sel);
                assign b_wdata[g_ds*16 +: 16] = b_st_data_sel
                                                ? st_data_q[g_ds*16 +: 16]
                                                : i_refill_data[g_ds*16 +: 16];
            end

            always_comb begin
                b_addr = ld0_bank_addr;

                if (b_refill_sel) begin
                    b_addr = refill_bank_addr;
                end
                else if (b_ld0_sel) begin
                    b_addr = ld0_bank_addr;
                end
                else if (b_ld1_sel) begin
                    b_addr = ld1_bank_addr;
                end
                else if (b_st_sel) begin
                    b_addr = st_wr_bank_addr;
                end
            end

            for (g_w = 0; g_w < P_NUM_WAYS; g_w = g_w + 1) begin : g_way
                logic [p_bus_w-1:0]    data_sram [0:p_bank_depth-1];
                (* keep *) logic       way_we_refill;
                (* keep *) logic       way_we_st;
                (* keep *) logic [7:0] way_byte_we;

                assign way_we_refill = b_refill_sel && (refill_way_eff == p_way_w'(g_w));
                assign way_we_st     = b_st_sel && (st_cache_wr_way_q == p_way_w'(g_w));

                for (g_byte = 0; g_byte < 8; g_byte = g_byte + 1) begin : g_byte_we
                    assign way_byte_we[g_byte] = way_we_refill || (way_we_st && st_mask_q[g_byte]);
                end

                always_ff @(posedge clk) begin
                    for (int byte_i = 0; byte_i < 8; byte_i = byte_i + 1) begin
                        if (way_byte_we[byte_i]) begin
                            data_sram[b_addr][byte_i*8 +: 8] <= b_wdata[byte_i*8 +: 8];
                        end
                    end
                end

                // Unconditional synchronous SRAM read (qualified by s2_ld*_valid_q)
                always_ff @(posedge clk) begin
                    bank_rdata_q[g_b][g_w] <= data_sram[b_addr];
                end
            end
        end
    endgenerate

    // -------------------------------------------------------------------------
    // MEM1 -> MEM2 Pipeline Registers (Tags, Valid, Bank Select, PA Tag)
    // -------------------------------------------------------------------------
    logic                     s2_ld0_valid_q;
    logic                     s2_ld0_conflict_q;
    logic                     s2_ld0_is_mmio_q;
    logic                     s2_ld0_st_fwd_q;
    (* keep *) logic [1:0]    s2_ld0_bank_rep_q [0:P_NUM_WAYS-1][0:3];
    logic [p_tag_w-1:0]       s2_ld0_pa_tag_q;
    logic [P_NUM_WAYS-1:0]    s2_ld0_way_valid_q;
    logic [p_tag_w-1:0]       s2_ld0_way_tag_q [0:P_NUM_WAYS-1];

    logic                     s2_ld1_valid_q;
    logic                     s2_ld1_conflict_q;
    logic                     s2_ld1_is_mmio_q;
    logic                     s2_ld1_st_fwd_q;
    (* keep *) logic [1:0]    s2_ld1_bank_rep_q [0:P_NUM_WAYS-1][0:3];
    logic [p_tag_w-1:0]       s2_ld1_pa_tag_q;
    logic [P_NUM_WAYS-1:0]    s2_ld1_way_valid_q;
    logic [p_tag_w-1:0]       s2_ld1_way_tag_q [0:P_NUM_WAYS-1];

    // Tag RAM synchronous read (MEM1 -> MEM2) and refill tag write
    always_ff @(posedge clk) begin
        if (i_refill_valid && i_refill_last) begin
            tag_ram[refill_way_q][refill_set] <= refill_tag;
        end

        // Unconditional synchronous Tag SRAM reads (qualified by s2_ld*_valid_q / AXI_ST_PROBE / refill_probe_check_q)
        refill_tag_d1_q <= refill_tag;
        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
            s2_ld0_way_tag_q[w]   <= tag_ram[w][ld0_set];
            s2_ld1_way_tag_q[w]   <= tag_ram[w][ld1_set];
            st_probe_tag_q[w]     <= tag_ram[w][i_st_pa[p_tag_lsb-1:6]];
            refill_probe_tag_q[w] <= tag_ram[w][refill_set];
        end
    end

    // Fanout-balanced refill/invalidate control for valid_q & rr_way_q (8 sets/group)
    localparam int p_set_grps = (P_NUM_SETS + 7) / 8;
    (* keep *) logic [p_set_grps-1:0] inv_all_grp;
    (* keep *) logic [p_set_grps-1:0] refill_last_grp;

    genvar g_sg;
    generate
        for (g_sg = 0; g_sg < p_set_grps; g_sg = g_sg + 1) begin : g_set_grp
            assign inv_all_grp[g_sg]     = i_invalidate_all;
            assign refill_last_grp[g_sg] =
                (!inv_all_grp[g_sg]) && i_refill_valid && i_refill_last &&
                (refill_set[p_set_w-1:3] == (p_set_w-3)'(g_sg));
        end
    endgenerate

    // Valid array & replacement pointer sequential updates
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            refill_way_q         <= '0;
            refill_probe_check_q <= 1'b0;
            refill_probe_valid_q <= '0;
            refill_dup_vec_q     <= '0;
            for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                valid_q[w] <= '0;
            end
            for (int s = 0; s < P_NUM_SETS; s = s + 1) begin
                rr_way_q[s] <= '0;
            end
        end
        else begin
            refill_probe_check_q <= (!i_invalidate_all) && i_refill_valid && (i_refill_beat == 3'd0);

            if (i_invalidate_all) begin
                refill_probe_valid_q <= '0;
                refill_dup_vec_q     <= '0;
            end
            else begin
                if (i_refill_valid && (i_refill_beat == 3'd0)) begin
                    refill_way_q <= victim_way_comb;
                    for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                        refill_probe_valid_q[w] <= valid_q[w][refill_set];
                    end
                end
                if (refill_probe_check_q) begin
                    refill_dup_vec_q <= refill_dup_vec;
                end
            end

            for (int s = 0; s < P_NUM_SETS; s = s + 1) begin
                if (inv_all_grp[s >> 3]) begin
                    for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                        valid_q[w][s] <= 1'b0;
                    end
                end
                else if (refill_last_grp[s >> 3] && (refill_set[2:0] == 3'(s & 7))) begin
                    for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                        if (refill_dup_vec_q[w]) begin
                            valid_q[w][s] <= 1'b0;
                        end
                    end
                    valid_q[refill_way_q][s] <= 1'b1;
                    rr_way_q[s]              <= refill_way_q + p_way_w'(1);
                end
            end
        end
    end

    // MEM1 -> MEM2 control & metadata registers
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_ld0_valid_q     <= 1'b0;
            s2_ld0_conflict_q  <= 1'b0;
            s2_ld0_is_mmio_q   <= 1'b0;
            s2_ld0_st_fwd_q    <= 1'b0;
            s2_ld0_way_valid_q <= '0;

            s2_ld1_valid_q     <= 1'b0;
            s2_ld1_conflict_q  <= 1'b0;
            s2_ld1_is_mmio_q   <= 1'b0;
            s2_ld1_st_fwd_q    <= 1'b0;
            s2_ld1_way_valid_q <= '0;
        end
        else if (i_flush) begin
            s2_ld0_valid_q     <= 1'b0;
            s2_ld0_conflict_q  <= 1'b0;
            s2_ld0_is_mmio_q   <= 1'b0;
            s2_ld0_st_fwd_q    <= 1'b0;
            s2_ld0_way_valid_q <= '0;

            s2_ld1_valid_q     <= 1'b0;
            s2_ld1_conflict_q  <= 1'b0;
            s2_ld1_is_mmio_q   <= 1'b0;
            s2_ld1_st_fwd_q    <= 1'b0;
            s2_ld1_way_valid_q <= '0;
        end
        else begin
            s2_ld0_valid_q    <= i_ld0_valid;
            s2_ld0_conflict_q <= ld0_conflict;
            s2_ld0_is_mmio_q  <= ld0_is_mmio;
            s2_ld0_st_fwd_q   <= i_ld0_valid && st_cache_hazard && ld0_st_pa_match;
            for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                s2_ld0_way_valid_q[w] <= valid_q[w][ld0_set];
            end

            s2_ld1_valid_q    <= i_ld1_valid;
            s2_ld1_conflict_q <= ld1_conflict;
            s2_ld1_is_mmio_q  <= ld1_is_mmio;
            s2_ld1_st_fwd_q   <= i_ld1_valid && st_cache_hazard && ld1_st_pa_match;
            for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                s2_ld1_way_valid_q[w] <= valid_q[w][ld1_set];
            end
        end
    end

    always_ff @(posedge clk) begin
        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
            for (int sl = 0; sl < 4; sl = sl + 1) begin
                s2_ld0_bank_rep_q[w][sl] <= ld0_bank;
                s2_ld1_bank_rep_q[w][sl] <= ld1_bank;
            end
        end
        if (i_ld0_valid) begin
            s2_ld0_pa_tag_q <= ld0_pa_tag;
        end
        if (i_ld1_valid) begin
            s2_ld1_pa_tag_q <= ld1_pa_tag;
        end
    end

    // AXI FSM & MMIO/Store Drain sequential state
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            axi_state_q        <= AXI_IDLE;
            st_is_mmio_q       <= 1'b0;
            st_aw_done_q       <= 1'b0;
            st_w_done_q        <= 1'b0;
            st_cache_wr_pend_q <= 1'b0;
            for (int b = 0; b < p_num_banks; b = b + 1) begin
                st_wr_pend_dp_q[b] <= 4'b0000;
            end
            st_cache_wr_way_q  <= '0;
            st_wr_starve_q     <= 3'd0;
            st_probe_valid_q   <= '0;
            mmio_resp_valid_q  <= 1'b0;
        end
        else begin
            axi_state_q       <= axi_state_nxt;
            mmio_resp_valid_q <= mmio_r_fire && (!i_flush);

            if (st_accept) begin
                st_is_mmio_q <= i_st_is_mmio;
                st_aw_done_q <= 1'b0;
                st_w_done_q  <= 1'b0;
                for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                    st_probe_valid_q[w] <= valid_q[w][i_st_pa[p_tag_lsb-1:6]];
                end
            end

            if (axi_state_q == AXI_ST_PROBE) begin
                if (st_probe_hit) begin
                    st_cache_wr_pend_q <= 1'b1;
                    for (int b = 0; b < p_num_banks; b = b + 1) begin
                        st_wr_pend_dp_q[b] <= {4{(st_wr_bank == 2'(b))}};
                    end
                    st_cache_wr_way_q  <= st_probe_hit_way;
                end
            end
            else if (st_bank_wr_grant) begin
                st_cache_wr_pend_q <= 1'b0;
                for (int b = 0; b < p_num_banks; b = b + 1) begin
                    st_wr_pend_dp_q[b] <= 4'b0000;
                end
            end

            if (st_bank_wr_grant || (!st_cache_wr_pend_q)) begin
                st_wr_starve_q <= 3'd0;
            end
            else if (st_wr_starve_q != p_st_wr_starve_max) begin
                st_wr_starve_q <= st_wr_starve_q + 3'd1;
            end

            if (st_aw_fire) begin
                st_aw_done_q <= 1'b1;
            end
            if (st_w_fire) begin
                st_w_done_q <= 1'b1;
            end
        end
    end

    (* keep *) logic [3:0] st_accept_dp;
    (* keep *) logic [1:0] mmio_ld_accept_dp;
    (* keep *) logic [2:0] mmio_r_fire_dp;

    assign st_accept_dp      = {4{st_accept}};
    assign mmio_ld_accept_dp = {2{mmio_ld_accept}};
    assign mmio_r_fire_dp    = {3{mmio_r_fire}};

    always_ff @(posedge clk) begin
        if (st_accept_dp[0]) begin
            st_pa_q[27:0] <= i_st_pa[27:0];
        end
        if (st_accept_dp[1]) begin
            st_pa_q[P_PA_W-1:28] <= i_st_pa[P_PA_W-1:28];
        end
        if (st_accept_dp[2]) begin
            st_data_q[31:0] <= i_st_data[31:0];
        end
        if (st_accept_dp[3]) begin
            st_data_q[p_bus_w-1:32] <= i_st_data[p_bus_w-1:32];
            st_mask_q              <= i_st_mask;
        end

        if (mmio_ld_accept_dp[0]) begin
            mmio_pa_q[31:0] <= i_mmio_ld_pa[31:0];
        end
        if (mmio_ld_accept_dp[1]) begin
            mmio_pa_q[P_PA_W-1:32] <= i_mmio_ld_pa[P_PA_W-1:32];
            mmio_size_q            <= i_mmio_ld_mem_size;
            mmio_unsigned_q        <= i_mmio_ld_mem_unsigned;
            mmio_tag_q             <= i_mmio_ld_tag;
            mmio_rd_q              <= i_mmio_ld_rd;
            mmio_rd_we_q           <= i_mmio_ld_rd_we;
        end

        if (mmio_r_fire_dp[0]) begin
            mmio_resp_data_q[31:0] <= i_mmio_axi_rdata[31:0];
        end
        if (mmio_r_fire_dp[1]) begin
            mmio_resp_data_q[p_bus_w-1:32] <= i_mmio_axi_rdata[p_bus_w-1:32];
        end
        if (mmio_r_fire_dp[2]) begin
            mmio_resp_tag_q         <= mmio_tag_q;
            mmio_resp_rd_q          <= mmio_rd_q;
            mmio_resp_rd_we_q       <= mmio_rd_we_q;
            mmio_resp_byte_offset_q <= mmio_pa_q[2:0];
            mmio_resp_size_q        <= mmio_size_q;
            mmio_resp_unsigned_q    <= mmio_unsigned_q;
            mmio_resp_err_q         <= (i_mmio_axi_rresp != 2'b00);
        end
    end

    // -------------------------------------------------------------------------
    // MEM2 Tag Compare & 4-Way Data Selection (Low-Depth Combinational)
    // -------------------------------------------------------------------------
    logic [P_NUM_WAYS-1:0] s2_ld0_hit_vec;
    logic [P_NUM_WAYS-1:0] s2_ld1_hit_vec;
    logic                  s2_ld0_any_hit;
    logic                  s2_ld1_any_hit;
    logic [p_bus_w-1:0]    s2_ld0_way_data [0:P_NUM_WAYS-1];
    logic [p_bus_w-1:0]    s2_ld1_way_data [0:P_NUM_WAYS-1];
    logic [p_bus_w-1:0]    s2_ld0_data_mux;
    logic [p_bus_w-1:0]    s2_ld1_data_mux;
    logic [p_bus_w-1:0]    s2_ld0_data_fwd;
    logic [p_bus_w-1:0]    s2_ld1_data_fwd;

    genvar g_m2;
    genvar g_sl;
    generate
        for (g_m2 = 0; g_m2 < P_NUM_WAYS; g_m2 = g_m2 + 1) begin : g_m2_cmp
            assign s2_ld0_hit_vec[g_m2] =
                s2_ld0_way_valid_q[g_m2] && (s2_ld0_way_tag_q[g_m2] == s2_ld0_pa_tag_q);
            assign s2_ld1_hit_vec[g_m2] =
                s2_ld1_way_valid_q[g_m2] && (s2_ld1_way_tag_q[g_m2] == s2_ld1_pa_tag_q);

            for (g_sl = 0; g_sl < 4; g_sl = g_sl + 1) begin : g_bank_mux
                assign s2_ld0_way_data[g_m2][g_sl*16 +: 16] =
                    bank_rdata_q[s2_ld0_bank_rep_q[g_m2][g_sl]][g_m2][g_sl*16 +: 16];
                assign s2_ld1_way_data[g_m2][g_sl*16 +: 16] =
                    bank_rdata_q[s2_ld1_bank_rep_q[g_m2][g_sl]][g_m2][g_sl*16 +: 16];
            end
        end
    endgenerate

    assign s2_ld0_any_hit = |s2_ld0_hit_vec;
    assign s2_ld1_any_hit = |s2_ld1_hit_vec;

    always_comb begin
        s2_ld0_data_mux = '0;
        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
            s2_ld0_data_mux = s2_ld0_data_mux | ({p_bus_w{s2_ld0_hit_vec[w]}} & s2_ld0_way_data[w]);
        end
    end

    always_comb begin
        s2_ld1_data_mux = '0;
        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
            s2_ld1_data_mux = s2_ld1_data_mux | ({p_bus_w{s2_ld1_hit_vec[w]}} & s2_ld1_way_data[w]);
        end
    end

    // Byte-wise forwarding overlay from draining store (st_data_q / st_mask_q
    // are guaranteed stable across MEM1->MEM2 whenever st_cache_hazard was set).
    genvar g_fb;
    generate
        for (g_fb = 0; g_fb < 8; g_fb = g_fb + 1) begin : g_st_fwd_mux
            assign s2_ld0_data_fwd[g_fb*8 +: 8] =
                (s2_ld0_st_fwd_q && st_mask_q[g_fb]) ? st_data_q[g_fb*8 +: 8]
                                                     : s2_ld0_data_mux[g_fb*8 +: 8];
            assign s2_ld1_data_fwd[g_fb*8 +: 8] =
                (s2_ld1_st_fwd_q && st_mask_q[g_fb]) ? st_data_q[g_fb*8 +: 8]
                                                     : s2_ld1_data_mux[g_fb*8 +: 8];
        end
    endgenerate

    assign o_ld0_s2_valid         = s2_ld0_valid_q;
    assign o_ld0_s2_bank_conflict = s2_ld0_valid_q && s2_ld0_conflict_q;
    assign o_ld0_s2_is_mmio       = s2_ld0_valid_q && s2_ld0_is_mmio_q;
    assign o_ld0_s2_hit           = s2_ld0_valid_q && (!s2_ld0_conflict_q) && (!s2_ld0_is_mmio_q) && s2_ld0_any_hit;
    assign o_ld0_s2_miss          = s2_ld0_valid_q && (!s2_ld0_conflict_q) && (!s2_ld0_is_mmio_q) && (!s2_ld0_any_hit);
    assign o_ld0_s2_data          = s2_ld0_data_fwd;

    assign o_ld1_s2_valid         = s2_ld1_valid_q;
    assign o_ld1_s2_bank_conflict = s2_ld1_valid_q && s2_ld1_conflict_q;
    assign o_ld1_s2_is_mmio       = s2_ld1_valid_q && s2_ld1_is_mmio_q;
    assign o_ld1_s2_hit           = s2_ld1_valid_q && (!s2_ld1_conflict_q) && (!s2_ld1_is_mmio_q) && s2_ld1_any_hit;
    assign o_ld1_s2_miss          = s2_ld1_valid_q && (!s2_ld1_conflict_q) && (!s2_ld1_is_mmio_q) && (!s2_ld1_any_hit);
    assign o_ld1_s2_data          = s2_ld1_data_fwd;

    assign o_mmio_ld_resp_valid        = mmio_resp_valid_q;
    assign o_mmio_ld_resp_data         = mmio_resp_data_q;
    assign o_mmio_ld_resp_tag          = mmio_resp_tag_q;
    assign o_mmio_ld_resp_rd           = mmio_resp_rd_q;
    assign o_mmio_ld_resp_rd_we        = mmio_resp_rd_we_q;
    assign o_mmio_ld_resp_byte_offset  = mmio_resp_byte_offset_q;
    assign o_mmio_ld_resp_mem_size     = mmio_resp_size_q;
    assign o_mmio_ld_resp_mem_unsigned = mmio_resp_unsigned_q;
    assign o_mmio_ld_resp_err          = mmio_resp_err_q;

endmodule

`default_nettype wire
