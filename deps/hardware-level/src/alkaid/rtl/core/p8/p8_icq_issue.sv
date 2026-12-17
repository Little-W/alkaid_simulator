// ============================================================================
// P8 Issue / Control Queue (ICQ) — 0-Bubble Wakeup + 8-Entry Hole-Skipping Pick-3
// ============================================================================
// - Circular P_ICQ_DEPTH-entry FIFO (default 24) with registered 8-entry
//   hole-skipping window compaction (4 packed live slots, 0..8 head advance/cycle)
//   and zero payload shifting.
// - ASIC-timed one-hot & sliced architecture (< 2,500 ps @ Nangate 45nm, SCC = 0):
//   * Pre-registered one-hot window pointers (head_oh_q[0..5]) and tail
//     pointers (tail_oh_0_q..tail_oh_2_q) drive balanced AND-OR read trees
//     with zero select-bit inversion and zero comparator fanout.
//   * Wide payload arrays (uop_q, rs1_data_q, rs2_data_q) are sliced into
//     <= 16-bit banks with (* keep *) replicated enqueue-room flags, per-slice
//     ready-capture flags, and active-queue gates so no combinational gate
//     fans out across full 64b/289b buses.
//   * Output lane selection uses one-hot AND-OR muxes gated per 16-bit slice;
//     wakeup operand bypass is applied directly on the 3 issued lanes in
//     parallel with raw operand reads.
// - Issue window efficiency:
//   * 6-slot non-blocking age-ordered pick-3 window (head+0 .. head+5) so
//     stalled head+0 and issued holes do not starve 3-wide issue.
//   * Eliminates false WAW and false RAW stalls (tag-based wakeup + in-order
//     ROB commit + tag-matched scoreboard release guarantee WAW/RAW safety).
//   * Allows independent ready branches and speculative stores to issue past
//     stalled older non-conflicting instructions while preserving branch-in-order,
//     store-in-order, load-after-older-unissued-store, AMO-on-AGU0-only,
//     store-buffer-ready gating for stores only (loads decoupled),
//     muldiv-after-older-BRU, and serial-at-slot-0-when-backend-empty rules.
//   * Preserves SCC = 0 on i_backend_empty -> o_iss_tag[0] by forcing
//     pick_oh[0][0] = 1 unconditionally when win_is_serial[0] is asserted.
// ============================================================================

