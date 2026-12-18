`default_nettype none

// ============================================================================
// Module: p8_commit_wb
// Description: Lightweight In-Order Commit Ring / Mini-ROB and Completion
//              Writeback Handler for the 8-stage P8 core (pure RTL, 0 pragmas).
//              - Parameterized 2-wide (default, P_COMMIT_W=2) or 3-wide
//                allocation and in-order retirement.
//              - Parameterized completion inputs (default 3: ALU0 + MEM0 +
//                MUL/DIV/CSR, plus optional MEM1 / ALU1) + BRU done.
//              - Precise trap generation, Store Buffer commit/abort, and
//                branch mispredict rollback.
//              - FPGA area-optimized:
//                  * LVT + RAM32M Distributed RAM for rob_data (3W6R in 2W mode)
//                  * 2-banked (2W) or 4-banked (3W) 1W1R Distributed RAM for rob_pc
//                  * Single oldest-exception sidecar (exc_sc_*)
//                  * Zero keep-pragma shadow pointer/one-hot replicas
//                  * Optional P_ENABLE_ZMV / P_ENABLE_ID_BYPASS / P_ENABLE_COMB_SURV
// ============================================================================
module p8_commit_wb #(
    parameter int          P_ROB_DEPTH        = p8_pkg::p_rob_depth,
    parameter int          P_XLEN             = p8_pkg::p_xlen,
    parameter int          P_TAG_W            = p8_pkg::p_tag_w,
    parameter int          P_CAUSE_W          = 4,
    parameter bit          P_ENABLE_ZMV       = 1'b0,
    parameter bit          P_ENABLE_ID_BYPASS = 1'b1,
    parameter bit          P_ENABLE_COMB_SURV = 1'b0,
    parameter bit          P_ENABLE_ALU1_WB   = 1'b0,
    parameter bit          P_ENABLE_MEM1_WB   = 1'b0,
    parameter bit          P_ENABLE_SLOW_WB   = 1'b0,
    parameter int unsigned P_COMMIT_W         = 2,
    parameter int unsigned P_MAX_GPR_WP       = P_COMMIT_W
) (
    input  wire logic                       clk,
    input  wire logic                       rst_n,

    // ------------------------------------------------------------------------
    // Allocation Interface (from ID; lane 2 ignored when P_COMMIT_W==2)
    // ------------------------------------------------------------------------
    input  wire logic                       i_alloc0_valid,
    input  wire logic [P_XLEN-1:0]          i_alloc0_pc,
    input  wire logic                       i_alloc0_is_rvc,
    input  wire logic [4:0]                 i_alloc0_rd,
    input  wire logic                       i_alloc0_rd_we,
    input  wire logic                       i_alloc0_is_store,
    input  wire logic                       i_alloc0_is_serial,
    input  wire logic                       i_alloc0_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]       i_alloc0_exc_cause,
    input  wire logic [P_XLEN-1:0]          i_alloc0_tval,

    input  wire logic                       i_alloc1_valid,
    input  wire logic [P_XLEN-1:0]          i_alloc1_pc,
    input  wire logic                       i_alloc1_is_rvc,
    input  wire logic [4:0]                 i_alloc1_rd,
    input  wire logic                       i_alloc1_rd_we,
    input  wire logic                       i_alloc1_is_store,
    input  wire logic                       i_alloc1_is_serial,
    input  wire logic                       i_alloc1_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]       i_alloc1_exc_cause,
    input  wire logic [P_XLEN-1:0]          i_alloc1_tval,

    input  wire logic                       i_alloc2_valid,
    input  wire logic [P_XLEN-1:0]          i_alloc2_pc,
    input  wire logic                       i_alloc2_is_rvc,
    input  wire logic [4:0]                 i_alloc2_rd,
    input  wire logic                       i_alloc2_rd_we,
    input  wire logic                       i_alloc2_is_store,
    input  wire logic                       i_alloc2_is_serial,
    input  wire logic                       i_alloc2_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]       i_alloc2_exc_cause,
    input  wire logic [P_XLEN-1:0]          i_alloc2_tval,

    input  wire logic                       i_alloc_done0,
    input  wire logic [P_XLEN-1:0]          i_alloc_data0,
    input  wire logic                       i_alloc_done1,
    input  wire logic [P_XLEN-1:0]          i_alloc_data1,
    input  wire logic                       i_alloc_done2,
    input  wire logic [P_XLEN-1:0]          i_alloc_data2,

    output logic                            o_alloc0_ready,
    output logic                            o_alloc1_ready,
    output logic                            o_alloc2_ready,
    output logic [P_TAG_W-1:0]              o_alloc0_id,
    output logic [P_TAG_W-1:0]              o_alloc1_id,
    output logic [P_TAG_W-1:0]              o_alloc2_id,

    // ------------------------------------------------------------------------
    // Out-of-Order Completion Packets (ALU0 + MEM0 + SLOW; optional ALU1/MEM1)
    // ------------------------------------------------------------------------
    input  wire logic                       i_wb_alu0_valid,
    input  wire logic [P_TAG_W-1:0]         i_wb_alu0_tag,
    input  wire logic [4:0]                 i_wb_alu0_rd,
    input  wire logic                       i_wb_alu0_rd_we,
    input  wire logic [P_XLEN-1:0]          i_wb_alu0_data,
    input  wire logic                       i_wb_alu0_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]       i_wb_alu0_exc_cause,
    input  wire logic [P_XLEN-1:0]          i_wb_alu0_tval,
    output logic                            o_wb_alu0_ready,

    input  wire logic                       i_wb_alu1_valid,
    input  wire logic [P_TAG_W-1:0]         i_wb_alu1_tag,
    input  wire logic [4:0]                 i_wb_alu1_rd,
    input  wire logic                       i_wb_alu1_rd_we,
    input  wire logic [P_XLEN-1:0]          i_wb_alu1_data,
    input  wire logic                       i_wb_alu1_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]       i_wb_alu1_exc_cause,
    input  wire logic [P_XLEN-1:0]          i_wb_alu1_tval,
    output logic                            o_wb_alu1_ready,

    input  wire logic                       i_wb_mem0_valid,
    input  wire logic [P_TAG_W-1:0]         i_wb_mem0_tag,
    input  wire logic [4:0]                 i_wb_mem0_rd,
    input  wire logic                       i_wb_mem0_rd_we,
    input  wire logic [P_XLEN-1:0]          i_wb_mem0_data,
    input  wire logic                       i_wb_mem0_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]       i_wb_mem0_exc_cause,
    input  wire logic [P_XLEN-1:0]          i_wb_mem0_tval,
    output logic                            o_wb_mem0_ready,

    input  wire logic                       i_wb_mem1_valid,
    input  wire logic [P_TAG_W-1:0]         i_wb_mem1_tag,
    input  wire logic [4:0]                 i_wb_mem1_rd,
    input  wire logic                       i_wb_mem1_rd_we,
    input  wire logic [P_XLEN-1:0]          i_wb_mem1_data,
    input  wire logic                       i_wb_mem1_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]       i_wb_mem1_exc_cause,
    input  wire logic [P_XLEN-1:0]          i_wb_mem1_tval,
    output logic                            o_wb_mem1_ready,

    input  wire logic                       i_wb_slow_valid,
    input  wire logic [P_TAG_W-1:0]         i_wb_slow_tag,
    input  wire logic [4:0]                 i_wb_slow_rd,
    input  wire logic                       i_wb_slow_rd_we,
    input  wire logic [P_XLEN-1:0]          i_wb_slow_data,
    input  wire logic                       i_wb_slow_exc_valid,
    input  wire logic [P_CAUSE_W-1:0]       i_wb_slow_exc_cause,
    input  wire logic [P_XLEN-1:0]          i_wb_slow_tval,
    output logic                            o_wb_slow_ready,

    // Dedicated non-rd-writing BRU done-only completion port (zero contention)
    input  wire logic                       i_wb_bru_done_valid,
    input  wire logic [P_TAG_W-1:0]         i_wb_bru_done_tag,

    // ------------------------------------------------------------------------
    // Branch Mispredict Partial Rollback
    // ------------------------------------------------------------------------
    input  wire logic                       i_br_mispred,
    input  wire logic [P_TAG_W-1:0]         i_br_tag,
    input  wire logic                       i_sys_flush,

    // ------------------------------------------------------------------------
    // External CLINT Interrupt Request
    // ------------------------------------------------------------------------
    input  wire logic                       i_irq_valid,
    input  wire logic [P_CAUSE_W-1:0]       i_irq_cause,
    input  wire logic                       i_irq_hold,

    // ------------------------------------------------------------------------
    // GPR Writeback Ports (registered; lane 2 tied to 0 when P_COMMIT_W==2)
    // ------------------------------------------------------------------------
    output logic                            o_gpr_we0,
    output logic [4:0]                      o_gpr_waddr0,
    output logic [P_XLEN-1:0]               o_gpr_wdata0,

    output logic                            o_gpr_we1,
    output logic [4:0]                      o_gpr_waddr1,
    output logic [P_XLEN-1:0]               o_gpr_wdata1,

    output logic                            o_gpr_we2,
    output logic [4:0]                      o_gpr_waddr2,
    output logic [P_XLEN-1:0]               o_gpr_wdata2,

    // ------------------------------------------------------------------------
    // Scoreboard Release Ports (aligned with GPR WB)
    // ------------------------------------------------------------------------
    output logic                            o_sb_rel_valid0,
    output logic [P_TAG_W-1:0]              o_sb_rel_tag0,
    output logic [4:0]                      o_sb_rel_rd0,

    output logic                            o_sb_rel_valid1,
    output logic [P_TAG_W-1:0]              o_sb_rel_tag1,
    output logic [4:0]                      o_sb_rel_rd1,

    output logic                            o_sb_rel_valid2,
    output logic [P_TAG_W-1:0]              o_sb_rel_tag2,
    output logic [4:0]                      o_sb_rel_rd2,

    // ------------------------------------------------------------------------
    // Precise Trap Output (compatible with clint.sv)
    // ------------------------------------------------------------------------
    output logic                            o_trap_valid,
    output logic [P_XLEN-1:0]               o_trap_pc,
    output logic [P_XLEN-1:0]               o_trap_cause,
    output logic [P_XLEN-1:0]               o_trap_tval,
    output logic                            o_trap_is_rvc,
    output logic                            o_full_flush,

    // ------------------------------------------------------------------------
    // Store Buffer Commit & Speculative Store Abort Interface
    // ------------------------------------------------------------------------
    output logic                            o_sbuf_commit_valid,
    output logic [P_TAG_W-1:0]              o_sbuf_commit_id,
    output logic                            o_sbuf_commit1_valid,
    output logic [P_TAG_W-1:0]              o_sbuf_commit1_id,
    output logic                            o_sbuf_commit2_valid,
    output logic [P_TAG_W-1:0]              o_sbuf_commit2_id,
    output logic                            o_sbuf_abort_all,
    output logic                            o_sbuf_abort_younger,
    output logic [P_TAG_W-1:0]              o_sbuf_abort_tag,

    // ------------------------------------------------------------------------
    // Retirement & ROB Status Telemetry
    // ------------------------------------------------------------------------
    output logic [1:0]                      o_retire_cnt,
    output logic [P_TAG_W-1:0]              o_rob_head_id,
    output logic                            o_rob_empty,
    output logic                            o_rob_full,

    // ROB completed-value read for IS/ID operand bypass (4 active in 2W mode)
    input  wire logic [P_TAG_W-1:0]         i_rob_rtag0,
    input  wire logic [P_TAG_W-1:0]         i_rob_rtag1,
    input  wire logic [P_TAG_W-1:0]         i_rob_rtag2,
    input  wire logic [P_TAG_W-1:0]         i_rob_rtag3,
    input  wire logic [P_TAG_W-1:0]         i_rob_rtag4,
    input  wire logic [P_TAG_W-1:0]         i_rob_rtag5,
    output logic                            o_rob_rdone0,
    output logic [P_XLEN-1:0]               o_rob_rdata0,
    output logic                            o_rob_rdone1,
    output logic [P_XLEN-1:0]               o_rob_rdata1,
    output logic                            o_rob_rdone2,
    output logic [P_XLEN-1:0]               o_rob_rdata2,
    output logic                            o_rob_rdone3,
    output logic [P_XLEN-1:0]               o_rob_rdata3,
    output logic                            o_rob_rdone4,
    output logic [P_XLEN-1:0]               o_rob_rdata4,
    output logic                            o_rob_rdone5,
    output logic [P_XLEN-1:0]               o_rob_rdata5,

    // ID-stage ROB done query (4 active in 2W mode)
    input  wire logic [P_TAG_W-1:0]         i_rob_done_rtag0,
    input  wire logic [P_TAG_W-1:0]         i_rob_done_rtag1,
    input  wire logic [P_TAG_W-1:0]         i_rob_done_rtag2,
    input  wire logic [P_TAG_W-1:0]         i_rob_done_rtag3,
    input  wire logic [P_TAG_W-1:0]         i_rob_done_rtag4,
    input  wire logic [P_TAG_W-1:0]         i_rob_done_rtag5,
    output logic                            o_rob_id_rdone0,
    output logic                            o_rob_id_rdone1,
    output logic                            o_rob_id_rdone2,
    output logic                            o_rob_id_rdone3,
    output logic                            o_rob_id_rdone4,
    output logic                            o_rob_id_rdone5,

    // Surviving producer recovery for Scoreboard on br_mispred
    output logic [31:1]                     o_surv_busy,
    output logic [32*P_TAG_W-1:P_TAG_W]     o_surv_tag,

    // Sequential 3-wide ROB-walk recovery replay for Scoreboard (P_ENABLE_COMB_SURV=0)
    output logic                            o_br_recov_busy,
    output logic                            o_sb_recov_valid,
    output logic [4:0]                      o_sb_recov_rd,
    output logic [P_TAG_W-1:0]              o_sb_recov_tag,
    output logic                            o_sb_recov_valid1,
    output logic [4:0]                      o_sb_recov_rd1,
    output logic [P_TAG_W-1:0]              o_sb_recov_tag1,
    output logic                            o_sb_recov_valid2,
    output logic [4:0]                      o_sb_recov_rd2,
    output logic [P_TAG_W-1:0]              o_sb_recov_tag2
);

    // ========================================================================
    // Local Parameters (requires power-of-2 P_ROB_DEPTH == (1 << P_TAG_W))
    // ========================================================================
    localparam logic [P_TAG_W:0] p_rob_depth_cnt = (P_TAG_W+1)'(P_ROB_DEPTH);
    localparam bit               p_has_c2        = (P_COMMIT_W >= 3);
    localparam int               p_wb_idx_mem0   = P_ENABLE_SLOW_WB ? 1 : 0;
    localparam int               p_wb_idx_alu0   = P_ENABLE_SLOW_WB ? 2 : 1;
    localparam int               p_wb_idx_mem1   = p_wb_idx_alu0 + 1;
    localparam int               p_wb_idx_alu1   = p_wb_idx_mem1 + (P_ENABLE_MEM1_WB ? 1 : 0);
    localparam int               p_num_wb_src    = 2
                                                 + (P_ENABLE_SLOW_WB ? 1 : 0)
                                                 + (P_ENABLE_MEM1_WB ? 1 : 0)
                                                 + (P_ENABLE_ALU1_WB ? 1 : 0);
    localparam int               p_zmv_wp        = p_has_c2 ? 3 : 2;
    localparam int               p_num_data_wp   = P_ENABLE_ZMV ? (p_num_wb_src + p_zmv_wp) : p_num_wb_src;
    localparam int               p_lvt_w         = (p_num_data_wp > 4) ? 3 : (p_num_data_wp > 2) ? 2 : 1;
    localparam bit               p_compact_gpr_2w = p_has_c2 && (P_MAX_GPR_WP <= 2);
    localparam bit               p_use_ram_meta   = (!P_ENABLE_COMB_SURV) && p_has_c2;
    localparam int               p_num_rgrps      = P_ENABLE_ID_BYPASS ? (p_has_c2 ? 3 : 2) : 1;
    localparam int               p_num_id_rgrps   = P_ENABLE_ID_BYPASS ? (p_has_c2 ? 2 : 1) : 0;
    localparam int               p_num_data_rp    = p_compact_gpr_2w ? (2 + p_num_id_rgrps * 3) : (p_num_rgrps * 3);
    localparam int               p_pc_banks       = p_has_c2 ? 4 : 2;
    localparam int               p_pc_bank_depth  = P_ROB_DEPTH / p_pc_banks;
    localparam int               p_pc_bank_aw     = P_TAG_W - (p_has_c2 ? 2 : 1);
    localparam int               p_pc_comp_w      = (P_XLEN == 64) ? 38 : (P_XLEN - 1);

    // ========================================================================
    // Compact ROB Control & Small Metadata State (Zero shadow replicas)
    // ========================================================================
    logic [P_ROB_DEPTH-1:0]  rob_valid_q;
    logic [P_ROB_DEPTH-1:0]  rob_done_q;
    logic [P_ROB_DEPTH-1:0]  rob_is_rvc_q;
    logic [P_ROB_DEPTH-1:0]  rob_rd_we_q;
    logic [P_ROB_DEPTH-1:0]  rob_is_store_q;
    logic [P_ROB_DEPTH-1:0]  rob_is_serial_q;
    logic [4:0]              rob_rd_q       [0:P_ROB_DEPTH-1];
    logic [p_lvt_w-1:0]      rob_data_lvt_q [0:P_ROB_DEPTH-1];
    logic [1:0]              pc_lvt_q       [0:P_ROB_DEPTH-1];

    logic                    br_recov_active_q;
    logic [P_TAG_W-1:0]      br_recov_ptr_q;
    logic [P_TAG_W-1:0]      br_recov_end_q;
    logic                    br_recov_busy_w;

    assign br_recov_busy_w = (!P_ENABLE_COMB_SURV) && br_recov_active_q;

    // Single Oldest-Exception Sidecar Register (replaces per-entry tval/cause)
    logic                    exc_sc_valid_q;
    logic [P_TAG_W-1:0]      exc_sc_tag_q;
    logic [P_CAUSE_W-1:0]    exc_sc_cause_q;
    logic [P_XLEN-1:0]       exc_sc_tval_q;

    // Primary pointers & count (power-of-2 wrap arithmetic)
    // Pre-register head_p1_q, head_p2_q, head_oh0_q, head_ge_mask_q to cut
    // head_q_reg fanout and eliminate combinational head_q adders/decoders/comparators.
    logic [P_TAG_W-1:0]      head_q;
    logic [P_TAG_W-1:0]      head_p1_q;
    logic [P_TAG_W-1:0]      head_p2_q;
    logic [P_ROB_DEPTH-1:0]  head_oh0_q;
    logic [P_ROB_DEPTH-1:0]  head_ge_mask_q;
    logic [P_TAG_W-1:0]      tail_q;
    logic [P_TAG_W:0]        count_q;

    logic [P_TAG_W-1:0]      head_p1;
    logic [P_TAG_W-1:0]      head_p2;
    logic [P_TAG_W-1:0]      head_p3;
    logic [P_TAG_W-1:0]      tail_p1;
    logic [P_TAG_W-1:0]      tail_p2;
    logic [P_TAG_W-1:0]      tail_p3;
    logic [P_TAG_W-1:0]      br_tag_p1;

    assign head_p1   = head_p1_q;
    assign head_p2   = head_p2_q;
    assign head_p3   = head_p2_q + P_TAG_W'(1);
    assign tail_p1   = tail_q + P_TAG_W'(1);
    assign tail_p2   = tail_q + P_TAG_W'(2);
    assign tail_p3   = tail_q + P_TAG_W'(3);
    assign br_tag_p1 = i_br_tag + P_TAG_W'(1);

    // Registered outputs
    logic                    gpr_we0_q;
    logic [4:0]              gpr_waddr0_q;
    logic [P_XLEN-1:0]       gpr_wdata0_q;
    logic                    gpr_we1_q;
    logic [4:0]              gpr_waddr1_q;
    logic [P_XLEN-1:0]       gpr_wdata1_q;

    logic                    sb_rel_valid0_q;
    logic [P_TAG_W-1:0]      sb_rel_tag0_q;
    logic [4:0]              sb_rel_rd0_q;
    logic                    sb_rel_valid1_q;
    logic [P_TAG_W-1:0]      sb_rel_tag1_q;
    logic [4:0]              sb_rel_rd1_q;

    logic                    trap_valid_q;
    logic [p_pc_comp_w-1:0]  trap_pc_q;
    logic                    trap_cause_irq_q;
    logic [P_CAUSE_W-1:0]    trap_cause_code_q;
    logic [P_XLEN-1:0]       trap_tval_q;
    logic                    trap_is_rvc_q;
    logic                    full_flush_q;

    logic                    sbuf_commit_valid_q;
    logic [P_TAG_W-1:0]      sbuf_commit_id_q;
    logic                    sbuf_commit1_valid_q;
    logic [P_TAG_W-1:0]      sbuf_commit1_id_q;
    logic                    sbuf_abort_all_q;
    logic                    sbuf_abort_younger_q;
    logic [P_TAG_W-1:0]      sbuf_abort_tag_q;

    logic [1:0]              retire_cnt_q;

    // ========================================================================
    // Head-Window Metadata Read
    // ========================================================================
    logic       h0_valid;
    logic       h0_done;
    logic       h0_exc_valid;
    logic       h0_is_store;
    logic       h0_is_serial;
    logic       h0_is_rvc;
    logic       h0_rd_we;
    logic [4:0] h0_rd;

    logic       h1_valid;
    logic       h1_done;
    logic       h1_exc_valid;
    logic       h1_is_store;
    logic       h1_is_serial;
    logic       h1_rd_we;
    logic [4:0] h1_rd;

    logic       h2_valid;
    logic       h2_done;
    logic       h2_exc_valid;
    logic       h2_is_store;
    logic       h2_is_serial;
    logic       h2_rd_we;
    logic [4:0] h2_rd;

    assign h0_valid     = rob_valid_q[head_q];
    assign h0_done      = rob_done_q[head_q];
    assign h0_exc_valid = exc_sc_valid_q && (exc_sc_tag_q == head_q);

    assign h1_valid     = rob_valid_q[head_p1];
    assign h1_done      = rob_done_q[head_p1];
    assign h1_exc_valid = exc_sc_valid_q && (exc_sc_tag_q == head_p1);

    assign h2_valid     = p_has_c2 ? rob_valid_q[head_p2] : 1'b0;
    assign h2_done      = p_has_c2 ? rob_done_q[head_p2]  : 1'b0;
    assign h2_exc_valid = p_has_c2 && exc_sc_valid_q && (exc_sc_tag_q == head_p2);

    // Shared 3-port metadata read addresses (commit vs sequential branch recovery)
    logic [P_TAG_W-1:0] meta_rptr0;
    logic [P_TAG_W-1:0] meta_rptr1;
    logic [P_TAG_W-1:0] meta_rptr2;
    logic               meta_r0_is_rvc;
    logic               meta_r0_is_store;
    logic               meta_r0_is_serial;
    logic               meta_r0_rd_we;
    logic [4:0]         meta_r0_rd;
    logic               meta_r1_is_store;
    logic               meta_r1_is_serial;
    logic               meta_r1_rd_we;
    logic [4:0]         meta_r1_rd;
    logic               meta_r2_is_store;
    logic               meta_r2_is_serial;
    logic               meta_r2_rd_we;
    logic [4:0]         meta_r2_rd;

    assign meta_rptr0 = br_recov_busy_w ? br_recov_ptr_q                    : head_q;
    assign meta_rptr1 = br_recov_busy_w ? (br_recov_ptr_q + P_TAG_W'(1))    : head_p1;
    assign meta_rptr2 = br_recov_busy_w ? (br_recov_ptr_q + P_TAG_W'(2))    : head_p2;

    assign h0_is_rvc    = meta_r0_is_rvc;
    assign h0_is_store  = meta_r0_is_store;
    assign h0_is_serial = meta_r0_is_serial;
    assign h0_rd_we     = meta_r0_rd_we;
    assign h0_rd        = meta_r0_rd;

    assign h1_is_store  = meta_r1_is_store;
    assign h1_is_serial = meta_r1_is_serial;
    assign h1_rd_we     = meta_r1_rd_we;
    assign h1_rd        = meta_r1_rd;

    assign h2_is_store  = p_has_c2 ? meta_r2_is_store  : 1'b0;
    assign h2_is_serial = p_has_c2 ? meta_r2_is_serial : 1'b0;
    assign h2_rd_we     = p_has_c2 ? meta_r2_rd_we     : 1'b0;
    assign h2_rd        = p_has_c2 ? meta_r2_rd        : 5'd0;

    // ========================================================================
    // Precise Trap & In-Order Retirement Decision
    // ========================================================================
    logic trap_exc_fire;
    logic trap_irq_fire;
    logic trap_fire;
    logic br_rollback_fire;

    assign trap_exc_fire    = !br_recov_busy_w && h0_done && h0_exc_valid;
    assign trap_irq_fire    = !br_recov_busy_w && h0_done && !h0_exc_valid && !h0_is_serial && i_irq_valid && !i_irq_hold;
    assign trap_fire        = trap_exc_fire || trap_irq_fire;
    assign br_rollback_fire = i_br_mispred && !trap_fire;

    logic       h0_writes_gpr;
    logic       h1_writes_gpr;
    logic       h2_writes_gpr;
    assign h0_writes_gpr = h0_rd_we && (h0_rd != 5'd0);
    assign h1_writes_gpr = h1_rd_we && (h1_rd != 5'd0);
    assign h2_writes_gpr = p_has_c2 && h2_rd_we && (h2_rd != 5'd0);

    logic       retire0_fire;
    logic       retire1_fire;
    logic       retire2_fire;
    logic [1:0] retire_cnt_c;

    assign retire0_fire = !trap_fire && !br_rollback_fire && !br_recov_busy_w && h0_done;
    assign retire1_fire = retire0_fire && !i_sys_flush && !h0_is_serial
                       && h1_done && !h1_exc_valid && !h1_is_serial;
    assign retire2_fire = p_has_c2 && retire1_fire && h2_done && !h2_exc_valid && !h2_is_serial
                       && !(p_compact_gpr_2w && h0_writes_gpr && h1_writes_gpr && h2_writes_gpr);

    // 2-write-port GPR compaction selectors (when p_compact_gpr_2w = 1)
    logic               gpr0_sel_h1;
    logic               gpr0_sel_h2;
    logic               gpr1_sel_h2;
    logic [P_TAG_W-1:0] gpr0_raddr;
    logic [P_TAG_W-1:0] gpr1_raddr;

    assign gpr0_sel_h1 = !h0_writes_gpr && h1_writes_gpr;
    assign gpr0_sel_h2 = !h0_writes_gpr && !h1_writes_gpr && h2_writes_gpr;
    assign gpr1_sel_h2 = h2_writes_gpr && (h0_writes_gpr ^ h1_writes_gpr);
    assign gpr0_raddr  = gpr0_sel_h2 ? head_p2 : (gpr0_sel_h1 ? head_p1 : head_q);
    assign gpr1_raddr  = gpr1_sel_h2 ? head_p2 : head_p1;

    assign retire_cnt_c = retire2_fire ? 2'd3 :
                          retire1_fire ? 2'd2 :
                          retire0_fire ? 2'd1 : 2'd0;

    // ========================================================================
    // Branch-Mispredict Age Comparison (power-of-2 wrap)
    // ========================================================================
    logic [P_TAG_W-1:0]     br_age;
    logic                   br_ge_h;
    logic [P_ROB_DEPTH-1:0] entry_younger_than_br;

    assign br_ge_h = (i_br_tag >= head_q);
    assign br_age  = i_br_tag - head_q;

    genvar g_idx;
    generate
        for (g_idx = 0; g_idx < P_ROB_DEPTH; g_idx = g_idx + 1) begin : g_age_cmp
            localparam logic [P_TAG_W-1:0] p_idx_tag = g_idx[P_TAG_W-1:0];
            logic idx_ge_h;
            logic idx_gt_br;
            assign idx_ge_h = head_ge_mask_q[g_idx];
            if (g_idx == 0) begin : g_gt_zero
                assign idx_gt_br = 1'b0;
            end
            else begin : g_gt_pos
                assign idx_gt_br = (p_idx_tag > i_br_tag);
            end
            assign entry_younger_than_br[g_idx] =
                (br_ge_h == idx_ge_h) ? idx_gt_br : br_ge_h;
        end
    endgenerate

    // ========================================================================
    // Allocation Readiness & Handshake (2W or 3W)
    // ========================================================================
    logic [P_TAG_W:0] free_slots;
    assign free_slots     = p_rob_depth_cnt - count_q;
    assign o_alloc0_ready = !i_br_mispred && !br_recov_busy_w && (free_slots >= (P_TAG_W+1)'(1));
    assign o_alloc1_ready = !i_br_mispred && !br_recov_busy_w && (free_slots >= (P_TAG_W+1)'(2));
    assign o_alloc2_ready = p_has_c2 && !i_br_mispred && !br_recov_busy_w && (free_slots >= (P_TAG_W+1)'(3));

    assign o_alloc0_id = tail_q;
    assign o_alloc1_id = tail_p1;
    assign o_alloc2_id = p_has_c2 ? tail_p2 : {P_TAG_W{1'b0}};

    logic       alloc0_fire;
    logic       alloc1_fire;
    logic       alloc2_fire;
    logic [1:0] alloc_cnt_c;

    assign alloc0_fire = !trap_fire && !i_sys_flush && i_alloc0_valid && o_alloc0_ready;
    assign alloc1_fire = alloc0_fire && i_alloc1_valid && o_alloc1_ready;
    assign alloc2_fire = p_has_c2 && alloc1_fire && i_alloc2_valid && o_alloc2_ready;

    assign alloc_cnt_c = alloc2_fire ? 2'd3 :
                         alloc1_fire ? 2'd2 :
                         alloc0_fire ? 2'd1 : 2'd0;

    // ========================================================================
    // Out-of-Order Completion Inputs (0:SLOW, 1:MEM0, 2:ALU0, [MEM1], [ALU1])
    // ========================================================================
    logic [p_num_wb_src-1:0] wb_valid;
    logic [p_num_wb_src-1:0] wb_exc_valid;
    logic [P_TAG_W-1:0]      wb_tag       [0:p_num_wb_src-1];
    logic [P_XLEN-1:0]       wb_data      [0:p_num_wb_src-1];
    logic [P_CAUSE_W-1:0]    wb_exc_cause [0:p_num_wb_src-1];
    logic [P_XLEN-1:0]       wb_tval      [0:p_num_wb_src-1];

    generate
        if (P_ENABLE_SLOW_WB) begin : g_wb_slow_on
            assign wb_valid[0]     = i_wb_slow_valid;
            assign wb_tag[0]       = i_wb_slow_tag;
            assign wb_data[0]      = i_wb_slow_data;
            assign wb_exc_valid[0] = i_wb_slow_exc_valid;
            assign wb_exc_cause[0] = i_wb_slow_exc_cause;
            assign wb_tval[0]      = i_wb_slow_tval;
        end
        else begin : g_wb_slow_off
            logic unused_wb_slow;
            assign unused_wb_slow = i_wb_slow_valid ^ (^i_wb_slow_tag) ^ (^i_wb_slow_data)
                                  ^ i_wb_slow_exc_valid ^ (^i_wb_slow_exc_cause) ^ (^i_wb_slow_tval);
        end
    endgenerate

    assign wb_valid[p_wb_idx_mem0]     = i_wb_mem0_valid;
    assign wb_tag[p_wb_idx_mem0]       = i_wb_mem0_tag;
    assign wb_data[p_wb_idx_mem0]      = i_wb_mem0_data;
    assign wb_exc_valid[p_wb_idx_mem0] = i_wb_mem0_exc_valid;
    assign wb_exc_cause[p_wb_idx_mem0] = i_wb_mem0_exc_cause;
    assign wb_tval[p_wb_idx_mem0]      = i_wb_mem0_tval;

    assign wb_valid[p_wb_idx_alu0]     = i_wb_alu0_valid;
    assign wb_tag[p_wb_idx_alu0]       = i_wb_alu0_tag;
    assign wb_data[p_wb_idx_alu0]      = i_wb_alu0_data;
    assign wb_exc_valid[p_wb_idx_alu0] = i_wb_alu0_exc_valid;
    assign wb_exc_cause[p_wb_idx_alu0] = i_wb_alu0_exc_cause;
    assign wb_tval[p_wb_idx_alu0]      = i_wb_alu0_tval;

    generate
        if (P_ENABLE_MEM1_WB) begin : g_wb_mem1_on
            assign wb_valid[p_wb_idx_mem1]     = i_wb_mem1_valid;
            assign wb_tag[p_wb_idx_mem1]       = i_wb_mem1_tag;
            assign wb_data[p_wb_idx_mem1]      = i_wb_mem1_data;
            assign wb_exc_valid[p_wb_idx_mem1] = i_wb_mem1_exc_valid;
            assign wb_exc_cause[p_wb_idx_mem1] = i_wb_mem1_exc_cause;
            assign wb_tval[p_wb_idx_mem1]      = i_wb_mem1_tval;
        end
        if (P_ENABLE_ALU1_WB) begin : g_wb_alu1_on
            assign wb_valid[p_wb_idx_alu1]     = i_wb_alu1_valid;
            assign wb_tag[p_wb_idx_alu1]       = i_wb_alu1_tag;
            assign wb_data[p_wb_idx_alu1]      = i_wb_alu1_data;
            assign wb_exc_valid[p_wb_idx_alu1] = i_wb_alu1_exc_valid;
            assign wb_exc_cause[p_wb_idx_alu1] = i_wb_alu1_exc_cause;
            assign wb_tval[p_wb_idx_alu1]      = i_wb_alu1_tval;
        end
    endgenerate

    assign o_wb_slow_ready = 1'b1;
    assign o_wb_mem0_ready = 1'b1;
    assign o_wb_mem1_ready = 1'b1;
    assign o_wb_alu0_ready = 1'b1;
    assign o_wb_alu1_ready = 1'b1;

    // ========================================================================
    // 2-Banked (2W) or 3-Direct-Bank LVT (3W) 1W1R Distributed RAM for rob_pc
    // ========================================================================
    logic [p_pc_comp_w-1:0] h0_pc_comp;
    logic                   h0_pc_is_rvc;
    logic [P_XLEN-1:0]      h0_pc;

    generate
        if (p_has_c2) begin : g_pc_3bank_lvt
            logic [p_pc_comp_w:0] pc_mem0 [0:P_ROB_DEPTH-1];
            logic [p_pc_comp_w:0] pc_mem1 [0:P_ROB_DEPTH-1];
            logic [p_pc_comp_w:0] pc_mem2 [0:P_ROB_DEPTH-1];

            always_ff @(posedge clk) begin
                if (alloc0_fire) pc_mem0[tail_q]  <= {i_alloc0_is_rvc, i_alloc0_pc[p_pc_comp_w:1]};
                if (alloc1_fire) pc_mem1[tail_p1] <= {i_alloc1_is_rvc, i_alloc1_pc[p_pc_comp_w:1]};
                if (alloc2_fire) pc_mem2[tail_p2] <= {i_alloc2_is_rvc, i_alloc2_pc[p_pc_comp_w:1]};
            end

            logic [1:0]           h0_pc_sel;
            logic [p_pc_comp_w:0] h0_pc_rvc_raw;
            assign h0_pc_sel = pc_lvt_q[head_q];
            always_comb begin
                case (h0_pc_sel)
                    2'd0:    h0_pc_rvc_raw = pc_mem0[head_q];
                    2'd1:    h0_pc_rvc_raw = pc_mem1[head_q];
                    default: h0_pc_rvc_raw = pc_mem2[head_q];
                endcase
            end
            assign h0_pc_comp    = h0_pc_rvc_raw[p_pc_comp_w-1:0];
            assign h0_pc_is_rvc  = h0_pc_rvc_raw[p_pc_comp_w];
            assign h0_pc         = {{(P_XLEN - p_pc_comp_w - 1){h0_pc_comp[p_pc_comp_w-1]}}, h0_pc_comp, 1'b0};
        end
        else begin : g_pc_2bank
            logic [P_XLEN-1:0] h0_pc_bank [0:1];

            for (genvar g_pb = 0; g_pb < 2; g_pb = g_pb + 1) begin : g_pc_bank
                localparam logic p_bank_id = g_pb[0];
                logic [P_XLEN-1:0]       pc_mem [0:p_pc_bank_depth-1];
                logic                    b_we;
                logic [p_pc_bank_aw-1:0] b_waddr;
                logic [P_XLEN-1:0]       b_wdata;

                always_comb begin
                    b_we    = 1'b0;
                    b_waddr = '0;
                    b_wdata = '0;
                    if (alloc0_fire && (tail_q[0] == p_bank_id)) begin
                        b_we    = 1'b1;
                        b_waddr = tail_q[P_TAG_W-1:1];
                        b_wdata = i_alloc0_pc;
                    end
                    else if (alloc1_fire && (tail_p1[0] == p_bank_id)) begin
                        b_we    = 1'b1;
                        b_waddr = tail_p1[P_TAG_W-1:1];
                        b_wdata = i_alloc1_pc;
                    end
                end

                always_ff @(posedge clk) begin
                    if (b_we) begin
                        pc_mem[b_waddr] <= b_wdata;
                    end
                end

                assign h0_pc_bank[g_pb] = pc_mem[head_q[P_TAG_W-1:1]];
            end

            assign h0_pc        = head_q[0] ? h0_pc_bank[1] : h0_pc_bank[0];
            assign h0_pc_comp   = h0_pc[p_pc_comp_w:1];
            assign h0_pc_is_rvc = 1'b0;
        end
    endgenerate

    // ========================================================================
    // Small ROB Metadata: 3-Bank 1W3R RAM32M (reusing pc_lvt_q) or FF fallback
    // ========================================================================
    generate
        if (p_use_ram_meta) begin : g_meta_ram32m
            logic [6:0] meta_mem0 [0:P_ROB_DEPTH-1];
            logic [6:0] meta_mem1 [0:P_ROB_DEPTH-1];
            logic [6:0] meta_mem2 [0:P_ROB_DEPTH-1];
            logic [4:0] alloc0_eff_rd;
            logic [4:0] alloc1_eff_rd;
            logic [4:0] alloc2_eff_rd;

            assign alloc0_eff_rd = i_alloc0_rd_we ? i_alloc0_rd : 5'd0;
            assign alloc1_eff_rd = i_alloc1_rd_we ? i_alloc1_rd : 5'd0;
            assign alloc2_eff_rd = i_alloc2_rd_we ? i_alloc2_rd : 5'd0;

            always_ff @(posedge clk) begin
                if (alloc0_fire) meta_mem0[tail_q]  <= {i_alloc0_is_store, i_alloc0_is_serial, alloc0_eff_rd};
                if (alloc1_fire) meta_mem1[tail_p1] <= {i_alloc1_is_store, i_alloc1_is_serial, alloc1_eff_rd};
                if (alloc2_fire) meta_mem2[tail_p2] <= {i_alloc2_is_store, i_alloc2_is_serial, alloc2_eff_rd};
            end

            logic [1:0] meta_sel0, meta_sel1, meta_sel2;
            logic [6:0] meta_d0,   meta_d1,   meta_d2;
            assign meta_sel0 = pc_lvt_q[meta_rptr0];
            assign meta_sel1 = pc_lvt_q[meta_rptr1];
            assign meta_sel2 = pc_lvt_q[meta_rptr2];

            always_comb begin
                case (meta_sel0)
                    2'd0:    meta_d0 = meta_mem0[meta_rptr0];
                    2'd1:    meta_d0 = meta_mem1[meta_rptr0];
                    default: meta_d0 = meta_mem2[meta_rptr0];
                endcase
                case (meta_sel1)
                    2'd0:    meta_d1 = meta_mem0[meta_rptr1];
                    2'd1:    meta_d1 = meta_mem1[meta_rptr1];
                    default: meta_d1 = meta_mem2[meta_rptr1];
                endcase
                case (meta_sel2)
                    2'd0:    meta_d2 = meta_mem0[meta_rptr2];
                    2'd1:    meta_d2 = meta_mem1[meta_rptr2];
                    default: meta_d2 = meta_mem2[meta_rptr2];
                endcase
            end

            assign meta_r0_is_rvc = h0_pc_is_rvc;
            assign {meta_r0_is_store, meta_r0_is_serial, meta_r0_rd} = meta_d0;
            assign {meta_r1_is_store, meta_r1_is_serial, meta_r1_rd} = meta_d1;
            assign {meta_r2_is_store, meta_r2_is_serial, meta_r2_rd} = meta_d2;
            assign meta_r0_rd_we = (meta_r0_rd != 5'd0);
            assign meta_r1_rd_we = (meta_r1_rd != 5'd0);
            assign meta_r2_rd_we = (meta_r2_rd != 5'd0);
        end
        else begin : g_meta_ff_rd
            assign meta_r0_is_rvc    = rob_is_rvc_q[meta_rptr0];
            assign meta_r0_is_store  = rob_is_store_q[meta_rptr0];
            assign meta_r0_is_serial = rob_is_serial_q[meta_rptr0];
            assign meta_r0_rd_we     = rob_rd_we_q[meta_rptr0];
            assign meta_r0_rd        = rob_rd_q[meta_rptr0];

            assign meta_r1_is_store  = rob_is_store_q[meta_rptr1];
            assign meta_r1_is_serial = rob_is_serial_q[meta_rptr1];
            assign meta_r1_rd_we     = rob_rd_we_q[meta_rptr1];
            assign meta_r1_rd        = rob_rd_q[meta_rptr1];

            assign meta_r2_is_store  = p_has_c2 ? rob_is_store_q[meta_rptr2]  : 1'b0;
            assign meta_r2_is_serial = p_has_c2 ? rob_is_serial_q[meta_rptr2] : 1'b0;
            assign meta_r2_rd_we     = p_has_c2 ? rob_rd_we_q[meta_rptr2]     : 1'b0;
            assign meta_r2_rd        = p_has_c2 ? rob_rd_q[meta_rptr2]        : 5'd0;
        end
    endgenerate

    // ========================================================================
    // LVT + RAM32M Distributed RAM for rob_data
    // ========================================================================
    logic [p_num_data_wp-1:0] data_wp_we;
    logic [P_TAG_W-1:0]       data_wp_addr [0:p_num_data_wp-1];
    logic [P_XLEN-1:0]        data_wp_data [0:p_num_data_wp-1];

    generate
        if (P_ENABLE_ZMV) begin : g_wp_zmv
            assign data_wp_we[0]   = alloc0_fire && i_alloc_done0;
            assign data_wp_addr[0] = tail_q;
            assign data_wp_data[0] = i_alloc_data0;

            assign data_wp_we[1]   = alloc1_fire && i_alloc_done1;
            assign data_wp_addr[1] = tail_p1;
            assign data_wp_data[1] = i_alloc_data1;

            if (p_has_c2) begin : g_wp_zmv_l2
                assign data_wp_we[2]   = alloc2_fire && i_alloc_done2;
                assign data_wp_addr[2] = tail_p2;
                assign data_wp_data[2] = i_alloc_data2;
            end
            else begin : g_wp_zmv_no_l2
                logic unused_zmv_l2;
                assign unused_zmv_l2 = i_alloc_done2 ^ (^i_alloc_data2);
            end

            for (genvar gw = 0; gw < p_num_wb_src; gw = gw + 1) begin : g_wb_wp
                assign data_wp_we[p_zmv_wp+gw]   = wb_valid[gw] && rob_valid_q[wb_tag[gw]];
                assign data_wp_addr[p_zmv_wp+gw] = wb_tag[gw];
                assign data_wp_data[p_zmv_wp+gw] = wb_data[gw];
            end
        end
        else begin : g_wp_nozmv
            logic unused_zmv_inputs;
            assign unused_zmv_inputs = i_alloc_done0 ^ (^i_alloc_data0)
                                     ^ i_alloc_done1 ^ (^i_alloc_data1)
                                     ^ i_alloc_done2 ^ (^i_alloc_data2);

            for (genvar gw = 0; gw < p_num_wb_src; gw = gw + 1) begin : g_wb_wp
                assign data_wp_we[gw]   = wb_valid[gw] && rob_valid_q[wb_tag[gw]];
                assign data_wp_addr[gw] = wb_tag[gw];
                assign data_wp_data[gw] = wb_data[gw];
            end
        end
    endgenerate

    logic [P_TAG_W-1:0] data_rp_addr [0:p_num_data_rp-1];

    generate
        if (p_compact_gpr_2w) begin : g_rp_addr_3w_2wp
            assign data_rp_addr[0] = gpr0_raddr;
            assign data_rp_addr[1] = gpr1_raddr;
            if (P_ENABLE_ID_BYPASS) begin : g_rp_id
                assign data_rp_addr[2] = i_rob_rtag0;
                assign data_rp_addr[3] = i_rob_rtag1;
                assign data_rp_addr[4] = i_rob_rtag2;
                assign data_rp_addr[5] = i_rob_rtag3;
                assign data_rp_addr[6] = i_rob_rtag4;
                assign data_rp_addr[7] = i_rob_rtag5;
            end
        end
        else if (p_has_c2) begin : g_rp_addr_3w
            assign data_rp_addr[0] = head_q;
            assign data_rp_addr[1] = head_p1;
            assign data_rp_addr[2] = head_p2;
            if (P_ENABLE_ID_BYPASS) begin : g_rp_id
                assign data_rp_addr[3] = i_rob_rtag0;
                assign data_rp_addr[4] = i_rob_rtag1;
                assign data_rp_addr[5] = i_rob_rtag2;
                assign data_rp_addr[6] = i_rob_rtag3;
                assign data_rp_addr[7] = i_rob_rtag4;
                assign data_rp_addr[8] = i_rob_rtag5;
            end
        end
        else begin : g_rp_addr_2w
            assign data_rp_addr[0] = head_q;
            assign data_rp_addr[1] = head_p1;
            if (P_ENABLE_ID_BYPASS) begin : g_rp_id
                assign data_rp_addr[2] = i_rob_rtag0;
                assign data_rp_addr[3] = i_rob_rtag1;
                assign data_rp_addr[4] = i_rob_rtag2;
                assign data_rp_addr[5] = i_rob_rtag3;
            end
            else begin : g_rp_noid
                assign data_rp_addr[2] = head_q;
            end
        end
    endgenerate

    logic [P_XLEN-1:0] data_bank_rd [0:p_num_data_wp-1][0:p_num_data_rp-1];

    genvar g_wp;
    genvar g_rp;
    generate
        for (g_wp = 0; g_wp < p_num_data_wp; g_wp = g_wp + 1) begin : g_data_bank
            if (p_compact_gpr_2w) begin : g_bank_2wp
                // 2 commit 1W1R ports (11 RAM32M each vs 32 for 1W3R)
                for (g_rp = 0; g_rp < 2; g_rp = g_rp + 1) begin : g_crp
                    logic [P_XLEN-1:0] dmem_c [0:P_ROB_DEPTH-1];
                    always_ff @(posedge clk) begin
                        if (data_wp_we[g_wp]) begin
                            dmem_c[data_wp_addr[g_wp]] <= data_wp_data[g_wp];
                        end
                    end
                    assign data_bank_rd[g_wp][g_rp] = dmem_c[data_rp_addr[g_rp]];
                end
                // ID-bypass 1W3R groups (32 RAM32M each)
                for (g_rp = 0; g_rp < p_num_id_rgrps; g_rp = g_rp + 1) begin : g_idgrp
                    logic [P_XLEN-1:0] dmem_id [0:P_ROB_DEPTH-1];
                    always_ff @(posedge clk) begin
                        if (data_wp_we[g_wp]) begin
                            dmem_id[data_wp_addr[g_wp]] <= data_wp_data[g_wp];
                        end
                    end
                    assign data_bank_rd[g_wp][2 + g_rp*3 + 0] = dmem_id[data_rp_addr[2 + g_rp*3 + 0]];
                    assign data_bank_rd[g_wp][2 + g_rp*3 + 1] = dmem_id[data_rp_addr[2 + g_rp*3 + 1]];
                    assign data_bank_rd[g_wp][2 + g_rp*3 + 2] = dmem_id[data_rp_addr[2 + g_rp*3 + 2]];
                end
            end
            else begin : g_bank_std
                // Each 1W3R group maps cleanly to Xilinx RAM32M
                for (g_rp = 0; g_rp < p_num_rgrps; g_rp = g_rp + 1) begin : g_rgrp
                    logic [P_XLEN-1:0] dmem [0:P_ROB_DEPTH-1];

                    always_ff @(posedge clk) begin
                        if (data_wp_we[g_wp]) begin
                            dmem[data_wp_addr[g_wp]] <= data_wp_data[g_wp];
                        end
                    end

                    assign data_bank_rd[g_wp][g_rp*3 + 0] = dmem[data_rp_addr[g_rp*3 + 0]];
                    assign data_bank_rd[g_wp][g_rp*3 + 1] = dmem[data_rp_addr[g_rp*3 + 1]];
                    assign data_bank_rd[g_wp][g_rp*3 + 2] = dmem[data_rp_addr[g_rp*3 + 2]];
                end
            end
        end
    endgenerate

    logic [P_XLEN-1:0] data_rp_val [0:p_num_data_rp-1];
    generate
        for (g_rp = 0; g_rp < p_num_data_rp; g_rp = g_rp + 1) begin : g_data_rmux
            logic [p_lvt_w-1:0] lvt_sel;
            assign lvt_sel = rob_data_lvt_q[data_rp_addr[g_rp]];
            if (p_num_data_wp == 2) begin : g_rmux_2
                assign data_rp_val[g_rp] = lvt_sel[0] ? data_bank_rd[1][g_rp] : data_bank_rd[0][g_rp];
            end
            else if (p_num_data_wp == 3) begin : g_rmux_3
                always_comb begin
                    case (lvt_sel)
                        2'd0:    data_rp_val[g_rp] = data_bank_rd[0][g_rp];
                        2'd1:    data_rp_val[g_rp] = data_bank_rd[1][g_rp];
                        default: data_rp_val[g_rp] = data_bank_rd[2][g_rp];
                    endcase
                end
            end
            else if (p_num_data_wp == 4) begin : g_rmux_4
                assign data_rp_val[g_rp] = data_bank_rd[lvt_sel][g_rp];
            end
            else if (p_num_data_wp == 5) begin : g_rmux_5
                always_comb begin
                    case (lvt_sel)
                        3'd0:    data_rp_val[g_rp] = data_bank_rd[0][g_rp];
                        3'd1:    data_rp_val[g_rp] = data_bank_rd[1][g_rp];
                        3'd2:    data_rp_val[g_rp] = data_bank_rd[2][g_rp];
                        3'd3:    data_rp_val[g_rp] = data_bank_rd[3][g_rp];
                        default: data_rp_val[g_rp] = data_bank_rd[4][g_rp];
                    endcase
                end
            end
            else if (p_num_data_wp == 6) begin : g_rmux_6
                always_comb begin
                    case (lvt_sel)
                        3'd0:    data_rp_val[g_rp] = data_bank_rd[0][g_rp];
                        3'd1:    data_rp_val[g_rp] = data_bank_rd[1][g_rp];
                        3'd2:    data_rp_val[g_rp] = data_bank_rd[2][g_rp];
                        3'd3:    data_rp_val[g_rp] = data_bank_rd[3][g_rp];
                        3'd4:    data_rp_val[g_rp] = data_bank_rd[4][g_rp];
                        default: data_rp_val[g_rp] = data_bank_rd[5][g_rp];
                    endcase
                end
            end
            else if (p_num_data_wp == 7) begin : g_rmux_7
                always_comb begin
                    case (lvt_sel)
                        3'd0:    data_rp_val[g_rp] = data_bank_rd[0][g_rp];
                        3'd1:    data_rp_val[g_rp] = data_bank_rd[1][g_rp];
                        3'd2:    data_rp_val[g_rp] = data_bank_rd[2][g_rp];
                        3'd3:    data_rp_val[g_rp] = data_bank_rd[3][g_rp];
                        3'd4:    data_rp_val[g_rp] = data_bank_rd[4][g_rp];
                        3'd5:    data_rp_val[g_rp] = data_bank_rd[5][g_rp];
                        default: data_rp_val[g_rp] = data_bank_rd[6][g_rp];
                    endcase
                end
            end
            else begin : g_rmux_8
                assign data_rp_val[g_rp] = data_bank_rd[lvt_sel][g_rp];
            end
        end
    endgenerate

    logic [P_XLEN-1:0] h0_data;
    logic [P_XLEN-1:0] h1_data;
    logic [P_XLEN-1:0] h2_data;

    assign h0_data = data_rp_val[0];
    assign h1_data = data_rp_val[1];
    assign h2_data = (p_has_c2 && !p_compact_gpr_2w) ? data_rp_val[2] : {P_XLEN{1'b0}};

    generate
        if (P_ENABLE_ID_BYPASS) begin : g_id_out
            if (p_has_c2) begin : g_id_out_3w
                localparam int p_id_base = p_compact_gpr_2w ? 2 : 3;
                assign o_rob_rdata0 = data_rp_val[p_id_base + 0];
                assign o_rob_rdata1 = data_rp_val[p_id_base + 1];
                assign o_rob_rdata2 = data_rp_val[p_id_base + 2];
                assign o_rob_rdata3 = data_rp_val[p_id_base + 3];
                assign o_rob_rdata4 = data_rp_val[p_id_base + 4];
                assign o_rob_rdata5 = data_rp_val[p_id_base + 5];
                assign o_rob_rdone0 = rob_done_q[i_rob_rtag0];
                assign o_rob_rdone1 = rob_done_q[i_rob_rtag1];
                assign o_rob_rdone2 = rob_done_q[i_rob_rtag2];
                assign o_rob_rdone3 = rob_done_q[i_rob_rtag3];
                assign o_rob_rdone4 = rob_done_q[i_rob_rtag4];
                assign o_rob_rdone5 = rob_done_q[i_rob_rtag5];
            end
            else begin : g_id_out_2w
                assign o_rob_rdata0 = data_rp_val[2];
                assign o_rob_rdata1 = data_rp_val[3];
                assign o_rob_rdata2 = data_rp_val[4];
                assign o_rob_rdata3 = data_rp_val[5];
                assign o_rob_rdata4 = '0;
                assign o_rob_rdata5 = '0;
                assign o_rob_rdone0 = rob_done_q[i_rob_rtag0];
                assign o_rob_rdone1 = rob_done_q[i_rob_rtag1];
                assign o_rob_rdone2 = rob_done_q[i_rob_rtag2];
                assign o_rob_rdone3 = rob_done_q[i_rob_rtag3];
                assign o_rob_rdone4 = 1'b0;
                assign o_rob_rdone5 = 1'b0;
            end
        end
        else begin : g_no_id_out
            logic unused_id_rtags;
            assign unused_id_rtags = (^i_rob_rtag0) ^ (^i_rob_rtag1) ^ (^i_rob_rtag2)
                                   ^ (^i_rob_rtag3) ^ (^i_rob_rtag4) ^ (^i_rob_rtag5);
            assign o_rob_rdata0 = '0;
            assign o_rob_rdata1 = '0;
            assign o_rob_rdata2 = '0;
            assign o_rob_rdata3 = '0;
            assign o_rob_rdata4 = '0;
            assign o_rob_rdata5 = '0;
            assign o_rob_rdone0 = 1'b0;
            assign o_rob_rdone1 = 1'b0;
            assign o_rob_rdone2 = 1'b0;
            assign o_rob_rdone3 = 1'b0;
            assign o_rob_rdone4 = 1'b0;
            assign o_rob_rdone5 = 1'b0;
        end
    endgenerate

    assign o_rob_id_rdone0 = rob_done_q[i_rob_done_rtag0];
    assign o_rob_id_rdone1 = rob_done_q[i_rob_done_rtag1];
    assign o_rob_id_rdone2 = rob_done_q[i_rob_done_rtag2];
    assign o_rob_id_rdone3 = rob_done_q[i_rob_done_rtag3];
    assign o_rob_id_rdone4 = p_has_c2 && rob_done_q[i_rob_done_rtag4];
    assign o_rob_id_rdone5 = p_has_c2 && rob_done_q[i_rob_done_rtag5];

    // ========================================================================
    // Single Oldest-Exception Sidecar Update Logic (Zero-IPC-Loss)
    // Clean 2-stage WB vs Alloc mux avoids 8:1 MUXF8 bloat on 64-bit tval.
    // ========================================================================
    logic                 sc_nxt_valid;
    logic                 sc_upd;
    logic                 sc_use_wb;
    logic [2:0]           sc_wb_sel;
    logic [1:0]           sc_al_sel;
    logic [P_TAG_W-1:0]   sc_wb_tag;
    logic [P_CAUSE_W-1:0] sc_wb_cause;
    logic [P_XLEN-1:0]    sc_wb_tval;
    logic [P_TAG_W-1:0]   sc_al_tag;
    logic [P_CAUSE_W-1:0] sc_al_cause;
    logic [P_XLEN-1:0]    sc_al_tval;
    logic [P_TAG_W-1:0]   sc_upd_tag;
    logic [P_CAUSE_W-1:0] sc_upd_cause;
    logic [P_XLEN-1:0]    sc_upd_tval;

    // Balanced 3-level binary reduction tree for oldest exception sidecar (slot 0 = cur, slots 1..5 = wb[0..4])
    logic               sc_slot_v   [0:5];
    logic [P_TAG_W-1:0] sc_slot_age [0:5];
    logic [2:0]         sc_slot_id  [0:5];

    always_comb begin
        logic               l1_v   [0:2];
        logic [P_TAG_W-1:0] l1_age [0:2];
        logic [2:0]         l1_id  [0:2];
        logic               l2_v;
        logic [P_TAG_W-1:0] l2_age;
        logic [2:0]         l2_id;
        logic               win_v;
        logic [2:0]         win_id;

        sc_slot_v[0]   = exc_sc_valid_q && !(br_rollback_fire && entry_younger_than_br[exc_sc_tag_q]);
        sc_slot_age[0] = exc_sc_tag_q - head_q;
        sc_slot_id[0]  = 3'd0;

        for (int k = 0; k < 5; k = k + 1) begin
            sc_slot_v[k+1]   = 1'b0;
            sc_slot_age[k+1] = {P_TAG_W{1'b0}};
            sc_slot_id[k+1]  = 3'(k + 1);
        end
        for (int k = 0; k < p_num_wb_src; k = k + 1) begin
            sc_slot_v[k+1]   = wb_valid[k] && wb_exc_valid[k]
                            && rob_valid_q[wb_tag[k]] && !rob_done_q[wb_tag[k]]
                            && !(br_rollback_fire && entry_younger_than_br[wb_tag[k]]);
            sc_slot_age[k+1] = wb_tag[k] - head_q;
            sc_slot_id[k+1]  = 3'(k + 1);
        end

        // Level 1: 3 parallel 2-way comparisons (left wins on tie, right wins on strict <)
        for (int p = 0; p < 3; p = p + 1) begin
            if (sc_slot_v[2*p+1] && (!sc_slot_v[2*p] || (sc_slot_age[2*p+1] < sc_slot_age[2*p]))) begin
                l1_v[p]   = 1'b1;
                l1_age[p] = sc_slot_age[2*p+1];
                l1_id[p]  = sc_slot_id[2*p+1];
            end
            else begin
                l1_v[p]   = sc_slot_v[2*p];
                l1_age[p] = sc_slot_age[2*p];
                l1_id[p]  = sc_slot_id[2*p];
            end
        end

        // Level 2: pair (0 vs 1)
        if (l1_v[1] && (!l1_v[0] || (l1_age[1] < l1_age[0]))) begin
            l2_v   = 1'b1;
            l2_age = l1_age[1];
            l2_id  = l1_id[1];
        end
        else begin
            l2_v   = l1_v[0];
            l2_age = l1_age[0];
            l2_id  = l1_id[0];
        end

        // Level 3: ((0,1) vs 2)
        if (l1_v[2] && (!l2_v || (l1_age[2] < l2_age))) begin
            win_v  = 1'b1;
            win_id = l1_id[2];
        end
        else begin
            win_v  = l2_v;
            win_id = l2_id;
        end

        sc_nxt_valid = win_v;
        sc_upd       = win_v && (win_id != 3'd0);
        sc_use_wb    = win_v && (win_id != 3'd0);
        sc_wb_sel    = (win_id != 3'd0) ? (win_id - 3'd1) : 3'd0;
        sc_al_sel    = 2'd0;

        if (trap_fire || i_sys_flush) begin
            sc_nxt_valid = 1'b0;
            sc_upd       = 1'b0;
            sc_use_wb    = 1'b0;
        end
        else if (!win_v) begin
            if (alloc0_fire && i_alloc0_exc_valid && !(P_ENABLE_ZMV && i_alloc_done0)) begin
                sc_nxt_valid = 1'b1;
                sc_upd       = 1'b1;
                sc_al_sel    = 2'd0;
            end
            else if (alloc1_fire && i_alloc1_exc_valid && !(P_ENABLE_ZMV && i_alloc_done1)) begin
                sc_nxt_valid = 1'b1;
                sc_upd       = 1'b1;
                sc_al_sel    = 2'd1;
            end
            else if (p_has_c2 && alloc2_fire && i_alloc2_exc_valid && !(P_ENABLE_ZMV && i_alloc_done2)) begin
                sc_nxt_valid = 1'b1;
                sc_upd       = 1'b1;
                sc_al_sel    = 2'd2;
            end
        end
    end

    always_comb begin
        sc_wb_tag   = wb_tag[0];
        sc_wb_cause = wb_exc_cause[0];
        sc_wb_tval  = wb_tval[0];
        for (int k = 1; k < p_num_wb_src; k = k + 1) begin
            if (sc_wb_sel == 3'(k)) begin
                sc_wb_tag   = wb_tag[k];
                sc_wb_cause = wb_exc_cause[k];
                sc_wb_tval  = wb_tval[k];
            end
        end
    end

    logic [P_XLEN-1:0] sc_al01_tval;
    assign sc_al_tag    = (p_has_c2 && sc_al_sel[1]) ? tail_p2            : (sc_al_sel[0] ? tail_p1            : tail_q);
    assign sc_al_cause  = (p_has_c2 && sc_al_sel[1]) ? i_alloc2_exc_cause : (sc_al_sel[0] ? i_alloc1_exc_cause : i_alloc0_exc_cause);
    assign sc_al01_tval = sc_al_sel[0] ? i_alloc1_tval : i_alloc0_tval;
    assign sc_al_tval   = (p_has_c2 && sc_al_sel[1]) ? i_alloc2_tval : sc_al01_tval;

    assign sc_upd_tag   = sc_use_wb ? sc_wb_tag   : sc_al_tag;
    assign sc_upd_cause = sc_use_wb ? sc_wb_cause : sc_al_cause;
    assign sc_upd_tval  = sc_use_wb ? sc_wb_tval  : ((p_has_c2 && sc_al_sel[1]) ? i_alloc2_tval : sc_al01_tval);

    // ========================================================================
    // Next Pointer & Count Calculation
    // ========================================================================
    logic [P_TAG_W-1:0] head_next;
    logic [P_TAG_W-1:0] tail_next;
    logic [P_TAG_W:0]   count_next;
    logic [P_TAG_W:0]   count_sum;

    assign count_sum = count_q + {{(P_TAG_W-1){1'b0}}, alloc_cnt_c} - {{(P_TAG_W-1){1'b0}}, retire_cnt_c};

    always_comb begin
        head_next  = head_q;
        tail_next  = tail_q;
        count_next = count_sum;

        if (trap_fire || i_sys_flush) begin
            head_next  = '0;
            tail_next  = '0;
            count_next = '0;
        end
        else if (br_rollback_fire) begin
            head_next  = head_q;
            tail_next  = br_tag_p1;
            count_next = {1'b0, br_age} + (P_TAG_W+1)'(1);
        end
        else begin
            case (retire_cnt_c)
                2'd1:    head_next = head_p1;
                2'd2:    head_next = head_p2;
                2'd3:    head_next = p_has_c2 ? head_p3 : head_p2;
                default: head_next = head_q;
            endcase
            case (alloc_cnt_c)
                2'd1:    tail_next = tail_p1;
                2'd2:    tail_next = tail_p2;
                2'd3:    tail_next = p_has_c2 ? tail_p3 : tail_p2;
                default: tail_next = tail_q;
            endcase
        end
    end

    // ========================================================================
    // Per-Entry ROB Control, Small Metadata & LVT Updates
    // Shared rotated one-hot masks for tail_q/tail_p1/tail_p2 & head_q/p1/p2
    // eliminate 4 redundant 5-to-32 decoders.
    // ========================================================================
    logic                         wb_bru_done_we;
    logic [P_ROB_DEPTH-1:0]       tail_oh0;
    logic [P_ROB_DEPTH-1:0]       tail_oh1;
    logic [P_ROB_DEPTH-1:0]       tail_oh2;
    logic [P_ROB_DEPTH-1:0]       head_oh0;
    logic [P_ROB_DEPTH-1:0]       head_oh1;
    logic [P_ROB_DEPTH-1:0]       head_oh2;
    logic                         alloc0_init_done;
    logic                         alloc1_init_done;
    logic                         alloc2_init_done;
    logic                         rob_flush_all;

    assign wb_bru_done_we   = i_wb_bru_done_valid && rob_valid_q[i_wb_bru_done_tag];
    assign tail_oh0         = ({{(P_ROB_DEPTH-1){1'b0}}, 1'b1} << tail_q);
    assign tail_oh1         = {tail_oh0[P_ROB_DEPTH-2:0], tail_oh0[P_ROB_DEPTH-1]};
    assign tail_oh2         = {tail_oh0[P_ROB_DEPTH-3:0], tail_oh0[P_ROB_DEPTH-1:P_ROB_DEPTH-2]};
    assign head_oh0         = head_oh0_q;
    assign head_oh1         = {head_oh0[P_ROB_DEPTH-2:0], head_oh0[P_ROB_DEPTH-1]};
    assign head_oh2         = {head_oh0[P_ROB_DEPTH-3:0], head_oh0[P_ROB_DEPTH-1:P_ROB_DEPTH-2]};
    assign alloc0_init_done = i_alloc0_exc_valid || (P_ENABLE_ZMV && i_alloc_done0);
    assign alloc1_init_done = i_alloc1_exc_valid || (P_ENABLE_ZMV && i_alloc_done1);
    assign alloc2_init_done = i_alloc2_exc_valid || (P_ENABLE_ZMV && i_alloc_done2);
    assign rob_flush_all    = trap_fire || i_sys_flush;

    generate
        for (g_idx = 0; g_idx < P_ROB_DEPTH; g_idx = g_idx + 1) begin : g_rob_entry
            localparam logic [P_TAG_W-1:0] p_idx_tag = g_idx[P_TAG_W-1:0];

            logic                     alloc_hit0;
            logic                     alloc_hit1;
            logic                     alloc_hit2;
            logic                     alloc_any_hit;
            logic                     alloc_any_done;
            logic                     retire_hit;
            logic                     clear_entry;
            logic [p_num_wb_src-1:0]  wb_hit;
            logic                     wb_any_hit;
            logic                     wb_bru_done_hit;

            assign alloc_hit0     = alloc0_fire && tail_oh0[g_idx];
            assign alloc_hit1     = alloc1_fire && tail_oh1[g_idx];
            assign alloc_hit2     = p_has_c2 && alloc2_fire && tail_oh2[g_idx];
            assign alloc_any_hit  = alloc_hit0 || alloc_hit1 || alloc_hit2;
            assign alloc_any_done = (alloc_hit0 && alloc0_init_done)
                                 || (alloc_hit1 && alloc1_init_done)
                                 || (alloc_hit2 && alloc2_init_done);

            assign retire_hit     = (retire0_fire && head_oh0[g_idx])
                                 || (retire1_fire && head_oh1[g_idx])
                                 || (p_has_c2 && retire2_fire && head_oh2[g_idx]);
            assign clear_entry    = rob_flush_all || (br_rollback_fire && entry_younger_than_br[g_idx]) || retire_hit;

            for (genvar gw = 0; gw < p_num_wb_src; gw = gw + 1) begin : g_wb_hit
                assign wb_hit[gw] = wb_valid[gw] && rob_valid_q[wb_tag[gw]] && (wb_tag[gw] == p_idx_tag);
            end
            assign wb_any_hit      = (|wb_hit);
            assign wb_bru_done_hit = wb_bru_done_we && (i_wb_bru_done_tag == p_idx_tag);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    rob_valid_q[g_idx] <= 1'b0;
                    rob_done_q[g_idx]  <= 1'b0;
                end
                else begin
                    rob_valid_q[g_idx] <= alloc_any_hit || (rob_valid_q[g_idx] && !clear_entry);
                    rob_done_q[g_idx]  <= alloc_any_done
                                       || (!clear_entry && !alloc_any_hit && (rob_done_q[g_idx] || wb_any_hit || wb_bru_done_hit));
                end
            end

            // PC / metadata LVT update (3-bank direct write in 3W mode)
            if (p_has_c2) begin : g_pc_lvt_3w
                always_ff @(posedge clk) begin
                    if (alloc_hit0) begin
                        pc_lvt_q[g_idx] <= 2'd0;
                    end
                    else if (alloc_hit1) begin
                        pc_lvt_q[g_idx] <= 2'd1;
                    end
                    else if (alloc_hit2) begin
                        pc_lvt_q[g_idx] <= 2'd2;
                    end
                end
            end
            else begin : g_pc_lvt_2w
                assign pc_lvt_q[g_idx] = 2'd0;
            end

            // Small metadata (RAM32M when p_use_ram_meta, else FFs)
            if (p_use_ram_meta) begin : g_meta_ram_tie
                assign rob_is_rvc_q[g_idx]    = 1'b0;
                assign rob_rd_q[g_idx]        = 5'd0;
                assign rob_rd_we_q[g_idx]     = 1'b0;
                assign rob_is_store_q[g_idx]  = 1'b0;
                assign rob_is_serial_q[g_idx] = 1'b0;
            end
            else if (p_has_c2) begin : g_meta_3w
                always_ff @(posedge clk) begin
                    if (alloc_hit0) begin
                        rob_is_rvc_q[g_idx]    <= i_alloc0_is_rvc;
                        rob_rd_q[g_idx]        <= i_alloc0_rd;
                        rob_rd_we_q[g_idx]     <= i_alloc0_rd_we;
                        rob_is_store_q[g_idx]  <= i_alloc0_is_store;
                        rob_is_serial_q[g_idx] <= i_alloc0_is_serial;
                    end
                    else if (alloc_hit1) begin
                        rob_is_rvc_q[g_idx]    <= i_alloc1_is_rvc;
                        rob_rd_q[g_idx]        <= i_alloc1_rd;
                        rob_rd_we_q[g_idx]     <= i_alloc1_rd_we;
                        rob_is_store_q[g_idx]  <= i_alloc1_is_store;
                        rob_is_serial_q[g_idx] <= i_alloc1_is_serial;
                    end
                    else if (alloc_hit2) begin
                        rob_is_rvc_q[g_idx]    <= i_alloc2_is_rvc;
                        rob_rd_q[g_idx]        <= i_alloc2_rd;
                        rob_rd_we_q[g_idx]     <= i_alloc2_rd_we;
                        rob_is_store_q[g_idx]  <= i_alloc2_is_store;
                        rob_is_serial_q[g_idx] <= i_alloc2_is_serial;
                    end
                end
            end
            else begin : g_meta_2w
                always_ff @(posedge clk) begin
                    if (alloc_hit0) begin
                        rob_is_rvc_q[g_idx]    <= i_alloc0_is_rvc;
                        rob_rd_q[g_idx]        <= i_alloc0_rd;
                        rob_rd_we_q[g_idx]     <= i_alloc0_rd_we;
                        rob_is_store_q[g_idx]  <= i_alloc0_is_store;
                        rob_is_serial_q[g_idx] <= i_alloc0_is_serial;
                    end
                    else if (alloc_hit1) begin
                        rob_is_rvc_q[g_idx]    <= i_alloc1_is_rvc;
                        rob_rd_q[g_idx]        <= i_alloc1_rd;
                        rob_rd_we_q[g_idx]     <= i_alloc1_rd_we;
                        rob_is_store_q[g_idx]  <= i_alloc1_is_store;
                        rob_is_serial_q[g_idx] <= i_alloc1_is_serial;
                    end
                end
            end

            // LVT update (no reset)
            if (P_ENABLE_ZMV) begin : g_lvt_zmv
                always_ff @(posedge clk) begin
                    if (alloc_hit0 && i_alloc_done0) begin
                        rob_data_lvt_q[g_idx] <= p_lvt_w'(0);
                    end
                    else if (alloc_hit1 && i_alloc_done1) begin
                        rob_data_lvt_q[g_idx] <= p_lvt_w'(1);
                    end
                    else if (alloc_hit2 && i_alloc_done2) begin
                        rob_data_lvt_q[g_idx] <= p_lvt_w'(2);
                    end
                    else if (rob_valid_q[g_idx]) begin
                        for (int k = p_num_wb_src - 1; k >= 0; k = k - 1) begin
                            if (wb_hit[k]) begin
                                rob_data_lvt_q[g_idx] <= p_lvt_w'(p_zmv_wp + k);
                            end
                        end
                    end
                end
            end
            else begin : g_lvt_nozmv
                always_ff @(posedge clk) begin
                    for (int k = p_num_wb_src - 1; k >= 0; k = k - 1) begin
                        if (wb_hit[k]) begin
                            rob_data_lvt_q[g_idx] <= p_lvt_w'(k);
                        end
                    end
                end
            end
        end
    endgenerate

    // ========================================================================
    // Pointer, Sidecar & Output Registers
    // ========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            head_q               <= '0;
            head_p1_q            <= P_TAG_W'(1);
            head_p2_q            <= P_TAG_W'(2);
            head_oh0_q           <= {{(P_ROB_DEPTH-1){1'b0}}, 1'b1};
            head_ge_mask_q       <= {P_ROB_DEPTH{1'b1}};
            tail_q               <= '0;
            count_q              <= '0;
            exc_sc_valid_q       <= 1'b0;

            gpr_we0_q            <= 1'b0;
            gpr_we1_q            <= 1'b0;
            sb_rel_valid0_q      <= 1'b0;
            sb_rel_valid1_q      <= 1'b0;
            trap_valid_q         <= 1'b0;
            full_flush_q         <= 1'b0;
            sbuf_commit_valid_q  <= 1'b0;
            sbuf_commit1_valid_q <= 1'b0;
            sbuf_abort_all_q     <= 1'b0;
            sbuf_abort_younger_q <= 1'b0;
            retire_cnt_q         <= 2'd0;
        end
        else begin
            head_q               <= head_next;
            head_p1_q            <= head_next + P_TAG_W'(1);
            head_p2_q            <= head_next + P_TAG_W'(2);
            head_oh0_q           <= ({{(P_ROB_DEPTH-1){1'b0}}, 1'b1} << head_next);
            head_ge_mask_q       <= ({P_ROB_DEPTH{1'b1}} << head_next);
            tail_q               <= tail_next;
            count_q              <= count_next;
            exc_sc_valid_q       <= sc_nxt_valid;

            if (p_compact_gpr_2w) begin
                gpr_we0_q       <= (retire0_fire && h0_writes_gpr)
                                || (retire1_fire && !h0_writes_gpr && h1_writes_gpr)
                                || (retire2_fire && !h0_writes_gpr && !h1_writes_gpr && h2_writes_gpr);
                gpr_we1_q       <= (retire1_fire && h0_writes_gpr && h1_writes_gpr)
                                || (retire2_fire && h2_writes_gpr && (h0_writes_gpr ^ h1_writes_gpr));
                sb_rel_valid0_q <= (retire0_fire && h0_writes_gpr)
                                || (retire1_fire && !h0_writes_gpr && h1_writes_gpr)
                                || (retire2_fire && !h0_writes_gpr && !h1_writes_gpr && h2_writes_gpr);
                sb_rel_valid1_q <= (retire1_fire && h0_writes_gpr && h1_writes_gpr)
                                || (retire2_fire && h2_writes_gpr && (h0_writes_gpr ^ h1_writes_gpr));
            end
            else begin
                gpr_we0_q       <= retire0_fire && h0_writes_gpr;
                gpr_we1_q       <= retire1_fire && h1_writes_gpr;
                sb_rel_valid0_q <= retire0_fire && h0_writes_gpr;
                sb_rel_valid1_q <= retire1_fire && h1_writes_gpr;
            end
            trap_valid_q         <= trap_fire;
            full_flush_q         <= trap_fire;
            sbuf_commit_valid_q  <= retire0_fire && h0_is_store;
            sbuf_commit1_valid_q <= retire1_fire && h1_is_store;
            sbuf_abort_all_q     <= trap_fire || i_sys_flush;
            sbuf_abort_younger_q <= br_rollback_fire;
            retire_cnt_q         <= retire_cnt_c;
        end
    end

    always_ff @(posedge clk) begin
        if (sc_upd) begin
            exc_sc_tag_q   <= sc_upd_tag;
            exc_sc_cause_q <= sc_upd_cause;
            exc_sc_tval_q  <= sc_upd_tval;
        end

        if (p_compact_gpr_2w) begin
            gpr_waddr0_q  <= gpr0_sel_h2 ? h2_rd   : (gpr0_sel_h1 ? h1_rd   : h0_rd);
            gpr_wdata0_q  <= h0_data;
            gpr_waddr1_q  <= gpr1_sel_h2 ? h2_rd   : h1_rd;
            gpr_wdata1_q  <= h1_data;

            sb_rel_tag0_q <= gpr0_raddr;
            sb_rel_rd0_q  <= gpr0_sel_h2 ? h2_rd   : (gpr0_sel_h1 ? h1_rd   : h0_rd);
            sb_rel_tag1_q <= gpr1_raddr;
            sb_rel_rd1_q  <= gpr1_sel_h2 ? h2_rd   : h1_rd;
        end
        else begin
            gpr_waddr0_q  <= h0_rd;
            gpr_wdata0_q  <= h0_data;
            gpr_waddr1_q  <= h1_rd;
            gpr_wdata1_q  <= h1_data;

            sb_rel_tag0_q <= head_q;
            sb_rel_rd0_q  <= h0_rd;
            sb_rel_tag1_q <= head_p1;
            sb_rel_rd1_q  <= h1_rd;
        end

        sbuf_commit_id_q  <= head_q;
        sbuf_commit1_id_q <= head_p1;
        sbuf_abort_tag_q  <= i_br_tag;

        trap_pc_q         <= h0_pc_comp;
        trap_is_rvc_q     <= h0_is_rvc;
        trap_cause_irq_q  <= !trap_exc_fire;
        trap_cause_code_q <= trap_exc_fire ? exc_sc_cause_q : i_irq_cause;
        if (!trap_exc_fire) begin
            trap_tval_q   <= {P_XLEN{1'b0}};
        end
        else begin
            trap_tval_q   <= exc_sc_tval_q;
        end
    end

    // Lane-2 commit output registers (only instantiated when P_COMMIT_W >= 3)
    generate
        if (p_has_c2) begin : g_commit_l2_regs
            logic               sbuf_commit2_valid_q;
            logic [P_TAG_W-1:0] sbuf_commit2_id_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    sbuf_commit2_valid_q <= 1'b0;
                end
                else begin
                    sbuf_commit2_valid_q <= retire2_fire && h2_is_store;
                end
            end

            always_ff @(posedge clk) begin
                sbuf_commit2_id_q <= head_p2;
            end

            assign o_sbuf_commit2_valid = sbuf_commit2_valid_q;
            assign o_sbuf_commit2_id    = sbuf_commit2_id_q;

            if (p_compact_gpr_2w) begin : g_no_gpr2_regs
                assign o_gpr_we2       = 1'b0;
                assign o_gpr_waddr2    = 5'd0;
                assign o_gpr_wdata2    = '0;
                assign o_sb_rel_valid2 = 1'b0;
                assign o_sb_rel_tag2   = '0;
                assign o_sb_rel_rd2    = 5'd0;
            end
            else begin : g_gpr2_regs
                logic               gpr_we2_q;
                logic [4:0]         gpr_waddr2_q;
                logic [P_XLEN-1:0]  gpr_wdata2_q;
                logic               sb_rel_valid2_q;
                logic [P_TAG_W-1:0] sb_rel_tag2_q;
                logic [4:0]         sb_rel_rd2_q;

                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        gpr_we2_q       <= 1'b0;
                        sb_rel_valid2_q <= 1'b0;
                    end
                    else begin
                        gpr_we2_q       <= retire2_fire && h2_writes_gpr;
                        sb_rel_valid2_q <= retire2_fire && h2_writes_gpr;
                    end
                end

                always_ff @(posedge clk) begin
                    gpr_waddr2_q  <= h2_rd;
                    gpr_wdata2_q  <= h2_data;
                    sb_rel_tag2_q <= head_p2;
                    sb_rel_rd2_q  <= h2_rd;
                end

                assign o_gpr_we2       = gpr_we2_q;
                assign o_gpr_waddr2    = gpr_waddr2_q;
                assign o_gpr_wdata2    = gpr_wdata2_q;
                assign o_sb_rel_valid2 = sb_rel_valid2_q;
                assign o_sb_rel_tag2   = sb_rel_tag2_q;
                assign o_sb_rel_rd2    = sb_rel_rd2_q;
            end
        end
        else begin : g_commit_no_l2
            assign o_gpr_we2            = 1'b0;
            assign o_gpr_waddr2         = 5'd0;
            assign o_gpr_wdata2         = '0;
            assign o_sb_rel_valid2      = 1'b0;
            assign o_sb_rel_tag2        = '0;
            assign o_sb_rel_rd2         = 5'd0;
            assign o_sbuf_commit2_valid = 1'b0;
            assign o_sbuf_commit2_id    = '0;
        end
    endgenerate

    // ========================================================================
    // Output Assignments
    // ========================================================================
    assign o_gpr_we0            = gpr_we0_q;
    assign o_gpr_waddr0         = gpr_waddr0_q;
    assign o_gpr_wdata0         = gpr_wdata0_q;
    assign o_gpr_we1            = gpr_we1_q;
    assign o_gpr_waddr1         = gpr_waddr1_q;
    assign o_gpr_wdata1         = gpr_wdata1_q;

    assign o_sb_rel_valid0      = sb_rel_valid0_q;
    assign o_sb_rel_tag0        = sb_rel_tag0_q;
    assign o_sb_rel_rd0         = sb_rel_rd0_q;
    assign o_sb_rel_valid1      = sb_rel_valid1_q;
    assign o_sb_rel_tag1        = sb_rel_tag1_q;
    assign o_sb_rel_rd1         = sb_rel_rd1_q;

    assign o_trap_valid         = trap_valid_q;
    assign o_trap_pc            = {{(P_XLEN - p_pc_comp_w - 1){trap_pc_q[p_pc_comp_w-1]}}, trap_pc_q, 1'b0};
    assign o_trap_cause         = {trap_cause_irq_q, {(P_XLEN - 1 - P_CAUSE_W){1'b0}}, trap_cause_code_q};
    assign o_trap_tval          = trap_tval_q;
    assign o_trap_is_rvc        = trap_is_rvc_q;
    assign o_full_flush         = full_flush_q;

    assign o_sbuf_commit_valid  = sbuf_commit_valid_q;
    assign o_sbuf_commit_id     = sbuf_commit_id_q;
    assign o_sbuf_commit1_valid = sbuf_commit1_valid_q;
    assign o_sbuf_commit1_id    = sbuf_commit1_id_q;
    assign o_sbuf_abort_all     = sbuf_abort_all_q;
    assign o_sbuf_abort_younger = sbuf_abort_younger_q;
    assign o_sbuf_abort_tag     = sbuf_abort_tag_q;

    assign o_retire_cnt         = retire_cnt_q;
    assign o_rob_head_id        = head_q;
    assign o_rob_empty          = (count_q == '0);
    assign o_rob_full           = (count_q == p_rob_depth_cnt);

    // ========================================================================
    // Surviving Producer Recovery for Scoreboard on br_mispred
    // ========================================================================
    generate
        if (P_ENABLE_COMB_SURV) begin : g_surv_on
            logic [P_ROB_DEPTH-1:0] surv_cand;
            logic [P_ROB_DEPTH-1:0] surv_cand_lt;
            logic [P_ROB_DEPTH-1:0] surv_cand_ge;

            for (g_idx = 0; g_idx < P_ROB_DEPTH; g_idx = g_idx + 1) begin : g_surv_cand
                logic idx_ge_h;
                assign idx_ge_h            = head_ge_mask_q[g_idx];
                assign surv_cand[g_idx]    = rob_valid_q[g_idx] && (!entry_younger_than_br[g_idx]) && rob_rd_we_q[g_idx];
                assign surv_cand_lt[g_idx] = surv_cand[g_idx] && (!idx_ge_h);
                assign surv_cand_ge[g_idx] = surv_cand[g_idx] && idx_ge_h;
            end

            for (genvar g_sr = 1; g_sr < 32; g_sr = g_sr + 1) begin : g_surv_reg
                localparam logic [4:0] p_sr_u5 = g_sr[4:0];
                logic               lt_v;
                logic               ge_v;
                logic [P_TAG_W-1:0] lt_t;
                logic [P_TAG_W-1:0] ge_t;

                always_comb begin
                    lt_v = 1'b0;
                    lt_t = '0;
                    ge_v = 1'b0;
                    ge_t = '0;
                    for (int i = 0; i < P_ROB_DEPTH; i = i + 1) begin
                        if (surv_cand_lt[i] && (rob_rd_q[i] == p_sr_u5)) begin
                            lt_v = 1'b1;
                            lt_t = i[P_TAG_W-1:0];
                        end
                        if (surv_cand_ge[i] && (rob_rd_q[i] == p_sr_u5)) begin
                            ge_v = 1'b1;
                            ge_t = i[P_TAG_W-1:0];
                        end
                    end
                end

                assign o_surv_busy[g_sr]                   = lt_v || ge_v;
                assign o_surv_tag[g_sr*P_TAG_W +: P_TAG_W] = lt_v ? lt_t : (ge_v ? ge_t : '0);
            end
        end
        else begin : g_surv_off
            assign o_surv_busy = '0;
            assign o_surv_tag  = '0;
        end
    endgenerate

    generate
        if (!P_ENABLE_COMB_SURV) begin : g_seq_recov
            logic [P_TAG_W-1:0] recov_rem;
            logic [P_TAG_W-1:0] recov_p1;
            logic [P_TAG_W-1:0] recov_p2;
            logic               recov_has_p1;
            logic               recov_has_p2;
            logic               recov_done_now;
            logic               recov_skip_0cyc;

            assign recov_rem      = br_recov_end_q - br_recov_ptr_q;
            assign recov_p1       = br_recov_ptr_q + P_TAG_W'(1);
            assign recov_p2       = br_recov_ptr_q + P_TAG_W'(2);
            assign recov_has_p1   = (recov_rem >= P_TAG_W'(1));
            assign recov_has_p2   = p_has_c2 && (recov_rem >= P_TAG_W'(2));
            assign recov_done_now = p_has_c2 ? (recov_rem <= P_TAG_W'(2)) : (recov_rem <= P_TAG_W'(1));
            assign recov_skip_0cyc = (head_q == i_br_tag)
                                  && ((!rob_valid_q[head_q]) || (!h0_rd_we) || (h0_rd == 5'd0));

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    br_recov_active_q <= 1'b0;
                end
                else if (trap_fire || i_sys_flush) begin
                    br_recov_active_q <= 1'b0;
                end
                else if (br_rollback_fire) begin
                    br_recov_active_q <= !recov_skip_0cyc;
                end
                else if (br_recov_active_q && recov_done_now) begin
                    br_recov_active_q <= 1'b0;
                end
            end

            always_ff @(posedge clk) begin
                if (br_rollback_fire) begin
                    br_recov_ptr_q <= head_q;
                    br_recov_end_q <= i_br_tag;
                end
                else if (br_recov_active_q) begin
                    br_recov_ptr_q <= br_recov_ptr_q + (p_has_c2 ? P_TAG_W'(3) : P_TAG_W'(2));
                end
            end

            assign o_br_recov_busy   = br_recov_active_q;
            assign o_sb_recov_valid  = br_recov_active_q && rob_valid_q[br_recov_ptr_q]
                                    && meta_r0_rd_we && (meta_r0_rd != 5'd0);
            assign o_sb_recov_rd     = meta_r0_rd;
            assign o_sb_recov_tag    = br_recov_ptr_q;

            assign o_sb_recov_valid1 = br_recov_active_q && recov_has_p1 && rob_valid_q[recov_p1]
                                    && meta_r1_rd_we && (meta_r1_rd != 5'd0);
            assign o_sb_recov_rd1    = meta_r1_rd;
            assign o_sb_recov_tag1   = recov_p1;

            assign o_sb_recov_valid2 = br_recov_active_q && recov_has_p2 && rob_valid_q[recov_p2]
                                    && meta_r2_rd_we && (meta_r2_rd != 5'd0);
            assign o_sb_recov_rd2    = meta_r2_rd;
            assign o_sb_recov_tag2   = recov_p2;
        end
        else begin : g_no_seq_recov
            assign br_recov_active_q = 1'b0;
            assign br_recov_ptr_q    = '0;
            assign br_recov_end_q    = '0;
            assign o_br_recov_busy   = 1'b0;
            assign o_sb_recov_valid  = 1'b0;
            assign o_sb_recov_rd     = 5'd0;
            assign o_sb_recov_tag    = '0;
            assign o_sb_recov_valid1 = 1'b0;
            assign o_sb_recov_rd1    = 5'd0;
            assign o_sb_recov_tag1   = '0;
            assign o_sb_recov_valid2 = 1'b0;
            assign o_sb_recov_rd2    = 5'd0;
            assign o_sb_recov_tag2   = '0;
        end
    endgenerate

    logic unused_wb_rd_inputs;
    assign unused_wb_rd_inputs = (^i_wb_slow_rd) ^ i_wb_slow_rd_we
                               ^ (^i_wb_mem0_rd) ^ i_wb_mem0_rd_we
                               ^ (^i_wb_mem1_rd) ^ i_wb_mem1_rd_we
                               ^ (^i_wb_alu0_rd) ^ i_wb_alu0_rd_we
                               ^ (^i_wb_alu1_rd) ^ i_wb_alu1_rd_we
                               ^ (P_ENABLE_MEM1_WB ? 1'b0 :
                                  (i_wb_mem1_valid ^ (^i_wb_mem1_tag) ^ (^i_wb_mem1_data)
                                   ^ i_wb_mem1_exc_valid ^ (^i_wb_mem1_exc_cause) ^ (^i_wb_mem1_tval)))
                               ^ (P_ENABLE_ALU1_WB ? 1'b0 :
                                  (i_wb_alu1_valid ^ (^i_wb_alu1_tag) ^ (^i_wb_alu1_data)
                                   ^ i_wb_alu1_exc_valid ^ (^i_wb_alu1_exc_cause) ^ (^i_wb_alu1_tval)))
                               ^ (p_has_c2 ? 1'b0 :
                                  (i_alloc2_valid ^ (^i_alloc2_pc) ^ i_alloc2_is_rvc ^ (^i_alloc2_rd)
                                   ^ i_alloc2_rd_we ^ i_alloc2_is_store ^ i_alloc2_is_serial
                                   ^ i_alloc2_exc_valid ^ (^i_alloc2_exc_cause) ^ (^i_alloc2_tval)
                                   ^ (^i_rob_rtag4) ^ (^i_rob_rtag5)
                                   ^ (^i_rob_done_rtag4) ^ (^i_rob_done_rtag5)
                                   ^ (^head_p2) ^ (^head_p3) ^ (^tail_p2) ^ (^tail_p3) ^ (^h2_data) ^ h2_is_store ^ h2_rd_we ^ (^h2_rd)));

endmodule

`default_nettype wire
