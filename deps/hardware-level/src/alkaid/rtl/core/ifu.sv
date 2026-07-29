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
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FITCM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

// 指令获取模块(顶层)
module ifu #(
    parameter int PIPELINE_STAGES        = 5,
    parameter bit ENABLE_RV64           = 1'b0,
    parameter bit ENABLE_C              = 1'b0,
    parameter int BPU_BHT_ENTRIES       = 32,
    parameter bit ENABLE_BPU_LOOP_PRED  = 1'b1,
    parameter int BPU_LOOP_ENTRIES      = 8,
    parameter int BPU_LOOP_TAG_WIDTH    = 10,
    parameter int BPU_LOOP_COUNT_WIDTH  = 5,
    parameter bit ENABLE_BPU_CORR_PRED  = 1'b1,
    parameter int BPU_CORR_HISTORY_ENTRIES = 32,
    parameter int BPU_CORR_HISTORY_BITS = 2,
    parameter int BPU_CORR_PHT_ENTRIES  = 128,
    parameter int BPU_JALR_ENTRIES      = 8,
    parameter int BPU_RAS_DEPTH         = 2,
    parameter bit ENABLE_BPU_LEGACY     = 1'b1,
    parameter bit ENABLE_BPU_ENHANCED   = 1'b0,
    parameter bit ENABLE_BPU_TAGE       = 1'b0,
    parameter int BPU_BTB_SETS          = 128,
    parameter int BPU_GSHARE_ENTRIES    = 128,
    parameter int BPU_GHR_BITS          = 2,
    parameter int BPU_ENH_RAS_DEPTH     = 2,
    parameter int BPU_TAGE_TABLES       = 4,
    parameter int BPU_TAGE_ENTRIES      = 128,
    parameter int BPU_TAGE_TAG_WIDTH    = 7,
    parameter int BPU_TAGE_HIST0        = 4,
    parameter int BPU_TAGE_HIST1        = 8,
    parameter int BPU_TAGE_HIST2        = 12,
    parameter int BPU_TAGE_HIST3        = 16
) (

    input wire clk,
    input wire rst_n,

    // 来自控制模块
    input wire                        jump_flag_i,  // 跳转标志
    input wire [`INST_ADDR_WIDTH-1:0] jump_addr_i,  // 跳转地址
    input wire                        resolved_jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] resolved_jump_addr_i,
    input wire                        cond_taken_redirect_i,
    input wire                        cond_rollback_redirect_i,
    input wire [`INST_ADDR_WIDTH-1:0] cond_taken_addr_i,
    input wire [`INST_ADDR_WIDTH-1:0] cond_rollback_addr_i,
    input wire                        interrupt_jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] interrupt_jump_addr_i,
    // Kept for interface compatibility only.  Enhanced recovery is derived
    // from the repaired, registered IFU PC and this late EXU bus has no BPU
    // state or RAM-address fanout.
    input wire [`INST_ADDR_WIDTH-1:0] jump_sequential_addr_i,
    // Enhanced-BPU alternate address sourced only from dispatch payload flops.
    input wire                        lookahead_alt_valid_i,
    // Late one-bit recovery token.  Unlike lookahead_alt_valid_i, this signal
    // selects an already-captured alternate payload and never enables a BPU
    // RAM read or any wide prediction register.
    input wire                        lookahead_alt_select_i,
    input wire [`INST_ADDR_WIDTH-1:0] lookahead_alt_pc_i,
    input wire [BPU_GHR_BITS-1:0]     lookahead_alt_ghr_i,
    input wire                        fast_redirect_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] fast_redirect_addr_i,
    input wire [`INST_ADDR_WIDTH-1:0] fast_redirect_next_addr_i,
    input wire [   `CU_BUS_WIDTH-1:0] stall_flag_i, // 流水线暂停标志
    input wire                        bp_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire                        bp_update_taken_i,
    input wire                        bp_update_static_taken_i,
    input wire                        bp_update_backward_i,
    input wire                        bp_enh_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_target_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_next_i,
    input wire [`BP_KIND_WIDTH-1:0]   bp_enh_update_kind_i,
    input wire                        bp_enh_update_taken_i,
    input wire [BPU_GHR_BITS-1:0]     bp_enh_update_ghr_i,
    input wire                        jalr_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_i,

    // 输出到ID阶段的信息
    output wire [`INST_DATA_WIDTH-1:0] inst_o,             // 指令内容
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,        // 指令地址
    output wire                        inst_len_2_o,
    output wire                        read_resp_error_o,  // AXI读响应错误信号
    output wire                        pred_taken_o,
    output wire [BPU_GHR_BITS-1:0]     pred_ghr_o,
    output wire                        is_pred_branch_o,   // 添加预测分支指令标志输出
    output wire                        is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire                        inst_valid_o,       // 添加指令有效信号输出

    // AXI-Lite接口
    // AXI读地址通道
    output wire [`INST_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                 2:0] M_AXI_ARPROT,
    output wire                        M_AXI_ARVALID,
    input  wire                        M_AXI_ARREADY,
    // AXI读数据通道
    input  wire [`BUS_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                 1:0] M_AXI_RRESP,
    input  wire                        M_AXI_RVALID,
    output wire                        M_AXI_RREADY
);
    // 内部信号定义
    wire [`INST_ADDR_WIDTH-1:0] pc;  // 内部PC信号
    wire [`INST_ADDR_WIDTH-1:0] pc_next;
    wire [`INST_DATA_WIDTH-1:0] inst_data;  // 从AXI读取的指令数据
    wire [`INST_ADDR_WIDTH-1:0] inst_addr;  // 从AXI读取的指令地址
    wire [`INST_ADDR_WIDTH-1:0] inst_direct_target;
    wire inst_jalr_hit_meta;
    wire jalr_request_hit;
    wire inst_valid;  // 指令有效信号
    wire [`INST_DATA_WIDTH-1:0] pred_inst_data;
    wire [`INST_ADDR_WIDTH-1:0] pred_inst_addr;
    wire                        pred_inst_len_2;
    wire                        pred_inst_valid;
    wire                        c_stream_fetch_stall;

    // 分支预测相关信号
    wire branch_taken;  // 分支预测结果：是否跳转
    wire [`INST_ADDR_WIDTH-1:0] branch_addr;  // 预测的分支目标地址
    wire legacy_direct_predict;
    wire legacy_jalr_predict;
    localparam bit USE_FIXED_LEGACY_PREDICTION_TOKENS =
        ENABLE_BPU_LEGACY && !ENABLE_BPU_ENHANCED && !ENABLE_C;
    // The fixed-width legacy predictor already knows the final direct/JALR
    // class at its response boundary.  Preserve those one-bit tokens across
    // the hierarchy instead of rebuilding them from branch_taken and IMEM
    // opcode bits beside the IFetch selector.
    wire ifetch_direct_predict =
        USE_FIXED_LEGACY_PREDICTION_TOKENS ?
            legacy_direct_predict : 1'b0;
    wire ifetch_generic_predict =
        USE_FIXED_LEGACY_PREDICTION_TOKENS ?
            legacy_jalr_predict : branch_taken;
    wire is_pred_branch;  // 当前指令是否为预测分支指令
    wire is_pred_branch_r;  // 预测分支信号寄存后
    wire is_pred_jalr;
    wire is_pred_jalr_r;
    wire pred_taken;
    wire pred_taken_r;
    wire [BPU_GHR_BITS-1:0] pred_ghr;
    wire [BPU_GHR_BITS-1:0] pred_ghr_r;
    wire [`INST_ADDR_WIDTH-1:0] pred_target;
    wire [`INST_ADDR_WIDTH-1:0] pred_target_r;
    wire fetch_pred_taken;
    wire fetch_is_pred_branch;
    wire fetch_is_pred_jalr;
    wire [`INST_ADDR_WIDTH-1:0] fetch_pred_target;
    wire [BPU_GHR_BITS-1:0] fetch_pred_ghr;
    wire pipe_pred_taken;
    wire pipe_is_pred_branch;
    wire pipe_is_pred_jalr;
    wire [`INST_ADDR_WIDTH-1:0] pipe_pred_target;
    wire [BPU_GHR_BITS-1:0] pipe_pred_ghr;
    wire axi_jump_flag;
    wire [`INST_ADDR_WIDTH-1:0] enhanced_predict_pc;
    wire enhanced_pc_valid;
    wire fetch_meta_addr_push;
    wire fetch_meta_addr_push_ptr;
    wire fetch_meta_addr_rd_ptr;
    wire fetch_meta_inst_push;
    wire fetch_meta_inst_wr_ptr;
    wire fetch_meta_inst_rd_ptr;
    wire fetch_meta_inst_fifo_empty;

    // 合并跳转信号和地址
    wire jump_flag = jump_flag_i | branch_taken;  // 跳转标志
    wire [`INST_ADDR_WIDTH-1:0] jump_addr = jump_flag_i ? jump_addr_i : branch_addr;  // 跳转地址

    wire pc_misaligned;  // PC非对齐信号

    wire axi_pc_stall;
    wire stall_if = stall_flag_i[`CU_STALL_IF];  // IF阶段暂停信号
    wire flush_flag = stall_flag_i[`CU_FLUSH];  // 冲刷信号
    wire stall_fetch = stall_if | pc_misaligned | c_stream_fetch_stall;
    wire stall_predict = stall_if | pc_misaligned;
    wire stall_pc = stall_fetch || axi_pc_stall;  // PC暂停信号
    wire fast_redirect_fire;
    wire [`INST_ADDR_WIDTH-1:0] normal_predict_pc;
    wire normal_lookup_advance;
    wire normal_recovery_fire;
    wire normal_recovery_valid;
    wire lookahead_alt_select;
    wire lookahead_branch_taken;
    wire [`INST_ADDR_WIDTH-1:0] lookahead_branch_target;
    wire [`INST_ADDR_WIDTH-1:0] lookahead_branch_sequential;
    wire [`INST_ADDR_WIDTH-1:0] registered_pc_sequential;
    // C 扩展下指令起点需要经过 c_stream 确认；增强 BPU 在该模式下使用
    // 拆分后的指令 PC，避免对 32 位指令的后半字发起目标预测。
    assign enhanced_predict_pc = ENABLE_C ? pred_inst_addr : pc;
    assign enhanced_pc_valid = ENABLE_C ?
        (pred_inst_valid && !jump_flag_i && !fast_redirect_fire &&
         !flush_flag) :
        (!stall_pc && !jump_flag_i && !fast_redirect_fire);
    // This is the next PC implied by registered predictor state alone.
    // Architectural redirects and backpressure still drive ifu_ifetch, but
    // neither selects an enhanced-BPU RAM address.
    // Always read the speculative successor.  Backpressure is applied only
    // as a shallow enable on the already-registered prediction payload below;
    // it must never select a predictor RAM address and then traverse the BTB,
    // BHT or TAGE network into that payload's D input.
    assign normal_predict_pc = lookahead_branch_taken ?
        lookahead_branch_target : lookahead_branch_sequential;
    assign normal_lookup_advance = !stall_pc && M_AXI_ARREADY;
    // A resolving direct conditional owns the alternate lane carried beside
    // the same dispatch payload.  A redirect from that instruction is, by
    // construction, to the opposite successor, so no second 32-bit target
    // comparison is needed in the late branch-recovery cone.
    assign lookahead_alt_select = !fast_redirect_fire && jump_flag_i &&
        lookahead_alt_valid_i && lookahead_alt_select_i;
    assign normal_recovery_fire = fast_redirect_fire ||
        (jump_flag_i && !lookahead_alt_select);
    generate
        if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_bpu
            enhanced_bpu #(
                .ENABLE_C           (ENABLE_C),
                .BPU_BTB_SETS       (BPU_BTB_SETS),
                .BPU_GSHARE_ENTRIES (BPU_GSHARE_ENTRIES),
                .BPU_GHR_BITS       (BPU_GHR_BITS),
                .ENABLE_BPU_LOOP_PRED(ENABLE_BPU_LOOP_PRED),
                .BPU_LOOP_ENTRIES    (BPU_LOOP_ENTRIES),
                .BPU_LOOP_TAG_WIDTH  (BPU_LOOP_TAG_WIDTH),
                .BPU_LOOP_COUNT_WIDTH(BPU_LOOP_COUNT_WIDTH),
                .BPU_ENH_RAS_DEPTH  (BPU_ENH_RAS_DEPTH),
                .ENABLE_BPU_TAGE    (ENABLE_BPU_TAGE),
                .BPU_TAGE_TABLES    (BPU_TAGE_TABLES),
                .BPU_TAGE_ENTRIES   (BPU_TAGE_ENTRIES),
                .BPU_TAGE_TAG_WIDTH (BPU_TAGE_TAG_WIDTH),
                .BPU_TAGE_HIST0     (BPU_TAGE_HIST0),
                .BPU_TAGE_HIST1     (BPU_TAGE_HIST1),
                .BPU_TAGE_HIST2     (BPU_TAGE_HIST2),
                .BPU_TAGE_HIST3     (BPU_TAGE_HIST3)
            ) u_enhanced_bpu (
                .clk              (clk),
                .rst_n            (rst_n),
                .pc_i             (enhanced_predict_pc),
                .pc_next_i        (normal_predict_pc),
                .pc_valid_i       (enhanced_pc_valid),
                .lookup_advance_i (normal_lookup_advance),
                .lookup_recovery_valid_i(normal_recovery_valid),
                .lookup_recovery_sequential_i(registered_pc_sequential),
                .lookahead_alt_valid_i(lookahead_alt_valid_i),
                .lookahead_alt_pc_i(lookahead_alt_pc_i),
                .lookahead_alt_ghr_i(lookahead_alt_ghr_i),
                .lookahead_alt_select_i(lookahead_alt_select),
                .branch_taken_o   (branch_taken),
                .branch_addr_o    (branch_addr),
                .lookahead_taken_o(lookahead_branch_taken),
                .lookahead_target_o(lookahead_branch_target),
                .lookahead_sequential_o(lookahead_branch_sequential),
                .pred_taken_o     (pred_taken),
                .is_pred_branch_o (is_pred_branch),
                .is_pred_jalr_o   (is_pred_jalr),
                .pred_target_o    (pred_target),
                .pred_ghr_o       (pred_ghr),
                .fetch_meta_addr_push_i(fetch_meta_addr_push),
                .fetch_meta_addr_push_ptr_i(fetch_meta_addr_push_ptr),
                .fetch_meta_addr_rd_ptr_i(fetch_meta_addr_rd_ptr),
                .fetch_meta_inst_push_i(fetch_meta_inst_push),
                .fetch_meta_inst_wr_ptr_i(fetch_meta_inst_wr_ptr),
                .fetch_meta_inst_rd_ptr_i(fetch_meta_inst_rd_ptr),
                .fetch_meta_inst_empty_i(fetch_meta_inst_fifo_empty),
                .fetch_pred_taken_o(fetch_pred_taken),
                .fetch_is_pred_branch_o(fetch_is_pred_branch),
                .fetch_is_pred_jalr_o(fetch_is_pred_jalr),
                .fetch_pred_target_o(fetch_pred_target),
                .fetch_pred_ghr_o(fetch_pred_ghr),
                .update_valid_i   (bp_enh_update_valid_i),
                .update_pc_i      (bp_enh_update_pc_i),
                .update_target_i  (bp_enh_update_target_i),
                .update_next_i    (bp_enh_update_next_i),
                .update_kind_i    (bp_enh_update_kind_i),
                .real_taken_i     (bp_enh_update_taken_i),
                .update_backward_i(bp_update_backward_i),
                .update_ghr_i     (bp_enh_update_ghr_i)
            );
            assign jalr_request_hit = 1'b0;
            assign legacy_direct_predict = 1'b0;
            assign legacy_jalr_predict = 1'b0;
        end else if (ENABLE_BPU_LEGACY) begin : gen_legacy_bpu
            sbpu #(
                .ENABLE_RV64              (ENABLE_RV64),
                .ENABLE_C                 (ENABLE_C),
                .BPU_BHT_ENTRIES          (BPU_BHT_ENTRIES),
                .ENABLE_BPU_LOOP_PRED     (ENABLE_BPU_LOOP_PRED),
                .BPU_LOOP_ENTRIES         (BPU_LOOP_ENTRIES),
                .BPU_LOOP_TAG_WIDTH       (BPU_LOOP_TAG_WIDTH),
                .BPU_LOOP_COUNT_WIDTH     (BPU_LOOP_COUNT_WIDTH),
                .ENABLE_BPU_CORR_PRED     (ENABLE_BPU_CORR_PRED),
                .BPU_CORR_HISTORY_ENTRIES (BPU_CORR_HISTORY_ENTRIES),
                .BPU_CORR_HISTORY_BITS    (BPU_CORR_HISTORY_BITS),
                .BPU_CORR_PHT_ENTRIES     (BPU_CORR_PHT_ENTRIES),
                .BPU_JALR_ENTRIES         (BPU_JALR_ENTRIES),
                .BPU_RAS_DEPTH            (BPU_RAS_DEPTH)
            ) u_sbpu (
                .clk             (clk),
                .rst_n           (rst_n),
                .inst_i          (pred_inst_data),
                .inst_valid_i    (pred_inst_valid),
                .inst_len_2_i    (pred_inst_len_2),
                .pc_i            (pred_inst_addr),
                .request_pc_i    (M_AXI_ARADDR),
                .direct_target_i (inst_direct_target),
                .jalr_hit_meta_i (inst_jalr_hit_meta),
                .fetch_meta_addr_push_i(fetch_meta_addr_push),
                .fetch_meta_addr_push_ptr_i(fetch_meta_addr_push_ptr),
                .fetch_meta_addr_rd_ptr_i(fetch_meta_addr_rd_ptr),
                .fetch_meta_inst_push_i(fetch_meta_inst_push),
                .fetch_meta_inst_wr_ptr_i(fetch_meta_inst_wr_ptr),
                .fetch_meta_inst_rd_ptr_i(fetch_meta_inst_rd_ptr),
                .fetch_meta_inst_empty_i(fetch_meta_inst_fifo_empty),
                .any_stall_i     (stall_predict),
                .bp_update_valid_i(bp_update_valid_i),
                .bp_update_pc_i   (bp_update_pc_i),
                .bp_update_taken_i(bp_update_taken_i),
                .bp_update_static_taken_i(bp_update_static_taken_i),
                .bp_update_backward_i(bp_update_backward_i),
                .jalr_update_valid_i(jalr_update_valid_i),
                .jalr_update_pc_i   (jalr_update_pc_i),
                .jalr_update_target_i(jalr_update_target_i),
                .branch_taken_o  (branch_taken),
                .branch_addr_o   (branch_addr),
                .direct_predict_o(legacy_direct_predict),
                .jalr_predict_o  (legacy_jalr_predict),
                .is_pred_branch_o(is_pred_branch),
                .is_pred_jalr_o  (is_pred_jalr),
                .pred_target_o   (pred_target),
                .jalr_request_hit_o(jalr_request_hit)
            );
            assign pred_taken = branch_taken;
            assign pred_ghr = {BPU_GHR_BITS{1'b0}};
            assign lookahead_branch_taken = branch_taken;
            assign lookahead_branch_target = branch_addr;
            assign lookahead_branch_sequential =
                pc + `INST_ADDR_WIDTH'd4;
            assign fetch_pred_taken = 1'b0;
            assign fetch_is_pred_branch = 1'b0;
            assign fetch_is_pred_jalr = 1'b0;
            assign fetch_pred_target = {`INST_ADDR_WIDTH{1'b0}};
            assign fetch_pred_ghr = {BPU_GHR_BITS{1'b0}};
        end else begin : gen_no_bpu
            // AREA/default mode is fully architectural: every branch and jump
            // is resolved by EXU.  Keep all prediction metadata constant so
            // the predictor RAMs and their cross-core recovery cones disappear.
            assign branch_taken = 1'b0;
            assign branch_addr = {`INST_ADDR_WIDTH{1'b0}};
            assign is_pred_branch = 1'b0;
            assign is_pred_jalr = 1'b0;
            assign pred_taken = 1'b0;
            assign pred_ghr = {BPU_GHR_BITS{1'b0}};
            assign pred_target = {`INST_ADDR_WIDTH{1'b0}};
            assign lookahead_branch_taken = 1'b0;
            assign lookahead_branch_target = {`INST_ADDR_WIDTH{1'b0}};
            assign lookahead_branch_sequential = {`INST_ADDR_WIDTH{1'b0}};
            assign fetch_pred_taken = 1'b0;
            assign fetch_is_pred_branch = 1'b0;
            assign fetch_is_pred_jalr = 1'b0;
            assign fetch_pred_target = {`INST_ADDR_WIDTH{1'b0}};
            assign fetch_pred_ghr = {BPU_GHR_BITS{1'b0}};
            assign jalr_request_hit = 1'b0;
            assign legacy_direct_predict = 1'b0;
            assign legacy_jalr_predict = 1'b0;
        end
    endgenerate

    generate
        if (ENABLE_BPU_ENHANCED && ENABLE_C) begin : gen_enhanced_c_fetch_meta_select
            assign pipe_pred_taken = pred_taken;
            assign pipe_is_pred_branch = is_pred_branch;
            assign pipe_is_pred_jalr = is_pred_jalr;
            assign pipe_pred_target = pred_target;
            assign pipe_pred_ghr = pred_ghr;

            // 预测点后移到 c_stream 后，顺序预取可能已经进入 AXI FIFO；
            // 预测跳转需要和普通冲刷一样清空这些请求。
            assign axi_jump_flag = jump_flag;
        end else if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_fetch_meta_select
            assign pipe_pred_taken = fetch_pred_taken;
            assign pipe_is_pred_branch = fetch_is_pred_branch;
            assign pipe_is_pred_jalr = fetch_is_pred_jalr;
            assign pipe_pred_target = fetch_pred_target;
            assign pipe_pred_ghr = fetch_pred_ghr;

            assign axi_jump_flag = jump_flag_i;
        end else begin : gen_legacy_fetch_meta_select
            assign pipe_pred_taken = pred_taken;
            assign pipe_is_pred_branch = is_pred_branch;
            assign pipe_is_pred_jalr = is_pred_jalr;
            assign pipe_pred_target = pred_target;
            assign pipe_pred_ghr = pred_ghr;

            assign axi_jump_flag = jump_flag;
        end
    endgenerate

    // 实例化IFetch模块，现不再包含ifu_pipe功能
    ifu_ifetch #(
        .ENABLE_C(ENABLE_C),
        .ENABLE_DIRECT_PC_BANK(
            (PIPELINE_STAGES == 5) && ENABLE_BPU_LEGACY &&
            !ENABLE_BPU_ENHANCED && !ENABLE_C
        )
    ) u_ifu_ifetch (
        .clk            (clk),
        .rst_n          (rst_n),
        .resolved_jump_flag_i(resolved_jump_flag_i),
        .resolved_jump_addr_i(resolved_jump_addr_i),
        .cond_taken_redirect_i(cond_taken_redirect_i),
        .cond_rollback_redirect_i(cond_rollback_redirect_i),
        .cond_taken_addr_i(cond_taken_addr_i),
        .cond_rollback_addr_i(cond_rollback_addr_i),
        .interrupt_jump_flag_i(interrupt_jump_flag_i),
        .interrupt_jump_addr_i(interrupt_jump_addr_i),
        .direct_predict_flag_i(ifetch_direct_predict),
        .direct_predict_addr_i(inst_direct_target),
        .predict_jump_flag_i(ifetch_generic_predict),
        .predict_jump_addr_i(branch_addr),
        .fast_redirect_fire_i(fast_redirect_fire),
        .fast_redirect_next_addr_i(fast_redirect_next_addr_i),
        .normal_recovery_fire_i(normal_recovery_fire),
        .stall_pc_i     (stall_pc),
        .axi_arready_i  (M_AXI_ARREADY),  // 连接AXI读地址通道准备好信号
        .pc_o           (pc),             // PC输出
        .pc_next_o      (pc_next),
        .pc_sequential_o(registered_pc_sequential),
        .normal_recovery_valid_o(normal_recovery_valid),
        .pc_misaligned_o(pc_misaligned)   // 连接PC非对齐信号
    );

    // 实例化ifu_pipe模块
    ifu_pipe #(
        .PIPELINE_STAGES(PIPELINE_STAGES),
        .ENABLE_RV64(ENABLE_RV64),
        .ENABLE_C   (ENABLE_C),
        .ENABLE_BPU_ENHANCED(ENABLE_BPU_ENHANCED),
        .BPU_GHR_BITS(BPU_GHR_BITS)
    ) u_ifu_pipe (
        .clk             (clk),
        .rst_n           (rst_n),
        .inst_i          (pred_inst_data),    // 使用解压后的指令流
        .inst_addr_i     (pred_inst_addr),
        .inst_len_2_i    (pred_inst_len_2),
        .pred_taken_i    (pipe_pred_taken),
        .is_pred_branch_i(pipe_is_pred_branch),    // 连接预测分支信号
        .is_pred_jalr_i  (pipe_is_pred_jalr),
        .pred_target_i   (pipe_pred_target),
        .pred_ghr_i      (pipe_pred_ghr),
        .flush_flag_i    (flush_flag),
        .inst_valid_i    (pred_inst_valid),    // stream输出的有效信号
        .stall_i         (stall_if),          // 连接IF阶段暂停信号
        .inst_o          (inst_o),            // 指令输出
        .inst_addr_o     (inst_addr_o),       // 指令地址输出
        .inst_len_2_o    (inst_len_2_o),
        .pred_taken_o    (pred_taken_r),
        .is_pred_branch_o(is_pred_branch_r),  // 连接预测分支信号输出
        .is_pred_jalr_o  (is_pred_jalr_r),
        .pred_target_o   (pred_target_r),
        .pred_ghr_o      (pred_ghr_r),
        .inst_valid_o    (inst_valid_o)       // 连接指令有效信号输出
    );

    generate
        if (ENABLE_C) begin : gen_c_stream
            ifu_c_stream u_ifu_c_stream (
                .clk            (clk),
                .rst_n          (rst_n),
                .flush_i        (jump_flag | flush_flag),
                .stall_i        (stall_if),
                .fetch_inst_i   (inst_data),
                .fetch_addr_i   (inst_addr),
                .fetch_valid_i  (inst_valid),
                .fetch_stall_o  (c_stream_fetch_stall),
                .inst_o         (pred_inst_data),
                .inst_addr_o    (pred_inst_addr),
                .inst_len_2_o   (pred_inst_len_2),
                .inst_valid_o   (pred_inst_valid)
            );
        end else begin : gen_no_c_stream
            assign pred_inst_data = inst_data;
            assign pred_inst_addr = inst_addr;
            assign pred_inst_len_2 = 1'b0;
            assign pred_inst_valid = inst_valid;
            assign c_stream_fetch_stall = 1'b0;
        end
    endgenerate

    // 将内部信号连接到输出端口
    assign is_pred_branch_o = is_pred_branch_r;
    assign is_pred_jalr_o = is_pred_jalr_r;
    assign pred_target_o = pred_target_r;
    assign pred_taken_o = pred_taken_r;
    assign pred_ghr_o = pred_ghr_r;

    // 实例化AXI主机模块
    ifu_axi_master #(
        .ID_WIDTH(`BUS_ID_WIDTH),
        .C_M_AXI_DATA_WIDTH(`BUS_DATA_WIDTH),
        .C_M_AXI_ADDR_WIDTH(`BUS_ADDR_WIDTH)
    ) u_ifu_axi_master (
        .clk              (clk),
        .rst_n            (rst_n),
        .stall_axi_i      (stall_fetch),
        .jump_flag_i      (axi_jump_flag),
        .fast_redirect_valid_i(fast_redirect_valid_i),
        .fast_redirect_addr_i (fast_redirect_addr_i),
        .pc_i             (pc),
        .read_resp_error_o(read_resp_error_o),
        .inst_data_o      (inst_data),          // 连接指令数据输出
        .inst_addr_o      (inst_addr),          // 连接指令地址输出
        .direct_target_o  (inst_direct_target),
        .jalr_request_hit_i(jalr_request_hit),
        .jalr_hit_meta_o  (inst_jalr_hit_meta),
        .inst_valid_o     (inst_valid),         // 连接指令有效信号输出
        .pc_stall_o       (axi_pc_stall),       // 连接PC暂停信号输出
        .fast_redirect_fire_o(fast_redirect_fire),
        .meta_addr_push_o(fetch_meta_addr_push),
        .meta_addr_push_ptr_o(fetch_meta_addr_push_ptr),
        .meta_addr_rd_ptr_o(fetch_meta_addr_rd_ptr),
        .meta_inst_push_o(fetch_meta_inst_push),
        .meta_inst_wr_ptr_o(fetch_meta_inst_wr_ptr),
        .meta_inst_rd_ptr_o(fetch_meta_inst_rd_ptr),
        .meta_inst_fifo_empty_o(fetch_meta_inst_fifo_empty),

        // AXI-Lite读地址通道
        .M_AXI_ARADDR (M_AXI_ARADDR),
        .M_AXI_ARPROT (M_AXI_ARPROT),
        .M_AXI_ARVALID(M_AXI_ARVALID),
        .M_AXI_ARREADY(M_AXI_ARREADY),

        // AXI-Lite读数据通道
        .M_AXI_RDATA (M_AXI_RDATA),
        .M_AXI_RRESP (M_AXI_RRESP),
        .M_AXI_RVALID(M_AXI_RVALID),
        .M_AXI_RREADY(M_AXI_RREADY)
    );

endmodule
