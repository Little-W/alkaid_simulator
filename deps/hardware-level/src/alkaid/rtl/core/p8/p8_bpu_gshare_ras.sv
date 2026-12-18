`default_nettype none

// ============================================================================
// Module: p8_bpu_gshare_ras
// Description: 2-Stage Overriding Branch Predictor (BRAM-Rich, Low-LUT):
//   - Stage 1 (IF1, 0-cycle): 16-entry L0 Micro-BTB (RAM32M, 23b intra-16MB
//     target) + 8-entry RAS (1R1W RAM32M) for 0-bubble taken-branch fetch.
//   - Stage 2 (IF2, 1-cycle BRAM):
//     * 2048-entry (1024 sets x 2 ways) L1 BTB in RAMB18E1.
//     * 2-bank 4-table BRAM TAGE: T0 (2048x2b bimodal, RAMB18E1),
//       T1 (2048x14b, 4b GHR), T2 (2048x14b, 10b GHR), T3 (2048x14b, 24b GHR),
//       each in RAMB36E1 using exact 24b pipeline GHR + 9b tags + u bit.
//     * 32-entry 2R1W Loop Predictor (RAM32M, 13 tiles) with 1-entry
//       speculative in-flight iteration tracker for inner-loop exits.
// ============================================================================
module p8_bpu_gshare_ras #(
    parameter int P_XLEN         = 64,
    parameter int P_BTB_ENTRIES  = 512,
    parameter int P_BTB_TAG_BITS = 14,
    parameter int P_PHT_ENTRIES  = 2048,
    parameter int P_GHR_BITS     = 32,
    parameter int P_RAS_ENTRIES  = 8,
    parameter int P_TAGE_META_W  = 12
) (
    input  wire logic                             clk,
    input  wire logic                             rst_n,
    input  wire logic                             i_flush,

    // Pipeline redirect / align-stage static JAL redirect
    input  wire logic                             i_redirect_valid,
    input  wire logic                             i_align_redir_valid,
    input  wire logic                             i_align_redir_is_call,
    input  wire logic [P_XLEN-1:0]                i_align_redir_link_pc,
    input  wire logic [P_GHR_BITS-1:0]            i_align_redir_ghr,
    input  wire logic [$clog2(P_RAS_ENTRIES)-1:0] i_align_redir_ras_tos,

    // IF1 0-cycle L0 prediction port
    input  wire logic                             i_req_valid,
    input  wire logic [P_XLEN-1:0]                i_pc,
    output logic                                  o_pred_hit,
    output logic                                  o_pred_taken,
    output logic [P_XLEN-1:0]                     o_pred_target,
    output logic [2:0]                            o_pred_br_offset,
    output logic [1:0]                            o_pred_br_type,
    output logic                                  o_pred_is_rvc,
    output logic [P_GHR_BITS-1:0]                 o_pred_ghr,
    output logic [$clog2(P_RAS_ENTRIES)-1:0]      o_pred_ras_tos,
    output logic [P_TAGE_META_W-1:0]              o_pred_tage_meta,

    // IF2 1-cycle L1+TAGE+LP override port
    output logic                                  o_s2_valid,
    output logic                                  o_s2_override_valid,
    output logic [P_XLEN-1:0]                     o_s2_override_next_pc,
    output logic                                  o_s2_pred_taken,
    output logic [P_XLEN-1:0]                     o_s2_pred_target,
    output logic [2:0]                            o_s2_pred_br_offset,
    output logic                                  o_s2_pred_is_rvc,
    output logic [P_GHR_BITS-1:0]                 o_s2_pred_ghr,
    output logic [$clog2(P_RAS_ENTRIES)-1:0]      o_s2_pred_ras_tos,
    output logic [P_TAGE_META_W-1:0]              o_s2_pred_tage_meta,
    output logic                                  o_s2_straddle_take,

    // EX1 resolution & training port
    input  wire logic                             i_upd_valid,
    input  wire logic [P_XLEN-1:0]                i_upd_pc,
    input  wire logic                             i_upd_is_cond,
    input  wire logic                             i_upd_is_call,
    input  wire logic                             i_upd_is_ret,
    input  wire logic                             i_upd_is_rvc,
    input  wire logic                             i_upd_taken,
    input  wire logic [P_XLEN-1:0]                i_upd_target,
    input  wire logic                             i_upd_mispred,
    input  wire logic [P_GHR_BITS-1:0]            i_upd_ghr,
    input  wire logic [$clog2(P_RAS_ENTRIES)-1:0] i_upd_ras_tos,
    input  wire logic [P_TAGE_META_W-1:0]         i_upd_tage_meta
);

    // 2048-entry (1024 sets x 2 ways) L1 BTB fits cleanly in RAMB18E1/RAMB36E1
    localparam int p_btb_sets    = (P_BTB_ENTRIES >= 512) ? 1024 : (P_BTB_ENTRIES / 2);
    localparam int p_btb_idx_w   = $clog2(p_btb_sets);          // 10
    localparam int p_ghr_w       = 24;                          // Exact 24b GHR matching core pipeline
    localparam int p_tage_depth  = 2048;
    localparam int p_tage_idx_w  = 11;
    localparam int p_ttag_w      = 8;
    // Tagged entry: {valid(1), tag(9), u(1), ctr(3)} = 14b (fits in RAMB36E1 2048x18b)
    localparam int p_tage_e_w    = 1 + p_ttag_w + 1 + 3;
    // Loop Predictor: 32 entries x 25b in 2R1W RAM32M (13 RAM32M)
    // {epoch(2), tag(7), dir(1), conf(2), past_iter(6), cur_iter(6), age(1)} = 25b
    localparam int p_lp_depth    = 32;
    localparam int p_lp_idx_w    = 5;
    localparam int p_lp_tag_w    = 5;
    localparam int p_lp_cnt_w    = 5;
    // {tag(5), br_off(3), dir(1), conf(2), past_iter(5), cur_iter(5)} = 21b
    localparam int p_lp_w        = p_lp_tag_w + 3 + 1 + 2 + p_lp_cnt_w + p_lp_cnt_w;
    localparam int p_ras_ptr_w   = $clog2(P_RAS_ENTRIES);       // 3
    localparam int p_tgt_w       = (P_XLEN > 21) ? 20 : (P_XLEN - 1);
    // BTB entry: {epoch(2), tag(14), tgt(XLEN-1), br_off(3), br_type(2), is_rvc(1)} = 85b (RV64)
    localparam int p_btb_tag_w   = (P_BTB_TAG_BITS > 8) ? 8 : P_BTB_TAG_BITS;
    localparam int p_btb_w       = 2 + p_btb_tag_w + p_tgt_w + 3 + 2 + 1;
    // L0 Micro-BTB: 16 entries in RAM32M: {tag(10), tgt(23), br_off(3), br_type(2), is_rvc(1)} = 39b (7 RAM32M)
    localparam int p_l0_entries  = 16;
    localparam int p_l0_idx_w    = 4;
    localparam int p_l0_tag_w    = 8;
    localparam int p_l0_tgt_w    = p_tgt_w;
    localparam int p_l0_w        = p_l0_tag_w + p_l0_tgt_w + 3 + 2 + 1;

    localparam logic [1:0] p_br_cond = 2'b00;
    localparam logic [1:0] p_br_jal  = 2'b01;
    localparam logic [1:0] p_br_call = 2'b10;
    localparam logic [1:0] p_br_ret  = 2'b11;

    logic unused_bpu_hi;
    assign unused_bpu_hi = i_pc[0]
        ^ i_upd_pc[0]
        ^ i_upd_target[0]
        ^ i_align_redir_link_pc[0]
        ^ (^i_upd_ghr[P_GHR_BITS-1:p_ghr_w])
        ^ (^i_align_redir_ghr[P_GHR_BITS-1:p_ghr_w])
        ^ (^i_upd_tage_meta[P_TAGE_META_W-1:6])
        ^ (^i_pc[P_XLEN-1 : 4 + p_btb_idx_w + p_btb_tag_w])
        ^ (^i_upd_pc[P_XLEN-1 : 4 + p_btb_idx_w + p_btb_tag_w])
        ^ (P_PHT_ENTRIES == 0);

    // ------------------------------------------------------------------------
    // Storage arrays (BRAM for L1 BTB + 4-table TAGE; RAM32M for L0/RAS/LP)
    // ------------------------------------------------------------------------
    logic [p_btb_w-1:0]     btb_w0_ram [0:p_btb_sets-1];
    logic [p_btb_w-1:0]     btb_w1_ram [0:p_btb_sets-1];

    // 2-bank T0 Bimodal (2048 x 2b per bank -> RAMB18E1)
    logic [1:0]             t0_b0_ram  [0:p_tage_depth-1];
    logic [1:0]             t0_b1_ram  [0:p_tage_depth-1];

    // 2-bank T1 Tagged Short-GHR 4b (2048 x 14b per bank -> RAMB36E1)
    logic [p_tage_e_w-1:0]  t1_b0_ram  [0:p_tage_depth-1];
    logic [p_tage_e_w-1:0]  t1_b1_ram  [0:p_tage_depth-1];

    // 2-bank T2 Tagged Mid-GHR 10b (2048 x 14b per bank -> RAMB36E1)
    logic [p_tage_e_w-1:0]  t2_b0_ram  [0:p_tage_depth-1];
    logic [p_tage_e_w-1:0]  t2_b1_ram  [0:p_tage_depth-1];

    // 2-bank T3 Tagged Long-GHR 24b (2048 x 14b per bank -> RAMB36E1)
    logic [p_tage_e_w-1:0]  t3_b0_ram  [0:p_tage_depth-1];
    logic [p_tage_e_w-1:0]  t3_b1_ram  [0:p_tage_depth-1];

    // 32-entry 2R1W Loop Predictor (RAM32M: 1 read in IF2, 1 read + 1 write in EX1)
    logic [p_lp_depth-1:0]  lp_valid_q;
    logic [p_lp_w-1:0]      lp_ram     [0:p_lp_depth-1];

    // Flush epoch (2-bit, non-zero; avoids resetting BTB/LP arrays on i_flush)
    logic [1:0]             btb_epoch_q;

    // 8-entry RAS (1R1W RAM32M; read in IF1, pipelined to IF2)
    logic [p_tgt_w-1:0]     ras_ram    [0:P_RAS_ENTRIES-1];

    // 16-entry L0 Micro-BTB (RAM32M + 16-bit valid FF)
    logic [p_l0_entries-1:0] l0_valid_q;
    logic [p_l0_w-1:0]       l0_ram    [0:p_l0_entries-1];

`ifndef SYNTHESIS
    initial begin
        for (int i = 0; i < p_btb_sets; i = i + 1) begin
            btb_w0_ram[i] = '0;
            btb_w1_ram[i] = '0;
        end
        for (int i = 0; i < p_tage_depth; i = i + 1) begin
            t0_b0_ram[i] = 2'b01;
            t0_b1_ram[i] = 2'b01;
            t1_b0_ram[i] = '0;
            t1_b1_ram[i] = '0;
            t2_b0_ram[i] = '0;
            t2_b1_ram[i] = '0;
            t3_b0_ram[i] = '0;
            t3_b1_ram[i] = '0;
        end
        for (int i = 0; i < p_lp_depth; i = i + 1) begin
            lp_ram[i] = '0;
        end
        for (int i = 0; i < P_RAS_ENTRIES; i = i + 1) begin
            ras_ram[i] = '0;
        end
        for (int i = 0; i < p_l0_entries; i = i + 1) begin
            l0_ram[i] = '0;
        end
    end
