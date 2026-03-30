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


module exu_bru (
    input wire                        clk,
    input wire                        rst_n,
    input wire                        req_bjp_i,
    input wire                        bjp_op_jal_i,      // JAL指令标志
    input wire                        bjp_op_beq_i,
    input wire                        bjp_op_bne_i,
    input wire                        bjp_op_blt_i,
    input wire                        bjp_op_bltu_i,
    input wire                        bjp_op_bge_i,
    input wire                        bjp_op_bgeu_i,
    input wire                        bjp_op_jalr_i,     // JALR指令标志
    input wire [  `BP_KIND_WIDTH-1:0] bjp_kind_i,        // dispatch级别已分类的控制流类型
    input wire                        is_pred_branch_i,  // 前级是否进行了分支预测
    input wire [`INST_ADDR_WIDTH-1:0] pred_addr_i,       // 前级预测目标
    input wire [      `GHR_WIDTH-1:0] pred_ghr_i,        // 前级预测GHR快照
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,       // 当前指令PC

    input wire [31:0] bjp_adder_result_i,
    input wire [31:0] bjp_next_pc_i,
    input wire        op1_eq_op2_i,
    input wire        op1_ge_op2_signed_i,
    input wire        op1_ge_op2_unsigned_i,

    input wire                        sys_op_fence_i,  // FENCE指令
    // 统一冲刷请求（CLINT或BRU跳转）
    input wire                        flush_req_i,
    input wire [`INST_ADDR_WIDTH-1:0] int_addr_i,

    // 跳转输出
    output wire                        jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_addr_o,

    // BHT回写接口
    output wire                        update_valid_o,   // 需要更新BHT
    output wire [`INST_ADDR_WIDTH-1:0] update_pc_o,      // 被更新指令PC
    output wire [`INST_ADDR_WIDTH-1:0] update_target_o,  // 被更新目标地址
    output wire [  `BP_KIND_WIDTH-1:0] update_kind_o,    // 被更新类型
    output wire                        real_taken_o,     // 分支实际结果
    output wire [      `GHR_WIDTH-1:0] update_ghr_o,     // 回写用GHR快照

    // 新增：非对齐跳转信号
    output wire misaligned_fetch_o
);
`ifdef ENABLE_BP_DEBUG
    function automatic string bp_kind_to_str(input logic [`BP_KIND_WIDTH-1:0] kind);
        case (kind)
            BPKIND_BRANCH:   bp_kind_to_str = "BRANCH";
            BPKIND_JAL:      bp_kind_to_str = "JAL";
            BPKIND_CALL:     bp_kind_to_str = "CALL";
            BPKIND_RET:      bp_kind_to_str = "RET";
            BPKIND_INDIRECT: bp_kind_to_str = "INDIRECT";
            default:         bp_kind_to_str = "INVALID";
        endcase
    endfunction

    function automatic real bp_pct(input integer hit_cnt, input integer total_cnt);
        if (total_cnt == 0) begin
            bp_pct = 0.0;
        end else begin
            bp_pct = ($itor(hit_cnt) * 100.0) / $itor(total_cnt);
        end
    endfunction
`endif

    // 内部信号
    wire        jump_flag_d;
    wire [31:0] jalr_target_addr;
    wire        branch_cond;

    // 使用dispatch_pipe传递下来的比较结果
    wire        op1_eq_op2 = op1_eq_op2_i;
    wire        op1_ge_op2_signed = op1_ge_op2_signed_i;
    wire        op1_ge_op2_unsigned = op1_ge_op2_unsigned_i;

    // 实际条件分支结果
    assign branch_cond = req_bjp_i & (
        (bjp_op_beq_i  &  op1_eq_op2) |
        (bjp_op_bne_i  & ~op1_eq_op2) |
        (bjp_op_blt_i  & ~op1_ge_op2_signed) |
    (bjp_op_bge_i  &  op1_ge_op2_signed) |
    (bjp_op_bltu_i & ~op1_ge_op2_unsigned) |
    (bjp_op_bgeu_i &  op1_ge_op2_unsigned) |
        bjp_op_jalr_i
    );
    wire actual_taken = req_bjp_i & (branch_cond | bjp_op_jal_i | bjp_op_jalr_i);

    // JALR目标地址需要清除最低位
    assign jalr_target_addr = (bjp_adder_result_i & ~32'h1);

    wire [`INST_ADDR_WIDTH-1:0] actual_target = bjp_op_jalr_i
        ? jalr_target_addr
        : bjp_adder_result_i;

    wire taken_miss = is_pred_branch_i ^ actual_taken;
    wire target_miss = is_pred_branch_i & actual_taken & (pred_addr_i != actual_target);

