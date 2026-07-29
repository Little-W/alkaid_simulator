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

//静态分支预测模块
module sbpu #(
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
    parameter int BPU_RAS_DEPTH         = 2
) (
    input wire clk,
    input wire rst_n,

    input wire [`INST_DATA_WIDTH-1:0] inst_i,        // 指令内容
    input wire                        inst_valid_i,  // 指令有效信号
    input wire                        inst_len_2_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,          // PC指针
    // For non-compressed fetches, conditional direction state is sampled at
    // the AXI address handshake and carried beside the existing two-entry
    // address/instruction FIFO slots.  pc_i remains the response-side PC for
    // instruction decode, direct targets and indirect prediction.
    input wire [`INST_ADDR_WIDTH-1:0] request_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] direct_target_i,
    // For fixed-width fetches, the request-time JALR tag hit is carried in
    // the otherwise constant-zero bit 0 of the matching fetch address slot.
    input wire                        jalr_hit_meta_i,
    input wire                        fetch_meta_addr_push_i,
    input wire                        fetch_meta_addr_push_ptr_i,
    input wire                        fetch_meta_addr_rd_ptr_i,
    input wire                        fetch_meta_inst_push_i,
    input wire                        fetch_meta_inst_wr_ptr_i,
    input wire                        fetch_meta_inst_rd_ptr_i,
    input wire                        fetch_meta_inst_empty_i,
    input wire                        any_stall_i,   // 流水线暂停信号
    input wire                        bp_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire                        bp_update_taken_i,
    input wire                        bp_update_static_taken_i,
    input wire                        bp_update_backward_i,
    input wire                        jalr_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_i,

    output wire branch_taken_o,  // 预测是否为分支
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,  // 预测的分支地址
    // Fixed-width legacy prediction classes exported directly to IFetch.
    // These tokens are zero for compressed mode.
    output wire direct_predict_o,
    output wire jalr_predict_o,
    // 添加新的输出信号传递给EXU
    output wire is_pred_branch_o, // 当前指令是经过预测的有条件分支指令
    output wire is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire                        jalr_request_hit_o
    // 删除与预测验证相关的接口，因为已移至EXU
);
    localparam int BHT_REQUESTED_ENTRIES =
        (BPU_BHT_ENTRIES < 2) ? 2 : BPU_BHT_ENTRIES;
    localparam int BHT_INDEX_WIDTH = $clog2(BHT_REQUESTED_ENTRIES);
    localparam int BHT_ENTRIES = (1 << BHT_INDEX_WIDTH);
    localparam bit ENABLE_LOOP_PRED = ENABLE_BPU_LOOP_PRED;
    localparam int LOOP_REQUESTED_ENTRIES =
        (BPU_LOOP_ENTRIES < 2) ? 2 : BPU_LOOP_ENTRIES;
    localparam int LOOP_INDEX_WIDTH =
        (LOOP_REQUESTED_ENTRIES <= 1) ? 1 : $clog2(LOOP_REQUESTED_ENTRIES);
    localparam int LOOP_ENTRIES = (1 << LOOP_INDEX_WIDTH);
    localparam int LOOP_TAG_WIDTH =
        (BPU_LOOP_TAG_WIDTH < 1) ? 1 : BPU_LOOP_TAG_WIDTH;
    localparam int LOOP_COUNT_WIDTH =
        (BPU_LOOP_COUNT_WIDTH < 1) ? 1 : BPU_LOOP_COUNT_WIDTH;
    localparam bit ENABLE_CORR_PRED = ENABLE_BPU_CORR_PRED;
    localparam int CORR_HISTORY_REQUESTED_ENTRIES =
        (BPU_CORR_HISTORY_ENTRIES < 2) ? 2 : BPU_CORR_HISTORY_ENTRIES;
    localparam int CORR_HISTORY_INDEX_WIDTH =
        $clog2(CORR_HISTORY_REQUESTED_ENTRIES);
    localparam int CORR_HISTORY_ENTRIES = (1 << CORR_HISTORY_INDEX_WIDTH);
    localparam int CORR_PHT_REQUESTED_ENTRIES =
        (BPU_CORR_PHT_ENTRIES < 2) ? 2 : BPU_CORR_PHT_ENTRIES;
    localparam int CORR_PHT_INDEX_WIDTH = $clog2(CORR_PHT_REQUESTED_ENTRIES);
    localparam int CORR_PHT_ENTRIES = (1 << CORR_PHT_INDEX_WIDTH);
    localparam int CORR_HISTORY_REQUESTED_BITS =
        (BPU_CORR_HISTORY_BITS < 1) ? 1 : BPU_CORR_HISTORY_BITS;
    localparam int CORR_HISTORY_BITS =
        (CORR_HISTORY_REQUESTED_BITS > CORR_PHT_INDEX_WIDTH) ?
        CORR_PHT_INDEX_WIDTH : CORR_HISTORY_REQUESTED_BITS;
    localparam int JALR_REQUESTED_ENTRIES =
        (BPU_JALR_ENTRIES < 2) ? 2 : BPU_JALR_ENTRIES;
    localparam int JALR_INDEX_WIDTH = $clog2(JALR_REQUESTED_ENTRIES);
    localparam int JALR_ENTRIES = (1 << JALR_INDEX_WIDTH);
    localparam int JALR_TAG_WIDTH = `INST_ADDR_WIDTH - 2 - JALR_INDEX_WIDTH;
    localparam int JALR_TARGET_WIDTH = `INST_ADDR_WIDTH;
    localparam int JALR_TAG_VALID_WIDTH = 1 + JALR_TAG_WIDTH;
    localparam int JALR_VALID_BIT = JALR_TAG_WIDTH;
    localparam int RAS_DEPTH = (BPU_RAS_DEPTH < 1) ? 1 : BPU_RAS_DEPTH;
    localparam int RAS_INDEX_WIDTH = (RAS_DEPTH <= 1) ? 1 : $clog2(RAS_DEPTH);
    localparam int RAS_PTR_WIDTH = RAS_INDEX_WIDTH + 1;
    localparam [RAS_PTR_WIDTH-1:0] RAS_DEPTH_VALUE = RAS_DEPTH;
    localparam [RAS_INDEX_WIDTH-1:0] RAS_LAST_INDEX = RAS_DEPTH - 1;

    (* ram_style = "distributed" *) reg [1:0] bht_ctr [0:BHT_ENTRIES-1];
    reg loop_valid [0:LOOP_ENTRIES-1];
    reg [LOOP_TAG_WIDTH-1:0] loop_tag [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_trip [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_iter [0:LOOP_ENTRIES-1];
    reg [1:0] loop_conf [0:LOOP_ENTRIES-1];
    reg [CORR_HISTORY_BITS-1:0] corr_hist [0:CORR_HISTORY_ENTRIES-1];
    (* ram_style = "distributed" *) reg [1:0] corr_ctr [0:CORR_PHT_ENTRIES-1];
    reg [1:0] corr_sel [0:CORR_HISTORY_ENTRIES-1];
    // Fixed-width prediction reads tag/valid at request time and target at
    // response time.  Splitting the fields keeps each memory single-read;
    // Vivado would otherwise duplicate the whole combined LUTRAM to implement
    // the two asynchronous read addresses.
    (* ram_style = "distributed" *)
    reg [JALR_TAG_VALID_WIDTH-1:0] jalr_tag_valid [0:JALR_ENTRIES-1];
    (* ram_style = "distributed" *)
    reg [JALR_TARGET_WIDTH-1:0] jalr_target [0:JALR_ENTRIES-1];

    wire [`INST_ADDR_WIDTH-1:0] cond_lookup_pc =
        ENABLE_C ? pc_i : request_pc_i;
    wire [BHT_INDEX_WIDTH-1:0] pred_index =
        cond_lookup_pc[2+:BHT_INDEX_WIDTH] ^
        cond_lookup_pc[6+:BHT_INDEX_WIDTH];
    wire [BHT_INDEX_WIDTH-1:0] update_index =
        bp_update_pc_i[2+:BHT_INDEX_WIDTH] ^ bp_update_pc_i[6+:BHT_INDEX_WIDTH];
    wire [LOOP_INDEX_WIDTH-1:0] loop_pred_index =
        cond_lookup_pc[2+:LOOP_INDEX_WIDTH];
    wire [LOOP_INDEX_WIDTH-1:0] loop_update_index = bp_update_pc_i[2+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] loop_pred_tag =
        cond_lookup_pc[6+:LOOP_TAG_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] loop_update_tag = bp_update_pc_i[6+:LOOP_TAG_WIDTH];
    wire [CORR_HISTORY_INDEX_WIDTH-1:0] corr_pred_hist_index =
        cond_lookup_pc[2+:CORR_HISTORY_INDEX_WIDTH] ^
        cond_lookup_pc[11+:CORR_HISTORY_INDEX_WIDTH];
    wire [CORR_HISTORY_INDEX_WIDTH-1:0] corr_update_hist_index =
        bp_update_pc_i[2+:CORR_HISTORY_INDEX_WIDTH] ^
        bp_update_pc_i[11+:CORR_HISTORY_INDEX_WIDTH];
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_pred_pc_index =
        cond_lookup_pc[2+:CORR_PHT_INDEX_WIDTH] ^
        cond_lookup_pc[11+:CORR_PHT_INDEX_WIDTH];
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_update_pc_index =
        bp_update_pc_i[2+:CORR_PHT_INDEX_WIDTH] ^
        bp_update_pc_i[11+:CORR_PHT_INDEX_WIDTH];
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_pred_hist_fold;
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_update_hist_fold;
    generate
        if (CORR_HISTORY_BITS == CORR_PHT_INDEX_WIDTH) begin : gen_corr_hist_full_width
            assign corr_pred_hist_fold = corr_hist[corr_pred_hist_index];
            assign corr_update_hist_fold = corr_hist[corr_update_hist_index];
        end else begin : gen_corr_hist_zero_extend
            assign corr_pred_hist_fold =
                {{(CORR_PHT_INDEX_WIDTH-CORR_HISTORY_BITS){1'b0}},
                 corr_hist[corr_pred_hist_index]};
            assign corr_update_hist_fold =
                {{(CORR_PHT_INDEX_WIDTH-CORR_HISTORY_BITS){1'b0}},
                 corr_hist[corr_update_hist_index]};
        end
    endgenerate
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_pred_index =
        corr_pred_pc_index ^ corr_pred_hist_fold;
    wire [CORR_PHT_INDEX_WIDTH-1:0] corr_update_index =
        corr_update_pc_index ^ corr_update_hist_fold;
    wire [JALR_INDEX_WIDTH-1:0] jalr_pred_index = pc_i[2+:JALR_INDEX_WIDTH];
    wire [JALR_INDEX_WIDTH-1:0] jalr_update_index =
        jalr_update_pc_i[2+:JALR_INDEX_WIDTH];
    wire [JALR_TAG_WIDTH-1:0] jalr_pred_tag =
        pc_i[2+JALR_INDEX_WIDTH+:JALR_TAG_WIDTH];
    wire [JALR_TAG_WIDTH-1:0] jalr_update_tag =
        jalr_update_pc_i[2+JALR_INDEX_WIDTH+:JALR_TAG_WIDTH];
    wire [JALR_TAG_VALID_WIDTH-1:0] jalr_pred_entry =
        jalr_tag_valid[jalr_pred_index];
    wire jalr_pred_valid = jalr_pred_entry[JALR_VALID_BIT];
    wire [JALR_TAG_WIDTH-1:0] jalr_table_pred_tag =
        jalr_pred_entry[JALR_TAG_WIDTH-1:0];
    wire [JALR_TARGET_WIDTH-1:0] jalr_table_pred_target =
        jalr_target[jalr_pred_index];

    wire [JALR_INDEX_WIDTH-1:0] jalr_request_index =
        request_pc_i[2+:JALR_INDEX_WIDTH];
    wire [JALR_TAG_WIDTH-1:0] jalr_request_tag =
        request_pc_i[2+JALR_INDEX_WIDTH+:JALR_TAG_WIDTH];
    wire [JALR_TAG_VALID_WIDTH-1:0] jalr_request_entry =
        jalr_tag_valid[jalr_request_index];
    wire jalr_request_btb_hit =
        jalr_request_entry[JALR_VALID_BIT] &&
        (jalr_request_entry[JALR_TAG_WIDTH-1:0] == jalr_request_tag);
    assign jalr_request_hit_o = ENABLE_C ? 1'b0 : jalr_request_btb_hit;

    integer bht_i;
    initial begin
        for (bht_i = 0; bht_i < BHT_ENTRIES; bht_i = bht_i + 1) begin
            bht_ctr[bht_i] = 2'b10;
        end
        for (bht_i = 0; bht_i < LOOP_ENTRIES; bht_i = bht_i + 1) begin
            loop_valid[bht_i] = 1'b0;
            loop_tag[bht_i] = {LOOP_TAG_WIDTH{1'b0}};
            loop_trip[bht_i] = {LOOP_COUNT_WIDTH{1'b0}};
            loop_iter[bht_i] = {LOOP_COUNT_WIDTH{1'b0}};
            loop_conf[bht_i] = 2'b00;
        end
        for (bht_i = 0; bht_i < CORR_HISTORY_ENTRIES; bht_i = bht_i + 1) begin
            corr_hist[bht_i] = {CORR_HISTORY_BITS{1'b0}};
            corr_sel[bht_i] = 2'b01;
        end
        for (bht_i = 0; bht_i < CORR_PHT_ENTRIES; bht_i = bht_i + 1) begin
            corr_ctr[bht_i] = 2'b10;
        end
        for (bht_i = 0; bht_i < JALR_ENTRIES; bht_i = bht_i + 1) begin
            jalr_tag_valid[bht_i] = {JALR_TAG_VALID_WIDTH{1'b0}};
            jalr_target[bht_i] = {JALR_TARGET_WIDTH{1'b0}};
        end
    end

    wire [6:0] opcode = inst_i[6:0];

    wire opcode_1100011 = (opcode == 7'b1100011);
    wire opcode_1101111 = (opcode == 7'b1101111);
    wire opcode_1100111 = (opcode == 7'b1100111);

    wire [4:0] rd = inst_i[11:7];
    wire [4:0] rs1 = inst_i[19:15];
    wire rv_inst_type_branch = opcode_1100011;
    wire rv_inst_jal = opcode_1101111;
    wire rv_inst_jalr = opcode_1100111;
    wire rv_inst_jal_call =
        rv_inst_jal && ((rd == 5'd1) || (rd == 5'd5));
    // The architectural RAS hint is defined by rd/rs1, not by the JALR
    // immediate.  In particular, JALR x0, imm(x1/x5) pops the RAS for every
    // immediate value.  Decode that hint directly and in parallel with the
    // opcode class.  Besides covering the full hint semantics, this keeps the
    // twelve late IMEM immediate bits out of the RAS-hit -> fetch-PC cone.
    wire rv_jalr_return_fields =
        (rd == 5'd0) &&
        (rs1[4:3] == 2'b00) && (rs1[1:0] == 2'b01);
    wire rv_inst_jalr_ret =
        rv_inst_jalr && rv_jalr_return_fields;

    wire use_c_decode;
    generate
        if (ENABLE_C) begin : gen_c_decode_enable
            assign use_c_decode = inst_len_2_i;
        end else begin : gen_no_c_decode_enable
            assign use_c_decode = 1'b0;
        end
    endgenerate
    wire [1:0] c_op = inst_i[1:0];
    wire [2:0] c_funct3 = inst_i[15:13];
    wire [4:0] c_rs1 = inst_i[11:7];
    wire [4:0] c_rs2 = inst_i[6:2];
    wire c_op_01 = (c_op == 2'b01);
    wire c_op_10 = (c_op == 2'b10);
    wire c_branch_beqz = c_op_01 && (c_funct3 == 3'b110);
    wire c_branch_bnez = c_op_01 && (c_funct3 == 3'b111);
    wire c_inst_type_branch = c_branch_beqz || c_branch_bnez;
    wire c_inst_jal =
        c_op_01 &&
        ((c_funct3 == 3'b101) ||
         ((c_funct3 == 3'b001) && !ENABLE_RV64));
    wire c_inst_jal_call =
        c_op_01 && (c_funct3 == 3'b001) && !ENABLE_RV64;
    wire c_inst_jalr =
        c_op_10 && (c_funct3 == 3'b100) &&
        (c_rs2 == 5'd0) && (c_rs1 != 5'd0);
    wire c_inst_jalr_ret =
        c_inst_jalr && !inst_i[12] &&
        ((c_rs1 == 5'd1) || (c_rs1 == 5'd5));
    wire [12:0] c_b_imm =
        {{4{inst_i[12]}}, inst_i[12], inst_i[6:5], inst_i[2],
         inst_i[11:10], inst_i[4:3], 1'b0};
    wire [20:0] c_j_imm =
        {{9{inst_i[12]}}, inst_i[12], inst_i[8], inst_i[10:9],
         inst_i[6], inst_i[7], inst_i[2], inst_i[11], inst_i[5:3], 1'b0};
    wire [`INST_ADDR_WIDTH-1:0] c_inst_j_type_imm =
        {{(`INST_ADDR_WIDTH-21){c_j_imm[20]}}, c_j_imm};

    wire inst_type_branch;
    wire inst_jal;
    wire inst_jalr;
    wire inst_jal_call;
    wire inst_jalr_ret;

    generate
        if (ENABLE_C) begin : gen_c_inst_class
            assign inst_type_branch = use_c_decode ? c_inst_type_branch : rv_inst_type_branch;
            assign inst_jal = use_c_decode ? c_inst_jal : rv_inst_jal;
            assign inst_jalr = use_c_decode ? c_inst_jalr : rv_inst_jalr;
            assign inst_jal_call = use_c_decode ? c_inst_jal_call : rv_inst_jal_call;
            assign inst_jalr_ret = use_c_decode ? c_inst_jalr_ret : rv_inst_jalr_ret;
        end else begin : gen_rv_inst_class
            assign inst_type_branch = rv_inst_type_branch;
            assign inst_jal = rv_inst_jal;
            assign inst_jalr = rv_inst_jalr;
            assign inst_jal_call = rv_inst_jal_call;
            assign inst_jalr_ret = rv_inst_jalr_ret;
        end
    endgenerate
    // RAS storage is selected below.  The default fixed-width/depth-two
    // specialization exposes its top register directly; other configurations
    // retain the original pointer-indexed stack.
    wire ras_nonempty;
    wire [`INST_ADDR_WIDTH-1:0] ras_pred_target;
    // These raw hits deliberately exclude the opcode.  The no-C fast output
    // path combines them with the compact opcode class only at its final
    // shared gate, cutting the IMEM opcode-bit -> RAS-hit -> PC chain.
    wire rv_raw_ras_pred_hit = rv_jalr_return_fields && ras_nonempty;
    // The wide tag match was completed at request acceptance.  Its one-bit
    // result travels with the fetch address, while the saved PC index still
    // selects the target memory here.
    wire rv_raw_jalr_btb_hit = jalr_hit_meta_i;
    wire rv_raw_jalr_pred_hit =
        rv_raw_ras_pred_hit || rv_raw_jalr_btb_hit;
    wire ras_pred_hit = inst_jalr_ret && ras_nonempty;
    wire jalr_btb_hit =
        inst_jalr &&
        jalr_pred_valid &&
        (jalr_table_pred_tag == jalr_pred_tag);
    wire jalr_pred_hit = ras_pred_hit || jalr_btb_hit;
    wire [`INST_ADDR_WIDTH-1:0] jalr_btb_target =
        jalr_table_pred_target;
    wire [`INST_ADDR_WIDTH-1:0] jalr_pred_target =
        ras_pred_hit ? ras_pred_target : jalr_btb_target;
    wire [`INST_ADDR_WIDTH-1:0] rv_raw_jalr_pred_target =
        rv_raw_ras_pred_hit ? ras_pred_target : jalr_btb_target;

    wire [`INST_ADDR_WIDTH-1:0] rv_inst_b_type_imm = {{(`INST_ADDR_WIDTH-12){inst_i[31]}}, inst_i[7], inst_i[30:25], inst_i[11:8], 1'b0};
    wire [`INST_ADDR_WIDTH-1:0] rv_inst_j_type_imm = {
        {(`INST_ADDR_WIDTH-20){inst_i[31]}}, inst_i[19:12], inst_i[20], inst_i[30:21], 1'b0
    };
    wire inst_b_type_backward;
    wire [`INST_ADDR_WIDTH-1:0] inst_j_type_imm;

    wire [2:0] branch_funct3 = inst_i[14:12];
    wire rv_branch_forward_likely =
        !rv_inst_b_type_imm[`INST_ADDR_WIDTH-1] &&
        ((branch_funct3 == 3'b001) || (branch_funct3 == 3'b111));
    wire branch_forward_likely;

    generate
        if (ENABLE_C) begin : gen_c_branch_imm_select
            assign inst_b_type_backward =
                use_c_decode ? c_b_imm[12] : rv_inst_b_type_imm[`INST_ADDR_WIDTH-1];
            assign inst_j_type_imm =
                use_c_decode ? c_inst_j_type_imm : rv_inst_j_type_imm;
            assign branch_forward_likely = !use_c_decode && rv_branch_forward_likely;
        end else begin : gen_rv_branch_imm_select
            assign inst_b_type_backward = rv_inst_b_type_imm[`INST_ADDR_WIDTH-1];
            assign inst_j_type_imm = rv_inst_j_type_imm;
            assign branch_forward_likely = rv_branch_forward_likely;
        end
    endgenerate
    wire static_pred_branch =
        inst_b_type_backward || branch_forward_likely;
    wire [1:0] pred_state = bht_ctr[pred_index];
    wire loop_pred_hit =
        ENABLE_LOOP_PRED &&
        (!ENABLE_C || inst_type_branch) &&
        loop_valid[loop_pred_index] &&
        (loop_tag[loop_pred_index] == loop_pred_tag);
    wire loop_pred_ready =
        loop_pred_hit &&
        (|loop_conf[loop_pred_index]) &&
        (loop_trip[loop_pred_index] != {LOOP_COUNT_WIDTH{1'b0}});
    wire loop_pred_last_iter =
        loop_iter[loop_pred_index] ==
        (loop_trip[loop_pred_index] - {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire loop_pred_agree = !loop_pred_last_iter;
    wire corr_pred_select =
        ENABLE_CORR_PRED && corr_sel[corr_pred_hist_index][1];
    wire live_cond_pred_agree =
        loop_pred_ready ? loop_pred_agree :
        (corr_pred_select ? corr_ctr[corr_pred_index][1] : pred_state[1]);
    wire selected_cond_pred_agree;

    // The address metadata lives until its matching response.  If an older
    // instruction occupies the response FIFO, copy the bit into the matching
    // instruction slot.  Concurrent writes retain normal nonblocking
    // semantics, so a response always observes the old address-slot value.
    generate
        if (!ENABLE_C) begin : gen_cond_pred_meta_fifo
            reg cond_pred_addr_meta [0:1];
            reg cond_pred_inst_meta [0:1];

            always_ff @(posedge clk) begin
                if (fetch_meta_addr_push_i) begin
                    cond_pred_addr_meta[fetch_meta_addr_push_ptr_i] <=
                        live_cond_pred_agree;
                end

                if (fetch_meta_inst_push_i) begin
                    cond_pred_inst_meta[fetch_meta_inst_wr_ptr_i] <=
                        cond_pred_addr_meta[fetch_meta_addr_rd_ptr_i];
                end
            end

            assign selected_cond_pred_agree = fetch_meta_inst_empty_i ?
                cond_pred_addr_meta[fetch_meta_addr_rd_ptr_i] :
                cond_pred_inst_meta[fetch_meta_inst_rd_ptr_i];
        end else begin : gen_direct_cond_prediction
            assign selected_cond_pred_agree = live_cond_pred_agree;
        end
    endgenerate

    wire cond_pred_branch = selected_cond_pred_agree ?
        static_pred_branch : !static_pred_branch;
    wire update_agree = (bp_update_taken_i == bp_update_static_taken_i);
    wire loop_update_hit =
        ENABLE_LOOP_PRED &&
        loop_valid[loop_update_index] &&
        (loop_tag[loop_update_index] == loop_update_tag);
    wire loop_update_ready =
        loop_update_hit &&
        (|loop_conf[loop_update_index]) &&
        (loop_trip[loop_update_index] != {LOOP_COUNT_WIDTH{1'b0}});
    wire loop_update_last_iter =
        loop_iter[loop_update_index] ==
        (loop_trip[loop_update_index] - {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire loop_update_pred_agree = !loop_update_last_iter;
    wire loop_update_pred_branch =
        loop_update_pred_agree ? bp_update_static_taken_i :
                                 !bp_update_static_taken_i;
    wire bht_update_pred_branch =
        bht_ctr[update_index][1] ? bp_update_static_taken_i :
        !bp_update_static_taken_i;
    wire base_update_pred_branch =
        loop_update_ready ? loop_update_pred_branch : bht_update_pred_branch;
    wire corr_update_pred_branch =
        corr_ctr[corr_update_index][1] ? bp_update_static_taken_i :
        !bp_update_static_taken_i;
    wire loop_iter_sat = &loop_iter[loop_update_index];
    wire [LOOP_COUNT_WIDTH-1:0] loop_observed_trip =
        loop_iter_sat ? {LOOP_COUNT_WIDTH{1'b1}} :
                        (loop_iter[loop_update_index] +
                         {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire [CORR_HISTORY_BITS-1:0] corr_update_hist_next;
    generate
        if (CORR_HISTORY_BITS == 1) begin : gen_corr_hist_shift_single
            assign corr_update_hist_next = bp_update_taken_i;
        end else begin : gen_corr_hist_shift_multi
            assign corr_update_hist_next =
                {corr_hist[corr_update_hist_index][CORR_HISTORY_BITS-2:0],
                 bp_update_taken_i};
        end
    endgenerate
    wire [`INST_ADDR_WIDTH-1:0] link_pc_step;
    generate
        if (ENABLE_C) begin : gen_c_link_step
            assign link_pc_step = inst_len_2_i ? `INST_ADDR_WIDTH'd2 : `INST_ADDR_WIDTH'd4;
        end else begin : gen_rv_link_step
            assign link_pc_step = `INST_ADDR_WIDTH'd4;
        end
    endgenerate

    wire [`INST_ADDR_WIDTH-1:0] link_pc = pc_i + link_pc_step;

    generate
        if (!ENABLE_C && (RAS_DEPTH == 2)) begin : gen_rv_ras_depth2_shift
            // Keep three physical payload banks in rotating logical roles.
            // The scratch bank captures link_pc every cycle, independently of
            // the response-time call/return decode.  A call only rotates the
            // narrow role state so the freshly captured scratch payload
            // becomes top; a full pop exchanges the top/older roles.
            //
            // This preserves the exact depth-two saturated-stack behavior
            // without putting instruction decode on any 32-bit data-bank CE
            // and without feeding all 64 visible payload bits through a
            // next-state hold mux.
            reg [1:0] ras_count_q;
            reg [1:0] ras_count_d;
            reg [1:0] ras_top_bank_q;
            reg [1:0] ras_scratch_bank_q;
            reg [JALR_TARGET_WIDTH-1:0] ras_data_bank0;
            reg [JALR_TARGET_WIDTH-1:0] ras_data_bank1;
            reg [JALR_TARGET_WIDTH-1:0] ras_data_bank2;
            reg [JALR_TARGET_WIDTH-1:0] ras_top_data;

            initial begin
                ras_count_q = 2'd0;
                ras_top_bank_q = 2'd0;
                ras_scratch_bank_q = 2'd2;
                ras_data_bank0 = {JALR_TARGET_WIDTH{1'b0}};
                ras_data_bank1 = {JALR_TARGET_WIDTH{1'b0}};
                ras_data_bank2 = {JALR_TARGET_WIDTH{1'b0}};
            end

            assign ras_nonempty = (ras_count_q != 2'd0);
            assign ras_pred_target = ras_top_data;
            // Legal top/scratch roles are distinct members of {0,1,2};
            // their missing member is therefore the logical older bank.
            reg [1:0] ras_older_bank;
            always_comb begin
                case ({ras_top_bank_q, ras_scratch_bank_q})
                    4'b00_01, 4'b01_00: ras_older_bank = 2'd2;
                    4'b00_10, 4'b10_00: ras_older_bank = 2'd1;
                    default:            ras_older_bank = 2'd0;
                endcase
            end

            always_comb begin
                case (ras_top_bank_q)
                    2'd0: ras_top_data = ras_data_bank0;
                    2'd1: ras_top_data = ras_data_bank1;
                    default: ras_top_data = ras_data_bank2;
                endcase
            end

            // Encode the three reachable occupancies as one state vector.
            // The former pair of partially-written flags allowed synthesis to
            // put the response-time call/return decode on dedicated S/R pins,
            // whose setup requirement is much tighter than the D input.  A
            // complete next-state function keeps that decode on the ordinary
            // state-data cone while preserving the exact depth-two behavior.
            always_comb begin
                ras_count_d = ras_count_q;
                if (rst_n && inst_valid_i && !any_stall_i) begin
                    if (inst_jal_call) begin
                        if (ras_count_q == 2'd0) begin
                            ras_count_d = 2'd1;
                        end else begin
                            ras_count_d = 2'd2;
                        end
                    end else if (ras_pred_hit) begin
                        if (ras_count_q == 2'd2) begin
                            ras_count_d = 2'd1;
                        end else begin
                            ras_count_d = 2'd0;
                        end
                    end
                end
            end

            always @(posedge clk) begin
                ras_count_q <= ras_count_d;

                // Exactly one physical bank is scratch.  Its CE is determined
                // only by registered role state; call/return decode updates
                // selectors but never reaches a payload-bank control pin.
                case (ras_scratch_bank_q)
                    2'd0: ras_data_bank0 <=
                        link_pc[JALR_TARGET_WIDTH-1:0];
                    2'd1: ras_data_bank1 <=
                        link_pc[JALR_TARGET_WIDTH-1:0];
                    default: ras_data_bank2 <=
                        link_pc[JALR_TARGET_WIDTH-1:0];
                endcase

                if (rst_n && inst_valid_i && !any_stall_i) begin
                    if (inst_jal_call) begin
                        ras_top_bank_q <= ras_scratch_bank_q;
                        if (ras_count_q == 2'd0) begin
                            ras_scratch_bank_q <= ras_top_bank_q;
                        end else if (ras_count_q == 2'd1) begin
                            ras_scratch_bank_q <= ras_older_bank;
                        end else begin
                            // Full-stack push replaces only logical top.
                            ras_scratch_bank_q <= ras_top_bank_q;
                        end
                    end else if (ras_pred_hit) begin
                        if (ras_count_q == 2'd2) begin
                            ras_top_bank_q <= ras_older_bank;
                        end
                    end
                end
            end
        end else begin : gen_pointer_ras
            reg [JALR_TARGET_WIDTH-1:0] ras_stack [0:RAS_DEPTH-1];
            reg [RAS_PTR_WIDTH-1:0] ras_sp;
            integer ras_i;

            wire ras_full = (ras_sp == RAS_DEPTH_VALUE);
            wire [RAS_PTR_WIDTH-1:0] ras_sp_top =
                ras_sp - {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
            wire [RAS_INDEX_WIDTH-1:0] ras_top_index =
                (|ras_sp) ? ras_sp_top[RAS_INDEX_WIDTH-1:0] :
                            {RAS_INDEX_WIDTH{1'b0}};
            wire [RAS_INDEX_WIDTH-1:0] ras_push_index =
                ras_full ? RAS_LAST_INDEX :
                           ras_sp[RAS_INDEX_WIDTH-1:0];

            initial begin
                for (ras_i = 0; ras_i < RAS_DEPTH; ras_i = ras_i + 1) begin
                    ras_stack[ras_i] = {JALR_TARGET_WIDTH{1'b0}};
                end
                ras_sp = {RAS_PTR_WIDTH{1'b0}};
            end

            assign ras_nonempty = |ras_sp;
            assign ras_pred_target = ras_stack[ras_top_index];

            always @(posedge clk) begin
                if (rst_n && inst_valid_i && !any_stall_i) begin
                    if (inst_jal_call) begin
                        ras_stack[ras_push_index] <=
                            link_pc[JALR_TARGET_WIDTH-1:0];
                        if (!ras_full) begin
                            ras_sp <= ras_sp +
                                {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
                        end
                    end else if (ras_pred_hit) begin
                        ras_sp <= ras_sp -
                            {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
                    end
                end
            end
        end
    endgenerate

    always @(posedge clk) begin
        if (rst_n && bp_update_valid_i) begin
            if (ENABLE_CORR_PRED) begin
                if (corr_update_pred_branch != base_update_pred_branch) begin
                    if (corr_update_pred_branch == bp_update_taken_i) begin
                        if (corr_sel[corr_update_hist_index] != 2'b11) begin
                            corr_sel[corr_update_hist_index] <=
                                corr_sel[corr_update_hist_index] + 2'b01;
                        end
                    end else if (base_update_pred_branch == bp_update_taken_i) begin
                        if (corr_sel[corr_update_hist_index] != 2'b00) begin
                            corr_sel[corr_update_hist_index] <=
                                corr_sel[corr_update_hist_index] - 2'b01;
                        end
                    end
                end

                case (corr_ctr[corr_update_index])
                    2'b00: corr_ctr[corr_update_index] <= update_agree ? 2'b01 : 2'b00;
                    2'b01: corr_ctr[corr_update_index] <= update_agree ? 2'b10 : 2'b00;
                    2'b10: corr_ctr[corr_update_index] <= update_agree ? 2'b11 : 2'b01;
                    default: corr_ctr[corr_update_index] <= update_agree ? 2'b11 : 2'b10;
                endcase
                corr_hist[corr_update_hist_index] <= corr_update_hist_next;
            end

            case (bht_ctr[update_index])
                2'b00: bht_ctr[update_index] <= update_agree ? 2'b01 : 2'b00;
                2'b01: bht_ctr[update_index] <= update_agree ? 2'b10 : 2'b00;
                2'b10: bht_ctr[update_index] <= update_agree ? 2'b11 : 2'b01;
                default: bht_ctr[update_index] <= update_agree ? 2'b11 : 2'b10;
            endcase

            if (ENABLE_LOOP_PRED) begin
                if (!loop_update_hit) begin
                    loop_valid[loop_update_index] <= 1'b1;
                    loop_tag[loop_update_index] <= loop_update_tag;
                    loop_trip[loop_update_index] <= {LOOP_COUNT_WIDTH{1'b0}};
                    loop_iter[loop_update_index] <=
                        update_agree ? {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1} :
                                       {LOOP_COUNT_WIDTH{1'b0}};
                    loop_conf[loop_update_index] <= 2'b00;
                end else if (update_agree) begin
                    if (!loop_iter_sat) begin
                        loop_iter[loop_update_index] <=
                            loop_iter[loop_update_index] +
                            {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1};
                    end
                end else begin
                    if ((loop_trip[loop_update_index] == loop_observed_trip) &&
                        (loop_trip[loop_update_index] != {LOOP_COUNT_WIDTH{1'b0}})) begin
                        if (loop_conf[loop_update_index] != 2'b11) begin
                            loop_conf[loop_update_index] <= loop_conf[loop_update_index] + 2'b01;
                        end
                    end else begin
                        loop_trip[loop_update_index] <= loop_observed_trip;
                        loop_conf[loop_update_index] <= 2'b00;
                    end
                    loop_iter[loop_update_index] <= {LOOP_COUNT_WIDTH{1'b0}};
                end
            end
        end
        if (rst_n && jalr_update_valid_i) begin
            jalr_tag_valid[jalr_update_index] <= {1'b1, jalr_update_tag};
            jalr_target[jalr_update_index] <=
                jalr_update_target_i[JALR_TARGET_WIDTH-1:0];
        end
    end

    localparam int BRANCH_PAGE_LOW_WIDTH = 13;
    wire [BRANCH_PAGE_LOW_WIDTH-1:0] branch_imm_low;
    wire [BRANCH_PAGE_LOW_WIDTH-1:0] branch_target_low =
        pc_i[BRANCH_PAGE_LOW_WIDTH-1:0] +
        branch_imm_low;
    wire [`INST_ADDR_WIDTH-1:0] branch_target_addr;

    generate
        if (ENABLE_C) begin : gen_c_branch_target
            assign branch_imm_low =
                use_c_decode ? c_b_imm[BRANCH_PAGE_LOW_WIDTH-1:0] :
                rv_inst_b_type_imm[BRANCH_PAGE_LOW_WIDTH-1:0];
            assign branch_target_addr =
                use_c_decode ?
                    {pc_i[`INST_ADDR_WIDTH-1:BRANCH_PAGE_LOW_WIDTH], branch_target_low} :
                    (pc_i + rv_inst_b_type_imm);
        end else begin : gen_rv_branch_target
            assign branch_imm_low = rv_inst_b_type_imm[BRANCH_PAGE_LOW_WIDTH-1:0];
            // AXI response and buffered FIFO entries carry their target in
            // parallel with the selected instruction.  This removes the
            // response/FIFO data mux and validity cone from the target adder.
            assign branch_target_addr = direct_target_i;
        end
    endgenerate
    wire [`INST_ADDR_WIDTH-1:0] jal_target_addr = ENABLE_C ?
        (pc_i + inst_j_type_imm) : direct_target_i;

    // 内部信号
    wire is_pred_branch;
    wire is_pred_jal;
    wire is_pred_jalr;
    wire branch_taken;
    wire direct_predict;
    wire jalr_predict;
    wire pred_enable = ~any_stall_i;

    generate
        if (!ENABLE_C) begin : gen_rv_fast_prediction_output
            // BRANCH, JALR and JAL share opcode[6:5]=11 and opcode[1:0]=11.
            // Decode that common portion once at the final validity gate;
            // the three class terms and raw RAS/BTB hit are evaluated in
            // parallel without either low opcode bit in their cones.
            wire rv_control_opcode_common =
                (opcode[6:5] == 2'b11) && (opcode[1:0] == 2'b11);
            wire rv_branch_class = opcode[4:2] == 3'b000;
            wire rv_jalr_class = opcode[4:2] == 3'b001;
            wire rv_jal_class = opcode[4:2] == 3'b011;
            wire rv_raw_branch_taken = rv_branch_class && cond_pred_branch;
            wire rv_raw_jal_taken = rv_jal_class;
            wire rv_raw_jalr_taken =
                rv_jalr_class && rv_raw_jalr_pred_hit;
            wire rv_metadata_enable =
                inst_valid_i && rv_control_opcode_common;
            wire rv_prediction_enable =
                pred_enable && rv_metadata_enable;
            wire rv_direct_prediction_taken =
                rv_prediction_enable &&
                (rv_raw_branch_taken || rv_raw_jal_taken);
            wire rv_jalr_prediction_taken =
                rv_prediction_enable && rv_raw_jalr_taken;
            // Among supported fixed-width control opcodes, opcode[2] and
            // !opcode[3] uniquely identify JALR.  Select its target from that
            // early class rather than from the late RAS/BTB hit.  A miss does
            // not consume the target because branch_taken remains low.
            wire rv_target_is_jalr_class = opcode[2] && !opcode[3];
            wire [`INST_ADDR_WIDTH-1:0] rv_class_prediction_target =
                rv_target_is_jalr_class ? rv_raw_jalr_pred_target :
                                          branch_target_addr;

            assign is_pred_branch =
                rv_metadata_enable && rv_raw_branch_taken;
            assign is_pred_jal =
                rv_metadata_enable && rv_raw_jal_taken;
            assign is_pred_jalr =
                rv_metadata_enable && rv_raw_jalr_taken;
            assign direct_predict = rv_direct_prediction_taken;
            assign jalr_predict = rv_jalr_prediction_taken;
            assign branch_taken = direct_predict || jalr_predict;
            assign branch_addr_o = rv_class_prediction_target;
        end else begin : gen_c_prediction_output
            // Compressed legacy mode retains its original decode and output
            // network unchanged.
            wire c_path_pred_branch =
                inst_valid_i && inst_type_branch && cond_pred_branch;
            wire c_path_pred_jal = inst_valid_i && inst_jal;
            wire c_path_pred_jalr = inst_valid_i && jalr_pred_hit;
            wire c_path_branch_taken =
                pred_enable &&
                (c_path_pred_branch || c_path_pred_jal || c_path_pred_jalr);

            assign is_pred_branch = c_path_pred_branch;
            assign is_pred_jal = c_path_pred_jal;
            assign is_pred_jalr = c_path_pred_jalr;
            assign direct_predict = 1'b0;
            assign jalr_predict = 1'b0;
            assign branch_taken = c_path_branch_taken;
            assign branch_addr_o =
                (pred_enable && c_path_pred_jalr) ? jalr_pred_target :
                (pred_enable && c_path_pred_jal)  ? jal_target_addr :
                                                   branch_target_addr;
        end
    endgenerate

    // 标识当前指令是否为分支指令（用于传递给EXU）
    // 加回JALR和JAL判断
    assign is_pred_branch_o = is_pred_branch;
    assign is_pred_jalr_o = is_pred_jalr;
    assign direct_predict_o = direct_predict;
    assign jalr_predict_o = jalr_predict;

    assign branch_taken_o = branch_taken;  // 分支预测结果，且不在暂停状态
    assign pred_target_o = branch_addr_o;

    // 预测跳但实际没跳的情况的处理逻辑在EXU
endmodule
