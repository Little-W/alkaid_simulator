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
module dispatch (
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

    // CLINT中断断言 - 用于HDU回滚弹出
    input wire int_assert_i,

    // 写回阶段提交信号 - 用于HDU
    input wire                        commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire                        commit_reg_we_i,
    input wire [   `REG_ADDR_WIDTH-1:0] commit_reg_waddr_i,
    input wire [   `REG_DATA_WIDTH-1:0] commit_reg_wdata_i,

    // EXU-local bypass release tags. Operand data stays inside EXU bypass banks.
    input wire                        exu_alu_bypass_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_alu_bypass_commit_id_i,
    input wire                        exu_alu_bypass_bank_i,
    input wire [ `REG_DATA_WIDTH-1:0] exu_alu_bypass_data_i,
    input wire                        exu_lsu_bypass_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_lsu_bypass_commit_id_i,
    input wire                        exu_lsu_bypass_bank_i,
    input wire [`BUS_ADDR_WIDTH-1:0]  exu_lsu_bypass_data_i,
    input wire                        exu_mul_bypass_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_mul_bypass_commit_id_i,
    input wire                        exu_mul_bypass_bank_i,
    // HDU输出信号
    output wire                        hazard_stall_o,
    output wire                        long_inst_atom_lock_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire                        wb_alloc_valid_o,
    output wire [ `REG_ADDR_WIDTH-1:0] wb_alloc_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_alloc_commit_id_o,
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
    output wire                        mem_op_lr_o,
    output wire                        mem_op_sc_o,
    output wire                        mem_op_amoswap_o,
    output wire                        mem_op_amoadd_o,
    output wire                        mem_op_amoxor_o,
    output wire                        mem_op_amoand_o,
    output wire                        mem_op_amoor_o,
    output wire                        mem_op_amomin_o,
    output wire                        mem_op_amomax_o,
    output wire                        mem_op_amominu_o,
    output wire                        mem_op_amomaxu_o,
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

    // 非法指令信号输出
    output wire illegal_inst_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire                         bypass_bank_op1_o,
    output wire                         bypass_bank_op2_o,
    output wire alu_result_bank_o
);

    // 内部连线，用于连接dispatch_logic和dispatch_pipe

    wire [`COMMIT_ID_WIDTH-1:0] hdu_long_inst_id;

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
    wire                        logic_mem_op_lr;
    wire                        logic_mem_op_sc;
    wire                        logic_mem_op_amoswap;
    wire                        logic_mem_op_amoadd;
    wire                        logic_mem_op_amoxor;
    wire                        logic_mem_op_amoand;
    wire                        logic_mem_op_amoor;
    wire                        logic_mem_op_amomin;
    wire                        logic_mem_op_amomax;
    wire                        logic_mem_op_amominu;
    wire                        logic_mem_op_amomaxu;
    wire                        logic_mem_op_amo_d;
    wire [`BUS_ADDR_WIDTH-1:0]  logic_mem_addr;
    wire [(`BUS_DATA_WIDTH/8)-1:0] logic_mem_wmask;
    wire                        logic_mem_misaligned_load;
    wire                        logic_mem_misaligned_store;

    wire                        logic_sys_op_nop;
    wire                        logic_sys_op_mret;
    wire                        logic_sys_op_ecall;
    wire                        logic_sys_op_ebreak;
    wire                        logic_sys_op_fence;
    wire                        logic_sys_op_dret;

    wire hdu_inst_we_en;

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
    reg wait_rs1_re;
    reg [`EX_INFO_BUS_WIDTH-1:0] wait_ex_info_bus;
    reg wait_rs1_ready;
    reg wait_rs2_ready;
    reg [`COMMIT_ID_WIDTH-1:0] wait_rs1_dep_id;
    reg [`COMMIT_ID_WIDTH-1:0] wait_rs2_dep_id;
    reg preserve_wait_on_flush;
    reg hdu_flush_rollback;

    wire [`DECINFO_GRP_WIDTH-1:0] current_grp = dec_info_bus_i[`DECINFO_GRP_BUS];
    wire current_inst_valid = inst_valid_i && ((current_grp != `DECINFO_GRP_NONE) || illegal_inst_i);
    wire current_is_mem_inst = (current_grp == `DECINFO_GRP_MEM);
    wire current_is_bjp_inst = (current_grp == `DECINFO_GRP_BJP);
    wire current_is_load = current_is_mem_inst && dec_info_bus_i[`DECINFO_MEM_OP_LOAD];
    wire current_is_store = current_is_mem_inst && dec_info_bus_i[`DECINFO_MEM_OP_STORE];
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

    wire [`DECINFO_GRP_WIDTH-1:0] wait_grp = wait_dec_info_bus[`DECINFO_GRP_BUS];
    wire wait_is_mem_inst = (wait_grp == `DECINFO_GRP_MEM);
    wire wait_is_load = wait_is_mem_inst && wait_dec_info_bus[`DECINFO_MEM_OP_LOAD];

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
    wire [`COMMIT_ID_WIDTH-1:0] hdu_rs1_dep_id;
    wire [`COMMIT_ID_WIDTH-1:0] hdu_rs2_dep_id;
    wire [`BYPASS_SRC_WIDTH-1:0] hdu_bypass_src_op1;
    wire [`BYPASS_SRC_WIDTH-1:0] hdu_bypass_src_op2;
    wire hdu_bypass_bank_op1;
    wire hdu_bypass_bank_op2;
    wire hdu_alu_result_bank;

    wire exu_lsu_bypass_valid_timing = exu_lsu_bypass_valid_i;
    wire exu_mul_bypass_valid_timing = exu_mul_bypass_valid_i;
    wire wait_is_alu_inst = (wait_grp == `DECINFO_GRP_ALU);
    wire wait_is_mul_inst = (wait_grp == `DECINFO_GRP_MULDIV) &&
                            wait_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait_is_div_inst = (wait_grp == `DECINFO_GRP_MULDIV) &&
                            !wait_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait_rs1_alu_bypass_allowed =
        wait_is_alu_inst || wait_is_mul_inst;
    wire wait_rs2_alu_bypass_allowed =
        wait_is_alu_inst || wait_is_mul_inst;
    wire wait_rs1_lsu_bypass_allowed =
        wait_is_alu_inst;
    wire wait_rs2_lsu_bypass_allowed =
        wait_is_alu_inst;
    wire wait_rs1_mul_bypass_allowed =
        wait_is_alu_inst || wait_is_mul_inst;
    wire wait_rs2_mul_bypass_allowed =
        wait_is_alu_inst || wait_is_mul_inst;
    wire wait_rs1_alu_bypass_now = wait_valid && !wait_rs1_ready &&
                                    exu_alu_bypass_valid_i &&
                                    (wait_rs1_dep_id == exu_alu_bypass_commit_id_i);
    wire wait_rs2_alu_bypass_now = wait_valid && !wait_rs2_ready &&
                                    exu_alu_bypass_valid_i &&
                                    (wait_rs2_dep_id == exu_alu_bypass_commit_id_i);
    wire wait_rs1_alu_issue_bypass_now =
        wait_rs1_alu_bypass_allowed && wait_rs1_alu_bypass_now;
    wire wait_rs2_alu_issue_bypass_now =
        wait_rs2_alu_bypass_allowed && wait_rs2_alu_bypass_now;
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
        exu_alu_bypass_bank_i;
    wire wait_bypass_bank_op2 =
        wait_rs2_lsu_issue_bypass_now ? exu_lsu_bypass_bank_i :
        wait_rs2_mul_issue_bypass_now ? exu_mul_bypass_bank_i :
        exu_alu_bypass_bank_i;
    localparam int AGU_FORWARD_DEPTH = (1 << `COMMIT_ID_WIDTH);
    reg [AGU_FORWARD_DEPTH-1:0] agu_forward_valid;
    reg [AGU_FORWARD_DEPTH-1:0][`BUS_ADDR_WIDTH-1:0] agu_forward_data;
    wire current_rs1_agu_forward_hold = hdu_agu_forward_op1;
    wire wait_rs1_agu_bypass_hold_now =
        wait_valid && wait_is_mem_inst && wait_rs1_re && !wait_rs1_ready &&
        agu_forward_valid[wait_rs1_dep_id];
    wire wait_rs1_ready_fast = wait_rs1_ready ||
                               (|wait_bypass_src_op1) ||
                               wait_rs1_agu_bypass_hold_now;
    wire wait_rs2_ready_fast = wait_rs2_ready ||
                               (|wait_bypass_src_op2);
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_rdata_fast = wait_rs1_rdata;
    wire [`BUS_ADDR_WIDTH-1:0] wait_rs1_rdata_mem_fast =
        wait_rs1_agu_bypass_hold_now ? agu_forward_data[wait_rs1_dep_id] :
        wait_rs1_rdata[`BUS_ADDR_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_rdata_exu_fast = wait_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait_rs2_rdata_fast = wait_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait_rs2_rdata_exu_fast = wait_rs2_rdata;

    wire wait_ready = wait_valid && wait_rs1_ready_fast && wait_rs2_ready_fast;
    wire current_rs1_dep_wait_queue = wait_valid && wait_reg_we && rs1_re_i &&
                                      (reg1_raddr_i != `ZeroReg) &&
                                      (reg1_raddr_i == wait_reg_waddr);
    wire current_rs2_dep_wait_queue = wait_valid && wait_reg_we && rs2_re_i &&
                                      (reg2_raddr_i != `ZeroReg) &&
                                      (reg2_raddr_i == wait_reg_waddr);
    wire current_dep_wait_queue = current_rs1_dep_wait_queue || current_rs2_dep_wait_queue;
    wire current_waw_wait_queue = wait_valid && wait_reg_we && reg_we_i &&
                                  (reg_waddr_i != `ZeroReg) &&
                                  (reg_waddr_i == wait_reg_waddr);
    wire wait_struct_blocked = wait_ready && wait_reg_we && hdu_fifo_full;
    wire issue_wait_pre = wait_ready && !wait_struct_blocked;
    wire current_rs1_dep_blocked = hdu_rs1_dep_blocked;
    wire current_rs2_dep_blocked = hdu_rs2_dep_blocked;
    wire current_raw_blocked = hdu_raw_hazard;
    wire current_waw_blocked = hdu_waw_blocked;
    wire current_full_barrier = (current_grp == `DECINFO_GRP_SYS) ||
                                illegal_inst_i;
    wire current_struct_blocked = hdu_struct_hazard;
    wire current_blocked = hdu_hazard_blocked;
    wire wait_blocks_current_order = 1'b0;
    wire current_bjp_can_pass_wait =
        wait_valid && !wait_ready && current_bjp_cond_compare &&
        !current_bjp_backward &&
        !current_dep_wait_queue && !current_waw_wait_queue;
    wire current_blocked_by_wait = wait_valid && !wait_ready &&
                                   (wait_blocks_current_order || current_is_barrier ||
                                    current_dep_wait_queue || current_waw_wait_queue) &&
                                   !current_bjp_can_pass_wait;
    wire current_can_ooo_issue =
        ((!current_is_barrier && !wait_blocks_current_order) ||
         current_bjp_can_pass_wait) &&
        !current_dep_wait_queue &&
        !current_waw_wait_queue;
    wire current_can_issue = current_inst_valid &&
                             !current_blocked &&
                             (!wait_valid || current_can_ooo_issue) &&
                             !current_blocked_by_wait;
    wire issue_current_pre = !issue_wait_pre && current_can_issue;
    wire issue_valid_pre = issue_wait_pre || issue_current_pre;
    (* max_fanout = 64 *) wire issue_from_wait = issue_wait_pre;
    wire issue_from_current = issue_current_pre;
    wire wait_slot_available = !wait_valid || issue_wait_pre;
    wire current_queueable = current_inst_valid &&
                             !current_is_barrier &&
                             !current_waw_blocked &&
                             !current_struct_blocked;
    wire capture_current_pre = wait_slot_available &&
                               current_queueable &&
                               (current_raw_blocked ||
                                (issue_wait_pre && current_dep_wait_queue));
    wire queue_stall = current_inst_valid &&
                       !issue_current_pre &&
                       !capture_current_pre;
    wire dispatch_wait_update_blocked = stall_flag_i[`CU_STALL_DISPATCH] ||
                                        (queue_stall && !issue_wait_pre);
    wire dispatch_blocked = dispatch_wait_update_blocked ||
                            stall_flag_i[`CU_FLUSH];
    wire issue_hdu_accept = issue_valid_pre && !dispatch_wait_update_blocked;
    wire wait_data_capture_pre = wait_slot_available && current_queueable;
    wire wait_data_capture_update = !stall_flag_i[`CU_STALL_DISPATCH] &&
                                    wait_data_capture_pre;
    wire issue_accept = issue_valid_pre && !dispatch_blocked;
    wire issue_current_bjp_over_wait =
        issue_accept && issue_from_current && current_bjp_can_pass_wait;
    localparam [`CU_BUS_WIDTH-1:0] CU_STALL_ID_MASK =
        ({{(`CU_BUS_WIDTH-1){1'b0}}, 1'b1} << `CU_STALL_ID);
    wire [`CU_BUS_WIDTH-1:0] dispatch_pipe_stall_flag =
        issue_accept ? (stall_flag_i & ~CU_STALL_ID_MASK) : stall_flag_i;

    assign hazard_stall_o = queue_stall;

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
        current_rs1_dep_issue_wait ? hdu_long_inst_id : hdu_rs1_dep_id;
    wire [`COMMIT_ID_WIDTH-1:0] current_rs2_capture_dep_id =
        current_rs2_dep_issue_wait ? hdu_long_inst_id : hdu_rs2_dep_id;
    wire current_rs1_capture_ready = !current_rs1_capture_dep_valid;
    wire current_rs2_capture_ready = !current_rs2_capture_dep_valid;
    wire [`REG_DATA_WIDTH-1:0] current_rs1_wait_capture_data = current_rs1_capture_data;
    wire [`REG_DATA_WIDTH-1:0] current_rs2_wait_capture_data = current_rs2_capture_data;

    wire issue_inst_valid = issue_accept;
    wire [`DECINFO_WIDTH-1:0] issue_dec_info_bus =
        issue_from_wait ? wait_dec_info_bus : dec_info_bus_i;
    wire [`REG_DATA_WIDTH-1:0] issue_dec_imm =
        issue_from_wait ? wait_dec_imm :
        dec_imm_i;
    wire [`INST_ADDR_WIDTH-1:0] issue_dec_pc =
        issue_from_wait ? wait_dec_pc :
        dec_pc_i;
    wire [`INST_DATA_WIDTH-1:0] issue_inst =
        issue_from_wait ? wait_inst :
        inst_i;
`ifdef ALKAID_ENABLE_C
    wire issue_inst_len_2 =
        issue_from_wait ? wait_inst_len_2 :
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
        current_rs1_capture_data;
    wire [`BUS_ADDR_WIDTH-1:0] issue_mem_rs1_rdata =
        !issue_is_mem_fast ? {`BUS_ADDR_WIDTH{1'b0}} :
        issue_from_wait ? wait_rs1_rdata_mem_fast :
        current_rs1_mem_addr_data;
    wire [`REG_DATA_WIDTH-1:0] issue_rs2_rdata =
        issue_from_wait ? (issue_data_exu_local_op_pre ? wait_rs2_rdata_exu_fast :
                           wait_rs2_rdata_fast) :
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
        issue_from_wait ? wait_bypass_src_op1 : hdu_bypass_src_op1;
    wire [`BYPASS_SRC_WIDTH-1:0] issue_bypass_src_op2 =
        issue_from_wait ? wait_bypass_src_op2 : hdu_bypass_src_op2;
    wire issue_bypass_bank_op1 =
        issue_from_wait ? wait_bypass_bank_op1 : hdu_bypass_bank_op1;
    wire issue_bypass_bank_op2 =
        issue_from_wait ? wait_bypass_bank_op2 : hdu_bypass_bank_op2;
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
        reg_waddr_i;
    wire issue_reg_we_raw =
        issue_from_wait ? wait_reg_we : reg_we_i;
    wire issue_reg_we =
        issue_accept && issue_reg_we_raw;
    wire issue_csr_we =
        issue_accept && !issue_from_wait && csr_we_i;
    wire [`EX_INFO_BUS_WIDTH-1:0] issue_ex_info_bus =
        issue_from_wait ? wait_ex_info_bus :
        ex_info_bus_i;
    wire issue_is_pred_branch =
        issue_from_wait ? 1'b0 :
        is_pred_branch_i;
    wire issue_is_pred_jalr =
        issue_from_wait ? 1'b0 :
        is_pred_jalr_i;
    wire [`INST_ADDR_WIDTH-1:0] issue_pred_target =
        issue_from_wait ? {`INST_ADDR_WIDTH{1'b0}} :
        pred_target_i;
    wire issue_illegal_inst =
        issue_accept && !issue_from_wait && illegal_inst_i;



    assign mem_commit_id_o = commit_id_o;
    assign mul_commit_id_o = commit_id_o;
    assign div_commit_id_o = commit_id_o;

    assign hdu_inst_we_en = issue_hdu_accept && issue_reg_we_raw;
    assign wb_alloc_valid_o = hdu_inst_we_en;
    assign wb_alloc_waddr_o = issue_reg_waddr;
    assign wb_alloc_commit_id_o = hdu_long_inst_id;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hdu_flush_rollback <= 1'b0;
            preserve_wait_on_flush <= 1'b0;
        end else begin
            hdu_flush_rollback <= stall_flag_i[`CU_FLUSH] && hdu_inst_we_en;
            preserve_wait_on_flush <= issue_current_bjp_over_wait;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            agu_forward_valid <= {AGU_FORWARD_DEPTH{1'b0}};
        end else begin
            if (commit_valid_i) begin
                agu_forward_valid[commit_id_i] <= 1'b0;
            end
            if (exu_alu_bypass_valid_i &&
                !(commit_valid_i && (commit_id_i == exu_alu_bypass_commit_id_i))) begin
                agu_forward_valid[exu_alu_bypass_commit_id_i] <= 1'b1;
            end
            if (exu_lsu_bypass_valid_i &&
                !(commit_valid_i && (commit_id_i == exu_lsu_bypass_commit_id_i))) begin
                agu_forward_valid[exu_lsu_bypass_commit_id_i] <= 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (exu_alu_bypass_valid_i &&
            !(commit_valid_i && (commit_id_i == exu_alu_bypass_commit_id_i))) begin
            agu_forward_data[exu_alu_bypass_commit_id_i] <=
                exu_alu_bypass_data_i[`BUS_ADDR_WIDTH-1:0];
        end
        if (exu_lsu_bypass_valid_i &&
            !(commit_valid_i && (commit_id_i == exu_lsu_bypass_commit_id_i))) begin
            agu_forward_data[exu_lsu_bypass_commit_id_i] <=
                exu_lsu_bypass_data_i;
        end
    end

    // 实例化HDU模块
    hdu u_hdu (
        .clk(clk),
        .rst_n(rst_n),
        .rd_we_valid(hdu_inst_we_en),
        .flush_pop_i         (int_assert_i || hdu_flush_rollback),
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
        .alloc_rd_addr_i(issue_reg_waddr),
        .alloc_rd_we_i(issue_reg_we_raw),
        .alloc_ex_info_bus_i(issue_ex_info_bus),
        .commit_valid_i(commit_valid_i),
        .commit_id_i(commit_id_i),
        .commit_id_o(hdu_long_inst_id),
        .long_inst_atom_lock_o(long_inst_atom_lock_o),
        .non_alu_busy_o(hdu_non_alu_busy),
        .bypass_src_op1_o(hdu_bypass_src_op1),
        .bypass_src_op2_o(hdu_bypass_src_op2),
        .bypass_bank_op1_o(hdu_bypass_bank_op1),
        .bypass_bank_op2_o(hdu_bypass_bank_op2),
        .alu_result_bank_o(hdu_alu_result_bank),
        .waw_hazard_o(),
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
        .rs2_dep_has_older_o()
    );

    always_ff @(posedge clk) begin
        if (wait_valid && commit_valid_i && commit_reg_we_i) begin
            if (!wait_rs1_ready && (wait_rs1_dep_id == commit_id_i)) begin
                wait_rs1_rdata <= commit_reg_wdata_i;
            end
            if (!wait_rs2_ready && (wait_rs2_dep_id == commit_id_i)) begin
                wait_rs2_rdata <= commit_reg_wdata_i;
            end
        end

        if (wait_data_capture_update) begin
            wait_rs1_rdata <= current_rs1_wait_capture_data;
            wait_rs2_rdata <= current_rs2_wait_capture_data;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wait_valid <= 1'b0;
        end else if (stall_flag_i[`CU_FLUSH] || int_assert_i) begin
            if (int_assert_i || !preserve_wait_on_flush) begin
                wait_valid <= 1'b0;
            end
        end else if (!dispatch_wait_update_blocked) begin
            if (issue_accept && issue_from_wait) begin
                wait_valid <= 1'b0;
            end

            if (capture_current_pre) begin
                wait_valid <= 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (wait_valid && commit_valid_i && commit_reg_we_i) begin
            if (!wait_rs1_ready && (wait_rs1_dep_id == commit_id_i)) begin
                wait_rs1_ready <= 1'b1;
            end
            if (!wait_rs2_ready && (wait_rs2_dep_id == commit_id_i)) begin
                wait_rs2_ready <= 1'b1;
            end
        end

        if (!dispatch_wait_update_blocked && !stall_flag_i[`CU_FLUSH] &&
            capture_current_pre) begin
            wait_rs1_ready <= current_rs1_capture_ready;
            wait_rs2_ready <= current_rs2_capture_ready;
            wait_rs1_dep_id <= current_rs1_capture_dep_id;
            wait_rs2_dep_id <= current_rs2_capture_dep_id;
        end
    end

    always_ff @(posedge clk) begin
        if (!dispatch_wait_update_blocked && !stall_flag_i[`CU_FLUSH] &&
            capture_current_pre) begin
            wait_dec_info_bus <= dec_info_bus_i;
            wait_dec_imm <= dec_imm_i;
            wait_dec_pc <= dec_pc_i;
            wait_inst <= inst_i;
`ifdef ALKAID_ENABLE_C
            wait_inst_len_2 <= inst_len_2_i;
`endif
            wait_reg_waddr <= reg_waddr_i;
            wait_reg_we <= reg_we_i;
            wait_rs1_re <= rs1_re_i;
            wait_ex_info_bus <= ex_info_bus_i;
        end
    end

    // 实例化dispatch_logic模块
    dispatch_logic u_dispatch_logic (
        .dec_info_bus_i(issue_dec_info_bus),
        .dec_imm_i     (issue_dec_imm),
        .dec_pc_i      (issue_dec_pc),
        .rs1_rdata_i   (issue_rs1_rdata),
        .mem_rs1_rdata_i(issue_mem_rs1_rdata),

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
        .mem_op_lr_o   (logic_mem_op_lr),
        .mem_op_sc_o   (logic_mem_op_sc),
        .mem_op_amoswap_o(logic_mem_op_amoswap),
        .mem_op_amoadd_o(logic_mem_op_amoadd),
        .mem_op_amoxor_o(logic_mem_op_amoxor),
        .mem_op_amoand_o(logic_mem_op_amoand),
        .mem_op_amoor_o(logic_mem_op_amoor),
        .mem_op_amomin_o(logic_mem_op_amomin),
        .mem_op_amomax_o(logic_mem_op_amomax),
        .mem_op_amominu_o(logic_mem_op_amominu),
        .mem_op_amomaxu_o(logic_mem_op_amomaxu),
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



    // 实例化dispatch_pipe模块
	    dispatch_pipe u_dispatch_pipe (
	        .clk         (clk),
	        .rst_n       (rst_n),
	        .stall_flag_i(dispatch_pipe_stall_flag),

        .inst_valid_i(issue_inst_valid),
        .inst_addr_i (issue_dec_pc),
        .inst_i      (issue_inst),
        .inst_len_2_i(issue_inst_len_2),
        .commit_id_i (hdu_long_inst_id),

        // 额外的IDU信号输入
        .reg_we_i        (issue_reg_we),
        .reg_waddr_i     (issue_reg_waddr),
        .csr_we_i        (issue_csr_we),
        // 寄存rs1/rs2数据
        .rs1_rdata_i     (issue_pipe_rs1_rdata),
        .rs2_rdata_i     (issue_pipe_rs2_rdata),
        .is_pred_branch_i(issue_is_pred_branch),  // 连接预测分支信号输入
        .is_pred_jalr_i  (issue_is_pred_jalr),
        .pred_target_i   (issue_pred_target),
        // 非法指令信号输入
        .illegal_inst_i  (issue_illegal_inst),

        // ALU信号输入
        .req_alu_i     (logic_req_alu),
        .alu_op1_i     (issue_alu_op1_fast),
        .alu_op2_i     (issue_alu_op2_fast),
        .alu_op_info_i (logic_alu_op_info),
        .bypass_src_op1_i(issue_bypass_src_op1),
        .bypass_src_op2_i(issue_bypass_src_op2),
        .bypass_bank_op1_i(issue_bypass_bank_op1),
        .bypass_bank_op2_i(issue_bypass_bank_op2),
        .alu_result_bank_i(issue_alu_result_bank),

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
        .req_mem_i     (logic_req_mem),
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
        .mem_op_lr_i   (logic_mem_op_lr),
        .mem_op_sc_i   (logic_mem_op_sc),
        .mem_op_amoswap_i(logic_mem_op_amoswap),
        .mem_op_amoadd_i(logic_mem_op_amoadd),
        .mem_op_amoxor_i(logic_mem_op_amoxor),
        .mem_op_amoand_i(logic_mem_op_amoand),
        .mem_op_amoor_i(logic_mem_op_amoor),
        .mem_op_amomin_i(logic_mem_op_amomin),
        .mem_op_amomax_i(logic_mem_op_amomax),
        .mem_op_amominu_i(logic_mem_op_amominu),
        .mem_op_amomaxu_i(logic_mem_op_amomaxu),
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
        .mem_op_lr_o   (mem_op_lr_o),
        .mem_op_sc_o   (mem_op_sc_o),
        .mem_op_amoswap_o(mem_op_amoswap_o),
        .mem_op_amoadd_o(mem_op_amoadd_o),
        .mem_op_amoxor_o(mem_op_amoxor_o),
        .mem_op_amoand_o(mem_op_amoand_o),
        .mem_op_amoor_o(mem_op_amoor_o),
        .mem_op_amomin_o(mem_op_amomin_o),
        .mem_op_amomax_o(mem_op_amomax_o),
        .mem_op_amominu_o(mem_op_amominu_o),
        .mem_op_amomaxu_o(mem_op_amomaxu_o),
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
        .illegal_inst_o    (illegal_inst_o)       // 非法指令信号输出
    );

endmodule