`ifdef ENABLE_BP_DEBUG
    wire    bp_event_valid = (req_bjp_i || is_pred_branch_i) & ~flush_req_i;
    wire    bp_dir_hit = (is_pred_branch_i == actual_taken);
    wire    bp_full_hit = bp_dir_hit & (~actual_taken | (pred_addr_i == actual_target));

    integer bp_total_cnt;
    integer bp_dir_hit_cnt;
    integer bp_full_hit_cnt;
`endif

    // 跳转标志判断，增加目标失配处理
    assign jump_flag_d = sys_op_fence_i | taken_miss | target_miss;

    // 跳转地址选择逻辑
    wire [`INST_ADDR_WIDTH-1:0] jump_addr_d =
        sys_op_fence_i ? bjp_next_pc_i : (actual_taken ? actual_target : bjp_next_pc_i);

    wire misaligned_fetch_d = ((jump_addr_d[1:0] != 2'b00) && (jump_flag_d || bjp_op_jal_i));
    wire jump_flag_reg_d = jump_flag_d & ~misaligned_fetch_d & ~flush_req_i;

    wire update_valid_d = (req_bjp_i || is_pred_branch_i) & ~flush_req_i;
    wire [`INST_ADDR_WIDTH-1:0] update_pc_d = inst_addr_i;  // 当前指令的PC
    wire [`INST_ADDR_WIDTH-1:0] update_target_d = actual_target;
    wire real_taken_d = actual_taken;

    reg jump_flag_q;
    reg [`INST_ADDR_WIDTH-1:0] jump_addr_q;
    reg misaligned_fetch_q;

    reg update_valid_q;
    reg [`INST_ADDR_WIDTH-1:0] update_pc_q;
    reg [`INST_ADDR_WIDTH-1:0] update_target_q;
    reg [`BP_KIND_WIDTH-1:0] update_kind_q;
    reg real_taken_q;
    reg [`GHR_WIDTH-1:0] update_ghr_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            jump_flag_q     <= 1'b0;
            jump_addr_q     <= {`INST_ADDR_WIDTH{1'b0}};
            misaligned_fetch_q <= 1'b0;
            update_valid_q  <= 1'b0;
            update_pc_q     <= {`INST_ADDR_WIDTH{1'b0}};
            update_target_q <= {`INST_ADDR_WIDTH{1'b0}};
            update_kind_q   <= BPKIND_INVALID;
            real_taken_q    <= 1'b0;
            update_ghr_q    <= {`GHR_WIDTH{1'b0}};
`ifdef ENABLE_BP_DEBUG
            bp_total_cnt    <= 0;
            bp_dir_hit_cnt  <= 0;
            bp_full_hit_cnt <= 0;
`endif
        end else begin
        jump_flag_q     <= jump_flag_reg_d;
        jump_addr_q     <= jump_addr_d;
        misaligned_fetch_q <= misaligned_fetch_d & ~flush_req_i;
`ifdef ENABLE_BP_DEBUG
            if (bp_event_valid) begin
                bp_total_cnt <= bp_total_cnt + 1;
                if (bp_dir_hit) begin
                    bp_dir_hit_cnt <= bp_dir_hit_cnt + 1;
                end
                if (bp_full_hit) begin
                    bp_full_hit_cnt <= bp_full_hit_cnt + 1;
                end

                $display("[BP][%0t] pc=0x%08x kind=%s pred_taken=%0d actual_taken=%0d", $time,
                         inst_addr_i, bp_kind_to_str(bjp_kind_i), is_pred_branch_i,
                         actual_taken);
                $display("      pred_target=0x%08x actual_target=0x%08x dir_hit=%0d full_hit=%0d",
                         pred_addr_i, actual_target, bp_dir_hit, bp_full_hit);
                $display("      totals=%0d/%0d/%0d hit_rate=%0.2f%% accuracy=%0.2f%%",
                         bp_total_cnt + 1,
                         bp_dir_hit_cnt + (bp_dir_hit ? 1 : 0),
                         bp_full_hit_cnt + (bp_full_hit ? 1 : 0),
                         bp_pct(bp_dir_hit_cnt + (bp_dir_hit ? 1 : 0), bp_total_cnt + 1),
                         bp_pct(bp_full_hit_cnt + (bp_full_hit ? 1 : 0), bp_total_cnt + 1));
            end
`endif
            update_valid_q  <= update_valid_d;
            update_pc_q     <= update_pc_d;
            update_target_q <= update_target_d;
            update_kind_q   <= bjp_kind_i;
            real_taken_q    <= real_taken_d;
            update_ghr_q    <= pred_ghr_i;
        end
    end

    assign update_valid_o = update_valid_q;
    assign update_pc_o = update_pc_q;
    assign update_target_o = update_target_q;
    assign update_kind_o = update_kind_q;
    assign real_taken_o = real_taken_q;
    assign update_ghr_o = update_ghr_q;

    assign jump_flag_o = jump_flag_q;
    assign jump_addr_o = jump_addr_q;
    assign misaligned_fetch_o = misaligned_fetch_q;

endmodule
