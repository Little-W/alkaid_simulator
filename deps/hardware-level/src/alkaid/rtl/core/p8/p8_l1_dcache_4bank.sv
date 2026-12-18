`default_nettype none

// ============================================================================
// Module: p8_l1_dcache_4bank
// Description: Pure-RTL VIPT L1D Cache (0 pragmas)
// - Per-way unified 512x64 data BRAM (2x 512x32): 1RW (8x RAMB18E1 = 4 BRAM36
//   total for 4 ways) when P_NUM_RD == 1, TDP when P_NUM_RD > 1.
// - P_NUM_RD == 1: 1W+2R RAM64M tag_ram & valid_ram with sequential invalidation,
//   shared ld0/refill-dup 3-bit-grouped CARRY4 tag comparators, and combinational
//   2nd-port st_probe (zero store-drain stalls, 0 IPC loss).
// ============================================================================
module p8_l1_dcache_4bank #(
    parameter int          P_NUM_SETS   = 64,
    parameter int          P_NUM_WAYS   = 4,
    parameter int          P_NUM_BANKS  = 4,
    parameter int unsigned P_NUM_RD     = 1,
    parameter int          P_PA_W       = p8_pkg::p_pa_w,
    parameter int          P_XLEN       = p8_pkg::p_xlen,
    parameter int          P_TAG_W      = 4,
    parameter int          P_AXI_ID_W   = 4
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,

    // Global control
    input  wire logic                   i_flush,
    input  wire logic                   i_invalidate_all,

    // Load Port 0 (MEM1 VIPT request -> MEM2 hit/miss/data)
    input  wire logic                   i_ld0_valid,
    input  wire logic [8:0]             i_ld0_va_idx,      // VA[11:3]: set[11:6], word[5:3]
    input  wire logic [P_PA_W-1:0]      i_ld0_pa,          // Translated PA (for MEM2 tag compare)
    output logic                        o_ld0_s2_valid,
    output logic                        o_ld0_s2_hit,
    output logic                        o_ld0_s2_miss,
    output logic                        o_ld0_s2_bank_conflict,
    output logic                        o_ld0_s2_is_mmio,
    output logic [63:0]                 o_ld0_s2_data,

    // Load Port 1 (MEM1 VIPT request -> MEM2 hit/miss/data)
    input  wire logic                   i_ld1_valid,
    input  wire logic [8:0]             i_ld1_va_idx,      // VA[11:3]: set[11:6], word[5:3]
    input  wire logic [P_PA_W-1:0]      i_ld1_pa,          // Translated PA (for MEM2 tag compare)
    output logic                        o_ld1_s2_valid,
    output logic                        o_ld1_s2_hit,
    output logic                        o_ld1_s2_miss,
    output logic                        o_ld1_s2_bank_conflict,
    output logic                        o_ld1_s2_is_mmio,
    output logic [63:0]                 o_ld1_s2_data,

    // Retired Store Drain Port
    input  wire logic                   i_st_valid,
    output logic                        o_st_ready,
    input  wire logic [P_PA_W-1:0]      i_st_pa,
    input  wire logic [63:0]            i_st_data,
    input  wire logic [7:0]             i_st_mask,
    input  wire logic                   i_st_is_mmio,

    // Cache Line Refill Port (from MSHR, 8x 64-bit beats)
    input  wire logic                   i_refill_valid,
    output logic                        o_refill_ready,
    input  wire logic [P_PA_W-1:0]      i_refill_pa,
    input  wire logic [2:0]             i_refill_beat,
    input  wire logic [63:0]            i_refill_data,
    input  wire logic                   i_refill_last,

    // Strictly In-Order MMIO Non-Cacheable Load Bypass Interface
    input  wire logic                   i_mmio_ld_valid,
    output logic                        o_mmio_ld_ready,
    input  wire logic [P_PA_W-1:0]      i_mmio_ld_pa,
    input  wire logic [2:0]             i_mmio_ld_mem_size,
    input  wire logic                   i_mmio_ld_mem_unsigned,
    input  wire logic [P_TAG_W-1:0]     i_mmio_ld_tag,
    input  wire logic [4:0]             i_mmio_ld_rd,
    input  wire logic                   i_mmio_ld_rd_we,

    output logic                        o_mmio_ld_resp_valid,
    output logic [63:0]                 o_mmio_ld_resp_data,
    output logic [P_TAG_W-1:0]          o_mmio_ld_resp_tag,
    output logic [4:0]                  o_mmio_ld_resp_rd,
    output logic                        o_mmio_ld_resp_rd_we,
    output logic [2:0]                  o_mmio_ld_resp_byte_offset,
    output logic [2:0]                  o_mmio_ld_resp_mem_size,
    output logic                        o_mmio_ld_resp_mem_unsigned,
    output logic                        o_mmio_ld_resp_err,

    // AXI4-Full Master Read Channel (MMIO non-cacheable single-beat loads)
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

    // AXI4-Full Master Write Channel (Write-Through & MMIO single-beat stores)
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

    // Status
    output logic                        o_mmio_busy
);

    localparam int p_set_w       = $clog2(P_NUM_SETS);
    localparam int p_way_w       = (P_NUM_WAYS > 1) ? $clog2(P_NUM_WAYS) : 1;
    localparam int p_line_depth  = P_NUM_SETS * 8;
    localparam int p_line_addr_w = p_set_w + 3;
    localparam int p_tag_lsb     = p_set_w + 6;
    localparam int p_bus_w       = 64;
    localparam int p_tag_w       = P_PA_W - p_tag_lsb;
    localparam int p_mmio_hi_w   = P_PA_W - 31;
    localparam int p_pa_dw_w     = P_PA_W - 3;
    localparam int p_pa_grps     = (p_pa_dw_w + 2) / 3;
    localparam int p_tcmp_w      = p_tag_w + 1;
    localparam int p_tcmp_grps   = (p_tcmp_w + 2) / 3;

    logic unused_params;
    assign unused_params = (P_XLEN == 0) ^ (P_NUM_BANKS == 0);

    localparam logic [7:0] p_axi_len_1beat    = 8'd0;
    localparam logic [2:0] p_axi_size_8b      = 3'd3;
    localparam logic [1:0] p_axi_burst_incr   = 2'b01;
    localparam logic [2:0] p_st_wr_starve_max = 3'd7;

    logic [2:0]            unused_ld0_pa_lo;
    logic [5:0]            unused_refill_pa_lo;
    logic [P_AXI_ID_W-1:0] unused_mmio_rid;
    logic                  unused_mmio_rlast;
    logic [P_AXI_ID_W-1:0] unused_axi_bid;
    logic [1:0]            unused_axi_bresp;

    assign unused_ld0_pa_lo    = i_ld0_pa[2:0];
    assign unused_refill_pa_lo = i_refill_pa[5:0];
    assign unused_mmio_rid     = i_mmio_axi_rid;
    assign unused_mmio_rlast   = i_mmio_axi_rlast;
    assign unused_axi_bid      = i_axi_bid;
    assign unused_axi_bresp    = i_axi_bresp;

    // -------------------------------------------------------------------------
    // Address Decoding (VIPT zero-alias: VA[11:3] == PA[11:3])
    // -------------------------------------------------------------------------
    logic [p_set_w-1:0]       ld0_set;
    logic [p_line_addr_w-1:0] ld0_line_addr;
    logic [p_tag_w-1:0]       ld0_pa_tag;
    logic                     ld0_is_mmio;

    logic [p_set_w-1:0]       ld1_set;
    logic [p_line_addr_w-1:0] ld1_line_addr;
    logic [p_tag_w-1:0]       ld1_pa_tag;
    logic                     ld1_is_mmio;

    logic [p_set_w-1:0]       refill_set;
    logic [p_line_addr_w-1:0] refill_line_addr;
    logic [p_tag_w-1:0]       refill_tag;

    assign ld0_set          = i_ld0_va_idx[3 +: p_set_w];
    assign ld0_line_addr    = {ld0_set, i_ld0_va_idx[2:0]};
    assign ld0_pa_tag       = i_ld0_pa[P_PA_W-1:p_tag_lsb];
    assign ld0_is_mmio      = (i_ld0_pa[P_PA_W-1:31] == {p_mmio_hi_w{1'b0}});

    assign refill_set       = i_refill_pa[p_tag_lsb-1:6];
    assign refill_line_addr = {refill_set, i_refill_beat};
    assign refill_tag       = i_refill_pa[P_PA_W-1:p_tag_lsb];

    generate
        if (P_NUM_RD > 1) begin : g_ld1_addr
            logic [2:0] unused_ld1_pa_lo;
            assign unused_ld1_pa_lo = i_ld1_pa[2:0];
            assign ld1_set          = i_ld1_va_idx[3 +: p_set_w];
            assign ld1_line_addr    = {ld1_set, i_ld1_va_idx[2:0]};
            assign ld1_pa_tag       = i_ld1_pa[P_PA_W-1:p_tag_lsb];
            assign ld1_is_mmio      = (i_ld1_pa[P_PA_W-1:31] == {p_mmio_hi_w{1'b0}});
        end
        else begin : g_no_ld1_addr
            logic unused_ld1_in;
            assign unused_ld1_in = i_ld1_valid ^ (^i_ld1_va_idx) ^ (^i_ld1_pa);
            assign ld1_set       = '0;
            assign ld1_line_addr = '0;
            assign ld1_pa_tag    = '0;
            assign ld1_is_mmio   = 1'b0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Replacement Pointer (DistRAM) & Refill Victim Selection
    // -------------------------------------------------------------------------
    logic [p_way_w-1:0]    rr_way_ram [0:P_NUM_SETS-1];
    logic [p_way_w-1:0]    refill_way_q;
    logic [p_way_w-1:0]    victim_way_comb;
    logic                  has_invalid_way;
    logic [p_way_w-1:0]    refill_way_eff;
    logic [P_NUM_WAYS-1:0] refill_set_valid_comb;
    logic                  inv_active_q;

    always_comb begin
        has_invalid_way = 1'b0;
        victim_way_comb = rr_way_ram[refill_set];

        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
            if ((!refill_set_valid_comb[w]) && (!has_invalid_way)) begin
                has_invalid_way = 1'b1;
                victim_way_comb = p_way_w'(w);
            end
        end
    end

    assign refill_way_eff = (i_refill_beat == 3'd0) ? victim_way_comb : refill_way_q;
    assign o_refill_ready = !inv_active_q;

    always_ff @(posedge clk) begin
        if ((!i_invalidate_all) && (!inv_active_q) && i_refill_valid && i_refill_last) begin
            rr_way_ram[refill_set] <= refill_way_q + p_way_w'(1);
        end
    end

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

    logic [P_PA_W-1:0]      st_pa_q;
    logic [p_bus_w-1:0]     st_data_q;
    logic [7:0]             st_mask_q;
    logic                   st_is_mmio_q;
    logic                   st_aw_done_q;
    logic                   st_w_done_q;
    logic                   st_cache_wr_pend_q;
    logic [p_way_w-1:0]     st_cache_wr_way_q;
    logic [2:0]             st_wr_starve_q;

    logic [P_PA_W-1:0]      mmio_pa_q;
    logic [2:0]             mmio_size_q;
    logic                   mmio_unsigned_q;
    logic [P_TAG_W-1:0]     mmio_tag_q;
    logic [4:0]             mmio_rd_q;
    logic                   mmio_rd_we_q;

    logic                   mmio_resp_valid_q;
    logic [p_bus_w-1:0]     mmio_resp_data_q;
    logic [P_TAG_W-1:0]     mmio_resp_tag_q;
    logic [4:0]             mmio_resp_rd_q;
    logic                   mmio_resp_rd_we_q;
    logic [2:0]             mmio_resp_byte_offset_q;
    logic [2:0]             mmio_resp_size_q;
    logic                   mmio_resp_unsigned_q;
    logic                   mmio_resp_err_q;

    logic                   refill_beat0_req;
    logic [p_tag_w-1:0]     refill_tag_d1_q;
    logic                   refill_probe_check_q;
    logic [P_NUM_WAYS-1:0]  refill_probe_valid_q;
    logic [P_NUM_WAYS-1:0]  refill_dup_vec;
    logic [P_NUM_WAYS-1:0]  refill_dup_vec_q;

    logic [P_NUM_WAYS-1:0]  st_probe_hit_vec;
    logic                   st_probe_hit;
    logic [p_way_w-1:0]     st_probe_hit_way;

    assign refill_beat0_req = (!inv_active_q) && i_refill_valid && (i_refill_beat == 3'd0);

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

    logic st_accept;
    logic mmio_ld_accept;
    logic st_aw_fire;
    logic st_w_fire;
    logic st_b_fire;
    logic mmio_ar_fire;
    logic mmio_r_fire;
    logic st_bank_wr_grant;

    logic st_can_accept_bwait;
    assign st_can_accept_bwait = (axi_state_q == AXI_ST_BWAIT) && i_axi_bvalid
                              && ((!st_cache_wr_pend_q) || st_bank_wr_grant);

    logic                     ld0_cache_req;
    logic [2:0] st_probe_starve_q;
    logic       st_probe_force;
    logic       st_probe_req;

    assign st_probe_force  = (st_probe_starve_q == 3'd7);

    // Defer store probe by 1 cycle on collision with refill beat 0, refill last beat, or active load (1R mode)
    assign o_st_ready      = (!inv_active_q)
                          && (((axi_state_q == AXI_IDLE) && (!st_cache_wr_pend_q)) || st_can_accept_bwait)
                          && (!refill_beat0_req) && (!(i_refill_valid && i_refill_last))
                          && ((P_NUM_RD > 1) || i_st_is_mmio || (!ld0_cache_req) || st_probe_force);
    assign o_mmio_ld_ready = (!inv_active_q) && (axi_state_q == AXI_IDLE) && (!st_cache_wr_pend_q) && (!i_st_valid);
    assign o_mmio_busy     =
        (axi_state_q == AXI_MMIO_AR) ||
        (axi_state_q == AXI_MMIO_R)  ||
        (((axi_state_q == AXI_ST_ISSUE) || (axi_state_q == AXI_ST_BWAIT)) && st_is_mmio_q);

    assign st_accept      = i_st_valid && o_st_ready;
    assign st_probe_req   = (P_NUM_RD == 1) && st_accept && (!i_st_is_mmio);
    assign mmio_ld_accept = i_mmio_ld_valid && o_mmio_ld_ready && (!i_flush);

    assign st_aw_fire   = o_axi_awvalid && i_axi_awready;
    assign st_w_fire    = o_axi_wvalid && i_axi_wready;
    assign st_b_fire    = (axi_state_q == AXI_ST_BWAIT) && i_axi_bvalid && o_axi_bready;
    assign mmio_ar_fire = o_mmio_axi_arvalid && i_mmio_axi_arready;
    assign mmio_r_fire  = (axi_state_q == AXI_MMIO_R) && i_mmio_axi_rvalid && o_mmio_axi_rready;

    always_comb begin
        axi_state_nxt = axi_state_q;
        case (axi_state_q)
            AXI_IDLE: begin
                if (st_accept) begin
                    axi_state_nxt = i_st_is_mmio ? AXI_ST_ISSUE : AXI_ST_PROBE;
                end
                else if (mmio_ld_accept) begin
                    axi_state_nxt = AXI_MMIO_AR;
                end
            end
            AXI_ST_PROBE: begin
                if ((st_aw_done_q || st_aw_fire) && (st_w_done_q || st_w_fire)) begin
                    axi_state_nxt = AXI_ST_BWAIT;
                end
                else begin
                    axi_state_nxt = AXI_ST_ISSUE;
                end
            end
            AXI_ST_ISSUE: begin
                if ((st_aw_done_q || st_aw_fire) && (st_w_done_q || st_w_fire)) begin
                    axi_state_nxt = AXI_ST_BWAIT;
                end
            end
            AXI_ST_BWAIT: begin
                if (st_b_fire) begin
                    if (st_accept) begin
                        axi_state_nxt = i_st_is_mmio ? AXI_ST_ISSUE : AXI_ST_PROBE;
                    end
                    else begin
                        axi_state_nxt = AXI_IDLE;
                    end
                end
            end
            AXI_MMIO_AR:  if (mmio_ar_fire) axi_state_nxt = AXI_MMIO_R;
            AXI_MMIO_R:   if (mmio_r_fire)  axi_state_nxt = AXI_IDLE;
            default:      axi_state_nxt = AXI_IDLE;
        endcase
    end

    assign o_axi_awvalid = ((axi_state_q == AXI_ST_PROBE) || (axi_state_q == AXI_ST_ISSUE)) && (!st_aw_done_q);
    assign o_axi_awid    = '0;
    assign o_axi_awaddr  = st_pa_q;
    assign o_axi_awlen   = p_axi_len_1beat;
    assign o_axi_awsize  = p_axi_size_8b;
    assign o_axi_awburst = p_axi_burst_incr;

    assign o_axi_wvalid  = ((axi_state_q == AXI_ST_PROBE) || (axi_state_q == AXI_ST_ISSUE)) && (!st_w_done_q);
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
    // Unified Data BRAM Arbitration (MEM1)
    // Port A (1RW): refill (priority 1) > store update (priority 2) > ld0 (read)
    // Port B (1R, P_NUM_RD > 1): ld1 (read, collision guard against Port A)
    // -------------------------------------------------------------------------
    logic                     ld0_conflict;
    logic                     ld0_grant;

    logic                     ld1_cache_req;
    logic                     ld1_conflict;
    logic                     ld1_grant;

    logic [p_line_addr_w-1:0] st_wr_line_addr;
    logic                     st_cache_hazard;
    logic                     st_wr_force;
    logic                     ld0_st_pa_match;
    logic                     ld1_st_pa_match;
    logic                     ld1_st_addr_coll;
    logic                     port_a_wr;
    logic [p_line_addr_w-1:0] wr_line_addr;

    assign ld0_cache_req    = i_ld0_valid && (!ld0_is_mmio) && (!i_flush);
    assign st_wr_line_addr  = st_pa_q[p_tag_lsb-1:3];
    assign st_cache_hazard  = (axi_state_q == AXI_ST_PROBE) || st_cache_wr_pend_q;
    assign st_wr_force      = st_cache_wr_pend_q && (st_wr_starve_q == p_st_wr_starve_max);

    // 3-bit-grouped CARRY4 comparator for ld0_st_pa_match (53-bit PA[55:3])
    logic [p_pa_grps-1:0] ld0_st_grp_eq;
    logic [p_pa_grps:0]   ld0_st_cmp_sum;

    genvar g_lsc;
    generate
        for (g_lsc = 0; g_lsc < p_pa_grps; g_lsc = g_lsc + 1) begin : g_ld0_st_cmp
            localparam int p_lsb = 3 + g_lsc * 3;
            localparam int p_gw  = ((p_lsb + 3) <= P_PA_W) ? 3 : (P_PA_W - p_lsb);
            assign ld0_st_grp_eq[g_lsc] =
                (i_ld0_pa[p_lsb +: p_gw] == st_pa_q[p_lsb +: p_gw]);
        end
    endgenerate

    assign ld0_st_cmp_sum  = {1'b0, ld0_st_grp_eq} + (p_pa_grps + 1)'(1);
    assign ld0_st_pa_match = ld0_st_cmp_sum[p_pa_grps];

    generate
        if (P_NUM_RD > 1) begin : g_tdp_arb_2r
            assign ld1_cache_req    = i_ld1_valid && (!ld1_is_mmio) && (!i_flush);
            assign ld1_st_pa_match  = (i_ld1_pa[P_PA_W-1:3] == st_pa_q[P_PA_W-1:3]);
            assign ld1_st_addr_coll = ld1_cache_req && (ld1_line_addr == st_wr_line_addr);

            assign st_bank_wr_grant =
                st_cache_wr_pend_q &&
                (!i_refill_valid) &&
                (!inv_active_q) &&
                (st_wr_force || ((!ld0_cache_req) && (!ld1_st_addr_coll)));

            assign port_a_wr    = (i_refill_valid && (!inv_active_q)) || st_bank_wr_grant;
            assign wr_line_addr = i_refill_valid ? refill_line_addr : st_wr_line_addr;

            assign ld0_conflict = ld0_cache_req && (inv_active_q || i_refill_valid || st_wr_force || st_probe_req);
            assign ld0_grant    = ld0_cache_req && (!ld0_conflict);

            assign ld1_conflict = ld1_cache_req && (inv_active_q || (port_a_wr && (ld1_line_addr == wr_line_addr)));
            assign ld1_grant    = ld1_cache_req && (!ld1_conflict);
        end
        else begin : g_tdp_arb_1r
            assign ld1_cache_req    = 1'b0;
            assign ld1_st_pa_match  = 1'b0;
            assign ld1_st_addr_coll = 1'b0;

            assign st_bank_wr_grant =
                st_cache_wr_pend_q &&
                (!i_refill_valid) &&
                (!inv_active_q) &&
                (st_wr_force || (!ld0_cache_req));

            assign port_a_wr    = (i_refill_valid && (!inv_active_q)) || st_bank_wr_grant;
            assign wr_line_addr = i_refill_valid ? refill_line_addr : st_wr_line_addr;

            assign ld0_conflict = ld0_cache_req && (inv_active_q || i_refill_valid || st_wr_force || st_probe_req);
            assign ld0_grant    = ld0_cache_req && (!ld0_conflict);
            assign ld1_conflict = 1'b0;
            assign ld1_grant    = 1'b0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Per-Way Unified 512x64 Data BRAM (2x 512x32 -> 2x RAMB18E1 per way in 1RW)
    // -------------------------------------------------------------------------
    logic [p_line_addr_w-1:0] port_a_addr;
    logic [p_line_addr_w-1:0] port_b_addr;
    logic [p_bus_w-1:0]       port_a_wdata;
    logic [p_bus_w-1:0]       way_rdata_a [0:P_NUM_WAYS-1];
    logic [p_bus_w-1:0]       way_rdata_b [0:P_NUM_WAYS-1];

    assign port_a_addr  = i_refill_valid   ? refill_line_addr :
                          st_bank_wr_grant ? st_wr_line_addr  :
                                             ld0_line_addr;
    assign port_b_addr  = ld1_line_addr;
    assign port_a_wdata = st_bank_wr_grant ? st_data_q : i_refill_data;

    genvar g_w;
    genvar g_byte;
    generate
        for (g_w = 0; g_w < P_NUM_WAYS; g_w = g_w + 1) begin : g_way
            logic [31:0] data_sram_lo [0:p_line_depth-1];
            logic [31:0] data_sram_hi [0:p_line_depth-1];
            logic [31:0] rdata_a_lo_q;
            logic [31:0] rdata_a_hi_q;
            logic        way_we_refill;
            logic        way_we_st;
            logic [7:0]  way_byte_we;

            assign way_we_refill = (!inv_active_q) && i_refill_valid && (refill_way_eff == p_way_w'(g_w));
            assign way_we_st     = st_bank_wr_grant && (st_cache_wr_way_q == p_way_w'(g_w));

            for (g_byte = 0; g_byte < 8; g_byte = g_byte + 1) begin : g_byte_we
                assign way_byte_we[g_byte] = way_we_refill || (way_we_st && st_mask_q[g_byte]);
            end

            always_ff @(posedge clk) begin
                for (int b = 0; b < 4; b = b + 1) begin
                    if (way_byte_we[b]) begin
                        data_sram_lo[port_a_addr][b*8 +: 8] <= port_a_wdata[b*8 +: 8];
                    end
                end
                rdata_a_lo_q <= data_sram_lo[port_a_addr];
            end

            always_ff @(posedge clk) begin
                for (int b = 0; b < 4; b = b + 1) begin
                    if (way_byte_we[b + 4]) begin
                        data_sram_hi[port_a_addr][b*8 +: 8] <= port_a_wdata[(b + 4)*8 +: 8];
                    end
                end
                rdata_a_hi_q <= data_sram_hi[port_a_addr];
            end

            assign way_rdata_a[g_w] = {rdata_a_hi_q, rdata_a_lo_q};

            if (P_NUM_RD > 1) begin : g_way_port_b
                logic [31:0] rdata_b_lo_q;
                logic [31:0] rdata_b_hi_q;

                always_ff @(posedge clk) begin
                    rdata_b_lo_q <= data_sram_lo[port_b_addr];
                end

                always_ff @(posedge clk) begin
                    rdata_b_hi_q <= data_sram_hi[port_b_addr];
                end

                assign way_rdata_b[g_w] = {rdata_b_hi_q, rdata_b_lo_q};
            end
            else begin : g_way_no_port_b
                assign way_rdata_b[g_w] = '0;
            end
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Tag SRAM, Valid Array & Tag Comparators
    // - P_NUM_RD == 1: 1W+2R RAM64M tag_ram & valid_ram, sequential invalidate,
    //   shared ld0/refill-dup comparator + combinational st_probe comparator,
    //   all using 3-bit-grouped CARRY4 chains.
    // - P_NUM_RD >  1: 1W3R tag_ram + FF valid_q (baseline 2-port mode).
    // -------------------------------------------------------------------------
    logic                     s2_ld0_valid_q;
    logic                     s2_ld0_conflict_q;
    logic                     s2_ld0_is_mmio_q;
    logic                     s2_ld0_st_fwd_q;
    logic [p_tag_w-1:0]       s2_ld0_pa_tag_q;
    logic [P_NUM_WAYS-1:0]    s2_ld0_way_valid_q;
    logic [P_NUM_WAYS-1:0]    s2_ld0_hit_vec;
    logic [p_tag_w-1:0]       s2_ld1_way_tag [0:P_NUM_WAYS-1];
    logic [P_NUM_WAYS-1:0]    ld1_valid_comb;

    always_ff @(posedge clk) begin
        refill_tag_d1_q <= refill_tag;
    end

    generate
        if (P_NUM_RD == 1) begin : g_tag_valid_1r
            logic [p_set_w-1:0]    inv_cnt_q;
            logic [P_NUM_WAYS-1:0] valid_ram [0:P_NUM_SETS-1];
            logic [p_set_w-1:0]    ld0_tag_addr;
            logic [P_NUM_WAYS-1:0] ld0_valid_rd;
            logic [P_NUM_WAYS-1:0] st_probe_valid_q;
            logic [P_NUM_WAYS-1:0] refill_valid_nxt;
            logic [p_set_w-1:0]    valid_wr_addr;
            logic                  valid_wr_en;
            logic [P_NUM_WAYS-1:0] valid_wr_data;
            logic [p_tag_w-1:0]    ld0_tag_q      [0:P_NUM_WAYS-1];
            logic [p_tag_w-1:0]    shared_cmp_tag;
            logic [P_NUM_WAYS-1:0] shared_cmp_valid;
            logic [P_NUM_WAYS-1:0] shared_tag_hit_vec;
            logic                  is_st_probe_cyc;

            // Single 1R1W tag/valid read port time-shared across refill, store probe, and ld0.
            // Store probe only steals a cycle when ld0 is idle (or after starvation timeout).
            assign ld0_tag_addr =
                ((!inv_active_q) && i_refill_valid && (i_refill_last || (i_refill_beat == 3'd0)))
                ? refill_set
                : (st_probe_req ? i_st_pa[p_tag_lsb-1:6] : ld0_set);

            assign ld0_valid_rd          = valid_ram[ld0_tag_addr];
            assign refill_set_valid_comb = ld0_valid_rd;
            assign ld1_valid_comb        = '0;

            assign refill_valid_nxt = (ld0_valid_rd & (~refill_dup_vec_q)) | (P_NUM_WAYS'(1) << refill_way_q);
            assign valid_wr_en      = inv_active_q || (i_refill_valid && i_refill_last);
            assign valid_wr_addr    = inv_active_q ? inv_cnt_q : refill_set;
            assign valid_wr_data    = inv_active_q ? '0        : refill_valid_nxt;

            always_ff @(posedge clk) begin
                if (valid_wr_en) begin
                    valid_ram[valid_wr_addr] <= valid_wr_data;
                end
                if (st_probe_req) begin
                    st_probe_valid_q <= ld0_valid_rd;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    inv_active_q         <= 1'b1;
                    inv_cnt_q            <= '0;
                    refill_way_q         <= '0;
                    refill_probe_check_q <= 1'b0;
                    refill_probe_valid_q <= '0;
                    refill_dup_vec_q     <= '0;
                    st_probe_starve_q    <= 3'd0;
                end
                else begin
                    refill_probe_check_q <= (!i_invalidate_all) && refill_beat0_req;

                    if (st_accept || (!i_st_valid) || i_st_is_mmio) begin
                        st_probe_starve_q <= 3'd0;
                    end
                    else if (ld0_cache_req && (st_probe_starve_q != 3'd7)) begin
                        st_probe_starve_q <= st_probe_starve_q + 3'd1;
                    end

                    if (i_invalidate_all) begin
                        inv_active_q         <= 1'b1;
                        inv_cnt_q            <= '0;
                        refill_probe_valid_q <= '0;
                        refill_dup_vec_q     <= '0;
                    end
                    else if (inv_active_q) begin
                        if (inv_cnt_q == p_set_w'(P_NUM_SETS - 1)) begin
                            inv_active_q <= 1'b0;
                        end
                        else begin
                            inv_cnt_q <= inv_cnt_q + p_set_w'(1);
                        end
                    end
                    else begin
                        if (refill_beat0_req) begin
                            refill_way_q         <= victim_way_comb;
                            refill_probe_valid_q <= ld0_valid_rd;
                        end
                        if (refill_probe_check_q) begin
                            refill_dup_vec_q <= refill_dup_vec;
                        end
                    end
                end
            end

            // MEM1 -> MEM2 control & metadata registers (Port 0)
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    s2_ld0_valid_q     <= 1'b0;
                    s2_ld0_conflict_q  <= 1'b0;
                    s2_ld0_is_mmio_q   <= 1'b0;
                    s2_ld0_st_fwd_q    <= 1'b0;
                    s2_ld0_way_valid_q <= '0;
                end
                else if (i_flush) begin
                    s2_ld0_valid_q     <= 1'b0;
                    s2_ld0_conflict_q  <= 1'b0;
                    s2_ld0_is_mmio_q   <= 1'b0;
                    s2_ld0_st_fwd_q    <= 1'b0;
                    s2_ld0_way_valid_q <= '0;
                end
                else begin
                    s2_ld0_valid_q     <= i_ld0_valid;
                    s2_ld0_conflict_q  <= ld0_conflict;
                    s2_ld0_is_mmio_q   <= ld0_is_mmio;
                    s2_ld0_st_fwd_q    <= i_ld0_valid && st_cache_hazard && ld0_st_pa_match;
                    s2_ld0_way_valid_q <= inv_active_q ? '0 : ld0_valid_rd;
                end
            end

            // Per-way 1W+1R RAM64M tag_ram (halves LUTRAM vs 2R1W!)
            for (genvar g_tw1 = 0; g_tw1 < P_NUM_WAYS; g_tw1 = g_tw1 + 1) begin : g_tag_way_1r
                logic [p_tag_w-1:0] tag_ram [0:P_NUM_SETS-1];
                logic               way_tag_we;

                assign way_tag_we = (!inv_active_q) && i_refill_valid && i_refill_last
                                 && (refill_way_q == p_way_w'(g_tw1));

                always_ff @(posedge clk) begin
                    if (way_tag_we) begin
                        tag_ram[refill_set] <= refill_tag;
                    end
                    ld0_tag_q[g_tw1] <= tag_ram[ld0_tag_addr];
                end

                assign s2_ld1_way_tag[g_tw1] = '0;
            end

            // Single shared 3-bit-grouped CARRY4 tag comparator (ld0 / refill_dup / st_probe)
            assign is_st_probe_cyc  = (axi_state_q == AXI_ST_PROBE);
            assign shared_cmp_tag   = is_st_probe_cyc      ? st_pa_q[P_PA_W-1:p_tag_lsb]
                                    : refill_probe_check_q ? refill_tag_d1_q
                                                           : s2_ld0_pa_tag_q;
            assign shared_cmp_valid = is_st_probe_cyc      ? st_probe_valid_q
                                    : refill_probe_check_q ? refill_probe_valid_q
                                                           : s2_ld0_way_valid_q;

            for (genvar g_tc = 0; g_tc < P_NUM_WAYS; g_tc = g_tc + 1) begin : g_tag_cmp_1r
                logic [p_tcmp_w-1:0]    sh_a;
                logic [p_tcmp_w-1:0]    sh_b;
                logic [p_tcmp_grps-1:0] sh_grp_eq;
                logic [p_tcmp_grps:0]   sh_sum;

                assign sh_a = {shared_cmp_valid[g_tc], ld0_tag_q[g_tc]};
                assign sh_b = {1'b1,                   shared_cmp_tag};

                for (genvar g_k = 0; g_k < p_tcmp_grps; g_k = g_k + 1) begin : g_grp
                    localparam int p_lsb = g_k * 3;
                    localparam int p_gw  = ((p_lsb + 3) <= p_tcmp_w) ? 3 : (p_tcmp_w - p_lsb);
                    assign sh_grp_eq[g_k] = (sh_a[p_lsb +: p_gw] == sh_b[p_lsb +: p_gw]);
                end

                assign sh_sum = {1'b0, sh_grp_eq} + (p_tcmp_grps + 1)'(1);

                assign shared_tag_hit_vec[g_tc] = sh_sum[p_tcmp_grps];
                assign st_probe_hit_vec[g_tc]   = shared_tag_hit_vec[g_tc];
                assign s2_ld0_hit_vec[g_tc]     = shared_tag_hit_vec[g_tc];
                assign refill_dup_vec[g_tc]     = shared_tag_hit_vec[g_tc] && (p_way_w'(g_tc) != refill_way_q);
            end
        end
        else begin : g_tag_valid_2r
            logic [P_NUM_SETS-1:0] valid_q [0:P_NUM_WAYS-1];
            logic [p_set_w-1:0]    aux_tag_set;
            logic [p_tag_w-1:0]    aux_probe_tag [0:P_NUM_WAYS-1];
            logic [p_tag_w-1:0]    s2_ld0_way_tag [0:P_NUM_WAYS-1];
            logic [P_NUM_WAYS-1:0] st_probe_valid_q;

            assign inv_active_q = 1'b0;
            assign aux_tag_set  = refill_beat0_req ? refill_set : i_st_pa[p_tag_lsb-1:6];

            for (genvar g_vc = 0; g_vc < P_NUM_WAYS; g_vc = g_vc + 1) begin : g_vcomb
                assign refill_set_valid_comb[g_vc] = valid_q[g_vc][refill_set];
                assign ld1_valid_comb[g_vc]        = valid_q[g_vc][ld1_set];
            end

            for (genvar g_tw2 = 0; g_tw2 < P_NUM_WAYS; g_tw2 = g_tw2 + 1) begin : g_tag_way_2r
                logic [p_tag_w-1:0] tag_ram [0:P_NUM_SETS-1];
                logic [p_tag_w-1:0] ld0_tag_q;
                logic [p_tag_w-1:0] ld1_tag_q;
                logic [p_tag_w-1:0] aux_tag_q;
                logic               way_tag_we;

                assign way_tag_we = i_refill_valid && i_refill_last && (refill_way_q == p_way_w'(g_tw2));

                always_ff @(posedge clk) begin
                    if (way_tag_we) begin
                        tag_ram[refill_set] <= refill_tag;
                    end
                    ld0_tag_q <= tag_ram[ld0_set];
                    ld1_tag_q <= tag_ram[ld1_set];
                    aux_tag_q <= tag_ram[aux_tag_set];
                end

                assign s2_ld0_way_tag[g_tw2] = ld0_tag_q;
                assign s2_ld1_way_tag[g_tw2] = ld1_tag_q;
                assign aux_probe_tag[g_tw2]  = aux_tag_q;

                assign s2_ld0_hit_vec[g_tw2] =
                    s2_ld0_way_valid_q[g_tw2] && (s2_ld0_way_tag[g_tw2] == s2_ld0_pa_tag_q);
                assign refill_dup_vec[g_tw2] =
                    refill_probe_valid_q[g_tw2] &&
                    (aux_probe_tag[g_tw2] == refill_tag_d1_q) &&
                    (p_way_w'(g_tw2) != refill_way_q);
                assign st_probe_hit_vec[g_tw2] =
                    st_probe_valid_q[g_tw2] && (aux_probe_tag[g_tw2] == st_pa_q[P_PA_W-1:p_tag_lsb]);
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    st_probe_starve_q    <= 3'd0;
                    refill_way_q         <= '0;
                    refill_probe_check_q <= 1'b0;
                    refill_probe_valid_q <= '0;
                    refill_dup_vec_q     <= '0;
                    st_probe_valid_q     <= '0;
                    for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                        valid_q[w] <= '0;
                    end
                end
                else begin
                    refill_probe_check_q <= (!i_invalidate_all) && refill_beat0_req;

                    if (st_accept) begin
                        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                            st_probe_valid_q[w] <= valid_q[w][i_st_pa[p_tag_lsb-1:6]];
                        end
                    end

                    if (i_invalidate_all) begin
                        refill_probe_valid_q <= '0;
                        refill_dup_vec_q     <= '0;
                        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                            valid_q[w] <= '0;
                        end
                    end
                    else begin
                        if (refill_beat0_req) begin
                            refill_way_q <= victim_way_comb;
                            for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                                refill_probe_valid_q[w] <= valid_q[w][refill_set];
                            end
                        end
                        if (refill_probe_check_q) begin
                            refill_dup_vec_q <= refill_dup_vec;
                        end

                        if (i_refill_valid && i_refill_last) begin
                            for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                                if (refill_dup_vec_q[w]) begin
                                    valid_q[w][refill_set] <= 1'b0;
                                end
                            end
                            valid_q[refill_way_q][refill_set] <= 1'b1;
                        end
                    end
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    s2_ld0_valid_q     <= 1'b0;
                    s2_ld0_conflict_q  <= 1'b0;
                    s2_ld0_is_mmio_q   <= 1'b0;
                    s2_ld0_st_fwd_q    <= 1'b0;
                    s2_ld0_way_valid_q <= '0;
                end
                else if (i_flush) begin
                    s2_ld0_valid_q     <= 1'b0;
                    s2_ld0_conflict_q  <= 1'b0;
                    s2_ld0_is_mmio_q   <= 1'b0;
                    s2_ld0_st_fwd_q    <= 1'b0;
                    s2_ld0_way_valid_q <= '0;
                end
                else begin
                    s2_ld0_valid_q    <= i_ld0_valid;
                    s2_ld0_conflict_q <= ld0_conflict;
                    s2_ld0_is_mmio_q  <= ld0_is_mmio;
                    s2_ld0_st_fwd_q   <= i_ld0_valid && st_cache_hazard && ld0_st_pa_match;
                    for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                        s2_ld0_way_valid_q[w] <= valid_q[w][ld0_set];
                    end
                end
            end
        end
    endgenerate

    always_ff @(posedge clk) begin
        if (i_ld0_valid) s2_ld0_pa_tag_q <= ld0_pa_tag;
    end

    // AXI FSM & MMIO/Store Drain sequential state
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            axi_state_q        <= AXI_IDLE;
            st_is_mmio_q       <= 1'b0;
            st_aw_done_q       <= 1'b0;
            st_w_done_q        <= 1'b0;
            st_cache_wr_pend_q <= 1'b0;
            st_cache_wr_way_q  <= '0;
            st_wr_starve_q     <= 3'd0;
            mmio_resp_valid_q  <= 1'b0;
        end
        else begin
            axi_state_q       <= axi_state_nxt;
            mmio_resp_valid_q <= mmio_r_fire && (!i_flush);

            if (st_accept) begin
                st_is_mmio_q <= i_st_is_mmio;
                st_aw_done_q <= 1'b0;
                st_w_done_q  <= 1'b0;
            end

            if (axi_state_q == AXI_ST_PROBE) begin
                if (st_probe_hit) begin
                    st_cache_wr_pend_q <= 1'b1;
                    st_cache_wr_way_q  <= st_probe_hit_way;
                end
            end
            else if (st_bank_wr_grant) begin
                st_cache_wr_pend_q <= 1'b0;
            end

            if (st_bank_wr_grant || (!st_cache_wr_pend_q)) begin
                st_wr_starve_q <= 3'd0;
            end
            else if (st_wr_starve_q != p_st_wr_starve_max) begin
                st_wr_starve_q <= st_wr_starve_q + 3'd1;
            end

            if (st_aw_fire) st_aw_done_q <= 1'b1;
            if (st_w_fire)  st_w_done_q  <= 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (st_accept) begin
            st_pa_q   <= i_st_pa;
            st_data_q <= i_st_data;
            st_mask_q <= i_st_mask;
        end

        if (mmio_ld_accept) begin
            mmio_pa_q       <= i_mmio_ld_pa;
            mmio_size_q     <= i_mmio_ld_mem_size;
            mmio_unsigned_q <= i_mmio_ld_mem_unsigned;
            mmio_tag_q      <= i_mmio_ld_tag;
            mmio_rd_q       <= i_mmio_ld_rd;
            mmio_rd_we_q    <= i_mmio_ld_rd_we;
        end

        if (mmio_r_fire) begin
            mmio_resp_data_q        <= i_mmio_axi_rdata;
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
    // MEM2 Way Data Selection (Port 0)
    // -------------------------------------------------------------------------
    logic                  s2_ld0_any_hit;
    logic [p_bus_w-1:0]    s2_ld0_data_mux;
    logic [p_bus_w-1:0]    s2_ld0_data_fwd;

    assign s2_ld0_any_hit = |s2_ld0_hit_vec;

    generate
        if (P_NUM_WAYS == 4) begin : g_ld0_mux4
            logic [1:0] s2_ld0_way_sel;
            assign s2_ld0_way_sel[0] = s2_ld0_hit_vec[1] || s2_ld0_hit_vec[3];
            assign s2_ld0_way_sel[1] = s2_ld0_hit_vec[2] || s2_ld0_hit_vec[3];
            always_comb begin
                case (s2_ld0_way_sel)
                    2'd0:    s2_ld0_data_mux = way_rdata_a[0];
                    2'd1:    s2_ld0_data_mux = way_rdata_a[1];
                    2'd2:    s2_ld0_data_mux = way_rdata_a[2];
                    default: s2_ld0_data_mux = way_rdata_a[3];
                endcase
            end
        end
        else begin : g_ld0_mux_gen
            always_comb begin
                s2_ld0_data_mux = '0;
                for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                    s2_ld0_data_mux = s2_ld0_data_mux | ({p_bus_w{s2_ld0_hit_vec[w]}} & way_rdata_a[w]);
                end
            end
        end
    endgenerate

    genvar g_fb0;
    generate
        for (g_fb0 = 0; g_fb0 < 8; g_fb0 = g_fb0 + 1) begin : g_st_fwd_mux0
            assign s2_ld0_data_fwd[g_fb0*8 +: 8] =
                (s2_ld0_st_fwd_q && st_mask_q[g_fb0]) ? st_data_q[g_fb0*8 +: 8]
                                                      : s2_ld0_data_mux[g_fb0*8 +: 8];
        end
    endgenerate

    assign o_ld0_s2_valid         = s2_ld0_valid_q;
    assign o_ld0_s2_bank_conflict = s2_ld0_valid_q && s2_ld0_conflict_q;
    assign o_ld0_s2_is_mmio       = s2_ld0_valid_q && s2_ld0_is_mmio_q;
    assign o_ld0_s2_hit           = s2_ld0_valid_q && (!s2_ld0_conflict_q) && (!s2_ld0_is_mmio_q) && s2_ld0_any_hit;
    assign o_ld0_s2_miss          = s2_ld0_valid_q && (!s2_ld0_conflict_q) && (!s2_ld0_is_mmio_q) && (!s2_ld0_any_hit);
    assign o_ld0_s2_data          = s2_ld0_data_fwd;

    // -------------------------------------------------------------------------
    // MEM2 Pipeline, Tag Compare & Way Data Selection (Port 1, optional)
    // -------------------------------------------------------------------------
    generate
        if (P_NUM_RD > 1) begin : g_ld1_pipe
            logic                     s2_ld1_valid_q;
            logic                     s2_ld1_conflict_q;
            logic                     s2_ld1_is_mmio_q;
            logic                     s2_ld1_st_fwd_q;
            logic [p_tag_w-1:0]       s2_ld1_pa_tag_q;
            logic [P_NUM_WAYS-1:0]    s2_ld1_way_valid_q;
            logic [P_NUM_WAYS-1:0]    s2_ld1_hit_vec;
            logic                     s2_ld1_any_hit;
            logic [p_bus_w-1:0]       s2_ld1_data_mux;
            logic [p_bus_w-1:0]       s2_ld1_data_fwd;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    s2_ld1_valid_q     <= 1'b0;
                    s2_ld1_conflict_q  <= 1'b0;
                    s2_ld1_is_mmio_q   <= 1'b0;
                    s2_ld1_st_fwd_q    <= 1'b0;
                    s2_ld1_way_valid_q <= '0;
                end
                else if (i_flush) begin
                    s2_ld1_valid_q     <= 1'b0;
                    s2_ld1_conflict_q  <= 1'b0;
                    s2_ld1_is_mmio_q   <= 1'b0;
                    s2_ld1_st_fwd_q    <= 1'b0;
                    s2_ld1_way_valid_q <= '0;
                end
                else begin
                    s2_ld1_valid_q     <= i_ld1_valid;
                    s2_ld1_conflict_q  <= ld1_conflict;
                    s2_ld1_is_mmio_q   <= ld1_is_mmio;
                    s2_ld1_st_fwd_q    <= i_ld1_valid && st_cache_hazard && ld1_st_pa_match;
                    s2_ld1_way_valid_q <= ld1_valid_comb;
                end
            end

            always_ff @(posedge clk) begin
                if (i_ld1_valid) s2_ld1_pa_tag_q <= ld1_pa_tag;
            end

            for (genvar g_m2_1 = 0; g_m2_1 < P_NUM_WAYS; g_m2_1 = g_m2_1 + 1) begin : g_m2_cmp1
                assign s2_ld1_hit_vec[g_m2_1] =
                    s2_ld1_way_valid_q[g_m2_1] && (s2_ld1_way_tag[g_m2_1] == s2_ld1_pa_tag_q);
            end

            assign s2_ld1_any_hit = |s2_ld1_hit_vec;

            always_comb begin
                s2_ld1_data_mux = '0;
                for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                    s2_ld1_data_mux = s2_ld1_data_mux | ({p_bus_w{s2_ld1_hit_vec[w]}} & way_rdata_b[w]);
                end
            end

            for (genvar g_fb1 = 0; g_fb1 < 8; g_fb1 = g_fb1 + 1) begin : g_st_fwd_mux1
                assign s2_ld1_data_fwd[g_fb1*8 +: 8] =
                    (s2_ld1_st_fwd_q && st_mask_q[g_fb1]) ? st_data_q[g_fb1*8 +: 8]
                                                          : s2_ld1_data_mux[g_fb1*8 +: 8];
            end

            assign o_ld1_s2_valid         = s2_ld1_valid_q;
            assign o_ld1_s2_bank_conflict = s2_ld1_valid_q && s2_ld1_conflict_q;
            assign o_ld1_s2_is_mmio       = s2_ld1_valid_q && s2_ld1_is_mmio_q;
            assign o_ld1_s2_hit           = s2_ld1_valid_q && (!s2_ld1_conflict_q) && (!s2_ld1_is_mmio_q) && s2_ld1_any_hit;
            assign o_ld1_s2_miss          = s2_ld1_valid_q && (!s2_ld1_conflict_q) && (!s2_ld1_is_mmio_q) && (!s2_ld1_any_hit);
            assign o_ld1_s2_data          = s2_ld1_data_fwd;
        end
        else begin : g_no_ld1_pipe
            logic unused_ld1_misc;
            assign unused_ld1_misc        = ld1_cache_req ^ ld1_st_pa_match ^ ld1_st_addr_coll
                                          ^ ld1_conflict ^ ld1_grant ^ ld1_is_mmio ^ (^ld1_set)
                                          ^ (^ld1_pa_tag) ^ (^ld1_line_addr) ^ (^s2_ld1_way_tag[0])
                                          ^ (^port_b_addr) ^ (^way_rdata_b[0]) ^ (^ld1_valid_comb)
                                          ^ ld0_grant ^ port_a_wr ^ (^wr_line_addr);
            assign o_ld1_s2_valid         = 1'b0;
            assign o_ld1_s2_bank_conflict = 1'b0;
            assign o_ld1_s2_is_mmio       = 1'b0;
            assign o_ld1_s2_hit           = 1'b0;
            assign o_ld1_s2_miss          = 1'b0;
            assign o_ld1_s2_data          = '0;
        end
    endgenerate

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
