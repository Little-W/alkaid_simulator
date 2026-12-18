`default_nettype none

// ============================================================================
// Module: p8_store_buffer
// Description: Compact Circular-Buffer Store Buffer (Pure RTL, 0 Pragmas)
// - Power-of-2 circular buffer eliminates all payload shift muxes (pure FDRE
//   payload storage with per-slot allocation CE + RAM32M drain/byte arrays).
// - 3-bit-grouped CARRY4 wide PA comparators for STLF.
// - When P_NUM_LOAD_PORTS == 1, gates off the entire ld1 STLF lookup/mux/FFs.
// - Preserves 100% STLF age-ordered byte-merging, partial-overlap stall,
//   3-port commit, in-order flush squash, and back-to-back drain correctness.
// ============================================================================
module p8_store_buffer #(
    parameter int          P_SBUF_DEPTH     = 2,
    parameter int unsigned P_NUM_LOAD_PORTS = 1,
    parameter int          P_PA_W           = p8_pkg::p_pa_w,
    parameter int          P_XLEN           = p8_pkg::p_xlen,
    parameter int          P_TAG_W          = 5,
    parameter int          P_ROB_DEPTH      = 32,
    parameter bit          P_ENABLE_COALESCE = 1'b1
) (
    input  wire logic                 clk,
    input  wire logic                 rst_n,

    input  wire logic                 i_flush,

    input  wire logic                 i_alloc_valid,
    output logic                      o_alloc_ready,
    input  wire logic [P_PA_W-1:0]    i_alloc_pa,
    input  wire logic [63:0]          i_alloc_data,
    input  wire logic [7:0]           i_alloc_mask,
    input  wire logic [P_TAG_W-1:0]   i_alloc_commit_id,
    input  wire logic                 i_alloc_is_mmio,

    input  wire logic [P_TAG_W-1:0]   i_rob_head_id,

    input  wire logic                 i_ld0_valid,
    input  wire logic [P_PA_W-1:0]    i_ld0_pa,
    input  wire logic [7:0]           i_ld0_mask,
    input  wire logic [P_TAG_W-1:0]   i_ld0_commit_id,
    output logic                      o_ld0_fwd_valid,
    output logic [7:0]                o_ld0_fwd_mask,
    output logic [63:0]               o_ld0_fwd_data,
    output logic                      o_ld0_partial_replay,

    input  wire logic                 i_ld1_valid,
    input  wire logic [P_PA_W-1:0]    i_ld1_pa,
    input  wire logic [7:0]           i_ld1_mask,
    input  wire logic [P_TAG_W-1:0]   i_ld1_commit_id,
    output logic                      o_ld1_fwd_valid,
    output logic [7:0]                o_ld1_fwd_mask,
    output logic [63:0]               o_ld1_fwd_data,
    output logic                      o_ld1_partial_replay,

    input  wire logic                 i_commit0_valid,
    input  wire logic [P_TAG_W-1:0]   i_commit0_id,
    input  wire logic                 i_commit1_valid,
    input  wire logic [P_TAG_W-1:0]   i_commit1_id,
    input  wire logic                 i_commit2_valid,
    input  wire logic [P_TAG_W-1:0]   i_commit2_id,

    output logic                      o_drain_valid,
    input  wire logic                 i_drain_ready,
    output logic [P_PA_W-1:0]         o_drain_pa,
    output logic [63:0]               o_drain_data,
    output logic [7:0]                o_drain_mask,
    output logic                      o_drain_is_mmio,

    output logic                      o_full,
    output logic                      o_empty,
    output logic                      o_has_uncommitted
);

    localparam int p_bus_w     = 64;
    localparam int p_dw_addr_w = P_PA_W - 3;
    localparam int p_cnt_w     = $clog2(P_SBUF_DEPTH + 1);
    localparam int p_idx_w     = (P_SBUF_DEPTH > 1) ? $clog2(P_SBUF_DEPTH) : 1;

    // Circular buffer storage (head_q = oldest, tail_q = next allocation slot)
    logic [P_SBUF_DEPTH-1:0] valid_q;
    logic [P_SBUF_DEPTH-1:0] committed_q;
    logic [P_SBUF_DEPTH-1:0] is_mmio_q;
    logic [p_dw_addr_w-1:0]  pa_dw_q     [0:P_SBUF_DEPTH-1];
    logic [7:0]              mask_q      [0:P_SBUF_DEPTH-1];
    logic [P_TAG_W-1:0]      commit_id_q [0:P_SBUF_DEPTH-1];

    logic [p_idx_w-1:0]      head_q;
    logic [p_idx_w-1:0]      tail_q;
    logic [p_cnt_w-1:0]      count_q;

    // Registered MEM2 load lookup outputs (Port 0)
    logic                    ld0_fwd_valid_q;
    logic [7:0]              ld0_fwd_mask_q;
    logic [p_bus_w-1:0]      ld0_fwd_data_q;
    logic                    ld0_partial_replay_q;

    logic                    drain_fire;
    logic                    alloc_fire;
    logic [P_SBUF_DEPTH-1:0] commit_match;
    logic [P_SBUF_DEPTH-1:0] committed_after_mark;
    logic [p_cnt_w-1:0]      committed_cnt;
    logic [p_idx_w-1:0]      head_nxt;
    logic [p_idx_w-1:0]      tail_nxt;
    logic [p_cnt_w-1:0]      count_nxt;

    logic [p_dw_addr_w-1:0] pa_dw_ram [0:P_SBUF_DEPTH-1];
    logic [7:0]             mask_ram  [0:P_SBUF_DEPTH-1];

    always_ff @(posedge clk) begin
        if (alloc_fire) begin
            pa_dw_ram[tail_q] <= i_alloc_pa[P_PA_W-1:3];
            mask_ram[tail_q]  <= i_alloc_mask;
        end
    end

    assign o_drain_valid     = valid_q[head_q] && committed_q[head_q];
    assign o_drain_pa        = {pa_dw_ram[head_q], 3'b000};
    assign o_drain_mask      = mask_ram[head_q];
    assign o_drain_is_mmio   = is_mmio_q[head_q];

    assign o_full            = (count_q == p_cnt_w'(P_SBUF_DEPTH));
    assign o_empty           = (count_q == '0);
    assign o_has_uncommitted = |(valid_q & (~committed_q));
    assign drain_fire        = o_drain_valid && i_drain_ready;
    assign o_alloc_ready     = (!o_full) || drain_fire;
    assign alloc_fire        = i_alloc_valid && o_alloc_ready && (!i_flush);

    // Commit matching (3-port)
    genvar g_c;
    generate
        for (g_c = 0; g_c < P_SBUF_DEPTH; g_c = g_c + 1) begin : g_commit_cmp
            assign commit_match[g_c] = valid_q[g_c] && (!committed_q[g_c]) && (
                (i_commit0_valid && (commit_id_q[g_c] == i_commit0_id)) ||
                (i_commit1_valid && (commit_id_q[g_c] == i_commit1_id)) ||
                (i_commit2_valid && (commit_id_q[g_c] == i_commit2_id))
            );
            assign committed_after_mark[g_c] =
                valid_q[g_c] && (committed_q[g_c] || ((!i_flush) && commit_match[g_c]));
        end
    endgenerate

    // Popcount of committed entries (for in-order flush squash)
    always_comb begin
        committed_cnt = '0;
        for (int i = 0; i < P_SBUF_DEPTH; i = i + 1) begin
            if (valid_q[i] && committed_q[i]) begin
                committed_cnt = committed_cnt + p_cnt_w'(1);
            end
        end
    end

    always_comb begin
        head_nxt  = drain_fire ? (head_q + p_idx_w'(1)) : head_q;
        tail_nxt  = alloc_fire ? (tail_q + p_idx_w'(1)) : tail_q;
        count_nxt = count_q;

        if (i_flush) begin
            tail_nxt  = head_q + committed_cnt[p_idx_w-1:0];
            count_nxt = drain_fire ? (committed_cnt - p_cnt_w'(1)) : committed_cnt;
        end
        else if (alloc_fire && (!drain_fire)) begin
            count_nxt = count_q + p_cnt_w'(1);
        end
        else if ((!alloc_fire) && drain_fire) begin
            count_nxt = count_q - p_cnt_w'(1);
        end
    end

    // -------------------------------------------------------------------------
    // Port 0 Byte-Wise Load Forwarding (STLF, age-ordered from head_q)
    // -------------------------------------------------------------------------
    logic [p_dw_addr_w-1:0]  ld0_pa_dw;
    logic [P_SBUF_DEPTH-1:0] ld0_addr_match;
    logic                    ld0_ge_head;
    logic [P_SBUF_DEPTH-1:0] st_ge_head_vec;

    assign ld0_pa_dw   = i_ld0_pa[P_PA_W-1:3];
    assign ld0_ge_head = (i_ld0_commit_id >= i_rob_head_id);

    genvar g_l0;
    generate
        for (g_l0 = 0; g_l0 < P_SBUF_DEPTH; g_l0 = g_l0 + 1) begin : g_load0_cmp
            logic ld0_age_older;
            logic ld0_st_is_older;

            assign st_ge_head_vec[g_l0] = (commit_id_q[g_l0] >= i_rob_head_id);
            assign ld0_age_older        = (st_ge_head_vec[g_l0] == ld0_ge_head)
                                        ? (commit_id_q[g_l0] < i_ld0_commit_id)
                                        : st_ge_head_vec[g_l0];
            assign ld0_st_is_older      = committed_q[g_l0] || commit_match[g_l0] || ld0_age_older;

            localparam int p_cmp_grps = (p_dw_addr_w + 2) / 3;
            logic [p_cmp_grps-1:0] grp_eq;
            logic [p_cmp_grps:0]   cmp_sum;

            for (genvar gk = 0; gk < p_cmp_grps - 1; gk = gk + 1) begin : g_eq3
                assign grp_eq[gk] = (pa_dw_q[g_l0][gk*3 +: 3] == ld0_pa_dw[gk*3 +: 3]);
            end
            assign grp_eq[p_cmp_grps-1] = valid_q[g_l0] && ld0_st_is_older &&
                (pa_dw_q[g_l0][p_dw_addr_w-1 : (p_cmp_grps-1)*3] == ld0_pa_dw[p_dw_addr_w-1 : (p_cmp_grps-1)*3]);
            assign cmp_sum              = {1'b0, grp_eq} + (p_cmp_grps + 1)'(1);
            assign ld0_addr_match[g_l0] = cmp_sum[p_cmp_grps];
        end
    endgenerate

    logic [7:0]         ld0_fwd_mask_d;
    logic [p_bus_w-1:0] ld0_fwd_data_d;

    genvar g_by0;
    generate
        for (g_by0 = 0; g_by0 < 8; g_by0 = g_by0 + 1) begin : g_ld0_byte
            logic [P_SBUF_DEPTH-1:0] b_ld0_hit;
            logic [p_idx_w-1:0]      b_ld0_sel;

            for (genvar ge = 0; ge < P_SBUF_DEPTH; ge = ge + 1) begin : g_be0
                assign b_ld0_hit[ge] = ld0_addr_match[ge] && mask_q[ge][g_by0];
            end

            assign ld0_fwd_mask_d[g_by0] = i_ld0_valid && (!i_flush) && i_ld0_mask[g_by0] && (|b_ld0_hit);

            if (P_SBUF_DEPTH == 4) begin : g_sel4_0
                // Age-ordered youngest hit from head_q: single 6-input LUT per select bit
                always_comb begin
                    case (head_q)
                        2'd0: b_ld0_sel = b_ld0_hit[3] ? 2'd3 : b_ld0_hit[2] ? 2'd2 : b_ld0_hit[1] ? 2'd1 : 2'd0;
                        2'd1: b_ld0_sel = b_ld0_hit[0] ? 2'd0 : b_ld0_hit[3] ? 2'd3 : b_ld0_hit[2] ? 2'd2 : 2'd1;
                        2'd2: b_ld0_sel = b_ld0_hit[1] ? 2'd1 : b_ld0_hit[0] ? 2'd0 : b_ld0_hit[3] ? 2'd3 : 2'd2;
                        2'd3: b_ld0_sel = b_ld0_hit[2] ? 2'd2 : b_ld0_hit[1] ? 2'd1 : b_ld0_hit[0] ? 2'd0 : 2'd3;
                    endcase
                end
            end
            else begin : g_sel_gen_0
                always_comb begin
                    b_ld0_sel = '0;
                    for (int a = 0; a < P_SBUF_DEPTH; a = a + 1) begin
                        if (b_ld0_hit[head_q + p_idx_w'(a)]) begin
                            b_ld0_sel = head_q + p_idx_w'(a);
                        end
                    end
                end
            end

            logic [7:0] byte_ram [0:P_SBUF_DEPTH-1];
            always_ff @(posedge clk) begin
                if (alloc_fire) begin
                    byte_ram[tail_q] <= i_alloc_data[g_by0*8 +: 8];
                end
            end
            assign o_drain_data[g_by0*8 +: 8]   = byte_ram[head_q];
            assign ld0_fwd_data_d[g_by0*8 +: 8] = byte_ram[b_ld0_sel];
        end
    endgenerate

    logic ld0_hit_any;
    logic ld0_full_cover;
    logic ld0_fwd_valid_d;
    logic ld0_partial_replay_d;

    assign ld0_hit_any          = |ld0_fwd_mask_d;
    assign ld0_full_cover       = (ld0_fwd_mask_d == i_ld0_mask);
    assign ld0_fwd_valid_d      = i_ld0_valid && (!i_flush) && ld0_hit_any && ld0_full_cover;
    assign ld0_partial_replay_d = i_ld0_valid && (!i_flush) && ld0_hit_any && (!ld0_full_cover);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ld0_fwd_valid_q      <= 1'b0;
            ld0_fwd_mask_q       <= 8'h00;
            ld0_partial_replay_q <= 1'b0;
        end
        else begin
            ld0_fwd_valid_q      <= ld0_fwd_valid_d;
            ld0_fwd_mask_q       <= ld0_fwd_mask_d;
            ld0_partial_replay_q <= ld0_partial_replay_d;
        end
    end

    always_ff @(posedge clk) begin
        ld0_fwd_data_q <= ld0_fwd_data_d;
    end

    assign o_ld0_fwd_valid      = ld0_fwd_valid_q;
    assign o_ld0_fwd_mask       = ld0_fwd_mask_q;
    assign o_ld0_fwd_data       = ld0_fwd_data_q;
    assign o_ld0_partial_replay = ld0_partial_replay_q;

    // -------------------------------------------------------------------------
    // Port 1 Byte-Wise Load Forwarding (Optional, gated off when P_NUM_LOAD_PORTS == 1)
    // -------------------------------------------------------------------------
    generate
        if (P_NUM_LOAD_PORTS > 1) begin : g_ld1_stlf
            logic [p_dw_addr_w-1:0]  ld1_pa_dw;
            logic [P_SBUF_DEPTH-1:0] ld1_addr_match;
            logic                    ld1_ge_head;
            logic [7:0]              ld1_fwd_mask_d;
            logic [p_bus_w-1:0]      ld1_fwd_data_d;
            logic                    ld1_hit_any;
            logic                    ld1_full_cover;
            logic                    ld1_fwd_valid_d;
            logic                    ld1_partial_replay_d;
            logic                    ld1_fwd_valid_q;
            logic [7:0]              ld1_fwd_mask_q;
            logic [p_bus_w-1:0]      ld1_fwd_data_q;
            logic                    ld1_partial_replay_q;

            assign ld1_pa_dw   = i_ld1_pa[P_PA_W-1:3];
            assign ld1_ge_head = (i_ld1_commit_id >= i_rob_head_id);

            for (genvar g_l1 = 0; g_l1 < P_SBUF_DEPTH; g_l1 = g_l1 + 1) begin : g_load1_cmp
                logic ld1_age_older;
                logic ld1_st_is_older;

                assign ld1_age_older        = (st_ge_head_vec[g_l1] == ld1_ge_head)
                                            ? (commit_id_q[g_l1] < i_ld1_commit_id)
                                            : st_ge_head_vec[g_l1];
                assign ld1_st_is_older      = committed_q[g_l1] || commit_match[g_l1] || ld1_age_older;
                assign ld1_addr_match[g_l1] = valid_q[g_l1] && ld1_st_is_older && (pa_dw_q[g_l1] == ld1_pa_dw);
            end

            for (genvar g_by1 = 0; g_by1 < 8; g_by1 = g_by1 + 1) begin : g_ld1_byte
                logic [P_SBUF_DEPTH-1:0] b_ld1_hit;
                logic [p_idx_w-1:0]      b_ld1_sel;

                for (genvar ge = 0; ge < P_SBUF_DEPTH; ge = ge + 1) begin : g_be1
                    assign b_ld1_hit[ge] = ld1_addr_match[ge] && mask_q[ge][g_by1] && i_ld1_mask[g_by1];
                end

                assign ld1_fwd_mask_d[g_by1] = i_ld1_valid && (!i_flush) && (|b_ld1_hit);

                always_comb begin
                    b_ld1_sel = '0;
                    for (int a = 0; a < P_SBUF_DEPTH; a = a + 1) begin
                        if (b_ld1_hit[head_q + p_idx_w'(a)]) begin
                            b_ld1_sel = head_q + p_idx_w'(a);
                        end
                    end
                end

                assign ld1_fwd_data_d[g_by1*8 +: 8] = g_ld0_byte[g_by1].byte_ram[b_ld1_sel];
            end

            assign ld1_hit_any          = |ld1_fwd_mask_d;
            assign ld1_full_cover       = (ld1_fwd_mask_d == i_ld1_mask);
            assign ld1_fwd_valid_d      = i_ld1_valid && (!i_flush) && ld1_hit_any && ld1_full_cover;
            assign ld1_partial_replay_d = i_ld1_valid && (!i_flush) && ld1_hit_any && (!ld1_full_cover);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    ld1_fwd_valid_q      <= 1'b0;
                    ld1_fwd_mask_q       <= 8'h00;
                    ld1_partial_replay_q <= 1'b0;
                end
                else begin
                    ld1_fwd_valid_q      <= ld1_fwd_valid_d;
                    ld1_fwd_mask_q       <= ld1_fwd_mask_d;
                    ld1_partial_replay_q <= ld1_partial_replay_d;
                end
            end

            always_ff @(posedge clk) begin
                ld1_fwd_data_q <= ld1_fwd_data_d;
            end

            assign o_ld1_fwd_valid      = ld1_fwd_valid_q;
            assign o_ld1_fwd_mask       = ld1_fwd_mask_q;
            assign o_ld1_fwd_data       = ld1_fwd_data_q;
            assign o_ld1_partial_replay = ld1_partial_replay_q;
        end
        else begin : g_no_ld1_stlf
            logic unused_ld1_in;
            assign unused_ld1_in        = i_ld1_valid ^ (^i_ld1_pa) ^ (^i_ld1_mask) ^ (^i_ld1_commit_id);
            assign o_ld1_fwd_valid      = 1'b0;
            assign o_ld1_fwd_mask       = 8'h00;
            assign o_ld1_fwd_data       = '0;
            assign o_ld1_partial_replay = 1'b0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Circular Buffer Control State Updates
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_q     <= '0;
            committed_q <= '0;
            is_mmio_q   <= '0;
            head_q      <= '0;
            tail_q      <= '0;
            count_q     <= '0;
        end
        else begin
            head_q  <= head_nxt;
            tail_q  <= tail_nxt;
            count_q <= count_nxt;

            for (int i = 0; i < P_SBUF_DEPTH; i = i + 1) begin
                if (alloc_fire && (tail_q == p_idx_w'(i))) begin
                    valid_q[i]     <= 1'b1;
                    committed_q[i] <= 1'b0;
                    is_mmio_q[i]   <= i_alloc_is_mmio;
                end
                else if (drain_fire && (head_q == p_idx_w'(i))) begin
                    valid_q[i]     <= 1'b0;
                    committed_q[i] <= 1'b0;
                    is_mmio_q[i]   <= 1'b0;
                end
                else if (i_flush) begin
                    valid_q[i]     <= valid_q[i] && committed_q[i];
                    committed_q[i] <= valid_q[i] && committed_q[i];
                end
                else begin
                    committed_q[i] <= committed_after_mark[i];
                end
            end
        end
    end

    // Datapath payload arrays (no reset, zero shift muxes -> pure FDRE with CE)
    always_ff @(posedge clk) begin
        for (int i = 0; i < P_SBUF_DEPTH; i = i + 1) begin
            if (alloc_fire && (tail_q == p_idx_w'(i))) begin
                pa_dw_q[i]     <= i_alloc_pa[P_PA_W-1:3];
                mask_q[i]      <= i_alloc_mask;
                commit_id_q[i] <= i_alloc_commit_id;
            end
        end
    end

    logic unused_params;
    assign unused_params = (P_XLEN == 0) ^ (P_ROB_DEPTH == 0) ^ P_ENABLE_COALESCE
                         ^ (^i_alloc_pa[2:0]) ^ (^i_ld0_pa[2:0]) ^ (^i_ld1_pa[2:0]);
endmodule

`default_nettype wire
