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
    parameter bit ENABLE_BPU_LEGACY      = 1'b1,
    parameter bit ENABLE_BPU_ENHANCED    = 1'b0,
    parameter bit ENABLE_PROFILE4_ALU_BRANCH_COMPARE = 1'b0,
    parameter int BPU_GHR_BITS           = 2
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
    input wire [ `REG_DATA_WIDTH-1:0] dec_imm_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    // P3-only ownership token: true only if dispatch allocated the current
    // instruction's HDU transport tag.
    input wire                        stage3_issue_ticket_valid_i,

    input wire alu_wb_ready_i,   // ALU写回握手信号
    input wire mul_wb_ready_i,   // MUL写回握手信号
    input wire div_wb_ready_i,   // DIV写回握手信号
    input wire csr_wb_ready_i,   // CSR写回握手信号
    input wire is_pred_branch_i, // 添加预测分支指令标志输入
    input wire is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire pred_taken_i,
    input wire [BPU_GHR_BITS-1:0] pred_ghr_i,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,

    // from regs
    input wire [ `REG_DATA_WIDTH-1:0] reg1_rdata_i,

    input wire hazard_stall_i,  // 来自HDU的冒险暂停信号

    // 从顶层dispatch接收的信号
    // dispatch to ALU
    input wire                       req_alu_i,
    input wire [`REG_DATA_WIDTH-1:0] alu_op1_i,
    input wire [`REG_DATA_WIDTH-1:0] alu_op2_i,
    input wire [  `ALU_OP_WIDTH-1:0] alu_op_info_i,
    input wire [`ALU_RESULT_SEL_WIDTH-1:0] alu_result_sel_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_i,
    input wire                         bypass_bank_op1_i,
    input wire                         bypass_bank_op2_i,
    input wire                         alu_result_bank_i,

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
    // dispatch to MUL
    input wire [ `REG_DATA_WIDTH-1:0] mul_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] mul_op2_i,
    input wire                        mul_op_mul_i,
    input wire                        mul_op_mulh_i,
    input wire                        mul_op_mulhsu_i,
    input wire                        mul_op_mulhu_i,
    input wire                        mul_op_clmul_i,
    input wire                        mul_op_clmulh_i,
    input wire                        mul_op_clmulr_i,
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
    input wire                           lsu_hot_cache_hit_i,
    input wire                           lsu_hot_cache_way_i,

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
    output wire                        alu_ticket_valid_o,
    output wire                        alu_agu_forward_valid_o,
    output wire [`BUS_ADDR_WIDTH-1:0]  alu_agu_forward_data_o,

    output wire [ `REG_DATA_WIDTH-1:0] mul_reg_wdata_o,
    output wire                        mul_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] mul_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id_o,
    output wire                        mul_ticket_valid_o,

    output wire [ `REG_DATA_WIDTH-1:0] div_reg_wdata_o,
    output wire                        div_reg_we_o,
    output wire [ `REG_ADDR_WIDTH-1:0] div_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] div_commit_id_o,
    output wire                        div_ticket_valid_o,

    output wire [ `REG_DATA_WIDTH-1:0] lsu_reg_wdata_o,
    output wire                        lsu_reg_we_o,
    output wire                        lsu_bypass_hot_valid_o,
    output wire [ `REG_ADDR_WIDTH-1:0] lsu_pending_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] lsu_pending_commit_id_o,
    output wire                        lsu_pending_ticket_valid_o,
    output wire [ `REG_ADDR_WIDTH-1:0] lsu_hot_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] lsu_hot_commit_id_o,
    output wire                        lsu_hot_ticket_valid_o,
    output wire                        lsu_dtcm_bypass_lookahead_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] lsu_dtcm_bypass_lookahead_commit_id_o,
    output wire [ `REG_ADDR_WIDTH-1:0] lsu_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] lsu_commit_id_o,
    output wire [ `REG_DATA_WIDTH-1:0] lsu_bypass_bank_data_o,
    output wire                        alu_bypass_bank_o,
    output wire                        mul_bypass_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] mul_bypass_commit_id_o,

    // CSR寄存器写数据输出
    output wire [ `REG_DATA_WIDTH-1:0] csr_reg_wdata_o,
    output wire [ `REG_ADDR_WIDTH-1:0] csr_reg_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] csr_commit_id_o,
    output wire                        csr_reg_we_o,
    output wire                        csr_ticket_valid_o,

    // to csr reg
    output wire [`REG_DATA_WIDTH-1:0] csr_wdata_o,
    output wire                       csr_we_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o,

    // to ctrl
    output wire                        stall_flag_o,
    output wire                        jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_addr_o,
    // Expose the resolved BRU lane before the interrupt-address merge.  The
    // merged outputs above remain the architectural control interface; these
    // two sideband signals let the IFU PC mux preserve the same interrupt
    // priority without placing that wide merge on the late branch path.
    output wire                        bru_jump_flag_o,
    output wire [`INST_ADDR_WIDTH-1:0] bru_jump_addr_o,
    output wire                        bru_ifu_generic_redirect_o,
    output wire [`INST_ADDR_WIDTH-1:0] bru_ifu_generic_addr_o,
    output wire                        bru_cond_taken_redirect_o,
    output wire                        bru_cond_rollback_redirect_o,
    output wire [`INST_ADDR_WIDTH-1:0] bru_cond_taken_addr_o,
    output wire [`INST_ADDR_WIDTH-1:0] bru_cond_rollback_addr_o,
    output wire [`INST_ADDR_WIDTH-1:0] jump_sequential_addr_o,
    output wire                        fast_rollback_valid_o,
    output wire                        bpu_alt_recovery_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] fast_rollback_addr_o,
    output wire [`INST_ADDR_WIDTH-1:0] fast_rollback_next_addr_o,
    output wire                        bp_update_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_o,
    output wire                        bp_update_taken_o,
    output wire                        bp_update_static_taken_o,
    output wire                        bp_update_backward_o,
    output wire                        jalr_update_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_o,
    output wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_o,
    output wire                        bp_enh_update_valid_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_pc_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_target_o,
    output wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_next_o,
    output wire [`BP_KIND_WIDTH-1:0]   bp_enh_update_kind_o,
    output wire                        bp_enh_update_taken_o,
    output wire [BPU_GHR_BITS-1:0]     bp_enh_update_ghr_o,

    // 输出LSU未完成传输事务信号
    output wire mem_store_busy_o,
    output wire lsu_hot_cache_ready_o,
    output wire lsu_hot_cache_meta_valid_o,
    output wire [`BUS_ADDR_WIDTH-1:0] lsu_hot_cache_meta_addr_o,
    output wire lsu_hot_cache_meta_way_o,
    output wire lsu_hot_cache_meta_clear_o,
    output wire lsu_hot_cache_meta_live_store_valid_o,
    output wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
                lsu_hot_cache_meta_live_store_beat_o,
    output wire lsu_hot_cache_meta_queued_store_valid_o,
    output wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
                lsu_hot_cache_meta_queued_store_beat_o,
    output wire lsu_hot_cache_meta_split_store_valid_o,
    output wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
                lsu_hot_cache_meta_split_store_beat_o,
    output wire lsu_hot_cache_meta_fill_valid_o,
    output wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
                lsu_hot_cache_meta_fill_beat_o,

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
    // The direct P3 profile resolves every data dependency at registered WBU.
    // Keep the unused result-bank/bypass network out of that elaboration;
    // P4/P5 retain their existing banked paths.
    localparam bit STAGE3_INTERLOCKED = (PIPELINE_STAGES == 3);

    // 内部连线定义
    wire [`COMMIT_ID_WIDTH-1:0] alu_commit_id;

    // ALU握手相关信号
    wire                        alu_stall;

    // 新CSR握手相关信号
    wire                        csr_stall;

    wire                        alu_reg_we;
    wire [ `REG_ADDR_WIDTH-1:0] alu_reg_waddr;
    wire [ `REG_DATA_WIDTH-1:0] alu_agu_forward_data;

    wire [ `REG_DATA_WIDTH-1:0] lsu_reg_wdata;
    wire                        lsu_reg_we;
    wire [ `REG_ADDR_WIDTH-1:0] lsu_reg_waddr;
    wire [`COMMIT_ID_WIDTH-1:0] lsu_commit_id;
    wire                        lsu_mem_stall;
    wire                        lsu_mem_busy;

    wire                        bru_jump_flag;
    wire [`INST_ADDR_WIDTH-1:0] bru_jump_addr;
    wire                        bru_ifu_generic_redirect;
    wire [`INST_ADDR_WIDTH-1:0] bru_ifu_generic_addr;
    wire                        bru_cond_taken_redirect;
    wire                        bru_cond_rollback_redirect;
    wire [`INST_ADDR_WIDTH-1:0] bru_cond_taken_addr;
    wire [`INST_ADDR_WIDTH-1:0] bru_cond_rollback_addr;
    wire [`INST_ADDR_WIDTH-1:0] bru_jump_sequential_addr;
    wire                        bru_fast_rollback_valid;
    wire                        bru_bpu_alt_recovery_valid;
    wire [`INST_ADDR_WIDTH-1:0] bru_fast_rollback_addr;
    wire [`INST_ADDR_WIDTH-1:0] bru_fast_rollback_next_addr;
    wire                        bru_bp_update_valid;
    wire [`INST_ADDR_WIDTH-1:0] bru_bp_update_pc;
    wire                        bru_bp_update_taken;
    wire                        bru_bp_update_static_taken;
    wire                        bru_bp_update_backward;
    wire                        bru_jalr_update_valid;
    wire [`INST_ADDR_WIDTH-1:0] bru_jalr_update_pc;
    wire [`INST_ADDR_WIDTH-1:0] bru_jalr_update_target;
    wire                        bru_bp_enh_update_valid;
    wire [`INST_ADDR_WIDTH-1:0] bru_bp_enh_update_pc;
    wire [`INST_ADDR_WIDTH-1:0] bru_bp_enh_update_target;
    wire [`INST_ADDR_WIDTH-1:0] bru_bp_enh_update_next;
    wire [`BP_KIND_WIDTH-1:0]   bru_bp_enh_update_kind;
    wire                        bru_bp_enh_update_taken;
    wire [BPU_GHR_BITS-1:0]     bru_bp_enh_update_ghr;
    reg                         bp_update_valid_r;
    reg  [`INST_ADDR_WIDTH-1:0] bp_update_pc_r;
    reg                         bp_update_taken_r;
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
    wire                        mul_ticket_valid;
    wire                        div_ticket_valid;
    wire                        lsu_pending_ticket_valid;
    wire                        lsu_hot_ticket_valid;

    assign lsu_reg_wdata_o = lsu_reg_wdata;
    assign lsu_reg_we_o    = lsu_reg_we;
    assign lsu_reg_waddr_o = lsu_reg_waddr;
    assign lsu_commit_id_o = lsu_commit_id;
    // ALU results remain direct in P3.  WBU either consumes this current
    // allocation or captures it into its ticket-qualified skid FIFO.
    assign alu_ticket_valid_o = STAGE3_INTERLOCKED &&
                                stage3_issue_ticket_valid_i;
    assign alu_agu_forward_data_o =
        alu_agu_forward_data[`BUS_ADDR_WIDTH-1:0];
    assign mul_bypass_valid_o =
        STAGE3_INTERLOCKED ? 1'b0 : (mul_reg_we && mul_wb_ready_i);
    assign mul_bypass_commit_id_o = mul_commit_id;
    wire bypass_op1_used = !STAGE3_INTERLOCKED && |bypass_src_op1_i;
    wire bypass_op2_used = !STAGE3_INTERLOCKED && |bypass_src_op2_i;
    wire req_alu_exec = req_alu_i;
    // Dispatch already removes both bypass tokens for JAL/JALR link writes.
    // Do not re-qualify them here with the branch opcode: that late control
    // otherwise sits ahead of the operand mux, adder and result selector.
    // The bypass tokens are payload, while req_alu_exec is the action-valid
    // qualifier.  Consumers already use alu_reg_we_o/agu_forward_valid_o to
    // qualify the result, so an invalid or non-ALU payload may produce a
    // don't-care ALU value without making it architecturally visible.  Keep
    // the late dispatch-valid bit off the two wide operand/result cones.
    wire alu_pass_op1 = bypass_op1_used;
    wire alu_pass_op2 = bypass_op2_used;
    wire bjp_pass_op1 = 1'b0;
    wire mul_pass_op1 = req_mul_i && bypass_op1_used;
    wire mul_pass_op2 = req_mul_i && bypass_op2_used;
    wire mem_pass_op2 =
        req_mem_i && mem_op_store_i && bypass_op2_used;
    wire [`REG_DATA_WIDTH-1:0] bypass_data_op1;
    wire [`REG_DATA_WIDTH-1:0] bypass_data_op2;
    // Encode the six mutually-exclusive conditional branch operations before
    // the late bypass-data compare cone.  Mode 00 is also used for bubbles and
    // JAL/JALR, so stale unqualified dispatch payload cannot assert taken.
    // Modes 01/10/11 select EQ/signed-LT/unsigned-LT respectively; invert
    // distinguishes BEQ/BLT/BLTU from BNE/BGE/BGEU.
    wire [1:0] branch_compare_mode = {
        req_bjp_i & (bjp_op_blt_i | bjp_op_bge_i |
                     bjp_op_bltu_i | bjp_op_bgeu_i),
        req_bjp_i & (bjp_op_beq_i | bjp_op_bne_i |
                     bjp_op_bltu_i | bjp_op_bgeu_i)
    };
    wire branch_compare_invert =
        req_bjp_i & (bjp_op_bne_i | bjp_op_bge_i | bjp_op_bgeu_i);
    wire cond_branch_taken_local;
    wire alu_compare_eq;
    wire alu_compare_lt_signed;
    wire alu_compare_lt_unsigned;

    // P3 and every P4 configuration map BEQ/BNE to SUB and the ordered
    // branches to SLT/SLTU in dispatch.  Resolve their conditional branches
    // from the ALU flags, so the bypass-bank comparator is not elaborated for
    // either shared-ALU profile.  P5 keeps its local redirect cone.
    localparam bit USE_ALU_BRANCH_COMPARE =
        STAGE3_INTERLOCKED || ENABLE_PROFILE4_ALU_BRANCH_COMPARE;
    reg cond_branch_taken_from_alu;
    always_comb begin
        case (branch_compare_mode)
            2'b01: cond_branch_taken_from_alu =
                alu_compare_eq ^ branch_compare_invert;
            2'b10: cond_branch_taken_from_alu =
                alu_compare_lt_signed ^ branch_compare_invert;
            2'b11: cond_branch_taken_from_alu =
                alu_compare_lt_unsigned ^ branch_compare_invert;
            default: cond_branch_taken_from_alu = 1'b0;
        endcase
    end
    wire cond_branch_taken = USE_ALU_BRANCH_COMPARE ?
        cond_branch_taken_from_alu : cond_branch_taken_local;
    generate
        if (STAGE3_INTERLOCKED) begin : gen_stage3_no_bypass_bank
            assign bypass_data_op1 = alu_op1_i;
            assign bypass_data_op2 = alu_op2_i;
            assign lsu_bypass_bank_data_o = `ZeroWord;
            assign cond_branch_taken_local = 1'b0;
            assign alu_bypass_bank_o = 1'b0;
        end else begin : gen_exu_bypass_bank
            exu_bypass_bank #(
                .ENABLE_MISALIGNED_DATA (ENABLE_MISALIGNED_DATA),
                .USE_ASSOC_BYPASS_SELECT(ENABLE_MISALIGNED_DATA),
                .ENABLE_LOCAL_BRANCH_COMPARE(!USE_ALU_BRANCH_COMPARE)
            ) u_bypass_bank (
                .clk                (clk),
                .rst_n              (rst_n),
                .alu_write_en_i     (alu_reg_we_o),
                .alu_write_bank_i   (alu_result_bank_i),
                .alu_write_data_i   (alu_reg_wdata_o),
                .lsu_write_en_i     (lsu_reg_we),
                .lsu_write_data_i   (lsu_reg_wdata),
                .mul_write_en_i     (mul_bypass_valid_o),
                .mul_write_data_i   (mul_reg_wdata),
                .bypass_src_op1_i   (bypass_src_op1_i),
                .bypass_src_op2_i   (bypass_src_op2_i),
                .bypass_bank_op1_i  (bypass_bank_op1_i),
                .bypass_bank_op2_i  (bypass_bank_op2_i),
                .branch_raw_op1_i   (alu_op1_i),
                .branch_raw_op2_i   (alu_op2_i),
                .branch_compare_mode_i(branch_compare_mode),
                .branch_compare_invert_i(branch_compare_invert),
                .bypass_data_op1_o  (bypass_data_op1),
                .bypass_data_op2_o  (bypass_data_op2),
                .lsu_bypass_data_o  (lsu_bypass_bank_data_o),
                .cond_branch_taken_o(cond_branch_taken_local),
                .alu_bypass_bank_o  (alu_bypass_bank_o)
            );
        end
    endgenerate

    // misaligned_fetch信号连线
    wire misaligned_fetch_bru;
    wire link_misaligned_bru;
    // wire misaligned_fetch_alu; // 目前ALU不产生该信号，仅作为输入

    wire lsu_req_mem = req_mem_i;
    wire [`BUS_ADDR_WIDTH-1:0] lsu_mem_addr = mem_addr_i;
    wire [`REG_DATA_WIDTH-1:0] lsu_store_rs2_raw =
        mem_pass_op2 ? bypass_data_op2 : mem_wdata_i;
    // The operation bits and req_mem_i are fields of the same registered
    // dispatch payload.  Pass the type fields to LSU unchanged and keep the
    // request as the sole action qualifier there.  Re-gating every type bit
    // with req_mem_i made the request token feed store-size/split-mask decode,
    // then return through hot-cache metadata conflict control.  LSU already
    // gates all FIFO, split and AXI state with req_mem_i/valid_op, so this does
    // not expose an operation when the payload is invalid.
    wire agu_mem_op_lb = mem_op_lb_i;
    wire agu_mem_op_lh = mem_op_lh_i;
    wire agu_mem_op_lw = mem_op_lw_i;
    wire agu_mem_op_lbu = mem_op_lbu_i;
    wire agu_mem_op_lhu = mem_op_lhu_i;
    wire agu_mem_op_lwu;
    wire agu_mem_op_ld;
    wire agu_mem_op_load = mem_op_load_i;
    wire agu_mem_op_store = mem_op_store_i;
    wire agu_mem_op_sb = mem_op_sb_i;
    wire agu_mem_op_sh = mem_op_sh_i;
    wire agu_mem_op_sw = mem_op_sw_i;
    wire agu_mem_op_sd;
    wire [`REG_DATA_WIDTH-1:0] lsu_store_rs2_data =
        lsu_store_rs2_raw;
    wire [`REG_DATA_WIDTH-1:0] lsu_store_sb_data = {BUS_BYTES{lsu_store_rs2_data[7:0]}};
    wire [`REG_DATA_WIDTH-1:0] lsu_store_sh_data = {(BUS_BYTES / 2) {lsu_store_rs2_data[15:0]}};
    wire [`REG_DATA_WIDTH-1:0] lsu_store_sw_data = {(BUS_BYTES / 4) {lsu_store_rs2_data[31:0]}};
    wire [`REG_DATA_WIDTH-1:0] lsu_store_sd_data;
    wire                       lsu_mem_op_amo;
    wire [`AMO_OP_WIDTH-1:0]   lsu_mem_amo_op;
    wire                       lsu_mem_op_amo_d;

    generate
        if (ENABLE_RV64) begin : gen_rv64_mem_ops
            assign agu_mem_op_lwu = mem_op_lwu_i;
            assign agu_mem_op_ld  = mem_op_ld_i;
            assign agu_mem_op_sd  = mem_op_sd_i;
            assign lsu_store_sd_data = lsu_store_rs2_data;
        end else begin : gen_rv32_mem_ops
            assign agu_mem_op_lwu = 1'b0;
            assign agu_mem_op_ld  = 1'b0;
            assign agu_mem_op_sd  = 1'b0;
            assign lsu_store_sd_data = {`REG_DATA_WIDTH{1'b0}};
        end
    endgenerate

    generate
        if (ENABLE_A) begin : gen_a_mem_ops
            assign lsu_mem_op_amo = req_mem_i && mem_op_amo_i;
            assign lsu_mem_amo_op = lsu_mem_op_amo ? mem_amo_op_i : `AMO_OP_NONE;
            if (ENABLE_RV64) begin : gen_rv64_amo_d
                assign lsu_mem_op_amo_d = req_mem_i && mem_op_amo_d_i;
            end else begin : gen_no_rv64_amo_d
                assign lsu_mem_op_amo_d = 1'b0;
            end
        end else begin : gen_no_a_mem_ops
            assign lsu_mem_op_amo = 1'b0;
            assign lsu_mem_amo_op = `AMO_OP_NONE;
            assign lsu_mem_op_amo_d = 1'b0;
        end
    endgenerate

    wire [`REG_DATA_WIDTH-1:0] lsu_mem_wdata =
	        ({`REG_DATA_WIDTH{agu_mem_op_sb}} & lsu_store_sb_data) |
	        ({`REG_DATA_WIDTH{agu_mem_op_sh}} & lsu_store_sh_data) |
	        ({`REG_DATA_WIDTH{agu_mem_op_sw}} & lsu_store_sw_data) |
	        ({`REG_DATA_WIDTH{agu_mem_op_sd}} & lsu_store_sd_data);

    // 地址生成单元模块例化 
    exu_lsu #(
        .C_M_AXI_ID_WIDTH  (`BUS_ID_WIDTH),
        .C_M_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_M_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH),
        .ENABLE_RV64           (ENABLE_RV64),
        .ENABLE_A              (ENABLE_A),
        .ENABLE_MISALIGNED_DATA(ENABLE_MISALIGNED_DATA),
        .ENABLE_LSU_HOT_CACHE  (ENABLE_LSU_HOT_CACHE),
        .LSU_HOT_CACHE_DEPTH   (LSU_HOT_CACHE_DEPTH),
        .LSU_HOT_CACHE_WAYS    (LSU_HOT_CACHE_WAYS),
        .COMPACT_STAGE3_WADDR  (STAGE3_INTERLOCKED)
    ) u_lsu_lsu (
        .clk                         (clk),
        .rst_n                       (rst_n),
        .req_mem_i                   (lsu_req_mem),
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
        .mem_op_amo_i                (lsu_mem_op_amo),
        .mem_amo_op_i                (lsu_mem_amo_op),
        .mem_op_amo_d_i              (lsu_mem_op_amo_d),
        .rd_addr_i                   (reg_waddr_i),
        .mem_addr_i                  (lsu_mem_addr),
        .mem_wdata_i                 (lsu_mem_wdata),
        .mem_wmask_i                 (mem_wmask_i),
        .commit_id_i                 (mem_commit_id_i),
        .stage3_ticket_valid_i       (STAGE3_INTERLOCKED &&
                                      stage3_issue_ticket_valid_i),
        .int_assert_i                (int_assert_i),
        .mem_stall_o                 (lsu_mem_stall),
        .mem_busy_o                  (lsu_mem_busy),
        .lsu_hot_cache_hit_i         (lsu_hot_cache_hit_i),
        .lsu_hot_cache_way_i         (lsu_hot_cache_way_i),
        .lsu_hot_cache_ready_o       (lsu_hot_cache_ready_o),
        .lsu_hot_cache_meta_valid_o  (lsu_hot_cache_meta_valid_o),
        .lsu_hot_cache_meta_addr_o   (lsu_hot_cache_meta_addr_o),
        .lsu_hot_cache_meta_way_o    (lsu_hot_cache_meta_way_o),
        .lsu_hot_cache_meta_clear_o  (lsu_hot_cache_meta_clear_o),
        .lsu_hot_cache_meta_live_store_valid_o
                                      (lsu_hot_cache_meta_live_store_valid_o),
        .lsu_hot_cache_meta_live_store_beat_o
                                      (lsu_hot_cache_meta_live_store_beat_o),
        .lsu_hot_cache_meta_queued_store_valid_o
                                      (lsu_hot_cache_meta_queued_store_valid_o),
        .lsu_hot_cache_meta_queued_store_beat_o
                                      (lsu_hot_cache_meta_queued_store_beat_o),
        .lsu_hot_cache_meta_split_store_valid_o
                                      (lsu_hot_cache_meta_split_store_valid_o),
        .lsu_hot_cache_meta_split_store_beat_o
                                      (lsu_hot_cache_meta_split_store_beat_o),
        .lsu_hot_cache_meta_fill_valid_o
                                      (lsu_hot_cache_meta_fill_valid_o),
        .lsu_hot_cache_meta_fill_beat_o
                                      (lsu_hot_cache_meta_fill_beat_o),
        .reg_wdata_o                 (lsu_reg_wdata),
        .reg_we_o                    (lsu_reg_we),
        .reg_hot_we_o                (lsu_bypass_hot_valid_o),
        .reg_pending_waddr_o         (lsu_pending_reg_waddr_o),
        .pending_commit_id_o         (lsu_pending_commit_id_o),
        .pending_ticket_valid_o      (lsu_pending_ticket_valid),
        .reg_hot_waddr_o             (lsu_hot_reg_waddr_o),
        .hot_commit_id_o             (lsu_hot_commit_id_o),
        .hot_ticket_valid_o          (lsu_hot_ticket_valid),
        .reg_dtcm_bypass_lookahead_valid_o
                                      (lsu_dtcm_bypass_lookahead_valid_o),
        .reg_dtcm_bypass_lookahead_commit_id_o
                                      (lsu_dtcm_bypass_lookahead_commit_id_o),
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
    exu_alu #(
        .ENABLE_RV64(ENABLE_RV64),
        .ENABLE_ZBA (ENABLE_ZBA),
        .ENABLE_ZBB (ENABLE_ZBB),
        .ENABLE_ZBS (ENABLE_ZBS),
        .COMPACT_STAGE3_WADDR(STAGE3_INTERLOCKED)
    ) u_alu (
        .rst_n                  (rst_n),
        .req_alu_i              (req_alu_exec),
        .hazard_stall_i         (hazard_stall_i),         // 来自HDU的冒险暂停信号
        .alu_op1_i              (alu_op1_i),
        .alu_op2_i              (alu_op2_i),
        .alu_op_info_i          (alu_op_info_i),
        .alu_result_sel_i       (alu_result_sel_i),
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
        .misaligned_fetch_i     (link_misaligned_bru),
        .result_o               (alu_reg_wdata_o),
        .agu_forward_result_o   (alu_agu_forward_data),
        .agu_forward_valid_o    (alu_agu_forward_valid_o),
        .compare_eq_o           (alu_compare_eq),
        .compare_lt_signed_o    (alu_compare_lt_signed),
        .compare_lt_unsigned_o  (alu_compare_lt_unsigned),
        .reg_we_o               (alu_reg_we_o),
        .reg_waddr_o            (alu_reg_waddr_o),
        .commit_id_o            (alu_commit_id)
    );

    // 分支单元模块例化 - 使用从顶层接收的dispatch信号
    exu_bru #(
        .ENABLE_C           (ENABLE_C),
        .ENABLE_BPU_LEGACY  (ENABLE_BPU_LEGACY),
        .ENABLE_BPU_ENHANCED(ENABLE_BPU_ENHANCED),
        .BPU_GHR_BITS       (BPU_GHR_BITS)
    ) u_bru (
        .rst_n                (rst_n),
        .req_bjp_i            (req_bjp_i),
        .bjp_op_jal_i         (bjp_op_jal_i),
        .bjp_op_beq_i         (bjp_op_beq_i),
        .bjp_op_bne_i         (bjp_op_bne_i),
        .bjp_op_blt_i         (bjp_op_blt_i),
        .bjp_op_bltu_i        (bjp_op_bltu_i),
        .bjp_op_bge_i         (bjp_op_bge_i),
        .bjp_op_bgeu_i        (bjp_op_bgeu_i),
        .bjp_op_jalr_i        (bjp_op_jalr_i),
        .is_pred_branch_i     (is_pred_branch_i),       // 预测分支指令标志输入
        .is_pred_jalr_i       (is_pred_jalr_i),
        .pred_target_i        (pred_target_i),
        .pred_taken_i         (pred_taken_i),
        .pred_ghr_i           (pred_ghr_i),
        // 信号
        .bjp_adder_result_i   (bjp_adder_result_i),
        .inst_i               (inst_i),
        .inst_len_2_i         (inst_len_2_i),
        .dec_imm_i            (dec_imm_i),
        .bp_update_pc_i       (inst_addr_i),
        .reg1_rdata_i         (reg1_rdata_i),
        .bjp_pass_op1_i       (bjp_pass_op1),
        .bjp_bypass_data_op1_i(bypass_data_op1),
        .cond_branch_taken_i  (cond_branch_taken),
        .sys_op_fence_i       (sys_op_fence_i),
        .int_assert_i         (int_assert_i),
        .int_addr_i           (int_addr_i),
        .jump_flag_o          (bru_jump_flag),
        .jump_addr_o          (bru_jump_addr),
        .jump_sequential_addr_o(bru_jump_sequential_addr),
        .ifu_generic_redirect_o(bru_ifu_generic_redirect),
        .ifu_generic_addr_o   (bru_ifu_generic_addr),
        .cond_taken_redirect_o(bru_cond_taken_redirect),
        .cond_rollback_redirect_o(bru_cond_rollback_redirect),
        .cond_taken_addr_o    (bru_cond_taken_addr),
        .cond_rollback_addr_o (bru_cond_rollback_addr),
        .fast_rollback_valid_o(bru_fast_rollback_valid),
        .bpu_alt_recovery_valid_o(bru_bpu_alt_recovery_valid),
        .fast_rollback_addr_o (bru_fast_rollback_addr),
        .fast_rollback_next_addr_o(bru_fast_rollback_next_addr),
        .bp_update_valid_o    (bru_bp_update_valid),
        .bp_update_pc_o       (bru_bp_update_pc),
        .bp_update_taken_o    (bru_bp_update_taken),
        .bp_update_static_taken_o(bru_bp_update_static_taken),
        .bp_update_backward_o (bru_bp_update_backward),
        .jalr_update_valid_o  (bru_jalr_update_valid),
        .jalr_update_pc_o     (bru_jalr_update_pc),
        .jalr_update_target_o (bru_jalr_update_target),
        .bp_enh_update_valid_o(bru_bp_enh_update_valid),
        .bp_enh_update_pc_o   (bru_bp_enh_update_pc),
        .bp_enh_update_target_o(bru_bp_enh_update_target),
        .bp_enh_update_next_o (bru_bp_enh_update_next),
        .bp_enh_update_kind_o (bru_bp_enh_update_kind),
        .bp_enh_update_taken_o(bru_bp_enh_update_taken),
        .bp_enh_update_ghr_o  (bru_bp_enh_update_ghr),
        // 连接misaligned_fetch信号
        .misaligned_fetch_o   (misaligned_fetch_bru),
        .link_misaligned_o    (link_misaligned_bru)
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

    // 乘法单元
    exu_mul #(
        // The hot-cache profile is the repository's throughput build used by
        // CoreMark.  Keep its parallel fast-low multiplier unchanged while
        // allowing the default area profile to reuse one DSP.
        .AREA_OPT(!ENABLE_LSU_HOT_CACHE),
        // P3 retains the normal registered EX-to-WBU result boundary, but
        // does not need the iterative RV32 control machine.
        .SINGLE_CYCLE_RV32(STAGE3_INTERLOCKED && !ENABLE_RV64),
        .COMPACT_STAGE3_WADDR(STAGE3_INTERLOCKED)
    ) u_mul (
        .clk                    (clk),
        .rst_n                  (rst_n),
        .wb_ready               (mul_wb_ready_i),
        .reg_waddr_i            (reg_waddr_i),
        .reg1_rdata_i           (mul_op1_i),
        .reg2_rdata_i           (mul_op2_i),
        .commit_id_i            (mul_commit_id_i),
        .stage3_ticket_valid_i  (STAGE3_INTERLOCKED &&
                                 stage3_issue_ticket_valid_i),
        .req_mul_i              (req_mul_i),
        .mul_op_mul_i           (mul_op_mul_i),
        .mul_op_mulh_i          (mul_op_mulh_i),
        .mul_op_mulhsu_i        (mul_op_mulhsu_i),
        .mul_op_mulhu_i         (mul_op_mulhu_i),
        .mul_op_clmul_i         (mul_op_clmul_i),
        .mul_op_clmulh_i        (mul_op_clmulh_i),
        .mul_op_clmulr_i        (mul_op_clmulr_i),
        .mul_pass_op1_i         (mul_pass_op1),
        .mul_pass_op2_i         (mul_pass_op2),
        .alu_result_bypass_op1_i(bypass_data_op1),
        .alu_result_bypass_op2_i(bypass_data_op2),
        .int_assert_i           (int_assert_i),
        .mul_stall_flag_o       (mul_stall_flag),
        .reg_wdata_o            (mul_reg_wdata),
        .reg_we_o               (mul_reg_we),
        .reg_waddr_o            (mul_reg_waddr),
        .commit_id_o            (mul_commit_id),
        .stage3_ticket_valid_o  (mul_ticket_valid)
    );

    // 除法单元
    exu_div #(
        .COMPACT_STAGE3_WADDR(STAGE3_INTERLOCKED)
    ) u_div (
        .clk             (clk),
        .rst_n           (rst_n),
        .wb_ready        (div_wb_ready_i),
        .reg_waddr_i     (reg_waddr_i),
        .reg1_rdata_i    (div_op1_i),
        .reg2_rdata_i    (div_op2_i),
        .commit_id_i     (div_commit_id_i),
        .stage3_ticket_valid_i(STAGE3_INTERLOCKED &&
                               stage3_issue_ticket_valid_i),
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
        .commit_id_o     (div_commit_id),
        .stage3_ticket_valid_o(div_ticket_valid)
    );

    assign mul_reg_wdata_o = mul_reg_wdata;
    assign mul_reg_we_o    = mul_reg_we;
    assign mul_reg_waddr_o = mul_reg_waddr;
    assign mul_commit_id_o = mul_commit_id;
    assign mul_ticket_valid_o = mul_ticket_valid;

    assign div_reg_wdata_o = div_reg_wdata;
    assign div_reg_we_o    = div_reg_we;
    assign div_reg_waddr_o = div_reg_waddr;
    assign div_commit_id_o = div_commit_id;
    assign div_ticket_valid_o = div_ticket_valid;
    assign alu_commit_id_o = alu_commit_id;
    assign lsu_pending_ticket_valid_o = lsu_pending_ticket_valid;
    assign lsu_hot_ticket_valid_o = lsu_hot_ticket_valid;

    // CSR carries no deferred result payload.  Dispatch retains its direct
    // request until WBU accepts it, so the issue-cycle ticket is its exact
    // ownership proof.
    assign csr_ticket_valid_o = STAGE3_INTERLOCKED &&
                                stage3_issue_ticket_valid_i;

    assign mem_stall_o = lsu_mem_stall;
    assign mem_store_busy_o = lsu_mem_busy;
    assign stall_flag_o    = mul_stall_flag | div_stall_flag | alu_stall |
                             csr_stall | lsu_mem_stall;
    assign jump_flag_o     = bru_jump_flag || int_jump_i;
    assign jump_addr_o     = int_jump_i ? int_addr_i : bru_jump_addr;
    assign bru_jump_flag_o = bru_jump_flag;
    assign bru_jump_addr_o = bru_jump_addr;
    assign bru_ifu_generic_redirect_o = bru_ifu_generic_redirect;
    assign bru_ifu_generic_addr_o = bru_ifu_generic_addr;
    assign bru_cond_taken_redirect_o = bru_cond_taken_redirect;
    assign bru_cond_rollback_redirect_o = bru_cond_rollback_redirect;
    assign bru_cond_taken_addr_o = bru_cond_taken_addr;
    assign bru_cond_rollback_addr_o = bru_cond_rollback_addr;
    assign jump_sequential_addr_o = int_jump_i ?
        (int_addr_i + `INST_ADDR_WIDTH'd4) : bru_jump_sequential_addr;
    assign fast_rollback_valid_o = bru_fast_rollback_valid && !int_jump_i;
    assign bpu_alt_recovery_valid_o = bru_bpu_alt_recovery_valid && !int_jump_i;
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
        bp_update_pc_r    <= bru_bp_update_pc;
        bp_update_taken_r <= bru_bp_update_taken;
        bp_update_static_taken_r <= bru_bp_update_static_taken;
        bp_update_backward_r <= bru_bp_update_backward;
        jalr_update_pc_r <= bru_jalr_update_pc;
        jalr_update_target_r <= bru_jalr_update_target;
    end

    assign bp_update_valid_o  = bp_update_valid_r;
    assign bp_update_pc_o     = bp_update_pc_r;
    assign bp_update_taken_o  = bp_update_taken_r;
    assign bp_update_static_taken_o = bp_update_static_taken_r;
    assign bp_update_backward_o = bp_update_backward_r;
    assign jalr_update_valid_o = jalr_update_valid_r;
    assign jalr_update_pc_o = jalr_update_pc_r;
    assign jalr_update_target_o = jalr_update_target_r;

    generate
        if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_bp_update_pipe
            reg                         bp_enh_update_valid_r;
            reg  [`INST_ADDR_WIDTH-1:0] bp_enh_update_pc_r;
            reg  [`INST_ADDR_WIDTH-1:0] bp_enh_update_target_r;
            reg  [`INST_ADDR_WIDTH-1:0] bp_enh_update_next_r;
            reg  [`BP_KIND_WIDTH-1:0]   bp_enh_update_kind_r;
            reg                         bp_enh_update_taken_r;
            reg  [BPU_GHR_BITS-1:0]     bp_enh_update_ghr_r;

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    bp_enh_update_valid_r <= 1'b0;
                end else begin
                    bp_enh_update_valid_r <= bru_bp_enh_update_valid;
                end
            end

            always @(posedge clk) begin
                bp_enh_update_pc_r <= bru_bp_enh_update_pc;
                bp_enh_update_target_r <= bru_bp_enh_update_target;
                bp_enh_update_next_r <= bru_bp_enh_update_next;
                bp_enh_update_kind_r <= bru_bp_enh_update_kind;
                bp_enh_update_taken_r <= bru_bp_enh_update_taken;
                bp_enh_update_ghr_r <= bru_bp_enh_update_ghr;
            end

            assign bp_enh_update_valid_o = bp_enh_update_valid_r;
            assign bp_enh_update_pc_o = bp_enh_update_pc_r;
            assign bp_enh_update_target_o = bp_enh_update_target_r;
            assign bp_enh_update_next_o = bp_enh_update_next_r;
            assign bp_enh_update_kind_o = bp_enh_update_kind_r;
            assign bp_enh_update_taken_o = bp_enh_update_taken_r;
            assign bp_enh_update_ghr_o = bp_enh_update_ghr_r;
        end else begin : gen_no_enhanced_bp_update_pipe
            assign bp_enh_update_valid_o = 1'b0;
            assign bp_enh_update_pc_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_target_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_next_o = {`INST_ADDR_WIDTH{1'b0}};
            assign bp_enh_update_kind_o = `BPKIND_INVALID;
            assign bp_enh_update_taken_o = 1'b0;
            assign bp_enh_update_ghr_o = {BPU_GHR_BITS{1'b0}};
        end
    endgenerate

    // 将SYS操作信号连接到输出
    assign exu_op_ecall_o     = sys_op_ecall_i;
    assign exu_op_ebreak_o    = sys_op_ebreak_i;
    assign exu_op_mret_o      = sys_op_mret_i;

    assign misaligned_load_o  = req_mem_i && mem_misaligned_load_i;
    assign misaligned_store_o = req_mem_i && mem_misaligned_store_i;

    // misaligned_fetch信号输出
    assign misaligned_fetch_o = misaligned_fetch_bru;

endmodule
