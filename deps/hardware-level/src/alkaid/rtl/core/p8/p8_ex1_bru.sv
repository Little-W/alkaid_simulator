`default_nettype none

// ============================================================================
// Module: p8_ex1_bru
// Description: EX1 Branch Resolution Unit for the 8-stage A520 pipeline.
//              Resolves branch direction & target (BEQ/BNE/BLT/BGE/BLTU/BGEU/
//              JAL/JALR), detects mispredictions against pred_taken/pred_target,
//              computes redirect PC and link PC, and outputs BTB training updates.
//              Uses a shared 3-bit-chunk Radix-3 comparator tree for branch
//              comparisons, a carry-save (A + B == C) fast target comparator,
//              and Radix-3 parallel-prefix target/link adders to keep 6-LUT
//              depth <= 12.
// ============================================================================
module p8_ex1_bru #(
    parameter int P_XLEN = p8_pkg::p_xlen
) (
    input  wire logic              i_valid,
    input  wire logic [3:0]        i_bru_op,
    input  wire logic              i_is_rvc,
    input  wire logic [P_XLEN-1:0] i_pc,
    input  wire logic [P_XLEN-1:0] i_rs1_data,
    input  wire logic [P_XLEN-1:0] i_rs2_data,
    input  wire logic [P_XLEN-1:0] i_imm,
    input  wire logic              i_pred_taken,
    input  wire logic [P_XLEN-1:0] i_pred_target,

    output logic              o_taken,
    output logic [P_XLEN-1:0] o_target_pc,
    output logic [P_XLEN-1:0] o_link_pc,
    output logic              o_mispred,
    output logic [P_XLEN-1:0] o_redirect_pc,

    output logic              o_btb_upd_valid,
    output logic [P_XLEN-1:0] o_btb_upd_pc,
    output logic              o_btb_upd_taken,
    output logic [P_XLEN-1:0] o_btb_upd_target,
    output logic              o_btb_upd_is_cond,
    output logic              o_btb_upd_is_jal,
    output logic              o_btb_upd_is_jalr,
    output logic              o_btb_upd_mispred
);

    localparam int p_w     = P_XLEN;
    localparam int p_pairs = p_w / 2;

    // -------------------------------------------------------------------------
    // Branch type decode
    // -------------------------------------------------------------------------
    logic is_bru_op;
    logic is_jal;
    logic is_jalr;
    logic is_cond;

    assign is_jal    = (i_bru_op == p8_pkg::BR_JAL);
    assign is_jalr   = (i_bru_op == p8_pkg::BR_JALR);
    assign is_cond   =
           (i_bru_op == p8_pkg::BR_BEQ)
        || (i_bru_op == p8_pkg::BR_BNE)
        || (i_bru_op == p8_pkg::BR_BLT)
        || (i_bru_op == p8_pkg::BR_BGE)
        || (i_bru_op == p8_pkg::BR_BLTU)
        || (i_bru_op == p8_pkg::BR_BGEU);
    assign is_bru_op = is_cond || is_jal || is_jalr;

    // -------------------------------------------------------------------------
    // Shared (P_XLEN-1)-bit 3-bit-chunk Radix-3 Comparator Tree (eq, lt_u, lt_s)
    // -------------------------------------------------------------------------
    logic lo_lt;
    logic lo_eq;
    logic msb_eq;
    logic cmp_eq;
    logic cmp_ne;
    logic cmp_lt_u;
    logic cmp_lt_s;

    genvar k;
    generate
        if (P_XLEN == 64) begin : g_cmp_64
            // Lower 63 bits = 21 x 3-bit chunks -> 7 -> 3 -> 1 in 4 LUT6 levels.
            logic [20:0] c0_lt;
            logic [20:0] c0_eq;
            logic [6:0]  c1_lt;
            logic [6:0]  c1_eq;
            logic [2:0]  c2_lt;
            logic [2:0]  c2_eq;

            // Level 0: 21 x 3-bit unsigned chunks (6 inputs per LUT6)
            for (k = 0; k < 21; k = k + 1) begin : g_cmp_l0
                assign c0_lt[k] = (i_rs1_data[3 * k + 2 : 3 * k] <  i_rs2_data[3 * k + 2 : 3 * k]);
                assign c0_eq[k] = (i_rs1_data[3 * k + 2 : 3 * k] == i_rs2_data[3 * k + 2 : 3 * k]);
            end

            // Level 1: 21 -> 7 (Radix-3)
            for (k = 0; k < 7; k = k + 1) begin : g_cmp_l1
                assign c1_lt[k] = c0_lt[3 * k + 2]
                                | (c0_eq[3 * k + 2] & c0_lt[3 * k + 1])
                                | (c0_eq[3 * k + 2] & c0_eq[3 * k + 1] & c0_lt[3 * k]);
                assign c1_eq[k] = c0_eq[3 * k + 2] & c0_eq[3 * k + 1] & c0_eq[3 * k];
            end

            // Level 2: 7 -> 3 (Radix-3: groups [2:0], [5:3], [6])
            assign c2_lt[0] = c1_lt[2] | (c1_eq[2] & c1_lt[1]) | (c1_eq[2] & c1_eq[1] & c1_lt[0]);
            assign c2_eq[0] = c1_eq[2] & c1_eq[1] & c1_eq[0];

            assign c2_lt[1] = c1_lt[5] | (c1_eq[5] & c1_lt[4]) | (c1_eq[5] & c1_eq[4] & c1_lt[3]);
            assign c2_eq[1] = c1_eq[5] & c1_eq[4] & c1_eq[3];

            assign c2_lt[2] = c1_lt[6];
            assign c2_eq[2] = c1_eq[6];

            // Level 3: 3 -> 1
            assign lo_lt    = c2_lt[2] | (c2_eq[2] & c2_lt[1]) | (c2_eq[2] & c2_eq[1] & c2_lt[0]);
            assign lo_eq    = c2_eq[2] & c2_eq[1] & c2_eq[0];
        end
        else begin : g_cmp_32
            // Lower 31 bits = 10 x 3-bit chunks + 1 x 1-bit chunk -> 4 -> 2 -> 1.
            logic [10:0] c0_lt;
            logic [10:0] c0_eq;
            logic [3:0]  c1_lt;
            logic [3:0]  c1_eq;
            logic [1:0]  c2_lt;
            logic [1:0]  c2_eq;

            for (k = 0; k < 10; k = k + 1) begin : g_cmp_l0
                assign c0_lt[k] = (i_rs1_data[3 * k + 2 : 3 * k] <  i_rs2_data[3 * k + 2 : 3 * k]);
                assign c0_eq[k] = (i_rs1_data[3 * k + 2 : 3 * k] == i_rs2_data[3 * k + 2 : 3 * k]);
            end
            assign c0_lt[10] = (~i_rs1_data[30]) & i_rs2_data[30];
            assign c0_eq[10] = (i_rs1_data[30] == i_rs2_data[30]);

            // Level 1: 11 -> 4 (groups [2:0], [5:3], [8:6], [10:9])
            for (k = 0; k < 3; k = k + 1) begin : g_cmp_l1
                assign c1_lt[k] = c0_lt[3 * k + 2]
                                | (c0_eq[3 * k + 2] & c0_lt[3 * k + 1])
                                | (c0_eq[3 * k + 2] & c0_eq[3 * k + 1] & c0_lt[3 * k]);
                assign c1_eq[k] = c0_eq[3 * k + 2] & c0_eq[3 * k + 1] & c0_eq[3 * k];
            end
            assign c1_lt[3] = c0_lt[10] | (c0_eq[10] & c0_lt[9]);
            assign c1_eq[3] = c0_eq[10] & c0_eq[9];

            // Level 2: 4 -> 2
            assign c2_lt[0] = c1_lt[1] | (c1_eq[1] & c1_lt[0]);
            assign c2_eq[0] = c1_eq[1] & c1_eq[0];
            assign c2_lt[1] = c1_lt[3] | (c1_eq[3] & c1_lt[2]);
            assign c2_eq[1] = c1_eq[3] & c1_eq[2];

            // Level 3: 2 -> 1
            assign lo_lt    = c2_lt[1] | (c2_eq[1] & c2_lt[0]);
            assign lo_eq    = c2_eq[1] & c2_eq[0];
        end
    endgenerate

    assign msb_eq   = (i_rs1_data[p_w - 1] == i_rs2_data[p_w - 1]);
    assign cmp_eq   = msb_eq & lo_eq;
    assign cmp_ne   = ~cmp_eq;
    assign cmp_lt_u = ((~i_rs1_data[p_w - 1]) & i_rs2_data[p_w - 1]) | (msb_eq & lo_lt);
    assign cmp_lt_s = (i_rs1_data[p_w - 1] & (~i_rs2_data[p_w - 1])) | (msb_eq & lo_lt);

    // -------------------------------------------------------------------------
    // Branch Taken Resolution
    // -------------------------------------------------------------------------
    logic taken;

    always_comb begin
        taken = 1'b0;

        case (i_bru_op)
            p8_pkg::BR_BEQ:  taken = cmp_eq;
            p8_pkg::BR_BNE:  taken = cmp_ne;
            p8_pkg::BR_BLT:  taken = cmp_lt_s;
            p8_pkg::BR_BGE:  taken = ~cmp_lt_s;
            p8_pkg::BR_BLTU: taken = cmp_lt_u;
            p8_pkg::BR_BGEU: taken = ~cmp_lt_u;
            p8_pkg::BR_JAL,
            p8_pkg::BR_JALR: taken = 1'b1;
            default:         taken = 1'b0;
        endcase
    end

    // -------------------------------------------------------------------------
    // P_XLEN-bit Radix-3 Parallel-Prefix Target Adder: (is_jalr ? rs1 : pc) + imm
    // -------------------------------------------------------------------------
    logic [p_w-1:0]      tgt_base;
    logic [p_w-1:0]      tgt_p_bit;
    logic [p_w-1:0]      tgt_g_bit;
    logic [p_pairs-1:0]  tgt_g0;
    logic [p_pairs-1:0]  tgt_p0;
    logic [p_pairs-1:0]  tgt_g1;
    logic [p_pairs-1:0]  tgt_p1;
    logic [2:0]          unused_tgt_p1_lo;
    assign unused_tgt_p1_lo = tgt_p1[2:0];
    logic [p_pairs-1:0]  tgt_g2;
    logic [p_pairs-1:9]  tgt_p2;
    logic [p_pairs-1:0]  tgt_g3;
    logic [p_pairs-1:0]  tgt_g4;
    logic [p_pairs-1:0]  tgt_c_even;
    logic [p_pairs-1:0]  tgt_c_odd;
    logic [p_w-1:0]      tgt_raw;
    logic [p_w-1:0]      target_pc;
    logic                unused_tgt_cout;

    assign tgt_base  = is_jalr ? i_rs1_data : i_pc;
    assign tgt_p_bit = tgt_base ^ i_imm;
    assign tgt_g_bit = tgt_base & i_imm;

    generate
        for (k = 0; k < p_pairs; k = k + 1) begin : g_tgt_gp
            assign tgt_g0[k] = tgt_g_bit[2 * k + 1] | (tgt_p_bit[2 * k + 1] & tgt_g_bit[2 * k]);
            assign tgt_p0[k] = tgt_p_bit[2 * k + 1] & tgt_p_bit[2 * k];
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_tgt_s1
            if (k == 0) begin : g_t1_0
                assign tgt_g1[k] = tgt_g0[k];
                assign tgt_p1[k] = tgt_p0[k];
            end
            else if (k == 1) begin : g_t1_1
                assign tgt_g1[k] = tgt_g0[k] | (tgt_p0[k] & tgt_g0[k - 1]);
                assign tgt_p1[k] = tgt_p0[k] & tgt_p0[k - 1];
            end
            else begin : g_t1_n
                assign tgt_g1[k] = tgt_g0[k] | (tgt_p0[k] & tgt_g0[k - 1]) | (tgt_p0[k] & tgt_p0[k - 1] & tgt_g0[k - 2]);
                assign tgt_p1[k] = tgt_p0[k] & tgt_p0[k - 1] & tgt_p0[k - 2];
            end
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_tgt_s2
            if (k < 3) begin : g_t2_lo
                assign tgt_g2[k] = tgt_g1[k];
            end
            else if (k < 6) begin : g_t2_mid
                assign tgt_g2[k] = tgt_g1[k] | (tgt_p1[k] & tgt_g1[k - 3]);
            end
            else begin : g_t2_hi
                assign tgt_g2[k] = tgt_g1[k] | (tgt_p1[k] & tgt_g1[k - 3]) | (tgt_p1[k] & tgt_p1[k - 3] & tgt_g1[k - 6]);
            end

            if (k >= 9) begin : g_t2_p
                assign tgt_p2[k] = tgt_p1[k] & tgt_p1[k - 3] & tgt_p1[k - 6];
            end
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_tgt_s3
            if (k < 9) begin : g_t3_lo
                assign tgt_g3[k] = tgt_g2[k];
            end
            else if (k < 18) begin : g_t3_mid
                assign tgt_g3[k] = tgt_g2[k] | (tgt_p2[k] & tgt_g2[k - 9]);
            end
            else begin : g_t3_hi
                assign tgt_g3[k] = tgt_g2[k] | (tgt_p2[k] & tgt_g2[k - 9]) | (tgt_p2[k] & tgt_p2[k - 9] & tgt_g2[k - 18]);
            end
        end

        if (p_pairs > 27) begin : g_tgt_s4_wide
            logic [p_pairs-1:27] tgt_p3;

            for (k = 27; k < p_pairs; k = k + 1) begin : g_t3_p
                assign tgt_p3[k] = tgt_p2[k] & tgt_p2[k - 9] & tgt_p2[k - 18];
            end

            for (k = 0; k < p_pairs; k = k + 1) begin : g_tgt_s4
                if (k < 27) begin : g_t4_lo
                    assign tgt_g4[k] = tgt_g3[k];
                end
                else begin : g_t4_hi
                    assign tgt_g4[k] = tgt_g3[k] | (tgt_p3[k] & tgt_g3[k - 27]);
                end
            end
        end
        else begin : g_tgt_s4_narrow
            assign tgt_g4 = tgt_g3;
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_tgt_sum
            if (k == 0) begin : g_tc0
                assign tgt_c_even[0] = 1'b0;
            end
            else begin : g_tcn
                assign tgt_c_even[k] = tgt_g4[k - 1];
            end
            assign tgt_c_odd[k]       = tgt_g_bit[2 * k] | (tgt_p_bit[2 * k] & tgt_c_even[k]);
            assign tgt_raw[2 * k]     = tgt_p_bit[2 * k]     ^ tgt_c_even[k];
            assign tgt_raw[2 * k + 1] = tgt_p_bit[2 * k + 1] ^ tgt_c_odd[k];
        end
    endgenerate

    assign unused_tgt_cout = tgt_g4[p_pairs - 1];
    assign target_pc       = {tgt_raw[p_w - 1:1], is_jalr ? 1'b0 : tgt_raw[0]};

    // -------------------------------------------------------------------------
    // Parallel-Prefix Link / Fallthrough PC Incrementer: pc + (is_rvc ? 2 : 4)
    // -------------------------------------------------------------------------
    logic               inc_c2;
    logic [p_pairs-1:0] inc_p0;
    logic [p_pairs-1:0] inc_p1;
    logic [p_pairs-1:0] inc_p2;
    logic [p_pairs-1:0] inc_p3;
    logic [p_pairs-1:1] inc_c_even;
    logic               unused_inc_p3_top;
    logic [p_w-1:0]     link_pc;

    assign inc_c2    = (~i_is_rvc) | (i_is_rvc & i_pc[1]);
    assign inc_p0[0] = inc_c2;

    generate
        for (k = 1; k < p_pairs; k = k + 1) begin : g_inc_p0
            assign inc_p0[k] = i_pc[2 * k + 1] & i_pc[2 * k];
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_inc_s1
            if (k == 0) begin : g_i1_0
                assign inc_p1[k] = inc_p0[k];
            end
            else if (k == 1) begin : g_i1_1
                assign inc_p1[k] = inc_p0[k] & inc_p0[k - 1];
            end
            else if (k == 2) begin : g_i1_2
                assign inc_p1[k] = inc_p0[k] & inc_p0[k - 1] & inc_p0[k - 2];
            end
            else begin : g_i1_n
                assign inc_p1[k] = inc_p0[k] & inc_p0[k - 1] & inc_p0[k - 2] & inc_p0[k - 3];
            end
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_inc_s2
            if (k < 4) begin : g_i2_0
                assign inc_p2[k] = inc_p1[k];
            end
            else if (k < 8) begin : g_i2_1
                assign inc_p2[k] = inc_p1[k] & inc_p1[k - 4];
            end
            else if (k < 12) begin : g_i2_2
                assign inc_p2[k] = inc_p1[k] & inc_p1[k - 4] & inc_p1[k - 8];
            end
            else begin : g_i2_n
                assign inc_p2[k] = inc_p1[k] & inc_p1[k - 4] & inc_p1[k - 8] & inc_p1[k - 12];
            end
        end

        for (k = 0; k < p_pairs; k = k + 1) begin : g_inc_s3
            if (k < 16) begin : g_i3_lo
                assign inc_p3[k] = inc_p2[k];
            end
            else begin : g_i3_hi
                assign inc_p3[k] = inc_p2[k] & inc_p2[k - 16];
            end
        end

        for (k = 1; k < p_pairs; k = k + 1) begin : g_inc_sum
            assign inc_c_even[k]      = inc_p3[k - 1];
            assign link_pc[2 * k]     = i_pc[2 * k]     ^ inc_c_even[k];
            assign link_pc[2 * k + 1] = i_pc[2 * k + 1] ^ (i_pc[2 * k] & inc_c_even[k]);
        end
    endgenerate

    assign unused_inc_p3_top = inc_p3[p_pairs - 1];
    assign link_pc[0]        = i_pc[0];
    assign link_pc[1]        = i_pc[1] ^ i_is_rvc;

    // -------------------------------------------------------------------------
    // Carry-Save Fast Target Mismatch Check: ((tgt_base + imm) != pred_target)
    // Avoids waiting for P_XLEN-bit carry propagation before comparing targets.
    // -------------------------------------------------------------------------
    logic [p_w-1:0] pred_inv;
    logic [p_w-1:0] cs_s;
    logic [p_w-2:0] cs_k;
    logic [p_w-1:0] bit_mm;
    logic           target_mismatch;
    logic           dir_mismatch;
    logic           mispred;

    assign pred_inv = ~i_pred_target;
    assign cs_s     = tgt_base ^ i_imm ^ pred_inv;
    assign cs_k     = (tgt_base[p_w - 2:0] & i_imm[p_w - 2:0])
                    | (tgt_base[p_w - 2:0] & pred_inv[p_w - 2:0])
                    | (i_imm[p_w - 2:0]    & pred_inv[p_w - 2:0]);

    assign bit_mm[0] = is_jalr ? i_pred_target[0] : (~cs_s[0]);
    assign bit_mm[1] = is_jalr ? (~(cs_s[1] ^ (tgt_base[0] & i_imm[0])))
                               : (~(cs_s[1] ^ cs_k[0]));

    generate
        for (k = 2; k < p_w; k = k + 1) begin : g_cs_mm
            assign bit_mm[k] = ~(cs_s[k] ^ cs_k[k - 1]);
        end

        if (P_XLEN == 64) begin : g_mm_64
            // 64 -> 11 -> 2 -> 1 OR-reduction tree
            logic [10:0] mm_l1;
            logic [1:0]  mm_l2;

            assign mm_l1[0]        = |bit_mm[5:0];
            assign mm_l1[1]        = |bit_mm[11:6];
            assign mm_l1[2]        = |bit_mm[17:12];
            assign mm_l1[3]        = |bit_mm[23:18];
            assign mm_l1[4]        = |bit_mm[29:24];
            assign mm_l1[5]        = |bit_mm[35:30];
            assign mm_l1[6]        = |bit_mm[41:36];
            assign mm_l1[7]        = |bit_mm[47:42];
            assign mm_l1[8]        = |bit_mm[53:48];
            assign mm_l1[9]        = |bit_mm[59:54];
            assign mm_l1[10]       = |bit_mm[63:60];

            assign mm_l2[0]        = |mm_l1[5:0];
            assign mm_l2[1]        = |mm_l1[10:6];
            assign target_mismatch = |mm_l2;
        end
        else begin : g_mm_32
            // 32 -> 6 -> 1 OR-reduction tree
            logic [5:0] mm_l1;

            assign mm_l1[0]        = |bit_mm[5:0];
            assign mm_l1[1]        = |bit_mm[11:6];
            assign mm_l1[2]        = |bit_mm[17:12];
            assign mm_l1[3]        = |bit_mm[23:18];
            assign mm_l1[4]        = |bit_mm[29:24];
            assign mm_l1[5]        = |bit_mm[31:30];

            assign target_mismatch = |mm_l1;
        end
    endgenerate

    assign dir_mismatch = (taken != i_pred_taken);
    assign mispred      = i_valid && is_bru_op && (dir_mismatch || (taken && target_mismatch));

    // -------------------------------------------------------------------------
    // Outputs
    // -------------------------------------------------------------------------
    assign o_taken           = taken;
    assign o_target_pc       = target_pc;
    assign o_link_pc         = link_pc;
    assign o_mispred         = mispred;
    assign o_redirect_pc     = taken ? target_pc : link_pc;

    assign o_btb_upd_valid   = i_valid && is_bru_op;
    assign o_btb_upd_pc      = i_pc;
    assign o_btb_upd_taken   = taken;
    assign o_btb_upd_target  = target_pc;
    assign o_btb_upd_is_cond = is_cond;
    assign o_btb_upd_is_jal  = is_jal;
    assign o_btb_upd_is_jalr = is_jalr;
    assign o_btb_upd_mispred = mispred;

endmodule

`default_nettype wire
