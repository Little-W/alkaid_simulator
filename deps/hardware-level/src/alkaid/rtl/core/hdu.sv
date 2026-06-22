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
    input wire                          is_mem_inst_i,
    input wire                          mem_alu_bypass_i,
    input wire                          bjp_alu_bypass_i,
    input wire                          lsu_load_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   lsu_load_bypass_id_i,
    input wire                          csr_result_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   csr_result_bypass_id_i,
    input wire [`INST_ADDR_WIDTH-1:0]   inst_addr_i,
    input wire [`INST_DATA_WIDTH-1:0]   inst_i,

    // 实际发射/分配指令信息
    input wire [   `REG_ADDR_WIDTH-1:0] alloc_rd_addr_i,
    input wire                          alloc_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i,
    input wire [`INST_ADDR_WIDTH-1:0]   alloc_inst_addr_i,
    input wire [`INST_DATA_WIDTH-1:0]   alloc_inst_i,

    // 长指令完成信号
    input wire                        commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // 控制信号
    input wire flush_pop_i,

    output wire hazard_stall_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire long_inst_atom_lock_o,
    output wire non_alu_busy_o,
    output wire ordered_busy_o,
    output wire alu_pass_op1_o,
    output wire alu_pass_op2_o,
    output wire mul_pass_op1_o,
    output wire mul_pass_op2_o,
    output wire div_pass_op1_o,
    output wire div_pass_op2_o,
    output wire csr_pass_op1_o,
    output wire bjp_pass_op1_o,
    output wire bjp_pass_op2_o,
    output wire mem_pass_op2_o,

    // 乱序发射队列使用的显式相关信息
    output wire raw_hazard_o,
    output wire waw_hazard_o,
    output wire fifo_full_o,
    output wire rs1_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o,
    output wire rs1_dep_is_alu_o,
    output wire rs1_dep_is_load_o,
    output wire rs1_dep_has_older_o,
    output wire rs2_dep_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o,
    output wire rs2_dep_is_alu_o,
    output wire rs2_dep_is_load_o,
    output wire rs2_dep_has_older_o
);

    localparam int FIFO_DEPTH = 4;

`ifndef SYNTHESIS
    typedef struct packed {
        logic [`INST_ADDR_WIDTH-1:0] inst_addr;
        logic [`INST_DATA_WIDTH-1:0] inst;
    } fifo_entry_t;

    fifo_entry_t fifo_entry [0:FIFO_DEPTH-1];
`endif
    reg [FIFO_DEPTH-1:0] fifo_valid;
    reg [`REG_ADDR_WIDTH-1:0] fifo_rd_addr [0:FIFO_DEPTH-1];
    reg [`EX_INFO_BUS_WIDTH-1:0] fifo_exu_type [0:FIFO_DEPTH-1];

    reg       prev_fifo_push_valid;
    reg [`COMMIT_ID_WIDTH-1:0] prev_fifo_push_id;

    localparam int ALU_BYPASS_DEPTH = 2;
    reg [ALU_BYPASS_DEPTH-1:0] alu_raw_valid;
    reg [`COMMIT_ID_WIDTH-1:0] alu_raw_mask_id [0:ALU_BYPASS_DEPTH-1];
    reg [ALU_BYPASS_DEPTH-1:0] alu_raw_valid_n;
    reg [`COMMIT_ID_WIDTH-1:0] alu_raw_mask_id_n [0:ALU_BYPASS_DEPTH-1];

    wire rollback_last_push = flush_pop_i && prev_fifo_push_valid;

    wire [FIFO_DEPTH-1:0] slot_free;
    genvar slot_i;
    generate
        for (slot_i = 0; slot_i < FIFO_DEPTH; slot_i = slot_i + 1) begin : free_slot_gen
            assign slot_free[slot_i] = !fifo_valid[slot_i] ||
                                       (commit_valid_i && (commit_id_i == slot_i));
        end
    endgenerate

    assign fifo_full_o = ~(|slot_free);
    assign commit_id_o = rd_we_valid ?
        ( slot_free[0] ? `COMMIT_ID_WIDTH'd0 :
          slot_free[1] ? `COMMIT_ID_WIDTH'd1 :
          slot_free[2] ? `COMMIT_ID_WIDTH'd2 :
          slot_free[3] ? `COMMIT_ID_WIDTH'd3 : `COMMIT_ID_WIDTH'd0 ) :
        `COMMIT_ID_WIDTH'd0;

    wire is_alu_inst = (ex_info_bus == `EX_INFO_ALU);
    wire is_mul_inst = (ex_info_bus == `EX_INFO_MUL);
    wire is_div_inst = (ex_info_bus == `EX_INFO_DIV);
    wire is_csr_inst = (ex_info_bus == `EX_INFO_CSR);
    wire is_bjp_inst = (ex_info_bus == `EX_INFO_BJP);

    wire is_alu_bypass_inst = (ex_info_bus[`EX_INFO_BYPASS_BIT] == 1'b0) ||
                              (is_mem_inst_i && mem_alu_bypass_i) ||
                              (is_bjp_inst && bjp_alu_bypass_i);

    wire [FIFO_DEPTH-1:0] slot_live;
    wire [FIFO_DEPTH-1:0] rs1_match_vec;
    wire [FIFO_DEPTH-1:0] rs2_match_vec;
    wire [FIFO_DEPTH-1:0] rd_match_vec;
    generate
        for (slot_i = 0; slot_i < FIFO_DEPTH; slot_i = slot_i + 1) begin : match_slot_gen
            assign slot_live[slot_i] =
                fifo_valid[slot_i] &&
                !(commit_valid_i && (commit_id_i == slot_i));
            assign rs1_match_vec[slot_i] = rs1_re && (rs1_addr != `ZeroReg) &&
                                           slot_live[slot_i] &&
                                           (fifo_rd_addr[slot_i] == rs1_addr);
            assign rs2_match_vec[slot_i] = rs2_re && (rs2_addr != `ZeroReg) &&
                                           slot_live[slot_i] &&
                                           (fifo_rd_addr[slot_i] == rs2_addr);
            assign rd_match_vec[slot_i] = rd_we && (rd_addr != `ZeroReg) &&
                                          slot_live[slot_i] &&
                                          (fifo_rd_addr[slot_i] == rd_addr);
        end
    endgenerate

    wire [`COMMIT_ID_WIDTH-1:0] rs1_latest_id =
        rs1_match_vec[0] ? `COMMIT_ID_WIDTH'd0 :
        rs1_match_vec[1] ? `COMMIT_ID_WIDTH'd1 :
        rs1_match_vec[2] ? `COMMIT_ID_WIDTH'd2 :
        rs1_match_vec[3] ? `COMMIT_ID_WIDTH'd3 : `COMMIT_ID_WIDTH'd0;
    wire [`COMMIT_ID_WIDTH-1:0] rs2_latest_id =
        rs2_match_vec[0] ? `COMMIT_ID_WIDTH'd0 :
        rs2_match_vec[1] ? `COMMIT_ID_WIDTH'd1 :
        rs2_match_vec[2] ? `COMMIT_ID_WIDTH'd2 :
        rs2_match_vec[3] ? `COMMIT_ID_WIDTH'd3 : `COMMIT_ID_WIDTH'd0;

    wire rs1_raw_base = |rs1_match_vec;
    wire rs2_raw_base = |rs2_match_vec;

    wire rs1_alu_latest_bypass = rs1_raw_base &&
                                  alu_raw_valid[0] &&
                                  (rs1_latest_id == alu_raw_mask_id[0]) &&
                                  is_alu_bypass_inst;
    wire rs2_alu_latest_bypass = rs2_raw_base &&
                                  alu_raw_valid[0] &&
                                  (rs2_latest_id == alu_raw_mask_id[0]) &&
                                  is_alu_bypass_inst;
    wire rs1_alu_bank_bypass = rs1_raw_base && is_alu_bypass_inst &&
                               ((alu_raw_valid[0] && (rs1_latest_id == alu_raw_mask_id[0])) ||
                                (alu_raw_valid[1] && (rs1_latest_id == alu_raw_mask_id[1])));
    wire rs2_alu_bank_bypass = rs2_raw_base && is_alu_bypass_inst &&
                               ((alu_raw_valid[0] && (rs2_latest_id == alu_raw_mask_id[0])) ||
                                (alu_raw_valid[1] && (rs2_latest_id == alu_raw_mask_id[1])));
    wire rs1_lsu_bypass = rs1_raw_base && lsu_load_bypass_i &&
                          (rs1_latest_id == lsu_load_bypass_id_i);
    wire rs2_lsu_bypass = rs2_raw_base && lsu_load_bypass_i &&
                          (rs2_latest_id == lsu_load_bypass_id_i);
    wire csr_result_bypass_unused = csr_result_bypass_i | (|csr_result_bypass_id_i);

    wire lsu_operand_bypass_unused = (rs1_lsu_bypass && !is_bjp_inst) ||
                                     (rs2_lsu_bypass && !is_bjp_inst);

    assign rs1_dep_valid_o = rs1_raw_base;
    assign rs2_dep_valid_o = rs2_raw_base;
    assign rs1_dep_id_o    = rs1_latest_id;
    assign rs2_dep_id_o    = rs2_latest_id;
    assign rs1_dep_is_alu_o = rs1_raw_base &&
                              ((fifo_exu_type[rs1_latest_id] == `EX_INFO_ALU) ||
                               (fifo_exu_type[rs1_latest_id] == `EX_INFO_CSR));
    assign rs2_dep_is_alu_o = rs2_raw_base &&
                              ((fifo_exu_type[rs2_latest_id] == `EX_INFO_ALU) ||
                               (fifo_exu_type[rs2_latest_id] == `EX_INFO_CSR));
    assign rs1_dep_is_load_o = rs1_raw_base &&
                               (fifo_exu_type[rs1_latest_id] == `EX_INFO_LOAD);
    assign rs2_dep_is_load_o = rs2_raw_base &&
                               (fifo_exu_type[rs2_latest_id] == `EX_INFO_LOAD);

    // Dispatch disables BJP early ALU bypass, so this legacy scan is not behaviorally consumed.
    assign rs1_dep_has_older_o = 1'b0;
    assign rs2_dep_has_older_o = 1'b0;

    assign raw_hazard_o = rs1_dep_valid_o || rs2_dep_valid_o;

    assign waw_hazard_o = |rd_match_vec;
    assign hazard_stall_o = raw_hazard_o || waw_hazard_o || fifo_full_o;

    assign alu_pass_op1_o = (is_alu_inst && rs1_alu_bank_bypass);
    assign alu_pass_op2_o = (is_alu_inst && rs2_alu_bank_bypass);
    assign mul_pass_op1_o = (is_mul_inst && rs1_alu_latest_bypass);
    assign mul_pass_op2_o = (is_mul_inst && rs2_alu_latest_bypass);
    assign div_pass_op1_o = 1'b0;
    assign div_pass_op2_o = 1'b0;
    assign csr_pass_op1_o = 1'b0;
    assign bjp_pass_op1_o = (is_bjp_inst && rs1_alu_bank_bypass);
    assign bjp_pass_op2_o = (is_bjp_inst && rs2_alu_bank_bypass);
    assign mem_pass_op2_o = (is_mem_inst_i && rs2_alu_bank_bypass);

    wire [FIFO_DEPTH-1:0] non_alu_busy_vec;
    wire [FIFO_DEPTH-1:0] ordered_busy_vec;
    wire [FIFO_DEPTH-1:0] busy_valid_vec;
    genvar busy_i;
    generate
        for (busy_i = 0; busy_i < FIFO_DEPTH; busy_i = busy_i + 1) begin : busy_vec_gen
            assign busy_valid_vec[busy_i] =
                fifo_valid[busy_i] &&
                !(commit_valid_i && (commit_id_i == busy_i)) &&
                !(lsu_load_bypass_i && (lsu_load_bypass_id_i == busy_i));
            assign non_alu_busy_vec[busy_i] =
                busy_valid_vec[busy_i] &&
                (fifo_exu_type[busy_i] != `EX_INFO_ALU) &&
                (fifo_exu_type[busy_i] != `EX_INFO_MUL);
            assign ordered_busy_vec[busy_i] =
                busy_valid_vec[busy_i] &&
                (fifo_exu_type[busy_i] != `EX_INFO_ALU) &&
                (fifo_exu_type[busy_i] != `EX_INFO_MUL) &&
                (fifo_exu_type[busy_i] != `EX_INFO_DIV) &&
                (fifo_exu_type[busy_i] != `EX_INFO_LOAD);
        end
    endgenerate

    wire alloc_alu_raw = rd_we_valid && !fifo_full_o &&
                         (alloc_ex_info_bus_i == `EX_INFO_ALU) &&
                         alloc_rd_we_i;

    integer i;
    integer raw_i;
    integer payload_i;

    always @(*) begin
        alu_raw_valid_n = alu_raw_valid;
        for (raw_i = 0; raw_i < ALU_BYPASS_DEPTH; raw_i = raw_i + 1) begin
            alu_raw_mask_id_n[raw_i] = alu_raw_mask_id[raw_i];
        end

        if (commit_valid_i) begin
            for (raw_i = 0; raw_i < ALU_BYPASS_DEPTH; raw_i = raw_i + 1) begin
                if (alu_raw_valid_n[raw_i] && (alu_raw_mask_id_n[raw_i] == commit_id_i)) begin
                    alu_raw_valid_n[raw_i] = 1'b0;
                    alu_raw_mask_id_n[raw_i] = {`COMMIT_ID_WIDTH{1'b0}};
                end
            end
        end

        if (rollback_last_push) begin
            for (raw_i = 0; raw_i < ALU_BYPASS_DEPTH; raw_i = raw_i + 1) begin
                if (alu_raw_valid_n[raw_i] && (alu_raw_mask_id_n[raw_i] == prev_fifo_push_id)) begin
                    alu_raw_valid_n[raw_i] = 1'b0;
                    alu_raw_mask_id_n[raw_i] = {`COMMIT_ID_WIDTH{1'b0}};
                end
            end
        end

        if (!alu_raw_valid_n[0] && alu_raw_valid_n[1]) begin
            alu_raw_valid_n[0] = alu_raw_valid_n[1];
            alu_raw_mask_id_n[0] = alu_raw_mask_id_n[1];
            alu_raw_valid_n[1] = 1'b0;
            alu_raw_mask_id_n[1] = {`COMMIT_ID_WIDTH{1'b0}};
        end

        if (alloc_alu_raw) begin
            alu_raw_valid_n[1] = alu_raw_valid_n[0] &&
                                 (alu_raw_mask_id_n[0] != commit_id_o);
            alu_raw_mask_id_n[1] = alu_raw_mask_id_n[0];
            alu_raw_valid_n[0] = 1'b1;
            alu_raw_mask_id_n[0] = commit_id_o;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            fifo_valid <= {FIFO_DEPTH{1'b0}};
            prev_fifo_push_valid <= 1'b0;
            prev_fifo_push_id <= {`COMMIT_ID_WIDTH{1'b0}};
            alu_raw_valid <= {ALU_BYPASS_DEPTH{1'b0}};
            for (i = 0; i < ALU_BYPASS_DEPTH; i = i + 1) begin
                alu_raw_mask_id[i] <= {`COMMIT_ID_WIDTH{1'b0}};
            end
        end else begin
            if (commit_valid_i) begin
                fifo_valid[commit_id_i] <= 1'b0;
                if (prev_fifo_push_valid && (prev_fifo_push_id == commit_id_i)) begin
                    prev_fifo_push_valid <= 1'b0;
                end
            end

            if (rollback_last_push) begin
                fifo_valid[prev_fifo_push_id] <= 1'b0;
                prev_fifo_push_valid <= 1'b0;
            end

            if (rd_we_valid && !fifo_full_o) begin
                fifo_valid[commit_id_o] <= 1'b1;
                prev_fifo_push_valid <= 1'b1;
                prev_fifo_push_id <= commit_id_o;
            end

            alu_raw_valid <= alu_raw_valid_n;
            for (i = 0; i < ALU_BYPASS_DEPTH; i = i + 1) begin
                alu_raw_mask_id[i] <= alu_raw_mask_id_n[i];
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            for (payload_i = 0; payload_i < FIFO_DEPTH; payload_i = payload_i + 1) begin
                fifo_rd_addr[payload_i] <= {`REG_ADDR_WIDTH{1'b0}};
                fifo_exu_type[payload_i] <= {`EX_INFO_BUS_WIDTH{1'b0}};
`ifndef SYNTHESIS
                fifo_entry[payload_i].inst_addr <= {`INST_ADDR_WIDTH{1'b0}};
                fifo_entry[payload_i].inst <= {`INST_DATA_WIDTH{1'b0}};
`endif
            end
        end else begin
            for (payload_i = 0; payload_i < FIFO_DEPTH; payload_i = payload_i + 1) begin
                if (slot_free[payload_i]) begin
                    fifo_rd_addr[payload_i] <= alloc_rd_addr_i;
                    fifo_exu_type[payload_i] <= alloc_ex_info_bus_i;
`ifndef SYNTHESIS
                    fifo_entry[payload_i].inst_addr <= alloc_inst_addr_i;
                    fifo_entry[payload_i].inst <= alloc_inst_i;
`endif
                end
            end
        end
    end

    assign long_inst_atom_lock_o = |fifo_valid;
    assign non_alu_busy_o = |non_alu_busy_vec;
    assign ordered_busy_o = |ordered_busy_vec;

endmodule
