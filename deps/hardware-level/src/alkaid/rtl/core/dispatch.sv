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
    input wire [   `BUS_ADDR_WIDTH-1:0] csr_waddr_i,
    input wire [   `BUS_ADDR_WIDTH-1:0] csr_raddr_i,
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
    input wire [ `REG_DATA_WIDTH-1:0] exu_lsu_bypass_data_i,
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
    // 指令有效信号输出
    output wire                        pipe_inst_valid_o,
    // 向其他模块输出的额外信号
    output wire                        pipe_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] pipe_reg_waddr_o,
    output wire                        pipe_csr_we_o,
    output wire [ `BUS_ADDR_WIDTH-1:0] pipe_csr_waddr_o,
    output wire [ `BUS_ADDR_WIDTH-1:0] pipe_csr_raddr_o,
    output wire [ `REG_DATA_WIDTH-1:0] pipe_dec_imm_o,
    // 寄存rs1/rs2数据
    output wire [ `REG_DATA_WIDTH-1:0] pipe_rs1_rdata_o,
    output wire [ `REG_DATA_WIDTH-1:0] pipe_rs2_rdata_o,
    output wire [`COMMIT_ID_WIDTH-1:0] pipe_rs1_dep_id_o,
    output wire [`COMMIT_ID_WIDTH-1:0] pipe_rs2_dep_id_o,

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
    output wire [`INST_ADDR_WIDTH-1:0] bjp_next_pc_o,
    output wire        bjp_pass_op1_o,
    output wire        bjp_pass_op2_o,

    // dispatch to MUL
    output wire                        req_mul_o,
    output wire                        mul_op_mul_o,
    output wire                        mul_op_mulh_o,
    output wire                        mul_op_mulhsu_o,
    output wire                        mul_op_mulhu_o,
    output wire [ `REG_DATA_WIDTH-1:0] mul_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] mul_op2_o,
    output wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id_o,
    output wire                        mul_pass_op1_o,
    output wire                        mul_pass_op2_o,

    // dispatch to DIV
    output wire                        req_div_o,
    output wire                        div_op_div_o,
    output wire                        div_op_divu_o,
    output wire                        div_op_rem_o,
    output wire                        div_op_remu_o,
    output wire [ `REG_DATA_WIDTH-1:0] div_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] div_op2_o,
    output wire [`COMMIT_ID_WIDTH-1:0] div_commit_id_o,
    output wire                        div_pass_op1_o,
    output wire                        div_pass_op2_o,

    // dispatch to CSR
    output wire        req_csr_o,
    output wire [`REG_DATA_WIDTH-1:0] csr_op1_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_addr_o,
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
    output wire [`BUS_ADDR_WIDTH-1:0]   mem_addr_o,
    output wire [`REG_DATA_WIDTH-1:0]   mem_wdata_o,
    output wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o,
    output wire                        mem_misaligned_load_o,
    output wire                        mem_misaligned_store_o,
    output wire                        mem_pass_op2_o,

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
    // ALU RAW冒险旁路信号输出
    output wire alu_pass_op1_o,
    output wire alu_pass_op2_o,
    output wire alu_bypass_bank_op1_o,
    output wire alu_bypass_bank_op2_o,
    output wire lsu_bypass_op1_o,
    output wire lsu_bypass_op2_o,
    output wire lsu_bypass_bank_op1_o,
    output wire lsu_bypass_bank_op2_o,
    output wire mul_bypass_op1_o,
    output wire mul_bypass_op2_o,
    output wire mul_bypass_bank_op1_o,
    output wire mul_bypass_bank_op2_o,
    output wire alu_result_bank_o
);

    // 内部连线，用于连接dispatch_logic和dispatch_pipe

    wire [`COMMIT_ID_WIDTH-1:0] hdu_long_inst_id;

    // hdu旁路信号连线
    wire                        alu_pass_op1;
    wire                        alu_pass_op2;
    // MUL/DIV/CSR旁路信号连线
    wire                        mul_pass_op1;
    wire                        mul_pass_op2;
    wire                        div_pass_op1;
    wire                        div_pass_op2;

    // 用于连接dispatch_logic输出到dispatch_pipe输入的内部信号
    wire                        logic_req_alu;
    wire [ `REG_DATA_WIDTH-1:0] logic_alu_op1;
    wire [ `REG_DATA_WIDTH-1:0] logic_alu_op2;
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
    wire [`INST_ADDR_WIDTH-1:0] logic_bjp_next_pc;
    wire [ `REG_DATA_WIDTH-1:0] logic_mul_op1;
    wire [ `REG_DATA_WIDTH-1:0] logic_mul_op2;
    wire                        logic_mul_op_mul;
    wire                        logic_mul_op_mulh;
    wire                        logic_mul_op_mulhsu;
    wire                        logic_mul_op_mulhu;

    wire                        logic_req_mul;
    wire [`COMMIT_ID_WIDTH-1:0] logic_mul_commit_id;

    wire [ `REG_DATA_WIDTH-1:0] logic_div_op1;
    wire [ `REG_DATA_WIDTH-1:0] logic_div_op2;
    wire                        logic_div_op_div;
    wire                        logic_div_op_divu;
    wire                        logic_div_op_rem;
    wire                        logic_div_op_remu;

    wire                        logic_req_div;
    wire [`COMMIT_ID_WIDTH-1:0] logic_div_commit_id;

    wire                        logic_req_csr;
    wire [ `REG_DATA_WIDTH-1:0] logic_csr_op1;
    wire [  `BUS_ADDR_WIDTH-1:0] logic_csr_addr;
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
    wire [`BUS_ADDR_WIDTH-1:0]  logic_mem_addr;
    wire [`REG_DATA_WIDTH-1:0]  logic_mem_wdata;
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
    reg [`REG_DATA_WIDTH-1:0] wait_rs1_rdata;
    reg [`REG_DATA_WIDTH-1:0] wait_rs2_rdata;
    reg [`REG_ADDR_WIDTH-1:0] wait_reg_waddr;
    reg [`REG_ADDR_WIDTH-1:0] wait_reg1_raddr;
    reg [`REG_ADDR_WIDTH-1:0] wait_reg2_raddr;
    (* max_fanout = 64 *) reg wait_reg_we;
    reg wait_rs1_re;
    reg wait_rs2_re;
    reg wait_csr_we;
    reg [`BUS_ADDR_WIDTH-1:0] wait_csr_waddr;
    reg [`BUS_ADDR_WIDTH-1:0] wait_csr_raddr;
    reg [`EX_INFO_BUS_WIDTH-1:0] wait_ex_info_bus;
    reg wait_is_pred_branch;
    reg wait_is_pred_jalr;
    reg [`INST_ADDR_WIDTH-1:0] wait_pred_target;
    reg wait_illegal_inst;
    reg wait_rs1_ready;
    reg wait_rs2_ready;
    reg [`COMMIT_ID_WIDTH-1:0] wait_rs1_dep_id;
    reg [`COMMIT_ID_WIDTH-1:0] wait_rs2_dep_id;
    reg preserve_wait_on_flush;
    reg hdu_flush_rollback;

    wire [`DECINFO_GRP_WIDTH-1:0] current_grp = dec_info_bus_i[`DECINFO_GRP_BUS];
    wire current_inst_valid = inst_valid_i && (current_grp != `DECINFO_GRP_NONE);
    wire current_is_mem_inst = (current_grp == `DECINFO_GRP_MEM);
    wire current_is_bjp_inst = (current_grp == `DECINFO_GRP_BJP);
    wire current_is_load = current_is_mem_inst && dec_info_bus_i[`DECINFO_MEM_OP_LOAD];
    wire current_is_store = current_is_mem_inst && dec_info_bus_i[`DECINFO_MEM_OP_STORE];
    wire current_is_mul_inst = (current_grp == `DECINFO_GRP_MULDIV) &&
                               dec_info_bus_i[`DECINFO_MULDIV_OP_MUL];
    wire current_bjp_jalr = current_is_bjp_inst && dec_info_bus_i[`DECINFO_BJP_OP1RS1];
    wire current_bjp_cond_compare =
        current_is_bjp_inst && !current_bjp_jalr && !dec_info_bus_i[`DECINFO_BJP_JUMP];
    wire current_is_barrier = (current_grp == `DECINFO_GRP_BJP) ||
                              (current_grp == `DECINFO_GRP_CSR) ||
                              (current_grp == `DECINFO_GRP_SYS) ||
                              current_is_store ||
                              illegal_inst_i;

    wire [`DECINFO_GRP_WIDTH-1:0] wait_grp = wait_dec_info_bus[`DECINFO_GRP_BUS];
    wire wait_is_mem_inst = (wait_grp == `DECINFO_GRP_MEM);
    wire wait_is_load = wait_is_mem_inst && wait_dec_info_bus[`DECINFO_MEM_OP_LOAD];
    wire wait_is_store = wait_is_mem_inst && wait_dec_info_bus[`DECINFO_MEM_OP_STORE];
    wire wait_is_bjp_inst = (wait_grp == `DECINFO_GRP_BJP);
    wire wait_is_control_barrier = (wait_grp == `DECINFO_GRP_BJP) ||
                                   (wait_grp == `DECINFO_GRP_CSR) ||
                                   (wait_grp == `DECINFO_GRP_SYS) ||
                                   wait_illegal_inst;
    wire wait_is_barrier = (wait_grp == `DECINFO_GRP_BJP) ||
                           (wait_grp == `DECINFO_GRP_CSR) ||
                           (wait_grp == `DECINFO_GRP_SYS) ||
                           wait_is_store ||
                           wait_illegal_inst;
    wire wait_requires_full_barrier = (wait_grp == `DECINFO_GRP_SYS) ||
                                      wait_illegal_inst;

    wire hdu_raw_hazard;
    wire hdu_waw_hazard;
    wire hdu_fifo_full;
    wire hdu_hazard_stall_unused;
    wire hdu_non_alu_busy;
    wire hdu_ordered_busy;
    wire hdu_rs1_dep_valid;
    wire hdu_rs2_dep_valid;
    wire [`COMMIT_ID_WIDTH-1:0] hdu_rs1_dep_id;
    wire [`COMMIT_ID_WIDTH-1:0] hdu_rs2_dep_id;
    wire hdu_rs1_dep_is_alu;
    wire hdu_rs2_dep_is_alu;
    wire hdu_rs1_dep_is_load;
    wire hdu_rs2_dep_is_load;
    wire [`EX_INFO_BUS_WIDTH-1:0] hdu_rs1_dep_ex_info;
    wire [`EX_INFO_BUS_WIDTH-1:0] hdu_rs2_dep_ex_info;
    wire hdu_bjp_pass_op1;
    wire hdu_bjp_pass_op2;
    wire hdu_mem_pass_op2;
    wire hdu_lsu_pass_op1;
    wire hdu_lsu_pass_op2;
    wire hdu_alu_bypass_bank_op1;
    wire hdu_alu_bypass_bank_op2;
    wire hdu_lsu_bypass_bank_op1;
    wire hdu_lsu_bypass_bank_op2;
    wire hdu_mul_bypass_op1;
    wire hdu_mul_bypass_op2;
    wire hdu_mul_bypass_bank_op1;
    wire hdu_mul_bypass_bank_op2;
    wire hdu_alu_result_bank;

    wire current_mem_pass_op2 = current_is_store && hdu_mem_pass_op2;
    wire mem_alu_bypass = current_is_store;
    wire current_bjp_bypass_op1_req = current_is_bjp_inst && rs1_re_i;
    wire current_bjp_bypass_op2_req = current_bjp_cond_compare && rs2_re_i;
    wire current_bjp_alu_pass_op1 = current_bjp_bypass_op1_req && hdu_bjp_pass_op1;
    wire current_bjp_alu_pass_op2 = current_bjp_bypass_op2_req && hdu_bjp_pass_op2;
    wire bjp_alu_bypass = current_is_bjp_inst;
    wire exu_lsu_bypass_valid_timing = exu_lsu_bypass_valid_i;
    wire current_lsu_bypass_op1_allowed =
        (current_grp == `DECINFO_GRP_ALU) || current_bjp_cond_compare;
    wire current_lsu_bypass_op2_allowed =
        (current_grp == `DECINFO_GRP_ALU) || current_bjp_cond_compare ||
        current_is_store;
    wire current_lsu_pass_op1 = current_lsu_bypass_op1_allowed &&
                                hdu_lsu_pass_op1;
    wire current_lsu_pass_op2 = current_lsu_bypass_op2_allowed &&
                                hdu_lsu_pass_op2;
    wire exu_mul_bypass_valid_timing = exu_mul_bypass_valid_i;
    wire current_mul_bypass_op1_allowed =
        (current_grp == `DECINFO_GRP_ALU) || current_bjp_cond_compare ||
        current_is_mul_inst;
    wire current_mul_bypass_op2_allowed =
        (current_grp == `DECINFO_GRP_ALU) || current_bjp_cond_compare ||
        current_is_mul_inst || current_is_store;
    wire current_mul_bypass_op1 =
        current_mul_bypass_op1_allowed && hdu_mul_bypass_op1;
    wire current_mul_bypass_op2 =
        current_mul_bypass_op2_allowed && hdu_mul_bypass_op2;
    wire current_alu_lsu_hold_pass_op1 =
        (current_grp == `DECINFO_GRP_ALU) && current_lsu_pass_op1;
    wire current_alu_lsu_hold_pass_op2 =
        (current_grp == `DECINFO_GRP_ALU) && current_lsu_pass_op2;
    wire current_alu_mul_hold_pass_op1 =
        (current_grp == `DECINFO_GRP_ALU) && current_mul_bypass_op1;
    wire current_alu_mul_hold_pass_op2 =
        (current_grp == `DECINFO_GRP_ALU) && current_mul_bypass_op2;
    wire current_bjp_lsu_hold_pass_op1 =
        current_bjp_cond_compare && current_lsu_pass_op1;
    wire current_bjp_lsu_hold_pass_op2 =
        current_bjp_cond_compare && current_lsu_pass_op2;
    wire current_bjp_mul_hold_pass_op1 =
        current_bjp_cond_compare && current_mul_bypass_op1;
    wire current_bjp_mul_hold_pass_op2 =
        current_bjp_cond_compare && current_mul_bypass_op2;
    wire current_mul_src_pass_op1 =
        current_is_mul_inst && current_mul_bypass_op1;
    wire current_mul_src_pass_op2 =
        current_is_mul_inst && current_mul_bypass_op2;

    wire current_bjp_pass_op1 = current_bjp_alu_pass_op1 ||
                                current_bjp_lsu_hold_pass_op1 ||
                                current_bjp_mul_hold_pass_op1;
    wire current_bjp_pass_op2 = current_bjp_alu_pass_op2 ||
                                current_bjp_lsu_hold_pass_op2 ||
                                current_bjp_mul_hold_pass_op2;
    wire current_mem_store_lsu_pass_op2 =
        current_is_store && current_lsu_pass_op2;
    wire current_mem_store_mul_pass_op2 =
        current_is_store && current_mul_bypass_op2;
    wire current_mem_store_pass_op2 = current_mem_pass_op2 ||
                                      current_mem_store_lsu_pass_op2 ||
                                      current_mem_store_mul_pass_op2;
    wire hdu_busy = long_inst_atom_lock_o;
    wire hdu_barrier_busy = hdu_non_alu_busy;
    wire wait_barrier_busy = wait_is_store ? hdu_ordered_busy : hdu_non_alu_busy;
    wire wait_bjp_jalr = wait_is_bjp_inst && wait_dec_info_bus[`DECINFO_BJP_OP1RS1];
    wire wait_is_alu_inst = (wait_grp == `DECINFO_GRP_ALU);
    wire wait_is_mul_inst = (wait_grp == `DECINFO_GRP_MULDIV) &&
                            wait_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait_is_div_inst = (wait_grp == `DECINFO_GRP_MULDIV) &&
                            !wait_dec_info_bus[`DECINFO_MULDIV_OP_MUL];
    wire wait_bjp_cond_compare =
        wait_is_bjp_inst && !wait_bjp_jalr && !wait_dec_info_bus[`DECINFO_BJP_JUMP];
    wire wait_rs1_alu_bypass_allowed =
        wait_is_alu_inst || wait_is_bjp_inst || wait_is_mul_inst;
    wire wait_rs2_alu_bypass_allowed =
        wait_is_alu_inst || wait_bjp_cond_compare || wait_is_store || wait_is_mul_inst;
    wire wait_rs1_lsu_bypass_allowed =
        wait_is_alu_inst || wait_bjp_cond_compare;
    wire wait_rs2_lsu_bypass_allowed =
        wait_is_alu_inst || wait_bjp_cond_compare || wait_is_store;
    wire wait_rs1_mul_bypass_allowed =
        wait_is_alu_inst || wait_bjp_cond_compare || wait_is_mul_inst;
    wire wait_rs2_mul_bypass_allowed =
        wait_is_alu_inst || wait_bjp_cond_compare || wait_is_mul_inst ||
        wait_is_store;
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
    localparam int AGU_FORWARD_DEPTH = (1 << `COMMIT_ID_WIDTH);
    reg [AGU_FORWARD_DEPTH-1:0] agu_forward_valid;
    reg [`REG_DATA_WIDTH-1:0] agu_forward_data [0:AGU_FORWARD_DEPTH-1];
    integer agu_fwd_i;
    wire current_rs1_agu_forward_hold =
        current_is_mem_inst && rs1_re_i && hdu_rs1_dep_valid &&
        agu_forward_valid[hdu_rs1_dep_id];
    wire wait_rs1_agu_bypass_hold_now =
        wait_valid && wait_is_mem_inst && wait_rs1_re && !wait_rs1_ready &&
        agu_forward_valid[wait_rs1_dep_id];
    wire wait_rs2_agu_bypass_hold_now = 1'b0;
    wire wait_rs1_commit_hit = wait_valid && !wait_rs1_ready &&
                                       commit_valid_i && commit_reg_we_i &&
                                       (wait_rs1_dep_id == commit_id_i);
    wire wait_rs2_commit_hit = wait_valid && !wait_rs2_ready &&
                                       commit_valid_i && commit_reg_we_i &&
                                       (wait_rs2_dep_id == commit_id_i);
    wire wait_rs1_commit_issue_hit = 1'b0;
    wire wait_rs2_commit_issue_hit = 1'b0;
    wire wait_rs1_ready_fast = wait_rs1_ready ||
                               wait_rs1_alu_issue_bypass_now ||
                               wait_rs1_lsu_issue_bypass_now ||
                               wait_rs1_mul_issue_bypass_now ||
                               wait_rs1_agu_bypass_hold_now;
    wire wait_rs2_ready_fast = wait_rs2_ready ||
                               wait_rs2_alu_issue_bypass_now ||
                               wait_rs2_lsu_issue_bypass_now ||
                               wait_rs2_mul_issue_bypass_now;
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_rdata_fast = wait_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_rdata_mem_fast =
        wait_rs1_agu_bypass_hold_now ? agu_forward_data[wait_rs1_dep_id] :
        wait_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_rdata_exu_fast = wait_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait_rs2_rdata_fast = wait_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait_rs2_rdata_exu_fast = wait_rs2_rdata;

    wire wait_ready = wait_valid && wait_rs1_ready_fast && wait_rs2_ready_fast &&
                      !(wait_requires_full_barrier ? hdu_busy :
                        (wait_is_barrier && wait_barrier_busy));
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
    wire current_struct_blocked = current_inst_valid && reg_we_i && hdu_fifo_full;
    wire current_rs1_result_cached = 1'b0;
    wire current_rs2_result_cached = 1'b0;
    wire current_rs1_mul_direct = 1'b0;
    wire current_rs2_mul_direct = 1'b0;
    wire current_rs1_exu_local_bypass = alu_pass_op1 || mul_pass_op1 ||
                                        current_bjp_pass_op1 ||
                                        current_alu_lsu_hold_pass_op1 ||
                                        current_alu_mul_hold_pass_op1 ||
                                        current_bjp_lsu_hold_pass_op1 ||
                                        current_bjp_mul_hold_pass_op1 ||
                                        current_mul_src_pass_op1;
    wire current_rs2_exu_local_bypass = alu_pass_op2 || mul_pass_op2 ||
                                        current_mem_store_pass_op2 || current_bjp_pass_op2 ||
                                        current_alu_lsu_hold_pass_op2 ||
                                        current_alu_mul_hold_pass_op2 ||
                                        current_bjp_lsu_hold_pass_op2 ||
                                        current_bjp_mul_hold_pass_op2 ||
                                        current_mul_src_pass_op2;
    wire current_rs1_dep_ready = current_rs1_exu_local_bypass ||
                                 current_rs1_agu_forward_hold;
    wire current_rs2_dep_ready = current_rs2_exu_local_bypass;
    wire current_rs1_dep_blocked = hdu_rs1_dep_valid && !current_rs1_dep_ready;
    wire current_rs2_dep_blocked = hdu_rs2_dep_valid && !current_rs2_dep_ready;
    wire current_raw_blocked = current_inst_valid &&
                               (current_rs1_dep_blocked || current_rs2_dep_blocked);
    wire current_waw_blocked = current_inst_valid && hdu_waw_hazard;
    wire current_full_barrier = (current_grp == `DECINFO_GRP_SYS) ||
                                illegal_inst_i;
    wire current_store_barrier = current_is_store;
    wire current_csr_barrier = (current_grp == `DECINFO_GRP_CSR);
    wire current_barrier_blocked = current_inst_valid &&
                                   ((current_is_bjp_inst && hdu_ordered_busy) ||
                                    (current_full_barrier && hdu_busy) ||
                                    (current_store_barrier && hdu_ordered_busy) ||
                                    (current_csr_barrier && hdu_barrier_busy));
    wire current_blocked = current_struct_blocked || current_raw_blocked ||
                           current_waw_blocked || current_barrier_blocked;
    wire wait_blocks_current_order =
        wait_is_control_barrier ||
        (wait_is_store && (current_is_mem_inst || current_is_barrier));
    wire current_bjp_can_pass_wait =
        wait_valid && !wait_ready && current_bjp_cond_compare &&
        !wait_is_control_barrier && !wait_is_store &&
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
                                    !stall_flag_i[`CU_FLUSH] &&
                                    wait_data_capture_pre;
    wire issue_accept = issue_valid_pre && !dispatch_blocked;
    wire issue_current_bjp_over_wait =
        issue_accept && issue_from_current && current_bjp_can_pass_wait;
    localparam [`CU_BUS_WIDTH-1:0] CU_STALL_ID_MASK =
        ({{(`CU_BUS_WIDTH-1){1'b0}}, 1'b1} << `CU_STALL_ID);
    wire [`CU_BUS_WIDTH-1:0] dispatch_pipe_stall_flag =
        issue_accept ? (stall_flag_i & ~CU_STALL_ID_MASK) : stall_flag_i;

    assign hazard_stall_o = queue_stall;

    wire [`REG_DATA_WIDTH-1:0] current_rs1_mem_addr_data =
        current_rs1_agu_forward_hold ? agu_forward_data[hdu_rs1_dep_id] :
        rs1_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] current_rs1_capture_data = rs1_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] current_rs2_capture_data = rs2_rdata_i;
    wire [`REG_DATA_WIDTH-1:0] current_rs2_mem_store_data = rs2_rdata_i;

    wire current_rs1_dep_issue_wait = issue_wait_pre && current_rs1_dep_wait_queue;
    wire current_rs2_dep_issue_wait = issue_wait_pre && current_rs2_dep_wait_queue;
    wire current_rs1_alu_pass_dep = current_rs1_exu_local_bypass;
    wire current_rs2_alu_pass_dep = current_rs2_exu_local_bypass;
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

    (* max_fanout = 64 *) wire issue_from_wait = issue_wait_pre;
    wire issue_from_current = issue_current_pre;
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
    wire [`REG_DATA_WIDTH-1:0] issue_mem_rs1_rdata =
        !issue_is_mem_fast ? `ZeroWord :
        issue_from_wait ? wait_rs1_rdata_mem_fast :
        current_rs1_mem_addr_data;
    wire [`REG_DATA_WIDTH-1:0] issue_rs2_rdata =
        issue_from_wait ? (issue_data_exu_local_op_pre ? wait_rs2_rdata_exu_fast :
                           wait_rs2_rdata_fast) :
        current_rs2_capture_data;
    wire [`REG_DATA_WIDTH-1:0] issue_mem_rs2_rdata =
        !issue_is_mem_fast ? `ZeroWord :
        issue_from_wait ? wait_rs2_rdata_fast :
        current_rs2_mem_store_data;
    wire [`COMMIT_ID_WIDTH-1:0] issue_rs1_dep_id =
        issue_from_wait ? wait_rs1_dep_id : hdu_rs1_dep_id;
    wire [`COMMIT_ID_WIDTH-1:0] issue_rs2_dep_id =
        issue_from_wait ? wait_rs2_dep_id : hdu_rs2_dep_id;
    wire issue_data_op_alu = (issue_data_grp == `DECINFO_GRP_ALU);
    wire issue_data_op_bjp = (issue_data_grp == `DECINFO_GRP_BJP);
    wire issue_data_op_muldiv = (issue_data_grp == `DECINFO_GRP_MULDIV);
    wire issue_data_op_csr = (issue_data_grp == `DECINFO_GRP_CSR);
    wire [`DECINFO_WIDTH-1:0] issue_data_alu_info =
        {`DECINFO_WIDTH{issue_data_op_alu}} & issue_data_dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] issue_data_bjp_info =
        {`DECINFO_WIDTH{issue_data_op_bjp}} & issue_data_dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] issue_data_muldiv_info =
        {`DECINFO_WIDTH{issue_data_op_muldiv}} & issue_data_dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] issue_data_csr_info =
        {`DECINFO_WIDTH{issue_data_op_csr}} & issue_data_dec_info_bus;
    wire issue_data_bjp_wb_req = issue_data_bjp_info[`DECINFO_BJP_JUMP];
    wire issue_data_bjp_cond_req = issue_data_op_bjp && !issue_data_bjp_wb_req;
    wire issue_data_req_mul = issue_data_muldiv_info[`DECINFO_MULDIV_OP_MUL];
    wire issue_data_req_div = issue_data_muldiv_info[`DECINFO_MULDIV_OP_DIV];
    wire issue_req_bjp_fast = issue_data_op_bjp;
    wire issue_req_mem_fast = issue_is_mem_fast;
    wire issue_rs1_re = issue_from_wait ? wait_rs1_re : rs1_re_i;
    wire issue_rs2_re = issue_from_wait ? wait_rs2_re : rs2_re_i;
    wire issue_mem_pass_op2 =
        (issue_from_current && current_mem_store_pass_op2) ||
        (issue_from_wait && wait_is_store &&
         (wait_rs2_alu_issue_bypass_now || wait_rs2_lsu_issue_bypass_now ||
          wait_rs2_mul_issue_bypass_now));
    wire issue_wait_bjp_pass_op1 =
        issue_from_wait && issue_req_bjp_fast &&
        (wait_rs1_alu_issue_bypass_now || wait_rs1_lsu_issue_bypass_now ||
         wait_rs1_mul_issue_bypass_now);
    wire issue_wait_bjp_pass_op2 =
        issue_from_wait && issue_req_bjp_fast &&
        (wait_rs2_alu_issue_bypass_now || wait_rs2_lsu_issue_bypass_now ||
         wait_rs2_mul_issue_bypass_now);
    wire issue_bjp_pass_op1 =
        (issue_from_current && current_bjp_pass_op1) ||
        issue_wait_bjp_pass_op1;
    wire issue_bjp_pass_op2 =
        (issue_from_current && current_bjp_pass_op2) ||
        issue_wait_bjp_pass_op2;
    wire issue_alu_pass_op1 = issue_from_current &&
                              issue_data_op_alu &&
                              (alu_pass_op1 || current_alu_lsu_hold_pass_op1 ||
                               current_alu_mul_hold_pass_op1) ||
                              (issue_from_wait &&
                               issue_data_op_alu &&
                               (wait_rs1_alu_issue_bypass_now ||
                                wait_rs1_lsu_issue_bypass_now ||
                                wait_rs1_mul_issue_bypass_now));
    wire issue_alu_pass_op2 = issue_from_current &&
                              issue_data_op_alu &&
                              (alu_pass_op2 || current_alu_lsu_hold_pass_op2 ||
                               current_alu_mul_hold_pass_op2) ||
                              (issue_from_wait &&
                               issue_data_op_alu &&
                               (wait_rs2_alu_issue_bypass_now ||
                                wait_rs2_lsu_issue_bypass_now ||
                                wait_rs2_mul_issue_bypass_now));
    wire issue_mul_pass_op1 =
        (issue_from_current && (mul_pass_op1 || current_mul_src_pass_op1)) ||
        (issue_from_wait && issue_data_req_mul &&
         (wait_rs1_alu_issue_bypass_now || wait_rs1_mul_issue_bypass_now));
    wire issue_mul_pass_op2 =
        (issue_from_current && (mul_pass_op2 || current_mul_src_pass_op2)) ||
        (issue_from_wait && issue_data_req_mul &&
         (wait_rs2_alu_issue_bypass_now || wait_rs2_mul_issue_bypass_now));
    wire issue_lsu_bypass_op1 =
        (issue_from_current &&
         ((issue_data_op_alu &&
           current_alu_lsu_hold_pass_op1) ||
          (issue_data_bjp_cond_req &&
           current_bjp_lsu_hold_pass_op1))) ||
        (issue_from_wait &&
         ((issue_data_op_alu && wait_rs1_lsu_issue_bypass_now) ||
          (issue_data_bjp_cond_req && wait_rs1_lsu_issue_bypass_now)));
    wire issue_lsu_bypass_op2 =
        (issue_from_current &&
         ((issue_data_op_alu &&
           current_alu_lsu_hold_pass_op2) ||
          (issue_data_bjp_cond_req &&
           current_bjp_lsu_hold_pass_op2) ||
          (issue_is_mem_fast && current_mem_store_lsu_pass_op2))) ||
        (issue_from_wait &&
         ((issue_data_op_alu && wait_rs2_lsu_issue_bypass_now) ||
          (issue_data_bjp_cond_req && wait_rs2_lsu_issue_bypass_now) ||
          (wait_is_store && wait_rs2_lsu_issue_bypass_now)));
    wire issue_mul_bypass_op1 =
        (issue_from_current &&
         ((issue_data_op_alu && current_alu_mul_hold_pass_op1) ||
          (issue_data_bjp_cond_req && current_bjp_mul_hold_pass_op1) ||
          (issue_data_req_mul && current_mul_src_pass_op1))) ||
        (issue_from_wait &&
         ((issue_data_op_alu && wait_rs1_mul_issue_bypass_now) ||
          (issue_data_bjp_cond_req && wait_rs1_mul_issue_bypass_now) ||
          (issue_data_req_mul && wait_rs1_mul_issue_bypass_now)));
    wire issue_mul_bypass_op2 =
        (issue_from_current &&
         ((issue_data_op_alu && current_alu_mul_hold_pass_op2) ||
          (issue_data_bjp_cond_req && current_bjp_mul_hold_pass_op2) ||
          (issue_data_req_mul && current_mul_src_pass_op2) ||
          (issue_is_mem_fast && current_mem_store_mul_pass_op2))) ||
        (issue_from_wait &&
         ((issue_data_op_alu && wait_rs2_mul_issue_bypass_now) ||
          (issue_data_bjp_cond_req && wait_rs2_mul_issue_bypass_now) ||
          (issue_data_req_mul && wait_rs2_mul_issue_bypass_now) ||
          (wait_is_store && wait_rs2_mul_issue_bypass_now)));
    wire issue_alu_bypass_bank_op1 =
        issue_from_wait ? exu_alu_bypass_bank_i : hdu_alu_bypass_bank_op1;
    wire issue_alu_bypass_bank_op2 =
        issue_from_wait ? exu_alu_bypass_bank_i : hdu_alu_bypass_bank_op2;
    wire issue_lsu_bypass_bank_op1 =
        issue_from_wait ? exu_lsu_bypass_bank_i : hdu_lsu_bypass_bank_op1;
    wire issue_lsu_bypass_bank_op2 =
        issue_from_wait ? exu_lsu_bypass_bank_i : hdu_lsu_bypass_bank_op2;
    wire issue_mul_bypass_bank_op1 =
        issue_from_wait ? exu_mul_bypass_bank_i : hdu_mul_bypass_bank_op1;
    wire issue_mul_bypass_bank_op2 =
        issue_from_wait ? exu_mul_bypass_bank_i : hdu_mul_bypass_bank_op2;
    wire issue_alu_result_bank = hdu_alu_result_bank;
    wire [`REG_DATA_WIDTH-1:0] issue_pipe_rs1_rdata = issue_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] issue_pipe_rs2_rdata = issue_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] issue_alu_op1_fast =
        (issue_data_alu_info[`DECINFO_ALU_OP1PC] || issue_data_bjp_wb_req) ? issue_dec_pc :
        issue_data_alu_info[`DECINFO_ALU_LUI] ? `ZeroWord :
        issue_rs1_rdata;
    wire [`REG_DATA_WIDTH-1:0] issue_alu_op2_fast =
        issue_data_bjp_wb_req ? `REG_DATA_WIDTH'd4 :
        issue_data_bjp_cond_req ? issue_rs2_rdata :
        issue_data_op_alu ? (issue_data_alu_info[`DECINFO_ALU_OP2IMM] ? issue_dec_imm : issue_rs2_rdata) :
        `ZeroWord;
    wire [`REG_DATA_WIDTH-1:0] issue_mul_op1_fast =
        issue_data_req_mul ? issue_rs1_rdata : `ZeroWord;
    wire [`REG_DATA_WIDTH-1:0] issue_mul_op2_fast =
        issue_data_req_mul ? issue_rs2_rdata : `ZeroWord;
    wire [`REG_DATA_WIDTH-1:0] issue_div_op1_fast =
        issue_data_req_div ? issue_rs1_rdata : `ZeroWord;
    wire [`REG_DATA_WIDTH-1:0] issue_div_op2_fast =
        issue_data_req_div ? issue_rs2_rdata : `ZeroWord;
    wire [`REG_DATA_WIDTH-1:0] issue_csr_op1_fast =
        issue_data_op_csr ? (issue_data_csr_info[`DECINFO_CSR_RS1IMM] ? issue_dec_imm : issue_rs1_rdata) :
        `ZeroWord;
    wire [`REG_ADDR_WIDTH-1:0] issue_reg_waddr =
        issue_from_wait ? wait_reg_waddr :
        reg_waddr_i;
    wire [`REG_ADDR_WIDTH-1:0] issue_reg1_raddr =
        issue_from_wait ? wait_reg1_raddr :
        reg1_raddr_i;
    wire [`REG_ADDR_WIDTH-1:0] issue_reg2_raddr =
        issue_from_wait ? wait_reg2_raddr :
        reg2_raddr_i;
    wire issue_reg_we_raw =
        issue_from_wait ? wait_reg_we : reg_we_i;
    wire issue_reg_we =
        issue_accept && issue_reg_we_raw;
    wire issue_csr_we =
        issue_accept && (issue_from_wait ? wait_csr_we : csr_we_i);
    wire [`BUS_ADDR_WIDTH-1:0] issue_csr_waddr =
        issue_from_wait ? wait_csr_waddr :
        csr_waddr_i;
    wire [`BUS_ADDR_WIDTH-1:0] issue_csr_raddr =
        issue_from_wait ? wait_csr_raddr :
        csr_raddr_i;
    wire [`EX_INFO_BUS_WIDTH-1:0] issue_ex_info_bus =
        issue_from_wait ? wait_ex_info_bus :
        ex_info_bus_i;
    wire issue_is_pred_branch =
        issue_from_wait ? wait_is_pred_branch :
        is_pred_branch_i;
    wire issue_is_pred_jalr =
        issue_from_wait ? wait_is_pred_jalr :
        is_pred_jalr_i;
    wire [`INST_ADDR_WIDTH-1:0] issue_pred_target =
        issue_from_wait ? wait_pred_target :
        pred_target_i;
    wire issue_illegal_inst =
        issue_accept && (issue_from_wait ? wait_illegal_inst : illegal_inst_i);

// synthesis translate_off
`ifndef SYNTHESIS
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

    reg [`EX_INFO_BUS_WIDTH-1:0] wait_rs1_dep_ex_info_dbg;
    reg [`EX_INFO_BUS_WIDTH-1:0] wait_rs2_dep_ex_info_dbg;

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
    wire perf_issue_uses_alu_bypass = issue_alu_pass_op1 || issue_alu_pass_op2 ||
                                      issue_bjp_pass_op1 || issue_bjp_pass_op2 ||
                                      issue_mul_pass_op1 || issue_mul_pass_op2 ||
                                      issue_mem_pass_op2;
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
        end else begin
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
                if (!current_queueable) perf_load_raw_qstall_nonqueue <= perf_load_raw_qstall_nonqueue + 32'd1;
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
`endif
// synthesis translate_on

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
            for (agu_fwd_i = 0; agu_fwd_i < AGU_FORWARD_DEPTH; agu_fwd_i = agu_fwd_i + 1) begin
                agu_forward_data[agu_fwd_i] <= `ZeroWord;
            end
        end else begin
            if (commit_valid_i) begin
                agu_forward_valid[commit_id_i] <= 1'b0;
            end
            if (exu_alu_bypass_valid_i &&
                !(commit_valid_i && (commit_id_i == exu_alu_bypass_commit_id_i))) begin
                agu_forward_valid[exu_alu_bypass_commit_id_i] <= 1'b1;
                agu_forward_data[exu_alu_bypass_commit_id_i] <= exu_alu_bypass_data_i;
            end
            if (exu_lsu_bypass_valid_i &&
                !(commit_valid_i && (commit_id_i == exu_lsu_bypass_commit_id_i))) begin
                agu_forward_valid[exu_lsu_bypass_commit_id_i] <= 1'b1;
                agu_forward_data[exu_lsu_bypass_commit_id_i] <= exu_lsu_bypass_data_i;
            end
        end
    end

    // 实例化HDU模块
    hdu u_hdu (
        .clk(clk),
        .rst_n(rst_n),
        .rd_we_valid(hdu_inst_we_en),
        .flush_pop_i         (int_assert_i || hdu_flush_rollback),
        .inst_i               (inst_i),
        .inst_addr_i          (dec_pc_i),
        .rd_addr(reg_waddr_i),
        .rs1_addr(reg1_raddr_i),
        .rs2_addr(reg2_raddr_i),
        .rs1_re(rs1_re_i),
        .rs2_re(rs2_re_i),
        .rd_we(reg_we_i),
        .ex_info_bus(ex_info_bus_i),  // 连接到hdu
        .is_mem_inst_i(current_is_mem_inst),
        .mem_alu_bypass_i(mem_alu_bypass),
        .bjp_alu_bypass_i(bjp_alu_bypass),
        .lsu_load_bypass_i(exu_lsu_bypass_valid_timing),
        .lsu_load_bypass_id_i(exu_lsu_bypass_commit_id_i),
        .lsu_load_bypass_bank_i(exu_lsu_bypass_bank_i),
        .mul_bypass_i(exu_mul_bypass_valid_timing),
        .mul_bypass_id_i(exu_mul_bypass_commit_id_i),
        .mul_bypass_bank_i(exu_mul_bypass_bank_i),
        .alloc_rd_addr_i(issue_reg_waddr),
        .alloc_rd_we_i(issue_reg_we_raw),
        .alloc_ex_info_bus_i(issue_ex_info_bus),
        .alloc_inst_addr_i(issue_dec_pc),
        .alloc_inst_i(issue_inst),
        .commit_valid_i(commit_valid_i),
        .commit_id_i(commit_id_i),
        .hazard_stall_o(hdu_hazard_stall_unused),
        .commit_id_o(hdu_long_inst_id),
        .long_inst_atom_lock_o(long_inst_atom_lock_o),
        .non_alu_busy_o(hdu_non_alu_busy),
        .ordered_busy_o(hdu_ordered_busy),
        // 旁路信号输出
        .alu_pass_op1_o(alu_pass_op1),
        .alu_pass_op2_o(alu_pass_op2),
        // MUL/DIV/CSR旁路信号输出
        .mul_pass_op1_o(mul_pass_op1),
        .mul_pass_op2_o(mul_pass_op2),
        .div_pass_op1_o(div_pass_op1),
        .div_pass_op2_o(div_pass_op2),
        .bjp_pass_op1_o(hdu_bjp_pass_op1),
        .bjp_pass_op2_o(hdu_bjp_pass_op2),
        .mem_pass_op2_o(hdu_mem_pass_op2),
        .alu_bypass_bank_op1_o(hdu_alu_bypass_bank_op1),
        .alu_bypass_bank_op2_o(hdu_alu_bypass_bank_op2),
        .lsu_pass_op1_o(hdu_lsu_pass_op1),
        .lsu_pass_op2_o(hdu_lsu_pass_op2),
        .lsu_bypass_bank_op1_o(hdu_lsu_bypass_bank_op1),
        .lsu_bypass_bank_op2_o(hdu_lsu_bypass_bank_op2),
        .mul_bypass_op1_o(hdu_mul_bypass_op1),
        .mul_bypass_op2_o(hdu_mul_bypass_op2),
        .mul_bypass_bank_op1_o(hdu_mul_bypass_bank_op1),
        .mul_bypass_bank_op2_o(hdu_mul_bypass_bank_op2),
        .alu_result_bank_o(hdu_alu_result_bank),
        .raw_hazard_o(hdu_raw_hazard),
        .waw_hazard_o(hdu_waw_hazard),
        .fifo_full_o(hdu_fifo_full),
        .rs1_dep_valid_o(hdu_rs1_dep_valid),
        .rs1_dep_id_o(hdu_rs1_dep_id),
        .rs1_dep_is_alu_o(hdu_rs1_dep_is_alu),
        .rs1_dep_is_load_o(hdu_rs1_dep_is_load),
        .rs1_dep_ex_info_o(hdu_rs1_dep_ex_info),
        .rs1_dep_has_older_o(),
        .rs2_dep_valid_o(hdu_rs2_dep_valid),
        .rs2_dep_id_o(hdu_rs2_dep_id),
        .rs2_dep_is_alu_o(hdu_rs2_dep_is_alu),
        .rs2_dep_is_load_o(hdu_rs2_dep_is_load),
        .rs2_dep_ex_info_o(hdu_rs2_dep_ex_info),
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
`ifndef SYNTHESIS
            wait_rs1_dep_ex_info_dbg <=
                current_rs1_dep_issue_wait ? wait_ex_info_bus : hdu_rs1_dep_ex_info;
            wait_rs2_dep_ex_info_dbg <=
                current_rs2_dep_issue_wait ? wait_ex_info_bus : hdu_rs2_dep_ex_info;
`endif
        end
    end

    always_ff @(posedge clk) begin
        if (!dispatch_wait_update_blocked && !stall_flag_i[`CU_FLUSH] &&
            capture_current_pre) begin
            wait_dec_info_bus <= dec_info_bus_i;
            wait_dec_imm <= dec_imm_i;
            wait_dec_pc <= dec_pc_i;
            wait_inst <= inst_i;
            wait_reg_waddr <= reg_waddr_i;
            wait_reg1_raddr <= reg1_raddr_i;
            wait_reg2_raddr <= reg2_raddr_i;
            wait_reg_we <= reg_we_i;
            wait_rs1_re <= rs1_re_i;
            wait_rs2_re <= rs2_re_i;
            wait_csr_we <= csr_we_i;
            wait_csr_waddr <= csr_waddr_i;
            wait_csr_raddr <= csr_raddr_i;
            wait_ex_info_bus <= ex_info_bus_i;
            wait_is_pred_branch <= is_pred_branch_i;
            wait_is_pred_jalr <= is_pred_jalr_i;
            wait_pred_target <= pred_target_i;
            wait_illegal_inst <= illegal_inst_i;
        end
    end

    // 实例化dispatch_logic模块
    dispatch_logic u_dispatch_logic (
        .dec_info_bus_i(issue_dec_info_bus),
        .dec_imm_i     (issue_dec_imm),
        .dec_pc_i      (issue_dec_pc),
        .rs1_rdata_i   (issue_rs1_rdata),
        .mem_rs1_rdata_i(issue_mem_rs1_rdata),
        .rs2_rdata_i   (issue_rs2_rdata),
        .mem_rs2_rdata_i(issue_mem_rs2_rdata),

        // ALU信号
        .req_alu_o    (logic_req_alu),
        .alu_op1_o    (logic_alu_op1),
        .alu_op2_o    (logic_alu_op2),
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
        .bjp_next_pc_o        (logic_bjp_next_pc),

        // MUL信号
        .req_mul_o      (logic_req_mul),
        .mul_op1_o      (logic_mul_op1),
        .mul_op2_o      (logic_mul_op2),
        .mul_op_mul_o   (logic_mul_op_mul),
        .mul_op_mulh_o  (logic_mul_op_mulh),
        .mul_op_mulhsu_o(logic_mul_op_mulhsu),
        .mul_op_mulhu_o (logic_mul_op_mulhu),

        // DIV信号
        .req_div_o    (logic_req_div),
        .div_op1_o    (logic_div_op1),
        .div_op2_o    (logic_div_op2),
        .div_op_div_o (logic_div_op_div),
        .div_op_divu_o(logic_div_op_divu),
        .div_op_rem_o (logic_div_op_rem),
        .div_op_remu_o(logic_div_op_remu),

        // CSR信号
        .req_csr_o  (logic_req_csr),
        .csr_op1_o  (logic_csr_op1),
        .csr_addr_o (logic_csr_addr),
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
        .mem_addr_o    (logic_mem_addr),
        .mem_wmask_o   (logic_mem_wmask),
        .mem_wdata_o   (logic_mem_wdata),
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

// synthesis translate_off
`ifndef SYNTHESIS
    reg dispatch_dbg;
    initial dispatch_dbg = $test$plusargs("dispatch_dbg");

    always_ff @(posedge clk) begin
        if (dispatch_dbg && issue_accept && issue_req_mem_fast) begin
            $display("DISP_DBG MEM t=%0t pc=0x%08x inst=0x%08x from_wait=%0d imm=0x%08x rs1=0x%08x rs2=0x%08x addr=0x%08x raw_blocked=%0d wait_valid=%0d wait_ready=%0d",
                     $time, issue_dec_pc, issue_inst, issue_from_wait,
                     issue_dec_imm, issue_mem_rs1_rdata, issue_mem_rs2_rdata,
                     logic_mem_addr, current_raw_blocked, wait_valid, wait_ready);
        end
    end
`endif
// synthesis translate_on

    // 实例化dispatch_pipe模块
	    dispatch_pipe u_dispatch_pipe (
	        .clk         (clk),
	        .rst_n       (rst_n),
	        .stall_flag_i(dispatch_pipe_stall_flag),

        .inst_valid_i(issue_inst_valid),
        .inst_addr_i (issue_dec_pc),
        .inst_i      (issue_inst),
        .commit_id_i (hdu_long_inst_id),

        // 额外的IDU信号输入
        .reg_we_i        (issue_reg_we),
        .reg_waddr_i     (issue_reg_waddr),
        .csr_we_i        (issue_csr_we),
        .csr_waddr_i     (issue_csr_waddr),
        .csr_raddr_i     (issue_csr_raddr),
        .dec_imm_i       (issue_dec_imm),
        // 寄存rs1/rs2数据
        .rs1_rdata_i     (issue_pipe_rs1_rdata),
        .rs2_rdata_i     (issue_pipe_rs2_rdata),
        .rs1_dep_id_i     (issue_rs1_dep_id),
        .rs2_dep_id_i     (issue_rs2_dep_id),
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
        .alu_pass_op1_i(issue_alu_pass_op1),       // 连接旁路信号输入
        .alu_pass_op2_i(issue_alu_pass_op2),       // 连接旁路信号输入
        .alu_bypass_bank_op1_i(issue_alu_bypass_bank_op1),
        .alu_bypass_bank_op2_i(issue_alu_bypass_bank_op2),
        .lsu_bypass_op1_i(issue_lsu_bypass_op1),
        .lsu_bypass_op2_i(issue_lsu_bypass_op2),
        .lsu_bypass_bank_op1_i(issue_lsu_bypass_bank_op1),
        .lsu_bypass_bank_op2_i(issue_lsu_bypass_bank_op2),
        .mul_bypass_op1_i(issue_mul_bypass_op1),
        .mul_bypass_op2_i(issue_mul_bypass_op2),
        .mul_bypass_bank_op1_i(issue_mul_bypass_bank_op1),
        .mul_bypass_bank_op2_i(issue_mul_bypass_bank_op2),
        .alu_result_bank_i(issue_alu_result_bank),
        // MUL/DIV/CSR旁路信号输入
        .mul_pass_op1_i(issue_mul_pass_op1),
        .mul_pass_op2_i(issue_mul_pass_op2),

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
        .bjp_next_pc_i        (logic_bjp_next_pc),
        .bjp_pass_op1_i       (issue_bjp_pass_op1),
        .bjp_pass_op2_i       (issue_bjp_pass_op2),

        // MUL信号输入
        .req_mul_i      (logic_req_mul),
        .mul_op1_i      (issue_mul_op1_fast),
        .mul_op2_i      (issue_mul_op2_fast),
        .mul_op_mul_i   (logic_mul_op_mul),
        .mul_op_mulh_i  (logic_mul_op_mulh),
        .mul_op_mulhsu_i(logic_mul_op_mulhsu),
        .mul_op_mulhu_i (logic_mul_op_mulhu),

        // DIV信号输入
        .req_div_i    (logic_req_div),
        .div_op1_i    (issue_div_op1_fast),
        .div_op2_i    (issue_div_op2_fast),
        .div_op_div_i (logic_div_op_div),
        .div_op_divu_i(logic_div_op_divu),
        .div_op_rem_i (logic_div_op_rem),
        .div_op_remu_i(logic_div_op_remu),

        // CSR信号输入
        .req_csr_i  (logic_req_csr),
        .csr_op1_i  (issue_csr_op1_fast),
        .csr_addr_i (logic_csr_addr),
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
	        .mem_addr_i    (logic_mem_addr),
	        .mem_wdata_i   (issue_mem_rs2_rdata),
	        .mem_wmask_i   (logic_mem_wmask),
        .mem_misaligned_load_i(logic_mem_misaligned_load),
        .mem_misaligned_store_i(logic_mem_misaligned_store),
        .mem_pass_op2_i(issue_mem_pass_op2),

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
        .commit_id_o   (commit_id_o),
        .inst_valid_o  (pipe_inst_valid_o),
        // 额外的IDU信号输出
        .reg_we_o      (pipe_reg_we_o),
        .reg_waddr_o   (pipe_reg_waddr_o),
        .csr_we_o      (pipe_csr_we_o),
        .csr_waddr_o   (pipe_csr_waddr_o),
        .csr_raddr_o   (pipe_csr_raddr_o),
        .dec_imm_o     (pipe_dec_imm_o),
        // 寄存rs1/rs2数据
        .rs1_rdata_o   (pipe_rs1_rdata_o),
        .rs2_rdata_o   (pipe_rs2_rdata_o),
        .rs1_dep_id_o   (pipe_rs1_dep_id_o),
        .rs2_dep_id_o   (pipe_rs2_dep_id_o),

        // ALU信号输出
        .req_alu_o     (req_alu_o),
        .alu_op1_o     (alu_op1_o),
        .alu_op2_o     (alu_op2_o),
        .alu_op_info_o (alu_op_info_o),
        .alu_pass_op1_o(alu_pass_op1_o),  // 连接旁路信号输出
        .alu_pass_op2_o(alu_pass_op2_o),  // 连接旁路
        .alu_bypass_bank_op1_o(alu_bypass_bank_op1_o),
        .alu_bypass_bank_op2_o(alu_bypass_bank_op2_o),
        .lsu_bypass_op1_o(lsu_bypass_op1_o),
        .lsu_bypass_op2_o(lsu_bypass_op2_o),
        .lsu_bypass_bank_op1_o(lsu_bypass_bank_op1_o),
        .lsu_bypass_bank_op2_o(lsu_bypass_bank_op2_o),
        .mul_bypass_op1_o(mul_bypass_op1_o),
        .mul_bypass_op2_o(mul_bypass_op2_o),
        .mul_bypass_bank_op1_o(mul_bypass_bank_op1_o),
        .mul_bypass_bank_op2_o(mul_bypass_bank_op2_o),
        .alu_result_bank_o(alu_result_bank_o),
        // MUL/DIV/CSR旁路信号输出
        .mul_pass_op1_o(mul_pass_op1_o),
        .mul_pass_op2_o(mul_pass_op2_o),
        .div_pass_op1_o(div_pass_op1_o),
        .div_pass_op2_o(div_pass_op2_o),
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
        .bjp_next_pc_o        (bjp_next_pc_o),
        .bjp_pass_op1_o       (bjp_pass_op1_o),
        .bjp_pass_op2_o       (bjp_pass_op2_o),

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

        // 删除原有的MULDIV信号输出

        // CSR信号输出
        .req_csr_o  (req_csr_o),
        .csr_op1_o  (csr_op1_o),
        .csr_addr_o (csr_addr_o),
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
        .mem_addr_o    (mem_addr_o),
        .mem_wdata_o   (mem_wdata_o),
        .mem_wmask_o   (mem_wmask_o),
        .mem_misaligned_load_o(mem_misaligned_load_o),
        .mem_misaligned_store_o(mem_misaligned_store_o),
        .mem_pass_op2_o(mem_pass_op2_o),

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
