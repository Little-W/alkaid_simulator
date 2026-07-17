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
    input wire                          mul_bypass_i,
    input wire [`COMMIT_ID_WIDTH-1:0]   mul_bypass_id_i,

    // 实际发射/分配指令信息
    input wire [   `REG_ADDR_WIDTH-1:0] alloc_rd_addr_i,
    input wire                          alloc_rd_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i,

    // 长指令完成信号
    input wire                        commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // 控制信号
    input wire flush_pop_i,

    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire long_inst_atom_lock_o,
    output wire non_alu_busy_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire bypass_bank_op1_o,
    output wire bypass_bank_op2_o,
    output wire alu_result_bank_o,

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
    output wire rs2_dep_has_older_o
);

    localparam int FIFO_DEPTH = 4;
    localparam int REG_COUNT = (1 << `REG_ADDR_WIDTH);

    reg [FIFO_DEPTH-1:0] fifo_valid;
    reg [`REG_ADDR_WIDTH-1:0] fifo_rd_addr [0:FIFO_DEPTH-1];
    reg [`EX_INFO_BUS_WIDTH-1:0] fifo_exu_type [0:FIFO_DEPTH-1];

    // The old scoreboard found the newest producer with a four-entry CAM and
    // updated one "latest" bit in every slot on each allocation.  Besides the
    // duplicated compare logic, that made the current hazard decision drive
    // the CE pins of state spread throughout the HDU.  Keep the same mapping
    // directly: one tiny asynchronous LUTRAM copy per query port.  A map entry
    // never needs to be cleared.  fifo_valid plus the address check below make
    // a stale owner harmless after completion or rollback.
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] latest_owner_rs1 [0:REG_COUNT-1];
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] latest_owner_rs2 [0:REG_COUNT-1];
    (* ram_style = "distributed" *)
    reg [`COMMIT_ID_WIDTH-1:0] latest_owner_rd [0:REG_COUNT-1];

    reg       prev_fifo_push_valid;
    reg [`COMMIT_ID_WIDTH-1:0] prev_fifo_push_id;

    reg                          alu_alloc_bank;
    reg [1:0]                    alu_bank_owner_valid;
    reg [`COMMIT_ID_WIDTH-1:0]   alu_bank_owner [0:1];
    reg                          lsu_bank_owner_valid;
    reg [`COMMIT_ID_WIDTH-1:0]   lsu_bank_owner;
    reg                          mul_bank_owner_valid;
    reg [`COMMIT_ID_WIDTH-1:0]   mul_bank_owner;
    reg                          fifo_full_r;

    reg [FIFO_DEPTH-1:0] fifo_valid_n;
    reg [`REG_ADDR_WIDTH-1:0] fifo_rd_addr_n [0:FIFO_DEPTH-1];
    reg [`EX_INFO_BUS_WIDTH-1:0] fifo_exu_type_n [0:FIFO_DEPTH-1];
    reg prev_fifo_push_valid_n;
    reg [`COMMIT_ID_WIDTH-1:0] prev_fifo_push_id_n;
    reg alu_alloc_bank_n;
    reg [1:0] alu_bank_owner_valid_n;
    reg [`COMMIT_ID_WIDTH-1:0] alu_bank_owner_n [0:1];
    reg lsu_bank_owner_valid_n;
    reg [`COMMIT_ID_WIDTH-1:0] lsu_bank_owner_n;
    reg mul_bank_owner_valid_n;
    reg [`COMMIT_ID_WIDTH-1:0] mul_bank_owner_n;
    reg fifo_full_n;

    integer owner_init_i;
    initial begin
        for (owner_init_i = 0; owner_init_i < REG_COUNT;
             owner_init_i = owner_init_i + 1) begin
            latest_owner_rs1[owner_init_i] = {`COMMIT_ID_WIDTH{1'b0}};
            latest_owner_rs2[owner_init_i] = {`COMMIT_ID_WIDTH{1'b0}};
            latest_owner_rd[owner_init_i] = {`COMMIT_ID_WIDTH{1'b0}};
        end
    end

    wire rollback_last_push = flush_pop_i && prev_fifo_push_valid;

    wire [FIFO_DEPTH-1:0] slot_free;
    genvar slot_i;
    generate
        for (slot_i = 0; slot_i < FIFO_DEPTH; slot_i = slot_i + 1) begin : free_slot_gen
            assign slot_free[slot_i] = !fifo_valid[slot_i];
        end
    endgenerate

    wire fifo_full_now = ~(|slot_free);
    assign fifo_full_o = fifo_full_r;
    assign commit_id_o =
        slot_free[0] ? `COMMIT_ID_WIDTH'd0 :
        slot_free[1] ? `COMMIT_ID_WIDTH'd1 :
        slot_free[2] ? `COMMIT_ID_WIDTH'd2 :
        slot_free[3] ? `COMMIT_ID_WIDTH'd3 : `COMMIT_ID_WIDTH'd0;

    wire is_alu_inst = (ex_info_bus == `EX_INFO_ALU);
    wire is_mul_inst = (ex_info_bus == `EX_INFO_MUL);
    wire is_csr_inst = (ex_info_bus == `EX_INFO_CSR);
    wire is_bjp_inst = (ex_info_bus == `EX_INFO_BJP);

    wire [`COMMIT_ID_WIDTH-1:0] rs1_latest_id = latest_owner_rs1[rs1_addr];
    wire [`COMMIT_ID_WIDTH-1:0] rs2_latest_id = latest_owner_rs2[rs2_addr];
    wire [`COMMIT_ID_WIDTH-1:0] rd_latest_id = latest_owner_rd[rd_addr];

    wire rs1_latest_live = fifo_valid[rs1_latest_id] &&
                           !(commit_valid_i && (commit_id_i == rs1_latest_id)) &&
                           (fifo_rd_addr[rs1_latest_id] == rs1_addr);
    wire rs2_latest_live = fifo_valid[rs2_latest_id] &&
                           !(commit_valid_i && (commit_id_i == rs2_latest_id)) &&
                           (fifo_rd_addr[rs2_latest_id] == rs2_addr);
    wire rd_latest_live = fifo_valid[rd_latest_id] &&
                          !(commit_valid_i && (commit_id_i == rd_latest_id)) &&
                          (fifo_rd_addr[rd_latest_id] == rd_addr);

    wire rs1_raw_base = rs1_re && (rs1_addr != `ZeroReg) && rs1_latest_live;
    wire rs2_raw_base = rs2_re && (rs2_addr != `ZeroReg) && rs2_latest_live;
    wire rd_waw_base = rd_we && (rd_addr != `ZeroReg) && rd_latest_live;

    wire rs1_alu_bank_bypass = rs1_raw_base &&
                                ((alu_bank_owner_valid[0] &&
                                  (alu_bank_owner[0] == rs1_latest_id)) ||
                                 (alu_bank_owner_valid[1] &&
                                  (alu_bank_owner[1] == rs1_latest_id)));
    wire rs2_alu_bank_bypass = rs2_raw_base &&
                                ((alu_bank_owner_valid[0] &&
                                  (alu_bank_owner[0] == rs2_latest_id)) ||
                                 (alu_bank_owner_valid[1] &&
                                  (alu_bank_owner[1] == rs2_latest_id)));
    wire rs1_lsu_live_bypass = rs1_raw_base && lsu_load_bypass_i &&
                               (rs1_latest_id == lsu_load_bypass_id_i);
    wire rs2_lsu_live_bypass = rs2_raw_base && lsu_load_bypass_i &&
                               (rs2_latest_id == lsu_load_bypass_id_i);
    wire rs1_lsu_bank_bypass = rs1_lsu_live_bypass ||
                               (rs1_raw_base && lsu_bank_owner_valid &&
                                (lsu_bank_owner == rs1_latest_id));
    wire rs2_lsu_bank_bypass = rs2_lsu_live_bypass ||
                               (rs2_raw_base && lsu_bank_owner_valid &&
                                (lsu_bank_owner == rs2_latest_id));
    wire rs1_mul_live_bypass = rs1_raw_base && mul_bypass_i &&
                               (rs1_latest_id == mul_bypass_id_i);
    wire rs2_mul_live_bypass = rs2_raw_base && mul_bypass_i &&
                               (rs2_latest_id == mul_bypass_id_i);
    wire rs1_mul_bank_bypass = rs1_mul_live_bypass ||
                               (rs1_raw_base && mul_bank_owner_valid &&
                                (mul_bank_owner == rs1_latest_id));
    wire rs2_mul_bank_bypass = rs2_mul_live_bypass ||
                               (rs2_raw_base && mul_bank_owner_valid &&
                                (mul_bank_owner == rs2_latest_id));
    // Keep current-cycle AGU release for fixed-latency ALU producers only.
    // LSU address chains use the wait-slot registered AGU forward path.
    wire rs1_agu_forward = is_mem_inst_i && rs1_re && rs1_raw_base &&
                           (fifo_exu_type[rs1_latest_id] == `EX_INFO_ALU) &&
                           agu_forward_valid_i[rs1_latest_id];

    assign rs1_dep_valid_o = rs1_raw_base;
    assign rs2_dep_valid_o = rs2_raw_base;
    assign rs1_dep_id_o    = rs1_raw_base ? rs1_latest_id :
                             {`COMMIT_ID_WIDTH{1'b0}};
    assign rs2_dep_id_o    = rs2_raw_base ? rs2_latest_id :
                             {`COMMIT_ID_WIDTH{1'b0}};

    // Dispatch disables BJP early ALU bypass, so this legacy scan is not behaviorally consumed.
    assign rs1_dep_has_older_o = 1'b0;
    assign rs2_dep_has_older_o = 1'b0;

    assign waw_hazard_o = rd_waw_base &&
                          (fifo_exu_type[rd_latest_id][1] ||
                           (fifo_exu_type[rd_latest_id] == `EX_INFO_BJP));

    // JALR target feeds the fetch address path, so keep its RAW dependency out
    // of the EXU bypass path. Conditional branches still use ALU compare bypass.
    wire alu_src_op1 = (is_alu_inst || is_mul_inst || bjp_cond_compare_i) &&
                       rs1_alu_bank_bypass;
    wire alu_src_op2 = (is_alu_inst || is_mul_inst ||
                        bjp_cond_compare_i || is_mem_store_i) &&
                       rs2_alu_bank_bypass;
    wire lsu_src_op1 = (is_alu_inst || is_mul_inst || bjp_cond_compare_i) &&
                       rs1_lsu_bank_bypass;
    wire lsu_src_op2 = (is_alu_inst || bjp_cond_compare_i ||
                        is_mul_inst || is_mem_store_i) &&
                       rs2_lsu_bank_bypass;
    // MUL-to-branch is low value for CoreMark and puts MUL bank data on the
    // branch redirect control path; keep MUL bypass local to ALU/MUL/store.
    wire mul_src_op1 = (is_alu_inst || is_mul_inst) && rs1_mul_bank_bypass;
    wire mul_src_op2 = (is_alu_inst || is_mul_inst || is_mem_store_i) &&
                       rs2_mul_bank_bypass;

    wire rs1_exu_bypass_ready = alu_src_op1 || lsu_src_op1 || mul_src_op1;
    wire rs2_exu_bypass_ready = alu_src_op2 || lsu_src_op2 || mul_src_op2;
    wire rs1_dep_ready = rs1_exu_bypass_ready || rs1_agu_forward;
    wire rs2_dep_ready = rs2_exu_bypass_ready;

    assign rs1_dep_blocked_o = rs1_raw_base && !rs1_dep_ready;
    assign rs2_dep_blocked_o = rs2_raw_base && !rs2_dep_ready;
    assign raw_hazard_o = inst_valid_i && (rs1_dep_blocked_o ||
                                           rs2_dep_blocked_o);
    assign agu_forward_op1_o = rs1_agu_forward;

    wire alu_bank_op1 = rs1_alu_bank_bypass &&
                        alu_bank_owner_valid[1] &&
                        (alu_bank_owner[1] == rs1_latest_id);
    wire alu_bank_op2 = rs2_alu_bank_bypass &&
                        alu_bank_owner_valid[1] &&
                        (alu_bank_owner[1] == rs2_latest_id);
    assign bypass_src_op1_o = {
        lsu_src_op1 || mul_src_op1,
        !lsu_src_op1 && (mul_src_op1 || alu_src_op1)
    };
    assign bypass_src_op2_o = {
        lsu_src_op2 || mul_src_op2,
        !lsu_src_op2 && (mul_src_op2 || alu_src_op2)
    };
    assign bypass_bank_op1_o =
        (lsu_src_op1 || mul_src_op1) ? 1'b0 :
        alu_bank_op1;
    assign bypass_bank_op2_o =
        (lsu_src_op2 || mul_src_op2) ? 1'b0 :
        alu_bank_op2;
    assign alu_result_bank_o = alu_alloc_bank;

    wire [FIFO_DEPTH-1:0] ordered_busy_vec;
    wire [FIFO_DEPTH-1:0] busy_valid_vec;
    genvar busy_i;
    generate
        for (busy_i = 0; busy_i < FIFO_DEPTH; busy_i = busy_i + 1) begin : busy_vec_gen
            assign busy_valid_vec[busy_i] =
                fifo_valid[busy_i] &&
                !(commit_valid_i && (commit_id_i == busy_i));
            assign ordered_busy_vec[busy_i] =
                busy_valid_vec[busy_i] &&
                ((fifo_exu_type[busy_i][2] && !fifo_exu_type[busy_i][0]) ||
                 (!fifo_exu_type[busy_i][2] &&
                  fifo_exu_type[busy_i][1] &&
                  fifo_exu_type[busy_i][0]));
        end
    endgenerate

    wire alloc_alu_raw = rd_we_valid &&
                         !fifo_full_now &&
                         ((alloc_ex_info_bus_i == `EX_INFO_ALU) ||
                          (alloc_ex_info_bus_i == `EX_INFO_BJP)) &&
                         alloc_rd_we_i;

    integer state_i;
    integer seq_i;

    always_comb begin
        fifo_valid_n = fifo_valid;
        prev_fifo_push_valid_n = prev_fifo_push_valid;
        prev_fifo_push_id_n = prev_fifo_push_id;
        alu_alloc_bank_n = alu_alloc_bank;
        alu_bank_owner_valid_n = alu_bank_owner_valid;
        alu_bank_owner_n[0] = alu_bank_owner[0];
        alu_bank_owner_n[1] = alu_bank_owner[1];
        lsu_bank_owner_valid_n = lsu_bank_owner_valid;
        lsu_bank_owner_n = lsu_bank_owner;
        mul_bank_owner_valid_n = mul_bank_owner_valid;
        mul_bank_owner_n = mul_bank_owner;
        fifo_full_n = fifo_full_r;

        for (state_i = 0; state_i < FIFO_DEPTH; state_i = state_i + 1) begin
            fifo_rd_addr_n[state_i] = fifo_rd_addr[state_i];
            fifo_exu_type_n[state_i] = fifo_exu_type[state_i];
        end

        if (commit_valid_i) begin
            fifo_valid_n[commit_id_i] = 1'b0;
            if (alu_bank_owner_valid[0] &&
                (alu_bank_owner[0] == commit_id_i)) begin
                alu_bank_owner_valid_n[0] = 1'b0;
            end
            if (alu_bank_owner_valid[1] &&
                (alu_bank_owner[1] == commit_id_i)) begin
                alu_bank_owner_valid_n[1] = 1'b0;
            end
            if (lsu_bank_owner_valid && (lsu_bank_owner == commit_id_i)) begin
                lsu_bank_owner_valid_n = 1'b0;
            end
            if (mul_bank_owner_valid && (mul_bank_owner == commit_id_i)) begin
                mul_bank_owner_valid_n = 1'b0;
            end
            if (prev_fifo_push_valid && (prev_fifo_push_id == commit_id_i)) begin
                prev_fifo_push_valid_n = 1'b0;
            end
        end

        if (rollback_last_push) begin
            fifo_valid_n[prev_fifo_push_id] = 1'b0;
            if (alu_bank_owner_valid[0] &&
                (alu_bank_owner[0] == prev_fifo_push_id)) begin
                alu_bank_owner_valid_n[0] = 1'b0;
            end
            if (alu_bank_owner_valid[1] &&
                (alu_bank_owner[1] == prev_fifo_push_id)) begin
                alu_bank_owner_valid_n[1] = 1'b0;
            end
            if (lsu_bank_owner_valid &&
                (lsu_bank_owner == prev_fifo_push_id)) begin
                lsu_bank_owner_valid_n = 1'b0;
            end
            if (mul_bank_owner_valid &&
                (mul_bank_owner == prev_fifo_push_id)) begin
                mul_bank_owner_valid_n = 1'b0;
            end
            prev_fifo_push_valid_n = 1'b0;
        end

        if (rd_we_valid) begin
            fifo_valid_n[commit_id_o] = 1'b1;
            if (alu_bank_owner_valid_n[0] &&
                (alu_bank_owner_n[0] == commit_id_o)) begin
                alu_bank_owner_valid_n[0] = 1'b0;
            end
            if (alu_bank_owner_valid_n[1] &&
                (alu_bank_owner_n[1] == commit_id_o)) begin
                alu_bank_owner_valid_n[1] = 1'b0;
            end
            if (lsu_bank_owner_valid_n &&
                (lsu_bank_owner_n == commit_id_o)) begin
                lsu_bank_owner_valid_n = 1'b0;
            end
            if (mul_bank_owner_valid_n &&
                (mul_bank_owner_n == commit_id_o)) begin
                mul_bank_owner_valid_n = 1'b0;
            end
            // A non-writing instruction may still carry arbitrary bits in its
            // decoded rd field.  Canonicalize those slots to x0 so that a
            // stale owner-table entry cannot alias a reused commit ID.
            fifo_rd_addr_n[commit_id_o] =
                (alloc_rd_we_i && (alloc_rd_addr_i != `ZeroReg)) ?
                    alloc_rd_addr_i : `ZeroReg;
            fifo_exu_type_n[commit_id_o] = alloc_ex_info_bus_i;
            prev_fifo_push_valid_n = 1'b1;
            prev_fifo_push_id_n = commit_id_o;
        end

        if (alloc_alu_raw) begin
            alu_bank_owner_valid_n[alu_alloc_bank] = 1'b1;
            alu_bank_owner_n[alu_alloc_bank] = commit_id_o;
            alu_alloc_bank_n = ~alu_alloc_bank;
        end

        if (lsu_load_bypass_i &&
            !(commit_valid_i && (commit_id_i == lsu_load_bypass_id_i))) begin
            lsu_bank_owner_valid_n = 1'b1;
            lsu_bank_owner_n = lsu_load_bypass_id_i;
        end

        if (mul_bypass_i &&
            !(commit_valid_i && (commit_id_i == mul_bypass_id_i))) begin
            mul_bank_owner_valid_n = 1'b1;
            mul_bank_owner_n = mul_bypass_id_i;
        end

        fifo_full_n = &fifo_valid_n;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            fifo_valid <= {FIFO_DEPTH{1'b0}};
            prev_fifo_push_valid <= 1'b0;
            alu_bank_owner_valid <= 2'b00;
            lsu_bank_owner_valid <= 1'b0;
            mul_bank_owner_valid <= 1'b0;
            alu_alloc_bank <= 1'b0;
            fifo_full_r <= 1'b0;
        end else begin
            fifo_valid <= fifo_valid_n;
            prev_fifo_push_valid <= prev_fifo_push_valid_n;
            alu_bank_owner_valid <= alu_bank_owner_valid_n;
            lsu_bank_owner_valid <= lsu_bank_owner_valid_n;
            mul_bank_owner_valid <= mul_bank_owner_valid_n;
            alu_alloc_bank <= alu_alloc_bank_n;
            fifo_full_r <= fifo_full_n;
        end
    end

    always_ff @(posedge clk) begin
        prev_fifo_push_id <= prev_fifo_push_id_n;
        alu_bank_owner[0] <= alu_bank_owner_n[0];
        alu_bank_owner[1] <= alu_bank_owner_n[1];
        lsu_bank_owner <= lsu_bank_owner_n;
        mul_bank_owner <= mul_bank_owner_n;
        for (seq_i = 0; seq_i < FIFO_DEPTH; seq_i = seq_i + 1) begin
            fifo_rd_addr[seq_i] <= fifo_rd_addr_n[seq_i];
            fifo_exu_type[seq_i] <= fifo_exu_type_n[seq_i];
        end
    end

    always_ff @(posedge clk) begin
        if (rd_we_valid && alloc_rd_we_i &&
            (alloc_rd_addr_i != `ZeroReg)) begin
            latest_owner_rs1[alloc_rd_addr_i] <= commit_id_o;
            latest_owner_rs2[alloc_rd_addr_i] <= commit_id_o;
            latest_owner_rd[alloc_rd_addr_i] <= commit_id_o;
        end
    end

    wire scoreboard_busy = |fifo_valid;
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
