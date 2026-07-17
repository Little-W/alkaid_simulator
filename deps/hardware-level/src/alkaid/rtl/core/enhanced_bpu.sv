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

// One TAGE table maps to a simple dual-port distributed RAM.  The primary
// asynchronous read shares its address with the sole synchronous write port;
// the independent prediction address uses the second asynchronous read port.
module enhanced_bpu_tage_lutram #(
    parameter int ENTRY_WIDTH = 12,
    parameter int INDEX_WIDTH = 7,
    parameter int ENTRY_COUNT = 128
) (
    input wire clk,
    input wire init_done_i,
    input wire [INDEX_WIDTH-1:0] init_idx_i,
    input wire [INDEX_WIDTH-1:0] pred_idx_i,
    input wire [INDEX_WIDTH-1:0] update_idx_i,
    input wire write_enable_i,
    input wire [ENTRY_WIDTH-1:0] write_entry_i,
    output wire [ENTRY_WIDTH-1:0] pred_entry_o,
    output wire [ENTRY_WIDTH-1:0] update_entry_o
);
    // During the initialization sweep, update processing is disabled by the
    // parent.  Reusing that read/write address for init keeps this block at
    // exactly two addresses, matching the RAM128X1D SPO/DPO port template.
    wire [INDEX_WIDTH-1:0] write_idx =
        init_done_i ? update_idx_i : init_idx_i;
    wire write_enable = !init_done_i || write_enable_i;
    wire [ENTRY_WIDTH-1:0] write_entry =
        init_done_i ? write_entry_i : {ENTRY_WIDTH{1'b0}};

    (* ram_style = "distributed" *)
    reg [ENTRY_WIDTH-1:0] entry_mem [0:ENTRY_COUNT-1];

    assign update_entry_o = entry_mem[write_idx];
    assign pred_entry_o = entry_mem[pred_idx_i];

    always_ff @(posedge clk) begin
        if (write_enable) begin
            entry_mem[write_idx] <= write_entry;
        end
    end
endmodule

module enhanced_bpu #(
    parameter bit ENABLE_C              = 1'b0,
    parameter int BPU_BTB_SETS          = 128,
    parameter int BPU_GSHARE_ENTRIES    = 256,
    parameter int BPU_GHR_BITS          = 2,
    parameter bit ENABLE_BPU_LOOP_PRED  = 1'b1,
    parameter int BPU_LOOP_ENTRIES      = 8,
    parameter int BPU_LOOP_TAG_WIDTH    = 10,
    parameter int BPU_LOOP_COUNT_WIDTH  = 5,
    parameter int BPU_ENH_RAS_DEPTH     = 2,
    parameter bit ENABLE_BPU_TAGE       = 1'b0,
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

    input wire [`INST_ADDR_WIDTH-1:0] pc_i,
    input wire                        pc_valid_i,

    output wire                        branch_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,
    output wire                        pred_taken_o,
    output wire                        is_pred_branch_o,
    output wire                        is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [BPU_GHR_BITS-1:0]     pred_ghr_o,

    // The non-compressed IFU predicts at AXI request time.  Keep the wide
    // prediction payload beside the predictor and let the AXI request/data
    // FIFOs communicate only their two-entry slot indices and handshakes.
    // This preserves the original request/response association without a
    // pc -> predictor -> AXI metadata-RAM write path across the IFU.
    input wire                         fetch_meta_addr_push_i,
    input wire                         fetch_meta_addr_push_ptr_i,
    input wire                         fetch_meta_addr_rd_ptr_i,
    input wire                         fetch_meta_inst_push_i,
    input wire                         fetch_meta_inst_wr_ptr_i,
    input wire                         fetch_meta_inst_rd_ptr_i,
    input wire                         fetch_meta_inst_empty_i,
    output wire                        fetch_pred_taken_o,
    output wire                        fetch_is_pred_branch_o,
    output wire                        fetch_is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] fetch_pred_target_o,
    output wire [BPU_GHR_BITS-1:0]     fetch_pred_ghr_o,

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
    localparam [BTB_INDEX_WIDTH-1:0] BTB_LAST_INDEX = BTB_SETS - 1;
    localparam int PC_ALIGN_BITS = ENABLE_C ? 1 : 2;
    localparam int BTB_TAG_WIDTH = `INST_ADDR_WIDTH - BTB_INDEX_WIDTH - PC_ALIGN_BITS;
    localparam int BHT_REQ = (BPU_GSHARE_ENTRIES < 2) ? 2 : BPU_GSHARE_ENTRIES;
    localparam int BHT_INDEX_WIDTH = $clog2(BHT_REQ);
    localparam int BHT_ENTRIES = (1 << BHT_INDEX_WIDTH);
    localparam [BHT_INDEX_WIDTH-1:0] BHT_LAST_INDEX = BHT_ENTRIES - 1;
    localparam int GHR_WIDTH = (BPU_GHR_BITS < 1) ? 1 : BPU_GHR_BITS;
    localparam bit ENABLE_LOOP_PRED = ENABLE_BPU_LOOP_PRED;
    localparam int LOOP_REQUESTED_ENTRIES =
        (BPU_LOOP_ENTRIES < 2) ? 2 : BPU_LOOP_ENTRIES;
    localparam int LOOP_INDEX_WIDTH = $clog2(LOOP_REQUESTED_ENTRIES);
    localparam int LOOP_ENTRIES = (1 << LOOP_INDEX_WIDTH);
    localparam int LOOP_TAG_WIDTH =
        (BPU_LOOP_TAG_WIDTH < 1) ? 1 : BPU_LOOP_TAG_WIDTH;
    localparam int LOOP_COUNT_WIDTH =
        (BPU_LOOP_COUNT_WIDTH < 1) ? 1 : BPU_LOOP_COUNT_WIDTH;
    localparam int LOOP_TAG_LSB = PC_ALIGN_BITS + LOOP_INDEX_WIDTH;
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
    localparam int BTB_VALID_LSB = BTB_TAG_LSB + BTB_TAG_WIDTH;
    localparam int BTB_ENTRY_WIDTH = BTB_VALID_LSB + 1;

    localparam logic [1:0] STRONG_NOT_TAKEN = 2'b00;
    localparam logic [1:0] WEAK_NOT_TAKEN   = 2'b01;
    localparam logic [1:0] WEAK_TAKEN       = 2'b10;
    localparam logic [1:0] STRONG_TAKEN     = 2'b11;

    // Keep valid in the same asynchronous-read memory as the payload.  A
    // separate resettable valid vector turns a variable-index read into a
    // wide FF mux tree instead of a distributed-RAM output.
    (* ram_style = "distributed" *) reg [BTB_ENTRY_WIDTH-1:0] btb_entry [0:BTB_SETS-1];
    reg btb_init_done;
    reg [BTB_INDEX_WIDTH-1:0] btb_init_idx;

    (* ram_style = "distributed" *) reg [1:0] bht [0:BHT_ENTRIES-1];
    reg bht_init_done;
    reg [BHT_INDEX_WIDTH-1:0] bht_init_idx;
    reg [GHR_WIDTH-1:0] ghr;
    reg loop_valid [0:LOOP_ENTRIES-1];
    reg [LOOP_TAG_WIDTH-1:0] loop_tag [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_trip [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_iter [0:LOOP_ENTRIES-1];
    reg [1:0] loop_conf [0:LOOP_ENTRIES-1];

    reg [`INST_ADDR_WIDTH-1:0] ras_stack [0:RAS_DEPTH-1];
    reg [RAS_PTR_WIDTH-1:0] ras_sp;

    wire [BTB_INDEX_WIDTH-1:0] btb_idx =
        pc_i[BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
    wire [BTB_TAG_WIDTH-1:0] btb_pc_tag =
        pc_i[`INST_ADDR_WIDTH-1:BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] btb_hit_entry = btb_entry[btb_idx];
    wire [BTB_TAG_WIDTH-1:0] btb_hit_tag =
        btb_hit_entry[BTB_TAG_LSB +: BTB_TAG_WIDTH];
    wire btb_hit_valid = btb_hit_entry[BTB_VALID_LSB];
    wire btb_hit = btb_init_done && btb_hit_valid && (btb_hit_tag == btb_pc_tag);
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
    wire [1:0] bht_ctr_raw = bht[bht_idx];
    wire [1:0] bht_ctr = bht_init_done ? bht_ctr_raw : WEAK_NOT_TAKEN;
    wire bht_pred_taken = bht_ctr[1];
    wire bht_weak = (bht_ctr == WEAK_NOT_TAKEN) || (bht_ctr == WEAK_TAKEN);
    wire btfn_pred_taken = btb_hit_target < pc_i;
    wire [LOOP_INDEX_WIDTH-1:0] loop_pred_index =
        pc_i[PC_ALIGN_BITS+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] loop_pred_tag =
        pc_i[LOOP_TAG_LSB+:LOOP_TAG_WIDTH];
    wire loop_pred_hit =
        ENABLE_LOOP_PRED &&
        btb_hit &&
        (btb_hit_kind == `BPKIND_BRANCH) &&
        (btb_hit_target < pc_i) &&
        loop_valid[loop_pred_index] &&
        (loop_tag[loop_pred_index] == loop_pred_tag);
    wire loop_pred_ready =
        loop_pred_hit &&
        loop_conf[loop_pred_index][1] &&
        (loop_trip[loop_pred_index] != {LOOP_COUNT_WIDTH{1'b0}});
    wire loop_pred_last_iter =
        loop_iter[loop_pred_index] ==
        (loop_trip[loop_pred_index] - {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire loop_pred_taken = !loop_pred_last_iter;

    wire tage_pred_taken;

    generate
        if (ENABLE_BPU_TAGE) begin : gen_tage
            localparam int TAGE_CTR_LSB = 0;
            localparam int TAGE_USEFUL_LSB = TAGE_CTR_LSB + 2;
            localparam int TAGE_TAG_LSB = TAGE_USEFUL_LSB + 2;
            localparam int TAGE_VALID_LSB = TAGE_TAG_LSB + TAGE_TAG_WIDTH;
            localparam int TAGE_ENTRY_WIDTH = TAGE_VALID_LSB + 1;
            localparam int TAGE_TABLE_COUNT =
                (BPU_TAGE_TABLES < 2) ? 2 :
                ((BPU_TAGE_TABLES > 4) ? 4 : BPU_TAGE_TABLES);
            localparam [TAGE_INDEX_WIDTH-1:0] TAGE_LAST_INDEX = TAGE_ENTRIES - 1;

            reg tage_init_done;
            reg [TAGE_INDEX_WIDTH-1:0] tage_init_idx;

            function automatic [TAGE_ENTRY_WIDTH-1:0] pack_tage_entry;
                input valid;
                input [TAGE_TAG_WIDTH-1:0] tag;
                input [1:0] useful;
                input [1:0] ctr;
                begin
                    pack_tage_entry = {valid, tag, useful, ctr};
                end
            endfunction

            function automatic tage_entry_valid;
                input [TAGE_ENTRY_WIDTH-1:0] entry;
                begin
                    tage_entry_valid = entry[TAGE_VALID_LSB];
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

            function automatic integer tage_hist_len;
                input integer table_id;
                begin
                    case (table_id)
                        0: tage_hist_len = BPU_TAGE_HIST0;
                        1: tage_hist_len = BPU_TAGE_HIST1;
                        2: tage_hist_len = BPU_TAGE_HIST2;
                        default: tage_hist_len = BPU_TAGE_HIST3;
                    endcase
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
            wire [TAGE_INDEX_WIDTH-1:0] tage_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] tage_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_pred_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] tage_pred_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_pred_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_pred_useful [0:TAGE_TABLE_COUNT-1];
            wire tage_pred_valid [0:TAGE_TABLE_COUNT-1];
            wire hit [0:TAGE_TABLE_COUNT-1];

            genvar pred_t;
            for (pred_t = 0; pred_t < TAGE_TABLE_COUNT; pred_t = pred_t + 1) begin : gen_tage_pred_read
                assign tage_idx[pred_t] =
                    pc_tage_idx ^ fold_tage_idx(ghr, tage_hist_len(pred_t));
                assign tage_tag[pred_t] =
                    pc_tage_tag ^ fold_tage_tag(ghr, tage_hist_len(pred_t));
                assign tage_pred_tag[pred_t] = tage_entry_tag(tage_pred_entry[pred_t]);
                assign tage_pred_ctr[pred_t] = tage_entry_ctr(tage_pred_entry[pred_t]);
                assign tage_pred_useful[pred_t] = tage_entry_useful(tage_pred_entry[pred_t]);
                assign tage_pred_valid[pred_t] = tage_entry_valid(tage_pred_entry[pred_t]);
                assign hit[pred_t] =
                    tage_init_done && tage_pred_valid[pred_t] &&
                    (tage_pred_tag[pred_t] == tage_tag[pred_t]);
            end

            reg provider_hit;
            reg provider_pred;
            reg alt_pred;
            reg provider_weak;
            reg provider_useful_zero;
            integer pred_i;

            always_comb begin
                provider_hit = 1'b0;
                provider_pred = bht_pred_taken;
                alt_pred = bht_pred_taken;
                provider_weak = 1'b0;
                provider_useful_zero = 1'b0;

                for (pred_i = 0; pred_i < TAGE_TABLE_COUNT; pred_i = pred_i + 1) begin
                    if (hit[pred_i]) begin
                        alt_pred = provider_hit ? provider_pred : bht_pred_taken;
                        provider_hit = 1'b1;
                        provider_pred = tage_pred_ctr[pred_i][1];
                        provider_weak =
                            (tage_pred_ctr[pred_i] == WEAK_NOT_TAKEN) ||
                            (tage_pred_ctr[pred_i] == WEAK_TAKEN);
                        provider_useful_zero = (tage_pred_useful[pred_i] == 2'b00);
                    end
                end
            end

            assign tage_pred_taken =
                provider_hit ?
                    ((provider_weak && provider_useful_zero) ? alt_pred : provider_pred) :
                    (bht_weak ? btfn_pred_taken : bht_pred_taken);

            wire [TAGE_INDEX_WIDTH-1:0] upd_base =
                update_pc_i[TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] upd_tag_base =
                update_pc_i[TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                            TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] upd_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] upd_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_upd_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] tage_upd_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_upd_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_upd_useful [0:TAGE_TABLE_COUNT-1];
            wire tage_upd_valid [0:TAGE_TABLE_COUNT-1];
            wire upd_hit [0:TAGE_TABLE_COUNT-1];

            genvar upd_t;
            for (upd_t = 0; upd_t < TAGE_TABLE_COUNT; upd_t = upd_t + 1) begin : gen_tage_update_read
                assign upd_idx[upd_t] =
                    upd_base ^ fold_tage_idx(update_ghr_i, tage_hist_len(upd_t));
                assign upd_tag[upd_t] =
                    upd_tag_base ^ fold_tage_tag(update_ghr_i, tage_hist_len(upd_t));
                assign tage_upd_tag[upd_t] = tage_entry_tag(tage_upd_entry[upd_t]);
                assign tage_upd_ctr[upd_t] = tage_entry_ctr(tage_upd_entry[upd_t]);
                assign tage_upd_useful[upd_t] = tage_entry_useful(tage_upd_entry[upd_t]);
                assign tage_upd_valid[upd_t] = tage_entry_valid(tage_upd_entry[upd_t]);
                assign upd_hit[upd_t] =
                    tage_init_done && tage_upd_valid[upd_t] &&
                    (tage_upd_tag[upd_t] == upd_tag[upd_t]);
            end

            reg upd_pred;
            integer upd_i;

            always_comb begin
                upd_pred =
                    bht_init_done ?
                    bht[make_bht_index(update_pc_i, update_ghr_i)][1] :
                    1'b0;
                for (upd_i = 0; upd_i < TAGE_TABLE_COUNT; upd_i = upd_i + 1) begin
                    if (upd_hit[upd_i]) begin
                        upd_pred = tage_upd_ctr[upd_i][1];
                    end
                end
            end

            wire tage_update =
                tage_init_done && update_valid_i && (update_kind_i == `BPKIND_BRANCH);
            wire tage_miss = tage_update && (upd_pred != real_taken_i);
            reg alloc [0:TAGE_TABLE_COUNT-1];
            reg tage_wr [0:TAGE_TABLE_COUNT-1];
            reg [TAGE_ENTRY_WIDTH-1:0] tage_wr_entry [0:TAGE_TABLE_COUNT-1];
            reg alloc_done;
            integer alloc_i;
            integer alloc_idx;

            genvar table_t;
            for (table_t = 0; table_t < TAGE_TABLE_COUNT; table_t = table_t + 1) begin : gen_tage_table
                enhanced_bpu_tage_lutram #(
                    .ENTRY_WIDTH (TAGE_ENTRY_WIDTH),
                    .INDEX_WIDTH (TAGE_INDEX_WIDTH),
                    .ENTRY_COUNT (TAGE_ENTRIES)
                ) u_tage_lutram (
                    .clk           (clk),
                    .init_done_i   (tage_init_done),
                    .init_idx_i    (tage_init_idx),
                    .pred_idx_i    (tage_idx[table_t]),
                    .update_idx_i  (upd_idx[table_t]),
                    .write_enable_i(tage_wr[table_t]),
                    .write_entry_i (tage_wr_entry[table_t]),
                    .pred_entry_o  (tage_pred_entry[table_t]),
                    .update_entry_o(tage_upd_entry[table_t])
                );
            end

            always_comb begin
                alloc_done = 1'b0;
                alloc_idx = 0;
                for (alloc_i = 0; alloc_i < TAGE_TABLE_COUNT; alloc_i = alloc_i + 1) begin
                    alloc[alloc_i] = 1'b0;
                end

                for (alloc_i = TAGE_TABLE_COUNT; alloc_i > 0; alloc_i = alloc_i - 1) begin
                    alloc_idx = alloc_i - 1;
                    if (!alloc_done && tage_miss && !upd_hit[alloc_idx] &&
                        (!tage_upd_valid[alloc_idx] ||
                         (tage_upd_useful[alloc_idx] == 2'b00))) begin
                        alloc[alloc_idx] = 1'b1;
                        alloc_done = 1'b1;
                    end
                end
            end

            reg wr_done;
            integer wr_i;
            integer wr_idx;

            always_comb begin
                wr_done = 1'b0;
                wr_idx = 0;
                for (wr_i = 0; wr_i < TAGE_TABLE_COUNT; wr_i = wr_i + 1) begin
                    tage_wr[wr_i] = 1'b0;
                    tage_wr_entry[wr_i] = tage_upd_entry[wr_i];
                end

                if (tage_update) begin
                    for (wr_i = TAGE_TABLE_COUNT; wr_i > 0; wr_i = wr_i - 1) begin
                        wr_idx = wr_i - 1;
                        if (!wr_done && upd_hit[wr_idx]) begin
                            tage_wr[wr_idx] = 1'b1;
                            tage_wr_entry[wr_idx] = pack_tage_entry(
                                1'b1,
                                tage_upd_tag[wr_idx],
                                (!tage_miss && (upd_pred == real_taken_i)) ?
                                    useful_inc(tage_upd_useful[wr_idx]) :
                                    tage_upd_useful[wr_idx],
                                sat_update(tage_upd_ctr[wr_idx], real_taken_i));
                            wr_done = 1'b1;
                        end
                    end

                    for (wr_i = 0; wr_i < TAGE_TABLE_COUNT; wr_i = wr_i + 1) begin
                        if (alloc[wr_i]) begin
                            tage_wr[wr_i] = 1'b1;
                            tage_wr_entry[wr_i] = pack_tage_entry(
                                1'b1,
                                upd_tag[wr_i], 2'b00,
                                real_taken_i ? WEAK_TAKEN : WEAK_NOT_TAKEN);
                        end
                    end
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_init_done <= 1'b0;
                    tage_init_idx <= {TAGE_INDEX_WIDTH{1'b0}};
                end else if (!tage_init_done) begin
                    if (tage_init_idx == TAGE_LAST_INDEX) begin
                        tage_init_done <= 1'b1;
                    end else begin
                        tage_init_idx <= tage_init_idx + 1'b1;
                    end
                end
            end

        end else begin : gen_no_tage
            assign tage_pred_taken = bht_weak ? btfn_pred_taken : bht_pred_taken;
        end
    endgenerate

    wire base_branch_dir_pred =
        ENABLE_BPU_TAGE ? tage_pred_taken :
        (bht_weak ? btfn_pred_taken : bht_pred_taken);
    wire branch_dir_pred = loop_pred_ready ? loop_pred_taken : base_branch_dir_pred;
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

    // The address metadata lives until its matching AXI response.  If that
    // response must wait behind an older instruction, copy the registered
    // payload to the instruction-FIFO slot exactly as the former AXI-local
    // metadata arrays did.  Concurrent address writes and response copies use
    // nonblocking semantics, so a response always observes the old slot value.
    generate
        if (!ENABLE_C) begin : gen_fetch_meta_fifo
            localparam int FETCH_META_WIDTH =
                3 + `INST_ADDR_WIDTH + BPU_GHR_BITS;
            wire [FETCH_META_WIDTH-1:0] live_fetch_meta = {
                pc_valid_i && predict_taken,
                pc_valid_i && predict_branch,
                pc_valid_i && predict_jalr,
                predict_target,
                ghr
            };
            reg [FETCH_META_WIDTH-1:0] fetch_addr_meta [0:1];
            reg [FETCH_META_WIDTH-1:0] fetch_inst_meta [0:1];
            wire [FETCH_META_WIDTH-1:0] selected_fetch_meta =
                fetch_meta_inst_empty_i ?
                    fetch_addr_meta[fetch_meta_addr_rd_ptr_i] :
                    fetch_inst_meta[fetch_meta_inst_rd_ptr_i];

            always_ff @(posedge clk) begin
                if (fetch_meta_addr_push_i) begin
                    fetch_addr_meta[fetch_meta_addr_push_ptr_i] <= live_fetch_meta;
                end

                if (fetch_meta_inst_push_i) begin
                    fetch_inst_meta[fetch_meta_inst_wr_ptr_i] <=
                        fetch_addr_meta[fetch_meta_addr_rd_ptr_i];
                end
            end

            assign {
                fetch_pred_taken_o,
                fetch_is_pred_branch_o,
                fetch_is_pred_jalr_o,
                fetch_pred_target_o,
                fetch_pred_ghr_o
            } = selected_fetch_meta;
        end else begin : gen_no_fetch_meta_fifo
            assign fetch_pred_taken_o = 1'b0;
            assign fetch_is_pred_branch_o = 1'b0;
            assign fetch_is_pred_jalr_o = 1'b0;
            assign fetch_pred_target_o = {`INST_ADDR_WIDTH{1'b0}};
            assign fetch_pred_ghr_o = {BPU_GHR_BITS{1'b0}};
        end
    endgenerate

    wire [BTB_INDEX_WIDTH-1:0] update_btb_idx =
        update_pc_i[BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
    wire [BTB_TAG_WIDTH-1:0] update_btb_tag =
        update_pc_i[`INST_ADDR_WIDTH-1:BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] update_btb_entry =
        {(update_kind_i != `BPKIND_INVALID),
         update_btb_tag, update_kind_i, update_target_i};
    wire [BHT_INDEX_WIDTH-1:0] update_bht_idx =
        make_bht_index(update_pc_i, update_ghr_i);
    wire update_is_branch = update_valid_i && (update_kind_i == `BPKIND_BRANCH);
    wire update_is_control = update_valid_i && (update_kind_i != `BPKIND_INVALID);
    wire update_backward = update_target_i < update_pc_i;

    wire [LOOP_INDEX_WIDTH-1:0] loop_update_index =
        update_pc_i[PC_ALIGN_BITS+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] loop_update_tag =
        update_pc_i[LOOP_TAG_LSB+:LOOP_TAG_WIDTH];
    wire loop_update_hit =
        ENABLE_LOOP_PRED &&
        loop_valid[loop_update_index] &&
        (loop_tag[loop_update_index] == loop_update_tag);
    wire loop_iter_sat = &loop_iter[loop_update_index];
    wire [LOOP_COUNT_WIDTH-1:0] loop_observed_trip =
        loop_iter_sat ? {LOOP_COUNT_WIDTH{1'b1}} :
                        (loop_iter[loop_update_index] +
                         {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});

    integer loop_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (loop_i = 0; loop_i < LOOP_ENTRIES; loop_i = loop_i + 1) begin
                loop_valid[loop_i] <= 1'b0;
                loop_tag[loop_i] <= {LOOP_TAG_WIDTH{1'b0}};
                loop_trip[loop_i] <= {LOOP_COUNT_WIDTH{1'b0}};
                loop_iter[loop_i] <= {LOOP_COUNT_WIDTH{1'b0}};
                loop_conf[loop_i] <= 2'b00;
            end
        end else begin
            if (ENABLE_LOOP_PRED && update_is_branch && update_backward) begin
                if (!loop_update_hit) begin
                    loop_valid[loop_update_index] <= 1'b1;
                    loop_tag[loop_update_index] <= loop_update_tag;
                    loop_trip[loop_update_index] <= {LOOP_COUNT_WIDTH{1'b0}};
                    loop_iter[loop_update_index] <=
                        real_taken_i ? {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1} :
                                       {LOOP_COUNT_WIDTH{1'b0}};
                    loop_conf[loop_update_index] <= 2'b00;
                end else if (real_taken_i) begin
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
    end

    always_ff @(posedge clk) begin
        if (!bht_init_done) begin
            bht[bht_init_idx] <= WEAK_NOT_TAKEN;
        end else if (update_is_branch) begin
            bht[update_bht_idx] <= sat_update(bht[update_bht_idx], real_taken_i);
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bht_init_done <= 1'b0;
            bht_init_idx <= {BHT_INDEX_WIDTH{1'b0}};
            ghr <= {GHR_WIDTH{1'b0}};
            ras_sp <= {RAS_PTR_WIDTH{1'b0}};
        end else begin
            if (!bht_init_done) begin
                if (bht_init_idx == BHT_LAST_INDEX) begin
                    bht_init_done <= 1'b1;
                end
                bht_init_idx <= bht_init_idx + 1'b1;
            end

            if (update_is_control) begin
                ghr <= shift_ghr(ghr, real_taken_i);
            end

            if (RAS_ENABLED && update_valid_i &&
                ((update_kind_i == `BPKIND_CALL) ||
                 (update_kind_i == `BPKIND_ICALL))) begin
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

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            btb_init_done <= 1'b0;
            btb_init_idx <= {BTB_INDEX_WIDTH{1'b0}};
        end else if (!btb_init_done) begin
            if (btb_init_idx == BTB_LAST_INDEX) begin
                btb_init_done <= 1'b1;
            end else begin
                btb_init_idx <= btb_init_idx + 1'b1;
            end
        end
    end

    always_ff @(posedge clk) begin
        // See the TAGE initialization above.  The sweep has write priority,
        // making reset/update collisions deterministic on the single port.
        if (!btb_init_done) begin
            btb_entry[btb_init_idx] <= {BTB_ENTRY_WIDTH{1'b0}};
        end else if (update_valid_i) begin
            btb_entry[update_btb_idx] <= update_btb_entry;
        end

        if (RAS_ENABLED && update_valid_i &&
            ((update_kind_i == `BPKIND_CALL) ||
             (update_kind_i == `BPKIND_ICALL))) begin
            ras_stack[ras_sp[RAS_INDEX_WIDTH-1:0]] <= update_next_i;
        end
    end
endmodule
