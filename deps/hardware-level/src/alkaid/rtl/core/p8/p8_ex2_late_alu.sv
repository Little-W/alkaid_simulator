`default_nettype none

// ============================================================================
// Module: p8_ex2_late_alu
// Description: Standalone Cortex-A520 / VeeR EH2 lightweight Late-ALU +
//              Late-BRU execution unit aligned with MEM2 L1D load data return.
//              Allows a load-dependent integer ALU op (ADD/SUB/AND/OR/XOR/SLT/
//              SLTU, 64-bit or 32-bit *W sign-extended when P_XLEN == 64) or
//              conditional branch (BEQ/BNE/BLT/BGE/BLTU/BGEU) to execute on
//              the exact cycle load data arrives from LD0/LD1 without a
//              load-use stall bubble.
//
//              Timing & Structure:
//              - 3:1 operand bypass muxes (LD0 > LD1 > pre-read operand)
//              - Parallel P_XLEN-bit 2-bit-pair Radix-2 Kogge-Stone Adder
//                (A + B) and Subtractor (A + ~B + 1) to eliminate high-fanout
//                do_sub from the adder input critical path.
//              - Subtractor shares prefix propagate (sub_p5[p_pairs-1]) for
//                zero-extra-delay equality comparison (BEQ/BNE), carry-out for
//                SLTU/BLTU, and MSB sign for SLT/BLT.
//              - Registered WB, wakeup, and Late-BRU resolution outputs.
//              - Target: < 1,500 ps @N45, < 4,000 um2, SCC = 0.
// ============================================================================
module p8_ex2_late_alu #(
    parameter int P_XLEN  = p8_pkg::p_xlen,
    parameter int p_tag_w = p8_pkg::p_tag_w
) (
    input  wire logic                clk,
    input  wire logic                rst_n,

    input  wire logic                i_flush,
    input  wire logic                i_valid,
    input  wire logic                i_cancel,

    input  wire logic [p_tag_w-1:0]  i_tag,
    input  wire logic [4:0]          i_rd,
    input  wire logic                i_rd_we,
    input  wire logic [3:0]          i_op,
    input  wire logic                i_is_word_op,

    input  wire logic [P_XLEN-1:0]   i_op_a,
    input  wire logic [P_XLEN-1:0]   i_op_b,
    input  wire logic                i_use_ld0_a,
    input  wire logic                i_use_ld0_b,
    input  wire logic                i_use_ld1_a,
    input  wire logic                i_use_ld1_b,
    input  wire logic [P_XLEN-1:0]   i_ld0_data,
    input  wire logic [P_XLEN-1:0]   i_ld1_data,

    // Optional Late-BRU sideband for load-dependent conditional branches
    // (tie i_is_branch=0, i_bru_op=0, i_pred_taken=0 when used as ALU-only)
    input  wire logic                i_is_branch,
    input  wire logic [3:0]          i_bru_op,
    input  wire logic                i_pred_taken,

    output p8_pkg::wb_pkt_t     o_wb,
    output p8_pkg::wakeup_pkt_t o_wakeup,

    output logic                o_br_valid,
    output logic                o_br_taken,
    output logic                o_br_mispred
);

    localparam int          p_xlen     = P_XLEN;
    localparam int          p_pairs    = p_xlen / 2;
    localparam logic [4:0]  p_reg_zero = 5'd0;

    // ------------------------------------------------------------------------
    // Operand bypass muxes (LD0 > LD1 > pre-read operand)
    // ------------------------------------------------------------------------
    logic [p_xlen-1:0] op_a_eff;
    logic [p_xlen-1:0] op_b_eff;

    assign op_a_eff =
        i_use_ld0_a ? i_ld0_data :
        i_use_ld1_a ? i_ld1_data :
                      i_op_a;

    assign op_b_eff =
        i_use_ld0_b ? i_ld0_data :
        i_use_ld1_b ? i_ld1_data :
                      i_op_b;

    // ------------------------------------------------------------------------
    // Parallel P_XLEN-bit Kogge-Stone Adder: add_sum = op_a_eff + op_b_eff
    // ------------------------------------------------------------------------
    logic [p_xlen-1:0]  add_p_bit;
    logic [p_xlen-1:0]  add_g_bit;
    logic [p_pairs-1:0] add_g0;
    logic [p_pairs-1:1] add_p0;
    logic [p_pairs-1:0] add_g1;
    logic [p_pairs-1:2] add_p1;
    logic [p_pairs-1:0] add_g2;
    logic [p_pairs-1:4] add_p2;
    logic [p_pairs-1:0] add_g3;
    logic [p_pairs-1:8] add_p3;
    logic [p_pairs-1:0] add_g4;
    logic [p_pairs-1:0] add_g5;
    logic [p_pairs-1:0] add_c_even;
    logic [p_pairs-1:0] add_c_odd;
    logic [p_xlen-1:0]  add_sum;
    logic               unused_add_cout;

    assign add_p_bit = op_a_eff ^ op_b_eff;
    assign add_g_bit = op_a_eff & op_b_eff;

    // ------------------------------------------------------------------------
    // Parallel P_XLEN-bit Kogge-Stone Subtractor: sub_sum = op_a_eff + ~op_b_eff + 1
    // Also provides:
    //   - cmp_eq   = &(op_a_eff ^ ~op_b_eff) = sub_p5[p_pairs-1]
    //   - sltu_bit = ~sub_cout
    //   - slt_bit  = (a[MSB] != b[MSB]) ? a[MSB] : sub_sum[MSB]
    // ------------------------------------------------------------------------
    logic [p_xlen-1:0]  sub_b_inv;
    logic [p_xlen-1:0]  sub_p_bit;
    logic [p_xlen-1:0]  sub_g_bit;
    logic [p_pairs-1:0] sub_g0, sub_p0;
    logic [p_pairs-1:0] sub_g1, sub_p1;
    logic [p_pairs-1:0] sub_g2, sub_p2;
    logic [p_pairs-1:0] sub_g3, sub_p3;
    logic [p_pairs-1:0] sub_g4, sub_p4;
    logic [p_pairs-1:0] sub_g5, sub_p5;
    logic [p_pairs-1:0] sub_c_even;
    logic [p_pairs-1:0] sub_c_odd;
    logic [p_xlen-1:0]  sub_sum;
    logic               sub_cout;
    logic               cmp_eq;
    logic               slt_bit;
    logic               sltu_bit;

    assign sub_b_inv = ~op_b_eff;
    assign sub_p_bit = op_a_eff ^ sub_b_inv;
    assign sub_g_bit = op_a_eff & sub_b_inv;

    genvar k;
    generate
        // Level 0: 2-bit pair generate / propagate
        for (k = 0; k < p_pairs; k = k + 1) begin : g_pair_gp
            assign add_g0[k] = add_g_bit[2 * k + 1] | (add_p_bit[2 * k + 1] & add_g_bit[2 * k]);
            if (k >= 1) begin : g_s0_add_p
                assign add_p0[k] = add_p_bit[2 * k + 1] & add_p_bit[2 * k];
            end

            assign sub_g0[k] = sub_g_bit[2 * k + 1] | (sub_p_bit[2 * k + 1] & sub_g_bit[2 * k]);
            assign sub_p0[k] = sub_p_bit[2 * k + 1] & sub_p_bit[2 * k];
        end

        // Prefix stage 1: stride 1
        for (k = 0; k < p_pairs; k = k + 1) begin : g_pfx1
            if (k < 1) begin : g_s1_lo
                assign add_g1[k] = add_g0[k];
                assign sub_g1[k] = sub_g0[k];
                assign sub_p1[k] = sub_p0[k];
            end
            else begin : g_s1_hi
                assign add_g1[k] = add_g0[k] | (add_p0[k] & add_g0[k - 1]);
                assign sub_g1[k] = sub_g0[k] | (sub_p0[k] & sub_g0[k - 1]);
                assign sub_p1[k] = sub_p0[k] & sub_p0[k - 1];
            end

            if (k >= 2) begin : g_s1_add_p
                assign add_p1[k] = add_p0[k] & add_p0[k - 1];
            end
        end

        // Prefix stage 2: stride 2
        for (k = 0; k < p_pairs; k = k + 1) begin : g_pfx2
            if (k < 2) begin : g_s2_lo
                assign add_g2[k] = add_g1[k];
                assign sub_g2[k] = sub_g1[k];
                assign sub_p2[k] = sub_p1[k];
            end
            else begin : g_s2_hi
                assign add_g2[k] = add_g1[k] | (add_p1[k] & add_g1[k - 2]);
                assign sub_g2[k] = sub_g1[k] | (sub_p1[k] & sub_g1[k - 2]);
                assign sub_p2[k] = sub_p1[k] & sub_p1[k - 2];
            end

            if (k >= 4) begin : g_s2_add_p
                assign add_p2[k] = add_p1[k] & add_p1[k - 2];
            end
        end

        // Prefix stage 3: stride 4
        for (k = 0; k < p_pairs; k = k + 1) begin : g_pfx3
            if (k < 4) begin : g_s3_lo
                assign add_g3[k] = add_g2[k];
                assign sub_g3[k] = sub_g2[k];
                assign sub_p3[k] = sub_p2[k];
            end
            else begin : g_s3_hi
                assign add_g3[k] = add_g2[k] | (add_p2[k] & add_g2[k - 4]);
                assign sub_g3[k] = sub_g2[k] | (sub_p2[k] & sub_g2[k - 4]);
                assign sub_p3[k] = sub_p2[k] & sub_p2[k - 4];
            end

            if (k >= 8) begin : g_s3_add_p
                assign add_p3[k] = add_p2[k] & add_p2[k - 4];
            end
        end

        // Prefix stage 4: stride 8
        for (k = 0; k < p_pairs; k = k + 1) begin : g_pfx4
            if (k < 8) begin : g_s4_lo
                assign add_g4[k] = add_g3[k];
                assign sub_g4[k] = sub_g3[k];
                assign sub_p4[k] = sub_p3[k];
            end
            else begin : g_s4_hi
                assign add_g4[k] = add_g3[k] | (add_p3[k] & add_g3[k - 8]);
                assign sub_g4[k] = sub_g3[k] | (sub_p3[k] & sub_g3[k - 8]);
                assign sub_p4[k] = sub_p3[k] & sub_p3[k - 8];
            end
        end

        // Prefix stage 5: stride 16 (needed only when p_pairs > 16, i.e., RV64)
        if (p_pairs > 16) begin : g_pfx5_wide
            logic [p_pairs-1:16] add_p4;

            for (k = 16; k < p_pairs; k = k + 1) begin : g_s4_add_p
                assign add_p4[k] = add_p3[k] & add_p3[k - 8];
            end

            for (k = 0; k < p_pairs; k = k + 1) begin : g_pfx5
                if (k < 16) begin : g_s5_lo
                    assign add_g5[k] = add_g4[k];
                    assign sub_g5[k] = sub_g4[k];
                    assign sub_p5[k] = sub_p4[k];
                end
                else begin : g_s5_hi
                    assign add_g5[k] = add_g4[k] | (add_p4[k] & add_g4[k - 16]);
                    assign sub_g5[k] = sub_g4[k] | (sub_p4[k] & sub_g4[k - 16]);
                    assign sub_p5[k] = sub_p4[k] & sub_p4[k - 16];
                end
            end
        end
        else begin : g_pfx5_narrow
            assign add_g5 = add_g4;
            assign sub_g5 = sub_g4;
            assign sub_p5 = sub_p4;
        end

        // Final carry & sum reconstruction
        for (k = 0; k < p_pairs; k = k + 1) begin : g_sum
            if (k == 0) begin : g_c0
                assign add_c_even[0] = 1'b0;
                assign sub_c_even[0] = 1'b1;
            end
            else begin : g_cn
                assign add_c_even[k] = add_g5[k - 1];
                assign sub_c_even[k] = sub_g5[k - 1] | sub_p5[k - 1];
            end

            assign add_c_odd[k]       = add_g_bit[2 * k] | (add_p_bit[2 * k] & add_c_even[k]);
            assign add_sum[2 * k]     = add_p_bit[2 * k]     ^ add_c_even[k];
            assign add_sum[2 * k + 1] = add_p_bit[2 * k + 1] ^ add_c_odd[k];

            assign sub_c_odd[k]       = sub_g_bit[2 * k] | (sub_p_bit[2 * k] & sub_c_even[k]);
            assign sub_sum[2 * k]     = sub_p_bit[2 * k]     ^ sub_c_even[k];
            assign sub_sum[2 * k + 1] = sub_p_bit[2 * k + 1] ^ sub_c_odd[k];
        end
    endgenerate

    assign unused_add_cout = add_g5[p_pairs - 1];
    assign sub_cout        = sub_g5[p_pairs - 1] | sub_p5[p_pairs - 1];
    assign cmp_eq          = sub_p5[p_pairs - 1];
    assign slt_bit         = (op_a_eff[p_xlen - 1] != op_b_eff[p_xlen - 1])
                             ? op_a_eff[p_xlen - 1]
                             : sub_sum[p_xlen - 1];
    assign sltu_bit        = ~sub_cout;

    // ------------------------------------------------------------------------
    // Bitwise logic + ALU result selection + RV64 *W sign-extension
    // Only ADDW/SUBW set i_is_word_op; sign31 comes from bit 31 (4-level prefix).
    // ------------------------------------------------------------------------
    logic [p_xlen-1:0] logic_res;
    logic [p_xlen-1:0] raw_res;
    logic [p_xlen-1:0] alu_res;

    always_comb begin
        logic_res = add_p_bit;

        case (i_op)
            p8_pkg::ALU_XOR: logic_res = add_p_bit;
            p8_pkg::ALU_OR:  logic_res = op_a_eff | op_b_eff;
            p8_pkg::ALU_AND: logic_res = add_g_bit;
            default:         logic_res = add_p_bit;
        endcase
    end

    always_comb begin
        raw_res = add_sum;

        case (i_op)
            p8_pkg::ALU_ADD:  raw_res = add_sum;
            p8_pkg::ALU_SUB:  raw_res = sub_sum;
            p8_pkg::ALU_SLT:  raw_res = {{(p_xlen - 1){1'b0}}, slt_bit};
            p8_pkg::ALU_SLTU: raw_res = {{(p_xlen - 1){1'b0}}, sltu_bit};
            p8_pkg::ALU_XOR,
            p8_pkg::ALU_OR,
            p8_pkg::ALU_AND:  raw_res = logic_res;
            default:          raw_res = add_sum;
        endcase
    end

    generate
        if (P_XLEN == 64) begin : g_res_64
            logic word_sign31;
            assign word_sign31 = (i_op == p8_pkg::ALU_SUB) ? sub_sum[31] : add_sum[31];
            assign alu_res     = i_is_word_op ? {{32{word_sign31}}, raw_res[31:0]} : raw_res;
        end
        else begin : g_res_32
            logic unused_is_word_op;
            assign unused_is_word_op = i_is_word_op;
            assign alu_res           = raw_res;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Late-BRU conditional branch resolution (BEQ/BNE/BLT/BGE/BLTU/BGEU)
    // ------------------------------------------------------------------------
    logic br_taken_comb;

    always_comb begin
        br_taken_comb = 1'b0;

        case (i_bru_op)
            p8_pkg::BR_BEQ:  br_taken_comb = cmp_eq;
            p8_pkg::BR_BNE:  br_taken_comb = ~cmp_eq;
            p8_pkg::BR_BLT:  br_taken_comb = slt_bit;
            p8_pkg::BR_BGE:  br_taken_comb = ~slt_bit;
            p8_pkg::BR_BLTU: br_taken_comb = sltu_bit;
            p8_pkg::BR_BGEU: br_taken_comb = ~sltu_bit;
            default:         br_taken_comb = 1'b0;
        endcase
    end

    // ------------------------------------------------------------------------
    // Stage control & registered outputs
    // ------------------------------------------------------------------------
    logic fire_any;
    logic fire_alu;
    logic fire_br;
    logic rd_we_eff;

    assign fire_any  = i_valid && (!i_flush) && (!i_cancel);
    assign fire_alu  = fire_any && (!i_is_branch);
    assign fire_br   = fire_any && i_is_branch;
    assign rd_we_eff = fire_alu && i_rd_we && (i_rd != p_reg_zero);

    logic                wb_valid_q;
    logic                wk_valid_q;
    logic                rd_we_q;
    logic [p_tag_w-1:0]  tag_q;
    logic [4:0]          rd_q;
    logic [p_xlen-1:0]   data_q;
    logic                br_valid_q;
    logic                br_taken_q;
    logic                br_mispred_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_valid_q   <= 1'b0;
            wk_valid_q   <= 1'b0;
            rd_we_q      <= 1'b0;
            br_valid_q   <= 1'b0;
            br_taken_q   <= 1'b0;
            br_mispred_q <= 1'b0;
        end
        else begin
            wb_valid_q   <= fire_any;
            wk_valid_q   <= rd_we_eff;
            rd_we_q      <= rd_we_eff;
            br_valid_q   <= fire_br;
            br_taken_q   <= fire_br && br_taken_comb;
            br_mispred_q <= fire_br && (br_taken_comb ^ i_pred_taken);
        end
    end

    always_ff @(posedge clk) begin
        if (fire_any) begin
            tag_q  <= i_tag;
            rd_q   <= i_rd;
            data_q <= alu_res;
        end
    end

    // ------------------------------------------------------------------------
    // Output packet packing
    // ------------------------------------------------------------------------
    assign o_wb.valid     = wb_valid_q;
    assign o_wb.tag       = tag_q;
    assign o_wb.rd        = rd_q;
    assign o_wb.rd_we     = rd_we_q;
    assign o_wb.exc_valid = 1'b0;
    assign o_wb.exc_cause = 4'd0;
    assign o_wb.tval      = {p8_pkg::p_xlen{1'b0}};

    assign o_wakeup.valid = wk_valid_q;
    assign o_wakeup.tag   = tag_q;
    assign o_wakeup.rd    = rd_q;

    generate
        if (P_XLEN == p8_pkg::p_xlen) begin : g_pkt_data_match
            assign o_wb.data     = data_q;
            assign o_wakeup.data = data_q;
        end
        else begin : g_pkt_data_ext
            assign o_wb.data     = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, data_q};
            assign o_wakeup.data = {{(p8_pkg::p_xlen - P_XLEN){1'b0}}, data_q};
        end
    endgenerate

    assign o_br_valid     = br_valid_q;
    assign o_br_taken     = br_taken_q;
    assign o_br_mispred   = br_mispred_q;

endmodule

`default_nettype wire
