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

// 执行单元顶层模块
module exu #(
    parameter bit ENABLE_SUPERSCALAR = 1'b1
) (
    input wire clk,
    input wire rst_n,

    // from id_ex
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,
    input wire                        inst_len_2_i,
    input wire                        reg_we_i,
    input wire [ `REG_ADDR_WIDTH-1:0] reg_waddr_i,
    input wire                        csr_we_i,
    input wire [ `BUS_ADDR_WIDTH-1:0] csr_waddr_i,
    input wire [ `REG_DATA_WIDTH-1:0] csr_rdata_i,
    input wire                        int_assert_i,
    input wire                        int_jump_i,
    input wire [`INST_ADDR_WIDTH-1:0] int_addr_i,
    input wire                        mem_flush_i,
    input wire [ `REG_DATA_WIDTH-1:0] dec_imm_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    input wire alu_wb_ready_i,   // ALU写回握手信号
    input wire mul_wb_ready_i,   // MUL写回握手信号
    input wire div_wb_ready_i,   // DIV写回握手信号
    input wire csr_wb_ready_i,   // CSR写回握手信号
    input wire is_pred_branch_i, // 添加预测分支指令标志输入
    input wire is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_i,
    input wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_i,

    // from regs
    input wire [ `REG_DATA_WIDTH-1:0] reg1_rdata_i,

    input wire hazard_stall_i,  // 来自HDU的冒险暂停信号

    // 从顶层dispatch接收的信号
    // dispatch to ALU
    input wire                       req_alu_i,
    input wire [`REG_DATA_WIDTH-1:0] alu_op1_i,
    input wire [`REG_DATA_WIDTH-1:0] alu_op2_i,
    input wire [  `ALU_OP_WIDTH-1:0] alu_op_info_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_i,
    input wire                         bypass_bank_op1_i,
    input wire                         bypass_bank_op2_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op1_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op2_i,
    input wire                         lane1_bypass_bank_op1_i,
    input wire                         lane1_bypass_bank_op2_i,
    input wire                         alu_result_bank_i,
    input wire                         lane1_req_alu_i,
    input wire [ `REG_DATA_WIDTH-1:0]  lane1_alu_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0]  lane1_alu_op2_i,
    input wire [   `ALU_OP_WIDTH-1:0]  lane1_alu_op_info_i,
	    input wire                         lane1_alu_result_bank_i,
	    input wire                         lane1_req_bjp_i,
	    input wire                         lane1_bjp_op_jal_i,
	    input wire                         lane1_bjp_op_beq_i,
	    input wire                         lane1_bjp_op_bne_i,
	    input wire                         lane1_bjp_op_blt_i,
	    input wire                         lane1_bjp_op_bltu_i,
	    input wire                         lane1_bjp_op_bge_i,
	    input wire                         lane1_bjp_op_bgeu_i,
	    input wire                         lane1_bjp_op_jalr_i,
	    input wire [`INST_ADDR_WIDTH-1:0]  lane1_bjp_adder_result_i,
	    input wire                         lane1_is_pred_branch_i,
	    input wire                         lane1_is_pred_jalr_i,
		    input wire [`INST_ADDR_WIDTH-1:0]  lane1_pred_target_i,
		    input wire [`ALKAID_BPU_GHR_BITS-1:0] lane1_pred_history_i,
		    input wire [`ALKAID_BPU_CTR_BITS-1:0] lane1_pred_counter_i,
		    input wire [`INST_ADDR_WIDTH-1:0]  lane1_bjp_pc_i,
	    input wire [ `REG_DATA_WIDTH-1:0]  lane1_bjp_imm_i,
	    input wire                         lane1_bjp_inst_len_2_i,
	    input wire                         lane1_req_mul_i,
    input wire                         lane1_mul_op_mul_i,
    input wire                         lane1_mul_op_mulh_i,
    input wire                         lane1_mul_op_mulhsu_i,
    input wire                         lane1_mul_op_mulhu_i,
    input wire [ `REG_DATA_WIDTH-1:0]  lane1_mul_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0]  lane1_mul_op2_i,
    input wire                         lane1_req_mem_i,
    input wire                         lane1_mem_op_lb_i,
    input wire                         lane1_mem_op_lh_i,
    input wire                         lane1_mem_op_lw_i,
    input wire                         lane1_mem_op_lbu_i,
    input wire                         lane1_mem_op_lhu_i,
    input wire                         lane1_mem_op_lwu_i,
    input wire                         lane1_mem_op_ld_i,
    input wire                         lane1_mem_op_load_i,
    input wire                         lane1_mem_op_store_i,
    input wire                         lane1_mem_op_sb_i,
    input wire                         lane1_mem_op_sh_i,
    input wire                         lane1_mem_op_sw_i,
    input wire                         lane1_mem_op_sd_i,
    input wire [    `BUS_ADDR_WIDTH-1:0] lane1_mem_addr_i,
    input wire [    `REG_DATA_WIDTH-1:0] lane1_mem_wdata_i,
    input wire [(`BUS_DATA_WIDTH/8)-1:0] lane1_mem_wmask_i,
    input wire                         lane1_mem_misaligned_load_i,
    input wire                         lane1_mem_misaligned_store_i,
    input wire                         lane1_reg_we_i,
    input wire [  `REG_ADDR_WIDTH-1:0] lane1_reg_waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  lane1_commit_id_i,
    input wire                         lane1_alu_wb_ready_i,

    // dispatch to BJP
    input wire                        req_bjp_i,
    input wire                        bjp_op_jal_i,
    input wire                        bjp_op_beq_i,
    input wire                        bjp_op_bne_i,
    input wire                        bjp_op_blt_i,
    input wire                        bjp_op_bltu_i,
    input wire                        bjp_op_bge_i,
    input wire                        bjp_op_bgeu_i,
    input wire                        bjp_op_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i,
    input wire [$clog2(`OOO_ROB_DEPTH)-1:0] branch_rob_id_i,
    input wire [$clog2(`OOO_ROB_DEPTH)-1:0] lane1_branch_rob_id_i,
    // dispatch to MUL
    input wire [ `REG_DATA_WIDTH-1:0] mul_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] mul_op2_i,
    input wire                        mul_op_mul_i,
    input wire                        mul_op_mulh_i,
    input wire                        mul_op_mulhsu_i,
    input wire                        mul_op_mulhu_i,
    input wire                        req_mul_i,
    input wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id_i,

    // dispatch to DIV
    input wire [ `REG_DATA_WIDTH-1:0] div_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] div_op2_i,
    input wire                        div_op_div_i,
    input wire                        div_op_divu_i,
    input wire                        div_op_rem_i,
    input wire                        div_op_remu_i,
    input wire                        div_op_word_i,
    input wire                        req_div_i,
    input wire [`COMMIT_ID_WIDTH-1:0] div_commit_id_i,

    // dispatch to CSR
    input wire                       req_csr_i,
    input wire [`REG_DATA_WIDTH-1:0] csr_op1_i,
    input wire                       csr_csrrw_i,
    input wire                       csr_csrrs_i,
    input wire                       csr_csrrc_i,

    // dispatch to MEM
    input wire                           req_mem_i,
    input wire [   `COMMIT_ID_WIDTH-1:0] mem_commit_id_i,
    input wire                           mem_op_lb_i,
    input wire                           mem_op_lh_i,
    input wire                           mem_op_lw_i,
    input wire                           mem_op_lbu_i,
    input wire                           mem_op_lhu_i,
    input wire                           mem_op_lwu_i,
    input wire                           mem_op_ld_i,
    input wire                           mem_op_load_i,
    input wire                           mem_op_store_i,
    input wire                           mem_op_sb_i,
    input wire                           mem_op_sh_i,
    input wire                           mem_op_sw_i,
    input wire                           mem_op_sd_i,
    input wire                           mem_op_amo_i,
    input wire [`AMO_OP_WIDTH-1:0]       mem_amo_op_i,
    input wire                           mem_op_amo_d_i,
    input wire [    `BUS_ADDR_WIDTH-1:0] mem_addr_i,
    input wire [    `REG_DATA_WIDTH-1:0] mem_wdata_i,
    input wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_i,
    input wire                           mem_misaligned_load_i,
    input wire                           mem_misaligned_store_i,

    // dispatch to SYS
    input wire sys_op_nop_i,
    input wire sys_op_mret_i,
    input wire sys_op_ecall_i,
    input wire sys_op_ebreak_i,
    input wire sys_op_fence_i,
    input wire sys_op_dret_i,

    // 访存阻塞信号
    output wire mem_stall_o,

    // to regs
    output wire [ `REG_DATA_WIDTH-1:0] alu_reg_wdata_o,
    output wire                        alu_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] alu_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] alu_commit_id_o,
    output wire [ `REG_DATA_WIDTH-1:0] alu1_reg_wdata_o,
    output wire                        alu1_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] alu1_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] alu1_commit_id_o,

    output wire [ `REG_DATA_WIDTH-1:0] mul_reg_wdata_o,
    output wire                        mul_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] mul_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id_o,

    output wire [ `REG_DATA_WIDTH-1:0] div_reg_wdata_o,
    output wire                        div_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] div_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] div_commit_id_o,

    output wire [ `REG_DATA_WIDTH-1:0] lsu_reg_wdata_o,
    output wire                        lsu_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] lsu_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] lsu_commit_id_o,
    output wire                        alu_bypass_bank_o,
    output wire                        alu1_bypass_bank_o,
    output wire                        lsu_bypass_bank_o,
    output wire                        mul_bypass_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] mul_bypass_commit_id_o,
    output wire                        mul_bypass_bank_o,

    // CSR寄存器写数据输出
    output wire [ `REG_DATA_WIDTH-1:0] csr_reg_wdata_o,
    output wire [ `REG_ADDR_WIDTH-1:0] csr_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] csr_commit_id_o,
    output wire                        csr_reg_we_o,

    // to csr reg
    output wire [`REG_DATA_WIDTH-1:0] csr_wdata_o,
    output wire                       csr_we_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o,

    // to ctrl
    output wire                        stall_flag_o,
    output wire                        jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_addr_o,
    output wire                        fast_rollback_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] fast_rollback_addr_o,
    output wire [`INST_ADDR_WIDTH-1:0] fast_rollback_next_addr_o,
    output wire                        bp_update_valid_o,
    output wire [$clog2(`OOO_ROB_DEPTH)-1:0] bp_update_rob_id_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_update_target_o,
    output wire [`BP_KIND_WIDTH-1:0]   bp_update_kind_o,
    output wire                        bp_update_taken_o,
    output wire                        bp_update_redirect_o,
    output wire [`ALKAID_BPU_GHR_BITS-1:0] bp_update_history_o,
    output wire [`ALKAID_BPU_CTR_BITS-1:0] bp_update_counter_o,
    output wire                        bp_update_static_taken_o,
    output wire                        bp_update_backward_o,
    output wire                        jalr_update_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_o,
    output wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_o,

    // 输出LSU未完成传输事务信号
    output wire mem_store_busy_o,

    // 添加系统操作信号输出到顶层
    output wire exu_op_ecall_o,
    output wire exu_op_ebreak_o,
    output wire exu_op_mret_o,

    // misaligned信号输出
    output wire                       misaligned_load_o,
    output wire                       misaligned_store_o,
    output wire                       misaligned_fetch_o,
    // AXI-Lite接口
    output wire [`BUS_ADDR_WIDTH-1:0] M_AXI_AWADDR,
    output wire [                2:0] M_AXI_AWPROT,
    output wire                       M_AXI_AWVALID,
    input  wire                       M_AXI_AWREADY,

    output wire [    `BUS_DATA_WIDTH-1:0] M_AXI_WDATA,
    output wire [(`BUS_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,
    output wire                           M_AXI_WVALID,
    input  wire                           M_AXI_WREADY,

    input  wire [1:0] M_AXI_BRESP,
    input  wire       M_AXI_BVALID,
    output wire       M_AXI_BREADY,

    output wire [`BUS_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                2:0] M_AXI_ARPROT,
    output wire                       M_AXI_ARVALID,
    input  wire                       M_AXI_ARREADY,

    input  wire [`BUS_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                1:0] M_AXI_RRESP,
    input  wire                       M_AXI_RVALID,
    output wire                       M_AXI_RREADY
);
    localparam int BUS_BYTES = `BUS_DATA_WIDTH / 8;

    // 内部连线定义
    wire [`COMMIT_ID_WIDTH-1:0] alu_commit_id;

    wire lane1_mem_active = ENABLE_SUPERSCALAR && lane1_req_mem_i && !req_mem_i;
    wire lane1_mul_active = ENABLE_SUPERSCALAR && lane1_req_mul_i && !req_mul_i;
    wire effective_req_mem = req_mem_i || lane1_mem_active;
    wire effective_req_mul = req_mul_i || lane1_mul_active;
    wire [`COMMIT_ID_WIDTH-1:0] mem_commit_id =
        lane1_mem_active ? lane1_commit_id_i : mem_commit_id_i;
    wire [`REG_ADDR_WIDTH-1:0] mem_reg_waddr =
        lane1_mem_active ? lane1_reg_waddr_i : reg_waddr_i;
    wire [`COMMIT_ID_WIDTH-1:0] effective_mul_commit_id =
        lane1_mul_active ? lane1_commit_id_i : mul_commit_id_i;
    wire [`REG_ADDR_WIDTH-1:0] effective_mul_reg_waddr =
        lane1_mul_active ? lane1_reg_waddr_i : reg_waddr_i;

    // ALU握手相关信号
    wire                        alu_stall;

    // 新CSR握手相关信号
    wire                        csr_stall;

    wire                        alu_compare_eq;
    wire                        alu_compare_lt_signed;
    wire                        alu_compare_lt_unsigned;
    wire                        alu_reg_we;
    wire [ `REG_ADDR_WIDTH-1:0] alu_reg_waddr;
    wire                        alu1_stall;
    wire                        alu1_compare_eq;
    wire                        alu1_compare_lt_signed;
    wire                        alu1_compare_lt_unsigned;
    wire [ `REG_DATA_WIDTH-1:0] alu1_reg_wdata_raw;
    wire                        alu1_reg_we_raw;
    wire [ `REG_ADDR_WIDTH-1:0] alu1_reg_waddr_raw;
    wire [`COMMIT_ID_WIDTH-1:0] alu1_commit_id_raw;

    wire [ `REG_DATA_WIDTH-1:0] lsu_reg_wdata;
    wire                        lsu_reg_we;
    wire [ `REG_ADDR_WIDTH-1:0] lsu_reg_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] lsu_commit_id;

    wire                        bru_jump_flag;
    wire [`INST_ADDR_WIDTH-1:0] bru_jump_addr;
    wire                        bru_fast_rollback_valid;
    wire [`INST_ADDR_WIDTH-1:0] bru_fast_rollback_addr;
    wire [`INST_ADDR_WIDTH-1:0] bru_fast_rollback_next_addr;
    wire                        bru_bp_update_valid;
    wire [`INST_ADDR_WIDTH-1:0] bru_bp_update_pc;
    wire [`INST_ADDR_WIDTH-1:0] bru_bp_update_target;
    wire [`BP_KIND_WIDTH-1:0]   bru_bp_update_kind;
    wire                        bru_bp_update_taken;
    wire                        bru_bp_update_redirect;
    wire [`ALKAID_BPU_GHR_BITS-1:0] bru_bp_update_history;
    wire                        bru_bp_update_static_taken;
    wire                        bru_bp_update_backward;
    wire                        bru_jalr_update_valid;
    wire [`INST_ADDR_WIDTH-1:0] bru_jalr_update_pc;
    wire [`INST_ADDR_WIDTH-1:0] bru_jalr_update_target;
    reg                         bp_update_valid_r;
    reg  [$clog2(`OOO_ROB_DEPTH)-1:0] bp_update_rob_id_r;
    reg  [`INST_ADDR_WIDTH-1:0] bp_update_pc_r;
    reg  [`INST_ADDR_WIDTH-1:0] bp_update_target_r;
    reg  [`BP_KIND_WIDTH-1:0]   bp_update_kind_r;
    reg                         bp_update_taken_r;
    reg                         bp_update_redirect_r;
    reg  [`ALKAID_BPU_GHR_BITS-1:0] bp_update_history_r;
    reg  [`ALKAID_BPU_CTR_BITS-1:0] bp_update_counter_r;
    reg                         bp_update_static_taken_r;
    reg                         bp_update_backward_r;
    reg                         jalr_update_valid_r;
    reg  [`INST_ADDR_WIDTH-1:0] jalr_update_pc_r;
    reg  [`INST_ADDR_WIDTH-1:0] jalr_update_target_r;

    wire [ `REG_DATA_WIDTH-1:0] csr_unit_wdata;
    wire [ `REG_DATA_WIDTH-1:0] csr_unit_reg_wdata;

    wire                        mul_stall_flag;
    wire                        div_stall_flag;
    wire [ `REG_DATA_WIDTH-1:0] mul_reg_wdata;
    wire                        mul_reg_we;
    wire [ `REG_ADDR_WIDTH-1:0] mul_reg_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id;
    wire [ `REG_DATA_WIDTH-1:0] div_reg_wdata;
    wire                        div_reg_we;
    wire [ `REG_ADDR_WIDTH-1:0] div_reg_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] div_commit_id;

    assign lsu_reg_wdata_o = lsu_reg_wdata;
    assign lsu_reg_we_o    = lsu_reg_we;
    assign lsu_reg_waddr_o = lsu_reg_waddr;
    assign lsu_commit_id_o = lsu_commit_id;
    assign mul_bypass_valid_o = mul_reg_we && mul_wb_ready_i;
    assign mul_bypass_commit_id_o = mul_commit_id;
    wire bypass_op1_used = |bypass_src_op1_i;
    wire bypass_op2_used = |bypass_src_op2_i;
	    wire bjp_cond_compare =
	        req_bjp_i && (bjp_op_beq_i || bjp_op_bne_i || bjp_op_blt_i ||
	                      bjp_op_bltu_i || bjp_op_bge_i || bjp_op_bgeu_i);
`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    wire alu_pass_allowed = req_alu_i && !(bjp_op_jal_i || bjp_op_jalr_i);
`else
    wire alu_pass_allowed = req_alu_i && (!req_bjp_i || bjp_cond_compare);
`endif
    wire alu_pass_op1 = alu_pass_allowed && bypass_op1_used;
    wire alu_pass_op2 = alu_pass_allowed && bypass_op2_used;
    wire bjp_pass_op1 = 1'b0;
    wire mul_pass_op1 = req_mul_i && bypass_op1_used;
    wire mul_pass_op2 = req_mul_i && bypass_op2_used;
    wire mem_pass_op2 = req_mem_i && mem_op_store_i && bypass_op2_used;
    wire [`REG_DATA_WIDTH-1:0] bypass_data_op1;
    wire [`REG_DATA_WIDTH-1:0] bypass_data_op2;
    wire lane1_bypass_op1_used = ENABLE_SUPERSCALAR && (|lane1_bypass_src_op1_i);
    wire lane1_bypass_op2_used = ENABLE_SUPERSCALAR && (|lane1_bypass_src_op2_i);
	    wire [`REG_DATA_WIDTH-1:0] lane1_bypass_data_op1;
	    wire [`REG_DATA_WIDTH-1:0] lane1_bypass_data_op2;
	    wire bru_use_lane1 = ENABLE_SUPERSCALAR && lane1_req_bjp_i && !req_bjp_i;
	    wire bru_req_bjp = req_bjp_i || (ENABLE_SUPERSCALAR && lane1_req_bjp_i);
	    wire bru_op_jal = bru_use_lane1 ? lane1_bjp_op_jal_i : bjp_op_jal_i;
	    wire bru_op_beq = bru_use_lane1 ? lane1_bjp_op_beq_i : bjp_op_beq_i;
	    wire bru_op_bne = bru_use_lane1 ? lane1_bjp_op_bne_i : bjp_op_bne_i;
	    wire bru_op_blt = bru_use_lane1 ? lane1_bjp_op_blt_i : bjp_op_blt_i;
	    wire bru_op_bltu = bru_use_lane1 ? lane1_bjp_op_bltu_i : bjp_op_bltu_i;
	    wire bru_op_bge = bru_use_lane1 ? lane1_bjp_op_bge_i : bjp_op_bge_i;
	    wire bru_op_bgeu = bru_use_lane1 ? lane1_bjp_op_bgeu_i : bjp_op_bgeu_i;
	    wire bru_op_jalr = bru_use_lane1 ? lane1_bjp_op_jalr_i : bjp_op_jalr_i;
	    wire [`INST_ADDR_WIDTH-1:0] bru_bjp_adder_result =
	        bru_use_lane1 ? lane1_bjp_adder_result_i : bjp_adder_result_i;
	    wire bru_is_pred_branch =
	        bru_use_lane1 ? lane1_is_pred_branch_i : is_pred_branch_i;
	    wire bru_is_pred_jalr =
	        bru_use_lane1 ? lane1_is_pred_jalr_i : is_pred_jalr_i;
	    wire [`INST_ADDR_WIDTH-1:0] bru_pred_target =
	        bru_use_lane1 ? lane1_pred_target_i : pred_target_i;
		    wire [`ALKAID_BPU_GHR_BITS-1:0] bru_pred_history =
		        bru_use_lane1 ? lane1_pred_history_i : pred_history_i;
		    wire [`ALKAID_BPU_CTR_BITS-1:0] bru_pred_counter =
		        bru_use_lane1 ? lane1_pred_counter_i : pred_counter_i;
		    wire [`INST_ADDR_WIDTH-1:0] bru_pc =
	        bru_use_lane1 ? lane1_bjp_pc_i : inst_addr_i;
	    wire [$clog2(`OOO_ROB_DEPTH)-1:0] bru_rob_id =
	        bru_use_lane1 ? lane1_branch_rob_id_i : branch_rob_id_i;
	    wire [`REG_DATA_WIDTH-1:0] bru_imm =
	        bru_use_lane1 ? lane1_bjp_imm_i : dec_imm_i;
	    wire bru_inst_len_2 =
	        bru_use_lane1 ? lane1_bjp_inst_len_2_i : inst_len_2_i;
	    wire [`REG_DATA_WIDTH-1:0] bru_rs1_rdata =
	        bru_use_lane1 ? lane1_alu_op1_i : reg1_rdata_i;
	    wire bru_compare_eq =
	        bru_use_lane1 ? alu1_compare_eq : alu_compare_eq;
	    wire bru_compare_lt_signed =
	        bru_use_lane1 ? alu1_compare_lt_signed : alu_compare_lt_signed;
	    wire bru_compare_lt_unsigned =
	        bru_use_lane1 ? alu1_compare_lt_unsigned : alu_compare_lt_unsigned;
    wire primary_branch_redirect_kill_alu1 =
        ENABLE_SUPERSCALAR && req_bjp_i && !bru_use_lane1 &&
        bru_jump_flag && lane1_req_alu_i;

    assign alu1_reg_wdata_o = alu1_reg_wdata_raw;
    assign alu1_reg_we_o = alu1_reg_we_raw && !primary_branch_redirect_kill_alu1;
    assign alu1_reg_waddr_o = alu1_reg_waddr_raw;
    assign alu1_commit_id_o = alu1_commit_id_raw;

