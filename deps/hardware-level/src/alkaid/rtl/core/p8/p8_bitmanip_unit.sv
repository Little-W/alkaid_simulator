`default_nettype none

// ============================================================================
// Module: p8_bitmanip_unit
// Description:
//   Self-contained, parameter-gated RISC-V Z-extension combinational execution
//   unit for the P8 core, supporting Zba, Zbb, Zbs, and Zicond on both RV64
//   (P_XLEN = 64) and RV32 (P_XLEN = 32).
//
//   Shared i_z_op[4:0] encoding (matches p8_zext_dec.sv):
//     Zba    (0..4)  : 0=ADD_UW, 1=SH1ADD(.UW), 2=SH2ADD(.UW), 3=SH3ADD(.UW), 4=SLLI_UW
//     Zbb    (5..21) : 5=ANDN, 6=ORN, 7=XNOR, 8=CLZ(W), 9=CTZ(W), 10=CPOP(W),
//                      11=MAX, 12=MAXU, 13=MIN, 14=MINU, 15=SEXT_B, 16=SEXT_H,
//                      17=ZEXT_H, 18=ROL(W), 19=ROR(W), 20=ORC_B, 21=REV8
//     Zbs    (22..25): 22=BCLR, 23=BEXT, 24=BINV, 25=BSET
//     Zicond (26..27): 26=CZERO_EQZ, 27=CZERO_NEZ
// ============================================================================
module p8_bitmanip_unit #(
    parameter int P_XLEN          = 64,
    parameter int P_ENABLE_ZBA    = 1,
    parameter int P_ENABLE_ZBB    = 1,
    parameter int P_ENABLE_ZBS    = 1,
    parameter int P_ENABLE_ZICOND = 1
) (
    input  wire logic [P_XLEN-1:0] i_op1,
    input  wire logic [P_XLEN-1:0] i_op2,
    input  wire logic [4:0]        i_z_op,
    input  wire logic              i_is_word,
    output logic [P_XLEN-1:0] o_result
);

    // ------------------------------------------------------------------------
    // Local parameters and shared opcode encodings
    // ------------------------------------------------------------------------
    localparam int P_SHAMT_W = (P_XLEN == 64) ? 6 : 5;

    // Zba (0..4)
    localparam logic [4:0] P_OP_ADD_UW    = 5'd0;
    localparam logic [4:0] P_OP_SH1ADD    = 5'd1;
    localparam logic [4:0] P_OP_SH2ADD    = 5'd2;
    localparam logic [4:0] P_OP_SH3ADD    = 5'd3;
    localparam logic [4:0] P_OP_SLLI_UW   = 5'd4;

    // Zbb (5..21)
    localparam logic [4:0] P_OP_ANDN      = 5'd5;
    localparam logic [4:0] P_OP_ORN       = 5'd6;
    localparam logic [4:0] P_OP_XNOR      = 5'd7;
    localparam logic [4:0] P_OP_CLZ       = 5'd8;
    localparam logic [4:0] P_OP_CTZ       = 5'd9;
    localparam logic [4:0] P_OP_CPOP      = 5'd10;
    localparam logic [4:0] P_OP_MAX       = 5'd11;
    localparam logic [4:0] P_OP_MAXU      = 5'd12;
    localparam logic [4:0] P_OP_MIN       = 5'd13;
    localparam logic [4:0] P_OP_MINU      = 5'd14;
    localparam logic [4:0] P_OP_SEXT_B    = 5'd15;
    localparam logic [4:0] P_OP_SEXT_H    = 5'd16;
    localparam logic [4:0] P_OP_ZEXT_H    = 5'd17;
    localparam logic [4:0] P_OP_ROL       = 5'd18;
    localparam logic [4:0] P_OP_ROR       = 5'd19;
    localparam logic [4:0] P_OP_ORC_B     = 5'd20;
    localparam logic [4:0] P_OP_REV8      = 5'd21;

    // Zbs (22..25)
    localparam logic [4:0] P_OP_BCLR      = 5'd22;
    localparam logic [4:0] P_OP_BEXT      = 5'd23;
    localparam logic [4:0] P_OP_BINV      = 5'd24;
    localparam logic [4:0] P_OP_BSET      = 5'd25;

    // Zicond (26..27)
    localparam logic [4:0] P_OP_CZERO_EQZ = 5'd26;
    localparam logic [4:0] P_OP_CZERO_NEZ = 5'd27;

    // ------------------------------------------------------------------------
    // Pure combinational helper functions (timing-balanced ASIC structures)
    // ------------------------------------------------------------------------
    function automatic [31:0] bitrev32(input [31:0] v);
        integer i;
        logic [31:0] r;
        begin
            for (i = 0; i < 32; i = i + 1) begin
                r[i] = v[31 - i];
            end
            bitrev32 = r;
        end
    endfunction

    function automatic [P_XLEN-1:0] bitrev_xlen(input [P_XLEN-1:0] v);
        integer i;
        logic [P_XLEN-1:0] r;
        begin
            for (i = 0; i < P_XLEN; i = i + 1) begin
                r[i] = v[P_XLEN - 1 - i];
            end
            bitrev_xlen = r;
        end
    endfunction

    // 3:2 full adder returning {cout, sum}
    function automatic [1:0] fa3(
        input a,
        input b,
        input c
    );
        begin
            fa3 = {(a & b) | (b & c) | (a & c), a ^ b ^ c};
        end
    endfunction

    // 2:2 half adder returning {cout, sum}
    function automatic [1:0] ha2(
        input a,
        input b
    );
        begin
            ha2 = {a & b, a ^ b};
        end
    endfunction

    // 6:3 carry-save compressor
    function automatic [2:0] csa6to3(input [5:0] x);
        logic [1:0] a;
        logic [1:0] b;
        logic [1:0] s0;
        logic [1:0] s1;
        begin
            a       = fa3(x[0], x[1], x[2]);
            b       = fa3(x[3], x[4], x[5]);
            s0      = ha2(a[0], b[0]);
            s1      = fa3(a[1], b[1], s0[1]);
            csa6to3 = {s1[1], s1[0], s0[0]};
        end
    endfunction

    // Balanced 4 -> 8 -> 16 -> 32 leading-zero counter
    function automatic [5:0] clz32(input [31:0] v);
        integer i;
        logic [7:0] v4;
        logic [1:0] p4  [0:7];
        logic [3:0] v8;
        logic [2:0] p8  [0:3];
        logic [1:0] v16;
        logic [3:0] p16 [0:1];
        logic [3:0] nib;
        begin
            for (i = 0; i < 8; i = i + 1) begin
                nib   = v[4*i +: 4];
                v4[i] = |nib;
                p4[i] = nib[3] ? 2'd0 :
                        nib[2] ? 2'd1 :
                        nib[1] ? 2'd2 :
                                 2'd3;
            end
            for (i = 0; i < 4; i = i + 1) begin
                v8[i] = v4[2*i+1] | v4[2*i];
                p8[i] = v4[2*i+1] ? {1'b0, p4[2*i+1]} : {1'b1, p4[2*i]};
            end
            for (i = 0; i < 2; i = i + 1) begin
                v16[i] = v8[2*i+1] | v8[2*i];
                p16[i] = v8[2*i+1] ? {1'b0, p8[2*i+1]} : {1'b1, p8[2*i]};
            end
            clz32 = v16[1] ? {2'b00, p16[1]} :
                    v16[0] ? {2'b01, p16[0]} :
                             6'd32;
        end
    endfunction

    // Balanced 32-bit 6:3 CSA tree population count (0..32)
    function automatic [5:0] cpop32(input [31:0] v);
        integer i;
        logic [2:0] pop6 [0:4];
        logic [1:0] pop2;
        logic [2:0] col0;
        logic [2:0] col1;
        logic [2:0] col2;
        logic [1:0] m2;
        logic [1:0] m3;
        logic [5:0] final_a;
        logic [5:0] final_b;
        logic [5:0] final_sum;
        logic       unused_cpop_co;
        begin
            for (i = 0; i < 5; i = i + 1) begin
                pop6[i] = csa6to3(v[6*i +: 6]);
            end
            pop2                        = ha2(v[30], v[31]);
            col0                        = csa6to3({pop6[4][0], pop6[3][0], pop6[2][0], pop6[1][0], pop6[0][0], pop2[0]});
            col1                        = csa6to3({pop6[4][1], pop6[3][1], pop6[2][1], pop6[1][1], pop6[0][1], pop2[1]});
            col2                        = csa6to3({1'b0,       pop6[4][2], pop6[3][2], pop6[2][2], pop6[1][2], pop6[0][2]});
            m2                          = fa3(col0[2], col1[1], col2[0]);
            m3                          = fa3(col1[2], col2[1], m2[1]);
            final_a                     = {1'b0, col2[2], m3[0], m2[0], col0[1], col0[0]};
            final_b                     = {1'b0, m3[1],   1'b0,  1'b0,  col1[0], 1'b0};
            {unused_cpop_co, final_sum} = {1'b0, final_a} + {1'b0, final_b};
            cpop32                      = final_sum;
        end
    endfunction

    // Fast 64-bit carry-select + 3-level Radix-3 parallel-prefix adder
    function automatic [63:0] fast_add64(
        input [63:0] a,
        input [63:0] b
    );
        integer blk;
        logic [3:0]  sum0 [0:15];
        logic [3:0]  sum1 [0:15];
        logic [15:0] g0;
        logic [15:0] p0;
        logic [15:0] g1;
        logic [15:0] p1;
        logic [15:0] g2;
        logic [15:0] p2;
        logic [15:0] g3;
        logic [4:0]  r0;
        logic [4:0]  r1;
        logic [63:0] res;
        begin
            r0      = {1'b0, a[3:0]} + {1'b0, b[3:0]};
            sum0[0] = r0[3:0];
            sum1[0] = r0[3:0];
            g0[0]   = r0[4];
            p0[0]   = r0[4];
            for (blk = 1; blk < 16; blk = blk + 1) begin
                r0        = {1'b0, a[blk*4 +: 4]} + {1'b0, b[blk*4 +: 4]};
                r1        = {1'b0, a[blk*4 +: 4]} + {1'b0, b[blk*4 +: 4]} + 5'd1;
                sum0[blk] = r0[3:0];
                sum1[blk] = r1[3:0];
                g0[blk]   = r0[4];
                p0[blk]   = r1[4];
            end

            // Prefix level 1 (stride 1, radix-3)
            g1[0] = g0[0];
            p1[0] = p0[0];
            g1[1] = g0[1] | (p0[1] & g0[0]);
            p1[1] = p0[1] & p0[0];
            for (blk = 2; blk < 16; blk = blk + 1) begin
                g1[blk] = g0[blk] | (p0[blk] & g0[blk-1]) |
                          (p0[blk] & p0[blk-1] & g0[blk-2]);
                p1[blk] = p0[blk] & p0[blk-1] & p0[blk-2];
            end

            // Prefix level 2 (stride 3, radix-3)
            for (blk = 0; blk < 3; blk = blk + 1) begin
                g2[blk] = g1[blk];
                p2[blk] = p1[blk];
            end
            for (blk = 3; blk < 6; blk = blk + 1) begin
                g2[blk] = g1[blk] | (p1[blk] & g1[blk-3]);
                p2[blk] = p1[blk] & p1[blk-3];
            end
            for (blk = 6; blk < 16; blk = blk + 1) begin
                g2[blk] = g1[blk] | (p1[blk] & g1[blk-3]) |
                          (p1[blk] & p1[blk-3] & g1[blk-6]);
                p2[blk] = p1[blk] & p1[blk-3] & p1[blk-6];
            end

            // Prefix level 3 (stride 9, radix-2)
            for (blk = 0; blk < 9; blk = blk + 1) begin
                g3[blk] = g2[blk];
            end
            for (blk = 9; blk < 16; blk = blk + 1) begin
                g3[blk] = g2[blk] | (p2[blk] & g2[blk-9]);
            end

            res[3:0] = sum0[0];
            for (blk = 1; blk < 16; blk = blk + 1) begin
                res[blk*4 +: 4] = g3[blk-1] ? sum1[blk] : sum0[blk];
            end
            fast_add64 = res;
        end
    endfunction

    // Fast 32-bit carry-select + 2-level Radix-3 parallel-prefix adder
    function automatic [31:0] fast_add32(
        input [31:0] a,
        input [31:0] b
    );
        integer blk;
        logic [3:0]  sum0 [0:7];
        logic [3:0]  sum1 [0:7];
        logic [7:0]  g0;
        logic [7:0]  p0;
        logic [7:0]  g1;
        logic [7:0]  p1;
        logic [7:0]  g2;
        logic [4:0]  r0;
        logic [4:0]  r1;
        logic [31:0] res;
        begin
            r0      = {1'b0, a[3:0]} + {1'b0, b[3:0]};
            sum0[0] = r0[3:0];
            sum1[0] = r0[3:0];
            g0[0]   = r0[4];
            p0[0]   = r0[4];
            for (blk = 1; blk < 8; blk = blk + 1) begin
                r0        = {1'b0, a[blk*4 +: 4]} + {1'b0, b[blk*4 +: 4]};
                r1        = {1'b0, a[blk*4 +: 4]} + {1'b0, b[blk*4 +: 4]} + 5'd1;
                sum0[blk] = r0[3:0];
                sum1[blk] = r1[3:0];
                g0[blk]   = r0[4];
                p0[blk]   = r1[4];
            end

            // Prefix level 1 (stride 1, radix-3)
            g1[0] = g0[0];
            p1[0] = p0[0];
            g1[1] = g0[1] | (p0[1] & g0[0]);
            p1[1] = p0[1] & p0[0];
            for (blk = 2; blk < 8; blk = blk + 1) begin
                g1[blk] = g0[blk] | (p0[blk] & g0[blk-1]) |
                          (p0[blk] & p0[blk-1] & g0[blk-2]);
                p1[blk] = p0[blk] & p0[blk-1] & p0[blk-2];
            end

            // Prefix level 2 (stride 3, radix-3)
            for (blk = 0; blk < 3; blk = blk + 1) begin
                g2[blk] = g1[blk];
            end
            for (blk = 3; blk < 6; blk = blk + 1) begin
                g2[blk] = g1[blk] | (p1[blk] & g1[blk-3]);
            end
            for (blk = 6; blk < 8; blk = blk + 1) begin
                g2[blk] = g1[blk] | (p1[blk] & g1[blk-3]) |
                          (p1[blk] & p1[blk-3] & g1[blk-6]);
            end

            res[3:0] = sum0[0];
            for (blk = 1; blk < 8; blk = blk + 1) begin
                res[blk*4 +: 4] = g2[blk-1] ? sum1[blk] : sum0[blk];
            end
            fast_add32 = res;
        end
    endfunction

    // Balanced 64-bit unsigned less-than comparator (4-bit chunks + 3-way tree)
    function automatic fast_lt64_u(
        input [63:0] a,
        input [63:0] b
    );
        integer blk;
        integer i;
        logic [15:0] lt0;
        logic [15:1] eq0;
        logic [5:0]  lt1;
        logic [5:1]  eq1;
        logic [1:0]  lt2;
        logic        eq2_hi;
        begin
            lt0[0] = (a[3:0] < b[3:0]);
            for (blk = 1; blk < 16; blk = blk + 1) begin
                lt0[blk] = (a[blk*4 +: 4] <  b[blk*4 +: 4]);
                eq0[blk] = (a[blk*4 +: 4] == b[blk*4 +: 4]);
            end
            lt1[0] = lt0[2] | (eq0[2] & lt0[1]) | (eq0[2] & eq0[1] & lt0[0]);
            for (i = 1; i < 5; i = i + 1) begin
                lt1[i] = lt0[3*i+2] | (eq0[3*i+2] & lt0[3*i+1]) |
                         (eq0[3*i+2] & eq0[3*i+1] & lt0[3*i]);
                eq1[i] = eq0[3*i+2] & eq0[3*i+1] & eq0[3*i];
            end
            lt1[5]      = lt0[15];
            eq1[5]      = eq0[15];
            lt2[0]      = lt1[2] | (eq1[2] & lt1[1]) | (eq1[2] & eq1[1] & lt1[0]);
            lt2[1]      = lt1[5] | (eq1[5] & lt1[4]) | (eq1[5] & eq1[4] & lt1[3]);
            eq2_hi      = eq1[5] & eq1[4] & eq1[3];
            fast_lt64_u = lt2[1] | (eq2_hi & lt2[0]);
        end
    endfunction

    // Balanced 32-bit unsigned less-than comparator (4-bit chunks + 3-way tree)
    function automatic fast_lt32_u(
        input [31:0] a,
        input [31:0] b
    );
        integer blk;
        logic [7:0] lt0;
        logic [7:1] eq0;
        logic [2:0] lt1;
        logic       eq1_mid;
        logic       eq1_hi;
        begin
            lt0[0] = (a[3:0] < b[3:0]);
            for (blk = 1; blk < 8; blk = blk + 1) begin
                lt0[blk] = (a[blk*4 +: 4] <  b[blk*4 +: 4]);
                eq0[blk] = (a[blk*4 +: 4] == b[blk*4 +: 4]);
            end
            lt1[0]      = lt0[2] | (eq0[2] & lt0[1]) | (eq0[2] & eq0[1] & lt0[0]);
            lt1[1]      = lt0[5] | (eq0[5] & lt0[4]) | (eq0[5] & eq0[4] & lt0[3]);
            lt1[2]      = lt0[7] | (eq0[7] & lt0[6]);
            eq1_mid     = eq0[5] & eq0[4] & eq0[3];
            eq1_hi      = eq0[7] & eq0[6];
            fast_lt32_u = lt1[2] | (eq1_hi & lt1[1]) | (eq1_hi & eq1_mid & lt1[0]);
        end
    endfunction

    // ------------------------------------------------------------------------
    // Per-extension result buses
    // ------------------------------------------------------------------------
    logic [P_XLEN-1:0] zba_res;
    logic [P_XLEN-1:0] zbb_res;
    logic [P_XLEN-1:0] zbs_res;
    logic [P_XLEN-1:0] zicond_res;

    // ------------------------------------------------------------------------
    // 1. Zba: Address generation (ADD.UW, SH{1,2,3}ADD(.UW), SLLI.UW)
    // ------------------------------------------------------------------------
    generate
        if (P_ENABLE_ZBA != 0) begin : g_zba
            logic [P_XLEN-1:0] zba_op1_base;
            logic [P_XLEN-1:0] zba_adder_a;
            logic [P_XLEN-1:0] zba_sum;

            if (P_XLEN == 64) begin : g_zba_rv64
                logic        zba_zext32;
                logic [5:0]  slli_uw_shamt;
                logic [32:0] slli_l0;
                logic [34:0] slli_l1;
                logic [38:0] slli_l2;
                logic [46:0] slli_l3;
                logic [62:0] slli_l4;
                logic [63:0] slli_uw_res;

                assign zba_zext32   = i_is_word || ((i_z_op[1:0] == 2'd0) && !i_z_op[2]);
                assign zba_op1_base = zba_zext32 ? {32'd0, i_op1[31:0]} : i_op1;

                always_comb begin
                    zba_adder_a = zba_op1_base;
                    case (i_z_op[1:0])
                        2'd1:    zba_adder_a = {zba_op1_base[62:0], 1'b0};
                        2'd2:    zba_adder_a = {zba_op1_base[61:0], 2'b00};
                        2'd3:    zba_adder_a = {zba_op1_base[60:0], 3'b000};
                        default: zba_adder_a = zba_op1_base;
                    endcase
                end

                assign zba_sum = fast_add64(zba_adder_a, i_op2);

                // SLLI.UW: LSB-first narrow-to-wide radix-2 left shift
                assign slli_uw_shamt = i_op2[5:0];
                assign slli_l0       = slli_uw_shamt[0] ? {i_op1[31:0], 1'b0}  : {1'b0,  i_op1[31:0]};
                assign slli_l1       = slli_uw_shamt[1] ? {slli_l0,     2'd0}  : {2'd0,  slli_l0};
                assign slli_l2       = slli_uw_shamt[2] ? {slli_l1,     4'd0}  : {4'd0,  slli_l1};
                assign slli_l3       = slli_uw_shamt[3] ? {slli_l2,     8'd0}  : {8'd0,  slli_l2};
                assign slli_l4       = slli_uw_shamt[4] ? {slli_l3,    16'd0}  : {16'd0, slli_l3};
                assign slli_uw_res   = slli_uw_shamt[5] ? {slli_l4[31:0], 32'd0} : {1'b0, slli_l4};

                assign zba_res = i_z_op[2] ? slli_uw_res : zba_sum;
            end else begin : g_zba_rv32
                assign zba_op1_base = i_op1;

                always_comb begin
                    zba_adder_a = zba_op1_base;
                    case (i_z_op)
                        P_OP_SH1ADD: zba_adder_a = {zba_op1_base[30:0], 1'b0};
                        P_OP_SH2ADD: zba_adder_a = {zba_op1_base[29:0], 2'b00};
                        P_OP_SH3ADD: zba_adder_a = {zba_op1_base[28:0], 3'b000};
                        default:     zba_adder_a = zba_op1_base;
                    endcase
                end

                assign zba_sum = fast_add32(zba_adder_a, i_op2);
                assign zba_res = ((i_z_op == P_OP_ADD_UW) || (i_z_op == P_OP_SLLI_UW)) ?
                                 '0 : zba_sum;
            end
        end else begin : g_no_zba
            assign zba_res = '0;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 2. Zbb: Basic bit manipulation
    // ------------------------------------------------------------------------
    generate
        if (P_ENABLE_ZBB != 0) begin : g_zbb
            // Bitwise logic with inverted operand 2
            logic [P_XLEN-1:0] op2_inv;
            logic [P_XLEN-1:0] andn_res;
            logic [P_XLEN-1:0] orn_res;
            logic [P_XLEN-1:0] xnor_res;

            assign op2_inv  = ~i_op2;
            assign andn_res = i_op1 & op2_inv;
            assign orn_res  = i_op1 | op2_inv;
            assign xnor_res = i_op1 ^ op2_inv;

            // Balanced tree CLZ / CTZ / CPOP
            // P_OP_CLZ=8 (01000), P_OP_CTZ=9 (01001), P_OP_CPOP=10 (01010)
            logic              is_ctz;
            logic [31:0]       lz_in_lo;
            logic [5:0]        lz32_lo;
            logic [5:0]        cpop32_lo;
            logic [6:0]        lz_count;
            logic [6:0]        cpop_count;
            logic [P_XLEN-1:0] bitcount_res;

            assign is_ctz    = i_z_op[0];
            assign lz_in_lo  = is_ctz ? bitrev32(i_op1[31:0]) : i_op1[31:0];
            assign lz32_lo   = clz32(lz_in_lo);
            assign cpop32_lo = cpop32(i_op1[31:0]);

            if (P_XLEN == 64) begin : g_zbb_bitcount64
                logic [31:0] lz_in_hi;
                logic [5:0]  lz32_hi;
                logic [5:0]  cpop32_hi;
                logic        lo_nonzero;
                logic        hi_nonzero;
                logic [6:0]  lz32_lo_plus32;
                logic [6:0]  lz32_hi_plus32;
                logic [6:0]  lz64;
                logic        unused_cpop_co;
                logic [5:0]  cpop_sum_lo;
                logic        cpop_all_ones;
                logic [6:0]  cpop64;

                assign lz_in_hi       = is_ctz ? bitrev32(i_op1[63:32]) : i_op1[63:32];
                assign lz32_hi        = clz32(lz_in_hi);
                assign cpop32_hi      = cpop32(i_op1[63:32]);
                assign lo_nonzero     = |i_op1[31:0];
                assign hi_nonzero     = |i_op1[63:32];
                assign lz32_lo_plus32 = {lz32_lo[5], ~lz32_lo[5], lz32_lo[4:0]};
                assign lz32_hi_plus32 = {lz32_hi[5], ~lz32_hi[5], lz32_hi[4:0]};

                assign lz64 = is_ctz ?
                    (lo_nonzero ? {1'b0, lz32_lo} : lz32_hi_plus32) :
                    (hi_nonzero ? {1'b0, lz32_hi} : lz32_lo_plus32);

                assign {unused_cpop_co, cpop_sum_lo} = {1'b0, cpop32_lo} + {1'b0, cpop32_hi};
                assign cpop_all_ones                 = (&i_op1[31:0]) & (&i_op1[63:32]);
                assign cpop64                        = {cpop_all_ones, cpop_sum_lo};

                assign lz_count   = i_is_word ? {1'b0, lz32_lo}   : lz64;
                assign cpop_count = i_is_word ? {1'b0, cpop32_lo} : cpop64;
            end else begin : g_zbb_bitcount32
                assign lz_count   = {1'b0, lz32_lo};
                assign cpop_count = {1'b0, cpop32_lo};
            end

            assign bitcount_res = i_z_op[1] ?
                                  {{(P_XLEN-7){1'b0}}, cpop_count} :
                                  {{(P_XLEN-7){1'b0}}, lz_count};

            // Balanced tree MIN / MINU / MAX / MAXU
            // P_OP_MAX=11 (01011), P_OP_MAXU=12 (01100),
            // P_OP_MIN=13 (01101), P_OP_MINU=14 (01110)
            logic              lt_unsigned;
            logic              lt_signed;
            logic              signs_differ;
            logic              cmp_is_unsigned;
            logic              cmp_is_max;
            logic              cmp_lt;
            logic              cmp_pick_op1;
            logic [P_XLEN-1:0] minmax_res;

            if (P_XLEN == 64) begin : g_zbb_cmp64
                assign lt_unsigned = fast_lt64_u(i_op1, i_op2);
            end else begin : g_zbb_cmp32
                assign lt_unsigned = fast_lt32_u(i_op1, i_op2);
            end

            assign signs_differ    = i_op1[P_XLEN-1] ^ i_op2[P_XLEN-1];
            assign lt_signed       = signs_differ ? i_op1[P_XLEN-1] : lt_unsigned;
            assign cmp_is_unsigned = ~i_z_op[0];
            assign cmp_is_max      = (~i_z_op[2]) | ((~i_z_op[1]) & (~i_z_op[0]));
            assign cmp_lt          = cmp_is_unsigned ? lt_unsigned : lt_signed;
            assign cmp_pick_op1    = cmp_lt ^ cmp_is_max;
            assign minmax_res      = cmp_pick_op1 ? i_op1 : i_op2;

            // Sign/zero extension and byte operations
            logic [P_XLEN-1:0] sext_b_res;
            logic [P_XLEN-1:0] sext_h_res;
            logic [P_XLEN-1:0] zext_h_res;
            logic [P_XLEN-1:0] orc_b_res;
            logic [P_XLEN-1:0] rev8_res;

            assign sext_b_res = {{(P_XLEN-8){i_op1[7]}},   i_op1[7:0]};
            assign sext_h_res = {{(P_XLEN-16){i_op1[15]}}, i_op1[15:0]};
            assign zext_h_res = {{(P_XLEN-16){1'b0}},      i_op1[15:0]};

            for (genvar b = 0; b < (P_XLEN / 8); b = b + 1) begin : g_zbb_bytes
                assign orc_b_res[b*8 +: 8] = {8{|i_op1[b*8 +: 8]}};
                assign rev8_res[b*8 +: 8]  = i_op1[P_XLEN - 8 - (b*8) +: 8];
            end

            // Single shared Radix-2 barrel right-rotator with bitrev for ROL
            // P_OP_ROL = 5'd18 (bit 0 = 0), P_OP_ROR = 5'd19 (bit 0 = 1)
            logic              rot_is_left;
            logic [P_XLEN-1:0] rot_in;
            logic [P_XLEN-1:0] rot_res;

            assign rot_is_left = ~i_z_op[0];
            assign rot_in      = rot_is_left ? bitrev_xlen(i_op1) : i_op1;

            if (P_XLEN == 64) begin : g_zbb_rot64
                logic [63:0] r64_s0, r64_s1, r64_s2, r64_s3, r64_s4, r64_raw;
                logic [63:0] rot64_res;

                assign r64_s0    = i_op2[5] ? {rot_in[31:0], rot_in[63:32]} : rot_in;
                assign r64_s1    = i_op2[4] ? {r64_s0[15:0], r64_s0[63:16]} : r64_s0;
                assign r64_s2    = i_op2[3] ? {r64_s1[7:0],  r64_s1[63:8]}  : r64_s1;
                assign r64_s3    = i_op2[2] ? {r64_s2[3:0],  r64_s2[63:4]}  : r64_s2;
                assign r64_s4    = i_op2[1] ? {r64_s3[1:0],  r64_s3[63:2]}  : r64_s3;
                assign r64_raw   = i_op2[0] ? {r64_s4[0],    r64_s4[63:1]}  : r64_s4;
                assign rot64_res = rot_is_left ? bitrev_xlen(r64_raw) : r64_raw;

                // 32-bit word rotator (ROLW / RORW), sign-extended to 64 bits
                logic [31:0] rot32_in;
                logic [31:0] r32_s0, r32_s1, r32_s2, r32_s3, r32_raw;
                logic [31:0] rot32_res;
                logic [63:0] rot_word_res;

                assign rot32_in     = rot_is_left ? bitrev32(i_op1[31:0]) : i_op1[31:0];
                assign r32_s0       = i_op2[4] ? {rot32_in[15:0], rot32_in[31:16]} : rot32_in;
                assign r32_s1       = i_op2[3] ? {r32_s0[7:0],    r32_s0[31:8]}    : r32_s0;
                assign r32_s2       = i_op2[2] ? {r32_s1[3:0],    r32_s1[31:4]}    : r32_s1;
                assign r32_s3       = i_op2[1] ? {r32_s2[1:0],    r32_s2[31:2]}    : r32_s2;
                assign r32_raw      = i_op2[0] ? {r32_s3[0],      r32_s3[31:1]}    : r32_s3;
                assign rot32_res    = rot_is_left ? bitrev32(r32_raw) : r32_raw;
                assign rot_word_res = {{32{rot32_res[31]}}, rot32_res};
                assign rot_res      = i_is_word ? rot_word_res : rot64_res;
            end else begin : g_zbb_rot32
                logic [31:0] r32_s0, r32_s1, r32_s2, r32_s3, r32_raw;

                assign r32_s0  = i_op2[4] ? {rot_in[15:0], rot_in[31:16]} : rot_in;
                assign r32_s1  = i_op2[3] ? {r32_s0[7:0],  r32_s0[31:8]}  : r32_s0;
                assign r32_s2  = i_op2[2] ? {r32_s1[3:0],  r32_s1[31:4]}  : r32_s1;
                assign r32_s3  = i_op2[1] ? {r32_s2[1:0],  r32_s2[31:2]}  : r32_s2;
                assign r32_raw = i_op2[0] ? {r32_s3[0],    r32_s3[31:1]}  : r32_s3;
                assign rot_res = rot_is_left ? bitrev_xlen(r32_raw) : r32_raw;
            end

            // Zbb result selection
            always_comb begin
                zbb_res = '0;
                case (i_z_op)
                    P_OP_ANDN:   zbb_res = andn_res;
                    P_OP_ORN:    zbb_res = orn_res;
                    P_OP_XNOR:   zbb_res = xnor_res;
                    P_OP_CLZ,
                    P_OP_CTZ,
                    P_OP_CPOP:   zbb_res = bitcount_res;
                    P_OP_MAX,
                    P_OP_MAXU,
                    P_OP_MIN,
                    P_OP_MINU:   zbb_res = minmax_res;
                    P_OP_SEXT_B: zbb_res = sext_b_res;
                    P_OP_SEXT_H: zbb_res = sext_h_res;
                    P_OP_ZEXT_H: zbb_res = zext_h_res;
                    P_OP_ROL,
                    P_OP_ROR:    zbb_res = rot_res;
                    P_OP_ORC_B:  zbb_res = orc_b_res;
                    P_OP_REV8:   zbb_res = rev8_res;
                    default:     zbb_res = '0;
                endcase
            end
        end else begin : g_no_zbb
            assign zbb_res = '0;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 3. Zbs: Single-bit operations (BCLR, BEXT, BINV, BSET)
    // ------------------------------------------------------------------------
    generate
        if (P_ENABLE_ZBS != 0) begin : g_zbs
            logic [P_SHAMT_W-1:0] zbs_shamt;
            logic [P_XLEN-1:0]    zbs_mask;
            logic                 zbs_bext_bit;

            assign zbs_shamt    = i_op2[P_SHAMT_W-1:0];
            assign zbs_mask     = {{(P_XLEN-1){1'b0}}, 1'b1} << zbs_shamt;
            assign zbs_bext_bit = i_op1[zbs_shamt];

            always_comb begin
                zbs_res = '0;
                case (i_z_op)
                    P_OP_BCLR: zbs_res = i_op1 & (~zbs_mask);
                    P_OP_BEXT: zbs_res = {{(P_XLEN-1){1'b0}}, zbs_bext_bit};
                    P_OP_BINV: zbs_res = i_op1 ^ zbs_mask;
                    P_OP_BSET: zbs_res = i_op1 | zbs_mask;
                    default:   zbs_res = '0;
                endcase
            end
        end else begin : g_no_zbs
            assign zbs_res = '0;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 4. Zicond: Conditional zero operations (CZERO.EQZ, CZERO.NEZ)
    // ------------------------------------------------------------------------
    generate
        if (P_ENABLE_ZICOND != 0) begin : g_zicond
            logic op2_is_zero;
            logic czero_clear;

            assign op2_is_zero = ~(|i_op2);
            // P_OP_CZERO_EQZ = 26 (bit 0 = 0), P_OP_CZERO_NEZ = 27 (bit 0 = 1)
            assign czero_clear = op2_is_zero ^ i_z_op[0];
            assign zicond_res  = czero_clear ? '0 : i_op1;
        end else begin : g_no_zicond
            assign zicond_res = '0;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // 5. Top-level result selection (strictly gated by enabled extensions)
    // ------------------------------------------------------------------------
    generate
        if ((P_ENABLE_ZBA == 0) && (P_ENABLE_ZBB == 0) &&
            (P_ENABLE_ZBS == 0) && (P_ENABLE_ZICOND == 0)) begin : g_all_disabled
            logic unused_all_inputs;
            assign unused_all_inputs = (^i_op1) ^ (^i_op2) ^ (^i_z_op) ^ i_is_word ^
                                       (^zba_res) ^ (^zbb_res) ^ (^zbs_res) ^ (^zicond_res);
            assign o_result          = '0;
        end else begin : g_result_mux
            logic sel_zba;
            logic sel_zbb;
            logic sel_zbs;
            logic sel_zicond;
            logic unused_partial_inputs;

            assign sel_zba    = (P_ENABLE_ZBA != 0) && (i_z_op <= P_OP_SLLI_UW);
            assign sel_zbb    = (P_ENABLE_ZBB != 0) &&
                                (i_z_op >= P_OP_ANDN) && (i_z_op <= P_OP_REV8);
            assign sel_zbs    = (P_ENABLE_ZBS != 0) &&
                                (i_z_op >= P_OP_BCLR) && (i_z_op <= P_OP_BSET);
            assign sel_zicond = (P_ENABLE_ZICOND != 0) &&
                                ((i_z_op == P_OP_CZERO_EQZ) || (i_z_op == P_OP_CZERO_NEZ));

            // Tie off conditionally unused inputs cleanly (0 gates after opt_clean)
            assign unused_partial_inputs = (i_is_word ^ (^i_op2)) & 1'b0;

            always_comb begin
                o_result = '0;
                if (sel_zba) begin
                    o_result = zba_res;
                end else if (sel_zbb) begin
                    o_result = zbb_res;
                end else if (sel_zbs) begin
                    o_result = zbs_res;
                end else if (sel_zicond) begin
                    o_result = zicond_res;
                end
            end
        end
    endgenerate

endmodule

`default_nettype wire
