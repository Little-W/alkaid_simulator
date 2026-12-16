`default_nettype none

// ============================================================================
// Module: p8_l1_icache
// Description: Configurable L1 Instruction Cache for the 8-stage, 3-wide
//              superscalar A520 core.
//              Default: 16KB, 4-Way (P_NUM_SETS=64, P_NUM_WAYS=4, 64B line),
//              VIPT zero-alias on 4KB page (set index + offset = 12 bits).
//              128-bit (16-Byte) read port split across IF1 (Tag/Data SRAM
//              synchronous read) and IF2 (physical tag compare & way select).
//              64-bit AXI4-Full 8-beat INCR burst refill (ARLEN=7) FSM.
// ============================================================================
module p8_l1_icache #(
    parameter int P_XLEN       = p8_pkg::p_xlen,
    parameter int P_PA_W       = p8_pkg::p_pa_w,
    parameter int P_NUM_SETS   = 64,
    parameter int P_NUM_WAYS   = 4,
    parameter int P_AXI_ID_W   = 4
) (
    input  wire logic                    clk,
    input  wire logic                    rst_n,

    // Cache invalidation (1-cycle valid array clear for FENCE.I)
    input  wire logic                    i_invalidate,

    // IF1 stage request port (VIPT virtual index & chunk offset)
    input  wire logic                    i_if1_valid,
    input  wire logic [P_XLEN-1:0]       i_if1_vaddr,
    output logic                    o_if1_ready,

    // IF2 stage physical tag check & 128-bit response port
    input  wire logic                    i_if2_kill,
    input  wire logic                    i_if2_stall,
    input  wire logic                    i_if2_ptag_valid,
    input  wire logic [P_PA_W-13:0]      i_if2_ptag,
    input  wire logic                    i_if2_tlb_exc,
    output logic                    o_if2_valid,
    output logic                    o_if2_hit,
    output logic                    o_if2_miss,
    output logic                    o_if2_err,
    output logic [127:0]            o_if2_data,

    // 64-bit AXI4-Full Read Master interface (8-beat INCR burst, ARLEN=7)
    output logic [P_AXI_ID_W-1:0]   o_axi_arid,
    output logic [P_PA_W-1:0]       o_axi_araddr,
    output logic [7:0]              o_axi_arlen,
    output logic [2:0]              o_axi_arsize,
    output logic [1:0]              o_axi_arburst,
    output logic                    o_axi_arvalid,
    input  wire logic                    i_axi_arready,

    input  wire logic [P_AXI_ID_W-1:0]   i_axi_rid,
    input  wire logic [63:0]             i_axi_rdata,
    input  wire logic [1:0]              i_axi_rresp,
    input  wire logic                    i_axi_rlast,
    input  wire logic                    i_axi_rvalid,
    output logic                    o_axi_rready
);

    // ------------------------------------------------------------------------
    // Local parameters
    // ------------------------------------------------------------------------
    localparam int p_offset_w   = 6; // 64-Byte cache line
    localparam int p_chunk_w    = 2; // 4 x 16-Byte (128-bit) chunks per 64B line
    localparam int p_index_w    = (P_NUM_SETS > 1) ? $clog2(P_NUM_SETS) : 1;
    localparam int p_way_w      = (P_NUM_WAYS > 1) ? $clog2(P_NUM_WAYS) : 1;
    localparam int p_tag_w      = P_PA_W - p_offset_w - p_index_w; // 44b default
    localparam int p_bank_depth = P_NUM_SETS * 4; // 4 x 128-bit chunks per set
    localparam int p_bank_aw    = p_index_w + p_chunk_w; // 8b default (256 entries)

    localparam logic [7:0] p_axi_arlen_8beat = 8'd7;
    localparam logic [2:0] p_axi_arsize_8b   = 3'b011;
    localparam logic [1:0] p_axi_burst_incr  = 2'b01;
    localparam logic [1:0] p_axi_resp_okay   = 2'b00;

    // ------------------------------------------------------------------------
    // FSM state definition (3-part FSM)
    // ------------------------------------------------------------------------
    typedef enum logic [1:0] {
        ST_IDLE        = 2'd0,
        ST_REFILL_AR   = 2'd1,
        ST_REFILL_R    = 2'd2,
        ST_REFILL_DONE = 2'd3
    } state_t;

    state_t state_q;
    state_t state_nxt;
    (* keep *) logic [3:0] state_idle_plru_q;
    (* keep *) logic       state_idle_ctrl_q;
    (* keep *) logic [3:0] state_refill_r_q;
    (* keep *) logic       state_refill_ctrl_q;
    (* keep *) logic [3:0] state_refill_done_data_q;
    (* keep *) logic       state_refill_done_ctrl_q;

    // ------------------------------------------------------------------------
    // Unused inputs tie-off
    // ------------------------------------------------------------------------
    logic unused_signals;
    assign unused_signals = (^i_if1_vaddr[P_XLEN-1:12]) ^ (^i_if1_vaddr[3:0]) ^
                            (^i_axi_rid);

    // ------------------------------------------------------------------------
    // IF1 virtual index & chunk offset extraction (within 4KB page [11:0])
    // ------------------------------------------------------------------------
    logic [p_index_w-1:0] if1_set;
    logic [p_chunk_w-1:0] if1_chunk;
    logic [p_bank_aw-1:0] if1_bank_addr;
    logic                 if1_accept;

    assign if1_set       = i_if1_vaddr[p_offset_w +: p_index_w];
    assign if1_chunk     = i_if1_vaddr[4 +: p_chunk_w];
    assign if1_bank_addr = {if1_set, if1_chunk};

    // ------------------------------------------------------------------------
    // Valid array (FFs for 1-cycle FENCE.I invalidation) & Tree-PLRU state
    // ------------------------------------------------------------------------
    logic [P_NUM_SETS-1:0] valid_q [0:P_NUM_WAYS-1];
    logic [2:0]            plru_q  [0:P_NUM_SETS-1];
    logic [p_way_w-1:0]    rr_way_q;

    // ------------------------------------------------------------------------
    // IF2 pipeline registers & registered SRAM outputs
    // ------------------------------------------------------------------------
    logic                 s2_valid_q;
    logic [p_index_w-1:0] s2_set_q;
    logic [p_chunk_w-1:0] s2_chunk_q;
    logic [2:0]           s2_plru_q;
    logic [P_NUM_WAYS-1:0] s2_v_q;
    (* keep *) logic [P_NUM_WAYS-1:0] s2_v_ctrl_q;
    (* keep *) logic [P_NUM_WAYS-1:0] s2_v_data_q [0:3];
    (* keep *) logic [P_NUM_WAYS-1:0] s2_v_plru_q [0:3];
    logic [p_tag_w-1:0]   s2_tag_q     [0:P_NUM_WAYS-1];
    logic [63:0]          s2_data_lo_q [0:P_NUM_WAYS-1];
    logic [63:0]          s2_data_hi_q [0:P_NUM_WAYS-1];

    // 1-entry IF2 stall hold buffer (isolates i_if2_stall from 688-bit SRAM read FFs)
    (* keep *) logic [3:0] s2_hold_valid_data_q;
    (* keep *) logic       s2_hold_valid_hit_q;
    (* keep *) logic       s2_hold_valid_ctrl_q;
    (* keep *) logic [3:0] s2_hold_valid_plru_q;
    (* keep *) logic [3:0] s2_hold_en_q;
    logic                 s2_hold_hit_q;
    logic [127:0]         s2_hold_data_q;
    (* keep *) logic [p_way_w-1:0] s2_hold_way_bank_q [0:3];
    logic [p_index_w-1:0] s2_hold_set_q;
    logic [p_chunk_w-1:0] s2_hold_chunk_q;
    logic [2:0]           s2_hold_plru_q;
    logic [P_NUM_WAYS-1:0] s2_hold_v_q;

    // ------------------------------------------------------------------------
    // Refill tracking registers
    // ------------------------------------------------------------------------
    logic [p_tag_w-1:0]   miss_ptag_q;
    logic [p_index_w-1:0] miss_set_q;
    logic [p_chunk_w-1:0] miss_chunk_q;
    logic [p_way_w-1:0]   miss_way_q;
    logic [2:0]           beat_cnt_q;
    logic                 miss_killed_q;
    logic                 miss_err_q;
    logic [63:0]          refill_buf_lo_q;
    logic [63:0]          refill_buf_hi_q;

    // ------------------------------------------------------------------------
    // IF2 tag comparison, hit detection, and way-selection signals
    // ------------------------------------------------------------------------
    logic [P_NUM_WAYS-1:0] way_hit_data [0:3];
    logic [P_NUM_WAYS-1:0] way_hit_plru [0:3];
    logic [P_NUM_WAYS-1:0] way_hit_ctrl;
    logic                  any_hit;
    logic [p_way_w-1:0]    hit_way_idx_bank [0:3];
    logic [127:0]          hit_data;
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

    assign axi_r_fire       = state_refill_ctrl_q && i_axi_rvalid;
    assign axi_r_last_beat  = axi_r_fire && (i_axi_rlast || (beat_cnt_q == 3'd7));
    assign refill_wr_lo     = axi_r_fire && (beat_cnt_q[0] == 1'b0);
    assign refill_wr_hi     = axi_r_fire && (beat_cnt_q[0] == 1'b1);
    assign refill_bank_addr = {miss_set_q, beat_cnt_q[2:1]};
    assign refill_tag_we    = axi_r_last_beat;
    assign beat_err         = (i_axi_rresp != p_axi_resp_okay);

    logic                  eff_any_hit;
    logic [127:0]          eff_hit_data;
    logic [p_way_w-1:0]    eff_hit_way_idx_bank [0:3];
    logic [p_index_w-1:0]  eff_s2_set;
    logic [p_chunk_w-1:0]  eff_s2_chunk;
    logic [2:0]            eff_s2_plru;
    logic [P_NUM_WAYS-1:0] eff_s2_v;

    assign eff_any_hit           = s2_hold_valid_hit_q     ? s2_hold_hit_q           : any_hit;
    assign eff_hit_data[31:0]    = s2_hold_valid_data_q[0] ? s2_hold_data_q[31:0]    : hit_data[31:0];
    assign eff_hit_data[63:32]   = s2_hold_valid_data_q[1] ? s2_hold_data_q[63:32]   : hit_data[63:32];
    assign eff_hit_data[95:64]   = s2_hold_valid_data_q[2] ? s2_hold_data_q[95:64]   : hit_data[95:64];
    assign eff_hit_data[127:96]  = s2_hold_valid_data_q[3] ? s2_hold_data_q[127:96]  : hit_data[127:96];
    generate
        for (genvar b = 0; b < 4; b = b + 1) begin : g_eff_way_bank
            assign eff_hit_way_idx_bank[b] = s2_hold_valid_plru_q[b] ? s2_hold_way_bank_q[b] : hit_way_idx_bank[b];
        end
    endgenerate
    assign eff_s2_set            = s2_hold_valid_ctrl_q    ? s2_hold_set_q           : s2_set_q;
    assign eff_s2_chunk          = s2_hold_valid_ctrl_q    ? s2_hold_chunk_q         : s2_chunk_q;
    assign eff_s2_plru           = s2_hold_valid_ctrl_q    ? s2_hold_plru_q          : s2_plru_q;
    assign eff_s2_v              = s2_hold_valid_ctrl_q    ? s2_hold_v_q             : s2_v_q;

    assign if2_active_idle = state_idle_ctrl_q && s2_valid_q && !i_if2_kill && !i_invalidate;
    assign if2_miss_trig   = if2_active_idle && i_if2_ptag_valid && !i_if2_tlb_exc && !eff_any_hit;

    // IF1 can accept a new lookup when IDLE, not stalled, and not triggering a miss
    assign o_if1_ready = (state_q == ST_IDLE) && !i_if2_stall && !if2_miss_trig;
    assign if1_accept  = i_if1_valid && o_if1_ready;

    // ------------------------------------------------------------------------
    // Per-way Tag SRAM & Dual-Bank 64-bit Data SRAM (128-bit parallel read)
    // ------------------------------------------------------------------------
    generate
        for (genvar w = 0; w < P_NUM_WAYS; w = w + 1) begin : g_way
            logic [p_tag_w-1:0] tag_ram    [0:P_NUM_SETS-1];
            logic [63:0]        data_lo_ram [0:p_bank_depth-1];
            logic [63:0]        data_hi_ram [0:p_bank_depth-1];

            logic way_sel_refill;
            logic way_tag_we;
            logic way_lo_we;
            logic way_hi_we;

            assign way_sel_refill = (miss_way_q == p_way_w'(w));
            assign way_tag_we     = refill_tag_we && way_sel_refill;
            assign way_lo_we      = refill_wr_lo  && way_sel_refill;
            assign way_hi_we      = refill_wr_hi  && way_sel_refill;

            logic [p_tag_w-1:0] way_s2_tag_q;
            logic [63:0]        way_s2_data_lo_q;
            logic [63:0]        way_s2_data_hi_q;

            // Unconditional synchronous Tag & Data SRAM read (IF1 -> IF2)
            // Hold on stall is handled by the post-mux 128-bit s2_hold_* buffer.
            always_ff @(posedge clk) begin
                way_s2_tag_q     <= tag_ram[if1_set];
                way_s2_data_lo_q <= data_lo_ram[if1_bank_addr];
                way_s2_data_hi_q <= data_hi_ram[if1_bank_addr];
            end

            assign s2_tag_q[w]     = way_s2_tag_q;
            assign s2_data_lo_q[w] = way_s2_data_lo_q;
            assign s2_data_hi_q[w] = way_s2_data_hi_q;

            // Synchronous Tag & Data SRAM write (AXI refill)
            always_ff @(posedge clk) begin
                if (way_tag_we) begin
                    tag_ram[miss_set_q] <= miss_ptag_q;
                end
                if (way_lo_we) begin
                    data_lo_ram[refill_bank_addr] <= i_axi_rdata;
                end
                if (way_hi_we) begin
                    data_hi_ram[refill_bank_addr] <= i_axi_rdata;
                end
            end

            // IF2 parallel physical tag comparison (4x32-bit data banks + 4 PLRU banks)
            logic way_tag_eq;
            assign way_tag_eq      = (s2_tag_q[w] == i_if2_ptag[p_tag_w-1:0]);
            assign way_hit_ctrl[w] = s2_v_ctrl_q[w] && way_tag_eq;
            for (genvar b = 0; b < 4; b = b + 1) begin : g_way_hit_bank
                assign way_hit_data[b][w] = s2_v_data_q[b][w] && way_tag_eq;
                assign way_hit_plru[b][w] = s2_v_plru_q[b][w] && way_tag_eq;
            end
        end
    endgenerate

    assign any_hit = |way_hit_ctrl;

    // ------------------------------------------------------------------------
    // IF2 Way-Select Data Mux & Hit Way Index
    // ------------------------------------------------------------------------
    always_comb begin
        hit_data = 128'd0;
        for (int b = 0; b < 4; b = b + 1) begin
            hit_way_idx_bank[b] = '0;
        end

        for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
            if (way_hit_data[0][w]) hit_data[31:0]   = s2_data_lo_q[w][31:0];
            if (way_hit_data[1][w]) hit_data[63:32]  = s2_data_lo_q[w][63:32];
            if (way_hit_data[2][w]) hit_data[95:64]  = s2_data_hi_q[w][31:0];
            if (way_hit_data[3][w]) hit_data[127:96] = s2_data_hi_q[w][63:32];
            for (int b = 0; b < 4; b = b + 1) begin
                if (way_hit_plru[b][w]) begin
                    hit_way_idx_bank[b] = p_way_w'(w);
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // Victim Way Selection (invalid way first, then Tree-PLRU for 4-way)
    // ------------------------------------------------------------------------
    generate
        if (P_NUM_WAYS == 4) begin : g_victim_4way
            logic [1:0] plru_victim;
            assign plru_victim = (!eff_s2_plru[0]) ?
                                 ((!eff_s2_plru[1]) ? 2'd0 : 2'd1) :
                                 ((!eff_s2_plru[2]) ? 2'd2 : 2'd3);

            always_comb begin
                victim_way = plru_victim;
                if (!eff_s2_v[0]) begin
                    victim_way = 2'd0;
                end
                else if (!eff_s2_v[1]) begin
                    victim_way = 2'd1;
                end
                else if (!eff_s2_v[2]) begin
                    victim_way = 2'd2;
                end
                else if (!eff_s2_v[3]) begin
                    victim_way = 2'd3;
                end
            end
        end
        else begin : g_victim_generic
            always_comb begin
                victim_way = rr_way_q;
                for (int w = P_NUM_WAYS - 1; w >= 0; w = w - 1) begin
                    if (!eff_s2_v[w]) begin
                        victim_way = p_way_w'(w);
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Tree-PLRU next-state helper (for 4-way)
    // ------------------------------------------------------------------------
    function automatic logic [2:0] plru_update(
        input logic [2:0] cur_plru,
        input logic [1:0] used_way
    );
        logic [2:0] nxt;
        begin
            nxt = cur_plru;
            case (used_way)
                2'd0: begin
                    nxt[0] = 1'b1;
                    nxt[1] = 1'b1;
                end
                2'd1: begin
                    nxt[0] = 1'b1;
                    nxt[1] = 1'b0;
                end
                2'd2: begin
                    nxt[0] = 1'b0;
                    nxt[2] = 1'b1;
                end
                2'd3: begin
                    nxt[0] = 1'b0;
                    nxt[2] = 1'b0;
                end
            endcase
            plru_update = nxt;
        end
    endfunction

    // ------------------------------------------------------------------------
    // 3-Part FSM: Part 1 (Next-state combinational logic)
    // ------------------------------------------------------------------------
    always_comb begin
        state_nxt = state_q;

        case (state_q)
            ST_IDLE: begin
                if (if2_miss_trig) begin
                    state_nxt = ST_REFILL_AR;
                end
            end

            ST_REFILL_AR: begin
                if (i_axi_arready) begin
                    state_nxt = ST_REFILL_R;
                end
            end

            ST_REFILL_R: begin
                if (axi_r_last_beat) begin
                    state_nxt = ST_REFILL_DONE;
                end
            end

            ST_REFILL_DONE: begin
                if (!i_if2_stall || i_if2_kill || miss_killed_q) begin
                    state_nxt = ST_IDLE;
                end
            end
        endcase
    end

    // ------------------------------------------------------------------------
    // 3-Part FSM: Part 2 (State register)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q           <= ST_IDLE;
            state_idle_plru_q <= 4'b1111;
            state_idle_ctrl_q   <= 1'b1;
            state_refill_r_q         <= 4'b0000;
            state_refill_ctrl_q      <= 1'b0;
            state_refill_done_data_q <= 4'b0000;
            state_refill_done_ctrl_q <= 1'b0;
        end
        else begin
            state_q                  <= state_nxt;
            state_idle_plru_q        <= {4{(state_nxt == ST_IDLE)}};
            state_idle_ctrl_q        <= (state_nxt == ST_IDLE);
            state_refill_r_q         <= {4{(state_nxt == ST_REFILL_R)}};
            state_refill_ctrl_q      <= (state_nxt == ST_REFILL_R);
            state_refill_done_data_q <= {4{(state_nxt == ST_REFILL_DONE)}};
            state_refill_done_ctrl_q <= (state_nxt == ST_REFILL_DONE);
        end
    end

    // ------------------------------------------------------------------------
    // 3-Part FSM: Part 3 (Outputs driven from current state)
    // ------------------------------------------------------------------------
    assign o_axi_arid    = '0;
    assign o_axi_araddr  = {miss_ptag_q, miss_set_q, {p_offset_w{1'b0}}};
    assign o_axi_arlen   = p_axi_arlen_8beat;
    assign o_axi_arsize  = p_axi_arsize_8b;
    assign o_axi_arburst = p_axi_burst_incr;
    assign o_axi_arvalid = (state_q == ST_REFILL_AR);
    assign o_axi_rready  = (state_q == ST_REFILL_R);

    assign o_if2_valid =
        state_idle_ctrl_q        ? (s2_valid_q && !i_if2_kill) :
        state_refill_done_ctrl_q ? (!miss_killed_q && !i_if2_kill) :
                                   1'b0;

    assign o_if2_hit =
        state_idle_ctrl_q        ? (if2_active_idle && i_if2_ptag_valid && !i_if2_tlb_exc && eff_any_hit) :
        state_refill_done_ctrl_q ? (!miss_killed_q && !i_if2_kill && !miss_err_q) :
                                   1'b0;

    assign o_if2_miss =
        state_idle_ctrl_q         ? if2_miss_trig :
        (state_q == ST_REFILL_AR) ? (!miss_killed_q && !i_if2_kill) :
        state_refill_ctrl_q       ? (!miss_killed_q && !i_if2_kill) :
                                    1'b0;

    assign o_if2_err = state_refill_done_ctrl_q && !miss_killed_q && !i_if2_kill && miss_err_q;

    assign o_if2_data[31:0]   = state_refill_done_data_q[0] ? refill_buf_lo_q[31:0]  : eff_hit_data[31:0];
    assign o_if2_data[63:32]  = state_refill_done_data_q[1] ? refill_buf_lo_q[63:32] : eff_hit_data[63:32];
    assign o_if2_data[95:64]  = state_refill_done_data_q[2] ? refill_buf_hi_q[31:0]  : eff_hit_data[95:64];
    assign o_if2_data[127:96] = state_refill_done_data_q[3] ? refill_buf_hi_q[63:32] : eff_hit_data[127:96];

    // ------------------------------------------------------------------------
    // Sequential control, pipeline, valid array, PLRU & refill registers
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s2_valid_q           <= 1'b0;
            s2_hold_valid_data_q <= 4'b0000;
            s2_hold_valid_hit_q  <= 1'b0;
            s2_hold_valid_ctrl_q <= 1'b0;
            s2_hold_valid_plru_q <= 4'b0000;
            s2_hold_en_q         <= 4'b0000;
            s2_set_q      <= '0;
            s2_chunk_q    <= '0;
            s2_plru_q     <= 3'b000;
            s2_v_q        <= '0;
            s2_v_ctrl_q   <= '0;
            for (int b = 0; b < 4; b = b + 1) begin
                s2_v_data_q[b] <= '0;
                s2_v_plru_q[b] <= '0;
            end
            miss_ptag_q   <= '0;
            miss_set_q    <= '0;
            miss_chunk_q  <= '0;
            miss_way_q    <= '0;
            beat_cnt_q    <= 3'd0;
            miss_killed_q <= 1'b0;
            miss_err_q    <= 1'b0;
            rr_way_q      <= '0;
            for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                valid_q[w] <= '0;
            end
            for (int s = 0; s < P_NUM_SETS; s = s + 1) begin
                plru_q[s] <= 3'b000;
            end
        end
        else begin
            // 1-cycle full invalidation on FENCE.I
            if (i_invalidate) begin
                for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                    valid_q[w] <= '0;
                end
            end

            // IF1 -> IF2 pipeline metadata (unconditional; hold on stall via s2_hold_*)
            s2_set_q   <= if1_set;
            s2_chunk_q <= if1_chunk;
            s2_plru_q  <= plru_q[if1_set];
            for (int w = 0; w < P_NUM_WAYS; w = w + 1) begin
                s2_v_q[w]      <= i_invalidate ? 1'b0 : valid_q[w][if1_set];
                s2_v_ctrl_q[w] <= i_invalidate ? 1'b0 : valid_q[w][if1_set];
                for (int b = 0; b < 4; b = b + 1) begin
                    s2_v_data_q[b][w] <= i_invalidate ? 1'b0 : valid_q[w][if1_set];
                    s2_v_plru_q[b][w] <= i_invalidate ? 1'b0 : valid_q[w][if1_set];
                end
            end

            // 1-entry IF2 stall hold valid control
            if (state_idle_ctrl_q && s2_valid_q && !i_if2_kill && !if2_miss_trig && i_if2_stall) begin
                s2_hold_valid_data_q <= 4'b1111;
                s2_hold_valid_hit_q  <= 1'b1;
                s2_hold_valid_ctrl_q <= 1'b1;
                s2_hold_valid_plru_q <= 4'b1111;
                s2_hold_en_q         <= 4'b1111;
            end
            else begin
                s2_hold_valid_data_q <= 4'b0000;
                s2_hold_valid_hit_q  <= 1'b0;
                s2_hold_valid_ctrl_q <= 1'b0;
                s2_hold_valid_plru_q <= 4'b0000;
                s2_hold_en_q         <= 4'b0000;
            end

            // IF1 -> IF2 pipeline stage update
            if (state_idle_ctrl_q) begin
                // Capture refill metadata unconditionally in ST_IDLE (only used after ST_IDLE -> ST_REFILL_AR)
                miss_ptag_q   <= i_if2_ptag[p_tag_w-1:0];
                miss_set_q    <= eff_s2_set;
                miss_chunk_q  <= eff_s2_chunk;
                miss_way_q    <= victim_way;
                beat_cnt_q    <= 3'd0;
                miss_killed_q <= 1'b0;
                miss_err_q    <= 1'b0;

                if (if2_miss_trig) begin
                    // Freeze pipeline and launch AXI refill
                    s2_valid_q <= 1'b0;
                end
                else if (i_if2_kill && !if1_accept) begin
                    s2_valid_q <= 1'b0;
                end
                else if (!i_if2_stall) begin
                    s2_valid_q <= if1_accept;
                end

                // Update PLRU on cache hit (banked enable to limit fanout)
                if (P_NUM_WAYS == 4) begin
                    for (int b = 0; b < 4; b = b + 1) begin
                        if (state_idle_plru_q[b] && s2_valid_q && !i_if2_kill && !i_invalidate &&
                            i_if2_ptag_valid && !i_if2_tlb_exc && eff_any_hit &&
                            (eff_s2_set[p_index_w-1 -: 2] == 2'(b))) begin
                            plru_q[eff_s2_set] <= plru_update(plru_q[eff_s2_set], eff_hit_way_idx_bank[b][1:0]);
                        end
                    end
                end
            end
            else if (state_q == ST_REFILL_AR) begin
                if (i_if2_kill) begin
                    miss_killed_q <= 1'b1;
                end
            end
            else if (state_refill_ctrl_q) begin
                if (i_if2_kill) begin
                    miss_killed_q <= 1'b1;
                end
                if (axi_r_fire) begin
                    if (beat_err) begin
                        miss_err_q <= 1'b1;
                    end
                    beat_cnt_q <= beat_cnt_q + 3'd1;

                    if (axi_r_last_beat && !i_invalidate && !miss_err_q && !beat_err) begin
                        rr_way_q <= rr_way_q + p_way_w'(1);
                    end
                end
            end

            else if (state_q == ST_REFILL_DONE) begin
                if (i_if2_kill) begin
                    miss_killed_q <= 1'b1;
                end
            end

            // Banked refill valid_q / plru_q update using replicated state_refill_r_q[b]
            for (int b = 0; b < 4; b = b + 1) begin
                if (state_refill_r_q[b] && i_axi_rvalid && (i_axi_rlast || (beat_cnt_q == 3'd7)) &&
                    !i_invalidate && !miss_err_q && !beat_err && (miss_set_q[p_index_w-1 -: 2] == 2'(b))) begin
                    valid_q[miss_way_q][miss_set_q] <= 1'b1;
                    if (P_NUM_WAYS == 4) begin
                        plru_q[miss_set_q] <= plru_update(plru_q[miss_set_q], miss_way_q[1:0]);
                    end
                end
            end
        end
    end

    // IF2 stall hold datapath registers (gated only by !s2_hold_valid_q)
    always_ff @(posedge clk) begin
        if (!s2_hold_en_q[0]) begin
            s2_hold_data_q[31:0]  <= hit_data[31:0];
            s2_hold_hit_q         <= any_hit;
            for (int b = 0; b < 4; b = b + 1) begin
                s2_hold_way_bank_q[b] <= hit_way_idx_bank[b];
            end
            s2_hold_set_q         <= s2_set_q;
            s2_hold_chunk_q       <= s2_chunk_q;
            s2_hold_plru_q        <= s2_plru_q;
            s2_hold_v_q           <= s2_v_q;
        end
        if (!s2_hold_en_q[1]) begin
            s2_hold_data_q[63:32] <= hit_data[63:32];
        end
        if (!s2_hold_en_q[2]) begin
            s2_hold_data_q[95:64] <= hit_data[95:64];
        end
        if (!s2_hold_en_q[3]) begin
            s2_hold_data_q[127:96] <= hit_data[127:96];
        end
    end

    // Datapath refill buffer registers (no reset needed; gated by ST_REFILL_DONE)
    always_ff @(posedge clk) begin
        if (axi_r_fire && (beat_cnt_q[2:1] == miss_chunk_q)) begin
            if (beat_cnt_q[0] == 1'b0) begin
                refill_buf_lo_q <= i_axi_rdata;
            end
            else begin
                refill_buf_hi_q <= i_axi_rdata;
            end
        end
    end

endmodule

`default_nettype wire
