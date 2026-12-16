`default_nettype none

// ============================================================================
// Module: p8_ex1_alu
// Description: Parameterized RV64I/RV32I ALU for the 8-stage A520 EX1
//              execution cluster.
//              Supports ADD/SUB/SLL/SLT/SLTU/XOR/SRL/SRA/OR/AND/LUI/AUIPC and
//              RV64 *W (ADDW/SUBW/SLLW/SRLW/SRAW) operations when P_XLEN == 64.
//              Uses a 2-bit-base Radix-3 parallel-prefix adder/subtractor and
//              Radix-4 (4:1 mux) barrel shifters to keep 6-LUT depth <= 12.
//
//              Operand convention:
//              - ALU_AUIPC: i_op_a = pc, i_op_b = imm (computes i_op_a + i_op_b)
//              - ALU_LUI:   i_op_b = imm (passes i_op_b directly)
// ============================================================================
module p8_ex1_alu #(
    parameter int P_XLEN          = p8_pkg::p_xlen,
    parameter int P_ENABLE_ZBA    = p8_pkg::p_enable_zba,
    parameter int P_ENABLE_ZBB    = p8_pkg::p_enable_zbb,
    parameter int P_ENABLE_ZBS    = p8_pkg::p_enable_zbs,
    parameter int P_ENABLE_ZICOND = p8_pkg::p_enable_zicond
) (
    input  wire logic [3:0]        i_alu_op,
    input  wire logic [4:0]        i_z_op,
    input  wire logic              i_is_word_op,
    input  wire logic [P_XLEN-1:0] i_op_a,
    input  wire logic [P_XLEN-1:0] i_op_b,
    output logic [P_XLEN-1:0] o_result
);

    localparam int p_w       = P_XLEN;
    localparam int p_pairs   = p_w / 2;
    localparam int p_shamt_w = (P_XLEN == 64) ? 6 : 5;

    // -------------------------------------------------------------------------
    // Shared P_XLEN-bit Radix-3 parallel-prefix adder / subtractor
    // -------------------------------------------------------------------------
    logic                do_sub;
    logic [p_w-1:0]      b_eff;
    logic [p_w-1:0]      p_bit;
    logic [p_w-1:0]      g_bit;

    logic [p_pairs-1:0]  g0;
    logic [p_pairs-1:0]  p0;
    logic [p_pairs-1:0]  g1;
    logic [p_pairs-1:0]  p1;
    logic [2:0]          unused_p1_lo;
    assign unused_p1_lo = p1[2:0];
    logic [p_pairs-1:0]  g2;
    logic [p_pairs-1:9]  p2;
    logic [p_pairs-1:0]  g3;
    logic [p_pairs-1:0]  g4;

    logic [p_pairs-1:0]  c_even;
    logic [p_pairs-1:0]  c_odd;
    logic [p_w-1:0]      add_sum;
    logic                add_cout;
    logic                slt_bit;
    logic                sltu_bit;

    assign do_sub =
           (i_alu_op == p8_pkg::ALU_SUB)
        || (i_alu_op == p8_pkg::ALU_SLT)
        || (i_alu_op == p8_pkg::ALU_SLTU);

    assign b_eff = do_sub ? (~i_op_b) : i_op_b;
    assign p_bit = i_op_a ^ b_eff;
    assign g_bit = i_op_a & b_eff;

    // Level 0: 2-bit pair generate/propagate (carry-in absorbed into pair 0)
    assign g0[0] = g_bit[1] | (p_bit[1] & g_bit[0]) | (p_bit[1] & p_bit[0] & do_sub);
    assign p0[0] = 1'b0;

    genvar k;
    generate
        for (k = 1; k < p_pairs; k = k + 1) begin : g_pair_gp
            assign g0[k] = g_bit[2 * k + 1] | (p_bit[2 * k + 1] & g_bit[2 * k]);
            assign p0[k] = p_bit[2 * k + 1] & p_bit[2 * k];
        end

        // Prefix stage 1: stride 1 (Radix-3)
        for (k = 0; k < p_pairs; k = k + 1) begin : g_pfx1
            if (k == 0) begin : g_s1_0
                assign g1[k] = g0[k];
                assign p1[k] = p0[k];
            end
            else if (k == 1) begin : g_s1_1
                assign g1[k] = g0[k] | (p0[k] & g0[k - 1]);
                assign p1[k] = p0[k] & p0[k - 1];
            end
            else begin : g_s1_n
                assign g1[k] = g0[k] | (p0[k] & g0[k - 1]) | (p0[k] & p0[k - 1] & g0[k - 2]);
                assign p1[k] = p0[k] & p0[k - 1] & p0[k - 2];
            end
        end

        // Prefix stage 2: stride 3 (Radix-3)
        for (k = 0; k < p_pairs; k = k + 1) begin : g_pfx2
            if (k < 3) begin : g_s2_lo
                assign g2[k] = g1[k];
            end
            else if (k < 6) begin : g_s2_mid
                assign g2[k] = g1[k] | (p1[k] & g1[k - 3]);
            end
            else begin : g_s2_hi
                assign g2[k] = g1[k] | (p1[k] & g1[k - 3]) | (p1[k] & p1[k - 3] & g1[k - 6]);
            end

            if (k >= 9) begin : g_s2_p
                assign p2[k] = p1[k] & p1[k - 3] & p1[k - 6];
            end
        end

        // Prefix stage 3: stride 9 (Radix-3)
        for (k = 0; k < p_pairs; k = k + 1) begin : g_pfx3
            if (k < 9) begin : g_s3_lo
                assign g3[k] = g2[k];
            end
            else if (k < 18) begin : g_s3_mid
                assign g3[k] = g2[k] | (p2[k] & g2[k - 9]);
            end
            else begin : g_s3_hi
                assign g3[k] = g2[k] | (p2[k] & g2[k - 9]) | (p2[k] & p2[k - 9] & g2[k - 18]);
            end
        end

        // Prefix stage 4: stride 27 (needed only when p_pairs > 27, i.e., RV64)
        if (p_pairs > 27) begin : g_pfx4_wide
            logic [p_pairs-1:27] p3;

            for (k = 27; k < p_pairs; k = k + 1) begin : g_s3_p
                assign p3[k] = p2[k] & p2[k - 9] & p2[k - 18];
            end

            for (k = 0; k < p_pairs; k = k + 1) begin : g_pfx4
                if (k < 27) begin : g_s4_lo
                    assign g4[k] = g3[k];
                end
                else begin : g_s4_hi
                    assign g4[k] = g3[k] | (p3[k] & g3[k - 27]);
                end
            end
        end
        else begin : g_pfx4_narrow
            assign g4 = g3;
        end

        // Final sum bits
        for (k = 0; k < p_pairs; k = k + 1) begin : g_sum
            if (k == 0) begin : g_c0
                assign c_even[0] = do_sub;
            end
            else begin : g_cn
                assign c_even[k] = g4[k - 1];
            end
            assign c_odd[k]           = g_bit[2 * k] | (p_bit[2 * k] & c_even[k]);
            assign add_sum[2 * k]     = p_bit[2 * k]     ^ c_even[k];
            assign add_sum[2 * k + 1] = p_bit[2 * k + 1] ^ c_odd[k];
        end
    endgenerate

    assign add_cout = g4[p_pairs - 1];
    assign slt_bit  = (i_op_a[p_w - 1] != i_op_b[p_w - 1]) ? i_op_a[p_w - 1] : add_sum[p_w - 1];
    assign sltu_bit = ~add_cout;

    // -------------------------------------------------------------------------
    // LUT6-optimized Radix-4 (4:1 mux) Barrel Shifters
    // -------------------------------------------------------------------------
    logic [p_shamt_w-1:0] shamt;
    logic                 is_sra;
    logic                 rshift_fill;
    logic [p_w-1:0]       rshift_in;

    logic [p_w-1:0]       sll_s0;
    logic [p_w-1:0]       sll_s1;
    logic [p_w-1:0]       sll_res;

    logic [p_w-1:0]       sr_s0;
    logic [p_w-1:0]       sr_s1;
    logic [p_w-1:0]       sr_res;

    assign is_sra = (i_alu_op == p8_pkg::ALU_SRA);

    generate
        if (P_XLEN == 64) begin : g_sh_prep_64
            assign shamt       = i_is_word_op ? {1'b0, i_op_b[4:0]} : i_op_b[5:0];
            assign rshift_fill = is_sra ? (i_is_word_op ? i_op_a[31] : i_op_a[p_w - 1]) : 1'b0;
            assign rshift_in   = i_is_word_op ? {{32{rshift_fill}}, i_op_a[31:0]} : i_op_a;
        end
        else begin : g_sh_prep_32
            assign shamt       = i_op_b[4:0];
            assign rshift_fill = is_sra ? i_op_a[p_w - 1] : 1'b0;
            assign rshift_in   = i_op_a;
        end
    endgenerate

    // Left barrel shifter: stages 0 and 1 (bits [1:0] and [3:2])
    always_comb begin
        sll_s0 = i_op_a;
        case (shamt[1:0])
            2'd0: sll_s0 = i_op_a;
            2'd1: sll_s0 = {i_op_a[p_w - 2:0], 1'b0};
            2'd2: sll_s0 = {i_op_a[p_w - 3:0], 2'b0};
            2'd3: sll_s0 = {i_op_a[p_w - 4:0], 3'b0};
        endcase
    end

    always_comb begin
        sll_s1 = sll_s0;
        case (shamt[3:2])
            2'd0: sll_s1 = sll_s0;
            2'd1: sll_s1 = {sll_s0[p_w - 5:0],  4'b0};
            2'd2: sll_s1 = {sll_s0[p_w - 9:0],  8'b0};
            2'd3: sll_s1 = {sll_s0[p_w - 13:0], 12'b0};
        endcase
    end

    // Right barrel shifter: stages 0 and 1 (bits [1:0] and [3:2])
    always_comb begin
        sr_s0 = rshift_in;
        case (shamt[1:0])
            2'd0: sr_s0 = rshift_in;
            2'd1: sr_s0 = {{1{rshift_fill}}, rshift_in[p_w - 1:1]};
            2'd2: sr_s0 = {{2{rshift_fill}}, rshift_in[p_w - 1:2]};
            2'd3: sr_s0 = {{3{rshift_fill}}, rshift_in[p_w - 1:3]};
        endcase
    end

    always_comb begin
        sr_s1 = sr_s0;
        case (shamt[3:2])
            2'd0: sr_s1 = sr_s0;
            2'd1: sr_s1 = {{4{rshift_fill}},  sr_s0[p_w - 1:4]};
            2'd2: sr_s1 = {{8{rshift_fill}},  sr_s0[p_w - 1:8]};
            2'd3: sr_s1 = {{12{rshift_fill}}, sr_s0[p_w - 1:12]};
        endcase
    end

    // Final barrel shifter stage (4:1 mux for RV64 [5:4], 2:1 mux for RV32 [4])
    generate
        if (P_XLEN == 64) begin : g_sh_s2_64
            always_comb begin
                sll_res = sll_s1;
                case (shamt[5:4])
                    2'd0: sll_res = sll_s1;
                    2'd1: sll_res = {sll_s1[p_w - 17:0], 16'b0};
                    2'd2: sll_res = {sll_s1[p_w - 33:0], 32'b0};
                    2'd3: sll_res = {sll_s1[p_w - 49:0], 48'b0};
                endcase
            end

            always_comb begin
                sr_res = sr_s1;
                case (shamt[5:4])
                    2'd0: sr_res = sr_s1;
                    2'd1: sr_res = {{16{rshift_fill}}, sr_s1[p_w - 1:16]};
                    2'd2: sr_res = {{32{rshift_fill}}, sr_s1[p_w - 1:32]};
                    2'd3: sr_res = {{48{rshift_fill}}, sr_s1[p_w - 1:48]};
                endcase
            end
        end
        else begin : g_sh_s2_32
            assign sll_res = shamt[4] ? {sll_s1[p_w - 17:0], 16'b0} : sll_s1;
            assign sr_res  = shamt[4] ? {{16{rshift_fill}}, sr_s1[p_w - 1:16]} : sr_s1;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Bitwise Logic + LUI + Result Selection + RV64 *W Sign-Extension
    // -------------------------------------------------------------------------
    logic [p_w-1:0] logic_res;
    logic [p_w-1:0] raw_res;

    always_comb begin
        logic_res = i_op_b;

        case (i_alu_op)
            p8_pkg::ALU_XOR: logic_res = i_op_a ^ i_op_b;
            p8_pkg::ALU_OR:  logic_res = i_op_a | i_op_b;
            p8_pkg::ALU_AND: logic_res = i_op_a & i_op_b;
            p8_pkg::ALU_LUI: logic_res = i_op_b;
            default:         logic_res = i_op_b;
        endcase
    end

    always_comb begin
        raw_res = add_sum;

        case (i_alu_op)
            p8_pkg::ALU_ADD,
            p8_pkg::ALU_SUB,
            p8_pkg::ALU_AUIPC: raw_res = add_sum;
            p8_pkg::ALU_SLL:   raw_res = sll_res;
            p8_pkg::ALU_SRL,
            p8_pkg::ALU_SRA:   raw_res = sr_res;
            p8_pkg::ALU_SLT:   raw_res = {{(p_w - 1){1'b0}}, slt_bit};
            p8_pkg::ALU_SLTU:  raw_res = {{(p_w - 1){1'b0}}, sltu_bit};
            p8_pkg::ALU_XOR,
            p8_pkg::ALU_OR,
            p8_pkg::ALU_AND,
            p8_pkg::ALU_LUI:   raw_res = logic_res;
            default:           raw_res = add_sum;
        endcase
    end

    logic [p_w-1:0] base_res;
    generate
        if (P_XLEN == 64) begin : g_res_64
            assign base_res = i_is_word_op ? {{32{raw_res[31]}}, raw_res[31:0]} : raw_res;
        end
        else begin : g_res_32
            logic unused_is_word_op;
            assign unused_is_word_op = i_is_word_op;
            assign base_res          = raw_res;
        end

        if ((P_ENABLE_ZBA != 0) || (P_ENABLE_ZBB != 0)
         || (P_ENABLE_ZBS != 0) || (P_ENABLE_ZICOND != 0)) begin : g_bitmanip
            logic [p_w-1:0] z_res;
            p8_bitmanip_unit #(
                .P_XLEN          (P_XLEN),
                .P_ENABLE_ZBA    (P_ENABLE_ZBA),
                .P_ENABLE_ZBB    (P_ENABLE_ZBB),
                .P_ENABLE_ZBS    (P_ENABLE_ZBS),
                .P_ENABLE_ZICOND (P_ENABLE_ZICOND)
            ) u_bitmanip (
                .i_op1     (i_op_a),
                .i_op2     (i_op_b),
                .i_z_op    (i_z_op),
                .i_is_word (i_is_word_op),
                .o_result  (z_res)
            );
            assign o_result = (i_alu_op == p8_pkg::ALU_ZEXT) ? z_res : base_res;
        end
        else begin : g_no_bitmanip
            logic [4:0] unused_z_op;
            assign unused_z_op = i_z_op;
            assign o_result    = base_res;
        end
    endgenerate

endmodule

`default_nettype wire
