`default_nettype none

// ============================================================================
// Module: p8_commit_wb
// Description: Lightweight In-Order Commit Ring / Mini-ROB and Completion
//              Writeback Handler for the 8-stage A520 core.
//              - 3-wide allocation from ID with P_TAG_W-bit commit_id assignment.
//              - 5 completion inputs (2 ALU + 2 MEM + 1 MUL/DIV/CSR).
//              - Up to 3-wide in-order retirement, precise CLINT-compatible
//                trap generation, Store Buffer commit/abort, and branch
//                mispredict partial rollback.
//              - ASIC timing-optimized with (* keep *) replicated pointer/one-hot
//                registers, decoupled datapath writes, comparator-only age check,
//                and balanced binary-tree surviving producer recovery.
// ============================================================================
module p8_commit_wb #(
    parameter int P_ROB_DEPTH = 12,
    parameter int P_XLEN      = p8_pkg::p_xlen,
    parameter int P_TAG_W     = 4,
    parameter int P_CAUSE_W   = 4
) (
    input  wire logic                  clk,
    input  wire logic                  rst_n,

    // ------------------------------------------------------------------------
    // 3-Wide Allocation Interface (from ID)
    // ------------------------------------------------------------------------
    input  wire logic                  i_alloc0_valid,
    input  wire logic [P_XLEN-1:0]     i_alloc0_pc,
    input  wire logic                  i_alloc0_is_rvc,
    input  wire logic [4:0]            i_alloc0_rd,
    input  wire logic                  i_alloc0_rd_we,
    input  wire logic                  i_alloc0_is_store,
    input  wire logic                  i_alloc0_is_serial,
    input  wire logic                  i_alloc0_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]  i_alloc0_exc_cause,
    input  wire logic [P_XLEN-1:0]     i_alloc0_tval,

    input  wire logic                  i_alloc1_valid,
    input  wire logic [P_XLEN-1:0]     i_alloc1_pc,
    input  wire logic                  i_alloc1_is_rvc,
    input  wire logic [4:0]            i_alloc1_rd,
    input  wire logic                  i_alloc1_rd_we,
    input  wire logic                  i_alloc1_is_store,
    input  wire logic                  i_alloc1_is_serial,
    input  wire logic                  i_alloc1_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]  i_alloc1_exc_cause,
    input  wire logic [P_XLEN-1:0]     i_alloc1_tval,

    input  wire logic                  i_alloc2_valid,
    input  wire logic [P_XLEN-1:0]     i_alloc2_pc,
    input  wire logic                  i_alloc2_is_rvc,
    input  wire logic [4:0]            i_alloc2_rd,
    input  wire logic                  i_alloc2_rd_we,
    input  wire logic                  i_alloc2_is_store,
    input  wire logic                  i_alloc2_is_serial,
    input  wire logic                  i_alloc2_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]  i_alloc2_exc_cause,
    input  wire logic [P_XLEN-1:0]     i_alloc2_tval,

    input  wire logic                  i_alloc_done0,
    input  wire logic [P_XLEN-1:0]     i_alloc_data0,
    input  wire logic                  i_alloc_done1,
    input  wire logic [P_XLEN-1:0]     i_alloc_data1,
    input  wire logic                  i_alloc_done2,
    input  wire logic [P_XLEN-1:0]     i_alloc_data2,

    output logic                  o_alloc0_ready,
    output logic                  o_alloc1_ready,
    output logic                  o_alloc2_ready,
    output logic [P_TAG_W-1:0]    o_alloc0_id,
    output logic [P_TAG_W-1:0]    o_alloc1_id,
    output logic [P_TAG_W-1:0]    o_alloc2_id,

    // ------------------------------------------------------------------------
    // Out-of-Order Completion Packets (2 ALU + 2 MEM + 1 MUL/DIV/CSR)
    // ------------------------------------------------------------------------
    input  wire logic                  i_wb_alu0_valid,
    input  wire logic [P_TAG_W-1:0]    i_wb_alu0_tag,
    input  wire logic [4:0]            i_wb_alu0_rd,
    input  wire logic                  i_wb_alu0_rd_we,
    input  wire logic [P_XLEN-1:0]     i_wb_alu0_data,
    input  wire logic                  i_wb_alu0_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]  i_wb_alu0_exc_cause,
    input  wire logic [P_XLEN-1:0]     i_wb_alu0_tval,
    output logic                  o_wb_alu0_ready,

    input  wire logic                  i_wb_alu1_valid,
    input  wire logic [P_TAG_W-1:0]    i_wb_alu1_tag,
    input  wire logic [4:0]            i_wb_alu1_rd,
    input  wire logic                  i_wb_alu1_rd_we,
    input  wire logic [P_XLEN-1:0]     i_wb_alu1_data,
    input  wire logic                  i_wb_alu1_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]  i_wb_alu1_exc_cause,
    input  wire logic [P_XLEN-1:0]     i_wb_alu1_tval,
    output logic                  o_wb_alu1_ready,

    input  wire logic                  i_wb_mem0_valid,
    input  wire logic [P_TAG_W-1:0]    i_wb_mem0_tag,
    input  wire logic [4:0]            i_wb_mem0_rd,
    input  wire logic                  i_wb_mem0_rd_we,
    input  wire logic [P_XLEN-1:0]     i_wb_mem0_data,
    input  wire logic                  i_wb_mem0_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]  i_wb_mem0_exc_cause,
    input  wire logic [P_XLEN-1:0]     i_wb_mem0_tval,
    output logic                  o_wb_mem0_ready,

    input  wire logic                  i_wb_mem1_valid,
    input  wire logic [P_TAG_W-1:0]    i_wb_mem1_tag,
    input  wire logic [4:0]            i_wb_mem1_rd,
    input  wire logic                  i_wb_mem1_rd_we,
    input  wire logic [P_XLEN-1:0]     i_wb_mem1_data,
    input  wire logic                  i_wb_mem1_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]  i_wb_mem1_exc_cause,
    input  wire logic [P_XLEN-1:0]     i_wb_mem1_tval,
    output logic                  o_wb_mem1_ready,

    input  wire logic                  i_wb_slow_valid,
    input  wire logic [P_TAG_W-1:0]    i_wb_slow_tag,
    input  wire logic [4:0]            i_wb_slow_rd,
    input  wire logic                  i_wb_slow_rd_we,
    input  wire logic [P_XLEN-1:0]     i_wb_slow_data,
    input  wire logic                  i_wb_slow_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]  i_wb_slow_exc_cause,
    input  wire logic [P_XLEN-1:0]     i_wb_slow_tval,
    output logic                  o_wb_slow_ready,

    // Dedicated non-rd-writing BRU done-only completion port (zero contention)
    input  wire logic                  i_wb_bru_done_valid,
    input  wire logic [P_TAG_W-1:0]    i_wb_bru_done_tag,

    // ------------------------------------------------------------------------
    // Branch Mispredict Partial Rollback
    // ------------------------------------------------------------------------
    input  wire logic                  i_br_mispred,
    input  wire logic [P_TAG_W-1:0]    i_br_tag,
    input  wire logic                  i_sys_flush,

    // ------------------------------------------------------------------------
    // External CLINT Interrupt Request
    // ------------------------------------------------------------------------
    input  wire logic                  i_irq_valid,
    input  wire logic [P_CAUSE_W-1:0]  i_irq_cause,
    input  wire logic                  i_irq_hold,

    // ------------------------------------------------------------------------
    // 3W GPR Writeback Ports (registered)
    // ------------------------------------------------------------------------
    output logic                  o_gpr_we0,
    output logic [4:0]            o_gpr_waddr0,
    output logic [P_XLEN-1:0]     o_gpr_wdata0,

    output logic                  o_gpr_we1,
    output logic [4:0]            o_gpr_waddr1,
    output logic [P_XLEN-1:0]     o_gpr_wdata1,

    output logic                  o_gpr_we2,
    output logic [4:0]            o_gpr_waddr2,
    output logic [P_XLEN-1:0]     o_gpr_wdata2,

    // ------------------------------------------------------------------------
    // Scoreboard Release Ports (aligned with 3W GPR WB)
    // ------------------------------------------------------------------------
    output logic                  o_sb_rel_valid0,
    output logic [P_TAG_W-1:0]    o_sb_rel_tag0,
    output logic [4:0]            o_sb_rel_rd0,

    output logic                  o_sb_rel_valid1,
    output logic [P_TAG_W-1:0]    o_sb_rel_tag1,
    output logic [4:0]            o_sb_rel_rd1,

    output logic                  o_sb_rel_valid2,
    output logic [P_TAG_W-1:0]    o_sb_rel_tag2,
    output logic [4:0]            o_sb_rel_rd2,

    // ------------------------------------------------------------------------
    // Precise Trap Output (compatible with clint.sv)
    // ------------------------------------------------------------------------
    output logic                  o_trap_valid,
    output logic [P_XLEN-1:0]     o_trap_pc,
    output logic [P_XLEN-1:0]     o_trap_cause,
    output logic [P_XLEN-1:0]     o_trap_tval,
    output logic                  o_trap_is_rvc,
    output logic                  o_full_flush,

    // ------------------------------------------------------------------------
    // Store Buffer Commit & Speculative Store Abort Interface
    // ------------------------------------------------------------------------
    output logic                  o_sbuf_commit_valid,
    output logic [P_TAG_W-1:0]    o_sbuf_commit_id,
    output logic                  o_sbuf_commit1_valid,
    output logic [P_TAG_W-1:0]    o_sbuf_commit1_id,
    output logic                  o_sbuf_commit2_valid,
    output logic [P_TAG_W-1:0]    o_sbuf_commit2_id,
    output logic                  o_sbuf_abort_all,
    output logic                  o_sbuf_abort_younger,
    output logic [P_TAG_W-1:0]    o_sbuf_abort_tag,

    // ------------------------------------------------------------------------
    // Retirement & ROB Status Telemetry
    // ------------------------------------------------------------------------
    output logic [1:0]            o_retire_cnt,
    output logic [P_TAG_W-1:0]    o_rob_head_id,
    output logic                  o_rob_empty,
    output logic                  o_rob_full,

    // 6-port ROB completed-value read for ID operand bypass
    input  wire logic [P_TAG_W-1:0]    i_rob_rtag0,
    input  wire logic [P_TAG_W-1:0]    i_rob_rtag1,
    input  wire logic [P_TAG_W-1:0]    i_rob_rtag2,
    input  wire logic [P_TAG_W-1:0]    i_rob_rtag3,
    input  wire logic [P_TAG_W-1:0]    i_rob_rtag4,
    input  wire logic [P_TAG_W-1:0]    i_rob_rtag5,
    output logic                  o_rob_rdone0,
    output logic [P_XLEN-1:0]     o_rob_rdata0,
    output logic                  o_rob_rdone1,
    output logic [P_XLEN-1:0]     o_rob_rdata1,
    output logic                  o_rob_rdone2,
    output logic [P_XLEN-1:0]     o_rob_rdata2,
    output logic                  o_rob_rdone3,
    output logic [P_XLEN-1:0]     o_rob_rdata3,
    output logic                  o_rob_rdone4,
    output logic [P_XLEN-1:0]     o_rob_rdata4,
    output logic                  o_rob_rdone5,
    output logic [P_XLEN-1:0]     o_rob_rdata5,

    // Surviving producer recovery for Scoreboard on br_mispred
    output logic [31:1]           o_surv_busy,
    output logic [32*P_TAG_W-1:P_TAG_W] o_surv_tag
);

    // ========================================================================
    // Local Parameters
    // ========================================================================
    localparam logic [P_TAG_W:0]   p_rob_depth_cnt = (P_TAG_W+1)'(P_ROB_DEPTH);
    localparam logic [P_TAG_W-1:0] p_rob_last_tag  = P_TAG_W'(P_ROB_DEPTH - 1);
    localparam logic [P_TAG_W-1:0] p_rob_last2_tag = P_TAG_W'(P_ROB_DEPTH - 2);
    localparam logic [P_TAG_W-1:0] p_rob_last3_tag = P_TAG_W'(P_ROB_DEPTH - 3);

    localparam int p_num_wb_src = 5;
    localparam int p_tree_n     = 1 << P_TAG_W;

    // ========================================================================
    // ROB Metadata & Data State
    // ========================================================================
    logic [P_ROB_DEPTH-1:0]  rob_valid_q;
    logic [P_ROB_DEPTH-1:0]  rob_done_q;
    logic [P_ROB_DEPTH-1:0]  rob_is_rvc_q;
    logic [P_ROB_DEPTH-1:0]  rob_rd_we_q;
    logic [P_ROB_DEPTH-1:0]  rob_is_store_q;
    logic [P_ROB_DEPTH-1:0]  rob_is_serial_q;
    logic [P_ROB_DEPTH-1:0]  rob_exc_valid_q;

    logic [4:0]              rob_rd_q        [0:P_ROB_DEPTH-1];
    logic [P_CAUSE_W-1:0]    rob_exc_cause_q [0:P_ROB_DEPTH-1];
    logic [P_XLEN-1:0]       rob_pc_q        [0:P_ROB_DEPTH-1];
    logic [P_XLEN-1:0]       rob_tval_q      [0:P_ROB_DEPTH-1];
    logic [P_XLEN-1:0]       rob_data_q      [0:P_ROB_DEPTH-1];

    // Primary pointers & count
    logic [P_TAG_W-1:0]      head_q;
    logic [P_TAG_W-1:0]      head_p1_q;
    logic [P_TAG_W-1:0]      head_p2_q;
    logic [P_TAG_W-1:0]      tail_q;
    logic [P_TAG_W-1:0]      tail_p1_q;
    logic [P_TAG_W-1:0]      tail_p2_q;
    logic [P_TAG_W:0]        count_q;

    localparam int p_xlen_bytes  = P_XLEN / 8;
    localparam int p_xlen_slices = P_XLEN / 16;

    // Fanout-replicated pointer/one-hot/availability registers
    (* keep *) logic [p_xlen_bytes-1:0][P_TAG_W-1:0]  head_pc_rep_q;
    (* keep *) logic [p_xlen_bytes-1:0][P_TAG_W-1:0]  head_tval_rep_q;
    (* keep *) logic [p_xlen_bytes-1:0][P_TAG_W-1:0]  head0_data_rep_q;
    (* keep *) logic [p_xlen_bytes-1:0][P_TAG_W-1:0]  head1_data_rep_q;
    (* keep *) logic [p_xlen_bytes-1:0][P_TAG_W-1:0]  head2_data_rep_q;

    (* keep *) logic [P_ROB_DEPTH-1:0]       head_ge_mask_q;
    (* keep *) logic [P_ROB_DEPTH-1:0]       head0_oh_q;
    (* keep *) logic [P_ROB_DEPTH-1:0]       head1_oh_q;
    (* keep *) logic [P_ROB_DEPTH-1:0]       head2_oh_q;

    (* keep *) logic [P_ROB_DEPTH-1:0]       tail0_oh_ctrl_q;
    (* keep *) logic [P_ROB_DEPTH-1:0]       tail1_oh_ctrl_q;
    (* keep *) logic [P_ROB_DEPTH-1:0]       tail2_oh_ctrl_q;

    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] tail0_oh_pc_q;
    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] tail1_oh_pc_q;
    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] tail2_oh_pc_q;

    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] tail0_oh_tval_q;
    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] tail1_oh_tval_q;
    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] tail2_oh_tval_q;

    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] tail0_oh_data_q;
    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] tail1_oh_data_q;
    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] tail2_oh_data_q;

    (* keep *) logic [P_ROB_DEPTH-1:0]       tail0_oh_meta_q;
    (* keep *) logic [P_ROB_DEPTH-1:0]       tail1_oh_meta_q;
    (* keep *) logic [P_ROB_DEPTH-1:0]       tail2_oh_meta_q;

    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] rob_valid_data_q;
    (* keep *) logic [p_xlen_slices-1:0][P_ROB_DEPTH-1:0] rob_valid_tval_q;

    (* keep *) logic [p_xlen_slices-1:0]                  free_ge1_pc_q;
    (* keep *) logic [p_xlen_slices-1:0]                  free_ge2_pc_q;
    (* keep *) logic [p_xlen_slices-1:0]                  free_ge3_pc_q;
    (* keep *) logic [p_xlen_slices-1:0]                  free_ge1_tval_q;
    (* keep *) logic [p_xlen_slices-1:0]                  free_ge2_tval_q;
    (* keep *) logic [p_xlen_slices-1:0]                  free_ge3_tval_q;
    (* keep *) logic [p_xlen_slices-1:0]                  free_ge1_data_q;
    (* keep *) logic [p_xlen_slices-1:0]                  free_ge2_data_q;
    (* keep *) logic [p_xlen_slices-1:0]                  free_ge3_data_q;
    (* keep *) logic                         free_ge1_meta_q;
    (* keep *) logic                         free_ge2_meta_q;
    (* keep *) logic                         free_ge3_meta_q;
    (* keep *) logic                         free_ge1_ctrl_q;
    (* keep *) logic                         free_ge2_ctrl_q;
    (* keep *) logic                         free_ge3_ctrl_q;

    // Registered outputs
    logic                    gpr_we0_q;
    logic [4:0]              gpr_waddr0_q;
    logic [P_XLEN-1:0]       gpr_wdata0_q;
    logic                    gpr_we1_q;
    logic [4:0]              gpr_waddr1_q;
    logic [P_XLEN-1:0]       gpr_wdata1_q;
    logic                    gpr_we2_q;
    logic [4:0]              gpr_waddr2_q;
    logic [P_XLEN-1:0]       gpr_wdata2_q;

    logic                    sb_rel_valid0_q;
    logic [P_TAG_W-1:0]      sb_rel_tag0_q;
    logic [4:0]              sb_rel_rd0_q;
    logic                    sb_rel_valid1_q;
    logic [P_TAG_W-1:0]      sb_rel_tag1_q;
    logic [4:0]              sb_rel_rd1_q;
    logic                    sb_rel_valid2_q;
    logic [P_TAG_W-1:0]      sb_rel_tag2_q;
    logic [4:0]              sb_rel_rd2_q;

    logic                    trap_valid_q;
    logic [P_XLEN-1:0]       trap_pc_q;
    logic [P_XLEN-1:0]       trap_cause_q;
    logic [P_XLEN-1:0]       trap_tval_q;
    logic                    trap_is_rvc_q;
    logic                    full_flush_q;

    logic                    sbuf_commit_valid_q;
    logic [P_TAG_W-1:0]      sbuf_commit_id_q;
    logic                    sbuf_commit1_valid_q;
    logic [P_TAG_W-1:0]      sbuf_commit1_id_q;
    logic                    sbuf_commit2_valid_q;
    logic [P_TAG_W-1:0]      sbuf_commit2_id_q;
    logic                    sbuf_abort_all_q;
    logic                    sbuf_abort_younger_q;
    logic [P_TAG_W-1:0]      sbuf_abort_tag_q;

    logic [1:0]              retire_cnt_q;

    // ========================================================================
    // Pointer Offsets (mod P_ROB_DEPTH)
    // ========================================================================
    logic [P_TAG_W-1:0] head_p3;
    logic [P_TAG_W-1:0] tail_p3;
    logic [P_TAG_W-1:0] br_tag_p1;

    assign head_p3 = (head_q == p_rob_last3_tag) ? P_TAG_W'(0) :
                     (head_q == p_rob_last2_tag) ? P_TAG_W'(1) :
                     (head_q == p_rob_last_tag)  ? P_TAG_W'(2) : (head_q + P_TAG_W'(3));

    assign tail_p3 = (tail_q == p_rob_last3_tag) ? P_TAG_W'(0) :
                     (tail_q == p_rob_last2_tag) ? P_TAG_W'(1) :
                     (tail_q == p_rob_last_tag)  ? P_TAG_W'(2) : (tail_q + P_TAG_W'(3));

    assign br_tag_p1 = (i_br_tag == p_rob_last_tag) ? P_TAG_W'(0) : (i_br_tag + P_TAG_W'(1));

    // ========================================================================
    // Head-Window Metadata Read (3 oldest entries: head, head+1, head+2)
    // ========================================================================
    logic                 h0_valid;
    logic                 h0_done;
    logic                 h0_exc_valid;
    logic [P_CAUSE_W-1:0] h0_exc_cause;
    logic                 h0_is_store;
    logic                 h0_is_serial;
    logic                 h0_is_rvc;
    logic [4:0]           h0_rd;
    logic                 h0_rd_we;
    logic [P_XLEN-1:0]    h0_pc;
    logic [P_XLEN-1:0]    h0_tval;
    logic [P_XLEN-1:0]    h0_data;

    logic                 h1_valid;
    logic                 h1_done;
    logic                 h1_exc_valid;
    logic                 h1_is_store;
    logic                 h1_is_serial;
    logic [4:0]           h1_rd;
    logic                 h1_rd_we;
    logic [P_XLEN-1:0]    h1_data;

    logic                 h2_valid;
    logic                 h2_done;
    logic                 h2_exc_valid;
    logic                 h2_is_store;
    logic                 h2_is_serial;
    logic [4:0]           h2_rd;
    logic                 h2_rd_we;
    logic [P_XLEN-1:0]    h2_data;

    assign h0_valid     = rob_valid_q[head_q];
    assign h0_done      = rob_done_q[head_q];
    assign h0_exc_valid = rob_exc_valid_q[head_q];
    assign h0_exc_cause = rob_exc_cause_q[head_q];
    assign h0_is_store  = rob_is_store_q[head_q];
    assign h0_is_serial = rob_is_serial_q[head_q];
    assign h0_is_rvc    = rob_is_rvc_q[head_q];
    assign h0_rd        = rob_rd_q[head_q];
    assign h0_rd_we     = rob_rd_we_q[head_q];

    assign h1_valid     = rob_valid_q[head_p1_q];
    assign h1_done      = rob_done_q[head_p1_q];
    assign h1_exc_valid = rob_exc_valid_q[head_p1_q];
    assign h1_is_store  = rob_is_store_q[head_p1_q];
    assign h1_is_serial = rob_is_serial_q[head_p1_q];
    assign h1_rd        = rob_rd_q[head_p1_q];
    assign h1_rd_we     = rob_rd_we_q[head_p1_q];

    assign h2_valid     = rob_valid_q[head_p2_q];
    assign h2_done      = rob_done_q[head_p2_q];
    assign h2_exc_valid = rob_exc_valid_q[head_p2_q];
    assign h2_is_store  = rob_is_store_q[head_p2_q];
    assign h2_is_serial = rob_is_serial_q[head_p2_q];
    assign h2_rd        = rob_rd_q[head_p2_q];
    assign h2_rd_we     = rob_rd_we_q[head_p2_q];

    // Byte-sliced 64-bit head reads using (* keep *) replicated head pointers
    genvar g_hb;
    generate
        for (g_hb = 0; g_hb < p_xlen_bytes; g_hb = g_hb + 1) begin : g_head_wide_read
            assign h0_pc[g_hb*8 +: 8]   = rob_pc_q[head_pc_rep_q[g_hb]][g_hb*8 +: 8];
            assign h0_tval[g_hb*8 +: 8] = rob_tval_q[head_tval_rep_q[g_hb]][g_hb*8 +: 8];
            assign h0_data[g_hb*8 +: 8] = rob_data_q[head0_data_rep_q[g_hb]][g_hb*8 +: 8];
            assign h1_data[g_hb*8 +: 8] = rob_data_q[head1_data_rep_q[g_hb]][g_hb*8 +: 8];
            assign h2_data[g_hb*8 +: 8] = rob_data_q[head2_data_rep_q[g_hb]][g_hb*8 +: 8];
        end
    endgenerate

    // ========================================================================
    // Precise Trap & 3-Wide In-Order Retirement Decision
    // ========================================================================
    logic trap_exc_fire;
    logic trap_irq_fire;
    logic trap_fire;
    logic br_rollback_fire;

    assign trap_exc_fire    = h0_valid && h0_done && h0_exc_valid;
    assign trap_irq_fire    = h0_valid && h0_done && !h0_exc_valid && !h0_is_serial && i_irq_valid && !i_irq_hold;
    assign trap_fire        = trap_exc_fire || trap_irq_fire;
    assign br_rollback_fire = i_br_mispred && !trap_fire;

    logic retire0_fire;
    logic retire1_fire;
    logic retire2_fire;
    logic [1:0] retire_cnt_c;

    assign retire0_fire = !trap_fire && !br_rollback_fire && h0_valid && h0_done;

    assign retire1_fire = retire0_fire
                       && !i_sys_flush
                       && !h0_is_serial
                       && h1_valid && h1_done
                       && !h1_exc_valid
                       && !h1_is_serial;

    assign retire2_fire = retire1_fire
                       && h2_valid && h2_done
                       && !h2_exc_valid
                       && !h2_is_serial;

    assign retire_cnt_c = retire2_fire ? 2'd3 :
                          retire1_fire ? 2'd2 :
                          retire0_fire ? 2'd1 : 2'd0;

    // Store Buffer commit (up to 3 stores retire per cycle, 1 port per retire lane)
    logic               sbuf_commit0_valid_c;
    logic [P_TAG_W-1:0] sbuf_commit0_id_c;
    logic               sbuf_commit1_valid_c;
    logic [P_TAG_W-1:0] sbuf_commit1_id_c;
    logic               sbuf_commit2_valid_c;
    logic [P_TAG_W-1:0] sbuf_commit2_id_c;

    assign sbuf_commit0_valid_c = retire0_fire && h0_is_store;
    assign sbuf_commit0_id_c    = head_q;
    assign sbuf_commit1_valid_c = retire1_fire && h1_is_store;
    assign sbuf_commit1_id_c    = head_p1_q;
    assign sbuf_commit2_valid_c = retire2_fire && h2_is_store;
    assign sbuf_commit2_id_c    = head_p2_q;

    // ========================================================================
    // Branch-Mispredict Age Comparison (comparator-only, zero per-entry adders)
    // ========================================================================
    logic [P_TAG_W-1:0] br_age;
    logic [P_TAG_W:0]   br_age_wrap;
    logic               unused_br_age_co;
    logic               br_ge_h;

    assign br_ge_h          = (i_br_tag >= head_q);
    assign br_age_wrap      = {1'b0, i_br_tag} + p_rob_depth_cnt - {1'b0, head_q};
    assign br_age           = br_ge_h ? (i_br_tag - head_q) : br_age_wrap[P_TAG_W-1:0];
    assign unused_br_age_co = br_age_wrap[P_TAG_W];

    logic [P_ROB_DEPTH-1:0] entry_younger_than_br;

    genvar g_idx;
    generate
        for (g_idx = 0; g_idx < P_ROB_DEPTH; g_idx = g_idx + 1) begin : g_age_cmp
            localparam logic [P_TAG_W-1:0] p_idx_tag = g_idx[P_TAG_W-1:0];
            if (g_idx == 0) begin : g_idx0
                assign entry_younger_than_br[g_idx] =
                    (br_ge_h == head_ge_mask_q[g_idx]) ? 1'b0 : br_ge_h;
            end
            else begin : g_idxn
                assign entry_younger_than_br[g_idx] =
                    (br_ge_h == head_ge_mask_q[g_idx]) ? (p_idx_tag > i_br_tag) : br_ge_h;
            end
        end
    endgenerate

    // ========================================================================
    // 3-Wide Allocation Readiness & Handshake
    // ========================================================================
    logic alloc_blocked;

    assign alloc_blocked  = i_br_mispred;

    assign o_alloc0_ready = !alloc_blocked && free_ge1_ctrl_q;
    assign o_alloc1_ready = !alloc_blocked && free_ge2_ctrl_q;
    assign o_alloc2_ready = !alloc_blocked && free_ge3_ctrl_q;

    assign o_alloc0_id = tail_q;
    assign o_alloc1_id = tail_p1_q;
    assign o_alloc2_id = tail_p2_q;

    logic alloc0_fire;
    logic alloc1_fire;
    logic alloc2_fire;
    logic [1:0] alloc_cnt_c;

    assign alloc0_fire = !trap_fire && !i_sys_flush && i_alloc0_valid && o_alloc0_ready;
    assign alloc1_fire = alloc0_fire && i_alloc1_valid && o_alloc1_ready;
    assign alloc2_fire = alloc1_fire && i_alloc2_valid && o_alloc2_ready;

    assign alloc_cnt_c = alloc2_fire ? 2'd3 :
                         alloc1_fire ? 2'd2 :
                         alloc0_fire ? 2'd1 : 2'd0;

    // ========================================================================
    // 5 Out-of-Order Completion Inputs (all ports always ready)
    // ========================================================================
    logic [p_num_wb_src-1:0] wb_valid;
    logic [p_num_wb_src-1:0] wb_exc_valid;

    logic [P_TAG_W-1:0]      wb_tag       [0:p_num_wb_src-1];
    logic [P_XLEN-1:0]       wb_data      [0:p_num_wb_src-1];
    logic [P_CAUSE_W-1:0]    wb_exc_cause [0:p_num_wb_src-1];
    logic [P_XLEN-1:0]       wb_tval      [0:p_num_wb_src-1];

    assign wb_valid[0]     = i_wb_slow_valid;
    assign wb_tag[0]       = i_wb_slow_tag;
    assign wb_data[0]      = i_wb_slow_data;
    assign wb_exc_valid[0] = i_wb_slow_exc_valid;
    assign wb_exc_cause[0] = i_wb_slow_exc_cause;
    assign wb_tval[0]      = i_wb_slow_tval;

    assign wb_valid[1]     = i_wb_mem0_valid;
    assign wb_tag[1]       = i_wb_mem0_tag;
    assign wb_data[1]      = i_wb_mem0_data;
    assign wb_exc_valid[1] = i_wb_mem0_exc_valid;
    assign wb_exc_cause[1] = i_wb_mem0_exc_cause;
    assign wb_tval[1]      = i_wb_mem0_tval;

    assign wb_valid[2]     = i_wb_mem1_valid;
    assign wb_tag[2]       = i_wb_mem1_tag;
    assign wb_data[2]      = i_wb_mem1_data;
    assign wb_exc_valid[2] = i_wb_mem1_exc_valid;
    assign wb_exc_cause[2] = i_wb_mem1_exc_cause;
    assign wb_tval[2]      = i_wb_mem1_tval;

    assign wb_valid[3]     = i_wb_alu0_valid;
    assign wb_tag[3]       = i_wb_alu0_tag;
    assign wb_data[3]      = i_wb_alu0_data;
    assign wb_exc_valid[3] = i_wb_alu0_exc_valid;
    assign wb_exc_cause[3] = i_wb_alu0_exc_cause;
    assign wb_tval[3]      = i_wb_alu0_tval;

    assign wb_valid[4]     = i_wb_alu1_valid;
    assign wb_tag[4]       = i_wb_alu1_tag;
    assign wb_data[4]      = i_wb_alu1_data;
    assign wb_exc_valid[4] = i_wb_alu1_exc_valid;
    assign wb_exc_cause[4] = i_wb_alu1_exc_cause;
    assign wb_tval[4]      = i_wb_alu1_tval;

    assign o_wb_slow_ready = 1'b1;
    assign o_wb_mem0_ready = 1'b1;
    assign o_wb_mem1_ready = 1'b1;
    assign o_wb_alu0_ready = 1'b1;
    assign o_wb_alu1_ready = 1'b1;

    logic unused_wb_rd_inputs;
    assign unused_wb_rd_inputs = (^i_wb_slow_rd) ^ i_wb_slow_rd_we
                               ^ (^i_wb_mem0_rd) ^ i_wb_mem0_rd_we
                               ^ (^i_wb_mem1_rd) ^ i_wb_mem1_rd_we
                               ^ (^i_wb_alu0_rd) ^ i_wb_alu0_rd_we
                               ^ (^i_wb_alu1_rd) ^ i_wb_alu1_rd_we;

    // ========================================================================
    // Next Pointer & Count Calculation
    // ========================================================================
    logic [P_TAG_W-1:0] head_next;
    logic [P_TAG_W-1:0] head_p1_next;
    logic [P_TAG_W-1:0] head_p2_next;
    logic [P_TAG_W-1:0] tail_next;
    logic [P_TAG_W-1:0] tail_p1_next;
    logic [P_TAG_W-1:0] tail_p2_next;
    logic [P_TAG_W:0]   count_next;
    logic [P_TAG_W:0]   count_sum;

    assign count_sum       = count_q + {{(P_TAG_W-1){1'b0}}, alloc_cnt_c} - {{(P_TAG_W-1){1'b0}}, retire_cnt_c};

    always_comb begin
        head_next  = head_q;
        tail_next  = tail_q;
        count_next = count_sum;

        if (trap_fire || i_sys_flush) begin
            head_next  = P_TAG_W'(0);
            tail_next  = P_TAG_W'(0);
            count_next = (P_TAG_W+1)'(0);
        end
        else if (br_rollback_fire) begin
            head_next  = head_q;
            tail_next  = br_tag_p1;
            count_next = {1'b0, br_age} + (P_TAG_W+1)'(1);
        end
        else begin
            case (retire_cnt_c)
                2'd1:    head_next = head_p1_q;
                2'd2:    head_next = head_p2_q;
                2'd3:    head_next = head_p3;
                default: head_next = head_q;
            endcase

            case (alloc_cnt_c)
                2'd1:    tail_next = tail_p1_q;
                2'd2:    tail_next = tail_p2_q;
                2'd3:    tail_next = tail_p3;
                default: tail_next = tail_q;
            endcase
        end
    end

    assign head_p1_next = (head_next == p_rob_last_tag)  ? P_TAG_W'(0) : (head_next + P_TAG_W'(1));
    assign head_p2_next = (head_next == p_rob_last2_tag) ? P_TAG_W'(0) :
                          (head_next == p_rob_last_tag)  ? P_TAG_W'(1) : (head_next + P_TAG_W'(2));

    assign tail_p1_next = (tail_next == p_rob_last_tag)  ? P_TAG_W'(0) : (tail_next + P_TAG_W'(1));
    assign tail_p2_next = (tail_next == p_rob_last2_tag) ? P_TAG_W'(0) :
                          (tail_next == p_rob_last_tag)  ? P_TAG_W'(1) : (tail_next + P_TAG_W'(2));

    logic [P_TAG_W:0]   free_slots_next;
    logic               free_ge1_next;
    logic               free_ge2_next;
    logic               free_ge3_next;

    assign free_slots_next = p_rob_depth_cnt - count_next;
    assign free_ge1_next   = (free_slots_next >= (P_TAG_W+1)'(1));
    assign free_ge2_next   = (free_slots_next >= (P_TAG_W+1)'(2));
    assign free_ge3_next   = (free_slots_next >= (P_TAG_W+1)'(3));

    logic [P_ROB_DEPTH-1:0] head_ge_mask_next;
    logic [P_ROB_DEPTH-1:0] head0_oh_next;
    logic [P_ROB_DEPTH-1:0] head1_oh_next;
    logic [P_ROB_DEPTH-1:0] head2_oh_next;
    logic [P_ROB_DEPTH-1:0] tail0_oh_next;
    logic [P_ROB_DEPTH-1:0] tail1_oh_next;
    logic [P_ROB_DEPTH-1:0] tail2_oh_next;

    generate
        for (g_idx = 0; g_idx < P_ROB_DEPTH; g_idx = g_idx + 1) begin : g_ptr_dec_next
            localparam logic [P_TAG_W-1:0] p_idx_tag = g_idx[P_TAG_W-1:0];
            if (g_idx == ((1 << P_TAG_W) - 1)) begin : g_hge_max
                assign head_ge_mask_next[g_idx] = 1'b1;
            end
            else begin : g_hge_gen
                assign head_ge_mask_next[g_idx] = (p_idx_tag >= head_next);
            end
            assign head0_oh_next[g_idx]     = (head_next    == p_idx_tag);
            assign head1_oh_next[g_idx]     = (head_p1_next == p_idx_tag);
            assign head2_oh_next[g_idx]     = (head_p2_next == p_idx_tag);
            assign tail0_oh_next[g_idx]     = (tail_next    == p_idx_tag);
            assign tail1_oh_next[g_idx]     = (tail_p1_next == p_idx_tag);
            assign tail2_oh_next[g_idx]     = (tail_p2_next == p_idx_tag);
        end
    endgenerate

    // ========================================================================
    // Per-Entry ROB Sequential Updates
    // ========================================================================
    logic [P_ROB_DEPTH-1:0] rob_valid_next;

    generate
        for (g_idx = 0; g_idx < P_ROB_DEPTH; g_idx = g_idx + 1) begin : g_rob_entry
            localparam logic [P_TAG_W-1:0] p_idx_tag = g_idx[P_TAG_W-1:0];

            logic alloc_hit0_ctrl;
            logic alloc_hit1_ctrl;
            logic alloc_hit2_ctrl;
            logic retire_hit;
            logic wb_hit0;
            logic wb_hit1;
            logic wb_hit2;
            logic wb_hit3;
            logic wb_hit4;
            logic wb_any_hit;
            logic wb_bru_done_hit;

            assign alloc_hit0_ctrl = alloc0_fire && tail0_oh_ctrl_q[g_idx];
            assign alloc_hit1_ctrl = alloc1_fire && tail1_oh_ctrl_q[g_idx];
            assign alloc_hit2_ctrl = alloc2_fire && tail2_oh_ctrl_q[g_idx];

            assign retire_hit = (retire0_fire && head0_oh_q[g_idx])
                             || (retire1_fire && head1_oh_q[g_idx])
                             || (retire2_fire && head2_oh_q[g_idx]);

            // wb_killed is redundant here: trap_fire / br_rollback_fire clear the entry
            assign wb_hit0    = wb_valid[0] && (wb_tag[0] == p_idx_tag);
            assign wb_hit1    = wb_valid[1] && (wb_tag[1] == p_idx_tag);
            assign wb_hit2    = wb_valid[2] && (wb_tag[2] == p_idx_tag);
            assign wb_hit3    = wb_valid[3] && (wb_tag[3] == p_idx_tag);
            assign wb_hit4         = wb_valid[4] && (wb_tag[4] == p_idx_tag);
            assign wb_any_hit      = wb_hit0 || wb_hit1 || wb_hit2 || wb_hit3 || wb_hit4;
            assign wb_bru_done_hit = i_wb_bru_done_valid && (i_wb_bru_done_tag == p_idx_tag);

            always_comb begin
                rob_valid_next[g_idx] = rob_valid_q[g_idx];
                if (trap_fire || i_sys_flush) begin
                    rob_valid_next[g_idx] = 1'b0;
                end
                else if (br_rollback_fire && entry_younger_than_br[g_idx]) begin
                    rob_valid_next[g_idx] = 1'b0;
                end
                else if (alloc_hit0_ctrl || alloc_hit1_ctrl || alloc_hit2_ctrl) begin
                    rob_valid_next[g_idx] = 1'b1;
                end
                else if (retire_hit) begin
                    rob_valid_next[g_idx] = 1'b0;
                end
            end

            // Control bits (reset to 0)
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    rob_valid_q[g_idx]     <= 1'b0;
                    rob_done_q[g_idx]      <= 1'b0;
                    rob_exc_valid_q[g_idx] <= 1'b0;
                end
                else if (trap_fire || i_sys_flush) begin
                    rob_valid_q[g_idx]     <= 1'b0;
                    rob_done_q[g_idx]      <= 1'b0;
                    rob_exc_valid_q[g_idx] <= 1'b0;
                end
                else if (br_rollback_fire && entry_younger_than_br[g_idx]) begin
                    rob_valid_q[g_idx]     <= 1'b0;
                    rob_done_q[g_idx]      <= 1'b0;
                    rob_exc_valid_q[g_idx] <= 1'b0;
                end
                else begin
                    if (alloc_hit0_ctrl) begin
                        rob_valid_q[g_idx]     <= 1'b1;
                        rob_done_q[g_idx]      <= i_alloc0_exc_valid || i_alloc_done0;
                        rob_exc_valid_q[g_idx] <= i_alloc0_exc_valid && (!i_alloc_done0);
                    end
                    else if (alloc_hit1_ctrl) begin
                        rob_valid_q[g_idx]     <= 1'b1;
                        rob_done_q[g_idx]      <= i_alloc1_exc_valid || i_alloc_done1;
                        rob_exc_valid_q[g_idx] <= i_alloc1_exc_valid && (!i_alloc_done1);
                    end
                    else if (alloc_hit2_ctrl) begin
                        rob_valid_q[g_idx]     <= 1'b1;
                        rob_done_q[g_idx]      <= i_alloc2_exc_valid || i_alloc_done2;
                        rob_exc_valid_q[g_idx] <= i_alloc2_exc_valid && (!i_alloc_done2);
                    end
                    else if (retire_hit) begin
                        rob_valid_q[g_idx]     <= 1'b0;
                        rob_done_q[g_idx]      <= 1'b0;
                        rob_exc_valid_q[g_idx] <= 1'b0;
                    end
                    else if ((wb_any_hit || wb_bru_done_hit) && rob_valid_q[g_idx]) begin
                        rob_done_q[g_idx] <= 1'b1;
                        if (wb_hit0 && wb_exc_valid[0]) begin
                            rob_exc_valid_q[g_idx] <= 1'b1;
                        end
                        else if (wb_hit1 && wb_exc_valid[1]) begin
                            rob_exc_valid_q[g_idx] <= 1'b1;
                        end
                        else if (wb_hit2 && wb_exc_valid[2]) begin
                            rob_exc_valid_q[g_idx] <= 1'b1;
                        end
                        else if (wb_hit3 && wb_exc_valid[3]) begin
                            rob_exc_valid_q[g_idx] <= 1'b1;
                        end
                        else if (wb_hit4 && wb_exc_valid[4]) begin
                            rob_exc_valid_q[g_idx] <= 1'b1;
                        end
                    end
                end
            end

            // Small metadata fields: decoupled from trap_fire/br_rollback_fire
            // (free_ge*_meta_q guarantees the tail slot is currently invalid, so
            //  writing it on a flush/rollback cycle is harmless because valid stays 0).
            logic alloc_meta0;
            logic alloc_meta1;
            logic alloc_meta2;
            assign alloc_meta0 = i_alloc0_valid && free_ge1_meta_q && tail0_oh_meta_q[g_idx];
            assign alloc_meta1 = i_alloc0_valid && i_alloc1_valid && free_ge2_meta_q && tail1_oh_meta_q[g_idx];
            assign alloc_meta2 = i_alloc0_valid && i_alloc1_valid && i_alloc2_valid && free_ge3_meta_q && tail2_oh_meta_q[g_idx];

            always_ff @(posedge clk) begin
                if (alloc_meta0) begin
                    rob_is_rvc_q[g_idx]    <= i_alloc0_is_rvc;
                    rob_rd_q[g_idx]        <= i_alloc0_rd;
                    rob_rd_we_q[g_idx]     <= i_alloc0_rd_we;
                    rob_is_store_q[g_idx]  <= i_alloc0_is_store;
                    rob_is_serial_q[g_idx] <= i_alloc0_is_serial;
                    rob_exc_cause_q[g_idx] <= i_alloc0_exc_cause;
                end
                else if (alloc_meta1) begin
                    rob_is_rvc_q[g_idx]    <= i_alloc1_is_rvc;
                    rob_rd_q[g_idx]        <= i_alloc1_rd;
                    rob_rd_we_q[g_idx]     <= i_alloc1_rd_we;
                    rob_is_store_q[g_idx]  <= i_alloc1_is_store;
                    rob_is_serial_q[g_idx] <= i_alloc1_is_serial;
                    rob_exc_cause_q[g_idx] <= i_alloc1_exc_cause;
                end
                else if (alloc_meta2) begin
                    rob_is_rvc_q[g_idx]    <= i_alloc2_is_rvc;
                    rob_rd_q[g_idx]        <= i_alloc2_rd;
                    rob_rd_we_q[g_idx]     <= i_alloc2_rd_we;
                    rob_is_store_q[g_idx]  <= i_alloc2_is_store;
                    rob_is_serial_q[g_idx] <= i_alloc2_is_serial;
                    rob_exc_cause_q[g_idx] <= i_alloc2_exc_cause;
                end
                else if (rob_valid_q[g_idx]) begin
                    if (wb_hit0 && wb_exc_valid[0]) begin
                        rob_exc_cause_q[g_idx] <= wb_exc_cause[0];
                    end
                    else if (wb_hit1 && wb_exc_valid[1]) begin
                        rob_exc_cause_q[g_idx] <= wb_exc_cause[1];
                    end
                    else if (wb_hit2 && wb_exc_valid[2]) begin
                        rob_exc_cause_q[g_idx] <= wb_exc_cause[2];
                    end
                    else if (wb_hit3 && wb_exc_valid[3]) begin
                        rob_exc_cause_q[g_idx] <= wb_exc_cause[3];
                    end
                    else if (wb_hit4 && wb_exc_valid[4]) begin
                        rob_exc_cause_q[g_idx] <= wb_exc_cause[4];
                    end
                end
            end

            // 64-bit wide arrays sliced into 4x 16-bit chunks to cap write-enable fanout <= 16
            genvar g_sl;
            for (g_sl = 0; g_sl < p_xlen_slices; g_sl = g_sl + 1) begin : g_wide_slice
                logic alloc_pc0;
                logic alloc_pc1;
                logic alloc_pc2;
                logic alloc_tv0;
                logic alloc_tv1;
                logic alloc_tv2;

                assign alloc_pc0 = i_alloc0_valid && free_ge1_pc_q[g_sl] && tail0_oh_pc_q[g_sl][g_idx];
                assign alloc_pc1 = i_alloc0_valid && i_alloc1_valid && free_ge2_pc_q[g_sl] && tail1_oh_pc_q[g_sl][g_idx];
                assign alloc_pc2 = i_alloc0_valid && i_alloc1_valid && i_alloc2_valid && free_ge3_pc_q[g_sl] && tail2_oh_pc_q[g_sl][g_idx];

                assign alloc_tv0 = i_alloc0_valid && free_ge1_tval_q[g_sl] && tail0_oh_tval_q[g_sl][g_idx];
                assign alloc_tv1 = i_alloc0_valid && i_alloc1_valid && free_ge2_tval_q[g_sl] && tail1_oh_tval_q[g_sl][g_idx];
                assign alloc_tv2 = i_alloc0_valid && i_alloc1_valid && i_alloc2_valid && free_ge3_tval_q[g_sl] && tail2_oh_tval_q[g_sl][g_idx];

                always_ff @(posedge clk) begin
                    if (alloc_pc0) begin
                        rob_pc_q[g_idx][g_sl*16 +: 16] <= i_alloc0_pc[g_sl*16 +: 16];
                    end
                    else if (alloc_pc1) begin
                        rob_pc_q[g_idx][g_sl*16 +: 16] <= i_alloc1_pc[g_sl*16 +: 16];
                    end
                    else if (alloc_pc2) begin
                        rob_pc_q[g_idx][g_sl*16 +: 16] <= i_alloc2_pc[g_sl*16 +: 16];
                    end
                end

                logic wb_tv_hit0;
                logic wb_tv_hit1;
                logic wb_tv_hit2;
                logic wb_tv_hit3;
                logic wb_tv_hit4;
                logic alloc_d0;
                logic alloc_d1;
                logic alloc_d2;
                logic wb_d_hit0;
                logic wb_d_hit1;
                logic wb_d_hit2;
                logic wb_d_hit3;
                logic wb_d_hit4;

                assign alloc_d0   = i_alloc0_valid && i_alloc_done0 && free_ge1_data_q[g_sl] && tail0_oh_data_q[g_sl][g_idx];
                assign alloc_d1   = i_alloc0_valid && i_alloc1_valid && i_alloc_done1 && free_ge2_data_q[g_sl] && tail1_oh_data_q[g_sl][g_idx];
                assign alloc_d2   = i_alloc0_valid && i_alloc1_valid && i_alloc2_valid && i_alloc_done2 && free_ge3_data_q[g_sl] && tail2_oh_data_q[g_sl][g_idx];

                assign wb_tv_hit0 = wb_hit0 && wb_exc_valid[0] && rob_valid_tval_q[g_sl][g_idx];
                assign wb_tv_hit1 = wb_hit1 && wb_exc_valid[1] && rob_valid_tval_q[g_sl][g_idx];
                assign wb_tv_hit2 = wb_hit2 && wb_exc_valid[2] && rob_valid_tval_q[g_sl][g_idx];
                assign wb_tv_hit3 = wb_hit3 && wb_exc_valid[3] && rob_valid_tval_q[g_sl][g_idx];
                assign wb_tv_hit4 = wb_hit4 && wb_exc_valid[4] && rob_valid_tval_q[g_sl][g_idx];

                assign wb_d_hit0  = wb_hit0 && rob_valid_data_q[g_sl][g_idx];
                assign wb_d_hit1  = wb_hit1 && rob_valid_data_q[g_sl][g_idx];
                assign wb_d_hit2  = wb_hit2 && rob_valid_data_q[g_sl][g_idx];
                assign wb_d_hit3  = wb_hit3 && rob_valid_data_q[g_sl][g_idx];
                assign wb_d_hit4  = wb_hit4 && rob_valid_data_q[g_sl][g_idx];

                always_ff @(posedge clk) begin
                    if (alloc_tv0) begin
                        rob_tval_q[g_idx][g_sl*16 +: 16] <= i_alloc0_tval[g_sl*16 +: 16];
                    end
                    else if (alloc_tv1) begin
                        rob_tval_q[g_idx][g_sl*16 +: 16] <= i_alloc1_tval[g_sl*16 +: 16];
                    end
                    else if (alloc_tv2) begin
                        rob_tval_q[g_idx][g_sl*16 +: 16] <= i_alloc2_tval[g_sl*16 +: 16];
                    end
                    else if (wb_tv_hit0) begin
                        rob_tval_q[g_idx][g_sl*16 +: 16] <= wb_tval[0][g_sl*16 +: 16];
                    end
                    else if (wb_tv_hit1) begin
                        rob_tval_q[g_idx][g_sl*16 +: 16] <= wb_tval[1][g_sl*16 +: 16];
                    end
                    else if (wb_tv_hit2) begin
                        rob_tval_q[g_idx][g_sl*16 +: 16] <= wb_tval[2][g_sl*16 +: 16];
                    end
                    else if (wb_tv_hit3) begin
                        rob_tval_q[g_idx][g_sl*16 +: 16] <= wb_tval[3][g_sl*16 +: 16];
                    end
                    else if (wb_tv_hit4) begin
                        rob_tval_q[g_idx][g_sl*16 +: 16] <= wb_tval[4][g_sl*16 +: 16];
                    end
                end

                always_ff @(posedge clk) begin
                    if (alloc_d0) begin
                        rob_data_q[g_idx][g_sl*16 +: 16] <= i_alloc_data0[g_sl*16 +: 16];
                    end
                    else if (alloc_d1) begin
                        rob_data_q[g_idx][g_sl*16 +: 16] <= i_alloc_data1[g_sl*16 +: 16];
                    end
                    else if (alloc_d2) begin
                        rob_data_q[g_idx][g_sl*16 +: 16] <= i_alloc_data2[g_sl*16 +: 16];
                    end
                    else if (wb_d_hit0) begin
                        rob_data_q[g_idx][g_sl*16 +: 16] <= wb_data[0][g_sl*16 +: 16];
                    end
                    else if (wb_d_hit1) begin
                        rob_data_q[g_idx][g_sl*16 +: 16] <= wb_data[1][g_sl*16 +: 16];
                    end
                    else if (wb_d_hit2) begin
                        rob_data_q[g_idx][g_sl*16 +: 16] <= wb_data[2][g_sl*16 +: 16];
                    end
                    else if (wb_d_hit3) begin
                        rob_data_q[g_idx][g_sl*16 +: 16] <= wb_data[3][g_sl*16 +: 16];
                    end
                    else if (wb_d_hit4) begin
                        rob_data_q[g_idx][g_sl*16 +: 16] <= wb_data[4][g_sl*16 +: 16];
                    end
                end
            end
        end
    endgenerate

    // ========================================================================
    // Pointer, Replicated Shadow, Output & Trap Registers
    // ========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            head_q               <= P_TAG_W'(0);
            head_p1_q            <= P_TAG_W'(1);
            head_p2_q            <= P_TAG_W'(2);
            tail_q               <= P_TAG_W'(0);
            tail_p1_q            <= P_TAG_W'(1);
            tail_p2_q            <= P_TAG_W'(2);
            count_q              <= (P_TAG_W+1)'(0);

            for (int r = 0; r < p_xlen_bytes; r = r + 1) begin
                head_pc_rep_q[r]    <= P_TAG_W'(0);
                head_tval_rep_q[r]  <= P_TAG_W'(0);
                head0_data_rep_q[r] <= P_TAG_W'(0);
                head1_data_rep_q[r] <= P_TAG_W'(1);
                head2_data_rep_q[r] <= P_TAG_W'(2);
            end

            head_ge_mask_q       <= {P_ROB_DEPTH{1'b1}};
            head0_oh_q           <= {{(P_ROB_DEPTH-1){1'b0}}, 1'b1};
            head1_oh_q           <= {{(P_ROB_DEPTH-2){1'b0}}, 2'b10};
            head2_oh_q           <= {{(P_ROB_DEPTH-3){1'b0}}, 3'b100};

            tail0_oh_ctrl_q      <= {{(P_ROB_DEPTH-1){1'b0}}, 1'b1};
            tail1_oh_ctrl_q      <= {{(P_ROB_DEPTH-2){1'b0}}, 2'b10};
            tail2_oh_ctrl_q      <= {{(P_ROB_DEPTH-3){1'b0}}, 3'b100};

            tail0_oh_meta_q      <= {{(P_ROB_DEPTH-1){1'b0}}, 1'b1};
            tail1_oh_meta_q      <= {{(P_ROB_DEPTH-2){1'b0}}, 2'b10};
            tail2_oh_meta_q      <= {{(P_ROB_DEPTH-3){1'b0}}, 3'b100};

            for (int s = 0; s < p_xlen_slices; s = s + 1) begin
                tail0_oh_pc_q[s]    <= {{(P_ROB_DEPTH-1){1'b0}}, 1'b1};
                tail1_oh_pc_q[s]    <= {{(P_ROB_DEPTH-2){1'b0}}, 2'b10};
                tail2_oh_pc_q[s]    <= {{(P_ROB_DEPTH-3){1'b0}}, 3'b100};
                tail0_oh_tval_q[s]  <= {{(P_ROB_DEPTH-1){1'b0}}, 1'b1};
                tail1_oh_tval_q[s]  <= {{(P_ROB_DEPTH-2){1'b0}}, 2'b10};
                tail2_oh_tval_q[s]  <= {{(P_ROB_DEPTH-3){1'b0}}, 3'b100};
                tail0_oh_data_q[s]  <= {{(P_ROB_DEPTH-1){1'b0}}, 1'b1};
                tail1_oh_data_q[s]  <= {{(P_ROB_DEPTH-2){1'b0}}, 2'b10};
                tail2_oh_data_q[s]  <= {{(P_ROB_DEPTH-3){1'b0}}, 3'b100};
                rob_valid_data_q[s] <= {P_ROB_DEPTH{1'b0}};
                rob_valid_tval_q[s] <= {P_ROB_DEPTH{1'b0}};
            end

            free_ge1_pc_q        <= {p_xlen_slices{1'b1}};
            free_ge2_pc_q        <= {p_xlen_slices{1'b1}};
            free_ge3_pc_q        <= {p_xlen_slices{1'b1}};
            free_ge1_tval_q      <= {p_xlen_slices{1'b1}};
            free_ge2_tval_q      <= {p_xlen_slices{1'b1}};
            free_ge3_tval_q      <= {p_xlen_slices{1'b1}};
            free_ge1_data_q      <= {p_xlen_slices{1'b1}};
            free_ge2_data_q      <= {p_xlen_slices{1'b1}};
            free_ge3_data_q      <= {p_xlen_slices{1'b1}};
            free_ge1_meta_q      <= 1'b1;
            free_ge2_meta_q      <= 1'b1;
            free_ge3_meta_q      <= 1'b1;
            free_ge1_ctrl_q      <= 1'b1;
            free_ge2_ctrl_q      <= 1'b1;
            free_ge3_ctrl_q      <= 1'b1;

            gpr_we0_q            <= 1'b0;
            gpr_we1_q            <= 1'b0;
            gpr_we2_q            <= 1'b0;

            sb_rel_valid0_q      <= 1'b0;
            sb_rel_valid1_q      <= 1'b0;
            sb_rel_valid2_q      <= 1'b0;

            trap_valid_q         <= 1'b0;
            full_flush_q         <= 1'b0;

            sbuf_commit_valid_q  <= 1'b0;
            sbuf_commit1_valid_q <= 1'b0;
            sbuf_commit2_valid_q <= 1'b0;
            sbuf_abort_all_q     <= 1'b0;
            sbuf_abort_younger_q <= 1'b0;

            retire_cnt_q         <= 2'd0;
        end
        else begin
            head_q               <= head_next;
            head_p1_q            <= head_p1_next;
            head_p2_q            <= head_p2_next;
            tail_q               <= tail_next;
            tail_p1_q            <= tail_p1_next;
            tail_p2_q            <= tail_p2_next;
            count_q              <= count_next;

            for (int r = 0; r < p_xlen_bytes; r = r + 1) begin
                head_pc_rep_q[r]    <= head_next;
                head_tval_rep_q[r]  <= head_next;
                head0_data_rep_q[r] <= head_next;
                head1_data_rep_q[r] <= head_p1_next;
                head2_data_rep_q[r] <= head_p2_next;
            end

            head_ge_mask_q       <= head_ge_mask_next;
            head0_oh_q           <= head0_oh_next;
            head1_oh_q           <= head1_oh_next;
            head2_oh_q           <= head2_oh_next;

            tail0_oh_ctrl_q      <= tail0_oh_next;
            tail1_oh_ctrl_q      <= tail1_oh_next;
            tail2_oh_ctrl_q      <= tail2_oh_next;

            tail0_oh_meta_q      <= tail0_oh_next;
            tail1_oh_meta_q      <= tail1_oh_next;
            tail2_oh_meta_q      <= tail2_oh_next;

            for (int s = 0; s < p_xlen_slices; s = s + 1) begin
                tail0_oh_pc_q[s]    <= tail0_oh_next;
                tail1_oh_pc_q[s]    <= tail1_oh_next;
                tail2_oh_pc_q[s]    <= tail2_oh_next;
                tail0_oh_tval_q[s]  <= tail0_oh_next;
                tail1_oh_tval_q[s]  <= tail1_oh_next;
                tail2_oh_tval_q[s]  <= tail2_oh_next;
                tail0_oh_data_q[s]  <= tail0_oh_next;
                tail1_oh_data_q[s]  <= tail1_oh_next;
                tail2_oh_data_q[s]  <= tail2_oh_next;
                rob_valid_data_q[s] <= rob_valid_next;
                rob_valid_tval_q[s] <= rob_valid_next;
            end

            free_ge1_pc_q        <= {p_xlen_slices{free_ge1_next}};
            free_ge2_pc_q        <= {p_xlen_slices{free_ge2_next}};
            free_ge3_pc_q        <= {p_xlen_slices{free_ge3_next}};
            free_ge1_tval_q      <= {p_xlen_slices{free_ge1_next}};
            free_ge2_tval_q      <= {p_xlen_slices{free_ge2_next}};
            free_ge3_tval_q      <= {p_xlen_slices{free_ge3_next}};
            free_ge1_data_q      <= {p_xlen_slices{free_ge1_next}};
            free_ge2_data_q      <= {p_xlen_slices{free_ge2_next}};
            free_ge3_data_q      <= {p_xlen_slices{free_ge3_next}};
            free_ge1_meta_q      <= free_ge1_next;
            free_ge2_meta_q      <= free_ge2_next;
            free_ge3_meta_q      <= free_ge3_next;
            free_ge1_ctrl_q      <= free_ge1_next;
            free_ge2_ctrl_q      <= free_ge2_next;
            free_ge3_ctrl_q      <= free_ge3_next;

            gpr_we0_q            <= retire0_fire && h0_rd_we && (h0_rd != 5'd0);
            gpr_we1_q            <= retire1_fire && h1_rd_we && (h1_rd != 5'd0);
            gpr_we2_q            <= retire2_fire && h2_rd_we && (h2_rd != 5'd0);

            sb_rel_valid0_q      <= retire0_fire && h0_rd_we && (h0_rd != 5'd0);
            sb_rel_valid1_q      <= retire1_fire && h1_rd_we && (h1_rd != 5'd0);
            sb_rel_valid2_q      <= retire2_fire && h2_rd_we && (h2_rd != 5'd0);

            trap_valid_q         <= trap_fire;
            full_flush_q         <= trap_fire;

            sbuf_commit_valid_q  <= sbuf_commit0_valid_c;
            sbuf_commit1_valid_q <= sbuf_commit1_valid_c;
            sbuf_commit2_valid_q <= sbuf_commit2_valid_c;
            sbuf_abort_all_q     <= trap_fire || i_sys_flush;
            sbuf_abort_younger_q <= br_rollback_fire;

            retire_cnt_q         <= retire_cnt_c;
        end
    end

    // Datapath output registers (qualified by valid/we signals above)
    always_ff @(posedge clk) begin
        gpr_waddr0_q      <= h0_rd;
        gpr_wdata0_q      <= h0_data;
        gpr_waddr1_q      <= h1_rd;
        gpr_wdata1_q      <= h1_data;
        gpr_waddr2_q      <= h2_rd;
        gpr_wdata2_q      <= h2_data;

        sb_rel_tag0_q     <= head_q;
        sb_rel_rd0_q      <= h0_rd;
        sb_rel_tag1_q     <= head_p1_q;
        sb_rel_rd1_q      <= h1_rd;
        sb_rel_tag2_q     <= head_p2_q;
        sb_rel_rd2_q      <= h2_rd;

        sbuf_commit_id_q  <= sbuf_commit0_id_c;
        sbuf_commit1_id_q <= sbuf_commit1_id_c;
        sbuf_commit2_id_q <= sbuf_commit2_id_c;
        sbuf_abort_tag_q  <= i_br_tag;

        // Trap metadata unconditionally tracks head0 (valid only when o_trap_valid=1)
        trap_pc_q         <= h0_pc;
        trap_is_rvc_q     <= h0_is_rvc;
        trap_cause_q      <= trap_exc_fire ?
                             {{(P_XLEN - P_CAUSE_W){1'b0}}, h0_exc_cause} :
                             {1'b1, {(P_XLEN - 1 - P_CAUSE_W){1'b0}}, i_irq_cause};
        trap_tval_q       <= trap_exc_fire ? h0_tval : {P_XLEN{1'b0}};
    end

    // ========================================================================
    // Output Assignments
    // ========================================================================
    assign o_gpr_we0            = gpr_we0_q;
    assign o_gpr_waddr0         = gpr_waddr0_q;
    assign o_gpr_wdata0         = gpr_wdata0_q;

    assign o_gpr_we1            = gpr_we1_q;
    assign o_gpr_waddr1         = gpr_waddr1_q;
    assign o_gpr_wdata1         = gpr_wdata1_q;

    assign o_gpr_we2            = gpr_we2_q;
    assign o_gpr_waddr2         = gpr_waddr2_q;
    assign o_gpr_wdata2         = gpr_wdata2_q;

    assign o_sb_rel_valid0      = sb_rel_valid0_q;
    assign o_sb_rel_tag0        = sb_rel_tag0_q;
    assign o_sb_rel_rd0         = sb_rel_rd0_q;

    assign o_sb_rel_valid1      = sb_rel_valid1_q;
    assign o_sb_rel_tag1        = sb_rel_tag1_q;
    assign o_sb_rel_rd1         = sb_rel_rd1_q;

    assign o_sb_rel_valid2      = sb_rel_valid2_q;
    assign o_sb_rel_tag2        = sb_rel_tag2_q;
    assign o_sb_rel_rd2         = sb_rel_rd2_q;

    assign o_trap_valid         = trap_valid_q;
    assign o_trap_pc            = trap_pc_q;
    assign o_trap_cause         = trap_cause_q;
    assign o_trap_tval          = trap_tval_q;
    assign o_trap_is_rvc        = trap_is_rvc_q;
    assign o_full_flush         = full_flush_q;

    assign o_sbuf_commit_valid  = sbuf_commit_valid_q;
    assign o_sbuf_commit_id     = sbuf_commit_id_q;
    assign o_sbuf_commit1_valid = sbuf_commit1_valid_q;
    assign o_sbuf_commit1_id    = sbuf_commit1_id_q;
    assign o_sbuf_commit2_valid = sbuf_commit2_valid_q;
    assign o_sbuf_commit2_id    = sbuf_commit2_id_q;
    assign o_sbuf_abort_all     = sbuf_abort_all_q;
    assign o_sbuf_abort_younger = sbuf_abort_younger_q;
    assign o_sbuf_abort_tag     = sbuf_abort_tag_q;

    assign o_retire_cnt         = retire_cnt_q;
    assign o_rob_head_id        = head_q;
    assign o_rob_empty          = (count_q == (P_TAG_W+1)'(0));
    assign o_rob_full           = (count_q == p_rob_depth_cnt);

    // 6-port ROB completed-value read for ID operand bypass
    assign o_rob_rdone0 = rob_valid_q[i_rob_rtag0] && rob_done_q[i_rob_rtag0];
    assign o_rob_rdata0 = rob_data_q[i_rob_rtag0];
    assign o_rob_rdone1 = rob_valid_q[i_rob_rtag1] && rob_done_q[i_rob_rtag1];
    assign o_rob_rdata1 = rob_data_q[i_rob_rtag1];
    assign o_rob_rdone2 = rob_valid_q[i_rob_rtag2] && rob_done_q[i_rob_rtag2];
    assign o_rob_rdata2 = rob_data_q[i_rob_rtag2];
    assign o_rob_rdone3 = rob_valid_q[i_rob_rtag3] && rob_done_q[i_rob_rtag3];
    assign o_rob_rdata3 = rob_data_q[i_rob_rtag3];
    assign o_rob_rdone4 = rob_valid_q[i_rob_rtag4] && rob_done_q[i_rob_rtag4];
    assign o_rob_rdata4 = rob_data_q[i_rob_rtag4];
    assign o_rob_rdone5 = rob_valid_q[i_rob_rtag5] && rob_done_q[i_rob_rtag5];
    assign o_rob_rdata5 = rob_data_q[i_rob_rtag5];

    // ========================================================================
    // Surviving Producer Recovery for Scoreboard on br_mispred
    // Balanced binary-tree priority encoder over two wrapped ranges:
    //   Group LT (e < head_q) is strictly younger than Group GE (e >= head_q).
    //   Within each group, higher physical index is younger.
    // ========================================================================
    logic [P_ROB_DEPTH-1:0] surv_cand;
    logic [P_ROB_DEPTH-1:0] surv_cand_lt;
    logic [P_ROB_DEPTH-1:0] surv_cand_ge;

    generate
        for (g_idx = 0; g_idx < P_ROB_DEPTH; g_idx = g_idx + 1) begin : g_surv_cand
            assign surv_cand[g_idx]    = rob_valid_q[g_idx] && (!entry_younger_than_br[g_idx]) && rob_rd_we_q[g_idx];
            assign surv_cand_lt[g_idx] = surv_cand[g_idx] && (!head_ge_mask_q[g_idx]);
            assign surv_cand_ge[g_idx] = surv_cand[g_idx] && head_ge_mask_q[g_idx];
        end
    endgenerate

    genvar g_sr;
    generate
        for (g_sr = 1; g_sr < 32; g_sr = g_sr + 1) begin : g_surv_reg
            localparam logic [4:0] p_sr_u5 = g_sr[4:0];

            logic               lt_root_v;
            logic               ge_root_v;
            logic [P_TAG_W-1:0] lt_root_t;
            logic [P_TAG_W-1:0] ge_root_t;

            always_comb begin
                logic [p_tree_n-1:0]         cur_lt_v;
                logic [p_tree_n-1:0]         nxt_lt_v;
                logic [p_tree_n-1:0]         cur_ge_v;
                logic [p_tree_n-1:0]         nxt_ge_v;
                logic [p_tree_n*P_TAG_W-1:0] cur_lt_t;
                logic [p_tree_n*P_TAG_W-1:0] nxt_lt_t;
                logic [p_tree_n*P_TAG_W-1:0] cur_ge_t;
                logic [p_tree_n*P_TAG_W-1:0] nxt_ge_t;
                logic                        rd_match;

                cur_lt_v = {p_tree_n{1'b0}};
                cur_ge_v = {p_tree_n{1'b0}};
                cur_lt_t = {(p_tree_n*P_TAG_W){1'b0}};
                cur_ge_t = {(p_tree_n*P_TAG_W){1'b0}};

                for (int i = 0; i < P_ROB_DEPTH; i = i + 1) begin
                    rd_match    = (rob_rd_q[i] == p_sr_u5);
                    cur_lt_v[i] = surv_cand_lt[i] && rd_match;
                    cur_ge_v[i] = surv_cand_ge[i] && rd_match;
                    cur_lt_t[i*P_TAG_W +: P_TAG_W] = i[P_TAG_W-1:0];
                    cur_ge_t[i*P_TAG_W +: P_TAG_W] = i[P_TAG_W-1:0];
                end

                for (int lvl = 1; lvl <= P_TAG_W; lvl = lvl + 1) begin
                    nxt_lt_v = {p_tree_n{1'b0}};
                    nxt_ge_v = {p_tree_n{1'b0}};
                    nxt_lt_t = {(p_tree_n*P_TAG_W){1'b0}};
                    nxt_ge_t = {(p_tree_n*P_TAG_W){1'b0}};
                    for (int nd = 0; nd < (p_tree_n >> lvl); nd = nd + 1) begin
                        nxt_lt_v[nd] = cur_lt_v[2*nd+1] || cur_lt_v[2*nd];
                        nxt_lt_t[nd*P_TAG_W +: P_TAG_W] = cur_lt_v[2*nd+1] ?
                            cur_lt_t[(2*nd+1)*P_TAG_W +: P_TAG_W] : cur_lt_t[(2*nd)*P_TAG_W +: P_TAG_W];
                        nxt_ge_v[nd] = cur_ge_v[2*nd+1] || cur_ge_v[2*nd];
                        nxt_ge_t[nd*P_TAG_W +: P_TAG_W] = cur_ge_v[2*nd+1] ?
                            cur_ge_t[(2*nd+1)*P_TAG_W +: P_TAG_W] : cur_ge_t[(2*nd)*P_TAG_W +: P_TAG_W];
                    end
                    cur_lt_v = nxt_lt_v;
                    cur_ge_v = nxt_ge_v;
                    cur_lt_t = nxt_lt_t;
                    cur_ge_t = nxt_ge_t;
                end

                lt_root_v = cur_lt_v[0];
                lt_root_t = cur_lt_t[0 +: P_TAG_W];
                ge_root_v = cur_ge_v[0];
                ge_root_t = cur_ge_t[0 +: P_TAG_W];
            end

            assign o_surv_busy[g_sr] = lt_root_v || ge_root_v;
            assign o_surv_tag[g_sr*P_TAG_W +: P_TAG_W] =
                lt_root_v ? lt_root_t :
                ge_root_v ? ge_root_t : P_TAG_W'(0);
        end
    endgenerate

    // Absorb unused signals for lint cleanliness
    logic unused_meta;
    assign unused_meta = unused_wb_rd_inputs ^ unused_br_age_co;

endmodule

`default_nettype wire
