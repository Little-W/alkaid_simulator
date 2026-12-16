`default_nettype none

// ============================================================================
// Module: p8_zext_dec
// Description: Self-contained, parameter-gated RISC-V Z-extension instruction
//              decoder for the Alkaid P8 core (RV64 and RV32).
//              Supports Zba, Zbb, Zbs, Zbc, and Zicond with exact RV32/RV64
//              encoding rules (including zext.h opcode split, rev8 imm12
//              split, RV32 shamt[5]==0 enforcement, and RV64-only *W/*.UW
//              gating).
//
//              o_z_op[4:0] encoding contract (matches p8_bitmanip_unit /
//              p8_clmul_unit):
//                Zba    (0..4):   0=ADD_UW, 1=SH1ADD, 2=SH2ADD, 3=SH3ADD,
//                                 4=SLLI_UW
//                Zbb    (5..21):  5=ANDN, 6=ORN, 7=XNOR, 8=CLZ, 9=CTZ,
//                                 10=CPOP, 11=MAX, 12=MAXU, 13=MIN, 14=MINU,
//                                 15=SEXT_B, 16=SEXT_H, 17=ZEXT_H, 18=ROL,
//                                 19=ROR, 20=ORC_B, 21=REV8
//                Zbs    (22..25): 22=BCLR, 23=BEXT, 24=BINV, 25=BSET
//                Zicond (26..27): 26=CZERO_EQZ, 27=CZERO_NEZ
//                Zbc    (28..30): 28=CLMUL, 29=CLMULH, 30=CLMULR
// ============================================================================
module p8_zext_dec #(
    parameter int P_XLEN          = 64,
    parameter int P_ENABLE_ZBA    = 1,
    parameter int P_ENABLE_ZBB    = 1,
    parameter int P_ENABLE_ZBS    = 1,
    parameter int P_ENABLE_ZBC    = 1,
    parameter int P_ENABLE_ZICOND = 1
) (
    input  wire logic [31:0] i_inst,

    output logic        o_z_valid,
    output logic        o_z_is_clmul,
    output logic [4:0]  o_z_op,
    output logic        o_z_is_word,
    output logic        o_z_use_imm,
    output logic [5:0]  o_z_shamt,
    output logic        o_z_rs2_used
);

    // ------------------------------------------------------------------------
    // Feature-gate and XLEN elaboration constants
    // ------------------------------------------------------------------------
    localparam logic p_is_rv64    = (P_XLEN == 64);
    localparam logic p_en_zba     = (P_ENABLE_ZBA != 0);
    localparam logic p_en_zbb     = (P_ENABLE_ZBB != 0);
    localparam logic p_en_zbs     = (P_ENABLE_ZBS != 0);
    localparam logic p_en_zbc     = (P_ENABLE_ZBC != 0);
    localparam logic p_en_zicond  = (P_ENABLE_ZICOND != 0);

    // ------------------------------------------------------------------------
    // RISC-V base opcodes
    // ------------------------------------------------------------------------
    localparam logic [6:0] p_opc_op_imm   = 7'b0010011;
    localparam logic [6:0] p_opc_op_imm32 = 7'b0011011;
    localparam logic [6:0] p_opc_op       = 7'b0110011;
    localparam logic [6:0] p_opc_op32     = 7'b0111011;

    // ------------------------------------------------------------------------
    // funct7 / funct6 / imm12 constants
    // ------------------------------------------------------------------------
    localparam logic [6:0]  p_f7_add_uw_zext = 7'b0000100;
    localparam logic [6:0]  p_f7_zbc_minmax  = 7'b0000101;
    localparam logic [6:0]  p_f7_zicond      = 7'b0000111;
    localparam logic [6:0]  p_f7_shadd       = 7'b0010000;
    localparam logic [6:0]  p_f7_bset        = 7'b0010100;
    localparam logic [6:0]  p_f7_logic_neg   = 7'b0100000;
    localparam logic [6:0]  p_f7_bclr_bext   = 7'b0100100;
    localparam logic [6:0]  p_f7_rot         = 7'b0110000;
    localparam logic [6:0]  p_f7_binv        = 7'b0110100;

    localparam logic [5:0]  p_f6_slli_uw     = 6'b000010;
    localparam logic [5:0]  p_f6_bseti       = 6'b001010;
    localparam logic [5:0]  p_f6_bclri_bexti = 6'b010010;
    localparam logic [5:0]  p_f6_rori        = 6'b011000;
    localparam logic [5:0]  p_f6_binvi       = 6'b011010;

    localparam logic [11:0] p_imm12_clz      = 12'h600;
    localparam logic [11:0] p_imm12_ctz      = 12'h601;
    localparam logic [11:0] p_imm12_cpop     = 12'h602;
    localparam logic [11:0] p_imm12_sext_b   = 12'h604;
    localparam logic [11:0] p_imm12_sext_h   = 12'h605;
    localparam logic [11:0] p_imm12_orc_b    = 12'h287;
    localparam logic [11:0] p_imm12_rev8_32  = 12'h698;
    localparam logic [11:0] p_imm12_rev8_64  = 12'h6b8;

    localparam logic [4:0]  p_rs2_zero       = 5'b00000;

    // ------------------------------------------------------------------------
    // Shared o_z_op[4:0] encoding contract
    // ------------------------------------------------------------------------
    // Zba (0..4)
    localparam logic [4:0] p_zop_add_uw    = 5'd0;
    localparam logic [4:0] p_zop_sh1add    = 5'd1;
    localparam logic [4:0] p_zop_sh2add    = 5'd2;
    localparam logic [4:0] p_zop_sh3add    = 5'd3;
    localparam logic [4:0] p_zop_slli_uw   = 5'd4;
    // Zbb (5..21)
    localparam logic [4:0] p_zop_andn      = 5'd5;
    localparam logic [4:0] p_zop_orn       = 5'd6;
    localparam logic [4:0] p_zop_xnor      = 5'd7;
    localparam logic [4:0] p_zop_clz       = 5'd8;
    localparam logic [4:0] p_zop_ctz       = 5'd9;
    localparam logic [4:0] p_zop_cpop      = 5'd10;
    localparam logic [4:0] p_zop_max       = 5'd11;
    localparam logic [4:0] p_zop_maxu      = 5'd12;
    localparam logic [4:0] p_zop_min       = 5'd13;
    localparam logic [4:0] p_zop_minu      = 5'd14;
    localparam logic [4:0] p_zop_sext_b    = 5'd15;
    localparam logic [4:0] p_zop_sext_h    = 5'd16;
    localparam logic [4:0] p_zop_zext_h    = 5'd17;
    localparam logic [4:0] p_zop_rol       = 5'd18;
    localparam logic [4:0] p_zop_ror       = 5'd19;
    localparam logic [4:0] p_zop_orc_b     = 5'd20;
    localparam logic [4:0] p_zop_rev8      = 5'd21;
    // Zbs (22..25)
    localparam logic [4:0] p_zop_bclr      = 5'd22;
    localparam logic [4:0] p_zop_bext      = 5'd23;
    localparam logic [4:0] p_zop_binv      = 5'd24;
    localparam logic [4:0] p_zop_bset      = 5'd25;
    // Zicond (26..27)
    localparam logic [4:0] p_zop_czero_eqz = 5'd26;
    localparam logic [4:0] p_zop_czero_nez = 5'd27;
    // Zbc (28..30)
    localparam logic [4:0] p_zop_clmul     = 5'd28;
    localparam logic [4:0] p_zop_clmulh    = 5'd29;
    localparam logic [4:0] p_zop_clmulr    = 5'd30;

    // ------------------------------------------------------------------------
    // Instruction field extraction
    // ------------------------------------------------------------------------
    logic [6:0]  opcode;
    logic [2:0]  funct3;
    logic [6:0]  funct7;
    logic [5:0]  funct6;
    logic [4:0]  rs2_field;
    logic [11:0] imm12;
    logic        shamt_hi_ok;

    // Explicitly mark unused register index fields (rs1, rd)
    logic [9:0]  unused_reg_fields;

    assign opcode            = i_inst[6:0];
    assign funct3            = i_inst[14:12];
    assign funct7            = i_inst[31:25];
    assign funct6            = i_inst[31:26];
    assign rs2_field         = i_inst[24:20];
    assign imm12             = i_inst[31:20];
    assign shamt_hi_ok       = p_is_rv64 || (i_inst[25] == 1'b0);
    assign unused_reg_fields = {i_inst[19:15], i_inst[11:7]};

    // ------------------------------------------------------------------------
    // Immediate shift/bit-index output
    // ------------------------------------------------------------------------
    generate
        if (P_XLEN == 64) begin : g_shamt_64
            assign o_z_shamt = i_inst[25:20];
        end
        else begin : g_shamt_32
            assign o_z_shamt = {1'b0, i_inst[24:20]};
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Combinational Z-extension decoder
    // ------------------------------------------------------------------------
    always_comb begin
        o_z_valid    = 1'b0;
        o_z_is_clmul = 1'b0;
        o_z_op       = 5'd0;
        o_z_is_word  = 1'b0;
        o_z_use_imm  = 1'b0;
        o_z_rs2_used = 1'b0;

        case (opcode)
            // ================================================================
            // OP (0110011): R-type ops (RV32 & RV64) + RV32 zext.h
            // ================================================================
            p_opc_op: begin
                case (funct7)
                    // Zba: sh1add / sh2add / sh3add
                    p_f7_shadd: begin
                        if (p_en_zba) begin
                            case (funct3)
                                3'b010: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_sh1add;
                                    o_z_rs2_used = 1'b1;
                                end
                                3'b100: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_sh2add;
                                    o_z_rs2_used = 1'b1;
                                end
                                3'b110: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_sh3add;
                                    o_z_rs2_used = 1'b1;
                                end
                                default: begin
                                end
                            endcase
                        end
                    end

                    // Zbb: andn / orn / xnor
                    p_f7_logic_neg: begin
                        if (p_en_zbb) begin
                            case (funct3)
                                3'b111: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_andn;
                                    o_z_rs2_used = 1'b1;
                                end
                                3'b110: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_orn;
                                    o_z_rs2_used = 1'b1;
                                end
                                3'b100: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_xnor;
                                    o_z_rs2_used = 1'b1;
                                end
                                default: begin
                                end
                            endcase
                        end
                    end

                    // Zbc (clmul/clmulr/clmulh) & Zbb (min/minu/max/maxu)
                    p_f7_zbc_minmax: begin
                        case (funct3)
                            3'b001: begin
                                if (p_en_zbc) begin
                                    o_z_valid    = 1'b1;
                                    o_z_is_clmul = 1'b1;
                                    o_z_op       = p_zop_clmul;
                                    o_z_rs2_used = 1'b1;
                                end
                            end
                            3'b010: begin
                                if (p_en_zbc) begin
                                    o_z_valid    = 1'b1;
                                    o_z_is_clmul = 1'b1;
                                    o_z_op       = p_zop_clmulr;
                                    o_z_rs2_used = 1'b1;
                                end
                            end
                            3'b011: begin
                                if (p_en_zbc) begin
                                    o_z_valid    = 1'b1;
                                    o_z_is_clmul = 1'b1;
                                    o_z_op       = p_zop_clmulh;
                                    o_z_rs2_used = 1'b1;
                                end
                            end
                            3'b100: begin
                                if (p_en_zbb) begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_min;
                                    o_z_rs2_used = 1'b1;
                                end
                            end
                            3'b101: begin
                                if (p_en_zbb) begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_minu;
                                    o_z_rs2_used = 1'b1;
                                end
                            end
                            3'b110: begin
                                if (p_en_zbb) begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_max;
                                    o_z_rs2_used = 1'b1;
                                end
                            end
                            3'b111: begin
                                if (p_en_zbb) begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_maxu;
                                    o_z_rs2_used = 1'b1;
                                end
                            end
                            default: begin
                            end
                        endcase
                    end

                    // Zbb: rol / ror
                    p_f7_rot: begin
                        if (p_en_zbb) begin
                            case (funct3)
                                3'b001: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_rol;
                                    o_z_rs2_used = 1'b1;
                                end
                                3'b101: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_ror;
                                    o_z_rs2_used = 1'b1;
                                end
                                default: begin
                                end
                            endcase
                        end
                    end

                    // Zbb: zext.h (RV32 ONLY uses OP=0110011)
                    p_f7_add_uw_zext: begin
                        if ((!p_is_rv64) && p_en_zbb && (funct3 == 3'b100) && (rs2_field == p_rs2_zero)) begin
                            o_z_valid = 1'b1;
                            o_z_op    = p_zop_zext_h;
                        end
                    end

                    // Zbs: bclr / bext
                    p_f7_bclr_bext: begin
                        if (p_en_zbs) begin
                            case (funct3)
                                3'b001: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_bclr;
                                    o_z_rs2_used = 1'b1;
                                end
                                3'b101: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_bext;
                                    o_z_rs2_used = 1'b1;
                                end
                                default: begin
                                end
                            endcase
                        end
                    end

                    // Zbs: binv
                    p_f7_binv: begin
                        if (p_en_zbs && (funct3 == 3'b001)) begin
                            o_z_valid    = 1'b1;
                            o_z_op       = p_zop_binv;
                            o_z_rs2_used = 1'b1;
                        end
                    end

                    // Zbs: bset
                    p_f7_bset: begin
                        if (p_en_zbs && (funct3 == 3'b001)) begin
                            o_z_valid    = 1'b1;
                            o_z_op       = p_zop_bset;
                            o_z_rs2_used = 1'b1;
                        end
                    end

                    // Zicond: czero.eqz / czero.nez
                    p_f7_zicond: begin
                        if (p_en_zicond) begin
                            case (funct3)
                                3'b101: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_czero_eqz;
                                    o_z_rs2_used = 1'b1;
                                end
                                3'b111: begin
                                    o_z_valid    = 1'b1;
                                    o_z_op       = p_zop_czero_nez;
                                    o_z_rs2_used = 1'b1;
                                end
                                default: begin
                                end
                            endcase
                        end
                    end

                    default: begin
                    end
                endcase
            end

            // ================================================================
            // OP-IMM (0010011): Unary & Immediate-shift Zbb / Zbs (RV32 & RV64)
            // ================================================================
            p_opc_op_imm: begin
                case (funct3)
                    3'b001: begin
                        // Zbb unary ops: clz / ctz / cpop / sext.b / sext.h
                        if (p_en_zbb) begin
                            case (imm12)
                                p_imm12_clz: begin
                                    o_z_valid = 1'b1;
                                    o_z_op    = p_zop_clz;
                                end
                                p_imm12_ctz: begin
                                    o_z_valid = 1'b1;
                                    o_z_op    = p_zop_ctz;
                                end
                                p_imm12_cpop: begin
                                    o_z_valid = 1'b1;
                                    o_z_op    = p_zop_cpop;
                                end
                                p_imm12_sext_b: begin
                                    o_z_valid = 1'b1;
                                    o_z_op    = p_zop_sext_b;
                                end
                                p_imm12_sext_h: begin
                                    o_z_valid = 1'b1;
                                    o_z_op    = p_zop_sext_h;
                                end
                                default: begin
                                end
                            endcase
                        end

                        // Zbs immediate ops: bclri / binvi / bseti
                        // On RV32, i_inst[25] must be 0 (enforced by shamt_hi_ok).
                        if (p_en_zbs && shamt_hi_ok) begin
                            case (funct6)
                                p_f6_bclri_bexti: begin
                                    o_z_valid   = 1'b1;
                                    o_z_op      = p_zop_bclr;
                                    o_z_use_imm = 1'b1;
                                end
                                p_f6_binvi: begin
                                    o_z_valid   = 1'b1;
                                    o_z_op      = p_zop_binv;
                                    o_z_use_imm = 1'b1;
                                end
                                p_f6_bseti: begin
                                    o_z_valid   = 1'b1;
                                    o_z_op      = p_zop_bset;
                                    o_z_use_imm = 1'b1;
                                end
                                default: begin
                                end
                            endcase
                        end
                    end

                    3'b101: begin
                        // Zbb unary ops: orc.b, rev8 (RV32=0x698, RV64=0x6b8)
                        if (p_en_zbb) begin
                            if (imm12 == p_imm12_orc_b) begin
                                o_z_valid = 1'b1;
                                o_z_op    = p_zop_orc_b;
                            end
                            else if ((p_is_rv64 && (imm12 == p_imm12_rev8_64)) ||
                                     ((!p_is_rv64) && (imm12 == p_imm12_rev8_32))) begin
                                o_z_valid = 1'b1;
                                o_z_op    = p_zop_rev8;
                            end
                            else if ((funct6 == p_f6_rori) && shamt_hi_ok) begin
                                // Zbb immediate rotate: rori (bit 25 must be 0 on RV32)
                                o_z_valid   = 1'b1;
                                o_z_op      = p_zop_ror;
                                o_z_use_imm = 1'b1;
                            end
                        end

                        // Zbs immediate op: bexti (bit 25 must be 0 on RV32)
                        if (p_en_zbs && (funct6 == p_f6_bclri_bexti) && shamt_hi_ok) begin
                            o_z_valid   = 1'b1;
                            o_z_op      = p_zop_bext;
                            o_z_use_imm = 1'b1;
                        end
                    end

                    default: begin
                    end
                endcase
            end

            // ================================================================
            // OP-32 (0111011): RV64-only R-type *W / *.UW + RV64 zext.h
            // ================================================================
            p_opc_op32: begin
                if (p_is_rv64) begin
                    case (funct7)
                        // Zba: add.uw & Zbb: RV64 zext.h
                        p_f7_add_uw_zext: begin
                            if (p_en_zba && (funct3 == 3'b000)) begin
                                o_z_valid    = 1'b1;
                                o_z_op       = p_zop_add_uw;
                                o_z_is_word  = 1'b1;
                                o_z_rs2_used = 1'b1;
                            end
                            else if (p_en_zbb && (funct3 == 3'b100) && (rs2_field == p_rs2_zero)) begin
                                o_z_valid = 1'b1;
                                o_z_op    = p_zop_zext_h;
                            end
                        end

                        // Zba: sh1add.uw / sh2add.uw / sh3add.uw
                        p_f7_shadd: begin
                            if (p_en_zba) begin
                                case (funct3)
                                    3'b010: begin
                                        o_z_valid    = 1'b1;
                                        o_z_op       = p_zop_sh1add;
                                        o_z_is_word  = 1'b1;
                                        o_z_rs2_used = 1'b1;
                                    end
                                    3'b100: begin
                                        o_z_valid    = 1'b1;
                                        o_z_op       = p_zop_sh2add;
                                        o_z_is_word  = 1'b1;
                                        o_z_rs2_used = 1'b1;
                                    end
                                    3'b110: begin
                                        o_z_valid    = 1'b1;
                                        o_z_op       = p_zop_sh3add;
                                        o_z_is_word  = 1'b1;
                                        o_z_rs2_used = 1'b1;
                                    end
                                    default: begin
                                    end
                                endcase
                            end
                        end

                        // Zbb: rolw / rorw
                        p_f7_rot: begin
                            if (p_en_zbb) begin
                                case (funct3)
                                    3'b001: begin
                                        o_z_valid    = 1'b1;
                                        o_z_op       = p_zop_rol;
                                        o_z_is_word  = 1'b1;
                                        o_z_rs2_used = 1'b1;
                                    end
                                    3'b101: begin
                                        o_z_valid    = 1'b1;
                                        o_z_op       = p_zop_ror;
                                        o_z_is_word  = 1'b1;
                                        o_z_rs2_used = 1'b1;
                                    end
                                    default: begin
                                    end
                                endcase
                            end
                        end

                        default: begin
                        end
                    endcase
                end
            end

            // ================================================================
            // OP-IMM-32 (0011011): RV64-only slli.uw / clzw / ctzw / cpopw / roriw
            // ================================================================
            p_opc_op_imm32: begin
                if (p_is_rv64) begin
                    case (funct3)
                        3'b001: begin
                            // Zba: slli.uw (6-bit shamt in i_inst[25:20])
                            if (p_en_zba && (funct6 == p_f6_slli_uw)) begin
                                o_z_valid   = 1'b1;
                                o_z_op      = p_zop_slli_uw;
                                o_z_is_word = 1'b1;
                                o_z_use_imm = 1'b1;
                            end
                            // Zbb: clzw / ctzw / cpopw
                            else if (p_en_zbb) begin
                                case (imm12)
                                    p_imm12_clz: begin
                                        o_z_valid   = 1'b1;
                                        o_z_op      = p_zop_clz;
                                        o_z_is_word = 1'b1;
                                    end
                                    p_imm12_ctz: begin
                                        o_z_valid   = 1'b1;
                                        o_z_op      = p_zop_ctz;
                                        o_z_is_word = 1'b1;
                                    end
                                    p_imm12_cpop: begin
                                        o_z_valid   = 1'b1;
                                        o_z_op      = p_zop_cpop;
                                        o_z_is_word = 1'b1;
                                    end
                                    default: begin
                                    end
                                endcase
                            end
                        end

                        3'b101: begin
                            // Zbb: roriw (5-bit shamt, bit 25 must be 0 -> funct7==0110000)
                            if (p_en_zbb && (funct7 == p_f7_rot)) begin
                                o_z_valid   = 1'b1;
                                o_z_op      = p_zop_ror;
                                o_z_is_word = 1'b1;
                                o_z_use_imm = 1'b1;
                            end
                        end

                        default: begin
                        end
                    endcase
                end
            end

            default: begin
            end
        endcase
    end

endmodule

`default_nettype wire
