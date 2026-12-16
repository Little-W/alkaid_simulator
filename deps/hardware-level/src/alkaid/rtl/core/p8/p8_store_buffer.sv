`default_nettype none

// ============================================================================
// Module: p8_store_buffer
// Description: Configurable scalar Store Buffer (<= 64-bit entries) for the
//              8-stage, 3-wide superscalar A520 core.
//              - Stores PA[55:3], 64-bit data, 8-bit byte mask, committed bit,
//                commit_id, and MMIO flag in an age-ordered shifting FIFO
//                (entry 0 = oldest, entry count-1 = newest).
//              - Supports 2-port parallel Load lookup in MEM1 -> registered
//                full-hit forward data or partial-overlap replay flag in MEM2.
//              - Supports up to 3 in-order commit markings per cycle from WB,
//                flush of speculative (uncommitted) entries, and retired drain.
// ============================================================================
module p8_store_buffer #(
    parameter int P_SBUF_DEPTH = 6,
    parameter int P_PA_W       = p8_pkg::p_pa_w,
    parameter int P_XLEN       = p8_pkg::p_xlen,
    parameter int P_TAG_W      = 4,
    parameter int P_ROB_DEPTH  = 12
) (
    input  wire logic                 clk,
    input  wire logic                 rst_n,

    // Global pipeline flush (squashes uncommitted speculative entries only)
    input  wire logic                 i_flush,

    // Store allocation port (MEM1)
    input  wire logic                 i_alloc_valid,
    output logic                 o_alloc_ready,
    input  wire logic [P_PA_W-1:0]    i_alloc_pa,
    input  wire logic [63:0]          i_alloc_data,
    input  wire logic [7:0]           i_alloc_mask,
    input  wire logic [P_TAG_W-1:0]   i_alloc_commit_id,
    input  wire logic                 i_alloc_is_mmio,

    // ROB head ID for age-ordered store-to-load disambiguation
    input  wire logic [P_TAG_W-1:0]   i_rob_head_id,

    // Load lookup port 0 (MEM1 inputs -> registered MEM2 outputs)
    input  wire logic                 i_ld0_valid,
    input  wire logic [P_PA_W-1:0]    i_ld0_pa,
    input  wire logic [7:0]           i_ld0_mask,
    input  wire logic [P_TAG_W-1:0]   i_ld0_commit_id,
    output logic                 o_ld0_fwd_valid,
    output logic [7:0]           o_ld0_fwd_mask,
    output logic [63:0]          o_ld0_fwd_data,
    output logic                 o_ld0_partial_replay,

    // Load lookup port 1 (MEM1 inputs -> registered MEM2 outputs)
    input  wire logic                 i_ld1_valid,
    input  wire logic [P_PA_W-1:0]    i_ld1_pa,
    input  wire logic [7:0]           i_ld1_mask,
    input  wire logic [P_TAG_W-1:0]   i_ld1_commit_id,
    output logic                 o_ld1_fwd_valid,
    output logic [7:0]           o_ld1_fwd_mask,
    output logic [63:0]          o_ld1_fwd_data,
    output logic                 o_ld1_partial_replay,

    // In-order commit marking from WB (up to 3-wide)
    input  wire logic                 i_commit0_valid,
    input  wire logic [P_TAG_W-1:0]   i_commit0_id,
    input  wire logic                 i_commit1_valid,
    input  wire logic [P_TAG_W-1:0]   i_commit1_id,
    input  wire logic                 i_commit2_valid,
    input  wire logic [P_TAG_W-1:0]   i_commit2_id,

    // Retired drain port (oldest committed entry -> L1D / AXI)
    output logic                 o_drain_valid,
    input  wire logic                 i_drain_ready,
    output logic [P_PA_W-1:0]    o_drain_pa,
    output logic [63:0]          o_drain_data,
    output logic [7:0]           o_drain_mask,
    output logic                 o_drain_is_mmio,

    // Status outputs
    output logic                 o_full,
    output logic                 o_empty,
    output logic                 o_has_uncommitted
);

    localparam int p_bus_w     = 64;
    localparam int p_dw_addr_w = P_PA_W - 3;
    localparam int p_pa_b3_hi        = (p_dw_addr_w > 40) ? 39 : (p_dw_addr_w - 1);
    localparam int p_pa_b4_lo        = (p_dw_addr_w > 40) ? 40 : (p_dw_addr_w - 1);

    logic unused_xlen_param;
    assign unused_xlen_param = (P_XLEN == 0);
    localparam int p_cnt_w     = $clog2(P_SBUF_DEPTH + 1);

    // Explicitly mark unused sub-doubleword address bits
    logic [2:0] unused_alloc_pa_lo;
    logic [2:0] unused_ld0_pa_lo;
    logic [2:0] unused_ld1_pa_lo;

    assign unused_alloc_pa_lo = i_alloc_pa[2:0];
    assign unused_ld0_pa_lo   = i_ld0_pa[2:0];
    assign unused_ld1_pa_lo   = i_ld1_pa[2:0];

    // -------------------------------------------------------------------------
    // Storage arrays (age-ordered shifting FIFO: 0 = oldest, count-1 = newest)
    // -------------------------------------------------------------------------
    logic [P_SBUF_DEPTH-1:0] valid_q;
    logic [P_SBUF_DEPTH-1:0] committed_q;
    logic [P_SBUF_DEPTH-1:0] is_mmio_q;
    logic [p_dw_addr_w-1:0]  pa_dw_q     [0:P_SBUF_DEPTH-1];
    logic [p_bus_w-1:0]      data_q      [0:P_SBUF_DEPTH-1];
    logic [7:0]              mask_q      [0:P_SBUF_DEPTH-1];
    logic [P_TAG_W-1:0]      commit_id_q [0:P_SBUF_DEPTH-1];
    localparam int p_banks_per_entry = 9;
    localparam int p_total_banks     = P_SBUF_DEPTH * p_banks_per_entry + 1;
    logic [p_cnt_w-1:0]       count_q;
    logic [P_SBUF_DEPTH:0]    count_eq_q;
    (* keep *) logic [p_total_banks-1:0]     valid_0_rep_q;
    (* keep *) logic [p_total_banks-1:0]     committed_0_rep_q;
    (* keep *) logic [P_SBUF_DEPTH-1:0]      valid_0_ent_rep_q;
    (* keep *) logic [P_SBUF_DEPTH-1:0]      committed_0_ent_rep_q;
    (* keep *) logic [p_banks_per_entry-1:0] count_pair_rep_q [0:P_SBUF_DEPTH-1];
    logic [P_SBUF_DEPTH-1:0]                 valid_ld_rep_q [0:3];

    // -------------------------------------------------------------------------
    // Registered MEM2 load lookup outputs
    // -------------------------------------------------------------------------
    logic                    ld0_fwd_valid_q;
    logic [7:0]              ld0_fwd_mask_q;
    logic [p_bus_w-1:0]      ld0_fwd_data_q;
    logic                    ld0_partial_replay_q;

    logic                    ld1_fwd_valid_q;
    logic [7:0]              ld1_fwd_mask_q;
    logic [p_bus_w-1:0]      ld1_fwd_data_q;
    logic                    ld1_partial_replay_q;

    // -------------------------------------------------------------------------
    // Control & status signals
    // -------------------------------------------------------------------------
    logic                    drain_fire;
    logic                    coalesce_fire;
    logic                    shift_fire;
    logic                    alloc_fire;
    logic [P_SBUF_DEPTH-1:0] commit_match;
    logic [P_SBUF_DEPTH-1:0] committed_after_mark;
    logic [p_cnt_w-1:0]      committed_cnt;
    logic [p_cnt_w-1:0]      count_nxt;
    logic                    unused_co_inc;
    logic                    unused_co_dec;
    logic [p_cnt_w-1:0]      count_plus_one;
    logic [p_cnt_w-1:0]      count_minus_one;

    assign o_drain_valid     = valid_q[0] && committed_q[0];
    assign o_drain_pa        = {pa_dw_q[0], 3'b000};
    assign o_drain_data      = data_q[0];
    assign o_drain_mask      = mask_q[0];
    assign o_drain_is_mmio   = is_mmio_q[0];

    assign o_full            = (count_q == p_cnt_w'(P_SBUF_DEPTH));
    assign o_empty           = (count_q == '0);
    assign o_has_uncommitted = |(valid_q & (~committed_q));

    assign drain_fire        = o_drain_valid && i_drain_ready;

    // A520 Committed Write-Combining: coalesce oldest two committed non-MMIO
    // stores targeting the same 8-byte doubleword PA when not draining/flushing.
    generate
        if (P_SBUF_DEPTH >= 2) begin : g_coalesce_cond
            assign coalesce_fire = valid_q[0] && valid_q[1]
                                && committed_q[0] && committed_q[1]
                                && (!is_mmio_q[0]) && (!is_mmio_q[1])
                                && (pa_dw_q[0] == pa_dw_q[1])
                                && (!drain_fire)
                                && (!i_flush);
        end
        else begin : g_no_coalesce_cond
            assign coalesce_fire = 1'b0;
        end
    endgenerate

    assign shift_fire        = drain_fire || coalesce_fire;
    assign o_alloc_ready     = (!o_full) || shift_fire;
    assign alloc_fire        = i_alloc_valid && o_alloc_ready && (!i_flush);

    // Byte-wise coalesced data for entry 0 (newer entry 1 bytes take priority)
    logic [p_bus_w-1:0] coalesce_data_0;
    generate
        if (P_SBUF_DEPTH >= 2) begin : g_coalesce_data
            for (genvar g_cb = 0; g_cb < 8; g_cb = g_cb + 1) begin : g_cb_lane
                assign coalesce_data_0[g_cb * 8 +: 8] =
                    ((!mask_q[1][g_cb]) && mask_q[0][g_cb]) ? data_q[0][g_cb * 8 +: 8]
                                                            : data_q[1][g_cb * 8 +: 8];
            end
        end
        else begin : g_no_coalesce_data
            assign coalesce_data_0 = data_q[0];
        end
    endgenerate

    assign {unused_co_inc, count_plus_one}  = {1'b0, count_q} + {{p_cnt_w{1'b0}}, 1'b1};
    assign {unused_co_dec, count_minus_one} = {1'b0, count_q} - {{p_cnt_w{1'b0}}, 1'b1};

    // Commit matching (parallel across all entries and all 3 WB commit ports)
    genvar g_c;
    generate
        for (g_c = 0; g_c < P_SBUF_DEPTH; g_c = g_c + 1) begin : g_commit_cmp
            logic match_c0;
            logic match_c1;
            logic match_c2;

            assign match_c0 = i_commit0_valid && (commit_id_q[g_c] == i_commit0_id);
            assign match_c1 = i_commit1_valid && (commit_id_q[g_c] == i_commit1_id);
            assign match_c2 = i_commit2_valid && (commit_id_q[g_c] == i_commit2_id);

            assign commit_match[g_c] =
                valid_q[g_c] && (!committed_q[g_c]) && (match_c0 || match_c1 || match_c2);

            assign committed_after_mark[g_c] =
                valid_q[g_c] && (committed_q[g_c] || ((!i_flush) && commit_match[g_c]));
        end
    endgenerate

    // Balanced popcount of remaining committed entries (used when i_flush drops speculative tail)
    logic [P_SBUF_DEPTH-1:0] committed_valid_vec;
    assign committed_valid_vec = valid_q & committed_q;

    always_comb begin
        if (P_SBUF_DEPTH == 6) begin
            logic [1:0] sum_pair0;
            logic [1:0] sum_pair1;
            logic [1:0] sum_pair2;
            sum_pair0     = {1'b0, committed_valid_vec[0]} + {1'b0, committed_valid_vec[1]};
            sum_pair1     = {1'b0, committed_valid_vec[2]} + {1'b0, committed_valid_vec[3]};
            sum_pair2     = {1'b0, committed_valid_vec[4]} + {1'b0, committed_valid_vec[5]};
            committed_cnt = p_cnt_w'({1'b0, sum_pair0} + {1'b0, sum_pair1} + {1'b0, sum_pair2});
        end
        else begin
            committed_cnt = '0;
            for (int i = 0; i < P_SBUF_DEPTH; i = i + 1) begin
                if (committed_valid_vec[i]) begin
                    committed_cnt = committed_cnt + p_cnt_w'(1);
                end
            end
        end
    end

    // Target slot for allocation and next entry count
    always_comb begin
        count_nxt  = count_q;

        if (i_flush) begin
            if (drain_fire) begin
                count_nxt = committed_cnt - p_cnt_w'(1);
            end
            else begin
                count_nxt = committed_cnt;
            end
        end
        else if (alloc_fire && (!shift_fire)) begin
            count_nxt = count_plus_one;
        end
        else if ((!alloc_fire) && shift_fire) begin
            count_nxt = count_minus_one;
        end
    end

    // -------------------------------------------------------------------------
    // Parallel 2-Port Byte-Wise Load Lookup in MEM1
    // Oldest-to-newest per-byte precedence across all older matching entries
    // (entry 0 = oldest, entry P_SBUF_DEPTH-1 = newest).
    // -------------------------------------------------------------------------
    logic [p_dw_addr_w-1:0]  ld0_pa_dw;
    logic [p_dw_addr_w-1:0]  ld1_pa_dw;

    logic [P_SBUF_DEPTH-1:0] ld0_addr_match;
    logic [P_SBUF_DEPTH-1:0] ld1_addr_match;

    assign ld0_pa_dw = i_ld0_pa[P_PA_W-1:3];
    assign ld1_pa_dw = i_ld1_pa[P_PA_W-1:3];

    logic unused_rob_depth_param;
    assign unused_rob_depth_param = (P_ROB_DEPTH == 0);

    logic ld0_ge_head;
    logic ld1_ge_head;
    assign ld0_ge_head = (i_ld0_commit_id >= i_rob_head_id);
    assign ld1_ge_head = (i_ld1_commit_id >= i_rob_head_id);

    genvar g_l;
    generate
        for (g_l = 0; g_l < P_SBUF_DEPTH; g_l = g_l + 1) begin : g_load_cmp
            logic st_ge_head;
            logic ld0_age_older;
            logic ld1_age_older;
            logic ld0_st_is_older;
            logic ld1_st_is_older;

            assign st_ge_head    = (commit_id_q[g_l] >= i_rob_head_id);
            assign ld0_age_older = (st_ge_head == ld0_ge_head) ? (commit_id_q[g_l] < i_ld0_commit_id) : st_ge_head;
            assign ld1_age_older = (st_ge_head == ld1_ge_head) ? (commit_id_q[g_l] < i_ld1_commit_id) : st_ge_head;

            assign ld0_st_is_older = committed_q[g_l] || commit_match[g_l] || ld0_age_older;
            assign ld1_st_is_older = committed_q[g_l] || commit_match[g_l] || ld1_age_older;

            assign ld0_addr_match[g_l] = ld0_st_is_older && (pa_dw_q[g_l] == ld0_pa_dw);
            assign ld1_addr_match[g_l] = ld1_st_is_older && (pa_dw_q[g_l] == ld1_pa_dw);
        end
    endgenerate

    // Per-byte newest-matching-entry selection (8 independent byte lanes)
    logic [7:0]        ld0_fwd_mask_d;
    logic [7:0]        ld1_fwd_mask_d;
    logic [p_bus_w-1:0] ld0_fwd_data_d;
    logic [p_bus_w-1:0] ld1_fwd_data_d;
    logic              ld0_hit_any;
    logic              ld0_full_cover;
    logic              ld0_fwd_valid_d;
    logic              ld0_partial_replay_d;
    logic              ld1_hit_any;
    logic              ld1_full_cover;
    logic              ld1_fwd_valid_d;
    logic              ld1_partial_replay_d;

    genvar g_by;
    generate
        for (g_by = 0; g_by < 8; g_by = g_by + 1) begin : g_ld_byte
            logic [P_SBUF_DEPTH-1:0] b_ld0_hit;
            logic [P_SBUF_DEPTH-1:0] b_ld1_hit;
            logic [P_SBUF_DEPTH-1:0] b_ld0_oh;
            logic [P_SBUF_DEPTH-1:0] b_ld1_oh;
            logic [7:0]              b_ld0_data;
            logic [7:0]              b_ld1_data;

            for (genvar ge = 0; ge < P_SBUF_DEPTH; ge = ge + 1) begin : g_be
                assign b_ld0_hit[ge] = valid_ld_rep_q[g_by >> 1][ge] && ld0_addr_match[ge] && mask_q[ge][g_by] && i_ld0_mask[g_by];
                assign b_ld1_hit[ge] = valid_ld_rep_q[g_by >> 1][ge] && ld1_addr_match[ge] && mask_q[ge][g_by] && i_ld1_mask[g_by];

                if (ge == (P_SBUF_DEPTH - 1)) begin : g_btop
                    assign b_ld0_oh[ge] = b_ld0_hit[ge];
                    assign b_ld1_oh[ge] = b_ld1_hit[ge];
                end
                else begin : g_blo
                    assign b_ld0_oh[ge] = b_ld0_hit[ge] && (~(|b_ld0_hit[P_SBUF_DEPTH-1:ge+1]));
                    assign b_ld1_oh[ge] = b_ld1_hit[ge] && (~(|b_ld1_hit[P_SBUF_DEPTH-1:ge+1]));
                end
            end

            assign ld0_fwd_mask_d[g_by] = i_ld0_valid && (!i_flush) && (|b_ld0_hit);
            assign ld1_fwd_mask_d[g_by] = i_ld1_valid && (!i_flush) && (|b_ld1_hit);

            always_comb begin
                b_ld0_data = 8'd0;
                b_ld1_data = 8'd0;
                for (int i = 0; i < P_SBUF_DEPTH; i = i + 1) begin
                    b_ld0_data = b_ld0_data | ({8{b_ld0_oh[i]}} & data_q[i][g_by*8 +: 8]);
                    b_ld1_data = b_ld1_data | ({8{b_ld1_oh[i]}} & data_q[i][g_by*8 +: 8]);
                end
            end

            assign ld0_fwd_data_d[g_by*8 +: 8] = b_ld0_data;
            assign ld1_fwd_data_d[g_by*8 +: 8] = b_ld1_data;
        end
    endgenerate

    assign ld0_hit_any          = |ld0_fwd_mask_d;
    assign ld0_full_cover       = (ld0_fwd_mask_d == i_ld0_mask);
    assign ld0_fwd_valid_d      = i_ld0_valid && (!i_flush) && ld0_hit_any && ld0_full_cover;
    assign ld0_partial_replay_d = i_ld0_valid && (!i_flush) && ld0_hit_any && (!ld0_full_cover);

    assign ld1_hit_any          = |ld1_fwd_mask_d;
    assign ld1_full_cover       = (ld1_fwd_mask_d == i_ld1_mask);
    assign ld1_fwd_valid_d      = i_ld1_valid && (!i_flush) && ld1_hit_any && ld1_full_cover;
    assign ld1_partial_replay_d = i_ld1_valid && (!i_flush) && ld1_hit_any && (!ld1_full_cover);

    // -------------------------------------------------------------------------
    // Fanout-balanced 2-level per-entry / per-slice drain & alloc enables
    // Level 1: entry_alloc_hit[0..P_SBUF_DEPTH-1] (fanout = 6 on i_alloc_valid)
    // Level 2: bank_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][k]
    // Note: for i < P_SBUF_DEPTH, (shift ? count_eq_q[i+1] : count_eq_q[i])
    // already guarantees (!o_full) || shift, so no separate o_full gate is needed.
    // -------------------------------------------------------------------------
    logic [p_total_banks-1:0] drain_fire_b;
    logic [p_total_banks-1:0] shift_fire_b;
    logic [P_SBUF_DEPTH-1:0]  entry_drain_fire;
    logic [P_SBUF_DEPTH-1:0]  entry_shift_fire;
    logic [P_SBUF_DEPTH-1:0]  entry_alloc_hit;
    logic                     alloc_en_nf;

    assign alloc_en_nf = i_alloc_valid && (!i_flush);

    genvar g_bk;
    generate
        for (g_bk = 0; g_bk < p_total_banks; g_bk = g_bk + 1) begin : g_sbuf_bank
            assign drain_fire_b[g_bk] = valid_0_rep_q[g_bk] && committed_0_rep_q[g_bk] && i_drain_ready;
            assign shift_fire_b[g_bk] = drain_fire_b[g_bk] || coalesce_fire;
        end
    endgenerate

    genvar g_ent;
    generate
        for (g_ent = 0; g_ent < P_SBUF_DEPTH; g_ent = g_ent + 1) begin : g_sbuf_ent_alloc
            assign entry_drain_fire[g_ent] = valid_0_ent_rep_q[g_ent] && committed_0_ent_rep_q[g_ent] && i_drain_ready;
            assign entry_shift_fire[g_ent] = entry_drain_fire[g_ent] || coalesce_fire;
            assign entry_alloc_hit[g_ent]  = alloc_en_nf &&
                                             (entry_shift_fire[g_ent] ? count_eq_q[g_ent + 1] : count_eq_q[g_ent]);
        end
    endgenerate

    // Next-state values for entry 0 (used to update replicated valid_0_rep_q / committed_0_rep_q)
    logic valid_0_nxt;
    logic committed_0_nxt;

    always_comb begin
        if (shift_fire_b[p_total_banks-1]) begin
            if (P_SBUF_DEPTH > 1) begin
                valid_0_nxt     = i_flush ? (valid_q[1] && committed_q[1]) : valid_q[1];
                committed_0_nxt = i_flush ? (valid_q[1] && committed_q[1]) : committed_after_mark[1];
            end
            else begin
                valid_0_nxt     = 1'b0;
                committed_0_nxt = 1'b0;
            end
        end
        else begin
            valid_0_nxt     = i_flush ? (valid_q[0] && committed_q[0]) : valid_q[0];
            committed_0_nxt = i_flush ? (valid_q[0] && committed_q[0]) : committed_after_mark[0];
        end

        if (entry_alloc_hit[0]) begin
            valid_0_nxt     = 1'b1;
            committed_0_nxt = 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // Sequential state updates (banked to <= 32 FFs per enable cone)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_q           <= '0;
            committed_q       <= '0;
            is_mmio_q         <= '0;
            count_q           <= '0;
            count_eq_q        <= {{P_SBUF_DEPTH{1'b0}}, 1'b1};
            valid_0_rep_q         <= '0;
            committed_0_rep_q     <= '0;
            valid_0_ent_rep_q     <= '0;
            committed_0_ent_rep_q <= '0;
            for (int i = 0; i < P_SBUF_DEPTH; i = i + 1) begin
                count_pair_rep_q[i] <= (i == 0) ? {p_banks_per_entry{1'b1}} : '0;
            end
            for (int s = 0; s < 4; s = s + 1) begin
                valid_ld_rep_q[s] <= '0;
            end
        end
        else begin
            count_q           <= count_nxt;
            for (int j = 0; j <= P_SBUF_DEPTH; j = j + 1) begin
                count_eq_q[j] <= (count_nxt == p_cnt_w'(j));
            end
            for (int i = 0; i < P_SBUF_DEPTH; i = i + 1) begin
                count_pair_rep_q[i] <= {p_banks_per_entry{(count_nxt == p_cnt_w'(i)) || (count_nxt == p_cnt_w'(i + 1))}};
            end
            valid_0_rep_q         <= {p_total_banks{valid_0_nxt}};
            committed_0_rep_q     <= {p_total_banks{committed_0_nxt}};
            valid_0_ent_rep_q     <= {P_SBUF_DEPTH{valid_0_nxt}};
            committed_0_ent_rep_q <= {P_SBUF_DEPTH{committed_0_nxt}};

            for (int i = 0; i < P_SBUF_DEPTH; i = i + 1) begin
                logic b0_shift;
                logic b0_alloc_hit;
                b0_shift     = shift_fire_b[i * p_banks_per_entry + 0];
                b0_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][0];

                if (b0_shift) begin
                    if (i < (P_SBUF_DEPTH - 1)) begin
                        if (i_flush) begin
                            valid_q[i]     <= valid_q[i + 1] && committed_q[i + 1];
                            committed_q[i] <= valid_q[i + 1] && committed_q[i + 1];
                            for (int s = 0; s < 4; s = s + 1) valid_ld_rep_q[s][i] <= valid_q[i + 1] && committed_q[i + 1];
                        end
                        else begin
                            valid_q[i]     <= valid_q[i + 1];
                            committed_q[i] <= committed_after_mark[i + 1];
                            for (int s = 0; s < 4; s = s + 1) valid_ld_rep_q[s][i] <= valid_q[i + 1];
                        end
                        is_mmio_q[i]   <= is_mmio_q[i + 1];
                        mask_q[i]      <= ((i == 0) && coalesce_fire) ? (mask_q[1] | mask_q[0]) : mask_q[i + 1];
                        commit_id_q[i] <= commit_id_q[i + 1];
                    end
                    else begin
                        valid_q[i]     <= 1'b0;
                        committed_q[i] <= 1'b0;
                        is_mmio_q[i]   <= 1'b0;
                        for (int s = 0; s < 4; s = s + 1) valid_ld_rep_q[s][i] <= 1'b0;
                    end
                end
                else begin
                    if (i_flush) begin
                        valid_q[i]     <= valid_q[i] && committed_q[i];
                        committed_q[i] <= valid_q[i] && committed_q[i];
                        for (int s = 0; s < 4; s = s + 1) valid_ld_rep_q[s][i] <= valid_q[i] && committed_q[i];
                    end
                    else begin
                        committed_q[i] <= committed_after_mark[i];
                    end
                end

                if (b0_alloc_hit) begin
                    valid_q[i]     <= 1'b1;
                    for (int s = 0; s < 4; s = s + 1) valid_ld_rep_q[s][i] <= 1'b1;
                    committed_q[i] <= 1'b0;
                    is_mmio_q[i]   <= i_alloc_is_mmio;
                    mask_q[i]      <= i_alloc_mask;
                    commit_id_q[i] <= i_alloc_commit_id;
                end
            end
        end
    end

    // Datapath payload arrays (no reset; 8 banks per entry, <= 14 FFs for PA, 16 FFs per data bank)
    always_ff @(posedge clk) begin
        for (int i = 0; i < P_SBUF_DEPTH; i = i + 1) begin
            logic b1_shift, b1_alloc_hit;
            logic b2_shift, b2_alloc_hit;
            logic b3_shift, b3_alloc_hit;
            logic b4_shift, b4_alloc_hit;
            logic b5_shift, b5_alloc_hit;
            logic b6_shift, b6_alloc_hit;
            logic b7_shift, b7_alloc_hit;
            logic b8_shift, b8_alloc_hit;

            b1_shift     = shift_fire_b[i * p_banks_per_entry + 1];
            b1_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][1];

            b2_shift     = shift_fire_b[i * p_banks_per_entry + 2];
            b2_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][2];

            b3_shift     = shift_fire_b[i * p_banks_per_entry + 3];
            b3_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][3];

            b4_shift     = shift_fire_b[i * p_banks_per_entry + 4];
            b4_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][4];

            b5_shift     = shift_fire_b[i * p_banks_per_entry + 5];
            b5_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][5];

            b6_shift     = shift_fire_b[i * p_banks_per_entry + 6];
            b6_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][6];

            b7_shift     = shift_fire_b[i * p_banks_per_entry + 7];
            b7_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][7];

            b8_shift     = shift_fire_b[i * p_banks_per_entry + 8];
            b8_alloc_hit = entry_alloc_hit[i] && count_pair_rep_q[i][8];

            if (b1_alloc_hit) begin
                pa_dw_q[i][13:0] <= i_alloc_pa[16:3];
            end
            else if (b1_shift && (i < (P_SBUF_DEPTH - 1))) begin
                pa_dw_q[i][13:0] <= pa_dw_q[i + 1][13:0];
            end

            if (b2_alloc_hit) begin
                pa_dw_q[i][26:14] <= i_alloc_pa[29:17];
            end
            else if (b2_shift && (i < (P_SBUF_DEPTH - 1))) begin
                pa_dw_q[i][26:14] <= pa_dw_q[i + 1][26:14];
            end

            if (P_PA_W > 43) begin : g_pa_hi_wide
                if (b3_alloc_hit) begin
                    pa_dw_q[i][p_pa_b3_hi:27] <= i_alloc_pa[p_pa_b3_hi+3:30];
                end
                else if (b3_shift && (i < (P_SBUF_DEPTH - 1))) begin
                    pa_dw_q[i][p_pa_b3_hi:27] <= pa_dw_q[i + 1][p_pa_b3_hi:27];
                end

                if (b4_alloc_hit) begin
                    pa_dw_q[i][p_dw_addr_w-1:p_pa_b4_lo] <= i_alloc_pa[P_PA_W-1:p_pa_b4_lo+3];
                end
                else if (b4_shift && (i < (P_SBUF_DEPTH - 1))) begin
                    pa_dw_q[i][p_dw_addr_w-1:p_pa_b4_lo] <= pa_dw_q[i + 1][p_dw_addr_w-1:p_pa_b4_lo];
                end
            end else begin : g_pa_hi_narrow
                if (b3_alloc_hit) begin
                    pa_dw_q[i][p_dw_addr_w-1:27] <= i_alloc_pa[P_PA_W-1:30];
                end
                else if (b3_shift && (i < (P_SBUF_DEPTH - 1))) begin
                    pa_dw_q[i][p_dw_addr_w-1:27] <= pa_dw_q[i + 1][p_dw_addr_w-1:27];
                end
            end

            if (b5_alloc_hit) begin
                data_q[i][15:0] <= i_alloc_data[15:0];
            end
            else if (b5_shift && (i < (P_SBUF_DEPTH - 1))) begin
                data_q[i][15:0] <= ((i == 0) && coalesce_fire) ? coalesce_data_0[15:0] : data_q[i + 1][15:0];
            end

            if (b6_alloc_hit) begin
                data_q[i][31:16] <= i_alloc_data[31:16];
            end
            else if (b6_shift && (i < (P_SBUF_DEPTH - 1))) begin
                data_q[i][31:16] <= ((i == 0) && coalesce_fire) ? coalesce_data_0[31:16] : data_q[i + 1][31:16];
            end

            if (b7_alloc_hit) begin
                data_q[i][47:32] <= i_alloc_data[47:32];
            end
            else if (b7_shift && (i < (P_SBUF_DEPTH - 1))) begin
                data_q[i][47:32] <= ((i == 0) && coalesce_fire) ? coalesce_data_0[47:32] : data_q[i + 1][47:32];
            end

            if (b8_alloc_hit) begin
                data_q[i][p_bus_w-1:48] <= i_alloc_data[p_bus_w-1:48];
            end
            else if (b8_shift && (i < (P_SBUF_DEPTH - 1))) begin
                data_q[i][p_bus_w-1:48] <= ((i == 0) && coalesce_fire) ? coalesce_data_0[p_bus_w-1:48] : data_q[i + 1][p_bus_w-1:48];
            end
        end
    end

    // Register MEM1 -> MEM2 lookup results
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ld0_fwd_valid_q      <= 1'b0;
            ld0_fwd_mask_q       <= 8'h00;
            ld0_partial_replay_q <= 1'b0;
            ld1_fwd_valid_q      <= 1'b0;
            ld1_fwd_mask_q       <= 8'h00;
            ld1_partial_replay_q <= 1'b0;
        end
        else begin
            ld0_fwd_valid_q      <= ld0_fwd_valid_d;
            ld0_fwd_mask_q       <= ld0_fwd_mask_d;
            ld0_partial_replay_q <= ld0_partial_replay_d;
            ld1_fwd_valid_q      <= ld1_fwd_valid_d;
            ld1_fwd_mask_q       <= ld1_fwd_mask_d;
            ld1_partial_replay_q <= ld1_partial_replay_d;
        end
    end

    always_ff @(posedge clk) begin
        ld0_fwd_data_q <= ld0_fwd_data_d;
        ld1_fwd_data_q <= ld1_fwd_data_d;
    end

    assign o_ld0_fwd_valid      = ld0_fwd_valid_q;
    assign o_ld0_fwd_mask       = ld0_fwd_mask_q;
    assign o_ld0_fwd_data       = ld0_fwd_data_q;
    assign o_ld0_partial_replay = ld0_partial_replay_q;

    assign o_ld1_fwd_valid      = ld1_fwd_valid_q;
    assign o_ld1_fwd_mask       = ld1_fwd_mask_q;
    assign o_ld1_fwd_data       = ld1_fwd_data_q;
    assign o_ld1_partial_replay = ld1_partial_replay_q;

endmodule

`default_nettype wire
