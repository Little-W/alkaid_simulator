`default_nettype none

// ============================================================================
// Module: p8_icq_issue
// Description: Ultra-Compact Direct-Lane 32-Row Banked-RAM + FF-Cached
//              Active Window Metadata + Parallel Per-FU Priority Picker
//              Issue / Control Queue (ICQ) for the 2-wide or 3-wide
//              superscalar P8 pipeline (pure RTL, 0 synthesis pragmas).
//              - Direct-Lane 32-row Banked RAM32M for uop payload and FIFO
//                refill metadata (ZERO meta_mem_a/b/c and ZERO tags_mem!).
//              - Active Window FFs cache 7-bit RAM pointer + 3/4-bit class +
//                rs1/rs2 tags + rs1/rs2 ready + rs1/rs2 from-ROB flags so
//                wakeup, class decode, and issued tag/from-ROB outputs avoid
//                all RAM32M read latency and tag_epoch 32:1 muxes.
//              - Parallel per-FU priority pickers (ALU0/ALU1, AGU, BRU,
//                MULDIV, LATE) + shallow prefix-popcount issue-width cap
//                replace the serial 8-slot ripple chain and eliminate the
//                post-slot ALU lane-swap dependency cone.
// ============================================================================
module p8_icq_issue #(
    parameter int P_XLEN            = p8_pkg::p_xlen,
    parameter int P_ISSUE_W         = 2,
    parameter int P_NUM_ALU         = p8_pkg::p_num_alu_def,
    parameter int P_NUM_AGU         = 1,
    parameter int P_ICQ_DEPTH       = p8_pkg::p_icq_depth,
    parameter int P_ROB_DEPTH       = p8_pkg::p_rob_depth,
    parameter int P_TAG_W           = p8_pkg::p_tag_w,
    parameter int P_UOP_W           = p8_pkg::p_uop_w,
    parameter int P_NUM_WAKEUP      = 3,
    parameter bit P_ENABLE_LATE_ALU = 1'b0,
    parameter bit P_INORDER_2W          = 1'b0,
    parameter bit P_ALU1_HAS_SHIFTER    = 1'b1,
    parameter bit P_ALU1_HAS_LEFT_SHIFT = 1'b0,
    parameter int P_CNT_W               = $clog2(P_ICQ_DEPTH + 1)
) (
    input  wire logic                              clk,
    input  wire logic                              rst_n,
    input  wire logic                              i_flush,
    input  wire logic                              i_backend_empty,

    // Enqueue interface (tag-only: no operand data stored in ICQ)
    input  wire logic [P_ISSUE_W-1:0]              i_enq_valid,
    input  wire logic [P_ISSUE_W*P_UOP_W-1:0]      i_enq_uop,
    input  wire logic [P_ISSUE_W*P_TAG_W-1:0]      i_enq_tag,
    input  wire logic [P_ISSUE_W-1:0]              i_enq_rs1_rdy,
    input  wire logic [P_ISSUE_W-1:0]              i_enq_rs1_from_rob,
    input  wire logic [P_ISSUE_W*P_TAG_W-1:0]      i_enq_rs1_tag,
    input  wire logic [P_ISSUE_W-1:0]              i_enq_rs2_rdy,
    input  wire logic [P_ISSUE_W-1:0]              i_enq_rs2_from_rob,
    input  wire logic [P_ISSUE_W*P_TAG_W-1:0]      i_enq_rs2_tag,
    output logic [P_ISSUE_W-1:0]                   o_enq_ready,
    output logic [P_CNT_W-1:0]                     o_free_slots,
    output logic [P_CNT_W-1:0]                     o_count,
    output logic                                   o_empty,
    output logic                                   o_full,

    // Wakeup tags only (no data broadcast into ICQ)
    input  wire logic [P_NUM_WAKEUP-1:0]           i_wk_valid,
    input  wire logic [P_NUM_WAKEUP*P_TAG_W-1:0]   i_wk_tag,

    // Producer retire notification (2 active when P_ISSUE_W==2, 3 when P_ISSUE_W>=3)
    input  wire logic [2:0]                        i_ret_valid,
    input  wire logic [3*P_TAG_W-1:0]              i_ret_tag,

    // Execution port ready flags
    input  wire logic [P_NUM_ALU-1:0]              i_alu_ready,
    input  wire logic                              i_bru_ready,
    input  wire logic [P_NUM_AGU-1:0]              i_agu_ready,
    input  wire logic                              i_sbuf_ready,
    input  wire logic                              i_muldiv_ready,
    input  wire logic                              i_csrsys_ready,

    // Issued uop outputs + producer tags for post-issue RF/ROB operand read
    output logic [P_ISSUE_W-1:0]                   o_iss_valid,
    output logic [1:0]                             o_iss_count,
    output logic [P_ISSUE_W*P_UOP_W-1:0]           o_iss_uop,
    output logic [P_ISSUE_W*P_TAG_W-1:0]           o_iss_tag,
    output logic [P_TAG_W-1:0]                     o_head_tag,
    output logic [P_ISSUE_W*P_TAG_W-1:0]           o_iss_rs1_tag,
    output logic [P_ISSUE_W*P_TAG_W-1:0]           o_iss_rs2_tag,
    output logic [P_ISSUE_W-1:0]                   o_iss_rs1_from_rob,
    output logic [P_ISSUE_W-1:0]                   o_iss_rs2_from_rob,

    // Execution port routing outputs
    output logic [P_NUM_ALU-1:0]                   o_alu_valid,
    output logic [P_NUM_ALU*2-1:0]                 o_alu_slot,
    output logic                                   o_bru_valid,
    output logic [1:0]                             o_bru_slot,
    output logic [P_NUM_AGU-1:0]                   o_agu_valid,
    output logic [P_NUM_AGU*2-1:0]                 o_agu_slot,
    output logic                                   o_muldiv_valid,
    output logic [1:0]                             o_muldiv_slot,
    output logic                                   o_csrsys_valid,

    // Early-wakeup & Late-ALU/Late-BRU speculative issue interface
    input  wire logic                              i_early_wk0_valid,
    input  wire logic [P_TAG_W-1:0]                i_early_wk0_tag,
    input  wire logic                              i_early_wk1_valid,
    input  wire logic [P_TAG_W-1:0]                i_early_wk1_tag,
    input  wire logic                              i_late_alu_ready,
    input  wire logic                              i_late_bru_ready,
    output logic                                   o_late_valid,
    output logic [1:0]                             o_late_slot,
    output logic                                   o_late_use_ld0_a,
    output logic                                   o_late_use_ld0_b,
    output logic                                   o_late_use_ld1_a,
    output logic                                   o_late_use_ld1_b,

    // Early-EX1 wakeup (back-to-back ALU forwarding)
    input  wire logic                              i_ex1_wk0_valid,
    input  wire logic [P_TAG_W-1:0]                i_ex1_wk0_tag,
    input  wire logic                              i_ex1_wk1_valid,
    input  wire logic [P_TAG_W-1:0]                i_ex1_wk1_tag,
    input  wire logic                              i_ex1_wk2_valid,
    input  wire logic [P_TAG_W-1:0]                i_ex1_wk2_tag,
    output logic [P_ISSUE_W*3-1:0]                 o_iss_rs1_ex1_byp,
    output logic [P_ISSUE_W*3-1:0]                 o_iss_rs2_ex1_byp,

    // Partial rollback interface
    input  wire logic                              i_kill_valid,
    input  wire logic [P_ROB_DEPTH-1:0]            i_kill_tag_mask
);

    localparam bit p_has_w3     = (P_ISSUE_W >= 3);
    localparam bit p_inorder_2w = (!p_has_w3) && P_INORDER_2W;
    localparam int p_win_w      = p_has_w3 ? 8 : 4;
    localparam int p_ex1_win_w  = p_win_w;
    localparam int p_late_win_w = 1;
    localparam int p_ex1_wk2_w  = (p_win_w < 2) ? p_win_w : 2;
    localparam int p_win_idx_w  = $clog2(p_win_w);
    localparam int p_win_cnt_w  = $clog2(p_win_w + 1);
    localparam int p_num_banks  = p_has_w3 ? 3 : 2;
    localparam int p_bank_depth = (P_ROB_DEPTH > 32) ? P_ROB_DEPTH : 32;
    localparam int p_row_w      = $clog2(p_bank_depth);
    localparam int p_fbank_d       = (P_ICQ_DEPTH + p_num_banks - 1) / p_num_banks;
    localparam int p_frow_w        = (p_fbank_d > 1) ? $clog2(p_fbank_d) : 1;
    localparam bit p_pack_uop      = (P_UOP_W == p8_pkg::p_uop_w);
    localparam bit p_compact_strip = (!p_pack_uop) && (P_UOP_W > 41);
    localparam bit p_alu1_asym     = (P_NUM_ALU >= 2) && ((!P_ALU1_HAS_SHIFTER) || (!P_ALU1_HAS_LEFT_SHIFT));

    // Compact packed uop stored in Distributed RAM (191b for RV64)
    typedef struct packed {
        logic [p8_pkg::p_xlen-2:0] pc_hi;
        logic [62:0]               overlay63;
        logic                      is_rvc;
        p8_pkg::fu_type_t          fu;
        logic                      is_word_op;
        logic                      is_store;
        logic                      is_amo;
        logic                      is_serial;
        logic [4:0]                rs1;
        logic [4:0]                rs2;
        logic [4:0]                rd;
        logic                      rs1_re;
        logic                      rs2_re;
        logic                      rd_we;
        logic                      use_imm;
        logic [31:0]               imm32;
        logic                      exc_valid;
    } icq_uop_t;

    localparam int p_cls_w = P_ENABLE_LATE_ALU ? 4 : 3;

    // Compact FIFO-pop metadata stored in Distributed RAM (19b when P_TAG_W=5, LATE_ALU=0)
    typedef struct packed {
        logic [p_cls_w-1:0] cls;
        logic [P_TAG_W-1:0] rs1_tag;
        logic [P_TAG_W-1:0] rs2_tag;
        logic               rs1_epoch;
        logic               rs2_epoch;
        logic               rs1_init_rdy;
        logic               rs2_init_rdy;
        logic               r1_init_rob;
        logic               r2_init_rob;
    } fpop_meta_t;

    // 7-bit Active Window pointer into Direct-Lane 32-row Banked RAM
    typedef struct packed {
        logic [p_row_w-1:0] row;
        logic [1:0]         bank;
    } rb_ptr_t;

    // 5-bit FIFO circular pointer (row + bank into pointer FIFO)
    typedef struct packed {
        logic [p_frow_w-1:0] row;
        logic [1:0]          bank;
    } frb_ptr_t;

    localparam int p_ram_uop_w = p_pack_uop ? $bits(icq_uop_t) : (p_compact_strip ? (P_UOP_W - 9) : P_UOP_W);
    localparam int p_fmeta_w   = $bits(fpop_meta_t);
    localparam int p_ptr_w     = $bits(rb_ptr_t);

    localparam logic [P_CNT_W-1:0]     p_depth_cnt = P_CNT_W'(P_ICQ_DEPTH);
    localparam logic [P_CNT_W-1:0]     p_cnt_zero  = '0;
    localparam logic [p_win_cnt_w-1:0] p_win_zero  = '0;

    function automatic icq_uop_t f_pack_uop(input p8_pkg::dec_uop_t u);
        icq_uop_t    c;
        logic        is_bru_pack;
        logic [62:0] non_bru_ovl;
        logic [62:0] bru_ovl;
        logic        unused_pack_bits;
        begin
            unused_pack_bits = u.valid ^ u.pc[0] ^ u.pred_target[0] ^ (^u.imm);
            is_bru_pack      = (!u.exc_valid) && (u.fu == p8_pkg::FU_BRU);
            non_bru_ovl      = {u.raw_inst, u.csr_addr, u.alu_op, u.sys_op, u.exc_cause,
                                u.csr_op, u.mem_size, u.csr_use_imm, u.mem_unsigned, u.is_load};
            bru_ovl          = 63'(u.pred_target[p8_pkg::p_xlen-1:1]);
            c.pc_hi          = u.pc[p8_pkg::p_xlen-1:1];
            c.overlay63      = is_bru_pack ? bru_ovl : non_bru_ovl;
            c.is_rvc         = u.is_rvc;
            c.fu             = u.fu;
            c.is_store       = is_bru_pack ? u.bru_op[3]  : u.is_store;
            c.is_amo         = is_bru_pack ? u.bru_op[2]  : u.is_amo;
            c.is_word_op     = is_bru_pack ? u.bru_op[1]  : u.is_word_op;
            c.use_imm        = is_bru_pack ? u.bru_op[0]  : u.use_imm;
            c.is_serial      = is_bru_pack ? u.pred_taken : u.is_serial;
            c.rs1            = u.rs1;
            c.rs2            = u.rs2;
            c.rd             = u.rd;
            c.rs1_re         = u.rs1_re;
            c.rs2_re         = u.rs2_re;
            c.rd_we          = u.rd_we;
            c.imm32          = u.imm[31:0];
            c.exc_valid      = u.exc_valid;
            f_pack_uop       = c;
        end
    endfunction

    function automatic p8_pkg::dec_uop_t f_unpack_uop(input icq_uop_t c);
        p8_pkg::dec_uop_t u;
        begin
            u.valid        = 1'b1;
            u.pc           = {c.pc_hi, 1'b0};
            u.raw_inst     = c.overlay63[62:31];
            u.is_rvc       = c.is_rvc;
            u.fu           = c.fu;
            u.alu_op       = p8_pkg::alu_op_t'(c.overlay63[18:15]);
            u.bru_op       = p8_pkg::bru_op_t'({c.is_store, c.is_amo, c.is_word_op, c.use_imm});
            u.is_word_op   = c.is_word_op;
            u.is_load      = c.overlay63[0];
            u.is_store     = c.is_store;
            u.is_amo       = c.is_amo;
            u.mem_unsigned = c.overlay63[1];
            u.mem_size     = p8_pkg::mem_size_t'(c.overlay63[5:3]);
            u.csr_op       = c.overlay63[7:6];
            u.csr_addr     = c.overlay63[30:19];
            u.csr_use_imm  = c.overlay63[2];
            u.sys_op       = p8_pkg::sys_op_t'(c.overlay63[14:12]);
            u.is_serial    = c.is_serial;
            u.rs1          = c.rs1;
            u.rs2          = c.rs2;
            u.rd           = c.rd;
            u.rs1_re       = c.rs1_re;
            u.rs2_re       = c.rs2_re;
            u.rd_we        = c.rd_we;
            u.use_imm      = c.use_imm;
            u.imm          = p8_pkg::p_xlen'($signed(c.imm32));
            u.pred_taken   = c.is_serial;
            u.pred_target  = {c.overlay63[p8_pkg::p_xlen-2:0], 1'b0};
            u.exc_valid    = c.exc_valid;
            u.exc_cause    = c.overlay63[11:8];
            f_unpack_uop   = u;
        end
    endfunction

    // Fast FIFO (row, bank) + small increment (0..3)
    function automatic frb_ptr_t f_frb_add3(
        input frb_ptr_t   p,
        input logic [1:0] inc
    );
        frb_ptr_t   r;
        logic [2:0] bsum;
        begin
            if (p_has_w3) begin
                bsum = {1'b0, p.bank} + {1'b0, inc};
                if (bsum >= 3'd3) begin
                    r.bank = bsum[1:0] - 2'd3;
                    r.row  = (p.row == p_frow_w'(p_fbank_d - 1)) ? '0 : (p.row + p_frow_w'(1));
                end
                else begin
                    r.bank = bsum[1:0];
                    r.row  = p.row;
                end
            end
            else begin
                bsum = {2'b00, p.bank[0]} + {1'b0, inc};
                r.bank = {1'b0, bsum[0]};
                if (bsum[1]) begin
                    r.row = (p.row == p_frow_w'(p_fbank_d - 1)) ? '0 : (p.row + p_frow_w'(1));
                end
                else begin
                    r.row = p.row;
                end
            end
            f_frb_add3 = r;
        end
    endfunction

    // Shallow fixed-priority first-one selector (lowest index wins)
    function automatic logic [p_win_w-1:0] f_first_oh(input logic [p_win_w-1:0] m);
        logic [p_win_w-1:0] oh;
        logic               seen;
        begin
            oh   = {p_win_w{1'b0}};
            seen = 1'b0;
            for (int i = 0; i < p_win_w; i = i + 1) begin
                oh[i] = m[i] && (!seen);
                seen  = seen || m[i];
            end
            f_first_oh = oh;
        end
    endfunction

    // Shallow fixed-priority second-one selector (exact popcount(m[i-1:0]) == 1)
    function automatic logic [p_win_w-1:0] f_second_oh(input logic [p_win_w-1:0] m);
        logic [p_win_w-1:0] oh;
        logic               seen1;
        logic               seen2;
        begin
            oh    = {p_win_w{1'b0}};
            seen1 = 1'b0;
            seen2 = 1'b0;
            for (int i = 0; i < p_win_w; i = i + 1) begin
                oh[i] = m[i] && seen1 && (!seen2);
                seen2 = seen2 || (seen1 && m[i]);
                seen1 = seen1 || m[i];
            end
            f_second_oh = oh;
        end
    endfunction

    // One-hot to binary slot index encoder
    function automatic logic [p_win_idx_w-1:0] f_oh_to_idx(input logic [p_win_w-1:0] oh);
        logic [p_win_idx_w-1:0] idx;
        begin
            idx = '0;
            for (int i = 0; i < p_win_w; i = i + 1) begin
                if (oh[i]) begin
                    idx = idx | p_win_idx_w'(i);
                end
            end
            f_oh_to_idx = idx;
        end
    endfunction

    // ------------------------------------------------------------------------
    // Minimal FF State (Active Window caches ptr, class, tags, rdy, from_rob)
    // ------------------------------------------------------------------------
    frb_ptr_t               ftail_q;
    frb_ptr_t               fhead_q;
    logic [P_CNT_W-1:0]     fifo_cnt_q;
    logic [P_CNT_W-1:0]     live_cnt_q;
    logic [P_CNT_W-1:0]     occ_q;
    logic [2:0]             enq_room_q;

    logic [p_win_w-1:0]     win_valid_q;
    logic [p_win_w-1:0]     win_r1_rdy_q;
    logic [p_win_w-1:0]     win_r2_rdy_q;
    logic [p_win_w-1:0]     win_r1_rob_q;
    logic [p_win_w-1:0]     win_r2_rob_q;
    logic [p_win_cnt_w-1:0] win_cnt_q;
    rb_ptr_t                win_ptr_q     [0:p_win_w-1];
    logic [p_cls_w-1:0]     win_cls_q     [0:p_win_w-1];
    logic [P_TAG_W-1:0]     win_rs1_tag_q [0:p_win_w-1];
    logic [P_TAG_W-1:0]     win_rs2_tag_q [0:p_win_w-1];

    // Retire-epoch toggles on producer retire (ret_mask); handles zmv_elim & wrap!
    logic [P_ROB_DEPTH-1:0] tag_epoch_q;
    logic [P_ROB_DEPTH-1:0] tag_rdy_q;

    assign o_free_slots = p_depth_cnt - live_cnt_q;
    assign o_count      = occ_q;
    assign o_empty      = (live_cnt_q == p_cnt_zero);
    assign o_full       = (live_cnt_q == p_depth_cnt);
    assign o_enq_ready  = enq_room_q[P_ISSUE_W-1:0];

    // ------------------------------------------------------------------------
    // Enqueue Unpack, Compact Packing & Classification
    // ------------------------------------------------------------------------
    logic [P_UOP_W-1:0]     enq_uop_vec [0:P_ISSUE_W-1];
    logic [p_ram_uop_w-1:0] enq_uop_ram [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]     enq_tag     [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]     enq_rs1_tag [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]     enq_rs2_tag [0:P_ISSUE_W-1];
    logic [P_ISSUE_W-1:0]   enq_rs1_unused;
    logic [P_ISSUE_W-1:0]   enq_rs2_unused;
    logic [P_ISSUE_W-1:0]   enq_is_serial;
    logic [P_ISSUE_W-1:0]   enq_is_bru;
    logic [P_ISSUE_W-1:0]   enq_is_alu;
    logic [P_ISSUE_W-1:0]   enq_is_agu;
    logic [P_ISSUE_W-1:0]   enq_is_load;
    logic [P_ISSUE_W-1:0]   enq_is_store;
    logic [P_ISSUE_W-1:0]   enq_is_amo;
    logic [P_ISSUE_W-1:0]   enq_is_muldiv;
    logic [P_ISSUE_W-1:0]   enq_is_late_ok;
    logic [P_ISSUE_W-1:0]   enq_is_alu0_only;
    logic [p_cls_w-1:0]     enq_uop_cls [0:P_ISSUE_W-1];

    genvar g_k;
    genvar g_b;
    genvar g_i;

    generate
        for (g_k = 0; g_k < P_ISSUE_W; g_k = g_k + 1) begin : g_enq_unpack
            assign enq_uop_vec[g_k] = i_enq_uop[g_k*P_UOP_W +: P_UOP_W];
            assign enq_tag[g_k]     = i_enq_tag[g_k*P_TAG_W +: P_TAG_W];
            assign enq_rs1_tag[g_k] = i_enq_rs1_tag[g_k*P_TAG_W +: P_TAG_W];
            assign enq_rs2_tag[g_k] = i_enq_rs2_tag[g_k*P_TAG_W +: P_TAG_W];

            if (p_pack_uop) begin : g_full_uop
                p8_pkg::dec_uop_t u;
                logic             st_raw;
                assign u                   = enq_uop_vec[g_k];
                assign enq_uop_ram[g_k]    = f_pack_uop(u);
                assign st_raw              = u.is_store || u.is_amo;
                assign enq_rs1_unused[g_k] = (!u.rs1_re) || (u.rs1 == 5'd0);
                assign enq_rs2_unused[g_k] = (!u.rs2_re) || (u.rs2 == 5'd0);
                assign enq_is_serial[g_k]  = u.exc_valid || u.is_serial || (u.fu == p8_pkg::FU_CSR) || (u.fu == p8_pkg::FU_SYS);
                assign enq_is_bru[g_k]     = (!enq_is_serial[g_k]) && (u.fu == p8_pkg::FU_BRU);
                assign enq_is_alu[g_k]     = (!enq_is_serial[g_k]) && ((u.fu == p8_pkg::FU_ALU) || (u.fu == p8_pkg::FU_NONE));
                assign enq_is_agu[g_k]     = (!enq_is_serial[g_k]) && (u.fu == p8_pkg::FU_LSU);
                assign enq_is_store[g_k]   = enq_is_agu[g_k] && st_raw;
                assign enq_is_amo[g_k]     = enq_is_agu[g_k] && u.is_amo;
                assign enq_is_load[g_k]    = enq_is_agu[g_k] && (!st_raw);
                assign enq_is_muldiv[g_k]  = (!enq_is_serial[g_k]) && ((u.fu == p8_pkg::FU_MUL) || (u.fu == p8_pkg::FU_DIV));
                assign enq_is_late_ok[g_k] = P_ENABLE_LATE_ALU && (!enq_is_serial[g_k]) && (
                    ((u.fu == p8_pkg::FU_ALU)  && (
                        (u.alu_op == p8_pkg::ALU_ADD)  ||
                        (u.alu_op == p8_pkg::ALU_SUB)  ||
                        (u.alu_op == p8_pkg::ALU_SLT)  ||
                        (u.alu_op == p8_pkg::ALU_SLTU) ||
                        (u.alu_op == p8_pkg::ALU_XOR)  ||
                        (u.alu_op == p8_pkg::ALU_OR)   ||
                        (u.alu_op == p8_pkg::ALU_AND)))
                    ||
                    ((u.fu == p8_pkg::FU_BRU) && (
                        (u.bru_op == p8_pkg::BR_BEQ)   ||
                        (u.bru_op == p8_pkg::BR_BNE)   ||
                        (u.bru_op == p8_pkg::BR_BLT)   ||
                        (u.bru_op == p8_pkg::BR_BGE)   ||
                        (u.bru_op == p8_pkg::BR_BLTU)  ||
                        (u.bru_op == p8_pkg::BR_BGEU)))
                );
                if (!P_ALU1_HAS_SHIFTER) begin : g_a0_full_nosh
                    assign enq_is_alu0_only[g_k] = p_alu1_asym && enq_is_alu[g_k] && (
                        (u.alu_op == p8_pkg::ALU_SLL) ||
                        (u.alu_op == p8_pkg::ALU_SRL) ||
                        (u.alu_op == p8_pkg::ALU_SRA));
                end
                else if (!P_ALU1_HAS_LEFT_SHIFT) begin : g_a0_full_nosll
                    assign enq_is_alu0_only[g_k] = p_alu1_asym && enq_is_alu[g_k] && (u.alu_op == p8_pkg::ALU_SLL);
                end
                else begin : g_a0_full_none
                    assign enq_is_alu0_only[g_k] = 1'b0;
                end
                logic unused_u;
                assign unused_u = ^u;
            end
            else begin : g_compact_uop
                if (p_compact_strip) begin : g_strip_uop
                    logic [3:0] enq_op_sub;
                    assign enq_uop_ram[g_k] = {enq_uop_vec[g_k][P_UOP_W-1:11], enq_uop_vec[g_k][1:0]};
                    assign enq_op_sub       = enq_uop_vec[g_k][32:29];
                    if (!P_ALU1_HAS_SHIFTER) begin : g_a0_cmp_nosh
                        assign enq_is_alu0_only[g_k] = p_alu1_asym && enq_uop_vec[g_k][4] && (
                            (enq_op_sub == p8_pkg::ALU_SLL) ||
                            (enq_op_sub == p8_pkg::ALU_SRL) ||
                            (enq_op_sub == p8_pkg::ALU_SRA));
                    end
                    else if (!P_ALU1_HAS_LEFT_SHIFT) begin : g_a0_cmp_nosll
                        assign enq_is_alu0_only[g_k] = p_alu1_asym && enq_uop_vec[g_k][4] && (enq_op_sub == p8_pkg::ALU_SLL);
                    end
                    else begin : g_a0_cmp_none
                        logic [3:0] unused_enq_op_sub;
                        assign unused_enq_op_sub     = enq_op_sub;
                        assign enq_is_alu0_only[g_k] = 1'b0;
                    end
                end
                else begin : g_nostrip_uop
                    assign enq_uop_ram[g_k]      = enq_uop_vec[g_k];
                    assign enq_is_alu0_only[g_k] = 1'b0;
                end
                assign enq_rs1_unused[g_k] = enq_uop_vec[g_k][0];
                assign enq_rs2_unused[g_k] = enq_uop_vec[g_k][1];
                assign enq_is_serial[g_k]  = enq_uop_vec[g_k][2];
                assign enq_is_bru[g_k]     = enq_uop_vec[g_k][3];
                assign enq_is_alu[g_k]     = enq_uop_vec[g_k][4];
                assign enq_is_agu[g_k]     = enq_uop_vec[g_k][5];
                assign enq_is_store[g_k]   = enq_uop_vec[g_k][6];
                assign enq_is_amo[g_k]     = enq_uop_vec[g_k][7];
                assign enq_is_load[g_k]    = enq_uop_vec[g_k][8];
                assign enq_is_muldiv[g_k]  = enq_uop_vec[g_k][9];
                assign enq_is_late_ok[g_k] = P_ENABLE_LATE_ALU && enq_uop_vec[g_k][10];
            end
            if (P_ENABLE_LATE_ALU) begin : g_cls4
                assign enq_uop_cls[g_k] = enq_is_serial[g_k]    ? 4'b1100 :
                                          enq_is_muldiv[g_k]    ? 4'b1000 :
                                          enq_is_amo[g_k]       ? 4'b0111 :
                                          enq_is_store[g_k]     ? 4'b0101 :
                                          enq_is_load[g_k]      ? 4'b0100 :
                                          enq_is_bru[g_k]       ? (enq_is_late_ok[g_k] ? 4'b0011 : 4'b0010) :
                                          enq_is_alu0_only[g_k] ? 4'b1001 :
                                                                  (enq_is_late_ok[g_k] ? 4'b0001 : 4'b0000);
            end
            else begin : g_cls3
                // 3-bit compact class: 000=ALU_ANY, 001=BRU, 010=LOAD, 011=STORE, 100=AMO, 101=ALU0_ONLY, 110=MULDIV, 111=SERIAL
                assign enq_uop_cls[g_k] = enq_is_serial[g_k]    ? 3'b111 :
                                          enq_is_muldiv[g_k]    ? 3'b110 :
                                          enq_is_alu0_only[g_k] ? 3'b101 :
                                          enq_is_amo[g_k]       ? 3'b100 :
                                          enq_is_store[g_k]     ? 3'b011 :
                                          enq_is_load[g_k]      ? 3'b010 :
                                          enq_is_bru[g_k]       ? 3'b001 :
                                                                  3'b000;
            end
        end
    endgenerate

    logic [P_ISSUE_W-1:0] enq_raw;
    logic                 enq_raw_0;
    logic                 enq_raw_1;
    logic                 enq_raw_2;
    logic [1:0]           enq_cnt_raw;

    assign enq_raw_0 = i_enq_valid[0] && enq_room_q[0];
    assign enq_raw_1 = enq_raw_0 && i_enq_valid[1] && enq_room_q[1];
    generate
        if (p_has_w3) begin : g_enq2_on
            assign enq_raw_2 = enq_raw_1 && i_enq_valid[2] && enq_room_q[2];
            assign enq_raw   = {enq_raw_2, enq_raw_1, enq_raw_0};
        end
        else begin : g_enq2_off
            assign enq_raw_2 = 1'b0;
            assign enq_raw   = {enq_raw_1, enq_raw_0};
        end
    endgenerate
    assign enq_cnt_raw = enq_raw_2 ? 2'd3 : enq_raw_1 ? 2'd2 : enq_raw_0 ? 2'd1 : 2'd0;

    // ------------------------------------------------------------------------
    // Shared 32-bit Wakeup, Retire & Enqueue Tag Bitmasks
    // ------------------------------------------------------------------------
    logic [P_ROB_DEPTH-1:0] wk_mask;
    logic [P_ROB_DEPTH-1:0] ret_mask;
    logic [P_ROB_DEPTH-1:0] enq_tag_mask;
    logic [P_ROB_DEPTH-1:0] tag_rdy_eff;
    logic [P_ROB_DEPTH-1:0] tag_epoch_eff;
    logic [P_TAG_W-1:0]     ret_tag [0:2];

    assign ret_tag[0] = i_ret_tag[0*P_TAG_W +: P_TAG_W];
    assign ret_tag[1] = i_ret_tag[1*P_TAG_W +: P_TAG_W];
    assign ret_tag[2] = i_ret_tag[2*P_TAG_W +: P_TAG_W];

    always_comb begin
        wk_mask = {P_ROB_DEPTH{1'b0}};
        for (int w = 0; w < P_NUM_WAKEUP; w = w + 1) begin
            if (i_wk_valid[w]) begin
                wk_mask[i_wk_tag[w*P_TAG_W +: P_TAG_W]] = 1'b1;
            end
        end
    end

    always_comb begin
        ret_mask = {P_ROB_DEPTH{1'b0}};
        if (i_ret_valid[0]) ret_mask[ret_tag[0]] = 1'b1;
        if (i_ret_valid[1]) ret_mask[ret_tag[1]] = 1'b1;
        if (p_has_w3 && i_ret_valid[2]) ret_mask[ret_tag[2]] = 1'b1;
    end

    always_comb begin
        enq_tag_mask = {P_ROB_DEPTH{1'b0}};
        if (!i_flush && !i_kill_valid) begin
            if (enq_raw_0) enq_tag_mask[enq_tag[0]] = 1'b1;
            if (enq_raw_1) enq_tag_mask[enq_tag[1]] = 1'b1;
            if (p_has_w3 && enq_raw_2) enq_tag_mask[enq_tag[P_ISSUE_W-1]] = 1'b1;
        end
    end

    assign tag_rdy_eff   = tag_rdy_q | wk_mask;
    assign tag_epoch_eff = tag_epoch_q ^ ret_mask;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tag_rdy_q <= {P_ROB_DEPTH{1'b0}};
        end
        else if (i_flush) begin
            tag_rdy_q <= {P_ROB_DEPTH{1'b0}};
        end
        else begin
            tag_rdy_q <= tag_rdy_eff & (~enq_tag_mask);
        end
    end

    always_ff @(posedge clk) begin
        tag_epoch_q <= tag_epoch_eff;
    end

    // Pack per-lane FIFO metadata & direct-lane 7-bit RAM pointer (ZERO write mux!)
    fpop_meta_t           enq_fmeta      [0:P_ISSUE_W-1];
    logic [P_ISSUE_W-1:0] enq_r1_init_rob;
    logic [P_ISSUE_W-1:0] enq_r2_init_rob;
    logic [P_ISSUE_W-1:0] enq_r1_rob_nxt;
    logic [P_ISSUE_W-1:0] enq_r2_rob_nxt;
    logic [P_ISSUE_W-1:0] enq_r1_rdy_now;
    logic [P_ISSUE_W-1:0] enq_r2_rdy_now;
    rb_ptr_t              enq_ptr        [0:P_ISSUE_W-1];
    logic                 enq_ret_hit0, enq_ret_hit1;
    assign enq_ret_hit0 = (i_ret_valid[0] && (enq_tag[0] == ret_tag[0]))
                       || (i_ret_valid[1] && (enq_tag[0] == ret_tag[1]))
                       || (p_has_w3 && i_ret_valid[2] && (enq_tag[0] == ret_tag[2]));
    assign enq_ret_hit1 = (i_ret_valid[0] && (enq_tag[1] == ret_tag[0]))
                       || (i_ret_valid[1] && (enq_tag[1] == ret_tag[1]))
                       || (p_has_w3 && i_ret_valid[2] && (enq_tag[1] == ret_tag[2]));

    generate
        for (g_k = 0; g_k < P_ISSUE_W; g_k = g_k + 1) begin : g_enq_meta
            logic r1_tog, r2_tog;
            if (g_k == 0) begin : g_oh0
                assign r1_tog = 1'b0;
                assign r2_tog = 1'b0;
            end
            else if (g_k == 1) begin : g_oh1
                assign r1_tog = enq_raw_0 && enq_ret_hit0 && (enq_rs1_tag[1] == enq_tag[0]);
                assign r2_tog = enq_raw_0 && enq_ret_hit0 && (enq_rs2_tag[1] == enq_tag[0]);
            end
            else begin : g_oh2
                assign r1_tog = (enq_raw_0 && enq_ret_hit0 && (enq_rs1_tag[2] == enq_tag[0]))
                             || (enq_raw_1 && enq_ret_hit1 && (enq_rs1_tag[2] == enq_tag[1]));
                assign r2_tog = (enq_raw_0 && enq_ret_hit0 && (enq_rs2_tag[2] == enq_tag[0]))
                             || (enq_raw_1 && enq_ret_hit1 && (enq_rs2_tag[2] == enq_tag[1]));
            end

            logic r1_enq_wk, r2_enq_wk;
            always_comb begin
                r1_enq_wk = 1'b0;
                r2_enq_wk = 1'b0;
                for (int w = 0; w < P_NUM_WAKEUP; w = w + 1) begin
                    if (i_wk_valid[w] && (enq_rs1_tag[g_k] == i_wk_tag[w*P_TAG_W +: P_TAG_W])) r1_enq_wk = 1'b1;
                    if (i_wk_valid[w] && (enq_rs2_tag[g_k] == i_wk_tag[w*P_TAG_W +: P_TAG_W])) r2_enq_wk = 1'b1;
                end
            end

            assign enq_r1_init_rob[g_k]        = (!enq_rs1_unused[g_k]) && (i_enq_rs1_from_rob[g_k] || (!i_enq_rs1_rdy[g_k]));
            assign enq_r2_init_rob[g_k]        = (!enq_rs2_unused[g_k]) && (i_enq_rs2_from_rob[g_k] || (!i_enq_rs2_rdy[g_k]));
            assign enq_r1_rob_nxt[g_k]         = enq_r1_init_rob[g_k] && (!(ret_mask[enq_rs1_tag[g_k]] ^ r1_tog));
            assign enq_r2_rob_nxt[g_k]         = enq_r2_init_rob[g_k] && (!(ret_mask[enq_rs2_tag[g_k]] ^ r2_tog));

            assign enq_fmeta[g_k].cls          = enq_uop_cls[g_k];
            assign enq_fmeta[g_k].rs1_tag      = enq_rs1_tag[g_k];
            assign enq_fmeta[g_k].rs2_tag      = enq_rs2_tag[g_k];
            assign enq_fmeta[g_k].rs1_epoch    = tag_epoch_q[enq_rs1_tag[g_k]] ^ r1_tog;
            assign enq_fmeta[g_k].rs2_epoch    = tag_epoch_q[enq_rs2_tag[g_k]] ^ r2_tog;
            assign enq_fmeta[g_k].rs1_init_rdy = enq_rs1_unused[g_k] || i_enq_rs1_rdy[g_k];
            assign enq_fmeta[g_k].rs2_init_rdy = enq_rs2_unused[g_k] || i_enq_rs2_rdy[g_k];
            assign enq_fmeta[g_k].r1_init_rob  = enq_r1_init_rob[g_k];
            assign enq_fmeta[g_k].r2_init_rob  = enq_r2_init_rob[g_k];

            assign enq_r1_rdy_now[g_k]         = enq_fmeta[g_k].rs1_init_rdy || r1_enq_wk;
            assign enq_r2_rdy_now[g_k]         = enq_fmeta[g_k].rs2_init_rdy || r2_enq_wk;

            assign enq_ptr[g_k].row            = p_row_w'(enq_tag[g_k]);
            assign enq_ptr[g_k].bank           = 2'(g_k);
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Direct-Lane 32-Row Distributed RAMs (ONLY uop_mem + fpop_meta_mem!)
    // ZERO meta_mem_a/b/c and ZERO tags_mem!
    // ------------------------------------------------------------------------
    logic [p_row_w-1:0]     lane_rd_row    [0:P_ISSUE_W-1];
    logic [p_row_w-1:0]     fpop_rd_row    [0:P_ISSUE_W-1];
    logic [p_ram_uop_w-1:0] lane_rd_uop_b  [0:p_num_banks-1][0:P_ISSUE_W-1];
    logic [p_fmeta_w-1:0]   fpop_rd_meta_b [0:p_num_banks-1][0:P_ISSUE_W-1];

    generate
        for (g_b = 0; g_b < p_num_banks; g_b = g_b + 1) begin : g_ram_bank
            logic [p_ram_uop_w-1:0] uop_mem       [0:p_bank_depth-1];
            logic [p_fmeta_w-1:0]   fpop_meta_mem [0:p_bank_depth-1];

            logic [p_row_w-1:0] wrow;
            assign wrow = p_row_w'(enq_tag[g_b]);
            always_ff @(posedge clk) begin
                if (enq_raw[g_b] && (!i_flush) && (!i_kill_valid)) begin
                    uop_mem[wrow]       <= enq_uop_ram[g_b];
                    fpop_meta_mem[wrow] <= enq_fmeta[g_b];
                end
            end

            for (g_i = 0; g_i < P_ISSUE_W; g_i = g_i + 1) begin : g_uop_rd
                assign lane_rd_uop_b[g_b][g_i]  = uop_mem[lane_rd_row[g_i]];
                assign fpop_rd_meta_b[g_b][g_i] = fpop_meta_mem[fpop_rd_row[g_i]];
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Tiny 7-Bit FIFO Pointer RAM
    // ------------------------------------------------------------------------
    logic                 fptr_we   [0:p_num_banks-1];
    logic [p_frow_w-1:0]  fptr_wrow [0:p_num_banks-1];
    logic [p_ptr_w-1:0]   fptr_wd   [0:p_num_banks-1];
    logic [p_frow_w-1:0]  fptr_rrow [0:p_num_banks-1];
    logic [p_ptr_w-1:0]   fptr_rd   [0:p_num_banks-1];

    frb_ptr_t ft_p0, ft_p1, ft_p2;
    frb_ptr_t fh_p0, fh_p1, fh_p2;
    assign ft_p0 = ftail_q;
    assign ft_p1 = f_frb_add3(ftail_q, 2'd1);
    assign ft_p2 = f_frb_add3(ftail_q, 2'd2);
    assign fh_p0 = fhead_q;
    assign fh_p1 = f_frb_add3(fhead_q, 2'd1);
    assign fh_p2 = f_frb_add3(fhead_q, 2'd2);

    generate
        for (g_b = 0; g_b < p_num_banks; g_b = g_b + 1) begin : g_fptr_bank
            logic [p_ptr_w-1:0] fptr_mem [0:p_fbank_d-1];

            always_comb begin
                fptr_we[g_b]   = 1'b0;
                fptr_wrow[g_b] = ft_p0.row;
                fptr_wd[g_b]   = enq_ptr[0];
                if (!i_flush && !i_kill_valid) begin
                    if (enq_raw_0 && (ft_p0.bank == 2'(g_b))) begin
                        fptr_we[g_b]   = 1'b1;
                        fptr_wrow[g_b] = ft_p0.row;
                        fptr_wd[g_b]   = enq_ptr[0];
                    end
                    else if (enq_raw_1 && (ft_p1.bank == 2'(g_b))) begin
                        fptr_we[g_b]   = 1'b1;
                        fptr_wrow[g_b] = ft_p1.row;
                        fptr_wd[g_b]   = enq_ptr[1];
                    end
                    else if (p_has_w3 && enq_raw_2 && (ft_p2.bank == 2'(g_b))) begin
                        fptr_we[g_b]   = 1'b1;
                        fptr_wrow[g_b] = ft_p2.row;
                        fptr_wd[g_b]   = enq_ptr[P_ISSUE_W-1];
                    end
                end
            end

            always_comb begin
                fptr_rrow[g_b] = fh_p0.row;
                if (fh_p0.bank == 2'(g_b))                  fptr_rrow[g_b] = fh_p0.row;
                else if (fh_p1.bank == 2'(g_b))             fptr_rrow[g_b] = fh_p1.row;
                else if (p_has_w3 && fh_p2.bank == 2'(g_b)) fptr_rrow[g_b] = fh_p2.row;
            end

            always_ff @(posedge clk) begin
                if (fptr_we[g_b]) begin
                    fptr_mem[fptr_wrow[g_b]] <= fptr_wd[g_b];
                end
            end
            assign fptr_rd[g_b] = fptr_mem[fptr_rrow[g_b]];
        end
    endgenerate

    rb_ptr_t fifo_pop_ptr [0:P_ISSUE_W-1];
    generate
        for (g_k = 0; g_k < P_ISSUE_W; g_k = g_k + 1) begin : g_fpop
            if (p_has_w3) begin : g_fp3
                logic [1:0] fb;
                assign fb = (g_k == 0) ? fh_p0.bank : (g_k == 1) ? fh_p1.bank : fh_p2.bank;
                assign fifo_pop_ptr[g_k] = (fb == 2'd2) ? fptr_rd[2] : (fb == 2'd1) ? fptr_rd[1] : fptr_rd[0];
            end
            else begin : g_fp2
                logic fb;
                assign fb = fhead_q.bank[0] ^ g_k[0];
                assign fifo_pop_ptr[g_k] = fb ? fptr_rd[1] : fptr_rd[0];
            end
        end
    endgenerate

    logic [p_cls_w-1:0]   fpop_cls     [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]   fpop_rs1_tag [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]   fpop_rs2_tag [0:P_ISSUE_W-1];
    logic [P_ISSUE_W-1:0] fpop_r1_rdy;
    logic [P_ISSUE_W-1:0] fpop_r2_rdy;
    logic [P_ISSUE_W-1:0] fpop_r1_rob;
    logic [P_ISSUE_W-1:0] fpop_r2_rob;
    generate
        for (g_k = 0; g_k < P_ISSUE_W; g_k = g_k + 1) begin : g_fpop_rdy
            fpop_meta_t fm;
            assign fpop_rd_row[g_k] = fifo_pop_ptr[g_k].row;
            if (p_has_w3) begin : g_fm3
                assign fm = (fifo_pop_ptr[g_k].bank == 2'd2) ? fpop_rd_meta_b[2][g_k] :
                            (fifo_pop_ptr[g_k].bank == 2'd1) ? fpop_rd_meta_b[1][g_k] :
                                                               fpop_rd_meta_b[0][g_k];
            end
            else begin : g_fm2
                assign fm = fifo_pop_ptr[g_k].bank[0] ? fpop_rd_meta_b[1][g_k] : fpop_rd_meta_b[0][g_k];
            end
            assign fpop_cls[g_k]     = fm.cls;
            assign fpop_rs1_tag[g_k] = fm.rs1_tag;
            assign fpop_rs2_tag[g_k] = fm.rs2_tag;
            assign fpop_r1_rdy[g_k]  = fm.rs1_init_rdy || (tag_epoch_eff[fm.rs1_tag] != fm.rs1_epoch) || tag_rdy_eff[fm.rs1_tag];
            assign fpop_r2_rdy[g_k]  = fm.rs2_init_rdy || (tag_epoch_eff[fm.rs2_tag] != fm.rs2_epoch) || tag_rdy_eff[fm.rs2_tag];
            assign fpop_r1_rob[g_k]  = fm.r1_init_rob  && (tag_epoch_eff[fm.rs1_tag] == fm.rs1_epoch);
            assign fpop_r2_rob[g_k]  = fm.r2_init_rob  && (tag_epoch_eff[fm.rs2_tag] == fm.rs2_epoch);
        end
    endgenerate

    assign o_head_tag = win_ptr_q[0].row[P_TAG_W-1:0];

    // ------------------------------------------------------------------------
    // Active Window Class Decode (from FFs!), Wakeup & EX1/Late Bypass
    // ------------------------------------------------------------------------
    logic [p_win_w-1:0] win_is_serial;
    logic [p_win_w-1:0] win_is_alu;
    logic [p_win_w-1:0] win_is_alu0_only;
    logic [p_win_w-1:0] win_is_bru;
    logic [p_win_w-1:0] win_is_agu;
    logic [p_win_w-1:0] win_is_load;
    logic [p_win_w-1:0] win_is_store;
    logic [p_win_w-1:0] win_is_amo;
    logic [p_win_w-1:0] win_is_muldiv;
    logic [p_win_w-1:0] win_is_late_ok;
    logic [p_win_w-1:0] win_r1_rdy_eff;
    logic [p_win_w-1:0] win_r2_rdy_eff;
    logic [p_win_w-1:0] win_r1_rob_eff;
    logic [p_win_w-1:0] win_r2_rob_eff;
    logic [2:0]         win_r1_byp [0:p_win_w-1];
    logic [2:0]         win_r2_byp [0:p_win_w-1];
    logic [p_win_w-1:0] win_r1_ewk0;
    logic [p_win_w-1:0] win_r1_ewk1;
    logic [p_win_w-1:0] win_r2_ewk0;
    logic [p_win_w-1:0] win_r2_ewk1;
    logic [p_win_w-1:0] win_is_ex1_ok;
    logic [p_win_w-1:0] win_norm_rdy;
    logic [p_win_w-1:0] win_use_late;
    logic [p_win_w-1:0] win_is_ex1_alu;
    logic [p_win_w-1:0] win_is_ex1_bru;

    generate
        for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_win_rdy
            logic [p_cls_w-1:0] cls;
            logic [P_TAG_W-1:0] r1t, r2t;
            logic               r1_woken, r2_woken;
            logic               is_ex1_ok;
            logic               r1e0, r1e1, r1e2;
            logic               r2e0, r2e1, r2e2;

            assign cls = win_cls_q[g_i];
            assign r1t = win_rs1_tag_q[g_i];
            assign r2t = win_rs2_tag_q[g_i];

            if (P_ENABLE_LATE_ALU) begin : g_dec4
                assign win_is_alu0_only[g_i] = p_alu1_asym && (cls == 4'b1001);
                assign win_is_alu[g_i]       = (cls[3:1] == 3'b000) || win_is_alu0_only[g_i];
                assign win_is_bru[g_i]       = (cls[3:1] == 3'b001);
                assign win_is_late_ok[g_i]   = (cls[3:2] == 2'b00) && cls[0];
                assign win_is_agu[g_i]       = (cls[3:2] == 2'b01);
                assign win_is_load[g_i]      = win_is_agu[g_i] && (!cls[0]);
                assign win_is_store[g_i]     = win_is_agu[g_i] && cls[0];
                assign win_is_amo[g_i]       = win_is_agu[g_i] && cls[1];
                assign win_is_muldiv[g_i]    = (cls == 4'b1000);
                assign win_is_serial[g_i]    = cls[3] && cls[2];
                assign is_ex1_ok             = (cls[3:2] == 2'b00) || win_is_alu0_only[g_i];
            end
            else begin : g_dec3
                // 000=ALU_ANY, 001=BRU, 010=LOAD, 011=STORE, 100=AMO, 101=ALU0_ONLY, 110=MULDIV, 111=SERIAL
                assign win_is_alu0_only[g_i] = p_alu1_asym && (cls == 3'b101);
                assign win_is_alu[g_i]       = (cls == 3'b000) || win_is_alu0_only[g_i];
                assign win_is_bru[g_i]       = (cls == 3'b001);
                assign win_is_late_ok[g_i]   = 1'b0;
                assign win_is_load[g_i]      = (cls == 3'b010);
                assign win_is_amo[g_i]       = (cls == 3'b100);
                assign win_is_store[g_i]     = (cls == 3'b011) || (cls == 3'b100);
                assign win_is_agu[g_i]       = (cls[2:1] == 2'b01) || (cls == 3'b100);
                assign win_is_muldiv[g_i]    = (cls == 3'b110);
                assign win_is_serial[g_i]    = (cls == 3'b111);
                assign is_ex1_ok             = (cls[2:1] == 2'b00) || win_is_alu0_only[g_i];
            end

            always_comb begin
                r1_woken = 1'b0;
                r2_woken = 1'b0;
                for (int w = 0; w < P_NUM_WAKEUP; w = w + 1) begin
                    if (i_wk_valid[w] && (r1t == i_wk_tag[w*P_TAG_W +: P_TAG_W])) r1_woken = 1'b1;
                    if (i_wk_valid[w] && (r2t == i_wk_tag[w*P_TAG_W +: P_TAG_W])) r2_woken = 1'b1;
                end
            end

            assign win_r1_rdy_eff[g_i] = win_r1_rdy_q[g_i] || r1_woken;
            assign win_r2_rdy_eff[g_i] = win_r2_rdy_q[g_i] || r2_woken;
            assign win_r1_rob_eff[g_i] = win_r1_rob_q[g_i] && (!ret_mask[r1t]);
            assign win_r2_rob_eff[g_i] = win_r2_rob_q[g_i] && (!ret_mask[r2t]);

            if (g_i < p_ex1_win_w) begin : g_ex1_win
                logic r1_nr_ex1, r2_nr_ex1;
                assign win_is_ex1_ok[g_i] = is_ex1_ok;
                assign r1e0               = i_ex1_wk0_valid && (r1t == i_ex1_wk0_tag);
                assign r1e1               = (P_NUM_ALU >= 2) && i_ex1_wk1_valid && (r1t == i_ex1_wk1_tag);
                assign r1e2               = P_ENABLE_LATE_ALU && (g_i < p_ex1_wk2_w) && i_ex1_wk2_valid && (r1t == i_ex1_wk2_tag);
                assign r2e0               = i_ex1_wk0_valid && (r2t == i_ex1_wk0_tag);
                assign r2e1               = (P_NUM_ALU >= 2) && i_ex1_wk1_valid && (r2t == i_ex1_wk1_tag);
                assign r2e2               = P_ENABLE_LATE_ALU && (g_i < p_ex1_wk2_w) && i_ex1_wk2_valid && (r2t == i_ex1_wk2_tag);
                assign r1_nr_ex1          = (!win_r1_rdy_eff[g_i]) && is_ex1_ok;
                assign r2_nr_ex1          = (!win_r2_rdy_eff[g_i]) && is_ex1_ok;
                assign win_r1_byp[g_i]    = {r1_nr_ex1 && r1e2 && !r1e0 && !r1e1,
                                             r1_nr_ex1 && r1e1 && !r1e0,
                                             r1_nr_ex1 && r1e0};
                assign win_r2_byp[g_i]    = {r2_nr_ex1 && r2e2 && !r2e0 && !r2e1,
                                             r2_nr_ex1 && r2e1 && !r2e0,
                                             r2_nr_ex1 && r2e0};
                assign win_norm_rdy[g_i]  =
                    (win_r1_rdy_eff[g_i] || (is_ex1_ok && (r1e0 || r1e1 || r1e2))) &&
                    (win_r2_rdy_eff[g_i] || (is_ex1_ok && (r2e0 || r2e1 || r2e2)));
            end
            else begin : g_no_ex1_win
                assign win_is_ex1_ok[g_i] = 1'b0;
                assign r1e0               = 1'b0;
                assign r1e1               = 1'b0;
                assign r1e2               = 1'b0;
                assign r2e0               = 1'b0;
                assign r2e1               = 1'b0;
                assign r2e2               = 1'b0;
                assign win_r1_byp[g_i]    = 3'b000;
                assign win_r2_byp[g_i]    = 3'b000;
                assign win_norm_rdy[g_i]  = win_r1_rdy_eff[g_i] && win_r2_rdy_eff[g_i];
            end

            if (P_ENABLE_LATE_ALU && (g_i < p_late_win_w)) begin : g_late_win
                logic r1ea, r2ea, lr;
                assign win_r1_ewk0[g_i]    = (!win_r1_rdy_eff[g_i]) && i_early_wk0_valid && (r1t == i_early_wk0_tag);
                assign win_r1_ewk1[g_i]    = (!win_r1_rdy_eff[g_i]) && i_early_wk1_valid && (r1t == i_early_wk1_tag) && !win_r1_ewk0[g_i];
                assign win_r2_ewk0[g_i]    = (!win_r2_rdy_eff[g_i]) && i_early_wk0_valid && (r2t == i_early_wk0_tag);
                assign win_r2_ewk1[g_i]    = (!win_r2_rdy_eff[g_i]) && i_early_wk1_valid && (r2t == i_early_wk1_tag) && !win_r2_ewk0[g_i];
                assign r1ea                = win_r1_ewk0[g_i] || win_r1_ewk1[g_i];
                assign r2ea                = win_r2_ewk0[g_i] || win_r2_ewk1[g_i];
                assign lr                  = (r1ea && (win_r2_rdy_eff[g_i] || r2ea)) || (r2ea && win_r1_rdy_eff[g_i]);
                assign win_use_late[g_i]   = lr && win_is_late_ok[g_i] && (win_is_bru[g_i] ? i_late_bru_ready : i_late_alu_ready);
                assign win_is_ex1_alu[g_i] = win_is_alu[g_i] && !win_use_late[g_i];
                assign win_is_ex1_bru[g_i] = win_is_bru[g_i] && !win_use_late[g_i];
            end
            else begin : g_no_late_win
                assign win_r1_ewk0[g_i]    = 1'b0;
                assign win_r1_ewk1[g_i]    = 1'b0;
                assign win_r2_ewk0[g_i]    = 1'b0;
                assign win_r2_ewk1[g_i]    = 1'b0;
                assign win_use_late[g_i]   = 1'b0;
                assign win_is_ex1_alu[g_i] = win_is_alu[g_i];
                assign win_is_ex1_bru[g_i] = win_is_bru[g_i];
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Ordering Constraints & Per-Slot Candidate Flags
    // ------------------------------------------------------------------------
    logic [p_win_w-1:1] older_serial;
    logic [p_win_w-1:1] older_bru;
    logic [p_win_w-1:1] older_store;
    logic [p_win_w-1:1] older_load;
    logic [p_win_w-2:0] v_ser, v_bru, v_st, v_ld;

    assign v_ser = win_valid_q[p_win_w-2:0] & win_is_serial[p_win_w-2:0];
    assign v_bru = win_valid_q[p_win_w-2:0] & win_is_bru[p_win_w-2:0];
    assign v_st  = win_valid_q[p_win_w-2:0] & win_is_store[p_win_w-2:0];
    assign v_ld  = win_valid_q[p_win_w-2:0] & win_is_load[p_win_w-2:0];

    generate
        for (g_i = 1; g_i < p_win_w; g_i = g_i + 1) begin : g_older_ord
            assign older_serial[g_i] = |v_ser[g_i-1:0];
            assign older_bru[g_i]    = |v_bru[g_i-1:0];
            assign older_store[g_i]  = |v_st[g_i-1:0];
            assign older_load[g_i]   = |v_ld[g_i-1:0];
        end
    endgenerate

    logic any_alu_rdy, two_alu_rdy, three_alu_rdy;
    logic any_agu_rdy, two_agu_rdy;

    assign any_alu_rdy = |i_alu_ready;
    assign any_agu_rdy = |i_agu_ready;

    generate
        if (P_NUM_ALU >= 3) begin : g_alu_rdy3
            assign two_alu_rdy   = (i_alu_ready[0] && i_alu_ready[1])
                                || (i_alu_ready[0] && i_alu_ready[2])
                                || (i_alu_ready[1] && i_alu_ready[2]);
            assign three_alu_rdy = &i_alu_ready[2:0];
        end
        else if (P_NUM_ALU == 2) begin : g_alu_rdy2
            assign two_alu_rdy   = i_alu_ready[0] && i_alu_ready[1];
            assign three_alu_rdy = 1'b0;
        end
        else begin : g_alu_rdy1
            assign two_alu_rdy   = 1'b0;
            assign three_alu_rdy = 1'b0;
        end

        if (P_NUM_AGU >= 2) begin : g_agu_rdy2
            assign two_agu_rdy = i_agu_ready[0] && i_agu_ready[1];
        end
        else begin : g_agu_rdy1
            assign two_agu_rdy = 1'b0;
        end
    endgenerate

    logic               bp0_ns, bp0, cand0_ns, cand0;
    logic [p_win_w-1:1] cand_hi;
    logic [p_win_w-1:0] cand_ns;

    assign bp0_ns   = (win_is_alu[0] && (win_is_alu0_only[0] ? i_alu_ready[0] : any_alu_rdy))
                   || (win_is_bru[0] && i_bru_ready)
                   || (win_is_load[0] && any_agu_rdy)
                   || (win_is_store[0] && (win_is_amo[0] ? i_agu_ready[0] : any_agu_rdy) && i_sbuf_ready)
                   || (win_is_muldiv[0] && i_muldiv_ready);
    assign bp0      = (win_is_serial[0] && i_backend_empty && i_csrsys_ready) || bp0_ns;
    assign cand0_ns = win_valid_q[0] && !win_is_serial[0] && ((bp0_ns && win_norm_rdy[0]) || win_use_late[0]);
    assign cand0    = win_valid_q[0] && ((bp0 && win_norm_rdy[0]) || (!win_is_serial[0] && win_use_late[0]));

    generate
        for (g_i = 1; g_i < p_win_w; g_i = g_i + 1) begin : g_ch
            logic bok, ook;
            assign bok = !win_is_serial[g_i] && (
                (win_is_alu[g_i] && (win_is_alu0_only[g_i] ? i_alu_ready[0] : any_alu_rdy))
             || (win_is_bru[g_i] && i_bru_ready)
             || (win_is_load[g_i] && any_agu_rdy)
             || (win_is_store[g_i] && (win_is_amo[g_i] ? i_agu_ready[0] : any_agu_rdy) && i_sbuf_ready)
             || (win_is_muldiv[g_i] && i_muldiv_ready)
            );
            assign ook = win_valid_q[g_i]
                      && !older_serial[g_i]
                      && !((win_is_bru[g_i] || win_is_store[g_i] || win_is_muldiv[g_i]) && older_bru[g_i])
                      && !(win_is_store[g_i] && (older_store[g_i] || older_load[g_i]))
                      && !(win_is_load[g_i] && older_store[g_i]);
            assign cand_hi[g_i] = ook && ((bok && win_norm_rdy[g_i]) || win_use_late[g_i]);
        end
    endgenerate

    assign cand_ns = {cand_hi, cand0_ns};

    // ------------------------------------------------------------------------
    // Parallel Per-FU Priority Pickers + Shallow Prefix-Popcount Width Cap
    // ------------------------------------------------------------------------
    logic [p_win_w-1:0]     pick_t;
    logic [p_win_w-1:0]     fu_pick;
    logic [p_win_w-1:0]     pop_eq0;
    logic [p_win_w-1:0]     pop_eq1;
    logic [p_win_w-1:0]     pop_eq2;
    logic [p_win_w-1:0]     keep_mask;
    logic [p_win_w-1:0]     alu1_oh;
    logic [p_win_w-1:0]     alu2_oh;
    logic [p_win_w-1:0]     alu3_oh;
    logic [p_win_w-1:0]     agu1_oh;
    logic [p_win_w-1:0]     agu2_oh;
    logic [p_win_w-1:0]     bru_oh;
    logic [p_win_w-1:0]     md_oh;
    logic [p_win_w-1:0]     late_oh;

    generate
        if (p_inorder_2w) begin : g_pick_inorder
            logic p_busy1;
            assign p_busy1 = (win_is_ex1_alu[1] && win_is_ex1_alu[0] && ((!two_alu_rdy) || (p_alu1_asym && win_is_alu0_only[1] && win_is_alu0_only[0])))
                          || (win_is_agu[1]     && win_is_agu[0]     && ((!two_agu_rdy) || win_is_amo[1]))
                          || (win_is_muldiv[1]  && win_is_muldiv[0])
                          || (win_use_late[1]   && win_use_late[0]);
            assign fu_pick = {{(p_win_w - 2){1'b0}}, (cand0_ns && cand_hi[1] && (!p_busy1)), cand0_ns};
            assign alu1_oh = f_first_oh(fu_pick & win_is_ex1_alu);
            assign alu2_oh = (P_NUM_ALU >= 2) ? f_first_oh(fu_pick & win_is_ex1_alu & (~alu1_oh)) : {p_win_w{1'b0}};
            assign alu3_oh = {p_win_w{1'b0}};
            assign agu1_oh = f_first_oh(fu_pick & win_is_agu);
            assign agu2_oh = (P_NUM_AGU >= 2) ? f_first_oh(fu_pick & win_is_agu & (~agu1_oh)) : {p_win_w{1'b0}};
            assign bru_oh  = fu_pick & win_is_ex1_bru;
            assign md_oh   = f_first_oh(fu_pick & win_is_muldiv);
            assign late_oh = P_ENABLE_LATE_ALU ? (fu_pick & win_use_late) : {p_win_w{1'b0}};
        end
        else begin : g_pick_ooo
            logic [p_win_w-1:0] c_alu;
            logic [p_win_w-1:0] c_alu2;
            logic [p_win_w-1:0] c_alu3;
            logic [p_win_w-1:0] c_agu;
            logic [p_win_w-1:0] c_agu2;
            logic [p_win_w-1:0] c_md;
            logic               alu1_is_a0;
            logic               alu12_has_a0;

            assign c_alu   = cand_ns & win_is_ex1_alu;
            assign c_agu   = cand_ns & win_is_agu;
            assign c_md    = cand_ns & win_is_muldiv;

            assign alu1_oh = f_first_oh(c_alu);
            if (P_NUM_ALU >= 2) begin : g_alu2_pick
                logic [p_win_w-1:0] alu2_raw_oh;
                logic [p_win_w-1:0] alu_any_first_oh;
                assign alu1_is_a0       = p_alu1_asym && (|(alu1_oh & win_is_alu0_only));
                assign alu2_raw_oh      = f_second_oh(c_alu);
                assign alu_any_first_oh = f_first_oh(c_alu & (~win_is_alu0_only));
                assign c_alu2           = {p_win_w{1'b0}};
                assign alu2_oh          = two_alu_rdy ? (alu1_is_a0 ? alu_any_first_oh : alu2_raw_oh) : {p_win_w{1'b0}};
            end
            else begin : g_no_alu2_pick
                assign alu1_is_a0 = 1'b0;
                assign c_alu2     = {p_win_w{1'b0}};
                assign alu2_oh    = {p_win_w{1'b0}};
            end
            if (P_NUM_ALU >= 3) begin : g_alu3_pick
                assign alu12_has_a0 = p_alu1_asym && (|((alu1_oh | alu2_oh) & win_is_alu0_only));
                assign c_alu3       = three_alu_rdy ? (c_alu & (~alu1_oh) & (~alu2_oh) & (alu12_has_a0 ? (~win_is_alu0_only) : {p_win_w{1'b1}})) : {p_win_w{1'b0}};
                assign alu3_oh      = f_first_oh(c_alu3);
            end
            else begin : g_no_alu3_pick
                assign alu12_has_a0 = 1'b0;
                assign c_alu3       = {p_win_w{1'b0}};
                assign alu3_oh      = {p_win_w{1'b0}};
            end

            assign agu1_oh = f_first_oh(c_agu);
            if (P_NUM_AGU >= 2) begin : g_agu2_pick
                assign c_agu2  = two_agu_rdy ? (c_agu & (~agu1_oh) & (~win_is_amo)) : {p_win_w{1'b0}};
                assign agu2_oh = f_first_oh(c_agu2);
            end
            else begin : g_no_agu2_pick
                assign c_agu2  = {p_win_w{1'b0}};
                assign agu2_oh = {p_win_w{1'b0}};
            end

            // At most one BRU can ever be in cand_ns due to older_bru; late_oh only bit 0
            assign bru_oh  = cand_ns & win_is_ex1_bru;
            assign md_oh   = f_first_oh(c_md);
            assign late_oh = P_ENABLE_LATE_ALU ? (cand_ns & win_use_late) : {p_win_w{1'b0}};
            assign fu_pick = alu1_oh | alu2_oh | alu3_oh | agu1_oh | agu2_oh | bru_oh | md_oh | late_oh;
        end
    endgenerate

    // Pure Boolean LUT-only prefix-popcount of fu_pick[w-1:0] (ZERO CARRY4!)
    function automatic logic [3:0] f_pop3_oh(input logic [2:0] v);
        begin
            case (v)
                3'b000: f_pop3_oh = 4'b0001; // eq0
                3'b001,
                3'b010,
                3'b100: f_pop3_oh = 4'b0010; // eq1
                3'b011,
                3'b101,
                3'b110: f_pop3_oh = 4'b0100; // eq2
                default: f_pop3_oh = 4'b1000; // ge3
            endcase
        end
    endfunction

    function automatic logic [3:0] f_pop4_oh(input logic [3:0] v);
        begin
            case (v)
                4'b0000: f_pop4_oh = 4'b0001;
                4'b0001, 4'b0010, 4'b0100, 4'b1000: f_pop4_oh = 4'b0010;
                4'b0011, 4'b0101, 4'b0110, 4'b1001, 4'b1010, 4'b1100: f_pop4_oh = 4'b0100;
                default: f_pop4_oh = 4'b1000;
            endcase
        end
    endfunction

    // Combine two saturated one-hot counts {ge3, eq2, eq1, eq0}
    function automatic logic [3:0] f_comb_pop(input logic [3:0] a, input logic [3:0] b);
        logic [3:0] r;
        begin
            r[0] = a[0] && b[0];
            r[1] = (a[0] && b[1]) || (a[1] && b[0]);
            r[2] = (a[0] && b[2]) || (a[1] && b[1]) || (a[2] && b[0]);
            r[3] = !(r[0] || r[1] || r[2]);
            f_comb_pop = r;
        end
    endfunction

    always_comb begin
        logic [p_win_w-1:0] eq0_v, eq1_v, eq2_v, ge3_v;
        logic [3:0] p3_lo, p4_lo, p5, p6, p7;
        logic [3:0] p2_45, p3_46;
        eq0_v = {p_win_w{1'b0}};
        eq1_v = {p_win_w{1'b0}};
        eq2_v = {p_win_w{1'b0}};
        ge3_v = {p_win_w{1'b0}};

        // Slot 0
        eq0_v[0] = 1'b1;
        // Slot 1: fu_pick[0]
        eq0_v[1] = !fu_pick[0];
        eq1_v[1] =  fu_pick[0];
        // Slot 2: fu_pick[1:0]
        eq0_v[2] = (!fu_pick[0]) && (!fu_pick[1]);
        eq1_v[2] = fu_pick[0] ^ fu_pick[1];
        eq2_v[2] = fu_pick[0] && fu_pick[1];
        // Slot 3: fu_pick[2:0] (1 LUT3)
        p3_lo    = f_pop3_oh(fu_pick[2:0]);
        eq0_v[3] = p3_lo[0]; eq1_v[3] = p3_lo[1]; eq2_v[3] = p3_lo[2]; ge3_v[3] = p3_lo[3];

        if (p_win_w > 4) begin
            // Slot 4: fu_pick[3:0] (1 LUT4)
            p4_lo    = f_pop4_oh(fu_pick[3:0]);
            eq0_v[4] = p4_lo[0]; eq1_v[4] = p4_lo[1]; eq2_v[4] = p4_lo[2]; ge3_v[4] = p4_lo[3];

            // Slot 5: fu_pick[4:0] (1 LUT5 via p4_lo + fu_pick[4])
            p5[0] = p4_lo[0] && (!fu_pick[4]);
            p5[1] = (p4_lo[1] && (!fu_pick[4])) || (p4_lo[0] && fu_pick[4]);
            p5[2] = (p4_lo[2] && (!fu_pick[4])) || (p4_lo[1] && fu_pick[4]);
            p5[3] = p4_lo[3] || (p4_lo[2] && fu_pick[4]);
            eq0_v[5] = p5[0]; eq1_v[5] = p5[1]; eq2_v[5] = p5[2]; ge3_v[5] = p5[3];

            if (p_win_w > 6) begin
                // Slot 6: fu_pick[5:0] = p4_lo + fu_pick[5:4] (2 LUT6s)
                p2_45 = {1'b0, fu_pick[4] && fu_pick[5], fu_pick[4] ^ fu_pick[5], (!fu_pick[4]) && (!fu_pick[5])};
                p6    = f_comb_pop(p4_lo, p2_45);
                eq0_v[6] = p6[0]; eq1_v[6] = p6[1]; eq2_v[6] = p6[2]; ge3_v[6] = p6[3];
            end
            if (p_win_w > 7) begin
                // Slot 7: fu_pick[6:0] = p4_lo + fu_pick[6:4] (2 LUT6s)
                p3_46 = f_pop3_oh(fu_pick[6:4]);
                p7    = f_comb_pop(p4_lo, p3_46);
                eq0_v[7] = p7[0]; eq1_v[7] = p7[1]; eq2_v[7] = p7[2]; ge3_v[7] = p7[3];
            end
        end

        pop_eq0   = eq0_v;
        pop_eq1   = eq1_v;
        pop_eq2   = p_has_w3 ? eq2_v : {p_win_w{1'b0}};
        keep_mask = p_has_w3 ? (~ge3_v) : (eq0_v | eq1_v);
    end

    assign pick_t = fu_pick & keep_mask;

    // Expose t0..t3 for testbench issue-slot observability
    logic t0, t1, t2, t3;
    always_comb begin
        t0 = fu_pick[0] && keep_mask[0];
        t1 = fu_pick[1] && keep_mask[1];
        t2 = fu_pick[2] && keep_mask[2];
        t3 = fu_pick[3] && keep_mask[3];
    end

    // ------------------------------------------------------------------------
    // Issue Count, Age-Ordered Slots & Parallel FU Routing (No Post-Slot Swap Chain)
    // ------------------------------------------------------------------------
    logic                   iss0;
    logic                   win_is_serial_v0;
    logic                   no_flush_kill;
    logic [p_win_w-1:0]     iss_vec;
    logic [p_win_w-1:0]     pick_use;
    logic [1:0]             tot_cnt;
    logic [1:0]             iss_cnt;
    logic [p_win_w-1:0]     lane0_age_oh;
    logic [p_win_w-1:0]     lane1_age_oh;
    logic [p_win_w-1:0]     lane2_age_oh;
    logic [p_win_w-1:0]     lane_oh   [0:P_ISSUE_W-1];
    logic [p_win_idx_w-1:0] lane_slot [0:P_ISSUE_W-1];

    assign iss0             = cand0;
    assign win_is_serial_v0 = win_valid_q[0] && win_is_serial[0];
    generate
        if (p_win_w > 4) begin : g_ivec_gt4
            assign iss_vec  = {pick_t[p_win_w-1:4], t3, t2, t1, iss0};
            assign pick_use = {pick_t[p_win_w-1:4], t3, t2, t1, t0};
        end
        else begin : g_ivec_4
            assign iss_vec  = {t3, t2, t1, iss0};
            assign pick_use = {t3, t2, t1, t0};
        end
    endgenerate

    assign lane0_age_oh     = fu_pick & pop_eq0;
    assign lane1_age_oh     = fu_pick & pop_eq1;
    assign lane2_age_oh     = p_has_w3 ? (fu_pick & pop_eq2) : {p_win_w{1'b0}};

    assign tot_cnt          = (|lane2_age_oh) ? 2'd3 :
                              (|lane1_age_oh) ? 2'd2 :
                              (|lane0_age_oh) ? 2'd1 : 2'd0;
    assign iss_cnt          = (iss0 && win_is_serial_v0) ? 2'd1 : tot_cnt;

    assign no_flush_kill    = !i_flush && !i_kill_valid;
    assign o_iss_count      = no_flush_kill ? iss_cnt : 2'd0;

    generate
        if (p_has_w3) begin : g_iss_3w
            assign o_iss_valid = {no_flush_kill && iss_cnt[1] && iss_cnt[0],
                                  no_flush_kill && iss_cnt[1],
                                  no_flush_kill && (iss_cnt != 2'd0)};
        end
        else begin : g_iss_2w
            assign o_iss_valid = {no_flush_kill && iss_cnt[1],
                                  no_flush_kill && (iss_cnt != 2'd0)};
        end
    endgenerate

    // Parallel per-FU kept vectors & lane indices (computed directly from *_oh & pop_eq*)
    logic [p_win_w-1:0] alu1_kept, alu2_kept;
    logic [p_win_w-1:0] agu1_kept, agu2_kept;
    logic [p_win_w-1:0] bru_kept, md_kept, late_kept;
    logic               alu1v, alu2v, agu1v, agu2v, bru_v, md_v, late_v;
    logic               alu1_is_l0, alu1_is_l1, alu1_is_l2;
    logic               alu2_is_l1, alu2_is_l2;
    logic [1:0]         alu1s, alu2s, agu1s, agu2s, bru_s, late_s, md_s;
    logic               swap_alu_lanes;

    assign alu1_kept  = win_is_serial_v0 ? {p_win_w{1'b0}} : (alu1_oh & keep_mask);
    assign alu2_kept  = win_is_serial_v0 ? {p_win_w{1'b0}} : (alu2_oh & keep_mask);
    assign agu1_kept  = win_is_serial_v0 ? {p_win_w{1'b0}} : (agu1_oh & keep_mask);
    assign agu2_kept  = win_is_serial_v0 ? {p_win_w{1'b0}} : (agu2_oh & keep_mask);
    assign bru_kept   = win_is_serial_v0 ? {p_win_w{1'b0}} : (bru_oh  & keep_mask);
    assign md_kept    = win_is_serial_v0 ? {p_win_w{1'b0}} : (md_oh   & keep_mask);
    assign late_kept  = (P_ENABLE_LATE_ALU && (!win_is_serial_v0)) ? (late_oh & keep_mask) : {p_win_w{1'b0}};

    assign alu1v      = |alu1_kept;
    assign alu2v      = |alu2_kept;
    assign agu1v      = |agu1_kept;
    assign agu2v      = |agu2_kept;
    assign bru_v      = |bru_kept;
    assign md_v       = |md_kept;
    assign late_v     = |late_kept;

    assign alu1_is_l0 = |(alu1_kept & pop_eq0);
    assign alu1_is_l1 = |(alu1_kept & pop_eq1);
    assign alu1_is_l2 = p_has_w3 && (|(alu1_kept & pop_eq2));
    assign alu2_is_l1 = |(alu2_kept & pop_eq1);
    assign alu2_is_l2 = p_has_w3 && (|(alu2_kept & pop_eq2));

    assign alu1s      = alu1_is_l2 ? 2'd2 : alu1_is_l1 ? 2'd1 : 2'd0;
    assign alu2s      = alu2_is_l2 ? 2'd2 : 2'd1;
    assign agu1s      = (p_has_w3 && (|(agu1_kept & pop_eq2))) ? 2'd2 : (|(agu1_kept & pop_eq1)) ? 2'd1 : 2'd0;
    assign agu2s      = (p_has_w3 && (|(agu2_kept & pop_eq2))) ? 2'd2 : 2'd1;
    assign bru_s      = (p_has_w3 && (|(bru_kept  & pop_eq2))) ? 2'd2 : (|(bru_kept  & pop_eq1)) ? 2'd1 : 2'd0;
    assign md_s       = (p_has_w3 && (|(md_kept   & pop_eq2))) ? 2'd2 : (|(md_kept   & pop_eq1)) ? 2'd1 : 2'd0;
    assign late_s     = (p_has_w3 && (|(late_kept & pop_eq2))) ? 2'd2 : (|(late_kept & pop_eq1)) ? 2'd1 : 2'd0;

    // Asymmetric ALU1 swap detected in parallel with keep_mask!
    logic alu2_is_a0;
    assign alu2_is_a0     = p_alu1_asym && (|(alu2_oh & win_is_alu0_only));
    assign swap_alu_lanes = alu2_is_a0 && alu2v;

    // Pre-mux RAM pointers (row + bank) for ALU1/ALU2 and age-ordered lanes in parallel!
    rb_ptr_t alu1_ptr, alu2_ptr;
    rb_ptr_t age_ptr [0:P_ISSUE_W-1];
    rb_ptr_t lane_ptr [0:P_ISSUE_W-1];

    always_comb begin
        alu1_ptr   = '0;
        alu2_ptr   = '0;
        for (int l = 0; l < P_ISSUE_W; l = l + 1) age_ptr[l] = '0;
        for (int w = 0; w < p_win_w; w = w + 1) begin
            if (alu1_oh[w])      alu1_ptr   = alu1_ptr   | win_ptr_q[w];
            if (alu2_oh[w])      alu2_ptr   = alu2_ptr   | win_ptr_q[w];
            if (lane0_age_oh[w]) age_ptr[0] = age_ptr[0] | win_ptr_q[w];
            if (lane1_age_oh[w]) age_ptr[1] = age_ptr[1] | win_ptr_q[w];
            if (p_has_w3 && lane2_age_oh[w]) age_ptr[P_ISSUE_W-1] = age_ptr[P_ISSUE_W-1] | win_ptr_q[w];
        end
    end

    generate
        if (p_has_w3) begin : g_lane_oh_3w
            assign lane_oh[0]  = win_is_serial_v0 ? {{(p_win_w-1){1'b0}}, 1'b1} :
                                 (swap_alu_lanes && alu1_is_l0) ? alu2_kept : lane0_age_oh;
            assign lane_oh[1]  = win_is_serial_v0 ? {p_win_w{1'b0}} :
                                 (swap_alu_lanes && alu1_is_l1) ? alu2_kept :
                                 (swap_alu_lanes && alu2_is_l1) ? alu1_kept : lane1_age_oh;
            assign lane_oh[2]  = win_is_serial_v0 ? {p_win_w{1'b0}} :
                                 (swap_alu_lanes && alu2_is_l2) ? alu1_kept : lane2_age_oh;

            assign lane_ptr[0] = win_is_serial_v0 ? win_ptr_q[0] :
                                 (swap_alu_lanes && alu1_is_l0) ? alu2_ptr : age_ptr[0];
            assign lane_ptr[1] = win_is_serial_v0 ? '0 :
                                 (swap_alu_lanes && alu1_is_l1) ? alu2_ptr :
                                 (swap_alu_lanes && alu2_is_l1) ? alu1_ptr : age_ptr[1];
            assign lane_ptr[2] = win_is_serial_v0 ? '0 :
                                 (swap_alu_lanes && alu2_is_l2) ? alu1_ptr : age_ptr[2];
        end
        else begin : g_lane_oh_2w
            assign lane_oh[0]  = win_is_serial_v0 ? {{(p_win_w-1){1'b0}}, 1'b1} :
                                 (swap_alu_lanes && alu1_is_l0) ? alu2_kept : lane0_age_oh;
            assign lane_oh[1]  = win_is_serial_v0 ? {p_win_w{1'b0}} :
                                 (swap_alu_lanes && alu2_is_l1) ? alu1_kept : lane1_age_oh;

            assign lane_ptr[0] = win_is_serial_v0 ? win_ptr_q[0] :
                                 (swap_alu_lanes && alu1_is_l0) ? alu2_ptr : age_ptr[0];
            assign lane_ptr[1] = win_is_serial_v0 ? '0 :
                                 (swap_alu_lanes && alu2_is_l1) ? alu1_ptr : age_ptr[1];
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Issue Lane UOP RAM Read + Direct FF-Cached Tag / From-ROB / EX1 Bypass
    // ------------------------------------------------------------------------
    generate
        for (g_i = 0; g_i < P_ISSUE_W; g_i = g_i + 1) begin : g_lane_rd
            logic [p_win_idx_w-1:0] sl;
            logic [p_row_w-1:0]     l_row;
            logic [1:0]             l_bnk;
            logic [p_ram_uop_w-1:0] raw_ram_uop;
            logic [P_TAG_W-1:0]     l_r1t, l_r2t;
            logic                   l_r1_rob, l_r2_rob;
            logic [2:0]             l_r1_byp, l_r2_byp;

            assign sl             = f_oh_to_idx(lane_oh[g_i]);
            assign lane_slot[g_i] = sl;
            assign l_row          = lane_ptr[g_i].row;
            assign l_bnk          = lane_ptr[g_i].bank;
            assign l_r1t    = win_rs1_tag_q[sl];
            assign l_r2t    = win_rs2_tag_q[sl];
            assign l_r1_rob = win_r1_rob_q[sl];
            assign l_r2_rob = win_r2_rob_q[sl];
            assign l_r1_byp = win_r1_byp[sl];
            assign l_r2_byp = win_r2_byp[sl];

            assign lane_rd_row[g_i] = l_row;

            if (p_has_w3) begin : g_rd_3b
                assign raw_ram_uop = (l_bnk == 2'd2) ? lane_rd_uop_b[2][g_i] :
                                     (l_bnk == 2'd1) ? lane_rd_uop_b[1][g_i] :
                                                       lane_rd_uop_b[0][g_i];
            end
            else begin : g_rd_2b
                assign raw_ram_uop = l_bnk[0] ? lane_rd_uop_b[1][g_i] : lane_rd_uop_b[0][g_i];
                logic unused_bnk_hi;
                assign unused_bnk_hi = l_bnk[1];
            end

            if (p_pack_uop) begin : g_rd_unpack
                assign o_iss_uop[g_i*P_UOP_W +: P_UOP_W] = f_unpack_uop(raw_ram_uop);
            end
            else if (p_compact_strip) begin : g_rd_reconstruct
                assign o_iss_uop[g_i*P_UOP_W +: P_UOP_W] = {
                    raw_ram_uop[p_ram_uop_w-1:2],
                    win_is_late_ok[sl],
                    win_is_muldiv[sl],
                    win_is_load[sl],
                    win_is_amo[sl],
                    win_is_store[sl],
                    win_is_agu[sl],
                    win_is_alu[sl],
                    win_is_bru[sl],
                    win_is_serial[sl],
                    raw_ram_uop[1:0]
                };
            end
            else begin : g_rd_direct
                assign o_iss_uop[g_i*P_UOP_W +: P_UOP_W] = raw_ram_uop;
            end

            assign o_iss_tag[g_i*P_TAG_W +: P_TAG_W]     = l_row[P_TAG_W-1:0];
            assign o_iss_rs1_tag[g_i*P_TAG_W +: P_TAG_W] = l_r1t;
            assign o_iss_rs2_tag[g_i*P_TAG_W +: P_TAG_W] = l_r2t;
            assign o_iss_rs1_from_rob[g_i]               = l_r1_rob;
            assign o_iss_rs2_from_rob[g_i]               = l_r2_rob;
            assign o_iss_rs1_ex1_byp[g_i*3 +: 3]         = l_r1_byp;
            assign o_iss_rs2_ex1_byp[g_i*3 +: 3]         = l_r2_byp;
        end
    endgenerate

    assign o_alu_valid[0]  = no_flush_kill && i_alu_ready[0] && alu1v;
    assign o_alu_slot[1:0] = alu1s;
    generate
        if (P_NUM_ALU >= 2) begin : g_alu1_out
            assign o_alu_valid[1]  = no_flush_kill && i_alu_ready[1] && (i_alu_ready[0] ? alu2v : alu1v);
            assign o_alu_slot[3:2] = i_alu_ready[0] ? alu2s : alu1s;
        end
    endgenerate

    assign o_agu_valid[0]  = no_flush_kill && i_agu_ready[0] && agu1v;
    assign o_agu_slot[1:0] = agu1s;
    generate
        if (P_NUM_AGU >= 2) begin : g_agu1_out
            assign o_agu_valid[1]  = no_flush_kill && i_agu_ready[1] && (i_agu_ready[0] ? agu2v : agu1v);
            assign o_agu_slot[3:2] = i_agu_ready[0] ? agu2s : agu1s;
        end
    endgenerate

    assign o_bru_valid      = no_flush_kill && bru_v;
    assign o_bru_slot       = bru_s;
    assign o_late_valid     = P_ENABLE_LATE_ALU ? (no_flush_kill && late_v) : 1'b0;
    assign o_late_slot      = P_ENABLE_LATE_ALU ? late_s : 2'd0;
    assign o_late_use_ld0_a = P_ENABLE_LATE_ALU ? (|(pick_use & win_use_late & win_r1_ewk0)) : 1'b0;
    assign o_late_use_ld1_a = P_ENABLE_LATE_ALU ? (|(pick_use & win_use_late & win_r1_ewk1)) : 1'b0;
    assign o_late_use_ld0_b = P_ENABLE_LATE_ALU ? (|(pick_use & win_use_late & win_r2_ewk0)) : 1'b0;
    assign o_late_use_ld1_b = P_ENABLE_LATE_ALU ? (|(pick_use & win_use_late & win_r2_ewk1)) : 1'b0;
    assign o_muldiv_valid   = no_flush_kill && md_v;
    assign o_muldiv_slot    = md_s;
    assign o_csrsys_valid   = no_flush_kill && iss0 && win_is_serial[0];

    // ------------------------------------------------------------------------
    // Active Window Compaction (Thermometer Shift-Down + FIFO/Enq Refill)
    // & Active-Window-Only Partial Rollback
    // ------------------------------------------------------------------------
    rb_ptr_t              refill_ptr     [0:P_ISSUE_W-1];
    logic [p_cls_w-1:0]   refill_cls     [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]   refill_rs1_tag [0:P_ISSUE_W-1];
    logic [P_TAG_W-1:0]   refill_rs2_tag [0:P_ISSUE_W-1];
    logic [P_ISSUE_W-1:0] refill_r1_rdy;
    logic [P_ISSUE_W-1:0] refill_r2_rdy;
    logic [P_ISSUE_W-1:0] refill_r1_rob;
    logic [P_ISSUE_W-1:0] refill_r2_rob;

    generate
        if (p_has_w3) begin : g_ref_3w
            logic [1:0] fc_cap;
            assign fc_cap = (fifo_cnt_q >= P_CNT_W'(3)) ? 2'd3 : fifo_cnt_q[1:0];

            assign refill_ptr[0]     = (fc_cap != 2'd0) ? fifo_pop_ptr[0] : enq_ptr[0];
            assign refill_cls[0]     = (fc_cap != 2'd0) ? fpop_cls[0]     : enq_uop_cls[0];
            assign refill_rs1_tag[0] = (fc_cap != 2'd0) ? fpop_rs1_tag[0] : enq_rs1_tag[0];
            assign refill_rs2_tag[0] = (fc_cap != 2'd0) ? fpop_rs2_tag[0] : enq_rs2_tag[0];
            assign refill_r1_rdy[0]  = (fc_cap != 2'd0) ? fpop_r1_rdy[0]  : enq_r1_rdy_now[0];
            assign refill_r2_rdy[0]  = (fc_cap != 2'd0) ? fpop_r2_rdy[0]  : enq_r2_rdy_now[0];
            assign refill_r1_rob[0]  = (fc_cap != 2'd0) ? fpop_r1_rob[0]  : enq_r1_rob_nxt[0];
            assign refill_r2_rob[0]  = (fc_cap != 2'd0) ? fpop_r2_rob[0]  : enq_r2_rob_nxt[0];

            assign refill_ptr[1]     = fc_cap[1] ? fifo_pop_ptr[1] : fc_cap[0] ? enq_ptr[0]        : enq_ptr[1];
            assign refill_cls[1]     = fc_cap[1] ? fpop_cls[1]     : fc_cap[0] ? enq_uop_cls[0]    : enq_uop_cls[1];
            assign refill_rs1_tag[1] = fc_cap[1] ? fpop_rs1_tag[1] : fc_cap[0] ? enq_rs1_tag[0]    : enq_rs1_tag[1];
            assign refill_rs2_tag[1] = fc_cap[1] ? fpop_rs2_tag[1] : fc_cap[0] ? enq_rs2_tag[0]    : enq_rs2_tag[1];
            assign refill_r1_rdy[1]  = fc_cap[1] ? fpop_r1_rdy[1]  : fc_cap[0] ? enq_r1_rdy_now[0] : enq_r1_rdy_now[1];
            assign refill_r2_rdy[1]  = fc_cap[1] ? fpop_r2_rdy[1]  : fc_cap[0] ? enq_r2_rdy_now[0] : enq_r2_rdy_now[1];
            assign refill_r1_rob[1]  = fc_cap[1] ? fpop_r1_rob[1]  : fc_cap[0] ? enq_r1_rob_nxt[0] : enq_r1_rob_nxt[1];
            assign refill_r2_rob[1]  = fc_cap[1] ? fpop_r2_rob[1]  : fc_cap[0] ? enq_r2_rob_nxt[0] : enq_r2_rob_nxt[1];

            always_comb begin
                unique case (fc_cap)
                    2'd0: begin
                        refill_ptr[2]     = enq_ptr[2];
                        refill_cls[2]     = enq_uop_cls[2];
                        refill_rs1_tag[2] = enq_rs1_tag[2];
                        refill_rs2_tag[2] = enq_rs2_tag[2];
                        refill_r1_rdy[2]  = enq_r1_rdy_now[2];
                        refill_r2_rdy[2]  = enq_r2_rdy_now[2];
                        refill_r1_rob[2]  = enq_r1_rob_nxt[2];
                        refill_r2_rob[2]  = enq_r2_rob_nxt[2];
                    end
                    2'd1: begin
                        refill_ptr[2]     = enq_ptr[1];
                        refill_cls[2]     = enq_uop_cls[1];
                        refill_rs1_tag[2] = enq_rs1_tag[1];
                        refill_rs2_tag[2] = enq_rs2_tag[1];
                        refill_r1_rdy[2]  = enq_r1_rdy_now[1];
                        refill_r2_rdy[2]  = enq_r2_rdy_now[1];
                        refill_r1_rob[2]  = enq_r1_rob_nxt[1];
                        refill_r2_rob[2]  = enq_r2_rob_nxt[1];
                    end
                    2'd2: begin
                        refill_ptr[2]     = enq_ptr[0];
                        refill_cls[2]     = enq_uop_cls[0];
                        refill_rs1_tag[2] = enq_rs1_tag[0];
                        refill_rs2_tag[2] = enq_rs2_tag[0];
                        refill_r1_rdy[2]  = enq_r1_rdy_now[0];
                        refill_r2_rdy[2]  = enq_r2_rdy_now[0];
                        refill_r1_rob[2]  = enq_r1_rob_nxt[0];
                        refill_r2_rob[2]  = enq_r2_rob_nxt[0];
                    end
                    2'd3: begin
                        refill_ptr[2]     = fifo_pop_ptr[2];
                        refill_cls[2]     = fpop_cls[2];
                        refill_rs1_tag[2] = fpop_rs1_tag[2];
                        refill_rs2_tag[2] = fpop_rs2_tag[2];
                        refill_r1_rdy[2]  = fpop_r1_rdy[2];
                        refill_r2_rdy[2]  = fpop_r2_rdy[2];
                        refill_r1_rob[2]  = fpop_r1_rob[2];
                        refill_r2_rob[2]  = fpop_r2_rob[2];
                    end
                endcase
            end
        end
        else begin : g_ref_2w
            assign refill_ptr[0]     = (fifo_cnt_q >= P_CNT_W'(1)) ? fifo_pop_ptr[0] : enq_ptr[0];
            assign refill_cls[0]     = (fifo_cnt_q >= P_CNT_W'(1)) ? fpop_cls[0]     : enq_uop_cls[0];
            assign refill_rs1_tag[0] = (fifo_cnt_q >= P_CNT_W'(1)) ? fpop_rs1_tag[0] : enq_rs1_tag[0];
            assign refill_rs2_tag[0] = (fifo_cnt_q >= P_CNT_W'(1)) ? fpop_rs2_tag[0] : enq_rs2_tag[0];
            assign refill_r1_rdy[0]  = (fifo_cnt_q >= P_CNT_W'(1)) ? fpop_r1_rdy[0]  : enq_r1_rdy_now[0];
            assign refill_r2_rdy[0]  = (fifo_cnt_q >= P_CNT_W'(1)) ? fpop_r2_rdy[0]  : enq_r2_rdy_now[0];
            assign refill_r1_rob[0]  = (fifo_cnt_q >= P_CNT_W'(1)) ? fpop_r1_rob[0]  : enq_r1_rob_nxt[0];
            assign refill_r2_rob[0]  = (fifo_cnt_q >= P_CNT_W'(1)) ? fpop_r2_rob[0]  : enq_r2_rob_nxt[0];

            assign refill_ptr[1]     = (fifo_cnt_q >= P_CNT_W'(2)) ? fifo_pop_ptr[1] :
                                       (fifo_cnt_q == P_CNT_W'(1)) ? enq_ptr[0]      : enq_ptr[1];
            assign refill_cls[1]     = (fifo_cnt_q >= P_CNT_W'(2)) ? fpop_cls[1]     :
                                       (fifo_cnt_q == P_CNT_W'(1)) ? enq_uop_cls[0]  : enq_uop_cls[1];
            assign refill_rs1_tag[1] = (fifo_cnt_q >= P_CNT_W'(2)) ? fpop_rs1_tag[1] :
                                       (fifo_cnt_q == P_CNT_W'(1)) ? enq_rs1_tag[0]  : enq_rs1_tag[1];
            assign refill_rs2_tag[1] = (fifo_cnt_q >= P_CNT_W'(2)) ? fpop_rs2_tag[1] :
                                       (fifo_cnt_q == P_CNT_W'(1)) ? enq_rs2_tag[0]  : enq_rs2_tag[1];
            assign refill_r1_rdy[1]  = (fifo_cnt_q >= P_CNT_W'(2)) ? fpop_r1_rdy[1]  :
                                       (fifo_cnt_q == P_CNT_W'(1)) ? enq_r1_rdy_now[0] : enq_r1_rdy_now[1];
            assign refill_r2_rdy[1]  = (fifo_cnt_q >= P_CNT_W'(2)) ? fpop_r2_rdy[1]  :
                                       (fifo_cnt_q == P_CNT_W'(1)) ? enq_r2_rdy_now[0] : enq_r2_rdy_now[1];
            assign refill_r1_rob[1]  = (fifo_cnt_q >= P_CNT_W'(2)) ? fpop_r1_rob[1]  :
                                       (fifo_cnt_q == P_CNT_W'(1)) ? enq_r1_rob_nxt[0] : enq_r1_rob_nxt[1];
            assign refill_r2_rob[1]  = (fifo_cnt_q >= P_CNT_W'(2)) ? fpop_r2_rob[1]  :
                                       (fifo_cnt_q == P_CNT_W'(1)) ? enq_r2_rob_nxt[0] : enq_r2_rob_nxt[1];
        end
    endgenerate

    logic [p_win_cnt_w-1:0] win_surv_c [0:3];
    logic [1:0]             fill_c     [0:3];
    logic [p_win_cnt_w-1:0] win_norm_c [0:3];
    logic [P_CNT_W-1:0]     avail_total;
    logic [1:0]             av_cap;
    logic [p_win_cnt_w-1:0] win_surv_cnt;
    logic [1:0]             fill_cnt;
    logic [p_win_cnt_w-1:0] win_norm_cnt;

    assign avail_total = fifo_cnt_q + {{(P_CNT_W - 2){1'b0}}, enq_cnt_raw};
    assign av_cap      = (avail_total >= P_CNT_W'(P_ISSUE_W)) ? 2'(P_ISSUE_W) : avail_total[1:0];

    generate
        for (g_i = 0; g_i < 4; g_i = g_i + 1) begin : g_spec_cnt
            logic [p_win_cnt_w-1:0] ws;
            logic [1:0]             sp_cap;
            assign win_surv_c[g_i] = win_cnt_q - p_win_cnt_w'(g_i);
            assign ws              = p_win_cnt_w'(p_win_w) - win_surv_c[g_i];
            assign sp_cap          = (ws >= p_win_cnt_w'(P_ISSUE_W)) ? 2'(P_ISSUE_W) : ws[1:0];
            assign fill_c[g_i]     = (sp_cap < av_cap) ? sp_cap : av_cap;
            assign win_norm_c[g_i] = win_surv_c[g_i] + {{(p_win_cnt_w - 2){1'b0}}, fill_c[g_i]};
        end
    endgenerate

    assign win_surv_cnt = win_surv_c[iss_cnt];
    assign fill_cnt     = fill_c[iss_cnt];
    assign win_norm_cnt = win_norm_c[iss_cnt];

    rb_ptr_t                win_norm_nxt     [0:p_win_w-1];
    logic [p_cls_w-1:0]     win_cls_norm_nxt [0:p_win_w-1];
    logic [P_TAG_W-1:0]     win_r1t_norm_nxt [0:p_win_w-1];
    logic [P_TAG_W-1:0]     win_r2t_norm_nxt [0:p_win_w-1];
    logic [p_win_w-1:0]     win_r1_norm_nxt;
    logic [p_win_w-1:0]     win_r2_norm_nxt;
    logic [p_win_w-1:0]     win_r1_rob_norm_nxt;
    logic [p_win_w-1:0]     win_r2_rob_norm_nxt;
    logic [p_win_w-1:0]     win_norm_v;

    generate
        for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_win_compact
            rb_ptr_t                comp_src;
            rb_ptr_t                ref_src;
            logic [p_cls_w-1:0]     comp_cls, ref_cls;
            logic [P_TAG_W-1:0]     comp_r1t, comp_r2t, ref_r1t, ref_r2t;
            logic                   comp_r1, comp_r2, comp_r1_rob, comp_r2_rob;
            logic                   ref_r1, ref_r2, ref_r1_rob, ref_r2_rob;
            logic                   take_ref;
            logic [p_win_cnt_w-1:0] ref_off;
            logic                   ge0, ge1, ge2;

            if (g_i + 1 < p_win_w) begin : g_ge0_on
                assign ge0 = win_is_serial_v0 ? iss0 : (!pop_eq0[g_i + 1]);
            end
            else begin : g_ge0_off
                assign ge0 = 1'b0;
            end
            if (g_i + 2 < p_win_w) begin : g_ge1_on
                assign ge1 = win_is_serial_v0 ? 1'b0 : (!(pop_eq0[g_i + 2] || pop_eq1[g_i + 2]));
            end
            else begin : g_ge1_off
                assign ge1 = 1'b0;
            end
            if (p_has_w3 && (g_i + 3 < p_win_w)) begin : g_ge2_3w
                assign ge2 = win_is_serial_v0 ? 1'b0 : (!keep_mask[g_i + 3]);
            end
            else begin : g_ge2_2w
                assign ge2 = 1'b0;
            end

            localparam int p_s1 = (g_i + 1 < p_win_w) ? (g_i + 1) : g_i;
            localparam int p_s2 = (g_i + 2 < p_win_w) ? (g_i + 2) : g_i;
            localparam int p_s3 = (g_i + 3 < p_win_w) ? (g_i + 3) : g_i;
            logic [1:0] comp_shift;
            assign comp_shift = ge2 ? 2'd3 : ge1 ? 2'd2 : ge0 ? 2'd1 : 2'd0;

            always_comb begin
                comp_src    = win_ptr_q[g_i];
                comp_cls    = win_cls_q[g_i];
                comp_r1t    = win_rs1_tag_q[g_i];
                comp_r2t    = win_rs2_tag_q[g_i];
                comp_r1     = win_r1_rdy_eff[g_i];
                comp_r2     = win_r2_rdy_eff[g_i];
                comp_r1_rob = win_r1_rob_eff[g_i];
                comp_r2_rob = win_r2_rob_eff[g_i];
                unique case (comp_shift)
                    2'd0: begin
                        comp_src    = win_ptr_q[g_i];
                        comp_cls    = win_cls_q[g_i];
                        comp_r1t    = win_rs1_tag_q[g_i];
                        comp_r2t    = win_rs2_tag_q[g_i];
                        comp_r1     = win_r1_rdy_eff[g_i];
                        comp_r2     = win_r2_rdy_eff[g_i];
                        comp_r1_rob = win_r1_rob_eff[g_i];
                        comp_r2_rob = win_r2_rob_eff[g_i];
                    end
                    2'd1: begin
                        comp_src    = win_ptr_q[p_s1];
                        comp_cls    = win_cls_q[p_s1];
                        comp_r1t    = win_rs1_tag_q[p_s1];
                        comp_r2t    = win_rs2_tag_q[p_s1];
                        comp_r1     = win_r1_rdy_eff[p_s1];
                        comp_r2     = win_r2_rdy_eff[p_s1];
                        comp_r1_rob = win_r1_rob_eff[p_s1];
                        comp_r2_rob = win_r2_rob_eff[p_s1];
                    end
                    2'd2: begin
                        comp_src    = win_ptr_q[p_s2];
                        comp_cls    = win_cls_q[p_s2];
                        comp_r1t    = win_rs1_tag_q[p_s2];
                        comp_r2t    = win_rs2_tag_q[p_s2];
                        comp_r1     = win_r1_rdy_eff[p_s2];
                        comp_r2     = win_r2_rdy_eff[p_s2];
                        comp_r1_rob = win_r1_rob_eff[p_s2];
                        comp_r2_rob = win_r2_rob_eff[p_s2];
                    end
                    2'd3: begin
                        comp_src    = win_ptr_q[p_s3];
                        comp_cls    = win_cls_q[p_s3];
                        comp_r1t    = win_rs1_tag_q[p_s3];
                        comp_r2t    = win_rs2_tag_q[p_s3];
                        comp_r1     = win_r1_rdy_eff[p_s3];
                        comp_r2     = win_r2_rdy_eff[p_s3];
                        comp_r1_rob = win_r1_rob_eff[p_s3];
                        comp_r2_rob = win_r2_rob_eff[p_s3];
                    end
                endcase
            end

            assign take_ref = (p_win_cnt_w'(g_i) >= win_surv_cnt);
            assign ref_off  = p_win_cnt_w'(g_i) - win_surv_cnt;

            if (g_i == 0) begin : g_ref_sel0
                assign ref_src    = refill_ptr[0];
                assign ref_cls    = refill_cls[0];
                assign ref_r1t    = refill_rs1_tag[0];
                assign ref_r2t    = refill_rs2_tag[0];
                assign ref_r1     = refill_r1_rdy[0];
                assign ref_r2     = refill_r2_rdy[0];
                assign ref_r1_rob = refill_r1_rob[0];
                assign ref_r2_rob = refill_r2_rob[0];
                logic unused_ref_off0;
                assign unused_ref_off0 = ^ref_off;
            end
            else if (g_i == 1) begin : g_ref_sel1
                assign ref_src    = ref_off[0] ? refill_ptr[1]     : refill_ptr[0];
                assign ref_cls    = ref_off[0] ? refill_cls[1]     : refill_cls[0];
                assign ref_r1t    = ref_off[0] ? refill_rs1_tag[1] : refill_rs1_tag[0];
                assign ref_r2t    = ref_off[0] ? refill_rs2_tag[1] : refill_rs2_tag[0];
                assign ref_r1     = ref_off[0] ? refill_r1_rdy[1]  : refill_r1_rdy[0];
                assign ref_r2     = ref_off[0] ? refill_r2_rdy[1]  : refill_r2_rdy[0];
                assign ref_r1_rob = ref_off[0] ? refill_r1_rob[1]  : refill_r1_rob[0];
                assign ref_r2_rob = ref_off[0] ? refill_r2_rob[1]  : refill_r2_rob[0];
            end
            else if (p_has_w3) begin : g_ref_sel3
                assign ref_src    = (ref_off[1:0] == 2'd2) ? refill_ptr[2]     : (ref_off[1:0] == 2'd1) ? refill_ptr[1]     : refill_ptr[0];
                assign ref_cls    = (ref_off[1:0] == 2'd2) ? refill_cls[2]     : (ref_off[1:0] == 2'd1) ? refill_cls[1]     : refill_cls[0];
                assign ref_r1t    = (ref_off[1:0] == 2'd2) ? refill_rs1_tag[2] : (ref_off[1:0] == 2'd1) ? refill_rs1_tag[1] : refill_rs1_tag[0];
                assign ref_r2t    = (ref_off[1:0] == 2'd2) ? refill_rs2_tag[2] : (ref_off[1:0] == 2'd1) ? refill_rs2_tag[1] : refill_rs2_tag[0];
                assign ref_r1     = (ref_off[1:0] == 2'd2) ? refill_r1_rdy[2]  : (ref_off[1:0] == 2'd1) ? refill_r1_rdy[1]  : refill_r1_rdy[0];
                assign ref_r2     = (ref_off[1:0] == 2'd2) ? refill_r2_rdy[2]  : (ref_off[1:0] == 2'd1) ? refill_r2_rdy[1]  : refill_r2_rdy[0];
                assign ref_r1_rob = (ref_off[1:0] == 2'd2) ? refill_r1_rob[2]  : (ref_off[1:0] == 2'd1) ? refill_r1_rob[1]  : refill_r1_rob[0];
                assign ref_r2_rob = (ref_off[1:0] == 2'd2) ? refill_r2_rob[2]  : (ref_off[1:0] == 2'd1) ? refill_r2_rob[1]  : refill_r2_rob[0];
            end
            else begin : g_ref_sel2
                assign ref_src    = ref_off[0] ? refill_ptr[1]     : refill_ptr[0];
                assign ref_cls    = ref_off[0] ? refill_cls[1]     : refill_cls[0];
                assign ref_r1t    = ref_off[0] ? refill_rs1_tag[1] : refill_rs1_tag[0];
                assign ref_r2t    = ref_off[0] ? refill_rs2_tag[1] : refill_rs2_tag[0];
                assign ref_r1     = ref_off[0] ? refill_r1_rdy[1]  : refill_r1_rdy[0];
                assign ref_r2     = ref_off[0] ? refill_r2_rdy[1]  : refill_r2_rdy[0];
                assign ref_r1_rob = ref_off[0] ? refill_r1_rob[1]  : refill_r1_rob[0];
                assign ref_r2_rob = ref_off[0] ? refill_r2_rob[1]  : refill_r2_rob[0];
            end

            assign win_norm_nxt[g_i]        = take_ref ? ref_src    : comp_src;
            assign win_cls_norm_nxt[g_i]    = take_ref ? ref_cls    : comp_cls;
            assign win_r1t_norm_nxt[g_i]    = take_ref ? ref_r1t    : comp_r1t;
            assign win_r2t_norm_nxt[g_i]    = take_ref ? ref_r2t    : comp_r2t;
            assign win_r1_norm_nxt[g_i]     = take_ref ? ref_r1     : comp_r1;
            assign win_r2_norm_nxt[g_i]     = take_ref ? ref_r2     : comp_r2;
            assign win_r1_rob_norm_nxt[g_i] = take_ref ? ref_r1_rob : comp_r1_rob;
            assign win_r2_rob_norm_nxt[g_i] = take_ref ? ref_r2_rob : comp_r2_rob;
            assign win_norm_v[g_i]          = (p_win_cnt_w'(g_i) < win_norm_cnt);
        end
    endgenerate

    // Partial Rollback: Active-Window-only kill check directly on win_ptr_q[w].row (== rob_tag)
    logic [p_win_w-1:0]     win_surv_kill;
    logic [p_win_cnt_w-1:0] surv_win_cnt;

    generate
        for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_win_kill
            assign win_surv_kill[g_i] = win_valid_q[g_i] && (!i_kill_tag_mask[win_ptr_q[g_i].row[P_TAG_W-1:0]]);
        end
    endgenerate

    always_comb begin
        surv_win_cnt = p_win_zero;
        for (int w = 0; w < p_win_w; w = w + 1) begin
            if (win_surv_kill[w]) begin
                surv_win_cnt = p_win_cnt_w'(w + 1);
            end
        end
    end

    // ------------------------------------------------------------------------
    // Next-State Pointers & Exact Live Occupancy (ZERO circular span logic!)
    // ------------------------------------------------------------------------
    frb_ptr_t               ftail_nxt;
    frb_ptr_t               fhead_nxt;
    logic [P_CNT_W-1:0]     fifo_cnt_nxt;
    logic [p_win_cnt_w-1:0] win_cnt_nxt;
    logic [p_win_w-1:0]     win_valid_nxt;
    logic [P_CNT_W-1:0]     live_nxt;
    logic [2:0]             enq_room_nxt;

    frb_ptr_t           fhead_c    [0:3];
    logic [P_CNT_W-1:0] fifo_cnt_c [0:3];
    logic [P_CNT_W-1:0] live_c     [0:3];
    logic [2:0]         enq_room_c [0:3];
    logic [P_CNT_W-1:0] live_plus_enq;
    logic [2:0]         enq_room_kill;

    assign live_plus_enq = live_cnt_q + {{(P_CNT_W - 2){1'b0}}, enq_cnt_raw};
    generate
        if (p_win_w <= (P_ICQ_DEPTH - 3)) begin : g_erk_const
            assign enq_room_kill = {p_has_w3, 2'b11};
        end
        else begin : g_erk_cmp
            logic [P_CNT_W-1:0] surv_ext;
            assign surv_ext      = {{(P_CNT_W - p_win_cnt_w){1'b0}}, surv_win_cnt};
            assign enq_room_kill = {
                p_has_w3 ? (surv_ext <= P_CNT_W'(P_ICQ_DEPTH - 3)) : 1'b0,
                (surv_ext <= P_CNT_W'(P_ICQ_DEPTH - 2)),
                (surv_ext <= P_CNT_W'(P_ICQ_DEPTH - 1))
            };
        end
    endgenerate

    generate
        for (g_i = 0; g_i < 4; g_i = g_i + 1) begin : g_spec_ns
            assign fhead_c[g_i]    = f_frb_add3(fhead_q, fill_c[g_i]);
            assign fifo_cnt_c[g_i] = avail_total - {{(P_CNT_W - 2){1'b0}}, fill_c[g_i]};
            assign live_c[g_i]     = live_plus_enq - P_CNT_W'(g_i);
            assign enq_room_c[g_i] = {
                p_has_w3 ? (live_c[g_i] <= P_CNT_W'(P_ICQ_DEPTH - 3)) : 1'b0,
                (live_c[g_i] <= P_CNT_W'(P_ICQ_DEPTH - 2)),
                (live_c[g_i] <= P_CNT_W'(P_ICQ_DEPTH - 1))
            };
        end
    endgenerate

    assign ftail_nxt     = i_kill_valid ? '0 : f_frb_add3(ftail_q, enq_cnt_raw);
    assign fhead_nxt     = i_kill_valid ? '0 : fhead_c[iss_cnt];
    assign fifo_cnt_nxt  = i_kill_valid ? p_cnt_zero : fifo_cnt_c[iss_cnt];

    assign win_cnt_nxt   = i_kill_valid ? surv_win_cnt  : win_norm_cnt;
    assign win_valid_nxt = i_kill_valid ? win_surv_kill : win_norm_v;
    assign live_nxt      = i_kill_valid ? {{(P_CNT_W - p_win_cnt_w){1'b0}}, surv_win_cnt}
                                        : live_c[iss_cnt];
    assign enq_room_nxt  = i_kill_valid ? enq_room_kill : enq_room_c[iss_cnt];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ftail_q     <= '0;
            fhead_q     <= '0;
            fifo_cnt_q  <= p_cnt_zero;
            live_cnt_q  <= p_cnt_zero;
            occ_q       <= p_cnt_zero;
            enq_room_q  <= {p_has_w3, 2'b11};
            win_valid_q <= {p_win_w{1'b0}};
            win_cnt_q   <= p_win_zero;
        end
        else if (i_flush) begin
            ftail_q     <= '0;
            fhead_q     <= '0;
            fifo_cnt_q  <= p_cnt_zero;
            live_cnt_q  <= p_cnt_zero;
            occ_q       <= p_cnt_zero;
            enq_room_q  <= {p_has_w3, 2'b11};
            win_valid_q <= {p_win_w{1'b0}};
            win_cnt_q   <= p_win_zero;
        end
        else begin
            ftail_q     <= ftail_nxt;
            fhead_q     <= fhead_nxt;
            fifo_cnt_q  <= fifo_cnt_nxt;
            live_cnt_q  <= live_nxt;
            occ_q       <= live_nxt;
            enq_room_q  <= enq_room_nxt;
            win_valid_q <= win_valid_nxt;
            win_cnt_q   <= win_cnt_nxt;
        end
    end

    always_ff @(posedge clk) begin
        if (!i_kill_valid) begin
            for (int w = 0; w < p_win_w; w = w + 1) begin
                win_ptr_q[w]     <= win_norm_nxt[w];
                win_cls_q[w]     <= win_cls_norm_nxt[w];
                win_rs1_tag_q[w] <= win_r1t_norm_nxt[w];
                win_rs2_tag_q[w] <= win_r2t_norm_nxt[w];
            end
            win_r1_rdy_q <= win_r1_norm_nxt;
            win_r2_rdy_q <= win_r2_norm_nxt;
            win_r1_rob_q <= win_r1_rob_norm_nxt;
            win_r2_rob_q <= win_r2_rob_norm_nxt;
        end
        else begin
            win_r1_rdy_q <= win_r1_rdy_eff;
            win_r2_rdy_q <= win_r2_rdy_eff;
            win_r1_rob_q <= win_r1_rob_eff;
            win_r2_rob_q <= win_r2_rob_eff;
        end
    end

    logic unused_misc;
    assign unused_misc = (^iss_vec) ^ (^i_ret_valid) ^ (^i_ret_tag)
                       ^ i_early_wk0_valid ^ (^i_early_wk0_tag)
                       ^ i_early_wk1_valid ^ (^i_early_wk1_tag)
                       ^ i_late_alu_ready ^ i_late_bru_ready
                       ^ i_ex1_wk0_valid ^ (^i_ex1_wk0_tag)
                       ^ i_ex1_wk1_valid ^ (^i_ex1_wk1_tag)
                       ^ i_ex1_wk2_valid ^ (^i_ex1_wk2_tag)
                       ^ (^i_kill_tag_mask)
                       ^ (^lane_slot[0]) ^ t0 ^ t1 ^ t2 ^ t3;

endmodule

`default_nettype wire
