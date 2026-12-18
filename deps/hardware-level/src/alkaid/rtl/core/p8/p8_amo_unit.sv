`default_nettype none

// ============================================================================
// Module: p8_amo_unit
// Description: Compact RV64A / RV32A Atomic Memory Operations unit (Pure RTL)
//              - 16-bit iterative AMO ALU (2 cycles .W, 4 cycles .D)
//              - Shared 53-bit reservation comparator with CARRY4 chains
//              - Shares paddr_q[11:0] with vaddr_hi_q[P_XLEN-1:12] for tval
//              - Mirrors .W rs2_data into [63:32] for 0-LUT o_axi_wdata
// ============================================================================
module p8_amo_unit #(
    parameter int P_XLEN     = p8_pkg::p_xlen,
    parameter int P_PA_W     = p8_pkg::p_pa_w,
    parameter int P_TAG_W    = p8_pkg::p_tag_w,
    parameter int P_AXI_ID_W = 4
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,

    input  wire logic                   i_flush,
    input  wire logic                   i_trap_valid,
    input  wire logic                   i_xret_valid,
    input  wire logic                   i_snoop_st_valid,
    input  wire logic [P_PA_W-1:0]      i_snoop_st_paddr,

    input  wire logic                   i_valid,
    input  wire logic [2:0]             i_funct3,
    input  wire logic [4:0]             i_amo_op,
    input  wire logic [P_TAG_W-1:0]     i_tag,
    input  wire logic [4:0]             i_rd,
    input  wire logic                   i_rd_we,
    input  wire logic [P_XLEN-1:0]      i_vaddr,
    input  wire logic [P_PA_W-1:0]      i_paddr,
    input  wire logic [P_XLEN-1:0]      i_rs2_data,
    output logic                        o_ready,
    output logic                        o_busy,
    output logic                        o_res_valid,

    input  wire logic                   i_wb_ready,
    output p8_pkg::wb_pkt_t             o_wb_pkt,

    output logic                        o_axi_arvalid,
    input  wire logic                   i_axi_arready,
    output logic [P_AXI_ID_W-1:0]       o_axi_arid,
    output logic [P_PA_W-1:0]           o_axi_araddr,
    output logic [7:0]                  o_axi_arlen,
    output logic [2:0]                  o_axi_arsize,
    output logic [1:0]                  o_axi_arburst,

    input  wire logic                   i_axi_rvalid,
    output logic                        o_axi_rready,
    input  wire logic [P_AXI_ID_W-1:0]  i_axi_rid,
    input  wire logic [63:0]            i_axi_rdata,
    input  wire logic [1:0]             i_axi_rresp,
    input  wire logic                   i_axi_rlast,

    output logic                        o_axi_awvalid,
    input  wire logic                   i_axi_awready,
    output logic [P_AXI_ID_W-1:0]       o_axi_awid,
    output logic [P_PA_W-1:0]           o_axi_awaddr,
    output logic [7:0]                  o_axi_awlen,
    output logic [2:0]                  o_axi_awsize,
    output logic [1:0]                  o_axi_awburst,

    output logic                        o_axi_wvalid,
    input  wire logic                   i_axi_wready,
    output logic [63:0]                 o_axi_wdata,
    output logic [7:0]                  o_axi_wstrb,
    output logic                        o_axi_wlast,

    input  wire logic                   i_axi_bvalid,
    output logic                        o_axi_bready,
    input  wire logic [P_AXI_ID_W-1:0]  i_axi_bid,
    input  wire logic [1:0]             i_axi_bresp
);

    localparam logic [2:0] p_f3_word          = 3'b010;

    localparam logic [4:0] p_amo_add          = 5'b00000;
    localparam logic [4:0] p_amo_swap         = 5'b00001;
    localparam logic [4:0] p_amo_lr           = 5'b00010;
    localparam logic [4:0] p_amo_sc           = 5'b00011;
    localparam logic [4:0] p_amo_xor          = 5'b00100;
    localparam logic [4:0] p_amo_or           = 5'b01000;
    localparam logic [4:0] p_amo_and          = 5'b01100;

    localparam logic [3:0] p_exc_ld_access    = 4'd5;
    localparam logic [3:0] p_exc_amo_misalign = 4'd6;
    localparam logic [3:0] p_exc_amo_access   = 4'd7;

    localparam logic [7:0] p_axi_len_1beat    = 8'd0;
    localparam logic [2:0] p_axi_size_4b      = 3'd2;
    localparam logic [2:0] p_axi_size_8b      = 3'd3;
    localparam logic [1:0] p_axi_burst_incr   = 2'b01;
    localparam logic [1:0] p_axi_resp_okay    = 2'b00;

    typedef enum logic [2:0] {
        IDLE     = 3'd0,
        RD_REQ   = 3'd1,
        RD_WAIT  = 3'd2,
        ALU_CALC = 3'd3,
        WR_REQ   = 3'd4,
        WR_WAIT  = 3'd5,
        DONE     = 3'd6
    } state_t;

    logic [P_AXI_ID_W-1:0] unused_axi_rid;
    logic                  unused_axi_rlast;
    logic [P_AXI_ID_W-1:0] unused_axi_bid;
    logic [2:0]            unused_snoop_lsb;
    logic [11:0]           unused_vaddr_lo;

    assign unused_axi_rid   = i_axi_rid;
    assign unused_axi_rlast = i_axi_rlast;
    assign unused_axi_bid   = i_axi_bid;
    assign unused_snoop_lsb = i_snoop_st_paddr[2:0];
    assign unused_vaddr_lo  = i_vaddr[11:0];

    // ------------------------------------------------------------------------
    // State & datapath registers
    // ------------------------------------------------------------------------
    state_t                 state_q;
    logic                   flushed_q;
    logic                   aw_done_q;
    logic                   w_done_q;

    // 1-entry LR/SC reservation set
    logic                   res_valid_q;
    logic [P_PA_W-1:2]      res_paddr_q;

    // Iterative 16-bit ALU state
    logic [1:0]             alu_idx_q;
    logic                   alu_carry_q;
    logic                   alu_copy_q;

    // Latched request & data registers (no reset on datapath -> FDRE)
    logic                   is_word_q;
    logic [4:0]             amo_op_q;
    logic [P_TAG_W-1:0]     tag_q;
    logic [4:0]             rd_q;
    logic                   rd_we_q;
    logic [P_XLEN-1:12]     vaddr_hi_q;
    logic [P_PA_W-1:0]      paddr_q;
    logic [P_XLEN-1:0]      rs2_data_q;
    logic [P_XLEN-1:0]      old_val_q;
    logic                   exc_valid_q;
    logic [3:0]             exc_cause_q;

    // ------------------------------------------------------------------------
    // Request decode & shared 53-bit reservation comparator (CARRY4 chains)
    // ------------------------------------------------------------------------
    logic              req_fire;
    logic              req_is_word;
    logic              req_is_sc;
    logic              req_misaligned;
    logic [P_PA_W-1:3] pa_cmp_dw;
    logic              pa_eq_res_dw;
    logic              snoop_hit_cur;
    logic              res_inv_ext;
    logic              sc_res_hit;

    assign o_ready     = (state_q == IDLE);
    assign o_busy      = (state_q != IDLE);
    assign o_res_valid = res_valid_q;

    assign req_fire   = i_valid && o_ready && (!i_flush);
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

    // Share 53-bit reservation DW comparator between IDLE (SC) and ALU_CALC (AMO inv)
    assign pa_cmp_dw = (state_q == IDLE) ? i_paddr[P_PA_W-1:3] : paddr_q[P_PA_W-1:3];

    generate
        begin : g_res_dw_cmp
            localparam int p_dw_w    = P_PA_W - 3;
            localparam int p_dw_grps = (p_dw_w + 2) / 3;
            logic [p_dw_grps-1:0] pa_grp_eq;
            logic [p_dw_grps:0]   pa_cmp_sum;
            logic [p_dw_grps-1:0] sn_grp_eq;
            logic [p_dw_grps:0]   sn_cmp_sum;

            for (genvar gk = 0; gk < p_dw_grps - 1; gk = gk + 1) begin : g_eq3
                assign pa_grp_eq[gk] = (pa_cmp_dw[3 + gk*3 +: 3] == res_paddr_q[3 + gk*3 +: 3]);
                assign sn_grp_eq[gk] = (i_snoop_st_paddr[3 + gk*3 +: 3] == res_paddr_q[3 + gk*3 +: 3]);
            end
            assign pa_grp_eq[p_dw_grps-1] =
                (pa_cmp_dw[P_PA_W-1 : 3 + (p_dw_grps-1)*3] == res_paddr_q[P_PA_W-1 : 3 + (p_dw_grps-1)*3]);
            assign sn_grp_eq[p_dw_grps-1] = i_snoop_st_valid &&
                (i_snoop_st_paddr[P_PA_W-1 : 3 + (p_dw_grps-1)*3] == res_paddr_q[P_PA_W-1 : 3 + (p_dw_grps-1)*3]);

            assign pa_cmp_sum    = {1'b0, pa_grp_eq} + (p_dw_grps + 1)'(1);
            assign sn_cmp_sum    = {1'b0, sn_grp_eq} + (p_dw_grps + 1)'(1);
            assign pa_eq_res_dw  = pa_cmp_sum[p_dw_grps];
            assign snoop_hit_cur = sn_cmp_sum[p_dw_grps];
        end
    endgenerate

    assign res_inv_ext = i_trap_valid || i_xret_valid || snoop_hit_cur;
    assign sc_res_hit  = res_valid_q && pa_eq_res_dw && (res_paddr_q[2] == i_paddr[2]) && (!res_inv_ext);

    // ------------------------------------------------------------------------
    // AXI4 handshake & read lane extraction
    // ------------------------------------------------------------------------
    logic              ar_fire;
    logic              r_fire;
    logic              r_fire_ok;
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
    assign r_resp_err   = (i_axi_rresp != p_axi_resp_okay);
    assign b_resp_err   = (i_axi_bresp != p_axi_resp_okay);
    assign r_fire_ok    = r_fire && (!flushed_q) && (!i_flush) && (!r_resp_err);
    assign aw_fire      = o_axi_awvalid && i_axi_awready;
    assign w_fire       = o_axi_wvalid && i_axi_wready;
    assign b_fire       = (state_q == WR_WAIT) && i_axi_bvalid && o_axi_bready;

    assign is_lr_q      = (amo_op_q == p_amo_lr);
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

    generate
        begin : g_lr_snoop_cmp
            localparam int p_dw_w    = P_PA_W - 3;
            localparam int p_dw_grps = (p_dw_w + 2) / 3;
            logic [p_dw_grps-1:0] lr_grp_eq;
            logic [p_dw_grps:0]   lr_cmp_sum;

            for (genvar gk = 0; gk < p_dw_grps - 1; gk = gk + 1) begin : g_eq3
                assign lr_grp_eq[gk] = (i_snoop_st_paddr[3 + gk*3 +: 3] == paddr_q[3 + gk*3 +: 3]);
            end
            assign lr_grp_eq[p_dw_grps-1] = i_snoop_st_valid &&
                (i_snoop_st_paddr[P_PA_W-1 : 3 + (p_dw_grps-1)*3] == paddr_q[P_PA_W-1 : 3 + (p_dw_grps-1)*3]);
            assign lr_cmp_sum   = {1'b0, lr_grp_eq} + (p_dw_grps + 1)'(1);
            assign snoop_hit_lr = lr_cmp_sum[p_dw_grps];
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Compact 16-bit Iterative AMO ALU (2 cycles for .W, 4 cycles for .D)
    // ------------------------------------------------------------------------
    logic [1:0]  alu_last_idx;
    logic        alu_at_last;
    logic        alu_start_copy;
    logic        alu_done;
    logic [15:0] alu_a_16;
    logic [15:0] alu_b_16;
    logic        is_minmax;
    logic        is_add;
    logic        is_alu_op;
    logic        do_sub;
    logic        alu_cin;
    logic [15:0] alu_b_eff;
    logic [17:0] alu_add_ext;
    logic        unused_alu_add_lsb;
    assign unused_alu_add_lsb = alu_add_ext[0];
    logic [15:0] alu_sum_16;
    logic        alu_cout;
    logic        cmp_lt_u;
    logic        cmp_lt_s;
    logic        cmp_lt;
    logic        pick_mem;
    logic [1:0]  logic_sel;
    logic [15:0] logic_16;
    logic [15:0] amo_alu_16;

    generate
        if (P_XLEN == 64) begin : g_alu_mux_64
            assign alu_last_idx = is_word_q ? 2'd1 : 2'd3;
            always_comb begin
                case (alu_idx_q)
                    2'd0:    begin alu_a_16 = old_val_q[15:0];  alu_b_16 = rs2_data_q[15:0];  end
                    2'd1:    begin alu_a_16 = old_val_q[31:16]; alu_b_16 = rs2_data_q[31:16]; end
                    2'd2:    begin alu_a_16 = old_val_q[47:32]; alu_b_16 = rs2_data_q[47:32]; end
                    default: begin alu_a_16 = old_val_q[63:48]; alu_b_16 = rs2_data_q[63:48]; end
                endcase
            end
        end
        else begin : g_alu_mux_32
            assign alu_last_idx = 2'd1;
            assign alu_a_16     = alu_idx_q[0] ? old_val_q[31:16]  : old_val_q[15:0];
            assign alu_b_16     = alu_idx_q[0] ? rs2_data_q[31:16] : rs2_data_q[15:0];
        end
    endgenerate

    assign is_minmax      = amo_op_q[4];
    assign is_add         = (amo_op_q == p_amo_add);
    assign is_alu_op      = is_add || (amo_op_q == p_amo_xor) || (amo_op_q == p_amo_or) || (amo_op_q == p_amo_and);
    assign do_sub         = is_minmax;
    assign alu_cin        = (alu_idx_q == 2'd0) ? do_sub : alu_carry_q;
    assign alu_b_eff      = alu_b_16 ^ {16{do_sub}};
    assign alu_add_ext    = {1'b0, alu_a_16, alu_cin} + {1'b0, alu_b_eff, alu_cin};
    assign alu_sum_16     = alu_add_ext[16:1];
    assign alu_cout       = alu_add_ext[17];

    assign cmp_lt_u       = ~alu_cout;
    assign cmp_lt_s       = (alu_a_16[15] ^ alu_b_16[15]) ? alu_a_16[15] : alu_sum_16[15];
    assign cmp_lt         = amo_op_q[3] ? cmp_lt_u : cmp_lt_s;
    assign pick_mem       = amo_op_q[2] ? (~cmp_lt) : cmp_lt;

    assign alu_at_last    = (alu_idx_q == alu_last_idx);
    assign alu_start_copy = is_minmax && (!alu_copy_q) && alu_at_last && pick_mem;
    assign alu_done       = (amo_op_q == p_amo_swap)
                         || (alu_at_last && (!alu_start_copy));

    assign logic_sel =
        (amo_op_q == p_amo_and) ? 2'b10 :
        (amo_op_q == p_amo_or)  ? 2'b01 :
        (amo_op_q == p_amo_xor) ? 2'b00 :
                                  2'b11;

    always_comb begin
        case (logic_sel)
            2'b00:   logic_16 = alu_a_16 ^ alu_b_16;
            2'b01:   logic_16 = alu_a_16 | alu_b_16;
            2'b10:   logic_16 = alu_a_16 & alu_b_16;
            default: logic_16 = alu_a_16;
        endcase
    end

    assign amo_alu_16 = alu_copy_q ? alu_a_16 : (is_add ? alu_sum_16 : logic_16);

    // ------------------------------------------------------------------------
    // Next-State Logic
    // ------------------------------------------------------------------------
    state_t state_nxt;

    always_comb begin
        state_nxt = state_q;

        case (state_q)
            IDLE: begin
                if (req_fire) begin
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
                else if (i_flush) begin
                    state_nxt = IDLE;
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
                else if (alu_done) begin
                    state_nxt = WR_REQ;
                end
            end

            WR_REQ: begin
                if ((aw_done_q || aw_fire) && (w_done_q || w_fire)) begin
                    state_nxt = WR_WAIT;
                end
                else if (i_flush && (!aw_done_q) && (!w_done_q) && (!aw_fire) && (!w_fire)) begin
                    state_nxt = IDLE;
                end
            end

            WR_WAIT: begin
                if (b_fire) begin
                    state_nxt = (flushed_q || i_flush) ? IDLE : DONE;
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
    // Sequential Control & Reservation State (Resettable -> FDCE)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state_q     <= IDLE;
            flushed_q   <= 1'b0;
            aw_done_q   <= 1'b0;
            w_done_q    <= 1'b0;
            res_valid_q <= 1'b0;
            exc_valid_q <= 1'b0;
            alu_idx_q   <= 2'd0;
            alu_carry_q <= 1'b0;
            alu_copy_q  <= 1'b0;
        end
        else begin
            state_q <= state_nxt;

            // Track flush while AXI transaction is in flight
            if (state_nxt == IDLE) begin
                flushed_q <= 1'b0;
            end
            else if (i_flush) begin
                flushed_q <= 1'b1;
            end

            // Track independent AW/W handshakes
            if (state_q == WR_REQ) begin
                if (state_nxt != WR_REQ) begin
                    aw_done_q <= 1'b0;
                    w_done_q  <= 1'b0;
                end
                else begin
                    if (aw_fire) aw_done_q <= 1'b1;
                    if (w_fire)  w_done_q  <= 1'b1;
                end
            end
            else begin
                aw_done_q <= 1'b0;
                w_done_q  <= 1'b0;
            end

            // Iterative 16-bit ALU index/carry/copy control
            if ((state_q == ALU_CALC) && (!i_flush) && (!alu_done)) begin
                if (alu_start_copy) begin
                    alu_idx_q   <= 2'd0;
                    alu_carry_q <= 1'b0;
                    alu_copy_q  <= 1'b1;
                end
                else begin
                    alu_idx_q   <= alu_idx_q + 2'd1;
                    alu_carry_q <= alu_cout;
                end
            end
            else begin
                alu_idx_q   <= 2'd0;
                alu_carry_q <= 1'b0;
                alu_copy_q  <= 1'b0;
            end

            // LR/SC reservation valid state
            if (res_inv_ext) begin
                res_valid_q <= 1'b0;
            end
            else if (req_fire && (!req_misaligned) && req_is_sc) begin
                res_valid_q <= 1'b0;
            end
            else if (r_fire_ok && is_lr_q) begin
                res_valid_q <= (!snoop_hit_lr) && (!i_trap_valid) && (!i_xret_valid);
            end
            else if ((state_q == ALU_CALC) && alu_done && (!i_flush) && pa_eq_res_dw) begin
                res_valid_q <= 1'b0;
            end

            // Exception valid tracking
            if (req_fire) begin
                exc_valid_q <= req_misaligned;
            end
            else if ((state_q == RD_WAIT) && r_fire && (!flushed_q) && (!i_flush) && r_resp_err) begin
                exc_valid_q <= 1'b1;
            end
            else if ((state_q == WR_WAIT) && b_fire && (!flushed_q) && (!i_flush) && b_resp_err) begin
                exc_valid_q <= 1'b1;
            end
            else if (state_nxt == IDLE) begin
                exc_valid_q <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------------------
    // Sequential Datapath Registers (No Reset -> Pure FDRE with CE)
    // ------------------------------------------------------------------------
    logic alu_wr_en;
    assign alu_wr_en = (state_q == ALU_CALC) && (!i_flush) && (is_alu_op || alu_copy_q);

    always_ff @(posedge clk) begin
        if (req_fire) begin
            is_word_q   <= req_is_word;
            amo_op_q    <= i_amo_op;
            tag_q       <= i_tag;
            rd_q        <= i_rd;
            rd_we_q     <= i_rd_we;
            vaddr_hi_q  <= i_vaddr[P_XLEN-1:12];
            paddr_q     <= i_paddr;
            if (req_misaligned) begin
                exc_cause_q <= p_exc_amo_misalign;
            end
            if (req_is_sc) begin
                old_val_q <= {{(P_XLEN - 1){1'b0}}, ~sc_res_hit};
            end
        end
        else if ((state_q == RD_WAIT) && r_fire && (!flushed_q) && (!i_flush)) begin
            if (r_resp_err) begin
                exc_cause_q <= is_lr_q ? p_exc_ld_access : p_exc_amo_access;
            end
            else begin
                old_val_q <= rd_loaded_val;
            end
        end
        else if ((state_q == WR_WAIT) && b_fire && (!flushed_q) && (!i_flush) && b_resp_err) begin
            exc_cause_q <= p_exc_amo_access;
        end

        if (r_fire_ok && is_lr_q) begin
            res_paddr_q <= paddr_q[P_PA_W-1:2];
        end
    end

    // rs2_data_q holds write-back operand; mirrors .W into [63:32] for 0-LUT o_axi_wdata
    generate
        if (P_XLEN == 64) begin : g_dp_64
            always_ff @(posedge clk) begin
                if (req_fire) begin
                    rs2_data_q <= req_is_word ? {i_rs2_data[31:0], i_rs2_data[31:0]}
                                              : i_rs2_data;
                end
                else if (alu_wr_en) begin
                    if (alu_idx_q == 2'd0) begin
                        rs2_data_q[15:0] <= amo_alu_16;
                        if (is_word_q) rs2_data_q[47:32] <= amo_alu_16;
                    end
                    if (alu_idx_q == 2'd1) begin
                        rs2_data_q[31:16] <= amo_alu_16;
                        if (is_word_q) rs2_data_q[63:48] <= amo_alu_16;
                    end
                    if (alu_idx_q == 2'd2) rs2_data_q[47:32] <= amo_alu_16;
                    if (alu_idx_q == 2'd3) rs2_data_q[63:48] <= amo_alu_16;
                end
            end
        end
        else begin : g_dp_32
            always_ff @(posedge clk) begin
                if (req_fire) begin
                    rs2_data_q <= i_rs2_data;
                end
                else if (alu_wr_en) begin
                    if (alu_idx_q == 2'd0) rs2_data_q[15:0]  <= amo_alu_16;
                    if (alu_idx_q == 2'd1) rs2_data_q[31:16] <= amo_alu_16;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // AXI4 Master Outputs
    // ------------------------------------------------------------------------
    assign o_axi_arvalid = (state_q == RD_REQ);
    assign o_axi_arid    = {P_AXI_ID_W{1'b0}};
    assign o_axi_araddr  = {paddr_q[P_PA_W-1:3], 3'b000};
    assign o_axi_arlen   = p_axi_len_1beat;
    assign o_axi_arsize  = p_axi_size_8b;
    assign o_axi_arburst = p_axi_burst_incr;
    assign o_axi_rready  = (state_q == RD_WAIT);

    assign o_axi_awvalid = (state_q == WR_REQ) && (!aw_done_q);
    assign o_axi_awid    = {P_AXI_ID_W{1'b0}};
    assign o_axi_awaddr  = {paddr_q[P_PA_W-1:3], is_word_q ? paddr_q[2] : 1'b0, 2'b00};
    assign o_axi_awlen   = p_axi_len_1beat;
    assign o_axi_awsize  = is_word_q ? p_axi_size_4b : p_axi_size_8b;
    assign o_axi_awburst = p_axi_burst_incr;

    assign o_axi_wvalid  = (state_q == WR_REQ) && (!w_done_q);
    assign o_axi_wstrb   = is_word_q ? (paddr_q[2] ? 8'hF0 : 8'h0F) : 8'hFF;
    assign o_axi_wlast   = 1'b1;
    assign o_axi_bready  = (state_q == WR_WAIT);

    generate
        if (P_XLEN == 64) begin : g_wdata_64
            assign o_axi_wdata = rs2_data_q;
        end
        else begin : g_wdata_32
            assign o_axi_wdata = {rs2_data_q, rs2_data_q};
        end
    endgenerate

    // ------------------------------------------------------------------------
    // WB Packet Output
    // ------------------------------------------------------------------------
    logic [p8_pkg::p_xlen-1:0] wb_data_ext;
    logic [p8_pkg::p_xlen-1:0] wb_tval_ext;

    generate
        if (P_XLEN == p8_pkg::p_xlen) begin : g_wb_out_64
            assign wb_data_ext = old_val_q;
            assign wb_tval_ext = {vaddr_hi_q, paddr_q[11:0]};
        end
        else begin : g_wb_out_32
            assign wb_data_ext = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, old_val_q};
            assign wb_tval_ext = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, vaddr_hi_q, paddr_q[11:0]};
        end
    endgenerate

    always_comb begin
        o_wb_pkt.valid     = (state_q == DONE) && (!i_flush);
        o_wb_pkt.tag       = tag_q;
        o_wb_pkt.rd        = rd_q;
        o_wb_pkt.rd_we     = rd_we_q && (!exc_valid_q);
        o_wb_pkt.data      = wb_data_ext;
        o_wb_pkt.exc_valid = exc_valid_q;
        o_wb_pkt.exc_cause = exc_cause_q;
        o_wb_pkt.tval      = exc_valid_q ? wb_tval_ext : {p8_pkg::p_xlen{1'b0}};
    end

endmodule

`default_nettype wire
