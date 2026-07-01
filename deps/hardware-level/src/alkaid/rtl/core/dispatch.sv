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

// 指令分发模块 - 将译码结果分发到各功能单元
module dispatch #(
    parameter bit ENABLE_SUPERSCALAR = 1'b1
) (
    input wire                     clk,
    input wire                     rst_n,
    input wire [`CU_BUS_WIDTH-1:0] stall_flag_i, // 流水线暂停标志

    // 指令有效信号输入
    input wire inst_valid_i,
    // 非法指令信号输入
    input wire illegal_inst_i,

    // 输入译码信息总线和立即数
    input wire [  `DECINFO_WIDTH-1:0] dec_info_bus_i,
    input wire [ `REG_DATA_WIDTH-1:0] dec_imm_i,
    input wire [`INST_ADDR_WIDTH-1:0] dec_pc_i,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,
    input wire                        inst_len_2_i,
    input wire [ `REG_DATA_WIDTH-1:0] rs1_rdata_i,
    input wire [ `REG_DATA_WIDTH-1:0] rs2_rdata_i,
    input wire                        is_pred_branch_i,
    input wire                        is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_i,
    input wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_i,
    input wire [`ALKAID_RAS_IDX_BITS-1:0] ras_sp_i,
    input wire [`ALKAID_RAS_COUNT_BITS-1:0] ras_count_i,

    // 寄存器写入信息 - 用于HDU检测冒险
    input wire [   `REG_ADDR_WIDTH-1:0] reg_waddr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] reg1_raddr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] reg2_raddr_i,
    input wire                          reg_we_i,
    // rs1和rs2寄存器是否需要访问
    input wire                          rs1_re_i,
    input wire                          rs2_re_i,
    // 从IDU接收额外的CSR信号
    input wire                          csr_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_i,

    input wire                          lane1_inst_valid_i,
    input wire                          lane1_illegal_inst_i,
    input wire [  `DECINFO_WIDTH-1:0]   lane1_dec_info_bus_i,
	    input wire [ `REG_DATA_WIDTH-1:0]   lane1_dec_imm_i,
	    input wire [`INST_ADDR_WIDTH-1:0]   lane1_dec_pc_i,
	    input wire                          lane1_inst_len_2_i,
	    input wire [`INST_DATA_WIDTH-1:0]   lane1_inst_i,
    input wire [ `REG_DATA_WIDTH-1:0]   lane1_rs1_rdata_i,
    input wire [ `REG_DATA_WIDTH-1:0]   lane1_rs2_rdata_i,
	    input wire [   `REG_ADDR_WIDTH-1:0] lane1_reg_waddr_i,
	    input wire [   `REG_ADDR_WIDTH-1:0] lane1_reg1_raddr_i,
	    input wire [   `REG_ADDR_WIDTH-1:0] lane1_reg2_raddr_i,
	    input wire                          lane1_reg_we_i,
	    input wire                          lane1_rs1_re_i,
	    input wire                          lane1_rs2_re_i,
	    input wire [`EX_INFO_BUS_WIDTH-1:0] lane1_ex_info_bus_i,
	    input wire                          lane1_is_pred_branch_i,
		    input wire                          lane1_is_pred_jalr_i,
			    input wire [`INST_ADDR_WIDTH-1:0]   lane1_pred_target_i,
			    input wire [`ALKAID_BPU_GHR_BITS-1:0] lane1_pred_history_i,
			    input wire [`ALKAID_BPU_CTR_BITS-1:0] lane1_pred_counter_i,
			    input wire [`ALKAID_RAS_IDX_BITS-1:0] lane1_ras_sp_i,
		    input wire [`ALKAID_RAS_COUNT_BITS-1:0] lane1_ras_count_i,

    // CLINT中断断言 - 用于HDU回滚弹出
    input wire int_assert_i,
    input wire branch_recover_valid_i,
    input wire [$clog2(`OOO_ROB_DEPTH)-1:0] branch_recover_rob_id_i,
    input wire mem_store_busy_i,

    // 写回阶段提交信号 - 用于HDU
    input wire                        commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire                        commit2_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit2_id_i,
    input wire                        commit_reg_we_i,
    input wire [   `REG_ADDR_WIDTH-1:0] commit_reg_waddr_i,
    input wire [   `REG_DATA_WIDTH-1:0] commit_reg_wdata_i,
    input wire                        commit2_reg_we_i,
    input wire [   `REG_DATA_WIDTH-1:0] commit2_reg_wdata_i,

    // EXU-local bypass release tags. Operand data stays inside EXU bypass banks.
    input wire                        exu_alu_bypass_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_alu_bypass_commit_id_i,
    input wire                        exu_alu_bypass_bank_i,
    input wire [ `REG_DATA_WIDTH-1:0] exu_alu_bypass_data_i,
    input wire                        exu_alu1_bypass_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_alu1_bypass_commit_id_i,
    input wire                        exu_alu1_bypass_bank_i,
    input wire [ `REG_DATA_WIDTH-1:0] exu_alu1_bypass_data_i,
    input wire                        exu_lsu_bypass_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_lsu_bypass_commit_id_i,
    input wire                        exu_lsu_bypass_bank_i,
    input wire [`BUS_ADDR_WIDTH-1:0]  exu_lsu_bypass_data_i,
    input wire                        exu_mul_bypass_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_mul_bypass_commit_id_i,
    input wire                        exu_mul_bypass_bank_i,
    input wire [ `REG_DATA_WIDTH-1:0] exu_mul_bypass_data_i,
    // HDU输出信号
    output wire                        hazard_stall_o,
    output wire                        long_inst_atom_lock_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire                        wb_alloc_valid_o,
    output wire [ `REG_ADDR_WIDTH-1:0] wb_alloc_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_alloc_commit_id_o,
    output wire                        wb_alloc2_valid_o,
    output wire [ `REG_ADDR_WIDTH-1:0] wb_alloc2_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_alloc2_commit_id_o,
    output wire                        wb_flush_id_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_flush_id_o,
    output wire                        wb_flush_id2_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_flush_id2_o,
    output wire                        wb_flush_id3_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_flush_id3_o,
    output wire                        wb_flush_id4_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_flush_id4_o,
    output wire                        wb_flush_id5_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_flush_id5_o,
    output wire [(1 << `COMMIT_ID_WIDTH)-1:0] wb_flush_mask_o,
    output wire                        dp_commit0_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] dp_commit0_reg_waddr_o,
    output wire [ `REG_DATA_WIDTH-1:0] dp_commit0_reg_wdata_o,
    output wire                        dp_commit1_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] dp_commit1_reg_waddr_o,
    output wire [ `REG_DATA_WIDTH-1:0] dp_commit1_reg_wdata_o,
    output wire                        branch_recover_ras_valid_o,
    output wire [`ALKAID_RAS_IDX_BITS-1:0] branch_recover_ras_sp_o,
    output wire [`ALKAID_RAS_COUNT_BITS-1:0] branch_recover_ras_count_o,
    output wire                        branch_commit0_valid_o,
    output wire [$clog2(`OOO_ROB_DEPTH)-1:0] branch_commit0_rob_id_o,
    output wire                        branch_commit1_valid_o,
    output wire [$clog2(`OOO_ROB_DEPTH)-1:0] branch_commit1_rob_id_o,
    output wire                        lane1_accept_o,
	    output wire                        lane1_req_alu_o,
	    output wire [ `REG_DATA_WIDTH-1:0] lane1_alu_op1_o,
	    output wire [ `REG_DATA_WIDTH-1:0] lane1_alu_op2_o,
	    output wire [`ALU_OP_WIDTH-1:0]    lane1_alu_op_info_o,
	    output wire                        lane1_req_bjp_o,
	    output wire                        lane1_bjp_op_jal_o,
	    output wire                        lane1_bjp_op_beq_o,
	    output wire                        lane1_bjp_op_bne_o,
	    output wire                        lane1_bjp_op_blt_o,
	    output wire                        lane1_bjp_op_bltu_o,
	    output wire                        lane1_bjp_op_bge_o,
	    output wire                        lane1_bjp_op_bgeu_o,
	    output wire                        lane1_bjp_op_jalr_o,
	    output wire [`INST_ADDR_WIDTH-1:0] lane1_bjp_adder_result_o,
	    output wire [$clog2(`OOO_ROB_DEPTH)-1:0] branch_rob_id_o,
	    output wire [$clog2(`OOO_ROB_DEPTH)-1:0] lane1_branch_rob_id_o,
	    output wire                        lane1_is_pred_branch_o,
	    output wire                        lane1_is_pred_jalr_o,
		    output wire [`INST_ADDR_WIDTH-1:0] lane1_pred_target_o,
		    output wire [`ALKAID_BPU_GHR_BITS-1:0] lane1_pred_history_o,
		    output wire [`ALKAID_BPU_CTR_BITS-1:0] lane1_pred_counter_o,
		    output wire [`INST_ADDR_WIDTH-1:0] lane1_bjp_pc_o,
	    output wire [ `REG_DATA_WIDTH-1:0] lane1_bjp_imm_o,
	    output wire                        lane1_bjp_inst_len_2_o,
    output wire                        lane1_req_mul_o,
    output wire                        lane1_mul_op_mul_o,
    output wire                        lane1_mul_op_mulh_o,
    output wire                        lane1_mul_op_mulhsu_o,
    output wire                        lane1_mul_op_mulhu_o,
    output wire [ `REG_DATA_WIDTH-1:0] lane1_mul_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] lane1_mul_op2_o,
    output wire                        lane1_req_mem_o,
    output wire                        lane1_mem_op_lb_o,
    output wire                        lane1_mem_op_lh_o,
    output wire                        lane1_mem_op_lw_o,
    output wire                        lane1_mem_op_lbu_o,
    output wire                        lane1_mem_op_lhu_o,
    output wire                        lane1_mem_op_lwu_o,
    output wire                        lane1_mem_op_ld_o,
    output wire                        lane1_mem_op_load_o,
    output wire                        lane1_mem_op_store_o,
    output wire                        lane1_mem_op_sb_o,
    output wire                        lane1_mem_op_sh_o,
    output wire                        lane1_mem_op_sw_o,
    output wire                        lane1_mem_op_sd_o,
    output wire [`BUS_ADDR_WIDTH-1:0]  lane1_mem_addr_o,
    output wire [`REG_DATA_WIDTH-1:0]  lane1_mem_wdata_o,
    output wire [(`BUS_DATA_WIDTH/8)-1:0] lane1_mem_wmask_o,
    output wire                        lane1_mem_misaligned_load_o,
    output wire                        lane1_mem_misaligned_store_o,
    output wire                        lane1_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] lane1_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] lane1_commit_id_o,
    output wire                        lane1_alu_result_bank_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op2_o,
    output wire                         lane1_bypass_bank_op1_o,
    output wire                         lane1_bypass_bank_op2_o,
    output wire [`INST_ADDR_WIDTH-1:0] pipe_inst_addr_o,
    output wire [`INST_DATA_WIDTH-1:0] pipe_inst_o,
    output wire                        pipe_inst_len_2_o,
    // 指令有效信号输出
    output wire                        pipe_inst_valid_o,
    // 向其他模块输出的额外信号
    output wire                        pipe_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] pipe_reg_waddr_o,
    output wire                        pipe_csr_we_o,
    // 寄存rs1/rs2数据
    output wire [ `REG_DATA_WIDTH-1:0] pipe_rs1_rdata_o,

    // dispatch to ALU
    output wire                     req_alu_o,
    output wire [ `REG_DATA_WIDTH-1:0] alu_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] alu_op2_o,
    output wire [`ALU_OP_WIDTH-1:0] alu_op_info_o,

    // dispatch to Bru
    output wire        req_bjp_o,
    output wire        bjp_op_jal_o,
    output wire        bjp_op_beq_o,
    output wire        bjp_op_bne_o,
    output wire        bjp_op_blt_o,
    output wire        bjp_op_bltu_o,
    output wire        bjp_op_bge_o,
    output wire        bjp_op_bgeu_o,
    output wire        bjp_op_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_o,

    // dispatch to MUL
    output wire                        req_mul_o,
    output wire                        mul_op_mul_o,
    output wire                        mul_op_mulh_o,
    output wire                        mul_op_mulhsu_o,
    output wire                        mul_op_mulhu_o,
    output wire [ `REG_DATA_WIDTH-1:0] mul_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] mul_op2_o,
    output wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id_o,

    // dispatch to DIV
    output wire                        req_div_o,
    output wire                        div_op_div_o,
    output wire                        div_op_divu_o,
    output wire                        div_op_rem_o,
    output wire                        div_op_remu_o,
    output wire                        div_op_word_o,
    output wire [ `REG_DATA_WIDTH-1:0] div_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] div_op2_o,
    output wire [`COMMIT_ID_WIDTH-1:0] div_commit_id_o,

    // dispatch to CSR
    output wire        req_csr_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_addr_o,
    output wire [`REG_DATA_WIDTH-1:0] csr_op1_o,
    output wire        csr_csrrw_o,
    output wire        csr_csrrs_o,
    output wire        csr_csrrc_o,
    // dispatch to MEM
    output wire                        req_mem_o,
    output wire [`COMMIT_ID_WIDTH-1:0] mem_commit_id_o,
    output wire                        mem_op_lb_o,
    output wire                        mem_op_lh_o,
    output wire                        mem_op_lw_o,
    output wire                        mem_op_lbu_o,
    output wire                        mem_op_lhu_o,
    output wire                        mem_op_lwu_o,
    output wire                        mem_op_ld_o,
    output wire                        mem_op_load_o,
    output wire                        mem_op_store_o,
    output wire                        mem_op_sb_o,
    output wire                        mem_op_sh_o,
    output wire                        mem_op_sw_o,
    output wire                        mem_op_sd_o,
    output wire                        mem_op_amo_o,
    output wire [`AMO_OP_WIDTH-1:0]     mem_amo_op_o,
    output wire                        mem_op_amo_d_o,
    output wire [`BUS_ADDR_WIDTH-1:0]   mem_addr_o,
    output wire [`REG_DATA_WIDTH-1:0]   mem_wdata_o,
    output wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o,
    output wire                        mem_misaligned_load_o,
    output wire                        mem_misaligned_store_o,

    // dispatch to SYS
    output wire sys_op_nop_o,
    output wire sys_op_mret_o,
    output wire sys_op_ecall_o,
    output wire sys_op_ebreak_o,
    output wire sys_op_fence_o,
    output wire sys_op_dret_o,
    output wire is_pred_branch_o, // 预测分支信号输出
    output wire is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_o,
    output wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_o,

    // 非法指令信号输出
    output wire illegal_inst_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire                         bypass_bank_op1_o,
    output wire                         bypass_bank_op2_o,
    output wire alu_result_bank_o
);

    wire dispatch_lane1_enable;

    generate
        if (ENABLE_SUPERSCALAR) begin : gen_dual_issue_mode
            assign dispatch_lane1_enable = 1'b1;
        end else begin : gen_scalar_issue_mode
            assign dispatch_lane1_enable = 1'b0;
        end
    endgenerate

    // 内部连线，用于连接dispatch_logic和dispatch_pipe

    wire [`COMMIT_ID_WIDTH-1:0] hdu_long_inst_id;
    wire [`COMMIT_ID_WIDTH-1:0] hdu_long_inst_id2;
    wire hdu_fifo_two_free;

    // 用于连接dispatch_logic输出到dispatch_pipe输入的内部信号
    wire                        logic_req_alu;
    wire [   `ALU_OP_WIDTH-1:0] logic_alu_op_info;

    wire                        logic_req_bjp;
    wire                        logic_bjp_op_jal;
    wire                        logic_bjp_op_beq;
    wire                        logic_bjp_op_bne;
    wire                        logic_bjp_op_blt;
    wire                        logic_bjp_op_bltu;
    wire                        logic_bjp_op_bge;
    wire                        logic_bjp_op_bgeu;
    wire                        logic_bjp_op_jalr;
    wire [`INST_ADDR_WIDTH-1:0] logic_bjp_adder_result;
    wire                        logic_mul_op_mul;
    wire                        logic_mul_op_mulh;
    wire                        logic_mul_op_mulhsu;
    wire                        logic_mul_op_mulhu;

    wire                        logic_req_mul;

    wire                        logic_div_op_div;
    wire                        logic_div_op_divu;
    wire                        logic_div_op_rem;
    wire                        logic_div_op_remu;
    wire                        logic_div_op_word;

    wire                        logic_req_div;

    wire                        logic_req_csr;
    wire                        logic_csr_csrrw;
    wire                        logic_csr_csrrs;
    wire                        logic_csr_csrrc;

    wire                        logic_req_mem;
    wire                        logic_mem_op_lb;
    wire                        logic_mem_op_lh;
    wire                        logic_mem_op_lw;
    wire                        logic_mem_op_lbu;
    wire                        logic_mem_op_lhu;
    wire                        logic_mem_op_lwu;
    wire                        logic_mem_op_ld;
    wire                        logic_mem_op_load;
    wire                        logic_mem_op_store;
    wire                        logic_mem_op_sb;
    wire                        logic_mem_op_sh;
    wire                        logic_mem_op_sw;
    wire                        logic_mem_op_sd;
    wire                        logic_mem_op_amo;
    wire [`AMO_OP_WIDTH-1:0]     logic_mem_amo_op;
    wire                        logic_mem_op_amo_d;
    wire [`BUS_ADDR_WIDTH-1:0]  logic_mem_addr;
    wire [(`BUS_DATA_WIDTH/8)-1:0] logic_mem_wmask;
    wire                        logic_mem_misaligned_load;
    wire                        logic_mem_misaligned_store;

    wire                        lane1_logic_req_alu;
    wire [`ALU_OP_WIDTH-1:0]    lane1_logic_alu_op_info;
    wire                        lane1_logic_req_bjp;
    wire                        lane1_logic_bjp_op_jal;
    wire                        lane1_logic_bjp_op_beq;
    wire                        lane1_logic_bjp_op_bne;
    wire                        lane1_logic_bjp_op_blt;
    wire                        lane1_logic_bjp_op_bltu;
    wire                        lane1_logic_bjp_op_bge;
    wire                        lane1_logic_bjp_op_bgeu;
    wire                        lane1_logic_bjp_op_jalr;
    wire [`INST_ADDR_WIDTH-1:0] lane1_logic_bjp_adder_result;
    wire                        lane1_logic_req_mul;
    wire                        lane1_logic_mul_op_mul;
    wire                        lane1_logic_mul_op_mulh;
    wire                        lane1_logic_mul_op_mulhsu;
    wire                        lane1_logic_mul_op_mulhu;
    wire                        lane1_logic_req_div;
    wire                        lane1_logic_div_op_div;
    wire                        lane1_logic_div_op_divu;
    wire                        lane1_logic_div_op_rem;
    wire                        lane1_logic_div_op_remu;
    wire                        lane1_logic_div_op_word;
    wire                        lane1_logic_req_csr;
    wire                        lane1_logic_csr_csrrw;
    wire                        lane1_logic_csr_csrrs;
    wire                        lane1_logic_csr_csrrc;
    wire                        lane1_logic_req_mem;
    wire                        lane1_logic_mem_op_lb;
    wire                        lane1_logic_mem_op_lh;
    wire                        lane1_logic_mem_op_lw;
    wire                        lane1_logic_mem_op_lbu;
    wire                        lane1_logic_mem_op_lhu;
    wire                        lane1_logic_mem_op_lwu;
    wire                        lane1_logic_mem_op_ld;
    wire                        lane1_logic_mem_op_load;
    wire                        lane1_logic_mem_op_store;
    wire                        lane1_logic_mem_op_sb;
    wire                        lane1_logic_mem_op_sh;
    wire                        lane1_logic_mem_op_sw;
    wire                        lane1_logic_mem_op_sd;
    wire                        lane1_logic_mem_op_amo;
    wire [`AMO_OP_WIDTH-1:0]    lane1_logic_mem_amo_op;
    wire                        lane1_logic_mem_op_amo_d;
    wire [`BUS_ADDR_WIDTH-1:0]  lane1_logic_mem_addr;
    wire [(`BUS_DATA_WIDTH/8)-1:0] lane1_logic_mem_wmask;
    wire                        lane1_logic_mem_misaligned_load;
    wire                        lane1_logic_mem_misaligned_store;
    wire                        lane1_logic_sys_op_nop;
    wire                        lane1_logic_sys_op_mret;
	    wire                        lane1_logic_sys_op_ecall;
	    wire                        lane1_logic_sys_op_ebreak;
	    wire                        lane1_logic_sys_op_fence;
	    wire                        lane1_logic_sys_op_dret;

	    wire                        current_side_logic_req_alu;
	    wire [`ALU_OP_WIDTH-1:0]    current_side_logic_alu_op_info;
	    wire                        current_side_logic_req_bjp;
	    wire                        current_side_logic_bjp_op_jal;
	    wire                        current_side_logic_bjp_op_beq;
	    wire                        current_side_logic_bjp_op_bne;
	    wire                        current_side_logic_bjp_op_blt;
	    wire                        current_side_logic_bjp_op_bltu;
	    wire                        current_side_logic_bjp_op_bge;
	    wire                        current_side_logic_bjp_op_bgeu;
	    wire                        current_side_logic_bjp_op_jalr;
	    wire [`INST_ADDR_WIDTH-1:0] current_side_logic_bjp_adder_result;
	    wire                        current_side_logic_req_mul;
	    wire                        current_side_logic_mul_op_mul;
	    wire                        current_side_logic_mul_op_mulh;
	    wire                        current_side_logic_mul_op_mulhsu;
	    wire                        current_side_logic_mul_op_mulhu;
	    wire                        current_side_logic_req_div;
	    wire                        current_side_logic_div_op_div;
	    wire                        current_side_logic_div_op_divu;
	    wire                        current_side_logic_div_op_rem;
	    wire                        current_side_logic_div_op_remu;
	    wire                        current_side_logic_div_op_word;
	    wire                        current_side_logic_req_csr;
	    wire                        current_side_logic_csr_csrrw;
	    wire                        current_side_logic_csr_csrrs;
	    wire                        current_side_logic_csr_csrrc;
	    wire                        current_side_logic_req_mem;
	    wire                        current_side_logic_mem_op_lb;
	    wire                        current_side_logic_mem_op_lh;
	    wire                        current_side_logic_mem_op_lw;
	    wire                        current_side_logic_mem_op_lbu;
	    wire                        current_side_logic_mem_op_lhu;
	    wire                        current_side_logic_mem_op_lwu;
	    wire                        current_side_logic_mem_op_ld;
	    wire                        current_side_logic_mem_op_load;
	    wire                        current_side_logic_mem_op_store;
	    wire                        current_side_logic_mem_op_sb;
	    wire                        current_side_logic_mem_op_sh;
	    wire                        current_side_logic_mem_op_sw;
	    wire                        current_side_logic_mem_op_sd;
	    wire                        current_side_logic_mem_op_amo;
	    wire [`AMO_OP_WIDTH-1:0]    current_side_logic_mem_amo_op;
	    wire                        current_side_logic_mem_op_amo_d;
	    wire [`BUS_ADDR_WIDTH-1:0]  current_side_logic_mem_addr;
	    wire [(`BUS_DATA_WIDTH/8)-1:0] current_side_logic_mem_wmask;
	    wire                        current_side_logic_mem_misaligned_load;
	    wire                        current_side_logic_mem_misaligned_store;
	    wire                        current_side_logic_sys_op_nop;
	    wire                        current_side_logic_sys_op_mret;
	    wire                        current_side_logic_sys_op_ecall;
	    wire                        current_side_logic_sys_op_ebreak;
	    wire                        current_side_logic_sys_op_fence;
	    wire                        current_side_logic_sys_op_dret;

    wire                        logic_sys_op_nop;
    wire                        logic_sys_op_mret;
    wire                        logic_sys_op_ecall;
    wire                        logic_sys_op_ebreak;
    wire                        logic_sys_op_fence;
    wire                        logic_sys_op_dret;

    wire hdu_inst_we_en;
    wire hdu_inst2_we_en;

		    localparam bit ENABLE_DISPATCH_WAIT3 = (`ENABLE_DISPATCH_WAIT3 != 0);
		    localparam bit ENABLE_DISPATCH_WAIT4 =
		        ENABLE_DISPATCH_WAIT3 && (`ENABLE_DISPATCH_WAIT4 != 0);
		    localparam bit ENABLE_LANE1_WAIT_CAPTURE = 1'b1;
    localparam int OOO_DP_ROB_IDX_WIDTH = $clog2(`OOO_ROB_DEPTH);
    localparam int OOO_DP_PHYS_IDX_WIDTH = $clog2(`OOO_PHYS_REGS);
    localparam int OOO_DP_ROB_COUNT_WIDTH = $clog2(`OOO_ROB_DEPTH + 1);
    localparam int OOO_DP_IQ_COUNT_WIDTH = $clog2(`OOO_IQ_DEPTH + 1);
    localparam int OOO_DP_LQ_COUNT_WIDTH = $clog2(`OOO_LQ_DEPTH + 1);
    localparam int OOO_DP_SQ_COUNT_WIDTH = $clog2(`OOO_SQ_DEPTH + 1);
    localparam int OOO_DP_BR_COUNT_WIDTH = $clog2(`OOO_BRANCH_CKPT_DEPTH + 1);
    localparam int OOO_DP_PHYS_COUNT_WIDTH = $clog2(`OOO_PHYS_REGS + 1);
    localparam int OOO_DP_MAP_DEPTH = (1 << `COMMIT_ID_WIDTH);

    function automatic [OOO_DP_ROB_COUNT_WIDTH-1:0] dp_rob_age_distance(
        input [OOO_DP_ROB_IDX_WIDTH-1:0] idx,
        input [OOO_DP_ROB_IDX_WIDTH-1:0] head
    );
        begin
            if (idx >= head) begin
                dp_rob_age_distance =
                    OOO_DP_ROB_COUNT_WIDTH'(idx - head);
            end else begin
                dp_rob_age_distance =
                    OOO_DP_ROB_COUNT_WIDTH'(`OOO_ROB_DEPTH) -
                    OOO_DP_ROB_COUNT_WIDTH'(head) +
                    OOO_DP_ROB_COUNT_WIDTH'(idx);
            end
        end
    endfunction

    wire dp_uop0_valid;
    wire dp_uop1_valid;
    wire [`REG_DATA_WIDTH-1:0] dp_uop0_rs1_data;
    wire [`REG_DATA_WIDTH-1:0] dp_uop0_rs2_data;
    wire [`REG_DATA_WIDTH-1:0] dp_uop1_rs1_data;
    wire [`REG_DATA_WIDTH-1:0] dp_uop1_rs2_data;
    wire [`COMMIT_ID_WIDTH-1:0] dp_uop0_legacy_commit_id;
    wire [`COMMIT_ID_WIDTH-1:0] dp_uop1_legacy_commit_id;
    wire dp_issue0_valid;
    wire dp_issue1_valid;
    wire dp_issue0_ready;
    wire dp_issue1_ready;
    wire dp_issue0_pipe_ex1;
    wire dp_issue1_pipe_ex1;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_issue0_rob_id;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_issue1_rob_id;
    wire [2:0] dp_issue0_kind;
    wire [2:0] dp_issue1_kind;
    wire [`DECINFO_WIDTH-1:0] dp_issue0_dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] dp_issue1_dec_info_bus;
    wire [`REG_DATA_WIDTH-1:0] dp_issue0_dec_imm;
    wire [`REG_DATA_WIDTH-1:0] dp_issue1_dec_imm;
    wire [`INST_ADDR_WIDTH-1:0] dp_issue0_pc;
    wire [`INST_ADDR_WIDTH-1:0] dp_issue1_pc;
    wire [`INST_DATA_WIDTH-1:0] dp_issue0_inst;
    wire [`INST_DATA_WIDTH-1:0] dp_issue1_inst;
    wire dp_issue0_inst_len_2;
    wire dp_issue1_inst_len_2;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_issue0_src1_phys;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_issue0_src2_phys;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_issue1_src1_phys;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_issue1_src2_phys;
    wire [`REG_DATA_WIDTH-1:0] dp_issue0_src1_data;
    wire [`REG_DATA_WIDTH-1:0] dp_issue0_src2_data;
    wire [`REG_DATA_WIDTH-1:0] dp_issue1_src1_data;
    wire [`REG_DATA_WIDTH-1:0] dp_issue1_src2_data;
    wire [`COMMIT_ID_WIDTH-1:0] dp_issue0_legacy_commit_id;
    wire [`COMMIT_ID_WIDTH-1:0] dp_issue1_legacy_commit_id;
    wire [`REG_ADDR_WIDTH-1:0] dp_issue0_rd_arch;
    wire [`REG_ADDR_WIDTH-1:0] dp_issue1_rd_arch;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_issue0_dst_phys;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_issue1_dst_phys;
    wire dp_issue0_dst_we;
    wire dp_issue1_dst_we;
    wire dp_issue0_pred_branch;
    wire dp_issue1_pred_branch;
    wire dp_issue0_pred_jalr;
    wire dp_issue1_pred_jalr;
    wire [`INST_ADDR_WIDTH-1:0] dp_issue0_pred_target;
    wire [`INST_ADDR_WIDTH-1:0] dp_issue1_pred_target;
    wire [`ALKAID_BPU_GHR_BITS-1:0] dp_issue0_pred_history;
    wire [`ALKAID_BPU_GHR_BITS-1:0] dp_issue1_pred_history;
    wire [`ALKAID_BPU_CTR_BITS-1:0] dp_issue0_pred_counter;
    wire [`ALKAID_BPU_CTR_BITS-1:0] dp_issue1_pred_counter;
    wire dp_issue0_load_forward;
    wire dp_issue1_load_forward;
    wire [`REG_DATA_WIDTH-1:0] dp_issue0_load_forward_data;
    wire [`REG_DATA_WIDTH-1:0] dp_issue1_load_forward_data;
    wire dp_issue0_illegal;
    wire dp_issue1_illegal;
    wire dp_store_drain_valid;
    wire dp_store_drain_ready;
    wire dp_store_drain_fire;
    wire [`DECINFO_WIDTH-1:0] dp_store_drain_dec_info_bus;
    wire [`REG_DATA_WIDTH-1:0] dp_store_drain_dec_imm;
    wire [`INST_ADDR_WIDTH-1:0] dp_store_drain_pc;
    wire [`INST_DATA_WIDTH-1:0] dp_store_drain_inst;
    wire dp_store_drain_inst_len_2;
    wire [`REG_DATA_WIDTH-1:0] dp_store_drain_src1_data;
    wire [`REG_DATA_WIDTH-1:0] dp_store_drain_src2_data;
    wire [`COMMIT_ID_WIDTH-1:0] dp_store_drain_legacy_commit_id;
    wire dp_complete0_valid;
    wire dp_complete1_valid;
    wire dp_complete2_valid;
    wire dp_complete3_valid;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_complete0_rob_id;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_complete1_rob_id;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_complete2_rob_id;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_complete3_rob_id;
    wire dp_complete0_rd_we;
    wire dp_complete1_rd_we;
    wire dp_complete2_rd_we;
    wire dp_complete3_rd_we;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_complete0_rd_phys;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_complete1_rd_phys;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_complete2_rd_phys;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_complete3_rd_phys;
    wire [`REG_DATA_WIDTH-1:0] dp_complete2_data;
    wire [`REG_DATA_WIDTH-1:0] dp_complete3_data;
    wire [`COMMIT_ID_WIDTH-1:0] dp_complete2_commit_id;
    wire [`COMMIT_ID_WIDTH-1:0] dp_complete3_commit_id;
    wire dp_uop0_enq_fire;
    wire dp_uop1_enq_fire;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_uop0_enq_rob_id;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_uop1_enq_rob_id;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_uop0_enq_dst_phys;
    wire [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_uop1_enq_dst_phys;
    wire dp_uop0_enq_dst_we;
    wire dp_uop1_enq_dst_we;
    wire dp_dispatch_stall;
    wire dp_pair_blocked;
    wire [OOO_DP_ROB_COUNT_WIDTH-1:0] dp_rob_used;
    wire [OOO_DP_IQ_COUNT_WIDTH-1:0] dp_iq_used;
    wire [OOO_DP_LQ_COUNT_WIDTH-1:0] dp_lq_used;
    wire [OOO_DP_SQ_COUNT_WIDTH-1:0] dp_sq_used;
    wire [OOO_DP_BR_COUNT_WIDTH-1:0] dp_branch_ckpt_used;
    wire [OOO_DP_PHYS_COUNT_WIDTH-1:0] dp_phys_free;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_rob_head;
    wire dp_rob_full;
    wire dp_iq_full;
    wire dp_lq_full;
    wire dp_sq_full;
    wire dp_branch_ckpt_full;
    wire dp_branch_recover_ras_valid;
    wire [`ALKAID_RAS_IDX_BITS-1:0] dp_branch_recover_ras_sp;
    wire [`ALKAID_RAS_COUNT_BITS-1:0] dp_branch_recover_ras_count;
    wire dp_branch_commit0_valid;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_branch_commit0_rob_id;
    wire dp_branch_commit1_valid;
    wire [OOO_DP_ROB_IDX_WIDTH-1:0] dp_branch_commit1_rob_id;
    wire dp_commit0_valid;
    wire dp_commit1_valid;
    wire [`REG_ADDR_WIDTH-1:0] dp_commit0_rd_arch;
    wire [`REG_ADDR_WIDTH-1:0] dp_commit1_rd_arch;
    wire dp_commit0_rd_we;
    wire dp_commit1_rd_we;
    wire [`REG_DATA_WIDTH-1:0] dp_commit0_data;
    wire [`REG_DATA_WIDTH-1:0] dp_commit1_data;

    reg dp_map_valid [0:OOO_DP_MAP_DEPTH-1];
    reg [OOO_DP_ROB_IDX_WIDTH-1:0] dp_map_rob_id [0:OOO_DP_MAP_DEPTH-1];
    reg [OOO_DP_PHYS_IDX_WIDTH-1:0] dp_map_dst_phys [0:OOO_DP_MAP_DEPTH-1];
    reg dp_map_dst_we [0:OOO_DP_MAP_DEPTH-1];
    logic [OOO_DP_MAP_DEPTH-1:0] dp_branch_wb_flush_mask;
    reg dp_store_drain_pending_q;
    reg dp_store_drain_seen_busy_q;

    wire dp_branch_recover_valid =
        branch_recover_valid_i && !int_assert_i;
    wire [OOO_DP_ROB_COUNT_WIDTH-1:0] dp_branch_recover_age =
        dp_rob_age_distance(branch_recover_rob_id_i, dp_rob_head);
    wire dp_full_flush =
        int_assert_i ||
        (stall_flag_i[`CU_FLUSH] && !dp_branch_recover_valid);
    assign dp_store_drain_fire =
        dp_store_drain_valid && dp_store_drain_ready;
    wire dp_store_issue_fire = dp_store_drain_fire;
    wire dp_store_drain_complete =
        dp_store_drain_pending_q &&
        dp_store_drain_seen_busy_q &&
        !mem_store_busy_i;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dp_store_drain_pending_q <= 1'b0;
            dp_store_drain_seen_busy_q <= 1'b0;
        end else if (dp_full_flush) begin
            dp_store_drain_pending_q <= 1'b0;
            dp_store_drain_seen_busy_q <= 1'b0;
        end else begin
            if (dp_store_drain_complete) begin
                dp_store_drain_pending_q <= 1'b0;
                dp_store_drain_seen_busy_q <= 1'b0;
            end
            if (dp_store_issue_fire) begin
                dp_store_drain_pending_q <= 1'b1;
                dp_store_drain_seen_busy_q <= 1'b0;
            end else if (dp_store_drain_pending_q && mem_store_busy_i) begin
                dp_store_drain_seen_busy_q <= 1'b1;
            end
        end
    end

    // Heavy OoO resource domain. It owns rename/ROB/free-list/IQ and now
    // feeds the Alkaid execution pipes through a thin adapter below.
    ooo_dispatch_dp #(
        .ENABLE_SUPERSCALAR(ENABLE_SUPERSCALAR)
    ) u_ooo_dispatch_dp_shadow (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(dp_full_flush),
        .branch_recover_valid_i(dp_branch_recover_valid),
        .branch_recover_rob_id_i(branch_recover_rob_id_i),

        .uop0_valid_i(dp_uop0_valid),
        .uop0_dec_info_bus_i(dec_info_bus_i),
        .uop0_dec_imm_i(dec_imm_i),
        .uop0_pc_i(dec_pc_i),
        .uop0_inst_i(inst_i),
        .uop0_inst_len_2_i(inst_len_2_i),
        .uop0_rd_we_i(reg_we_i),
        .uop0_rd_i(reg_waddr_i),
        .uop0_rs1_re_i(rs1_re_i),
        .uop0_rs1_i(reg1_raddr_i),
        .uop0_rs1_data_i(dp_uop0_rs1_data),
        .uop0_rs2_re_i(rs2_re_i),
        .uop0_rs2_i(reg2_raddr_i),
        .uop0_rs2_data_i(dp_uop0_rs2_data),
        .uop0_legacy_commit_id_i(dp_uop0_legacy_commit_id),
        .uop0_pred_branch_i(is_pred_branch_i),
		        .uop0_pred_jalr_i(is_pred_jalr_i),
		        .uop0_pred_target_i(pred_target_i),
		        .uop0_pred_history_i(pred_history_i),
		        .uop0_pred_counter_i(pred_counter_i),
		        .uop0_ras_sp_i(ras_sp_i),
	        .uop0_ras_count_i(ras_count_i),
	        .uop0_illegal_i(illegal_inst_i),

        .uop1_valid_i(dp_uop1_valid),
        .uop1_dec_info_bus_i(lane1_dec_info_bus_i),
        .uop1_dec_imm_i(lane1_dec_imm_i),
        .uop1_pc_i(lane1_dec_pc_i),
        .uop1_inst_i(lane1_inst_i),
        .uop1_inst_len_2_i(lane1_inst_len_2_i),
        .uop1_rd_we_i(lane1_reg_we_i),
        .uop1_rd_i(lane1_reg_waddr_i),
        .uop1_rs1_re_i(lane1_rs1_re_i),
        .uop1_rs1_i(lane1_reg1_raddr_i),
        .uop1_rs1_data_i(dp_uop1_rs1_data),
        .uop1_rs2_re_i(lane1_rs2_re_i),
        .uop1_rs2_i(lane1_reg2_raddr_i),
        .uop1_rs2_data_i(dp_uop1_rs2_data),
        .uop1_legacy_commit_id_i(dp_uop1_legacy_commit_id),
        .uop1_pred_branch_i(lane1_is_pred_branch_i),
		        .uop1_pred_jalr_i(lane1_is_pred_jalr_i),
		        .uop1_pred_target_i(lane1_pred_target_i),
		        .uop1_pred_history_i(lane1_pred_history_i),
		        .uop1_pred_counter_i(lane1_pred_counter_i),
		        .uop1_ras_sp_i(lane1_ras_sp_i),
	        .uop1_ras_count_i(lane1_ras_count_i),
	        .uop1_illegal_i(lane1_illegal_inst_i),

        .complete0_valid_i(dp_complete0_valid),
        .complete0_rob_id_i(dp_complete0_rob_id),
        .complete0_rd_we_i(dp_complete0_rd_we),
        .complete0_rd_phys_i(dp_complete0_rd_phys),
        .complete0_data_i(commit_reg_wdata_i),
        .complete1_valid_i(dp_complete1_valid),
        .complete1_rob_id_i(dp_complete1_rob_id),
        .complete1_rd_we_i(dp_complete1_rd_we),
        .complete1_rd_phys_i(dp_complete1_rd_phys),
        .complete1_data_i(commit2_reg_wdata_i),
        .complete2_valid_i(dp_complete2_valid),
        .complete2_rob_id_i(dp_complete2_rob_id),
        .complete2_rd_we_i(dp_complete2_rd_we),
        .complete2_rd_phys_i(dp_complete2_rd_phys),
        .complete2_data_i(dp_complete2_data),
        .complete3_valid_i(dp_complete3_valid),
        .complete3_rob_id_i(dp_complete3_rob_id),
        .complete3_rd_we_i(dp_complete3_rd_we),
        .complete3_rd_phys_i(dp_complete3_rd_phys),
        .complete3_data_i(dp_complete3_data),
        .store_complete_valid_i(dp_store_drain_complete),
        .store_drain_ready_i(dp_store_drain_ready),
        .store_drain_valid_o(dp_store_drain_valid),
        .store_drain_dec_info_bus_o(dp_store_drain_dec_info_bus),
        .store_drain_dec_imm_o(dp_store_drain_dec_imm),
        .store_drain_pc_o(dp_store_drain_pc),
        .store_drain_inst_o(dp_store_drain_inst),
        .store_drain_inst_len_2_o(dp_store_drain_inst_len_2),
        .store_drain_src1_data_o(dp_store_drain_src1_data),
        .store_drain_src2_data_o(dp_store_drain_src2_data),
        .store_drain_legacy_commit_id_o(dp_store_drain_legacy_commit_id),

        .issue0_valid_o(dp_issue0_valid),
        .issue0_ready_i(dp_issue0_ready),
        .issue0_pipe_ex1_o(dp_issue0_pipe_ex1),
        .issue0_rob_id_o(dp_issue0_rob_id),
        .issue0_kind_o(dp_issue0_kind),
        .issue0_dec_info_bus_o(dp_issue0_dec_info_bus),
        .issue0_dec_imm_o(dp_issue0_dec_imm),
        .issue0_pc_o(dp_issue0_pc),
        .issue0_inst_o(dp_issue0_inst),
        .issue0_inst_len_2_o(dp_issue0_inst_len_2),
        .issue0_src1_phys_o(dp_issue0_src1_phys),
        .issue0_src2_phys_o(dp_issue0_src2_phys),
        .issue0_src1_data_o(dp_issue0_src1_data),
        .issue0_src2_data_o(dp_issue0_src2_data),
        .issue0_legacy_commit_id_o(dp_issue0_legacy_commit_id),
        .issue0_rd_arch_o(dp_issue0_rd_arch),
        .issue0_dst_phys_o(dp_issue0_dst_phys),
        .issue0_dst_we_o(dp_issue0_dst_we),
        .issue0_pred_branch_o(dp_issue0_pred_branch),
	        .issue0_pred_jalr_o(dp_issue0_pred_jalr),
	        .issue0_pred_target_o(dp_issue0_pred_target),
	        .issue0_pred_history_o(dp_issue0_pred_history),
	        .issue0_pred_counter_o(dp_issue0_pred_counter),
	        .issue0_load_forward_o(dp_issue0_load_forward),
	        .issue0_load_forward_data_o(dp_issue0_load_forward_data),
	        .issue0_illegal_o(dp_issue0_illegal),

        .issue1_valid_o(dp_issue1_valid),
        .issue1_ready_i(dp_issue1_ready),
        .issue1_pipe_ex1_o(dp_issue1_pipe_ex1),
        .issue1_rob_id_o(dp_issue1_rob_id),
        .issue1_kind_o(dp_issue1_kind),
        .issue1_dec_info_bus_o(dp_issue1_dec_info_bus),
        .issue1_dec_imm_o(dp_issue1_dec_imm),
        .issue1_pc_o(dp_issue1_pc),
        .issue1_inst_o(dp_issue1_inst),
        .issue1_inst_len_2_o(dp_issue1_inst_len_2),
        .issue1_src1_phys_o(dp_issue1_src1_phys),
        .issue1_src2_phys_o(dp_issue1_src2_phys),
        .issue1_src1_data_o(dp_issue1_src1_data),
        .issue1_src2_data_o(dp_issue1_src2_data),
        .issue1_legacy_commit_id_o(dp_issue1_legacy_commit_id),
        .issue1_rd_arch_o(dp_issue1_rd_arch),
        .issue1_dst_phys_o(dp_issue1_dst_phys),
        .issue1_dst_we_o(dp_issue1_dst_we),
        .issue1_pred_branch_o(dp_issue1_pred_branch),
	        .issue1_pred_jalr_o(dp_issue1_pred_jalr),
	        .issue1_pred_target_o(dp_issue1_pred_target),
	        .issue1_pred_history_o(dp_issue1_pred_history),
	        .issue1_pred_counter_o(dp_issue1_pred_counter),
	        .issue1_load_forward_o(dp_issue1_load_forward),
	        .issue1_load_forward_data_o(dp_issue1_load_forward_data),
	        .issue1_illegal_o(dp_issue1_illegal),

        .uop0_accept_o(),
        .uop1_accept_o(),
        .uop0_enq_fire_o(dp_uop0_enq_fire),
        .uop0_enq_rob_id_o(dp_uop0_enq_rob_id),
        .uop0_enq_dst_phys_o(dp_uop0_enq_dst_phys),
        .uop0_enq_dst_we_o(dp_uop0_enq_dst_we),
        .uop1_enq_fire_o(dp_uop1_enq_fire),
        .uop1_enq_rob_id_o(dp_uop1_enq_rob_id),
        .uop1_enq_dst_phys_o(dp_uop1_enq_dst_phys),
        .uop1_enq_dst_we_o(dp_uop1_enq_dst_we),
        .dispatch_stall_o(dp_dispatch_stall),
        .pair_blocked_o(dp_pair_blocked),
        .rob_used_o(dp_rob_used),
        .iq_used_o(dp_iq_used),
        .lq_used_o(dp_lq_used),
        .sq_used_o(dp_sq_used),
        .branch_ckpt_used_o(dp_branch_ckpt_used),
        .phys_free_o(dp_phys_free),
        .rob_head_o(dp_rob_head),
	        .rob_full_o(dp_rob_full),
	        .iq_full_o(dp_iq_full),
	        .lq_full_o(dp_lq_full),
	        .sq_full_o(dp_sq_full),
	        .branch_ckpt_full_o(dp_branch_ckpt_full),
	        .branch_recover_ras_valid_o(dp_branch_recover_ras_valid),
	        .branch_recover_ras_sp_o(dp_branch_recover_ras_sp),
	        .branch_recover_ras_count_o(dp_branch_recover_ras_count),
	        .commit0_valid_o(dp_commit0_valid),
        .commit0_rob_id_o(),
        .commit0_rd_arch_o(dp_commit0_rd_arch),
        .commit0_rd_we_o(dp_commit0_rd_we),
        .commit0_rd_phys_o(),
        .commit0_data_o(dp_commit0_data),
        .commit0_old_rd_phys_o(),
        .commit0_is_store_o(),
        .commit1_valid_o(dp_commit1_valid),
        .commit1_rob_id_o(),
        .commit1_rd_arch_o(dp_commit1_rd_arch),
        .commit1_rd_we_o(dp_commit1_rd_we),
        .commit1_rd_phys_o(),
        .commit1_data_o(dp_commit1_data),
        .commit1_old_rd_phys_o(),
        .commit1_is_store_o(),
        .commit0_branch_valid_o(dp_branch_commit0_valid),
        .commit0_branch_rob_id_o(dp_branch_commit0_rob_id),
        .commit1_branch_valid_o(dp_branch_commit1_valid),
        .commit1_branch_rob_id_o(dp_branch_commit1_rob_id)
    );

    assign dp_commit0_reg_we_o =
        dp_commit0_valid && dp_commit0_rd_we &&
        (dp_commit0_rd_arch != `ZeroReg);
    assign dp_commit0_reg_waddr_o = dp_commit0_rd_arch;
    assign dp_commit0_reg_wdata_o = dp_commit0_data;
    assign dp_commit1_reg_we_o =
        dp_commit1_valid && dp_commit1_rd_we &&
        (dp_commit1_rd_arch != `ZeroReg);
    assign dp_commit1_reg_waddr_o = dp_commit1_rd_arch;
    assign dp_commit1_reg_wdata_o = dp_commit1_data;
    assign branch_recover_ras_valid_o = dp_branch_recover_ras_valid;
    assign branch_recover_ras_sp_o = dp_branch_recover_ras_sp;
    assign branch_recover_ras_count_o = dp_branch_recover_ras_count;
    assign branch_commit0_valid_o = dp_branch_commit0_valid;
    assign branch_commit0_rob_id_o = dp_branch_commit0_rob_id;
    assign branch_commit1_valid_o = dp_branch_commit1_valid;
    assign branch_commit1_rob_id_o = dp_branch_commit1_rob_id;

	    (* max_fanout = 64 *) reg wait_valid;
    reg [`DECINFO_WIDTH-1:0] wait_dec_info_bus;
    reg [`REG_DATA_WIDTH-1:0] wait_dec_imm;
    reg [`INST_ADDR_WIDTH-1:0] wait_dec_pc;
    reg [`INST_DATA_WIDTH-1:0] wait_inst;
`ifdef ALKAID_ENABLE_C
    reg wait_inst_len_2;
`endif
    reg [`REG_DATA_WIDTH-1:0] wait_rs1_rdata;
    reg [`REG_DATA_WIDTH-1:0] wait_rs2_rdata;
    reg [`REG_ADDR_WIDTH-1:0] wait_reg_waddr;
    (* max_fanout = 64 *) reg wait_reg_we;
    reg [`COMMIT_ID_WIDTH-1:0] wait_commit_id;
    reg wait_wb_allocated;
    reg wait_rs1_re;
    reg [`EX_INFO_BUS_WIDTH-1:0] wait_ex_info_bus;
    reg wait_is_pred_branch;
    reg wait_is_pred_jalr;
    reg [`INST_ADDR_WIDTH-1:0] wait_pred_target;
    reg [`ALKAID_BPU_GHR_BITS-1:0] wait_pred_history;
    reg [`ALKAID_BPU_CTR_BITS-1:0] wait_pred_counter;
    reg wait_rs1_ready;
    reg wait_rs2_ready;
    reg [`COMMIT_ID_WIDTH-1:0] wait_rs1_dep_id;
    reg [`COMMIT_ID_WIDTH-1:0] wait_rs2_dep_id;
    (* max_fanout = 64 *) reg wait2_valid;
    reg [`DECINFO_WIDTH-1:0] wait2_dec_info_bus;
    reg [`REG_DATA_WIDTH-1:0] wait2_dec_imm;
    reg [`INST_ADDR_WIDTH-1:0] wait2_dec_pc;
    reg [`INST_DATA_WIDTH-1:0] wait2_inst;
`ifdef ALKAID_ENABLE_C
    reg wait2_inst_len_2;
`endif
    reg [`REG_DATA_WIDTH-1:0] wait2_rs1_rdata;
    reg [`REG_DATA_WIDTH-1:0] wait2_rs2_rdata;
    reg [`REG_ADDR_WIDTH-1:0] wait2_reg_waddr;
    (* max_fanout = 64 *) reg wait2_reg_we;
    reg [`COMMIT_ID_WIDTH-1:0] wait2_commit_id;
    reg wait2_wb_allocated;
    reg wait2_rs1_re;
    reg [`EX_INFO_BUS_WIDTH-1:0] wait2_ex_info_bus;
    reg wait2_is_pred_branch;
    reg wait2_is_pred_jalr;
    reg [`INST_ADDR_WIDTH-1:0] wait2_pred_target;
    reg [`ALKAID_BPU_GHR_BITS-1:0] wait2_pred_history;
    reg [`ALKAID_BPU_CTR_BITS-1:0] wait2_pred_counter;
    reg wait2_rs1_ready;
    reg wait2_rs2_ready;
    reg [`COMMIT_ID_WIDTH-1:0] wait2_rs1_dep_id;
    reg [`COMMIT_ID_WIDTH-1:0] wait2_rs2_dep_id;
    (* max_fanout = 64 *) reg wait3_valid;
    reg [`DECINFO_WIDTH-1:0] wait3_dec_info_bus;
    reg [`REG_DATA_WIDTH-1:0] wait3_dec_imm;
    reg [`INST_ADDR_WIDTH-1:0] wait3_dec_pc;
    reg [`INST_DATA_WIDTH-1:0] wait3_inst;
`ifdef ALKAID_ENABLE_C
    reg wait3_inst_len_2;
`endif
    reg [`REG_DATA_WIDTH-1:0] wait3_rs1_rdata;
    reg [`REG_DATA_WIDTH-1:0] wait3_rs2_rdata;
    reg [`REG_ADDR_WIDTH-1:0] wait3_reg_waddr;
    (* max_fanout = 64 *) reg wait3_reg_we;
    reg [`COMMIT_ID_WIDTH-1:0] wait3_commit_id;
    reg wait3_wb_allocated;
    reg wait3_rs1_re;
    reg [`EX_INFO_BUS_WIDTH-1:0] wait3_ex_info_bus;
    reg wait3_is_pred_branch;
    reg wait3_is_pred_jalr;
    reg [`INST_ADDR_WIDTH-1:0] wait3_pred_target;
    reg [`ALKAID_BPU_GHR_BITS-1:0] wait3_pred_history;
    reg [`ALKAID_BPU_CTR_BITS-1:0] wait3_pred_counter;
    reg wait3_rs1_ready;
    reg wait3_rs2_ready;
    reg [`COMMIT_ID_WIDTH-1:0] wait3_rs1_dep_id;
    reg [`COMMIT_ID_WIDTH-1:0] wait3_rs2_dep_id;
    (* max_fanout = 64 *) reg wait4_valid;
    reg [`DECINFO_WIDTH-1:0] wait4_dec_info_bus;
    reg [`REG_DATA_WIDTH-1:0] wait4_dec_imm;
    reg [`INST_ADDR_WIDTH-1:0] wait4_dec_pc;
    reg [`INST_DATA_WIDTH-1:0] wait4_inst;
`ifdef ALKAID_ENABLE_C
    reg wait4_inst_len_2;
`endif
    reg [`REG_DATA_WIDTH-1:0] wait4_rs1_rdata;
    reg [`REG_DATA_WIDTH-1:0] wait4_rs2_rdata;
    reg [`REG_ADDR_WIDTH-1:0] wait4_reg_waddr;
    (* max_fanout = 64 *) reg wait4_reg_we;
    reg [`COMMIT_ID_WIDTH-1:0] wait4_commit_id;
    reg wait4_wb_allocated;
    reg wait4_rs1_re;
    reg [`EX_INFO_BUS_WIDTH-1:0] wait4_ex_info_bus;
    reg wait4_is_pred_branch;
    reg wait4_is_pred_jalr;
    reg [`INST_ADDR_WIDTH-1:0] wait4_pred_target;
    reg [`ALKAID_BPU_GHR_BITS-1:0] wait4_pred_history;
    reg [`ALKAID_BPU_CTR_BITS-1:0] wait4_pred_counter;
    reg wait4_rs1_ready;
    reg wait4_rs2_ready;
    reg [`COMMIT_ID_WIDTH-1:0] wait4_rs1_dep_id;
    reg [`COMMIT_ID_WIDTH-1:0] wait4_rs2_dep_id;
    reg preserve_wait_on_flush;
    reg hdu_flush_rollback;
    reg control_barrier_busy_q;

	    wire [`DECINFO_GRP_WIDTH-1:0] current_grp = dec_info_bus_i[`DECINFO_GRP_BUS];
	    wire current_inst_valid = inst_valid_i && ((current_grp != `DECINFO_GRP_NONE) || illegal_inst_i);
	    wire current_is_alu_inst = (current_grp == `DECINFO_GRP_ALU);
	    wire current_is_mem_inst = (current_grp == `DECINFO_GRP_MEM);
	    wire current_is_bjp_inst = (current_grp == `DECINFO_GRP_BJP);
	    wire current_is_load = current_is_mem_inst && dec_info_bus_i[`DECINFO_MEM_OP_LOAD];
	    wire current_is_store = current_is_mem_inst && dec_info_bus_i[`DECINFO_MEM_OP_STORE];
`ifdef ALKAID_ENABLE_A
    wire current_is_plain_mem_inst =
        current_is_mem_inst && !dec_info_bus_i[`DECINFO_MEM_AMO];
`else
    wire current_is_plain_mem_inst = current_is_mem_inst;
`endif
    wire current_is_pair_load = current_is_plain_mem_inst && current_is_load;
    wire current_is_pair_store = current_is_plain_mem_inst && current_is_store;
		    wire current_is_mul_inst = (current_grp == `DECINFO_GRP_MULDIV) &&
		                               dec_info_bus_i[`DECINFO_MULDIV_OP_MUL];
    wire current_bjp_jalr = current_is_bjp_inst && dec_info_bus_i[`DECINFO_BJP_OP1RS1];
    wire current_bjp_cond_compare =
        current_is_bjp_inst && !current_bjp_jalr && !dec_info_bus_i[`DECINFO_BJP_JUMP];
    wire current_bjp_backward =
        current_bjp_cond_compare && dec_imm_i[`REG_DATA_WIDTH-1];
    wire current_is_barrier = (current_grp == `DECINFO_GRP_BJP) ||
                              (current_grp == `DECINFO_GRP_CSR) ||
                              (current_grp == `DECINFO_GRP_SYS) ||
                              current_is_store ||
                              illegal_inst_i;
    wire [`DECINFO_GRP_WIDTH-1:0] lane1_grp = lane1_dec_info_bus_i[`DECINFO_GRP_BUS];
	    wire lane1_is_alu_inst = (lane1_grp == `DECINFO_GRP_ALU);
		    wire lane1_is_mem_inst = (lane1_grp == `DECINFO_GRP_MEM);
`ifdef ALKAID_ENABLE_A
    wire lane1_is_plain_mem_inst =
        lane1_is_mem_inst && !lane1_dec_info_bus_i[`DECINFO_MEM_AMO];
`else
    wire lane1_is_plain_mem_inst = lane1_is_mem_inst;
`endif
    wire lane1_is_pair_load =
        lane1_is_plain_mem_inst && lane1_dec_info_bus_i[`DECINFO_MEM_OP_LOAD];
    wire lane1_is_pair_store =
        lane1_is_plain_mem_inst && lane1_dec_info_bus_i[`DECINFO_MEM_OP_STORE];
		    wire lane1_is_mul_inst = (lane1_grp == `DECINFO_GRP_MULDIV) &&
		                             lane1_dec_info_bus_i[`DECINFO_MULDIV_OP_MUL];
	    wire lane1_is_bjp_inst = (lane1_grp == `DECINFO_GRP_BJP);
	    wire lane1_bjp_jalr = lane1_is_bjp_inst &&
	                          lane1_dec_info_bus_i[`DECINFO_BJP_OP1RS1];
	    wire lane1_bjp_cond_compare =
	        lane1_is_bjp_inst && !lane1_bjp_jalr &&
	        !lane1_dec_info_bus_i[`DECINFO_BJP_JUMP];
		    wire lane1_pair_supported =
		        lane1_is_alu_inst || lane1_is_pair_load || lane1_is_pair_store ||
            lane1_is_mul_inst ||
		        lane1_bjp_cond_compare;
		    wire lane1_inst_valid = dispatch_lane1_enable && lane1_inst_valid_i &&
		                            ((lane1_grp != `DECINFO_GRP_NONE) || lane1_illegal_inst_i);
		    wire current_side_pair_supported =
		        current_is_alu_inst || current_is_pair_load || current_is_pair_store ||
		        current_is_mul_inst || current_bjp_cond_compare;
    wire [`INST_ADDR_WIDTH-1:0] lane1_expected_pc =
        dec_pc_i + (inst_len_2_i ? `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4);
    wire lane1_sequential_pc = (lane1_dec_pc_i == lane1_expected_pc);
    wire lane1_branch_alu_pair_supported =
        current_bjp_cond_compare &&
        (lane1_is_alu_inst || lane1_is_pair_load || lane1_is_pair_store ||
         lane1_is_mul_inst);
    wire lane1_primary_pair_supported =
        current_side_pair_supported &&
        lane1_pair_supported &&
        !(current_bjp_cond_compare && lane1_bjp_cond_compare);
    wire lane1_dep_lane0_rs1 =
        reg_we_i && lane1_rs1_re_i && (reg_waddr_i != `ZeroReg) &&
        (lane1_reg1_raddr_i == reg_waddr_i);
    wire lane1_dep_lane0_rs2 =
        reg_we_i && lane1_rs2_re_i && (reg_waddr_i != `ZeroReg) &&
        (lane1_reg2_raddr_i == reg_waddr_i);
    wire lane1_dep_lane0 = lane1_dep_lane0_rs1 || lane1_dep_lane0_rs2;
    wire lane1_waw_lane0 =
        reg_we_i && lane1_reg_we_i && (reg_waddr_i != `ZeroReg) &&
        (lane1_reg_waddr_i == reg_waddr_i);

    wire dp_lane1_frontend_live =
        lane1_inst_valid && lane1_sequential_pc && lane1_pair_supported;
    wire [1:0] dp_frontend_uop_need =
        {1'b0, current_inst_valid} + {1'b0, dp_lane1_frontend_live};
    wire [1:0] dp_frontend_phys_need =
        {1'b0, (current_inst_valid && reg_we_i &&
                (reg_waddr_i != `ZeroReg))} +
        {1'b0, (dp_lane1_frontend_live && lane1_reg_we_i &&
                (lane1_reg_waddr_i != `ZeroReg))};
    wire [1:0] dp_frontend_lq_need =
        {1'b0, (current_inst_valid && current_is_pair_load)} +
        {1'b0, (dp_lane1_frontend_live && lane1_is_pair_load)};
    wire [1:0] dp_frontend_sq_need =
        {1'b0, (current_inst_valid && current_is_pair_store)} +
        {1'b0, (dp_lane1_frontend_live && lane1_is_pair_store)};
    wire [1:0] dp_frontend_branch_need =
        {1'b0, (current_inst_valid && current_is_bjp_inst)} +
        {1'b0, (dp_lane1_frontend_live && lane1_is_bjp_inst)};
    wire [OOO_DP_ROB_COUNT_WIDTH-1:0] dp_rob_free =
        OOO_DP_ROB_COUNT_WIDTH'(`OOO_ROB_DEPTH) - dp_rob_used;
    wire [OOO_DP_IQ_COUNT_WIDTH-1:0] dp_iq_free =
        OOO_DP_IQ_COUNT_WIDTH'(`OOO_IQ_DEPTH) - dp_iq_used;
    wire [OOO_DP_LQ_COUNT_WIDTH-1:0] dp_lq_free =
        OOO_DP_LQ_COUNT_WIDTH'(`OOO_LQ_DEPTH) - dp_lq_used;
    wire [OOO_DP_SQ_COUNT_WIDTH-1:0] dp_sq_free =
        OOO_DP_SQ_COUNT_WIDTH'(`OOO_SQ_DEPTH) - dp_sq_used;
    wire dp_backend_resource_stall =
        current_inst_valid &&
        ((dp_rob_free < OOO_DP_ROB_COUNT_WIDTH'(dp_frontend_uop_need)) ||
         (dp_iq_free < OOO_DP_IQ_COUNT_WIDTH'(dp_frontend_uop_need)) ||
         (dp_lq_free < OOO_DP_LQ_COUNT_WIDTH'(dp_frontend_lq_need)) ||
         (dp_sq_free < OOO_DP_SQ_COUNT_WIDTH'(dp_frontend_sq_need)) ||
         ((dp_frontend_branch_need != 2'd0) && dp_branch_ckpt_full) ||
         (dp_phys_free <
          OOO_DP_PHYS_COUNT_WIDTH'(dp_frontend_phys_need)));

    wire [`DECINFO_GRP_WIDTH-1:0] wait_grp = wait_dec_info_bus[`DECINFO_GRP_BUS];
	    wire wait_is_mem_inst = (wait_grp == `DECINFO_GRP_MEM);
	    wire wait_is_load = wait_is_mem_inst && wait_dec_info_bus[`DECINFO_MEM_OP_LOAD];
	    wire wait_is_store = wait_is_mem_inst && wait_dec_info_bus[`DECINFO_MEM_OP_STORE];
`ifdef ALKAID_ENABLE_A
    wire wait_is_plain_mem_inst =
        wait_is_mem_inst && !wait_dec_info_bus[`DECINFO_MEM_AMO];
`else
    wire wait_is_plain_mem_inst = wait_is_mem_inst;
`endif
    wire wait_is_pair_load = wait_is_plain_mem_inst && wait_is_load;
    wire wait_is_pair_store = wait_is_plain_mem_inst && wait_is_store;
    wire wait_is_bjp_inst = (wait_grp == `DECINFO_GRP_BJP);
    wire wait_bjp_jalr = wait_is_bjp_inst && wait_dec_info_bus[`DECINFO_BJP_OP1RS1];
    wire wait_bjp_cond_compare =
        wait_is_bjp_inst && !wait_bjp_jalr && !wait_dec_info_bus[`DECINFO_BJP_JUMP];
    wire wait_requires_full_barrier = (wait_grp == `DECINFO_GRP_SYS);
    wire wait_is_barrier = wait_is_bjp_inst ||
                           (wait_grp == `DECINFO_GRP_CSR) ||
                           (wait_grp == `DECINFO_GRP_SYS) ||
                           wait_is_store;
    wire wait_barrier_busy =
        wait_requires_full_barrier ? long_inst_atom_lock_o :
        wait_is_barrier ? hdu_non_alu_busy :
        1'b0;
    wire [`DECINFO_GRP_WIDTH-1:0] wait2_grp = wait2_dec_info_bus[`DECINFO_GRP_BUS];
    wire wait2_is_mem_inst = (wait2_grp == `DECINFO_GRP_MEM);
    wire wait2_is_load = wait2_is_mem_inst && wait2_dec_info_bus[`DECINFO_MEM_OP_LOAD];
    wire wait2_is_store = wait2_is_mem_inst && wait2_dec_info_bus[`DECINFO_MEM_OP_STORE];
`ifdef ALKAID_ENABLE_A
    wire wait2_is_plain_mem_inst =
        wait2_is_mem_inst && !wait2_dec_info_bus[`DECINFO_MEM_AMO];
`else
    wire wait2_is_plain_mem_inst = wait2_is_mem_inst;
`endif
    wire wait2_is_pair_load = wait2_is_plain_mem_inst && wait2_is_load;
    wire wait2_is_pair_store = wait2_is_plain_mem_inst && wait2_is_store;
    wire wait2_is_bjp_inst = (wait2_grp == `DECINFO_GRP_BJP);
    wire wait2_bjp_jalr = wait2_is_bjp_inst && wait2_dec_info_bus[`DECINFO_BJP_OP1RS1];
    wire wait2_bjp_cond_compare =
        wait2_is_bjp_inst && !wait2_bjp_jalr && !wait2_dec_info_bus[`DECINFO_BJP_JUMP];
    wire wait2_is_barrier = wait2_is_bjp_inst ||
                            (wait2_grp == `DECINFO_GRP_CSR) ||
                            (wait2_grp == `DECINFO_GRP_SYS) ||
                            wait2_is_store;
    wire [`DECINFO_GRP_WIDTH-1:0] wait3_grp = wait3_dec_info_bus[`DECINFO_GRP_BUS];
    wire wait3_is_mem_inst = (wait3_grp == `DECINFO_GRP_MEM);
    wire wait3_is_load = wait3_is_mem_inst && wait3_dec_info_bus[`DECINFO_MEM_OP_LOAD];
    wire wait3_is_store = wait3_is_mem_inst && wait3_dec_info_bus[`DECINFO_MEM_OP_STORE];
`ifdef ALKAID_ENABLE_A
    wire wait3_is_plain_mem_inst =
        wait3_is_mem_inst && !wait3_dec_info_bus[`DECINFO_MEM_AMO];
`else
    wire wait3_is_plain_mem_inst = wait3_is_mem_inst;
`endif
    wire wait3_is_pair_load = wait3_is_plain_mem_inst && wait3_is_load;
    wire wait3_is_pair_store = wait3_is_plain_mem_inst && wait3_is_store;
    wire wait3_is_bjp_inst = (wait3_grp == `DECINFO_GRP_BJP);
    wire wait3_bjp_jalr = wait3_is_bjp_inst && wait3_dec_info_bus[`DECINFO_BJP_OP1RS1];
    wire wait3_bjp_cond_compare =
        wait3_is_bjp_inst && !wait3_bjp_jalr && !wait3_dec_info_bus[`DECINFO_BJP_JUMP];
    wire wait3_is_barrier = wait3_is_bjp_inst ||
                            (wait3_grp == `DECINFO_GRP_CSR) ||
                            (wait3_grp == `DECINFO_GRP_SYS) ||
                            wait3_is_store;
    wire [`DECINFO_GRP_WIDTH-1:0] wait4_grp = wait4_dec_info_bus[`DECINFO_GRP_BUS];
    wire wait4_is_mem_inst = (wait4_grp == `DECINFO_GRP_MEM);
    wire wait4_is_load = wait4_is_mem_inst && wait4_dec_info_bus[`DECINFO_MEM_OP_LOAD];
    wire wait4_is_store = wait4_is_mem_inst && wait4_dec_info_bus[`DECINFO_MEM_OP_STORE];
`ifdef ALKAID_ENABLE_A
    wire wait4_is_plain_mem_inst =
        wait4_is_mem_inst && !wait4_dec_info_bus[`DECINFO_MEM_AMO];
`else
    wire wait4_is_plain_mem_inst = wait4_is_mem_inst;
`endif
    wire wait4_is_pair_load = wait4_is_plain_mem_inst && wait4_is_load;
    wire wait4_is_pair_store = wait4_is_plain_mem_inst && wait4_is_store;
    wire wait4_is_bjp_inst = (wait4_grp == `DECINFO_GRP_BJP);
    wire wait4_bjp_jalr = wait4_is_bjp_inst && wait4_dec_info_bus[`DECINFO_BJP_OP1RS1];
    wire wait4_bjp_cond_compare =
        wait4_is_bjp_inst && !wait4_bjp_jalr && !wait4_dec_info_bus[`DECINFO_BJP_JUMP];
    wire wait4_is_barrier = wait4_is_bjp_inst ||
                            (wait4_grp == `DECINFO_GRP_CSR) ||
                            (wait4_grp == `DECINFO_GRP_SYS) ||
                            wait4_is_store;

    wire hdu_waw_hazard;
    wire hdu_waw_blocked;
    wire hdu_fifo_full;
    wire hdu_struct_hazard;
    wire hdu_barrier_hazard;
    wire hdu_raw_hazard;
    wire hdu_hazard_blocked;
    wire hdu_rs1_dep_blocked;
    wire hdu_rs2_dep_blocked;
    wire hdu_agu_forward_op1;
    wire hdu_non_alu_busy;
    wire hdu_rs1_dep_valid;
    wire hdu_rs2_dep_valid;
    wire hdu_lane1_raw_hazard;
    wire hdu_lane1_waw_hazard;
    wire hdu_lane1_rs1_dep_valid;
    wire hdu_lane1_rs2_dep_valid;
    wire hdu_lane1_rs1_dep_blocked;
    wire hdu_lane1_rs2_dep_blocked;
    wire [`COMMIT_ID_WIDTH-1:0] hdu_rs1_dep_id;
    wire [`COMMIT_ID_WIDTH-1:0] hdu_rs2_dep_id;
    wire [`COMMIT_ID_WIDTH-1:0] hdu_lane1_rs1_dep_id;
    wire [`COMMIT_ID_WIDTH-1:0] hdu_lane1_rs2_dep_id;
    wire [`BYPASS_SRC_WIDTH-1:0] hdu_bypass_src_op1;
    wire [`BYPASS_SRC_WIDTH-1:0] hdu_bypass_src_op2;
    wire hdu_bypass_bank_op1;
    wire hdu_bypass_bank_op2;
    wire [`BYPASS_SRC_WIDTH-1:0] hdu_lane1_bypass_src_op1;
    wire [`BYPASS_SRC_WIDTH-1:0] hdu_lane1_bypass_src_op2;
    wire hdu_lane1_bypass_bank_op1;
    wire hdu_lane1_bypass_bank_op2;
    wire hdu_alu_result_bank;
    wire hdu_alu_result_bank2;

    wire exu_lsu_bypass_valid_timing = exu_lsu_bypass_valid_i;
    wire exu_mul_bypass_valid_timing = exu_mul_bypass_valid_i;
    wire wait_is_alu_inst = (wait_grp == `DECINFO_GRP_ALU);
    wire wait_is_mul_inst = (wait_grp == `DECINFO_GRP_MULDIV) &&
                            wait_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait_is_div_inst = (wait_grp == `DECINFO_GRP_MULDIV) &&
                            !wait_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait2_is_alu_inst = (wait2_grp == `DECINFO_GRP_ALU);
    wire wait2_is_mul_inst = (wait2_grp == `DECINFO_GRP_MULDIV) &&
                             wait2_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait2_is_div_inst = (wait2_grp == `DECINFO_GRP_MULDIV) &&
                             !wait2_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait3_is_alu_inst = (wait3_grp == `DECINFO_GRP_ALU);
    wire wait3_is_mul_inst = (wait3_grp == `DECINFO_GRP_MULDIV) &&
                             wait3_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait4_is_alu_inst = (wait4_grp == `DECINFO_GRP_ALU);
    wire wait4_is_mul_inst = (wait4_grp == `DECINFO_GRP_MULDIV) &&
                             wait4_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait_rs1_alu_bypass_allowed =
        wait_is_alu_inst || wait_is_mul_inst || wait_is_bjp_inst;
    wire wait_rs2_alu_bypass_allowed =
        wait_is_alu_inst || wait_is_mul_inst || wait_is_bjp_inst ||
        wait_is_store;
    wire wait_rs1_lsu_bypass_allowed =
        wait_is_alu_inst || wait_is_bjp_inst;
    wire wait_rs2_lsu_bypass_allowed =
        wait_is_alu_inst || wait_is_bjp_inst || wait_is_store;
    wire wait_rs1_mul_bypass_allowed =
        wait_is_alu_inst || wait_is_mul_inst || wait_is_bjp_inst;
    wire wait_rs2_mul_bypass_allowed =
        wait_is_alu_inst || wait_is_mul_inst || wait_is_bjp_inst ||
        wait_is_store;
    wire wait2_rs1_alu_bypass_allowed =
        wait2_is_alu_inst || wait2_is_mul_inst || wait2_is_bjp_inst;
    wire wait2_rs2_alu_bypass_allowed =
        wait2_is_alu_inst || wait2_is_mul_inst || wait2_is_bjp_inst ||
        wait2_is_store;
    wire wait2_rs1_lsu_bypass_allowed =
        wait2_is_alu_inst || wait2_is_bjp_inst;
    wire wait2_rs2_lsu_bypass_allowed =
        wait2_is_alu_inst || wait2_is_bjp_inst || wait2_is_store;
    wire wait2_rs1_mul_bypass_allowed =
        wait2_is_alu_inst || wait2_is_mul_inst || wait2_is_bjp_inst;
    wire wait2_rs2_mul_bypass_allowed =
        wait2_is_alu_inst || wait2_is_mul_inst || wait2_is_bjp_inst ||
        wait2_is_store;
    wire wait3_rs1_alu_bypass_allowed =
        wait3_is_alu_inst || wait3_is_mul_inst || wait3_is_bjp_inst;
    wire wait3_rs2_alu_bypass_allowed =
        wait3_is_alu_inst || wait3_is_mul_inst || wait3_is_bjp_inst ||
        wait3_is_store;
    wire wait3_rs1_lsu_bypass_allowed =
        wait3_is_alu_inst || wait3_is_bjp_inst;
    wire wait3_rs2_lsu_bypass_allowed =
        wait3_is_alu_inst || wait3_is_bjp_inst || wait3_is_store;
    wire wait3_rs1_mul_bypass_allowed =
        wait3_is_alu_inst || wait3_is_mul_inst || wait3_is_bjp_inst;
    wire wait3_rs2_mul_bypass_allowed =
        wait3_is_alu_inst || wait3_is_mul_inst || wait3_is_bjp_inst ||
        wait3_is_store;
    wire wait4_rs1_alu_bypass_allowed =
        wait4_is_alu_inst || wait4_is_mul_inst || wait4_is_bjp_inst;
    wire wait4_rs2_alu_bypass_allowed =
        wait4_is_alu_inst || wait4_is_mul_inst || wait4_is_bjp_inst ||
        wait4_is_store;
    wire wait4_rs1_lsu_bypass_allowed =
        wait4_is_alu_inst || wait4_is_bjp_inst;
    wire wait4_rs2_lsu_bypass_allowed =
        wait4_is_alu_inst || wait4_is_bjp_inst || wait4_is_store;
    wire wait4_rs1_mul_bypass_allowed =
        wait4_is_alu_inst || wait4_is_mul_inst || wait4_is_bjp_inst;
    wire wait4_rs2_mul_bypass_allowed =
        wait4_is_alu_inst || wait4_is_mul_inst || wait4_is_bjp_inst ||
        wait4_is_store;
    wire wait_rs1_alu_bypass_now = wait_valid && !wait_rs1_ready &&
                                    exu_alu_bypass_valid_i &&
                                    (wait_rs1_dep_id == exu_alu_bypass_commit_id_i);
    wire wait_rs2_alu_bypass_now = wait_valid && !wait_rs2_ready &&
                                    exu_alu_bypass_valid_i &&
                                    (wait_rs2_dep_id == exu_alu_bypass_commit_id_i);
    wire wait_rs1_alu1_bypass_now = wait_valid && !wait_rs1_ready &&
                                     exu_alu1_bypass_valid_i &&
                                     (wait_rs1_dep_id == exu_alu1_bypass_commit_id_i);
    wire wait_rs2_alu1_bypass_now = wait_valid && !wait_rs2_ready &&
                                     exu_alu1_bypass_valid_i &&
                                     (wait_rs2_dep_id == exu_alu1_bypass_commit_id_i);
    wire wait_rs1_alu_issue_bypass_now =
        wait_rs1_alu_bypass_allowed &&
        (wait_rs1_alu_bypass_now || wait_rs1_alu1_bypass_now);
    wire wait_rs2_alu_issue_bypass_now =
        wait_rs2_alu_bypass_allowed &&
        (wait_rs2_alu_bypass_now || wait_rs2_alu1_bypass_now);
    wire wait_rs1_lsu_bypass_now = wait_valid && !wait_rs1_ready &&
                                    exu_lsu_bypass_valid_timing &&
                                    (wait_rs1_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait_rs2_lsu_bypass_now = wait_valid && !wait_rs2_ready &&
                                    exu_lsu_bypass_valid_timing &&
                                    (wait_rs2_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait_rs1_lsu_issue_bypass_now =
        wait_rs1_lsu_bypass_allowed && wait_rs1_lsu_bypass_now;
    wire wait_rs2_lsu_issue_bypass_now =
        wait_rs2_lsu_bypass_allowed && wait_rs2_lsu_bypass_now;
    wire wait_rs1_mul_bypass_now = wait_valid && !wait_rs1_ready &&
                                    exu_mul_bypass_valid_timing &&
                                    (wait_rs1_dep_id == exu_mul_bypass_commit_id_i);
    wire wait_rs2_mul_bypass_now = wait_valid && !wait_rs2_ready &&
                                    exu_mul_bypass_valid_timing &&
                                    (wait_rs2_dep_id == exu_mul_bypass_commit_id_i);
    wire wait_rs1_mul_issue_bypass_now =
        wait_rs1_mul_bypass_allowed && wait_rs1_mul_bypass_now;
    wire wait_rs2_mul_issue_bypass_now =
        wait_rs2_mul_bypass_allowed && wait_rs2_mul_bypass_now;
    wire [`BYPASS_SRC_WIDTH-1:0] wait_bypass_src_op1 = {
        wait_rs1_lsu_issue_bypass_now || wait_rs1_mul_issue_bypass_now,
        !wait_rs1_lsu_issue_bypass_now &&
            (wait_rs1_mul_issue_bypass_now || wait_rs1_alu_issue_bypass_now)
    };
    wire [`BYPASS_SRC_WIDTH-1:0] wait_bypass_src_op2 = {
        wait_rs2_lsu_issue_bypass_now || wait_rs2_mul_issue_bypass_now,
        !wait_rs2_lsu_issue_bypass_now &&
            (wait_rs2_mul_issue_bypass_now || wait_rs2_alu_issue_bypass_now)
    };
    wire wait_bypass_bank_op1 =
        wait_rs1_lsu_issue_bypass_now ? exu_lsu_bypass_bank_i :
        wait_rs1_mul_issue_bypass_now ? exu_mul_bypass_bank_i :
        wait_rs1_alu1_bypass_now ? exu_alu1_bypass_bank_i :
        exu_alu_bypass_bank_i;
    wire wait_bypass_bank_op2 =
        wait_rs2_lsu_issue_bypass_now ? exu_lsu_bypass_bank_i :
        wait_rs2_mul_issue_bypass_now ? exu_mul_bypass_bank_i :
        wait_rs2_alu1_bypass_now ? exu_alu1_bypass_bank_i :
        exu_alu_bypass_bank_i;
    wire wait2_rs1_alu_bypass_now = wait2_valid && !wait2_rs1_ready &&
                                     exu_alu_bypass_valid_i &&
                                     (wait2_rs1_dep_id == exu_alu_bypass_commit_id_i);
    wire wait2_rs2_alu_bypass_now = wait2_valid && !wait2_rs2_ready &&
                                     exu_alu_bypass_valid_i &&
                                     (wait2_rs2_dep_id == exu_alu_bypass_commit_id_i);
    wire wait2_rs1_alu1_bypass_now = wait2_valid && !wait2_rs1_ready &&
                                      exu_alu1_bypass_valid_i &&
                                      (wait2_rs1_dep_id == exu_alu1_bypass_commit_id_i);
    wire wait2_rs2_alu1_bypass_now = wait2_valid && !wait2_rs2_ready &&
                                      exu_alu1_bypass_valid_i &&
                                      (wait2_rs2_dep_id == exu_alu1_bypass_commit_id_i);
    wire wait2_rs1_alu_issue_bypass_now =
        wait2_rs1_alu_bypass_allowed &&
        (wait2_rs1_alu_bypass_now || wait2_rs1_alu1_bypass_now);
    wire wait2_rs2_alu_issue_bypass_now =
        wait2_rs2_alu_bypass_allowed &&
        (wait2_rs2_alu_bypass_now || wait2_rs2_alu1_bypass_now);
    wire wait2_rs1_lsu_bypass_now = wait2_valid && !wait2_rs1_ready &&
                                     exu_lsu_bypass_valid_timing &&
                                     (wait2_rs1_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait2_rs2_lsu_bypass_now = wait2_valid && !wait2_rs2_ready &&
                                     exu_lsu_bypass_valid_timing &&
                                     (wait2_rs2_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait2_rs1_lsu_issue_bypass_now =
        wait2_rs1_lsu_bypass_allowed && wait2_rs1_lsu_bypass_now;
    wire wait2_rs2_lsu_issue_bypass_now =
        wait2_rs2_lsu_bypass_allowed && wait2_rs2_lsu_bypass_now;
    wire wait2_rs1_mul_bypass_now = wait2_valid && !wait2_rs1_ready &&
                                     exu_mul_bypass_valid_timing &&
                                     (wait2_rs1_dep_id == exu_mul_bypass_commit_id_i);
    wire wait2_rs2_mul_bypass_now = wait2_valid && !wait2_rs2_ready &&
                                     exu_mul_bypass_valid_timing &&
                                     (wait2_rs2_dep_id == exu_mul_bypass_commit_id_i);
    wire wait2_rs1_mul_issue_bypass_now =
        wait2_rs1_mul_bypass_allowed && wait2_rs1_mul_bypass_now;
    wire wait2_rs2_mul_issue_bypass_now =
        wait2_rs2_mul_bypass_allowed && wait2_rs2_mul_bypass_now;
    wire [`BYPASS_SRC_WIDTH-1:0] wait2_bypass_src_op1 = {
        wait2_rs1_lsu_issue_bypass_now || wait2_rs1_mul_issue_bypass_now,
        !wait2_rs1_lsu_issue_bypass_now &&
            (wait2_rs1_mul_issue_bypass_now || wait2_rs1_alu_issue_bypass_now)
    };
    wire [`BYPASS_SRC_WIDTH-1:0] wait2_bypass_src_op2 = {
        wait2_rs2_lsu_issue_bypass_now || wait2_rs2_mul_issue_bypass_now,
        !wait2_rs2_lsu_issue_bypass_now &&
            (wait2_rs2_mul_issue_bypass_now || wait2_rs2_alu_issue_bypass_now)
    };
    wire wait2_bypass_bank_op1 =
        wait2_rs1_lsu_issue_bypass_now ? exu_lsu_bypass_bank_i :
        wait2_rs1_mul_issue_bypass_now ? exu_mul_bypass_bank_i :
        wait2_rs1_alu1_bypass_now ? exu_alu1_bypass_bank_i :
        exu_alu_bypass_bank_i;
    wire wait2_bypass_bank_op2 =
        wait2_rs2_lsu_issue_bypass_now ? exu_lsu_bypass_bank_i :
        wait2_rs2_mul_issue_bypass_now ? exu_mul_bypass_bank_i :
        wait2_rs2_alu1_bypass_now ? exu_alu1_bypass_bank_i :
        exu_alu_bypass_bank_i;
    wire wait3_rs1_alu_bypass_now = wait3_valid && !wait3_rs1_ready &&
                                     exu_alu_bypass_valid_i &&
                                     (wait3_rs1_dep_id == exu_alu_bypass_commit_id_i);
    wire wait3_rs2_alu_bypass_now = wait3_valid && !wait3_rs2_ready &&
                                     exu_alu_bypass_valid_i &&
                                     (wait3_rs2_dep_id == exu_alu_bypass_commit_id_i);
    wire wait3_rs1_alu1_bypass_now = wait3_valid && !wait3_rs1_ready &&
                                      exu_alu1_bypass_valid_i &&
                                      (wait3_rs1_dep_id == exu_alu1_bypass_commit_id_i);
    wire wait3_rs2_alu1_bypass_now = wait3_valid && !wait3_rs2_ready &&
                                      exu_alu1_bypass_valid_i &&
                                      (wait3_rs2_dep_id == exu_alu1_bypass_commit_id_i);
    wire wait3_rs1_alu_issue_bypass_now =
        wait3_rs1_alu_bypass_allowed &&
        (wait3_rs1_alu_bypass_now || wait3_rs1_alu1_bypass_now);
    wire wait3_rs2_alu_issue_bypass_now =
        wait3_rs2_alu_bypass_allowed &&
        (wait3_rs2_alu_bypass_now || wait3_rs2_alu1_bypass_now);
    wire wait3_rs1_lsu_bypass_now = wait3_valid && !wait3_rs1_ready &&
                                     exu_lsu_bypass_valid_timing &&
                                     (wait3_rs1_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait3_rs2_lsu_bypass_now = wait3_valid && !wait3_rs2_ready &&
                                     exu_lsu_bypass_valid_timing &&
                                     (wait3_rs2_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait3_rs1_lsu_issue_bypass_now =
        wait3_rs1_lsu_bypass_allowed && wait3_rs1_lsu_bypass_now;
    wire wait3_rs2_lsu_issue_bypass_now =
        wait3_rs2_lsu_bypass_allowed && wait3_rs2_lsu_bypass_now;
    wire wait3_rs1_mul_bypass_now = wait3_valid && !wait3_rs1_ready &&
                                     exu_mul_bypass_valid_timing &&
                                     (wait3_rs1_dep_id == exu_mul_bypass_commit_id_i);
    wire wait3_rs2_mul_bypass_now = wait3_valid && !wait3_rs2_ready &&
                                     exu_mul_bypass_valid_timing &&
                                     (wait3_rs2_dep_id == exu_mul_bypass_commit_id_i);
    wire wait3_rs1_mul_issue_bypass_now =
        wait3_rs1_mul_bypass_allowed && wait3_rs1_mul_bypass_now;
    wire wait3_rs2_mul_issue_bypass_now =
        wait3_rs2_mul_bypass_allowed && wait3_rs2_mul_bypass_now;
    wire [`BYPASS_SRC_WIDTH-1:0] wait3_bypass_src_op1 = {
        wait3_rs1_lsu_issue_bypass_now || wait3_rs1_mul_issue_bypass_now,
        !wait3_rs1_lsu_issue_bypass_now &&
            (wait3_rs1_mul_issue_bypass_now || wait3_rs1_alu_issue_bypass_now)
    };
    wire [`BYPASS_SRC_WIDTH-1:0] wait3_bypass_src_op2 = {
        wait3_rs2_lsu_issue_bypass_now || wait3_rs2_mul_issue_bypass_now,
        !wait3_rs2_lsu_issue_bypass_now &&
            (wait3_rs2_mul_issue_bypass_now || wait3_rs2_alu_issue_bypass_now)
    };
    wire wait3_bypass_bank_op1 =
        wait3_rs1_lsu_issue_bypass_now ? exu_lsu_bypass_bank_i :
        wait3_rs1_mul_issue_bypass_now ? exu_mul_bypass_bank_i :
        wait3_rs1_alu1_bypass_now ? exu_alu1_bypass_bank_i :
        exu_alu_bypass_bank_i;
    wire wait3_bypass_bank_op2 =
        wait3_rs2_lsu_issue_bypass_now ? exu_lsu_bypass_bank_i :
        wait3_rs2_mul_issue_bypass_now ? exu_mul_bypass_bank_i :
        wait3_rs2_alu1_bypass_now ? exu_alu1_bypass_bank_i :
        exu_alu_bypass_bank_i;
    wire wait4_rs1_alu_bypass_now = wait4_valid && !wait4_rs1_ready &&
                                     exu_alu_bypass_valid_i &&
                                     (wait4_rs1_dep_id == exu_alu_bypass_commit_id_i);
    wire wait4_rs2_alu_bypass_now = wait4_valid && !wait4_rs2_ready &&
                                     exu_alu_bypass_valid_i &&
                                     (wait4_rs2_dep_id == exu_alu_bypass_commit_id_i);
    wire wait4_rs1_alu1_bypass_now = wait4_valid && !wait4_rs1_ready &&
                                      exu_alu1_bypass_valid_i &&
                                      (wait4_rs1_dep_id == exu_alu1_bypass_commit_id_i);
    wire wait4_rs2_alu1_bypass_now = wait4_valid && !wait4_rs2_ready &&
                                      exu_alu1_bypass_valid_i &&
                                      (wait4_rs2_dep_id == exu_alu1_bypass_commit_id_i);
    wire wait4_rs1_alu_issue_bypass_now =
        wait4_rs1_alu_bypass_allowed &&
        (wait4_rs1_alu_bypass_now || wait4_rs1_alu1_bypass_now);
    wire wait4_rs2_alu_issue_bypass_now =
        wait4_rs2_alu_bypass_allowed &&
        (wait4_rs2_alu_bypass_now || wait4_rs2_alu1_bypass_now);
    wire wait4_rs1_lsu_bypass_now = wait4_valid && !wait4_rs1_ready &&
                                     exu_lsu_bypass_valid_timing &&
                                     (wait4_rs1_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait4_rs2_lsu_bypass_now = wait4_valid && !wait4_rs2_ready &&
                                     exu_lsu_bypass_valid_timing &&
                                     (wait4_rs2_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait4_rs1_lsu_issue_bypass_now =
        wait4_rs1_lsu_bypass_allowed && wait4_rs1_lsu_bypass_now;
    wire wait4_rs2_lsu_issue_bypass_now =
        wait4_rs2_lsu_bypass_allowed && wait4_rs2_lsu_bypass_now;
    wire wait4_rs1_mul_bypass_now = wait4_valid && !wait4_rs1_ready &&
                                     exu_mul_bypass_valid_timing &&
                                     (wait4_rs1_dep_id == exu_mul_bypass_commit_id_i);
    wire wait4_rs2_mul_bypass_now = wait4_valid && !wait4_rs2_ready &&
                                     exu_mul_bypass_valid_timing &&
                                     (wait4_rs2_dep_id == exu_mul_bypass_commit_id_i);
    wire wait4_rs1_mul_issue_bypass_now =
        wait4_rs1_mul_bypass_allowed && wait4_rs1_mul_bypass_now;
    wire wait4_rs2_mul_issue_bypass_now =
        wait4_rs2_mul_bypass_allowed && wait4_rs2_mul_bypass_now;
    wire [`BYPASS_SRC_WIDTH-1:0] wait4_bypass_src_op1 = {
        wait4_rs1_lsu_issue_bypass_now || wait4_rs1_mul_issue_bypass_now,
        !wait4_rs1_lsu_issue_bypass_now &&
            (wait4_rs1_mul_issue_bypass_now || wait4_rs1_alu_issue_bypass_now)
    };
    wire [`BYPASS_SRC_WIDTH-1:0] wait4_bypass_src_op2 = {
        wait4_rs2_lsu_issue_bypass_now || wait4_rs2_mul_issue_bypass_now,
        !wait4_rs2_lsu_issue_bypass_now &&
            (wait4_rs2_mul_issue_bypass_now || wait4_rs2_alu_issue_bypass_now)
    };
    wire wait4_bypass_bank_op1 =
        wait4_rs1_lsu_issue_bypass_now ? exu_lsu_bypass_bank_i :
        wait4_rs1_mul_issue_bypass_now ? exu_mul_bypass_bank_i :
        wait4_rs1_alu1_bypass_now ? exu_alu1_bypass_bank_i :
        exu_alu_bypass_bank_i;
    wire wait4_bypass_bank_op2 =
        wait4_rs2_lsu_issue_bypass_now ? exu_lsu_bypass_bank_i :
        wait4_rs2_mul_issue_bypass_now ? exu_mul_bypass_bank_i :
        wait4_rs2_alu1_bypass_now ? exu_alu1_bypass_bank_i :
        exu_alu_bypass_bank_i;
    localparam int AGU_FORWARD_DEPTH = (1 << `COMMIT_ID_WIDTH);
    reg [AGU_FORWARD_DEPTH-1:0] agu_forward_valid;
    reg [AGU_FORWARD_DEPTH-1:0][`BUS_ADDR_WIDTH-1:0] agu_forward_data;
    wire current_rs1_agu_forward_hold = hdu_agu_forward_op1;
    wire wait_rs1_agu_bypass_hold_now =
        wait_valid && wait_is_mem_inst && wait_rs1_re && !wait_rs1_ready &&
        agu_forward_valid[wait_rs1_dep_id];
    wire wait2_rs1_agu_bypass_hold_now =
        wait2_valid && wait2_is_mem_inst && wait2_rs1_re && !wait2_rs1_ready &&
        agu_forward_valid[wait2_rs1_dep_id];
    wire wait3_rs1_agu_bypass_hold_now =
        wait3_valid && wait3_is_mem_inst && wait3_rs1_re && !wait3_rs1_ready &&
        agu_forward_valid[wait3_rs1_dep_id];
    wire wait4_rs1_agu_bypass_hold_now =
        wait4_valid && wait4_is_mem_inst && wait4_rs1_re && !wait4_rs1_ready &&
        agu_forward_valid[wait4_rs1_dep_id];
    wire wait_rs1_ready_fast = wait_rs1_ready ||
                               (|wait_bypass_src_op1) ||
                               wait_rs1_agu_bypass_hold_now;
    wire wait_rs2_ready_fast = wait_rs2_ready ||
                               (|wait_bypass_src_op2);
    wire wait2_rs1_ready_fast = wait2_rs1_ready ||
                                (|wait2_bypass_src_op1) ||
                                wait2_rs1_agu_bypass_hold_now;
    wire wait2_rs2_ready_fast = wait2_rs2_ready ||
                                (|wait2_bypass_src_op2);
    wire wait3_rs1_ready_fast = wait3_rs1_ready ||
                                (|wait3_bypass_src_op1) ||
                                wait3_rs1_agu_bypass_hold_now;
    wire wait3_rs2_ready_fast = wait3_rs2_ready ||
                                (|wait3_bypass_src_op2);
    wire wait4_rs1_ready_fast = wait4_rs1_ready ||
                                (|wait4_bypass_src_op1) ||
                                wait4_rs1_agu_bypass_hold_now;
    wire wait4_rs2_ready_fast = wait4_rs2_ready ||
                                (|wait4_bypass_src_op2);
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_rdata_fast = wait_rs1_rdata;
    wire [`BUS_ADDR_WIDTH-1:0] wait_rs1_rdata_mem_fast =
        wait_rs1_agu_bypass_hold_now ? agu_forward_data[wait_rs1_dep_id] :
        wait_rs1_rdata[`BUS_ADDR_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_rdata_exu_fast = wait_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait_rs2_rdata_fast = wait_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait_rs2_rdata_exu_fast = wait_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait2_rs1_rdata_fast = wait2_rs1_rdata;
    wire [`BUS_ADDR_WIDTH-1:0] wait2_rs1_rdata_mem_fast =
        wait2_rs1_agu_bypass_hold_now ? agu_forward_data[wait2_rs1_dep_id] :
        wait2_rs1_rdata[`BUS_ADDR_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] wait2_rs1_rdata_exu_fast = wait2_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait2_rs2_rdata_fast = wait2_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait2_rs2_rdata_exu_fast = wait2_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait3_rs1_rdata_fast = wait3_rs1_rdata;
    wire [`BUS_ADDR_WIDTH-1:0] wait3_rs1_rdata_mem_fast =
        wait3_rs1_agu_bypass_hold_now ? agu_forward_data[wait3_rs1_dep_id] :
        wait3_rs1_rdata[`BUS_ADDR_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] wait3_rs1_rdata_exu_fast = wait3_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait3_rs2_rdata_fast = wait3_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait3_rs2_rdata_exu_fast = wait3_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait4_rs1_rdata_fast = wait4_rs1_rdata;
    wire [`BUS_ADDR_WIDTH-1:0] wait4_rs1_rdata_mem_fast =
        wait4_rs1_agu_bypass_hold_now ? agu_forward_data[wait4_rs1_dep_id] :
        wait4_rs1_rdata[`BUS_ADDR_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] wait4_rs1_rdata_exu_fast = wait4_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait4_rs2_rdata_fast = wait4_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait4_rs2_rdata_exu_fast = wait4_rs2_rdata;

    wire wait_ready = wait_valid && wait_rs1_ready_fast && wait_rs2_ready_fast;
    wire wait2_ready = wait2_valid && wait2_rs1_ready_fast && wait2_rs2_ready_fast;
    wire wait3_ready = wait3_valid && wait3_rs1_ready_fast && wait3_rs2_ready_fast;
    wire wait4_ready = wait4_valid && wait4_rs1_ready_fast && wait4_rs2_ready_fast;
    wire current_rs1_dep_wait_queue = wait_valid && wait_reg_we && rs1_re_i &&
                                      (reg1_raddr_i != `ZeroReg) &&
                                      (reg1_raddr_i == wait_reg_waddr);
    wire current_rs2_dep_wait_queue = wait_valid && wait_reg_we && rs2_re_i &&
                                      (reg2_raddr_i != `ZeroReg) &&
                                      (reg2_raddr_i == wait_reg_waddr);
    wire current_rs1_dep_wait2_queue = wait2_valid && wait2_reg_we && rs1_re_i &&
                                       (reg1_raddr_i != `ZeroReg) &&
                                       (reg1_raddr_i == wait2_reg_waddr);
    wire current_rs2_dep_wait2_queue = wait2_valid && wait2_reg_we && rs2_re_i &&
                                       (reg2_raddr_i != `ZeroReg) &&
                                       (reg2_raddr_i == wait2_reg_waddr);
    wire current_rs1_dep_wait3_queue = wait3_valid && wait3_reg_we && rs1_re_i &&
                                       (reg1_raddr_i != `ZeroReg) &&
                                       (reg1_raddr_i == wait3_reg_waddr);
    wire current_rs2_dep_wait3_queue = wait3_valid && wait3_reg_we && rs2_re_i &&
                                       (reg2_raddr_i != `ZeroReg) &&
                                       (reg2_raddr_i == wait3_reg_waddr);
    wire current_rs1_dep_wait4_queue = wait4_valid && wait4_reg_we && rs1_re_i &&
                                       (reg1_raddr_i != `ZeroReg) &&
                                       (reg1_raddr_i == wait4_reg_waddr);
    wire current_rs2_dep_wait4_queue = wait4_valid && wait4_reg_we && rs2_re_i &&
                                       (reg2_raddr_i != `ZeroReg) &&
                                       (reg2_raddr_i == wait4_reg_waddr);
    wire current_dep_wait_queue = current_rs1_dep_wait_queue ||
                                  current_rs2_dep_wait_queue;
    wire current_dep_any_wait_queue = current_dep_wait_queue ||
                                      current_rs1_dep_wait2_queue ||
                                      current_rs2_dep_wait2_queue ||
                                      current_rs1_dep_wait3_queue ||
                                      current_rs2_dep_wait3_queue ||
                                      current_rs1_dep_wait4_queue ||
                                      current_rs2_dep_wait4_queue;
    wire current_waw_wait_queue = wait_valid && wait_reg_we && reg_we_i &&
                                  (reg_waddr_i != `ZeroReg) &&
                                  (reg_waddr_i == wait_reg_waddr);
    wire current_waw_wait2_queue = wait2_valid && wait2_reg_we && reg_we_i &&
                                   (reg_waddr_i != `ZeroReg) &&
                                   (reg_waddr_i == wait2_reg_waddr);
    wire current_waw_wait3_queue = wait3_valid && wait3_reg_we && reg_we_i &&
                                   (reg_waddr_i != `ZeroReg) &&
                                   (reg_waddr_i == wait3_reg_waddr);
    wire current_waw_wait4_queue = wait4_valid && wait4_reg_we && reg_we_i &&
                                   (reg_waddr_i != `ZeroReg) &&
                                   (reg_waddr_i == wait4_reg_waddr);
    wire current_waw_any_wait_queue = current_waw_wait_queue ||
                                      current_waw_wait2_queue ||
                                      current_waw_wait3_queue ||
                                      current_waw_wait4_queue;
    wire wait2_waw_wait_queue = wait2_valid && wait2_reg_we &&
                                wait_valid && wait_reg_we &&
                                (wait2_reg_waddr != `ZeroReg) &&
                                (wait2_reg_waddr == wait_reg_waddr);
    wire wait3_waw_wait_queue = wait3_valid && wait3_reg_we &&
                                wait_valid && wait_reg_we &&
                                (wait3_reg_waddr != `ZeroReg) &&
                                (wait3_reg_waddr == wait_reg_waddr);
    wire wait3_waw_wait2_queue = wait3_valid && wait3_reg_we &&
                                 wait2_valid && wait2_reg_we &&
                                 (wait3_reg_waddr != `ZeroReg) &&
                                 (wait3_reg_waddr == wait2_reg_waddr);
    wire wait3_waw_older_queue = wait3_waw_wait_queue ||
                                 wait3_waw_wait2_queue;
    wire wait4_waw_wait_queue = wait4_valid && wait4_reg_we &&
                                wait_valid && wait_reg_we &&
                                (wait4_reg_waddr != `ZeroReg) &&
                                (wait4_reg_waddr == wait_reg_waddr);
    wire wait4_waw_wait2_queue = wait4_valid && wait4_reg_we &&
                                 wait2_valid && wait2_reg_we &&
                                 (wait4_reg_waddr != `ZeroReg) &&
                                 (wait4_reg_waddr == wait2_reg_waddr);
    wire wait4_waw_wait3_queue = wait4_valid && wait4_reg_we &&
                                 wait3_valid && wait3_reg_we &&
                                 (wait4_reg_waddr != `ZeroReg) &&
                                 (wait4_reg_waddr == wait3_reg_waddr);
    wire wait4_waw_older_queue = wait4_waw_wait_queue ||
                                 wait4_waw_wait2_queue ||
                                 wait4_waw_wait3_queue;
    wire current_same_rd_load_chain =
        current_is_load && current_raw_blocked && reg_we_i && rs1_re_i &&
        (reg_waddr_i != `ZeroReg) && (reg_waddr_i == reg1_raddr_i) &&
        current_dep_any_wait_queue && current_waw_any_wait_queue &&
        !hdu_waw_hazard && !current_struct_blocked;
    wire current_load_waw_wait_queueable =
        current_is_load && current_raw_blocked && reg_we_i &&
        current_waw_any_wait_queue &&
        !hdu_waw_hazard && !current_struct_blocked;
    wire wait_struct_blocked = wait_is_store && hdu_non_alu_busy;
    wire issue_wait_pre = 1'b0;
    wire current_rs1_dep_blocked = hdu_rs1_dep_blocked;
    wire current_rs2_dep_blocked = hdu_rs2_dep_blocked;
    wire current_raw_blocked = hdu_raw_hazard;
    wire current_waw_blocked = hdu_waw_blocked;
    wire current_full_barrier = (current_grp == `DECINFO_GRP_SYS) ||
                                illegal_inst_i;
    wire current_struct_blocked = hdu_struct_hazard;
    wire current_needs_legacy_commit =
        current_inst_valid && reg_we_i && (reg_waddr_i != `ZeroReg);
    wire lane1_needs_legacy_commit =
        lane1_inst_valid && lane1_reg_we_i &&
        (lane1_reg_waddr_i != `ZeroReg);
    wire current_legacy_commit_stall =
        current_needs_legacy_commit && hdu_fifo_full;
    wire lane1_pair_legacy_commit_ok =
        !(current_needs_legacy_commit && lane1_needs_legacy_commit) ?
            !hdu_fifo_full :
            hdu_fifo_two_free;
    wire current_blocked = control_barrier_busy_q ||
                           dp_backend_resource_stall ||
                           current_legacy_commit_stall;
    wire current_bjp_wait_queueable =
        current_bjp_cond_compare && current_raw_blocked &&
        !hdu_waw_hazard && !current_struct_blocked;
    wire current_store_wait_queueable =
        current_is_store && current_raw_blocked &&
        !hdu_waw_hazard && !current_struct_blocked;
    wire wait_blocks_current_order = wait_is_barrier;
    wire wait2_blocks_current_order = wait2_valid && wait2_is_barrier;
    wire wait3_blocks_current_order = wait3_valid && wait3_is_barrier;
    wire wait4_blocks_current_order = wait4_valid && wait4_is_barrier;
    wire wait2_can_pass_wait =
        wait2_ready && !control_barrier_busy_q &&
        !wait2_is_barrier &&
        (!wait_valid || (!wait_ready && !wait_blocks_current_order));
    wire issue_wait2_pre = 1'b0;
    wire wait3_can_pass_wait =
        wait3_ready && !control_barrier_busy_q &&
        !wait3_is_barrier &&
        !wait3_waw_older_queue &&
        (!wait_valid || (!wait_ready && !wait_blocks_current_order)) &&
        (!wait2_valid || (!wait2_ready && !wait2_blocks_current_order));
    wire issue_wait3_pre = 1'b0;
    wire wait4_can_pass_wait =
        wait4_ready && !control_barrier_busy_q &&
        !wait4_is_barrier &&
        !wait4_waw_older_queue &&
        (!wait_valid || (!wait_ready && !wait_blocks_current_order)) &&
        (!wait2_valid || (!wait2_ready && !wait2_blocks_current_order)) &&
        (!wait3_valid || (!wait3_ready && !wait3_blocks_current_order));
    wire issue_wait4_pre = 1'b0;
    wire current_bjp_can_pass_wait =
        wait_valid && !wait_ready && current_bjp_cond_compare &&
        !wait2_valid && !current_bjp_backward &&
        !current_dep_any_wait_queue && !current_waw_any_wait_queue;
    wire current_blocked_by_wait = wait_valid && !wait_ready &&
                                   (wait_blocks_current_order || current_is_barrier ||
                                    current_dep_any_wait_queue ||
                                    current_waw_any_wait_queue) &&
                                   !current_bjp_can_pass_wait;
	    wire current_can_ooo_issue =
	        ((!current_is_barrier && !wait_blocks_current_order &&
	          !wait2_blocks_current_order && !wait3_blocks_current_order &&
	          !wait4_blocks_current_order) ||
	         current_bjp_can_pass_wait) &&
        !current_dep_any_wait_queue &&
        !current_waw_any_wait_queue;
    wire current_can_issue = current_inst_valid && !current_blocked;
    wire issue_current_pre = !issue_wait_pre && !issue_wait2_pre &&
                             !issue_wait3_pre && !issue_wait4_pre &&
                             current_can_issue;
    wire issue_valid_pre = issue_wait_pre || issue_wait2_pre ||
                           issue_wait3_pre || issue_wait4_pre ||
                           issue_current_pre;
    (* max_fanout = 64 *) wire issue_from_wait = issue_wait_pre;
    (* max_fanout = 64 *) wire issue_from_wait2 = issue_wait2_pre;
    (* max_fanout = 64 *) wire issue_from_wait3 = issue_wait3_pre;
    (* max_fanout = 64 *) wire issue_from_wait4 = issue_wait4_pre;
    wire issue_from_current = issue_current_pre;
    wire issue_from_any_wait = issue_from_wait || issue_from_wait2 ||
                               issue_from_wait3 || issue_from_wait4;
    wire post_wait_valid_pre = issue_wait_pre ? wait2_valid : wait_valid;
    wire post_wait2_valid_pre =
        (issue_wait_pre || issue_wait2_pre) ? wait3_valid : wait2_valid;
    wire post_wait3_valid_pre =
        (issue_wait_pre || issue_wait2_pre || issue_wait3_pre) ? wait4_valid :
        wait3_valid;
    wire post_wait4_valid_pre =
        (issue_wait_pre || issue_wait2_pre || issue_wait3_pre ||
         issue_wait4_pre) ? 1'b0 :
        wait4_valid;
	    wire wait3_capture_allowed = !current_is_barrier;
    wire wait4_capture_allowed = !current_is_barrier;
    wire wait_slot_available =
        ENABLE_DISPATCH_WAIT4 ?
        (!post_wait2_valid_pre ||
         (wait3_capture_allowed && !post_wait3_valid_pre) ||
         (wait4_capture_allowed && !post_wait4_valid_pre)) :
        ENABLE_DISPATCH_WAIT3 ?
        (!post_wait2_valid_pre ||
         (wait3_capture_allowed && !post_wait3_valid_pre)) :
        (!wait2_valid || issue_wait_pre || issue_wait2_pre);
    wire current_queueable = current_inst_valid &&
                             (!current_is_barrier ||
                              current_bjp_wait_queueable ||
                              current_store_wait_queueable) &&
                             (!current_waw_any_wait_queue ||
                              current_load_waw_wait_queueable) &&
                             !hdu_waw_hazard &&
                             !current_struct_blocked;
    wire capture_current_pre = 1'b0;
    wire queue_stall = current_inst_valid &&
                       !issue_current_pre &&
                       !capture_current_pre;
    wire dispatch_wait_update_blocked = stall_flag_i[`CU_STALL_DISPATCH] ||
                                        dp_backend_resource_stall ||
                                        (queue_stall && !issue_wait_pre &&
                                         !issue_wait2_pre &&
                                         !issue_wait3_pre &&
                                         !issue_wait4_pre);
    wire dispatch_blocked = dispatch_wait_update_blocked ||
                            stall_flag_i[`CU_FLUSH];
    wire issue_accept = issue_valid_pre && !dispatch_blocked;
    wire issue_hdu_accept = issue_valid_pre && !dispatch_wait_update_blocked;
    wire capture_current_accept = capture_current_pre &&
                                  !dispatch_wait_update_blocked &&
                                  !stall_flag_i[`CU_FLUSH] &&
                                  !int_assert_i;
    wire lane1_wait_capture_slot = wait_slot_available;
    wire lane1_wait_capture_supported =
        lane1_is_alu_inst || lane1_bjp_cond_compare || lane1_is_pair_load ||
        lane1_is_pair_store || lane1_is_mul_inst;
    wire lane1_wait_capture_has_dep =
        lane1_dep_lane0 || hdu_lane1_raw_hazard;
    wire lane1_wait_capture_current_safe =
        current_is_alu_inst && (!lane1_dep_lane0 || reg_we_i);
    wire lane1_wait_capture_older_rs1_dep =
        hdu_lane1_rs1_dep_valid && !lane1_dep_lane0_rs1;
    wire lane1_wait_capture_older_rs2_dep =
        hdu_lane1_rs2_dep_valid && !lane1_dep_lane0_rs2;
    wire lane1_wait_capture_lock_bypass =
        lane1_dep_lane0 &&
        !lane1_wait_capture_older_rs1_dep &&
        !lane1_wait_capture_older_rs2_dep;
    wire lane1_wait_capture_pre = 1'b0;
    wire lane1_wait_capture_accept =
        lane1_wait_capture_pre &&
        !dispatch_blocked &&
        !stall_flag_i[`CU_FLUSH] &&
        !int_assert_i;
    wire wait_capture_from_lane1 = lane1_wait_capture_accept;
    wire capture_any_accept = capture_current_accept ||
                              lane1_wait_capture_accept;
    wire capture_to_wait =
        capture_any_accept &&
        !post_wait_valid_pre;
    wire capture_to_wait2 =
        capture_any_accept &&
        post_wait_valid_pre && !post_wait2_valid_pre;
    wire capture_to_wait3 =
        ENABLE_DISPATCH_WAIT3 &&
        wait3_capture_allowed &&
        capture_any_accept &&
        post_wait_valid_pre && post_wait2_valid_pre && !post_wait3_valid_pre;
    wire capture_to_wait4 =
        ENABLE_DISPATCH_WAIT4 &&
        wait4_capture_allowed &&
        capture_any_accept &&
        post_wait_valid_pre && post_wait2_valid_pre &&
        post_wait3_valid_pre && !post_wait4_valid_pre;
    wire shift_wait2_to_wait =
        issue_accept && issue_from_wait && wait2_valid;
    wire shift_wait3_to_wait2 =
        issue_accept && (issue_from_wait || issue_from_wait2) && wait3_valid;
    wire shift_wait4_to_wait3 =
        issue_accept && (issue_from_wait || issue_from_wait2 || issue_from_wait3) &&
        wait4_valid;
    wire wait_data_capture_update = capture_to_wait;
    wire wait2_data_capture_update = capture_to_wait2;
    wire wait3_data_capture_update = capture_to_wait3;
    wire wait4_data_capture_update = capture_to_wait4;
    wire issue_current_bjp_over_wait =
        issue_accept && issue_from_current && current_bjp_can_pass_wait;
    localparam [`CU_BUS_WIDTH-1:0] CU_STALL_ID_MASK =
        ({{(`CU_BUS_WIDTH-1){1'b0}}, 1'b1} << `CU_STALL_ID);
    wire dispatch_pipe_has_issue =
        dp_uop0_enq_fire || dp_issue0_valid || dp_store_drain_valid;
    wire [`CU_BUS_WIDTH-1:0] dispatch_pipe_stall_flag =
        dispatch_pipe_has_issue ? (stall_flag_i & ~CU_STALL_ID_MASK) :
        stall_flag_i;
    wire dp_pipe_available =
        !dispatch_pipe_stall_flag[`CU_STALL_DISPATCH] &&
        !dispatch_pipe_stall_flag[`CU_FLUSH] &&
        !int_assert_i;
    assign dp_store_drain_ready =
        dp_pipe_available;
    assign dp_issue0_ready =
        dp_pipe_available && !dp_store_drain_valid;
    assign dp_issue1_ready =
        dispatch_lane1_enable && dp_pipe_available;

	    assign hazard_stall_o = dp_dispatch_stall ||
	                            dp_backend_resource_stall ||
	                            current_legacy_commit_stall ||
	                            (queue_stall && !current_side_pair_pre) ||
	                            control_barrier_busy_q;

    wire [`BUS_ADDR_WIDTH-1:0] current_rs1_mem_addr_data =
        current_rs1_agu_forward_hold ? agu_forward_data[hdu_rs1_dep_id] :
        rs1_rdata_i[`BUS_ADDR_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] current_rs1_capture_data = rs1_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] current_rs2_capture_data = rs2_rdata_i;

    wire current_rs1_dep_issue_wait = issue_wait_pre && current_rs1_dep_wait_queue;
    wire current_rs2_dep_issue_wait = issue_wait_pre && current_rs2_dep_wait_queue;
    wire current_rs1_alu_pass_dep = hdu_rs1_dep_valid && !current_rs1_dep_blocked;
    wire current_rs2_alu_pass_dep = hdu_rs2_dep_valid && !current_rs2_dep_blocked;
    wire current_rs1_bypass_dep_capture =
        capture_current_pre && current_rs1_alu_pass_dep;
    wire current_rs2_bypass_dep_capture =
        capture_current_pre && current_rs2_alu_pass_dep;
    wire current_rs1_capture_dep_valid =
        current_rs1_dep_issue_wait ||
        current_rs1_dep_blocked ||
        current_rs1_bypass_dep_capture;
    wire current_rs2_capture_dep_valid =
        current_rs2_dep_issue_wait ||
        current_rs2_dep_blocked ||
        current_rs2_bypass_dep_capture;
    wire [`COMMIT_ID_WIDTH-1:0] current_rs1_capture_dep_id =
        current_rs1_dep_issue_wait ? wait_commit_id : hdu_rs1_dep_id;
    wire [`COMMIT_ID_WIDTH-1:0] current_rs2_capture_dep_id =
        current_rs2_dep_issue_wait ? wait_commit_id : hdu_rs2_dep_id;
    wire current_rs1_capture_ready = !current_rs1_capture_dep_valid;
    wire current_rs2_capture_ready = !current_rs2_capture_dep_valid;
    wire [`REG_DATA_WIDTH-1:0] current_rs1_wait_capture_data = current_rs1_capture_data;
    wire [`REG_DATA_WIDTH-1:0] current_rs2_wait_capture_data = current_rs2_capture_data;
    wire lane1_wait_capture_rs1_blocked =
        lane1_dep_lane0_rs1 || hdu_lane1_rs1_dep_blocked;
    wire lane1_wait_capture_rs2_blocked =
        lane1_dep_lane0_rs2 || hdu_lane1_rs2_dep_blocked;
    wire [`COMMIT_ID_WIDTH-1:0] lane1_wait_capture_rs1_dep_id =
        lane1_dep_lane0_rs1 ? hdu_long_inst_id :
        hdu_lane1_rs1_dep_blocked ? hdu_lane1_rs1_dep_id :
        {`COMMIT_ID_WIDTH{1'b0}};
    wire [`COMMIT_ID_WIDTH-1:0] lane1_wait_capture_rs2_dep_id =
        lane1_dep_lane0_rs2 ? hdu_long_inst_id :
        hdu_lane1_rs2_dep_blocked ? hdu_lane1_rs2_dep_id :
        {`COMMIT_ID_WIDTH{1'b0}};
    wire [`REG_DATA_WIDTH-1:0] wait_capture_rs1_data =
        wait_capture_from_lane1 ? lane1_rs1_rdata_i :
                                  current_rs1_wait_capture_data;
    wire [`REG_DATA_WIDTH-1:0] wait_capture_rs2_data =
        wait_capture_from_lane1 ? lane1_rs2_rdata_i :
                                  current_rs2_wait_capture_data;
    wire wait_capture_rs1_ready =
        wait_capture_from_lane1 ? !lane1_wait_capture_rs1_blocked :
                                  current_rs1_capture_ready;
    wire wait_capture_rs2_ready =
        wait_capture_from_lane1 ? !lane1_wait_capture_rs2_blocked :
                                  current_rs2_capture_ready;
    wire [`COMMIT_ID_WIDTH-1:0] wait_capture_rs1_dep_id =
        wait_capture_from_lane1 ? lane1_wait_capture_rs1_dep_id :
                                  current_rs1_capture_dep_id;
    wire [`COMMIT_ID_WIDTH-1:0] wait_capture_rs2_dep_id =
        wait_capture_from_lane1 ? lane1_wait_capture_rs2_dep_id :
                                  current_rs2_capture_dep_id;
    wire [`DECINFO_WIDTH-1:0] wait_capture_dec_info_bus =
        wait_capture_from_lane1 ? lane1_dec_info_bus_i : dec_info_bus_i;
    wire [`REG_DATA_WIDTH-1:0] wait_capture_dec_imm =
        wait_capture_from_lane1 ? lane1_dec_imm_i : dec_imm_i;
    wire [`INST_ADDR_WIDTH-1:0] wait_capture_dec_pc =
        wait_capture_from_lane1 ? lane1_dec_pc_i : dec_pc_i;
    wire [`INST_DATA_WIDTH-1:0] wait_capture_inst =
        wait_capture_from_lane1 ? lane1_inst_i : inst_i;
`ifdef ALKAID_ENABLE_C
    wire wait_capture_inst_len_2 =
        wait_capture_from_lane1 ? lane1_inst_len_2_i : inst_len_2_i;
`endif
    wire [`REG_ADDR_WIDTH-1:0] wait_capture_reg_waddr =
        wait_capture_from_lane1 ? lane1_reg_waddr_i : reg_waddr_i;
    wire wait_capture_reg_we =
        wait_capture_from_lane1 ? lane1_reg_we_i : reg_we_i;
    wire [`COMMIT_ID_WIDTH-1:0] wait_capture_commit_id =
        wait_capture_from_lane1 ?
            (lane1_reg_we_i ? hdu_long_inst_id2 : {`COMMIT_ID_WIDTH{1'b0}}) :
            (reg_we_i ? hdu_long_inst_id : {`COMMIT_ID_WIDTH{1'b0}});
    wire wait_capture_wb_allocated =
        wait_capture_reg_we && (wait_capture_reg_waddr != `ZeroReg);
    wire wait_capture_rs1_re =
        wait_capture_from_lane1 ? lane1_rs1_re_i : rs1_re_i;
    wire [`EX_INFO_BUS_WIDTH-1:0] wait_capture_ex_info_bus =
        wait_capture_from_lane1 ? lane1_ex_info_bus_i : ex_info_bus_i;
    wire wait_capture_is_pred_branch =
        wait_capture_from_lane1 ? lane1_is_pred_branch_i : is_pred_branch_i;
    wire wait_capture_is_pred_jalr =
        wait_capture_from_lane1 ? lane1_is_pred_jalr_i : is_pred_jalr_i;
    wire [`INST_ADDR_WIDTH-1:0] wait_capture_pred_target =
        wait_capture_from_lane1 ? lane1_pred_target_i : pred_target_i;
    wire [`ALKAID_BPU_GHR_BITS-1:0] wait_capture_pred_history =
        wait_capture_from_lane1 ? lane1_pred_history_i : pred_history_i;
    wire [`ALKAID_BPU_CTR_BITS-1:0] wait_capture_pred_counter =
        wait_capture_from_lane1 ? lane1_pred_counter_i : pred_counter_i;

    wire wait2_rs1_commit_hit =
        wait2_valid && !wait2_rs1_ready &&
        ((commit_valid_i && commit_reg_we_i &&
          (wait2_rs1_dep_id == commit_id_i)) ||
         (commit2_valid_i && commit2_reg_we_i &&
          (wait2_rs1_dep_id == commit2_id_i)));
    wire wait2_rs2_commit_hit =
        wait2_valid && !wait2_rs2_ready &&
        ((commit_valid_i && commit_reg_we_i &&
          (wait2_rs2_dep_id == commit_id_i)) ||
         (commit2_valid_i && commit2_reg_we_i &&
          (wait2_rs2_dep_id == commit2_id_i)));
    wire wait3_rs1_commit_hit =
        wait3_valid && !wait3_rs1_ready &&
        ((commit_valid_i && commit_reg_we_i &&
          (wait3_rs1_dep_id == commit_id_i)) ||
         (commit2_valid_i && commit2_reg_we_i &&
          (wait3_rs1_dep_id == commit2_id_i)));
    wire wait3_rs2_commit_hit =
        wait3_valid && !wait3_rs2_ready &&
        ((commit_valid_i && commit_reg_we_i &&
          (wait3_rs2_dep_id == commit_id_i)) ||
         (commit2_valid_i && commit2_reg_we_i &&
          (wait3_rs2_dep_id == commit2_id_i)));
    wire wait4_rs1_commit_hit =
        wait4_valid && !wait4_rs1_ready &&
        ((commit_valid_i && commit_reg_we_i &&
          (wait4_rs1_dep_id == commit_id_i)) ||
         (commit2_valid_i && commit2_reg_we_i &&
          (wait4_rs1_dep_id == commit2_id_i)));
    wire wait4_rs2_commit_hit =
        wait4_valid && !wait4_rs2_ready &&
        ((commit_valid_i && commit_reg_we_i &&
          (wait4_rs2_dep_id == commit_id_i)) ||
         (commit2_valid_i && commit2_reg_we_i &&
          (wait4_rs2_dep_id == commit2_id_i)));
    wire [`REG_DATA_WIDTH-1:0] exu_alu_bypass_data_reg =
        exu_alu_bypass_data_i;
    wire [`REG_DATA_WIDTH-1:0] exu_alu1_bypass_data_reg =
        exu_alu1_bypass_data_i;
    wire [`REG_DATA_WIDTH-1:0] exu_lsu_bypass_data_reg =
        exu_lsu_bypass_data_i;
    wire [`REG_DATA_WIDTH-1:0] exu_mul_bypass_data_reg =
        exu_mul_bypass_data_i;
    wire wait_rs1_alu_wake_hit = wait_rs1_alu_issue_bypass_now;
    wire wait_rs2_alu_wake_hit = wait_rs2_alu_issue_bypass_now;
    wire wait2_rs1_alu_wake_hit = wait2_rs1_alu_issue_bypass_now;
    wire wait2_rs2_alu_wake_hit = wait2_rs2_alu_issue_bypass_now;
    wire wait3_rs1_alu_wake_hit = wait3_rs1_alu_issue_bypass_now;
    wire wait3_rs2_alu_wake_hit = wait3_rs2_alu_issue_bypass_now;
    wire wait4_rs1_alu_wake_hit = wait4_rs1_alu_issue_bypass_now;
    wire wait4_rs2_alu_wake_hit = wait4_rs2_alu_issue_bypass_now;
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_alu_wake_data =
        wait_rs1_alu1_bypass_now ? exu_alu1_bypass_data_reg :
                                   exu_alu_bypass_data_reg;
    wire [`REG_DATA_WIDTH-1:0] wait_rs2_alu_wake_data =
        wait_rs2_alu1_bypass_now ? exu_alu1_bypass_data_reg :
                                   exu_alu_bypass_data_reg;
    wire [`REG_DATA_WIDTH-1:0] wait2_rs1_alu_wake_data =
        wait2_rs1_alu1_bypass_now ? exu_alu1_bypass_data_reg :
                                    exu_alu_bypass_data_reg;
    wire [`REG_DATA_WIDTH-1:0] wait2_rs2_alu_wake_data =
        wait2_rs2_alu1_bypass_now ? exu_alu1_bypass_data_reg :
                                    exu_alu_bypass_data_reg;
    wire [`REG_DATA_WIDTH-1:0] wait3_rs1_alu_wake_data =
        wait3_rs1_alu1_bypass_now ? exu_alu1_bypass_data_reg :
                                    exu_alu_bypass_data_reg;
    wire [`REG_DATA_WIDTH-1:0] wait3_rs2_alu_wake_data =
        wait3_rs2_alu1_bypass_now ? exu_alu1_bypass_data_reg :
                                    exu_alu_bypass_data_reg;
    wire [`REG_DATA_WIDTH-1:0] wait4_rs1_alu_wake_data =
        wait4_rs1_alu1_bypass_now ? exu_alu1_bypass_data_reg :
                                    exu_alu_bypass_data_reg;
    wire [`REG_DATA_WIDTH-1:0] wait4_rs2_alu_wake_data =
        wait4_rs2_alu1_bypass_now ? exu_alu1_bypass_data_reg :
                                    exu_alu_bypass_data_reg;
    wire wait_rs1_mul_wake_hit = wait_rs1_mul_issue_bypass_now;
    wire wait_rs2_mul_wake_hit = wait_rs2_mul_issue_bypass_now;
    wire wait2_rs1_mul_wake_hit = wait2_rs1_mul_issue_bypass_now;
    wire wait2_rs2_mul_wake_hit = wait2_rs2_mul_issue_bypass_now;
    wire wait3_rs1_mul_wake_hit = wait3_rs1_mul_issue_bypass_now;
    wire wait3_rs2_mul_wake_hit = wait3_rs2_mul_issue_bypass_now;
    wire wait4_rs1_mul_wake_hit = wait4_rs1_mul_issue_bypass_now;
    wire wait4_rs2_mul_wake_hit = wait4_rs2_mul_issue_bypass_now;
    wire wait_rs1_lsu_wake_hit =
        wait_valid && !wait_rs1_ready && exu_lsu_bypass_valid_timing &&
        (wait_rs1_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait_rs2_lsu_wake_hit =
        wait_valid && !wait_rs2_ready && exu_lsu_bypass_valid_timing &&
        (wait_rs2_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait2_rs1_lsu_wake_hit =
        wait2_valid && !wait2_rs1_ready && exu_lsu_bypass_valid_timing &&
        (wait2_rs1_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait2_rs2_lsu_wake_hit =
        wait2_valid && !wait2_rs2_ready && exu_lsu_bypass_valid_timing &&
        (wait2_rs2_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait3_rs1_lsu_wake_hit =
        wait3_valid && !wait3_rs1_ready && exu_lsu_bypass_valid_timing &&
        (wait3_rs1_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait3_rs2_lsu_wake_hit =
        wait3_valid && !wait3_rs2_ready && exu_lsu_bypass_valid_timing &&
        (wait3_rs2_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait4_rs1_lsu_wake_hit =
        wait4_valid && !wait4_rs1_ready && exu_lsu_bypass_valid_timing &&
        (wait4_rs1_dep_id == exu_lsu_bypass_commit_id_i);
    wire wait4_rs2_lsu_wake_hit =
        wait4_valid && !wait4_rs2_ready && exu_lsu_bypass_valid_timing &&
        (wait4_rs2_dep_id == exu_lsu_bypass_commit_id_i);
    wire [`REG_DATA_WIDTH-1:0] wait2_rs1_rdata_after_wb =
        wait2_rs1_lsu_wake_hit ? exu_lsu_bypass_data_reg :
        wait2_rs1_mul_wake_hit ? exu_mul_bypass_data_reg :
        wait2_rs1_alu_wake_hit ? wait2_rs1_alu_wake_data :
        (commit2_valid_i && commit2_reg_we_i &&
         !wait2_rs1_ready && (wait2_rs1_dep_id == commit2_id_i)) ?
            commit2_reg_wdata_i :
        (commit_valid_i && commit_reg_we_i &&
         !wait2_rs1_ready && (wait2_rs1_dep_id == commit_id_i)) ?
            commit_reg_wdata_i :
        wait2_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait2_rs2_rdata_after_wb =
        wait2_rs2_lsu_wake_hit ? exu_lsu_bypass_data_reg :
        wait2_rs2_mul_wake_hit ? exu_mul_bypass_data_reg :
        wait2_rs2_alu_wake_hit ? wait2_rs2_alu_wake_data :
        (commit2_valid_i && commit2_reg_we_i &&
         !wait2_rs2_ready && (wait2_rs2_dep_id == commit2_id_i)) ?
            commit2_reg_wdata_i :
        (commit_valid_i && commit_reg_we_i &&
         !wait2_rs2_ready && (wait2_rs2_dep_id == commit_id_i)) ?
            commit_reg_wdata_i :
        wait2_rs2_rdata;
    wire wait2_rs1_ready_after_wb =
        wait2_rs1_ready || wait2_rs1_commit_hit ||
        wait2_rs1_alu_wake_hit || wait2_rs1_mul_wake_hit ||
        wait2_rs1_lsu_wake_hit;
    wire wait2_rs2_ready_after_wb =
        wait2_rs2_ready || wait2_rs2_commit_hit ||
        wait2_rs2_alu_wake_hit || wait2_rs2_mul_wake_hit ||
        wait2_rs2_lsu_wake_hit;
    wire [`REG_DATA_WIDTH-1:0] wait3_rs1_rdata_after_wb =
        wait3_rs1_lsu_wake_hit ? exu_lsu_bypass_data_reg :
        wait3_rs1_mul_wake_hit ? exu_mul_bypass_data_reg :
        wait3_rs1_alu_wake_hit ? wait3_rs1_alu_wake_data :
        (commit2_valid_i && commit2_reg_we_i &&
         !wait3_rs1_ready && (wait3_rs1_dep_id == commit2_id_i)) ?
            commit2_reg_wdata_i :
        (commit_valid_i && commit_reg_we_i &&
         !wait3_rs1_ready && (wait3_rs1_dep_id == commit_id_i)) ?
            commit_reg_wdata_i :
        wait3_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait3_rs2_rdata_after_wb =
        wait3_rs2_lsu_wake_hit ? exu_lsu_bypass_data_reg :
        wait3_rs2_mul_wake_hit ? exu_mul_bypass_data_reg :
        wait3_rs2_alu_wake_hit ? wait3_rs2_alu_wake_data :
        (commit2_valid_i && commit2_reg_we_i &&
         !wait3_rs2_ready && (wait3_rs2_dep_id == commit2_id_i)) ?
            commit2_reg_wdata_i :
        (commit_valid_i && commit_reg_we_i &&
         !wait3_rs2_ready && (wait3_rs2_dep_id == commit_id_i)) ?
            commit_reg_wdata_i :
        wait3_rs2_rdata;
    wire wait3_rs1_ready_after_wb =
        wait3_rs1_ready || wait3_rs1_commit_hit ||
        wait3_rs1_alu_wake_hit || wait3_rs1_mul_wake_hit ||
        wait3_rs1_lsu_wake_hit;
    wire wait3_rs2_ready_after_wb =
        wait3_rs2_ready || wait3_rs2_commit_hit ||
        wait3_rs2_alu_wake_hit || wait3_rs2_mul_wake_hit ||
        wait3_rs2_lsu_wake_hit;
    wire [`REG_DATA_WIDTH-1:0] wait4_rs1_rdata_after_wb =
        wait4_rs1_lsu_wake_hit ? exu_lsu_bypass_data_reg :
        wait4_rs1_mul_wake_hit ? exu_mul_bypass_data_reg :
        wait4_rs1_alu_wake_hit ? wait4_rs1_alu_wake_data :
        (commit2_valid_i && commit2_reg_we_i &&
         !wait4_rs1_ready && (wait4_rs1_dep_id == commit2_id_i)) ?
            commit2_reg_wdata_i :
        (commit_valid_i && commit_reg_we_i &&
         !wait4_rs1_ready && (wait4_rs1_dep_id == commit_id_i)) ?
            commit_reg_wdata_i :
        wait4_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait4_rs2_rdata_after_wb =
        wait4_rs2_lsu_wake_hit ? exu_lsu_bypass_data_reg :
        wait4_rs2_mul_wake_hit ? exu_mul_bypass_data_reg :
        wait4_rs2_alu_wake_hit ? wait4_rs2_alu_wake_data :
        (commit2_valid_i && commit2_reg_we_i &&
         !wait4_rs2_ready && (wait4_rs2_dep_id == commit2_id_i)) ?
            commit2_reg_wdata_i :
        (commit_valid_i && commit_reg_we_i &&
         !wait4_rs2_ready && (wait4_rs2_dep_id == commit_id_i)) ?
            commit_reg_wdata_i :
        wait4_rs2_rdata;
    wire wait4_rs1_ready_after_wb =
        wait4_rs1_ready || wait4_rs1_commit_hit ||
        wait4_rs1_alu_wake_hit || wait4_rs1_mul_wake_hit ||
        wait4_rs1_lsu_wake_hit;
    wire wait4_rs2_ready_after_wb =
        wait4_rs2_ready || wait4_rs2_commit_hit ||
        wait4_rs2_alu_wake_hit || wait4_rs2_mul_wake_hit ||
        wait4_rs2_lsu_wake_hit;

    wire issue_inst_valid = issue_accept;
    wire [`DECINFO_WIDTH-1:0] issue_dec_info_bus =
        issue_from_wait ? wait_dec_info_bus :
        issue_from_wait2 ? wait2_dec_info_bus :
        issue_from_wait3 ? wait3_dec_info_bus :
        issue_from_wait4 ? wait4_dec_info_bus :
        dec_info_bus_i;
    wire [`REG_DATA_WIDTH-1:0] issue_dec_imm =
        issue_from_wait ? wait_dec_imm :
        issue_from_wait2 ? wait2_dec_imm :
        issue_from_wait3 ? wait3_dec_imm :
        issue_from_wait4 ? wait4_dec_imm :
        dec_imm_i;
    wire [`INST_ADDR_WIDTH-1:0] issue_dec_pc =
        issue_from_wait ? wait_dec_pc :
        issue_from_wait2 ? wait2_dec_pc :
        issue_from_wait3 ? wait3_dec_pc :
        issue_from_wait4 ? wait4_dec_pc :
        dec_pc_i;
    wire [`INST_DATA_WIDTH-1:0] issue_inst =
        issue_from_wait ? wait_inst :
        issue_from_wait2 ? wait2_inst :
        issue_from_wait3 ? wait3_inst :
        issue_from_wait4 ? wait4_inst :
        inst_i;
`ifdef ALKAID_ENABLE_C
    wire issue_inst_len_2 =
        issue_from_wait ? wait_inst_len_2 :
        issue_from_wait2 ? wait2_inst_len_2 :
        issue_from_wait3 ? wait3_inst_len_2 :
        issue_from_wait4 ? wait4_inst_len_2 :
        inst_len_2_i;
`else
    wire issue_inst_len_2 = 1'b0;
`endif
    wire [`DECINFO_WIDTH-1:0] issue_data_dec_info_bus = issue_dec_info_bus;
    wire [`DECINFO_GRP_WIDTH-1:0] issue_data_grp =
        issue_data_dec_info_bus[`DECINFO_GRP_BUS];
    wire issue_is_mem_fast = (issue_data_grp == `DECINFO_GRP_MEM);
    wire issue_data_exu_local_op_pre =
        (issue_data_grp == `DECINFO_GRP_ALU) ||
        (issue_data_grp == `DECINFO_GRP_BJP);
    wire [`REG_DATA_WIDTH-1:0] issue_rs1_rdata =
        issue_from_wait ? (issue_data_exu_local_op_pre ? wait_rs1_rdata_exu_fast :
                           wait_rs1_rdata_fast) :
        issue_from_wait2 ? (issue_data_exu_local_op_pre ? wait2_rs1_rdata_exu_fast :
                            wait2_rs1_rdata_fast) :
        issue_from_wait3 ? (issue_data_exu_local_op_pre ? wait3_rs1_rdata_exu_fast :
                            wait3_rs1_rdata_fast) :
        issue_from_wait4 ? (issue_data_exu_local_op_pre ? wait4_rs1_rdata_exu_fast :
                            wait4_rs1_rdata_fast) :
        current_rs1_capture_data;
    wire [`BUS_ADDR_WIDTH-1:0] issue_mem_rs1_rdata =
        !issue_is_mem_fast ? {`BUS_ADDR_WIDTH{1'b0}} :
        issue_from_wait ? wait_rs1_rdata_mem_fast :
        issue_from_wait2 ? wait2_rs1_rdata_mem_fast :
        issue_from_wait3 ? wait3_rs1_rdata_mem_fast :
        issue_from_wait4 ? wait4_rs1_rdata_mem_fast :
        current_rs1_mem_addr_data;
    wire [`REG_DATA_WIDTH-1:0] issue_rs2_rdata =
        issue_from_wait ? (issue_data_exu_local_op_pre ? wait_rs2_rdata_exu_fast :
                           wait_rs2_rdata_fast) :
        issue_from_wait2 ? (issue_data_exu_local_op_pre ? wait2_rs2_rdata_exu_fast :
                            wait2_rs2_rdata_fast) :
        issue_from_wait3 ? (issue_data_exu_local_op_pre ? wait3_rs2_rdata_exu_fast :
                            wait3_rs2_rdata_fast) :
        issue_from_wait4 ? (issue_data_exu_local_op_pre ? wait4_rs2_rdata_exu_fast :
                            wait4_rs2_rdata_fast) :
        current_rs2_capture_data;
    wire issue_data_op_alu = (issue_data_grp == `DECINFO_GRP_ALU);
    wire issue_data_op_bjp = (issue_data_grp == `DECINFO_GRP_BJP);
    wire [`DECINFO_WIDTH-1:0] issue_data_alu_info =
        {`DECINFO_WIDTH{issue_data_op_alu}} & issue_data_dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] issue_data_bjp_info =
        {`DECINFO_WIDTH{issue_data_op_bjp}} & issue_data_dec_info_bus;
    wire issue_data_bjp_wb_req = issue_data_bjp_info[`DECINFO_BJP_JUMP];
    wire issue_data_bjp_cond_req = issue_data_op_bjp && !issue_data_bjp_wb_req;
    wire [`REG_DATA_WIDTH-1:0] issue_link_offset =
        issue_inst_len_2 ? `REG_DATA_WIDTH'd2 : `REG_DATA_WIDTH'd4;
    wire [`BYPASS_SRC_WIDTH-1:0] issue_bypass_src_op1 =
        issue_from_wait ? wait_bypass_src_op1 :
        issue_from_wait2 ? wait2_bypass_src_op1 :
        issue_from_wait3 ? wait3_bypass_src_op1 :
        issue_from_wait4 ? wait4_bypass_src_op1 :
        hdu_bypass_src_op1;
    wire [`BYPASS_SRC_WIDTH-1:0] issue_bypass_src_op2 =
        issue_from_wait ? wait_bypass_src_op2 :
        issue_from_wait2 ? wait2_bypass_src_op2 :
        issue_from_wait3 ? wait3_bypass_src_op2 :
        issue_from_wait4 ? wait4_bypass_src_op2 :
        hdu_bypass_src_op2;
    wire issue_bypass_bank_op1 =
        issue_from_wait ? wait_bypass_bank_op1 :
        issue_from_wait2 ? wait2_bypass_bank_op1 :
        issue_from_wait3 ? wait3_bypass_bank_op1 :
        issue_from_wait4 ? wait4_bypass_bank_op1 :
        hdu_bypass_bank_op1;
    wire issue_bypass_bank_op2 =
        issue_from_wait ? wait_bypass_bank_op2 :
        issue_from_wait2 ? wait2_bypass_bank_op2 :
        issue_from_wait3 ? wait3_bypass_bank_op2 :
        issue_from_wait4 ? wait4_bypass_bank_op2 :
        hdu_bypass_bank_op2;
    wire issue_alu_result_bank = hdu_alu_result_bank;
    wire [`REG_DATA_WIDTH-1:0] issue_pipe_rs1_rdata = issue_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] issue_pipe_rs2_rdata = issue_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] issue_alu_op1_fast =
        (issue_data_alu_info[`DECINFO_ALU_OP1PC] || issue_data_bjp_wb_req) ? issue_dec_pc :
        issue_data_alu_info[`DECINFO_ALU_LUI] ? `ZeroWord :
        issue_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] issue_alu_op2_fast =
        issue_data_bjp_wb_req ? issue_link_offset :
        issue_data_bjp_cond_req ? issue_rs2_rdata :
        issue_data_op_alu ? (issue_data_alu_info[`DECINFO_ALU_OP2IMM] ? issue_dec_imm : issue_rs2_rdata) :
        `ZeroWord;
    wire [`REG_ADDR_WIDTH-1:0] issue_reg_waddr =
        issue_from_wait ? wait_reg_waddr :
        issue_from_wait2 ? wait2_reg_waddr :
        issue_from_wait3 ? wait3_reg_waddr :
        issue_from_wait4 ? wait4_reg_waddr :
        reg_waddr_i;
    wire issue_reg_we_raw =
        issue_from_wait ? wait_reg_we :
        issue_from_wait2 ? wait2_reg_we :
        issue_from_wait3 ? wait3_reg_we :
        issue_from_wait4 ? wait4_reg_we :
        reg_we_i;
    wire issue_reg_we =
        issue_accept && issue_reg_we_raw;
    wire [`COMMIT_ID_WIDTH-1:0] issue_commit_id =
        issue_from_wait ? wait_commit_id :
        issue_from_wait2 ? wait2_commit_id :
        issue_from_wait3 ? wait3_commit_id :
        issue_from_wait4 ? wait4_commit_id :
        hdu_long_inst_id;
    wire issue_csr_we =
        issue_accept && issue_from_current && csr_we_i;
	    wire lane1_pair_wait_safe =
	        !wait_valid ||
	        (!wait_blocks_current_order && !wait2_blocks_current_order &&
	         !wait3_blocks_current_order && !wait4_blocks_current_order &&
	         !lane1_is_pair_store);
	    wire lane1_pair_pre =
	        issue_accept && issue_from_current &&
	        lane1_pair_wait_safe &&
	        lane1_primary_pair_supported &&
	        lane1_inst_valid && lane1_pair_supported && !lane1_illegal_inst_i &&
        lane1_sequential_pc &&
        lane1_pair_legacy_commit_ok &&
	        !lane1_waw_lane0;
    wire current_side_no_scoreboard_raw =
        !hdu_rs1_dep_valid && !hdu_rs2_dep_valid;
    wire current_side_scoreboard_ready = !current_raw_blocked;
    wire current_side_issue_from_wait = issue_from_any_wait;
    wire current_side_primary_is_alu_inst =
        issue_from_wait ? wait_is_alu_inst :
        issue_from_wait2 ? wait2_is_alu_inst :
        issue_from_wait3 ? wait3_is_alu_inst :
        wait4_is_alu_inst;
    wire current_side_primary_is_pair_load =
        issue_from_wait ? wait_is_pair_load :
        issue_from_wait2 ? wait2_is_pair_load :
        issue_from_wait3 ? wait3_is_pair_load :
        wait4_is_pair_load;
    wire current_side_primary_is_pair_store =
        issue_from_wait ? wait_is_pair_store :
        issue_from_wait2 ? wait2_is_pair_store :
        issue_from_wait3 ? wait3_is_pair_store :
        wait4_is_pair_store;
    wire current_side_primary_is_mul_inst =
        issue_from_wait ? wait_is_mul_inst :
        issue_from_wait2 ? wait2_is_mul_inst :
        issue_from_wait3 ? wait3_is_mul_inst :
        wait4_is_mul_inst;
    wire current_side_primary_is_bjp_cond =
        issue_from_wait ? wait_bjp_cond_compare :
        issue_from_wait2 ? wait2_bjp_cond_compare :
        issue_from_wait3 ? wait3_bjp_cond_compare :
        wait4_bjp_cond_compare;
    wire current_side_wait_alu_pair_supported =
        current_side_primary_is_alu_inst &&
        (current_is_alu_inst || current_is_pair_load || current_is_pair_store ||
         current_is_mul_inst || current_bjp_cond_compare);
    wire current_side_current_alu_pair_supported =
        current_is_alu_inst &&
        (current_side_primary_is_pair_load ||
         current_side_primary_is_pair_store ||
         current_side_primary_is_mul_inst);
    wire current_side_branch_alu_pair_supported =
        current_side_primary_is_bjp_cond && current_is_alu_inst;
    wire current_side_primary_pair_supported =
        current_side_wait_alu_pair_supported ||
        current_side_current_alu_pair_supported ||
        current_side_branch_alu_pair_supported;
    wire current_side_alu_store_pair_can_issue =
        wait_valid && wait_ready && wait_is_alu_inst &&
        !wait2_valid && !wait3_valid && !wait4_valid &&
	        current_is_pair_store && !current_raw_blocked &&
        !current_waw_blocked && !current_struct_blocked &&
        !current_dep_any_wait_queue && !current_waw_any_wait_queue &&
        !hdu_non_alu_busy && !control_barrier_busy_q;
    wire current_side_store_alu_pair_can_issue =
	        wait_valid && wait_ready && wait_is_pair_store &&
        !wait2_valid && !wait3_valid && !wait4_valid &&
        current_is_alu_inst && !current_raw_blocked &&
        !current_waw_blocked && !current_struct_blocked &&
        !current_dep_any_wait_queue && !current_waw_any_wait_queue &&
        !hdu_non_alu_busy && !control_barrier_busy_q;
	    wire current_side_bjp_pair_can_issue =
	        wait_valid && wait_ready && wait_is_alu_inst &&
	        !wait2_valid && !wait3_valid && !wait4_valid &&
	        current_bjp_cond_compare && !current_blocked &&
	        !current_dep_any_wait_queue && !current_waw_any_wait_queue;
    wire current_side_branch_alu_pair_can_issue =
        current_side_issue_from_wait &&
        current_side_primary_is_bjp_cond &&
        current_is_alu_inst &&
        !current_raw_blocked && !current_waw_blocked &&
        !current_struct_blocked &&
        !current_dep_any_wait_queue && !current_waw_any_wait_queue &&
        !control_barrier_busy_q;
	    wire current_side_can_issue =
	        current_can_issue ||
	        current_side_alu_store_pair_can_issue ||
	        current_side_store_alu_pair_can_issue ||
	        current_side_bjp_pair_can_issue ||
        current_side_branch_alu_pair_can_issue;
	    wire current_side_pair_pre = 1'b0;
	    wire sidecar_accept_pre = lane1_pair_pre || current_side_pair_pre;
	    wire sidecar_from_current = current_side_pair_pre;
    assign lane1_accept_o = dp_uop1_enq_fire || lane1_wait_capture_accept;

    wire issue_pred_branch_for_barrier =
        issue_from_wait ? wait_is_pred_branch :
        issue_from_wait2 ? wait2_is_pred_branch :
        issue_from_wait3 ? wait3_is_pred_branch :
        issue_from_wait4 ? wait4_is_pred_branch :
        is_pred_branch_i;
	    wire sidecar_pred_branch_for_barrier =
	        (lane1_pair_pre && lane1_bjp_cond_compare &&
	         lane1_is_pred_branch_i) ||
	        (current_side_pair_pre && current_bjp_cond_compare &&
	         is_pred_branch_i);
	    wire issue_sidecar_unpred_branch =
	        ((lane1_pair_pre && lane1_bjp_cond_compare) ||
	         (current_side_pair_pre && current_bjp_cond_compare)) &&
	        !sidecar_pred_branch_for_barrier;
	    wire issue_control_barrier =
	        issue_accept &&
	        (((issue_data_grp == `DECINFO_GRP_BJP) &&
	          !issue_pred_branch_for_barrier) ||
	         (issue_data_grp == `DECINFO_GRP_SYS) ||
	         (issue_data_grp == `DECINFO_GRP_CSR) ||
	         issue_sidecar_unpred_branch);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            control_barrier_busy_q <= 1'b0;
        end else if (stall_flag_i[`CU_FLUSH] || int_assert_i) begin
            control_barrier_busy_q <= 1'b0;
        end else if (!stall_flag_i[`CU_STALL_DISPATCH]) begin
            control_barrier_busy_q <= issue_control_barrier &&
                                      (dp_uop0_enq_fire || dp_uop1_enq_fire);
        end
    end

	    wire [`DECINFO_WIDTH-1:0] lane1_alu_info =
	        {`DECINFO_WIDTH{lane1_is_alu_inst}} & lane1_dec_info_bus_i;
	    wire [`DECINFO_WIDTH-1:0] current_side_alu_info =
	        {`DECINFO_WIDTH{current_is_alu_inst}} & dec_info_bus_i;
	    wire [`DECINFO_WIDTH-1:0] sidecar_alu_info =
	        sidecar_from_current ? current_side_alu_info : lane1_alu_info;
	    wire [`REG_DATA_WIDTH-1:0] sidecar_dec_imm =
	        sidecar_from_current ? dec_imm_i : lane1_dec_imm_i;
	    wire [`INST_ADDR_WIDTH-1:0] sidecar_dec_pc =
	        sidecar_from_current ? dec_pc_i : lane1_dec_pc_i;
	    wire [`REG_DATA_WIDTH-1:0] sidecar_rs1_rdata =
	        sidecar_from_current ? rs1_rdata_i : lane1_rs1_rdata_i;
	    wire [`REG_DATA_WIDTH-1:0] sidecar_rs2_rdata =
	        sidecar_from_current ? rs2_rdata_i : lane1_rs2_rdata_i;
	    wire sidecar_is_alu_inst =
	        sidecar_from_current ? current_is_alu_inst : lane1_is_alu_inst;
	    wire sidecar_is_mul_inst =
	        sidecar_from_current ? current_is_mul_inst : lane1_is_mul_inst;
		    wire sidecar_is_plain_mem_inst =
		        sidecar_from_current ? current_is_plain_mem_inst : lane1_is_plain_mem_inst;
	    wire sidecar_is_bjp_cond =
	        sidecar_from_current ? current_bjp_cond_compare :
	                               lane1_bjp_cond_compare;
		    wire sidecar_reg_we_raw =
		        sidecar_from_current ? reg_we_i : lane1_reg_we_i;
	    wire [`REG_ADDR_WIDTH-1:0] sidecar_reg_waddr =
	        sidecar_from_current ? reg_waddr_i : lane1_reg_waddr_i;
	    wire [`EX_INFO_BUS_WIDTH-1:0] sidecar_ex_info_bus =
	        sidecar_from_current ? ex_info_bus_i : lane1_ex_info_bus_i;
	    wire [`ALU_OP_WIDTH-1:0] sidecar_alu_op_info_pre =
	        sidecar_from_current ? current_side_logic_alu_op_info :
	                               lane1_logic_alu_op_info;
	    wire [`REG_DATA_WIDTH-1:0] sidecar_alu_op1_pre =
	        sidecar_alu_info[`DECINFO_ALU_OP1PC] ? sidecar_dec_pc :
	        sidecar_alu_info[`DECINFO_ALU_LUI] ? `ZeroWord :
	        sidecar_rs1_rdata;
	    wire [`REG_DATA_WIDTH-1:0] sidecar_alu_op2_pre =
	        sidecar_alu_info[`DECINFO_ALU_OP2IMM] ? sidecar_dec_imm :
	        sidecar_rs2_rdata;
    wire [`BYPASS_SRC_WIDTH-1:0] sidecar_bypass_src_op1_pre =
        sidecar_from_current ? hdu_bypass_src_op1 :
        hdu_lane1_bypass_src_op1;
    wire [`BYPASS_SRC_WIDTH-1:0] sidecar_bypass_src_op2_pre =
        sidecar_from_current ? hdu_bypass_src_op2 :
        hdu_lane1_bypass_src_op2;
    wire sidecar_bypass_bank_op1_pre =
        sidecar_from_current ? hdu_bypass_bank_op1 :
        hdu_lane1_bypass_bank_op1;
    wire sidecar_bypass_bank_op2_pre =
        sidecar_from_current ? hdu_bypass_bank_op2 :
        hdu_lane1_bypass_bank_op2;
	    wire [6:0] sidecar_bjp_ctrl_pre =
	        sidecar_from_current ?
	            {current_side_logic_bjp_op_jal,
	             current_side_logic_bjp_op_beq,
	             current_side_logic_bjp_op_bne,
	             current_side_logic_bjp_op_blt,
	             current_side_logic_bjp_op_bltu,
	             current_side_logic_bjp_op_bge,
	             current_side_logic_bjp_op_bgeu} :
	            {lane1_logic_bjp_op_jal,
	             lane1_logic_bjp_op_beq,
	             lane1_logic_bjp_op_bne,
	             lane1_logic_bjp_op_blt,
	             lane1_logic_bjp_op_bltu,
	             lane1_logic_bjp_op_bge,
	             lane1_logic_bjp_op_bgeu};
	    wire [`INST_ADDR_WIDTH-1:0] sidecar_bjp_adder_result_pre =
	        sidecar_from_current ? current_side_logic_bjp_adder_result :
	                               lane1_logic_bjp_adder_result;
	    wire sidecar_is_pred_branch_pre =
	        sidecar_from_current ? is_pred_branch_i : lane1_is_pred_branch_i;
	    wire sidecar_is_pred_jalr_pre =
	        sidecar_from_current ? is_pred_jalr_i : lane1_is_pred_jalr_i;
	    wire [`INST_ADDR_WIDTH-1:0] sidecar_pred_target_pre =
	        sidecar_from_current ? pred_target_i : lane1_pred_target_i;
	    wire sidecar_inst_len_2_pre =
	        sidecar_from_current ? inst_len_2_i : lane1_inst_len_2_i;

	    reg lane1_req_alu_q;
	    reg lane1_req_bjp_q;
	    reg lane1_req_mul_q;
	    reg lane1_req_mem_q;
    reg [OOO_DP_ROB_IDX_WIDTH-1:0] pipe_rob_id_q;
    reg [OOO_DP_ROB_IDX_WIDTH-1:0] lane1_rob_id_q;
    reg lane1_reg_we_q;
    reg lane1_alu_result_bank_q;
    reg [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op1_q;
    reg [`BYPASS_SRC_WIDTH-1:0] lane1_bypass_src_op2_q;
    reg lane1_bypass_bank_op1_q;
    reg lane1_bypass_bank_op2_q;
    reg branch_sidecar_flush_valid_q;
    reg [`COMMIT_ID_WIDTH-1:0] branch_sidecar_flush_id_q;
    reg [`REG_ADDR_WIDTH-1:0] lane1_reg_waddr_q;
    reg [`COMMIT_ID_WIDTH-1:0] lane1_commit_id_q;
    reg [`REG_DATA_WIDTH-1:0] lane1_alu_op1_q;
    reg [`REG_DATA_WIDTH-1:0] lane1_alu_op2_q;
	    reg [`ALU_OP_WIDTH-1:0] lane1_alu_op_info_q;
		    reg [7:0] lane1_bjp_ctrl_q;
	    reg [`INST_ADDR_WIDTH-1:0] lane1_bjp_adder_result_q;
	    reg lane1_is_pred_branch_q;
		    reg lane1_is_pred_jalr_q;
		    reg [`INST_ADDR_WIDTH-1:0] lane1_pred_target_q;
		    reg [`ALKAID_BPU_GHR_BITS-1:0] lane1_pred_history_q;
		    reg [`ALKAID_BPU_CTR_BITS-1:0] lane1_pred_counter_q;
		    reg [`INST_ADDR_WIDTH-1:0] lane1_bjp_pc_q;
	    reg [`REG_DATA_WIDTH-1:0] lane1_bjp_imm_q;
	    reg lane1_bjp_inst_len_2_q;
    reg [`REG_DATA_WIDTH-1:0] lane1_mul_op1_q;
    reg [`REG_DATA_WIDTH-1:0] lane1_mul_op2_q;
    reg [3:0] lane1_mul_ctrl_q;
    reg [`BUS_ADDR_WIDTH-1:0] lane1_mem_addr_q;
    reg [`REG_DATA_WIDTH-1:0] lane1_mem_wdata_q;
    reg [(`BUS_DATA_WIDTH/8)-1:0] lane1_mem_wmask_q;
    reg [12:0] lane1_mem_ctrl_q;
    reg lane1_mem_misaligned_load_q;
    reg lane1_mem_misaligned_store_q;
    wire lane1_pipe_hold = dispatch_pipe_stall_flag[`CU_STALL_DISPATCH];
    wire lane1_pipe_flush = dispatch_pipe_stall_flag[`CU_FLUSH];
    wire issue_is_pred_branch =
        issue_from_wait ? wait_is_pred_branch :
        issue_from_wait2 ? wait2_is_pred_branch :
        issue_from_wait3 ? wait3_is_pred_branch :
        issue_from_wait4 ? wait4_is_pred_branch :
        is_pred_branch_i;
    wire issue_is_pred_jalr =
        issue_from_wait ? wait_is_pred_jalr :
        issue_from_wait2 ? wait2_is_pred_jalr :
        issue_from_wait3 ? wait3_is_pred_jalr :
        issue_from_wait4 ? wait4_is_pred_jalr :
        is_pred_jalr_i;
    wire [`INST_ADDR_WIDTH-1:0] issue_pred_target =
        issue_from_wait ? wait_pred_target :
        issue_from_wait2 ? wait2_pred_target :
        issue_from_wait3 ? wait3_pred_target :
        issue_from_wait4 ? wait4_pred_target :
        pred_target_i;
    wire [`ALKAID_BPU_GHR_BITS-1:0] issue_pred_history =
        issue_from_wait ? wait_pred_history :
        issue_from_wait2 ? wait2_pred_history :
        issue_from_wait3 ? wait3_pred_history :
        issue_from_wait4 ? wait4_pred_history :
        pred_history_i;
    wire [`ALKAID_BPU_CTR_BITS-1:0] issue_pred_counter =
        issue_from_wait ? wait_pred_counter :
        issue_from_wait2 ? wait2_pred_counter :
        issue_from_wait3 ? wait3_pred_counter :
        issue_from_wait4 ? wait4_pred_counter :
        pred_counter_i;
    wire issue_illegal_inst =
        issue_accept && issue_from_current && illegal_inst_i;

    wire dp_issue0_is_store_exec =
        dp_issue0_valid && (dp_issue0_kind == 3'd3);
    wire dp_issue1_is_store_exec =
        dp_issue1_valid && (dp_issue1_kind == 3'd3);
    wire exec_issue_from_store_drain = dp_store_drain_fire;
    wire exec_issue_from_dp_issue0 =
        dp_issue0_ready && dp_issue0_valid && !dp_issue0_is_store_exec;

    wire exec_issue_inst_valid =
        exec_issue_from_store_drain || exec_issue_from_dp_issue0;
    wire [`DECINFO_WIDTH-1:0] exec_issue_dec_info_bus =
        exec_issue_from_store_drain ? dp_store_drain_dec_info_bus :
        dp_issue0_dec_info_bus;
    wire [`REG_DATA_WIDTH-1:0] exec_issue_dec_imm =
        exec_issue_from_store_drain ? dp_store_drain_dec_imm :
        dp_issue0_dec_imm;
    wire [`INST_ADDR_WIDTH-1:0] exec_issue_dec_pc =
        exec_issue_from_store_drain ? dp_store_drain_pc :
        dp_issue0_pc;
    wire [`INST_DATA_WIDTH-1:0] exec_issue_inst =
        exec_issue_from_store_drain ? dp_store_drain_inst :
        dp_issue0_inst;
    wire exec_issue_inst_len_2 =
        exec_issue_from_store_drain ? dp_store_drain_inst_len_2 :
        dp_issue0_inst_len_2;
    wire [`REG_DATA_WIDTH-1:0] exec_issue_rs1_rdata =
        exec_issue_from_store_drain ? dp_store_drain_src1_data :
        dp_issue0_src1_data;
    wire [`REG_DATA_WIDTH-1:0] exec_issue_rs2_rdata =
        exec_issue_from_store_drain ? dp_store_drain_src2_data :
        dp_issue0_src2_data;
    wire [`BUS_ADDR_WIDTH-1:0] exec_issue_mem_rs1_rdata =
        exec_issue_rs1_rdata[`BUS_ADDR_WIDTH-1:0];
    wire [`REG_ADDR_WIDTH-1:0] exec_issue_reg_waddr =
        exec_issue_from_store_drain ? {`REG_ADDR_WIDTH{1'b0}} :
        dp_issue0_rd_arch;
    wire exec_issue_reg_we =
        exec_issue_from_dp_issue0 && dp_issue0_dst_we;
    wire [`COMMIT_ID_WIDTH-1:0] exec_issue_commit_id =
        exec_issue_from_store_drain ? dp_store_drain_legacy_commit_id :
        dp_issue0_legacy_commit_id;
    wire [`DECINFO_GRP_WIDTH-1:0] exec_issue_data_grp =
        exec_issue_dec_info_bus[`DECINFO_GRP_BUS];
    wire exec_issue_op_alu = (exec_issue_data_grp == `DECINFO_GRP_ALU);
    wire exec_issue_op_bjp = (exec_issue_data_grp == `DECINFO_GRP_BJP);
    wire exec_issue_load_forward =
        exec_issue_from_dp_issue0 && dp_issue0_load_forward;
    wire [`DECINFO_WIDTH-1:0] exec_issue_alu_info =
        {`DECINFO_WIDTH{exec_issue_op_alu}} & exec_issue_dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] exec_issue_bjp_info =
        {`DECINFO_WIDTH{exec_issue_op_bjp}} & exec_issue_dec_info_bus;
    wire exec_issue_bjp_wb_req = exec_issue_bjp_info[`DECINFO_BJP_JUMP];
    wire exec_issue_bjp_cond_req =
        exec_issue_op_bjp && !exec_issue_bjp_wb_req;
    wire [`REG_DATA_WIDTH-1:0] exec_issue_link_offset =
        exec_issue_inst_len_2 ? `REG_DATA_WIDTH'd2 : `REG_DATA_WIDTH'd4;
    wire [`REG_DATA_WIDTH-1:0] exec_issue_alu_op1_fast =
        (exec_issue_alu_info[`DECINFO_ALU_OP1PC] ||
         exec_issue_bjp_wb_req) ? exec_issue_dec_pc :
        exec_issue_alu_info[`DECINFO_ALU_LUI] ? `ZeroWord :
        exec_issue_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] exec_issue_alu_op2_fast =
        exec_issue_bjp_wb_req ? exec_issue_link_offset :
        exec_issue_bjp_cond_req ? exec_issue_rs2_rdata :
        exec_issue_op_alu ?
            (exec_issue_alu_info[`DECINFO_ALU_OP2IMM] ?
             exec_issue_dec_imm : exec_issue_rs2_rdata) :
        `ZeroWord;
    wire [`BYPASS_SRC_WIDTH-1:0] exec_issue_bypass_src_op1 =
        `BYPASS_SRC_NONE;
    wire [`BYPASS_SRC_WIDTH-1:0] exec_issue_bypass_src_op2 =
        `BYPASS_SRC_NONE;
    wire exec_issue_bypass_bank_op1 =
        1'b0;
    wire exec_issue_bypass_bank_op2 =
        1'b0;
    wire exec_issue_alu_result_bank =
        exec_issue_from_dp_issue0 && dp_issue0_pipe_ex1;
    logic [`ALU_OP_WIDTH-1:0] load_forward_alu_op_info;
    always_comb begin
        load_forward_alu_op_info = {`ALU_OP_WIDTH{1'b0}};
        load_forward_alu_op_info[`ALU_OP_ADD] = 1'b1;
    end
    wire exec_issue_csr_we =
        exec_issue_from_dp_issue0 &&
        (exec_issue_data_grp == `DECINFO_GRP_CSR);
    wire exec_issue_illegal_inst =
        exec_issue_from_dp_issue0 && dp_issue0_illegal;
    wire exec_issue_pred_branch =
        exec_issue_from_dp_issue0 && exec_issue_op_bjp &&
        dp_issue0_pred_branch;
    wire exec_issue_pred_jalr =
        exec_issue_from_dp_issue0 && exec_issue_op_bjp &&
        dp_issue0_pred_jalr;
    wire [`INST_ADDR_WIDTH-1:0] exec_issue_pred_target =
        (exec_issue_from_dp_issue0 && exec_issue_op_bjp) ?
        dp_issue0_pred_target :
        {`INST_ADDR_WIDTH{1'b0}};
    wire [`ALKAID_BPU_GHR_BITS-1:0] exec_issue_pred_history =
        (exec_issue_from_dp_issue0 && exec_issue_op_bjp) ?
        dp_issue0_pred_history :
        {`ALKAID_BPU_GHR_BITS{1'b0}};
    wire [`ALKAID_BPU_CTR_BITS-1:0] exec_issue_pred_counter =
        (exec_issue_from_dp_issue0 && exec_issue_op_bjp) ?
        dp_issue0_pred_counter :
        {`ALKAID_BPU_CTR_BITS{1'b0}};

    wire dp_lane1_logic_req_alu;
    wire [`ALU_OP_WIDTH-1:0] dp_lane1_logic_alu_op_info;
    wire dp_lane1_logic_req_bjp;
    wire dp_lane1_logic_bjp_op_jal;
    wire dp_lane1_logic_bjp_op_beq;
    wire dp_lane1_logic_bjp_op_bne;
    wire dp_lane1_logic_bjp_op_blt;
    wire dp_lane1_logic_bjp_op_bltu;
    wire dp_lane1_logic_bjp_op_bge;
    wire dp_lane1_logic_bjp_op_bgeu;
    wire dp_lane1_logic_bjp_op_jalr;
    wire [`INST_ADDR_WIDTH-1:0] dp_lane1_logic_bjp_adder_result;
    wire dp_lane1_logic_req_mul;
    wire dp_lane1_logic_mul_op_mul;
    wire dp_lane1_logic_mul_op_mulh;
    wire dp_lane1_logic_mul_op_mulhsu;
    wire dp_lane1_logic_mul_op_mulhu;
    wire dp_lane1_logic_req_div;
    wire dp_lane1_logic_div_op_div;
    wire dp_lane1_logic_div_op_divu;
    wire dp_lane1_logic_div_op_rem;
    wire dp_lane1_logic_div_op_remu;
    wire dp_lane1_logic_div_op_word;
    wire dp_lane1_logic_req_csr;
    wire dp_lane1_logic_csr_csrrw;
    wire dp_lane1_logic_csr_csrrs;
    wire dp_lane1_logic_csr_csrrc;
    wire dp_lane1_logic_req_mem;
    wire dp_lane1_logic_mem_op_lb;
    wire dp_lane1_logic_mem_op_lh;
    wire dp_lane1_logic_mem_op_lw;
    wire dp_lane1_logic_mem_op_lbu;
    wire dp_lane1_logic_mem_op_lhu;
    wire dp_lane1_logic_mem_op_lwu;
    wire dp_lane1_logic_mem_op_ld;
    wire dp_lane1_logic_mem_op_load;
    wire dp_lane1_logic_mem_op_store;
    wire dp_lane1_logic_mem_op_sb;
    wire dp_lane1_logic_mem_op_sh;
    wire dp_lane1_logic_mem_op_sw;
    wire dp_lane1_logic_mem_op_sd;
    wire dp_lane1_logic_mem_op_amo;
    wire [`AMO_OP_WIDTH-1:0] dp_lane1_logic_mem_amo_op;
    wire dp_lane1_logic_mem_op_amo_d;
    wire [`BUS_ADDR_WIDTH-1:0] dp_lane1_logic_mem_addr;
    wire [(`BUS_DATA_WIDTH/8)-1:0] dp_lane1_logic_mem_wmask;
    wire dp_lane1_logic_mem_misaligned_load;
    wire dp_lane1_logic_mem_misaligned_store;
    wire dp_lane1_logic_sys_op_nop;
    wire dp_lane1_logic_sys_op_mret;
    wire dp_lane1_logic_sys_op_ecall;
    wire dp_lane1_logic_sys_op_ebreak;
    wire dp_lane1_logic_sys_op_fence;
    wire dp_lane1_logic_sys_op_dret;

    wire [`DECINFO_GRP_WIDTH-1:0] dp_lane1_grp =
        dp_issue1_dec_info_bus[`DECINFO_GRP_BUS];
    wire dp_lane1_is_alu_inst = (dp_lane1_grp == `DECINFO_GRP_ALU);
    wire dp_lane1_is_mul_inst =
        (dp_lane1_grp == `DECINFO_GRP_MULDIV) &&
        dp_issue1_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire dp_lane1_is_mem_inst = (dp_lane1_grp == `DECINFO_GRP_MEM);
    wire dp_lane1_is_bjp_inst = (dp_lane1_grp == `DECINFO_GRP_BJP);
    wire dp_lane1_bjp_wb_req =
        dp_lane1_is_bjp_inst && dp_issue1_dec_info_bus[`DECINFO_BJP_JUMP];
    wire dp_lane1_bjp_cond_req =
        dp_lane1_is_bjp_inst && !dp_lane1_bjp_wb_req;
    wire [`DECINFO_WIDTH-1:0] dp_lane1_alu_info =
        {`DECINFO_WIDTH{dp_lane1_is_alu_inst}} & dp_issue1_dec_info_bus;
    wire [`REG_DATA_WIDTH-1:0] dp_lane1_link_offset =
        dp_issue1_inst_len_2 ? `REG_DATA_WIDTH'd2 : `REG_DATA_WIDTH'd4;
    wire [`REG_DATA_WIDTH-1:0] dp_lane1_alu_op1_pre =
        dp_issue1_load_forward ? dp_issue1_load_forward_data :
        (dp_lane1_alu_info[`DECINFO_ALU_OP1PC] ||
         dp_lane1_bjp_wb_req) ? dp_issue1_pc :
        dp_lane1_alu_info[`DECINFO_ALU_LUI] ? `ZeroWord :
        dp_issue1_src1_data;
    wire [`REG_DATA_WIDTH-1:0] dp_lane1_alu_op2_pre =
        dp_issue1_load_forward ? `ZeroWord :
        dp_lane1_bjp_wb_req ? dp_lane1_link_offset :
        dp_lane1_bjp_cond_req ? dp_issue1_src2_data :
        dp_lane1_is_alu_inst ?
            (dp_lane1_alu_info[`DECINFO_ALU_OP2IMM] ?
             dp_issue1_dec_imm : dp_issue1_src2_data) :
        `ZeroWord;
    wire dp_lane1_exec_valid =
        dp_issue1_ready && dp_issue1_valid && !dp_issue1_is_store_exec;
    wire dp_lane1_load_forward =
        dp_lane1_exec_valid && dp_issue1_load_forward;
    wire dp_lane1_reg_we_pre =
        dp_lane1_exec_valid && dp_issue1_dst_we;

    assign mem_commit_id_o = commit_id_o;
    assign mul_commit_id_o = commit_id_o;
    assign div_commit_id_o = commit_id_o;

    wire hdu_alloc0_from_lane1 =
        dp_uop1_enq_fire && lane1_needs_legacy_commit &&
        !(dp_uop0_enq_fire && current_needs_legacy_commit);
    wire hdu_current_alloc_valid =
        (dp_uop0_enq_fire && current_needs_legacy_commit) ||
        hdu_alloc0_from_lane1;
    wire hdu_wait_capture_alloc_valid = 1'b0;
    wire [`REG_ADDR_WIDTH-1:0] hdu_alloc_rd_addr =
        hdu_alloc0_from_lane1 ? lane1_reg_waddr_i : reg_waddr_i;
    wire hdu_alloc_rd_we =
        hdu_alloc0_from_lane1 ? lane1_reg_we_i : reg_we_i;
    wire [`EX_INFO_BUS_WIDTH-1:0] hdu_alloc_ex_info_bus =
        hdu_alloc0_from_lane1 ? lane1_ex_info_bus_i : ex_info_bus_i;
    wire hdu_alloc_is_alu_inst =
        hdu_alloc0_from_lane1 ? lane1_is_alu_inst : current_is_alu_inst;
    wire hdu_alloc_alu_bank_valid =
        hdu_current_alloc_valid && hdu_alloc_is_alu_inst;
    wire hdu_wait_alu_bank_wakeup = 1'b0;
    assign hdu_inst_we_en = hdu_current_alloc_valid ||
                            hdu_wait_capture_alloc_valid;
    wire hdu_sidecar_alloc_valid =
        dp_uop1_enq_fire && lane1_needs_legacy_commit &&
        (dp_uop0_enq_fire && current_needs_legacy_commit);
    wire hdu_lane1_wait_capture_alloc_valid = 1'b0;
    wire [`REG_ADDR_WIDTH-1:0] hdu_alloc2_rd_addr =
        lane1_reg_waddr_i;
    wire hdu_alloc2_rd_we =
        lane1_reg_we_i;
    wire [`EX_INFO_BUS_WIDTH-1:0] hdu_alloc2_ex_info_bus =
        lane1_ex_info_bus_i;
    wire hdu_alloc2_alu_bank_valid =
        hdu_sidecar_alloc_valid && lane1_is_alu_inst;
	    assign hdu_inst2_we_en = hdu_sidecar_alloc_valid ||
	                             hdu_lane1_wait_capture_alloc_valid;

    wire issue_wait_wb_allocated =
        issue_from_wait ? wait_wb_allocated :
        issue_from_wait2 ? wait2_wb_allocated :
        issue_from_wait3 ? wait3_wb_allocated :
        issue_from_wait4 ? wait4_wb_allocated :
        1'b0;
    wire wb_alloc0_from_lane1 = hdu_alloc0_from_lane1;
    wire wb_issue_alloc_valid =
        hdu_current_alloc_valid && !int_assert_i;
    wire wb_sidecar_alloc_valid =
        hdu_sidecar_alloc_valid && !int_assert_i;
    wire branch_alu_sidecar_alloc_valid =
        ((current_side_pair_pre &&
         current_side_primary_is_bjp_cond &&
         current_is_alu_inst) ||
         (lane1_pair_pre &&
          lane1_branch_alu_pair_supported)) &&
        sidecar_reg_we_raw && (sidecar_reg_waddr != `ZeroReg);
    wire wb_wait_capture_alloc_valid = 1'b0;
    wire wb_extra_alloc_valid =
        wb_sidecar_alloc_valid || wb_wait_capture_alloc_valid;
    wire [`REG_ADDR_WIDTH-1:0] wb_extra_alloc_waddr =
        wb_sidecar_alloc_valid ? lane1_reg_waddr_i : wait_capture_reg_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] wb_extra_alloc_commit_id =
        wb_sidecar_alloc_valid ? hdu_long_inst_id2 : wait_capture_commit_id;

    assign wb_alloc_valid_o = wb_issue_alloc_valid || wb_extra_alloc_valid;
    assign wb_alloc_waddr_o =
        wb_issue_alloc_valid ?
            (wb_alloc0_from_lane1 ? lane1_reg_waddr_i : reg_waddr_i) :
        wb_extra_alloc_valid ? wb_extra_alloc_waddr :
        {`REG_ADDR_WIDTH{1'b0}};
    assign wb_alloc_commit_id_o =
        wb_issue_alloc_valid ? hdu_long_inst_id :
        wb_extra_alloc_valid ? wb_extra_alloc_commit_id :
        {`COMMIT_ID_WIDTH{1'b0}};
    assign wb_alloc2_valid_o = wb_issue_alloc_valid && wb_extra_alloc_valid;
    assign wb_alloc2_waddr_o =
        wb_extra_alloc_valid ? wb_extra_alloc_waddr :
        {`REG_ADDR_WIDTH{1'b0}};
    assign wb_alloc2_commit_id_o =
        wb_extra_alloc_valid ? wb_extra_alloc_commit_id :
        {`COMMIT_ID_WIDTH{1'b0}};

    wire dp_current_accept =
        (issue_accept && issue_from_current) ||
        capture_current_accept ||
        current_side_pair_pre;
    wire dp_lane1_accept =
        dispatch_lane1_enable &&
        (lane1_pair_pre || lane1_wait_capture_accept) && dp_current_accept;
    assign dp_uop0_valid = dp_current_accept;
    assign dp_uop1_valid = dp_lane1_accept;

    assign dp_uop0_rs1_data =
        current_side_pair_pre ? sidecar_rs1_rdata :
        capture_current_accept ? wait_capture_rs1_data :
        issue_rs1_rdata;
    assign dp_uop0_rs2_data =
        current_side_pair_pre ? sidecar_rs2_rdata :
        capture_current_accept ? wait_capture_rs2_data :
        issue_rs2_rdata;
    assign dp_uop1_rs1_data =
        lane1_pair_pre ? sidecar_rs1_rdata : lane1_rs1_rdata_i;
    assign dp_uop1_rs2_data =
        lane1_pair_pre ? sidecar_rs2_rdata : lane1_rs2_rdata_i;

    assign dp_uop0_legacy_commit_id =
        current_side_pair_pre ? hdu_long_inst_id2 :
        capture_current_accept ? wait_capture_commit_id :
        hdu_long_inst_id;
    assign dp_uop1_legacy_commit_id =
        (dp_uop0_valid && current_needs_legacy_commit) ?
            hdu_long_inst_id2 : hdu_long_inst_id;
    wire dp_uop0_has_legacy_commit =
        dp_uop0_valid && reg_we_i && (reg_waddr_i != `ZeroReg);
    wire dp_uop1_has_legacy_commit =
        dp_uop1_valid && lane1_reg_we_i && (lane1_reg_waddr_i != `ZeroReg);

`ifndef SYNTHESIS
    always_ff @(posedge clk) begin
        if ($test$plusargs("dual_dbg")) begin
            if (dp_uop0_enq_fire && dp_uop0_has_legacy_commit) begin
                $display("DISP_MAP_ENQ0 t=%0t cid=%0d rob=%0d pc=0x%08h rdphys=%0d",
                         $time, dp_uop0_legacy_commit_id, dp_uop0_enq_rob_id,
                         dec_pc_i, dp_uop0_enq_dst_phys);
            end
            if (dp_uop1_enq_fire && dp_uop1_has_legacy_commit) begin
                $display("DISP_MAP_ENQ1 t=%0t cid=%0d rob=%0d pc=0x%08h rdphys=%0d",
                         $time, dp_uop1_legacy_commit_id, dp_uop1_enq_rob_id,
                         lane1_dec_pc_i, dp_uop1_enq_dst_phys);
            end
            if (commit_valid_i || commit2_valid_i) begin
                $display("DISP_COMPLETE t=%0t c0=%0b id0=%0d map0=%0b rob0=%0d c1=%0b id1=%0d map1=%0b rob1=%0d",
                         $time, commit_valid_i, commit_id_i,
                         dp_map_valid[commit_id_i], dp_map_rob_id[commit_id_i],
                         commit2_valid_i, commit2_id_i,
                         dp_map_valid[commit2_id_i], dp_map_rob_id[commit2_id_i]);
            end
        end
        if ($test$plusargs("front_dbg") &&
            (((dec_pc_i >= 32'h80003500) && (dec_pc_i <= 32'h800036f0)) ||
             ((lane1_dec_pc_i >= 32'h80003500) && (lane1_dec_pc_i <= 32'h800036f0)))) begin
            $display("DISP_DBG t=%0t pc0=0x%08h inst0=0x%08h v0=%0b acc0=%0b enq0=%0b blk=%0b res=%0b cb=%0b stall=%b pc1=0x%08h inst1=0x%08h v1i=%0b v1=%0b pair=%0b dp1=%0b enq1=%0b acc1=%0b l1bjp=%0b l1pred=%0b brused=%0d brfull=%0b brneed=%0d",
                     $time, dec_pc_i, inst_i, current_inst_valid,
                     dp_current_accept, dp_uop0_enq_fire, current_blocked,
                     dp_backend_resource_stall, control_barrier_busy_q,
                     stall_flag_i, lane1_dec_pc_i, lane1_inst_i,
                     lane1_inst_valid_i, lane1_inst_valid, lane1_pair_pre,
                     dp_lane1_accept, dp_uop1_enq_fire, lane1_accept_o,
                     lane1_is_bjp_inst, lane1_is_pred_branch_i,
                     dp_branch_ckpt_used, dp_branch_ckpt_full,
                     dp_frontend_branch_need);
        end
    end
`endif

    wire dp_wbu_complete0_valid =
        commit_valid_i && dp_map_valid[commit_id_i];
    wire dp_wbu_complete1_valid =
        commit2_valid_i && dp_map_valid[commit2_id_i];

    assign dp_complete0_valid = dp_wbu_complete0_valid;
    assign dp_complete0_rob_id = dp_map_rob_id[commit_id_i];
    assign dp_complete0_rd_we = dp_map_dst_we[commit_id_i];
    assign dp_complete0_rd_phys = dp_map_dst_phys[commit_id_i];
    assign dp_complete1_valid = dp_wbu_complete1_valid;
    assign dp_complete1_rob_id = dp_map_rob_id[commit2_id_i];
    assign dp_complete1_rd_we = dp_map_dst_we[commit2_id_i];
    assign dp_complete1_rd_phys = dp_map_dst_phys[commit2_id_i];

    wire dp_direct_lsu_wbu_dup =
        (dp_wbu_complete0_valid &&
         (commit_id_i == exu_lsu_bypass_commit_id_i)) ||
        (dp_wbu_complete1_valid &&
         (commit2_id_i == exu_lsu_bypass_commit_id_i));
    wire dp_direct_alu_wbu_dup =
        (dp_wbu_complete0_valid &&
         (commit_id_i == exu_alu_bypass_commit_id_i)) ||
        (dp_wbu_complete1_valid &&
         (commit2_id_i == exu_alu_bypass_commit_id_i));
    wire dp_direct_alu1_wbu_dup =
        (dp_wbu_complete0_valid &&
         (commit_id_i == exu_alu1_bypass_commit_id_i)) ||
        (dp_wbu_complete1_valid &&
         (commit2_id_i == exu_alu1_bypass_commit_id_i));
    wire dp_direct_mul_wbu_dup =
        (dp_wbu_complete0_valid &&
         (commit_id_i == exu_mul_bypass_commit_id_i)) ||
        (dp_wbu_complete1_valid &&
         (commit2_id_i == exu_mul_bypass_commit_id_i));

    wire dp_direct_lsu_valid =
        exu_lsu_bypass_valid_i &&
        dp_map_valid[exu_lsu_bypass_commit_id_i] &&
        !dp_direct_lsu_wbu_dup;
    wire dp_direct_alu_valid =
        exu_alu_bypass_valid_i &&
        dp_map_valid[exu_alu_bypass_commit_id_i] &&
        !dp_direct_alu_wbu_dup;
    wire dp_direct_alu1_valid =
        exu_alu1_bypass_valid_i &&
        dp_map_valid[exu_alu1_bypass_commit_id_i] &&
        !dp_direct_alu1_wbu_dup;
    wire dp_direct_mul_valid =
        exu_mul_bypass_valid_i &&
        dp_map_valid[exu_mul_bypass_commit_id_i] &&
        !dp_direct_mul_wbu_dup;

    assign dp_complete2_valid =
        dp_direct_lsu_valid || dp_direct_alu_valid ||
        dp_direct_alu1_valid || dp_direct_mul_valid;
    assign dp_complete2_commit_id =
        dp_direct_lsu_valid ? exu_lsu_bypass_commit_id_i :
        dp_direct_alu_valid ? exu_alu_bypass_commit_id_i :
        dp_direct_alu1_valid ? exu_alu1_bypass_commit_id_i :
        exu_mul_bypass_commit_id_i;
    assign dp_complete2_rob_id = dp_map_rob_id[dp_complete2_commit_id];
    assign dp_complete2_rd_we = dp_map_dst_we[dp_complete2_commit_id];
    assign dp_complete2_rd_phys = dp_map_dst_phys[dp_complete2_commit_id];
    assign dp_complete2_data =
        dp_direct_lsu_valid ? `REG_DATA_WIDTH'(exu_lsu_bypass_data_i) :
        dp_direct_alu_valid ? exu_alu_bypass_data_i :
        dp_direct_alu1_valid ? exu_alu1_bypass_data_i :
        exu_mul_bypass_data_i;

    wire dp_complete2_used_lsu = dp_direct_lsu_valid;
    wire dp_complete2_used_alu = !dp_direct_lsu_valid && dp_direct_alu_valid;
    wire dp_complete2_used_alu1 =
        !dp_direct_lsu_valid && !dp_direct_alu_valid && dp_direct_alu1_valid;
    wire dp_complete2_used_mul =
        !dp_direct_lsu_valid && !dp_direct_alu_valid &&
        !dp_direct_alu1_valid && dp_direct_mul_valid;

    wire dp_complete3_pick_lsu =
        dp_direct_lsu_valid && !dp_complete2_used_lsu;
    wire dp_complete3_pick_alu =
        dp_direct_alu_valid && !dp_complete2_used_alu &&
        !dp_complete3_pick_lsu;
    wire dp_complete3_pick_alu1 =
        dp_direct_alu1_valid && !dp_complete2_used_alu1 &&
        !dp_complete3_pick_lsu && !dp_complete3_pick_alu;
    wire dp_complete3_pick_mul =
        dp_direct_mul_valid && !dp_complete2_used_mul &&
        !dp_complete3_pick_lsu && !dp_complete3_pick_alu &&
        !dp_complete3_pick_alu1;

    assign dp_complete3_valid =
        dp_complete3_pick_lsu || dp_complete3_pick_alu ||
        dp_complete3_pick_alu1 || dp_complete3_pick_mul;
    assign dp_complete3_commit_id =
        dp_complete3_pick_lsu ? exu_lsu_bypass_commit_id_i :
        dp_complete3_pick_alu ? exu_alu_bypass_commit_id_i :
        dp_complete3_pick_alu1 ? exu_alu1_bypass_commit_id_i :
        exu_mul_bypass_commit_id_i;
    assign dp_complete3_rob_id = dp_map_rob_id[dp_complete3_commit_id];
    assign dp_complete3_rd_we = dp_map_dst_we[dp_complete3_commit_id];
    assign dp_complete3_rd_phys = dp_map_dst_phys[dp_complete3_commit_id];
    assign dp_complete3_data =
        dp_complete3_pick_lsu ? `REG_DATA_WIDTH'(exu_lsu_bypass_data_i) :
        dp_complete3_pick_alu ? exu_alu_bypass_data_i :
        dp_complete3_pick_alu1 ? exu_alu1_bypass_data_i :
        exu_mul_bypass_data_i;

    integer dp_map_i;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (dp_map_i = 0; dp_map_i < OOO_DP_MAP_DEPTH;
                 dp_map_i = dp_map_i + 1) begin
                dp_map_valid[dp_map_i] <= 1'b0;
            end
        end else if (dp_full_flush) begin
            for (dp_map_i = 0; dp_map_i < OOO_DP_MAP_DEPTH;
                 dp_map_i = dp_map_i + 1) begin
                dp_map_valid[dp_map_i] <= 1'b0;
            end
        end else if (dp_branch_recover_valid) begin
            for (dp_map_i = 0; dp_map_i < OOO_DP_MAP_DEPTH;
                 dp_map_i = dp_map_i + 1) begin
                if (dp_map_valid[dp_map_i] &&
                    (dp_rob_age_distance(dp_map_rob_id[dp_map_i],
                                         dp_rob_head) >
                     dp_branch_recover_age)) begin
                    dp_map_valid[dp_map_i] <= 1'b0;
                end
            end
            if (dp_complete2_valid) begin
                dp_map_valid[dp_complete2_commit_id] <= 1'b0;
            end
            if (dp_complete3_valid) begin
                dp_map_valid[dp_complete3_commit_id] <= 1'b0;
            end
        end else begin
            if (commit_valid_i) begin
                dp_map_valid[commit_id_i] <= 1'b0;
            end
            if (commit2_valid_i) begin
                dp_map_valid[commit2_id_i] <= 1'b0;
            end
            if (dp_complete2_valid) begin
                dp_map_valid[dp_complete2_commit_id] <= 1'b0;
            end
            if (dp_complete3_valid) begin
                dp_map_valid[dp_complete3_commit_id] <= 1'b0;
            end

            if (dp_uop0_enq_fire && dp_uop0_has_legacy_commit) begin
                dp_map_valid[dp_uop0_legacy_commit_id] <= 1'b1;
                dp_map_rob_id[dp_uop0_legacy_commit_id] <= dp_uop0_enq_rob_id;
                dp_map_dst_phys[dp_uop0_legacy_commit_id] <=
                    dp_uop0_enq_dst_phys;
                dp_map_dst_we[dp_uop0_legacy_commit_id] <=
                    dp_uop0_enq_dst_we;
            end
            if (dp_uop1_enq_fire && dp_uop1_has_legacy_commit) begin
                dp_map_valid[dp_uop1_legacy_commit_id] <= 1'b1;
                dp_map_rob_id[dp_uop1_legacy_commit_id] <= dp_uop1_enq_rob_id;
                dp_map_dst_phys[dp_uop1_legacy_commit_id] <=
                    dp_uop1_enq_dst_phys;
                dp_map_dst_we[dp_uop1_legacy_commit_id] <=
                    dp_uop1_enq_dst_we;
            end
        end
    end

	    always_ff @(posedge clk or negedge rst_n) begin
	        if (!rst_n) begin
	            lane1_req_alu_q <= 1'b0;
	            lane1_req_bjp_q <= 1'b0;
	            lane1_req_mul_q <= 1'b0;
	            lane1_req_mem_q <= 1'b0;
            pipe_rob_id_q <= {OOO_DP_ROB_IDX_WIDTH{1'b0}};
            lane1_rob_id_q <= {OOO_DP_ROB_IDX_WIDTH{1'b0}};
            lane1_reg_we_q  <= 1'b0;
            lane1_alu_result_bank_q <= 1'b0;
            lane1_bypass_src_op1_q <= {`BYPASS_SRC_WIDTH{1'b0}};
            lane1_bypass_src_op2_q <= {`BYPASS_SRC_WIDTH{1'b0}};
            lane1_bypass_bank_op1_q <= 1'b0;
            lane1_bypass_bank_op2_q <= 1'b0;
            branch_sidecar_flush_valid_q <= 1'b0;
            branch_sidecar_flush_id_q <= {`COMMIT_ID_WIDTH{1'b0}};
		        end else if (!lane1_pipe_hold) begin
			            lane1_req_alu_q <= lane1_pipe_flush ? 1'b0 :
			                               (dp_lane1_exec_valid &&
			                                (dp_lane1_logic_req_alu ||
			                                 dp_issue1_load_forward));
		            lane1_req_bjp_q <= lane1_pipe_flush ? 1'b0 :
		                               (dp_lane1_exec_valid &&
		                                dp_lane1_logic_req_bjp);
			            lane1_req_mul_q <= lane1_pipe_flush ? 1'b0 :
			                               (dp_lane1_exec_valid &&
			                                dp_lane1_logic_req_mul);
		            lane1_req_mem_q <= lane1_pipe_flush ? 1'b0 :
		                               (dp_lane1_exec_valid &&
		                                dp_lane1_logic_req_mem &&
		                                !dp_issue1_load_forward);
            pipe_rob_id_q <= lane1_pipe_flush ?
                              {OOO_DP_ROB_IDX_WIDTH{1'b0}} :
                              dp_issue0_rob_id;
            lane1_rob_id_q <= lane1_pipe_flush ?
                               {OOO_DP_ROB_IDX_WIDTH{1'b0}} :
                               dp_issue1_rob_id;
		            lane1_reg_we_q  <= lane1_pipe_flush ? 1'b0 :
		                               dp_lane1_reg_we_pre;
	            lane1_alu_result_bank_q <= dp_issue1_pipe_ex1;
	            lane1_bypass_src_op1_q <= {`BYPASS_SRC_WIDTH{1'b0}};
	            lane1_bypass_src_op2_q <= {`BYPASS_SRC_WIDTH{1'b0}};
	            lane1_bypass_bank_op1_q <= 1'b0;
	            lane1_bypass_bank_op2_q <= 1'b0;
	            branch_sidecar_flush_valid_q <= lane1_pipe_flush ? 1'b0 :
	                                            (dp_lane1_reg_we_pre &&
	                                             (dp_issue1_rd_arch != `ZeroReg));
	            branch_sidecar_flush_id_q <= dp_issue1_legacy_commit_id;
	        end
	    end

	    always_ff @(posedge clk) begin
	        if (!lane1_pipe_hold) begin
		            lane1_reg_waddr_q   <= dp_issue1_rd_arch;
		            lane1_commit_id_q   <= dp_issue1_legacy_commit_id;
			            lane1_alu_op1_q     <= dp_lane1_alu_op1_pre;
			            lane1_alu_op2_q     <= dp_lane1_alu_op2_pre;
			            lane1_alu_op_info_q <= dp_issue1_load_forward ?
			                                   load_forward_alu_op_info :
			                                   dp_lane1_logic_alu_op_info;
		            lane1_bjp_ctrl_q <= {dp_lane1_logic_bjp_op_jal,
		                                 dp_lane1_logic_bjp_op_beq,
		                                 dp_lane1_logic_bjp_op_bne,
		                                 dp_lane1_logic_bjp_op_blt,
		                                 dp_lane1_logic_bjp_op_bltu,
		                                 dp_lane1_logic_bjp_op_bge,
		                                 dp_lane1_logic_bjp_op_bgeu,
		                                 dp_lane1_logic_bjp_op_jalr};
		            lane1_bjp_adder_result_q <= dp_lane1_logic_bjp_adder_result;
		            lane1_is_pred_branch_q <= dp_issue1_pred_branch;
			            lane1_is_pred_jalr_q <= dp_issue1_pred_jalr;
			            lane1_pred_target_q <= dp_issue1_pred_target;
			            lane1_pred_history_q <= dp_issue1_pred_history;
			            lane1_pred_counter_q <= dp_issue1_pred_counter;
			            lane1_bjp_pc_q <= dp_issue1_pc;
		            lane1_bjp_imm_q <= dp_issue1_dec_imm;
		            lane1_bjp_inst_len_2_q <= dp_issue1_inst_len_2;
			            lane1_mul_op1_q     <= dp_issue1_src1_data;
		            lane1_mul_op2_q     <= dp_issue1_src2_data;
		            lane1_mul_ctrl_q    <= {dp_lane1_logic_mul_op_mul,
		                                    dp_lane1_logic_mul_op_mulh,
		                                    dp_lane1_logic_mul_op_mulhsu,
		                                    dp_lane1_logic_mul_op_mulhu};
		            lane1_mem_addr_q    <= dp_lane1_logic_mem_addr;
		            lane1_mem_wdata_q   <= dp_issue1_src2_data;
		            lane1_mem_wmask_q   <= dp_lane1_logic_mem_wmask;
		            lane1_mem_ctrl_q    <= {dp_lane1_logic_mem_op_lb,
		                                    dp_lane1_logic_mem_op_lh,
		                                    dp_lane1_logic_mem_op_lw,
		                                    dp_lane1_logic_mem_op_lbu,
		                                    dp_lane1_logic_mem_op_lhu,
		                                    dp_lane1_logic_mem_op_lwu,
		                                    dp_lane1_logic_mem_op_ld,
		                                    dp_lane1_logic_mem_op_load,
		                                    dp_lane1_logic_mem_op_store,
		                                    dp_lane1_logic_mem_op_sb,
		                                    dp_lane1_logic_mem_op_sh,
		                                    dp_lane1_logic_mem_op_sw,
		                                    dp_lane1_logic_mem_op_sd};
		            lane1_mem_misaligned_load_q <=
		                dp_lane1_logic_mem_misaligned_load;
		            lane1_mem_misaligned_store_q <=
		                dp_lane1_logic_mem_misaligned_store;
	        end
	    end

	    assign lane1_req_alu_o = lane1_req_alu_q;
	    assign lane1_alu_op1_o = lane1_alu_op1_q;
	    assign lane1_alu_op2_o = lane1_alu_op2_q;
	    assign lane1_alu_op_info_o = lane1_alu_op_info_q;
	    assign lane1_req_bjp_o = lane1_req_bjp_q;
		    assign {lane1_bjp_op_jal_o, lane1_bjp_op_beq_o,
		            lane1_bjp_op_bne_o, lane1_bjp_op_blt_o,
		            lane1_bjp_op_bltu_o, lane1_bjp_op_bge_o,
		            lane1_bjp_op_bgeu_o, lane1_bjp_op_jalr_o} =
		        lane1_bjp_ctrl_q;
    assign branch_rob_id_o = pipe_rob_id_q;
    assign lane1_branch_rob_id_o = lane1_rob_id_q;
	    assign lane1_bjp_adder_result_o = lane1_bjp_adder_result_q;
	    assign lane1_is_pred_branch_o = lane1_is_pred_branch_q;
		    assign lane1_is_pred_jalr_o = lane1_is_pred_jalr_q;
		    assign lane1_pred_target_o = lane1_pred_target_q;
		    assign lane1_pred_history_o = lane1_pred_history_q;
		    assign lane1_pred_counter_o = lane1_pred_counter_q;
		    assign lane1_bjp_pc_o = lane1_bjp_pc_q;
	    assign lane1_bjp_imm_o = lane1_bjp_imm_q;
	    assign lane1_bjp_inst_len_2_o = lane1_bjp_inst_len_2_q;
	    assign lane1_req_mul_o = lane1_req_mul_q;
    assign {lane1_mul_op_mul_o, lane1_mul_op_mulh_o,
            lane1_mul_op_mulhsu_o, lane1_mul_op_mulhu_o} = lane1_mul_ctrl_q;
    assign lane1_mul_op1_o = lane1_mul_op1_q;
    assign lane1_mul_op2_o = lane1_mul_op2_q;
    assign lane1_req_mem_o = lane1_req_mem_q;
    assign {lane1_mem_op_lb_o, lane1_mem_op_lh_o, lane1_mem_op_lw_o,
            lane1_mem_op_lbu_o, lane1_mem_op_lhu_o, lane1_mem_op_lwu_o,
            lane1_mem_op_ld_o, lane1_mem_op_load_o, lane1_mem_op_store_o,
            lane1_mem_op_sb_o, lane1_mem_op_sh_o, lane1_mem_op_sw_o,
            lane1_mem_op_sd_o} = lane1_mem_ctrl_q;
    assign lane1_mem_addr_o = lane1_mem_addr_q;
    assign lane1_mem_wdata_o = lane1_mem_wdata_q;
    assign lane1_mem_wmask_o = lane1_mem_wmask_q;
    assign lane1_mem_misaligned_load_o = lane1_mem_misaligned_load_q;
    assign lane1_mem_misaligned_store_o = lane1_mem_misaligned_store_q;
    assign lane1_reg_we_o = lane1_reg_we_q;
    assign lane1_reg_waddr_o = lane1_reg_waddr_q;
    assign lane1_commit_id_o = lane1_commit_id_q;
    assign lane1_alu_result_bank_o = lane1_alu_result_bank_q;
    assign lane1_bypass_src_op1_o = lane1_bypass_src_op1_q;
    assign lane1_bypass_src_op2_o = lane1_bypass_src_op2_q;
    assign lane1_bypass_bank_op1_o = lane1_bypass_bank_op1_q;
    assign lane1_bypass_bank_op2_o = lane1_bypass_bank_op2_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hdu_flush_rollback <= 1'b0;
            preserve_wait_on_flush <= 1'b0;
        end else begin
            hdu_flush_rollback <= stall_flag_i[`CU_FLUSH] && hdu_inst_we_en;
            preserve_wait_on_flush <= issue_current_bjp_over_wait;
        end
    end

    wire wait_flush_clear_valid =
        (int_assert_i || (stall_flag_i[`CU_FLUSH] && !preserve_wait_on_flush)) &&
        wait_valid && wait_reg_we;
    wire wait2_flush_clear_valid =
        (int_assert_i || stall_flag_i[`CU_FLUSH]) &&
        wait2_valid && wait2_reg_we;
    wire wait3_flush_clear_valid =
        (int_assert_i || stall_flag_i[`CU_FLUSH]) &&
        wait3_valid && wait3_reg_we;
    wire wait4_flush_clear_valid =
        (int_assert_i || stall_flag_i[`CU_FLUSH]) &&
        wait4_valid && wait4_reg_we;

    assign wb_flush_id_valid_o = wait_flush_clear_valid;
    assign wb_flush_id_o = wait_commit_id;
    assign wb_flush_id2_valid_o = wait2_flush_clear_valid;
    assign wb_flush_id2_o = wait2_commit_id;
    assign wb_flush_id3_valid_o = wait3_flush_clear_valid;
    assign wb_flush_id3_o = wait3_commit_id;
    assign wb_flush_id4_valid_o = wait4_flush_clear_valid;
    assign wb_flush_id4_o = wait4_commit_id;
    assign wb_flush_id5_valid_o =
        (int_assert_i || stall_flag_i[`CU_FLUSH]) &&
        branch_sidecar_flush_valid_q;
    assign wb_flush_id5_o = branch_sidecar_flush_id_q;
    assign wb_flush_mask_o = dp_branch_wb_flush_mask;

    integer dp_mask_i;
    always_comb begin
        dp_branch_wb_flush_mask = {OOO_DP_MAP_DEPTH{1'b0}};
        if (dp_branch_recover_valid) begin
            for (dp_mask_i = 0; dp_mask_i < OOO_DP_MAP_DEPTH;
                 dp_mask_i = dp_mask_i + 1) begin
                dp_branch_wb_flush_mask[dp_mask_i] =
                    dp_map_valid[dp_mask_i] &&
                    (dp_rob_age_distance(dp_map_rob_id[dp_mask_i],
                                         dp_rob_head) >
                     dp_branch_recover_age);
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            agu_forward_valid <= {AGU_FORWARD_DEPTH{1'b0}};
        end else begin
            if (commit_valid_i) begin
                agu_forward_valid[commit_id_i] <= 1'b0;
            end
            if (commit2_valid_i) begin
                agu_forward_valid[commit2_id_i] <= 1'b0;
            end
            if (exu_alu_bypass_valid_i &&
                !(commit_valid_i && (commit_id_i == exu_alu_bypass_commit_id_i)) &&
                !(commit2_valid_i && (commit2_id_i == exu_alu_bypass_commit_id_i))) begin
                agu_forward_valid[exu_alu_bypass_commit_id_i] <= 1'b1;
            end
            if (exu_alu1_bypass_valid_i &&
                !(commit_valid_i && (commit_id_i == exu_alu1_bypass_commit_id_i)) &&
                !(commit2_valid_i && (commit2_id_i == exu_alu1_bypass_commit_id_i))) begin
                agu_forward_valid[exu_alu1_bypass_commit_id_i] <= 1'b1;
            end
            if (exu_lsu_bypass_valid_i &&
                !(commit_valid_i && (commit_id_i == exu_lsu_bypass_commit_id_i)) &&
                !(commit2_valid_i && (commit2_id_i == exu_lsu_bypass_commit_id_i))) begin
                agu_forward_valid[exu_lsu_bypass_commit_id_i] <= 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (exu_alu_bypass_valid_i &&
            !(commit_valid_i && (commit_id_i == exu_alu_bypass_commit_id_i)) &&
            !(commit2_valid_i && (commit2_id_i == exu_alu_bypass_commit_id_i))) begin
            agu_forward_data[exu_alu_bypass_commit_id_i] <=
                exu_alu_bypass_data_i[`BUS_ADDR_WIDTH-1:0];
        end
        if (exu_alu1_bypass_valid_i &&
            !(commit_valid_i && (commit_id_i == exu_alu1_bypass_commit_id_i)) &&
            !(commit2_valid_i && (commit2_id_i == exu_alu1_bypass_commit_id_i))) begin
            agu_forward_data[exu_alu1_bypass_commit_id_i] <=
                exu_alu1_bypass_data_i[`BUS_ADDR_WIDTH-1:0];
        end
        if (exu_lsu_bypass_valid_i &&
            !(commit_valid_i && (commit_id_i == exu_lsu_bypass_commit_id_i)) &&
            !(commit2_valid_i && (commit2_id_i == exu_lsu_bypass_commit_id_i))) begin
            agu_forward_data[exu_lsu_bypass_commit_id_i] <=
                exu_lsu_bypass_data_i;
        end
    end

    // 实例化HDU模块
    hdu u_hdu (
        .clk(clk),
        .rst_n(rst_n),
        .rd_we_valid(hdu_inst_we_en),
        .flush_pop_i         (dp_full_flush),
        .flush_id_valid_i    (wait_flush_clear_valid),
        .flush_id_i          (wait_commit_id),
        .flush_id2_valid_i   (wait2_flush_clear_valid),
        .flush_id2_i         (wait2_commit_id),
        .flush_id3_valid_i   (wait3_flush_clear_valid),
        .flush_id3_i         (wait3_commit_id),
        .flush_id4_valid_i   (wait4_flush_clear_valid),
        .flush_id4_i         (wait4_commit_id),
        .flush_id5_valid_i   (wb_flush_id5_valid_o),
        .flush_id5_i         (wb_flush_id5_o),
        .flush_mask_i        (dp_branch_wb_flush_mask),
        .rd_addr(reg_waddr_i),
        .rs1_addr(reg1_raddr_i),
        .rs2_addr(reg2_raddr_i),
        .rs1_re(rs1_re_i),
        .rs2_re(rs2_re_i),
        .rd_we(reg_we_i),
        .ex_info_bus(ex_info_bus_i),  // 连接到hdu
        .inst_valid_i(current_inst_valid),
        .is_mem_inst_i(current_is_mem_inst),
        .is_mem_store_i(current_is_store),
        .bjp_cond_compare_i(current_bjp_cond_compare),
        .full_barrier_i(current_full_barrier),
        .agu_forward_valid_i(agu_forward_valid),
        .lsu_load_bypass_i(exu_lsu_bypass_valid_timing),
        .lsu_load_bypass_id_i(exu_lsu_bypass_commit_id_i),
        .lsu_load_bypass_bank_i(exu_lsu_bypass_bank_i),
        .mul_bypass_i(exu_mul_bypass_valid_timing),
        .mul_bypass_id_i(exu_mul_bypass_commit_id_i),
        .mul_bypass_bank_i(exu_mul_bypass_bank_i),
        .alloc_rd_addr_i(hdu_alloc_rd_addr),
        .alloc_rd_we_i(hdu_alloc_rd_we),
	        .alloc_ex_info_bus_i(hdu_alloc_ex_info_bus),
	        .alloc_alu_bank_valid_i(hdu_alloc_alu_bank_valid),
	        .wake_alu_bank_valid_i(hdu_wait_alu_bank_wakeup),
	        .wake_alu_bank_id_i(issue_from_wait4 ? wait4_commit_id :
	                            (issue_from_wait3 ? wait3_commit_id :
	                             (issue_from_wait2 ? wait2_commit_id : wait_commit_id))),
	        .rd_we_valid2_i(hdu_inst2_we_en),
	        .alloc2_rd_addr_i(hdu_alloc2_rd_addr),
	        .alloc2_rd_we_i(hdu_alloc2_rd_we),
	        .alloc2_ex_info_bus_i(hdu_alloc2_ex_info_bus),
	        .alloc2_alu_bank_valid_i(hdu_alloc2_alu_bank_valid),
        .lane1_query_valid_i(lane1_inst_valid && lane1_pair_supported),
        .lane1_rs1_addr_i(lane1_reg1_raddr_i),
        .lane1_rs2_addr_i(lane1_reg2_raddr_i),
        .lane1_rd_addr_i(lane1_reg_waddr_i),
	        .lane1_rs1_re_i(lane1_rs1_re_i),
	        .lane1_rs2_re_i(lane1_rs2_re_i),
	        .lane1_rd_we_i(lane1_reg_we_i),
	        .lane1_ex_info_bus_i(lane1_ex_info_bus_i),
	        .lane1_is_mem_store_i(lane1_is_pair_store),
	        .commit_valid_i(commit_valid_i),
        .commit_id_i(commit_id_i),
        .commit2_valid_i(commit2_valid_i),
        .commit2_id_i(commit2_id_i),
        .commit_id_o(hdu_long_inst_id),
        .commit_id2_o(hdu_long_inst_id2),
        .fifo_two_free_o(hdu_fifo_two_free),
        .long_inst_atom_lock_o(long_inst_atom_lock_o),
        .non_alu_busy_o(hdu_non_alu_busy),
        .bypass_src_op1_o(hdu_bypass_src_op1),
	        .bypass_src_op2_o(hdu_bypass_src_op2),
	        .bypass_bank_op1_o(hdu_bypass_bank_op1),
	        .bypass_bank_op2_o(hdu_bypass_bank_op2),
	        .lane1_bypass_src_op1_o(hdu_lane1_bypass_src_op1),
	        .lane1_bypass_src_op2_o(hdu_lane1_bypass_src_op2),
	        .lane1_bypass_bank_op1_o(hdu_lane1_bypass_bank_op1),
	        .lane1_bypass_bank_op2_o(hdu_lane1_bypass_bank_op2),
	        .alu_result_bank_o(hdu_alu_result_bank),
        .alu_result_bank2_o(hdu_alu_result_bank2),
        .waw_hazard_o(hdu_waw_hazard),
        .waw_blocked_o(hdu_waw_blocked),
        .fifo_full_o(hdu_fifo_full),
        .struct_hazard_o(hdu_struct_hazard),
        .barrier_hazard_o(hdu_barrier_hazard),
        .raw_hazard_o(hdu_raw_hazard),
        .hazard_blocked_o(hdu_hazard_blocked),
        .rs1_dep_blocked_o(hdu_rs1_dep_blocked),
        .rs2_dep_blocked_o(hdu_rs2_dep_blocked),
        .agu_forward_op1_o(hdu_agu_forward_op1),
        .rs1_dep_valid_o(hdu_rs1_dep_valid),
        .rs1_dep_id_o(hdu_rs1_dep_id),
        .rs1_dep_has_older_o(),
        .rs2_dep_valid_o(hdu_rs2_dep_valid),
	        .rs2_dep_id_o(hdu_rs2_dep_id),
	        .rs2_dep_has_older_o(),
	        .lane1_rs1_dep_valid_o(hdu_lane1_rs1_dep_valid),
	        .lane1_rs1_dep_blocked_o(hdu_lane1_rs1_dep_blocked),
	        .lane1_rs1_dep_id_o(hdu_lane1_rs1_dep_id),
	        .lane1_rs2_dep_valid_o(hdu_lane1_rs2_dep_valid),
	        .lane1_rs2_dep_blocked_o(hdu_lane1_rs2_dep_blocked),
	        .lane1_rs2_dep_id_o(hdu_lane1_rs2_dep_id),
        .lane1_raw_hazard_o(hdu_lane1_raw_hazard),
        .lane1_waw_hazard_o(hdu_lane1_waw_hazard)
    );

    always_ff @(posedge clk) begin
        if (shift_wait2_to_wait) begin
            wait_rs1_rdata <= wait2_rs1_rdata_after_wb;
            wait_rs2_rdata <= wait2_rs2_rdata_after_wb;
        end else if (wait_data_capture_update) begin
            wait_rs1_rdata <= wait_capture_rs1_data;
            wait_rs2_rdata <= wait_capture_rs2_data;
        end else begin
            if (wait_valid && commit_valid_i && commit_reg_we_i) begin
                if (!wait_rs1_ready && (wait_rs1_dep_id == commit_id_i)) begin
                    wait_rs1_rdata <= commit_reg_wdata_i;
                end
                if (!wait_rs2_ready && (wait_rs2_dep_id == commit_id_i)) begin
                    wait_rs2_rdata <= commit_reg_wdata_i;
                end
            end
            if (wait_valid && commit2_valid_i && commit2_reg_we_i) begin
                if (!wait_rs1_ready && (wait_rs1_dep_id == commit2_id_i)) begin
                    wait_rs1_rdata <= commit2_reg_wdata_i;
                end
                if (!wait_rs2_ready && (wait_rs2_dep_id == commit2_id_i)) begin
                    wait_rs2_rdata <= commit2_reg_wdata_i;
                end
            end
            if (wait_rs1_alu_wake_hit) begin
                wait_rs1_rdata <= wait_rs1_alu_wake_data;
            end
            if (wait_rs2_alu_wake_hit) begin
                wait_rs2_rdata <= wait_rs2_alu_wake_data;
            end
            if (wait_rs1_mul_wake_hit) begin
                wait_rs1_rdata <= exu_mul_bypass_data_reg;
            end
            if (wait_rs2_mul_wake_hit) begin
                wait_rs2_rdata <= exu_mul_bypass_data_reg;
            end
            if (wait_rs1_lsu_wake_hit) begin
                wait_rs1_rdata <= exu_lsu_bypass_data_reg;
            end
            if (wait_rs2_lsu_wake_hit) begin
                wait_rs2_rdata <= exu_lsu_bypass_data_reg;
            end
        end

        if (shift_wait3_to_wait2) begin
            wait2_rs1_rdata <= wait3_rs1_rdata_after_wb;
            wait2_rs2_rdata <= wait3_rs2_rdata_after_wb;
        end else if (wait2_data_capture_update) begin
            wait2_rs1_rdata <= wait_capture_rs1_data;
            wait2_rs2_rdata <= wait_capture_rs2_data;
        end else if (!shift_wait2_to_wait) begin
            if (wait2_valid && commit_valid_i && commit_reg_we_i) begin
                if (!wait2_rs1_ready && (wait2_rs1_dep_id == commit_id_i)) begin
                    wait2_rs1_rdata <= commit_reg_wdata_i;
                end
                if (!wait2_rs2_ready && (wait2_rs2_dep_id == commit_id_i)) begin
                    wait2_rs2_rdata <= commit_reg_wdata_i;
                end
            end
            if (wait2_valid && commit2_valid_i && commit2_reg_we_i) begin
                if (!wait2_rs1_ready && (wait2_rs1_dep_id == commit2_id_i)) begin
                    wait2_rs1_rdata <= commit2_reg_wdata_i;
                end
                if (!wait2_rs2_ready && (wait2_rs2_dep_id == commit2_id_i)) begin
                    wait2_rs2_rdata <= commit2_reg_wdata_i;
                end
            end
            if (wait2_rs1_alu_wake_hit) begin
                wait2_rs1_rdata <= wait2_rs1_alu_wake_data;
            end
            if (wait2_rs2_alu_wake_hit) begin
                wait2_rs2_rdata <= wait2_rs2_alu_wake_data;
            end
            if (wait2_rs1_mul_wake_hit) begin
                wait2_rs1_rdata <= exu_mul_bypass_data_reg;
            end
            if (wait2_rs2_mul_wake_hit) begin
                wait2_rs2_rdata <= exu_mul_bypass_data_reg;
            end
            if (wait2_rs1_lsu_wake_hit) begin
                wait2_rs1_rdata <= exu_lsu_bypass_data_reg;
            end
            if (wait2_rs2_lsu_wake_hit) begin
                wait2_rs2_rdata <= exu_lsu_bypass_data_reg;
            end
        end

        if (shift_wait4_to_wait3) begin
            wait3_rs1_rdata <= wait4_rs1_rdata_after_wb;
            wait3_rs2_rdata <= wait4_rs2_rdata_after_wb;
        end else if (wait3_data_capture_update) begin
            wait3_rs1_rdata <= wait_capture_rs1_data;
            wait3_rs2_rdata <= wait_capture_rs2_data;
        end else if (!shift_wait3_to_wait2) begin
            if (wait3_valid && commit_valid_i && commit_reg_we_i) begin
                if (!wait3_rs1_ready && (wait3_rs1_dep_id == commit_id_i)) begin
                    wait3_rs1_rdata <= commit_reg_wdata_i;
                end
                if (!wait3_rs2_ready && (wait3_rs2_dep_id == commit_id_i)) begin
                    wait3_rs2_rdata <= commit_reg_wdata_i;
                end
            end
            if (wait3_valid && commit2_valid_i && commit2_reg_we_i) begin
                if (!wait3_rs1_ready && (wait3_rs1_dep_id == commit2_id_i)) begin
                    wait3_rs1_rdata <= commit2_reg_wdata_i;
                end
                if (!wait3_rs2_ready && (wait3_rs2_dep_id == commit2_id_i)) begin
                    wait3_rs2_rdata <= commit2_reg_wdata_i;
                end
            end
            if (wait3_rs1_alu_wake_hit) begin
                wait3_rs1_rdata <= wait3_rs1_alu_wake_data;
            end
            if (wait3_rs2_alu_wake_hit) begin
                wait3_rs2_rdata <= wait3_rs2_alu_wake_data;
            end
            if (wait3_rs1_mul_wake_hit) begin
                wait3_rs1_rdata <= exu_mul_bypass_data_reg;
            end
            if (wait3_rs2_mul_wake_hit) begin
                wait3_rs2_rdata <= exu_mul_bypass_data_reg;
            end
            if (wait3_rs1_lsu_wake_hit) begin
                wait3_rs1_rdata <= exu_lsu_bypass_data_reg;
            end
            if (wait3_rs2_lsu_wake_hit) begin
                wait3_rs2_rdata <= exu_lsu_bypass_data_reg;
            end
        end

        if (wait4_data_capture_update) begin
            wait4_rs1_rdata <= wait_capture_rs1_data;
            wait4_rs2_rdata <= wait_capture_rs2_data;
        end else if (!shift_wait4_to_wait3) begin
            if (wait4_valid && commit_valid_i && commit_reg_we_i) begin
                if (!wait4_rs1_ready && (wait4_rs1_dep_id == commit_id_i)) begin
                    wait4_rs1_rdata <= commit_reg_wdata_i;
                end
                if (!wait4_rs2_ready && (wait4_rs2_dep_id == commit_id_i)) begin
                    wait4_rs2_rdata <= commit_reg_wdata_i;
                end
            end
            if (wait4_valid && commit2_valid_i && commit2_reg_we_i) begin
                if (!wait4_rs1_ready && (wait4_rs1_dep_id == commit2_id_i)) begin
                    wait4_rs1_rdata <= commit2_reg_wdata_i;
                end
                if (!wait4_rs2_ready && (wait4_rs2_dep_id == commit2_id_i)) begin
                    wait4_rs2_rdata <= commit2_reg_wdata_i;
                end
            end
            if (wait4_rs1_alu_wake_hit) begin
                wait4_rs1_rdata <= wait4_rs1_alu_wake_data;
            end
            if (wait4_rs2_alu_wake_hit) begin
                wait4_rs2_rdata <= wait4_rs2_alu_wake_data;
            end
            if (wait4_rs1_mul_wake_hit) begin
                wait4_rs1_rdata <= exu_mul_bypass_data_reg;
            end
            if (wait4_rs2_mul_wake_hit) begin
                wait4_rs2_rdata <= exu_mul_bypass_data_reg;
            end
            if (wait4_rs1_lsu_wake_hit) begin
                wait4_rs1_rdata <= exu_lsu_bypass_data_reg;
            end
            if (wait4_rs2_lsu_wake_hit) begin
                wait4_rs2_rdata <= exu_lsu_bypass_data_reg;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wait_valid <= 1'b0;
            wait2_valid <= 1'b0;
            wait3_valid <= 1'b0;
            wait4_valid <= 1'b0;
        end else if (stall_flag_i[`CU_FLUSH] || int_assert_i) begin
            if (int_assert_i || !preserve_wait_on_flush) begin
                wait_valid <= 1'b0;
            end
            wait2_valid <= 1'b0;
            wait3_valid <= 1'b0;
            wait4_valid <= 1'b0;
        end else if (!dispatch_wait_update_blocked) begin
            if (shift_wait2_to_wait) begin
                wait_valid <= 1'b1;
            end else begin
                if (issue_accept && issue_from_wait) begin
                    wait_valid <= 1'b0;
                end

                if (capture_to_wait) begin
                    wait_valid <= 1'b1;
                end
            end

            if (shift_wait3_to_wait2) begin
                wait2_valid <= 1'b1;
            end else if (shift_wait2_to_wait) begin
                wait2_valid <= capture_to_wait2;
            end else begin
                if (issue_accept && issue_from_wait2) begin
                    wait2_valid <= 1'b0;
                end

                if (capture_to_wait2) begin
                    wait2_valid <= 1'b1;
                end
            end

            if (shift_wait4_to_wait3) begin
                wait3_valid <= 1'b1;
            end else if (shift_wait3_to_wait2) begin
                wait3_valid <= capture_to_wait3;
            end else begin
                if (issue_accept && issue_from_wait3) begin
                    wait3_valid <= 1'b0;
                end

                if (capture_to_wait3) begin
                    wait3_valid <= 1'b1;
                end
            end

            if (shift_wait4_to_wait3) begin
                wait4_valid <= capture_to_wait4;
            end else begin
                if (issue_accept && issue_from_wait4) begin
                    wait4_valid <= 1'b0;
                end

                if (capture_to_wait4) begin
                    wait4_valid <= 1'b1;
                end
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wait_wb_allocated <= 1'b0;
            wait2_wb_allocated <= 1'b0;
            wait3_wb_allocated <= 1'b0;
            wait4_wb_allocated <= 1'b0;
        end else if (stall_flag_i[`CU_FLUSH] || int_assert_i) begin
            if (int_assert_i || !preserve_wait_on_flush) begin
                wait_wb_allocated <= 1'b0;
            end
            wait2_wb_allocated <= 1'b0;
            wait3_wb_allocated <= 1'b0;
            wait4_wb_allocated <= 1'b0;
        end else if (!dispatch_wait_update_blocked) begin
            if (shift_wait2_to_wait) begin
                wait_wb_allocated <= wait2_wb_allocated;
            end else begin
                if (issue_accept && issue_from_wait) begin
                    wait_wb_allocated <= 1'b0;
                end

                if (capture_to_wait) begin
                    wait_wb_allocated <= wait_capture_wb_allocated;
                end
            end

            if (shift_wait3_to_wait2) begin
                wait2_wb_allocated <= wait3_wb_allocated;
            end else if (shift_wait2_to_wait) begin
                wait2_wb_allocated <= capture_to_wait2 ?
                                      wait_capture_wb_allocated : 1'b0;
            end else begin
                if (issue_accept && issue_from_wait2) begin
                    wait2_wb_allocated <= 1'b0;
                end

                if (capture_to_wait2) begin
                    wait2_wb_allocated <= wait_capture_wb_allocated;
                end
            end

            if (shift_wait4_to_wait3) begin
                wait3_wb_allocated <= wait4_wb_allocated;
            end else if (shift_wait3_to_wait2) begin
                wait3_wb_allocated <= capture_to_wait3 ?
                                      wait_capture_wb_allocated : 1'b0;
            end else begin
                if (issue_accept && issue_from_wait3) begin
                    wait3_wb_allocated <= 1'b0;
                end

                if (capture_to_wait3) begin
                    wait3_wb_allocated <= wait_capture_wb_allocated;
                end
            end

            if (shift_wait4_to_wait3) begin
                wait4_wb_allocated <= capture_to_wait4 ?
                                      wait_capture_wb_allocated : 1'b0;
            end else begin
                if (issue_accept && issue_from_wait4) begin
                    wait4_wb_allocated <= 1'b0;
                end

                if (capture_to_wait4) begin
                    wait4_wb_allocated <= wait_capture_wb_allocated;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (shift_wait2_to_wait) begin
            wait_rs1_ready <= wait2_rs1_ready_after_wb;
            wait_rs2_ready <= wait2_rs2_ready_after_wb;
            wait_rs1_dep_id <= wait2_rs1_dep_id;
            wait_rs2_dep_id <= wait2_rs2_dep_id;
        end else if (capture_to_wait) begin
            wait_rs1_ready <= wait_capture_rs1_ready;
            wait_rs2_ready <= wait_capture_rs2_ready;
            wait_rs1_dep_id <= wait_capture_rs1_dep_id;
            wait_rs2_dep_id <= wait_capture_rs2_dep_id;
        end else begin
            if (wait_valid && commit_valid_i && commit_reg_we_i) begin
                if (!wait_rs1_ready && (wait_rs1_dep_id == commit_id_i)) begin
                    wait_rs1_ready <= 1'b1;
                end
                if (!wait_rs2_ready && (wait_rs2_dep_id == commit_id_i)) begin
                    wait_rs2_ready <= 1'b1;
                end
            end
            if (wait_valid && commit2_valid_i && commit2_reg_we_i) begin
                if (!wait_rs1_ready && (wait_rs1_dep_id == commit2_id_i)) begin
                    wait_rs1_ready <= 1'b1;
                end
                if (!wait_rs2_ready && (wait_rs2_dep_id == commit2_id_i)) begin
                    wait_rs2_ready <= 1'b1;
                end
            end
            if (wait_rs1_alu_wake_hit || wait_rs1_mul_wake_hit) begin
                wait_rs1_ready <= 1'b1;
            end
            if (wait_rs2_alu_wake_hit || wait_rs2_mul_wake_hit) begin
                wait_rs2_ready <= 1'b1;
            end
            if (wait_rs1_lsu_wake_hit) begin
                wait_rs1_ready <= 1'b1;
            end
            if (wait_rs2_lsu_wake_hit) begin
                wait_rs2_ready <= 1'b1;
            end
        end

        if (shift_wait3_to_wait2) begin
            wait2_rs1_ready <= wait3_rs1_ready_after_wb;
            wait2_rs2_ready <= wait3_rs2_ready_after_wb;
            wait2_rs1_dep_id <= wait3_rs1_dep_id;
            wait2_rs2_dep_id <= wait3_rs2_dep_id;
        end else if (capture_to_wait2) begin
            wait2_rs1_ready <= wait_capture_rs1_ready;
            wait2_rs2_ready <= wait_capture_rs2_ready;
            wait2_rs1_dep_id <= wait_capture_rs1_dep_id;
            wait2_rs2_dep_id <= wait_capture_rs2_dep_id;
        end else if (!shift_wait2_to_wait) begin
            if (wait2_valid && commit_valid_i && commit_reg_we_i) begin
                if (!wait2_rs1_ready && (wait2_rs1_dep_id == commit_id_i)) begin
                    wait2_rs1_ready <= 1'b1;
                end
                if (!wait2_rs2_ready && (wait2_rs2_dep_id == commit_id_i)) begin
                    wait2_rs2_ready <= 1'b1;
                end
            end
            if (wait2_valid && commit2_valid_i && commit2_reg_we_i) begin
                if (!wait2_rs1_ready && (wait2_rs1_dep_id == commit2_id_i)) begin
                    wait2_rs1_ready <= 1'b1;
                end
                if (!wait2_rs2_ready && (wait2_rs2_dep_id == commit2_id_i)) begin
                    wait2_rs2_ready <= 1'b1;
                end
            end
            if (wait2_rs1_alu_wake_hit || wait2_rs1_mul_wake_hit) begin
                wait2_rs1_ready <= 1'b1;
            end
            if (wait2_rs2_alu_wake_hit || wait2_rs2_mul_wake_hit) begin
                wait2_rs2_ready <= 1'b1;
            end
            if (wait2_rs1_lsu_wake_hit) begin
                wait2_rs1_ready <= 1'b1;
            end
            if (wait2_rs2_lsu_wake_hit) begin
                wait2_rs2_ready <= 1'b1;
            end
        end

        if (shift_wait4_to_wait3) begin
            wait3_rs1_ready <= wait4_rs1_ready_after_wb;
            wait3_rs2_ready <= wait4_rs2_ready_after_wb;
            wait3_rs1_dep_id <= wait4_rs1_dep_id;
            wait3_rs2_dep_id <= wait4_rs2_dep_id;
        end else if (capture_to_wait3) begin
            wait3_rs1_ready <= wait_capture_rs1_ready;
            wait3_rs2_ready <= wait_capture_rs2_ready;
            wait3_rs1_dep_id <= wait_capture_rs1_dep_id;
            wait3_rs2_dep_id <= wait_capture_rs2_dep_id;
        end else if (!shift_wait3_to_wait2) begin
            if (wait3_valid && commit_valid_i && commit_reg_we_i) begin
                if (!wait3_rs1_ready && (wait3_rs1_dep_id == commit_id_i)) begin
                    wait3_rs1_ready <= 1'b1;
                end
                if (!wait3_rs2_ready && (wait3_rs2_dep_id == commit_id_i)) begin
                    wait3_rs2_ready <= 1'b1;
                end
            end
            if (wait3_valid && commit2_valid_i && commit2_reg_we_i) begin
                if (!wait3_rs1_ready && (wait3_rs1_dep_id == commit2_id_i)) begin
                    wait3_rs1_ready <= 1'b1;
                end
                if (!wait3_rs2_ready && (wait3_rs2_dep_id == commit2_id_i)) begin
                    wait3_rs2_ready <= 1'b1;
                end
            end
            if (wait3_rs1_alu_wake_hit || wait3_rs1_mul_wake_hit) begin
                wait3_rs1_ready <= 1'b1;
            end
            if (wait3_rs2_alu_wake_hit || wait3_rs2_mul_wake_hit) begin
                wait3_rs2_ready <= 1'b1;
            end
            if (wait3_rs1_lsu_wake_hit) begin
                wait3_rs1_ready <= 1'b1;
            end
            if (wait3_rs2_lsu_wake_hit) begin
                wait3_rs2_ready <= 1'b1;
            end
        end

        if (capture_to_wait4) begin
            wait4_rs1_ready <= wait_capture_rs1_ready;
            wait4_rs2_ready <= wait_capture_rs2_ready;
            wait4_rs1_dep_id <= wait_capture_rs1_dep_id;
            wait4_rs2_dep_id <= wait_capture_rs2_dep_id;
        end else if (!shift_wait4_to_wait3) begin
            if (wait4_valid && commit_valid_i && commit_reg_we_i) begin
                if (!wait4_rs1_ready && (wait4_rs1_dep_id == commit_id_i)) begin
                    wait4_rs1_ready <= 1'b1;
                end
                if (!wait4_rs2_ready && (wait4_rs2_dep_id == commit_id_i)) begin
                    wait4_rs2_ready <= 1'b1;
                end
            end
            if (wait4_valid && commit2_valid_i && commit2_reg_we_i) begin
                if (!wait4_rs1_ready && (wait4_rs1_dep_id == commit2_id_i)) begin
                    wait4_rs1_ready <= 1'b1;
                end
                if (!wait4_rs2_ready && (wait4_rs2_dep_id == commit2_id_i)) begin
                    wait4_rs2_ready <= 1'b1;
                end
            end
            if (wait4_rs1_alu_wake_hit || wait4_rs1_mul_wake_hit) begin
                wait4_rs1_ready <= 1'b1;
            end
            if (wait4_rs2_alu_wake_hit || wait4_rs2_mul_wake_hit) begin
                wait4_rs2_ready <= 1'b1;
            end
            if (wait4_rs1_lsu_wake_hit) begin
                wait4_rs1_ready <= 1'b1;
            end
            if (wait4_rs2_lsu_wake_hit) begin
                wait4_rs2_ready <= 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (shift_wait2_to_wait) begin
            wait_dec_info_bus <= wait2_dec_info_bus;
            wait_dec_imm <= wait2_dec_imm;
            wait_dec_pc <= wait2_dec_pc;
            wait_inst <= wait2_inst;
`ifdef ALKAID_ENABLE_C
            wait_inst_len_2 <= wait2_inst_len_2;
`endif
            wait_reg_waddr <= wait2_reg_waddr;
            wait_reg_we <= wait2_reg_we;
            wait_commit_id <= wait2_commit_id;
            wait_rs1_re <= wait2_rs1_re;
            wait_ex_info_bus <= wait2_ex_info_bus;
            wait_is_pred_branch <= wait2_is_pred_branch;
            wait_is_pred_jalr <= wait2_is_pred_jalr;
            wait_pred_target <= wait2_pred_target;
            wait_pred_history <= wait2_pred_history;
            wait_pred_counter <= wait2_pred_counter;
        end else if (capture_to_wait) begin
            wait_dec_info_bus <= wait_capture_dec_info_bus;
            wait_dec_imm <= wait_capture_dec_imm;
            wait_dec_pc <= wait_capture_dec_pc;
            wait_inst <= wait_capture_inst;
`ifdef ALKAID_ENABLE_C
            wait_inst_len_2 <= wait_capture_inst_len_2;
`endif
            wait_reg_waddr <= wait_capture_reg_waddr;
            wait_reg_we <= wait_capture_reg_we;
            wait_commit_id <= wait_capture_commit_id;
            wait_rs1_re <= wait_capture_rs1_re;
            wait_ex_info_bus <= wait_capture_ex_info_bus;
            wait_is_pred_branch <= wait_capture_is_pred_branch;
            wait_is_pred_jalr <= wait_capture_is_pred_jalr;
            wait_pred_target <= wait_capture_pred_target;
            wait_pred_history <= wait_capture_pred_history;
            wait_pred_counter <= wait_capture_pred_counter;
        end

        if (shift_wait3_to_wait2) begin
            wait2_dec_info_bus <= wait3_dec_info_bus;
            wait2_dec_imm <= wait3_dec_imm;
            wait2_dec_pc <= wait3_dec_pc;
            wait2_inst <= wait3_inst;
`ifdef ALKAID_ENABLE_C
            wait2_inst_len_2 <= wait3_inst_len_2;
`endif
            wait2_reg_waddr <= wait3_reg_waddr;
            wait2_reg_we <= wait3_reg_we;
            wait2_commit_id <= wait3_commit_id;
            wait2_rs1_re <= wait3_rs1_re;
            wait2_ex_info_bus <= wait3_ex_info_bus;
            wait2_is_pred_branch <= wait3_is_pred_branch;
            wait2_is_pred_jalr <= wait3_is_pred_jalr;
            wait2_pred_target <= wait3_pred_target;
            wait2_pred_history <= wait3_pred_history;
            wait2_pred_counter <= wait3_pred_counter;
        end else if (capture_to_wait2) begin
            wait2_dec_info_bus <= wait_capture_dec_info_bus;
            wait2_dec_imm <= wait_capture_dec_imm;
            wait2_dec_pc <= wait_capture_dec_pc;
            wait2_inst <= wait_capture_inst;
`ifdef ALKAID_ENABLE_C
            wait2_inst_len_2 <= wait_capture_inst_len_2;
`endif
            wait2_reg_waddr <= wait_capture_reg_waddr;
            wait2_reg_we <= wait_capture_reg_we;
            wait2_commit_id <= wait_capture_commit_id;
            wait2_rs1_re <= wait_capture_rs1_re;
            wait2_ex_info_bus <= wait_capture_ex_info_bus;
            wait2_is_pred_branch <= wait_capture_is_pred_branch;
            wait2_is_pred_jalr <= wait_capture_is_pred_jalr;
            wait2_pred_target <= wait_capture_pred_target;
            wait2_pred_history <= wait_capture_pred_history;
            wait2_pred_counter <= wait_capture_pred_counter;
        end

        if (shift_wait4_to_wait3) begin
            wait3_dec_info_bus <= wait4_dec_info_bus;
            wait3_dec_imm <= wait4_dec_imm;
            wait3_dec_pc <= wait4_dec_pc;
            wait3_inst <= wait4_inst;
`ifdef ALKAID_ENABLE_C
            wait3_inst_len_2 <= wait4_inst_len_2;
`endif
            wait3_reg_waddr <= wait4_reg_waddr;
            wait3_reg_we <= wait4_reg_we;
            wait3_commit_id <= wait4_commit_id;
            wait3_rs1_re <= wait4_rs1_re;
            wait3_ex_info_bus <= wait4_ex_info_bus;
            wait3_is_pred_branch <= wait4_is_pred_branch;
            wait3_is_pred_jalr <= wait4_is_pred_jalr;
            wait3_pred_target <= wait4_pred_target;
            wait3_pred_history <= wait4_pred_history;
            wait3_pred_counter <= wait4_pred_counter;
        end else if (capture_to_wait3) begin
            wait3_dec_info_bus <= wait_capture_dec_info_bus;
            wait3_dec_imm <= wait_capture_dec_imm;
            wait3_dec_pc <= wait_capture_dec_pc;
            wait3_inst <= wait_capture_inst;
`ifdef ALKAID_ENABLE_C
            wait3_inst_len_2 <= wait_capture_inst_len_2;
`endif
            wait3_reg_waddr <= wait_capture_reg_waddr;
            wait3_reg_we <= wait_capture_reg_we;
            wait3_commit_id <= wait_capture_commit_id;
            wait3_rs1_re <= wait_capture_rs1_re;
            wait3_ex_info_bus <= wait_capture_ex_info_bus;
            wait3_is_pred_branch <= wait_capture_is_pred_branch;
            wait3_is_pred_jalr <= wait_capture_is_pred_jalr;
            wait3_pred_target <= wait_capture_pred_target;
            wait3_pred_history <= wait_capture_pred_history;
            wait3_pred_counter <= wait_capture_pred_counter;
        end

        if (capture_to_wait4) begin
            wait4_dec_info_bus <= wait_capture_dec_info_bus;
            wait4_dec_imm <= wait_capture_dec_imm;
            wait4_dec_pc <= wait_capture_dec_pc;
            wait4_inst <= wait_capture_inst;
`ifdef ALKAID_ENABLE_C
            wait4_inst_len_2 <= wait_capture_inst_len_2;
`endif
            wait4_reg_waddr <= wait_capture_reg_waddr;
            wait4_reg_we <= wait_capture_reg_we;
            wait4_commit_id <= wait_capture_commit_id;
            wait4_rs1_re <= wait_capture_rs1_re;
            wait4_ex_info_bus <= wait_capture_ex_info_bus;
            wait4_is_pred_branch <= wait_capture_is_pred_branch;
            wait4_is_pred_jalr <= wait_capture_is_pred_jalr;
            wait4_pred_target <= wait_capture_pred_target;
            wait4_pred_history <= wait_capture_pred_history;
            wait4_pred_counter <= wait_capture_pred_counter;
        end
    end

	    // 实例化dispatch_logic模块
	    dispatch_logic u_dispatch_logic (
	        .dec_info_bus_i(exec_issue_dec_info_bus),
	        .dec_imm_i     (exec_issue_dec_imm),
	        .dec_pc_i      (exec_issue_dec_pc),
	        .rs1_rdata_i   (exec_issue_rs1_rdata),
	        .mem_rs1_rdata_i(exec_issue_mem_rs1_rdata),

        // ALU信号
        .req_alu_o    (logic_req_alu),
        .alu_op_info_o(logic_alu_op_info),

        // BJP信号
        .req_bjp_o            (logic_req_bjp),
        .bjp_op_jal_o         (logic_bjp_op_jal),
        .bjp_op_beq_o         (logic_bjp_op_beq),
        .bjp_op_bne_o         (logic_bjp_op_bne),
        .bjp_op_blt_o         (logic_bjp_op_blt),
        .bjp_op_bltu_o        (logic_bjp_op_bltu),
        .bjp_op_bge_o         (logic_bjp_op_bge),
        .bjp_op_bgeu_o        (logic_bjp_op_bgeu),
        .bjp_op_jalr_o        (logic_bjp_op_jalr),
        .bjp_adder_result_o   (logic_bjp_adder_result),

        // MUL信号
        .req_mul_o      (logic_req_mul),
        .mul_op_mul_o   (logic_mul_op_mul),
        .mul_op_mulh_o  (logic_mul_op_mulh),
        .mul_op_mulhsu_o(logic_mul_op_mulhsu),
        .mul_op_mulhu_o (logic_mul_op_mulhu),

        // DIV信号
        .req_div_o    (logic_req_div),
        .div_op_div_o (logic_div_op_div),
        .div_op_divu_o(logic_div_op_divu),
        .div_op_rem_o (logic_div_op_rem),
        .div_op_remu_o(logic_div_op_remu),
        .div_op_word_o(logic_div_op_word),

        // CSR信号
        .req_csr_o  (logic_req_csr),
        .csr_csrrw_o(logic_csr_csrrw),
        .csr_csrrs_o(logic_csr_csrrs),
        .csr_csrrc_o(logic_csr_csrrc),

        // MEM信号
        .req_mem_o     (logic_req_mem),
        .mem_op_lb_o   (logic_mem_op_lb),
        .mem_op_lh_o   (logic_mem_op_lh),
        .mem_op_lw_o   (logic_mem_op_lw),
        .mem_op_lbu_o  (logic_mem_op_lbu),
        .mem_op_lhu_o  (logic_mem_op_lhu),
        .mem_op_lwu_o  (logic_mem_op_lwu),
        .mem_op_ld_o   (logic_mem_op_ld),
        .mem_op_load_o (logic_mem_op_load),
        .mem_op_store_o(logic_mem_op_store),
        .mem_op_sb_o   (logic_mem_op_sb),
        .mem_op_sh_o   (logic_mem_op_sh),
        .mem_op_sw_o   (logic_mem_op_sw),
        .mem_op_sd_o   (logic_mem_op_sd),
        .mem_op_amo_o  (logic_mem_op_amo),
        .mem_amo_op_o  (logic_mem_amo_op),
        .mem_op_amo_d_o(logic_mem_op_amo_d),
        .mem_addr_o    (logic_mem_addr),
        .mem_wmask_o   (logic_mem_wmask),
        .misaligned_load_o(logic_mem_misaligned_load),
        .misaligned_store_o(logic_mem_misaligned_store),

        // SYS信号
        .sys_op_nop_o   (logic_sys_op_nop),
        .sys_op_mret_o  (logic_sys_op_mret),
        .sys_op_ecall_o (logic_sys_op_ecall),
        .sys_op_ebreak_o(logic_sys_op_ebreak),
        .sys_op_fence_o (logic_sys_op_fence),
	        .sys_op_dret_o  (logic_sys_op_dret)
	    );

    generate
        if (ENABLE_SUPERSCALAR) begin : gen_lane1_dispatch_decoders
	    dispatch_logic u_dp_lane1_dispatch_logic (
	        .dec_info_bus_i(dp_issue1_dec_info_bus),
	        .dec_imm_i     (dp_issue1_dec_imm),
	        .dec_pc_i      (dp_issue1_pc),
	        .rs1_rdata_i   (dp_issue1_src1_data),
	        .mem_rs1_rdata_i(dp_issue1_src1_data[`BUS_ADDR_WIDTH-1:0]),

	        .req_alu_o     (dp_lane1_logic_req_alu),
	        .alu_op_info_o (dp_lane1_logic_alu_op_info),

	        .req_bjp_o            (dp_lane1_logic_req_bjp),
	        .bjp_op_jal_o         (dp_lane1_logic_bjp_op_jal),
	        .bjp_op_beq_o         (dp_lane1_logic_bjp_op_beq),
	        .bjp_op_bne_o         (dp_lane1_logic_bjp_op_bne),
	        .bjp_op_blt_o         (dp_lane1_logic_bjp_op_blt),
	        .bjp_op_bltu_o        (dp_lane1_logic_bjp_op_bltu),
	        .bjp_op_bge_o         (dp_lane1_logic_bjp_op_bge),
	        .bjp_op_bgeu_o        (dp_lane1_logic_bjp_op_bgeu),
	        .bjp_op_jalr_o        (dp_lane1_logic_bjp_op_jalr),
	        .bjp_adder_result_o   (dp_lane1_logic_bjp_adder_result),

	        .req_mul_o      (dp_lane1_logic_req_mul),
	        .mul_op_mul_o   (dp_lane1_logic_mul_op_mul),
	        .mul_op_mulh_o  (dp_lane1_logic_mul_op_mulh),
	        .mul_op_mulhsu_o(dp_lane1_logic_mul_op_mulhsu),
	        .mul_op_mulhu_o (dp_lane1_logic_mul_op_mulhu),

	        .req_div_o    (dp_lane1_logic_req_div),
	        .div_op_div_o (dp_lane1_logic_div_op_div),
	        .div_op_divu_o(dp_lane1_logic_div_op_divu),
	        .div_op_rem_o (dp_lane1_logic_div_op_rem),
	        .div_op_remu_o(dp_lane1_logic_div_op_remu),
	        .div_op_word_o(dp_lane1_logic_div_op_word),

	        .req_csr_o  (dp_lane1_logic_req_csr),
	        .csr_csrrw_o(dp_lane1_logic_csr_csrrw),
	        .csr_csrrs_o(dp_lane1_logic_csr_csrrs),
	        .csr_csrrc_o(dp_lane1_logic_csr_csrrc),

	        .req_mem_o     (dp_lane1_logic_req_mem),
	        .mem_op_lb_o   (dp_lane1_logic_mem_op_lb),
	        .mem_op_lh_o   (dp_lane1_logic_mem_op_lh),
	        .mem_op_lw_o   (dp_lane1_logic_mem_op_lw),
	        .mem_op_lbu_o  (dp_lane1_logic_mem_op_lbu),
	        .mem_op_lhu_o  (dp_lane1_logic_mem_op_lhu),
	        .mem_op_lwu_o  (dp_lane1_logic_mem_op_lwu),
	        .mem_op_ld_o   (dp_lane1_logic_mem_op_ld),
	        .mem_op_load_o (dp_lane1_logic_mem_op_load),
	        .mem_op_store_o(dp_lane1_logic_mem_op_store),
	        .mem_op_sb_o   (dp_lane1_logic_mem_op_sb),
	        .mem_op_sh_o   (dp_lane1_logic_mem_op_sh),
	        .mem_op_sw_o   (dp_lane1_logic_mem_op_sw),
	        .mem_op_sd_o   (dp_lane1_logic_mem_op_sd),
	        .mem_op_amo_o  (dp_lane1_logic_mem_op_amo),
	        .mem_amo_op_o  (dp_lane1_logic_mem_amo_op),
	        .mem_op_amo_d_o(dp_lane1_logic_mem_op_amo_d),
	        .mem_addr_o    (dp_lane1_logic_mem_addr),
	        .mem_wmask_o   (dp_lane1_logic_mem_wmask),
	        .misaligned_load_o(dp_lane1_logic_mem_misaligned_load),
	        .misaligned_store_o(dp_lane1_logic_mem_misaligned_store),

	        .sys_op_nop_o   (dp_lane1_logic_sys_op_nop),
	        .sys_op_mret_o  (dp_lane1_logic_sys_op_mret),
	        .sys_op_ecall_o (dp_lane1_logic_sys_op_ecall),
	        .sys_op_ebreak_o(dp_lane1_logic_sys_op_ebreak),
	        .sys_op_fence_o (dp_lane1_logic_sys_op_fence),
	        .sys_op_dret_o  (dp_lane1_logic_sys_op_dret)
	    );

	    dispatch_logic u_lane1_dispatch_logic (
	        .dec_info_bus_i(lane1_dec_info_bus_i),
	        .dec_imm_i     (lane1_dec_imm_i),
	        .dec_pc_i      (lane1_dec_pc_i),
        .rs1_rdata_i   (lane1_rs1_rdata_i),
        .mem_rs1_rdata_i(lane1_rs1_rdata_i[`BUS_ADDR_WIDTH-1:0]),

        .req_alu_o     (lane1_logic_req_alu),
        .alu_op_info_o (lane1_logic_alu_op_info),

        .req_bjp_o            (lane1_logic_req_bjp),
        .bjp_op_jal_o         (lane1_logic_bjp_op_jal),
        .bjp_op_beq_o         (lane1_logic_bjp_op_beq),
        .bjp_op_bne_o         (lane1_logic_bjp_op_bne),
        .bjp_op_blt_o         (lane1_logic_bjp_op_blt),
        .bjp_op_bltu_o        (lane1_logic_bjp_op_bltu),
        .bjp_op_bge_o         (lane1_logic_bjp_op_bge),
        .bjp_op_bgeu_o        (lane1_logic_bjp_op_bgeu),
        .bjp_op_jalr_o        (lane1_logic_bjp_op_jalr),
        .bjp_adder_result_o   (lane1_logic_bjp_adder_result),

        .req_mul_o      (lane1_logic_req_mul),
        .mul_op_mul_o   (lane1_logic_mul_op_mul),
        .mul_op_mulh_o  (lane1_logic_mul_op_mulh),
        .mul_op_mulhsu_o(lane1_logic_mul_op_mulhsu),
        .mul_op_mulhu_o (lane1_logic_mul_op_mulhu),

        .req_div_o    (lane1_logic_req_div),
        .div_op_div_o (lane1_logic_div_op_div),
        .div_op_divu_o(lane1_logic_div_op_divu),
        .div_op_rem_o (lane1_logic_div_op_rem),
        .div_op_remu_o(lane1_logic_div_op_remu),
        .div_op_word_o(lane1_logic_div_op_word),

        .req_csr_o  (lane1_logic_req_csr),
        .csr_csrrw_o(lane1_logic_csr_csrrw),
        .csr_csrrs_o(lane1_logic_csr_csrrs),
        .csr_csrrc_o(lane1_logic_csr_csrrc),

        .req_mem_o     (lane1_logic_req_mem),
        .mem_op_lb_o   (lane1_logic_mem_op_lb),
        .mem_op_lh_o   (lane1_logic_mem_op_lh),
        .mem_op_lw_o   (lane1_logic_mem_op_lw),
        .mem_op_lbu_o  (lane1_logic_mem_op_lbu),
        .mem_op_lhu_o  (lane1_logic_mem_op_lhu),
        .mem_op_lwu_o  (lane1_logic_mem_op_lwu),
        .mem_op_ld_o   (lane1_logic_mem_op_ld),
        .mem_op_load_o (lane1_logic_mem_op_load),
        .mem_op_store_o(lane1_logic_mem_op_store),
        .mem_op_sb_o   (lane1_logic_mem_op_sb),
        .mem_op_sh_o   (lane1_logic_mem_op_sh),
        .mem_op_sw_o   (lane1_logic_mem_op_sw),
        .mem_op_sd_o   (lane1_logic_mem_op_sd),
        .mem_op_amo_o  (lane1_logic_mem_op_amo),
        .mem_amo_op_o  (lane1_logic_mem_amo_op),
        .mem_op_amo_d_o(lane1_logic_mem_op_amo_d),
        .mem_addr_o    (lane1_logic_mem_addr),
        .mem_wmask_o   (lane1_logic_mem_wmask),
        .misaligned_load_o(lane1_logic_mem_misaligned_load),
        .misaligned_store_o(lane1_logic_mem_misaligned_store),

        .sys_op_nop_o   (lane1_logic_sys_op_nop),
        .sys_op_mret_o  (lane1_logic_sys_op_mret),
        .sys_op_ecall_o (lane1_logic_sys_op_ecall),
        .sys_op_ebreak_o(lane1_logic_sys_op_ebreak),
        .sys_op_fence_o (lane1_logic_sys_op_fence),
	        .sys_op_dret_o  (lane1_logic_sys_op_dret)
	    );
        end else begin : gen_no_lane1_dispatch_decoders
            assign dp_lane1_logic_req_alu = 1'b0;
            assign dp_lane1_logic_alu_op_info = '0;
            assign dp_lane1_logic_req_bjp = 1'b0;
            assign dp_lane1_logic_bjp_op_jal = 1'b0;
            assign dp_lane1_logic_bjp_op_beq = 1'b0;
            assign dp_lane1_logic_bjp_op_bne = 1'b0;
            assign dp_lane1_logic_bjp_op_blt = 1'b0;
            assign dp_lane1_logic_bjp_op_bltu = 1'b0;
            assign dp_lane1_logic_bjp_op_bge = 1'b0;
            assign dp_lane1_logic_bjp_op_bgeu = 1'b0;
            assign dp_lane1_logic_bjp_op_jalr = 1'b0;
            assign dp_lane1_logic_bjp_adder_result = '0;
            assign dp_lane1_logic_req_mul = 1'b0;
            assign dp_lane1_logic_mul_op_mul = 1'b0;
            assign dp_lane1_logic_mul_op_mulh = 1'b0;
            assign dp_lane1_logic_mul_op_mulhsu = 1'b0;
            assign dp_lane1_logic_mul_op_mulhu = 1'b0;
            assign dp_lane1_logic_req_div = 1'b0;
            assign dp_lane1_logic_div_op_div = 1'b0;
            assign dp_lane1_logic_div_op_divu = 1'b0;
            assign dp_lane1_logic_div_op_rem = 1'b0;
            assign dp_lane1_logic_div_op_remu = 1'b0;
            assign dp_lane1_logic_div_op_word = 1'b0;
            assign dp_lane1_logic_req_csr = 1'b0;
            assign dp_lane1_logic_csr_csrrw = 1'b0;
            assign dp_lane1_logic_csr_csrrs = 1'b0;
            assign dp_lane1_logic_csr_csrrc = 1'b0;
            assign dp_lane1_logic_req_mem = 1'b0;
            assign dp_lane1_logic_mem_op_lb = 1'b0;
            assign dp_lane1_logic_mem_op_lh = 1'b0;
            assign dp_lane1_logic_mem_op_lw = 1'b0;
            assign dp_lane1_logic_mem_op_lbu = 1'b0;
            assign dp_lane1_logic_mem_op_lhu = 1'b0;
            assign dp_lane1_logic_mem_op_lwu = 1'b0;
            assign dp_lane1_logic_mem_op_ld = 1'b0;
            assign dp_lane1_logic_mem_op_load = 1'b0;
            assign dp_lane1_logic_mem_op_store = 1'b0;
            assign dp_lane1_logic_mem_op_sb = 1'b0;
            assign dp_lane1_logic_mem_op_sh = 1'b0;
            assign dp_lane1_logic_mem_op_sw = 1'b0;
            assign dp_lane1_logic_mem_op_sd = 1'b0;
            assign dp_lane1_logic_mem_op_amo = 1'b0;
            assign dp_lane1_logic_mem_amo_op = '0;
            assign dp_lane1_logic_mem_op_amo_d = 1'b0;
            assign dp_lane1_logic_mem_addr = '0;
            assign dp_lane1_logic_mem_wmask = '0;
            assign dp_lane1_logic_mem_misaligned_load = 1'b0;
            assign dp_lane1_logic_mem_misaligned_store = 1'b0;
            assign dp_lane1_logic_sys_op_nop = 1'b0;
            assign dp_lane1_logic_sys_op_mret = 1'b0;
            assign dp_lane1_logic_sys_op_ecall = 1'b0;
            assign dp_lane1_logic_sys_op_ebreak = 1'b0;
            assign dp_lane1_logic_sys_op_fence = 1'b0;
            assign dp_lane1_logic_sys_op_dret = 1'b0;

            assign lane1_logic_req_alu = 1'b0;
            assign lane1_logic_alu_op_info = '0;
            assign lane1_logic_req_bjp = 1'b0;
            assign lane1_logic_bjp_op_jal = 1'b0;
            assign lane1_logic_bjp_op_beq = 1'b0;
            assign lane1_logic_bjp_op_bne = 1'b0;
            assign lane1_logic_bjp_op_blt = 1'b0;
            assign lane1_logic_bjp_op_bltu = 1'b0;
            assign lane1_logic_bjp_op_bge = 1'b0;
            assign lane1_logic_bjp_op_bgeu = 1'b0;
            assign lane1_logic_bjp_op_jalr = 1'b0;
            assign lane1_logic_bjp_adder_result = '0;
            assign lane1_logic_req_mul = 1'b0;
            assign lane1_logic_mul_op_mul = 1'b0;
            assign lane1_logic_mul_op_mulh = 1'b0;
            assign lane1_logic_mul_op_mulhsu = 1'b0;
            assign lane1_logic_mul_op_mulhu = 1'b0;
            assign lane1_logic_req_div = 1'b0;
            assign lane1_logic_div_op_div = 1'b0;
            assign lane1_logic_div_op_divu = 1'b0;
            assign lane1_logic_div_op_rem = 1'b0;
            assign lane1_logic_div_op_remu = 1'b0;
            assign lane1_logic_div_op_word = 1'b0;
            assign lane1_logic_req_csr = 1'b0;
            assign lane1_logic_csr_csrrw = 1'b0;
            assign lane1_logic_csr_csrrs = 1'b0;
            assign lane1_logic_csr_csrrc = 1'b0;
            assign lane1_logic_req_mem = 1'b0;
            assign lane1_logic_mem_op_lb = 1'b0;
            assign lane1_logic_mem_op_lh = 1'b0;
            assign lane1_logic_mem_op_lw = 1'b0;
            assign lane1_logic_mem_op_lbu = 1'b0;
            assign lane1_logic_mem_op_lhu = 1'b0;
            assign lane1_logic_mem_op_lwu = 1'b0;
            assign lane1_logic_mem_op_ld = 1'b0;
            assign lane1_logic_mem_op_load = 1'b0;
            assign lane1_logic_mem_op_store = 1'b0;
            assign lane1_logic_mem_op_sb = 1'b0;
            assign lane1_logic_mem_op_sh = 1'b0;
            assign lane1_logic_mem_op_sw = 1'b0;
            assign lane1_logic_mem_op_sd = 1'b0;
            assign lane1_logic_mem_op_amo = 1'b0;
            assign lane1_logic_mem_amo_op = '0;
            assign lane1_logic_mem_op_amo_d = 1'b0;
            assign lane1_logic_mem_addr = '0;
            assign lane1_logic_mem_wmask = '0;
            assign lane1_logic_mem_misaligned_load = 1'b0;
            assign lane1_logic_mem_misaligned_store = 1'b0;
            assign lane1_logic_sys_op_nop = 1'b0;
            assign lane1_logic_sys_op_mret = 1'b0;
            assign lane1_logic_sys_op_ecall = 1'b0;
            assign lane1_logic_sys_op_ebreak = 1'b0;
            assign lane1_logic_sys_op_fence = 1'b0;
            assign lane1_logic_sys_op_dret = 1'b0;
        end
    endgenerate

	    dispatch_logic u_current_side_dispatch_logic (
	        .dec_info_bus_i(dec_info_bus_i),
	        .dec_imm_i     (dec_imm_i),
	        .dec_pc_i      (dec_pc_i),
	        .rs1_rdata_i   (rs1_rdata_i),
		        .mem_rs1_rdata_i(current_rs1_mem_addr_data),

	        .req_alu_o     (current_side_logic_req_alu),
	        .alu_op_info_o (current_side_logic_alu_op_info),

	        .req_bjp_o            (current_side_logic_req_bjp),
	        .bjp_op_jal_o         (current_side_logic_bjp_op_jal),
	        .bjp_op_beq_o         (current_side_logic_bjp_op_beq),
	        .bjp_op_bne_o         (current_side_logic_bjp_op_bne),
	        .bjp_op_blt_o         (current_side_logic_bjp_op_blt),
	        .bjp_op_bltu_o        (current_side_logic_bjp_op_bltu),
	        .bjp_op_bge_o         (current_side_logic_bjp_op_bge),
	        .bjp_op_bgeu_o        (current_side_logic_bjp_op_bgeu),
	        .bjp_op_jalr_o        (current_side_logic_bjp_op_jalr),
	        .bjp_adder_result_o   (current_side_logic_bjp_adder_result),

	        .req_mul_o      (current_side_logic_req_mul),
	        .mul_op_mul_o   (current_side_logic_mul_op_mul),
	        .mul_op_mulh_o  (current_side_logic_mul_op_mulh),
	        .mul_op_mulhsu_o(current_side_logic_mul_op_mulhsu),
	        .mul_op_mulhu_o (current_side_logic_mul_op_mulhu),

	        .req_div_o    (current_side_logic_req_div),
	        .div_op_div_o (current_side_logic_div_op_div),
	        .div_op_divu_o(current_side_logic_div_op_divu),
	        .div_op_rem_o (current_side_logic_div_op_rem),
	        .div_op_remu_o(current_side_logic_div_op_remu),
	        .div_op_word_o(current_side_logic_div_op_word),

	        .req_csr_o  (current_side_logic_req_csr),
	        .csr_csrrw_o(current_side_logic_csr_csrrw),
	        .csr_csrrs_o(current_side_logic_csr_csrrs),
	        .csr_csrrc_o(current_side_logic_csr_csrrc),

	        .req_mem_o     (current_side_logic_req_mem),
	        .mem_op_lb_o   (current_side_logic_mem_op_lb),
	        .mem_op_lh_o   (current_side_logic_mem_op_lh),
	        .mem_op_lw_o   (current_side_logic_mem_op_lw),
	        .mem_op_lbu_o  (current_side_logic_mem_op_lbu),
	        .mem_op_lhu_o  (current_side_logic_mem_op_lhu),
	        .mem_op_lwu_o  (current_side_logic_mem_op_lwu),
	        .mem_op_ld_o   (current_side_logic_mem_op_ld),
	        .mem_op_load_o (current_side_logic_mem_op_load),
	        .mem_op_store_o(current_side_logic_mem_op_store),
	        .mem_op_sb_o   (current_side_logic_mem_op_sb),
	        .mem_op_sh_o   (current_side_logic_mem_op_sh),
	        .mem_op_sw_o   (current_side_logic_mem_op_sw),
	        .mem_op_sd_o   (current_side_logic_mem_op_sd),
	        .mem_op_amo_o  (current_side_logic_mem_op_amo),
	        .mem_amo_op_o  (current_side_logic_mem_amo_op),
	        .mem_op_amo_d_o(current_side_logic_mem_op_amo_d),
	        .mem_addr_o    (current_side_logic_mem_addr),
	        .mem_wmask_o   (current_side_logic_mem_wmask),
	        .misaligned_load_o(current_side_logic_mem_misaligned_load),
	        .misaligned_store_o(current_side_logic_mem_misaligned_store),

	        .sys_op_nop_o   (current_side_logic_sys_op_nop),
	        .sys_op_mret_o  (current_side_logic_sys_op_mret),
	        .sys_op_ecall_o (current_side_logic_sys_op_ecall),
	        .sys_op_ebreak_o(current_side_logic_sys_op_ebreak),
	        .sys_op_fence_o (current_side_logic_sys_op_fence),
	        .sys_op_dret_o  (current_side_logic_sys_op_dret)
	    );



	    // 实例化dispatch_pipe模块
	    dispatch_pipe u_dispatch_pipe (
	        .clk         (clk),
	        .rst_n       (rst_n),
	        .stall_flag_i(dispatch_pipe_stall_flag),

	        .inst_valid_i(exec_issue_inst_valid),
	        .inst_addr_i (exec_issue_dec_pc),
	        .inst_i      (exec_issue_inst),
	        .inst_len_2_i(exec_issue_inst_len_2),
	        .commit_id_i (exec_issue_commit_id),

        // 额外的IDU信号输入
	        .reg_we_i        (exec_issue_reg_we),
	        .reg_waddr_i     (exec_issue_reg_waddr),
	        .csr_we_i        (exec_issue_csr_we),
        // 寄存rs1/rs2数据
	        .rs1_rdata_i     (exec_issue_rs1_rdata),
	        .rs2_rdata_i     (exec_issue_rs2_rdata),
	        .is_pred_branch_i(exec_issue_pred_branch),
		        .is_pred_jalr_i  (exec_issue_pred_jalr),
		        .pred_target_i   (exec_issue_pred_target),
		        .pred_history_i  (exec_issue_pred_history),
		        .pred_counter_i  (exec_issue_pred_counter),
	        // 非法指令信号输入
	        .illegal_inst_i  (exec_issue_illegal_inst),

        // ALU信号输入
	        .req_alu_i     (logic_req_alu || exec_issue_load_forward),
		        .alu_op1_i     (exec_issue_load_forward ?
		                         dp_issue0_load_forward_data :
		                         exec_issue_alu_op1_fast),
		        .alu_op2_i     (exec_issue_load_forward ?
		                         `ZeroWord : exec_issue_alu_op2_fast),
		        .alu_op_info_i (exec_issue_load_forward ?
		                         load_forward_alu_op_info :
		                         logic_alu_op_info),
	        .bypass_src_op1_i(exec_issue_bypass_src_op1),
	        .bypass_src_op2_i(exec_issue_bypass_src_op2),
	        .bypass_bank_op1_i(exec_issue_bypass_bank_op1),
	        .bypass_bank_op2_i(exec_issue_bypass_bank_op2),
	        .alu_result_bank_i(exec_issue_alu_result_bank),

        // BJP信号输入
        .req_bjp_i            (logic_req_bjp),
        .bjp_op_jal_i         (logic_bjp_op_jal),
        .bjp_op_beq_i         (logic_bjp_op_beq),
        .bjp_op_bne_i         (logic_bjp_op_bne),
        .bjp_op_blt_i         (logic_bjp_op_blt),
        .bjp_op_bltu_i        (logic_bjp_op_bltu),
        .bjp_op_bge_i         (logic_bjp_op_bge),
        .bjp_op_bgeu_i        (logic_bjp_op_bgeu),
        .bjp_op_jalr_i        (logic_bjp_op_jalr),
        .bjp_adder_result_i   (logic_bjp_adder_result),

        // MUL信号输入
        .req_mul_i      (logic_req_mul),
        .mul_op_mul_i   (logic_mul_op_mul),
        .mul_op_mulh_i  (logic_mul_op_mulh),
        .mul_op_mulhsu_i(logic_mul_op_mulhsu),
        .mul_op_mulhu_i (logic_mul_op_mulhu),

        // DIV信号输入
        .req_div_i    (logic_req_div),
        .div_op_div_i (logic_div_op_div),
        .div_op_divu_i(logic_div_op_divu),
        .div_op_rem_i (logic_div_op_rem),
        .div_op_remu_i(logic_div_op_remu),
        .div_op_word_i(logic_div_op_word),

        // CSR信号输入
        .req_csr_i  (logic_req_csr),
        .csr_csrrw_i(logic_csr_csrrw),
        .csr_csrrs_i(logic_csr_csrrs),
        .csr_csrrc_i(logic_csr_csrrc),

	        // MEM信号输入
	        .req_mem_i     (logic_req_mem && !exec_issue_load_forward),
        .mem_op_lb_i   (logic_mem_op_lb),
        .mem_op_lh_i   (logic_mem_op_lh),
        .mem_op_lw_i   (logic_mem_op_lw),
        .mem_op_lbu_i  (logic_mem_op_lbu),
        .mem_op_lhu_i  (logic_mem_op_lhu),
        .mem_op_lwu_i  (logic_mem_op_lwu),
        .mem_op_ld_i   (logic_mem_op_ld),
        .mem_op_load_i (logic_mem_op_load),
        .mem_op_store_i(logic_mem_op_store),
        .mem_op_sb_i   (logic_mem_op_sb),
        .mem_op_sh_i   (logic_mem_op_sh),
        .mem_op_sw_i   (logic_mem_op_sw),
        .mem_op_sd_i   (logic_mem_op_sd),
        .mem_op_amo_i  (logic_mem_op_amo),
        .mem_amo_op_i  (logic_mem_amo_op),
        .mem_op_amo_d_i(logic_mem_op_amo_d),
	        .mem_addr_i    (logic_mem_addr),
        .mem_wmask_i   (logic_mem_wmask),
        .mem_misaligned_load_i(logic_mem_misaligned_load),
        .mem_misaligned_store_i(logic_mem_misaligned_store),

        // SYS信号输入
        .sys_op_nop_i   (logic_sys_op_nop),
        .sys_op_mret_i  (logic_sys_op_mret),
        .sys_op_ecall_i (logic_sys_op_ecall),
        .sys_op_ebreak_i(logic_sys_op_ebreak),
        .sys_op_fence_i (logic_sys_op_fence),
        .sys_op_dret_i  (logic_sys_op_dret),

        // 指令地址和ID输出
        .inst_addr_o   (pipe_inst_addr_o),
        .inst_o        (pipe_inst_o),
        .inst_len_2_o  (pipe_inst_len_2_o),
        .commit_id_o   (commit_id_o),
        .inst_valid_o  (pipe_inst_valid_o),
        // 额外的IDU信号输出
        .reg_we_o      (pipe_reg_we_o),
        .reg_waddr_o   (pipe_reg_waddr_o),
        .csr_we_o      (pipe_csr_we_o),
        // 寄存rs1/rs2数据
        .rs1_rdata_o   (pipe_rs1_rdata_o),

        // ALU信号输出
        .req_alu_o     (req_alu_o),
        .alu_op1_o     (alu_op1_o),
        .alu_op2_o     (alu_op2_o),
        .alu_op_info_o (alu_op_info_o),
        .bypass_src_op1_o(bypass_src_op1_o),
        .bypass_src_op2_o(bypass_src_op2_o),
        .bypass_bank_op1_o(bypass_bank_op1_o),
        .bypass_bank_op2_o(bypass_bank_op2_o),
        .alu_result_bank_o(alu_result_bank_o),
        // BJP信号输出
        .req_bjp_o            (req_bjp_o),
        .bjp_op_jal_o         (bjp_op_jal_o),
        .bjp_op_beq_o         (bjp_op_beq_o),
        .bjp_op_bne_o         (bjp_op_bne_o),
        .bjp_op_blt_o         (bjp_op_blt_o),
        .bjp_op_bltu_o        (bjp_op_bltu_o),
        .bjp_op_bge_o         (bjp_op_bge_o),
        .bjp_op_bgeu_o        (bjp_op_bgeu_o),
        .bjp_op_jalr_o        (bjp_op_jalr_o),
        .bjp_adder_result_o   (bjp_adder_result_o),

        // MUL信号输出
        .req_mul_o      (req_mul_o),
        .mul_op1_o      (mul_op1_o),
        .mul_op2_o      (mul_op2_o),
        .mul_op_mul_o   (mul_op_mul_o),
        .mul_op_mulh_o  (mul_op_mulh_o),
        .mul_op_mulhsu_o(mul_op_mulhsu_o),
        .mul_op_mulhu_o (mul_op_mulhu_o),

        // DIV信号输出
        .req_div_o    (req_div_o),
        .div_op1_o    (div_op1_o),
        .div_op2_o    (div_op2_o),
        .div_op_div_o (div_op_div_o),
        .div_op_divu_o(div_op_divu_o),
        .div_op_rem_o (div_op_rem_o),
        .div_op_remu_o(div_op_remu_o),
        .div_op_word_o(div_op_word_o),

        // 删除原有的MULDIV信号输出

        // CSR信号输出
        .req_csr_o  (req_csr_o),
        .csr_addr_o (csr_addr_o),
        .csr_op1_o  (csr_op1_o),
        .csr_csrrw_o(csr_csrrw_o),
        .csr_csrrs_o(csr_csrrs_o),
        .csr_csrrc_o(csr_csrrc_o),

        // MEM信号输出
        .req_mem_o     (req_mem_o),
        .mem_op_lb_o   (mem_op_lb_o),
        .mem_op_lh_o   (mem_op_lh_o),
        .mem_op_lw_o   (mem_op_lw_o),
        .mem_op_lbu_o  (mem_op_lbu_o),
        .mem_op_lhu_o  (mem_op_lhu_o),
        .mem_op_lwu_o  (mem_op_lwu_o),
        .mem_op_ld_o   (mem_op_ld_o),
        .mem_op_load_o (mem_op_load_o),
        .mem_op_store_o(mem_op_store_o),
        .mem_op_sb_o   (mem_op_sb_o),
        .mem_op_sh_o   (mem_op_sh_o),
        .mem_op_sw_o   (mem_op_sw_o),
        .mem_op_sd_o   (mem_op_sd_o),
        .mem_op_amo_o  (mem_op_amo_o),
        .mem_amo_op_o  (mem_amo_op_o),
        .mem_op_amo_d_o(mem_op_amo_d_o),
        .mem_addr_o    (mem_addr_o),
        .mem_wdata_o   (mem_wdata_o),
        .mem_wmask_o   (mem_wmask_o),
        .mem_misaligned_load_o(mem_misaligned_load_o),
        .mem_misaligned_store_o(mem_misaligned_store_o),

        // SYS信号输出
        .sys_op_nop_o      (sys_op_nop_o),
        .sys_op_mret_o     (sys_op_mret_o),
        .sys_op_ecall_o    (sys_op_ecall_o),
        .sys_op_ebreak_o   (sys_op_ebreak_o),
        .sys_op_fence_o    (sys_op_fence_o),
        .sys_op_dret_o     (sys_op_dret_o),
        .is_pred_branch_o  (is_pred_branch_o),    // 连接预测分支信号输出
        .is_pred_jalr_o    (is_pred_jalr_o),
	        .pred_target_o     (pred_target_o),
	        .pred_history_o    (pred_history_o),
	        .pred_counter_o    (pred_counter_o),
	        .illegal_inst_o    (illegal_inst_o)       // 非法指令信号输出
    );

endmodule
