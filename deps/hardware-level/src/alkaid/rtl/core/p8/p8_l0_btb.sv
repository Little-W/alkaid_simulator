`default_nettype none

// ============================================================================
// Module: p8_l0_btb
// Description: Lightweight L0 Branch Target Buffer (BTB) for the 8-stage,
//              3-wide superscalar A520 core (IF1 zero-bubble prediction).
//              Configurable entries (default 32 entries: 16 sets x 2-way,
//              also supports P_NUM_WAYS = 1 direct-mapped) with 16-byte fetch
//              block indexing, partial block tag (default 16 bits), and 3-bit
//              intra-block branch offset (PC[3:1]) so multiple RVC branches
//              within the same 16B fetch block coexist across Way 0 and Way 1.
//              Combinational lookup in IF1 picks the earliest valid matching
//              way with br_offset >= i_req_pc[3:1]; registered update from
//              EX1/IF2 matches exact (valid && tag == upd_tag && off == upd_off).
// ============================================================================
module p8_l0_btb #(
    parameter int P_XLEN        = p8_pkg::p_xlen,
    parameter int P_NUM_ENTRIES = 32,
    parameter int P_NUM_WAYS    = 2,
    parameter int P_TAG_BITS    = 16
) (
    input  wire logic                clk,
    input  wire logic                rst_n,

    // Global flush / invalidate (e.g. fence.i / sfence.vma)
    input  wire logic                i_flush,

    // IF1 zero-bubble lookup port (combinational read)
    input  wire logic                i_req_valid,
    input  wire logic [P_XLEN-1:0]   i_req_pc,
    output logic                o_pred_hit,
    output logic                o_pred_taken,
    output logic [P_XLEN-1:0]   o_pred_target,

    // EX1 / IF2 branch resolution update port (registered write)
    input  wire logic                i_upd_valid,
    input  wire logic [P_XLEN-1:0]   i_upd_pc,
    input  wire logic                i_upd_taken,
    input  wire logic                i_upd_is_uncond,
    input  wire logic [P_XLEN-1:0]   i_upd_target
);

    // ------------------------------------------------------------------------
    // Local parameters (16-byte fetch block indexing + 3-bit halfword offset)
    // ------------------------------------------------------------------------
    localparam int p_num_sets  = P_NUM_ENTRIES / P_NUM_WAYS;
    localparam int p_idx_w     = (p_num_sets > 1) ? $clog2(p_num_sets) : 1;
    localparam int p_set_lsb   = 4; // 16-byte fetch block alignment
    localparam int p_tag_lsb   = (p_num_sets > 1) ? (p_set_lsb + p_idx_w) : p_set_lsb;
    localparam int p_max_tag_w = P_XLEN - p_tag_lsb;
    localparam int p_tag_w     = (P_TAG_BITS < p_max_tag_w) ? P_TAG_BITS : p_max_tag_w;
    localparam int p_tgt_w     = P_XLEN - 1; // Target bit 0 is always 0
    localparam int p_off_w     = 3;          // Halfword offset within 16B block: PC[3:1]

    // ------------------------------------------------------------------------
    // Unused bits (PC/target LSB bit 0 and upper PC bits beyond partial tag)
    // ------------------------------------------------------------------------
    logic unused_pc_bits;
    generate
        if ((p_tag_lsb + p_tag_w) < P_XLEN) begin : g_unused_hi_pc
            assign unused_pc_bits = i_req_pc[0] ^ i_upd_pc[0] ^ i_upd_target[0] ^
                                    (^i_req_pc[P_XLEN-1:p_tag_lsb+p_tag_w]) ^
                                    (^i_upd_pc[P_XLEN-1:p_tag_lsb+p_tag_w]);
        end
        else begin : g_no_unused_hi_pc
            assign unused_pc_bits = i_req_pc[0] ^ i_upd_pc[0] ^ i_upd_target[0];
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Index, offset, tag & target extraction
    // ------------------------------------------------------------------------
    logic [p_idx_w-1:0] req_idx;
    logic [p_idx_w-1:0] upd_idx;
    logic [p_off_w-1:0] req_off;
    logic [p_off_w-1:0] upd_off;
    logic [p_tag_w-1:0] req_tag;
    logic [p_tag_w-1:0] upd_tag;
    logic [p_tgt_w-1:0] upd_tgt;

    assign req_idx = (p_num_sets > 1) ? i_req_pc[p_set_lsb +: p_idx_w] : '0;
    assign upd_idx = (p_num_sets > 1) ? i_upd_pc[p_set_lsb +: p_idx_w] : '0;
    assign req_off = i_req_pc[3:1];
    assign upd_off = i_upd_pc[3:1];
    assign req_tag = i_req_pc[p_tag_lsb +: p_tag_w];
    assign upd_tag = i_upd_pc[p_tag_lsb +: p_tag_w];
    assign upd_tgt = i_upd_target[P_XLEN-1:1];

    // ------------------------------------------------------------------------
    // Saturating 2-bit counter helper
    // ------------------------------------------------------------------------
    function automatic logic [1:0] sat_upd(
        input logic [1:0] cur_ctr,
        input logic       taken
    );
        begin
            if (taken) begin
                sat_upd = (cur_ctr == 2'b11) ? 2'b11 : (cur_ctr + 2'd1);
            end
            else begin
                sat_upd = (cur_ctr == 2'b00) ? 2'b00 : (cur_ctr - 2'd1);
            end
        end
    endfunction

    // ------------------------------------------------------------------------
    // Storage arrays & Lookup / Update logic (Direct-Mapped or 2-Way)
    // ------------------------------------------------------------------------
    generate
        if (P_NUM_WAYS == 1) begin : g_direct_mapped
            localparam int p_entry_w = p_tag_w + p_off_w + p_tgt_w + 2;

            logic [p_num_sets-1:0] valid_q;
            logic [p_num_sets-1:0] uncond_q;
            logic [p_entry_w-1:0]  entry_q [0:p_num_sets-1];

            logic [p_entry_w-1:0]  rd_entry;
            logic [p_tag_w-1:0]    rd_tag;
            logic [p_off_w-1:0]    rd_off;
            logic [p_tgt_w-1:0]    rd_tgt;
            logic [1:0]            rd_ctr;
            logic                  rd_v;
            logic                  rd_uncond;
            logic                  req_hit;

            assign rd_entry  = entry_q[req_idx];
            assign {rd_tag, rd_off, rd_tgt, rd_ctr} = rd_entry;
            logic unused_rd_ctr_lsb;
            assign unused_rd_ctr_lsb = rd_ctr[0];
            assign rd_v      = valid_q[req_idx];
            assign rd_uncond = uncond_q[req_idx];
            assign req_hit   = i_req_valid && rd_v && (rd_tag == req_tag) && (rd_off >= req_off);

            assign o_pred_hit    = req_hit;
            assign o_pred_taken  = req_hit && (rd_uncond || rd_ctr[1]);
            assign o_pred_target = {rd_tgt, 1'b0};

            // EX1/IF2 update decode
            logic [p_entry_w-1:0] upd_rd_entry;
            logic [p_tag_w-1:0]   upd_rd_tag;
            logic [p_off_w-1:0]   upd_rd_off;
            logic [p_tgt_w-1:0]   upd_rd_tgt;
            logic [1:0]           upd_rd_ctr;
            logic                 upd_hit;
            logic                 upd_we;
            logic [1:0]           upd_next_ctr;
            logic [p_tgt_w-1:0]   upd_next_tgt;
            logic [p_entry_w-1:0] upd_wdata;

            assign upd_rd_entry = entry_q[upd_idx];
            assign {upd_rd_tag, upd_rd_off, upd_rd_tgt, upd_rd_ctr} = upd_rd_entry;
            assign upd_hit      = valid_q[upd_idx] && (upd_rd_tag == upd_tag) && (upd_rd_off == upd_off);
            assign upd_we       = i_upd_valid && (upd_hit || i_upd_taken);
            assign upd_next_ctr = i_upd_is_uncond ? 2'b11 :
                                  upd_hit         ? sat_upd(upd_rd_ctr, i_upd_taken) :
                                                    2'b10;
            assign upd_next_tgt = i_upd_taken ? upd_tgt : upd_rd_tgt;
            assign upd_wdata    = {upd_tag, upd_off, upd_next_tgt, upd_next_ctr};

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    valid_q  <= '0;
                    uncond_q <= '0;
                end
                else if (i_flush) begin
                    valid_q  <= '0;
                    uncond_q <= '0;
                end
                else if (upd_we) begin
                    valid_q[upd_idx]  <= 1'b1;
                    uncond_q[upd_idx] <= i_upd_is_uncond;
                end
            end

            always_ff @(posedge clk) begin
                if (!i_flush && upd_we) begin
                    entry_q[upd_idx] <= upd_wdata;
                end
            end
        end
        else begin : g_two_way
            // Packed per-way entry: {tag(p_tag_w), off(3), target(p_tgt_w), ctr(2)}
            localparam int p_entry_w = p_tag_w + p_off_w + p_tgt_w + 2;

            // Resettable control state (16 sets x 2-way)
            logic [p_num_sets-1:0] valid_w0_q;
            logic [p_num_sets-1:0] valid_w1_q;
            logic [p_num_sets-1:0] uncond_w0_q;
            logic [p_num_sets-1:0] uncond_w1_q;
            logic [p_num_sets-1:0] lru_q; // 0: way 0 is LRU victim, 1: way 1 is LRU victim

            // Non-resettable payload arrays (clean SRAM/regfile inference in Yosys)
            logic [p_entry_w-1:0]  entry_w0_q [0:p_num_sets-1];
            logic [p_entry_w-1:0]  entry_w1_q [0:p_num_sets-1];

            // IF1 combinational read (single indexed read per way -> shallow critical path)
            logic [p_entry_w-1:0]  rd_entry_w0;
            logic [p_entry_w-1:0]  rd_entry_w1;
            logic [p_tag_w-1:0]    rd_tag_w0, rd_tag_w1;
            logic [p_off_w-1:0]    rd_off_w0, rd_off_w1;
            logic [p_tgt_w-1:0]    rd_tgt_w0, rd_tgt_w1;
            logic [1:0]            rd_ctr_w0, rd_ctr_w1;
            logic                  rd_v_w0, rd_v_w1;
            logic                  rd_uncond_w0, rd_uncond_w1;

            assign rd_entry_w0  = entry_w0_q[req_idx];
            assign rd_entry_w1  = entry_w1_q[req_idx];
            assign {rd_tag_w0, rd_off_w0, rd_tgt_w0, rd_ctr_w0} = rd_entry_w0;
            assign {rd_tag_w1, rd_off_w1, rd_tgt_w1, rd_ctr_w1} = rd_entry_w1;
            logic unused_rd_ctr_lsb;
            assign unused_rd_ctr_lsb = rd_ctr_w0[0] ^ rd_ctr_w1[0];
            assign rd_v_w0      = valid_w0_q[req_idx];
            assign rd_v_w1      = valid_w1_q[req_idx];
            assign rd_uncond_w0 = uncond_w0_q[req_idx];
            assign rd_uncond_w1 = uncond_w1_q[req_idx];

            // Multi-branch IF1 hit/taken evaluation:
            // Pick earliest valid matching taken way (br_offset >= req_off);
            // if an earlier matching branch is predicted NT and the later matching way
            // is predicted Taken, seamlessly select the later Taken way.
            logic req_hit_w0;
            logic req_hit_w1;
            logic req_taken_w0;
            logic req_taken_w1;
            logic off_lt_w1;
            logic any_taken;
            logic pick_w1;
            logic [p_tgt_w-1:0] sel_tgt;

            assign req_hit_w0   = i_req_valid && rd_v_w0 && (rd_tag_w0 == req_tag) && (rd_off_w0 >= req_off);
            assign req_hit_w1   = i_req_valid && rd_v_w1 && (rd_tag_w1 == req_tag) && (rd_off_w1 >= req_off);
            assign req_taken_w0 = req_hit_w0 && (rd_uncond_w0 || rd_ctr_w0[1]);
            assign req_taken_w1 = req_hit_w1 && (rd_uncond_w1 || rd_ctr_w1[1]);

            assign off_lt_w1    = (rd_off_w1 < rd_off_w0);
            assign any_taken    = req_taken_w0 || req_taken_w1;
            assign pick_w1      = any_taken
                ? (req_taken_w1 && (!req_taken_w0 || off_lt_w1))
                : (req_hit_w1   && (!req_hit_w0   || off_lt_w1));
            assign sel_tgt      = pick_w1 ? rd_tgt_w1 : rd_tgt_w0;

            assign o_pred_hit    = req_hit_w0 || req_hit_w1;
            assign o_pred_taken  = any_taken;
            assign o_pred_target = {sel_tgt, 1'b0};

            // EX1 / IF2 update decode: exact (valid && tag == upd_tag && off == upd_off) match
            // so two branches at different offsets in the same 16B block coexist in Way 0 and Way 1.
            logic [p_entry_w-1:0] upd_rd_w0, upd_rd_w1;
            logic [p_tag_w-1:0]   upd_tag_w0, upd_tag_w1;
            logic [p_off_w-1:0]   upd_off_w0, upd_off_w1;
            logic [p_tgt_w-1:0]   upd_tgt_w0, upd_tgt_w1;
            logic [1:0]           upd_ctr_w0, upd_ctr_w1;
            logic                 upd_v_w0, upd_v_w1;
            logic                 upd_blk_w0, upd_blk_w1;
            logic                 upd_hit_w0, upd_hit_w1;
            logic                 alloc_way;
            logic                 upd_we_w0, upd_we_w1;
            logic [1:0]           upd_next_ctr_w0, upd_next_ctr_w1;
            logic [p_tgt_w-1:0]   upd_next_tgt_w0, upd_next_tgt_w1;
            logic [p_entry_w-1:0] upd_wdata_w0, upd_wdata_w1;

            assign upd_rd_w0  = entry_w0_q[upd_idx];
            assign upd_rd_w1  = entry_w1_q[upd_idx];
            assign {upd_tag_w0, upd_off_w0, upd_tgt_w0, upd_ctr_w0} = upd_rd_w0;
            assign {upd_tag_w1, upd_off_w1, upd_tgt_w1, upd_ctr_w1} = upd_rd_w1;
            assign upd_v_w0   = valid_w0_q[upd_idx];
            assign upd_v_w1   = valid_w1_q[upd_idx];

            assign upd_blk_w0 = upd_v_w0 && (upd_tag_w0 == upd_tag);
            assign upd_blk_w1 = upd_v_w1 && (upd_tag_w1 == upd_tag);
            assign upd_hit_w0 = upd_blk_w0 && (upd_off_w0 == upd_off);
            assign upd_hit_w1 = upd_blk_w1 && (upd_off_w1 == upd_off);

            // Sibling-preserving victim selection: if one way holds a branch in the same 16B
            // block (at a different offset), allocate the new branch into the OTHER way.
            assign alloc_way = (!upd_v_w0)                  ? 1'b0 :
                               (!upd_v_w1)                  ? 1'b1 :
                               (upd_blk_w0 && !upd_blk_w1)  ? 1'b1 :
                               (upd_blk_w1 && !upd_blk_w0)  ? 1'b0 :
                                                              lru_q[upd_idx];

            assign upd_we_w0 = i_upd_valid && (upd_hit_w0 || (!upd_hit_w1 && i_upd_taken && !alloc_way));
            assign upd_we_w1 = i_upd_valid && (upd_hit_w1 || (!upd_hit_w0 && i_upd_taken &&  alloc_way));

            assign upd_next_ctr_w0 = i_upd_is_uncond ? 2'b11 :
                                     upd_hit_w0      ? sat_upd(upd_ctr_w0, i_upd_taken) :
                                                       2'b10;
            assign upd_next_ctr_w1 = i_upd_is_uncond ? 2'b11 :
                                     upd_hit_w1      ? sat_upd(upd_ctr_w1, i_upd_taken) :
                                                       2'b10;

            assign upd_next_tgt_w0 = i_upd_taken ? upd_tgt : upd_tgt_w0;
            assign upd_next_tgt_w1 = i_upd_taken ? upd_tgt : upd_tgt_w1;

            assign upd_wdata_w0 = {upd_tag, upd_off, upd_next_tgt_w0, upd_next_ctr_w0};
            assign upd_wdata_w1 = {upd_tag, upd_off, upd_next_tgt_w1, upd_next_ctr_w1};

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    valid_w0_q  <= '0;
                    valid_w1_q  <= '0;
                    uncond_w0_q <= '0;
                    uncond_w1_q <= '0;
                    lru_q       <= '0;
                end
                else if (i_flush) begin
                    valid_w0_q  <= '0;
                    valid_w1_q  <= '0;
                    uncond_w0_q <= '0;
                    uncond_w1_q <= '0;
                    lru_q       <= '0;
                end
                else begin
                    if (upd_we_w0) begin
                        valid_w0_q[upd_idx]  <= 1'b1;
                        uncond_w0_q[upd_idx] <= i_upd_is_uncond;
                        if (i_upd_taken || i_upd_is_uncond) begin
                            lru_q[upd_idx] <= 1'b1;
                        end
                    end
                    else if (upd_we_w1) begin
                        valid_w1_q[upd_idx]  <= 1'b1;
                        uncond_w1_q[upd_idx] <= i_upd_is_uncond;
                        if (i_upd_taken || i_upd_is_uncond) begin
                            lru_q[upd_idx] <= 1'b0;
                        end
                    end
                end
            end

            always_ff @(posedge clk) begin
                if (!i_flush && upd_we_w0) begin
                    entry_w0_q[upd_idx] <= upd_wdata_w0;
                end
                if (!i_flush && upd_we_w1) begin
                    entry_w1_q[upd_idx] <= upd_wdata_w1;
                end
            end
        end
    endgenerate

endmodule

`default_nettype wire
