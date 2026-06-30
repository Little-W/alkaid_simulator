/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com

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

// 冒险检测单元 - 乱序发射记分牌
module hdu (
    input wire clk,
    input wire rst_n,

    // 查询指令信息
    input wire                          rd_we_valid,  // 实际发射/分配有效
    input wire [   `REG_ADDR_WIDTH-1:0] rd_addr,     // 查询指令写寄存器地址
    input wire [   `REG_ADDR_WIDTH-1:0] rs1_addr,
    input wire [   `REG_ADDR_WIDTH-1:0] rs2_addr,
    input wire                          rd_we,
    input wire                          rs1_re,
    input wire                          rs2_re,
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus,
    input wire                          inst_valid_i,
    input wire                          is_mem_inst_i,
    input wire                          is_mem_store_i,
    input wire                          bjp_cond_compare_i,
    input wire                          full_barrier_i,
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] agu_forward_valid_i,
    input wire                          lsu_load_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   lsu_load_bypass_id_i,
    input wire                          lsu_load_bypass_bank_i,
    input wire                          mul_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   mul_bypass_id_i,
    input wire                          mul_bypass_bank_i,

    // 实际发射/分配指令信息
    input wire [   `REG_ADDR_WIDTH-1:0] alloc_rd_addr_i,
    input wire                          alloc_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i,
    input wire                          alloc_alu_bank_valid_i,
    input wire                          wake_alu_bank_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   wake_alu_bank_id_i,
    input wire                          rd_we_valid2_i,
    input wire [   `REG_ADDR_WIDTH-1:0] alloc2_rd_addr_i,
    input wire                          alloc2_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc2_ex_info_bus_i,
    input wire                          alloc2_alu_bank_valid_i,

    // 第二发射槽只读查询：只判断是否可安全读取寄存器堆，不生成旁路选择。
    input wire                          lane1_query_valid_i,
    input wire [   `REG_ADDR_WIDTH-1:0] lane1_rs1_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] lane1_rs2_addr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] lane1_rd_addr_i,
    input wire                          lane1_rs1_re_i,
    input wire                          lane1_rs2_re_i,
    input wire                          lane1_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] lane1_ex_info_bus_i,
    input wire                          lane1_is_mem_store_i,

    // 长指令完成信号
    input wire                        commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire                        commit2_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit2_id_i,

    // 控制信号
    input wire flush_pop_i,
    input wire flush_id_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id_i,
    input wire flush_id2_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id2_i,
    input wire flush_id3_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id3_i,
    input wire flush_id4_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id4_i,
    input wire flush_id5_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] flush_id5_i,
    input wire [(1 << `COMMIT_ID_WIDTH)-1:0] flush_mask_i,

    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id2_o,
    output wire                        fifo_two_free_o,
    output wire long_inst_atom_lock_o,
    output wire non_alu_busy_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire bypass_bank_op1_o,
    output wire bypass_bank_op2_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op2_o,
    output wire lane1_bypass_bank_op1_o,
    output wire lane1_bypass_bank_op2_o,
    output wire alu_result_bank_o,
    output wire alu_result_bank2_o,

    // 乱序发射队列使用的显式相关信息
    output wire waw_hazard_o,
    output wire waw_blocked_o,
    output wire fifo_full_o,
    output wire struct_hazard_o,
    output wire barrier_hazard_o,
    output wire raw_hazard_o,
    output wire hazard_blocked_o,
    output wire rs1_dep_blocked_o,
    output wire rs2_dep_blocked_o,
    output wire agu_forward_op1_o,
    output wire rs1_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o,
    output wire rs1_dep_has_older_o,
    output wire rs2_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o,
    output wire rs2_dep_has_older_o,
    output wire lane1_rs1_dep_valid_o,
    output wire lane1_rs1_dep_blocked_o,
    output wire [`COMMIT_ID_WIDTH-1:0] lane1_rs1_dep_id_o,
    output wire lane1_rs2_dep_valid_o,
    output wire lane1_rs2_dep_blocked_o,
    output wire [`COMMIT_ID_WIDTH-1:0] lane1_rs2_dep_id_o,
    output wire lane1_raw_hazard_o,
    output wire lane1_waw_hazard_o
);

    localparam int FIFO_DEPTH = (1 << `COMMIT_ID_WIDTH);

    reg [FIFO_DEPTH-1:0] fifo_valid;
    reg [FIFO_DEPTH-1:0] fifo_latest;
    reg [`REG_ADDR_WIDTH-1:0] fifo_rd_addr [0:FIFO_DEPTH-1];
    reg [`EX_INFO_BUS_WIDTH-1:0] fifo_exu_type [0:FIFO_DEPTH-1];

    reg       prev_fifo_push_valid;
    reg [`COMMIT_ID_WIDTH-1:0] prev_fifo_push_id;
    reg       prev_fifo_push2_valid;
    reg [`COMMIT_ID_WIDTH-1:0] prev_fifo_push2_id;

    reg                         alu_alloc_bank;
    reg [FIFO_DEPTH-1:0]        fifo_alu_bank_valid;
    reg [FIFO_DEPTH-1:0]        fifo_alu_bank_id;
    reg [FIFO_DEPTH-1:0]        fifo_lsu_bank_valid;
    reg [FIFO_DEPTH-1:0]        fifo_lsu_bank_id;
    reg [FIFO_DEPTH-1:0]        fifo_mul_bank_valid;
    reg [FIFO_DEPTH-1:0]        fifo_mul_bank_id;

    wire rollback_last_push = flush_pop_i && prev_fifo_push_valid;
    wire rollback_last_push2 = flush_pop_i && prev_fifo_push2_valid;
    wire flush_id_active = flush_id_valid_i && fifo_valid[flush_id_i];
    wire flush_id2_active = flush_id2_valid_i && fifo_valid[flush_id2_i];
    wire flush_id3_active = flush_id3_valid_i && fifo_valid[flush_id3_i];
    wire flush_id4_active = flush_id4_valid_i && fifo_valid[flush_id4_i];
    wire flush_id5_active = flush_id5_valid_i && fifo_valid[flush_id5_i];

    wire [FIFO_DEPTH-1:0] slot_free;
    genvar slot_i;
    generate
        for (slot_i = 0; slot_i < FIFO_DEPTH; slot_i = slot_i + 1) begin : free_slot_gen
            assign slot_free[slot_i] = !fifo_valid[slot_i] ||
                                       flush_mask_i[slot_i] ||
                                       (flush_id_valid_i && (flush_id_i == slot_i)) ||
                                       (flush_id2_valid_i && (flush_id2_i == slot_i)) ||
                                       (flush_id3_valid_i && (flush_id3_i == slot_i)) ||
                                       (flush_id4_valid_i && (flush_id4_i == slot_i)) ||
                                       (flush_id5_valid_i && (flush_id5_i == slot_i)) ||
                                       (commit_valid_i && (commit_id_i == slot_i)) ||
                                       (commit2_valid_i && (commit2_id_i == slot_i));
        end
    endgenerate

    logic [`COMMIT_ID_WIDTH-1:0] free_commit_id;
    logic [`COMMIT_ID_WIDTH-1:0] free_commit_id2;
    logic                        free_commit_found;
    logic                        free_commit_found2;
    integer                      free_enc_i;

    always_comb begin
        free_commit_id    = {`COMMIT_ID_WIDTH{1'b0}};
        free_commit_id2   = {`COMMIT_ID_WIDTH{1'b0}};
        free_commit_found = 1'b0;
        free_commit_found2 = 1'b0;

        for (free_enc_i = 0; free_enc_i < FIFO_DEPTH; free_enc_i = free_enc_i + 1) begin
            if (!free_commit_found && slot_free[free_enc_i]) begin
                free_commit_id    = free_enc_i[`COMMIT_ID_WIDTH-1:0];
                free_commit_found = 1'b1;
            end else if (free_commit_found && !free_commit_found2 && slot_free[free_enc_i]) begin
                free_commit_id2    = free_enc_i[`COMMIT_ID_WIDTH-1:0];
                free_commit_found2 = 1'b1;
            end
        end
    end

    assign fifo_full_o = ~(|slot_free);
    assign commit_id_o = free_commit_id;
    assign commit_id2_o = free_commit_id2;
    assign fifo_two_free_o = free_commit_found && free_commit_found2;

    wire is_alu_inst = (ex_info_bus == `EX_INFO_ALU);
    wire is_mul_inst = (ex_info_bus == `EX_INFO_MUL);
    wire is_csr_inst = (ex_info_bus == `EX_INFO_CSR);
    wire is_bjp_inst = (ex_info_bus == `EX_INFO_BJP);
    wire lane1_is_bjp_inst = (lane1_ex_info_bus_i == `EX_INFO_BJP);
    wire lane1_rs1_bypass_consumer = lane1_is_bjp_inst;
    wire lane1_rs2_bypass_consumer =
        lane1_is_bjp_inst || lane1_is_mem_store_i;

    wire [FIFO_DEPTH-1:0] slot_raw_live;
    wire [FIFO_DEPTH-1:0] slot_waw_live;
    wire [FIFO_DEPTH-1:0] rs1_match_vec;
    wire [FIFO_DEPTH-1:0] rs2_match_vec;
    wire [FIFO_DEPTH-1:0] rd_match_vec;
    wire [FIFO_DEPTH-1:0] lane1_rs1_match_vec;
    wire [FIFO_DEPTH-1:0] lane1_rs2_match_vec;
    wire [FIFO_DEPTH-1:0] lane1_rd_match_vec;
    generate
        for (slot_i = 0; slot_i < FIFO_DEPTH; slot_i = slot_i + 1) begin : match_slot_gen
            assign slot_raw_live[slot_i] =
                fifo_valid[slot_i] &&
                !(commit_valid_i && (commit_id_i == slot_i)) &&
                !(commit2_valid_i && (commit2_id_i == slot_i));
            assign slot_waw_live[slot_i] =
                fifo_valid[slot_i] &&
                !(commit_valid_i && (commit_id_i == slot_i)) &&
                !(commit2_valid_i && (commit2_id_i == slot_i));
            assign rs1_match_vec[slot_i] = rs1_re && (rs1_addr != `ZeroReg) &&
                                           slot_raw_live[slot_i] && fifo_latest[slot_i] &&
                                           (fifo_rd_addr[slot_i] == rs1_addr);
            assign rs2_match_vec[slot_i] = rs2_re && (rs2_addr != `ZeroReg) &&
                                           slot_raw_live[slot_i] && fifo_latest[slot_i] &&
                                           (fifo_rd_addr[slot_i] == rs2_addr);
            assign rd_match_vec[slot_i] = rd_we && (rd_addr != `ZeroReg) &&
                                          slot_waw_live[slot_i] &&
                                          (fifo_rd_addr[slot_i] == rd_addr);
            assign lane1_rs1_match_vec[slot_i] =
                lane1_query_valid_i && lane1_rs1_re_i &&
                (lane1_rs1_addr_i != `ZeroReg) &&
                slot_raw_live[slot_i] && fifo_latest[slot_i] &&
                (fifo_rd_addr[slot_i] == lane1_rs1_addr_i);
            assign lane1_rs2_match_vec[slot_i] =
                lane1_query_valid_i && lane1_rs2_re_i &&
                (lane1_rs2_addr_i != `ZeroReg) &&
                slot_raw_live[slot_i] && fifo_latest[slot_i] &&
                (fifo_rd_addr[slot_i] == lane1_rs2_addr_i);
            assign lane1_rd_match_vec[slot_i] =
                lane1_query_valid_i && lane1_rd_we_i &&
                (lane1_rd_addr_i != `ZeroReg) &&
                slot_waw_live[slot_i] &&
                (fifo_rd_addr[slot_i] == lane1_rd_addr_i);
        end
    endgenerate

    logic [`COMMIT_ID_WIDTH-1:0] rs1_latest_id;
    logic [`COMMIT_ID_WIDTH-1:0] rs2_latest_id;
    logic [`COMMIT_ID_WIDTH-1:0] lane1_rs1_latest_id;
    logic [`COMMIT_ID_WIDTH-1:0] lane1_rs2_latest_id;
    integer                      dep_enc_i;

    always_comb begin
        rs1_latest_id       = {`COMMIT_ID_WIDTH{1'b0}};
        rs2_latest_id       = {`COMMIT_ID_WIDTH{1'b0}};
        lane1_rs1_latest_id = {`COMMIT_ID_WIDTH{1'b0}};
        lane1_rs2_latest_id = {`COMMIT_ID_WIDTH{1'b0}};

        for (dep_enc_i = 0; dep_enc_i < FIFO_DEPTH; dep_enc_i = dep_enc_i + 1) begin
            if (rs1_match_vec[dep_enc_i]) begin
                rs1_latest_id = dep_enc_i[`COMMIT_ID_WIDTH-1:0];
            end
            if (rs2_match_vec[dep_enc_i]) begin
                rs2_latest_id = dep_enc_i[`COMMIT_ID_WIDTH-1:0];
            end
            if (lane1_rs1_match_vec[dep_enc_i]) begin
                lane1_rs1_latest_id = dep_enc_i[`COMMIT_ID_WIDTH-1:0];
            end
            if (lane1_rs2_match_vec[dep_enc_i]) begin
                lane1_rs2_latest_id = dep_enc_i[`COMMIT_ID_WIDTH-1:0];
            end
        end
    end

    wire rs1_raw_base = |rs1_match_vec;
    wire rs2_raw_base = |rs2_match_vec;
    wire lane1_rs1_raw_base = |lane1_rs1_match_vec;
    wire lane1_rs2_raw_base = |lane1_rs2_match_vec;

    wire rs1_alu_bank_bypass = rs1_raw_base &&
                                fifo_alu_bank_valid[rs1_latest_id];
    wire rs2_alu_bank_bypass = rs2_raw_base &&
                                fifo_alu_bank_valid[rs2_latest_id];
    wire rs1_lsu_live_bypass = rs1_raw_base && lsu_load_bypass_i &&
                               (rs1_latest_id == lsu_load_bypass_id_i);
    wire rs2_lsu_live_bypass = rs2_raw_base && lsu_load_bypass_i &&
                               (rs2_latest_id == lsu_load_bypass_id_i);
    wire rs1_lsu_bank_bypass = rs1_lsu_live_bypass ||
                               (rs1_raw_base && fifo_lsu_bank_valid[rs1_latest_id]);
    wire rs2_lsu_bank_bypass = rs2_lsu_live_bypass ||
                               (rs2_raw_base && fifo_lsu_bank_valid[rs2_latest_id]);
    wire rs1_mul_live_bypass = rs1_raw_base && mul_bypass_i &&
                               (rs1_latest_id == mul_bypass_id_i);
    wire rs2_mul_live_bypass = rs2_raw_base && mul_bypass_i &&
                               (rs2_latest_id == mul_bypass_id_i);
    wire rs1_mul_bank_bypass = rs1_mul_live_bypass ||
                               (rs1_raw_base && fifo_mul_bank_valid[rs1_latest_id]);
    wire rs2_mul_bank_bypass = rs2_mul_live_bypass ||
                               (rs2_raw_base && fifo_mul_bank_valid[rs2_latest_id]);
    wire rs1_agu_forward = is_mem_inst_i && rs1_re && rs1_raw_base &&
                           agu_forward_valid_i[rs1_latest_id];
    wire lane1_rs1_alu_bank_bypass =
        lane1_rs1_raw_base && fifo_alu_bank_valid[lane1_rs1_latest_id];
    wire lane1_rs2_alu_bank_bypass =
        lane1_rs2_raw_base && fifo_alu_bank_valid[lane1_rs2_latest_id];
    wire lane1_rs1_lsu_live_bypass =
        lane1_rs1_raw_base && lsu_load_bypass_i &&
        (lane1_rs1_latest_id == lsu_load_bypass_id_i);
    wire lane1_rs2_lsu_live_bypass =
        lane1_rs2_raw_base && lsu_load_bypass_i &&
        (lane1_rs2_latest_id == lsu_load_bypass_id_i);
    wire lane1_rs1_lsu_bank_bypass =
        lane1_rs1_lsu_live_bypass ||
        (lane1_rs1_raw_base && fifo_lsu_bank_valid[lane1_rs1_latest_id]);
    wire lane1_rs2_lsu_bank_bypass =
        lane1_rs2_lsu_live_bypass ||
        (lane1_rs2_raw_base && fifo_lsu_bank_valid[lane1_rs2_latest_id]);
    wire lane1_rs1_mul_live_bypass =
        lane1_rs1_raw_base && mul_bypass_i &&
        (lane1_rs1_latest_id == mul_bypass_id_i);
    wire lane1_rs2_mul_live_bypass =
        lane1_rs2_raw_base && mul_bypass_i &&
        (lane1_rs2_latest_id == mul_bypass_id_i);
    wire lane1_rs1_mul_bank_bypass =
        lane1_rs1_mul_live_bypass ||
        (lane1_rs1_raw_base && fifo_mul_bank_valid[lane1_rs1_latest_id]);
    wire lane1_rs2_mul_bank_bypass =
        lane1_rs2_mul_live_bypass ||
        (lane1_rs2_raw_base && fifo_mul_bank_valid[lane1_rs2_latest_id]);

    assign rs1_dep_valid_o = rs1_raw_base;
    assign rs2_dep_valid_o = rs2_raw_base;
    assign rs1_dep_id_o    = rs1_latest_id;
    assign rs2_dep_id_o    = rs2_latest_id;
    assign lane1_rs1_dep_valid_o = lane1_rs1_raw_base;
    assign lane1_rs2_dep_valid_o = lane1_rs2_raw_base;
    assign lane1_rs1_dep_id_o = lane1_rs1_latest_id;
    assign lane1_rs2_dep_id_o = lane1_rs2_latest_id;

    // Dispatch disables BJP early ALU bypass, so this legacy scan is not behaviorally consumed.
    assign rs1_dep_has_older_o = 1'b0;
    assign rs2_dep_has_older_o = 1'b0;

    wire [FIFO_DEPTH-1:0] rd_waw_block_vec;
    generate
        for (slot_i = 0; slot_i < FIFO_DEPTH; slot_i = slot_i + 1) begin : waw_block_gen
            assign rd_waw_block_vec[slot_i] =
                rd_match_vec[slot_i] && fifo_latest[slot_i] &&
                (fifo_exu_type[slot_i][1] ||
                 (fifo_exu_type[slot_i] == `EX_INFO_BJP));
        end
    endgenerate

    assign waw_hazard_o = |rd_waw_block_vec;
    assign lane1_waw_hazard_o = |lane1_rd_match_vec;

    // JALR target feeds the fetch address path, so keep its RAW dependency out
    // of the EXU bypass path. Conditional branches still use ALU compare bypass.
    wire alu_src_op1 = (is_alu_inst || is_mul_inst || bjp_cond_compare_i) &&
                       rs1_alu_bank_bypass;
    wire alu_src_op2 = (is_alu_inst || is_mul_inst ||
                        bjp_cond_compare_i || is_mem_store_i) &&
                       rs2_alu_bank_bypass;
    wire lsu_src_op1 = (is_alu_inst || bjp_cond_compare_i) &&
                       rs1_lsu_bank_bypass;
    wire lsu_src_op2 = (is_alu_inst || bjp_cond_compare_i ||
                        is_mem_store_i) && rs2_lsu_bank_bypass;
    wire mul_src_op1 = (is_alu_inst || bjp_cond_compare_i ||
                        is_mul_inst) && rs1_mul_bank_bypass;
    wire mul_src_op2 = (is_alu_inst || bjp_cond_compare_i ||
                        is_mul_inst || is_mem_store_i) &&
                       rs2_mul_bank_bypass;

    wire rs1_exu_bypass_ready = alu_src_op1 || lsu_src_op1 || mul_src_op1;
    wire rs2_exu_bypass_ready = alu_src_op2 || lsu_src_op2 || mul_src_op2;
    wire rs1_dep_ready = rs1_exu_bypass_ready || rs1_agu_forward;
    wire rs2_dep_ready = rs2_exu_bypass_ready;
    wire lane1_alu_src_op1 =
        lane1_rs1_bypass_consumer && lane1_rs1_alu_bank_bypass;
    wire lane1_alu_src_op2 =
        lane1_rs2_bypass_consumer && lane1_rs2_alu_bank_bypass;
    wire lane1_lsu_src_op1 =
        lane1_rs1_bypass_consumer && lane1_rs1_lsu_bank_bypass;
    wire lane1_lsu_src_op2 =
        lane1_rs2_bypass_consumer && lane1_rs2_lsu_bank_bypass;
    wire lane1_mul_src_op1 =
        lane1_rs1_bypass_consumer && lane1_rs1_mul_bank_bypass;
    wire lane1_mul_src_op2 =
        lane1_rs2_bypass_consumer && lane1_rs2_mul_bank_bypass;
    wire lane1_rs1_dep_ready = lane1_alu_src_op1 || lane1_lsu_src_op1 ||
                               lane1_mul_src_op1;
    wire lane1_rs2_dep_ready = lane1_alu_src_op2 || lane1_lsu_src_op2 ||
                               lane1_mul_src_op2;

    assign rs1_dep_blocked_o = rs1_raw_base && !rs1_dep_ready;
    assign rs2_dep_blocked_o = rs2_raw_base && !rs2_dep_ready;
    assign raw_hazard_o = inst_valid_i && (rs1_dep_blocked_o ||
                                           rs2_dep_blocked_o);
    assign lane1_raw_hazard_o =
        (lane1_rs1_raw_base && !lane1_rs1_dep_ready) ||
        (lane1_rs2_raw_base && !lane1_rs2_dep_ready);
    assign lane1_rs1_dep_blocked_o =
        lane1_rs1_raw_base && !lane1_rs1_dep_ready;
    assign lane1_rs2_dep_blocked_o =
        lane1_rs2_raw_base && !lane1_rs2_dep_ready;
    assign agu_forward_op1_o = rs1_agu_forward;

    wire alu_bank_op1 = rs1_alu_bank_bypass ?
                        fifo_alu_bank_id[rs1_latest_id] : 1'b0;
    wire alu_bank_op2 = rs2_alu_bank_bypass ?
                        fifo_alu_bank_id[rs2_latest_id] : 1'b0;
    wire lsu_bank_op1 =
        rs1_lsu_live_bypass ? lsu_load_bypass_bank_i :
        rs1_lsu_bank_bypass ? fifo_lsu_bank_id[rs1_latest_id] :
        1'b0;
    wire lsu_bank_op2 =
        rs2_lsu_live_bypass ? lsu_load_bypass_bank_i :
        rs2_lsu_bank_bypass ? fifo_lsu_bank_id[rs2_latest_id] :
        1'b0;
    wire mul_bank_op1 =
        rs1_mul_live_bypass ? mul_bypass_bank_i :
        rs1_mul_bank_bypass ? fifo_mul_bank_id[rs1_latest_id] :
        1'b0;
    wire mul_bank_op2 =
        rs2_mul_live_bypass ? mul_bypass_bank_i :
        rs2_mul_bank_bypass ? fifo_mul_bank_id[rs2_latest_id] :
        1'b0;
    wire lane1_alu_bank_op1 =
        lane1_rs1_alu_bank_bypass ? fifo_alu_bank_id[lane1_rs1_latest_id] :
        1'b0;
    wire lane1_alu_bank_op2 =
        lane1_rs2_alu_bank_bypass ? fifo_alu_bank_id[lane1_rs2_latest_id] :
        1'b0;
    wire lane1_lsu_bank_op1 =
        lane1_rs1_lsu_live_bypass ? lsu_load_bypass_bank_i :
        lane1_rs1_lsu_bank_bypass ? fifo_lsu_bank_id[lane1_rs1_latest_id] :
        1'b0;
    wire lane1_lsu_bank_op2 =
        lane1_rs2_lsu_live_bypass ? lsu_load_bypass_bank_i :
        lane1_rs2_lsu_bank_bypass ? fifo_lsu_bank_id[lane1_rs2_latest_id] :
        1'b0;
    wire lane1_mul_bank_op1 =
        lane1_rs1_mul_live_bypass ? mul_bypass_bank_i :
        lane1_rs1_mul_bank_bypass ? fifo_mul_bank_id[lane1_rs1_latest_id] :
        1'b0;
    wire lane1_mul_bank_op2 =
        lane1_rs2_mul_live_bypass ? mul_bypass_bank_i :
        lane1_rs2_mul_bank_bypass ? fifo_mul_bank_id[lane1_rs2_latest_id] :
        1'b0;
    assign bypass_src_op1_o = {
        lsu_src_op1 || mul_src_op1,
        !lsu_src_op1 && (mul_src_op1 || alu_src_op1)
    };
    assign bypass_src_op2_o = {
        lsu_src_op2 || mul_src_op2,
        !lsu_src_op2 && (mul_src_op2 || alu_src_op2)
    };
    assign bypass_bank_op1_o =
        lsu_src_op1 ? lsu_bank_op1 :
        mul_src_op1 ? mul_bank_op1 :
        alu_bank_op1;
    assign bypass_bank_op2_o =
        lsu_src_op2 ? lsu_bank_op2 :
        mul_src_op2 ? mul_bank_op2 :
        alu_bank_op2;
    assign lane1_bypass_src_op1_o = {
        lane1_lsu_src_op1 || lane1_mul_src_op1,
        !lane1_lsu_src_op1 && (lane1_mul_src_op1 || lane1_alu_src_op1)
    };
    assign lane1_bypass_src_op2_o = {
        lane1_lsu_src_op2 || lane1_mul_src_op2,
        !lane1_lsu_src_op2 && (lane1_mul_src_op2 || lane1_alu_src_op2)
    };
    assign lane1_bypass_bank_op1_o =
        lane1_lsu_src_op1 ? lane1_lsu_bank_op1 :
        lane1_mul_src_op1 ? lane1_mul_bank_op1 :
        lane1_alu_bank_op1;
    assign lane1_bypass_bank_op2_o =
        lane1_lsu_src_op2 ? lane1_lsu_bank_op2 :
        lane1_mul_src_op2 ? lane1_mul_bank_op2 :
        lane1_alu_bank_op2;
    assign alu_result_bank_o     = alu_alloc_bank;
    assign alu_result_bank2_o    = ~alu_alloc_bank;

    wire [FIFO_DEPTH-1:0] ordered_busy_vec;
    wire [FIFO_DEPTH-1:0] busy_valid_vec;
    genvar busy_i;
    generate
        for (busy_i = 0; busy_i < FIFO_DEPTH; busy_i = busy_i + 1) begin : busy_vec_gen
            assign busy_valid_vec[busy_i] =
                fifo_valid[busy_i] &&
                !(commit_valid_i && (commit_id_i == busy_i)) &&
                !(commit2_valid_i && (commit2_id_i == busy_i));
            assign ordered_busy_vec[busy_i] =
                busy_valid_vec[busy_i] &&
                ((fifo_exu_type[busy_i][2] && !fifo_exu_type[busy_i][0]) ||
                 (!fifo_exu_type[busy_i][2] && fifo_exu_type[busy_i][1] &&
                  fifo_exu_type[busy_i][0]));
        end
    endgenerate

    wire alloc_alu_raw = rd_we_valid && !fifo_full_o &&
                         alloc_alu_bank_valid_i &&
                         (alloc_ex_info_bus_i == `EX_INFO_ALU) &&
                         alloc_rd_we_i;
    wire wake_alu_raw = wake_alu_bank_valid_i;
    wire alloc2_alu_raw = rd_we_valid2_i && fifo_two_free_o &&
                          alloc2_alu_bank_valid_i &&
                          (alloc2_ex_info_bus_i == `EX_INFO_ALU) &&
                          alloc2_rd_we_i;
    wire alu_bank_push = alloc_alu_raw || wake_alu_raw;
    wire [`COMMIT_ID_WIDTH-1:0] alu_bank_push_id =
        wake_alu_raw ? wake_alu_bank_id_i : commit_id_o;

    integer payload_i;
    integer bank_i;

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            fifo_valid <= {FIFO_DEPTH{1'b0}};
            fifo_latest <= {FIFO_DEPTH{1'b0}};
            prev_fifo_push_valid <= 1'b0;
            prev_fifo_push2_valid <= 1'b0;
            fifo_alu_bank_valid <= {FIFO_DEPTH{1'b0}};
            fifo_lsu_bank_valid <= {FIFO_DEPTH{1'b0}};
            fifo_mul_bank_valid <= {FIFO_DEPTH{1'b0}};
            alu_alloc_bank <= 1'b0;
        end else if (flush_pop_i) begin
            fifo_valid <= {FIFO_DEPTH{1'b0}};
            fifo_latest <= {FIFO_DEPTH{1'b0}};
            prev_fifo_push_valid <= 1'b0;
            prev_fifo_push2_valid <= 1'b0;
            fifo_alu_bank_valid <= {FIFO_DEPTH{1'b0}};
            fifo_lsu_bank_valid <= {FIFO_DEPTH{1'b0}};
            fifo_mul_bank_valid <= {FIFO_DEPTH{1'b0}};
        end else begin
            if (commit_valid_i) begin
                fifo_valid[commit_id_i] <= 1'b0;
                fifo_latest[commit_id_i] <= 1'b0;
                fifo_alu_bank_valid[commit_id_i] <= 1'b0;
                fifo_lsu_bank_valid[commit_id_i] <= 1'b0;
                fifo_mul_bank_valid[commit_id_i] <= 1'b0;
                if (prev_fifo_push_valid && (prev_fifo_push_id == commit_id_i)) begin
                    prev_fifo_push_valid <= 1'b0;
                end
                if (prev_fifo_push2_valid && (prev_fifo_push2_id == commit_id_i)) begin
                    prev_fifo_push2_valid <= 1'b0;
                end
            end
            if (commit2_valid_i) begin
                fifo_valid[commit2_id_i] <= 1'b0;
                fifo_latest[commit2_id_i] <= 1'b0;
                fifo_alu_bank_valid[commit2_id_i] <= 1'b0;
                fifo_lsu_bank_valid[commit2_id_i] <= 1'b0;
                fifo_mul_bank_valid[commit2_id_i] <= 1'b0;
                if (prev_fifo_push_valid && (prev_fifo_push_id == commit2_id_i)) begin
                    prev_fifo_push_valid <= 1'b0;
                end
                if (prev_fifo_push2_valid && (prev_fifo_push2_id == commit2_id_i)) begin
                    prev_fifo_push2_valid <= 1'b0;
                end
            end

            if (rollback_last_push) begin
                fifo_valid[prev_fifo_push_id] <= 1'b0;
                fifo_latest[prev_fifo_push_id] <= 1'b0;
                fifo_alu_bank_valid[prev_fifo_push_id] <= 1'b0;
                fifo_lsu_bank_valid[prev_fifo_push_id] <= 1'b0;
                fifo_mul_bank_valid[prev_fifo_push_id] <= 1'b0;
                prev_fifo_push_valid <= 1'b0;
            end
            if (rollback_last_push2) begin
                fifo_valid[prev_fifo_push2_id] <= 1'b0;
                fifo_latest[prev_fifo_push2_id] <= 1'b0;
                fifo_alu_bank_valid[prev_fifo_push2_id] <= 1'b0;
                fifo_lsu_bank_valid[prev_fifo_push2_id] <= 1'b0;
                fifo_mul_bank_valid[prev_fifo_push2_id] <= 1'b0;
                prev_fifo_push2_valid <= 1'b0;
            end

            if (flush_id_active) begin
                fifo_valid[flush_id_i] <= 1'b0;
                fifo_latest[flush_id_i] <= 1'b0;
                fifo_alu_bank_valid[flush_id_i] <= 1'b0;
                fifo_lsu_bank_valid[flush_id_i] <= 1'b0;
                fifo_mul_bank_valid[flush_id_i] <= 1'b0;
                if (prev_fifo_push_valid && (prev_fifo_push_id == flush_id_i)) begin
                    prev_fifo_push_valid <= 1'b0;
                end
                if (prev_fifo_push2_valid && (prev_fifo_push2_id == flush_id_i)) begin
                    prev_fifo_push2_valid <= 1'b0;
                end
            end
            if (flush_id2_active) begin
                fifo_valid[flush_id2_i] <= 1'b0;
                fifo_latest[flush_id2_i] <= 1'b0;
                fifo_alu_bank_valid[flush_id2_i] <= 1'b0;
                fifo_lsu_bank_valid[flush_id2_i] <= 1'b0;
                fifo_mul_bank_valid[flush_id2_i] <= 1'b0;
                if (prev_fifo_push_valid && (prev_fifo_push_id == flush_id2_i)) begin
                    prev_fifo_push_valid <= 1'b0;
                end
                if (prev_fifo_push2_valid && (prev_fifo_push2_id == flush_id2_i)) begin
                    prev_fifo_push2_valid <= 1'b0;
                end
            end
            if (flush_id3_active) begin
                fifo_valid[flush_id3_i] <= 1'b0;
                fifo_latest[flush_id3_i] <= 1'b0;
                fifo_alu_bank_valid[flush_id3_i] <= 1'b0;
                fifo_lsu_bank_valid[flush_id3_i] <= 1'b0;
                fifo_mul_bank_valid[flush_id3_i] <= 1'b0;
                if (prev_fifo_push_valid && (prev_fifo_push_id == flush_id3_i)) begin
                    prev_fifo_push_valid <= 1'b0;
                end
                if (prev_fifo_push2_valid && (prev_fifo_push2_id == flush_id3_i)) begin
                    prev_fifo_push2_valid <= 1'b0;
                end
            end
            if (flush_id4_active) begin
                fifo_valid[flush_id4_i] <= 1'b0;
                fifo_latest[flush_id4_i] <= 1'b0;
                fifo_alu_bank_valid[flush_id4_i] <= 1'b0;
                fifo_lsu_bank_valid[flush_id4_i] <= 1'b0;
                fifo_mul_bank_valid[flush_id4_i] <= 1'b0;
                if (prev_fifo_push_valid && (prev_fifo_push_id == flush_id4_i)) begin
                    prev_fifo_push_valid <= 1'b0;
                end
                if (prev_fifo_push2_valid && (prev_fifo_push2_id == flush_id4_i)) begin
                    prev_fifo_push2_valid <= 1'b0;
                end
            end
            if (flush_id5_active) begin
                fifo_valid[flush_id5_i] <= 1'b0;
                fifo_latest[flush_id5_i] <= 1'b0;
                fifo_alu_bank_valid[flush_id5_i] <= 1'b0;
                fifo_lsu_bank_valid[flush_id5_i] <= 1'b0;
                fifo_mul_bank_valid[flush_id5_i] <= 1'b0;
                if (prev_fifo_push_valid && (prev_fifo_push_id == flush_id5_i)) begin
                    prev_fifo_push_valid <= 1'b0;
                end
                if (prev_fifo_push2_valid && (prev_fifo_push2_id == flush_id5_i)) begin
                    prev_fifo_push2_valid <= 1'b0;
                end
            end
            for (bank_i = 0; bank_i < FIFO_DEPTH; bank_i = bank_i + 1) begin
                if (flush_mask_i[bank_i]) begin
                    fifo_valid[bank_i] <= 1'b0;
                    fifo_latest[bank_i] <= 1'b0;
                    fifo_alu_bank_valid[bank_i] <= 1'b0;
                    fifo_lsu_bank_valid[bank_i] <= 1'b0;
                    fifo_mul_bank_valid[bank_i] <= 1'b0;
                    if (prev_fifo_push_valid &&
                        (prev_fifo_push_id == bank_i[`COMMIT_ID_WIDTH-1:0])) begin
                        prev_fifo_push_valid <= 1'b0;
                    end
                    if (prev_fifo_push2_valid &&
                        (prev_fifo_push2_id == bank_i[`COMMIT_ID_WIDTH-1:0])) begin
                        prev_fifo_push2_valid <= 1'b0;
                    end
                end
            end

            if (rd_we_valid && !fifo_full_o) begin
                if (alloc_rd_we_i && (alloc_rd_addr_i != `ZeroReg)) begin
                    for (bank_i = 0; bank_i < FIFO_DEPTH; bank_i = bank_i + 1) begin
                        if (fifo_valid[bank_i] &&
                            (fifo_rd_addr[bank_i] == alloc_rd_addr_i)) begin
                            fifo_latest[bank_i] <= 1'b0;
                        end
                    end
                end
                fifo_valid[commit_id_o] <= 1'b1;
                fifo_latest[commit_id_o] <= alloc_rd_we_i &&
                                             (alloc_rd_addr_i != `ZeroReg);
                fifo_alu_bank_valid[commit_id_o] <= 1'b0;
                fifo_lsu_bank_valid[commit_id_o] <= 1'b0;
                fifo_mul_bank_valid[commit_id_o] <= 1'b0;
                prev_fifo_push_valid <= 1'b1;
                prev_fifo_push2_valid <= 1'b0;
            end

            if (rd_we_valid2_i && fifo_two_free_o) begin
                if (alloc2_rd_we_i && (alloc2_rd_addr_i != `ZeroReg)) begin
                    for (bank_i = 0; bank_i < FIFO_DEPTH; bank_i = bank_i + 1) begin
                        if (fifo_valid[bank_i] &&
                            (fifo_rd_addr[bank_i] == alloc2_rd_addr_i)) begin
                            fifo_latest[bank_i] <= 1'b0;
                        end
                    end
                end
                fifo_valid[commit_id2_o] <= 1'b1;
                fifo_latest[commit_id2_o] <= alloc2_rd_we_i &&
                                             (alloc2_rd_addr_i != `ZeroReg);
                fifo_alu_bank_valid[commit_id2_o] <= 1'b0;
                fifo_lsu_bank_valid[commit_id2_o] <= 1'b0;
                fifo_mul_bank_valid[commit_id2_o] <= 1'b0;
                prev_fifo_push_valid <= 1'b1;
                if (rd_we_valid && !fifo_full_o) begin
                    prev_fifo_push2_valid <= 1'b1;
                end else begin
                    prev_fifo_push2_valid <= 1'b0;
                end
            end

            if (alu_bank_push) begin
                for (bank_i = 0; bank_i < FIFO_DEPTH; bank_i = bank_i + 1) begin
                    if (fifo_alu_bank_valid[bank_i] &&
                        (fifo_alu_bank_id[bank_i] == alu_alloc_bank)) begin
                        fifo_alu_bank_valid[bank_i] <= 1'b0;
                    end
                end
                fifo_alu_bank_valid[alu_bank_push_id] <= 1'b1;
                alu_alloc_bank <= ~alu_alloc_bank;
            end

            if (alloc2_alu_raw) begin
                for (bank_i = 0; bank_i < FIFO_DEPTH; bank_i = bank_i + 1) begin
                    if (fifo_alu_bank_valid[bank_i] &&
                        (fifo_alu_bank_id[bank_i] == ~alu_alloc_bank)) begin
                        fifo_alu_bank_valid[bank_i] <= 1'b0;
                    end
                end
                fifo_alu_bank_valid[commit_id2_o] <= 1'b1;
            end

            if (lsu_load_bypass_i &&
                !(commit_valid_i && (commit_id_i == lsu_load_bypass_id_i)) &&
                !(commit2_valid_i && (commit2_id_i == lsu_load_bypass_id_i))) begin
                for (bank_i = 0; bank_i < FIFO_DEPTH; bank_i = bank_i + 1) begin
                    if (fifo_lsu_bank_valid[bank_i] &&
                        (fifo_lsu_bank_id[bank_i] == lsu_load_bypass_bank_i)) begin
                        fifo_lsu_bank_valid[bank_i] <= 1'b0;
                    end
                end
                fifo_lsu_bank_valid[lsu_load_bypass_id_i] <= 1'b1;
            end

            if (mul_bypass_i &&
                !(commit_valid_i && (commit_id_i == mul_bypass_id_i)) &&
                !(commit2_valid_i && (commit2_id_i == mul_bypass_id_i))) begin
                for (bank_i = 0; bank_i < FIFO_DEPTH; bank_i = bank_i + 1) begin
                    if (fifo_mul_bank_valid[bank_i] &&
                        (fifo_mul_bank_id[bank_i] == mul_bypass_bank_i)) begin
                        fifo_mul_bank_valid[bank_i] <= 1'b0;
                    end
                end
                fifo_mul_bank_valid[mul_bypass_id_i] <= 1'b1;
            end
        end
    end

    always @(posedge clk) begin
        if (alu_bank_push) begin
            fifo_alu_bank_id[alu_bank_push_id] <= alu_alloc_bank;
        end

        if (alloc2_alu_raw) begin
            fifo_alu_bank_id[commit_id2_o] <= ~alu_alloc_bank;
        end

        if (lsu_load_bypass_i &&
            !(commit_valid_i && (commit_id_i == lsu_load_bypass_id_i)) &&
            !(commit2_valid_i && (commit2_id_i == lsu_load_bypass_id_i))) begin
            fifo_lsu_bank_id[lsu_load_bypass_id_i] <= lsu_load_bypass_bank_i;
        end

        if (mul_bypass_i &&
            !(commit_valid_i && (commit_id_i == mul_bypass_id_i)) &&
            !(commit2_valid_i && (commit2_id_i == mul_bypass_id_i))) begin
            fifo_mul_bank_id[mul_bypass_id_i] <= mul_bypass_bank_i;
        end

    end

    always @(posedge clk) begin
        if (rd_we_valid && !fifo_full_o) begin
            prev_fifo_push_id <= commit_id_o;
        end
        if (rd_we_valid2_i && fifo_two_free_o) begin
            if (rd_we_valid && !fifo_full_o) begin
                prev_fifo_push2_id <= commit_id2_o;
            end else begin
                prev_fifo_push_id <= commit_id2_o;
            end
        end

        if (rd_we_valid && !fifo_full_o) begin
            fifo_rd_addr[commit_id_o] <= alloc_rd_addr_i;
            fifo_exu_type[commit_id_o] <= alloc_ex_info_bus_i;
        end
        if (rd_we_valid2_i && fifo_two_free_o) begin
            fifo_rd_addr[commit_id2_o] <= alloc2_rd_addr_i;
            fifo_exu_type[commit_id2_o] <= alloc2_ex_info_bus_i;
        end
    end

    wire scoreboard_busy = (|fifo_latest) || ordered_busy;
    wire ordered_busy = |ordered_busy_vec;

    assign long_inst_atom_lock_o = scoreboard_busy;
    assign non_alu_busy_o = ordered_busy;
    assign waw_blocked_o = inst_valid_i && waw_hazard_o;
    assign struct_hazard_o = inst_valid_i && rd_we && fifo_full_o;
    assign barrier_hazard_o =
        inst_valid_i &&
        ((is_bjp_inst && ordered_busy) ||
         (full_barrier_i && scoreboard_busy) ||
         (is_mem_store_i && ordered_busy) ||
         (is_csr_inst && ordered_busy));
    assign hazard_blocked_o = raw_hazard_o || waw_blocked_o ||
                              struct_hazard_o || barrier_hazard_o;

endmodule
