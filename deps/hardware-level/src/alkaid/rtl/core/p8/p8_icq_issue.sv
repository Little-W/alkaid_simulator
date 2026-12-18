`default_nettype none

// ============================================================================
// Module: p8_icq_issue
// Description: Ultra-Compact Direct-Lane 32-Row Banked-RAM + 7-Bit Pointer
//              Compacted 8-Slot Active Window Issue / Control Queue (ICQ)
//              for the 2-wide or 3-wide superscalar P8 pipeline (pure RTL,
//              0 synthesis pragmas).
//              - Direct-Lane 32-row Banked RAM32M: enqueue lane k ALWAYS writes
//                directly to Bank k (ZERO 3:1 write muxes on 191b uop & 23b
//                meta & 17b tags!). Because P_ROB_DEPTH=32 and b_tail_q[b]
//                rolls back on i_kill_valid, a 32-row bank can never wrap onto
//                a live entry -> occ_q == live_cnt_q!
//              - Compacted age-ordered Active Window (p_win_w = 8 for 3W,
//                4 for 2W) shifting ONLY 7-bit (row[4:0], bank[1:0]) pointers
//                via exact thermometer comparators on iss_slot[0..2].
//              - Shared 32-bit Wakeup, Retire-Epoch & Enqueue bitmasks.
//              - Scoped Late-ALU (p_late_win_w = 1) and Late-ALU EX1 wakeup
//                (p_ex1_wk2_w = 2) with full 8-slot ALU0/ALU1 EX1 bypass.
//              - Active-Window-only partial rollback on i_kill_valid.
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

    // Compact per-entry window metadata stored in Distributed RAM (13b when P_TAG_W=5, LATE_ALU=0)
    typedef struct packed {
        logic [p_cls_w-1:0] cls;
        logic [P_TAG_W-1:0] rs1_tag;
        logic [P_TAG_W-1:0] rs2_tag;
    } icq_meta_t;

    // Compact FIFO-pop readiness metadata (14b when P_TAG_W=5)
    typedef struct packed {
        logic [P_TAG_W-1:0] rs1_tag;
        logic [P_TAG_W-1:0] rs2_tag;
        logic               rs1_epoch;
        logic               rs2_epoch;
        logic               rs1_init_rdy;
        logic               rs2_init_rdy;
    } fpop_meta_t;

    // 7-bit Active Window pointer into Direct-Lane 32-row Banked RAM
    typedef struct packed {
        logic [p_row_w-1:0] row;
        logic [1:0]         bank;
    } rb_ptr_t;

    // 5-bit FIFO circular pointer (row + bank into 24-entry 7-bit pointer FIFO)
    typedef struct packed {
        logic [p_frow_w-1:0] row;
        logic [1:0]          bank;
    } frb_ptr_t;

    localparam int p_ram_uop_w = p_pack_uop ? $bits(icq_uop_t) : (p_compact_strip ? (P_UOP_W - 9) : P_UOP_W);
    localparam int p_meta_w    = $bits(icq_meta_t);
    localparam int p_fmeta_w   = $bits(fpop_meta_t);
    localparam int p_ptr_w     = $bits(rb_ptr_t);
    localparam int p_istags_w  = 2 * P_TAG_W + 4;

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
            // Overlay {bru_op[3:0], pred_taken} onto {is_store, is_amo, is_word_op, use_imm, is_serial}
            // for BRU uops (BRU never uses those 5 flags; non-BRU never uses bru_op/pred_taken).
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

    // ------------------------------------------------------------------------
    // Minimal FF State
    // ------------------------------------------------------------------------
    frb_ptr_t               ftail_q;
    frb_ptr_t               fhead_q;
    logic [P_CNT_W-1:0]     fifo_cnt_q;
    logic [P_CNT_W-1:0]     live_cnt_q;
    logic [P_CNT_W-1:0]     occ_q;
    logic [2:0]             enq_room_q;

    // Active Issue Window: ONLY 7-bit (row[4:0], bank[1:0]) pointers in FFs!
    logic [p_win_w-1:0]     win_valid_q;
    logic [p_win_w-1:0]     win_r1_rdy_q;
    logic [p_win_w-1:0]     win_r2_rdy_q;
    logic [p_win_cnt_w-1:0] win_cnt_q;
    rb_ptr_t                win_ptr_q [0:p_win_w-1];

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

    // Pack per-lane metadata & direct-lane 7-bit RAM pointer (ZERO write mux!)
    icq_meta_t            enq_meta  [0:P_ISSUE_W-1];
    fpop_meta_t           enq_fmeta [0:P_ISSUE_W-1];
    logic [P_ISSUE_W-1:0] enq_r1_init_rob;
    logic [P_ISSUE_W-1:0] enq_r2_init_rob;
    logic [P_ISSUE_W-1:0] enq_r1_rdy_now;
    logic [P_ISSUE_W-1:0] enq_r2_rdy_now;
    rb_ptr_t              enq_ptr   [0:P_ISSUE_W-1];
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
            assign enq_meta[g_k].cls           = enq_uop_cls[g_k];
            assign enq_meta[g_k].rs1_tag       = enq_rs1_tag[g_k];
            assign enq_meta[g_k].rs2_tag       = enq_rs2_tag[g_k];
            assign enq_fmeta[g_k].rs1_tag      = enq_rs1_tag[g_k];
            assign enq_fmeta[g_k].rs2_tag      = enq_rs2_tag[g_k];
            assign enq_fmeta[g_k].rs1_epoch    = tag_epoch_q[enq_rs1_tag[g_k]] ^ r1_tog;
            assign enq_fmeta[g_k].rs2_epoch    = tag_epoch_q[enq_rs2_tag[g_k]] ^ r2_tog;
            assign enq_fmeta[g_k].rs1_init_rdy = enq_rs1_unused[g_k] || i_enq_rs1_rdy[g_k];
            assign enq_fmeta[g_k].rs2_init_rdy = enq_rs2_unused[g_k] || i_enq_rs2_rdy[g_k];
            assign enq_r1_rdy_now[g_k]         = enq_fmeta[g_k].rs1_init_rdy || r1_enq_wk;
            assign enq_r2_rdy_now[g_k]         = enq_fmeta[g_k].rs2_init_rdy || r2_enq_wk;
            assign enq_r1_init_rob[g_k]        = (!enq_rs1_unused[g_k]) && (i_enq_rs1_from_rob[g_k] || (!i_enq_rs1_rdy[g_k]));
            assign enq_r2_init_rob[g_k]        = (!enq_rs2_unused[g_k]) && (i_enq_rs2_from_rob[g_k] || (!i_enq_rs2_rdy[g_k]));

            assign enq_ptr[g_k].row           = p_row_w'(enq_tag[g_k]);
            assign enq_ptr[g_k].bank          = 2'(g_k);
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Direct-Lane 32-Row Distributed RAMs (ZERO 3:1 write muxes on uop/meta!)
    // Lane g_b ALWAYS writes directly to Bank g_b at b_tail_q[g_b]!
    // ------------------------------------------------------------------------
    logic [p_row_w-1:0]     lane_rd_row    [0:P_ISSUE_W-1];
    logic [p_row_w-1:0]     fpop_rd_row    [0:P_ISSUE_W-1];
    logic [p_ram_uop_w-1:0] lane_rd_uop_b  [0:p_num_banks-1][0:P_ISSUE_W-1];
    logic [p_istags_w-1:0]  lane_rd_tags_b [0:p_num_banks-1][0:P_ISSUE_W-1];
    logic [p_fmeta_w-1:0]   fpop_rd_meta_b [0:p_num_banks-1][0:P_ISSUE_W-1];
    logic [p_meta_w-1:0]    win_rd_meta_b  [0:p_num_banks-1][0:p_win_w-1];

    generate
        for (g_b = 0; g_b < p_num_banks; g_b = g_b + 1) begin : g_ram_bank
            logic [p_ram_uop_w-1:0] uop_mem       [0:p_bank_depth-1];
            logic [p_istags_w-1:0]  tags_mem      [0:p_bank_depth-1];
            logic [p_fmeta_w-1:0]   fpop_meta_mem [0:p_bank_depth-1];
            logic [p_meta_w-1:0]    meta_mem_a    [0:p_bank_depth-1];
            logic [p_meta_w-1:0]    meta_mem_b    [0:p_bank_depth-1];
            logic [p_meta_w-1:0]    meta_mem_c    [0:p_bank_depth-1];

            logic [p_row_w-1:0] wrow;
            assign wrow = p_row_w'(enq_tag[g_b]);
            always_ff @(posedge clk) begin
                if (enq_raw[g_b] && (!i_flush) && (!i_kill_valid)) begin
                    uop_mem[wrow]       <= enq_uop_ram[g_b];
                    tags_mem[wrow]      <= {enq_fmeta[g_b].rs1_epoch, enq_fmeta[g_b].rs2_epoch,
                                            enq_r1_init_rob[g_b], enq_r2_init_rob[g_b],
                                            enq_fmeta[g_b].rs1_tag, enq_fmeta[g_b].rs2_tag};
                    fpop_meta_mem[wrow] <= enq_fmeta[g_b];
                    meta_mem_a[wrow]    <= enq_meta[g_b];
                    meta_mem_b[wrow]    <= enq_meta[g_b];
                    meta_mem_c[wrow]    <= enq_meta[g_b];
                end
            end

            for (g_i = 0; g_i < P_ISSUE_W; g_i = g_i + 1) begin : g_uop_rd
                assign lane_rd_uop_b[g_b][g_i]  = uop_mem[lane_rd_row[g_i]];
                assign lane_rd_tags_b[g_b][g_i] = tags_mem[lane_rd_row[g_i]];
                assign fpop_rd_meta_b[g_b][g_i] = fpop_meta_mem[fpop_rd_row[g_i]];
            end
            for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_meta_rd
                if (g_i < 3) begin : g_ma
                    assign win_rd_meta_b[g_b][g_i] = meta_mem_a[win_ptr_q[g_i].row];
                end
                else if (g_i < 6) begin : g_mb
                    assign win_rd_meta_b[g_b][g_i] = meta_mem_b[win_ptr_q[g_i].row];
                end
                else begin : g_mc
                    assign win_rd_meta_b[g_b][g_i] = meta_mem_c[win_ptr_q[g_i].row];
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Tiny 7-Bit FIFO Pointer RAM (3 banks x 8 rows x 7b, 1R1W = 6 RAM32M!)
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

    logic [P_ISSUE_W-1:0] fpop_r1_rdy;
    logic [P_ISSUE_W-1:0] fpop_r2_rdy;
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
            assign fpop_r1_rdy[g_k] = fm.rs1_init_rdy || (tag_epoch_eff[fm.rs1_tag] != fm.rs1_epoch) || tag_rdy_eff[fm.rs1_tag];
            assign fpop_r2_rdy[g_k] = fm.rs2_init_rdy || (tag_epoch_eff[fm.rs2_tag] != fm.rs2_epoch) || tag_rdy_eff[fm.rs2_tag];
        end
    endgenerate

    // Bank-select Active Window metadata from RAM32M
    icq_meta_t win_meta [0:p_win_w-1];
    generate
        for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_win_meta_mux
            if (p_has_w3) begin : g_wm3
                assign win_meta[g_i] = (win_ptr_q[g_i].bank == 2'd2) ? win_rd_meta_b[2][g_i] :
                                       (win_ptr_q[g_i].bank == 2'd1) ? win_rd_meta_b[1][g_i] :
                                                                       win_rd_meta_b[0][g_i];
            end
            else begin : g_wm2
                assign win_meta[g_i] = win_ptr_q[g_i].bank[0] ? win_rd_meta_b[1][g_i] : win_rd_meta_b[0][g_i];
            end
        end
    endgenerate

    assign o_head_tag = win_ptr_q[0].row[P_TAG_W-1:0];

    // ------------------------------------------------------------------------
    // Active Window Class Decode, Retire-Epoch Ready & EX1/Late Bypass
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
            logic               r1_retired, r2_retired;
            logic               is_ex1_ok;
            logic               r1e0, r1e1, r1e2;
            logic               r2e0, r2e1, r2e2;

            assign cls                   = win_meta[g_i].cls;
            assign r1t                   = win_meta[g_i].rs1_tag;
            assign r2t                   = win_meta[g_i].rs2_tag;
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
                r1_retired = 1'b0;
                r2_retired = 1'b0;
                for (int w = 0; w < P_NUM_WAKEUP; w = w + 1) begin
                    if (i_wk_valid[w] && (r1t == i_wk_tag[w*P_TAG_W +: P_TAG_W])) r1_retired = 1'b1;
                    if (i_wk_valid[w] && (r2t == i_wk_tag[w*P_TAG_W +: P_TAG_W])) r2_retired = 1'b1;
                end
            end
            assign win_r1_rdy_eff[g_i]   = win_r1_rdy_q[g_i] || r1_retired;
            assign win_r2_rdy_eff[g_i]   = win_r2_rdy_q[g_i] || r2_retired;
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
    // Ordering Constraints & Issue Selection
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

    logic [p_win_w-1:0] pick_t;
    logic               t0, t1, t2, t3;
    logic [1:0]         run_cnt [0:p_win_w];

    always_comb begin
        logic a0_used, a1, a2, g1, g2, md, lt;
        logic [1:0] rc;
        logic p_busy, w_full, take_i;

        pick_t     = {p_win_w{1'b0}};
        t0         = 1'b0;
        t1         = 1'b0;
        t2         = 1'b0;
        t3         = 1'b0;
        run_cnt[0] = 2'd0;
        a0_used    = 1'b0;
        a1         = 1'b0;
        a2         = 1'b0;
        g1         = 1'b0;
        g2         = 1'b0;
        md         = 1'b0;
        lt         = 1'b0;
        rc         = 2'd0;

        for (int w = 0; w < p_win_w; w = w + 1) begin
            run_cnt[w] = rc;
            if (w == 0) begin
                take_i = cand0_ns;
            end
            else begin
                p_busy = (win_is_ex1_alu[w] && ((a1 && !two_alu_rdy) || (a2 && !three_alu_rdy) || (p_alu1_asym && win_is_alu0_only[w] && a0_used)))
                      || (win_is_agu[w]     && ((g1 && (!two_agu_rdy || win_is_amo[w])) || g2))
                      || (win_is_muldiv[w]  && md)
                      || (win_use_late[w]   && lt);
                w_full = p_has_w3 ? (rc == 2'd3) : (rc == 2'd2);
                if (p_inorder_2w) begin
                    take_i = (w == 1) ? (pick_t[0] && cand_hi[1] && !p_busy) : 1'b0;
                end
                else begin
                    take_i = cand_hi[w] && !w_full && !p_busy;
                end
            end
            pick_t[w] = take_i;
            if (w == 0) t0 = take_i;
            if (w == 1) t1 = take_i;
            if (w == 2) t2 = take_i;
            if (w == 3) t3 = take_i;
            if (take_i) begin
                if (win_is_ex1_alu[w]) begin
                    if (p_alu1_asym && win_is_alu0_only[w]) a0_used = 1'b1;
                    if (a1) a2 = 1'b1;
                    a1 = 1'b1;
                end
                if (win_is_agu[w]) begin
                    if (g1) g2 = 1'b1;
                    g1 = 1'b1;
                end
                if (win_is_muldiv[w]) md = 1'b1;
                if (win_use_late[w])  lt = 1'b1;
                rc = rc + 2'd1;
            end
        end
        run_cnt[p_win_w] = rc;
    end

    logic                   iss0;
    logic                   win_is_serial_v0;
    logic                   no_flush_kill;
    logic [p_win_w-1:0]     iss_vec;
    logic [p_win_w-1:0]     pick_use;
    logic [1:0]             tot_cnt;
    logic [1:0]             iss_cnt;
    logic [p_win_idx_w-1:0] iss_slot  [0:P_ISSUE_W-1];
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
    assign tot_cnt          = run_cnt[p_win_w];
    assign iss_cnt          = (iss0 && win_is_serial_v0) ? 2'd1 : tot_cnt;

    assign no_flush_kill = !i_flush && !i_kill_valid;
    assign o_iss_count   = no_flush_kill ? iss_cnt : 2'd0;

    always_comb begin
        for (int l = 0; l < P_ISSUE_W; l = l + 1) begin
            iss_slot[l] = p_win_idx_w'(0);
        end
        if (p_inorder_2w) begin
            iss_slot[0] = p_win_idx_w'(0);
            if (P_ISSUE_W >= 2) iss_slot[1] = p_win_idx_w'(1);
        end
        else if (!win_is_serial_v0) begin
            for (int w = 0; w < p_win_w; w = w + 1) begin
                if (pick_t[w] && (run_cnt[w] == 2'd0)) begin
                    iss_slot[0] = iss_slot[0] | p_win_idx_w'(w);
                end
                if ((P_ISSUE_W >= 2) && (w >= 1) && pick_t[w] && (run_cnt[w] == 2'd1)) begin
                    iss_slot[1] = iss_slot[1] | p_win_idx_w'(w);
                end
                if ((P_ISSUE_W >= 3) && (w >= 2) && pick_t[w] && (run_cnt[w] == 2'd2)) begin
                    iss_slot[P_ISSUE_W-1] = iss_slot[P_ISSUE_W-1] | p_win_idx_w'(w);
                end
            end
        end
    end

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

    // ------------------------------------------------------------------------
    // Functional Unit Routing & Asymmetric ALU1 Lane Swap
    // ------------------------------------------------------------------------
    logic [P_ISSUE_W-1:0] lane_ns_valid;
    logic [P_ISSUE_W-1:0] lane_is_alu;
    logic [P_ISSUE_W-1:0] lane_is_bru;
    logic [P_ISSUE_W-1:0] lane_is_agu;
    logic [P_ISSUE_W-1:0] lane_is_md;
    logic [P_ISSUE_W-1:0] lane_is_late;

    generate
        for (g_i = 0; g_i < P_ISSUE_W; g_i = g_i + 1) begin : g_lane_fu
            logic [p_win_idx_w-1:0] sl;
            assign sl                 = iss_slot[g_i];
            assign lane_ns_valid[g_i] = (!win_is_serial_v0) && (tot_cnt > 2'(g_i));
            assign lane_is_alu[g_i]   = lane_ns_valid[g_i] && win_is_ex1_alu[sl];
            assign lane_is_bru[g_i]   = lane_ns_valid[g_i] && win_is_ex1_bru[sl];
            assign lane_is_agu[g_i]   = lane_ns_valid[g_i] && win_is_agu[sl];
            assign lane_is_md[g_i]    = lane_ns_valid[g_i] && win_is_muldiv[sl];
            assign lane_is_late[g_i]  = P_ENABLE_LATE_ALU && lane_ns_valid[g_i] && win_use_late[sl];
        end
    endgenerate

    logic       alu1v, alu2v, agu1v, agu2v;
    logic [1:0] alu1s, alu2s, agu1s, agu2s, bru_s, late_s, md_s;
    logic       swap_alu_lanes;

    always_comb begin
        logic found_alu1, found_agu1;
        alu1v      = 1'b0; alu2v      = 1'b0;
        alu1s      = 2'd0; alu2s      = 2'd0;
        agu1v      = 1'b0; agu2v      = 1'b0;
        agu1s      = 2'd0; agu2s      = 2'd0;
        bru_s      = 2'd0; late_s     = 2'd0; md_s = 2'd0;
        found_alu1 = 1'b0; found_agu1 = 1'b0;
        for (int l = 0; l < P_ISSUE_W; l = l + 1) begin
            if (lane_is_alu[l]) begin
                if (!found_alu1) begin
                    alu1v      = 1'b1;
                    alu1s      = 2'(l);
                    found_alu1 = 1'b1;
                end
                else if (!alu2v) begin
                    alu2v = 1'b1;
                    alu2s = 2'(l);
                end
            end
            if (lane_is_agu[l]) begin
                if (!found_agu1) begin
                    agu1v      = 1'b1;
                    agu1s      = 2'(l);
                    found_agu1 = 1'b1;
                end
                else if (!agu2v) begin
                    agu2v = 1'b1;
                    agu2s = 2'(l);
                end
            end
            if (lane_is_bru[l])  bru_s  = 2'(l);
            if (lane_is_late[l]) late_s = 2'(l);
            if (lane_is_md[l])   md_s   = 2'(l);
        end
    end

    assign swap_alu_lanes = p_alu1_asym && alu1v && alu2v && win_is_alu0_only[iss_slot[alu2s]];

    always_comb begin
        for (int l = 0; l < P_ISSUE_W; l = l + 1) begin
            lane_slot[l] = iss_slot[l];
        end
        if (swap_alu_lanes) begin
            lane_slot[alu1s] = iss_slot[alu2s];
            lane_slot[alu2s] = iss_slot[alu1s];
        end
    end

    // ------------------------------------------------------------------------
    // Issue Lane UOP & Tag RAM Read + Per-Lane EX1 Bypass
    // ------------------------------------------------------------------------
    generate
        for (g_i = 0; g_i < P_ISSUE_W; g_i = g_i + 1) begin : g_lane_rd
            logic [p_win_idx_w-1:0] sl;
            logic [1:0]             bnk;
            logic [p_ram_uop_w-1:0] raw_ram_uop;
            logic [p_istags_w-1:0]  raw_tags;
            logic [P_TAG_W-1:0]     l_r1t, l_r2t;
            logic                   l_r1_ret, l_r2_ret;

            assign sl               = lane_slot[g_i];
            assign bnk              = win_ptr_q[sl].bank;
            assign lane_rd_row[g_i] = win_ptr_q[sl].row;

            if (p_has_w3) begin : g_rd_3b
                assign raw_ram_uop = (bnk == 2'd2) ? lane_rd_uop_b[2][g_i] :
                                     (bnk == 2'd1) ? lane_rd_uop_b[1][g_i] :
                                                     lane_rd_uop_b[0][g_i];
                assign raw_tags    = (bnk == 2'd2) ? lane_rd_tags_b[2][g_i] :
                                     (bnk == 2'd1) ? lane_rd_tags_b[1][g_i] :
                                                     lane_rd_tags_b[0][g_i];
            end
            else begin : g_rd_2b
                assign raw_ram_uop = bnk[0] ? lane_rd_uop_b[1][g_i]  : lane_rd_uop_b[0][g_i];
                assign raw_tags    = bnk[0] ? lane_rd_tags_b[1][g_i] : lane_rd_tags_b[0][g_i];
                logic unused_bnk_hi;
                assign unused_bnk_hi = bnk[1];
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

            assign l_r1t                                 = raw_tags[P_TAG_W +: P_TAG_W];
            assign l_r2t                                 = raw_tags[0 +: P_TAG_W];
            assign l_r1_ret                              = (tag_epoch_q[l_r1t] != raw_tags[2*P_TAG_W + 3]);
            assign l_r2_ret                              = (tag_epoch_q[l_r2t] != raw_tags[2*P_TAG_W + 2]);
            assign o_iss_tag[g_i*P_TAG_W +: P_TAG_W]     = lane_rd_row[g_i][P_TAG_W-1:0];
            assign o_iss_rs1_tag[g_i*P_TAG_W +: P_TAG_W] = l_r1t;
            assign o_iss_rs2_tag[g_i*P_TAG_W +: P_TAG_W] = l_r2t;
            assign o_iss_rs1_from_rob[g_i]               = raw_tags[2*P_TAG_W + 1] && (!l_r1_ret);
            assign o_iss_rs2_from_rob[g_i]               = raw_tags[2*P_TAG_W]     && (!l_r2_ret);

            assign o_iss_rs1_ex1_byp[g_i*3 +: 3]         = win_r1_byp[sl];
            assign o_iss_rs2_ex1_byp[g_i*3 +: 3]         = win_r2_byp[sl];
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

    assign o_bru_valid      = no_flush_kill && (|lane_is_bru);
    assign o_bru_slot       = bru_s;
    assign o_late_valid     = P_ENABLE_LATE_ALU ? (no_flush_kill && (|lane_is_late)) : 1'b0;
    assign o_late_slot      = P_ENABLE_LATE_ALU ? late_s : 2'd0;
    assign o_late_use_ld0_a = P_ENABLE_LATE_ALU ? (|(pick_use & win_use_late & win_r1_ewk0)) : 1'b0;
    assign o_late_use_ld1_a = P_ENABLE_LATE_ALU ? (|(pick_use & win_use_late & win_r1_ewk1)) : 1'b0;
    assign o_late_use_ld0_b = P_ENABLE_LATE_ALU ? (|(pick_use & win_use_late & win_r2_ewk0)) : 1'b0;
    assign o_late_use_ld1_b = P_ENABLE_LATE_ALU ? (|(pick_use & win_use_late & win_r2_ewk1)) : 1'b0;
    assign o_muldiv_valid   = no_flush_kill && (|lane_is_md);
    assign o_muldiv_slot    = md_s;
    assign o_csrsys_valid   = no_flush_kill && iss0 && win_is_serial[0];

    // ------------------------------------------------------------------------
    // 7-Bit Pointer Compaction (Thermometer Shift-Down + FIFO/Enq Refill)
    // & Active-Window-Only Partial Rollback
    // ------------------------------------------------------------------------
    rb_ptr_t              refill_ptr [0:P_ISSUE_W-1];
    logic [P_ISSUE_W-1:0] refill_r1_rdy;
    logic [P_ISSUE_W-1:0] refill_r2_rdy;
    generate
        if (p_has_w3) begin : g_ref_3w
            logic [1:0] fc_cap;
            assign fc_cap = (fifo_cnt_q >= P_CNT_W'(3)) ? 2'd3 : fifo_cnt_q[1:0];

            assign refill_ptr[0]    = (fc_cap != 2'd0) ? fifo_pop_ptr[0] : enq_ptr[0];
            assign refill_r1_rdy[0] = (fc_cap != 2'd0) ? fpop_r1_rdy[0]  : enq_r1_rdy_now[0];
            assign refill_r2_rdy[0] = (fc_cap != 2'd0) ? fpop_r2_rdy[0]  : enq_r2_rdy_now[0];

            assign refill_ptr[1]    = fc_cap[1]        ? fifo_pop_ptr[1] :
                                      fc_cap[0]        ? enq_ptr[0]      : enq_ptr[1];
            assign refill_r1_rdy[1] = fc_cap[1]        ? fpop_r1_rdy[1]  :
                                      fc_cap[0]        ? enq_r1_rdy_now[0] : enq_r1_rdy_now[1];
            assign refill_r2_rdy[1] = fc_cap[1]        ? fpop_r2_rdy[1]  :
                                      fc_cap[0]        ? enq_r2_rdy_now[0] : enq_r2_rdy_now[1];

            always_comb begin
                unique case (fc_cap)
                    2'd0: begin
                        refill_ptr[2]    = enq_ptr[2];
                        refill_r1_rdy[2] = enq_r1_rdy_now[2];
                        refill_r2_rdy[2] = enq_r2_rdy_now[2];
                    end
                    2'd1: begin
                        refill_ptr[2]    = enq_ptr[1];
                        refill_r1_rdy[2] = enq_r1_rdy_now[1];
                        refill_r2_rdy[2] = enq_r2_rdy_now[1];
                    end
                    2'd2: begin
                        refill_ptr[2]    = enq_ptr[0];
                        refill_r1_rdy[2] = enq_r1_rdy_now[0];
                        refill_r2_rdy[2] = enq_r2_rdy_now[0];
                    end
                    2'd3: begin
                        refill_ptr[2]    = fifo_pop_ptr[2];
                        refill_r1_rdy[2] = fpop_r1_rdy[2];
                        refill_r2_rdy[2] = fpop_r2_rdy[2];
                    end
                endcase
            end
        end
        else begin : g_ref_2w
            assign refill_ptr[0]    = (fifo_cnt_q >= P_CNT_W'(1)) ? fifo_pop_ptr[0] : enq_ptr[0];
            assign refill_ptr[1]    = (fifo_cnt_q >= P_CNT_W'(2)) ? fifo_pop_ptr[1] :
                                      (fifo_cnt_q == P_CNT_W'(1)) ? enq_ptr[0]      : enq_ptr[1];
            assign refill_r1_rdy[0] = (fifo_cnt_q >= P_CNT_W'(1)) ? fpop_r1_rdy[0] : enq_r1_rdy_now[0];
            assign refill_r1_rdy[1] = (fifo_cnt_q >= P_CNT_W'(2)) ? fpop_r1_rdy[1] :
                                      (fifo_cnt_q == P_CNT_W'(1)) ? enq_r1_rdy_now[0] : enq_r1_rdy_now[1];
            assign refill_r2_rdy[0] = (fifo_cnt_q >= P_CNT_W'(1)) ? fpop_r2_rdy[0] : enq_r2_rdy_now[0];
            assign refill_r2_rdy[1] = (fifo_cnt_q >= P_CNT_W'(2)) ? fpop_r2_rdy[1] :
                                      (fifo_cnt_q == P_CNT_W'(1)) ? enq_r2_rdy_now[0] : enq_r2_rdy_now[1];
        end
    endgenerate

    logic [p_win_cnt_w-1:0] win_surv_cnt;
    logic [p_win_cnt_w-1:0] win_space;
    logic [P_CNT_W-1:0]     avail_total;
    logic [1:0]             fill_cnt;

    assign win_surv_cnt = win_cnt_q - {{(p_win_cnt_w - 2){1'b0}}, iss_cnt};
    assign win_space    = p_win_cnt_w'(p_win_w) - win_surv_cnt;
    assign avail_total  = fifo_cnt_q + {{(P_CNT_W - 2){1'b0}}, enq_cnt_raw};

    always_comb begin
        logic [1:0] sp_cap;
        logic [1:0] av_cap;
        sp_cap   = (win_space >= p_win_cnt_w'(P_ISSUE_W)) ? 2'(P_ISSUE_W) : win_space[1:0];
        av_cap   = (avail_total >= P_CNT_W'(P_ISSUE_W))   ? 2'(P_ISSUE_W) : avail_total[1:0];
        fill_cnt = (sp_cap < av_cap) ? sp_cap : av_cap;
    end

    rb_ptr_t                win_norm_nxt    [0:p_win_w-1];
    logic [p_win_w-1:0]     win_r1_norm_nxt;
    logic [p_win_w-1:0]     win_r2_norm_nxt;
    logic [p_win_cnt_w-1:0] win_norm_cnt;
    logic [p_win_w-1:0]     win_norm_v;

    assign win_norm_cnt = win_surv_cnt + {{(p_win_cnt_w - 2){1'b0}}, fill_cnt};

    generate
        for (g_i = 0; g_i < p_win_w; g_i = g_i + 1) begin : g_win_compact
            rb_ptr_t                comp_src;
            rb_ptr_t                ref_src;
            logic                   comp_r1, comp_r2;
            logic                   ref_r1, ref_r2;
            logic                   take_ref;
            logic [p_win_cnt_w-1:0] ref_off;
            logic                   ge0, ge1, ge2;

            if (g_i + 1 < p_win_w) begin : g_ge0_on
                assign ge0 = (iss_cnt >= 2'd1) && (p_win_idx_w'(g_i) >= iss_slot[0]);
            end
            else begin : g_ge0_off
                assign ge0 = 1'b0;
            end
            if (g_i + 2 < p_win_w) begin : g_ge1_on
                assign ge1 = (iss_cnt >= 2'd2) && (p_win_idx_w'(g_i + 1) >= iss_slot[1]);
            end
            else begin : g_ge1_off
                assign ge1 = 1'b0;
            end
            if (p_has_w3 && (g_i + 3 < p_win_w)) begin : g_ge2_3w
                assign ge2 = (iss_cnt == 2'd3) && (p_win_idx_w'(g_i + 2) >= iss_slot[2]);
            end
            else begin : g_ge2_2w
                assign ge2 = 1'b0;
            end

            logic [1:0] comp_shift;
            assign comp_shift = ge2 ? 2'd3 : ge1 ? 2'd2 : ge0 ? 2'd1 : 2'd0;

            always_comb begin
                comp_src = win_ptr_q[g_i];
                comp_r1  = win_r1_rdy_eff[g_i];
                comp_r2  = win_r2_rdy_eff[g_i];
                unique case (comp_shift)
                    2'd0: begin
                        comp_src = win_ptr_q[g_i];
                        comp_r1  = win_r1_rdy_eff[g_i];
                        comp_r2  = win_r2_rdy_eff[g_i];
                    end
                    2'd1: begin
                        if (g_i + 1 < p_win_w) begin
                            comp_src = win_ptr_q[g_i + 1];
                            comp_r1  = win_r1_rdy_eff[g_i + 1];
                            comp_r2  = win_r2_rdy_eff[g_i + 1];
                        end
                    end
                    2'd2: begin
                        if (g_i + 2 < p_win_w) begin
                            comp_src = win_ptr_q[g_i + 2];
                            comp_r1  = win_r1_rdy_eff[g_i + 2];
                            comp_r2  = win_r2_rdy_eff[g_i + 2];
                        end
                    end
                    2'd3: begin
                        if (g_i + 3 < p_win_w) begin
                            comp_src = win_ptr_q[g_i + 3];
                            comp_r1  = win_r1_rdy_eff[g_i + 3];
                            comp_r2  = win_r2_rdy_eff[g_i + 3];
                        end
                    end
                endcase
            end

            assign take_ref = (p_win_cnt_w'(g_i) >= win_surv_cnt);
            assign ref_off  = p_win_cnt_w'(g_i) - win_surv_cnt;

            if (g_i == 0) begin : g_ref_sel0
                assign ref_src = refill_ptr[0];
                assign ref_r1  = refill_r1_rdy[0];
                assign ref_r2  = refill_r2_rdy[0];
                logic unused_ref_off0;
                assign unused_ref_off0 = ^ref_off;
            end
            else if (g_i == 1) begin : g_ref_sel1
                assign ref_src = ref_off[0] ? refill_ptr[1] : refill_ptr[0];
                assign ref_r1  = ref_off[0] ? refill_r1_rdy[1] : refill_r1_rdy[0];
                assign ref_r2  = ref_off[0] ? refill_r2_rdy[1] : refill_r2_rdy[0];
            end
            else if (p_has_w3) begin : g_ref_sel3
                assign ref_src = (ref_off[1:0] == 2'd2) ? refill_ptr[2] :
                                 (ref_off[1:0] == 2'd1) ? refill_ptr[1] :
                                                          refill_ptr[0];
                assign ref_r1  = (ref_off[1:0] == 2'd2) ? refill_r1_rdy[2] :
                                 (ref_off[1:0] == 2'd1) ? refill_r1_rdy[1] :
                                                          refill_r1_rdy[0];
                assign ref_r2  = (ref_off[1:0] == 2'd2) ? refill_r2_rdy[2] :
                                 (ref_off[1:0] == 2'd1) ? refill_r2_rdy[1] :
                                                          refill_r2_rdy[0];
            end
            else begin : g_ref_sel2
                assign ref_src = ref_off[0] ? refill_ptr[1] : refill_ptr[0];
                assign ref_r1  = ref_off[0] ? refill_r1_rdy[1] : refill_r1_rdy[0];
                assign ref_r2  = ref_off[0] ? refill_r2_rdy[1] : refill_r2_rdy[0];
            end

            assign win_norm_nxt[g_i]    = take_ref ? ref_src : comp_src;
            assign win_r1_norm_nxt[g_i] = take_ref ? ref_r1  : comp_r1;
            assign win_r2_norm_nxt[g_i] = take_ref ? ref_r2  : comp_r2;
            assign win_norm_v[g_i]      = (p_win_cnt_w'(g_i) < win_norm_cnt);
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

    assign ftail_nxt     = i_kill_valid ? '0 : f_frb_add3(ftail_q, enq_cnt_raw);
    assign fhead_nxt     = i_kill_valid ? '0 : f_frb_add3(fhead_q, fill_cnt);
    assign fifo_cnt_nxt  = i_kill_valid ? p_cnt_zero : (fifo_cnt_q + {{(P_CNT_W - 2){1'b0}}, enq_cnt_raw} - {{(P_CNT_W - 2){1'b0}}, fill_cnt});

    assign win_cnt_nxt   = i_kill_valid ? surv_win_cnt  : win_norm_cnt;
    assign win_valid_nxt = i_kill_valid ? win_surv_kill : win_norm_v;
    assign live_nxt      = i_kill_valid ? {{(P_CNT_W - p_win_cnt_w){1'b0}}, surv_win_cnt}
                                        : (live_cnt_q + {{(P_CNT_W - 2){1'b0}}, enq_cnt_raw} - {{(P_CNT_W - 2){1'b0}}, iss_cnt});

    assign enq_room_nxt  = {
        p_has_w3 ? (live_nxt <= P_CNT_W'(P_ICQ_DEPTH - 3)) : 1'b0,
        (live_nxt <= P_CNT_W'(P_ICQ_DEPTH - 2)),
        (live_nxt <= P_CNT_W'(P_ICQ_DEPTH - 1))
    };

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
                win_ptr_q[w] <= win_norm_nxt[w];
            end
            win_r1_rdy_q <= win_r1_norm_nxt;
            win_r2_rdy_q <= win_r2_norm_nxt;
        end
        else begin
            win_r1_rdy_q <= win_r1_rdy_eff;
            win_r2_rdy_q <= win_r2_rdy_eff;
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
                       ^ (^i_kill_tag_mask);

endmodule

`default_nettype wire