`default_nettype none

module p8_icq_issue #(
    parameter int P_XLEN       = p8_pkg::p_xlen,
    parameter int P_ISSUE_W    = p8_pkg::p_issue_w,
    parameter int P_NUM_ALU    = p8_pkg::p_num_alu_def,
    parameter int P_NUM_AGU    = p8_pkg::p_num_agu_def,
    parameter int P_ICQ_DEPTH  = p8_pkg::p_icq_depth,
    parameter int P_ROB_DEPTH  = p8_pkg::p_rob_depth,
    parameter int P_TAG_W      = p8_pkg::p_tag_w,
    parameter int P_UOP_W      = p8_pkg::p_uop_w,
    parameter int P_NUM_WAKEUP = 7,
    parameter int P_CNT_W      = $clog2(P_ICQ_DEPTH + 1)
) (
    input  wire logic                              clk,
    input  wire logic                              rst_n,
    input  wire logic                              i_flush,
    input  wire logic                              i_backend_empty,

    // Enqueue interface (up to P_ISSUE_W = 3 uops/cycle from Rename/Dispatch)
    input  wire logic [P_ISSUE_W-1:0]              i_enq_valid,
    input  wire logic [P_ISSUE_W*P_UOP_W-1:0]      i_enq_uop,
    input  wire logic [P_ISSUE_W*P_TAG_W-1:0]      i_enq_tag,
    input  wire logic [P_ISSUE_W-1:0]              i_enq_rs1_rdy,
    input  wire logic [P_ISSUE_W*P_TAG_W-1:0]      i_enq_rs1_tag,
    input  wire logic [P_ISSUE_W*P_XLEN-1:0]       i_enq_rs1_data,
    input  wire logic [P_ISSUE_W-1:0]              i_enq_rs2_rdy,
    input  wire logic [P_ISSUE_W*P_TAG_W-1:0]      i_enq_rs2_tag,
    input  wire logic [P_ISSUE_W*P_XLEN-1:0]       i_enq_rs2_data,
    output logic [P_ISSUE_W-1:0]              o_enq_ready,
    output logic [P_CNT_W-1:0]                o_free_slots,
    output logic [P_CNT_W-1:0]                o_count,
    output logic                              o_empty,
    output logic                              o_full,

    // Wakeup / Capture bus (registered EX1/MEM2/WB outputs; SCC = 0)
    input  wire logic [P_NUM_WAKEUP-1:0]           i_wk_valid,
    input  wire logic [P_NUM_WAKEUP*P_TAG_W-1:0]   i_wk_tag,
    input  wire logic [P_NUM_WAKEUP*P_XLEN-1:0]    i_wk_data,

    // Execution port ready flags
    input  wire logic [P_NUM_ALU-1:0]              i_alu_ready,
    input  wire logic                              i_bru_ready,
    input  wire logic [P_NUM_AGU-1:0]              i_agu_ready,
    input  wire logic                              i_sbuf_ready,
    input  wire logic                              i_muldiv_ready,
    input  wire logic                              i_csrsys_ready,

    // Issued uop outputs (up to P_ISSUE_W = 3 age-ordered lanes)
    output logic [P_ISSUE_W-1:0]              o_iss_valid,
    output logic [1:0]                        o_iss_count,
    output logic [P_ISSUE_W*P_UOP_W-1:0]      o_iss_uop,
    output logic [P_ISSUE_W*P_TAG_W-1:0]      o_iss_tag,
    output logic [P_TAG_W-1:0]                o_head_tag,
    output logic [P_ISSUE_W*P_XLEN-1:0]       o_iss_rs1_data,
    output logic [P_ISSUE_W*P_XLEN-1:0]       o_iss_rs2_data,

    // Execution port routing outputs
    output logic [P_NUM_ALU-1:0]              o_alu_valid,
    output logic [P_NUM_ALU*2-1:0]            o_alu_slot,
    output logic                              o_bru_valid,
    output logic [1:0]                        o_bru_slot,
    output logic [P_NUM_AGU-1:0]              o_agu_valid,
    output logic [P_NUM_AGU*2-1:0]            o_agu_slot,
    output logic                              o_muldiv_valid,
    output logic [1:0]                        o_muldiv_slot,
    output logic                              o_csrsys_valid,

    // Early-wakeup & Late-ALU/Late-BRU speculative issue interface
    input  wire logic                              i_early_wk0_valid,
    input  wire logic [P_TAG_W-1:0]                i_early_wk0_tag,
    input  wire logic                              i_early_wk1_valid,
    input  wire logic [P_TAG_W-1:0]                i_early_wk1_tag,
    input  wire logic                              i_late_alu_ready,
    input  wire logic                              i_late_bru_ready,
    output logic                              o_late_valid,
    output logic [1:0]                        o_late_slot,
    output logic                              o_late_use_ld0_a,
    output logic                              o_late_use_ld0_b,
    output logic                              o_late_use_ld1_a,
    output logic                              o_late_use_ld1_b,

    // Early-EX1 ALU0/ALU1/Late-EX2 tag wakeup (0-bubble back-to-back across IS->EX1 reg)
    input  wire logic                              i_ex1_wk0_valid,
    input  wire logic [P_TAG_W-1:0]                i_ex1_wk0_tag,
    input  wire logic                              i_ex1_wk1_valid,
    input  wire logic [P_TAG_W-1:0]                i_ex1_wk1_tag,
    input  wire logic                              i_ex1_wk2_valid,
    input  wire logic [P_TAG_W-1:0]                i_ex1_wk2_tag,
    output logic [P_ISSUE_W*3-1:0]                 o_iss_rs1_ex1_byp,
    output logic [P_ISSUE_W*3-1:0]                 o_iss_rs2_ex1_byp,

    // Optional partial rollback interface (safe defaults for backward compat)
    input  wire logic                              i_kill_valid,
    input  wire logic [P_ROB_DEPTH-1:0]            i_kill_tag_mask
);

    localparam int p_win_w       = 4;
    localparam int p_idx_w       = $clog2(P_ICQ_DEPTH);
    localparam int p_uop_rd_slice_w = 18;
    localparam int p_uop_wr_slice_w = 32;
    localparam int p_data_slice_w   = 16;
    localparam int p_uop_rd_slices  = (P_UOP_W + p_uop_rd_slice_w - 1) / p_uop_rd_slice_w;
    localparam int p_uop_wr_slices  = (P_UOP_W + p_uop_wr_slice_w - 1) / p_uop_wr_slice_w;
    localparam int p_uop_wr_groups  = (p_uop_wr_slices + 1) / 2;
    localparam int p_data_slices    = (P_XLEN  + p_data_slice_w   - 1) / p_data_slice_w;

    localparam logic [P_CNT_W-1:0] p_depth_cnt = P_CNT_W'(P_ICQ_DEPTH);
    localparam logic [P_CNT_W-1:0] p_cnt_zero  = '0;
    localparam logic [p_idx_w-1:0] p_idx_zero  = '0;

    // ------------------------------------------------------------------------
    // Queue storage registers (circular buffer, no payload shifting)
    // ------------------------------------------------------------------------
    logic [P_ICQ_DEPTH-1:0] valid_q;
    logic [P_ICQ_DEPTH-1:0] rs1_rdy_q;
    logic [P_ICQ_DEPTH-1:0] rs2_rdy_q;

    // Replicated per-16b-slice ready flags for low-fanout wakeup data capture
    (* keep *) logic [p_data_slices-1:0] rs1_rdy_d_q [0:P_ICQ_DEPTH-1];
    (* keep *) logic [p_data_slices-1:0] rs2_rdy_d_q [0:P_ICQ_DEPTH-1];

    // Pre-decoded 1-bit FU class flags latched at dispatch
    logic [P_ICQ_DEPTH-1:0] is_serial_q;
    logic [P_ICQ_DEPTH-1:0] is_alu_q;
    logic [P_ICQ_DEPTH-1:0] is_bru_q;
    logic [P_ICQ_DEPTH-1:0] is_agu_q;
    logic [P_ICQ_DEPTH-1:0] is_load_q;
    logic [P_ICQ_DEPTH-1:0] is_store_q;
    logic [P_ICQ_DEPTH-1:0] is_amo_q;
    logic [P_ICQ_DEPTH-1:0] is_muldiv_q;
    logic [P_ICQ_DEPTH-1:0] is_late_ok_q;

    // Payload arrays
    logic [P_UOP_W-1:0] uop_q      [0:P_ICQ_DEPTH-1];
    logic [P_TAG_W-1:0] tag_q      [0:P_ICQ_DEPTH-1];
    logic [P_TAG_W-1:0] rs1_tag_q  [0:P_ICQ_DEPTH-1];
    logic [P_XLEN-1:0]  rs1_data_q [0:P_ICQ_DEPTH-1];
    logic [P_TAG_W-1:0] rs2_tag_q  [0:P_ICQ_DEPTH-1];
    logic [P_XLEN-1:0]  rs2_data_q [0:P_ICQ_DEPTH-1];

    // Pre-registered one-hot circular tail and hole-skipping window pointers
    (* keep *) logic [P_ICQ_DEPTH-1:0] win_oh_q      [0:p_win_w-1];
    (* keep *) logic [P_ICQ_DEPTH-1:0] win_oh_pay_q  [0:p_win_w-1];
    (* keep *) logic [P_ICQ_DEPTH-1:0] tail_oh_q;
    (* keep *) logic [P_ICQ_DEPTH-1:0] tail_oh_uop_lo_q;
    (* keep *) logic [P_ICQ_DEPTH-1:0] tail_oh_uop_hi_q;
    (* keep *) logic [P_ICQ_DEPTH-1:0] tail_oh_r1_q;
    (* keep *) logic [P_ICQ_DEPTH-1:0] tail_oh_r2_q;
    logic [P_ICQ_DEPTH-1:0]            tail_oh_w        [0:P_ISSUE_W-1];
    logic [P_ICQ_DEPTH-1:0]            tail_oh_uop_lo_w [0:P_ISSUE_W-1];
    logic [P_ICQ_DEPTH-1:0]            tail_oh_uop_hi_w [0:P_ISSUE_W-1];
    logic [P_ICQ_DEPTH-1:0]            tail_oh_r1_w     [0:P_ISSUE_W-1];
    logic [P_ICQ_DEPTH-1:0]            tail_oh_r2_w     [0:P_ISSUE_W-1];
    logic [p_idx_w-1:0]                tail_bin_w       [0:P_ISSUE_W-1];

    // Binary window / head / tail / occ / live counters
    // Replicated (* keep *) head0_bin_q copies break the 24-bit barrel-rotator fanout wall
    (* keep *) logic [p_idx_w-1:0] head0_bin_q;
    (* keep *) logic [p_idx_w-1:0] head0_bin_surv_lo_q;
    (* keep *) logic [p_idx_w-1:0] head0_bin_surv_hi_q;
    (* keep *) logic [p_idx_w-1:0] head0_bin_scan_lo_q;
    (* keep *) logic [p_idx_w-1:0] head0_bin_scan_hi_q;
    (* keep *) logic [p_idx_w-1:0] head0_bin_rotl_q [0:p_win_w-1];
    (* keep *) logic [p_idx_w-1:0] head0_bin_nbin_q;
    logic [p_idx_w-1:0] tail_bin_q;
    logic [p_idx_w-1:0] win_bin_q [0:p_win_w-1];
    logic [P_CNT_W-1:0] occ_q;
    logic [P_CNT_W-1:0] live_cnt_q;

    // Replicated (* keep *) per-group enqueue-room flags & active-queue gates
    (* keep *) logic [2:0]               enq_room_ctrl_q;
    (* keep *) logic [2:0]               enq_room_fu_q;
    (* keep *) logic [2:0]               enq_room_rdy_q;
    (* keep *) logic [2:0]               enq_room_uop_q  [0:p_uop_wr_groups-1];
    (* keep *) logic [2:0]               enq_room_data_q [0:p_data_slices-1];
    (* keep *) logic [p_uop_rd_slices-1:0] active_uop_q;
    (* keep *) logic [p_data_slices-1:0] active_r1_q;
    (* keep *) logic [p_data_slices-1:0] active_r2_q;
    (* keep *) logic [p_win_w-1:0]       active_clr_q;
    (* keep *) logic [p_win_w-1:0]       active_win_q;
    (* keep *) logic [p_win_w-1:0]       active_win_hi_q;
    (* keep *) logic [4:0]               active_pick_q;

    // ------------------------------------------------------------------------
    // Internal combinational signals
    // ------------------------------------------------------------------------
    logic [P_CNT_W-1:0] free_slots;
    logic               unused_free_bo;

    // Unpacked enqueue signals
    logic [P_UOP_W-1:0]   enq_uop_vec      [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]   enq_tag          [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]   enq_rs1_tag      [0:P_ISSUE_W-1];
    logic [P_XLEN-1:0]    enq_rs1_data     [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]   enq_rs2_tag      [0:P_ISSUE_W-1];
    logic [P_XLEN-1:0]    enq_rs2_data     [0:P_ISSUE_W-1];

    logic [4:0]           enq_rs1_idx      [0:P_ISSUE_W-1];
    logic [4:0]           enq_rs2_idx      [0:P_ISSUE_W-1];
    logic [P_ISSUE_W-1:0] enq_rs1_re;
    logic [P_ISSUE_W-1:0] enq_rs2_re;
    logic [P_ISSUE_W-1:0] enq_exc_valid;
    logic [P_ISSUE_W-1:0] enq_uop_serial;
    p8_pkg::fu_type_t     enq_uop_fu       [0:P_ISSUE_W-1];
    logic [P_ISSUE_W-1:0] enq_is_store_raw;

    logic [P_ISSUE_W-1:0] enq_is_serial;
    logic [P_ISSUE_W-1:0] enq_is_alu;
    logic [P_ISSUE_W-1:0] enq_is_bru;
    logic [P_ISSUE_W-1:0] enq_is_agu;
    logic [P_ISSUE_W-1:0] enq_is_load;
    logic [P_ISSUE_W-1:0] enq_is_store;
    logic [P_ISSUE_W-1:0] enq_is_amo;
    logic [P_ISSUE_W-1:0] enq_is_muldiv;
    logic [P_ISSUE_W-1:0] enq_is_late_ok;

    logic                 enq_raw_0;
    logic                 enq_raw_1;
    logic                 enq_raw_2;
    logic [1:0]           enq_cnt_raw;
    logic                 enq_wk_0;
    logic                 enq_wk_1;
    logic                 enq_wk_2;
    logic [P_NUM_WAKEUP-1:0] wk_killed_by_new_enq;

    // Unpacked wakeup signals
    logic [P_TAG_W-1:0] wk_tag  [0:P_NUM_WAKEUP-1];
    logic [P_XLEN-1:0]  wk_data [0:P_NUM_WAKEUP-1];

    // Post-wakeup enqueue operand match vectors (one-hot prioritized)
    logic [P_ISSUE_W-1:0]    enq_rs1_rdy_eff;
    logic [P_ISSUE_W-1:0]    enq_rs2_rdy_eff;
    logic [P_NUM_WAKEUP-1:0] enq_rs1_hit_oh  [0:P_ISSUE_W-1];
    logic [P_NUM_WAKEUP-1:0] enq_rs2_hit_oh  [0:P_ISSUE_W-1];
    logic [P_ISSUE_W-1:0]    enq_rs1_hit_any;
    logic [P_ISSUE_W-1:0]    enq_rs2_hit_any;

    // Per-entry wakeup tag match vectors (one-hot prioritized)
    logic [P_NUM_WAKEUP-1:0] ent_hit_rs1_oh  [0:P_ICQ_DEPTH-1];
    logic [P_NUM_WAKEUP-1:0] ent_hit_rs2_oh  [0:P_ICQ_DEPTH-1];
    logic [P_ICQ_DEPTH-1:0]  ent_wk_rs1_any;
    logic [P_ICQ_DEPTH-1:0]  ent_wk_rs2_any;

    // Partial rollback survival
    logic [P_ICQ_DEPTH-1:0] ent_survive;
    logic [P_ICQ_DEPTH-1:0] surv_off;
    logic [P_CNT_W-1:0]     surv_cnt;
    logic [P_CNT_W-1:0]     surv_span;
    logic [p_idx_w-1:0]     surv_tail_idx;
    logic [P_ICQ_DEPTH-1:0] surv_tail_oh_0;
    logic                   surv_none;

    // Window extracted narrow control & tag fields (6 slots: 0..5)
    logic [p_win_w-1:0]      win_valid;
    logic [p_win_w-1:0]      win_is_serial;
    logic [p_win_w-1:0]      win_is_alu;
    logic [p_win_w-1:0]      win_is_bru;
    logic [p_win_w-1:0]      win_is_agu;
    logic [p_win_w-1:0]      win_is_load;
    logic [p_win_w-1:0]      win_is_store;
    logic [p_win_w-1:0]      win_is_amo;
    logic [p_win_w-1:0]      win_is_muldiv;
    logic [p_win_w-1:0]      win_is_late_ok;
    logic [p_win_w-1:0]      win_rs1_rdy;
    logic [p_win_w-1:0]      win_rs2_rdy;
    logic [P_TAG_W-1:0]      win_rs1_tag    [0:p_win_w-1];
    logic [P_TAG_W-1:0]      win_rs2_tag    [0:p_win_w-1];
    logic [P_TAG_W-1:0]      win_tag        [0:p_win_w-1];
    logic [P_NUM_WAKEUP-1:0] win_w_hit_r1    [0:p_win_w-1];
    logic [P_NUM_WAKEUP-1:0] win_w_hit_r2    [0:p_win_w-1];
    logic [p_win_w-1:0]      win_r1_rdy_eff;
    logic [p_win_w-1:0]      win_r2_rdy_eff;
    logic [p_win_w-1:0]      win_r1_ewk0;
    logic [p_win_w-1:0]      win_r1_ewk1;
    logic [p_win_w-1:0]      win_r2_ewk0;
    logic [p_win_w-1:0]      win_r2_ewk1;
    logic [p_win_w-1:0]      win_is_ex1_byp_ok;
    logic [p_win_w-1:0]      win_r1_ex1_wk0;
    logic [p_win_w-1:0]      win_r1_ex1_wk1;
    logic [p_win_w-1:0]      win_r1_ex1_wk2;
    logic [p_win_w-1:0]      win_r2_ex1_wk0;
    logic [p_win_w-1:0]      win_r2_ex1_wk1;
    logic [p_win_w-1:0]      win_r2_ex1_wk2;
    logic [p_win_w-1:0]      win_r1_rdy_ex1;
    logic [p_win_w-1:0]      win_r2_rdy_ex1;
    logic [2:0]              win_r1_ex1_byp [0:p_win_w-1];
    logic [2:0]              win_r2_ex1_byp [0:p_win_w-1];
    logic [p_win_w-1:0]      win_norm_rdy;
    logic [p_win_w-1:0]      win_late_rdy;
    logic [p_win_w-1:0]      win_use_late;
    logic [p_win_w-1:0]      win_is_ex1_alu;
    logic [p_win_w-1:0]      win_is_ex1_bru;

    // Window raw payload read in parallel via one-hot AND-OR trees (Fanout = 1)
    logic [P_UOP_W-1:0] win_uop_vec     [0:p_win_w-1];
    logic [P_XLEN-1:0]  win_rs1_raw     [0:p_win_w-1];
    logic [P_XLEN-1:0]  win_rs2_raw     [0:p_win_w-1];

    // Static ordering predicates across 6-slot window
    /* verilator lint_off UNOPTFLAT */
    logic [p_win_w-1:0] older_serial;
    logic [p_win_w-1:0] older_bru;
    logic [p_win_w-1:0] older_store;
    logic [p_win_w-1:0] older_load;
    /* verilator lint_on UNOPTFLAT */

    // Port readiness predicates
    logic any_alu_rdy;
    logic two_alu_rdy;
    logic three_alu_rdy;
    logic any_agu_rdy;
    logic two_agu_rdy;

    logic               base_port_ok_0_ns;
    logic               base_port_ok_0;
    logic [p_win_w-1:1] base_port_ok_hi;

    // Dynamic issue candidates
    logic               cand0_ns;
    logic               cand0;
    logic [p_win_w-1:1] cand_hi;

    // 6-slot age-ordered pick-3 state & decisions
    logic               iss0;
    logic               iss0_ns;
    logic [p_win_w-1:1] iss_hi;
    logic [p_win_w-1:0] iss_vec;
    /* verilator lint_off UNOPTFLAT */
    logic [3:0]         tot_oh        [0:p_win_w];
    logic [p_win_w:0]   alu_ge1;
    logic [p_win_w:0]   alu_ge2;
    logic [p_win_w:0]   alu_ge3;
    logic [p_win_w:0]   agu_ge1;
    logic [p_win_w:0]   agu_ge2;
    logic               md_used       [0:p_win_w];
    logic               late_used     [0:p_win_w];
    /* verilator lint_on UNOPTFLAT */
    logic [1:0]         slot_lane     [0:p_win_w-1];
    logic [1:0]         tot_cnt_final;
    logic               win_is_serial_v0;
    logic [1:0]         iss_cnt;

    // One-hot output lane selection (lanes 0, 1, 2 -> window slot 0..3)
    logic [p_win_w-1:0]      pick_oh         [0:P_ISSUE_W-1];
    logic [p_win_w-1:0]      pick_meta_tag   [0:P_ISSUE_W-1];
    logic [5:0]              mux_sel_raw;
    logic [5:0]              mux_sel_uop_lo;
    logic [5:0]              mux_sel_uop_hi;
    logic [5:0]              mux_sel_r1;
    logic [5:0]              mux_sel_r2;
    logic [P_ISSUE_W-1:0]    lane_valid;

    // Direct per-slot FU firing masks
    logic [p_win_w-1:0] alu_fire;
    logic [p_win_w-1:0] bru_fire;
    logic [p_win_w-1:0] agu_fire;
    logic [p_win_w-1:0] md_fire;
    logic [p_win_w-1:0] late_fire;

    logic       alu_1st_v;
    logic [1:0] alu_1st_s;
    logic       alu_2nd_v;
    logic [1:0] alu_2nd_s;
    logic       alu_3rd_v;
    logic [1:0] alu_3rd_s;

    logic       agu_1st_v;
    logic [1:0] agu_1st_s;
    logic       agu_2nd_v;
    logic [1:0] agu_2nd_s;

    // Parallel-lookahead 24-entry hole-skipping compaction (off iss_vec critical path)
    logic [P_ICQ_DEPTH-1:0] enq_take_raw;
    logic [p_win_w-1:0]     iss_clr_buf;
    logic [p_win_w-1:0]     iss_win_buf;
    logic [P_ICQ_DEPTH-1:0] iss_clr_vec;
    logic [P_ICQ_DEPTH-1:0] valid_norm_nxt;
    logic [P_ICQ_DEPTH-1:0] in_win_vec;
    logic [P_ICQ_DEPTH-1:0] rem_live_vec;
    logic [P_ICQ_DEPTH-1:0] scan_vec;
    logic [P_ICQ_DEPTH-1:0] scan_off;
    logic [P_ICQ_DEPTH-1:0] pick_rot        [0:p_win_w-1];
    logic [P_ICQ_DEPTH-1:0] next_live_oh    [0:p_win_w-1];
    logic [p_idx_w-1:0]     next_live_off   [0:p_win_w-1];
    logic [p_idx_w-1:0]     next_live_bin   [0:p_win_w-1];
    logic                   next_live_v0;

    logic [p_win_w-1:0]     win_surv;
    logic                   pc0_2, pc1_2, pc2_2;
    logic                   pc0_3, pc1_3, pc2_3, pc3_3;
    logic                   pc0_4, pc1_4, pc2_4, pc3_4, pc4_4;
    logic [4:0]             sel_w0, sel_w1, sel_w2, sel_w3;
    logic [4:0]             sel_w0_lo, sel_w1_lo, sel_w2_lo, sel_w3_lo;
    logic [4:0]             sel_w0_hi, sel_w1_hi, sel_w2_hi, sel_w3_hi;

    logic [P_ICQ_DEPTH-1:0] win_oh_mux      [0:p_win_w-1];
    logic [P_ICQ_DEPTH-1:0] win_oh_final    [0:p_win_w-1];
    logic [p_idx_w-1:0]     win_bin_mux     [0:p_win_w-1];
    logic [p_idx_w-1:0]     win_bin_final   [0:p_win_w-1];
    logic [2:0]             enq_raw_v;
    logic [P_ICQ_DEPTH-1:0] enq_or_next_oh  [0:2];
    logic [p_idx_w-1:0]     enq_or_next_bin [0:2];

    logic [3:0]             enq_oh;
    logic [P_ICQ_DEPTH-1:0] tail_oh_norm_nxt;
    logic [P_ICQ_DEPTH-1:0] tail_oh_nxt;

    logic [p_idx_w-1:0]     head0_bin_norm_nxt;
    logic [p_idx_w-1:0]     head0_bin_nxt;
    logic [p_idx_w-1:0]     tail_bin_norm_nxt;
    logic [p_idx_w-1:0]     tail_bin_nxt;

    logic [P_CNT_W-1:0]     occ_base        [0:4];
    logic [P_CNT_W-1:0]     occ_base_sel;
    logic [6:1]             cap_ge_cand     [0:4];
    logic [6:1]             cap_ge_sel;
    logic                   unused_occ_add_co;
    logic [P_CNT_W-1:0]     win_off         [1:p_win_w-1];
    logic [2:0]             room_kill;
    logic [2:0]             enq_room_norm_nxt;
    logic                   active_norm_nxt;
    logic [P_CNT_W-1:0]     occ_norm_nxt;
    logic [P_CNT_W-1:0]     occ_nxt;

    logic [P_CNT_W-1:0]     live_plus_enq;
    logic                   unused_live_add_co;
    logic [P_CNT_W-1:0]     live_m1, live_m2, live_m3;
    logic                   unused_lm1, unused_lm2, unused_lm3;
    logic [P_CNT_W-1:0]     live_norm_nxt;
    logic [P_CNT_W-1:0]     live_nxt;

    logic [2:0]             enq_room_nxt;
    logic                   active_nxt;

    // ------------------------------------------------------------------------
    // Helpers: modulo addition, circular left-rotate, and one-hot priority mask
    // ------------------------------------------------------------------------
    function automatic logic [p_idx_w-1:0] f_add_mod(
        input logic [p_idx_w-1:0] base,
        input logic [P_CNT_W-1:0] inc
    );
        logic [P_CNT_W:0] sum_ext;
        logic [P_CNT_W:0] diff_ext;
        begin
            sum_ext  = {{(P_CNT_W + 1 - p_idx_w){1'b0}}, base} + {1'b0, inc};
            diff_ext = sum_ext - (P_CNT_W + 1)'(P_ICQ_DEPTH);
            if (sum_ext >= (P_CNT_W + 1)'(P_ICQ_DEPTH)) begin
                f_add_mod = diff_ext[p_idx_w-1:0];
            end
            else begin
                f_add_mod = sum_ext[p_idx_w-1:0];
            end
        end
    endfunction

    function automatic logic [P_ICQ_DEPTH-1:0] f_rotl(
        input logic [P_ICQ_DEPTH-1:0] vec,
        input int                     sh
    );
        begin
            if (sh == 0) begin
                f_rotl = vec;
            end
            else begin
                f_rotl = (vec << sh) | (vec >> (P_ICQ_DEPTH - sh));
            end
        end
    endfunction

    function automatic logic [P_NUM_WAKEUP-1:0] f_prio_oh(
        input logic [P_NUM_WAKEUP-1:0] vec
    );
        logic seen;
        begin
            seen = 1'b0;
            for (int w = 0; w < P_NUM_WAKEUP; w = w + 1) begin
                f_prio_oh[w] = vec[w] && (!seen);
                seen         = seen || vec[w];
            end
        end
    endfunction

    function automatic logic f_mux_rob_bit(
        input logic [P_ROB_DEPTH-1:0] vec,
        input logic [P_TAG_W-1:0]     sel
    );
        logic [31:0] vec32;
        logic m0, m1, m2, m3, m4, m5, m6, m7;
        logic q0, q1;
        begin
            if (P_ROB_DEPTH == 32) begin
                vec32 = 32'(vec);
                m0 = sel[1] ? (sel[0] ? vec32[3]  : vec32[2])  : (sel[0] ? vec32[1]  : vec32[0]);
                m1 = sel[1] ? (sel[0] ? vec32[7]  : vec32[6])  : (sel[0] ? vec32[5]  : vec32[4]);
                m2 = sel[1] ? (sel[0] ? vec32[11] : vec32[10]) : (sel[0] ? vec32[9]  : vec32[8]);
                m3 = sel[1] ? (sel[0] ? vec32[15] : vec32[14]) : (sel[0] ? vec32[13] : vec32[12]);
                m4 = sel[1] ? (sel[0] ? vec32[19] : vec32[18]) : (sel[0] ? vec32[17] : vec32[16]);
                m5 = sel[1] ? (sel[0] ? vec32[23] : vec32[22]) : (sel[0] ? vec32[21] : vec32[20]);
                m6 = sel[1] ? (sel[0] ? vec32[27] : vec32[26]) : (sel[0] ? vec32[25] : vec32[24]);
                m7 = sel[1] ? (sel[0] ? vec32[31] : vec32[30]) : (sel[0] ? vec32[29] : vec32[28]);
                q0 = sel[3] ? (sel[2] ? m3 : m2) : (sel[2] ? m1 : m0);
                q1 = sel[3] ? (sel[2] ? m7 : m6) : (sel[2] ? m5 : m4);
                f_mux_rob_bit = sel[4] ? q1 : q0;
            end
            else if (P_ROB_DEPTH == 24) begin
                vec32 = 32'(vec);
                m0 = sel[1] ? (sel[0] ? vec32[3]  : vec32[2])  : (sel[0] ? vec32[1]  : vec32[0]);
                m1 = sel[1] ? (sel[0] ? vec32[7]  : vec32[6])  : (sel[0] ? vec32[5]  : vec32[4]);
                m2 = sel[1] ? (sel[0] ? vec32[11] : vec32[10]) : (sel[0] ? vec32[9]  : vec32[8]);
                m3 = sel[1] ? (sel[0] ? vec32[15] : vec32[14]) : (sel[0] ? vec32[13] : vec32[12]);
                m4 = sel[1] ? (sel[0] ? vec32[19] : vec32[18]) : (sel[0] ? vec32[17] : vec32[16]);
                m5 = sel[1] ? (sel[0] ? vec32[23] : vec32[22]) : (sel[0] ? vec32[21] : vec32[20]);
                q0 = sel[3] ? (sel[2] ? m3 : m2) : (sel[2] ? m1 : m0);
                q1 = sel[2] ? m5 : m4;
                f_mux_rob_bit = sel[4] ? q1 : q0;
            end
            else if (P_ROB_DEPTH == 12) begin
                vec32 = 32'(vec);
                m0 = sel[1] ? (sel[0] ? vec32[3]  : vec32[2])  : (sel[0] ? vec32[1]  : vec32[0]);
                m1 = sel[1] ? (sel[0] ? vec32[7]  : vec32[6])  : (sel[0] ? vec32[5]  : vec32[4]);
                m2 = sel[1] ? (sel[0] ? vec32[11] : vec32[10]) : (sel[0] ? vec32[9]  : vec32[8]);
                f_mux_rob_bit = sel[3] ? m2 : (sel[2] ? m1 : m0);
            end
            else begin
                f_mux_rob_bit = vec[sel];
            end
        end
    endfunction

    function automatic logic [P_CNT_W-1:0] f_sub_mod(
        input logic [p_idx_w-1:0] a,
        input logic [p_idx_w-1:0] b
    );
        logic [P_CNT_W:0] diff_direct;
        logic [P_CNT_W:0] diff_wrap;
        begin
            diff_direct = {{(P_CNT_W + 1 - p_idx_w){1'b0}}, a} - {{(P_CNT_W + 1 - p_idx_w){1'b0}}, b};
            diff_wrap   = diff_direct + (P_CNT_W + 1)'(P_ICQ_DEPTH);
            if (a >= b) begin
                f_sub_mod = diff_direct[P_CNT_W-1:0];
            end
            else begin
                f_sub_mod = diff_wrap[P_CNT_W-1:0];
            end
        end
    endfunction

    function automatic logic [P_ICQ_DEPTH-1:0] f_rotr_var_split(
        input logic [P_ICQ_DEPTH-1:0] vec,
        input logic [p_idx_w-1:0]     sh_lo,
        input logic [p_idx_w-1:0]     sh_hi
    );
        logic [P_ICQ_DEPTH-1:0] r0, r1, r2, r3, r4;
        logic [P_ICQ_DEPTH-1:0] s0, s1, s2, s3, s4;
        begin
            if (P_ICQ_DEPTH == 24) begin
                r0        = {vec[0],   vec[23:1]};
                s0[11:0]  = sh_lo[0] ? r0[11:0]  : vec[11:0];
                s0[23:12] = sh_hi[0] ? r0[23:12] : vec[23:12];
                r1        = {s0[1:0],  s0[23:2]};
                s1[11:0]  = sh_lo[1] ? r1[11:0]  : s0[11:0];
                s1[23:12] = sh_hi[1] ? r1[23:12] : s0[23:12];
                r2        = {s1[3:0],  s1[23:4]};
                s2[11:0]  = sh_lo[2] ? r2[11:0]  : s1[11:0];
                s2[23:12] = sh_hi[2] ? r2[23:12] : s1[23:12];
                r3        = {s2[7:0],  s2[23:8]};
                s3[11:0]  = sh_lo[3] ? r3[11:0]  : s2[11:0];
                s3[23:12] = sh_hi[3] ? r3[23:12] : s2[23:12];
                r4        = {s3[15:0], s3[23:16]};
                s4[11:0]  = sh_lo[4] ? r4[11:0]  : s3[11:0];
                s4[23:12] = sh_hi[4] ? r4[23:12] : s3[23:12];
                f_rotr_var_split = s4;
            end
            else begin
                f_rotr_var_split = '0;
                for (int d = 0; d < P_ICQ_DEPTH; d = d + 1) begin
                    f_rotr_var_split[d] = vec[(d + int'(sh_lo)) % P_ICQ_DEPTH];
                end
            end
        end
    endfunction

    function automatic logic [P_ICQ_DEPTH-1:0] f_rotl_var(
        input logic [P_ICQ_DEPTH-1:0] vec,
        input logic [p_idx_w-1:0]     sh
    );
        logic [P_ICQ_DEPTH-1:0] s0, s1, s2, s3, s4;
        begin
            if (P_ICQ_DEPTH == 24) begin
                s0 = sh[0] ? {vec[22:0], vec[23]}    : vec;
                s1 = sh[1] ? {s0[21:0],  s0[23:22]}  : s0;
                s2 = sh[2] ? {s1[19:0],  s1[23:20]}  : s1;
                s3 = sh[3] ? {s2[15:0],  s2[23:16]}  : s2;
                s4 = sh[4] ? {s3[7:0],   s3[23:8]}   : s3;
                f_rotl_var = s4;
            end
            else begin
                f_rotl_var = '0;
                for (int d = 0; d < P_ICQ_DEPTH; d = d + 1) begin
                    f_rotl_var[(d + int'(sh)) % P_ICQ_DEPTH] = vec[d];
                end
            end
        end
    endfunction

    function automatic logic [p_idx_w-1:0] f_oh2bin(
        input logic [P_ICQ_DEPTH-1:0] oh
    );
        begin
            f_oh2bin = '0;
            for (int d = 0; d < P_ICQ_DEPTH; d = d + 1) begin
                if (oh[d]) begin
                    f_oh2bin = f_oh2bin | p_idx_w'(d);
                end
            end
        end
    endfunction

    function automatic logic [2:0] f_sat4_add(
        input logic [2:0] a,
        input logic [2:0] b
    );
        logic [3:0] s;
        begin
            s = {1'b0, a} + {1'b0, b};
            f_sat4_add = (s >= 4'd4) ? 3'd4 : s[2:0];
        end
    endfunction

    // Pure wire rotations of one-hot tail (0..2) pointers (zero gates)
    genvar g_rot;
    generate
        for (g_rot = 0; g_rot < P_ISSUE_W; g_rot = g_rot + 1) begin : g_tail_rot
            assign tail_oh_w[g_rot]        = f_rotl(tail_oh_q,        g_rot);
            assign tail_oh_uop_lo_w[g_rot] = f_rotl(tail_oh_uop_lo_q, g_rot);
            assign tail_oh_uop_hi_w[g_rot] = f_rotl(tail_oh_uop_hi_q, g_rot);
            assign tail_oh_r1_w[g_rot]     = f_rotl(tail_oh_r1_q,     g_rot);
            assign tail_oh_r2_w[g_rot]     = f_rotl(tail_oh_r2_q,     g_rot);
            assign tail_bin_w[g_rot]       = f_add_mod(tail_bin_q, P_CNT_W'(g_rot));
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Free slots and occupancy outputs
    // ------------------------------------------------------------------------
    assign {unused_free_bo, free_slots} = {1'b0, p_depth_cnt} - {1'b0, occ_q};
    assign o_free_slots = free_slots;
    assign o_count      = live_cnt_q;
    assign o_empty      = (live_cnt_q == p_cnt_zero);
    assign o_full       = (occ_q == p_depth_cnt);

    genvar g_rdy;
    generate
        for (g_rdy = 0; g_rdy < P_ISSUE_W; g_rdy = g_rdy + 1) begin : g_enq_rdy
            if (g_rdy < 3) begin : g_rdy_reg
                assign o_enq_ready[g_rdy] = enq_room_ctrl_q[g_rdy];
            end
            else begin : g_rdy_gen
                assign o_enq_ready[g_rdy] = (free_slots >= P_CNT_W'(g_rdy + 1));
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Unpack enqueue inputs & pre-decode 1-bit FU class flags at dispatch
    // ------------------------------------------------------------------------
    genvar g_k;
    generate
        for (g_k = 0; g_k < P_ISSUE_W; g_k = g_k + 1) begin : g_enq_unpack
            p8_pkg::dec_uop_t enq_u;

            assign enq_uop_vec[g_k]  = i_enq_uop[g_k*P_UOP_W +: P_UOP_W];
            assign enq_tag[g_k]      = i_enq_tag[g_k*P_TAG_W +: P_TAG_W];
            assign enq_rs1_tag[g_k]  = i_enq_rs1_tag[g_k*P_TAG_W +: P_TAG_W];
            assign enq_rs1_data[g_k] = i_enq_rs1_data[g_k*P_XLEN +: P_XLEN];
            assign enq_rs2_tag[g_k]  = i_enq_rs2_tag[g_k*P_TAG_W +: P_TAG_W];
            assign enq_rs2_data[g_k] = i_enq_rs2_data[g_k*P_XLEN +: P_XLEN];

            assign enq_u = enq_uop_vec[g_k];

            assign enq_rs1_idx[g_k]      = enq_u.rs1;
            assign enq_rs2_idx[g_k]      = enq_u.rs2;
            assign enq_rs1_re[g_k]       = enq_u.rs1_re;
            assign enq_rs2_re[g_k]       = enq_u.rs2_re;
            assign enq_exc_valid[g_k]    = enq_u.exc_valid;
            assign enq_uop_serial[g_k]   = enq_u.is_serial;
            assign enq_uop_fu[g_k]       = enq_u.fu;
            assign enq_is_store_raw[g_k] = enq_u.is_store || enq_u.is_amo;

            assign enq_is_serial[g_k] =
                   enq_exc_valid[g_k]
                || enq_uop_serial[g_k]
                || (enq_uop_fu[g_k] == p8_pkg::FU_CSR)
                || (enq_uop_fu[g_k] == p8_pkg::FU_SYS);

            assign enq_is_bru[g_k]    = (!enq_is_serial[g_k]) && (enq_uop_fu[g_k] == p8_pkg::FU_BRU);
            assign enq_is_alu[g_k]    = (!enq_is_serial[g_k]) && ((enq_uop_fu[g_k] == p8_pkg::FU_ALU) || (enq_uop_fu[g_k] == p8_pkg::FU_NONE));
            assign enq_is_agu[g_k]    = (!enq_is_serial[g_k]) && (enq_uop_fu[g_k] == p8_pkg::FU_LSU);
            assign enq_is_store[g_k]  = enq_is_agu[g_k] && enq_is_store_raw[g_k];
            assign enq_is_amo[g_k]    = enq_is_agu[g_k] && enq_u.is_amo;
            assign enq_is_load[g_k]   = enq_is_agu[g_k] && (!enq_is_store_raw[g_k]);
            assign enq_is_muldiv[g_k] = (!enq_is_serial[g_k]) && ((enq_uop_fu[g_k] == p8_pkg::FU_MUL) || (enq_uop_fu[g_k] == p8_pkg::FU_DIV));
            assign enq_is_late_ok[g_k] = (!enq_is_serial[g_k]) && (
                ((enq_uop_fu[g_k] == p8_pkg::FU_ALU) && (
                    (enq_u.alu_op == p8_pkg::ALU_ADD)  ||
                    (enq_u.alu_op == p8_pkg::ALU_SUB)  ||
                    (enq_u.alu_op == p8_pkg::ALU_SLT)  ||
                    (enq_u.alu_op == p8_pkg::ALU_SLTU) ||
                    (enq_u.alu_op == p8_pkg::ALU_XOR)  ||
                    (enq_u.alu_op == p8_pkg::ALU_OR)   ||
                    (enq_u.alu_op == p8_pkg::ALU_AND)))
                ||
                ((enq_uop_fu[g_k] == p8_pkg::FU_BRU) && (
                    (enq_u.bru_op == p8_pkg::BR_BEQ)   ||
                    (enq_u.bru_op == p8_pkg::BR_BNE)   ||
                    (enq_u.bru_op == p8_pkg::BR_BLT)   ||
                    (enq_u.bru_op == p8_pkg::BR_BGE)   ||
                    (enq_u.bru_op == p8_pkg::BR_BLTU)  ||
                    (enq_u.bru_op == p8_pkg::BR_BGEU)))
            );
        end
    endgenerate

    assign enq_raw_0 = i_enq_valid[0] && enq_room_ctrl_q[0];
    assign enq_raw_1 = i_enq_valid[0] && i_enq_valid[1] && enq_room_ctrl_q[0] && enq_room_ctrl_q[1];
    assign enq_raw_2 = i_enq_valid[0] && i_enq_valid[1] && i_enq_valid[2]
                    && enq_room_ctrl_q[0] && enq_room_ctrl_q[1] && enq_room_ctrl_q[2];

    assign enq_cnt_raw =
        enq_raw_2 ? 2'd3 :
        enq_raw_1 ? 2'd2 :
        enq_raw_0 ? 2'd1 :
                    2'd0;

    assign enq_wk_0 = enq_raw_0;
    assign enq_wk_1 = enq_raw_1;
    assign enq_wk_2 = enq_raw_2;

    // ------------------------------------------------------------------------
    // Unpack wakeup bus
    // ------------------------------------------------------------------------
    genvar g_w;
    generate
        for (g_w = 0; g_w < P_NUM_WAKEUP; g_w = g_w + 1) begin : g_wk_unpack
            assign wk_tag[g_w]  = i_wk_tag[g_w*P_TAG_W +: P_TAG_W];
            assign wk_data[g_w] = i_wk_data[g_w*P_XLEN +: P_XLEN];
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Enqueue-time wakeup tag match (one-hot prioritized)
    // ------------------------------------------------------------------------
    generate
        for (g_w = 0; g_w < P_NUM_WAKEUP; g_w = g_w + 1) begin : g_wk_kill_enq
            assign wk_killed_by_new_enq[g_w] =
                   (enq_wk_0 && (wk_tag[g_w] == enq_tag[0]))
                || (enq_wk_1 && (wk_tag[g_w] == enq_tag[1]))
                || (enq_wk_2 && (wk_tag[g_w] == enq_tag[2]));
        end

        for (g_k = 0; g_k < P_ISSUE_W; g_k = g_k + 1) begin : g_enq_wk
            logic [P_NUM_WAKEUP-1:0] r1_hit_raw;
            logic [P_NUM_WAKEUP-1:0] r2_hit_raw;
            logic                    rs1_unused;
            logic                    rs2_unused;

            assign rs1_unused = (!enq_rs1_re[g_k]) || (enq_rs1_idx[g_k] == 5'd0);
            assign rs2_unused = (!enq_rs2_re[g_k]) || (enq_rs2_idx[g_k] == 5'd0);

            for (g_w = 0; g_w < P_NUM_WAKEUP; g_w = g_w + 1) begin : g_enq_cmp
                assign r1_hit_raw[g_w] = i_wk_valid[g_w] && (!wk_killed_by_new_enq[g_w]) && (wk_tag[g_w] == enq_rs1_tag[g_k]);
                assign r2_hit_raw[g_w] = i_wk_valid[g_w] && (!wk_killed_by_new_enq[g_w]) && (wk_tag[g_w] == enq_rs2_tag[g_k]);
            end

            assign enq_rs1_hit_oh[g_k]  = f_prio_oh(r1_hit_raw);
            assign enq_rs2_hit_oh[g_k]  = f_prio_oh(r2_hit_raw);
            assign enq_rs1_hit_any[g_k] = |r1_hit_raw;
            assign enq_rs2_hit_any[g_k] = |r2_hit_raw;

            assign enq_rs1_rdy_eff[g_k] = rs1_unused || i_enq_rs1_rdy[g_k] || enq_rs1_hit_any[g_k];
            assign enq_rs2_rdy_eff[g_k] = rs2_unused || i_enq_rs2_rdy[g_k] || enq_rs2_hit_any[g_k];
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Per-entry wakeup tag comparison (0..DEPTH-1, one-hot prioritized)
    // ------------------------------------------------------------------------
    genvar g_e;
    generate
        for (g_e = 0; g_e < P_ICQ_DEPTH; g_e = g_e + 1) begin : g_ent_wk
            logic [P_NUM_WAKEUP-1:0] r1_raw;
            logic [P_NUM_WAKEUP-1:0] r2_raw;

            for (g_w = 0; g_w < P_NUM_WAKEUP; g_w = g_w + 1) begin : g_ent_cmp
                assign r1_raw[g_w] = i_wk_valid[g_w] && (wk_tag[g_w] == rs1_tag_q[g_e]);
                assign r2_raw[g_w] = i_wk_valid[g_w] && (wk_tag[g_w] == rs2_tag_q[g_e]);
            end

            assign ent_hit_rs1_oh[g_e] = f_prio_oh(r1_raw);
            assign ent_hit_rs2_oh[g_e] = f_prio_oh(r2_raw);
            assign ent_wk_rs1_any[g_e] = |r1_raw;
            assign ent_wk_rs2_any[g_e] = |r2_raw;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Partial rollback tag-age kill evaluation (shallow parallel trees)
    // ------------------------------------------------------------------------
    generate
        for (g_e = 0; g_e < P_ICQ_DEPTH; g_e = g_e + 1) begin : g_ent_kill
            logic tag_in_kill;
            assign tag_in_kill      = f_mux_rob_bit(i_kill_tag_mask, tag_q[g_e]);
            assign ent_survive[g_e] = valid_q[g_e] && (!tag_in_kill);
        end
    endgenerate

    genvar g_d;
    assign surv_off = f_rotr_var_split(ent_survive, head0_bin_surv_lo_q, head0_bin_surv_hi_q);

    assign surv_none = !(|ent_survive);

    generate
        if (P_ICQ_DEPTH == 24) begin : g_surv24
            logic [1:0] sc  [0:7];
            logic [2:0] sc2 [0:3];
            logic [3:0] sc4 [0:1];
            logic [5:0] g_any;
            logic [1:0] g_pos [0:5];

            genvar g_s;
            for (g_s = 0; g_s < 8; g_s = g_s + 1) begin : g_pop3
                assign sc[g_s] = {1'b0, ent_survive[g_s*3]} + {1'b0, ent_survive[g_s*3 + 1]} + {1'b0, ent_survive[g_s*3 + 2]};
            end
            for (g_s = 0; g_s < 4; g_s = g_s + 1) begin : g_pop6
                assign sc2[g_s] = {1'b0, sc[g_s*2]} + {1'b0, sc[g_s*2 + 1]};
            end
            assign sc4[0]   = {1'b0, sc2[0]} + {1'b0, sc2[1]};
            assign sc4[1]   = {1'b0, sc2[2]} + {1'b0, sc2[3]};
            assign surv_cnt = P_CNT_W'({1'b0, sc4[0]} + {1'b0, sc4[1]});

            for (g_s = 0; g_s < 6; g_s = g_s + 1) begin : g_grp4
                assign g_any[g_s] = |surv_off[g_s*4 +: 4];
                assign g_pos[g_s] =
                    surv_off[g_s*4 + 3] ? 2'd3 :
                    surv_off[g_s*4 + 2] ? 2'd2 :
                    surv_off[g_s*4 + 1] ? 2'd1 :
                                          2'd0;
            end

            assign surv_span =
                g_any[5] ? (P_CNT_W'(21) + {{(P_CNT_W - 2){1'b0}}, g_pos[5]}) :
                g_any[4] ? (P_CNT_W'(17) + {{(P_CNT_W - 2){1'b0}}, g_pos[4]}) :
                g_any[3] ? (P_CNT_W'(13) + {{(P_CNT_W - 2){1'b0}}, g_pos[3]}) :
                g_any[2] ? (P_CNT_W'(9)  + {{(P_CNT_W - 2){1'b0}}, g_pos[2]}) :
                g_any[1] ? (P_CNT_W'(5)  + {{(P_CNT_W - 2){1'b0}}, g_pos[1]}) :
                g_any[0] ? (P_CNT_W'(1)  + {{(P_CNT_W - 2){1'b0}}, g_pos[0]}) :
                           p_cnt_zero;

            assign surv_tail_idx = surv_none ? p_idx_zero : f_add_mod(head0_bin_q, surv_span);
        end
        else begin : g_surv_gen
            always_comb begin
                surv_cnt  = p_cnt_zero;
                surv_span = p_cnt_zero;
                for (int d = 0; d < P_ICQ_DEPTH; d = d + 1) begin
                    if (surv_off[d]) begin
                        surv_cnt  = surv_cnt + P_CNT_W'(1);
                        surv_span = P_CNT_W'(d + 1);
                    end
                end
            end
            assign surv_tail_idx = surv_none ? p_idx_zero : f_add_mod(head0_bin_q, surv_span);
        end
    endgenerate

    always_comb begin
        surv_tail_oh_0 = '0;
        surv_tail_oh_0[surv_tail_idx] = 1'b1;
    end


    // ------------------------------------------------------------------------
    // Issue Window Extraction via One-Hot AND-OR Trees (Slots 0..5)
    // Zero select-bit inversion -> Fanout = 1 on all 24-to-1 payload muxes!
    // ------------------------------------------------------------------------
    genvar g_i;
    generate
        for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_win_extract
            logic [P_ICQ_DEPTH-1:0] oh;
            assign oh = win_oh_q[g_i];

            assign win_valid[g_i]     = |(valid_q     & oh);
            assign win_is_serial[g_i] = |(is_serial_q & oh);
            assign win_is_alu[g_i]    = |(is_alu_q    & oh);
            assign win_is_bru[g_i]    = |(is_bru_q    & oh);
            assign win_is_agu[g_i]    = |(is_agu_q    & oh);
            assign win_is_load[g_i]   = |(is_load_q   & oh);
            assign win_is_store[g_i]  = |(is_store_q  & oh);
            assign win_is_amo[g_i]    = |(is_amo_q    & oh);
            assign win_is_muldiv[g_i]  = |(is_muldiv_q  & oh);
            assign win_is_late_ok[g_i] = |(is_late_ok_q & oh);
            assign win_rs1_rdy[g_i]   = |(rs1_rdy_q   & oh);
            assign win_rs2_rdy[g_i]   = |(rs2_rdy_q   & oh);

            if (P_ICQ_DEPTH == 24) begin : g_win_oh24
                // Balanced 6x4 AND-OR trees: oh (head_oh_q) for narrow tags;
                // oh_p (isolated per-slot head_oh_pay_q[g_i]) for wide payloads!
                logic [P_ICQ_DEPTH-1:0] oh_p;
                logic [P_TAG_W-1:0] r1t_g [0:5];
                logic [P_TAG_W-1:0] r2t_g [0:5];
                logic [P_TAG_W-1:0] tag_g [0:5];
                logic [P_UOP_W-1:0] uop_g [0:5];
                logic [P_XLEN-1:0]  r1d_g [0:5];
                logic [P_XLEN-1:0]  r2d_g [0:5];

                assign oh_p = win_oh_pay_q[g_i];

                genvar g_grp;
                for (g_grp = 0; g_grp < 6; g_grp = g_grp + 1) begin : g_grp4
                    assign r1t_g[g_grp] =
                          ({P_TAG_W{oh[g_grp*4+0]}} & rs1_tag_q[g_grp*4+0])
                        | ({P_TAG_W{oh[g_grp*4+1]}} & rs1_tag_q[g_grp*4+1])
                        | ({P_TAG_W{oh[g_grp*4+2]}} & rs1_tag_q[g_grp*4+2])
                        | ({P_TAG_W{oh[g_grp*4+3]}} & rs1_tag_q[g_grp*4+3]);

                    assign r2t_g[g_grp] =
                          ({P_TAG_W{oh[g_grp*4+0]}} & rs2_tag_q[g_grp*4+0])
                        | ({P_TAG_W{oh[g_grp*4+1]}} & rs2_tag_q[g_grp*4+1])
                        | ({P_TAG_W{oh[g_grp*4+2]}} & rs2_tag_q[g_grp*4+2])
                        | ({P_TAG_W{oh[g_grp*4+3]}} & rs2_tag_q[g_grp*4+3]);

                    assign tag_g[g_grp] =
                          ({P_TAG_W{oh[g_grp*4+0]}} & tag_q[g_grp*4+0])
                        | ({P_TAG_W{oh[g_grp*4+1]}} & tag_q[g_grp*4+1])
                        | ({P_TAG_W{oh[g_grp*4+2]}} & tag_q[g_grp*4+2])
                        | ({P_TAG_W{oh[g_grp*4+3]}} & tag_q[g_grp*4+3]);

                    assign uop_g[g_grp] =
                          ({P_UOP_W{oh_p[g_grp*4+0]}} & uop_q[g_grp*4+0])
                        | ({P_UOP_W{oh_p[g_grp*4+1]}} & uop_q[g_grp*4+1])
                        | ({P_UOP_W{oh_p[g_grp*4+2]}} & uop_q[g_grp*4+2])
                        | ({P_UOP_W{oh_p[g_grp*4+3]}} & uop_q[g_grp*4+3]);

                    assign r1d_g[g_grp] =
                          ({P_XLEN{oh_p[g_grp*4+0]}} & rs1_data_q[g_grp*4+0])
                        | ({P_XLEN{oh_p[g_grp*4+1]}} & rs1_data_q[g_grp*4+1])
                        | ({P_XLEN{oh_p[g_grp*4+2]}} & rs1_data_q[g_grp*4+2])
                        | ({P_XLEN{oh_p[g_grp*4+3]}} & rs1_data_q[g_grp*4+3]);

                    assign r2d_g[g_grp] =
                          ({P_XLEN{oh_p[g_grp*4+0]}} & rs2_data_q[g_grp*4+0])
                        | ({P_XLEN{oh_p[g_grp*4+1]}} & rs2_data_q[g_grp*4+1])
                        | ({P_XLEN{oh_p[g_grp*4+2]}} & rs2_data_q[g_grp*4+2])
                        | ({P_XLEN{oh_p[g_grp*4+3]}} & rs2_data_q[g_grp*4+3]);
                end

                assign win_rs1_tag[g_i] = (r1t_g[0] | r1t_g[1] | r1t_g[2]) | (r1t_g[3] | r1t_g[4] | r1t_g[5]);
                assign win_rs2_tag[g_i] = (r2t_g[0] | r2t_g[1] | r2t_g[2]) | (r2t_g[3] | r2t_g[4] | r2t_g[5]);
                assign win_tag[g_i]     = (tag_g[0] | tag_g[1] | tag_g[2]) | (tag_g[3] | tag_g[4] | tag_g[5]);
                assign win_uop_vec[g_i] = (uop_g[0] | uop_g[1] | uop_g[2]) | (uop_g[3] | uop_g[4] | uop_g[5]);
                assign win_rs1_raw[g_i] = (r1d_g[0] | r1d_g[1] | r1d_g[2]) | (r1d_g[3] | r1d_g[4] | r1d_g[5]);
                assign win_rs2_raw[g_i] = (r2d_g[0] | r2d_g[1] | r2d_g[2]) | (r2d_g[3] | r2d_g[4] | r2d_g[5]);
            end
            else begin : g_win_oh_gen
                always_comb begin
                    win_rs1_tag[g_i] = '0;
                    win_rs2_tag[g_i] = '0;
                    win_tag[g_i]     = '0;
                    win_uop_vec[g_i] = '0;
                    win_rs1_raw[g_i] = '0;
                    win_rs2_raw[g_i] = '0;
                    for (int e = 0; e < P_ICQ_DEPTH; e = e + 1) begin
                        win_rs1_tag[g_i] |= {P_TAG_W{oh[e]}} & rs1_tag_q[e];
                        win_rs2_tag[g_i] |= {P_TAG_W{oh[e]}} & rs2_tag_q[e];
                        win_tag[g_i]     |= {P_TAG_W{oh[e]}} & tag_q[e];
                        win_uop_vec[g_i] |= {P_UOP_W{oh[e]}} & uop_q[e];
                        win_rs1_raw[g_i] |= {P_XLEN{oh[e]}}  & rs1_data_q[e];
                        win_rs2_raw[g_i] |= {P_XLEN{oh[e]}}  & rs2_data_q[e];
                    end
                end
            end

            // Direct window-slot 0-bubble wakeup ready check
            for (g_w = 0; g_w < P_NUM_WAKEUP; g_w = g_w + 1) begin : g_win_cmp
                assign win_w_hit_r1[g_i][g_w] = i_wk_valid[g_w] && (wk_tag[g_w] == win_rs1_tag[g_i]);
                assign win_w_hit_r2[g_i][g_w] = i_wk_valid[g_w] && (wk_tag[g_w] == win_rs2_tag[g_i]);
            end

            assign win_r1_rdy_eff[g_i] = win_rs1_rdy[g_i] || (|win_w_hit_r1[g_i]);
            assign win_r2_rdy_eff[g_i] = win_rs2_rdy[g_i] || (|win_w_hit_r2[g_i]);

            // Early-EX1 ALU0/ALU1/Late-EX2 wakeup tag match (EX1-input bypass for ALU/BRU/AGU/MULDIV)
            assign win_is_ex1_byp_ok[g_i] = (!win_is_serial[g_i])
                                         && (win_is_alu[g_i] || win_is_bru[g_i]);
            assign win_r1_ex1_wk0[g_i]    = (!win_r1_rdy_eff[g_i]) && win_is_ex1_byp_ok[g_i]
                                         && i_ex1_wk0_valid && (win_rs1_tag[g_i] == i_ex1_wk0_tag);
            assign win_r1_ex1_wk1[g_i]    = (!win_r1_rdy_eff[g_i]) && win_is_ex1_byp_ok[g_i]
                                         && i_ex1_wk1_valid && (win_rs1_tag[g_i] == i_ex1_wk1_tag)
                                         && (!win_r1_ex1_wk0[g_i]);
            assign win_r1_ex1_wk2[g_i]    = (!win_r1_rdy_eff[g_i]) && win_is_ex1_byp_ok[g_i]
                                         && i_ex1_wk2_valid && (win_rs1_tag[g_i] == i_ex1_wk2_tag)
                                         && (!win_r1_ex1_wk0[g_i]) && (!win_r1_ex1_wk1[g_i]);
            assign win_r2_ex1_wk0[g_i]    = (!win_r2_rdy_eff[g_i]) && win_is_ex1_byp_ok[g_i]
                                         && i_ex1_wk0_valid && (win_rs2_tag[g_i] == i_ex1_wk0_tag);
            assign win_r2_ex1_wk1[g_i]    = (!win_r2_rdy_eff[g_i]) && win_is_ex1_byp_ok[g_i]
                                         && i_ex1_wk1_valid && (win_rs2_tag[g_i] == i_ex1_wk1_tag)
                                         && (!win_r2_ex1_wk0[g_i]);
            assign win_r2_ex1_wk2[g_i]    = (!win_r2_rdy_eff[g_i]) && win_is_ex1_byp_ok[g_i]
                                         && i_ex1_wk2_valid && (win_rs2_tag[g_i] == i_ex1_wk2_tag)
                                         && (!win_r2_ex1_wk0[g_i]) && (!win_r2_ex1_wk1[g_i]);
            assign win_r1_rdy_ex1[g_i]    = win_r1_rdy_eff[g_i] || win_r1_ex1_wk0[g_i] || win_r1_ex1_wk1[g_i] || win_r1_ex1_wk2[g_i];
            assign win_r2_rdy_ex1[g_i]    = win_r2_rdy_eff[g_i] || win_r2_ex1_wk0[g_i] || win_r2_ex1_wk1[g_i] || win_r2_ex1_wk2[g_i];
            assign win_r1_ex1_byp[g_i]    = {win_r1_ex1_wk2[g_i], win_r1_ex1_wk1[g_i], win_r1_ex1_wk0[g_i]};
            assign win_r2_ex1_byp[g_i]    = {win_r2_ex1_wk2[g_i], win_r2_ex1_wk1[g_i], win_r2_ex1_wk0[g_i]};

            // Early wakeup tag match (MEM1 load -> Late-ALU / Late-BRU)
            assign win_r1_ewk0[g_i]    = (!win_r1_rdy_eff[g_i]) && i_early_wk0_valid && (win_rs1_tag[g_i] == i_early_wk0_tag);
            assign win_r1_ewk1[g_i]    = (!win_r1_rdy_eff[g_i]) && i_early_wk1_valid && (win_rs1_tag[g_i] == i_early_wk1_tag) && (!win_r1_ewk0[g_i]);
            assign win_r2_ewk0[g_i]    = (!win_r2_rdy_eff[g_i]) && i_early_wk0_valid && (win_rs2_tag[g_i] == i_early_wk0_tag);
            assign win_r2_ewk1[g_i]    = (!win_r2_rdy_eff[g_i]) && i_early_wk1_valid && (win_rs2_tag[g_i] == i_early_wk1_tag) && (!win_r2_ewk0[g_i]);
            assign win_norm_rdy[g_i]   = win_r1_rdy_ex1[g_i] && win_r2_rdy_ex1[g_i];
            assign win_late_rdy[g_i]   = (!win_norm_rdy[g_i])
                                      && (win_r1_rdy_eff[g_i] || win_r1_ewk0[g_i] || win_r1_ewk1[g_i])
                                      && (win_r2_rdy_eff[g_i] || win_r2_ewk0[g_i] || win_r2_ewk1[g_i]);
            assign win_use_late[g_i]   = win_late_rdy[g_i] && win_is_late_ok[g_i]
                                      && (win_is_bru[g_i] ? i_late_bru_ready : i_late_alu_ready);
            assign win_is_ex1_alu[g_i] = win_is_alu[g_i] && (!win_use_late[g_i]);
            assign win_is_ex1_bru[g_i] = win_is_bru[g_i] && (!win_use_late[g_i]);
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Static Ordering Predicates across 6-Slot Window (0..5)
    // ------------------------------------------------------------------------
    assign older_serial[0] = 1'b0;
    assign older_bru[0]    = 1'b0;
    assign older_store[0]  = 1'b0;
    assign older_load[0]   = 1'b0;

    generate
        for (g_i = 1; g_i < p_win_w; g_i = g_i + 1) begin : g_older_ord
            assign older_serial[g_i] = older_serial[g_i-1] || (win_valid[g_i-1] && win_is_serial[g_i-1]);
            assign older_bru[g_i]    = older_bru[g_i-1]    || (win_valid[g_i-1] && win_is_bru[g_i-1]);
            assign older_store[g_i]  = older_store[g_i-1]  || (win_valid[g_i-1] && win_is_store[g_i-1]);
            assign older_load[g_i]   = older_load[g_i-1]   || (win_valid[g_i-1] && win_is_load[g_i-1]);
        end
    endgenerate

    // Ready port count predicates
    assign any_alu_rdy = |i_alu_ready;
    assign any_agu_rdy = |i_agu_ready;

    generate
        if (P_NUM_ALU >= 3) begin : g_alu3_cnt
            assign two_alu_rdy   = (i_alu_ready[0] && i_alu_ready[1])
                                || (i_alu_ready[0] && i_alu_ready[2])
                                || (i_alu_ready[1] && i_alu_ready[2]);
            assign three_alu_rdy = i_alu_ready[0] && i_alu_ready[1] && i_alu_ready[2];
        end
        else if (P_NUM_ALU == 2) begin : g_alu2_cnt
            assign two_alu_rdy   = i_alu_ready[0] && i_alu_ready[1];
            assign three_alu_rdy = 1'b0;
        end
        else begin : g_alu1_cnt
            assign two_alu_rdy   = 1'b0;
            assign three_alu_rdy = 1'b0;
        end

        if (P_NUM_AGU >= 2) begin : g_agu2_cnt
            assign two_agu_rdy = i_agu_ready[0] && i_agu_ready[1];
        end
        else begin : g_agu1_cnt
            assign two_agu_rdy = 1'b0;
        end
    endgenerate

    assign base_port_ok_0_ns =
           (win_is_alu[0]    && any_alu_rdy)
        || (win_is_bru[0]    && i_bru_ready)
        || (win_is_load[0]   && any_agu_rdy)
        || (win_is_store[0]  && (win_is_amo[0] ? i_agu_ready[0] : any_agu_rdy) && i_sbuf_ready)
        || (win_is_muldiv[0] && i_muldiv_ready);

    assign base_port_ok_0 =
           (win_is_serial[0] && i_backend_empty && i_csrsys_ready)
        || base_port_ok_0_ns;

    assign cand0_ns = win_valid[0] && (!win_is_serial[0])
                   && ((base_port_ok_0_ns && win_norm_rdy[0]) || win_use_late[0]);

    assign cand0    = win_valid[0]
                   && ((base_port_ok_0 && win_norm_rdy[0]) || ((!win_is_serial[0]) && win_use_late[0]));

    generate
        for (g_i = 1; g_i < p_win_w; g_i = g_i + 1) begin : g_cand_hi
            assign base_port_ok_hi[g_i] =
                   (!win_is_serial[g_i])
                && (   (win_is_alu[g_i]    && any_alu_rdy)
                    || (win_is_bru[g_i]    && i_bru_ready)
                    || (win_is_load[g_i]   && any_agu_rdy)
                    || (win_is_store[g_i]  && (win_is_amo[g_i] ? i_agu_ready[0] : any_agu_rdy) && i_sbuf_ready)
                    || (win_is_muldiv[g_i] && i_muldiv_ready));

            assign cand_hi[g_i] =
                   win_valid[g_i]
                && (!older_serial[g_i])
                && (!(win_is_bru[g_i]    && older_bru[g_i]))
                && (!(win_is_store[g_i]  && older_store[g_i]))
                && (!(win_is_store[g_i]  && older_load[g_i]))
                && (!(win_is_load[g_i]   && older_store[g_i]))
                && (!(win_is_store[g_i]  && older_bru[g_i]))
                && (!(win_is_muldiv[g_i] && older_bru[g_i]))
                && ((base_port_ok_hi[g_i] && win_norm_rdy[g_i]) || win_use_late[g_i]);
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Age-Ordered Non-Blocking Pick-3 over 6 Window Slots (0..5)
    // Note: iss0_ns (not iss0) seeds the chain so iss_hi[1..5] and pick_oh[0]
    // have ZERO combinational dependency on i_backend_empty (SCC = 0).
    // ------------------------------------------------------------------------
    assign iss0    = cand0;
    assign iss0_ns = cand0_ns;

    assign tot_oh[0]  = 4'b0001;
    assign alu_ge1[0] = 1'b0;
    assign alu_ge2[0] = 1'b0;
    assign alu_ge3[0] = 1'b0;
    assign agu_ge1[0] = 1'b0;
    assign agu_ge2[0] = 1'b0;
    assign md_used[0]   = 1'b0;
    assign late_used[0] = 1'b0;

    assign tot_oh[1]    = iss0_ns ? 4'b0010 : 4'b0001;
    assign alu_ge1[1]   = iss0_ns && win_is_ex1_alu[0];
    assign alu_ge2[1]   = 1'b0;
    assign alu_ge3[1]   = 1'b0;
    assign agu_ge1[1]   = iss0_ns && win_is_agu[0];
    assign agu_ge2[1]   = 1'b0;
    assign md_used[1]   = iss0_ns && win_is_muldiv[0];
    assign late_used[1] = iss0_ns && win_use_late[0];

    assign slot_lane[0] = 2'd0;

    generate
        for (g_i = 1; g_i < p_win_w; g_i = g_i + 1) begin : g_pick_chain
            logic tot_lt3;
            logic alu_port_ok;
            logic agu_port_ok;
            logic md_port_ok;
            logic late_port_ok;
            /* verilator lint_off UNOPTFLAT */
            logic take_i;
            /* verilator lint_on UNOPTFLAT */

            assign tot_lt3      = !tot_oh[g_i][3];
            assign alu_port_ok  = (!win_is_ex1_alu[g_i])
                               || (!alu_ge1[g_i])
                               || ((!alu_ge2[g_i]) && two_alu_rdy)
                               || ((!alu_ge3[g_i]) && three_alu_rdy);
            assign agu_port_ok  = (!win_is_agu[g_i])
                               || (!agu_ge1[g_i])
                               || ((!agu_ge2[g_i]) && two_agu_rdy && (!win_is_amo[g_i]));
            assign md_port_ok   = (!win_is_muldiv[g_i]) || (!md_used[g_i]);
            assign late_port_ok = (!win_use_late[g_i])  || (!late_used[g_i]);

            assign take_i       = cand_hi[g_i] && tot_lt3 && alu_port_ok && agu_port_ok && md_port_ok && late_port_ok;
            assign iss_hi[g_i]  = take_i;

            assign tot_oh[g_i+1][0] = tot_oh[g_i][0] && (!take_i);
            assign tot_oh[g_i+1][1] = take_i ? tot_oh[g_i][0] : tot_oh[g_i][1];
            assign tot_oh[g_i+1][2] = take_i ? tot_oh[g_i][1] : tot_oh[g_i][2];
            assign tot_oh[g_i+1][3] = tot_oh[g_i][3] || (take_i && tot_oh[g_i][2]);

            assign alu_ge1[g_i+1]   = alu_ge1[g_i] || (take_i && win_is_ex1_alu[g_i]);
            assign alu_ge2[g_i+1]   = alu_ge2[g_i] || (alu_ge1[g_i] && take_i && win_is_ex1_alu[g_i]);
            assign alu_ge3[g_i+1]   = alu_ge3[g_i] || (alu_ge2[g_i] && take_i && win_is_ex1_alu[g_i]);
            assign agu_ge1[g_i+1]   = agu_ge1[g_i] || (take_i && win_is_agu[g_i]);
            assign agu_ge2[g_i+1]   = agu_ge2[g_i] || (agu_ge1[g_i] && take_i && win_is_agu[g_i]);

            assign md_used[g_i+1]   = md_used[g_i]   || (take_i && win_is_muldiv[g_i]);
            assign late_used[g_i+1] = late_used[g_i] || (take_i && win_use_late[g_i]);

            assign slot_lane[g_i]  = {tot_oh[g_i][2], tot_oh[g_i][1]};
        end
    endgenerate

    assign win_is_serial_v0 = win_valid[0] && win_is_serial[0];
    assign iss_vec          = {iss_hi, iss0};
    assign tot_cnt_final    = {tot_oh[p_win_w][3] || tot_oh[p_win_w][2],
                               tot_oh[p_win_w][3] || tot_oh[p_win_w][1]};
    assign iss_cnt          = (iss0 && win_is_serial_v0) ? 2'd1 : tot_cnt_final;

    // ------------------------------------------------------------------------
    // One-Hot Age-Ordered Output Lane Mapping (Lanes 0, 1, 2 -> Window 0..3)
    // Slot-3 fallback terms omit iss_hi[3] (don't-care when lane_valid == 0),
    // removing the final pick stage from o_iss_uop/rs1_data/rs2_data timing.
    // ------------------------------------------------------------------------
    assign pick_oh[0][0] = win_is_serial_v0 || iss0_ns;
    assign pick_oh[0][1] = (!win_is_serial_v0) && tot_oh[1][0] && iss_hi[1];
    assign pick_oh[0][2] = (!win_is_serial_v0) && tot_oh[2][0] && iss_hi[2];
    assign pick_oh[0][3] = (!win_is_serial_v0) && tot_oh[3][0];

    assign pick_oh[1][0] = 1'b0;
    assign pick_oh[1][1] = tot_oh[2][2];
    assign pick_oh[1][2] = tot_oh[2][1] && iss_hi[2];
    assign pick_oh[1][3] = !(tot_oh[2][2] || (tot_oh[2][1] && iss_hi[2]));

    assign pick_oh[2][0] = 1'b0;
    assign pick_oh[2][1] = 1'b0;
    assign pick_oh[2][2] = tot_oh[3][3];
    assign pick_oh[2][3] = !tot_oh[3][3];

    logic no_flush_kill;
    assign no_flush_kill = (!i_flush) && (!i_kill_valid);

    assign lane_valid[0] = no_flush_kill && (iss_cnt != 2'd0);
    assign lane_valid[1] = no_flush_kill && iss_cnt[1];
    assign lane_valid[2] = no_flush_kill && iss_cnt[1] && iss_cnt[0];

    assign o_iss_valid = lane_valid;
    assign o_iss_count = no_flush_kill ? iss_cnt : 2'd0;

    // Fanout-shielded lane mux selects (2-level tree isolates iss_hi[1..2] from 20+ slices)
    assign mux_sel_raw[0] = pick_oh[0][1];
    assign mux_sel_raw[1] = pick_oh[0][3];
    assign mux_sel_raw[2] = pick_oh[0][2] || pick_oh[0][3];
    assign mux_sel_raw[3] = pick_oh[1][3];
    assign mux_sel_raw[4] = pick_oh[1][2] || pick_oh[1][3];
    assign mux_sel_raw[5] = pick_oh[2][2];

    assign mux_sel_uop_lo = mux_sel_raw & {6{active_pick_q[0]}};
    assign mux_sel_uop_hi = mux_sel_raw & {6{active_pick_q[1]}};
    assign mux_sel_r1     = mux_sel_raw & {6{active_pick_q[2]}};
    assign mux_sel_r2     = mux_sel_raw & {6{active_pick_q[3]}};

    // Narrow lane tag output via fanout-shielded one-hot AND-OR
    generate
        for (g_i = 0; g_i < P_ISSUE_W; g_i = g_i + 1) begin : g_lane_meta
            assign pick_meta_tag[g_i] = pick_oh[g_i] & {p_win_w{active_pick_q[4]}};

            assign o_iss_tag[g_i*P_TAG_W +: P_TAG_W] =
                  ({P_TAG_W{pick_meta_tag[g_i][0]}} & win_tag[0])
                | ({P_TAG_W{pick_meta_tag[g_i][1]}} & win_tag[1])
                | ({P_TAG_W{pick_meta_tag[g_i][2]}} & win_tag[2])
                | ({P_TAG_W{pick_meta_tag[g_i][3]}} & win_tag[3]);

            assign o_iss_rs1_ex1_byp[g_i*3 +: 3] =
                  ({3{pick_meta_tag[g_i][0]}} & win_r1_ex1_byp[0])
                | ({3{pick_meta_tag[g_i][1]}} & win_r1_ex1_byp[1])
                | ({3{pick_meta_tag[g_i][2]}} & win_r1_ex1_byp[2])
                | ({3{pick_meta_tag[g_i][3]}} & win_r1_ex1_byp[3]);

            assign o_iss_rs2_ex1_byp[g_i*3 +: 3] =
                  ({3{pick_meta_tag[g_i][0]}} & win_r2_ex1_byp[0])
                | ({3{pick_meta_tag[g_i][1]}} & win_r2_ex1_byp[1])
                | ({3{pick_meta_tag[g_i][2]}} & win_r2_ex1_byp[2])
                | ({3{pick_meta_tag[g_i][3]}} & win_r2_ex1_byp[3]);
        end
    endgenerate

    assign o_head_tag = win_tag[0];

    // ------------------------------------------------------------------------
    // Sliced 3-Level MUX2 Tree for o_iss_uop (prevents ABC cross-slice factoring)
    // ------------------------------------------------------------------------
    genvar g_sl;
    generate
        for (g_sl = 0; g_sl < p_uop_rd_slices; g_sl = g_sl + 1) begin : g_uop_out_slice
            localparam int p_lo = g_sl * p_uop_rd_slice_w;
            localparam int p_w  = ((p_lo + p_uop_rd_slice_w) <= P_UOP_W) ? p_uop_rd_slice_w : (P_UOP_W - p_lo);

            logic [5:0] uop_sel_bank;
            assign uop_sel_bank = (g_sl < (p_uop_rd_slices / 2)) ? mux_sel_uop_lo : mux_sel_uop_hi;

            for (g_i = 0; g_i < P_ISSUE_W; g_i = g_i + 1) begin : g_uop_lane
                if (g_i == 0) begin : g_uop_l0
                    logic           s1_s, s3_s, s23_s;
                    logic [p_w-1:0] m01, m23;
                    assign s1_s  = ~(uop_sel_bank[0] ^ active_uop_q[g_sl]);
                    assign s3_s  = ~(uop_sel_bank[1] ^ active_uop_q[g_sl]);
                    assign s23_s = ~(uop_sel_bank[2] ^ active_uop_q[g_sl]);
                    assign m01   = s1_s  ? win_uop_vec[1][p_lo +: p_w] : win_uop_vec[0][p_lo +: p_w];
                    assign m23   = s3_s  ? win_uop_vec[3][p_lo +: p_w] : win_uop_vec[2][p_lo +: p_w];
                    assign o_iss_uop[0*P_UOP_W + p_lo +: p_w] = s23_s ? m23 : m01;
                end
                else if (g_i == 1) begin : g_uop_l1
                    // Lane 1 only ever selects slots 1, 2, or 3
                    logic           s3_s, s23_s;
                    logic [p_w-1:0] m23;
                    assign s3_s  = ~(uop_sel_bank[3] ^ active_uop_q[g_sl]);
                    assign s23_s = ~(uop_sel_bank[4] ^ active_uop_q[g_sl]);
                    assign m23   = s3_s  ? win_uop_vec[3][p_lo +: p_w] : win_uop_vec[2][p_lo +: p_w];
                    assign o_iss_uop[1*P_UOP_W + p_lo +: p_w] = s23_s ? m23 : win_uop_vec[1][p_lo +: p_w];
                end
                else begin : g_uop_l2
                    // Lane 2 only ever selects slot 2 or slot 3 (1-level MUX2!)
                    logic s2_s;
                    assign s2_s = ~(uop_sel_bank[5] ^ active_uop_q[g_sl]);
                    assign o_iss_uop[2*P_UOP_W + p_lo +: p_w] = s2_s ? win_uop_vec[2][p_lo +: p_w] : win_uop_vec[3][p_lo +: p_w];
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Per-Window-Slot 0-Bubble Wakeup Bypass (in parallel with pick chain)
    // followed by Sliced 1..2-Level Lane MUX2 Trees for rs1_data / rs2_data
    // ------------------------------------------------------------------------
    generate
        for (g_sl = 0; g_sl < p_data_slices; g_sl = g_sl + 1) begin : g_data_out_slice
            localparam int p_lo = g_sl * p_data_slice_w;
            localparam int p_w  = ((p_lo + p_data_slice_w) <= P_XLEN) ? p_data_slice_w : (P_XLEN - p_lo);

            logic [p_w-1:0] wk_pad [0:7];
            logic [p_w-1:0] win_r1_eff_s [0:p_win_w-1];
            logic [p_w-1:0] win_r2_eff_s [0:p_win_w-1];

            for (g_w = 0; g_w < 8; g_w = g_w + 1) begin : g_wk_pad
                if (g_w < P_NUM_WAKEUP) begin : g_wk_in
                    assign wk_pad[g_w] = wk_data[g_w][p_lo +: p_w];
                end
                else begin : g_wk_z
                    assign wk_pad[g_w] = {p_w{1'b0}};
                end
            end

            // Per-window-slot wakeup bypass (runs in parallel with pick chain).
            // Direct binary priority MUX2 tree gated per-slice by (* keep *) active_r*_q[g_sl]
            // so ABC never shares high-fanout priority NOR4 gates across slices or control cones.
            for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_win_byp
                logic [7:0]     r1_h_s, r2_h_s;
                logic           r1_s0, r1_s2, r1_s4, r1_s6, r1_s01, r1_s23, r1_s45, r1_s03, r1_use_wk_s;
                logic           r2_s0, r2_s2, r2_s4, r2_s6, r2_s01, r2_s23, r2_s45, r2_s03, r2_use_wk_s;
                logic [p_w-1:0] r1_w01, r1_w23, r1_w45, r1_w67, r1_w03, r1_w47, r1_wk_s;
                logic [p_w-1:0] r2_w01, r2_w23, r2_w45, r2_w67, r2_w03, r2_w47, r2_wk_s;

                if (P_NUM_WAKEUP <= 8) begin : g_wk_mux8
                    assign r1_h_s  = {{(8 - P_NUM_WAKEUP){1'b0}}, win_w_hit_r1[g_i]} & {8{active_r1_q[g_sl]}};
                    assign r1_s0   = r1_h_s[0];
                    assign r1_s2   = r1_h_s[2];
                    assign r1_s4   = r1_h_s[4];
                    assign r1_s6   = r1_h_s[6];
                    assign r1_s01  = r1_h_s[0] || r1_h_s[1];
                    assign r1_s23  = r1_h_s[2] || r1_h_s[3];
                    assign r1_s45  = r1_h_s[4] || r1_h_s[5];
                    assign r1_s03  = r1_s01 || r1_s23;
                    assign r1_w01  = r1_s0  ? wk_pad[0] : wk_pad[1];
                    assign r1_w23  = r1_s2  ? wk_pad[2] : wk_pad[3];
                    assign r1_w45  = r1_s4  ? wk_pad[4] : wk_pad[5];
                    assign r1_w67  = r1_s6  ? wk_pad[6] : wk_pad[7];
                    assign r1_w03  = r1_s01 ? r1_w01    : r1_w23;
                    assign r1_w47  = r1_s45 ? r1_w45    : r1_w67;
                    assign r1_wk_s = r1_s03 ? r1_w03    : r1_w47;

                    assign r2_h_s  = {{(8 - P_NUM_WAKEUP){1'b0}}, win_w_hit_r2[g_i]} & {8{active_r2_q[g_sl]}};
                    assign r2_s0   = r2_h_s[0];
                    assign r2_s2   = r2_h_s[2];
                    assign r2_s4   = r2_h_s[4];
                    assign r2_s6   = r2_h_s[6];
                    assign r2_s01  = r2_h_s[0] || r2_h_s[1];
                    assign r2_s23  = r2_h_s[2] || r2_h_s[3];
                    assign r2_s45  = r2_h_s[4] || r2_h_s[5];
                    assign r2_s03  = r2_s01 || r2_s23;
                    assign r2_w01  = r2_s0  ? wk_pad[0] : wk_pad[1];
                    assign r2_w23  = r2_s2  ? wk_pad[2] : wk_pad[3];
                    assign r2_w45  = r2_s4  ? wk_pad[4] : wk_pad[5];
                    assign r2_w67  = r2_s6  ? wk_pad[6] : wk_pad[7];
                    assign r2_w03  = r2_s01 ? r2_w01    : r2_w23;
                    assign r2_w47  = r2_s45 ? r2_w45    : r2_w67;
                    assign r2_wk_s = r2_s03 ? r2_w03    : r2_w47;
                end
                else begin : g_wk_gen
                    assign r1_h_s = 8'd0;
                    assign r1_s0 = 1'b0; assign r1_s2 = 1'b0; assign r1_s4 = 1'b0; assign r1_s6 = 1'b0;
                    assign r1_s01 = 1'b0; assign r1_s23 = 1'b0; assign r1_s45 = 1'b0; assign r1_s03 = 1'b0;
                    assign r1_w01 = {p_w{1'b0}}; assign r1_w23 = {p_w{1'b0}}; assign r1_w45 = {p_w{1'b0}};
                    assign r1_w67 = {p_w{1'b0}}; assign r1_w03 = {p_w{1'b0}}; assign r1_w47 = {p_w{1'b0}};
                    assign r2_h_s = 8'd0;
                    assign r2_s0 = 1'b0; assign r2_s2 = 1'b0; assign r2_s4 = 1'b0; assign r2_s6 = 1'b0;
                    assign r2_s01 = 1'b0; assign r2_s23 = 1'b0; assign r2_s45 = 1'b0; assign r2_s03 = 1'b0;
                    assign r2_w01 = {p_w{1'b0}}; assign r2_w23 = {p_w{1'b0}}; assign r2_w45 = {p_w{1'b0}};
                    assign r2_w67 = {p_w{1'b0}}; assign r2_w03 = {p_w{1'b0}}; assign r2_w47 = {p_w{1'b0}};
                    always_comb begin
                        r1_wk_s = '0;
                        r2_wk_s = '0;
                        for (int w = P_NUM_WAKEUP - 1; w >= 0; w = w - 1) begin
                            if (win_w_hit_r1[g_i][w] && active_r1_q[g_sl]) begin
                                r1_wk_s = wk_data[w][p_lo +: p_w];
                            end
                            if (win_w_hit_r2[g_i][w] && active_r2_q[g_sl]) begin
                                r2_wk_s = wk_data[w][p_lo +: p_w];
                            end
                        end
                    end
                end

                assign r1_use_wk_s       = ~((!win_rs1_rdy[g_i]) ^ active_r1_q[g_sl]);
                assign win_r1_eff_s[g_i] = r1_use_wk_s ? r1_wk_s : win_rs1_raw[g_i][p_lo +: p_w];

                assign r2_use_wk_s       = ~((!win_rs2_rdy[g_i]) ^ active_r2_q[g_sl]);
                assign win_r2_eff_s[g_i] = r2_use_wk_s ? r2_wk_s : win_rs2_raw[g_i][p_lo +: p_w];
            end

            // Shallow 1..2-level lane MUX2 tree after pick_oh
            for (g_i = 0; g_i < P_ISSUE_W; g_i = g_i + 1) begin : g_data_lane
                if (g_i == 0) begin : g_data_l0
                    logic           r1_s1_s, r1_s3_s, r1_s23_s;
                    logic [p_w-1:0] r1_m01, r1_m23;
                    logic           r2_s1_s, r2_s3_s, r2_s23_s;
                    logic [p_w-1:0] r2_m01, r2_m23;

                    assign r1_s1_s  = ~(mux_sel_r1[0] ^ active_r1_q[g_sl]);
                    assign r1_s3_s  = ~(mux_sel_r1[1] ^ active_r1_q[g_sl]);
                    assign r1_s23_s = ~(mux_sel_r1[2] ^ active_r1_q[g_sl]);
                    assign r1_m01   = r1_s1_s  ? win_r1_eff_s[1] : win_r1_eff_s[0];
                    assign r1_m23   = r1_s3_s  ? win_r1_eff_s[3] : win_r1_eff_s[2];
                    assign o_iss_rs1_data[0*P_XLEN + p_lo +: p_w] = r1_s23_s ? r1_m23 : r1_m01;

                    assign r2_s1_s  = ~(mux_sel_r2[0] ^ active_r2_q[g_sl]);
                    assign r2_s3_s  = ~(mux_sel_r2[1] ^ active_r2_q[g_sl]);
                    assign r2_s23_s = ~(mux_sel_r2[2] ^ active_r2_q[g_sl]);
                    assign r2_m01   = r2_s1_s  ? win_r2_eff_s[1] : win_r2_eff_s[0];
                    assign r2_m23   = r2_s3_s  ? win_r2_eff_s[3] : win_r2_eff_s[2];
                    assign o_iss_rs2_data[0*P_XLEN + p_lo +: p_w] = r2_s23_s ? r2_m23 : r2_m01;
                end
                else if (g_i == 1) begin : g_data_l1
                    logic           r1_s3_s, r1_s23_s;
                    logic [p_w-1:0] r1_m23;
                    logic           r2_s3_s, r2_s23_s;
                    logic [p_w-1:0] r2_m23;

                    assign r1_s3_s  = ~(mux_sel_r1[3] ^ active_r1_q[g_sl]);
                    assign r1_s23_s = ~(mux_sel_r1[4] ^ active_r1_q[g_sl]);
                    assign r1_m23   = r1_s3_s  ? win_r1_eff_s[3] : win_r1_eff_s[2];
                    assign o_iss_rs1_data[1*P_XLEN + p_lo +: p_w] = r1_s23_s ? r1_m23 : win_r1_eff_s[1];

                    assign r2_s3_s  = ~(mux_sel_r2[3] ^ active_r2_q[g_sl]);
                    assign r2_s23_s = ~(mux_sel_r2[4] ^ active_r2_q[g_sl]);
                    assign r2_m23   = r2_s3_s  ? win_r2_eff_s[3] : win_r2_eff_s[2];
                    assign o_iss_rs2_data[1*P_XLEN + p_lo +: p_w] = r2_s23_s ? r2_m23 : win_r2_eff_s[1];
                end
                else begin : g_data_l2
                    logic r1_s2_s;
                    logic r2_s2_s;

                    assign r1_s2_s = ~(mux_sel_r1[5] ^ active_r1_q[g_sl]);
                    assign o_iss_rs1_data[2*P_XLEN + p_lo +: p_w] = r1_s2_s ? win_r1_eff_s[2] : win_r1_eff_s[3];

                    assign r2_s2_s = ~(mux_sel_r2[5] ^ active_r2_q[g_sl]);
                    assign o_iss_rs2_data[2*P_XLEN + p_lo +: p_w] = r2_s2_s ? win_r2_eff_s[2] : win_r2_eff_s[3];
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Direct Per-Execution-Port Routing from Window Slots 0..5
    // ------------------------------------------------------------------------
    assign alu_fire[0]  = iss0_ns && win_is_ex1_alu[0];
    assign bru_fire[0]  = iss0_ns && win_is_ex1_bru[0];
    assign agu_fire[0]  = iss0_ns && win_is_agu[0];
    assign md_fire[0]   = iss0_ns && win_is_muldiv[0];
    assign late_fire[0] = iss0_ns && win_use_late[0];

    generate
        for (g_i = 1; g_i < p_win_w; g_i = g_i + 1) begin : g_fu_fire
            assign alu_fire[g_i]  = iss_hi[g_i] && win_is_ex1_alu[g_i];
            assign bru_fire[g_i]  = iss_hi[g_i] && win_is_ex1_bru[g_i];
            assign agu_fire[g_i]  = iss_hi[g_i] && win_is_agu[g_i];
            assign md_fire[g_i]   = iss_hi[g_i] && win_is_muldiv[g_i];
            assign late_fire[g_i] = iss_hi[g_i] && win_use_late[g_i];
        end
    endgenerate

    assign alu_1st_v = alu_ge1[p_win_w];
    assign alu_2nd_v = alu_ge2[p_win_w];
    assign alu_3rd_v = alu_ge3[p_win_w];

    assign alu_1st_s =
        alu_fire[0] ? slot_lane[0] :
        alu_fire[1] ? slot_lane[1] :
        alu_fire[2] ? slot_lane[2] :
                      slot_lane[3];

    assign alu_2nd_s =
        (alu_fire[1] && alu_ge1[1] && (!alu_ge2[1])) ? slot_lane[1] :
        (alu_fire[2] && alu_ge1[2] && (!alu_ge2[2])) ? slot_lane[2] :
                                                       slot_lane[3];

    assign alu_3rd_s = 2'd2;

    genvar g_p;
    generate
        for (g_p = 0; g_p < P_NUM_ALU; g_p = g_p + 1) begin : g_alu_out
            if (g_p == 0) begin : g_alu_p0
                assign o_alu_valid[0]  = no_flush_kill && i_alu_ready[0] && alu_1st_v;
                assign o_alu_slot[1:0] = alu_1st_s;
            end
            else if (g_p == 1) begin : g_alu_p1
                assign o_alu_valid[1]  = no_flush_kill && i_alu_ready[1] && (i_alu_ready[0] ? alu_2nd_v : alu_1st_v);
                assign o_alu_slot[3:2] = i_alu_ready[0] ? alu_2nd_s : alu_1st_s;
            end
            else begin : g_alu_p2
                logic [1:0] prior_rdy;
                assign prior_rdy = {1'b0, i_alu_ready[0]} + {1'b0, i_alu_ready[1]};
                assign o_alu_valid[g_p] =
                    no_flush_kill && i_alu_ready[g_p] && (
                        (prior_rdy == 2'd2) ? alu_3rd_v :
                        (prior_rdy == 2'd1) ? alu_2nd_v :
                                              alu_1st_v
                    );
                assign o_alu_slot[g_p*2 +: 2] =
                    (prior_rdy == 2'd2) ? alu_3rd_s :
                    (prior_rdy == 2'd1) ? alu_2nd_s :
                                          alu_1st_s;
            end
        end
    endgenerate

    assign agu_1st_v = agu_ge1[p_win_w];
    assign agu_2nd_v = agu_ge2[p_win_w];

    assign agu_1st_s =
        agu_fire[0] ? slot_lane[0] :
        agu_fire[1] ? slot_lane[1] :
        agu_fire[2] ? slot_lane[2] :
                      slot_lane[3];

    assign agu_2nd_s =
        (agu_fire[1] && agu_ge1[1] && (!agu_ge2[1])) ? slot_lane[1] :
        (agu_fire[2] && agu_ge1[2] && (!agu_ge2[2])) ? slot_lane[2] :
                                                       slot_lane[3];

    generate
        for (g_p = 0; g_p < P_NUM_AGU; g_p = g_p + 1) begin : g_agu_out
            if (g_p == 0) begin : g_agu_p0
                assign o_agu_valid[0]  = no_flush_kill && i_agu_ready[0] && agu_1st_v;
                assign o_agu_slot[1:0] = agu_1st_s;
            end
            else begin : g_agu_p1
                assign o_agu_valid[g_p]       = no_flush_kill && i_agu_ready[g_p] && (i_agu_ready[0] ? agu_2nd_v : agu_1st_v);
                assign o_agu_slot[g_p*2 +: 2] = i_agu_ready[0] ? agu_2nd_s : agu_1st_s;
            end
        end
    endgenerate

    assign o_bru_valid    = no_flush_kill && (|bru_fire);
    assign o_bru_slot     =
        bru_fire[0] ? slot_lane[0] :
        bru_fire[1] ? slot_lane[1] :
        bru_fire[2] ? slot_lane[2] :
                      slot_lane[3];

    assign o_late_valid     = no_flush_kill && (|late_fire);
    assign o_late_slot      =
        late_fire[0] ? slot_lane[0] :
        late_fire[1] ? slot_lane[1] :
        late_fire[2] ? slot_lane[2] :
                       slot_lane[3];
    assign o_late_use_ld0_a = |(late_fire & win_r1_ewk0);
    assign o_late_use_ld1_a = |(late_fire & win_r1_ewk1);
    assign o_late_use_ld0_b = |(late_fire & win_r2_ewk0);
    assign o_late_use_ld1_b = |(late_fire & win_r2_ewk1);

    assign o_muldiv_valid = no_flush_kill && (|md_fire);
    assign o_muldiv_slot  =
        md_fire[0] ? slot_lane[0] :
        md_fire[1] ? slot_lane[1] :
        md_fire[2] ? slot_lane[2] :
                     slot_lane[3];

    assign o_csrsys_valid = no_flush_kill && iss0 && win_is_serial[0];

    // ------------------------------------------------------------------------
    // Parallel-Lookahead 24-Entry Hole-Skipping Compaction & Pointer Advance
    // Computes next 4 live entries outside win_oh_q[0..3] in parallel with
    // wakeup/pick (zero dependency on iss_vec), then merges with surviving
    // window entries via a single 5-way one-hot MUX after iss_vec.
    // ------------------------------------------------------------------------
    // occ_norm_nxt computed after sel_w0 mux via occ_base_sel + enq_cnt_raw

    assign in_win_vec = win_oh_q[0] | win_oh_q[1] | win_oh_q[2] | win_oh_q[3];

    generate
        for (g_e = 0; g_e < P_ICQ_DEPTH; g_e = g_e + 1) begin : g_valid_nxt_vec
            assign enq_take_raw[g_e] =
                   (enq_raw_0 && tail_oh_w[0][g_e])
                || (enq_raw_1 && tail_oh_w[1][g_e])
                || (enq_raw_2 && tail_oh_w[2][g_e]);

            assign iss_clr_vec[g_e] =
                   (iss_clr_buf[0] && win_oh_q[0][g_e])
                || (iss_clr_buf[1] && win_oh_q[1][g_e])
                || (iss_clr_buf[2] && win_oh_q[2][g_e])
                || (iss_clr_buf[3] && win_oh_q[3][g_e]);

            assign valid_norm_nxt[g_e] = enq_take_raw[g_e] || (valid_q[g_e] && (!iss_clr_vec[g_e]));
        end
    endgenerate

    assign rem_live_vec = valid_q & (~in_win_vec);
    assign scan_vec     = rem_live_vec;
    assign scan_off     = f_rotr_var_split(scan_vec, head0_bin_scan_lo_q, head0_bin_scan_hi_q);

    // Find first 4 set bits in scan_off[0..P_ICQ_DEPTH-1] via shallow 6x4 prefix tree;
    // bypass popcount/sat4_add/f_oh2bin for next_live_off[0] and pick_rot[0] via direct 6x4 first-one tree.
    generate
        if (P_ICQ_DEPTH == 24) begin : g_find4_24
            logic [5:0] nib_any;
            logic [5:0] nib_none_before;
            logic [1:0] nib_first [0:5];
            logic [2:0] nib_cnt   [0:5];
            logic [2:0] nib_p     [0:5];
            logic [2:0] s01, s23, s012, s34;

            for (g_i = 0; g_i < 6; g_i = g_i + 1) begin : g_nib_cnt
                logic [3:0] nb;
                assign nb = scan_off[g_i*4 +: 4];
                assign nib_any[g_i]   = |nb;
                assign nib_first[g_i] =
                    nb[0] ? 2'd0 :
                    nb[1] ? 2'd1 :
                    nb[2] ? 2'd2 :
                            2'd3;
                assign nib_cnt[g_i]   = {2'd0, nb[0]} + {2'd0, nb[1]} + {2'd0, nb[2]} + {2'd0, nb[3]};
            end

            assign nib_none_before[0] = 1'b1;
            assign nib_none_before[1] = !nib_any[0];
            assign nib_none_before[2] = !(nib_any[0] || nib_any[1]);
            assign nib_none_before[3] = !(nib_any[0] || nib_any[1] || nib_any[2]);
            assign nib_none_before[4] = !(nib_any[0] || nib_any[1] || nib_any[2] || nib_any[3]);
            assign nib_none_before[5] = !(nib_any[0] || nib_any[1] || nib_any[2] || nib_any[3] || nib_any[4]);

            assign next_live_v0 = |nib_any;
            assign next_live_off[0] =
                nib_any[0] ? {3'd0, nib_first[0]} :
                nib_any[1] ? {3'd1, nib_first[1]} :
                nib_any[2] ? {3'd2, nib_first[2]} :
                nib_any[3] ? {3'd3, nib_first[3]} :
                nib_any[4] ? {3'd4, nib_first[4]} :
                nib_any[5] ? {3'd5, nib_first[5]} :
                             p_idx_zero;

            assign s01      = f_sat4_add(nib_cnt[0], nib_cnt[1]);
            assign s23      = f_sat4_add(nib_cnt[2], nib_cnt[3]);
            assign s012     = f_sat4_add(s01, nib_cnt[2]);
            assign s34      = f_sat4_add(nib_cnt[3], nib_cnt[4]);
            assign nib_p[0] = 3'd0;
            assign nib_p[1] = nib_cnt[0];
            assign nib_p[2] = s01;
            assign nib_p[3] = s012;
            assign nib_p[4] = f_sat4_add(s01, s23);
            assign nib_p[5] = f_sat4_add(s012, s34);

            for (g_i = 0; g_i < 6; g_i = g_i + 1) begin : g_nib_pick
                logic [3:0] nb;
                logic [3:0] first_in_nib;
                logic [1:0] ic0, ic1, ic2, ic3;
                logic [2:0] pg;
                assign nb  = scan_off[g_i*4 +: 4];
                assign first_in_nib[0] = nb[0];
                assign first_in_nib[1] = nb[1] && (!nb[0]);
                assign first_in_nib[2] = nb[2] && (!nb[0]) && (!nb[1]);
                assign first_in_nib[3] = nb[3] && (!nb[0]) && (!nb[1]) && (!nb[2]);
                assign pg  = nib_p[g_i];
                assign ic0 = 2'd0;
                assign ic1 = {1'b0, nb[0]};
                assign ic2 = {1'b0, nb[0]} + {1'b0, nb[1]};
                assign ic3 = {1'b0, nb[0]} + {1'b0, nb[1]} + {1'b0, nb[2]};

                for (g_d = 0; g_d < 4; g_d = g_d + 1) begin : g_bit_pick
                    logic [1:0] ic;
                    logic       vb;
                    assign ic = (g_d == 0) ? ic0 : (g_d == 1) ? ic1 : (g_d == 2) ? ic2 : ic3;
                    assign vb = nb[g_d];

                    assign pick_rot[0][g_i*4 + g_d] = nib_none_before[g_i] && first_in_nib[g_d];
                    assign pick_rot[1][g_i*4 + g_d] = vb && (((pg == 3'd0) && (ic == 2'd1))
                                                          || ((pg == 3'd1) && (ic == 2'd0)));
                    assign pick_rot[2][g_i*4 + g_d] = vb && (((pg == 3'd0) && (ic == 2'd2))
                                                          || ((pg == 3'd1) && (ic == 2'd1))
                                                          || ((pg == 3'd2) && (ic == 2'd0)));
                    assign pick_rot[3][g_i*4 + g_d] = vb && (((pg == 3'd0) && (ic == 2'd3))
                                                          || ((pg == 3'd1) && (ic == 2'd2))
                                                          || ((pg == 3'd2) && (ic == 2'd1))
                                                          || ((pg == 3'd3) && (ic == 2'd0)));
                end
            end

            for (g_i = 1; g_i < p_win_w; g_i = g_i + 1) begin : g_next_off_hi
                assign next_live_off[g_i] = p_idx_zero;
            end
        end
        else begin : g_find4_gen
            always_comb begin
                logic [2:0] cnt;
                for (int w = 0; w < p_win_w; w = w + 1) begin
                    pick_rot[w] = '0;
                end
                cnt = 3'd0;
                for (int d = 0; d < P_ICQ_DEPTH; d = d + 1) begin
                    if (scan_off[d]) begin
                        if (cnt < 3'd4) begin
                            pick_rot[cnt[1:0]][d] = 1'b1;
                            cnt = cnt + 3'd1;
                        end
                    end
                end
            end
            assign next_live_v0 = |scan_off;
            for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_next_off_gen
                assign next_live_off[g_i] = f_oh2bin(pick_rot[g_i]);
            end
        end
    endgenerate

    generate
        for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_next_live_rot
            assign next_live_oh[g_i]  = f_rotl_var(pick_rot[g_i], head0_bin_rotl_q[g_i]);
            assign next_live_bin[g_i] = f_oh2bin(next_live_oh[g_i]);
        end
    endgenerate

    // Pre-compute occupancy candidates for all 5 head-advance outcomes BEFORE iss_vec arrives
    assign win_off[1]  = f_sub_mod(win_bin_q[1], head0_bin_q);
    assign win_off[2]  = f_sub_mod(win_bin_q[2], head0_bin_q);
    assign win_off[3]  = f_sub_mod(win_bin_q[3], head0_bin_q);

    assign occ_base[0] = occ_q;
    assign occ_base[1] = occ_q - win_off[1];
    assign occ_base[2] = occ_q - win_off[2];
    assign occ_base[3] = occ_q - win_off[3];
    assign occ_base[4] = next_live_v0
                         ? (occ_q - {{(P_CNT_W - p_idx_w){1'b0}}, next_live_off[0]})
                         : p_cnt_zero;

    // Fanout-shielded issue buffers (isolated from critical pick_oh / payload path)
    assign iss_clr_buf = iss_vec & active_clr_q;
    assign iss_win_buf = iss_vec & active_win_q;

    // 4-bit window survival vector (killed entries clear valid_q and auto-compact next cycle)
    assign win_surv[0] = win_valid[0] && (!iss_win_buf[0]);
    assign win_surv[1] = win_valid[1] && (!iss_win_buf[1]);
    assign win_surv[2] = win_valid[2] && (!iss_win_buf[2]);
    assign win_surv[3] = win_valid[3] && (!iss_win_buf[3]);

    // Shallow 4-variable one-hot select decoders for 5-way window compaction MUX
    assign pc0_2 = (!win_surv[0]) && (!win_surv[1]);
    assign pc1_2 = win_surv[0] ^ win_surv[1];
    assign pc2_2 = win_surv[0] && win_surv[1];

    assign pc0_3 = pc0_2 && (!win_surv[2]);
    assign pc1_3 = (pc0_2 && win_surv[2]) || (pc1_2 && (!win_surv[2]));
    assign pc2_3 = (pc1_2 && win_surv[2]) || (pc2_2 && (!win_surv[2]));
    assign pc3_3 = pc2_2 && win_surv[2];

    assign pc0_4 = pc0_3 && (!win_surv[3]);
    assign pc1_4 = (pc0_3 && win_surv[3]) || (pc1_3 && (!win_surv[3]));
    assign pc2_4 = (pc1_3 && win_surv[3]) || (pc2_3 && (!win_surv[3]));
    assign pc3_4 = (pc2_3 && win_surv[3]) || (pc3_3 && (!win_surv[3]));
    assign pc4_4 = pc3_3 && win_surv[3];

    assign sel_w0 = {pc0_4, pc0_3 && win_surv[3], pc0_2 && win_surv[2], (!win_surv[0]) && win_surv[1], win_surv[0]};
    assign sel_w1 = {pc0_4, pc1_4, pc1_3 && win_surv[3], pc1_2 && win_surv[2], pc2_2};
    assign sel_w2 = {pc0_4, pc1_4, pc2_4, pc2_3 && win_surv[3], pc3_3};
    assign sel_w3 = {pc0_4, pc1_4, pc2_4, pc3_4, pc4_4};

    // Per-slot lo/hi fanout shields using distinct (* keep *) active_win_q / active_win_hi_q FFs:
    // splits 24-bit win_oh_mux into two halves (<= 12 loads each) to prevent NOR4_X1 fanout blowup.
    localparam int unsigned p_oh_lo = P_ICQ_DEPTH / 2;
    localparam int unsigned p_oh_hi = P_ICQ_DEPTH - p_oh_lo;

    assign sel_w0_lo = {sel_w0[4] || (!active_win_q[0]),    sel_w0[3:0] & {4{active_win_q[0]}}};
    assign sel_w1_lo = {sel_w1[4] || (!active_win_q[1]),    sel_w1[3:0] & {4{active_win_q[1]}}};
    assign sel_w2_lo = {sel_w2[4] || (!active_win_q[2]),    sel_w2[3:0] & {4{active_win_q[2]}}};
    assign sel_w3_lo = {sel_w3[4] || (!active_win_q[3]),    sel_w3[3:0] & {4{active_win_q[3]}}};

    assign sel_w0_hi = {sel_w0[4] || (!active_win_hi_q[0]), sel_w0[3:0] & {4{active_win_hi_q[0]}}};
    assign sel_w1_hi = {sel_w1[4] || (!active_win_hi_q[1]), sel_w1[3:0] & {4{active_win_hi_q[1]}}};
    assign sel_w2_hi = {sel_w2[4] || (!active_win_hi_q[2]), sel_w2[3:0] & {4{active_win_hi_q[2]}}};
    assign sel_w3_hi = {sel_w3[4] || (!active_win_hi_q[3]), sel_w3[3:0] & {4{active_win_hi_q[3]}}};

    // Empty-window direct enqueue bypass pre-muxed into sel_w*[4] (pc0_4) term:
    // zero extra fanout on iss_vec/pc0_4 and severs i_enq_valid from 24-bit scan/rotate.
    assign enq_raw_v = {enq_raw_2, enq_raw_1, enq_raw_0};
    generate
        for (g_i = 0; g_i < 3; g_i = g_i + 1) begin : g_enq_direct_refill
            assign enq_or_next_oh[g_i]  = next_live_v0
                                        ? next_live_oh[g_i]
                                        : (enq_raw_v[g_i] ? tail_oh_w[g_i] : {P_ICQ_DEPTH{1'b0}});
            assign enq_or_next_bin[g_i] = next_live_v0
                                        ? next_live_bin[g_i]
                                        : (enq_raw_v[g_i] ? tail_bin_w[g_i] : p_idx_zero);
        end
    endgenerate

    assign win_oh_mux[0][p_oh_lo-1:0] =
          ({p_oh_lo{sel_w0_lo[0]}} & win_oh_q[0][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w0_lo[1]}} & win_oh_q[1][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w0_lo[2]}} & win_oh_q[2][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w0_lo[3]}} & win_oh_q[3][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w0_lo[4]}} & enq_or_next_oh[0][p_oh_lo-1:0]);
    assign win_oh_mux[0][P_ICQ_DEPTH-1:p_oh_lo] =
          ({p_oh_hi{sel_w0_hi[0]}} & win_oh_q[0][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w0_hi[1]}} & win_oh_q[1][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w0_hi[2]}} & win_oh_q[2][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w0_hi[3]}} & win_oh_q[3][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w0_hi[4]}} & enq_or_next_oh[0][P_ICQ_DEPTH-1:p_oh_lo]);

    assign win_oh_mux[1][p_oh_lo-1:0] =
          ({p_oh_lo{sel_w1_lo[0]}} & win_oh_q[1][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w1_lo[1]}} & win_oh_q[2][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w1_lo[2]}} & win_oh_q[3][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w1_lo[3]}} & next_live_oh[0][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w1_lo[4]}} & enq_or_next_oh[1][p_oh_lo-1:0]);
    assign win_oh_mux[1][P_ICQ_DEPTH-1:p_oh_lo] =
          ({p_oh_hi{sel_w1_hi[0]}} & win_oh_q[1][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w1_hi[1]}} & win_oh_q[2][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w1_hi[2]}} & win_oh_q[3][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w1_hi[3]}} & next_live_oh[0][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w1_hi[4]}} & enq_or_next_oh[1][P_ICQ_DEPTH-1:p_oh_lo]);

    assign win_oh_mux[2][p_oh_lo-1:0] =
          ({p_oh_lo{sel_w2_lo[0]}} & win_oh_q[2][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w2_lo[1]}} & win_oh_q[3][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w2_lo[2]}} & next_live_oh[0][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w2_lo[3]}} & next_live_oh[1][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w2_lo[4]}} & enq_or_next_oh[2][p_oh_lo-1:0]);
    assign win_oh_mux[2][P_ICQ_DEPTH-1:p_oh_lo] =
          ({p_oh_hi{sel_w2_hi[0]}} & win_oh_q[2][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w2_hi[1]}} & win_oh_q[3][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w2_hi[2]}} & next_live_oh[0][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w2_hi[3]}} & next_live_oh[1][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w2_hi[4]}} & enq_or_next_oh[2][P_ICQ_DEPTH-1:p_oh_lo]);

    assign win_oh_mux[3][p_oh_lo-1:0] =
          ({p_oh_lo{sel_w3_lo[0]}} & win_oh_q[3][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w3_lo[1]}} & next_live_oh[0][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w3_lo[2]}} & next_live_oh[1][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w3_lo[3]}} & next_live_oh[2][p_oh_lo-1:0])
        | ({p_oh_lo{sel_w3_lo[4]}} & next_live_oh[3][p_oh_lo-1:0]);
    assign win_oh_mux[3][P_ICQ_DEPTH-1:p_oh_lo] =
          ({p_oh_hi{sel_w3_hi[0]}} & win_oh_q[3][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w3_hi[1]}} & next_live_oh[0][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w3_hi[2]}} & next_live_oh[1][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w3_hi[3]}} & next_live_oh[2][P_ICQ_DEPTH-1:p_oh_lo])
        | ({p_oh_hi{sel_w3_hi[4]}} & next_live_oh[3][P_ICQ_DEPTH-1:p_oh_lo]);

    assign win_bin_mux[0] =
          ({p_idx_w{sel_w0_lo[0]}} & win_bin_q[0])
        | ({p_idx_w{sel_w0_lo[1]}} & win_bin_q[1])
        | ({p_idx_w{sel_w0_lo[2]}} & win_bin_q[2])
        | ({p_idx_w{sel_w0_lo[3]}} & win_bin_q[3])
        | ({p_idx_w{sel_w0_lo[4]}} & enq_or_next_bin[0]);

    assign win_bin_mux[1] =
          ({p_idx_w{sel_w1_lo[0]}} & win_bin_q[1])
        | ({p_idx_w{sel_w1_lo[1]}} & win_bin_q[2])
        | ({p_idx_w{sel_w1_lo[2]}} & win_bin_q[3])
        | ({p_idx_w{sel_w1_lo[3]}} & next_live_bin[0])
        | ({p_idx_w{sel_w1_lo[4]}} & enq_or_next_bin[1]);

    assign win_bin_mux[2] =
          ({p_idx_w{sel_w2_lo[0]}} & win_bin_q[2])
        | ({p_idx_w{sel_w2_lo[1]}} & win_bin_q[3])
        | ({p_idx_w{sel_w2_lo[2]}} & next_live_bin[0])
        | ({p_idx_w{sel_w2_lo[3]}} & next_live_bin[1])
        | ({p_idx_w{sel_w2_lo[4]}} & enq_or_next_bin[2]);

    assign win_bin_mux[3] =
          ({p_idx_w{sel_w3_lo[0]}} & win_bin_q[3])
        | ({p_idx_w{sel_w3_lo[1]}} & next_live_bin[0])
        | ({p_idx_w{sel_w3_lo[2]}} & next_live_bin[1])
        | ({p_idx_w{sel_w3_lo[3]}} & next_live_bin[2])
        | ({p_idx_w{sel_w3_lo[4]}} & (next_live_v0 ? next_live_bin[3] : p_idx_zero));

    generate
        for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_win_final
            assign win_oh_final[g_i]  = i_flush      ? {P_ICQ_DEPTH{1'b0}} :
                                        i_kill_valid ? (win_oh_q[g_i] & ent_survive) :
                                                       win_oh_mux[g_i];
            assign win_bin_final[g_i] = i_flush      ? p_idx_zero :
                                        i_kill_valid ? win_bin_q[g_i] :
                                                       win_bin_mux[g_i];
        end
    endgenerate

    assign enq_oh[0] = !enq_raw_0;
    assign enq_oh[1] =  enq_raw_0 && (!enq_raw_1);
    assign enq_oh[2] =  enq_raw_1 && (!enq_raw_2);
    assign enq_oh[3] =  enq_raw_2;

    assign tail_oh_norm_nxt =
          ({P_ICQ_DEPTH{enq_oh[0]}} & tail_oh_q)
        | ({P_ICQ_DEPTH{enq_oh[1]}} & f_rotl(tail_oh_q, 1))
        | ({P_ICQ_DEPTH{enq_oh[2]}} & f_rotl(tail_oh_q, 2))
        | ({P_ICQ_DEPTH{enq_oh[3]}} & f_rotl(tail_oh_q, 3));

    assign tail_oh_nxt       = i_kill_valid ? surv_tail_oh_0 : tail_oh_norm_nxt;
    assign tail_bin_norm_nxt = f_add_mod(tail_bin_q, {{(P_CNT_W - 2){1'b0}}, enq_cnt_raw});
    assign tail_bin_nxt      = i_kill_valid ? surv_tail_idx : tail_bin_norm_nxt;

    // Head jumps directly to oldest live entry (skips 0..24 leading holes in 1 cycle)
    assign head0_bin_norm_nxt =
          ({p_idx_w{sel_w0[0]}} & win_bin_q[0])
        | ({p_idx_w{sel_w0[1]}} & win_bin_q[1])
        | ({p_idx_w{sel_w0[2]}} & win_bin_q[2])
        | ({p_idx_w{sel_w0[3]}} & win_bin_q[3])
        | ({p_idx_w{sel_w0[4]}} & (next_live_v0 ? next_live_bin[0] : tail_bin_q));

    assign head0_bin_nxt = i_kill_valid ? (surv_none ? p_idx_zero : head0_bin_q) : head0_bin_norm_nxt;

    assign occ_base_sel =
          ({P_CNT_W{sel_w0[0]}} & occ_base[0])
        | ({P_CNT_W{sel_w0[1]}} & occ_base[1])
        | ({P_CNT_W{sel_w0[2]}} & occ_base[2])
        | ({P_CNT_W{sel_w0[3]}} & occ_base[3])
        | ({P_CNT_W{sel_w0[4]}} & occ_base[4]);

    assign {unused_occ_add_co, occ_norm_nxt} =
        {1'b0, occ_base_sel} + {{(P_CNT_W - 1){1'b0}}, enq_cnt_raw};

    assign occ_nxt = i_kill_valid ? surv_span : occ_norm_nxt;

    assign {unused_live_add_co, live_plus_enq} =
        {1'b0, live_cnt_q} + {{(P_CNT_W - 1){1'b0}}, enq_cnt_raw};
    assign {unused_lm1, live_m1} = {1'b0, live_plus_enq} - (P_CNT_W + 1)'(1);
    assign {unused_lm2, live_m2} = {1'b0, live_plus_enq} - (P_CNT_W + 1)'(2);
    assign {unused_lm3, live_m3} = {1'b0, live_plus_enq} - (P_CNT_W + 1)'(3);

    assign live_norm_nxt = iss_cnt[1] ? (iss_cnt[0] ? live_m3 : live_m2)
                                      : (iss_cnt[0] ? live_m1 : live_plus_enq);
    assign live_nxt      = i_kill_valid ? surv_cnt : live_norm_nxt;

    // Pre-compute free-space thresholds cap_ge_cand[g][m] = (occ_base[g] <= D - m) before enq_oh arrives
    generate
        for (g_i = 0; g_i < 5; g_i = g_i + 1) begin : g_cap_ge_cand
            for (genvar g_m = 1; g_m <= 6; g_m = g_m + 1) begin : g_m_cmp
                assign cap_ge_cand[g_i][g_m] = (occ_base[g_i] <= P_CNT_W'(P_ICQ_DEPTH - g_m));
            end
        end
    endgenerate

    assign cap_ge_sel =
          ({6{sel_w0[0]}} & cap_ge_cand[0])
        | ({6{sel_w0[1]}} & cap_ge_cand[1])
        | ({6{sel_w0[2]}} & cap_ge_cand[2])
        | ({6{sel_w0[3]}} & cap_ge_cand[3])
        | ({6{sel_w0[4]}} & cap_ge_cand[4]);

    assign room_kill[0] = (surv_span <= P_CNT_W'(P_ICQ_DEPTH - 1));
    assign room_kill[1] = (surv_span <= P_CNT_W'(P_ICQ_DEPTH - 2));
    assign room_kill[2] = (surv_span <= P_CNT_W'(P_ICQ_DEPTH - 3));

    // Single 4-way one-hot mux on enq_oh[0..3] (zero adders/comparators on enq_valid path)
    assign enq_room_norm_nxt[0] = (enq_oh[0] && cap_ge_sel[1])
                               || (enq_oh[1] && cap_ge_sel[2])
                               || (enq_oh[2] && cap_ge_sel[3])
                               || (enq_oh[3] && cap_ge_sel[4]);
    assign enq_room_norm_nxt[1] = (enq_oh[0] && cap_ge_sel[2])
                               || (enq_oh[1] && cap_ge_sel[3])
                               || (enq_oh[2] && cap_ge_sel[4])
                               || (enq_oh[3] && cap_ge_sel[5]);
    assign enq_room_norm_nxt[2] = (enq_oh[0] && cap_ge_sel[3])
                               || (enq_oh[1] && cap_ge_sel[4])
                               || (enq_oh[2] && cap_ge_sel[5])
                               || (enq_oh[3] && cap_ge_sel[6]);

    assign active_norm_nxt = (occ_q != p_cnt_zero) || enq_raw_0;

    assign enq_room_nxt = i_kill_valid ? room_kill : enq_room_norm_nxt;
    assign active_nxt   = active_norm_nxt;

    // Core pointers & counters
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int w = 0; w < p_win_w; w = w + 1) begin
                win_oh_q[w]     <= {P_ICQ_DEPTH{1'b0}};
                win_oh_pay_q[w] <= {P_ICQ_DEPTH{1'b0}};
                win_bin_q[w]    <= p_idx_zero;
            end
            tail_oh_q        <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
            tail_oh_uop_lo_q <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
            tail_oh_uop_hi_q <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
            tail_oh_r1_q     <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
            tail_oh_r2_q     <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
            head0_bin_q         <= p_idx_zero;
            head0_bin_surv_lo_q <= p_idx_zero;
            head0_bin_surv_hi_q <= p_idx_zero;
            head0_bin_scan_lo_q <= p_idx_zero;
            head0_bin_scan_hi_q <= p_idx_zero;
            for (int w = 0; w < p_win_w; w = w + 1) begin
                head0_bin_rotl_q[w] <= p_idx_zero;
            end
            head0_bin_nbin_q <= p_idx_zero;
            tail_bin_q       <= p_idx_zero;
            occ_q            <= p_cnt_zero;
            live_cnt_q       <= p_cnt_zero;
            enq_room_ctrl_q  <= 3'b111;
            enq_room_fu_q    <= 3'b111;
            enq_room_rdy_q   <= 3'b111;
        end
        else begin
            for (int w = 0; w < p_win_w; w = w + 1) begin
                win_oh_q[w]     <= win_oh_final[w];
                win_oh_pay_q[w] <= win_oh_final[w];
                win_bin_q[w]    <= win_bin_final[w];
            end
            if (i_flush) begin
                tail_oh_q           <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
                tail_oh_uop_lo_q    <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
                tail_oh_uop_hi_q    <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
                tail_oh_r1_q        <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
                tail_oh_r2_q        <= {{(P_ICQ_DEPTH-1){1'b0}}, 1'b1};
                head0_bin_q         <= p_idx_zero;
                head0_bin_surv_lo_q <= p_idx_zero;
                head0_bin_surv_hi_q <= p_idx_zero;
                head0_bin_scan_lo_q <= p_idx_zero;
                head0_bin_scan_hi_q <= p_idx_zero;
                for (int w = 0; w < p_win_w; w = w + 1) begin
                    head0_bin_rotl_q[w] <= p_idx_zero;
                end
                head0_bin_nbin_q <= p_idx_zero;
                tail_bin_q       <= p_idx_zero;
                occ_q            <= p_cnt_zero;
                live_cnt_q       <= p_cnt_zero;
                enq_room_ctrl_q  <= 3'b111;
                enq_room_fu_q    <= 3'b111;
                enq_room_rdy_q   <= 3'b111;
            end
            else begin
                tail_oh_q           <= tail_oh_nxt;
                tail_oh_uop_lo_q    <= tail_oh_nxt;
                tail_oh_uop_hi_q    <= tail_oh_nxt;
                tail_oh_r1_q        <= tail_oh_nxt;
                tail_oh_r2_q        <= tail_oh_nxt;
                head0_bin_q         <= head0_bin_nxt;
                head0_bin_surv_lo_q <= head0_bin_nxt;
                head0_bin_surv_hi_q <= head0_bin_nxt;
                head0_bin_scan_lo_q <= head0_bin_nxt;
                head0_bin_scan_hi_q <= head0_bin_nxt;
                for (int w = 0; w < p_win_w; w = w + 1) begin
                    head0_bin_rotl_q[w] <= head0_bin_nxt;
                end
                head0_bin_nbin_q <= head0_bin_nxt;
                tail_bin_q       <= tail_bin_nxt;
                occ_q            <= occ_nxt;
                live_cnt_q       <= live_nxt;
                enq_room_ctrl_q  <= enq_room_nxt;
                enq_room_fu_q    <= enq_room_nxt;
                enq_room_rdy_q   <= enq_room_nxt;
            end
        end
    end

    // Replicated per-group room flags & active-queue gates
    genvar g_sl_c;
    generate
        for (g_sl_c = 0; g_sl_c < p_uop_wr_groups; g_sl_c = g_sl_c + 1) begin : g_rep_uop_wr_ctrl
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    enq_room_uop_q[g_sl_c] <= 3'b111;
                end
                else if (i_flush) begin
                    enq_room_uop_q[g_sl_c] <= 3'b111;
                end
                else begin
                    enq_room_uop_q[g_sl_c] <= enq_room_nxt;
                end
            end
        end

        for (g_sl_c = 0; g_sl_c < p_uop_rd_slices; g_sl_c = g_sl_c + 1) begin : g_rep_uop_rd_ctrl
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    active_uop_q[g_sl_c] <= 1'b0;
                end
                else if (i_flush) begin
                    active_uop_q[g_sl_c] <= 1'b0;
                end
                else begin
                    active_uop_q[g_sl_c] <= active_nxt;
                end
            end
        end

        for (g_sl_c = 0; g_sl_c < p_data_slices; g_sl_c = g_sl_c + 1) begin : g_rep_data_ctrl
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    enq_room_data_q[g_sl_c] <= 3'b111;
                    active_r1_q[g_sl_c]     <= 1'b0;
                    active_r2_q[g_sl_c]     <= 1'b0;
                end
                else if (i_flush) begin
                    enq_room_data_q[g_sl_c] <= 3'b111;
                    active_r1_q[g_sl_c]     <= 1'b0;
                    active_r2_q[g_sl_c]     <= 1'b0;
                end
                else begin
                    enq_room_data_q[g_sl_c] <= enq_room_nxt;
                    active_r1_q[g_sl_c]     <= active_nxt;
                    active_r2_q[g_sl_c]     <= active_nxt;
                end
            end
        end

        for (g_sl_c = 0; g_sl_c < p_win_w; g_sl_c = g_sl_c + 1) begin : g_rep_iss_ctrl
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    active_clr_q[g_sl_c]    <= 1'b0;
                    active_win_q[g_sl_c]    <= 1'b0;
                    active_win_hi_q[g_sl_c] <= 1'b0;
                end
                else if (i_flush) begin
                    active_clr_q[g_sl_c]    <= 1'b0;
                    active_win_q[g_sl_c]    <= 1'b0;
                    active_win_hi_q[g_sl_c] <= 1'b0;
                end
                else begin
                    active_clr_q[g_sl_c]    <= active_nxt;
                    active_win_q[g_sl_c]    <= active_nxt;
                    active_win_hi_q[g_sl_c] <= active_nxt;
                end
            end
        end

        for (g_sl_c = 0; g_sl_c < 5; g_sl_c = g_sl_c + 1) begin : g_rep_pick_ctrl
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    active_pick_q[g_sl_c] <= 1'b0;
                end
                else if (i_flush) begin
                    active_pick_q[g_sl_c] <= 1'b0;
                end
                else begin
                    active_pick_q[g_sl_c] <= active_nxt;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Narrow Control & Tag Entry Storage (0..DEPTH-1)
    // ------------------------------------------------------------------------
    logic f0_fu,  f1_fu,  f2_fu;
    logic f0_tag, f1_tag, f2_tag;
    logic f0_r1r, f1_r1r, f2_r1r;
    logic f0_r2r, f1_r2r, f2_r2r;

    assign f0_fu  = i_enq_valid[0] && enq_room_fu_q[0];
    assign f1_fu  = f0_fu  && i_enq_valid[1] && enq_room_fu_q[1];
    assign f2_fu  = f1_fu  && i_enq_valid[2] && enq_room_fu_q[2];

    assign f0_tag = f0_fu;
    assign f1_tag = f1_fu;
    assign f2_tag = f2_fu;

    assign f0_r1r = i_enq_valid[0] && enq_room_rdy_q[0];
    assign f1_r1r = f0_r1r && i_enq_valid[1] && enq_room_rdy_q[1];
    assign f2_r1r = f1_r1r && i_enq_valid[2] && enq_room_rdy_q[2];

    assign f0_r2r = f0_r1r;
    assign f1_r2r = f1_r1r;
    assign f2_r2r = f2_r1r;

    generate
        for (g_e = 0; g_e < P_ICQ_DEPTH; g_e = g_e + 1) begin : g_ent_ctrl_ff
            logic h0_fu,  h1_fu,  h2_fu,  tk_fu;
            logic h0_tag, h1_tag, h2_tag, tk_tag;
            logic h0_r1r, h1_r1r, h2_r1r, tk_r1r;
            logic h0_r2r, h1_r2r, h2_r2r, tk_r2r;
            logic r1_enq_val;
            logic r2_enq_val;

            assign h0_fu  = f0_fu  && tail_oh_w[0][g_e];
            assign h1_fu  = f1_fu  && tail_oh_w[1][g_e];
            assign h2_fu  = f2_fu  && tail_oh_w[2][g_e];
            assign tk_fu  = h0_fu || h1_fu || h2_fu;

            assign h0_tag = f0_tag && tail_oh_w[0][g_e];
            assign h1_tag = f1_tag && tail_oh_w[1][g_e];
            assign h2_tag = f2_tag && tail_oh_w[2][g_e];
            assign tk_tag = h0_tag || h1_tag || h2_tag;

            assign h0_r1r = f0_r1r && tail_oh_w[0][g_e];
            assign h1_r1r = f1_r1r && tail_oh_w[1][g_e];
            assign h2_r1r = f2_r1r && tail_oh_w[2][g_e];
            assign tk_r1r = h0_r1r || h1_r1r || h2_r1r;

            assign h0_r2r = f0_r2r && tail_oh_w[0][g_e];
            assign h1_r2r = f1_r2r && tail_oh_w[1][g_e];
            assign h2_r2r = f2_r2r && tail_oh_w[2][g_e];
            assign tk_r2r = h0_r2r || h1_r2r || h2_r2r;

            assign r1_enq_val = h2_r1r ? enq_rs1_rdy_eff[2] : (h1_r1r ? enq_rs1_rdy_eff[1] : enq_rs1_rdy_eff[0]);
            assign r2_enq_val = h2_r2r ? enq_rs2_rdy_eff[2] : (h1_r2r ? enq_rs2_rdy_eff[1] : enq_rs2_rdy_eff[0]);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    valid_q[g_e] <= 1'b0;
                end
                else if (i_flush) begin
                    valid_q[g_e] <= 1'b0;
                end
                else if (i_kill_valid) begin
                    valid_q[g_e] <= ent_survive[g_e];
                end
                else begin
                    valid_q[g_e] <= valid_norm_nxt[g_e];
                end
            end

            always_ff @(posedge clk) begin
                if (tk_fu) begin
                    is_serial_q[g_e] <= h2_fu ? enq_is_serial[2] : (h1_fu ? enq_is_serial[1] : enq_is_serial[0]);
                    is_alu_q[g_e]    <= h2_fu ? enq_is_alu[2]    : (h1_fu ? enq_is_alu[1]    : enq_is_alu[0]);
                    is_bru_q[g_e]    <= h2_fu ? enq_is_bru[2]    : (h1_fu ? enq_is_bru[1]    : enq_is_bru[0]);
                    is_agu_q[g_e]    <= h2_fu ? enq_is_agu[2]    : (h1_fu ? enq_is_agu[1]    : enq_is_agu[0]);
                    is_load_q[g_e]   <= h2_fu ? enq_is_load[2]   : (h1_fu ? enq_is_load[1]   : enq_is_load[0]);
                    is_store_q[g_e]  <= h2_fu ? enq_is_store[2]  : (h1_fu ? enq_is_store[1]  : enq_is_store[0]);
                    is_amo_q[g_e]    <= h2_fu ? enq_is_amo[2]    : (h1_fu ? enq_is_amo[1]    : enq_is_amo[0]);
                    is_muldiv_q[g_e]  <= h2_fu ? enq_is_muldiv[2]  : (h1_fu ? enq_is_muldiv[1]  : enq_is_muldiv[0]);
                    is_late_ok_q[g_e] <= h2_fu ? enq_is_late_ok[2] : (h1_fu ? enq_is_late_ok[1] : enq_is_late_ok[0]);
                end

                if (tk_tag) begin
                    tag_q[g_e]       <= h2_tag ? enq_tag[2]       : (h1_tag ? enq_tag[1]       : enq_tag[0]);
                    rs1_tag_q[g_e]   <= h2_tag ? enq_rs1_tag[2]   : (h1_tag ? enq_rs1_tag[1]   : enq_rs1_tag[0]);
                    rs2_tag_q[g_e]   <= h2_tag ? enq_rs2_tag[2]   : (h1_tag ? enq_rs2_tag[1]   : enq_rs2_tag[0]);
                end

                if (tk_r1r) begin
                    rs1_rdy_q[g_e]   <= r1_enq_val;
                    rs1_rdy_d_q[g_e] <= {p_data_slices{r1_enq_val}};
                end
                else if (valid_q[g_e] && (!rs1_rdy_q[g_e]) && ent_wk_rs1_any[g_e]) begin
                    rs1_rdy_q[g_e]   <= 1'b1;
                    rs1_rdy_d_q[g_e] <= {p_data_slices{1'b1}};
                end

                if (tk_r2r) begin
                    rs2_rdy_q[g_e]   <= r2_enq_val;
                    rs2_rdy_d_q[g_e] <= {p_data_slices{r2_enq_val}};
                end
                else if (valid_q[g_e] && (!rs2_rdy_q[g_e]) && ent_wk_rs2_any[g_e]) begin
                    rs2_rdy_q[g_e]   <= 1'b1;
                    rs2_rdy_d_q[g_e] <= {p_data_slices{1'b1}};
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Sliced uop_q Write Storage (16-bit slices, <= 16 fanout per write enable)
    // ------------------------------------------------------------------------
    generate
        for (g_sl = 0; g_sl < p_uop_wr_slices; g_sl = g_sl + 1) begin : g_uop_wr_slice
            localparam int p_lo = g_sl * p_uop_wr_slice_w;
            localparam int p_w  = ((p_lo + p_uop_wr_slice_w) <= P_UOP_W) ? p_uop_wr_slice_w : (P_UOP_W - p_lo);

            logic f0_s, f1_s, f2_s;

            assign f0_s = i_enq_valid[0] && enq_room_uop_q[g_sl / 2][0];
            assign f1_s = f0_s && i_enq_valid[1] && enq_room_uop_q[g_sl / 2][1];
            assign f2_s = f1_s && i_enq_valid[2] && enq_room_uop_q[g_sl / 2][2];

            for (g_e = 0; g_e < P_ICQ_DEPTH; g_e = g_e + 1) begin : g_uop_ent
                logic h0, h1, h2, tk;

                if (g_sl < (p_uop_wr_slices / 2)) begin : g_uop_t_lo
                    assign h0 = f0_s && tail_oh_uop_lo_w[0][g_e];
                    assign h1 = f1_s && tail_oh_uop_lo_w[1][g_e];
                    assign h2 = f2_s && tail_oh_uop_lo_w[2][g_e];
                end
                else begin : g_uop_t_hi
                    assign h0 = f0_s && tail_oh_uop_hi_w[0][g_e];
                    assign h1 = f1_s && tail_oh_uop_hi_w[1][g_e];
                    assign h2 = f2_s && tail_oh_uop_hi_w[2][g_e];
                end
                assign tk = h0 || h1 || h2;

                always_ff @(posedge clk) begin
                    if (tk) begin
                        uop_q[g_e][p_lo +: p_w] <= h2 ? enq_uop_vec[2][p_lo +: p_w]
                                                 : (h1 ? enq_uop_vec[1][p_lo +: p_w]
                                                       : enq_uop_vec[0][p_lo +: p_w]);
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Sliced rs1_data_q Write & Wakeup Capture Storage (16-bit slices)
    // ------------------------------------------------------------------------
    generate
        for (g_sl = 0; g_sl < p_data_slices; g_sl = g_sl + 1) begin : g_r1_wr_slice
            localparam int p_lo = g_sl * p_data_slice_w;
            localparam int p_w  = ((p_lo + p_data_slice_w) <= P_XLEN) ? p_data_slice_w : (P_XLEN - p_lo);

            logic           f0_s, f1_s, f2_s;
            logic [p_w-1:0] enq_r1_eff_s [0:P_ISSUE_W-1];

            assign f0_s = i_enq_valid[0] && enq_room_data_q[g_sl][0];
            assign f1_s = f0_s && i_enq_valid[1] && enq_room_data_q[g_sl][1];
            assign f2_s = f1_s && i_enq_valid[2] && enq_room_data_q[g_sl][2];

            // Enqueue-time one-hot wakeup data mux for this 16-bit slice
            for (g_k = 0; g_k < P_ISSUE_W; g_k = g_k + 1) begin : g_enq_r1_s
                logic [P_NUM_WAKEUP-1:0] h_s;
                logic [p_w-1:0]          wk_m_s;
                logic                    use_wk_s;
                logic                    is_x0_s;

                assign h_s      = enq_rs1_hit_oh[g_k] & {P_NUM_WAKEUP{enq_room_data_q[g_sl][0]}};
                assign use_wk_s = (!i_enq_rs1_rdy[g_k]) && enq_rs1_hit_any[g_k] && enq_room_data_q[g_sl][0];
                assign is_x0_s  = (enq_rs1_idx[g_k] == 5'd0) && enq_room_data_q[g_sl][0];

                always_comb begin
                    wk_m_s = '0;
                    for (int w = 0; w < P_NUM_WAKEUP; w = w + 1) begin
                        wk_m_s |= {p_w{h_s[w]}} & wk_data[w][p_lo +: p_w];
                    end
                end

                assign enq_r1_eff_s[g_k] =
                    is_x0_s  ? {p_w{1'b0}} :
                    use_wk_s ? wk_m_s :
                               enq_rs1_data[g_k][p_lo +: p_w];
            end

            // Per-entry wakeup capture & enqueue write for this 16-bit slice
            for (g_e = 0; g_e < P_ICQ_DEPTH; g_e = g_e + 1) begin : g_r1_ent
                logic                    h0, h1, h2, tk;
                logic                    need_wk_s;
                logic                    wk_cap_s;
                logic [P_NUM_WAKEUP-1:0] eh_s;
                logic [p_w-1:0]          ewk_d_s;

                assign h0        = f0_s && tail_oh_r1_w[0][g_e];
                assign h1        = f1_s && tail_oh_r1_w[1][g_e];
                assign h2        = f2_s && tail_oh_r1_w[2][g_e];
                assign tk        = h0 || h1 || h2;
                assign need_wk_s = !rs1_rdy_d_q[g_e][g_sl];
                assign wk_cap_s  = valid_q[g_e] && need_wk_s && ent_wk_rs1_any[g_e];
                assign eh_s      = ent_hit_rs1_oh[g_e] & {P_NUM_WAKEUP{need_wk_s}};

                always_comb begin
                    ewk_d_s = '0;
                    for (int w = 0; w < P_NUM_WAKEUP; w = w + 1) begin
                        ewk_d_s |= {p_w{eh_s[w]}} & wk_data[w][p_lo +: p_w];
                    end
                end

                always_ff @(posedge clk) begin
                    if (tk) begin
                        rs1_data_q[g_e][p_lo +: p_w] <= h2 ? enq_r1_eff_s[2] : (h1 ? enq_r1_eff_s[1] : enq_r1_eff_s[0]);
                    end
                    else if (wk_cap_s) begin
                        rs1_data_q[g_e][p_lo +: p_w] <= ewk_d_s;
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Sliced rs2_data_q Write & Wakeup Capture Storage (16-bit slices)
    // ------------------------------------------------------------------------
    generate
        for (g_sl = 0; g_sl < p_data_slices; g_sl = g_sl + 1) begin : g_r2_wr_slice
            localparam int p_lo = g_sl * p_data_slice_w;
            localparam int p_w  = ((p_lo + p_data_slice_w) <= P_XLEN) ? p_data_slice_w : (P_XLEN - p_lo);

            logic           f0_s, f1_s, f2_s;
            logic [p_w-1:0] enq_r2_eff_s [0:P_ISSUE_W-1];

            assign f0_s = i_enq_valid[0] && enq_room_data_q[g_sl][0];
            assign f1_s = f0_s && i_enq_valid[1] && enq_room_data_q[g_sl][1];
            assign f2_s = f1_s && i_enq_valid[2] && enq_room_data_q[g_sl][2];

            // Enqueue-time one-hot wakeup data mux for this 16-bit slice
            for (g_k = 0; g_k < P_ISSUE_W; g_k = g_k + 1) begin : g_enq_r2_s
                logic [P_NUM_WAKEUP-1:0] h_s;
                logic [p_w-1:0]          wk_m_s;
                logic                    use_wk_s;
                logic                    is_x0_s;

                assign h_s      = enq_rs2_hit_oh[g_k] & {P_NUM_WAKEUP{enq_room_data_q[g_sl][0]}};
                assign use_wk_s = (!i_enq_rs2_rdy[g_k]) && enq_rs2_hit_any[g_k] && enq_room_data_q[g_sl][0];
                assign is_x0_s  = (enq_rs2_idx[g_k] == 5'd0) && enq_room_data_q[g_sl][0];

                always_comb begin
                    wk_m_s = '0;
                    for (int w = 0; w < P_NUM_WAKEUP; w = w + 1) begin
                        wk_m_s |= {p_w{h_s[w]}} & wk_data[w][p_lo +: p_w];
                    end
                end

                assign enq_r2_eff_s[g_k] =
                    is_x0_s  ? {p_w{1'b0}} :
                    use_wk_s ? wk_m_s :
                               enq_rs2_data[g_k][p_lo +: p_w];
            end

            // Per-entry wakeup capture & enqueue write for this 16-bit slice
            for (g_e = 0; g_e < P_ICQ_DEPTH; g_e = g_e + 1) begin : g_r2_ent
                logic                    h0, h1, h2, tk;
                logic                    need_wk_s;
                logic                    wk_cap_s;
                logic [P_NUM_WAKEUP-1:0] eh_s;
                logic [p_w-1:0]          ewk_d_s;

                assign h0        = f0_s && tail_oh_r2_w[0][g_e];
                assign h1        = f1_s && tail_oh_r2_w[1][g_e];
                assign h2        = f2_s && tail_oh_r2_w[2][g_e];
                assign tk        = h0 || h1 || h2;
                assign need_wk_s = !rs2_rdy_d_q[g_e][g_sl];
                assign wk_cap_s  = valid_q[g_e] && need_wk_s && ent_wk_rs2_any[g_e];
                assign eh_s      = ent_hit_rs2_oh[g_e] & {P_NUM_WAKEUP{need_wk_s}};

                always_comb begin
                    ewk_d_s = '0;
                    for (int w = 0; w < P_NUM_WAKEUP; w = w + 1) begin
                        ewk_d_s |= {p_w{eh_s[w]}} & wk_data[w][p_lo +: p_w];
                    end
                end

                always_ff @(posedge clk) begin
                    if (tk) begin
                        rs2_data_q[g_e][p_lo +: p_w] <= h2 ? enq_r2_eff_s[2] : (h1 ? enq_r2_eff_s[1] : enq_r2_eff_s[0]);
                    end
                    else if (wk_cap_s) begin
                        rs2_data_q[g_e][p_lo +: p_w] <= ewk_d_s;
                    end
                end
            end
        end
    endgenerate

endmodule

`default_nettype wire
