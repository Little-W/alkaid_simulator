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
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FITCM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

// 指令获取模块(顶层)
module ifu #(
    parameter bit ENABLE_SUPERSCALAR = 1'b1
) (

    input wire clk,
    input wire rst_n,

    // 来自控制模块
    input wire                        jump_flag_i,  // 跳转标志
    input wire [`INST_ADDR_WIDTH-1:0] jump_addr_i,  // 跳转地址
    input wire                        fast_redirect_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] fast_redirect_addr_i,
    input wire [`INST_ADDR_WIDTH-1:0] fast_redirect_next_addr_i,
    input wire [   `CU_BUS_WIDTH-1:0] stall_flag_i, // 流水线暂停标志
    input wire                        bp_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_target_i,
    input wire [`BP_KIND_WIDTH-1:0]   bp_update_kind_i,
    input wire                        bp_update_taken_i,
    input wire                        bp_update_redirect_i,
    input wire [`ALKAID_BPU_GHR_BITS-1:0] bp_update_history_i,
    input wire                        bp_update_static_taken_i,
    input wire                        bp_update_backward_i,
    input wire                        bp_learn_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_learn_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_learn_target_i,
    input wire [`BP_KIND_WIDTH-1:0]   bp_learn_kind_i,
    input wire                        bp_learn_taken_i,
    input wire [`ALKAID_BPU_GHR_BITS-1:0] bp_learn_history_i,
    input wire [`ALKAID_BPU_CTR_BITS-1:0] bp_learn_counter_i,
    input wire                        bp_learn_static_taken_i,
    input wire                        bp_learn_backward_i,
    input wire                        ras_restore_valid_i,
    input wire [`ALKAID_RAS_IDX_BITS-1:0] ras_restore_sp_i,
    input wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_restore_count_i,
    input wire                        jalr_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_i,

    // 输出到ID阶段的信息
    output wire [`INST_DATA_WIDTH-1:0] inst_o,             // 指令内容
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,        // 指令地址
    output wire                        inst_len_2_o,
	    output wire [`INST_DATA_WIDTH-1:0] inst1_o,
	    output wire [`INST_ADDR_WIDTH-1:0] inst1_addr_o,
	    output wire                        inst1_valid_o,
	    output wire                        inst1_is_pred_branch_o,
	    output wire                        inst1_is_pred_jalr_o,
	    output wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target_o,
	    output wire                        read_resp_error_o,  // AXI读响应错误信号
    output wire                        is_pred_branch_o,   // 添加预测分支指令标志输出
	    output wire                        is_pred_jalr_o,
		    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
		    output wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_o,
		    output wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_o,
		    output wire [`ALKAID_BPU_GHR_BITS-1:0] inst1_pred_history_o,
		    output wire [`ALKAID_BPU_CTR_BITS-1:0] inst1_pred_counter_o,
		    output wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_o,
	    output wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_o,
	    output wire [`ALKAID_RAS_IDX_BITS-1:0] inst1_ras_sp_o,
	    output wire [`ALKAID_RAS_COUNT_BITS-1:0] inst1_ras_count_o,
	    output wire                        inst_valid_o,       // 添加指令有效信号输出

    // AXI-Lite接口
    // AXI读地址通道
    output wire [`INST_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                 2:0] M_AXI_ARPROT,
    output wire                        M_AXI_ARVALID,
    input  wire                        M_AXI_ARREADY,
    // AXI读数据通道
    input  wire [`BUS_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                 1:0] M_AXI_RRESP,
    input  wire                        M_AXI_RVALID,
    output wire                        M_AXI_RREADY
);
    wire ifu_lane1_enable;

    generate
        if (ENABLE_SUPERSCALAR) begin : gen_dual_issue_mode
            assign ifu_lane1_enable = 1'b1;
        end else begin : gen_scalar_issue_mode
            assign ifu_lane1_enable = 1'b0;
        end
    endgenerate

    // 内部信号定义
    wire [`INST_ADDR_WIDTH-1:0] pc;  // 内部PC信号
    wire [`INST_DATA_WIDTH-1:0] inst_data;  // 从AXI读取的指令数据
    wire [`INST_ADDR_WIDTH-1:0] inst_addr;  // 从AXI读取的指令地址
    wire [`INST_DATA_WIDTH-1:0] inst1_data;
    wire [`INST_ADDR_WIDTH-1:0] inst1_addr;
    wire inst1_valid;
    wire inst_valid;  // 指令有效信号
    wire [`INST_DATA_WIDTH-1:0] pred_inst_data;
    wire [`INST_ADDR_WIDTH-1:0] pred_inst_addr;
    wire                        pred_inst_len_2;
    wire                        pred_inst_valid;
    wire [`INST_DATA_WIDTH-1:0] pred_inst1_data;
    wire [`INST_ADDR_WIDTH-1:0] pred_inst1_addr;
    wire                        pred_inst1_valid;
    wire                        c_stream_fetch_stall;

    // 分支预测相关信号
	    wire branch_taken;  // 分支预测结果：是否跳转
	    wire [`INST_ADDR_WIDTH-1:0] branch_addr;  // 预测的分支目标地址
	    wire lane0_branch_taken;
	    wire [`INST_ADDR_WIDTH-1:0] lane0_branch_addr;
	    wire lane1_branch_taken;
	    wire [`INST_ADDR_WIDTH-1:0] lane1_branch_addr;
	    wire is_pred_branch;  // 当前指令是否为预测分支指令
	    wire is_pred_branch_r;  // 预测分支信号寄存后
	    wire is_pred_jalr;
	    wire is_pred_jalr_r;
	    wire [`INST_ADDR_WIDTH-1:0] pred_target;
		    wire [`INST_ADDR_WIDTH-1:0] pred_target_r;
		    wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history;
		    wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_r;
		    wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter;
		    wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_r;
		    wire inst1_is_pred_branch;
	    wire inst1_is_pred_branch_r;
	    wire inst1_is_pred_jalr;
	    wire inst1_is_pred_jalr_r;
	    wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target;
		    wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target_r;
			    wire [`ALKAID_BPU_GHR_BITS-1:0] inst1_pred_history;
			    wire [`ALKAID_BPU_GHR_BITS-1:0] inst1_pred_history_r;
			    wire [`ALKAID_BPU_CTR_BITS-1:0] inst1_pred_counter;
			    wire [`ALKAID_BPU_CTR_BITS-1:0] inst1_pred_counter_r;
			    wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_r;
		    wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_r;
		    wire [`ALKAID_RAS_IDX_BITS-1:0] inst1_ras_sp_r;
		    wire [`ALKAID_RAS_COUNT_BITS-1:0] inst1_ras_count_r;
		    wire lane0_history_push_valid;
	    wire lane0_history_push_taken;
	    wire lane1_history_push_valid;
	    wire lane1_history_push_taken;
	    wire lane0_branch_taken_raw;
	    wire [`INST_ADDR_WIDTH-1:0] lane0_branch_addr_raw;
	    wire lane1_branch_taken_raw;
	    wire [`INST_ADDR_WIDTH-1:0] lane1_branch_addr_raw;
	    wire is_pred_branch_raw;
	    wire is_pred_jalr_raw;
	    wire [`INST_ADDR_WIDTH-1:0] pred_target_raw;
	    wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_raw;
	    wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_raw;
	    wire inst1_is_pred_branch_raw;
	    wire inst1_is_pred_jalr_raw;
	    wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target_raw;
	    wire [`ALKAID_BPU_GHR_BITS-1:0] inst1_pred_history_raw;
	    wire [`ALKAID_BPU_CTR_BITS-1:0] inst1_pred_counter_raw;
	    wire lane0_history_push_valid_raw;
	    wire lane0_history_push_taken_raw;
	    wire lane1_history_push_valid_raw;
	    wire lane1_history_push_taken_raw;
	    reg  [`ALKAID_BPU_GHR_BITS-1:0] fetch_history_q;

		    localparam int RAS_DEPTH = `ALKAID_RAS_DEPTH;
		    localparam int RAS_IDX_WIDTH = `ALKAID_RAS_IDX_BITS;
		    localparam int RAS_COUNT_WIDTH = `ALKAID_RAS_COUNT_BITS;
		    reg [`INST_ADDR_WIDTH-1:0] ras_stack_q [0:RAS_DEPTH-1];
		    reg [RAS_IDX_WIDTH-1:0] ras_sp_q;
		    reg [RAS_COUNT_WIDTH-1:0] ras_count_q;

	    function automatic logic is_link_reg;
	        input [`REG_ADDR_WIDTH-1:0] reg_idx;
	        begin
	            is_link_reg = (reg_idx == `REG_ADDR_WIDTH'd1) ||
	                          (reg_idx == `REG_ADDR_WIDTH'd5);
	        end
	    endfunction

	    function automatic logic inst_ras_push;
	        input [`INST_DATA_WIDTH-1:0] inst;
	        logic inst_is_jal_local;
	        logic inst_is_jalr_local;
	        begin
	            inst_is_jal_local = inst[6:0] == `INST_JAL;
	            inst_is_jalr_local = inst[6:0] == `INST_JALR;
	            inst_ras_push = (inst_is_jal_local || inst_is_jalr_local) &&
	                            is_link_reg(inst[11:7]);
	        end
	    endfunction

	    function automatic logic inst_ras_pop;
	        input [`INST_DATA_WIDTH-1:0] inst;
	        logic inst_is_jalr_local;
	        logic rd_link;
	        logic rs1_link;
	        begin
	            inst_is_jalr_local = inst[6:0] == `INST_JALR;
	            rd_link = is_link_reg(inst[11:7]);
	            rs1_link = is_link_reg(inst[19:15]);
	            inst_ras_pop =
	                inst_is_jalr_local && rs1_link &&
	                (!rd_link || (rd_link && (inst[11:7] != inst[19:15])));
	        end
	    endfunction

		    function automatic [`ALKAID_BPU_GHR_BITS-1:0] history_push;
		        input [`ALKAID_BPU_GHR_BITS-1:0] history;
		        input taken;
		        begin
		            history_push =
		                {history[`ALKAID_BPU_GHR_BITS-2:0], taken};
		        end
		    endfunction

		    function automatic [RAS_IDX_WIDTH-1:0] ras_next_sp;
		        input [RAS_IDX_WIDTH-1:0] sp;
		        input [RAS_COUNT_WIDTH-1:0] count;
		        input push;
		        input pop;
		        logic pop_allowed;
		        begin
		            pop_allowed = pop &&
		                          (count != {RAS_COUNT_WIDTH{1'b0}});
		            ras_next_sp = sp + RAS_IDX_WIDTH'(push) -
		                          RAS_IDX_WIDTH'(pop_allowed);
		        end
		    endfunction

		    function automatic [RAS_COUNT_WIDTH-1:0] ras_next_count;
		        input [RAS_COUNT_WIDTH-1:0] count;
		        input push;
		        input pop;
		        logic pop_allowed;
		        begin
		            pop_allowed = pop &&
		                          (count != {RAS_COUNT_WIDTH{1'b0}});
		            if (push && !pop_allowed) begin
		                ras_next_count =
		                    (count == RAS_COUNT_WIDTH'(RAS_DEPTH)) ?
		                    count : (count + RAS_COUNT_WIDTH'(1));
		            end else if (!push && pop_allowed) begin
		                ras_next_count = count - RAS_COUNT_WIDTH'(1);
		            end else begin
		                ras_next_count = count;
		            end
		        end
		    endfunction

		    wire ras_nonempty = ras_count_q != {RAS_COUNT_WIDTH{1'b0}};
		    wire [RAS_IDX_WIDTH-1:0] ras_top_idx =
		        ras_sp_q - RAS_IDX_WIDTH'(1);
	    wire [`INST_ADDR_WIDTH-1:0] ras_top_target = ras_stack_q[ras_top_idx];
	    wire lane0_pred_enable = pred_inst_valid && !stall_predict;
	    wire lane0_ras_push = inst_ras_push(pred_inst_data);
	    wire lane0_ras_pop = inst_ras_pop(pred_inst_data);
	    wire lane0_ras_return_pred =
	        lane0_pred_enable && lane0_ras_pop && ras_nonempty;

	    assign lane0_branch_taken =
	        lane0_ras_return_pred ? 1'b1 : lane0_branch_taken_raw;
	    assign lane0_branch_addr =
	        lane0_ras_return_pred ? ras_top_target : lane0_branch_addr_raw;
	    assign is_pred_branch = is_pred_branch_raw;
	    assign is_pred_jalr =
	        lane0_ras_return_pred ? 1'b1 : is_pred_jalr_raw;
		    assign pred_target =
		        lane0_ras_return_pred ? ras_top_target : pred_target_raw;
		    assign pred_history = pred_history_raw;
		    assign pred_counter = pred_counter_raw;
		    assign lane0_history_push_valid = lane0_history_push_valid_raw;
	    assign lane0_history_push_taken = lane0_history_push_taken_raw;

	    wire lane1_predict_valid =
	        ifu_lane1_enable && pred_inst1_valid &&
	        !lane0_branch_taken && !is_pred_jalr;
	    wire lane1_pred_enable = lane1_predict_valid && !stall_predict;
	    wire lane1_ras_push = inst_ras_push(pred_inst1_data);
	    wire lane1_ras_pop = inst_ras_pop(pred_inst1_data);
	    wire lane1_ras_return_pred =
	        lane1_pred_enable && lane1_ras_pop && ras_nonempty;
	    assign lane1_branch_taken =
	        lane1_ras_return_pred ? 1'b1 : lane1_branch_taken_raw;
	    assign lane1_branch_addr =
	        lane1_ras_return_pred ? ras_top_target : lane1_branch_addr_raw;
	    assign inst1_is_pred_branch = inst1_is_pred_branch_raw;
	    assign inst1_is_pred_jalr =
	        lane1_ras_return_pred ? 1'b1 : inst1_is_pred_jalr_raw;
		    assign inst1_pred_target =
		        lane1_ras_return_pred ? ras_top_target : inst1_pred_target_raw;
		    assign inst1_pred_history = inst1_pred_history_raw;
		    assign inst1_pred_counter = inst1_pred_counter_raw;
		    assign lane1_history_push_valid = lane1_history_push_valid_raw;
	    assign lane1_history_push_taken = lane1_history_push_taken_raw;

	    wire [`INST_ADDR_WIDTH-1:0] lane0_ras_ret_addr =
	        pred_inst_addr + (pred_inst_len_2 ? `INST_ADDR_WIDTH'd2 :
	                                           `INST_ADDR_WIDTH'd4);
	    wire [`INST_ADDR_WIDTH-1:0] lane1_ras_ret_addr =
	        pred_inst1_addr + `INST_ADDR_WIDTH'd4;
		    wire lane0_ras_update_valid =
		        pipe_inst_valid && !stall_predict && (lane0_ras_push || lane0_ras_pop);
		    wire lane1_ras_update_valid =
		        ifu_lane1_enable && pipe_inst1_valid && !stall_predict &&
		        !lane0_ras_update_valid &&
		        (lane1_ras_push || lane1_ras_pop);
		    wire lane0_ras_pop_allowed = lane0_ras_pop && ras_nonempty;
		    wire [RAS_IDX_WIDTH-1:0] lane0_ras_write_idx =
		        lane0_ras_pop_allowed ?
		        (ras_sp_q - RAS_IDX_WIDTH'(1)) : ras_sp_q;
		    wire [RAS_IDX_WIDTH-1:0] lane0_ras_sp_after =
		        lane0_ras_update_valid ?
		        ras_next_sp(ras_sp_q, ras_count_q, lane0_ras_push,
		                    lane0_ras_pop) :
		        ras_sp_q;
		    wire [RAS_COUNT_WIDTH-1:0] lane0_ras_count_after =
		        lane0_ras_update_valid ?
		        ras_next_count(ras_count_q, lane0_ras_push, lane0_ras_pop) :
		        ras_count_q;
		    wire lane1_ras_pop_allowed =
		        lane1_ras_pop &&
		        (lane0_ras_count_after != {RAS_COUNT_WIDTH{1'b0}});
		    wire [RAS_IDX_WIDTH-1:0] lane1_ras_write_idx =
		        lane1_ras_pop_allowed ?
		        (lane0_ras_sp_after - RAS_IDX_WIDTH'(1)) :
		        lane0_ras_sp_after;
		    wire [RAS_IDX_WIDTH-1:0] lane1_ras_sp_after =
		        lane1_ras_update_valid ?
		        ras_next_sp(lane0_ras_sp_after, lane0_ras_count_after,
		                    lane1_ras_push, lane1_ras_pop) :
		        lane0_ras_sp_after;
		    wire [RAS_COUNT_WIDTH-1:0] lane1_ras_count_after =
		        lane1_ras_update_valid ?
		        ras_next_count(lane0_ras_count_after, lane1_ras_push,
		                       lane1_ras_pop) :
		        lane0_ras_count_after;

		    always_ff @(posedge clk) begin
		        if (rst_n && !ras_restore_valid_i) begin
		            if (lane0_ras_update_valid && lane0_ras_push) begin
		                ras_stack_q[lane0_ras_write_idx] <= lane0_ras_ret_addr;
		            end else if (lane1_ras_update_valid && lane1_ras_push) begin
		                ras_stack_q[lane1_ras_write_idx] <= lane1_ras_ret_addr;
		            end
		        end
		    end

		    always_ff @(posedge clk or negedge rst_n) begin
		        if (!rst_n) begin
		            ras_sp_q <= {RAS_IDX_WIDTH{1'b0}};
		            ras_count_q <= {RAS_COUNT_WIDTH{1'b0}};
		        end else if (ras_restore_valid_i) begin
		            ras_sp_q <= ras_restore_sp_i;
		            ras_count_q <= ras_restore_count_i;
		        end else begin
		            if (lane0_ras_update_valid) begin
		                ras_sp_q <= lane0_ras_sp_after;
		                ras_count_q <= lane0_ras_count_after;
		            end else if (lane1_ras_update_valid) begin
		                ras_sp_q <= lane1_ras_sp_after;
		                ras_count_q <= lane1_ras_count_after;
		            end
		        end
		    end

	    assign branch_taken = lane0_branch_taken | lane1_branch_taken;
	    assign branch_addr = lane0_branch_taken ? lane0_branch_addr : lane1_branch_addr;

	    // 合并跳转信号和地址
	    wire jump_flag = jump_flag_i | branch_taken;  // 跳转标志
	    wire [`INST_ADDR_WIDTH-1:0] jump_addr = jump_flag_i ? jump_addr_i : branch_addr;  // 跳转地址
	    wire [`ALKAID_BPU_GHR_BITS-1:0] fetch_history_after_lane0 =
	        lane0_history_push_valid ?
	        history_push(fetch_history_q, lane0_history_push_taken) :
	        fetch_history_q;
	    wire [`ALKAID_BPU_GHR_BITS-1:0] fetch_history_after_predict =
	        lane1_history_push_valid ?
	        history_push(fetch_history_after_lane0,
	                     lane1_history_push_taken) :
	        fetch_history_after_lane0;
	    wire [`ALKAID_BPU_GHR_BITS-1:0] fetch_history_after_update =
	        history_push(bp_update_history_i, bp_update_taken_i);

	    always_ff @(posedge clk or negedge rst_n) begin
	        if (!rst_n) begin
	            fetch_history_q <= {`ALKAID_BPU_GHR_BITS{1'b0}};
	        end else if (bp_update_valid_i &&
	                     (bp_update_kind_i == `BPKIND_BRANCH) &&
	                     bp_update_redirect_i) begin
	            fetch_history_q <= fetch_history_after_update;
	        end else if (lane0_history_push_valid ||
	                     lane1_history_push_valid) begin
	            fetch_history_q <= fetch_history_after_predict;
	        end
	    end

    wire pc_misaligned;  // PC非对齐信号

    wire axi_pc_stall;
    wire stall_if = stall_flag_i[`CU_STALL_IF];  // IF阶段暂停信号
    wire flush_flag = stall_flag_i[`CU_FLUSH];  // 冲刷信号
    wire stall_fetch = stall_if | pc_misaligned | c_stream_fetch_stall;
    wire stall_predict = stall_if | pc_misaligned;
    wire stall_pc = stall_fetch || axi_pc_stall;  // PC暂停信号
    wire fast_redirect_fire;
    reg redirect_pending;
    reg [`INST_ADDR_WIDTH-1:0] redirect_target_q;
    wire redirect_target_match =
        pred_inst_valid && (pred_inst_addr == redirect_target_q);
    wire redirect_squash = redirect_pending && !redirect_target_match;
    wire pipe_inst_valid = pred_inst_valid && !redirect_squash;
    wire pipe_inst1_valid = pred_inst1_valid && !redirect_squash;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            redirect_pending <= 1'b0;
            redirect_target_q <= {`INST_ADDR_WIDTH{1'b0}};
        end else if (jump_flag_i) begin
            redirect_pending <= 1'b1;
            redirect_target_q <= jump_addr_i;
        end else if (!stall_if && redirect_target_match) begin
            redirect_pending <= 1'b0;
        end
    end
	    // 实例化静态分支预测单元
	    sbpu u_sbpu (
        .clk             (clk),
        .rst_n           (rst_n),
        .inst_i          (pred_inst_data),      // 指令内容
        .inst_valid_i    (pred_inst_valid),     // 指令有效信号
        .inst_len_2_i    (pred_inst_len_2),
        .pc_i            (pred_inst_addr),      // 指令地址
        .history_i       (fetch_history_q),
        .any_stall_i     (stall_predict),  // 流水线暂停信号
        .bp_update_valid_i(bp_learn_valid_i),
        .bp_update_pc_i   (bp_learn_pc_i),
        .bp_update_target_i(bp_learn_target_i),
        .bp_update_history_i(bp_learn_history_i),
        .bp_update_counter_i(bp_learn_counter_i),
        .bp_update_kind_i (bp_learn_kind_i),
        .bp_update_taken_i(bp_learn_taken_i),
        .bp_update_static_taken_i(bp_learn_static_taken_i),
        .bp_update_backward_i(bp_learn_backward_i),
        .jalr_update_valid_i(jalr_update_valid_i),
        .jalr_update_pc_i   (jalr_update_pc_i),
        .jalr_update_target_i(jalr_update_target_i),
	        .branch_taken_o  (lane0_branch_taken_raw),   // 预测是否为分支
	        .branch_addr_o   (lane0_branch_addr_raw),    // 预测的分支地址
	        .is_pred_branch_o(is_pred_branch_raw), // 当前指令是否为预测分支
	        .is_pred_jalr_o  (is_pred_jalr_raw),
		        .pred_target_o   (pred_target_raw),
		        .pred_history_o  (pred_history_raw),
		        .pred_counter_o  (pred_counter_raw),
		        .history_push_valid_o(lane0_history_push_valid_raw),
	        .history_push_taken_o(lane0_history_push_taken_raw)
	    );

	    generate
	        if (ENABLE_SUPERSCALAR) begin : gen_lane1_sbpu
	            sbpu u_sbpu_lane1 (
	                .clk             (clk),
	                .rst_n           (rst_n),
	                .inst_i          (pred_inst1_data),
	                .inst_valid_i    (lane1_predict_valid),
	                .inst_len_2_i    (1'b0),
	                .pc_i            (pred_inst1_addr),
	                .history_i       (fetch_history_after_lane0),
	                .any_stall_i     (stall_predict),
	                .bp_update_valid_i(bp_learn_valid_i),
	                .bp_update_pc_i   (bp_learn_pc_i),
		        .bp_update_target_i(bp_learn_target_i),
		        .bp_update_history_i(bp_learn_history_i),
		        .bp_update_counter_i(bp_learn_counter_i),
		        .bp_update_kind_i (bp_learn_kind_i),
	                .bp_update_taken_i(bp_learn_taken_i),
	                .bp_update_static_taken_i(bp_learn_static_taken_i),
	                .bp_update_backward_i(bp_learn_backward_i),
	                .jalr_update_valid_i(jalr_update_valid_i),
	                .jalr_update_pc_i   (jalr_update_pc_i),
	                .jalr_update_target_i(jalr_update_target_i),
	                .branch_taken_o  (lane1_branch_taken_raw),
	                .branch_addr_o   (lane1_branch_addr_raw),
	                .is_pred_branch_o(inst1_is_pred_branch_raw),
	                .is_pred_jalr_o  (inst1_is_pred_jalr_raw),
		        .pred_target_o   (inst1_pred_target_raw),
		        .pred_history_o  (inst1_pred_history_raw),
		        .pred_counter_o  (inst1_pred_counter_raw),
		        .history_push_valid_o(lane1_history_push_valid_raw),
	                .history_push_taken_o(lane1_history_push_taken_raw)
	            );
	        end else begin : gen_no_lane1_sbpu
	            assign lane1_branch_taken_raw = 1'b0;
	            assign lane1_branch_addr_raw = {`INST_ADDR_WIDTH{1'b0}};
	            assign inst1_is_pred_branch_raw = 1'b0;
	            assign inst1_is_pred_jalr_raw = 1'b0;
	            assign inst1_pred_target_raw = {`INST_ADDR_WIDTH{1'b0}};
	            assign inst1_pred_history_raw = {`ALKAID_BPU_GHR_BITS{1'b0}};
	            assign inst1_pred_counter_raw = {`ALKAID_BPU_CTR_BITS{1'b0}};
	            assign lane1_history_push_valid_raw = 1'b0;
	            assign lane1_history_push_taken_raw = 1'b0;
	        end
	    endgenerate

    // 实例化IFetch模块，现不再包含ifu_pipe功能
    ifu_ifetch u_ifu_ifetch (
        .clk            (clk),
        .rst_n          (rst_n),
        .jump_flag_i    (jump_flag),      // 使用合并后的跳转标志
        .jump_addr_i    (jump_addr),      // 使用合并后的跳转地址
        .fast_redirect_fire_i(fast_redirect_fire),
        .fast_redirect_next_addr_i(fast_redirect_next_addr_i),
        .stall_pc_i     (stall_pc),
        .axi_arready_i  (M_AXI_ARREADY),  // 连接AXI读地址通道准备好信号
        .pc_o           (pc),             // PC输出
        .pc_misaligned_o(pc_misaligned)   // 连接PC非对齐信号
    );

    // 实例化ifu_pipe模块
    ifu_pipe #(
        .ENABLE_SUPERSCALAR(ENABLE_SUPERSCALAR)
    ) u_ifu_pipe (
        .clk             (clk),
        .rst_n           (rst_n),
        .inst_i          (pred_inst_data),    // 使用解压后的指令流
        .inst_addr_i     (pred_inst_addr),
        .inst_len_2_i    (pred_inst_len_2),
        .inst1_i         (pred_inst1_data),
        .inst1_addr_i    (pred_inst1_addr),
	        .inst1_valid_i   (pipe_inst1_valid && ifu_lane1_enable && !lane0_branch_taken && !is_pred_jalr),
	        .is_pred_branch_i(is_pred_branch),    // 连接预测分支信号
	        .is_pred_jalr_i  (is_pred_jalr),
			        .pred_target_i   (pred_target),
			        .pred_history_i  (pred_history),
			        .pred_counter_i  (pred_counter),
			        .ras_sp_i        (lane0_ras_sp_after),
		        .ras_count_i     (lane0_ras_count_after),
		        .inst1_is_pred_branch_i(inst1_is_pred_branch),
		        .inst1_is_pred_jalr_i  (inst1_is_pred_jalr),
			        .inst1_pred_target_i   (inst1_pred_target),
			        .inst1_pred_history_i  (inst1_pred_history),
			        .inst1_pred_counter_i  (inst1_pred_counter),
			        .inst1_ras_sp_i         (lane1_ras_sp_after),
		        .inst1_ras_count_i      (lane1_ras_count_after),
	        .flush_flag_i    (flush_flag),
        .inst_valid_i    (pipe_inst_valid),    // stream输出的有效信号
        .stall_i         (stall_if),          // 连接IF阶段暂停信号
        .inst_o          (inst_o),            // 指令输出
        .inst_addr_o     (inst_addr_o),       // 指令地址输出
        .inst_len_2_o    (inst_len_2_o),
        .inst1_o         (inst1_o),
        .inst1_addr_o    (inst1_addr_o),
	        .inst1_valid_o   (inst1_valid_o),
	        .is_pred_branch_o(is_pred_branch_r),  // 连接预测分支信号输出
	        .is_pred_jalr_o  (is_pred_jalr_r),
			        .pred_target_o   (pred_target_r),
			        .pred_history_o  (pred_history_r),
			        .pred_counter_o  (pred_counter_r),
			        .ras_sp_o        (ras_sp_r),
		        .ras_count_o     (ras_count_r),
		        .inst1_is_pred_branch_o(inst1_is_pred_branch_r),
		        .inst1_is_pred_jalr_o  (inst1_is_pred_jalr_r),
			        .inst1_pred_target_o   (inst1_pred_target_r),
			        .inst1_pred_history_o  (inst1_pred_history_r),
			        .inst1_pred_counter_o  (inst1_pred_counter_r),
			        .inst1_ras_sp_o         (inst1_ras_sp_r),
		        .inst1_ras_count_o      (inst1_ras_count_r),
		        .inst_valid_o    (inst_valid_o)       // 连接指令有效信号输出
    );

    generate
        if (`HAS_C) begin : gen_c_stream
            ifu_c_stream u_ifu_c_stream (
                .clk            (clk),
                .rst_n          (rst_n),
                .flush_i        (jump_flag | flush_flag),
                .stall_i        (stall_if),
                .fetch_inst_i   (inst_data),
                .fetch_addr_i   (inst_addr),
                .fetch_valid_i  (inst_valid),
                .fetch_stall_o  (c_stream_fetch_stall),
                .inst_o         (pred_inst_data),
                .inst_addr_o    (pred_inst_addr),
                .inst_len_2_o   (pred_inst_len_2),
                .inst_valid_o   (pred_inst_valid)
            );
            assign pred_inst1_data = {`INST_DATA_WIDTH{1'b0}};
            assign pred_inst1_addr = {`INST_ADDR_WIDTH{1'b0}};
            assign pred_inst1_valid = 1'b0;
        end else begin : gen_no_c_stream
            assign pred_inst_data = inst_data;
            assign pred_inst_addr = inst_addr;
            assign pred_inst_len_2 = 1'b0;
            assign pred_inst_valid = inst_valid;
            assign pred_inst1_data = inst1_data;
            assign pred_inst1_addr = inst1_addr;
            assign pred_inst1_valid = inst1_valid;
            assign c_stream_fetch_stall = 1'b0;
        end
    endgenerate

    // 将内部信号连接到输出端口
	    assign is_pred_branch_o = is_pred_branch_r;
	    assign is_pred_jalr_o = is_pred_jalr_r;
		    assign pred_target_o = pred_target_r;
		    assign pred_history_o = pred_history_r;
		    assign pred_counter_o = pred_counter_r;
		    assign inst1_is_pred_branch_o = inst1_is_pred_branch_r;
	    assign inst1_is_pred_jalr_o = inst1_is_pred_jalr_r;
			    assign inst1_pred_target_o = inst1_pred_target_r;
			    assign inst1_pred_history_o = inst1_pred_history_r;
			    assign inst1_pred_counter_o = inst1_pred_counter_r;
			    assign ras_sp_o = ras_sp_r;
		    assign ras_count_o = ras_count_r;
		    assign inst1_ras_sp_o = inst1_ras_sp_r;
		    assign inst1_ras_count_o = inst1_ras_count_r;

	    // 实例化AXI主机模块
    ifu_axi_master #(
        .ID_WIDTH(`BUS_ID_WIDTH),
        .C_M_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_M_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
        .ENABLE_BPU_ENHANCED(1'b0),
        .BPU_GHR_BITS(`ALKAID_BPU_GHR_BITS)
    ) u_ifu_axi_master (
        .clk              (clk),
        .rst_n            (rst_n),
        .stall_axi_i      (stall_fetch),
        .jump_flag_i      (jump_flag),          // 连接跳转标志信号
        .fast_redirect_valid_i(fast_redirect_valid_i),
        .fast_redirect_addr_i (fast_redirect_addr_i),
        .pc_i             (pc),
        .pred_taken_i     (lane0_branch_taken),
        .is_pred_branch_i (is_pred_branch),
        .is_pred_jalr_i   (is_pred_jalr),
        .pred_target_i    (pred_target),
        .pred_ghr_i       (pred_history),
        .read_resp_error_o(read_resp_error_o),
        .inst_data_o      (inst_data),          // 连接指令数据输出
        .inst_addr_o      (inst_addr),          // 连接指令地址输出
        .pred_taken_o     (),
        .is_pred_branch_o (),
        .is_pred_jalr_o   (),
        .pred_target_o    (),
        .pred_ghr_o       (),
        .inst_valid_o     (inst_valid),         // 连接指令有效信号输出
        .inst1_data_o     (inst1_data),
        .inst1_addr_o     (inst1_addr),
        .inst1_valid_o    (inst1_valid),
        .pc_stall_o       (axi_pc_stall),       // 连接PC暂停信号输出
        .fast_redirect_fire_o(fast_redirect_fire),

        // AXI-Lite读地址通道
        .M_AXI_ARADDR (M_AXI_ARADDR),
        .M_AXI_ARPROT (M_AXI_ARPROT),
        .M_AXI_ARVALID(M_AXI_ARVALID),
        .M_AXI_ARREADY(M_AXI_ARREADY),

        // AXI-Lite读数据通道
        .M_AXI_RDATA (M_AXI_RDATA),
        .M_AXI_RRESP (M_AXI_RRESP),
        .M_AXI_RVALID(M_AXI_RVALID),
        .M_AXI_RREADY(M_AXI_RREADY)
    );

endmodule
