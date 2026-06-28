/*
 The MIT License (MIT)

 Copyright (c) 2026 Yusen Wang @yusen.w@qq.com

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

// Decode/dispatch physical boundary for the planned small OoO backend.
//
// This module owns the timing-sensitive DP work:
// - speculative RAT update;
// - physical-register free-list allocation;
// - in-order ROB allocation;
// - IQ/RS enqueue;
// - LQ/SQ enqueue.
//
// It intentionally does not perform issue select.  Wakeup/select belongs in IS,
// one registered stage after DP, so decode/rename does not grow into the EX/IF
// redirect critical path.
module ooo_dispatch_dp #(
    parameter int unsigned ROB_DEPTH = `OOO_ROB_DEPTH,
    parameter int unsigned IQ_DEPTH = `OOO_IQ_DEPTH,
    parameter int unsigned PHYS_REGS = `OOO_PHYS_REGS,
    parameter int unsigned LQ_DEPTH = `OOO_LQ_DEPTH,
    parameter int unsigned SQ_DEPTH = `OOO_SQ_DEPTH,
    parameter int unsigned BR_CKPT_DEPTH = `OOO_BRANCH_CKPT_DEPTH,
    parameter int unsigned ROB_IDX_WIDTH = $clog2(ROB_DEPTH),
    parameter int unsigned IQ_IDX_WIDTH = $clog2(IQ_DEPTH),
    parameter int unsigned PHYS_IDX_WIDTH = $clog2(PHYS_REGS),
    parameter int unsigned LQ_IDX_WIDTH = $clog2(LQ_DEPTH),
    parameter int unsigned SQ_IDX_WIDTH = $clog2(SQ_DEPTH),
    parameter int unsigned BR_CKPT_IDX_WIDTH = $clog2(BR_CKPT_DEPTH),
    parameter int unsigned ROB_COUNT_WIDTH = $clog2(ROB_DEPTH + 1),
    parameter int unsigned IQ_COUNT_WIDTH = $clog2(IQ_DEPTH + 1),
    parameter int unsigned LQ_COUNT_WIDTH = $clog2(LQ_DEPTH + 1),
    parameter int unsigned SQ_COUNT_WIDTH = $clog2(SQ_DEPTH + 1),
    parameter int unsigned BR_CKPT_COUNT_WIDTH = $clog2(BR_CKPT_DEPTH + 1)
) (
    input wire clk,
    input wire rst_n,

    input wire flush_i,
    input wire                         branch_recover_valid_i,
    input wire [ROB_IDX_WIDTH-1:0]     branch_recover_rob_id_i,

    input wire                         uop0_valid_i,
    input wire [`DECINFO_WIDTH-1:0]    uop0_dec_info_bus_i,
    input wire [`REG_DATA_WIDTH-1:0]   uop0_dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0]  uop0_pc_i,
    input wire [`INST_DATA_WIDTH-1:0]  uop0_inst_i,
    input wire                         uop0_rd_we_i,
    input wire [`REG_ADDR_WIDTH-1:0]   uop0_rd_i,
    input wire                         uop0_rs1_re_i,
    input wire [`REG_ADDR_WIDTH-1:0]   uop0_rs1_i,
    input wire [`REG_DATA_WIDTH-1:0]   uop0_rs1_data_i,
    input wire                         uop0_rs2_re_i,
    input wire [`REG_ADDR_WIDTH-1:0]   uop0_rs2_i,
    input wire [`REG_DATA_WIDTH-1:0]   uop0_rs2_data_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  uop0_legacy_commit_id_i,
    input wire                         uop0_pred_branch_i,
    input wire                         uop0_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0]  uop0_pred_target_i,
    input wire                         uop0_illegal_i,

    input wire                         uop1_valid_i,
    input wire [`DECINFO_WIDTH-1:0]    uop1_dec_info_bus_i,
    input wire [`REG_DATA_WIDTH-1:0]   uop1_dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0]  uop1_pc_i,
    input wire [`INST_DATA_WIDTH-1:0]  uop1_inst_i,
    input wire                         uop1_rd_we_i,
    input wire [`REG_ADDR_WIDTH-1:0]   uop1_rd_i,
    input wire                         uop1_rs1_re_i,
    input wire [`REG_ADDR_WIDTH-1:0]   uop1_rs1_i,
    input wire [`REG_DATA_WIDTH-1:0]   uop1_rs1_data_i,
    input wire                         uop1_rs2_re_i,
    input wire [`REG_ADDR_WIDTH-1:0]   uop1_rs2_i,
    input wire [`REG_DATA_WIDTH-1:0]   uop1_rs2_data_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  uop1_legacy_commit_id_i,
    input wire                         uop1_pred_branch_i,
    input wire                         uop1_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0]  uop1_pred_target_i,
    input wire                         uop1_illegal_i,

    input wire                         complete0_valid_i,
    input wire [ROB_IDX_WIDTH-1:0]     complete0_rob_id_i,
    input wire                         complete0_rd_we_i,
    input wire [PHYS_IDX_WIDTH-1:0]    complete0_rd_phys_i,
    input wire [`REG_DATA_WIDTH-1:0]   complete0_data_i,
    input wire                         complete1_valid_i,
    input wire [ROB_IDX_WIDTH-1:0]     complete1_rob_id_i,
    input wire                         complete1_rd_we_i,
    input wire [PHYS_IDX_WIDTH-1:0]    complete1_rd_phys_i,
    input wire [`REG_DATA_WIDTH-1:0]   complete1_data_i,

    output wire                        issue0_valid_o,
    input wire                         issue0_ready_i,
    output wire                        issue0_pipe_ex1_o,
    output wire [ROB_IDX_WIDTH-1:0]    issue0_rob_id_o,
    output wire [2:0]                  issue0_kind_o,
    output wire [`DECINFO_WIDTH-1:0]   issue0_dec_info_bus_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue0_dec_imm_o,
    output wire [`INST_ADDR_WIDTH-1:0] issue0_pc_o,
    output wire [`INST_DATA_WIDTH-1:0] issue0_inst_o,
    output wire [PHYS_IDX_WIDTH-1:0]   issue0_src1_phys_o,
    output wire [PHYS_IDX_WIDTH-1:0]   issue0_src2_phys_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue0_src1_data_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue0_src2_data_o,
    output wire [`COMMIT_ID_WIDTH-1:0] issue0_legacy_commit_id_o,
    output wire [`REG_ADDR_WIDTH-1:0]  issue0_rd_arch_o,
    output wire [PHYS_IDX_WIDTH-1:0]   issue0_dst_phys_o,
    output wire                        issue0_dst_we_o,
    output wire                        issue0_pred_branch_o,
    output wire                        issue0_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] issue0_pred_target_o,

    output wire                        issue1_valid_o,
    input wire                         issue1_ready_i,
    output wire                        issue1_pipe_ex1_o,
    output wire [ROB_IDX_WIDTH-1:0]    issue1_rob_id_o,
    output wire [2:0]                  issue1_kind_o,
    output wire [`DECINFO_WIDTH-1:0]   issue1_dec_info_bus_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue1_dec_imm_o,
    output wire [`INST_ADDR_WIDTH-1:0] issue1_pc_o,
    output wire [`INST_DATA_WIDTH-1:0] issue1_inst_o,
    output wire [PHYS_IDX_WIDTH-1:0]   issue1_src1_phys_o,
    output wire [PHYS_IDX_WIDTH-1:0]   issue1_src2_phys_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue1_src1_data_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue1_src2_data_o,
    output wire [`COMMIT_ID_WIDTH-1:0] issue1_legacy_commit_id_o,
    output wire [`REG_ADDR_WIDTH-1:0]  issue1_rd_arch_o,
    output wire [PHYS_IDX_WIDTH-1:0]   issue1_dst_phys_o,
    output wire                        issue1_dst_we_o,
    output wire                        issue1_pred_branch_o,
    output wire                        issue1_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] issue1_pred_target_o,

    output wire                        uop0_accept_o,
    output wire                        uop1_accept_o,
    output wire                        uop0_enq_fire_o,
    output wire [ROB_IDX_WIDTH-1:0]    uop0_enq_rob_id_o,
    output wire [PHYS_IDX_WIDTH-1:0]   uop0_enq_dst_phys_o,
    output wire                        uop0_enq_dst_we_o,
    output wire                        uop1_enq_fire_o,
    output wire [ROB_IDX_WIDTH-1:0]    uop1_enq_rob_id_o,
    output wire [PHYS_IDX_WIDTH-1:0]   uop1_enq_dst_phys_o,
    output wire                        uop1_enq_dst_we_o,
    output wire                        dispatch_stall_o,
    output wire                        pair_blocked_o,

    output wire [ROB_COUNT_WIDTH-1:0]  rob_used_o,
    output wire [IQ_COUNT_WIDTH-1:0]   iq_used_o,
    output wire [LQ_COUNT_WIDTH-1:0]   lq_used_o,
    output wire [SQ_COUNT_WIDTH-1:0]   sq_used_o,
    output wire [BR_CKPT_COUNT_WIDTH-1:0] branch_ckpt_used_o,
    output wire                        rob_full_o,
    output wire                        iq_full_o,
    output wire                        lq_full_o,
    output wire                        sq_full_o,
    output wire                        branch_ckpt_full_o,

    output wire                        commit0_valid_o,
    output wire [ROB_IDX_WIDTH-1:0]    commit0_rob_id_o,
    output wire [`REG_ADDR_WIDTH-1:0]  commit0_rd_arch_o,
    output wire                        commit0_rd_we_o,
    output wire [PHYS_IDX_WIDTH-1:0]   commit0_rd_phys_o,
    output wire [PHYS_IDX_WIDTH-1:0]   commit0_old_rd_phys_o,
    output wire                        commit0_is_store_o,

    output wire                        commit1_valid_o,
    output wire [ROB_IDX_WIDTH-1:0]    commit1_rob_id_o,
    output wire [`REG_ADDR_WIDTH-1:0]  commit1_rd_arch_o,
    output wire                        commit1_rd_we_o,
    output wire [PHYS_IDX_WIDTH-1:0]   commit1_rd_phys_o,
    output wire [PHYS_IDX_WIDTH-1:0]   commit1_old_rd_phys_o,
    output wire                        commit1_is_store_o
);

    localparam logic [PHYS_IDX_WIDTH-1:0] ZERO_PHYS =
        {PHYS_IDX_WIDTH{1'b0}};
    localparam logic [ROB_COUNT_WIDTH-1:0] ROB_DEPTH_COUNT =
        ROB_COUNT_WIDTH'(ROB_DEPTH);
    localparam logic [IQ_COUNT_WIDTH-1:0] IQ_DEPTH_COUNT =
        IQ_COUNT_WIDTH'(IQ_DEPTH);
    localparam logic [LQ_COUNT_WIDTH-1:0] LQ_DEPTH_COUNT =
        LQ_COUNT_WIDTH'(LQ_DEPTH);
    localparam logic [SQ_COUNT_WIDTH-1:0] SQ_DEPTH_COUNT =
        SQ_COUNT_WIDTH'(SQ_DEPTH);
    localparam logic [BR_CKPT_COUNT_WIDTH-1:0] BR_CKPT_DEPTH_COUNT =
        BR_CKPT_COUNT_WIDTH'(BR_CKPT_DEPTH);

    localparam logic [2:0] UOP_KIND_ALU = 3'd0;
    localparam logic [2:0] UOP_KIND_BRANCH = 3'd1;
    localparam logic [2:0] UOP_KIND_LOAD = 3'd2;
    localparam logic [2:0] UOP_KIND_STORE = 3'd3;
    localparam logic [2:0] UOP_KIND_MUL = 3'd4;
    localparam logic [2:0] UOP_KIND_DIV = 3'd5;
    localparam logic [2:0] UOP_KIND_CSR_SYS = 3'd6;
    localparam logic [2:0] UOP_KIND_OTHER = 3'd7;

    localparam logic [1:0] PIPE_EX0 = 2'b01;
    localparam logic [1:0] PIPE_EX1 = 2'b10;
    localparam logic [1:0] PIPE_BOTH = 2'b11;

    function automatic logic [ROB_IDX_WIDTH-1:0] rob_inc(
        input logic [ROB_IDX_WIDTH-1:0] idx
    );
        begin
            rob_inc = (idx == ROB_IDX_WIDTH'(ROB_DEPTH - 1)) ?
                      {ROB_IDX_WIDTH{1'b0}} :
                      (idx + ROB_IDX_WIDTH'(1));
        end
    endfunction

    function automatic logic [IQ_IDX_WIDTH-1:0] iq_inc(
        input logic [IQ_IDX_WIDTH-1:0] idx
    );
        begin
            iq_inc = (idx == IQ_IDX_WIDTH'(IQ_DEPTH - 1)) ?
                     {IQ_IDX_WIDTH{1'b0}} :
                     (idx + IQ_IDX_WIDTH'(1));
        end
    endfunction

    function automatic logic [LQ_IDX_WIDTH-1:0] lq_inc(
        input logic [LQ_IDX_WIDTH-1:0] idx
    );
        begin
            lq_inc = (idx == LQ_IDX_WIDTH'(LQ_DEPTH - 1)) ?
                     {LQ_IDX_WIDTH{1'b0}} :
                     (idx + LQ_IDX_WIDTH'(1));
        end
    endfunction

    function automatic logic [SQ_IDX_WIDTH-1:0] sq_inc(
        input logic [SQ_IDX_WIDTH-1:0] idx
    );
        begin
            sq_inc = (idx == SQ_IDX_WIDTH'(SQ_DEPTH - 1)) ?
                     {SQ_IDX_WIDTH{1'b0}} :
                     (idx + SQ_IDX_WIDTH'(1));
        end
    endfunction

    function automatic logic [2:0] uop_kind(
        input logic [`DECINFO_WIDTH-1:0] dec_info
    );
        logic [`DECINFO_GRP_WIDTH-1:0] grp;
        begin
            grp = dec_info[`DECINFO_GRP_BUS];
            unique case (grp)
                `DECINFO_GRP_ALU: uop_kind = UOP_KIND_ALU;
                `DECINFO_GRP_BJP: uop_kind = UOP_KIND_BRANCH;
                `DECINFO_GRP_MEM: begin
                    uop_kind = dec_info[`DECINFO_MEM_OP_STORE] ?
                               UOP_KIND_STORE : UOP_KIND_LOAD;
                end
                `DECINFO_GRP_MULDIV: begin
                    uop_kind = dec_info[`DECINFO_MULDIV_OP_MUL] ?
                               UOP_KIND_MUL : UOP_KIND_DIV;
                end
                `DECINFO_GRP_CSR,
                `DECINFO_GRP_SYS: uop_kind = UOP_KIND_CSR_SYS;
                default: uop_kind = UOP_KIND_OTHER;
            endcase
        end
    endfunction

    function automatic logic [1:0] pipe_mask_for_kind(
        input logic [2:0] kind
    );
        begin
            unique case (kind)
                UOP_KIND_ALU: pipe_mask_for_kind = PIPE_BOTH;
                UOP_KIND_BRANCH: pipe_mask_for_kind = PIPE_EX0;
                UOP_KIND_LOAD,
                UOP_KIND_STORE,
                UOP_KIND_MUL,
                UOP_KIND_DIV: pipe_mask_for_kind = PIPE_EX1;
                default: pipe_mask_for_kind = PIPE_EX0;
            endcase
        end
    endfunction

    function automatic logic [ROB_COUNT_WIDTH-1:0] rob_age_distance(
        input logic [ROB_IDX_WIDTH-1:0] idx,
        input logic [ROB_IDX_WIDTH-1:0] head
    );
        logic [ROB_COUNT_WIDTH-1:0] idx_ext;
        logic [ROB_COUNT_WIDTH-1:0] head_ext;
        begin
            idx_ext = ROB_COUNT_WIDTH'(idx);
            head_ext = ROB_COUNT_WIDTH'(head);
            rob_age_distance =
                (idx_ext >= head_ext) ? (idx_ext - head_ext) :
                (ROB_DEPTH_COUNT - head_ext + idx_ext);
        end
    endfunction

    logic [PHYS_IDX_WIDTH-1:0] rat_q [0:`REG_NUM-1];
    logic [PHYS_IDX_WIDTH-1:0] rrat_q [0:`REG_NUM-1];
    logic [PHYS_REGS-1:0] free_valid_q;
    logic [PHYS_REGS-1:0] prf_ready_q;
    logic [`REG_DATA_WIDTH-1:0] prf_data_q [0:PHYS_REGS-1];

    logic rob_valid_q [0:ROB_DEPTH-1];
    logic rob_ready_q [0:ROB_DEPTH-1];
    logic rob_rd_we_q [0:ROB_DEPTH-1];
    logic [`REG_ADDR_WIDTH-1:0] rob_rd_arch_q [0:ROB_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] rob_rd_phys_q [0:ROB_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] rob_old_rd_phys_q [0:ROB_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0] rob_pc_q [0:ROB_DEPTH-1];
    logic [`INST_DATA_WIDTH-1:0] rob_inst_q [0:ROB_DEPTH-1];
    logic [2:0] rob_kind_q [0:ROB_DEPTH-1];
    logic rob_is_store_q [0:ROB_DEPTH-1];
    logic rob_exception_q [0:ROB_DEPTH-1];
    logic [ROB_IDX_WIDTH-1:0] rob_head_q;
    logic [ROB_IDX_WIDTH-1:0] rob_tail_q;
    logic [ROB_COUNT_WIDTH-1:0] rob_count_q;

    logic iq_valid_q [0:IQ_DEPTH-1];
    logic [ROB_IDX_WIDTH-1:0] iq_rob_id_q [0:IQ_DEPTH-1];
    logic [2:0] iq_kind_q [0:IQ_DEPTH-1];
    logic [1:0] iq_pipe_mask_q [0:IQ_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] iq_src1_preg_q [0:IQ_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] iq_src2_preg_q [0:IQ_DEPTH-1];
    logic iq_src1_ready_q [0:IQ_DEPTH-1];
    logic iq_src2_ready_q [0:IQ_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0] iq_src1_data_q [0:IQ_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0] iq_src2_data_q [0:IQ_DEPTH-1];
    logic [`COMMIT_ID_WIDTH-1:0] iq_legacy_commit_id_q [0:IQ_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] iq_dst_preg_q [0:IQ_DEPTH-1];
    logic iq_dst_we_q [0:IQ_DEPTH-1];
    logic [`DECINFO_WIDTH-1:0] iq_dec_info_q [0:IQ_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0] iq_dec_imm_q [0:IQ_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0] iq_pc_q [0:IQ_DEPTH-1];
    logic [`INST_DATA_WIDTH-1:0] iq_inst_q [0:IQ_DEPTH-1];
    logic iq_pred_branch_q [0:IQ_DEPTH-1];
    logic iq_pred_jalr_q [0:IQ_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0] iq_pred_target_q [0:IQ_DEPTH-1];
    logic [IQ_COUNT_WIDTH-1:0] iq_count_q;

    logic lq_valid_q [0:LQ_DEPTH-1];
    logic [ROB_IDX_WIDTH-1:0] lq_rob_id_q [0:LQ_DEPTH-1];
    logic [LQ_IDX_WIDTH-1:0] lq_head_q;
    logic [LQ_IDX_WIDTH-1:0] lq_tail_q;
    logic [LQ_COUNT_WIDTH-1:0] lq_count_q;

    logic sq_valid_q [0:SQ_DEPTH-1];
    logic [ROB_IDX_WIDTH-1:0] sq_rob_id_q [0:SQ_DEPTH-1];
    logic sq_committed_q [0:SQ_DEPTH-1];
    logic [SQ_IDX_WIDTH-1:0] sq_head_q;
    logic [SQ_IDX_WIDTH-1:0] sq_tail_q;
    logic [SQ_COUNT_WIDTH-1:0] sq_count_q;

    logic br_ckpt_valid_q [0:BR_CKPT_DEPTH-1];
    logic [ROB_IDX_WIDTH-1:0] br_ckpt_rob_id_q [0:BR_CKPT_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] br_ckpt_rat_q [0:BR_CKPT_DEPTH-1][0:`REG_NUM-1];
    logic [PHYS_REGS-1:0] br_ckpt_free_valid_q [0:BR_CKPT_DEPTH-1];
    logic [PHYS_REGS-1:0] br_ckpt_prf_ready_q [0:BR_CKPT_DEPTH-1];
    logic [ROB_IDX_WIDTH-1:0] br_ckpt_rob_tail_q [0:BR_CKPT_DEPTH-1];
    logic [ROB_COUNT_WIDTH-1:0] br_ckpt_rob_count_q [0:BR_CKPT_DEPTH-1];
    logic [IQ_DEPTH-1:0] br_ckpt_iq_valid_q [0:BR_CKPT_DEPTH-1];
    logic [IQ_COUNT_WIDTH-1:0] br_ckpt_iq_count_q [0:BR_CKPT_DEPTH-1];
    logic [LQ_DEPTH-1:0] br_ckpt_lq_valid_q [0:BR_CKPT_DEPTH-1];
    logic [LQ_IDX_WIDTH-1:0] br_ckpt_lq_tail_q [0:BR_CKPT_DEPTH-1];
    logic [LQ_COUNT_WIDTH-1:0] br_ckpt_lq_count_q [0:BR_CKPT_DEPTH-1];
    logic [SQ_DEPTH-1:0] br_ckpt_sq_valid_q [0:BR_CKPT_DEPTH-1];
    logic [SQ_DEPTH-1:0] br_ckpt_sq_committed_q [0:BR_CKPT_DEPTH-1];
    logic [SQ_IDX_WIDTH-1:0] br_ckpt_sq_tail_q [0:BR_CKPT_DEPTH-1];
    logic [SQ_COUNT_WIDTH-1:0] br_ckpt_sq_count_q [0:BR_CKPT_DEPTH-1];
    logic [BR_CKPT_COUNT_WIDTH-1:0] br_ckpt_count_q;

    wire [`DECINFO_GRP_WIDTH-1:0] uop0_grp =
        uop0_dec_info_bus_i[`DECINFO_GRP_BUS];
    wire [`DECINFO_GRP_WIDTH-1:0] uop1_grp =
        uop1_dec_info_bus_i[`DECINFO_GRP_BUS];
    wire uop0_live = uop0_valid_i &&
                     ((uop0_grp != `DECINFO_GRP_NONE) || uop0_illegal_i);
    wire uop1_live = uop1_valid_i &&
                     ((uop1_grp != `DECINFO_GRP_NONE) || uop1_illegal_i);
    wire [2:0] uop0_kind = uop_kind(uop0_dec_info_bus_i);
    wire [2:0] uop1_kind = uop_kind(uop1_dec_info_bus_i);
    wire uop0_is_alu = uop0_kind == UOP_KIND_ALU;
    wire uop1_is_alu = uop1_kind == UOP_KIND_ALU;
    wire uop0_is_mem = (uop0_kind == UOP_KIND_LOAD) ||
                       (uop0_kind == UOP_KIND_STORE);
    wire uop1_is_mem = (uop1_kind == UOP_KIND_LOAD) ||
                       (uop1_kind == UOP_KIND_STORE);
    wire uop0_is_store = uop0_kind == UOP_KIND_STORE;
    wire uop1_is_store = uop1_kind == UOP_KIND_STORE;
    wire uop0_is_load = uop0_kind == UOP_KIND_LOAD;
    wire uop1_is_load = uop1_kind == UOP_KIND_LOAD;
    wire uop0_is_branch = uop0_kind == UOP_KIND_BRANCH;
    wire uop1_is_branch = uop1_kind == UOP_KIND_BRANCH;
    wire uop0_is_mul = uop0_kind == UOP_KIND_MUL;
    wire uop1_is_mul = uop1_kind == UOP_KIND_MUL;
    wire uop0_is_csr_sys = uop0_kind == UOP_KIND_CSR_SYS;
    wire uop1_is_csr_sys = uop1_kind == UOP_KIND_CSR_SYS;

    wire uop0_rd_real = uop0_rd_we_i && (uop0_rd_i != `ZeroReg);
    wire uop1_rd_real = uop1_rd_we_i && (uop1_rd_i != `ZeroReg);
    wire uop1_raw_on_uop0 =
        uop0_rd_real &&
        ((uop1_rs1_re_i && (uop1_rs1_i == uop0_rd_i)) ||
         (uop1_rs2_re_i && (uop1_rs2_i == uop0_rd_i)));
    wire uop1_waw_on_uop0 =
        uop0_rd_real && uop1_rd_real && (uop1_rd_i == uop0_rd_i);
    wire pair_has_alu = uop0_is_alu || uop1_is_alu;
    wire pair_supported =
        pair_has_alu &&
        !(uop0_is_mem && uop1_is_mem) &&
        !(uop0_is_branch && uop1_is_branch) &&
        !(uop0_is_mul && uop1_is_mem) &&
        !(uop1_is_mul && uop0_is_mem) &&
        !uop0_is_csr_sys && !uop1_is_csr_sys &&
        !uop0_illegal_i && !uop1_illegal_i;
    wire uop0_control_blocks_pair =
        uop0_is_branch || uop0_is_csr_sys || uop0_illegal_i;
    // Rename can enqueue same-cycle RAW pairs by tagging uop1 with uop0's
    // freshly allocated physical register; wakeup/select will delay issue.
    wire pair_safe =
        uop0_live && uop1_live && pair_supported &&
        !uop0_control_blocks_pair &&
        !uop1_waw_on_uop0;

    logic [PHYS_IDX_WIDTH-1:0] free0_preg;
    logic [PHYS_IDX_WIDTH-1:0] free1_preg;
    logic free0_found;
    logic free1_found;
    integer free_i;

    always_comb begin
        free0_preg = ZERO_PHYS;
        free1_preg = ZERO_PHYS;
        free0_found = 1'b0;
        free1_found = 1'b0;

        for (free_i = 1; free_i < PHYS_REGS; free_i = free_i + 1) begin
            if (!free0_found && free_valid_q[free_i]) begin
                free0_preg = free_i[PHYS_IDX_WIDTH-1:0];
                free0_found = 1'b1;
            end else if (free0_found && !free1_found && free_valid_q[free_i]) begin
                free1_preg = free_i[PHYS_IDX_WIDTH-1:0];
                free1_found = 1'b1;
            end
        end
    end

    logic [IQ_IDX_WIDTH-1:0] iq_free0_idx;
    logic [IQ_IDX_WIDTH-1:0] iq_free1_idx;
    logic iq_free0_found;
    logic iq_free1_found;
    integer iq_free_i;

    always_comb begin
        iq_free0_idx = {IQ_IDX_WIDTH{1'b0}};
        iq_free1_idx = {IQ_IDX_WIDTH{1'b0}};
        iq_free0_found = 1'b0;
        iq_free1_found = 1'b0;

        for (iq_free_i = 0; iq_free_i < IQ_DEPTH; iq_free_i = iq_free_i + 1) begin
            if (!iq_free0_found && !iq_valid_q[iq_free_i]) begin
                iq_free0_idx = iq_free_i[IQ_IDX_WIDTH-1:0];
                iq_free0_found = 1'b1;
            end else if (iq_free0_found && !iq_free1_found &&
                         !iq_valid_q[iq_free_i]) begin
                iq_free1_idx = iq_free_i[IQ_IDX_WIDTH-1:0];
                iq_free1_found = 1'b1;
            end
        end
    end

    logic [BR_CKPT_IDX_WIDTH-1:0] br_ckpt_free_idx;
    logic br_ckpt_free_found;
    integer br_free_i;

    always_comb begin
        br_ckpt_free_idx = {BR_CKPT_IDX_WIDTH{1'b0}};
        br_ckpt_free_found = 1'b0;

        for (br_free_i = 0; br_free_i < BR_CKPT_DEPTH; br_free_i = br_free_i + 1) begin
            if (!br_ckpt_free_found && !br_ckpt_valid_q[br_free_i]) begin
                br_ckpt_free_idx = br_free_i[BR_CKPT_IDX_WIDTH-1:0];
                br_ckpt_free_found = 1'b1;
            end
        end
    end

    logic [BR_CKPT_IDX_WIDTH-1:0] br_recover_idx;
    logic br_recover_hit;
    integer br_recover_i;

    always_comb begin
        br_recover_idx = {BR_CKPT_IDX_WIDTH{1'b0}};
        br_recover_hit = 1'b0;

        for (br_recover_i = 0; br_recover_i < BR_CKPT_DEPTH;
             br_recover_i = br_recover_i + 1) begin
            if (!br_recover_hit &&
                br_ckpt_valid_q[br_recover_i] &&
                (br_ckpt_rob_id_q[br_recover_i] == branch_recover_rob_id_i)) begin
                br_recover_idx = br_recover_i[BR_CKPT_IDX_WIDTH-1:0];
                br_recover_hit = 1'b1;
            end
        end
    end

    wire branch_recover_fire = branch_recover_valid_i && br_recover_hit;
    logic [BR_CKPT_COUNT_WIDTH-1:0] br_ckpt_recover_keep_count;
    integer br_keep_i;

    always_comb begin
        br_ckpt_recover_keep_count = {BR_CKPT_COUNT_WIDTH{1'b0}};

        for (br_keep_i = 0; br_keep_i < BR_CKPT_DEPTH; br_keep_i = br_keep_i + 1) begin
            if (br_ckpt_valid_q[br_keep_i] &&
                (rob_age_distance(br_ckpt_rob_id_q[br_keep_i], rob_head_q) <
                 rob_age_distance(branch_recover_rob_id_i, rob_head_q))) begin
                br_ckpt_recover_keep_count =
                    br_ckpt_recover_keep_count + BR_CKPT_COUNT_WIDTH'(1);
            end
        end
    end

    wire uop0_needs_phys = uop0_live && uop0_rd_real;
    wire uop1_needs_phys = uop1_live && uop1_rd_real;
    wire [PHYS_IDX_WIDTH-1:0] uop0_new_phys =
        uop0_needs_phys ? free0_preg : ZERO_PHYS;
    wire [PHYS_IDX_WIDTH-1:0] uop1_new_phys =
        !uop1_needs_phys ? ZERO_PHYS :
        uop0_needs_phys ? free1_preg :
        free0_preg;
    wire uop0_phys_ok = !uop0_needs_phys || free0_found;
    wire uop1_phys_ok =
        !uop1_needs_phys ||
        (uop0_needs_phys ? free1_found : free0_found);

    wire [ROB_COUNT_WIDTH-1:0] rob_free_count =
        ROB_DEPTH_COUNT - rob_count_q;
    wire [IQ_COUNT_WIDTH-1:0] iq_free_count =
        IQ_DEPTH_COUNT - iq_count_q;
    wire [LQ_COUNT_WIDTH-1:0] lq_free_count =
        LQ_DEPTH_COUNT - lq_count_q;
    wire [SQ_COUNT_WIDTH-1:0] sq_free_count =
        SQ_DEPTH_COUNT - sq_count_q;

    wire uop0_lq_need = uop0_live && uop0_is_load;
    wire uop1_lq_need = uop1_live && uop1_is_load;
    wire uop0_sq_need = uop0_live && uop0_is_store;
    wire uop1_sq_need = uop1_live && uop1_is_store;
    wire uop0_ckpt_need = uop0_live && uop0_is_branch;
    wire uop1_ckpt_need = uop1_live && uop1_is_branch;
    wire [1:0] lq_need_pair = {1'b0, uop0_lq_need} + {1'b0, uop1_lq_need};
    wire [1:0] sq_need_pair = {1'b0, uop0_sq_need} + {1'b0, uop1_sq_need};

    wire resource0_ok =
        (rob_free_count >= ROB_COUNT_WIDTH'(1)) &&
        (iq_free_count >= IQ_COUNT_WIDTH'(1)) &&
        (!uop0_lq_need || (lq_free_count >= LQ_COUNT_WIDTH'(1))) &&
        (!uop0_sq_need || (sq_free_count >= SQ_COUNT_WIDTH'(1))) &&
        (!uop0_ckpt_need || br_ckpt_free_found) &&
        uop0_phys_ok && iq_free0_found;
    wire resource_pair_ok =
        (rob_free_count >= ROB_COUNT_WIDTH'(2)) &&
        (iq_free_count >= IQ_COUNT_WIDTH'(2)) &&
        (lq_free_count >= LQ_COUNT_WIDTH'(lq_need_pair)) &&
        (sq_free_count >= SQ_COUNT_WIDTH'(sq_need_pair)) &&
        (!(uop0_ckpt_need || uop1_ckpt_need) || br_ckpt_free_found) &&
        uop0_phys_ok && uop1_phys_ok &&
        iq_free0_found && iq_free1_found;

    wire enq0_fire = uop0_live && resource0_ok;
    wire enq1_fire = enq0_fire && pair_safe && resource_pair_ok;

    wire [ROB_IDX_WIDTH-1:0] rob_tail_plus1 = rob_inc(rob_tail_q);
    wire [ROB_IDX_WIDTH-1:0] rob_head_plus1 = rob_inc(rob_head_q);
    wire [ROB_IDX_WIDTH-1:0] rob_tail_after_enq =
        enq1_fire ? rob_inc(rob_tail_plus1) :
        enq0_fire ? rob_tail_plus1 :
        rob_tail_q;
    wire [LQ_IDX_WIDTH-1:0] lq_tail_plus1 = lq_inc(lq_tail_q);
    wire [LQ_IDX_WIDTH-1:0] lq_tail_plus2 = lq_inc(lq_tail_plus1);
    wire [SQ_IDX_WIDTH-1:0] sq_tail_plus1 = sq_inc(sq_tail_q);
    wire [SQ_IDX_WIDTH-1:0] sq_tail_plus2 = sq_inc(sq_tail_plus1);

    wire [PHYS_IDX_WIDTH-1:0] uop0_src1_phys =
        (uop0_rs1_i == `ZeroReg) ? ZERO_PHYS : rat_q[uop0_rs1_i];
    wire [PHYS_IDX_WIDTH-1:0] uop0_src2_phys =
        (uop0_rs2_i == `ZeroReg) ? ZERO_PHYS : rat_q[uop0_rs2_i];
    wire uop1_rs1_from_uop0 =
        enq0_fire && uop0_needs_phys && uop1_rs1_re_i &&
        (uop1_rs1_i == uop0_rd_i);
    wire uop1_rs2_from_uop0 =
        enq0_fire && uop0_needs_phys && uop1_rs2_re_i &&
        (uop1_rs2_i == uop0_rd_i);
    wire [PHYS_IDX_WIDTH-1:0] uop1_src1_phys =
        (uop1_rs1_i == `ZeroReg) ? ZERO_PHYS :
        uop1_rs1_from_uop0 ? uop0_new_phys :
        rat_q[uop1_rs1_i];
    wire [PHYS_IDX_WIDTH-1:0] uop1_src2_phys =
        (uop1_rs2_i == `ZeroReg) ? ZERO_PHYS :
        uop1_rs2_from_uop0 ? uop0_new_phys :
        rat_q[uop1_rs2_i];
    wire uop0_src1_wakeup0 =
        complete0_valid_i && complete0_rd_we_i &&
        (complete0_rd_phys_i == uop0_src1_phys);
    wire uop0_src1_wakeup1 =
        complete1_valid_i && complete1_rd_we_i &&
        (complete1_rd_phys_i == uop0_src1_phys);
    wire uop0_src2_wakeup0 =
        complete0_valid_i && complete0_rd_we_i &&
        (complete0_rd_phys_i == uop0_src2_phys);
    wire uop0_src2_wakeup1 =
        complete1_valid_i && complete1_rd_we_i &&
        (complete1_rd_phys_i == uop0_src2_phys);
    wire uop1_src1_wakeup0 =
        complete0_valid_i && complete0_rd_we_i &&
        (complete0_rd_phys_i == uop1_src1_phys);
    wire uop1_src1_wakeup1 =
        complete1_valid_i && complete1_rd_we_i &&
        (complete1_rd_phys_i == uop1_src1_phys);
    wire uop1_src2_wakeup0 =
        complete0_valid_i && complete0_rd_we_i &&
        (complete0_rd_phys_i == uop1_src2_phys);
    wire uop1_src2_wakeup1 =
        complete1_valid_i && complete1_rd_we_i &&
        (complete1_rd_phys_i == uop1_src2_phys);
    wire uop0_src1_wakeup = uop0_src1_wakeup0 || uop0_src1_wakeup1;
    wire uop0_src2_wakeup = uop0_src2_wakeup0 || uop0_src2_wakeup1;
    wire uop1_src1_wakeup = uop1_src1_wakeup0 || uop1_src1_wakeup1;
    wire uop1_src2_wakeup = uop1_src2_wakeup0 || uop1_src2_wakeup1;
    wire uop0_src1_ready =
        !uop0_rs1_re_i || (uop0_rs1_i == `ZeroReg) ||
        prf_ready_q[uop0_src1_phys] || uop0_src1_wakeup;
    wire uop0_src2_ready =
        !uop0_rs2_re_i || (uop0_rs2_i == `ZeroReg) ||
        prf_ready_q[uop0_src2_phys] || uop0_src2_wakeup;
    wire uop1_src1_ready =
        !uop1_rs1_re_i || (uop1_rs1_i == `ZeroReg) ||
        (!uop1_rs1_from_uop0 &&
         (prf_ready_q[uop1_src1_phys] || uop1_src1_wakeup));
    wire uop1_src2_ready =
        !uop1_rs2_re_i || (uop1_rs2_i == `ZeroReg) ||
        (!uop1_rs2_from_uop0 &&
         (prf_ready_q[uop1_src2_phys] || uop1_src2_wakeup));

    wire [`REG_DATA_WIDTH-1:0] uop0_src1_data =
        (!uop0_rs1_re_i || (uop0_rs1_i == `ZeroReg)) ? `REG_DATA_WIDTH'b0 :
        uop0_src1_wakeup0 ? complete0_data_i :
        uop0_src1_wakeup1 ? complete1_data_i :
        (uop0_src1_phys < PHYS_IDX_WIDTH'(`REG_NUM)) ?
        uop0_rs1_data_i : prf_data_q[uop0_src1_phys];
    wire [`REG_DATA_WIDTH-1:0] uop0_src2_data =
        (!uop0_rs2_re_i || (uop0_rs2_i == `ZeroReg)) ? `REG_DATA_WIDTH'b0 :
        uop0_src2_wakeup0 ? complete0_data_i :
        uop0_src2_wakeup1 ? complete1_data_i :
        (uop0_src2_phys < PHYS_IDX_WIDTH'(`REG_NUM)) ?
        uop0_rs2_data_i : prf_data_q[uop0_src2_phys];
    wire [`REG_DATA_WIDTH-1:0] uop1_src1_data =
        (!uop1_rs1_re_i || (uop1_rs1_i == `ZeroReg)) ? `REG_DATA_WIDTH'b0 :
        uop1_src1_wakeup0 ? complete0_data_i :
        uop1_src1_wakeup1 ? complete1_data_i :
        (uop1_src1_phys < PHYS_IDX_WIDTH'(`REG_NUM)) ?
        uop1_rs1_data_i : prf_data_q[uop1_src1_phys];
    wire [`REG_DATA_WIDTH-1:0] uop1_src2_data =
        (!uop1_rs2_re_i || (uop1_rs2_i == `ZeroReg)) ? `REG_DATA_WIDTH'b0 :
        uop1_src2_wakeup0 ? complete0_data_i :
        uop1_src2_wakeup1 ? complete1_data_i :
        (uop1_src2_phys < PHYS_IDX_WIDTH'(`REG_NUM)) ?
        uop1_rs2_data_i : prf_data_q[uop1_src2_phys];

    wire commit0_pre =
        (rob_count_q != {ROB_COUNT_WIDTH{1'b0}}) &&
        rob_valid_q[rob_head_q] && rob_ready_q[rob_head_q] &&
        !rob_exception_q[rob_head_q];
    wire commit1_pre =
        commit0_pre &&
        (rob_count_q > ROB_COUNT_WIDTH'(1)) &&
        rob_valid_q[rob_head_plus1] && rob_ready_q[rob_head_plus1] &&
        !rob_exception_q[rob_head_plus1];

    wire commit0_load_pre =
        commit0_pre && (rob_kind_q[rob_head_q] == UOP_KIND_LOAD);
    wire commit1_load_pre =
        commit1_pre && (rob_kind_q[rob_head_plus1] == UOP_KIND_LOAD);
    wire commit0_store_pre =
        commit0_pre && rob_is_store_q[rob_head_q];
    wire commit1_store_pre =
        commit1_pre && rob_is_store_q[rob_head_plus1];
    wire commit0_branch_pre =
        commit0_pre && (rob_kind_q[rob_head_q] == UOP_KIND_BRANCH);
    wire commit1_branch_pre =
        commit1_pre && (rob_kind_q[rob_head_plus1] == UOP_KIND_BRANCH);
    wire [1:0] br_ckpt_commit_clear_count =
        {1'b0, commit0_branch_pre} + {1'b0, commit1_branch_pre};

    wire [1:0] enq_count = {1'b0, enq0_fire} + {1'b0, enq1_fire};
    wire [1:0] commit_count = {1'b0, commit0_pre} + {1'b0, commit1_pre};
    wire enq_branch_ckpt_fire =
        (enq0_fire && uop0_is_branch) ||
        (enq1_fire && uop1_is_branch);
    wire enq_branch_is_uop1 = enq1_fire && uop1_is_branch;
    wire [ROB_IDX_WIDTH-1:0] enq_branch_rob_id =
        enq_branch_is_uop1 ? rob_tail_plus1 : rob_tail_q;
    wire [ROB_IDX_WIDTH-1:0] enq_branch_rob_tail =
        enq_branch_is_uop1 ? rob_inc(rob_tail_plus1) : rob_tail_plus1;
    wire [1:0] enq_branch_count =
        enq_branch_is_uop1 ? 2'd2 : 2'd1;
    wire [ROB_COUNT_WIDTH-1:0] enq_branch_rob_count =
        rob_count_q + ROB_COUNT_WIDTH'(enq_branch_count) -
        ROB_COUNT_WIDTH'(commit_count);
    wire [1:0] lq_pop_count = {1'b0, commit0_load_pre} +
                              {1'b0, commit1_load_pre};
    wire [1:0] sq_pop_count = {1'b0, commit0_store_pre} +
                              {1'b0, commit1_store_pre};
    wire lq_enq0_fire = uop0_lq_need && enq0_fire;
    wire lq_enq1_fire = uop1_lq_need && enq1_fire;
    wire sq_enq0_fire = uop0_sq_need && enq0_fire;
    wire sq_enq1_fire = uop1_sq_need && enq1_fire;

    logic [IQ_DEPTH-1:0] iq_older_valid_vec;
    logic [IQ_DEPTH-1:0] iq_older_barrier_vec;
    integer iq_age_i;
    integer iq_age_j;

    always_comb begin
        iq_older_valid_vec = {IQ_DEPTH{1'b0}};
        iq_older_barrier_vec = {IQ_DEPTH{1'b0}};

        for (iq_age_i = 0; iq_age_i < IQ_DEPTH; iq_age_i = iq_age_i + 1) begin
            for (iq_age_j = 0; iq_age_j < IQ_DEPTH; iq_age_j = iq_age_j + 1) begin
                if (iq_valid_q[iq_age_i] && iq_valid_q[iq_age_j] &&
                    (rob_age_distance(iq_rob_id_q[iq_age_j], rob_head_q) <
                     rob_age_distance(iq_rob_id_q[iq_age_i], rob_head_q))) begin
                    iq_older_valid_vec[iq_age_i] = 1'b1;
                    iq_older_barrier_vec[iq_age_i] =
                        iq_older_barrier_vec[iq_age_i] ||
                        (iq_kind_q[iq_age_j] == UOP_KIND_BRANCH) ||
                        (iq_kind_q[iq_age_j] == UOP_KIND_CSR_SYS);
                end
            end
        end
    end

    logic [IQ_DEPTH-1:0] iq_ready_vec;
    genvar iq_ready_i;
    generate
        for (iq_ready_i = 0; iq_ready_i < IQ_DEPTH; iq_ready_i = iq_ready_i + 1) begin : iq_ready_gen
            assign iq_ready_vec[iq_ready_i] =
                iq_valid_q[iq_ready_i] &&
                iq_src1_ready_q[iq_ready_i] &&
                iq_src2_ready_q[iq_ready_i] &&
                (iq_pipe_mask_q[iq_ready_i] != 2'b00) &&
                !iq_older_barrier_vec[iq_ready_i] &&
                (((iq_kind_q[iq_ready_i] != UOP_KIND_BRANCH) &&
                  (iq_kind_q[iq_ready_i] != UOP_KIND_CSR_SYS)) ||
                 !iq_older_valid_vec[iq_ready_i]);
        end
    endgenerate

    logic issue0_found;
    logic [IQ_IDX_WIDTH-1:0] issue0_idx;
    logic [ROB_COUNT_WIDTH-1:0] issue0_age;
    logic [ROB_COUNT_WIDTH-1:0] issue0_candidate_age;
    integer issue0_i;

    always_comb begin
        issue0_found = 1'b0;
        issue0_idx = {IQ_IDX_WIDTH{1'b0}};
        issue0_age = {ROB_COUNT_WIDTH{1'b1}};

        for (issue0_i = 0; issue0_i < IQ_DEPTH; issue0_i = issue0_i + 1) begin
            issue0_candidate_age =
                rob_age_distance(iq_rob_id_q[issue0_i], rob_head_q);

            if (iq_ready_vec[issue0_i] &&
                (!issue0_found || (issue0_candidate_age < issue0_age))) begin
                issue0_found = 1'b1;
                issue0_idx = issue0_i[IQ_IDX_WIDTH-1:0];
                issue0_age = issue0_candidate_age;
            end
        end
    end

    wire issue0_use_ex1 =
        issue0_found &&
        (((iq_kind_q[issue0_idx] == UOP_KIND_LOAD) ||
          (iq_kind_q[issue0_idx] == UOP_KIND_STORE) ||
          (iq_kind_q[issue0_idx] == UOP_KIND_MUL) ||
          (iq_kind_q[issue0_idx] == UOP_KIND_DIV) ||
          !iq_pipe_mask_q[issue0_idx][0]) &&
         iq_pipe_mask_q[issue0_idx][1]);

    logic issue1_found;
    logic [IQ_IDX_WIDTH-1:0] issue1_idx;
    logic [ROB_COUNT_WIDTH-1:0] issue1_age;
    logic [ROB_COUNT_WIDTH-1:0] issue1_candidate_age;
    logic issue1_use_ex1;
    logic issue1_candidate_use_ex1;
    logic issue1_resource_ok;
    integer issue1_i;

    always_comb begin
        issue1_found = 1'b0;
        issue1_idx = {IQ_IDX_WIDTH{1'b0}};
        issue1_age = {ROB_COUNT_WIDTH{1'b1}};
        issue1_use_ex1 = 1'b0;

        for (issue1_i = 0; issue1_i < IQ_DEPTH; issue1_i = issue1_i + 1) begin
            issue1_candidate_use_ex1 = 1'b0;
            issue1_resource_ok = 1'b0;
            issue1_candidate_age =
                rob_age_distance(iq_rob_id_q[issue1_i], rob_head_q);

            if (iq_ready_vec[issue1_i] &&
                (!issue0_found ||
                 (issue1_i[IQ_IDX_WIDTH-1:0] != issue0_idx))) begin
                if (issue0_use_ex1) begin
                    issue1_resource_ok = iq_pipe_mask_q[issue1_i][0];
                    issue1_candidate_use_ex1 = 1'b0;
                end else begin
                    issue1_resource_ok = iq_pipe_mask_q[issue1_i][1];
                    issue1_candidate_use_ex1 = 1'b1;
                end
            end

            if (iq_ready_vec[issue1_i] &&
                issue1_resource_ok &&
                (!issue0_found ||
                 (issue1_i[IQ_IDX_WIDTH-1:0] != issue0_idx)) &&
                (!issue1_found || (issue1_candidate_age < issue1_age))) begin
                issue1_found = 1'b1;
                issue1_idx = issue1_i[IQ_IDX_WIDTH-1:0];
                issue1_age = issue1_candidate_age;
                issue1_use_ex1 = issue1_candidate_use_ex1;
            end
        end
    end

    wire issue0_fire = issue0_valid_o && issue0_ready_i;
    wire issue1_fire = issue1_valid_o && issue1_ready_i;
    wire [1:0] issue_count = {1'b0, issue0_fire} + {1'b0, issue1_fire};
    wire [IQ_COUNT_WIDTH-1:0] enq_branch_iq_count =
        iq_count_q + IQ_COUNT_WIDTH'(enq_branch_count) -
        IQ_COUNT_WIDTH'(issue_count);
    wire [LQ_COUNT_WIDTH-1:0] enq_branch_lq_count =
        lq_count_q +
        LQ_COUNT_WIDTH'({1'b0, (uop0_lq_need && enq0_fire)} +
                        {1'b0, (enq_branch_is_uop1 &&
                                 uop1_lq_need && enq1_fire)}) -
        LQ_COUNT_WIDTH'(lq_pop_count);
    wire [SQ_COUNT_WIDTH-1:0] enq_branch_sq_count =
        sq_count_q +
        SQ_COUNT_WIDTH'({1'b0, (uop0_sq_need && enq0_fire)} +
                        {1'b0, (enq_branch_is_uop1 &&
                                 uop1_sq_need && enq1_fire)}) -
        SQ_COUNT_WIDTH'(sq_pop_count);

    integer reset_i;
    integer state_i;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rob_head_q <= {ROB_IDX_WIDTH{1'b0}};
            rob_tail_q <= {ROB_IDX_WIDTH{1'b0}};
            rob_count_q <= {ROB_COUNT_WIDTH{1'b0}};
            iq_count_q <= {IQ_COUNT_WIDTH{1'b0}};
            lq_head_q <= {LQ_IDX_WIDTH{1'b0}};
            lq_tail_q <= {LQ_IDX_WIDTH{1'b0}};
            lq_count_q <= {LQ_COUNT_WIDTH{1'b0}};
            sq_head_q <= {SQ_IDX_WIDTH{1'b0}};
            sq_tail_q <= {SQ_IDX_WIDTH{1'b0}};
            sq_count_q <= {SQ_COUNT_WIDTH{1'b0}};
            br_ckpt_count_q <= {BR_CKPT_COUNT_WIDTH{1'b0}};

            for (reset_i = 0; reset_i < `REG_NUM; reset_i = reset_i + 1) begin
                rat_q[reset_i] <= reset_i[PHYS_IDX_WIDTH-1:0];
                rrat_q[reset_i] <= reset_i[PHYS_IDX_WIDTH-1:0];
            end
            for (reset_i = 0; reset_i < PHYS_REGS; reset_i = reset_i + 1) begin
                free_valid_q[reset_i] <= (reset_i >= `REG_NUM);
                prf_ready_q[reset_i] <= 1'b1;
                prf_data_q[reset_i] <= `REG_DATA_WIDTH'b0;
            end
            for (reset_i = 0; reset_i < ROB_DEPTH; reset_i = reset_i + 1) begin
                rob_valid_q[reset_i] <= 1'b0;
                rob_ready_q[reset_i] <= 1'b0;
                rob_exception_q[reset_i] <= 1'b0;
            end
            for (reset_i = 0; reset_i < IQ_DEPTH; reset_i = reset_i + 1) begin
                iq_valid_q[reset_i] <= 1'b0;
            end
            for (reset_i = 0; reset_i < LQ_DEPTH; reset_i = reset_i + 1) begin
                lq_valid_q[reset_i] <= 1'b0;
            end
            for (reset_i = 0; reset_i < SQ_DEPTH; reset_i = reset_i + 1) begin
                sq_valid_q[reset_i] <= 1'b0;
                sq_committed_q[reset_i] <= 1'b0;
            end
            for (reset_i = 0; reset_i < BR_CKPT_DEPTH; reset_i = reset_i + 1) begin
                br_ckpt_valid_q[reset_i] <= 1'b0;
            end
        end else if (flush_i) begin
            rob_head_q <= {ROB_IDX_WIDTH{1'b0}};
            rob_tail_q <= {ROB_IDX_WIDTH{1'b0}};
            rob_count_q <= {ROB_COUNT_WIDTH{1'b0}};
            iq_count_q <= {IQ_COUNT_WIDTH{1'b0}};
            lq_head_q <= {LQ_IDX_WIDTH{1'b0}};
            lq_tail_q <= {LQ_IDX_WIDTH{1'b0}};
            lq_count_q <= {LQ_COUNT_WIDTH{1'b0}};
            sq_head_q <= {SQ_IDX_WIDTH{1'b0}};
            sq_tail_q <= {SQ_IDX_WIDTH{1'b0}};
            sq_count_q <= {SQ_COUNT_WIDTH{1'b0}};
            br_ckpt_count_q <= {BR_CKPT_COUNT_WIDTH{1'b0}};

            for (state_i = 0; state_i < `REG_NUM; state_i = state_i + 1) begin
                rat_q[state_i] <= rrat_q[state_i];
            end
            for (state_i = 0; state_i < PHYS_REGS; state_i = state_i + 1) begin
                free_valid_q[state_i] <= 1'b1;
                prf_ready_q[state_i] <= 1'b1;
            end
            for (state_i = 0; state_i < `REG_NUM; state_i = state_i + 1) begin
                free_valid_q[rrat_q[state_i]] <= 1'b0;
            end
            free_valid_q[ZERO_PHYS] <= 1'b0;

            for (state_i = 0; state_i < ROB_DEPTH; state_i = state_i + 1) begin
                rob_valid_q[state_i] <= 1'b0;
                rob_ready_q[state_i] <= 1'b0;
                rob_exception_q[state_i] <= 1'b0;
            end
            for (state_i = 0; state_i < IQ_DEPTH; state_i = state_i + 1) begin
                iq_valid_q[state_i] <= 1'b0;
            end
            for (state_i = 0; state_i < LQ_DEPTH; state_i = state_i + 1) begin
                lq_valid_q[state_i] <= 1'b0;
            end
            for (state_i = 0; state_i < SQ_DEPTH; state_i = state_i + 1) begin
                sq_valid_q[state_i] <= 1'b0;
                sq_committed_q[state_i] <= 1'b0;
            end
            for (state_i = 0; state_i < BR_CKPT_DEPTH; state_i = state_i + 1) begin
                br_ckpt_valid_q[state_i] <= 1'b0;
            end
        end else if (branch_recover_fire) begin
            for (state_i = 0; state_i < `REG_NUM; state_i = state_i + 1) begin
                rat_q[state_i] <= br_ckpt_rat_q[br_recover_idx][state_i];
            end
            free_valid_q <= br_ckpt_free_valid_q[br_recover_idx];
            prf_ready_q <= br_ckpt_prf_ready_q[br_recover_idx];

            rob_tail_q <= br_ckpt_rob_tail_q[br_recover_idx];
            rob_count_q <= br_ckpt_rob_count_q[br_recover_idx];
            for (state_i = 0; state_i < ROB_DEPTH; state_i = state_i + 1) begin
                if (rob_valid_q[state_i] &&
                    (rob_age_distance(ROB_IDX_WIDTH'(state_i), rob_head_q) >
                     rob_age_distance(branch_recover_rob_id_i, rob_head_q))) begin
                    rob_valid_q[state_i] <= 1'b0;
                    rob_ready_q[state_i] <= 1'b0;
                    rob_exception_q[state_i] <= 1'b0;
                end
            end

            iq_count_q <= br_ckpt_iq_count_q[br_recover_idx];
            for (state_i = 0; state_i < IQ_DEPTH; state_i = state_i + 1) begin
                iq_valid_q[state_i] <= br_ckpt_iq_valid_q[br_recover_idx][state_i];
            end

            lq_tail_q <= br_ckpt_lq_tail_q[br_recover_idx];
            lq_count_q <= br_ckpt_lq_count_q[br_recover_idx];
            for (state_i = 0; state_i < LQ_DEPTH; state_i = state_i + 1) begin
                lq_valid_q[state_i] <= br_ckpt_lq_valid_q[br_recover_idx][state_i];
            end

            sq_tail_q <= br_ckpt_sq_tail_q[br_recover_idx];
            sq_count_q <= br_ckpt_sq_count_q[br_recover_idx];
            for (state_i = 0; state_i < SQ_DEPTH; state_i = state_i + 1) begin
                sq_valid_q[state_i] <= br_ckpt_sq_valid_q[br_recover_idx][state_i];
                sq_committed_q[state_i] <=
                    br_ckpt_sq_committed_q[br_recover_idx][state_i];
            end

            for (state_i = 0; state_i < BR_CKPT_DEPTH; state_i = state_i + 1) begin
                if (br_ckpt_valid_q[state_i] &&
                    ((br_ckpt_rob_id_q[state_i] == branch_recover_rob_id_i) ||
                     (rob_age_distance(br_ckpt_rob_id_q[state_i], rob_head_q) >
                      rob_age_distance(branch_recover_rob_id_i, rob_head_q)))) begin
                    br_ckpt_valid_q[state_i] <= 1'b0;
                end
            end
            br_ckpt_count_q <= br_ckpt_recover_keep_count;
        end else begin
            if (commit0_pre) begin
                rob_valid_q[rob_head_q] <= 1'b0;
                rob_ready_q[rob_head_q] <= 1'b0;
                if (rob_rd_we_q[rob_head_q] &&
                    (rob_rd_arch_q[rob_head_q] != `ZeroReg)) begin
                    rrat_q[rob_rd_arch_q[rob_head_q]] <=
                        rob_rd_phys_q[rob_head_q];
                    free_valid_q[rob_old_rd_phys_q[rob_head_q]] <= 1'b1;
                end
            end
            if (commit1_pre) begin
                rob_valid_q[rob_head_plus1] <= 1'b0;
                rob_ready_q[rob_head_plus1] <= 1'b0;
                if (rob_rd_we_q[rob_head_plus1] &&
                    (rob_rd_arch_q[rob_head_plus1] != `ZeroReg)) begin
                    rrat_q[rob_rd_arch_q[rob_head_plus1]] <=
                        rob_rd_phys_q[rob_head_plus1];
                    free_valid_q[rob_old_rd_phys_q[rob_head_plus1]] <= 1'b1;
                end
            end

            if (complete0_valid_i) begin
                rob_ready_q[complete0_rob_id_i] <= 1'b1;
                if (complete0_rd_we_i) begin
                    prf_ready_q[complete0_rd_phys_i] <= 1'b1;
                    prf_data_q[complete0_rd_phys_i] <= complete0_data_i;
                end
            end
            if (complete1_valid_i) begin
                rob_ready_q[complete1_rob_id_i] <= 1'b1;
                if (complete1_rd_we_i) begin
                    prf_ready_q[complete1_rd_phys_i] <= 1'b1;
                    prf_data_q[complete1_rd_phys_i] <= complete1_data_i;
                end
            end

            for (state_i = 0; state_i < IQ_DEPTH; state_i = state_i + 1) begin
                if (iq_valid_q[state_i]) begin
                    if (complete0_valid_i && complete0_rd_we_i) begin
                        if (!iq_src1_ready_q[state_i] &&
                            (iq_src1_preg_q[state_i] == complete0_rd_phys_i)) begin
                            iq_src1_ready_q[state_i] <= 1'b1;
                            iq_src1_data_q[state_i] <= complete0_data_i;
                        end
                        if (!iq_src2_ready_q[state_i] &&
                            (iq_src2_preg_q[state_i] == complete0_rd_phys_i)) begin
                            iq_src2_ready_q[state_i] <= 1'b1;
                            iq_src2_data_q[state_i] <= complete0_data_i;
                        end
                    end
                    if (complete1_valid_i && complete1_rd_we_i) begin
                        if (!iq_src1_ready_q[state_i] &&
                            (iq_src1_preg_q[state_i] == complete1_rd_phys_i)) begin
                            iq_src1_ready_q[state_i] <= 1'b1;
                            iq_src1_data_q[state_i] <= complete1_data_i;
                        end
                        if (!iq_src2_ready_q[state_i] &&
                            (iq_src2_preg_q[state_i] == complete1_rd_phys_i)) begin
                            iq_src2_ready_q[state_i] <= 1'b1;
                            iq_src2_data_q[state_i] <= complete1_data_i;
                        end
                    end
                end
            end

            if (commit0_branch_pre || commit1_branch_pre) begin
                for (state_i = 0; state_i < BR_CKPT_DEPTH; state_i = state_i + 1) begin
                    if (br_ckpt_valid_q[state_i] &&
                        ((commit0_branch_pre &&
                          (br_ckpt_rob_id_q[state_i] == rob_head_q)) ||
                         (commit1_branch_pre &&
                          (br_ckpt_rob_id_q[state_i] == rob_head_plus1)))) begin
                        br_ckpt_valid_q[state_i] <= 1'b0;
                    end
                end
            end

            if (enq_branch_ckpt_fire) begin
                br_ckpt_valid_q[br_ckpt_free_idx] <= 1'b1;
                br_ckpt_rob_id_q[br_ckpt_free_idx] <= enq_branch_rob_id;
                br_ckpt_rob_tail_q[br_ckpt_free_idx] <= enq_branch_rob_tail;
                br_ckpt_rob_count_q[br_ckpt_free_idx] <= enq_branch_rob_count;
                br_ckpt_iq_count_q[br_ckpt_free_idx] <= enq_branch_iq_count;
                br_ckpt_lq_tail_q[br_ckpt_free_idx] <=
                    enq_branch_is_uop1 ?
                    (lq_enq1_fire ?
                     (lq_enq0_fire ? lq_tail_plus2 : lq_tail_plus1) :
                     lq_tail_q) :
                    (lq_enq0_fire ? lq_tail_plus1 : lq_tail_q);
                br_ckpt_lq_count_q[br_ckpt_free_idx] <= enq_branch_lq_count;
                br_ckpt_sq_tail_q[br_ckpt_free_idx] <=
                    enq_branch_is_uop1 ?
                    (sq_enq1_fire ?
                     (sq_enq0_fire ? sq_tail_plus2 : sq_tail_plus1) :
                     sq_tail_q) :
                    (sq_enq0_fire ? sq_tail_plus1 : sq_tail_q);
                br_ckpt_sq_count_q[br_ckpt_free_idx] <= enq_branch_sq_count;

                br_ckpt_free_valid_q[br_ckpt_free_idx] <= free_valid_q;
                if (commit0_pre && rob_rd_we_q[rob_head_q] &&
                    (rob_rd_arch_q[rob_head_q] != `ZeroReg)) begin
                    br_ckpt_free_valid_q[br_ckpt_free_idx]
                                        [rob_old_rd_phys_q[rob_head_q]] <= 1'b1;
                end
                if (commit1_pre && rob_rd_we_q[rob_head_plus1] &&
                    (rob_rd_arch_q[rob_head_plus1] != `ZeroReg)) begin
                    br_ckpt_free_valid_q[br_ckpt_free_idx]
                                        [rob_old_rd_phys_q[rob_head_plus1]] <= 1'b1;
                end
                if (uop0_rd_real) begin
                    br_ckpt_free_valid_q[br_ckpt_free_idx][uop0_new_phys] <= 1'b0;
                end
                if (enq_branch_is_uop1 && uop1_rd_real) begin
                    br_ckpt_free_valid_q[br_ckpt_free_idx][uop1_new_phys] <= 1'b0;
                end

                br_ckpt_prf_ready_q[br_ckpt_free_idx] <= prf_ready_q;
                if (complete0_valid_i && complete0_rd_we_i) begin
                    br_ckpt_prf_ready_q[br_ckpt_free_idx]
                                       [complete0_rd_phys_i] <= 1'b1;
                end
                if (complete1_valid_i && complete1_rd_we_i) begin
                    br_ckpt_prf_ready_q[br_ckpt_free_idx]
                                       [complete1_rd_phys_i] <= 1'b1;
                end
                if (uop0_rd_real) begin
                    br_ckpt_prf_ready_q[br_ckpt_free_idx][uop0_new_phys] <= 1'b0;
                end
                if (enq_branch_is_uop1 && uop1_rd_real) begin
                    br_ckpt_prf_ready_q[br_ckpt_free_idx][uop1_new_phys] <= 1'b0;
                end

                for (state_i = 0; state_i < `REG_NUM; state_i = state_i + 1) begin
                    if (enq_branch_is_uop1 && uop1_rd_real &&
                        (`REG_ADDR_WIDTH'(state_i) == uop1_rd_i)) begin
                        br_ckpt_rat_q[br_ckpt_free_idx][state_i] <= uop1_new_phys;
                    end else if (uop0_rd_real &&
                                 (`REG_ADDR_WIDTH'(state_i) == uop0_rd_i)) begin
                        br_ckpt_rat_q[br_ckpt_free_idx][state_i] <= uop0_new_phys;
                    end else begin
                        br_ckpt_rat_q[br_ckpt_free_idx][state_i] <= rat_q[state_i];
                    end
                end

                for (state_i = 0; state_i < IQ_DEPTH; state_i = state_i + 1) begin
                    br_ckpt_iq_valid_q[br_ckpt_free_idx][state_i] <=
                        iq_valid_q[state_i];
                end
                if (issue0_fire) begin
                    br_ckpt_iq_valid_q[br_ckpt_free_idx][issue0_idx] <= 1'b0;
                end
                if (issue1_fire) begin
                    br_ckpt_iq_valid_q[br_ckpt_free_idx][issue1_idx] <= 1'b0;
                end
                if (enq0_fire) begin
                    br_ckpt_iq_valid_q[br_ckpt_free_idx][iq_free0_idx] <= 1'b1;
                end
                if (enq_branch_is_uop1 && enq1_fire) begin
                    br_ckpt_iq_valid_q[br_ckpt_free_idx][iq_free1_idx] <= 1'b1;
                end

                for (state_i = 0; state_i < LQ_DEPTH; state_i = state_i + 1) begin
                    br_ckpt_lq_valid_q[br_ckpt_free_idx][state_i] <=
                        lq_valid_q[state_i];
                end
                if (lq_pop_count != 2'd0) begin
                    br_ckpt_lq_valid_q[br_ckpt_free_idx][lq_head_q] <= 1'b0;
                    if (lq_pop_count == 2'd2) begin
                        br_ckpt_lq_valid_q[br_ckpt_free_idx][lq_inc(lq_head_q)] <= 1'b0;
                    end
                end
                if (lq_enq0_fire) begin
                    br_ckpt_lq_valid_q[br_ckpt_free_idx][lq_tail_q] <= 1'b1;
                end
                if (enq_branch_is_uop1 && lq_enq1_fire) begin
                    br_ckpt_lq_valid_q[br_ckpt_free_idx]
                                       [lq_enq0_fire ? lq_tail_plus1 : lq_tail_q] <= 1'b1;
                end

                for (state_i = 0; state_i < SQ_DEPTH; state_i = state_i + 1) begin
                    br_ckpt_sq_valid_q[br_ckpt_free_idx][state_i] <=
                        sq_valid_q[state_i];
                    br_ckpt_sq_committed_q[br_ckpt_free_idx][state_i] <=
                        sq_committed_q[state_i];
                end
                if (sq_pop_count != 2'd0) begin
                    br_ckpt_sq_valid_q[br_ckpt_free_idx][sq_head_q] <= 1'b0;
                    if (sq_pop_count == 2'd2) begin
                        br_ckpt_sq_valid_q[br_ckpt_free_idx][sq_inc(sq_head_q)] <= 1'b0;
                    end
                end
                if (commit0_store_pre) begin
                    br_ckpt_sq_committed_q[br_ckpt_free_idx][sq_head_q] <= 1'b1;
                end
                if (sq_enq0_fire) begin
                    br_ckpt_sq_valid_q[br_ckpt_free_idx][sq_tail_q] <= 1'b1;
                    br_ckpt_sq_committed_q[br_ckpt_free_idx][sq_tail_q] <= 1'b0;
                end
                if (enq_branch_is_uop1 && sq_enq1_fire) begin
                    br_ckpt_sq_valid_q[br_ckpt_free_idx]
                                       [sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <= 1'b1;
                    br_ckpt_sq_committed_q[br_ckpt_free_idx]
                                           [sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <= 1'b0;
                end
            end

            if (enq_branch_ckpt_fire || (br_ckpt_commit_clear_count != 2'd0)) begin
                br_ckpt_count_q <=
                    br_ckpt_count_q +
                    BR_CKPT_COUNT_WIDTH'({1'b0, enq_branch_ckpt_fire}) -
                    BR_CKPT_COUNT_WIDTH'(br_ckpt_commit_clear_count);
            end

            if (enq0_fire) begin
                rob_valid_q[rob_tail_q] <= 1'b1;
                rob_ready_q[rob_tail_q] <= !uop0_rd_real;
                rob_exception_q[rob_tail_q] <= uop0_illegal_i;
                rob_kind_q[rob_tail_q] <= uop0_kind;
                rob_pc_q[rob_tail_q] <= uop0_pc_i;
                rob_inst_q[rob_tail_q] <= uop0_inst_i;
                rob_rd_we_q[rob_tail_q] <= uop0_rd_real;
                rob_rd_arch_q[rob_tail_q] <= uop0_rd_i;
                rob_rd_phys_q[rob_tail_q] <= uop0_new_phys;
                rob_old_rd_phys_q[rob_tail_q] <=
                    uop0_rd_real ? rat_q[uop0_rd_i] : ZERO_PHYS;
                rob_is_store_q[rob_tail_q] <= uop0_is_store;

                iq_valid_q[iq_free0_idx] <= 1'b1;
                iq_rob_id_q[iq_free0_idx] <= rob_tail_q;
                iq_kind_q[iq_free0_idx] <= uop0_kind;
                iq_pipe_mask_q[iq_free0_idx] <= pipe_mask_for_kind(uop0_kind);
                iq_src1_preg_q[iq_free0_idx] <= uop0_src1_phys;
                iq_src2_preg_q[iq_free0_idx] <= uop0_src2_phys;
                iq_src1_ready_q[iq_free0_idx] <= uop0_src1_ready;
                iq_src2_ready_q[iq_free0_idx] <= uop0_src2_ready;
                iq_src1_data_q[iq_free0_idx] <= uop0_src1_data;
                iq_src2_data_q[iq_free0_idx] <= uop0_src2_data;
                iq_legacy_commit_id_q[iq_free0_idx] <= uop0_legacy_commit_id_i;
                iq_dst_preg_q[iq_free0_idx] <= uop0_new_phys;
                iq_dst_we_q[iq_free0_idx] <= uop0_rd_real;
                iq_dec_info_q[iq_free0_idx] <= uop0_dec_info_bus_i;
                iq_dec_imm_q[iq_free0_idx] <= uop0_dec_imm_i;
                iq_pc_q[iq_free0_idx] <= uop0_pc_i;
                iq_inst_q[iq_free0_idx] <= uop0_inst_i;
                iq_pred_branch_q[iq_free0_idx] <= uop0_pred_branch_i;
                iq_pred_jalr_q[iq_free0_idx] <= uop0_pred_jalr_i;
                iq_pred_target_q[iq_free0_idx] <= uop0_pred_target_i;

                if (uop0_rd_real) begin
                    rat_q[uop0_rd_i] <= uop0_new_phys;
                    free_valid_q[uop0_new_phys] <= 1'b0;
                    prf_ready_q[uop0_new_phys] <= 1'b0;
                end
            end

            if (enq1_fire) begin
                rob_valid_q[rob_tail_plus1] <= 1'b1;
                rob_ready_q[rob_tail_plus1] <= !uop1_rd_real;
                rob_exception_q[rob_tail_plus1] <= uop1_illegal_i;
                rob_kind_q[rob_tail_plus1] <= uop1_kind;
                rob_pc_q[rob_tail_plus1] <= uop1_pc_i;
                rob_inst_q[rob_tail_plus1] <= uop1_inst_i;
                rob_rd_we_q[rob_tail_plus1] <= uop1_rd_real;
                rob_rd_arch_q[rob_tail_plus1] <= uop1_rd_i;
                rob_rd_phys_q[rob_tail_plus1] <= uop1_new_phys;
                rob_old_rd_phys_q[rob_tail_plus1] <=
                    uop1_rd_real ? rat_q[uop1_rd_i] : ZERO_PHYS;
                rob_is_store_q[rob_tail_plus1] <= uop1_is_store;

                iq_valid_q[iq_free1_idx] <= 1'b1;
                iq_rob_id_q[iq_free1_idx] <= rob_tail_plus1;
                iq_kind_q[iq_free1_idx] <= uop1_kind;
                iq_pipe_mask_q[iq_free1_idx] <= pipe_mask_for_kind(uop1_kind);
                iq_src1_preg_q[iq_free1_idx] <= uop1_src1_phys;
                iq_src2_preg_q[iq_free1_idx] <= uop1_src2_phys;
                iq_src1_ready_q[iq_free1_idx] <= uop1_src1_ready;
                iq_src2_ready_q[iq_free1_idx] <= uop1_src2_ready;
                iq_src1_data_q[iq_free1_idx] <= uop1_src1_data;
                iq_src2_data_q[iq_free1_idx] <= uop1_src2_data;
                iq_legacy_commit_id_q[iq_free1_idx] <= uop1_legacy_commit_id_i;
                iq_dst_preg_q[iq_free1_idx] <= uop1_new_phys;
                iq_dst_we_q[iq_free1_idx] <= uop1_rd_real;
                iq_dec_info_q[iq_free1_idx] <= uop1_dec_info_bus_i;
                iq_dec_imm_q[iq_free1_idx] <= uop1_dec_imm_i;
                iq_pc_q[iq_free1_idx] <= uop1_pc_i;
                iq_inst_q[iq_free1_idx] <= uop1_inst_i;
                iq_pred_branch_q[iq_free1_idx] <= uop1_pred_branch_i;
                iq_pred_jalr_q[iq_free1_idx] <= uop1_pred_jalr_i;
                iq_pred_target_q[iq_free1_idx] <= uop1_pred_target_i;

                if (uop1_rd_real) begin
                    rat_q[uop1_rd_i] <= uop1_new_phys;
                    free_valid_q[uop1_new_phys] <= 1'b0;
                    prf_ready_q[uop1_new_phys] <= 1'b0;
                end
            end

            if (enq0_fire || enq1_fire || commit0_pre || commit1_pre) begin
                rob_tail_q <= rob_tail_after_enq;
                rob_head_q <= commit1_pre ? rob_inc(rob_head_plus1) :
                              commit0_pre ? rob_head_plus1 :
                              rob_head_q;
                rob_count_q <= rob_count_q +
                               ROB_COUNT_WIDTH'(enq_count) -
                               ROB_COUNT_WIDTH'(commit_count);
            end

            if (issue0_fire) begin
                iq_valid_q[issue0_idx] <= 1'b0;
            end
            if (issue1_fire) begin
                iq_valid_q[issue1_idx] <= 1'b0;
            end
            if (enq0_fire || enq1_fire || issue0_fire || issue1_fire) begin
                iq_count_q <= iq_count_q +
                              IQ_COUNT_WIDTH'(enq_count) -
                              IQ_COUNT_WIDTH'(issue_count);
            end

            if (lq_enq0_fire) begin
                lq_valid_q[lq_tail_q] <= 1'b1;
                lq_rob_id_q[lq_tail_q] <= rob_tail_q;
            end
            if (lq_enq1_fire) begin
                lq_valid_q[lq_enq0_fire ? lq_tail_plus1 : lq_tail_q] <= 1'b1;
                lq_rob_id_q[lq_enq0_fire ? lq_tail_plus1 : lq_tail_q] <=
                    rob_tail_plus1;
            end
            if (lq_enq0_fire || lq_enq1_fire) begin
                lq_tail_q <= lq_enq1_fire ?
                             (lq_enq0_fire ? lq_tail_plus2 : lq_tail_plus1) :
                             lq_tail_plus1;
            end
            if (lq_pop_count != 2'd0) begin
                lq_valid_q[lq_head_q] <= 1'b0;
                if (lq_pop_count == 2'd2) begin
                    lq_valid_q[lq_inc(lq_head_q)] <= 1'b0;
                    lq_head_q <= lq_inc(lq_inc(lq_head_q));
                end else begin
                    lq_head_q <= lq_inc(lq_head_q);
                end
            end
            lq_count_q <= lq_count_q +
                          LQ_COUNT_WIDTH'({1'b0, (uop0_lq_need && enq0_fire)} +
                                          {1'b0, (uop1_lq_need && enq1_fire)}) -
                          LQ_COUNT_WIDTH'(lq_pop_count);

            if (sq_enq0_fire) begin
                sq_valid_q[sq_tail_q] <= 1'b1;
                sq_committed_q[sq_tail_q] <= 1'b0;
                sq_rob_id_q[sq_tail_q] <= rob_tail_q;
            end
            if (sq_enq1_fire) begin
                sq_valid_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <= 1'b1;
                sq_committed_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <= 1'b0;
                sq_rob_id_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    rob_tail_plus1;
            end
            if (sq_enq0_fire || sq_enq1_fire) begin
                sq_tail_q <= sq_enq1_fire ?
                             (sq_enq0_fire ? sq_tail_plus2 : sq_tail_plus1) :
                             sq_tail_plus1;
            end
            if (commit0_store_pre) begin
                sq_committed_q[sq_head_q] <= 1'b1;
            end
            if (sq_pop_count != 2'd0) begin
                sq_valid_q[sq_head_q] <= 1'b0;
                if (sq_pop_count == 2'd2) begin
                    sq_valid_q[sq_inc(sq_head_q)] <= 1'b0;
                    sq_head_q <= sq_inc(sq_inc(sq_head_q));
                end else begin
                    sq_head_q <= sq_inc(sq_head_q);
                end
            end
            sq_count_q <= sq_count_q +
                          SQ_COUNT_WIDTH'({1'b0, (uop0_sq_need && enq0_fire)} +
                                          {1'b0, (uop1_sq_need && enq1_fire)}) -
                          SQ_COUNT_WIDTH'(sq_pop_count);
        end
    end

    assign issue0_valid_o = issue0_found;
    assign issue0_pipe_ex1_o = issue0_use_ex1;
    assign issue0_rob_id_o = iq_rob_id_q[issue0_idx];
    assign issue0_kind_o = iq_kind_q[issue0_idx];
    assign issue0_dec_info_bus_o = iq_dec_info_q[issue0_idx];
    assign issue0_dec_imm_o = iq_dec_imm_q[issue0_idx];
    assign issue0_pc_o = iq_pc_q[issue0_idx];
    assign issue0_inst_o = iq_inst_q[issue0_idx];
    assign issue0_src1_phys_o = iq_src1_preg_q[issue0_idx];
    assign issue0_src2_phys_o = iq_src2_preg_q[issue0_idx];
    assign issue0_src1_data_o = iq_src1_data_q[issue0_idx];
    assign issue0_src2_data_o = iq_src2_data_q[issue0_idx];
    assign issue0_legacy_commit_id_o = iq_legacy_commit_id_q[issue0_idx];
    assign issue0_rd_arch_o = rob_rd_arch_q[iq_rob_id_q[issue0_idx]];
    assign issue0_dst_phys_o = iq_dst_preg_q[issue0_idx];
    assign issue0_dst_we_o = iq_dst_we_q[issue0_idx];
    assign issue0_pred_branch_o = iq_pred_branch_q[issue0_idx];
    assign issue0_pred_jalr_o = iq_pred_jalr_q[issue0_idx];
    assign issue0_pred_target_o = iq_pred_target_q[issue0_idx];

    assign issue1_valid_o = issue1_found;
    assign issue1_pipe_ex1_o = issue1_use_ex1;
    assign issue1_rob_id_o = iq_rob_id_q[issue1_idx];
    assign issue1_kind_o = iq_kind_q[issue1_idx];
    assign issue1_dec_info_bus_o = iq_dec_info_q[issue1_idx];
    assign issue1_dec_imm_o = iq_dec_imm_q[issue1_idx];
    assign issue1_pc_o = iq_pc_q[issue1_idx];
    assign issue1_inst_o = iq_inst_q[issue1_idx];
    assign issue1_src1_phys_o = iq_src1_preg_q[issue1_idx];
    assign issue1_src2_phys_o = iq_src2_preg_q[issue1_idx];
    assign issue1_src1_data_o = iq_src1_data_q[issue1_idx];
    assign issue1_src2_data_o = iq_src2_data_q[issue1_idx];
    assign issue1_legacy_commit_id_o = iq_legacy_commit_id_q[issue1_idx];
    assign issue1_rd_arch_o = rob_rd_arch_q[iq_rob_id_q[issue1_idx]];
    assign issue1_dst_phys_o = iq_dst_preg_q[issue1_idx];
    assign issue1_dst_we_o = iq_dst_we_q[issue1_idx];
    assign issue1_pred_branch_o = iq_pred_branch_q[issue1_idx];
    assign issue1_pred_jalr_o = iq_pred_jalr_q[issue1_idx];
    assign issue1_pred_target_o = iq_pred_target_q[issue1_idx];

    assign uop0_accept_o = enq0_fire;
    assign uop1_accept_o = enq1_fire;
    assign uop0_enq_fire_o = enq0_fire;
    assign uop0_enq_rob_id_o = rob_tail_q;
    assign uop0_enq_dst_phys_o = uop0_new_phys;
    assign uop0_enq_dst_we_o = uop0_rd_real;
    assign uop1_enq_fire_o = enq1_fire;
    assign uop1_enq_rob_id_o = rob_tail_plus1;
    assign uop1_enq_dst_phys_o = uop1_new_phys;
    assign uop1_enq_dst_we_o = uop1_rd_real;
    assign dispatch_stall_o = uop0_live && !enq0_fire;
    assign pair_blocked_o = uop0_live && uop1_live && enq0_fire && !enq1_fire;

    assign rob_used_o = rob_count_q;
    assign iq_used_o = iq_count_q;
    assign lq_used_o = lq_count_q;
    assign sq_used_o = sq_count_q;
    assign branch_ckpt_used_o = br_ckpt_count_q;
    assign rob_full_o = rob_free_count == {ROB_COUNT_WIDTH{1'b0}};
    assign iq_full_o = iq_free_count == {IQ_COUNT_WIDTH{1'b0}};
    assign lq_full_o = lq_free_count == {LQ_COUNT_WIDTH{1'b0}};
    assign sq_full_o = sq_free_count == {SQ_COUNT_WIDTH{1'b0}};
    assign branch_ckpt_full_o = !br_ckpt_free_found;

    assign commit0_valid_o = commit0_pre;
    assign commit0_rob_id_o = rob_head_q;
    assign commit0_rd_arch_o = rob_rd_arch_q[rob_head_q];
    assign commit0_rd_we_o = commit0_pre && rob_rd_we_q[rob_head_q];
    assign commit0_rd_phys_o = rob_rd_phys_q[rob_head_q];
    assign commit0_old_rd_phys_o = rob_old_rd_phys_q[rob_head_q];
    assign commit0_is_store_o = commit0_store_pre;

    assign commit1_valid_o = commit1_pre;
    assign commit1_rob_id_o = rob_head_plus1;
    assign commit1_rd_arch_o = rob_rd_arch_q[rob_head_plus1];
    assign commit1_rd_we_o = commit1_pre && rob_rd_we_q[rob_head_plus1];
    assign commit1_rd_phys_o = rob_rd_phys_q[rob_head_plus1];
    assign commit1_old_rd_phys_o = rob_old_rd_phys_q[rob_head_plus1];
    assign commit1_is_store_o = commit1_store_pre;

endmodule
