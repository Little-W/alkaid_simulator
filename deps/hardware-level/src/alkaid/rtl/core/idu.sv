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

// 指令解码单元顶层模块
// 整合id和id_ex模块
module idu #(
    parameter bit ENABLE_SUPERSCALAR = 1'b1
) (
    input wire clk,
    input wire rst_n,

    // from if_id
    input wire [`INST_DATA_WIDTH-1:0] inst_i,            // 指令内容
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,       // 指令地址
    input wire                        inst_len_2_i,
    input wire [`INST_DATA_WIDTH-1:0] inst1_i,
    input wire [`INST_ADDR_WIDTH-1:0] inst1_addr_i,
    input wire                        inst1_valid_i,
	    input wire                        is_pred_branch_i,  // 添加预测分支指令标志输入
	    input wire                        is_pred_jalr_i,
			    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
			    input wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_i,
			    input wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_i,
			    input wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_i,
		    input wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_i,
		    input wire                        inst1_is_pred_branch_i,
		    input wire                        inst1_is_pred_jalr_i,
			    input wire [`INST_ADDR_WIDTH-1:0] inst1_pred_target_i,
			    input wire [`ALKAID_BPU_GHR_BITS-1:0] inst1_pred_history_i,
			    input wire [`ALKAID_BPU_CTR_BITS-1:0] inst1_pred_counter_i,
			    input wire [`ALKAID_RAS_IDX_BITS-1:0] inst1_ras_sp_i,
		    input wire [`ALKAID_RAS_COUNT_BITS-1:0] inst1_ras_count_i,
		    input wire                        inst_valid_i,      // 指令有效输入
    input wire                        lane1_accept_i,

    // from ctrl
    input wire [`CU_BUS_WIDTH-1:0] stall_flag_i,  // 流水线暂停标志

    // to ex
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,  // 指令地址
    output wire inst_len_2_o,
    output wire reg_we_o,  // 写通用寄存器标志
    output wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o,  // 写通用寄存器地址
    output wire [`REG_ADDR_WIDTH-1:0] reg1_raddr_o,  // 读通用寄存器1地址(传给EX)
    output wire [`REG_ADDR_WIDTH-1:0] reg2_raddr_o,  // 读通用寄存器2地址(传给EX)
    output wire csr_we_o,  // 写CSR寄存器标志
    output wire [`REG_DATA_WIDTH-1:0] dec_imm_o,  // 立即数
    output wire [`DECINFO_WIDTH-1:0] dec_info_bus_o,  // 译码信息总线
    output wire is_pred_branch_o,  // 添加预测分支指令标志输出
    output wire is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_o,
    output wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_o,
    output wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_o,
    output wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_o,
    output wire inst_valid_o,  // 指令有效输出
    output wire illegal_inst_o,  // 非法指令输出
    output wire [`INST_DATA_WIDTH-1:0] inst_o,  // 指令内容输出
    output wire rs1_re_o,  // rs1寄存器是否需要访问
    output wire rs2_re_o,  // rs2寄存器是否需要
    output wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_o,  // ex单元类型输出
    output wire [`INST_ADDR_WIDTH-1:0] lane1_inst_addr_o,
    output wire lane1_inst_len_2_o,
    output wire lane1_reg_we_o,
    output wire [`REG_ADDR_WIDTH-1:0] lane1_reg_waddr_o,
    output wire [`REG_ADDR_WIDTH-1:0] lane1_reg1_raddr_o,
    output wire [`REG_ADDR_WIDTH-1:0] lane1_reg2_raddr_o,
    output wire lane1_csr_we_o,
    output wire [`REG_DATA_WIDTH-1:0] lane1_dec_imm_o,
    output wire [`DECINFO_WIDTH-1:0] lane1_dec_info_bus_o,
    output wire lane1_is_pred_branch_o,
    output wire lane1_is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] lane1_pred_target_o,
    output wire [`ALKAID_BPU_GHR_BITS-1:0] lane1_pred_history_o,
    output wire [`ALKAID_BPU_CTR_BITS-1:0] lane1_pred_counter_o,
    output wire [`ALKAID_RAS_IDX_BITS-1:0] lane1_ras_sp_o,
    output wire [`ALKAID_RAS_COUNT_BITS-1:0] lane1_ras_count_o,
    output wire lane1_inst_valid_o,
    output wire lane1_illegal_inst_o,
    output wire [`INST_DATA_WIDTH-1:0] lane1_inst_o,
    output wire lane1_rs1_re_o,
    output wire lane1_rs2_re_o,
    output wire [`EX_INFO_BUS_WIDTH-1:0] lane1_ex_info_bus_o,
    output wire irs_stall_flag_o  // 指令保留栈FIFO暂停信号输出
);

    wire idu_lane1_enable;

    generate
        if (ENABLE_SUPERSCALAR) begin : gen_dual_issue_mode
            assign idu_lane1_enable = 1'b1;
        end else begin : gen_scalar_issue_mode
            assign idu_lane1_enable = 1'b0;
        end
    endgenerate

    // 内部连线，连接id和id_pipe
    wire [  `INST_ADDR_WIDTH-1:0] id_inst_addr;
    wire                          id_reg_we;
    wire [   `REG_ADDR_WIDTH-1:0] id_reg_waddr;
    wire [   `REG_ADDR_WIDTH-1:0] id_reg1_raddr;
    wire [   `REG_ADDR_WIDTH-1:0] id_reg2_raddr;
    wire                          id_csr_we;
    wire [ `REG_DATA_WIDTH-1:0] id_dec_imm;
    wire [    `DECINFO_WIDTH-1:0] id_dec_info_bus;
    wire                          id_illegal_inst;  // 非法指令信号
    // rs1_re/rs2_re信号连线
    wire                          id_rs1_re;
    wire                          id_rs2_re;
    wire                          id_pipe_rs1_re;
    wire                          id_pipe_rs2_re;
    wire [`EX_INFO_BUS_WIDTH-1:0] id_ex_info_bus;  // 
    wire [  `INST_ADDR_WIDTH-1:0] lane1_id_inst_addr;
    wire                          lane1_id_reg_we;
    wire [   `REG_ADDR_WIDTH-1:0] lane1_id_reg_waddr;
    wire [   `REG_ADDR_WIDTH-1:0] lane1_id_reg1_raddr;
    wire [   `REG_ADDR_WIDTH-1:0] lane1_id_reg2_raddr;
    wire                          lane1_id_csr_we;
    wire [ `REG_DATA_WIDTH-1:0] lane1_id_dec_imm;
    wire [    `DECINFO_WIDTH-1:0] lane1_id_dec_info_bus;
    wire                          lane1_id_illegal_inst;
    wire                          lane1_id_rs1_re;
    wire                          lane1_id_rs2_re;
    wire                          lane1_id_pipe_rs1_re;
    wire                          lane1_id_pipe_rs2_re;
    wire                          lane1_inst_valid_pipe;
    wire [`EX_INFO_BUS_WIDTH-1:0] lane1_id_ex_info_bus;

    // FIFO输出信号定义
    wire [  `INST_DATA_WIDTH-1:0] fifo_inst;
    wire [  `INST_ADDR_WIDTH-1:0] fifo_inst_addr;
    wire                          fifo_inst_len_2;
    wire                          fifo_is_pred_branch;
    wire                          fifo_is_pred_jalr;
		    wire [  `INST_ADDR_WIDTH-1:0] fifo_pred_target;
		    wire [`ALKAID_BPU_GHR_BITS-1:0] fifo_pred_history;
		    wire [`ALKAID_BPU_CTR_BITS-1:0] fifo_pred_counter;
		    wire [`ALKAID_RAS_IDX_BITS-1:0] fifo_ras_sp;
	    wire [`ALKAID_RAS_COUNT_BITS-1:0] fifo_ras_count;
	    wire                          fifo_inst_valid;
    wire                          fifo_full;

    wire                          stall_idu_req;

    // FIFO控制信号（可根据实际需求调整）
    wire                          push_req;
    wire                          fifo_stall;
    wire                          fifo_flush;
    reg                           pending_valid;
    reg                           pending_replay_bubble;
    reg                           pending_needs_bubble;
	    reg [`INST_DATA_WIDTH-1:0]    pending_inst;
		    reg [`INST_ADDR_WIDTH-1:0]    pending_inst_addr;
		    reg [`ALKAID_BPU_GHR_BITS-1:0] pending_pred_history;
		    reg [`ALKAID_BPU_CTR_BITS-1:0] pending_pred_counter;
		    reg [`ALKAID_RAS_IDX_BITS-1:0] pending_ras_sp;
	    reg [`ALKAID_RAS_COUNT_BITS-1:0] pending_ras_count;
	    reg                           lane0_from_pending_pipe;
    reg                           lane0_from_lane1_replay_pipe;

    wire                          pending_replay_active =
        pending_valid && !lane1_accept_i && !stall_idu_req;
    wire                          pending_can_capture = !pending_valid;
    wire [`DECINFO_GRP_WIDTH-1:0] lane1_capture_grp =
        lane1_dec_info_bus_o[`DECINFO_GRP_BUS];
    wire                          lane1_pipe_valid_for_capture =
        lane1_inst_valid_pipe && !lane0_from_pending_pipe &&
        !lane0_from_lane1_replay_pipe;
    wire                          bundle_lane1_capture =
        inst_valid_o && lane1_pipe_valid_for_capture && pending_can_capture &&
        !lane1_accept_i && !pending_replay_bubble && !stall_idu_req && !fifo_flush;
    wire                          pending_issue = pending_replay_active;
    wire                          pending_push_to_fifo = 1'b0;
    wire                          lane1_direct_replay = bundle_lane1_capture;
    wire                          lane1_decode_valid =
        idu_lane1_enable && inst_valid_i && inst1_valid_i &&
        pending_can_capture && !pending_replay_active &&
        !pending_replay_bubble && !stall_idu_req && !fifo_flush;
    wire                          lane1_capture_needs_bubble =
        (lane1_capture_grp == `DECINFO_GRP_BJP) ||
        (lane1_capture_grp == `DECINFO_GRP_SYS) ||
        lane1_illegal_inst_o;

    wire [`INST_DATA_WIDTH-1:0]   stream_inst =
        pending_replay_active ? pending_inst : inst_i;
    wire [`INST_ADDR_WIDTH-1:0]   stream_inst_addr =
        pending_replay_active ? pending_inst_addr : inst_addr_i;
    wire                          stream_inst_len_2 =
        pending_replay_active ? 1'b0 : inst_len_2_i;
    wire                          stream_is_pred_branch =
        pending_replay_active ? 1'b0 : is_pred_branch_i;
    wire                          stream_is_pred_jalr =
        pending_replay_active ? 1'b0 : is_pred_jalr_i;
    wire [`INST_ADDR_WIDTH-1:0]   stream_pred_target =
        pending_replay_active ? {`INST_ADDR_WIDTH{1'b0}} : pred_target_i;
		    wire [`ALKAID_BPU_GHR_BITS-1:0] stream_pred_history =
		        pending_replay_active ? pending_pred_history : pred_history_i;
		    wire [`ALKAID_BPU_CTR_BITS-1:0] stream_pred_counter =
		        pending_replay_active ? pending_pred_counter : pred_counter_i;
		    wire [`ALKAID_RAS_IDX_BITS-1:0] stream_ras_sp =
	        pending_replay_active ? pending_ras_sp : ras_sp_i;
	    wire [`ALKAID_RAS_COUNT_BITS-1:0] stream_ras_count =
	        pending_replay_active ? pending_ras_count : ras_count_i;
	    wire                          stream_inst_valid =
        pending_replay_bubble ? 1'b0 :
        (pending_valid && lane1_accept_i) ? 1'b0 :
        pending_valid ? pending_replay_active : inst_valid_i;

    assign irs_stall_flag_o = fifo_full || pending_valid || pending_replay_bubble ||
                              stall_idu_req || lane1_direct_replay;
    assign stall_idu_req = stall_flag_i[`CU_STALL_ID];
    assign push_req = 1'b0;
    assign fifo_stall = stall_idu_req;  // 当ID阶段需要暂停时，FIFO也需要暂停
    assign fifo_flush = stall_flag_i[`CU_FLUSH];  // 当需要flush时，FIFO也需要flush

    // 实例化inst_reserve_stack FIFO
    inst_reserve_stack #(
        .FIFO_DEPTH(3)
    ) u_inst_reserve_stack (
        .clk             (clk),
        .rst_n           (rst_n),
        .push_req_i      (push_req),
        .fifo_stall_i    (fifo_stall),
        .fifo_flush_i    (fifo_flush),
        .fifo_full_o     (fifo_full),
        .inst_i          (stream_inst),
        .inst_addr_i     (stream_inst_addr),
        .inst_len_2_i    (stream_inst_len_2),
        .is_pred_branch_i(stream_is_pred_branch),
        .is_pred_jalr_i  (stream_is_pred_jalr),
		        .pred_target_i   (stream_pred_target),
		        .pred_history_i  (stream_pred_history),
		        .pred_counter_i  (stream_pred_counter),
		        .ras_sp_i        (stream_ras_sp),
	        .ras_count_i     (stream_ras_count),
	        .inst_valid_i    (stream_inst_valid),
        .inst_o          (fifo_inst),
        .inst_addr_o     (fifo_inst_addr),
        .inst_len_2_o    (fifo_inst_len_2),
        .is_pred_branch_o(fifo_is_pred_branch),
        .is_pred_jalr_o  (fifo_is_pred_jalr),
		        .pred_target_o   (fifo_pred_target),
		        .pred_history_o  (fifo_pred_history),
		        .pred_counter_o  (fifo_pred_counter),
		        .ras_sp_o        (fifo_ras_sp),
	        .ras_count_o     (fifo_ras_count),
	        .inst_valid_o    (fifo_inst_valid)
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pending_valid <= 1'b0;
            pending_replay_bubble <= 1'b0;
            pending_needs_bubble <= 1'b0;
        end else if (fifo_flush) begin
            pending_valid <= 1'b0;
            pending_replay_bubble <= 1'b0;
            pending_needs_bubble <= 1'b0;
        end else if (lane1_accept_i || pending_issue || pending_push_to_fifo) begin
            pending_valid <= 1'b0;
            pending_replay_bubble <= pending_issue && pending_needs_bubble;
            if (pending_issue || pending_push_to_fifo) begin
                pending_needs_bubble <= 1'b0;
            end
            if (bundle_lane1_capture && !lane1_direct_replay) begin
                pending_valid <= 1'b1;
                pending_replay_bubble <= 1'b0;
                pending_needs_bubble <= lane1_capture_needs_bubble;
            end
        end else if (bundle_lane1_capture && !lane1_direct_replay) begin
            pending_valid <= 1'b1;
            pending_replay_bubble <= 1'b0;
            pending_needs_bubble <= lane1_capture_needs_bubble;
        end else begin
            pending_replay_bubble <= 1'b0;
        end
    end

    always_ff @(posedge clk) begin
	        if (bundle_lane1_capture && !lane1_direct_replay) begin
		            pending_inst      <= lane1_inst_o;
		            pending_inst_addr <= lane1_inst_addr_o;
		            pending_pred_history <= lane1_pred_history_o;
		            pending_pred_counter <= lane1_pred_counter_o;
		            pending_ras_sp <= lane1_ras_sp_o;
	            pending_ras_count <= lane1_ras_count_o;
	        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lane0_from_pending_pipe <= 1'b0;
        end else if (fifo_flush) begin
            lane0_from_pending_pipe <= 1'b0;
        end else if (!stall_idu_req) begin
            lane0_from_pending_pipe <= stream_inst_valid && pending_replay_active;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lane0_from_lane1_replay_pipe <= 1'b0;
        end else if (fifo_flush) begin
            lane0_from_lane1_replay_pipe <= 1'b0;
        end else if (!stall_idu_req) begin
            lane0_from_lane1_replay_pipe <= lane1_direct_replay;
        end
    end

    // 实例化id模块，输入改为FIFO输出
    idu_decode u_idu_decode (
        .rst_n(rst_n),

        // from if_id (改为fifo输出)
        .inst_i      (fifo_inst),
        .inst_addr_i (fifo_inst_addr),
        .inst_valid_i(fifo_inst_valid), // 指令有效输入

        // to regs
        .reg1_raddr_o(id_reg1_raddr),
        .reg2_raddr_o(id_reg2_raddr),
        // 
        .rs1_re_o    (id_rs1_re),
        .rs2_re_o    (id_rs2_re),

        // to id_ex
        .dec_imm_o     (id_dec_imm),
        .dec_info_bus_o(id_dec_info_bus),
        .inst_addr_o   (id_inst_addr),
        .reg_we_o      (id_reg_we),
        .reg_waddr_o   (id_reg_waddr),
        .csr_we_o      (id_csr_we),
        .illegal_inst_o(id_illegal_inst),  // 输出非法指令信号
        .ex_info_bus_o (id_ex_info_bus)    // 
    );


    idu_id_pipe u_idu_id_pipe (
        .clk  (clk),
        .rst_n(rst_n),

        // from id
        .inst_i          (lane1_direct_replay ? lane1_inst_o : fifo_inst),
        .inst_addr_i     (lane1_direct_replay ? lane1_inst_addr_o : id_inst_addr),
        .inst_len_2_i    (lane1_direct_replay ? lane1_inst_len_2_o : fifo_inst_len_2),
        .reg_we_i        (lane1_direct_replay ? lane1_reg_we_o : id_reg_we),
        .reg_waddr_i     (lane1_direct_replay ? lane1_reg_waddr_o : id_reg_waddr),
        .reg1_raddr_i    (lane1_direct_replay ? lane1_reg1_raddr_o : id_reg1_raddr),
        .reg2_raddr_i    (lane1_direct_replay ? lane1_reg2_raddr_o : id_reg2_raddr),
        // 
        .rs1_re          (lane1_direct_replay ? lane1_rs1_re_o : id_rs1_re),
        .rs2_re          (lane1_direct_replay ? lane1_rs2_re_o : id_rs2_re),
        .csr_we_i        (lane1_direct_replay ? lane1_csr_we_o : id_csr_we),
        .dec_info_bus_i  (lane1_direct_replay ? lane1_dec_info_bus_o : id_dec_info_bus),
        .dec_imm_i       (lane1_direct_replay ? lane1_dec_imm_o : id_dec_imm),
        .is_pred_branch_i(lane1_direct_replay ? lane1_is_pred_branch_o : fifo_is_pred_branch),
        .is_pred_jalr_i  (lane1_direct_replay ? lane1_is_pred_jalr_o : fifo_is_pred_jalr),
		        .pred_target_i   (lane1_direct_replay ? lane1_pred_target_o : fifo_pred_target),
		        .pred_history_i  (lane1_direct_replay ? lane1_pred_history_o : fifo_pred_history),
		        .pred_counter_i  (lane1_direct_replay ? lane1_pred_counter_o : fifo_pred_counter),
		        .ras_sp_i        (lane1_direct_replay ? lane1_ras_sp_o : fifo_ras_sp),
	        .ras_count_i     (lane1_direct_replay ? lane1_ras_count_o : fifo_ras_count),
	        .inst_valid_i    (lane1_direct_replay ? lane1_inst_valid_pipe : fifo_inst_valid),
        .illegal_inst_i  (lane1_direct_replay ? lane1_illegal_inst_o : id_illegal_inst),
        .ex_info_bus_i   (lane1_direct_replay ? lane1_ex_info_bus_o : id_ex_info_bus),

        // from ctrl
        .stall_flag_i(stall_flag_i),

        // to ex
        .inst_addr_o     (inst_addr_o),
        .inst_len_2_o    (inst_len_2_o),
        .reg_we_o        (reg_we_o),
        .reg_waddr_o     (reg_waddr_o),
        .reg1_raddr_o    (reg1_raddr_o),
        .reg2_raddr_o    (reg2_raddr_o),
        .csr_we_o        (csr_we_o),
        .dec_imm_o       (dec_imm_o),
        .dec_info_bus_o  (dec_info_bus_o),
        .is_pred_branch_o(is_pred_branch_o),  // 添加预测分支信号输出
        .is_pred_jalr_o  (is_pred_jalr_o),
		        .pred_target_o   (pred_target_o),
		        .pred_history_o  (pred_history_o),
		        .pred_counter_o  (pred_counter_o),
		        .ras_sp_o        (ras_sp_o),
	        .ras_count_o     (ras_count_o),
	        .inst_valid_o    (inst_valid_o),      // 指令有效输出
        .illegal_inst_o  (illegal_inst_o),    // 非法指令输出
        .inst_o          (inst_o),            // 指令内容输出
        .rs1_re_o        (id_pipe_rs1_re),    // rs1寄存器是否需要访问
        .rs2_re_o        (id_pipe_rs2_re),    // rs2寄存器是否需要访问
        .ex_info_bus_o   (ex_info_bus_o)      // 
    );

    generate
        if (ENABLE_SUPERSCALAR) begin : gen_lane1_decode_pipe
            idu_decode u_idu_decode_lane1 (
                .rst_n(rst_n),
                .inst_i      (inst1_i),
                .inst_addr_i (inst1_addr_i),
                .inst_valid_i(lane1_decode_valid),
                .reg1_raddr_o(lane1_id_reg1_raddr),
                .reg2_raddr_o(lane1_id_reg2_raddr),
                .rs1_re_o    (lane1_id_rs1_re),
                .rs2_re_o    (lane1_id_rs2_re),
                .dec_imm_o     (lane1_id_dec_imm),
                .dec_info_bus_o(lane1_id_dec_info_bus),
                .inst_addr_o   (lane1_id_inst_addr),
                .reg_we_o      (lane1_id_reg_we),
                .reg_waddr_o   (lane1_id_reg_waddr),
                .csr_we_o      (lane1_id_csr_we),
                .illegal_inst_o(lane1_id_illegal_inst),
                .ex_info_bus_o (lane1_id_ex_info_bus)
            );

            idu_id_pipe u_idu_id_pipe_lane1 (
                .clk  (clk),
                .rst_n(rst_n),
                .inst_i          (inst1_i),
                .inst_addr_i     (lane1_id_inst_addr),
                .inst_len_2_i    (1'b0),
                .reg_we_i        (lane1_id_reg_we),
                .reg_waddr_i     (lane1_id_reg_waddr),
                .reg1_raddr_i    (lane1_id_reg1_raddr),
                .reg2_raddr_i    (lane1_id_reg2_raddr),
                .rs1_re          (lane1_id_rs1_re),
                .rs2_re          (lane1_id_rs2_re),
                .csr_we_i        (lane1_id_csr_we),
                .dec_info_bus_i  (lane1_id_dec_info_bus),
                .dec_imm_i       (lane1_id_dec_imm),
	                .is_pred_branch_i(inst1_is_pred_branch_i),
	                .is_pred_jalr_i  (inst1_is_pred_jalr_i),
			        .pred_target_i   (inst1_pred_target_i),
			        .pred_history_i  (inst1_pred_history_i),
			        .pred_counter_i  (inst1_pred_counter_i),
			        .ras_sp_i        (inst1_ras_sp_i),
		        .ras_count_i     (inst1_ras_count_i),
	                .inst_valid_i    (lane1_decode_valid),
                .illegal_inst_i  (lane1_id_illegal_inst),
                .ex_info_bus_i   (lane1_id_ex_info_bus),
                .stall_flag_i    (stall_flag_i),
                .inst_addr_o     (lane1_inst_addr_o),
                .inst_len_2_o    (lane1_inst_len_2_o),
                .reg_we_o        (lane1_reg_we_o),
                .reg_waddr_o     (lane1_reg_waddr_o),
                .reg1_raddr_o    (lane1_reg1_raddr_o),
                .reg2_raddr_o    (lane1_reg2_raddr_o),
                .csr_we_o        (lane1_csr_we_o),
                .dec_imm_o       (lane1_dec_imm_o),
                .dec_info_bus_o  (lane1_dec_info_bus_o),
                .is_pred_branch_o(lane1_is_pred_branch_o),
                .is_pred_jalr_o  (lane1_is_pred_jalr_o),
		        .pred_target_o   (lane1_pred_target_o),
		        .pred_history_o  (lane1_pred_history_o),
		        .pred_counter_o  (lane1_pred_counter_o),
		        .ras_sp_o        (lane1_ras_sp_o),
	                .ras_count_o     (lane1_ras_count_o),
	                .inst_valid_o    (lane1_inst_valid_pipe),
                .illegal_inst_o  (lane1_illegal_inst_o),
                .inst_o          (lane1_inst_o),
                .rs1_re_o        (lane1_id_pipe_rs1_re),
                .rs2_re_o        (lane1_id_pipe_rs2_re),
                .ex_info_bus_o   (lane1_ex_info_bus_o)
            );

            assign lane1_rs1_re_o = lane1_id_pipe_rs1_re;
            assign lane1_rs2_re_o = lane1_id_pipe_rs2_re;
            assign lane1_inst_valid_o =
                lane1_inst_valid_pipe && !lane0_from_pending_pipe &&
                !lane0_from_lane1_replay_pipe;
        end else begin : gen_no_lane1_decode_pipe
            assign lane1_inst_addr_o = {`INST_ADDR_WIDTH{1'b0}};
            assign lane1_inst_len_2_o = 1'b0;
            assign lane1_reg_we_o = 1'b0;
            assign lane1_reg_waddr_o = {`REG_ADDR_WIDTH{1'b0}};
            assign lane1_reg1_raddr_o = {`REG_ADDR_WIDTH{1'b0}};
            assign lane1_reg2_raddr_o = {`REG_ADDR_WIDTH{1'b0}};
            assign lane1_csr_we_o = 1'b0;
            assign lane1_dec_imm_o = {`REG_DATA_WIDTH{1'b0}};
            assign lane1_dec_info_bus_o = {`DECINFO_WIDTH{1'b0}};
            assign lane1_is_pred_branch_o = 1'b0;
            assign lane1_is_pred_jalr_o = 1'b0;
            assign lane1_pred_target_o = {`INST_ADDR_WIDTH{1'b0}};
            assign lane1_pred_history_o = {`ALKAID_BPU_GHR_BITS{1'b0}};
            assign lane1_pred_counter_o = {`ALKAID_BPU_CTR_BITS{1'b0}};
            assign lane1_ras_sp_o = {`ALKAID_RAS_IDX_BITS{1'b0}};
            assign lane1_ras_count_o = {`ALKAID_RAS_COUNT_BITS{1'b0}};
            assign lane1_inst_valid_pipe = 1'b0;
            assign lane1_inst_valid_o = 1'b0;
            assign lane1_illegal_inst_o = 1'b0;
            assign lane1_inst_o = {`INST_DATA_WIDTH{1'b0}};
            assign lane1_id_pipe_rs1_re = 1'b0;
            assign lane1_id_pipe_rs2_re = 1'b0;
            assign lane1_rs1_re_o = 1'b0;
            assign lane1_rs2_re_o = 1'b0;
            assign lane1_ex_info_bus_o = {`EX_INFO_BUS_WIDTH{1'b0}};
        end
    endgenerate

    assign rs1_re_o = id_pipe_rs1_re;
    assign rs2_re_o = id_pipe_rs2_re;

endmodule
