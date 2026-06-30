/*
 The MIT License (MIT)

 Copyright (c) 2025 Yusen Wang @yusen.w@qq.com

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

// Compact PC-indexed predictor for the Alkaid frontend.
// Keep the lookup timing shallow: a 2-way BTB plus a larger PC-only BHT.  A
// non-speculative GHR hurts this frontend, so correlation is left for a later
// checkpointed predictor stage.
module sbpu (
    input wire clk,
    input wire rst_n,

    input wire [`INST_DATA_WIDTH-1:0] inst_i,
    input wire                        inst_valid_i,
    input wire                        inst_len_2_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,
    input wire [`ALKAID_BPU_GHR_BITS-1:0] history_i,
    input wire                        any_stall_i,

    input wire                        bp_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_target_i,
    input wire [`ALKAID_BPU_GHR_BITS-1:0] bp_update_history_i,
    input wire [`ALKAID_BPU_CTR_BITS-1:0] bp_update_counter_i,
    input wire [`BP_KIND_WIDTH-1:0]   bp_update_kind_i,
    input wire                        bp_update_taken_i,
    input wire                        bp_update_static_taken_i,
    input wire                        bp_update_backward_i,
    input wire                        jalr_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_i,

    output wire                        branch_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,
    output wire                        is_pred_branch_o,
    output wire                        is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [`ALKAID_BPU_GHR_BITS-1:0] pred_history_o,
    output wire [`ALKAID_BPU_CTR_BITS-1:0] pred_counter_o,
    output wire                        history_push_valid_o,
    output wire                        history_push_taken_o
);
    localparam int BTB_SETS_REQ = (`BPU_BTB_SETS < 2) ? 2 : `BPU_BTB_SETS;
    localparam int BTB_INDEX_WIDTH = $clog2(BTB_SETS_REQ);
    localparam int BTB_SETS = (1 << BTB_INDEX_WIDTH);
    localparam int BTB_TAG_WIDTH = `INST_ADDR_WIDTH - 2 - BTB_INDEX_WIDTH;
    localparam int BHT_ENTRIES_REQ =
        (`BPU_GSHARE_ENTRIES < 2) ? 2 : `BPU_GSHARE_ENTRIES;
    localparam int BHT_INDEX_WIDTH = $clog2(BHT_ENTRIES_REQ);
    localparam int BHT_ENTRIES = (1 << BHT_INDEX_WIDTH);

    localparam [1:0] BHT_STRONG_NT = 2'b00;
    localparam [1:0] BHT_WEAK_NT   = 2'b01;
    localparam [1:0] BHT_WEAK_T    = 2'b10;
    localparam [1:0] BHT_STRONG_T  = 2'b11;

    reg btb_valid0 [0:BTB_SETS-1];
    reg btb_valid1 [0:BTB_SETS-1];
    (* ram_style = "distributed" *)
    reg [BTB_TAG_WIDTH-1:0] btb_tag0 [0:BTB_SETS-1];
    (* ram_style = "distributed" *)
    reg [BTB_TAG_WIDTH-1:0] btb_tag1 [0:BTB_SETS-1];
    (* ram_style = "distributed" *)
    reg [`BP_KIND_WIDTH-1:0] btb_kind0 [0:BTB_SETS-1];
    (* ram_style = "distributed" *)
    reg [`BP_KIND_WIDTH-1:0] btb_kind1 [0:BTB_SETS-1];
    (* ram_style = "distributed" *)
    reg [`INST_ADDR_WIDTH-1:0] btb_target0 [0:BTB_SETS-1];
    (* ram_style = "distributed" *)
    reg [`INST_ADDR_WIDTH-1:0] btb_target1 [0:BTB_SETS-1];
    reg btb_lru [0:BTB_SETS-1];

    (* ram_style = "distributed" *) reg [1:0] bht_ctr [0:BHT_ENTRIES-1];

    function automatic [BHT_INDEX_WIDTH-1:0] fold_history;
        input [`ALKAID_BPU_GHR_BITS-1:0] history;
        integer fold_i;
        begin
            fold_history = {BHT_INDEX_WIDTH{1'b0}};
            for (fold_i = 0; fold_i < `ALKAID_BPU_GHR_BITS;
                 fold_i = fold_i + 1) begin
                fold_history[fold_i % BHT_INDEX_WIDTH] =
                    fold_history[fold_i % BHT_INDEX_WIDTH] ^ history[fold_i];
            end
        end
    endfunction

    wire [BTB_INDEX_WIDTH-1:0] pred_btb_index = pc_i[2+:BTB_INDEX_WIDTH];
    wire [BTB_TAG_WIDTH-1:0] pred_btb_tag =
        pc_i[2+BTB_INDEX_WIDTH+:BTB_TAG_WIDTH];
    wire [BHT_INDEX_WIDTH-1:0] pred_bht_index =
        pc_i[2+:BHT_INDEX_WIDTH] ^ fold_history(history_i);

    wire pred_hit0 =
        btb_valid0[pred_btb_index] &&
        (btb_tag0[pred_btb_index] == pred_btb_tag);
    wire pred_hit1 =
        btb_valid1[pred_btb_index] &&
        (btb_tag1[pred_btb_index] == pred_btb_tag);
    wire pred_hit = pred_hit0 || pred_hit1;
    wire pred_way = pred_hit0 ? 1'b0 : 1'b1;

    wire [`BP_KIND_WIDTH-1:0] pred_kind =
        pred_way ? btb_kind1[pred_btb_index] :
                   btb_kind0[pred_btb_index];
    wire [`INST_ADDR_WIDTH-1:0] pred_target =
        pred_way ? btb_target1[pred_btb_index] :
                   btb_target0[pred_btb_index];
    wire [1:0] pred_bht_ctr = bht_ctr[pred_bht_index];
    wire pred_dir_taken = pred_bht_ctr[1];
    wire inst_is_jal = inst_valid_i && (inst_i[6:0] == `INST_JAL);
    wire [`INST_ADDR_WIDTH-1:0] jal_imm =
        {{(`INST_ADDR_WIDTH-21){inst_i[31]}},
         inst_i[31], inst_i[19:12], inst_i[20], inst_i[30:21], 1'b0};
    wire [`INST_ADDR_WIDTH-1:0] static_jal_target = pc_i + jal_imm;

    wire pred_is_branch = pred_hit && (pred_kind == `BPKIND_BRANCH);
    wire pred_is_indirect = pred_hit && (pred_kind == `BPKIND_INDIRECT);
    wire pred_uncond = pred_hit &&
                       ((pred_kind == `BPKIND_JAL) || pred_is_indirect);
    wire static_jal_taken = !pred_hit && inst_is_jal;
    wire pred_taken =
        pred_uncond || static_jal_taken || (pred_is_branch && pred_dir_taken);
    wire [`BP_KIND_WIDTH-1:0] pred_kind_eff =
        static_jal_taken ? `BPKIND_JAL : pred_kind;
    wire [`INST_ADDR_WIDTH-1:0] pred_target_eff =
        static_jal_taken ? static_jal_target : pred_target;
    wire pred_enable = inst_valid_i && !any_stall_i;

    assign branch_taken_o = pred_enable && pred_taken;
    assign branch_addr_o = pred_target_eff;
    assign is_pred_branch_o =
        branch_taken_o && ((pred_kind_eff == `BPKIND_BRANCH) ||
                           (pred_kind_eff == `BPKIND_JAL));
    assign is_pred_jalr_o =
        branch_taken_o && (pred_kind_eff == `BPKIND_INDIRECT);
    assign pred_target_o = pred_target_eff;
    assign pred_history_o = history_i;
    assign pred_counter_o = pred_bht_ctr;
    assign history_push_valid_o = pred_enable && pred_is_branch;
    assign history_push_taken_o = pred_dir_taken;

    wire [BTB_INDEX_WIDTH-1:0] update_btb_index =
        bp_update_pc_i[2+:BTB_INDEX_WIDTH];
    wire [BTB_TAG_WIDTH-1:0] update_btb_tag =
        bp_update_pc_i[2+BTB_INDEX_WIDTH+:BTB_TAG_WIDTH];
    wire [BHT_INDEX_WIDTH-1:0] update_bht_index =
        bp_update_pc_i[2+:BHT_INDEX_WIDTH] ^
        fold_history(bp_update_history_i);

    wire update_hit0 =
        btb_valid0[update_btb_index] &&
        (btb_tag0[update_btb_index] == update_btb_tag);
    wire update_hit1 =
        btb_valid1[update_btb_index] &&
        (btb_tag1[update_btb_index] == update_btb_tag);
    wire update_way =
        update_hit0 ? 1'b0 :
        update_hit1 ? 1'b1 :
        btb_lru[update_btb_index];
    wire update_btb_entry =
        (bp_update_kind_i != `BPKIND_INVALID) &&
        ((bp_update_kind_i != `BPKIND_BRANCH) ||
         bp_update_taken_i || update_hit0 || update_hit1);

    function automatic [1:0] bht_sat_update;
        input [1:0] old_ctr;
        input taken;
        begin
            if (taken) begin
                bht_sat_update =
                    (old_ctr == BHT_STRONG_T) ? old_ctr : (old_ctr + 2'b01);
            end else begin
                bht_sat_update =
                    (old_ctr == BHT_STRONG_NT) ? old_ctr : (old_ctr - 2'b01);
            end
        end
    endfunction

    integer init_i;
    initial begin
        for (init_i = 0; init_i < BHT_ENTRIES; init_i = init_i + 1) begin
            bht_ctr[init_i] = BHT_WEAK_T;
        end
        for (init_i = 0; init_i < BTB_SETS; init_i = init_i + 1) begin
            btb_lru[init_i] = 1'b0;
            btb_valid0[init_i] = 1'b0;
            btb_valid1[init_i] = 1'b0;
            btb_tag0[init_i] = {BTB_TAG_WIDTH{1'b0}};
            btb_tag1[init_i] = {BTB_TAG_WIDTH{1'b0}};
            btb_kind0[init_i] = `BPKIND_INVALID;
            btb_kind1[init_i] = `BPKIND_INVALID;
            btb_target0[init_i] = {`INST_ADDR_WIDTH{1'b0}};
            btb_target1[init_i] = {`INST_ADDR_WIDTH{1'b0}};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (init_i = 0; init_i < BTB_SETS; init_i = init_i + 1) begin
                btb_lru[init_i] <= 1'b0;
                btb_valid0[init_i] <= 1'b0;
                btb_valid1[init_i] <= 1'b0;
            end
        end else if (bp_update_valid_i) begin
            if (update_btb_entry) begin
                if (update_way) begin
                    btb_valid1[update_btb_index] <= 1'b1;
                end else begin
                    btb_valid0[update_btb_index] <= 1'b1;
                end
                btb_lru[update_btb_index] <= ~update_way;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n && bp_update_valid_i) begin
            if (bp_update_kind_i == `BPKIND_BRANCH) begin
                bht_ctr[update_bht_index] <=
                    bht_sat_update(bp_update_counter_i, bp_update_taken_i);
            end

            if (update_btb_entry) begin
                if (update_way) begin
                    btb_tag1[update_btb_index] <= update_btb_tag;
                    btb_kind1[update_btb_index] <= bp_update_kind_i;
                    btb_target1[update_btb_index] <= bp_update_target_i;
                end else begin
                    btb_tag0[update_btb_index] <= update_btb_tag;
                    btb_kind0[update_btb_index] <= bp_update_kind_i;
                    btb_target0[update_btb_index] <= bp_update_target_i;
                end
            end
        end
    end

endmodule
