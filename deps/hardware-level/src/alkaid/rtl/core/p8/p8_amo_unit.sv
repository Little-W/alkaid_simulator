`default_nettype none

// ============================================================================
// Module: p8_amo_unit
// Description: Standalone synthesizable RV64A / RV32A Atomic Memory Operations
//              unit for the Alkaid P8 core.
//
//              Supported instructions (funct3 = 3'b010 (.W) / 3'b011 (.D, RV64)):
//                - LR.W, SC.W (and LR.D, SC.D when P_XLEN == 64) with 1-entry
//                  reservation set (res_valid_q, res_paddr_q[P_PA_W-1:2])
//                  invalidated on SC, external/store snoop
//                  (i_snoop_st_valid/i_snoop_st_paddr), trap (i_trap_valid),
//                  or MRET/SRET (i_xret_valid).
//                - AMOSWAP, AMOADD, AMOXOR, AMOAND, AMOOR,
//                  AMOMIN, AMOMAX, AMOMINU, AMOMAXU (.W, and .D in RV64).
//                - 32-bit sign-extension to 64 bits for all .W results in RV64.
//                - Natural alignment check (4B for .W, 8B for .D) raising
//                  Store/AMO address misaligned exception (cause = 6).
//
//              Architecture:
//                - Serialized 7-state FSM:
//                  IDLE -> RD_REQ -> RD_WAIT -> ALU_CALC -> WR_REQ -> WR_WAIT -> DONE
//                - Single-beat 64-bit AXI4 Read + Write master interface
//                  compatible with p8_mem_bridge / p8_l1_dcache_4bank.
//                - 2-phase 16-bit-chunked ALU_CALC (4x parallel 16-bit adders
//                  and 16-bit comparators for RV64; 2x for RV32 -> block
//                  carry/compare resolve) so every combinational path is
//                  structurally bounded to <= 16b carry chains.
// ============================================================================
module p8_amo_unit #(
    parameter int P_XLEN     = p8_pkg::p_xlen,
    parameter int P_PA_W     = p8_pkg::p_pa_w,
    parameter int P_TAG_W    = p8_pkg::p_tag_w,
    parameter int P_AXI_ID_W = 4
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,

    // ------------------------------------------------------------------------
    // Pipeline Flush & Reservation Invalidation
    // ------------------------------------------------------------------------
    input  wire logic                   i_flush,
    input  wire logic                   i_trap_valid,
    input  wire logic                   i_xret_valid,
    input  wire logic                   i_snoop_st_valid,
    input  wire logic [P_PA_W-1:0]      i_snoop_st_paddr,

    // ------------------------------------------------------------------------
    // Issue Interface (matches dec_uop_t AMO decode fields)
    // ------------------------------------------------------------------------
    input  wire logic                   i_valid,
    input  wire logic [2:0]             i_funct3,      // 3'b010: .W, 3'b011: .D (RV64)
    input  wire logic [4:0]             i_amo_op,      // funct7[6:2] / raw_inst[31:27]
    input  wire logic [P_TAG_W-1:0]     i_tag,
    input  wire logic [4:0]             i_rd,
    input  wire logic                   i_rd_we,
    input  wire logic [P_XLEN-1:0]      i_vaddr,       // Virtual address (for tval)
    input  wire logic [P_PA_W-1:0]      i_paddr,       // Translated physical address
    input  wire logic [P_XLEN-1:0]      i_rs2_data,
    output logic                   o_ready,
    output logic                   o_busy,
    output logic                   o_res_valid,

    // ------------------------------------------------------------------------
    // Completion Interface (WB Commit Ring)
    // ------------------------------------------------------------------------
    input  wire logic                   i_wb_ready,
    output p8_pkg::wb_pkt_t        o_wb_pkt,

    // ------------------------------------------------------------------------
    // AXI4-Full Master Read Channel (single-beat 64-bit)
    // ------------------------------------------------------------------------
    output logic                   o_axi_arvalid,
    input  wire logic                   i_axi_arready,
    output logic [P_AXI_ID_W-1:0]  o_axi_arid,
    output logic [P_PA_W-1:0]      o_axi_araddr,
    output logic [7:0]             o_axi_arlen,
    output logic [2:0]             o_axi_arsize,
    output logic [1:0]             o_axi_arburst,

    input  wire logic                   i_axi_rvalid,
    output logic                   o_axi_rready,
    input  wire logic [P_AXI_ID_W-1:0]  i_axi_rid,
    input  wire logic [63:0]            i_axi_rdata,
    input  wire logic [1:0]             i_axi_rresp,
    input  wire logic                   i_axi_rlast,

    // ------------------------------------------------------------------------
    // AXI4-Full Master Write Channel (single-beat 64-bit)
    // ------------------------------------------------------------------------
    output logic                   o_axi_awvalid,
    input  wire logic                   i_axi_awready,
    output logic [P_AXI_ID_W-1:0]  o_axi_awid,
    output logic [P_PA_W-1:0]      o_axi_awaddr,
    output logic [7:0]             o_axi_awlen,
    output logic [2:0]             o_axi_awsize,
    output logic [1:0]             o_axi_awburst,

    output logic                   o_axi_wvalid,
    input  wire logic                   i_axi_wready,
    output logic [63:0]            o_axi_wdata,
    output logic [7:0]             o_axi_wstrb,
    output logic                   o_axi_wlast,

    input  wire logic                   i_axi_bvalid,
    output logic                   o_axi_bready,
    input  wire logic [P_AXI_ID_W-1:0]  i_axi_bid,
    input  wire logic [1:0]             i_axi_bresp
);

    // ------------------------------------------------------------------------
    // Local parameters
    // ------------------------------------------------------------------------
    localparam int          p_chunks            = P_XLEN / 16;

    localparam logic [2:0]  p_f3_word           = 3'b010;

    localparam logic [4:0]  p_amo_add           = 5'b00000;
    localparam logic [4:0]  p_amo_swap          = 5'b00001;
    localparam logic [4:0]  p_amo_lr            = 5'b00010;
    localparam logic [4:0]  p_amo_sc            = 5'b00011;
    localparam logic [4:0]  p_amo_xor           = 5'b00100;
    localparam logic [4:0]  p_amo_or            = 5'b01000;
    localparam logic [4:0]  p_amo_and           = 5'b01100;

    localparam logic [3:0]  p_exc_ld_access     = 4'd5;
    localparam logic [3:0]  p_exc_amo_misalign  = 4'd6;
    localparam logic [3:0]  p_exc_amo_access    = 4'd7;

    localparam logic [7:0]  p_axi_len_1beat     = 8'd0;
    localparam logic [2:0]  p_axi_size_4b       = 3'd2;
    localparam logic [2:0]  p_axi_size_8b       = 3'd3;
    localparam logic [1:0]  p_axi_burst_incr    = 2'b01;
    localparam logic [1:0]  p_axi_resp_okay     = 2'b00;

    // ------------------------------------------------------------------------
    // FSM state encoding
    // ------------------------------------------------------------------------
    typedef enum logic [2:0] {
        IDLE     = 3'd0,
        RD_REQ   = 3'd1,
        RD_WAIT  = 3'd2,
        ALU_CALC = 3'd3,
        WR_REQ   = 3'd4,
        WR_WAIT  = 3'd5,
        DONE     = 3'd6
    } state_t;

    // ------------------------------------------------------------------------
    // Intentionally unused AXI ID / RLAST tie-offs for clean lint
    // ------------------------------------------------------------------------
    logic [P_AXI_ID_W-1:0] unused_axi_rid;
    logic                  unused_axi_rlast;
    logic [P_AXI_ID_W-1:0] unused_axi_bid;
    logic [2:0]            unused_snoop_lsb;

    assign unused_axi_rid   = i_axi_rid;
    assign unused_axi_rlast = i_axi_rlast;
    assign unused_axi_bid   = i_axi_bid;
    assign unused_snoop_lsb = i_snoop_st_paddr[2:0];

    // ------------------------------------------------------------------------
    // State & datapath registers
    // ------------------------------------------------------------------------
    state_t                 state_q;
    state_t                 state_nxt;
    (* keep = 1 *) logic [10:0] idle_grp_q;
    (* keep = 1 *) logic [2:0]  alu_wr_grp_q;
    (* keep = 1 *) logic [9:0]  rd_wait_grp_q;
    (* keep = 1 *) logic [3:0]  alu_p0_grp_q;

    logic                   res_valid_q;
    logic [P_PA_W-1:2]      res_paddr_q;

    logic                   alu_phase_q;
    logic                   flushed_q;
    logic                   aw_done_q;
    logic                   w_done_q;

    logic [4:0]             amo_op_q;
    logic                   is_word_q;
    logic [P_TAG_W-1:0]     tag_q;
    logic [4:0]             rd_q;
    logic                   rd_we_q;
    logic [P_XLEN-1:0]      vaddr_q;
    logic [P_PA_W-1:0]      paddr_q;
    logic [P_XLEN-1:0]      rs2_data_q;
    logic [P_XLEN-1:0]      old_data_q;

    // Phase-0 -> Phase-1 16-bit chunked ALU pipeline registers
    logic [P_XLEN-1:0]      sum16_q;
    logic [p_chunks-2:0]    cout16_q;
    logic [p_chunks-1:0]    lt16_q;
    logic [p_chunks-1:1]    eq16_q;

    logic [63:0]            wr_data_q;
    logic [7:0]             wr_strb_q;

    logic [P_XLEN-1:0]      wb_data_q;
    logic                   exc_valid_q;
    logic [3:0]             exc_cause_q;

    // ------------------------------------------------------------------------
    // Issue decode, alignment & reservation predicates
    // ------------------------------------------------------------------------
    logic req_accept;
    logic req_is_word;
    logic req_is_sc;
    logic req_misaligned;

    logic snoop_hit_cur;
    logic res_inv_ext;
    logic sc_res_hit;

    assign o_ready     = (state_q == IDLE);
    assign o_busy      = (state_q != IDLE);
    assign o_res_valid = res_valid_q;

    assign req_accept = i_valid && o_ready && (!i_flush);
    assign req_is_sc  = (i_amo_op == p_amo_sc);

    generate
        if (P_XLEN == 64) begin : g_req_size_64
            assign req_is_word    = (i_funct3 == p_f3_word);
            assign req_misaligned = req_is_word ? (i_paddr[1:0] != 2'b00)
                                                : (i_paddr[2:0] != 3'b000);
        end
        else begin : g_req_size_32
            logic [2:0] unused_funct3;
            assign unused_funct3  = i_funct3;
            assign req_is_word    = 1'b1;
            assign req_misaligned = (i_paddr[1:0] != 2'b00);
        end
    endgenerate

    // 8-byte doubleword granularity snoop comparison catches both .W and .D overlaps
    assign snoop_hit_cur = i_snoop_st_valid
                        && (i_snoop_st_paddr[P_PA_W-1:3] == res_paddr_q[P_PA_W-1:3]);
    assign res_inv_ext   = i_trap_valid || i_xret_valid || snoop_hit_cur;
    assign sc_res_hit    = res_valid_q
                        && (res_paddr_q == i_paddr[P_PA_W-1:2])
                        && (!res_inv_ext);

    // ------------------------------------------------------------------------
    // AXI4 handshake & read lane extraction
    // ------------------------------------------------------------------------
    logic              ar_fire;
    logic              r_fire;
    logic              aw_fire;
    logic              w_fire;
    logic              b_fire;
    logic              is_lr_q;
    logic              r_resp_err;
    logic              b_resp_err;
    logic [31:0]       rd_word_sel;
    logic [P_XLEN-1:0] rd_loaded_val;
    logic              snoop_hit_lr;

    assign ar_fire      = o_axi_arvalid && i_axi_arready;
    assign r_fire       = (state_q == RD_WAIT) && i_axi_rvalid && o_axi_rready;
    assign aw_fire      = o_axi_awvalid && i_axi_awready;
    assign w_fire       = o_axi_wvalid && i_axi_wready;
    assign b_fire       = (state_q == WR_WAIT) && i_axi_bvalid && o_axi_bready;

    assign is_lr_q      = (amo_op_q == p_amo_lr);
    assign r_resp_err   = (i_axi_rresp != p_axi_resp_okay);
    assign b_resp_err   = (i_axi_bresp != p_axi_resp_okay);

    assign rd_word_sel  = paddr_q[2] ? i_axi_rdata[63:32] : i_axi_rdata[31:0];

    generate
        if (P_XLEN == 64) begin : g_rd_load_64
            assign rd_loaded_val = is_word_q ? {{32{rd_word_sel[31]}}, rd_word_sel}
                                             : i_axi_rdata;
        end
        else begin : g_rd_load_32
            assign rd_loaded_val = rd_word_sel;
        end
    endgenerate

    assign snoop_hit_lr  = i_snoop_st_valid
                        && (i_snoop_st_paddr[P_PA_W-1:3] == paddr_q[P_PA_W-1:3]);

    // ------------------------------------------------------------------------
    // ALU_CALC Phase 0 & Phase 1: 16-bit-chunked adders & comparators
    // ------------------------------------------------------------------------
    logic [P_XLEN-1:0]   sum16_d;
    logic [p_chunks-2:0] cout16_d;
    logic                unused_cout16_top;

    logic                cmp_is_signed;
    logic [P_XLEN-1:0]   cmp_a;
    logic [P_XLEN-1:0]   cmp_b;
    logic [p_chunks-1:0] lt16_d;
    logic [p_chunks-1:1] eq16_d;

    logic [P_XLEN-1:0]   add_sum;
    logic                cmp_a_lt_b;
    logic                cmp_pick_rs2;
    logic [P_XLEN-1:0]   cmp_res;
    logic [P_XLEN-1:0]   amo_alu_res;

    assign cmp_is_signed = ~amo_op_q[3];
    assign cmp_a         = {old_data_q[P_XLEN-1] ^ cmp_is_signed, old_data_q[P_XLEN-2:0]};
    assign cmp_b         = {rs2_data_q[P_XLEN-1] ^ cmp_is_signed, rs2_data_q[P_XLEN-2:0]};

    genvar b;
    generate
        if (P_XLEN == 64) begin : g_alu_64
            logic [2:1] prop16_d;
            logic [2:1] prop16_q;
            logic [3:1] blk_cin;
            logic [3:1] unused_inc_co;

            for (b = 0; b < 4; b = b + 1) begin : g_chunk16
                if (b < 3) begin : g_add_lo
                    assign {cout16_d[b], sum16_d[(16 * b) +: 16]} =
                        {1'b0, old_data_q[(16 * b) +: 16]} + {1'b0, rs2_data_q[(16 * b) +: 16]};
                end
                else begin : g_add_hi
                    assign {unused_cout16_top, sum16_d[(16 * b) +: 16]} =
                        {1'b0, old_data_q[(16 * b) +: 16]} + {1'b0, rs2_data_q[(16 * b) +: 16]};
                end

                if ((b == 1) || (b == 2)) begin : g_prop
                    assign prop16_d[b] = &sum16_d[(16 * b) +: 16];
                end

                assign lt16_d[b] = (cmp_a[(16 * b) +: 16] < cmp_b[(16 * b) +: 16]);

                if (b >= 1) begin : g_eq
                    assign eq16_d[b] = (cmp_a[(16 * b) +: 16] == cmp_b[(16 * b) +: 16]);
                end
            end

            always_ff @(posedge clk) begin
                if (alu_p0_grp_q[0]) begin
                    prop16_q <= prop16_d;
                end
                if (alu_p0_grp_q[2]) begin
                    sum16_q[47:32] <= sum16_d[47:32];
                end
                if (alu_p0_grp_q[3]) begin
                    sum16_q[63:48] <= sum16_d[63:48];
                end
            end

            assign blk_cin[1] = cout16_q[0];
            assign blk_cin[2] = cout16_q[1] | (prop16_q[1] & cout16_q[0]);
            assign blk_cin[3] = cout16_q[2]
                              | (prop16_q[2] & cout16_q[1])
                              | (prop16_q[2] & prop16_q[1] & cout16_q[0]);

            assign add_sum[15:0] = sum16_q[15:0];

            for (b = 1; b < 4; b = b + 1) begin : g_inc16
                assign {unused_inc_co[b], add_sum[(16 * b) +: 16]} =
                    {1'b0, sum16_q[(16 * b) +: 16]} + {16'd0, blk_cin[b]};
            end

            assign cmp_a_lt_b = lt16_q[3]
                              | (eq16_q[3] & lt16_q[2])
                              | (eq16_q[3] & eq16_q[2] & lt16_q[1])
                              | (eq16_q[3] & eq16_q[2] & eq16_q[1] & lt16_q[0]);
        end
        else begin : g_alu_32
            logic unused_inc_co;

            assign {cout16_d[0], sum16_d[15:0]} =
                {1'b0, old_data_q[15:0]} + {1'b0, rs2_data_q[15:0]};
            assign {unused_cout16_top, sum16_d[31:16]} =
                {1'b0, old_data_q[31:16]} + {1'b0, rs2_data_q[31:16]};

            assign lt16_d[0] = (cmp_a[15:0]  <  cmp_b[15:0]);
            assign lt16_d[1] = (cmp_a[31:16] <  cmp_b[31:16]);
            assign eq16_d[1] = (cmp_a[31:16] == cmp_b[31:16]);

            assign add_sum[15:0] = sum16_q[15:0];
            assign {unused_inc_co, add_sum[31:16]} =
                {1'b0, sum16_q[31:16]} + {16'd0, cout16_q[0]};

            assign cmp_a_lt_b = lt16_q[1] | (eq16_q[1] & lt16_q[0]);
        end
    endgenerate

    assign cmp_pick_rs2 = amo_op_q[2] ? cmp_a_lt_b : (!cmp_a_lt_b);
    assign cmp_res      = cmp_pick_rs2 ? rs2_data_q : old_data_q;

    always_comb begin
        amo_alu_res = rs2_data_q;

        if (amo_op_q[4]) begin
            amo_alu_res = cmp_res;
        end
        else begin
            case (amo_op_q)
                p_amo_add:  amo_alu_res = add_sum;
                p_amo_swap: amo_alu_res = rs2_data_q;
                p_amo_xor:  amo_alu_res = old_data_q ^ rs2_data_q;
                p_amo_or:   amo_alu_res = old_data_q | rs2_data_q;
                p_amo_and:  amo_alu_res = old_data_q & rs2_data_q;
                default:    amo_alu_res = rs2_data_q;
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // 3-Part FSM: Next-state logic
    // ------------------------------------------------------------------------
    always_comb begin
        state_nxt = state_q;

        case (state_q)
            IDLE: begin
                if (req_accept) begin
                    if (req_misaligned) begin
                        state_nxt = DONE;
                    end
                    else if (req_is_sc) begin
                        state_nxt = sc_res_hit ? WR_REQ : DONE;
                    end
                    else begin
                        state_nxt = RD_REQ;
                    end
                end
            end

            RD_REQ: begin
                if (ar_fire) begin
                    state_nxt = RD_WAIT;
                end
            end

            RD_WAIT: begin
                if (r_fire) begin
                    if (flushed_q || i_flush) begin
                        state_nxt = IDLE;
                    end
                    else if (r_resp_err || is_lr_q) begin
                        state_nxt = DONE;
                    end
                    else begin
                        state_nxt = ALU_CALC;
                    end
                end
            end

            ALU_CALC: begin
                if (i_flush) begin
                    state_nxt = IDLE;
                end
                else if (alu_phase_q) begin
                    state_nxt = WR_REQ;
                end
            end

            WR_REQ: begin
                if ((aw_done_q || aw_fire) && (w_done_q || w_fire)) begin
                    state_nxt = WR_WAIT;
                end
            end

            WR_WAIT: begin
                if (b_fire) begin
                    if (flushed_q || i_flush) begin
                        state_nxt = IDLE;
                    end
                    else begin
                        state_nxt = DONE;
                    end
                end
            end

            DONE: begin
                if (i_flush || i_wb_ready) begin
                    state_nxt = IDLE;
                end
            end

            default: begin
                state_nxt = IDLE;
            end
        endcase
    end

    // ------------------------------------------------------------------------
    // 3-Part FSM: State register
    // ------------------------------------------------------------------------
    logic alu_p0_nxt;
    assign alu_p0_nxt = (state_nxt == ALU_CALC) && !((state_q == ALU_CALC) && (!i_flush) && (!alu_phase_q));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q       <= IDLE;
            idle_grp_q    <= 11'h7FF;
            alu_wr_grp_q  <= 3'b000;
            rd_wait_grp_q <= 10'd0;
            alu_p0_grp_q  <= 4'b0000;
        end
        else begin
            state_q       <= state_nxt;
            idle_grp_q    <= {11{state_nxt == IDLE}};
            alu_wr_grp_q  <= {3{(state_q == ALU_CALC) && (!i_flush) && (!alu_phase_q)}};
            rd_wait_grp_q <= {10{state_nxt == RD_WAIT}};
            alu_p0_grp_q  <= {4{alu_p0_nxt}};
        end
    end

    // ------------------------------------------------------------------------
    // Control & reservation registers
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            res_valid_q <= 1'b0;
            alu_phase_q <= 1'b0;
            flushed_q   <= 1'b0;
            aw_done_q   <= 1'b0;
            w_done_q    <= 1'b0;
            exc_valid_q <= 1'b0;
            exc_cause_q <= 4'd0;
            rd_we_q     <= 1'b0;
        end
        else begin
            // Reservation set update:
            // External invalidations (trap/MRET/SRET/snoop) and SC always clear.
            // Clean LR completion sets reservation unless invalidated same cycle.
            if (res_inv_ext) begin
                res_valid_q <= 1'b0;
            end
            else if ((state_q == IDLE) && req_accept && (!req_misaligned) && req_is_sc) begin
                res_valid_q <= 1'b0;
            end
            else if ((state_q == RD_WAIT) && r_fire && (!flushed_q) && (!i_flush) && (!r_resp_err) && is_lr_q) begin
                res_valid_q <= (!snoop_hit_lr);
            end
            else if ((state_q == ALU_CALC) && alu_phase_q && (!i_flush)
                     && (paddr_q[P_PA_W-1:3] == res_paddr_q[P_PA_W-1:3])) begin
                res_valid_q <= 1'b0;
            end

            // 2-phase ALU_CALC toggle
            if ((state_q == ALU_CALC) && (!i_flush) && (!alu_phase_q)) begin
                alu_phase_q <= 1'b1;
            end
            else begin
                alu_phase_q <= 1'b0;
            end

            // Track flush while draining an active AXI4 request/response
            if ((state_q == IDLE) || (state_q == ALU_CALC) || (state_q == DONE)) begin
                flushed_q <= 1'b0;
            end
            else if (((state_q == RD_WAIT) && r_fire) || ((state_q == WR_WAIT) && b_fire)) begin
                flushed_q <= 1'b0;
            end
            else if (i_flush) begin
                flushed_q <= 1'b1;
            end

            // Track independent AW / W handshakes in WR_REQ
            if ((state_q != WR_REQ) || ((aw_done_q || aw_fire) && (w_done_q || w_fire))) begin
                aw_done_q <= 1'b0;
                w_done_q  <= 1'b0;
            end
            else begin
                if (aw_fire) begin
                    aw_done_q <= 1'b1;
                end
                if (w_fire) begin
                    w_done_q <= 1'b1;
                end
            end

            // Exception & rd_we tracking
            if ((state_q == IDLE) && req_accept) begin
                rd_we_q     <= req_misaligned ? 1'b0 : i_rd_we;
                exc_valid_q <= req_misaligned;
                exc_cause_q <= req_misaligned ? p_exc_amo_misalign : 4'd0;
            end
            else if ((state_q == RD_WAIT) && r_fire && (!flushed_q) && (!i_flush) && r_resp_err) begin
                rd_we_q     <= 1'b0;
                exc_valid_q <= 1'b1;
                exc_cause_q <= is_lr_q ? p_exc_ld_access : p_exc_amo_access;
            end
            else if ((state_q == WR_WAIT) && b_fire && (!flushed_q) && (!i_flush) && b_resp_err) begin
                rd_we_q     <= 1'b0;
                exc_valid_q <= 1'b1;
                exc_cause_q <= p_exc_amo_access;
            end
        end
    end

    // ------------------------------------------------------------------------
    // Datapath registers (architecture-driven: fanout-balanced FSM enables)
    // ------------------------------------------------------------------------
    logic rd_wait_cond;
    assign rd_wait_cond = i_axi_rvalid && (!flushed_q) && (!i_flush) && (!r_resp_err);

    (* keep = 1 *) logic [9:0] rd_wait_ok_grp;
    genvar g_rw;
    generate
        for (g_rw = 0; g_rw < 10; g_rw = g_rw + 1) begin : g_rd_wait_ok
            assign rd_wait_ok_grp[g_rw] = rd_wait_grp_q[g_rw] && rd_wait_cond;
        end
    endgenerate

    logic res_lr_cond;
    assign res_lr_cond = is_lr_q && (!res_inv_ext) && (!snoop_hit_lr);
    (* keep = 1 *) logic res_upd_lo;
    (* keep = 1 *) logic res_upd_hi;
    assign res_upd_lo = rd_wait_ok_grp[8] && res_lr_cond;
    assign res_upd_hi = rd_wait_ok_grp[9] && res_lr_cond;

    always_ff @(posedge clk) begin
        if (idle_grp_q[0]) begin
            amo_op_q  <= i_amo_op;
            is_word_q <= req_is_word;
            tag_q     <= i_tag;
            rd_q      <= i_rd;
            wr_strb_q <= req_is_word ? (i_paddr[2] ? 8'hF0 : 8'h0F)
                                     : 8'hFF;
        end
        else if (alu_wr_grp_q[2]) begin
            wr_strb_q <= is_word_q ? (paddr_q[2] ? 8'hF0 : 8'h0F)
                                   : 8'hFF;
        end

        if (idle_grp_q[1]) begin
            paddr_q[27:0] <= i_paddr[27:0];
        end
        if (idle_grp_q[10]) begin
            paddr_q[P_PA_W-1:28] <= i_paddr[P_PA_W-1:28];
        end

        if (idle_grp_q[2]) begin
            vaddr_q[31:0] <= i_vaddr[31:0];
        end
        if (idle_grp_q[4]) begin
            rs2_data_q[31:0] <= i_rs2_data[31:0];
        end

        if (idle_grp_q[6]) begin
            wr_data_q[31:0] <= i_rs2_data[31:0];
        end
        else if (alu_wr_grp_q[0]) begin
            wr_data_q[31:0] <= amo_alu_res[31:0];
        end

        if (idle_grp_q[8]) begin
            wb_data_q[15:0]  <= (!req_misaligned && req_is_sc && !sc_res_hit)
                                ? 16'd1
                                : 16'd0;
            wb_data_q[31:16] <= 16'd0;
        end
        else begin
            if (rd_wait_ok_grp[0]) begin
                wb_data_q[15:0]  <= rd_loaded_val[15:0];
            end
            if (rd_wait_ok_grp[1]) begin
                wb_data_q[31:16] <= rd_loaded_val[31:16];
            end
        end

        if (rd_wait_ok_grp[4]) begin
            old_data_q[15:0]  <= rd_loaded_val[15:0];
        end
        if (rd_wait_ok_grp[5]) begin
            old_data_q[31:16] <= rd_loaded_val[31:16];
        end

        if (res_upd_lo) begin
            res_paddr_q[28:2] <= paddr_q[28:2];
        end
        if (res_upd_hi) begin
            res_paddr_q[P_PA_W-1:29] <= paddr_q[P_PA_W-1:29];
        end

        if (alu_p0_grp_q[0]) begin
            sum16_q[15:0] <= sum16_d[15:0];
            cout16_q      <= cout16_d;
        end
        if (alu_p0_grp_q[1]) begin
            sum16_q[31:16] <= sum16_d[31:16];
            lt16_q         <= lt16_d;
            eq16_q         <= eq16_d;
        end
    end

    generate
        if (P_XLEN == 64) begin : g_dp_hi64
            always_ff @(posedge clk) begin
                if (idle_grp_q[3]) begin
                    vaddr_q[63:32] <= i_vaddr[63:32];
                end
                if (idle_grp_q[5]) begin
                    rs2_data_q[63:32] <= req_is_word ? {32{i_rs2_data[31]}}
                                                     : i_rs2_data[63:32];
                end
                if (idle_grp_q[7]) begin
                    wr_data_q[63:32] <= req_is_word ? i_rs2_data[31:0]
                                                    : i_rs2_data[63:32];
                end
                else if (alu_wr_grp_q[1]) begin
                    wr_data_q[63:32] <= is_word_q ? amo_alu_res[31:0]
                                                  : amo_alu_res[63:32];
                end
                if (idle_grp_q[9]) begin
                    wb_data_q[63:32] <= 32'd0;
                end
                else begin
                    if (rd_wait_ok_grp[2]) begin
                        wb_data_q[47:32] <= rd_loaded_val[47:32];
                    end
                    if (rd_wait_ok_grp[3]) begin
                        wb_data_q[63:48] <= rd_loaded_val[63:48];
                    end
                end
                if (rd_wait_ok_grp[6]) begin
                    old_data_q[47:32] <= rd_loaded_val[47:32];
                end
                if (rd_wait_ok_grp[7]) begin
                    old_data_q[63:48] <= rd_loaded_val[63:48];
                end
            end
        end
        else begin : g_dp_hi32
            logic [8:0] unused_hi_en;
            assign unused_hi_en = {
                idle_grp_q[9], idle_grp_q[5], idle_grp_q[3],
                rd_wait_ok_grp[7], rd_wait_ok_grp[6], rd_wait_ok_grp[3], rd_wait_ok_grp[2],
                alu_p0_grp_q[3:2]
            };

            always_ff @(posedge clk) begin
                if (idle_grp_q[7]) begin
                    wr_data_q[63:32] <= i_rs2_data[31:0];
                end
                else if (alu_wr_grp_q[1]) begin
                    wr_data_q[63:32] <= amo_alu_res[31:0];
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 3-Part FSM: Output logic (AXI4 Master & WB Completion)
    // ------------------------------------------------------------------------
    assign o_axi_arvalid = (state_q == RD_REQ);
    assign o_axi_arid    = {P_AXI_ID_W{1'b0}};
    assign o_axi_araddr  = paddr_q;
    assign o_axi_arlen   = p_axi_len_1beat;
    assign o_axi_arsize  = is_word_q ? p_axi_size_4b : p_axi_size_8b;
    assign o_axi_arburst = p_axi_burst_incr;
    assign o_axi_rready  = (state_q == RD_WAIT);

    assign o_axi_awvalid = (state_q == WR_REQ) && (!aw_done_q);
    assign o_axi_awid    = {P_AXI_ID_W{1'b0}};
    assign o_axi_awaddr  = paddr_q;
    assign o_axi_awlen   = p_axi_len_1beat;
    assign o_axi_awsize  = is_word_q ? p_axi_size_4b : p_axi_size_8b;
    assign o_axi_awburst = p_axi_burst_incr;

    assign o_axi_wvalid  = (state_q == WR_REQ) && (!w_done_q);
    assign o_axi_wdata   = wr_data_q;
    assign o_axi_wstrb   = wr_strb_q;
    assign o_axi_wlast   = 1'b1;
    assign o_axi_bready  = (state_q == WR_WAIT);

    logic [p8_pkg::p_xlen-1:0] wb_data_ext;
    logic [p8_pkg::p_xlen-1:0] vaddr_ext;

    generate
        if (P_XLEN == p8_pkg::p_xlen) begin : g_wb_out_64
            assign wb_data_ext = wb_data_q;
            assign vaddr_ext   = vaddr_q;
        end
        else begin : g_wb_out_ext
            assign wb_data_ext = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, wb_data_q};
            assign vaddr_ext   = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, vaddr_q};
        end
    endgenerate

    always_comb begin
        o_wb_pkt           = '0;
        o_wb_pkt.valid     = (state_q == DONE) && (!i_flush);
        o_wb_pkt.tag       = tag_q;
        o_wb_pkt.rd        = rd_q;
        o_wb_pkt.rd_we     = rd_we_q;
        o_wb_pkt.data      = wb_data_ext;
        o_wb_pkt.exc_valid = exc_valid_q;
        o_wb_pkt.exc_cause = exc_cause_q;
        o_wb_pkt.tval      = exc_valid_q ? vaddr_ext : {p8_pkg::p_xlen{1'b0}};
    end

endmodule

`default_nettype wire
