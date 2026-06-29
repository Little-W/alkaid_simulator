`timescale 1 ns / 1 ps

`include "defines.svh"

`ifdef JTAGVPI
`define NO_TIMEOUT
`endif

// 宏定义控制寄存器调试输出
// `define DEBUG_DISPLAY_REGS 1
// `define ENABLE_IRQ_MONITOR // 监控IRQ相关信号变化
// `define ENABLE_EXT_IRQ_MONITOR // 监控外部中断源变化 
`define ENABLE_DUMP_EN
// ToHost程序地址,用于监控测试是否结束
`ifdef ENABLE_PC_WRITE_TOHOST
`define PC_WRITE_TOHOST (`HAS_C ? `INST_ADDR_WIDTH'h8000_0032 : `INST_ADDR_WIDTH'h8000_0040)
`endif

`define ITCM alkaid_soc_top_0.u_imem.ram_inst
`define DTCM alkaid_soc_top_0.u_dmem.ram_inst

`define inst_commit_valid alkaid_soc_top_0.u_core.u_wbu.commit_valid_o
`define inst_commit_id alkaid_soc_top_0.u_core.u_wbu.commit_id_o
`define inst_wb_data alkaid_soc_top_0.u_core.u_wbu.reg_wdata_o
`define inst_wb_waddr alkaid_soc_top_0.u_core.u_wbu.reg_waddr_o
`define inst_fifo commit_probe_fifo

// 支持dump使能区间
parameter DUMP_START_CYCLE = 133262798;
parameter DUMP_END_CYCLE = 136262728;  // 可根据需要修改，默认最大32位无符号数

module wbu_perf_probe (
    input wire clk,
    input wire rst_n,
    input wire mul_active,
    input wire alu_active,
    input wire lsu_active,
    input wire mul_fifo_push,
    input wire alu_fifo_push,
    input wire mul_en,
    input wire mul_fifo_en,
    input wire alu_en,
    input wire alu_fifo_en,
    input wire commit2_valid_o
);
    reg [31:0] perf_mul_alu_conflict;
    reg [31:0] perf_mul_lsu_conflict;
    reg [31:0] perf_mul_fifo_push;
    reg [31:0] perf_alu_fifo_push;
    reg [31:0] perf_mul_write;
    reg [31:0] perf_alu_write;
    reg [31:0] perf_commit2;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_mul_alu_conflict <= 32'b0;
            perf_mul_lsu_conflict <= 32'b0;
            perf_mul_fifo_push    <= 32'b0;
            perf_alu_fifo_push    <= 32'b0;
            perf_mul_write        <= 32'b0;
            perf_alu_write        <= 32'b0;
            perf_commit2          <= 32'b0;
        end else begin
            if (mul_active && alu_active) begin
                perf_mul_alu_conflict <= perf_mul_alu_conflict + 1'b1;
            end
            if (mul_active && lsu_active) begin
                perf_mul_lsu_conflict <= perf_mul_lsu_conflict + 1'b1;
            end
            if (mul_fifo_push) begin
                perf_mul_fifo_push <= perf_mul_fifo_push + 1'b1;
            end
            if (alu_fifo_push) begin
                perf_alu_fifo_push <= perf_alu_fifo_push + 1'b1;
            end
            if (mul_en || mul_fifo_en) begin
                perf_mul_write <= perf_mul_write + 1'b1;
            end
            if (alu_en || alu_fifo_en) begin
                perf_alu_write <= perf_alu_write + 1'b1;
            end
            if (commit2_valid_o) begin
                perf_commit2 <= perf_commit2 + 1'b1;
            end
        end
    end
endmodule

bind wbu wbu_perf_probe u_wbu_perf_probe (.*);

module exu_mul_perf_probe (
    input wire clk,
    input wire rst_n,
    input wire is_mul_op,
    input wire mul_valid_in,
    input wire ctrl_ready,
    input wire mul_valid,
    input wire ctrl_stall,
    input wire buffer_write_en
);
    reg [31:0] perf_req_mul;
    reg [31:0] perf_accept;
    reg [31:0] perf_back_to_back_accept;
    reg [31:0] perf_result_valid;
    reg [31:0] perf_wb_stall;
    reg [31:0] perf_buffer_write;
    reg        perf_prev_accept;

    wire perf_accept_now = mul_valid_in && ctrl_ready;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_req_mul             <= 32'b0;
            perf_accept              <= 32'b0;
            perf_back_to_back_accept <= 32'b0;
            perf_result_valid        <= 32'b0;
            perf_wb_stall            <= 32'b0;
            perf_buffer_write        <= 32'b0;
            perf_prev_accept         <= 1'b0;
        end else begin
            if (is_mul_op) begin
                perf_req_mul <= perf_req_mul + 1'b1;
            end
            if (perf_accept_now) begin
                perf_accept <= perf_accept + 1'b1;
                if (perf_prev_accept) begin
                    perf_back_to_back_accept <= perf_back_to_back_accept + 1'b1;
                end
            end
            if (mul_valid) begin
                perf_result_valid <= perf_result_valid + 1'b1;
            end
            if (ctrl_stall) begin
                perf_wb_stall <= perf_wb_stall + 1'b1;
            end
            if (buffer_write_en) begin
                perf_buffer_write <= perf_buffer_write + 1'b1;
            end
            perf_prev_accept <= perf_accept_now;
        end
    end
endmodule

bind exu_mul exu_mul_perf_probe u_exu_mul_perf_probe (.*);

