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
//                with halfword br_offset masking, 16-entry Fetch Buffer, and
//                3-way parallel RV64C decompressor.
// ============================================================================
module p8_if1_if2 #(
    parameter int                   P_XLEN         = p8_pkg::p_xlen,
    parameter int                   P_PA_W         = p8_pkg::p_pa_w,
    parameter int                   P_FETCH_W      = 3,
    parameter int                   P_FB_DEPTH     = 16,
    parameter int                   P_BTB_ENTRIES  = 512,
    parameter int                   P_BTB_WAYS     = 2,
    parameter int                   P_BTB_TAG_BITS = 14,
    parameter int                   P_PHT_ENTRIES  = 1024,
    parameter int                   P_GHR_BITS     = 32,
    parameter int                   P_TAGE_META_W  = 12,
    parameter int                   P_RAS_ENTRIES  = 8,
    parameter int                   P_ICACHE_SETS  = 64,
    parameter int                   P_ICACHE_WAYS  = 4,
    parameter int                   P_AXI_ID_W     = 4,
    parameter logic [P_XLEN-1:0]    P_RESET_PC     = P_XLEN'(32'h8000_0000)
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
    localparam int                    p_xlen_slices   = P_XLEN / 16;
    localparam int                    p_aj_slice_w    = (P_XLEN - 4) / 4;
    localparam logic [3:0]            p_exc_inst_acc  = 4'd1; // Instruction access fault
    localparam logic [p_fb_cnt_w-1:0] p_fb_high_water = p_fb_cnt_w'(P_FB_DEPTH - P_FETCH_W);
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

    function automatic logic [31:0] mux16_32(
        input logic [3:0]  sel,
        input logic [31:0] d0,
        input logic [31:0] d1,
        input logic [31:0] d2,
        input logic [31:0] d3,
        input logic [31:0] d4,
        input logic [31:0] d5,
        input logic [31:0] d6,
        input logic [31:0] d7,
        input logic [31:0] d8,
        input logic [31:0] d9,
        input logic [31:0] d10,
        input logic [31:0] d11,
        input logic [31:0] d12,
        input logic [31:0] d13,
        input logic [31:0] d14,
        input logic [31:0] d15
    );
        logic [31:0] q0;
        logic [31:0] q1;
        logic [31:0] q2;
        logic [31:0] q3;
        begin
            q0       = mux4(sel[1:0], d0,  d1,  d2,  d3);
            q1       = mux4(sel[1:0], d4,  d5,  d6,  d7);
            q2       = mux4(sel[1:0], d8,  d9,  d10, d11);
            q3       = mux4(sel[1:0], d12, d13, d14, d15);
            mux16_32 = mux4(sel[3:2], q0,  q1,  q2,  q3);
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
    assign unused_bpu_meta = bpu_o_pred_hit ^ (^bpu_o_pred_br_type) ^ bpu_o_s2_pred_is_rvc;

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
    (* keep *) logic [P_XLEN-1:0]   pc_bpu_q;
    logic [P_XLEN-1:0]              eff_pc;
    logic [P_XLEN-5:0] pc_line_plus1;
    logic [P_XLEN-1:0] seq_next_pc;
    logic              if1_req_valid;
    logic              if1_fire;
    logic              if2_stall;

    // Kogge-Stone 60-bit prefix-AND incrementer for pc_q[63:4] + 1 (<= 4 LUT6 levels)
    generate
        if (P_XLEN == 64) begin : g_pc_inc_csel
            logic [58:0] ks_p0;
            logic [58:0] ks_p1;
            logic [58:0] ks_p2;
            logic [58:0] ks_p3;
            logic [58:0] ks_p4;
            logic [58:0] ks_p5;
            logic [58:0] ks_p6;

            assign ks_p0 = eff_pc[62:4];
            assign ks_p1 = ks_p0 & {ks_p0[57:0], 1'b1};
            assign ks_p2 = ks_p1 & {ks_p1[56:0], 2'b11};
            assign ks_p3 = ks_p2 & {ks_p2[54:0], 4'b1111};
            assign ks_p4 = ks_p3 & {ks_p3[50:0], 8'hFF};
            assign ks_p5 = ks_p4 & {ks_p4[42:0], 16'hFFFF};
            assign ks_p6 = ks_p5 & {ks_p5[26:0], 32'hFFFF_FFFF};

            assign pc_line_plus1[0]    = ~eff_pc[4];
            assign pc_line_plus1[59:1] = eff_pc[63:5] ^ ks_p6;
        end
        else begin : g_pc_inc_generic
            logic unused_pc_co;
            assign {unused_pc_co, pc_line_plus1} = {1'b0, eff_pc[P_XLEN-1:4]} + {{(P_XLEN-4){1'b0}}, 1'b1};
        end
    endgenerate

    assign eff_pc = i_redirect_valid ? i_redirect_pc : pc_q;
    assign seq_next_pc = {pc_line_plus1, 4'b0000};

    // ------------------------------------------------------------------------
    // IF2 pipeline registers (metadata paired with u_l1_icache IF2 response)
    // ------------------------------------------------------------------------
    logic                   if2_valid_q;
    logic [P_XLEN-1:0]      if2_pc_q;
    logic                   if2_pred_taken_q;
    logic [P_XLEN-1:0]      if2_pred_target_q;
    logic [2:0]             if2_pred_br_offset_q;
    logic [P_GHR_BITS-1:0]  if2_pred_ghr_q;
    logic [p_ras_ptr_w-1:0] if2_pred_ras_tos_q;
    logic [P_TAGE_META_W-1:0] if2_pred_tage_meta_q;

    logic                   if2_hold_valid_q;
    (* keep *) logic [7:0]  if2_hold_en_q;
    logic [P_XLEN-1:0]      if2_hold_pc_q;
    logic                   if2_hold_pred_taken_q;
    logic [P_XLEN-1:0]      if2_hold_pred_target_q;
    logic [2:0]             if2_hold_pred_br_offset_q;
    logic [P_GHR_BITS-1:0]  if2_hold_pred_ghr_q;
    logic [p_ras_ptr_w-1:0] if2_hold_pred_ras_tos_q;
    logic [P_TAGE_META_W-1:0] if2_hold_pred_tage_meta_q;
    logic [P_XLEN-1:0]      eff_if2_pc;
    logic                   eff_if2_pred_taken;
    logic [P_XLEN-1:0]      eff_if2_pred_target;
    logic [2:0]             eff_if2_pred_br_offset;
    logic [P_GHR_BITS-1:0]  eff_if2_pred_ghr;
    logic [p_ras_ptr_w-1:0] eff_if2_pred_ras_tos;
    logic [P_TAGE_META_W-1:0] eff_if2_pred_tage_meta;

    logic                   if2_resp_exc_valid;
    logic [3:0]             if2_resp_exc_cause;
    logic                   if2_deliver_valid;

    // ------------------------------------------------------------------------
    // Registered 16-Byte Alignment & Straddle Stage (isolates L1I from Aligner)
    // ------------------------------------------------------------------------
    logic                   align_valid_q;
    logic [127:0]           align_data_q;
    logic [7:0]             align_hw_is32_q;
    logic [P_XLEN-1:0]      align_pc_q;
    logic [2:0]             align_offset_q;
    logic [3:0]             align_lb_off_q;
    logic                   align_lb_lo;
    logic                   align_lb_other_q;
    logic                   align_use_lo_q;
    logic                   align_stepped_q;
    logic                   align_step_lb_q;
    logic                   align_last_beat;
    logic                   align_use_straddle_q;
    logic                   align_pred_taken_q;
    logic [P_XLEN-1:0]      align_pred_target_q;
    logic [2:0]             align_pred_br_offset_q;
    logic [P_GHR_BITS-1:0]  align_pred_ghr_q;
    logic [p_ras_ptr_w-1:0] align_pred_ras_tos_q;
    logic [P_TAGE_META_W-1:0] align_pred_tage_meta_q;
    logic                   align_exc_valid_q;
    logic [3:0]             align_exc_cause_q;

    logic                   straddle_valid_q;
    logic                   straddle_is_jal_q;
    logic [15:0]            straddle_lo_q;
    logic [P_XLEN-1:0]      straddle_pc_q;
    logic [P_GHR_BITS-1:0]  straddle_ghr_q;
    logic [p_ras_ptr_w-1:0] straddle_ras_tos_q;
    logic [P_TAGE_META_W-1:0] straddle_tage_meta_q;

    // 1-cycle registered Align static JAL/C.J redirect (isolates Align from IF1/IF2/BPU/L1I)
    logic                   align_redir_valid_q;
    (* keep *) logic [3:0]  align_redir_valid_byp_q;
    (* keep *) logic [3:0]  align_redir_valid_wr_q;
    (* keep *) logic [3:0]  align_redir_valid_pc_q;
    (* keep *) logic [3:0]  align_valid_j_q;
    logic                   align_redir_is_call_q;
    logic                   align_redir_rvc_q;
    logic [p_fb_ptr_w-1:0]  align_redir_fb_idx_q;
    logic [P_XLEN-1:0]      align_redir_pc_q;
    logic [20:0]            align_redir_imm_q;
    logic [P_XLEN-1:0]      align_redir_target;
    logic [P_XLEN-1:0]      align_redir_link_pc;
    logic [P_GHR_BITS-1:0]  align_redir_ghr_q;
    logic [p_ras_ptr_w-1:0] align_redir_ras_tos_q;

    // ------------------------------------------------------------------------
    // 16-Entry Fetch Buffer registers
    // ------------------------------------------------------------------------
    logic [P_XLEN-1:0]      fb_pc_q           [0:P_FB_DEPTH-1];
    logic [31:0]            fb_inst_q         [0:P_FB_DEPTH-1];
    logic [P_FB_DEPTH-1:0]  fb_is_rvc_q;
    logic [P_FB_DEPTH-1:0]  fb_pred_taken_q;
    logic [P_XLEN-1:0]      fb_pred_target_q  [0:P_FB_DEPTH-1];
    logic [P_FB_DEPTH-1:0]  fb_exc_valid_q;
    logic [3:0]             fb_exc_cause_q    [0:P_FB_DEPTH-1];
    logic [P_GHR_BITS-1:0]  fb_pred_ghr_q     [0:P_FB_DEPTH-1];
    logic [p_ras_ptr_w-1:0] fb_pred_ras_tos_q [0:P_FB_DEPTH-1];
    logic [P_TAGE_META_W-1:0] fb_pred_tage_meta_q [0:P_FB_DEPTH-1];

    logic [p_fb_ptr_w-1:0]  fb_head_q;
    (* keep *) logic [p_fb_ptr_w-1:0] fb_rd_idx_pc_lo_q  [0:P_FETCH_W-1];
    (* keep *) logic [p_fb_ptr_w-1:0] fb_rd_idx_pc_hi_q  [0:P_FETCH_W-1];
    (* keep *) logic [p_fb_ptr_w-1:0] fb_rd_idx_inst_q   [0:P_FETCH_W-1];
    (* keep *) logic [p_fb_ptr_w-1:0] fb_rd_idx_tgt_lo_q [0:P_FETCH_W-1];
    (* keep *) logic [p_fb_ptr_w-1:0] fb_rd_idx_tgt_hi_q [0:P_FETCH_W-1];
    (* keep *) logic [p_fb_ptr_w-1:0] fb_rd_idx_meta_q   [0:P_FETCH_W-1];
    localparam int p_fb_wr_grps = 12;
    localparam int p_sv_grps    = 6;

    logic [p_fb_ptr_w-1:0]  fb_tail_q;
    (* keep *) logic [p_fb_ptr_w-1:0] fb_wr_idx_rep_q [0:p_fb_wr_grps-1][0:P_FETCH_W-1];

    (* keep *) logic [p_sv_grps-1:0]      sv_valid_q;
    (* keep *) logic [p_sv_grps-1:0]      sv_can_push_q;
    (* keep *) logic [2:0]                sv_offset_q      [0:p_sv_grps-1];
    (* keep *) logic [7:0]                sv_hw_is32_q     [0:p_sv_grps-1];
    (* keep *) logic [p_sv_grps-1:0]      sv_pred_taken_q;
    (* keep *) logic [2:0]                sv_pred_br_off_q [0:p_sv_grps-1];
    (* keep *) logic [p_sv_grps-1:0]      sv_exc_valid_q;
    (* keep *) logic [p_sv_grps-1:0]      sv_use_straddle_q;
    logic [P_FETCH_W-1:0]                 s_valid_rep      [0:p_sv_grps-1];
    logic [p_fb_cnt_w-1:0]  fb_count_q;
    logic                   fb_can_push_q;

    logic                   align_can_step;
    logic                   align_busy;
    (* keep *) logic [7:0]  align_busy_align_q;
    (* keep *) logic [9:0]  align_busy_if2_q;
    (* keep *) logic        align_busy_icache_q;
    logic                   align_busy_nxt;
    logic                   if2_lb_lo;
    logic                   if2_last_beat;

    // 2-LUT6 align_last_beat reconstructed from IF2-registered predicates (keeps IF2->FF <= 11)
    assign align_lb_lo     = align_offset_q[1] ? (align_offset_q[0] ? align_lb_off_q[3] : align_lb_off_q[2])
                                               : (align_offset_q[0] ? align_lb_off_q[1] : align_lb_off_q[0]);
    assign align_last_beat = align_stepped_q ? align_step_lb_q
                           : (align_use_lo_q ? align_lb_lo : align_lb_other_q);
    assign align_can_step  = align_valid_q && fb_can_push_q;
    assign align_busy      = align_valid_q && !(fb_can_push_q && align_last_beat);

    // ------------------------------------------------------------------------
    // IF1 control & next-PC mux
    // ------------------------------------------------------------------------
    // Suppress taken redirect on halfword offset 7 so a 32-bit straddling
    // instruction at hw[7] is never split across a non-sequential redirect.
    // Decouple BPU speculative lookup from L1I tag-compare o_if1_ready path:
    // fire BPU at most once per IF1 PC and hold its prediction across L1I stalls.
    logic                   bpu_hold_valid_q;
    (* keep *) logic [15:0] bpu_hold_valid_rep_q;
    (* keep *) logic [3:0]  bpu_hold_valid_pc_q;
    logic                   bpu_hold_taken_q;
    logic [P_XLEN-1:0]      bpu_hold_target_q;
    logic [2:0]             bpu_hold_br_offset_q;
    logic [P_GHR_BITS-1:0]  bpu_hold_ghr_q;
    logic [p_ras_ptr_w-1:0] bpu_hold_ras_tos_q;
    logic [P_TAGE_META_W-1:0] bpu_hold_tage_meta_q;
    logic                   bpu_hold_straddle_q;

    logic                   s2_ovr_for_if2;
    logic                   s2_ovr_for_hold;
    logic [3:0]             s2_ovr_for_rep;
    logic [3:0]             s2_ovr_for_pc;
    logic [15:0]            s2_valid_for_if2_rep;
    logic [15:0]            s2_valid_for_hold_rep;
    logic                   bpu_s2_take;

    logic                   straddle_redir_valid_q;
    (* keep *) logic [3:0]  straddle_redir_valid_tgt_q;
    logic [P_XLEN-1:0]      straddle_redir_target_q;
    logic [P_GHR_BITS-1:0]  straddle_redir_ghr_q;
    logic [p_ras_ptr_w-1:0] straddle_redir_ras_tos_q;
    logic [P_TAGE_META_W-1:0] straddle_redir_tage_meta_q;

    logic                   bpu_take;
    logic                   bpu_straddle_take;
    logic                   eff_pred_taken;
    logic                   eff_straddle_take;
    logic [P_XLEN-1:0]      eff_pred_target;
    logic [2:0]             eff_pred_br_offset;
    logic [P_GHR_BITS-1:0]  eff_pred_ghr;
    logic [p_ras_ptr_w-1:0] eff_pred_ras_tos;
    logic [P_TAGE_META_W-1:0] eff_pred_tage_meta;

    logic                   align_j_fire;
    logic [P_XLEN-1:0]      align_j_pc;
    logic [20:0]            align_j_imm_lo;
    logic                   align_j_is_call;

    assign bpu_take           = bpu_o_pred_taken && ((bpu_o_pred_br_offset != 3'd7) || bpu_o_pred_is_rvc);
    assign bpu_straddle_take  = bpu_o_pred_taken && (bpu_o_pred_br_offset == 3'd7) && (!bpu_o_pred_is_rvc);
    assign bpu_s2_take        = bpu_o_s2_pred_taken && ((bpu_o_s2_pred_br_offset != 3'd7) || bpu_o_s2_pred_is_rvc);
    assign s2_ovr_for_if2     = bpu_o_s2_override_valid && !bpu_hold_valid_rep_q[0];
    assign s2_ovr_for_hold    = bpu_o_s2_override_valid && !bpu_hold_valid_q;
    generate
        for (genvar r = 0; r < 4; r = r + 1) begin : g_s2_ovr_pc
            assign s2_ovr_for_pc[r]  = bpu_o_s2_override_valid && !bpu_hold_valid_pc_q[r];
            assign s2_ovr_for_rep[r] = bpu_o_s2_override_valid && !bpu_hold_valid_rep_q[r * 4];
        end
        for (genvar r = 0; r < 16; r = r + 1) begin : g_s2_val_rep
            assign s2_valid_for_if2_rep[r]  = bpu_o_s2_valid && !bpu_hold_valid_rep_q[r];
            assign s2_valid_for_hold_rep[r] = bpu_o_s2_valid &&  bpu_hold_valid_rep_q[r];
        end
    endgenerate

    assign if1_req_valid      = i_redirect_valid
        ? (!i_fence_i && i_itlb_req_ready)
        : (!align_redir_valid_q && !s2_ovr_for_if2 && i_itlb_req_ready);
    assign if1_fire           = if1_req_valid && icache_o_if1_ready;

    assign eff_pred_taken     = bpu_hold_valid_rep_q[8] ? (s2_valid_for_hold_rep[8] ? bpu_s2_take             : bpu_hold_taken_q)     : bpu_take;
    assign eff_straddle_take  = bpu_hold_valid_rep_q[8] ? (s2_valid_for_hold_rep[8] ? bpu_o_s2_straddle_take  : bpu_hold_straddle_q)  : bpu_straddle_take;
    generate
        for (genvar s = 0; s < p_xlen_slices; s = s + 1) begin : g_eff_pred_tgt
            assign eff_pred_target[s*16 +: 16] = bpu_hold_valid_rep_q[2 + s]
                ? (s2_valid_for_hold_rep[2 + s] ? bpu_o_s2_pred_target[s*16 +: 16] : bpu_hold_target_q[s*16 +: 16])
                : bpu_o_pred_target[s*16 +: 16];
        end
        for (genvar s = 0; s < 2; s = s + 1) begin : g_eff_pred_ghr
            assign eff_pred_ghr[s*16 +: 16] = bpu_hold_valid_rep_q[6 + s]
                ? (s2_valid_for_hold_rep[6 + s] ? bpu_o_s2_pred_ghr[s*16 +: 16] : bpu_hold_ghr_q[s*16 +: 16])
                : bpu_o_pred_ghr[s*16 +: 16];
        end
    endgenerate
    assign eff_pred_br_offset = bpu_hold_valid_rep_q[8] ? (s2_valid_for_hold_rep[8] ? bpu_o_s2_pred_br_offset : bpu_hold_br_offset_q) : bpu_o_pred_br_offset;
    assign eff_pred_ras_tos   = bpu_hold_valid_rep_q[8] ? (s2_valid_for_hold_rep[8] ? bpu_o_s2_pred_ras_tos   : bpu_hold_ras_tos_q)   : bpu_o_pred_ras_tos;
    assign eff_pred_tage_meta = bpu_hold_valid_rep_q[8] ? (s2_valid_for_hold_rep[8] ? bpu_o_s2_pred_tage_meta : bpu_hold_tage_meta_q) : bpu_o_pred_tage_meta;

    // Pre-compute non-BPU next-PC terms in parallel with u_bpu (banked per 16-bit slice)
    logic [P_XLEN-1:0]        pc_not_live_bpu;
    logic [p_xlen_slices-1:0] if1_take_eff_pc;
    logic [p_xlen_slices-1:0] pc_adv_en;

    generate
        for (genvar s = 0; s < p_xlen_slices; s = s + 1) begin : g_pc_not_live
            assign pc_not_live_bpu[s*16 +: 16] =
                straddle_redir_valid_tgt_q[s] ? straddle_redir_target_q[s*16 +: 16] :
                                                seq_next_pc[s*16 +: 16];
            assign if1_take_eff_pc[s] = !straddle_redir_valid_tgt_q[s / 2] && eff_pred_taken;
            assign pc_adv_en[s] = (!align_redir_valid_pc_q[s] && icache_o_if1_ready) && i_itlb_req_ready;
        end
    endgenerate


    // ------------------------------------------------------------------------
    // IF2 response qualification (L1I hit / TLB exception / AXI bus error)
    // ------------------------------------------------------------------------
    assign if2_resp_exc_valid = i_itlb_resp_exc_valid || icache_o_if2_err;
    assign if2_resp_exc_cause = i_itlb_resp_exc_valid ? i_itlb_resp_exc_cause : p_exc_inst_acc;
    assign if2_deliver_valid  = if2_valid_q && !i_redirect_valid &&
                                ((icache_o_if2_valid && (icache_o_if2_hit || icache_o_if2_err)) ||
                                 (i_itlb_resp_valid && i_itlb_resp_exc_valid));

    assign if2_stall = align_busy;

    // ------------------------------------------------------------------------
    // 16-Byte Instruction Aligner (constant-indexed step1/2/3, zero $shiftx)
    // ------------------------------------------------------------------------
    logic [15:0] hw [0:7];
    logic [3:0]  step1 [0:7];
    logic [3:0]  step2 [0:7];
    logic [3:0]  step3 [0:7];

    // Pre-decode IF2 incoming 16B line halfword 32-bit flag; decode static JAL/C.J in ALIGN
    // from align_data_q to avoid adding 80 bits of fanout onto L1I way-select hit_data.
    (* keep *) logic [7:0] if2_hw_is32;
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

        for (genvar i = 0; i < 7; i = i + 1) begin : g_step3
            if (i + 2 < 8) begin : g_s3_in
                assign step3[i] = align_hw_is32_q[i] ? step2[i + 2] : step2[i + 1];
            end
            else begin : g_s3_edge
                assign step3[i] = align_hw_is32_q[i] ? 4'd8 : step2[i + 1];
            end
        end
        assign step3[7] = 4'd8;
    endgenerate

    // Candidate 3-wide push bundle (parallelized for minimal LUT6 depth)
    logic              s_valid [0:2];
    logic [P_XLEN-1:0] s_pc    [0:2];
    logic [31:0]       s_inst  [0:2];
    logic              s_rvc   [0:2];
    logic              s_ptak  [0:2];
    logic              s_excv  [0:2];
    logic [3:0]        s_excc  [0:2];

    logic [3:0]        p0;
    logic [3:0]        p1;
    logic [3:0]        p2;
    logic [3:0]        p3;
    logic              set_straddle;
    logic              clr_straddle;
    logic [1:0]        push_cnt;

    logic              s0_is32;
    logic              s1_is32;
    logic              s2_is32;
    logic              s0_straddle_end;
    logic              s1_straddle_end;
    logic              s2_straddle_end;
    logic              use_straddle;
    logic [3:0]        br_off_ext;
    logic              p1_gt_br;
    logic              p2_gt_br;
    logic              p3_gt_br;
    logic              s0_pred_br;
    logic              s1_pred_br;
    logic              s2_pred_br;
    logic [2:0]        p0_next_idx;
    logic [2:0]        p1_rep [0:p_sv_grps-1];
    logic [2:0]        p2_rep [0:p_sv_grps-1];
    logic              unused_p0_co;

    assign p0           = {1'b0, align_offset_q};
    assign use_straddle = align_use_straddle_q;

    assign p1 = use_straddle ? 4'd1 :
                mux8_4(align_offset_q,
                       step1[0], step1[1], step1[2], step1[3],
                       step1[4], step1[5], step1[6], step1[7]);
    assign p2 = use_straddle ? step1[1] :
                mux8_4(align_offset_q,
                       step2[0], step2[1], step2[2], step2[3],
                       step2[4], step2[5], step2[6], step2[7]);
    assign p3 = use_straddle ? step2[1] :
                mux8_4(align_offset_q,
                       step3[0], step3[1], step3[2], step3[3],
                       step3[4], step3[5], step3[6], step3[7]);

    assign s0_is32         = align_hw_is32_q[p0[2:0]];
    assign s1_is32         = align_hw_is32_q[p1[2:0]];
    assign s2_is32         = align_hw_is32_q[p2[2:0]];
    assign s0_straddle_end = !use_straddle && align_hw_is32_q[7] && (p0[2:0] == 3'd7);
    assign s1_straddle_end = (!p1[3]) && align_hw_is32_q[7] && (p1[2:0] == 3'd7);
    assign s2_straddle_end = (!p2[3]) && align_hw_is32_q[7] && (p2[2:0] == 3'd7);

    // Exact br_offset match (also catches any aliased br_offset falling inside a
    // 32-bit instruction or straddle slot so IF1 redirect is always paired with s_ptak=1)
    assign br_off_ext = {1'b0, align_pred_br_offset_q};
    assign p1_gt_br   = align_pred_taken_q && (p1 > br_off_ext);
    assign p2_gt_br   = align_pred_taken_q && (p2 > br_off_ext);
    assign p3_gt_br   = align_pred_taken_q && (p3 > br_off_ext);

    assign s0_pred_br = p1_gt_br;
    assign s1_pred_br = p2_gt_br && !p1_gt_br;
    assign s2_pred_br = p3_gt_br && !p2_gt_br;

    assign {unused_p0_co, p0_next_idx} = {1'b0, p0[2:0]} + 4'd1;

    // Parallel slot validity, straddle control, and instruction extraction
    // Reuse replicated p1_rep/p2_rep from g_sv_rep to cap p1/p2 fanout <= 32
    logic [15:0] s0_hw_lo;
    logic [15:0] s0_hw_hi;
    logic [15:0] s1_hw_lo;
    logic [15:0] s1_hw_hi;
    logic [15:0] s2_hw_lo;
    logic [15:0] s2_hw_hi;
    logic [2:0]  p1_hi_idx0, p1_hi_idx1, p2_hi_idx0, p2_hi_idx1;
    logic        unused_p1h0, unused_p1h1, unused_p2h0, unused_p2h1;
    assign {unused_p1h0, p1_hi_idx0} = {1'b0, p1_rep[2]} + 4'd1;
    assign {unused_p1h1, p1_hi_idx1} = {1'b0, p1_rep[3]} + 4'd1;
    assign {unused_p2h0, p2_hi_idx0} = {1'b0, p2_rep[2]} + 4'd1;
    assign {unused_p2h1, p2_hi_idx1} = {1'b0, p2_rep[3]} + 4'd1;

    assign s0_hw_lo = mux8_16(p0[2:0],     hw[0], hw[1], hw[2], hw[3], hw[4], hw[5], hw[6], hw[7]);
    assign s0_hw_hi = mux8_16(p0_next_idx, hw[0], hw[1], hw[2], hw[3], hw[4], hw[5], hw[6], hw[7]);
    function automatic logic [7:0] mux8_8(
        input logic [2:0] sel,
        input logic [7:0] d0, input logic [7:0] d1, input logic [7:0] d2, input logic [7:0] d3,
        input logic [7:0] d4, input logic [7:0] d5, input logic [7:0] d6, input logic [7:0] d7
    );
        logic [7:0] lo, hi;
        lo     = sel[1] ? (sel[0] ? d3 : d2) : (sel[0] ? d1 : d0);
        hi     = sel[1] ? (sel[0] ? d7 : d6) : (sel[0] ? d5 : d4);
        mux8_8 = sel[2] ? hi : lo;
    endfunction

    assign s1_hw_lo[7:0]  = mux8_8(p1_rep[0],  hw[0][7:0],  hw[1][7:0],  hw[2][7:0],  hw[3][7:0],  hw[4][7:0],  hw[5][7:0],  hw[6][7:0],  hw[7][7:0]);
    assign s1_hw_lo[15:8] = mux8_8(p1_rep[1],  hw[0][15:8], hw[1][15:8], hw[2][15:8], hw[3][15:8], hw[4][15:8], hw[5][15:8], hw[6][15:8], hw[7][15:8]);
    assign s1_hw_hi[7:0]  = mux8_8(p1_hi_idx0, hw[0][7:0],  hw[1][7:0],  hw[2][7:0],  hw[3][7:0],  hw[4][7:0],  hw[5][7:0],  hw[6][7:0],  hw[7][7:0]);
    assign s1_hw_hi[15:8] = mux8_8(p1_hi_idx1, hw[0][15:8], hw[1][15:8], hw[2][15:8], hw[3][15:8], hw[4][15:8], hw[5][15:8], hw[6][15:8], hw[7][15:8]);
    assign s2_hw_lo[7:0]  = mux8_8(p2_rep[0],  hw[0][7:0],  hw[1][7:0],  hw[2][7:0],  hw[3][7:0],  hw[4][7:0],  hw[5][7:0],  hw[6][7:0],  hw[7][7:0]);
    assign s2_hw_lo[15:8] = mux8_8(p2_rep[1],  hw[0][15:8], hw[1][15:8], hw[2][15:8], hw[3][15:8], hw[4][15:8], hw[5][15:8], hw[6][15:8], hw[7][15:8]);
    assign s2_hw_hi[7:0]  = mux8_8(p2_hi_idx0, hw[0][7:0],  hw[1][7:0],  hw[2][7:0],  hw[3][7:0],  hw[4][7:0],  hw[5][7:0],  hw[6][7:0],  hw[7][7:0]);
    assign s2_hw_hi[15:8] = mux8_8(p2_hi_idx1, hw[0][15:8], hw[1][15:8], hw[2][15:8], hw[3][15:8], hw[4][15:8], hw[5][15:8], hw[6][15:8], hw[7][15:8]);

    assign s_valid[0] = align_can_step && (align_exc_valid_q || !s0_straddle_end);
    assign s_valid[1] = align_can_step && !align_exc_valid_q && !p1[3] && !p1_gt_br && !s1_straddle_end;
    assign s_valid[2] = align_can_step && !align_exc_valid_q && !p2[3] && !p2_gt_br && !s2_straddle_end;

    generate
        for (genvar g = 0; g < p_sv_grps; g = g + 1) begin : g_sv_rep
            logic [3:0] g_st1 [0:7];
            logic [3:0] g_st2 [0:7];
            logic [3:0] g_p1, g_p2;
            logic       g_p1_gt_br, g_p2_gt_br;
            logic       g_s0_se, g_s1_se, g_s2_se;
            logic       g_can_step;

            for (genvar i = 0; i < 7; i = i + 1) begin : g_gs1
                assign g_st1[i] = sv_hw_is32_q[g][i] ? 4'(i + 2) : 4'(i + 1);
            end
            assign g_st1[7] = 4'd8;
            for (genvar i = 0; i < 7; i = i + 1) begin : g_gs2
                if (i + 2 < 8) begin : g_gs2_in
                    assign g_st2[i] = sv_hw_is32_q[g][i] ? g_st1[i + 2] : g_st1[i + 1];
                end
                else begin : g_gs2_edge
                    assign g_st2[i] = sv_hw_is32_q[g][i] ? 4'd8 : g_st1[i + 1];
                end
            end
            assign g_st2[7] = 4'd8;

            assign g_p1 = sv_use_straddle_q[g] ? 4'd1 :
                          mux8_4(sv_offset_q[g], g_st1[0], g_st1[1], g_st1[2], g_st1[3], g_st1[4], g_st1[5], g_st1[6], g_st1[7]);
            assign g_p2 = sv_use_straddle_q[g] ? g_st1[1] :
                          mux8_4(sv_offset_q[g], g_st2[0], g_st2[1], g_st2[2], g_st2[3], g_st2[4], g_st2[5], g_st2[6], g_st2[7]);
            assign g_p1_gt_br = sv_pred_taken_q[g] && (g_p1 > {1'b0, sv_pred_br_off_q[g]});
            assign g_p2_gt_br = sv_pred_taken_q[g] && (g_p2 > {1'b0, sv_pred_br_off_q[g]});
            assign g_s0_se = !sv_use_straddle_q[g] && sv_hw_is32_q[g][7] && (sv_offset_q[g] == 3'd7);
            assign g_s1_se = (!g_p1[3]) && sv_hw_is32_q[g][7] && (g_p1[2:0] == 3'd7);
            assign g_s2_se = (!g_p2[3]) && sv_hw_is32_q[g][7] && (g_p2[2:0] == 3'd7);
            assign g_can_step = sv_valid_q[g] && sv_can_push_q[g];

            assign s_valid_rep[g][0] = g_can_step && (sv_exc_valid_q[g] || !g_s0_se);
            assign s_valid_rep[g][1] = g_can_step && !sv_exc_valid_q[g] && !g_p1[3] && !g_p1_gt_br && !g_s1_se;
            assign s_valid_rep[g][2] = g_can_step && !sv_exc_valid_q[g] && !g_p2[3] && !g_p2_gt_br && !g_s2_se;
            assign p1_rep[g]         = g_p1[2:0];
            assign p2_rep[g]         = g_p2[2:0];
        end
    endgenerate

    assign s_pc[0]    = align_exc_valid_q ? align_pc_q :
                        use_straddle      ? straddle_pc_q :
                                            {align_pc_q[P_XLEN-1:4], p0[2:0], 1'b0};
    assign s_pc[1]    = {align_pc_q[P_XLEN-1:4], p1[2:0], 1'b0};
    assign s_pc[2]    = {align_pc_q[P_XLEN-1:4], p2[2:0], 1'b0};

    assign s_inst[0]  = align_exc_valid_q ? 32'd0 :
                        use_straddle      ? {hw[0], straddle_lo_q} :
                        s0_is32           ? {s0_hw_hi, s0_hw_lo} :
                                            {16'd0, s0_hw_lo};
    assign s_inst[1]  = s1_is32 ? {s1_hw_hi, s1_hw_lo} : {16'd0, s1_hw_lo};
    assign s_inst[2]  = s2_is32 ? {s2_hw_hi, s2_hw_lo} : {16'd0, s2_hw_lo};

    assign s_rvc[0]   = !align_exc_valid_q && !use_straddle && !s0_is32;
    assign s_rvc[1]   = !s1_is32;
    assign s_rvc[2]   = !s2_is32;

    assign s_ptak[0]  = s_valid[0] && !align_exc_valid_q && s0_pred_br;
    assign s_ptak[1]  = s_valid[1] && s1_pred_br;
    assign s_ptak[2]  = s_valid[2] && s2_pred_br;

    // Align-stage static JAL / C.J early redirect (pre-decoded in IF2; bypasses s_inst muxes)
    logic [2:0]        align_j_cand;
    logic              align_j_hit0;
    logic              align_j_hit1;
    logic              align_j_hit2;
    logic [2:0]        align_j_off;
    logic              align_j_use_str;
    logic [31:0]       align_j_inst;
    logic              align_j_rvc;
    logic              unused_aj_inst_lo;
    logic              unused_str_pc_b0;
    logic              s_valid_eff [0:2];
    logic              s_ptak_eff  [0:2];

    assign unused_aj_inst_lo = (^align_j_inst[1:0]) ^ p0[3] ^ (P_BTB_WAYS != 0) ^ (^p1_rep[4]) ^ (^p1_rep[5]) ^ (^p2_rep[4]) ^ (^p2_rep[5]);
    assign unused_str_pc_b0  = straddle_pc_q[0];
    assign align_j_cand[0] = s_valid[0] && !align_exc_valid_q && !s_ptak[0] &&
                             (use_straddle ? straddle_is_jal_q : align_hw_is_j[p0[2:0]]);
    assign align_j_cand[1] = s_valid[1] && !align_exc_valid_q && !s_ptak[1] && align_hw_is_j[p1[2:0]];
    assign align_j_cand[2] = s_valid[2] && !align_exc_valid_q && !s_ptak[2] && align_hw_is_j[p2[2:0]];

    assign align_j_hit0    = align_j_cand[0];
    assign align_j_hit1    = !align_j_cand[0] && align_j_cand[1];
    assign align_j_hit2    = !align_j_cand[0] && !align_j_cand[1] && align_j_cand[2];
    assign align_j_fire    = !i_redirect_valid && (align_j_cand[0] || align_j_cand[1] || align_j_cand[2]);

    assign align_j_use_str = align_j_hit0 && use_straddle;
    assign align_j_off     = align_j_hit0 ? p0[2:0] : (align_j_hit1 ? p1[2:0] : p2[2:0]);

    // Cycle T: only mux PC and 21-bit immediate into FFs (zero adders on Align path!)
    assign align_j_pc[3:0] = align_j_use_str ? {straddle_pc_q[3:1], 1'b0} : {align_j_off, 1'b0};
    generate
        for (genvar s = 0; s < 4; s = s + 1) begin : g_aj_pc_hi
            localparam int lo_l = s * p_aj_slice_w;
            logic aj_str_s;
            assign aj_str_s = align_valid_j_q[s] && align_j_use_str;
            assign align_j_pc[4+lo_l +: p_aj_slice_w] = aj_str_s ? straddle_pc_q[4+lo_l +: p_aj_slice_w]
                                                                 : align_pc_q[4+lo_l +: p_aj_slice_w];
        end
        for (genvar s = 0; s < 2; s = s + 1) begin : g_aj_inst
            logic aj_h0_s, aj_h1_s;
            assign aj_h0_s = align_valid_j_q[s] && align_j_hit0;
            assign aj_h1_s = align_valid_j_q[s] && align_j_hit1;
            assign align_j_inst[s*16 +: 16] = aj_h0_s ? s_inst[0][s*16 +: 16]
                                            : (aj_h1_s ? s_inst[1][s*16 +: 16]
                                                       : s_inst[2][s*16 +: 16]);
        end
    endgenerate

    assign align_j_rvc     = align_j_hit0 ? s_rvc[0]  : (align_j_hit1 ? s_rvc[1]  : s_rvc[2]);
    assign align_j_imm_lo  = align_j_rvc
        ? {{9{align_j_inst[12]}}, align_j_inst[12], align_j_inst[8], align_j_inst[10:9],
           align_j_inst[6], align_j_inst[7], align_j_inst[2], align_j_inst[11], align_j_inst[5:3], 1'b0}
        : {align_j_inst[31], align_j_inst[19:12], align_j_inst[20], align_j_inst[30:21], 1'b0};

    // Cycle T+1: fast parallel-chunk redirect target & CALL link PC from FFs (starts at 0 ps)
    logic [9:0]         ar_sum_lo;
    logic               ar_co_lo;
    logic [9:0]         ar_sum_hi0, ar_sum_hi1;
    logic               ar_co_hi0, ar_co_hi1;
    logic               ar_tgt_co;
    logic               unused_ar_pc0, unused_ar_imm0;
    assign unused_ar_pc0  = align_redir_pc_q[0];
    assign unused_ar_imm0 = align_redir_imm_q[0];
    assign {ar_co_lo,  ar_sum_lo}  = {1'b0, align_redir_pc_q[10:1]}  + {1'b0, align_redir_imm_q[10:1]};
    assign {ar_co_hi0, ar_sum_hi0} = {1'b0, align_redir_pc_q[20:11]} + {1'b0, align_redir_imm_q[20:11]};
    assign {ar_co_hi1, ar_sum_hi1} = {1'b0, align_redir_pc_q[20:11]} + {1'b0, align_redir_imm_q[20:11]} + 11'd1;
    assign align_redir_target[20:0] = {ar_co_lo ? ar_sum_hi1 : ar_sum_hi0, ar_sum_lo, 1'b0};
    assign ar_tgt_co                = ar_co_lo ? ar_co_hi1 : ar_co_hi0;

    // Upper bits [P_XLEN-1:21] carry-skip +/-1 for redirect target
    generate
        if (P_XLEN == 64) begin : g_ar_tgt_hi_64
            logic [P_XLEN-22:0] ar_hi_p1, ar_hi_m1;
            logic [2:0]         ar_p1_all1, ar_m1_all0;
            logic [3:0]         ar_p1_cin,  ar_m1_cin;
            assign ar_p1_all1[0] = &align_redir_pc_q[31:21];
            assign ar_p1_all1[1] = &align_redir_pc_q[42:32];
            assign ar_p1_all1[2] = &align_redir_pc_q[53:43];
            assign ar_m1_all0[0] = ~(|align_redir_pc_q[31:21]);
            assign ar_m1_all0[1] = ~(|align_redir_pc_q[42:32]);
            assign ar_m1_all0[2] = ~(|align_redir_pc_q[53:43]);
            assign ar_p1_cin[0]  = 1'b1;
            assign ar_p1_cin[1]  = ar_p1_all1[0];
            assign ar_p1_cin[2]  = ar_p1_all1[0] && ar_p1_all1[1];
            assign ar_p1_cin[3]  = ar_p1_all1[0] && ar_p1_all1[1] && ar_p1_all1[2];
            assign ar_m1_cin[0]  = 1'b1;
            assign ar_m1_cin[1]  = ar_m1_all0[0];
            assign ar_m1_cin[2]  = ar_m1_all0[0] && ar_m1_all0[1];
            assign ar_m1_cin[3]  = ar_m1_all0[0] && ar_m1_all0[1] && ar_m1_all0[2];

            for (genvar s = 0; s < 4; s = s + 1) begin : g_ar_tgt_hi
                localparam int lo_b = s * 11;
                localparam int w_b  = (s == 3) ? (P_XLEN - 21 - 33) : 11;
                logic [w_b-1:0] p1_s, m1_s;
                logic unused_p1c, unused_m1c;
                logic ar_p1_s, ar_m1_s;
                assign {unused_p1c, p1_s} = {1'b0, align_redir_pc_q[21+lo_b +: w_b]} + {{w_b{1'b0}}, 1'b1};
                assign {unused_m1c, m1_s} = {1'b0, align_redir_pc_q[21+lo_b +: w_b]} - {{w_b{1'b0}}, 1'b1};
                assign ar_hi_p1[lo_b +: w_b] = ar_p1_cin[s] ? p1_s : align_redir_pc_q[21+lo_b +: w_b];
                assign ar_hi_m1[lo_b +: w_b] = ar_m1_cin[s] ? m1_s : align_redir_pc_q[21+lo_b +: w_b];
                assign ar_p1_s = align_redir_valid_pc_q[s] && !align_redir_imm_q[20] &&  ar_tgt_co;
                assign ar_m1_s = align_redir_valid_pc_q[s] &&  align_redir_imm_q[20] && !ar_tgt_co;
                assign align_redir_target[21+lo_b +: w_b] = ar_p1_s ? ar_hi_p1[lo_b +: w_b]
                                                          : (ar_m1_s ? ar_hi_m1[lo_b +: w_b]
                                                                     : align_redir_pc_q[21+lo_b +: w_b]);
            end
        end
        else begin : g_ar_tgt_hi_gen
            localparam int p_ar_hi_w = P_XLEN - 21;
            logic [p_ar_hi_w-1:0] p1_s, m1_s;
            logic unused_p1c, unused_m1c;
            logic ar_p1_s, ar_m1_s;
            assign {unused_p1c, p1_s} = {1'b0, align_redir_pc_q[P_XLEN-1:21]} + {{p_ar_hi_w{1'b0}}, 1'b1};
            assign {unused_m1c, m1_s} = {1'b0, align_redir_pc_q[P_XLEN-1:21]} - {{p_ar_hi_w{1'b0}}, 1'b1};
            assign ar_p1_s = align_redir_valid_pc_q[0] && !align_redir_imm_q[20] &&  ar_tgt_co;
            assign ar_m1_s = align_redir_valid_pc_q[0] &&  align_redir_imm_q[20] && !ar_tgt_co;
            assign align_redir_target[P_XLEN-1:21] = ar_p1_s ? p1_s
                                                   : (ar_m1_s ? m1_s
                                                              : align_redir_pc_q[P_XLEN-1:21]);
        end
    endgenerate

    // Parallel carry-skip +4 (+2 for RV32 C.JAL) for CALL link PC
    generate
        if (P_XLEN == 64) begin : g_ar_link_64
            logic [13:0] ar_l_s0;
            logic        unused_ar_lc0;
            logic [2:0]  ar_l_all1;
            logic [3:1]  ar_l_cin;
            logic        unused_ar_rvc;
            assign unused_ar_rvc             = align_redir_rvc_q;
            assign {unused_ar_lc0, ar_l_s0}  = {1'b0, align_redir_pc_q[15:2]} + 15'd1;
            assign align_redir_link_pc[15:0] = {ar_l_s0, align_redir_pc_q[1], 1'b0};
            assign ar_l_all1[0] = &align_redir_pc_q[15:2];
            assign ar_l_all1[1] = &align_redir_pc_q[31:16];
            assign ar_l_all1[2] = &align_redir_pc_q[47:32];
            assign ar_l_cin[1]  = ar_l_all1[0];
            assign ar_l_cin[2]  = ar_l_all1[0] && ar_l_all1[1];
            assign ar_l_cin[3]  = ar_l_all1[0] && ar_l_all1[1] && ar_l_all1[2];
            for (genvar s = 1; s < 4; s = s + 1) begin : g_ar_link_hi
                logic [15:0] l_inc_s;
                logic        unused_lc_s;
                assign {unused_lc_s, l_inc_s} = {1'b0, align_redir_pc_q[s*16 +: 16]} + 17'd1;
                assign align_redir_link_pc[s*16 +: 16] = ar_l_cin[s] ? l_inc_s : align_redir_pc_q[s*16 +: 16];
            end
        end
        else begin : g_ar_link_32
            logic [14:0] ar_l_s0;
            logic        ar_l_co0;
            logic [15:0] l_inc_1;
            logic        unused_lc_1;
            assign {ar_l_co0, ar_l_s0}        = {1'b0, align_redir_pc_q[15:1]} + (align_redir_rvc_q ? 16'd1 : 16'd2);
            assign align_redir_link_pc[15:0]  = {ar_l_s0, 1'b0};
            assign {unused_lc_1, l_inc_1}     = {1'b0, align_redir_pc_q[31:16]} + 17'd1;
            assign align_redir_link_pc[31:16] = ar_l_co0 ? l_inc_1 : align_redir_pc_q[31:16];
        end
    endgenerate
    assign align_j_is_call = align_j_rvc
        ? ((P_XLEN == 32) && (align_j_inst[15:13] == 3'b001))
        : ((align_j_inst[11:7] == 5'd1) || (align_j_inst[11:7] == 5'd5));

    assign s_valid_eff[0] = s_valid[0];
    assign s_valid_eff[1] = s_valid[1] && !align_j_hit0;
    assign s_valid_eff[2] = s_valid[2] && !align_j_hit0 && !align_j_hit1;

    assign s_ptak_eff[0]  = s_ptak[0] || align_j_hit0;
    assign s_ptak_eff[1]  = s_ptak[1] || align_j_hit1;
    assign s_ptak_eff[2]  = s_ptak[2] || align_j_hit2;



    assign s_excv[0]  = align_exc_valid_q;
    assign s_excv[1]  = 1'b0;
    assign s_excv[2]  = 1'b0;

    assign s_excc[0]  = align_exc_valid_q ? align_exc_cause_q : 4'd0;
    assign s_excc[1]  = 4'd0;
    assign s_excc[2]  = 4'd0;

    // Direct 2-LUT straddle detection (only offsets 3..7 can land on hw[7], and
    // never when align_pred_taken_q is set because bpu_take gates br_offset != 7)
    logic straddle_hit_3;
    logic straddle_hit_4;
    logic straddle_hit_5;
    logic straddle_hit_6;
    logic straddle_hit_hi;
    logic straddle_hit_sel;

    assign straddle_hit_3   = align_hw_is32_q[3] && align_hw_is32_q[5];
    assign straddle_hit_4   = (align_hw_is32_q[4] && !align_hw_is32_q[6]) ||
                              (!align_hw_is32_q[4] && align_hw_is32_q[5]);
    assign straddle_hit_5   = align_hw_is32_q[5] || !align_hw_is32_q[6];
    assign straddle_hit_6   = !align_hw_is32_q[6];
    assign straddle_hit_hi  = align_offset_q[1] ? (align_offset_q[0] ? 1'b1 : straddle_hit_6)
                                                : (align_offset_q[0] ? straddle_hit_5 : straddle_hit_4);
    assign straddle_hit_sel = align_offset_q[2] ? straddle_hit_hi
                                                : (align_offset_q[1] && align_offset_q[0] && straddle_hit_3);

    assign set_straddle = align_can_step && !align_exc_valid_q && !align_pred_taken_q &&
                          align_hw_is32_q[7] && straddle_hit_sel;
    assign clr_straddle = align_can_step && (align_exc_valid_q || use_straddle);

    assign push_cnt = s_valid_eff[2] ? 2'd3 :
                      s_valid_eff[1] ? 2'd2 :
                      s_valid_eff[0] ? 2'd1 :
                                       2'd0;

    // Ultra-shallow (3-LUT6 from icache_o_if2_data) next-cycle align_last_beat_q lookahead:
    // Each ge4/ge5_t1/ge5_t2/ge6 predicate reads <= 6 raw bits of icache_o_if2_data (1 LUT6).
    logic       straddle_valid_nxt;
    logic       if2_use_straddle;
    logic [3:0] if2_lim;
    logic [4:0] if2_ge4;
    logic [3:0] if2_ge5_t1;
    logic [3:0] if2_ge5_t2;
    logic [2:0] if2_ge6;
    logic       if2_str_ge4;
    logic       if2_str_ge5;
    logic [3:0] if2_lb_off;
    logic       if2_lb_hi;
    logic       if2_lb_str;
    logic       if2_always1_lo;
    logic       if2_use_lo;
    logic       if2_lb_other;
    logic [3:0] step_nxt_p3;
    logic       step_nxt_last_beat;

    assign straddle_valid_nxt = set_straddle ? 1'b1 : (clr_straddle ? 1'b0 : straddle_valid_q);
    assign eff_if2_pc             = if2_hold_valid_q ? if2_hold_pc_q             : if2_pc_q;
    assign eff_if2_pred_taken     = if2_hold_valid_q ? if2_hold_pred_taken_q     : (s2_valid_for_if2_rep[1] ? bpu_s2_take             : if2_pred_taken_q);
    assign eff_if2_pred_br_offset = if2_hold_valid_q ? if2_hold_pred_br_offset_q : (s2_valid_for_if2_rep[1] ? bpu_o_s2_pred_br_offset : if2_pred_br_offset_q);
    generate
        for (genvar s = 0; s < p_xlen_slices; s = s + 1) begin : g_eff_if2_tgt
            assign eff_if2_pred_target[s*16 +: 16] = if2_hold_valid_q
                ? if2_hold_pred_target_q[s*16 +: 16]
                : (s2_valid_for_if2_rep[2 + s] ? bpu_o_s2_pred_target[s*16 +: 16] : if2_pred_target_q[s*16 +: 16]);
        end
        for (genvar s = 0; s < 2; s = s + 1) begin : g_eff_if2_ghr
            assign eff_if2_pred_ghr[s*16 +: 16] = if2_hold_valid_q
                ? if2_hold_pred_ghr_q[s*16 +: 16]
                : (s2_valid_for_if2_rep[6 + s] ? bpu_o_s2_pred_ghr[s*16 +: 16] : if2_pred_ghr_q[s*16 +: 16]);
        end
    endgenerate
    assign eff_if2_pred_ras_tos   = if2_hold_valid_q ? if2_hold_pred_ras_tos_q   : (s2_valid_for_if2_rep[8] ? bpu_o_s2_pred_ras_tos   : if2_pred_ras_tos_q);
    assign eff_if2_pred_tage_meta = if2_hold_valid_q ? if2_hold_pred_tage_meta_q : (s2_valid_for_if2_rep[8] ? bpu_o_s2_pred_tage_meta : if2_pred_tage_meta_q);

    assign if2_use_straddle   = straddle_valid_nxt && (eff_if2_pc[3:1] == 3'd0) && !if2_resp_exc_valid;
    logic       if2_eff_pred_taken;
    logic [2:0] if2_eff_pred_br_offset;
    assign if2_eff_pred_taken     = eff_if2_pred_taken;
    assign if2_eff_pred_br_offset = eff_if2_pred_br_offset;
    assign if2_lim                = if2_eff_pred_taken ? ({1'b0, if2_eff_pred_br_offset} + 4'd1) : 4'd8;

    generate
        for (genvar o = 0; o < 5; o = o + 1) begin : g_if2_ge4
            assign if2_ge4[o] = if2_hw_is32[o] || if2_hw_is32[o+1] || if2_hw_is32[o+2];
        end
        for (genvar o = 0; o < 4; o = o + 1) begin : g_if2_ge5
            assign if2_ge5_t1[o] = if2_hw_is32[o] && if2_hw_is32[o+2];
            assign if2_ge5_t2[o] = (if2_hw_is32[o] || if2_hw_is32[o+1]) && if2_hw_is32[o+3];
        end
        for (genvar o = 0; o < 3; o = o + 1) begin : g_if2_ge6
            assign if2_ge6[o] = if2_hw_is32[o] && if2_hw_is32[o+2] && if2_hw_is32[o+4];
        end
        for (genvar o = 0; o < 4; o = o + 1) begin : g_if2_lb_off
            logic [1:0] mode_o;
            logic       ge6_o;
            assign mode_o = (if2_lim == 4'(o + 4)) ? 2'd1 :
                            (if2_lim == 4'(o + 5)) ? 2'd2 :
                            (if2_lim == 4'(o + 6)) ? 2'd3 :
                                                     2'd0;
            if (o < 3) begin : g_has_ge6
                assign ge6_o = if2_ge6[o];
            end
            else begin : g_no_ge6
                assign ge6_o = 1'b0;
            end
            assign if2_lb_off[o] = (mode_o == 2'd1) ? if2_ge4[o] :
                                   (mode_o == 2'd2) ? (if2_ge5_t1[o] || if2_ge5_t2[o]) :
                                   (mode_o == 2'd3) ? ge6_o :
                                                      1'b0;
        end
    endgenerate

    assign if2_str_ge4    = if2_hw_is32[1] || if2_hw_is32[2];
    assign if2_str_ge5    = if2_hw_is32[1] && if2_hw_is32[3];

    assign if2_always1_lo = (if2_lim <= ({1'b0, eff_if2_pc[3:1]} + 4'd3));
    assign if2_lb_hi      = (eff_if2_pc[2:1] != 2'd0) || (if2_lim <= 4'd7) || if2_ge4[4];
    assign if2_lb_str     = (if2_lim <= 4'd3) ||
                            ((if2_lim == 4'd4) && if2_str_ge4) ||
                            ((if2_lim == 4'd5) && if2_str_ge5);
    assign if2_use_lo     = !if2_resp_exc_valid && !if2_use_straddle && !eff_if2_pc[3] && !if2_always1_lo;
    assign if2_lb_other   = if2_resp_exc_valid || if2_always1_lo ||
                            (if2_use_straddle ? if2_lb_str : if2_lb_hi);

    assign step_nxt_p3         = mux8_4(p3[2:0],
                                        step3[0], step3[1], step3[2], step3[3],
                                        step3[4], step3[5], step3[6], step3[7]);
    assign step_nxt_last_beat  = step_nxt_p3[3] ||
                                 (align_pred_taken_q && (step_nxt_p3 > br_off_ext));

    // ------------------------------------------------------------------------
    // 16-Entry Fetch Buffer Read & 3-Way Parallel Inline RV64C Decompressor
    // ------------------------------------------------------------------------
    logic [p_fb_ptr_w-1:0] rd_idx [0:P_FETCH_W-1];
    logic [P_FETCH_W-1:0]  fb_slot_valid;
    logic                  pop_0;
    logic                  pop_1;
    logic                  pop_2;
    logic [1:0]            pop_cnt;

    generate
        for (genvar k = 0; k < P_FETCH_W; k = k + 1) begin : g_fb_out
            logic        unused_rd_co;
            logic [31:0] raw_inst_k;
            logic        is_rvc_k;

            assign unused_rd_co              = 1'b0;
            assign rd_idx[k]                 = fb_rd_idx_meta_q[k];

            assign fb_slot_valid[k] = (fb_count_q > p_fb_cnt_w'(k));

            if (P_FB_DEPTH == 16) begin : g_fb_rd_16
                assign raw_inst_k = mux16_32(
                    fb_rd_idx_inst_q[k],
                    fb_inst_q[0],  fb_inst_q[1],  fb_inst_q[2],  fb_inst_q[3],
                    fb_inst_q[4],  fb_inst_q[5],  fb_inst_q[6],  fb_inst_q[7],
                    fb_inst_q[8],  fb_inst_q[9],  fb_inst_q[10], fb_inst_q[11],
                    fb_inst_q[12], fb_inst_q[13], fb_inst_q[14], fb_inst_q[15]
                );
            end
            else begin : g_fb_rd_gen
                assign raw_inst_k = fb_inst_q[fb_rd_idx_inst_q[k]];
            end

            assign is_rvc_k         = fb_is_rvc_q[fb_rd_idx_inst_q[k]];

            assign o_fb_valid[k]                                   = fb_slot_valid[k];
            assign o_fb_pc[k*P_XLEN +: 32]                         = fb_pc_q[fb_rd_idx_pc_lo_q[k]][31:0];
            if (P_XLEN > 32) begin : g_fb_pc_hi
                assign o_fb_pc[k*P_XLEN+32 +: (P_XLEN-32)]         = fb_pc_q[fb_rd_idx_pc_hi_q[k]][P_XLEN-1:32];
            end
            assign o_fb_inst[k*32 +: 32]                           = raw_inst_k;
            assign o_fb_is_rvc[k]                                  = is_rvc_k;
            assign o_fb_pred_taken[k]                              = fb_pred_taken_q[fb_rd_idx_meta_q[k]];
            for (genvar s = 0; s < p_xlen_slices; s = s + 1) begin : g_fb_tgt_byp
                logic fb_tgt_byp_s;
                if (s < 2) begin : g_lo
                    assign fb_tgt_byp_s = align_redir_valid_byp_q[s] && (fb_rd_idx_tgt_lo_q[k] == align_redir_fb_idx_q);
                    assign o_fb_pred_target[k*P_XLEN + s*16 +: 16] = fb_tgt_byp_s ? align_redir_target[s*16 +: 16]
                                                                                  : fb_pred_target_q[fb_rd_idx_tgt_lo_q[k]][s*16 +: 16];
                end
                else begin : g_hi
                    assign fb_tgt_byp_s = align_redir_valid_byp_q[s] && (fb_rd_idx_tgt_hi_q[k] == align_redir_fb_idx_q);
                    assign o_fb_pred_target[k*P_XLEN + s*16 +: 16] = fb_tgt_byp_s ? align_redir_target[s*16 +: 16]
                                                                                  : fb_pred_target_q[fb_rd_idx_tgt_hi_q[k]][s*16 +: 16];
                end
            end
            assign o_fb_exc_valid[k]                               = fb_exc_valid_q[rd_idx[k]];
            assign o_fb_exc_cause[k*4 +: 4]                        = fb_exc_cause_q[rd_idx[k]];
            assign o_fb_pred_ghr[k*P_GHR_BITS +: P_GHR_BITS]       = fb_pred_ghr_q[rd_idx[k]];
            assign o_fb_pred_ras_tos[k*p_ras_ptr_w +: p_ras_ptr_w] = fb_pred_ras_tos_q[rd_idx[k]];
            assign o_fb_pred_tage_meta[k*P_TAGE_META_W +: P_TAGE_META_W] = fb_pred_tage_meta_q[rd_idx[k]];
        end
    endgenerate

    // In-order pop count from downstream ID stage
    assign pop_0   = fb_slot_valid[0] && i_id_ready[0];
    assign pop_1   = pop_0 && fb_slot_valid[1] && i_id_ready[1];
    assign pop_2   = pop_1 && fb_slot_valid[2] && i_id_ready[2];
    assign pop_cnt = pop_2 ? 2'd3 :
                     pop_1 ? 2'd2 :
                     pop_0 ? 2'd1 :
                             2'd0;

    // ------------------------------------------------------------------------
    // Sequential updates: IF1, IF2, Aligner, Straddle, and Fetch Buffer
    // ------------------------------------------------------------------------
    logic [p_fb_ptr_w-1:0] fb_head_nxt;
    logic [p_fb_ptr_w-1:0] fb_tail_nxt;
    logic [p_fb_cnt_w-1:0] fb_count_sub_pop;
    logic [p_fb_cnt_w-1:0] fb_count_nxt;
    logic                  fb_can_p0;
    logic                  fb_can_p1;
    logic                  fb_can_p2;
    logic                  fb_can_p3;
    logic                  fb_can_push_nxt;
    logic                  unused_head_co;
    logic                  unused_tail_co;
    logic                  unused_sub_co;
    logic                  unused_cnt_co;

    assign {unused_head_co, fb_head_nxt}      = {1'b0, fb_head_q} + {{(p_fb_ptr_w-1){1'b0}}, pop_cnt};
    assign {unused_tail_co, fb_tail_nxt}      = {1'b0, fb_tail_q} + {{(p_fb_ptr_w-1){1'b0}}, push_cnt};
    assign {unused_sub_co,  fb_count_sub_pop} = {1'b0, fb_count_q} - {{(p_fb_cnt_w-1){1'b0}}, pop_cnt};
    assign {unused_cnt_co,  fb_count_nxt}     = {1'b0, fb_count_sub_pop} + {{(p_fb_cnt_w-1){1'b0}}, push_cnt};

    assign fb_can_p0       = (fb_count_sub_pop <= p_fb_high_water);
    assign fb_can_p1       = (fb_count_sub_pop <= (p_fb_high_water - p_fb_cnt_w'(1)));
    assign fb_can_p2       = (fb_count_sub_pop <= (p_fb_high_water - p_fb_cnt_w'(2)));
    assign fb_can_p3       = (fb_count_sub_pop <= (p_fb_high_water - p_fb_cnt_w'(3)));
    assign if2_lb_lo     = eff_if2_pc[2] ? (eff_if2_pc[1] ? if2_lb_off[3] : if2_lb_off[2])
                                       : (eff_if2_pc[1] ? if2_lb_off[1] : if2_lb_off[0]);
    assign if2_last_beat = if2_use_lo ? if2_lb_lo : if2_lb_other;

    assign fb_can_push_nxt = s_valid_eff[2] ? fb_can_p3 :
                             s_valid_eff[1] ? fb_can_p2 :
                             s_valid_eff[0] ? fb_can_p1 :
                                              fb_can_p0;

    assign align_busy_nxt = (align_j_fire || align_redir_valid_q) ? 1'b0 :
        ((!align_busy) ? (if2_deliver_valid && !(fb_can_push_nxt && if2_last_beat))
                       : !(fb_can_push_nxt && (fb_can_push_q ? step_nxt_last_beat : align_last_beat)));

    // Control & valid registers (reset + redirect flush)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_q                   <= P_RESET_PC;
            pc_bpu_q               <= P_RESET_PC;
            bpu_hold_valid_q       <= 1'b0;
            bpu_hold_valid_rep_q   <= 16'h0000;
            bpu_hold_valid_pc_q    <= 4'h0;
            bpu_hold_straddle_q    <= 1'b0;
            straddle_redir_valid_q <= 1'b0;
            straddle_redir_valid_tgt_q <= 4'b0000;
            if2_valid_q            <= 1'b0;
            if2_hold_valid_q       <= 1'b0;
            if2_hold_en_q          <= 8'd0;
            align_valid_q          <= 1'b0;
            align_valid_j_q        <= 4'b0000;
            align_busy_align_q     <= 8'd0;
            align_busy_if2_q       <= 10'd0;
            align_busy_icache_q    <= 1'b0;
            align_stepped_q        <= 1'b0;
            align_use_straddle_q   <= 1'b0;
            straddle_valid_q       <= 1'b0;
            align_redir_valid_q     <= 1'b0;
            align_redir_valid_byp_q <= 4'b0000;
            align_redir_valid_wr_q  <= 4'b0000;
            align_redir_valid_pc_q  <= 4'b0000;
            fb_head_q              <= '0;
            for (int k = 0; k < P_FETCH_W; k = k + 1) begin
                fb_rd_idx_pc_lo_q[k]  <= p_fb_ptr_w'(k);
                fb_rd_idx_pc_hi_q[k]  <= p_fb_ptr_w'(k);
                fb_rd_idx_inst_q[k]   <= p_fb_ptr_w'(k);
                fb_rd_idx_tgt_lo_q[k] <= p_fb_ptr_w'(k);
                fb_rd_idx_tgt_hi_q[k] <= p_fb_ptr_w'(k);
                fb_rd_idx_meta_q[k]   <= p_fb_ptr_w'(k);
            end
            fb_tail_q              <= '0;
            for (int g = 0; g < p_fb_wr_grps; g = g + 1) begin
                for (int k = 0; k < P_FETCH_W; k = k + 1) begin
                    fb_wr_idx_rep_q[g][k] <= p_fb_ptr_w'(k);
                end
            end
            sv_valid_q             <= '0;
            sv_can_push_q          <= {p_sv_grps{1'b1}};
            sv_use_straddle_q      <= '0;
            fb_count_q             <= '0;
            fb_can_push_q          <= 1'b1;
        end
        else begin
            // IF1 PC update: direct registered pc_q & dedicated pc_bpu_q (isolates BPU L0 decoder fanout)
            for (int b = 0; b < p_xlen_slices; b = b + 1) begin
                if (i_redirect_valid) begin
                    pc_q[b*16 +: 16]     <= if1_fire ? seq_next_pc[b*16 +: 16] : i_redirect_pc[b*16 +: 16];
                    pc_bpu_q[b*16 +: 16] <= if1_fire ? seq_next_pc[b*16 +: 16] : i_redirect_pc[b*16 +: 16];
                end
                else if (align_redir_valid_pc_q[b]) begin
                    pc_q[b*16 +: 16]     <= align_redir_target[b*16 +: 16];
                    pc_bpu_q[b*16 +: 16] <= align_redir_target[b*16 +: 16];
                end
                else if (s2_ovr_for_pc[b]) begin
                    pc_q[b*16 +: 16]     <= bpu_o_s2_override_next_pc[b*16 +: 16];
                    pc_bpu_q[b*16 +: 16] <= bpu_o_s2_override_next_pc[b*16 +: 16];
                end
                else if (pc_adv_en[b]) begin
                    pc_q[b*16 +: 16]     <= if1_take_eff_pc[b] ? eff_pred_target[b*16 +: 16]
                                                               : pc_not_live_bpu[b*16 +: 16];
                    pc_bpu_q[b*16 +: 16] <= if1_take_eff_pc[b] ? eff_pred_target[b*16 +: 16]
                                                               : pc_not_live_bpu[b*16 +: 16];
                end
            end

            if (i_redirect_valid) begin
                // Flush IF2, BPU hold, aligner, straddle buffer, and Fetch Buffer
                bpu_hold_valid_q           <= 1'b0;
                bpu_hold_valid_rep_q       <= 16'h0000;
                bpu_hold_valid_pc_q        <= 4'h0;
                bpu_hold_straddle_q        <= 1'b0;
                straddle_redir_valid_q     <= 1'b0;
                straddle_redir_valid_tgt_q <= 4'b0000;
                if2_valid_q                <= if1_fire;
                if2_hold_valid_q           <= 1'b0;
                if2_hold_en_q              <= 8'd0;
                align_valid_q          <= 1'b0;
                align_valid_j_q        <= 4'b0000;
                align_busy_align_q     <= 8'd0;
                align_busy_if2_q       <= 10'd0;
                align_busy_icache_q    <= 1'b0;
                align_stepped_q        <= 1'b0;
                align_use_straddle_q   <= 1'b0;
                straddle_valid_q       <= 1'b0;
                align_redir_valid_q     <= 1'b0;
                align_redir_valid_byp_q <= 4'b0000;
                align_redir_valid_wr_q  <= 4'b0000;
                align_redir_valid_pc_q  <= 4'b0000;
                fb_head_q              <= '0;
                for (int k = 0; k < P_FETCH_W; k = k + 1) begin
                    fb_rd_idx_pc_lo_q[k]  <= p_fb_ptr_w'(k);
                    fb_rd_idx_pc_hi_q[k]  <= p_fb_ptr_w'(k);
                    fb_rd_idx_inst_q[k]   <= p_fb_ptr_w'(k);
                    fb_rd_idx_tgt_lo_q[k] <= p_fb_ptr_w'(k);
                    fb_rd_idx_tgt_hi_q[k] <= p_fb_ptr_w'(k);
                    fb_rd_idx_meta_q[k]   <= p_fb_ptr_w'(k);
                end
                fb_tail_q              <= '0;
                for (int g = 0; g < p_fb_wr_grps; g = g + 1) begin
                    for (int k = 0; k < P_FETCH_W; k = k + 1) begin
                        fb_wr_idx_rep_q[g][k] <= p_fb_ptr_w'(k);
                    end
                end
                sv_valid_q             <= '0;
                sv_can_push_q          <= {p_sv_grps{1'b1}};
                sv_use_straddle_q      <= '0;
                fb_count_q             <= '0;
                fb_can_push_q          <= 1'b1;
            end
            else begin
                align_redir_valid_q     <= align_j_fire;
                align_redir_valid_byp_q <= {4{align_j_fire}};
                align_redir_valid_wr_q  <= {4{align_j_fire}};
                align_redir_valid_pc_q  <= {4{align_j_fire}};

                if (align_redir_valid_q) begin
                    // Cycle T+1 of Align static JAL/C.J redirect (pure FF control): flush IF1/IF2/Align/Straddle
                    bpu_hold_valid_q           <= 1'b0;
                    bpu_hold_valid_rep_q       <= 16'h0000;
                    bpu_hold_valid_pc_q        <= 4'h0;
                    bpu_hold_straddle_q        <= 1'b0;
                    straddle_redir_valid_q     <= 1'b0;
                    straddle_redir_valid_tgt_q <= 4'b0000;
                    if2_valid_q                <= 1'b0;
                    if2_hold_valid_q           <= 1'b0;
                    if2_hold_en_q              <= 8'd0;
                    align_valid_q              <= 1'b0;
                    align_valid_j_q <= {4{1'b0}};
                    align_stepped_q            <= 1'b0;
                    align_use_straddle_q       <= 1'b0;
                    sv_valid_q                 <= '0;
                    sv_use_straddle_q          <= '0;
                    straddle_valid_q           <= 1'b0;
                end
                else begin
                    // BPU 1-entry stall hold valid (banked clear terms cap NOR3 fanout <= 4)
                    if (i_fence_i || if1_fire || s2_ovr_for_hold) begin
                        bpu_hold_valid_q    <= 1'b0;
                        bpu_hold_straddle_q <= 1'b0;
                    end
                    else if (bpu_i_req_valid) begin
                        bpu_hold_valid_q    <= 1'b1;
                        bpu_hold_straddle_q <= bpu_straddle_take;
                    end
                    else if (s2_valid_for_hold_rep[15]) begin
                        bpu_hold_straddle_q <= bpu_o_s2_straddle_take;
                    end

                    for (int rb = 0; rb < 4; rb = rb + 1) begin
                        if (i_fence_i || if1_fire || s2_ovr_for_rep[rb]) begin
                            bpu_hold_valid_rep_q[rb*4 +: 4] <= 4'h0;
                        end
                        else if (bpu_i_req_valid) begin
                            bpu_hold_valid_rep_q[rb*4 +: 4] <= 4'hF;
                        end
                    end

                    for (int rp = 0; rp < 4; rp = rp + 1) begin
                        if (i_fence_i || if1_fire || s2_ovr_for_pc[rp]) begin
                            bpu_hold_valid_pc_q[rp] <= 1'b0;
                        end
                        else if (bpu_i_req_valid) begin
                            bpu_hold_valid_pc_q[rp] <= 1'b1;
                        end
                    end

                    // Straddle redirect valid
                    if (i_fence_i) begin
                        straddle_redir_valid_q     <= 1'b0;
                        straddle_redir_valid_tgt_q <= 4'b0000;
                    end
                    else if (s2_ovr_for_if2) begin
                        straddle_redir_valid_q     <= bpu_o_s2_straddle_take;
                        straddle_redir_valid_tgt_q <= {4{bpu_o_s2_straddle_take}};
                    end
                    else if (if1_fire) begin
                        if (straddle_redir_valid_q) begin
                            straddle_redir_valid_q     <= 1'b0;
                            straddle_redir_valid_tgt_q <= 4'b0000;
                        end
                        else if (eff_straddle_take) begin
                            straddle_redir_valid_q     <= 1'b1;
                            straddle_redir_valid_tgt_q <= 4'b1111;
                        end
                    end

                    // IF1 -> IF2 valid
                    if (!if2_stall && icache_o_if1_ready) begin
                        if2_valid_q <= if1_fire;
                    end

                    // IF2 miss/refill hold control
                    if (if2_deliver_valid && !align_busy) begin
                        if2_hold_valid_q <= 1'b0;
                        if2_hold_en_q    <= 8'd0;
                    end
                    else if (if2_valid_q && !icache_o_if1_ready && !align_busy) begin
                        if2_hold_valid_q <= 1'b1;
                        if2_hold_en_q    <= 8'hFF;
                    end

                    // IF2 -> Aligner valid & step state
                    if (align_j_fire) begin
                        align_valid_q        <= 1'b0;
                        align_valid_j_q <= {4{1'b0}};
                        align_stepped_q      <= 1'b0;
                        align_use_straddle_q <= 1'b0;
                        sv_valid_q           <= '0;
                        sv_use_straddle_q    <= '0;
                    end
                    else if (!align_busy) begin
                        if (if2_deliver_valid) begin
                            align_valid_q        <= 1'b1;
                            align_valid_j_q <= {4{1'b1}};
                            align_stepped_q      <= 1'b0;
                            align_use_straddle_q <= if2_use_straddle;
                            sv_valid_q           <= {p_sv_grps{1'b1}};
                            sv_use_straddle_q    <= {p_sv_grps{if2_use_straddle}};
                        end
                        else begin
                            align_valid_q        <= 1'b0;
                            align_valid_j_q <= {4{1'b0}};
                            align_stepped_q      <= 1'b0;
                            align_use_straddle_q <= 1'b0;
                            sv_valid_q           <= '0;
                            sv_use_straddle_q    <= '0;
                        end
                    end
                    else if (align_can_step) begin
                        align_stepped_q      <= 1'b1;
                        align_use_straddle_q <= 1'b0;
                        sv_use_straddle_q    <= '0;
                    end

                    // Straddle valid
                    if (set_straddle) begin
                        straddle_valid_q <= 1'b1;
                    end
                    else if (clr_straddle) begin
                        straddle_valid_q <= 1'b0;
                    end
                end

                align_busy_align_q  <= {8{align_busy_nxt}};
                align_busy_if2_q    <= {10{align_busy_nxt}};
                align_busy_icache_q <= align_busy_nxt;

                // Fetch Buffer pointer & count update
                fb_head_q     <= fb_head_nxt;
                for (int k = 0; k < P_FETCH_W; k = k + 1) begin
                    fb_rd_idx_pc_lo_q[k]  <= fb_head_nxt + p_fb_ptr_w'(k);
                    fb_rd_idx_pc_hi_q[k]  <= fb_head_nxt + p_fb_ptr_w'(k);
                    fb_rd_idx_inst_q[k]   <= fb_head_nxt + p_fb_ptr_w'(k);
                    fb_rd_idx_tgt_lo_q[k] <= fb_head_nxt + p_fb_ptr_w'(k);
                    fb_rd_idx_tgt_hi_q[k] <= fb_head_nxt + p_fb_ptr_w'(k);
                    fb_rd_idx_meta_q[k]   <= fb_head_nxt + p_fb_ptr_w'(k);
                end
                fb_tail_q     <= fb_tail_nxt;
                for (int g = 0; g < p_fb_wr_grps; g = g + 1) begin
                    for (int k = 0; k < P_FETCH_W; k = k + 1) begin
                        fb_wr_idx_rep_q[g][k] <= fb_tail_nxt + p_fb_ptr_w'(k);
                    end
                end
                fb_count_q    <= fb_count_nxt;
                fb_can_push_q <= fb_can_push_nxt;
                sv_can_push_q <= {p_sv_grps{fb_can_push_nxt}};
            end
        end
    end

    // Datapath registers (no reset, no i_redirect_valid gating; qualified by *_valid_q)
    always_ff @(posedge clk) begin
        for (int s = 0; s < p_xlen_slices; s = s + 1) begin
            if (!bpu_hold_valid_rep_q[9 + s]) begin
                bpu_hold_target_q[s*16 +: 16] <= bpu_o_pred_target[s*16 +: 16];
            end
            else if (s2_valid_for_hold_rep[9 + s]) begin
                bpu_hold_target_q[s*16 +: 16] <= bpu_o_s2_pred_target[s*16 +: 16];
            end
        end
        for (int s = 0; s < 2; s = s + 1) begin
            if (!bpu_hold_valid_rep_q[13 + s]) begin
                bpu_hold_ghr_q[s*16 +: 16] <= bpu_o_pred_ghr[s*16 +: 16];
            end
            else if (s2_valid_for_hold_rep[13 + s]) begin
                bpu_hold_ghr_q[s*16 +: 16] <= bpu_o_s2_pred_ghr[s*16 +: 16];
            end
        end
        if (!bpu_hold_valid_rep_q[15]) begin
            bpu_hold_taken_q     <= bpu_take;
            bpu_hold_br_offset_q <= bpu_o_pred_br_offset;
            bpu_hold_ras_tos_q   <= bpu_o_pred_ras_tos;
            bpu_hold_tage_meta_q <= bpu_o_pred_tage_meta;
        end
        else if (s2_valid_for_hold_rep[15]) begin
            bpu_hold_taken_q     <= bpu_s2_take;
            bpu_hold_br_offset_q <= bpu_o_s2_pred_br_offset;
            bpu_hold_ras_tos_q   <= bpu_o_s2_pred_ras_tos;
            bpu_hold_tage_meta_q <= bpu_o_s2_pred_tage_meta;
        end

        for (int s = 0; s < p_xlen_slices; s = s + 1) begin
            if (s2_valid_for_if2_rep[2 + s] || !straddle_redir_valid_tgt_q[s]) begin
                straddle_redir_target_q[s*16 +: 16] <= s2_valid_for_if2_rep[2 + s] ? bpu_o_s2_pred_target[s*16 +: 16] : eff_pred_target[s*16 +: 16];
            end
        end
        for (int s = 0; s < 2; s = s + 1) begin
            if (s2_valid_for_if2_rep[6 + s] || !straddle_redir_valid_q) begin
                straddle_redir_ghr_q[s*16 +: 16] <= s2_valid_for_if2_rep[6 + s] ? bpu_o_s2_pred_ghr[s*16 +: 16] : eff_pred_ghr[s*16 +: 16];
            end
        end
        if (s2_valid_for_if2_rep[8] || !straddle_redir_valid_q) begin
            straddle_redir_ras_tos_q   <= s2_valid_for_if2_rep[8] ? bpu_o_s2_pred_ras_tos   : eff_pred_ras_tos;
            straddle_redir_tage_meta_q <= s2_valid_for_if2_rep[8] ? bpu_o_s2_pred_tage_meta : eff_pred_tage_meta;
        end

        for (int s = 0; s < p_xlen_slices; s = s + 1) begin
            if (!align_busy_if2_q[s]) begin
                if2_pc_q[s*16 +: 16] <= eff_pc[s*16 +: 16];
            end
        end
        for (int s = 0; s < p_xlen_slices; s = s + 1) begin
            if (!align_busy_if2_q[4 + s]) begin
                if2_pred_target_q[s*16 +: 16] <= (!i_redirect_valid && straddle_redir_valid_tgt_q[s])
                    ? straddle_redir_target_q[s*16 +: 16]
                    : eff_pred_target[s*16 +: 16];
            end
            else if (s2_valid_for_if2_rep[2 + s]) begin
                if2_pred_target_q[s*16 +: 16] <= bpu_o_s2_pred_target[s*16 +: 16];
            end
        end
        if (!align_busy_if2_q[8]) begin
            if2_pred_taken_q     <= i_redirect_valid ? 1'b0 : (straddle_redir_valid_q ? 1'b1 : eff_pred_taken);
            if2_pred_br_offset_q <= i_redirect_valid ? 3'd0 : (straddle_redir_valid_q ? 3'd0 : eff_pred_br_offset);
        end
        else if (s2_valid_for_if2_rep[8]) begin
            if2_pred_taken_q     <= bpu_s2_take;
            if2_pred_br_offset_q <= bpu_o_s2_pred_br_offset;
        end
        for (int s = 0; s < 2; s = s + 1) begin
            if (!align_busy_if2_q[9]) begin
                if2_pred_ghr_q[s*16 +: 16] <= i_redirect_valid
                    ? bpu_o_pred_ghr[s*16 +: 16]
                    : (straddle_redir_valid_q
                        ? (s2_valid_for_if2_rep[6 + s] ? bpu_o_s2_pred_ghr[s*16 +: 16] : straddle_redir_ghr_q[s*16 +: 16])
                        : eff_pred_ghr[s*16 +: 16]);
            end
            else if (s2_valid_for_if2_rep[6 + s]) begin
                if2_pred_ghr_q[s*16 +: 16] <= bpu_o_s2_pred_ghr[s*16 +: 16];
            end
        end
        if (!align_busy_if2_q[9]) begin
            if2_pred_ras_tos_q   <= i_redirect_valid ? bpu_o_pred_ras_tos   : (straddle_redir_valid_q ? (s2_valid_for_if2_rep[8] ? bpu_o_s2_pred_ras_tos   : straddle_redir_ras_tos_q)   : eff_pred_ras_tos);
            if2_pred_tage_meta_q <= i_redirect_valid ? bpu_o_pred_tage_meta : (straddle_redir_valid_q ? (s2_valid_for_if2_rep[8] ? bpu_o_s2_pred_tage_meta : straddle_redir_tage_meta_q) : eff_pred_tage_meta);
        end
        else if (s2_valid_for_if2_rep[8]) begin
            if2_pred_ras_tos_q   <= bpu_o_s2_pred_ras_tos;
            if2_pred_tage_meta_q <= bpu_o_s2_pred_tage_meta;
        end

        if (!if2_hold_en_q[0]) if2_hold_pc_q[31:0]        <= if2_pc_q[31:0];
        if (!if2_hold_en_q[2]) begin
            if2_hold_pred_taken_q     <= s2_valid_for_if2_rep[8] ? bpu_s2_take             : if2_pred_taken_q;
            if2_hold_pred_br_offset_q <= s2_valid_for_if2_rep[8] ? bpu_o_s2_pred_br_offset : if2_pred_br_offset_q;
        end
        if (!if2_hold_en_q[3]) begin
            if2_hold_pred_target_q[15:0]  <= s2_valid_for_if2_rep[2] ? bpu_o_s2_pred_target[15:0]  : if2_pred_target_q[15:0];
            if2_hold_pred_target_q[31:16] <= s2_valid_for_if2_rep[3] ? bpu_o_s2_pred_target[31:16] : if2_pred_target_q[31:16];
        end
        if (!if2_hold_en_q[5]) begin
            if2_hold_pred_ghr_q[15:0]  <= s2_valid_for_if2_rep[6] ? bpu_o_s2_pred_ghr[15:0]  : if2_pred_ghr_q[15:0];
            if2_hold_pred_ghr_q[31:16] <= s2_valid_for_if2_rep[7] ? bpu_o_s2_pred_ghr[31:16] : if2_pred_ghr_q[31:16];
        end
        if (!if2_hold_en_q[6]) if2_hold_pred_ras_tos_q       <= s2_valid_for_if2_rep[8] ? bpu_o_s2_pred_ras_tos       : if2_pred_ras_tos_q;
        if (!if2_hold_en_q[7]) if2_hold_pred_tage_meta_q     <= s2_valid_for_if2_rep[8] ? bpu_o_s2_pred_tage_meta     : if2_pred_tage_meta_q;

        if (!align_busy_align_q[0]) align_data_q[31:0]   <= icache_o_if2_data[31:0];
        if (!align_busy_align_q[1]) align_data_q[63:32]  <= icache_o_if2_data[63:32];
        if (!align_busy_align_q[2]) align_data_q[95:64]  <= icache_o_if2_data[95:64];
        if (!align_busy_align_q[3]) align_data_q[127:96] <= icache_o_if2_data[127:96];

        if (!align_busy_align_q[4]) begin
            align_hw_is32_q   <= if2_hw_is32;
            for (int g = 0; g < p_sv_grps; g = g + 1) begin
                sv_hw_is32_q[g] <= if2_hw_is32;
            end
            sv_exc_valid_q    <= {p_sv_grps{if2_resp_exc_valid}};
            align_pc_q[31:0]  <= eff_if2_pc[31:0];
            align_lb_off_q    <= if2_lb_off;
            align_lb_other_q  <= if2_lb_other;
            align_use_lo_q    <= if2_use_lo;
            align_exc_valid_q <= if2_resp_exc_valid;
            align_exc_cause_q <= if2_resp_exc_cause;
        end
        // Upper 32 bits of align_pc_q updated in g_dp_hi64 when P_XLEN > 32
        if (!align_busy_align_q[6]) begin
            align_pred_taken_q     <= eff_if2_pred_taken;
            sv_pred_taken_q        <= {p_sv_grps{eff_if2_pred_taken}};
            align_pred_target_q    <= eff_if2_pred_target;
            align_pred_br_offset_q <= eff_if2_pred_br_offset;
            for (int g = 0; g < p_sv_grps; g = g + 1) begin
                sv_pred_br_off_q[g] <= eff_if2_pred_br_offset;
            end
        end
        if (!align_busy_align_q[7]) begin
            align_pred_ghr_q       <= eff_if2_pred_ghr;
            align_pred_ras_tos_q   <= eff_if2_pred_ras_tos;
            align_pred_tage_meta_q <= eff_if2_pred_tage_meta;
            align_offset_q         <= eff_if2_pc[3:1];
            for (int g = 0; g < p_sv_grps; g = g + 1) begin
                sv_offset_q[g] <= eff_if2_pc[3:1];
            end
            align_step_lb_q        <= 1'b0;
        end
        else if (align_can_step) begin
            align_offset_q  <= p3[2:0];
            for (int g = 0; g < p_sv_grps; g = g + 1) begin
                sv_offset_q[g] <= p3[2:0];
            end
            align_step_lb_q <= step_nxt_last_beat;
        end

        if (align_valid_j_q[0] && set_straddle) begin
            straddle_lo_q        <= hw[7];
            straddle_is_jal_q    <= (hw[7][6:0] == 7'b1101111);
            straddle_pc_q[15:0]  <= {align_pc_q[15:4], 4'd14};
            straddle_ghr_q       <= align_pred_ghr_q;
            straddle_ras_tos_q   <= align_pred_ras_tos_q;
            straddle_tage_meta_q <= align_pred_tage_meta_q;
        end
        if (align_valid_j_q[1] && set_straddle) straddle_pc_q[31:16] <= align_pc_q[31:16];

        align_redir_is_call_q <= align_j_is_call;
        align_redir_rvc_q     <= align_j_rvc;
        align_redir_fb_idx_q  <= align_j_hit0 ? fb_wr_idx_rep_q[0][0] :
                                 (align_j_hit1 ? fb_wr_idx_rep_q[0][1] : fb_wr_idx_rep_q[0][2]);
        align_redir_pc_q      <= align_j_pc;
        align_redir_imm_q     <= align_j_imm_lo;
        align_redir_ghr_q     <= align_pred_ghr_q;
        align_redir_ras_tos_q <= align_pred_ras_tos_q;
    end

    // Upper-32-bit datapath registers (RV64 only)
    generate
        if (P_XLEN > 32) begin : g_dp_hi64
            always_ff @(posedge clk) begin
                if (!if2_hold_en_q[1]) if2_hold_pc_q[63:32] <= if2_pc_q[63:32];
                if (!if2_hold_en_q[4]) begin
                    if2_hold_pred_target_q[47:32] <= s2_valid_for_if2_rep[4] ? bpu_o_s2_pred_target[47:32] : if2_pred_target_q[47:32];
                    if2_hold_pred_target_q[63:48] <= s2_valid_for_if2_rep[5] ? bpu_o_s2_pred_target[63:48] : if2_pred_target_q[63:48];
                end
                if (!align_busy_align_q[5]) begin
                    align_pc_q[63:32] <= eff_if2_pc[63:32];
                end
                if (align_valid_j_q[2] && set_straddle) straddle_pc_q[47:32] <= align_pc_q[47:32];
                if (align_valid_j_q[3] && set_straddle) straddle_pc_q[63:48] <= align_pc_q[63:48];
            end
        end
        else begin : g_dp_hi32_unused
            logic unused_hi32_ctrl;
            logic [P_FETCH_W-1:0] unused_fb_hi_idx;
            for (genvar k = 0; k < P_FETCH_W; k = k + 1) begin : g_u_hi_idx
                assign unused_fb_hi_idx[k] = (^fb_rd_idx_pc_hi_q[k]) ^ (^fb_rd_idx_tgt_hi_q[k]);
            end
            assign unused_hi32_ctrl = if2_hold_en_q[1] ^ if2_hold_en_q[4] ^
                                      (^align_redir_valid_byp_q[3:2]) ^
                                      align_busy_align_q[5] ^ (^unused_fb_hi_idx);
        end
    endgenerate

    // 3-way RVC decompression moved to Fetch Buffer write side (cuts RVC out of IF2->ID->ZMV->ICQ path)
    logic [31:0] s_inst_exp [0:P_FETCH_W-1];
    generate
        for (genvar k = 0; k < P_FETCH_W; k = k + 1) begin : g_rvc_wr_exp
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

            assign inst_lo_half  = mux4(op, q0_lo, q1_lo, q2_lo, p_inst_none);
            assign inst_hi_half  = mux4(op, q0_hi, q1_hi, q2_hi, p_inst_none);
            assign inst_raw      = funct3[2] ? inst_hi_half : inst_lo_half;
            assign decomp_inst_k = rvc_valid ? inst_raw : p_inst_none;
            assign s_inst_exp[k] = s_rvc[k] ? decomp_inst_k : s_inst[k];
        end
    endgenerate

    // Parallel per-entry Fetch Buffer writes (12-way replicated wr_idx & 6-way replicated s_valid)
    generate
        for (genvar e = 0; e < P_FB_DEPTH; e = e + 1) begin : g_fb_wr
            logic [p_fb_wr_grps-1:0] wr_m0, wr_m1, wr_m2, wr_en_g;
            for (genvar g = 0; g < p_fb_wr_grps; g = g + 1) begin : g_wrm
                assign wr_m0[g]   = (fb_wr_idx_rep_q[g][0] == p_fb_ptr_w'(e));
                assign wr_m1[g]   = (fb_wr_idx_rep_q[g][1] == p_fb_ptr_w'(e));
                assign wr_m2[g]   = (fb_wr_idx_rep_q[g][2] == p_fb_ptr_w'(e));
                assign wr_en_g[g] = (s_valid_rep[g >> 1][0] && wr_m0[g]) ||
                                    (s_valid_rep[g >> 1][1] && wr_m1[g]) ||
                                    (s_valid_rep[g >> 1][2] && wr_m2[g]);
            end

            logic [15:0] wr_pc_b0, wr_pc_b1;
            logic [15:0] wr_inst_lo, wr_inst_hi;
            logic [15:0] wr_tgt_b0, wr_tgt_b1;
            logic        wr_rvc, wr_ptak, wr_excv;
            logic [3:0]  wr_excc;

            assign wr_rvc     = wr_m2[0]  ? s_rvc[2]          : (wr_m1[0]  ? s_rvc[1]          : s_rvc[0]);
            assign wr_ptak    = wr_m2[0]  ? s_ptak_eff[2]       : (wr_m1[0]  ? s_ptak_eff[1]       : s_ptak_eff[0]);
            assign wr_excv    = wr_m0[0]  && s_excv[0];
            assign wr_excc    = wr_m0[0]  ? s_excc[0]           : 4'd0;
            assign wr_pc_b0   = wr_m2[2]  ? s_pc[2][15:0]       : (wr_m1[2]  ? s_pc[1][15:0]       : s_pc[0][15:0]);
            assign wr_pc_b1   = wr_m2[3]  ? s_pc[2][31:16]      : (wr_m1[3]  ? s_pc[1][31:16]      : s_pc[0][31:16]);
            assign wr_inst_lo = wr_m2[6]  ? s_inst_exp[2][15:0]  : (wr_m1[6]  ? s_inst_exp[1][15:0]  : s_inst_exp[0][15:0]);
            assign wr_inst_hi = wr_m2[7]  ? s_inst_exp[2][31:16] : (wr_m1[7]  ? s_inst_exp[1][31:16] : s_inst_exp[0][31:16]);
            logic [3:0] ar_patch_e;
            for (genvar s = 0; s < 4; s = s + 1) begin : g_ar_patch
                assign ar_patch_e[s] = align_redir_valid_wr_q[s] && (align_redir_fb_idx_q == p_fb_ptr_w'(e));
            end
            assign wr_tgt_b0  = ar_patch_e[0] ? align_redir_target[15:0]  : align_pred_target_q[15:0];
            assign wr_tgt_b1  = ar_patch_e[1] ? align_redir_target[31:16] : align_pred_target_q[31:16];

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fb_is_rvc_q[e]     <= 1'b0;
                    fb_pred_taken_q[e] <= 1'b0;
                    fb_exc_valid_q[e]  <= 1'b0;
                end
                else if (wr_en_g[0]) begin
                    fb_is_rvc_q[e]     <= wr_rvc;
                    fb_pred_taken_q[e] <= wr_ptak;
                    fb_exc_valid_q[e]  <= wr_excv;
                end
            end

            always_ff @(posedge clk) begin
                if (wr_en_g[0]) begin
                    fb_exc_cause_q[e]    <= wr_excc;
                    fb_pred_ras_tos_q[e] <= (wr_m0[0] && use_straddle) ? straddle_ras_tos_q : align_pred_ras_tos_q;
                    fb_pred_ghr_q[e]     <= (wr_m0[0] && use_straddle) ? straddle_ghr_q     : align_pred_ghr_q;
                end
                if (wr_en_g[1])  fb_pred_tage_meta_q[e]      <= (wr_m0[1] && use_straddle) ? straddle_tage_meta_q : align_pred_tage_meta_q;
                if (wr_en_g[2])  fb_pc_q[e][15:0]            <= wr_pc_b0;
                if (wr_en_g[3])  fb_pc_q[e][31:16]           <= wr_pc_b1;
                if (wr_en_g[6])  fb_inst_q[e][15:0]          <= wr_inst_lo;
                if (wr_en_g[7])  fb_inst_q[e][31:16]         <= wr_inst_hi;
                if (wr_en_g[8]  || ar_patch_e[0]) fb_pred_target_q[e][15:0]  <= wr_tgt_b0;
                if (wr_en_g[9]  || ar_patch_e[1]) fb_pred_target_q[e][31:16] <= wr_tgt_b1;
            end

            if (P_XLEN > 32) begin : g_fb_wr_hi
                logic [15:0] wr_pc_b2, wr_pc_b3;
                logic [15:0] wr_tgt_b2, wr_tgt_b3;
                assign wr_pc_b2  = wr_m2[4] ? s_pc[2][47:32] : (wr_m1[4] ? s_pc[1][47:32] : s_pc[0][47:32]);
                assign wr_pc_b3  = wr_m2[5] ? s_pc[2][63:48] : (wr_m1[5] ? s_pc[1][63:48] : s_pc[0][63:48]);
                assign wr_tgt_b2 = ar_patch_e[2] ? align_redir_target[47:32] : align_pred_target_q[47:32];
                assign wr_tgt_b3 = ar_patch_e[3] ? align_redir_target[63:48] : align_pred_target_q[63:48];

                always_ff @(posedge clk) begin
                    if (wr_en_g[4]) fb_pc_q[e][47:32] <= wr_pc_b2;
                    if (wr_en_g[5]) fb_pc_q[e][63:48] <= wr_pc_b3;
                    if (wr_en_g[10] || ar_patch_e[2]) fb_pred_target_q[e][47:32] <= wr_tgt_b2;
                    if (wr_en_g[11] || ar_patch_e[3]) fb_pred_target_q[e][63:48] <= wr_tgt_b3;
                end
            end
            else begin : g_fb_wr_hi_unused
                logic unused_fb_wr_hi;
                assign unused_fb_wr_hi = (^wr_en_g[5:4]) ^ (^wr_en_g[11:10]) ^ (^ar_patch_e[3:2]);
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Explicit hierarchy-boundary connectivity (assigns)
    // ------------------------------------------------------------------------
    assign o_itlb_req_valid        = if1_req_valid && icache_o_if1_ready;
    assign o_itlb_req_vaddr        = eff_pc;

    assign bpu_i_flush             = i_fence_i;
    assign bpu_i_req_valid         = i_redirect_valid ? (!i_fence_i && i_itlb_req_ready && icache_o_if1_ready) : (!straddle_redir_valid_q && !bpu_hold_valid_q);
    assign bpu_i_pc                = i_redirect_valid ? i_redirect_pc : pc_bpu_q;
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
    assign bpu_i_align_redir_valid   = align_redir_valid_q && !i_redirect_valid;
    assign bpu_i_align_redir_is_call = align_redir_is_call_q;
    assign bpu_i_align_redir_link_pc = align_redir_link_pc;
    assign bpu_i_align_redir_ghr     = align_redir_ghr_q;
    assign bpu_i_align_redir_ras_tos = align_redir_ras_tos_q;

    assign icache_i_invalidate     = i_fence_i;
    assign icache_i_if1_valid      = if1_req_valid;
    assign icache_i_if1_vaddr      = eff_pc;
    assign icache_i_if2_kill       = i_redirect_valid || align_redir_valid_q;
    assign icache_i_if2_stall      = align_busy_icache_q;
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
