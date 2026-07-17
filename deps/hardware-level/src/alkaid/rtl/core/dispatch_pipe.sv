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

// 将dispatch分发结果向执行模块传递的流水线寄存器
module dispatch_pipe #(
    parameter bit ENABLE_RV64 = 1'b0,
    parameter bit ENABLE_C    = 1'b0,
    parameter bit ENABLE_A    = 1'b0,
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    parameter int BPU_GHR_BITS = 2,
    parameter int LSU_HOT_CACHE_EPOCH_WIDTH = 1
) (
    input wire                     clk,
    input wire                     rst_n,
    input wire [`CU_BUS_WIDTH-1:0] stall_flag_i, // 流水线暂停标志

    // 指令有效信号输入
    input wire                        inst_valid_i,
    input wire [`INST_DATA_WIDTH-1:0] inst_i,        // 指令内容
    input wire                        inst_len_2_i,

    // 指令信息输入端口
    input wire [`INST_ADDR_WIDTH-1:0] inst_addr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // 额外的信号直接从IDU传递
    input wire                       reg_we_i,
    input wire [`REG_ADDR_WIDTH-1:0] reg_waddr_i,
    input wire                       csr_we_i,
    // 寄存rs1/rs2数据
    input wire [ `REG_DATA_WIDTH-1:0] rs1_rdata_i,
    input wire [ `REG_DATA_WIDTH-1:0] rs2_rdata_i,
    input wire                       pred_taken_i,
    input wire                       is_pred_branch_i,  // 预测分支信号输入
    input wire                       is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [BPU_GHR_BITS-1:0]    pred_ghr_i,
    // 非法指令信号输入
    input wire                       illegal_inst_i,

    // ALU输入端口
    input wire                     req_alu_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_op1_i,
    input wire [ `REG_DATA_WIDTH-1:0] alu_op2_i,
    input wire [`ALU_OP_WIDTH-1:0] alu_op_info_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_i,
    input wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_i,
    input wire                     bypass_bank_op1_i,
    input wire                     bypass_bank_op2_i,
    input wire                     alu_result_bank_i,

    // BJP输入端口
    input wire        req_bjp_i,
    input wire        bjp_op_jal_i,
    input wire        bjp_op_beq_i,
    input wire        bjp_op_bne_i,
    input wire        bjp_op_blt_i,
    input wire        bjp_op_bltu_i,
    input wire        bjp_op_bge_i,
    input wire        bjp_op_bgeu_i,
    input wire        bjp_op_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i,

    // MUL输入端口
    input wire        req_mul_i,
    input wire        mul_op_mul_i,
    input wire        mul_op_mulh_i,
    input wire        mul_op_mulhsu_i,
    input wire        mul_op_mulhu_i,

    // DIV输入端口
    input wire        req_div_i,
    input wire        div_op_div_i,
    input wire        div_op_divu_i,
    input wire        div_op_rem_i,
    input wire        div_op_remu_i,
    input wire        div_op_word_i,

    // CSR输入端口
    input wire        req_csr_i,
    input wire        csr_csrrw_i,
    input wire        csr_csrrs_i,
    input wire        csr_csrrc_i,

    // MEM输入端口
    input wire req_mem_i,
    input wire mem_op_lb_i,
    input wire mem_op_lh_i,
    input wire mem_op_lw_i,
    input wire mem_op_lbu_i,
    input wire mem_op_lhu_i,
    input wire mem_op_lwu_i,
    input wire mem_op_ld_i,
    input wire mem_op_load_i,
    input wire mem_op_store_i,
    input wire mem_op_sb_i,
    input wire mem_op_sh_i,
    input wire mem_op_sw_i,
    input wire mem_op_sd_i,
    input wire mem_op_amo_i,
    input wire [`AMO_OP_WIDTH-1:0] mem_amo_op_i,
    input wire mem_op_amo_d_i,
    input wire [`BUS_ADDR_WIDTH-1:0] mem_addr_i,
    input wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_i,
    input wire mem_misaligned_load_i,
    input wire mem_misaligned_store_i,
    input wire lsu_hot_cache_hit_i,
    input wire lsu_hot_cache_way_i,
    input wire [LSU_HOT_CACHE_EPOCH_WIDTH-1:0] lsu_hot_cache_epoch_i,
    input wire lsu_hot_cache_meta_update_i,

    // SYS输入端口
    input wire sys_op_nop_i,
    input wire sys_op_mret_i,
    input wire sys_op_ecall_i,
    input wire sys_op_ebreak_i,
    input wire sys_op_fence_i,
    input wire sys_op_dret_i,

    // 指令信息输出端口
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    // 指令有效信号输出
    output wire                        inst_valid_o,
    output wire [`INST_DATA_WIDTH-1:0] inst_o,        // 指令内容
    output wire                        inst_len_2_o,

    // 额外的信号输出到其他模块
    output wire                       reg_we_o,
    output wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o,
    output wire                       csr_we_o,
    // 寄存rs1/rs2数据
    output wire [ `REG_DATA_WIDTH-1:0] rs1_rdata_o,
    output wire                       pred_taken_o,
    output wire [BPU_GHR_BITS-1:0]    pred_ghr_o,

    // ALU输出端口
    output wire                     req_alu_o,
    output wire [ `REG_DATA_WIDTH-1:0] alu_op1_o,
    output wire [ `REG_DATA_WIDTH-1:0] alu_op2_o,
    output wire [`ALU_OP_WIDTH-1:0] alu_op_info_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o,
    output wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o,
    output wire                         bypass_bank_op1_o,
    output wire                         bypass_bank_op2_o,
    output wire                         alu_result_bank_o,

    // BJP输出端口
    output wire        req_bjp_o,
    output wire        bjp_op_jal_o,
    output wire        bjp_op_beq_o,
    output wire        bjp_op_bne_o,
    output wire        bjp_op_blt_o,
    output wire        bjp_op_bltu_o,
    output wire        bjp_op_bge_o,
    output wire        bjp_op_bgeu_o,
    output wire        bjp_op_jalr_o,
    // 端口
    output wire [`INST_ADDR_WIDTH-1:0] bjp_adder_result_o,
    // MUL输出端口
    output wire        req_mul_o,
    output wire [`REG_DATA_WIDTH-1:0] mul_op1_o,
    output wire [`REG_DATA_WIDTH-1:0] mul_op2_o,
    output wire        mul_op_mul_o,
    output wire        mul_op_mulh_o,
    output wire        mul_op_mulhsu_o,
    output wire        mul_op_mulhu_o,

    // DIV输出端口
    output wire        req_div_o,
    output wire [`REG_DATA_WIDTH-1:0] div_op1_o,
    output wire [`REG_DATA_WIDTH-1:0] div_op2_o,
    output wire        div_op_div_o,
    output wire        div_op_divu_o,
    output wire        div_op_rem_o,
    output wire        div_op_remu_o,
    output wire        div_op_word_o,

    // CSR输出端口
    output wire        req_csr_o,
    output wire [`BUS_ADDR_WIDTH-1:0] csr_addr_o,
    output wire [`REG_DATA_WIDTH-1:0] csr_op1_o,
    output wire        csr_csrrw_o,
    output wire        csr_csrrs_o,
    output wire        csr_csrrc_o,

    // MEM输出端口
    output wire req_mem_o,
    output wire mem_op_lb_o,
    output wire mem_op_lh_o,
    output wire mem_op_lw_o,
    output wire mem_op_lbu_o,
    output wire mem_op_lhu_o,
    output wire mem_op_lwu_o,
    output wire mem_op_ld_o,
    output wire mem_op_load_o,
    output wire mem_op_store_o,
    output wire mem_op_sb_o,
    output wire mem_op_sh_o,
    output wire mem_op_sw_o,
    output wire mem_op_sd_o,
    output wire mem_op_amo_o,
    output wire [`AMO_OP_WIDTH-1:0] mem_amo_op_o,
    output wire mem_op_amo_d_o,
    output wire [`BUS_ADDR_WIDTH-1:0] mem_addr_o,
    output wire [`REG_DATA_WIDTH-1:0] mem_wdata_o,
    output wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o,
    output wire mem_misaligned_load_o,
    output wire mem_misaligned_store_o,
    output wire lsu_hot_cache_hit_o,
    output wire lsu_hot_cache_way_o,
    output wire [LSU_HOT_CACHE_EPOCH_WIDTH-1:0] lsu_hot_cache_epoch_o,
    // SYS输出端口
    output wire sys_op_nop_o,
    output wire sys_op_mret_o,
    output wire sys_op_ecall_o,
    output wire sys_op_ebreak_o,
    output wire sys_op_fence_o,
    output wire sys_op_dret_o,
    output wire is_pred_branch_o,  // 预测分支信号输出
    output wire is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    // 非法指令信号输出
    output wire illegal_inst_o
);

    wire                        flush_en = stall_flag_i[`CU_STALL_ID] |
                                           stall_flag_i[`CU_FLUSH];
    wire stall_en = stall_flag_i[`CU_STALL_DISPATCH];
    wire reg_update_en = ~stall_en;

    localparam int BYPASS_CTRL_WIDTH = (`BYPASS_SRC_WIDTH * 2) + 3;
    typedef struct packed {
        logic [`INST_ADDR_WIDTH-1:0] inst_addr;
        logic [`COMMIT_ID_WIDTH-1:0] commit_id;
        logic                        reg_we;
        logic [`REG_ADDR_WIDTH-1:0]  reg_waddr;
        logic [`REG_DATA_WIDTH-1:0]  rs1_rdata;
        logic [`REG_DATA_WIDTH-1:0]  rs2_rdata;
        logic [`REG_DATA_WIDTH-1:0]  alu_op1;
        logic [`REG_DATA_WIDTH-1:0]  alu_op2;
        logic [`INST_ADDR_WIDTH-1:0] bjp_adder_result;
        logic [`BUS_ADDR_WIDTH-1:0]  mem_addr;
        logic [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask;
        logic                        mem_misaligned_load;
        logic                        mem_misaligned_store;
        logic                        lsu_hot_cache_hit;
        logic                        lsu_hot_cache_way;
        logic [LSU_HOT_CACHE_EPOCH_WIDTH-1:0] lsu_hot_cache_epoch;
        logic                        is_pred_branch;
        logic                        is_pred_jalr;
        logic [`INST_ADDR_WIDTH-1:0] pred_target;
        logic [`INST_DATA_WIDTH-1:0] inst;
        logic [`BUS_ADDR_WIDTH-1:0]  csr_addr;
        logic [`ALU_OP_WIDTH-1:0]    alu_op_info;
        logic [7:0]                  bjp_ctrl;
        logic [3:0]                  mul_ctrl;
        logic [4:0]                  div_ctrl;
        logic [2:0]                  csr_ctrl;
        logic [12:0]                 mem_ctrl;
        logic [BYPASS_CTRL_WIDTH-1:0] bypass_ctrl;
    } pipe_payload_t;

    pipe_payload_t payload_q;
    pipe_payload_t payload_d;

    logic inst_valid_q;
    logic illegal_inst_q;
    logic req_alu_q;
    logic req_bjp_q;
    logic req_mul_q;
    logic req_div_q;
    logic req_csr_q;
    logic req_mem_q;
    logic [5:0] sys_ctrl_q;

    wire ctrl_clear = flush_en || !inst_valid_i;
    wire div_op_word_pipe_i;

    generate
        if (ENABLE_RV64) begin : gen_rv64_div_ctrl
            assign div_op_word_pipe_i = div_op_word_i;
        end else begin : gen_no_rv64_div_ctrl
            assign div_op_word_pipe_i = 1'b0;
        end
    endgenerate

    generate
        if (ENABLE_C) begin : gen_c_inst_len
            logic inst_len_2_q;

            always_ff @(posedge clk) begin
                if (reg_update_en) begin
                    inst_len_2_q <= inst_len_2_i;
                end
            end

            assign inst_len_2_o = inst_len_2_q;
        end else begin : gen_no_c_inst_len
            assign inst_len_2_o = 1'b0;
        end
    endgenerate

    generate
        if (ENABLE_A) begin : gen_a_amo_ctrl
            logic [`AMO_OP_WIDTH+1:0] amo_ctrl_q;
            wire [`AMO_OP_WIDTH+1:0] amo_ctrl_d;

            if (ENABLE_RV64) begin : gen_rv64_amo_ctrl
                assign amo_ctrl_d = {mem_op_amo_i, mem_amo_op_i, mem_op_amo_d_i};
            end else begin : gen_rv32_amo_ctrl
                assign amo_ctrl_d = {mem_op_amo_i, mem_amo_op_i, 1'b0};
            end

            always_ff @(posedge clk) begin
                if (reg_update_en) begin
                    amo_ctrl_q <= amo_ctrl_d;
                end
            end

            assign mem_op_amo_o = amo_ctrl_q[`AMO_OP_WIDTH+1];
            assign mem_amo_op_o = amo_ctrl_q[`AMO_OP_WIDTH:1];
            if (ENABLE_RV64) begin : gen_rv64_amo_out
                assign mem_op_amo_d_o = amo_ctrl_q[0];
            end else begin : gen_rv32_amo_out
                assign mem_op_amo_d_o = 1'b0;
            end
        end else begin : gen_no_a_amo_ctrl
            assign mem_op_amo_o = 1'b0;
            assign mem_amo_op_o = `AMO_OP_NONE;
            assign mem_op_amo_d_o = 1'b0;
        end
    endgenerate

    always_comb begin
        payload_d.inst_addr = inst_addr_i;
        payload_d.commit_id = commit_id_i;
        payload_d.reg_we = reg_we_i;
        payload_d.reg_waddr = reg_waddr_i;
        payload_d.rs1_rdata = rs1_rdata_i;
        payload_d.rs2_rdata = rs2_rdata_i;
        payload_d.alu_op1 = alu_op1_i;
        payload_d.alu_op2 = alu_op2_i;
        payload_d.bjp_adder_result =
            req_bjp_i ? bjp_adder_result_i : {`INST_ADDR_WIDTH{1'b0}};
        payload_d.mem_addr = req_mem_i ? mem_addr_i : {`BUS_ADDR_WIDTH{1'b0}};
        payload_d.mem_wmask =
            req_mem_i ? mem_wmask_i : {(`BUS_DATA_WIDTH/8){1'b0}};
        payload_d.mem_misaligned_load = req_mem_i && mem_misaligned_load_i;
        payload_d.mem_misaligned_store = req_mem_i && mem_misaligned_store_i;
        // Data token validity is carried by req_mem_q/inst_valid_q.  Keeping
        // issue_accept and late LSU completion out of the token D cone avoids
        // rebuilding the response -> issue -> AGU -> hot lookup feedback path.
        payload_d.lsu_hot_cache_hit = lsu_hot_cache_hit_i;
        payload_d.lsu_hot_cache_way =
            lsu_hot_cache_hit_i && lsu_hot_cache_way_i;
        payload_d.lsu_hot_cache_epoch = lsu_hot_cache_epoch_i;
        payload_d.is_pred_branch = is_pred_branch_i;
        payload_d.is_pred_jalr = is_pred_jalr_i;
        payload_d.pred_target = pred_target_i;
        payload_d.inst = inst_i;
        payload_d.csr_addr =
            {{(`BUS_ADDR_WIDTH-`CSR_ADDR_WIDTH){1'b0}}, inst_i[31:20]};
        payload_d.alu_op_info = alu_op_info_i;
        payload_d.bjp_ctrl = {bjp_op_jal_i, bjp_op_beq_i, bjp_op_bne_i,
                              bjp_op_blt_i, bjp_op_bltu_i, bjp_op_bge_i,
                              bjp_op_bgeu_i, bjp_op_jalr_i};
        payload_d.mul_ctrl = {mul_op_mul_i, mul_op_mulh_i,
                              mul_op_mulhsu_i, mul_op_mulhu_i};
        payload_d.div_ctrl = {div_op_div_i, div_op_divu_i,
                              div_op_rem_i, div_op_remu_i,
                              div_op_word_pipe_i};
        payload_d.csr_ctrl = {csr_csrrw_i, csr_csrrs_i, csr_csrrc_i};
        payload_d.mem_ctrl = {mem_op_lb_i, mem_op_lh_i, mem_op_lw_i,
                              mem_op_lbu_i, mem_op_lhu_i, mem_op_lwu_i,
                              mem_op_ld_i, mem_op_load_i, mem_op_store_i,
                              mem_op_sb_i, mem_op_sh_i, mem_op_sw_i,
                              mem_op_sd_i};
        payload_d.bypass_ctrl = {alu_result_bank_i, bypass_bank_op2_i,
                                 bypass_bank_op1_i, bypass_src_op2_i,
                                 bypass_src_op1_i};
    end

    always_ff @(posedge clk) begin
        if (reg_update_en) begin
            payload_q <= payload_d;
        end else if (lsu_hot_cache_meta_update_i) begin
            // Directory/data may change while the pipe is held.  Kill the
            // token in place so an epoch wrap can never revive a stale hit.
            payload_q.lsu_hot_cache_hit <= 1'b0;
            payload_q.lsu_hot_cache_way <= 1'b0;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            inst_valid_q  <= 1'b0;
            illegal_inst_q <= 1'b0;
            req_alu_q     <= 1'b0;
            req_bjp_q     <= 1'b0;
            req_mul_q     <= 1'b0;
            req_div_q     <= 1'b0;
            req_csr_q     <= 1'b0;
            req_mem_q     <= 1'b0;
            sys_ctrl_q    <= 6'b0;
        end else if (reg_update_en) begin
            inst_valid_q  <= (flush_en ? 1'b0 : inst_valid_i);
            illegal_inst_q <= (flush_en ? 1'b0 : illegal_inst_i);
            req_alu_q     <= (ctrl_clear ? 1'b0 : req_alu_i);
            req_bjp_q     <= (ctrl_clear ? 1'b0 : req_bjp_i);
            req_mul_q     <= (ctrl_clear ? 1'b0 : req_mul_i);
            req_div_q     <= (ctrl_clear ? 1'b0 : req_div_i);
            req_csr_q     <= (ctrl_clear ? 1'b0 : req_csr_i);
            req_mem_q     <= (ctrl_clear ? 1'b0 : req_mem_i);
            sys_ctrl_q    <= (ctrl_clear ? 6'b0 :
                                 {sys_op_nop_i, sys_op_mret_i, sys_op_ecall_i,
                                  sys_op_ebreak_i, sys_op_fence_i, sys_op_dret_i});
        end
    end

    assign inst_addr_o = payload_q.inst_addr;
    assign commit_id_o = payload_q.commit_id;
    assign reg_we_o = payload_q.reg_we;
    assign reg_waddr_o = payload_q.reg_waddr;
    assign csr_we_o = req_csr_q;
    assign rs1_rdata_o = payload_q.rs1_rdata;
    assign alu_op1_o = payload_q.alu_op1;
    assign alu_op2_o = payload_q.alu_op2;
    assign bjp_adder_result_o = payload_q.bjp_adder_result;
    assign mul_op1_o = payload_q.rs1_rdata;
    assign mul_op2_o = payload_q.rs2_rdata;
    assign div_op1_o = payload_q.rs1_rdata;
    assign div_op2_o = payload_q.rs2_rdata;
    assign csr_addr_o = payload_q.csr_addr;
    assign csr_op1_o = payload_q.inst[14] ?
                       {{(`REG_DATA_WIDTH-5){1'b0}}, payload_q.inst[19:15]} :
                       payload_q.rs1_rdata;
    assign mem_addr_o = payload_q.mem_addr;
    assign mem_wdata_o = payload_q.rs2_rdata;
    assign mem_wmask_o = payload_q.mem_wmask;
    assign mem_misaligned_load_o = payload_q.mem_misaligned_load;
    assign mem_misaligned_store_o = payload_q.mem_misaligned_store;
    assign lsu_hot_cache_hit_o = payload_q.lsu_hot_cache_hit;
    assign lsu_hot_cache_way_o = payload_q.lsu_hot_cache_way;
    assign lsu_hot_cache_epoch_o = payload_q.lsu_hot_cache_epoch;
    assign is_pred_branch_o = payload_q.is_pred_branch;
    assign is_pred_jalr_o = payload_q.is_pred_jalr;
    assign pred_target_o = payload_q.pred_target;
    generate
        if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_meta_out
            logic pred_taken_q;
            logic [BPU_GHR_BITS-1:0] pred_ghr_q;

            always_ff @(posedge clk) begin
                if (reg_update_en) begin
                    pred_taken_q <= ctrl_clear ? 1'b0 : pred_taken_i;
                    pred_ghr_q <= ctrl_clear ? {BPU_GHR_BITS{1'b0}} : pred_ghr_i;
                end
            end

            assign pred_taken_o = pred_taken_q;
            assign pred_ghr_o = pred_ghr_q;
        end else begin : gen_no_enhanced_meta_out
            assign pred_taken_o = 1'b0;
            assign pred_ghr_o = {BPU_GHR_BITS{1'b0}};
        end
    endgenerate
    assign inst_o = payload_q.inst;
    assign alu_op_info_o = payload_q.alu_op_info;

    assign inst_valid_o = inst_valid_q;
    assign illegal_inst_o = illegal_inst_q;
    assign req_alu_o = req_alu_q;
    assign req_bjp_o = req_bjp_q;
    assign req_mul_o = req_mul_q;
    assign req_div_o = req_div_q;
    assign req_csr_o = req_csr_q;
    assign req_mem_o = req_mem_q;

    assign {bjp_op_jal_o, bjp_op_beq_o, bjp_op_bne_o,
            bjp_op_blt_o, bjp_op_bltu_o, bjp_op_bge_o, bjp_op_bgeu_o,
            bjp_op_jalr_o} = payload_q.bjp_ctrl;
    assign {mul_op_mul_o, mul_op_mulh_o, mul_op_mulhsu_o,
            mul_op_mulhu_o} = payload_q.mul_ctrl;
    assign {div_op_div_o, div_op_divu_o, div_op_rem_o,
            div_op_remu_o, div_op_word_o} = payload_q.div_ctrl;
    assign {csr_csrrw_o, csr_csrrs_o, csr_csrrc_o} = payload_q.csr_ctrl;
    assign {mem_op_lb_o, mem_op_lh_o, mem_op_lw_o, mem_op_lbu_o,
            mem_op_lhu_o, mem_op_lwu_o, mem_op_ld_o, mem_op_load_o,
            mem_op_store_o, mem_op_sb_o, mem_op_sh_o, mem_op_sw_o,
            mem_op_sd_o} = payload_q.mem_ctrl;
    assign {sys_op_nop_o, sys_op_mret_o, sys_op_ecall_o, sys_op_ebreak_o,
            sys_op_fence_o, sys_op_dret_o} = sys_ctrl_q;

    assign bypass_src_op1_o = payload_q.bypass_ctrl[`BYPASS_SRC_WIDTH-1:0];
    assign bypass_src_op2_o = payload_q.bypass_ctrl[(`BYPASS_SRC_WIDTH*2)-1:`BYPASS_SRC_WIDTH];
    assign bypass_bank_op1_o = payload_q.bypass_ctrl[`BYPASS_SRC_WIDTH*2];
    assign bypass_bank_op2_o = payload_q.bypass_ctrl[`BYPASS_SRC_WIDTH*2+1];
    assign alu_result_bank_o = payload_q.bypass_ctrl[BYPASS_CTRL_WIDTH-1];

endmodule
