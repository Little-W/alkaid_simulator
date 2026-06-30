/*
 The MIT License (MIT)

 Copyright (c) 2025 Yusen Wang @yusen.w@qq.com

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

module dispatch_rs #(
    parameter int unsigned RS_DEPTH = `OOO_RS_DEPTH,
    parameter int unsigned RS_IDX_WIDTH = $clog2(RS_DEPTH),
    parameter int unsigned RS_COUNT_WIDTH = $clog2(RS_DEPTH + 1),
    parameter int unsigned RS_AGE_WIDTH = 8
) (
    input wire clk,
    input wire rst_n,
    input wire flush_i,

    input wire                          enq0_valid_i,
    output wire                         enq0_ready_o,
    input wire [`DECINFO_WIDTH-1:0]     enq0_dec_info_bus_i,
    input wire [`REG_DATA_WIDTH-1:0]    enq0_dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0]   enq0_pc_i,
    input wire [`INST_DATA_WIDTH-1:0]   enq0_inst_i,
    input wire                          enq0_inst_len_2_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] enq0_ex_info_bus_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   enq0_commit_id_i,
    input wire [`REG_ADDR_WIDTH-1:0]    enq0_rd_i,
    input wire                          enq0_rd_we_i,
    input wire [`REG_DATA_WIDTH-1:0]    enq0_rs1_value_i,
    input wire [`REG_DATA_WIDTH-1:0]    enq0_rs2_value_i,
    input wire                          enq0_rs1_ready_i,
    input wire                          enq0_rs2_ready_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   enq0_rs1_tag_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   enq0_rs2_tag_i,
    input wire                          enq0_can_ex0_i,
    input wire                          enq0_can_ex1_i,
    input wire                          enq0_is_mem_i,
    input wire                          enq0_is_branch_i,
    input wire                          enq0_is_mul_i,
    input wire                          enq0_is_barrier_i,
    input wire                          enq0_pred_branch_i,
    input wire                          enq0_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0]   enq0_pred_target_i,
    input wire                          enq0_illegal_inst_i,

    input wire                          enq1_valid_i,
    output wire                         enq1_ready_o,
    input wire [`DECINFO_WIDTH-1:0]     enq1_dec_info_bus_i,
    input wire [`REG_DATA_WIDTH-1:0]    enq1_dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0]   enq1_pc_i,
    input wire [`INST_DATA_WIDTH-1:0]   enq1_inst_i,
    input wire                          enq1_inst_len_2_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] enq1_ex_info_bus_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   enq1_commit_id_i,
    input wire [`REG_ADDR_WIDTH-1:0]    enq1_rd_i,
    input wire                          enq1_rd_we_i,
    input wire [`REG_DATA_WIDTH-1:0]    enq1_rs1_value_i,
    input wire [`REG_DATA_WIDTH-1:0]    enq1_rs2_value_i,
    input wire                          enq1_rs1_ready_i,
    input wire                          enq1_rs2_ready_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   enq1_rs1_tag_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   enq1_rs2_tag_i,
    input wire                          enq1_can_ex0_i,
    input wire                          enq1_can_ex1_i,
    input wire                          enq1_is_mem_i,
    input wire                          enq1_is_branch_i,
    input wire                          enq1_is_mul_i,
    input wire                          enq1_is_barrier_i,
    input wire                          enq1_pred_branch_i,
    input wire                          enq1_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0]   enq1_pred_target_i,
    input wire                          enq1_illegal_inst_i,

    input wire                         wake0_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  wake0_tag_i,
    input wire [`REG_DATA_WIDTH-1:0]   wake0_data_i,
    input wire                         wake1_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  wake1_tag_i,
    input wire [`REG_DATA_WIDTH-1:0]   wake1_data_i,
    input wire                         wake2_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  wake2_tag_i,
    input wire [`REG_DATA_WIDTH-1:0]   wake2_data_i,
    input wire                         wake3_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  wake3_tag_i,
    input wire [`REG_DATA_WIDTH-1:0]   wake3_data_i,
    input wire                         wake4_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  wake4_tag_i,
    input wire [`REG_DATA_WIDTH-1:0]   wake4_data_i,

    output wire                         issue0_valid_o,
    input wire                          issue0_ready_i,
    output wire                         issue0_pipe_ex1_o,
    output wire [`DECINFO_WIDTH-1:0]    issue0_dec_info_bus_o,
    output wire [`REG_DATA_WIDTH-1:0]   issue0_dec_imm_o,
    output wire [`INST_ADDR_WIDTH-1:0]  issue0_pc_o,
    output wire [`INST_DATA_WIDTH-1:0]  issue0_inst_o,
    output wire                         issue0_inst_len_2_o,
    output wire [`EX_INFO_BUS_WIDTH-1:0] issue0_ex_info_bus_o,
    output wire [`COMMIT_ID_WIDTH-1:0]  issue0_commit_id_o,
    output wire [`REG_ADDR_WIDTH-1:0]   issue0_rd_o,
    output wire                         issue0_rd_we_o,
    output wire [`REG_DATA_WIDTH-1:0]   issue0_rs1_value_o,
    output wire [`REG_DATA_WIDTH-1:0]   issue0_rs2_value_o,
    output wire                         issue0_is_mem_o,
    output wire                         issue0_is_branch_o,
    output wire                         issue0_is_mul_o,
    output wire                         issue0_is_barrier_o,
    output wire                         issue0_pred_branch_o,
    output wire                         issue0_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0]  issue0_pred_target_o,
    output wire                         issue0_illegal_inst_o,

    output wire                         issue1_valid_o,
    input wire                          issue1_ready_i,
    output wire                         issue1_pipe_ex1_o,
    output wire [`DECINFO_WIDTH-1:0]    issue1_dec_info_bus_o,
    output wire [`REG_DATA_WIDTH-1:0]   issue1_dec_imm_o,
    output wire [`INST_ADDR_WIDTH-1:0]  issue1_pc_o,
    output wire [`INST_DATA_WIDTH-1:0]  issue1_inst_o,
    output wire                         issue1_inst_len_2_o,
    output wire [`EX_INFO_BUS_WIDTH-1:0] issue1_ex_info_bus_o,
    output wire [`COMMIT_ID_WIDTH-1:0]  issue1_commit_id_o,
    output wire [`REG_ADDR_WIDTH-1:0]   issue1_rd_o,
    output wire                         issue1_rd_we_o,
    output wire [`REG_DATA_WIDTH-1:0]   issue1_rs1_value_o,
    output wire [`REG_DATA_WIDTH-1:0]   issue1_rs2_value_o,
    output wire                         issue1_is_mem_o,
    output wire                         issue1_is_branch_o,
    output wire                         issue1_is_mul_o,
    output wire                         issue1_is_barrier_o,
    output wire                         issue1_pred_branch_o,
    output wire                         issue1_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0]  issue1_pred_target_o,
    output wire                         issue1_illegal_inst_o,

    output wire [RS_COUNT_WIDTH-1:0]    used_count_o
);

    logic [RS_DEPTH-1:0] valid_q;
    logic [RS_DEPTH-1:0] src1_ready_q;
    logic [RS_DEPTH-1:0] src2_ready_q;
    logic [RS_DEPTH-1:0] rd_we_q;
    logic [RS_DEPTH-1:0] inst_len_2_q;
    logic [RS_DEPTH-1:0] can_ex0_q;
    logic [RS_DEPTH-1:0] can_ex1_q;
    logic [RS_DEPTH-1:0] is_mem_q;
    logic [RS_DEPTH-1:0] is_branch_q;
    logic [RS_DEPTH-1:0] is_mul_q;
    logic [RS_DEPTH-1:0] is_barrier_q;
    logic [RS_DEPTH-1:0] pred_branch_q;
    logic [RS_DEPTH-1:0] pred_jalr_q;
    logic [RS_DEPTH-1:0] illegal_inst_q;

    logic [`DECINFO_WIDTH-1:0]     dec_info_q [0:RS_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0]    dec_imm_q [0:RS_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0]   pc_q [0:RS_DEPTH-1];
    logic [`INST_DATA_WIDTH-1:0]   inst_q [0:RS_DEPTH-1];
    logic [`EX_INFO_BUS_WIDTH-1:0] ex_info_q [0:RS_DEPTH-1];
    logic [`COMMIT_ID_WIDTH-1:0]   commit_id_q [0:RS_DEPTH-1];
    logic [`REG_ADDR_WIDTH-1:0]    rd_q [0:RS_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0]    src1_value_q [0:RS_DEPTH-1];
    logic [`REG_DATA_WIDTH-1:0]    src2_value_q [0:RS_DEPTH-1];
    logic [`COMMIT_ID_WIDTH-1:0]   src1_tag_q [0:RS_DEPTH-1];
    logic [`COMMIT_ID_WIDTH-1:0]   src2_tag_q [0:RS_DEPTH-1];
    logic [`INST_ADDR_WIDTH-1:0]   pred_target_q [0:RS_DEPTH-1];
    logic [RS_AGE_WIDTH-1:0]       age_q [0:RS_DEPTH-1];

    logic [RS_AGE_WIDTH-1:0]       alloc_age_q;
    logic [RS_COUNT_WIDTH-1:0]     used_count_q;
    localparam logic [RS_COUNT_WIDTH-1:0] RS_DEPTH_COUNT =
        RS_COUNT_WIDTH'(RS_DEPTH);

    function automatic logic wake_hit(
        input logic ready,
        input logic [`COMMIT_ID_WIDTH-1:0] tag
    );
        begin
            wake_hit = !ready &&
                ((wake0_valid_i && (wake0_tag_i == tag)) ||
                 (wake1_valid_i && (wake1_tag_i == tag)) ||
                 (wake2_valid_i && (wake2_tag_i == tag)) ||
                 (wake3_valid_i && (wake3_tag_i == tag)) ||
                 (wake4_valid_i && (wake4_tag_i == tag)));
        end
    endfunction

    function automatic logic [`REG_DATA_WIDTH-1:0] wake_value(
        input logic [`REG_DATA_WIDTH-1:0] current_value,
        input logic [`COMMIT_ID_WIDTH-1:0] tag
    );
        begin
            if (wake0_valid_i && (wake0_tag_i == tag)) begin
                wake_value = wake0_data_i;
            end else if (wake1_valid_i && (wake1_tag_i == tag)) begin
                wake_value = wake1_data_i;
            end else if (wake2_valid_i && (wake2_tag_i == tag)) begin
                wake_value = wake2_data_i;
            end else if (wake3_valid_i && (wake3_tag_i == tag)) begin
                wake_value = wake3_data_i;
            end else if (wake4_valid_i && (wake4_tag_i == tag)) begin
                wake_value = wake4_data_i;
            end else begin
                wake_value = current_value;
            end
        end
    endfunction

    logic [RS_DEPTH-1:0] older_valid_vec;
    logic [RS_DEPTH-1:0] older_barrier_vec;
    logic oldest_valid_found;
    logic oldest_barrier_found;
    logic [RS_AGE_WIDTH-1:0] oldest_valid_age;
    logic [RS_AGE_WIDTH-1:0] oldest_barrier_age;
    integer age_i;

    always_comb begin
        older_valid_vec = {RS_DEPTH{1'b0}};
        older_barrier_vec = {RS_DEPTH{1'b0}};
        oldest_valid_found = 1'b0;
        oldest_barrier_found = 1'b0;
        oldest_valid_age = {RS_AGE_WIDTH{1'b1}};
        oldest_barrier_age = {RS_AGE_WIDTH{1'b1}};

        for (age_i = 0; age_i < RS_DEPTH; age_i = age_i + 1) begin
            if (valid_q[age_i]) begin
                if (!oldest_valid_found ||
                    (age_q[age_i] < oldest_valid_age)) begin
                    oldest_valid_found = 1'b1;
                    oldest_valid_age = age_q[age_i];
                end

                if (is_barrier_q[age_i] &&
                    (!oldest_barrier_found ||
                     (age_q[age_i] < oldest_barrier_age))) begin
                    oldest_barrier_found = 1'b1;
                    oldest_barrier_age = age_q[age_i];
                end
            end
        end

        for (age_i = 0; age_i < RS_DEPTH; age_i = age_i + 1) begin
            if (valid_q[age_i]) begin
                older_valid_vec[age_i] =
                    oldest_valid_found && (oldest_valid_age < age_q[age_i]);
                older_barrier_vec[age_i] =
                    oldest_barrier_found && (oldest_barrier_age < age_q[age_i]);
            end
        end
    end

    logic [RS_DEPTH-1:0] ready_vec;
    genvar ready_i;
    generate
        for (ready_i = 0; ready_i < RS_DEPTH; ready_i = ready_i + 1) begin : ready_gen
            assign ready_vec[ready_i] =
                valid_q[ready_i] &&
                src1_ready_q[ready_i] &&
                src2_ready_q[ready_i] &&
                (can_ex0_q[ready_i] || can_ex1_q[ready_i]) &&
                !older_barrier_vec[ready_i] &&
                (!is_barrier_q[ready_i] || !older_valid_vec[ready_i]);
        end
    endgenerate

    logic                    issue0_found;
    logic [RS_IDX_WIDTH-1:0] issue0_idx;
    logic [RS_AGE_WIDTH-1:0] issue0_age;
    integer                  issue0_i;

    always_comb begin
        issue0_found = 1'b0;
        issue0_idx = {RS_IDX_WIDTH{1'b0}};
        issue0_age = {RS_AGE_WIDTH{1'b1}};

        for (issue0_i = 0; issue0_i < RS_DEPTH; issue0_i = issue0_i + 1) begin
            if (ready_vec[issue0_i] &&
                (!issue0_found || (age_q[issue0_i] < issue0_age))) begin
                issue0_found = 1'b1;
                issue0_idx = issue0_i[RS_IDX_WIDTH-1:0];
                issue0_age = age_q[issue0_i];
            end
        end
    end

    wire issue0_use_ex1 =
        issue0_found &&
        ((is_mem_q[issue0_idx] || is_mul_q[issue0_idx] ||
          !can_ex0_q[issue0_idx]) &&
         can_ex1_q[issue0_idx]);
    wire issue0_use_ex0 = issue0_found && !issue0_use_ex1;

    logic                    issue1_found;
    logic [RS_IDX_WIDTH-1:0] issue1_idx;
    logic [RS_AGE_WIDTH-1:0] issue1_age;
    logic                    issue1_use_ex1;
    logic                    issue1_candidate_use_ex1;
    logic                    issue1_resource_ok;
    logic                    issue1_same_rd_block;
    integer                  issue1_i;

    always_comb begin
        issue1_found = 1'b0;
        issue1_idx = {RS_IDX_WIDTH{1'b0}};
        issue1_age = {RS_AGE_WIDTH{1'b1}};
        issue1_use_ex1 = 1'b0;

        for (issue1_i = 0; issue1_i < RS_DEPTH; issue1_i = issue1_i + 1) begin
            issue1_candidate_use_ex1 = 1'b0;
            issue1_resource_ok = 1'b0;
            issue1_same_rd_block = 1'b0;

            if (ready_vec[issue1_i] &&
                (!issue0_found ||
                 (issue1_i[RS_IDX_WIDTH-1:0] != issue0_idx))) begin
                if (issue0_use_ex1) begin
                    issue1_resource_ok = can_ex0_q[issue1_i];
                    issue1_candidate_use_ex1 = 1'b0;
                end else begin
                    issue1_resource_ok = can_ex1_q[issue1_i];
                    issue1_candidate_use_ex1 = 1'b1;
                end

                issue1_same_rd_block =
                    issue0_found &&
                    rd_we_q[issue0_idx] && rd_we_q[issue1_i] &&
                    (rd_q[issue0_idx] != `ZeroReg) &&
                    (rd_q[issue0_idx] == rd_q[issue1_i]);
            end

            if (ready_vec[issue1_i] &&
                issue1_resource_ok &&
                !issue1_same_rd_block &&
                (!issue0_found ||
                 (issue1_i[RS_IDX_WIDTH-1:0] != issue0_idx)) &&
                (!issue1_found || (age_q[issue1_i] < issue1_age))) begin
                issue1_found = 1'b1;
                issue1_idx = issue1_i[RS_IDX_WIDTH-1:0];
                issue1_age = age_q[issue1_i];
                issue1_use_ex1 = issue1_candidate_use_ex1;
            end
        end
    end

    assign issue0_valid_o = issue0_found;
    assign issue1_valid_o = issue1_found;
    assign issue0_pipe_ex1_o = issue0_use_ex1;
    assign issue1_pipe_ex1_o = issue1_use_ex1;
    assign used_count_o = used_count_q;

    assign issue0_dec_info_bus_o = dec_info_q[issue0_idx];
    assign issue0_dec_imm_o = dec_imm_q[issue0_idx];
    assign issue0_pc_o = pc_q[issue0_idx];
    assign issue0_inst_o = inst_q[issue0_idx];
    assign issue0_inst_len_2_o = inst_len_2_q[issue0_idx];
    assign issue0_ex_info_bus_o = ex_info_q[issue0_idx];
    assign issue0_commit_id_o = commit_id_q[issue0_idx];
    assign issue0_rd_o = rd_q[issue0_idx];
    assign issue0_rd_we_o = rd_we_q[issue0_idx];
    assign issue0_rs1_value_o = src1_value_q[issue0_idx];
    assign issue0_rs2_value_o = src2_value_q[issue0_idx];
    assign issue0_is_mem_o = is_mem_q[issue0_idx];
    assign issue0_is_branch_o = is_branch_q[issue0_idx];
    assign issue0_is_mul_o = is_mul_q[issue0_idx];
    assign issue0_is_barrier_o = is_barrier_q[issue0_idx];
    assign issue0_pred_branch_o = pred_branch_q[issue0_idx];
    assign issue0_pred_jalr_o = pred_jalr_q[issue0_idx];
    assign issue0_pred_target_o = pred_target_q[issue0_idx];
    assign issue0_illegal_inst_o = illegal_inst_q[issue0_idx];

    assign issue1_dec_info_bus_o = dec_info_q[issue1_idx];
    assign issue1_dec_imm_o = dec_imm_q[issue1_idx];
    assign issue1_pc_o = pc_q[issue1_idx];
    assign issue1_inst_o = inst_q[issue1_idx];
    assign issue1_inst_len_2_o = inst_len_2_q[issue1_idx];
    assign issue1_ex_info_bus_o = ex_info_q[issue1_idx];
    assign issue1_commit_id_o = commit_id_q[issue1_idx];
    assign issue1_rd_o = rd_q[issue1_idx];
    assign issue1_rd_we_o = rd_we_q[issue1_idx];
    assign issue1_rs1_value_o = src1_value_q[issue1_idx];
    assign issue1_rs2_value_o = src2_value_q[issue1_idx];
    assign issue1_is_mem_o = is_mem_q[issue1_idx];
    assign issue1_is_branch_o = is_branch_q[issue1_idx];
    assign issue1_is_mul_o = is_mul_q[issue1_idx];
    assign issue1_is_barrier_o = is_barrier_q[issue1_idx];
    assign issue1_pred_branch_o = pred_branch_q[issue1_idx];
    assign issue1_pred_jalr_o = pred_jalr_q[issue1_idx];
    assign issue1_pred_target_o = pred_target_q[issue1_idx];
    assign issue1_illegal_inst_o = illegal_inst_q[issue1_idx];

    wire issue0_fire = issue0_valid_o && issue0_ready_i;
    wire issue1_fire = issue1_valid_o && issue1_ready_i;
    wire enq0_fire = enq0_valid_i && enq0_ready_o;
    wire enq1_fire = enq1_valid_i && enq1_ready_o;

    logic [RS_DEPTH-1:0] issue_free_mask;
    assign issue_free_mask =
        ((issue0_fire ? ({{(RS_DEPTH-1){1'b0}}, 1'b1} << issue0_idx) :
                         {RS_DEPTH{1'b0}}) |
         (issue1_fire ? ({{(RS_DEPTH-1){1'b0}}, 1'b1} << issue1_idx) :
                         {RS_DEPTH{1'b0}}));

    wire [RS_COUNT_WIDTH-1:0] free_count =
        RS_DEPTH_COUNT - used_count_q +
        {{(RS_COUNT_WIDTH-1){1'b0}}, issue0_fire} +
        {{(RS_COUNT_WIDTH-1){1'b0}}, issue1_fire};

    assign enq0_ready_o = free_count != {RS_COUNT_WIDTH{1'b0}};
    assign enq1_ready_o =
        enq0_fire && (free_count > {{(RS_COUNT_WIDTH-1){1'b0}}, 1'b1});

    logic [RS_DEPTH-1:0] alloc_free_mask;
    logic [RS_IDX_WIDTH-1:0] free0_idx;
    logic [RS_IDX_WIDTH-1:0] free1_idx;
    logic free0_found;
    logic free1_found;
    integer free_i;

    always_comb begin
        alloc_free_mask = ~valid_q | issue_free_mask;
        free0_idx = {RS_IDX_WIDTH{1'b0}};
        free1_idx = {RS_IDX_WIDTH{1'b0}};
        free0_found = 1'b0;
        free1_found = 1'b0;

        for (free_i = 0; free_i < RS_DEPTH; free_i = free_i + 1) begin
            if (!free0_found && alloc_free_mask[free_i]) begin
                free0_found = 1'b1;
                free0_idx = free_i[RS_IDX_WIDTH-1:0];
            end else if (!free1_found && alloc_free_mask[free_i]) begin
                free1_found = 1'b1;
                free1_idx = free_i[RS_IDX_WIDTH-1:0];
            end
        end
    end

    wire enq0_rs1_ready =
        enq0_rs1_ready_i || wake_hit(enq0_rs1_ready_i, enq0_rs1_tag_i);
    wire enq0_rs2_ready =
        enq0_rs2_ready_i || wake_hit(enq0_rs2_ready_i, enq0_rs2_tag_i);
    wire [`REG_DATA_WIDTH-1:0] enq0_rs1_value =
        wake_value(enq0_rs1_value_i, enq0_rs1_tag_i);
    wire [`REG_DATA_WIDTH-1:0] enq0_rs2_value =
        wake_value(enq0_rs2_value_i, enq0_rs2_tag_i);

    wire enq1_rs1_dep_enq0 =
        enq0_fire && enq0_rd_we_i && (enq0_rd_i != `ZeroReg) &&
        !enq1_rs1_ready_i && (enq1_rs1_tag_i == enq0_commit_id_i);
    wire enq1_rs2_dep_enq0 =
        enq0_fire && enq0_rd_we_i && (enq0_rd_i != `ZeroReg) &&
        !enq1_rs2_ready_i && (enq1_rs2_tag_i == enq0_commit_id_i);
    wire enq1_rs1_ready =
        (enq1_rs1_ready_i && !enq1_rs1_dep_enq0) ||
        wake_hit(enq1_rs1_ready_i, enq1_rs1_tag_i);
    wire enq1_rs2_ready =
        (enq1_rs2_ready_i && !enq1_rs2_dep_enq0) ||
        wake_hit(enq1_rs2_ready_i, enq1_rs2_tag_i);
    wire [`REG_DATA_WIDTH-1:0] enq1_rs1_value =
        wake_value(enq1_rs1_value_i, enq1_rs1_tag_i);
    wire [`REG_DATA_WIDTH-1:0] enq1_rs2_value =
        wake_value(enq1_rs2_value_i, enq1_rs2_tag_i);

    integer status_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_q <= {RS_DEPTH{1'b0}};
            src1_ready_q <= {RS_DEPTH{1'b0}};
            src2_ready_q <= {RS_DEPTH{1'b0}};
            alloc_age_q <= {RS_AGE_WIDTH{1'b0}};
            used_count_q <= {RS_COUNT_WIDTH{1'b0}};
        end else if (flush_i) begin
            valid_q <= {RS_DEPTH{1'b0}};
            src1_ready_q <= {RS_DEPTH{1'b0}};
            src2_ready_q <= {RS_DEPTH{1'b0}};
            used_count_q <= {RS_COUNT_WIDTH{1'b0}};
        end else begin
            for (status_i = 0; status_i < RS_DEPTH; status_i = status_i + 1) begin
                if (valid_q[status_i]) begin
                    if (!src1_ready_q[status_i] &&
                        wake_hit(src1_ready_q[status_i], src1_tag_q[status_i])) begin
                        src1_ready_q[status_i] <= 1'b1;
                    end

                    if (!src2_ready_q[status_i] &&
                        wake_hit(src2_ready_q[status_i], src2_tag_q[status_i])) begin
                        src2_ready_q[status_i] <= 1'b1;
                    end
                end
            end

            if (issue0_fire) begin
                valid_q[issue0_idx] <= 1'b0;
                src1_ready_q[issue0_idx] <= 1'b0;
                src2_ready_q[issue0_idx] <= 1'b0;
            end

            if (issue1_fire) begin
                valid_q[issue1_idx] <= 1'b0;
                src1_ready_q[issue1_idx] <= 1'b0;
                src2_ready_q[issue1_idx] <= 1'b0;
            end

            if (enq0_fire) begin
                valid_q[free0_idx] <= 1'b1;
                src1_ready_q[free0_idx] <= enq0_rs1_ready;
                src2_ready_q[free0_idx] <= enq0_rs2_ready;
            end

            if (enq1_fire) begin
                valid_q[free1_idx] <= 1'b1;
                src1_ready_q[free1_idx] <= enq1_rs1_ready;
                src2_ready_q[free1_idx] <= enq1_rs2_ready;
            end

            if (enq0_fire || enq1_fire) begin
                alloc_age_q <=
                    alloc_age_q +
                    {{(RS_AGE_WIDTH-1){1'b0}}, enq0_fire} +
                    {{(RS_AGE_WIDTH-1){1'b0}}, enq1_fire};
            end

            used_count_q <=
                used_count_q +
                {{(RS_COUNT_WIDTH-1){1'b0}}, enq0_fire} +
                {{(RS_COUNT_WIDTH-1){1'b0}}, enq1_fire} -
                {{(RS_COUNT_WIDTH-1){1'b0}}, issue0_fire} -
                {{(RS_COUNT_WIDTH-1){1'b0}}, issue1_fire};
        end
    end

    integer payload_i;
    always_ff @(posedge clk) begin
        for (payload_i = 0; payload_i < RS_DEPTH; payload_i = payload_i + 1) begin
            if (valid_q[payload_i]) begin
                if (!src1_ready_q[payload_i]) begin
                    src1_value_q[payload_i] <=
                        wake_value(src1_value_q[payload_i], src1_tag_q[payload_i]);
                end

                if (!src2_ready_q[payload_i]) begin
                    src2_value_q[payload_i] <=
                        wake_value(src2_value_q[payload_i], src2_tag_q[payload_i]);
                end
            end
        end

        if (enq0_fire) begin
            dec_info_q[free0_idx] <= enq0_dec_info_bus_i;
            dec_imm_q[free0_idx] <= enq0_dec_imm_i;
            pc_q[free0_idx] <= enq0_pc_i;
            inst_q[free0_idx] <= enq0_inst_i;
            inst_len_2_q[free0_idx] <= enq0_inst_len_2_i;
            ex_info_q[free0_idx] <= enq0_ex_info_bus_i;
            commit_id_q[free0_idx] <= enq0_commit_id_i;
            rd_q[free0_idx] <= enq0_rd_i;
            rd_we_q[free0_idx] <= enq0_rd_we_i;
            src1_value_q[free0_idx] <= enq0_rs1_value;
            src2_value_q[free0_idx] <= enq0_rs2_value;
            src1_tag_q[free0_idx] <= enq0_rs1_tag_i;
            src2_tag_q[free0_idx] <= enq0_rs2_tag_i;
            can_ex0_q[free0_idx] <= enq0_can_ex0_i;
            can_ex1_q[free0_idx] <= enq0_can_ex1_i;
            is_mem_q[free0_idx] <= enq0_is_mem_i;
            is_branch_q[free0_idx] <= enq0_is_branch_i;
            is_mul_q[free0_idx] <= enq0_is_mul_i;
            is_barrier_q[free0_idx] <= enq0_is_barrier_i;
            pred_branch_q[free0_idx] <= enq0_pred_branch_i;
            pred_jalr_q[free0_idx] <= enq0_pred_jalr_i;
            pred_target_q[free0_idx] <= enq0_pred_target_i;
            illegal_inst_q[free0_idx] <= enq0_illegal_inst_i;
            age_q[free0_idx] <= alloc_age_q;
        end

        if (enq1_fire) begin
            dec_info_q[free1_idx] <= enq1_dec_info_bus_i;
            dec_imm_q[free1_idx] <= enq1_dec_imm_i;
            pc_q[free1_idx] <= enq1_pc_i;
            inst_q[free1_idx] <= enq1_inst_i;
            inst_len_2_q[free1_idx] <= enq1_inst_len_2_i;
            ex_info_q[free1_idx] <= enq1_ex_info_bus_i;
            commit_id_q[free1_idx] <= enq1_commit_id_i;
            rd_q[free1_idx] <= enq1_rd_i;
            rd_we_q[free1_idx] <= enq1_rd_we_i;
            src1_value_q[free1_idx] <= enq1_rs1_value;
            src2_value_q[free1_idx] <= enq1_rs2_value;
            src1_tag_q[free1_idx] <= enq1_rs1_tag_i;
            src2_tag_q[free1_idx] <= enq1_rs2_tag_i;
            can_ex0_q[free1_idx] <= enq1_can_ex0_i;
            can_ex1_q[free1_idx] <= enq1_can_ex1_i;
            is_mem_q[free1_idx] <= enq1_is_mem_i;
            is_branch_q[free1_idx] <= enq1_is_branch_i;
            is_mul_q[free1_idx] <= enq1_is_mul_i;
            is_barrier_q[free1_idx] <= enq1_is_barrier_i;
            pred_branch_q[free1_idx] <= enq1_pred_branch_i;
            pred_jalr_q[free1_idx] <= enq1_pred_jalr_i;
            pred_target_q[free1_idx] <= enq1_pred_target_i;
            illegal_inst_q[free1_idx] <= enq1_illegal_inst_i;
            age_q[free1_idx] <= alloc_age_q +
                {{(RS_AGE_WIDTH-1){1'b0}}, enq0_fire};
        end
    end

`ifndef SYNTHESIS
    always_ff @(posedge clk) begin
        if (rst_n && !flush_i) begin
            assert (used_count_q <= RS_DEPTH_COUNT);
            assert (!(issue1_fire && !issue0_found));
            assert (!(enq1_fire && !enq0_fire));
        end
    end
`endif

endmodule
