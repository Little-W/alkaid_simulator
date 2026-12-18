`default_nettype none

// ============================================================================
// Module: p8_l1_icache
// Description: Ultra-low-LUT pure-RTL L1 Instruction Cache:
// - 2-bit epoch stored in tag_ram replaces 256-bit valid_q FFs + 128:1 muxes
// - Stall-frozen BRAM output registers eliminate 128-bit s2_hold_* buffer
// - Direct refill readback from data SRAMs with shared 64b last-beat bypass
//   so both data_lo_ram and data_hi_ram cleanly infer RAMB36E1
// - Pure RTL without synthesis pragmas.
// ============================================================================
module p8_l1_icache #(
    parameter int P_XLEN       = p8_pkg::p_xlen,
    parameter int P_PA_W       = p8_pkg::p_pa_w,
    parameter int P_NUM_SETS   = 64,
    parameter int P_NUM_WAYS   = 2,
    parameter int P_AXI_ID_W   = 4
) (
    input  wire logic                    clk,
    input  wire logic                    rst_n,

    input  wire logic                    i_invalidate,

    input  wire logic                    i_if1_valid,
    input  wire logic [P_XLEN-1:0]       i_if1_vaddr,
    output logic                         o_if1_ready,

    input  wire logic                    i_if2_kill,
    input  wire logic                    i_if2_stall,
    input  wire logic                    i_if2_ptag_valid,
    input  wire logic [P_PA_W-13:0]      i_if2_ptag,
    input  wire logic                    i_if2_tlb_exc,
    output logic                         o_if2_valid,
    output logic                         o_if2_hit,
    output logic                         o_if2_miss,
    output logic                         o_if2_err,
    output logic [127:0]                 o_if2_data,

    output logic [P_AXI_ID_W-1:0]        o_axi_arid,
    output logic [P_PA_W-1:0]            o_axi_araddr,
    output logic [7:0]                   o_axi_arlen,
    output logic [2:0]                   o_axi_arsize,
    output logic [1:0]                   o_axi_arburst,
    output logic                         o_axi_arvalid,
    input  wire logic                    i_axi_arready,

    input  wire logic [P_AXI_ID_W-1:0]   i_axi_rid,
    input  wire logic [63:0]             i_axi_rdata,
    input  wire logic [1:0]              i_axi_rresp,
    input  wire logic                    i_axi_rlast,
    input  wire logic                    i_axi_rvalid,
    output logic                         o_axi_rready
);

    localparam int p_offset_w   = 6;
    localparam int p_chunk_w    = 2;
    localparam int p_index_w    = (P_NUM_SETS > 1) ? $clog2(P_NUM_SETS) : 1;
    localparam int p_way_w      = (P_NUM_WAYS > 1) ? $clog2(P_NUM_WAYS) : 1;
    localparam int p_tag_w      = P_PA_W - p_offset_w - p_index_w;
    localparam int p_tag_e_w    = 2 + p_tag_w;
    localparam int p_bank_depth = P_NUM_SETS * 4;
    localparam int p_bank_aw    = p_index_w + p_chunk_w;

    localparam logic [7:0] p_axi_arlen_8beat = 8'd7;
    localparam logic [2:0] p_axi_arsize_8b   = 3'b011;
    localparam logic [1:0] p_axi_burst_incr  = 2'b01;
    localparam logic [1:0] p_axi_resp_okay   = 2'b00;

    typedef enum logic [1:0] {
        ST_IDLE        = 2'd0,
        ST_REFILL_AR   = 2'd1,
        ST_REFILL_R    = 2'd2,
        ST_REFILL_DONE = 2'd3
    } state_t;

    state_t state_q;
    state_t state_nxt;

    logic unused_signals;
    assign unused_signals = (^i_if1_vaddr[P_XLEN-1:12]) ^ (^i_if1_vaddr[3:0]) ^ (^i_axi_rid);

    logic [p_index_w-1:0] if1_set;
    logic [p_chunk_w-1:0] if1_chunk;
    logic [p_bank_aw-1:0] if1_bank_addr;
    logic                 if1_accept;

    assign if1_set       = i_if1_vaddr[p_offset_w +: p_index_w];
    assign if1_chunk     = i_if1_vaddr[4 +: p_chunk_w];
    assign if1_bank_addr = {if1_set, if1_chunk};

    // 2-bit non-zero invalidation epoch (replaces valid_q FFs) & PLRU/RR
    logic [1:0]            ic_epoch_q;
    logic [2:0]            plru_ram [0:P_NUM_SETS-1];
    logic [p_way_w-1:0]    rr_way_q;

    // IF2 pipeline registers & stall-frozen SRAM outputs
    logic                  s2_valid_q;
    logic [p_index_w-1:0]  s2_set_q;
    logic [p_chunk_w-1:0]  s2_chunk_q;
    logic [2:0]            s2_plru_q;
    logic [1:0]            s2_ep_q      [0:P_NUM_WAYS-1];
    logic [p_tag_w-1:0]    s2_tag_q     [0:P_NUM_WAYS-1];
    logic [63:0]           s2_data_lo_q [0:P_NUM_WAYS-1];
    logic [63:0]           s2_data_hi_q [0:P_NUM_WAYS-1];

    // Refill tracking registers
    logic [p_tag_w-1:0]    miss_ptag_q;
    logic [p_index_w-1:0]  miss_set_q;
    logic [p_chunk_w-1:0]  miss_chunk_q;
    logic [p_way_w-1:0]    miss_way_q;
    logic [2:0]            miss_plru_q;
    logic [2:0]            beat_cnt_q;
    logic                  miss_killed_q;
    logic                  miss_err_q;
    logic [63:0]           refill_last_hi_q;

    // IF2 tag comparison & way-selection
    logic [P_NUM_WAYS-1:0] s2_v;
    logic [P_NUM_WAYS-1:0] way_hit;
    logic                  any_hit;
    logic [p_way_w-1:0]    hit_way_idx;
    logic [p_way_w-1:0]    data_way_sel;
    logic                  if2_active_idle;
    logic                  if2_miss_trig;
    logic [p_way_w-1:0]    victim_way;
    logic                  axi_r_fire;
    logic                  axi_r_last_beat;
    logic                  refill_wr_lo;
    logic                  refill_wr_hi;
    logic [p_bank_aw-1:0]  refill_bank_addr;
    logic                  refill_tag_we;
    logic                  beat_err;
    logic                  data_rd_en;
    logic [p_bank_aw-1:0]  data_rd_addr;
    logic                  refill_use_last_hi;

    assign axi_r_fire       = (state_q == ST_REFILL_R) && i_axi_rvalid;
    assign axi_r_last_beat  = axi_r_fire && (i_axi_rlast || (beat_cnt_q == 3'd7));
    assign refill_wr_lo     = axi_r_fire && (beat_cnt_q[0] == 1'b0);
    assign refill_wr_hi     = axi_r_fire && (beat_cnt_q[0] == 1'b1);
    assign refill_bank_addr = {miss_set_q, beat_cnt_q[2:1]};
    assign refill_tag_we    = axi_r_last_beat && !i_invalidate && !miss_err_q && !beat_err;
    assign beat_err         = (i_axi_rresp != p_axi_resp_okay);

    assign if2_active_idle = (state_q == ST_IDLE) && s2_valid_q && !i_if2_kill && !i_invalidate;
    assign if2_miss_trig   = if2_active_idle && i_if2_ptag_valid && !i_if2_tlb_exc && !any_hit;

    assign o_if1_ready = (state_q == ST_IDLE) && !i_if2_stall && !if2_miss_trig;
    assign if1_accept  = i_if1_valid && o_if1_ready;

    assign data_rd_en   = if1_accept || axi_r_last_beat;
    assign data_rd_addr = axi_r_last_beat ? {miss_set_q, miss_chunk_q} : if1_bank_addr;

    // Per-way Epoch+Tag SRAM & Dual-Bank 64-bit Data SRAM (pure synchronous read for RAMB36E1)
    generate
        for (genvar w = 0; w < P_NUM_WAYS; w = w + 1) begin : g_way
            logic [p_tag_e_w-1:0] tag_ram     [0:P_NUM_SETS-1];
            logic [63:0]          data_lo_ram [0:p_bank_depth-1];
            logic [63:0]          data_hi_ram [0:p_bank_depth-1];

`ifndef SYNTHESIS
            initial begin
                for (int i = 0; i < P_NUM_SETS; i = i + 1) begin
                    tag_ram[i] = '0;
                end
            end
