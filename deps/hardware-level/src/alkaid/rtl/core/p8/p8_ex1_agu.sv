`default_nettype none

// ============================================================================
// Module: p8_ex1_agu
// Description: Dual P_XLEN-bit Address Generation Unit (AGU0 & AGU1) for the
//              8-stage A520 EX1 execution cluster.
//              Computes va = base + imm using Radix-3 parallel-prefix adders,
//              performs natural alignment checks (Load/Store address misaligned
//              exceptions), and detects 4-bank conflicts (va0[4:3] == va1[4:3])
//              when both AGU0 and AGU1 are valid, asserting o_agu1_bank_replay
//              so AGU1 replays 1 cycle later without combinational stall to IS.
// ============================================================================
module p8_ex1_agu #(
    parameter int P_XLEN = p8_pkg::p_xlen
) (
    input  wire logic              i_agu0_valid,
    input  wire logic              i_agu0_is_store,
    input  wire logic [2:0]        i_agu0_mem_size,
    input  wire logic [P_XLEN-1:0] i_agu0_base,
    input  wire logic [P_XLEN-1:0] i_agu0_imm,

    input  wire logic              i_agu1_valid,
    input  wire logic              i_agu1_is_store,
    input  wire logic [2:0]        i_agu1_mem_size,
    input  wire logic [P_XLEN-1:0] i_agu1_base,
    input  wire logic [P_XLEN-1:0] i_agu1_imm,

    output logic              o_agu0_valid,
    output logic [P_XLEN-1:0] o_agu0_va,
    output logic              o_agu0_exc_valid,
    output logic [3:0]        o_agu0_exc_cause,

    output logic              o_agu1_valid,
    output logic [P_XLEN-1:0] o_agu1_va,
    output logic              o_agu1_exc_valid,
    output logic [3:0]        o_agu1_exc_cause,

    output logic              o_agu1_bank_replay
);

    localparam int         p_w                    = P_XLEN;
    localparam int         p_pairs                = p_w / 2;
    localparam logic [3:0] p_exc_load_misaligned  = 4'd4;
    localparam logic [3:0] p_exc_store_misaligned = 4'd6;

    // -------------------------------------------------------------------------
    // AGU0: P_XLEN-bit Radix-3 Parallel-Prefix Adder (va0 = base0 + imm0)
    // -------------------------------------------------------------------------
    logic [p_w-1:0]      a0_p_bit;
    logic [p_w-1:0]      a0_g_bit;
    logic [p_pairs-1:0]  a0_g0;
    logic [p_pairs-1:0]  a0_p0;
    logic [p_pairs-1:0]  a0_g1;
    logic [p_pairs-1:0]  a0_p1;
    logic [2:0]          unused_a0_p1_lo;
    assign unused_a0_p1_lo = a0_p1[2:0];
    logic [p_pairs-1:0]  a0_g2;
    logic [p_pairs-1:9]  a0_p2;
    logic [p_pairs-1:0]  a0_g3;
    logic [p_pairs-1:0]  a0_g4;
    logic [p_pairs-1:0]  a0_c_even;
    logic [p_pairs-1:0]  a0_c_odd;
    logic [p_w-1:0]      va0;
    logic                unused_a0_cout;

    assign a0_p_bit = i_agu0_base ^ i_agu0_imm;
    assign a0_g_bit = i_agu0_base & i_agu0_imm;

    genvar k;
    generate
        for (k = 0; k < p_pairs; k = k + 1) begin : g_a0_gp
            assign a0_g0[k] = a0_g_bit[2 * k + 1] | (a0_p_bit[2 * k + 1] & a0_g_bit[2 * k]);
            assign a0_p0[k] = a0_p_bit[2 * k + 1] & a0_p_bit[2 * k];
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_a0_s1
            if (k == 0) begin : g_a0_1_0
                assign a0_g1[k] = a0_g0[k];
                assign a0_p1[k] = a0_p0[k];
            end
            else if (k == 1) begin : g_a0_1_1
                assign a0_g1[k] = a0_g0[k] | (a0_p0[k] & a0_g0[k - 1]);
                assign a0_p1[k] = a0_p0[k] & a0_p0[k - 1];
            end
            else begin : g_a0_1_n
                assign a0_g1[k] = a0_g0[k] | (a0_p0[k] & a0_g0[k - 1]) | (a0_p0[k] & a0_p0[k - 1] & a0_g0[k - 2]);
                assign a0_p1[k] = a0_p0[k] & a0_p0[k - 1] & a0_p0[k - 2];
            end
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_a0_s2
            if (k < 3) begin : g_a0_2_lo
                assign a0_g2[k] = a0_g1[k];
            end
            else if (k < 6) begin : g_a0_2_mid
                assign a0_g2[k] = a0_g1[k] | (a0_p1[k] & a0_g1[k - 3]);
            end
            else begin : g_a0_2_hi
                assign a0_g2[k] = a0_g1[k] | (a0_p1[k] & a0_g1[k - 3]) | (a0_p1[k] & a0_p1[k - 3] & a0_g1[k - 6]);
            end

            if (k >= 9) begin : g_a0_2_p
                assign a0_p2[k] = a0_p1[k] & a0_p1[k - 3] & a0_p1[k - 6];
            end
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_a0_s3
            if (k < 9) begin : g_a0_3_lo
                assign a0_g3[k] = a0_g2[k];
            end
            else if (k < 18) begin : g_a0_3_mid
                assign a0_g3[k] = a0_g2[k] | (a0_p2[k] & a0_g2[k - 9]);
            end
            else begin : g_a0_3_hi
                assign a0_g3[k] = a0_g2[k] | (a0_p2[k] & a0_g2[k - 9]) | (a0_p2[k] & a0_p2[k - 9] & a0_g2[k - 18]);
            end
        end

        if (p_pairs > 27) begin : g_a0_s4_wide
            logic [p_pairs-1:27] a0_p3;

            for (k = 27; k < p_pairs; k = k + 1) begin : g_a0_3_p
                assign a0_p3[k] = a0_p2[k] & a0_p2[k - 9] & a0_p2[k - 18];
            end

            for (k = 0; k < p_pairs; k = k + 1) begin : g_a0_s4
                if (k < 27) begin : g_a0_4_lo
                    assign a0_g4[k] = a0_g3[k];
                end
                else begin : g_a0_4_hi
                    assign a0_g4[k] = a0_g3[k] | (a0_p3[k] & a0_g3[k - 27]);
                end
            end
        end
        else begin : g_a0_s4_narrow
            assign a0_g4 = a0_g3;
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_a0_sum
            if (k == 0) begin : g_a0_c0
                assign a0_c_even[0] = 1'b0;
            end
            else begin : g_a0_cn
                assign a0_c_even[k] = a0_g4[k - 1];
            end
            assign a0_c_odd[k]       = a0_g_bit[2 * k] | (a0_p_bit[2 * k] & a0_c_even[k]);
            assign va0[2 * k]        = a0_p_bit[2 * k]     ^ a0_c_even[k];
            assign va0[2 * k + 1]    = a0_p_bit[2 * k + 1] ^ a0_c_odd[k];
        end
    endgenerate

    assign unused_a0_cout = a0_g4[p_pairs - 1];

    // -------------------------------------------------------------------------
    // AGU1: P_XLEN-bit Radix-3 Parallel-Prefix Adder (va1 = base1 + imm1)
    // -------------------------------------------------------------------------
    logic [p_w-1:0]      a1_p_bit;
    logic [p_w-1:0]      a1_g_bit;
    logic [p_pairs-1:0]  a1_g0;
    logic [p_pairs-1:0]  a1_p0;
    logic [p_pairs-1:0]  a1_g1;
    logic [p_pairs-1:0]  a1_p1;
    logic [2:0]          unused_a1_p1_lo;
    assign unused_a1_p1_lo = a1_p1[2:0];
    logic [p_pairs-1:0]  a1_g2;
    logic [p_pairs-1:9]  a1_p2;
    logic [p_pairs-1:0]  a1_g3;
    logic [p_pairs-1:0]  a1_g4;
    logic [p_pairs-1:0]  a1_c_even;
    logic [p_pairs-1:0]  a1_c_odd;
    logic [p_w-1:0]      va1;
    logic                unused_a1_cout;

    assign a1_p_bit = i_agu1_base ^ i_agu1_imm;
    assign a1_g_bit = i_agu1_base & i_agu1_imm;

    generate
        for (k = 0; k < p_pairs; k = k + 1) begin : g_a1_gp
            assign a1_g0[k] = a1_g_bit[2 * k + 1] | (a1_p_bit[2 * k + 1] & a1_g_bit[2 * k]);
            assign a1_p0[k] = a1_p_bit[2 * k + 1] & a1_p_bit[2 * k];
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_a1_s1
            if (k == 0) begin : g_a1_1_0
                assign a1_g1[k] = a1_g0[k];
                assign a1_p1[k] = a1_p0[k];
            end
            else if (k == 1) begin : g_a1_1_1
                assign a1_g1[k] = a1_g0[k] | (a1_p0[k] & a1_g0[k - 1]);
                assign a1_p1[k] = a1_p0[k] & a1_p0[k - 1];
            end
            else begin : g_a1_1_n
                assign a1_g1[k] = a1_g0[k] | (a1_p0[k] & a1_g0[k - 1]) | (a1_p0[k] & a1_p0[k - 1] & a1_g0[k - 2]);
                assign a1_p1[k] = a1_p0[k] & a1_p0[k - 1] & a1_p0[k - 2];
            end
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_a1_s2
            if (k < 3) begin : g_a1_2_lo
                assign a1_g2[k] = a1_g1[k];
            end
            else if (k < 6) begin : g_a1_2_mid
                assign a1_g2[k] = a1_g1[k] | (a1_p1[k] & a1_g1[k - 3]);
            end
            else begin : g_a1_2_hi
                assign a1_g2[k] = a1_g1[k] | (a1_p1[k] & a1_g1[k - 3]) | (a1_p1[k] & a1_p1[k - 3] & a1_g1[k - 6]);
            end

            if (k >= 9) begin : g_a1_2_p
                assign a1_p2[k] = a1_p1[k] & a1_p1[k - 3] & a1_p1[k - 6];
            end
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_a1_s3
            if (k < 9) begin : g_a1_3_lo
                assign a1_g3[k] = a1_g2[k];
            end
            else if (k < 18) begin : g_a1_3_mid
                assign a1_g3[k] = a1_g2[k] | (a1_p2[k] & a1_g2[k - 9]);
            end
            else begin : g_a1_3_hi
                assign a1_g3[k] = a1_g2[k] | (a1_p2[k] & a1_g2[k - 9]) | (a1_p2[k] & a1_p2[k - 9] & a1_g2[k - 18]);
            end
        end

        if (p_pairs > 27) begin : g_a1_s4_wide
            logic [p_pairs-1:27] a1_p3;

            for (k = 27; k < p_pairs; k = k + 1) begin : g_a1_3_p
                assign a1_p3[k] = a1_p2[k] & a1_p2[k - 9] & a1_p2[k - 18];
            end

            for (k = 0; k < p_pairs; k = k + 1) begin : g_a1_s4
                if (k < 27) begin : g_a1_4_lo
                    assign a1_g4[k] = a1_g3[k];
                end
                else begin : g_a1_4_hi
                    assign a1_g4[k] = a1_g3[k] | (a1_p3[k] & a1_g3[k - 27]);
                end
            end
        end
        else begin : g_a1_s4_narrow
            assign a1_g4 = a1_g3;
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_a1_sum
            if (k == 0) begin : g_a1_c0
                assign a1_c_even[0] = 1'b0;
            end
            else begin : g_a1_cn
                assign a1_c_even[k] = a1_g4[k - 1];
            end
            assign a1_c_odd[k]       = a1_g_bit[2 * k] | (a1_p_bit[2 * k] & a1_c_even[k]);
            assign va1[2 * k]        = a1_p_bit[2 * k]     ^ a1_c_even[k];
            assign va1[2 * k + 1]    = a1_p_bit[2 * k + 1] ^ a1_c_odd[k];
        end
    endgenerate

    assign unused_a1_cout = a1_g4[p_pairs - 1];

    // -------------------------------------------------------------------------
    // Natural Alignment Checks & 4-Bank Conflict Detector
    // -------------------------------------------------------------------------
    logic agu0_misaligned;
    logic agu1_misaligned;
    logic bank_conflict;

    always_comb begin
        agu0_misaligned = 1'b0;

        case (i_agu0_mem_size)
            p8_pkg::MEM_BYTE:  agu0_misaligned = 1'b0;
            p8_pkg::MEM_HALF:  agu0_misaligned = va0[0];
            p8_pkg::MEM_WORD:  agu0_misaligned = |va0[1:0];
            p8_pkg::MEM_DWORD: agu0_misaligned = |va0[2:0];
            default:           agu0_misaligned = 1'b0;
        endcase
    end

    always_comb begin
        agu1_misaligned = 1'b0;

        case (i_agu1_mem_size)
            p8_pkg::MEM_BYTE:  agu1_misaligned = 1'b0;
            p8_pkg::MEM_HALF:  agu1_misaligned = va1[0];
            p8_pkg::MEM_WORD:  agu1_misaligned = |va1[1:0];
            p8_pkg::MEM_DWORD: agu1_misaligned = |va1[2:0];
            default:           agu1_misaligned = 1'b0;
        endcase
    end

    assign bank_conflict      = i_agu0_valid && i_agu1_valid && (!i_agu0_is_store) && (!i_agu1_is_store) && (va0[4:3] == va1[4:3]) && (va0[11:5] != va1[11:5]);

    // -------------------------------------------------------------------------
    // Outputs
    // -------------------------------------------------------------------------
    assign o_agu0_valid       = i_agu0_valid;
    assign o_agu0_va          = va0;
    assign o_agu0_exc_valid   = i_agu0_valid && agu0_misaligned;
    assign o_agu0_exc_cause   = i_agu0_is_store ? p_exc_store_misaligned : p_exc_load_misaligned;

    assign o_agu1_valid       = i_agu1_valid && (!bank_conflict);
    assign o_agu1_va          = va1;
    assign o_agu1_exc_valid   = i_agu1_valid && (!bank_conflict) && agu1_misaligned;
    assign o_agu1_exc_cause   = i_agu1_is_store ? p_exc_store_misaligned : p_exc_load_misaligned;

    assign o_agu1_bank_replay = bank_conflict;

endmodule

`default_nettype wire
