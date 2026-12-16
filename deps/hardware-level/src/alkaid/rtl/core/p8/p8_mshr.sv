`default_nettype none

// ============================================================================
// Module: p8_mshr
// Description: Configurable non-blocking Load Buffer / MSHR for the 8-stage,
//              3-wide superscalar A520 core.
//              - Supports Hit-under-Miss and Miss-under-Miss (P_MSHR_DEPTH=4).
//              - Merges secondary load misses to the same 64B cache line
//                into a shared waiter queue (P_WAITER_DEPTH=8).
//              - Drives a 64-bit AXI4-Full 8-beat INCR burst (ARLEN=7) refill
//                FSM with Early Restart wakeup on the critical doubleword.
//              - Includes a compact 4-entry Cortex-A520 L1D Stride Hardware
//                Prefetcher with same-4KB-page guarding and non-intrusive
//                idle-slot prefetch issue + demand-upgrade coalescing.
// ============================================================================
module p8_mshr #(
    parameter int P_MSHR_DEPTH   = 4,
    parameter int P_WAITER_DEPTH = 8,
    parameter int P_PA_W         = p8_pkg::p_pa_w,
    parameter int P_XLEN         = p8_pkg::p_xlen,
    parameter int P_TAG_W        = 4,
    parameter int P_ROB_DEPTH    = 12,
    parameter int P_AXI_ID_W     = 4
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,

    // Global pipeline flush (squashes speculative waiters; keeps active AXI burst legal)
    input  wire logic                   i_flush,
    input  wire logic                   i_kill_valid,
    input  wire logic [P_ROB_DEPTH-1:0] i_kill_tag_mask,
    input  wire logic                   i_pf_allow,

    // Miss allocation port (from MEM2)
    input  wire logic                   i_miss_valid,
    output logic                   o_miss_ready,
    input  wire logic [P_PA_W-1:0]      i_miss_pa,
    input  wire logic [P_TAG_W-1:0]     i_miss_tag,
    input  wire logic [4:0]             i_miss_rd,
    input  wire logic                   i_miss_rd_we,
    input  wire logic [2:0]             i_miss_mem_size,
    input  wire logic                   i_miss_mem_unsigned,

    // Early Restart / refill wakeup output (registered -> MEM2/WB)
    output logic                   o_wakeup_valid,
    output logic [63:0]            o_wakeup_data,
    output logic [P_TAG_W-1:0]     o_wakeup_tag,
    output logic [4:0]             o_wakeup_rd,
    output logic                   o_wakeup_rd_we,
    output logic [2:0]             o_wakeup_byte_offset,
    output logic [2:0]             o_wakeup_mem_size,
    output logic                   o_wakeup_mem_unsigned,
    output logic                   o_wakeup_err,

    // L1D cache line refill streaming port (64-bit beats 0..7)
    output logic                   o_refill_valid,
    input  wire logic                   i_refill_ready,
    output logic [P_PA_W-1:0]      o_refill_pa,
    output logic [2:0]             o_refill_beat,
    output logic [63:0]            o_refill_data,
    output logic                   o_refill_last,

    // AXI4-Full Read Address Channel (8-beat INCR burst, ARLEN=7)
    output logic                   o_axi_arvalid,
    input  wire logic                   i_axi_arready,
    output logic [P_AXI_ID_W-1:0]  o_axi_arid,
    output logic [P_PA_W-1:0]      o_axi_araddr,
    output logic [7:0]             o_axi_arlen,
    output logic [2:0]             o_axi_arsize,
    output logic [1:0]             o_axi_arburst,

    // AXI4-Full Read Data Channel
    input  wire logic                   i_axi_rvalid,
    output logic                   o_axi_rready,
    input  wire logic [P_AXI_ID_W-1:0]  i_axi_rid,
    input  wire logic [63:0]            i_axi_rdata,
    input  wire logic [1:0]             i_axi_rresp,
    input  wire logic                   i_axi_rlast,

    // Status outputs
    output logic                   o_mshr_full,
    output logic                   o_mshr_busy
);

    localparam int p_bus_w       = 64;
    localparam int p_line_addr_w = P_PA_W - 6;

    logic unused_xlen_param;
    assign unused_xlen_param = (P_XLEN == 0);
    localparam int p_mshr_idx_w  = (P_MSHR_DEPTH <= 1)   ? 1 : $clog2(P_MSHR_DEPTH);
    localparam int p_wait_idx_w  = (P_WAITER_DEPTH <= 1) ? 1 : $clog2(P_WAITER_DEPTH);
    localparam int p_pf_entries  = 4;

    localparam logic [7:0] p_axi_arlen_8beat = 8'd7;
    localparam logic [2:0] p_axi_arsize_8b   = 3'd3;
    localparam logic [1:0] p_axi_burst_incr  = 2'b01;

    // Explicitly mark unused AXI R ID (single active INCR burst at a time)
    logic [P_AXI_ID_W-1:0] unused_axi_rid;
    assign unused_axi_rid = i_axi_rid;

    // -------------------------------------------------------------------------
    // Refill FSM state definition
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        MSHR_IDLE          = 2'd0,
        MSHR_AR_REQ        = 2'd1,
        MSHR_R_DATA        = 2'd2,
        MSHR_DRAIN_WAITERS = 2'd3
    } mshr_state_t;

    mshr_state_t state_q;
    mshr_state_t state_nxt;

    // -------------------------------------------------------------------------
    // MSHR entry table (tracks outstanding 64B cache lines)
    // -------------------------------------------------------------------------
    logic [P_MSHR_DEPTH-1:0]  mshr_valid_q;
    logic [P_MSHR_DEPTH-1:0]  mshr_ar_sent_q;
    logic [P_MSHR_DEPTH-1:0]  mshr_is_pf_q;
    logic [P_MSHR_DEPTH-1:0]  mshr_pf_drop_q;
    logic [p_line_addr_w-1:0] mshr_line_q [0:P_MSHR_DEPTH-1];

    // -------------------------------------------------------------------------
    // Compact 4-Entry L1D Stride Hardware Prefetcher State
    // -------------------------------------------------------------------------
    // 1-stage training input pipeline decouples the stride table from the
    // MSHR alloc_fire / active_mshr_finishing timing cone.
    logic                     pf_tr_valid_q;
    logic [p_line_addr_w-1:0] pf_tr_line_q;

    logic [p_pf_entries-1:0]  pf_ent_valid_q;
    logic [p_line_addr_w-1:0] pf_ent_line_q   [0:p_pf_entries-1];
    logic signed [7:0]        pf_ent_stride_q [0:p_pf_entries-1];
    logic [1:0]               pf_ent_conf_q   [0:p_pf_entries-1];
    logic [1:0]               pf_rr_ptr_q;

    // 1-entry pending prefetch request buffer
    logic                     pf_req_valid_q;
    logic [p_line_addr_w-1:0] pf_req_line_q;

    // Active refill tracking (+ replicated copies for balanced fanout)
    localparam int p_wake_banks = 4;
    logic [p_mshr_idx_w-1:0]  active_mshr_q;
    (* keep = 1 *) logic [p_mshr_idx_w-1:0]  active_mshr_rep_q [0:p_wake_banks-1];
    (* keep = 1 *) logic [p_wake_banks-1:0]  state_rdata_rep_q;
    (* keep = 1 *) logic [7:0]               state_rdata_buf_rep_q;
    logic [2:0]               beat_cnt_q;
    logic [7:0]               beat_arrived_q;
    logic [p_bus_w-1:0]       refill_buf_q [0:7];
    logic                     refill_err_q;

    // -------------------------------------------------------------------------
    // Shared Waiter Queue (supports primary + merged secondary misses)
    // -------------------------------------------------------------------------
    logic [P_WAITER_DEPTH-1:0] waiter_valid_q;
    logic [p_mshr_idx_w-1:0]   waiter_mshr_q         [0:P_WAITER_DEPTH-1];
    logic [2:0]                waiter_dw_offset_q    [0:P_WAITER_DEPTH-1];
    logic [2:0]                waiter_byte_offset_q  [0:P_WAITER_DEPTH-1];
    logic [P_TAG_W-1:0]        waiter_tag_q          [0:P_WAITER_DEPTH-1];
    logic [4:0]                waiter_rd_q           [0:P_WAITER_DEPTH-1];
    logic [P_WAITER_DEPTH-1:0] waiter_rd_we_q;
    logic [2:0]                waiter_mem_size_q     [0:P_WAITER_DEPTH-1];
    logic [P_WAITER_DEPTH-1:0] waiter_mem_unsigned_q;

    // -------------------------------------------------------------------------
    // Registered Early Restart wakeup outputs
    // -------------------------------------------------------------------------
    logic                wakeup_valid_q;
    logic [p_bus_w-1:0]  wakeup_data_q;
    logic [P_TAG_W-1:0]  wakeup_tag_q;
    logic [4:0]          wakeup_rd_q;
    logic                wakeup_rd_we_q;
    logic [2:0]          wakeup_byte_offset_q;
    logic [2:0]          wakeup_mem_size_q;
    logic                wakeup_mem_unsigned_q;
    logic                wakeup_err_q;

    // -------------------------------------------------------------------------
    // Miss Allocation & Secondary-Miss Line Merge Logic
    // (Comparator is time-multiplexed with pending prefetch duplicate check
    //  on cycles where !i_miss_valid, saving 4x50b comparator area.)
    // -------------------------------------------------------------------------
    logic [p_line_addr_w-1:0]  miss_line_addr;
    logic [p_line_addr_w-1:0]  cmp_line_addr;
    logic [P_MSHR_DEPTH-1:0]   mshr_raw_match;
    logic [P_MSHR_DEPTH-1:0]   mshr_line_match;
    logic                      merge_hit;
    logic [p_mshr_idx_w-1:0]   merge_mshr_idx;

    logic                      has_free_mshr;
    logic                      has_two_free_mshr;
    logic [p_mshr_idx_w-1:0]   free_mshr_idx;

    logic                      has_free_waiter;
    logic [p_wait_idx_w-1:0]   free_waiter_idx;

    logic                      alloc_fire;
    logic                      alloc_new_mshr;
    logic [p_mshr_idx_w-1:0]   alloc_mshr_idx;

    logic                      pf_train_enq;
    logic                      pf_mshr_dup;
    logic                      pf_issue_fire;

    logic                      active_mshr_finishing;

    assign miss_line_addr = i_miss_pa[P_PA_W-1:6];
    assign cmp_line_addr  = i_miss_valid ? miss_line_addr : pf_req_line_q;

    // Prevent merging into an MSHR entry on the exact cycle it is being freed
    genvar g_m;
    generate
        for (g_m = 0; g_m < P_MSHR_DEPTH; g_m = g_m + 1) begin : g_mshr_cmp
            logic is_finishing_entry;
            assign is_finishing_entry =
                active_mshr_finishing && (active_mshr_q == p_mshr_idx_w'(g_m));
            assign mshr_raw_match[g_m] =
                mshr_valid_q[g_m] && (!mshr_pf_drop_q[g_m]) && (mshr_line_q[g_m] == cmp_line_addr);
            assign mshr_line_match[g_m] =
                mshr_raw_match[g_m] && (!is_finishing_entry);
        end
    endgenerate

    // Balanced priority selection for MSHR merge, free MSHR, and free waiter
    logic [P_MSHR_DEPTH-1:0]   mshr_free_vec;
    logic [P_WAITER_DEPTH-1:0] waiter_free_vec;

    assign mshr_free_vec   = ~mshr_valid_q;
    assign waiter_free_vec = ~waiter_valid_q;

    assign merge_hit = i_miss_valid && (|mshr_line_match);
    always_comb begin
        merge_mshr_idx = '0;
        if (mshr_line_match[0])      merge_mshr_idx = p_mshr_idx_w'(0);
        else if (mshr_line_match[1]) merge_mshr_idx = p_mshr_idx_w'(1);
        else if (mshr_line_match[2]) merge_mshr_idx = p_mshr_idx_w'(2);
        else if (mshr_line_match[3]) merge_mshr_idx = p_mshr_idx_w'(3);
    end

    assign has_free_mshr = |mshr_free_vec;
    always_comb begin
        free_mshr_idx = '0;
        if (mshr_free_vec[0])      free_mshr_idx = p_mshr_idx_w'(0);
        else if (mshr_free_vec[1]) free_mshr_idx = p_mshr_idx_w'(1);
        else if (mshr_free_vec[2]) free_mshr_idx = p_mshr_idx_w'(2);
        else if (mshr_free_vec[3]) free_mshr_idx = p_mshr_idx_w'(3);
    end

    // Require at least 2 free MSHR slots before issuing a prefetch so demand
    // misses are never blocked by speculative prefetches.
    logic [2:0] mshr_free_cnt;
    always_comb begin
        mshr_free_cnt = 3'd0;
        for (int m = 0; m < P_MSHR_DEPTH; m = m + 1) begin
            mshr_free_cnt = mshr_free_cnt + {2'b00, mshr_free_vec[m]};
        end
    end
    assign has_two_free_mshr = (mshr_free_cnt >= 3'd2);

    // 8-entry tree priority encoder for free waiter
    logic waiter_free_lo_any;
    assign waiter_free_lo_any = |waiter_free_vec[3:0];
    assign has_free_waiter    = waiter_free_lo_any || (|waiter_free_vec[7:4]);
    always_comb begin
        logic [1:0] lo_idx;
        logic [1:0] hi_idx;
        lo_idx = waiter_free_vec[0] ? 2'd0 :
                 waiter_free_vec[1] ? 2'd1 :
                 waiter_free_vec[2] ? 2'd2 : 2'd3;
        hi_idx = waiter_free_vec[4] ? 2'd0 :
                 waiter_free_vec[5] ? 2'd1 :
                 waiter_free_vec[6] ? 2'd2 : 2'd3;
        free_waiter_idx = waiter_free_lo_any ? {1'b0, lo_idx} : {1'b1, hi_idx};
    end

    assign o_mshr_full    = (!has_free_mshr) || (!has_free_waiter);
    assign o_mshr_busy    = (|mshr_valid_q) || (state_q != MSHR_IDLE);
    assign o_miss_ready   = has_free_waiter && (merge_hit || has_free_mshr);
    assign alloc_fire     = i_miss_valid && o_miss_ready && (!i_flush) && (!(i_kill_valid && i_kill_tag_mask[i_miss_tag]));
    assign alloc_new_mshr = alloc_fire && (!merge_hit);
    assign alloc_mshr_idx = merge_hit ? merge_mshr_idx : free_mshr_idx;

    // Train prefetcher on demand primary misses or demand upgrades of an
    // in-flight prefetch MSHR (ignore duplicate secondary demand misses).
    assign pf_train_enq = alloc_fire && ((!merge_hit) || mshr_is_pf_q[merge_mshr_idx]);

    // Non-intrusive idle-slot prefetch issue: strict priority to demand misses
    assign pf_mshr_dup   = (!i_miss_valid) && (|mshr_raw_match);
    assign pf_issue_fire = pf_req_valid_q && i_pf_allow && (!i_miss_valid) && (!i_flush) &&
                           has_two_free_mshr && (!pf_mshr_dup);

    // -------------------------------------------------------------------------
    // 4-Entry Stride Prefetcher Training & Same-4KB-Page Target Generation
    // (Operates on registered pf_tr_valid_q / pf_tr_line_q for short timing.)
    // -------------------------------------------------------------------------
    logic [p_pf_entries-1:0] pf_same_page;
    logic signed [7:0]       pf_delta        [0:p_pf_entries-1];
    logic [p_pf_entries-1:0] pf_delta_nz;
    logic [p_pf_entries-1:0] pf_delta_small;
    logic [p_pf_entries-1:0] pf_stride_match;
    logic [p_pf_entries-1:0] pf_same_line;

    genvar g_pf;
    generate
        for (g_pf = 0; g_pf < p_pf_entries; g_pf = g_pf + 1) begin : g_pf_cmp
            assign pf_same_page[g_pf] =
                pf_ent_valid_q[g_pf] &&
                (pf_ent_line_q[g_pf][p_line_addr_w-1:6] == pf_tr_line_q[p_line_addr_w-1:6]);

            assign pf_delta[g_pf] =
                $signed({2'b00, pf_tr_line_q[5:0]}) -
                $signed({2'b00, pf_ent_line_q[g_pf][5:0]});

            assign pf_delta_nz[g_pf] = (pf_delta[g_pf] != 8'sd0);

            // Small signed stride discovery range: [-16..+15], non-zero
            assign pf_delta_small[g_pf] =
                pf_same_page[g_pf] && pf_delta_nz[g_pf] &&
                ((pf_delta[g_pf][7:4] == 4'b0000) || (pf_delta[g_pf][7:4] == 4'b1111));

            // Stride match: miss_line == last_line + stride (non-zero delta)
            assign pf_stride_match[g_pf] =
                pf_same_page[g_pf] && pf_delta_nz[g_pf] &&
                (pf_delta[g_pf] == pf_ent_stride_q[g_pf]);

            assign pf_same_line[g_pf] =
                pf_same_page[g_pf] && (!pf_delta_nz[g_pf]);
        end
    endgenerate

    logic       pf_any_stride_hit;
    logic [1:0] pf_stride_hit_idx;
    logic       pf_any_same_line;
    logic       pf_any_small_hit;
    logic [1:0] pf_small_hit_idx;

    assign pf_any_stride_hit = |pf_stride_match;
    assign pf_any_same_line  = |pf_same_line;
    assign pf_any_small_hit  = |pf_delta_small;

    always_comb begin
        pf_stride_hit_idx = 2'd0;
        if (pf_stride_match[0])      pf_stride_hit_idx = 2'd0;
        else if (pf_stride_match[1]) pf_stride_hit_idx = 2'd1;
        else if (pf_stride_match[2]) pf_stride_hit_idx = 2'd2;
        else if (pf_stride_match[3]) pf_stride_hit_idx = 2'd3;
    end

    always_comb begin
        pf_small_hit_idx = 2'd0;
        if (pf_delta_small[0])      pf_small_hit_idx = 2'd0;
        else if (pf_delta_small[1]) pf_small_hit_idx = 2'd1;
        else if (pf_delta_small[2]) pf_small_hit_idx = 2'd2;
        else if (pf_delta_small[3]) pf_small_hit_idx = 2'd3;
    end

    logic [1:0]               pf_hit_conf;
    logic                     unused_pf_conf_co;
    logic [1:0]               pf_hit_conf_plus1;
    logic [1:0]               pf_hit_conf_inc;
    logic signed [7:0]        pf_hit_stride;
    logic signed [7:0]        pf_target_off_s;
    logic                     pf_target_in_page;
    logic [p_line_addr_w-1:0] pf_target_line;
    logic                     pf_arm_req;
    logic                     unused_pf_rr_co;
    logic [1:0]               pf_rr_ptr_inc;

    assign pf_hit_conf = pf_ent_conf_q[pf_stride_hit_idx];
    assign {unused_pf_conf_co, pf_hit_conf_plus1} = {1'b0, pf_hit_conf} + 3'd1;
    assign pf_hit_conf_inc   = (pf_hit_conf == 2'd3) ? 2'd3 : pf_hit_conf_plus1;
    assign pf_hit_stride     = pf_ent_stride_q[pf_stride_hit_idx];
    assign pf_target_off_s   = $signed({2'b00, pf_tr_line_q[5:0]}) + pf_hit_stride;
    assign pf_target_in_page = (pf_target_off_s[7:6] == 2'b00);
    assign pf_target_line    = {pf_tr_line_q[p_line_addr_w-1:6], pf_target_off_s[5:0]};
    assign pf_arm_req        = pf_tr_valid_q && (!i_flush) && pf_any_stride_hit &&
                               (pf_hit_conf_inc >= 2'd2) && pf_target_in_page;

    assign {unused_pf_rr_co, pf_rr_ptr_inc} = {1'b0, pf_rr_ptr_q} + 3'd1;

    // -------------------------------------------------------------------------
    // Pending MSHR Selection (for starting next AXI AR burst)
    // Demand MSHRs have strict priority over prefetch MSHRs.
    // -------------------------------------------------------------------------
    logic                    has_pending_demand_ar;
    logic [p_mshr_idx_w-1:0] pending_demand_ar_idx;
    logic                    has_pending_pf_ar;
    logic [p_mshr_idx_w-1:0] pending_pf_ar_idx;
    logic                    has_pending_ar;
    logic [p_mshr_idx_w-1:0] pending_ar_idx;

    always_comb begin
        has_pending_demand_ar = 1'b0;
        pending_demand_ar_idx = '0;
        has_pending_pf_ar     = 1'b0;
        pending_pf_ar_idx     = '0;
        for (int m = 0; m < P_MSHR_DEPTH; m = m + 1) begin
            if (mshr_valid_q[m] && (!mshr_ar_sent_q[m])) begin
                if ((!mshr_is_pf_q[m]) && (!has_pending_demand_ar)) begin
                    has_pending_demand_ar = 1'b1;
                    pending_demand_ar_idx = p_mshr_idx_w'(m);
                end
                else if (mshr_is_pf_q[m] && (!mshr_pf_drop_q[m]) && i_pf_allow && (!has_pending_pf_ar)) begin
                    has_pending_pf_ar = 1'b1;
                    pending_pf_ar_idx = p_mshr_idx_w'(m);
                end
            end
        end
    end

    assign has_pending_ar = has_pending_demand_ar || has_pending_pf_ar;
    assign pending_ar_idx = has_pending_demand_ar ? pending_demand_ar_idx : pending_pf_ar_idx;

    // -------------------------------------------------------------------------
    // AXI Handshake & Early Restart Wakeup Selection
    // -------------------------------------------------------------------------
    logic ar_fire;
    logic r_fire;
    logic r_last_beat;
    logic r_beat_err;

    assign ar_fire     = o_axi_arvalid && i_axi_arready;
    assign r_fire      = (state_q == MSHR_R_DATA) && i_axi_rvalid && o_axi_rready;
    assign r_last_beat = r_fire && (i_axi_rlast || (beat_cnt_q == 3'd7));
    assign r_beat_err  = (i_axi_rresp != 2'b00);

    // Parallel waiter match checks for active MSHR
    logic [P_WAITER_DEPTH-1:0] waiter_for_active;
    logic [P_WAITER_DEPTH-1:0] waiter_live_match;
    logic [P_WAITER_DEPTH-1:0] waiter_buf_match;

    genvar g_w;
    generate
        for (g_w = 0; g_w < P_WAITER_DEPTH; g_w = g_w + 1) begin : g_waiter_cmp
            assign waiter_for_active[g_w] =
                waiter_valid_q[g_w] && (waiter_mshr_q[g_w] == active_mshr_q);

            assign waiter_live_match[g_w] =
                r_fire && waiter_for_active[g_w] &&
                (waiter_dw_offset_q[g_w] == beat_cnt_q);

            assign waiter_buf_match[g_w] =
                waiter_for_active[g_w] &&
                beat_arrived_q[waiter_dw_offset_q[g_w]];
        end
    endgenerate

    logic                    live_wake_hit;
    logic [p_wait_idx_w-1:0] live_wake_idx;
    logic                    buf_wake_hit;
    logic [p_wait_idx_w-1:0] buf_wake_idx;

    // 8-entry tree priority encoder for live_wake
    logic live_lo_any;
    assign live_lo_any   = |waiter_live_match[3:0];
    assign live_wake_hit = live_lo_any || (|waiter_live_match[7:4]);
    always_comb begin
        logic [1:0] lo_idx;
        logic [1:0] hi_idx;
        lo_idx = waiter_live_match[0] ? 2'd0 :
                 waiter_live_match[1] ? 2'd1 :
                 waiter_live_match[2] ? 2'd2 : 2'd3;
        hi_idx = waiter_live_match[4] ? 2'd0 :
                 waiter_live_match[5] ? 2'd1 :
                 waiter_live_match[6] ? 2'd2 : 2'd3;
        live_wake_idx = live_lo_any ? {1'b0, lo_idx} : {1'b1, hi_idx};
    end

    // 8-entry tree priority encoder + one-hot mask for buf_wake
    logic buf_lo_any;
    assign buf_lo_any   = |waiter_buf_match[3:0];
    assign buf_wake_hit = buf_lo_any || (|waiter_buf_match[7:4]);
    always_comb begin
        logic [1:0] lo_idx;
        logic [1:0] hi_idx;
        lo_idx = waiter_buf_match[0] ? 2'd0 :
                 waiter_buf_match[1] ? 2'd1 :
                 waiter_buf_match[2] ? 2'd2 : 2'd3;
        hi_idx = waiter_buf_match[4] ? 2'd0 :
                 waiter_buf_match[5] ? 2'd1 :
                 waiter_buf_match[6] ? 2'd2 : 2'd3;
        buf_wake_idx = buf_lo_any ? {1'b0, lo_idx} : {1'b1, hi_idx};
    end

    logic                    wake_fire;
    logic                    wake_from_live;
    logic [p_wait_idx_w-1:0] wake_idx;
    logic                    wake_err_mux;

    assign wake_from_live = live_wake_hit;
    assign wake_fire      = (!i_flush) && (!mshr_is_pf_q[active_mshr_q]) && (live_wake_hit || buf_wake_hit);
    assign wake_idx       = wake_from_live ? live_wake_idx : buf_wake_idx;
    assign wake_err_mux   = wake_from_live ? r_beat_err : refill_err_q;

    // Fanout-balanced 4x16-bit wakeup data path using replicated active_mshr_rep_q & state_rdata_rep_q
    logic [p_wake_banks-1:0] wake_fire_b;
    logic [15:0]             wake_data_b [0:p_wake_banks-1];

    genvar g_wb;
    generate
        for (g_wb = 0; g_wb < p_wake_banks; g_wb = g_wb + 1) begin : g_wake_bank
            logic                      b_r_fire;
            logic [P_WAITER_DEPTH-1:0] b_waiter_active;
            logic [P_WAITER_DEPTH-1:0] b_live_match;
            logic [P_WAITER_DEPTH-1:0] b_buf_match;
            logic                      b_live_hit;
            logic                      b_buf_hit;
            logic [P_WAITER_DEPTH-1:0] b_buf_oh;
            logic [2:0]                b_buf_dw;
            logic [15:0]               b_buf_data;

            assign b_r_fire = state_rdata_rep_q[g_wb] && i_axi_rvalid && i_refill_ready;

            for (genvar gw = 0; gw < P_WAITER_DEPTH; gw = gw + 1) begin : g_bw
                assign b_waiter_active[gw] =
                    waiter_valid_q[gw] && (waiter_mshr_q[gw] == active_mshr_rep_q[g_wb]);
                assign b_live_match[gw] =
                    b_r_fire && b_waiter_active[gw] && (waiter_dw_offset_q[gw] == beat_cnt_q);
                assign b_buf_match[gw] =
                    b_waiter_active[gw] && beat_arrived_q[waiter_dw_offset_q[gw]];
            end

            assign b_live_hit = |b_live_match;
            assign b_buf_hit  = |b_buf_match;
            assign wake_fire_b[g_wb] = (!i_flush) && (!mshr_is_pf_q[active_mshr_rep_q[g_wb]]) && (b_live_hit || b_buf_hit);

            assign b_buf_oh[0] = b_buf_match[0];
            assign b_buf_oh[1] = b_buf_match[1] && (!b_buf_match[0]);
            assign b_buf_oh[2] = b_buf_match[2] && (!(|b_buf_match[1:0]));
            assign b_buf_oh[3] = b_buf_match[3] && (!(|b_buf_match[2:0]));
            assign b_buf_oh[4] = b_buf_match[4] && (!(|b_buf_match[3:0]));
            assign b_buf_oh[5] = b_buf_match[5] && (!(|b_buf_match[4:0]));
            assign b_buf_oh[6] = b_buf_match[6] && (!(|b_buf_match[5:0]));
            assign b_buf_oh[7] = b_buf_match[7] && (!(|b_buf_match[6:0]));

            always_comb begin
                b_buf_dw = 3'd0;
                for (int w = 0; w < P_WAITER_DEPTH; w = w + 1) begin
                    if (b_buf_oh[w]) begin
                        b_buf_dw = b_buf_dw | waiter_dw_offset_q[w];
                    end
                end
            end

            assign b_buf_data = refill_buf_q[b_buf_dw][g_wb*16 +: 16];
            assign wake_data_b[g_wb] = b_live_hit ? i_axi_rdata[g_wb*16 +: 16] : b_buf_data;
        end
    endgenerate

    // Check if any waiter remains for active_mshr_q after this cycle's wakeup
    logic [P_WAITER_DEPTH-1:0] active_waiters_remaining;

    genvar g_r;
    generate
        for (g_r = 0; g_r < P_WAITER_DEPTH; g_r = g_r + 1) begin : g_rem_waiter
            logic cleared_this_cycle;
            assign cleared_this_cycle = wake_fire && (wake_idx == p_wait_idx_w'(g_r));
            assign active_waiters_remaining[g_r] =
                waiter_for_active[g_r] && (!cleared_this_cycle);
        end
    endgenerate

    logic any_active_waiter_rem;
    assign any_active_waiter_rem = (!i_flush) && (|active_waiters_remaining);

    // -------------------------------------------------------------------------
    // 3-Part FSM: Next-State Combinational Logic
    // -------------------------------------------------------------------------
    always_comb begin
        state_nxt             = state_q;
        active_mshr_finishing = 1'b0;

        case (state_q)
            MSHR_IDLE: begin
                if (has_pending_ar && (!i_flush)) begin
                    state_nxt = MSHR_AR_REQ;
                end
            end

            MSHR_AR_REQ: begin
                if (ar_fire) begin
                    state_nxt = MSHR_R_DATA;
                end
            end

            MSHR_R_DATA: begin
                if (r_last_beat) begin
                    if (any_active_waiter_rem) begin
                        state_nxt = MSHR_DRAIN_WAITERS;
                    end
                    else begin
                        state_nxt             = MSHR_IDLE;
                        active_mshr_finishing = 1'b1;
                    end
                end
            end

            MSHR_DRAIN_WAITERS: begin
                if (!any_active_waiter_rem) begin
                    state_nxt             = MSHR_IDLE;
                    active_mshr_finishing = 1'b1;
                end
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // 3-Part FSM: State-Dependent Outputs
    // -------------------------------------------------------------------------
    assign o_axi_arvalid = (state_q == MSHR_AR_REQ);
    assign o_axi_arid    = {{(P_AXI_ID_W - p_mshr_idx_w){1'b0}}, active_mshr_q};
    assign o_axi_araddr  = {mshr_line_q[active_mshr_q], 6'b000000};
    assign o_axi_arlen   = p_axi_arlen_8beat;
    assign o_axi_arsize  = p_axi_arsize_8b;
    assign o_axi_arburst = p_axi_burst_incr;

    assign o_axi_rready  = (state_q == MSHR_R_DATA) && i_refill_ready;

    assign o_refill_valid = (state_q == MSHR_R_DATA) && i_axi_rvalid && (!mshr_pf_drop_q[active_mshr_q]);
    assign o_refill_pa    = {mshr_line_q[active_mshr_q], 6'b000000};
    assign o_refill_beat  = beat_cnt_q;
    assign o_refill_data  = i_axi_rdata;
    assign o_refill_last  = i_axi_rlast || (beat_cnt_q == 3'd7);

    // -------------------------------------------------------------------------
    // 3-Part FSM: State Register
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q               <= MSHR_IDLE;
            state_rdata_rep_q     <= {p_wake_banks{1'b0}};
            state_rdata_buf_rep_q <= 8'd0;
        end
        else begin
            state_q               <= state_nxt;
            state_rdata_rep_q     <= {p_wake_banks{(state_nxt == MSHR_R_DATA)}};
            state_rdata_buf_rep_q <= {8{(state_nxt == MSHR_R_DATA)}};
        end
    end

    // -------------------------------------------------------------------------
    // MSHR Table, Active Beat Counter, and Waiter Queue Sequential Updates
    // -------------------------------------------------------------------------
    logic       unused_beat_co;
    logic [2:0] beat_cnt_inc;

    assign {unused_beat_co, beat_cnt_inc} = {1'b0, beat_cnt_q} + 4'd1;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mshr_valid_q   <= '0;
            mshr_ar_sent_q <= '0;
            mshr_is_pf_q   <= '0;
            mshr_pf_drop_q <= '0;
            active_mshr_q  <= '0;
            for (int k = 0; k < p_wake_banks; k = k + 1) begin
                active_mshr_rep_q[k] <= '0;
            end
            beat_cnt_q     <= 3'd0;
            beat_arrived_q <= 8'd0;
            refill_err_q   <= 1'b0;
            waiter_valid_q <= '0;
        end
        else begin
            // 0. Coherency guard: drop any pure-prefetch MSHR if store activity occurs
            for (int m = 0; m < P_MSHR_DEPTH; m = m + 1) begin
                if (mshr_valid_q[m] && mshr_is_pf_q[m] && (!i_pf_allow)) begin
                    if (!mshr_ar_sent_q[m]) begin
                        mshr_valid_q[m]   <= 1'b0;
                        mshr_is_pf_q[m]   <= 1'b0;
                        mshr_pf_drop_q[m] <= 1'b0;
                    end
                    else begin
                        mshr_pf_drop_q[m] <= 1'b1;
                    end
                end
            end

            // 1. Select next pending MSHR when idle
            if ((state_q == MSHR_IDLE) && has_pending_ar && (!i_flush)) begin
                active_mshr_q  <= pending_ar_idx;
                for (int k = 0; k < p_wake_banks; k = k + 1) begin
                    active_mshr_rep_q[k] <= pending_ar_idx;
                end
                beat_cnt_q     <= 3'd0;
                beat_arrived_q <= 8'd0;
                refill_err_q   <= 1'b0;
            end

            // 2. Mark AR sent when AR handshake completes
            if (ar_fire) begin
                mshr_ar_sent_q[active_mshr_q] <= 1'b1;
                beat_cnt_q                    <= 3'd0;
                beat_arrived_q                <= 8'd0;
                refill_err_q                  <= 1'b0;
            end

            // 3. Record arriving AXI R beat (8-bit banked write enable for low fanout)
            if (r_fire) begin
                beat_arrived_q[beat_cnt_q] <= 1'b1;
                refill_err_q               <= refill_err_q || r_beat_err;
                beat_cnt_q                 <= beat_cnt_inc;
            end
            for (int b = 0; b < 8; b = b + 1) begin
                if (state_rdata_buf_rep_q[b] && i_axi_rvalid && i_refill_ready) begin
                    refill_buf_q[beat_cnt_q][b*8 +: 8] <= i_axi_rdata[b*8 +: 8];
                end
            end

            // 4. Free active MSHR when refill and all waiters finish
            if (active_mshr_finishing) begin
                mshr_valid_q[active_mshr_q]   <= 1'b0;
                mshr_ar_sent_q[active_mshr_q] <= 1'b0;
                mshr_is_pf_q[active_mshr_q]   <= 1'b0;
                mshr_pf_drop_q[active_mshr_q] <= 1'b0;
                beat_arrived_q                <= 8'd0;
            end

            // 5. On flush: clear all speculative waiters and unstarted MSHRs
            if (i_flush) begin
                waiter_valid_q <= '0;
                for (int m = 0; m < P_MSHR_DEPTH; m = m + 1) begin
                    if (mshr_valid_q[m] && (!mshr_ar_sent_q[m]) &&
                        (!((state_q == MSHR_AR_REQ) && (active_mshr_q == p_mshr_idx_w'(m))))) begin
                        mshr_valid_q[m] <= 1'b0;
                        mshr_is_pf_q[m]   <= 1'b0;
                        mshr_pf_drop_q[m] <= 1'b0;
                    end
                end
            end
            else begin
                // Clear woken or branch-killed waiters
                for (int w = 0; w < P_WAITER_DEPTH; w = w + 1) begin
                    if (waiter_valid_q[w] && i_kill_valid && i_kill_tag_mask[waiter_tag_q[w]]) begin
                        waiter_valid_q[w] <= 1'b0;
                    end
                end
                if (wake_fire) begin
                    waiter_valid_q[wake_idx] <= 1'b0;
                end

                // Allocate new MSHR entry on primary demand miss or idle-slot prefetch.
                // Payload mshr_line_q[m] is written whenever entry m is the selected
                // free slot (mshr_valid_q[m]==0 -> unreadable until mshr_valid_q[m]<=1),
                // decoupling the 200-bit line array from the active_mshr_finishing cone.
                if (alloc_new_mshr) begin
                    mshr_valid_q[free_mshr_idx]   <= 1'b1;
                    mshr_ar_sent_q[free_mshr_idx] <= 1'b0;
                    mshr_is_pf_q[free_mshr_idx]   <= 1'b0;
                    mshr_pf_drop_q[free_mshr_idx] <= 1'b0;
                end
                else if (pf_issue_fire) begin
                    mshr_valid_q[free_mshr_idx]   <= 1'b1;
                    mshr_ar_sent_q[free_mshr_idx] <= 1'b0;
                    mshr_is_pf_q[free_mshr_idx]   <= 1'b1;
                    mshr_pf_drop_q[free_mshr_idx] <= 1'b0;
                end
                if (has_free_mshr) begin
                    mshr_line_q[free_mshr_idx]    <= cmp_line_addr;
                end

                // Upgrade an in-flight prefetch MSHR to a demand MSHR on line hit
                if (alloc_fire && merge_hit) begin
                    mshr_is_pf_q[merge_mshr_idx]  <= 1'b0;
                end

                // Allocate waiter entry on primary or secondary merged demand miss.
                // Similarly decouple static miss payload fields from alloc_fire.
                if (alloc_fire) begin
                    waiter_valid_q[free_waiter_idx]        <= 1'b1;
                    waiter_mshr_q[free_waiter_idx]         <= alloc_mshr_idx;
                end
                if (has_free_waiter) begin
                    waiter_dw_offset_q[free_waiter_idx]    <= i_miss_pa[5:3];
                    waiter_byte_offset_q[free_waiter_idx]  <= i_miss_pa[2:0];
                    waiter_tag_q[free_waiter_idx]          <= i_miss_tag;
                    waiter_rd_q[free_waiter_idx]           <= i_miss_rd;
                    waiter_rd_we_q[free_waiter_idx]        <= i_miss_rd_we;
                    waiter_mem_size_q[free_waiter_idx]     <= i_miss_mem_size;
                    waiter_mem_unsigned_q[free_waiter_idx] <= i_miss_mem_unsigned;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // 4-Entry Stride Prefetcher Control & Datapath Registers
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pf_tr_valid_q  <= 1'b0;
            pf_ent_valid_q <= '0;
            pf_rr_ptr_q    <= 2'd0;
            pf_req_valid_q <= 1'b0;
            for (int e = 0; e < p_pf_entries; e = e + 1) begin
                pf_ent_conf_q[e] <= 2'd0;
            end
        end
        else begin
            pf_tr_valid_q <= pf_train_enq;

            if (i_flush) begin
                pf_req_valid_q <= 1'b0;
            end
            else if (pf_arm_req) begin
                pf_req_valid_q <= 1'b1;
            end
            else if (pf_issue_fire || (pf_req_valid_q && pf_mshr_dup)) begin
                pf_req_valid_q <= 1'b0;
            end

            if (pf_tr_valid_q) begin
                if (pf_any_stride_hit) begin
                    pf_ent_conf_q[pf_stride_hit_idx] <= pf_hit_conf_inc;
                end
                else if (pf_any_same_line) begin
                    // Same line already tracked; keep existing entry unchanged
                end
                else if (pf_any_small_hit) begin
                    pf_ent_conf_q[pf_small_hit_idx]  <= 2'd1;
                end
                else begin
                    pf_ent_valid_q[pf_rr_ptr_q] <= 1'b1;
                    pf_ent_conf_q[pf_rr_ptr_q]  <= 2'd0;
                    pf_rr_ptr_q                 <= pf_rr_ptr_inc;
                end
            end
        end
    end

    // Non-reset datapath storage for training input, stride table, and pending prefetch line
    always_ff @(posedge clk) begin
        if (i_miss_valid) begin
            pf_tr_line_q <= miss_line_addr;
        end

        if (pf_arm_req) begin
            pf_req_line_q <= pf_target_line;
        end

        if (pf_tr_valid_q) begin
            if (pf_any_stride_hit) begin
                pf_ent_line_q[pf_stride_hit_idx] <= pf_tr_line_q;
            end
            else if (pf_any_same_line) begin
                // Hold
            end
            else if (pf_any_small_hit) begin
                pf_ent_line_q[pf_small_hit_idx]   <= pf_tr_line_q;
                pf_ent_stride_q[pf_small_hit_idx] <= pf_delta[pf_small_hit_idx];
            end
            else begin
                pf_ent_line_q[pf_rr_ptr_q]   <= pf_tr_line_q;
                pf_ent_stride_q[pf_rr_ptr_q] <= 8'sd1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Registered Early Restart Wakeup Output Stage
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wakeup_valid_q <= 1'b0;
        end
        else begin
            wakeup_valid_q <= wake_fire && (!(i_kill_valid && i_kill_tag_mask[waiter_tag_q[wake_idx]]));
        end
    end

    always_ff @(posedge clk) begin
        for (int b = 0; b < p_wake_banks; b = b + 1) begin
            if (wake_fire_b[b]) begin
                wakeup_data_q[b*16 +: 16] <= wake_data_b[b];
            end
        end
        if (wake_fire) begin
            wakeup_tag_q          <= waiter_tag_q[wake_idx];
            wakeup_rd_q           <= waiter_rd_q[wake_idx];
            wakeup_rd_we_q        <= waiter_rd_we_q[wake_idx];
            wakeup_byte_offset_q  <= waiter_byte_offset_q[wake_idx];
            wakeup_mem_size_q     <= waiter_mem_size_q[wake_idx];
            wakeup_mem_unsigned_q <= waiter_mem_unsigned_q[wake_idx];
            wakeup_err_q          <= wake_err_mux;
        end
    end

    assign o_wakeup_valid        = wakeup_valid_q;
    assign o_wakeup_data         = wakeup_data_q;
    assign o_wakeup_tag          = wakeup_tag_q;
    assign o_wakeup_rd           = wakeup_rd_q;
    assign o_wakeup_rd_we        = wakeup_rd_we_q;
    assign o_wakeup_byte_offset  = wakeup_byte_offset_q;
    assign o_wakeup_mem_size     = wakeup_mem_size_q;
    assign o_wakeup_mem_unsigned = wakeup_mem_unsigned_q;
    assign o_wakeup_err          = wakeup_err_q;

endmodule

`default_nettype wire
