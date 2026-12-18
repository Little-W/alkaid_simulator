`default_nettype none

// ============================================================================
// Module: p8_if1_if2
// Description: IF1 / IF2 Frontend top wrapper for the 8-stage, 3-wide
//              superscalar A520 core.
//              - IF1: PC generation, zero-bubble BPU lookup (p8_bpu_gshare_ras:
//                16B-block-indexed BTB + 256-entry GShare + 8-entry RAS),
//                I-TLB request, and VIPT L1I SRAM read request.
//              - IF2: L1I physical tag compare & 4-way 128-bit data select,
//                branch redirect override, registered 16-Byte alignment stage
//                with halfword br_offset masking, 8-entry Fetch Buffer, and
//                3-way parallel RV64C decompressor.
// ============================================================================
module p8_if1_if2 #(
    parameter int                   P_XLEN         = p8_pkg::p_xlen,
    parameter int                   P_PA_W         = p8_pkg::p_pa_w,
    parameter int                   P_FETCH_W      = 3,
    parameter int                   P_FB_DEPTH     = 8,
    parameter int                   P_BTB_ENTRIES  = 512,
    parameter int                   P_BTB_WAYS     = 2,
    parameter int                   P_BTB_TAG_BITS = 14,
    parameter int                   P_PHT_ENTRIES  = 2048,
    parameter int                   P_GHR_BITS     = 32,
    parameter int                   P_TAGE_META_W  = 12,
    parameter int                   P_RAS_ENTRIES  = 8,
    parameter int                   P_ICACHE_SETS  = 64,
    parameter int                   P_ICACHE_WAYS  = 2,
    parameter int                   P_AXI_ID_W     = 4,
    parameter logic [P_XLEN-1:0]    P_RESET_PC     = P_XLEN'(32'h8000_0000),
    parameter int unsigned          P_FETCH_LANES  = 2
) (
    input  wire logic                                       clk,
    input  wire logic                                       rst_n,

    // Global redirect / flush (from EX1 branch mispredict or WB trap)
    input  wire logic                                       i_redirect_valid,
    input  wire logic [P_XLEN-1:0]                          i_redirect_pc,
    input  wire logic                                       i_fence_i,

    // BPU update port (from EX1 / commit branch resolution; backward-compatible)
    input  wire logic                                       i_btb_upd_valid,
    input  wire logic [P_XLEN-1:0]                          i_btb_upd_pc,
    input  wire logic                                       i_btb_upd_taken,
    input  wire logic                                       i_btb_upd_is_uncond,
    input  wire logic [P_XLEN-1:0]                          i_btb_upd_target,
    input  wire logic                                       i_btb_upd_is_cond,
    input  wire logic                                       i_btb_upd_is_call,
    input  wire logic                                       i_btb_upd_is_ret,
    input  wire logic                                       i_btb_upd_is_rvc,
    input  wire logic                                       i_btb_upd_mispred,
    input  wire logic [P_GHR_BITS-1:0]                      i_btb_upd_ghr,
    input  wire logic [$clog2(P_RAS_ENTRIES)-1:0]           i_btb_upd_ras_tos,
    input  wire logic [P_TAGE_META_W-1:0]                   i_btb_upd_tage_meta,

    // I-TLB interface (IF1 request, IF2 response)
    output logic                                       o_itlb_req_valid,
    output logic [P_XLEN-1:0]                          o_itlb_req_vaddr,
    input  wire logic                                       i_itlb_req_ready,
    input  wire logic                                       i_itlb_resp_valid,
    input  wire logic [P_PA_W-1:0]                          i_itlb_resp_paddr,
    input  wire logic                                       i_itlb_resp_exc_valid,
    input  wire logic [3:0]                                 i_itlb_resp_exc_cause,

    // 64-bit AXI4-Full Read Master (L1I cache refill, ARLEN=7)
    output logic [P_AXI_ID_W-1:0]                      o_axi_arid,
    output logic [P_PA_W-1:0]                          o_axi_araddr,
    output logic [7:0]                                 o_axi_arlen,
    output logic [2:0]                                 o_axi_arsize,
    output logic [1:0]                                 o_axi_arburst,
    output logic                                       o_axi_arvalid,
    input  wire logic                                       i_axi_arready,

    input  wire logic [P_AXI_ID_W-1:0]                      i_axi_rid,
    input  wire logic [63:0]                                i_axi_rdata,
    input  wire logic [1:0]                                 i_axi_rresp,
    input  wire logic                                       i_axi_rlast,
    input  wire logic                                       i_axi_rvalid,
    output logic                                       o_axi_rready,

    // 3-wide Fetch Buffer output to ID stage (flat packed vectors)
    input  wire logic [P_FETCH_W-1:0]                       i_id_ready,
    output logic [P_FETCH_W-1:0]                       o_fb_valid,
    output logic [P_FETCH_W*P_XLEN-1:0]                o_fb_pc,
    output logic [P_FETCH_W*32-1:0]                    o_fb_inst,
    output logic [P_FETCH_W-1:0]                       o_fb_is_rvc,
    output logic [P_FETCH_W-1:0]                       o_fb_pred_taken,
    output logic [P_FETCH_W*P_XLEN-1:0]                o_fb_pred_target,
    output logic [P_FETCH_W-1:0]                       o_fb_exc_valid,
    output logic [P_FETCH_W*4-1:0]                     o_fb_exc_cause,
    output logic [P_FETCH_W*P_GHR_BITS-1:0]            o_fb_pred_ghr,
    output logic [P_FETCH_W*$clog2(P_RAS_ENTRIES)-1:0] o_fb_pred_ras_tos,
    output logic [P_FETCH_W*P_TAGE_META_W-1:0]         o_fb_pred_tage_meta
);

    // ------------------------------------------------------------------------
    // Local parameters
    // ------------------------------------------------------------------------
    localparam int                    p_fb_ptr_w      = $clog2(P_FB_DEPTH);
    localparam int                    p_fb_cnt_w      = p_fb_ptr_w + 1;
    localparam int                    p_ras_ptr_w     = $clog2(P_RAS_ENTRIES);
    localparam int                    p_pht_idx_w     = $clog2(P_PHT_ENTRIES);
    localparam int                    p_ghr_act_w     = (P_GHR_BITS > 24) ? 24 : P_GHR_BITS;
    localparam int                    p_tage_act_w    = (P_TAGE_META_W > 12) ? 12 : P_TAGE_META_W;
    localparam int                    p_tgt_w         = (P_XLEN > 21) ? 20 : (P_XLEN - 1);
    localparam int                    p_xlen_slices   = P_XLEN / 16;
    localparam int                    p_aj_slice_w    = (P_XLEN - 4) / 4;
    localparam logic [3:0]            p_exc_inst_acc  = 4'd1; // Instruction access fault
    localparam int                    p_lanes         = (P_FETCH_LANES < P_FETCH_W) ? P_FETCH_LANES : P_FETCH_W;
    localparam int                    p_fb_banks      = (p_lanes == 2) ? 2 : 4;
    localparam logic [p_fb_cnt_w-1:0] p_fb_high_water = p_fb_cnt_w'(P_FB_DEPTH - p_lanes);
    localparam logic [31:0]           p_inst_none     = 32'h0000_0000;
    localparam logic [31:0]           p_inst_ebreak   = 32'h0010_0073;

    // ------------------------------------------------------------------------
    // RV64C instruction encoding & mux helpers
    // ------------------------------------------------------------------------
    function automatic logic [31:0] enc_i(
        input logic [11:0] imm,
        input logic [4:0]  rs1_f,
        input logic [2:0]  funct3_f,
        input logic [4:0]  rd_f,
        input logic [6:0]  opcode_f
    );
        begin
            enc_i = {imm, rs1_f, funct3_f, rd_f, opcode_f};
        end
    endfunction

    function automatic logic [31:0] enc_r(
        input logic [6:0] funct7_f,
        input logic [4:0] rs2_f,
        input logic [4:0] rs1_f,
        input logic [2:0] funct3_f,
        input logic [4:0] rd_f,
        input logic [6:0] opcode_f
    );
        begin
            enc_r = {funct7_f, rs2_f, rs1_f, funct3_f, rd_f, opcode_f};
        end
    endfunction

    function automatic logic [31:0] enc_s(
        input logic [11:0] imm,
        input logic [4:0]  rs2_f,
        input logic [4:0]  rs1_f,
        input logic [2:0]  funct3_f
    );
        begin
            enc_s = {imm[11:5], rs2_f, rs1_f, funct3_f, imm[4:0], 7'b0100011};
        end
    endfunction

    function automatic logic [31:0] enc_b(
        input logic [12:1] imm,
        input logic [4:0]  rs2_f,
        input logic [4:0]  rs1_f,
        input logic [2:0]  funct3_f
    );
        begin
            enc_b = {imm[12], imm[10:5], rs2_f, rs1_f, funct3_f,
                     imm[4:1], imm[11], 7'b1100011};
        end
    endfunction

    function automatic logic [31:0] enc_u(
        input logic [19:0] imm,
        input logic [4:0]  rd_f,
        input logic [6:0]  opcode_f
    );
        begin
            enc_u = {imm, rd_f, opcode_f};
        end
    endfunction

    function automatic logic [31:0] enc_j(
        input logic [20:1] imm,
        input logic [4:0]  rd_f
    );
        begin
            enc_j = {imm[20], imm[10:1], imm[11], imm[19:12], rd_f, 7'b1101111};
        end
    endfunction

    function automatic logic [31:0] mux4(
        input logic [1:0]  sel,
        input logic [31:0] d0,
        input logic [31:0] d1,
        input logic [31:0] d2,
        input logic [31:0] d3
    );
        begin
            mux4 = sel[1] ? (sel[0] ? d3 : d2) : (sel[0] ? d1 : d0);
        end
    endfunction


    function automatic logic [15:0] mux8_16(
        input logic [2:0]  sel,
        input logic [15:0] d0,
        input logic [15:0] d1,
        input logic [15:0] d2,
        input logic [15:0] d3,
        input logic [15:0] d4,
        input logic [15:0] d5,
        input logic [15:0] d6,
        input logic [15:0] d7
    );
        logic [15:0] lo;
        logic [15:0] hi;
        begin
            lo      = sel[1] ? (sel[0] ? d3 : d2) : (sel[0] ? d1 : d0);
            hi      = sel[1] ? (sel[0] ? d7 : d6) : (sel[0] ? d5 : d4);
            mux8_16 = sel[2] ? hi : lo;
        end
    endfunction

    function automatic logic [3:0] mux8_4(
        input logic [2:0] sel,
        input logic [3:0] d0,
        input logic [3:0] d1,
        input logic [3:0] d2,
        input logic [3:0] d3,
        input logic [3:0] d4,
        input logic [3:0] d5,
        input logic [3:0] d6,
        input logic [3:0] d7
    );
        logic [3:0] lo;
        logic [3:0] hi;
        begin
            lo     = sel[1] ? (sel[0] ? d3 : d2) : (sel[0] ? d1 : d0);
            hi     = sel[1] ? (sel[0] ? d7 : d6) : (sel[0] ? d5 : d4);
            mux8_4 = sel[2] ? hi : lo;
        end
    endfunction

    // ------------------------------------------------------------------------
    // Unused bits tie-off
    // ------------------------------------------------------------------------
    logic unused_itlb_offset;
    assign unused_itlb_offset = ^i_itlb_resp_paddr[11:0];

    // ------------------------------------------------------------------------
    // Instance-boundary signals: u_bpu (p8_bpu_gshare_ras)
    // ------------------------------------------------------------------------
    logic                   bpu_i_flush;
    logic                   bpu_i_req_valid;
    logic [P_XLEN-1:0]      bpu_i_pc;
    logic                   bpu_o_pred_hit;
    logic                   bpu_o_pred_taken;
    logic [P_XLEN-1:0]      bpu_o_pred_target;
    logic [2:0]             bpu_o_pred_br_offset;
    logic [1:0]             bpu_o_pred_br_type;
    logic                   bpu_o_pred_is_rvc;
    logic [P_GHR_BITS-1:0]  bpu_o_pred_ghr;
    logic [p_ras_ptr_w-1:0] bpu_o_pred_ras_tos;
    logic [P_TAGE_META_W-1:0] bpu_o_pred_tage_meta;
    logic                   bpu_i_redirect_valid;
    logic                   bpu_i_align_redir_valid;
    logic                   bpu_i_align_redir_is_call;
    logic [P_XLEN-1:0]      bpu_i_align_redir_link_pc;
    logic [P_GHR_BITS-1:0]  bpu_i_align_redir_ghr;
    logic [p_ras_ptr_w-1:0] bpu_i_align_redir_ras_tos;
    logic                   bpu_o_s2_valid;
    logic                   bpu_o_s2_override_valid;
    logic [P_XLEN-1:0]      bpu_o_s2_override_next_pc;
    logic                   bpu_o_s2_pred_taken;
    logic [P_XLEN-1:0]      bpu_o_s2_pred_target;
    logic [2:0]             bpu_o_s2_pred_br_offset;
    logic                   bpu_o_s2_pred_is_rvc;
    logic [P_GHR_BITS-1:0]  bpu_o_s2_pred_ghr;
    logic [p_ras_ptr_w-1:0] bpu_o_s2_pred_ras_tos;
    logic [P_TAGE_META_W-1:0] bpu_o_s2_pred_tage_meta;
    logic                   bpu_o_s2_straddle_take;

    logic                   bpu_i_upd_valid;
    logic [P_XLEN-1:0]      bpu_i_upd_pc;
    logic                   bpu_i_upd_is_cond;
    logic                   bpu_i_upd_is_call;
    logic                   bpu_i_upd_is_ret;
    logic                   bpu_i_upd_is_rvc;
    logic                   bpu_i_upd_taken;
    logic [P_XLEN-1:0]      bpu_i_upd_target;
    logic                   bpu_i_upd_mispred;
    logic [P_GHR_BITS-1:0]  bpu_i_upd_ghr;
    logic [p_ras_ptr_w-1:0] bpu_i_upd_ras_tos;
    logic [P_TAGE_META_W-1:0] bpu_i_upd_tage_meta;

    logic unused_bpu_meta;
    assign unused_bpu_meta =
           bpu_o_pred_hit
        ^ (^bpu_o_pred_br_type)
        ^ (^bpu_o_pred_tage_meta)
        ^ bpu_o_s2_pred_is_rvc
        ^ bpu_o_s2_pred_target[0]
        ^ bpu_o_pred_target[0]
        ^ (^bpu_o_s2_override_next_pc)
        ^ (^bpu_o_pred_ghr)
        ^ (^bpu_o_pred_ras_tos);
    generate
        if (P_GHR_BITS > p_ghr_act_w) begin : g_unused_ghr_hi
            logic unused_bpu_ghr_hi;
            assign unused_bpu_ghr_hi = (^bpu_o_pred_ghr[P_GHR_BITS-1:p_ghr_act_w])
                                     ^ (^bpu_o_s2_pred_ghr[P_GHR_BITS-1:p_ghr_act_w]);
        end
        if (P_TAGE_META_W > p_tage_act_w) begin : g_unused_tage_hi
            logic unused_bpu_tage_hi;
            assign unused_bpu_tage_hi = (^bpu_o_s2_pred_tage_meta[P_TAGE_META_W-1:p_tage_act_w]);
        end
        if (P_XLEN > (p_tgt_w + 1)) begin : g_unused_tgt_hi
            logic unused_bpu_s2_tgt_hi;
            assign unused_bpu_s2_tgt_hi = (^bpu_o_s2_pred_target[P_XLEN-1:p_tgt_w+1]);
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Instance-boundary signals: u_l1_icache
    // ------------------------------------------------------------------------
    logic                    icache_i_invalidate;
    logic                    icache_i_if1_valid;
    logic [P_XLEN-1:0]       icache_i_if1_vaddr;
    logic                    icache_o_if1_ready;
    logic                    icache_i_if2_kill;
    logic                    icache_i_if2_stall;
    logic                    icache_i_if2_ptag_valid;
    logic [P_PA_W-13:0]      icache_i_if2_ptag;
    logic                    icache_i_if2_tlb_exc;
    logic                    icache_o_if2_valid;
    logic                    icache_o_if2_hit;
    logic                    icache_o_if2_miss;
    logic                    icache_o_if2_err;
    logic [127:0]            icache_o_if2_data;

    logic [P_AXI_ID_W-1:0]   icache_o_axi_arid;
    logic [P_PA_W-1:0]       icache_o_axi_araddr;
    logic [7:0]              icache_o_axi_arlen;
    logic [2:0]              icache_o_axi_arsize;
    logic [1:0]              icache_o_axi_arburst;
    logic                    icache_o_axi_arvalid;
    logic                    icache_i_axi_arready;
    logic [P_AXI_ID_W-1:0]   icache_i_axi_rid;
    logic [63:0]             icache_i_axi_rdata;
    logic [1:0]              icache_i_axi_rresp;
    logic                    icache_i_axi_rlast;
    logic                    icache_i_axi_rvalid;
    logic                    icache_o_axi_rready;

    logic unused_icache_miss;
    assign unused_icache_miss = icache_o_if2_miss;

    // ------------------------------------------------------------------------
    // IF1 registers & next-PC logic
    // ------------------------------------------------------------------------
    logic [P_XLEN-1:0]              pc_q;
    logic [P_XLEN-1:0]              eff_pc;
    logic [P_XLEN-5:0]              pc_line_plus1;
    logic                           unused_pc_co;
    logic [P_XLEN-1:0]              seq_next_pc;
    logic                           if1_req_valid;
    logic                           if1_fire;
    logic                           if2_stall;

    assign eff_pc                        = i_redirect_valid ? i_redirect_pc : pc_q;
    assign {unused_pc_co, pc_line_plus1} = {1'b0, eff_pc[P_XLEN-1:4]} + {{(P_XLEN-4){1'b0}}, 1'b1};
    assign seq_next_pc                   = {pc_line_plus1, 4'b0000};

    // ------------------------------------------------------------------------
    // IF2 pipeline registers (metadata paired with u_l1_icache IF2 response)
    // ------------------------------------------------------------------------
    logic                     if2_valid_q;
    logic [P_XLEN-1:0]        if2_pc_q;
    logic [P_XLEN-1:4]        if2_seq_pc_hi_q;
    logic                     if2_pred_taken_q;
    logic [p_tgt_w-1:0]       if2_pred_target_q;
    logic [2:0]               if2_pred_br_offset_q;

    logic [P_XLEN-1:0]        eff_if2_pc;
    logic                     eff_if2_pred_taken;
    logic [p_tgt_w-1:0]       eff_if2_pred_target;
    logic [2:0]               eff_if2_pred_br_offset;
    logic [p_ghr_act_w-1:0]   eff_if2_pred_ghr;
    logic [p_ras_ptr_w-1:0]   eff_if2_pred_ras_tos;
    logic [p_tage_act_w-1:0]  eff_if2_pred_tage_meta;

    logic                     if2_resp_exc_valid;
    logic [3:0]               if2_resp_exc_cause;
    logic                     if2_deliver_valid;

    // ------------------------------------------------------------------------
    // Registered 16-Byte Alignment & Straddle Stage (isolates L1I from Aligner)
    // ------------------------------------------------------------------------
    logic                     align_valid_q;
    logic [127:0]             align_data_q;
    logic [7:0]               align_hw_is32_q;
    logic [P_XLEN-1:0]        align_pc_q;
    logic [2:0]               align_offset_q;
    logic                     align_last_beat;
    logic                     align_use_straddle_q;
    logic                     align_pred_taken_q;
    logic [p_tgt_w-1:0]       align_pred_target_q;
    logic [2:0]               align_pred_br_offset_q;
    logic [p_ghr_act_w-1:0]   align_pred_ghr_q;
    logic [p_ras_ptr_w-1:0]   align_pred_ras_tos_q;
    logic [p_tage_act_w-1:0]  align_pred_tage_meta_q;
    logic                     align_exc_valid_q;
    logic [3:0]               align_exc_cause_q;

    logic                     straddle_valid_q;
    logic                     straddle_is_jal_q;
    logic [15:0]              straddle_lo_q;
    logic [P_XLEN-5:0]        straddle_pc_hi_q;
    logic [p_ghr_act_w-1:0]   straddle_ghr_q;
    logic [p_ras_ptr_w-1:0]   straddle_ras_tos_q;
    logic [p_tage_act_w-1:0]  straddle_tage_meta_q;

    // 1-cycle registered Align static JAL/C.J/C.JAL early redirect
    logic                     align_redir_valid_q;
    logic                     align_redir_is_call_q;
    logic                     align_redir_rvc_q;
    logic [p_fb_ptr_w-1:0]    align_redir_blk_idx_q;
    logic [P_XLEN-1:0]        align_redir_pc_q;
    logic [20:0]              align_redir_imm_q;
    logic [P_XLEN-1:0]        align_redir_target;
    logic [P_XLEN-1:0]        align_redir_link_pc;
    logic [p_ghr_act_w-1:0]   align_redir_ghr_q;
    logic [p_ras_ptr_w-1:0]   align_redir_ras_tos_q;
    logic                     align_j_fire;
    logic [P_XLEN-1:0]        align_j_pc;
    logic [20:0]              align_j_imm_lo;
    logic                     align_j_is_call;
    logic                     align_j_rvc;
    logic [p_fb_ptr_w-1:0]    fb_cur_blk_tail;

    // ------------------------------------------------------------------------
    // Fetch Buffer sizing & pointers
    // - 2-wide (p_lanes==2): 2-bank (4 pairs x 2 slots = 8 entries), 1R1W RAM32M
    //   with zero write crossbar and 1-bit sub-pair read mux.
    // - 3-wide (p_lanes==3): 4-bank interleaved 1R1W LUTRAM + 1W3R fb_blk_ram.
    // ------------------------------------------------------------------------
    localparam int p_fb_rows     = P_FB_DEPTH / p_fb_banks;
    localparam int p_fb_row_w    = (p_fb_rows > 1) ? $clog2(p_fb_rows) : 1;
    localparam int p_fb_pair_c_w = p_fb_row_w + 1;
    localparam int p_fb_main_w   = 4 + 31 + 1 + 1 + 1 + p_fb_ptr_w;
    localparam int p_fb_s0_w     = 4 + 32 + 1 + 1 + 1 + 1; // pc_lo, inst, rvc, ptak, excv, slot1_v
    localparam int p_fb_s1_w     = 3 + 32 + 1 + 1;         // pc_lo[3:1], inst, rvc, ptak
    localparam int p_fb_blk_w    = (P_XLEN - 4) + 4 + p_ghr_act_w + p_tage_act_w + p_ras_ptr_w;
    localparam int p_fb_pair_w   = p_fb_s0_w + p_fb_s1_w + p_fb_blk_w;

    logic                   fb_can_push_q;
    logic                   fb_can_push_nxt;

    logic                   align_can_step;
    logic                   align_busy;

    assign align_can_step  = align_valid_q && fb_can_push_q;
    assign align_busy      = align_valid_q && !(fb_can_push_q && align_last_beat);

    // ------------------------------------------------------------------------
    // IF1 control & next-PC mux
    // ------------------------------------------------------------------------
    logic                     bpu_hold_valid_q;
    logic                     bpu_hold_taken_q;
    logic [p_tgt_w-1:0]       bpu_hold_target_q;
    logic [2:0]               bpu_hold_br_offset_q;
    logic                     bpu_hold_straddle_q;

    logic                     s2_ovr_for_if2;
    logic                     s2_valid_for_if2;
    logic                     s2_valid_for_hold;
    logic                     bpu_take;
    logic                     bpu_s2_take;

    logic                     straddle_redir_valid_q;

    logic                     eff_pred_taken;
    logic                     eff_straddle_take;
    logic [P_XLEN-1:0]        eff_pred_target;
    logic [2:0]               eff_pred_br_offset;

    assign bpu_take          = bpu_o_pred_taken && ((bpu_o_pred_br_offset != 3'd7) || bpu_o_pred_is_rvc);
    assign bpu_s2_take       = bpu_o_s2_pred_taken && ((bpu_o_s2_pred_br_offset != 3'd7) || bpu_o_s2_pred_is_rvc);
    assign s2_ovr_for_if2    = bpu_o_s2_override_valid;
    assign s2_valid_for_if2  = bpu_o_s2_valid;
    assign s2_valid_for_hold = 1'b0;

    assign if1_req_valid = i_redirect_valid
        ? (!i_fence_i && i_itlb_req_ready)
        : (!align_redir_valid_q && !s2_ovr_for_if2 && i_itlb_req_ready);
    assign if1_fire      = if1_req_valid && icache_o_if1_ready;

    assign eff_pred_taken     = bpu_take;
    assign eff_straddle_take  = 1'b0;
    assign eff_pred_target    = bpu_o_pred_target;
    assign eff_pred_br_offset = bpu_o_pred_br_offset;

    logic              pc_adv_en;
    logic              pc_we;
    logic [P_XLEN-1:0] pc_nxt;

    assign pc_adv_en = !align_redir_valid_q && icache_o_if1_ready && i_itlb_req_ready;
    assign pc_we     = i_redirect_valid || align_redir_valid_q || s2_ovr_for_if2 || pc_adv_en;

    logic [P_XLEN-1:4]      eff_pc_seq_hi;
    logic                   unused_eff_pc_seq_co;
    logic                   redir_if1_fire;
    logic [P_XLEN-1:0]      straddle_tgt_full;
    logic [P_XLEN-1:0]      s2_ovr_tgt_full;
    logic [P_XLEN-1:0]      pc_nxt_no_ovr;
    logic [P_XLEN-1:0]      pc_nxt_s2_ovr;

    assign {unused_eff_pc_seq_co, eff_pc_seq_hi} = {1'b0, eff_pc[P_XLEN-1:4]} + {{(P_XLEN-4){1'b0}}, 1'b1};
    assign redir_if1_fire = (!i_fence_i) && i_itlb_req_ready && icache_o_if1_ready;

    generate
        if (P_XLEN > (p_tgt_w + 1)) begin : g_pc_tgt_win
            assign straddle_tgt_full = {if2_pc_q[P_XLEN-1:p_tgt_w+1], eff_if2_pred_target, 1'b0};
            assign s2_ovr_tgt_full   = {if2_pc_q[P_XLEN-1:p_tgt_w+1], bpu_o_s2_pred_target[p_tgt_w:1], 1'b0};
        end
        else begin : g_pc_tgt_full
            assign straddle_tgt_full = {eff_if2_pred_target, 1'b0};
            assign s2_ovr_tgt_full   = {bpu_o_s2_pred_target[p_tgt_w:1], 1'b0};
        end
    endgenerate

    always_comb begin
        if (i_redirect_valid) begin
            pc_nxt_no_ovr = redir_if1_fire ? {eff_pc_seq_hi, 4'b0000} : i_redirect_pc;
        end
        else if (straddle_redir_valid_q) begin
            pc_nxt_no_ovr = straddle_tgt_full;
        end
        else if (eff_pred_taken) begin
            pc_nxt_no_ovr = eff_pred_target;
        end
        else begin
            pc_nxt_no_ovr = {eff_pc_seq_hi, 4'b0000};
        end

        pc_nxt_s2_ovr = bpu_s2_take ? s2_ovr_tgt_full : {if2_seq_pc_hi_q, 4'b0000};
        pc_nxt        = ((!i_redirect_valid) && s2_ovr_for_if2) ? pc_nxt_s2_ovr : pc_nxt_no_ovr;
    end
    assign if2_resp_exc_valid = i_itlb_resp_exc_valid || icache_o_if2_err;
    assign if2_resp_exc_cause = i_itlb_resp_exc_valid ? i_itlb_resp_exc_cause : p_exc_inst_acc;
    assign if2_deliver_valid  = if2_valid_q && !i_redirect_valid &&
                                ((icache_o_if2_valid && (icache_o_if2_hit || icache_o_if2_err)) ||
                                 (i_itlb_resp_valid && i_itlb_resp_exc_valid));

    assign if2_stall = align_busy;

    // ------------------------------------------------------------------------
    // 16-Byte Instruction Aligner (2-wide or 3-wide, constant-indexed, zero $shiftx)
    // ------------------------------------------------------------------------
    logic [15:0] hw [0:7];
    logic [3:0]  step1 [0:7];
    logic [3:0]  step2 [0:7];

    // Pre-decode IF2 incoming 16B line halfword 32-bit flag & Align static JAL/C.J/C.JAL flag
    logic [7:0]            if2_hw_is32;
    logic [7:0]            align_hw_is_j;

    generate
        for (genvar h = 0; h < 8; h = h + 1) begin : g_hw_slice
            assign hw[h]            = align_data_q[h*16 +: 16];
            assign if2_hw_is32[h]   = (icache_o_if2_data[h*16 +: 2] == 2'b11);
            assign align_hw_is_j[h] = (hw[h][6:0] == 7'b1101111) ||
                                      ((hw[h][1:0] == 2'b01) &&
                                       ((hw[h][15:13] == 3'b101) ||
                                        ((P_XLEN == 32) && (hw[h][15:13] == 3'b001))));
        end

        for (genvar i = 0; i < 7; i = i + 1) begin : g_step1
            assign step1[i] = align_hw_is32_q[i] ? 4'(i + 2) : 4'(i + 1);
        end
        assign step1[7] = 4'd8;

        for (genvar i = 0; i < 7; i = i + 1) begin : g_step2
            if (i + 2 < 8) begin : g_s2_in
                assign step2[i] = align_hw_is32_q[i] ? step1[i + 2] : step1[i + 1];
            end
            else begin : g_s2_edge
                assign step2[i] = align_hw_is32_q[i] ? 4'd8 : step1[i + 1];
            end
        end
        assign step2[7] = 4'd8;
    endgenerate

    // Candidate push bundle (p_lanes = 2 or 3)
    logic              s_valid [0:p_lanes-1];
    logic [3:0]        s_pc_lo [0:p_lanes-1];
    logic [31:0]       s_inst  [0:p_lanes-1];
    logic              s_rvc   [0:p_lanes-1];
    logic              s_ptak      [0:p_lanes-1];
    logic              s_valid_eff [0:p_lanes-1];
    logic              s_ptak_eff  [0:p_lanes-1];
    logic              s_excv0;
    logic [3:0]        s_excc0;

    logic [3:0]        p0;
    logic [3:0]        p1;
    logic [3:0]        p2;
    logic [2:0]        align_next_offset;
    logic              set_straddle;
    logic              clr_straddle;
    logic [1:0]        push_cnt;

    logic              s0_is32;
    logic              s1_is32;
    logic              s0_straddle_end;
    logic              s1_straddle_end;
    logic              use_straddle;
    logic [3:0]        br_off_ext;
    logic              p1_gt_br;
    logic              p2_gt_br;
    logic              s0_pred_br;
    logic              s1_pred_br;
    assign p0           = {1'b0, align_offset_q};
    assign use_straddle = align_use_straddle_q;

    assign p1 = mux8_4(align_offset_q,
                       step1[0], step1[1], step1[2], step1[3],
                       step1[4], step1[5], step1[6], step1[7]);
    assign p2 = mux8_4(align_offset_q,
                       step2[0], step2[1], step2[2], step2[3],
                       step2[4], step2[5], step2[6], step2[7]);

    assign s0_is32         = align_hw_is32_q[p0[2:0]];
    assign s1_is32         = align_hw_is32_q[p1[2:0]];
    assign s0_straddle_end = !use_straddle && align_hw_is32_q[7] && (p0[2:0] == 3'd7);
    assign s1_straddle_end = (!p1[3]) && align_hw_is32_q[7] && (p1[2:0] == 3'd7);

    assign br_off_ext = {1'b0, align_pred_br_offset_q};
    assign p1_gt_br   = align_pred_taken_q && (p1 > br_off_ext);
    assign p2_gt_br   = align_pred_taken_q && (p2 > br_off_ext);

    assign s0_pred_br = use_straddle
                      ? (align_pred_taken_q && (align_pred_br_offset_q == 3'd0))
                      : p1_gt_br;
    assign s1_pred_br = p2_gt_br && !p1_gt_br;

    logic [15:0] s0_hw_lo;
    logic [15:0] s0_hw_hi;
    logic [15:0] s1_hw_lo;
    logic [15:0] s1_hw_hi;

    always_comb begin
        unique case (p0[2:0])
            3'd0: s0_hw_lo = hw[0];
            3'd1: s0_hw_lo = hw[1];
            3'd2: s0_hw_lo = hw[2];
            3'd3: s0_hw_lo = hw[3];
            3'd4: s0_hw_lo = hw[4];
            3'd5: s0_hw_lo = hw[5];
            3'd6: s0_hw_lo = hw[6];
            3'd7: s0_hw_lo = hw[7];
        endcase
        unique case (p0[2:0])
            3'd0: s0_hw_hi = hw[1];
            3'd1: s0_hw_hi = hw[2];
            3'd2: s0_hw_hi = hw[3];
            3'd3: s0_hw_hi = hw[4];
            3'd4: s0_hw_hi = hw[5];
            3'd5: s0_hw_hi = hw[6];
            3'd6: s0_hw_hi = hw[7];
            default: s0_hw_hi = 16'hx;
        endcase
        unique case (p1[2:0])
            3'd1: s1_hw_lo = hw[1];
            3'd2: s1_hw_lo = hw[2];
            3'd3: s1_hw_lo = hw[3];
            3'd4: s1_hw_lo = hw[4];
            3'd5: s1_hw_lo = hw[5];
            3'd6: s1_hw_lo = hw[6];
            3'd7: s1_hw_lo = hw[7];
            default: s1_hw_lo = 16'hx;
        endcase
        unique case (p1[2:0])
            3'd1: s1_hw_hi = hw[2];
            3'd2: s1_hw_hi = hw[3];
            3'd3: s1_hw_hi = hw[4];
            3'd4: s1_hw_hi = hw[5];
            3'd5: s1_hw_hi = hw[6];
            3'd6: s1_hw_hi = hw[7];
            default: s1_hw_hi = 16'hx;
        endcase
    end

    assign s_valid[0] = align_can_step && (align_exc_valid_q || !s0_straddle_end);
    assign s_valid[1] = align_can_step && !use_straddle && !align_exc_valid_q && !p1[3] && !p1_gt_br && !s1_straddle_end;

    assign s_pc_lo[0] = align_exc_valid_q ? align_pc_q[3:0] :
                        use_straddle      ? 4'd14 :
                                            {p0[2:0], 1'b0};
    assign s_pc_lo[1] = {p1[2:0], 1'b0};

    assign s_inst[0]  = {s0_hw_hi, s0_hw_lo};
    assign s_inst[1]  = {s1_hw_hi, s1_hw_lo};

    assign s_rvc[0]   = !align_exc_valid_q && !use_straddle && !s0_is32;
    assign s_rvc[1]   = !s1_is32;

    assign s_ptak[0]  = s_valid[0] && !align_exc_valid_q && s0_pred_br;
    assign s_ptak[1]  = s_valid[1] && s1_pred_br;

    logic              unused_align_misc;
    logic [P_XLEN-5:0] fb_w_pc_hi;

    assign unused_align_misc = p0[3] ^ (P_BTB_WAYS != 0) ^ (p_xlen_slices != 0) ^ (p_aj_slice_w != 0);
    assign fb_w_pc_hi        = use_straddle ? straddle_pc_hi_q : align_pc_q[P_XLEN-1:4];

    assign s_excv0    = align_exc_valid_q;
    assign s_excc0    = align_exc_valid_q ? align_exc_cause_q : 4'd0;

    assign clr_straddle = align_can_step && (align_exc_valid_q || use_straddle);

    logic       straddle_valid_nxt;
    logic       if2_use_straddle;

    assign straddle_valid_nxt     = set_straddle ? 1'b1 : (clr_straddle ? 1'b0 : straddle_valid_q);
    assign eff_if2_pc             = if2_pc_q;
    assign eff_if2_pred_taken     = s2_valid_for_if2 ? bpu_s2_take                               : if2_pred_taken_q;
    assign eff_if2_pred_br_offset = s2_valid_for_if2 ? bpu_o_s2_pred_br_offset                   : if2_pred_br_offset_q;
    assign eff_if2_pred_target    = s2_valid_for_if2 ? bpu_o_s2_pred_target[p_tgt_w:1]           : if2_pred_target_q;
    assign eff_if2_pred_ghr       = bpu_o_s2_pred_ghr[p_ghr_act_w-1:0];
    assign eff_if2_pred_ras_tos   = bpu_o_s2_pred_ras_tos;
    assign eff_if2_pred_tage_meta = bpu_o_s2_pred_tage_meta[p_tage_act_w-1:0];

    assign if2_use_straddle       = straddle_valid_nxt && (eff_if2_pc[3:1] == 3'd0) && !if2_resp_exc_valid;

    generate
        if (p_lanes == 2) begin : g_align_2w
            logic straddle_hit_sel;

            // In 2-wide mode, only offsets 5, 6, 7 can hit hw[7] in s0 or s1
            assign straddle_hit_sel = align_offset_q[2] &&
                ((align_offset_q[1:0] == 2'd3) ||
                 ((align_offset_q[1:0] == 2'd2) && !align_hw_is32_q[6]) ||
                 ((align_offset_q[1:0] == 2'd1) &&  align_hw_is32_q[5]));

            logic [1:0]  align_j_cand;
            logic        align_j_hit0;
            logic        align_j_hit1;
            logic        align_j_use_str;
            logic [2:0]  align_j_off;
            logic [31:0] align_j_inst;
            logic        unused_aj_lo;

            assign align_j_cand[0] = s_valid[0] && !align_exc_valid_q && !s_ptak[0] &&
                                     (use_straddle ? straddle_is_jal_q : align_hw_is_j[p0[2:0]]);
            assign align_j_cand[1] = s_valid[1] && !align_exc_valid_q && !s_ptak[1] &&
                                     align_hw_is_j[p1[2:0]];
            assign align_j_hit0    = 1'b0;
            assign align_j_hit1    = 1'b0;
            assign align_j_fire    = !i_redirect_valid && (align_j_hit0 || align_j_hit1);
            assign align_j_use_str = align_j_hit0 && use_straddle;
            assign align_j_off     = align_j_hit0 ? p0[2:0] : p1[2:0];
            assign align_j_pc      = align_j_use_str ? {straddle_pc_hi_q, 4'd14}
                                                     : {align_pc_q[P_XLEN-1:4], align_j_off, 1'b0};
            assign align_j_inst    = align_j_hit0 ? (use_straddle ? {hw[0], straddle_lo_q} : s_inst[0])
                                                  : s_inst[1];
            assign align_j_rvc     = align_j_hit0 ? s_rvc[0] : s_rvc[1];
            assign unused_aj_lo    = (^align_j_inst[1:0]);
            assign align_j_imm_lo  = align_j_rvc
                ? {{9{align_j_inst[12]}}, align_j_inst[12], align_j_inst[8], align_j_inst[10:9],
                   align_j_inst[6], align_j_inst[7], align_j_inst[2], align_j_inst[11], align_j_inst[5:3], 1'b0}
                : {align_j_inst[31], align_j_inst[19:12], align_j_inst[20], align_j_inst[30:21], 1'b0};
            assign align_j_is_call = align_j_rvc
                ? ((P_XLEN == 32) && (align_j_inst[15:13] == 3'b001))
                : ((align_j_inst[11:7] == 5'd1) || (align_j_inst[11:7] == 5'd5));

            assign s_valid_eff[0] = s_valid[0];
            assign s_valid_eff[1] = s_valid[1] && !align_j_hit0;
            assign s_ptak_eff[0]  = s_ptak[0] || align_j_hit0;
            assign s_ptak_eff[1]  = s_ptak[1] || align_j_hit1;

            assign set_straddle = align_can_step && !align_exc_valid_q && !align_pred_taken_q &&
                                  !align_j_fire && align_hw_is32_q[7] && straddle_hit_sel;

            assign push_cnt = s_valid_eff[1] ? 2'd2 :
                              s_valid_eff[0] ? 2'd1 :
                                               2'd0;

            assign align_next_offset = use_straddle ? 3'd1 : p2[2:0];
            assign align_last_beat   = align_exc_valid_q || (use_straddle ? s0_pred_br : (p2[3] || p2_gt_br));
        end
        else begin : g_align_3w
            logic [3:0]  step3 [0:7];
            logic [3:0]  p3;
            logic        s2_is32;
            logic        s2_straddle_end;
            logic        p3_gt_br;
            logic        s2_pred_br;
            logic [15:0] s2_hw_lo;
            logic [15:0] s2_hw_hi;
            logic [2:0]  p2_hi_idx;
            logic        unused_p2h;
            logic        straddle_hit_3;
            logic        straddle_hit_4;
            logic        straddle_hit_5;
            logic        straddle_hit_6;
            logic        straddle_hit_hi;
            logic        straddle_hit_sel;

            for (genvar i = 0; i < 7; i = i + 1) begin : g_step3
                if (i + 2 < 8) begin : g_s3_in
                    assign step3[i] = align_hw_is32_q[i] ? step2[i + 2] : step2[i + 1];
                end
                else begin : g_s3_edge
                    assign step3[i] = align_hw_is32_q[i] ? 4'd8 : step2[i + 1];
                end
            end
            assign step3[7] = 4'd8;

            assign p3 = mux8_4(align_offset_q,
                               step3[0], step3[1], step3[2], step3[3],
                               step3[4], step3[5], step3[6], step3[7]);

            assign s2_is32         = align_hw_is32_q[p2[2:0]];
            assign s2_straddle_end = (!p2[3]) && align_hw_is32_q[7] && (p2[2:0] == 3'd7);
            assign p3_gt_br        = align_pred_taken_q && (p3 > br_off_ext);
            assign s2_pred_br      = p3_gt_br && !p2_gt_br;

            assign {unused_p2h, p2_hi_idx} = 4'd0;
            always_comb begin
                unique case (p2[2:0])
                    3'd2: s2_hw_lo = hw[2];
                    3'd3: s2_hw_lo = hw[3];
                    3'd4: s2_hw_lo = hw[4];
                    3'd5: s2_hw_lo = hw[5];
                    3'd6: s2_hw_lo = hw[6];
                    3'd7: s2_hw_lo = hw[7];
                    default: s2_hw_lo = 16'hx;
                endcase
                unique case (p2[2:0])
                    3'd2: s2_hw_hi = hw[3];
                    3'd3: s2_hw_hi = hw[4];
                    3'd4: s2_hw_hi = hw[5];
                    3'd5: s2_hw_hi = hw[6];
                    3'd6: s2_hw_hi = hw[7];
                    default: s2_hw_hi = 16'hx;
                endcase
            end

            assign s_valid[2] = align_can_step && !use_straddle && !align_exc_valid_q && !p2[3] && !p2_gt_br && !s2_straddle_end;
            assign s_pc_lo[2] = {p2[2:0], 1'b0};
            assign s_inst[2]  = {s2_hw_hi, s2_hw_lo};
            assign s_rvc[2]   = !s2_is32;
            assign s_ptak[2]  = s_valid[2] && s2_pred_br;

            assign straddle_hit_3   = 1'b0;
            assign straddle_hit_4   = 1'b0;
            assign straddle_hit_5   = 1'b0;
            assign straddle_hit_6   = 1'b0;
            assign straddle_hit_hi  = 1'b0;
            assign straddle_hit_sel = s0_straddle_end || (!use_straddle && (s1_straddle_end || s2_straddle_end));

            logic [2:0]  align_j_cand;
            logic        align_j_hit0;
            logic        align_j_hit1;
            logic        align_j_hit2;
            logic        align_j_use_str;
            logic [2:0]  align_j_off;
            logic [31:0] align_j_inst;
            logic        unused_aj_lo;

            assign align_j_cand[0] = s_valid[0] && !align_exc_valid_q && !s_ptak[0] &&
                                     (use_straddle ? straddle_is_jal_q : align_hw_is_j[p0[2:0]]);
            assign align_j_cand[1] = s_valid[1] && !align_exc_valid_q && !s_ptak[1] &&
                                     align_hw_is_j[p1[2:0]];
            assign align_j_cand[2] = s_valid[2] && !align_exc_valid_q && !s_ptak[2] &&
                                     align_hw_is_j[p2[2:0]];
            assign align_j_hit0    = 1'b0;
            assign align_j_hit1    = 1'b0;
            assign align_j_hit2    = 1'b0;
            assign align_j_fire    = !i_redirect_valid && (align_j_hit0 || align_j_hit1 || align_j_hit2);
            assign align_j_use_str = align_j_hit0 && use_straddle;
            assign align_j_off     = align_j_hit0 ? p0[2:0] : (align_j_hit1 ? p1[2:0] : p2[2:0]);
            assign align_j_pc      = align_j_use_str ? {straddle_pc_hi_q, 4'd14}
                                                     : {align_pc_q[P_XLEN-1:4], align_j_off, 1'b0};
            assign align_j_inst    = align_j_hit0 ? (use_straddle ? {hw[0], straddle_lo_q} : s_inst[0])
                                   : (align_j_hit1 ? s_inst[1] : s_inst[2]);
            assign align_j_rvc     = align_j_hit0 ? s_rvc[0] : (align_j_hit1 ? s_rvc[1] : s_rvc[2]);
            assign unused_aj_lo    = (^align_j_inst[1:0]);
            assign align_j_imm_lo  = align_j_rvc
                ? {{9{align_j_inst[12]}}, align_j_inst[12], align_j_inst[8], align_j_inst[10:9],
                   align_j_inst[6], align_j_inst[7], align_j_inst[2], align_j_inst[11], align_j_inst[5:3], 1'b0}
                : {align_j_inst[31], align_j_inst[19:12], align_j_inst[20], align_j_inst[30:21], 1'b0};
            assign align_j_is_call = align_j_rvc
                ? ((P_XLEN == 32) && (align_j_inst[15:13] == 3'b001))
                : ((align_j_inst[11:7] == 5'd1) || (align_j_inst[11:7] == 5'd5));

            assign s_valid_eff[0] = s_valid[0];
            assign s_valid_eff[1] = s_valid[1] && !align_j_hit0;
            assign s_valid_eff[2] = s_valid[2] && !align_j_hit0 && !align_j_hit1;
            assign s_ptak_eff[0]  = s_ptak[0] || align_j_hit0;
            assign s_ptak_eff[1]  = s_ptak[1] || align_j_hit1;
            assign s_ptak_eff[2]  = s_ptak[2] || align_j_hit2;

            assign set_straddle = align_can_step && !align_exc_valid_q && !align_pred_taken_q &&
                                  !align_j_fire && align_hw_is32_q[7] && straddle_hit_sel;

            assign push_cnt = s_valid_eff[2] ? 2'd3 :
                              s_valid_eff[1] ? 2'd2 :
                              s_valid_eff[0] ? 2'd1 :
                                               2'd0;

            assign align_next_offset = use_straddle ? 3'd1 : p3[2:0];
            assign align_last_beat   = align_exc_valid_q || (use_straddle ? s0_pred_br : (p3[3] || p3_gt_br));
        end
    endgenerate

    // Cycle T+1: Align static JAL/C.J/C.JAL redirect target & CALL link PC (clean CARRY4 adders)
    logic unused_ar_tco;
    logic unused_ar_lco;
    assign {unused_ar_tco, align_redir_target}  = {1'b0, align_redir_pc_q}
                                                + {1'b0, {{(P_XLEN-21){align_redir_imm_q[20]}}, align_redir_imm_q}};
    assign {unused_ar_lco, align_redir_link_pc} = {1'b0, align_redir_pc_q}
                                                + {1'b0, (align_redir_rvc_q ? P_XLEN'(2) : P_XLEN'(4))};

    // ------------------------------------------------------------------------
    // Fetch Buffer Storage, Read/Write, and Pointer Control
    // ------------------------------------------------------------------------
    logic [p_ghr_act_w-1:0]  fb_w_ghr;
    logic [p_tage_act_w-1:0] fb_w_tage;
    logic [p_ras_ptr_w-1:0]  fb_w_ras;
    assign fb_w_ghr  = use_straddle ? straddle_ghr_q       : align_pred_ghr_q;
    assign fb_w_tage = use_straddle ? straddle_tage_meta_q : align_pred_tage_meta_q;
    assign fb_w_ras  = use_straddle ? straddle_ras_tos_q   : align_pred_ras_tos_q;

    // Control & valid registers (reset + redirect flush)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_q                   <= P_RESET_PC;
            bpu_hold_valid_q       <= 1'b0;
            bpu_hold_straddle_q    <= 1'b0;
            straddle_redir_valid_q <= 1'b0;
            if2_valid_q            <= 1'b0;
            align_valid_q          <= 1'b0;
            align_use_straddle_q   <= 1'b0;
            straddle_valid_q       <= 1'b0;
            align_redir_valid_q    <= 1'b0;
            fb_can_push_q          <= 1'b1;
        end
        else begin
            // IF1 PC update
            if (pc_we) begin
                pc_q <= pc_nxt;
            end

            if (i_redirect_valid) begin
                bpu_hold_valid_q       <= 1'b0;
                bpu_hold_straddle_q    <= 1'b0;
                straddle_redir_valid_q <= 1'b0;
                if2_valid_q            <= if1_fire;
                align_valid_q          <= 1'b0;
                align_use_straddle_q   <= 1'b0;
                straddle_valid_q       <= 1'b0;
                align_redir_valid_q    <= 1'b0;
                fb_can_push_q          <= 1'b1;
            end
            else begin
                align_redir_valid_q <= align_j_fire;
                fb_can_push_q       <= fb_can_push_nxt;

                if (align_redir_valid_q) begin
                    bpu_hold_valid_q       <= 1'b0;
                    bpu_hold_straddle_q    <= 1'b0;
                    straddle_redir_valid_q <= 1'b0;
                    if2_valid_q            <= 1'b0;
                    align_valid_q          <= 1'b0;
                    align_use_straddle_q   <= 1'b0;
                    straddle_valid_q       <= 1'b0;
                end
                else begin
                // BPU 1-entry stall hold valid
                if (i_fence_i || if1_fire || s2_ovr_for_if2) begin
                    bpu_hold_valid_q    <= 1'b0;
                    bpu_hold_straddle_q <= 1'b0;
                end
                else if (1'b0) begin
                    bpu_hold_valid_q    <= 1'b0;
                    bpu_hold_straddle_q <= 1'b0;
                end
                else if (s2_valid_for_hold) begin
                    bpu_hold_straddle_q <= bpu_o_s2_straddle_take;
                end

                // Straddle redirect valid
                if (i_fence_i) begin
                    straddle_redir_valid_q <= 1'b0;
                end
                else if (s2_ovr_for_if2) begin
                    straddle_redir_valid_q <= bpu_o_s2_straddle_take;
                end
                else if (if1_fire) begin
                    if (straddle_redir_valid_q) begin
                        straddle_redir_valid_q <= 1'b0;
                    end
                    else if (eff_straddle_take) begin
                        straddle_redir_valid_q <= 1'b1;
                    end
                end

                // IF1 -> IF2 valid
                if (!if2_stall && icache_o_if1_ready) begin
                    if2_valid_q <= if1_fire;
                end

                // IF2 -> Aligner valid & step state
                if (align_j_fire) begin
                    align_valid_q        <= 1'b0;
                    align_use_straddle_q <= 1'b0;
                end
                else if (!align_busy) begin
                    if (if2_deliver_valid) begin
                        align_valid_q        <= 1'b1;
                        align_use_straddle_q <= if2_use_straddle;
                    end
                    else begin
                        align_valid_q        <= 1'b0;
                        align_use_straddle_q <= 1'b0;
                    end
                end
                else if (align_can_step) begin
                    align_use_straddle_q <= 1'b0;
                end

                // Straddle valid
                if (align_j_fire) begin
                    straddle_valid_q <= 1'b0;
                end
                else if (set_straddle) begin
                    straddle_valid_q <= 1'b1;
                end
                else if (clr_straddle) begin
                    straddle_valid_q <= 1'b0;
                end
                end
            end
        end
    end

    // Datapath registers (no reset, no i_redirect_valid gating; qualified by *_valid_q)
    always_ff @(posedge clk) begin
        // Only capture S2 straddle target for next-cycle straddle_redir_valid_q
        // (straddle line beat 1 uses straddle_ghr/ras/tage_q, not align_pred_*)
        if (s2_ovr_for_if2 && bpu_o_s2_straddle_take) begin
            bpu_hold_target_q <= bpu_o_s2_pred_target[p_tgt_w:1];
        end

        if (if1_fire) begin
            if2_pc_q             <= eff_pc;
            if2_seq_pc_hi_q      <= eff_pc_seq_hi;
            if2_pred_taken_q     <= i_redirect_valid ? 1'b0 : (straddle_redir_valid_q ? 1'b1 : eff_pred_taken);
            if2_pred_br_offset_q <= straddle_redir_valid_q ? 3'd0 : eff_pred_br_offset;
        end
        else if (s2_valid_for_if2) begin
            if2_pred_taken_q     <= bpu_s2_take;
            if2_pred_br_offset_q <= bpu_o_s2_pred_br_offset;
        end

        if (if1_fire) begin
            if2_pred_target_q <= straddle_redir_valid_q ? bpu_hold_target_q : eff_pred_target[p_tgt_w:1];
        end
        else if (s2_valid_for_if2) begin
            if2_pred_target_q <= bpu_o_s2_pred_target[p_tgt_w:1];
        end

        if (!align_busy) begin
            align_data_q           <= icache_o_if2_data;
            align_hw_is32_q        <= if2_hw_is32;
            align_pc_q             <= eff_if2_pc;
            align_exc_valid_q      <= if2_resp_exc_valid;
            align_exc_cause_q      <= if2_resp_exc_cause;
            align_pred_taken_q     <= eff_if2_pred_taken;
            align_pred_target_q    <= eff_if2_pred_target;
            align_pred_br_offset_q <= eff_if2_pred_br_offset;
            align_pred_ghr_q       <= eff_if2_pred_ghr;
            align_pred_ras_tos_q   <= eff_if2_pred_ras_tos;
            align_pred_tage_meta_q <= eff_if2_pred_tage_meta;
            align_offset_q         <= eff_if2_pc[3:1];
        end
        else if (align_can_step) begin
            align_offset_q  <= align_next_offset;
        end

        if (align_valid_q && set_straddle) begin
            straddle_is_jal_q    <= align_hw_is_j[7];
            straddle_lo_q        <= hw[7];
            straddle_pc_hi_q     <= align_pc_q[P_XLEN-1:4];
            straddle_ghr_q       <= align_pred_ghr_q;
            straddle_ras_tos_q   <= align_pred_ras_tos_q;
            straddle_tage_meta_q <= align_pred_tage_meta_q;
        end

        if (align_j_fire) begin
            align_redir_is_call_q <= align_j_is_call;
            align_redir_rvc_q     <= align_j_rvc;
            align_redir_blk_idx_q <= fb_cur_blk_tail;
            align_redir_pc_q      <= align_j_pc;
            align_redir_imm_q     <= align_j_imm_lo;
            align_redir_ghr_q     <= fb_w_ghr;
            align_redir_ras_tos_q <= fb_w_ras;
        end
    end
    // 3-way RVC decompression moved to Fetch Buffer write side (cuts RVC out of IF2->ID->ZMV->ICQ path)
    logic [31:0] s_inst_exp [0:p_lanes-1];
    generate
        for (genvar k = 0; k < p_lanes; k = k + 1) begin : g_rvc_wr_exp
            logic [15:0] c_inst;
            logic [1:0]  op;
            logic [2:0]  funct3;
            logic [4:0]  rd;
            logic [4:0]  rs1;
            logic [4:0]  rs2;
            logic [4:0]  rd_p;
            logic [4:0]  rs1_p;
            logic [4:0]  rs2_p;

            logic [11:0] imm_addi;
            logic [11:0] imm_addi4spn;
            logic [11:0] imm_addi16sp;
            logic [19:0] imm_lui;
            logic [11:0] imm_lw;
            logic [11:0] imm_ld;
            logic [11:0] imm_lwsp;
            logic [11:0] imm_ldsp;
            logic [11:0] imm_swsp;
            logic [11:0] imm_sdsp;
            logic [20:1] imm_j;
            logic [12:1] imm_b;
            logic [11:0] shamt;

            logic        addi4spn_nz;
            logic        rd_nz;
            logic        rd_is_sp;
            logic        rs2_z;
            logic        rs1_nz;
            logic        v_q0_lo;
            logic        v_q0_hi;
            logic        v_q1_lo;
            logic        v_q1_hi;
            logic        v_q2_lo;
            logic        v_q2_hi;
            logic        v_lo_half;
            logic        v_hi_half;
            logic        rvc_valid;

            logic [31:0] q0_lo;
            logic [31:0] q0_hi;
            logic [31:0] q1_ar_lo;
            logic [31:0] q1_ar_hi;
            logic [31:0] inst_q1_arith_r;
            logic [31:0] inst_q1_arith;
            logic [31:0] q1_lo;
            logic [31:0] q1_hi;
            logic [31:0] q2_m_lo;
            logic [31:0] q2_m_hi;
            logic [31:0] inst_q2_misc;
            logic [31:0] q2_lo;
            logic [31:0] q2_hi;
            logic [31:0] inst_lo_half;
            logic [31:0] inst_hi_half;
            logic [31:0] inst_raw;
            logic [31:0] decomp_inst_k;

            assign c_inst = s_inst[k][15:0];
            assign op     = c_inst[1:0];
            assign funct3 = c_inst[15:13];
            assign rd     = c_inst[11:7];
            assign rs1    = c_inst[11:7];
            assign rs2    = c_inst[6:2];
            assign rd_p   = {2'b01, c_inst[4:2]};
            assign rs1_p  = {2'b01, c_inst[9:7]};
            assign rs2_p  = {2'b01, c_inst[4:2]};

            assign imm_addi     = {{6{c_inst[12]}}, c_inst[12], c_inst[6:2]};
            assign imm_addi4spn = {2'b00, c_inst[10:7], c_inst[12:11], c_inst[5], c_inst[6], 2'b00};
            assign imm_addi16sp = {{3{c_inst[12]}}, c_inst[4:3], c_inst[5], c_inst[2], c_inst[6], 4'b0000};
            assign imm_lui      = {{14{c_inst[12]}}, c_inst[12], c_inst[6:2]};
            assign imm_lw       = {5'b00000, c_inst[5], c_inst[12:10], c_inst[6], 2'b00};
            assign imm_ld       = {4'b0000, c_inst[6:5], c_inst[12:10], 3'b000};
            assign imm_lwsp     = {4'b0000, c_inst[3:2], c_inst[12], c_inst[6:4], 2'b00};
            assign imm_ldsp     = {3'b000, c_inst[4:2], c_inst[12], c_inst[6:5], 3'b000};
            assign imm_swsp     = {4'b0000, c_inst[8:7], c_inst[12:9], 2'b00};
            assign imm_sdsp     = {3'b000, c_inst[9:7], c_inst[12:10], 3'b000};
            assign imm_j        = {{9{c_inst[12]}}, c_inst[12], c_inst[8], c_inst[10:9], c_inst[6],
                                   c_inst[7], c_inst[2], c_inst[11], c_inst[5:3]};
            assign imm_b        = {{4{c_inst[12]}}, c_inst[12], c_inst[6:5], c_inst[2],
                                   c_inst[11:10], c_inst[4:3]};
            assign shamt        = {6'b000000, c_inst[12], c_inst[6:2]};

            assign addi4spn_nz = (c_inst[12:5] != 8'b0);
            assign rd_nz       = (rd != 5'd0);
            assign rd_is_sp    = (rd == 5'd2);
            assign rs2_z       = (rs2 == 5'd0);
            assign rs1_nz      = (rs1 != 5'd0);

            assign v_q0_lo = (funct3[1:0] == 2'b00) ? addi4spn_nz :
                             (funct3[1:0] == 2'b10) ? 1'b1 :
                             (funct3[1:0] == 2'b11) ? (P_XLEN == 64) :
                                                      1'b0;
            assign v_q0_hi = (funct3[1:0] == 2'b10) || ((funct3[1:0] == 2'b11) && (P_XLEN == 64));
            assign v_q1_lo = (funct3[1:0] != 2'b11) || rd_nz;
            assign v_q1_hi = (P_XLEN == 64)
                ? !((funct3[1:0] == 2'b00) && (c_inst[11:10] == 2'b11) && c_inst[12] && c_inst[6])
                : !((funct3[1:0] == 2'b00) && c_inst[12] && (c_inst[11:10] != 2'b10));
            assign v_q2_lo = (funct3[1:0] == 2'b00) ? ((P_XLEN == 64) || !c_inst[12]) :
                             (funct3[1:0] == 2'b10) ? rd_nz :
                             (funct3[1:0] == 2'b11) ? ((P_XLEN == 64) && rd_nz) :
                                                      1'b0;
            assign v_q2_hi = (funct3[1:0] == 2'b00) ? (c_inst[12] || !rs2_z || rs1_nz) :
                             (funct3[1:0] == 2'b10) ? 1'b1 :
                             (funct3[1:0] == 2'b11) ? (P_XLEN == 64) :
                                                      1'b0;

            assign v_lo_half = op[1] ? (op[0] ? 1'b0 : v_q2_lo) : (op[0] ? v_q1_lo : v_q0_lo);
            assign v_hi_half = op[1] ? (op[0] ? 1'b0 : v_q2_hi) : (op[0] ? v_q1_hi : v_q0_hi);
            assign rvc_valid = funct3[2] ? v_hi_half : v_lo_half;

            assign q0_lo = funct3[1] ? (funct3[0] ? enc_i(imm_ld, rs1_p, 3'b011, rd_p, 7'b0000011)
                                                  : enc_i(imm_lw, rs1_p, 3'b010, rd_p, 7'b0000011))
                                     : enc_i(imm_addi4spn, 5'd2, 3'b000, rd_p, 7'b0010011);
            assign q0_hi = funct3[0] ? enc_s(imm_ld, rs2_p, rs1_p, 3'b011)
                                     : enc_s(imm_lw, rs2_p, rs1_p, 3'b010);

            assign q1_ar_lo = mux4(c_inst[6:5],
                                   enc_r(7'b0100000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0110011),
                                   enc_r(7'b0000000, rs2_p, rs1_p, 3'b100, rs1_p, 7'b0110011),
                                   enc_r(7'b0000000, rs2_p, rs1_p, 3'b110, rs1_p, 7'b0110011),
                                   enc_r(7'b0000000, rs2_p, rs1_p, 3'b111, rs1_p, 7'b0110011));
            assign q1_ar_hi = c_inst[5] ? enc_r(7'b0000000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0111011)
                                        : enc_r(7'b0100000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0111011);
            assign inst_q1_arith_r = c_inst[12] ? q1_ar_hi : q1_ar_lo;
            assign inst_q1_arith   = mux4(c_inst[11:10],
                                          enc_i({6'b000000, c_inst[12], c_inst[6:2]}, rs1_p, 3'b101, rs1_p, 7'b0010011),
                                          enc_i({6'b010000, c_inst[12], c_inst[6:2]}, rs1_p, 3'b101, rs1_p, 7'b0010011),
                                          enc_i(imm_addi, rs1_p, 3'b111, rs1_p, 7'b0010011),
                                          inst_q1_arith_r);

            assign q1_lo = mux4(funct3[1:0],
                                enc_i(imm_addi, rs1, 3'b000, rd, 7'b0010011),
                                (P_XLEN == 32) ? enc_j(imm_j, 5'd1)
                                               : enc_i(imm_addi, rs1, 3'b000, rd, 7'b0011011),
                                enc_i(imm_addi, 5'd0, 3'b000, rd, 7'b0010011),
                                rd_is_sp ? enc_i(imm_addi16sp, 5'd2, 3'b000, 5'd2, 7'b0010011)
                                         : enc_u(imm_lui, rd, 7'b0110111));
            assign q1_hi = mux4(funct3[1:0],
                                inst_q1_arith,
                                enc_j(imm_j, 5'd0),
                                enc_b(imm_b, 5'd0, rs1_p, 3'b000),
                                enc_b(imm_b, 5'd0, rs1_p, 3'b001));

            assign q2_m_lo = rs2_z ? enc_i(12'b0, rs1, 3'b000, 5'd0, 7'b1100111)
                                   : enc_r(7'b0000000, rs2, 5'd0, 3'b000, rd, 7'b0110011);
            assign q2_m_hi = rs2_z ? (rs1_nz ? enc_i(12'b0, rs1, 3'b000, 5'd1, 7'b1100111) : p_inst_ebreak)
                                   : enc_r(7'b0000000, rs2, rd, 3'b000, rd, 7'b0110011);
            assign inst_q2_misc = c_inst[12] ? q2_m_hi : q2_m_lo;

            assign q2_lo = funct3[1] ? (funct3[0] ? enc_i(imm_ldsp, 5'd2, 3'b011, rd, 7'b0000011)
                                                  : enc_i(imm_lwsp, 5'd2, 3'b010, rd, 7'b0000011))
                                     : enc_i(shamt, rs1, 3'b001, rd, 7'b0010011);
            assign q2_hi = funct3[1] ? (funct3[0] ? enc_s(imm_sdsp, rs2, 5'd2, 3'b011)
                                                  : enc_s(imm_swsp, rs2, 5'd2, 3'b010))
                                     : inst_q2_misc;

            assign inst_lo_half  = 32'd0;
            assign inst_hi_half  = 32'd0;
            always_comb begin
                if (op == 2'b11) begin
                    inst_raw = s_inst[k];
                end
                else begin
                    unique case ({op, funct3})
                        5'b00_000: inst_raw = enc_i(imm_addi4spn, 5'd2, 3'b000, rd_p, 7'b0010011);
                        5'b00_010: inst_raw = enc_i(imm_lw, rs1_p, 3'b010, rd_p, 7'b0000011);
                        5'b00_011: inst_raw = enc_i(imm_ld, rs1_p, 3'b011, rd_p, 7'b0000011);
                        5'b00_110: inst_raw = enc_s(imm_lw, rs2_p, rs1_p, 3'b010);
                        5'b00_111: inst_raw = enc_s(imm_ld, rs2_p, rs1_p, 3'b011);
                        5'b01_000: inst_raw = enc_i(imm_addi, rs1, 3'b000, rd, 7'b0010011);
                        5'b01_001: inst_raw = (P_XLEN == 32) ? enc_j(imm_j, 5'd1)
                                                             : enc_i(imm_addi, rs1, 3'b000, rd, 7'b0011011);
                        5'b01_010: inst_raw = enc_i(imm_addi, 5'd0, 3'b000, rd, 7'b0010011);
                        5'b01_011: inst_raw = rd_is_sp ? enc_i(imm_addi16sp, 5'd2, 3'b000, 5'd2, 7'b0010011)
                                                       : enc_u(imm_lui, rd, 7'b0110111);
                        5'b01_100: inst_raw = inst_q1_arith;
                        5'b01_101: inst_raw = enc_j(imm_j, 5'd0);
                        5'b01_110: inst_raw = enc_b(imm_b, 5'd0, rs1_p, 3'b000);
                        5'b01_111: inst_raw = enc_b(imm_b, 5'd0, rs1_p, 3'b001);
                        5'b10_000: inst_raw = enc_i(shamt, rs1, 3'b001, rd, 7'b0010011);
                        5'b10_010: inst_raw = enc_i(imm_lwsp, 5'd2, 3'b010, rd, 7'b0000011);
                        5'b10_011: inst_raw = enc_i(imm_ldsp, 5'd2, 3'b011, rd, 7'b0000011);
                        5'b10_100: inst_raw = inst_q2_misc;
                        5'b10_110: inst_raw = enc_s(imm_swsp, rs2, 5'd2, 3'b010);
                        5'b10_111: inst_raw = enc_s(imm_sdsp, rs2, 5'd2, 3'b011);
                        default:   inst_raw = 32'hx;
                    endcase
                end
            end
            logic unused_inst_raw_lo;
            assign unused_inst_raw_lo = ^inst_raw[1:0];
            assign decomp_inst_k      = {inst_raw[31:2], {2{(op == 2'b11) || rvc_valid}}};
            if (k == 0) begin : g_exp_l0
                assign s_inst_exp[0] = use_straddle ? {hw[0], straddle_lo_q} : decomp_inst_k;
            end
            else begin : g_exp_lk
                assign s_inst_exp[k] = decomp_inst_k;
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Fetch Buffer RAMs & Pointer FSM (2-bank pair queue for 2-wide, 4-bank for 3-wide)
    // ------------------------------------------------------------------------
    generate
        if (p_lanes == 2) begin : g_fb_2bank
            // 2-bank 1R1W RAM32M (4 rows/bank = 8 instruction slots) + 1R1W fb_blk_ram
            // Bank 0 holds slot 0, Bank 1 holds slot 1: zero write crossbar, 1-lane read mux.
            logic [p_fb_row_w-1:0]    fb_head_q;
            logic [p_fb_row_w-1:0]    fb_tail_q;
            logic [p_fb_pair_c_w-1:0] fb_count_q;
            logic                     fb_head_sub_q;

            logic [p_fb_pair_w-1:0]   fb_pair_ram [0:p_fb_rows-1];
            logic [p_tgt_w-1:0]       fb_tgt_ram  [0:p_fb_rows-1];

            logic                     fb_push;
            logic                     fb_not_empty;
            logic [3:0]               rd_pc_lo_0;
            logic [31:0]              rd_inst_0;
            logic                     rd_rvc_0;
            logic                     rd_ptak_0;
            logic                     rd_excv_0;
            logic                     rd_slot1_v;
            logic [2:0]               rd_pc_lo_1;
            logic [31:0]              rd_inst_1;
            logic                     rd_rvc_1;
            logic                     rd_ptak_1;
            logic [P_XLEN-5:0]        rd_pc_hi;
            logic [p_tgt_w-1:0]       rd_tgt_hi;
            logic [3:0]               rd_exc_cause;
            logic [p_ghr_act_w-1:0]   rd_ghr_act;
            logic [p_tage_act_w-1:0]  rd_tage_act;
            logic [p_ras_ptr_w-1:0]   rd_ras_tos;

            logic                     pop_0;
            logic                     pop_1;
            logic                     fb_pop_pair;
            logic                     fb_head_sub_nxt;
            logic [p_fb_row_w-1:0]    fb_head_nxt;
            logic [p_fb_row_w-1:0]    fb_tail_nxt;
            logic [p_fb_pair_c_w-1:0] fb_count_nxt;
            logic                     unused_id_ready_hi;
            logic                     unused_push_cnt_2w;
            logic                     unused_fb_hw;

            assign unused_id_ready_hi = (^i_id_ready[P_FETCH_W-1:2]);
            assign unused_push_cnt_2w = (^push_cnt);
            assign unused_fb_hw       = (^p_fb_high_water);

            assign fb_cur_blk_tail = p_fb_ptr_w'(fb_tail_q);
            assign fb_push         = s_valid_eff[0];
            assign fb_not_empty    = (fb_count_q != {p_fb_pair_c_w{1'b0}});

            logic unused_s1_pc_bit0;
            assign unused_s1_pc_bit0 = s_pc_lo[1][0];

            always_ff @(posedge clk) begin
                if (fb_push) begin
                    fb_pair_ram[fb_tail_q] <= {
                        s_pc_lo[0], s_inst_exp[0], s_rvc[0], s_ptak_eff[0], s_excv0, s_valid_eff[1],
                        s_pc_lo[1][3:1], s_inst_exp[1], s_rvc[1], s_ptak_eff[1],
                        fb_w_pc_hi, s_excc0, fb_w_ghr, fb_w_tage, fb_w_ras
                    };
                end
                if (align_redir_valid_q) begin
                    fb_tgt_ram[align_redir_blk_idx_q[p_fb_row_w-1:0]] <= align_redir_target[p_tgt_w:1];
                end
                else if (fb_push) begin
                    fb_tgt_ram[fb_tail_q] <= align_pred_target_q;
                end
            end

            assign {
                rd_pc_lo_0, rd_inst_0, rd_rvc_0, rd_ptak_0, rd_excv_0, rd_slot1_v,
                rd_pc_lo_1, rd_inst_1, rd_rvc_1, rd_ptak_1,
                rd_pc_hi, rd_exc_cause, rd_ghr_act, rd_tage_act, rd_ras_tos
            } = fb_pair_ram[fb_head_q];
            assign rd_tgt_hi = (align_redir_valid_q && (fb_head_q == align_redir_blk_idx_q[p_fb_row_w-1:0]))
                             ? align_redir_target[p_tgt_w:1]
                             : fb_tgt_ram[fb_head_q];

            assign o_fb_valid[0]                        = fb_not_empty;
            assign o_fb_valid[1]                        = fb_not_empty && !fb_head_sub_q && rd_slot1_v;
            assign o_fb_inst[0*32 +: 32]                = fb_head_sub_q ? rd_inst_1 : rd_inst_0;
            assign o_fb_inst[1*32 +: 32]                = rd_inst_1;
            assign o_fb_pc[0*P_XLEN +: P_XLEN]          = {rd_pc_hi, fb_head_sub_q ? {rd_pc_lo_1, 1'b0} : rd_pc_lo_0};
            assign o_fb_pc[1*P_XLEN +: P_XLEN]          = {rd_pc_hi, rd_pc_lo_1, 1'b0};
            assign o_fb_is_rvc[0]                       = fb_head_sub_q ? rd_rvc_1  : rd_rvc_0;
            assign o_fb_is_rvc[1]                       = rd_rvc_1;
            assign o_fb_pred_taken[0]                   = fb_head_sub_q ? rd_ptak_1 : rd_ptak_0;
            assign o_fb_pred_taken[1]                   = rd_ptak_1;
            assign o_fb_exc_valid[0]                    = !fb_head_sub_q && rd_excv_0;
            assign o_fb_exc_valid[1]                    = 1'b0;
            assign o_fb_pred_target[0*P_XLEN +: P_XLEN] = {rd_pc_hi[P_XLEN-5:p_tgt_w-3], rd_tgt_hi, 1'b0};
            assign o_fb_pred_target[1*P_XLEN +: P_XLEN] = {rd_pc_hi[P_XLEN-5:p_tgt_w-3], rd_tgt_hi, 1'b0};
            assign o_fb_exc_cause[0*4 +: 4]             = rd_exc_cause;
            assign o_fb_exc_cause[1*4 +: 4]             = rd_exc_cause;
            assign o_fb_pred_ras_tos[0*p_ras_ptr_w +: p_ras_ptr_w] = rd_ras_tos;
            assign o_fb_pred_ras_tos[1*p_ras_ptr_w +: p_ras_ptr_w] = rd_ras_tos;

            if (P_GHR_BITS > p_ghr_act_w) begin : g_ghr_zext_2w
                assign o_fb_pred_ghr[0*P_GHR_BITS +: P_GHR_BITS] =
                    {{(P_GHR_BITS - p_ghr_act_w){1'b0}}, rd_ghr_act};
                assign o_fb_pred_ghr[1*P_GHR_BITS +: P_GHR_BITS] =
                    {{(P_GHR_BITS - p_ghr_act_w){1'b0}}, rd_ghr_act};
            end
            else begin : g_ghr_exact_2w
                assign o_fb_pred_ghr[0*P_GHR_BITS +: P_GHR_BITS] = rd_ghr_act;
                assign o_fb_pred_ghr[1*P_GHR_BITS +: P_GHR_BITS] = rd_ghr_act;
            end

            logic fb2_way0, fb2_way1;
            logic [3:0] fb2_pc_lo0;
            assign fb2_pc_lo0 = fb_head_sub_q ? {rd_pc_lo_1, 1'b0} : rd_pc_lo_0;
            assign fb2_way0   = fb2_pc_lo0[3] ^ fb2_pc_lo0[2];
            assign fb2_way1   = rd_pc_lo_1[2] ^ rd_pc_lo_1[1];
            assign o_fb_pred_tage_meta[0*P_TAGE_META_W +: P_TAGE_META_W] =
                {{(P_TAGE_META_W - 6){1'b0}}, (fb2_way0 ? rd_tage_act[11:6] : rd_tage_act[5:0])};
            assign o_fb_pred_tage_meta[1*P_TAGE_META_W +: P_TAGE_META_W] =
                {{(P_TAGE_META_W - 6){1'b0}}, (fb2_way1 ? rd_tage_act[11:6] : rd_tage_act[5:0])};

            for (genvar k = 2; k < P_FETCH_W; k = k + 1) begin : g_lane_off_2w
                assign o_fb_valid[k]                                         = 1'b0;
                assign o_fb_pc[k*P_XLEN +: P_XLEN]                           = '0;
                assign o_fb_inst[k*32 +: 32]                                 = '0;
                assign o_fb_is_rvc[k]                                        = 1'b0;
                assign o_fb_pred_taken[k]                                    = 1'b0;
                assign o_fb_pred_target[k*P_XLEN +: P_XLEN]                  = '0;
                assign o_fb_exc_valid[k]                                     = 1'b0;
                assign o_fb_exc_cause[k*4 +: 4]                              = 4'd0;
                assign o_fb_pred_ghr[k*P_GHR_BITS +: P_GHR_BITS]             = '0;
                assign o_fb_pred_ras_tos[k*p_ras_ptr_w +: p_ras_ptr_w]       = '0;
                assign o_fb_pred_tage_meta[k*P_TAGE_META_W +: P_TAGE_META_W] = '0;
            end

            assign pop_0           = o_fb_valid[0] && i_id_ready[0];
            assign pop_1           = pop_0 && o_fb_valid[1] && i_id_ready[1];
            assign fb_pop_pair     = pop_1 || (pop_0 && (fb_head_sub_q || !rd_slot1_v));
            assign fb_head_sub_nxt = fb_pop_pair ? 1'b0 : (pop_0 ? 1'b1 : fb_head_sub_q);
            assign fb_head_nxt     = fb_head_q + p_fb_row_w'(fb_pop_pair);
            assign fb_tail_nxt     = fb_tail_q + p_fb_row_w'(fb_push);
            assign fb_count_nxt    = fb_count_q + p_fb_pair_c_w'(fb_push) - p_fb_pair_c_w'(fb_pop_pair);
            assign fb_can_push_nxt = (fb_count_nxt < p_fb_pair_c_w'(p_fb_rows));

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fb_head_q     <= '0;
                    fb_tail_q     <= '0;
                    fb_count_q    <= '0;
                    fb_head_sub_q <= 1'b0;
                end
                else if (i_redirect_valid) begin
                    fb_head_q     <= '0;
                    fb_tail_q     <= '0;
                    fb_count_q    <= '0;
                    fb_head_sub_q <= 1'b0;
                end
                else begin
                    fb_head_q     <= fb_head_nxt;
                    fb_tail_q     <= fb_tail_nxt;
                    fb_count_q    <= fb_count_nxt;
                    fb_head_sub_q <= fb_head_sub_nxt;
                end
            end
        end
        else begin : g_fb_4bank
            localparam int p_fb3_rows  = 8;
            localparam int p_fb3_row_w = 3;

            logic [1:0]             fb_h_bank_q;
            logic [p_fb3_row_w-1:0] fb_h_row_q;
            logic [1:0]             fb_t_bank_q;
            logic [p_fb3_row_w-1:0] fb_t_row_q;
            logic [p_fb_ptr_w-1:0]  fb_blk_tail_q;
            logic [p_fb_cnt_w-1:0]  fb_count_q;

            logic [p_fb_main_w-1:0] fb_bank_rd_main [0:2];
            logic [p_fb_main_w-1:0] fb_out_main     [0:P_FETCH_W-1];
            logic [p_fb_blk_w-1:0]  fb_blk_ram      [0:P_FB_DEPTH-1];
            logic [p_tgt_w-1:0]     fb_tgt_ram      [0:P_FB_DEPTH-1];
            logic [P_FETCH_W-1:0]   fb_slot_valid;
            logic                   pop_0;
            logic                   pop_1;
            logic                   pop_2;
            logic [1:0]             pop_cnt;
            logic [2:0]             fb_h_sum;
            logic [2:0]             fb_t_sum;
            logic [1:0]             fb_h_bank_nxt;
            logic [p_fb3_row_w-1:0] fb_h_row_nxt;
            logic [1:0]             fb_t_bank_nxt;
            logic [p_fb3_row_w-1:0] fb_t_row_nxt;
            logic [p_fb_cnt_w-1:0]  fb_count_sub_pop;
            logic [p_fb_cnt_w-1:0]  fb_count_nxt;
            logic                   fb_can_p0;
            logic                   fb_can_p1;
            logic                   fb_can_p2;
            logic                   fb_can_p3;
            logic                   unused_sub_co;
            logic                   unused_cnt_co;

            always_comb begin
                unique case (fb_h_bank_q)
                    2'd0: begin
                        fb_out_main[0] = fb_bank_rd_main[0];
                        fb_out_main[1] = fb_bank_rd_main[1];
                        fb_out_main[2] = fb_bank_rd_main[2];
                    end
                    2'd1: begin
                        fb_out_main[0] = fb_bank_rd_main[1];
                        fb_out_main[1] = fb_bank_rd_main[2];
                        fb_out_main[2] = fb_bank_rd_main[0];
                    end
                    2'd2: begin
                        fb_out_main[0] = fb_bank_rd_main[2];
                        fb_out_main[1] = fb_bank_rd_main[0];
                        fb_out_main[2] = fb_bank_rd_main[1];
                    end
                    default: begin
                        fb_out_main[0] = 'x;
                        fb_out_main[1] = 'x;
                        fb_out_main[2] = 'x;
                    end
                endcase
            end

            for (genvar k = 0; k < P_FETCH_W; k = k + 1) begin : g_fb_out
                logic [3:0]              pc_lo_k;
                logic [30:0]             inst_pack_k;
                logic [p_fb_ptr_w-1:0]   blk_id_k;
                logic [P_XLEN-5:0]       pc_hi_k;
                logic [p_tgt_w-1:0]      tgt_hi_k;
                logic [3:0]              exc_cause_k;
                logic [p_ghr_act_w-1:0]  ghr_act_k;
                logic [p_tage_act_w-1:0] tage_act_k;

                assign fb_slot_valid[k] = (fb_count_q > p_fb_cnt_w'(k));
                assign o_fb_valid[k]    = fb_slot_valid[k];

                assign {
                    pc_lo_k,
                    inst_pack_k,
                    o_fb_is_rvc[k],
                    o_fb_pred_taken[k],
                    o_fb_exc_valid[k],
                    blk_id_k
                } = fb_out_main[k];

                assign o_fb_inst[k*32 +: 32] = {inst_pack_k[30:1], inst_pack_k[0], inst_pack_k[0]};

                assign {
                    pc_hi_k,
                    exc_cause_k,
                    ghr_act_k,
                    tage_act_k,
                    o_fb_pred_ras_tos[k*p_ras_ptr_w +: p_ras_ptr_w]
                } = fb_blk_ram[blk_id_k];
                assign tgt_hi_k = (align_redir_valid_q && (blk_id_k == align_redir_blk_idx_q))
                                ? align_redir_target[p_tgt_w:1]
                                : fb_tgt_ram[blk_id_k];

                assign o_fb_pc[k*P_XLEN +: P_XLEN]          = {pc_hi_k, pc_lo_k};
                assign o_fb_pred_target[k*P_XLEN +: P_XLEN] = {pc_hi_k[P_XLEN-5:p_tgt_w-3], tgt_hi_k, 1'b0};
                assign o_fb_exc_cause[k*4 +: 4]             = exc_cause_k;

                if (P_GHR_BITS > p_ghr_act_w) begin : g_ghr_zext
                    assign o_fb_pred_ghr[k*P_GHR_BITS +: P_GHR_BITS] =
                        {{(P_GHR_BITS - p_ghr_act_w){1'b0}}, ghr_act_k};
                end
                else begin : g_ghr_exact
                    assign o_fb_pred_ghr[k*P_GHR_BITS +: P_GHR_BITS] = ghr_act_k;
                end

                logic way_k;
                assign way_k = pc_lo_k[3] ^ pc_lo_k[2];
                assign o_fb_pred_tage_meta[k*P_TAGE_META_W +: P_TAGE_META_W] =
                    {{(P_TAGE_META_W - 6){1'b0}}, (way_k ? tage_act_k[11:6] : tage_act_k[5:0])};
            end

            assign pop_0   = fb_slot_valid[0] && i_id_ready[0];
            assign pop_1   = pop_0 && fb_slot_valid[1] && i_id_ready[1];
            assign pop_2   = pop_1 && fb_slot_valid[2] && i_id_ready[2];
            assign pop_cnt = pop_2 ? 2'd3 :
                             pop_1 ? 2'd2 :
                             pop_0 ? 2'd1 :
                                     2'd0;

            assign fb_h_sum      = {1'b0, fb_h_bank_q} + {1'b0, pop_cnt};
            assign fb_t_sum      = {1'b0, fb_t_bank_q} + {1'b0, push_cnt};
            assign fb_h_bank_nxt = (fb_h_sum >= 3'd3) ? (fb_h_sum[1:0] + 2'd1) : fb_h_sum[1:0];
            assign fb_h_row_nxt  = (fb_h_sum >= 3'd3) ? (fb_h_row_q + p_fb3_row_w'(1))    : fb_h_row_q;
            assign fb_t_bank_nxt = (fb_t_sum >= 3'd3) ? (fb_t_sum[1:0] + 2'd1) : fb_t_sum[1:0];
            assign fb_t_row_nxt  = (fb_t_sum >= 3'd3) ? (fb_t_row_q + p_fb3_row_w'(1))    : fb_t_row_q;

            assign {unused_sub_co,  fb_count_sub_pop} = {1'b0, fb_count_q} - {{(p_fb_cnt_w-1){1'b0}}, pop_cnt};
            assign {unused_cnt_co,  fb_count_nxt}     = {1'b0, fb_count_sub_pop} + {{(p_fb_cnt_w-1){1'b0}}, push_cnt};

            assign fb_can_p0 = 1'b0;
            assign fb_can_p1 = 1'b0;
            assign fb_can_p2 = 1'b0;
            assign fb_can_p3 = 1'b0;
            assign fb_cur_blk_tail = fb_blk_tail_q;
            assign fb_can_push_nxt = (fb_count_nxt <= p_fb_high_water);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fb_h_bank_q   <= 2'd0;
                    fb_h_row_q    <= '0;
                    fb_t_bank_q   <= 2'd0;
                    fb_t_row_q    <= '0;
                    fb_blk_tail_q <= '0;
                    fb_count_q    <= '0;
                end
                else if (i_redirect_valid) begin
                    fb_h_bank_q   <= 2'd0;
                    fb_h_row_q    <= '0;
                    fb_t_bank_q   <= 2'd0;
                    fb_t_row_q    <= '0;
                    fb_blk_tail_q <= '0;
                    fb_count_q    <= '0;
                end
                else begin
                    fb_h_bank_q <= fb_h_bank_nxt;
                    fb_h_row_q  <= fb_h_row_nxt;
                    fb_t_bank_q <= fb_t_bank_nxt;
                    fb_t_row_q  <= fb_t_row_nxt;
                    if (s_valid_eff[0]) begin
                        fb_blk_tail_q <= fb_blk_tail_q + p_fb_ptr_w'(1);
                    end
                    fb_count_q <= fb_count_nxt;
                end
            end

            always_ff @(posedge clk) begin
                if (s_valid_eff[0]) begin
                    fb_blk_ram[fb_blk_tail_q] <= {fb_w_pc_hi, s_excc0, fb_w_ghr, fb_w_tage, fb_w_ras};
                end
                if (align_redir_valid_q) begin
                    fb_tgt_ram[align_redir_blk_idx_q] <= align_redir_target[p_tgt_w:1];
                end
                else if (s_valid_eff[0]) begin
                    fb_tgt_ram[fb_blk_tail_q] <= align_pred_target_q;
                end
            end

            logic [p_fb3_row_w-1:0] fb_t_row_p1;
            logic [p_fb3_row_w-1:0] fb_h_row_p1;
            assign fb_t_row_p1 = fb_t_row_q + p_fb3_row_w'(1);
            assign fb_h_row_p1 = fb_h_row_q + p_fb3_row_w'(1);

            for (genvar b = 0; b < 3; b = b + 1) begin : g_fb_bank
                logic [p_fb_main_w-1:0] main_ram [0:p_fb3_rows-1];

                localparam logic [1:0] p_t_s0 = 2'(b);
                localparam logic [1:0] p_t_s1 = 2'((b + 2) % 3);
                localparam logic [1:0] p_t_s2 = 2'((b + 1) % 3);

                logic is_t_s0, is_t_s1, is_t_s2, we_main;
                assign is_t_s0 = (fb_t_bank_q == p_t_s0);
                assign is_t_s1 = (fb_t_bank_q == p_t_s1);
                assign is_t_s2 = (fb_t_bank_q == p_t_s2);
                assign we_main = (is_t_s0 && s_valid_eff[0])
                              || (is_t_s1 && s_valid_eff[1])
                              || (is_t_s2 && s_valid_eff[2]);

                logic [p_fb3_row_w-1:0] wrow_main;
                logic [p_fb3_row_w-1:0] rrow;
                assign wrow_main = (fb_t_bank_q > 2'(b)) ? fb_t_row_p1 : fb_t_row_q;
                assign rrow      = (fb_h_bank_q > 2'(b)) ? fb_h_row_p1 : fb_h_row_q;

                logic [3:0]  w_pc_lo;
                logic [30:0] w_inst;
                logic        w_rvc, w_ptak, w_excv;

                assign w_pc_lo = is_t_s2 ? s_pc_lo[2]                               : (is_t_s1 ? s_pc_lo[1]                               : s_pc_lo[0]);
                assign w_inst  = is_t_s2 ? {s_inst_exp[2][31:2], s_inst_exp[2][0]}  : (is_t_s1 ? {s_inst_exp[1][31:2], s_inst_exp[1][0]}  : {s_inst_exp[0][31:2], s_inst_exp[0][0]});
                assign w_rvc   = is_t_s2 ? s_rvc[2]                                 : (is_t_s1 ? s_rvc[1]                                 : s_rvc[0]);
                assign w_ptak  = is_t_s2 ? s_ptak_eff[2]                            : (is_t_s1 ? s_ptak_eff[1]                            : s_ptak_eff[0]);
                assign w_excv  = is_t_s0 && s_excv0;

                always_ff @(posedge clk) begin
                    if (we_main) begin
                        main_ram[wrow_main] <= {w_pc_lo, w_inst, w_rvc, w_ptak, w_excv, fb_blk_tail_q};
                    end
                end

                assign fb_bank_rd_main[b] = main_ram[rrow];
            end
        end
    endgenerate

    // Explicit hierarchy-boundary connectivity (assigns)
    // ------------------------------------------------------------------------
    assign o_itlb_req_valid        = if1_req_valid && icache_o_if1_ready;
    assign o_itlb_req_vaddr        = eff_pc;

    assign bpu_i_flush             = i_fence_i;
    assign bpu_i_req_valid         = if1_fire && (i_redirect_valid || !straddle_redir_valid_q);
    assign bpu_i_pc                = eff_pc;
    assign bpu_i_upd_valid         = i_btb_upd_valid;
    assign bpu_i_upd_pc            = i_btb_upd_pc;
    assign bpu_i_upd_is_cond       = i_btb_upd_is_cond && !i_btb_upd_is_uncond;
    assign bpu_i_upd_is_call       = i_btb_upd_is_call;
    assign bpu_i_upd_is_ret        = i_btb_upd_is_ret;
    assign bpu_i_upd_is_rvc        = i_btb_upd_is_rvc;
    assign bpu_i_upd_taken         = i_btb_upd_taken;
    assign bpu_i_upd_target        = i_btb_upd_target;
    assign bpu_i_upd_mispred       = i_btb_upd_mispred;
    assign bpu_i_upd_ghr           = i_btb_upd_ghr;
    assign bpu_i_upd_ras_tos       = i_btb_upd_ras_tos;
    assign bpu_i_upd_tage_meta     = i_btb_upd_tage_meta;
    assign bpu_i_redirect_valid    = i_redirect_valid;
    assign bpu_i_align_redir_valid   = 1'b0;
    assign bpu_i_align_redir_is_call = align_redir_is_call_q;
    assign bpu_i_align_redir_link_pc = align_redir_link_pc;
    generate
        if (P_GHR_BITS > p_ghr_act_w) begin : g_ar_ghr_zext
            assign bpu_i_align_redir_ghr = {{(P_GHR_BITS - p_ghr_act_w){1'b0}}, align_redir_ghr_q};
        end
        else begin : g_ar_ghr_exact
            assign bpu_i_align_redir_ghr = align_redir_ghr_q;
        end
    endgenerate
    assign bpu_i_align_redir_ras_tos = align_redir_ras_tos_q;

    assign icache_i_invalidate     = i_fence_i;
    assign icache_i_if1_valid      = if1_req_valid;
    assign icache_i_if1_vaddr      = eff_pc;
    assign icache_i_if2_kill       = i_redirect_valid || align_redir_valid_q;
    assign icache_i_if2_stall      = align_busy;
    assign icache_i_if2_ptag_valid = i_itlb_resp_valid;
    assign icache_i_if2_ptag       = i_itlb_resp_paddr[P_PA_W-1:12];
    assign icache_i_if2_tlb_exc    = i_itlb_resp_exc_valid;

    assign o_axi_arid              = icache_o_axi_arid;
    assign o_axi_araddr            = icache_o_axi_araddr;
    assign o_axi_arlen             = icache_o_axi_arlen;
    assign o_axi_arsize            = icache_o_axi_arsize;
    assign o_axi_arburst           = icache_o_axi_arburst;
    assign o_axi_arvalid           = icache_o_axi_arvalid;
    assign icache_i_axi_arready    = i_axi_arready;

    assign icache_i_axi_rid        = i_axi_rid;
    assign icache_i_axi_rdata      = i_axi_rdata;
    assign icache_i_axi_rresp      = i_axi_rresp;
    assign icache_i_axi_rlast      = i_axi_rlast;
    assign icache_i_axi_rvalid     = i_axi_rvalid;
    assign o_axi_rready            = icache_o_axi_rready;

    // ------------------------------------------------------------------------
    // Submodule instances
    // ------------------------------------------------------------------------
    p8_bpu_gshare_ras #(
        .P_XLEN         (P_XLEN),
        .P_BTB_ENTRIES  (P_BTB_ENTRIES),
        .P_BTB_TAG_BITS (P_BTB_TAG_BITS),
        .P_PHT_ENTRIES  (P_PHT_ENTRIES),
        .P_GHR_BITS     (P_GHR_BITS),
        .P_RAS_ENTRIES  (P_RAS_ENTRIES),
        .P_TAGE_META_W  (P_TAGE_META_W)
    ) u_bpu (
        .clk                   (clk),
        .rst_n                 (rst_n),
        .i_flush               (bpu_i_flush),
        .i_redirect_valid      (bpu_i_redirect_valid),
        .i_align_redir_valid   (bpu_i_align_redir_valid),
        .i_align_redir_is_call (bpu_i_align_redir_is_call),
        .i_align_redir_link_pc (bpu_i_align_redir_link_pc),
        .i_align_redir_ghr     (bpu_i_align_redir_ghr),
        .i_align_redir_ras_tos (bpu_i_align_redir_ras_tos),
        .i_req_valid           (bpu_i_req_valid),
        .i_pc             (bpu_i_pc),
        .o_pred_hit       (bpu_o_pred_hit),
        .o_pred_taken     (bpu_o_pred_taken),
        .o_pred_target    (bpu_o_pred_target),
        .o_pred_br_offset (bpu_o_pred_br_offset),
        .o_pred_br_type   (bpu_o_pred_br_type),
        .o_pred_is_rvc    (bpu_o_pred_is_rvc),
        .o_pred_ghr       (bpu_o_pred_ghr),
        .o_pred_ras_tos        (bpu_o_pred_ras_tos),
        .o_pred_tage_meta      (bpu_o_pred_tage_meta),
        .o_s2_valid            (bpu_o_s2_valid),
        .o_s2_override_valid   (bpu_o_s2_override_valid),
        .o_s2_override_next_pc (bpu_o_s2_override_next_pc),
        .o_s2_pred_taken       (bpu_o_s2_pred_taken),
        .o_s2_pred_target      (bpu_o_s2_pred_target),
        .o_s2_pred_br_offset   (bpu_o_s2_pred_br_offset),
        .o_s2_pred_is_rvc      (bpu_o_s2_pred_is_rvc),
        .o_s2_pred_ghr         (bpu_o_s2_pred_ghr),
        .o_s2_pred_ras_tos     (bpu_o_s2_pred_ras_tos),
        .o_s2_pred_tage_meta   (bpu_o_s2_pred_tage_meta),
        .o_s2_straddle_take    (bpu_o_s2_straddle_take),
        .i_upd_valid      (bpu_i_upd_valid),
        .i_upd_pc         (bpu_i_upd_pc),
        .i_upd_is_cond    (bpu_i_upd_is_cond),
        .i_upd_is_call    (bpu_i_upd_is_call),
        .i_upd_is_ret     (bpu_i_upd_is_ret),
        .i_upd_is_rvc     (bpu_i_upd_is_rvc),
        .i_upd_taken      (bpu_i_upd_taken),
        .i_upd_target     (bpu_i_upd_target),
        .i_upd_mispred    (bpu_i_upd_mispred),
        .i_upd_ghr        (bpu_i_upd_ghr),
        .i_upd_ras_tos         (bpu_i_upd_ras_tos),
        .i_upd_tage_meta       (bpu_i_upd_tage_meta)
    );

    p8_l1_icache #(
        .P_XLEN     (P_XLEN),
        .P_PA_W     (P_PA_W),
        .P_NUM_SETS (P_ICACHE_SETS),
        .P_NUM_WAYS (P_ICACHE_WAYS),
        .P_AXI_ID_W (P_AXI_ID_W)
    ) u_l1_icache (
        .clk              (clk),
        .rst_n            (rst_n),
        .i_invalidate     (icache_i_invalidate),
        .i_if1_valid      (icache_i_if1_valid),
        .i_if1_vaddr      (icache_i_if1_vaddr),
        .o_if1_ready      (icache_o_if1_ready),
        .i_if2_kill       (icache_i_if2_kill),
        .i_if2_stall      (icache_i_if2_stall),
        .i_if2_ptag_valid (icache_i_if2_ptag_valid),
        .i_if2_ptag       (icache_i_if2_ptag),
        .i_if2_tlb_exc    (icache_i_if2_tlb_exc),
        .o_if2_valid      (icache_o_if2_valid),
        .o_if2_hit        (icache_o_if2_hit),
        .o_if2_miss       (icache_o_if2_miss),
        .o_if2_err        (icache_o_if2_err),
        .o_if2_data       (icache_o_if2_data),
        .o_axi_arid       (icache_o_axi_arid),
        .o_axi_araddr     (icache_o_axi_araddr),
        .o_axi_arlen      (icache_o_axi_arlen),
        .o_axi_arsize     (icache_o_axi_arsize),
        .o_axi_arburst    (icache_o_axi_arburst),
        .o_axi_arvalid    (icache_o_axi_arvalid),
        .i_axi_arready    (icache_i_axi_arready),
        .i_axi_rid        (icache_i_axi_rid),
        .i_axi_rdata      (icache_i_axi_rdata),
        .i_axi_rresp      (icache_i_axi_rresp),
        .i_axi_rlast      (icache_i_axi_rlast),
        .i_axi_rvalid     (icache_i_axi_rvalid),
        .o_axi_rready     (icache_o_axi_rready)
    );

endmodule

`default_nettype wire
