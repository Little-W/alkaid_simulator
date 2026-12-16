`default_nettype none

// ============================================================================
// Module: p8_clmul_unit
// Description:
//   Self-contained, parameter-gated, 2-stage pipelined (2-cycle latency)
//   RISC-V Zbc carry-less multiplier (CLMUL, CLMULH, CLMULR) for the P8 core.
//   Supports both RV64 (P_XLEN = 64) and RV32 (P_XLEN = 32).
//
//   Architecture:
//     - Pure GF(2) XOR-only reduction tree (zero carry propagation).
//     - Stage 1: Splits i_op2 into lower and upper halves (HALF_W = P_XLEN/2)
//       and reduces each half's partial products through an explicit balanced
//       binary XOR tree (depth 5 for RV64, depth 4 for RV32), registering two
//       PP_W-bit partial products along with valid, tag, and clmul_op.
//     - Stage 2: XORs the shifted upper partial product with the lower partial
//       product (1 XOR level), selects CLMUL / CLMULH / CLMULR, and registers
//       o_valid, o_tag, and o_result.
//     - Fanout-balanced enable vector i_en_v (<= 32 FFs per enable bit) for
//       45nm 500 MHz timing closure.
//     - When P_ENABLE_ZBC == 0, ties all outputs to 0 with zero gates.
// ============================================================================
module p8_clmul_unit #(
    parameter int P_XLEN       = 64,
    parameter int P_ENABLE_ZBC = 1,
    parameter int P_TAG_W      = 5,
    parameter int P_PP_W       = P_XLEN + (P_XLEN / 2) - 1,
    parameter int P_PP_SLICES  = (P_PP_W + 31) / 32,
    parameter int P_XLEN_SLICES = P_XLEN / 32,
    parameter int P_EN_W       = (2 * P_PP_SLICES) + P_XLEN_SLICES + 1
) (
    input  wire logic                 clk,
    input  wire logic                 rst_n,
    input  wire logic                 i_flush,
    input  wire logic [P_EN_W-1:0]    i_en_v,
    input  wire logic                 i_valid,
    input  wire logic [P_TAG_W-1:0]   i_tag,
    input  wire logic [1:0]           i_clmul_op,
    input  wire logic [P_XLEN-1:0]    i_op1,
    input  wire logic [P_XLEN-1:0]    i_op2,
    output logic                 o_busy,
    output logic                 o_valid,
    output logic [P_TAG_W-1:0]   o_tag,
    output logic [P_XLEN-1:0]    o_result
);

    localparam logic [1:0] P_OP_CLMUL  = 2'b00;
    localparam logic [1:0] P_OP_CLMULH = 2'b01;
    localparam logic [1:0] P_OP_CLMULR = 2'b10;

    generate
        if (P_ENABLE_ZBC != 0) begin : g_zbc
            localparam int P_HALF_W = P_XLEN / 2;

            // ----------------------------------------------------------------
            // Stage 1: Half-width balanced binary XOR reduction trees
            // ----------------------------------------------------------------
            logic [P_PP_W-1:0] s1_pp_lo_d;
            logic [P_PP_W-1:0] s1_pp_hi_d;

            if (P_XLEN == 64) begin : g_s1_tree64
                logic [94:0] lo_l0 [0:31];
                logic [94:0] lo_l1 [0:15];
                logic [94:0] lo_l2 [0:7];
                logic [94:0] lo_l3 [0:3];
                logic [94:0] lo_l4 [0:1];

                logic [94:0] hi_l0 [0:31];
                logic [94:0] hi_l1 [0:15];
                logic [94:0] hi_l2 [0:7];
                logic [94:0] hi_l3 [0:3];
                logic [94:0] hi_l4 [0:1];

                for (genvar k = 0; k < 32; k = k + 1) begin : g_l0
                    logic [94:0] op1_sh;
                    assign op1_sh   = {31'd0, i_op1} << k;
                    assign lo_l0[k] = {95{i_op2[k]}}      & op1_sh;
                    assign hi_l0[k] = {95{i_op2[k + 32]}} & op1_sh;
                end

                for (genvar n = 0; n < 16; n = n + 1) begin : g_l1
                    assign lo_l1[n] = lo_l0[2*n] ^ lo_l0[2*n + 1];
                    assign hi_l1[n] = hi_l0[2*n] ^ hi_l0[2*n + 1];
                end

                for (genvar n = 0; n < 8; n = n + 1) begin : g_l2
                    assign lo_l2[n] = lo_l1[2*n] ^ lo_l1[2*n + 1];
                    assign hi_l2[n] = hi_l1[2*n] ^ hi_l1[2*n + 1];
                end

                for (genvar n = 0; n < 4; n = n + 1) begin : g_l3
                    assign lo_l3[n] = lo_l2[2*n] ^ lo_l2[2*n + 1];
                    assign hi_l3[n] = hi_l2[2*n] ^ hi_l2[2*n + 1];
                end

                for (genvar n = 0; n < 2; n = n + 1) begin : g_l4
                    assign lo_l4[n] = lo_l3[2*n] ^ lo_l3[2*n + 1];
                    assign hi_l4[n] = hi_l3[2*n] ^ hi_l3[2*n + 1];
                end

                assign s1_pp_lo_d = lo_l4[0] ^ lo_l4[1];
                assign s1_pp_hi_d = hi_l4[0] ^ hi_l4[1];
            end else begin : g_s1_tree32
                logic [46:0] lo_l0 [0:15];
                logic [46:0] lo_l1 [0:7];
                logic [46:0] lo_l2 [0:3];
                logic [46:0] lo_l3 [0:1];

                logic [46:0] hi_l0 [0:15];
                logic [46:0] hi_l1 [0:7];
                logic [46:0] hi_l2 [0:3];
                logic [46:0] hi_l3 [0:1];

                for (genvar k = 0; k < 16; k = k + 1) begin : g_l0
                    logic [46:0] op1_sh;
                    assign op1_sh   = {15'd0, i_op1} << k;
                    assign lo_l0[k] = {47{i_op2[k]}}      & op1_sh;
                    assign hi_l0[k] = {47{i_op2[k + 16]}} & op1_sh;
                end

                for (genvar n = 0; n < 8; n = n + 1) begin : g_l1
                    assign lo_l1[n] = lo_l0[2*n] ^ lo_l0[2*n + 1];
                    assign hi_l1[n] = hi_l0[2*n] ^ hi_l0[2*n + 1];
                end

                for (genvar n = 0; n < 4; n = n + 1) begin : g_l2
                    assign lo_l2[n] = lo_l1[2*n] ^ lo_l1[2*n + 1];
                    assign hi_l2[n] = hi_l1[2*n] ^ hi_l1[2*n + 1];
                end

                for (genvar n = 0; n < 2; n = n + 1) begin : g_l3
                    assign lo_l3[n] = lo_l2[2*n] ^ lo_l2[2*n + 1];
                    assign hi_l3[n] = hi_l2[2*n] ^ hi_l2[2*n + 1];
                end

                assign s1_pp_lo_d = lo_l3[0] ^ lo_l3[1];
                assign s1_pp_hi_d = hi_l3[0] ^ hi_l3[1];
            end

            // Stage 1 pipeline registers (control + fanout-sliced datapath)
            logic               s1_valid_q;
            logic [P_TAG_W-1:0] s1_tag_q;
            logic [1:0]         s1_op_q;
            logic [P_PP_W-1:0]  s1_pp_lo_q;
            logic [P_PP_W-1:0]  s1_pp_hi_q;

            logic en_ctrl;
            assign en_ctrl = i_en_v[P_EN_W - 1];

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    s1_valid_q <= 1'b0;
                end else if (i_flush) begin
                    s1_valid_q <= 1'b0;
                end else if (en_ctrl) begin
                    s1_valid_q <= i_valid;
                end
            end

            always_ff @(posedge clk) begin
                if (en_ctrl) begin
                    s1_tag_q <= i_tag;
                    s1_op_q  <= i_clmul_op;
                end
            end

            for (genvar g_s = 0; g_s < P_PP_SLICES; g_s = g_s + 1) begin : g_s1_pp_slice
                localparam int p_lo = g_s * 32;
                localparam int p_hi = ((g_s + 1) * 32 > P_PP_W) ? (P_PP_W - 1) : ((g_s + 1) * 32 - 1);

                always_ff @(posedge clk) begin
                    if (i_en_v[g_s]) begin
                        s1_pp_lo_q[p_hi:p_lo] <= s1_pp_lo_d[p_hi:p_lo];
                    end
                    if (i_en_v[P_PP_SLICES + g_s]) begin
                        s1_pp_hi_q[p_hi:p_lo] <= s1_pp_hi_d[p_hi:p_lo];
                    end
                end
            end

            // ----------------------------------------------------------------
            // Stage 2: Final 2-way XOR combine and CLMUL/CLMULH/CLMULR select
            // ----------------------------------------------------------------
            logic [2*P_XLEN-1:0] s2_prod_lo;
            logic [2*P_XLEN-1:0] s2_prod_hi;
            logic [2*P_XLEN-1:0] s2_prod;
            logic [P_XLEN-1:0]   s2_result_d;

            assign s2_prod_lo = {{(P_XLEN - P_HALF_W + 1){1'b0}}, s1_pp_lo_q};
            assign s2_prod_hi = {1'b0, s1_pp_hi_q, {P_HALF_W{1'b0}}};
            assign s2_prod    = s2_prod_lo ^ s2_prod_hi;

            always_comb begin
                s2_result_d = s2_prod[P_XLEN-1:0];
                case (s1_op_q)
                    P_OP_CLMUL:  s2_result_d = s2_prod[P_XLEN-1:0];
                    P_OP_CLMULH: s2_result_d = s2_prod[2*P_XLEN-1:P_XLEN];
                    P_OP_CLMULR: s2_result_d = s2_prod[2*P_XLEN-2:P_XLEN-1];
                    default:     s2_result_d = '0;
                endcase
            end

            // Stage 2 output registers (control + fanout-sliced datapath)
            logic               s2_valid_q;
            logic [P_TAG_W-1:0] s2_tag_q;
            logic [P_XLEN-1:0]  s2_result_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    s2_valid_q <= 1'b0;
                end else if (i_flush) begin
                    s2_valid_q <= 1'b0;
                end else if (en_ctrl) begin
                    s2_valid_q <= s1_valid_q;
                end
            end

            always_ff @(posedge clk) begin
                if (en_ctrl) begin
                    s2_tag_q <= s1_tag_q;
                end
            end

            for (genvar g_r = 0; g_r < P_XLEN_SLICES; g_r = g_r + 1) begin : g_s2_res_slice
                always_ff @(posedge clk) begin
                    if (i_en_v[(2 * P_PP_SLICES) + g_r]) begin
                        s2_result_q[g_r * 32 +: 32] <= s2_result_d[g_r * 32 +: 32];
                    end
                end
            end

            assign o_busy   = s1_valid_q || s2_valid_q;
            assign o_valid  = s2_valid_q;
            assign o_tag    = s2_tag_q;
            assign o_result = s2_result_q;
        end else begin : g_no_zbc
            logic unused_zbc_inputs;
            assign unused_zbc_inputs = clk ^ rst_n ^ i_flush ^ (^i_en_v) ^ i_valid ^
                                       (^i_tag) ^ (^i_clmul_op) ^ (^i_op1) ^ (^i_op2);
            assign o_busy            = 1'b0;
            assign o_valid           = 1'b0;
            assign o_tag             = '0;
            assign o_result          = '0;
        end
    endgenerate

endmodule

`default_nettype wire
