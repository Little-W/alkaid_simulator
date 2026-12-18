`default_nettype none

// ============================================================================
// Module: p8_ex1_alu
// Description: Parameterized RV64I/RV32I ALU for the 8-stage A520 EX1
//              execution cluster.
//              Supports ADD/SUB/SLL/SLT/SLTU/XOR/SRL/SRA/OR/AND/LUI/AUIPC and
//              RV64 *W (ADDW/SUBW/SLLW/SRLW/SRAW) operations when P_XLEN == 64,
//              plus optional Zba/Zbb/Zbs/Zicond via p8_bitmanip_unit.
//              - Native 2-operand CARRY4 ADDSUB (packs a^b^sub into 1 LUT3/bit)
//              - Parameterizable shifter for asymmetric ALU1:
//                  * P_HAS_SHIFTER=1, P_HAS_LEFT_SHIFT=1: full bidirectional
//                    barrel shifter (bit-reverse + *W + shamt[5] in Stage 0)
//                  * P_HAS_SHIFTER=1, P_HAS_LEFT_SHIFT=0: compact 3-stage
//                    radix-4 right barrel shifter (SRL/SRA/SRLW/SRAW only)
//                  * P_HAS_SHIFTER=0: shifter omitted (ADD/SUB/LOGIC/CMP only)
//              - LUT5-packed bitwise/LUI/SLT unit + compact final result mux
// ============================================================================
module p8_ex1_alu #(
    parameter int P_XLEN           = p8_pkg::p_xlen,
    parameter int P_ENABLE_ZBA     = p8_pkg::p_enable_zba,
    parameter int P_ENABLE_ZBB     = p8_pkg::p_enable_zbb,
    parameter int P_ENABLE_ZBS     = p8_pkg::p_enable_zbs,
    parameter int P_ENABLE_ZICOND  = p8_pkg::p_enable_zicond,
    parameter bit P_HAS_SHIFTER    = 1'b1,
    parameter bit P_HAS_LEFT_SHIFT = 1'b1
) (
    input  wire logic [3:0]        i_alu_op,
    input  wire logic [4:0]        i_z_op,
    input  wire logic              i_is_word_op,
    input  wire logic [P_XLEN-1:0] i_op_a,
    input  wire logic [P_XLEN-1:0] i_op_b,
    output logic [P_XLEN-1:0]      o_result
);

    localparam int p_w = P_XLEN;

    // -------------------------------------------------------------------------
    // Shared native 2-operand CARRY4 ADDSUB / comparator (1 LUT3/bit + CARRY4)
    // -------------------------------------------------------------------------
    logic           do_sub;
    logic [p_w-1:0] b_eff;
    logic [p_w+1:0] add_ext;
    logic [p_w-1:0] add_sum;
    logic           slt_bit;
    logic           sltu_bit;
    logic           cmp_bit;

    assign do_sub =
           (i_alu_op == p8_pkg::ALU_SUB)
        || (i_alu_op == p8_pkg::ALU_SLT)
        || (i_alu_op == p8_pkg::ALU_SLTU);

    assign b_eff    = i_op_b ^ {p_w{do_sub}};
    assign add_ext  = {1'b0, i_op_a, do_sub} + {1'b0, b_eff, do_sub};
    assign add_sum  = add_ext[p_w:1];
    assign sltu_bit = ~add_ext[p_w+1];
    assign slt_bit  = (i_op_a[p_w-1] ^ i_op_b[p_w-1]) ? i_op_a[p_w-1] : add_sum[p_w-1];
    assign cmp_bit  = (i_alu_op == p8_pkg::ALU_SLTU) ? sltu_bit : slt_bit;

    // -------------------------------------------------------------------------
    // Parameterizable Barrel Shifter
    // -------------------------------------------------------------------------
    logic [p_w-1:0] sh_out;
    logic [p_w-1:0] sh_out_rev;

    generate
        if (P_HAS_SHIFTER) begin : g_shifter
            logic is_sra;
            logic rshift_fill;

            assign is_sra = (i_alu_op == p8_pkg::ALU_SRA);

            if (P_XLEN == 64) begin : g_sh_64
                logic sh5;
                logic hi_fill;

                assign sh5         = (!i_is_word_op) && i_op_b[5];
                assign rshift_fill = is_sra ? (i_is_word_op ? i_op_a[31] : i_op_a[63]) : 1'b0;
                assign hi_fill     = i_is_word_op || sh5;

                if (P_HAS_LEFT_SHIFT) begin : g_bidir_64
                    logic           is_sll;
                    logic [p_w-1:0] sh_s0;
                    logic [p_w-1:0] sh_s1;
                    logic [p_w-1:0] sh_s2;

                    assign is_sll = (i_alu_op == p8_pkg::ALU_SLL);

                    always_comb begin
                        for (int i = 0; i < 32; i = i + 1) begin
                            sh_s0[i] = is_sll ? (sh5 ? i_op_a[31 - i] : i_op_a[63 - i])
                                              : (sh5 ? i_op_a[i + 32] : i_op_a[i]);
                        end
                        for (int i = 32; i < 64; i = i + 1) begin
                            sh_s0[i] = is_sll ? (sh5 ? 1'b0 : i_op_a[63 - i])
                                              : (hi_fill ? rshift_fill : i_op_a[i]);
                        end
                    end

                    always_comb begin
                        case (i_op_b[4:3])
                            2'd0:    sh_s1 = sh_s0;
                            2'd1:    sh_s1 = {{8{rshift_fill}},  sh_s0[63:8]};
                            2'd2:    sh_s1 = {{16{rshift_fill}}, sh_s0[63:16]};
                            default: sh_s1 = {{24{rshift_fill}}, sh_s0[63:24]};
                        endcase

                        case (i_op_b[2:1])
                            2'd0:    sh_s2 = sh_s1;
                            2'd1:    sh_s2 = {{2{rshift_fill}}, sh_s1[63:2]};
                            2'd2:    sh_s2 = {{4{rshift_fill}}, sh_s1[63:4]};
                            default: sh_s2 = {{6{rshift_fill}}, sh_s1[63:6]};
                        endcase

                        sh_out = i_op_b[0] ? {rshift_fill, sh_s2[63:1]} : sh_s2;
                    end

                    always_comb begin
                        for (int i = 0; i < p_w; i = i + 1) begin
                            sh_out_rev[i] = sh_out[p_w - 1 - i];
                        end
                    end
                end
                else begin : g_rshift_64
                    // Compact 3-stage radix-4 right barrel shifter (shamt[5:4], [3:2], [1:0]).
                    // When i_is_word_op=1: sh5=0, hi_fill=1 forces sh_s0[63:32]=rshift_fill,
                    // and a_mid_eff forces sh_s0[31:16]=rshift_fill when shamt[4]=1.
                    logic           hi_fill48;
                    logic [15:0]    a_mid_eff;
                    logic [p_w-1:0] sh_s0;
                    logic [p_w-1:0] sh_s1;

                    assign hi_fill48 = hi_fill || i_op_b[4];
                    assign a_mid_eff = i_is_word_op ? {16{rshift_fill}} : i_op_a[47:32];

                    always_comb begin
                        for (int i = 0; i < 16; i = i + 1) begin
                            case ({sh5, i_op_b[4]})
                                2'd0:    sh_s0[i] = i_op_a[i];
                                2'd1:    sh_s0[i] = i_op_a[i + 16];
                                2'd2:    sh_s0[i] = i_op_a[i + 32];
                                default: sh_s0[i] = i_op_a[i + 48];
                            endcase
                        end
                        for (int i = 16; i < 32; i = i + 1) begin
                            case ({sh5, i_op_b[4]})
                                2'd0:    sh_s0[i] = i_op_a[i];
                                2'd1:    sh_s0[i] = a_mid_eff[i - 16];
                                2'd2:    sh_s0[i] = i_op_a[i + 32];
                                default: sh_s0[i] = rshift_fill;
                            endcase
                        end
                        for (int i = 32; i < 48; i = i + 1) begin
                            sh_s0[i] = hi_fill ? rshift_fill : (i_op_b[4] ? i_op_a[i + 16] : i_op_a[i]);
                        end
                        for (int i = 48; i < 64; i = i + 1) begin
                            sh_s0[i] = hi_fill48 ? rshift_fill : i_op_a[i];
                        end

                        case (i_op_b[3:2])
                            2'd0:    sh_s1 = sh_s0;
                            2'd1:    sh_s1 = {{4{rshift_fill}},  sh_s0[63:4]};
                            2'd2:    sh_s1 = {{8{rshift_fill}},  sh_s0[63:8]};
                            default: sh_s1 = {{12{rshift_fill}}, sh_s0[63:12]};
                        endcase

                        case (i_op_b[1:0])
                            2'd0:    sh_out = sh_s1;
                            2'd1:    sh_out = {{1{rshift_fill}}, sh_s1[63:1]};
                            2'd2:    sh_out = {{2{rshift_fill}}, sh_s1[63:2]};
                            default: sh_out = {{3{rshift_fill}}, sh_s1[63:3]};
                        endcase
                    end

                    assign sh_out_rev = {p_w{1'b0}};
                end
            end
            else begin : g_sh_32
                logic [p_w-1:0] sh_s0;
                logic [p_w-1:0] sh_s1;

                assign rshift_fill = is_sra ? i_op_a[31] : 1'b0;

                if (P_HAS_LEFT_SHIFT) begin : g_bidir_32
                    logic is_sll;

                    assign is_sll = (i_alu_op == p8_pkg::ALU_SLL);

                    always_comb begin
                        for (int i = 0; i < 16; i = i + 1) begin
                            sh_s0[i] = is_sll ? (i_op_b[4] ? i_op_a[15 - i] : i_op_a[31 - i])
                                              : (i_op_b[4] ? i_op_a[i + 16] : i_op_a[i]);
                        end
                        for (int i = 16; i < 32; i = i + 1) begin
                            sh_s0[i] = is_sll ? (i_op_b[4] ? 1'b0 : i_op_a[31 - i])
                                              : (i_op_b[4] ? rshift_fill : i_op_a[i]);
                        end
                    end

                    always_comb begin
                        for (int i = 0; i < p_w; i = i + 1) begin
                            sh_out_rev[i] = sh_out[p_w - 1 - i];
                        end
                    end
                end
                else begin : g_rshift_32
                    assign sh_s0      = i_op_b[4] ? {{16{rshift_fill}}, i_op_a[31:16]} : i_op_a;
                    assign sh_out_rev = {p_w{1'b0}};
                end

                always_comb begin
                    case (i_op_b[3:2])
                        2'd0:    sh_s1 = sh_s0;
                        2'd1:    sh_s1 = {{4{rshift_fill}},  sh_s0[31:4]};
                        2'd2:    sh_s1 = {{8{rshift_fill}},  sh_s0[31:8]};
                        default: sh_s1 = {{12{rshift_fill}}, sh_s0[31:12]};
                    endcase

                    case (i_op_b[1:0])
                        2'd0:    sh_out = sh_s1;
                        2'd1:    sh_out = {{1{rshift_fill}}, sh_s1[31:1]};
                        2'd2:    sh_out = {{2{rshift_fill}}, sh_s1[31:2]};
                        default: sh_out = {{3{rshift_fill}}, sh_s1[31:3]};
                    endcase
                end
            end
        end
        else begin : g_no_shifter
            assign sh_out     = {p_w{1'b0}};
            assign sh_out_rev = {p_w{1'b0}};
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Compact LUT5-packed bitwise + LUI + SLT/SLTU unit
    // -------------------------------------------------------------------------
    logic [1:0]     logic_sel;
    logic           is_slt_op;
    logic [p_w-1:0] logic_res;

    assign is_slt_op = (i_alu_op == p8_pkg::ALU_SLT) || (i_alu_op == p8_pkg::ALU_SLTU);
    assign logic_sel =
        (i_alu_op == p8_pkg::ALU_LUI) ? 2'b11 :
        (i_alu_op == p8_pkg::ALU_AND) ? 2'b10 :
        (i_alu_op == p8_pkg::ALU_OR)  ? 2'b01 :
                                        2'b00;

    always_comb begin
        for (int i = 0; i < p_w; i = i + 1) begin
            logic b_bit;
            case (logic_sel)
                2'b00:   b_bit = i_op_a[i] ^ i_op_b[i];
                2'b01:   b_bit = i_op_a[i] | i_op_b[i];
                2'b10:   b_bit = i_op_a[i] & i_op_b[i];
                default: b_bit = i_op_b[i];
            endcase
            logic_res[i] = is_slt_op ? ((i == 0) ? cmp_bit : 1'b0) : b_bit;
        end
    end

    // -------------------------------------------------------------------------
    // Compact result mux (4:1 full, 3:1 right-shift-only, 2:1 no-shifter)
    // -------------------------------------------------------------------------
    logic [p_w-1:0] raw_res;

    generate
        if (P_HAS_SHIFTER && P_HAS_LEFT_SHIFT) begin : g_mux_full
            logic [1:0] res_sel;

            always_comb begin
                res_sel = 2'b00;
                case (i_alu_op)
                    p8_pkg::ALU_ADD,
                    p8_pkg::ALU_SUB,
                    p8_pkg::ALU_AUIPC: res_sel = 2'b00;
                    p8_pkg::ALU_SRL,
                    p8_pkg::ALU_SRA:   res_sel = 2'b01;
                    p8_pkg::ALU_SLL:   res_sel = 2'b10;
                    default:           res_sel = 2'b11; // XOR/OR/AND/LUI/SLT/SLTU
                endcase
            end

            always_comb begin
                case (res_sel)
                    2'b00:   raw_res = add_sum;
                    2'b01:   raw_res = sh_out;
                    2'b10:   raw_res = sh_out_rev;
                    default: raw_res = logic_res;
                endcase
            end
        end
        else if (P_HAS_SHIFTER) begin : g_mux_rsh
            logic is_add_op;
            logic is_sh_op;
            logic unused_sh_out_rev;

            assign unused_sh_out_rev = ^sh_out_rev;
            assign is_add_op = (i_alu_op == p8_pkg::ALU_ADD)
                            || (i_alu_op == p8_pkg::ALU_SUB)
                            || (i_alu_op == p8_pkg::ALU_AUIPC);
            assign is_sh_op  = (i_alu_op == p8_pkg::ALU_SRL)
                            || (i_alu_op == p8_pkg::ALU_SRA);
            assign raw_res   = is_sh_op ? sh_out : (is_add_op ? add_sum : logic_res);
        end
        else begin : g_mux_nosh
            logic is_add_op;
            logic unused_sh;

            assign unused_sh = (^sh_out) ^ (^sh_out_rev);
            assign is_add_op = (i_alu_op == p8_pkg::ALU_ADD)
                            || (i_alu_op == p8_pkg::ALU_SUB)
                            || (i_alu_op == p8_pkg::ALU_AUIPC);
            assign raw_res   = is_add_op ? add_sum : logic_res;
        end
    endgenerate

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
