`default_nettype none

// ============================================================================
// Module: p8_bpu_gshare_ras
// Description: A520-class 2-level dynamic branch prediction unit for P8:
//                - IF1 (0-bubble combinational):
//                    * 32-entry (16 sets x 2-way) L0 Micro-BTB (FF-based,
//                      shallow mux tree < 1.5 ns @ N45) for 0-cycle redirects.
//                    * 8-entry Return Address Stack (RAS) with speculative
//                      CALL push / RET pop (including 32-bit straddling CALLs)
//                      and exact mispredict / Align-JAL recovery.
//                - IF1 -> IF2 (1-cycle synchronous SRAM read, ASIC memory-nomap):
//                    * 512-entry (256 sets x 2-way) L1 Main BTB SRAM with
//                      exact tag+offset directory SRAM & PLRU replacement.
//                    * 2-bank 4-table TAGE conditional predictor (T0 2x512=1024x2b
//                      Bimodal + T1/T2/T3 2x256=512x14b tagged tables total,
//                      bank = PC[3]^PC[2]) — same compact A520 capacity as
//                      single-bank while eliminating intra-16B-block aliasing.
//                    * IF2 overrides IF1 (1-cycle bubble) whenever L1+TAGE
//                      disagrees with L0, and immediately warms L0.
// ============================================================================
module p8_bpu_gshare_ras #(
    parameter int P_XLEN         = p8_pkg::p_xlen,
    parameter int P_BTB_ENTRIES  = 512,
    parameter int P_BTB_TAG_BITS = 14,
    parameter int P_PHT_ENTRIES  = 1024,
    parameter int P_GHR_BITS     = 32,
    parameter int P_RAS_ENTRIES  = 8,
    parameter int P_TAGE_META_W  = 12
) (
    input  wire logic                             clk,
    input  wire logic                             rst_n,

    // Global flush / invalidate (e.g. fence.i / sfence.vma)
    input  wire logic                             i_flush,

    // External pipeline redirect (EX1 mispredict / trap)
    input  wire logic                             i_redirect_valid,

    // Align-stage static JAL / C.J early redirect recovery port
    input  wire logic                             i_align_redir_valid,
    input  wire logic                             i_align_redir_is_call,
    input  wire logic [P_XLEN-1:0]                i_align_redir_link_pc,
    input  wire logic [P_GHR_BITS-1:0]            i_align_redir_ghr,
    input  wire logic [$clog2(P_RAS_ENTRIES)-1:0] i_align_redir_ras_tos,

    // IF1 0-bubble combinational lookup port (16-byte fetch block)
    input  wire logic                             i_req_valid,
    input  wire logic [P_XLEN-1:0]                i_pc,
    output logic                             o_pred_hit,
    output logic                             o_pred_taken,
    output logic [P_XLEN-1:0]                o_pred_target,
    output logic [2:0]                       o_pred_br_offset,
    output logic [1:0]                       o_pred_br_type,
    output logic                             o_pred_is_rvc,
    output logic [P_GHR_BITS-1:0]            o_pred_ghr,
    output logic [$clog2(P_RAS_ENTRIES)-1:0] o_pred_ras_tos,
    output logic [P_TAGE_META_W-1:0]         o_pred_tage_meta,

    // IF2 1-cycle L1+TAGE override port
    output logic                             o_s2_valid,
    output logic                             o_s2_override_valid,
    output logic [P_XLEN-1:0]                o_s2_override_next_pc,
    output logic                             o_s2_pred_taken,
    output logic [P_XLEN-1:0]                o_s2_pred_target,
    output logic [2:0]                       o_s2_pred_br_offset,
    output logic                             o_s2_pred_is_rvc,
    output logic [P_GHR_BITS-1:0]            o_s2_pred_ghr,
    output logic [$clog2(P_RAS_ENTRIES)-1:0] o_s2_pred_ras_tos,
    output logic [P_TAGE_META_W-1:0]         o_s2_pred_tage_meta,
    output logic                             o_s2_straddle_take,

    // EX1 / Commit resolution update port (registered write)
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

    // ------------------------------------------------------------------------
    // Local parameters & branch type encodings
    // ------------------------------------------------------------------------
    localparam int p_l0_sets     = 16;
    localparam int p_l0_idx_w    = 4;
    localparam int p_l0_tag_w    = 16; // PC[23:8]

    localparam int p_l1_sets     = 256;
    localparam int p_l1_idx_w    = 8;  // PC[11:4]
    localparam int p_l1_tag_w    = 14; // PC[25:12]
    localparam int p_l1_dir_w    = 1 + p_l1_tag_w + 3; // {tag(14), off(3)} = 17

    localparam int p_set_lsb     = 4;  // 16-byte fetch block alignment
    localparam int p_tgt_w       = P_XLEN - 1; // PC[P_XLEN-1:1], bit 0 is always 0
    localparam int p_blk_hi_w    = P_XLEN - 4; // PC[P_XLEN-1:4]
    localparam int p_xlen_slices = P_XLEN / 16; // 4 for XLEN=64, 2 for XLEN=32

    localparam int p_t0_depth    = 512;  // 2 banks x 512 = 1024 total (compact A520)
    localparam int p_t0_idx_w    = 9;
    localparam int p_tx_depth    = 256;  // 2 banks x 256 = 512 total per table
    localparam int p_tx_idx_w    = 8;
    localparam int p_tx_tag_w    = 9;
    // T1/T2/T3 RAM entry: {v(1), tag(9), ctr(3)} = 13 bits + separate 1-bit u SRAM = 14 bits total
    localparam int p_tx_data_w   = 1 + p_tx_tag_w + 3;

    localparam int p_ras_ptr_w   = $clog2(P_RAS_ENTRIES); // 3

    // Compact 16-entry direct-mapped Loop Predictor (IF2 lookup, parallel with TAGE)
    // Indexed by br_pc[5:2], 11-bit tag = br_pc[16:6], 8-bit trip/arch/spec counters
    localparam int p_lp_entries  = 16;
    localparam int p_lp_idx_w    = 4;
    localparam int p_lp_tag_w    = 11;
    localparam int p_lp_cnt_w    = 8;
    localparam logic [p_lp_cnt_w-1:0] p_lp_max_cnt = 8'hFF;

    // Compact 16-entry Indirect Branch Target Buffer (IBTB / ITTAGE-lite, IF2 lookup)
    localparam int p_ibtb_entries = 16;
    localparam int p_ibtb_idx_w   = 4;
    localparam int p_ibtb_tag_w   = 8;
    // IBTB RAM entry: {tag(8), target(63)} = 71 bits (valid bit in resettable ibtb_valid_q)
    localparam int p_ibtb_entry_w = p_ibtb_tag_w + p_tgt_w;

    // L0 packed entry: tag(16) + target(63) + off(3) + type(2) + rvc(1) + link_carry(1) + taken_hint(1) = 87
    localparam int p_l0_entry_w  = p_l0_tag_w + p_tgt_w + 3 + 2 + 1 + 1 + 1;
    // L1 packed entry: v(1) + tag(14) + target(63) + off(3) + type(2) + rvc(1) + link_carry(1) = 85
    localparam int p_l1_entry_w  = 1 + p_l1_tag_w + p_tgt_w + 3 + 2 + 1 + 1;

    localparam logic [1:0] p_br_cond = 2'b00;
    localparam logic [1:0] p_br_jal  = 2'b01;
    localparam logic [1:0] p_br_call = 2'b10;
    localparam logic [1:0] p_br_ret  = 2'b11;

    localparam logic p_unused_compat = (P_BTB_ENTRIES != 0) &&
                                       (P_BTB_TAG_BITS != 0) &&
                                       (P_PHT_ENTRIES != 0) &&
                                       (P_TAGE_META_W != 0);

    // ------------------------------------------------------------------------
    // Helper functions for TAGE index/tag hashing & saturating counters
    // Geometric history lengths: T1=5, T2=12, T3=32 (full 32-bit GHR fold)
    // using pure (PC, GHR) Seznec dual-CSR tag folding (CSR_9 ^ (CSR_8 << 1));
    // branch off[0] is mixed into tag bit 0 in IF2/EX1 for exact train/lookup match.
    // ------------------------------------------------------------------------
    function automatic logic [p_tx_idx_w-1:0] f_t1_idx(
        input logic [15:0] pc_blk,
        input logic [4:0]  ghr_lo
    );
        f_t1_idx = pc_blk[7:0] ^ {pc_blk[11:8], pc_blk[15:12]} ^
                   {ghr_lo, ghr_lo[4:2]};
    endfunction

    function automatic logic [p_tx_tag_w-1:0] f_t1_tag(
        input logic [17:0] pc_blk,
        input logic [4:0]  ghr_lo
    );
        f_t1_tag = pc_blk[8:0] ^ pc_blk[17:9] ^
                   {4'b0, ghr_lo} ^ {3'b0, ghr_lo, 1'b0};
    endfunction

    function automatic logic [p_tx_idx_w-1:0] f_t2_idx(
        input logic [15:0] pc_blk,
        input logic [11:0] ghr_mid
    );
        f_t2_idx = pc_blk[7:0] ^ {pc_blk[13:8], pc_blk[15:14]} ^
                   ghr_mid[7:0] ^ {ghr_mid[11:8], ghr_mid[11:8]};
    endfunction

    function automatic logic [p_tx_tag_w-1:0] f_t2_tag(
        input logic [17:0] pc_blk,
        input logic [11:0] ghr_mid
    );
        logic [8:0] csr1;
        logic [7:0] csr2;
        csr1     = ghr_mid[8:0] ^ {6'b0, ghr_mid[11:9]};
        csr2     = ghr_mid[7:0] ^ {4'b0, ghr_mid[11:8]};
        f_t2_tag = pc_blk[8:0] ^ {pc_blk[14:9], pc_blk[17:15]} ^
                   csr1 ^ {csr2, 1'b0};
    endfunction

    function automatic logic [p_tx_idx_w-1:0] f_t3_idx(
        input logic [15:0] pc_blk,
        input logic [31:0] ghr_full
    );
        f_t3_idx = pc_blk[7:0] ^ {pc_blk[11:8], pc_blk[15:12]} ^
                   ghr_full[7:0] ^ ghr_full[15:8] ^ ghr_full[23:16] ^ ghr_full[31:24];
    endfunction

    function automatic logic [p_tx_tag_w-1:0] f_t3_tag(
        input logic [17:0] pc_blk,
        input logic [31:0] ghr_full
    );
        logic [8:0] csr1;
        logic [7:0] csr2;
        csr1     = ghr_full[8:0] ^ ghr_full[17:9] ^ ghr_full[26:18] ^ {4'b0, ghr_full[31:27]};
        csr2     = ghr_full[7:0] ^ ghr_full[15:8] ^ ghr_full[23:16] ^ ghr_full[31:24];
        f_t3_tag = pc_blk[8:0] ^ {pc_blk[12:9], pc_blk[17:13]} ^
                   csr1 ^ {csr2, 1'b0};
    endfunction

    function automatic logic [1:0] f_sat2_upd(input logic [1:0] ctr, input logic taken);
        if (taken) f_sat2_upd = (ctr == 2'b11) ? 2'b11 : (ctr + 2'd1);
        else       f_sat2_upd = (ctr == 2'b00) ? 2'b00 : (ctr - 2'd1);
    endfunction

    function automatic logic [2:0] f_sat3_upd(input logic [2:0] ctr, input logic taken);
        if (taken) f_sat3_upd = (ctr == 3'b111) ? 3'b111 : (ctr + 3'd1);
        else       f_sat3_upd = (ctr == 3'b000) ? 3'b000 : (ctr - 3'd1);
    endfunction

    // Compact 4-bit index & 8-bit tag hash for 16-entry IBTB (block PC + GHR[11:0])
    function automatic logic [p_ibtb_idx_w-1:0] f_ibtb_idx(
        input logic [3:0]  pc_blk_lo,
        input logic [11:0] ghr_lo
    );
        f_ibtb_idx = pc_blk_lo ^ ghr_lo[3:0] ^ ghr_lo[7:4] ^ ghr_lo[11:8];
    endfunction

    function automatic logic [p_ibtb_tag_w-1:0] f_ibtb_tag(
        input logic [12:0] pc_hi,
        input logic [2:0]  br_off,
        input logic [7:0]  ghr_lo
    );
        f_ibtb_tag = {pc_hi[4:0], br_off} ^ pc_hi[12:5] ^ ghr_lo;
    endfunction

    // ------------------------------------------------------------------------
    // Global History Register (GHR) & Return Address Stack (RAS)
    // ------------------------------------------------------------------------
    logic [P_GHR_BITS-1:0]  ghr_q;
    logic [p_tgt_w-1:0]     ras_q [0:P_RAS_ENTRIES-1];
    logic [p_ras_ptr_w-1:0] ras_tos_q;

    logic                              s3_ras_wr_en_q;
    (* keep *) logic [p_xlen_slices-1:0] s3_ras_wr_en_rep_q;
    logic [p_ras_ptr_w-1:0] s3_ras_wr_idx_q;
    logic [p_tgt_w-1:0]     s3_ras_wr_data_q;

    logic [p_tgt_w-1:0]     ras_q_top;
    logic [p_tgt_w-1:0]     ras_top_target;
    logic                   s3_ras_idx_eq;
    assign ras_q_top     = ras_q[ras_tos_q];
    assign s3_ras_idx_eq = (ras_tos_q == s3_ras_wr_idx_q);
    generate
        for (genvar s = 0; s < p_xlen_slices; s = s + 1) begin : g_ras_byp
            logic byp_s;
            assign byp_s = s3_ras_wr_en_rep_q[s] && s3_ras_idx_eq;
            if (s == 0) begin : g_rb0
                assign ras_top_target[14:0] = byp_s ? s3_ras_wr_data_q[14:0] : ras_q_top[14:0];
            end
            else begin : g_rbn
                localparam int lo_r = s * 16 - 1;
                assign ras_top_target[lo_r +: 16] = byp_s ? s3_ras_wr_data_q[lo_r +: 16] : ras_q_top[lo_r +: 16];
            end
        end
    endgenerate

    logic [p_ras_ptr_w-1:0] ras_tos_plus1;
    logic [p_ras_ptr_w-1:0] ras_tos_minus1;
    logic [p_ras_ptr_w-1:0] upd_ras_plus1;
    logic [p_ras_ptr_w-1:0] upd_ras_minus1;
    logic [p_ras_ptr_w-1:0] align_ras_plus1;
    logic unused_ras_co0, unused_ras_co1, unused_ras_co2, unused_ras_co3, unused_ras_co4;

    assign {unused_ras_co0, ras_tos_plus1}   = {1'b0, ras_tos_q} + {{p_ras_ptr_w{1'b0}}, 1'b1};
    assign {unused_ras_co1, ras_tos_minus1}  = {1'b0, ras_tos_q} - {{p_ras_ptr_w{1'b0}}, 1'b1};
    assign {unused_ras_co2, upd_ras_plus1}   = {1'b0, i_upd_ras_tos} + {{p_ras_ptr_w{1'b0}}, 1'b1};
    assign {unused_ras_co3, upd_ras_minus1}  = {1'b0, i_upd_ras_tos} - {{p_ras_ptr_w{1'b0}}, 1'b1};
    assign {unused_ras_co4, align_ras_plus1} = {1'b0, i_align_redir_ras_tos} + {{p_ras_ptr_w{1'b0}}, 1'b1};

    // ------------------------------------------------------------------------
    // Stage 1: L0 Micro-BTB (32-entry: 16 sets x 2-way, FF-based, 0-bubble)
    // ------------------------------------------------------------------------
    logic [p_l0_sets-1:0]    l0_v0_q;
    logic [p_l0_sets-1:0]    l0_v1_q;
    logic [p_l0_sets-1:0]    l0_plru_q;
    logic [p_l0_entry_w-1:0] l0_w0_q [0:p_l0_sets-1];
    logic [p_l0_entry_w-1:0] l0_w1_q [0:p_l0_sets-1];
    // Replicated 1-bit l0_lcy storage for upper 16-bit link-PC slices (breaks ABC strash/scorr merging)
    (* keep *) logic [p_l0_sets-1:0] l0_lcy0_bank_q [1:p_xlen_slices-1];
    (* keep *) logic [p_l0_sets-1:0] l0_lcy1_bank_q [1:p_xlen_slices-1];

    logic [p_l0_idx_w-1:0]   l0_req_set;
    logic [p_l0_tag_w-1:0]   l0_req_tag;
    logic [2:0]              req_off;
    assign l0_req_set = i_pc[p_set_lsb +: p_l0_idx_w];
    assign l0_req_tag = i_pc[8 +: p_l0_tag_w];
    assign req_off    = i_pc[3:1];

    // L0 way0 & way1 read (16-entry regfile/mem_v2 + 16-to-1 valid mux)
    logic [p_l0_entry_w-1:0] l0_rd_w0;
    logic [p_l0_entry_w-1:0] l0_rd_w1;
    logic [3:0]              l0_v0_l1, l0_v1_l1;
    logic                    l0_rd_v0, l0_rd_v1;

    assign l0_rd_w0 = l0_w0_q[l0_req_set];
    assign l0_rd_w1 = l0_w1_q[l0_req_set];

    for (genvar g4 = 0; g4 < 4; g4 = g4 + 1) begin : g_l0_mux_l1
        assign l0_v0_l1[g4] = l0_req_set[1]
            ? (l0_req_set[0] ? l0_v0_q[4*g4+3] : l0_v0_q[4*g4+2])
            : (l0_req_set[0] ? l0_v0_q[4*g4+1] : l0_v0_q[4*g4+0]);
        assign l0_v1_l1[g4] = l0_req_set[1]
            ? (l0_req_set[0] ? l0_v1_q[4*g4+3] : l0_v1_q[4*g4+2])
            : (l0_req_set[0] ? l0_v1_q[4*g4+1] : l0_v1_q[4*g4+0]);
    end

    assign l0_rd_v0 = l0_req_set[3]
        ? (l0_req_set[2] ? l0_v0_l1[3] : l0_v0_l1[2])
        : (l0_req_set[2] ? l0_v0_l1[1] : l0_v0_l1[0]);
    assign l0_rd_v1 = l0_req_set[3]
        ? (l0_req_set[2] ? l0_v1_l1[3] : l0_v1_l1[2])
        : (l0_req_set[2] ? l0_v1_l1[1] : l0_v1_l1[0]);

    // Unpack L0 ways
    logic [p_l0_tag_w-1:0] l0_tag [0:1];
    logic [p_tgt_w-1:0]    l0_tgt [0:1];
    logic [2:0]            l0_off [0:1];
    logic [1:0]            l0_typ [0:1];
    logic                  l0_rvc [0:1];
    logic                  l0_lcy [0:1];
    logic                  l0_hnt [0:1];

    assign {l0_tag[0], l0_tgt[0], l0_off[0], l0_typ[0], l0_rvc[0], l0_lcy[0], l0_hnt[0]} = l0_rd_w0;
    assign {l0_tag[1], l0_tgt[1], l0_off[1], l0_typ[1], l0_rvc[1], l0_lcy[1], l0_hnt[1]} = l0_rd_w1;

    logic [1:0] l0_way_hit;
    logic [1:0] l0_way_taken;
    assign l0_way_hit[0]   = i_req_valid && l0_rd_v0 && (l0_tag[0] == l0_req_tag) && (l0_off[0] >= req_off);
    assign l0_way_hit[1]   = i_req_valid && l0_rd_v1 && (l0_tag[1] == l0_req_tag) && (l0_off[1] >= req_off);
    assign l0_way_taken[0] = l0_way_hit[0] && ((l0_typ[0] != p_br_cond) || l0_hnt[0]);
    assign l0_way_taken[1] = l0_way_hit[1] && ((l0_typ[1] != p_br_cond) || l0_hnt[1]);

    logic l0_off_lt_w1;
    logic l0_any_taken;
    logic l0_pick_w1;
    assign l0_off_lt_w1 = (l0_off[1] < l0_off[0]);
    assign l0_any_taken = l0_way_taken[0] || l0_way_taken[1];
    assign l0_pick_w1   = l0_any_taken
        ? (l0_way_taken[1] && (!l0_way_taken[0] || l0_off_lt_w1))
        : (l0_way_hit[1]   && (!l0_way_hit[0]   || l0_off_lt_w1));

    logic                  l0_hit;
    logic                  l0_taken;
    logic [p_tgt_w-1:0]    l0_sel_tgt;
    logic [2:0]            l0_sel_off;
    logic [1:0]            l0_sel_typ;
    logic                  l0_sel_rvc;

    assign l0_hit     = l0_way_hit[0] || l0_way_hit[1];
    assign l0_taken   = l0_way_taken[0] || l0_way_taken[1];
    assign l0_sel_tgt = l0_pick_w1 ? l0_tgt[1] : l0_tgt[0];
    assign l0_sel_off = l0_pick_w1 ? l0_off[1] : l0_off[0];
    assign l0_sel_typ = l0_pick_w1 ? l0_typ[1] : l0_typ[0];
    assign l0_sel_rvc = l0_pick_w1 ? l0_rvc[1] : l0_rvc[0];

    // Multi-branch 16B fetch block L0 conditional execution tracking
    logic [1:0] l0_exec_w;
    logic [1:0] l0_exec_cond;
    logic       l0_dual_cond;
    logic       l0_one_cond;
    logic       l0_one_taken;
    logic       l0_dual_t2;
    assign l0_exec_w[0]    = l0_way_hit[0] && (!l0_way_taken[1] || !l0_off_lt_w1);
    assign l0_exec_w[1]    = l0_way_hit[1] && (!l0_way_taken[0] ||  l0_off_lt_w1);
    assign l0_exec_cond[0] = l0_exec_w[0] && (l0_typ[0] == p_br_cond);
    assign l0_exec_cond[1] = l0_exec_w[1] && (l0_typ[1] == p_br_cond);
    assign l0_dual_cond    = l0_exec_cond[0] && l0_exec_cond[1];
    assign l0_one_cond     = l0_exec_cond[0] ^  l0_exec_cond[1];
    assign l0_one_taken    = l0_exec_cond[0] ? l0_way_taken[0] : l0_way_taken[1];
    assign l0_dual_t2      = l0_way_taken[0] || l0_way_taken[1];

    // Speculative CALL link PC in IF1 (handles 32-bit straddling CALL at off==7 -> +2 into next block)
    // Banked l0_sel_lcy_b (1 copy per 16-bit slice) caps fanout from ~120 to <=32 for 500 MHz N45 closure.
    logic [p_blk_hi_w-1:0] req_blk_hi_plus1;
    logic                  unused_req_hi_co;
    logic [p_tgt_w-1:0]    l0_link_pc;
    logic [2:0]            l0_link_lo_c1;
    logic [2:0]            l0_link_lo_c0;
    logic [p_xlen_slices-1:0] l0_sel_lcy_b;
    assign {unused_req_hi_co, req_blk_hi_plus1} = {1'b0, i_pc[P_XLEN-1:4]} + {{p_blk_hi_w{1'b0}}, 1'b1};
    assign l0_link_lo_c1 = {2'b00, ((l0_sel_off == 3'd7) && (!l0_sel_rvc))};
    assign l0_link_lo_c0 = l0_sel_off + (l0_sel_rvc ? 3'd1 : 3'd2);

    assign l0_sel_lcy_b[0] = l0_pick_w1 ? l0_lcy[1] : l0_lcy[0];
    generate
        for (genvar lb = 1; lb < p_xlen_slices; lb = lb + 1) begin : g_l0_lcy_bank
            logic lcy0_b, lcy1_b;
            assign lcy0_b           = l0_lcy0_bank_q[lb][l0_req_set];
            assign lcy1_b           = l0_lcy1_bank_q[lb][l0_req_set];
            assign l0_sel_lcy_b[lb] = l0_pick_w1 ? lcy1_b : lcy0_b;
        end
        if (P_XLEN == 64) begin : g_l0_link_64
            assign l0_link_pc[14:0]  = l0_sel_lcy_b[0] ? {req_blk_hi_plus1[11:0],  l0_link_lo_c1} : {i_pc[15:4],  l0_link_lo_c0};
            assign l0_link_pc[30:15] = l0_sel_lcy_b[1] ? req_blk_hi_plus1[27:12]                  : i_pc[31:16];
            assign l0_link_pc[46:31] = l0_sel_lcy_b[2] ? req_blk_hi_plus1[43:28]                  : i_pc[47:32];
            assign l0_link_pc[62:47] = l0_sel_lcy_b[3] ? req_blk_hi_plus1[59:44]                  : i_pc[63:48];
        end else begin : g_l0_link_32
            assign l0_link_pc[14:0]   = l0_sel_lcy_b[0] ? {req_blk_hi_plus1[11:0], l0_link_lo_c1} : {i_pc[15:4],  l0_link_lo_c0};
            assign l0_link_pc[30:15]  = l0_sel_lcy_b[1] ? req_blk_hi_plus1[27:12]                 : i_pc[31:16];
        end
    endgenerate

    assign o_pred_hit       = l0_hit;
    assign o_pred_taken     = l0_taken;
    assign o_pred_target    = (l0_sel_typ == p_br_ret) ? {ras_top_target, 1'b0} : {l0_sel_tgt, 1'b0};
    assign o_pred_br_offset = l0_sel_off;
    assign o_pred_br_type   = l0_sel_typ;
    assign o_pred_is_rvc    = l0_sel_rvc;
    logic [P_GHR_BITS-1:0]  rec_ghr;
    logic [p_ras_ptr_w-1:0] rec_ras_tos;
    assign o_pred_ghr       = rec_ghr;
    assign o_pred_ras_tos   = rec_ras_tos;
    // Default TAGE meta when L0 hits (overwritten in IF2)
    assign o_pred_tage_meta = {2'd0, (l0_taken ? 3'd2 : 3'd1), 1'b0, l0_taken, 3'b111, 1'b0, 1'b0};

    // ------------------------------------------------------------------------
    // Stage 1 -> Stage 2 Synchronous SRAMs (L1 BTB + L1 Dir + 2-Bank TAGE)
    // Note: RAM arrays have NO async reset so Yosys `memory -nomap` infers SRAMs.
    // ------------------------------------------------------------------------
    logic [p_l1_entry_w-1:0] l1_ram_w0 [0:p_l1_sets-1];
    logic [p_l1_entry_w-1:0] l1_ram_w1 [0:p_l1_sets-1];
    logic [p_l1_dir_w-1:0]   l1_dir_w0 [0:p_l1_sets-1];
    logic [p_l1_dir_w-1:0]   l1_dir_w1 [0:p_l1_sets-1];


    // 2-bank TAGE SRAMs (bank = pc[3] ^ pc[2]) to eliminate intra-16B-block aliasing
    // Total T1..T3 capacity unchanged: 2 banks x 256 x (13b data + 1b u) = 512 x 14b per table
    logic [1:0]             t0_ram_b0 [0:p_t0_depth-1];
    logic [1:0]             t0_ram_b1 [0:p_t0_depth-1];
    logic [p_tx_data_w-1:0] t1_ram_b0 [0:p_tx_depth-1];
    logic [p_tx_data_w-1:0] t1_ram_b1 [0:p_tx_depth-1];
    logic [p_tx_data_w-1:0] t2_ram_b0 [0:p_tx_depth-1];
    logic [p_tx_data_w-1:0] t2_ram_b1 [0:p_tx_depth-1];
    logic [p_tx_data_w-1:0] t3_ram_b0 [0:p_tx_depth-1];
    logic [p_tx_data_w-1:0] t3_ram_b1 [0:p_tx_depth-1];
    logic                   t1_u_b0   [0:p_tx_depth-1];
    logic                   t1_u_b1   [0:p_tx_depth-1];
    logic                   t2_u_b0   [0:p_tx_depth-1];
    logic                   t2_u_b1   [0:p_tx_depth-1];
    logic                   t3_u_b0   [0:p_tx_depth-1];
    logic                   t3_u_b1   [0:p_tx_depth-1];

    // 16-entry IBTB storage (resettable valid bits + synchronous RAM array)
    logic [p_ibtb_entries-1:0] ibtb_valid_q;
    logic [p_ibtb_entry_w-1:0] ibtb_ram [0:p_ibtb_entries-1];

    // IF1 SRAM read addresses
    logic [p_l1_idx_w-1:0]     l1_req_set;
    logic [p_t0_idx_w-1:0]     t0_req_idx;
    logic [p_tx_idx_w-1:0]     t1_req_idx, t2_req_idx, t3_req_idx;
    logic [p_tx_tag_w-1:0]     t1_req_tag, t2_req_tag, t3_req_tag;
    logic [p_ibtb_idx_w-1:0]   ibtb_req_idx;

    assign l1_req_set   = i_pc[p_set_lsb +: p_l1_idx_w];
    assign t0_req_idx   = i_pc[p_set_lsb +: p_t0_idx_w];
    assign t1_req_idx   = f_t1_idx(i_pc[19:4], ghr_q[4:0]);
    assign t1_req_tag   = f_t1_tag(i_pc[21:4], ghr_q[4:0]);
    assign t2_req_idx   = f_t2_idx(i_pc[19:4], ghr_q[11:0]);
    assign t2_req_tag   = f_t2_tag(i_pc[21:4], ghr_q[11:0]);
    assign t3_req_idx   = f_t3_idx(i_pc[19:4], ghr_q);
    assign t3_req_tag   = f_t3_tag(i_pc[21:4], ghr_q);
    assign ibtb_req_idx = f_ibtb_idx(i_pc[7:4], ghr_q[11:0]);

    // Stage 2 (IF2) registered SRAM outputs & IF1 snapshot
    logic                    s2_valid_q;
    (* keep *) logic [3:0]   s2_valid_rep_q;
    logic [P_XLEN-1:0]       s2_pc_q;
    logic [p_blk_hi_w-1:0]   s2_blk_hi_plus1_q;
    logic [2:0]              s2_l0_off_q;
    logic                    s2_l0_take_q;
    logic                    s2_l0_straddle_q;
    logic [P_XLEN-1:0]       s2_l0_target_q;
    logic [P_GHR_BITS-1:0]   s2_ghr_pre_q;
    logic [p_ras_ptr_w-1:0]  s2_ras_tos_pre_q;

    logic [p_l1_entry_w-1:0] s2_l1_w0_q, s2_l1_w1_q;
    logic [1:0]              s2_t0_b0_q, s2_t0_b1_q;
    logic [p_tx_data_w-1:0]  s2_t1_b0_q, s2_t2_b0_q, s2_t3_b0_q;
    logic [p_tx_data_w-1:0]  s2_t1_b1_q, s2_t2_b1_q, s2_t3_b1_q;
    logic                    s2_t1_u_b0_q, s2_t2_u_b0_q, s2_t3_u_b0_q;
    logic                    s2_t1_u_b1_q, s2_t2_u_b1_q, s2_t3_u_b1_q;
    logic [p_tx_tag_w-1:0]     s2_t1_tag_q, s2_t2_tag_q, s2_t3_tag_q;
    logic                      s2_ibtb_v_q;
    logic [p_ibtb_entry_w-1:0] s2_ibtb_entry_q;

    // ------------------------------------------------------------------------
    // Stage 2 (IF2) Evaluation: L1 BTB + 2-Bank TAGE
    // ------------------------------------------------------------------------
    logic [p_l1_tag_w-1:0] s2_l1_req_tag;
    logic [2:0]            s2_req_off;
    assign s2_l1_req_tag = s2_pc_q[12 +: p_l1_tag_w];
    assign s2_req_off    = s2_pc_q[3:1];

    logic                  s2_v   [0:1];
    logic [p_l1_tag_w-1:0] s2_tag [0:1];
    logic [p_tgt_w-1:0]    s2_tgt [0:1];
    logic [2:0]            s2_off [0:1];
    logic [1:0]            s2_typ [0:1];
    logic                  s2_rvc [0:1];
    logic                  s2_lcy [0:1];
    assign {s2_v[0], s2_tag[0], s2_tgt[0], s2_off[0], s2_typ[0], s2_rvc[0], s2_lcy[0]} = s2_l1_w0_q;
    assign {s2_v[1], s2_tag[1], s2_tgt[1], s2_off[1], s2_typ[1], s2_rvc[1], s2_lcy[1]} = s2_l1_w1_q;

    // Seznec TAGE 4-bit use_alt_on_na saturating counter (MSB=1 -> prefer altpred
    // when provider is newly allocated weak: u==0 && ctr in {3'd3, 3'd4}) and
    // 12-bit periodic u-bit decay counter (clears 1 index every 16 cond updates ->
    // full 256-entry sweep every 4096 cond branches, preventing crc16 thrashing).
    logic [3:0]               use_alt_on_na_q;
    logic [11:0]              u_decay_cnt_q;
    logic                     u_decay_en_q;
    logic [p_tx_idx_w-1:0]    u_decay_idx_q;

    // Bank 0 & Bank 1 x off[0] (0/1) parallel TAGE evaluation
    logic [3:0]               s2_tage_taken_bo;
    logic [P_TAGE_META_W-1:0] s2_tage_meta_bo [0:3];

    generate
        for (genvar b = 0; b < 2; b = b + 1) begin : g_tage_bank
            logic [1:0]             b_t0_ctr;
            logic                   b_t0_taken;
            logic [p_tx_data_w-1:0] b_t1_raw, b_t2_raw, b_t3_raw;
            logic                   b_t1_v, b_t2_v, b_t3_v;
            logic                   b_t1_u, b_t2_u, b_t3_u;
            logic [p_tx_tag_w-1:0]  b_t1_rtag, b_t2_rtag, b_t3_rtag;
            logic [2:0]             b_t1_ctr, b_t2_ctr, b_t3_ctr;
            logic                   b_t1_hit_hi, b_t2_hit_hi, b_t3_hit_hi;
            logic                   b_t1_free, b_t2_free, b_t3_free;
            logic                   b_t1_na, b_t2_na, b_t3_na;

            assign b_t0_ctr   = (b == 0) ? s2_t0_b0_q : s2_t0_b1_q;
            assign b_t1_raw   = (b == 0) ? s2_t1_b0_q : s2_t1_b1_q;
            assign b_t2_raw   = (b == 0) ? s2_t2_b0_q : s2_t2_b1_q;
            assign b_t3_raw   = (b == 0) ? s2_t3_b0_q : s2_t3_b1_q;
            assign b_t1_u     = (b == 0) ? s2_t1_u_b0_q : s2_t1_u_b1_q;
            assign b_t2_u     = (b == 0) ? s2_t2_u_b0_q : s2_t2_u_b1_q;
            assign b_t3_u     = (b == 0) ? s2_t3_u_b0_q : s2_t3_u_b1_q;
            assign b_t0_taken = b_t0_ctr[1];

            assign {b_t1_v, b_t1_rtag, b_t1_ctr} = b_t1_raw;
            assign {b_t2_v, b_t2_rtag, b_t2_ctr} = b_t2_raw;
            assign {b_t3_v, b_t3_rtag, b_t3_ctr} = b_t3_raw;

            assign b_t1_hit_hi = b_t1_v && (b_t1_rtag[p_tx_tag_w-1:1] == s2_t1_tag_q[p_tx_tag_w-1:1]);
            assign b_t2_hit_hi = b_t2_v && (b_t2_rtag[p_tx_tag_w-1:1] == s2_t2_tag_q[p_tx_tag_w-1:1]);
            assign b_t3_hit_hi = b_t3_v && (b_t3_rtag[p_tx_tag_w-1:1] == s2_t3_tag_q[p_tx_tag_w-1:1]);

            assign b_t1_free = (!b_t1_v) || (!b_t1_u);
            assign b_t2_free = (!b_t2_v) || (!b_t2_u);
            assign b_t3_free = (!b_t3_v) || (!b_t3_u);

            // Computed in parallel with tag comparison for minimal critical-path impact
            assign b_t1_na = (!b_t1_u) && ((b_t1_ctr == 3'd3) || (b_t1_ctr == 3'd4)) && use_alt_on_na_q[3];
            assign b_t2_na = (!b_t2_u) && ((b_t2_ctr == 3'd3) || (b_t2_ctr == 3'd4)) && use_alt_on_na_q[3];
            assign b_t3_na = (!b_t3_u) && ((b_t3_ctr == 3'd3) || (b_t3_ctr == 3'd4)) && use_alt_on_na_q[3];

            for (genvar o = 0; o < 2; o = o + 1) begin : g_tage_off0
                localparam int   p_bo    = b * 2 + o;
                localparam logic p_o_bit = (o != 0) ? 1'b1 : 1'b0;

                logic       bo_t1_hit, bo_t2_hit, bo_t3_hit;
                logic       bo_t1_pred, bo_t2_pred, bo_t3_pred;
                logic [1:0] bo_prov_id;
                logic [2:0] bo_prov_ctr;
                logic       bo_prov_u;
                logic       bo_alt_taken;
                logic       bo_use_alt;

                assign bo_t1_hit = b_t1_hit_hi && (b_t1_rtag[0] == (s2_t1_tag_q[0] ^ p_o_bit));
                assign bo_t2_hit = b_t2_hit_hi && (b_t2_rtag[0] == (s2_t2_tag_q[0] ^ p_o_bit));
                assign bo_t3_hit = b_t3_hit_hi && (b_t3_rtag[0] == (s2_t3_tag_q[0] ^ p_o_bit));

                assign bo_t1_pred = bo_t1_hit ? (b_t1_na ? b_t0_taken : b_t1_ctr[2]) : b_t0_taken;
                assign bo_t2_pred = bo_t2_hit ? (b_t2_na ? (bo_t1_hit ? b_t1_ctr[2] : b_t0_taken) : b_t2_ctr[2]) : bo_t1_pred;
                assign bo_t3_pred = bo_t3_hit ? (b_t3_na ? (bo_t2_hit ? b_t2_ctr[2] : (bo_t1_hit ? b_t1_ctr[2] : b_t0_taken)) : b_t3_ctr[2]) : bo_t2_pred;

                assign s2_tage_taken_bo[p_bo] = bo_t3_pred;

                always_comb begin
                    if (bo_t3_hit) begin
                        bo_prov_id   = 2'd3;
                        bo_prov_ctr  = b_t3_ctr;
                        bo_prov_u    = b_t3_u;
                        bo_alt_taken = bo_t2_hit ? b_t2_ctr[2] : (bo_t1_hit ? b_t1_ctr[2] : b_t0_taken);
                        bo_use_alt   = b_t3_na;
                    end
                    else if (bo_t2_hit) begin
                        bo_prov_id   = 2'd2;
                        bo_prov_ctr  = b_t2_ctr;
                        bo_prov_u    = b_t2_u;
                        bo_alt_taken = bo_t1_hit ? b_t1_ctr[2] : b_t0_taken;
                        bo_use_alt   = b_t2_na;
                    end
                    else if (bo_t1_hit) begin
                        bo_prov_id   = 2'd1;
                        bo_prov_ctr  = b_t1_ctr;
                        bo_prov_u    = b_t1_u;
                        bo_alt_taken = b_t0_taken;
                        bo_use_alt   = b_t1_na;
                    end
                    else begin
                        bo_prov_id   = 2'd0;
                        bo_prov_ctr  = {1'b0, b_t0_ctr};
                        bo_prov_u    = 1'b0;
                        bo_alt_taken = b_t0_taken;
                        bo_use_alt   = 1'b0;
                    end
                end

                assign s2_tage_meta_bo[p_bo] = {bo_prov_id, bo_prov_ctr, bo_prov_u, bo_alt_taken,
                                                b_t1_free, b_t2_free, b_t3_free, bo_use_alt, 1'b0};
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Compact 16-entry Direct-Mapped Loop Predictor (IF2 lookup, parallel with TAGE)
    // ------------------------------------------------------------------------
    logic [p_lp_entries-1:0] lp_valid_q;
    logic [p_lp_tag_w-1:0]   lp_tag_q      [0:p_lp_entries-1];
    logic [p_lp_cnt_w-1:0]   lp_trip_cnt_q [0:p_lp_entries-1];
    logic [p_lp_cnt_w-1:0]   lp_arch_cnt_q [0:p_lp_entries-1];
    logic [p_lp_cnt_w-1:0]   lp_spec_cnt_q [0:p_lp_entries-1];
    logic [1:0]              lp_conf_q     [0:p_lp_entries-1];
    logic [p_lp_entries-1:0] lp_dir_q;

    // Pure FF-based per-entry comparisons (computed before S2 mux, zero high-fanout data muxing)
    logic [p_lp_tag_w-1:0]   s2_lp_req_tag;
    logic [p_lp_entries-1:0] lp_e_hit;
    logic [p_lp_entries-1:0] lp_e_ovr;
    logic [p_lp_entries-1:0] lp_e_at_exit;
    logic [p_lp_entries-1:0] lp_e_pred;
    logic [p_lp_cnt_w-1:0]   lp_e_spec_plus1 [0:p_lp_entries-1];
    logic [p_lp_entries-1:0] unused_lp_spec_co;

    assign s2_lp_req_tag = s2_pc_q[16:6];

    logic [p_lp_cnt_w-1:0]   lp_cur_cnt [0:p_lp_entries-1];

    generate
        for (genvar e = 0; e < p_lp_entries; e = e + 1) begin : g_lp_entry_cmp
            assign lp_cur_cnt[e]   = lp_restore_q ? lp_arch_cnt_q[e] : lp_spec_cnt_q[e];
            assign lp_e_hit[e]     = lp_valid_q[e] && (lp_tag_q[e] == s2_lp_req_tag);
            assign lp_e_ovr[e]     = lp_e_hit[e] && (&lp_conf_q[e]) && (|lp_trip_cnt_q[e]);
            assign lp_e_at_exit[e] = (lp_cur_cnt[e] == lp_trip_cnt_q[e]);
            assign lp_e_pred[e]    = lp_e_at_exit[e] ? !lp_dir_q[e] : lp_dir_q[e];
            assign {unused_lp_spec_co[e], lp_e_spec_plus1[e]} =
                {1'b0, lp_cur_cnt[e]} + {{p_lp_cnt_w{1'b0}}, 1'b1};
        end
    endgenerate

    logic [p_lp_idx_w-1:0] s2_lp_idx_w0, s2_lp_idx_w1;
    logic [1:0]            s2_lp_w_hit;
    logic [1:0]            s2_lp_w_ovr;
    logic [1:0]            s2_lp_w_exit;
    logic [1:0]            s2_lp_w_pred;

    assign s2_lp_idx_w0    = {s2_pc_q[5:4], s2_off[0][2:1]};
    assign s2_lp_idx_w1    = {s2_pc_q[5:4], s2_off[1][2:1]};
    assign s2_lp_w_hit[0]  = lp_e_hit[s2_lp_idx_w0];
    assign s2_lp_w_hit[1]  = lp_e_hit[s2_lp_idx_w1];
    assign s2_lp_w_ovr[0]  = lp_e_ovr[s2_lp_idx_w0];
    assign s2_lp_w_ovr[1]  = lp_e_ovr[s2_lp_idx_w1];
    assign s2_lp_w_exit[0] = s2_lp_w_ovr[0] && lp_e_at_exit[s2_lp_idx_w0];
    assign s2_lp_w_exit[1] = s2_lp_w_ovr[1] && lp_e_at_exit[s2_lp_idx_w1];
    assign s2_lp_w_pred[0] = lp_e_pred[s2_lp_idx_w0];
    assign s2_lp_w_pred[1] = lp_e_pred[s2_lp_idx_w1];

    // L1 BTB way hit & bank-specific conditional prediction (TAGE + Loop Predictor per way)
    logic [1:0] s2_way_bank;
    logic [1:0] s2_way_cond_taken;
    logic [1:0] s2_way_hit;
    logic [1:0] s2_way_taken;

    assign s2_way_bank[0]       = s2_off[0][2] ^ s2_off[0][1];
    assign s2_way_bank[1]       = s2_off[1][2] ^ s2_off[1][1];
    assign s2_way_cond_taken[0] = s2_lp_w_ovr[0]
        ? s2_lp_w_pred[0]
        : s2_tage_taken_bo[{s2_way_bank[0], s2_off[0][0]}];
    assign s2_way_cond_taken[1] = s2_lp_w_ovr[1]
        ? s2_lp_w_pred[1]
        : s2_tage_taken_bo[{s2_way_bank[1], s2_off[1][0]}];

    assign s2_way_hit[0]   = s2_v[0] && (s2_tag[0] == s2_l1_req_tag) && (s2_off[0] >= s2_req_off);
    assign s2_way_hit[1]   = s2_v[1] && (s2_tag[1] == s2_l1_req_tag) && (s2_off[1] >= s2_req_off);
    assign s2_way_taken[0] = s2_way_hit[0] && ((s2_typ[0] != p_br_cond) || s2_way_cond_taken[0]);
    assign s2_way_taken[1] = s2_way_hit[1] && ((s2_typ[1] != p_br_cond) || s2_way_cond_taken[1]);

    // Multi-branch 16B block selection:
    // Select earliest taken branch (min(off0, off1)); if the earlier matching branch
    // is conditional and predicted Not-Taken (by TAGE or Loop Predictor), seamlessly
    // select the second matching way in the same 16B block.
    logic s2_off_lt_w1;
    logic s2_any_taken;
    logic s2_pick_w1;
    assign s2_off_lt_w1 = (s2_off[1] < s2_off[0]);
    assign s2_any_taken = s2_way_taken[0] || s2_way_taken[1];
    assign s2_pick_w1   = s2_any_taken
        ? (s2_way_taken[1] && (!s2_way_taken[0] || s2_off_lt_w1))
        : (s2_way_hit[1]   && (!s2_way_hit[0]   || s2_off_lt_w1));

    logic                  s2_btb_hit;
    logic                  s2_btb_taken;
    logic [p_tgt_w-1:0]    s2_sel_tgt;
    logic [2:0]            s2_sel_off;
    logic [1:0]            s2_sel_typ;
    logic                  s2_sel_rvc;
    logic                  s2_sel_lcy;
    logic                  s2_sel_bank;
    logic                  s2_sel_off0;
    logic                  s2_sel_lp_exit;

    assign s2_btb_hit     = s2_way_hit[0] || s2_way_hit[1];
    assign s2_btb_taken   = s2_way_taken[0] || s2_way_taken[1];
    assign s2_sel_off     = s2_pick_w1 ? s2_off[1] : s2_off[0];
    assign s2_sel_typ     = s2_pick_w1 ? s2_typ[1] : s2_typ[0];
    assign s2_sel_rvc     = s2_pick_w1 ? s2_rvc[1] : s2_rvc[0];
    assign s2_sel_lcy     = s2_pick_w1 ? s2_lcy[1] : s2_lcy[0];
    assign s2_sel_bank    = s2_btb_hit ? (s2_sel_off[2] ^ s2_sel_off[1]) : (s2_pc_q[3] ^ s2_pc_q[2]);
    assign s2_sel_off0    = s2_btb_hit ? s2_sel_off[0] : s2_pc_q[1];
    assign s2_sel_lp_exit = s2_btb_hit && (s2_sel_typ == p_br_cond) &&
                            (s2_pick_w1 ? s2_lp_w_exit[1] : s2_lp_w_exit[0]);

    // IF2 16-entry IBTB lookup (parallel with TAGE/Loop; overrides non-call/non-ret jump target)
    logic [p_ibtb_tag_w-1:0] s2_ibtb_rtag;
    logic [p_tgt_w-1:0]      s2_ibtb_tgt;
    logic [p_ibtb_tag_w-1:0] s2_ibtb_exp_tag;
    logic                    s2_ibtb_hit;
    logic                    s2_use_ibtb;

    assign {s2_ibtb_rtag, s2_ibtb_tgt} = s2_ibtb_entry_q;
    assign s2_ibtb_exp_tag             = f_ibtb_tag(s2_pc_q[20:8], s2_sel_off, s2_ghr_pre_q[7:0]);
    assign s2_ibtb_hit                 = s2_ibtb_v_q && (s2_ibtb_rtag == s2_ibtb_exp_tag);
    assign s2_use_ibtb                 = s2_btb_hit && (s2_sel_typ == p_br_jal) && s2_ibtb_hit;

    // S2 RAS top target (s2_valid_q is guaranteed 0 on the cycle after s2_ovr_int, so no S3 bypass needed)
    logic [p_tgt_w-1:0] s2_ras_top_target;
    assign s2_ras_top_target = ras_q[s2_ras_tos_pre_q];

    // Speculative CALL link PC in IF2 (handles 32-bit straddling CALL at off==7 -> +2 into next block)
    logic [p_tgt_w-1:0] s2_link_pc;
    assign s2_link_pc = s2_sel_lcy
        ? {s2_blk_hi_plus1_q, 2'b00, ((s2_sel_off == 3'd7) && (!s2_sel_rvc))}
        : {s2_pc_q[P_XLEN-1:4], (s2_sel_off + (s2_sel_rvc ? 3'd1 : 3'd2))};

    logic              s2_take;
    logic              s2_straddle_take;
    logic              s2_is_ret;
    assign s2_is_ret        = (s2_sel_typ == p_br_ret);
    assign s2_take          = s2_btb_taken && ((s2_sel_off != 3'd7) || s2_sel_rvc);
    assign s2_straddle_take = s2_btb_taken && (s2_sel_off == 3'd7) && (!s2_sel_rvc);

    // 4-way replicated mux selects to cap fanout <= 16 on 64-bit target/next-PC paths
    logic [P_XLEN-1:0] s2_eff_target;
    logic [P_XLEN-1:0] s2_ovr_next_pc;
    logic [P_XLEN-1:0] s2_seq_pc;
    assign s2_seq_pc = {s2_blk_hi_plus1_q, 4'b0000};

    generate
        for (genvar s = 0; s < p_xlen_slices; s = s + 1) begin : g_s2_tgt_slice
            logic sl_pick_w1;
            logic sl_is_ret;
            logic sl_use_ibtb;
            logic sl_take;
            assign sl_pick_w1  = s2_valid_rep_q[s] && s2_pick_w1;
            assign sl_is_ret   = s2_valid_rep_q[s] && s2_is_ret;
            assign sl_use_ibtb = s2_valid_rep_q[s] && s2_use_ibtb;
            assign sl_take     = s2_valid_rep_q[s] && s2_take;

            if (s == 0) begin : g_s0
                assign s2_sel_tgt[14:0]    = sl_pick_w1  ? s2_tgt[1][14:0] : s2_tgt[0][14:0];
                assign s2_eff_target[15:0] = sl_is_ret   ? {s2_ras_top_target[14:0], 1'b0} :
                                             sl_use_ibtb ? {s2_ibtb_tgt[14:0], 1'b0} :
                                                           {s2_sel_tgt[14:0], 1'b0};
                assign s2_ovr_next_pc[15:0] = sl_take ? s2_eff_target[15:0] : s2_seq_pc[15:0];
            end
            else begin : g_sn
                localparam int lo_t = s * 16 - 1;
                localparam int lo_p = s * 16;
                assign s2_sel_tgt[lo_t +: 16]    = sl_pick_w1  ? s2_tgt[1][lo_t +: 16] : s2_tgt[0][lo_t +: 16];
                assign s2_eff_target[lo_p +: 16] = sl_is_ret   ? s2_ras_top_target[lo_t +: 16] :
                                                   sl_use_ibtb ? s2_ibtb_tgt[lo_t +: 16] :
                                                                 s2_sel_tgt[lo_t +: 16];
                assign s2_ovr_next_pc[lo_p +: 16] = sl_take ? s2_eff_target[lo_p +: 16] : s2_seq_pc[lo_p +: 16];
            end
        end
    endgenerate

    // Parallelize 63-bit target mismatch compare with TAGE & L1 way selection
    logic s2_tgt_ne_w0, s2_tgt_ne_w1, s2_tgt_ne_ras, s2_tgt_ne_ibtb, s2_eff_tgt_ne;
    logic unused_s2_l0_tgt_b0;
    assign unused_s2_l0_tgt_b0 = s2_l0_target_q[0];
    assign s2_tgt_ne_w0   = (s2_tgt[0] != s2_l0_target_q[P_XLEN-1:1]);
    assign s2_tgt_ne_w1   = (s2_tgt[1] != s2_l0_target_q[P_XLEN-1:1]);
    assign s2_tgt_ne_ras  = (s2_ras_top_target != s2_l0_target_q[P_XLEN-1:1]);
    assign s2_tgt_ne_ibtb = (s2_ibtb_tgt != s2_l0_target_q[P_XLEN-1:1]);
    assign s2_eff_tgt_ne  = s2_is_ret   ? s2_tgt_ne_ras  :
                            s2_use_ibtb ? s2_tgt_ne_ibtb :
                            s2_pick_w1  ? s2_tgt_ne_w1   :
                                          s2_tgt_ne_w0;

    logic s2_mismatch;
    assign s2_mismatch = (s2_take != s2_l0_take_q) ||
                         ((s2_take || s2_straddle_take) && s2_eff_tgt_ne) ||
                         (s2_take && (s2_sel_off != s2_l0_off_q)) ||
                         (s2_straddle_take != s2_l0_straddle_q);

    logic       s2_ovr_cond;
    logic       s2_ovr_ext;
    logic       s2_ovr_int;
    logic [1:0] s2_ovr_ghr;
    assign s2_ovr_cond   = s2_mismatch && !i_redirect_valid && !i_align_redir_valid && !(i_upd_valid && i_upd_mispred);
    assign s2_ovr_ext    = s2_valid_rep_q[3] && s2_ovr_cond;
    assign s2_ovr_int    = s2_valid_rep_q[2] && s2_ovr_cond;
    assign s2_ovr_ghr[0] = s2_valid_rep_q[0] && s2_ovr_cond;
    assign s2_ovr_ghr[1] = s2_valid_rep_q[1] && s2_ovr_cond;

    assign o_s2_valid            = s2_valid_q;
    assign o_s2_override_valid   = s2_ovr_ext;
    assign o_s2_override_next_pc = s2_ovr_next_pc;
    assign o_s2_pred_taken       = s2_btb_taken;
    assign o_s2_pred_target      = s2_eff_target;
    assign o_s2_pred_br_offset   = s2_sel_off;
    assign o_s2_pred_is_rvc      = s2_sel_rvc;
    assign o_s2_pred_ghr         = s2_ghr_pre_q;
    assign o_s2_pred_ras_tos     = s2_ras_tos_pre_q;
    assign o_s2_pred_tage_meta   = s2_tage_meta_bo[{s2_sel_bank, s2_sel_off0}];
    assign o_s2_straddle_take    = s2_straddle_take;

    // ------------------------------------------------------------------------
    // EX1 Update Decoding & LFSR for TAGE allocation
    // ------------------------------------------------------------------------
    logic [p_l0_idx_w-1:0] upd_l0_set;
    logic [p_l0_tag_w-1:0] upd_l0_tag;
    logic [p_l1_idx_w-1:0] upd_l1_set;
    logic [p_l1_tag_w-1:0] upd_l1_tag;
    logic [2:0]            upd_off;
    logic                  upd_bank;
    logic [p_tgt_w-1:0]    upd_tgt;
    logic [1:0]            upd_br_type;
    logic                  upd_link_carry;

    assign upd_l0_set = i_upd_pc[p_set_lsb +: p_l0_idx_w];
    assign upd_l0_tag = i_upd_pc[8 +: p_l0_tag_w];
    assign upd_l1_set = i_upd_pc[p_set_lsb +: p_l1_idx_w];
    assign upd_l1_tag = i_upd_pc[12 +: p_l1_tag_w];
    assign upd_off    = i_upd_pc[3:1];
    assign upd_bank   = i_upd_pc[3] ^ i_upd_pc[2];
    assign upd_tgt    = i_upd_target[P_XLEN-1:1];

    always_comb begin
        if (i_upd_is_cond)      upd_br_type = p_br_cond;
        else if (i_upd_is_ret)  upd_br_type = p_br_ret;
        else if (i_upd_is_call) upd_br_type = p_br_call;
        else                    upd_br_type = p_br_jal;
    end
    assign upd_link_carry = (upd_off == 3'd7) || ((upd_off == 3'd6) && (!i_upd_is_rvc));

    logic [1:0] upd_prov_id;
    logic [2:0] upd_prov_ctr;
    logic       upd_prov_u;
    logic       upd_alt_taken;
    logic       upd_t1_free, upd_t2_free, upd_t3_free;
    logic       upd_use_alt, upd_rsvd;
    assign {upd_prov_id, upd_prov_ctr, upd_prov_u, upd_alt_taken,
            upd_t1_free, upd_t2_free, upd_t3_free, upd_use_alt, upd_rsvd} = i_upd_tage_meta;

    logic [p_t0_idx_w-1:0] upd_t0_idx;
    logic [p_tx_idx_w-1:0] upd_t1_idx, upd_t2_idx, upd_t3_idx;
    logic [p_tx_tag_w-1:0] upd_t1_tag, upd_t2_tag, upd_t3_tag;
    assign upd_t0_idx = i_upd_pc[p_set_lsb +: p_t0_idx_w];
    assign upd_t1_idx = f_t1_idx(i_upd_pc[19:4], i_upd_ghr[4:0]);
    assign upd_t1_tag = f_t1_tag(i_upd_pc[21:4], i_upd_ghr[4:0]) ^ {{(p_tx_tag_w-1){1'b0}}, upd_off[0]};
    assign upd_t2_idx = f_t2_idx(i_upd_pc[19:4], i_upd_ghr[11:0]);
    assign upd_t2_tag = f_t2_tag(i_upd_pc[21:4], i_upd_ghr[11:0]) ^ {{(p_tx_tag_w-1){1'b0}}, upd_off[0]};
    assign upd_t3_idx = f_t3_idx(i_upd_pc[19:4], i_upd_ghr);
    assign upd_t3_tag = f_t3_tag(i_upd_pc[21:4], i_upd_ghr)      ^ {{(p_tx_tag_w-1){1'b0}}, upd_off[0]};

    logic [p_ibtb_idx_w-1:0] upd_ibtb_idx;
    logic [p_ibtb_tag_w-1:0] upd_ibtb_tag;
    assign upd_ibtb_idx = f_ibtb_idx(i_upd_pc[7:4], i_upd_ghr[11:0]);
    assign upd_ibtb_tag = f_ibtb_tag(i_upd_pc[20:8], upd_off, i_upd_ghr[7:0]);

    logic [7:0] lfsr_q;
    logic       unused_tage_meta;
    assign unused_tage_meta = upd_use_alt ^ upd_rsvd;

    // ------------------------------------------------------------------------
    // Pre-computed update helpers & 1-cycle registered predictor training
    // ------------------------------------------------------------------------
    // Multi-branch 16B fetch block IF2 conditional GHR helpers
    logic [1:0]            s2_exec_w;
    logic [1:0]            s2_exec_cond;
    logic                  s2_dual_cond;
    logic                  s2_one_cond;
    logic                  s2_any_cond;
    logic                  s2_one_taken;
    logic                  s2_dual_t2;
    logic [P_GHR_BITS-1:0] s2_ghr_post;

    assign s2_exec_w[0]    = s2_way_hit[0] && (!s2_way_taken[1] || !s2_off_lt_w1);
    assign s2_exec_w[1]    = s2_way_hit[1] && (!s2_way_taken[0] ||  s2_off_lt_w1);
    assign s2_exec_cond[0] = s2_exec_w[0] && (s2_typ[0] == p_br_cond);
    assign s2_exec_cond[1] = s2_exec_w[1] && (s2_typ[1] == p_br_cond);
    assign s2_dual_cond    = s2_exec_cond[0] && s2_exec_cond[1];
    assign s2_one_cond     = s2_exec_cond[0] ^  s2_exec_cond[1];
    assign s2_any_cond     = s2_exec_cond[0] || s2_exec_cond[1];
    assign s2_one_taken    = s2_exec_cond[0] ? s2_way_taken[0] : s2_way_taken[1];
    assign s2_dual_t2      = s2_way_taken[0] || s2_way_taken[1];
    assign s2_ghr_post     = s2_dual_cond ? {s2_ghr_pre_q[P_GHR_BITS-3:0], 1'b0, s2_dual_t2} :
                             s2_one_cond  ? {s2_ghr_pre_q[P_GHR_BITS-2:0], s2_one_taken}     :
                                            s2_ghr_pre_q;

    // Track preceding correctly-predicted NT conditional branch in same 16B block
    // so mispredict recovery on the 2nd branch preserves the 1st branch's 0 bit in GHR.
    logic        prev_upd_nt_valid_q;
    logic [21:0] prev_upd_nt_blk_q;
    logic [2:0]  prev_upd_nt_off_q;
    logic        upd_same_blk_prev_nt;
    assign upd_same_blk_prev_nt = prev_upd_nt_valid_q &&
                                  (i_upd_pc[25:4] == prev_upd_nt_blk_q) &&
                                  (upd_off > prev_upd_nt_off_q);

    // TAGE write control (combinational pre-decode)
    logic       upd_prov_taken;
    logic       upd_prov_weak;
    logic       upd_new_u;
    logic [1:0] upd_t0_next_ctr;
    logic [2:0] upd_prov_next_ctr;
    logic [2:0] upd_alloc_ctr;
    logic       upd_l0_hnt;
    logic       upd_do_alloc;
    logic       alloc_c1, alloc_c2, alloc_c3, alloc_any_free;
    logic       alloc_t1_en, alloc_t2_en, alloc_t3_en;

    assign upd_prov_taken    = (upd_prov_id == 2'd0) ? upd_prov_ctr[1] : upd_prov_ctr[2];
    assign upd_prov_weak     = (upd_prov_id != 2'd0) && (!upd_prov_u) &&
                               ((upd_prov_ctr == 3'd3) || (upd_prov_ctr == 3'd4));
    assign upd_new_u         = (upd_prov_taken != upd_alt_taken) ? (upd_prov_taken == i_upd_taken) : upd_prov_u;
    assign upd_t0_next_ctr   = f_sat2_upd(upd_prov_ctr[1:0], i_upd_taken);
    assign upd_prov_next_ctr = f_sat3_upd(upd_prov_ctr, i_upd_taken);
    assign upd_alloc_ctr     = i_upd_taken ? 3'd4 : 3'd3;
    // Keep L0 taken hint aligned with post-update TAGE direction so a single
    // loop exit on a strongly-taken loop does not flip L0 and cause an IF2 bubble.
    assign upd_l0_hnt        = (!i_upd_is_cond)      ? 1'b1 :
                               (upd_prov_id == 2'd0) ? upd_t0_next_ctr[1] :
                                                       upd_prov_next_ctr[2];

    // Allocate into a longer table (k > prov_id) only when provider actually mispredicted.
    // Strictly respect u==1 protection; stale u bits are cleared by periodic u-bit decay.
    assign upd_do_alloc   = !i_flush && i_upd_valid && i_upd_is_cond && i_upd_mispred &&
                            (upd_prov_id < 2'd3) && ((upd_prov_id == 2'd0) || (upd_prov_taken != i_upd_taken));
    assign alloc_c1       = (upd_prov_id == 2'd0) && upd_t1_free;
    assign alloc_c2       = (upd_prov_id <= 2'd1) && upd_t2_free;
    assign alloc_c3       = (upd_prov_id <= 2'd2) && upd_t3_free;
    assign alloc_any_free = alloc_c1 || alloc_c2 || alloc_c3;

    always_comb begin
        alloc_t1_en = 1'b0;
        alloc_t2_en = 1'b0;
        alloc_t3_en = 1'b0;

        if (upd_do_alloc && alloc_any_free) begin
            if (alloc_c1) begin
                if ((alloc_c2 || alloc_c3) && (lfsr_q[1:0] == 2'b00)) begin
                    if (alloc_c2) alloc_t2_en = 1'b1;
                    else          alloc_t3_en = 1'b1;
                end
                else begin
                    alloc_t1_en = 1'b1;
                end
            end
            else if (alloc_c2) begin
                if (alloc_c3 && (lfsr_q[1:0] == 2'b00)) alloc_t3_en = 1'b1;
                else                                    alloc_t2_en = 1'b1;
            end
            else begin
                alloc_t3_en = 1'b1;
            end
        end
    end

    // Registered EX1 training pipeline (decouples high-fanout SRAM/L0 write enables)
    logic                    upd_l0_en_q;
    logic [p_l0_idx_w-1:0]   upd_l0_set_q;
    logic [p_l0_tag_w-1:0]   upd_l0_tag_q;
    logic [2:0]              upd_off_q;
    logic [p_l0_entry_w-1:0] upd_l0_entry_q;

    logic                    upd_l1_en_q;
    logic [p_l1_idx_w-1:0]   upd_l1_set_q;
    logic [p_l1_tag_w-1:0]   upd_l1_tag_q;
    logic [p_l1_entry_w-1:0] upd_l1_entry_q;
    logic [p_l1_dir_w-1:0]   upd_l1_dir0_q;
    logic [p_l1_dir_w-1:0]   upd_l1_dir1_q;

    logic                    upd_bank_q;
    logic                    upd_t0_en_q, upd_t1_en_q, upd_t2_en_q, upd_t3_en_q;
    logic                    upd_t1_alloc_en_q, upd_t2_alloc_en_q, upd_t3_alloc_en_q;
    logic [p_t0_idx_w-1:0]   upd_t0_idx_q;
    logic [p_tx_idx_w-1:0]   upd_t1_idx_q, upd_t2_idx_q, upd_t3_idx_q;
    logic [1:0]             upd_t0_wdata_q;
    logic                   upd_new_u_q;
    logic [p_tx_data_w-1:0] upd_t1_wdata_q, upd_t2_wdata_q, upd_t3_wdata_q;
    logic [p_tx_data_w-1:0] upd_t1_alloc_wdata_q, upd_t2_alloc_wdata_q, upd_t3_alloc_wdata_q;

    // Single-port write muxes for separate 1-bit u SRAMs (normal/alloc > periodic decay)
    logic                  t1_u_b0_we, t1_u_b1_we, t2_u_b0_we, t2_u_b1_we, t3_u_b0_we, t3_u_b1_we;
    logic [p_tx_idx_w-1:0] t1_u_b0_widx, t1_u_b1_widx, t2_u_b0_widx, t2_u_b1_widx, t3_u_b0_widx, t3_u_b1_widx;
    logic                  t1_u_b0_wdata, t1_u_b1_wdata, t2_u_b0_wdata, t2_u_b1_wdata, t3_u_b0_wdata, t3_u_b1_wdata;

    assign t1_u_b0_we    = ((upd_t1_en_q || upd_t1_alloc_en_q) && !upd_bank_q) || u_decay_en_q;
    assign t1_u_b0_widx  = ((upd_t1_en_q || upd_t1_alloc_en_q) && !upd_bank_q) ? upd_t1_idx_q : u_decay_idx_q;
    assign t1_u_b0_wdata = (upd_t1_en_q && !upd_bank_q) ? upd_new_u_q : 1'b0;

    assign t1_u_b1_we    = ((upd_t1_en_q || upd_t1_alloc_en_q) &&  upd_bank_q) || u_decay_en_q;
    assign t1_u_b1_widx  = ((upd_t1_en_q || upd_t1_alloc_en_q) &&  upd_bank_q) ? upd_t1_idx_q : u_decay_idx_q;
    assign t1_u_b1_wdata = (upd_t1_en_q &&  upd_bank_q) ? upd_new_u_q : 1'b0;

    assign t2_u_b0_we    = ((upd_t2_en_q || upd_t2_alloc_en_q) && !upd_bank_q) || u_decay_en_q;
    assign t2_u_b0_widx  = ((upd_t2_en_q || upd_t2_alloc_en_q) && !upd_bank_q) ? upd_t2_idx_q : u_decay_idx_q;
    assign t2_u_b0_wdata = (upd_t2_en_q && !upd_bank_q) ? upd_new_u_q : 1'b0;

    assign t2_u_b1_we    = ((upd_t2_en_q || upd_t2_alloc_en_q) &&  upd_bank_q) || u_decay_en_q;
    assign t2_u_b1_widx  = ((upd_t2_en_q || upd_t2_alloc_en_q) &&  upd_bank_q) ? upd_t2_idx_q : u_decay_idx_q;
    assign t2_u_b1_wdata = (upd_t2_en_q &&  upd_bank_q) ? upd_new_u_q : 1'b0;

    assign t3_u_b0_we    = ((upd_t3_en_q || upd_t3_alloc_en_q) && !upd_bank_q) || u_decay_en_q;
    assign t3_u_b0_widx  = ((upd_t3_en_q || upd_t3_alloc_en_q) && !upd_bank_q) ? upd_t3_idx_q : u_decay_idx_q;
    assign t3_u_b0_wdata = (upd_t3_en_q && !upd_bank_q) ? upd_new_u_q : 1'b0;

    assign t3_u_b1_we    = ((upd_t3_en_q || upd_t3_alloc_en_q) &&  upd_bank_q) || u_decay_en_q;
    assign t3_u_b1_widx  = ((upd_t3_en_q || upd_t3_alloc_en_q) &&  upd_bank_q) ? upd_t3_idx_q : u_decay_idx_q;
    assign t3_u_b1_wdata = (upd_t3_en_q &&  upd_bank_q) ? upd_new_u_q : 1'b0;
    logic                      upd_ibtb_en_q;
    logic [p_ibtb_idx_w-1:0]   upd_ibtb_idx_q;
    logic [p_ibtb_entry_w-1:0] upd_ibtb_wdata_q;

    // Exact L1 BTB way selection (from SRAM directory {valid, tag, off}: zero FF array fanout)
    // Sibling-preserving: if one way holds another branch in the same 16B block (same tag,
    // different offset), allocate into the OTHER way so both branches coexist in the block.
    logic upd_l1_v0, upd_l1_v1, upd_l1_blk_m0, upd_l1_blk_m1, upd_l1_m0, upd_l1_m1, upd_l1_wr_w1;
    assign upd_l1_v0     = upd_l1_dir0_q[p_l1_dir_w-1];
    assign upd_l1_v1     = upd_l1_dir1_q[p_l1_dir_w-1];
    assign upd_l1_blk_m0 = (upd_l1_dir0_q[p_l1_dir_w-1:3] == {1'b1, upd_l1_tag_q});
    assign upd_l1_blk_m1 = (upd_l1_dir1_q[p_l1_dir_w-1:3] == {1'b1, upd_l1_tag_q});
    assign upd_l1_m0     = upd_l1_blk_m0 && (upd_l1_dir0_q[2:0] == upd_off_q);
    assign upd_l1_m1     = upd_l1_blk_m1 && (upd_l1_dir1_q[2:0] == upd_off_q);
    assign upd_l1_wr_w1  = upd_l1_m0                      ? 1'b0 :
                           upd_l1_m1                      ? 1'b1 :
                           !upd_l1_v0                     ? 1'b0 :
                           !upd_l1_v1                     ? 1'b1 :
                           (upd_l1_blk_m0 && !upd_l1_blk_m1) ? 1'b1 :
                           (upd_l1_blk_m1 && !upd_l1_blk_m0) ? 1'b0 :
                                                            lfsr_q[0];

    // Stage 2 of L1 BTB write pipeline: register write enables so FF directly drives SRAM WE
    logic                    upd_l1_we0_q;
    logic                    upd_l1_we1_q;
    logic [p_l1_idx_w-1:0]   upd_l1_set_q2;
    logic [p_l1_entry_w-1:0] upd_l1_entry_q2;
    logic [p_l1_dir_w-1:0]   upd_l1_dir_wdata_q2;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            upd_l1_we0_q <= 1'b0;
            upd_l1_we1_q <= 1'b0;
        end
        else begin
            upd_l1_we0_q <= !i_flush && upd_l1_en_q && !upd_l1_wr_w1;
            upd_l1_we1_q <= !i_flush && upd_l1_en_q &&  upd_l1_wr_w1;
        end
    end

    always_ff @(posedge clk) begin
        upd_l1_set_q2       <= upd_l1_set_q;
        upd_l1_entry_q2     <= upd_l1_entry_q;
        upd_l1_dir_wdata_q2 <= {1'b1, upd_l1_tag_q, upd_off_q};
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            upd_l0_en_q       <= 1'b0;
            upd_l1_en_q       <= 1'b0;
            upd_t0_en_q       <= 1'b0;
            upd_t1_en_q       <= 1'b0;
            upd_t2_en_q       <= 1'b0;
            upd_t3_en_q       <= 1'b0;
            upd_t1_alloc_en_q <= 1'b0;
            upd_t2_alloc_en_q <= 1'b0;
            upd_t3_alloc_en_q <= 1'b0;
            upd_ibtb_en_q     <= 1'b0;
        end
        else begin
            upd_l0_en_q       <= !i_flush && i_upd_valid && (i_upd_taken || i_upd_mispred);
            // Only allocate/update L1 BTB for taken branches (exact way match avoids duplication)
            upd_l1_en_q       <= !i_flush && i_upd_valid && i_upd_taken;

            upd_t0_en_q       <= !i_flush && i_upd_valid && i_upd_is_cond && (upd_prov_id == 2'd0);
            upd_t1_en_q       <= !i_flush && i_upd_valid && i_upd_is_cond && (upd_prov_id == 2'd1);
            upd_t2_en_q       <= !i_flush && i_upd_valid && i_upd_is_cond && (upd_prov_id == 2'd2);
            upd_t3_en_q       <= !i_flush && i_upd_valid && i_upd_is_cond && (upd_prov_id == 2'd3);

            upd_t1_alloc_en_q <= alloc_t1_en;
            upd_t2_alloc_en_q <= alloc_t2_en;
            upd_t3_alloc_en_q <= alloc_t3_en;
            upd_ibtb_en_q     <= !i_flush && i_upd_valid && (!i_upd_is_cond) &&
                                 (!i_upd_is_call) && (!i_upd_is_ret) && i_upd_taken;
        end
    end

    always_ff @(posedge clk) begin
        upd_l0_set_q         <= upd_l0_set;
        upd_l0_tag_q         <= upd_l0_tag;
        upd_off_q            <= upd_off;
        upd_bank_q           <= upd_bank;
        upd_l0_entry_q       <= {upd_l0_tag, upd_tgt, upd_off, upd_br_type, i_upd_is_rvc, upd_link_carry, upd_l0_hnt};

        upd_l1_set_q         <= upd_l1_set;
        upd_l1_tag_q         <= upd_l1_tag;
        upd_l1_entry_q       <= {1'b1, upd_l1_tag, upd_tgt, upd_off, upd_br_type, i_upd_is_rvc, upd_link_carry};

        upd_t0_idx_q         <= upd_t0_idx;
        upd_t1_idx_q         <= upd_t1_idx;
        upd_t2_idx_q         <= upd_t2_idx;
        upd_t3_idx_q         <= upd_t3_idx;

        upd_t0_wdata_q       <= upd_t0_next_ctr;
        upd_new_u_q          <= upd_new_u;
        upd_t1_wdata_q       <= {1'b1, upd_t1_tag, upd_prov_next_ctr};
        upd_t2_wdata_q       <= {1'b1, upd_t2_tag, upd_prov_next_ctr};
        upd_t3_wdata_q       <= {1'b1, upd_t3_tag, upd_prov_next_ctr};

        upd_t1_alloc_wdata_q <= {1'b1, upd_t1_tag, upd_alloc_ctr};
        upd_t2_alloc_wdata_q <= {1'b1, upd_t2_tag, upd_alloc_ctr};
        upd_t3_alloc_wdata_q <= {1'b1, upd_t3_tag, upd_alloc_ctr};

        upd_ibtb_idx_q       <= upd_ibtb_idx;
        upd_ibtb_wdata_q     <= {upd_ibtb_tag, upd_tgt};
    end

    // Registered IF2 L0 warming (decouples o_s2_override_valid from L0 write enables)
    logic                    s3_l0_en_q;
    logic [p_l0_idx_w-1:0]   s3_l0_set_q;
    logic [p_l0_tag_w-1:0]   s3_l0_tag_q;
    logic [2:0]              s3_l0_off_q;
    logic [p_l0_entry_w-1:0] s3_l0_entry_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s3_l0_en_q <= 1'b0;
        end
        else begin
            s3_l0_en_q <= !i_flush && s2_ovr_int && s2_btb_hit && !s2_sel_lp_exit;
        end
    end

    always_ff @(posedge clk) begin
        s3_l0_set_q   <= s2_pc_q[p_set_lsb +: p_l0_idx_w];
        s3_l0_tag_q   <= s2_pc_q[8 +: p_l0_tag_w];
        s3_l0_off_q   <= s2_sel_off;
        s3_l0_entry_q <= {s2_pc_q[8 +: p_l0_tag_w], s2_eff_target[P_XLEN-1:1], s2_sel_off, s2_sel_typ, s2_sel_rvc, s2_sel_lcy, s2_btb_taken};
    end

    // L0 write target way & entry (registered EX1 or registered IF2 override; exact tag+off match)
    logic                    l0_wr_en;
    logic [p_l0_idx_w-1:0]   l0_wr_set;
    logic [p_l0_tag_w-1:0]   l0_wr_tag;
    logic [2:0]              l0_wr_off;
    logic                    l0_wr_w1;
    logic [p_l0_entry_w-1:0] l0_wr_entry;

    assign l0_wr_en    = upd_l0_en_q || s3_l0_en_q;
    assign l0_wr_set   = upd_l0_en_q ? upd_l0_set_q   : s3_l0_set_q;
    assign l0_wr_tag   = upd_l0_en_q ? upd_l0_tag_q   : s3_l0_tag_q;
    assign l0_wr_off   = upd_l0_en_q ? upd_off_q      : s3_l0_off_q;
    assign l0_wr_entry = upd_l0_en_q ? upd_l0_entry_q : s3_l0_entry_q;

    always_comb begin
        logic [p_l0_tag_w-1:0] t0, t1;
        logic [2:0]            o0, o1;
        logic                  blk0, blk1;
        logic                  m0, m1;

        t0   = l0_w0_q[l0_wr_set][p_l0_entry_w-1 -: p_l0_tag_w];
        t1   = l0_w1_q[l0_wr_set][p_l0_entry_w-1 -: p_l0_tag_w];
        o0   = l0_w0_q[l0_wr_set][5 +: 3];
        o1   = l0_w1_q[l0_wr_set][5 +: 3];
        blk0 = l0_v0_q[l0_wr_set] && (t0 == l0_wr_tag);
        blk1 = l0_v1_q[l0_wr_set] && (t1 == l0_wr_tag);
        m0   = blk0 && (o0 == l0_wr_off);
        m1   = blk1 && (o1 == l0_wr_off);

        if (m0)                        l0_wr_w1 = 1'b0;
        else if (m1)                   l0_wr_w1 = 1'b1;
        else if (!l0_v0_q[l0_wr_set])  l0_wr_w1 = 1'b0;
        else if (!l0_v1_q[l0_wr_set])  l0_wr_w1 = 1'b1;
        else if (blk0 && !blk1)        l0_wr_w1 = 1'b1;
        else if (blk1 && !blk0)        l0_wr_w1 = 1'b0;
        else                           l0_wr_w1 = l0_plru_q[l0_wr_set];
    end

    // Register L0 write enables & payload so FF directly drives L0 RAM WE (zero combinational fanout)
    logic                    l0_we0_q;
    logic                    l0_we1_q;
    logic [p_l0_idx_w-1:0]   l0_wr_set_q;
    logic [p_l0_entry_w-1:0] l0_wr_entry_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            l0_we0_q <= 1'b0;
            l0_we1_q <= 1'b0;
        end
        else begin
            l0_we0_q <= !i_flush && l0_wr_en && !l0_wr_w1;
            l0_we1_q <= !i_flush && l0_wr_en &&  l0_wr_w1;
        end
    end

    always_ff @(posedge clk) begin
        l0_wr_set_q   <= l0_wr_set;
        l0_wr_entry_q <= l0_wr_entry;
    end

    // ------------------------------------------------------------------------
    // Loop Predictor EX1 Architectural Update & IF2 Speculative Step (16-entry DM)
    // ------------------------------------------------------------------------
    logic [p_lp_idx_w-1:0]   upd_lp_idx;
    logic [p_lp_tag_w-1:0]   upd_lp_tag;
    logic                    upd_lp_cond;
    logic                    upd_lp_hit;
    logic                    upd_lp_can_replace;
    logic                    upd_lp_alloc_en;
    logic                    upd_lp_age_en;
    logic                    upd_lp_wr_any;
    logic                    lp_spec_restore;
    logic                    lp_restore_q;

    // EX1 matched-entry operands & next values
    logic [p_lp_cnt_w-1:0]   upd_lp_cur_arch;
    logic [p_lp_cnt_w-1:0]   upd_lp_cur_trip;
    logic [1:0]              upd_lp_cur_conf;
    logic                    upd_lp_cur_dir;
    logic [p_lp_cnt_w-1:0]   upd_lp_arch_plus1;
    logic                    unused_lp_arch_co;
    logic [p_lp_cnt_w-1:0]   upd_lp_next_arch;
    logic [p_lp_cnt_w-1:0]   upd_lp_next_trip;
    logic [1:0]              upd_lp_next_conf;
    logic                    upd_lp_next_dir;
    logic                    upd_lp_arch_nz;
    logic                    upd_lp_trip_nz;
    logic                    upd_lp_cnt_eq;

    // IF2 speculative-step controls for both L1 BTB ways (supports 2 loops in 16B block)
    logic [1:0]              lp_s2_upd_w;

    assign upd_lp_idx         = i_upd_pc[5:2];
    assign upd_lp_tag         = i_upd_pc[16:6];
    assign upd_lp_cond        = !i_flush && i_upd_valid && i_upd_is_cond;
    assign upd_lp_hit         = lp_valid_q[upd_lp_idx] && (lp_tag_q[upd_lp_idx] == upd_lp_tag);
    assign upd_lp_can_replace = !lp_valid_q[upd_lp_idx] || (lp_conf_q[upd_lp_idx] == 2'd0);
    assign upd_lp_alloc_en    = upd_lp_cond && !upd_lp_hit && i_upd_mispred && upd_lp_can_replace;
    assign upd_lp_age_en      = upd_lp_cond && !upd_lp_hit && i_upd_mispred && !upd_lp_can_replace;
    assign upd_lp_wr_any      = (upd_lp_cond && upd_lp_hit) || upd_lp_alloc_en;
    assign lp_spec_restore    = (i_upd_valid && i_upd_mispred) || i_redirect_valid;

    assign upd_lp_cur_arch    = lp_arch_cnt_q[upd_lp_idx];
    assign upd_lp_cur_trip    = lp_trip_cnt_q[upd_lp_idx];
    assign upd_lp_cur_conf    = lp_conf_q[upd_lp_idx];
    assign upd_lp_cur_dir     = lp_dir_q[upd_lp_idx];

    assign {unused_lp_arch_co, upd_lp_arch_plus1} = {1'b0, upd_lp_cur_arch} + {{p_lp_cnt_w{1'b0}}, 1'b1};
    assign upd_lp_arch_nz = |upd_lp_cur_arch;
    assign upd_lp_trip_nz = |upd_lp_cur_trip;
    assign upd_lp_cnt_eq  = (upd_lp_cur_arch == upd_lp_cur_trip);

    always_comb begin
        upd_lp_next_arch = '0;
        upd_lp_next_trip = upd_lp_cur_trip;
        upd_lp_next_conf = upd_lp_cur_conf;
        upd_lp_next_dir  = upd_lp_cur_dir;

        if (i_upd_taken == upd_lp_cur_dir) begin
            // Loop continues in loop_dir
            upd_lp_next_arch = (&upd_lp_cur_arch) ? p_lp_max_cnt : upd_lp_arch_plus1;
            if ((upd_lp_trip_nz && upd_lp_cnt_eq) || (&upd_lp_cur_arch)) begin
                // Exceeded learned trip_cnt or saturated 8-bit counter -> drop confidence
                upd_lp_next_conf = 2'd0;
            end
        end
        else begin
            // Loop exited (!loop_dir)
            if (!upd_lp_arch_nz) begin
                // Consecutive !loop_dir -> flip loop_dir and restart learning
                upd_lp_next_dir  = i_upd_taken;
                upd_lp_next_arch = {{(p_lp_cnt_w-1){1'b0}}, 1'b1};
                upd_lp_next_trip = '0;
                upd_lp_next_conf = 2'd0;
            end
            else if (upd_lp_cnt_eq) begin
                upd_lp_next_arch = '0;
                upd_lp_next_conf = (&upd_lp_cur_conf) ? 2'd3 : (upd_lp_cur_conf + 2'd1);
            end
            else begin
                upd_lp_next_arch = '0;
                upd_lp_next_trip = upd_lp_cur_arch;
                upd_lp_next_conf = 2'd0;
            end
        end
    end

    // EX1 hit vs alloc write data
    logic [p_lp_cnt_w-1:0]   upd_lp_w_arch;
    logic [p_lp_cnt_w-1:0]   upd_lp_w_trip;
    logic [1:0]              upd_lp_w_conf;
    logic                    upd_lp_w_dir;
    assign upd_lp_w_arch = upd_lp_hit ? upd_lp_next_arch : '0;
    assign upd_lp_w_trip = upd_lp_hit ? upd_lp_next_trip : '0;
    assign upd_lp_w_conf = upd_lp_hit ? upd_lp_next_conf : 2'd0;
    assign upd_lp_w_dir  = upd_lp_hit ? upd_lp_next_dir  : !i_upd_taken;

    // IF2 speculative iteration step on executed conditional branches (supports 2 loops in 16B block)
    assign lp_s2_upd_w[0] = !i_flush && s2_valid_q && !i_align_redir_valid &&
                            s2_exec_w[0] && (s2_typ[0] == p_br_cond) && s2_lp_w_hit[0];
    assign lp_s2_upd_w[1] = !i_flush && s2_valid_q && !i_align_redir_valid &&
                            s2_exec_w[1] && (s2_typ[1] == p_br_cond) && s2_lp_w_hit[1];

    // Local per-entry speculative next count uses lp_e_spec_plus1[e] directly in always_ff

    // RAS write & next-TOS helpers
    logic [p_ras_ptr_w-1:0] s2_ras_tos_plus1;
    logic [p_ras_ptr_w-1:0] s2_ras_tos_minus1;
    logic                   unused_s2_ras_co0, unused_s2_ras_co1;
    assign {unused_s2_ras_co0, s2_ras_tos_plus1}  = {1'b0, s2_ras_tos_pre_q} + {{p_ras_ptr_w{1'b0}}, 1'b1};
    assign {unused_s2_ras_co1, s2_ras_tos_minus1} = {1'b0, s2_ras_tos_pre_q} - {{p_ras_ptr_w{1'b0}}, 1'b1};

    logic                   ras_upd_wr_en;
    logic                   ras_align_wr_en;
    logic                   ras_s2_wr_en;
    logic                   s3_ras_wr_fire;
    logic                   ras_l0_wr_en;
    logic [p_ras_ptr_w-1:0] upd_ras_wr_idx;
    logic [p_tgt_w-1:0]     upd_link_pc;
    logic                   unused_upd_link_co;
    assign {unused_upd_link_co, upd_link_pc} = {1'b0, i_upd_pc[P_XLEN-1:1]} + (i_upd_is_rvc ? P_XLEN'(1) : P_XLEN'(2));

    assign upd_ras_wr_idx  = i_upd_is_ret ? i_upd_ras_tos : upd_ras_plus1;
    assign ras_upd_wr_en   = !i_flush && i_upd_valid && i_upd_mispred && i_upd_is_call;
    assign ras_align_wr_en = !i_flush && !(i_upd_valid && i_upd_mispred) &&
                             i_align_redir_valid && i_align_redir_is_call;
    assign ras_s2_wr_en             = !i_flush && !(i_upd_valid && i_upd_mispred) && !i_align_redir_valid &&
                                      s2_ovr_int && s2_btb_taken && (s2_sel_typ == p_br_call);
    assign s3_ras_wr_fire           = s3_ras_wr_en_q && !i_redirect_valid &&
                                      !(i_upd_valid && i_upd_mispred) && !i_align_redir_valid;

    // IF1 L0 CALL write (raw without s2_ovr_int for data muxing; gated by !s2_ovr_int on WE)
    logic ras_l0_wr_raw;
    logic ras_l0_defer_s3;
    assign ras_l0_wr_raw   = !i_flush && !i_redirect_valid && !(i_upd_valid && i_upd_mispred) && !i_align_redir_valid &&
                             i_req_valid && l0_taken && (l0_sel_typ == p_br_call);
    assign ras_l0_wr_en    = ras_l0_wr_raw && !s2_ovr_int;
    // If S3 override CALL and IF1 L0 CALL coincide, S3 commits to ras_q now and L0 defers
    // into s3_ras_wr_q (visible immediately next cycle via the S3 bypass) — zero 2nd write port!
    assign ras_l0_defer_s3 = s3_ras_wr_fire && ras_l0_wr_en;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s3_ras_wr_en_q     <= 1'b0;
            s3_ras_wr_en_rep_q <= '0;
        end
        else begin
            s3_ras_wr_en_q     <= ras_s2_wr_en || ras_l0_defer_s3;
            s3_ras_wr_en_rep_q <= {p_xlen_slices{ras_s2_wr_en || ras_l0_defer_s3}};
        end
    end

    always_ff @(posedge clk) begin
        s3_ras_wr_idx_q        <= s3_ras_wr_en_rep_q[0] ? ras_tos_plus1    : s2_ras_tos_plus1;
        s3_ras_wr_data_q[14:0] <= s3_ras_wr_en_rep_q[0] ? l0_link_pc[14:0] : s2_link_pc[14:0];
        for (int s = 1; s < p_xlen_slices; s = s + 1) begin
            s3_ras_wr_data_q[s*16-1 +: 16] <= s3_ras_wr_en_rep_q[s] ? l0_link_pc[s*16-1 +: 16] : s2_link_pc[s*16-1 +: 16];
        end
    end

    // Single-port RAS write muxing: default data is l0_link_pc so s2_ovr_int NEVER drives 63-bit muxes!
    logic                   ras_wp0_en;
    logic [p_ras_ptr_w-1:0] ras_wp0_idx;
    logic [p_tgt_w-1:0]     ras_wp0_data;

    assign ras_wp0_en = ras_upd_wr_en || ras_align_wr_en || s3_ras_wr_fire || ras_l0_wr_en;

    always_comb begin
        ras_wp0_idx = ras_tos_plus1;
        if (ras_upd_wr_en)        ras_wp0_idx = upd_ras_wr_idx;
        else if (ras_align_wr_en) ras_wp0_idx = align_ras_plus1;
        else if (s3_ras_wr_fire)  ras_wp0_idx = s3_ras_wr_idx_q;
    end

    // 4-way sliced 63-bit RAS write data mux (sl_aln/sl_s3 independent of i_upd_mispred)
    logic ras_upd_sel_raw, ras_align_sel_raw;
    assign ras_upd_sel_raw   = i_upd_valid && i_upd_mispred && i_upd_is_call;
    assign ras_align_sel_raw = i_align_redir_valid && i_align_redir_is_call;
    generate
        for (genvar s = 0; s < p_xlen_slices; s = s + 1) begin : g_ras_wp_slice
            logic sl_upd, sl_aln, sl_s3;
            assign sl_upd = ras_upd_sel_raw;
            assign sl_aln = ras_align_sel_raw;
            assign sl_s3  = s3_ras_wr_en_rep_q[s];

            if (s == 0) begin : g_rwp0
                assign ras_wp0_data[14:0] =
                    sl_upd ? upd_link_pc[14:0] :
                    sl_aln ? i_align_redir_link_pc[15:1] :
                    sl_s3  ? s3_ras_wr_data_q[14:0] :
                             l0_link_pc[14:0];
            end
            else begin : g_rwpn
                localparam int lo_r = s * 16 - 1;
                assign ras_wp0_data[lo_r +: 16] =
                    sl_upd ? upd_link_pc[lo_r +: 16] :
                    sl_aln ? i_align_redir_link_pc[lo_r + 1 +: 16] :
                    sl_s3  ? s3_ras_wr_data_q[lo_r +: 16] :
                             l0_link_pc[lo_r +: 16];
            end
        end
    endgenerate

    // Recovered GHR / RAS TOS on EX1 mispredict (shared by IF1/IF2 and sequential restore)
    always_comb begin
        rec_ghr     = ghr_q;
        rec_ras_tos = ras_tos_q;
        if (i_upd_valid && i_upd_mispred) begin
            if (upd_same_blk_prev_nt && i_upd_is_cond) begin
                rec_ghr = {i_upd_ghr[P_GHR_BITS-3:0], 1'b0, i_upd_taken};
            end
            else if (upd_same_blk_prev_nt) begin
                rec_ghr = {i_upd_ghr[P_GHR_BITS-2:0], 1'b0};
            end
            else if (i_upd_is_cond) begin
                rec_ghr = {i_upd_ghr[P_GHR_BITS-2:0], i_upd_taken};
            end
            else begin
                rec_ghr = i_upd_ghr;
            end

            if (i_upd_is_call && i_upd_is_ret) rec_ras_tos = i_upd_ras_tos;
            else if (i_upd_is_call)            rec_ras_tos = upd_ras_plus1;
            else if (i_upd_is_ret)             rec_ras_tos = upd_ras_minus1;
            else                               rec_ras_tos = i_upd_ras_tos;
        end
    end

    // ------------------------------------------------------------------------
    // Sequential State (Resettable control & small arrays)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ghr_q               <= '0;
            prev_upd_nt_valid_q <= 1'b0;
            prev_upd_nt_blk_q   <= '0;
            prev_upd_nt_off_q   <= '0;
            ras_tos_q           <= '0;
            lp_valid_q          <= '0;
            lp_restore_q        <= 1'b0;
            l0_v0_q             <= '0;
            l0_v1_q             <= '0;
            l0_plru_q           <= '0;
            for (int lb = 1; lb < p_xlen_slices; lb = lb + 1) begin
                l0_lcy0_bank_q[lb] <= '0;
                l0_lcy1_bank_q[lb] <= '0;
            end
            ibtb_valid_q        <= '0;

            s2_valid_q          <= 1'b0;
            s2_valid_rep_q      <= 4'b0000;
            s2_ibtb_v_q         <= 1'b0;
            lfsr_q              <= 8'hA5;
            use_alt_on_na_q     <= 4'd8;
            u_decay_cnt_q       <= 12'd0;
            u_decay_en_q        <= 1'b0;
            u_decay_idx_q       <= '0;
        end
        else begin
            lfsr_q <= {lfsr_q[6:0], lfsr_q[7] ^ lfsr_q[5] ^ lfsr_q[4] ^ lfsr_q[3]};

            // 1. IF1 -> IF2 valid bit (4x replicated to cap Stage 2 fanout <= 16)
            s2_valid_q     <= !i_flush && i_req_valid && !i_align_redir_valid && !s2_ovr_int;
            s2_valid_rep_q <= {4{!i_flush && i_req_valid && !i_align_redir_valid && !s2_ovr_int}};
            s2_ibtb_v_q    <= !i_flush && ibtb_valid_q[ibtb_req_idx];

            if (i_flush) begin
                ghr_q               <= '0;
                prev_upd_nt_valid_q <= 1'b0;
                ras_tos_q           <= '0;
                lp_valid_q          <= '0;
                lp_restore_q        <= 1'b0;
                l0_v0_q             <= '0;
                l0_v1_q             <= '0;
                ibtb_valid_q        <= '0;
                use_alt_on_na_q     <= 4'd8;
                u_decay_cnt_q       <= 12'd0;
                u_decay_en_q        <= 1'b0;
            end
            else begin
                // 2a. Seznec use_alt_on_na training & periodic u-bit decay counter
                if (i_upd_valid && i_upd_is_cond && upd_prov_weak && (upd_prov_taken != upd_alt_taken)) begin
                    if (upd_alt_taken == i_upd_taken) begin
                        use_alt_on_na_q <= (use_alt_on_na_q == 4'd15) ? 4'd15 : (use_alt_on_na_q + 4'd1);
                    end
                    else begin
                        use_alt_on_na_q <= (use_alt_on_na_q == 4'd0)  ? 4'd0  : (use_alt_on_na_q - 4'd1);
                    end
                end

                u_decay_en_q <= 1'b0;
                if (i_upd_valid && i_upd_is_cond) begin
                    u_decay_cnt_q <= u_decay_cnt_q + 12'd1;
                    if (u_decay_cnt_q[3:0] == 4'hF) begin
                        u_decay_en_q  <= 1'b1;
                        u_decay_idx_q <= u_decay_cnt_q[11:4];
                    end
                end

                // Track preceding correctly-predicted NT conditional branch in same 16B block
                if (i_redirect_valid || (i_upd_valid && (i_upd_mispred || i_upd_taken || !i_upd_is_cond))) begin
                    prev_upd_nt_valid_q <= 1'b0;
                end
                else if (i_upd_valid && i_upd_is_cond && !i_upd_taken) begin
                    prev_upd_nt_valid_q <= 1'b1;
                    prev_upd_nt_blk_q   <= i_upd_pc[25:4];
                    prev_upd_nt_off_q   <= upd_off;
                end

                // 2b. GHR update (2x16-bit sliced for low fanout on s2_ovr)
                // Cleanly handles dual conditional branches in a single 16B fetch block (2-bit shift)
                // and exact 2-bit recovery when the 2nd branch in a block mispredicts.
                for (int h = 0; h < 2; h = h + 1) begin
                    logic [P_GHR_BITS-2:0] ghr_base_h;
                    ghr_base_h = (s2_valid_rep_q[h] && s2_any_cond)
                        ? s2_ghr_post[P_GHR_BITS-2:0]
                        : ghr_q[P_GHR_BITS-2:0];

                    if (i_upd_valid && i_upd_mispred) begin
                        if (upd_same_blk_prev_nt && i_upd_is_cond) begin
                            if (h == 0) ghr_q[15:0]  <= {i_upd_ghr[13:0], 1'b0, i_upd_taken};
                            else        ghr_q[31:16] <= i_upd_ghr[29:14];
                        end
                        else if (upd_same_blk_prev_nt) begin
                            if (h == 0) ghr_q[15:0]  <= {i_upd_ghr[14:0], 1'b0};
                            else        ghr_q[31:16] <= i_upd_ghr[30:15];
                        end
                        else if (i_upd_is_cond) begin
                            if (h == 0) ghr_q[15:0]  <= {i_upd_ghr[14:0], i_upd_taken};
                            else        ghr_q[31:16] <= i_upd_ghr[30:15];
                        end
                        else begin
                            if (h == 0) ghr_q[15:0]  <= i_upd_ghr[15:0];
                            else        ghr_q[31:16] <= i_upd_ghr[31:16];
                        end
                    end
                    else if (i_align_redir_valid) begin
                        if (h == 0) ghr_q[15:0]  <= i_align_redir_ghr[15:0];
                        else        ghr_q[31:16] <= i_align_redir_ghr[31:16];
                    end
                    else if (s2_ovr_ghr[h]) begin
                        if (h == 0) ghr_q[15:0]  <= s2_ghr_post[15:0];
                        else        ghr_q[31:16] <= s2_ghr_post[31:16];
                    end
                    else if (!i_redirect_valid) begin
                        if (i_req_valid && l0_dual_cond) begin
                            if (h == 0) ghr_q[15:0]  <= {ghr_base_h[13:0], 1'b0, l0_dual_t2};
                            else        ghr_q[31:16] <= ghr_base_h[29:14];
                        end
                        else if (i_req_valid && l0_one_cond) begin
                            if (h == 0) ghr_q[15:0]  <= {ghr_base_h[14:0], l0_one_taken};
                            else        ghr_q[31:16] <= ghr_base_h[30:15];
                        end
                        else if (s2_valid_rep_q[h] && s2_any_cond) begin
                            if (h == 0) ghr_q[15:0]  <= s2_ghr_post[15:0];
                            else        ghr_q[31:16] <= s2_ghr_post[31:16];
                        end
                    end
                end

                // 3. RAS TOS update (handles coroutine swap CALL+RET on EX1 mispred)
                if (i_upd_valid && i_upd_mispred) begin
                    if (i_upd_is_call && i_upd_is_ret) ras_tos_q <= i_upd_ras_tos;
                    else if (i_upd_is_call)            ras_tos_q <= upd_ras_plus1;
                    else if (i_upd_is_ret)             ras_tos_q <= upd_ras_minus1;
                    else                               ras_tos_q <= i_upd_ras_tos;
                end
                else if (i_align_redir_valid) begin
                    if (i_align_redir_is_call) ras_tos_q <= align_ras_plus1;
                    else                       ras_tos_q <= i_align_redir_ras_tos;
                end
                else if (s2_ovr_int) begin
                    if (s2_btb_taken && (s2_sel_typ == p_br_call))     ras_tos_q <= s2_ras_tos_plus1;
                    else if (s2_btb_taken && (s2_sel_typ == p_br_ret)) ras_tos_q <= s2_ras_tos_minus1;
                    else                                               ras_tos_q <= s2_ras_tos_pre_q;
                end
                else if (!i_redirect_valid && i_req_valid && l0_taken) begin
                    if (l0_sel_typ == p_br_call)     ras_tos_q <= ras_tos_plus1;
                    else if (l0_sel_typ == p_br_ret) ras_tos_q <= ras_tos_minus1;
                end

                // 3b. Loop Predictor valid bit & 1-cycle deferred spec-restore flag
                // (s2_valid_q is guaranteed 0 on the cycle after redirect/mispred)
                lp_restore_q <= lp_spec_restore;
                if (upd_lp_alloc_en) begin
                    lp_valid_q[upd_lp_idx] <= 1'b1;
                end

                // 4. L0 Micro-BTB valid & PLRU update (explicit per-set decode from registered WE)
                for (int i = 0; i < p_l0_sets; i = i + 1) begin
                    if (l0_we1_q && (l0_wr_set_q == p_l0_idx_w'(i))) begin
                        l0_v1_q[i]   <= 1'b1;
                        l0_plru_q[i] <= 1'b0;
                        for (int lb = 1; lb < p_xlen_slices; lb = lb + 1) begin
                            l0_lcy1_bank_q[lb][i] <= l0_wr_entry_q[1];
                        end
                    end
                    else if (l0_we0_q && (l0_wr_set_q == p_l0_idx_w'(i))) begin
                        l0_v0_q[i]   <= 1'b1;
                        l0_plru_q[i] <= 1'b1;
                        for (int lb = 1; lb < p_xlen_slices; lb = lb + 1) begin
                            l0_lcy0_bank_q[lb][i] <= l0_wr_entry_q[1];
                        end
                    end
                end

                // 5. 16-entry IBTB valid bit update
                for (int i = 0; i < p_ibtb_entries; i = i + 1) begin
                    if (upd_ibtb_en_q && (upd_ibtb_idx_q == p_ibtb_idx_w'(i))) begin
                        ibtb_valid_q[i] <= 1'b1;
                    end
                end


            end
        end
    end

    // Unconditional IF1 -> IF2 datapath snapshot (gated by s2_valid_q downstream)
    always_ff @(posedge clk) begin
        s2_pc_q           <= i_pc;
        s2_blk_hi_plus1_q <= req_blk_hi_plus1;
        s2_l0_off_q       <= l0_sel_off;
        s2_l0_take_q      <= i_redirect_valid ? 1'b0 : (l0_taken && ((l0_sel_off != 3'd7) || l0_sel_rvc));
        s2_l0_straddle_q  <= i_redirect_valid ? 1'b0 : (l0_taken && (l0_sel_off == 3'd7) && (!l0_sel_rvc));
        s2_l0_target_q    <= o_pred_target;
        s2_ghr_pre_q      <= rec_ghr;
        s2_ras_tos_pre_q  <= rec_ras_tos;

        s2_t1_tag_q       <= t1_req_tag;
        s2_t2_tag_q       <= t2_req_tag;
        s2_t3_tag_q       <= t3_req_tag;

        // Loop Predictor state updates (16-entry DM EX1 architectural + IF2 speculative; explicit FF array)
        for (int e = 0; e < p_lp_entries; e = e + 1) begin
            if (upd_lp_wr_any && (upd_lp_idx == p_lp_idx_w'(e))) begin
                lp_arch_cnt_q[e] <= upd_lp_w_arch;
                lp_trip_cnt_q[e] <= upd_lp_w_trip;
                lp_conf_q[e]     <= upd_lp_w_conf;
                lp_dir_q[e]      <= upd_lp_w_dir;
            end
            else if (upd_lp_age_en && (upd_lp_idx == p_lp_idx_w'(e))) begin
                lp_conf_q[e]     <= upd_lp_cur_conf - 2'd1;
            end

            if (upd_lp_alloc_en && (upd_lp_idx == p_lp_idx_w'(e))) begin
                lp_tag_q[e] <= upd_lp_tag;
            end

            // Speculative iteration count:
            //   - On cycle after redirect/mispred (lp_restore_q==1, s2_valid_q==0), pure FF-to-FF
            //     copy from lp_arch_cnt_q[e] (which already reflects the mispredicting branch).
            //   - Otherwise step on IF2 executed conditional hit (both ways supported in 16B block).
            if (lp_s2_upd_w[0] && (s2_lp_idx_w0 == p_lp_idx_w'(e))) begin
                lp_spec_cnt_q[e] <= (s2_way_cond_taken[0] == lp_dir_q[e])
                    ? ((&lp_cur_cnt[e]) ? p_lp_max_cnt : lp_e_spec_plus1[e])
                    : '0;
            end
            else if (lp_s2_upd_w[1] && (s2_lp_idx_w1 == p_lp_idx_w'(e))) begin
                lp_spec_cnt_q[e] <= (s2_way_cond_taken[1] == lp_dir_q[e])
                    ? ((&lp_cur_cnt[e]) ? p_lp_max_cnt : lp_e_spec_plus1[e])
                    : '0;
            end
            else if (lp_restore_q) begin
                lp_spec_cnt_q[e] <= lp_arch_cnt_q[e];
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        for (int i = 0; i < P_RAS_ENTRIES; i = i + 1) ras_q[i] = '0;
        for (int i = 0; i < p_lp_entries; i = i + 1) begin
            lp_tag_q[i]      = '0;
            lp_trip_cnt_q[i] = '0;
            lp_arch_cnt_q[i] = '0;
            lp_spec_cnt_q[i] = '0;
            lp_conf_q[i]     = '0;
        end
        lp_dir_q = '0;
        for (int i = 0; i < p_ibtb_entries; i = i + 1) ibtb_ram[i] = '0;
        for (int i = 0; i < p_l1_sets; i = i + 1) begin
            l1_ram_w0[i] = '0;
            l1_ram_w1[i] = '0;
            l1_dir_w0[i] = '0;
            l1_dir_w1[i] = '0;
        end
        for (int i = 0; i < p_t0_depth; i = i + 1) begin
            t0_ram_b0[i] = 2'b01;
            t0_ram_b1[i] = 2'b01;
        end
        for (int i = 0; i < p_tx_depth; i = i + 1) begin
            t1_ram_b0[i] = '0;
            t1_ram_b1[i] = '0;
            t2_ram_b0[i] = '0;
            t2_ram_b1[i] = '0;
            t3_ram_b0[i] = '0;
            t3_ram_b1[i] = '0;
            t1_u_b0[i]   = 1'b0;
            t1_u_b1[i]   = 1'b0;
            t2_u_b0[i]   = 1'b0;
            t2_u_b1[i]   = 1'b0;
            t3_u_b0[i]   = 1'b0;
            t3_u_b1[i]   = 1'b0;
        end
    end
`endif

    // Synchronous RAMs (NO async reset -> clean SRAM inference in Yosys)
    always_ff @(posedge clk) begin
        // IF1 Synchronous SRAM reads (unconditional; gated by s2_valid_q in IF2)
        s2_l1_w0_q <= l1_ram_w0[l1_req_set];
        s2_l1_w1_q <= l1_ram_w1[l1_req_set];

        s2_t0_b0_q <= t0_ram_b0[t0_req_idx];
        s2_t0_b1_q <= t0_ram_b1[t0_req_idx];
        s2_t1_b0_q   <= t1_ram_b0[t1_req_idx];
        s2_t1_b1_q   <= t1_ram_b1[t1_req_idx];
        s2_t2_b0_q   <= t2_ram_b0[t2_req_idx];
        s2_t2_b1_q   <= t2_ram_b1[t2_req_idx];
        s2_t3_b0_q   <= t3_ram_b0[t3_req_idx];
        s2_t3_b1_q   <= t3_ram_b1[t3_req_idx];
        s2_t1_u_b0_q <= t1_u_b0[t1_req_idx];
        s2_t1_u_b1_q <= t1_u_b1[t1_req_idx];
        s2_t2_u_b0_q <= t2_u_b0[t2_req_idx];
        s2_t2_u_b1_q <= t2_u_b1[t2_req_idx];
        s2_t3_u_b0_q <= t3_u_b0[t3_req_idx];
        s2_t3_u_b1_q <= t3_u_b1[t3_req_idx];
        s2_ibtb_entry_q <= ibtb_ram[ibtb_req_idx];

        // EX1 L1 directory read (pipelined 1 cycle to match upd_l1_en_q)
        upd_l1_dir0_q <= l1_dir_w0[upd_l1_set];
        upd_l1_dir1_q <= l1_dir_w1[upd_l1_set];

        // RAS stack single-port write (zero multi-port mux cascade)
        if (ras_wp0_en) ras_q[ras_wp0_idx] <= ras_wp0_data;

        // L0 payload write (direct FF WE)
        if (l0_we0_q) l0_w0_q[l0_wr_set_q] <= l0_wr_entry_q;
        if (l0_we1_q) l0_w1_q[l0_wr_set_q] <= l0_wr_entry_q;

        // 16-entry IBTB SRAM write (1-cycle registered EX1 indirect jump training)
        if (upd_ibtb_en_q) ibtb_ram[upd_ibtb_idx_q] <= upd_ibtb_wdata_q;

        // L1 BTB + Directory SRAM write (2-cycle registered EX1, exact way match, direct FF WE)
        if (upd_l1_we0_q) begin
            l1_ram_w0[upd_l1_set_q2] <= upd_l1_entry_q2;
            l1_dir_w0[upd_l1_set_q2] <= upd_l1_dir_wdata_q2;
        end
        if (upd_l1_we1_q) begin
            l1_ram_w1[upd_l1_set_q2] <= upd_l1_entry_q2;
            l1_dir_w1[upd_l1_set_q2] <= upd_l1_dir_wdata_q2;
        end

        // 2-Bank TAGE SRAM writes (registered EX1 conditional)
        if (upd_t0_en_q && !upd_bank_q) t0_ram_b0[upd_t0_idx_q] <= upd_t0_wdata_q;
        if (upd_t0_en_q &&  upd_bank_q) t0_ram_b1[upd_t0_idx_q] <= upd_t0_wdata_q;

        if (!upd_bank_q) begin
            if (upd_t1_en_q)            t1_ram_b0[upd_t1_idx_q] <= upd_t1_wdata_q;
            else if (upd_t1_alloc_en_q) t1_ram_b0[upd_t1_idx_q] <= upd_t1_alloc_wdata_q;

            if (upd_t2_en_q)            t2_ram_b0[upd_t2_idx_q] <= upd_t2_wdata_q;
            else if (upd_t2_alloc_en_q) t2_ram_b0[upd_t2_idx_q] <= upd_t2_alloc_wdata_q;

            if (upd_t3_en_q)            t3_ram_b0[upd_t3_idx_q] <= upd_t3_wdata_q;
            else if (upd_t3_alloc_en_q) t3_ram_b0[upd_t3_idx_q] <= upd_t3_alloc_wdata_q;
        end
        else begin
            if (upd_t1_en_q)            t1_ram_b1[upd_t1_idx_q] <= upd_t1_wdata_q;
            else if (upd_t1_alloc_en_q) t1_ram_b1[upd_t1_idx_q] <= upd_t1_alloc_wdata_q;

            if (upd_t2_en_q)            t2_ram_b1[upd_t2_idx_q] <= upd_t2_wdata_q;
            else if (upd_t2_alloc_en_q) t2_ram_b1[upd_t2_idx_q] <= upd_t2_alloc_wdata_q;

            if (upd_t3_en_q)            t3_ram_b1[upd_t3_idx_q] <= upd_t3_wdata_q;
            else if (upd_t3_alloc_en_q) t3_ram_b1[upd_t3_idx_q] <= upd_t3_alloc_wdata_q;
        end

        // Separate 1-bit u SRAM writes (normal update / alloc / periodic decay)
        if (t1_u_b0_we) t1_u_b0[t1_u_b0_widx] <= t1_u_b0_wdata;
        if (t1_u_b1_we) t1_u_b1[t1_u_b1_widx] <= t1_u_b1_wdata;
        if (t2_u_b0_we) t2_u_b0[t2_u_b0_widx] <= t2_u_b0_wdata;
        if (t2_u_b1_we) t2_u_b1[t2_u_b1_widx] <= t2_u_b1_wdata;
        if (t3_u_b0_we) t3_u_b0[t3_u_b0_widx] <= t3_u_b0_wdata;
        if (t3_u_b1_we) t3_u_b1[t3_u_b1_widx] <= t3_u_b1_wdata;
    end

    // ------------------------------------------------------------------------
    // Tie off unused upper PC & carry bits (placed after all declarations)
    // ------------------------------------------------------------------------
    logic unused_pc_bits;
    assign unused_pc_bits = p_unused_compat ^
                            i_pc[0] ^ i_upd_pc[0] ^ i_upd_target[0] ^
                            i_align_redir_link_pc[0] ^
                            (^i_pc[P_XLEN-1:26]) ^
                            (^i_upd_pc[P_XLEN-1:26]) ^
                            s2_pc_q[0] ^ unused_lp_arch_co ^
                            (^unused_lp_spec_co);

endmodule

`default_nettype wire
