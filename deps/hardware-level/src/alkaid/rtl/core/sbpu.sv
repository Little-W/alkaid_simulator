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
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,          // PC指针
    input wire                        any_stall_i,   // 流水线暂停信号
    input wire                        branch_feedback_valid_i,
    input wire                        branch_feedback_taken_i,
    input wire [`INST_ADDR_WIDTH-1:0] branch_feedback_pc_i,
    input wire                        ras_push_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] ras_push_addr_i,
    input wire                        ras_pop_valid_i,

    output wire branch_taken_o,  // 预测是否为分支
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,  // 预测的分支地址
    // 添加新的输出信号传递给EXU
    output wire is_pred_branch_o  // 当前指令是经过预测的有条件分支指令
    // 删除与预测验证相关的接口，因为已移至EXU
);
    localparam int BHT_ENTRIES = 16384;
    localparam int BHT_INDEX_W = $clog2(BHT_ENTRIES);
    localparam int RAS_DEPTH = 16;
    localparam int RAS_PTR_W = $clog2(RAS_DEPTH + 1);
    reg [1:0] bht_counter [0:BHT_ENTRIES-1];
    reg       bht_valid   [0:BHT_ENTRIES-1];
    reg [`INST_ADDR_WIDTH-1:0] ras_stack [0:RAS_DEPTH-1];
    reg [RAS_PTR_W-1:0] ras_count;

    wire [6:0] opcode = inst_i[6:0];
    wire [2:0] funct3 = inst_i[14:12];
    wire [4:0] rd = inst_i[11:7];
    wire [4:0] rs1 = inst_i[19:15];
    wire [11:0] imm12 = inst_i[31:20];

    wire opcode_1100011 = (opcode == 7'b1100011);
    wire opcode_1101111 = (opcode == 7'b1101111);
    wire opcode_1100111 = (opcode == 7'b1100111);

    wire inst_type_branch = opcode_1100011;
    wire inst_jal = opcode_1101111;
    wire inst_jalr = opcode_1100111;

    wire [`INST_ADDR_WIDTH-1:0] inst_b_type_imm = {{(`INST_ADDR_WIDTH-12){inst_i[31]}}, inst_i[7], inst_i[30:25], inst_i[11:8], 1'b0};
    wire [`INST_ADDR_WIDTH-1:0] inst_j_type_imm = {
        {(`INST_ADDR_WIDTH-20){inst_i[31]}}, inst_i[19:12], inst_i[20], inst_i[30:21], 1'b0
    };

    wire [BHT_INDEX_W-1:0] bht_index = pc_i[BHT_INDEX_W+1:2];
    wire [BHT_INDEX_W-1:0] bht_update_index = branch_feedback_pc_i[BHT_INDEX_W+1:2];
    wire bht_predict_taken = bht_valid[bht_index] ? bht_counter[bht_index][1] :
                             inst_b_type_imm[`INST_ADDR_WIDTH-1];
    wire rd_is_link = (rd == 5'd1) || (rd == 5'd5);
    wire rs1_is_link = (rs1 == 5'd1) || (rs1 == 5'd5);
    wire ras_empty = (ras_count == {RAS_PTR_W{1'b0}});
    wire [RAS_PTR_W-1:0] ras_top_idx = ras_empty ? {RAS_PTR_W{1'b0}} : (ras_count - 1'b1);
    wire [`INST_ADDR_WIDTH-1:0] ras_top_addr = ras_stack[ras_top_idx];
`ifdef ENABLE_RETURN_RAS_PRED
    wire inst_ret = inst_valid_i & inst_jalr & (funct3 == 3'b000) & (rd == `ZeroReg) &
                    rs1_is_link & (imm12 == 12'b0) & !ras_empty;
`else
    wire inst_ret = 1'b0;
`endif

    integer i;
    always @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < BHT_ENTRIES; i = i + 1) begin
                bht_counter[i] <= 2'b01;
                bht_valid[i] <= 1'b0;
            end
            ras_count <= {RAS_PTR_W{1'b0}};
        end else begin
            if (branch_feedback_valid_i) begin
                bht_valid[bht_update_index] <= 1'b1;
                if (branch_feedback_taken_i) begin
                    if (bht_counter[bht_update_index] != 2'b11)
                        bht_counter[bht_update_index] <= bht_counter[bht_update_index] + 2'b01;
                end else begin
                    if (bht_counter[bht_update_index] != 2'b00)
                        bht_counter[bht_update_index] <= bht_counter[bht_update_index] - 2'b01;
                end
            end

            case ({ras_push_valid_i, ras_pop_valid_i})
                2'b10: begin
                    if (ras_count < RAS_DEPTH) begin
                        ras_stack[ras_count] <= ras_push_addr_i;
                        ras_count <= ras_count + 1'b1;
                    end else begin
                        ras_stack[RAS_DEPTH-1] <= ras_push_addr_i;
                    end
                end
                2'b01: begin
                    if (!ras_empty)
                        ras_count <= ras_count - 1'b1;
                end
                2'b11: begin
                    if (ras_empty) begin
                        ras_stack[0] <= ras_push_addr_i;
                        ras_count <= {{(RAS_PTR_W-1){1'b0}}, 1'b1};
                    end else begin
                        ras_stack[ras_top_idx] <= ras_push_addr_i;
                    end
                end
                default: begin
                end
            endcase
        end
    end

`ifdef DEBUG_RAS_TRACE
    always @(posedge clk) begin
        if (rst_n) begin
            if (ras_push_valid_i) begin
                $display("RASDBG push addr=%08x depth=%0d", ras_push_addr_i, ras_count);
            end
            if (ras_pop_valid_i) begin
                $display("RASDBG pop depth=%0d", ras_count);
            end
            if (inst_ret && !any_stall_i) begin
                $display("RASDBG pred_ret pc=%08x target=%08x depth=%0d", pc_i, ras_top_addr, ras_count);
            end
        end
    end
`endif

    // 内部信号
    wire is_pred_branch = inst_valid_i & inst_type_branch & bht_predict_taken;
    wire is_pred_ret = inst_ret;
    wire is_pred_jal = inst_valid_i & (inst_jal);

    assign is_pred_branch_o = is_pred_branch | is_pred_ret;

    // 预测条件分支、JAL和标准ret。
    wire        branch_taken = is_pred_branch | is_pred_jal | is_pred_ret;

    reg  [`INST_ADDR_WIDTH-1:0] branch_addr;

    always @(*) begin
        // 默认值，避免锁存器
        branch_addr = pc_i + 4;

        case (1'b1)
            inst_type_branch: branch_addr = pc_i + inst_b_type_imm;
            inst_jal:         branch_addr = pc_i + inst_j_type_imm;
            inst_ret:         branch_addr = ras_top_addr;
            default:          ;
        endcase
    end

    assign branch_taken_o = branch_taken & ~any_stall_i;  // 分支预测结果，且不在暂停状态
    assign branch_addr_o = branch_addr;

    // 预测跳但实际没跳的情况的处理逻辑在EXU
endmodule
