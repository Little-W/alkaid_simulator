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

//静态分支预测模块
module sbpu (
    input wire clk,
    input wire rst_n,

    input wire [`INST_DATA_WIDTH-1:0] inst_i,        // 指令内容
    input wire                        inst_valid_i,  // 指令有效信号
    input wire                        inst_len_2_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,          // PC指针
    input wire                        any_stall_i,   // 流水线暂停信号
    input wire                        bp_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire                        bp_update_taken_i,
    input wire                        bp_update_static_taken_i,
    input wire                        bp_update_backward_i,
    input wire                        jalr_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_i,

    output wire branch_taken_o,  // 预测是否为分支
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,  // 预测的分支地址
    // 添加新的输出信号传递给EXU
    output wire is_pred_branch_o, // 当前指令是经过预测的有条件分支指令
    output wire is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o
    // 删除与预测验证相关的接口，因为已移至EXU
);
    localparam int BHT_ENTRIES = 32;
    localparam int BHT_INDEX_WIDTH = 5;
    localparam bit ENABLE_LOOP_PRED = 1'b1;
    localparam int LOOP_ENTRIES = 8;
    localparam int LOOP_INDEX_WIDTH = 3;
    localparam int LOOP_TAG_WIDTH = 10;
    localparam int LOOP_COUNT_WIDTH = 5;
    localparam bit ENABLE_CORR_PRED = 1'b1;
    localparam int CORR_HISTORY_ENTRIES = 32;
    localparam int CORR_HISTORY_INDEX_WIDTH = 5;
    localparam int CORR_HISTORY_BITS = 2;
    localparam int CORR_PHT_ENTRIES = 128;
    localparam int CORR_PHT_INDEX_WIDTH = 7;
    localparam int JALR_ENTRIES = 8;
    localparam int JALR_INDEX_WIDTH = 3;
    localparam int JALR_TAG_WIDTH = `INST_ADDR_WIDTH - 2 - JALR_INDEX_WIDTH;
    localparam int RAS_DEPTH = 2;
    localparam int RAS_INDEX_WIDTH = 1;
    localparam int RAS_PTR_WIDTH = 2;

    (* ram_style = "distributed" *) reg [1:0] bht_ctr [0:BHT_ENTRIES-1];
    reg loop_valid [0:LOOP_ENTRIES-1];
    reg [LOOP_TAG_WIDTH-1:0] loop_tag [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_trip [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_iter [0:LOOP_ENTRIES-1];
    reg [1:0] loop_conf [0:LOOP_ENTRIES-1];
    reg [CORR_HISTORY_BITS-1:0] corr_hist [0:CORR_HISTORY_ENTRIES-1];
    (* ram_style = "distributed" *) reg [1:0] corr_ctr [0:CORR_PHT_ENTRIES-1];
    reg [1:0] corr_sel [0:CORR_HISTORY_ENTRIES-1];
    reg jalr_valid [0:JALR_ENTRIES-1];
    reg [JALR_TAG_WIDTH-1:0] jalr_tag [0:JALR_ENTRIES-1];
    reg [`INST_ADDR_WIDTH-1:0] jalr_target [0:JALR_ENTRIES-1];
    reg [`INST_ADDR_WIDTH-1:0] ras_stack [0:RAS_DEPTH-1];
    reg [RAS_PTR_WIDTH-1:0] ras_sp;

    wire [BHT_INDEX_WIDTH-1:0] pred_index =
        pc_i[2+:BHT_INDEX_WIDTH] ^ pc_i[11+:BHT_INDEX_WIDTH];
    wire [BHT_INDEX_WIDTH-1:0] update_index =
        bp_update_pc_i[2+:BHT_INDEX_WIDTH] ^ bp_update_pc_i[11+:BHT_INDEX_WIDTH];
    wire [LOOP_INDEX_WIDTH-1:0] loop_pred_index = pc_i[2+:LOOP_INDEX_WIDTH];
    wire [LOOP_INDEX_WIDTH-1:0] loop_update_index = bp_update_pc_i[2+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] loop_pred_tag = pc_i[6+:LOOP_TAG_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] loop_update_tag = bp_update_pc_i[6+:LOOP_TAG_WIDTH];
    wire [CORR_HISTORY_INDEX_WIDTH-1:0] corr_pred_hist_index =
        pc_i[2+:CORR_HISTORY_INDEX_WIDTH] ^ pc_i[11+:CORR_HISTORY_INDEX_WIDTH];
    wire [CORR_HISTORY_INDEX_WIDTH-1:0] corr_update_hist_index =
        bp_update_pc_i[2+:CORR_HISTORY_INDEX_WIDTH] ^
        bp_update_pc_i[11+:CORR_HISTORY_INDEX_WIDTH];
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_pred_pc_index =
        pc_i[2+:CORR_PHT_INDEX_WIDTH] ^ pc_i[11+:CORR_PHT_INDEX_WIDTH];
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_update_pc_index =
        bp_update_pc_i[2+:CORR_PHT_INDEX_WIDTH] ^
        bp_update_pc_i[11+:CORR_PHT_INDEX_WIDTH];
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_pred_index =
        corr_pred_pc_index ^
        {{(CORR_PHT_INDEX_WIDTH-CORR_HISTORY_BITS){1'b0}},
         corr_hist[corr_pred_hist_index]};
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_update_index =
        corr_update_pc_index ^
        {{(CORR_PHT_INDEX_WIDTH-CORR_HISTORY_BITS){1'b0}},
         corr_hist[corr_update_hist_index]};
    wire [JALR_INDEX_WIDTH-1:0] jalr_pred_index = pc_i[2+:JALR_INDEX_WIDTH];
    wire [JALR_INDEX_WIDTH-1:0] jalr_update_index =
        jalr_update_pc_i[2+:JALR_INDEX_WIDTH];
    wire [JALR_TAG_WIDTH-1:0] jalr_pred_tag =
        pc_i[2+JALR_INDEX_WIDTH+:JALR_TAG_WIDTH];
    wire [JALR_TAG_WIDTH-1:0] jalr_update_tag =
        jalr_update_pc_i[2+JALR_INDEX_WIDTH+:JALR_TAG_WIDTH];

    integer bht_i;
    initial begin
        for (bht_i = 0; bht_i < BHT_ENTRIES; bht_i = bht_i + 1) begin
            bht_ctr[bht_i] = 2'b10;
        end
        for (bht_i = 0; bht_i < LOOP_ENTRIES; bht_i = bht_i + 1) begin
            loop_valid[bht_i] = 1'b0;
            loop_tag[bht_i] = {LOOP_TAG_WIDTH{1'b0}};
            loop_trip[bht_i] = {LOOP_COUNT_WIDTH{1'b0}};
            loop_iter[bht_i] = {LOOP_COUNT_WIDTH{1'b0}};
            loop_conf[bht_i] = 2'b00;
        end
        for (bht_i = 0; bht_i < CORR_HISTORY_ENTRIES; bht_i = bht_i + 1) begin
            corr_hist[bht_i] = {CORR_HISTORY_BITS{1'b0}};
            corr_sel[bht_i] = 2'b01;
        end
        for (bht_i = 0; bht_i < CORR_PHT_ENTRIES; bht_i = bht_i + 1) begin
            corr_ctr[bht_i] = 2'b10;
        end
        for (bht_i = 0; bht_i < JALR_ENTRIES; bht_i = bht_i + 1) begin
            jalr_valid[bht_i] = 1'b0;
            jalr_tag[bht_i] = {JALR_TAG_WIDTH{1'b0}};
            jalr_target[bht_i] = {`INST_ADDR_WIDTH{1'b0}};
        end
        for (bht_i = 0; bht_i < RAS_DEPTH; bht_i = bht_i + 1) begin
            ras_stack[bht_i] = {`INST_ADDR_WIDTH{1'b0}};
        end
        ras_sp = {RAS_PTR_WIDTH{1'b0}};
    end

    wire [6:0] opcode = inst_i[6:0];

    wire opcode_1100011 = (opcode == 7'b1100011);
    wire opcode_1101111 = (opcode == 7'b1101111);
    wire opcode_1100111 = (opcode == 7'b1100111);

    wire inst_type_branch = opcode_1100011;
    wire inst_jal = opcode_1101111;
    wire inst_jalr = opcode_1100111;
    wire [4:0] rd = inst_i[11:7];
    wire [4:0] rs1 = inst_i[19:15];
    wire [`INST_ADDR_WIDTH-1:0] inst_i_type_imm =
        {{(`INST_ADDR_WIDTH-12){inst_i[31]}}, inst_i[31:20]};
    wire inst_jal_call = inst_jal && ((rd == 5'd1) || (rd == 5'd5));
    wire inst_jalr_ret = inst_jalr && (rd == 5'd0) &&
                         ((rs1 == 5'd1) || (rs1 == 5'd5)) &&
                         (inst_i_type_imm == {`INST_ADDR_WIDTH{1'b0}});
    wire ras_nonempty = |ras_sp;
    wire ras_full = ras_sp[1];
    wire [RAS_INDEX_WIDTH-1:0] ras_top_index = ras_sp[1] ? 1'b1 : 1'b0;
    wire [RAS_INDEX_WIDTH-1:0] ras_push_index = ras_full ? 1'b1 : ras_sp[0];
    wire ras_pred_hit = inst_jalr_ret && ras_nonempty;
    wire jalr_btb_hit =
        inst_jalr &&
        jalr_valid[jalr_pred_index] &&
        (jalr_tag[jalr_pred_index] == jalr_pred_tag);
    wire jalr_pred_hit = ras_pred_hit || jalr_btb_hit;
    wire [`INST_ADDR_WIDTH-1:0] jalr_pred_target =
        ras_pred_hit ? ras_stack[ras_top_index] :
        jalr_target[jalr_pred_index];

    wire [`INST_ADDR_WIDTH-1:0] inst_b_type_imm = {{(`INST_ADDR_WIDTH-12){inst_i[31]}}, inst_i[7], inst_i[30:25], inst_i[11:8], 1'b0};
    wire [`INST_ADDR_WIDTH-1:0] inst_j_type_imm = {
        {(`INST_ADDR_WIDTH-20){inst_i[31]}}, inst_i[19:12], inst_i[20], inst_i[30:21], 1'b0
    };

    wire [2:0] branch_funct3 = inst_i[14:12];
    wire branch_forward_likely =
        !inst_b_type_imm[31] &&
        ((branch_funct3 == 3'b001) || (branch_funct3 == 3'b111));
    wire static_pred_branch = inst_b_type_imm[31] || branch_forward_likely;
    wire [1:0] pred_state = bht_ctr[pred_index];
    wire agree_pred_branch = pred_state[1] ? static_pred_branch : !static_pred_branch;
    wire loop_pred_hit =
        ENABLE_LOOP_PRED &&
        inst_type_branch && inst_b_type_imm[31] &&
        loop_valid[loop_pred_index] &&
        (loop_tag[loop_pred_index] == loop_pred_tag);
    wire loop_pred_ready =
        loop_pred_hit &&
        loop_conf[loop_pred_index][1] &&
        (loop_trip[loop_pred_index] != {LOOP_COUNT_WIDTH{1'b0}});
    wire loop_pred_last_iter =
        loop_iter[loop_pred_index] ==
        (loop_trip[loop_pred_index] - {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire loop_pred_branch = !loop_pred_last_iter;
    wire base_pred_branch = loop_pred_ready ? loop_pred_branch : agree_pred_branch;
    wire corr_agree_pred_branch =
        corr_ctr[corr_pred_index][1] ? static_pred_branch : !static_pred_branch;
    wire corr_pred_select =
        ENABLE_CORR_PRED && corr_sel[corr_pred_hist_index][1];
    wire cond_pred_branch =
        corr_pred_select ? corr_agree_pred_branch : base_pred_branch;
    wire update_agree = (bp_update_taken_i == bp_update_static_taken_i);
    wire update_backward = bp_update_backward_i;
    wire loop_update_hit =
        loop_valid[loop_update_index] &&
        (loop_tag[loop_update_index] == loop_update_tag);
    wire loop_update_ready =
        loop_update_hit &&
        loop_conf[loop_update_index][1] &&
        (loop_trip[loop_update_index] != {LOOP_COUNT_WIDTH{1'b0}});
    wire loop_update_last_iter =
        loop_iter[loop_update_index] ==
        (loop_trip[loop_update_index] - {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire loop_update_pred_branch = !loop_update_last_iter;
    wire bht_update_pred_branch =
        bht_ctr[update_index][1] ? bp_update_static_taken_i :
        !bp_update_static_taken_i;
    wire base_update_pred_branch =
        loop_update_ready ? loop_update_pred_branch : bht_update_pred_branch;
    wire corr_update_pred_branch =
        corr_ctr[corr_update_index][1] ? bp_update_static_taken_i :
        !bp_update_static_taken_i;
    wire loop_iter_sat = &loop_iter[loop_update_index];
    wire [LOOP_COUNT_WIDTH-1:0] loop_observed_trip =
        loop_iter_sat ? {LOOP_COUNT_WIDTH{1'b1}} :
                        (loop_iter[loop_update_index] +
                         {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
`ifdef ALKAID_ENABLE_C
    wire [`INST_ADDR_WIDTH-1:0] link_pc =
        pc_i + (inst_len_2_i ? `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4);
`else
    wire [`INST_ADDR_WIDTH-1:0] link_pc = pc_i + `INST_ADDR_WIDTH'd4;
`endif

    always @(posedge clk) begin
        if (rst_n && inst_valid_i && !any_stall_i) begin
            if (inst_jal_call) begin
                ras_stack[ras_push_index] <= link_pc;
                if (!ras_full) begin
                    ras_sp <= ras_sp + {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
                end
            end else if (ras_pred_hit) begin
                ras_sp <= ras_sp - {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
            end
        end
        if (rst_n && bp_update_valid_i) begin
            if (ENABLE_CORR_PRED) begin
                if (corr_update_pred_branch != base_update_pred_branch) begin
                    if (corr_update_pred_branch == bp_update_taken_i) begin
                        if (corr_sel[corr_update_hist_index] != 2'b11) begin
                            corr_sel[corr_update_hist_index] <=
                                corr_sel[corr_update_hist_index] + 2'b01;
                        end
                    end else if (base_update_pred_branch == bp_update_taken_i) begin
                        if (corr_sel[corr_update_hist_index] != 2'b00) begin
                            corr_sel[corr_update_hist_index] <=
                                corr_sel[corr_update_hist_index] - 2'b01;
                        end
                    end
                end

                case (corr_ctr[corr_update_index])
                    2'b00: corr_ctr[corr_update_index] <= update_agree ? 2'b01 : 2'b00;
                    2'b01: corr_ctr[corr_update_index] <= update_agree ? 2'b10 : 2'b00;
                    2'b10: corr_ctr[corr_update_index] <= update_agree ? 2'b11 : 2'b01;
                    default: corr_ctr[corr_update_index] <= update_agree ? 2'b11 : 2'b10;
                endcase
                corr_hist[corr_update_hist_index] <=
                    {corr_hist[corr_update_hist_index][CORR_HISTORY_BITS-2:0],
                     bp_update_taken_i};
            end

            case (bht_ctr[update_index])
                2'b00: bht_ctr[update_index] <= update_agree ? 2'b01 : 2'b00;
                2'b01: bht_ctr[update_index] <= update_agree ? 2'b10 : 2'b00;
                2'b10: bht_ctr[update_index] <= update_agree ? 2'b11 : 2'b01;
                default: bht_ctr[update_index] <= update_agree ? 2'b11 : 2'b10;
            endcase

            if (ENABLE_LOOP_PRED && update_backward) begin
                if (!loop_update_hit) begin
                    loop_valid[loop_update_index] <= 1'b1;
                    loop_tag[loop_update_index] <= loop_update_tag;
                    loop_trip[loop_update_index] <= {LOOP_COUNT_WIDTH{1'b0}};
                    loop_iter[loop_update_index] <=
                        bp_update_taken_i ? {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1} :
                                            {LOOP_COUNT_WIDTH{1'b0}};
                    loop_conf[loop_update_index] <= 2'b00;
                end else if (bp_update_taken_i) begin
                    if (!loop_iter_sat) begin
                        loop_iter[loop_update_index] <=
                            loop_iter[loop_update_index] +
                            {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1};
                    end
                end else begin
                    if ((loop_trip[loop_update_index] == loop_observed_trip) &&
                        (loop_trip[loop_update_index] != {LOOP_COUNT_WIDTH{1'b0}})) begin
                        if (loop_conf[loop_update_index] != 2'b11) begin
                            loop_conf[loop_update_index] <= loop_conf[loop_update_index] + 2'b01;
                        end
                    end else begin
                        loop_trip[loop_update_index] <= loop_observed_trip;
                        loop_conf[loop_update_index] <= 2'b00;
                    end
                    loop_iter[loop_update_index] <= {LOOP_COUNT_WIDTH{1'b0}};
                end
            end
        end
        if (rst_n && jalr_update_valid_i) begin
            jalr_valid[jalr_update_index] <= 1'b1;
            jalr_tag[jalr_update_index] <= jalr_update_tag;
            jalr_target[jalr_update_index] <= jalr_update_target_i;
        end
    end

    wire [`INST_ADDR_WIDTH-1:0] branch_target_addr = pc_i + inst_b_type_imm;
    wire [`INST_ADDR_WIDTH-1:0] jal_target_addr = pc_i + inst_j_type_imm;

    // 内部信号
    wire is_pred_branch = inst_valid_i & inst_type_branch & cond_pred_branch;
    wire is_pred_jal = inst_valid_i & inst_jal;

    // 标识当前指令是否为分支指令（用于传递给EXU）
    // 加回JALR和JAL判断
    assign is_pred_branch_o = is_pred_branch;
    assign is_pred_jalr_o = inst_valid_i & jalr_pred_hit;

    // wire [31:0] inst_i_type_imm = {{20{inst_i[31]}}, inst_i[31:20]};  // 为JALR添加I-type立即数

    // 只预测条件分支指令和JAL
    // 我们不预测JALR，因为我们无法在这个阶段读取寄存器
    wire        branch_taken = is_pred_branch | is_pred_jal | (inst_valid_i & jalr_pred_hit);

    assign branch_taken_o = branch_taken & ~any_stall_i;  // 分支预测结果，且不在暂停状态
    assign branch_addr_o = jalr_pred_hit ? jalr_pred_target :
                           inst_jal ? jal_target_addr :
                           branch_target_addr;
    assign pred_target_o = branch_addr_o;

    // 预测跳但实际没跳的情况的处理逻辑在EXU
endmodule
