`default_nettype none

// ============================================================================
// Module: p8_mul_div_unit
// Description: Parameterized RV64M/RV32M Multiply/Divide execution unit for
//              the Alkaid P8 core.
//              - P_USE_BOOTH_MUL = 1'b0 (default, FPGA-friendly):
//                  2-cycle unified pipelined DSP48E1 multiplier + compact
//                  shared-subtractor restoring divider.
//              - P_USE_BOOTH_MUL = 1'b1 (ASIC-oriented):
//                  3-cycle Radix-4 Booth Wallace-tree multiplier + chunked
//                  early-exit restoring divider.
// ============================================================================
module p8_mul_div_unit #(
    parameter int P_XLEN          = p8_pkg::p_xlen,
    parameter int P_TAG_W         = p8_pkg::p_tag_w,
    parameter int P_ENABLE_ZBC    = p8_pkg::p_enable_zbc,
    parameter bit P_USE_BOOTH_MUL = 1'b0
) (
    input  wire logic                 clk,
    input  wire logic                 rst_n,
    input  wire logic                 i_flush,
    input  wire logic                 i_valid,
    input  wire logic [2:0]           i_funct3,
    input  wire logic                 i_is_clmul,
    input  wire logic [1:0]           i_clmul_op,
    input  wire logic                 i_is_word_op,
    input  wire logic [P_TAG_W-1:0]   i_tag,
    input  wire logic [4:0]           i_rd,
    input  wire logic                 i_rd_we,
    input  wire logic [P_XLEN-1:0]    i_rs1_data,
    input  wire logic [P_XLEN-1:0]    i_rs2_data,
    output logic                      o_ready,
    output logic                      o_busy,
    input  wire logic                 i_wb_ready,
    output p8_pkg::wb_pkt_t           o_wb_pkt,
    output logic                      o_wk_valid,
    output logic [P_TAG_W-1:0]        o_wk_tag,
    output logic [P_XLEN-1:0]         o_wk_data
);

    generate
        if (P_USE_BOOTH_MUL) begin : g_asic_booth
            p8_mul_div_unit_booth #(
                .P_XLEN       (P_XLEN),
                .P_TAG_W      (P_TAG_W),
                .P_ENABLE_ZBC (P_ENABLE_ZBC)
            ) u_booth (
                .clk          (clk),
                .rst_n        (rst_n),
                .i_flush      (i_flush),
                .i_valid      (i_valid),
                .i_funct3     (i_funct3),
                .i_is_clmul   (i_is_clmul),
                .i_clmul_op   (i_clmul_op),
                .i_is_word_op (i_is_word_op),
                .i_tag        (i_tag),
                .i_rd         (i_rd),
                .i_rd_we      (i_rd_we),
                .i_rs1_data   (i_rs1_data),
                .i_rs2_data   (i_rs2_data),
                .o_ready      (o_ready),
                .o_busy       (o_busy),
                .i_wb_ready   (i_wb_ready),
                .o_wb_pkt     (o_wb_pkt),
                .o_wk_valid   (o_wk_valid),
                .o_wk_tag     (o_wk_tag),
                .o_wk_data    (o_wk_data)
            );
        end else begin : g_fpga_dsp
            p8_mul_div_unit_dsp #(
                .P_XLEN       (P_XLEN),
                .P_TAG_W      (P_TAG_W),
                .P_ENABLE_ZBC (P_ENABLE_ZBC)
            ) u_dsp (
                .clk          (clk),
                .rst_n        (rst_n),
                .i_flush      (i_flush),
                .i_valid      (i_valid),
                .i_funct3     (i_funct3),
                .i_is_clmul   (i_is_clmul),
                .i_clmul_op   (i_clmul_op),
                .i_is_word_op (i_is_word_op),
                .i_tag        (i_tag),
                .i_rd         (i_rd),
                .i_rd_we      (i_rd_we),
                .i_rs1_data   (i_rs1_data),
                .i_rs2_data   (i_rs2_data),
                .o_ready      (o_ready),
                .o_busy       (o_busy),
                .i_wb_ready   (i_wb_ready),
                .o_wb_pkt     (o_wb_pkt),
                .o_wk_valid   (o_wk_valid),
                .o_wk_tag     (o_wk_tag),
                .o_wk_data    (o_wk_data)
            );
        end
    endgenerate

endmodule : p8_mul_div_unit

// ============================================================================
// FPGA-Oriented 2-Cycle DSP48E1 Implementation (P_USE_BOOTH_MUL = 1'b0)
// ============================================================================
// ============================================================================
// Module: p8_mul_div_unit
// Description: RV64M (and RV32M when P_XLEN=32) Multiply/Divide execution unit
//              for the 8-stage, 3-wide superscalar Alkaid P8 core.
//
//              Multiplier (2-cycle unified pipelined DSP48E1-friendly):
//                - M1: Signed/unsigned extended (P_XLEN+1)x(P_XLEN+1) multiply
//                      inferred onto DSP48E1 tiles, registered into M1 FFs.
//                - M2: MUL/MULW/MULH* result selection -> WB/WK registers.
//                - Latency: 2 cycles for all MUL/MULW/MULH/MULHSU/MULHU.
//                - Throughput: 1 op/cycle when divider and CLMUL are idle.
//                - Direct registered wakeup output (o_wk_valid/tag/data) fires
//                  when the MUL/DIV result enters the completion register.
//
//              Divider (compact iterative restoring divider):
//                - Shared (P_XLEN+1)-bit subtractor/negator across operand abs
//                  (DIV_PREP_A/B), 1-bit/cycle restoring loop (DIV_RUN), and
//                  sign restoration (DIV_FIN).
//                - Supports DIV, DIVU, REM, REMU, DIVW, DIVUW, REMW, REMUW
//                  with exact RISC-V div-by-zero and INT_MIN/-1 semantics.
// ============================================================================
module p8_mul_div_unit_dsp #(
    parameter int P_XLEN       = p8_pkg::p_xlen,
    parameter int P_TAG_W      = p8_pkg::p_tag_w,
    parameter int P_ENABLE_ZBC = p8_pkg::p_enable_zbc
) (
    input  wire logic                 clk,
    input  wire logic                 rst_n,

    // Pipeline flush (synchronously cancels all in-flight MUL/DIV operations)
    input  wire logic                 i_flush,

    // Issue interface (matches p8_icq_issue muldiv port)
    input  wire logic                 i_valid,
    input  wire logic [2:0]           i_funct3,      // RV64M/RV32M funct3 (inst[14:12])
    input  wire logic                 i_is_clmul,
    input  wire logic [1:0]           i_clmul_op,
    input  wire logic                 i_is_word_op,  // 1 for MULW/DIVW/DIVUW/REMW/REMUW
    input  wire logic [P_TAG_W-1:0]   i_tag,
    input  wire logic [4:0]           i_rd,
    input  wire logic                 i_rd_we,
    input  wire logic [P_XLEN-1:0]    i_rs1_data,
    input  wire logic [P_XLEN-1:0]    i_rs2_data,
    output logic                      o_ready,
    output logic                      o_busy,

    // Completion interface (matches p8_commit_wb slow WB port / p8_pkg::wb_pkt_t)
    input  wire logic                 i_wb_ready,
    output p8_pkg::wb_pkt_t           o_wb_pkt,

    // Direct registered wakeup / bypass interface (0-bubble ICQ wakeup)
    output logic                      o_wk_valid,
    output logic [P_TAG_W-1:0]        o_wk_tag,
    output logic [P_XLEN-1:0]         o_wk_data
);

    // ------------------------------------------------------------------------
    // Local parameters
    // ------------------------------------------------------------------------
    localparam int p_prod_w          = 2 * P_XLEN;
    localparam int p_cnt_w           = $clog2(P_XLEN);   // 6 for RV64, 5 for RV32
    localparam int p_xlen_slices     = P_XLEN / 32;      // 2 for RV64, 1 for RV32
    localparam int p_clmul_pp_w      = P_XLEN + (P_XLEN / 2) - 1;
    localparam int p_clmul_pp_slices = (p_clmul_pp_w + 31) / 32;
    localparam int p_clmul_en_w      = (2 * p_clmul_pp_slices) + p_xlen_slices + 1;

    localparam logic [2:0] p_f3_mul    = 3'b000;
    localparam logic [2:0] p_f3_mulh   = 3'b001;
    localparam logic [2:0] p_f3_mulhsu = 3'b010;
    localparam logic [2:0] p_f3_div    = 3'b100;
    localparam logic [2:0] p_f3_rem    = 3'b110;
    localparam logic [2:0] p_f3_remu   = 3'b111;

    localparam logic [p_cnt_w-1:0] p_cnt_zero = '0;
    localparam logic [p_cnt_w-1:0] p_cnt_one  = p_cnt_w'(1);
    localparam logic [p_cnt_w-1:0] p_cnt_full = p_cnt_w'(P_XLEN - 1);

    // ------------------------------------------------------------------------
    // Divider FSM state encoding
    // ------------------------------------------------------------------------
    typedef enum logic [2:0] {
        DIV_IDLE   = 3'd0,
        DIV_PREP_A = 3'd1,
        DIV_PREP_B = 3'd2,
        DIV_RUN    = 3'd3,
        DIV_FIN    = 3'd4
    } div_state_t;

    // ------------------------------------------------------------------------
    // Registers / State (*_q)
    // ------------------------------------------------------------------------
    // Multiplier Pipeline Stage 1 (M1)
    logic                m1_valid_q;
    logic [P_TAG_W-1:0]  m1_tag_q;
    logic [4:0]          m1_rd_q;
    logic                m1_rd_we_q;
    logic                m1_is_high_q;
    logic                m1_is_word_q;
    logic [p_prod_w-1:0] m1_prod_q;

    // Divider FSM & Datapath
    div_state_t          div_state_q;
    div_state_t          div_state_nxt;
    logic [P_TAG_W-1:0]  div_tag_q;
    logic [4:0]          div_rd_q;
    logic                div_rd_we_q;
    logic                div_is_signed_q;
    logic                div_is_rem_q;
    logic                div_is_word_q;
    logic                div_op2_sign_q;
    logic                div_res_neg_q;
    logic                div_force_all1_q;
    logic [p_cnt_w-1:0]  div_cnt_q;
    logic [P_XLEN-1:0]   div_rem_q;
    logic [P_XLEN-1:0]   div_quot_q;
    logic [P_XLEN-1:0]   div_dvsr_q;

    // Registered Writeback & Direct Wakeup Outputs (o_wb_pkt, o_wk_*)
    logic                wb_valid_q;
    logic                wb_skid_valid_q;
    logic                wk_valid_q;
    logic [P_TAG_W-1:0]  wb_tag_q;
    logic [4:0]          wb_rd_q;
    logic                wb_rd_we_q;
    logic [P_XLEN-1:0]   wb_data_q;
    logic [P_TAG_W-1:0]  wb_skid_tag_q;
    logic [4:0]          wb_skid_rd_q;
    logic                wb_skid_rd_we_q;
    logic [P_XLEN-1:0]   wb_skid_data_q;

    // ------------------------------------------------------------------------
    // Issue & Backpressure Control
    // ------------------------------------------------------------------------
    logic wb_skid_capture;
    logic wb_skid_valid_nxt;
    logic mul_pipe_en;
    logic issue_fire;
    logic issue_is_div;
    logic issue_mul_fire;
    logic issue_div_fire;
    logic mul_inflight;

    logic               clmul_busy;
    logic               clmul_o_valid;
    logic [P_TAG_W-1:0] clmul_o_tag;
    logic [P_XLEN-1:0]  clmul_o_result;
    logic [4:0]         clmul_o_rd;
    logic               clmul_o_rd_we;
    logic               issue_clmul_fire;

    assign wb_skid_capture   = (!wb_skid_valid_q) && wb_valid_q && (!i_wb_ready);
    assign wb_skid_valid_nxt = (wb_skid_valid_q || wb_valid_q) && (!i_wb_ready);
    assign mul_pipe_en       = !wb_skid_valid_q;

    assign o_ready          = (div_state_q == DIV_IDLE) && (!wb_skid_valid_q) && (!clmul_busy);
    assign o_busy           = m1_valid_q || clmul_busy
                           || (div_state_q != DIV_IDLE) || wb_valid_q || wb_skid_valid_q;
    assign mul_inflight     = m1_valid_q || clmul_busy;

    assign issue_fire       = i_valid && o_ready && (!i_flush);
    assign issue_is_div     = i_funct3[2];
    assign issue_clmul_fire = (P_ENABLE_ZBC != 0) && issue_fire && i_is_clmul;
    assign issue_mul_fire   = issue_fire && (!issue_is_div) && (!issue_clmul_fire);
    assign issue_div_fire   = issue_fire && issue_is_div && (!issue_clmul_fire);

    // ------------------------------------------------------------------------
    // Optional Zbc CLMUL Subunit
    // ------------------------------------------------------------------------
    generate
        if (P_ENABLE_ZBC != 0) begin : g_zbc_unit
            logic [4:0]              c1_rd_q;
            logic                    c1_rd_we_q;
            logic [4:0]              c2_rd_q;
            logic                    c2_rd_we_q;
            logic [p_clmul_en_w-1:0] clmul_i_en_v;

            assign clmul_i_en_v = {p_clmul_en_w{mul_pipe_en}};

            p8_clmul_unit #(
                .P_XLEN       (P_XLEN),
                .P_ENABLE_ZBC (P_ENABLE_ZBC),
                .P_TAG_W      (P_TAG_W)
            ) u_clmul (
                .clk        (clk),
                .rst_n      (rst_n),
                .i_flush    (i_flush),
                .i_en_v     (clmul_i_en_v),
                .i_valid    (issue_clmul_fire),
                .i_tag      (i_tag),
                .i_clmul_op (i_clmul_op),
                .i_op1      (i_rs1_data),
                .i_op2      (i_rs2_data),
                .o_busy     (clmul_busy),
                .o_valid    (clmul_o_valid),
                .o_tag      (clmul_o_tag),
                .o_result   (clmul_o_result)
            );

            always_ff @(posedge clk) begin
                if (mul_pipe_en) begin
                    c1_rd_q    <= i_rd;
                    c1_rd_we_q <= i_rd_we;
                    c2_rd_q    <= c1_rd_q;
                    c2_rd_we_q <= c1_rd_we_q;
                end
            end

            assign clmul_o_rd    = c2_rd_q;
            assign clmul_o_rd_we = c2_rd_we_q;
        end
        else begin : g_no_zbc_unit
            logic unused_zbc_ctrl;
            assign unused_zbc_ctrl = i_is_clmul ^ (^i_clmul_op);
            assign clmul_busy      = 1'b0;
            assign clmul_o_valid   = 1'b0;
            assign clmul_o_tag     = '0;
            assign clmul_o_result  = '0;
            assign clmul_o_rd      = 5'd0;
            assign clmul_o_rd_we   = 1'b0;
        end
    endgenerate

    // ========================================================================
    // 2-CYCLE UNIFIED PIPELINED DSP48E1 MULTIPLIER (MUL/MULW/MULH/MULHSU/MULHU)
    // ========================================================================
    logic                       mul_a_signed;
    logic                       mul_b_signed;
    logic                       mul_a_sign;
    logic                       mul_b_sign;
    logic                       mul_is_high;
    logic                       mul_is_word;
    logic signed [P_XLEN:0]     mul_a_ext;
    logic signed [P_XLEN:0]     mul_b_ext;
    logic signed [p_prod_w+1:0] mul_prod_full;
    logic [1:0]                 unused_mul_prod_hi;
    logic [P_XLEN-1:0]          m2_prod_sel;
    logic [P_XLEN-1:0]          m2_result;

    assign mul_a_signed       = (i_funct3 == p_f3_mulh) || (i_funct3 == p_f3_mulhsu);
    assign mul_b_signed       = (i_funct3 == p_f3_mulh);
    assign mul_a_sign         = mul_a_signed && i_rs1_data[P_XLEN-1];
    assign mul_b_sign         = mul_b_signed && i_rs2_data[P_XLEN-1];
    assign mul_is_high        = (i_funct3 != p_f3_mul);
    assign mul_is_word        = (P_XLEN == 64) ? i_is_word_op : 1'b0;

    assign mul_a_ext          = $signed({mul_a_sign, i_rs1_data});
    assign mul_b_ext          = $signed({mul_b_sign, i_rs2_data});
    assign mul_prod_full      = mul_a_ext * mul_b_ext;
    assign unused_mul_prod_hi = mul_prod_full[p_prod_w+1:p_prod_w];

    assign m2_prod_sel = m1_is_high_q ? m1_prod_q[p_prod_w-1:P_XLEN] : m1_prod_q[P_XLEN-1:0];

    generate
        if (P_XLEN == 64) begin : g_m2_res_64
            assign m2_result = m1_is_word_q ? {{32{m1_prod_q[31]}}, m1_prod_q[31:0]} : m2_prod_sel;
        end
        else begin : g_m2_res_32
            logic unused_m1_is_word;
            assign unused_m1_is_word = m1_is_word_q;
            assign m2_result         = m2_prod_sel;
        end
    endgenerate

    // ========================================================================
    // COMPACT RESTORING DIVIDER (Shared (P_XLEN+1)-bit Subtractor/Negator)
    // ========================================================================
    logic                issue_div_signed;
    logic [P_XLEN-1:0]   issue_div_op1;
    logic [P_XLEN-1:0]   issue_div_op2;

    logic                div_op1_sign;
    logic                div_op2_sign;
    logic                div_by_zero;
    logic                div_signed_ovf;
    logic                div_is_special;

    // Shared (P_XLEN+1)-bit subtractor: div_sub_res = div_sub_a - div_sub_b
    logic [P_XLEN:0]     div_sub_a;
    logic [P_XLEN:0]     div_sub_b;
    logic [P_XLEN:0]     div_sub_res;
    logic                div_sub_ge;

    logic [P_XLEN-1:0]   div_raw_mag;
    logic [P_XLEN-1:0]   div_fin_raw;
    logic [P_XLEN-1:0]   div_fin_res;
    logic [p_cnt_w-1:0]  div_cnt_dec;
    logic                unused_cnt_bo;

    assign issue_div_signed = (i_funct3 == p_f3_div) || (i_funct3 == p_f3_rem);

    generate
        if (P_XLEN == 64) begin : g_div_op_64
            logic op1_is_min;
            logic op2_is_m1;

            assign issue_div_op1 = i_is_word_op
                ? {{32{issue_div_signed && i_rs1_data[31]}}, i_rs1_data[31:0]}
                : i_rs1_data;
            assign issue_div_op2 = i_is_word_op
                ? {{32{issue_div_signed && i_rs2_data[31]}}, i_rs2_data[31:0]}
                : i_rs2_data;

            assign div_op1_sign = div_is_signed_q && div_quot_q[63];
            assign div_op2_sign = div_is_signed_q && div_dvsr_q[63];
            assign div_by_zero  = (div_dvsr_q == 64'd0);

            assign op1_is_min = div_is_word_q
                ? (div_quot_q == 64'hFFFF_FFFF_8000_0000)
                : (div_quot_q == 64'h8000_0000_0000_0000);
            assign op2_is_m1  = (div_dvsr_q == 64'hFFFF_FFFF_FFFF_FFFF);

            assign div_signed_ovf = div_is_signed_q && op1_is_min && op2_is_m1;
        end
        else begin : g_div_op_32
            assign issue_div_op1  = i_rs1_data;
            assign issue_div_op2  = i_rs2_data;
            assign div_op1_sign   = div_is_signed_q && div_quot_q[P_XLEN-1];
            assign div_op2_sign   = div_is_signed_q && div_dvsr_q[P_XLEN-1];
            assign div_by_zero    = (div_dvsr_q == {P_XLEN{1'b0}});
            assign div_signed_ovf = div_is_signed_q
                                 && (div_quot_q == {1'b1, {(P_XLEN - 1){1'b0}}})
                                 && (div_dvsr_q == {P_XLEN{1'b1}});
        end
    endgenerate

    assign div_is_special = div_by_zero || div_signed_ovf;
    assign div_raw_mag    = div_is_rem_q ? div_rem_q : div_quot_q;

    // Shared subtractor operand mux:
    //   DIV_RUN:                   {div_rem_q, div_quot_q[P_XLEN-1]} - {1'b0, div_dvsr_q}
    //   DIV_PREP_B:                0 - div_dvsr_q
    //   DIV_PREP_A / DIV_FIN:      0 - (use_rem ? div_rem_q : div_quot_q)
    logic div_sub_use_dvsr;
    logic div_sub_use_rem;

    assign div_sub_use_dvsr = (div_state_q == DIV_RUN) || (div_state_q == DIV_PREP_B);
    assign div_sub_use_rem  = (div_state_q == DIV_FIN) && div_is_rem_q;

    assign div_sub_a = (div_state_q == DIV_RUN)
        ? {div_rem_q, div_quot_q[P_XLEN-1]}
        : {(P_XLEN + 1){1'b0}};

    assign div_sub_b = div_sub_use_dvsr ? {1'b0, div_dvsr_q} :
                       div_sub_use_rem  ? {1'b0, div_rem_q}  :
                                          {1'b0, div_quot_q};

    assign div_sub_res = div_sub_a - div_sub_b;
    assign div_sub_ge  = !div_sub_res[P_XLEN];

    assign div_fin_raw = div_force_all1_q ? {P_XLEN{1'b1}} :
                         div_res_neg_q    ? div_sub_res[P_XLEN-1:0] :
                                            div_raw_mag;

    generate
        if (P_XLEN == 64) begin : g_div_fin_64
            assign div_fin_res = div_is_word_q ? {{32{div_fin_raw[31]}}, div_fin_raw[31:0]} : div_fin_raw;
        end
        else begin : g_div_fin_32
            logic unused_div_is_word;
            assign unused_div_is_word = div_is_word_q;
            assign div_fin_res        = div_fin_raw;
        end
    endgenerate

    assign {unused_cnt_bo, div_cnt_dec} = {1'b0, div_cnt_q} - {1'b0, p_cnt_one};

    // ------------------------------------------------------------------------
    // Divider Next-State Logic (3-part FSM)
    // ------------------------------------------------------------------------
    logic div_wb_can_complete;
    assign div_wb_can_complete = mul_pipe_en && (!mul_inflight);

    always_comb begin
        div_state_nxt = div_state_q;

        case (div_state_q)
            DIV_IDLE: begin
                if (issue_div_fire) begin
                    div_state_nxt = DIV_PREP_A;
                end
            end

            DIV_PREP_A: begin
                if (div_is_special) begin
                    div_state_nxt = DIV_FIN;
                end
                else begin
                    div_state_nxt = DIV_PREP_B;
                end
            end

            DIV_PREP_B: begin
                div_state_nxt = DIV_RUN;
            end

            DIV_RUN: begin
                if (div_cnt_q == p_cnt_zero) begin
                    div_state_nxt = DIV_FIN;
                end
            end

            DIV_FIN: begin
                if (div_wb_can_complete) begin
                    div_state_nxt = DIV_IDLE;
                end
            end

            default: begin
                div_state_nxt = DIV_IDLE;
            end
        endcase
    end

    // ========================================================================
    // SEQUENTIAL LOGIC
    // ========================================================================

    // ------------------------------------------------------------------------
    // Multiplier Pipeline Control & Datapath Registers
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_valid_q <= 1'b0;
        end
        else if (i_flush) begin
            m1_valid_q <= 1'b0;
        end
        else if (mul_pipe_en) begin
            m1_valid_q <= issue_mul_fire;
        end
    end

    always_ff @(posedge clk) begin
        if (mul_pipe_en) begin
            m1_tag_q     <= i_tag;
            m1_rd_q      <= i_rd;
            m1_rd_we_q   <= i_rd_we;
            m1_is_high_q <= mul_is_high;
            m1_is_word_q <= mul_is_word;
            m1_prod_q    <= mul_prod_full[p_prod_w-1:0];
        end
    end

    // ------------------------------------------------------------------------
    // Divider State Register (reset)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            div_state_q <= DIV_IDLE;
        end
        else if (i_flush) begin
            div_state_q <= DIV_IDLE;
        end
        else begin
            div_state_q <= div_state_nxt;
        end
    end

    // ------------------------------------------------------------------------
    // Divider Datapath Registers (no reset required)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        case (div_state_q)
            DIV_IDLE: begin
                if (issue_div_fire) begin
                    div_tag_q        <= i_tag;
                    div_rd_q         <= i_rd;
                    div_rd_we_q      <= i_rd_we;
                    div_is_signed_q  <= issue_div_signed;
                    div_is_rem_q     <= (i_funct3 == p_f3_rem) || (i_funct3 == p_f3_remu);
                    div_is_word_q    <= (P_XLEN == 64) ? i_is_word_op : 1'b0;
                    div_force_all1_q <= 1'b0;
                    div_res_neg_q    <= 1'b0;
                    div_quot_q       <= issue_div_op1;
                    div_dvsr_q       <= issue_div_op2;
                    div_rem_q        <= {P_XLEN{1'b0}};
                    div_cnt_q        <= p_cnt_full;
                end
            end

            DIV_PREP_A: begin
                div_op2_sign_q <= div_op2_sign;
                if (div_is_special) begin
                    div_res_neg_q    <= 1'b0;
                    div_force_all1_q <= div_by_zero && (!div_is_rem_q);
                    // For div-by-zero REM/REMU/REMW/REMUW, return dividend held in div_quot_q
                    if (div_by_zero && div_is_rem_q) begin
                        div_is_rem_q <= 1'b0;
                    end
                end
                else begin
                    div_res_neg_q <= div_is_rem_q ? div_op1_sign : (div_op1_sign ^ div_op2_sign);
                    if (div_op1_sign) begin
                        div_quot_q <= div_sub_res[P_XLEN-1:0];
                    end
                end
            end

            DIV_PREP_B: begin
                if (div_op2_sign_q) begin
                    div_dvsr_q <= div_sub_res[P_XLEN-1:0];
                end
            end

            DIV_RUN: begin
                div_rem_q  <= div_sub_ge ? div_sub_res[P_XLEN-1:0] : {div_rem_q[P_XLEN-2:0], div_quot_q[P_XLEN-1]};
                div_quot_q <= {div_quot_q[P_XLEN-2:0], div_sub_ge};
                div_cnt_q  <= div_cnt_dec;
            end

            default: begin
                // Hold state in DIV_FIN until WB completes
            end
        endcase
    end

    // ------------------------------------------------------------------------
    // Writeback & Direct Wakeup Output Registers (MUL Stage 2 or DIV Completion)
    // ------------------------------------------------------------------------
    logic div_complete_any;
    logic mul_wk_fire;
    logic clmul_wk_fire;
    logic div_wk_fire;

    assign div_complete_any = (div_state_q == DIV_FIN) && div_wb_can_complete;
    assign mul_wk_fire      = m1_valid_q && m1_rd_we_q && (m1_rd_q != 5'd0);
    assign clmul_wk_fire    = clmul_o_valid && clmul_o_rd_we && (clmul_o_rd != 5'd0);
    assign div_wk_fire      = div_complete_any && div_rd_we_q && (div_rd_q != 5'd0);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_valid_q      <= 1'b0;
            wb_skid_valid_q <= 1'b0;
            wk_valid_q      <= 1'b0;
        end
        else if (i_flush) begin
            wb_valid_q      <= 1'b0;
            wb_skid_valid_q <= 1'b0;
            wk_valid_q      <= 1'b0;
        end
        else begin
            wb_skid_valid_q <= wb_skid_valid_nxt;
            if (mul_pipe_en) begin
                wb_valid_q <= m1_valid_q || clmul_o_valid || div_complete_any;
                wk_valid_q <= mul_wk_fire || clmul_wk_fire || div_wk_fire;
            end
            else begin
                wk_valid_q <= 1'b0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (wb_skid_capture) begin
            wb_skid_tag_q   <= wb_tag_q;
            wb_skid_rd_q    <= wb_rd_q;
            wb_skid_rd_we_q <= wb_rd_we_q;
            wb_skid_data_q  <= wb_data_q;
        end
    end

    logic [P_XLEN-1:0] wb_data_nxt;
    assign wb_data_nxt = m1_valid_q    ? m2_result :
                         clmul_o_valid ? clmul_o_result :
                                         div_fin_res;

    always_ff @(posedge clk) begin
        if (mul_pipe_en) begin
            if (m1_valid_q) begin
                wb_tag_q   <= m1_tag_q;
                wb_rd_q    <= m1_rd_q;
                wb_rd_we_q <= m1_rd_we_q;
                wb_data_q  <= wb_data_nxt;
            end
            else if (clmul_o_valid) begin
                wb_tag_q   <= clmul_o_tag;
                wb_rd_q    <= clmul_o_rd;
                wb_rd_we_q <= clmul_o_rd_we;
                wb_data_q  <= wb_data_nxt;
            end
            else if (div_complete_any) begin
                wb_tag_q   <= div_tag_q;
                wb_rd_q    <= div_rd_q;
                wb_rd_we_q <= div_rd_we_q;
                wb_data_q  <= wb_data_nxt;
            end
        end
    end

    // ========================================================================
    // OUTPUT PACKET ASSIGNMENT (matches p8_pkg::wb_pkt_t)
    // ========================================================================
    logic [P_XLEN-1:0] wb_out_data;

    assign o_wb_pkt.valid     = wb_skid_valid_q || wb_valid_q;
    assign o_wb_pkt.tag       = wb_skid_valid_q ? wb_skid_tag_q   : wb_tag_q;
    assign o_wb_pkt.rd        = wb_skid_valid_q ? wb_skid_rd_q    : wb_rd_q;
    assign o_wb_pkt.rd_we     = wb_skid_valid_q ? wb_skid_rd_we_q : wb_rd_we_q;
    assign o_wb_pkt.exc_valid = 1'b0;
    assign o_wb_pkt.exc_cause = 4'd0;
    assign o_wb_pkt.tval      = {p8_pkg::p_xlen{1'b0}};
    assign wb_out_data        = wb_skid_valid_q ? wb_skid_data_q  : wb_data_q;

    generate
        if (P_XLEN == p8_pkg::p_xlen) begin : g_wb_data_64
            assign o_wb_pkt.data = wb_out_data;
        end
        else begin : g_wb_data_ext
            assign o_wb_pkt.data = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, wb_out_data};
        end
    endgenerate

    // Direct registered wakeup / bypass outputs (0-bubble ICQ wakeup)
    assign o_wk_valid = wk_valid_q;
    assign o_wk_tag   = wb_tag_q;
    assign o_wk_data  = wb_data_q;

endmodule

// ============================================================================
// ASIC-Oriented 3-Cycle Radix-4 Booth Implementation (P_USE_BOOTH_MUL = 1'b1)
// ============================================================================
// ============================================================================
// Module: p8_mul_div_unit
// Description: RV64M (and RV32M when P_XLEN=32) Multiply/Divide execution unit
//              for the 8-stage, 3-wide superscalar Alkaid P8 core.
//
//              Multiplier (3-cycle fully pipelined):
//                - M1: Radix-4 Booth partial product generation + 4-quarter
//                      3:2 CSA Wallace tree reduction (p_n_pp -> 8 rows).
//                - M2: 8-to-2 3:2 CSA Wallace tree reduction (8 -> 2 rows).
//                - M3: Parallel 16-bit chunk partial sums + block G/P +
//                      8-block carry resolve + 16-bit chunk incrementers +
//                      result selection (MUL/MULW/MULH*) -> WB/WK registers.
//                - Throughput: 1 op/cycle when divider is idle.
//                - Direct registered wakeup output (o_wk_valid/tag/data) fires
//                  when the MUL/DIV result enters the completion register.
//
//              Divider (iterative 2-phase 16-bit-chunk restoring):
//                - DIV_PREP_A/B: 16-bit chunked operand abs + div-by-zero /
//                                INT_MIN/-1 overflow detection.
//                - DIV_RUN_A/B:  parallel 16-bit chunk trial subtraction +
//                                4-block carry resolve + restoring mux.
//                - DIV_FIN_A/B:  16-bit chunked sign restoration + *W sext.
//                - Supports DIV, DIVU, REM, REMU, DIVW, DIVUW, REMW, REMUW.
//                - 32-bit *W operations iterate 32 bits and sign-extend to 64b.
//
//              Timing / Synthesis:
//                - Structurally bounded to 16-bit carry chains -> Yosys
//                  6-LUT LTP <= 12 and SCC = 0.
// ============================================================================
module p8_mul_div_unit_booth #(
    parameter int P_XLEN       = p8_pkg::p_xlen,
    parameter int P_TAG_W      = p8_pkg::p_tag_w,
    parameter int P_ENABLE_ZBC = p8_pkg::p_enable_zbc
) (
    input  wire logic                 clk,
    input  wire logic                 rst_n,

    // Pipeline flush (synchronously cancels all in-flight MUL/DIV operations)
    input  wire logic                 i_flush,

    // Issue interface (matches p8_icq_issue muldiv port)
    input  wire logic                 i_valid,
    input  wire logic [2:0]           i_funct3,      // RV64M/RV32M funct3 (inst[14:12])
    input  wire logic                 i_is_clmul,
    input  wire logic [1:0]           i_clmul_op,
    input  wire logic                 i_is_word_op,  // 1 for MULW/DIVW/DIVUW/REMW/REMUW
    input  wire logic [P_TAG_W-1:0]   i_tag,
    input  wire logic [4:0]           i_rd,
    input  wire logic                 i_rd_we,
    input  wire logic [P_XLEN-1:0]    i_rs1_data,
    input  wire logic [P_XLEN-1:0]    i_rs2_data,
    output logic                 o_ready,
    output logic                 o_busy,

    // Completion interface (matches p8_commit_wb slow WB port / p8_pkg::wb_pkt_t)
    input  wire logic                 i_wb_ready,
    output p8_pkg::wb_pkt_t      o_wb_pkt,

    // Direct registered wakeup / bypass interface (0-bubble ICQ wakeup)
    output logic                 o_wk_valid,
    output logic [P_TAG_W-1:0]   o_wk_tag,
    output logic [P_XLEN-1:0]    o_wk_data
);

    // ------------------------------------------------------------------------
    // Local parameters
    // ------------------------------------------------------------------------
    localparam int p_prod_w   = 2 * P_XLEN;
    localparam int p_n_pp     = (P_XLEN / 2) + 1; // 33 for RV64, 17 for RV32
    localparam int p_cnt_w    = $clog2(P_XLEN);   // 6 for RV64, 5 for RV32
    localparam int p_x_blks   = P_XLEN / 16;      // 4 for RV64, 2 for RV32
    localparam int p_p_blks   = p_prod_w / 16;    // 8 for RV64, 4 for RV32

    localparam logic [2:0] p_f3_mul    = 3'b000;
    localparam logic [2:0] p_f3_mulh   = 3'b001;
    localparam logic [2:0] p_f3_mulhsu = 3'b010;
    localparam logic [2:0] p_f3_div    = 3'b100;
    localparam logic [2:0] p_f3_rem    = 3'b110;
    localparam logic [2:0] p_f3_remu   = 3'b111;

    localparam logic [p_cnt_w-1:0] p_cnt_zero = '0;
    localparam logic [p_cnt_w-1:0] p_cnt_one  = p_cnt_w'(1);

    // ------------------------------------------------------------------------
    // Divider FSM state encoding
    // ------------------------------------------------------------------------
    typedef enum logic [3:0] {
        DIV_IDLE    = 4'd0,
        DIV_PREP_A  = 4'd1,
        DIV_PREP_B  = 4'd2,
        DIV_PREP_C  = 4'd3,
        DIV_RUN_A   = 4'd4,
        DIV_RUN_B   = 4'd5,
        DIV_FIN_A   = 4'd6,
        DIV_FIN_B   = 4'd7,
        DIV_SPECIAL = 4'd8
    } div_state_t;

    // ------------------------------------------------------------------------
    // Arithmetic helper functions (low LUT6 depth)
    // ------------------------------------------------------------------------

    // 3:2 Carry-Save Addition (sum)
    function automatic logic [p_prod_w-1:0] csa_sum(
        input logic [p_prod_w-1:0] a,
        input logic [p_prod_w-1:0] b,
        input logic [p_prod_w-1:0] c
    );
        begin
            csa_sum = a ^ b ^ c;
        end
    endfunction

    // 3:2 Carry-Save Addition (shifted carry, width p_prod_w-1 inputs)
    function automatic logic [p_prod_w-1:0] csa_cry(
        input logic [p_prod_w-2:0] a,
        input logic [p_prod_w-2:0] b,
        input logic [p_prod_w-2:0] c
    );
        logic [p_prod_w-2:0] maj;
        begin
            maj     = (a & b) | (b & c) | (a & c);
            csa_cry = {maj, 1'b0};
        end
    endfunction

    // 16-bit fast incrementer (x + cin) using 4-bit block prefix AND (<= 3 LUT6)
    function automatic logic [15:0] inc16_fast(
        input logic [15:0] x,
        input logic        cin
    );
        logic [2:0]  nib_all1;
        logic [3:0]  nib_cin;
        logic [15:0] res;
        begin
            nib_all1[0] = &x[3:0];
            nib_all1[1] = &x[7:4];
            nib_all1[2] = &x[11:8];

            nib_cin[0] = cin;
            nib_cin[1] = cin & nib_all1[0];
            nib_cin[2] = cin & nib_all1[0] & nib_all1[1];
            nib_cin[3] = cin & nib_all1[0] & nib_all1[1] & nib_all1[2];

            for (int n = 0; n < 4; n = n + 1) begin
                res[n * 4 + 0] = x[n * 4 + 0] ^ nib_cin[n];
                res[n * 4 + 1] = x[n * 4 + 1] ^ (nib_cin[n] & x[n * 4 + 0]);
                res[n * 4 + 2] = x[n * 4 + 2] ^ (nib_cin[n] & x[n * 4 + 0] & x[n * 4 + 1]);
                res[n * 4 + 3] = x[n * 4 + 3] ^ (nib_cin[n] & x[n * 4 + 0] & x[n * 4 + 1] & x[n * 4 + 2]);
            end
            inc16_fast = res;
        end
    endfunction

    // Balanced binary-tree CLZ (returns {is_nonzero, clz})
    function automatic logic [6:0] clz64_tree(
        input logic [63:0] x
    );
        logic [15:0] v4;
        logic [1:0]  c4 [0:15];
        logic [7:0]  v8;
        logic [2:0]  c8 [0:7];
        logic [3:0]  v16;
        logic [3:0]  c16 [0:3];
        logic [1:0]  v32;
        logic [4:0]  c32 [0:1];
        logic        v64;
        logic [5:0]  c64;
        begin
            for (int i = 0; i < 16; i = i + 1) begin
                logic [3:0] nib;
                nib   = x[i * 4 +: 4];
                v4[i] = |nib;
                c4[i] = nib[3] ? 2'd0 :
                        nib[2] ? 2'd1 :
                        nib[1] ? 2'd2 : 2'd3;
            end
            for (int i = 0; i < 8; i = i + 1) begin
                v8[i] = v4[2 * i + 1] | v4[2 * i];
                c8[i] = v4[2 * i + 1] ? {1'b0, c4[2 * i + 1]} : {1'b1, c4[2 * i]};
            end
            for (int i = 0; i < 4; i = i + 1) begin
                v16[i] = v8[2 * i + 1] | v8[2 * i];
                c16[i] = v8[2 * i + 1] ? {1'b0, c8[2 * i + 1]} : {1'b1, c8[2 * i]};
            end
            for (int i = 0; i < 2; i = i + 1) begin
                v32[i] = v16[2 * i + 1] | v16[2 * i];
                c32[i] = v16[2 * i + 1] ? {1'b0, c16[2 * i + 1]} : {1'b1, c16[2 * i]};
            end
            v64        = v32[1] | v32[0];
            c64        = v32[1] ? {1'b0, c32[1]} : {1'b1, c32[0]};
            clz64_tree = {v64, c64};
        end
    endfunction

    function automatic logic [5:0] clz32_tree(
        input logic [31:0] x
    );
        logic [7:0]  v4;
        logic [1:0]  c4 [0:7];
        logic [3:0]  v8;
        logic [2:0]  c8 [0:3];
        logic [1:0]  v16;
        logic [3:0]  c16 [0:1];
        logic        v32;
        logic [4:0]  c32;
        begin
            for (int i = 0; i < 8; i = i + 1) begin
                logic [3:0] nib;
                nib   = x[i * 4 +: 4];
                v4[i] = |nib;
                c4[i] = nib[3] ? 2'd0 :
                        nib[2] ? 2'd1 :
                        nib[1] ? 2'd2 : 2'd3;
            end
            for (int i = 0; i < 4; i = i + 1) begin
                v8[i] = v4[2 * i + 1] | v4[2 * i];
                c8[i] = v4[2 * i + 1] ? {1'b0, c4[2 * i + 1]} : {1'b1, c4[2 * i]};
            end
            for (int i = 0; i < 2; i = i + 1) begin
                v16[i] = v8[2 * i + 1] | v8[2 * i];
                c16[i] = v8[2 * i + 1] ? {1'b0, c8[2 * i + 1]} : {1'b1, c8[2 * i]};
            end
            v32        = v16[1] | v16[0];
            c32        = v16[1] ? {1'b0, c16[1]} : {1'b1, c16[0]};
            clz32_tree = {v32, c32};
        end
    endfunction

    // ------------------------------------------------------------------------
    // Registers / State (*_q)
    // ------------------------------------------------------------------------
    // Multiplier Pipeline Stage 1 (M1)
    logic                m1_valid_q;
    logic [P_TAG_W-1:0]  m1_tag_q;
    logic [4:0]          m1_rd_q;
    logic                m1_rd_we_q;
    logic                m1_is_high_q;
    logic                m1_is_word_q;
    logic [p_prod_w-1:0] m1_g0_s_q;
    logic [p_prod_w-1:0] m1_g0_c_q;
    logic [p_prod_w-1:0] m1_g1_s_q;
    logic [p_prod_w-1:0] m1_g1_c_q;
    logic [p_prod_w-1:0] m1_g2_s_q;
    logic [p_prod_w-1:0] m1_g2_c_q;
    logic [p_prod_w-1:0] m1_g3_s_q;
    logic [p_prod_w-1:0] m1_g3_c_q;

    // Multiplier Pipeline Stage 2 (M2)
    logic                m2_valid_q;
    logic [P_TAG_W-1:0]  m2_tag_q;
    logic [4:0]          m2_rd_q;
    logic                m2_rd_we_q;
    logic                m2_is_high_q;
    logic                m2_is_word_q;
    logic [p_prod_w-1:0] m2_s_q;
    logic [p_prod_w-1:0] m2_c_q;

    // Divider FSM & Datapath
    div_state_t          div_state_q;
    div_state_t          div_state_nxt;
    logic [P_TAG_W-1:0]  div_tag_q;
    logic [4:0]          div_rd_q;
    logic                div_rd_we_q;
    logic                div_is_signed_q;
    logic                div_is_rem_q;
    logic                div_is_word_q;
    logic                div_op1_sign_q;
    logic                div_op2_sign_q;
    logic                div_res_neg_q;
    logic [p_cnt_w-1:0]  div_cnt_q;
    logic [P_XLEN-1:0]   div_rem_q;
    logic [P_XLEN-1:0]   div_quot_q;
    logic [P_XLEN-1:0]   div_dvsr_q;
    logic [P_XLEN-1:0]   div_special_res_q;

    // Divider Phase-A -> Phase-B 16-bit chunk pipeline registers
    // (Shared across DIV_PREP_A->B, DIV_RUN_A->B, and DIV_FIN_A->B)
    logic [P_XLEN-1:0]   div_s0_q;
    logic [p_x_blks-1:0] div_g_q;
    logic [p_x_blks-1:0] div_p_q;

    // Registered Writeback & Direct Wakeup Outputs (o_wb_pkt, o_wk_*)
    localparam int p_prod_slices     = p_prod_w / 32; // 4 for RV64, 2 for RV32
    localparam int p_xlen_slices     = P_XLEN / 32;   // 2 for RV64, 1 for RV32
    localparam int p_clmul_pp_w      = P_XLEN + (P_XLEN / 2) - 1;
    localparam int p_clmul_pp_slices = (p_clmul_pp_w + 31) / 32;
    localparam int p_clmul_en_w      = (2 * p_clmul_pp_slices) + p_xlen_slices + 1;
    localparam int p_mul_en_base     = (10 * p_prod_slices) + 2 + p_xlen_slices;
    localparam int p_clmul_en_fans   = (P_ENABLE_ZBC != 0) ? (p_clmul_en_w + 1) : 0;
    localparam int p_mul_en_fans     = p_mul_en_base + p_clmul_en_fans;
    localparam int p_div_idle_fans = 1 + (2 * p_xlen_slices);

    logic                wb_valid_q;
    logic                wb_skid_valid_q;
    logic [p_mul_en_fans-1:0]   mul_pipe_en_q;
    logic [p_mul_en_fans-1:0]   mul_pipe_en_v;
    logic [p_div_idle_fans-1:0] div_idle_grp_q;
    localparam int p_div_st_fans = 3 * p_xlen_slices;
    logic [p_div_st_fans-1:0]   div_prepa_rep_q;
    logic [p_div_st_fans-1:0]   div_prepb_rep_q;
    logic [p_div_st_fans-1:0]   div_prepc_rep_q;
    logic [p_div_st_fans-1:0]   div_runb_rep_q;
    logic [p_cnt_w-1:0]         div_cnt_rem_q  [0:p_x_blks-1];
    logic [p_cnt_w-1:0]         div_cnt_quot_q [0:p_x_blks-1];
    logic                wk_valid_q;
    logic [P_TAG_W-1:0]  wb_tag_q;
    logic [4:0]          wb_rd_q;
    logic                wb_rd_we_q;
    logic [P_XLEN-1:0]   wb_data_q;
    logic [P_TAG_W-1:0]  wb_skid_tag_q;
    logic [4:0]          wb_skid_rd_q;
    logic                wb_skid_rd_we_q;
    logic [P_XLEN-1:0]   wb_skid_data_q;

    // ------------------------------------------------------------------------
    // Issue & Backpressure Control
    // ------------------------------------------------------------------------
    logic wb_skid_capture;
    logic wb_skid_valid_nxt;
    logic mul_pipe_en;
    logic issue_fire;
    logic issue_is_div;
    logic issue_mul_fire;
    logic issue_div_fire;
    logic mul_inflight;

    assign wb_skid_capture   = (!wb_skid_valid_q) && wb_valid_q && (!i_wb_ready);
    assign wb_skid_valid_nxt = (wb_skid_valid_q || wb_valid_q) && (!i_wb_ready);
    assign mul_pipe_en       = !wb_skid_valid_q;
    assign mul_pipe_en_v     = mul_pipe_en_q;
    logic               clmul_busy;
    logic               clmul_o_valid;
    logic [P_TAG_W-1:0] clmul_o_tag;
    logic [P_XLEN-1:0]  clmul_o_result;
    logic [4:0]         clmul_o_rd;
    logic               clmul_o_rd_we;
    logic               issue_clmul_fire;

    assign o_ready          = (div_state_q == DIV_IDLE) && (!wb_skid_valid_q);
    assign o_busy           = m1_valid_q || m2_valid_q || clmul_busy
                           || (div_state_q != DIV_IDLE) || wb_valid_q || wb_skid_valid_q;
    assign mul_inflight     = m1_valid_q || m2_valid_q || clmul_busy;

    assign issue_fire       = i_valid && o_ready && (!i_flush);
    assign issue_is_div     = i_funct3[2];
    assign issue_clmul_fire = (P_ENABLE_ZBC != 0) && issue_fire && i_is_clmul;
    assign issue_mul_fire   = issue_fire && (!issue_is_div) && (!issue_clmul_fire);
    assign issue_div_fire   = issue_fire && issue_is_div && (!issue_clmul_fire);

    generate
        if (P_ENABLE_ZBC != 0) begin : g_zbc_unit
            logic [4:0] c1_rd_q;
            logic       c1_rd_we_q;
            logic [4:0] c2_rd_q;
            logic       c2_rd_we_q;

            p8_clmul_unit #(
                .P_XLEN       (P_XLEN),
                .P_ENABLE_ZBC (P_ENABLE_ZBC),
                .P_TAG_W      (P_TAG_W)
            ) u_clmul (
                .clk        (clk),
                .rst_n      (rst_n),
                .i_flush    (i_flush),
                .i_en_v     (mul_pipe_en_v[p_mul_en_base +: p_clmul_en_w]),
                .i_valid    (issue_clmul_fire),
                .i_tag      (i_tag),
                .i_clmul_op (i_clmul_op),
                .i_op1      (i_rs1_data),
                .i_op2      (i_rs2_data),
                .o_busy     (clmul_busy),
                .o_valid    (clmul_o_valid),
                .o_tag      (clmul_o_tag),
                .o_result   (clmul_o_result)
            );

            always_ff @(posedge clk) begin
                if (mul_pipe_en_v[p_mul_en_base + p_clmul_en_w]) begin
                    c1_rd_q    <= i_rd;
                    c1_rd_we_q <= i_rd_we;
                    c2_rd_q    <= c1_rd_q;
                    c2_rd_we_q <= c1_rd_we_q;
                end
            end

            assign clmul_o_rd    = c2_rd_q;
            assign clmul_o_rd_we = c2_rd_we_q;
        end
        else begin : g_no_zbc_unit
            logic unused_zbc_ctrl;
            assign unused_zbc_ctrl = i_is_clmul ^ (^i_clmul_op);
            assign clmul_busy      = 1'b0;
            assign clmul_o_valid   = 1'b0;
            assign clmul_o_tag     = '0;
            assign clmul_o_result  = '0;
            assign clmul_o_rd      = 5'd0;
            assign clmul_o_rd_we   = 1'b0;
        end
    endgenerate

    // ========================================================================
    // MULTIPLIER STAGE 1: Radix-4 Booth Generation + 4-Quarter CSA Reduction
    // ========================================================================
    logic                mul_a_signed;
    logic                mul_b_signed;
    logic                mul_a_sign;
    logic                mul_b_sign;
    logic                mul_is_high;
    logic                mul_is_word;
    logic [P_XLEN:0]     mul_a_ext;
    logic [P_XLEN+1:0]   mul_b_ext;

    logic [p_n_pp-1:0]   booth_neg;
    logic [p_prod_w-1:0] pp_row [0:p_n_pp-1];

    logic [p_prod_w-1:0] m1_g0_s_nxt;
    logic [p_prod_w-1:0] m1_g0_c_nxt;
    logic [p_prod_w-1:0] m1_g1_s_nxt;
    logic [p_prod_w-1:0] m1_g1_c_nxt;
    logic [p_prod_w-1:0] m1_g2_s_nxt;
    logic [p_prod_w-1:0] m1_g2_c_nxt;
    logic [p_prod_w-1:0] m1_g3_s_nxt;
    logic [p_prod_w-1:0] m1_g3_c_nxt;

    assign mul_a_signed = (i_funct3 == p_f3_mulh) || (i_funct3 == p_f3_mulhsu);
    assign mul_b_signed = (i_funct3 == p_f3_mulh);
    assign mul_a_sign   = mul_a_signed && i_rs1_data[P_XLEN-1];
    assign mul_b_sign   = mul_b_signed && i_rs2_data[P_XLEN-1];
    assign mul_is_high  = (i_funct3 != p_f3_mul);
    assign mul_is_word  = (P_XLEN == 64) ? i_is_word_op : 1'b0;

    assign mul_a_ext    = {mul_a_sign, i_rs1_data};
    assign mul_b_ext    = {mul_b_sign, mul_b_sign, i_rs2_data};

    // Radix-4 Booth partial products with Bewick sign-extension elimination
    genvar g_k;
    generate
        for (g_k = 0; g_k < p_n_pp; g_k = g_k + 1) begin : g_booth_pp
            logic [2:0]        b_grp;
            logic              use_1x;
            logic              use_2x;
            logic [P_XLEN+1:0] mag;
            logic [P_XLEN+1:0] pp_raw;
            logic              pp_sign;

            if (g_k == 0) begin : g_bgrp0
                assign b_grp = {mul_b_ext[1:0], 1'b0};
            end
            else begin : g_bgrpn
                assign b_grp = mul_b_ext[2 * g_k + 1 : 2 * g_k - 1];
            end

            assign use_1x = (b_grp == 3'b001) || (b_grp == 3'b010)
                         || (b_grp == 3'b101) || (b_grp == 3'b110);
            assign use_2x = (b_grp == 3'b011) || (b_grp == 3'b100);
            assign booth_neg[g_k] = (b_grp == 3'b100) || (b_grp == 3'b101) || (b_grp == 3'b110);

            assign mag = use_2x ? {mul_a_ext, 1'b0} :
                         use_1x ? {mul_a_ext[P_XLEN], mul_a_ext} :
                                  {(P_XLEN + 2){1'b0}};

            assign pp_raw  = booth_neg[g_k] ? (~mag) : mag;
            assign pp_sign = pp_raw[P_XLEN + 1];

            if (g_k == 0) begin : g_row0
                assign pp_row[0] = {
                    {(P_XLEN - 4){1'b0}},
                    ~pp_sign,
                    pp_sign,
                    pp_sign,
                    pp_raw[P_XLEN:0]
                };
            end
            else if (g_k < (p_n_pp - 2)) begin : g_row_mid
                localparam int p_hi_z = p_prod_w - (2 * g_k + P_XLEN + 3);
                localparam int p_lo_z = 2 * g_k - 2;
                if (p_lo_z == 0) begin : g_row_k1
                    assign pp_row[g_k] = {
                        {p_hi_z{1'b0}},
                        1'b1,
                        ~pp_sign,
                        pp_raw[P_XLEN:0],
                        1'b0,
                        booth_neg[g_k - 1]
                    };
                end
                else begin : g_row_kn
                    assign pp_row[g_k] = {
                        {p_hi_z{1'b0}},
                        1'b1,
                        ~pp_sign,
                        pp_raw[P_XLEN:0],
                        1'b0,
                        booth_neg[g_k - 1],
                        {p_lo_z{1'b0}}
                    };
                end
            end
            else if (g_k == (p_n_pp - 2)) begin : g_row_penult
                // Bit (2*g_k + P_XLEN + 2) == p_prod_w wraps out mod 2^p_prod_w
                localparam int p_lo_z = 2 * g_k - 2;
                assign pp_row[g_k] = {
                    ~pp_sign,
                    pp_raw[P_XLEN:0],
                    1'b0,
                    booth_neg[g_k - 1],
                    {p_lo_z{1'b0}}
                };
            end
            else begin : g_row_last
                // g_k == P_XLEN/2: shifted left by P_XLEN bits; booth_neg[last] is always 0
                localparam int p_lo_z = P_XLEN - 2;
                logic [1:0] unused_pp_last_hi;
                assign unused_pp_last_hi = {pp_sign, pp_raw[P_XLEN]};
                assign pp_row[g_k] = {
                    pp_raw[P_XLEN-1:0],
                    1'b0,
                    booth_neg[g_k - 1],
                    {p_lo_z{1'b0}}
                };
            end
        end
    endgenerate

    logic unused_booth_neg_last;
    assign unused_booth_neg_last = booth_neg[p_n_pp - 1];

    // Stage 1 Quarter CSA Trees (reduce p_n_pp rows -> 8 rows in <= 4 CSA layers)
    generate
        if (P_XLEN == 64) begin : g_m1_csa_64
            // Quarter 0: 9 rows (0..8) -> 6 -> 4 -> 3 -> 2
            logic [p_prod_w-1:0] q0_l1_s0, q0_l1_c0, q0_l1_s1, q0_l1_c1, q0_l1_s2, q0_l1_c2;
            logic [p_prod_w-1:0] q0_l2_s0, q0_l2_c0, q0_l2_s1, q0_l2_c1;
            logic [p_prod_w-1:0] q0_l3_s0, q0_l3_c0;

            assign q0_l1_s0 = csa_sum(pp_row[0], pp_row[1], pp_row[2]);
            assign q0_l1_c0 = csa_cry(pp_row[0][p_prod_w-2:0], pp_row[1][p_prod_w-2:0], pp_row[2][p_prod_w-2:0]);
            assign q0_l1_s1 = csa_sum(pp_row[3], pp_row[4], pp_row[5]);
            assign q0_l1_c1 = csa_cry(pp_row[3][p_prod_w-2:0], pp_row[4][p_prod_w-2:0], pp_row[5][p_prod_w-2:0]);
            assign q0_l1_s2 = csa_sum(pp_row[6], pp_row[7], pp_row[8]);
            assign q0_l1_c2 = csa_cry(pp_row[6][p_prod_w-2:0], pp_row[7][p_prod_w-2:0], pp_row[8][p_prod_w-2:0]);

            assign q0_l2_s0 = csa_sum(q0_l1_s0, q0_l1_c0, q0_l1_s1);
            assign q0_l2_c0 = csa_cry(q0_l1_s0[p_prod_w-2:0], q0_l1_c0[p_prod_w-2:0], q0_l1_s1[p_prod_w-2:0]);
            assign q0_l2_s1 = csa_sum(q0_l1_c1, q0_l1_s2, q0_l1_c2);
            assign q0_l2_c1 = csa_cry(q0_l1_c1[p_prod_w-2:0], q0_l1_s2[p_prod_w-2:0], q0_l1_c2[p_prod_w-2:0]);

            assign q0_l3_s0 = csa_sum(q0_l2_s0, q0_l2_c0, q0_l2_s1);
            assign q0_l3_c0 = csa_cry(q0_l2_s0[p_prod_w-2:0], q0_l2_c0[p_prod_w-2:0], q0_l2_s1[p_prod_w-2:0]);

            assign m1_g0_s_nxt = csa_sum(q0_l3_s0, q0_l3_c0, q0_l2_c1);
            assign m1_g0_c_nxt = csa_cry(q0_l3_s0[p_prod_w-2:0], q0_l3_c0[p_prod_w-2:0], q0_l2_c1[p_prod_w-2:0]);

            // Quarter 1: 8 rows (9..16) -> 6 -> 4 -> 3 -> 2
            logic [p_prod_w-1:0] q1_l1_s0, q1_l1_c0, q1_l1_s1, q1_l1_c1;
            logic [p_prod_w-1:0] q1_l2_s0, q1_l2_c0, q1_l2_s1, q1_l2_c1;
            logic [p_prod_w-1:0] q1_l3_s0, q1_l3_c0;

            assign q1_l1_s0 = csa_sum(pp_row[9],  pp_row[10], pp_row[11]);
            assign q1_l1_c0 = csa_cry(pp_row[9][p_prod_w-2:0],  pp_row[10][p_prod_w-2:0], pp_row[11][p_prod_w-2:0]);
            assign q1_l1_s1 = csa_sum(pp_row[12], pp_row[13], pp_row[14]);
            assign q1_l1_c1 = csa_cry(pp_row[12][p_prod_w-2:0], pp_row[13][p_prod_w-2:0], pp_row[14][p_prod_w-2:0]);

            assign q1_l2_s0 = csa_sum(q1_l1_s0, q1_l1_c0, q1_l1_s1);
            assign q1_l2_c0 = csa_cry(q1_l1_s0[p_prod_w-2:0], q1_l1_c0[p_prod_w-2:0], q1_l1_s1[p_prod_w-2:0]);
            assign q1_l2_s1 = csa_sum(q1_l1_c1, pp_row[15], pp_row[16]);
            assign q1_l2_c1 = csa_cry(q1_l1_c1[p_prod_w-2:0], pp_row[15][p_prod_w-2:0], pp_row[16][p_prod_w-2:0]);

            assign q1_l3_s0 = csa_sum(q1_l2_s0, q1_l2_c0, q1_l2_s1);
            assign q1_l3_c0 = csa_cry(q1_l2_s0[p_prod_w-2:0], q1_l2_c0[p_prod_w-2:0], q1_l2_s1[p_prod_w-2:0]);

            assign m1_g1_s_nxt = csa_sum(q1_l3_s0, q1_l3_c0, q1_l2_c1);
            assign m1_g1_c_nxt = csa_cry(q1_l3_s0[p_prod_w-2:0], q1_l3_c0[p_prod_w-2:0], q1_l2_c1[p_prod_w-2:0]);

            // Quarter 2: 8 rows (17..24) -> 6 -> 4 -> 3 -> 2
            logic [p_prod_w-1:0] q2_l1_s0, q2_l1_c0, q2_l1_s1, q2_l1_c1;
            logic [p_prod_w-1:0] q2_l2_s0, q2_l2_c0, q2_l2_s1, q2_l2_c1;
            logic [p_prod_w-1:0] q2_l3_s0, q2_l3_c0;

            assign q2_l1_s0 = csa_sum(pp_row[17], pp_row[18], pp_row[19]);
            assign q2_l1_c0 = csa_cry(pp_row[17][p_prod_w-2:0], pp_row[18][p_prod_w-2:0], pp_row[19][p_prod_w-2:0]);
            assign q2_l1_s1 = csa_sum(pp_row[20], pp_row[21], pp_row[22]);
            assign q2_l1_c1 = csa_cry(pp_row[20][p_prod_w-2:0], pp_row[21][p_prod_w-2:0], pp_row[22][p_prod_w-2:0]);

            assign q2_l2_s0 = csa_sum(q2_l1_s0, q2_l1_c0, q2_l1_s1);
            assign q2_l2_c0 = csa_cry(q2_l1_s0[p_prod_w-2:0], q2_l1_c0[p_prod_w-2:0], q2_l1_s1[p_prod_w-2:0]);
            assign q2_l2_s1 = csa_sum(q2_l1_c1, pp_row[23], pp_row[24]);
            assign q2_l2_c1 = csa_cry(q2_l1_c1[p_prod_w-2:0], pp_row[23][p_prod_w-2:0], pp_row[24][p_prod_w-2:0]);

            assign q2_l3_s0 = csa_sum(q2_l2_s0, q2_l2_c0, q2_l2_s1);
            assign q2_l3_c0 = csa_cry(q2_l2_s0[p_prod_w-2:0], q2_l2_c0[p_prod_w-2:0], q2_l2_s1[p_prod_w-2:0]);

            assign m1_g2_s_nxt = csa_sum(q2_l3_s0, q2_l3_c0, q2_l2_c1);
            assign m1_g2_c_nxt = csa_cry(q2_l3_s0[p_prod_w-2:0], q2_l3_c0[p_prod_w-2:0], q2_l2_c1[p_prod_w-2:0]);

            // Quarter 3: 8 rows (25..32) -> 6 -> 4 -> 3 -> 2
            logic [p_prod_w-1:0] q3_l1_s0, q3_l1_c0, q3_l1_s1, q3_l1_c1;
            logic [p_prod_w-1:0] q3_l2_s0, q3_l2_c0, q3_l2_s1, q3_l2_c1;
            logic [p_prod_w-1:0] q3_l3_s0, q3_l3_c0;

            assign q3_l1_s0 = csa_sum(pp_row[25], pp_row[26], pp_row[27]);
            assign q3_l1_c0 = csa_cry(pp_row[25][p_prod_w-2:0], pp_row[26][p_prod_w-2:0], pp_row[27][p_prod_w-2:0]);
            assign q3_l1_s1 = csa_sum(pp_row[28], pp_row[29], pp_row[30]);
            assign q3_l1_c1 = csa_cry(pp_row[28][p_prod_w-2:0], pp_row[29][p_prod_w-2:0], pp_row[30][p_prod_w-2:0]);

            assign q3_l2_s0 = csa_sum(q3_l1_s0, q3_l1_c0, q3_l1_s1);
            assign q3_l2_c0 = csa_cry(q3_l1_s0[p_prod_w-2:0], q3_l1_c0[p_prod_w-2:0], q3_l1_s1[p_prod_w-2:0]);
            assign q3_l2_s1 = csa_sum(q3_l1_c1, pp_row[31], pp_row[32]);
            assign q3_l2_c1 = csa_cry(q3_l1_c1[p_prod_w-2:0], pp_row[31][p_prod_w-2:0], pp_row[32][p_prod_w-2:0]);

            assign q3_l3_s0 = csa_sum(q3_l2_s0, q3_l2_c0, q3_l2_s1);
            assign q3_l3_c0 = csa_cry(q3_l2_s0[p_prod_w-2:0], q3_l2_c0[p_prod_w-2:0], q3_l2_s1[p_prod_w-2:0]);

            assign m1_g3_s_nxt = csa_sum(q3_l3_s0, q3_l3_c0, q3_l2_c1);
            assign m1_g3_c_nxt = csa_cry(q3_l3_s0[p_prod_w-2:0], q3_l3_c0[p_prod_w-2:0], q3_l2_c1[p_prod_w-2:0]);
        end
        else begin : g_m1_csa_32
            // P_XLEN == 32: 17 rows split into 5, 4, 4, 4 -> 8 rows
            logic [p_prod_w-1:0] q0_l1_s0, q0_l1_c0, q0_l2_s0, q0_l2_c0;
            logic [p_prod_w-1:0] q1_l1_s0, q1_l1_c0;
            logic [p_prod_w-1:0] q2_l1_s0, q2_l1_c0;
            logic [p_prod_w-1:0] q3_l1_s0, q3_l1_c0;

            assign q0_l1_s0    = csa_sum(pp_row[0], pp_row[1], pp_row[2]);
            assign q0_l1_c0    = csa_cry(pp_row[0][p_prod_w-2:0], pp_row[1][p_prod_w-2:0], pp_row[2][p_prod_w-2:0]);
            assign q0_l2_s0    = csa_sum(q0_l1_s0, q0_l1_c0, pp_row[3]);
            assign q0_l2_c0    = csa_cry(q0_l1_s0[p_prod_w-2:0], q0_l1_c0[p_prod_w-2:0], pp_row[3][p_prod_w-2:0]);
            assign m1_g0_s_nxt = csa_sum(q0_l2_s0, q0_l2_c0, pp_row[4]);
            assign m1_g0_c_nxt = csa_cry(q0_l2_s0[p_prod_w-2:0], q0_l2_c0[p_prod_w-2:0], pp_row[4][p_prod_w-2:0]);

            assign q1_l1_s0    = csa_sum(pp_row[5], pp_row[6], pp_row[7]);
            assign q1_l1_c0    = csa_cry(pp_row[5][p_prod_w-2:0], pp_row[6][p_prod_w-2:0], pp_row[7][p_prod_w-2:0]);
            assign m1_g1_s_nxt = csa_sum(q1_l1_s0, q1_l1_c0, pp_row[8]);
            assign m1_g1_c_nxt = csa_cry(q1_l1_s0[p_prod_w-2:0], q1_l1_c0[p_prod_w-2:0], pp_row[8][p_prod_w-2:0]);

            assign q2_l1_s0    = csa_sum(pp_row[9], pp_row[10], pp_row[11]);
            assign q2_l1_c0    = csa_cry(pp_row[9][p_prod_w-2:0], pp_row[10][p_prod_w-2:0], pp_row[11][p_prod_w-2:0]);
            assign m1_g2_s_nxt = csa_sum(q2_l1_s0, q2_l1_c0, pp_row[12]);
            assign m1_g2_c_nxt = csa_cry(q2_l1_s0[p_prod_w-2:0], q2_l1_c0[p_prod_w-2:0], pp_row[12][p_prod_w-2:0]);

            assign q3_l1_s0    = csa_sum(pp_row[13], pp_row[14], pp_row[15]);
            assign q3_l1_c0    = csa_cry(pp_row[13][p_prod_w-2:0], pp_row[14][p_prod_w-2:0], pp_row[15][p_prod_w-2:0]);
            assign m1_g3_s_nxt = csa_sum(q3_l1_s0, q3_l1_c0, pp_row[16]);
            assign m1_g3_c_nxt = csa_cry(q3_l1_s0[p_prod_w-2:0], q3_l1_c0[p_prod_w-2:0], pp_row[16][p_prod_w-2:0]);
        end
    endgenerate

    // ========================================================================
    // MULTIPLIER STAGE 2: 8-to-2 CSA Reduction (4 CSA layers = 4 LUT6s)
    // ========================================================================
    logic [p_prod_w-1:0] m2_l1_s0, m2_l1_c0, m2_l1_s1, m2_l1_c1;
    logic [p_prod_w-1:0] m2_l2_s0, m2_l2_c0, m2_l2_s1, m2_l2_c1;
    logic [p_prod_w-1:0] m2_l3_s0, m2_l3_c0;
    logic [p_prod_w-1:0] m2_s_nxt;
    logic [p_prod_w-1:0] m2_c_nxt;

    assign m2_l1_s0 = csa_sum(m1_g0_s_q, m1_g0_c_q, m1_g1_s_q);
    assign m2_l1_c0 = csa_cry(m1_g0_s_q[p_prod_w-2:0], m1_g0_c_q[p_prod_w-2:0], m1_g1_s_q[p_prod_w-2:0]);
    assign m2_l1_s1 = csa_sum(m1_g1_c_q, m1_g2_s_q, m1_g2_c_q);
    assign m2_l1_c1 = csa_cry(m1_g1_c_q[p_prod_w-2:0], m1_g2_s_q[p_prod_w-2:0], m1_g2_c_q[p_prod_w-2:0]);

    assign m2_l2_s0 = csa_sum(m2_l1_s0, m2_l1_c0, m2_l1_s1);
    assign m2_l2_c0 = csa_cry(m2_l1_s0[p_prod_w-2:0], m2_l1_c0[p_prod_w-2:0], m2_l1_s1[p_prod_w-2:0]);
    assign m2_l2_s1 = csa_sum(m2_l1_c1, m1_g3_s_q, m1_g3_c_q);
    assign m2_l2_c1 = csa_cry(m2_l1_c1[p_prod_w-2:0], m1_g3_s_q[p_prod_w-2:0], m1_g3_c_q[p_prod_w-2:0]);

    assign m2_l3_s0 = csa_sum(m2_l2_s0, m2_l2_c0, m2_l2_s1);
    assign m2_l3_c0 = csa_cry(m2_l2_s0[p_prod_w-2:0], m2_l2_c0[p_prod_w-2:0], m2_l2_s1[p_prod_w-2:0]);

    assign m2_s_nxt = csa_sum(m2_l3_s0, m2_l3_c0, m2_l2_c1);
    assign m2_c_nxt = csa_cry(m2_l3_s0[p_prod_w-2:0], m2_l3_c0[p_prod_w-2:0], m2_l2_c1[p_prod_w-2:0]);

    // ========================================================================
    // MULTIPLIER STAGE 3 (Merged M3+M4): Parallel 16-bit Chunk Partial Sums +
    // Block Carry Resolve + 16-bit Fast Incrementers + Result Select -> WB
    // ========================================================================
    logic [p_prod_w-1:0] m3_s0;
    logic [p_p_blks-1:0] m3_g;
    logic [p_p_blks-1:0] m3_p;
    /* verilator lint_off UNOPTFLAT */
    logic [p_p_blks-1:0] m3_blk_cin;
    /* verilator lint_on UNOPTFLAT */
    logic [P_XLEN-1:0]   m3_sel_s0;
    logic [p_x_blks-1:0] m3_sel_cin;
    logic [P_XLEN-1:0]   m3_sum_sel;
    logic [P_XLEN-1:0]   m3_result;
    logic                unused_m3_g_top;
    logic                unused_m3_p_top;
    logic                unused_m3_p_bot;

    genvar g_b;
    generate
        for (g_b = 0; g_b < p_p_blks; g_b = g_b + 1) begin : g_mul_blk
            logic [16:0] blk_sum;
            assign blk_sum                = {1'b0, m2_s_q[g_b * 16 +: 16]} + {1'b0, m2_c_q[g_b * 16 +: 16]};
            assign m3_s0[g_b * 16 +: 16]  = blk_sum[15:0];
            assign m3_g[g_b]              = blk_sum[16];
            assign m3_p[g_b]              = &blk_sum[15:0];
        end
    endgenerate

    assign unused_m3_g_top = m3_g[p_p_blks - 1];
    assign unused_m3_p_top = m3_p[p_p_blks - 1];
    assign unused_m3_p_bot = m3_p[0];

    generate
        if (P_XLEN == 64) begin : g_m3_carry_64
            /* verilator lint_off UNOPTFLAT */
            logic c_lo_out;
            /* verilator lint_on UNOPTFLAT */
            assign m3_blk_cin[0] = 1'b0;
            assign m3_blk_cin[1] = m3_g[0];
            assign m3_blk_cin[2] = m3_g[1] | (m3_p[1] & m3_g[0]);
            assign m3_blk_cin[3] = m3_g[2]
                                 | (m3_p[2] & m3_g[1])
                                 | (m3_p[2] & m3_p[1] & m3_g[0]);
            assign c_lo_out      = m3_g[3] | (m3_p[3] & m3_blk_cin[3]);
            assign m3_blk_cin[4] = c_lo_out;
            assign m3_blk_cin[5] = m3_g[4] | (m3_p[4] & c_lo_out);
            assign m3_blk_cin[6] = m3_g[5]
                                 | (m3_p[5] & m3_g[4])
                                 | (m3_p[5] & m3_p[4] & c_lo_out);
            assign m3_blk_cin[7] = m3_g[6]
                                 | (m3_p[6] & m3_g[5])
                                 | (m3_p[6] & m3_p[5] & m3_g[4])
                                 | (m3_p[6] & m3_p[5] & m3_p[4] & c_lo_out);
        end
        else begin : g_m3_carry_32
            assign m3_blk_cin[0] = 1'b0;
            assign m3_blk_cin[1] = m3_g[0];
            assign m3_blk_cin[2] = m3_g[1] | (m3_p[1] & m3_g[0]);
            assign m3_blk_cin[3] = m3_g[2]
                                 | (m3_p[2] & m3_g[1])
                                 | (m3_p[2] & m3_p[1] & m3_g[0]);
        end
    endgenerate

    assign m3_sel_s0  = m2_is_high_q ? m3_s0[p_prod_w-1:P_XLEN]       : m3_s0[P_XLEN-1:0];
    assign m3_sel_cin = m2_is_high_q ? m3_blk_cin[p_p_blks-1:p_x_blks] : m3_blk_cin[p_x_blks-1:0];

    generate
        for (g_b = 0; g_b < p_x_blks; g_b = g_b + 1) begin : g_m3_inc
            assign m3_sum_sel[g_b * 16 +: 16] = inc16_fast(m3_sel_s0[g_b * 16 +: 16], m3_sel_cin[g_b]);
        end

        if (P_XLEN == 64) begin : g_m3_res_64
            assign m3_result = m2_is_word_q ? {{32{m3_sum_sel[31]}}, m3_sum_sel[31:0]} : m3_sum_sel;
        end
        else begin : g_m3_res_32
            logic unused_m2_is_word;
            assign unused_m2_is_word = m2_is_word_q;
            assign m3_result = m3_sum_sel;
        end
    endgenerate

    // ========================================================================
    // DIVIDER: 2-Phase 16-bit-Chunk Restoring Divider (All Paths LTP <= 10)
    // ========================================================================
    logic [P_XLEN-1:0]   div_op1_eff;
    logic [P_XLEN-1:0]   div_op2_eff;
    logic                div_op1_sign;
    logic                div_op2_sign;
    logic                div_by_zero;
    logic                div_signed_ovf;
    logic                div_is_special;
    logic [P_XLEN-1:0]   div_special_val;

    // DIV_PREP_A -> DIV_PREP_B chunked negation signals
    logic [P_XLEN-1:0]   div_op1_inv;
    logic [P_XLEN-1:0]   div_op2_inv;
    logic [p_x_blks-1:0] div_op1_all1;
    logic [p_x_blks-1:0] div_op2_all1;
    logic [p_x_blks-1:0] div_neg1_cin;
    logic [p_x_blks-1:0] div_neg2_cin;
    logic [P_XLEN-1:0]   div_abs1_val;
    logic [P_XLEN-1:0]   div_abs2_val;
    logic [p_cnt_w:0]    div_clz_num_pack;
    logic [p_cnt_w:0]    div_clz_den_pack;
    logic                div_num_nonzero;
    logic                unused_den_nonzero;
    logic [p_cnt_w-1:0]  div_clz_num;
    logic [p_cnt_w-1:0]  div_clz_den;
    logic [p_cnt_w:0]    div_clz_sub;
    logic [p_cnt_w-1:0]  div_clz_diff;
    logic                div_early_out;
    logic [P_XLEN-1:0]   div_rem_init;
    logic [P_XLEN-1:0]   div_quot_shl;
    logic [P_XLEN-1:0]   div_quot_init;
    logic [P_XLEN-1:0]   div_dvsr_init;

    // DIV_RUN_A -> DIV_RUN_B chunked trial subtraction signals
    logic [P_XLEN:0]     div_rem_trial;
    logic [P_XLEN-1:0]   div_dvsr_inv;
    logic [P_XLEN-1:0]   div_s0_nxt;
    logic [p_x_blks-1:0] div_g_nxt;
    logic [p_x_blks-1:0] div_p_nxt;

    logic [p_x_blks-1:0] div_blk_cin;
    logic                div_sub_cout;
    logic                div_sub_ge;
    logic [P_XLEN-1:0]   div_diff_val;

    // DIV_FIN_A -> DIV_FIN_B chunked sign restoration signals
    logic [P_XLEN-1:0]   div_raw_mag;
    logic [P_XLEN-1:0]   div_raw_inv;
    logic [p_x_blks-1:0] div_raw_all1;
    logic [p_x_blks-1:0] div_fin_cin;
    logic [P_XLEN-1:0]   div_fin_neg;
    logic [P_XLEN-1:0]   div_fin_raw;
    logic [P_XLEN-1:0]   div_fin_res;

    logic [p_cnt_w-1:0]  div_cnt_dec;
    logic                unused_cnt_bo;

    // Effective operands in DIV_PREP_A (handles RV64 *W 32-bit sign/zero extend)
    generate
        if (P_XLEN == 64) begin : g_div_op_64
            logic [31:0] op1_lo32;
            logic [31:0] op2_lo32;
            logic        op1_w_is_min;
            logic        op2_w_is_m1;
            logic        op1_d_is_min;
            logic        op2_d_is_m1;

            assign op1_lo32     = div_quot_q[31:0];
            assign op2_lo32     = div_dvsr_q[31:0];

            assign div_op1_eff  = div_is_word_q ? {{32{div_is_signed_q && op1_lo32[31]}}, op1_lo32} : div_quot_q;
            assign div_op2_eff  = div_is_word_q ? {{32{div_is_signed_q && op2_lo32[31]}}, op2_lo32} : div_dvsr_q;

            assign div_op1_sign = div_is_signed_q && (div_is_word_q ? op1_lo32[31] : div_quot_q[63]);
            assign div_op2_sign = div_is_signed_q && (div_is_word_q ? op2_lo32[31] : div_dvsr_q[63]);

            assign div_by_zero  = div_is_word_q ? (op2_lo32 == 32'd0) : (div_dvsr_q == 64'd0);

            assign op1_w_is_min = (op1_lo32 == 32'h8000_0000);
            assign op2_w_is_m1  = (op2_lo32 == 32'hFFFF_FFFF);
            assign op1_d_is_min = (div_quot_q == 64'h8000_0000_0000_0000);
            assign op2_d_is_m1  = (div_dvsr_q == 64'hFFFF_FFFF_FFFF_FFFF);

            assign div_signed_ovf = div_is_signed_q
                                 && (div_is_word_q ? (op1_w_is_min && op2_w_is_m1)
                                                   : (op1_d_is_min && op2_d_is_m1));

            // Special-case result per RISC-V M-extension specification
            assign div_special_val =
                div_by_zero ? (div_is_rem_q ? (div_is_word_q ? {{32{op1_lo32[31]}}, op1_lo32} : div_quot_q)
                                            : {P_XLEN{1'b1}}) :
                              (div_is_rem_q ? {P_XLEN{1'b0}}
                                            : (div_is_word_q ? 64'hFFFF_FFFF_8000_0000 : 64'h8000_0000_0000_0000));
        end
        else begin : g_div_op_32
            assign div_op1_eff    = div_quot_q;
            assign div_op2_eff    = div_dvsr_q;
            assign div_op1_sign   = div_is_signed_q && div_quot_q[P_XLEN-1];
            assign div_op2_sign   = div_is_signed_q && div_dvsr_q[P_XLEN-1];
            assign div_by_zero    = (div_dvsr_q == {P_XLEN{1'b0}});
            assign div_signed_ovf = div_is_signed_q
                                 && (div_quot_q == {1'b1, {(P_XLEN - 1){1'b0}}})
                                 && (div_dvsr_q == {P_XLEN{1'b1}});
            assign div_special_val =
                div_by_zero ? (div_is_rem_q ? div_quot_q : {P_XLEN{1'b1}}) :
                              (div_is_rem_q ? {P_XLEN{1'b0}} : {1'b1, {(P_XLEN - 1){1'b0}}});
        end
    endgenerate

    assign div_is_special = div_by_zero || div_signed_ovf;

    // DIV_PREP_A: precompute 16-bit chunk all-ones on ~op1_eff and ~op2_eff
    assign div_op1_inv = ~div_op1_eff;
    assign div_op2_inv = ~div_op2_eff;

    generate
        for (g_b = 0; g_b < p_x_blks; g_b = g_b + 1) begin : g_prep_all1
            assign div_op1_all1[g_b] = &div_op1_inv[g_b * 16 +: 16];
            assign div_op2_all1[g_b] = &div_op2_inv[g_b * 16 +: 16];
        end
    endgenerate

    // DIV_PREP_B: 4-block carry resolve + 16-bit fast incrementers for |op1|, |op2|
    // Note: div_g_q holds op1_all1, div_p_q holds op2_all1,
    //       div_quot_q holds op1_eff (or ~op1_eff if negative),
    //       div_dvsr_q holds op2_eff (or ~op2_eff if negative).
    generate
        if (P_XLEN == 64) begin : g_prep_cin_64
            assign div_neg1_cin[0] = div_op1_sign_q;
            assign div_neg1_cin[1] = div_op1_sign_q & div_g_q[0];
            assign div_neg1_cin[2] = div_op1_sign_q & div_g_q[0] & div_g_q[1];
            assign div_neg1_cin[3] = div_op1_sign_q & div_g_q[0] & div_g_q[1] & div_g_q[2];

            assign div_neg2_cin[0] = div_op2_sign_q;
            assign div_neg2_cin[1] = div_op2_sign_q & div_p_q[0];
            assign div_neg2_cin[2] = div_op2_sign_q & div_p_q[0] & div_p_q[1];
            assign div_neg2_cin[3] = div_op2_sign_q & div_p_q[0] & div_p_q[1] & div_p_q[2];
        end
        else begin : g_prep_cin_32
            assign div_neg1_cin[0] = div_op1_sign_q;
            assign div_neg1_cin[1] = div_op1_sign_q & div_g_q[0];

            assign div_neg2_cin[0] = div_op2_sign_q;
            assign div_neg2_cin[1] = div_op2_sign_q & div_p_q[0];
        end

        for (g_b = 0; g_b < p_x_blks; g_b = g_b + 1) begin : g_prep_inc
            assign div_abs1_val[g_b * 16 +: 16] = inc16_fast(div_quot_q[g_b * 16 +: 16], div_neg1_cin[g_b]);
            assign div_abs2_val[g_b * 16 +: 16] = inc16_fast(div_dvsr_q[g_b * 16 +: 16], div_neg2_cin[g_b]);
        end

    endgenerate

    // A520 CLZ Early-Out in DIV_PREP_B:
    //   - div_abs1_val and div_abs2_val are already zero-extended to P_XLEN for *W ops.
    //   - If dividend == 0 or clz(dividend) > clz(divisor): dividend < divisor ->
    //     skip DIV_RUN completely (quot = 0, rem = abs_dividend) and jump to DIV_FIN_A.
    //   - Otherwise, run only (clz_den - clz_num + 1) restoring iterations by pre-shifting
    //     the top (P_XLEN - 1 - diff) bits of abs_dividend into div_rem_q and left-aligning
    //     the remaining (diff + 1) bits in div_quot_q.
    generate
        if (P_XLEN == 64) begin : g_div_clz_64
            assign div_clz_num_pack = clz64_tree(div_abs1_val);
            assign div_clz_den_pack = clz64_tree(div_abs2_val);
        end
        else begin : g_div_clz_32
            assign div_clz_num_pack = clz32_tree(div_abs1_val);
            assign div_clz_den_pack = clz32_tree(div_abs2_val);
        end
    endgenerate
    assign div_num_nonzero    = div_clz_num_pack[p_cnt_w];
    assign div_clz_num        = div_clz_num_pack[p_cnt_w-1:0];
    assign unused_den_nonzero = div_clz_den_pack[p_cnt_w];
    assign div_clz_den        = div_clz_den_pack[p_cnt_w-1:0];

    assign div_clz_sub        = {1'b0, div_clz_den} - {1'b0, div_clz_num};
    assign div_early_out      = (!div_num_nonzero) || div_clz_sub[p_cnt_w];
    assign div_clz_diff       = div_clz_sub[p_cnt_w-1:0];

    // DIV_PREP_B registers abs operands & clz_diff (or early-outs straight to DIV_FIN_A).
    // DIV_PREP_C performs fanout-balanced per-16b-slice barrel shifts to pre-align rem/quot.
    logic [P_XLEN-1:0] div_rem_shr_in;
    assign div_rem_shr_in     = {1'b0, div_quot_q[P_XLEN-1:1]};

    generate
        for (g_b = 0; g_b < p_x_blks; g_b = g_b + 1) begin : g_div_align_blk
            /* verilator lint_off UNUSEDSIGNAL */
            logic [P_XLEN-1:0] rem_shifted;
            logic [P_XLEN-1:0] quot_shifted;
            /* verilator lint_on UNUSEDSIGNAL */
            assign rem_shifted  = div_rem_shr_in >> div_cnt_rem_q[g_b];
            assign quot_shifted = div_quot_q     << (~div_cnt_quot_q[g_b]);
            assign div_rem_init[g_b * 16 +: 16] = rem_shifted[g_b * 16 +: 16];
            assign div_quot_shl[g_b * 16 +: 16] = quot_shifted[g_b * 16 +: 16];
        end
    endgenerate

    assign div_quot_init      = div_early_out ? {P_XLEN{1'b0}} : div_abs1_val;
    assign div_dvsr_init      = div_abs2_val;

    // DIV_RUN_A: Parallel 16-bit chunk trial subtraction (rem_trial + ~dvsr + 1)
    assign div_rem_trial = {div_rem_q, div_quot_q[P_XLEN-1]};
    assign div_dvsr_inv  = ~div_dvsr_q;

    generate
        for (g_b = 0; g_b < p_x_blks; g_b = g_b + 1) begin : g_div_sub_blk
            logic [16:0] blk_diff;
            if (g_b == 0) begin : g_div_b0
                assign blk_diff = {1'b0, div_rem_trial[15:0]} + {1'b0, div_dvsr_inv[15:0]} + 17'd1;
            end
            else begin : g_div_bn
                assign blk_diff = {1'b0, div_rem_trial[g_b * 16 +: 16]} + {1'b0, div_dvsr_inv[g_b * 16 +: 16]};
            end
            assign div_s0_nxt[g_b * 16 +: 16] = blk_diff[15:0];
            assign div_g_nxt[g_b]             = blk_diff[16];
            assign div_p_nxt[g_b]             = &blk_diff[15:0];
        end
    endgenerate

    // DIV_RUN_B: 4-block carry resolve + 16-bit fast incrementers + restoring mux
    generate
        if (P_XLEN == 64) begin : g_div_carry_64
            assign div_blk_cin[0] = 1'b0;
            assign div_blk_cin[1] = div_g_q[0];
            assign div_blk_cin[2] = div_g_q[1] | (div_p_q[1] & div_g_q[0]);
            assign div_blk_cin[3] = div_g_q[2]
                                  | (div_p_q[2] & div_g_q[1])
                                  | (div_p_q[2] & div_p_q[1] & div_g_q[0]);
            assign div_sub_cout   = div_g_q[3] | (div_p_q[3] & div_blk_cin[3]);
        end
        else begin : g_div_carry_32
            assign div_blk_cin[0] = 1'b0;
            assign div_blk_cin[1] = div_g_q[0];
            assign div_sub_cout   = div_g_q[1] | (div_p_q[1] & div_g_q[0]);
        end

        for (g_b = 0; g_b < p_x_blks; g_b = g_b + 1) begin : g_div_inc
            assign div_diff_val[g_b * 16 +: 16] = inc16_fast(div_s0_q[g_b * 16 +: 16], div_blk_cin[g_b]);
        end
    endgenerate

    assign div_sub_ge = div_rem_trial[P_XLEN] | div_sub_cout;

    // DIV_FIN_A: select raw magnitude and precompute 16-bit all-ones on ~raw_mag
    assign div_raw_mag = div_is_rem_q ? div_rem_q : div_quot_q;
    assign div_raw_inv = ~div_raw_mag;

    generate
        for (g_b = 0; g_b < p_x_blks; g_b = g_b + 1) begin : g_fin_all1
            assign div_raw_all1[g_b] = &div_raw_inv[g_b * 16 +: 16];
        end
    endgenerate

    // DIV_FIN_B: 4-block carry resolve + 16-bit fast incrementers + *W sign-extend
    // Note: div_s0_q holds (div_res_neg_q ? ~raw_mag : raw_mag), div_p_q holds raw_all1.
    generate
        if (P_XLEN == 64) begin : g_fin_cin_64
            assign div_fin_cin[0] = div_res_neg_q;
            assign div_fin_cin[1] = div_res_neg_q & div_p_q[0];
            assign div_fin_cin[2] = div_res_neg_q & div_p_q[0] & div_p_q[1];
            assign div_fin_cin[3] = div_res_neg_q & div_p_q[0] & div_p_q[1] & div_p_q[2];
        end
        else begin : g_fin_cin_32
            assign div_fin_cin[0] = div_res_neg_q;
            assign div_fin_cin[1] = div_res_neg_q & div_p_q[0];
        end

        for (g_b = 0; g_b < p_x_blks; g_b = g_b + 1) begin : g_fin_inc
            assign div_fin_neg[g_b * 16 +: 16] = inc16_fast(div_s0_q[g_b * 16 +: 16], div_fin_cin[g_b]);
        end
    endgenerate

    assign div_fin_raw = div_fin_neg;

    generate
        if (P_XLEN == 64) begin : g_div_fin_64
            assign div_fin_res = div_is_word_q ? {{32{div_fin_raw[31]}}, div_fin_raw[31:0]} : div_fin_raw;
        end
        else begin : g_div_fin_32
            logic unused_div_is_word;
            assign unused_div_is_word = div_is_word_q;
            assign div_fin_res        = div_fin_raw;
        end
    endgenerate

    // Iteration counter decrement
    assign {unused_cnt_bo, div_cnt_dec} = {1'b0, div_cnt_q} - {1'b0, p_cnt_one};

    // ------------------------------------------------------------------------
    // Divider Next-State Logic (3-part FSM)
    // ------------------------------------------------------------------------
    logic div_wb_can_complete;
    assign div_wb_can_complete = mul_pipe_en && (!mul_inflight);

    always_comb begin
        div_state_nxt = div_state_q;

        case (div_state_q)
            DIV_IDLE: begin
                if (issue_div_fire) begin
                    div_state_nxt = DIV_PREP_A;
                end
            end

            DIV_PREP_A: begin
                if (div_is_special) begin
                    div_state_nxt = DIV_SPECIAL;
                end
                else begin
                    div_state_nxt = DIV_PREP_B;
                end
            end

            DIV_PREP_B: begin
                if (div_early_out) begin
                    div_state_nxt = DIV_FIN_A;
                end
                else begin
                    div_state_nxt = DIV_PREP_C;
                end
            end

            DIV_PREP_C: begin
                div_state_nxt = DIV_RUN_A;
            end

            DIV_RUN_A: begin
                div_state_nxt = DIV_RUN_B;
            end

            DIV_RUN_B: begin
                if (div_cnt_q == p_cnt_zero) begin
                    div_state_nxt = DIV_FIN_A;
                end
                else begin
                    div_state_nxt = DIV_RUN_A;
                end
            end

            DIV_FIN_A: begin
                div_state_nxt = DIV_FIN_B;
            end

            DIV_FIN_B: begin
                if (div_wb_can_complete) begin
                    div_state_nxt = DIV_IDLE;
                end
            end

            DIV_SPECIAL: begin
                if (div_wb_can_complete) begin
                    div_state_nxt = DIV_IDLE;
                end
            end

            default: begin
                div_state_nxt = DIV_IDLE;
            end
        endcase
    end

    // ========================================================================
    // SEQUENTIAL LOGIC
    // ========================================================================

    // ------------------------------------------------------------------------
    // Multiplier Pipeline Control Registers (reset)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_valid_q <= 1'b0;
            m2_valid_q <= 1'b0;
        end
        else if (i_flush) begin
            m1_valid_q <= 1'b0;
            m2_valid_q <= 1'b0;
        end
        else if (mul_pipe_en) begin
            m1_valid_q <= issue_mul_fire;
            m2_valid_q <= m1_valid_q;
        end
    end

    // Multiplier Pipeline Datapath Registers (no reset required, fanout-balanced)
    // valid_q already qualifies each stage, so datapath FFs only gate on local mul_pipe_en_v.
    always_ff @(posedge clk) begin
        if (mul_pipe_en_v[10 * p_prod_slices]) begin
            m1_tag_q     <= i_tag;
            m1_rd_q      <= i_rd;
            m1_rd_we_q   <= i_rd_we;
            m1_is_high_q <= mul_is_high;
            m1_is_word_q <= mul_is_word;
            m2_tag_q     <= m1_tag_q;
            m2_rd_q      <= m1_rd_q;
            m2_rd_we_q   <= m1_rd_we_q;
            m2_is_high_q <= m1_is_high_q;
            m2_is_word_q <= m1_is_word_q;
        end
    end

    generate
        for (g_b = 0; g_b < p_prod_slices; g_b = g_b + 1) begin : g_mul_dp_slice
            always_ff @(posedge clk) begin
                if (mul_pipe_en_v[(0 * p_prod_slices) + g_b])  m1_g0_s_q[g_b * 32 +: 32] <= m1_g0_s_nxt[g_b * 32 +: 32];
                if (mul_pipe_en_v[(1 * p_prod_slices) + g_b])  m1_g0_c_q[g_b * 32 +: 32] <= m1_g0_c_nxt[g_b * 32 +: 32];
                if (mul_pipe_en_v[(2 * p_prod_slices) + g_b])  m1_g1_s_q[g_b * 32 +: 32] <= m1_g1_s_nxt[g_b * 32 +: 32];
                if (mul_pipe_en_v[(3 * p_prod_slices) + g_b])  m1_g1_c_q[g_b * 32 +: 32] <= m1_g1_c_nxt[g_b * 32 +: 32];
                if (mul_pipe_en_v[(4 * p_prod_slices) + g_b])  m1_g2_s_q[g_b * 32 +: 32] <= m1_g2_s_nxt[g_b * 32 +: 32];
                if (mul_pipe_en_v[(5 * p_prod_slices) + g_b])  m1_g2_c_q[g_b * 32 +: 32] <= m1_g2_c_nxt[g_b * 32 +: 32];
                if (mul_pipe_en_v[(6 * p_prod_slices) + g_b])  m1_g3_s_q[g_b * 32 +: 32] <= m1_g3_s_nxt[g_b * 32 +: 32];
                if (mul_pipe_en_v[(7 * p_prod_slices) + g_b])  m1_g3_c_q[g_b * 32 +: 32] <= m1_g3_c_nxt[g_b * 32 +: 32];
                if (mul_pipe_en_v[(8 * p_prod_slices) + g_b])  m2_s_q[g_b * 32 +: 32]    <= m2_s_nxt[g_b * 32 +: 32];
                if (mul_pipe_en_v[(9 * p_prod_slices) + g_b])  m2_c_q[g_b * 32 +: 32]    <= m2_c_nxt[g_b * 32 +: 32];
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Divider State Register (reset)
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            div_state_q     <= DIV_IDLE;
            div_idle_grp_q  <= {p_div_idle_fans{1'b1}};
            div_prepa_rep_q <= {p_div_st_fans{1'b0}};
            div_prepb_rep_q <= {p_div_st_fans{1'b0}};
            div_prepc_rep_q <= {p_div_st_fans{1'b0}};
            div_runb_rep_q  <= {p_div_st_fans{1'b0}};
        end
        else if (i_flush) begin
            div_state_q     <= DIV_IDLE;
            div_idle_grp_q  <= {p_div_idle_fans{1'b1}};
            div_prepa_rep_q <= {p_div_st_fans{1'b0}};
            div_prepb_rep_q <= {p_div_st_fans{1'b0}};
            div_prepc_rep_q <= {p_div_st_fans{1'b0}};
            div_runb_rep_q  <= {p_div_st_fans{1'b0}};
        end
        else begin
            div_state_q     <= div_state_nxt;
            div_idle_grp_q  <= {p_div_idle_fans{div_state_nxt == DIV_IDLE}};
            div_prepa_rep_q <= {p_div_st_fans{div_state_nxt == DIV_PREP_A}};
            div_prepb_rep_q <= {p_div_st_fans{div_state_nxt == DIV_PREP_B}};
            div_prepc_rep_q <= {p_div_st_fans{div_state_nxt == DIV_PREP_C}};
            div_runb_rep_q  <= {p_div_st_fans{div_state_nxt == DIV_RUN_B}};
        end
    end

    // Divider Datapath Registers (no reset required)
    always_ff @(posedge clk) begin
        if (div_idle_grp_q[0]) begin
            div_tag_q       <= i_tag;
            div_rd_q        <= i_rd;
            div_rd_we_q     <= i_rd_we;
            div_is_signed_q <= (i_funct3 == p_f3_div) || (i_funct3 == p_f3_rem);
            div_is_rem_q    <= (i_funct3 == p_f3_rem) || (i_funct3 == p_f3_remu);
            div_is_word_q   <= (P_XLEN == 64) ? i_is_word_op : 1'b0;
        end
        else if (div_state_q == DIV_PREP_A) begin
            div_op1_sign_q    <= div_op1_sign;
            div_op2_sign_q    <= div_op2_sign;
            div_g_q           <= div_op1_all1;
            div_p_q           <= div_op2_all1;
            div_res_neg_q     <= div_is_rem_q ? div_op1_sign : (div_op1_sign ^ div_op2_sign);
            div_special_res_q <= div_special_val;
        end
        else if (div_state_q == DIV_PREP_B) begin
            div_cnt_q  <= div_clz_diff;
            for (int k = 0; k < p_x_blks; k = k + 1) begin
                div_cnt_rem_q[k]  <= div_clz_diff;
                div_cnt_quot_q[k] <= div_clz_diff;
            end
        end
        else if (div_state_q == DIV_RUN_A) begin
            div_s0_q <= div_s0_nxt;
            div_g_q  <= div_g_nxt;
            div_p_q  <= div_p_nxt;
        end
        else if (div_state_q == DIV_RUN_B) begin
            div_cnt_q <= div_cnt_dec;
        end
        else if (div_state_q == DIV_FIN_A) begin
            div_s0_q <= div_res_neg_q ? div_raw_inv : div_raw_mag;
            div_p_q  <= div_raw_all1;
        end
    end

    // Fanout-balanced div_quot_q / div_dvsr_q updates
    logic [P_XLEN-1:0] div_quot_prep_a;
    logic [P_XLEN-1:0] div_dvsr_prep_a;
    logic [P_XLEN-1:0] div_quot_run_b;

    assign div_quot_prep_a = div_op1_sign ? div_op1_inv : div_op1_eff;
    assign div_dvsr_prep_a = div_op2_sign ? div_op2_inv : div_op2_eff;
    assign div_quot_run_b  = {div_quot_q[P_XLEN-2:0], div_sub_ge};

    logic [P_XLEN-1:0] div_rem_run_b;
    assign div_rem_run_b = div_sub_ge ? div_diff_val : div_rem_trial[P_XLEN-1:0];

    generate
        for (g_b = 0; g_b < p_xlen_slices; g_b = g_b + 1) begin : g_div_qd_slice
            always_ff @(posedge clk) begin
                if (div_idle_grp_q[1 + g_b]) begin
                    div_quot_q[g_b * 32 +: 32] <= i_rs1_data[g_b * 32 +: 32];
                end
                else if (div_prepa_rep_q[g_b]) begin
                    div_quot_q[g_b * 32 +: 32] <= div_quot_prep_a[g_b * 32 +: 32];
                end
                else if (div_prepb_rep_q[g_b]) begin
                    div_quot_q[g_b * 32 +: 32] <= div_quot_init[g_b * 32 +: 32];
                end
                else if (div_prepc_rep_q[g_b]) begin
                    div_quot_q[g_b * 32 +: 32] <= div_quot_shl[g_b * 32 +: 32];
                end
                else if (div_runb_rep_q[g_b]) begin
                    div_quot_q[g_b * 32 +: 32] <= div_quot_run_b[g_b * 32 +: 32];
                end

                if (div_idle_grp_q[1 + p_xlen_slices + g_b]) begin
                    div_dvsr_q[g_b * 32 +: 32] <= i_rs2_data[g_b * 32 +: 32];
                end
                else if (div_prepa_rep_q[p_xlen_slices + g_b]) begin
                    div_dvsr_q[g_b * 32 +: 32] <= div_dvsr_prep_a[g_b * 32 +: 32];
                end
                else if (div_prepb_rep_q[p_xlen_slices + g_b]) begin
                    div_dvsr_q[g_b * 32 +: 32] <= div_dvsr_init[g_b * 32 +: 32];
                end

                if (div_prepb_rep_q[2 * p_xlen_slices + g_b]) begin
                    div_rem_q[g_b * 32 +: 32] <= div_abs1_val[g_b * 32 +: 32];
                end
                else if (div_prepc_rep_q[2 * p_xlen_slices + g_b]) begin
                    div_rem_q[g_b * 32 +: 32] <= div_rem_init[g_b * 32 +: 32];
                end
                else if (div_runb_rep_q[2 * p_xlen_slices + g_b]) begin
                    div_rem_q[g_b * 32 +: 32] <= div_rem_run_b[g_b * 32 +: 32];
                end
            end
        end
    endgenerate


    // ------------------------------------------------------------------------
    // Writeback & Direct Wakeup Output Registers (MUL Stage 3 or DIV Completion)
    // ------------------------------------------------------------------------
    logic div_complete_fin;
    logic div_complete_spec;
    logic div_complete_any;
    logic mul_wk_fire;
    logic clmul_wk_fire;
    logic div_wk_fire;

    assign div_complete_fin  = (div_state_q == DIV_FIN_B)   && div_wb_can_complete;
    assign div_complete_spec = (div_state_q == DIV_SPECIAL) && div_wb_can_complete;
    assign div_complete_any  = div_complete_fin || div_complete_spec;
    assign mul_wk_fire       = m2_valid_q && m2_rd_we_q && (m2_rd_q != 5'd0);
    assign clmul_wk_fire     = clmul_o_valid && clmul_o_rd_we && (clmul_o_rd != 5'd0);
    assign div_wk_fire       = div_complete_any && div_rd_we_q && (div_rd_q != 5'd0);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_valid_q      <= 1'b0;
            wb_skid_valid_q <= 1'b0;
            mul_pipe_en_q   <= {p_mul_en_fans{1'b1}};
            wk_valid_q      <= 1'b0;
        end
        else if (i_flush) begin
            wb_valid_q      <= 1'b0;
            wb_skid_valid_q <= 1'b0;
            mul_pipe_en_q   <= {p_mul_en_fans{1'b1}};
            wk_valid_q      <= 1'b0;
        end
        else begin
            wb_skid_valid_q <= wb_skid_valid_nxt;
            mul_pipe_en_q   <= {p_mul_en_fans{!wb_skid_valid_nxt}};
            if (mul_pipe_en) begin
                wb_valid_q <= m2_valid_q || clmul_o_valid || div_complete_any;
                wk_valid_q <= mul_wk_fire || clmul_wk_fire || div_wk_fire;
            end
            else begin
                wk_valid_q <= 1'b0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (wb_skid_capture) begin
            wb_skid_tag_q   <= wb_tag_q;
            wb_skid_rd_q    <= wb_rd_q;
            wb_skid_rd_we_q <= wb_rd_we_q;
            wb_skid_data_q  <= wb_data_q;
        end
    end

    logic [P_XLEN-1:0] wb_data_nxt;
    assign wb_data_nxt = m2_valid_q        ? m3_result :
                         clmul_o_valid     ? clmul_o_result :
                         div_complete_spec ? div_special_res_q :
                                             div_fin_res;

    always_ff @(posedge clk) begin
        if (mul_pipe_en_v[(10 * p_prod_slices) + 1]) begin
            if (m2_valid_q) begin
                wb_tag_q   <= m2_tag_q;
                wb_rd_q    <= m2_rd_q;
                wb_rd_we_q <= m2_rd_we_q;
            end
            else if (clmul_o_valid) begin
                wb_tag_q   <= clmul_o_tag;
                wb_rd_q    <= clmul_o_rd;
                wb_rd_we_q <= clmul_o_rd_we;
            end
            else if (div_complete_any) begin
                wb_tag_q   <= div_tag_q;
                wb_rd_q    <= div_rd_q;
                wb_rd_we_q <= div_rd_we_q;
            end
        end
    end

    generate
        for (g_b = 0; g_b < p_xlen_slices; g_b = g_b + 1) begin : g_wb_data_slice
            always_ff @(posedge clk) begin
                if (mul_pipe_en_v[(10 * p_prod_slices) + 2 + g_b]) begin
                    if (m2_valid_q || clmul_o_valid || div_complete_any) begin
                        wb_data_q[g_b * 32 +: 32] <= wb_data_nxt[g_b * 32 +: 32];
                    end
                end
            end
        end
    endgenerate

    // ========================================================================
    // OUTPUT PACKET ASSIGNMENT (matches p8_pkg::wb_pkt_t)
    // ========================================================================
    logic [P_XLEN-1:0] wb_out_data;

    assign o_wb_pkt.valid     = wb_skid_valid_q || wb_valid_q;
    assign o_wb_pkt.tag       = wb_skid_valid_q ? wb_skid_tag_q   : wb_tag_q;
    assign o_wb_pkt.rd        = wb_skid_valid_q ? wb_skid_rd_q    : wb_rd_q;
    assign o_wb_pkt.rd_we     = wb_skid_valid_q ? wb_skid_rd_we_q : wb_rd_we_q;
    assign o_wb_pkt.exc_valid = 1'b0;
    assign o_wb_pkt.exc_cause = 4'd0;
    assign o_wb_pkt.tval      = {p8_pkg::p_xlen{1'b0}};
    assign wb_out_data        = wb_skid_valid_q ? wb_skid_data_q  : wb_data_q;

    generate
        if (P_XLEN == p8_pkg::p_xlen) begin : g_wb_data_64
            assign o_wb_pkt.data = wb_out_data;
        end
        else begin : g_wb_data_ext
            assign o_wb_pkt.data = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, wb_out_data};
        end
    endgenerate

    // Direct registered wakeup / bypass outputs (0-bubble ICQ wakeup)
    assign o_wk_valid = wk_valid_q;
    assign o_wk_tag   = wb_tag_q;
    assign o_wk_data  = wb_data_q;

endmodule

`default_nettype wire