`endif

    // ------------------------------------------------------------------------
    // Index & Tag hash functions (11-bit index, 9-bit tag -> low-LUT folds)
    // Geometric GHR lengths: T1=4, T2=10, T3=24 (exact pipeline GHR)
    // ------------------------------------------------------------------------
    function automatic logic [p_tage_idx_w-1:0] f_t1_idx(input logic [P_XLEN-1:0] pc, input logic [p_ghr_w-1:0] ghr);
        f_t1_idx = pc[4 +: p_tage_idx_w] ^ {ghr[3:0], ghr[3:0], ghr[2:0]};
    endfunction

    function automatic logic [p_ttag_w-1:0] f_t1_tag(input logic [P_XLEN-1:0] pc, input logic [p_ghr_w-1:0] ghr);
        f_t1_tag = pc[4 +: p_ttag_w] ^ {ghr[3:0], ghr[3:0]};
    endfunction

    function automatic logic [p_tage_idx_w-1:0] f_t2_idx(input logic [P_XLEN-1:0] pc, input logic [p_ghr_w-1:0] ghr);
        f_t2_idx = pc[4 +: p_tage_idx_w] ^ {ghr[9:0], ghr[0]};
    endfunction

    function automatic logic [p_ttag_w-1:0] f_t2_tag(input logic [P_XLEN-1:0] pc, input logic [p_ghr_w-1:0] ghr);
        f_t2_tag = pc[4 +: p_ttag_w] ^ ghr[7:0] ^ {6'd0, ghr[9:8]};
    endfunction

    function automatic logic [p_tage_idx_w-1:0] f_t3_idx(input logic [P_XLEN-1:0] pc, input logic [p_ghr_w-1:0] ghr);
        f_t3_idx = pc[4 +: p_tage_idx_w] ^ ghr[10:0] ^ ghr[21:11] ^ {ghr[23:22], 9'd0};
    endfunction

    function automatic logic [p_ttag_w-1:0] f_t3_tag(input logic [P_XLEN-1:0] pc, input logic [p_ghr_w-1:0] ghr);
        f_t3_tag = pc[4 +: p_ttag_w] ^ ghr[7:0] ^ ghr[15:8] ^ ghr[23:16];
    endfunction

    function automatic logic [p_lp_idx_w-1:0] f_lp_idx(input logic [9:0] pc_blk10);
        f_lp_idx = pc_blk10[4:0] ^ pc_blk10[9:5];
    endfunction

    // ------------------------------------------------------------------------
    // Speculative 24-bit GHR, RAS TOS, & 1-entry Loop Speculative Tracker
    // ------------------------------------------------------------------------
    logic [p_ghr_w-1:0]        ghr_q;
    logic [p_ras_ptr_w-1:0]    ras_tos_q;
    logic [3:0]                use_alt_q;
    logic [3:0]                alloc_lfsr_q;

    // 1-entry speculative in-flight iteration counter for active inner loop
    logic                      lp_if_v_q;
    logic [11:0]               lp_if_pc_q;
    logic [3:0]                lp_if_cnt_q;

    // ------------------------------------------------------------------------
    // IF1 Combinational L0 Lookup & BRAM Address Generation
    // ------------------------------------------------------------------------
    logic [p_btb_idx_w-1:0]    if1_btb_idx;
    logic [p_btb_tag_w-1:0] if1_btb_tag;
    logic [p_tage_idx_w-1:0]   if1_t0_idx;
    logic [p_tage_idx_w-1:0]   if1_t1_idx;
    logic [p_ttag_w-1:0]       if1_t1_tag;
    logic [p_tage_idx_w-1:0]   if1_t2_idx;
    logic [p_ttag_w-1:0]       if1_t2_tag;
    logic [p_tage_idx_w-1:0]   if1_t3_idx;
    logic [p_ttag_w-1:0]       if1_t3_tag;

    // Effective GHR & RAS TOS for IF1 lookup (bypass recovery + S2 NT cond branch)
    logic                   s2_nt_cond;
    logic [p_ghr_w-1:0]     eff_ghr;
    logic [p_ras_ptr_w-1:0] eff_ras_tos;

    assign eff_ghr = (i_upd_valid && i_upd_mispred)
                   ? (i_upd_is_cond ? {i_upd_ghr[p_ghr_w-2:0], i_upd_taken} : i_upd_ghr[p_ghr_w-1:0])
                   : i_align_redir_valid
                   ? i_align_redir_ghr[p_ghr_w-1:0]
                   : s2_nt_cond
                   ? {ghr_q[p_ghr_w-2:0], 1'b0}
                   : ghr_q;

    assign eff_ras_tos = (i_upd_valid && i_upd_mispred)
                       ? (i_upd_is_call ? (i_upd_ras_tos + p_ras_ptr_w'(1))
                        : i_upd_is_ret  ? (i_upd_ras_tos - p_ras_ptr_w'(1))
                        :                 i_upd_ras_tos)
                       : i_align_redir_valid
                       ? (i_align_redir_is_call ? (i_align_redir_ras_tos + p_ras_ptr_w'(1)) : i_align_redir_ras_tos)
                       : ras_tos_q;

    assign if1_btb_idx = i_pc[4 +: p_btb_idx_w];
    assign if1_btb_tag = i_pc[4 + p_btb_idx_w +: p_btb_tag_w];
    assign if1_t0_idx  = i_pc[4 +: p_tage_idx_w];
    assign if1_t1_idx  = f_t1_idx(i_pc, eff_ghr);
    assign if1_t1_tag  = f_t1_tag(i_pc, eff_ghr);
    assign if1_t2_idx  = f_t2_idx(i_pc, eff_ghr);
    assign if1_t2_tag  = f_t2_tag(i_pc, eff_ghr);
    assign if1_t3_idx  = f_t3_idx(i_pc, eff_ghr);
    assign if1_t3_tag  = f_t3_tag(i_pc, eff_ghr);

    logic [p_l0_idx_w-1:0]     if1_l0_idx;
    logic [p_l0_tag_w-1:0]     if1_l0_tag;
    logic [p_l0_w-1:0]         if1_l0_rd;
    logic [p_l0_tag_w-1:0]     l0_rd_tag;
    logic [p_l0_tgt_w-1:0]     l0_rd_tgt;
    logic [2:0]                l0_rd_off;
    logic [1:0]                l0_rd_type;
    logic                      l0_rd_rvc;
    logic                      l0_hit_raw;
    logic                      l0_hit;
    logic                      l0_is_straddle;
    logic                      l0_taken_raw;
    logic                      l0_taken;
    logic [P_XLEN-1:0]         l0_target_full;
    logic [p_tgt_w-1:0]        if1_ras_top;

    assign if1_l0_idx     = i_pc[4 +: p_l0_idx_w];
    assign if1_l0_tag     = i_pc[4 + p_l0_idx_w +: p_l0_tag_w];
    assign if1_l0_rd      = l0_ram[if1_l0_idx];
    assign {l0_rd_tag, l0_rd_tgt, l0_rd_off, l0_rd_type, l0_rd_rvc} = if1_l0_rd;
    assign if1_ras_top    = ras_ram[eff_ras_tos];

    assign l0_hit_raw     = (!i_redirect_valid) && l0_valid_q[if1_l0_idx]
                         && (l0_rd_tag == if1_l0_tag) && (l0_rd_off >= i_pc[3:1]);
    assign l0_hit         = i_req_valid && l0_hit_raw;
    assign l0_is_straddle = (l0_rd_off == 3'd7) && (!l0_rd_rvc);
    assign l0_taken_raw   = l0_hit_raw && (!l0_is_straddle);
    assign l0_taken       = i_req_valid && l0_taken_raw;
    generate
        if (P_XLEN > (p_tgt_w + 1)) begin : g_l0_tgt_win
            assign l0_target_full = {
                i_pc[P_XLEN-1:p_tgt_w+1],
                ((l0_rd_type == p_br_ret) ? if1_ras_top : l0_rd_tgt),
                1'b0
            };
        end
        else begin : g_l0_tgt_full
            assign l0_target_full = {((l0_rd_type == p_br_ret) ? if1_ras_top : l0_rd_tgt), 1'b0};
        end
    endgenerate

    assign o_pred_hit       = l0_hit_raw;
    assign o_pred_taken     = l0_taken_raw;
    assign o_pred_target    = l0_target_full;
    assign o_pred_br_offset = l0_rd_off;
    assign o_pred_br_type   = l0_rd_type;
    assign o_pred_is_rvc    = l0_rd_rvc;
    assign o_pred_ras_tos   = eff_ras_tos;
    assign o_pred_tage_meta = '0;

    generate
        if (P_GHR_BITS > p_ghr_w) begin : g_pred_ghr_zext
            assign o_pred_ghr = {{(P_GHR_BITS - p_ghr_w){1'b0}}, eff_ghr};
        end
        else begin : g_pred_ghr_exact
            assign o_pred_ghr = eff_ghr[P_GHR_BITS-1:0];
        end
    endgenerate

    // ------------------------------------------------------------------------
    // EX1 Update Write-Side Logic (BTB, 4-table TAGE, LP)
    // ------------------------------------------------------------------------
    logic [p_btb_idx_w-1:0]    upd_btb_idx;
    logic [p_btb_tag_w-1:0] upd_btb_tag;
    logic                      upd_way;
    logic [p_tage_idx_w-1:0]   upd_t0_idx;
    logic [p_tage_idx_w-1:0]   upd_t1_idx;
    logic [p_ttag_w-1:0]       upd_t1_tag;
    logic [p_tage_idx_w-1:0]   upd_t2_idx;
    logic [p_ttag_w-1:0]       upd_t2_tag;
    logic [p_tage_idx_w-1:0]   upd_t3_idx;
    logic [p_ttag_w-1:0]       upd_t3_tag;
    logic [p_ghr_w-1:0]        upd_ghr_24;

    assign upd_btb_idx = i_upd_pc[4 +: p_btb_idx_w];
    assign upd_btb_tag = i_upd_pc[4 + p_btb_idx_w +: p_btb_tag_w];
    assign upd_way     = i_upd_pc[3] ^ i_upd_pc[2];
    assign upd_ghr_24  = i_upd_ghr[p_ghr_w-1:0];
    assign upd_t0_idx  = i_upd_pc[4 +: p_tage_idx_w];
    assign upd_t1_idx  = f_t1_idx(i_upd_pc, upd_ghr_24);
    assign upd_t1_tag  = f_t1_tag(i_upd_pc, upd_ghr_24);
    assign upd_t2_idx  = f_t2_idx(i_upd_pc, upd_ghr_24);
    assign upd_t2_tag  = f_t2_tag(i_upd_pc, upd_ghr_24);
    assign upd_t3_idx  = f_t3_idx(i_upd_pc, upd_ghr_24);
    assign upd_t3_tag  = f_t3_tag(i_upd_pc, upd_ghr_24);

    // Unpack 6-bit TAGE metadata: {prov[1:0], alt_diff(1), ctr[2:0]}
    // prov: 2'd0=T0, 2'd1=T1, 2'd2=T2, 2'd3=T3
    logic [1:0] upd_prov;
    logic       upd_alt_diff;
    logic [2:0] upd_ctr_old;
    logic       upd_cond_en;
    logic       upd_t0_we;
    logic [1:0] upd_t0_ctr_new;
    logic [2:0] upd_ctr_new;
    logic       upd_u_new;
    logic [2:0] upd_alloc_ctr;
    logic       upd_t1_we, upd_t2_we, upd_t3_we;
    logic [p_tage_e_w-1:0] upd_t1_wdata, upd_t2_wdata, upd_t3_wdata;

    assign upd_prov      = i_upd_tage_meta[5:4];
    assign upd_alt_diff  = i_upd_tage_meta[3];
    assign upd_ctr_old   = i_upd_tage_meta[2:0];
    assign upd_cond_en   = (!i_flush) && i_upd_valid && i_upd_is_cond;

    // 2-bit saturating update for T0 bimodal
    assign upd_t0_ctr_new = i_upd_taken
                          ? ((upd_ctr_old[1:0] == 2'b11) ? 2'b11 : (upd_ctr_old[1:0] + 2'b01))
                          : ((upd_ctr_old[1:0] == 2'b00) ? 2'b00 : (upd_ctr_old[1:0] - 2'b01));

    // 3-bit saturating update for tagged provider
    assign upd_ctr_new = i_upd_taken
                       ? ((upd_ctr_old == 3'b111) ? 3'b111 : (upd_ctr_old + 3'b001))
                       : ((upd_ctr_old == 3'b000) ? 3'b000 : (upd_ctr_old - 3'b001));

    // Useful bit: 1 if provider beat altpred; 0 on mispredict
    assign upd_u_new     = (!i_upd_mispred) && upd_alt_diff;
    // Weakly biased counter on new allocation (100 for T, 011 for NT)
    assign upd_alloc_ctr = i_upd_taken ? 3'b100 : 3'b011;

    // Allocation on mispredict: allocate into a strictly longer table
    logic alloc_t1, alloc_t2, alloc_t3;
    always_comb begin
        alloc_t1 = 1'b0;
        alloc_t2 = 1'b0;
        alloc_t3 = 1'b0;
        if (upd_cond_en && i_upd_mispred) begin
            case (upd_prov)
                2'd0: begin
                    if (alloc_lfsr_q[0])      alloc_t1 = 1'b1;
                    else if (alloc_lfsr_q[1]) alloc_t2 = 1'b1;
                    else                      alloc_t3 = 1'b1;
                end
                2'd1: begin
                    if (alloc_lfsr_q[0]) alloc_t2 = 1'b1;
                    else                 alloc_t3 = 1'b1;
                end
                2'd2:    alloc_t3 = 1'b1;
                default: ; // T3: no longer table
            endcase
        end
    end

    assign upd_t0_we = upd_cond_en && (upd_prov == 2'd0);
    assign upd_t1_we = upd_cond_en && ((upd_prov == 2'd1) || alloc_t1);
    assign upd_t2_we = upd_cond_en && ((upd_prov == 2'd2) || alloc_t2);
    assign upd_t3_we = upd_cond_en && ((upd_prov == 2'd3) || alloc_t3);

    assign upd_t1_wdata = (upd_prov == 2'd1)
                        ? {1'b1, upd_t1_tag, upd_u_new, upd_ctr_new}
                        : {1'b1, upd_t1_tag, 1'b0,      upd_alloc_ctr};
    assign upd_t2_wdata = (upd_prov == 2'd2)
                        ? {1'b1, upd_t2_tag, upd_u_new, upd_ctr_new}
                        : {1'b1, upd_t2_tag, 1'b0,      upd_alloc_ctr};
    assign upd_t3_wdata = (upd_prov == 2'd3)
                        ? {1'b1, upd_t3_tag, upd_u_new, upd_ctr_new}
                        : {1'b1, upd_t3_tag, 1'b0,      upd_alloc_ctr};

    // Loop Predictor EX1 RMW update (read port B of 2R1W RAM32M)
    logic [p_lp_idx_w-1:0] upd_lp_idx;
    logic [p_lp_tag_w-1:0] upd_lp_tag;
    logic [2:0]            upd_lp_off;
    logic [p_lp_w-1:0]     upd_lp_rd;
    logic [p_lp_tag_w-1:0] upd_lp_rtag;
    logic [2:0]            upd_lp_roff;
    logic                  upd_lp_dir;
    logic [1:0]            upd_lp_conf;
    logic [p_lp_cnt_w-1:0] upd_lp_past;
    logic [p_lp_cnt_w-1:0] upd_lp_cur;
    logic                  upd_lp_hit;
    logic                  upd_lp_we;
    logic [p_lp_w-1:0]     upd_lp_wdata;

    assign upd_lp_idx = f_lp_idx(i_upd_pc[13:4]);
    assign upd_lp_tag = i_upd_pc[13:9];
    assign upd_lp_off = i_upd_pc[3:1];
    assign upd_lp_rd  = lp_ram[upd_lp_idx];
    assign {upd_lp_rtag, upd_lp_roff, upd_lp_dir, upd_lp_conf, upd_lp_past, upd_lp_cur} = upd_lp_rd;
    assign upd_lp_hit = lp_valid_q[upd_lp_idx] && (upd_lp_rtag == upd_lp_tag) && (upd_lp_roff == upd_lp_off);

    logic [p_lp_cnt_w-1:0] lp_cur_inc;
    logic                  lp_exceeded;
    logic [1:0]            lp_conf_inc;
    logic [1:0]            lp_conf_new;
    assign lp_cur_inc  = (&upd_lp_cur) ? {p_lp_cnt_w{1'b1}} : (upd_lp_cur + p_lp_cnt_w'(1));
    assign lp_exceeded = (upd_lp_past != '0) && (upd_lp_cur >= upd_lp_past);
    assign lp_conf_inc = (upd_lp_conf == 2'd3) ? 2'd3 : (upd_lp_conf + 2'd1);
    assign lp_conf_new = (upd_lp_past == '0) ? 2'd1 : 2'd0;

    always_comb begin
        upd_lp_we    = 1'b0;
        upd_lp_wdata = upd_lp_rd;
        if (upd_cond_en) begin
            if (upd_lp_hit) begin
                upd_lp_we = 1'b1;
                if (i_upd_taken == upd_lp_dir) begin
                    upd_lp_wdata = {
                        upd_lp_tag, upd_lp_off, upd_lp_dir,
                        (lp_exceeded ? 2'd0 : upd_lp_conf),
                        (lp_exceeded ? {p_lp_cnt_w{1'b0}} : upd_lp_past),
                        lp_cur_inc
                    };
                end
                else if (upd_lp_cur == '0) begin
                    upd_lp_wdata = {upd_lp_tag, upd_lp_off, i_upd_taken, 2'd0, {p_lp_cnt_w{1'b0}}, p_lp_cnt_w'(1)};
                end
                else if (upd_lp_cur == upd_lp_past) begin
                    upd_lp_wdata = {upd_lp_tag, upd_lp_off, upd_lp_dir, lp_conf_inc, upd_lp_past, {p_lp_cnt_w{1'b0}}};
                end
                else begin
                    upd_lp_wdata = {upd_lp_tag, upd_lp_off, upd_lp_dir, lp_conf_new, upd_lp_cur, {p_lp_cnt_w{1'b0}}};
                end
            end
            else if ((!lp_valid_q[upd_lp_idx]) || (upd_lp_conf == 2'd0) || (i_upd_mispred && (upd_lp_conf < 2'd2))) begin
                upd_lp_we    = 1'b1;
                upd_lp_wdata = {upd_lp_tag, upd_lp_off, i_upd_taken, 2'd0, {p_lp_cnt_w{1'b0}}, p_lp_cnt_w'(1)};
            end
        end
    end

    logic [1:0] upd_br_type;
    assign upd_br_type = i_upd_is_ret  ? p_br_ret
                       : i_upd_is_call ? p_br_call
                       : i_upd_is_cond ? p_br_cond
                       : p_br_jal;

    logic upd_in_tgt_win;
    generate
        if (P_XLEN > (p_tgt_w + 1)) begin : g_upd_tgt_win
            assign upd_in_tgt_win = (i_upd_target[P_XLEN-1:p_tgt_w+1] == i_upd_pc[P_XLEN-1:p_tgt_w+1]);
        end
        else begin : g_upd_tgt_win_all
            assign upd_in_tgt_win = 1'b1;
        end
    endgenerate

    logic [p_btb_w-1:0] upd_btb_entry;
    assign upd_btb_entry = {
        btb_epoch_q,
        upd_btb_tag,
        i_upd_target[p_tgt_w:1],
        i_upd_pc[3:1],
        upd_br_type,
        i_upd_is_rvc
    };

    // ------------------------------------------------------------------------
    // IF2 Pipeline registers (synchronous BRAM read outputs)
    // ------------------------------------------------------------------------
    logic                      s2_valid_q;
    logic [P_XLEN-1:4]         s2_pc_hi_q;
    logic [p_tgt_w-4:0]        s2_pc_hi_inc_q;
    logic [p_btb_tag_w-1:0] s2_tag_q;
    logic [2:0]                s2_min_off_q;
    logic [p_ghr_w-1:0]        s2_ghr_q;
    logic [p_ras_ptr_w-1:0]    s2_ras_tos_q;
    logic [p_tgt_w-1:0]        s2_ras_top_q;
    logic [p_ttag_w-1:0]       s2_t1_tag_q;
    logic [p_ttag_w-1:0]       s2_t2_tag_q;
    logic [p_ttag_w-1:0]       s2_t3_tag_q;
    logic                      s2_l0_taken_q;
    logic                      s2_l0_is_ret_q;
    logic [p_l0_tgt_w-1:0]     s2_l0_tgt_q;
    logic [2:0]                s2_l0_off_q;

    logic [p_btb_w-1:0]        s2_btb_w0_q;
    logic [p_btb_w-1:0]        s2_btb_w1_q;
    logic [1:0]                s2_t0_b0_q;
    logic [1:0]                s2_t0_b1_q;
    logic [p_tage_e_w-1:0]     s2_t1_b0_q;
    logic [p_tage_e_w-1:0]     s2_t1_b1_q;
    logic [p_tage_e_w-1:0]     s2_t2_b0_q;
    logic [p_tage_e_w-1:0]     s2_t2_b1_q;
    logic [p_tage_e_w-1:0]     s2_t3_b0_q;
    logic [p_tage_e_w-1:0]     s2_t3_b1_q;

    // ------------------------------------------------------------------------
    // IF2 TAGE resolution for Bank 0 and Bank 1 (4-table: T0/T1/T2/T3)
    // ------------------------------------------------------------------------
    logic                b0_t1_v,  b1_t1_v,  b0_t2_v,  b1_t2_v,  b0_t3_v,  b1_t3_v;
    logic [p_ttag_w-1:0] b0_t1_tg, b1_t1_tg, b0_t2_tg, b1_t2_tg, b0_t3_tg, b1_t3_tg;
    logic                b0_t1_u,  b1_t1_u,  b0_t2_u,  b1_t2_u,  b0_t3_u,  b1_t3_u;
    logic [2:0]          b0_t1_c,  b1_t1_c,  b0_t2_c,  b1_t2_c,  b0_t3_c,  b1_t3_c;

    assign {b0_t1_v, b0_t1_tg, b0_t1_u, b0_t1_c} = s2_t1_b0_q;
    assign {b1_t1_v, b1_t1_tg, b1_t1_u, b1_t1_c} = s2_t1_b1_q;
    assign {b0_t2_v, b0_t2_tg, b0_t2_u, b0_t2_c} = s2_t2_b0_q;
    assign {b1_t2_v, b1_t2_tg, b1_t2_u, b1_t2_c} = s2_t2_b1_q;
    assign {b0_t3_v, b0_t3_tg, b0_t3_u, b0_t3_c} = s2_t3_b0_q;
    assign {b1_t3_v, b1_t3_tg, b1_t3_u, b1_t3_c} = s2_t3_b1_q;

    logic b0_t1_hit, b1_t1_hit, b0_t2_hit, b1_t2_hit, b0_t3_hit, b1_t3_hit;
    assign b0_t1_hit = b0_t1_v && (b0_t1_tg == s2_t1_tag_q);
    assign b1_t1_hit = b1_t1_v && (b1_t1_tg == s2_t1_tag_q);
    assign b0_t2_hit = b0_t2_v && (b0_t2_tg == s2_t2_tag_q);
    assign b1_t2_hit = b1_t2_v && (b1_t2_tg == s2_t2_tag_q);
    assign b0_t3_hit = b0_t3_v && (b0_t3_tg == s2_t3_tag_q);
    assign b1_t3_hit = b1_t3_v && (b1_t3_tg == s2_t3_tag_q);

    logic [1:0] b0_prov, b1_prov;
    logic [2:0] b0_p_ctr, b1_p_ctr;
    logic       b0_p_u,   b1_p_u;
    logic       b0_p_tkn, b1_p_tkn;
    logic       b0_alt_tkn, b1_alt_tkn;
    logic       b0_weak,  b1_weak;
    logic       b0_tage_tkn, b1_tage_tkn;
    logic [5:0] b0_meta6, b1_meta6;

    logic b0_t1_ua, b0_t2_ua, b0_t3_ua;
    logic b1_t1_ua, b1_t2_ua, b1_t3_ua;
    logic b0_t1_eff, b0_t2_eff, b0_t3_eff;
    logic b1_t1_eff, b1_t2_eff, b1_t3_eff;

    assign b0_t1_ua  = use_alt_q[3] && (!b0_t1_u) && ((b0_t1_c == 3'b011) || (b0_t1_c == 3'b100));
    assign b0_t2_ua  = use_alt_q[3] && (!b0_t2_u) && ((b0_t2_c == 3'b011) || (b0_t2_c == 3'b100));
    assign b0_t3_ua  = use_alt_q[3] && (!b0_t3_u) && ((b0_t3_c == 3'b011) || (b0_t3_c == 3'b100));
    assign b0_t1_eff = b0_t1_ua ? s2_t0_b0_q[1] : b0_t1_c[2];
    assign b0_t2_eff = b0_t2_ua ? (b0_t1_hit ? b0_t1_c[2] : s2_t0_b0_q[1]) : b0_t2_c[2];
    assign b0_t3_eff = b0_t3_ua ? (b0_t2_hit ? b0_t2_c[2] : b0_t1_hit ? b0_t1_c[2] : s2_t0_b0_q[1]) : b0_t3_c[2];

    assign b0_prov    = b0_t3_hit ? 2'd3 : b0_t2_hit ? 2'd2 : b0_t1_hit ? 2'd1 : 2'd0;
    assign b0_p_ctr   = b0_t3_hit ? b0_t3_c : b0_t2_hit ? b0_t2_c : b0_t1_hit ? b0_t1_c : {1'b0, s2_t0_b0_q};
    assign b0_p_u     = 1'b0;
    assign b0_p_tkn   = b0_t3_hit ? b0_t3_c[2] : b0_t2_hit ? b0_t2_c[2] : b0_t1_hit ? b0_t1_c[2] : s2_t0_b0_q[1];
    assign b0_alt_tkn = b0_t3_hit ? (b0_t2_hit ? b0_t2_c[2] : b0_t1_hit ? b0_t1_c[2] : s2_t0_b0_q[1])
                      : b0_t2_hit ? (b0_t1_hit ? b0_t1_c[2] : s2_t0_b0_q[1])
                      :             s2_t0_b0_q[1];
    assign b0_weak    = 1'b0;
    assign b0_tage_tkn = b0_t3_hit ? b0_t3_eff : b0_t2_hit ? b0_t2_eff : b0_t1_hit ? b0_t1_eff : s2_t0_b0_q[1];
    assign b0_meta6   = {b0_prov, (b0_p_tkn != b0_alt_tkn), b0_p_ctr};

    assign b1_t1_ua  = use_alt_q[3] && (!b1_t1_u) && ((b1_t1_c == 3'b011) || (b1_t1_c == 3'b100));
    assign b1_t2_ua  = use_alt_q[3] && (!b1_t2_u) && ((b1_t2_c == 3'b011) || (b1_t2_c == 3'b100));
    assign b1_t3_ua  = use_alt_q[3] && (!b1_t3_u) && ((b1_t3_c == 3'b011) || (b1_t3_c == 3'b100));
    assign b1_t1_eff = b1_t1_ua ? s2_t0_b1_q[1] : b1_t1_c[2];
    assign b1_t2_eff = b1_t2_ua ? (b1_t1_hit ? b1_t1_c[2] : s2_t0_b1_q[1]) : b1_t2_c[2];
    assign b1_t3_eff = b1_t3_ua ? (b1_t2_hit ? b1_t2_c[2] : b1_t1_hit ? b1_t1_c[2] : s2_t0_b1_q[1]) : b1_t3_c[2];

    assign b1_prov    = b1_t3_hit ? 2'd3 : b1_t2_hit ? 2'd2 : b1_t1_hit ? 2'd1 : 2'd0;
    assign b1_p_ctr   = b1_t3_hit ? b1_t3_c : b1_t2_hit ? b1_t2_c : b1_t1_hit ? b1_t1_c : {1'b0, s2_t0_b1_q};
    assign b1_p_u     = 1'b0;
    assign b1_p_tkn   = b1_t3_hit ? b1_t3_c[2] : b1_t2_hit ? b1_t2_c[2] : b1_t1_hit ? b1_t1_c[2] : s2_t0_b1_q[1];
    assign b1_alt_tkn = b1_t3_hit ? (b1_t2_hit ? b1_t2_c[2] : b1_t1_hit ? b1_t1_c[2] : s2_t0_b1_q[1])
                      : b1_t2_hit ? (b1_t1_hit ? b1_t1_c[2] : s2_t0_b1_q[1])
                      :             s2_t0_b1_q[1];
    assign b1_weak    = 1'b0;
    assign b1_tage_tkn = b1_t3_hit ? b1_t3_eff : b1_t2_hit ? b1_t2_eff : b1_t1_hit ? b1_t1_eff : s2_t0_b1_q[1];
    assign b1_meta6   = {b1_prov, (b1_p_tkn != b1_alt_tkn), b1_p_ctr};

    // ------------------------------------------------------------------------
    // IF2 L1 BTB 2-Way Match, Single-Port Loop Predictor, & L0 Override
    // ------------------------------------------------------------------------
    logic [1:0]                w0_ep, w1_ep;
    logic [p_btb_tag_w-1:0] w0_t,  w1_t;
    logic [p_tgt_w-1:0]        w0_tgt, w1_tgt;
    logic [2:0]                w0_off, w1_off;
    logic [1:0]                w0_type, w1_type;
    logic                      w0_rvc, w1_rvc;

    assign {w0_ep, w0_t, w0_tgt, w0_off, w0_type, w0_rvc} = s2_btb_w0_q;
    assign {w1_ep, w1_t, w1_tgt, w1_off, w1_type, w1_rvc} = s2_btb_w1_q;

    logic w0_hit, w1_hit;
    assign w0_hit = s2_valid_q && (w0_ep == btb_epoch_q) && (w0_t == s2_tag_q) && (w0_off >= s2_min_off_q);
    assign w1_hit = s2_valid_q && (w1_ep == btb_epoch_q) && (w1_t == s2_tag_q) && (w1_off >= s2_min_off_q);

    // Parallel IF2 Loop Predictor lookup (indexed purely from s2_pc_hi_q, decoupled from BTB BRAM,
    // with parallel in-flight add/compare off the lp_if_pc_q match path)
    logic [p_lp_idx_w-1:0] lp_rd_idx;
    logic [p_lp_w-1:0]     lp_rd;
    logic [p_lp_tag_w-1:0] lp_tag;
    logic [2:0]            lp_off;
    logic                  lp_dir;
    logic [1:0]            lp_conf;
    logic [p_lp_cnt_w-1:0] lp_past;
    logic [p_lp_cnt_w-1:0] lp_cur;
    logic [11:0]           lp_pc12;
    logic                  lp_use;
    logic                  lp_if_hi_eq;
    logic                  lp_if_lo_eq;
    logic [p_lp_cnt_w-1:0] lp_cur_plus_if;
    logic                  lp_exit_no_if;
    logic                  lp_exit_with_if;
    logic                  lp_pred_no_if;
    logic                  lp_pred_with_if;
    logic                  lp_exit;
    logic                  lp_pred_tkn;
    logic                  w0_lp_match, w1_lp_match;
    logic                  b0_pred_tkn, b1_pred_tkn;

    assign lp_rd_idx       = f_lp_idx(s2_pc_hi_q[13:4]);
    assign lp_rd           = lp_ram[lp_rd_idx];
    assign {lp_tag, lp_off, lp_dir, lp_conf, lp_past, lp_cur} = lp_rd;
    assign lp_pc12         = {s2_pc_hi_q[12:4], lp_off};

    assign lp_use          = lp_valid_q[lp_rd_idx] && (lp_tag == s2_pc_hi_q[13:9]) && (lp_conf >= 2'd2) && (lp_past != '0);
    assign lp_if_hi_eq     = lp_if_v_q && (lp_if_pc_q[11:3] == s2_pc_hi_q[12:4]);
    assign lp_if_lo_eq     = (lp_if_pc_q[2:0] == lp_off);
    assign lp_cur_plus_if  = lp_cur + p_lp_cnt_w'(lp_if_cnt_q);
    assign lp_exit_no_if   = (lp_cur == lp_past);
    assign lp_exit_with_if = (lp_cur_plus_if == lp_past);
    assign lp_pred_no_if   = lp_exit_no_if   ? (!lp_dir) : lp_dir;
    assign lp_pred_with_if = lp_exit_with_if ? (!lp_dir) : lp_dir;
    assign lp_exit         = (lp_if_hi_eq && lp_if_lo_eq) ? lp_exit_with_if : lp_exit_no_if;
    assign lp_pred_tkn     = (lp_if_hi_eq && lp_if_lo_eq) ? lp_pred_with_if : lp_pred_no_if;

    assign w0_lp_match = lp_use && (w0_off == lp_off);
    assign w1_lp_match = lp_use && (w1_off == lp_off);
    assign b0_pred_tkn = w0_lp_match ? lp_pred_tkn : b0_tage_tkn;
    assign b1_pred_tkn = w1_lp_match ? lp_pred_tkn : b1_tage_tkn;

    logic w0_tkn, w1_tkn;
    logic w1_before_w0;
    logic sel_w1;

    assign w0_tkn       = w0_hit && ((w0_type != p_br_cond) || b0_pred_tkn);
    assign w1_tkn       = w1_hit && ((w1_type != p_br_cond) || b1_pred_tkn);
    assign w1_before_w0 = (w1_off < w0_off);

    assign sel_w1 = (w0_tkn && w1_tkn) ? w1_before_w0
                  : w1_tkn             ? 1'b1
                  : w0_tkn             ? 1'b0
                  : (w0_hit && w1_hit) ? w1_before_w0
                  : w1_hit;

    // Parallel per-way L0 mismatch & straddle checks (computed directly from BTB RAM outputs)
    logic w0_is_ret, w1_is_ret;
    logic w0_is_straddle, w1_is_straddle;
    logic w0_l0_mismatch, w1_l0_mismatch;
    logic w0_disagree_tkn, w1_disagree_tkn;

    assign w0_is_ret       = (w0_type == p_br_ret);
    assign w1_is_ret       = (w1_type == p_br_ret);
    assign w0_is_straddle  = (w0_off == 3'd7) && (!w0_rvc);
    assign w1_is_straddle  = (w1_off == 3'd7) && (!w1_rvc);
    assign w0_l0_mismatch  = (w0_off != s2_l0_off_q)
                          || (w0_is_ret != s2_l0_is_ret_q)
                          || ((!w0_is_ret) && (w0_tgt[p_l0_tgt_w-1:0] != s2_l0_tgt_q));
    assign w1_l0_mismatch  = (w1_off != s2_l0_off_q)
                          || (w1_is_ret != s2_l0_is_ret_q)
                          || ((!w1_is_ret) && (w1_tgt[p_l0_tgt_w-1:0] != s2_l0_tgt_q));
    assign w0_disagree_tkn = w0_is_straddle || (!s2_l0_taken_q) || w0_l0_mismatch;
    assign w1_disagree_tkn = w1_is_straddle || (!s2_l0_taken_q) || w1_l0_mismatch;

    logic               s2_hit;
    logic               s2_taken;
    logic [p_tgt_w-1:0] s2_tgt;
    logic [2:0]         s2_off;
    logic [1:0]         s2_type;
    logic               s2_is_rvc;
    logic [11:0]        s2_tage_meta12;
    logic               s2_is_straddle;
    logic               s2_ovr_gate;
    logic               s2_is_ret;
    logic [P_XLEN-1:0]  s2_target_full;
    logic               s2_l1_act_taken;
    logic               s2_tgt_in_win;
    logic               s2_disagree;
    logic               s2_ovr_valid;

    assign s2_hit         = w0_hit || w1_hit;
    assign s2_taken       = w0_tkn || w1_tkn;
    assign s2_tgt         = sel_w1 ? w1_tgt  : w0_tgt;
    assign s2_off         = sel_w1 ? w1_off  : w0_off;
    assign s2_type        = sel_w1 ? w1_type : w0_type;
    assign s2_is_rvc      = sel_w1 ? w1_rvc  : w0_rvc;
    assign s2_tage_meta12 = {b1_meta6, b0_meta6};
    assign s2_is_straddle = sel_w1 ? w1_is_straddle : w0_is_straddle;
    assign s2_ovr_gate    = (!i_flush) && (!i_redirect_valid) && (!i_align_redir_valid)
                         && (!(i_upd_valid && i_upd_mispred));
    assign s2_is_ret      = sel_w1 ? w1_is_ret : w0_is_ret;
    logic [p_tgt_w-1:0] s2_tgt_eff;
    assign s2_tgt_eff = s2_is_ret ? s2_ras_top_q : s2_tgt;
    generate
        if (P_XLEN > (p_tgt_w + 1)) begin : g_s2_tgt_win
            assign s2_target_full = {s2_pc_hi_q[P_XLEN-1:p_tgt_w+1], s2_tgt_eff, 1'b0};
        end
        else begin : g_s2_tgt_full
            assign s2_target_full = {s2_tgt_eff, 1'b0};
        end
    endgenerate
    assign s2_l1_act_taken = s2_taken && (!s2_is_straddle);

    assign s2_tgt_in_win  = 1'b1;
    assign s2_disagree    = (w0_tkn && w1_tkn) ? (w1_before_w0 ? w1_disagree_tkn : w0_disagree_tkn)
                          : w1_tkn             ? w1_disagree_tkn
                          : w0_tkn             ? w0_disagree_tkn
                          :                      s2_l0_taken_q;
    assign s2_ovr_valid   = s2_valid_q && s2_disagree && s2_ovr_gate;
    assign s2_nt_cond     = s2_valid_q && s2_hit && (!s2_l0_taken_q) && (!s2_ovr_valid) && (s2_type == p_br_cond) && s2_ovr_gate;

    // Loop predictor speculative tracker fire signal
    logic s2_lp_fire;
    assign s2_lp_fire = s2_valid_q && s2_hit && (s2_type == p_br_cond) && s2_ovr_gate
                     && lp_use && (s2_off == lp_off);

    // ------------------------------------------------------------------------
    // RAS Write Arbitration (shared single 63b link adder)
    // ------------------------------------------------------------------------
    logic                   upd_call_mispred;
    logic                   align_call_push;
    logic                   s2_call_ovr_push;
    logic                   if1_l0_call_push;
    logic [p_tgt_w-1:0]     ras_link_base;
    logic                   ras_link_rvc;
    logic [p_tgt_w-1:0]     ras_link_calc;
    logic                   ras_wr_en;
    logic [p_ras_ptr_w-1:0] ras_wr_idx;
    logic [p_tgt_w-1:0]     ras_wr_data;

    assign upd_call_mispred = (!i_flush) && i_upd_valid && i_upd_mispred && i_upd_is_call;
    assign align_call_push  = (!i_flush) && (!(i_upd_valid && i_upd_mispred))
                           && i_align_redir_valid && i_align_redir_is_call;
    assign s2_call_ovr_push = s2_ovr_valid && s2_taken && (s2_type == p_br_call);
    assign if1_l0_call_push = (!i_flush) && (!i_redirect_valid) && (!i_align_redir_valid)
                           && (!(i_upd_valid && i_upd_mispred)) && (!s2_ovr_valid)
                           && l0_taken && (l0_rd_type == p_br_call);

    logic [3:0]             s2_ras_lo_sum;
    logic [p_tgt_w-1:0]     s2_ras_link_calc;

    assign s2_ras_lo_sum    = {1'b0, s2_off} + (s2_is_rvc ? 4'd1 : 4'd2);
    assign s2_ras_link_calc = {
        s2_ras_lo_sum[3] ? s2_pc_hi_inc_q : s2_pc_hi_q[p_tgt_w:4],
        s2_ras_lo_sum[2:0]
    };

    assign ras_link_base    = upd_call_mispred ? i_upd_pc[p_tgt_w:1]
                            :                    {i_pc[p_tgt_w:4], l0_rd_off};
    assign ras_link_rvc     = upd_call_mispred ? i_upd_is_rvc
                            :                    l0_rd_rvc;
    assign ras_link_calc    = {
        ras_link_base[p_tgt_w-1:1] + {{(p_tgt_w-2){1'b0}}, (!ras_link_rvc) || ras_link_base[0]},
        ras_link_base[0] ^ ras_link_rvc
    };

    assign ras_wr_en   = upd_call_mispred || align_call_push || s2_call_ovr_push || if1_l0_call_push;
    assign ras_wr_idx  = upd_call_mispred ? (i_upd_ras_tos + p_ras_ptr_w'(1))
                       : align_call_push  ? (i_align_redir_ras_tos + p_ras_ptr_w'(1))
                       : s2_call_ovr_push ? (s2_ras_tos_q + p_ras_ptr_w'(1))
                       :                    (ras_tos_q + p_ras_ptr_w'(1));
    assign ras_wr_data = align_call_push  ? i_align_redir_link_pc[p_tgt_w:1]
                       : s2_call_ovr_push ? s2_ras_link_calc
                       :                    ras_link_calc;

    // ------------------------------------------------------------------------
    // L0 Micro-BTB update (intra-16MB window or RET)
    // ------------------------------------------------------------------------
    logic                  l0_s2_in_win;
    logic                  l0_upd_in_win;
    logic                  l0_warm_s2;
    logic                  l0_inv_s2;
    logic                  l0_upd_ex1_t;
    logic                  l0_upd_ex1_nt;
    logic                  l0_wr_en;
    logic [p_l0_idx_w-1:0] l0_wr_idx;
    logic [p_l0_w-1:0]     l0_wr_data;

    assign l0_s2_in_win  = s2_is_ret || s2_tgt_in_win;
    assign l0_upd_in_win = (upd_br_type == p_br_ret) || upd_in_tgt_win;
    assign l0_warm_s2    = s2_ovr_valid && s2_l1_act_taken && l0_s2_in_win;
    assign l0_inv_s2     = s2_ovr_valid && (!s2_l1_act_taken || !l0_s2_in_win) && s2_l0_taken_q;
    assign l0_upd_ex1_t  = (!i_flush) && i_upd_valid && i_upd_mispred && i_upd_taken && l0_upd_in_win
                        && !((i_upd_pc[3:1] == 3'd7) && (!i_upd_is_rvc));
    assign l0_upd_ex1_nt = (!i_flush) && i_upd_valid && i_upd_mispred && (!i_upd_taken);

    assign l0_wr_en   = l0_upd_ex1_t || l0_warm_s2;
    assign l0_wr_idx  = l0_upd_ex1_t ? i_upd_pc[4 +: p_l0_idx_w] : s2_pc_hi_q[4 +: p_l0_idx_w];
    assign l0_wr_data = l0_upd_ex1_t
                      ? {i_upd_pc[4 + p_l0_idx_w +: p_l0_tag_w], i_upd_target[p_l0_tgt_w:1], i_upd_pc[3:1], upd_br_type, i_upd_is_rvc}
                      : {s2_pc_hi_q[4 + p_l0_idx_w +: p_l0_tag_w], s2_tgt[p_l0_tgt_w-1:0], s2_off, s2_type, s2_is_rvc};

    // ------------------------------------------------------------------------
    // Synchronous BRAM reads/writes & non-reset IF1->IF2 pipeline registers
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (i_req_valid) begin
            s2_btb_w0_q    <= btb_w0_ram[if1_btb_idx];
            s2_btb_w1_q    <= btb_w1_ram[if1_btb_idx];
            s2_t0_b0_q     <= t0_b0_ram[if1_t0_idx];
            s2_t0_b1_q     <= t0_b1_ram[if1_t0_idx];
            s2_t1_b0_q     <= t1_b0_ram[if1_t1_idx];
            s2_t1_b1_q     <= t1_b1_ram[if1_t1_idx];
            s2_t2_b0_q     <= t2_b0_ram[if1_t2_idx];
            s2_t2_b1_q     <= t2_b1_ram[if1_t2_idx];
            s2_t3_b0_q     <= t3_b0_ram[if1_t3_idx];
            s2_t3_b1_q     <= t3_b1_ram[if1_t3_idx];
            s2_pc_hi_q     <= i_pc[P_XLEN-1:4];
            s2_pc_hi_inc_q <= i_pc[p_tgt_w:4] + (p_tgt_w - 3)'(1);
            s2_tag_q       <= if1_btb_tag;
            s2_min_off_q   <= i_pc[3:1];
            s2_ghr_q       <= eff_ghr;
            s2_ras_tos_q   <= eff_ras_tos;
            s2_ras_top_q   <= if1_ras_top;
            s2_t1_tag_q    <= if1_t1_tag;
            s2_t2_tag_q    <= if1_t2_tag;
            s2_t3_tag_q    <= if1_t3_tag;
            s2_l0_taken_q  <= l0_taken;
            s2_l0_is_ret_q <= (l0_rd_type == p_br_ret);
            s2_l0_tgt_q    <= l0_rd_tgt;
            s2_l0_off_q    <= l0_rd_off;
        end
        if ((!i_flush) && i_upd_valid && i_upd_taken && (upd_in_tgt_win || i_upd_is_ret)) begin
            if (upd_way) begin
                btb_w1_ram[upd_btb_idx] <= upd_btb_entry;
            end
            else begin
                btb_w0_ram[upd_btb_idx] <= upd_btb_entry;
            end
        end
        if (upd_t0_we) begin
            if (upd_way) begin
                t0_b1_ram[upd_t0_idx] <= upd_t0_ctr_new;
            end
            else begin
                t0_b0_ram[upd_t0_idx] <= upd_t0_ctr_new;
            end
        end
        if (upd_t1_we) begin
            if (upd_way) begin
                t1_b1_ram[upd_t1_idx] <= upd_t1_wdata;
            end
            else begin
                t1_b0_ram[upd_t1_idx] <= upd_t1_wdata;
            end
        end
        if (upd_t2_we) begin
            if (upd_way) begin
                t2_b1_ram[upd_t2_idx] <= upd_t2_wdata;
            end
            else begin
                t2_b0_ram[upd_t2_idx] <= upd_t2_wdata;
            end
        end
        if (upd_t3_we) begin
            if (upd_way) begin
                t3_b1_ram[upd_t3_idx] <= upd_t3_wdata;
            end
            else begin
                t3_b0_ram[upd_t3_idx] <= upd_t3_wdata;
            end
        end
        if (upd_lp_we) begin
            lp_ram[upd_lp_idx] <= upd_lp_wdata;
        end
        if (ras_wr_en) begin
            ras_ram[ras_wr_idx] <= ras_wr_data;
        end
        if (l0_wr_en) begin
            l0_ram[l0_wr_idx] <= l0_wr_data;
        end
    end

    // Loop Predictor speculative in-flight delta control signals
    logic lp_if_dec0;
    logic lp_if_hit0_s2;
    logic lp_if_inc0;
    assign lp_if_dec0    = upd_cond_en && lp_if_v_q && (lp_if_pc_q == i_upd_pc[12:1]) && (lp_if_cnt_q != 4'd0);
    assign lp_if_hit0_s2 = s2_lp_fire && lp_if_v_q && (lp_if_pc_q == lp_pc12);
    assign lp_if_inc0    = lp_if_hit0_s2 && (!lp_exit);

    always_ff @(posedge clk) begin
        if ((!i_flush) && (!i_redirect_valid) && (!(i_upd_valid && i_upd_mispred))
            && s2_lp_fire && (!lp_exit) && (!lp_if_hit0_s2)) begin
            lp_if_pc_q <= lp_pc12;
        end
    end

    // ------------------------------------------------------------------------
    // Sequential control, GHR, RAS TOS, L0 valid, LP tracker, & flush epoch
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_valid_q   <= 1'b0;
            ghr_q        <= '0;
            ras_tos_q    <= '0;
            btb_epoch_q  <= 2'd1;
            l0_valid_q   <= '0;
            lp_valid_q   <= '0;
            use_alt_q    <= 4'd8;
            alloc_lfsr_q <= 4'hA;
            lp_if_v_q    <= 1'b0;
            lp_if_cnt_q  <= '0;
        end
        else if (i_flush) begin
            s2_valid_q   <= 1'b0;
            ghr_q        <= '0;
            ras_tos_q    <= '0;
            btb_epoch_q  <= (btb_epoch_q == 2'd3) ? 2'd1 : (btb_epoch_q + 2'd1);
            l0_valid_q   <= '0;
            lp_valid_q   <= '0;
            use_alt_q    <= 4'd8;
            lp_if_v_q    <= 1'b0;
            lp_if_cnt_q  <= '0;
        end
        else begin
            s2_valid_q <= i_req_valid;

            if (l0_wr_en || l0_inv_s2 || l0_upd_ex1_nt) begin
                l0_valid_q[(l0_upd_ex1_t || l0_upd_ex1_nt) ? i_upd_pc[4 +: p_l0_idx_w] : s2_pc_hi_q[4 +: p_l0_idx_w]] <= l0_wr_en;
            end
            if (upd_lp_we) begin
                lp_valid_q[upd_lp_idx] <= 1'b1;
            end

            // Loop Predictor 1-entry speculative in-flight delta tracker
            if (i_redirect_valid || (i_upd_valid && i_upd_mispred)) begin
                lp_if_v_q   <= 1'b0;
                lp_if_cnt_q <= 4'd0;
            end
            else begin
                if (lp_if_hit0_s2 && lp_exit) begin
                    lp_if_v_q   <= 1'b0;
                    lp_if_cnt_q <= 4'd0;
                end
                else if (s2_lp_fire && (!lp_exit) && (!lp_if_hit0_s2)) begin
                    lp_if_v_q   <= 1'b1;
                    lp_if_cnt_q <= 4'd1;
                end
                else begin
                    lp_if_cnt_q <= lp_if_cnt_q + {3'd0, lp_if_inc0} - {3'd0, lp_if_dec0};
                end
            end

            // Speculative 24-bit GHR update (reuses eff_ghr for mispred/align/s2_nt_cond)
            if (s2_ovr_valid) begin
                ghr_q <= (s2_hit && (s2_type == p_br_cond))
                       ? {s2_ghr_q[p_ghr_w-2:0], s2_taken}
                       : s2_ghr_q;
            end
            else if ((!(i_upd_valid && i_upd_mispred)) && (!i_align_redir_valid) && l0_taken && (l0_rd_type == p_br_cond)) begin
                ghr_q <= {eff_ghr[p_ghr_w-2:0], 1'b1};
            end
            else begin
                ghr_q <= eff_ghr;
            end

            // Speculative RAS TOS update
            if (i_upd_valid && i_upd_mispred) begin
                if (i_upd_is_call) begin
                    ras_tos_q <= i_upd_ras_tos + p_ras_ptr_w'(1);
                end
                else if (i_upd_is_ret) begin
                    ras_tos_q <= i_upd_ras_tos - p_ras_ptr_w'(1);
                end
                else begin
                    ras_tos_q <= i_upd_ras_tos;
                end
            end
            else if (i_align_redir_valid) begin
                ras_tos_q <= i_align_redir_is_call
                           ? (i_align_redir_ras_tos + p_ras_ptr_w'(1))
                           : i_align_redir_ras_tos;
            end
            else if (s2_ovr_valid) begin
                if (s2_taken && (s2_type == p_br_call)) begin
                    ras_tos_q <= s2_ras_tos_q + p_ras_ptr_w'(1);
                end
                else if (s2_taken && (s2_type == p_br_ret)) begin
                    ras_tos_q <= s2_ras_tos_q - p_ras_ptr_w'(1);
                end
                else begin
                    ras_tos_q <= s2_ras_tos_q;
                end
            end
            else if (l0_taken && (!i_redirect_valid)) begin
                if (l0_rd_type == p_br_call) begin
                    ras_tos_q <= ras_tos_q + p_ras_ptr_w'(1);
                end
                else if (l0_rd_type == p_br_ret) begin
                    ras_tos_q <= ras_tos_q - p_ras_ptr_w'(1);
                end
            end

            // TAGE use_alt_on_na & allocation LFSR
            if (upd_cond_en) begin
                alloc_lfsr_q <= {alloc_lfsr_q[2:0], alloc_lfsr_q[3] ^ alloc_lfsr_q[2]};
                if ((upd_prov != 2'd0) && upd_alt_diff && ((upd_ctr_old == 3'b011) || (upd_ctr_old == 3'b100))) begin
                    if (i_upd_mispred) begin
                        if (use_alt_q != 4'hF) use_alt_q <= use_alt_q + 4'd1;
                    end
                    else begin
                        if (use_alt_q != 4'h0) use_alt_q <= use_alt_q - 4'd1;
                    end
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // Stage-2 outputs
    // ------------------------------------------------------------------------
    assign o_s2_valid            = s2_valid_q;
    assign o_s2_override_valid   = s2_ovr_valid;
    generate
        if (P_XLEN > (p_tgt_w + 1)) begin : g_s2_ovr_npc_win
            logic [p_tgt_w-4:0] s2_seq_lo_sum;
            logic               s2_seq_lo_cout;
            assign {s2_seq_lo_cout, s2_seq_lo_sum} = {1'b0, s2_pc_hi_q[p_tgt_w:4]} + {{(p_tgt_w-3){1'b0}}, 1'b1};
            assign o_s2_override_next_pc = {
                s2_pc_hi_q[P_XLEN-1:p_tgt_w+1] + {{(P_XLEN-p_tgt_w-2){1'b0}}, ((!s2_l1_act_taken) && s2_seq_lo_cout)},
                s2_l1_act_taken ? {s2_tgt_eff, 1'b0} : {s2_seq_lo_sum, 4'b0000}
            };
        end
        else begin : g_s2_ovr_npc_full
            assign o_s2_override_next_pc = s2_l1_act_taken ? s2_target_full : {s2_pc_hi_q + (P_XLEN-4)'(1), 4'b0000};
        end
    endgenerate
    assign o_s2_pred_taken       = s2_taken;
    assign o_s2_pred_target      = s2_target_full;
    assign o_s2_pred_br_offset   = s2_off;
    assign o_s2_pred_is_rvc      = s2_is_rvc;
    assign o_s2_pred_ras_tos     = s2_ras_tos_q;
    assign o_s2_straddle_take    = s2_taken && s2_is_straddle && s2_ovr_gate;

    generate
        if (P_GHR_BITS > p_ghr_w) begin : g_s2_ghr_zext
            assign o_s2_pred_ghr = {{(P_GHR_BITS - p_ghr_w){1'b0}}, s2_ghr_q};
        end
        else begin : g_s2_ghr_exact
            assign o_s2_pred_ghr = s2_ghr_q[P_GHR_BITS-1:0];
        end
        if (P_TAGE_META_W > 12) begin : g_s2_tage_zext
            assign o_s2_pred_tage_meta = {{(P_TAGE_META_W - 12){1'b0}}, s2_tage_meta12};
        end
        else begin : g_s2_tage_exact
            assign o_s2_pred_tage_meta = s2_tage_meta12[P_TAGE_META_W-1:0];
        end
    endgenerate

endmodule

`default_nettype wire
