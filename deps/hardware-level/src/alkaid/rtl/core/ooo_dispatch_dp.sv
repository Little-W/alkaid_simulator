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

// Decode/dispatch physical boundary for the Alkaid OoO backend.
//
// This module owns the timing-sensitive DP work:
// - speculative RAT update;
// - physical-register free-list allocation;
// - in-order ROB allocation;
// - IQ/RS enqueue;
// - LQ/SQ enqueue.
//
// The first migration stage keeps Alkaid's legacy execution ports, but this
// block owns the architectural OoO resources: RAT/RRAT, free-list, ROB,
// load/store queues, branch checkpoints, wakeup, and dual issue select.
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
    parameter int unsigned BR_CKPT_COUNT_WIDTH = $clog2(BR_CKPT_DEPTH + 1),
    parameter int unsigned PHYS_COUNT_WIDTH = $clog2(PHYS_REGS + 1)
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
    input wire                         uop0_inst_len_2_i,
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
    input wire [`ALKAID_BPU_GHR_BITS-1:0] uop0_pred_history_i,
    input wire [`ALKAID_BPU_CTR_BITS-1:0] uop0_pred_counter_i,
    input wire [`ALKAID_RAS_IDX_BITS-1:0] uop0_ras_sp_i,
    input wire [`ALKAID_RAS_COUNT_BITS-1:0] uop0_ras_count_i,
    input wire                         uop0_illegal_i,

    input wire                         uop1_valid_i,
    input wire [`DECINFO_WIDTH-1:0]    uop1_dec_info_bus_i,
    input wire [`REG_DATA_WIDTH-1:0]   uop1_dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0]  uop1_pc_i,
    input wire [`INST_DATA_WIDTH-1:0]  uop1_inst_i,
    input wire                         uop1_inst_len_2_i,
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
    input wire [`ALKAID_BPU_GHR_BITS-1:0] uop1_pred_history_i,
    input wire [`ALKAID_BPU_CTR_BITS-1:0] uop1_pred_counter_i,
    input wire [`ALKAID_RAS_IDX_BITS-1:0] uop1_ras_sp_i,
    input wire [`ALKAID_RAS_COUNT_BITS-1:0] uop1_ras_count_i,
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
    input wire                         complete2_valid_i,
    input wire [ROB_IDX_WIDTH-1:0]     complete2_rob_id_i,
    input wire                         complete2_rd_we_i,
    input wire [PHYS_IDX_WIDTH-1:0]    complete2_rd_phys_i,
    input wire [`REG_DATA_WIDTH-1:0]   complete2_data_i,
    input wire                         complete3_valid_i,
    input wire [ROB_IDX_WIDTH-1:0]     complete3_rob_id_i,
    input wire                         complete3_rd_we_i,
    input wire [PHYS_IDX_WIDTH-1:0]    complete3_rd_phys_i,
    input wire [`REG_DATA_WIDTH-1:0]   complete3_data_i,
    input wire                         store_complete_valid_i,
    input wire                         store_drain_ready_i,

    output wire                        store_drain_valid_o,
    output wire [`DECINFO_WIDTH-1:0]   store_drain_dec_info_bus_o,
    output wire [`REG_DATA_WIDTH-1:0]  store_drain_dec_imm_o,
    output wire [`INST_ADDR_WIDTH-1:0] store_drain_pc_o,
    output wire [`INST_DATA_WIDTH-1:0] store_drain_inst_o,
    output wire                        store_drain_inst_len_2_o,
    output wire [`REG_DATA_WIDTH-1:0]  store_drain_src1_data_o,
    output wire [`REG_DATA_WIDTH-1:0]  store_drain_src2_data_o,
    output wire [`COMMIT_ID_WIDTH-1:0] store_drain_legacy_commit_id_o,

    output wire                        issue0_valid_o,
    input wire                         issue0_ready_i,
    output wire                        issue0_pipe_ex1_o,
    output wire [ROB_IDX_WIDTH-1:0]    issue0_rob_id_o,
    output wire [2:0]                  issue0_kind_o,
    output wire [`DECINFO_WIDTH-1:0]   issue0_dec_info_bus_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue0_dec_imm_o,
    output wire [`INST_ADDR_WIDTH-1:0] issue0_pc_o,
    output wire [`INST_DATA_WIDTH-1:0] issue0_inst_o,
    output wire                        issue0_inst_len_2_o,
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
    output wire [`ALKAID_BPU_GHR_BITS-1:0] issue0_pred_history_o,
    output wire [`ALKAID_BPU_CTR_BITS-1:0] issue0_pred_counter_o,
    output wire                        issue0_load_forward_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue0_load_forward_data_o,
    output wire                        issue0_illegal_o,

    output wire                        issue1_valid_o,
    input wire                         issue1_ready_i,
    output wire                        issue1_pipe_ex1_o,
    output wire [ROB_IDX_WIDTH-1:0]    issue1_rob_id_o,
    output wire [2:0]                  issue1_kind_o,
    output wire [`DECINFO_WIDTH-1:0]   issue1_dec_info_bus_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue1_dec_imm_o,
    output wire [`INST_ADDR_WIDTH-1:0] issue1_pc_o,
    output wire [`INST_DATA_WIDTH-1:0] issue1_inst_o,
    output wire                        issue1_inst_len_2_o,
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
    output wire [`ALKAID_BPU_GHR_BITS-1:0] issue1_pred_history_o,
    output wire [`ALKAID_BPU_CTR_BITS-1:0] issue1_pred_counter_o,
    output wire                        issue1_load_forward_o,
    output wire [`REG_DATA_WIDTH-1:0]  issue1_load_forward_data_o,
    output wire                        issue1_illegal_o,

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
    output wire [PHYS_COUNT_WIDTH-1:0] phys_free_o,
    output wire [ROB_IDX_WIDTH-1:0]     rob_head_o,
    output wire                        rob_full_o,
    output wire                        iq_full_o,
    output wire                        lq_full_o,
    output wire                        sq_full_o,
    output wire                        branch_ckpt_full_o,
    output wire                        branch_recover_ras_valid_o,
    output wire [`ALKAID_RAS_IDX_BITS-1:0] branch_recover_ras_sp_o,
    output wire [`ALKAID_RAS_COUNT_BITS-1:0] branch_recover_ras_count_o,

    output wire                        commit0_valid_o,
    output wire [ROB_IDX_WIDTH-1:0]    commit0_rob_id_o,
    output wire [`REG_ADDR_WIDTH-1:0]  commit0_rd_arch_o,
    output wire                        commit0_rd_we_o,
    output wire [PHYS_IDX_WIDTH-1:0]   commit0_rd_phys_o,
    output wire [`REG_DATA_WIDTH-1:0]  commit0_data_o,
    output wire [PHYS_IDX_WIDTH-1:0]   commit0_old_rd_phys_o,
    output wire                        commit0_is_store_o,

    output wire                        commit1_valid_o,
    output wire [ROB_IDX_WIDTH-1:0]    commit1_rob_id_o,
    output wire [`REG_ADDR_WIDTH-1:0]  commit1_rd_arch_o,
    output wire                        commit1_rd_we_o,
    output wire [PHYS_IDX_WIDTH-1:0]   commit1_rd_phys_o,
    output wire [`REG_DATA_WIDTH-1:0]  commit1_data_o,
    output wire [PHYS_IDX_WIDTH-1:0]   commit1_old_rd_phys_o,
    output wire                        commit1_is_store_o,
    output wire                        commit0_branch_valid_o,
    output wire [ROB_IDX_WIDTH-1:0]    commit0_branch_rob_id_o,
    output wire                        commit1_branch_valid_o,
    output wire [ROB_IDX_WIDTH-1:0]    commit1_branch_rob_id_o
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
    localparam logic [`BUS_ADDR_WIDTH-1:0] DTCM_BASE_ADDR =
        `DTCM_BASE_ADDR;
    localparam logic [`BUS_ADDR_WIDTH-1:0] DTCM_END_ADDR =
        `DTCM_BASE_ADDR + `DTCM_SIZE;
    localparam int unsigned BUS_BYTES = `BUS_DATA_WIDTH / 8;
    localparam int unsigned BUS_BYTE_IDX_WIDTH = $clog2(BUS_BYTES);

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
                UOP_KIND_BRANCH: pipe_mask_for_kind = PIPE_BOTH;
                UOP_KIND_LOAD,
                UOP_KIND_STORE,
                UOP_KIND_MUL,
                UOP_KIND_DIV: pipe_mask_for_kind = PIPE_EX1;
                default: pipe_mask_for_kind = PIPE_EX0;
            endcase
        end
    endfunction

    function automatic logic branch_lane1_supported(
        input logic [`DECINFO_WIDTH-1:0] dec_info
    );
        begin
            branch_lane1_supported =
                (dec_info[`DECINFO_GRP_BUS] == `DECINFO_GRP_BJP) &&
                !dec_info[`DECINFO_BJP_JUMP] &&
                !dec_info[`DECINFO_BJP_OP1RS1];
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

    function automatic logic [PHYS_IDX_WIDTH-1:0] phys_inc(
        input logic [PHYS_IDX_WIDTH-1:0] idx
    );
        begin
            phys_inc = (idx == PHYS_IDX_WIDTH'(PHYS_REGS - 1)) ?
                       {PHYS_IDX_WIDTH{1'b0}} :
                       (idx + PHYS_IDX_WIDTH'(1));
        end
    endfunction

    function automatic logic preg_wakeup_now(
        input logic [PHYS_IDX_WIDTH-1:0] preg
    );
        begin
            preg_wakeup_now =
                (complete0_valid_i && complete0_rd_we_i &&
                 (complete0_rd_phys_i == preg)) ||
                (complete1_valid_i && complete1_rd_we_i &&
                 (complete1_rd_phys_i == preg)) ||
                (complete2_valid_i && complete2_rd_we_i &&
                 (complete2_rd_phys_i == preg)) ||
                (complete3_valid_i && complete3_rd_we_i &&
                 (complete3_rd_phys_i == preg));
        end
    endfunction

    function automatic logic load_dtcM_safe(
        input logic [`DECINFO_WIDTH-1:0] dec_info,
        input logic [`REG_DATA_WIDTH-1:0] src1_data,
        input logic [`REG_DATA_WIDTH-1:0] dec_imm
    );
        logic [`BUS_ADDR_WIDTH-1:0] addr;
        begin
            addr = src1_data[`BUS_ADDR_WIDTH-1:0] +
                   dec_imm[`BUS_ADDR_WIDTH-1:0];
            load_dtcM_safe =
                (dec_info[`DECINFO_GRP_BUS] == `DECINFO_GRP_MEM) &&
                dec_info[`DECINFO_MEM_OP_LOAD] &&
                (addr >= DTCM_BASE_ADDR) &&
                (addr < DTCM_END_ADDR);
        end
    endfunction

    function automatic logic [`BUS_ADDR_WIDTH-1:0] mem_eff_addr(
        input logic [`REG_DATA_WIDTH-1:0] src1_data,
        input logic [`REG_DATA_WIDTH-1:0] dec_imm
    );
        begin
            mem_eff_addr = src1_data[`BUS_ADDR_WIDTH-1:0] +
                           dec_imm[`BUS_ADDR_WIDTH-1:0];
        end
    endfunction

    function automatic logic [3:0] mem_access_bytes(
        input logic [`DECINFO_WIDTH-1:0] dec_info
    );
        begin
            if (dec_info[`DECINFO_MEM_LD] || dec_info[`DECINFO_MEM_SD]) begin
                mem_access_bytes = 4'd8;
            end else if (dec_info[`DECINFO_MEM_LW] ||
                         dec_info[`DECINFO_MEM_LWU] ||
                         dec_info[`DECINFO_MEM_SW]) begin
                mem_access_bytes = 4'd4;
            end else if (dec_info[`DECINFO_MEM_LH] ||
                         dec_info[`DECINFO_MEM_LHU] ||
                         dec_info[`DECINFO_MEM_SH]) begin
                mem_access_bytes = 4'd2;
            end else begin
                mem_access_bytes = 4'd1;
            end
        end
    endfunction

    function automatic logic [BUS_BYTES-1:0] mem_access_mask(
        input logic [`DECINFO_WIDTH-1:0] dec_info,
        input logic [`BUS_ADDR_WIDTH-1:0] addr
    );
        logic [3:0] bytes;
        integer mask_i;
        begin
            bytes = mem_access_bytes(dec_info);
            mem_access_mask = {BUS_BYTES{1'b0}};

            for (mask_i = 0; mask_i < BUS_BYTES; mask_i = mask_i + 1) begin
                if ((mask_i >= addr[BUS_BYTE_IDX_WIDTH-1:0]) &&
                    (mask_i < (addr[BUS_BYTE_IDX_WIDTH-1:0] + bytes))) begin
                    mem_access_mask[mask_i] = 1'b1;
                end
            end
        end
    endfunction

    function automatic logic mem_access_cross(
        input logic [`DECINFO_WIDTH-1:0] dec_info,
        input logic [`BUS_ADDR_WIDTH-1:0] addr
    );
        logic [4:0] end_byte;
        begin
            end_byte = 5'(addr[BUS_BYTE_IDX_WIDTH-1:0]) +
                       5'(mem_access_bytes(dec_info));
            mem_access_cross = end_byte > 5'(BUS_BYTES);
        end
    endfunction

    function automatic logic mem_access_overlap(
        input logic [`BUS_ADDR_WIDTH-1:0] load_addr,
        input logic [BUS_BYTES-1:0] load_mask,
        input logic [`BUS_ADDR_WIDTH-1:0] store_addr,
        input logic [BUS_BYTES-1:0] store_mask
    );
        begin
            mem_access_overlap =
                (load_addr[`BUS_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH] ==
                 store_addr[`BUS_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH]) &&
                (|(load_mask & store_mask));
        end
    endfunction

    function automatic logic mem_access_exact(
        input logic [`BUS_ADDR_WIDTH-1:0] load_addr,
        input logic [BUS_BYTES-1:0] load_mask,
        input logic [`BUS_ADDR_WIDTH-1:0] store_addr,
        input logic [BUS_BYTES-1:0] store_mask
    );
        begin
            mem_access_exact =
                (load_addr == store_addr) &&
                (load_mask == store_mask);
        end
    endfunction

    function automatic logic [`REG_DATA_WIDTH-1:0] load_forward_data(
        input logic [`DECINFO_WIDTH-1:0] load_dec_info,
        input logic [`REG_DATA_WIDTH-1:0] store_data
    );
        begin
            if (load_dec_info[`DECINFO_MEM_LB]) begin
                load_forward_data =
                    {{(`REG_DATA_WIDTH-8){store_data[7]}}, store_data[7:0]};
            end else if (load_dec_info[`DECINFO_MEM_LBU]) begin
                load_forward_data =
                    {{(`REG_DATA_WIDTH-8){1'b0}}, store_data[7:0]};
            end else if (load_dec_info[`DECINFO_MEM_LH]) begin
                load_forward_data =
                    {{(`REG_DATA_WIDTH-16){store_data[15]}}, store_data[15:0]};
            end else if (load_dec_info[`DECINFO_MEM_LHU]) begin
                load_forward_data =
                    {{(`REG_DATA_WIDTH-16){1'b0}}, store_data[15:0]};
`ifdef ALKAID_RV64
            end else if (load_dec_info[`DECINFO_MEM_LWU]) begin
                load_forward_data =
                    {{32{1'b0}}, store_data[31:0]};
            end else if (load_dec_info[`DECINFO_MEM_LD]) begin
                load_forward_data = store_data;
            end else begin
                load_forward_data =
                    {{32{store_data[31]}}, store_data[31:0]};
            end
`else
            end else begin
                load_forward_data = store_data;
            end
`endif
        end
    endfunction

    function automatic [`REG_DATA_WIDTH-1:0] preg_wakeup_data(
        input logic [PHYS_IDX_WIDTH-1:0] preg,
        input logic [`REG_DATA_WIDTH-1:0] old_data
    );
        begin
            preg_wakeup_data =
                (complete0_valid_i && complete0_rd_we_i &&
                 (complete0_rd_phys_i == preg)) ? complete0_data_i :
                (complete1_valid_i && complete1_rd_we_i &&
                 (complete1_rd_phys_i == preg)) ? complete1_data_i :
                (complete2_valid_i && complete2_rd_we_i &&
                 (complete2_rd_phys_i == preg)) ? complete2_data_i :
                (complete3_valid_i && complete3_rd_we_i &&
                 (complete3_rd_phys_i == preg)) ? complete3_data_i :
                old_data;
        end
    endfunction

    logic [PHYS_IDX_WIDTH-1:0] rat_q [0:`REG_NUM-1];
    logic [PHYS_IDX_WIDTH-1:0] rrat_q [0:`REG_NUM-1];
    logic [PHYS_REGS-1:0] free_valid_q;
    logic [PHYS_IDX_WIDTH-1:0] free_list_q [0:PHYS_REGS-1];
    logic [PHYS_IDX_WIDTH-1:0] free_head_q;
    logic [PHYS_IDX_WIDTH-1:0] free_tail_q;
    logic [PHYS_COUNT_WIDTH-1:0] free_count_q;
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
    logic [SQ_IDX_WIDTH-1:0] iq_sq_idx_q [0:IQ_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] iq_dst_preg_q [0:IQ_DEPTH-1];
    logic iq_dst_we_q [0:IQ_DEPTH-1];
    logic [`DECINFO_WIDTH-1:0] iq_dec_info_q [0:IQ_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0] iq_dec_imm_q [0:IQ_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0] iq_pc_q [0:IQ_DEPTH-1];
    logic [`INST_DATA_WIDTH-1:0] iq_inst_q [0:IQ_DEPTH-1];
    logic iq_inst_len_2_q [0:IQ_DEPTH-1];
    logic iq_pred_branch_q [0:IQ_DEPTH-1];
    logic iq_pred_jalr_q [0:IQ_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0] iq_pred_target_q [0:IQ_DEPTH-1];
    logic [`ALKAID_BPU_GHR_BITS-1:0] iq_pred_history_q [0:IQ_DEPTH-1];
    logic [`ALKAID_BPU_CTR_BITS-1:0] iq_pred_counter_q [0:IQ_DEPTH-1];
    logic iq_illegal_q [0:IQ_DEPTH-1];
    logic iq_load_dtcM_safe_q [0:IQ_DEPTH-1];
    logic [IQ_COUNT_WIDTH-1:0] iq_count_q;

    logic lq_valid_q [0:LQ_DEPTH-1];
    logic [ROB_IDX_WIDTH-1:0] lq_rob_id_q [0:LQ_DEPTH-1];
    logic [LQ_IDX_WIDTH-1:0] lq_head_q;
    logic [LQ_IDX_WIDTH-1:0] lq_tail_q;
    logic [LQ_COUNT_WIDTH-1:0] lq_count_q;

    logic sq_valid_q [0:SQ_DEPTH-1];
    logic [ROB_IDX_WIDTH-1:0] sq_rob_id_q [0:SQ_DEPTH-1];
    logic sq_committed_q [0:SQ_DEPTH-1];
    logic sq_payload_valid_q [0:SQ_DEPTH-1];
    logic sq_addr_valid_q [0:SQ_DEPTH-1];
    logic [`BUS_ADDR_WIDTH-1:0] sq_addr_q [0:SQ_DEPTH-1];
    logic [BUS_BYTES-1:0] sq_mask_q [0:SQ_DEPTH-1];
    logic [`DECINFO_WIDTH-1:0] sq_dec_info_q [0:SQ_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0] sq_dec_imm_q [0:SQ_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0] sq_pc_q [0:SQ_DEPTH-1];
    logic [`INST_DATA_WIDTH-1:0] sq_inst_q [0:SQ_DEPTH-1];
    logic sq_inst_len_2_q [0:SQ_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0] sq_src1_data_q [0:SQ_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0] sq_src2_data_q [0:SQ_DEPTH-1];
    logic [`COMMIT_ID_WIDTH-1:0] sq_legacy_commit_id_q [0:SQ_DEPTH-1];
    logic [SQ_IDX_WIDTH-1:0] sq_head_q;
    logic [SQ_IDX_WIDTH-1:0] sq_tail_q;
    logic [SQ_COUNT_WIDTH-1:0] sq_count_q;

    logic br_ckpt_valid_q [0:BR_CKPT_DEPTH-1];
    logic [ROB_IDX_WIDTH-1:0] br_ckpt_rob_id_q [0:BR_CKPT_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] br_ckpt_rat_q [0:BR_CKPT_DEPTH-1][0:`REG_NUM-1];
    logic [PHYS_REGS-1:0] br_ckpt_free_valid_q [0:BR_CKPT_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] br_ckpt_free_list_q [0:BR_CKPT_DEPTH-1][0:PHYS_REGS-1];
    logic [PHYS_IDX_WIDTH-1:0] br_ckpt_free_head_q [0:BR_CKPT_DEPTH-1];
    logic [PHYS_IDX_WIDTH-1:0] br_ckpt_free_tail_q [0:BR_CKPT_DEPTH-1];
    logic [PHYS_COUNT_WIDTH-1:0] br_ckpt_free_count_q [0:BR_CKPT_DEPTH-1];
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
    logic [`ALKAID_RAS_IDX_BITS-1:0] br_ckpt_ras_sp_q [0:BR_CKPT_DEPTH-1];
    logic [`ALKAID_RAS_COUNT_BITS-1:0] br_ckpt_ras_count_q [0:BR_CKPT_DEPTH-1];
    logic [BR_CKPT_COUNT_WIDTH-1:0] br_ckpt_count_q;
    logic nodst_complete0_valid_q;
    logic nodst_complete1_valid_q;
    logic nodst_complete0_valid_qq;
    logic nodst_complete1_valid_qq;
    logic [ROB_IDX_WIDTH-1:0] nodst_complete0_rob_q;
    logic [ROB_IDX_WIDTH-1:0] nodst_complete1_rob_q;
    logic [ROB_IDX_WIDTH-1:0] nodst_complete0_rob_qq;
    logic [ROB_IDX_WIDTH-1:0] nodst_complete1_rob_qq;
    logic control_pending_q;
    logic [ROB_IDX_WIDTH-1:0] control_pending_rob_q;
    logic store_pending_q;
    logic [ROB_IDX_WIDTH-1:0] store_pending_rob_q;

    logic [PHYS_REGS-1:0] rrat_owned_vec;
    logic [PHYS_IDX_WIDTH-1:0] flush_free_list [0:PHYS_REGS-1];
    logic [PHYS_COUNT_WIDTH-1:0] flush_free_count;
    logic [PHYS_REGS-1:0] recover_owned_vec;
    logic [PHYS_IDX_WIDTH-1:0] recover_free_list [0:PHYS_REGS-1];
    logic [PHYS_COUNT_WIDTH-1:0] recover_free_count;
    logic [ROB_DEPTH-1:0] recover_rob_keep_vec;
    logic [ROB_COUNT_WIDTH-1:0] recover_rob_keep_count;
    logic [ROB_COUNT_WIDTH-1:0] recover_branch_age;
    logic [LQ_DEPTH-1:0] recover_lq_keep_vec;
    logic [LQ_COUNT_WIDTH-1:0] recover_lq_keep_count;
    logic [SQ_DEPTH-1:0] recover_sq_keep_vec;
    logic [SQ_COUNT_WIDTH-1:0] recover_sq_keep_count;
    logic [IQ_DEPTH-1:0] recover_iq_keep_vec;
    logic [IQ_COUNT_WIDTH-1:0] recover_iq_keep_count;
    integer phys_state_i;
    integer arch_state_i;
    integer recover_phys_i;
    integer recover_arch_i;
    integer recover_keep_rob_i;
    integer recover_keep_lq_i;
    integer recover_keep_sq_i;
    integer recover_keep_iq_i;
    integer recover_owned_rob_i;

    always_comb begin
        rrat_owned_vec = {PHYS_REGS{1'b0}};
        rrat_owned_vec[ZERO_PHYS] = 1'b1;

        for (arch_state_i = 0; arch_state_i < `REG_NUM;
             arch_state_i = arch_state_i + 1) begin
            rrat_owned_vec[rrat_q[arch_state_i]] = 1'b1;
        end
    end

    always_comb begin
        flush_free_count = {PHYS_COUNT_WIDTH{1'b0}};

        for (phys_state_i = 0; phys_state_i < PHYS_REGS;
             phys_state_i = phys_state_i + 1) begin
            flush_free_list[phys_state_i] = ZERO_PHYS;
        end

        for (phys_state_i = 1; phys_state_i < PHYS_REGS;
             phys_state_i = phys_state_i + 1) begin
            if (!rrat_owned_vec[phys_state_i]) begin
                flush_free_list[flush_free_count[PHYS_IDX_WIDTH-1:0]] =
                    phys_state_i[PHYS_IDX_WIDTH-1:0];
                flush_free_count =
                    flush_free_count + PHYS_COUNT_WIDTH'(1);
            end
        end
    end

    always_comb begin
        recover_branch_age =
            rob_age_distance(branch_recover_rob_id_i, rob_head_q);
        recover_rob_keep_vec = {ROB_DEPTH{1'b0}};
        recover_rob_keep_count = {ROB_COUNT_WIDTH{1'b0}};
        recover_lq_keep_vec = {LQ_DEPTH{1'b0}};
        recover_lq_keep_count = {LQ_COUNT_WIDTH{1'b0}};
        recover_sq_keep_vec = {SQ_DEPTH{1'b0}};
        recover_sq_keep_count = {SQ_COUNT_WIDTH{1'b0}};
        recover_iq_keep_vec = {IQ_DEPTH{1'b0}};
        recover_iq_keep_count = {IQ_COUNT_WIDTH{1'b0}};

        for (recover_keep_rob_i = 0; recover_keep_rob_i < ROB_DEPTH;
             recover_keep_rob_i = recover_keep_rob_i + 1) begin
            if (rob_valid_q[recover_keep_rob_i] &&
                (rob_age_distance(ROB_IDX_WIDTH'(recover_keep_rob_i),
                                  rob_head_q) <= recover_branch_age)) begin
                recover_rob_keep_vec[recover_keep_rob_i] = 1'b1;
                recover_rob_keep_count =
                    recover_rob_keep_count + ROB_COUNT_WIDTH'(1);
            end
        end

        for (recover_keep_lq_i = 0; recover_keep_lq_i < LQ_DEPTH;
             recover_keep_lq_i = recover_keep_lq_i + 1) begin
            if (lq_valid_q[recover_keep_lq_i] &&
                (rob_age_distance(lq_rob_id_q[recover_keep_lq_i],
                                  rob_head_q) <= recover_branch_age)) begin
                recover_lq_keep_vec[recover_keep_lq_i] = 1'b1;
                recover_lq_keep_count =
                    recover_lq_keep_count + LQ_COUNT_WIDTH'(1);
            end
        end

        for (recover_keep_sq_i = 0; recover_keep_sq_i < SQ_DEPTH;
             recover_keep_sq_i = recover_keep_sq_i + 1) begin
            if (sq_valid_q[recover_keep_sq_i] &&
                (rob_age_distance(sq_rob_id_q[recover_keep_sq_i],
                                  rob_head_q) <= recover_branch_age)) begin
                recover_sq_keep_vec[recover_keep_sq_i] = 1'b1;
                recover_sq_keep_count =
                    recover_sq_keep_count + SQ_COUNT_WIDTH'(1);
            end
        end

        for (recover_keep_iq_i = 0; recover_keep_iq_i < IQ_DEPTH;
             recover_keep_iq_i = recover_keep_iq_i + 1) begin
            if (iq_valid_q[recover_keep_iq_i] &&
                (rob_age_distance(iq_rob_id_q[recover_keep_iq_i],
                                  rob_head_q) < recover_branch_age)) begin
                recover_iq_keep_vec[recover_keep_iq_i] = 1'b1;
                recover_iq_keep_count =
                    recover_iq_keep_count + IQ_COUNT_WIDTH'(1);
            end
        end
    end

    always_comb begin
        recover_owned_vec = {PHYS_REGS{1'b0}};
        recover_owned_vec[ZERO_PHYS] = 1'b1;
        recover_free_count = {PHYS_COUNT_WIDTH{1'b0}};

        for (recover_phys_i = 0; recover_phys_i < PHYS_REGS;
             recover_phys_i = recover_phys_i + 1) begin
            recover_free_list[recover_phys_i] = ZERO_PHYS;
        end

        for (recover_arch_i = 0; recover_arch_i < `REG_NUM;
             recover_arch_i = recover_arch_i + 1) begin
            recover_owned_vec[
                br_ckpt_rat_q[br_recover_idx][recover_arch_i]
            ] = 1'b1;
        end

        for (recover_owned_rob_i = 0; recover_owned_rob_i < ROB_DEPTH;
             recover_owned_rob_i = recover_owned_rob_i + 1) begin
            if (recover_rob_keep_vec[recover_owned_rob_i] &&
                rob_rd_we_q[recover_owned_rob_i] &&
                (rob_rd_arch_q[recover_owned_rob_i] != `ZeroReg) &&
                (rob_old_rd_phys_q[recover_owned_rob_i] != ZERO_PHYS)) begin
                recover_owned_vec[
                    rob_old_rd_phys_q[recover_owned_rob_i]
                ] = 1'b1;
            end
        end

        for (recover_phys_i = 1; recover_phys_i < PHYS_REGS;
             recover_phys_i = recover_phys_i + 1) begin
            if (!recover_owned_vec[recover_phys_i]) begin
                recover_free_list[
                    recover_free_count[PHYS_IDX_WIDTH-1:0]
                ] = recover_phys_i[PHYS_IDX_WIDTH-1:0];
                recover_free_count =
                    recover_free_count + PHYS_COUNT_WIDTH'(1);
            end
        end
    end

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
    wire uop0_pair_supported =
        uop0_is_alu || uop0_is_mem || uop0_is_mul || uop0_is_branch;
    wire uop1_pair_supported =
        uop1_is_alu || uop1_is_mem || uop1_is_mul || uop1_is_branch;
    wire pair_supported =
        uop0_pair_supported && uop1_pair_supported &&
        !(uop0_is_branch && uop1_is_branch) &&
        !uop0_is_csr_sys && !uop1_is_csr_sys &&
        !uop0_illegal_i && !uop1_illegal_i;
    wire uop0_control_blocks_pair =
        uop0_is_branch || uop0_is_csr_sys || uop0_illegal_i;
    // Rename can enqueue same-cycle RAW pairs by tagging uop1 with uop0's
    // freshly allocated physical register; wakeup/select will delay issue.
    wire uop0_control_pair_ok =
        !uop0_control_blocks_pair ||
        (uop0_is_branch && (uop1_is_alu || uop1_is_mem || uop1_is_mul));
    wire pair_safe =
        uop0_live && uop1_live && pair_supported &&
        uop0_control_pair_ok &&
        !uop1_waw_on_uop0;

    logic [PHYS_IDX_WIDTH-1:0] free0_preg;
    logic [PHYS_IDX_WIDTH-1:0] free1_preg;
    logic free0_found;
    logic free1_found;
    wire [PHYS_IDX_WIDTH-1:0] free_head_plus1 = phys_inc(free_head_q);

    always_comb begin
        free0_found = free_count_q >= PHYS_COUNT_WIDTH'(1);
        free1_found = free_count_q >= PHYS_COUNT_WIDTH'(2);
        free0_preg = free0_found ? free_list_q[free_head_q] : ZERO_PHYS;
        free1_preg = free1_found ? free_list_q[free_head_plus1] : ZERO_PHYS;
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
    logic [BR_CKPT_COUNT_WIDTH-1:0] br_ckpt_valid_count;
    integer br_count_i;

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

    always_comb begin
        br_ckpt_valid_count = {BR_CKPT_COUNT_WIDTH{1'b0}};

        for (br_count_i = 0; br_count_i < BR_CKPT_DEPTH;
             br_count_i = br_count_i + 1) begin
            if (br_ckpt_valid_q[br_count_i]) begin
                br_ckpt_valid_count =
                    br_ckpt_valid_count + BR_CKPT_COUNT_WIDTH'(1);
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
    wire recover_store_pending_keep = branch_recover_fire && store_pending_q;
    logic br_recover_iq_has_branch;
    logic [BR_CKPT_COUNT_WIDTH-1:0] br_ckpt_recover_keep_count;
    integer br_keep_i;
    integer br_iq_i;

    always_comb begin
        br_recover_iq_has_branch = 1'b0;
        br_ckpt_recover_keep_count = {BR_CKPT_COUNT_WIDTH{1'b0}};

        for (br_keep_i = 0; br_keep_i < BR_CKPT_DEPTH; br_keep_i = br_keep_i + 1) begin
            if (br_ckpt_valid_q[br_keep_i] &&
                (rob_age_distance(br_ckpt_rob_id_q[br_keep_i], rob_head_q) <
                 rob_age_distance(branch_recover_rob_id_i, rob_head_q))) begin
                br_ckpt_recover_keep_count =
                    br_ckpt_recover_keep_count + BR_CKPT_COUNT_WIDTH'(1);
            end
        end

        for (br_iq_i = 0; br_iq_i < IQ_DEPTH; br_iq_i = br_iq_i + 1) begin
            if (br_ckpt_iq_valid_q[br_recover_idx][br_iq_i] &&
                (iq_rob_id_q[br_iq_i] == branch_recover_rob_id_i)) begin
                br_recover_iq_has_branch = 1'b1;
            end
        end
    end

    wire [IQ_COUNT_WIDTH-1:0] br_recover_iq_count =
        br_recover_iq_has_branch &&
        (br_ckpt_iq_count_q[br_recover_idx] != {IQ_COUNT_WIDTH{1'b0}}) ?
        (br_ckpt_iq_count_q[br_recover_idx] - IQ_COUNT_WIDTH'(1)) :
        br_ckpt_iq_count_q[br_recover_idx];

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
    wire uop0_src1_wakeup2 =
        complete2_valid_i && complete2_rd_we_i &&
        (complete2_rd_phys_i == uop0_src1_phys);
    wire uop0_src1_wakeup3 =
        complete3_valid_i && complete3_rd_we_i &&
        (complete3_rd_phys_i == uop0_src1_phys);
    wire uop0_src2_wakeup0 =
        complete0_valid_i && complete0_rd_we_i &&
        (complete0_rd_phys_i == uop0_src2_phys);
    wire uop0_src2_wakeup1 =
        complete1_valid_i && complete1_rd_we_i &&
        (complete1_rd_phys_i == uop0_src2_phys);
    wire uop0_src2_wakeup2 =
        complete2_valid_i && complete2_rd_we_i &&
        (complete2_rd_phys_i == uop0_src2_phys);
    wire uop0_src2_wakeup3 =
        complete3_valid_i && complete3_rd_we_i &&
        (complete3_rd_phys_i == uop0_src2_phys);
    wire uop1_src1_wakeup0 =
        complete0_valid_i && complete0_rd_we_i &&
        (complete0_rd_phys_i == uop1_src1_phys);
    wire uop1_src1_wakeup1 =
        complete1_valid_i && complete1_rd_we_i &&
        (complete1_rd_phys_i == uop1_src1_phys);
    wire uop1_src1_wakeup2 =
        complete2_valid_i && complete2_rd_we_i &&
        (complete2_rd_phys_i == uop1_src1_phys);
    wire uop1_src1_wakeup3 =
        complete3_valid_i && complete3_rd_we_i &&
        (complete3_rd_phys_i == uop1_src1_phys);
    wire uop1_src2_wakeup0 =
        complete0_valid_i && complete0_rd_we_i &&
        (complete0_rd_phys_i == uop1_src2_phys);
    wire uop1_src2_wakeup1 =
        complete1_valid_i && complete1_rd_we_i &&
        (complete1_rd_phys_i == uop1_src2_phys);
    wire uop1_src2_wakeup2 =
        complete2_valid_i && complete2_rd_we_i &&
        (complete2_rd_phys_i == uop1_src2_phys);
    wire uop1_src2_wakeup3 =
        complete3_valid_i && complete3_rd_we_i &&
        (complete3_rd_phys_i == uop1_src2_phys);
    wire uop0_src1_wakeup =
        uop0_src1_wakeup0 || uop0_src1_wakeup1 ||
        uop0_src1_wakeup2 || uop0_src1_wakeup3;
    wire uop0_src2_wakeup =
        uop0_src2_wakeup0 || uop0_src2_wakeup1 ||
        uop0_src2_wakeup2 || uop0_src2_wakeup3;
    wire uop1_src1_wakeup =
        uop1_src1_wakeup0 || uop1_src1_wakeup1 ||
        uop1_src1_wakeup2 || uop1_src1_wakeup3;
    wire uop1_src2_wakeup =
        uop1_src2_wakeup0 || uop1_src2_wakeup1 ||
        uop1_src2_wakeup2 || uop1_src2_wakeup3;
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
        uop0_src1_wakeup2 ? complete2_data_i :
        uop0_src1_wakeup3 ? complete3_data_i :
        prf_data_q[uop0_src1_phys];
    wire [`REG_DATA_WIDTH-1:0] uop0_src2_data =
        (!uop0_rs2_re_i || (uop0_rs2_i == `ZeroReg)) ? `REG_DATA_WIDTH'b0 :
        uop0_src2_wakeup0 ? complete0_data_i :
        uop0_src2_wakeup1 ? complete1_data_i :
        uop0_src2_wakeup2 ? complete2_data_i :
        uop0_src2_wakeup3 ? complete3_data_i :
        prf_data_q[uop0_src2_phys];
    wire [`REG_DATA_WIDTH-1:0] uop1_src1_data =
        (!uop1_rs1_re_i || (uop1_rs1_i == `ZeroReg)) ? `REG_DATA_WIDTH'b0 :
        uop1_src1_wakeup0 ? complete0_data_i :
        uop1_src1_wakeup1 ? complete1_data_i :
        uop1_src1_wakeup2 ? complete2_data_i :
        uop1_src1_wakeup3 ? complete3_data_i :
        prf_data_q[uop1_src1_phys];
    wire [`REG_DATA_WIDTH-1:0] uop1_src2_data =
        (!uop1_rs2_re_i || (uop1_rs2_i == `ZeroReg)) ? `REG_DATA_WIDTH'b0 :
        uop1_src2_wakeup0 ? complete0_data_i :
        uop1_src2_wakeup1 ? complete1_data_i :
        uop1_src2_wakeup2 ? complete2_data_i :
        uop1_src2_wakeup3 ? complete3_data_i :
        prf_data_q[uop1_src2_phys];
    wire commit0_base_pre =
        (rob_count_q != {ROB_COUNT_WIDTH{1'b0}}) &&
        rob_valid_q[rob_head_q] && rob_ready_q[rob_head_q] &&
        !rob_exception_q[rob_head_q];
    wire commit0_store_head_pre =
        commit0_base_pre && rob_is_store_q[rob_head_q];
    logic store_drain_has_older_branch;
    integer store_drain_br_i;

    always_comb begin
        store_drain_has_older_branch = 1'b0;

        for (store_drain_br_i = 0; store_drain_br_i < BR_CKPT_DEPTH;
             store_drain_br_i = store_drain_br_i + 1) begin
            if (br_ckpt_valid_q[store_drain_br_i] &&
                (rob_age_distance(br_ckpt_rob_id_q[store_drain_br_i],
                                  rob_head_q) <
                 rob_age_distance(sq_rob_id_q[sq_head_q], rob_head_q))) begin
                store_drain_has_older_branch = 1'b1;
            end
        end
    end

    wire store_drain_valid_pre =
        sq_valid_q[sq_head_q] &&
        sq_addr_valid_q[sq_head_q] &&
        sq_payload_valid_q[sq_head_q] &&
        !store_drain_has_older_branch &&
        !store_pending_q &&
        !rob_ready_q[sq_rob_id_q[sq_head_q]];
    wire store_drain_fire =
        store_drain_valid_pre && store_drain_ready_i;
    wire commit0_pre =
        commit0_base_pre;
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
    wire [1:0] enq_count = {1'b0, enq0_fire} + {1'b0, enq1_fire};
    wire [1:0] commit_count = {1'b0, commit0_pre} + {1'b0, commit1_pre};
    wire alloc0_phys_fire = enq0_fire && uop0_rd_real;
    wire alloc1_phys_fire = enq1_fire && uop1_rd_real;
    wire [1:0] phys_alloc_count =
        {1'b0, alloc0_phys_fire} + {1'b0, alloc1_phys_fire};
    wire commit0_free_phys =
        commit0_pre && rob_rd_we_q[rob_head_q] &&
        (rob_rd_arch_q[rob_head_q] != `ZeroReg) &&
        (rob_old_rd_phys_q[rob_head_q] != ZERO_PHYS);
    wire commit1_free_phys =
        commit1_pre && rob_rd_we_q[rob_head_plus1] &&
        (rob_rd_arch_q[rob_head_plus1] != `ZeroReg) &&
        (rob_old_rd_phys_q[rob_head_plus1] != ZERO_PHYS);
    wire [1:0] phys_free_push_count =
        {1'b0, commit0_free_phys} + {1'b0, commit1_free_phys};
    wire [PHYS_IDX_WIDTH-1:0] commit_push0_phys =
        commit0_free_phys ? rob_old_rd_phys_q[rob_head_q] :
        rob_old_rd_phys_q[rob_head_plus1];
    wire [PHYS_IDX_WIDTH-1:0] commit_push1_phys =
        rob_old_rd_phys_q[rob_head_plus1];
    wire commit_push0_valid = commit0_free_phys || commit1_free_phys;
    wire commit_push1_valid = commit0_free_phys && commit1_free_phys;
    wire [PHYS_IDX_WIDTH-1:0] free_head_plus2 = phys_inc(free_head_plus1);
    wire [PHYS_IDX_WIDTH-1:0] free_tail_plus1 = phys_inc(free_tail_q);
    wire [PHYS_IDX_WIDTH-1:0] free_tail_plus2 = phys_inc(free_tail_plus1);
    wire [PHYS_IDX_WIDTH-1:0] free_head_after_alloc =
        (phys_alloc_count == 2'd2) ? free_head_plus2 :
        (phys_alloc_count == 2'd1) ? free_head_plus1 :
        free_head_q;
    wire [PHYS_IDX_WIDTH-1:0] free_tail_after_push =
        (phys_free_push_count == 2'd2) ? free_tail_plus2 :
        (phys_free_push_count == 2'd1) ? free_tail_plus1 :
        free_tail_q;
    wire [PHYS_COUNT_WIDTH-1:0] free_count_after_update =
        free_count_q +
        PHYS_COUNT_WIDTH'(phys_free_push_count) -
        PHYS_COUNT_WIDTH'(phys_alloc_count);
    wire enq_branch_ckpt_fire =
        (enq0_fire && uop0_is_branch) ||
        (enq1_fire && uop1_is_branch);
    wire enq_branch_is_uop1 = enq1_fire && uop1_is_branch;
    wire [ROB_IDX_WIDTH-1:0] enq_branch_rob_id =
        enq_branch_is_uop1 ? rob_tail_plus1 : rob_tail_q;
    wire [ROB_IDX_WIDTH-1:0] enq_branch_rob_tail =
        enq_branch_is_uop1 ? rob_inc(rob_tail_plus1) : rob_tail_plus1;
    wire [`ALKAID_RAS_IDX_BITS-1:0] enq_branch_ras_sp =
        enq_branch_is_uop1 ? uop1_ras_sp_i : uop0_ras_sp_i;
    wire [`ALKAID_RAS_COUNT_BITS-1:0] enq_branch_ras_count =
        enq_branch_is_uop1 ? uop1_ras_count_i : uop0_ras_count_i;
    wire [1:0] enq_branch_count =
        enq_branch_is_uop1 ? 2'd2 : 2'd1;
    wire [1:0] enq_branch_phys_alloc_count =
        enq_branch_is_uop1 ? phys_alloc_count :
        {1'b0, alloc0_phys_fire};
    wire [PHYS_IDX_WIDTH-1:0] free_head_after_branch_alloc =
        (enq_branch_phys_alloc_count == 2'd2) ? free_head_plus2 :
        (enq_branch_phys_alloc_count == 2'd1) ? free_head_plus1 :
        free_head_q;
    wire [PHYS_COUNT_WIDTH-1:0] enq_branch_free_count =
        free_count_q +
        PHYS_COUNT_WIDTH'(phys_free_push_count) -
        PHYS_COUNT_WIDTH'(enq_branch_phys_alloc_count);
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
    wire [1:0] enq_branch_lq_enq_count =
        {1'b0, lq_enq0_fire} +
        {1'b0, (enq_branch_is_uop1 && lq_enq1_fire)};
    wire [1:0] enq_branch_sq_enq_count =
        {1'b0, sq_enq0_fire} +
        {1'b0, (enq_branch_is_uop1 && sq_enq1_fire)};
    wire [LQ_IDX_WIDTH-1:0] enq_branch_lq_tail =
        (enq_branch_lq_enq_count == 2'd2) ? lq_tail_plus2 :
        (enq_branch_lq_enq_count == 2'd1) ? lq_tail_plus1 :
        lq_tail_q;
    wire [SQ_IDX_WIDTH-1:0] enq_branch_sq_tail =
        (enq_branch_sq_enq_count == 2'd2) ? sq_tail_plus2 :
        (enq_branch_sq_enq_count == 2'd1) ? sq_tail_plus1 :
        sq_tail_q;
    wire [SQ_IDX_WIDTH-1:0] uop0_sq_idx = sq_tail_q;
    wire [SQ_IDX_WIDTH-1:0] uop1_sq_idx =
        sq_enq0_fire ? sq_tail_plus1 : sq_tail_q;
    wire [`BUS_ADDR_WIDTH-1:0] uop0_store_addr =
        mem_eff_addr(uop0_src1_data, uop0_dec_imm_i);
    wire [BUS_BYTES-1:0] uop0_store_mask =
        mem_access_mask(uop0_dec_info_bus_i, uop0_store_addr);
    wire [`BUS_ADDR_WIDTH-1:0] uop1_store_addr =
        mem_eff_addr(uop1_src1_data, uop1_dec_imm_i);
    wire [BUS_BYTES-1:0] uop1_store_mask =
        mem_access_mask(uop1_dec_info_bus_i, uop1_store_addr);

    logic [IQ_DEPTH-1:0] iq_older_valid_vec;
    logic [IQ_DEPTH-1:0] iq_older_barrier_vec;
    logic [IQ_DEPTH-1:0] iq_older_branch_vec;
    logic [IQ_DEPTH-1:0] iq_load_older_store_vec;
    logic [IQ_DEPTH-1:0] iq_load_forward_vec;
    logic [`REG_DATA_WIDTH-1:0] iq_load_forward_data_vec [0:IQ_DEPTH-1];
    logic [ROB_COUNT_WIDTH-1:0] iq_age_distance_vec [0:IQ_DEPTH-1];
    logic [ROB_COUNT_WIDTH-1:0] sq_age_distance_vec [0:SQ_DEPTH-1];
    logic [`BUS_ADDR_WIDTH-1:0] iq_load_addr_vec [0:IQ_DEPTH-1];
    logic [BUS_BYTES-1:0] iq_load_mask_vec [0:IQ_DEPTH-1];
    logic [IQ_DEPTH-1:0] iq_load_cross_vec;
    logic iq_oldest_valid_found;
    logic iq_oldest_barrier_found;
    logic iq_oldest_branch_found;
    logic [ROB_COUNT_WIDTH-1:0] iq_oldest_valid_age;
    logic [ROB_COUNT_WIDTH-1:0] iq_oldest_barrier_age;
    logic [ROB_COUNT_WIDTH-1:0] iq_oldest_branch_age;
    logic load_forward_candidate_found;
    logic load_forward_blocked;
    logic [ROB_COUNT_WIDTH-1:0] load_forward_candidate_age;
    logic [`REG_DATA_WIDTH-1:0] load_forward_candidate_data;
    logic sq_load_older;
    logic sq_load_unknown;
    logic sq_load_overlap;
    logic sq_load_exact;
    integer iq_age_i;
    integer sq_age_i;

    always_comb begin
        iq_older_valid_vec = {IQ_DEPTH{1'b0}};
        iq_older_barrier_vec = {IQ_DEPTH{1'b0}};
        iq_older_branch_vec = {IQ_DEPTH{1'b0}};
        iq_load_older_store_vec = {IQ_DEPTH{1'b0}};
        iq_load_forward_vec = {IQ_DEPTH{1'b0}};
        iq_oldest_valid_found = 1'b0;
        iq_oldest_barrier_found = 1'b0;
        iq_oldest_branch_found = 1'b0;
        iq_oldest_valid_age = {ROB_COUNT_WIDTH{1'b1}};
        iq_oldest_barrier_age = {ROB_COUNT_WIDTH{1'b1}};
        iq_oldest_branch_age = {ROB_COUNT_WIDTH{1'b1}};
        load_forward_candidate_found = 1'b0;
        load_forward_blocked = 1'b0;
        load_forward_candidate_age = {ROB_COUNT_WIDTH{1'b0}};
        load_forward_candidate_data = {`REG_DATA_WIDTH{1'b0}};
        sq_load_older = 1'b0;
        sq_load_unknown = 1'b0;
        sq_load_overlap = 1'b0;
        sq_load_exact = 1'b0;

        for (sq_age_i = 0; sq_age_i < SQ_DEPTH; sq_age_i = sq_age_i + 1) begin
            sq_age_distance_vec[sq_age_i] =
                rob_age_distance(sq_rob_id_q[sq_age_i], rob_head_q);
        end

        for (iq_age_i = 0; iq_age_i < IQ_DEPTH; iq_age_i = iq_age_i + 1) begin
            iq_age_distance_vec[iq_age_i] =
                rob_age_distance(iq_rob_id_q[iq_age_i], rob_head_q);
            iq_load_addr_vec[iq_age_i] =
                mem_eff_addr(preg_wakeup_data(iq_src1_preg_q[iq_age_i],
                                               iq_src1_data_q[iq_age_i]),
                             iq_dec_imm_q[iq_age_i]);
            iq_load_mask_vec[iq_age_i] =
                mem_access_mask(iq_dec_info_q[iq_age_i],
                                iq_load_addr_vec[iq_age_i]);
            iq_load_cross_vec[iq_age_i] =
                mem_access_cross(iq_dec_info_q[iq_age_i],
                                 iq_load_addr_vec[iq_age_i]);
            iq_load_forward_data_vec[iq_age_i] = {`REG_DATA_WIDTH{1'b0}};

            if (iq_valid_q[iq_age_i]) begin
                if (!iq_oldest_valid_found ||
                    (iq_age_distance_vec[iq_age_i] < iq_oldest_valid_age)) begin
                    iq_oldest_valid_found = 1'b1;
                    iq_oldest_valid_age = iq_age_distance_vec[iq_age_i];
                end

                if ((iq_kind_q[iq_age_i] == UOP_KIND_CSR_SYS) &&
                    (!iq_oldest_barrier_found ||
                     (iq_age_distance_vec[iq_age_i] < iq_oldest_barrier_age))) begin
                    iq_oldest_barrier_found = 1'b1;
                    iq_oldest_barrier_age = iq_age_distance_vec[iq_age_i];
                end

                if ((iq_kind_q[iq_age_i] == UOP_KIND_BRANCH) &&
                    (!iq_oldest_branch_found ||
                     (iq_age_distance_vec[iq_age_i] < iq_oldest_branch_age))) begin
                    iq_oldest_branch_found = 1'b1;
                    iq_oldest_branch_age = iq_age_distance_vec[iq_age_i];
                end
            end
        end

        for (iq_age_i = 0; iq_age_i < IQ_DEPTH; iq_age_i = iq_age_i + 1) begin
            if (iq_valid_q[iq_age_i]) begin
                iq_older_valid_vec[iq_age_i] =
                    iq_oldest_valid_found &&
                    (iq_oldest_valid_age < iq_age_distance_vec[iq_age_i]);
                iq_older_barrier_vec[iq_age_i] =
                    iq_oldest_barrier_found &&
                    (iq_oldest_barrier_age < iq_age_distance_vec[iq_age_i]);
                iq_older_branch_vec[iq_age_i] =
                    iq_oldest_branch_found &&
                    (iq_oldest_branch_age < iq_age_distance_vec[iq_age_i]);

                if (iq_kind_q[iq_age_i] == UOP_KIND_LOAD) begin
                    load_forward_candidate_found = 1'b0;
                    load_forward_candidate_age = {ROB_COUNT_WIDTH{1'b0}};
                    load_forward_candidate_data = {`REG_DATA_WIDTH{1'b0}};

                    for (sq_age_i = 0; sq_age_i < SQ_DEPTH; sq_age_i = sq_age_i + 1) begin
                        sq_load_older =
                            sq_valid_q[sq_age_i] &&
                            (sq_age_distance_vec[sq_age_i] <
                             iq_age_distance_vec[iq_age_i]);
                        sq_load_exact =
                            sq_load_older &&
                            sq_addr_valid_q[sq_age_i] &&
                            sq_payload_valid_q[sq_age_i] &&
                            !iq_load_cross_vec[iq_age_i] &&
                            !mem_access_cross(sq_dec_info_q[sq_age_i],
                                              sq_addr_q[sq_age_i]) &&
                            mem_access_exact(iq_load_addr_vec[iq_age_i],
                                             iq_load_mask_vec[iq_age_i],
                                             sq_addr_q[sq_age_i],
                                             sq_mask_q[sq_age_i]);

                        if (sq_load_exact &&
                            (!load_forward_candidate_found ||
                             (load_forward_candidate_age <
                              sq_age_distance_vec[sq_age_i]))) begin
                            load_forward_candidate_found = 1'b1;
                            load_forward_candidate_age =
                                sq_age_distance_vec[sq_age_i];
                            load_forward_candidate_data =
                                load_forward_data(iq_dec_info_q[iq_age_i],
                                                  sq_src2_data_q[sq_age_i]);
                        end
                    end

                    load_forward_blocked = 1'b0;
                    for (sq_age_i = 0; sq_age_i < SQ_DEPTH; sq_age_i = sq_age_i + 1) begin
                        sq_load_older =
                            sq_valid_q[sq_age_i] &&
                            (sq_age_distance_vec[sq_age_i] <
                             iq_age_distance_vec[iq_age_i]) &&
                            (!load_forward_candidate_found ||
                             (load_forward_candidate_age <
                              sq_age_distance_vec[sq_age_i]));
                        sq_load_unknown =
                            sq_load_older &&
                            (!sq_addr_valid_q[sq_age_i] ||
                             iq_load_cross_vec[iq_age_i] ||
                             mem_access_cross(sq_dec_info_q[sq_age_i],
                                              sq_addr_q[sq_age_i]));
                        sq_load_overlap =
                            sq_load_older &&
                            !sq_load_unknown &&
                            mem_access_overlap(iq_load_addr_vec[iq_age_i],
                                               iq_load_mask_vec[iq_age_i],
                                               sq_addr_q[sq_age_i],
                                               sq_mask_q[sq_age_i]);
                        sq_load_exact =
                            sq_load_overlap &&
                            sq_payload_valid_q[sq_age_i] &&
                            mem_access_exact(iq_load_addr_vec[iq_age_i],
                                             iq_load_mask_vec[iq_age_i],
                                             sq_addr_q[sq_age_i],
                                             sq_mask_q[sq_age_i]);

                        if (sq_load_unknown ||
                            (sq_load_overlap && !sq_load_exact)) begin
                            load_forward_blocked = 1'b1;
                        end
                    end

                    if (load_forward_candidate_found &&
                        !load_forward_blocked) begin
                        iq_load_forward_vec[iq_age_i] = 1'b1;
                        iq_load_forward_data_vec[iq_age_i] =
                            load_forward_candidate_data;
                    end else begin
                        for (sq_age_i = 0; sq_age_i < SQ_DEPTH; sq_age_i = sq_age_i + 1) begin
                            if (sq_valid_q[sq_age_i] &&
                                (sq_age_distance_vec[sq_age_i] <
                                 iq_age_distance_vec[iq_age_i])) begin
                                if (!sq_addr_valid_q[sq_age_i] ||
                                    iq_load_cross_vec[iq_age_i] ||
                                    mem_access_cross(sq_dec_info_q[sq_age_i],
                                                     sq_addr_q[sq_age_i]) ||
                                    mem_access_overlap(iq_load_addr_vec[iq_age_i],
                                                       iq_load_mask_vec[iq_age_i],
                                                       sq_addr_q[sq_age_i],
                                                       sq_mask_q[sq_age_i])) begin
                                    iq_load_older_store_vec[iq_age_i] = 1'b1;
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    logic [IQ_DEPTH-1:0] iq_ready_vec;
    genvar iq_ready_i;
    generate
        for (iq_ready_i = 0; iq_ready_i < IQ_DEPTH; iq_ready_i = iq_ready_i + 1) begin : iq_ready_gen
            wire src1_ready_for_issue =
                iq_src1_ready_q[iq_ready_i] ||
                preg_wakeup_now(iq_src1_preg_q[iq_ready_i]);
            wire src2_ready_for_issue =
                iq_src2_ready_q[iq_ready_i] ||
                preg_wakeup_now(iq_src2_preg_q[iq_ready_i]);
            assign iq_ready_vec[iq_ready_i] =
                iq_valid_q[iq_ready_i] &&
                (!control_pending_q ||
                 (control_pending_branch &&
                  ((iq_kind_q[iq_ready_i] == UOP_KIND_ALU) ||
                   (iq_kind_q[iq_ready_i] == UOP_KIND_BRANCH) ||
                   (iq_kind_q[iq_ready_i] == UOP_KIND_STORE) ||
                   (iq_kind_q[iq_ready_i] == UOP_KIND_MUL) ||
                   ((iq_kind_q[iq_ready_i] == UOP_KIND_LOAD) &&
                    iq_load_dtcM_safe_q[iq_ready_i])))) &&
                ((iq_kind_q[iq_ready_i] != UOP_KIND_LOAD) ||
                 !iq_load_older_store_vec[iq_ready_i]) &&
                src1_ready_for_issue &&
                src2_ready_for_issue &&
                (iq_pipe_mask_q[iq_ready_i] != 2'b00) &&
                !iq_older_barrier_vec[iq_ready_i] &&
                (!iq_older_branch_vec[iq_ready_i] ||
                 (iq_kind_q[iq_ready_i] == UOP_KIND_ALU) ||
                 (iq_kind_q[iq_ready_i] == UOP_KIND_BRANCH) ||
                 (iq_kind_q[iq_ready_i] == UOP_KIND_STORE) ||
                 (iq_kind_q[iq_ready_i] == UOP_KIND_MUL) ||
                 ((iq_kind_q[iq_ready_i] == UOP_KIND_LOAD) &&
                  iq_load_dtcM_safe_q[iq_ready_i])) &&
                ((iq_kind_q[iq_ready_i] != UOP_KIND_CSR_SYS) ||
                 (iq_rob_id_q[iq_ready_i] == rob_head_q));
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
            issue0_candidate_age = iq_age_distance_vec[issue0_i];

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
    wire issue0_control_barrier =
        issue0_found &&
        ((iq_kind_q[issue0_idx] == UOP_KIND_BRANCH) ||
         (iq_kind_q[issue0_idx] == UOP_KIND_CSR_SYS));
    wire issue0_branch_barrier =
        issue0_found && (iq_kind_q[issue0_idx] == UOP_KIND_BRANCH);
    wire issue0_reserves_issue_slot =
        issue0_found && issue0_ready_i;
    wire issue1_pipe0_only =
        !issue0_ready_i && issue1_ready_i;

    logic issue1_found;
    logic [IQ_IDX_WIDTH-1:0] issue1_idx;
    logic [ROB_COUNT_WIDTH-1:0] issue1_age;
    logic [ROB_COUNT_WIDTH-1:0] issue1_candidate_age;
    logic issue1_use_ex1;
    logic issue1_candidate_use_ex1;
    logic issue1_resource_ok;
    logic issue1_candidate_lane_supported;
    integer issue1_i;

    always_comb begin
        issue1_found = 1'b0;
        issue1_idx = {IQ_IDX_WIDTH{1'b0}};
        issue1_age = {ROB_COUNT_WIDTH{1'b1}};
        issue1_use_ex1 = 1'b0;

        for (issue1_i = 0; issue1_i < IQ_DEPTH; issue1_i = issue1_i + 1) begin
            issue1_candidate_use_ex1 = 1'b0;
            issue1_resource_ok = 1'b0;
            issue1_candidate_age = iq_age_distance_vec[issue1_i];
                issue1_candidate_lane_supported =
	                (iq_kind_q[issue1_i] == UOP_KIND_ALU) ||
	                (iq_kind_q[issue1_i] == UOP_KIND_LOAD) ||
	                (iq_kind_q[issue1_i] == UOP_KIND_STORE) ||
	                (iq_kind_q[issue1_i] == UOP_KIND_MUL) ||
	                ((iq_kind_q[issue1_i] == UOP_KIND_BRANCH) &&
	                 branch_lane1_supported(iq_dec_info_q[issue1_i]));

            if (iq_ready_vec[issue1_i] &&
                issue1_candidate_lane_supported &&
                (!issue0_control_barrier ||
                 (issue0_branch_barrier &&
	                  ((iq_kind_q[issue1_i] == UOP_KIND_ALU) ||
	                   (iq_kind_q[issue1_i] == UOP_KIND_STORE) ||
	                   (iq_kind_q[issue1_i] == UOP_KIND_MUL) ||
	                   ((iq_kind_q[issue1_i] == UOP_KIND_LOAD) &&
	                    iq_load_dtcM_safe_q[issue1_i])))) &&
                (!issue0_reserves_issue_slot ||
                 (issue1_i[IQ_IDX_WIDTH-1:0] != issue0_idx))) begin
                if (issue1_pipe0_only) begin
                    issue1_resource_ok = iq_pipe_mask_q[issue1_i][0];
                    issue1_candidate_use_ex1 = 1'b0;
                end else if (issue0_reserves_issue_slot &&
                             issue0_use_ex1) begin
                    issue1_resource_ok = iq_pipe_mask_q[issue1_i][0];
                    issue1_candidate_use_ex1 = 1'b0;
                end else begin
                    issue1_resource_ok = iq_pipe_mask_q[issue1_i][1];
                    issue1_candidate_use_ex1 = 1'b1;
                end
            end

            if (iq_ready_vec[issue1_i] &&
                issue1_candidate_lane_supported &&
                (!issue0_control_barrier ||
                 (issue0_branch_barrier &&
	                  ((iq_kind_q[issue1_i] == UOP_KIND_ALU) ||
	                   (iq_kind_q[issue1_i] == UOP_KIND_STORE) ||
	                   (iq_kind_q[issue1_i] == UOP_KIND_MUL) ||
	                   ((iq_kind_q[issue1_i] == UOP_KIND_LOAD) &&
	                    iq_load_dtcM_safe_q[issue1_i])))) &&
                issue1_resource_ok &&
                (!issue0_reserves_issue_slot ||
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
    wire issue0_no_dst = issue0_fire && !iq_dst_we_q[issue0_idx];
    wire issue1_no_dst = issue1_fire && !iq_dst_we_q[issue1_idx];
    wire issue0_control_fire =
        issue0_fire &&
        ((iq_kind_q[issue0_idx] == UOP_KIND_BRANCH) ||
         (iq_kind_q[issue0_idx] == UOP_KIND_CSR_SYS));
    wire issue1_control_fire =
        issue1_fire &&
        ((iq_kind_q[issue1_idx] == UOP_KIND_BRANCH) ||
         (iq_kind_q[issue1_idx] == UOP_KIND_CSR_SYS));
    wire issue0_store_no_dst =
        issue0_no_dst && (iq_kind_q[issue0_idx] == UOP_KIND_STORE);
    wire issue1_store_no_dst =
        issue1_no_dst && (iq_kind_q[issue1_idx] == UOP_KIND_STORE);
    wire issue0_ordered_no_dst =
        issue0_no_dst && issue0_control_fire;
    wire issue1_ordered_no_dst =
        issue1_no_dst && issue1_control_fire;
    wire issue_control_barrier_fire =
        issue0_control_fire || issue1_control_fire;
    wire [ROB_IDX_WIDTH-1:0] issue_control_barrier_rob =
        issue0_control_fire ? iq_rob_id_q[issue0_idx] :
        iq_rob_id_q[issue1_idx];
    wire complete0_branch_ckpt_clear =
        complete0_valid_i &&
        (rob_kind_q[complete0_rob_id_i] == UOP_KIND_BRANCH);
    wire complete1_branch_ckpt_clear =
        complete1_valid_i &&
        (rob_kind_q[complete1_rob_id_i] == UOP_KIND_BRANCH);
    wire complete2_branch_ckpt_clear =
        complete2_valid_i &&
        (rob_kind_q[complete2_rob_id_i] == UOP_KIND_BRANCH);
    wire complete3_branch_ckpt_clear =
        complete3_valid_i &&
        (rob_kind_q[complete3_rob_id_i] == UOP_KIND_BRANCH);
    wire nodst_complete0_branch_q =
        nodst_complete0_valid_q &&
        (rob_kind_q[nodst_complete0_rob_q] == UOP_KIND_BRANCH);
    wire nodst_complete1_branch_q =
        nodst_complete1_valid_q &&
        (rob_kind_q[nodst_complete1_rob_q] == UOP_KIND_BRANCH);
    wire nodst_complete0_branch_qq =
        nodst_complete0_valid_qq &&
        (rob_kind_q[nodst_complete0_rob_qq] == UOP_KIND_BRANCH);
    wire nodst_complete1_branch_qq =
        nodst_complete1_valid_qq &&
        (rob_kind_q[nodst_complete1_rob_qq] == UOP_KIND_BRANCH);
    wire nodst_complete0_branch_ckpt_clear =
        nodst_complete0_branch_q || nodst_complete0_branch_qq;
    wire nodst_complete1_branch_ckpt_clear =
        nodst_complete1_branch_q || nodst_complete1_branch_qq;
    wire branch_ckpt_resolve_clear_en =
        !branch_recover_valid_i &&
        (complete0_branch_ckpt_clear || complete1_branch_ckpt_clear ||
         complete2_branch_ckpt_clear ||
         complete3_branch_ckpt_clear ||
         nodst_complete0_branch_ckpt_clear ||
         nodst_complete1_branch_ckpt_clear);
    logic [2:0] br_ckpt_clear_count;
    integer br_clear_i;

    always_comb begin
        br_ckpt_clear_count = 3'd0;

        for (br_clear_i = 0; br_clear_i < BR_CKPT_DEPTH;
             br_clear_i = br_clear_i + 1) begin
            if (br_ckpt_valid_q[br_clear_i] &&
                ((commit0_branch_pre &&
                  (br_ckpt_rob_id_q[br_clear_i] == rob_head_q)) ||
                 (commit1_branch_pre &&
                  (br_ckpt_rob_id_q[br_clear_i] == rob_head_plus1)) ||
                 (branch_ckpt_resolve_clear_en &&
                  ((complete0_branch_ckpt_clear &&
                    (br_ckpt_rob_id_q[br_clear_i] ==
                     complete0_rob_id_i)) ||
                   (complete1_branch_ckpt_clear &&
                    (br_ckpt_rob_id_q[br_clear_i] ==
                     complete1_rob_id_i)) ||
                   (complete2_branch_ckpt_clear &&
                    (br_ckpt_rob_id_q[br_clear_i] ==
                     complete2_rob_id_i)) ||
                   (complete3_branch_ckpt_clear &&
                    (br_ckpt_rob_id_q[br_clear_i] ==
                     complete3_rob_id_i)) ||
                   (nodst_complete0_branch_q &&
                    (br_ckpt_rob_id_q[br_clear_i] ==
                     nodst_complete0_rob_q)) ||
                   (nodst_complete0_branch_qq &&
                    (br_ckpt_rob_id_q[br_clear_i] ==
                     nodst_complete0_rob_qq)) ||
                   (nodst_complete1_branch_q &&
                    (br_ckpt_rob_id_q[br_clear_i] ==
                     nodst_complete1_rob_q)) ||
                   (nodst_complete1_branch_qq &&
                    (br_ckpt_rob_id_q[br_clear_i] ==
                     nodst_complete1_rob_qq)))))) begin
                br_ckpt_clear_count = br_ckpt_clear_count + 3'd1;
            end
        end
    end

    wire [BR_CKPT_COUNT_WIDTH:0] br_ckpt_count_after_enq =
        {1'b0, br_ckpt_valid_count} +
        {{BR_CKPT_COUNT_WIDTH{1'b0}}, enq_branch_ckpt_fire};
    wire [BR_CKPT_COUNT_WIDTH:0] br_ckpt_clear_count_ext =
        (BR_CKPT_COUNT_WIDTH + 1)'(br_ckpt_clear_count);
    wire [BR_CKPT_COUNT_WIDTH:0] br_ckpt_count_next_sat =
        (br_ckpt_count_after_enq > br_ckpt_clear_count_ext) ?
        (br_ckpt_count_after_enq - br_ckpt_clear_count_ext) :
        {(BR_CKPT_COUNT_WIDTH + 1){1'b0}};
    wire control_pending_complete =
        control_pending_q &&
        ((complete0_valid_i && (complete0_rob_id_i == control_pending_rob_q)) ||
         (complete1_valid_i && (complete1_rob_id_i == control_pending_rob_q)) ||
         (complete2_valid_i && (complete2_rob_id_i == control_pending_rob_q)) ||
         (complete3_valid_i && (complete3_rob_id_i == control_pending_rob_q)) ||
         (nodst_complete0_branch_q &&
          (nodst_complete0_rob_q == control_pending_rob_q)) ||
         (nodst_complete1_branch_q &&
          (nodst_complete1_rob_q == control_pending_rob_q)) ||
         (nodst_complete0_valid_qq &&
          (nodst_complete0_rob_qq == control_pending_rob_q)) ||
         (nodst_complete1_valid_qq &&
          (nodst_complete1_rob_qq == control_pending_rob_q)));
    wire control_pending_branch =
        control_pending_q &&
        (rob_kind_q[control_pending_rob_q] == UOP_KIND_BRANCH);
    wire issue0_fast_no_dst =
        issue0_no_dst && !issue0_ordered_no_dst && !issue0_store_no_dst;
    wire issue1_fast_no_dst =
        issue1_no_dst && !issue1_ordered_no_dst && !issue1_store_no_dst;
    wire issue_store_fire = issue0_store_no_dst || issue1_store_no_dst;
    wire [IQ_IDX_WIDTH-1:0] issue_store_idx =
        issue0_store_no_dst ? issue0_idx : issue1_idx;
    wire [SQ_IDX_WIDTH-1:0] issue_store_sq_idx =
        iq_sq_idx_q[issue_store_idx];
    wire [`REG_DATA_WIDTH-1:0] issue_store_src1_data =
        preg_wakeup_data(iq_src1_preg_q[issue_store_idx],
                         iq_src1_data_q[issue_store_idx]);
    wire [`REG_DATA_WIDTH-1:0] issue_store_src2_data =
        preg_wakeup_data(iq_src2_preg_q[issue_store_idx],
                         iq_src2_data_q[issue_store_idx]);
    wire [`BUS_ADDR_WIDTH-1:0] issue_store_addr =
        mem_eff_addr(issue_store_src1_data,
                     iq_dec_imm_q[issue_store_idx]);
    wire [BUS_BYTES-1:0] issue_store_mask =
        mem_access_mask(iq_dec_info_q[issue_store_idx],
                        issue_store_addr);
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
            nodst_complete0_valid_q <= 1'b0;
            nodst_complete1_valid_q <= 1'b0;
            nodst_complete0_valid_qq <= 1'b0;
            nodst_complete1_valid_qq <= 1'b0;
            control_pending_q <= 1'b0;
            control_pending_rob_q <= {ROB_IDX_WIDTH{1'b0}};
            store_pending_q <= 1'b0;
            store_pending_rob_q <= {ROB_IDX_WIDTH{1'b0}};
            free_head_q <= {PHYS_IDX_WIDTH{1'b0}};
            free_tail_q <= PHYS_IDX_WIDTH'(PHYS_REGS - `REG_NUM);
            free_count_q <= PHYS_COUNT_WIDTH'(PHYS_REGS - `REG_NUM);

            for (reset_i = 0; reset_i < `REG_NUM; reset_i = reset_i + 1) begin
                rat_q[reset_i] <= reset_i[PHYS_IDX_WIDTH-1:0];
                rrat_q[reset_i] <= reset_i[PHYS_IDX_WIDTH-1:0];
            end
            for (reset_i = 0; reset_i < PHYS_REGS; reset_i = reset_i + 1) begin
                free_valid_q[reset_i] <= (reset_i >= `REG_NUM);
                free_list_q[reset_i] <=
                    (reset_i < (PHYS_REGS - `REG_NUM)) ?
                    PHYS_IDX_WIDTH'(`REG_NUM + reset_i) :
                    ZERO_PHYS;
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
                sq_payload_valid_q[reset_i] <= 1'b0;
                sq_addr_valid_q[reset_i] <= 1'b0;
                sq_addr_q[reset_i] <= {`BUS_ADDR_WIDTH{1'b0}};
                sq_mask_q[reset_i] <= {BUS_BYTES{1'b0}};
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
            nodst_complete0_valid_q <= 1'b0;
            nodst_complete1_valid_q <= 1'b0;
            nodst_complete0_valid_qq <= 1'b0;
            nodst_complete1_valid_qq <= 1'b0;
            control_pending_q <= 1'b0;
            control_pending_rob_q <= {ROB_IDX_WIDTH{1'b0}};
            store_pending_q <= 1'b0;
            store_pending_rob_q <= {ROB_IDX_WIDTH{1'b0}};
            free_head_q <= {PHYS_IDX_WIDTH{1'b0}};
            free_tail_q <= flush_free_count[PHYS_IDX_WIDTH-1:0];
            free_count_q <= flush_free_count;

            for (state_i = 0; state_i < `REG_NUM; state_i = state_i + 1) begin
                rat_q[state_i] <= rrat_q[state_i];
            end
            for (state_i = 0; state_i < PHYS_REGS; state_i = state_i + 1) begin
                free_valid_q[state_i] <= 1'b1;
                free_list_q[state_i] <= flush_free_list[state_i];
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
                sq_payload_valid_q[state_i] <= 1'b0;
                sq_addr_valid_q[state_i] <= 1'b0;
                sq_addr_q[state_i] <= {`BUS_ADDR_WIDTH{1'b0}};
                sq_mask_q[state_i] <= {BUS_BYTES{1'b0}};
            end
            for (state_i = 0; state_i < BR_CKPT_DEPTH; state_i = state_i + 1) begin
                br_ckpt_valid_q[state_i] <= 1'b0;
            end
        end else if (branch_recover_fire) begin
            nodst_complete0_valid_q <= 1'b0;
            nodst_complete1_valid_q <= 1'b0;
            nodst_complete0_valid_qq <= 1'b0;
            nodst_complete1_valid_qq <= 1'b0;
            control_pending_q <= 1'b0;
            control_pending_rob_q <= {ROB_IDX_WIDTH{1'b0}};
            store_pending_q <= store_pending_q &&
                               !store_complete_valid_i &&
                               recover_rob_keep_vec[store_pending_rob_q];
            store_pending_rob_q <= (store_pending_q &&
                                    !store_complete_valid_i &&
                                    recover_rob_keep_vec[store_pending_rob_q]) ?
                                   store_pending_rob_q :
                                   {ROB_IDX_WIDTH{1'b0}};
            for (state_i = 0; state_i < `REG_NUM; state_i = state_i + 1) begin
                rat_q[state_i] <= br_ckpt_rat_q[br_recover_idx][state_i];
            end
            free_head_q <= {PHYS_IDX_WIDTH{1'b0}};
            free_tail_q <= recover_free_count[PHYS_IDX_WIDTH-1:0];
            free_count_q <= recover_free_count;
            for (state_i = 0; state_i < PHYS_REGS; state_i = state_i + 1) begin
                free_valid_q[state_i] <= !recover_owned_vec[state_i];
                free_list_q[state_i] <= recover_free_list[state_i];
            end
            prf_ready_q <= prf_ready_q | br_ckpt_prf_ready_q[br_recover_idx];

            rob_head_q <= rob_head_q;
            rob_tail_q <= rob_inc(branch_recover_rob_id_i);
            rob_count_q <= recover_rob_keep_count;
            for (state_i = 0; state_i < ROB_DEPTH; state_i = state_i + 1) begin
                if (!recover_rob_keep_vec[state_i]) begin
                    rob_valid_q[state_i] <= 1'b0;
                    rob_ready_q[state_i] <= 1'b0;
                    rob_exception_q[state_i] <= 1'b0;
                end
            end
            rob_valid_q[branch_recover_rob_id_i] <= 1'b1;
            rob_exception_q[branch_recover_rob_id_i] <= 1'b0;
            if (!rob_rd_we_q[branch_recover_rob_id_i]) begin
                rob_ready_q[branch_recover_rob_id_i] <= 1'b1;
            end
            if (complete0_valid_i &&
                recover_rob_keep_vec[complete0_rob_id_i]) begin
                rob_ready_q[complete0_rob_id_i] <= 1'b1;
                if (complete0_rd_we_i) begin
                    prf_ready_q[complete0_rd_phys_i] <= 1'b1;
                    prf_data_q[complete0_rd_phys_i] <= complete0_data_i;
                end
            end
            if (complete1_valid_i &&
                recover_rob_keep_vec[complete1_rob_id_i]) begin
                rob_ready_q[complete1_rob_id_i] <= 1'b1;
                if (complete1_rd_we_i) begin
                    prf_ready_q[complete1_rd_phys_i] <= 1'b1;
                    prf_data_q[complete1_rd_phys_i] <= complete1_data_i;
                end
            end
            if (complete2_valid_i &&
                recover_rob_keep_vec[complete2_rob_id_i]) begin
                rob_ready_q[complete2_rob_id_i] <= 1'b1;
                if (complete2_rd_we_i) begin
                    prf_ready_q[complete2_rd_phys_i] <= 1'b1;
                    prf_data_q[complete2_rd_phys_i] <= complete2_data_i;
                end
            end
            if (complete3_valid_i &&
                recover_rob_keep_vec[complete3_rob_id_i]) begin
                rob_ready_q[complete3_rob_id_i] <= 1'b1;
                if (complete3_rd_we_i) begin
                    prf_ready_q[complete3_rd_phys_i] <= 1'b1;
                    prf_data_q[complete3_rd_phys_i] <= complete3_data_i;
                end
            end
            if (store_pending_q && store_complete_valid_i &&
                recover_rob_keep_vec[store_pending_rob_q]) begin
                rob_ready_q[store_pending_rob_q] <= 1'b1;
            end
            iq_count_q <= recover_iq_keep_count;
            for (state_i = 0; state_i < IQ_DEPTH; state_i = state_i + 1) begin
                iq_valid_q[state_i] <= recover_iq_keep_vec[state_i];
                if (recover_iq_keep_vec[state_i]) begin
                    if (complete0_valid_i && complete0_rd_we_i) begin
                        if (!iq_src1_ready_q[state_i] &&
                            (iq_src1_preg_q[state_i] == complete0_rd_phys_i)) begin
                            iq_src1_ready_q[state_i] <= 1'b1;
                            iq_src1_data_q[state_i] <= complete0_data_i;
                            iq_load_dtcM_safe_q[state_i] <=
                                load_dtcM_safe(iq_dec_info_q[state_i],
                                               complete0_data_i,
                                               iq_dec_imm_q[state_i]);
                            if (iq_kind_q[state_i] == UOP_KIND_STORE) begin
                                sq_addr_valid_q[iq_sq_idx_q[state_i]] <= 1'b1;
                                sq_addr_q[iq_sq_idx_q[state_i]] <=
                                    mem_eff_addr(complete0_data_i,
                                                 iq_dec_imm_q[state_i]);
                                sq_mask_q[iq_sq_idx_q[state_i]] <=
                                    mem_access_mask(
                                        iq_dec_info_q[state_i],
                                        mem_eff_addr(complete0_data_i,
                                                     iq_dec_imm_q[state_i]));
                            end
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
                            iq_load_dtcM_safe_q[state_i] <=
                                load_dtcM_safe(iq_dec_info_q[state_i],
                                               complete1_data_i,
                                               iq_dec_imm_q[state_i]);
                            if (iq_kind_q[state_i] == UOP_KIND_STORE) begin
                                sq_addr_valid_q[iq_sq_idx_q[state_i]] <= 1'b1;
                                sq_addr_q[iq_sq_idx_q[state_i]] <=
                                    mem_eff_addr(complete1_data_i,
                                                 iq_dec_imm_q[state_i]);
                                sq_mask_q[iq_sq_idx_q[state_i]] <=
                                    mem_access_mask(
                                        iq_dec_info_q[state_i],
                                        mem_eff_addr(complete1_data_i,
                                                     iq_dec_imm_q[state_i]));
                            end
                        end
                        if (!iq_src2_ready_q[state_i] &&
                            (iq_src2_preg_q[state_i] == complete1_rd_phys_i)) begin
                            iq_src2_ready_q[state_i] <= 1'b1;
                            iq_src2_data_q[state_i] <= complete1_data_i;
                        end
                    end
                    if (complete2_valid_i && complete2_rd_we_i) begin
                        if (!iq_src1_ready_q[state_i] &&
                            (iq_src1_preg_q[state_i] == complete2_rd_phys_i)) begin
                            iq_src1_ready_q[state_i] <= 1'b1;
                            iq_src1_data_q[state_i] <= complete2_data_i;
                            iq_load_dtcM_safe_q[state_i] <=
                                load_dtcM_safe(iq_dec_info_q[state_i],
                                               complete2_data_i,
                                               iq_dec_imm_q[state_i]);
                            if (iq_kind_q[state_i] == UOP_KIND_STORE) begin
                                sq_addr_valid_q[iq_sq_idx_q[state_i]] <= 1'b1;
                                sq_addr_q[iq_sq_idx_q[state_i]] <=
                                    mem_eff_addr(complete2_data_i,
                                                 iq_dec_imm_q[state_i]);
                                sq_mask_q[iq_sq_idx_q[state_i]] <=
                                    mem_access_mask(
                                        iq_dec_info_q[state_i],
                                        mem_eff_addr(complete2_data_i,
                                                     iq_dec_imm_q[state_i]));
                            end
                        end
                        if (!iq_src2_ready_q[state_i] &&
                            (iq_src2_preg_q[state_i] == complete2_rd_phys_i)) begin
                            iq_src2_ready_q[state_i] <= 1'b1;
                            iq_src2_data_q[state_i] <= complete2_data_i;
                        end
                    end
                    if (complete3_valid_i && complete3_rd_we_i) begin
                        if (!iq_src1_ready_q[state_i] &&
                            (iq_src1_preg_q[state_i] == complete3_rd_phys_i)) begin
                            iq_src1_ready_q[state_i] <= 1'b1;
                            iq_src1_data_q[state_i] <= complete3_data_i;
                            iq_load_dtcM_safe_q[state_i] <=
                                load_dtcM_safe(iq_dec_info_q[state_i],
                                               complete3_data_i,
                                               iq_dec_imm_q[state_i]);
                            if (iq_kind_q[state_i] == UOP_KIND_STORE) begin
                                sq_addr_valid_q[iq_sq_idx_q[state_i]] <= 1'b1;
                                sq_addr_q[iq_sq_idx_q[state_i]] <=
                                    mem_eff_addr(complete3_data_i,
                                                 iq_dec_imm_q[state_i]);
                                sq_mask_q[iq_sq_idx_q[state_i]] <=
                                    mem_access_mask(
                                        iq_dec_info_q[state_i],
                                        mem_eff_addr(complete3_data_i,
                                                     iq_dec_imm_q[state_i]));
                            end
                        end
                        if (!iq_src2_ready_q[state_i] &&
                            (iq_src2_preg_q[state_i] == complete3_rd_phys_i)) begin
                            iq_src2_ready_q[state_i] <= 1'b1;
                            iq_src2_data_q[state_i] <= complete3_data_i;
                        end
                    end
                end
            end

            lq_head_q <= lq_head_q;
            lq_tail_q <= br_ckpt_lq_tail_q[br_recover_idx];
            lq_count_q <= recover_lq_keep_count;
            for (state_i = 0; state_i < LQ_DEPTH; state_i = state_i + 1) begin
                lq_valid_q[state_i] <= recover_lq_keep_vec[state_i];
            end

            sq_head_q <= sq_head_q;
            sq_tail_q <= br_ckpt_sq_tail_q[br_recover_idx];
            sq_count_q <= recover_sq_keep_count;
            for (state_i = 0; state_i < SQ_DEPTH; state_i = state_i + 1) begin
                sq_valid_q[state_i] <= recover_sq_keep_vec[state_i];
                if (!recover_sq_keep_vec[state_i]) begin
                    sq_committed_q[state_i] <= 1'b0;
                    sq_payload_valid_q[state_i] <= 1'b0;
                    sq_addr_valid_q[state_i] <= 1'b0;
                    sq_addr_q[state_i] <= {`BUS_ADDR_WIDTH{1'b0}};
                    sq_mask_q[state_i] <= {BUS_BYTES{1'b0}};
                end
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
            nodst_complete0_valid_qq <= nodst_complete0_valid_q;
            nodst_complete1_valid_qq <= nodst_complete1_valid_q;
            nodst_complete0_rob_qq <= nodst_complete0_rob_q;
            nodst_complete1_rob_qq <= nodst_complete1_rob_q;
            nodst_complete0_valid_q <= issue0_ordered_no_dst;
            nodst_complete1_valid_q <= issue1_ordered_no_dst;
            nodst_complete0_rob_q <= iq_rob_id_q[issue0_idx];
            nodst_complete1_rob_q <= iq_rob_id_q[issue1_idx];
            if (issue_control_barrier_fire) begin
                control_pending_q <= 1'b1;
                control_pending_rob_q <= issue_control_barrier_rob;
            end else if (control_pending_complete) begin
                control_pending_q <= 1'b0;
            end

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
            if (complete2_valid_i) begin
                rob_ready_q[complete2_rob_id_i] <= 1'b1;
                if (complete2_rd_we_i) begin
                    prf_ready_q[complete2_rd_phys_i] <= 1'b1;
                    prf_data_q[complete2_rd_phys_i] <= complete2_data_i;
                end
            end
            if (complete3_valid_i) begin
                rob_ready_q[complete3_rob_id_i] <= 1'b1;
                if (complete3_rd_we_i) begin
                    prf_ready_q[complete3_rd_phys_i] <= 1'b1;
                    prf_data_q[complete3_rd_phys_i] <= complete3_data_i;
                end
            end
            if (issue0_fast_no_dst) begin
                rob_ready_q[iq_rob_id_q[issue0_idx]] <= 1'b1;
            end
            if (issue1_fast_no_dst) begin
                rob_ready_q[iq_rob_id_q[issue1_idx]] <= 1'b1;
            end
            if (nodst_complete0_branch_q) begin
                rob_ready_q[nodst_complete0_rob_q] <= 1'b1;
            end
            if (nodst_complete1_branch_q) begin
                rob_ready_q[nodst_complete1_rob_q] <= 1'b1;
            end
            if (nodst_complete0_valid_qq) begin
                rob_ready_q[nodst_complete0_rob_qq] <= 1'b1;
            end
            if (nodst_complete1_valid_qq) begin
                rob_ready_q[nodst_complete1_rob_qq] <= 1'b1;
            end
            if (store_pending_q && store_complete_valid_i) begin
                rob_ready_q[store_pending_rob_q] <= 1'b1;
                store_pending_q <= 1'b0;
                store_pending_rob_q <= {ROB_IDX_WIDTH{1'b0}};
            end
            if (store_drain_fire) begin
                store_pending_q <= 1'b1;
                store_pending_rob_q <= sq_rob_id_q[sq_head_q];
            end
            if (issue_store_fire) begin
                sq_payload_valid_q[issue_store_sq_idx] <= 1'b1;
                sq_addr_valid_q[issue_store_sq_idx] <= 1'b1;
                sq_addr_q[issue_store_sq_idx] <= issue_store_addr;
                sq_mask_q[issue_store_sq_idx] <= issue_store_mask;
                sq_dec_info_q[issue_store_sq_idx] <=
                    iq_dec_info_q[issue_store_idx];
                sq_dec_imm_q[issue_store_sq_idx] <=
                    iq_dec_imm_q[issue_store_idx];
                sq_pc_q[issue_store_sq_idx] <= iq_pc_q[issue_store_idx];
                sq_inst_q[issue_store_sq_idx] <= iq_inst_q[issue_store_idx];
                sq_inst_len_2_q[issue_store_sq_idx] <=
                    iq_inst_len_2_q[issue_store_idx];
                sq_src1_data_q[issue_store_sq_idx] <=
                    issue_store_src1_data;
                sq_src2_data_q[issue_store_sq_idx] <=
                    issue_store_src2_data;
                sq_legacy_commit_id_q[issue_store_sq_idx] <=
                    iq_legacy_commit_id_q[issue_store_idx];
            end

            for (state_i = 0; state_i < IQ_DEPTH; state_i = state_i + 1) begin
                if (iq_valid_q[state_i]) begin
                    if (complete0_valid_i && complete0_rd_we_i) begin
                        if (!iq_src1_ready_q[state_i] &&
                            (iq_src1_preg_q[state_i] == complete0_rd_phys_i)) begin
                            iq_src1_ready_q[state_i] <= 1'b1;
                            iq_src1_data_q[state_i] <= complete0_data_i;
                            iq_load_dtcM_safe_q[state_i] <=
                                load_dtcM_safe(iq_dec_info_q[state_i],
                                               complete0_data_i,
                                               iq_dec_imm_q[state_i]);
                            if (iq_kind_q[state_i] == UOP_KIND_STORE) begin
                                sq_addr_valid_q[iq_sq_idx_q[state_i]] <= 1'b1;
                                sq_addr_q[iq_sq_idx_q[state_i]] <=
                                    mem_eff_addr(complete0_data_i,
                                                 iq_dec_imm_q[state_i]);
                                sq_mask_q[iq_sq_idx_q[state_i]] <=
                                    mem_access_mask(
                                        iq_dec_info_q[state_i],
                                        mem_eff_addr(complete0_data_i,
                                                     iq_dec_imm_q[state_i]));
                            end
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
                            iq_load_dtcM_safe_q[state_i] <=
                                load_dtcM_safe(iq_dec_info_q[state_i],
                                               complete1_data_i,
                                               iq_dec_imm_q[state_i]);
                            if (iq_kind_q[state_i] == UOP_KIND_STORE) begin
                                sq_addr_valid_q[iq_sq_idx_q[state_i]] <= 1'b1;
                                sq_addr_q[iq_sq_idx_q[state_i]] <=
                                    mem_eff_addr(complete1_data_i,
                                                 iq_dec_imm_q[state_i]);
                                sq_mask_q[iq_sq_idx_q[state_i]] <=
                                    mem_access_mask(
                                        iq_dec_info_q[state_i],
                                        mem_eff_addr(complete1_data_i,
                                                     iq_dec_imm_q[state_i]));
                            end
                        end
                        if (!iq_src2_ready_q[state_i] &&
                            (iq_src2_preg_q[state_i] == complete1_rd_phys_i)) begin
                            iq_src2_ready_q[state_i] <= 1'b1;
                            iq_src2_data_q[state_i] <= complete1_data_i;
                        end
                    end
                    if (complete2_valid_i && complete2_rd_we_i) begin
                        if (!iq_src1_ready_q[state_i] &&
                            (iq_src1_preg_q[state_i] == complete2_rd_phys_i)) begin
                            iq_src1_ready_q[state_i] <= 1'b1;
                            iq_src1_data_q[state_i] <= complete2_data_i;
                            iq_load_dtcM_safe_q[state_i] <=
                                load_dtcM_safe(iq_dec_info_q[state_i],
                                               complete2_data_i,
                                               iq_dec_imm_q[state_i]);
                            if (iq_kind_q[state_i] == UOP_KIND_STORE) begin
                                sq_addr_valid_q[iq_sq_idx_q[state_i]] <= 1'b1;
                                sq_addr_q[iq_sq_idx_q[state_i]] <=
                                    mem_eff_addr(complete2_data_i,
                                                 iq_dec_imm_q[state_i]);
                                sq_mask_q[iq_sq_idx_q[state_i]] <=
                                    mem_access_mask(
                                        iq_dec_info_q[state_i],
                                        mem_eff_addr(complete2_data_i,
                                                     iq_dec_imm_q[state_i]));
                            end
                        end
                        if (!iq_src2_ready_q[state_i] &&
                            (iq_src2_preg_q[state_i] == complete2_rd_phys_i)) begin
                            iq_src2_ready_q[state_i] <= 1'b1;
                            iq_src2_data_q[state_i] <= complete2_data_i;
                        end
                    end
                    if (complete3_valid_i && complete3_rd_we_i) begin
                        if (!iq_src1_ready_q[state_i] &&
                            (iq_src1_preg_q[state_i] == complete3_rd_phys_i)) begin
                            iq_src1_ready_q[state_i] <= 1'b1;
                            iq_src1_data_q[state_i] <= complete3_data_i;
                            iq_load_dtcM_safe_q[state_i] <=
                                load_dtcM_safe(iq_dec_info_q[state_i],
                                               complete3_data_i,
                                               iq_dec_imm_q[state_i]);
                            if (iq_kind_q[state_i] == UOP_KIND_STORE) begin
                                sq_addr_valid_q[iq_sq_idx_q[state_i]] <= 1'b1;
                                sq_addr_q[iq_sq_idx_q[state_i]] <=
                                    mem_eff_addr(complete3_data_i,
                                                 iq_dec_imm_q[state_i]);
                                sq_mask_q[iq_sq_idx_q[state_i]] <=
                                    mem_access_mask(
                                        iq_dec_info_q[state_i],
                                        mem_eff_addr(complete3_data_i,
                                                     iq_dec_imm_q[state_i]));
                            end
                        end
                        if (!iq_src2_ready_q[state_i] &&
                            (iq_src2_preg_q[state_i] == complete3_rd_phys_i)) begin
                            iq_src2_ready_q[state_i] <= 1'b1;
                            iq_src2_data_q[state_i] <= complete3_data_i;
                        end
                    end
                end
            end

            if (br_ckpt_clear_count != 3'd0) begin
                for (state_i = 0; state_i < BR_CKPT_DEPTH; state_i = state_i + 1) begin
                    if (br_ckpt_valid_q[state_i] &&
                        ((commit0_branch_pre &&
                          (br_ckpt_rob_id_q[state_i] == rob_head_q)) ||
                         (commit1_branch_pre &&
                          (br_ckpt_rob_id_q[state_i] == rob_head_plus1)) ||
                         (branch_ckpt_resolve_clear_en &&
                          ((complete0_branch_ckpt_clear &&
                            (br_ckpt_rob_id_q[state_i] ==
                             complete0_rob_id_i)) ||
                           (complete1_branch_ckpt_clear &&
                            (br_ckpt_rob_id_q[state_i] ==
                             complete1_rob_id_i)) ||
                           (complete2_branch_ckpt_clear &&
                            (br_ckpt_rob_id_q[state_i] ==
                             complete2_rob_id_i)) ||
                           (complete3_branch_ckpt_clear &&
                            (br_ckpt_rob_id_q[state_i] ==
                             complete3_rob_id_i)) ||
                           (nodst_complete0_branch_q &&
                            (br_ckpt_rob_id_q[state_i] ==
                             nodst_complete0_rob_q)) ||
                           (nodst_complete0_branch_qq &&
                            (br_ckpt_rob_id_q[state_i] ==
                             nodst_complete0_rob_qq)) ||
                           (nodst_complete1_branch_q &&
                            (br_ckpt_rob_id_q[state_i] ==
                             nodst_complete1_rob_q)) ||
                           (nodst_complete1_branch_qq &&
                            (br_ckpt_rob_id_q[state_i] ==
                             nodst_complete1_rob_qq)))))) begin
                        br_ckpt_valid_q[state_i] <= 1'b0;
                    end
                end
            end

            if (enq_branch_ckpt_fire) begin
                br_ckpt_valid_q[br_ckpt_free_idx] <= 1'b1;
                br_ckpt_rob_id_q[br_ckpt_free_idx] <= enq_branch_rob_id;
                br_ckpt_rob_tail_q[br_ckpt_free_idx] <= enq_branch_rob_tail;
                br_ckpt_ras_sp_q[br_ckpt_free_idx] <= enq_branch_ras_sp;
                br_ckpt_ras_count_q[br_ckpt_free_idx] <= enq_branch_ras_count;
                br_ckpt_rob_count_q[br_ckpt_free_idx] <= enq_branch_rob_count;
                br_ckpt_iq_count_q[br_ckpt_free_idx] <= enq_branch_iq_count;
                br_ckpt_lq_tail_q[br_ckpt_free_idx] <= enq_branch_lq_tail;
                br_ckpt_lq_count_q[br_ckpt_free_idx] <= enq_branch_lq_count;
                br_ckpt_sq_tail_q[br_ckpt_free_idx] <= enq_branch_sq_tail;
                br_ckpt_sq_count_q[br_ckpt_free_idx] <= enq_branch_sq_count;

                br_ckpt_free_valid_q[br_ckpt_free_idx] <= free_valid_q;
                for (state_i = 0; state_i < PHYS_REGS; state_i = state_i + 1) begin
                    br_ckpt_free_list_q[br_ckpt_free_idx][state_i] <=
                        free_list_q[state_i];
                end
                br_ckpt_free_head_q[br_ckpt_free_idx] <=
                    free_head_after_branch_alloc;
                br_ckpt_free_tail_q[br_ckpt_free_idx] <=
                    free_tail_after_push;
                br_ckpt_free_count_q[br_ckpt_free_idx] <=
                    enq_branch_free_count;
                if (commit_push0_valid) begin
                    br_ckpt_free_list_q[br_ckpt_free_idx][free_tail_q] <=
                        commit_push0_phys;
                end
                if (commit_push1_valid) begin
                    br_ckpt_free_list_q[br_ckpt_free_idx][free_tail_plus1] <=
                        commit_push1_phys;
                end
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
                if (complete2_valid_i && complete2_rd_we_i) begin
                    br_ckpt_prf_ready_q[br_ckpt_free_idx]
                                       [complete2_rd_phys_i] <= 1'b1;
                end
                if (complete3_valid_i && complete3_rd_we_i) begin
                    br_ckpt_prf_ready_q[br_ckpt_free_idx]
                                       [complete3_rd_phys_i] <= 1'b1;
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

            if (enq_branch_ckpt_fire || (br_ckpt_clear_count != 3'd0)) begin
                br_ckpt_count_q <=
                    br_ckpt_count_next_sat[BR_CKPT_COUNT_WIDTH-1:0];
            end

            if (commit_push0_valid) begin
                free_list_q[free_tail_q] <= commit_push0_phys;
            end
            if (commit_push1_valid) begin
                free_list_q[free_tail_plus1] <= commit_push1_phys;
            end
            if ((phys_alloc_count != 2'd0) ||
                (phys_free_push_count != 2'd0)) begin
                free_head_q <= free_head_after_alloc;
                free_tail_q <= free_tail_after_push;
                free_count_q <= free_count_after_update;
            end

            if (enq0_fire) begin
                rob_valid_q[rob_tail_q] <= 1'b1;
                rob_ready_q[rob_tail_q] <= 1'b0;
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
                iq_sq_idx_q[iq_free0_idx] <= uop0_is_store ? uop0_sq_idx :
                                             {SQ_IDX_WIDTH{1'b0}};
                iq_dst_preg_q[iq_free0_idx] <= uop0_new_phys;
                iq_dst_we_q[iq_free0_idx] <= uop0_rd_real;
                iq_dec_info_q[iq_free0_idx] <= uop0_dec_info_bus_i;
                iq_dec_imm_q[iq_free0_idx] <= uop0_dec_imm_i;
                iq_pc_q[iq_free0_idx] <= uop0_pc_i;
                iq_inst_q[iq_free0_idx] <= uop0_inst_i;
                iq_inst_len_2_q[iq_free0_idx] <= uop0_inst_len_2_i;
                iq_pred_branch_q[iq_free0_idx] <= uop0_pred_branch_i;
                iq_pred_jalr_q[iq_free0_idx] <= uop0_pred_jalr_i;
                iq_pred_target_q[iq_free0_idx] <= uop0_pred_target_i;
                iq_pred_history_q[iq_free0_idx] <= uop0_pred_history_i;
                iq_pred_counter_q[iq_free0_idx] <= uop0_pred_counter_i;
                iq_illegal_q[iq_free0_idx] <= uop0_illegal_i;
                iq_load_dtcM_safe_q[iq_free0_idx] <=
                    uop0_src1_ready &&
                    load_dtcM_safe(uop0_dec_info_bus_i,
                                   uop0_src1_data,
                                   uop0_dec_imm_i);

                if (uop0_rd_real) begin
                    rat_q[uop0_rd_i] <= uop0_new_phys;
                    free_valid_q[uop0_new_phys] <= 1'b0;
                    prf_ready_q[uop0_new_phys] <= 1'b0;
                end
            end

            if (enq1_fire) begin
                rob_valid_q[rob_tail_plus1] <= 1'b1;
                rob_ready_q[rob_tail_plus1] <= 1'b0;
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
                iq_sq_idx_q[iq_free1_idx] <= uop1_is_store ? uop1_sq_idx :
                                             {SQ_IDX_WIDTH{1'b0}};
                iq_dst_preg_q[iq_free1_idx] <= uop1_new_phys;
                iq_dst_we_q[iq_free1_idx] <= uop1_rd_real;
                iq_dec_info_q[iq_free1_idx] <= uop1_dec_info_bus_i;
                iq_dec_imm_q[iq_free1_idx] <= uop1_dec_imm_i;
                iq_pc_q[iq_free1_idx] <= uop1_pc_i;
                iq_inst_q[iq_free1_idx] <= uop1_inst_i;
                iq_inst_len_2_q[iq_free1_idx] <= uop1_inst_len_2_i;
                iq_pred_branch_q[iq_free1_idx] <= uop1_pred_branch_i;
                iq_pred_jalr_q[iq_free1_idx] <= uop1_pred_jalr_i;
                iq_pred_target_q[iq_free1_idx] <= uop1_pred_target_i;
                iq_pred_history_q[iq_free1_idx] <= uop1_pred_history_i;
                iq_pred_counter_q[iq_free1_idx] <= uop1_pred_counter_i;
                iq_illegal_q[iq_free1_idx] <= uop1_illegal_i;
                iq_load_dtcM_safe_q[iq_free1_idx] <=
                    uop1_src1_ready &&
                    load_dtcM_safe(uop1_dec_info_bus_i,
                                   uop1_src1_data,
                                   uop1_dec_imm_i);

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
                sq_payload_valid_q[sq_tail_q] <= 1'b0;
                sq_addr_valid_q[sq_tail_q] <= uop0_src1_ready;
                sq_addr_q[sq_tail_q] <=
                    uop0_src1_ready ? uop0_store_addr :
                                      {`BUS_ADDR_WIDTH{1'b0}};
                sq_mask_q[sq_tail_q] <=
                    uop0_src1_ready ? uop0_store_mask : {BUS_BYTES{1'b0}};
                sq_dec_info_q[sq_tail_q] <= uop0_dec_info_bus_i;
                sq_dec_imm_q[sq_tail_q] <= uop0_dec_imm_i;
                sq_pc_q[sq_tail_q] <= uop0_pc_i;
                sq_inst_q[sq_tail_q] <= uop0_inst_i;
                sq_inst_len_2_q[sq_tail_q] <= uop0_inst_len_2_i;
                sq_src1_data_q[sq_tail_q] <= `REG_DATA_WIDTH'b0;
                sq_src2_data_q[sq_tail_q] <= `REG_DATA_WIDTH'b0;
                sq_legacy_commit_id_q[sq_tail_q] <= uop0_legacy_commit_id_i;
                sq_rob_id_q[sq_tail_q] <= rob_tail_q;
            end
            if (sq_enq1_fire) begin
                sq_valid_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <= 1'b1;
                sq_committed_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <= 1'b0;
                sq_payload_valid_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    1'b0;
                sq_addr_valid_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    uop1_src1_ready;
                sq_addr_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    uop1_src1_ready ? uop1_store_addr :
                                      {`BUS_ADDR_WIDTH{1'b0}};
                sq_mask_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    uop1_src1_ready ? uop1_store_mask : {BUS_BYTES{1'b0}};
                sq_dec_info_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    uop1_dec_info_bus_i;
                sq_dec_imm_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    uop1_dec_imm_i;
                sq_pc_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    uop1_pc_i;
                sq_inst_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    uop1_inst_i;
                sq_inst_len_2_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    uop1_inst_len_2_i;
                sq_src1_data_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    `REG_DATA_WIDTH'b0;
                sq_src2_data_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    `REG_DATA_WIDTH'b0;
                sq_legacy_commit_id_q[sq_enq0_fire ? sq_tail_plus1 : sq_tail_q] <=
                    uop1_legacy_commit_id_i;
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
                sq_payload_valid_q[sq_head_q] <= 1'b0;
                sq_addr_valid_q[sq_head_q] <= 1'b0;
                sq_addr_q[sq_head_q] <= {`BUS_ADDR_WIDTH{1'b0}};
                sq_mask_q[sq_head_q] <= {BUS_BYTES{1'b0}};
                if (sq_pop_count == 2'd2) begin
                    sq_valid_q[sq_inc(sq_head_q)] <= 1'b0;
                    sq_payload_valid_q[sq_inc(sq_head_q)] <= 1'b0;
                    sq_addr_valid_q[sq_inc(sq_head_q)] <= 1'b0;
                    sq_addr_q[sq_inc(sq_head_q)] <= {`BUS_ADDR_WIDTH{1'b0}};
                    sq_mask_q[sq_inc(sq_head_q)] <= {BUS_BYTES{1'b0}};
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

    assign store_drain_valid_o = store_drain_valid_pre;
    assign store_drain_dec_info_bus_o = sq_dec_info_q[sq_head_q];
    assign store_drain_dec_imm_o = sq_dec_imm_q[sq_head_q];
    assign store_drain_pc_o = sq_pc_q[sq_head_q];
    assign store_drain_inst_o = sq_inst_q[sq_head_q];
    assign store_drain_inst_len_2_o = sq_inst_len_2_q[sq_head_q];
    assign store_drain_src1_data_o = sq_src1_data_q[sq_head_q];
    assign store_drain_src2_data_o = sq_src2_data_q[sq_head_q];
    assign store_drain_legacy_commit_id_o = sq_legacy_commit_id_q[sq_head_q];

    assign issue0_valid_o = issue0_found;
    assign issue0_pipe_ex1_o = issue0_use_ex1;
    assign issue0_rob_id_o = iq_rob_id_q[issue0_idx];
    assign issue0_kind_o = iq_kind_q[issue0_idx];
    assign issue0_dec_info_bus_o = iq_dec_info_q[issue0_idx];
    assign issue0_dec_imm_o = iq_dec_imm_q[issue0_idx];
    assign issue0_pc_o = iq_pc_q[issue0_idx];
    assign issue0_inst_o = iq_inst_q[issue0_idx];
    assign issue0_inst_len_2_o = iq_inst_len_2_q[issue0_idx];
    assign issue0_src1_phys_o = iq_src1_preg_q[issue0_idx];
    assign issue0_src2_phys_o = iq_src2_preg_q[issue0_idx];
    assign issue0_src1_data_o =
        preg_wakeup_data(iq_src1_preg_q[issue0_idx],
                         iq_src1_data_q[issue0_idx]);
    assign issue0_src2_data_o =
        preg_wakeup_data(iq_src2_preg_q[issue0_idx],
                         iq_src2_data_q[issue0_idx]);
    assign issue0_legacy_commit_id_o = iq_legacy_commit_id_q[issue0_idx];
    assign issue0_rd_arch_o = rob_rd_arch_q[iq_rob_id_q[issue0_idx]];
    assign issue0_dst_phys_o = iq_dst_preg_q[issue0_idx];
    assign issue0_dst_we_o = iq_dst_we_q[issue0_idx];
    assign issue0_pred_branch_o = iq_pred_branch_q[issue0_idx];
    assign issue0_pred_jalr_o = iq_pred_jalr_q[issue0_idx];
    assign issue0_pred_target_o = iq_pred_target_q[issue0_idx];
    assign issue0_pred_history_o = iq_pred_history_q[issue0_idx];
    assign issue0_pred_counter_o = iq_pred_counter_q[issue0_idx];
    assign issue0_load_forward_o = issue0_found &&
                                   iq_load_forward_vec[issue0_idx];
    assign issue0_load_forward_data_o =
        iq_load_forward_data_vec[issue0_idx];
    assign issue0_illegal_o = iq_illegal_q[issue0_idx];

    assign issue1_valid_o = issue1_found;
    assign issue1_pipe_ex1_o = issue1_use_ex1;
    assign issue1_rob_id_o = iq_rob_id_q[issue1_idx];
    assign issue1_kind_o = iq_kind_q[issue1_idx];
    assign issue1_dec_info_bus_o = iq_dec_info_q[issue1_idx];
    assign issue1_dec_imm_o = iq_dec_imm_q[issue1_idx];
    assign issue1_pc_o = iq_pc_q[issue1_idx];
    assign issue1_inst_o = iq_inst_q[issue1_idx];
    assign issue1_inst_len_2_o = iq_inst_len_2_q[issue1_idx];
    assign issue1_src1_phys_o = iq_src1_preg_q[issue1_idx];
    assign issue1_src2_phys_o = iq_src2_preg_q[issue1_idx];
    assign issue1_src1_data_o =
        preg_wakeup_data(iq_src1_preg_q[issue1_idx],
                         iq_src1_data_q[issue1_idx]);
    assign issue1_src2_data_o =
        preg_wakeup_data(iq_src2_preg_q[issue1_idx],
                         iq_src2_data_q[issue1_idx]);
    assign issue1_legacy_commit_id_o = iq_legacy_commit_id_q[issue1_idx];
    assign issue1_rd_arch_o = rob_rd_arch_q[iq_rob_id_q[issue1_idx]];
    assign issue1_dst_phys_o = iq_dst_preg_q[issue1_idx];
    assign issue1_dst_we_o = iq_dst_we_q[issue1_idx];
    assign issue1_pred_branch_o = iq_pred_branch_q[issue1_idx];
    assign issue1_pred_jalr_o = iq_pred_jalr_q[issue1_idx];
    assign issue1_pred_target_o = iq_pred_target_q[issue1_idx];
    assign issue1_pred_history_o = iq_pred_history_q[issue1_idx];
    assign issue1_pred_counter_o = iq_pred_counter_q[issue1_idx];
    assign issue1_load_forward_o = issue1_found &&
                                   iq_load_forward_vec[issue1_idx];
    assign issue1_load_forward_data_o =
        iq_load_forward_data_vec[issue1_idx];
    assign issue1_illegal_o = iq_illegal_q[issue1_idx];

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
    assign branch_ckpt_used_o = br_ckpt_valid_count;
    assign phys_free_o = free_count_q;
    assign rob_head_o = rob_head_q;
    assign rob_full_o = rob_free_count == {ROB_COUNT_WIDTH{1'b0}};
    assign iq_full_o = iq_free_count == {IQ_COUNT_WIDTH{1'b0}};
    assign lq_full_o = lq_free_count == {LQ_COUNT_WIDTH{1'b0}};
    assign sq_full_o = sq_free_count == {SQ_COUNT_WIDTH{1'b0}};
    assign branch_ckpt_full_o = !br_ckpt_free_found;
    assign branch_recover_ras_valid_o = branch_recover_fire;
    assign branch_recover_ras_sp_o = br_ckpt_ras_sp_q[br_recover_idx];
    assign branch_recover_ras_count_o = br_ckpt_ras_count_q[br_recover_idx];

    assign commit0_valid_o = commit0_pre;
    assign commit0_rob_id_o = rob_head_q;
    assign commit0_rd_arch_o = rob_rd_arch_q[rob_head_q];
    assign commit0_rd_we_o = commit0_pre && rob_rd_we_q[rob_head_q];
    assign commit0_rd_phys_o = rob_rd_phys_q[rob_head_q];
    assign commit0_data_o = prf_data_q[rob_rd_phys_q[rob_head_q]];
    assign commit0_old_rd_phys_o = rob_old_rd_phys_q[rob_head_q];
    assign commit0_is_store_o = commit0_store_pre;

    assign commit1_valid_o = commit1_pre;
    assign commit1_rob_id_o = rob_head_plus1;
    assign commit1_rd_arch_o = rob_rd_arch_q[rob_head_plus1];
    assign commit1_rd_we_o = commit1_pre && rob_rd_we_q[rob_head_plus1];
    assign commit1_rd_phys_o = rob_rd_phys_q[rob_head_plus1];
    assign commit1_data_o = prf_data_q[rob_rd_phys_q[rob_head_plus1]];
	    assign commit1_old_rd_phys_o = rob_old_rd_phys_q[rob_head_plus1];
	    assign commit1_is_store_o = commit1_store_pre;
    assign commit0_branch_valid_o = commit0_branch_pre;
    assign commit0_branch_rob_id_o = rob_head_q;
    assign commit1_branch_valid_o = commit1_branch_pre;
    assign commit1_branch_rob_id_o = rob_head_plus1;

`ifndef SYNTHESIS
    always_ff @(posedge clk) begin
        if ($test$plusargs("front_dbg")) begin
            if (enq0_fire &&
                ((uop0_pc_i >= 32'h80003500) && (uop0_pc_i <= 32'h800036f0))) begin
                $display("DP_ENQ0 t=%0t rob=%0d pc=0x%08h inst=0x%08h kind=%0d pred=%0b target=0x%08h brcnt=%0d",
                         $time, rob_tail_q, uop0_pc_i, uop0_inst_i, uop0_kind,
                         uop0_pred_branch_i, uop0_pred_target_i, br_ckpt_valid_count);
            end
            if (enq1_fire &&
                ((uop1_pc_i >= 32'h80003500) && (uop1_pc_i <= 32'h800036f0))) begin
                $display("DP_ENQ1 t=%0t rob=%0d pc=0x%08h inst=0x%08h kind=%0d pred=%0b target=0x%08h brcnt=%0d",
                         $time, rob_tail_plus1, uop1_pc_i, uop1_inst_i, uop1_kind,
                         uop1_pred_branch_i, uop1_pred_target_i, br_ckpt_valid_count);
            end
        end
        if ($test$plusargs("dual_dbg")) begin
            if (branch_recover_valid_i) begin
                $display("DP_RECOVER cyc=%0t valid=%0b hit=%0b rob=%0d head=%0d age=%0d keep_rob=%0d keep_iq=%0d keep_lq=%0d keep_sq=%0d br_keep=%0d store=%0b/%0d keep_store=%0b done=%0b",
                         $time, branch_recover_valid_i, br_recover_hit,
                         branch_recover_rob_id_i, rob_head_q,
                         recover_branch_age, recover_rob_keep_count,
                         recover_iq_keep_count, recover_lq_keep_count,
                         recover_sq_keep_count, br_ckpt_recover_keep_count,
                         store_pending_q, store_pending_rob_q,
                         recover_store_pending_keep, store_complete_valid_i);
            end
            if (commit0_pre || commit1_pre) begin
                $display("DP_COMMIT cyc=%0t c0=%0b rob0=%0d pc0=0x%08h kind0=%0d c1=%0b rob1=%0d pc1=0x%08h kind1=%0d head=%0d count=%0d",
                         $time, commit0_pre, rob_head_q, rob_pc_q[rob_head_q],
                         rob_kind_q[rob_head_q], commit1_pre, rob_head_plus1,
                         rob_pc_q[rob_head_plus1], rob_kind_q[rob_head_plus1],
                         rob_head_q, rob_count_q);
            end
            if (!commit0_pre &&
                (rob_count_q != {ROB_COUNT_WIDTH{1'b0}}) &&
                (((rob_pc_q[rob_head_q] >= 32'h80000e20) &&
                  (rob_pc_q[rob_head_q] <= 32'h80000e70)) ||
                 ((rob_pc_q[rob_head_q] >= 32'h80005600) &&
                  (rob_pc_q[rob_head_q] <= 32'h800056b0)))) begin
                $display("DP_HEAD_WAIT cyc=%0t head=%0d pc=0x%08h kind=%0d valid=%0b ready=%0b count=%0d ctrl=%0b/%0d store=%0b/%0d issue0=%0b/%0d/0x%08h issue1=%0b/%0d/0x%08h",
                         $time, rob_head_q, rob_pc_q[rob_head_q],
                         rob_kind_q[rob_head_q], rob_valid_q[rob_head_q],
                         rob_ready_q[rob_head_q], rob_count_q,
                         control_pending_q, control_pending_rob_q,
                         store_pending_q, store_pending_rob_q,
                         issue0_found, issue0_idx, iq_pc_q[issue0_idx],
                         issue1_found, issue1_idx, iq_pc_q[issue1_idx]);
            end
            if (issue0_fire) begin
                $display("DP_ISSUE0 cyc=%0t rob=%0d pc=0x%08h inst=0x%08h kind=%0d src1p=%0d src1=0x%08h src2p=%0d src2=0x%08h dstp=%0d cid=%0d",
                         $time, iq_rob_id_q[issue0_idx], iq_pc_q[issue0_idx],
                         iq_inst_q[issue0_idx], iq_kind_q[issue0_idx],
                         iq_src1_preg_q[issue0_idx], iq_src1_data_q[issue0_idx],
                         iq_src2_preg_q[issue0_idx], iq_src2_data_q[issue0_idx],
                         iq_dst_preg_q[issue0_idx], iq_legacy_commit_id_q[issue0_idx]);
            end
            if (issue1_fire) begin
                $display("DP_ISSUE1 cyc=%0t rob=%0d pc=0x%08h inst=0x%08h kind=%0d src1p=%0d src1=0x%08h src2p=%0d src2=0x%08h dstp=%0d cid=%0d",
                         $time, iq_rob_id_q[issue1_idx], iq_pc_q[issue1_idx],
                         iq_inst_q[issue1_idx], iq_kind_q[issue1_idx],
                         iq_src1_preg_q[issue1_idx], iq_src1_data_q[issue1_idx],
                         iq_src2_preg_q[issue1_idx], iq_src2_data_q[issue1_idx],
                         iq_dst_preg_q[issue1_idx], iq_legacy_commit_id_q[issue1_idx]);
            end
        end
    end
`endif

endmodule