`endif

            logic way_sel_refill;
            logic way_tag_we;
            logic way_lo_we;
            logic way_hi_we;

            assign way_sel_refill = (miss_way_q == p_way_w'(w));
            assign way_tag_we     = refill_tag_we && way_sel_refill;
            assign way_lo_we      = refill_wr_lo  && way_sel_refill;
            assign way_hi_we      = refill_wr_hi  && way_sel_refill;

            logic [p_tag_e_w-1:0] way_s2_tag_e_q;
            logic [63:0]          way_s2_data_lo_q;
            logic [63:0]          way_s2_data_hi_q;

            always_ff @(posedge clk) begin
                if (if1_accept) begin
                    way_s2_tag_e_q <= tag_ram[if1_set];
                end
                if (data_rd_en) begin
                    way_s2_data_lo_q <= data_lo_ram[data_rd_addr];
                    way_s2_data_hi_q <= data_hi_ram[data_rd_addr];
                end
            end

            assign s2_ep_q[w]      = way_s2_tag_e_q[p_tag_e_w-1:p_tag_w];
            assign s2_tag_q[w]     = way_s2_tag_e_q[p_tag_w-1:0];
            assign s2_data_lo_q[w] = way_s2_data_lo_q;
            assign s2_data_hi_q[w] = way_s2_data_hi_q;

            always_ff @(posedge clk) begin
                if (way_tag_we) tag_ram[miss_set_q] <= {ic_epoch_q, miss_ptag_q};
                if (way_lo_we)  data_lo_ram[refill_bank_addr] <= i_axi_rdata;
                if (way_hi_we)  data_hi_ram[refill_bank_addr] <= i_axi_rdata;
            end

            assign s2_v[w]    = (!i_invalidate) && (s2_ep_q[w] == ic_epoch_q);
            assign way_hit[w] = s2_v[w] && (s2_tag_q[w] == p_tag_w'(i_if2_ptag));
        end
    endgenerate

    assign any_hit = |way_hit;

    generate
        if (P_NUM_WAYS == 2) begin : g_hit_way_2w
            assign hit_way_idx = way_hit[1];
        end
        else begin : g_hit_way_generic
            always_comb begin
                hit_way_idx = '0;
                for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                    if (way_hit[w]) begin
                        hit_way_idx = p_way_w'(w);
                    end
                end
            end
        end
    endgenerate

    // Victim Way Selection
    generate
        if (P_NUM_WAYS == 4) begin : g_victim_4way
            logic [1:0] plru_victim;
            assign plru_victim = (!s2_plru_q[0]) ?
                                 ((!s2_plru_q[1]) ? 2'd0 : 2'd1) :
                                 ((!s2_plru_q[2]) ? 2'd2 : 2'd3);
            always_comb begin
                victim_way = plru_victim;
                if (!s2_v[0])      victim_way = 2'd0;
                else if (!s2_v[1]) victim_way = 2'd1;
                else if (!s2_v[2]) victim_way = 2'd2;
                else if (!s2_v[3]) victim_way = 2'd3;
            end
        end
        else begin : g_victim_generic
            always_comb begin
                victim_way = rr_way_q;
                for (int w = P_NUM_WAYS - 1; w >= 0; w = w - 1) begin
                    if (!s2_v[w]) victim_way = p_way_w'(w);
                end
            end
        end
    endgenerate

    function automatic logic [2:0] plru_update(
        input logic [2:0] cur_plru,
        input logic [1:0] used_way
    );
        logic [2:0] nxt;
        begin
            nxt = cur_plru;
            unique case (used_way)
                2'd0: begin nxt[0] = 1'b1; nxt[1] = 1'b1; end
                2'd1: begin nxt[0] = 1'b1; nxt[1] = 1'b0; end
                2'd2: begin nxt[0] = 1'b0; nxt[2] = 1'b1; end
                2'd3: begin nxt[0] = 1'b0; nxt[2] = 1'b0; end
            endcase
            plru_update = nxt;
        end
    endfunction

    // 3-Part FSM
    always_comb begin
        state_nxt = state_q;
        unique case (state_q)
            ST_IDLE:        if (if2_miss_trig) state_nxt = ST_REFILL_AR;
            ST_REFILL_AR:   if (i_axi_arready) state_nxt = ST_REFILL_R;
            ST_REFILL_R:    if (axi_r_last_beat) state_nxt = ST_REFILL_DONE;
            ST_REFILL_DONE: if (!i_if2_stall || i_if2_kill || miss_killed_q) state_nxt = ST_IDLE;
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) state_q <= ST_IDLE;
        else        state_q <= state_nxt;
    end

    assign o_axi_arid    = '0;
    assign o_axi_araddr  = {miss_ptag_q, miss_set_q, {p_offset_w{1'b0}}};
    assign o_axi_arlen   = p_axi_arlen_8beat;
    assign o_axi_arsize  = p_axi_arsize_8b;
    assign o_axi_arburst = p_axi_burst_incr;
    assign o_axi_arvalid = (state_q == ST_REFILL_AR);
    assign o_axi_rready  = (state_q == ST_REFILL_R);

    assign o_if2_valid =
        (state_q == ST_IDLE)        ? (s2_valid_q && !i_if2_kill) :
        (state_q == ST_REFILL_DONE) ? (!miss_killed_q && !i_if2_kill) : 1'b0;

    assign o_if2_hit =
        (state_q == ST_IDLE)        ? (if2_active_idle && i_if2_ptag_valid && !i_if2_tlb_exc && any_hit) :
        (state_q == ST_REFILL_DONE) ? (!miss_killed_q && !i_if2_kill && !miss_err_q) : 1'b0;

    assign o_if2_miss =
        (state_q == ST_IDLE)                                    ? if2_miss_trig :
        ((state_q == ST_REFILL_AR) || (state_q == ST_REFILL_R)) ? (!miss_killed_q && !i_if2_kill) : 1'b0;

    assign o_if2_err = (state_q == ST_REFILL_DONE) && !miss_killed_q && !i_if2_kill && miss_err_q;

    assign data_way_sel       = (state_q == ST_REFILL_DONE) ? miss_way_q : hit_way_idx;
    assign refill_use_last_hi = (state_q == ST_REFILL_DONE) && (miss_chunk_q == 2'd3);
    assign o_if2_data         = {
        refill_use_last_hi ? refill_last_hi_q : s2_data_hi_q[data_way_sel],
        s2_data_lo_q[data_way_sel]
    };

    // PLRU 1W1R DistRAM (4-way only; 2-way uses rr_way_q with zero PLRU RAM)
    generate
        if (P_NUM_WAYS == 4) begin : g_plru_4w
            logic plru_hit_we;
            logic plru_refill_we;
            assign plru_hit_we    = if2_active_idle && i_if2_ptag_valid && !i_if2_tlb_exc && any_hit;
            assign plru_refill_we = refill_tag_we;

            always_ff @(posedge clk) begin
                if (if1_accept) begin
                    s2_plru_q <= plru_ram[if1_set];
                end
                if (plru_hit_we) begin
                    plru_ram[s2_set_q] <= plru_update(s2_plru_q, 2'(hit_way_idx));
                end
                else if (plru_refill_we) begin
                    plru_ram[miss_set_q] <= plru_update(miss_plru_q, 2'(miss_way_q));
                end
            end
        end
        else begin : g_plru_none
            assign s2_plru_q = 3'b000;
        end
    endgenerate

    // Datapath registers (no async reset; always captured before use)
    always_ff @(posedge clk) begin
        if (if1_accept) begin
            s2_set_q   <= if1_set;
            s2_chunk_q <= if1_chunk;
        end
        if (state_q == ST_IDLE) begin
            miss_ptag_q  <= p_tag_w'(i_if2_ptag);
            miss_set_q   <= s2_set_q;
            miss_chunk_q <= s2_chunk_q;
            miss_way_q   <= victim_way;
            miss_plru_q  <= s2_plru_q;
        end
        if (axi_r_last_beat) begin
            refill_last_hi_q <= i_axi_rdata;
        end
    end

    // Sequential control, epoch & refill status registers
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ic_epoch_q    <= 2'd1;
            s2_valid_q    <= 1'b0;
            beat_cnt_q    <= 3'd0;
            miss_killed_q <= 1'b0;
            miss_err_q    <= 1'b0;
            rr_way_q      <= '0;
        end
        else begin
            if (i_invalidate) begin
                ic_epoch_q <= (ic_epoch_q == 2'd3) ? 2'd1 : (ic_epoch_q + 2'd1);
            end

            if (state_q == ST_IDLE) begin
                beat_cnt_q    <= 3'd0;
                miss_killed_q <= 1'b0;
                miss_err_q    <= 1'b0;

                if (if2_miss_trig) begin
                    s2_valid_q <= 1'b0;
                end
                else if (i_if2_kill && !if1_accept) begin
                    s2_valid_q <= 1'b0;
                end
                else if (!i_if2_stall) begin
                    s2_valid_q <= if1_accept;
                end
            end
            else if (state_q == ST_REFILL_AR) begin
                if (i_if2_kill) miss_killed_q <= 1'b1;
            end
            else if (state_q == ST_REFILL_R) begin
                if (i_if2_kill) miss_killed_q <= 1'b1;
                if (axi_r_fire) begin
                    if (beat_err) miss_err_q <= 1'b1;
                    beat_cnt_q <= beat_cnt_q + 3'd1;
                    if (refill_tag_we) begin
                        rr_way_q <= rr_way_q + p_way_w'(1);
                    end
                end
            end
            else if (state_q == ST_REFILL_DONE) begin
                if (i_if2_kill) miss_killed_q <= 1'b1;
            end
        end
    end

endmodule

`default_nettype wire
