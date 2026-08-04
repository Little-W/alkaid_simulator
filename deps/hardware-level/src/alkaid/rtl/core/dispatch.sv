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
    parameter int PIPELINE_STAGES         = 5,
    parameter bit ENABLE_RV64            = 1'b0,
    parameter bit ENABLE_ZBA             = 1'b0,
    parameter bit ENABLE_ZBB             = 1'b0,
    parameter bit ENABLE_ZBS             = 1'b0,
    parameter bit ENABLE_ZBC             = 1'b0,
    parameter bit ENABLE_C               = 1'b0,
    parameter bit ENABLE_A               = 1'b0,
    parameter bit ENABLE_MISALIGNED_DATA = 1'b0,
    parameter bit ENABLE_LSU_HOT_CACHE   = 1'b0,
    parameter int LSU_HOT_CACHE_DEPTH    = 2,
    parameter int LSU_HOT_CACHE_WAYS     = 1,
    parameter bit ENABLE_BPU_ENHANCED    = 1'b0,
    parameter int BPU_GHR_BITS           = 2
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
    // GPR RAM value before its x0/write-through mux.  The hot-cache lookup
    // evaluates this and every registered WBU data bank in parallel.
    input wire [ `REG_DATA_WIDTH-1:0] rs1_raw_rdata_i,
    input wire [ `REG_DATA_WIDTH-1:0] rs2_rdata_i,
    input wire                        pred_taken_i,
    input wire                        is_pred_branch_i,
    input wire                        is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [BPU_GHR_BITS-1:0]     pred_ghr_i,

    // 寄存器写入信息 - 用于HDU检测冒险
    input wire [   `REG_ADDR_WIDTH-1:0] reg_waddr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] reg1_raddr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] reg2_raddr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_reg_waddr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_reg1_raddr_i,
    input wire [   `REG_ADDR_WIDTH-1:0] next_reg2_raddr_i,
    input wire                          reg_we_i,
    // rs1和rs2寄存器是否需要访问
    input wire                          rs1_re_i,
    input wire                          rs2_re_i,
    // 从IDU接收额外的CSR信号
    input wire                          csr_we_i,
    input wire [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus_i,

    // CLINT中断断言 - 用于HDU回滚弹出
    input wire int_assert_i,
    // P3 executes dispatch and EXU in the same cycle.  A synchronous trap
    // from that action may suppress its normal writeback, so its transport
    // tag must not be allocated.
    input wire stage3_sync_trap_i,

    // 写回阶段提交信号 - 用于HDU
    input wire                        commit_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire                        commit_reg_we_i,
    input wire [   `REG_ADDR_WIDTH-1:0] commit_reg_waddr_i,
    input wire [   `REG_DATA_WIDTH-1:0] commit_reg_wdata_i,
    input wire [2:0]                  commit_reg_wdata_src_sel_i,
    input wire [7:0][`REG_DATA_WIDTH-1:0]
                                      commit_reg_wdata_candidates_i,

    // P3-only WBU tag-map query.  The selected completion supplies a compact
    // transport ID; HDU returns the destination retained at allocation.
    input wire                         stage3_tag_query_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0]  stage3_tag_query_id_i,

    // EXU-local bypass release tags. Operand data stays inside EXU bypass banks.
    input wire                        exu_alu_bypass_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_alu_bypass_commit_id_i,
    input wire                        exu_alu_bypass_bank_i,
    input wire [ `REG_DATA_WIDTH-1:0] exu_alu_bypass_data_i,
    input wire                        exu_alu_agu_forward_valid_i,
    input wire [`BUS_ADDR_WIDTH-1:0]  exu_alu_agu_forward_data_i,
    input wire                        exu_lsu_bypass_valid_i,
    input wire                        exu_lsu_bypass_hot_valid_i,
    input wire                        exu_lsu_dtcm_bypass_lookahead_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_lsu_dtcm_bypass_lookahead_commit_id_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_lsu_bypass_commit_id_i,
    input wire [`BUS_ADDR_WIDTH-1:0]  exu_lsu_bypass_data_i,
    input wire [ `REG_DATA_WIDTH-1:0] exu_lsu_bypass_bank_data_i,
    input wire                        lsu_hot_cache_ready_i,
    input wire                        lsu_hot_cache_meta_valid_i,
    input wire [`BUS_ADDR_WIDTH-1:0]  lsu_hot_cache_meta_addr_i,
    input wire                        lsu_hot_cache_meta_way_i,
    input wire                        lsu_hot_cache_meta_clear_i,
    input wire                        lsu_hot_cache_meta_live_store_valid_i,
    input wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
                                      lsu_hot_cache_meta_live_store_beat_i,
    input wire                        lsu_hot_cache_meta_queued_store_valid_i,
    input wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
                                      lsu_hot_cache_meta_queued_store_beat_i,
    input wire                        lsu_hot_cache_meta_split_store_valid_i,
    input wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
                                      lsu_hot_cache_meta_split_store_beat_i,
    input wire                        lsu_hot_cache_meta_fill_valid_i,
    input wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
                                      lsu_hot_cache_meta_fill_beat_i,
    input wire                        exu_mul_bypass_valid_i,
    input wire [`COMMIT_ID_WIDTH-1:0] exu_mul_bypass_commit_id_i,
    // HDU输出信号
    output wire                        hazard_stall_o,
    output wire                        long_inst_atom_lock_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire                        wb_alloc_valid_o,
    output wire [ `REG_ADDR_WIDTH-1:0] wb_alloc_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_alloc_commit_id_o,
    // Cancels the deferred youngest allocation when a redirect rolls it
    // back before WBU's owner map consumes it.
    output wire                        wb_alloc_rollback_o,
    output wire [`COMMIT_ID_WIDTH-1:0] wb_alloc_rollback_commit_id_o,
    output wire [(1 << `COMMIT_ID_WIDTH)-1:0] stage3_arch_live_o,
    output wire                         stage3_tag_valid_o,
    output wire [ `REG_ADDR_WIDTH-1:0]  stage3_tag_waddr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pipe_inst_addr_o,
    output wire [`INST_DATA_WIDTH-1:0] pipe_inst_o,
    output wire                        pipe_inst_len_2_o,
    // 指令有效信号输出
    output wire                        pipe_inst_valid_o,
    // P3-only accepted-allocation token carried beside the direct EXU
    // payload.  The commit ID alone is not ownership proof after a flush.
    output wire                        pipe_stage3_ticket_valid_o,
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
    output wire [`ALU_RESULT_SEL_WIDTH-1:0] alu_result_sel_o,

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
    output wire [`INST_ADDR_WIDTH-1:0] bpu_lookahead_alt_pc_o,
    output wire [BPU_GHR_BITS-1:0]     bpu_lookahead_alt_ghr_o,

    // dispatch to MUL
    output wire                        req_mul_o,
    output wire                        mul_op_mul_o,
    output wire                        mul_op_mulh_o,
    output wire                        mul_op_mulhsu_o,
    output wire                        mul_op_mulhu_o,
    output wire                        mul_op_clmul_o,
    output wire                        mul_op_clmulh_o,
    output wire                        mul_op_clmulr_o,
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
    output wire                        lsu_hot_cache_hit_o,
    output wire                        lsu_hot_cache_way_o,

    // dispatch to SYS
    output wire sys_op_nop_o,
    output wire sys_op_mret_o,
    output wire sys_op_ecall_o,
    output wire sys_op_ebreak_o,
    output wire sys_op_fence_o,
    output wire sys_op_dret_o,
    output wire pred_taken_o,
    output wire is_pred_branch_o, // 预测分支信号输出
    output wire is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [BPU_GHR_BITS-1:0] pred_ghr_o,

    // 非法指令信号输出
    output wire illegal_inst_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire                         bypass_bank_op1_o,
    output wire                         bypass_bank_op2_o,
    output wire alu_result_bank_o
);

    localparam int LSU_HOT_CACHE_EPOCH_WIDTH = 1;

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
    wire                        logic_mul_op_clmul;
    wire                        logic_mul_op_clmulh;
    wire                        logic_mul_op_clmulr;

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

    wire                        logic_sys_op_nop;
    wire                        logic_sys_op_mret;
    wire                        logic_sys_op_ecall;
    wire                        logic_sys_op_ebreak;
    wire                        logic_sys_op_fence;
    wire                        logic_sys_op_dret;

    wire hdu_inst_we_en;

    // wait_valid owns the physical payload slot.  Redirect/retire events are
    // sampled into the narrow tokens below and mask that slot immediately in
    // the following cycle; the physical bit is then repaired locally.  This
    // keeps the late EXU redirect off the wait-state next-state cone.
    reg wait_valid;
    reg dispatch_flush_event_q;
    reg dispatch_int_event_q;
    reg dispatch_flush_preserve_q;
    reg wait_retire_event_q;
    reg hdu_alloc_event_q;
    reg [`COMMIT_ID_WIDTH-1:0] hdu_alloc_commit_id_q;
    reg [`DECINFO_WIDTH-1:0] wait_dec_info_bus;
    reg [`REG_DATA_WIDTH-1:0] wait_dec_imm;
    reg [`INST_ADDR_WIDTH-1:0] wait_dec_pc;
    reg [`INST_DATA_WIDTH-1:0] wait_inst;
    reg [`REG_DATA_WIDTH-1:0] wait_rs1_rdata;
    reg [`REG_DATA_WIDTH-1:0] wait_rs2_rdata;
    reg [`REG_ADDR_WIDTH-1:0] wait_reg_waddr;
    reg wait_reg_we;
    reg wait_rs1_re;
    reg [`EX_INFO_BUS_WIDTH-1:0] wait_ex_info_bus;
    reg wait_rs1_ready;
    reg wait_rs2_ready;
    reg [`COMMIT_ID_WIDTH-1:0] wait_rs1_dep_id;
    reg [`COMMIT_ID_WIDTH-1:0] wait_rs2_dep_id;
    // Capture a compact redundant decode beside the wait payload.  Re-decoding
    // wait_dec_info_bus while a producer wakes the slot otherwise sends its
    // group bits through wait-ready, issue arbitration and the dispatch/ID
    // hold cone in one cycle.  Every real capture is a subset of the local
    // payload-update window, and wait_valid protects speculative contents.
    localparam int WAIT_CTRL_GRP_ALU = 0;
    localparam int WAIT_CTRL_GRP_BJP = 1;
    localparam int WAIT_CTRL_GRP_MULDIV = 2;
    localparam int WAIT_CTRL_GRP_CSR = 3;
    localparam int WAIT_CTRL_GRP_MEM = 4;
    localparam int WAIT_CTRL_GRP_SYS = 5;
    localparam int WAIT_CTRL_EXU_BYPASS = 6;
    localparam int WAIT_CTRL_BYPASS_OP1 = 7;
    localparam int WAIT_CTRL_BYPASS_OP2 = 8;
    localparam int WAIT_CTRL_WIDTH = 9;
    reg [WAIT_CTRL_WIDTH-1:0] wait_class_ctrl_q;
    // Equality with the live wait destination is state belonging to the ID
    // payload, just like the decoded addresses themselves.  Registering it
    // at the same advance boundary keeps address decode and the wait payload
    // out of the current-cycle queue-stall cone.
    reg current_wait_rs1_match_q;
    reg current_wait_rs2_match_q;
    reg current_wait_rd_match_q;
    reg preserve_wait_on_flush;
    // In the registered profiles a redirect can arrive after a younger
    // dispatch allocation, so the delayed flush token rolls that allocation
    // back.  The three-stage profile resolves the current IF response
    // directly: no younger instruction can allocate before the same-cycle
    // redirect reaches IF.  Rolling back there would remove the branch/JAL's
    // own destination and let its later writeback commit clear a recycled
    // scoreboard slot.
    wire hdu_flush_rollback =
        (PIPELINE_STAGES != 3) &&
        dispatch_flush_event_q && hdu_alloc_event_q;

    wire wait_invalidate_event =
        dispatch_int_event_q ||
        (dispatch_flush_event_q && !dispatch_flush_preserve_q) ||
        (wait_retire_event_q && !dispatch_flush_event_q);
    wire wait_valid_live = wait_valid && !wait_invalidate_event;

    wire [`DECINFO_GRP_WIDTH-1:0] current_grp = dec_info_bus_i[`DECINFO_GRP_BUS];
    wire current_group_alu = (current_grp == `DECINFO_GRP_ALU);
    wire current_group_bjp = (current_grp == `DECINFO_GRP_BJP);
    wire current_group_muldiv = (current_grp == `DECINFO_GRP_MULDIV);
    wire current_group_csr = (current_grp == `DECINFO_GRP_CSR);
    wire current_group_mem = (current_grp == `DECINFO_GRP_MEM);
    wire current_group_sys = (current_grp == `DECINFO_GRP_SYS);
    wire current_mul_op = current_group_muldiv &&
                          dec_info_bus_i[`DECINFO_MULDIV_OP_MUL];
    wire current_bjp_jump = current_group_bjp &&
                            dec_info_bus_i[`DECINFO_BJP_JUMP];
    wire current_bjp_cond = current_group_bjp && !current_bjp_jump;
    wire current_mem_store = current_group_mem &&
                             dec_info_bus_i[`DECINFO_MEM_OP_STORE];
    wire [WAIT_CTRL_WIDTH-1:0] current_class_ctrl = {
        current_group_alu || current_bjp_cond || current_mul_op ||
            current_mem_store,
        current_group_alu || current_bjp_cond || current_mul_op,
        current_group_alu || current_mul_op,
        current_group_sys,
        current_group_mem,
        current_group_csr,
        current_group_muldiv,
        current_group_bjp,
        current_group_alu
    };
    wire current_inst_valid = inst_valid_i && ((current_grp != `DECINFO_GRP_NONE) || illegal_inst_i);
    wire current_is_mem_inst = current_group_mem;
    wire current_is_bjp_inst = current_group_bjp;
    wire current_is_load = current_is_mem_inst && dec_info_bus_i[`DECINFO_MEM_OP_LOAD];
    wire current_is_store = current_is_mem_inst && dec_info_bus_i[`DECINFO_MEM_OP_STORE];
    wire current_is_mul_inst = current_mul_op;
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

    wire wait_is_mem_inst = wait_class_ctrl_q[WAIT_CTRL_GRP_MEM];
    wire wait_is_load = wait_is_mem_inst && wait_dec_info_bus[`DECINFO_MEM_OP_LOAD];

    wire hdu_waw_blocked;
    wire hdu_fifo_full;
    wire hdu_struct_hazard;
    wire hdu_barrier_hazard;
    wire hdu_rs1_dep_blocked;
    wire hdu_rs2_dep_blocked;
    wire hdu_agu_forward_op1;
    wire hdu_agu_forward_candidate_op1;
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

    wire issue_lsu_hot_hit;
    wire issue_lsu_hot_way;
    wire issue_lsu_hot_nonraw_hit;
    wire issue_lsu_hot_nonraw_way;
    wire issue_lsu_hot_raw_hit;
    wire issue_lsu_hot_raw_way;
    wire pipe_lsu_hot_cache_hit;
    wire pipe_lsu_hot_cache_way;
    wire [LSU_HOT_CACHE_EPOCH_WIDTH-1:0] issue_lsu_hot_cache_epoch;
    wire [LSU_HOT_CACHE_EPOCH_WIDTH-1:0] pipe_lsu_hot_cache_epoch;
    wire pipe_lsu_hot_cache_meta_conflict;
    // AXI RVALID arrives too late to fan out through HDU/dispatch/IRS/WBU
    // control.  Capture a normal-load completion as a local result token.
    // Its data is already captured on the same edge by the EXU LSU bypass
    // bank, so sharing that bank avoids a second 32-bit response register.
    // Hot-cache hits retain their same-cycle bypass.
    reg exu_lsu_normal_bypass_valid_q;
    reg [`COMMIT_ID_WIDTH-1:0] exu_lsu_normal_bypass_commit_id_q;
    reg exu_lsu_dtcm_bypass_valid_q;
    reg [`COMMIT_ID_WIDTH-1:0] exu_lsu_dtcm_bypass_commit_id_q;
    wire exu_lsu_normal_bypass_raw =
        exu_lsu_bypass_valid_i && !exu_lsu_bypass_hot_valid_i &&
        !exu_lsu_dtcm_bypass_valid_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            exu_lsu_normal_bypass_valid_q <= 1'b0;
            exu_lsu_dtcm_bypass_valid_q <= 1'b0;
        end else begin
            exu_lsu_normal_bypass_valid_q <= exu_lsu_normal_bypass_raw;
            exu_lsu_dtcm_bypass_valid_q <=
                exu_lsu_dtcm_bypass_lookahead_valid_i;
        end
    end

    always_ff @(posedge clk) begin
        if (exu_lsu_normal_bypass_raw) begin
            exu_lsu_normal_bypass_commit_id_q <= exu_lsu_bypass_commit_id_i;
        end
        if (exu_lsu_dtcm_bypass_lookahead_valid_i) begin
            exu_lsu_dtcm_bypass_commit_id_q <=
                exu_lsu_dtcm_bypass_lookahead_commit_id_i;
        end
    end

    // A hot token and its commit ID are already registered in this dispatch
    // pipe.  The LSU's hot completion is exactly this token qualified by its
    // local queue readiness and the architectural interrupt kill.  Recreate
    // that one-bit completion locally instead of sending it through LSU and
    // back into the high-fanout HDU wakeup cone.  LSU still produces the data
    // and the independent WBU completion.
    wire lsu_hot_bypass_valid_local =
        ENABLE_LSU_HOT_CACHE && lsu_hot_cache_hit_o &&
        lsu_hot_cache_ready_i && !int_assert_i;

    // A DTCM token is registered from the preceding AR handshake, so it is
    // already stable during the response cycle.  The fallback delayed token
    // covers variable-latency/non-DTCM AXI reads.  Either wins over a
    // coincident new hot result; WBU still accepts that result normally.
    wire exu_lsu_bypass_valid_timing =
        exu_lsu_dtcm_bypass_valid_q ||
        exu_lsu_normal_bypass_valid_q ||
        (!(exu_lsu_dtcm_bypass_valid_q ||
           exu_lsu_normal_bypass_valid_q) &&
         lsu_hot_bypass_valid_local);
    wire [`COMMIT_ID_WIDTH-1:0] exu_lsu_bypass_commit_id_timing =
        exu_lsu_dtcm_bypass_valid_q ?
        exu_lsu_dtcm_bypass_commit_id_q :
        exu_lsu_normal_bypass_valid_q ?
        exu_lsu_normal_bypass_commit_id_q :
        commit_id_o;


    wire exu_mul_bypass_valid_timing = exu_mul_bypass_valid_i;
    wire [`COMMIT_ID_WIDTH-1:0] exu_mul_bypass_commit_id_timing =
        exu_mul_bypass_commit_id_i;
    // P3 deliberately has no EXU result-bank forwarding: a held operand is
    // released only by registered WBU completion.  Keep this gate local so a
    // future producer-valid change cannot wake a wait slot with a selector
    // whose data bank has been removed from the P3 EXU elaboration.
    wire wait_exu_bypass_allowed =
        (PIPELINE_STAGES != 3) &&
        wait_class_ctrl_q[WAIT_CTRL_EXU_BYPASS];
    wire wait_rs1_alu_bypass_now = wait_valid_live && !wait_rs1_ready &&
                                    exu_alu_bypass_valid_i &&
                                    (wait_rs1_dep_id == exu_alu_bypass_commit_id_i);
    wire wait_rs2_alu_bypass_now = wait_valid_live && !wait_rs2_ready &&
                                    exu_alu_bypass_valid_i &&
                                    (wait_rs2_dep_id == exu_alu_bypass_commit_id_i);
    wire wait_rs1_alu_issue_bypass_now =
        wait_exu_bypass_allowed && wait_rs1_alu_bypass_now;
    wire wait_rs2_alu_issue_bypass_now =
        wait_exu_bypass_allowed && wait_rs2_alu_bypass_now;
    wire wait_rs1_lsu_bypass_now = wait_valid_live && !wait_rs1_ready &&
                                    exu_lsu_bypass_valid_timing &&
                                    (wait_rs1_dep_id == exu_lsu_bypass_commit_id_timing);
    wire wait_rs2_lsu_bypass_now = wait_valid_live && !wait_rs2_ready &&
                                    exu_lsu_bypass_valid_timing &&
                                    (wait_rs2_dep_id == exu_lsu_bypass_commit_id_timing);
    wire wait_rs1_lsu_issue_bypass_now =
        wait_exu_bypass_allowed && wait_rs1_lsu_bypass_now;
    wire wait_rs2_lsu_issue_bypass_now =
        wait_exu_bypass_allowed && wait_rs2_lsu_bypass_now;
    wire wait_rs1_mul_bypass_now = wait_valid_live && !wait_rs1_ready &&
                                    exu_mul_bypass_valid_timing &&
                                    (wait_rs1_dep_id == exu_mul_bypass_commit_id_timing);
    wire wait_rs2_mul_bypass_now = wait_valid_live && !wait_rs2_ready &&
                                    exu_mul_bypass_valid_timing &&
                                    (wait_rs2_dep_id == exu_mul_bypass_commit_id_timing);
    wire wait_rs1_mul_issue_bypass_now =
        wait_exu_bypass_allowed && wait_rs1_mul_bypass_now;
    wire wait_rs2_mul_issue_bypass_now =
        wait_exu_bypass_allowed && wait_rs2_mul_bypass_now;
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
        (wait_rs1_lsu_issue_bypass_now || wait_rs1_mul_issue_bypass_now) ? 1'b0 :
        exu_alu_bypass_bank_i;
    wire wait_bypass_bank_op2 =
        (wait_rs2_lsu_issue_bypass_now || wait_rs2_mul_issue_bypass_now) ? 1'b0 :
        exu_alu_bypass_bank_i;
    localparam int AGU_FORWARD_DEPTH = (1 << `COMMIT_ID_WIDTH);
    reg [AGU_FORWARD_DEPTH-1:0] agu_forward_valid;
    reg [AGU_FORWARD_DEPTH-1:0][`BUS_ADDR_WIDTH-1:0] agu_forward_data;
    wire current_rs1_agu_forward_hold = hdu_agu_forward_op1;
    // Select the producer-indexed address and its replicated hot lookup from
    // stable scoreboard state.  agu_forward_valid still controls whether the
    // instruction may issue, but no longer sits in front of the address/tag
    // data path captured on that issue edge.
    wire current_rs1_agu_forward_candidate =
        (PIPELINE_STAGES == 3) ? 1'b0 : hdu_agu_forward_candidate_op1;
    // Form every possible current memory address beside its operand source.
    // HDU dependency selection and the GPR x0/write-through priority then mux
    // completed sums instead of sitting in front of the 32-bit carry chain.
    // The low slices of these same sums feed the parallel hot-cache lookups,
    // so the existing offset adders grow upward rather than being duplicated.
    wire current_gpr_write_through =
        commit_reg_we_i &&
        (reg1_raddr_i != `ZeroReg) &&
        (reg1_raddr_i == commit_reg_waddr_i);
    wire current_gpr_raw_selected =
        (reg1_raddr_i != `ZeroReg) &&
        !current_gpr_write_through;
    wire [`BUS_ADDR_WIDTH-1:0] current_raw_mem_addr_sum =
        rs1_raw_rdata_i[`BUS_ADDR_WIDTH-1:0] +
        dec_imm_i[`BUS_ADDR_WIDTH-1:0];
    wire [`BUS_ADDR_WIDTH-1:0] current_commit_mem_addr_sum =
        commit_reg_wdata_i[`BUS_ADDR_WIDTH-1:0] +
        dec_imm_i[`BUS_ADDR_WIDTH-1:0];
    wire [AGU_FORWARD_DEPTH-1:0][`BUS_ADDR_WIDTH-1:0]
        current_fwd_mem_addr_sum;
    for (genvar mem_fwd_id = 0;
         mem_fwd_id < AGU_FORWARD_DEPTH;
         mem_fwd_id = mem_fwd_id + 1) begin : gen_current_fwd_mem_addr
        assign current_fwd_mem_addr_sum[mem_fwd_id] =
            agu_forward_data[mem_fwd_id] +
            dec_imm_i[`BUS_ADDR_WIDTH-1:0];
    end
    wire [`BUS_ADDR_WIDTH-1:0] current_gpr_mem_addr_sum =
        (reg1_raddr_i == `ZeroReg) ?
            dec_imm_i[`BUS_ADDR_WIDTH-1:0] :
        current_gpr_write_through ? current_commit_mem_addr_sum :
                                    current_raw_mem_addr_sum;
    wire [`BUS_ADDR_WIDTH-1:0] current_mem_addr_sum =
        current_rs1_agu_forward_candidate ?
            current_fwd_mem_addr_sum[hdu_rs1_dep_id] :
            current_gpr_mem_addr_sum;
    // WAW filtering may suppress the register-file write of an older
    // producer, but a wait-slot consumer still needs its completion data.
    wire commit_wait_wakeup =
        commit_valid_i &&
        (commit_reg_we_i || (commit_reg_waddr_i != `ZeroReg));
    wire wait_rs1_agu_bypass_hold_now =
        (PIPELINE_STAGES != 3) &&
        wait_valid_live && wait_is_mem_inst && wait_rs1_re && !wait_rs1_ready &&
        agu_forward_valid[wait_rs1_dep_id];
    // WBU is the registered boundary of the three-stage profile.  Its
    // completion payload is stable for the whole following cycle, so it can
    // wake a wait-slot operand just like the GPR write-through path wakes a
    // live decode operand.
    wire stage3_wait_rs1_commit_now =
        (PIPELINE_STAGES == 3) && wait_valid_live && !wait_rs1_ready &&
        commit_wait_wakeup && (wait_rs1_dep_id == commit_id_i);
    wire stage3_wait_rs2_commit_now =
        (PIPELINE_STAGES == 3) && wait_valid_live && !wait_rs2_ready &&
        commit_wait_wakeup && (wait_rs2_dep_id == commit_id_i);
    wire wait_rs1_ready_fast = wait_rs1_ready ||
                               (|wait_bypass_src_op1) ||
                               wait_rs1_agu_bypass_hold_now ||
                               stage3_wait_rs1_commit_now;
    wire wait_rs2_ready_fast = wait_rs2_ready ||
                               (|wait_bypass_src_op2) ||
                               stage3_wait_rs2_commit_now;
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_rdata_fast =
        stage3_wait_rs1_commit_now ? commit_reg_wdata_i : wait_rs1_rdata;
    wire [`BUS_ADDR_WIDTH-1:0] wait_rs1_rdata_mem_fast =
        stage3_wait_rs1_commit_now ?
            commit_reg_wdata_i[`BUS_ADDR_WIDTH-1:0] :
        wait_rs1_agu_bypass_hold_now ?
            agu_forward_data[wait_rs1_dep_id] :
            wait_rs1_rdata[`BUS_ADDR_WIDTH-1:0];
    wire [`BUS_ADDR_WIDTH-1:0] wait_mem_addr_sum =
        wait_rs1_rdata_mem_fast +
        wait_dec_imm[`BUS_ADDR_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] wait_rs1_rdata_exu_fast =
        wait_rs1_rdata_fast;
    wire [`REG_DATA_WIDTH-1:0] wait_rs2_rdata_fast =
        stage3_wait_rs2_commit_now ? commit_reg_wdata_i : wait_rs2_rdata;
    wire [`REG_DATA_WIDTH-1:0] wait_rs2_rdata_exu_fast =
        wait_rs2_rdata_fast;

    wire wait_ready = wait_valid_live && wait_rs1_ready_fast && wait_rs2_ready_fast;
    // The registered profiles consume equality sidecars aligned with their
    // ID payload.  The direct profile has no such boundary, so compare the
    // live IF response against the wait destination.
    wire current_wait_rs1_match =
        (PIPELINE_STAGES == 3) ?
            (reg1_raddr_i == wait_reg_waddr) :
            current_wait_rs1_match_q;
    wire current_wait_rs2_match =
        (PIPELINE_STAGES == 3) ?
            (reg2_raddr_i == wait_reg_waddr) :
            current_wait_rs2_match_q;
    wire current_wait_rd_match =
        (PIPELINE_STAGES == 3) ?
            (reg_waddr_i == wait_reg_waddr) :
            current_wait_rd_match_q;
    wire current_rs1_dep_wait_queue = wait_valid_live && wait_reg_we && rs1_re_i &&
                                      current_wait_rs1_match;
    wire current_rs2_dep_wait_queue = wait_valid_live && wait_reg_we && rs2_re_i &&
                                      current_wait_rs2_match;
    wire current_dep_wait_queue = current_rs1_dep_wait_queue || current_rs2_dep_wait_queue;
    wire current_waw_wait_queue = wait_valid_live && wait_reg_we && reg_we_i &&
                                  current_wait_rd_match;
    wire wait_struct_blocked = wait_ready && wait_reg_we && hdu_fifo_full;
    wire issue_wait_pre = wait_ready && !wait_struct_blocked;
    wire current_rs1_dep_blocked = hdu_rs1_dep_blocked;
    wire current_rs2_dep_blocked = hdu_rs2_dep_blocked;
    // The HDU's aggregate RAW output adds current_inst_valid to these two
    // operand predicates.  Every consumer below is already dominated by
    // current_inst_valid/current_queueable, so retain the earlier operand
    // result and avoid sending it through the redundant validity level.
    wire current_raw_blocked = current_rs1_dep_blocked ||
                               current_rs2_dep_blocked;
    wire current_waw_blocked = hdu_waw_blocked;
    wire current_full_barrier = (current_grp == `DECINFO_GRP_SYS) ||
                                illegal_inst_i;
    wire current_struct_blocked = hdu_struct_hazard;
    wire current_nonraw_blocked = current_waw_blocked ||
                                  current_struct_blocked ||
                                  hdu_barrier_hazard;
    // The compact/default profile is strictly ordered around its single wait
    // slot.  Besides reducing area, this keeps the wait payload and branch
    // recovery cones local.  The performance profile retains the original
    // out-of-order-around-wait behavior and same-cycle producer bypasses.
    wire wait_blocks_current_order = 1'b0;
    wire current_bjp_can_pass_wait =
        (PIPELINE_STAGES != 3) &&
        wait_valid_live && !wait_ready && current_bjp_cond_compare &&
        !current_bjp_backward &&
        !current_dep_wait_queue && !current_waw_wait_queue;
    wire current_blocked_by_wait = wait_valid_live && !wait_ready &&
                                   (wait_blocks_current_order || current_is_barrier ||
                                    current_dep_wait_queue || current_waw_wait_queue) &&
                                   !current_bjp_can_pass_wait;
    wire current_can_ooo_issue =
        ((!current_is_barrier && !wait_blocks_current_order) ||
         current_bjp_can_pass_wait) &&
        !current_dep_wait_queue &&
        !current_waw_wait_queue;
    wire current_issue_window =
        (!wait_valid_live || current_can_ooo_issue) &&
        !current_blocked_by_wait;
    wire current_can_issue_if_raw_ready =
        current_inst_valid && !current_nonraw_blocked &&
        current_issue_window;
    wire issue_current_if_raw_ready =
        !issue_wait_pre && current_can_issue_if_raw_ready;
    wire issue_current_pre = !current_raw_blocked &&
                             issue_current_if_raw_ready;
    wire issue_valid_pre = issue_wait_pre || issue_current_pre;
    wire issue_from_wait = issue_wait_pre;
    wire issue_from_current = issue_current_pre;
    wire wait_slot_available = !wait_valid_live || issue_wait_pre;
    // A branch may issue around an older blocked wait-slot instruction.  The
    // registered preserve token protects that older payload during the branch
    // resolution cycle without putting the late redirect/flush signal on all
    // wait payload enables.
    // issue_current_bjp_over_wait_early intentionally ignores the current
    // late redirect.  Pair its registered token with the independently
    // sampled redirect event so a branch-shaped wrong-path input on a flush
    // edge cannot preserve anything on the following cycle.
    wire preserve_wait_payload =
        preserve_wait_on_flush && !dispatch_flush_event_q && wait_valid_live;
    wire current_queueable = current_inst_valid &&
                             !current_is_barrier &&
                             !current_waw_blocked &&
                             !current_struct_blocked;
    // The four-stage profile keeps a strictly in-order live ID token. Holding
    // a dependent instruction in ID avoids the wide wait payload and the
    // completion-ID/data sidecars whose timing assumes a registered dispatch
    // boundary.  ALU/LSU/MUL results that are genuinely available may still
    // issue through the existing EXU-local bypass paths.
    wire current_capture_window =
        (PIPELINE_STAGES == 4) ? 1'b0 :
        (wait_slot_available &&
         !preserve_wait_payload &&
         current_queueable);
    wire capture_current_if_raw_ready =
        current_capture_window && issue_wait_pre &&
        current_dep_wait_queue;
    wire capture_current_pre = current_capture_window &&
                               (current_raw_blocked ||
                                (issue_wait_pre && current_dep_wait_queue));
    // RAW readiness previously reconverged through both the issue and capture
    // cones before forming the high-fanout ID hold.  Shannon-decompose that
    // exact decision on the late RAW predicate: a blocked instruction can
    // only be accepted by the capture window, while a RAW-ready instruction
    // uses the independently computed issue/capture alternatives.  This is a
    // combinational refactor only; issue/capture tokens and cycle boundaries
    // are unchanged.
    wire queue_stall_if_raw_blocked =
        current_inst_valid && !current_capture_window;
    wire queue_stall_if_raw_ready =
        current_inst_valid && !issue_current_if_raw_ready &&
        !capture_current_if_raw_ready;
    wire queue_stall = current_raw_blocked ?
                       queue_stall_if_raw_blocked :
                       queue_stall_if_raw_ready;
    wire dispatch_wait_update_blocked = stall_flag_i[`CU_STALL_DISPATCH] ||
                                        (queue_stall && !issue_wait_pre);
    wire wait_capture_update = !dispatch_wait_update_blocked &&
                               capture_current_pre;
    // A real capture either fills an empty slot or replaces a wait instruction
    // that issues on this edge.  Therefore this is the destination that will
    // be visible beside the next ID payload after the edge.
    wire [`REG_ADDR_WIDTH-1:0] post_edge_wait_waddr =
        wait_capture_update ? reg_waddr_i : wait_reg_waddr;
    wire id_payload_advance = !stall_flag_i[`CU_STALL_ID];
    // The payload is architecturally relevant only while wait_valid is set.
    // Speculatively refresh it whenever the slot is empty, or when the old
    // wait instruction is issuing and therefore releases the slot.  Every
    // real capture is contained in this window, but its late HDU decision no
    // longer drives the clock enable of the wide wait payload registers.
    wire wait_payload_local_update =
        !wait_valid_live ||
        (issue_wait_pre &&
         !stall_flag_i[`CU_STALL_DISPATCH] &&
         !preserve_wait_payload);
    // Kept as a named observation point for the existing simulation probe.
    // Functional acceptance below uses the minimized equivalent predicates.
    wire dispatch_blocked = dispatch_wait_update_blocked ||
                            stall_flag_i[`CU_FLUSH];
    // issue_valid_pre makes the queue-stall term above provably redundant:
    // a wait-slot issue masks it through !issue_wait_pre, while a current
    // issue already requires both RAW readiness and
    // issue_current_if_raw_ready.  Keep only the independent global dispatch
    // hold on this late, high-fanout acceptance boundary.  This is a Boolean
    // refactor; issue/capture priority and cycle visibility are unchanged.
    // With no dispatch register, request validity and request acceptance must
    // be kept separate.  The direct EXU request stays asserted while its
    // producer applies backpressure, but scoreboard allocation and token
    // consumption happen only when that request is actually accepted.
    //
    // A different global hold can leave the same IF payload visible after an
    // accepted request.  Remember that *current-payload* acceptance for every
    // instruction class so ALU/branch/CSR operations cannot be reallocated or
    // redirected a second time.  A wait-slot issue is independent and must
    // not consume the current IF token.
    reg stage3_issue_consumed_q;
    wire stage3_issue_available =
        (PIPELINE_STAGES != 3) ||
        issue_from_wait ||
        !stage3_issue_consumed_q;
    wire stage3_request_valid =
        issue_valid_pre && stage3_issue_available;
    wire issue_hdu_accept =
        stage3_request_valid &&
        !stall_flag_i[`CU_STALL_DISPATCH];
    wire wait_data_capture_pre = wait_slot_available &&
                                 !preserve_wait_payload &&
                                 current_queueable;
    wire wait_data_capture_update = !stall_flag_i[`CU_STALL_DISPATCH] &&
                                    wait_data_capture_pre;
    wire issue_accept = issue_hdu_accept && !stall_flag_i[`CU_FLUSH];
    // This token is consumed only on the following cycle.  Form it from the
    // early dispatch acceptance; a coincident redirect is recorded separately
    // with the pre-edge preserve snapshot below, so it cannot create a false
    // preserve decision.
    wire issue_current_bjp_over_wait_early =
        issue_hdu_accept && issue_from_current && current_bjp_can_pass_wait;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stage3_issue_consumed_q <= 1'b0;
        end else if (PIPELINE_STAGES == 3) begin
            // A redirect replaces the IF response payload with a bubble.
            // Otherwise an ID advance installs a new token.  Acceptance of a
            // wait-slot instruction is deliberately excluded.
            if (stall_flag_i[`CU_FLUSH] || int_assert_i ||
                id_payload_advance) begin
                stage3_issue_consumed_q <= 1'b0;
            end else if (issue_hdu_accept && issue_from_current) begin
                stage3_issue_consumed_q <= 1'b1;
            end
        end else begin
            stage3_issue_consumed_q <= 1'b0;
        end
    end


    localparam [`CU_BUS_WIDTH-1:0] CU_STALL_ID_MASK =
        ({{(`CU_BUS_WIDTH-1){1'b0}}, 1'b1} << `CU_STALL_ID);
    wire [`CU_BUS_WIDTH-1:0] dispatch_pipe_stall_flag =
        issue_accept ? (stall_flag_i & ~CU_STALL_ID_MASK) : stall_flag_i;

    wire [`BUS_ADDR_WIDTH-1:0] current_rs1_mem_addr_data =
        current_rs1_agu_forward_candidate ?
            agu_forward_data[hdu_rs1_dep_id] :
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
    // A variable-latency load may complete on the same edge that a dependent
    // instruction is captured into the wait slot.  HDU deliberately retains
    // that LSU dependency for this edge; consume the committed architectural
    // value directly rather than snapshotting the stale register-file value.
    // Exclude a dependency on the older wait instruction allocated on this
    // edge: equal two-bit commit IDs do not imply the same producer.
    wire current_rs1_commit_wakeup =
        !current_rs1_dep_issue_wait && hdu_rs1_dep_valid &&
        commit_wait_wakeup && (hdu_rs1_dep_id == commit_id_i) &&
        (reg1_raddr_i != `ZeroReg) &&
        (commit_reg_waddr_i == reg1_raddr_i);
    wire current_rs2_commit_wakeup =
        !current_rs2_dep_issue_wait && hdu_rs2_dep_valid &&
        commit_wait_wakeup && (hdu_rs2_dep_id == commit_id_i) &&
        (reg2_raddr_i != `ZeroReg) &&
        (commit_reg_waddr_i == reg2_raddr_i);
    // On every real capture, blocked and bypassable are a partition of a
    // valid HDU dependency.  Readiness therefore reduces to "no dependency"
    // (plus the dependency on the older wait instruction), avoiding the late
    // capture/blocked reconvergence on the speculative prewrite endpoints.
    wire current_rs1_capture_ready =
        !current_rs1_dep_issue_wait &&
        (!hdu_rs1_dep_valid || current_rs1_commit_wakeup);
    wire current_rs2_capture_ready =
        !current_rs2_dep_issue_wait &&
        (!hdu_rs2_dep_valid || current_rs2_commit_wakeup);
    wire [`REG_DATA_WIDTH-1:0] current_rs1_wait_capture_data =
        current_rs1_commit_wakeup ? commit_reg_wdata_i :
                                    current_rs1_capture_data;
    wire [`REG_DATA_WIDTH-1:0] current_rs2_wait_capture_data =
        current_rs2_commit_wakeup ? commit_reg_wdata_i :
                                    current_rs2_capture_data;

    generate
        if (ENABLE_LSU_HOT_CACHE) begin : gen_dispatch_lsu_hot_cache
            localparam int HOT_CACHE_DEPTH_REQ =
                (LSU_HOT_CACHE_DEPTH < 1) ? 1 : LSU_HOT_CACHE_DEPTH;
            localparam int HOT_CACHE_DEPTH =
                (HOT_CACHE_DEPTH_REQ <= 1)  ? 1  :
                (HOT_CACHE_DEPTH_REQ <= 2)  ? 2  :
                (HOT_CACHE_DEPTH_REQ <= 4)  ? 4  :
                (HOT_CACHE_DEPTH_REQ <= 8)  ? 8  :
                (HOT_CACHE_DEPTH_REQ <= 16)  ? 16  :
                (HOT_CACHE_DEPTH_REQ <= 32)  ? 32  :
                (HOT_CACHE_DEPTH_REQ <= 64)  ? 64  : 128;
            localparam int HOT_CACHE_WAYS_REQ =
                (LSU_HOT_CACHE_WAYS < 2) ? 1 : 2;
            localparam int HOT_CACHE_WAYS =
                (HOT_CACHE_DEPTH <= 1) ? 1 : HOT_CACHE_WAYS_REQ;
            localparam int HOT_CACHE_SETS =
                HOT_CACHE_DEPTH / HOT_CACHE_WAYS;
            localparam int HOT_CACHE_INDEX_BITS =
                (HOT_CACHE_SETS <= 1) ? 0 : $clog2(HOT_CACHE_SETS);
            localparam int HOT_CACHE_IDX_WIDTH =
                (HOT_CACHE_INDEX_BITS == 0) ? 1 : HOT_CACHE_INDEX_BITS;
            localparam int HOT_CACHE_BYTE_BITS = $clog2(`BUS_DATA_WIDTH / 8);
            localparam int HOT_CACHE_OFFSET_BEAT_WIDTH =
                `DTCM_ADDR_WIDTH - HOT_CACHE_BYTE_BITS;
            localparam int HOT_CACHE_TAG_WIDTH =
                HOT_CACHE_OFFSET_BEAT_WIDTH - HOT_CACHE_INDEX_BITS;
            localparam int HOT_CACHE_DTCM_TAG_WIDTH =
                `BUS_ADDR_WIDTH - `DTCM_ADDR_WIDTH;
            localparam logic [`BUS_ADDR_WIDTH-1:0] HOT_CACHE_DTCM_BASE =
                `DTCM_BASE_ADDR;
            localparam logic [HOT_CACHE_DTCM_TAG_WIDTH-1:0] HOT_CACHE_DTCM_TAG =
                HOT_CACHE_DTCM_BASE[`BUS_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH];

            reg [HOT_CACHE_SETS-1:0] hot_valid0;
            reg [HOT_CACHE_SETS-1:0] hot_valid1;
            (* ram_style = "distributed" *)
            reg [HOT_CACHE_TAG_WIDTH-1:0] hot_tag0 [0:HOT_CACHE_SETS-1];
            (* ram_style = "distributed" *)
            reg [HOT_CACHE_TAG_WIDTH-1:0] hot_tag1 [0:HOT_CACHE_SETS-1];

            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] meta_hot_beat =
                lsu_hot_cache_meta_addr_i[
                    `DTCM_ADDR_WIDTH-1:HOT_CACHE_BYTE_BITS];
            wire [HOT_CACHE_IDX_WIDTH-1:0] meta_hot_idx;
            wire [HOT_CACHE_TAG_WIDTH-1:0] meta_hot_tag;
            localparam int HOT_META_LANES = 4;
            localparam int HOT_META_LIVE_STORE_LANE = 0;
            localparam int HOT_META_QUEUED_STORE_LANE = 1;
            localparam int HOT_META_SPLIT_STORE_LANE = 2;
            localparam int HOT_META_FILL_LANE = 3;
            wire [HOT_META_LANES-1:0][HOT_CACHE_IDX_WIDTH-1:0]
                meta_collision_idx;
            wire [HOT_META_LANES-1:0] meta_collision_valid = {
                lsu_hot_cache_meta_fill_valid_i,
                lsu_hot_cache_meta_split_store_valid_i,
                lsu_hot_cache_meta_queued_store_valid_i,
                lsu_hot_cache_meta_live_store_valid_i
            };

            if (HOT_CACHE_INDEX_BITS == 0) begin : gen_meta_hot_single_entry_index
                assign meta_hot_idx = {HOT_CACHE_IDX_WIDTH{1'b0}};
                assign meta_hot_tag = meta_hot_beat;
                for (genvar meta_lane = 0;
                     meta_lane < HOT_META_LANES;
                     meta_lane++) begin : gen_meta_collision_single_entry_index
                    assign meta_collision_idx[meta_lane] =
                        {HOT_CACHE_IDX_WIDTH{1'b0}};
                end
            end else begin : gen_meta_hot_multi_entry_index
                assign meta_hot_idx =
                    meta_hot_beat[HOT_CACHE_INDEX_BITS-1:0];
                assign meta_hot_tag =
                    meta_hot_beat[
                        HOT_CACHE_OFFSET_BEAT_WIDTH-1:HOT_CACHE_INDEX_BITS];
                assign meta_collision_idx[HOT_META_LIVE_STORE_LANE] =
                    lsu_hot_cache_meta_live_store_beat_i[
                        HOT_CACHE_INDEX_BITS-1:0];
                assign meta_collision_idx[HOT_META_QUEUED_STORE_LANE] =
                    lsu_hot_cache_meta_queued_store_beat_i[
                        HOT_CACHE_INDEX_BITS-1:0];
                assign meta_collision_idx[HOT_META_SPLIT_STORE_LANE] =
                    lsu_hot_cache_meta_split_store_beat_i[
                        HOT_CACHE_INDEX_BITS-1:0];
                assign meta_collision_idx[HOT_META_FILL_LANE] =
                    lsu_hot_cache_meta_fill_beat_i[
                        HOT_CACHE_INDEX_BITS-1:0];
            end

            // The LSU metadata event used to drive every replicated tag-RAM
            // write enable directly.  Queue it locally for one cycle so those
            // global writes start at dispatch registers.  Each lookup overlays
            // this pending event on the stored directory, preserving the exact
            // post-edge directory view (including fill visibility and clears)
            // while the physical RAM catches up on the following edge.
            reg hot_meta_event_valid_q;
            reg hot_meta_event_clear_q;
            reg hot_meta_event_full_q;
            reg [HOT_CACHE_IDX_WIDTH-1:0] hot_meta_event_idx_q;
            reg [HOT_CACHE_TAG_WIDTH-1:0] hot_meta_event_tag_q;
            reg hot_meta_event_way_q;
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    hot_meta_event_valid_q <= 1'b0;
                    hot_meta_event_clear_q <= 1'b0;
                    hot_meta_event_full_q <= 1'b0;
                    hot_meta_event_idx_q <= {HOT_CACHE_IDX_WIDTH{1'b0}};
                    hot_meta_event_tag_q <= {HOT_CACHE_TAG_WIDTH{1'b0}};
                    hot_meta_event_way_q <= 1'b0;
                end else begin
                    hot_meta_event_valid_q <=
                        lsu_hot_cache_meta_clear_i ||
                        lsu_hot_cache_meta_valid_i;
                    hot_meta_event_clear_q <= lsu_hot_cache_meta_clear_i;
                    hot_meta_event_full_q <=
                        lsu_hot_cache_meta_clear_i &&
                        !lsu_hot_cache_meta_valid_i;
                    if (lsu_hot_cache_meta_valid_i) begin
                        hot_meta_event_idx_q <= meta_hot_idx;
                        hot_meta_event_tag_q <= meta_hot_tag;
                        hot_meta_event_way_q <= lsu_hot_cache_meta_way_i;
                    end
                end
            end

            // The raw register-file RAM value, same-cycle architectural write
            // data and every retained AGU-forward value have independent
            // offset adders/read ports.  Their selection is delayed until each
            // lookup has produced its one-bit token.  In particular, the GPR
            // address-match/write-through mux no longer precedes this adder and
            // directory RAM read.
            wire [`DTCM_ADDR_WIDTH-1:0] current_hot_base_offset =
                rs1_raw_rdata_i[`DTCM_ADDR_WIDTH-1:0];
            wire [`DTCM_ADDR_WIDTH-1:0] current_hot_offset =
                current_raw_mem_addr_sum[`DTCM_ADDR_WIDTH-1:0];
            wire current_hot_offset_wrap =
                dec_imm_i[`REG_DATA_WIDTH-1] ?
                    (current_hot_offset > current_hot_base_offset) :
                    (current_hot_offset < current_hot_base_offset);
            wire current_hot_cacheable =
                !current_hot_offset_wrap &&
                (rs1_raw_rdata_i[
                    `BUS_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                 HOT_CACHE_DTCM_TAG);
            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] current_hot_beat =
                current_hot_offset[
                    `DTCM_ADDR_WIDTH-1:HOT_CACHE_BYTE_BITS];
            wire [HOT_CACHE_IDX_WIDTH-1:0] current_hot_idx;
            wire [HOT_CACHE_TAG_WIDTH-1:0] current_hot_tag;

            if (HOT_CACHE_INDEX_BITS == 0) begin : gen_current_hot_single_entry_index
                assign current_hot_idx = {HOT_CACHE_IDX_WIDTH{1'b0}};
                assign current_hot_tag = current_hot_beat;
            end else begin : gen_current_hot_multi_entry_index
                assign current_hot_idx = current_hot_beat[HOT_CACHE_INDEX_BITS-1:0];
                assign current_hot_tag =
                    current_hot_beat[HOT_CACHE_OFFSET_BEAT_WIDTH-1:HOT_CACHE_INDEX_BITS];
            end

            wire current_hot_match0;
            wire current_hot_match1;
            hot_cache_pending_match #(
                .TAG_WIDTH(HOT_CACHE_TAG_WIDTH),
                .IDX_WIDTH(HOT_CACHE_IDX_WIDTH),
                .WAYS(HOT_CACHE_WAYS)
            ) u_current_hot_pending_match (
                .lookup_cacheable_i(current_hot_cacheable),
                .lookup_idx_i(current_hot_idx),
                .lookup_tag_i(current_hot_tag),
                .stored_valid0_i(hot_valid0[current_hot_idx]),
                .stored_tag0_i(hot_tag0[current_hot_idx]),
                .stored_valid1_i(hot_valid1[current_hot_idx]),
                .stored_tag1_i(hot_tag1[current_hot_idx]),
                .pending_valid_i(hot_meta_event_valid_q),
                .pending_clear_i(hot_meta_event_clear_q),
                .pending_full_i(hot_meta_event_full_q),
                .pending_idx_i(hot_meta_event_idx_q),
                .pending_tag_i(hot_meta_event_tag_q),
                .pending_way_i(hot_meta_event_way_q),
                .match0_o(current_hot_match0),
                .match1_o(current_hot_match1)
            );
            wire current_hot_match = current_hot_match0 || current_hot_match1;
            wire current_hot_way = current_hot_match1 && !current_hot_match0;

            wire current_hot_misaligned_load =
                (dec_info_bus_i[`DECINFO_MEM_LW] &&
                 (current_hot_offset[1:0] != 2'b00)) ||
                ((dec_info_bus_i[`DECINFO_MEM_LH] ||
                  dec_info_bus_i[`DECINFO_MEM_LHU]) &&
                 current_hot_offset[0]) ||
                (ENABLE_RV64 && dec_info_bus_i[`DECINFO_MEM_LWU] &&
                 (current_hot_offset[1:0] != 2'b00)) ||
                (ENABLE_RV64 && dec_info_bus_i[`DECINFO_MEM_LD] &&
                 (current_hot_offset[2:0] != 3'b000));
            wire current_hot_load_candidate =
                current_is_load &&
                !current_hot_misaligned_load &&
                !(ENABLE_A && dec_info_bus_i[`DECINFO_MEM_AMO]);

            // The GPR's architectural read value gives x0 priority, then
            // forwards a coincident WBU write, then returns the raw RAM word.
            // WBU's output data used to put its late source mux in front of
            // this address adder and directory lookup.  Evaluate every one of
            // WBU's already-registered data banks independently and defer the
            // source choice to three vectors of one-bit lookup results.
            wire [7:0] commit_src_hot_load_candidate;
            wire [7:0] commit_src_hot_hit_candidate;
            wire [7:0] commit_src_hot_way_candidate;
            wire [HOT_META_LANES-1:0][7:0]
                commit_src_hot_idx_match;
            assign commit_src_hot_load_candidate[0] = 1'b0;
            assign commit_src_hot_hit_candidate[0] = 1'b0;
            assign commit_src_hot_way_candidate[0] = 1'b0;
            for (genvar meta_lane = 0;
                 meta_lane < HOT_META_LANES;
                 meta_lane++) begin : gen_commit_meta_collision_zero
                assign commit_src_hot_idx_match[meta_lane][0] = 1'b0;
            end

            for (genvar commit_hot_src = 1;
                 commit_hot_src < 8;
                 commit_hot_src = commit_hot_src + 1) begin : gen_commit_hot_lookup
                wire [`REG_DATA_WIDTH-1:0] commit_src_wdata =
                    commit_reg_wdata_candidates_i[commit_hot_src];
                wire [`DTCM_ADDR_WIDTH-1:0] commit_hot_base_offset =
                    commit_src_wdata[`DTCM_ADDR_WIDTH-1:0];
                wire [`DTCM_ADDR_WIDTH-1:0] commit_hot_offset =
                    commit_hot_base_offset +
                    dec_imm_i[`DTCM_ADDR_WIDTH-1:0];
                wire commit_hot_offset_wrap =
                    dec_imm_i[`REG_DATA_WIDTH-1] ?
                        (commit_hot_offset > commit_hot_base_offset) :
                        (commit_hot_offset < commit_hot_base_offset);
                wire commit_hot_cacheable =
                    !commit_hot_offset_wrap &&
                    (commit_src_wdata[
                        `BUS_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                     HOT_CACHE_DTCM_TAG);
                wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] commit_hot_beat =
                    commit_hot_offset[
                        `DTCM_ADDR_WIDTH-1:HOT_CACHE_BYTE_BITS];
                wire [HOT_CACHE_IDX_WIDTH-1:0] commit_hot_idx;
                wire [HOT_CACHE_TAG_WIDTH-1:0] commit_hot_tag;

                if (HOT_CACHE_INDEX_BITS == 0) begin : gen_single_entry_index
                    assign commit_hot_idx = {HOT_CACHE_IDX_WIDTH{1'b0}};
                    assign commit_hot_tag = commit_hot_beat;
                end else begin : gen_multi_entry_index
                    assign commit_hot_idx =
                        commit_hot_beat[HOT_CACHE_INDEX_BITS-1:0];
                    assign commit_hot_tag =
                        commit_hot_beat[
                            HOT_CACHE_OFFSET_BEAT_WIDTH-1:
                            HOT_CACHE_INDEX_BITS];
                end

                wire commit_hot_match0;
                wire commit_hot_match1;
                hot_cache_pending_match #(
                    .TAG_WIDTH(HOT_CACHE_TAG_WIDTH),
                    .IDX_WIDTH(HOT_CACHE_IDX_WIDTH),
                    .WAYS(HOT_CACHE_WAYS)
                ) u_commit_hot_pending_match (
                    .lookup_cacheable_i(commit_hot_cacheable),
                    .lookup_idx_i(commit_hot_idx),
                    .lookup_tag_i(commit_hot_tag),
                    .stored_valid0_i(hot_valid0[commit_hot_idx]),
                    .stored_tag0_i(hot_tag0[commit_hot_idx]),
                    .stored_valid1_i(hot_valid1[commit_hot_idx]),
                    .stored_tag1_i(hot_tag1[commit_hot_idx]),
                    .pending_valid_i(hot_meta_event_valid_q),
                    .pending_clear_i(hot_meta_event_clear_q),
                    .pending_full_i(hot_meta_event_full_q),
                    .pending_idx_i(hot_meta_event_idx_q),
                    .pending_tag_i(hot_meta_event_tag_q),
                    .pending_way_i(hot_meta_event_way_q),
                    .match0_o(commit_hot_match0),
                    .match1_o(commit_hot_match1)
                );
                wire commit_hot_match =
                    commit_hot_match0 || commit_hot_match1;
                wire commit_hot_misaligned_load =
                    (dec_info_bus_i[`DECINFO_MEM_LW] &&
                     (commit_hot_offset[1:0] != 2'b00)) ||
                    ((dec_info_bus_i[`DECINFO_MEM_LH] ||
                      dec_info_bus_i[`DECINFO_MEM_LHU]) &&
                     commit_hot_offset[0]) ||
                    (ENABLE_RV64 && dec_info_bus_i[`DECINFO_MEM_LWU] &&
                     (commit_hot_offset[1:0] != 2'b00)) ||
                    (ENABLE_RV64 && dec_info_bus_i[`DECINFO_MEM_LD] &&
                     (commit_hot_offset[2:0] != 3'b000));
                assign commit_src_hot_load_candidate[commit_hot_src] =
                    current_is_load &&
                    !commit_hot_misaligned_load &&
                    !(ENABLE_A && dec_info_bus_i[`DECINFO_MEM_AMO]);
                assign commit_src_hot_hit_candidate[commit_hot_src] =
                    commit_src_hot_load_candidate[commit_hot_src] &&
                    commit_hot_match;
                assign commit_src_hot_way_candidate[commit_hot_src] =
                    commit_hot_match1 && !commit_hot_match0;
                for (genvar meta_lane = 0;
                     meta_lane < HOT_META_LANES;
                     meta_lane++) begin : gen_meta_collision_match
                    assign commit_src_hot_idx_match
                        [meta_lane][commit_hot_src] =
                        meta_collision_idx[meta_lane] == commit_hot_idx;
                end
            end

            wire commit_hot_load_candidate =
                commit_src_hot_load_candidate[commit_reg_wdata_src_sel_i];
            wire commit_hot_load_hit_candidate =
                commit_src_hot_hit_candidate[commit_reg_wdata_src_sel_i];
            wire commit_hot_way =
                commit_src_hot_way_candidate[commit_reg_wdata_src_sel_i];
            wire [HOT_META_LANES-1:0] commit_hot_idx_match;
            for (genvar meta_lane = 0;
                 meta_lane < HOT_META_LANES;
                 meta_lane++) begin : gen_commit_meta_collision_select
                assign commit_hot_idx_match[meta_lane] =
                    commit_src_hot_idx_match[meta_lane]
                        [commit_reg_wdata_src_sel_i];
            end

            // There are only 2**COMMIT_ID_WIDTH retained AGU values (four in the
            // KC705 configuration).  Replicating this small distributed tag RAM
            // once per retained value is deliberately cheaper than putting the
            // late HDU dependency-id mux in front of an offset adder and RAM read.
            // The valid vectors remain shared; their independent indexed reads
            // contain no HDU/dependency-id signal.
            wire [AGU_FORWARD_DEPTH-1:0] current_fwd_hot_load_candidate;
            wire [AGU_FORWARD_DEPTH-1:0] current_fwd_hot_hit_candidate;
            wire [AGU_FORWARD_DEPTH-1:0] current_fwd_hot_way_candidate;
            wire [HOT_META_LANES-1:0][AGU_FORWARD_DEPTH-1:0]
                current_fwd_hot_idx_match;
            wire [AGU_FORWARD_DEPTH-1:0] wait_fwd_hot_load_candidate;
            wire [AGU_FORWARD_DEPTH-1:0] wait_fwd_hot_hit_candidate;
            wire [AGU_FORWARD_DEPTH-1:0] wait_fwd_hot_way_candidate;
            wire [HOT_META_LANES-1:0][AGU_FORWARD_DEPTH-1:0]
                wait_fwd_hot_idx_match;
            for (genvar hot_fwd_id = 0;
                 hot_fwd_id < AGU_FORWARD_DEPTH;
                 hot_fwd_id = hot_fwd_id + 1) begin : gen_current_fwd_hot_lookup
                wire [`DTCM_ADDR_WIDTH-1:0] fwd_hot_base_offset =
                    agu_forward_data[hot_fwd_id][`DTCM_ADDR_WIDTH-1:0];
                wire [`DTCM_ADDR_WIDTH-1:0] fwd_hot_offset =
                    current_fwd_mem_addr_sum[hot_fwd_id]
                        [`DTCM_ADDR_WIDTH-1:0];
                wire fwd_hot_offset_wrap =
                    dec_imm_i[`REG_DATA_WIDTH-1] ?
                        (fwd_hot_offset > fwd_hot_base_offset) :
                        (fwd_hot_offset < fwd_hot_base_offset);
                wire fwd_hot_cacheable =
                    !fwd_hot_offset_wrap &&
                    (agu_forward_data[hot_fwd_id][
                        `BUS_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                     HOT_CACHE_DTCM_TAG);
                wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] fwd_hot_beat =
                    fwd_hot_offset[
                        `DTCM_ADDR_WIDTH-1:HOT_CACHE_BYTE_BITS];
                wire [HOT_CACHE_IDX_WIDTH-1:0] fwd_hot_idx;
                wire [HOT_CACHE_TAG_WIDTH-1:0] fwd_hot_tag;

                if (HOT_CACHE_INDEX_BITS == 0) begin : gen_single_entry_index
                    assign fwd_hot_idx = {HOT_CACHE_IDX_WIDTH{1'b0}};
                    assign fwd_hot_tag = fwd_hot_beat;
                end else begin : gen_multi_entry_index
                    assign fwd_hot_idx =
                        fwd_hot_beat[HOT_CACHE_INDEX_BITS-1:0];
                    assign fwd_hot_tag =
                        fwd_hot_beat[
                            HOT_CACHE_OFFSET_BEAT_WIDTH-1:HOT_CACHE_INDEX_BITS];
                end

                (* ram_style = "distributed" *)
                reg [HOT_CACHE_TAG_WIDTH-1:0]
                    fwd_hot_tag0 [0:HOT_CACHE_SETS-1];
                (* ram_style = "distributed" *)
                reg [HOT_CACHE_TAG_WIDTH-1:0]
                    fwd_hot_tag1 [0:HOT_CACHE_SETS-1];

                wire fwd_hot_match0;
                wire fwd_hot_match1;
                hot_cache_pending_match #(
                    .TAG_WIDTH(HOT_CACHE_TAG_WIDTH),
                    .IDX_WIDTH(HOT_CACHE_IDX_WIDTH),
                    .WAYS(HOT_CACHE_WAYS)
                ) u_fwd_hot_pending_match (
                    .lookup_cacheable_i(fwd_hot_cacheable),
                    .lookup_idx_i(fwd_hot_idx),
                    .lookup_tag_i(fwd_hot_tag),
                    .stored_valid0_i(hot_valid0[fwd_hot_idx]),
                    .stored_tag0_i(fwd_hot_tag0[fwd_hot_idx]),
                    .stored_valid1_i(hot_valid1[fwd_hot_idx]),
                    .stored_tag1_i(fwd_hot_tag1[fwd_hot_idx]),
                    .pending_valid_i(hot_meta_event_valid_q),
                    .pending_clear_i(hot_meta_event_clear_q),
                    .pending_full_i(hot_meta_event_full_q),
                    .pending_idx_i(hot_meta_event_idx_q),
                    .pending_tag_i(hot_meta_event_tag_q),
                    .pending_way_i(hot_meta_event_way_q),
                    .match0_o(fwd_hot_match0),
                    .match1_o(fwd_hot_match1)
                );
                wire fwd_hot_match = fwd_hot_match0 || fwd_hot_match1;
                wire fwd_hot_misaligned_load =
                    (dec_info_bus_i[`DECINFO_MEM_LW] &&
                     (fwd_hot_offset[1:0] != 2'b00)) ||
                    ((dec_info_bus_i[`DECINFO_MEM_LH] ||
                      dec_info_bus_i[`DECINFO_MEM_LHU]) &&
                     fwd_hot_offset[0]) ||
                    (ENABLE_RV64 && dec_info_bus_i[`DECINFO_MEM_LWU] &&
                     (fwd_hot_offset[1:0] != 2'b00)) ||
                    (ENABLE_RV64 && dec_info_bus_i[`DECINFO_MEM_LD] &&
                     (fwd_hot_offset[2:0] != 3'b000));
                wire fwd_hot_load_candidate =
                    current_is_load &&
                    !fwd_hot_misaligned_load &&
                    !(ENABLE_A && dec_info_bus_i[`DECINFO_MEM_AMO]);

                assign current_fwd_hot_load_candidate[hot_fwd_id] =
                    fwd_hot_load_candidate;
                assign current_fwd_hot_hit_candidate[hot_fwd_id] =
                    current_fwd_hot_load_candidate[hot_fwd_id] &&
                    fwd_hot_match;
                assign current_fwd_hot_way_candidate[hot_fwd_id] =
                    fwd_hot_match1 && !fwd_hot_match0;
                for (genvar meta_lane = 0;
                     meta_lane < HOT_META_LANES;
                     meta_lane++) begin : gen_current_meta_collision_match
                    assign current_fwd_hot_idx_match
                        [meta_lane][hot_fwd_id] =
                        meta_collision_idx[meta_lane] == fwd_hot_idx;
                end

                // A held load may wake from any retained AGU producer.  Its
                // dependency-valid bit used to select agu_forward_data before
                // the offset adder and directory read.  Evaluate every small
                // producer bank with the held immediate in parallel instead;
                // the late valid/id pair selects only the resulting hit token.
                wire [`DTCM_ADDR_WIDTH-1:0] wait_fwd_hot_base_offset =
                    agu_forward_data[hot_fwd_id][`DTCM_ADDR_WIDTH-1:0];
                wire [`DTCM_ADDR_WIDTH-1:0] wait_fwd_hot_offset =
                    wait_fwd_hot_base_offset +
                    wait_dec_imm[`DTCM_ADDR_WIDTH-1:0];
                wire wait_fwd_hot_offset_wrap =
                    wait_dec_imm[`REG_DATA_WIDTH-1] ?
                        (wait_fwd_hot_offset > wait_fwd_hot_base_offset) :
                        (wait_fwd_hot_offset < wait_fwd_hot_base_offset);
                wire wait_fwd_hot_cacheable =
                    !wait_fwd_hot_offset_wrap &&
                    (agu_forward_data[hot_fwd_id][
                        `BUS_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                     HOT_CACHE_DTCM_TAG);
                wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] wait_fwd_hot_beat =
                    wait_fwd_hot_offset[
                        `DTCM_ADDR_WIDTH-1:HOT_CACHE_BYTE_BITS];
                wire [HOT_CACHE_IDX_WIDTH-1:0] wait_fwd_hot_idx;
                wire [HOT_CACHE_TAG_WIDTH-1:0] wait_fwd_hot_tag;

                if (HOT_CACHE_INDEX_BITS == 0) begin : gen_wait_single_entry_index
                    assign wait_fwd_hot_idx = {HOT_CACHE_IDX_WIDTH{1'b0}};
                    assign wait_fwd_hot_tag = wait_fwd_hot_beat;
                end else begin : gen_wait_multi_entry_index
                    assign wait_fwd_hot_idx =
                        wait_fwd_hot_beat[HOT_CACHE_INDEX_BITS-1:0];
                    assign wait_fwd_hot_tag =
                        wait_fwd_hot_beat[
                            HOT_CACHE_OFFSET_BEAT_WIDTH-1:HOT_CACHE_INDEX_BITS];
                end

                wire wait_fwd_hot_match0;
                wire wait_fwd_hot_match1;
                hot_cache_pending_match #(
                    .TAG_WIDTH(HOT_CACHE_TAG_WIDTH),
                    .IDX_WIDTH(HOT_CACHE_IDX_WIDTH),
                    .WAYS(HOT_CACHE_WAYS)
                ) u_wait_fwd_hot_pending_match (
                    .lookup_cacheable_i(wait_fwd_hot_cacheable),
                    .lookup_idx_i(wait_fwd_hot_idx),
                    .lookup_tag_i(wait_fwd_hot_tag),
                    .stored_valid0_i(hot_valid0[wait_fwd_hot_idx]),
                    .stored_tag0_i(fwd_hot_tag0[wait_fwd_hot_idx]),
                    .stored_valid1_i(hot_valid1[wait_fwd_hot_idx]),
                    .stored_tag1_i(fwd_hot_tag1[wait_fwd_hot_idx]),
                    .pending_valid_i(hot_meta_event_valid_q),
                    .pending_clear_i(hot_meta_event_clear_q),
                    .pending_full_i(hot_meta_event_full_q),
                    .pending_idx_i(hot_meta_event_idx_q),
                    .pending_tag_i(hot_meta_event_tag_q),
                    .pending_way_i(hot_meta_event_way_q),
                    .match0_o(wait_fwd_hot_match0),
                    .match1_o(wait_fwd_hot_match1)
                );
                wire wait_fwd_hot_match =
                    wait_fwd_hot_match0 || wait_fwd_hot_match1;
                wire wait_fwd_hot_misaligned_load =
                    (wait_dec_info_bus[`DECINFO_MEM_LW] &&
                     (wait_fwd_hot_offset[1:0] != 2'b00)) ||
                    ((wait_dec_info_bus[`DECINFO_MEM_LH] ||
                      wait_dec_info_bus[`DECINFO_MEM_LHU]) &&
                     wait_fwd_hot_offset[0]) ||
                    (ENABLE_RV64 && wait_dec_info_bus[`DECINFO_MEM_LWU] &&
                     (wait_fwd_hot_offset[1:0] != 2'b00)) ||
                    (ENABLE_RV64 && wait_dec_info_bus[`DECINFO_MEM_LD] &&
                     (wait_fwd_hot_offset[2:0] != 3'b000));
                wire wait_fwd_hot_load_eligible =
                    wait_is_load &&
                    !wait_fwd_hot_misaligned_load &&
                    !(ENABLE_A && wait_dec_info_bus[`DECINFO_MEM_AMO]);

                assign wait_fwd_hot_load_candidate[hot_fwd_id] =
                    wait_fwd_hot_load_eligible;
                assign wait_fwd_hot_hit_candidate[hot_fwd_id] =
                    wait_fwd_hot_load_eligible && wait_fwd_hot_match;
                assign wait_fwd_hot_way_candidate[hot_fwd_id] =
                    wait_fwd_hot_match1 && !wait_fwd_hot_match0;
                for (genvar meta_lane = 0;
                     meta_lane < HOT_META_LANES;
                     meta_lane++) begin : gen_wait_meta_collision_match
                    assign wait_fwd_hot_idx_match
                        [meta_lane][hot_fwd_id] =
                        meta_collision_idx[meta_lane] == wait_fwd_hot_idx;
                end

                always_ff @(posedge clk) begin
                    if (hot_meta_event_valid_q &&
                        !hot_meta_event_clear_q) begin
                        if ((HOT_CACHE_WAYS == 2) &&
                            hot_meta_event_way_q) begin
                            fwd_hot_tag1[hot_meta_event_idx_q] <=
                                hot_meta_event_tag_q;
                        end else begin
                            fwd_hot_tag0[hot_meta_event_idx_q] <=
                                hot_meta_event_tag_q;
                        end
                    end
                end
            end

            // Keep the resolved operand lookup independent from the retained
            // AGU banks above.  A wakeup-valid bit therefore cannot select the
            // address feeding this adder or directory RAM.
            wire wait_hot_base_ready =
                wait_rs1_ready;
            wire [`BUS_ADDR_WIDTH-1:0] wait_hot_base =
                wait_rs1_rdata[`BUS_ADDR_WIDTH-1:0];
            wire [`DTCM_ADDR_WIDTH-1:0] wait_hot_base_offset =
                wait_hot_base[`DTCM_ADDR_WIDTH-1:0];
            wire [`DTCM_ADDR_WIDTH-1:0] wait_hot_offset =
                wait_hot_base_offset +
                wait_dec_imm[`DTCM_ADDR_WIDTH-1:0];
            wire wait_hot_offset_wrap =
                wait_dec_imm[`REG_DATA_WIDTH-1] ?
                    (wait_hot_offset > wait_hot_base_offset) :
                    (wait_hot_offset < wait_hot_base_offset);
            wire wait_hot_cacheable =
                wait_hot_base_ready && !wait_hot_offset_wrap &&
                (wait_hot_base[`BUS_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                 HOT_CACHE_DTCM_TAG);
            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] wait_hot_beat =
                wait_hot_offset[`DTCM_ADDR_WIDTH-1:HOT_CACHE_BYTE_BITS];
            wire [HOT_CACHE_IDX_WIDTH-1:0] wait_hot_idx;
            wire [HOT_CACHE_TAG_WIDTH-1:0] wait_hot_tag;

            if (HOT_CACHE_INDEX_BITS == 0) begin : gen_wait_hot_single_entry_index
                assign wait_hot_idx = {HOT_CACHE_IDX_WIDTH{1'b0}};
                assign wait_hot_tag = wait_hot_beat;
            end else begin : gen_wait_hot_multi_entry_index
                assign wait_hot_idx = wait_hot_beat[HOT_CACHE_INDEX_BITS-1:0];
                assign wait_hot_tag =
                    wait_hot_beat[HOT_CACHE_OFFSET_BEAT_WIDTH-1:HOT_CACHE_INDEX_BITS];
            end

            wire wait_hot_match0;
            wire wait_hot_match1;
            hot_cache_pending_match #(
                .TAG_WIDTH(HOT_CACHE_TAG_WIDTH),
                .IDX_WIDTH(HOT_CACHE_IDX_WIDTH),
                .WAYS(HOT_CACHE_WAYS)
            ) u_wait_hot_pending_match (
                .lookup_cacheable_i(wait_hot_cacheable),
                .lookup_idx_i(wait_hot_idx),
                .lookup_tag_i(wait_hot_tag),
                .stored_valid0_i(hot_valid0[wait_hot_idx]),
                .stored_tag0_i(hot_tag0[wait_hot_idx]),
                .stored_valid1_i(hot_valid1[wait_hot_idx]),
                .stored_tag1_i(hot_tag1[wait_hot_idx]),
                .pending_valid_i(hot_meta_event_valid_q),
                .pending_clear_i(hot_meta_event_clear_q),
                .pending_full_i(hot_meta_event_full_q),
                .pending_idx_i(hot_meta_event_idx_q),
                .pending_tag_i(hot_meta_event_tag_q),
                .pending_way_i(hot_meta_event_way_q),
                .match0_o(wait_hot_match0),
                .match1_o(wait_hot_match1)
            );
            wire wait_hot_match = wait_hot_match0 || wait_hot_match1;
            wire wait_hot_way = wait_hot_match1 && !wait_hot_match0;
            wire wait_hot_misaligned =
                (wait_dec_info_bus[`DECINFO_MEM_LW] &&
                 (wait_hot_offset[1:0] != 2'b00)) ||
                ((wait_dec_info_bus[`DECINFO_MEM_LH] ||
                  wait_dec_info_bus[`DECINFO_MEM_LHU]) &&
                 wait_hot_offset[0]) ||
                (ENABLE_RV64 && wait_dec_info_bus[`DECINFO_MEM_LWU] &&
                 (wait_hot_offset[1:0] != 2'b00)) ||
                (ENABLE_RV64 && wait_dec_info_bus[`DECINFO_MEM_LD] &&
                 (wait_hot_offset[2:0] != 3'b000));
            wire wait_hot_load_candidate =
                wait_is_load &&
                !wait_hot_misaligned &&
                !(ENABLE_A && wait_dec_info_bus[`DECINFO_MEM_AMO]);
            wire wait_hot_fwd_selected = wait_rs1_agu_bypass_hold_now;
            wire wait_hot_load_candidate_selected =
                wait_hot_fwd_selected ?
                    wait_fwd_hot_load_candidate[wait_rs1_dep_id] :
                    wait_hot_load_candidate;
            wire wait_hot_hit_candidate =
                wait_hot_fwd_selected ?
                    wait_fwd_hot_hit_candidate[wait_rs1_dep_id] :
                    (wait_hot_load_candidate && wait_hot_match);
            wire wait_hot_way_candidate =
                wait_hot_fwd_selected ?
                    wait_fwd_hot_way_candidate[wait_rs1_dep_id] :
                    wait_hot_way;
            wire current_rf_hot_load_hit_candidate =
                current_hot_load_candidate &&
                current_hot_match;
            wire current_gpr_hot_load_candidate =
                current_gpr_write_through ?
                    commit_hot_load_candidate :
                    (current_gpr_raw_selected && current_hot_load_candidate);
            wire current_gpr_hot_load_hit_candidate =
                current_gpr_write_through ?
                    commit_hot_load_hit_candidate :
                    (current_gpr_raw_selected &&
                     current_rf_hot_load_hit_candidate);
            wire current_gpr_hot_way_candidate =
                current_gpr_write_through ?
                    commit_hot_way : current_hot_way;
            wire [HOT_META_LANES-1:0] current_gpr_hot_idx_match;
            for (genvar meta_lane = 0;
                 meta_lane < HOT_META_LANES;
                 meta_lane++) begin : gen_current_gpr_meta_collision_match
                assign current_gpr_hot_idx_match[meta_lane] =
                    current_gpr_write_through ?
                        commit_hot_idx_match[meta_lane] :
                        (meta_collision_idx[meta_lane] == current_hot_idx);
            end
            wire current_hot_load_candidate_selected =
                current_rs1_agu_forward_candidate ?
                    current_fwd_hot_load_candidate[hdu_rs1_dep_id] :
                    current_gpr_hot_load_candidate;
            wire current_hot_load_hit_candidate =
                current_rs1_agu_forward_candidate ?
                    current_fwd_hot_hit_candidate[hdu_rs1_dep_id] :
                    current_gpr_hot_load_hit_candidate;
            wire current_hot_way_candidate =
                current_rs1_agu_forward_candidate ?
                    current_fwd_hot_way_candidate[hdu_rs1_dep_id] :
                    current_gpr_hot_way_candidate;
            wire [HOT_META_LANES-1:0]
                current_hot_idx_match_selected;
            for (genvar meta_lane = 0;
                 meta_lane < HOT_META_LANES;
                 meta_lane++) begin : gen_current_meta_collision_select
                assign current_hot_idx_match_selected[meta_lane] =
                    current_rs1_agu_forward_candidate ?
                        current_fwd_hot_idx_match[meta_lane]
                            [hdu_rs1_dep_id] :
                        current_gpr_hot_idx_match[meta_lane];
            end
            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] pipe_hot_beat =
                mem_addr_o[`DTCM_ADDR_WIDTH-1:HOT_CACHE_BYTE_BITS];
            wire [HOT_CACHE_IDX_WIDTH-1:0] pipe_hot_idx;
            if (HOT_CACHE_INDEX_BITS == 0) begin : gen_token_pipe_hot_single_entry_index
                assign pipe_hot_idx = {HOT_CACHE_IDX_WIDTH{1'b0}};
            end else begin : gen_token_pipe_hot_multi_entry_index
                assign pipe_hot_idx = pipe_hot_beat[HOT_CACHE_INDEX_BITS-1:0];
            end

            // This is a self-qualified load-hit token, not a generic directory
            // match.  Stores allocate or clear their data entry from LSU-local
            // victim state and never consume this token or its way.  Keep the
            // already-existing issue-source choice after the parallel lookups;
            // no accept/completion signal is routed in front of either adder or
            // tag RAM.  dispatch_pipe adds issue validity only at the final
            // one-bit token register.
            assign issue_lsu_hot_hit =
                issue_from_wait ? wait_hot_hit_candidate :
                                  current_hot_load_hit_candidate;
            assign issue_lsu_hot_way =
                issue_from_wait ?
                    (wait_hot_hit_candidate && wait_hot_way_candidate) :
                    (current_hot_load_hit_candidate &&
                     current_hot_way_candidate);

            // The raw GPR lookup begins at the asynchronous register-file
            // read and is the only current-issue source on that long path.
            // Give it an independent dispatch-boundary token so it does not
            // first cross the wait/AGU-forward/WBU source mux.  The two lanes
            // remain mutually exclusive and are recombined after the flops.
            wire current_raw_hot_selected =
                !issue_from_wait &&
                !current_rs1_agu_forward_candidate &&
                current_gpr_raw_selected;
            assign issue_lsu_hot_raw_hit =
                current_raw_hot_selected &&
                current_hot_load_candidate && current_hot_match;
            assign issue_lsu_hot_raw_way =
                issue_lsu_hot_raw_hit && current_hot_way;

            wire current_nonraw_gpr_hot_hit =
                current_gpr_write_through &&
                commit_hot_load_hit_candidate;
            wire current_nonraw_gpr_hot_way =
                current_nonraw_gpr_hot_hit && commit_hot_way;
            wire current_nonraw_hot_hit =
                current_rs1_agu_forward_candidate ?
                    current_fwd_hot_hit_candidate[hdu_rs1_dep_id] :
                    current_nonraw_gpr_hot_hit;
            wire current_nonraw_hot_way =
                current_rs1_agu_forward_candidate ?
                    (current_fwd_hot_hit_candidate[hdu_rs1_dep_id] &&
                     current_fwd_hot_way_candidate[hdu_rs1_dep_id]) :
                    current_nonraw_gpr_hot_way;
            assign issue_lsu_hot_nonraw_hit =
                issue_from_wait ? wait_hot_hit_candidate :
                                  current_nonraw_hot_hit;
            assign issue_lsu_hot_nonraw_way =
                issue_from_wait ?
                    (wait_hot_hit_candidate && wait_hot_way_candidate) :
                    current_nonraw_hot_way;
            assign issue_lsu_hot_cache_epoch =
                {LSU_HOT_CACHE_EPOCH_WIDTH{1'b0}};

            // Terminate a metadata mutation at the dispatch-pipe boundary.
            // The directory overlay still uses hot_meta_event_*_q so a token
            // looked up after that event sees the exact post-event contents.
            // A token already entering or held in the pipe, however, must be
            // invalidated on the edge that samples the raw LSU mutation.
            // Compare each independent LSU owner lane against the address the
            // pipe will own after that edge, then register only the OR of the
            // one-bit collisions.  Consequently owner/address selection and
            // hot_meta_event_idx_q can no longer pass through hot-hit wakeup,
            // HDU stall/flush and the wide dispatch/IFU control endpoints.
            wire pipe_payload_update =
                !dispatch_pipe_stall_flag[`CU_STALL_DISPATCH];
            wire [HOT_META_LANES-1:0]
                wait_hot_idx_match_selected;
            wire [HOT_META_LANES-1:0] incoming_hot_idx_match;
            wire [HOT_META_LANES-1:0] pipe_hot_idx_match;
            for (genvar meta_lane = 0;
                 meta_lane < HOT_META_LANES;
                 meta_lane++) begin : gen_pipe_meta_collision_select
                assign wait_hot_idx_match_selected[meta_lane] =
                    wait_hot_fwd_selected ?
                        wait_fwd_hot_idx_match[meta_lane]
                            [wait_rs1_dep_id] :
                        (meta_collision_idx[meta_lane] == wait_hot_idx);
                assign incoming_hot_idx_match[meta_lane] =
                    issue_from_wait ?
                        wait_hot_idx_match_selected[meta_lane] :
                        current_hot_idx_match_selected[meta_lane];
                assign pipe_hot_idx_match[meta_lane] =
                    pipe_payload_update ?
                        incoming_hot_idx_match[meta_lane] :
                        (meta_collision_idx[meta_lane] == pipe_hot_idx);
            end
            wire raw_hot_meta_full_clear =
                lsu_hot_cache_meta_clear_i &&
                !lsu_hot_cache_meta_valid_i;
            reg pipe_hot_meta_conflict_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    pipe_hot_meta_conflict_q <= 1'b0;
                end else begin
                    pipe_hot_meta_conflict_q <=
                        raw_hot_meta_full_clear ||
                        (|(meta_collision_valid & pipe_hot_idx_match));
                end
            end

            assign pipe_lsu_hot_cache_meta_conflict =
                pipe_hot_meta_conflict_q;
            // dispatch_pipe owns all local validity/MEM/conflict qualification;
            // this level only forwards the resulting stable action token.
            wire pipe_lsu_hot_cache_load_hit =
                pipe_lsu_hot_cache_hit;
            assign lsu_hot_cache_way_o =
                pipe_lsu_hot_cache_load_hit && pipe_lsu_hot_cache_way;
            assign lsu_hot_cache_hit_o = pipe_lsu_hot_cache_load_hit;


            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    hot_valid0 <= {HOT_CACHE_SETS{1'b0}};
                    hot_valid1 <= {HOT_CACHE_SETS{1'b0}};
                end else begin
                    if (hot_meta_event_full_q) begin
                        hot_valid0 <= {HOT_CACHE_SETS{1'b0}};
                        hot_valid1 <= {HOT_CACHE_SETS{1'b0}};
                    end else if (hot_meta_event_valid_q &&
                                 hot_meta_event_clear_q) begin
                        hot_valid0[hot_meta_event_idx_q] <= 1'b0;
                        hot_valid1[hot_meta_event_idx_q] <= 1'b0;
                    end else if (hot_meta_event_valid_q) begin
                        if ((HOT_CACHE_WAYS == 2) &&
                            hot_meta_event_way_q) begin
                            hot_valid1[hot_meta_event_idx_q] <= 1'b1;
                        end else begin
                            hot_valid0[hot_meta_event_idx_q] <= 1'b1;
                        end
                    end
                end
            end

            always_ff @(posedge clk) begin
                if (hot_meta_event_valid_q &&
                    !hot_meta_event_clear_q) begin
                    if ((HOT_CACHE_WAYS == 2) &&
                        hot_meta_event_way_q) begin
                        hot_tag1[hot_meta_event_idx_q] <=
                            hot_meta_event_tag_q;
                    end else begin
                        hot_tag0[hot_meta_event_idx_q] <=
                            hot_meta_event_tag_q;
                    end
                end
            end

        end else begin : gen_no_dispatch_lsu_hot_cache
            assign issue_lsu_hot_hit = 1'b0;
            assign issue_lsu_hot_way = 1'b0;
            assign issue_lsu_hot_nonraw_hit = 1'b0;
            assign issue_lsu_hot_nonraw_way = 1'b0;
            assign issue_lsu_hot_raw_hit = 1'b0;
            assign issue_lsu_hot_raw_way = 1'b0;
            assign issue_lsu_hot_cache_epoch =
                {LSU_HOT_CACHE_EPOCH_WIDTH{1'b0}};
            assign pipe_lsu_hot_cache_meta_conflict = 1'b0;
            assign lsu_hot_cache_hit_o = 1'b0;
            assign lsu_hot_cache_way_o = 1'b0;
        end
    endgenerate

    assign hazard_stall_o = queue_stall;

    // The dispatch pipe owns the final redirect kill.  Feed it the early
    // accepted token so the late flush does not first pass through a second
    // validity gate before reaching that one-bit boundary.
    // The direct three-stage producer needs a level-valid request until its
    // ready handshake succeeds.  Registered profiles receive only accepted
    // tokens, including the four-stage profile's retained issue/EX boundary.
    wire issue_inst_valid =
        (PIPELINE_STAGES == 3) ? stage3_request_valid : issue_hdu_accept;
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
    wire issue_inst_len_2;

    generate
        if (ENABLE_C) begin : gen_c_issue_len
            reg wait_inst_len_2;

            assign issue_inst_len_2 = issue_from_wait ? wait_inst_len_2 : inst_len_2_i;

            always_ff @(posedge clk) begin
                if (wait_payload_local_update) begin
                    wait_inst_len_2 <= inst_len_2_i;
                end
            end
        end else begin : gen_no_c_issue_len
            assign issue_inst_len_2 = 1'b0;
        end
    endgenerate
    wire [`DECINFO_WIDTH-1:0] issue_data_dec_info_bus = issue_dec_info_bus;
    wire issue_group_alu = issue_from_wait ?
        wait_class_ctrl_q[WAIT_CTRL_GRP_ALU] : current_group_alu;
    wire issue_group_bjp = issue_from_wait ?
        wait_class_ctrl_q[WAIT_CTRL_GRP_BJP] : current_group_bjp;
    wire issue_group_muldiv = issue_from_wait ?
        wait_class_ctrl_q[WAIT_CTRL_GRP_MULDIV] : current_group_muldiv;
    wire issue_group_csr = issue_from_wait ?
        wait_class_ctrl_q[WAIT_CTRL_GRP_CSR] : current_group_csr;
    wire issue_group_mem = issue_from_wait ?
        wait_class_ctrl_q[WAIT_CTRL_GRP_MEM] : current_group_mem;
    wire issue_group_sys = issue_from_wait ?
        wait_class_ctrl_q[WAIT_CTRL_GRP_SYS] : current_group_sys;
    wire issue_is_mem_fast = issue_group_mem;
    wire issue_data_exu_local_op_pre =
        issue_group_alu || issue_group_bjp;
    wire current_rs1_lsu_normal_bypass_now =
        !issue_from_wait && exu_lsu_normal_bypass_valid_q &&
        hdu_rs1_dep_valid &&
        (hdu_rs1_dep_id == exu_lsu_normal_bypass_commit_id_q) &&
        (hdu_bypass_src_op1 == `BYPASS_SRC_LSU);
    wire current_rs2_lsu_normal_bypass_now =
        !issue_from_wait && exu_lsu_normal_bypass_valid_q &&
        hdu_rs2_dep_valid &&
        (hdu_rs2_dep_id == exu_lsu_normal_bypass_commit_id_q) &&
        (hdu_bypass_src_op2 == `BYPASS_SRC_LSU);
    wire wait_rs1_lsu_normal_bypass_now =
        issue_from_wait && exu_lsu_normal_bypass_valid_q &&
        wait_rs1_lsu_issue_bypass_now &&
        (wait_rs1_dep_id == exu_lsu_normal_bypass_commit_id_q);
    wire wait_rs2_lsu_normal_bypass_now =
        issue_from_wait && exu_lsu_normal_bypass_valid_q &&
        wait_rs2_lsu_issue_bypass_now &&
        (wait_rs2_dep_id == exu_lsu_normal_bypass_commit_id_q);
    wire issue_rs1_lsu_normal_bypass =
        (PIPELINE_STAGES != 3) &&
        (current_rs1_lsu_normal_bypass_now || wait_rs1_lsu_normal_bypass_now);
    wire issue_rs2_lsu_normal_bypass =
        (PIPELINE_STAGES != 3) &&
        (current_rs2_lsu_normal_bypass_now || wait_rs2_lsu_normal_bypass_now);
    wire [`REG_DATA_WIDTH-1:0] issue_rs1_rdata_base =
        issue_from_wait ? (issue_data_exu_local_op_pre ? wait_rs1_rdata_exu_fast :
                           wait_rs1_rdata_fast) :
        current_rs1_capture_data;
    wire [`REG_DATA_WIDTH-1:0] issue_rs1_rdata =
        issue_rs1_lsu_normal_bypass ? exu_lsu_bypass_bank_data_i :
        issue_rs1_rdata_base;
    // Memory-address dependencies are held until the GPR/wait-slot value is
    // available; LSU result bypass is deliberately limited to ALU, MUL and
    // conditional-branch consumers.  Keeping that impossible bypass mux here
    // lets a load-completion token feed back through the AGU carry chain.
    wire [`BUS_ADDR_WIDTH-1:0] issue_mem_rs1_rdata =
        (!issue_is_mem_fast && (PIPELINE_STAGES != 5)) ?
            {`BUS_ADDR_WIDTH{1'b0}} :
        issue_from_wait ? wait_rs1_rdata_mem_fast :
        current_rs1_mem_addr_data;
    wire [`BUS_ADDR_WIDTH-1:0] issue_mem_addr_precomputed =
        issue_from_wait ? wait_mem_addr_sum : current_mem_addr_sum;
    wire [`REG_DATA_WIDTH-1:0] issue_rs2_rdata_base =
        issue_from_wait ? (issue_data_exu_local_op_pre ? wait_rs2_rdata_exu_fast :
                           wait_rs2_rdata_fast) :
        current_rs2_capture_data;
    wire [`REG_DATA_WIDTH-1:0] issue_rs2_rdata =
        issue_rs2_lsu_normal_bypass ? exu_lsu_bypass_bank_data_i :
        issue_rs2_rdata_base;
    wire issue_data_op_alu = issue_group_alu;
    wire issue_data_op_bjp = issue_group_bjp;
    wire [`DECINFO_WIDTH-1:0] issue_data_alu_info =
        {`DECINFO_WIDTH{issue_data_op_alu}} & issue_data_dec_info_bus;
    wire [`DECINFO_WIDTH-1:0] issue_data_bjp_info =
        {`DECINFO_WIDTH{issue_data_op_bjp}} & issue_data_dec_info_bus;
    wire issue_data_bjp_wb_req = issue_data_bjp_info[`DECINFO_BJP_JUMP];
    wire issue_data_bjp_cond_req = issue_data_op_bjp && !issue_data_bjp_wb_req;
    wire [`REG_DATA_WIDTH-1:0] issue_link_offset =
        issue_inst_len_2 ? `REG_DATA_WIDTH'd2 : `REG_DATA_WIDTH'd4;
    wire [`BYPASS_SRC_WIDTH-1:0] issue_bypass_src_op1_raw =
        issue_rs1_lsu_normal_bypass ? `BYPASS_SRC_NONE :
        (issue_from_wait ? wait_bypass_src_op1 : hdu_bypass_src_op1);
    wire [`BYPASS_SRC_WIDTH-1:0] issue_bypass_src_op2_raw =
        issue_rs2_lsu_normal_bypass ? `BYPASS_SRC_NONE :
        (issue_from_wait ? wait_bypass_src_op2 : hdu_bypass_src_op2);
    wire issue_bypass_bank_op1_raw =
        issue_from_wait ? wait_bypass_bank_op1 : hdu_bypass_bank_op1;
    wire issue_bypass_bank_op2_raw =
        issue_from_wait ? wait_bypass_bank_op2 : hdu_bypass_bank_op2;
    // For a held instruction these masks were captured beside the wait
    // payload, avoiding a second class/detail reconvergence before the
    // dispatch-pipe bypass registers.
    wire issue_bypass_op1_used = issue_from_wait ?
        wait_class_ctrl_q[WAIT_CTRL_BYPASS_OP1] :
        current_class_ctrl[WAIT_CTRL_BYPASS_OP1];
    wire issue_bypass_op2_used = issue_from_wait ?
        wait_class_ctrl_q[WAIT_CTRL_BYPASS_OP2] :
        current_class_ctrl[WAIT_CTRL_BYPASS_OP2];
    wire [`BYPASS_SRC_WIDTH-1:0] issue_bypass_src_op1 =
        issue_bypass_op1_used ? issue_bypass_src_op1_raw : `BYPASS_SRC_NONE;
    wire [`BYPASS_SRC_WIDTH-1:0] issue_bypass_src_op2 =
        issue_bypass_op2_used ? issue_bypass_src_op2_raw : `BYPASS_SRC_NONE;
    wire issue_bypass_bank_op1 =
        issue_bypass_op1_used &&
        (issue_bypass_src_op1_raw == `BYPASS_SRC_ALU) ?
        issue_bypass_bank_op1_raw : 1'b0;
    wire issue_bypass_bank_op2 =
        issue_bypass_op2_used &&
        (issue_bypass_src_op2_raw == `BYPASS_SRC_ALU) ?
        issue_bypass_bank_op2_raw : 1'b0;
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
    // reg_we is payload and is qualified beside the registered pipe validity.
    // Keeping issue_accept out of this D path avoids broadcasting redirect
    // feedback into the payload register.
    wire issue_reg_we = issue_reg_we_raw;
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
    wire issue_pred_taken =
        (issue_from_wait || !ENABLE_BPU_ENHANCED) ? 1'b0 :
        pred_taken_i;
    wire [`INST_ADDR_WIDTH-1:0] issue_pred_target =
        issue_from_wait ? {`INST_ADDR_WIDTH{1'b0}} :
        pred_target_i;
    wire [BPU_GHR_BITS-1:0] issue_pred_ghr =
        (issue_from_wait || !ENABLE_BPU_ENHANCED) ? {BPU_GHR_BITS{1'b0}} :
        pred_ghr_i;
    wire issue_illegal_inst =
        issue_inst_valid && !issue_from_wait && illegal_inst_i;

    assign mem_commit_id_o = commit_id_o;
    assign mul_commit_id_o = commit_id_o;
    assign div_commit_id_o = commit_id_o;

    // x0-producing jumps still use the ALU datapath, but they have no
    // architectural destination.  Do not allocate them in the direct
    // three-stage scoreboard: their delayed zero-address completion could
    // otherwise alias a slot already recycled for the redirect target.
    wire issue_scoreboard_we =
        issue_reg_we_raw &&
        ((PIPELINE_STAGES != 3) || (issue_reg_waddr != `ZeroReg));
    // P3 sends the decoded request directly into EXU.  A trap/older redirect
    // can kill that request in the same cycle even though the scoreboarding
    // issue predicate was true.  Do not leave a transport ticket behind for
    // an operation that EXU never accepted.  A current JAL/JALR is the one
    // exception: its own non-trapping redirect is also asserted in this cycle
    // and its link result must retain an allocation.  Synchronous traps are
    // deliberately separate: a misaligned JAL/JALR, for example, forces the
    // EXU write address to x0 and therefore cannot drain an allocated tag.
    wire stage3_allocation_killed =
        (PIPELINE_STAGES == 3) &&
        (stage3_sync_trap_i || int_assert_i ||
         (stall_flag_i[`CU_FLUSH] &&
          // A JAL/JALR may issue from the RAW wait slot.  Its own redirect
          // must not suppress allocation of the delayed link result.
          !issue_data_bjp_wb_req));
    assign hdu_inst_we_en = issue_hdu_accept && !stage3_allocation_killed &&
                            issue_scoreboard_we;
    assign wb_alloc_valid_o = hdu_inst_we_en;
    assign wb_alloc_waddr_o = issue_reg_waddr;
    assign wb_alloc_commit_id_o = hdu_long_inst_id;
    assign wb_alloc_rollback_o = hdu_flush_rollback;
    assign wb_alloc_rollback_commit_id_o = hdu_alloc_commit_id_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dispatch_flush_event_q <= 1'b0;
            dispatch_int_event_q <= 1'b0;
            dispatch_flush_preserve_q <= 1'b0;
            wait_retire_event_q <= 1'b0;
            hdu_alloc_event_q <= 1'b0;
            hdu_alloc_commit_id_q <= {`COMMIT_ID_WIDTH{1'b0}};
            preserve_wait_on_flush <= 1'b0;
        end else begin
            // The EXU redirect now terminates at this raw one-bit event flop.
            // All wait-slot decisions in the next cycle use registered local
            // state.  Snapshotting preserve and allocation in parallel keeps
            // branch-over-wait and HDU rollback behavior cycle-equivalent.
            dispatch_flush_event_q <= stall_flag_i[`CU_FLUSH];
            dispatch_int_event_q <= int_assert_i;
            dispatch_flush_preserve_q <= preserve_wait_payload;
            wait_retire_event_q <=
                issue_hdu_accept && issue_from_wait && !capture_current_pre;
            hdu_alloc_event_q <= hdu_inst_we_en;
            if (hdu_inst_we_en) begin
                hdu_alloc_commit_id_q <= hdu_long_inst_id;
            end
            preserve_wait_on_flush <= issue_current_bjp_over_wait_early;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            agu_forward_valid <= {AGU_FORWARD_DEPTH{1'b0}};
        end else begin
            if (commit_valid_i) begin
                agu_forward_valid[commit_id_i] <= 1'b0;
            end
            if (exu_alu_agu_forward_valid_i &&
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
        if (exu_alu_agu_forward_valid_i &&
            !(commit_valid_i && (commit_id_i == exu_alu_bypass_commit_id_i))) begin
            agu_forward_data[exu_alu_bypass_commit_id_i] <=
                exu_alu_agu_forward_data_i;
        end
        if (exu_lsu_bypass_valid_i &&
            !(commit_valid_i && (commit_id_i == exu_lsu_bypass_commit_id_i))) begin
            agu_forward_data[exu_lsu_bypass_commit_id_i] <=
                exu_lsu_bypass_data_i;
        end
    end

    // 实例化HDU模块
    hdu_select #(
        .PIPELINE_STAGES(PIPELINE_STAGES)
    ) u_hdu (
        .clk(clk),
        .rst_n(rst_n),
        .rd_we_valid(hdu_inst_we_en),
        .flush_pop_i         (int_assert_i || hdu_flush_rollback),
        .id_payload_advance_i(id_payload_advance),
        .next_rs1_addr_i(next_reg1_raddr_i),
        .next_rs2_addr_i(next_reg2_raddr_i),
        .held_rs1_alloc_match_i(current_rs1_dep_wait_queue),
        .held_rs2_alloc_match_i(current_rs2_dep_wait_queue),
        .rd_addr(reg_waddr_i),
        .rs1_addr_i(reg1_raddr_i),
        .rs2_addr_i(reg2_raddr_i),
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
        .lsu_load_bypass_id_i(exu_lsu_bypass_commit_id_timing),
        .mul_bypass_i(exu_mul_bypass_valid_timing),
        .mul_bypass_id_i(exu_mul_bypass_commit_id_timing),
        .alloc_rd_addr_i(issue_reg_waddr),
        .alloc_rd_we_i(issue_reg_we_raw),
        .alloc_ex_info_bus_i(issue_ex_info_bus),
        .commit_valid_i(commit_valid_i),
        .commit_id_i(commit_id_i),
        .commit_reg_we_i(commit_reg_we_i),
        .commit_reg_waddr_i(commit_reg_waddr_i),
        .stage3_tag_query_valid_i(stage3_tag_query_valid_i),
        .stage3_tag_query_id_i(stage3_tag_query_id_i),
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
        .stage3_arch_live_o(stage3_arch_live_o),
        .stage3_tag_valid_o(stage3_tag_valid_o),
        .stage3_tag_waddr_o(stage3_tag_waddr_o),
        .struct_hazard_o(hdu_struct_hazard),
        .barrier_hazard_o(hdu_barrier_hazard),
        .raw_hazard_o(),
        .hazard_blocked_o(),
        .rs1_dep_blocked_o(hdu_rs1_dep_blocked),
        .rs2_dep_blocked_o(hdu_rs2_dep_blocked),
        .agu_forward_op1_o(hdu_agu_forward_op1),
        .agu_forward_candidate_op1_o(hdu_agu_forward_candidate_op1),
        .rs1_dep_valid_o(hdu_rs1_dep_valid),
        .rs1_dep_id_o(hdu_rs1_dep_id),
        .rs1_dep_has_older_o(),
        .rs2_dep_valid_o(hdu_rs2_dep_valid),
        .rs2_dep_id_o(hdu_rs2_dep_id),
        .rs2_dep_has_older_o()
    );

    always_ff @(posedge clk) begin
        if (wait_valid_live && commit_wait_wakeup) begin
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
        end else begin
            // The registered event mask already makes an invalidated/retired
            // slot unobservable in this cycle.  Repair its physical bit here,
            // while allowing a blocked instruction to refill the slot on this
            // same edge with no extra dispatch bubble.
            if (wait_invalidate_event) begin
                wait_valid <= 1'b0;
            end
            if (wait_capture_update) begin
                wait_valid <= 1'b1;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            current_wait_rs1_match_q <= 1'b0;
            current_wait_rs2_match_q <= 1'b0;
            current_wait_rd_match_q <= 1'b0;
        end else if (id_payload_advance) begin
            current_wait_rs1_match_q <=
                (next_reg1_raddr_i == post_edge_wait_waddr);
            current_wait_rs2_match_q <=
                (next_reg2_raddr_i == post_edge_wait_waddr);
            current_wait_rd_match_q <=
                (next_reg_waddr_i == post_edge_wait_waddr);
        end
    end

    always_ff @(posedge clk) begin
        // Every real wait_capture_update is a subset of this early payload
        // window.  Speculatively refreshing readiness here is therefore
        // equivalent when the slot becomes valid and unobservable otherwise,
        // while removing the late RAW/capture cone from these endpoints.
        if (wait_payload_local_update) begin
            wait_rs1_ready <= current_rs1_capture_ready;
            wait_rs2_ready <= current_rs2_capture_ready;
        end else if (wait_valid_live && commit_wait_wakeup) begin
            if (!wait_rs1_ready && (wait_rs1_dep_id == commit_id_i)) begin
                wait_rs1_ready <= 1'b1;
            end
            if (!wait_rs2_ready && (wait_rs2_dep_id == commit_id_i)) begin
                wait_rs2_ready <= 1'b1;
            end
        end

        if (wait_payload_local_update) begin
            wait_rs1_dep_id <= current_rs1_capture_dep_id;
            wait_rs2_dep_id <= current_rs2_capture_dep_id;
        end
    end

    always_ff @(posedge clk) begin
        if (wait_payload_local_update) begin
            wait_dec_info_bus <= dec_info_bus_i;
            wait_class_ctrl_q <= current_class_ctrl;
            wait_dec_imm <= dec_imm_i;
            wait_dec_pc <= dec_pc_i;
            wait_inst <= inst_i;
            wait_reg_waddr <= reg_waddr_i;
            wait_reg_we <= reg_we_i;
            wait_rs1_re <= rs1_re_i;
            wait_ex_info_bus <= ex_info_bus_i;
        end
    end

    // 实例化dispatch_logic模块
    dispatch_logic #(
        .USE_SPLIT_ADDR_ADDERS(PIPELINE_STAGES == 5),
        .ENABLE_RV64(ENABLE_RV64),
        .ENABLE_ZBA (ENABLE_ZBA),
        .ENABLE_ZBB (ENABLE_ZBB),
        .ENABLE_ZBS (ENABLE_ZBS),
        .ENABLE_A   (ENABLE_A),
        .ENABLE_MISALIGNED_DATA(ENABLE_MISALIGNED_DATA),
        .ENABLE_BPU_ENHANCED(ENABLE_BPU_ENHANCED)
    ) u_dispatch_logic (
        .dec_info_bus_i(issue_dec_info_bus),
        .op_alu_i      (issue_group_alu),
        .op_bjp_i      (issue_group_bjp),
        .op_muldiv_i   (issue_group_muldiv),
        .op_csr_i      (issue_group_csr),
        .op_mem_i      (issue_group_mem),
        .op_sys_i      (issue_group_sys),
        .dec_imm_i     (issue_dec_imm),
        .dec_pc_i      (issue_dec_pc),
        .rs1_rdata_i   (issue_rs1_rdata),
        .mem_rs1_rdata_i(issue_mem_rs1_rdata),
        .mem_addr_precomputed_i(issue_mem_addr_precomputed),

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
        .mul_op_clmul_o (logic_mul_op_clmul),
        .mul_op_clmulh_o(logic_mul_op_clmulh),
        .mul_op_clmulr_o(logic_mul_op_clmulr),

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



    // 实例化dispatch_pipe模块
	    dispatch_pipe #(
	        .PIPELINE_STAGES(PIPELINE_STAGES),
	        .ENABLE_RV64(ENABLE_RV64),
	        .ENABLE_C   (ENABLE_C),
	        .ENABLE_A   (ENABLE_A),
	        .ENABLE_BPU_ENHANCED(ENABLE_BPU_ENHANCED),
	        .BPU_GHR_BITS(BPU_GHR_BITS),
	        .LSU_HOT_CACHE_EPOCH_WIDTH(LSU_HOT_CACHE_EPOCH_WIDTH)
	    ) u_dispatch_pipe (
	        .clk         (clk),
	        .rst_n       (rst_n),
	        .stall_flag_i(dispatch_pipe_stall_flag),

        .inst_valid_i(issue_inst_valid),
        .inst_addr_i (issue_dec_pc),
        .inst_i      (issue_inst),
        .inst_len_2_i(issue_inst_len_2),
        .commit_id_i (hdu_long_inst_id),
        .stage3_issue_ticket_valid_i(hdu_inst_we_en),

        // 额外的IDU信号输入
        .reg_we_i        (issue_reg_we),
        .reg_waddr_i     (issue_reg_waddr),
        .csr_we_i        (issue_csr_we),
        // 寄存rs1/rs2数据
        .rs1_rdata_i     (issue_pipe_rs1_rdata),
        .rs2_rdata_i     (issue_pipe_rs2_rdata),
        .pred_taken_i    (issue_pred_taken),
        .is_pred_branch_i(issue_is_pred_branch),  // 连接预测分支信号输入
        .is_pred_jalr_i  (issue_is_pred_jalr),
        .pred_target_i   (issue_pred_target),
        .pred_ghr_i      (issue_pred_ghr),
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
        .mul_op_clmul_i (logic_mul_op_clmul),
        .mul_op_clmulh_i(logic_mul_op_clmulh),
        .mul_op_clmulr_i(logic_mul_op_clmulr),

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
        .mem_amo_op_i  (logic_mem_amo_op),
        .mem_op_amo_d_i(logic_mem_op_amo_d),
	        .mem_addr_i    (logic_mem_addr),
        .mem_wmask_i   (logic_mem_wmask),
        .mem_misaligned_load_i(logic_mem_misaligned_load),
        .mem_misaligned_store_i(logic_mem_misaligned_store),
        .lsu_hot_cache_hit_i(issue_lsu_hot_nonraw_hit),
        .lsu_hot_cache_way_i(issue_lsu_hot_nonraw_way),
        .lsu_hot_cache_raw_hit_i(issue_lsu_hot_raw_hit),
        .lsu_hot_cache_raw_way_i(issue_lsu_hot_raw_way),
        .lsu_hot_cache_epoch_i(issue_lsu_hot_cache_epoch),
        .lsu_hot_cache_meta_update_i(pipe_lsu_hot_cache_meta_conflict),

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
        .stage3_issue_ticket_valid_o(pipe_stage3_ticket_valid_o),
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
        .alu_result_sel_o(alu_result_sel_o),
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
        .bpu_lookahead_alt_pc_o(bpu_lookahead_alt_pc_o),
        .bpu_lookahead_alt_ghr_o(bpu_lookahead_alt_ghr_o),

        // MUL信号输出
        .req_mul_o      (req_mul_o),
        .mul_op1_o      (mul_op1_o),
        .mul_op2_o      (mul_op2_o),
        .mul_op_mul_o   (mul_op_mul_o),
        .mul_op_mulh_o  (mul_op_mulh_o),
        .mul_op_mulhsu_o(mul_op_mulhsu_o),
        .mul_op_mulhu_o (mul_op_mulhu_o),
        .mul_op_clmul_o (mul_op_clmul_o),
        .mul_op_clmulh_o(mul_op_clmulh_o),
        .mul_op_clmulr_o(mul_op_clmulr_o),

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
        .lsu_hot_cache_hit_o(pipe_lsu_hot_cache_hit),
        .lsu_hot_cache_way_o(pipe_lsu_hot_cache_way),
        .lsu_hot_cache_epoch_o(pipe_lsu_hot_cache_epoch),

        // SYS信号输出
        .sys_op_nop_o      (sys_op_nop_o),
        .sys_op_mret_o     (sys_op_mret_o),
        .sys_op_ecall_o    (sys_op_ecall_o),
        .sys_op_ebreak_o   (sys_op_ebreak_o),
        .sys_op_fence_o    (sys_op_fence_o),
        .sys_op_dret_o     (sys_op_dret_o),
        .pred_taken_o      (pred_taken_o),
        .is_pred_branch_o  (is_pred_branch_o),    // 连接预测分支信号输出
        .is_pred_jalr_o    (is_pred_jalr_o),
        .pred_target_o     (pred_target_o),
        .pred_ghr_o        (pred_ghr_o),
        .illegal_inst_o    (illegal_inst_o)       // 非法指令信号输出
    );

endmodule