module exu_lsu_perf_probe #(
    parameter C_M_AXI_ADDR_WIDTH = 32,
    parameter C_M_AXI_DATA_WIDTH = 32,
    parameter FIFO_DEPTH = 4,
    parameter BUS_BYTES = C_M_AXI_DATA_WIDTH / 8,
    parameter BUS_BYTE_IDX_WIDTH = $clog2(BUS_BYTES),
    parameter FIFO_PTR_WIDTH = $clog2(FIFO_DEPTH),
    parameter FIFO_CNT_WIDTH = $clog2(FIFO_DEPTH + 1)
) (
    input wire clk,
    input wire rst_n,
    input wire read_req_valid,
    input wire [C_M_AXI_ADDR_WIDTH-1:0] effective_mem_addr_i,
    input wire [BUS_BYTE_IDX_WIDTH-1:0] mem_addr_index,
    input wire [`REG_ADDR_WIDTH-1:0] effective_rd_addr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] effective_commit_id_i,
    input wire [2:0] effective_load_type_i,
    input wire [FIFO_PTR_WIDTH-1:0] read_fifo_wr_ptr,
    input wire [FIFO_PTR_WIDTH-1:0] read_fifo_rd_ptr,
    input wire [FIFO_CNT_WIDTH-1:0] read_fifo_count,
    input wire queued_read_response,
    input wire [BUS_BYTE_IDX_WIDTH-1:0] curr_mem_addr_index,
    input wire [`REG_ADDR_WIDTH-1:0] curr_rd_addr,
    input wire [`COMMIT_ID_WIDTH-1:0] curr_commit_id,
    input wire [2:0] curr_load_type,
    input wire [C_M_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input wire [`REG_DATA_WIDTH-1:0] current_reg_wdata,
    input wire read_fifo_full,
    input wire read_after_write_clear,
    input wire write_resp_pending,
    input wire write_fifo_empty,
    input wire M_AXI_ARVALID,
    input wire M_AXI_ARREADY,
    input wire write_resp_fire,
    input wire write_addr_fire,
    input wire lsu_hot_cache_hit_accept
);
    reg lsu_dbg;
    reg [31:0] perf_cycle;
    reg [31:0] perf_read_req_cycle;
    reg [31:0] perf_read_req_block_store;
    reg [31:0] perf_read_req_block_read_full;
    reg [31:0] perf_read_req_wait_ready;
    reg [31:0] perf_read_latency_1;
    reg [31:0] perf_read_latency_2;
    reg [31:0] perf_read_latency_3;
    reg [31:0] perf_read_latency_4;
    reg [31:0] perf_read_latency_5p;
    reg [31:0] perf_write_resp_pending_cycle;
    reg [31:0] perf_write_fifo_nonempty_cycle;
    reg [31:0] perf_read_block_store_same_word;
    reg [31:0] perf_read_block_store_diff_word;
    reg [31:0] perf_store_pending_overflow;
    reg [31:0] perf_hot_cache_hit;
    reg [31:0] perf_read_issue_cycle[0:FIFO_DEPTH-1];
    reg perf_store_pending_valid[0:15];
    reg [C_M_AXI_ADDR_WIDTH-1:0] perf_store_pending_addr[0:15];
    reg [3:0] perf_store_pending_wr_ptr;
    reg [3:0] perf_store_pending_rd_ptr;
    logic perf_pending_store_same_word;
    wire [31:0] perf_read_latency_now =
        perf_cycle - perf_read_issue_cycle[read_fifo_rd_ptr];

    always_comb begin
        perf_pending_store_same_word = 1'b0;
        for (int perf_store_i = 0; perf_store_i < 16; perf_store_i++) begin
            if (perf_store_pending_valid[perf_store_i] &&
                (perf_store_pending_addr[perf_store_i]
                 [C_M_AXI_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH] ==
                 effective_mem_addr_i[C_M_AXI_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH])) begin
                perf_pending_store_same_word = 1'b1;
            end
        end
    end

    initial lsu_dbg = $test$plusargs("lsu_dbg");

    always_ff @(posedge clk) begin
        if (lsu_dbg && read_req_valid && M_AXI_ARVALID && M_AXI_ARREADY) begin
            $display("LSU_DBG AR  t=%0t addr=0x%08x idx=%0d rd=x%0d cid=%0d load_type=%0d fifo_wr=%0d fifo_rd=%0d fifo_cnt=%0d",
                     $time, effective_mem_addr_i, mem_addr_index, effective_rd_addr_i,
                     effective_commit_id_i, effective_load_type_i, read_fifo_wr_ptr,
                     read_fifo_rd_ptr, read_fifo_count);
        end
        if (lsu_dbg && queued_read_response) begin
            $display("LSU_DBG R   t=%0t idx=%0d rd=x%0d cid=%0d load_type=%0d rdata=0x%08x reg=0x%08x fifo_wr=%0d fifo_rd=%0d fifo_cnt=%0d",
                     $time, curr_mem_addr_index, curr_rd_addr, curr_commit_id,
                     curr_load_type, M_AXI_RDATA, current_reg_wdata,
                     read_fifo_wr_ptr, read_fifo_rd_ptr, read_fifo_count);
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_cycle <= 32'd0;
            perf_read_req_cycle <= 32'd0;
            perf_read_req_block_store <= 32'd0;
            perf_read_req_block_read_full <= 32'd0;
            perf_read_req_wait_ready <= 32'd0;
            perf_read_latency_1 <= 32'd0;
            perf_read_latency_2 <= 32'd0;
            perf_read_latency_3 <= 32'd0;
            perf_read_latency_4 <= 32'd0;
            perf_read_latency_5p <= 32'd0;
            perf_write_resp_pending_cycle <= 32'd0;
            perf_write_fifo_nonempty_cycle <= 32'd0;
            perf_read_block_store_same_word <= 32'd0;
            perf_read_block_store_diff_word <= 32'd0;
            perf_store_pending_overflow <= 32'd0;
            perf_hot_cache_hit <= 32'd0;
            perf_store_pending_wr_ptr <= 4'd0;
            perf_store_pending_rd_ptr <= 4'd0;
            for (int perf_i = 0; perf_i < FIFO_DEPTH; perf_i++) begin
                perf_read_issue_cycle[perf_i] <= 32'd0;
            end
            for (int perf_store_i = 0; perf_store_i < 16; perf_store_i++) begin
                perf_store_pending_valid[perf_store_i] <= 1'b0;
                perf_store_pending_addr[perf_store_i] <= {C_M_AXI_ADDR_WIDTH{1'b0}};
            end
        end else begin
            perf_cycle <= perf_cycle + 32'd1;
            if (read_req_valid) begin
                perf_read_req_cycle <= perf_read_req_cycle + 32'd1;
                if (read_fifo_full) begin
                    perf_read_req_block_read_full <=
                        perf_read_req_block_read_full + 32'd1;
                end
                if (!read_after_write_clear) begin
                    perf_read_req_block_store <=
                        perf_read_req_block_store + 32'd1;
                    if (perf_pending_store_same_word) begin
                        perf_read_block_store_same_word <=
                            perf_read_block_store_same_word + 32'd1;
                    end else begin
                        perf_read_block_store_diff_word <=
                            perf_read_block_store_diff_word + 32'd1;
                    end
                end
                if (M_AXI_ARVALID && !M_AXI_ARREADY) begin
                    perf_read_req_wait_ready <=
                        perf_read_req_wait_ready + 32'd1;
                end
            end
            if (write_resp_pending) begin
                perf_write_resp_pending_cycle <=
                    perf_write_resp_pending_cycle + 32'd1;
            end
            if (!write_fifo_empty) begin
                perf_write_fifo_nonempty_cycle <=
                    perf_write_fifo_nonempty_cycle + 32'd1;
            end
            if (M_AXI_ARVALID && M_AXI_ARREADY) begin
                perf_read_issue_cycle[read_fifo_wr_ptr] <= perf_cycle;
            end
            if (lsu_hot_cache_hit_accept) begin
                perf_hot_cache_hit <= perf_hot_cache_hit + 32'd1;
            end
            if (queued_read_response) begin
                unique case (perf_read_latency_now)
                    32'd0, 32'd1: perf_read_latency_1 <= perf_read_latency_1 + 32'd1;
                    32'd2:       perf_read_latency_2 <= perf_read_latency_2 + 32'd1;
                    32'd3:       perf_read_latency_3 <= perf_read_latency_3 + 32'd1;
                    32'd4:       perf_read_latency_4 <= perf_read_latency_4 + 32'd1;
                    default:     perf_read_latency_5p <= perf_read_latency_5p + 32'd1;
                endcase
            end
            if (write_resp_fire) begin
                perf_store_pending_valid[perf_store_pending_rd_ptr] <= 1'b0;
                perf_store_pending_rd_ptr <= perf_store_pending_rd_ptr + 4'd1;
            end
            if (write_addr_fire) begin
                if (perf_store_pending_valid[perf_store_pending_wr_ptr]) begin
                    perf_store_pending_overflow <= perf_store_pending_overflow + 32'd1;
                end
                perf_store_pending_valid[perf_store_pending_wr_ptr] <= 1'b1;
                perf_store_pending_addr[perf_store_pending_wr_ptr] <= effective_mem_addr_i;
                perf_store_pending_wr_ptr <= perf_store_pending_wr_ptr + 4'd1;
            end
        end
    end
endmodule

bind exu_lsu exu_lsu_perf_probe #(
    .C_M_AXI_ADDR_WIDTH(C_M_AXI_ADDR_WIDTH),
    .C_M_AXI_DATA_WIDTH(C_M_AXI_DATA_WIDTH)
) u_exu_lsu_perf_probe (.*);


module dispatch_perf_probe (
    input wire clk,
    input wire rst_n,
    input wire [63:0] dp_uop0_valid,
    input wire [63:0] dp_uop1_valid,
    input wire [63:0] dp_uop0_enq_fire,
    input wire [63:0] dp_uop1_enq_fire,
    input wire [63:0] dp_issue0_valid,
    input wire [63:0] dp_issue1_valid,
    input wire [63:0] dp_commit0_valid,
    input wire [63:0] dp_commit1_valid,
    input wire [63:0] dp_dispatch_stall,
    input wire [63:0] dp_pair_blocked,
    input wire [63:0] dp_rob_used,
    input wire [63:0] dp_iq_used,
    input wire [63:0] dp_lq_used,
    input wire [63:0] dp_sq_used,
    input wire [63:0] dp_branch_ckpt_used,
    input wire [63:0] dp_rob_full,
    input wire [63:0] dp_iq_full,
    input wire [63:0] dp_lq_full,
    input wire [63:0] dp_sq_full,
    input wire [63:0] dp_branch_ckpt_full,
    input wire [63:0] capture_current_pre,
    input wire [63:0] current_blocked_by_wait,
    input wire [63:0] current_dep_wait_queue,
    input wire [63:0] current_full_barrier,
    input wire [63:0] current_grp,
    input wire [63:0] current_inst_valid,
    input wire [63:0] current_is_barrier,
    input wire [63:0] current_is_bjp_inst,
    input wire [63:0] current_is_load,
    input wire [63:0] current_is_mem_inst,
    input wire [63:0] current_is_store,
    input wire [63:0] current_dep_any_wait_queue,
    input wire [63:0] current_queueable,
    input wire [63:0] current_raw_blocked,
    input wire [63:0] current_same_rd_load_chain,
    input wire [63:0] current_rs1_dep_blocked,
    input wire [63:0] current_rs1_dep_wait_queue,
    input wire [63:0] current_rs1_dep_wait2_queue,
    input wire [63:0] current_rs1_dep_issue_wait,
    input wire [63:0] current_rs2_dep_blocked,
    input wire [63:0] current_rs2_dep_wait_queue,
    input wire [63:0] current_rs2_dep_wait2_queue,
    input wire [63:0] current_rs2_dep_issue_wait,
    input wire [63:0] current_struct_blocked,
    input wire [63:0] current_store_wait_queueable,
    input wire [63:0] current_waw_any_wait_queue,
    input wire [63:0] current_waw_blocked,
    input wire [63:0] current_waw_wait_queue,
    input wire [63:0] current_waw_wait2_queue,
    input wire [63:0] dec_info_bus_i,
    input wire [63:0] dispatch_blocked,
    input wire [63:0] dispatch_wait_update_blocked,
    input wire [63:0] hdu_busy,
    input wire [63:0] hdu_barrier_hazard,
    input wire [63:0] hdu_non_alu_busy,
    input wire [63:0] hdu_rs1_dep_ex_info,
    input wire [63:0] hdu_rs1_dep_valid,
    input wire [63:0] hdu_rs2_dep_ex_info,
    input wire [63:0] hdu_rs2_dep_valid,
    input wire [63:0] hdu_waw_hazard,
    input wire [63:0] hdu_fifo_two_free,
    input wire [63:0] hdu_lane1_raw_hazard,
    input wire [63:0] hdu_lane1_waw_hazard,
    input wire [63:0] illegal_inst_i,
    input wire [63:0] issue_accept,
    input wire [63:0] issue_bypass_src_op1,
    input wire [63:0] issue_bypass_src_op2,
    input wire [63:0] issue_data_dec_info_bus,
    input wire [63:0] issue_from_current,
    input wire [63:0] issue_from_wait,
    input wire [63:0] issue_is_mem_fast,
    input wire [63:0] current_can_issue,
    input wire [63:0] current_is_alu_inst,
    input wire [63:0] current_is_mul_inst,
    input wire [63:0] current_is_plain_mem_inst,
    input wire [63:0] current_side_no_scoreboard_raw,
    input wire [63:0] current_side_scoreboard_ready,
    input wire [63:0] current_side_can_issue,
    input wire [63:0] current_side_pair_pre,
    input wire [63:0] current_side_primary_pair_supported,
    input wire [63:0] current_side_pair_supported,
    input wire [63:0] control_barrier_busy_q,
    input wire [63:0] lane1_dep_lane0_rs1,
    input wire [63:0] lane1_dep_lane0_rs2,
	    input wire [63:0] lane1_illegal_inst_i,
	    input wire [63:0] lane1_grp,
	    input wire [63:0] lane1_inst_valid,
    input wire [63:0] lane1_is_alu_inst,
    input wire [63:0] lane1_is_mul_inst,
    input wire [63:0] lane1_is_plain_mem_inst,
    input wire [63:0] lane1_pair_pre,
    input wire [63:0] lane1_primary_pair_supported,
    input wire [63:0] lane1_pair_supported,
    input wire [63:0] lane1_pair_wait_safe,
    input wire [63:0] lane1_sequential_pc,
    input wire [63:0] lane1_wait_capture_accept,
    input wire [63:0] lane1_wait_capture_current_safe,
    input wire [63:0] lane1_wait_capture_has_dep,
    input wire [63:0] lane1_wait_capture_slot,
    input wire [63:0] lane1_wait_capture_supported,
    input wire [63:0] lane1_waw_lane0,
    input wire [63:0] queue_stall,
    input wire [63:0] reg_we_i,
    input wire [63:0] stall_flag_i,
    input wire [63:0] wait_barrier_busy,
    input wire [63:0] wait_bjp_cond_compare,
    input wire [63:0] wait_blocks_current_order,
    input wire [63:0] wait_ex_info_bus,
    input wire [63:0] wait_grp,
    input wire [63:0] wait_is_alu_inst,
    input wire [63:0] wait_is_barrier,
    input wire [63:0] wait_is_bjp_inst,
    input wire [63:0] wait_is_pred_branch,
    input wire [63:0] wait_is_div_inst,
    input wire [63:0] wait_is_load,
    input wire [63:0] wait_is_mul_inst,
    input wire [63:0] wait_is_pair_load,
    input wire [63:0] wait_is_pair_store,
    input wire [63:0] wait_is_store,
    input wire [63:0] wait_ready,
    input wire [63:0] wait_requires_full_barrier,
    input wire [63:0] wait_rs1_ready_fast,
    input wire [63:0] wait_rs2_ready_fast,
    input wire [63:0] wait_slot_available,
    input wire [63:0] wait_valid,
    input wire [63:0] wait2_blocks_current_order,
    input wire [63:0] wait2_grp,
    input wire [63:0] wait2_is_alu_inst,
    input wire [63:0] wait2_is_barrier,
    input wire [63:0] wait2_is_bjp_inst,
    input wire [63:0] wait2_is_div_inst,
    input wire [63:0] wait2_is_load,
    input wire [63:0] wait2_is_mul_inst,
    input wire [63:0] wait2_is_store,
    input wire [63:0] wait2_ready,
    input wire [63:0] wait2_valid,
    input wire [63:0] wait2_waw_wait_queue,
    input wire [63:0] wait3_blocks_current_order,
    input wire [63:0] wait4_blocks_current_order,
    input wire [63:0] issue_dec_pc,
    input wire [63:0] issue_inst,
    input wire [63:0] issue_dec_imm,
    input wire [63:0] issue_mem_rs1_rdata,
    input wire [63:0] issue_rs2_rdata,
    input wire [63:0] logic_mem_addr,
    input wire [63:0] reg_waddr_i,
    input wire [63:0] reg1_raddr_i,
    input wire [63:0] reg2_raddr_i,
    input wire [63:0] rs1_re_i,
    input wire [63:0] rs2_re_i
);
    reg [31:0] perf_issue_current;
    reg [31:0] perf_issue_wait;
    reg [31:0] perf_capture_current;
    reg [31:0] perf_queue_stall;
    reg [31:0] perf_raw_blocked;
    reg [31:0] perf_barrier_blocked;
    reg [31:0] perf_struct_blocked;
    reg [31:0] perf_blocked_by_wait;
    reg [31:0] perf_wait_not_ready;
    reg [31:0] perf_hdu_busy;
    reg [31:0] perf_hdu_non_alu_busy;
    reg [31:0] perf_waw_blocked;
    reg [31:0] perf_issue_current_ooo;
    reg [31:0] perf_ooo_window;
    reg [31:0] perf_ooo_block_order;
    reg [31:0] perf_ooo_block_dep;
    reg [31:0] perf_ooo_block_waw;
    reg [31:0] perf_ooo_block_barrier;
    reg [31:0] perf_ooo_block_raw;
    reg [31:0] perf_qstall_raw;
    reg [31:0] perf_qstall_waw;
    reg [31:0] perf_qstall_barrier;
    reg [31:0] perf_qstall_bywait;
    reg [31:0] perf_qstall_nonqueueable;
    reg [31:0] perf_qstall_wait_full;
    reg [31:0] perf_qstall_struct;
    reg [31:0] perf_qstall_nonqueue_bjp;
    reg [31:0] perf_qstall_nonqueue_store;
    reg [31:0] perf_qstall_nonqueue_barrier;
    reg [31:0] perf_qstall_nonqueue_waw_wait;
    reg [31:0] perf_qstall_nonqueue_waw_hdu;
    reg [31:0] perf_qstall_nonqueue_dep_wait;
    reg [31:0] perf_qstall_nonqueue_struct;
    reg [31:0] perf_qstall_nonqueue_other;
    reg [31:0] perf_bywait_order;
    reg [31:0] perf_bywait_current_barrier;
    reg [31:0] perf_bywait_dep;
    reg [31:0] perf_bywait_waw;
    reg [31:0] perf_barrier_bjp;
    reg [31:0] perf_barrier_full;
    reg [31:0] perf_barrier_non_bjp;
    reg [31:0] perf_bywait_current_bjp;
    reg [31:0] perf_bywait_current_store;
    reg [31:0] perf_bywait_current_csr;
    reg [31:0] perf_bywait_current_sys;
    reg [31:0] perf_bywait_current_illegal;
    reg [31:0] perf_bjp_bywait_wait_alu;
    reg [31:0] perf_bjp_bywait_wait_mem_load;
    reg [31:0] perf_bjp_bywait_wait_mem_store;
    reg [31:0] perf_bjp_bywait_wait_mul;
    reg [31:0] perf_bjp_bywait_wait_div;
    reg [31:0] perf_bjp_bywait_wait_bjp;
    reg [31:0] perf_bjp_bywait_wait_csr;
    reg [31:0] perf_bjp_bywait_wait_sys;
    reg [31:0] perf_bjp_bywait_wait_other;
    reg [31:0] perf_bjp_bywait_dep_alu;
    reg [31:0] perf_bjp_bywait_dep_mul;
    reg [31:0] perf_bjp_bywait_dep_div;
    reg [31:0] perf_bjp_bywait_dep_load;
    reg [31:0] perf_bjp_bywait_dep_csr;
    reg [31:0] perf_bjp_bywait_dep_other;
    reg [31:0] perf_bjp_bywait_wait_barrier;
    reg [31:0] perf_barrier_non_bjp_busy_div;
    reg [31:0] perf_barrier_non_bjp_busy_load;
    reg [31:0] perf_barrier_non_bjp_busy_csr;
    reg [31:0] perf_barrier_non_bjp_busy_bjp;
    reg [31:0] perf_barrier_non_bjp_busy_other;
    reg [31:0] perf_barrier_bjp_busy_csr;
    reg [31:0] perf_barrier_bjp_busy_bjp;
    reg [31:0] perf_barrier_bjp_busy_other;
    reg [31:0] perf_bypass_hold_rs1;
    reg [31:0] perf_bypass_hold_rs2;
    reg [31:0] perf_bypass_hold_alu;
    reg [31:0] perf_bypass_hold_mul;
    reg [31:0] perf_bypass_hold_load;
    reg [31:0] perf_bypass_hold_csr;
    reg [31:0] perf_bypass_hold_other;
    reg [31:0] perf_lsu_direct_rs1;
    reg [31:0] perf_lsu_direct_rs2;
    reg [31:0] perf_raw_relay_consumer_alu;
    reg [31:0] perf_raw_relay_consumer_bjp;
    reg [31:0] perf_raw_relay_consumer_mul;
    reg [31:0] perf_raw_relay_consumer_div;
    reg [31:0] perf_raw_relay_consumer_csr;
    reg [31:0] perf_raw_relay_consumer_mem_store;
    reg [31:0] perf_lsu_bypass_consumer_alu;
    reg [31:0] perf_lsu_bypass_consumer_bjp;
    reg [31:0] perf_lsu_bypass_consumer_store;
    reg [31:0] perf_lsu_bypass_consumer_other;
    reg [31:0] perf_alu_raw_blocked;
    reg [31:0] perf_alu_raw_qstall;
    reg [31:0] perf_alu_raw_exu_bypass;
    reg [31:0] perf_alu_raw_direct_bypass;
    reg [31:0] perf_alu_raw_bypass_hold;
    reg [31:0] perf_alu_to_alu_blocked;
    reg [31:0] perf_alu_to_alu_qstall;
    reg [31:0] perf_alu_to_alu_bypass;
    reg [31:0] perf_alu_raw_blocked_mem;
    reg [31:0] perf_alu_raw_blocked_mul;
    reg [31:0] perf_alu_raw_blocked_bjp;
    reg [31:0] perf_alu_raw_blocked_other;
    reg [31:0] perf_alu_raw_blocked_hold_miss;
    reg [31:0] perf_current_raw_alu;
    reg [31:0] perf_current_raw_mul;
    reg [31:0] perf_current_raw_div;
    reg [31:0] perf_current_raw_load;
    reg [31:0] perf_current_raw_csr;
    reg [31:0] perf_current_raw_other;
    reg [31:0] perf_qstall_raw_alu;
    reg [31:0] perf_qstall_raw_mul;
    reg [31:0] perf_qstall_raw_div;
    reg [31:0] perf_qstall_raw_load;
    reg [31:0] perf_qstall_raw_csr;
    reg [31:0] perf_qstall_raw_other;
    reg [31:0] perf_capture_raw_alu;
    reg [31:0] perf_capture_raw_mul;
    reg [31:0] perf_capture_raw_div;
    reg [31:0] perf_capture_raw_load;
    reg [31:0] perf_capture_raw_csr;
    reg [31:0] perf_capture_raw_other;
    reg [31:0] perf_load_raw_qstall_alu;
    reg [31:0] perf_load_raw_qstall_mem;
    reg [31:0] perf_load_raw_qstall_mul;
    reg [31:0] perf_load_raw_qstall_bjp;
    reg [31:0] perf_load_raw_qstall_csr;
    reg [31:0] perf_load_raw_qstall_other;
    reg [31:0] perf_load_raw_qstall_nonqueue;
    reg [31:0] perf_load_raw_qstall_waitfull;
    reg [31:0] perf_load_raw_qstall_bywait;
    reg [31:0] perf_load_raw_nonqueue_mem_load;
    reg [31:0] perf_load_raw_nonqueue_mem_store;
    reg [31:0] perf_load_raw_nonqueue_barrier;
    reg [31:0] perf_load_raw_nonqueue_waw_wait;
    reg [31:0] perf_load_raw_nonqueue_waw_hdu;
    reg [31:0] perf_load_raw_nonqueue_struct;
    reg [31:0] perf_load_raw_nonqueue_store_block;
    reg [31:0] perf_load_raw_nonqueue_dep_wait;
    reg [31:0] perf_load_raw_nonqueue_other;
    reg [31:0] perf_load_raw_nonqueue_chain_hit;
    reg [31:0] perf_load_raw_nonqueue_rd_eq_rs1;
    reg [31:0] perf_load_raw_nonqueue_rd_eq_rs2;
    reg [31:0] perf_load_raw_nonqueue_rs1_dep_wait;
    reg [31:0] perf_load_raw_nonqueue_rs2_dep_wait;
    reg [31:0] perf_load_raw_nonqueue_rs1_dep_wait2;
    reg [31:0] perf_load_raw_nonqueue_rs2_dep_wait2;
    reg [31:0] perf_load_raw_nonqueue_raw_blocked;
    reg [31:0] perf_load_raw_nonqueue_dep_any;
    reg [31:0] perf_load_raw_nonqueue_no_dep_any;
    reg [31:0] perf_load_raw_nonqueue_waw_wait1;
    reg [31:0] perf_load_raw_nonqueue_waw_wait2;
    reg [31:0] perf_load_raw_nonqueue_regwe;
    reg [31:0] perf_load_raw_nonqueue_rs1_re;
    reg [31:0] perf_load_raw_nonqueue_rs2_re;
    reg [31:0] perf_capture_load_alu;
    reg [31:0] perf_capture_load_mem;
    reg [31:0] perf_capture_load_mul;
    reg [31:0] perf_capture_load_bjp;
    reg [31:0] perf_capture_load_csr;
    reg [31:0] perf_capture_load_other;
    reg [31:0] perf_issue_mul_alu_bypass;
    reg [31:0] perf_capture_mul_alu_bypass;
    reg [31:0] perf_issue_mul_direct_bypass;
    reg [31:0] perf_issue_mul_wait_bypass;
    reg [31:0] perf_wait_rs1_not_ready;
    reg [31:0] perf_wait_rs2_not_ready;
    reg [31:0] perf_wait_barrier;
    reg [31:0] perf_wait_dep_alu;
    reg [31:0] perf_wait_dep_mul;
    reg [31:0] perf_wait_dep_div;
    reg [31:0] perf_wait_dep_load;
    reg [31:0] perf_wait_dep_csr;
    reg [31:0] perf_wait_dep_other;
    reg [31:0] perf_pending_load_bjp_wait;
    reg [31:0] perf_pending_load_bjp_cur_valid;
    reg [31:0] perf_pending_load_bjp_cur_alu;
    reg [31:0] perf_pending_load_bjp_cur_mem;
    reg [31:0] perf_pending_load_bjp_cur_bjp;
    reg [31:0] perf_pending_load_bjp_cur_other;
    reg [31:0] perf_pending_load_bjp_alu_safe;
    reg [31:0] perf_pending_load_bjp_alu_regwe;
    reg [31:0] perf_pending_load_bjp_alu_order_only;
    reg [31:0] perf_pending_load_bjp_alu_raw;
    reg [31:0] perf_pending_load_bjp_alu_waw;
    reg [31:0] perf_pending_load_bjp_alu_depwait;
    reg [31:0] perf_pending_load_bjp_alu_struct;
    reg [31:0] perf_lane1_pair_opp;
    reg [31:0] perf_lane1_pair_accept;
    reg [31:0] perf_lane1_pair_opp_alu;
    reg [31:0] perf_lane1_pair_opp_mem;
    reg [31:0] perf_lane1_pair_opp_mul;
    reg [31:0] perf_lane1_pair_rej_lane0_nonalu;
    reg [31:0] perf_lane1_pair_rej_unsupported;
    reg [31:0] perf_lane1_pair_rej_nonseq;
    reg [31:0] perf_lane1_pair_rej_wait_order;
    reg [31:0] perf_lane1_pair_rej_fifo;
    reg [31:0] perf_lane1_pair_rej_raw;
    reg [31:0] perf_lane1_pair_rej_raw_alu;
    reg [31:0] perf_lane1_pair_rej_raw_mem;
    reg [31:0] perf_lane1_pair_rej_raw_mul;
    reg [31:0] perf_lane1_pair_rej_raw_bjp;
    reg [31:0] perf_lane1_pair_rej_raw_other;
    reg [31:0] perf_lane1_pair_rej_waw;
    reg [31:0] perf_lane1_pair_rej_dep_lane0;
    reg [31:0] perf_lane1_dep_lane0_alu;
    reg [31:0] perf_lane1_dep_lane0_mem;
    reg [31:0] perf_lane1_dep_lane0_mul;
    reg [31:0] perf_lane1_dep_lane0_bjp;
    reg [31:0] perf_lane1_dep_lane0_other;
    reg [31:0] perf_lane1_dep_lane0_prod_alu;
    reg [31:0] perf_lane1_dep_lane0_prod_load;
    reg [31:0] perf_lane1_dep_lane0_prod_store;
    reg [31:0] perf_lane1_dep_lane0_prod_mul;
    reg [31:0] perf_lane1_dep_lane0_prod_bjp;
    reg [31:0] perf_lane1_dep_lane0_prod_other;
    reg [31:0] perf_lane1_pair_rej_waw_lane0;
	    reg [31:0] perf_lane1_pair_rej_mem_busy;
	    reg [31:0] perf_lane1_pair_rej_other;
	    reg [31:0] perf_lane1_rej_lane0_bjp;
	    reg [31:0] perf_lane1_rej_lane0_store;
	    reg [31:0] perf_lane1_rej_lane0_load;
	    reg [31:0] perf_lane1_rej_lane0_mul;
	    reg [31:0] perf_lane1_rej_lane0_div;
	    reg [31:0] perf_lane1_rej_lane0_csr;
	    reg [31:0] perf_lane1_rej_lane0_sys;
	    reg [31:0] perf_lane1_rej_lane0_other;
	    reg [31:0] perf_lane1_rej_unsupported_bjp;
	    reg [31:0] perf_lane1_rej_unsupported_div;
	    reg [31:0] perf_lane1_rej_unsupported_csr;
    reg [31:0] perf_lane1_rej_unsupported_sys;
    reg [31:0] perf_lane1_rej_unsupported_amo;
    reg [31:0] perf_lane1_rej_unsupported_other;
    reg [31:0] perf_lane1_waitcap_no_lock_opp;
    reg [31:0] perf_lane1_waitcap_block_lock;
    reg [31:0] perf_lane1_waitcap_accept;
    reg [31:0] perf_lane1_waitcap_lock_alu;
    reg [31:0] perf_lane1_waitcap_lock_mem;
    reg [31:0] perf_lane1_waitcap_lock_mul;
    reg [31:0] perf_lane1_waitcap_lock_bjp;
    reg [31:0] perf_lane1_waitcap_lock_other;
    reg [31:0] perf_lane1_waitcap_lock_dep_lane0;
    reg [31:0] perf_lane1_waitcap_lock_dep_hdu;
    reg [31:0] perf_current_side_pair_opp;
	    reg [31:0] perf_current_side_pair_accept;
	    reg [31:0] perf_current_side_pair_rej_unsupported;
	    reg [31:0] perf_current_side_pair_rej_fifo;
	    reg [31:0] perf_current_side_pair_rej_cant_issue;
	    reg [31:0] perf_current_side_cant_raw;
	    reg [31:0] perf_current_side_cant_dep_wait;
	    reg [31:0] perf_current_side_cant_waw_wait;
	    reg [31:0] perf_current_side_cant_bywait;
	    reg [31:0] perf_current_side_cant_struct;
	    reg [31:0] perf_current_side_cant_wait_order;
	    reg [31:0] perf_current_side_cant_waw_hdu;
	    reg [31:0] perf_current_side_cant_barrier_hdu;
	    reg [31:0] perf_current_side_cant_ctrl_barrier;
	    reg [31:0] perf_current_side_cant_other;
	    reg [31:0] perf_current_side_pair_rej_scoreboard_raw;
	    reg [31:0] perf_current_side_pair_rej_mem_busy;
	    reg [31:0] perf_current_side_pair_rej_other;
	    reg [31:0] perf_current_side_rej_wait_bjp;
	    reg [31:0] perf_current_side_rej_wait_load;
	    reg [31:0] perf_current_side_rej_wait_store;
	    reg [31:0] perf_current_side_rej_wait_mul;
	    reg [31:0] perf_current_side_rej_wait_div;
	    reg [31:0] perf_current_side_rej_wait_csr;
	    reg [31:0] perf_current_side_rej_wait_sys;
	    reg [31:0] perf_current_side_rej_wait_other;
	    reg [31:0] perf_current_side_rej_current_bjp;
	    reg [31:0] perf_current_side_rej_current_div;
	    reg [31:0] perf_current_side_rej_current_csr;
	    reg [31:0] perf_current_side_rej_current_sys;
	    reg [31:0] perf_current_side_rej_current_amo;
	    reg [31:0] perf_current_side_rej_current_other;
	    reg [31:0] perf_wait_bjp_side_opp;
	    reg [31:0] perf_wait_bjp_side_accept;
	    reg [31:0] perf_wait_bjp_side_cur_alu;
	    reg [31:0] perf_wait_bjp_side_alu_safe;
	    reg [31:0] perf_wait_bjp_side_pred;
	    reg [31:0] perf_wait_bjp_side_unpred;
	    reg [31:0] perf_wait_bjp_side_rej_unsupported;
	    reg [31:0] perf_wait_bjp_side_rej_fifo;
	    reg [31:0] perf_wait_bjp_side_rej_cant_issue;
	    reg [31:0] perf_wait_bjp_side_rej_scoreboard;
	    reg [31:0] perf_wait_bjp_side_rej_mem_busy;
	    reg [31:0] perf_wait_bjp_side_rej_other;
	    reg [31:0] perf_wait_load_side_opp;
	    reg [31:0] perf_wait_load_side_accept;
	    reg [31:0] perf_wait_load_side_cur_alu;
	    reg [31:0] perf_wait_load_side_alu_safe;
	    reg [31:0] perf_wait_load_side_rej_unsupported;
	    reg [31:0] perf_wait_load_side_rej_fifo;
	    reg [31:0] perf_wait_load_side_rej_cant_issue;
		    reg [31:0] perf_wait_load_side_rej_scoreboard;
		    reg [31:0] perf_wait_load_side_rej_mem_busy;
		    reg [31:0] perf_wait_load_side_rej_other;
    reg [31:0] perf_wait2_alu_side_opp;
    reg [31:0] perf_wait2_alu_side_ready;
    reg [31:0] perf_wait2_alu_side_safe;
    reg [31:0] perf_wait2_alu_side_rej_not_alu;
    reg [31:0] perf_wait2_alu_side_rej_not_ready;
    reg [31:0] perf_wait2_alu_side_rej_waw;
    reg [31:0] perf_wait2_alu_side_type_bjp;
    reg [31:0] perf_wait2_alu_side_type_store;
    reg [31:0] perf_wait2_alu_side_type_load;
    reg [31:0] perf_wait2_alu_side_type_mul;
    reg [31:0] perf_wait2_alu_side_type_div;
    reg [31:0] perf_wait2_alu_side_type_csr;
    reg [31:0] perf_wait2_alu_side_type_sys;
    reg [31:0] perf_wait2_alu_side_type_other;
    reg [31:0] perf_dp_uop0_valid;
    reg [31:0] perf_dp_uop1_valid;
    reg [31:0] perf_dp_enq0;
    reg [31:0] perf_dp_enq1;
    reg [31:0] perf_dp_drop0;
    reg [31:0] perf_dp_drop1;
    reg [31:0] perf_dp_issue0;
    reg [31:0] perf_dp_issue1;
    reg [31:0] perf_dp_commit0;
    reg [31:0] perf_dp_commit1;
    reg [31:0] perf_dp_stall;
    reg [31:0] perf_dp_pair_blocked;
    reg [31:0] perf_dp_rob_full;
    reg [31:0] perf_dp_iq_full;
    reg [31:0] perf_dp_lq_full;
    reg [31:0] perf_dp_sq_full;
    reg [31:0] perf_dp_br_full;
    reg [31:0] perf_dp_rob_max;
    reg [31:0] perf_dp_iq_max;
    reg [31:0] perf_dp_lq_max;
    reg [31:0] perf_dp_sq_max;
    reg [31:0] perf_dp_br_max;

    reg [`EX_INFO_BUS_WIDTH-1:0] wait_rs1_dep_ex_info_dbg;
    reg [`EX_INFO_BUS_WIDTH-1:0] wait_rs2_dep_ex_info_dbg;

    wire current_barrier_blocked = hdu_barrier_hazard;
    wire current_csr_barrier = (current_grp == `DECINFO_GRP_CSR);
    wire issue_req_mem_fast = issue_is_mem_fast;
    wire [`DECINFO_GRP_WIDTH-1:0] issue_data_grp =
        issue_data_dec_info_bus[`DECINFO_GRP_BUS];
    wire issue_data_op_alu = (issue_data_grp == `DECINFO_GRP_ALU);
    wire issue_data_op_bjp = (issue_data_grp == `DECINFO_GRP_BJP);
    wire issue_data_op_csr = (issue_data_grp == `DECINFO_GRP_CSR);
    wire issue_data_op_muldiv =
        (issue_data_grp == `DECINFO_GRP_MULDIV);
    wire issue_data_req_mul =
        issue_data_op_muldiv && issue_data_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire issue_data_req_div =
        issue_data_op_muldiv && issue_data_dec_info_bus[`DECINFO_MULDIV_OP_DIV];
    wire issue_data_is_load =
        issue_is_mem_fast && issue_data_dec_info_bus[`DECINFO_MEM_OP_LOAD];
    wire issue_data_is_store =
        issue_is_mem_fast && issue_data_dec_info_bus[`DECINFO_MEM_OP_STORE];
    wire lane1_dep_lane0_any = lane1_dep_lane0_rs1 || lane1_dep_lane0_rs2;
    wire issue_bypass_op1_used =
        |issue_bypass_src_op1[`BYPASS_SRC_WIDTH-1:0];
    wire issue_bypass_op2_used =
        |issue_bypass_src_op2[`BYPASS_SRC_WIDTH-1:0];
    wire issue_alu_bypass_op1 =
        issue_bypass_src_op1[`BYPASS_SRC_WIDTH-1:0] == `BYPASS_SRC_ALU;
    wire issue_alu_bypass_op2 =
        issue_bypass_src_op2[`BYPASS_SRC_WIDTH-1:0] == `BYPASS_SRC_ALU;
    wire issue_lsu_bypass_op1 =
        issue_bypass_src_op1[`BYPASS_SRC_WIDTH-1:0] == `BYPASS_SRC_LSU;
    wire issue_lsu_bypass_op2 =
        issue_bypass_src_op2[`BYPASS_SRC_WIDTH-1:0] == `BYPASS_SRC_LSU;
    wire issue_mul_bypass_op1 =
        issue_bypass_src_op1[`BYPASS_SRC_WIDTH-1:0] == `BYPASS_SRC_MUL;
    wire issue_mul_bypass_op2 =
        issue_bypass_src_op2[`BYPASS_SRC_WIDTH-1:0] == `BYPASS_SRC_MUL;
    wire issue_alu_pass_op1 = issue_data_op_alu && issue_bypass_op1_used;
    wire issue_alu_pass_op2 = issue_data_op_alu && issue_bypass_op2_used;
    wire issue_bjp_pass_op1 = issue_data_op_bjp && issue_bypass_op1_used;
    wire issue_bjp_pass_op2 = issue_data_op_bjp && issue_bypass_op2_used;
    wire issue_mul_pass_op1 = issue_data_req_mul && issue_bypass_op1_used;
    wire issue_mul_pass_op2 = issue_data_req_mul && issue_bypass_op2_used;
    wire issue_mem_pass_op2 =
        issue_is_mem_fast && issue_data_dec_info_bus[`DECINFO_MEM_OP_STORE] &&
        issue_bypass_op2_used;

    wire perf_rs1_dep_alu = hdu_rs1_dep_valid &&
                            (hdu_rs1_dep_ex_info == `EX_INFO_ALU);
    wire perf_rs2_dep_alu = hdu_rs2_dep_valid &&
                            (hdu_rs2_dep_ex_info == `EX_INFO_ALU);
    wire perf_rs1_dep_mul = hdu_rs1_dep_valid &&
                            (hdu_rs1_dep_ex_info == `EX_INFO_MUL);
    wire perf_rs2_dep_mul = hdu_rs2_dep_valid &&
                            (hdu_rs2_dep_ex_info == `EX_INFO_MUL);
    wire perf_rs1_dep_div = hdu_rs1_dep_valid &&
                            (hdu_rs1_dep_ex_info == `EX_INFO_DIV);
    wire perf_rs2_dep_div = hdu_rs2_dep_valid &&
                            (hdu_rs2_dep_ex_info == `EX_INFO_DIV);
    wire perf_rs1_dep_load = hdu_rs1_dep_valid &&
                             (hdu_rs1_dep_ex_info == `EX_INFO_LOAD);
    wire perf_rs2_dep_load = hdu_rs2_dep_valid &&
                             (hdu_rs2_dep_ex_info == `EX_INFO_LOAD);
    wire perf_rs1_dep_csr = hdu_rs1_dep_valid &&
                            (hdu_rs1_dep_ex_info == `EX_INFO_CSR);
    wire perf_rs2_dep_csr = hdu_rs2_dep_valid &&
                            (hdu_rs2_dep_ex_info == `EX_INFO_CSR);
    wire perf_rs1_dep_other = hdu_rs1_dep_valid &&
                              !(perf_rs1_dep_alu || perf_rs1_dep_mul ||
                                perf_rs1_dep_div || perf_rs1_dep_load ||
                                perf_rs1_dep_csr);
    wire perf_rs2_dep_other = hdu_rs2_dep_valid &&
                              !(perf_rs2_dep_alu || perf_rs2_dep_mul ||
                                perf_rs2_dep_div || perf_rs2_dep_load ||
                                perf_rs2_dep_csr);

    wire perf_block_raw_alu = (current_rs1_dep_blocked && perf_rs1_dep_alu) ||
                              (current_rs2_dep_blocked && perf_rs2_dep_alu);
    wire perf_block_raw_mul = (current_rs1_dep_blocked && perf_rs1_dep_mul) ||
                              (current_rs2_dep_blocked && perf_rs2_dep_mul);
    wire perf_block_raw_div = (current_rs1_dep_blocked && perf_rs1_dep_div) ||
                              (current_rs2_dep_blocked && perf_rs2_dep_div);
    wire perf_block_raw_load = (current_rs1_dep_blocked && perf_rs1_dep_load) ||
                               (current_rs2_dep_blocked && perf_rs2_dep_load);
    wire perf_block_raw_csr = (current_rs1_dep_blocked && perf_rs1_dep_csr) ||
                              (current_rs2_dep_blocked && perf_rs2_dep_csr);
    wire perf_block_raw_other = (current_rs1_dep_blocked && perf_rs1_dep_other) ||
                                (current_rs2_dep_blocked && perf_rs2_dep_other);
    wire perf_capture_raw_accept = capture_current_pre && !dispatch_blocked &&
                                   current_raw_blocked;
    wire perf_qstall_load_raw = queue_stall && perf_block_raw_load;
    wire perf_load_raw_nonqueue_known =
        (current_is_mem_inst && current_is_load) ||
        (current_is_mem_inst && current_is_store) ||
        current_is_barrier ||
        current_waw_any_wait_queue ||
        hdu_waw_hazard ||
        current_struct_blocked ||
        (current_is_store && !current_store_wait_queueable) ||
        current_dep_any_wait_queue;
    wire perf_rd_nonzero = |reg_waddr_i[4:0];
    wire perf_rd_eq_rs1 = reg_we_i && rs1_re_i && perf_rd_nonzero &&
                          (reg_waddr_i[4:0] == reg1_raddr_i[4:0]);
    wire perf_rd_eq_rs2 = reg_we_i && rs2_re_i && perf_rd_nonzero &&
                          (reg_waddr_i[4:0] == reg2_raddr_i[4:0]);
    wire perf_issue_uses_alu_bypass = issue_alu_bypass_op1 || issue_alu_bypass_op2;
    wire perf_issue_uses_lsu_bypass = issue_lsu_bypass_op1 || issue_lsu_bypass_op2;
    wire perf_wait_barrier_block = wait_valid &&
                                   (wait_requires_full_barrier ? hdu_busy :
                                    (wait_is_barrier && wait_barrier_busy));
    wire perf_bjp_bywait = current_blocked_by_wait && current_is_bjp_inst;
    wire perf_bjp_bywait_dep_alu_now =
        (!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_ALU)) ||
        (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_ALU));
    wire perf_bjp_bywait_dep_mul_now =
        (!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_MUL)) ||
        (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_MUL));
    wire perf_bjp_bywait_dep_div_now =
        (!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_DIV)) ||
        (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_DIV));
    wire perf_bjp_bywait_dep_load_now =
        (!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_LOAD)) ||
        (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_LOAD));
    wire perf_bjp_bywait_dep_csr_now =
        (!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_CSR)) ||
        (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_CSR));
    wire perf_bjp_bywait_dep_other_now =
        (!wait_rs1_ready_fast &&
         !((wait_rs1_dep_ex_info_dbg == `EX_INFO_ALU) ||
           (wait_rs1_dep_ex_info_dbg == `EX_INFO_MUL) ||
           (wait_rs1_dep_ex_info_dbg == `EX_INFO_DIV) ||
           (wait_rs1_dep_ex_info_dbg == `EX_INFO_LOAD) ||
           (wait_rs1_dep_ex_info_dbg == `EX_INFO_CSR))) ||
        (!wait_rs2_ready_fast &&
         !((wait_rs2_dep_ex_info_dbg == `EX_INFO_ALU) ||
           (wait_rs2_dep_ex_info_dbg == `EX_INFO_MUL) ||
           (wait_rs2_dep_ex_info_dbg == `EX_INFO_DIV) ||
           (wait_rs2_dep_ex_info_dbg == `EX_INFO_LOAD) ||
           (wait_rs2_dep_ex_info_dbg == `EX_INFO_CSR)));
    wire perf_pending_load_bjp =
        wait_valid && !wait_ready && wait_bjp_cond_compare &&
        (((!wait_rs1_ready_fast) && (wait_rs1_dep_ex_info_dbg == `EX_INFO_LOAD)) ||
         ((!wait_rs2_ready_fast) && (wait_rs2_dep_ex_info_dbg == `EX_INFO_LOAD)));
    wire perf_pending_load_bjp_cur_alu_now =
        perf_pending_load_bjp && current_inst_valid &&
        (current_grp == `DECINFO_GRP_ALU);
    wire perf_pending_load_bjp_alu_safe_now =
        perf_pending_load_bjp_cur_alu_now &&
        !current_raw_blocked &&
        !current_waw_blocked &&
        !current_dep_wait_queue &&
        !current_waw_wait_queue &&
        !current_struct_blocked;
    wire perf_pending_load_bjp_alu_order_only_now =
        perf_pending_load_bjp_alu_safe_now && current_blocked_by_wait &&
        wait_blocks_current_order &&
        !current_dep_wait_queue &&
        !current_waw_wait_queue;
    wire perf_lane1_pair_opp_now =
        issue_accept && issue_from_current && lane1_inst_valid &&
        !lane1_illegal_inst_i;
	    wire perf_current_side_pair_opp_now =
	        issue_accept && issue_from_wait && current_inst_valid &&
	        !illegal_inst_i;
	    wire perf_wait_bjp_side_opp_now =
	        perf_current_side_pair_opp_now && wait_bjp_cond_compare;
	    wire perf_wait_bjp_side_alu_safe_now =
	        perf_wait_bjp_side_opp_now && current_is_alu_inst &&
	        !current_raw_blocked && !current_waw_blocked &&
	        !current_dep_any_wait_queue && !current_waw_any_wait_queue &&
	        !current_struct_blocked && hdu_fifo_two_free &&
	        current_side_scoreboard_ready && current_side_can_issue;
	    wire perf_wait_load_side_opp_now =
	        perf_current_side_pair_opp_now && wait_is_load;
	    wire perf_wait_load_side_alu_safe_now =
	        perf_wait_load_side_opp_now && current_is_alu_inst &&
	        !current_raw_blocked && !current_waw_blocked &&
	        !current_dep_any_wait_queue && !current_waw_any_wait_queue &&
	        !current_struct_blocked && hdu_fifo_two_free &&
	        current_side_scoreboard_ready && current_side_can_issue;
    wire perf_wait2_alu_side_primary_ex1_now =
        issue_accept && issue_from_wait &&
        (wait_is_pair_load[0] || wait_is_pair_store[0] ||
         wait_is_mul_inst[0]);
    wire perf_wait2_alu_side_opp_now =
        perf_wait2_alu_side_primary_ex1_now && wait2_valid[0];
    wire perf_wait2_alu_side_ready_now =
        perf_wait2_alu_side_opp_now && wait2_is_alu_inst[0] &&
        wait2_ready[0];
    wire perf_wait2_alu_side_safe_now =
        perf_wait2_alu_side_ready_now && !wait2_waw_wait_queue[0];
	    wire perf_current_side_wait_order_block =
	        wait2_blocks_current_order || wait3_blocks_current_order ||
	        wait4_blocks_current_order;
	    wire current_is_div_inst_dbg =
	        (current_grp == `DECINFO_GRP_MULDIV) && !current_is_mul_inst;
	    wire lane1_is_bjp_inst_dbg = (lane1_grp == `DECINFO_GRP_BJP);
	    wire lane1_is_div_inst_dbg =
	        (lane1_grp == `DECINFO_GRP_MULDIV) && !lane1_is_mul_inst;
    wire lane1_is_amo_mem_dbg =
        (lane1_grp == `DECINFO_GRP_MEM) && !lane1_is_plain_mem_inst;
    wire perf_lane1_waitcap_no_lock_now =
        issue_from_current[0] &&
        lane1_wait_capture_slot[0] &&
        !control_barrier_busy_q[0] &&
        lane1_wait_capture_current_safe[0] &&
        lane1_wait_capture_has_dep[0] &&
        lane1_inst_valid[0] &&
        lane1_wait_capture_supported[0] &&
        !lane1_illegal_inst_i[0] &&
        lane1_sequential_pc[0] &&
        !hdu_lane1_waw_hazard[0] &&
        !(lane1_is_plain_mem_inst[0] && hdu_non_alu_busy[0]) &&
        !lane1_waw_lane0[0] &&
        hdu_fifo_two_free[0];
    wire perf_lane1_waitcap_block_lock_now =
        perf_lane1_waitcap_no_lock_now && hdu_busy[0];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_issue_current <= 32'd0;
            perf_issue_wait <= 32'd0;
            perf_capture_current <= 32'd0;
            perf_queue_stall <= 32'd0;
            perf_raw_blocked <= 32'd0;
            perf_barrier_blocked <= 32'd0;
            perf_struct_blocked <= 32'd0;
            perf_blocked_by_wait <= 32'd0;
            perf_wait_not_ready <= 32'd0;
            perf_hdu_busy <= 32'd0;
            perf_hdu_non_alu_busy <= 32'd0;
            perf_waw_blocked <= 32'd0;
            perf_issue_current_ooo <= 32'd0;
            perf_ooo_window <= 32'd0;
            perf_ooo_block_order <= 32'd0;
            perf_ooo_block_dep <= 32'd0;
            perf_ooo_block_waw <= 32'd0;
            perf_ooo_block_barrier <= 32'd0;
            perf_ooo_block_raw <= 32'd0;
            perf_qstall_raw <= 32'd0;
            perf_qstall_waw <= 32'd0;
            perf_qstall_barrier <= 32'd0;
            perf_qstall_bywait <= 32'd0;
            perf_qstall_nonqueueable <= 32'd0;
            perf_qstall_wait_full <= 32'd0;
            perf_qstall_struct <= 32'd0;
            perf_qstall_nonqueue_bjp <= 32'd0;
            perf_qstall_nonqueue_store <= 32'd0;
            perf_qstall_nonqueue_barrier <= 32'd0;
            perf_qstall_nonqueue_waw_wait <= 32'd0;
            perf_qstall_nonqueue_waw_hdu <= 32'd0;
            perf_qstall_nonqueue_dep_wait <= 32'd0;
            perf_qstall_nonqueue_struct <= 32'd0;
            perf_qstall_nonqueue_other <= 32'd0;
            perf_bywait_order <= 32'd0;
            perf_bywait_current_barrier <= 32'd0;
            perf_bywait_dep <= 32'd0;
            perf_bywait_waw <= 32'd0;
            perf_barrier_bjp <= 32'd0;
            perf_barrier_full <= 32'd0;
            perf_barrier_non_bjp <= 32'd0;
            perf_bywait_current_bjp <= 32'd0;
            perf_bywait_current_store <= 32'd0;
            perf_bywait_current_csr <= 32'd0;
            perf_bywait_current_sys <= 32'd0;
            perf_bywait_current_illegal <= 32'd0;
            perf_bjp_bywait_wait_alu <= 32'd0;
            perf_bjp_bywait_wait_mem_load <= 32'd0;
            perf_bjp_bywait_wait_mem_store <= 32'd0;
            perf_bjp_bywait_wait_mul <= 32'd0;
            perf_bjp_bywait_wait_div <= 32'd0;
            perf_bjp_bywait_wait_bjp <= 32'd0;
            perf_bjp_bywait_wait_csr <= 32'd0;
            perf_bjp_bywait_wait_sys <= 32'd0;
            perf_bjp_bywait_wait_other <= 32'd0;
            perf_bjp_bywait_dep_alu <= 32'd0;
            perf_bjp_bywait_dep_mul <= 32'd0;
            perf_bjp_bywait_dep_div <= 32'd0;
            perf_bjp_bywait_dep_load <= 32'd0;
            perf_bjp_bywait_dep_csr <= 32'd0;
            perf_bjp_bywait_dep_other <= 32'd0;
            perf_bjp_bywait_wait_barrier <= 32'd0;
            perf_barrier_non_bjp_busy_div <= 32'd0;
            perf_barrier_non_bjp_busy_load <= 32'd0;
            perf_barrier_non_bjp_busy_csr <= 32'd0;
            perf_barrier_non_bjp_busy_bjp <= 32'd0;
            perf_barrier_non_bjp_busy_other <= 32'd0;
            perf_barrier_bjp_busy_csr <= 32'd0;
            perf_barrier_bjp_busy_bjp <= 32'd0;
            perf_barrier_bjp_busy_other <= 32'd0;
            perf_bypass_hold_rs1 <= 32'd0;
            perf_bypass_hold_rs2 <= 32'd0;
            perf_bypass_hold_alu <= 32'd0;
            perf_bypass_hold_mul <= 32'd0;
            perf_bypass_hold_load <= 32'd0;
            perf_bypass_hold_csr <= 32'd0;
            perf_bypass_hold_other <= 32'd0;
            perf_lsu_direct_rs1 <= 32'd0;
            perf_lsu_direct_rs2 <= 32'd0;
            perf_raw_relay_consumer_alu <= 32'd0;
            perf_raw_relay_consumer_bjp <= 32'd0;
            perf_raw_relay_consumer_mul <= 32'd0;
            perf_raw_relay_consumer_div <= 32'd0;
            perf_raw_relay_consumer_csr <= 32'd0;
            perf_raw_relay_consumer_mem_store <= 32'd0;
            perf_lsu_bypass_consumer_alu <= 32'd0;
            perf_lsu_bypass_consumer_bjp <= 32'd0;
            perf_lsu_bypass_consumer_store <= 32'd0;
            perf_lsu_bypass_consumer_other <= 32'd0;
            perf_alu_raw_blocked <= 32'd0;
            perf_alu_raw_qstall <= 32'd0;
            perf_alu_raw_exu_bypass <= 32'd0;
            perf_alu_raw_direct_bypass <= 32'd0;
            perf_alu_raw_bypass_hold <= 32'd0;
            perf_alu_to_alu_blocked <= 32'd0;
            perf_alu_to_alu_qstall <= 32'd0;
            perf_alu_to_alu_bypass <= 32'd0;
            perf_alu_raw_blocked_mem <= 32'd0;
            perf_alu_raw_blocked_mul <= 32'd0;
            perf_alu_raw_blocked_bjp <= 32'd0;
            perf_alu_raw_blocked_other <= 32'd0;
            perf_alu_raw_blocked_hold_miss <= 32'd0;
            perf_current_raw_alu <= 32'd0;
            perf_current_raw_mul <= 32'd0;
            perf_current_raw_div <= 32'd0;
            perf_current_raw_load <= 32'd0;
            perf_current_raw_csr <= 32'd0;
            perf_current_raw_other <= 32'd0;
            perf_qstall_raw_alu <= 32'd0;
            perf_qstall_raw_mul <= 32'd0;
            perf_qstall_raw_div <= 32'd0;
            perf_qstall_raw_load <= 32'd0;
            perf_qstall_raw_csr <= 32'd0;
            perf_qstall_raw_other <= 32'd0;
            perf_capture_raw_alu <= 32'd0;
            perf_capture_raw_mul <= 32'd0;
            perf_capture_raw_div <= 32'd0;
            perf_capture_raw_load <= 32'd0;
            perf_capture_raw_csr <= 32'd0;
            perf_capture_raw_other <= 32'd0;
            perf_load_raw_qstall_alu <= 32'd0;
            perf_load_raw_qstall_mem <= 32'd0;
            perf_load_raw_qstall_mul <= 32'd0;
            perf_load_raw_qstall_bjp <= 32'd0;
            perf_load_raw_qstall_csr <= 32'd0;
            perf_load_raw_qstall_other <= 32'd0;
            perf_load_raw_qstall_nonqueue <= 32'd0;
            perf_load_raw_qstall_waitfull <= 32'd0;
            perf_load_raw_qstall_bywait <= 32'd0;
            perf_load_raw_nonqueue_mem_load <= 32'd0;
            perf_load_raw_nonqueue_mem_store <= 32'd0;
            perf_load_raw_nonqueue_barrier <= 32'd0;
            perf_load_raw_nonqueue_waw_wait <= 32'd0;
            perf_load_raw_nonqueue_waw_hdu <= 32'd0;
            perf_load_raw_nonqueue_struct <= 32'd0;
            perf_load_raw_nonqueue_store_block <= 32'd0;
            perf_load_raw_nonqueue_dep_wait <= 32'd0;
            perf_load_raw_nonqueue_other <= 32'd0;
            perf_load_raw_nonqueue_chain_hit <= 32'd0;
            perf_load_raw_nonqueue_rd_eq_rs1 <= 32'd0;
            perf_load_raw_nonqueue_rd_eq_rs2 <= 32'd0;
            perf_load_raw_nonqueue_rs1_dep_wait <= 32'd0;
            perf_load_raw_nonqueue_rs2_dep_wait <= 32'd0;
            perf_load_raw_nonqueue_rs1_dep_wait2 <= 32'd0;
            perf_load_raw_nonqueue_rs2_dep_wait2 <= 32'd0;
            perf_load_raw_nonqueue_raw_blocked <= 32'd0;
            perf_load_raw_nonqueue_dep_any <= 32'd0;
            perf_load_raw_nonqueue_no_dep_any <= 32'd0;
            perf_load_raw_nonqueue_waw_wait1 <= 32'd0;
            perf_load_raw_nonqueue_waw_wait2 <= 32'd0;
            perf_load_raw_nonqueue_regwe <= 32'd0;
            perf_load_raw_nonqueue_rs1_re <= 32'd0;
            perf_load_raw_nonqueue_rs2_re <= 32'd0;
            perf_capture_load_alu <= 32'd0;
            perf_capture_load_mem <= 32'd0;
            perf_capture_load_mul <= 32'd0;
            perf_capture_load_bjp <= 32'd0;
            perf_capture_load_csr <= 32'd0;
            perf_capture_load_other <= 32'd0;
            perf_issue_mul_alu_bypass <= 32'd0;
            perf_capture_mul_alu_bypass <= 32'd0;
            perf_issue_mul_direct_bypass <= 32'd0;
            perf_issue_mul_wait_bypass <= 32'd0;
            perf_wait_rs1_not_ready <= 32'd0;
            perf_wait_rs2_not_ready <= 32'd0;
            perf_wait_barrier <= 32'd0;
            perf_wait_dep_alu <= 32'd0;
            perf_wait_dep_mul <= 32'd0;
            perf_wait_dep_div <= 32'd0;
            perf_wait_dep_load <= 32'd0;
            perf_wait_dep_csr <= 32'd0;
            perf_wait_dep_other <= 32'd0;
            perf_pending_load_bjp_wait <= 32'd0;
            perf_pending_load_bjp_cur_valid <= 32'd0;
            perf_pending_load_bjp_cur_alu <= 32'd0;
            perf_pending_load_bjp_cur_mem <= 32'd0;
            perf_pending_load_bjp_cur_bjp <= 32'd0;
            perf_pending_load_bjp_cur_other <= 32'd0;
            perf_pending_load_bjp_alu_safe <= 32'd0;
            perf_pending_load_bjp_alu_regwe <= 32'd0;
            perf_pending_load_bjp_alu_order_only <= 32'd0;
            perf_pending_load_bjp_alu_raw <= 32'd0;
            perf_pending_load_bjp_alu_waw <= 32'd0;
            perf_pending_load_bjp_alu_depwait <= 32'd0;
            perf_pending_load_bjp_alu_struct <= 32'd0;
            perf_lane1_pair_opp <= 32'd0;
            perf_lane1_pair_accept <= 32'd0;
            perf_lane1_pair_opp_alu <= 32'd0;
            perf_lane1_pair_opp_mem <= 32'd0;
            perf_lane1_pair_opp_mul <= 32'd0;
            perf_lane1_pair_rej_lane0_nonalu <= 32'd0;
            perf_lane1_pair_rej_unsupported <= 32'd0;
            perf_lane1_pair_rej_nonseq <= 32'd0;
            perf_lane1_pair_rej_wait_order <= 32'd0;
            perf_lane1_pair_rej_fifo <= 32'd0;
            perf_lane1_pair_rej_raw <= 32'd0;
            perf_lane1_pair_rej_raw_alu <= 32'd0;
            perf_lane1_pair_rej_raw_mem <= 32'd0;
            perf_lane1_pair_rej_raw_mul <= 32'd0;
            perf_lane1_pair_rej_raw_bjp <= 32'd0;
            perf_lane1_pair_rej_raw_other <= 32'd0;
            perf_lane1_pair_rej_waw <= 32'd0;
            perf_lane1_pair_rej_dep_lane0 <= 32'd0;
            perf_lane1_dep_lane0_alu <= 32'd0;
            perf_lane1_dep_lane0_mem <= 32'd0;
            perf_lane1_dep_lane0_mul <= 32'd0;
            perf_lane1_dep_lane0_bjp <= 32'd0;
            perf_lane1_dep_lane0_other <= 32'd0;
            perf_lane1_dep_lane0_prod_alu <= 32'd0;
            perf_lane1_dep_lane0_prod_load <= 32'd0;
            perf_lane1_dep_lane0_prod_store <= 32'd0;
            perf_lane1_dep_lane0_prod_mul <= 32'd0;
            perf_lane1_dep_lane0_prod_bjp <= 32'd0;
            perf_lane1_dep_lane0_prod_other <= 32'd0;
	            perf_lane1_pair_rej_waw_lane0 <= 32'd0;
	            perf_lane1_pair_rej_mem_busy <= 32'd0;
	            perf_lane1_pair_rej_other <= 32'd0;
	            perf_lane1_rej_lane0_bjp <= 32'd0;
	            perf_lane1_rej_lane0_store <= 32'd0;
	            perf_lane1_rej_lane0_load <= 32'd0;
	            perf_lane1_rej_lane0_mul <= 32'd0;
	            perf_lane1_rej_lane0_div <= 32'd0;
	            perf_lane1_rej_lane0_csr <= 32'd0;
	            perf_lane1_rej_lane0_sys <= 32'd0;
	            perf_lane1_rej_lane0_other <= 32'd0;
	            perf_lane1_rej_unsupported_bjp <= 32'd0;
	            perf_lane1_rej_unsupported_div <= 32'd0;
	            perf_lane1_rej_unsupported_csr <= 32'd0;
            perf_lane1_rej_unsupported_sys <= 32'd0;
            perf_lane1_rej_unsupported_amo <= 32'd0;
            perf_lane1_rej_unsupported_other <= 32'd0;
            perf_lane1_waitcap_no_lock_opp <= 32'd0;
            perf_lane1_waitcap_block_lock <= 32'd0;
            perf_lane1_waitcap_accept <= 32'd0;
            perf_lane1_waitcap_lock_alu <= 32'd0;
            perf_lane1_waitcap_lock_mem <= 32'd0;
            perf_lane1_waitcap_lock_mul <= 32'd0;
            perf_lane1_waitcap_lock_bjp <= 32'd0;
            perf_lane1_waitcap_lock_other <= 32'd0;
            perf_lane1_waitcap_lock_dep_lane0 <= 32'd0;
            perf_lane1_waitcap_lock_dep_hdu <= 32'd0;
            perf_current_side_pair_opp <= 32'd0;
	            perf_current_side_pair_accept <= 32'd0;
	            perf_current_side_pair_rej_unsupported <= 32'd0;
	            perf_current_side_pair_rej_fifo <= 32'd0;
	            perf_current_side_pair_rej_cant_issue <= 32'd0;
	            perf_current_side_cant_raw <= 32'd0;
	            perf_current_side_cant_dep_wait <= 32'd0;
	            perf_current_side_cant_waw_wait <= 32'd0;
	            perf_current_side_cant_bywait <= 32'd0;
	            perf_current_side_cant_struct <= 32'd0;
	            perf_current_side_cant_wait_order <= 32'd0;
	            perf_current_side_cant_waw_hdu <= 32'd0;
	            perf_current_side_cant_barrier_hdu <= 32'd0;
	            perf_current_side_cant_ctrl_barrier <= 32'd0;
	            perf_current_side_cant_other <= 32'd0;
	            perf_current_side_pair_rej_scoreboard_raw <= 32'd0;
	            perf_current_side_pair_rej_mem_busy <= 32'd0;
	            perf_current_side_pair_rej_other <= 32'd0;
	            perf_current_side_rej_wait_bjp <= 32'd0;
	            perf_current_side_rej_wait_load <= 32'd0;
	            perf_current_side_rej_wait_store <= 32'd0;
	            perf_current_side_rej_wait_mul <= 32'd0;
	            perf_current_side_rej_wait_div <= 32'd0;
	            perf_current_side_rej_wait_csr <= 32'd0;
	            perf_current_side_rej_wait_sys <= 32'd0;
	            perf_current_side_rej_wait_other <= 32'd0;
	            perf_current_side_rej_current_bjp <= 32'd0;
	            perf_current_side_rej_current_div <= 32'd0;
	            perf_current_side_rej_current_csr <= 32'd0;
	            perf_current_side_rej_current_sys <= 32'd0;
	            perf_current_side_rej_current_amo <= 32'd0;
	            perf_current_side_rej_current_other <= 32'd0;
	            perf_wait_bjp_side_opp <= 32'd0;
	            perf_wait_bjp_side_accept <= 32'd0;
	            perf_wait_bjp_side_cur_alu <= 32'd0;
	            perf_wait_bjp_side_alu_safe <= 32'd0;
	            perf_wait_bjp_side_pred <= 32'd0;
	            perf_wait_bjp_side_unpred <= 32'd0;
	            perf_wait_bjp_side_rej_unsupported <= 32'd0;
	            perf_wait_bjp_side_rej_fifo <= 32'd0;
	            perf_wait_bjp_side_rej_cant_issue <= 32'd0;
	            perf_wait_bjp_side_rej_scoreboard <= 32'd0;
	            perf_wait_bjp_side_rej_mem_busy <= 32'd0;
	            perf_wait_bjp_side_rej_other <= 32'd0;
	            perf_wait_load_side_opp <= 32'd0;
	            perf_wait_load_side_accept <= 32'd0;
	            perf_wait_load_side_cur_alu <= 32'd0;
	            perf_wait_load_side_alu_safe <= 32'd0;
	            perf_wait_load_side_rej_unsupported <= 32'd0;
	            perf_wait_load_side_rej_fifo <= 32'd0;
		            perf_wait_load_side_rej_cant_issue <= 32'd0;
		            perf_wait_load_side_rej_scoreboard <= 32'd0;
		            perf_wait_load_side_rej_mem_busy <= 32'd0;
		            perf_wait_load_side_rej_other <= 32'd0;
            perf_wait2_alu_side_opp <= 32'd0;
            perf_wait2_alu_side_ready <= 32'd0;
            perf_wait2_alu_side_safe <= 32'd0;
            perf_wait2_alu_side_rej_not_alu <= 32'd0;
            perf_wait2_alu_side_rej_not_ready <= 32'd0;
            perf_wait2_alu_side_rej_waw <= 32'd0;
            perf_wait2_alu_side_type_bjp <= 32'd0;
            perf_wait2_alu_side_type_store <= 32'd0;
            perf_wait2_alu_side_type_load <= 32'd0;
            perf_wait2_alu_side_type_mul <= 32'd0;
            perf_wait2_alu_side_type_div <= 32'd0;
            perf_wait2_alu_side_type_csr <= 32'd0;
            perf_wait2_alu_side_type_sys <= 32'd0;
            perf_wait2_alu_side_type_other <= 32'd0;
            perf_dp_uop0_valid <= 32'd0;
            perf_dp_uop1_valid <= 32'd0;
            perf_dp_enq0 <= 32'd0;
            perf_dp_enq1 <= 32'd0;
            perf_dp_drop0 <= 32'd0;
            perf_dp_drop1 <= 32'd0;
            perf_dp_issue0 <= 32'd0;
            perf_dp_issue1 <= 32'd0;
            perf_dp_commit0 <= 32'd0;
            perf_dp_commit1 <= 32'd0;
            perf_dp_stall <= 32'd0;
            perf_dp_pair_blocked <= 32'd0;
            perf_dp_rob_full <= 32'd0;
            perf_dp_iq_full <= 32'd0;
            perf_dp_lq_full <= 32'd0;
            perf_dp_sq_full <= 32'd0;
            perf_dp_br_full <= 32'd0;
            perf_dp_rob_max <= 32'd0;
            perf_dp_iq_max <= 32'd0;
            perf_dp_lq_max <= 32'd0;
            perf_dp_sq_max <= 32'd0;
            perf_dp_br_max <= 32'd0;
		        end else begin
            if (dp_uop0_valid[0]) perf_dp_uop0_valid <= perf_dp_uop0_valid + 32'd1;
            if (dp_uop1_valid[0]) perf_dp_uop1_valid <= perf_dp_uop1_valid + 32'd1;
            if (dp_uop0_enq_fire[0]) perf_dp_enq0 <= perf_dp_enq0 + 32'd1;
            if (dp_uop1_enq_fire[0]) perf_dp_enq1 <= perf_dp_enq1 + 32'd1;
            if (dp_uop0_valid[0] && !dp_uop0_enq_fire[0]) begin
                perf_dp_drop0 <= perf_dp_drop0 + 32'd1;
            end
            if (dp_uop1_valid[0] && !dp_uop1_enq_fire[0]) begin
                perf_dp_drop1 <= perf_dp_drop1 + 32'd1;
            end
            if (dp_issue0_valid[0]) perf_dp_issue0 <= perf_dp_issue0 + 32'd1;
            if (dp_issue1_valid[0]) perf_dp_issue1 <= perf_dp_issue1 + 32'd1;
            if (dp_commit0_valid[0]) perf_dp_commit0 <= perf_dp_commit0 + 32'd1;
            if (dp_commit1_valid[0]) perf_dp_commit1 <= perf_dp_commit1 + 32'd1;
            if (dp_dispatch_stall[0]) perf_dp_stall <= perf_dp_stall + 32'd1;
            if (dp_pair_blocked[0]) begin
                perf_dp_pair_blocked <= perf_dp_pair_blocked + 32'd1;
            end
            if (dp_rob_full[0]) perf_dp_rob_full <= perf_dp_rob_full + 32'd1;
            if (dp_iq_full[0]) perf_dp_iq_full <= perf_dp_iq_full + 32'd1;
            if (dp_lq_full[0]) perf_dp_lq_full <= perf_dp_lq_full + 32'd1;
            if (dp_sq_full[0]) perf_dp_sq_full <= perf_dp_sq_full + 32'd1;
            if (dp_branch_ckpt_full[0]) perf_dp_br_full <= perf_dp_br_full + 32'd1;
            if (dp_rob_used[31:0] > perf_dp_rob_max) begin
                perf_dp_rob_max <= dp_rob_used[31:0];
            end
            if (dp_iq_used[31:0] > perf_dp_iq_max) begin
                perf_dp_iq_max <= dp_iq_used[31:0];
            end
            if (dp_lq_used[31:0] > perf_dp_lq_max) begin
                perf_dp_lq_max <= dp_lq_used[31:0];
            end
            if (dp_sq_used[31:0] > perf_dp_sq_max) begin
                perf_dp_sq_max <= dp_sq_used[31:0];
            end
            if (dp_branch_ckpt_used[31:0] > perf_dp_br_max) begin
                perf_dp_br_max <= dp_branch_ckpt_used[31:0];
            end
	            if (issue_accept && issue_from_current) perf_issue_current <= perf_issue_current + 32'd1;
            if (issue_accept && issue_from_wait) perf_issue_wait <= perf_issue_wait + 32'd1;
            if (capture_current_pre && !dispatch_blocked) perf_capture_current <= perf_capture_current + 32'd1;
            if (queue_stall) perf_queue_stall <= perf_queue_stall + 32'd1;
            if (current_raw_blocked) perf_raw_blocked <= perf_raw_blocked + 32'd1;
            if (current_waw_blocked) perf_waw_blocked <= perf_waw_blocked + 32'd1;
            if (current_barrier_blocked) perf_barrier_blocked <= perf_barrier_blocked + 32'd1;
            if (current_struct_blocked) perf_struct_blocked <= perf_struct_blocked + 32'd1;
            if (current_blocked_by_wait) perf_blocked_by_wait <= perf_blocked_by_wait + 32'd1;
            if (wait_valid && !wait_ready) perf_wait_not_ready <= perf_wait_not_ready + 32'd1;
            if (hdu_busy) perf_hdu_busy <= perf_hdu_busy + 32'd1;
            if (hdu_non_alu_busy) perf_hdu_non_alu_busy <= perf_hdu_non_alu_busy + 32'd1;
            if (perf_lane1_waitcap_no_lock_now) begin
                perf_lane1_waitcap_no_lock_opp <=
                    perf_lane1_waitcap_no_lock_opp + 32'd1;
            end
            if (lane1_wait_capture_accept[0]) begin
                perf_lane1_waitcap_accept <=
                    perf_lane1_waitcap_accept + 32'd1;
            end
            if (perf_lane1_waitcap_block_lock_now) begin
                perf_lane1_waitcap_block_lock <=
                    perf_lane1_waitcap_block_lock + 32'd1;
                if (lane1_is_alu_inst[0]) begin
                    perf_lane1_waitcap_lock_alu <=
                        perf_lane1_waitcap_lock_alu + 32'd1;
                end else if (lane1_is_plain_mem_inst[0]) begin
                    perf_lane1_waitcap_lock_mem <=
                        perf_lane1_waitcap_lock_mem + 32'd1;
                end else if (lane1_is_mul_inst[0]) begin
                    perf_lane1_waitcap_lock_mul <=
                        perf_lane1_waitcap_lock_mul + 32'd1;
                end else if (lane1_is_bjp_inst_dbg) begin
                    perf_lane1_waitcap_lock_bjp <=
                        perf_lane1_waitcap_lock_bjp + 32'd1;
                end else begin
                    perf_lane1_waitcap_lock_other <=
                        perf_lane1_waitcap_lock_other + 32'd1;
                end
                if (lane1_dep_lane0_any) begin
                    perf_lane1_waitcap_lock_dep_lane0 <=
                        perf_lane1_waitcap_lock_dep_lane0 + 32'd1;
                end
                if (hdu_lane1_raw_hazard[0]) begin
                    perf_lane1_waitcap_lock_dep_hdu <=
                        perf_lane1_waitcap_lock_dep_hdu + 32'd1;
                end
            end
            if (perf_lane1_pair_opp_now) begin
                perf_lane1_pair_opp <= perf_lane1_pair_opp + 32'd1;
                if (lane1_is_alu_inst) perf_lane1_pair_opp_alu <= perf_lane1_pair_opp_alu + 32'd1;
                if (lane1_is_plain_mem_inst) perf_lane1_pair_opp_mem <= perf_lane1_pair_opp_mem + 32'd1;
                if (lane1_is_mul_inst) perf_lane1_pair_opp_mul <= perf_lane1_pair_opp_mul + 32'd1;
                if (lane1_pair_pre) begin
                    perf_lane1_pair_accept <= perf_lane1_pair_accept + 32'd1;
	                end else if (!lane1_primary_pair_supported) begin
	                    perf_lane1_pair_rej_lane0_nonalu <=
	                        perf_lane1_pair_rej_lane0_nonalu + 32'd1;
	                    if (current_is_bjp_inst) begin
	                        perf_lane1_rej_lane0_bjp <=
	                            perf_lane1_rej_lane0_bjp + 32'd1;
	                    end else if (current_is_store) begin
	                        perf_lane1_rej_lane0_store <=
	                            perf_lane1_rej_lane0_store + 32'd1;
	                    end else if (current_is_load) begin
	                        perf_lane1_rej_lane0_load <=
	                            perf_lane1_rej_lane0_load + 32'd1;
	                    end else if (current_is_mul_inst) begin
	                        perf_lane1_rej_lane0_mul <=
	                            perf_lane1_rej_lane0_mul + 32'd1;
	                    end else if (current_is_div_inst_dbg) begin
	                        perf_lane1_rej_lane0_div <=
	                            perf_lane1_rej_lane0_div + 32'd1;
	                    end else if (current_grp == `DECINFO_GRP_CSR) begin
	                        perf_lane1_rej_lane0_csr <=
	                            perf_lane1_rej_lane0_csr + 32'd1;
	                    end else if (current_grp == `DECINFO_GRP_SYS) begin
	                        perf_lane1_rej_lane0_sys <=
	                            perf_lane1_rej_lane0_sys + 32'd1;
	                    end else begin
	                        perf_lane1_rej_lane0_other <=
	                            perf_lane1_rej_lane0_other + 32'd1;
	                    end
	                end else if (!lane1_pair_supported) begin
	                    perf_lane1_pair_rej_unsupported <=
	                        perf_lane1_pair_rej_unsupported + 32'd1;
	                    if (lane1_is_bjp_inst_dbg) begin
	                        perf_lane1_rej_unsupported_bjp <=
	                            perf_lane1_rej_unsupported_bjp + 32'd1;
	                    end else if (lane1_is_div_inst_dbg) begin
	                        perf_lane1_rej_unsupported_div <=
	                            perf_lane1_rej_unsupported_div + 32'd1;
	                    end else if (lane1_grp == `DECINFO_GRP_CSR) begin
	                        perf_lane1_rej_unsupported_csr <=
	                            perf_lane1_rej_unsupported_csr + 32'd1;
	                    end else if (lane1_grp == `DECINFO_GRP_SYS) begin
	                        perf_lane1_rej_unsupported_sys <=
	                            perf_lane1_rej_unsupported_sys + 32'd1;
	                    end else if (lane1_is_amo_mem_dbg) begin
	                        perf_lane1_rej_unsupported_amo <=
	                            perf_lane1_rej_unsupported_amo + 32'd1;
	                    end else begin
	                        perf_lane1_rej_unsupported_other <=
	                            perf_lane1_rej_unsupported_other + 32'd1;
	                    end
                end else if (!lane1_sequential_pc) begin
                    perf_lane1_pair_rej_nonseq <=
                        perf_lane1_pair_rej_nonseq + 32'd1;
                end else if (!lane1_pair_wait_safe) begin
                    perf_lane1_pair_rej_wait_order <=
                        perf_lane1_pair_rej_wait_order + 32'd1;
                end else if (!hdu_fifo_two_free) begin
                    perf_lane1_pair_rej_fifo <=
                        perf_lane1_pair_rej_fifo + 32'd1;
                end else if (hdu_lane1_raw_hazard) begin
                    perf_lane1_pair_rej_raw <=
                        perf_lane1_pair_rej_raw + 32'd1;
                    if (lane1_is_alu_inst) begin
                        perf_lane1_pair_rej_raw_alu <=
                            perf_lane1_pair_rej_raw_alu + 32'd1;
                    end else if (lane1_is_plain_mem_inst) begin
                        perf_lane1_pair_rej_raw_mem <=
                            perf_lane1_pair_rej_raw_mem + 32'd1;
                    end else if (lane1_is_mul_inst) begin
                        perf_lane1_pair_rej_raw_mul <=
                            perf_lane1_pair_rej_raw_mul + 32'd1;
                    end else if (lane1_is_bjp_inst_dbg) begin
                        perf_lane1_pair_rej_raw_bjp <=
                            perf_lane1_pair_rej_raw_bjp + 32'd1;
                    end else begin
                        perf_lane1_pair_rej_raw_other <=
                            perf_lane1_pair_rej_raw_other + 32'd1;
                    end
                end else if (hdu_lane1_waw_hazard) begin
                    perf_lane1_pair_rej_waw <=
                        perf_lane1_pair_rej_waw + 32'd1;
                end else if (lane1_dep_lane0_any) begin
                    perf_lane1_pair_rej_dep_lane0 <=
                        perf_lane1_pair_rej_dep_lane0 + 32'd1;
                    if (lane1_is_alu_inst) begin
                        perf_lane1_dep_lane0_alu <=
                            perf_lane1_dep_lane0_alu + 32'd1;
                    end else if (lane1_is_plain_mem_inst) begin
                        perf_lane1_dep_lane0_mem <=
                            perf_lane1_dep_lane0_mem + 32'd1;
                    end else if (lane1_is_mul_inst) begin
                        perf_lane1_dep_lane0_mul <=
                            perf_lane1_dep_lane0_mul + 32'd1;
                    end else if (lane1_is_bjp_inst_dbg) begin
                        perf_lane1_dep_lane0_bjp <=
                            perf_lane1_dep_lane0_bjp + 32'd1;
                    end else begin
                        perf_lane1_dep_lane0_other <=
                            perf_lane1_dep_lane0_other + 32'd1;
                    end
                    if (issue_data_op_alu) begin
                        perf_lane1_dep_lane0_prod_alu <=
                            perf_lane1_dep_lane0_prod_alu + 32'd1;
                    end else if (issue_data_is_load) begin
                        perf_lane1_dep_lane0_prod_load <=
                            perf_lane1_dep_lane0_prod_load + 32'd1;
                    end else if (issue_data_is_store) begin
                        perf_lane1_dep_lane0_prod_store <=
                            perf_lane1_dep_lane0_prod_store + 32'd1;
                    end else if (issue_data_req_mul) begin
                        perf_lane1_dep_lane0_prod_mul <=
                            perf_lane1_dep_lane0_prod_mul + 32'd1;
                    end else if (issue_data_op_bjp) begin
                        perf_lane1_dep_lane0_prod_bjp <=
                            perf_lane1_dep_lane0_prod_bjp + 32'd1;
                    end else begin
                        perf_lane1_dep_lane0_prod_other <=
                            perf_lane1_dep_lane0_prod_other + 32'd1;
                    end
                end else if (lane1_waw_lane0) begin
                    perf_lane1_pair_rej_waw_lane0 <=
                        perf_lane1_pair_rej_waw_lane0 + 32'd1;
                end else if (lane1_is_plain_mem_inst && hdu_non_alu_busy) begin
                    perf_lane1_pair_rej_mem_busy <=
                        perf_lane1_pair_rej_mem_busy + 32'd1;
                end else begin
                    perf_lane1_pair_rej_other <=
                        perf_lane1_pair_rej_other + 32'd1;
                end
            end
            if (perf_current_side_pair_opp_now) begin
                perf_current_side_pair_opp <=
                    perf_current_side_pair_opp + 32'd1;
                if (current_side_pair_pre) begin
                    perf_current_side_pair_accept <=
                        perf_current_side_pair_accept + 32'd1;
	                end else if (!current_side_primary_pair_supported ||
	                             !current_side_pair_supported) begin
	                    perf_current_side_pair_rej_unsupported <=
	                        perf_current_side_pair_rej_unsupported + 32'd1;
	                    if (!current_side_primary_pair_supported) begin
	                        if (wait_is_bjp_inst) begin
	                            perf_current_side_rej_wait_bjp <=
	                                perf_current_side_rej_wait_bjp + 32'd1;
	                        end else if (wait_is_load) begin
	                            perf_current_side_rej_wait_load <=
	                                perf_current_side_rej_wait_load + 32'd1;
	                        end else if (wait_is_store) begin
	                            perf_current_side_rej_wait_store <=
	                                perf_current_side_rej_wait_store + 32'd1;
	                        end else if (wait_is_mul_inst) begin
	                            perf_current_side_rej_wait_mul <=
	                                perf_current_side_rej_wait_mul + 32'd1;
	                        end else if (wait_is_div_inst) begin
	                            perf_current_side_rej_wait_div <=
	                                perf_current_side_rej_wait_div + 32'd1;
	                        end else if (wait_grp == `DECINFO_GRP_CSR) begin
	                            perf_current_side_rej_wait_csr <=
	                                perf_current_side_rej_wait_csr + 32'd1;
	                        end else if (wait_grp == `DECINFO_GRP_SYS) begin
	                            perf_current_side_rej_wait_sys <=
	                                perf_current_side_rej_wait_sys + 32'd1;
	                        end else begin
	                            perf_current_side_rej_wait_other <=
	                                perf_current_side_rej_wait_other + 32'd1;
	                        end
	                    end
	                    if (!current_side_pair_supported) begin
	                        if (current_is_bjp_inst) begin
	                            perf_current_side_rej_current_bjp <=
	                                perf_current_side_rej_current_bjp + 32'd1;
	                        end else if (current_is_div_inst_dbg) begin
	                            perf_current_side_rej_current_div <=
	                                perf_current_side_rej_current_div + 32'd1;
	                        end else if (current_grp == `DECINFO_GRP_CSR) begin
	                            perf_current_side_rej_current_csr <=
	                                perf_current_side_rej_current_csr + 32'd1;
	                        end else if (current_grp == `DECINFO_GRP_SYS) begin
	                            perf_current_side_rej_current_sys <=
	                                perf_current_side_rej_current_sys + 32'd1;
	                        end else if (current_is_mem_inst &&
	                                 !current_is_plain_mem_inst) begin
	                            perf_current_side_rej_current_amo <=
	                                perf_current_side_rej_current_amo + 32'd1;
	                        end else begin
	                            perf_current_side_rej_current_other <=
	                                perf_current_side_rej_current_other + 32'd1;
	                        end
	                    end
                end else if (!hdu_fifo_two_free) begin
                    perf_current_side_pair_rej_fifo <=
                        perf_current_side_pair_rej_fifo + 32'd1;
                end else if (!current_can_issue) begin
                    perf_current_side_pair_rej_cant_issue <=
                        perf_current_side_pair_rej_cant_issue + 32'd1;
                    if (current_raw_blocked) begin
                        perf_current_side_cant_raw <=
                            perf_current_side_cant_raw + 32'd1;
                    end
                    if (current_dep_any_wait_queue) begin
                        perf_current_side_cant_dep_wait <=
                            perf_current_side_cant_dep_wait + 32'd1;
                    end
                    if (current_waw_any_wait_queue) begin
                        perf_current_side_cant_waw_wait <=
                            perf_current_side_cant_waw_wait + 32'd1;
                    end
                    if (current_blocked_by_wait) begin
                        perf_current_side_cant_bywait <=
                            perf_current_side_cant_bywait + 32'd1;
                    end
                    if (current_struct_blocked) begin
                        perf_current_side_cant_struct <=
                            perf_current_side_cant_struct + 32'd1;
                    end
                    if (perf_current_side_wait_order_block) begin
                        perf_current_side_cant_wait_order <=
                            perf_current_side_cant_wait_order + 32'd1;
                    end
                    if (current_waw_blocked) begin
                        perf_current_side_cant_waw_hdu <=
                            perf_current_side_cant_waw_hdu + 32'd1;
                    end
                    if (current_barrier_blocked) begin
                        perf_current_side_cant_barrier_hdu <=
                            perf_current_side_cant_barrier_hdu + 32'd1;
                    end
                    if (control_barrier_busy_q) begin
                        perf_current_side_cant_ctrl_barrier <=
                            perf_current_side_cant_ctrl_barrier + 32'd1;
                    end
                    if (!current_raw_blocked && !current_dep_any_wait_queue &&
                        !current_waw_any_wait_queue && !current_blocked_by_wait &&
                        !current_struct_blocked &&
                        !perf_current_side_wait_order_block &&
                        !current_waw_blocked && !current_barrier_blocked &&
                        !control_barrier_busy_q) begin
                        perf_current_side_cant_other <=
                            perf_current_side_cant_other + 32'd1;
                    end
                end else if (!current_side_no_scoreboard_raw) begin
                    perf_current_side_pair_rej_scoreboard_raw <=
                        perf_current_side_pair_rej_scoreboard_raw + 32'd1;
                end else if (current_is_plain_mem_inst && hdu_non_alu_busy) begin
                    perf_current_side_pair_rej_mem_busy <=
                        perf_current_side_pair_rej_mem_busy + 32'd1;
	                end else begin
	                    perf_current_side_pair_rej_other <=
	                        perf_current_side_pair_rej_other + 32'd1;
	                end
	            end
	        if (perf_wait_bjp_side_opp_now) begin
	            perf_wait_bjp_side_opp <= perf_wait_bjp_side_opp + 32'd1;
	                if (current_side_pair_pre) begin
	                    perf_wait_bjp_side_accept <=
	                        perf_wait_bjp_side_accept + 32'd1;
	                end
	                if (current_is_alu_inst) begin
	                    perf_wait_bjp_side_cur_alu <=
	                        perf_wait_bjp_side_cur_alu + 32'd1;
	                end
	                if (perf_wait_bjp_side_alu_safe_now) begin
	                    perf_wait_bjp_side_alu_safe <=
	                        perf_wait_bjp_side_alu_safe + 32'd1;
	                end
	                if (wait_is_pred_branch) begin
	                    perf_wait_bjp_side_pred <=
	                        perf_wait_bjp_side_pred + 32'd1;
	                end else begin
	                    perf_wait_bjp_side_unpred <=
	                        perf_wait_bjp_side_unpred + 32'd1;
	                end
	                if (!current_side_pair_pre) begin
	                    if (!current_side_primary_pair_supported ||
	                        !current_side_pair_supported) begin
	                        perf_wait_bjp_side_rej_unsupported <=
	                            perf_wait_bjp_side_rej_unsupported + 32'd1;
	                    end else if (!hdu_fifo_two_free) begin
	                        perf_wait_bjp_side_rej_fifo <=
	                            perf_wait_bjp_side_rej_fifo + 32'd1;
	                    end else if (!current_side_can_issue) begin
	                        perf_wait_bjp_side_rej_cant_issue <=
	                            perf_wait_bjp_side_rej_cant_issue + 32'd1;
	                    end else if (!current_side_scoreboard_ready) begin
	                        perf_wait_bjp_side_rej_scoreboard <=
	                            perf_wait_bjp_side_rej_scoreboard + 32'd1;
	                    end else if (current_is_plain_mem_inst && hdu_non_alu_busy) begin
	                        perf_wait_bjp_side_rej_mem_busy <=
	                            perf_wait_bjp_side_rej_mem_busy + 32'd1;
	                    end else begin
	                        perf_wait_bjp_side_rej_other <=
	                            perf_wait_bjp_side_rej_other + 32'd1;
	                    end
	                end
	            end
	            if (perf_wait_load_side_opp_now) begin
	                perf_wait_load_side_opp <=
	                    perf_wait_load_side_opp + 32'd1;
	                if (current_side_pair_pre) begin
	                    perf_wait_load_side_accept <=
	                        perf_wait_load_side_accept + 32'd1;
	                end
	                if (current_is_alu_inst) begin
	                    perf_wait_load_side_cur_alu <=
	                        perf_wait_load_side_cur_alu + 32'd1;
	                end
	                if (perf_wait_load_side_alu_safe_now) begin
	                    perf_wait_load_side_alu_safe <=
	                        perf_wait_load_side_alu_safe + 32'd1;
	                end
	                if (!current_side_pair_pre) begin
	                    if (!current_side_primary_pair_supported ||
	                        !current_side_pair_supported) begin
	                        perf_wait_load_side_rej_unsupported <=
	                            perf_wait_load_side_rej_unsupported + 32'd1;
	                    end else if (!hdu_fifo_two_free) begin
	                        perf_wait_load_side_rej_fifo <=
	                            perf_wait_load_side_rej_fifo + 32'd1;
	                    end else if (!current_side_can_issue) begin
	                        perf_wait_load_side_rej_cant_issue <=
	                            perf_wait_load_side_rej_cant_issue + 32'd1;
	                    end else if (!current_side_scoreboard_ready) begin
	                        perf_wait_load_side_rej_scoreboard <=
	                            perf_wait_load_side_rej_scoreboard + 32'd1;
	                    end else if (current_is_plain_mem_inst && hdu_non_alu_busy) begin
	                        perf_wait_load_side_rej_mem_busy <=
	                            perf_wait_load_side_rej_mem_busy + 32'd1;
	                    end else begin
	                        perf_wait_load_side_rej_other <=
	                            perf_wait_load_side_rej_other + 32'd1;
	                    end
	                end
	            end
            if (perf_wait2_alu_side_opp_now) begin
                perf_wait2_alu_side_opp <=
                    perf_wait2_alu_side_opp + 32'd1;
                if (wait2_is_bjp_inst[0]) begin
                    perf_wait2_alu_side_type_bjp <=
                        perf_wait2_alu_side_type_bjp + 32'd1;
                end else if (wait2_is_store[0]) begin
                    perf_wait2_alu_side_type_store <=
                        perf_wait2_alu_side_type_store + 32'd1;
                end else if (wait2_is_load[0]) begin
                    perf_wait2_alu_side_type_load <=
                        perf_wait2_alu_side_type_load + 32'd1;
                end else if (wait2_is_mul_inst[0]) begin
                    perf_wait2_alu_side_type_mul <=
                        perf_wait2_alu_side_type_mul + 32'd1;
                end else if (wait2_is_div_inst[0]) begin
                    perf_wait2_alu_side_type_div <=
                        perf_wait2_alu_side_type_div + 32'd1;
                end else if (wait2_grp == `DECINFO_GRP_CSR) begin
                    perf_wait2_alu_side_type_csr <=
                        perf_wait2_alu_side_type_csr + 32'd1;
                end else if (wait2_grp == `DECINFO_GRP_SYS) begin
                    perf_wait2_alu_side_type_sys <=
                        perf_wait2_alu_side_type_sys + 32'd1;
                end else begin
                    perf_wait2_alu_side_type_other <=
                        perf_wait2_alu_side_type_other + 32'd1;
                end
                if (perf_wait2_alu_side_ready_now) begin
                    perf_wait2_alu_side_ready <=
                        perf_wait2_alu_side_ready + 32'd1;
                end
                if (perf_wait2_alu_side_safe_now) begin
                    perf_wait2_alu_side_safe <=
                        perf_wait2_alu_side_safe + 32'd1;
                end else if (!wait2_is_alu_inst[0]) begin
                    perf_wait2_alu_side_rej_not_alu <=
                        perf_wait2_alu_side_rej_not_alu + 32'd1;
                end else if (!wait2_ready[0]) begin
                    perf_wait2_alu_side_rej_not_ready <=
                        perf_wait2_alu_side_rej_not_ready + 32'd1;
                end else if (wait2_waw_wait_queue[0]) begin
                    perf_wait2_alu_side_rej_waw <=
                        perf_wait2_alu_side_rej_waw + 32'd1;
                end
            end
	            if (issue_accept && issue_from_current && wait_valid && !wait_ready) begin
	                perf_issue_current_ooo <= perf_issue_current_ooo + 32'd1;
	            end
            if (current_inst_valid && wait_valid && !wait_ready) begin
                perf_ooo_window <= perf_ooo_window + 32'd1;
                if (wait_blocks_current_order) perf_ooo_block_order <= perf_ooo_block_order + 32'd1;
                if (current_dep_wait_queue) perf_ooo_block_dep <= perf_ooo_block_dep + 32'd1;
                if (current_waw_wait_queue) perf_ooo_block_waw <= perf_ooo_block_waw + 32'd1;
                if (current_is_barrier) perf_ooo_block_barrier <= perf_ooo_block_barrier + 32'd1;
                if (current_raw_blocked) perf_ooo_block_raw <= perf_ooo_block_raw + 32'd1;
            end
            if (queue_stall) begin
                if (current_raw_blocked) perf_qstall_raw <= perf_qstall_raw + 32'd1;
                if (current_waw_blocked) perf_qstall_waw <= perf_qstall_waw + 32'd1;
                if (current_barrier_blocked) perf_qstall_barrier <= perf_qstall_barrier + 32'd1;
                if (current_blocked_by_wait) perf_qstall_bywait <= perf_qstall_bywait + 32'd1;
                if (!current_queueable) perf_qstall_nonqueueable <= perf_qstall_nonqueueable + 32'd1;
                if (current_queueable && !wait_slot_available) perf_qstall_wait_full <= perf_qstall_wait_full + 32'd1;
                if (current_struct_blocked) perf_qstall_struct <= perf_qstall_struct + 32'd1;
                if (!current_queueable) begin
                    if (current_is_bjp_inst) begin
                        perf_qstall_nonqueue_bjp <=
                            perf_qstall_nonqueue_bjp + 32'd1;
                    end
                    if (current_is_store) begin
                        perf_qstall_nonqueue_store <=
                            perf_qstall_nonqueue_store + 32'd1;
                    end
                    if (current_is_barrier) begin
                        perf_qstall_nonqueue_barrier <=
                            perf_qstall_nonqueue_barrier + 32'd1;
                    end
                    if (current_waw_any_wait_queue) begin
                        perf_qstall_nonqueue_waw_wait <=
                            perf_qstall_nonqueue_waw_wait + 32'd1;
                    end
                    if (hdu_waw_hazard) begin
                        perf_qstall_nonqueue_waw_hdu <=
                            perf_qstall_nonqueue_waw_hdu + 32'd1;
                    end
                    if (current_dep_any_wait_queue) begin
                        perf_qstall_nonqueue_dep_wait <=
                            perf_qstall_nonqueue_dep_wait + 32'd1;
                    end
                    if (current_struct_blocked) begin
                        perf_qstall_nonqueue_struct <=
                            perf_qstall_nonqueue_struct + 32'd1;
                    end
                    if (!current_is_barrier && !current_waw_any_wait_queue &&
                        !hdu_waw_hazard && !current_dep_any_wait_queue &&
                        !current_struct_blocked) begin
                        perf_qstall_nonqueue_other <=
                            perf_qstall_nonqueue_other + 32'd1;
                    end
                end
            end
            if (current_blocked_by_wait) begin
                if (wait_blocks_current_order) perf_bywait_order <= perf_bywait_order + 32'd1;
                if (current_is_barrier) perf_bywait_current_barrier <= perf_bywait_current_barrier + 32'd1;
                if (current_dep_wait_queue) perf_bywait_dep <= perf_bywait_dep + 32'd1;
                if (current_waw_wait_queue) perf_bywait_waw <= perf_bywait_waw + 32'd1;
                if (current_is_bjp_inst) perf_bywait_current_bjp <= perf_bywait_current_bjp + 32'd1;
                if (current_is_store) perf_bywait_current_store <= perf_bywait_current_store + 32'd1;
                if (current_grp == `DECINFO_GRP_CSR) perf_bywait_current_csr <= perf_bywait_current_csr + 32'd1;
                if (current_grp == `DECINFO_GRP_SYS) perf_bywait_current_sys <= perf_bywait_current_sys + 32'd1;
                if (illegal_inst_i) perf_bywait_current_illegal <= perf_bywait_current_illegal + 32'd1;
                if (perf_bjp_bywait) begin
                    if (wait_is_alu_inst) perf_bjp_bywait_wait_alu <= perf_bjp_bywait_wait_alu + 32'd1;
                    else if (wait_is_load) perf_bjp_bywait_wait_mem_load <= perf_bjp_bywait_wait_mem_load + 32'd1;
                    else if (wait_is_store) perf_bjp_bywait_wait_mem_store <= perf_bjp_bywait_wait_mem_store + 32'd1;
                    else if (wait_is_mul_inst) perf_bjp_bywait_wait_mul <= perf_bjp_bywait_wait_mul + 32'd1;
                    else if (wait_is_div_inst) perf_bjp_bywait_wait_div <= perf_bjp_bywait_wait_div + 32'd1;
                    else if (wait_is_bjp_inst) perf_bjp_bywait_wait_bjp <= perf_bjp_bywait_wait_bjp + 32'd1;
                    else if (wait_grp == `DECINFO_GRP_CSR) perf_bjp_bywait_wait_csr <= perf_bjp_bywait_wait_csr + 32'd1;
                    else if (wait_grp == `DECINFO_GRP_SYS) perf_bjp_bywait_wait_sys <= perf_bjp_bywait_wait_sys + 32'd1;
                    else perf_bjp_bywait_wait_other <= perf_bjp_bywait_wait_other + 32'd1;
                    if (perf_bjp_bywait_dep_alu_now) perf_bjp_bywait_dep_alu <= perf_bjp_bywait_dep_alu + 32'd1;
                    if (perf_bjp_bywait_dep_mul_now) perf_bjp_bywait_dep_mul <= perf_bjp_bywait_dep_mul + 32'd1;
                    if (perf_bjp_bywait_dep_div_now) perf_bjp_bywait_dep_div <= perf_bjp_bywait_dep_div + 32'd1;
                    if (perf_bjp_bywait_dep_load_now) perf_bjp_bywait_dep_load <= perf_bjp_bywait_dep_load + 32'd1;
                    if (perf_bjp_bywait_dep_csr_now) perf_bjp_bywait_dep_csr <= perf_bjp_bywait_dep_csr + 32'd1;
                    if (perf_bjp_bywait_dep_other_now) perf_bjp_bywait_dep_other <= perf_bjp_bywait_dep_other + 32'd1;
                    if (perf_wait_barrier_block) perf_bjp_bywait_wait_barrier <= perf_bjp_bywait_wait_barrier + 32'd1;
                end
            end
            if (current_barrier_blocked) begin
                if (current_is_bjp_inst) begin
                    perf_barrier_bjp <= perf_barrier_bjp + 32'd1;
                    if (hdu_non_alu_busy) perf_barrier_bjp_busy_other <= perf_barrier_bjp_busy_other + 32'd1;
                end else if (current_full_barrier) begin
                    perf_barrier_full <= perf_barrier_full + 32'd1;
                    perf_barrier_non_bjp_busy_other <= perf_barrier_non_bjp_busy_other + 32'd1;
                end else begin
                    perf_barrier_non_bjp <= perf_barrier_non_bjp + 32'd1;
                    if (current_csr_barrier) perf_barrier_non_bjp_busy_csr <= perf_barrier_non_bjp_busy_csr + 32'd1;
                    else perf_barrier_non_bjp_busy_other <= perf_barrier_non_bjp_busy_other + 32'd1;
                end
            end
            if (issue_accept && (perf_issue_uses_alu_bypass || perf_issue_uses_lsu_bypass)) begin
                if (issue_data_op_alu) perf_raw_relay_consumer_alu <= perf_raw_relay_consumer_alu + 32'd1;
                else if (issue_data_op_bjp) perf_raw_relay_consumer_bjp <= perf_raw_relay_consumer_bjp + 32'd1;
                else if (issue_data_req_mul) perf_raw_relay_consumer_mul <= perf_raw_relay_consumer_mul + 32'd1;
                else if (issue_data_req_div) perf_raw_relay_consumer_div <= perf_raw_relay_consumer_div + 32'd1;
                else if (issue_data_op_csr) perf_raw_relay_consumer_csr <= perf_raw_relay_consumer_csr + 32'd1;
                else if (issue_is_mem_fast && issue_data_dec_info_bus[`DECINFO_MEM_OP_STORE]) begin
                    perf_raw_relay_consumer_mem_store <= perf_raw_relay_consumer_mem_store + 32'd1;
                end
                if (perf_issue_uses_lsu_bypass) begin
                    if (issue_data_op_alu) perf_lsu_bypass_consumer_alu <= perf_lsu_bypass_consumer_alu + 32'd1;
                    else if (issue_data_op_bjp) perf_lsu_bypass_consumer_bjp <= perf_lsu_bypass_consumer_bjp + 32'd1;
                    else if (issue_is_mem_fast && issue_data_dec_info_bus[`DECINFO_MEM_OP_STORE]) begin
                        perf_lsu_bypass_consumer_store <= perf_lsu_bypass_consumer_store + 32'd1;
                    end else begin
                        perf_lsu_bypass_consumer_other <= perf_lsu_bypass_consumer_other + 32'd1;
                    end
                end
            end
            if (issue_accept) begin
                if (issue_alu_pass_op1 || issue_bjp_pass_op1 || issue_mul_pass_op1 || issue_lsu_bypass_op1) begin
                    perf_bypass_hold_rs1 <= perf_bypass_hold_rs1 + 32'd1;
                end
                if (issue_alu_pass_op2 || issue_bjp_pass_op2 || issue_mul_pass_op2 ||
                    issue_mem_pass_op2 || issue_lsu_bypass_op2) begin
                    perf_bypass_hold_rs2 <= perf_bypass_hold_rs2 + 32'd1;
                end
                if (perf_issue_uses_alu_bypass) perf_bypass_hold_alu <= perf_bypass_hold_alu + 32'd1;
                if (issue_mul_pass_op1 || issue_mul_pass_op2) perf_bypass_hold_mul <= perf_bypass_hold_mul + 32'd1;
                if (perf_issue_uses_lsu_bypass) perf_bypass_hold_load <= perf_bypass_hold_load + 32'd1;
                if (!(perf_issue_uses_alu_bypass || perf_issue_uses_lsu_bypass) &&
                    (issue_alu_pass_op1 || issue_alu_pass_op2 || issue_bjp_pass_op1 ||
                     issue_bjp_pass_op2 || issue_mul_pass_op1 || issue_mul_pass_op2 ||
                     issue_mem_pass_op2 || issue_lsu_bypass_op1 || issue_lsu_bypass_op2)) begin
                    perf_bypass_hold_other <= perf_bypass_hold_other + 32'd1;
                end
                if (issue_lsu_bypass_op1) perf_lsu_direct_rs1 <= perf_lsu_direct_rs1 + 32'd1;
                if (issue_lsu_bypass_op2) perf_lsu_direct_rs2 <= perf_lsu_direct_rs2 + 32'd1;
                if (perf_issue_uses_alu_bypass) perf_alu_raw_exu_bypass <= perf_alu_raw_exu_bypass + 32'd1;
                if (issue_data_op_alu && (issue_alu_pass_op1 || issue_alu_pass_op2)) begin
                    perf_alu_to_alu_bypass <= perf_alu_to_alu_bypass + 32'd1;
                end
                if (issue_data_req_mul && (issue_mul_pass_op1 || issue_mul_pass_op2)) begin
                    perf_issue_mul_alu_bypass <= perf_issue_mul_alu_bypass + 32'd1;
                    if (issue_from_wait) perf_issue_mul_wait_bypass <= perf_issue_mul_wait_bypass + 32'd1;
                end
            end
            if (current_raw_blocked) begin
                if (perf_block_raw_alu) perf_current_raw_alu <= perf_current_raw_alu + 32'd1;
                if (perf_block_raw_mul) perf_current_raw_mul <= perf_current_raw_mul + 32'd1;
                if (perf_block_raw_div) perf_current_raw_div <= perf_current_raw_div + 32'd1;
                if (perf_block_raw_load) perf_current_raw_load <= perf_current_raw_load + 32'd1;
                if (perf_block_raw_csr) perf_current_raw_csr <= perf_current_raw_csr + 32'd1;
                if (perf_block_raw_other) perf_current_raw_other <= perf_current_raw_other + 32'd1;
                if (perf_block_raw_alu) begin
                    perf_alu_raw_blocked <= perf_alu_raw_blocked + 32'd1;
                    if (current_grp == `DECINFO_GRP_ALU) perf_alu_to_alu_blocked <= perf_alu_to_alu_blocked + 32'd1;
                    else if (current_grp == `DECINFO_GRP_MEM) perf_alu_raw_blocked_mem <= perf_alu_raw_blocked_mem + 32'd1;
                    else if (current_grp == `DECINFO_GRP_MULDIV) perf_alu_raw_blocked_mul <= perf_alu_raw_blocked_mul + 32'd1;
                    else if (current_grp == `DECINFO_GRP_BJP) perf_alu_raw_blocked_bjp <= perf_alu_raw_blocked_bjp + 32'd1;
                    else perf_alu_raw_blocked_other <= perf_alu_raw_blocked_other + 32'd1;
                end
            end
            if (queue_stall && current_raw_blocked) begin
                if (perf_block_raw_alu) begin
                    perf_qstall_raw_alu <= perf_qstall_raw_alu + 32'd1;
                    perf_alu_raw_qstall <= perf_alu_raw_qstall + 32'd1;
                    if (current_grp == `DECINFO_GRP_ALU) perf_alu_to_alu_qstall <= perf_alu_to_alu_qstall + 32'd1;
                end
                if (perf_block_raw_mul) perf_qstall_raw_mul <= perf_qstall_raw_mul + 32'd1;
                if (perf_block_raw_div) perf_qstall_raw_div <= perf_qstall_raw_div + 32'd1;
                if (perf_block_raw_load) perf_qstall_raw_load <= perf_qstall_raw_load + 32'd1;
                if (perf_block_raw_csr) perf_qstall_raw_csr <= perf_qstall_raw_csr + 32'd1;
                if (perf_block_raw_other) perf_qstall_raw_other <= perf_qstall_raw_other + 32'd1;
            end
            if (perf_capture_raw_accept) begin
                if (perf_block_raw_alu) perf_capture_raw_alu <= perf_capture_raw_alu + 32'd1;
                if (perf_block_raw_mul) perf_capture_raw_mul <= perf_capture_raw_mul + 32'd1;
                if (perf_block_raw_div) perf_capture_raw_div <= perf_capture_raw_div + 32'd1;
                if (perf_block_raw_load) perf_capture_raw_load <= perf_capture_raw_load + 32'd1;
                if (perf_block_raw_csr) perf_capture_raw_csr <= perf_capture_raw_csr + 32'd1;
                if (perf_block_raw_other) perf_capture_raw_other <= perf_capture_raw_other + 32'd1;
                if (perf_block_raw_alu && (current_grp == `DECINFO_GRP_MULDIV) &&
                    dec_info_bus_i[`DECINFO_MULDIV_OP_MUL]) begin
                    perf_capture_mul_alu_bypass <= perf_capture_mul_alu_bypass + 32'd1;
                end
            end
            if (perf_qstall_load_raw) begin
                if (current_grp == `DECINFO_GRP_ALU) perf_load_raw_qstall_alu <= perf_load_raw_qstall_alu + 32'd1;
                else if (current_grp == `DECINFO_GRP_MEM) perf_load_raw_qstall_mem <= perf_load_raw_qstall_mem + 32'd1;
                else if (current_grp == `DECINFO_GRP_MULDIV) perf_load_raw_qstall_mul <= perf_load_raw_qstall_mul + 32'd1;
                else if (current_grp == `DECINFO_GRP_BJP) perf_load_raw_qstall_bjp <= perf_load_raw_qstall_bjp + 32'd1;
                else if (current_grp == `DECINFO_GRP_CSR) perf_load_raw_qstall_csr <= perf_load_raw_qstall_csr + 32'd1;
                else perf_load_raw_qstall_other <= perf_load_raw_qstall_other + 32'd1;
                if (!current_queueable) begin
                    perf_load_raw_qstall_nonqueue <= perf_load_raw_qstall_nonqueue + 32'd1;
                    if (current_is_mem_inst && current_is_load) begin
                        perf_load_raw_nonqueue_mem_load <=
                            perf_load_raw_nonqueue_mem_load + 32'd1;
                    end
                    if (current_is_mem_inst && current_is_store) begin
                        perf_load_raw_nonqueue_mem_store <=
                            perf_load_raw_nonqueue_mem_store + 32'd1;
                    end
                    if (current_is_barrier) begin
                        perf_load_raw_nonqueue_barrier <=
                            perf_load_raw_nonqueue_barrier + 32'd1;
                    end
                    if (current_waw_any_wait_queue) begin
                        perf_load_raw_nonqueue_waw_wait <=
                            perf_load_raw_nonqueue_waw_wait + 32'd1;
                    end
                    if (hdu_waw_hazard) begin
                        perf_load_raw_nonqueue_waw_hdu <=
                            perf_load_raw_nonqueue_waw_hdu + 32'd1;
                    end
                    if (current_struct_blocked) begin
                        perf_load_raw_nonqueue_struct <=
                            perf_load_raw_nonqueue_struct + 32'd1;
                    end
                    if (current_is_store && !current_store_wait_queueable) begin
                        perf_load_raw_nonqueue_store_block <=
                            perf_load_raw_nonqueue_store_block + 32'd1;
                    end
                    if (current_dep_any_wait_queue) begin
                        perf_load_raw_nonqueue_dep_wait <=
                            perf_load_raw_nonqueue_dep_wait + 32'd1;
                    end
                    if (!perf_load_raw_nonqueue_known) begin
                        perf_load_raw_nonqueue_other <=
                            perf_load_raw_nonqueue_other + 32'd1;
                    end
                    if (current_same_rd_load_chain) begin
                        perf_load_raw_nonqueue_chain_hit <=
                            perf_load_raw_nonqueue_chain_hit + 32'd1;
                    end
                    if (perf_rd_eq_rs1) begin
                        perf_load_raw_nonqueue_rd_eq_rs1 <=
                            perf_load_raw_nonqueue_rd_eq_rs1 + 32'd1;
                    end
                    if (perf_rd_eq_rs2) begin
                        perf_load_raw_nonqueue_rd_eq_rs2 <=
                            perf_load_raw_nonqueue_rd_eq_rs2 + 32'd1;
                    end
                    if (current_rs1_dep_wait_queue) begin
                        perf_load_raw_nonqueue_rs1_dep_wait <=
                            perf_load_raw_nonqueue_rs1_dep_wait + 32'd1;
                    end
                    if (current_rs2_dep_wait_queue) begin
                        perf_load_raw_nonqueue_rs2_dep_wait <=
                            perf_load_raw_nonqueue_rs2_dep_wait + 32'd1;
                    end
                    if (current_rs1_dep_wait2_queue) begin
                        perf_load_raw_nonqueue_rs1_dep_wait2 <=
                            perf_load_raw_nonqueue_rs1_dep_wait2 + 32'd1;
                    end
                    if (current_rs2_dep_wait2_queue) begin
                        perf_load_raw_nonqueue_rs2_dep_wait2 <=
                            perf_load_raw_nonqueue_rs2_dep_wait2 + 32'd1;
                    end
                    if (current_raw_blocked) begin
                        perf_load_raw_nonqueue_raw_blocked <=
                            perf_load_raw_nonqueue_raw_blocked + 32'd1;
                    end
                    if (current_dep_any_wait_queue) begin
                        perf_load_raw_nonqueue_dep_any <=
                            perf_load_raw_nonqueue_dep_any + 32'd1;
                    end else begin
                        perf_load_raw_nonqueue_no_dep_any <=
                            perf_load_raw_nonqueue_no_dep_any + 32'd1;
                    end
                    if (current_waw_wait_queue) begin
                        perf_load_raw_nonqueue_waw_wait1 <=
                            perf_load_raw_nonqueue_waw_wait1 + 32'd1;
                    end
                    if (current_waw_wait2_queue) begin
                        perf_load_raw_nonqueue_waw_wait2 <=
                            perf_load_raw_nonqueue_waw_wait2 + 32'd1;
                    end
                    if (reg_we_i) begin
                        perf_load_raw_nonqueue_regwe <=
                            perf_load_raw_nonqueue_regwe + 32'd1;
                    end
                    if (rs1_re_i) begin
                        perf_load_raw_nonqueue_rs1_re <=
                            perf_load_raw_nonqueue_rs1_re + 32'd1;
                    end
                    if (rs2_re_i) begin
                        perf_load_raw_nonqueue_rs2_re <=
                            perf_load_raw_nonqueue_rs2_re + 32'd1;
                    end
                end
                if (current_queueable && !wait_slot_available) perf_load_raw_qstall_waitfull <= perf_load_raw_qstall_waitfull + 32'd1;
                if (current_blocked_by_wait) perf_load_raw_qstall_bywait <= perf_load_raw_qstall_bywait + 32'd1;
            end
            if (perf_capture_raw_accept && perf_block_raw_load) begin
                if (current_grp == `DECINFO_GRP_ALU) perf_capture_load_alu <= perf_capture_load_alu + 32'd1;
                else if (current_grp == `DECINFO_GRP_MEM) perf_capture_load_mem <= perf_capture_load_mem + 32'd1;
                else if (current_grp == `DECINFO_GRP_MULDIV) perf_capture_load_mul <= perf_capture_load_mul + 32'd1;
                else if (current_grp == `DECINFO_GRP_BJP) perf_capture_load_bjp <= perf_capture_load_bjp + 32'd1;
                else if (current_grp == `DECINFO_GRP_CSR) perf_capture_load_csr <= perf_capture_load_csr + 32'd1;
                else perf_capture_load_other <= perf_capture_load_other + 32'd1;
            end
            if (wait_valid && !wait_ready) begin
                if (!wait_rs1_ready_fast) perf_wait_rs1_not_ready <= perf_wait_rs1_not_ready + 32'd1;
                if (!wait_rs2_ready_fast) perf_wait_rs2_not_ready <= perf_wait_rs2_not_ready + 32'd1;
                if (perf_wait_barrier_block) perf_wait_barrier <= perf_wait_barrier + 32'd1;
                if ((!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_ALU)) ||
                    (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_ALU))) begin
                    perf_wait_dep_alu <= perf_wait_dep_alu + 32'd1;
                end
                if ((!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_MUL)) ||
                    (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_MUL))) begin
                    perf_wait_dep_mul <= perf_wait_dep_mul + 32'd1;
                end
                if ((!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_DIV)) ||
                    (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_DIV))) begin
                    perf_wait_dep_div <= perf_wait_dep_div + 32'd1;
                end
                if ((!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_LOAD)) ||
                    (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_LOAD))) begin
                    perf_wait_dep_load <= perf_wait_dep_load + 32'd1;
                end
                if ((!wait_rs1_ready_fast && (wait_rs1_dep_ex_info_dbg == `EX_INFO_CSR)) ||
                    (!wait_rs2_ready_fast && (wait_rs2_dep_ex_info_dbg == `EX_INFO_CSR))) begin
                    perf_wait_dep_csr <= perf_wait_dep_csr + 32'd1;
                end
                if ((!wait_rs1_ready_fast &&
                     !((wait_rs1_dep_ex_info_dbg == `EX_INFO_ALU) ||
                       (wait_rs1_dep_ex_info_dbg == `EX_INFO_MUL) ||
                       (wait_rs1_dep_ex_info_dbg == `EX_INFO_DIV) ||
                       (wait_rs1_dep_ex_info_dbg == `EX_INFO_LOAD) ||
                       (wait_rs1_dep_ex_info_dbg == `EX_INFO_CSR))) ||
                    (!wait_rs2_ready_fast &&
                     !((wait_rs2_dep_ex_info_dbg == `EX_INFO_ALU) ||
                       (wait_rs2_dep_ex_info_dbg == `EX_INFO_MUL) ||
                       (wait_rs2_dep_ex_info_dbg == `EX_INFO_DIV) ||
                       (wait_rs2_dep_ex_info_dbg == `EX_INFO_LOAD) ||
                       (wait_rs2_dep_ex_info_dbg == `EX_INFO_CSR)))) begin
                    perf_wait_dep_other <= perf_wait_dep_other + 32'd1;
                end
            end
            if (perf_pending_load_bjp) begin
                perf_pending_load_bjp_wait <= perf_pending_load_bjp_wait + 32'd1;
                if (current_inst_valid) begin
                    perf_pending_load_bjp_cur_valid <=
                        perf_pending_load_bjp_cur_valid + 32'd1;
                    if (current_grp == `DECINFO_GRP_ALU) begin
                        perf_pending_load_bjp_cur_alu <=
                            perf_pending_load_bjp_cur_alu + 32'd1;
                    end else if (current_grp == `DECINFO_GRP_MEM) begin
                        perf_pending_load_bjp_cur_mem <=
                            perf_pending_load_bjp_cur_mem + 32'd1;
                    end else if (current_grp == `DECINFO_GRP_BJP) begin
                        perf_pending_load_bjp_cur_bjp <=
                            perf_pending_load_bjp_cur_bjp + 32'd1;
                    end else begin
                        perf_pending_load_bjp_cur_other <=
                            perf_pending_load_bjp_cur_other + 32'd1;
                    end
                end
            end
            if (perf_pending_load_bjp_cur_alu_now) begin
                if (perf_pending_load_bjp_alu_safe_now) begin
                    perf_pending_load_bjp_alu_safe <=
                        perf_pending_load_bjp_alu_safe + 32'd1;
                end
                if (perf_pending_load_bjp_alu_safe_now && reg_we_i) begin
                    perf_pending_load_bjp_alu_regwe <=
                        perf_pending_load_bjp_alu_regwe + 32'd1;
                end
                if (perf_pending_load_bjp_alu_order_only_now) begin
                    perf_pending_load_bjp_alu_order_only <=
                        perf_pending_load_bjp_alu_order_only + 32'd1;
                end
                if (current_raw_blocked) begin
                    perf_pending_load_bjp_alu_raw <=
                        perf_pending_load_bjp_alu_raw + 32'd1;
                end
                if (current_waw_blocked || current_waw_wait_queue) begin
                    perf_pending_load_bjp_alu_waw <=
                        perf_pending_load_bjp_alu_waw + 32'd1;
                end
                if (current_dep_wait_queue) begin
                    perf_pending_load_bjp_alu_depwait <=
                        perf_pending_load_bjp_alu_depwait + 32'd1;
                end
                if (current_struct_blocked) begin
                    perf_pending_load_bjp_alu_struct <=
                        perf_pending_load_bjp_alu_struct + 32'd1;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!dispatch_wait_update_blocked && !stall_flag_i[`CU_FLUSH] &&
            capture_current_pre) begin
            wait_rs1_dep_ex_info_dbg <=
                current_rs1_dep_issue_wait ? wait_ex_info_bus : hdu_rs1_dep_ex_info;
            wait_rs2_dep_ex_info_dbg <=
                current_rs2_dep_issue_wait ? wait_ex_info_bus : hdu_rs2_dep_ex_info;
        end
    end
    reg dispatch_dbg;
    initial dispatch_dbg = $test$plusargs("dispatch_dbg");

    always_ff @(posedge clk) begin
        if (dispatch_dbg && issue_accept && issue_req_mem_fast) begin
            $display("DISP_DBG MEM t=%0t pc=0x%08x inst=0x%08x from_wait=%0d imm=0x%08x rs1=0x%08x rs2=0x%08x addr=0x%08x raw_blocked=%0d wait_valid=%0d wait_ready=%0d",
                     $time, issue_dec_pc, issue_inst, issue_from_wait,
                     issue_dec_imm, issue_mem_rs1_rdata, issue_rs2_rdata,
                     logic_mem_addr, current_raw_blocked, wait_valid, wait_ready);
        end
    end
endmodule

bind dispatch dispatch_perf_probe u_dispatch_perf_probe (
    .hdu_busy(long_inst_atom_lock_o),
    .hdu_rs1_dep_ex_info(hdu_rs1_dep_valid ?
                          u_hdu.fifo_exu_type[hdu_rs1_dep_id] :
                          `EX_INFO_OTHER),
    .hdu_rs2_dep_ex_info(hdu_rs2_dep_valid ?
                          u_hdu.fifo_exu_type[hdu_rs2_dep_id] :
                          `EX_INFO_OTHER),
    .wait_barrier_busy(wait_barrier_busy),
    .wait_bjp_cond_compare(wait_bjp_cond_compare),
    .wait_is_barrier(wait_is_barrier),
    .wait_is_bjp_inst(wait_is_bjp_inst),
    .wait_is_store(wait_is_store),
    .wait_requires_full_barrier(wait_requires_full_barrier),
    .*
);

module tb_top (
    input clk,
    input rst_n,

    // JTAG接口作为外部输入
    input  tck_i,
    input  tms_i,
    input  tdi_i,
    output tdo_o,
    output dump_en, // dump_en输出端口

    // UART接口引脚
    output uart_tx,
    input  uart_rx
);

    function automatic [`REG_DATA_WIDTH-1:0] gpr_value(input integer idx);
        begin
            gpr_value = (idx == `ZeroReg) ? `ZeroWord :
                alkaid_soc_top_0.u_core.u_gpr.regs_rp1[idx];
        end
    endfunction

    // 通用寄存器访问 - 仅用于错误信息显示
    wire [`REG_DATA_WIDTH-1:0] x3 = gpr_value(3);
    // 添加通用寄存器监控 - 用于结果判断
    wire [`INST_ADDR_WIDTH-1:0] pc = alkaid_soc_top_0.u_core.u_dispatch.pipe_inst_addr_o;
    wire [`INST_ADDR_WIDTH-1:0] if_pc = alkaid_soc_top_0.u_core.u_ifu.u_ifu_ifetch.pc_o;
    wire [`INST_ADDR_WIDTH-1:0] if_inst_addr = alkaid_soc_top_0.u_core.u_ifu.inst_addr_o;
    wire [`INST_DATA_WIDTH-1:0] if_inst = alkaid_soc_top_0.u_core.u_ifu.inst_o;
    wire if_inst_valid = alkaid_soc_top_0.u_core.u_ifu.inst_valid_o;
    wire if_arvalid = alkaid_soc_top_0.u_core.M0_AXI_ARVALID;
    wire if_arready = alkaid_soc_top_0.u_core.M0_AXI_ARREADY;
    wire if_rvalid = alkaid_soc_top_0.u_core.M0_AXI_RVALID;
    wire if_rready = alkaid_soc_top_0.u_core.M0_AXI_RREADY;
    wire if_jump_flag = alkaid_soc_top_0.u_core.u_ifu.jump_flag;
    wire [`INST_ADDR_WIDTH-1:0] if_jump_addr = alkaid_soc_top_0.u_core.u_ifu.jump_addr;
    wire if_branch_taken = alkaid_soc_top_0.u_core.u_ifu.branch_taken;
    wire [`INST_ADDR_WIDTH-1:0] if_branch_addr = alkaid_soc_top_0.u_core.u_ifu.branch_addr;
    wire ctrl_jump_flag = alkaid_soc_top_0.u_core.ctrl_jump_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] ctrl_jump_addr = alkaid_soc_top_0.u_core.ctrl_jump_addr_o;
    wire exu_req_bjp = alkaid_soc_top_0.u_core.u_exu.req_bjp_i;
    wire exu_bjp_jal = alkaid_soc_top_0.u_core.u_exu.bjp_op_jal_i;
    wire exu_bjp_jalr = alkaid_soc_top_0.u_core.u_exu.bjp_op_jalr_i;
    wire exu_bjp_beq = alkaid_soc_top_0.u_core.u_exu.bjp_op_beq_i;
    wire exu_bjp_bne = alkaid_soc_top_0.u_core.u_exu.bjp_op_bne_i;
    wire exu_bjp_blt = alkaid_soc_top_0.u_core.u_exu.bjp_op_blt_i;
    wire exu_bjp_bltu = alkaid_soc_top_0.u_core.u_exu.bjp_op_bltu_i;
    wire exu_bjp_bge = alkaid_soc_top_0.u_core.u_exu.bjp_op_bge_i;
    wire exu_bjp_bgeu = alkaid_soc_top_0.u_core.u_exu.bjp_op_bgeu_i;
    wire exu_bjp_pred = alkaid_soc_top_0.u_core.u_exu.is_pred_branch_i;
    wire exu_bjp_taken = alkaid_soc_top_0.u_core.u_exu.u_bru.branch_cond;
    wire exu_bjp_rollback = alkaid_soc_top_0.u_core.u_exu.u_bru.pred_rollback;
    wire exu_bjp_cond = exu_req_bjp && !exu_bjp_jal && !exu_bjp_jalr;
    wire exu_bjp_backward =
        alkaid_soc_top_0.u_core.u_exu.bjp_adder_result_i <
        (alkaid_soc_top_0.u_core.u_exu.inst_addr_i + `INST_ADDR_WIDTH'd4);
    wire [31:0] csr_cyclel = alkaid_soc_top_0.u_core.u_csr.cycle[31:0];
    wire [31:0] csr_cycleh = alkaid_soc_top_0.u_core.u_csr.cycleh[31:0];
    wire [31:0] csr_instret = alkaid_soc_top_0.u_core.u_csr.minstret[31:0];
    wire swi = alkaid_soc_top_0.u_clint.soft_irq;
    wire timer_irq = alkaid_soc_top_0.u_clint.timer_irq;
    wire [10:0] irq_sources = alkaid_soc_top_0.u_plic.irq_sources;  // 修改为11位
    wire irq_valid = alkaid_soc_top_0.u_plic.irq_valid;


    integer r;
    integer h;
    integer commit_probe_i;
    reg [8*300:1] testcase;
    integer dumpwave;
    reg [3:0] commit_hist_ptr;
    reg [`INST_ADDR_WIDTH-1:0] commit_pc_hist   [0:15];
    reg [`INST_DATA_WIDTH-1:0] commit_inst_hist [0:15];
    typedef struct packed {
        logic [`INST_ADDR_WIDTH-1:0] inst_addr;
        logic [`INST_DATA_WIDTH-1:0] inst;
    } commit_probe_entry_t;
    commit_probe_entry_t commit_probe_fifo [0:(1 << `COMMIT_ID_WIDTH)-1];
    wire commit_probe_alloc_valid =
        alkaid_soc_top_0.u_core.u_dispatch.wb_alloc_valid_o &&
        !alkaid_soc_top_0.u_core.u_dispatch.u_hdu.fifo_full_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_probe_alloc_id =
        alkaid_soc_top_0.u_core.u_dispatch.wb_alloc_commit_id_o;
    wire [`INST_ADDR_WIDTH-1:0] commit_probe_alloc_pc =
        alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc;
    wire [`INST_DATA_WIDTH-1:0] commit_probe_alloc_inst =
        alkaid_soc_top_0.u_core.u_dispatch.issue_inst;
    wire commit_probe_alloc2_valid =
        alkaid_soc_top_0.u_core.u_dispatch.wb_alloc2_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_probe_alloc2_id =
        alkaid_soc_top_0.u_core.u_dispatch.wb_alloc2_commit_id_o;
    wire [`INST_ADDR_WIDTH-1:0] commit_probe_alloc2_pc =
        alkaid_soc_top_0.u_core.u_dispatch.lane1_dec_pc_i;
    wire [`INST_DATA_WIDTH-1:0] commit_probe_alloc2_inst =
        alkaid_soc_top_0.u_core.u_dispatch.lane1_inst_i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (commit_probe_i = 0;
                 commit_probe_i < (1 << `COMMIT_ID_WIDTH);
                 commit_probe_i = commit_probe_i + 1) begin
                commit_probe_fifo[commit_probe_i].inst_addr <= {`INST_ADDR_WIDTH{1'b0}};
                commit_probe_fifo[commit_probe_i].inst <= {`INST_DATA_WIDTH{1'b0}};
            end
        end else begin
            if (commit_probe_alloc_valid) begin
                commit_probe_fifo[commit_probe_alloc_id].inst_addr <= commit_probe_alloc_pc;
                commit_probe_fifo[commit_probe_alloc_id].inst <= commit_probe_alloc_inst;
            end
            if (commit_probe_alloc2_valid) begin
                commit_probe_fifo[commit_probe_alloc2_id].inst_addr <= commit_probe_alloc2_pc;
                commit_probe_fifo[commit_probe_alloc2_id].inst <= commit_probe_alloc2_inst;
            end
        end
    end

    // 计算ITCM和DTCM的深度和字节大小
    localparam BUS_BYTES = `BUS_DATA_WIDTH / 8;
    localparam BUS_ADDR_OFFSET = $clog2(BUS_BYTES);
    localparam ITCM_DEPTH = (1 << (`ITCM_ADDR_WIDTH - BUS_ADDR_OFFSET));  // ITCM中的总线字数
    localparam ITCM_BYTE_SIZE = ITCM_DEPTH * BUS_BYTES;  // 总字节数
    localparam DTCM_DEPTH = (1 << (`DTCM_ADDR_WIDTH - BUS_ADDR_OFFSET));  // DTCM中的总线字数
    localparam DTCM_BYTE_SIZE = DTCM_DEPTH * BUS_BYTES;  // 总字节数

    // 创建与ITCM和DTCM容量相同的临时字节数组
    reg     [ 7:0] itcm_prog_mem                                             [0:ITCM_BYTE_SIZE-1];
    reg     [ 7:0] dtcm_prog_mem                                             [0:DTCM_BYTE_SIZE-1];
    integer        i;
    integer        j;

    wire    [63:0] cycle = {csr_cycleh, csr_cyclel};  // 合并cycle高低位
    wire    [31:0] current_cycle = csr_cyclel[31:0];
    wire    [31:0] current_cycleh = csr_cycleh[31:0];
    wire    [31:0] current_instructions = csr_instret[31:0];
    localparam [`INST_ADDR_WIDTH-1:0] PROGRAM_DONE_PC = `INST_ADDR_WIDTH'h8000_004c;
    real ipc;
    real coremark_score;
    reg [31:0] perf_bjp_total;
    reg [31:0] perf_bjp_cond;
    reg [31:0] perf_bjp_taken;
    reg [31:0] perf_bjp_pred;
    reg [31:0] perf_bjp_rollback;
    reg [31:0] perf_bjp_false_pos;
    reg [31:0] perf_bjp_false_neg;
    reg [31:0] perf_bjp_fwd_false_pos;
    reg [31:0] perf_bjp_fwd_false_neg;
    reg [31:0] perf_bjp_back_false_pos;
    reg [31:0] perf_bjp_back_false_neg;
    reg [31:0] perf_beq_false_pos;
    reg [31:0] perf_beq_false_neg;
    reg [31:0] perf_bne_false_pos;
    reg [31:0] perf_bne_false_neg;
    reg [31:0] perf_blt_false_pos;
    reg [31:0] perf_blt_false_neg;
    reg [31:0] perf_bltu_false_pos;
    reg [31:0] perf_bltu_false_neg;
    reg [31:0] perf_bge_false_pos;
    reg [31:0] perf_bge_false_neg;
    reg [31:0] perf_bgeu_false_pos;
    reg [31:0] perf_bgeu_false_neg;
    reg [31:0] perf_bjp_jal;
    reg [31:0] perf_bjp_jalr;
    reg [31:0] perf_bjp_fwd;
    reg [31:0] perf_bjp_fwd_taken;
    reg [31:0] perf_bjp_back;
    reg [31:0] perf_bjp_back_taken;
    reg [31:0] perf_beq_taken;
    reg [31:0] perf_bne_taken;
    reg [31:0] perf_blt_taken;
    reg [31:0] perf_bltu_taken;
    reg [31:0] perf_bge_taken;
    reg [31:0] perf_bgeu_taken;
    reg [31:0] perf_fwd_beq;
    reg [31:0] perf_fwd_beq_taken;
    reg [31:0] perf_fwd_bne;
    reg [31:0] perf_fwd_bne_taken;
    reg [31:0] perf_fwd_blt;
    reg [31:0] perf_fwd_blt_taken;
    reg [31:0] perf_fwd_bltu;
    reg [31:0] perf_fwd_bltu_taken;
    reg [31:0] perf_fwd_bge;
    reg [31:0] perf_fwd_bge_taken;
    reg [31:0] perf_fwd_bgeu;
    reg [31:0] perf_fwd_bgeu_taken;
    reg branch_dbg;
    reg [31:0] perf_ifu_ar_fire;
    reg [31:0] perf_ifu_r_fire;
    reg [31:0] perf_ifu_inst_valid;
    reg [31:0] perf_ifu_jump_flush;
    reg [31:0] perf_ifu_pc_stall;
    reg [31:0] perf_ifu_addr_full;
    reg [31:0] perf_ifu_req_full;
    reg [31:0] perf_ifu_inst_buffered;
    reg [31:0] perf_lsu_ar_fire;
    reg [31:0] perf_lsu_r_fire;
    reg [31:0] perf_lsu_aw_fire;
    reg [31:0] perf_lsu_w_fire;
    reg [31:0] perf_lsu_input_full;
    reg [31:0] perf_lsu_read_full;
    reg [31:0] perf_lsu_write_full;
    localparam [`INST_ADDR_WIDTH-1:0] COREMARK_TIMED_START_PC = `INST_ADDR_WIDTH'h8000_01bc;
    localparam [`INST_ADDR_WIDTH-1:0] COREMARK_TIMED_STOP_PC  = `INST_ADDR_WIDTH'h8000_0394;
    reg [`INST_ADDR_WIDTH-1:0] coremark_timed_start_pc;
    reg [`INST_ADDR_WIDTH-1:0] coremark_timed_stop_pc;
    reg timed_region_seen_start;
    reg timed_region_seen_stop;
    reg [31:0] timed_cycle_start;
    reg [31:0] timed_cycle_stop;
    reg [31:0] timed_dispatch_issue_cur_start;
    reg [31:0] timed_dispatch_issue_wait_start;
    reg [31:0] timed_dispatch_capture_start;
    reg [31:0] timed_dispatch_qstall_start;
    reg [31:0] timed_dispatch_raw_start;
    reg [31:0] timed_dispatch_waw_start;
    reg [31:0] timed_dispatch_barrier_start;
    reg [31:0] timed_dispatch_bywait_start;
    reg [31:0] timed_dispatch_wait_not_ready_start;
    reg [31:0] timed_qstall_raw_start;
    reg [31:0] timed_qstall_waw_start;
    reg [31:0] timed_qstall_barrier_start;
    reg [31:0] timed_qstall_bywait_start;
    reg [31:0] timed_qstall_nonqueue_start;
    reg [31:0] timed_qstall_waitfull_start;
    reg [31:0] timed_load_qstall_alu_start;
    reg [31:0] timed_load_qstall_mem_start;
    reg [31:0] timed_load_qstall_bjp_start;
    reg [31:0] timed_load_nonqueue_mem_load_start;
    reg [31:0] timed_load_nonqueue_mem_store_start;
    reg [31:0] timed_load_nonqueue_barrier_start;
    reg [31:0] timed_load_nonqueue_waw_wait_start;
    reg [31:0] timed_load_nonqueue_waw_hdu_start;
    reg [31:0] timed_load_nonqueue_struct_start;
    reg [31:0] timed_load_nonqueue_store_block_start;
    reg [31:0] timed_load_nonqueue_dep_wait_start;
    reg [31:0] timed_load_nonqueue_other_start;
    reg [31:0] timed_load_nonqueue_chain_hit_start;
    reg [31:0] timed_load_nonqueue_rd_eq_rs1_start;
    reg [31:0] timed_load_nonqueue_rd_eq_rs2_start;
    reg [31:0] timed_load_nonqueue_rs1_dep_wait_start;
    reg [31:0] timed_load_nonqueue_rs2_dep_wait_start;
    reg [31:0] timed_load_nonqueue_rs1_dep_wait2_start;
    reg [31:0] timed_load_nonqueue_rs2_dep_wait2_start;
    reg [31:0] timed_load_nonqueue_raw_blocked_start;
    reg [31:0] timed_load_nonqueue_dep_any_start;
    reg [31:0] timed_load_nonqueue_no_dep_any_start;
    reg [31:0] timed_load_nonqueue_waw_wait1_start;
    reg [31:0] timed_load_nonqueue_waw_wait2_start;
    reg [31:0] timed_load_nonqueue_regwe_start;
    reg [31:0] timed_load_nonqueue_rs1_re_start;
    reg [31:0] timed_load_nonqueue_rs2_re_start;
    reg [31:0] timed_load_capture_alu_start;
    reg [31:0] timed_load_capture_mem_start;
    reg [31:0] timed_lsu_bypass_alu_start;
    reg [31:0] timed_lsu_bypass_bjp_start;
    reg [31:0] timed_lsu_bypass_store_start;
    reg [31:0] timed_lsu_block_store_start;
    reg [31:0] timed_lsu_block_store_same_start;
    reg [31:0] timed_lsu_block_store_diff_start;
    reg [31:0] timed_lsu_latency_1_start;
    reg [31:0] timed_lsu_latency_2_start;
    reg [31:0] timed_lsu_latency_3_start;
    reg [31:0] timed_lsu_latency_4_start;
    reg [31:0] timed_lsu_latency_5p_start;
    reg [31:0] timed_lsu_hot_cache_hit_start;
    reg [31:0] timed_pending_load_bjp_wait_start;
    reg [31:0] timed_pending_load_bjp_cur_alu_start;
    reg [31:0] timed_pending_load_bjp_alu_safe_start;
    reg [31:0] timed_pending_load_bjp_alu_regwe_start;
    reg [31:0] timed_pending_load_bjp_alu_order_only_start;
    reg [31:0] timed_pending_load_bjp_alu_raw_start;
    reg [31:0] timed_pending_load_bjp_alu_waw_start;
    reg [31:0] timed_pending_load_bjp_alu_depwait_start;
    reg [31:0] timed_pending_load_bjp_alu_struct_start;
    reg [31:0] timed_bjp_total_start;
    reg [31:0] timed_bjp_cond_start;
    reg [31:0] timed_bjp_pred_start;
    reg [31:0] timed_bjp_rollback_start;
    reg [31:0] timed_lane1_pair_opp_start;
    reg [31:0] timed_lane1_pair_accept_start;
    reg [31:0] timed_lane1_pair_opp_alu_start;
    reg [31:0] timed_lane1_pair_opp_mem_start;
    reg [31:0] timed_lane1_pair_opp_mul_start;
    reg [31:0] timed_lane1_pair_rej_lane0_nonalu_start;
    reg [31:0] timed_lane1_pair_rej_unsupported_start;
    reg [31:0] timed_lane1_pair_rej_nonseq_start;
    reg [31:0] timed_lane1_pair_rej_wait_order_start;
    reg [31:0] timed_lane1_pair_rej_fifo_start;
    reg [31:0] timed_lane1_pair_rej_raw_start;
    reg [31:0] timed_lane1_pair_rej_raw_alu_start;
    reg [31:0] timed_lane1_pair_rej_raw_mem_start;
    reg [31:0] timed_lane1_pair_rej_raw_mul_start;
    reg [31:0] timed_lane1_pair_rej_raw_bjp_start;
    reg [31:0] timed_lane1_pair_rej_raw_other_start;
    reg [31:0] timed_lane1_pair_rej_waw_start;
    reg [31:0] timed_lane1_pair_rej_dep_lane0_start;
    reg [31:0] timed_lane1_dep_lane0_alu_start;
    reg [31:0] timed_lane1_dep_lane0_mem_start;
    reg [31:0] timed_lane1_dep_lane0_mul_start;
    reg [31:0] timed_lane1_dep_lane0_bjp_start;
    reg [31:0] timed_lane1_dep_lane0_other_start;
    reg [31:0] timed_lane1_dep_lane0_prod_alu_start;
    reg [31:0] timed_lane1_dep_lane0_prod_load_start;
    reg [31:0] timed_lane1_dep_lane0_prod_store_start;
    reg [31:0] timed_lane1_dep_lane0_prod_mul_start;
    reg [31:0] timed_lane1_dep_lane0_prod_bjp_start;
    reg [31:0] timed_lane1_dep_lane0_prod_other_start;
	    reg [31:0] timed_lane1_pair_rej_waw_lane0_start;
	    reg [31:0] timed_lane1_pair_rej_mem_busy_start;
	    reg [31:0] timed_lane1_pair_rej_other_start;
	    reg [31:0] timed_lane1_rej_lane0_bjp_start;
	    reg [31:0] timed_lane1_rej_lane0_store_start;
	    reg [31:0] timed_lane1_rej_lane0_load_start;
	    reg [31:0] timed_lane1_rej_lane0_mul_start;
	    reg [31:0] timed_lane1_rej_lane0_div_start;
	    reg [31:0] timed_lane1_rej_lane0_csr_start;
	    reg [31:0] timed_lane1_rej_lane0_sys_start;
	    reg [31:0] timed_lane1_rej_lane0_other_start;
	    reg [31:0] timed_lane1_rej_unsupported_bjp_start;
	    reg [31:0] timed_lane1_rej_unsupported_div_start;
	    reg [31:0] timed_lane1_rej_unsupported_csr_start;
	    reg [31:0] timed_lane1_rej_unsupported_sys_start;
	    reg [31:0] timed_lane1_rej_unsupported_amo_start;
	    reg [31:0] timed_lane1_rej_unsupported_other_start;
    reg [31:0] timed_lane1_waitcap_no_lock_opp_start;
    reg [31:0] timed_lane1_waitcap_block_lock_start;
    reg [31:0] timed_lane1_waitcap_accept_start;
    reg [31:0] timed_lane1_waitcap_lock_alu_start;
    reg [31:0] timed_lane1_waitcap_lock_mem_start;
    reg [31:0] timed_lane1_waitcap_lock_mul_start;
    reg [31:0] timed_lane1_waitcap_lock_bjp_start;
    reg [31:0] timed_lane1_waitcap_lock_other_start;
    reg [31:0] timed_lane1_waitcap_lock_dep_lane0_start;
    reg [31:0] timed_lane1_waitcap_lock_dep_hdu_start;
	    reg [31:0] timed_current_side_pair_opp_start;
	    reg [31:0] timed_current_side_pair_accept_start;
	    reg [31:0] timed_current_side_pair_rej_unsupported_start;
	    reg [31:0] timed_current_side_pair_rej_fifo_start;
	    reg [31:0] timed_current_side_pair_rej_cant_issue_start;
	    reg [31:0] timed_current_side_cant_raw_start;
	    reg [31:0] timed_current_side_cant_dep_wait_start;
	    reg [31:0] timed_current_side_cant_waw_wait_start;
	    reg [31:0] timed_current_side_cant_bywait_start;
	    reg [31:0] timed_current_side_cant_struct_start;
	    reg [31:0] timed_current_side_cant_wait_order_start;
	    reg [31:0] timed_current_side_cant_waw_hdu_start;
	    reg [31:0] timed_current_side_cant_barrier_hdu_start;
	    reg [31:0] timed_current_side_cant_ctrl_barrier_start;
	    reg [31:0] timed_current_side_cant_other_start;
	    reg [31:0] timed_current_side_pair_rej_scoreboard_raw_start;
	    reg [31:0] timed_current_side_pair_rej_mem_busy_start;
	    reg [31:0] timed_current_side_pair_rej_other_start;
	    reg [31:0] timed_current_side_rej_wait_bjp_start;
	    reg [31:0] timed_current_side_rej_wait_load_start;
	    reg [31:0] timed_current_side_rej_wait_store_start;
	    reg [31:0] timed_current_side_rej_wait_mul_start;
	    reg [31:0] timed_current_side_rej_wait_div_start;
	    reg [31:0] timed_current_side_rej_wait_csr_start;
	    reg [31:0] timed_current_side_rej_wait_sys_start;
	    reg [31:0] timed_current_side_rej_wait_other_start;
	    reg [31:0] timed_current_side_rej_current_bjp_start;
	    reg [31:0] timed_current_side_rej_current_div_start;
	    reg [31:0] timed_current_side_rej_current_csr_start;
	    reg [31:0] timed_current_side_rej_current_sys_start;
	    reg [31:0] timed_current_side_rej_current_amo_start;
	    reg [31:0] timed_current_side_rej_current_other_start;
	    reg [31:0] timed_wait_bjp_side_opp_start;
	    reg [31:0] timed_wait_bjp_side_accept_start;
	    reg [31:0] timed_wait_bjp_side_cur_alu_start;
	    reg [31:0] timed_wait_bjp_side_alu_safe_start;
	    reg [31:0] timed_wait_bjp_side_pred_start;
	    reg [31:0] timed_wait_bjp_side_unpred_start;
	    reg [31:0] timed_wait_bjp_side_rej_unsupported_start;
	    reg [31:0] timed_wait_bjp_side_rej_fifo_start;
	    reg [31:0] timed_wait_bjp_side_rej_cant_issue_start;
	    reg [31:0] timed_wait_bjp_side_rej_scoreboard_start;
	    reg [31:0] timed_wait_bjp_side_rej_mem_busy_start;
	    reg [31:0] timed_wait_bjp_side_rej_other_start;
	    reg [31:0] timed_wait_load_side_opp_start;
	    reg [31:0] timed_wait_load_side_accept_start;
	    reg [31:0] timed_wait_load_side_cur_alu_start;
	    reg [31:0] timed_wait_load_side_alu_safe_start;
	    reg [31:0] timed_wait_load_side_rej_unsupported_start;
	    reg [31:0] timed_wait_load_side_rej_fifo_start;
	    reg [31:0] timed_wait_load_side_rej_cant_issue_start;
	    reg [31:0] timed_wait_load_side_rej_scoreboard_start;
	    reg [31:0] timed_wait_load_side_rej_mem_busy_start;
	    reg [31:0] timed_wait_load_side_rej_other_start;
    reg [31:0] timed_wait2_alu_side_opp_start;
    reg [31:0] timed_wait2_alu_side_ready_start;
    reg [31:0] timed_wait2_alu_side_safe_start;
    reg [31:0] timed_wait2_alu_side_rej_not_alu_start;
    reg [31:0] timed_wait2_alu_side_rej_not_ready_start;
    reg [31:0] timed_wait2_alu_side_rej_waw_start;
    reg [31:0] timed_wait2_alu_side_type_bjp_start;
    reg [31:0] timed_wait2_alu_side_type_store_start;
    reg [31:0] timed_wait2_alu_side_type_load_start;
    reg [31:0] timed_wait2_alu_side_type_mul_start;
    reg [31:0] timed_wait2_alu_side_type_div_start;
    reg [31:0] timed_wait2_alu_side_type_csr_start;
    reg [31:0] timed_wait2_alu_side_type_sys_start;
    reg [31:0] timed_wait2_alu_side_type_other_start;
    reg [31:0] timed_dispatch_issue_cur_stop;
    reg [31:0] timed_dispatch_issue_wait_stop;
    reg [31:0] timed_dispatch_capture_stop;
    reg [31:0] timed_dispatch_qstall_stop;
    reg [31:0] timed_dispatch_raw_stop;
    reg [31:0] timed_dispatch_waw_stop;
    reg [31:0] timed_dispatch_barrier_stop;
    reg [31:0] timed_dispatch_bywait_stop;
    reg [31:0] timed_dispatch_wait_not_ready_stop;
    reg [31:0] timed_qstall_raw_stop;
    reg [31:0] timed_qstall_waw_stop;
    reg [31:0] timed_qstall_barrier_stop;
    reg [31:0] timed_qstall_bywait_stop;
    reg [31:0] timed_qstall_nonqueue_stop;
    reg [31:0] timed_qstall_waitfull_stop;
    reg [31:0] timed_load_qstall_alu_stop;
    reg [31:0] timed_load_qstall_mem_stop;
    reg [31:0] timed_load_qstall_bjp_stop;
    reg [31:0] timed_load_nonqueue_mem_load_stop;
    reg [31:0] timed_load_nonqueue_mem_store_stop;
    reg [31:0] timed_load_nonqueue_barrier_stop;
    reg [31:0] timed_load_nonqueue_waw_wait_stop;
    reg [31:0] timed_load_nonqueue_waw_hdu_stop;
    reg [31:0] timed_load_nonqueue_struct_stop;
    reg [31:0] timed_load_nonqueue_store_block_stop;
    reg [31:0] timed_load_nonqueue_dep_wait_stop;
    reg [31:0] timed_load_nonqueue_other_stop;
    reg [31:0] timed_load_nonqueue_chain_hit_stop;
    reg [31:0] timed_load_nonqueue_rd_eq_rs1_stop;
    reg [31:0] timed_load_nonqueue_rd_eq_rs2_stop;
    reg [31:0] timed_load_nonqueue_rs1_dep_wait_stop;
    reg [31:0] timed_load_nonqueue_rs2_dep_wait_stop;
    reg [31:0] timed_load_nonqueue_rs1_dep_wait2_stop;
    reg [31:0] timed_load_nonqueue_rs2_dep_wait2_stop;
    reg [31:0] timed_load_nonqueue_raw_blocked_stop;
    reg [31:0] timed_load_nonqueue_dep_any_stop;
    reg [31:0] timed_load_nonqueue_no_dep_any_stop;
    reg [31:0] timed_load_nonqueue_waw_wait1_stop;
    reg [31:0] timed_load_nonqueue_waw_wait2_stop;
    reg [31:0] timed_load_nonqueue_regwe_stop;
    reg [31:0] timed_load_nonqueue_rs1_re_stop;
    reg [31:0] timed_load_nonqueue_rs2_re_stop;
    reg [31:0] timed_load_capture_alu_stop;
    reg [31:0] timed_load_capture_mem_stop;
    reg [31:0] timed_lsu_bypass_alu_stop;
    reg [31:0] timed_lsu_bypass_bjp_stop;
    reg [31:0] timed_lsu_bypass_store_stop;
    reg [31:0] timed_lsu_block_store_stop;
    reg [31:0] timed_lsu_block_store_same_stop;
    reg [31:0] timed_lsu_block_store_diff_stop;
    reg [31:0] timed_lsu_latency_1_stop;
    reg [31:0] timed_lsu_latency_2_stop;
    reg [31:0] timed_lsu_latency_3_stop;
    reg [31:0] timed_lsu_latency_4_stop;
    reg [31:0] timed_lsu_latency_5p_stop;
    reg [31:0] timed_lsu_hot_cache_hit_stop;
    reg [31:0] timed_pending_load_bjp_wait_stop;
    reg [31:0] timed_pending_load_bjp_cur_alu_stop;
    reg [31:0] timed_pending_load_bjp_alu_safe_stop;
    reg [31:0] timed_pending_load_bjp_alu_regwe_stop;
    reg [31:0] timed_pending_load_bjp_alu_order_only_stop;
    reg [31:0] timed_pending_load_bjp_alu_raw_stop;
    reg [31:0] timed_pending_load_bjp_alu_waw_stop;
    reg [31:0] timed_pending_load_bjp_alu_depwait_stop;
    reg [31:0] timed_pending_load_bjp_alu_struct_stop;
    reg [31:0] timed_bjp_total_stop;
    reg [31:0] timed_bjp_cond_stop;
    reg [31:0] timed_bjp_pred_stop;
    reg [31:0] timed_bjp_rollback_stop;
    reg [31:0] timed_lane1_pair_opp_stop;
    reg [31:0] timed_lane1_pair_accept_stop;
    reg [31:0] timed_lane1_pair_opp_alu_stop;
    reg [31:0] timed_lane1_pair_opp_mem_stop;
    reg [31:0] timed_lane1_pair_opp_mul_stop;
    reg [31:0] timed_lane1_pair_rej_lane0_nonalu_stop;
    reg [31:0] timed_lane1_pair_rej_unsupported_stop;
    reg [31:0] timed_lane1_pair_rej_nonseq_stop;
    reg [31:0] timed_lane1_pair_rej_wait_order_stop;
    reg [31:0] timed_lane1_pair_rej_fifo_stop;
    reg [31:0] timed_lane1_pair_rej_raw_stop;
    reg [31:0] timed_lane1_pair_rej_raw_alu_stop;
    reg [31:0] timed_lane1_pair_rej_raw_mem_stop;
    reg [31:0] timed_lane1_pair_rej_raw_mul_stop;
    reg [31:0] timed_lane1_pair_rej_raw_bjp_stop;
    reg [31:0] timed_lane1_pair_rej_raw_other_stop;
    reg [31:0] timed_lane1_pair_rej_waw_stop;
    reg [31:0] timed_lane1_pair_rej_dep_lane0_stop;
    reg [31:0] timed_lane1_dep_lane0_alu_stop;
    reg [31:0] timed_lane1_dep_lane0_mem_stop;
    reg [31:0] timed_lane1_dep_lane0_mul_stop;
    reg [31:0] timed_lane1_dep_lane0_bjp_stop;
    reg [31:0] timed_lane1_dep_lane0_other_stop;
    reg [31:0] timed_lane1_dep_lane0_prod_alu_stop;
    reg [31:0] timed_lane1_dep_lane0_prod_load_stop;
    reg [31:0] timed_lane1_dep_lane0_prod_store_stop;
    reg [31:0] timed_lane1_dep_lane0_prod_mul_stop;
    reg [31:0] timed_lane1_dep_lane0_prod_bjp_stop;
    reg [31:0] timed_lane1_dep_lane0_prod_other_stop;
	    reg [31:0] timed_lane1_pair_rej_waw_lane0_stop;
	    reg [31:0] timed_lane1_pair_rej_mem_busy_stop;
	    reg [31:0] timed_lane1_pair_rej_other_stop;
	    reg [31:0] timed_lane1_rej_lane0_bjp_stop;
	    reg [31:0] timed_lane1_rej_lane0_store_stop;
	    reg [31:0] timed_lane1_rej_lane0_load_stop;
	    reg [31:0] timed_lane1_rej_lane0_mul_stop;
	    reg [31:0] timed_lane1_rej_lane0_div_stop;
	    reg [31:0] timed_lane1_rej_lane0_csr_stop;
	    reg [31:0] timed_lane1_rej_lane0_sys_stop;
	    reg [31:0] timed_lane1_rej_lane0_other_stop;
	    reg [31:0] timed_lane1_rej_unsupported_bjp_stop;
	    reg [31:0] timed_lane1_rej_unsupported_div_stop;
	    reg [31:0] timed_lane1_rej_unsupported_csr_stop;
	    reg [31:0] timed_lane1_rej_unsupported_sys_stop;
	    reg [31:0] timed_lane1_rej_unsupported_amo_stop;
	    reg [31:0] timed_lane1_rej_unsupported_other_stop;
    reg [31:0] timed_lane1_waitcap_no_lock_opp_stop;
    reg [31:0] timed_lane1_waitcap_block_lock_stop;
    reg [31:0] timed_lane1_waitcap_accept_stop;
    reg [31:0] timed_lane1_waitcap_lock_alu_stop;
    reg [31:0] timed_lane1_waitcap_lock_mem_stop;
    reg [31:0] timed_lane1_waitcap_lock_mul_stop;
    reg [31:0] timed_lane1_waitcap_lock_bjp_stop;
    reg [31:0] timed_lane1_waitcap_lock_other_stop;
    reg [31:0] timed_lane1_waitcap_lock_dep_lane0_stop;
    reg [31:0] timed_lane1_waitcap_lock_dep_hdu_stop;
	    reg [31:0] timed_current_side_pair_opp_stop;
	    reg [31:0] timed_current_side_pair_accept_stop;
	    reg [31:0] timed_current_side_pair_rej_unsupported_stop;
	    reg [31:0] timed_current_side_pair_rej_fifo_stop;
	    reg [31:0] timed_current_side_pair_rej_cant_issue_stop;
	    reg [31:0] timed_current_side_cant_raw_stop;
	    reg [31:0] timed_current_side_cant_dep_wait_stop;
	    reg [31:0] timed_current_side_cant_waw_wait_stop;
	    reg [31:0] timed_current_side_cant_bywait_stop;
	    reg [31:0] timed_current_side_cant_struct_stop;
	    reg [31:0] timed_current_side_cant_wait_order_stop;
	    reg [31:0] timed_current_side_cant_waw_hdu_stop;
	    reg [31:0] timed_current_side_cant_barrier_hdu_stop;
	    reg [31:0] timed_current_side_cant_ctrl_barrier_stop;
	    reg [31:0] timed_current_side_cant_other_stop;
	    reg [31:0] timed_current_side_pair_rej_scoreboard_raw_stop;
	    reg [31:0] timed_current_side_pair_rej_mem_busy_stop;
	    reg [31:0] timed_current_side_pair_rej_other_stop;
	    reg [31:0] timed_current_side_rej_wait_bjp_stop;
	    reg [31:0] timed_current_side_rej_wait_load_stop;
	    reg [31:0] timed_current_side_rej_wait_store_stop;
	    reg [31:0] timed_current_side_rej_wait_mul_stop;
	    reg [31:0] timed_current_side_rej_wait_div_stop;
	    reg [31:0] timed_current_side_rej_wait_csr_stop;
	    reg [31:0] timed_current_side_rej_wait_sys_stop;
	    reg [31:0] timed_current_side_rej_wait_other_stop;
	    reg [31:0] timed_current_side_rej_current_bjp_stop;
	    reg [31:0] timed_current_side_rej_current_div_stop;
	    reg [31:0] timed_current_side_rej_current_csr_stop;
	    reg [31:0] timed_current_side_rej_current_sys_stop;
	    reg [31:0] timed_current_side_rej_current_amo_stop;
	    reg [31:0] timed_current_side_rej_current_other_stop;
	    reg [31:0] timed_wait_bjp_side_opp_stop;
	    reg [31:0] timed_wait_bjp_side_accept_stop;
	    reg [31:0] timed_wait_bjp_side_cur_alu_stop;
	    reg [31:0] timed_wait_bjp_side_alu_safe_stop;
	    reg [31:0] timed_wait_bjp_side_pred_stop;
	    reg [31:0] timed_wait_bjp_side_unpred_stop;
	    reg [31:0] timed_wait_bjp_side_rej_unsupported_stop;
	    reg [31:0] timed_wait_bjp_side_rej_fifo_stop;
	    reg [31:0] timed_wait_bjp_side_rej_cant_issue_stop;
	    reg [31:0] timed_wait_bjp_side_rej_scoreboard_stop;
	    reg [31:0] timed_wait_bjp_side_rej_mem_busy_stop;
	    reg [31:0] timed_wait_bjp_side_rej_other_stop;
	    reg [31:0] timed_wait_load_side_opp_stop;
	    reg [31:0] timed_wait_load_side_accept_stop;
	    reg [31:0] timed_wait_load_side_cur_alu_stop;
	    reg [31:0] timed_wait_load_side_alu_safe_stop;
	    reg [31:0] timed_wait_load_side_rej_unsupported_stop;
	    reg [31:0] timed_wait_load_side_rej_fifo_stop;
	    reg [31:0] timed_wait_load_side_rej_cant_issue_stop;
	    reg [31:0] timed_wait_load_side_rej_scoreboard_stop;
	    reg [31:0] timed_wait_load_side_rej_mem_busy_stop;
	    reg [31:0] timed_wait_load_side_rej_other_stop;
    reg [31:0] timed_wait2_alu_side_opp_stop;
    reg [31:0] timed_wait2_alu_side_ready_stop;
    reg [31:0] timed_wait2_alu_side_safe_stop;
    reg [31:0] timed_wait2_alu_side_rej_not_alu_stop;
    reg [31:0] timed_wait2_alu_side_rej_not_ready_stop;
    reg [31:0] timed_wait2_alu_side_rej_waw_stop;
    reg [31:0] timed_wait2_alu_side_type_bjp_stop;
    reg [31:0] timed_wait2_alu_side_type_store_stop;
    reg [31:0] timed_wait2_alu_side_type_load_stop;
    reg [31:0] timed_wait2_alu_side_type_mul_stop;
    reg [31:0] timed_wait2_alu_side_type_div_stop;
    reg [31:0] timed_wait2_alu_side_type_csr_stop;
    reg [31:0] timed_wait2_alu_side_type_sys_stop;
    reg [31:0] timed_wait2_alu_side_type_other_stop;
	    reg [31:0] timed_lane1_raw_prod_alu;
	    reg [31:0] timed_lane1_raw_prod_load;
	    reg [31:0] timed_lane1_raw_prod_mul;
	    reg [31:0] timed_lane1_raw_prod_div;
	    reg [31:0] timed_lane1_raw_prod_bjp;
	    reg [31:0] timed_lane1_raw_prod_other;

	    wire timed_region_active =
	        timed_region_seen_start && !timed_region_seen_stop;
	    wire tb_lane1_raw_rej_now =
	        timed_region_active &&
	        alkaid_soc_top_0.u_core.u_dispatch.issue_accept &&
	        alkaid_soc_top_0.u_core.u_dispatch.issue_from_current &&
	        alkaid_soc_top_0.u_core.u_dispatch.lane1_inst_valid &&
	        !alkaid_soc_top_0.u_core.u_dispatch.lane1_illegal_inst_i &&
	        !alkaid_soc_top_0.u_core.u_dispatch.lane1_pair_pre &&
	        alkaid_soc_top_0.u_core.u_dispatch.hdu_lane1_raw_hazard;
	    wire tb_lane1_rs1_raw =
	        alkaid_soc_top_0.u_core.u_dispatch.u_hdu.lane1_rs1_raw_base;
	    wire tb_lane1_rs2_raw =
	        alkaid_soc_top_0.u_core.u_dispatch.u_hdu.lane1_rs2_raw_base;
	    wire [`EX_INFO_BUS_WIDTH-1:0] tb_lane1_rs1_prod =
	        alkaid_soc_top_0.u_core.u_dispatch.u_hdu.fifo_exu_type[
	            alkaid_soc_top_0.u_core.u_dispatch.u_hdu.lane1_rs1_latest_id];
	    wire [`EX_INFO_BUS_WIDTH-1:0] tb_lane1_rs2_prod =
	        alkaid_soc_top_0.u_core.u_dispatch.u_hdu.fifo_exu_type[
	            alkaid_soc_top_0.u_core.u_dispatch.u_hdu.lane1_rs2_latest_id];
	    wire tb_lane1_raw_prod_alu =
	        (tb_lane1_rs1_raw && (tb_lane1_rs1_prod == `EX_INFO_ALU)) ||
	        (tb_lane1_rs2_raw && (tb_lane1_rs2_prod == `EX_INFO_ALU));
	    wire tb_lane1_raw_prod_load =
	        (tb_lane1_rs1_raw && (tb_lane1_rs1_prod == `EX_INFO_LOAD)) ||
	        (tb_lane1_rs2_raw && (tb_lane1_rs2_prod == `EX_INFO_LOAD));
	    wire tb_lane1_raw_prod_mul =
	        (tb_lane1_rs1_raw && (tb_lane1_rs1_prod == `EX_INFO_MUL)) ||
	        (tb_lane1_rs2_raw && (tb_lane1_rs2_prod == `EX_INFO_MUL));
	    wire tb_lane1_raw_prod_div =
	        (tb_lane1_rs1_raw && (tb_lane1_rs1_prod == `EX_INFO_DIV)) ||
	        (tb_lane1_rs2_raw && (tb_lane1_rs2_prod == `EX_INFO_DIV));
	    wire tb_lane1_raw_prod_bjp =
	        (tb_lane1_rs1_raw && (tb_lane1_rs1_prod == `EX_INFO_BJP)) ||
	        (tb_lane1_rs2_raw && (tb_lane1_rs2_prod == `EX_INFO_BJP));
	    wire tb_lane1_raw_prod_known =
	        tb_lane1_raw_prod_alu || tb_lane1_raw_prod_load ||
	        tb_lane1_raw_prod_mul || tb_lane1_raw_prod_div ||
	        tb_lane1_raw_prod_bjp;

	    initial begin
	        coremark_timed_start_pc = COREMARK_TIMED_START_PC;
	        coremark_timed_stop_pc  = COREMARK_TIMED_STOP_PC;
	        void'($value$plusargs("coremark_start_pc=%h", coremark_timed_start_pc));
	        void'($value$plusargs("coremark_stop_pc=%h", coremark_timed_stop_pc));
	        branch_dbg = $test$plusargs("branch_dbg");
	    end

	    always_ff @(posedge clk or negedge rst_n) begin
	        if (!rst_n) begin
	            timed_lane1_raw_prod_alu <= 32'd0;
	            timed_lane1_raw_prod_load <= 32'd0;
	            timed_lane1_raw_prod_mul <= 32'd0;
	            timed_lane1_raw_prod_div <= 32'd0;
	            timed_lane1_raw_prod_bjp <= 32'd0;
	            timed_lane1_raw_prod_other <= 32'd0;
	        end else if (tb_lane1_raw_rej_now) begin
	            if (tb_lane1_raw_prod_alu) begin
	                timed_lane1_raw_prod_alu <= timed_lane1_raw_prod_alu + 32'd1;
	            end
	            if (tb_lane1_raw_prod_load) begin
	                timed_lane1_raw_prod_load <= timed_lane1_raw_prod_load + 32'd1;
	            end
	            if (tb_lane1_raw_prod_mul) begin
	                timed_lane1_raw_prod_mul <= timed_lane1_raw_prod_mul + 32'd1;
	            end
	            if (tb_lane1_raw_prod_div) begin
	                timed_lane1_raw_prod_div <= timed_lane1_raw_prod_div + 32'd1;
	            end
	            if (tb_lane1_raw_prod_bjp) begin
	                timed_lane1_raw_prod_bjp <= timed_lane1_raw_prod_bjp + 32'd1;
	            end
	            if (!tb_lane1_raw_prod_known) begin
	                timed_lane1_raw_prod_other <= timed_lane1_raw_prod_other + 32'd1;
	            end
	        end
	    end

	    task automatic capture_timed_region_start;
        begin
            timed_cycle_start <= current_cycle;
            timed_dispatch_issue_cur_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_current;
            timed_dispatch_issue_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_wait;
            timed_dispatch_capture_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_current;
            timed_dispatch_qstall_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_queue_stall;
            timed_dispatch_raw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_raw_blocked;
            timed_dispatch_waw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_waw_blocked;
            timed_dispatch_barrier_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_blocked;
            timed_dispatch_bywait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_blocked_by_wait;
            timed_dispatch_wait_not_ready_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_not_ready;
            timed_qstall_raw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw;
            timed_qstall_waw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_waw;
            timed_qstall_barrier_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_barrier;
            timed_qstall_bywait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_bywait;
            timed_qstall_nonqueue_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueueable;
            timed_qstall_waitfull_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_wait_full;
            timed_load_qstall_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_alu;
            timed_load_qstall_mem_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_mem;
            timed_load_qstall_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_bjp;
            timed_load_nonqueue_mem_load_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_mem_load;
            timed_load_nonqueue_mem_store_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_mem_store;
            timed_load_nonqueue_barrier_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_barrier;
            timed_load_nonqueue_waw_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait;
            timed_load_nonqueue_waw_hdu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_hdu;
            timed_load_nonqueue_struct_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_struct;
            timed_load_nonqueue_store_block_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_store_block;
            timed_load_nonqueue_dep_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_dep_wait;
            timed_load_nonqueue_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_other;
            timed_load_nonqueue_chain_hit_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_chain_hit;
            timed_load_nonqueue_rd_eq_rs1_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rd_eq_rs1;
            timed_load_nonqueue_rd_eq_rs2_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rd_eq_rs2;
            timed_load_nonqueue_rs1_dep_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_dep_wait;
            timed_load_nonqueue_rs2_dep_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_dep_wait;
            timed_load_nonqueue_rs1_dep_wait2_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_dep_wait2;
            timed_load_nonqueue_rs2_dep_wait2_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_dep_wait2;
            timed_load_nonqueue_raw_blocked_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_raw_blocked;
            timed_load_nonqueue_dep_any_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_dep_any;
            timed_load_nonqueue_no_dep_any_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_no_dep_any;
            timed_load_nonqueue_waw_wait1_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait1;
            timed_load_nonqueue_waw_wait2_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait2;
            timed_load_nonqueue_regwe_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_regwe;
            timed_load_nonqueue_rs1_re_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_re;
            timed_load_nonqueue_rs2_re_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_re;
            timed_load_capture_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_alu;
            timed_load_capture_mem_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_mem;
            timed_lsu_bypass_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_alu;
            timed_lsu_bypass_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_bjp;
            timed_lsu_bypass_store_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_store;
            timed_lsu_block_store_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_req_block_store;
            timed_lsu_block_store_same_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_block_store_same_word;
            timed_lsu_block_store_diff_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_block_store_diff_word;
            timed_lsu_latency_1_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_1;
            timed_lsu_latency_2_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_2;
            timed_lsu_latency_3_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_3;
            timed_lsu_latency_4_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_4;
            timed_lsu_latency_5p_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_5p;
            timed_lsu_hot_cache_hit_start <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_hot_cache_hit;
            timed_pending_load_bjp_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_wait;
            timed_pending_load_bjp_cur_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_cur_alu;
            timed_pending_load_bjp_alu_safe_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_safe;
            timed_pending_load_bjp_alu_regwe_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_regwe;
            timed_pending_load_bjp_alu_order_only_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_order_only;
            timed_pending_load_bjp_alu_raw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_raw;
            timed_pending_load_bjp_alu_waw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_waw;
            timed_pending_load_bjp_alu_depwait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_depwait;
            timed_pending_load_bjp_alu_struct_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_struct;
            timed_bjp_total_start <= perf_bjp_total;
            timed_bjp_cond_start <= perf_bjp_cond;
            timed_bjp_pred_start <= perf_bjp_pred;
            timed_bjp_rollback_start <= perf_bjp_rollback;
            timed_lane1_pair_opp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_opp;
            timed_lane1_pair_accept_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_accept;
            timed_lane1_pair_opp_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_opp_alu;
            timed_lane1_pair_opp_mem_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_opp_mem;
            timed_lane1_pair_opp_mul_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_opp_mul;
            timed_lane1_pair_rej_lane0_nonalu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_lane0_nonalu;
            timed_lane1_pair_rej_unsupported_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_unsupported;
            timed_lane1_pair_rej_nonseq_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_nonseq;
            timed_lane1_pair_rej_wait_order_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_wait_order;
            timed_lane1_pair_rej_fifo_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_fifo;
            timed_lane1_pair_rej_raw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw;
            timed_lane1_pair_rej_raw_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_alu;
            timed_lane1_pair_rej_raw_mem_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_mem;
            timed_lane1_pair_rej_raw_mul_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_mul;
            timed_lane1_pair_rej_raw_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_bjp;
            timed_lane1_pair_rej_raw_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_other;
            timed_lane1_pair_rej_waw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_waw;
            timed_lane1_pair_rej_dep_lane0_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_dep_lane0;
            timed_lane1_dep_lane0_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_alu;
            timed_lane1_dep_lane0_mem_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_mem;
            timed_lane1_dep_lane0_mul_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_mul;
            timed_lane1_dep_lane0_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_bjp;
            timed_lane1_dep_lane0_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_other;
            timed_lane1_dep_lane0_prod_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_alu;
            timed_lane1_dep_lane0_prod_load_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_load;
            timed_lane1_dep_lane0_prod_store_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_store;
            timed_lane1_dep_lane0_prod_mul_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_mul;
            timed_lane1_dep_lane0_prod_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_bjp;
            timed_lane1_dep_lane0_prod_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_other;
	            timed_lane1_pair_rej_waw_lane0_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_waw_lane0;
	            timed_lane1_pair_rej_mem_busy_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_mem_busy;
	            timed_lane1_pair_rej_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_other;
	            timed_lane1_rej_lane0_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_bjp;
	            timed_lane1_rej_lane0_store_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_store;
	            timed_lane1_rej_lane0_load_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_load;
	            timed_lane1_rej_lane0_mul_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_mul;
	            timed_lane1_rej_lane0_div_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_div;
	            timed_lane1_rej_lane0_csr_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_csr;
	            timed_lane1_rej_lane0_sys_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_sys;
	            timed_lane1_rej_lane0_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_other;
	            timed_lane1_rej_unsupported_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_bjp;
	            timed_lane1_rej_unsupported_div_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_div;
	            timed_lane1_rej_unsupported_csr_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_csr;
	            timed_lane1_rej_unsupported_sys_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_sys;
	            timed_lane1_rej_unsupported_amo_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_amo;
	            timed_lane1_rej_unsupported_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_other;
            timed_lane1_waitcap_no_lock_opp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_no_lock_opp;
            timed_lane1_waitcap_block_lock_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_block_lock;
            timed_lane1_waitcap_accept_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_accept;
            timed_lane1_waitcap_lock_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_alu;
            timed_lane1_waitcap_lock_mem_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_mem;
            timed_lane1_waitcap_lock_mul_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_mul;
            timed_lane1_waitcap_lock_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_bjp;
            timed_lane1_waitcap_lock_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_other;
            timed_lane1_waitcap_lock_dep_lane0_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_dep_lane0;
            timed_lane1_waitcap_lock_dep_hdu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_dep_hdu;
	            timed_current_side_pair_opp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_opp;
	            timed_current_side_pair_accept_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_accept;
	            timed_current_side_pair_rej_unsupported_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_unsupported;
	            timed_current_side_pair_rej_fifo_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_fifo;
	            timed_current_side_pair_rej_cant_issue_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_cant_issue;
	            timed_current_side_cant_raw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_raw;
	            timed_current_side_cant_dep_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_dep_wait;
	            timed_current_side_cant_waw_wait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_waw_wait;
	            timed_current_side_cant_bywait_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_bywait;
	            timed_current_side_cant_struct_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_struct;
	            timed_current_side_cant_wait_order_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_wait_order;
	            timed_current_side_cant_waw_hdu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_waw_hdu;
	            timed_current_side_cant_barrier_hdu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_barrier_hdu;
	            timed_current_side_cant_ctrl_barrier_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_ctrl_barrier;
	            timed_current_side_cant_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_other;
	            timed_current_side_pair_rej_scoreboard_raw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_scoreboard_raw;
	            timed_current_side_pair_rej_mem_busy_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_mem_busy;
	            timed_current_side_pair_rej_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_other;
	            timed_current_side_rej_wait_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_bjp;
	            timed_current_side_rej_wait_load_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_load;
	            timed_current_side_rej_wait_store_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_store;
	            timed_current_side_rej_wait_mul_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_mul;
	            timed_current_side_rej_wait_div_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_div;
	            timed_current_side_rej_wait_csr_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_csr;
	            timed_current_side_rej_wait_sys_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_sys;
	            timed_current_side_rej_wait_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_other;
	            timed_current_side_rej_current_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_bjp;
	            timed_current_side_rej_current_div_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_div;
		            timed_current_side_rej_current_csr_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_csr;
		            timed_current_side_rej_current_sys_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_sys;
		            timed_current_side_rej_current_amo_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_amo;
		            timed_current_side_rej_current_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_other;
		            timed_wait_bjp_side_opp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_opp;
		            timed_wait_bjp_side_accept_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_accept;
		            timed_wait_bjp_side_cur_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_cur_alu;
		            timed_wait_bjp_side_alu_safe_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_alu_safe;
		            timed_wait_bjp_side_pred_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_pred;
		            timed_wait_bjp_side_unpred_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_unpred;
		            timed_wait_bjp_side_rej_unsupported_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_unsupported;
		            timed_wait_bjp_side_rej_fifo_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_fifo;
		            timed_wait_bjp_side_rej_cant_issue_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_cant_issue;
	            timed_wait_bjp_side_rej_scoreboard_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_scoreboard;
	            timed_wait_bjp_side_rej_mem_busy_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_mem_busy;
	            timed_wait_bjp_side_rej_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_other;
	            timed_wait_load_side_opp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_opp;
	            timed_wait_load_side_accept_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_accept;
	            timed_wait_load_side_cur_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_cur_alu;
	            timed_wait_load_side_alu_safe_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_alu_safe;
	            timed_wait_load_side_rej_unsupported_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_unsupported;
	            timed_wait_load_side_rej_fifo_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_fifo;
	            timed_wait_load_side_rej_cant_issue_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_cant_issue;
	            timed_wait_load_side_rej_scoreboard_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_scoreboard;
	            timed_wait_load_side_rej_mem_busy_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_mem_busy;
	            timed_wait_load_side_rej_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_other;
            timed_wait2_alu_side_opp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_opp;
            timed_wait2_alu_side_ready_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_ready;
            timed_wait2_alu_side_safe_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_safe;
            timed_wait2_alu_side_rej_not_alu_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_rej_not_alu;
            timed_wait2_alu_side_rej_not_ready_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_rej_not_ready;
            timed_wait2_alu_side_rej_waw_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_rej_waw;
            timed_wait2_alu_side_type_bjp_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_bjp;
            timed_wait2_alu_side_type_store_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_store;
            timed_wait2_alu_side_type_load_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_load;
            timed_wait2_alu_side_type_mul_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_mul;
            timed_wait2_alu_side_type_div_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_div;
            timed_wait2_alu_side_type_csr_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_csr;
            timed_wait2_alu_side_type_sys_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_sys;
            timed_wait2_alu_side_type_other_start <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_other;
	        end
	    endtask

    task automatic capture_timed_region_stop;
        begin
            timed_cycle_stop <= current_cycle;
            timed_dispatch_issue_cur_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_current;
            timed_dispatch_issue_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_wait;
            timed_dispatch_capture_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_current;
            timed_dispatch_qstall_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_queue_stall;
            timed_dispatch_raw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_raw_blocked;
            timed_dispatch_waw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_waw_blocked;
            timed_dispatch_barrier_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_blocked;
            timed_dispatch_bywait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_blocked_by_wait;
            timed_dispatch_wait_not_ready_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_not_ready;
            timed_qstall_raw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw;
            timed_qstall_waw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_waw;
            timed_qstall_barrier_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_barrier;
            timed_qstall_bywait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_bywait;
            timed_qstall_nonqueue_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueueable;
            timed_qstall_waitfull_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_wait_full;
            timed_load_qstall_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_alu;
            timed_load_qstall_mem_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_mem;
            timed_load_qstall_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_bjp;
            timed_load_nonqueue_mem_load_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_mem_load;
            timed_load_nonqueue_mem_store_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_mem_store;
            timed_load_nonqueue_barrier_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_barrier;
            timed_load_nonqueue_waw_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait;
            timed_load_nonqueue_waw_hdu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_hdu;
            timed_load_nonqueue_struct_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_struct;
            timed_load_nonqueue_store_block_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_store_block;
            timed_load_nonqueue_dep_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_dep_wait;
            timed_load_nonqueue_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_other;
            timed_load_nonqueue_chain_hit_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_chain_hit;
            timed_load_nonqueue_rd_eq_rs1_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rd_eq_rs1;
            timed_load_nonqueue_rd_eq_rs2_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rd_eq_rs2;
            timed_load_nonqueue_rs1_dep_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_dep_wait;
            timed_load_nonqueue_rs2_dep_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_dep_wait;
            timed_load_nonqueue_rs1_dep_wait2_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_dep_wait2;
            timed_load_nonqueue_rs2_dep_wait2_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_dep_wait2;
            timed_load_nonqueue_raw_blocked_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_raw_blocked;
            timed_load_nonqueue_dep_any_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_dep_any;
            timed_load_nonqueue_no_dep_any_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_no_dep_any;
            timed_load_nonqueue_waw_wait1_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait1;
            timed_load_nonqueue_waw_wait2_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait2;
            timed_load_nonqueue_regwe_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_regwe;
            timed_load_nonqueue_rs1_re_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_re;
            timed_load_nonqueue_rs2_re_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_re;
            timed_load_capture_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_alu;
            timed_load_capture_mem_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_mem;
            timed_lsu_bypass_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_alu;
            timed_lsu_bypass_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_bjp;
            timed_lsu_bypass_store_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_store;
            timed_lsu_block_store_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_req_block_store;
            timed_lsu_block_store_same_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_block_store_same_word;
            timed_lsu_block_store_diff_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_block_store_diff_word;
            timed_lsu_latency_1_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_1;
            timed_lsu_latency_2_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_2;
            timed_lsu_latency_3_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_3;
            timed_lsu_latency_4_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_4;
            timed_lsu_latency_5p_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_5p;
            timed_lsu_hot_cache_hit_stop <= alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_hot_cache_hit;
            timed_pending_load_bjp_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_wait;
            timed_pending_load_bjp_cur_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_cur_alu;
            timed_pending_load_bjp_alu_safe_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_safe;
            timed_pending_load_bjp_alu_regwe_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_regwe;
            timed_pending_load_bjp_alu_order_only_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_order_only;
            timed_pending_load_bjp_alu_raw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_raw;
            timed_pending_load_bjp_alu_waw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_waw;
            timed_pending_load_bjp_alu_depwait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_depwait;
            timed_pending_load_bjp_alu_struct_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_struct;
            timed_bjp_total_stop <= perf_bjp_total;
            timed_bjp_cond_stop <= perf_bjp_cond;
            timed_bjp_pred_stop <= perf_bjp_pred;
            timed_bjp_rollback_stop <= perf_bjp_rollback;
            timed_lane1_pair_opp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_opp;
            timed_lane1_pair_accept_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_accept;
            timed_lane1_pair_opp_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_opp_alu;
            timed_lane1_pair_opp_mem_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_opp_mem;
            timed_lane1_pair_opp_mul_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_opp_mul;
            timed_lane1_pair_rej_lane0_nonalu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_lane0_nonalu;
            timed_lane1_pair_rej_unsupported_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_unsupported;
            timed_lane1_pair_rej_nonseq_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_nonseq;
            timed_lane1_pair_rej_wait_order_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_wait_order;
            timed_lane1_pair_rej_fifo_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_fifo;
            timed_lane1_pair_rej_raw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw;
            timed_lane1_pair_rej_raw_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_alu;
            timed_lane1_pair_rej_raw_mem_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_mem;
            timed_lane1_pair_rej_raw_mul_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_mul;
            timed_lane1_pair_rej_raw_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_bjp;
            timed_lane1_pair_rej_raw_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_raw_other;
            timed_lane1_pair_rej_waw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_waw;
            timed_lane1_pair_rej_dep_lane0_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_dep_lane0;
            timed_lane1_dep_lane0_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_alu;
            timed_lane1_dep_lane0_mem_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_mem;
            timed_lane1_dep_lane0_mul_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_mul;
            timed_lane1_dep_lane0_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_bjp;
            timed_lane1_dep_lane0_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_other;
            timed_lane1_dep_lane0_prod_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_alu;
            timed_lane1_dep_lane0_prod_load_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_load;
            timed_lane1_dep_lane0_prod_store_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_store;
            timed_lane1_dep_lane0_prod_mul_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_mul;
            timed_lane1_dep_lane0_prod_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_bjp;
            timed_lane1_dep_lane0_prod_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_dep_lane0_prod_other;
	            timed_lane1_pair_rej_waw_lane0_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_waw_lane0;
	            timed_lane1_pair_rej_mem_busy_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_mem_busy;
	            timed_lane1_pair_rej_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_pair_rej_other;
	            timed_lane1_rej_lane0_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_bjp;
	            timed_lane1_rej_lane0_store_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_store;
	            timed_lane1_rej_lane0_load_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_load;
	            timed_lane1_rej_lane0_mul_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_mul;
	            timed_lane1_rej_lane0_div_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_div;
	            timed_lane1_rej_lane0_csr_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_csr;
	            timed_lane1_rej_lane0_sys_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_sys;
	            timed_lane1_rej_lane0_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_lane0_other;
	            timed_lane1_rej_unsupported_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_bjp;
	            timed_lane1_rej_unsupported_div_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_div;
	            timed_lane1_rej_unsupported_csr_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_csr;
	            timed_lane1_rej_unsupported_sys_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_sys;
	            timed_lane1_rej_unsupported_amo_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_amo;
	            timed_lane1_rej_unsupported_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_rej_unsupported_other;
            timed_lane1_waitcap_no_lock_opp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_no_lock_opp;
            timed_lane1_waitcap_block_lock_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_block_lock;
            timed_lane1_waitcap_accept_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_accept;
            timed_lane1_waitcap_lock_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_alu;
            timed_lane1_waitcap_lock_mem_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_mem;
            timed_lane1_waitcap_lock_mul_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_mul;
            timed_lane1_waitcap_lock_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_bjp;
            timed_lane1_waitcap_lock_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_other;
            timed_lane1_waitcap_lock_dep_lane0_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_dep_lane0;
            timed_lane1_waitcap_lock_dep_hdu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lane1_waitcap_lock_dep_hdu;
	            timed_current_side_pair_opp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_opp;
	            timed_current_side_pair_accept_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_accept;
	            timed_current_side_pair_rej_unsupported_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_unsupported;
	            timed_current_side_pair_rej_fifo_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_fifo;
	            timed_current_side_pair_rej_cant_issue_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_cant_issue;
	            timed_current_side_cant_raw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_raw;
	            timed_current_side_cant_dep_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_dep_wait;
	            timed_current_side_cant_waw_wait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_waw_wait;
	            timed_current_side_cant_bywait_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_bywait;
	            timed_current_side_cant_struct_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_struct;
	            timed_current_side_cant_wait_order_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_wait_order;
	            timed_current_side_cant_waw_hdu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_waw_hdu;
	            timed_current_side_cant_barrier_hdu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_barrier_hdu;
	            timed_current_side_cant_ctrl_barrier_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_ctrl_barrier;
	            timed_current_side_cant_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_cant_other;
	            timed_current_side_pair_rej_scoreboard_raw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_scoreboard_raw;
	            timed_current_side_pair_rej_mem_busy_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_mem_busy;
	            timed_current_side_pair_rej_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_pair_rej_other;
	            timed_current_side_rej_wait_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_bjp;
	            timed_current_side_rej_wait_load_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_load;
	            timed_current_side_rej_wait_store_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_store;
	            timed_current_side_rej_wait_mul_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_mul;
	            timed_current_side_rej_wait_div_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_div;
	            timed_current_side_rej_wait_csr_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_csr;
	            timed_current_side_rej_wait_sys_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_sys;
	            timed_current_side_rej_wait_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_wait_other;
	            timed_current_side_rej_current_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_bjp;
	            timed_current_side_rej_current_div_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_div;
		            timed_current_side_rej_current_csr_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_csr;
		            timed_current_side_rej_current_sys_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_sys;
		            timed_current_side_rej_current_amo_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_amo;
		            timed_current_side_rej_current_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_side_rej_current_other;
		            timed_wait_bjp_side_opp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_opp;
		            timed_wait_bjp_side_accept_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_accept;
		            timed_wait_bjp_side_cur_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_cur_alu;
		            timed_wait_bjp_side_alu_safe_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_alu_safe;
		            timed_wait_bjp_side_pred_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_pred;
		            timed_wait_bjp_side_unpred_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_unpred;
		            timed_wait_bjp_side_rej_unsupported_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_unsupported;
		            timed_wait_bjp_side_rej_fifo_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_fifo;
		            timed_wait_bjp_side_rej_cant_issue_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_cant_issue;
	            timed_wait_bjp_side_rej_scoreboard_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_scoreboard;
	            timed_wait_bjp_side_rej_mem_busy_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_mem_busy;
	            timed_wait_bjp_side_rej_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_other;
	            timed_wait_load_side_opp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_opp;
	            timed_wait_load_side_accept_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_accept;
	            timed_wait_load_side_cur_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_cur_alu;
	            timed_wait_load_side_alu_safe_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_alu_safe;
	            timed_wait_load_side_rej_unsupported_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_unsupported;
	            timed_wait_load_side_rej_fifo_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_fifo;
	            timed_wait_load_side_rej_cant_issue_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_cant_issue;
	            timed_wait_load_side_rej_scoreboard_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_scoreboard;
	            timed_wait_load_side_rej_mem_busy_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_mem_busy;
	            timed_wait_load_side_rej_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_other;
            timed_wait2_alu_side_opp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_opp;
            timed_wait2_alu_side_ready_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_ready;
            timed_wait2_alu_side_safe_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_safe;
            timed_wait2_alu_side_rej_not_alu_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_rej_not_alu;
            timed_wait2_alu_side_rej_not_ready_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_rej_not_ready;
            timed_wait2_alu_side_rej_waw_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_rej_waw;
            timed_wait2_alu_side_type_bjp_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_bjp;
            timed_wait2_alu_side_type_store_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_store;
            timed_wait2_alu_side_type_load_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_load;
            timed_wait2_alu_side_type_mul_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_mul;
            timed_wait2_alu_side_type_div_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_div;
            timed_wait2_alu_side_type_csr_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_csr;
            timed_wait2_alu_side_type_sys_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_sys;
            timed_wait2_alu_side_type_other_stop <= alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait2_alu_side_type_other;
	        end
	    endtask

    task automatic print_timed_region_metrics;
        begin
            if (timed_region_seen_start && timed_region_seen_stop) begin
                $display("TIMED_REGION_METRIC: cycles=%0d issue_cur=%0d issue_wait=%0d capture=%0d qstall=%0d raw=%0d waw=%0d barrier=%0d bywait=%0d wait_not_ready=%0d",
                         timed_cycle_stop - timed_cycle_start,
                         timed_dispatch_issue_cur_stop - timed_dispatch_issue_cur_start,
                         timed_dispatch_issue_wait_stop - timed_dispatch_issue_wait_start,
                         timed_dispatch_capture_stop - timed_dispatch_capture_start,
                         timed_dispatch_qstall_stop - timed_dispatch_qstall_start,
                         timed_dispatch_raw_stop - timed_dispatch_raw_start,
                         timed_dispatch_waw_stop - timed_dispatch_waw_start,
                         timed_dispatch_barrier_stop - timed_dispatch_barrier_start,
                         timed_dispatch_bywait_stop - timed_dispatch_bywait_start,
                         timed_dispatch_wait_not_ready_stop - timed_dispatch_wait_not_ready_start);
                $display("TIMED_QSTALL_METRIC: raw=%0d waw=%0d barrier=%0d bywait=%0d nonqueue=%0d waitfull=%0d",
                         timed_qstall_raw_stop - timed_qstall_raw_start,
                         timed_qstall_waw_stop - timed_qstall_waw_start,
                         timed_qstall_barrier_stop - timed_qstall_barrier_start,
                         timed_qstall_bywait_stop - timed_qstall_bywait_start,
                         timed_qstall_nonqueue_stop - timed_qstall_nonqueue_start,
                         timed_qstall_waitfull_stop - timed_qstall_waitfull_start);
                $display("TIMED_LOAD_RAW: q_alu=%0d q_mem=%0d q_bjp=%0d cap_alu=%0d cap_mem=%0d lsu_byp_alu=%0d lsu_byp_bjp=%0d lsu_byp_store=%0d",
                         timed_load_qstall_alu_stop - timed_load_qstall_alu_start,
                         timed_load_qstall_mem_stop - timed_load_qstall_mem_start,
                         timed_load_qstall_bjp_stop - timed_load_qstall_bjp_start,
                         timed_load_capture_alu_stop - timed_load_capture_alu_start,
                         timed_load_capture_mem_stop - timed_load_capture_mem_start,
                         timed_lsu_bypass_alu_stop - timed_lsu_bypass_alu_start,
                         timed_lsu_bypass_bjp_stop - timed_lsu_bypass_bjp_start,
                         timed_lsu_bypass_store_stop - timed_lsu_bypass_store_start);
                $display("TIMED_LOAD_RAW_NONQUEUE: mem_load=%0d mem_store=%0d barrier=%0d waw_wait=%0d waw_hdu=%0d struct=%0d store_block=%0d dep_wait=%0d other=%0d",
                         timed_load_nonqueue_mem_load_stop - timed_load_nonqueue_mem_load_start,
                         timed_load_nonqueue_mem_store_stop - timed_load_nonqueue_mem_store_start,
                         timed_load_nonqueue_barrier_stop - timed_load_nonqueue_barrier_start,
                         timed_load_nonqueue_waw_wait_stop - timed_load_nonqueue_waw_wait_start,
                         timed_load_nonqueue_waw_hdu_stop - timed_load_nonqueue_waw_hdu_start,
                         timed_load_nonqueue_struct_stop - timed_load_nonqueue_struct_start,
                         timed_load_nonqueue_store_block_stop - timed_load_nonqueue_store_block_start,
                         timed_load_nonqueue_dep_wait_stop - timed_load_nonqueue_dep_wait_start,
                         timed_load_nonqueue_other_stop - timed_load_nonqueue_other_start);
                $display("TIMED_LOAD_RAW_CHAINCOND: hit=%0d rd_rs1=%0d rd_rs2=%0d raw=%0d dep_any=%0d no_dep=%0d regwe=%0d rs1_re=%0d rs2_re=%0d",
                         timed_load_nonqueue_chain_hit_stop - timed_load_nonqueue_chain_hit_start,
                         timed_load_nonqueue_rd_eq_rs1_stop - timed_load_nonqueue_rd_eq_rs1_start,
                         timed_load_nonqueue_rd_eq_rs2_stop - timed_load_nonqueue_rd_eq_rs2_start,
                         timed_load_nonqueue_raw_blocked_stop - timed_load_nonqueue_raw_blocked_start,
                         timed_load_nonqueue_dep_any_stop - timed_load_nonqueue_dep_any_start,
                         timed_load_nonqueue_no_dep_any_stop - timed_load_nonqueue_no_dep_any_start,
                         timed_load_nonqueue_regwe_stop - timed_load_nonqueue_regwe_start,
                         timed_load_nonqueue_rs1_re_stop - timed_load_nonqueue_rs1_re_start,
                         timed_load_nonqueue_rs2_re_stop - timed_load_nonqueue_rs2_re_start);
                $display("TIMED_LOAD_RAW_CHAINDEP: rs1_wait=%0d rs2_wait=%0d rs1_wait2=%0d rs2_wait2=%0d waw_wait1=%0d waw_wait2=%0d",
                         timed_load_nonqueue_rs1_dep_wait_stop - timed_load_nonqueue_rs1_dep_wait_start,
                         timed_load_nonqueue_rs2_dep_wait_stop - timed_load_nonqueue_rs2_dep_wait_start,
                         timed_load_nonqueue_rs1_dep_wait2_stop - timed_load_nonqueue_rs1_dep_wait2_start,
                         timed_load_nonqueue_rs2_dep_wait2_stop - timed_load_nonqueue_rs2_dep_wait2_start,
                         timed_load_nonqueue_waw_wait1_stop - timed_load_nonqueue_waw_wait1_start,
                         timed_load_nonqueue_waw_wait2_stop - timed_load_nonqueue_waw_wait2_start);
                $display("TIMED_LSU_DETAIL: block_store=%0d same_word=%0d diff_word=%0d lat1=%0d lat2=%0d lat3=%0d lat4=%0d lat5p=%0d hot_hit=%0d",
                         timed_lsu_block_store_stop - timed_lsu_block_store_start,
                         timed_lsu_block_store_same_stop - timed_lsu_block_store_same_start,
                         timed_lsu_block_store_diff_stop - timed_lsu_block_store_diff_start,
                         timed_lsu_latency_1_stop - timed_lsu_latency_1_start,
                         timed_lsu_latency_2_stop - timed_lsu_latency_2_start,
                         timed_lsu_latency_3_stop - timed_lsu_latency_3_start,
                         timed_lsu_latency_4_stop - timed_lsu_latency_4_start,
                         timed_lsu_latency_5p_stop - timed_lsu_latency_5p_start,
                         timed_lsu_hot_cache_hit_stop - timed_lsu_hot_cache_hit_start);
                $display("TIMED_PENDING_LOAD_BJP: wait=%0d cur_alu=%0d alu_safe=%0d alu_regwe=%0d order_only=%0d alu_raw=%0d alu_waw=%0d alu_depwait=%0d alu_struct=%0d",
                         timed_pending_load_bjp_wait_stop - timed_pending_load_bjp_wait_start,
                         timed_pending_load_bjp_cur_alu_stop - timed_pending_load_bjp_cur_alu_start,
                         timed_pending_load_bjp_alu_safe_stop - timed_pending_load_bjp_alu_safe_start,
                         timed_pending_load_bjp_alu_regwe_stop - timed_pending_load_bjp_alu_regwe_start,
                         timed_pending_load_bjp_alu_order_only_stop - timed_pending_load_bjp_alu_order_only_start,
                         timed_pending_load_bjp_alu_raw_stop - timed_pending_load_bjp_alu_raw_start,
                         timed_pending_load_bjp_alu_waw_stop - timed_pending_load_bjp_alu_waw_start,
                         timed_pending_load_bjp_alu_depwait_stop - timed_pending_load_bjp_alu_depwait_start,
                         timed_pending_load_bjp_alu_struct_stop - timed_pending_load_bjp_alu_struct_start);
                $display("TIMED_BRANCH_METRIC: total=%0d cond=%0d pred=%0d rollback=%0d",
                         timed_bjp_total_stop - timed_bjp_total_start,
                         timed_bjp_cond_stop - timed_bjp_cond_start,
                         timed_bjp_pred_stop - timed_bjp_pred_start,
                         timed_bjp_rollback_stop - timed_bjp_rollback_start);
                $display("TIMED_LANE1_PAIR: opp=%0d accept=%0d opp_alu=%0d opp_mem=%0d opp_mul=%0d",
                         timed_lane1_pair_opp_stop - timed_lane1_pair_opp_start,
                         timed_lane1_pair_accept_stop - timed_lane1_pair_accept_start,
                         timed_lane1_pair_opp_alu_stop - timed_lane1_pair_opp_alu_start,
                         timed_lane1_pair_opp_mem_stop - timed_lane1_pair_opp_mem_start,
                         timed_lane1_pair_opp_mul_stop - timed_lane1_pair_opp_mul_start);
	                $display("TIMED_LANE1_PAIR_REJECT: lane0_nonalu=%0d unsupported=%0d nonseq=%0d wait_order=%0d fifo=%0d raw=%0d waw=%0d dep_lane0=%0d waw_lane0=%0d mem_busy=%0d other=%0d",
	                         timed_lane1_pair_rej_lane0_nonalu_stop - timed_lane1_pair_rej_lane0_nonalu_start,
	                         timed_lane1_pair_rej_unsupported_stop - timed_lane1_pair_rej_unsupported_start,
	                         timed_lane1_pair_rej_nonseq_stop - timed_lane1_pair_rej_nonseq_start,
	                         timed_lane1_pair_rej_wait_order_stop - timed_lane1_pair_rej_wait_order_start,
                         timed_lane1_pair_rej_fifo_stop - timed_lane1_pair_rej_fifo_start,
                         timed_lane1_pair_rej_raw_stop - timed_lane1_pair_rej_raw_start,
                         timed_lane1_pair_rej_waw_stop - timed_lane1_pair_rej_waw_start,
	                         timed_lane1_pair_rej_dep_lane0_stop - timed_lane1_pair_rej_dep_lane0_start,
	                         timed_lane1_pair_rej_waw_lane0_stop - timed_lane1_pair_rej_waw_lane0_start,
	                         timed_lane1_pair_rej_mem_busy_stop - timed_lane1_pair_rej_mem_busy_start,
	                         timed_lane1_pair_rej_other_stop - timed_lane1_pair_rej_other_start);
	                $display("TIMED_LANE1_DEP_LANE0_DETAIL: alu=%0d mem=%0d mul=%0d bjp=%0d other=%0d prod_alu=%0d prod_load=%0d prod_store=%0d prod_mul=%0d prod_bjp=%0d prod_other=%0d",
	                         timed_lane1_dep_lane0_alu_stop - timed_lane1_dep_lane0_alu_start,
	                         timed_lane1_dep_lane0_mem_stop - timed_lane1_dep_lane0_mem_start,
	                         timed_lane1_dep_lane0_mul_stop - timed_lane1_dep_lane0_mul_start,
	                         timed_lane1_dep_lane0_bjp_stop - timed_lane1_dep_lane0_bjp_start,
	                         timed_lane1_dep_lane0_other_stop - timed_lane1_dep_lane0_other_start,
	                         timed_lane1_dep_lane0_prod_alu_stop - timed_lane1_dep_lane0_prod_alu_start,
	                         timed_lane1_dep_lane0_prod_load_stop - timed_lane1_dep_lane0_prod_load_start,
	                         timed_lane1_dep_lane0_prod_store_stop - timed_lane1_dep_lane0_prod_store_start,
	                         timed_lane1_dep_lane0_prod_mul_stop - timed_lane1_dep_lane0_prod_mul_start,
	                         timed_lane1_dep_lane0_prod_bjp_stop - timed_lane1_dep_lane0_prod_bjp_start,
	                         timed_lane1_dep_lane0_prod_other_stop - timed_lane1_dep_lane0_prod_other_start);
		                $display("TIMED_LANE1_RAW_REJECT_DETAIL: alu=%0d mem=%0d mul=%0d bjp=%0d other=%0d",
		                         timed_lane1_pair_rej_raw_alu_stop - timed_lane1_pair_rej_raw_alu_start,
		                         timed_lane1_pair_rej_raw_mem_stop - timed_lane1_pair_rej_raw_mem_start,
		                         timed_lane1_pair_rej_raw_mul_stop - timed_lane1_pair_rej_raw_mul_start,
		                         timed_lane1_pair_rej_raw_bjp_stop - timed_lane1_pair_rej_raw_bjp_start,
		                         timed_lane1_pair_rej_raw_other_stop - timed_lane1_pair_rej_raw_other_start);
		                $display("TIMED_LANE1_RAW_PROD: alu=%0d load=%0d mul=%0d div=%0d bjp=%0d other=%0d",
		                         timed_lane1_raw_prod_alu,
		                         timed_lane1_raw_prod_load,
		                         timed_lane1_raw_prod_mul,
		                         timed_lane1_raw_prod_div,
		                         timed_lane1_raw_prod_bjp,
		                         timed_lane1_raw_prod_other);
		                $display("TIMED_LANE1_REJECT_DETAIL: lane0_bjp=%0d lane0_store=%0d lane0_load=%0d lane0_mul=%0d lane0_div=%0d lane0_csr=%0d lane0_sys=%0d lane0_other=%0d lane1_bjp=%0d lane1_div=%0d lane1_csr=%0d lane1_sys=%0d lane1_amo=%0d lane1_other=%0d",
	                         timed_lane1_rej_lane0_bjp_stop - timed_lane1_rej_lane0_bjp_start,
	                         timed_lane1_rej_lane0_store_stop - timed_lane1_rej_lane0_store_start,
	                         timed_lane1_rej_lane0_load_stop - timed_lane1_rej_lane0_load_start,
	                         timed_lane1_rej_lane0_mul_stop - timed_lane1_rej_lane0_mul_start,
	                         timed_lane1_rej_lane0_div_stop - timed_lane1_rej_lane0_div_start,
	                         timed_lane1_rej_lane0_csr_stop - timed_lane1_rej_lane0_csr_start,
	                         timed_lane1_rej_lane0_sys_stop - timed_lane1_rej_lane0_sys_start,
	                         timed_lane1_rej_lane0_other_stop - timed_lane1_rej_lane0_other_start,
	                         timed_lane1_rej_unsupported_bjp_stop - timed_lane1_rej_unsupported_bjp_start,
	                         timed_lane1_rej_unsupported_div_stop - timed_lane1_rej_unsupported_div_start,
	                         timed_lane1_rej_unsupported_csr_stop - timed_lane1_rej_unsupported_csr_start,
	                         timed_lane1_rej_unsupported_sys_stop - timed_lane1_rej_unsupported_sys_start,
	                         timed_lane1_rej_unsupported_amo_stop - timed_lane1_rej_unsupported_amo_start,
	                         timed_lane1_rej_unsupported_other_stop - timed_lane1_rej_unsupported_other_start);
                $display("TIMED_LANE1_WAITCAP_LOCK: no_lock_opp=%0d block_lock=%0d accept=%0d lock_alu=%0d lock_mem=%0d lock_mul=%0d lock_bjp=%0d lock_other=%0d dep_lane0=%0d dep_hdu=%0d",
                         timed_lane1_waitcap_no_lock_opp_stop - timed_lane1_waitcap_no_lock_opp_start,
                         timed_lane1_waitcap_block_lock_stop - timed_lane1_waitcap_block_lock_start,
                         timed_lane1_waitcap_accept_stop - timed_lane1_waitcap_accept_start,
                         timed_lane1_waitcap_lock_alu_stop - timed_lane1_waitcap_lock_alu_start,
                         timed_lane1_waitcap_lock_mem_stop - timed_lane1_waitcap_lock_mem_start,
                         timed_lane1_waitcap_lock_mul_stop - timed_lane1_waitcap_lock_mul_start,
                         timed_lane1_waitcap_lock_bjp_stop - timed_lane1_waitcap_lock_bjp_start,
                         timed_lane1_waitcap_lock_other_stop - timed_lane1_waitcap_lock_other_start,
                         timed_lane1_waitcap_lock_dep_lane0_stop - timed_lane1_waitcap_lock_dep_lane0_start,
                         timed_lane1_waitcap_lock_dep_hdu_stop - timed_lane1_waitcap_lock_dep_hdu_start);
	                $display("TIMED_CURRENT_SIDE_PAIR: opp=%0d accept=%0d unsupported=%0d fifo=%0d cant_issue=%0d scoreboard_raw=%0d mem_busy=%0d other=%0d",
	                         timed_current_side_pair_opp_stop - timed_current_side_pair_opp_start,
	                         timed_current_side_pair_accept_stop - timed_current_side_pair_accept_start,
	                         timed_current_side_pair_rej_unsupported_stop - timed_current_side_pair_rej_unsupported_start,
	                         timed_current_side_pair_rej_fifo_stop - timed_current_side_pair_rej_fifo_start,
	                         timed_current_side_pair_rej_cant_issue_stop - timed_current_side_pair_rej_cant_issue_start,
	                         timed_current_side_pair_rej_scoreboard_raw_stop - timed_current_side_pair_rej_scoreboard_raw_start,
	                         timed_current_side_pair_rej_mem_busy_stop - timed_current_side_pair_rej_mem_busy_start,
	                         timed_current_side_pair_rej_other_stop - timed_current_side_pair_rej_other_start);
	                $display("TIMED_CURRENT_SIDE_CANT_DETAIL: raw=%0d dep_wait=%0d waw_wait=%0d bywait=%0d struct=%0d wait_order=%0d waw_hdu=%0d barrier_hdu=%0d ctrl_barrier=%0d other=%0d",
	                         timed_current_side_cant_raw_stop - timed_current_side_cant_raw_start,
	                         timed_current_side_cant_dep_wait_stop - timed_current_side_cant_dep_wait_start,
	                         timed_current_side_cant_waw_wait_stop - timed_current_side_cant_waw_wait_start,
	                         timed_current_side_cant_bywait_stop - timed_current_side_cant_bywait_start,
	                         timed_current_side_cant_struct_stop - timed_current_side_cant_struct_start,
	                         timed_current_side_cant_wait_order_stop - timed_current_side_cant_wait_order_start,
	                         timed_current_side_cant_waw_hdu_stop - timed_current_side_cant_waw_hdu_start,
	                         timed_current_side_cant_barrier_hdu_stop - timed_current_side_cant_barrier_hdu_start,
	                         timed_current_side_cant_ctrl_barrier_stop - timed_current_side_cant_ctrl_barrier_start,
	                         timed_current_side_cant_other_stop - timed_current_side_cant_other_start);
	                $display("TIMED_CURRENT_SIDE_REJECT_DETAIL: wait_bjp=%0d wait_load=%0d wait_store=%0d wait_mul=%0d wait_div=%0d wait_csr=%0d wait_sys=%0d wait_other=%0d cur_bjp=%0d cur_div=%0d cur_csr=%0d cur_sys=%0d cur_amo=%0d cur_other=%0d",
	                         timed_current_side_rej_wait_bjp_stop - timed_current_side_rej_wait_bjp_start,
	                         timed_current_side_rej_wait_load_stop - timed_current_side_rej_wait_load_start,
	                         timed_current_side_rej_wait_store_stop - timed_current_side_rej_wait_store_start,
	                         timed_current_side_rej_wait_mul_stop - timed_current_side_rej_wait_mul_start,
	                         timed_current_side_rej_wait_div_stop - timed_current_side_rej_wait_div_start,
	                         timed_current_side_rej_wait_csr_stop - timed_current_side_rej_wait_csr_start,
	                         timed_current_side_rej_wait_sys_stop - timed_current_side_rej_wait_sys_start,
	                         timed_current_side_rej_wait_other_stop - timed_current_side_rej_wait_other_start,
	                         timed_current_side_rej_current_bjp_stop - timed_current_side_rej_current_bjp_start,
	                         timed_current_side_rej_current_div_stop - timed_current_side_rej_current_div_start,
	                         timed_current_side_rej_current_csr_stop - timed_current_side_rej_current_csr_start,
		                         timed_current_side_rej_current_sys_stop - timed_current_side_rej_current_sys_start,
		                         timed_current_side_rej_current_amo_stop - timed_current_side_rej_current_amo_start,
		                         timed_current_side_rej_current_other_stop - timed_current_side_rej_current_other_start);
	                $display("TIMED_WAIT_BJP_SIDE_PAIR: opp=%0d accept=%0d cur_alu=%0d alu_safe=%0d pred=%0d unpred=%0d rej_unsupported=%0d rej_fifo=%0d rej_cant_issue=%0d rej_scoreboard=%0d rej_mem_busy=%0d rej_other=%0d",
	                         timed_wait_bjp_side_opp_stop - timed_wait_bjp_side_opp_start,
	                         timed_wait_bjp_side_accept_stop - timed_wait_bjp_side_accept_start,
		                         timed_wait_bjp_side_cur_alu_stop - timed_wait_bjp_side_cur_alu_start,
		                         timed_wait_bjp_side_alu_safe_stop - timed_wait_bjp_side_alu_safe_start,
		                         timed_wait_bjp_side_pred_stop - timed_wait_bjp_side_pred_start,
		                         timed_wait_bjp_side_unpred_stop - timed_wait_bjp_side_unpred_start,
		                         timed_wait_bjp_side_rej_unsupported_stop - timed_wait_bjp_side_rej_unsupported_start,
		                         timed_wait_bjp_side_rej_fifo_stop - timed_wait_bjp_side_rej_fifo_start,
		                         timed_wait_bjp_side_rej_cant_issue_stop - timed_wait_bjp_side_rej_cant_issue_start,
	                         timed_wait_bjp_side_rej_scoreboard_stop - timed_wait_bjp_side_rej_scoreboard_start,
	                         timed_wait_bjp_side_rej_mem_busy_stop - timed_wait_bjp_side_rej_mem_busy_start,
	                         timed_wait_bjp_side_rej_other_stop - timed_wait_bjp_side_rej_other_start);
	                $display("TIMED_WAIT_LOAD_SIDE_PAIR: opp=%0d accept=%0d cur_alu=%0d alu_safe=%0d rej_unsupported=%0d rej_fifo=%0d rej_cant_issue=%0d rej_scoreboard=%0d rej_mem_busy=%0d rej_other=%0d",
	                         timed_wait_load_side_opp_stop - timed_wait_load_side_opp_start,
	                         timed_wait_load_side_accept_stop - timed_wait_load_side_accept_start,
	                         timed_wait_load_side_cur_alu_stop - timed_wait_load_side_cur_alu_start,
	                         timed_wait_load_side_alu_safe_stop - timed_wait_load_side_alu_safe_start,
	                         timed_wait_load_side_rej_unsupported_stop - timed_wait_load_side_rej_unsupported_start,
	                         timed_wait_load_side_rej_fifo_stop - timed_wait_load_side_rej_fifo_start,
	                         timed_wait_load_side_rej_cant_issue_stop - timed_wait_load_side_rej_cant_issue_start,
	                         timed_wait_load_side_rej_scoreboard_stop - timed_wait_load_side_rej_scoreboard_start,
	                         timed_wait_load_side_rej_mem_busy_stop - timed_wait_load_side_rej_mem_busy_start,
	                         timed_wait_load_side_rej_other_stop - timed_wait_load_side_rej_other_start);
                $display("TIMED_WAIT2_ALU_SIDE: opp=%0d ready=%0d safe=%0d rej_not_alu=%0d rej_not_ready=%0d rej_waw=%0d",
                         timed_wait2_alu_side_opp_stop - timed_wait2_alu_side_opp_start,
                         timed_wait2_alu_side_ready_stop - timed_wait2_alu_side_ready_start,
                         timed_wait2_alu_side_safe_stop - timed_wait2_alu_side_safe_start,
                         timed_wait2_alu_side_rej_not_alu_stop - timed_wait2_alu_side_rej_not_alu_start,
                         timed_wait2_alu_side_rej_not_ready_stop - timed_wait2_alu_side_rej_not_ready_start,
                         timed_wait2_alu_side_rej_waw_stop - timed_wait2_alu_side_rej_waw_start);
                $display("TIMED_WAIT2_ALU_SIDE_TYPE: bjp=%0d store=%0d load=%0d mul=%0d div=%0d csr=%0d sys=%0d other=%0d",
                         timed_wait2_alu_side_type_bjp_stop - timed_wait2_alu_side_type_bjp_start,
                         timed_wait2_alu_side_type_store_stop - timed_wait2_alu_side_type_store_start,
                         timed_wait2_alu_side_type_load_stop - timed_wait2_alu_side_type_load_start,
                         timed_wait2_alu_side_type_mul_stop - timed_wait2_alu_side_type_mul_start,
                         timed_wait2_alu_side_type_div_stop - timed_wait2_alu_side_type_div_start,
                         timed_wait2_alu_side_type_csr_stop - timed_wait2_alu_side_type_csr_start,
                         timed_wait2_alu_side_type_sys_stop - timed_wait2_alu_side_type_sys_start,
                         timed_wait2_alu_side_type_other_stop - timed_wait2_alu_side_type_other_start);
	            end else begin
                $display("TIMED_REGION_METRIC: unavailable start=%0d stop=%0d",
                         timed_region_seen_start, timed_region_seen_stop);
            end
        end
    endtask

    wire timed_commit_valid = `inst_commit_valid;
    wire [`INST_ADDR_WIDTH-1:0] timed_commit_pc = `inst_fifo[`inst_commit_id].inst_addr;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            timed_region_seen_start <= 1'b0;
            timed_region_seen_stop <= 1'b0;
        end else begin
            if (timed_commit_valid && !timed_region_seen_start &&
                (timed_commit_pc == coremark_timed_start_pc)) begin
                timed_region_seen_start <= 1'b1;
                capture_timed_region_start();
            end
            if (timed_commit_valid && timed_region_seen_start &&
                !timed_region_seen_stop && (timed_commit_pc == coremark_timed_stop_pc)) begin
                timed_region_seen_stop <= 1'b1;
                capture_timed_region_stop();
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_ifu_ar_fire <= 32'd0;
            perf_ifu_r_fire <= 32'd0;
            perf_ifu_inst_valid <= 32'd0;
            perf_ifu_jump_flush <= 32'd0;
            perf_ifu_pc_stall <= 32'd0;
            perf_ifu_addr_full <= 32'd0;
            perf_ifu_req_full <= 32'd0;
            perf_ifu_inst_buffered <= 32'd0;
            perf_lsu_ar_fire <= 32'd0;
            perf_lsu_r_fire <= 32'd0;
            perf_lsu_aw_fire <= 32'd0;
            perf_lsu_w_fire <= 32'd0;
            perf_lsu_input_full <= 32'd0;
            perf_lsu_read_full <= 32'd0;
            perf_lsu_write_full <= 32'd0;
        end else begin
            if (if_arvalid && if_arready) perf_ifu_ar_fire <= perf_ifu_ar_fire + 32'd1;
            if (if_rvalid && if_rready) perf_ifu_r_fire <= perf_ifu_r_fire + 32'd1;
            if (if_inst_valid) perf_ifu_inst_valid <= perf_ifu_inst_valid + 32'd1;
            if (if_jump_flag) perf_ifu_jump_flush <= perf_ifu_jump_flush + 32'd1;
            if (alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.pc_stall_o) begin
                perf_ifu_pc_stall <= perf_ifu_pc_stall + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.addr_fifo_full) begin
                perf_ifu_addr_full <= perf_ifu_addr_full + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.req_id_fifo_full) begin
                perf_ifu_req_full <= perf_ifu_req_full + 32'd1;
            end
            if (!alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.inst_fifo_empty) begin
                perf_ifu_inst_buffered <= perf_ifu_inst_buffered + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.M1_AXI_ARVALID &&
                alkaid_soc_top_0.u_core.M1_AXI_ARREADY) begin
                perf_lsu_ar_fire <= perf_lsu_ar_fire + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.M1_AXI_RVALID &&
                alkaid_soc_top_0.u_core.M1_AXI_RREADY) begin
                perf_lsu_r_fire <= perf_lsu_r_fire + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.M1_AXI_AWVALID &&
                alkaid_soc_top_0.u_core.M1_AXI_AWREADY) begin
                perf_lsu_aw_fire <= perf_lsu_aw_fire + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.M1_AXI_WVALID &&
                alkaid_soc_top_0.u_core.M1_AXI_WREADY) begin
                perf_lsu_w_fire <= perf_lsu_w_fire + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.input_fifo_full) begin
                perf_lsu_input_full <= perf_lsu_input_full + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_full) begin
                perf_lsu_read_full <= perf_lsu_read_full + 32'd1;
            end
            if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.write_fifo_full) begin
                perf_lsu_write_full <= perf_lsu_write_full + 32'd1;
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_bjp_total <= 32'd0;
            perf_bjp_cond <= 32'd0;
            perf_bjp_taken <= 32'd0;
            perf_bjp_pred <= 32'd0;
            perf_bjp_rollback <= 32'd0;
            perf_bjp_false_pos <= 32'd0;
            perf_bjp_false_neg <= 32'd0;
            perf_bjp_fwd_false_pos <= 32'd0;
            perf_bjp_fwd_false_neg <= 32'd0;
            perf_bjp_back_false_pos <= 32'd0;
            perf_bjp_back_false_neg <= 32'd0;
            perf_beq_false_pos <= 32'd0;
            perf_beq_false_neg <= 32'd0;
            perf_bne_false_pos <= 32'd0;
            perf_bne_false_neg <= 32'd0;
            perf_blt_false_pos <= 32'd0;
            perf_blt_false_neg <= 32'd0;
            perf_bltu_false_pos <= 32'd0;
            perf_bltu_false_neg <= 32'd0;
            perf_bge_false_pos <= 32'd0;
            perf_bge_false_neg <= 32'd0;
            perf_bgeu_false_pos <= 32'd0;
            perf_bgeu_false_neg <= 32'd0;
            perf_bjp_jal <= 32'd0;
            perf_bjp_jalr <= 32'd0;
            perf_bjp_fwd <= 32'd0;
            perf_bjp_fwd_taken <= 32'd0;
            perf_bjp_back <= 32'd0;
            perf_bjp_back_taken <= 32'd0;
            perf_beq_taken <= 32'd0;
            perf_bne_taken <= 32'd0;
            perf_blt_taken <= 32'd0;
            perf_bltu_taken <= 32'd0;
            perf_bge_taken <= 32'd0;
            perf_bgeu_taken <= 32'd0;
            perf_fwd_beq <= 32'd0;
            perf_fwd_beq_taken <= 32'd0;
            perf_fwd_bne <= 32'd0;
            perf_fwd_bne_taken <= 32'd0;
            perf_fwd_blt <= 32'd0;
            perf_fwd_blt_taken <= 32'd0;
            perf_fwd_bltu <= 32'd0;
            perf_fwd_bltu_taken <= 32'd0;
            perf_fwd_bge <= 32'd0;
            perf_fwd_bge_taken <= 32'd0;
            perf_fwd_bgeu <= 32'd0;
            perf_fwd_bgeu_taken <= 32'd0;
        end else if (exu_req_bjp) begin
            perf_bjp_total <= perf_bjp_total + 32'd1;
            if (!exu_bjp_jal && !exu_bjp_jalr) perf_bjp_cond <= perf_bjp_cond + 32'd1;
            if (exu_bjp_taken) perf_bjp_taken <= perf_bjp_taken + 32'd1;
            if (exu_bjp_pred) perf_bjp_pred <= perf_bjp_pred + 32'd1;
            if (exu_bjp_rollback) perf_bjp_rollback <= perf_bjp_rollback + 32'd1;
            if (branch_dbg && timed_region_seen_start && !timed_region_seen_stop &&
                exu_bjp_cond &&
                ((exu_bjp_pred && !exu_bjp_taken) ||
                 (!exu_bjp_pred && exu_bjp_taken))) begin
                $display("BJP_MISPRED cyc=%0d pc=0x%08x pred=%0d taken=%0d back=%0d type=%0d%d%d%d%d%d",
                         current_cycle,
                         alkaid_soc_top_0.u_core.u_exu.inst_addr_i,
                         exu_bjp_pred,
                         exu_bjp_taken,
                         exu_bjp_backward,
                         exu_bjp_beq,
                         exu_bjp_bne,
                         exu_bjp_blt,
                         exu_bjp_bltu,
                         exu_bjp_bge,
                         exu_bjp_bgeu);
            end
            if (exu_bjp_cond && exu_bjp_pred && !exu_bjp_taken) begin
                perf_bjp_false_pos <= perf_bjp_false_pos + 32'd1;
                if (exu_bjp_backward) begin
                    perf_bjp_back_false_pos <= perf_bjp_back_false_pos + 32'd1;
                end else begin
                    perf_bjp_fwd_false_pos <= perf_bjp_fwd_false_pos + 32'd1;
                end
                if (exu_bjp_beq) perf_beq_false_pos <= perf_beq_false_pos + 32'd1;
                if (exu_bjp_bne) perf_bne_false_pos <= perf_bne_false_pos + 32'd1;
                if (exu_bjp_blt) perf_blt_false_pos <= perf_blt_false_pos + 32'd1;
                if (exu_bjp_bltu) perf_bltu_false_pos <= perf_bltu_false_pos + 32'd1;
                if (exu_bjp_bge) perf_bge_false_pos <= perf_bge_false_pos + 32'd1;
                if (exu_bjp_bgeu) perf_bgeu_false_pos <= perf_bgeu_false_pos + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_pred && exu_bjp_taken) begin
                perf_bjp_false_neg <= perf_bjp_false_neg + 32'd1;
                if (exu_bjp_backward) begin
                    perf_bjp_back_false_neg <= perf_bjp_back_false_neg + 32'd1;
                end else begin
                    perf_bjp_fwd_false_neg <= perf_bjp_fwd_false_neg + 32'd1;
                end
                if (exu_bjp_beq) perf_beq_false_neg <= perf_beq_false_neg + 32'd1;
                if (exu_bjp_bne) perf_bne_false_neg <= perf_bne_false_neg + 32'd1;
                if (exu_bjp_blt) perf_blt_false_neg <= perf_blt_false_neg + 32'd1;
                if (exu_bjp_bltu) perf_bltu_false_neg <= perf_bltu_false_neg + 32'd1;
                if (exu_bjp_bge) perf_bge_false_neg <= perf_bge_false_neg + 32'd1;
                if (exu_bjp_bgeu) perf_bgeu_false_neg <= perf_bgeu_false_neg + 32'd1;
            end
            if (exu_bjp_jal) perf_bjp_jal <= perf_bjp_jal + 32'd1;
            if (exu_bjp_jalr) perf_bjp_jalr <= perf_bjp_jalr + 32'd1;
            if (exu_bjp_cond && exu_bjp_backward) perf_bjp_back <= perf_bjp_back + 32'd1;
            if (exu_bjp_cond && !exu_bjp_backward) perf_bjp_fwd <= perf_bjp_fwd + 32'd1;
            if (exu_bjp_cond && exu_bjp_backward && exu_bjp_taken) begin
                perf_bjp_back_taken <= perf_bjp_back_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_taken) begin
                perf_bjp_fwd_taken <= perf_bjp_fwd_taken + 32'd1;
            end
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_beq) perf_beq_taken <= perf_beq_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_bne) perf_bne_taken <= perf_bne_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_blt) perf_blt_taken <= perf_blt_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_bltu) perf_bltu_taken <= perf_bltu_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_bge) perf_bge_taken <= perf_bge_taken + 32'd1;
            if (exu_bjp_cond && exu_bjp_taken && exu_bjp_bgeu) perf_bgeu_taken <= perf_bgeu_taken + 32'd1;
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_beq) begin
                perf_fwd_beq <= perf_fwd_beq + 32'd1;
                if (exu_bjp_taken) perf_fwd_beq_taken <= perf_fwd_beq_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_bne) begin
                perf_fwd_bne <= perf_fwd_bne + 32'd1;
                if (exu_bjp_taken) perf_fwd_bne_taken <= perf_fwd_bne_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_blt) begin
                perf_fwd_blt <= perf_fwd_blt + 32'd1;
                if (exu_bjp_taken) perf_fwd_blt_taken <= perf_fwd_blt_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_bltu) begin
                perf_fwd_bltu <= perf_fwd_bltu + 32'd1;
                if (exu_bjp_taken) perf_fwd_bltu_taken <= perf_fwd_bltu_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_bge) begin
                perf_fwd_bge <= perf_fwd_bge + 32'd1;
                if (exu_bjp_taken) perf_fwd_bge_taken <= perf_fwd_bge_taken + 32'd1;
            end
            if (exu_bjp_cond && !exu_bjp_backward && exu_bjp_bgeu) begin
                perf_fwd_bgeu <= perf_fwd_bgeu + 32'd1;
                if (exu_bjp_taken) perf_fwd_bgeu_taken <= perf_fwd_bgeu_taken + 32'd1;
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            commit_hist_ptr <= 4'd0;
            for (h = 0; h < 16; h = h + 1) begin
                commit_pc_hist[h]   <= {`INST_ADDR_WIDTH{1'b0}};
                commit_inst_hist[h] <= {`INST_DATA_WIDTH{1'b0}};
            end
        end else if (`inst_commit_valid) begin
            commit_pc_hist[commit_hist_ptr]   <= `inst_fifo[`inst_commit_id].inst_addr;
            commit_inst_hist[commit_hist_ptr] <= `inst_fifo[`inst_commit_id].inst;
            commit_hist_ptr <= commit_hist_ptr + 4'd1;
        end
    end

    reg commit_dbg;
    initial commit_dbg = $test$plusargs("commit_dbg");

    always @(posedge clk) begin
        if (commit_dbg && `inst_commit_valid) begin
            $display("COMMIT_DBG cyc=%0d cid=%0d pc=0x%08x inst=0x%08x rd=x%0d data=0x%08x",
                     current_cycle, `inst_commit_id,
                     `inst_fifo[`inst_commit_id].inst_addr,
                     `inst_fifo[`inst_commit_id].inst,
                     `inst_wb_waddr, `inst_wb_data);
        end
    end

    reg dual_dbg;
    initial dual_dbg = $test$plusargs("dual_dbg");

    wire dual_dbg_window =
        (alkaid_soc_top_0.u_core.u_dispatch.dec_pc_i >= 32'h80000120 &&
         alkaid_soc_top_0.u_core.u_dispatch.dec_pc_i <= 32'h800001a0) ||
        (alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc >= 32'h80000120 &&
         alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc <= 32'h800001a0) ||
        (alkaid_soc_top_0.u_core.u_idu.inst_addr_i >= 32'h80000120 &&
         alkaid_soc_top_0.u_core.u_idu.inst_addr_i <= 32'h800001a0) ||
        (alkaid_soc_top_0.u_core.u_idu.pending_inst_addr >= 32'h80000120 &&
         alkaid_soc_top_0.u_core.u_idu.pending_inst_addr <= 32'h800001a0) ||
        (alkaid_soc_top_0.u_core.u_dispatch.dec_pc_i >= 32'h80000220 &&
         alkaid_soc_top_0.u_core.u_dispatch.dec_pc_i <= 32'h80000250) ||
        (alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc >= 32'h80000220 &&
         alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc <= 32'h80000250) ||
        (alkaid_soc_top_0.u_core.u_idu.inst_addr_i >= 32'h80000220 &&
         alkaid_soc_top_0.u_core.u_idu.inst_addr_i <= 32'h80000250) ||
        (alkaid_soc_top_0.u_core.u_idu.pending_inst_addr >= 32'h80000220 &&
         alkaid_soc_top_0.u_core.u_idu.pending_inst_addr <= 32'h80000250) ||
        (alkaid_soc_top_0.u_core.u_dispatch.dec_pc_i >= 32'h800002f0 &&
         alkaid_soc_top_0.u_core.u_dispatch.dec_pc_i <= 32'h80000320) ||
        (alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc >= 32'h800002f0 &&
         alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc <= 32'h80000320) ||
        (alkaid_soc_top_0.u_core.u_idu.inst_addr_i >= 32'h800002f0 &&
         alkaid_soc_top_0.u_core.u_idu.inst_addr_i <= 32'h80000320) ||
        (alkaid_soc_top_0.u_core.u_idu.pending_inst_addr >= 32'h800002f0 &&
         alkaid_soc_top_0.u_core.u_idu.pending_inst_addr <= 32'h80000320) ||
        (alkaid_soc_top_0.u_core.u_dispatch.dec_pc_i >= 32'h80000420 &&
         alkaid_soc_top_0.u_core.u_dispatch.dec_pc_i <= 32'h80000460) ||
        (alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc >= 32'h80000420 &&
         alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc <= 32'h80000460) ||
        (alkaid_soc_top_0.u_core.u_idu.inst_addr_i >= 32'h80000420 &&
         alkaid_soc_top_0.u_core.u_idu.inst_addr_i <= 32'h80000460) ||
        (alkaid_soc_top_0.u_core.u_idu.pending_inst_addr >= 32'h80000420 &&
         alkaid_soc_top_0.u_core.u_idu.pending_inst_addr <= 32'h80000460);

    always @(posedge clk) begin
        if (dual_dbg && dual_dbg_window) begin
            $display("DUAL_DBG cyc=%0d if0=0x%08x if1=0x%08x pvalid=%0d pactive=%0d pissue=%0d pcapt=%0d ppc=0x%08x l1acc=%0d l1dec=%0d idpc=0x%08x l1pc=0x%08x issue=%0d ipc=0x%08x cvalid=%0d grp=%0d can=%0d cblk=%0d qst=%0d dbk=%0d flush=%0d idst=%0d ctrlbar=%0d wait=%0d wready=%0d cap=%0d raw=%0d depwait=%0d bjppass=%0d l1pair=%0d rs1=x%0d r1re=%0d rs2=x%0d r2re=%0d d1v=%0d d1b=%0d d1id=%0d d2v=%0d d2b=%0d d2id=%0d bsrc1=%0d bsrc2=%0d bbank1=%0d bbank2=%0d exav=%0d exaid=%0d exab=%0d exad=0x%08x wbv=%0d wbid=%0d wbwe=%0d wbwa=x%0d wbwd=0x%08x",
                     current_cycle,
                     alkaid_soc_top_0.u_core.u_idu.inst_addr_i,
                     alkaid_soc_top_0.u_core.u_idu.inst1_addr_i,
                     alkaid_soc_top_0.u_core.u_idu.pending_valid,
                     alkaid_soc_top_0.u_core.u_idu.pending_replay_active,
                     alkaid_soc_top_0.u_core.u_idu.pending_issue,
                     alkaid_soc_top_0.u_core.u_idu.bundle_lane1_capture,
                     alkaid_soc_top_0.u_core.u_idu.pending_inst_addr,
                     alkaid_soc_top_0.u_core.u_idu.lane1_accept_i,
                     alkaid_soc_top_0.u_core.u_idu.lane1_decode_valid,
	                     alkaid_soc_top_0.u_core.u_dispatch.dec_pc_i,
	                     alkaid_soc_top_0.u_core.u_dispatch.lane1_dec_pc_i,
	                     alkaid_soc_top_0.u_core.u_dispatch.issue_accept,
	                     alkaid_soc_top_0.u_core.u_dispatch.issue_dec_pc,
	                     alkaid_soc_top_0.u_core.u_dispatch.current_inst_valid,
	                     alkaid_soc_top_0.u_core.u_dispatch.current_grp,
	                     alkaid_soc_top_0.u_core.u_dispatch.current_can_issue,
	                     alkaid_soc_top_0.u_core.u_dispatch.current_blocked,
	                     alkaid_soc_top_0.u_core.u_dispatch.queue_stall,
	                     alkaid_soc_top_0.u_core.u_dispatch.dispatch_blocked,
	                     alkaid_soc_top_0.u_core.u_dispatch.stall_flag_i[`CU_FLUSH],
	                     alkaid_soc_top_0.u_core.u_dispatch.stall_flag_i[`CU_STALL_ID],
	                     alkaid_soc_top_0.u_core.u_dispatch.control_barrier_busy_q,
	                     alkaid_soc_top_0.u_core.u_dispatch.wait_valid,
	                     alkaid_soc_top_0.u_core.u_dispatch.wait_ready,
                     alkaid_soc_top_0.u_core.u_dispatch.capture_current_pre,
                     alkaid_soc_top_0.u_core.u_dispatch.current_raw_blocked,
                     alkaid_soc_top_0.u_core.u_dispatch.current_dep_wait_queue,
                     alkaid_soc_top_0.u_core.u_dispatch.current_bjp_can_pass_wait,
                     alkaid_soc_top_0.u_core.u_dispatch.lane1_accept_o,
                     alkaid_soc_top_0.u_core.u_dispatch.reg1_raddr_i,
                     alkaid_soc_top_0.u_core.u_dispatch.rs1_re_i,
                     alkaid_soc_top_0.u_core.u_dispatch.reg2_raddr_i,
                     alkaid_soc_top_0.u_core.u_dispatch.rs2_re_i,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_rs1_dep_valid,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_rs1_dep_blocked,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_rs1_dep_id,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_rs2_dep_valid,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_rs2_dep_blocked,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_rs2_dep_id,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_bypass_src_op1,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_bypass_src_op2,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_bypass_bank_op1,
                     alkaid_soc_top_0.u_core.u_dispatch.hdu_bypass_bank_op2,
                     alkaid_soc_top_0.u_core.exu_alu_bypass_valid,
                     alkaid_soc_top_0.u_core.exu_alu_commit_id_o,
                     alkaid_soc_top_0.u_core.exu_alu_bypass_bank_o,
                     alkaid_soc_top_0.u_core.exu_alu_reg_wdata_o,
                     alkaid_soc_top_0.u_core.wbu_commit_valid_o,
                     alkaid_soc_top_0.u_core.wbu_commit_id_o,
                     alkaid_soc_top_0.u_core.wbu_reg_we_o,
                     alkaid_soc_top_0.u_core.wbu_reg_waddr_o,
                     alkaid_soc_top_0.u_core.wbu_reg_wdata_o);
        end
    end

    always @(posedge clk) begin
        if (dual_dbg && alkaid_soc_top_0.u_core.dispatch_req_bjp) begin
            $display("BRU_DBG cyc=%0d pc=0x%08x bne=%0d bgeu=%0d op1=0x%08x op2=0x%08x bsrc1=%0d bsrc2=%0d bbank1=%0d bbank2=%0d pass1=%0d pass2=%0d bdata1=0x%08x bdata2=0x%08x mux1=0x%08x mux2=0x%08x ab0=0x%08x ab1=0x%08x eq=%0d lts=%0d ltu=%0d brcond=%0d jump=%0d jaddr=0x%08x",
                     current_cycle,
                     alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                     alkaid_soc_top_0.u_core.dispatch_bjp_op_bne,
                     alkaid_soc_top_0.u_core.dispatch_bjp_op_bgeu,
                     alkaid_soc_top_0.u_core.dispatch_alu_op1,
                     alkaid_soc_top_0.u_core.dispatch_alu_op2,
                     alkaid_soc_top_0.u_core.dispatch_bypass_src_op1,
                     alkaid_soc_top_0.u_core.dispatch_bypass_src_op2,
                     alkaid_soc_top_0.u_core.dispatch_bypass_bank_op1,
                     alkaid_soc_top_0.u_core.dispatch_bypass_bank_op2,
                     alkaid_soc_top_0.u_core.u_exu.alu_pass_op1,
                     alkaid_soc_top_0.u_core.u_exu.alu_pass_op2,
                     alkaid_soc_top_0.u_core.u_exu.bypass_data_op1,
                     alkaid_soc_top_0.u_core.u_exu.bypass_data_op2,
                     alkaid_soc_top_0.u_core.u_exu.u_alu.mux_op1,
                     alkaid_soc_top_0.u_core.u_exu.u_alu.mux_op2,
                     alkaid_soc_top_0.u_core.u_exu.u_bypass_bank.alu_bank0,
                     alkaid_soc_top_0.u_core.u_exu.u_bypass_bank.alu_bank1,
                     alkaid_soc_top_0.u_core.u_exu.alu_compare_eq,
                     alkaid_soc_top_0.u_core.u_exu.alu_compare_lt_signed,
                     alkaid_soc_top_0.u_core.u_exu.alu_compare_lt_unsigned,
                     alkaid_soc_top_0.u_core.u_exu.u_bru.branch_cond,
                     alkaid_soc_top_0.u_core.exu_jump_flag_o,
                     alkaid_soc_top_0.u_core.exu_jump_addr_o);
        end
    end

`ifdef DEBUG_DISPLAY_REGS
    always @(posedge clk) begin
        if (`inst_commit_valid) begin
            $display("Cycle: %d, PC: 0x%08x, Inst: 0x%08x, Reg: x%02d, Data: 0x%08x",
                     current_cycle, `inst_fifo[`inst_commit_id].inst_addr,
                     `inst_fifo[`inst_commit_id].inst,
                     `inst_wb_waddr, `inst_wb_data);
        end
    end
`endif

`ifdef ENABLE_DUMP_EN
    reg dump_en_reg;
    assign dump_en = dump_en_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dump_en_reg <= 1'b0;
        end else begin
            // 支持dump使能区间
            if (cycle >= DUMP_START_CYCLE && cycle < DUMP_END_CYCLE) dump_en_reg <= 1'b1;
            else dump_en_reg <= 1'b0;
        end
    end
`else
    assign dump_en = 1'b1;
`endif

`ifdef ENABLE_PC_WRITE_TOHOST
    // 添加PC监控变量
    reg  [31:0] pc_write_to_host_cnt;
    reg  [31:0] pc_write_to_host_cycle;
    reg         pc_write_to_host_flag;
    reg  [`INST_ADDR_WIDTH-1:0] last_pc;  // 保留用于监测PC变化
    reg         test_summary_printed;
    // 周期计数器 - 同步更新last_pc和tohost监控状态，避免pc异步触发额外delta收敛
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            last_pc <= {`INST_ADDR_WIDTH{1'b0}};
            pc_write_to_host_cnt <= 32'b0;
            pc_write_to_host_flag <= 1'b0;
            pc_write_to_host_cycle <= 32'b0;
        end else begin
            if (pc == `PC_WRITE_TOHOST && pc != last_pc) begin
                pc_write_to_host_cnt <= pc_write_to_host_cnt + 1'b1;
                if (pc_write_to_host_flag == 1'b0) begin
                    pc_write_to_host_cycle <= current_cycle;  // 使用CSR获取的cycle值
                    pc_write_to_host_flag  <= 1'b1;
                end
            end
            last_pc <= pc;  // 仍然保留PC变化监测，用于触发to_host判断
        end
    end
`endif

    // 超时监控 - 使用mcycleh的最高位作为超时
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Reset logic
        end else begin
`ifndef NO_TIMEOUT
`ifndef DISABLE_TIMEOUT
            if (current_cycle[20] == 1'b1) begin
                $display("Time Out !!!");
                print_timed_region_metrics();
                $finish;
            end
`endif
`endif
        end
    end

    // PC卡死检测相关变量
    reg [`INST_ADDR_WIDTH-1:0] pc_last;
    localparam int unsigned PC_STUCK_LIMIT = `IS_RV64 ? 1024 : 100;
    reg [15:0] pc_stuck_cnt;
`ifdef ENABLE_PC_WRITE_TOHOST
    wire program_done_loop = 1'b0;
`else
    wire program_done_loop = (pc_last == PROGRAM_DONE_PC);
`endif

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc_last      <= {`INST_ADDR_WIDTH{1'b0}};
            pc_stuck_cnt <= 16'b0;
        end else begin
            // PC stuck detection: allow long RV64 divide/rem chains to retire.
            if (pc == pc_last) begin
                pc_stuck_cnt <= pc_stuck_cnt + 1'b1;
            end else begin
                pc_stuck_cnt <= 16'b0;
                pc_last      <= pc;
            end
            if (pc_stuck_cnt >= PC_STUCK_LIMIT[15:0]) begin
                if (program_done_loop) begin
                    ipc = (current_instructions > 0 && current_cycle > 0) ?
                          (current_instructions * 1.0) / current_cycle : 0.0;
                    coremark_score = (current_cycle > 0) ?
                                     (100000000.0 / current_cycle) : 0.0;
                    $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
                    $display("~~~~~~~~~~~~~ Program Done Loop Reached ~~~~~~~~~~~~~~~~");
                    $display("~~~~~~~~~~~~~~Total cycle_count value: %d ~~~~~~~~~~~~~",
                             current_cycle);
                    $display("~~~~~~~~~~Total instructions executed: %d ~~~~~~~~~~~~~",
                             current_instructions);
                    $display("~~~~~~~~~~~~~~~~~~ IPC value: %.4f ~~~~~~~~~~~~~~~~~~", ipc);
                    $display("PERF_METRIC: CYCLES=%-d INSTS=%-d IPC=%.4f", current_cycle,
                             current_instructions, ipc);
	                    $display("DISPATCH_METRIC: issue_cur=%0d issue_wait=%0d capture=%0d qstall=%0d raw=%0d waw=%0d barrier=%0d struct=%0d bywait=%0d wait_not_ready=%0d hdu_busy=%0d nonalu=%0d",
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_current,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_wait,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_current,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_queue_stall,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_raw_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_waw_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_struct_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_blocked_by_wait,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_not_ready,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_hdu_busy,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_hdu_non_alu_busy);
	                    $display("DISPATCH_OOO_METRIC: window=%0d issue=%0d order=%0d dep=%0d waw=%0d barrier=%0d raw=%0d",
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_ooo_window,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_current_ooo,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_ooo_block_order,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_ooo_block_dep,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_ooo_block_waw,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_ooo_block_barrier,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_ooo_block_raw);
	                    $display("DISPATCH_WAIT_METRIC: rs1=%0d rs2=%0d barrier=%0d dep_alu=%0d dep_mul=%0d dep_div=%0d dep_load=%0d dep_csr=%0d dep_other=%0d",
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_rs1_not_ready,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_rs2_not_ready,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_barrier,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_dep_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_dep_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_dep_div,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_dep_load,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_dep_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_dep_other);
                    $display("DISPATCH_QSTALL_METRIC: raw=%0d waw=%0d barrier=%0d bywait=%0d nonqueue=%0d waitfull=%0d struct=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_waw,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_barrier,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_bywait,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueueable,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_wait_full,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_struct);
                    $display("DISPATCH_QSTALL_NONQUEUE_DETAIL: bjp=%0d store=%0d barrier=%0d waw_wait=%0d waw_hdu=%0d dep_wait=%0d struct=%0d other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueue_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueue_store,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueue_barrier,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueue_waw_wait,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueue_waw_hdu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueue_dep_wait,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueue_struct,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_nonqueue_other);
                    $display("DISPATCH_BYWAIT_METRIC: order=%0d cur_barrier=%0d dep=%0d waw=%0d barrier_bjp=%0d barrier_full=%0d barrier_non_bjp=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bywait_order,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bywait_current_barrier,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bywait_dep,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bywait_waw,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_full,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp);
                    $display("BYWAIT_CURRENT_TYPE: bjp=%0d store=%0d csr=%0d sys=%0d illegal=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bywait_current_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bywait_current_store,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bywait_current_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bywait_current_sys,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bywait_current_illegal);
                    $display("BJP_BYWAIT_WAIT_GRP: alu=%0d mem_load=%0d mem_store=%0d mul=%0d div=%0d bjp=%0d csr=%0d sys=%0d other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_mem_load,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_mem_store,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_div,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_sys,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_other);
                    $display("BJP_BYWAIT_WAIT_DEP: alu=%0d mul=%0d div=%0d load=%0d csr=%0d other=%0d barrier=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_div,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_load,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_other,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_barrier);
                    $display("BARRIER_BUSY_TYPE: nonbjp_div=%0d nonbjp_load=%0d nonbjp_csr=%0d nonbjp_bjp=%0d nonbjp_other=%0d bjp_csr=%0d bjp_bjp=%0d bjp_other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_div,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_load,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_other,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_bjp_busy_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_bjp_busy_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_bjp_busy_other);
                    $display("BYPASS_HOLD_METRIC: rs1=%0d rs2=%0d alu=%0d mul=%0d load=%0d csr=%0d other=%0d lsu_direct_rs1=%0d lsu_direct_rs2=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bypass_hold_rs1,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bypass_hold_rs2,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bypass_hold_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bypass_hold_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bypass_hold_load,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bypass_hold_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bypass_hold_other,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_direct_rs1,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_direct_rs2);
                    $display("RAW_RELAY_CONSUMER_METRIC: alu=%0d bjp=%0d mul=%0d div=%0d csr=%0d mem_store=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_raw_relay_consumer_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_raw_relay_consumer_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_raw_relay_consumer_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_raw_relay_consumer_div,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_raw_relay_consumer_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_raw_relay_consumer_mem_store);
                    $display("LSU_BYPASS_CONSUMER: alu=%0d bjp=%0d store=%0d other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_store,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_other);
                    $display("ALU_RAW_METRIC: blocked=%0d qstall=%0d exu_bypass=%0d direct=%0d hold=%0d to_alu_blocked=%0d to_alu_qstall=%0d to_alu_bypass=%0d blocked_mem=%0d blocked_mul=%0d blocked_bjp=%0d blocked_other=%0d hold_miss=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_qstall,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_exu_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_direct_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_bypass_hold,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_to_alu_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_to_alu_qstall,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_to_alu_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_mem,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_other,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_hold_miss);
                    $display("CURRENT_RAW_BY_TYPE: block_alu=%0d block_mul=%0d block_div=%0d block_load=%0d block_csr=%0d block_other=%0d qstall_alu=%0d qstall_mul=%0d qstall_div=%0d qstall_load=%0d qstall_csr=%0d qstall_other=%0d capture_alu=%0d capture_mul=%0d capture_div=%0d capture_load=%0d capture_csr=%0d capture_other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_div,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_load,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_other,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_div,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_load,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_other,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_div,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_load,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_other);
                    $display("LOAD_RAW_QSTALL: alu=%0d mem=%0d mul=%0d bjp=%0d csr=%0d other=%0d nonqueue=%0d waitfull=%0d bywait=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_mem,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_csr,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_other,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_nonqueue,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_waitfull,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_bywait);
                    $display("LOAD_RAW_NONQUEUE: mem_load=%0d mem_store=%0d barrier=%0d waw_wait=%0d waw_hdu=%0d struct=%0d store_block=%0d dep_wait=%0d other=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_mem_load,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_mem_store,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_barrier,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_hdu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_struct,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_store_block,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_dep_wait,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_other);
                    $display("LOAD_RAW_CHAINCOND: hit=%0d rd_rs1=%0d rd_rs2=%0d raw=%0d dep_any=%0d no_dep=%0d regwe=%0d rs1_re=%0d rs2_re=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_chain_hit,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rd_eq_rs1,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rd_eq_rs2,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_raw_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_dep_any,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_no_dep_any,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_regwe,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_re,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_re);
                    $display("LOAD_RAW_CHAINDEP: rs1_wait=%0d rs2_wait=%0d rs1_wait2=%0d rs2_wait2=%0d waw_wait1=%0d waw_wait2=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_dep_wait,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_dep_wait,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_dep_wait2,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_dep_wait2,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait1,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait2);
	                    $display("LOAD_RAW_CAPTURE: alu=%0d mem=%0d mul=%0d bjp=%0d csr=%0d other=%0d",
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_mem,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_mul,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_csr,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_other);
                    $display("PENDING_LOAD_BJP_METRIC: wait=%0d cur_valid=%0d cur_alu=%0d cur_mem=%0d cur_bjp=%0d cur_other=%0d alu_safe=%0d alu_regwe=%0d order_only=%0d alu_raw=%0d alu_waw=%0d alu_depwait=%0d alu_struct=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_wait,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_cur_valid,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_cur_alu,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_cur_mem,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_cur_bjp,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_cur_other,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_safe,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_regwe,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_order_only,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_raw,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_waw,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_depwait,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_pending_load_bjp_alu_struct);
	                    $display("WAIT_BJP_SIDE_PAIR: opp=%0d accept=%0d cur_alu=%0d alu_safe=%0d pred=%0d unpred=%0d rej_unsupported=%0d rej_fifo=%0d rej_cant_issue=%0d rej_scoreboard=%0d rej_mem_busy=%0d rej_other=%0d",
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_opp,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_accept,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_cur_alu,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_alu_safe,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_pred,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_unpred,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_unsupported,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_fifo,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_cant_issue,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_scoreboard,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_mem_busy,
	                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_bjp_side_rej_other);
		                    $display("WAIT_LOAD_SIDE_PAIR: opp=%0d accept=%0d cur_alu=%0d alu_safe=%0d rej_unsupported=%0d rej_fifo=%0d rej_cant_issue=%0d rej_scoreboard=%0d rej_mem_busy=%0d rej_other=%0d",
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_opp,
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_accept,
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_cur_alu,
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_alu_safe,
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_unsupported,
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_fifo,
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_cant_issue,
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_scoreboard,
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_mem_busy,
		                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_wait_load_side_rej_other);
                    $display("DP_MIRROR_METRIC: uop0=%0d enq0=%0d drop0=%0d uop1=%0d enq1=%0d drop1=%0d issue0=%0d issue1=%0d commit0=%0d commit1=%0d stall=%0d pair_block=%0d full_rob=%0d full_iq=%0d full_lq=%0d full_sq=%0d full_br=%0d max_rob=%0d max_iq=%0d max_lq=%0d max_sq=%0d max_br=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_uop0_valid,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_enq0,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_drop0,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_uop1_valid,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_enq1,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_drop1,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_issue0,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_issue1,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_commit0,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_commit1,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_stall,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_pair_blocked,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_rob_full,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_iq_full,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_lq_full,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_sq_full,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_br_full,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_rob_max,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_iq_max,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_lq_max,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_sq_max,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_dp_br_max);
		                    $display("MUL_METRIC: req=%0d accept=%0d b2b=%0d result=%0d wb_stall=%0d buffer=%0d",
	                             alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_req_mul,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_accept,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_back_to_back_accept,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_result_valid,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_wb_stall,
                             alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_buffer_write);
                    $display("MUL_DEP_METRIC: alu_bypass=%0d capture_alu_bypass=%0d direct_bypass=%0d wait_bypass=%0d",
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_mul_alu_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_mul_alu_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_mul_direct_bypass,
                             alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_issue_mul_wait_bypass);
                    $display("WBU_METRIC: mul_alu_conflict=%0d mul_lsu_conflict=%0d mul_fifo=%0d alu_fifo=%0d commit2=%0d mul_write=%0d alu_write=%0d",
                             alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_mul_alu_conflict,
                             alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_mul_lsu_conflict,
                             alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_mul_fifo_push,
                             alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_alu_fifo_push,
                             alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_commit2,
                             alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_mul_write,
                             alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_alu_write);
                    $display("IFU_METRIC: ar=%0d r=%0d inst_valid=%0d jump=%0d pcstall=%0d addr_full=%0d req_full=%0d inst_buf=%0d",
                             perf_ifu_ar_fire, perf_ifu_r_fire, perf_ifu_inst_valid,
                             perf_ifu_jump_flush, perf_ifu_pc_stall, perf_ifu_addr_full,
                             perf_ifu_req_full, perf_ifu_inst_buffered);
                    $display("LSU_METRIC: ar=%0d r=%0d aw=%0d w=%0d input_full=%0d read_full=%0d write_full=%0d",
                             perf_lsu_ar_fire, perf_lsu_r_fire, perf_lsu_aw_fire,
                             perf_lsu_w_fire, perf_lsu_input_full, perf_lsu_read_full,
                             perf_lsu_write_full);
                    $display("LSU_DETAIL_METRIC: read_req=%0d block_store=%0d block_read_full=%0d wait_ready=%0d same_word=%0d diff_word=%0d lat1=%0d lat2=%0d lat3=%0d lat4=%0d lat5p=%0d wr_resp_cyc=%0d wr_fifo_cyc=%0d store_ovf=%0d hot_hit=%0d",
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_req_cycle,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_req_block_store,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_req_block_read_full,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_req_wait_ready,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_block_store_same_word,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_block_store_diff_word,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_1,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_2,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_3,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_4,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_read_latency_5p,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_write_resp_pending_cycle,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_write_fifo_nonempty_cycle,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_store_pending_overflow,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.u_exu_lsu_perf_probe.perf_hot_cache_hit);
                    $display("BRANCH_METRIC: total=%0d cond=%0d taken=%0d pred=%0d rollback=%0d jal=%0d jalr=%0d",
                             perf_bjp_total, perf_bjp_cond, perf_bjp_taken, perf_bjp_pred,
                             perf_bjp_rollback, perf_bjp_jal, perf_bjp_jalr);
                    $display("BRANCH_MISPRED_METRIC: false_pos=%0d false_neg=%0d fwd_fp=%0d fwd_fn=%0d back_fp=%0d back_fn=%0d",
                             perf_bjp_false_pos, perf_bjp_false_neg,
                             perf_bjp_fwd_false_pos, perf_bjp_fwd_false_neg,
                             perf_bjp_back_false_pos, perf_bjp_back_false_neg);
                    $display("BRANCH_MISPRED_BY_TYPE: beq=%0d/%0d bne=%0d/%0d blt=%0d/%0d bltu=%0d/%0d bge=%0d/%0d bgeu=%0d/%0d",
                             perf_beq_false_pos, perf_beq_false_neg,
                             perf_bne_false_pos, perf_bne_false_neg,
                             perf_blt_false_pos, perf_blt_false_neg,
                             perf_bltu_false_pos, perf_bltu_false_neg,
                             perf_bge_false_pos, perf_bge_false_neg,
                             perf_bgeu_false_pos, perf_bgeu_false_neg);
                    $display("BRANCH_PROFILE: fwd=%0d fwd_taken=%0d back=%0d back_taken=%0d beq_taken=%0d bne_taken=%0d blt_taken=%0d bltu_taken=%0d bge_taken=%0d bgeu_taken=%0d",
                             perf_bjp_fwd, perf_bjp_fwd_taken, perf_bjp_back,
                             perf_bjp_back_taken, perf_beq_taken, perf_bne_taken,
                             perf_blt_taken, perf_bltu_taken, perf_bge_taken,
                             perf_bgeu_taken);
                    $display("BRANCH_FWD_PROFILE: beq=%0d/%0d bne=%0d/%0d blt=%0d/%0d bltu=%0d/%0d bge=%0d/%0d bgeu=%0d/%0d",
                             perf_fwd_beq_taken, perf_fwd_beq,
                             perf_fwd_bne_taken, perf_fwd_bne,
                             perf_fwd_blt_taken, perf_fwd_blt,
                             perf_fwd_bltu_taken, perf_fwd_bltu,
                             perf_fwd_bge_taken, perf_fwd_bge,
                             perf_fwd_bgeu_taken, perf_fwd_bgeu);
                    $display("COREMARK_CYCLE_ESTIMATE: ITERATIONS_PER_SEC_AT_100MHZ=%.4f",
                             coremark_score);
                    print_timed_region_metrics();
                    $finish;
                end else begin
                    $display(
                        "PC stuck detection: PC has not changed for %0d cycles, simulation terminated!",
                        PC_STUCK_LIMIT);
                    $display("Dispatch PC value when stuck: 0x%0h", pc_last);
                    $display("IF PC: 0x%0h, IF inst_valid=%b, IF inst_addr=0x%0h, IF inst=0x%08x",
                             if_pc, if_inst_valid, if_inst_addr, if_inst);
                    $display("IF AXI: ARVALID=%b ARREADY=%b RVALID=%b RREADY=%b",
                             if_arvalid, if_arready, if_rvalid, if_rready);
                    $display("LSU AXI: ARVALID=%b ARREADY=%b ARADDR=0x%08x RVALID=%b RREADY=%b RDATA=0x%08x",
                             alkaid_soc_top_0.u_core.M1_AXI_ARVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_ARREADY,
                             alkaid_soc_top_0.u_core.M1_AXI_ARADDR,
                             alkaid_soc_top_0.u_core.M1_AXI_RVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_RREADY,
                             alkaid_soc_top_0.u_core.M1_AXI_RDATA);
                    $display("LSU AXI W: AWVALID=%b AWREADY=%b AWADDR=0x%08x WVALID=%b WREADY=%b WDATA=0x%08x WSTRB=%b BVALID=%b BREADY=%b",
                             alkaid_soc_top_0.u_core.M1_AXI_AWVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_AWREADY,
                             alkaid_soc_top_0.u_core.M1_AXI_AWADDR,
                             alkaid_soc_top_0.u_core.M1_AXI_WVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_WREADY,
                             alkaid_soc_top_0.u_core.M1_AXI_WDATA,
                             alkaid_soc_top_0.u_core.M1_AXI_WSTRB,
                             alkaid_soc_top_0.u_core.M1_AXI_BVALID,
                             alkaid_soc_top_0.u_core.M1_AXI_BREADY);
                    $display("LSU FIFO: in_count=%0d read_count=%0d wr=%b rd=%b same=0 rd_ptr=%0d wr_ptr=%0d",
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.input_fifo_count,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_count,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_wr_en,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_rd_en,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_rd_ptr,
                             alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_wr_ptr);
                    $display("BUS DMEM R: sel=%b cnt=%0d cnt_nxt=%0d RVALID=%b RREADY=%b trans=%b ARVALID=%b ARREADY=%b",
                             alkaid_soc_top_0.u_axi_interconnect.m1_select_dmem_r,
                             alkaid_soc_top_0.u_axi_interconnect.m1_dmem_r_outstanding_cnt,
                             alkaid_soc_top_0.u_axi_interconnect.m1_dmem_r_outstanding_cnt_nxt,
                             alkaid_soc_top_0.u_axi_interconnect.DMEM_AXI_RVALID,
                             alkaid_soc_top_0.u_axi_interconnect.DMEM_AXI_RREADY,
                             alkaid_soc_top_0.u_axi_interconnect.m1_dmem_r_trans,
                             alkaid_soc_top_0.u_axi_interconnect.DMEM_AXI_ARVALID,
                             alkaid_soc_top_0.u_axi_interconnect.DMEM_AXI_ARREADY);
                    $display("BUS APB W: is_apb=%b has_req=%b grant=%b sel_w=%b sel_b=%b aw_cnt=%0d w_cnt=%0d b_cnt=%0d OM_AWV=%b OM_AWR=%b OM_WV=%b OM_WR=%b OM_BV=%b OM_BR=%b",
                             alkaid_soc_top_0.u_axi_interconnect.is_m1_apb_w,
                             alkaid_soc_top_0.u_axi_interconnect.m1_has_apb_aw_req,
                             alkaid_soc_top_0.u_axi_interconnect.m1_apb_aw_grant,
                             alkaid_soc_top_0.u_axi_interconnect.m1_select_apb_w,
                             alkaid_soc_top_0.u_axi_interconnect.m1_select_apb_b,
                             alkaid_soc_top_0.u_axi_interconnect.m1_apb_w_outstanding_cnt,
                             alkaid_soc_top_0.u_axi_interconnect.m1_apb_w_outstanding_cnt_nxt,
                             alkaid_soc_top_0.u_axi_interconnect.m1_apb_b_outstanding_cnt,
                             alkaid_soc_top_0.S_AXI_AWVALID,
                             alkaid_soc_top_0.S_AXI_AWREADY,
                             alkaid_soc_top_0.S_AXI_WVALID,
                             alkaid_soc_top_0.S_AXI_WREADY,
                             alkaid_soc_top_0.S_AXI_BVALID,
                             alkaid_soc_top_0.S_AXI_BREADY);
                    $display("AXI2APB: wstate=%0d rstate=%0d apb_state=%0d awr=%b wr=%b bv=%b awaddr=0x%05x psel=%b pen=%b pwrite=%b paddr=0x%05x pready=%b devw=%b startw=%b donew=%b",
                             alkaid_soc_top_0.u_axi2apb.write_state,
                             alkaid_soc_top_0.u_axi2apb.read_state,
                             alkaid_soc_top_0.u_axi2apb.apb_state,
                             alkaid_soc_top_0.u_axi2apb.awready_reg,
                             alkaid_soc_top_0.u_axi2apb.wready_reg,
                             alkaid_soc_top_0.u_axi2apb.bvalid_reg,
                             alkaid_soc_top_0.u_axi2apb.awaddr_reg,
                             alkaid_soc_top_0.PSEL,
                             alkaid_soc_top_0.PENABLE,
                             alkaid_soc_top_0.PWRITE,
                             alkaid_soc_top_0.PADDR,
                             alkaid_soc_top_0.PREADY,
                             alkaid_soc_top_0.u_axi2apb.dev_sel_write,
                             alkaid_soc_top_0.u_axi2apb.apb_start_write,
                             alkaid_soc_top_0.u_axi2apb.apb_write_done);
                    $display("IF jump: jump=%b jump_addr=0x%0h branch_taken=%b branch_addr=0x%0h",
                             if_jump_flag, if_jump_addr, if_branch_taken, if_branch_addr);
                    $display("CTRL jump: jump=%b jump_addr=0x%0h", ctrl_jump_flag, ctrl_jump_addr);
                    $display("HDU: fifo_valid=%b fifo_latest=%b commit0=%b/%0d commit1=%b/%0d full=%b twofree=%b",
                             alkaid_soc_top_0.u_core.u_dispatch.u_hdu.fifo_valid,
                             alkaid_soc_top_0.u_core.u_dispatch.u_hdu.fifo_latest,
                             alkaid_soc_top_0.u_core.wbu_commit_valid_o,
                             alkaid_soc_top_0.u_core.wbu_commit_id_o,
                             alkaid_soc_top_0.u_core.wbu_commit2_valid_o,
                             alkaid_soc_top_0.u_core.wbu_commit2_id_o,
                             alkaid_soc_top_0.u_core.u_dispatch.u_hdu.fifo_full_o,
                             alkaid_soc_top_0.u_core.u_dispatch.u_hdu.fifo_two_free_o);
                    for (h = 0; h < 16; h = h + 1) begin
                        $display("Commit hist[%0d]: PC=0x%0h INST=0x%08x",
                                 h, commit_pc_hist[(commit_hist_ptr + h) & 4'hf],
                                 commit_inst_hist[(commit_hist_ptr + h) & 4'hf]);
                    end
                    print_timed_region_metrics();
                    $finish;
                end
            end
        end
    end

    // 测试用例解析
    initial begin
        $display("!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!");
        if ($value$plusargs("itcm_init=%s", testcase)) begin
            // 只输出有效的testcase内容
            display_testcase_name();
            $display("");
        end else begin
            $display("No itcm_init defined!");
            $finish;
        end

        // 初始化内存数组
        for (i = 0; i < ITCM_BYTE_SIZE; i = i + 1) begin
            itcm_prog_mem[i] = 8'h00;
        end
        for (i = 0; i < DTCM_BYTE_SIZE; i = i + 1) begin
            dtcm_prog_mem[i] = 8'h00;
        end

        // 从分割后的.verilog文件中读取字节数据
        $readmemh({testcase, "_itcm.verilog"}, itcm_prog_mem);
        $readmemh({testcase, "_dtcm.verilog"}, dtcm_prog_mem);

        // 处理小端序格式并更新到ITCM
        for (i = 0; i < ITCM_DEPTH; i = i + 1) begin  // 遍历ITCM的每个总线字
            `ITCM.mem_r[i] = {`BUS_DATA_WIDTH{1'b0}};
            for (j = 0; j < BUS_BYTES; j = j + 1) begin
                `ITCM.mem_r[i][j*8+:8] = itcm_prog_mem[i*BUS_BYTES+j];
            end
        end

        // 处理小端序格式并更新到DTCM
        for (i = 0; i < DTCM_DEPTH; i = i + 1) begin  // 遍历DTCM的每个总线字
            `DTCM.mem_r[i] = {`BUS_DATA_WIDTH{1'b0}};
            for (j = 0; j < BUS_BYTES; j = j + 1) begin
                `DTCM.mem_r[i][j*8+:8] = dtcm_prog_mem[i*BUS_BYTES+j];
            end
        end

        $display("Successfully loaded instructions to ITCM and data to DTCM");
        $display("ITCM 0x00: %h", `ITCM.mem_r[0]);
        $display("ITCM 0x01: %h", `ITCM.mem_r[1]);
        $display("ITCM 0x02: %h", `ITCM.mem_r[2]);
        $display("ITCM 0x03: %h", `ITCM.mem_r[3]);
        $display("ITCM 0x04: %h", `ITCM.mem_r[4]);
        $display("DTCM 0x00: %h", `DTCM.mem_r[0]);
        $display("DTCM 0x01: %h", `DTCM.mem_r[1]);
    end

`ifdef ENABLE_PC_WRITE_TOHOST
    // 对pc_write_to_host_cnt的变化进行监控
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            test_summary_printed <= 1'b0;
        end else if (!test_summary_printed && pc_write_to_host_cnt == 32'd2) begin
            test_summary_printed <= 1'b1;
            // 计算IPC - 使用CSR计数器
            ipc = (current_instructions > 0 && current_cycle > 0) ? 
                (current_instructions * 1.0) / current_cycle : 0.0;

            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~ Test Result Summary ~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            // 使用处理过的输出代替直接输出testcase
            $write("~TESTCASE: ");
            display_testcase_name();
            $display("~");
            $display("~~~~~~~~~~~~~~Total cycle_count value: %d ~~~~~~~~~~~~~", current_cycle);
            $display("~~~~~The test ending reached at cycle: %d ~~~~~~~~~~~~~",
                     pc_write_to_host_cycle);
            $display("~~~~~~~~~~Total instructions executed: %d ~~~~~~~~~~~~~",
                     current_instructions);
            $display("~~~~~~~~~~~~~~~~~~ IPC value: %.4f ~~~~~~~~~~~~~~~~~~", ipc);
            $display("~~~~~~~~~~~~~~~The final x3 Reg value: %d ~~~~~~~~~~~~~", x3);
            $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");

            if (x3 == 1) begin
                $display("~~~~~~~~~~~~~~~~~~~ TEST_PASS ~~~~~~~~~~~~~~~~~~~");
                $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
                $display("~~~~~~~~~ #####     ##     ####    #### ~~~~~~~~~");
                $display("~~~~~~~~~ #    #   #  #   #       #     ~~~~~~~~~");
                $display("~~~~~~~~~ #    #  #    #   ####    #### ~~~~~~~~~");
                $display("~~~~~~~~~ #####   ######       #       #~~~~~~~~~");
                $display("~~~~~~~~~ #       #    #  #    #  #    #~~~~~~~~~");
                $display("~~~~~~~~~ #       #    #   ####    #### ~~~~~~~~~");
                $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
            end else begin
                $display("~~~~~~~~~~~~~~~~~~~ TEST_FAIL ~~~~~~~~~~~~~~~~~~~~");
                $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
                $display("~~~~~~~~~~######    ##       #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#        #  #      #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#####   #    #     #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#       ######     #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#       #    #     #    #     ~~~~~~~~~~");
                $display("~~~~~~~~~~#       #    #     #    ######~~~~~~~~~~");
                $display("~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~");
                $display("fail testnum = %2d", x3);
                for (r = 0; r < 32; r = r + 1)
                $display("x%2d = 0x%x", r, gpr_value(r));
            end
            // 输出性能指标，方便脚本提取
            $display("PERF_METRIC: CYCLES=%-d INSTS=%-d IPC=%.4f", current_cycle,
                     current_instructions, ipc);
            $display("MUL_METRIC: req=%0d accept=%0d b2b=%0d result=%0d wb_stall=%0d buffer=%0d",
                     alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_req_mul,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_accept,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_back_to_back_accept,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_result_valid,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_wb_stall,
                     alkaid_soc_top_0.u_core.u_exu.u_mul.u_exu_mul_perf_probe.perf_buffer_write);
            $display("ALU_RAW_METRIC: blocked=%0d qstall=%0d exu_bypass=%0d direct=%0d hold=%0d to_alu_blocked=%0d to_alu_qstall=%0d to_alu_bypass=%0d blocked_mem=%0d blocked_mul=%0d blocked_bjp=%0d blocked_other=%0d hold_miss=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_qstall,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_exu_bypass,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_direct_bypass,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_bypass_hold,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_to_alu_blocked,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_to_alu_qstall,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_to_alu_bypass,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_mem,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_other,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_alu_raw_blocked_hold_miss);
            $display("CURRENT_RAW_BY_TYPE: block_alu=%0d block_mul=%0d block_div=%0d block_load=%0d block_csr=%0d block_other=%0d qstall_alu=%0d qstall_mul=%0d qstall_div=%0d qstall_load=%0d qstall_csr=%0d qstall_other=%0d capture_alu=%0d capture_mul=%0d capture_div=%0d capture_load=%0d capture_csr=%0d capture_other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_div,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_load,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_current_raw_other,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_div,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_load,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_qstall_raw_other,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_div,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_load,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_raw_other);
            $display("LOAD_RAW_QSTALL: alu=%0d mem=%0d mul=%0d bjp=%0d csr=%0d other=%0d nonqueue=%0d waitfull=%0d bywait=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_mem,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_csr,
	                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_other,
	                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_nonqueue,
	                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_waitfull,
	                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_qstall_bywait);
            $display("LOAD_RAW_NONQUEUE: mem_load=%0d mem_store=%0d barrier=%0d waw_wait=%0d waw_hdu=%0d struct=%0d store_block=%0d dep_wait=%0d other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_mem_load,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_mem_store,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_barrier,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_hdu,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_struct,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_store_block,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_dep_wait,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_other);
            $display("LOAD_RAW_CHAINCOND: hit=%0d rd_rs1=%0d rd_rs2=%0d raw=%0d dep_any=%0d no_dep=%0d regwe=%0d rs1_re=%0d rs2_re=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_chain_hit,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rd_eq_rs1,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rd_eq_rs2,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_raw_blocked,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_dep_any,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_no_dep_any,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_regwe,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_re,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_re);
            $display("LOAD_RAW_CHAINDEP: rs1_wait=%0d rs2_wait=%0d rs1_wait2=%0d rs2_wait2=%0d waw_wait1=%0d waw_wait2=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_dep_wait,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_dep_wait,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs1_dep_wait2,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_rs2_dep_wait2,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait1,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_load_raw_nonqueue_waw_wait2);
	            $display("LOAD_RAW_CAPTURE: alu=%0d mem=%0d mul=%0d bjp=%0d csr=%0d other=%0d",
	                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_mem,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_capture_load_other);
            $display("BARRIER_BUSY_TYPE: nonbjp_div=%0d nonbjp_load=%0d nonbjp_csr=%0d nonbjp_bjp=%0d nonbjp_other=%0d bjp_csr=%0d bjp_bjp=%0d bjp_other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_div,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_load,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_non_bjp_busy_other,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_bjp_busy_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_bjp_busy_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_barrier_bjp_busy_other);
            $display("BJP_BYWAIT_WAIT_GRP: alu=%0d mem_load=%0d mem_store=%0d mul=%0d div=%0d bjp=%0d csr=%0d sys=%0d other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_mem_load,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_mem_store,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_div,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_sys,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_other);
            $display("BJP_BYWAIT_WAIT_DEP: alu=%0d mul=%0d div=%0d load=%0d csr=%0d other=%0d barrier=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_mul,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_div,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_load,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_csr,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_dep_other,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_bjp_bywait_wait_barrier);
            $display("LSU_BYPASS_CONSUMER: alu=%0d bjp=%0d store=%0d other=%0d",
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_alu,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_bjp,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_store,
                     alkaid_soc_top_0.u_core.u_dispatch.u_dispatch_perf_probe.perf_lsu_bypass_consumer_other);
            $display("WBU_METRIC: mul_alu_conflict=%0d mul_lsu_conflict=%0d mul_fifo=%0d alu_fifo=%0d commit2=%0d mul_write=%0d alu_write=%0d",
                     alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_mul_alu_conflict,
                     alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_mul_lsu_conflict,
                     alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_mul_fifo_push,
                     alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_alu_fifo_push,
                     alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_commit2,
                     alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_mul_write,
                     alkaid_soc_top_0.u_core.u_wbu.u_wbu_perf_probe.perf_alu_write);
            print_timed_region_metrics();
            $finish;
        end
    end
`endif

    // 添加一个任务来显示处理过的testcase名称
    task automatic display_testcase_name;
        integer       i;
        reg     [7:0] ch;
        reg           printing;

        printing = 0;

        // 跳过前导空格和空字符
        for (i = 300; i >= 1; i = i - 1) begin
            ch = testcase[i*8-:8];

            // 如果找到有效字符，开始打印
            if (!printing && ch != " " && ch != 8'h00 && ch != 8'h20) begin
                printing = 1;
            end

            // 如果处于打印模式且碰到结束字符，则停止
            if (printing && (ch == 8'h00 || ch == 8'h0A)) begin
                printing = 0;
                // 完成打印
                break;
            end

            // 处于打印模式且有有效字符时输出
            if (printing && ch >= 8'h20) begin
                $write("%c", ch);
            end
        end
    endtask

    /*
`ifdef JTAGVPI
    wire jtag_TDI;
    wire jtag_TDO;
    wire jtag_TCK;
    wire jtag_TMS;
    assign jtag_TDI = tdi_i;
    assign tdo_o    = jtag_TDO;
    assign jtag_TCK = tck_i;
    assign jtag_TMS = tms_i;
`else
    wire jtag_TDI = 1'b0;
    wire jtag_TDO;
    wire jtag_TCK = 1'b0;
    wire jtag_TMS = 1'b0;
    wire jtag_TRST = 1'b0;
`endif
    */

    // 主时钟64分频，生成低速时钟 lfextclk
    wire       lfextclk;
    reg  [5:0] cnt;
    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) begin
            cnt <= 0;
        end else begin
            cnt <= cnt + 1;
        end
    end
    assign lfextclk = cnt[5];

    // 实例化顶层模块
    alioth_soc_top alkaid_soc_top_0 (
        .clk            (clk),
        .rst_n          (rst_n),
        .low_speed_clk_i(lfextclk),
        .gpio0_in_i     (32'b0),
        .gpio0_out_o    (),
        .gpio0_dir_o    (),
        .gpio1_in_i     (32'b0),
        .gpio1_out_o    (),
        .gpio1_dir_o    (),
        // UART端口连接
        .uart0_txd_o    (uart_tx),
        .uart0_rxd_i    (uart_rx)
    );

    // 添加可选的寄存器调试输出功能
`ifdef DEBUG_DISPLAY_REGS
    // 监控GPR寄存器写入
    wire        write_gpr_reg = alkaid_soc_top_0.u_core.u_gpr.we_i;
    wire [ 4:0] write_gpr_addr = alkaid_soc_top_0.u_core.u_gpr.waddr_i;

    // 监控CSR寄存器写入
    wire        write_csr_reg = alkaid_soc_top_0.u_core.u_csr.we_i;
    wire [31:0] write_csr_addr = alkaid_soc_top_0.u_core.u_csr.waddr_i;

    always @(posedge clk) begin
        if (write_gpr_reg && (write_gpr_addr == 5'd31)) begin
            $display("\n");
            $display("GPR Register Status:");
            for (r = 0; r < 32; r = r + 1)
            $display("x%2d = 0x%x", r, gpr_value(r));
        end else if (write_csr_reg && (write_csr_addr[11:0] == 12'hc00)) begin
            $display("\n");
            $display("CSR Register Status:");
            $display("cycle = 0x%x", alkaid_soc_top_0.u_core.u_csr.cycle[31:0]);
            $display("cycleh = 0x%x", alkaid_soc_top_0.u_core.u_csr.cycle[63:32]);
            $display("mtvec = 0x%x", alkaid_soc_top_0.u_core.u_csr.mtvec);
            $display("mstatus = 0x%x", alkaid_soc_top_0.u_core.u_csr.mstatus);
            $display("mepc = 0x%x", alkaid_soc_top_0.u_core.u_csr.mepc);
            $display("mie = 0x%x", alkaid_soc_top_0.u_core.u_csr.mie);
            $display("mcause = 0x%x", alkaid_soc_top_0.u_core.u_csr.mcause);
            $display("mscratch = 0x%x", alkaid_soc_top_0.u_core.u_csr.mscratch);
        end
    end
`endif

`ifdef ENABLE_IRQ_MONITOR
    // 监控swi变化并打印pc和cycle
    reg swi_last;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            swi_last <= 1'b0;
        end else begin
            if (swi != swi_last) begin
                $display("------------------------------------------------------------");
                $display("swi changed to %b at pc=0x%08x, cycle=%0d", swi, pc, cycle);
                $display("------------------------------------------------------------");
                swi_last <= swi;
            end
        end
    end

    // 监控timer_irq变化并打印pc和cycle
    reg timer_irq_last;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            timer_irq_last <= 1'b0;
        end else begin
            if (timer_irq != timer_irq_last) begin
                $display("------------------------------------------------------------");
                $display("timer_irq changed to %b at pc=0x%08x, cycle=%0d", timer_irq, pc, cycle);
                $display("------------------------------------------------------------");
                timer_irq_last <= timer_irq;
            end
        end
    end
`endif

`ifdef ENABLE_EXT_IRQ_MONITOR
    // 监控irq_sources和irq_valid变化
    reg [10:0] irq_sources_last;  // 修改为11位
    reg        irq_valid_last;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            irq_sources_last <= 11'b0;  // 修改为11位
            irq_valid_last   <= 1'b0;
        end else begin
            if (irq_sources != irq_sources_last) begin
                $display("------------------------------------------------------------");
                $display("irq_sources changed to %b at pc=0x%08x, cycle=%0d", irq_sources, pc,
                         cycle);
                $display("------------------------------------------------------------");
                irq_sources_last <= irq_sources;
            end
            if (irq_valid != irq_valid_last) begin
                $display("------------------------------------------------------------");
                $display("irq_valid changed to %b at pc=0x%08x, cycle=%0d", irq_valid, pc, cycle);
                $display("------------------------------------------------------------");
                irq_valid_last <= irq_valid;
            end
        end
    end

`endif

endmodule
