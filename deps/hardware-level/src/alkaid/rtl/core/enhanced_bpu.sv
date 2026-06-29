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

module enhanced_bpu #(
    parameter bit ENABLE_C              = 1'b0,
    parameter int BPU_BTB_SETS          = 128,
    parameter int BPU_GSHARE_ENTRIES    = 256,
    parameter int BPU_GHR_BITS          = 2,
    parameter int BPU_ENH_RAS_DEPTH     = 2,
    parameter bit ENABLE_BPU_TAGE       = 1'b0,
    parameter int BPU_TAGE_ENTRIES      = 128,
    parameter int BPU_TAGE_TAG_WIDTH    = 7,
    parameter int BPU_TAGE_HIST0        = 4,
    parameter int BPU_TAGE_HIST1        = 8,
    parameter int BPU_TAGE_HIST2        = 12,
    parameter int BPU_TAGE_HIST3        = 16
) (
    input wire clk,
    input wire rst_n,

    input wire [`INST_ADDR_WIDTH-1:0] pc_i,
    input wire                        pc_valid_i,

    output wire                        branch_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,
    output wire                        pred_taken_o,
    output wire                        is_pred_branch_o,
    output wire                        is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [BPU_GHR_BITS-1:0]     pred_ghr_o,

    input wire                        update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_target_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_next_i,
    input wire [`BP_KIND_WIDTH-1:0]   update_kind_i,
    input wire                        real_taken_i,
    input wire [BPU_GHR_BITS-1:0]     update_ghr_i
);
    localparam int BTB_SETS_REQ = (BPU_BTB_SETS < 2) ? 2 : BPU_BTB_SETS;
    localparam int BTB_INDEX_WIDTH = $clog2(BTB_SETS_REQ);
    localparam int BTB_SETS = (1 << BTB_INDEX_WIDTH);
    localparam int PC_ALIGN_BITS = ENABLE_C ? 1 : 2;
    localparam int BTB_TAG_WIDTH = `INST_ADDR_WIDTH - BTB_INDEX_WIDTH - PC_ALIGN_BITS;
    localparam int BHT_REQ = (BPU_GSHARE_ENTRIES < 2) ? 2 : BPU_GSHARE_ENTRIES;
    localparam int BHT_INDEX_WIDTH = $clog2(BHT_REQ);
    localparam int BHT_ENTRIES = (1 << BHT_INDEX_WIDTH);
    localparam int GHR_WIDTH = (BPU_GHR_BITS < 1) ? 1 : BPU_GHR_BITS;
    localparam int TAGE_REQ = (BPU_TAGE_ENTRIES < 2) ? 2 : BPU_TAGE_ENTRIES;
    localparam int TAGE_INDEX_WIDTH = $clog2(TAGE_REQ);
    localparam int TAGE_ENTRIES = (1 << TAGE_INDEX_WIDTH);
    localparam int TAGE_TAG_WIDTH = (BPU_TAGE_TAG_WIDTH < 1) ? 1 : BPU_TAGE_TAG_WIDTH;
    localparam int RAS_DEPTH = (BPU_ENH_RAS_DEPTH < 1) ? 1 : BPU_ENH_RAS_DEPTH;
    localparam int RAS_INDEX_WIDTH = (RAS_DEPTH <= 1) ? 1 : $clog2(RAS_DEPTH);
    localparam int RAS_PTR_WIDTH = RAS_INDEX_WIDTH + 1;
    localparam [RAS_PTR_WIDTH-1:0] RAS_DEPTH_VALUE = RAS_DEPTH;
    localparam [RAS_INDEX_WIDTH-1:0] RAS_LAST_INDEX = RAS_DEPTH - 1;
    localparam bit RAS_ENABLED = (BPU_ENH_RAS_DEPTH > 0);
    localparam int BTB_TARGET_LSB = 0;
    localparam int BTB_KIND_LSB = BTB_TARGET_LSB + `INST_ADDR_WIDTH;
    localparam int BTB_TAG_LSB = BTB_KIND_LSB + `BP_KIND_WIDTH;
    localparam int BTB_ENTRY_WIDTH = BTB_TAG_WIDTH + `BP_KIND_WIDTH + `INST_ADDR_WIDTH;

    localparam logic [1:0] STRONG_NOT_TAKEN = 2'b00;
    localparam logic [1:0] WEAK_NOT_TAKEN   = 2'b01;
    localparam logic [1:0] WEAK_TAKEN       = 2'b10;
    localparam logic [1:0] STRONG_TAKEN     = 2'b11;

    reg btb_valid [0:BTB_SETS-1];
    (* ram_style = "distributed" *) reg [BTB_ENTRY_WIDTH-1:0] btb_entry [0:BTB_SETS-1];

    (* ram_style = "distributed" *) reg [1:0] bht [0:BHT_ENTRIES-1];
    reg [GHR_WIDTH-1:0] ghr;

    reg [`INST_ADDR_WIDTH-1:0] ras_stack [0:RAS_DEPTH-1];
    reg [RAS_PTR_WIDTH-1:0] ras_sp;

    initial begin : init_predictor_tables
        integer init_bht_i;
        integer init_btb_i;
        integer init_ras_i;

        ghr = {GHR_WIDTH{1'b0}};
        ras_sp = {RAS_PTR_WIDTH{1'b0}};
        for (init_bht_i = 0; init_bht_i < BHT_ENTRIES; init_bht_i = init_bht_i + 1) begin
            bht[init_bht_i] = WEAK_NOT_TAKEN;
        end
        for (init_btb_i = 0; init_btb_i < BTB_SETS; init_btb_i = init_btb_i + 1) begin
            btb_valid[init_btb_i] = 1'b0;
        end
        for (init_ras_i = 0; init_ras_i < RAS_DEPTH; init_ras_i = init_ras_i + 1) begin
            ras_stack[init_ras_i] = {`INST_ADDR_WIDTH{1'b0}};
        end
    end

    wire [BTB_INDEX_WIDTH-1:0] btb_idx =
        pc_i[BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
    wire [BTB_TAG_WIDTH-1:0] btb_pc_tag =
        pc_i[`INST_ADDR_WIDTH-1:BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] btb_hit_entry = btb_entry[btb_idx];
    wire [BTB_TAG_WIDTH-1:0] btb_hit_tag =
        btb_hit_entry[BTB_TAG_LSB +: BTB_TAG_WIDTH];
    wire btb_hit = btb_valid[btb_idx] && (btb_hit_tag == btb_pc_tag);
    wire [`BP_KIND_WIDTH-1:0] btb_hit_kind =
        btb_hit_entry[BTB_KIND_LSB +: `BP_KIND_WIDTH];
    wire [`INST_ADDR_WIDTH-1:0] btb_hit_target =
        btb_hit_entry[BTB_TARGET_LSB +: `INST_ADDR_WIDTH];

    function automatic [BHT_INDEX_WIDTH-1:0] fold_ghr_bht;
        input [GHR_WIDTH-1:0] hist;
        integer i;
        begin
            fold_ghr_bht = {BHT_INDEX_WIDTH{1'b0}};
            for (i = 0; i < GHR_WIDTH; i = i + 1) begin
                fold_ghr_bht[i % BHT_INDEX_WIDTH] =
                    fold_ghr_bht[i % BHT_INDEX_WIDTH] ^ hist[i];
            end
        end
    endfunction

    function automatic [BHT_INDEX_WIDTH-1:0] make_bht_index;
        input [`INST_ADDR_WIDTH-1:0] pc;
        input [GHR_WIDTH-1:0] hist;
        begin
            make_bht_index =
                pc[BHT_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
                fold_ghr_bht(hist);
        end
    endfunction

    function automatic [1:0] sat_update;
        input [1:0] old_ctr;
        input taken;
        begin
            if (taken) begin
                sat_update = (old_ctr == STRONG_TAKEN) ? old_ctr : (old_ctr + 2'b01);
            end else begin
                sat_update = (old_ctr == STRONG_NOT_TAKEN) ? old_ctr : (old_ctr - 2'b01);
            end
        end
    endfunction

    function automatic [GHR_WIDTH-1:0] shift_ghr;
        input [GHR_WIDTH-1:0] hist;
        input taken;
        integer i;
        begin
            shift_ghr = {GHR_WIDTH{1'b0}};
            shift_ghr[0] = taken;
            for (i = 1; i < GHR_WIDTH; i = i + 1) begin
                shift_ghr[i] = hist[i-1];
            end
        end
    endfunction

    wire [BHT_INDEX_WIDTH-1:0] bht_idx = make_bht_index(pc_i, ghr);
    wire [1:0] bht_ctr = bht[bht_idx];
    wire bht_pred_taken = bht_ctr[1];
    wire bht_weak = (bht_ctr == WEAK_NOT_TAKEN) || (bht_ctr == WEAK_TAKEN);
    wire btfn_pred_taken = btb_hit_target < pc_i;

    wire tage_pred_taken;

    generate
        if (ENABLE_BPU_TAGE) begin : gen_tage
            localparam int TAGE_CTR_LSB = 0;
            localparam int TAGE_USEFUL_LSB = TAGE_CTR_LSB + 2;
            localparam int TAGE_TAG_LSB = TAGE_USEFUL_LSB + 2;
            localparam int TAGE_ENTRY_WIDTH = TAGE_TAG_WIDTH + 4;

            reg tage_valid0 [0:TAGE_ENTRIES-1];
            reg tage_valid1 [0:TAGE_ENTRIES-1];
            reg tage_valid2 [0:TAGE_ENTRIES-1];
            reg tage_valid3 [0:TAGE_ENTRIES-1];
            (* ram_style = "distributed" *) reg [TAGE_ENTRY_WIDTH-1:0] tage_entry0 [0:TAGE_ENTRIES-1];
            (* ram_style = "distributed" *) reg [TAGE_ENTRY_WIDTH-1:0] tage_entry1 [0:TAGE_ENTRIES-1];
            (* ram_style = "distributed" *) reg [TAGE_ENTRY_WIDTH-1:0] tage_entry2 [0:TAGE_ENTRIES-1];
            (* ram_style = "distributed" *) reg [TAGE_ENTRY_WIDTH-1:0] tage_entry3 [0:TAGE_ENTRIES-1];

            function automatic [TAGE_ENTRY_WIDTH-1:0] pack_tage_entry;
                input [TAGE_TAG_WIDTH-1:0] tag;
                input [1:0] useful;
                input [1:0] ctr;
                begin
                    pack_tage_entry = {tag, useful, ctr};
                end
            endfunction

            function automatic [TAGE_TAG_WIDTH-1:0] tage_entry_tag;
                input [TAGE_ENTRY_WIDTH-1:0] entry;
                begin
                    tage_entry_tag = entry[TAGE_TAG_LSB +: TAGE_TAG_WIDTH];
                end
            endfunction

            function automatic [1:0] tage_entry_useful;
                input [TAGE_ENTRY_WIDTH-1:0] entry;
                begin
                    tage_entry_useful = entry[TAGE_USEFUL_LSB +: 2];
                end
            endfunction

            function automatic [1:0] tage_entry_ctr;
                input [TAGE_ENTRY_WIDTH-1:0] entry;
                begin
                    tage_entry_ctr = entry[TAGE_CTR_LSB +: 2];
                end
            endfunction

            function automatic [1:0] useful_inc;
                input [1:0] old_useful;
                begin
                    useful_inc = (old_useful == 2'b11) ? old_useful : (old_useful + 2'b01);
                end
            endfunction

            function automatic [TAGE_INDEX_WIDTH-1:0] fold_tage_idx;
                input [GHR_WIDTH-1:0] hist;
                input integer hist_len;
                integer i;
                begin
                    fold_tage_idx = {TAGE_INDEX_WIDTH{1'b0}};
                    for (i = 0; i < GHR_WIDTH; i = i + 1) begin
                        if (i < hist_len) begin
                            fold_tage_idx[i % TAGE_INDEX_WIDTH] =
                                fold_tage_idx[i % TAGE_INDEX_WIDTH] ^ hist[i];
                        end
                    end
                end
            endfunction

            function automatic [TAGE_TAG_WIDTH-1:0] fold_tage_tag;
                input [GHR_WIDTH-1:0] hist;
                input integer hist_len;
                integer i;
                begin
                    fold_tage_tag = {TAGE_TAG_WIDTH{1'b0}};
                    for (i = 0; i < GHR_WIDTH; i = i + 1) begin
                        if (i < hist_len) begin
                            fold_tage_tag[i % TAGE_TAG_WIDTH] =
                                fold_tage_tag[i % TAGE_TAG_WIDTH] ^ hist[i];
                        end
                    end
                end
            endfunction

            wire [TAGE_INDEX_WIDTH-1:0] pc_tage_idx =
                pc_i[TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] pc_tage_tag =
                pc_i[TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                     TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] tage_idx0 =
                pc_tage_idx ^ fold_tage_idx(ghr, BPU_TAGE_HIST0);
            wire [TAGE_INDEX_WIDTH-1:0] tage_idx1 =
                pc_tage_idx ^ fold_tage_idx(ghr, BPU_TAGE_HIST1);
            wire [TAGE_INDEX_WIDTH-1:0] tage_idx2 =
                pc_tage_idx ^ fold_tage_idx(ghr, BPU_TAGE_HIST2);
            wire [TAGE_INDEX_WIDTH-1:0] tage_idx3 =
                pc_tage_idx ^ fold_tage_idx(ghr, BPU_TAGE_HIST3);
            wire [TAGE_TAG_WIDTH-1:0] tage_tag0 =
                pc_tage_tag ^ fold_tage_tag(ghr, BPU_TAGE_HIST0);
            wire [TAGE_TAG_WIDTH-1:0] tage_tag1 =
                pc_tage_tag ^ fold_tage_tag(ghr, BPU_TAGE_HIST1);
            wire [TAGE_TAG_WIDTH-1:0] tage_tag2 =
                pc_tage_tag ^ fold_tage_tag(ghr, BPU_TAGE_HIST2);
            wire [TAGE_TAG_WIDTH-1:0] tage_tag3 =
                pc_tage_tag ^ fold_tage_tag(ghr, BPU_TAGE_HIST3);
            wire [TAGE_ENTRY_WIDTH-1:0] tage_pred_entry0 = tage_entry0[tage_idx0];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_pred_entry1 = tage_entry1[tage_idx1];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_pred_entry2 = tage_entry2[tage_idx2];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_pred_entry3 = tage_entry3[tage_idx3];
            wire [TAGE_TAG_WIDTH-1:0] tage_pred_tag0 = tage_entry_tag(tage_pred_entry0);
            wire [TAGE_TAG_WIDTH-1:0] tage_pred_tag1 = tage_entry_tag(tage_pred_entry1);
            wire [TAGE_TAG_WIDTH-1:0] tage_pred_tag2 = tage_entry_tag(tage_pred_entry2);
            wire [TAGE_TAG_WIDTH-1:0] tage_pred_tag3 = tage_entry_tag(tage_pred_entry3);
            wire [1:0] tage_pred_ctr0 = tage_entry_ctr(tage_pred_entry0);
            wire [1:0] tage_pred_ctr1 = tage_entry_ctr(tage_pred_entry1);
            wire [1:0] tage_pred_ctr2 = tage_entry_ctr(tage_pred_entry2);
            wire [1:0] tage_pred_ctr3 = tage_entry_ctr(tage_pred_entry3);
            wire [1:0] tage_pred_useful0 = tage_entry_useful(tage_pred_entry0);
            wire [1:0] tage_pred_useful1 = tage_entry_useful(tage_pred_entry1);
            wire [1:0] tage_pred_useful2 = tage_entry_useful(tage_pred_entry2);
            wire [1:0] tage_pred_useful3 = tage_entry_useful(tage_pred_entry3);
            wire hit0 = tage_valid0[tage_idx0] && (tage_pred_tag0 == tage_tag0);
            wire hit1 = tage_valid1[tage_idx1] && (tage_pred_tag1 == tage_tag1);
            wire hit2 = tage_valid2[tage_idx2] && (tage_pred_tag2 == tage_tag2);
            wire hit3 = tage_valid3[tage_idx3] && (tage_pred_tag3 == tage_tag3);
            wire provider_hit = hit0 || hit1 || hit2 || hit3;
            wire provider_pred =
                hit3 ? tage_pred_ctr3[1] :
                hit2 ? tage_pred_ctr2[1] :
                hit1 ? tage_pred_ctr1[1] :
                       tage_pred_ctr0[1];
            wire alt_pred =
                hit3 ? (hit2 ? tage_pred_ctr2[1] :
                        hit1 ? tage_pred_ctr1[1] :
                        hit0 ? tage_pred_ctr0[1] : bht_pred_taken) :
                hit2 ? (hit1 ? tage_pred_ctr1[1] :
                        hit0 ? tage_pred_ctr0[1] : bht_pred_taken) :
                hit1 ? (hit0 ? tage_pred_ctr0[1] : bht_pred_taken) :
                       bht_pred_taken;
            wire provider_weak =
                hit3 ? ((tage_pred_ctr3 == WEAK_NOT_TAKEN) ||
                        (tage_pred_ctr3 == WEAK_TAKEN)) :
                hit2 ? ((tage_pred_ctr2 == WEAK_NOT_TAKEN) ||
                        (tage_pred_ctr2 == WEAK_TAKEN)) :
                hit1 ? ((tage_pred_ctr1 == WEAK_NOT_TAKEN) ||
                        (tage_pred_ctr1 == WEAK_TAKEN)) :
                       ((tage_pred_ctr0 == WEAK_NOT_TAKEN) ||
                        (tage_pred_ctr0 == WEAK_TAKEN));
            wire provider_useful_zero =
                hit3 ? (tage_pred_useful3 == 2'b00) :
                hit2 ? (tage_pred_useful2 == 2'b00) :
                hit1 ? (tage_pred_useful1 == 2'b00) :
                       (tage_pred_useful0 == 2'b00);

            assign tage_pred_taken =
                provider_hit ?
                    ((provider_weak && provider_useful_zero) ? alt_pred : provider_pred) :
                    (bht_weak ? btfn_pred_taken : bht_pred_taken);

            wire [TAGE_INDEX_WIDTH-1:0] upd_base =
                update_pc_i[TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] upd_tag_base =
                update_pc_i[TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                            TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] upd_idx0 =
                upd_base ^ fold_tage_idx(update_ghr_i, BPU_TAGE_HIST0);
            wire [TAGE_INDEX_WIDTH-1:0] upd_idx1 =
                upd_base ^ fold_tage_idx(update_ghr_i, BPU_TAGE_HIST1);
            wire [TAGE_INDEX_WIDTH-1:0] upd_idx2 =
                upd_base ^ fold_tage_idx(update_ghr_i, BPU_TAGE_HIST2);
            wire [TAGE_INDEX_WIDTH-1:0] upd_idx3 =
                upd_base ^ fold_tage_idx(update_ghr_i, BPU_TAGE_HIST3);
            wire [TAGE_TAG_WIDTH-1:0] upd_tag0 =
                upd_tag_base ^ fold_tage_tag(update_ghr_i, BPU_TAGE_HIST0);
            wire [TAGE_TAG_WIDTH-1:0] upd_tag1 =
                upd_tag_base ^ fold_tage_tag(update_ghr_i, BPU_TAGE_HIST1);
            wire [TAGE_TAG_WIDTH-1:0] upd_tag2 =
                upd_tag_base ^ fold_tage_tag(update_ghr_i, BPU_TAGE_HIST2);
            wire [TAGE_TAG_WIDTH-1:0] upd_tag3 =
                upd_tag_base ^ fold_tage_tag(update_ghr_i, BPU_TAGE_HIST3);
            wire [TAGE_ENTRY_WIDTH-1:0] tage_upd_entry0 = tage_entry0[upd_idx0];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_upd_entry1 = tage_entry1[upd_idx1];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_upd_entry2 = tage_entry2[upd_idx2];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_upd_entry3 = tage_entry3[upd_idx3];
            wire [TAGE_TAG_WIDTH-1:0] tage_upd_tag0 = tage_entry_tag(tage_upd_entry0);
            wire [TAGE_TAG_WIDTH-1:0] tage_upd_tag1 = tage_entry_tag(tage_upd_entry1);
            wire [TAGE_TAG_WIDTH-1:0] tage_upd_tag2 = tage_entry_tag(tage_upd_entry2);
            wire [TAGE_TAG_WIDTH-1:0] tage_upd_tag3 = tage_entry_tag(tage_upd_entry3);
            wire [1:0] tage_upd_ctr0 = tage_entry_ctr(tage_upd_entry0);
            wire [1:0] tage_upd_ctr1 = tage_entry_ctr(tage_upd_entry1);
            wire [1:0] tage_upd_ctr2 = tage_entry_ctr(tage_upd_entry2);
            wire [1:0] tage_upd_ctr3 = tage_entry_ctr(tage_upd_entry3);
            wire [1:0] tage_upd_useful0 = tage_entry_useful(tage_upd_entry0);
            wire [1:0] tage_upd_useful1 = tage_entry_useful(tage_upd_entry1);
            wire [1:0] tage_upd_useful2 = tage_entry_useful(tage_upd_entry2);
            wire [1:0] tage_upd_useful3 = tage_entry_useful(tage_upd_entry3);
            wire upd_hit0 = tage_valid0[upd_idx0] && (tage_upd_tag0 == upd_tag0);
            wire upd_hit1 = tage_valid1[upd_idx1] && (tage_upd_tag1 == upd_tag1);
            wire upd_hit2 = tage_valid2[upd_idx2] && (tage_upd_tag2 == upd_tag2);
            wire upd_hit3 = tage_valid3[upd_idx3] && (tage_upd_tag3 == upd_tag3);
            wire upd_pred =
                upd_hit3 ? tage_upd_ctr3[1] :
                upd_hit2 ? tage_upd_ctr2[1] :
                upd_hit1 ? tage_upd_ctr1[1] :
                upd_hit0 ? tage_upd_ctr0[1] : bht[make_bht_index(update_pc_i, update_ghr_i)][1];
            wire tage_update = update_valid_i && (update_kind_i == `BPKIND_BRANCH);
            wire tage_miss = tage_update && (upd_pred != real_taken_i);
            wire alloc3 = tage_miss && !upd_hit3 &&
                          (!tage_valid3[upd_idx3] || (tage_upd_useful3 == 2'b00));
            wire alloc2 = tage_miss && !alloc3 && !upd_hit2 &&
                          (!tage_valid2[upd_idx2] || (tage_upd_useful2 == 2'b00));
            wire alloc1 = tage_miss && !alloc3 && !alloc2 && !upd_hit1 &&
                          (!tage_valid1[upd_idx1] || (tage_upd_useful1 == 2'b00));
            wire alloc0 = tage_miss && !alloc3 && !alloc2 && !alloc1 && !upd_hit0 &&
                          (!tage_valid0[upd_idx0] || (tage_upd_useful0 == 2'b00));

            initial begin : init_tage_tables
                integer init_tage_entry;

                for (init_tage_entry = 0; init_tage_entry < TAGE_ENTRIES; init_tage_entry = init_tage_entry + 1) begin
                    tage_valid0[init_tage_entry] = 1'b0;
                    tage_valid1[init_tage_entry] = 1'b0;
                    tage_valid2[init_tage_entry] = 1'b0;
                    tage_valid3[init_tage_entry] = 1'b0;
                    tage_entry0[init_tage_entry] =
                        pack_tage_entry({TAGE_TAG_WIDTH{1'b0}}, 2'b00, WEAK_NOT_TAKEN);
                    tage_entry1[init_tage_entry] =
                        pack_tage_entry({TAGE_TAG_WIDTH{1'b0}}, 2'b00, WEAK_NOT_TAKEN);
                    tage_entry2[init_tage_entry] =
                        pack_tage_entry({TAGE_TAG_WIDTH{1'b0}}, 2'b00, WEAK_NOT_TAKEN);
                    tage_entry3[init_tage_entry] =
                        pack_tage_entry({TAGE_TAG_WIDTH{1'b0}}, 2'b00, WEAK_NOT_TAKEN);
                end
            end

            integer tj;
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    for (tj = 0; tj < TAGE_ENTRIES; tj = tj + 1) begin
                        tage_valid0[tj] <= 1'b0;
                        tage_valid1[tj] <= 1'b0;
                        tage_valid2[tj] <= 1'b0;
                        tage_valid3[tj] <= 1'b0;
                    end
                end else begin
                    if (alloc3) begin
                        tage_valid3[upd_idx3] <= 1'b1;
                    end else if (alloc2) begin
                        tage_valid2[upd_idx2] <= 1'b1;
                    end else if (alloc1) begin
                        tage_valid1[upd_idx1] <= 1'b1;
                    end else if (alloc0) begin
                        tage_valid0[upd_idx0] <= 1'b1;
                    end
                end
            end

            reg tage_wr0;
            reg tage_wr1;
            reg tage_wr2;
            reg tage_wr3;
            reg [TAGE_ENTRY_WIDTH-1:0] tage_wr_entry0;
            reg [TAGE_ENTRY_WIDTH-1:0] tage_wr_entry1;
            reg [TAGE_ENTRY_WIDTH-1:0] tage_wr_entry2;
            reg [TAGE_ENTRY_WIDTH-1:0] tage_wr_entry3;

            always_comb begin
                tage_wr0 = 1'b0;
                tage_wr1 = 1'b0;
                tage_wr2 = 1'b0;
                tage_wr3 = 1'b0;
                tage_wr_entry0 = tage_upd_entry0;
                tage_wr_entry1 = tage_upd_entry1;
                tage_wr_entry2 = tage_upd_entry2;
                tage_wr_entry3 = tage_upd_entry3;

                if (tage_update) begin
                    if (upd_hit3) begin
                        tage_wr3 = 1'b1;
                        tage_wr_entry3 = pack_tage_entry(
                            tage_upd_tag3,
                            (!tage_miss && (upd_pred == real_taken_i)) ?
                                useful_inc(tage_upd_useful3) : tage_upd_useful3,
                            sat_update(tage_upd_ctr3, real_taken_i));
                    end else if (upd_hit2) begin
                        tage_wr2 = 1'b1;
                        tage_wr_entry2 = pack_tage_entry(
                            tage_upd_tag2,
                            (!tage_miss && (upd_pred == real_taken_i)) ?
                                useful_inc(tage_upd_useful2) : tage_upd_useful2,
                            sat_update(tage_upd_ctr2, real_taken_i));
                    end else if (upd_hit1) begin
                        tage_wr1 = 1'b1;
                        tage_wr_entry1 = pack_tage_entry(
                            tage_upd_tag1,
                            (!tage_miss && (upd_pred == real_taken_i)) ?
                                useful_inc(tage_upd_useful1) : tage_upd_useful1,
                            sat_update(tage_upd_ctr1, real_taken_i));
                    end else if (upd_hit0) begin
                        tage_wr0 = 1'b1;
                        tage_wr_entry0 = pack_tage_entry(
                            tage_upd_tag0,
                            (!tage_miss && (upd_pred == real_taken_i)) ?
                                useful_inc(tage_upd_useful0) : tage_upd_useful0,
                            sat_update(tage_upd_ctr0, real_taken_i));
                    end

                    if (alloc3) begin
                        tage_wr3 = 1'b1;
                        tage_wr_entry3 = pack_tage_entry(
                            upd_tag3, 2'b00, real_taken_i ? WEAK_TAKEN : WEAK_NOT_TAKEN);
                    end else if (alloc2) begin
                        tage_wr2 = 1'b1;
                        tage_wr_entry2 = pack_tage_entry(
                            upd_tag2, 2'b00, real_taken_i ? WEAK_TAKEN : WEAK_NOT_TAKEN);
                    end else if (alloc1) begin
                        tage_wr1 = 1'b1;
                        tage_wr_entry1 = pack_tage_entry(
                            upd_tag1, 2'b00, real_taken_i ? WEAK_TAKEN : WEAK_NOT_TAKEN);
                    end else if (alloc0) begin
                        tage_wr0 = 1'b1;
                        tage_wr_entry0 = pack_tage_entry(
                            upd_tag0, 2'b00, real_taken_i ? WEAK_TAKEN : WEAK_NOT_TAKEN);
                    end
                end
            end

            always_ff @(posedge clk) begin
                if (tage_wr0) begin
                    tage_entry0[upd_idx0] <= tage_wr_entry0;
                end
                if (tage_wr1) begin
                    tage_entry1[upd_idx1] <= tage_wr_entry1;
                end
                if (tage_wr2) begin
                    tage_entry2[upd_idx2] <= tage_wr_entry2;
                end
                if (tage_wr3) begin
                    tage_entry3[upd_idx3] <= tage_wr_entry3;
                end
            end
        end else begin : gen_no_tage
            assign tage_pred_taken = bht_weak ? btfn_pred_taken : bht_pred_taken;
        end
    endgenerate

    wire branch_dir_pred = ENABLE_BPU_TAGE ? tage_pred_taken :
                           (bht_weak ? btfn_pred_taken : bht_pred_taken);
    wire ras_nonempty = RAS_ENABLED && |ras_sp;
    wire [RAS_PTR_WIDTH-1:0] ras_top_ptr =
        ras_sp - {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
    wire [RAS_INDEX_WIDTH-1:0] ras_top_index =
        ras_nonempty ? ras_top_ptr[RAS_INDEX_WIDTH-1:0] :
                       {RAS_INDEX_WIDTH{1'b0}};
    wire [`INST_ADDR_WIDTH-1:0] ras_target =
        ras_nonempty ? ras_stack[ras_top_index] : btb_hit_target;

    reg predict_taken;
    reg predict_branch;
    reg predict_jalr;
    reg [`INST_ADDR_WIDTH-1:0] predict_target;

    always_comb begin
        predict_taken = 1'b0;
        predict_branch = 1'b0;
        predict_jalr = 1'b0;
        predict_target = pc_i + `INST_ADDR_WIDTH'd4;

        if (btb_hit) begin
            unique case (btb_hit_kind)
                `BPKIND_BRANCH: begin
                    predict_taken = branch_dir_pred;
                    predict_branch = branch_dir_pred;
                    predict_target = branch_dir_pred ? btb_hit_target :
                                      (pc_i + `INST_ADDR_WIDTH'd4);
                end
                `BPKIND_JAL,
                `BPKIND_CALL: begin
                    predict_taken = 1'b1;
                    predict_target = btb_hit_target;
                end
                `BPKIND_RET: begin
                    predict_taken = 1'b1;
                    predict_jalr = 1'b1;
                    predict_target = ras_target;
                end
                `BPKIND_INDIRECT,
                `BPKIND_ICALL: begin
                    predict_taken = 1'b1;
                    predict_jalr = 1'b1;
                    predict_target = btb_hit_target;
                end
                default: begin
                end
            endcase
        end
    end

    assign branch_taken_o = pc_valid_i && predict_taken;
    assign branch_addr_o = predict_target;
    assign pred_taken_o = pc_valid_i && predict_taken;
    assign is_pred_branch_o = pc_valid_i && predict_branch;
    assign is_pred_jalr_o = pc_valid_i && predict_jalr;
    assign pred_target_o = predict_target;
    assign pred_ghr_o = ghr;

    wire [BTB_INDEX_WIDTH-1:0] update_btb_idx =
        update_pc_i[BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
    wire [BTB_TAG_WIDTH-1:0] update_btb_tag =
        update_pc_i[`INST_ADDR_WIDTH-1:BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] update_btb_entry =
        {update_btb_tag, update_kind_i, update_target_i};
    wire [BHT_INDEX_WIDTH-1:0] update_bht_idx =
        make_bht_index(update_pc_i, update_ghr_i);
    wire update_is_branch = update_valid_i && (update_kind_i == `BPKIND_BRANCH);
    wire update_is_control = update_valid_i && (update_kind_i != `BPKIND_INVALID);

    always_ff @(posedge clk) begin
        if (update_is_branch) begin
            bht[update_bht_idx] <= sat_update(bht[update_bht_idx], real_taken_i);
        end

        if (update_valid_i && (update_kind_i != `BPKIND_INVALID)) begin
            btb_entry[update_btb_idx] <= update_btb_entry;
        end
    end

    integer btb_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ghr <= {GHR_WIDTH{1'b0}};
            ras_sp <= {RAS_PTR_WIDTH{1'b0}};
            for (btb_i = 0; btb_i < BTB_SETS; btb_i = btb_i + 1) begin
                btb_valid[btb_i] <= 1'b0;
            end
        end else begin
            if (update_is_control) begin
                ghr <= shift_ghr(ghr, real_taken_i);
            end

            if (update_valid_i) begin
                if (update_kind_i == `BPKIND_INVALID) begin
                    btb_valid[update_btb_idx] <= 1'b0;
                end else begin
                    btb_valid[update_btb_idx] <= 1'b1;
                end
            end

            if (RAS_ENABLED && update_valid_i &&
                ((update_kind_i == `BPKIND_CALL) ||
                 (update_kind_i == `BPKIND_ICALL))) begin
                ras_stack[ras_sp[RAS_INDEX_WIDTH-1:0]] <=
                    update_next_i;
                if (ras_sp < RAS_DEPTH_VALUE) begin
                    ras_sp <= ras_sp + {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
                end
            end else if (RAS_ENABLED && update_valid_i && (update_kind_i == `BPKIND_RET)) begin
                if (ras_sp != {RAS_PTR_WIDTH{1'b0}}) begin
                    ras_sp <= ras_sp - {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
                end
            end
        end
    end
endmodule