`ifndef SYNTHESIS
    always_ff @(posedge clk) begin
        if ($test$plusargs("dual_dbg") &&
            (lane1_req_alu_i || alu1_reg_we_raw || alu1_reg_we_o ||
             primary_branch_redirect_kill_alu1)) begin
            $display("EXU_ALU1 t=%0t req=%0b raw_we=%0b we=%0b kill=%0b cid=%0d rd=%0d op1=0x%08h op2=0x%08h data=0x%08h",
                     $time, lane1_req_alu_i, alu1_reg_we_raw,
                     alu1_reg_we_o, primary_branch_redirect_kill_alu1,
                     alu1_commit_id_raw, alu1_reg_waddr_raw,
                     lane1_alu_op1_i, lane1_alu_op2_i, alu1_reg_wdata_raw);
        end
    end
`endif

    exu_bypass_bank u_bypass_bank (
        .clk                (clk),
        .alu_write_en_i     (alu_reg_we_o),
        .alu_write_bank_i   (alu_result_bank_i),
        .alu_write_data_i   (alu_reg_wdata_o),
        .alu1_write_en_i    (alu1_reg_we_o),
        .alu1_write_bank_i  (lane1_alu_result_bank_i),
        .alu1_write_data_i  (alu1_reg_wdata_o),
        .lsu_write_en_i     (lsu_reg_we),
        .lsu_write_data_i   (lsu_reg_wdata),
        .mul_write_en_i     (mul_bypass_valid_o),
        .mul_write_data_i   (mul_reg_wdata),
        .bypass_src_op1_i   (bypass_src_op1_i),
        .bypass_src_op2_i   (bypass_src_op2_i),
        .bypass_bank_op1_i  (bypass_bank_op1_i),
        .bypass_bank_op2_i  (bypass_bank_op2_i),
        .lane1_bypass_src_op1_i(lane1_bypass_src_op1_i),
        .lane1_bypass_src_op2_i(lane1_bypass_src_op2_i),
        .lane1_bypass_bank_op1_i(lane1_bypass_bank_op1_i),
        .lane1_bypass_bank_op2_i(lane1_bypass_bank_op2_i),
        .bypass_data_op1_o  (bypass_data_op1),
        .bypass_data_op2_o  (bypass_data_op2),
        .lane1_bypass_data_op1_o(lane1_bypass_data_op1),
        .lane1_bypass_data_op2_o(lane1_bypass_data_op2),
        .alu_bypass_bank_o  (alu_bypass_bank_o),
        .alu1_bypass_bank_o (alu1_bypass_bank_o),
        .lsu_bypass_bank_o  (lsu_bypass_bank_o),
        .mul_bypass_bank_o  (mul_bypass_bank_o)
    );

    // misaligned_fetch信号连线
    wire misaligned_fetch_bru;
    // wire misaligned_fetch_alu; // 目前ALU不产生该信号，仅作为输入

    wire effective_mem_op_lb = lane1_mem_active ? lane1_mem_op_lb_i : mem_op_lb_i;
    wire effective_mem_op_lh = lane1_mem_active ? lane1_mem_op_lh_i : mem_op_lh_i;
    wire effective_mem_op_lw = lane1_mem_active ? lane1_mem_op_lw_i : mem_op_lw_i;
    wire effective_mem_op_lbu = lane1_mem_active ? lane1_mem_op_lbu_i : mem_op_lbu_i;
    wire effective_mem_op_lhu = lane1_mem_active ? lane1_mem_op_lhu_i : mem_op_lhu_i;
    wire effective_mem_op_lwu = lane1_mem_active ? lane1_mem_op_lwu_i : mem_op_lwu_i;
    wire effective_mem_op_ld = lane1_mem_active ? lane1_mem_op_ld_i : mem_op_ld_i;
    wire effective_mem_op_load = lane1_mem_active ? lane1_mem_op_load_i : mem_op_load_i;
    wire effective_mem_op_store = lane1_mem_active ? lane1_mem_op_store_i : mem_op_store_i;
    wire effective_mem_op_sb = lane1_mem_active ? lane1_mem_op_sb_i : mem_op_sb_i;
    wire effective_mem_op_sh = lane1_mem_active ? lane1_mem_op_sh_i : mem_op_sh_i;
    wire effective_mem_op_sw = lane1_mem_active ? lane1_mem_op_sw_i : mem_op_sw_i;
    wire effective_mem_op_sd = lane1_mem_active ? lane1_mem_op_sd_i : mem_op_sd_i;
    wire effective_mem_op_amo = lane1_mem_active ? 1'b0 : mem_op_amo_i;
    wire [`AMO_OP_WIDTH-1:0] effective_mem_amo_op =
        lane1_mem_active ? `AMO_OP_NONE : mem_amo_op_i;
    wire effective_mem_op_amo_d = lane1_mem_active ? 1'b0 : mem_op_amo_d_i;
    wire [(`BUS_DATA_WIDTH/8)-1:0] effective_mem_wmask =
        lane1_mem_active ? lane1_mem_wmask_i : mem_wmask_i;
    wire effective_mem_misaligned_load =
        lane1_mem_active ? lane1_mem_misaligned_load_i : mem_misaligned_load_i;
    wire effective_mem_misaligned_store =
        lane1_mem_active ? lane1_mem_misaligned_store_i : mem_misaligned_store_i;

    wire agu_mem_op_lb = effective_req_mem && effective_mem_op_lb;
    wire agu_mem_op_lh = effective_req_mem && effective_mem_op_lh;
    wire agu_mem_op_lw = effective_req_mem && effective_mem_op_lw;
    wire agu_mem_op_lbu = effective_req_mem && effective_mem_op_lbu;
    wire agu_mem_op_lhu = effective_req_mem && effective_mem_op_lhu;
    wire agu_mem_op_lwu = `IS_RV64 ? (effective_req_mem && effective_mem_op_lwu) : 1'b0;
    wire agu_mem_op_ld = `IS_RV64 ? (effective_req_mem && effective_mem_op_ld) : 1'b0;
    wire agu_mem_op_load = effective_req_mem && effective_mem_op_load;
    wire agu_mem_op_store = effective_req_mem && effective_mem_op_store;
    wire agu_mem_op_sb = effective_req_mem && effective_mem_op_sb;
    wire agu_mem_op_sh = effective_req_mem && effective_mem_op_sh;
    wire agu_mem_op_sw = effective_req_mem && effective_mem_op_sw;
    wire agu_mem_op_sd = `IS_RV64 ? (effective_req_mem && effective_mem_op_sd) : 1'b0;
    wire [`BUS_ADDR_WIDTH-1:0] lsu_mem_addr =
        lane1_mem_active ? lane1_mem_addr_i : mem_addr_i;
    wire lane1_mem_pass_op2 =
        lane1_mem_active && lane1_mem_op_store_i && lane1_bypass_op2_used;
    wire [`REG_DATA_WIDTH-1:0] lsu_store_rs2_data =
        lane1_mem_active ? (lane1_mem_pass_op2 ? lane1_bypass_data_op2 :
                                                lane1_mem_wdata_i) :
	        mem_pass_op2 ? bypass_data_op2 : mem_wdata_i;
    wire [`REG_DATA_WIDTH-1:0] lsu_store_sb_data = {BUS_BYTES{lsu_store_rs2_data[7:0]}};
    wire [`REG_DATA_WIDTH-1:0] lsu_store_sh_data = {(BUS_BYTES / 2) {lsu_store_rs2_data[15:0]}};
    wire [`REG_DATA_WIDTH-1:0] lsu_store_sw_data = {(BUS_BYTES / 4) {lsu_store_rs2_data[31:0]}};
    wire [`REG_DATA_WIDTH-1:0] lsu_store_sd_data =
	        `IS_RV64 ? lsu_store_rs2_data : {`REG_DATA_WIDTH{1'b0}};
    wire [`REG_DATA_WIDTH-1:0] lsu_mem_wdata =
	        ({`REG_DATA_WIDTH{agu_mem_op_sb}} & lsu_store_sb_data) |
	        ({`REG_DATA_WIDTH{agu_mem_op_sh}} & lsu_store_sh_data) |
	        ({`REG_DATA_WIDTH{agu_mem_op_sw}} & lsu_store_sw_data) |
	        ({`REG_DATA_WIDTH{agu_mem_op_sd}} & lsu_store_sd_data);

    // 地址生成单元模块例化 
    exu_lsu #(
        .C_M_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_M_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_M_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH)
    ) u_lsu_lsu (
        .clk                         (clk),
        .rst_n                       (rst_n),
        .req_mem_i                   (effective_req_mem),
        .mem_op_lb_i                 (agu_mem_op_lb),
        .mem_op_lh_i                 (agu_mem_op_lh),
        .mem_op_lw_i                 (agu_mem_op_lw),
        .mem_op_lbu_i                (agu_mem_op_lbu),
        .mem_op_lhu_i                (agu_mem_op_lhu),
        .mem_op_lwu_i                (agu_mem_op_lwu),
        .mem_op_ld_i                 (agu_mem_op_ld),
        .mem_op_load_i               (agu_mem_op_load),
        .mem_op_store_i              (agu_mem_op_store),
        .mem_op_sb_i                 (agu_mem_op_sb),
        .mem_op_sh_i                 (agu_mem_op_sh),
        .mem_op_sw_i                 (agu_mem_op_sw),
        .mem_op_sd_i                 (agu_mem_op_sd),
        .mem_op_amo_i                (`HAS_A ? (effective_req_mem && effective_mem_op_amo) : 1'b0),
        .mem_amo_op_i                (`HAS_A ? ((effective_req_mem && effective_mem_op_amo) ? effective_mem_amo_op : `AMO_OP_NONE) : `AMO_OP_NONE),
        .mem_op_amo_d_i              (`HAS_A_RV64 ? (effective_req_mem && effective_mem_op_amo_d) : 1'b0),
        .rd_addr_i                   (mem_reg_waddr),
        .mem_addr_i                  (lsu_mem_addr),
        .mem_wdata_i                 (lsu_mem_wdata),
        .mem_wmask_i                 (effective_mem_wmask),
        .commit_id_i                 (mem_commit_id),
        .int_assert_i                (int_assert_i),
        .flush_i                     (mem_flush_i),
        .mem_stall_o                 (mem_stall_o),
        .mem_busy_o                  (mem_store_busy_o),
        .reg_wdata_o                 (lsu_reg_wdata),
        .reg_we_o                    (lsu_reg_we),
        .reg_waddr_o                 (lsu_reg_waddr),
        .commit_id_o                 (lsu_commit_id),

        // AXI-Lite接口连接
        .M_AXI_AWADDR (M_AXI_AWADDR),
        .M_AXI_AWPROT (M_AXI_AWPROT),
        .M_AXI_AWVALID(M_AXI_AWVALID),
        .M_AXI_AWREADY(M_AXI_AWREADY),
        .M_AXI_WDATA  (M_AXI_WDATA),
        .M_AXI_WSTRB  (M_AXI_WSTRB),
        .M_AXI_WVALID (M_AXI_WVALID),
        .M_AXI_WREADY (M_AXI_WREADY),
        .M_AXI_BRESP  (M_AXI_BRESP),
        .M_AXI_BVALID (M_AXI_BVALID),
        .M_AXI_BREADY (M_AXI_BREADY),
        .M_AXI_ARADDR (M_AXI_ARADDR),
        .M_AXI_ARPROT (M_AXI_ARPROT),
        .M_AXI_ARVALID(M_AXI_ARVALID),
        .M_AXI_ARREADY(M_AXI_ARREADY),
        .M_AXI_RDATA  (M_AXI_RDATA),
        .M_AXI_RRESP  (M_AXI_RRESP),
        .M_AXI_RVALID (M_AXI_RVALID),
        .M_AXI_RREADY (M_AXI_RREADY)
    );

    // 算术逻辑单元模块例化
    exu_alu u_alu (
        .rst_n                  (rst_n),
        .req_alu_i              (req_alu_i),
        .hazard_stall_i         (hazard_stall_i),         // 来自HDU的冒险暂停信号
        .alu_op1_i              (alu_op1_i),
        .alu_op2_i              (alu_op2_i),
        .alu_op_info_i          (alu_op_info_i),
        .alu_rd_i               (reg_waddr_i),
        .commit_id_i            (commit_id_i),
        .alu_pass_op1_i         (alu_pass_op1),
        .alu_pass_op2_i         (alu_pass_op2),
        .alu_result_bypass_op1_i(bypass_data_op1),
        .alu_result_bypass_op2_i(bypass_data_op2),
        .wb_ready_i             (alu_wb_ready_i),
        .reg_we_i               (reg_we_i),
        .alu_stall_o            (alu_stall),
        .int_assert_i           (int_assert_i),
        // 连接misaligned_fetch信号
        .misaligned_fetch_i     (misaligned_fetch_bru),
        .result_o               (alu_reg_wdata_o),
        .compare_eq_o           (alu_compare_eq),
        .compare_lt_signed_o    (alu_compare_lt_signed),
        .compare_lt_unsigned_o  (alu_compare_lt_unsigned),
        .reg_we_o               (alu_reg_we_o),
        .reg_waddr_o            (alu_reg_waddr_o),
        .commit_id_o            (alu_commit_id)
    );

    generate
        if (ENABLE_SUPERSCALAR) begin : gen_lane1_alu
            exu_alu u_alu1 (
                .rst_n                  (rst_n),
                .req_alu_i              (lane1_req_alu_i),
                .hazard_stall_i         (1'b0),
                .alu_op1_i              (lane1_alu_op1_i),
                .alu_op2_i              (lane1_alu_op2_i),
                .alu_op_info_i          (lane1_alu_op_info_i),
                .alu_rd_i               (lane1_reg_waddr_i),
                .commit_id_i            (lane1_commit_id_i),
                .alu_pass_op1_i         (lane1_bypass_op1_used),
                .alu_pass_op2_i         (lane1_bypass_op2_used),
                .alu_result_bypass_op1_i(lane1_bypass_data_op1),
                .alu_result_bypass_op2_i(lane1_bypass_data_op2),
                .wb_ready_i             (lane1_alu_wb_ready_i),
                .reg_we_i               (lane1_reg_we_i),
                .alu_stall_o            (alu1_stall),
                .int_assert_i           (int_assert_i),
                .misaligned_fetch_i     (1'b0),
                .result_o               (alu1_reg_wdata_raw),
                .compare_eq_o           (alu1_compare_eq),
                .compare_lt_signed_o    (alu1_compare_lt_signed),
                .compare_lt_unsigned_o  (alu1_compare_lt_unsigned),
                .reg_we_o               (alu1_reg_we_raw),
                .reg_waddr_o            (alu1_reg_waddr_raw),
                .commit_id_o            (alu1_commit_id_raw)
            );
        end else begin : gen_no_lane1_alu
            assign alu1_stall = 1'b0;
            assign alu1_compare_eq = 1'b0;
            assign alu1_compare_lt_signed = 1'b0;
            assign alu1_compare_lt_unsigned = 1'b0;
            assign alu1_reg_wdata_raw = {`REG_DATA_WIDTH{1'b0}};
            assign alu1_reg_we_raw = 1'b0;
            assign alu1_reg_waddr_raw = {`REG_ADDR_WIDTH{1'b0}};
            assign alu1_commit_id_raw = {`COMMIT_ID_WIDTH{1'b0}};
        end
    endgenerate

    // 分支单元模块例化 - 使用从顶层接收的dispatch信号
	    exu_bru u_bru (
	        .rst_n                (rst_n),
	        .req_bjp_i            (bru_req_bjp),
	        .bjp_op_jal_i         (bru_op_jal),
	        .bjp_op_beq_i         (bru_op_beq),
	        .bjp_op_bne_i         (bru_op_bne),
	        .bjp_op_blt_i         (bru_op_blt),
	        .bjp_op_bltu_i        (bru_op_bltu),
	        .bjp_op_bge_i         (bru_op_bge),
	        .bjp_op_bgeu_i        (bru_op_bgeu),
	        .bjp_op_jalr_i        (bru_op_jalr),
	        .is_pred_branch_i     (bru_is_pred_branch),
	        .is_pred_jalr_i       (bru_is_pred_jalr),
	        .pred_target_i        (bru_pred_target),
	        .pred_history_i       (bru_pred_history),
	        // 信号
	        .bjp_adder_result_i   (bru_bjp_adder_result),
	        .inst_len_2_i         (bru_inst_len_2),
	        .dec_imm_i            (bru_imm),
	        .bp_update_pc_i       (bru_pc),
	        .reg1_rdata_i         (bru_rs1_rdata),
	        .bjp_pass_op1_i       (bru_use_lane1 ? 1'b0 : bjp_pass_op1),
	        .bjp_bypass_data_op1_i(bypass_data_op1),
	        .alu_compare_eq_i     (bru_compare_eq),
	        .alu_compare_lt_signed_i(bru_compare_lt_signed),
	        .alu_compare_lt_unsigned_i(bru_compare_lt_unsigned),
        .sys_op_fence_i       (sys_op_fence_i),
        .int_assert_i         (int_assert_i),
        .int_addr_i           (int_addr_i),
        .jump_flag_o          (bru_jump_flag),
        .jump_addr_o          (bru_jump_addr),
        .fast_rollback_valid_o(bru_fast_rollback_valid),
        .fast_rollback_addr_o (bru_fast_rollback_addr),
        .fast_rollback_next_addr_o(bru_fast_rollback_next_addr),
        .bp_update_valid_o    (bru_bp_update_valid),
        .bp_update_pc_o       (bru_bp_update_pc),
        .bp_update_target_o   (bru_bp_update_target),
        .bp_update_kind_o     (bru_bp_update_kind),
        .bp_update_taken_o    (bru_bp_update_taken),
        .bp_update_redirect_o (bru_bp_update_redirect),
        .bp_update_history_o  (bru_bp_update_history),
        .bp_update_static_taken_o(bru_bp_update_static_taken),
        .bp_update_backward_o (bru_bp_update_backward),
        .jalr_update_valid_o  (bru_jalr_update_valid),
        .jalr_update_pc_o     (bru_jalr_update_pc),
        .jalr_update_target_o (bru_jalr_update_target),
        // 连接misaligned_fetch信号
        .misaligned_fetch_o   (misaligned_fetch_bru)
    );

    // CSR处理单元模块例化
    exu_csr_unit u_csr_unit (
        .clk         (clk),
        .rst_n       (rst_n),
        .req_csr_i   (req_csr_i),
        .csr_op1_i   (csr_op1_i),
        .csr_csrrw_i (csr_csrrw_i),
        .csr_csrrs_i (csr_csrrs_i),
        .csr_csrrc_i (csr_csrrc_i),
        .csr_rdata_i (csr_rdata_i),
        .commit_id_i (commit_id_i),
        .csr_we_i    (csr_we_i),
        .csr_reg_we_i(reg_we_i),
        .csr_waddr_i (csr_waddr_i),
        .reg_waddr_i (reg_waddr_i),
        .wb_ready_i  (csr_wb_ready_i),
        .csr_stall_o (csr_stall),
        .int_assert_i(int_assert_i),
        .csr_wdata_o (csr_wdata_o),
        .csr_we_o    (csr_we_o),
        .csr_waddr_o (csr_waddr_o),
        .reg_wdata_o (csr_reg_wdata_o),
        .reg_waddr_o (csr_reg_waddr_o),
        .commit_id_o (csr_commit_id_o),
        .csr_reg_we_o(csr_reg_we_o)
    );

    wire effective_mul_op_mul = lane1_mul_active ? lane1_mul_op_mul_i : mul_op_mul_i;
    wire effective_mul_op_mulh = lane1_mul_active ? lane1_mul_op_mulh_i : mul_op_mulh_i;
    wire effective_mul_op_mulhsu = lane1_mul_active ? lane1_mul_op_mulhsu_i : mul_op_mulhsu_i;
    wire effective_mul_op_mulhu = lane1_mul_active ? lane1_mul_op_mulhu_i : mul_op_mulhu_i;
    wire [`REG_DATA_WIDTH-1:0] effective_mul_op1 =
        lane1_mul_active ? lane1_mul_op1_i : mul_op1_i;
    wire [`REG_DATA_WIDTH-1:0] effective_mul_op2 =
        lane1_mul_active ? lane1_mul_op2_i : mul_op2_i;
    wire effective_mul_pass_op1 =
        lane1_mul_active ? lane1_bypass_op1_used : mul_pass_op1;
    wire effective_mul_pass_op2 =
        lane1_mul_active ? lane1_bypass_op2_used : mul_pass_op2;
    wire [`REG_DATA_WIDTH-1:0] effective_mul_bypass_op1 =
        lane1_mul_active ? lane1_bypass_data_op1 : bypass_data_op1;
    wire [`REG_DATA_WIDTH-1:0] effective_mul_bypass_op2 =
        lane1_mul_active ? lane1_bypass_data_op2 : bypass_data_op2;

    // 乘法单元
    exu_mul u_mul (
        .clk                    (clk),
        .rst_n                  (rst_n),
        .wb_ready               (mul_wb_ready_i),
        .reg_waddr_i            (effective_mul_reg_waddr),
        .reg1_rdata_i           (effective_mul_op1),
        .reg2_rdata_i           (effective_mul_op2),
        .commit_id_i            (effective_mul_commit_id),
        .req_mul_i              (effective_req_mul),
        .mul_op_mul_i           (effective_mul_op_mul),
        .mul_op_mulh_i          (effective_mul_op_mulh),
        .mul_op_mulhsu_i        (effective_mul_op_mulhsu),
        .mul_op_mulhu_i         (effective_mul_op_mulhu),
        .mul_pass_op1_i         (effective_mul_pass_op1),
        .mul_pass_op2_i         (effective_mul_pass_op2),
        .alu_result_bypass_op1_i(effective_mul_bypass_op1),
        .alu_result_bypass_op2_i(effective_mul_bypass_op2),
        .int_assert_i           (int_assert_i),
        .mul_stall_flag_o       (mul_stall_flag),
        .reg_wdata_o            (mul_reg_wdata),
        .reg_we_o               (mul_reg_we),
        .reg_waddr_o            (mul_reg_waddr),
        .commit_id_o            (mul_commit_id)
    );

    // 除法单元
    exu_div u_div (
        .clk             (clk),
        .rst_n           (rst_n),
        .wb_ready        (div_wb_ready_i),
        .reg_waddr_i     (reg_waddr_i),
        .reg1_rdata_i    (div_op1_i),
        .reg2_rdata_i    (div_op2_i),
        .commit_id_i     (div_commit_id_i),
        .req_div_i       (req_div_i),
        .div_op_div_i    (div_op_div_i),
        .div_op_divu_i   (div_op_divu_i),
        .div_op_rem_i    (div_op_rem_i),
        .div_op_remu_i   (div_op_remu_i),
        .div_op_word_i   (div_op_word_i),
        .int_assert_i    (int_assert_i),
        .div_stall_flag_o(div_stall_flag),
        .reg_wdata_o     (div_reg_wdata),
        .reg_we_o        (div_reg_we),
        .reg_waddr_o     (div_reg_waddr),
        .commit_id_o     (div_commit_id)
    );

    assign mul_reg_wdata_o = mul_reg_wdata;
    assign mul_reg_we_o    = mul_reg_we;
    assign mul_reg_waddr_o = mul_reg_waddr;
    assign mul_commit_id_o = mul_commit_id;

    assign div_reg_wdata_o = div_reg_wdata;
    assign div_reg_we_o    = div_reg_we;
    assign div_reg_waddr_o = div_reg_waddr;
    assign div_commit_id_o = div_commit_id;
    assign alu_commit_id_o = alu_commit_id;

    assign stall_flag_o    = mul_stall_flag | div_stall_flag | alu_stall |
                             alu1_stall | csr_stall | mem_stall_o;
    assign jump_flag_o     = bru_jump_flag || int_jump_i;
    assign jump_addr_o     = int_jump_i ? int_addr_i : bru_jump_addr;
    assign fast_rollback_valid_o = bru_fast_rollback_valid && !int_jump_i;
    assign fast_rollback_addr_o = bru_fast_rollback_addr;
    assign fast_rollback_next_addr_o = bru_fast_rollback_next_addr;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bp_update_valid_r <= 1'b0;
            jalr_update_valid_r <= 1'b0;
        end else begin
            bp_update_valid_r <= bru_bp_update_valid;
            jalr_update_valid_r <= bru_jalr_update_valid;
        end
    end

    always @(posedge clk) begin
        bp_update_rob_id_r <= bru_rob_id;
        bp_update_pc_r    <= bru_bp_update_pc;
        bp_update_target_r <= bru_bp_update_target;
        bp_update_kind_r   <= bru_bp_update_kind;
        bp_update_taken_r <= bru_bp_update_taken;
	        bp_update_redirect_r <= bru_bp_update_redirect;
	        bp_update_history_r <= bru_bp_update_history;
	        bp_update_counter_r <= bru_pred_counter;
	        bp_update_static_taken_r <= bru_bp_update_static_taken;
        bp_update_backward_r <= bru_bp_update_backward;
        jalr_update_pc_r <= bru_jalr_update_pc;
        jalr_update_target_r <= bru_jalr_update_target;
    end

    assign bp_update_valid_o  = bp_update_valid_r;
    assign bp_update_rob_id_o = bp_update_rob_id_r;
    assign bp_update_pc_o     = bp_update_pc_r;
    assign bp_update_target_o = bp_update_target_r;
    assign bp_update_kind_o   = bp_update_kind_r;
    assign bp_update_taken_o  = bp_update_taken_r;
    assign bp_update_redirect_o = bp_update_redirect_r;
    assign bp_update_history_o = bp_update_history_r;
    assign bp_update_counter_o = bp_update_counter_r;
    assign bp_update_static_taken_o = bp_update_static_taken_r;
    assign bp_update_backward_o = bp_update_backward_r;
    assign jalr_update_valid_o = jalr_update_valid_r;
    assign jalr_update_pc_o = jalr_update_pc_r;
    assign jalr_update_target_o = jalr_update_target_r;

    // 将SYS操作信号连接到输出
    assign exu_op_ecall_o     = sys_op_ecall_i;
    assign exu_op_ebreak_o    = sys_op_ebreak_i;
    assign exu_op_mret_o      = sys_op_mret_i;

    assign misaligned_load_o  = effective_req_mem && effective_mem_misaligned_load;
    assign misaligned_store_o = effective_req_mem && effective_mem_misaligned_store;

    // misaligned_fetch信号输出
    assign misaligned_fetch_o = misaligned_fetch_bru;

endmodule
