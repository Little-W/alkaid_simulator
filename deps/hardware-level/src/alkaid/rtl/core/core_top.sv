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

// alkaid处理器核顶层模块
module core_top #(
    parameter bit ENABLE_RV64              = 1'b0,
    parameter bit ENABLE_ZBA               = 1'b0,
    parameter bit ENABLE_ZBB               = 1'b0,
    parameter bit ENABLE_ZBS               = 1'b0,
    parameter bit ENABLE_C                 = 1'b0,
    parameter bit ENABLE_A                 = 1'b0,
    parameter bit ENABLE_MISALIGNED_DATA   = 1'b0,
    parameter bit ENABLE_SUPERSCALAR       = 1'b1,
    parameter bit ENABLE_LSU_HOT_CACHE     = 1'b0,
    parameter int LSU_HOT_CACHE_DEPTH      = 2,
    parameter int LSU_HOT_CACHE_WAYS       = 1,
    parameter int BPU_BHT_ENTRIES          = 32,
    parameter bit ENABLE_BPU_LOOP_PRED     = 1'b1,
    parameter int BPU_LOOP_ENTRIES         = 8,
    parameter int BPU_LOOP_TAG_WIDTH       = 10,
    parameter int BPU_LOOP_COUNT_WIDTH     = 5,
    parameter bit ENABLE_BPU_CORR_PRED     = 1'b1,
    parameter int BPU_CORR_HISTORY_ENTRIES = 32,
    parameter int BPU_CORR_HISTORY_BITS    = 2,
    parameter int BPU_CORR_PHT_ENTRIES     = 128,
    parameter int BPU_JALR_ENTRIES         = 8,
    parameter int BPU_RAS_DEPTH            = 2,
    parameter bit ENABLE_BPU_ENHANCED      = 1'b0,
    parameter bit ENABLE_BPU_TAGE          = 1'b0,
    parameter int BPU_BTB_SETS             = 256,
    parameter int BPU_GSHARE_ENTRIES       = 2048,
    parameter int BPU_GHR_BITS             = 2,
    parameter int BPU_ENH_RAS_DEPTH        = 2,
    parameter int BPU_TAGE_TABLES          = 4,
    parameter int BPU_TAGE_ENTRIES         = 128,
    parameter int BPU_TAGE_TAG_WIDTH       = 7,
    parameter int BPU_TAGE_HIST0           = 4,
    parameter int BPU_TAGE_HIST1           = 8,
    parameter int BPU_TAGE_HIST2           = 12,
    parameter int BPU_TAGE_HIST3           = 16
) (

    input  wire                             clk,
    input  wire                             rst_n,
    // 外部CLINT接口 - 由SoC层实例化
    input  wire [`INST_ADDR_WIDTH-1:0]      clint_int_addr_i,
    input  wire                             clint_int_jump_i,
    input  wire                             clint_int_assert_i,

    output wire [`INST_ADDR_WIDTH-1:0]      clint_inst_addr_o,
    output wire [`INST_DATA_WIDTH-1:0]      clint_inst_data_o,
    output wire                             clint_inst_valid_o,
    output wire                             clint_jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0]      clint_jump_addr_o,
    output wire [`CU_BUS_WIDTH-1:0]         clint_stall_flag_o,
    output wire                             clint_atom_opt_busy_o,
    output wire                             clint_sys_op_ecall_o,
    output wire                             clint_sys_op_ebreak_o,
    output wire                             clint_sys_op_mret_o,
    output wire                             clint_illegal_inst_o,
    output wire                             clint_misaligned_load_o,
    output wire                             clint_misaligned_store_o,
    output wire                             clint_misaligned_fetch_o,
    output wire                             clint_exu_stall_o,

    input  wire                             clint_we_i,
    input  wire [`BUS_ADDR_WIDTH-1:0]       clint_waddr_i,
    input  wire [`BUS_ADDR_WIDTH-1:0]       clint_raddr_i,
    input  wire [`REG_DATA_WIDTH-1:0]       clint_data_i,
    output wire [`REG_DATA_WIDTH-1:0]       clint_data_o,
    output wire [`REG_DATA_WIDTH-1:0]       clint_csr_mtvec_o,
    output wire [`REG_DATA_WIDTH-1:0]       clint_csr_mepc_o,
    output wire [`REG_DATA_WIDTH-1:0]       clint_csr_mstatus_o,
    output wire [`REG_DATA_WIDTH-1:0]       clint_csr_mie_o,
    input  wire [                      7:0] irq_sources,      // 中断ID

    // M0 AXI-Lite接口 - IFU指令获取
    output wire [`INST_ADDR_WIDTH-1:0]      M0_AXI_ARADDR,
    output wire [2:0]                       M0_AXI_ARPROT,
    output wire                             M0_AXI_ARVALID,
    input  wire                             M0_AXI_ARREADY,
    input  wire [`BUS_DATA_WIDTH-1:0]       M0_AXI_RDATA,
    input  wire [1:0]                       M0_AXI_RRESP,
    input  wire                             M0_AXI_RVALID,
    output wire                             M0_AXI_RREADY,

    // M1 AXI-Lite接口 - EXU数据访问
    output wire [`BUS_ADDR_WIDTH-1:0]       M1_AXI_AWADDR,
    output wire [2:0]                       M1_AXI_AWPROT,
    output wire                             M1_AXI_AWVALID,
    input  wire                             M1_AXI_AWREADY,
    output wire [`BUS_DATA_WIDTH-1:0]       M1_AXI_WDATA,
    output wire [(`BUS_DATA_WIDTH/8)-1:0]   M1_AXI_WSTRB,
    output wire                             M1_AXI_WVALID,
    input  wire                             M1_AXI_WREADY,
    input  wire [1:0]                       M1_AXI_BRESP,
    input  wire                             M1_AXI_BVALID,
    output wire                             M1_AXI_BREADY,
    output wire [`BUS_ADDR_WIDTH-1:0]       M1_AXI_ARADDR,
    output wire [2:0]                       M1_AXI_ARPROT,
    output wire                             M1_AXI_ARVALID,
    input  wire                             M1_AXI_ARREADY,
    input  wire [`BUS_DATA_WIDTH-1:0]       M1_AXI_RDATA,
    input  wire [1:0]                       M1_AXI_RRESP,
    input  wire                             M1_AXI_RVALID,
    output wire                             M1_AXI_RREADY
);

    wire core_lane1_enable;

    generate
        if (ENABLE_SUPERSCALAR) begin : gen_dual_issue_mode
            assign core_lane1_enable = 1'b1;
        end else begin : gen_scalar_issue_mode
            assign core_lane1_enable = 1'b0;
        end
    endgenerate

    // pc_reg模块输出信号
    wire [`INST_ADDR_WIDTH-1:0] pc_pc_o;

    // if_id模块输出信号
    wire [`INST_DATA_WIDTH-1:0] if_inst_o;
    wire [`INST_ADDR_WIDTH-1:0] if_inst_addr_o;
    wire if_inst_len_2_o;
	    wire [`INST_DATA_WIDTH-1:0] if_inst1_o;
	    wire [`INST_ADDR_WIDTH-1:0] if_inst1_addr_o;
	    wire if_inst1_valid_o;
	    wire if_inst1_is_pred_branch_o;
	    wire if_inst1_is_pred_jalr_o;
		    wire [`INST_ADDR_WIDTH-1:0] if_inst1_pred_target_o;
		    wire [`ALKAID_BPU_GHR_BITS-1:0] if_inst1_pred_history_o;
		    wire [`ALKAID_BPU_CTR_BITS-1:0] if_inst1_pred_counter_o;
		    wire [`ALKAID_RAS_IDX_BITS-1:0] if_inst1_ras_sp_o;
	    wire [`ALKAID_RAS_COUNT_BITS-1:0] if_inst1_ras_count_o;
		    wire [`INST_DATA_WIDTH-1:0] if_int_flag_o;
    wire if_is_pred_branch_o;  // 添加预测分支信号线
    wire if_is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] if_pred_target_o;
    wire [`ALKAID_BPU_GHR_BITS-1:0] if_pred_history_o;
    wire [`ALKAID_BPU_CTR_BITS-1:0] if_pred_counter_o;
    wire [`ALKAID_RAS_IDX_BITS-1:0] if_ras_sp_o;
    wire [`ALKAID_RAS_COUNT_BITS-1:0] if_ras_count_o;

    // id模块输出信号
    wire [`INST_ADDR_WIDTH-1:0] idu_inst_addr_o;
    wire idu_inst_len_2_o;
    wire idu_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] idu_reg_waddr_o;
    wire [`REG_ADDR_WIDTH-1:0] idu_reg1_raddr_o;
    wire [`REG_ADDR_WIDTH-1:0] idu_reg2_raddr_o;
    wire idu_csr_we_o;
    wire [`REG_DATA_WIDTH-1:0] idu_csr_rdata_o;
    wire [`REG_DATA_WIDTH-1:0] idu_dec_imm_o;
    wire [`DECINFO_WIDTH-1:0] idu_dec_info_bus_o;
    wire idu_is_pred_branch_o;  // 添加预测分支指令标志输出
    wire idu_is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] idu_pred_target_o;
    wire [`ALKAID_BPU_GHR_BITS-1:0] idu_pred_history_o;
    wire [`ALKAID_BPU_CTR_BITS-1:0] idu_pred_counter_o;
    wire [`ALKAID_RAS_IDX_BITS-1:0] idu_ras_sp_o;
    wire [`ALKAID_RAS_COUNT_BITS-1:0] idu_ras_count_o;
    // rs1/rs2读使能信号
    wire idu_rs1_re_o;
    wire idu_rs2_re_o;
    wire [`EX_INFO_BUS_WIDTH-1:0] idu_ex_info_bus_o;  // IDU ex_info_bus信号
    wire idu_irs_stall_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] idu_lane1_inst_addr_o;
    wire idu_lane1_inst_len_2_o;
    wire idu_lane1_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] idu_lane1_reg_waddr_o;
    wire [`REG_ADDR_WIDTH-1:0] idu_lane1_reg1_raddr_o;
    wire [`REG_ADDR_WIDTH-1:0] idu_lane1_reg2_raddr_o;
    wire idu_lane1_csr_we_o;
    wire [`REG_DATA_WIDTH-1:0] idu_lane1_dec_imm_o;
    wire [`DECINFO_WIDTH-1:0] idu_lane1_dec_info_bus_o;
    wire idu_lane1_is_pred_branch_o;
    wire idu_lane1_is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] idu_lane1_pred_target_o;
    wire [`ALKAID_BPU_GHR_BITS-1:0] idu_lane1_pred_history_o;
    wire [`ALKAID_BPU_CTR_BITS-1:0] idu_lane1_pred_counter_o;
    wire [`ALKAID_RAS_IDX_BITS-1:0] idu_lane1_ras_sp_o;
    wire [`ALKAID_RAS_COUNT_BITS-1:0] idu_lane1_ras_count_o;
    wire idu_lane1_inst_valid_o;
    wire idu_lane1_illegal_inst_o;
    wire [`INST_DATA_WIDTH-1:0] idu_lane1_inst_o;
    wire idu_lane1_rs1_re_o;
    wire idu_lane1_rs2_re_o;
    wire [`EX_INFO_BUS_WIDTH-1:0] idu_lane1_ex_info_bus_o;
    // exu模块输出信号
    wire exu_stall_flag_o;
    wire exu_jump_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] exu_jump_addr_o;
    wire exu_fast_rollback_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] exu_fast_rollback_addr_o;
    wire [`INST_ADDR_WIDTH-1:0] exu_fast_rollback_next_addr_o;
    wire exu_bp_update_valid_o;
    wire [$clog2(`OOO_ROB_DEPTH)-1:0] exu_bp_update_rob_id_o;
    wire [`INST_ADDR_WIDTH-1:0] exu_bp_update_pc_o;
    wire [`INST_ADDR_WIDTH-1:0] exu_bp_update_target_o;
    wire [`BP_KIND_WIDTH-1:0] exu_bp_update_kind_o;
    wire exu_bp_update_taken_o;
    wire exu_bp_update_redirect_o;
    wire [`ALKAID_BPU_GHR_BITS-1:0] exu_bp_update_history_o;
    wire [`ALKAID_BPU_CTR_BITS-1:0] exu_bp_update_counter_o;
    wire exu_bp_update_static_taken_o;
    wire exu_bp_update_backward_o;
    wire exu_jalr_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] exu_jalr_update_pc_o;
    wire [`INST_ADDR_WIDTH-1:0] exu_jalr_update_target_o;
    wire [`REG_DATA_WIDTH-1:0] exu_csr_wdata_o;
    wire exu_csr_we_o;
    wire [`BUS_ADDR_WIDTH-1:0] exu_csr_waddr_o;

    // 系统操作信号
    wire exu_ecall_o;
    wire exu_ebreak_o;
    wire exu_mret_o;

    // CSR寄存器写数据信号
    wire [`REG_DATA_WIDTH-1:0] exu_csr_reg_wdata_o;
    wire [`REG_ADDR_WIDTH-1:0] exu_csr_reg_waddr_o;
    wire exu_csr_reg_we_o;  // csr_reg_we信号线

    // EXU的Commit ID信号
    wire [`COMMIT_ID_WIDTH-1:0] exu_csr_commit_id_o;
    wire [`COMMIT_ID_WIDTH-1:0] exu_alu_commit_id_o;
    wire [`COMMIT_ID_WIDTH-1:0] exu_alu1_commit_id_o;
    wire [`COMMIT_ID_WIDTH-1:0] exu_mul_commit_id_o;
    wire [`COMMIT_ID_WIDTH-1:0] exu_div_commit_id_o;
    wire [`COMMIT_ID_WIDTH-1:0] exu_lsu_commit_id_o;

    // EXU到WBU的数据通路信号
    wire [`REG_DATA_WIDTH-1:0] exu_alu_reg_wdata_o;
    wire exu_alu_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] exu_alu_reg_waddr_o;
    wire exu_alu_bypass_valid;
    wire [`REG_DATA_WIDTH-1:0] exu_alu1_reg_wdata_o;
    wire exu_alu1_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] exu_alu1_reg_waddr_o;

    wire [`REG_DATA_WIDTH-1:0] exu_mul_reg_wdata_o;
    wire exu_mul_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] exu_mul_reg_waddr_o;
    wire exu_mul_bypass_valid_o;
    wire exu_mul_bypass_bank_o;

    wire [`REG_DATA_WIDTH-1:0] exu_div_reg_wdata_o;
    wire exu_div_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] exu_div_reg_waddr_o;

    wire [`REG_DATA_WIDTH-1:0] exu_lsu_reg_wdata_o;
    wire exu_lsu_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] exu_lsu_reg_waddr_o;

    // wbu输出信号
    wire [`REG_DATA_WIDTH-1:0] wbu_reg_wdata_o;
    wire wbu_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] wbu_reg_waddr_o;
    wire [`REG_DATA_WIDTH-1:0] wbu_reg2_wdata_o;
    wire wbu_reg2_we_o;
    wire [`REG_ADDR_WIDTH-1:0] wbu_reg2_waddr_o;

    // WBU CSR输出信号
    wire [`REG_DATA_WIDTH-1:0] wbu_csr_wdata_o;
    wire wbu_csr_we_o;
    wire [`BUS_ADDR_WIDTH-1:0] wbu_csr_waddr_o;

    // regs模块输出信号
    wire [`REG_DATA_WIDTH-1:0] regs_rdata1_o;
    wire [`REG_DATA_WIDTH-1:0] regs_rdata2_o;
    wire [`REG_DATA_WIDTH-1:0] regs_lane1_rdata1_o;
    wire [`REG_DATA_WIDTH-1:0] regs_lane1_rdata2_o;

    // csr_reg模块输出信号
    wire [`REG_DATA_WIDTH-1:0] csr_data_o;

    // ctrl模块输出信号
    wire [`CU_BUS_WIDTH-1:0] ctrl_stall_flag_o;
    wire ctrl_jump_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] ctrl_jump_addr_o;

    // 信号定义
    wire ifu_read_resp_error_o;
    wire exu_mem_stall_o;
    wire exu_mem_store_busy_o;
    wire dispatch_stall_flag_o;
    wire dispatch_long_inst_atom_lock_o;
    wire [`COMMIT_ID_WIDTH-1:0] hdu_long_inst_id_o;
    wire [`COMMIT_ID_WIDTH-1:0] wbu_commit_id_o;
    wire [`COMMIT_ID_WIDTH-1:0] wbu_commit2_id_o;
    wire wbu_alu_ready_o;
    wire wbu_alu1_ready_o;
    wire wbu_mul_ready_o;
    wire wbu_div_ready_o;
    wire wbu_csr_ready_o;
    // 显式声明原子操作忙信号，避免隐式定义
    wire atom_opt_busy;
    // 添加缺少的信号声明
    wire wbu_commit_valid_o;
    wire wbu_commit2_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_commit_id_o;
    wire dispatch_wb_alloc_valid_o;
    wire [`REG_ADDR_WIDTH-1:0] dispatch_wb_alloc_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_wb_alloc_commit_id_o;
    wire dispatch_wb_alloc2_valid_o;
    wire [`REG_ADDR_WIDTH-1:0] dispatch_wb_alloc2_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_wb_alloc2_commit_id_o;
    wire dispatch_wb_flush_id_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_wb_flush_id_o;
    wire dispatch_wb_flush_id2_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_wb_flush_id2_o;
    wire dispatch_wb_flush_id3_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_wb_flush_id3_o;
    wire dispatch_wb_flush_id4_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_wb_flush_id4_o;
    wire dispatch_wb_flush_id5_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_wb_flush_id5_o;

    // inst_valid相关信号定义
    wire if_inst_valid_o;  // IFU输出指令有效信号
    wire idu_inst_valid_o;  // IDU输出指令有效信号
    wire dispatch_inst_valid_o;  // dispatch输出流水线指令有效信号
    wire dispatch_lane1_accept_o;
    wire idu_illegal_inst_o;  // IDU输出非法指令信号
    wire [`INST_DATA_WIDTH-1:0] idu_inst_o;  // IDU输出非法指令内容
    wire exu_misaligned_load_o;  // EXU输出misaligned load信号
    wire exu_misaligned_store_o;  // EXU输出misaligned store信号
    wire dispatch_illegal_inst_o;  // dispatch输出非法指令信号
    wire misaligned_fetch_o;  // EXU输出misaligned fetch信号

    // dispatch to ALU
    wire [`REG_DATA_WIDTH-1:0] dispatch_alu_op1;
    wire [`REG_DATA_WIDTH-1:0] dispatch_alu_op2;
    wire dispatch_req_alu;
    wire [`ALU_OP_WIDTH-1:0] dispatch_alu_op_info;
    wire [`BYPASS_SRC_WIDTH-1:0] dispatch_bypass_src_op1;
    wire [`BYPASS_SRC_WIDTH-1:0] dispatch_bypass_src_op2;
    wire dispatch_bypass_bank_op1;
    wire dispatch_bypass_bank_op2;
    wire dispatch_alu_result_bank;
	    wire dispatch_lane1_req_alu;
	    wire [`REG_DATA_WIDTH-1:0] dispatch_lane1_alu_op1;
	    wire [`REG_DATA_WIDTH-1:0] dispatch_lane1_alu_op2;
	    wire [`ALU_OP_WIDTH-1:0] dispatch_lane1_alu_op_info;
    localparam int OOO_DP_ROB_IDX_WIDTH = $clog2(`OOO_ROB_DEPTH);
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dispatch_branch_rob_id;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dispatch_lane1_branch_rob_id;
    wire dispatch_branch_recover_valid;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dispatch_branch_recover_rob_id;
    wire dispatch_branch_recover_ras_valid;
    wire [`ALKAID_RAS_IDX_BITS-1:0] dispatch_branch_recover_ras_sp;
    wire [`ALKAID_RAS_COUNT_BITS-1:0] dispatch_branch_recover_ras_count;
    wire dispatch_branch_commit0_valid;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dispatch_branch_commit0_rob_id;
    wire dispatch_branch_commit1_valid;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dispatch_branch_commit1_rob_id;
    wire bc_learn_valid;
    wire [`INST_ADDR_WIDTH-1:0] bc_learn_pc;
    wire [`INST_ADDR_WIDTH-1:0] bc_learn_target;
    wire [`ALKAID_BPU_GHR_BITS-1:0] bc_learn_history;
    wire [`ALKAID_BPU_CTR_BITS-1:0] bc_learn_counter;
    wire [`BP_KIND_WIDTH-1:0] bc_learn_kind;
    wire bc_learn_taken;
    wire bc_learn_redirect;
    wire bc_learn_static_taken;
    wire bc_learn_backward;
    wire [(1 << `COMMIT_ID_WIDTH)-1:0] dispatch_wb_flush_mask;
    wire dispatch_dp_commit0_reg_we;
    wire [`REG_ADDR_WIDTH-1:0] dispatch_dp_commit0_reg_waddr;
    wire [`REG_DATA_WIDTH-1:0] dispatch_dp_commit0_reg_wdata;
    wire dispatch_dp_commit1_reg_we;
    wire [`REG_ADDR_WIDTH-1:0] dispatch_dp_commit1_reg_waddr;
    wire [`REG_DATA_WIDTH-1:0] dispatch_dp_commit1_reg_wdata;
	    wire dispatch_lane1_req_bjp;
	    wire dispatch_lane1_bjp_op_jal;
	    wire dispatch_lane1_bjp_op_beq;
	    wire dispatch_lane1_bjp_op_bne;
	    wire dispatch_lane1_bjp_op_blt;
	    wire dispatch_lane1_bjp_op_bltu;
	    wire dispatch_lane1_bjp_op_bge;
	    wire dispatch_lane1_bjp_op_bgeu;
	    wire dispatch_lane1_bjp_op_jalr;
	    wire [`INST_ADDR_WIDTH-1:0] dispatch_lane1_bjp_adder_result;
	    wire dispatch_lane1_is_pred_branch;
	    wire dispatch_lane1_is_pred_jalr;
		    wire [`INST_ADDR_WIDTH-1:0] dispatch_lane1_pred_target;
		    wire [`ALKAID_BPU_GHR_BITS-1:0] dispatch_lane1_pred_history;
		    wire [`ALKAID_BPU_CTR_BITS-1:0] dispatch_lane1_pred_counter;
		    wire [`INST_ADDR_WIDTH-1:0] dispatch_lane1_bjp_pc;
	    wire [`REG_DATA_WIDTH-1:0] dispatch_lane1_bjp_imm;
	    wire dispatch_lane1_bjp_inst_len_2;
	    wire dispatch_lane1_req_mul;
    wire dispatch_lane1_mul_op_mul;
    wire dispatch_lane1_mul_op_mulh;
    wire dispatch_lane1_mul_op_mulhsu;
    wire dispatch_lane1_mul_op_mulhu;
    wire [`REG_DATA_WIDTH-1:0] dispatch_lane1_mul_op1;
    wire [`REG_DATA_WIDTH-1:0] dispatch_lane1_mul_op2;
    wire dispatch_lane1_req_mem;
    wire dispatch_lane1_mem_op_lb;
    wire dispatch_lane1_mem_op_lh;
    wire dispatch_lane1_mem_op_lw;
    wire dispatch_lane1_mem_op_lbu;
    wire dispatch_lane1_mem_op_lhu;
    wire dispatch_lane1_mem_op_lwu;
    wire dispatch_lane1_mem_op_ld;
    wire dispatch_lane1_mem_op_load;
    wire dispatch_lane1_mem_op_store;
    wire dispatch_lane1_mem_op_sb;
    wire dispatch_lane1_mem_op_sh;
    wire dispatch_lane1_mem_op_sw;
    wire dispatch_lane1_mem_op_sd;
    wire [`BUS_ADDR_WIDTH-1:0] dispatch_lane1_mem_addr;
    wire [`REG_DATA_WIDTH-1:0] dispatch_lane1_mem_wdata;
    wire [(`BUS_DATA_WIDTH/8)-1:0] dispatch_lane1_mem_wmask;
    wire dispatch_lane1_mem_misaligned_load;
    wire dispatch_lane1_mem_misaligned_store;
    wire dispatch_lane1_reg_we;
    wire [`REG_ADDR_WIDTH-1:0] dispatch_lane1_reg_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_lane1_commit_id;
    wire dispatch_lane1_alu_result_bank;
    wire [`BYPASS_SRC_WIDTH-1:0] dispatch_lane1_bypass_src_op1;
    wire [`BYPASS_SRC_WIDTH-1:0] dispatch_lane1_bypass_src_op2;
    wire dispatch_lane1_bypass_bank_op1;
    wire dispatch_lane1_bypass_bank_op2;
    wire exu_alu_bypass_bank_o;
    wire exu_alu1_bypass_bank_o;
    wire exu_lsu_bypass_bank_o;

    // dispatch to Bru
    wire dispatch_req_bjp;
    wire dispatch_bjp_op_jal;
    wire dispatch_bjp_op_beq;
    wire dispatch_bjp_op_bne;
    wire dispatch_bjp_op_blt;
    wire dispatch_bjp_op_bltu;
    wire dispatch_bjp_op_bge;
    wire dispatch_bjp_op_bgeu;
    wire dispatch_bjp_op_jalr;
    wire [`INST_ADDR_WIDTH-1:0] dispatch_bjp_adder_result;

    // dispatch to MUL
    wire dispatch_req_mul;
    wire [`REG_DATA_WIDTH-1:0] dispatch_mul_op1;
    wire [`REG_DATA_WIDTH-1:0] dispatch_mul_op2;
    wire dispatch_mul_op_mul;
    wire dispatch_mul_op_mulh;
    wire dispatch_mul_op_mulhsu;
    wire dispatch_mul_op_mulhu;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_mul_commit_id;

    // dispatch to DIV
    wire dispatch_req_div;
    wire [`REG_DATA_WIDTH-1:0] dispatch_div_op1;
    wire [`REG_DATA_WIDTH-1:0] dispatch_div_op2;
    wire dispatch_div_op_div;
    wire dispatch_div_op_divu;
    wire dispatch_div_op_rem;
    wire dispatch_div_op_remu;
    wire dispatch_div_op_word;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_div_commit_id;

    // dispatch to CSR
    wire dispatch_req_csr;
    wire [`REG_DATA_WIDTH-1:0] dispatch_csr_op1;
    wire dispatch_csr_csrrw;
    wire dispatch_csr_csrrs;
    wire dispatch_csr_csrrc;
    wire dispatch_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] dispatch_reg_waddr_o;
    wire dispatch_csr_we_o;
    wire [`INST_ADDR_WIDTH-1:0] dispatch_inst_addr_o;
    wire dispatch_inst_len_2_o;
    wire [`INST_DATA_WIDTH-1:0] dispatch_inst_o;  // 指令内容输出
    wire [`BUS_ADDR_WIDTH-1:0] dispatch_inst_csr_addr;
    wire [`REG_DATA_WIDTH-1:0] dispatch_bru_imm =
        {{(`REG_DATA_WIDTH-12){dispatch_inst_o[31]}}, dispatch_inst_o[31:20]};

    // dispatch to MEM
    wire dispatch_req_mem;
    wire [`COMMIT_ID_WIDTH-1:0] dispatch_mem_commit_id;
    wire dispatch_mem_op_lb;
    wire dispatch_mem_op_lh;
    wire dispatch_mem_op_lw;
    wire dispatch_mem_op_lbu;
    wire dispatch_mem_op_lhu;
    wire dispatch_mem_op_lwu;
    wire dispatch_mem_op_ld;
    wire dispatch_mem_op_load;
    wire dispatch_mem_op_store;
    wire dispatch_mem_op_sb;
    wire dispatch_mem_op_sh;
    wire dispatch_mem_op_sw;
    wire dispatch_mem_op_sd;
    wire dispatch_mem_op_amo;
    wire [`AMO_OP_WIDTH-1:0] dispatch_mem_amo_op;
    wire dispatch_mem_op_amo_d;
    wire [`BUS_ADDR_WIDTH-1:0] dispatch_mem_addr;
    wire [`REG_DATA_WIDTH-1:0] dispatch_mem_wdata;
    wire [(`BUS_DATA_WIDTH/8)-1:0] dispatch_mem_wmask;
    wire dispatch_mem_misaligned_load;
    wire dispatch_mem_misaligned_store;

    // dispatch to SYS
    wire dispatch_sys_op_nop;
    wire dispatch_sys_op_mret;
    wire dispatch_sys_op_ecall;
    wire dispatch_sys_op_ebreak;
    wire dispatch_sys_op_fence;
    wire dispatch_sys_op_dret;

    wire [`REG_DATA_WIDTH-1:0] dispatch_rs1_rdata;

    // 给dispatch和HDU的译码信息
    wire dis_is_pred_branch_o;
    wire dis_is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] dis_pred_target_o;
    wire [`ALKAID_BPU_GHR_BITS-1:0] dis_pred_history_o;
    wire [`ALKAID_BPU_CTR_BITS-1:0] dis_pred_counter_o;
    wire inst_valid = (ctrl_stall_flag_o == 0);
    // ALU bypass release matches the EXU bank write enable. The bank is updated
    // even while WBU applies backpressure because the stalled pipe holds this result.
    assign exu_alu_bypass_valid = exu_alu_reg_we_o;
    wire inst_exu_valid = dispatch_inst_valid_o && !dispatch_sys_op_nop;
    wire inst_clint_valid = dispatch_inst_valid_o &&
                            (!dis_is_pred_branch_o || misaligned_fetch_o);
    // wire is_muldiv_long_inst = (idu_dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_MULDIV);
    // wire is_mem_long_inst = ((idu_dec_info_bus_o[`DECINFO_GRP_BUS] == `DECINFO_GRP_MEM) && idu_dec_info_bus_o[`DECINFO_MEM_OP_LOAD]);
    // wire is_long_inst = is_muldiv_long_inst | is_mem_long_inst;
    wire jump_addr_valid = (dispatch_req_bjp && dispatch_bjp_op_jal) || exu_jump_flag_o;
    assign dispatch_branch_recover_valid =
        exu_jump_flag_o && !clint_int_jump_i &&
        (dispatch_req_bjp || dispatch_lane1_req_bjp);
    assign dispatch_branch_recover_rob_id =
        (dispatch_lane1_req_bjp && !dispatch_req_bjp) ?
        dispatch_lane1_branch_rob_id : dispatch_branch_rob_id;

    branch_context #(
        .ROB_DEPTH(`OOO_ROB_DEPTH),
        .ROB_IDX_WIDTH($clog2(`OOO_ROB_DEPTH))
    ) u_branch_context (
        .clk(clk),
        .rst_n(rst_n),
        .final_valid_i(exu_bp_update_valid_o),
        .final_rob_id_i(exu_bp_update_rob_id_o),
        .final_pc_i(exu_bp_update_pc_o),
        .final_target_i(exu_bp_update_target_o),
        .final_history_i(exu_bp_update_history_o),
        .final_counter_i(exu_bp_update_counter_o),
        .final_kind_i(exu_bp_update_kind_o),
        .final_taken_i(exu_bp_update_taken_o),
        .final_redirect_i(exu_bp_update_redirect_o),
        .final_static_taken_i(exu_bp_update_static_taken_o),
        .final_backward_i(exu_bp_update_backward_o),
        .commit0_branch_valid_i(dispatch_branch_commit0_valid),
        .commit0_rob_id_i(dispatch_branch_commit0_rob_id),
        .commit1_branch_valid_i(dispatch_branch_commit1_valid),
        .commit1_rob_id_i(dispatch_branch_commit1_rob_id),
        .learn_valid_o(bc_learn_valid),
        .learn_pc_o(bc_learn_pc),
        .learn_target_o(bc_learn_target),
        .learn_history_o(bc_learn_history),
        .learn_counter_o(bc_learn_counter),
        .learn_kind_o(bc_learn_kind),
        .learn_taken_o(bc_learn_taken),
        .learn_redirect_o(bc_learn_redirect),
        .learn_static_taken_o(bc_learn_static_taken),
        .learn_backward_o(bc_learn_backward)
    );

    // IFU模块例化
    ifu #(
        .ENABLE_SUPERSCALAR(ENABLE_SUPERSCALAR)
    ) u_ifu (
        .clk              (clk),
        .rst_n            (rst_n),
        .jump_flag_i      (ctrl_jump_flag_o),
        .jump_addr_i      (ctrl_jump_addr_o),
        .fast_redirect_valid_i(1'b0),
        .fast_redirect_addr_i(exu_fast_rollback_addr_o),
        .fast_redirect_next_addr_i(exu_fast_rollback_next_addr_o),
        .stall_flag_i     (ctrl_stall_flag_o),
        .bp_update_valid_i(exu_bp_update_valid_o),
        .bp_update_pc_i   (exu_bp_update_pc_o),
        .bp_update_target_i(exu_bp_update_target_o),
        .bp_update_kind_i (exu_bp_update_kind_o),
        .bp_update_taken_i(exu_bp_update_taken_o),
        .bp_update_redirect_i(exu_bp_update_redirect_o),
	        .bp_update_history_i(exu_bp_update_history_o),
	        .bp_update_static_taken_i(exu_bp_update_static_taken_o),
	        .bp_update_backward_i(exu_bp_update_backward_o),
	        .bp_learn_valid_i(bc_learn_valid),
	        .bp_learn_pc_i(bc_learn_pc),
	        .bp_learn_target_i(bc_learn_target),
		        .bp_learn_kind_i(bc_learn_kind),
		        .bp_learn_taken_i(bc_learn_taken),
		        .bp_learn_history_i(bc_learn_history),
		        .bp_learn_counter_i(bc_learn_counter),
		        .bp_learn_static_taken_i(bc_learn_static_taken),
	        .bp_learn_backward_i(bc_learn_backward),
	        .ras_restore_valid_i(dispatch_branch_recover_ras_valid),
	        .ras_restore_sp_i(dispatch_branch_recover_ras_sp),
	        .ras_restore_count_i(dispatch_branch_recover_ras_count),
	        .jalr_update_valid_i(exu_jalr_update_valid_o),
        .jalr_update_pc_i   (exu_jalr_update_pc_o),
        .jalr_update_target_i(exu_jalr_update_target_o),
        .inst_o           (if_inst_o),
        .inst_addr_o      (if_inst_addr_o),
        .inst_len_2_o     (if_inst_len_2_o),
	        .inst1_o          (if_inst1_o),
	        .inst1_addr_o     (if_inst1_addr_o),
	        .inst1_valid_o    (if_inst1_valid_o),
	        .inst1_is_pred_branch_o(if_inst1_is_pred_branch_o),
	        .inst1_is_pred_jalr_o  (if_inst1_is_pred_jalr_o),
			        .inst1_pred_target_o   (if_inst1_pred_target_o),
			        .inst1_pred_history_o  (if_inst1_pred_history_o),
			        .inst1_pred_counter_o  (if_inst1_pred_counter_o),
			        .inst1_ras_sp_o        (if_inst1_ras_sp_o),
		        .inst1_ras_count_o     (if_inst1_ras_count_o),
		        .read_resp_error_o(ifu_read_resp_error_o),
        .is_pred_branch_o (if_is_pred_branch_o),    // 连接预测分支信号输出
	        .is_pred_jalr_o   (if_is_pred_jalr_o),
	        .pred_target_o    (if_pred_target_o),
	        .pred_history_o   (if_pred_history_o),
	        .pred_counter_o   (if_pred_counter_o),
	        .ras_sp_o         (if_ras_sp_o),
        .ras_count_o      (if_ras_count_o),
        .inst_valid_o     (if_inst_valid_o),        // 添加指令有效信号输出

        // AXI-Lite接口
        .M_AXI_ARADDR      (M0_AXI_ARADDR),
        .M_AXI_ARPROT      (M0_AXI_ARPROT),
        .M_AXI_ARVALID     (M0_AXI_ARVALID),
        .M_AXI_ARREADY     (M0_AXI_ARREADY),
        .M_AXI_RDATA       (M0_AXI_RDATA),
        .M_AXI_RRESP       (M0_AXI_RRESP),
        .M_AXI_RVALID      (M0_AXI_RVALID),
        .M_AXI_RREADY      (M0_AXI_RREADY)
    );

    // ctrl模块例化 - 修改使用来自dispatch的HDU暂停信号
    ctrl u_ctrl (
        .clk               (clk),
        .rst_n             (rst_n),
        .jump_flag_i       (exu_jump_flag_o),
        .jump_addr_i       (exu_jump_addr_o),
        .atom_opt_busy_i   (atom_opt_busy),
        .stall_flag_ex_i   (exu_stall_flag_o),
        .flush_flag_clint_i(clint_int_assert_i),     // 添加连接到clint的flush信号
        .stall_flag_hdu_i  (dispatch_stall_flag_o),  // 修改为从dispatch获取HDU暂停信号
        .stall_flag_irs_i  (idu_irs_stall_flag_o),   // 添加连接到IDU的IRS暂停信号
        .stall_flag_o      (ctrl_stall_flag_o),
        .jump_flag_o       (ctrl_jump_flag_o),
        .jump_addr_o       (ctrl_jump_addr_o)
    );

    // gpr模块例化 - 注意：从dispatch pipe获取写地址
    gpr #(
        .ENABLE_SUPERSCALAR(ENABLE_SUPERSCALAR)
    ) u_gpr (
        .clk     (clk),
        .rst_n   (rst_n),
        .we_i    (dispatch_dp_commit0_reg_we),
        .waddr_i (dispatch_dp_commit0_reg_waddr),
        .wdata_i (dispatch_dp_commit0_reg_wdata),
        .we2_i   (dispatch_dp_commit1_reg_we),
        .waddr2_i(dispatch_dp_commit1_reg_waddr),
        .wdata2_i(dispatch_dp_commit1_reg_wdata),
        .raddr1_i(idu_reg1_raddr_o),
        .rdata1_o(regs_rdata1_o),
        .raddr2_i(idu_reg2_raddr_o),
        .rdata2_o(regs_rdata2_o),
        .raddr3_i(idu_lane1_reg1_raddr_o),
        .rdata3_o(regs_lane1_rdata1_o),
        .raddr4_i(idu_lane1_reg2_raddr_o),
        .rdata4_o(regs_lane1_rdata2_o)
    );

    // csr模块例化 - CSR读地址复用dispatch pipe的CSR执行地址
    csr u_csr (
        .clk              (clk),
        .rst_n            (rst_n),
        .we_i             (wbu_csr_we_o),
        .raddr_i          (dispatch_inst_csr_addr),
        .waddr_i          (wbu_csr_waddr_o),
        .data_i           (wbu_csr_wdata_o),
        .inst_valid_i     (inst_exu_valid),
        .data_o           (csr_data_o),
        .clint_we_i       (clint_we_i),
        .clint_raddr_i    (clint_raddr_i),
        .clint_waddr_i    (clint_waddr_i),
        .clint_data_i     (clint_data_i),
        .clint_data_o     (clint_data_o),
        .clint_csr_mtvec  (clint_csr_mtvec_o),
        .clint_csr_mepc   (clint_csr_mepc_o),
        .clint_csr_mstatus(clint_csr_mstatus_o),
        .clint_csr_mie    (clint_csr_mie_o)
    );

    // idu模块例化 - 更新接口，移除长指令ID相关接口
    idu #(
        .ENABLE_SUPERSCALAR(ENABLE_SUPERSCALAR)
    ) u_idu (
        .clk             (clk),
        .rst_n           (rst_n),
        .inst_i          (if_inst_o),
        .inst_addr_i     (if_inst_addr_o),
        .inst_len_2_i    (if_inst_len_2_o),
        .inst1_i         (if_inst1_o),
        .inst1_addr_i    (if_inst1_addr_o),
        .inst1_valid_i   (if_inst1_valid_o && core_lane1_enable),
        .stall_flag_i    (ctrl_stall_flag_o),
	        .is_pred_branch_i(if_is_pred_branch_o),  // 连接预测分支信号输入
			        .is_pred_jalr_i  (if_is_pred_jalr_o),
			        .pred_target_i   (if_pred_target_o),
			        .pred_history_i  (if_pred_history_o),
			        .pred_counter_i  (if_pred_counter_o),
			        .ras_sp_i        (if_ras_sp_o),
		        .ras_count_i     (if_ras_count_o),
		        .inst1_is_pred_branch_i(if_inst1_is_pred_branch_o),
			        .inst1_is_pred_jalr_i  (if_inst1_is_pred_jalr_o),
			        .inst1_pred_target_i   (if_inst1_pred_target_o),
			        .inst1_pred_history_i  (if_inst1_pred_history_o),
			        .inst1_pred_counter_i  (if_inst1_pred_counter_o),
			        .inst1_ras_sp_i         (if_inst1_ras_sp_o),
		        .inst1_ras_count_i      (if_inst1_ras_count_o),
		        .inst_valid_i    (if_inst_valid_o),      // 添加指令有效信号输入
        .lane1_accept_i  (dispatch_lane1_accept_o),

        .inst_addr_o     (idu_inst_addr_o),
        .inst_len_2_o    (idu_inst_len_2_o),
        .reg_we_o        (idu_reg_we_o),
        .reg_waddr_o     (idu_reg_waddr_o),
        .reg1_raddr_o    (idu_reg1_raddr_o),
        .reg2_raddr_o    (idu_reg2_raddr_o),
        .csr_we_o        (idu_csr_we_o),
        .dec_imm_o       (idu_dec_imm_o),
        .dec_info_bus_o  (idu_dec_info_bus_o),
        .is_pred_branch_o(idu_is_pred_branch_o),  // 连接预测分支信号输出
		        .is_pred_jalr_o  (idu_is_pred_jalr_o),
		        .pred_target_o   (idu_pred_target_o),
		        .pred_history_o  (idu_pred_history_o),
		        .pred_counter_o  (idu_pred_counter_o),
		        .ras_sp_o        (idu_ras_sp_o),
	        .ras_count_o     (idu_ras_count_o),
	        .inst_valid_o    (idu_inst_valid_o),      // 添加指令有效信号输出
        .illegal_inst_o  (idu_illegal_inst_o),
        .inst_o          (idu_inst_o),            // 添加非法指令值输出
        // rs1/rs2读使能信号输出
        .rs1_re_o        (idu_rs1_re_o),
        .rs2_re_o        (idu_rs2_re_o),
        .ex_info_bus_o   (idu_ex_info_bus_o),
        .lane1_inst_addr_o(idu_lane1_inst_addr_o),
        .lane1_inst_len_2_o(idu_lane1_inst_len_2_o),
        .lane1_reg_we_o  (idu_lane1_reg_we_o),
        .lane1_reg_waddr_o(idu_lane1_reg_waddr_o),
        .lane1_reg1_raddr_o(idu_lane1_reg1_raddr_o),
        .lane1_reg2_raddr_o(idu_lane1_reg2_raddr_o),
        .lane1_csr_we_o  (idu_lane1_csr_we_o),
        .lane1_dec_imm_o (idu_lane1_dec_imm_o),
        .lane1_dec_info_bus_o(idu_lane1_dec_info_bus_o),
        .lane1_is_pred_branch_o(idu_lane1_is_pred_branch_o),
		        .lane1_is_pred_jalr_o(idu_lane1_is_pred_jalr_o),
		        .lane1_pred_target_o(idu_lane1_pred_target_o),
		        .lane1_pred_history_o(idu_lane1_pred_history_o),
		        .lane1_pred_counter_o(idu_lane1_pred_counter_o),
		        .lane1_ras_sp_o(idu_lane1_ras_sp_o),
	        .lane1_ras_count_o(idu_lane1_ras_count_o),
	        .lane1_inst_valid_o(idu_lane1_inst_valid_o),
        .lane1_illegal_inst_o(idu_lane1_illegal_inst_o),
        .lane1_inst_o    (idu_lane1_inst_o),
        .lane1_rs1_re_o  (idu_lane1_rs1_re_o),
        .lane1_rs2_re_o  (idu_lane1_rs2_re_o),
        .lane1_ex_info_bus_o(idu_lane1_ex_info_bus_o),
        .irs_stall_flag_o(idu_irs_stall_flag_o)
    );

    // 添加dispatch模块例化 - 修改增加新的接口
    dispatch #(
        .ENABLE_SUPERSCALAR(ENABLE_SUPERSCALAR)
    ) u_dispatch (
        .clk           (clk),
        .rst_n         (rst_n),
        .stall_flag_i  (ctrl_stall_flag_o),
        .inst_valid_i  (idu_inst_valid_o),
        .illegal_inst_i(idu_illegal_inst_o),

        // 输入译码信息
        .dec_info_bus_i  (idu_dec_info_bus_o),
        .dec_imm_i       (idu_dec_imm_o),
        .dec_pc_i        (idu_inst_addr_o),
        .inst_i          (idu_inst_o),
        .inst_len_2_i    (idu_inst_len_2_o),
        .rs1_rdata_i     (regs_rdata1_o),
        .rs2_rdata_i     (regs_rdata2_o),
        .is_pred_branch_i(idu_is_pred_branch_o), // 连接预测分支信号输入
		        .is_pred_jalr_i  (idu_is_pred_jalr_o),
		        .pred_target_i   (idu_pred_target_o),
		        .pred_history_i  (idu_pred_history_o),
		        .pred_counter_i  (idu_pred_counter_o),
		        .ras_sp_i        (idu_ras_sp_o),
	        .ras_count_i     (idu_ras_count_o),

	        // 寄存器访问信息 - 用于HDU冒险检测
        .reg_waddr_i (idu_reg_waddr_o),
        .reg1_raddr_i(idu_reg1_raddr_o),
        .reg2_raddr_i(idu_reg2_raddr_o),
        .reg_we_i    (idu_reg_we_o),
        // rs1/rs2读使能信号输入
        .rs1_re_i    (idu_rs1_re_o),
        .rs2_re_i    (idu_rs2_re_o),

        // 从IDU接收CSR信号
        .csr_we_i   (idu_csr_we_o),

        .ex_info_bus_i(idu_ex_info_bus_o),  // 连接IDU ex_info_bus到dispatch
        .lane1_inst_valid_i(idu_lane1_inst_valid_o && core_lane1_enable),
        .lane1_illegal_inst_i(idu_lane1_illegal_inst_o),
	        .lane1_dec_info_bus_i(idu_lane1_dec_info_bus_o),
	        .lane1_dec_imm_i(idu_lane1_dec_imm_o),
	        .lane1_dec_pc_i(idu_lane1_inst_addr_o),
	        .lane1_inst_len_2_i(idu_lane1_inst_len_2_o),
	        .lane1_inst_i(idu_lane1_inst_o),
        .lane1_rs1_rdata_i(regs_lane1_rdata1_o),
        .lane1_rs2_rdata_i(regs_lane1_rdata2_o),
        .lane1_reg_waddr_i(idu_lane1_reg_waddr_o),
        .lane1_reg1_raddr_i(idu_lane1_reg1_raddr_o),
        .lane1_reg2_raddr_i(idu_lane1_reg2_raddr_o),
        .lane1_reg_we_i(idu_lane1_reg_we_o),
        .lane1_rs1_re_i(idu_lane1_rs1_re_o),
	        .lane1_rs2_re_i(idu_lane1_rs2_re_o),
	        .lane1_ex_info_bus_i(idu_lane1_ex_info_bus_o),
	        .lane1_is_pred_branch_i(idu_lane1_is_pred_branch_o),
			        .lane1_is_pred_jalr_i(idu_lane1_is_pred_jalr_o),
			        .lane1_pred_target_i(idu_lane1_pred_target_o),
			        .lane1_pred_history_i(idu_lane1_pred_history_o),
			        .lane1_pred_counter_i(idu_lane1_pred_counter_o),
			        .lane1_ras_sp_i(idu_lane1_ras_sp_o),
		        .lane1_ras_count_i(idu_lane1_ras_count_o),

	        // CLINT中断断言 - 用于HDU回滚弹出
        .int_assert_i(clint_int_assert_i),
        .branch_recover_valid_i(dispatch_branch_recover_valid),
        .branch_recover_rob_id_i(dispatch_branch_recover_rob_id),
        .mem_store_busy_i(exu_mem_store_busy_o),

        // 写回阶段提交信号
        .commit_valid_i(wbu_commit_valid_o),
        .commit_id_i   (wbu_commit_id_o),
        .commit2_valid_i(wbu_commit2_valid_o),
        .commit2_id_i   (wbu_commit2_id_o),
        .commit_reg_we_i(wbu_reg_we_o),
        .commit_reg_waddr_i(wbu_reg_waddr_o),
        .commit_reg_wdata_i(wbu_reg_wdata_o),
        .commit2_reg_we_i(wbu_reg2_we_o),
        .commit2_reg_wdata_i(wbu_reg2_wdata_o),

        // EXU-local bypass release tags; operand data stays out of dispatch.
        .exu_alu_bypass_valid_i(exu_alu_bypass_valid),
        .exu_alu_bypass_commit_id_i(exu_alu_commit_id_o),
        .exu_alu_bypass_bank_i(exu_alu_bypass_bank_o),
        .exu_alu_bypass_data_i(exu_alu_reg_wdata_o),
        .exu_alu1_bypass_valid_i(exu_alu1_reg_we_o),
        .exu_alu1_bypass_commit_id_i(exu_alu1_commit_id_o),
        .exu_alu1_bypass_bank_i(exu_alu1_bypass_bank_o),
        .exu_alu1_bypass_data_i(exu_alu1_reg_wdata_o),
        .exu_lsu_bypass_valid_i(exu_lsu_reg_we_o),
        .exu_lsu_bypass_commit_id_i(exu_lsu_commit_id_o),
        .exu_lsu_bypass_bank_i(exu_lsu_bypass_bank_o),
        .exu_lsu_bypass_data_i(exu_lsu_reg_wdata_o[`BUS_ADDR_WIDTH-1:0]),
        .exu_mul_bypass_valid_i(exu_mul_bypass_valid_o),
        .exu_mul_bypass_commit_id_i(exu_mul_commit_id_o),
        .exu_mul_bypass_bank_i(exu_mul_bypass_bank_o),
        .exu_mul_bypass_data_i(exu_mul_reg_wdata_o),
        // HDU输出信号
        .hazard_stall_o       (dispatch_stall_flag_o),
        .long_inst_atom_lock_o(dispatch_long_inst_atom_lock_o),
        .commit_id_o          (dispatch_commit_id_o),
        .wb_alloc_valid_o     (dispatch_wb_alloc_valid_o),
        .wb_alloc_waddr_o     (dispatch_wb_alloc_waddr_o),
        .wb_alloc_commit_id_o (dispatch_wb_alloc_commit_id_o),
        .wb_alloc2_valid_o    (dispatch_wb_alloc2_valid_o),
        .wb_alloc2_waddr_o    (dispatch_wb_alloc2_waddr_o),
        .wb_alloc2_commit_id_o(dispatch_wb_alloc2_commit_id_o),
        .wb_flush_id_valid_o  (dispatch_wb_flush_id_valid_o),
        .wb_flush_id_o        (dispatch_wb_flush_id_o),
        .wb_flush_id2_valid_o (dispatch_wb_flush_id2_valid_o),
        .wb_flush_id2_o       (dispatch_wb_flush_id2_o),
        .wb_flush_id3_valid_o (dispatch_wb_flush_id3_valid_o),
        .wb_flush_id3_o       (dispatch_wb_flush_id3_o),
        .wb_flush_id4_valid_o (dispatch_wb_flush_id4_valid_o),
        .wb_flush_id4_o       (dispatch_wb_flush_id4_o),
        .wb_flush_id5_valid_o (dispatch_wb_flush_id5_valid_o),
        .wb_flush_id5_o       (dispatch_wb_flush_id5_o),
        .wb_flush_mask_o      (dispatch_wb_flush_mask),
        .dp_commit0_reg_we_o  (dispatch_dp_commit0_reg_we),
        .dp_commit0_reg_waddr_o(dispatch_dp_commit0_reg_waddr),
        .dp_commit0_reg_wdata_o(dispatch_dp_commit0_reg_wdata),
	        .dp_commit1_reg_we_o  (dispatch_dp_commit1_reg_we),
	        .dp_commit1_reg_waddr_o(dispatch_dp_commit1_reg_waddr),
	        .dp_commit1_reg_wdata_o(dispatch_dp_commit1_reg_wdata),
	        .branch_recover_ras_valid_o(dispatch_branch_recover_ras_valid),
	        .branch_recover_ras_sp_o(dispatch_branch_recover_ras_sp),
	        .branch_recover_ras_count_o(dispatch_branch_recover_ras_count),
	        .branch_commit0_valid_o(dispatch_branch_commit0_valid),
	        .branch_commit0_rob_id_o(dispatch_branch_commit0_rob_id),
	        .branch_commit1_valid_o(dispatch_branch_commit1_valid),
	        .branch_commit1_rob_id_o(dispatch_branch_commit1_rob_id),
	        .lane1_accept_o       (dispatch_lane1_accept_o),
	        .lane1_req_alu_o      (dispatch_lane1_req_alu),
	        .lane1_alu_op1_o      (dispatch_lane1_alu_op1),
	        .lane1_alu_op2_o      (dispatch_lane1_alu_op2),
	        .lane1_alu_op_info_o  (dispatch_lane1_alu_op_info),
	        .lane1_req_bjp_o      (dispatch_lane1_req_bjp),
	        .lane1_bjp_op_jal_o   (dispatch_lane1_bjp_op_jal),
	        .lane1_bjp_op_beq_o   (dispatch_lane1_bjp_op_beq),
	        .lane1_bjp_op_bne_o   (dispatch_lane1_bjp_op_bne),
	        .lane1_bjp_op_blt_o   (dispatch_lane1_bjp_op_blt),
	        .lane1_bjp_op_bltu_o  (dispatch_lane1_bjp_op_bltu),
	        .lane1_bjp_op_bge_o   (dispatch_lane1_bjp_op_bge),
	        .lane1_bjp_op_bgeu_o  (dispatch_lane1_bjp_op_bgeu),
	        .lane1_bjp_op_jalr_o  (dispatch_lane1_bjp_op_jalr),
	        .lane1_bjp_adder_result_o(dispatch_lane1_bjp_adder_result),
	        .branch_rob_id_o      (dispatch_branch_rob_id),
	        .lane1_branch_rob_id_o(dispatch_lane1_branch_rob_id),
	        .lane1_is_pred_branch_o(dispatch_lane1_is_pred_branch),
		        .lane1_is_pred_jalr_o (dispatch_lane1_is_pred_jalr),
		        .lane1_pred_target_o  (dispatch_lane1_pred_target),
		        .lane1_pred_history_o (dispatch_lane1_pred_history),
		        .lane1_pred_counter_o (dispatch_lane1_pred_counter),
		        .lane1_bjp_pc_o       (dispatch_lane1_bjp_pc),
	        .lane1_bjp_imm_o      (dispatch_lane1_bjp_imm),
	        .lane1_bjp_inst_len_2_o(dispatch_lane1_bjp_inst_len_2),
	        .lane1_req_mul_o      (dispatch_lane1_req_mul),
        .lane1_mul_op_mul_o   (dispatch_lane1_mul_op_mul),
        .lane1_mul_op_mulh_o  (dispatch_lane1_mul_op_mulh),
        .lane1_mul_op_mulhsu_o(dispatch_lane1_mul_op_mulhsu),
        .lane1_mul_op_mulhu_o (dispatch_lane1_mul_op_mulhu),
        .lane1_mul_op1_o      (dispatch_lane1_mul_op1),
        .lane1_mul_op2_o      (dispatch_lane1_mul_op2),
        .lane1_req_mem_o      (dispatch_lane1_req_mem),
        .lane1_mem_op_lb_o    (dispatch_lane1_mem_op_lb),
        .lane1_mem_op_lh_o    (dispatch_lane1_mem_op_lh),
        .lane1_mem_op_lw_o    (dispatch_lane1_mem_op_lw),
        .lane1_mem_op_lbu_o   (dispatch_lane1_mem_op_lbu),
        .lane1_mem_op_lhu_o   (dispatch_lane1_mem_op_lhu),
        .lane1_mem_op_lwu_o   (dispatch_lane1_mem_op_lwu),
        .lane1_mem_op_ld_o    (dispatch_lane1_mem_op_ld),
        .lane1_mem_op_load_o  (dispatch_lane1_mem_op_load),
        .lane1_mem_op_store_o (dispatch_lane1_mem_op_store),
        .lane1_mem_op_sb_o    (dispatch_lane1_mem_op_sb),
        .lane1_mem_op_sh_o    (dispatch_lane1_mem_op_sh),
        .lane1_mem_op_sw_o    (dispatch_lane1_mem_op_sw),
        .lane1_mem_op_sd_o    (dispatch_lane1_mem_op_sd),
        .lane1_mem_addr_o     (dispatch_lane1_mem_addr),
        .lane1_mem_wdata_o    (dispatch_lane1_mem_wdata),
        .lane1_mem_wmask_o    (dispatch_lane1_mem_wmask),
        .lane1_mem_misaligned_load_o(dispatch_lane1_mem_misaligned_load),
        .lane1_mem_misaligned_store_o(dispatch_lane1_mem_misaligned_store),
        .lane1_reg_we_o       (dispatch_lane1_reg_we),
        .lane1_reg_waddr_o    (dispatch_lane1_reg_waddr),
        .lane1_commit_id_o    (dispatch_lane1_commit_id),
        .lane1_alu_result_bank_o(dispatch_lane1_alu_result_bank),
        .lane1_bypass_src_op1_o(dispatch_lane1_bypass_src_op1),
        .lane1_bypass_src_op2_o(dispatch_lane1_bypass_src_op2),
        .lane1_bypass_bank_op1_o(dispatch_lane1_bypass_bank_op1),
        .lane1_bypass_bank_op2_o(dispatch_lane1_bypass_bank_op2),

        .pipe_inst_valid_o(dispatch_inst_valid_o),

        // 额外的流水线寄存输出信号
        .pipe_reg_we_o      (dispatch_reg_we_o),
        .pipe_reg_waddr_o   (dispatch_reg_waddr_o),
        .pipe_csr_we_o      (dispatch_csr_we_o),
        .pipe_inst_addr_o   (dispatch_inst_addr_o),
        .pipe_inst_o        (dispatch_inst_o),
        .pipe_inst_len_2_o  (dispatch_inst_len_2_o),
        .pipe_rs1_rdata_o   (dispatch_rs1_rdata),

        // 分发到各功能单元的信号
        .req_alu_o     (dispatch_req_alu),
        .alu_op1_o     (dispatch_alu_op1),
        .alu_op2_o     (dispatch_alu_op2),
        .alu_op_info_o (dispatch_alu_op_info),
        .bypass_src_op1_o(dispatch_bypass_src_op1),
        .bypass_src_op2_o(dispatch_bypass_src_op2),
        .bypass_bank_op1_o(dispatch_bypass_bank_op1),
        .bypass_bank_op2_o(dispatch_bypass_bank_op2),
        .alu_result_bank_o(dispatch_alu_result_bank),

        .req_bjp_o            (dispatch_req_bjp),
        .bjp_op_jal_o         (dispatch_bjp_op_jal),
        .bjp_op_beq_o         (dispatch_bjp_op_beq),
        .bjp_op_bne_o         (dispatch_bjp_op_bne),
        .bjp_op_blt_o         (dispatch_bjp_op_blt),
        .bjp_op_bltu_o        (dispatch_bjp_op_bltu),
        .bjp_op_bge_o         (dispatch_bjp_op_bge),
        .bjp_op_bgeu_o        (dispatch_bjp_op_bgeu),
        .bjp_op_jalr_o        (dispatch_bjp_op_jalr),
        .bjp_adder_result_o   (dispatch_bjp_adder_result),

        .req_mul_o      (dispatch_req_mul),
        .mul_op1_o      (dispatch_mul_op1),
        .mul_op2_o      (dispatch_mul_op2),
        .mul_op_mul_o   (dispatch_mul_op_mul),
        .mul_op_mulh_o  (dispatch_mul_op_mulh),
        .mul_op_mulhsu_o(dispatch_mul_op_mulhsu),
        .mul_op_mulhu_o (dispatch_mul_op_mulhu),
        .req_div_o      (dispatch_req_div),
        .div_op1_o      (dispatch_div_op1),
        .div_op2_o      (dispatch_div_op2),
        .div_op_div_o   (dispatch_div_op_div),
        .div_op_divu_o  (dispatch_div_op_divu),
        .div_op_rem_o   (dispatch_div_op_rem),
        .div_op_remu_o  (dispatch_div_op_remu),
        .div_op_word_o  (dispatch_div_op_word),
        .mul_commit_id_o(dispatch_mul_commit_id),
        .div_commit_id_o(dispatch_div_commit_id),

        .req_csr_o     (dispatch_req_csr),
        .csr_addr_o    (dispatch_inst_csr_addr),
        .csr_op1_o     (dispatch_csr_op1),
        .csr_csrrw_o   (dispatch_csr_csrrw),
        .csr_csrrs_o   (dispatch_csr_csrrs),
        .csr_csrrc_o   (dispatch_csr_csrrc),
        .req_mem_o         (dispatch_req_mem),
        .mem_commit_id_o   (dispatch_mem_commit_id),
        .mem_op_lb_o       (dispatch_mem_op_lb),
        .mem_op_lh_o       (dispatch_mem_op_lh),
        .mem_op_lw_o       (dispatch_mem_op_lw),
        .mem_op_lbu_o      (dispatch_mem_op_lbu),
        .mem_op_lhu_o      (dispatch_mem_op_lhu),
        .mem_op_lwu_o      (dispatch_mem_op_lwu),
        .mem_op_ld_o       (dispatch_mem_op_ld),
        .mem_op_load_o     (dispatch_mem_op_load),
        .mem_op_store_o    (dispatch_mem_op_store),
        .mem_op_sb_o       (dispatch_mem_op_sb),
        .mem_op_sh_o       (dispatch_mem_op_sh),
        .mem_op_sw_o       (dispatch_mem_op_sw),
        .mem_op_sd_o       (dispatch_mem_op_sd),
        .mem_op_amo_o      (dispatch_mem_op_amo),
        .mem_amo_op_o      (dispatch_mem_amo_op),
        .mem_op_amo_d_o    (dispatch_mem_op_amo_d),
        .mem_addr_o        (dispatch_mem_addr),
        .mem_wdata_o       (dispatch_mem_wdata),
        .mem_wmask_o       (dispatch_mem_wmask),
        .mem_misaligned_load_o(dispatch_mem_misaligned_load),
        .mem_misaligned_store_o(dispatch_mem_misaligned_store),
        .sys_op_nop_o      (dispatch_sys_op_nop),
        .sys_op_mret_o     (dispatch_sys_op_mret),
        .sys_op_ecall_o    (dispatch_sys_op_ecall),
        .sys_op_ebreak_o   (dispatch_sys_op_ebreak),
        .sys_op_fence_o    (dispatch_sys_op_fence),
        .sys_op_dret_o     (dispatch_sys_op_dret),
        .is_pred_branch_o  (dis_is_pred_branch_o),         // 连接预测分支信号输出
	        .is_pred_jalr_o    (dis_is_pred_jalr_o),
	        .pred_target_o     (dis_pred_target_o),
	        .pred_history_o    (dis_pred_history_o),
	        .pred_counter_o    (dis_pred_counter_o),
	        .illegal_inst_o    (dispatch_illegal_inst_o)       // 连接IDU的非法指令输出

    );

    // exu模块例化 - 修改commit_id相关连接
    exu #(
        .ENABLE_SUPERSCALAR(ENABLE_SUPERSCALAR)
    ) u_exu (
        .clk(clk),
        .rst_n(rst_n),
        .inst_addr_i(dispatch_inst_addr_o),  // 从dispatch pipe获取指令地址
        .inst_len_2_i(dispatch_inst_len_2_o),
        .reg_we_i(dispatch_reg_we_o),  // 修改为从dispatch pipe获取寄存器写使能
        .reg_waddr_i(dispatch_reg_waddr_o),  // 修改为从dispatch pipe获取寄存器写地址
        .csr_we_i(dispatch_csr_we_o),  // 修改为从dispatch pipe获取CSR写使能
        .csr_waddr_i(dispatch_inst_csr_addr),  // CSR地址来自已寄存的指令字段
        .csr_rdata_i(csr_data_o),
        .dec_imm_i(dispatch_bru_imm),
        .int_assert_i(clint_int_assert_i),
        .int_jump_i(clint_int_jump_i),  // 添加中断跳转信号输入
        .int_addr_i(clint_int_addr_i),
        // Branch recovery is handled by OoO age masks; keep older in-flight
        // LSU requests alive while younger completions are filtered by WBU IDs.
        .mem_flush_i(1'b0),
        .is_pred_branch_i(dis_is_pred_branch_o),  // 连接预测分支信号输入
	        .is_pred_jalr_i(dis_is_pred_jalr_o),
	        .pred_target_i(dis_pred_target_o),
	        .pred_history_i(dis_pred_history_o),
	        .pred_counter_i(dis_pred_counter_o),

        // 从dispatch获取长指令ID
        .commit_id_i(dispatch_commit_id_o),

        // 写回握手信号
        .alu_wb_ready_i(wbu_alu_ready_o),
        .mul_wb_ready_i(wbu_mul_ready_o),
        .div_wb_ready_i(wbu_div_ready_o),
        .csr_wb_ready_i(wbu_csr_ready_o),

        .reg1_rdata_i(dispatch_rs1_rdata),
        .hazard_stall_i(dispatch_stall_flag_o),

        // 从dispatch获取的信号
        .req_alu_i     (dispatch_req_alu),
        .alu_op1_i     (dispatch_alu_op1),
        .alu_op2_i     (dispatch_alu_op2),
        .alu_op_info_i (dispatch_alu_op_info),
        .bypass_src_op1_i(dispatch_bypass_src_op1),
        .bypass_src_op2_i(dispatch_bypass_src_op2),
        .bypass_bank_op1_i(dispatch_bypass_bank_op1),
        .bypass_bank_op2_i(dispatch_bypass_bank_op2),
        .lane1_bypass_src_op1_i(dispatch_lane1_bypass_src_op1),
        .lane1_bypass_src_op2_i(dispatch_lane1_bypass_src_op2),
        .lane1_bypass_bank_op1_i(dispatch_lane1_bypass_bank_op1),
        .lane1_bypass_bank_op2_i(dispatch_lane1_bypass_bank_op2),
        .alu_result_bank_i(dispatch_alu_result_bank),
        .lane1_req_alu_i(dispatch_lane1_req_alu),
        .lane1_alu_op1_i(dispatch_lane1_alu_op1),
        .lane1_alu_op2_i(dispatch_lane1_alu_op2),
	        .lane1_alu_op_info_i(dispatch_lane1_alu_op_info),
	        .lane1_alu_result_bank_i(dispatch_lane1_alu_result_bank),
	        .lane1_req_bjp_i(dispatch_lane1_req_bjp),
	        .lane1_bjp_op_jal_i(dispatch_lane1_bjp_op_jal),
	        .lane1_bjp_op_beq_i(dispatch_lane1_bjp_op_beq),
	        .lane1_bjp_op_bne_i(dispatch_lane1_bjp_op_bne),
	        .lane1_bjp_op_blt_i(dispatch_lane1_bjp_op_blt),
	        .lane1_bjp_op_bltu_i(dispatch_lane1_bjp_op_bltu),
	        .lane1_bjp_op_bge_i(dispatch_lane1_bjp_op_bge),
	        .lane1_bjp_op_bgeu_i(dispatch_lane1_bjp_op_bgeu),
	        .lane1_bjp_op_jalr_i(dispatch_lane1_bjp_op_jalr),
	        .lane1_bjp_adder_result_i(dispatch_lane1_bjp_adder_result),
	        .lane1_is_pred_branch_i(dispatch_lane1_is_pred_branch),
		        .lane1_is_pred_jalr_i(dispatch_lane1_is_pred_jalr),
		        .lane1_pred_target_i(dispatch_lane1_pred_target),
		        .lane1_pred_history_i(dispatch_lane1_pred_history),
		        .lane1_pred_counter_i(dispatch_lane1_pred_counter),
		        .lane1_bjp_pc_i(dispatch_lane1_bjp_pc),
	        .lane1_bjp_imm_i(dispatch_lane1_bjp_imm),
	        .lane1_bjp_inst_len_2_i(dispatch_lane1_bjp_inst_len_2),
	        .lane1_req_mul_i(dispatch_lane1_req_mul),
        .lane1_mul_op_mul_i(dispatch_lane1_mul_op_mul),
        .lane1_mul_op_mulh_i(dispatch_lane1_mul_op_mulh),
        .lane1_mul_op_mulhsu_i(dispatch_lane1_mul_op_mulhsu),
        .lane1_mul_op_mulhu_i(dispatch_lane1_mul_op_mulhu),
        .lane1_mul_op1_i(dispatch_lane1_mul_op1),
        .lane1_mul_op2_i(dispatch_lane1_mul_op2),
        .lane1_req_mem_i(dispatch_lane1_req_mem),
        .lane1_mem_op_lb_i(dispatch_lane1_mem_op_lb),
        .lane1_mem_op_lh_i(dispatch_lane1_mem_op_lh),
        .lane1_mem_op_lw_i(dispatch_lane1_mem_op_lw),
        .lane1_mem_op_lbu_i(dispatch_lane1_mem_op_lbu),
        .lane1_mem_op_lhu_i(dispatch_lane1_mem_op_lhu),
        .lane1_mem_op_lwu_i(dispatch_lane1_mem_op_lwu),
        .lane1_mem_op_ld_i(dispatch_lane1_mem_op_ld),
        .lane1_mem_op_load_i(dispatch_lane1_mem_op_load),
        .lane1_mem_op_store_i(dispatch_lane1_mem_op_store),
        .lane1_mem_op_sb_i(dispatch_lane1_mem_op_sb),
        .lane1_mem_op_sh_i(dispatch_lane1_mem_op_sh),
        .lane1_mem_op_sw_i(dispatch_lane1_mem_op_sw),
        .lane1_mem_op_sd_i(dispatch_lane1_mem_op_sd),
        .lane1_mem_addr_i(dispatch_lane1_mem_addr),
        .lane1_mem_wdata_i(dispatch_lane1_mem_wdata),
        .lane1_mem_wmask_i(dispatch_lane1_mem_wmask),
        .lane1_mem_misaligned_load_i(dispatch_lane1_mem_misaligned_load),
        .lane1_mem_misaligned_store_i(dispatch_lane1_mem_misaligned_store),
        .lane1_reg_we_i(dispatch_lane1_reg_we),
        .lane1_reg_waddr_i(dispatch_lane1_reg_waddr),
        .lane1_commit_id_i(dispatch_lane1_commit_id),
        .lane1_alu_wb_ready_i(wbu_alu1_ready_o),

        .req_bjp_i            (dispatch_req_bjp),
        .bjp_op_jal_i         (dispatch_bjp_op_jal),
        .bjp_op_beq_i         (dispatch_bjp_op_beq),
        .bjp_op_bne_i         (dispatch_bjp_op_bne),
        .bjp_op_blt_i         (dispatch_bjp_op_blt),
        .bjp_op_bltu_i        (dispatch_bjp_op_bltu),
        .bjp_op_bge_i         (dispatch_bjp_op_bge),
        .bjp_op_bgeu_i        (dispatch_bjp_op_bgeu),
        .bjp_op_jalr_i        (dispatch_bjp_op_jalr),
        .bjp_adder_result_i   (dispatch_bjp_adder_result),
        .branch_rob_id_i      (dispatch_branch_rob_id),
        .lane1_branch_rob_id_i(dispatch_lane1_branch_rob_id),

        .req_mul_i      (dispatch_req_mul),
        .mul_op1_i      (dispatch_mul_op1),
        .mul_op2_i      (dispatch_mul_op2),
        .mul_op_mul_i   (dispatch_mul_op_mul),
        .mul_op_mulh_i  (dispatch_mul_op_mulh),
        .mul_op_mulhsu_i(dispatch_mul_op_mulhsu),
        .mul_op_mulhu_i (dispatch_mul_op_mulhu),
        .req_div_i      (dispatch_req_div),
        .div_op1_i      (dispatch_div_op1),
        .div_op2_i      (dispatch_div_op2),
        .div_op_div_i   (dispatch_div_op_div),
        .div_op_divu_i  (dispatch_div_op_divu),
        .div_op_rem_i   (dispatch_div_op_rem),
        .div_op_remu_i  (dispatch_div_op_remu),
        .div_op_word_i  (dispatch_div_op_word),
        .mul_commit_id_i(dispatch_mul_commit_id),
        .div_commit_id_i(dispatch_div_commit_id),

        .req_csr_i     (dispatch_req_csr),
        .csr_op1_i     (dispatch_csr_op1),
        .csr_csrrw_i   (dispatch_csr_csrrw),
        .csr_csrrs_i   (dispatch_csr_csrrs),
        .csr_csrrc_i   (dispatch_csr_csrrc),
        .req_mem_i      (dispatch_req_mem),
        .mem_commit_id_i(dispatch_mem_commit_id),
        .mem_op_lb_i    (dispatch_mem_op_lb),
        .mem_op_lh_i    (dispatch_mem_op_lh),
        .mem_op_lw_i    (dispatch_mem_op_lw),
        .mem_op_lbu_i   (dispatch_mem_op_lbu),
        .mem_op_lhu_i   (dispatch_mem_op_lhu),
        .mem_op_lwu_i   (dispatch_mem_op_lwu),
        .mem_op_ld_i    (dispatch_mem_op_ld),
        .mem_op_load_i  (dispatch_mem_op_load),
        .mem_op_store_i (dispatch_mem_op_store),
        .mem_op_sb_i    (dispatch_mem_op_sb),
        .mem_op_sh_i    (dispatch_mem_op_sh),
        .mem_op_sw_i    (dispatch_mem_op_sw),
        .mem_op_sd_i    (dispatch_mem_op_sd),
        .mem_op_amo_i   (dispatch_mem_op_amo),
        .mem_amo_op_i   (dispatch_mem_amo_op),
        .mem_op_amo_d_i (dispatch_mem_op_amo_d),
        .mem_addr_i     (dispatch_mem_addr),
        .mem_wdata_i    (dispatch_mem_wdata),
        .mem_wmask_i    (dispatch_mem_wmask),
        .mem_misaligned_load_i(dispatch_mem_misaligned_load),
        .mem_misaligned_store_i(dispatch_mem_misaligned_store),

        .sys_op_nop_i   (dispatch_sys_op_nop),
        .sys_op_mret_i  (dispatch_sys_op_mret),
        .sys_op_ecall_i (dispatch_sys_op_ecall),
        .sys_op_ebreak_i(dispatch_sys_op_ebreak),
        .sys_op_fence_i (dispatch_sys_op_fence),
        .sys_op_dret_i  (dispatch_sys_op_dret),

        .mem_stall_o     (exu_mem_stall_o),
        .mem_store_busy_o(exu_mem_store_busy_o),

        .alu_reg_wdata_o(exu_alu_reg_wdata_o),
        .alu_reg_we_o   (exu_alu_reg_we_o),
        .alu_reg_waddr_o(exu_alu_reg_waddr_o),
        .alu_commit_id_o(exu_alu_commit_id_o),
        .alu1_reg_wdata_o(exu_alu1_reg_wdata_o),
        .alu1_reg_we_o   (exu_alu1_reg_we_o),
        .alu1_reg_waddr_o(exu_alu1_reg_waddr_o),
        .alu1_commit_id_o(exu_alu1_commit_id_o),

        // MUL/DIV结果输出
        .mul_reg_wdata_o(exu_mul_reg_wdata_o),
        .mul_reg_we_o   (exu_mul_reg_we_o),
        .mul_reg_waddr_o(exu_mul_reg_waddr_o),
        .mul_commit_id_o(exu_mul_commit_id_o),

        .div_reg_wdata_o(exu_div_reg_wdata_o),
        .div_reg_we_o   (exu_div_reg_we_o),
        .div_reg_waddr_o(exu_div_reg_waddr_o),
        .div_commit_id_o(exu_div_commit_id_o),

        .lsu_reg_wdata_o(exu_lsu_reg_wdata_o),
        .lsu_reg_we_o   (exu_lsu_reg_we_o),
        .lsu_reg_waddr_o(exu_lsu_reg_waddr_o),
        .lsu_commit_id_o(exu_lsu_commit_id_o),
        .alu_bypass_bank_o(exu_alu_bypass_bank_o),
        .alu1_bypass_bank_o(exu_alu1_bypass_bank_o),
        .lsu_bypass_bank_o(exu_lsu_bypass_bank_o),
        .mul_bypass_valid_o(exu_mul_bypass_valid_o),
        .mul_bypass_commit_id_o(),
        .mul_bypass_bank_o(exu_mul_bypass_bank_o),

        // 连接CSR寄存器写数据信号
        .csr_reg_wdata_o(exu_csr_reg_wdata_o),
        .csr_reg_waddr_o(exu_csr_reg_waddr_o),
        .csr_commit_id_o(exu_csr_commit_id_o),  // 添加缺失的CSR commit_id输出连接
        .csr_reg_we_o   (exu_csr_reg_we_o),     // 连接csr_reg_we_o

        .csr_wdata_o(exu_csr_wdata_o),
        .csr_we_o   (exu_csr_we_o),
        .csr_waddr_o(exu_csr_waddr_o),

        .stall_flag_o(exu_stall_flag_o),
        .jump_flag_o (exu_jump_flag_o),
        .jump_addr_o (exu_jump_addr_o),
        .fast_rollback_valid_o(exu_fast_rollback_valid_o),
        .fast_rollback_addr_o(exu_fast_rollback_addr_o),
        .fast_rollback_next_addr_o(exu_fast_rollback_next_addr_o),
        .bp_update_valid_o(exu_bp_update_valid_o),
        .bp_update_rob_id_o(exu_bp_update_rob_id_o),
        .bp_update_pc_o   (exu_bp_update_pc_o),
        .bp_update_target_o(exu_bp_update_target_o),
        .bp_update_kind_o (exu_bp_update_kind_o),
        .bp_update_taken_o(exu_bp_update_taken_o),
	        .bp_update_redirect_o(exu_bp_update_redirect_o),
	        .bp_update_history_o(exu_bp_update_history_o),
	        .bp_update_counter_o(exu_bp_update_counter_o),
	        .bp_update_static_taken_o(exu_bp_update_static_taken_o),
        .bp_update_backward_o(exu_bp_update_backward_o),
        .jalr_update_valid_o(exu_jalr_update_valid_o),
        .jalr_update_pc_o   (exu_jalr_update_pc_o),
        .jalr_update_target_o(exu_jalr_update_target_o),

        // 系统操作信号输出
        .exu_op_ecall_o (exu_ecall_o),
        .exu_op_ebreak_o(exu_ebreak_o),
        .exu_op_mret_o  (exu_mret_o),

        .misaligned_load_o (exu_misaligned_load_o),
        .misaligned_store_o(exu_misaligned_store_o),
        .misaligned_fetch_o(misaligned_fetch_o),  // misaligned fetch信号输出
        // 添加AXI-Lite接口连接
        .M_AXI_AWADDR      (M1_AXI_AWADDR),
        .M_AXI_AWPROT      (M1_AXI_AWPROT),
        .M_AXI_AWVALID     (M1_AXI_AWVALID),
        .M_AXI_AWREADY     (M1_AXI_AWREADY),
        .M_AXI_WDATA       (M1_AXI_WDATA),
        .M_AXI_WSTRB       (M1_AXI_WSTRB),
        .M_AXI_WVALID      (M1_AXI_WVALID),
        .M_AXI_WREADY      (M1_AXI_WREADY),
        .M_AXI_BRESP       (M1_AXI_BRESP),
        .M_AXI_BVALID      (M1_AXI_BVALID),
        .M_AXI_BREADY      (M1_AXI_BREADY),
        .M_AXI_ARADDR      (M1_AXI_ARADDR),
        .M_AXI_ARPROT      (M1_AXI_ARPROT),
        .M_AXI_ARVALID     (M1_AXI_ARVALID),
        .M_AXI_ARREADY     (M1_AXI_ARREADY),
        .M_AXI_RDATA       (M1_AXI_RDATA),
        .M_AXI_RRESP       (M1_AXI_RRESP),
        .M_AXI_RVALID      (M1_AXI_RVALID),
        .M_AXI_RREADY      (M1_AXI_RREADY)
    );

    // wbu模块例化
    wbu #(
        .ENABLE_SUPERSCALAR(ENABLE_SUPERSCALAR)
    ) u_wbu (
        .clk  (clk),
        .rst_n(rst_n),

        .alloc_valid_i    (dispatch_wb_alloc_valid_o),
        .alloc_waddr_i    (dispatch_wb_alloc_waddr_o),
        .alloc_commit_id_i(dispatch_wb_alloc_commit_id_o),
        .alloc2_valid_i   (dispatch_wb_alloc2_valid_o),
        .alloc2_waddr_i   (dispatch_wb_alloc2_waddr_o),
        .alloc2_commit_id_i(dispatch_wb_alloc2_commit_id_o),
        .flush_id_valid_i (dispatch_wb_flush_id_valid_o),
        .flush_id_i       (dispatch_wb_flush_id_o),
        .flush_id2_valid_i(dispatch_wb_flush_id2_valid_o),
        .flush_id2_i      (dispatch_wb_flush_id2_o),
        .flush_id3_valid_i(dispatch_wb_flush_id3_valid_o),
        .flush_id3_i      (dispatch_wb_flush_id3_o),
        .flush_id4_valid_i(dispatch_wb_flush_id4_valid_o),
        .flush_id4_i      (dispatch_wb_flush_id4_o),
        .flush_id5_valid_i(dispatch_wb_flush_id5_valid_o),
        .flush_id5_i      (dispatch_wb_flush_id5_o),
        .flush_mask_i     (dispatch_wb_flush_mask),

        .alu_reg_wdata_i(exu_alu_reg_wdata_o),
        .alu_reg_we_i   (exu_alu_reg_we_o),
        .alu_reg_waddr_i(exu_alu_reg_waddr_o),
        .alu_commit_id_i(exu_alu_commit_id_o),  // 连接ALU commit_id
        .alu_ready_o    (wbu_alu_ready_o),
        .alu1_reg_wdata_i(exu_alu1_reg_wdata_o),
        .alu1_reg_we_i   (exu_alu1_reg_we_o),
        .alu1_reg_waddr_i(exu_alu1_reg_waddr_o),
        .alu1_commit_id_i(exu_alu1_commit_id_o),
        .alu1_ready_o    (wbu_alu1_ready_o),

        // MUL和DIV结果输入
        .mul_reg_wdata_i(exu_mul_reg_wdata_o),
        .mul_reg_we_i   (exu_mul_reg_we_o),
        .mul_reg_waddr_i(exu_mul_reg_waddr_o),
        .mul_commit_id_i(exu_mul_commit_id_o),
        .div_reg_wdata_i(exu_div_reg_wdata_o),
        .div_reg_we_i   (exu_div_reg_we_o),
        .div_reg_waddr_i(exu_div_reg_waddr_o),
        .div_commit_id_i(exu_div_commit_id_o),
        .mul_ready_o    (wbu_mul_ready_o),
        .div_ready_o    (wbu_div_ready_o),

        .csr_wdata_i    (exu_csr_wdata_o),
        .csr_we_i       (exu_csr_we_o),
        .csr_waddr_i    (exu_csr_waddr_o),
        .csr_commit_id_i(exu_csr_commit_id_o),  // 连接CSR commit_id
        .csr_ready_o    (wbu_csr_ready_o),

        // CSR对通用寄存器的写数据输入
        .csr_reg_wdata_i(exu_csr_reg_wdata_o),
        .csr_reg_waddr_i(exu_csr_reg_waddr_o),
        .csr_reg_we_i   (exu_csr_reg_we_o),     // csr_reg_we输入端口

        .lsu_reg_wdata_i(exu_lsu_reg_wdata_o),
        .lsu_reg_we_i   (exu_lsu_reg_we_o),
        .lsu_reg_waddr_i(exu_lsu_reg_waddr_o),
        .lsu_commit_id_i(exu_lsu_commit_id_o),  // 直接使用全宽度

        // 长指令完成输出
        .commit_valid_o(wbu_commit_valid_o),
        .commit_id_o   (wbu_commit_id_o),
        .commit2_valid_o(wbu_commit2_valid_o),
        .commit2_id_o   (wbu_commit2_id_o),

        .reg_wdata_o(wbu_reg_wdata_o),
        .reg_we_o   (wbu_reg_we_o),
        .reg_waddr_o(wbu_reg_waddr_o),
        .reg2_wdata_o(wbu_reg2_wdata_o),
        .reg2_we_o   (wbu_reg2_we_o),
        .reg2_waddr_o(wbu_reg2_waddr_o),

        .csr_wdata_o(wbu_csr_wdata_o),
        .csr_we_o   (wbu_csr_we_o),
        .csr_waddr_o(wbu_csr_waddr_o)
    );

    assign clint_inst_addr_o     = dispatch_inst_addr_o;
    assign clint_inst_data_o     = dispatch_inst_o;
    assign clint_inst_valid_o    = inst_clint_valid;
    assign clint_jump_flag_o     = jump_addr_valid;
    assign clint_jump_addr_o     = exu_jump_addr_o;
    assign clint_stall_flag_o    = ctrl_stall_flag_o;
    assign clint_atom_opt_busy_o = dispatch_long_inst_atom_lock_o | exu_mem_store_busy_o;
    assign clint_sys_op_ecall_o  = exu_ecall_o;
    assign clint_sys_op_ebreak_o = exu_ebreak_o;
    assign clint_sys_op_mret_o   = exu_mret_o;
    assign clint_illegal_inst_o  = dispatch_illegal_inst_o;
    assign clint_misaligned_load_o = exu_misaligned_load_o;
    assign clint_misaligned_store_o = exu_misaligned_store_o;
    assign clint_misaligned_fetch_o = misaligned_fetch_o;
    assign clint_exu_stall_o     = exu_stall_flag_o;

    // 定义原子操作忙信号 - 使用dispatch提供的HDU原子锁信号
    assign atom_opt_busy = dispatch_long_inst_atom_lock_o | exu_mem_store_busy_o;
endmodule
