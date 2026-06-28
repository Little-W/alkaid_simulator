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

// PC-only branch predictor.
// Prediction is made from PC-indexed BTB/BHT state; instruction bits are kept
// only for interface compatibility with the existing IFU.
module sbpu (
    input wire clk,
    input wire rst_n,

    input wire [`INST_DATA_WIDTH-1:0] inst_i,
    input wire                        inst_valid_i,
    input wire                        inst_len_2_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,
    input wire                        any_stall_i,

    input wire                        bp_update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] bp_update_target_i,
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
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o
);
    localparam int BTB_SETS = 64;
    localparam int BTB_WAYS = 2;
    localparam int BTB_INDEX_WIDTH = 6;
    localparam int BTB_TAG_WIDTH = `INST_ADDR_WIDTH - 2 - BTB_INDEX_WIDTH;
    localparam int BHT_ENTRIES = 256;
    localparam int BHT_INDEX_WIDTH = 8;

    localparam [1:0] BHT_STRONG_NT = 2'b00;
    localparam [1:0] BHT_WEAK_NT   = 2'b01;
    localparam [1:0] BHT_WEAK_T    = 2'b10;
    localparam [1:0] BHT_STRONG_T  = 2'b11;

    (* ram_style = "distributed" *) reg btb_valid [0:BTB_WAYS-1][0:BTB_SETS-1];
    reg [BTB_TAG_WIDTH-1:0] btb_tag [0:BTB_WAYS-1][0:BTB_SETS-1];
    reg [`BP_KIND_WIDTH-1:0] btb_kind [0:BTB_WAYS-1][0:BTB_SETS-1];
    reg [`INST_ADDR_WIDTH-1:0] btb_target [0:BTB_WAYS-1][0:BTB_SETS-1];
    reg btb_lru [0:BTB_SETS-1];

    (* ram_style = "distributed" *) reg [1:0] bht_ctr [0:BHT_ENTRIES-1];

    wire [BTB_INDEX_WIDTH-1:0] pred_btb_index = pc_i[2+:BTB_INDEX_WIDTH];
    wire [BTB_TAG_WIDTH-1:0] pred_btb_tag =
        pc_i[2+BTB_INDEX_WIDTH+:BTB_TAG_WIDTH];
    wire [BHT_INDEX_WIDTH-1:0] pred_bht_index =
        pc_i[2+:BHT_INDEX_WIDTH] ^ pc_i[11+:BHT_INDEX_WIDTH];

    wire pred_hit0 =
        btb_valid[0][pred_btb_index] &&
        (btb_tag[0][pred_btb_index] == pred_btb_tag);
    wire pred_hit1 =
        btb_valid[1][pred_btb_index] &&
        (btb_tag[1][pred_btb_index] == pred_btb_tag);
    wire pred_hit = pred_hit0 || pred_hit1;
    wire pred_way = pred_hit0 ? 1'b0 : 1'b1;

    wire [`BP_KIND_WIDTH-1:0] pred_kind =
        pred_way ? btb_kind[1][pred_btb_index] :
                   btb_kind[0][pred_btb_index];
    wire [`INST_ADDR_WIDTH-1:0] pred_target =
        pred_way ? btb_target[1][pred_btb_index] :
                   btb_target[0][pred_btb_index];
    wire [1:0] pred_bht_ctr = bht_ctr[pred_bht_index];
    wire pred_bht_weak =
        (pred_bht_ctr == BHT_WEAK_NT) || (pred_bht_ctr == BHT_WEAK_T);
    wire pred_btfn_taken = (pred_target < pc_i);
    wire pred_dir_taken = pred_bht_weak ? pred_btfn_taken : pred_bht_ctr[1];

    wire pred_is_branch = pred_hit && (pred_kind == `BPKIND_BRANCH);
    wire pred_is_indirect = pred_hit && (pred_kind == `BPKIND_INDIRECT);
    wire pred_uncond = pred_hit &&
                       ((pred_kind == `BPKIND_JAL) || pred_is_indirect);
    wire pred_taken = pred_uncond || (pred_is_branch && pred_dir_taken);
    wire pred_enable = inst_valid_i && !any_stall_i;

    assign branch_taken_o = pred_enable && pred_taken;
    assign branch_addr_o = pred_target;
    assign is_pred_branch_o =
        branch_taken_o && ((pred_kind == `BPKIND_BRANCH) ||
                           (pred_kind == `BPKIND_JAL));
    assign is_pred_jalr_o = branch_taken_o && pred_is_indirect;
    assign pred_target_o = pred_target;

    wire [BTB_INDEX_WIDTH-1:0] update_btb_index =
        bp_update_pc_i[2+:BTB_INDEX_WIDTH];
    wire [BTB_TAG_WIDTH-1:0] update_btb_tag =
        bp_update_pc_i[2+BTB_INDEX_WIDTH+:BTB_TAG_WIDTH];
    wire [BHT_INDEX_WIDTH-1:0] update_bht_index =
        bp_update_pc_i[2+:BHT_INDEX_WIDTH] ^
        bp_update_pc_i[11+:BHT_INDEX_WIDTH];

    wire update_hit0 =
        btb_valid[0][update_btb_index] &&
        (btb_tag[0][update_btb_index] == update_btb_tag);
    wire update_hit1 =
        btb_valid[1][update_btb_index] &&
        (btb_tag[1][update_btb_index] == update_btb_tag);
    wire update_way =
        update_hit0 ? 1'b0 :
        update_hit1 ? 1'b1 :
        btb_lru[update_btb_index];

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
    integer init_w;
    initial begin
        for (init_i = 0; init_i < BHT_ENTRIES; init_i = init_i + 1) begin
            bht_ctr[init_i] = BHT_WEAK_T;
        end
        for (init_i = 0; init_i < BTB_SETS; init_i = init_i + 1) begin
            btb_lru[init_i] = 1'b0;
            for (init_w = 0; init_w < BTB_WAYS; init_w = init_w + 1) begin
                btb_valid[init_w][init_i] = 1'b0;
                btb_tag[init_w][init_i] = {BTB_TAG_WIDTH{1'b0}};
                btb_kind[init_w][init_i] = `BPKIND_INVALID;
                btb_target[init_w][init_i] = {`INST_ADDR_WIDTH{1'b0}};
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (init_i = 0; init_i < BHT_ENTRIES; init_i = init_i + 1) begin
                bht_ctr[init_i] <= BHT_WEAK_T;
            end
            for (init_i = 0; init_i < BTB_SETS; init_i = init_i + 1) begin
                btb_lru[init_i] <= 1'b0;
                for (init_w = 0; init_w < BTB_WAYS; init_w = init_w + 1) begin
                    btb_valid[init_w][init_i] <= 1'b0;
                    btb_tag[init_w][init_i] <= {BTB_TAG_WIDTH{1'b0}};
                    btb_kind[init_w][init_i] <= `BPKIND_INVALID;
                    btb_target[init_w][init_i] <= {`INST_ADDR_WIDTH{1'b0}};
                end
            end
        end else if (bp_update_valid_i) begin
            if (bp_update_kind_i == `BPKIND_BRANCH) begin
                bht_ctr[update_bht_index] <=
                    bht_sat_update(bht_ctr[update_bht_index], bp_update_taken_i);
            end

            if (bp_update_kind_i != `BPKIND_INVALID) begin
                btb_valid[update_way][update_btb_index] <= 1'b1;
                btb_tag[update_way][update_btb_index] <= update_btb_tag;
                btb_kind[update_way][update_btb_index] <= bp_update_kind_i;
                btb_target[update_way][update_btb_index] <= bp_update_target_i;
                btb_lru[update_btb_index] <= ~update_way;
            end
        end
    end

endmodule
