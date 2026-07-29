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

// Each TAGE table copy maps to a simple dual-port distributed RAM.  Prediction
// needs three independent addresses in the non-compressed lookahead path, and a
// pipelined training decision needs an update-read address independent of the
// preceding event's write address.  Four mirrored copies therefore receive
// every write and each supplies one asynchronous read.  This keeps every copy
// at one read plus one write address, matching the RAM128X1D inference shape.
module enhanced_bpu_tage_lutram #(
    parameter int ENTRY_WIDTH = 12,
    parameter int INDEX_WIDTH = 7,
    parameter int ENTRY_COUNT = 128
) (
    input wire clk,
    input wire init_done_i,
    input wire [INDEX_WIDTH-1:0] init_idx_i,
    input wire [INDEX_WIDTH-1:0] pred_idx_i,
    input wire [INDEX_WIDTH-1:0] alt_pred_idx_i,
    input wire [INDEX_WIDTH-1:0] successor_pred_idx_i,
    input wire [INDEX_WIDTH-1:0] update_idx_i,
    input wire [INDEX_WIDTH-1:0] write_idx_i,
    input wire write_enable_i,
    input wire [ENTRY_WIDTH-1:0] write_entry_i,
    output wire [ENTRY_WIDTH-1:0] pred_entry_o,
    output wire [ENTRY_WIDTH-1:0] alt_pred_entry_o,
    output wire [ENTRY_WIDTH-1:0] successor_pred_entry_o,
    output wire [ENTRY_WIDTH-1:0] update_entry_o
);
    // During the initialization sweep, update processing is disabled by the
    // parent and all three mirrors are cleared in lockstep.
    wire [INDEX_WIDTH-1:0] write_idx =
        init_done_i ? write_idx_i : init_idx_i;
    wire write_enable = !init_done_i || write_enable_i;
    wire [ENTRY_WIDTH-1:0] write_entry =
        init_done_i ? write_entry_i : {ENTRY_WIDTH{1'b0}};

    (* ram_style = "distributed" *)
    reg [ENTRY_WIDTH-1:0] entry_mem [0:ENTRY_COUNT-1];
    (* ram_style = "distributed" *)
    reg [ENTRY_WIDTH-1:0] alt_entry_mem [0:ENTRY_COUNT-1];
    (* ram_style = "distributed" *)
    reg [ENTRY_WIDTH-1:0] successor_entry_mem [0:ENTRY_COUNT-1];
    (* ram_style = "distributed" *)
    reg [ENTRY_WIDTH-1:0] update_entry_mem [0:ENTRY_COUNT-1];

    // The registered-but-not-yet-committed write is the architecturally newest
    // table state.  Forward it to all reads so the added write stage does not
    // change prediction visibility or consecutive update RMW semantics.
    wire pred_forward = init_done_i && write_enable_i &&
                        (write_idx_i == pred_idx_i);
    wire alt_pred_forward = init_done_i && write_enable_i &&
                            (write_idx_i == alt_pred_idx_i);
    wire successor_pred_forward = init_done_i && write_enable_i &&
                                  (write_idx_i == successor_pred_idx_i);
    wire update_forward = init_done_i && write_enable_i &&
                          (write_idx_i == update_idx_i);

    assign pred_entry_o = pred_forward ? write_entry_i :
                          entry_mem[pred_idx_i];
    assign alt_pred_entry_o = alt_pred_forward ? write_entry_i :
                              alt_entry_mem[alt_pred_idx_i];
    assign successor_pred_entry_o = successor_pred_forward ? write_entry_i :
                                    successor_entry_mem[successor_pred_idx_i];
    assign update_entry_o = update_forward ? write_entry_i :
                            update_entry_mem[update_idx_i];

    always_ff @(posedge clk) begin
        if (write_enable) begin
            entry_mem[write_idx] <= write_entry;
            alt_entry_mem[write_idx] <= write_entry;
            successor_entry_mem[write_idx] <= write_entry;
            update_entry_mem[write_idx] <= write_entry;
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
    input wire [`INST_ADDR_WIDTH-1:0] pc_next_i,
    input wire                        pc_valid_i,
    // Backpressure may hold the architectural PC, but is allowed to reach
    // only the lookup payload register enable, never a predictor read address.
    input wire                        lookup_advance_i,
    // Registered at the IFU PC boundary.  A raw redirect is never allowed to
    // drive enhanced-BPU state; this local token becomes visible one cycle
    // after the repaired PC has been installed.
    input wire                        lookup_recovery_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] lookup_recovery_sequential_i,
    // The alternate lookup address comes only from the dispatch register
    // boundary.  Late branch resolution never selects a RAM address.
    input wire                        lookahead_alt_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] lookahead_alt_pc_i,
    input wire [BPU_GHR_BITS-1:0]     lookahead_alt_ghr_i,
    // Registered at the same edge as a direct-conditional recovery.  This
    // token, rather than a next-cycle 32-bit PC compare, selects the alt lane.
    input wire                        lookahead_alt_select_i,

    output wire                        branch_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,
    // Ungated registered prediction used to form the normal speculative
    // lookup address.  Unlike branch_taken_o, this does not depend on the
    // late redirect/pc_valid gate.
    output wire                        lookahead_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] lookahead_target_o,
    output wire [`INST_ADDR_WIDTH-1:0] lookahead_sequential_o,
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
    input wire                        update_backward_i,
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
    localparam int BTB_BACKWARD_LSB = BTB_TAG_LSB + BTB_TAG_WIDTH;
    localparam int BTB_VALID_LSB = BTB_BACKWARD_LSB + 1;
    localparam int BTB_ENTRY_WIDTH = BTB_VALID_LSB + 1;

    localparam logic [1:0] STRONG_NOT_TAKEN = 2'b00;
    localparam logic [1:0] WEAK_NOT_TAKEN   = 2'b01;
    localparam logic [1:0] WEAK_TAKEN       = 2'b10;
    localparam logic [1:0] STRONG_TAKEN     = 2'b11;

    // Keep valid in the same asynchronous-read memory as the payload.  A
    // separate resettable valid vector turns a variable-index read into a
    // wide FF mux tree instead of a distributed-RAM output.
    (* ram_style = "distributed" *) reg [BTB_ENTRY_WIDTH-1:0] btb_entry [0:BTB_SETS-1];
    (* ram_style = "distributed" *) reg [BTB_ENTRY_WIDTH-1:0] btb_alt_entry [0:BTB_SETS-1];
    (* ram_style = "distributed" *) reg [BTB_ENTRY_WIDTH-1:0] btb_successor_entry [0:BTB_SETS-1];
    reg btb_init_done;
    reg [BTB_INDEX_WIDTH-1:0] btb_init_idx;

    (* ram_style = "distributed" *) reg [1:0] bht [0:BHT_ENTRIES-1];
    (* ram_style = "distributed" *) reg [1:0] bht_alt [0:BHT_ENTRIES-1];
    (* ram_style = "distributed" *) reg [1:0] bht_successor [0:BHT_ENTRIES-1];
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

    function automatic [BTB_INDEX_WIDTH-1:0] make_btb_index;
        input [`INST_ADDR_WIDTH-1:0] pc;
        reg [BTB_INDEX_WIDTH-1:0] linear_idx;
        begin
            linear_idx =
                pc[BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            if (!ENABLE_C && (BTB_INDEX_WIDTH == 7)) begin
                // Fold two retained tag bits into the low index bits.  The
                // unchanged tag still contains pc[10:9], so tag+index remains
                // a unique aligned-PC encoding while separating the common
                // 1 KiB aliases in the 128-entry direct-mapped BTB.
                make_btb_index =
                    linear_idx ^ {5'b0, pc[9], pc[10]};
            end else begin
                make_btb_index = linear_idx;
            end
        end
    endfunction

    // In the non-compressed timing target, predictor_pc is the already
    // selected next fetch address.  Its prediction is registered before it
    // can steer the architectural fetch PC.  C mode keeps its existing
    // post-decompression lookup unchanged.
    wire [`INST_ADDR_WIDTH-1:0] predictor_pc;
    wire [`INST_ADDR_WIDTH-1:0] alternate_predictor_pc = lookahead_alt_pc_i;
    // Non-compressed lookahead reads the registered sequential and taken
    // successor candidates in parallel.  Keep a predictor-local copy of the
    // alternate target for the taken lane: the architectural target payload
    // also fans out through IFU metadata and is a poor physical source for all
    // of the successor BTB/BHT/TAGE read addresses.
    wire [`INST_ADDR_WIDTH-1:0] successor_predictor_pc;
    wire [`INST_ADDR_WIDTH-1:0] successor_predictor_lookup_pc;

    wire [BTB_INDEX_WIDTH-1:0] btb_idx =
        make_btb_index(predictor_pc);
    wire [BTB_TAG_WIDTH-1:0] btb_pc_tag =
        predictor_pc[`INST_ADDR_WIDTH-1:BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] btb_hit_entry = btb_entry[btb_idx];
    wire [BTB_TAG_WIDTH-1:0] btb_hit_tag =
        btb_hit_entry[BTB_TAG_LSB +: BTB_TAG_WIDTH];
    wire btb_hit_valid = btb_hit_entry[BTB_VALID_LSB];
    wire btb_tag_match = btb_hit_tag == btb_pc_tag;
    wire btb_hit = btb_init_done && btb_hit_valid && btb_tag_match;
    wire [`BP_KIND_WIDTH-1:0] btb_hit_kind =
        btb_hit_entry[BTB_KIND_LSB +: `BP_KIND_WIDTH];
    wire [`INST_ADDR_WIDTH-1:0] btb_hit_target =
        btb_hit_entry[BTB_TARGET_LSB +: `INST_ADDR_WIDTH];
    wire btb_hit_backward = btb_hit_entry[BTB_BACKWARD_LSB];

    wire [BTB_INDEX_WIDTH-1:0] alt_btb_idx =
        make_btb_index(alternate_predictor_pc);
    wire [BTB_TAG_WIDTH-1:0] alt_btb_pc_tag =
        alternate_predictor_pc[`INST_ADDR_WIDTH-1:
                               BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] alt_btb_hit_entry =
        btb_alt_entry[alt_btb_idx];
    wire [BTB_TAG_WIDTH-1:0] alt_btb_hit_tag =
        alt_btb_hit_entry[BTB_TAG_LSB +: BTB_TAG_WIDTH];
    wire alt_btb_hit_valid = alt_btb_hit_entry[BTB_VALID_LSB];
    wire alt_btb_tag_match = alt_btb_hit_tag == alt_btb_pc_tag;
    wire alt_btb_hit = btb_init_done && alt_btb_hit_valid &&
                       alt_btb_tag_match;
    wire [`BP_KIND_WIDTH-1:0] alt_btb_hit_kind =
        alt_btb_hit_entry[BTB_KIND_LSB +: `BP_KIND_WIDTH];
    wire [`INST_ADDR_WIDTH-1:0] alt_btb_hit_target =
        alt_btb_hit_entry[BTB_TARGET_LSB +: `INST_ADDR_WIDTH];
    wire alt_btb_hit_backward = alt_btb_hit_entry[BTB_BACKWARD_LSB];

    // The non-compressed lookahead path carries a registered, lane-local
    // hashed index beside each successor target.  Keeping the final lane
    // token as an index mux prevents it from feeding mux -> hash -> LUTRAM.
    // C mode assigns the direct combinational index in its generate branch.
    wire [BTB_INDEX_WIDTH-1:0] successor_btb_idx;
    wire [BTB_TAG_WIDTH-1:0] successor_btb_pc_tag =
        successor_predictor_lookup_pc[`INST_ADDR_WIDTH-1:
                                      BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] successor_btb_hit_entry =
        btb_successor_entry[successor_btb_idx];
    wire [BTB_TAG_WIDTH-1:0] successor_btb_hit_tag =
        successor_btb_hit_entry[BTB_TAG_LSB +: BTB_TAG_WIDTH];
    wire successor_btb_hit_valid =
        successor_btb_hit_entry[BTB_VALID_LSB];
    wire successor_btb_tag_match =
        successor_btb_hit_tag == successor_btb_pc_tag;
    wire successor_btb_hit = btb_init_done && successor_btb_hit_valid &&
        successor_btb_tag_match;
    wire [`BP_KIND_WIDTH-1:0] successor_btb_hit_kind =
        successor_btb_hit_entry[BTB_KIND_LSB +: `BP_KIND_WIDTH];
    wire [`INST_ADDR_WIDTH-1:0] successor_btb_hit_target =
        successor_btb_hit_entry[BTB_TARGET_LSB +: `INST_ADDR_WIDTH];
    wire successor_btb_hit_backward =
        successor_btb_hit_entry[BTB_BACKWARD_LSB];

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

    // A non-C lookup is captured on the same edge as predictor state updates.
    // Use the predictor state that will be visible after the capture edge.
    // update_* is already registered in EXU, so this preserves the baseline
    // GHR semantics without admitting the current branch-compare cone.
    wire [GHR_WIDTH-1:0] predictor_ghr =
        (!ENABLE_C && update_valid_i &&
         (update_kind_i != `BPKIND_INVALID)) ?
            shift_ghr(ghr, real_taken_i) : ghr;
    // The alternate lane belongs to the resolving direct branch.  Dispatch
    // carries that branch's prediction-time history already advanced with the
    // opposite outcome, avoiding the live global update cone here.
    wire [GHR_WIDTH-1:0] alternate_predictor_ghr = lookahead_alt_ghr_i;

    wire [BHT_INDEX_WIDTH-1:0] bht_idx =
        make_bht_index(predictor_pc, predictor_ghr);
    wire [1:0] bht_ctr_raw = bht[bht_idx];
    wire [1:0] bht_ctr = bht_init_done ? bht_ctr_raw : WEAK_NOT_TAKEN;
    wire bht_pred_taken = bht_ctr[1];
    wire bht_weak = (bht_ctr == WEAK_NOT_TAKEN) || (bht_ctr == WEAK_TAKEN);
    // Backward/forward is invariant for a BTB entry.  Recording it at update
    // removes a 32-bit target-vs-PC carry chain from every prediction read.
    wire btfn_pred_taken = btb_hit_backward;
    wire [LOOP_INDEX_WIDTH-1:0] loop_pred_index =
        predictor_pc[PC_ALIGN_BITS+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] loop_pred_tag =
        predictor_pc[LOOP_TAG_LSB+:LOOP_TAG_WIDTH];
    // Direction is consumed only when the separately registered BTB decode
    // identifies a branch.  Keep that decode out of the direction cone; for
    // an observed branch both removed predicates are already true.
    wire loop_pred_hit =
        ENABLE_LOOP_PRED && btb_hit_backward &&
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

    wire [BHT_INDEX_WIDTH-1:0] alt_bht_idx =
        make_bht_index(alternate_predictor_pc, alternate_predictor_ghr);
    wire [1:0] alt_bht_ctr_raw = bht_alt[alt_bht_idx];
    wire [1:0] alt_bht_ctr =
        bht_init_done ? alt_bht_ctr_raw : WEAK_NOT_TAKEN;
    wire alt_bht_pred_taken = alt_bht_ctr[1];
    wire alt_bht_weak = (alt_bht_ctr == WEAK_NOT_TAKEN) ||
                        (alt_bht_ctr == WEAK_TAKEN);
    wire alt_btfn_pred_taken = alt_btb_hit_backward;
    wire [LOOP_INDEX_WIDTH-1:0] alt_loop_pred_index =
        alternate_predictor_pc[PC_ALIGN_BITS+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] alt_loop_pred_tag =
        alternate_predictor_pc[LOOP_TAG_LSB+:LOOP_TAG_WIDTH];
    wire alt_loop_pred_hit =
        ENABLE_LOOP_PRED &&
        alt_btb_hit &&
        (alt_btb_hit_kind == `BPKIND_BRANCH) &&
        alt_btb_hit_backward &&
        loop_valid[alt_loop_pred_index] &&
        (loop_tag[alt_loop_pred_index] == alt_loop_pred_tag);
    wire alt_loop_pred_ready =
        alt_loop_pred_hit &&
        loop_conf[alt_loop_pred_index][1] &&
        (loop_trip[alt_loop_pred_index] != {LOOP_COUNT_WIDTH{1'b0}});
    wire alt_loop_pred_last_iter =
        loop_iter[alt_loop_pred_index] ==
        (loop_trip[alt_loop_pred_index] -
         {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire alt_loop_pred_taken = !alt_loop_pred_last_iter;

    wire [BHT_INDEX_WIDTH-1:0] successor_bht_idx =
        make_bht_index(successor_predictor_lookup_pc, predictor_ghr);
    wire [1:0] successor_bht_ctr_raw =
        bht_successor[successor_bht_idx];
    wire [1:0] successor_bht_ctr =
        bht_init_done ? successor_bht_ctr_raw : WEAK_NOT_TAKEN;
    wire successor_bht_pred_taken = successor_bht_ctr[1];
    wire successor_bht_weak =
        (successor_bht_ctr == WEAK_NOT_TAKEN) ||
        (successor_bht_ctr == WEAK_TAKEN);
    wire successor_btfn_pred_taken = successor_btb_hit_backward;
    wire [LOOP_INDEX_WIDTH-1:0] successor_loop_pred_index =
        successor_predictor_lookup_pc[PC_ALIGN_BITS+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] successor_loop_pred_tag =
        successor_predictor_lookup_pc[LOOP_TAG_LSB+:LOOP_TAG_WIDTH];
    // This direction is consumed only by the final hit-qualified BRANCH
    // decode below.  Keep the loop-table eligibility independent of the BTB
    // tag hit and kind: repeating those predicates here puts the BTB tag
    // compare in front of both the loop/base-direction mux and the final
    // decode.  For a decoded branch, those predicates are already true, so
    // removing the duplicate gates is bit-exact at every observable output.
    wire successor_loop_pred_hit =
        ENABLE_LOOP_PRED && successor_btb_hit_backward &&
        loop_valid[successor_loop_pred_index] &&
        (loop_tag[successor_loop_pred_index] == successor_loop_pred_tag);
    wire successor_loop_pred_ready =
        successor_loop_pred_hit &&
        loop_conf[successor_loop_pred_index][1] &&
        (loop_trip[successor_loop_pred_index] !=
         {LOOP_COUNT_WIDTH{1'b0}});
    wire successor_loop_pred_last_iter =
        loop_iter[successor_loop_pred_index] ==
        (loop_trip[successor_loop_pred_index] -
         {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire successor_loop_pred_taken = !successor_loop_pred_last_iter;

    wire tage_pred_taken;
    wire alt_tage_pred_taken;
    wire successor_tage_pred_taken;
    // In the non-compressed path, the TAGE decision is retimed across the
    // existing prediction boundary.  Both asynchronous read candidates are
    // banked in parallel, then the registered lane token selects the context
    // on the Q side.  This replaces (rather than adds to) the former final
    // direction register, so prediction visibility is unchanged.
    wire [3:0] tage_normal_hit_context;
    wire [3:0] tage_normal_taken_context;
    wire [3:0] tage_normal_weak_context;
    wire [3:0] tage_normal_useful_zero_context;
    wire       tage_normal_raw_bht_context;
    wire       tage_normal_base_context;
    wire [3:0] tage_alt_hit_context;
    wire [3:0] tage_alt_taken_context;
    wire [3:0] tage_alt_weak_context;
    wire [3:0] tage_alt_useful_zero_context;
    wire       tage_alt_raw_bht_context;
    wire       tage_alt_base_context;
    wire [3:0] tage_successor_hit_context;
    wire [3:0] tage_successor_taken_context;
    wire [3:0] tage_successor_weak_context;
    wire [3:0] tage_successor_useful_zero_context;
    wire       tage_successor_raw_bht_context;
    wire       tage_successor_base_context;
    localparam int TAGE_LOOKUP_CONTEXT_WIDTH = 20;
    wire [TAGE_LOOKUP_CONTEXT_WIDTH-1:0] lookup_tage_normal_context_bank;
    wire [TAGE_LOOKUP_CONTEXT_WIDTH-1:0] lookup_tage_successor_context_bank;
    wire [TAGE_LOOKUP_CONTEXT_WIDTH-1:0] alt_lookup_tage_context_bank;
    wire       lookup_tage_successor_selected_bank;
    wire [TAGE_LOOKUP_CONTEXT_WIDTH-1:0] lookup_tage_context =
        lookup_tage_successor_selected_bank ?
            lookup_tage_successor_context_bank :
            lookup_tage_normal_context_bank;
    wire [3:0] lookup_tage_hit_context =
        lookup_tage_context[19:16];
    wire [3:0] lookup_tage_taken_context =
        lookup_tage_context[15:12];
    wire [3:0] lookup_tage_weak_context =
        lookup_tage_context[11:8];
    wire [3:0] lookup_tage_useful_zero_context =
        lookup_tage_context[7:4];
    wire lookup_tage_raw_bht_context = lookup_tage_context[3];
    wire lookup_tage_base_context = lookup_tage_context[2];
    wire lookup_loop_ready_context = lookup_tage_context[1];
    wire lookup_loop_taken_context = lookup_tage_context[0];
    wire lookup_tage_context_direction;
    wire [3:0] alt_lookup_tage_hit_context =
        alt_lookup_tage_context_bank[19:16];
    wire [3:0] alt_lookup_tage_taken_context =
        alt_lookup_tage_context_bank[15:12];
    wire [3:0] alt_lookup_tage_weak_context =
        alt_lookup_tage_context_bank[11:8];
    wire [3:0] alt_lookup_tage_useful_zero_context =
        alt_lookup_tage_context_bank[7:4];
    wire alt_lookup_tage_raw_bht_context =
        alt_lookup_tage_context_bank[3];
    wire alt_lookup_tage_base_context = alt_lookup_tage_context_bank[2];
    wire alt_lookup_loop_ready_context = alt_lookup_tage_context_bank[1];
    wire alt_lookup_loop_taken_context = alt_lookup_tage_context_bank[0];
    wire alt_lookup_tage_context_direction;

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

            // The timing target has two through four tagged tables.  Spell
            // out that bounded priority here so synthesis sees one fixed
            // four-way decision instead of constructing a provider one-hot,
            // masking it, then running a second priority reduction for the
            // alternate provider.  Missing tables occupy the high zero bits.
            // The result is bit-for-bit equivalent to the original
            // low-to-high TAGE scan: the highest hit is the provider and the
            // next lower hit (or the raw BHT) is its weak-entry fallback.
            function automatic tage_pick_prediction;
                input [3:0] hit;
                input [3:0] taken;
                input [3:0] weak_vec;
                input [3:0] useful_zero_vec;
                input       raw_bht;
                input       no_provider_base;
                reg         fallback;
                begin
                    fallback = raw_bht;
                    casez (hit)
                        4'b1???: begin
                            casez (hit[2:0])
                                3'b1??: fallback = taken[2];
                                3'b01?: fallback = taken[1];
                                3'b001: fallback = taken[0];
                                default: fallback = raw_bht;
                            endcase
                            tage_pick_prediction =
                                (weak_vec[3] && useful_zero_vec[3]) ?
                                    fallback : taken[3];
                        end
                        4'b01??: begin
                            casez (hit[1:0])
                                2'b1?: fallback = taken[1];
                                2'b01: fallback = taken[0];
                                default: fallback = raw_bht;
                            endcase
                            tage_pick_prediction =
                                (weak_vec[2] && useful_zero_vec[2]) ?
                                    fallback : taken[2];
                        end
                        4'b001?: begin
                            fallback = hit[0] ? taken[0] : raw_bht;
                            tage_pick_prediction =
                                (weak_vec[1] && useful_zero_vec[1]) ?
                                    fallback : taken[1];
                        end
                        4'b0001: begin
                            tage_pick_prediction =
                                (weak_vec[0] && useful_zero_vec[0]) ?
                                    raw_bht : taken[0];
                        end
                        default: begin
                            tage_pick_prediction = no_provider_base;
                        end
                    endcase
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
                predictor_pc[TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] pc_tage_tag =
                predictor_pc[TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                     TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] alt_pc_tage_idx =
                alternate_predictor_pc[
                    TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] alt_pc_tage_tag =
                alternate_predictor_pc[
                    TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                    TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] successor_pc_tage_idx =
                successor_predictor_lookup_pc[
                    TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] successor_pc_tage_tag =
                successor_predictor_lookup_pc[
                    TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                    TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] tage_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] tage_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_pred_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] tage_pred_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_pred_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_pred_useful [0:TAGE_TABLE_COUNT-1];
            wire tage_pred_valid [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TABLE_COUNT-1:0] pred_hit_vec;
            wire [TAGE_TABLE_COUNT-1:0] pred_ctr_taken_vec;
            wire [TAGE_TABLE_COUNT-1:0] pred_ctr_weak_vec;
            wire [TAGE_TABLE_COUNT-1:0] pred_useful_zero_vec;
            wire [TAGE_INDEX_WIDTH-1:0] alt_tage_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] alt_tage_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0] alt_tage_pred_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] alt_tage_pred_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0] alt_tage_pred_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0] alt_tage_pred_useful [0:TAGE_TABLE_COUNT-1];
            wire alt_tage_pred_valid [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TABLE_COUNT-1:0] alt_pred_hit_vec;
            wire [TAGE_TABLE_COUNT-1:0] alt_pred_ctr_taken_vec;
            wire [TAGE_TABLE_COUNT-1:0] alt_pred_ctr_weak_vec;
            wire [TAGE_TABLE_COUNT-1:0] alt_pred_useful_zero_vec;
            wire [TAGE_INDEX_WIDTH-1:0]
                successor_tage_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0]
                successor_tage_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0]
                successor_tage_pred_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0]
                successor_tage_pred_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0]
                successor_tage_pred_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0]
                successor_tage_pred_useful [0:TAGE_TABLE_COUNT-1];
            wire successor_tage_pred_valid [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TABLE_COUNT-1:0] successor_pred_hit_vec;
            wire [TAGE_TABLE_COUNT-1:0] successor_pred_ctr_taken_vec;
            wire [TAGE_TABLE_COUNT-1:0] successor_pred_ctr_weak_vec;
            wire [TAGE_TABLE_COUNT-1:0] successor_pred_useful_zero_vec;

            genvar pred_t;
            for (pred_t = 0; pred_t < TAGE_TABLE_COUNT; pred_t = pred_t + 1) begin : gen_tage_pred_read
                assign tage_idx[pred_t] =
                    pc_tage_idx ^
                    fold_tage_idx(predictor_ghr, tage_hist_len(pred_t));
                assign tage_tag[pred_t] =
                    pc_tage_tag ^
                    fold_tage_tag(predictor_ghr, tage_hist_len(pred_t));
                assign tage_pred_tag[pred_t] = tage_entry_tag(tage_pred_entry[pred_t]);
                assign tage_pred_ctr[pred_t] = tage_entry_ctr(tage_pred_entry[pred_t]);
                assign tage_pred_useful[pred_t] = tage_entry_useful(tage_pred_entry[pred_t]);
                assign tage_pred_valid[pred_t] = tage_entry_valid(tage_pred_entry[pred_t]);
                assign pred_hit_vec[pred_t] =
                    tage_init_done && tage_pred_valid[pred_t] &&
                    (tage_pred_tag[pred_t] == tage_tag[pred_t]);
                assign pred_ctr_taken_vec[pred_t] =
                    tage_pred_ctr[pred_t][1];
                assign pred_ctr_weak_vec[pred_t] =
                    (tage_pred_ctr[pred_t] == WEAK_NOT_TAKEN) ||
                    (tage_pred_ctr[pred_t] == WEAK_TAKEN);
                assign pred_useful_zero_vec[pred_t] =
                    (tage_pred_useful[pred_t] == 2'b00);
                assign alt_tage_idx[pred_t] =
                    alt_pc_tage_idx ^
                    fold_tage_idx(alternate_predictor_ghr,
                                  tage_hist_len(pred_t));
                assign alt_tage_tag[pred_t] =
                    alt_pc_tage_tag ^
                    fold_tage_tag(alternate_predictor_ghr,
                                  tage_hist_len(pred_t));
                assign alt_tage_pred_tag[pred_t] =
                    tage_entry_tag(alt_tage_pred_entry[pred_t]);
                assign alt_tage_pred_ctr[pred_t] =
                    tage_entry_ctr(alt_tage_pred_entry[pred_t]);
                assign alt_tage_pred_useful[pred_t] =
                    tage_entry_useful(alt_tage_pred_entry[pred_t]);
                assign alt_tage_pred_valid[pred_t] =
                    tage_entry_valid(alt_tage_pred_entry[pred_t]);
                assign alt_pred_hit_vec[pred_t] =
                    tage_init_done && alt_tage_pred_valid[pred_t] &&
                    (alt_tage_pred_tag[pred_t] == alt_tage_tag[pred_t]);
                assign alt_pred_ctr_taken_vec[pred_t] =
                    alt_tage_pred_ctr[pred_t][1];
                assign alt_pred_ctr_weak_vec[pred_t] =
                    (alt_tage_pred_ctr[pred_t] == WEAK_NOT_TAKEN) ||
                    (alt_tage_pred_ctr[pred_t] == WEAK_TAKEN);
                assign alt_pred_useful_zero_vec[pred_t] =
                    (alt_tage_pred_useful[pred_t] == 2'b00);
                assign successor_tage_idx[pred_t] =
                    successor_pc_tage_idx ^
                    fold_tage_idx(predictor_ghr, tage_hist_len(pred_t));
                assign successor_tage_tag[pred_t] =
                    successor_pc_tage_tag ^
                    fold_tage_tag(predictor_ghr, tage_hist_len(pred_t));
                assign successor_tage_pred_tag[pred_t] =
                    tage_entry_tag(successor_tage_pred_entry[pred_t]);
                assign successor_tage_pred_ctr[pred_t] =
                    tage_entry_ctr(successor_tage_pred_entry[pred_t]);
                assign successor_tage_pred_useful[pred_t] =
                    tage_entry_useful(successor_tage_pred_entry[pred_t]);
                assign successor_tage_pred_valid[pred_t] =
                    tage_entry_valid(successor_tage_pred_entry[pred_t]);
                assign successor_pred_hit_vec[pred_t] =
                    tage_init_done && successor_tage_pred_valid[pred_t] &&
                    (successor_tage_pred_tag[pred_t] ==
                     successor_tage_tag[pred_t]);
                assign successor_pred_ctr_taken_vec[pred_t] =
                    successor_tage_pred_ctr[pred_t][1];
                assign successor_pred_ctr_weak_vec[pred_t] =
                    (successor_tage_pred_ctr[pred_t] == WEAK_NOT_TAKEN) ||
                    (successor_tage_pred_ctr[pred_t] == WEAK_TAKEN);
                assign successor_pred_useful_zero_vec[pred_t] =
                    (successor_tage_pred_useful[pred_t] == 2'b00);
            end

            wire [3:0] pred_hit_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}}, pred_hit_vec};
            wire [3:0] pred_taken_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}}, pred_ctr_taken_vec};
            wire [3:0] pred_weak_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}}, pred_ctr_weak_vec};
            wire [3:0] pred_useful_zero_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}}, pred_useful_zero_vec};
            wire base_direction =
                bht_weak ? btfn_pred_taken : bht_pred_taken;

            assign tage_pred_taken = tage_pick_prediction(
                pred_hit_pad, pred_taken_pad, pred_weak_pad,
                pred_useful_zero_pad, bht_pred_taken, base_direction);

            wire [3:0] alt_pred_hit_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}}, alt_pred_hit_vec};
            wire [3:0] alt_pred_taken_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}}, alt_pred_ctr_taken_vec};
            wire [3:0] alt_pred_weak_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}}, alt_pred_ctr_weak_vec};
            wire [3:0] alt_pred_useful_zero_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}}, alt_pred_useful_zero_vec};
            wire alt_base_direction =
                alt_bht_weak ? alt_btfn_pred_taken : alt_bht_pred_taken;

            assign alt_tage_pred_taken = tage_pick_prediction(
                alt_pred_hit_pad, alt_pred_taken_pad, alt_pred_weak_pad,
                alt_pred_useful_zero_pad, alt_bht_pred_taken,
                alt_base_direction);

            wire [3:0] successor_pred_hit_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}}, successor_pred_hit_vec};
            wire [3:0] successor_pred_taken_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}},
                 successor_pred_ctr_taken_vec};
            wire [3:0] successor_pred_weak_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}},
                 successor_pred_ctr_weak_vec};
            wire [3:0] successor_pred_useful_zero_pad =
                {{(4-TAGE_TABLE_COUNT){1'b0}},
                 successor_pred_useful_zero_vec};
            wire successor_base_direction =
                successor_bht_weak ? successor_btfn_pred_taken :
                                     successor_bht_pred_taken;

            assign successor_tage_pred_taken = tage_pick_prediction(
                successor_pred_hit_pad, successor_pred_taken_pad,
                successor_pred_weak_pad, successor_pred_useful_zero_pad,
                successor_bht_pred_taken, successor_base_direction);

            assign tage_normal_hit_context = pred_hit_pad;
            assign tage_normal_taken_context = pred_taken_pad;
            assign tage_normal_weak_context = pred_weak_pad;
            assign tage_normal_useful_zero_context =
                pred_useful_zero_pad;
            assign tage_normal_raw_bht_context = bht_pred_taken;
            assign tage_normal_base_context = base_direction;
            assign tage_alt_hit_context = alt_pred_hit_pad;
            assign tage_alt_taken_context = alt_pred_taken_pad;
            assign tage_alt_weak_context = alt_pred_weak_pad;
            assign tage_alt_useful_zero_context =
                alt_pred_useful_zero_pad;
            assign tage_alt_raw_bht_context = alt_bht_pred_taken;
            assign tage_alt_base_context = alt_base_direction;
            assign tage_successor_hit_context = successor_pred_hit_pad;
            assign tage_successor_taken_context = successor_pred_taken_pad;
            assign tage_successor_weak_context = successor_pred_weak_pad;
            assign tage_successor_useful_zero_context =
                successor_pred_useful_zero_pad;
            assign tage_successor_raw_bht_context =
                successor_bht_pred_taken;
            assign tage_successor_base_context = successor_base_direction;
            assign lookup_tage_context_direction = tage_pick_prediction(
                lookup_tage_hit_context, lookup_tage_taken_context,
                lookup_tage_weak_context,
                lookup_tage_useful_zero_context,
                lookup_tage_raw_bht_context, lookup_tage_base_context);
            assign alt_lookup_tage_context_direction = tage_pick_prediction(
                alt_lookup_tage_hit_context,
                alt_lookup_tage_taken_context,
                alt_lookup_tage_weak_context,
                alt_lookup_tage_useful_zero_context,
                alt_lookup_tage_raw_bht_context,
                alt_lookup_tage_base_context);

            wire [TAGE_INDEX_WIDTH-1:0] upd_base =
                update_pc_i[TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] upd_tag_base =
                update_pc_i[TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                            TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] upd_idx_in [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] upd_tag_in [0:TAGE_TABLE_COUNT-1];
            reg [TAGE_INDEX_WIDTH-1:0] upd_idx_q [0:TAGE_TABLE_COUNT-1];
            reg [TAGE_TAG_WIDTH-1:0] upd_tag_q [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_INDEX_WIDTH-1:0] upd_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] upd_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_upd_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] tage_upd_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_upd_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_upd_useful [0:TAGE_TABLE_COUNT-1];
            wire tage_upd_valid [0:TAGE_TABLE_COUNT-1];
            wire upd_hit [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TABLE_COUNT-1:0] upd_hit_vec;
            wire [TAGE_TABLE_COUNT-1:0] upd_ctr_taken_vec;
            wire [TAGE_TABLE_COUNT-1:0] alloc_eligible_vec;
            reg tage_update_valid_q;
            reg tage_real_taken_q;
            reg tage_base_pred_q;

            wire tage_update_capture =
                tage_init_done && update_valid_i &&
                (update_kind_i == `BPKIND_BRANCH);
            wire tage_base_pred_in =
                bht_init_done ?
                    bht[make_bht_index(update_pc_i, update_ghr_i)][1] :
                    1'b0;

            genvar upd_t;
            for (upd_t = 0; upd_t < TAGE_TABLE_COUNT; upd_t = upd_t + 1) begin : gen_tage_update_read
                assign upd_idx_in[upd_t] =
                    upd_base ^ fold_tage_idx(update_ghr_i, tage_hist_len(upd_t));
                assign upd_tag_in[upd_t] =
                    upd_tag_base ^ fold_tage_tag(update_ghr_i, tage_hist_len(upd_t));
                assign upd_idx[upd_t] = upd_idx_q[upd_t];
                assign upd_tag[upd_t] = upd_tag_q[upd_t];
                assign tage_upd_tag[upd_t] = tage_entry_tag(tage_upd_entry[upd_t]);
                assign tage_upd_ctr[upd_t] = tage_entry_ctr(tage_upd_entry[upd_t]);
                assign tage_upd_useful[upd_t] = tage_entry_useful(tage_upd_entry[upd_t]);
                assign tage_upd_valid[upd_t] = tage_entry_valid(tage_upd_entry[upd_t]);
                assign upd_hit[upd_t] =
                    tage_init_done && tage_upd_valid[upd_t] &&
                    (tage_upd_tag[upd_t] == upd_tag[upd_t]);
                assign upd_hit_vec[upd_t] = upd_hit[upd_t];
                assign upd_ctr_taken_vec[upd_t] = tage_upd_ctr[upd_t][1];
                assign alloc_eligible_vec[upd_t] =
                    !upd_hit[upd_t] &&
                    (!tage_upd_valid[upd_t] ||
                     (tage_upd_useful[upd_t] == 2'b00));

                // Register the fully folded address/tag beside each table.
                // A new training event can replace this metadata every cycle;
                // the previous event writes through the LUTRAM port on the
                // same edge, so adjacent updates to one entry observe the
                // preceding write before their read/modify/write cycle.
                always_ff @(posedge clk) begin
                    upd_idx_q[upd_t] <= upd_idx_in[upd_t];
                    upd_tag_q[upd_t] <= upd_tag_in[upd_t];
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_update_valid_q <= 1'b0;
                end else begin
                    tage_update_valid_q <= tage_update_capture;
                end
            end

            // Snapshot the non-TAGE fallback before this branch updates the
            // BHT.  The TAGE table lookup itself intentionally occurs one
            // cycle later, after the preceding pipelined TAGE write, which
            // preserves in-order semantics for back-to-back training events.
            always_ff @(posedge clk) begin
                tage_real_taken_q <= real_taken_i;
                tage_base_pred_q <= tage_base_pred_in;
            end

            // Resolve both training priorities as static one-hot vectors.
            // The old procedural loops formed one cross-table priority chain
            // per RAM write-enable bit.  These reductions expose the fixed
            // two-to-four-table structure directly to synthesis while keeping
            // the highest-numbered matching/replaceable table policy.
            wire [TAGE_TABLE_COUNT-1:0] provider_sel;
            wire [TAGE_TABLE_COUNT-1:0] alloc_sel;
            wire provider_found;
            wire upd_pred;
            wire tage_update;
            wire tage_miss;
            genvar priority_t;
            for (priority_t = 0;
                 priority_t < TAGE_TABLE_COUNT;
                 priority_t = priority_t + 1) begin : gen_tage_update_priority
                if (priority_t == TAGE_TABLE_COUNT-1) begin : gen_highest
                    assign provider_sel[priority_t] = upd_hit_vec[priority_t];
                    assign alloc_sel[priority_t] =
                        tage_miss && alloc_eligible_vec[priority_t];
                end else begin : gen_lower
                    assign provider_sel[priority_t] =
                        upd_hit_vec[priority_t] &&
                        !(|upd_hit_vec[TAGE_TABLE_COUNT-1:priority_t+1]);
                    assign alloc_sel[priority_t] =
                        tage_miss && alloc_eligible_vec[priority_t] &&
                        !(|alloc_eligible_vec[
                            TAGE_TABLE_COUNT-1:priority_t+1]);
                end
            end

            assign provider_found = |provider_sel;
            assign upd_pred = provider_found ?
                (|(provider_sel & upd_ctr_taken_vec)) : tage_base_pred_q;
            assign tage_update =
                tage_init_done && tage_update_valid_q;
            assign tage_miss = tage_update && (upd_pred != tage_real_taken_q);
            wire [TAGE_TABLE_COUNT-1:0] provider_wr_sel;
            wire [TAGE_TABLE_COUNT-1:0] tage_wr;
            wire [TAGE_ENTRY_WIDTH-1:0] tage_wr_entry [0:TAGE_TABLE_COUNT-1];
            reg [TAGE_TABLE_COUNT-1:0] tage_wr_q;
            reg [TAGE_INDEX_WIDTH-1:0]
                tage_wr_idx_q [0:TAGE_TABLE_COUNT-1];
            reg [TAGE_ENTRY_WIDTH-1:0]
                tage_wr_entry_q [0:TAGE_TABLE_COUNT-1];
            assign provider_wr_sel =
                {TAGE_TABLE_COUNT{tage_update}} & provider_sel;
            assign tage_wr = provider_wr_sel | alloc_sel;

            // Register the complete write decision.  RAM write enables and
            // addresses now come only from this stage; asynchronous table
            // reads, tag comparison, and cross-table priority end at these
            // flops instead of feeding a LUTRAM WE pin in the same cycle.
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_wr_q <= {TAGE_TABLE_COUNT{1'b0}};
                end else if (!tage_init_done) begin
                    tage_wr_q <= {TAGE_TABLE_COUNT{1'b0}};
                end else begin
                    tage_wr_q <= tage_wr;
                end
            end

            genvar table_t;
            for (table_t = 0; table_t < TAGE_TABLE_COUNT; table_t = table_t + 1) begin : gen_tage_table
                wire [TAGE_ENTRY_WIDTH-1:0] provider_wr_entry =
                    pack_tage_entry(
                        1'b1,
                        tage_upd_tag[table_t],
                        (!tage_miss && (upd_pred == tage_real_taken_q)) ?
                            useful_inc(tage_upd_useful[table_t]) :
                            tage_upd_useful[table_t],
                        sat_update(tage_upd_ctr[table_t], tage_real_taken_q));
                wire [TAGE_ENTRY_WIDTH-1:0] alloc_wr_entry =
                    pack_tage_entry(
                        1'b1, upd_tag[table_t], 2'b00,
                        tage_real_taken_q ? STRONG_TAKEN : STRONG_NOT_TAKEN);

                assign tage_wr_entry[table_t] =
                    alloc_sel[table_t] ? alloc_wr_entry :
                    provider_wr_sel[table_t] ? provider_wr_entry :
                    tage_upd_entry[table_t];

                // The payload is meaningful only when the companion
                // tage_wr_q bit is set.  Capture it every cycle so the late
                // provider/allocation decision does not also drive the CE of
                // every wide write-payload register.  Nonblocking semantics
                // keep the previous payload aligned with a preceding asserted
                // tage_wr_q during the physical RAM write edge.
                always_ff @(posedge clk) begin
                    tage_wr_idx_q[table_t] <= upd_idx[table_t];
                    tage_wr_entry_q[table_t] <= tage_wr_entry[table_t];
                end

                enhanced_bpu_tage_lutram #(
                    .ENTRY_WIDTH (TAGE_ENTRY_WIDTH),
                    .INDEX_WIDTH (TAGE_INDEX_WIDTH),
                    .ENTRY_COUNT (TAGE_ENTRIES)
                ) u_tage_lutram (
                    .clk           (clk),
                    .init_done_i   (tage_init_done),
                    .init_idx_i    (tage_init_idx),
                    .pred_idx_i    (tage_idx[table_t]),
                    .alt_pred_idx_i(alt_tage_idx[table_t]),
                    .successor_pred_idx_i(successor_tage_idx[table_t]),
                    .update_idx_i  (upd_idx[table_t]),
                    .write_idx_i   (tage_wr_idx_q[table_t]),
                    .write_enable_i(tage_wr_q[table_t]),
                    .write_entry_i (tage_wr_entry_q[table_t]),
                    .pred_entry_o  (tage_pred_entry[table_t]),
                    .alt_pred_entry_o(alt_tage_pred_entry[table_t]),
                    .successor_pred_entry_o(
                        successor_tage_pred_entry[table_t]),
                    .update_entry_o(tage_upd_entry[table_t])
                );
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
            assign alt_tage_pred_taken =
                alt_bht_weak ? alt_btfn_pred_taken : alt_bht_pred_taken;
            assign successor_tage_pred_taken =
                successor_bht_weak ? successor_btfn_pred_taken :
                                     successor_bht_pred_taken;
            assign tage_normal_hit_context = 4'b0000;
            assign tage_normal_taken_context = 4'b0000;
            assign tage_normal_weak_context = 4'b0000;
            assign tage_normal_useful_zero_context = 4'b0000;
            assign tage_normal_raw_bht_context = 1'b0;
            assign tage_normal_base_context = 1'b0;
            assign tage_alt_hit_context = 4'b0000;
            assign tage_alt_taken_context = 4'b0000;
            assign tage_alt_weak_context = 4'b0000;
            assign tage_alt_useful_zero_context = 4'b0000;
            assign tage_alt_raw_bht_context = 1'b0;
            assign tage_alt_base_context = 1'b0;
            assign tage_successor_hit_context = 4'b0000;
            assign tage_successor_taken_context = 4'b0000;
            assign tage_successor_weak_context = 4'b0000;
            assign tage_successor_useful_zero_context = 4'b0000;
            assign tage_successor_raw_bht_context = 1'b0;
            assign tage_successor_base_context = 1'b0;
            assign lookup_tage_context_direction = 1'b0;
            assign alt_lookup_tage_context_direction = 1'b0;
        end
    endgenerate

    wire base_branch_dir_pred =
        ENABLE_BPU_TAGE ? tage_pred_taken :
        (bht_weak ? btfn_pred_taken : bht_pred_taken);
    wire branch_dir_pred = loop_pred_ready ? loop_pred_taken : base_branch_dir_pred;
    wire alt_base_branch_dir_pred =
        ENABLE_BPU_TAGE ? alt_tage_pred_taken :
        (alt_bht_weak ? alt_btfn_pred_taken : alt_bht_pred_taken);
    wire alt_branch_dir_pred =
        alt_loop_pred_ready ? alt_loop_pred_taken :
                              alt_base_branch_dir_pred;
    wire successor_base_branch_dir_pred =
        ENABLE_BPU_TAGE ? successor_tage_pred_taken :
        (successor_bht_weak ? successor_btfn_pred_taken :
                              successor_bht_pred_taken);
    wire successor_branch_dir_pred =
        successor_loop_pred_ready ? successor_loop_pred_taken :
                                    successor_base_branch_dir_pred;
    wire ras_nonempty = RAS_ENABLED && |ras_sp;
    wire [RAS_PTR_WIDTH-1:0] ras_top_ptr =
        ras_sp - {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
    wire [RAS_INDEX_WIDTH-1:0] ras_top_index =
        ras_nonempty ? ras_top_ptr[RAS_INDEX_WIDTH-1:0] :
                       {RAS_INDEX_WIDTH{1'b0}};
    wire [`INST_ADDR_WIDTH-1:0] ras_target =
        ras_nonempty ? ras_stack[ras_top_index] : btb_hit_target;
    wire [`INST_ADDR_WIDTH-1:0] alt_ras_target =
        ras_nonempty ? ras_stack[ras_top_index] : alt_btb_hit_target;
    reg predict_taken;
    reg predict_branch;
    reg predict_jalr;
    reg [`INST_ADDR_WIDTH-1:0] predict_target;
    reg alt_predict_taken;
    reg alt_predict_branch;
    reg alt_predict_jalr;
    reg [`INST_ADDR_WIDTH-1:0] alt_predict_target;
    wire successor_predict_taken;
    wire successor_predict_branch;
    wire successor_predict_jalr;
    wire fetch_meta_live_taken;
    wire fetch_meta_live_branch;
    wire fetch_meta_live_jalr;

    always_comb begin
        predict_taken = 1'b0;
        predict_branch = 1'b0;
        predict_jalr = 1'b0;
        // The target bus is consumed only when predict_taken is asserted.
        // Keeping the sequential PC on this bus adds an otherwise redundant
        // PC+4/BTB-target mux in front of the IFU's own taken select.
        predict_target = btb_hit_target;

        if (btb_hit) begin
            unique case (btb_hit_kind)
                `BPKIND_BRANCH: begin
                    predict_taken = branch_dir_pred;
                    predict_branch = branch_dir_pred;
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

    always_comb begin
        alt_predict_taken = 1'b0;
        alt_predict_branch = 1'b0;
        alt_predict_jalr = 1'b0;
        alt_predict_target = alt_btb_hit_target;

        if (alt_btb_hit) begin
            unique case (alt_btb_hit_kind)
                `BPKIND_BRANCH: begin
                    alt_predict_taken = alt_branch_dir_pred;
                    alt_predict_branch = alt_branch_dir_pred;
                end
                `BPKIND_JAL,
                `BPKIND_CALL: begin
                    alt_predict_taken = 1'b1;
                    alt_predict_target = alt_btb_hit_target;
                end
                `BPKIND_RET: begin
                    alt_predict_taken = 1'b1;
                    alt_predict_jalr = 1'b1;
                    alt_predict_target = alt_ras_target;
                end
                `BPKIND_INDIRECT,
                `BPKIND_ICALL: begin
                    alt_predict_taken = 1'b1;
                    alt_predict_jalr = 1'b1;
                    alt_predict_target = alt_btb_hit_target;
                end
                default: begin
                end
            endcase
        end
    end

    // Decode the successor BTB once at the final boundary.  In particular,
    // successor_branch_dir_pred no longer contains a second copy of the tag
    // hit/kind decision, so the tag comparator feeds one shallow qualifier
    // instead of a qualifier -> direction mux -> qualifier cascade.
    wire successor_is_branch = successor_btb_hit &&
        (successor_btb_hit_kind == `BPKIND_BRANCH);
    wire successor_is_jal = successor_btb_hit &&
        ((successor_btb_hit_kind == `BPKIND_JAL) ||
         (successor_btb_hit_kind == `BPKIND_CALL));
    wire successor_is_ret = successor_btb_hit &&
        (successor_btb_hit_kind == `BPKIND_RET);
    wire successor_is_indirect = successor_btb_hit &&
        ((successor_btb_hit_kind == `BPKIND_INDIRECT) ||
         (successor_btb_hit_kind == `BPKIND_ICALL));
    wire predict_is_branch = btb_hit &&
        (btb_hit_kind == `BPKIND_BRANCH);
    wire predict_is_unconditional = btb_hit &&
        ((btb_hit_kind == `BPKIND_JAL) ||
         (btb_hit_kind == `BPKIND_CALL) ||
         (btb_hit_kind == `BPKIND_RET) ||
         (btb_hit_kind == `BPKIND_INDIRECT) ||
         (btb_hit_kind == `BPKIND_ICALL));
    wire alt_predict_is_branch = alt_btb_hit &&
        (alt_btb_hit_kind == `BPKIND_BRANCH);
    wire alt_predict_is_unconditional = alt_btb_hit &&
        ((alt_btb_hit_kind == `BPKIND_JAL) ||
         (alt_btb_hit_kind == `BPKIND_CALL) ||
         (alt_btb_hit_kind == `BPKIND_RET) ||
         (alt_btb_hit_kind == `BPKIND_INDIRECT) ||
         (alt_btb_hit_kind == `BPKIND_ICALL));
    wire successor_branch_taken =
        successor_is_branch && successor_branch_dir_pred;

    assign successor_predict_taken = successor_branch_taken ||
        successor_is_jal || successor_is_ret || successor_is_indirect;
    assign successor_predict_branch = successor_branch_taken;
    assign successor_predict_jalr =
        successor_is_ret || successor_is_indirect;
    generate
        if (!ENABLE_C) begin : gen_sequential_lookahead
            reg                        lookup_pred_valid_r;
            reg [`INST_ADDR_WIDTH-1:0] lookup_pred_pc_r;
            reg [`INST_ADDR_WIDTH-1:0] lookup_pred_sequential_r;
            // Capture BTB control and branch direction in parallel.  The
            // registered Q-side reconstruction is exactly the former taken
            // and branch payload, while neither D input contains both the
            // TAGE provider network and the final BTB kind/hit decode.
            // Capture the init-qualified BTB valid plus raw tag-match/class
            // outputs in parallel.  The Q-side qualifier reconstructs the
            // exact hit-qualified class in one LUT, while no D endpoint
            // contains both the tag comparator and class/selected-lane decode.
            reg                        lookup_pred_btb_valid_r;
            reg                        lookup_pred_btb_tag_match_r;
            reg                        lookup_pred_unconditional_kind_r;
            reg                        lookup_pred_branch_kind_r;
            reg                        lookup_pred_direction_r;
            reg [TAGE_LOOKUP_CONTEXT_WIDTH-1:0]
                                       lookup_tage_normal_context_r;
            reg [TAGE_LOOKUP_CONTEXT_WIDTH-1:0]
                                       lookup_tage_successor_context_r;
            reg                        lookup_tage_successor_selected_r;
            // Store the raw indirect class beside the hit-qualified
            // unconditional token.  Qualifying the two registered Q bits is
            // equivalent to the former D-side tag-hit/class decode, but keeps
            // the BTB tag comparator out of this endpoint.
            reg                        lookup_pred_jalr_kind_r;
            reg [`INST_ADDR_WIDTH-1:0] lookup_pred_target_r;
            // Return targets are banked separately from the BTB target.  The
            // one-bit selector is meaningful only with lookup_pred_taken_r;
            // keeping the RAS/BTB choice out of the wide target D cone avoids
            // putting the successor tag compare in front of 32 endpoints.
            reg [`INST_ADDR_WIDTH-1:0] lookup_pred_return_target_r;
            reg                        lookup_pred_return_kind_r;
            reg [BTB_INDEX_WIDTH-1:0]
                                       lookup_pred_target_btb_idx_r;
            reg [BTB_INDEX_WIDTH-1:0]
                                       lookup_pred_return_btb_idx_r;
            reg [GHR_WIDTH-1:0]        lookup_pred_ghr_r;
            reg                        alt_lookup_pred_valid_r;
            reg [`INST_ADDR_WIDTH-1:0] alt_lookup_pred_pc_r;
            reg [`INST_ADDR_WIDTH-1:0] alt_lookup_pred_sequential_r;
            // The alternate request arrives from a registered dispatch
            // payload, but its asynchronous TAGE lookup used to run through
            // the complete provider and BTB decode before these two payload
            // bits.  Capture the raw direction context and BTB class in
            // parallel, just like the normal lookahead lane, then reconstruct
            // taken/branch from their Q outputs without adding a visible stage.
            reg                        alt_lookup_pred_btb_valid_r;
            reg                        alt_lookup_pred_btb_tag_match_r;
            reg                        alt_lookup_pred_unconditional_kind_r;
            reg                        alt_lookup_pred_branch_kind_r;
            reg                        alt_lookup_pred_direction_r;
            reg [TAGE_LOOKUP_CONTEXT_WIDTH-1:0]
                                       alt_lookup_tage_context_r;
            reg                        alt_lookup_pred_jalr_kind_r;
            reg [`INST_ADDR_WIDTH-1:0] alt_lookup_pred_target_r;
            reg [GHR_WIDTH-1:0]        alt_lookup_pred_ghr_r;
            reg                        alt_lookup_selected_r;
            // This duplicate is intentionally unreset: it is ignored until
            // its companion valid token is selected, and omitting reset keeps
            // the RAM-facing copy distinct from the resettable architectural
            // prediction payload without implementation-only attributes.
            reg [`INST_ADDR_WIDTH-1:0] alt_successor_lookup_pc_r;
            reg [BTB_INDEX_WIDTH-1:0]
                                       alt_successor_lookup_btb_idx_r;

            // A normal recovery is visible here only after the IFU PC
            // boundary has registered both its control token and destination
            // PC.  It masks the stale lane for one cycle and queries the
            // repaired PC's registered +4 successor.  Direct conditional
            // recoveries never assert this token and continue to use the
            // parallel alternate lane without a bubble.
            wire lookup_match = lookup_pred_valid_r &&
                                !lookup_recovery_valid_i;
            wire alt_lookup_match = alt_lookup_selected_r &&
                                    alt_lookup_pred_valid_r &&
                                    !lookup_recovery_valid_i;
            wire use_alt_lookup = alt_lookup_selected_r &&
                                  !lookup_recovery_valid_i;
            assign lookup_tage_normal_context_bank =
                lookup_tage_normal_context_r;
            assign lookup_tage_successor_context_bank =
                lookup_tage_successor_context_r;
            assign alt_lookup_tage_context_bank =
                alt_lookup_tage_context_r;
            assign lookup_tage_successor_selected_bank =
                lookup_tage_successor_selected_r;
            wire selected_lookup_match = use_alt_lookup ?
                alt_lookup_match : lookup_match;
            wire lookup_pred_retimed_direction = ENABLE_BPU_TAGE ?
                (lookup_loop_ready_context ? lookup_loop_taken_context :
                                             lookup_tage_context_direction) :
                lookup_pred_direction_r;
            wire lookup_pred_hit_r = lookup_pred_btb_valid_r &&
                lookup_pred_btb_tag_match_r;
            wire lookup_pred_unconditional_r = lookup_pred_hit_r &&
                lookup_pred_unconditional_kind_r;
            wire lookup_pred_branch_r =
                lookup_pred_hit_r && lookup_pred_branch_kind_r &&
                lookup_pred_retimed_direction;
            wire lookup_pred_taken_r =
                lookup_pred_unconditional_r || lookup_pred_branch_r;
            wire alt_lookup_pred_retimed_direction = ENABLE_BPU_TAGE ?
                (alt_lookup_loop_ready_context ?
                    alt_lookup_loop_taken_context :
                    alt_lookup_tage_context_direction) :
                alt_lookup_pred_direction_r;
            wire alt_lookup_pred_hit_r = alt_lookup_pred_btb_valid_r &&
                alt_lookup_pred_btb_tag_match_r;
            wire alt_lookup_pred_unconditional_r = alt_lookup_pred_hit_r &&
                alt_lookup_pred_unconditional_kind_r;
            wire alt_lookup_pred_branch_r =
                alt_lookup_pred_hit_r && alt_lookup_pred_branch_kind_r &&
                alt_lookup_pred_retimed_direction;
            wire alt_lookup_pred_taken_r =
                alt_lookup_pred_unconditional_r ||
                alt_lookup_pred_branch_r;
            wire selected_lookup_taken = use_alt_lookup ?
                alt_lookup_pred_taken_r : lookup_pred_taken_r;
            wire selected_lookup_branch = use_alt_lookup ?
                alt_lookup_pred_branch_r : lookup_pred_branch_r;
            wire lookup_pred_jalr_r = lookup_pred_unconditional_r &&
                lookup_pred_jalr_kind_r;
            wire alt_lookup_pred_jalr_r =
                alt_lookup_pred_unconditional_r &&
                alt_lookup_pred_jalr_kind_r;
            wire selected_lookup_jalr = use_alt_lookup ?
                alt_lookup_pred_jalr_r : lookup_pred_jalr_r;
            wire lookup_pred_return_selected_r =
                lookup_pred_unconditional_r &&
                lookup_pred_return_kind_r;
            wire [`INST_ADDR_WIDTH-1:0] normal_lookup_target =
                lookup_pred_return_selected_r ?
                    lookup_pred_return_target_r : lookup_pred_target_r;
            wire [`INST_ADDR_WIDTH-1:0] selected_lookup_target =
                use_alt_lookup ? alt_lookup_pred_target_r :
                                 normal_lookup_target;
            wire [`INST_ADDR_WIDTH-1:0] normal_lookup_sequential =
                lookup_recovery_valid_i ?
                    lookup_recovery_sequential_i :
                    lookup_pred_sequential_r;
            wire [`INST_ADDR_WIDTH-1:0] selected_lookup_sequential =
                use_alt_lookup ? alt_lookup_pred_sequential_r :
                                 normal_lookup_sequential;
            wire [GHR_WIDTH-1:0] selected_lookup_ghr = use_alt_lookup ?
                alt_lookup_pred_ghr_r : lookup_pred_ghr_r;
            wire use_lookup = pc_valid_i && selected_lookup_match;

            // Read both registered successor candidates in parallel.  The
            // current prediction's taken/valid token then selects only the
            // two already-computed payloads at this destination register
            // edge; it no longer selects a RAM address and traverses TAGE.
            assign predictor_pc = selected_lookup_sequential;
            assign successor_predictor_pc = selected_lookup_target;
            // The return target is banked separately from the raw BTB target.
            // Select the already-registered Q-side target for the successor
            // RAM address so the captured prediction payload follows the same
            // PC as capture_predictor_pc.  This does not restore the live
            // RAS/tag/kind mux to the wide prediction payload D cone.
            assign successor_predictor_lookup_pc = use_alt_lookup ?
                alt_successor_lookup_pc_r : normal_lookup_target;
            wire [BTB_INDEX_WIDTH-1:0] normal_successor_btb_idx =
                lookup_pred_return_selected_r ?
                    lookup_pred_return_btb_idx_r :
                    lookup_pred_target_btb_idx_r;
            assign successor_btb_idx = use_alt_lookup ?
                alt_successor_lookup_btb_idx_r :
                normal_successor_btb_idx;
            wire capture_successor_lane =
                selected_lookup_match && selected_lookup_taken;
            wire [`INST_ADDR_WIDTH-1:0] capture_predictor_pc =
                capture_successor_lane ? successor_predictor_pc : predictor_pc;
            wire [`INST_ADDR_WIDTH-1:0] predictor_sequential_pc =
                predictor_pc + `INST_ADDR_WIDTH'd4;
            wire [`INST_ADDR_WIDTH-1:0] successor_predictor_sequential_pc =
                successor_predictor_pc + `INST_ADDR_WIDTH'd4;
            wire [`INST_ADDR_WIDTH-1:0] capture_predictor_sequential_pc =
                capture_successor_lane ? successor_predictor_sequential_pc :
                                         predictor_sequential_pc;
            wire capture_predict_btb_valid = btb_init_done &&
                (capture_successor_lane ? successor_btb_hit_valid :
                                          btb_hit_valid);
            wire capture_predict_btb_tag_match = capture_successor_lane ?
                successor_btb_tag_match : btb_tag_match;
            wire capture_predict_hit = capture_predict_btb_valid &&
                capture_predict_btb_tag_match;
            wire capture_predict_unconditional_kind =
                capture_successor_lane ?
                    ((successor_btb_hit_kind == `BPKIND_JAL) ||
                     (successor_btb_hit_kind == `BPKIND_CALL) ||
                     (successor_btb_hit_kind == `BPKIND_RET) ||
                     (successor_btb_hit_kind == `BPKIND_INDIRECT) ||
                     (successor_btb_hit_kind == `BPKIND_ICALL)) :
                    ((btb_hit_kind == `BPKIND_JAL) ||
                     (btb_hit_kind == `BPKIND_CALL) ||
                     (btb_hit_kind == `BPKIND_RET) ||
                     (btb_hit_kind == `BPKIND_INDIRECT) ||
                     (btb_hit_kind == `BPKIND_ICALL));
            wire capture_predict_branch_kind = capture_successor_lane ?
                (successor_btb_hit_kind == `BPKIND_BRANCH) :
                (btb_hit_kind == `BPKIND_BRANCH);
            wire capture_predict_direction = capture_successor_lane ?
                successor_branch_dir_pred : branch_dir_pred;
            wire capture_predict_unconditional = capture_predict_hit &&
                capture_predict_unconditional_kind;
            wire capture_predict_branch = capture_predict_hit &&
                capture_predict_branch_kind && capture_predict_direction;
            wire capture_predict_jalr_kind = capture_successor_lane ?
                ((successor_btb_hit_kind == `BPKIND_RET) ||
                 (successor_btb_hit_kind == `BPKIND_INDIRECT) ||
                 (successor_btb_hit_kind == `BPKIND_ICALL)) :
                ((btb_hit_kind == `BPKIND_RET) ||
                 (btb_hit_kind == `BPKIND_INDIRECT) ||
                 (btb_hit_kind == `BPKIND_ICALL));
            // Capture the raw BTB target in the wide bank for both lookup
            // lanes.  A RET selects the parallel registered RAS bank on the
            // following cycle.  This keeps the normal tag/kind/return decode
            // out of all 32 target D inputs, just as the successor lane does.
            // The kind-only successor selector is safe on a tag miss:
            // successor_predict_taken is then false, so every target output
            // and the next successor lane are architecturally ignored.
            wire [`INST_ADDR_WIDTH-1:0] capture_predict_target =
                capture_successor_lane ? successor_btb_hit_target :
                                         btb_hit_target;
            wire capture_predict_return_kind = ras_nonempty &&
                (capture_successor_lane ?
                    (successor_btb_hit_kind == `BPKIND_RET) :
                    (btb_hit_kind == `BPKIND_RET));
            wire capture_predict_return = capture_predict_unconditional &&
                capture_predict_return_kind;

            // Capture the alternate target beside the successor memories as
            // soon as dispatch presents its registered alternate lane.  The
            // later resolved-branch token selects this already-local address;
            // it never enables or writes this wide register bank.
            always_ff @(posedge clk) begin
                if (lookahead_alt_valid_i) begin
                    alt_successor_lookup_pc_r <= alt_predict_target;
                    alt_successor_lookup_btb_idx_r <=
                        make_btb_index(alt_predict_target);
                end
            end

            // All RAM addresses are formed before branch resolution.  The
            // sequential/taken lanes follow registered IFU speculation,
            // while the alternate lane reads the opposite direct-conditional
            // PC from dispatch payload registers.  A non-alternate
            // architectural redirect is first localized at the IFU PC
            // register and cannot feed BPU state or a RAM address in its
            // resolving cycle.
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    lookup_pred_valid_r <= 1'b0;
                    lookup_pred_pc_r <= `PC_RESET_ADDR;
                    lookup_pred_sequential_r <=
                        `PC_RESET_ADDR + `INST_ADDR_WIDTH'd4;
                    lookup_pred_btb_valid_r <= 1'b0;
                    lookup_pred_btb_tag_match_r <= 1'b0;
                    lookup_pred_unconditional_kind_r <= 1'b0;
                    lookup_pred_branch_kind_r <= 1'b0;
                    lookup_pred_direction_r <= 1'b0;
                    lookup_tage_normal_context_r <=
                        {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                    lookup_tage_successor_context_r <=
                        {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                    lookup_tage_successor_selected_r <= 1'b0;
                    lookup_pred_jalr_kind_r <= 1'b0;
                    lookup_pred_target_r <=
                        `PC_RESET_ADDR + `INST_ADDR_WIDTH'd4;
                    lookup_pred_return_kind_r <= 1'b0;
                    lookup_pred_target_btb_idx_r <= make_btb_index(
                        `PC_RESET_ADDR + `INST_ADDR_WIDTH'd4);
                    lookup_pred_return_btb_idx_r <= make_btb_index(
                        `PC_RESET_ADDR + `INST_ADDR_WIDTH'd4);
                    lookup_pred_ghr_r <= {GHR_WIDTH{1'b0}};
                    alt_lookup_pred_valid_r <= 1'b0;
                    alt_lookup_pred_pc_r <= {`INST_ADDR_WIDTH{1'b0}};
                    alt_lookup_pred_sequential_r <=
                        `PC_RESET_ADDR + `INST_ADDR_WIDTH'd4;
                    alt_lookup_pred_btb_valid_r <= 1'b0;
                    alt_lookup_pred_btb_tag_match_r <= 1'b0;
                    alt_lookup_pred_unconditional_kind_r <= 1'b0;
                    alt_lookup_pred_branch_kind_r <= 1'b0;
                    alt_lookup_pred_direction_r <= 1'b0;
                    alt_lookup_tage_context_r <=
                        {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                    alt_lookup_pred_jalr_kind_r <= 1'b0;
                    alt_lookup_pred_target_r <=
                        `PC_RESET_ADDR + `INST_ADDR_WIDTH'd4;
                    alt_lookup_pred_ghr_r <= {GHR_WIDTH{1'b0}};
                    alt_lookup_selected_r <= 1'b0;
                end else begin
                    // Reset is the only invalid state.  Raw redirect control
                    // is absent from this D input; the registered recovery
                    // token masks the stale lane combinationally until the
                    // local payload below has been repaired.
                    lookup_pred_valid_r <= 1'b1;
                    if (lookup_advance_i) begin
                        lookup_pred_pc_r <= capture_predictor_pc;
                    end else if (lookup_recovery_valid_i) begin
                        lookup_pred_pc_r <= pc_i;
                    end
                    // The wide normal prediction payload follows only the
                    // accepted-request enable.  Its contents are irrelevant
                    // when a simultaneous recovery clears the valid token, so
                    // allowing that dead payload to update removes the late
                    // redirect from every payload CE without changing the
                    // visible prediction.  If the registered recovery request
                    // is held, install an explicit safe fall-through payload;
                    // an advancing request instead captures the prediction
                    // already queried at the repaired PC's +4 successor.
                    if (lookup_advance_i) begin
                        lookup_pred_sequential_r <=
                            capture_predictor_sequential_pc;
                        lookup_pred_btb_valid_r <=
                            capture_predict_btb_valid;
                        lookup_pred_btb_tag_match_r <=
                            capture_predict_btb_tag_match;
                        lookup_pred_unconditional_kind_r <=
                            capture_predict_unconditional_kind;
                        lookup_pred_branch_kind_r <=
                            capture_predict_branch_kind;
                        lookup_pred_direction_r <=
                            capture_predict_direction;
                        lookup_tage_normal_context_r <= {
                            tage_normal_hit_context,
                            tage_normal_taken_context,
                            tage_normal_weak_context,
                            tage_normal_useful_zero_context,
                            tage_normal_raw_bht_context,
                            tage_normal_base_context,
                            loop_pred_ready,
                            loop_pred_taken
                        };
                        lookup_tage_successor_context_r <= {
                            tage_successor_hit_context,
                            tage_successor_taken_context,
                            tage_successor_weak_context,
                            tage_successor_useful_zero_context,
                            tage_successor_raw_bht_context,
                            tage_successor_base_context,
                            successor_loop_pred_ready,
                            successor_loop_pred_taken
                        };
                        lookup_tage_successor_selected_r <=
                            capture_successor_lane;
                        lookup_pred_jalr_kind_r <=
                            capture_predict_jalr_kind;
                        lookup_pred_target_r <= capture_predict_target;
                        lookup_pred_target_btb_idx_r <=
                            make_btb_index(capture_predict_target);
                        lookup_pred_return_target_r <=
                            ras_stack[ras_top_index];
                        lookup_pred_return_btb_idx_r <=
                            make_btb_index(ras_stack[ras_top_index]);
                        lookup_pred_return_kind_r <=
                            capture_predict_return_kind;
                        lookup_pred_ghr_r <= predictor_ghr;
                    end else if (lookup_recovery_valid_i) begin
                        lookup_pred_sequential_r <=
                            lookup_recovery_sequential_i;
                        lookup_pred_btb_valid_r <= 1'b0;
                        lookup_pred_btb_tag_match_r <= 1'b0;
                        lookup_pred_unconditional_kind_r <= 1'b0;
                        lookup_pred_branch_kind_r <= 1'b0;
                        lookup_pred_direction_r <= 1'b0;
                        lookup_tage_normal_context_r <=
                            {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                        lookup_tage_successor_context_r <=
                            {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                        lookup_tage_successor_selected_r <= 1'b0;
                        lookup_pred_jalr_kind_r <= 1'b0;
                        lookup_pred_target_r <=
                            lookup_recovery_sequential_i;
                        lookup_pred_target_btb_idx_r <= make_btb_index(
                            lookup_recovery_sequential_i);
                        lookup_pred_return_btb_idx_r <= make_btb_index(
                            lookup_recovery_sequential_i);
                        lookup_pred_return_kind_r <= 1'b0;
                        lookup_pred_ghr_r <= ghr;
                    end
                    if (lookahead_alt_select_i) begin
                        alt_lookup_selected_r <= 1'b1;
                    end else if (lookup_recovery_valid_i ||
                                 lookup_advance_i) begin
                        alt_lookup_selected_r <= 1'b0;
                    end
                    if (lookahead_alt_valid_i) begin
                        // A direct redirect has priority over a simultaneous
                        // AXI hold, just like the architectural PC.  Otherwise
                        // retain this payload while held; it may be the only
                        // matching prediction after an alternate redirect.
                        alt_lookup_pred_valid_r <= 1'b1;
                        alt_lookup_pred_pc_r <= alternate_predictor_pc;
                        alt_lookup_pred_sequential_r <=
                            alternate_predictor_pc + `INST_ADDR_WIDTH'd4;
                        alt_lookup_pred_btb_valid_r <=
                            btb_init_done && alt_btb_hit_valid;
                        alt_lookup_pred_btb_tag_match_r <=
                            alt_btb_tag_match;
                        alt_lookup_pred_unconditional_kind_r <=
                            (alt_btb_hit_kind == `BPKIND_JAL) ||
                            (alt_btb_hit_kind == `BPKIND_CALL) ||
                            (alt_btb_hit_kind == `BPKIND_RET) ||
                            (alt_btb_hit_kind == `BPKIND_INDIRECT) ||
                            (alt_btb_hit_kind == `BPKIND_ICALL);
                        alt_lookup_pred_branch_kind_r <=
                            (alt_btb_hit_kind == `BPKIND_BRANCH);
                        alt_lookup_pred_direction_r <=
                            alt_branch_dir_pred;
                        alt_lookup_tage_context_r <= {
                            tage_alt_hit_context,
                            tage_alt_taken_context,
                            tage_alt_weak_context,
                            tage_alt_useful_zero_context,
                            tage_alt_raw_bht_context,
                            tage_alt_base_context,
                            alt_loop_pred_ready,
                            alt_loop_pred_taken
                        };
                        alt_lookup_pred_jalr_kind_r <=
                            (alt_btb_hit_kind == `BPKIND_RET) ||
                            (alt_btb_hit_kind == `BPKIND_INDIRECT) ||
                            (alt_btb_hit_kind == `BPKIND_ICALL);
                        alt_lookup_pred_target_r <= alt_predict_target;
                        alt_lookup_pred_ghr_r <= alternate_predictor_ghr;
                    end else if (lookup_advance_i) begin
                        alt_lookup_pred_valid_r <= 1'b0;
                    end
                end
            end


            assign branch_taken_o = use_lookup && selected_lookup_taken;
            assign branch_addr_o = selected_lookup_match ?
                                   selected_lookup_target :
                                   (pc_i + `INST_ADDR_WIDTH'd4);
            assign lookahead_taken_o = selected_lookup_match &&
                                       selected_lookup_taken;
            // Consumed only with lookahead_taken_o.  The sequential lane has
            // its own registered bus, so a miss must not reintroduce pc+4 on
            // this target bus ahead of the next predictor lookup.
            assign lookahead_target_o = selected_lookup_target;
            assign lookahead_sequential_o = selected_lookup_sequential;
            assign pred_taken_o = use_lookup && selected_lookup_taken;
            assign is_pred_branch_o = use_lookup && selected_lookup_branch;
            assign is_pred_jalr_o = use_lookup && selected_lookup_jalr;
            // An accepted non-redirect request has pc_valid_i asserted, so
            // these ungated tokens are identical to the architectural
            // prediction metadata written for that request.  During a late
            // redirect the AXI address slot is invalidated at the same edge;
            // letting that dead slot capture the registered tokens keeps the
            // redirect-valid cone away from every metadata RAM data input.
            assign fetch_meta_live_taken =
                selected_lookup_match && selected_lookup_taken;
            assign fetch_meta_live_branch =
                selected_lookup_match && selected_lookup_branch;
            assign fetch_meta_live_jalr =
                selected_lookup_match && selected_lookup_jalr;
            assign pred_target_o = selected_lookup_match ?
                                   selected_lookup_target :
                                   (pc_i + `INST_ADDR_WIDTH'd4);
            assign pred_ghr_o = selected_lookup_match ?
                                selected_lookup_ghr : ghr;
        end else begin : gen_direct_c_prediction
            assign predictor_pc = pc_i;
            assign lookup_tage_normal_context_bank =
                {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
            assign lookup_tage_successor_context_bank =
                {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
            assign alt_lookup_tage_context_bank =
                {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
            assign lookup_tage_successor_selected_bank = 1'b0;
            assign successor_predictor_pc = pc_i;
            assign successor_predictor_lookup_pc = pc_i;
            assign successor_btb_idx = make_btb_index(pc_i);
            assign branch_taken_o = pc_valid_i && predict_taken;
            assign branch_addr_o = predict_target;
            assign lookahead_taken_o = predict_taken;
            assign lookahead_target_o = predict_target;
            assign lookahead_sequential_o =
                pc_i + `INST_ADDR_WIDTH'd4;
            assign pred_taken_o = pc_valid_i && predict_taken;
            assign is_pred_branch_o = pc_valid_i && predict_branch;
            assign is_pred_jalr_o = pc_valid_i && predict_jalr;
            assign fetch_meta_live_taken = predict_taken;
            assign fetch_meta_live_branch = predict_branch;
            assign fetch_meta_live_jalr = predict_jalr;
            assign pred_target_o = predict_target;
            assign pred_ghr_o = ghr;
        end
    endgenerate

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
                fetch_meta_live_taken,
                fetch_meta_live_branch,
                fetch_meta_live_jalr,
                pred_target_o,
                pred_ghr_o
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
        make_btb_index(update_pc_i);
    wire [BTB_TAG_WIDTH-1:0] update_btb_tag =
        update_pc_i[`INST_ADDR_WIDTH-1:BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] update_btb_entry =
        {(update_kind_i != `BPKIND_INVALID),
         update_backward_i, update_btb_tag, update_kind_i, update_target_i};
    wire [BHT_INDEX_WIDTH-1:0] update_bht_idx =
        make_bht_index(update_pc_i, update_ghr_i);
    wire update_is_branch = update_valid_i && (update_kind_i == `BPKIND_BRANCH);
    wire update_is_control = update_valid_i && (update_kind_i != `BPKIND_INVALID);
    wire update_backward = update_backward_i;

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
            bht_alt[bht_init_idx] <= WEAK_NOT_TAKEN;
            bht_successor[bht_init_idx] <= WEAK_NOT_TAKEN;
        end else if (update_is_branch) begin
            bht[update_bht_idx] <= sat_update(bht[update_bht_idx], real_taken_i);
            bht_alt[update_bht_idx] <=
                sat_update(bht_alt[update_bht_idx], real_taken_i);
            bht_successor[update_bht_idx] <=
                sat_update(bht_successor[update_bht_idx], real_taken_i);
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
            btb_alt_entry[btb_init_idx] <= {BTB_ENTRY_WIDTH{1'b0}};
            btb_successor_entry[btb_init_idx] <=
                {BTB_ENTRY_WIDTH{1'b0}};
        end else if (update_valid_i &&
                     ((update_kind_i != `BPKIND_BRANCH) || real_taken_i)) begin
            btb_entry[update_btb_idx] <= update_btb_entry;
            btb_alt_entry[update_btb_idx] <= update_btb_entry;
            btb_successor_entry[update_btb_idx] <= update_btb_entry;
        end

        if (RAS_ENABLED && update_valid_i &&
            ((update_kind_i == `BPKIND_CALL) ||
             (update_kind_i == `BPKIND_ICALL))) begin
            ras_stack[ras_sp[RAS_INDEX_WIDTH-1:0]] <= update_next_i;
        end
    end
endmodule
