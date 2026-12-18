`default_nettype none

// ============================================================================
// Module: p8_decoder_lane
// Description: Single-lane pure-integer RV64IMAC / RV32IMAC instruction decoder.
//              Parameterized by P_XLEN (64 or 32; default p8_pkg::p_xlen).
//              In RV64 mode (P_XLEN == 64), RVC instructions arrive
//              pre-decompressed as 32-bit inst with i_slot.is_rvc asserted.
//              In RV32 mode (P_XLEN == 32), supports both pre-decompressed
//              32-bit instructions and raw 16-bit RV32C encodings (C.JAL on Q1
//              funct3=001, illegal C.LD/C.SD/C.LDSP/C.SDSP, shamt[5]==0 check),
//              and marks RV64-only 32-bit opcodes/sizes/shifts as illegal.
//              Any floating-point opcode (LOAD-FP, STORE-FP, MADD/MSUB/NMSUB/
//              NMADD, OP-FP) or unrecognized encoding raises Illegal
//              Instruction (exc_valid=1, exc_cause=2).
//              Marks CSR, FENCE, FENCE.I, SFENCE.VMA, ECALL, EBREAK, MRET,
//              SRET, and WFI with is_serial=1.
// ============================================================================
module p8_decoder_lane #(
    parameter int P_XLEN          = p8_pkg::p_xlen,
    parameter int P_ENABLE_ZBA    = p8_pkg::p_enable_zba,
    parameter int P_ENABLE_ZBB    = p8_pkg::p_enable_zbb,
    parameter int P_ENABLE_ZBS    = p8_pkg::p_enable_zbs,
    parameter int P_ENABLE_ZBC    = p8_pkg::p_enable_zbc,
    parameter int P_ENABLE_ZICOND = p8_pkg::p_enable_zicond
) (
    input  wire p8_pkg::fetch_slot_t i_slot,
    output p8_pkg::dec_uop_t    o_uop,
    output logic                o_is_zero_mv,
    output logic                o_is_late_alu_ok
);

    localparam int          p_xlen              = P_XLEN;
    localparam logic [3:0]  p_exc_illegal_inst  = 4'd2;
    localparam logic [4:0]  p_reg_zero          = 5'd0;

    // RV64IMAC / RV32IMAC base opcodes
    localparam logic [6:0]  p_op_lui            = 7'b0110111;
    localparam logic [6:0]  p_op_auipc          = 7'b0010111;
    localparam logic [6:0]  p_op_jal            = 7'b1101111;
    localparam logic [6:0]  p_op_jalr           = 7'b1100111;
    localparam logic [6:0]  p_op_branch         = 7'b1100011;
    localparam logic [6:0]  p_op_load           = 7'b0000011;
    localparam logic [6:0]  p_op_store          = 7'b0100011;
    localparam logic [6:0]  p_op_imm            = 7'b0010011;
    localparam logic [6:0]  p_op_imm32          = 7'b0011011;
    localparam logic [6:0]  p_op_reg            = 7'b0110011;
    localparam logic [6:0]  p_op_reg32          = 7'b0111011;
    localparam logic [6:0]  p_op_misc_mem       = 7'b0001111;
    localparam logic [6:0]  p_op_amo            = 7'b0101111;
    localparam logic [6:0]  p_op_system         = 7'b1110011;

    // Floating-point opcodes (explicitly illegal in pure-integer RV64IMAC/RV32IMAC)
    localparam logic [6:0]  p_op_load_fp        = 7'b0000111;
    localparam logic [6:0]  p_op_store_fp       = 7'b0100111;
    localparam logic [6:0]  p_op_madd           = 7'b1000011;
    localparam logic [6:0]  p_op_msub           = 7'b1000111;
    localparam logic [6:0]  p_op_nmsub          = 7'b1001011;
    localparam logic [6:0]  p_op_nmadd          = 7'b1001111;
    localparam logic [6:0]  p_op_fp             = 7'b1010011;

    // System exact encodings
    localparam logic [31:0] p_inst_ecall        = 32'h0000_0073;
    localparam logic [31:0] p_inst_ebreak       = 32'h0010_0073;
    localparam logic [31:0] p_inst_mret         = 32'h3020_0073;
    localparam logic [31:0] p_inst_sret         = 32'h1020_0073;
    localparam logic [31:0] p_inst_wfi          = 32'h1050_0073;

    // ------------------------------------------------------------------------
    // Optional RV32C raw 16-bit decompressor (P_XLEN == 32 only)
    // In RV64 mode (P_XLEN == 64), pass i_slot.inst straight through with zero
    // added logic or delay.
    // ------------------------------------------------------------------------
    logic [31:0] inst;
    logic        rvc_illegal;

    generate
        if (P_XLEN == 64) begin : g_inst_64
            assign inst        = i_slot.inst;
            assign rvc_illegal = 1'b0;
        end
        else begin : g_inst_32
            logic        is_raw_rvc;
            logic [15:0] c_inst;
            logic [4:0]  c_rd;
            logic [4:0]  c_rs2;
            logic [4:0]  c_rd_p;
            logic [4:0]  c_rs1_p;
            logic [11:0] c_ci_imm;
            logic [11:0] c_addi4spn_imm;
            logic [11:0] c_addi16sp_imm;
            logic [11:0] c_lw_sw_imm;
            logic [11:0] c_lwsp_imm;
            logic [11:0] c_swsp_imm;
            logic [20:1] c_j_imm;
            logic [12:1] c_b_imm;
            logic [31:0] rvc_exp_inst;
            logic        rvc_exp_illegal;

            assign is_raw_rvc     = i_slot.is_rvc && (i_slot.inst[1:0] != 2'b11);
            assign c_inst         = i_slot.inst[15:0];
            assign c_rd           = c_inst[11:7];
            assign c_rs2          = c_inst[6:2];
            assign c_rd_p         = {2'b01, c_inst[4:2]};
            assign c_rs1_p        = {2'b01, c_inst[9:7]};
            assign c_ci_imm       = {{6{c_inst[12]}}, c_inst[12], c_inst[6:2]};
            assign c_addi4spn_imm = {2'b00, c_inst[10:7], c_inst[12:11], c_inst[5], c_inst[6], 2'b00};
            assign c_addi16sp_imm = {{2{c_inst[12]}}, c_inst[12], c_inst[4:3], c_inst[5], c_inst[2], c_inst[6], 4'd0};
            assign c_lw_sw_imm    = {5'd0, c_inst[5], c_inst[12:10], c_inst[6], 2'b00};
            assign c_lwsp_imm     = {4'd0, c_inst[3:2], c_inst[12], c_inst[6:4], 2'b00};
            assign c_swsp_imm     = {4'd0, c_inst[8:7], c_inst[12:9], 2'b00};
            assign c_j_imm        = {{9{c_inst[12]}}, c_inst[12], c_inst[8], c_inst[10:9], c_inst[6],
                                     c_inst[7], c_inst[2], c_inst[11], c_inst[5:3]};
            assign c_b_imm        = {{4{c_inst[12]}}, c_inst[12], c_inst[6:5], c_inst[2],
                                     c_inst[11:10], c_inst[4:3]};

            always_comb begin
                rvc_exp_inst    = 32'h0000_0000;
                rvc_exp_illegal = 1'b0;

                case (c_inst[1:0])
                    // Quadrant 0
                    2'b00: begin
                        case (c_inst[15:13])
                            3'b000: begin
                                // C.ADDI4SPN
                                if (c_inst[12:5] == 8'd0) begin
                                    rvc_exp_illegal = 1'b1;
                                end
                                else begin
                                    rvc_exp_inst = {c_addi4spn_imm, 5'd2, 3'b000, c_rd_p, p_op_imm};
                                end
                            end
                            3'b010: begin
                                // C.LW
                                rvc_exp_inst = {c_lw_sw_imm, c_rs1_p, 3'b010, c_rd_p, p_op_load};
                            end
                            3'b110: begin
                                // C.SW
                                rvc_exp_inst = {c_lw_sw_imm[11:5], c_rd_p, c_rs1_p, 3'b010, c_lw_sw_imm[4:0], p_op_store};
                            end
                            default: begin
                                // 3'b011 (C.LD/C.FLW), 3'b111 (C.SD/C.FSW), FP/reserved -> illegal in RV32IMAC
                                rvc_exp_illegal = 1'b1;
                            end
                        endcase
                    end

                    // Quadrant 1
                    2'b01: begin
                        case (c_inst[15:13])
                            3'b000: begin
                                // C.NOP / C.ADDI
                                rvc_exp_inst = {c_ci_imm, c_rd, 3'b000, c_rd, p_op_imm};
                            end
                            3'b001: begin
                                // C.JAL (RV32C): jal x1, offset
                                rvc_exp_inst = {c_j_imm[20], c_j_imm[10:1], c_j_imm[11], c_j_imm[19:12], 5'd1, p_op_jal};
                            end
                            3'b010: begin
                                // C.LI
                                rvc_exp_inst = {c_ci_imm, 5'd0, 3'b000, c_rd, p_op_imm};
                            end
                            3'b011: begin
                                // C.ADDI16SP / C.LUI
                                if ({c_inst[12], c_inst[6:2]} == 6'd0) begin
                                    rvc_exp_illegal = 1'b1;
                                end
                                else if (c_rd == 5'd2) begin
                                    rvc_exp_inst = {c_addi16sp_imm, 5'd2, 3'b000, 5'd2, p_op_imm};
                                end
                                else begin
                                    rvc_exp_inst = {{14{c_inst[12]}}, c_inst[12], c_inst[6:2], c_rd, p_op_lui};
                                end
                            end
                            3'b100: begin
                                case (c_inst[11:10])
                                    2'b00: begin
                                        // C.SRLI: shamt[5] must be 0 in RV32C
                                        if (c_inst[12]) begin
                                            rvc_exp_illegal = 1'b1;
                                        end
                                        else begin
                                            rvc_exp_inst = {7'b0000000, c_inst[6:2], c_rs1_p, 3'b101, c_rs1_p, p_op_imm};
                                        end
                                    end
                                    2'b01: begin
                                        // C.SRAI: shamt[5] must be 0 in RV32C
                                        if (c_inst[12]) begin
                                            rvc_exp_illegal = 1'b1;
                                        end
                                        else begin
                                            rvc_exp_inst = {7'b0100000, c_inst[6:2], c_rs1_p, 3'b101, c_rs1_p, p_op_imm};
                                        end
                                    end
                                    2'b10: begin
                                        // C.ANDI
                                        rvc_exp_inst = {c_ci_imm, c_rs1_p, 3'b111, c_rs1_p, p_op_imm};
                                    end
                                    2'b11: begin
                                        if (c_inst[12]) begin
                                            // C.SUBW / C.ADDW -> illegal in RV32C
                                            rvc_exp_illegal = 1'b1;
                                        end
                                        else begin
                                            case (c_inst[6:5])
                                                2'b00: rvc_exp_inst = {7'b0100000, c_rd_p, c_rs1_p, 3'b000, c_rs1_p, p_op_reg};
                                                2'b01: rvc_exp_inst = {7'b0000000, c_rd_p, c_rs1_p, 3'b100, c_rs1_p, p_op_reg};
                                                2'b10: rvc_exp_inst = {7'b0000000, c_rd_p, c_rs1_p, 3'b110, c_rs1_p, p_op_reg};
                                                2'b11: rvc_exp_inst = {7'b0000000, c_rd_p, c_rs1_p, 3'b111, c_rs1_p, p_op_reg};
                                            endcase
                                        end
                                    end
                                endcase
                            end
                            3'b101: begin
                                // C.J: jal x0, offset
                                rvc_exp_inst = {c_j_imm[20], c_j_imm[10:1], c_j_imm[11], c_j_imm[19:12], 5'd0, p_op_jal};
                            end
                            3'b110: begin
                                // C.BEQZ
                                rvc_exp_inst = {c_b_imm[12], c_b_imm[10:5], 5'd0, c_rs1_p, 3'b000, c_b_imm[4:1], c_b_imm[11], p_op_branch};
                            end
                            3'b111: begin
                                // C.BNEZ
                                rvc_exp_inst = {c_b_imm[12], c_b_imm[10:5], 5'd0, c_rs1_p, 3'b001, c_b_imm[4:1], c_b_imm[11], p_op_branch};
                            end
                        endcase
                    end

                    // Quadrant 2
                    2'b10: begin
                        case (c_inst[15:13])
                            3'b000: begin
                                // C.SLLI: shamt[5] must be 0 in RV32C
                                if (c_inst[12]) begin
                                    rvc_exp_illegal = 1'b1;
                                end
                                else begin
                                    rvc_exp_inst = {7'b0000000, c_inst[6:2], c_rd, 3'b001, c_rd, p_op_imm};
                                end
                            end
                            3'b010: begin
                                // C.LWSP (rd != 0)
                                if (c_rd == 5'd0) begin
                                    rvc_exp_illegal = 1'b1;
                                end
                                else begin
                                    rvc_exp_inst = {c_lwsp_imm, 5'd2, 3'b010, c_rd, p_op_load};
                                end
                            end
                            3'b100: begin
                                if (!c_inst[12]) begin
                                    if (c_rs2 == 5'd0) begin
                                        if (c_rd == 5'd0) begin
                                            rvc_exp_illegal = 1'b1;
                                        end
                                        else begin
                                            // C.JR
                                            rvc_exp_inst = {12'd0, c_rd, 3'b000, 5'd0, p_op_jalr};
                                        end
                                    end
                                    else begin
                                        // C.MV
                                        rvc_exp_inst = {7'b0000000, c_rs2, 5'd0, 3'b000, c_rd, p_op_reg};
                                    end
                                end
                                else begin
                                    if (c_rs2 == 5'd0) begin
                                        if (c_rd == 5'd0) begin
                                            // C.EBREAK
                                            rvc_exp_inst = p_inst_ebreak;
                                        end
                                        else begin
                                            // C.JALR
                                            rvc_exp_inst = {12'd0, c_rd, 3'b000, 5'd1, p_op_jalr};
                                        end
                                    end
                                    else begin
                                        // C.ADD
                                        rvc_exp_inst = {7'b0000000, c_rs2, c_rd, 3'b000, c_rd, p_op_reg};
                                    end
                                end
                            end
                            3'b110: begin
                                // C.SWSP
                                rvc_exp_inst = {c_swsp_imm[11:5], c_rs2, 5'd2, 3'b010, c_swsp_imm[4:0], p_op_store};
                            end
                            default: begin
                                // 3'b011 (C.LDSP/C.FLWSP), 3'b111 (C.SDSP/C.FSWSP), FP/reserved -> illegal in RV32IMAC
                                rvc_exp_illegal = 1'b1;
                            end
                        endcase
                    end

                    default: begin
                        rvc_exp_illegal = 1'b1;
                    end
                endcase
            end

            assign inst        = is_raw_rvc ? rvc_exp_inst    : i_slot.inst;
            assign rvc_illegal = is_raw_rvc ? rvc_exp_illegal : 1'b0;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Instruction field extraction
    // ------------------------------------------------------------------------
    logic [6:0]  opcode;
    logic [4:0]  rd;
    logic [2:0]  funct3;
    logic [4:0]  rs1;
    logic [4:0]  rs2;
    logic [6:0]  funct7;
    logic [4:0]  funct5;
    logic [11:0] csr_addr;

    assign opcode   = inst[6:0];
    assign rd       = inst[11:7];
    assign funct3   = inst[14:12];
    assign rs1      = inst[19:15];
    assign rs2      = inst[24:20];
    assign funct7   = inst[31:25];
    assign funct5   = inst[31:27];
    assign csr_addr = inst[31:20];

    logic rs1_nz;
    logic rs2_nz;
    logic rd_nz;

    assign rs1_nz = (rs1 != p_reg_zero);
    assign rs2_nz = (rs2 != p_reg_zero);
    assign rd_nz  = (rd  != p_reg_zero);

    // ------------------------------------------------------------------------
    // Pre-decoded helper predicates for flat LUT depth
    // ------------------------------------------------------------------------
    logic is_funct7_zero;
    logic is_funct7_sub;
    logic is_funct7_muldiv;
    logic is_shift_imm_zero;
    logic is_shift_imm_sra;
    logic is_amo_op_valid;
    logic is_amo_size_valid;
    logic is_amo_lr;
    logic is_sfence_vma;

    assign is_funct7_zero   = (funct7 == 7'b0000000);
    assign is_funct7_sub    = (funct7 == 7'b0100000);
    assign is_funct7_muldiv = (funct7 == 7'b0000001);

    generate
        if (P_XLEN == 64) begin : g_pred_64
            logic [5:0] funct6;
            assign funct6            = inst[31:26];
            assign is_shift_imm_zero = (funct6 == 6'b000000);
            assign is_shift_imm_sra  = (funct6 == 6'b010000);
            assign is_amo_size_valid = (funct3 == 3'b010) || (funct3 == 3'b011);
        end
        else begin : g_pred_32
            assign is_shift_imm_zero = is_funct7_zero;
            assign is_shift_imm_sra  = is_funct7_sub;
            assign is_amo_size_valid = (funct3 == 3'b010);
        end
    endgenerate

    assign is_amo_lr       = (funct5 == 5'b00010);
    assign is_amo_op_valid = (funct5[1:0] == 2'b00)
                          || ((funct5[4:2] == 3'b000) && ((!funct5[1]) || funct5[0] || (!rs2_nz)));

    assign is_sfence_vma = (funct7 == 7'b0001001) && !rd_nz;

    // ------------------------------------------------------------------------
    // Main combinational decode (don't-care defaults on gated sub-op fields)
    // ------------------------------------------------------------------------
    localparam logic [2:0] p_imm_i   = 3'd0;
    localparam logic [2:0] p_imm_s   = 3'd1;
    localparam logic [2:0] p_imm_b   = 3'd2;
    localparam logic [2:0] p_imm_u   = 3'd3;
    localparam logic [2:0] p_imm_j   = 3'd4;
    localparam logic [2:0] p_imm_csr = 3'd5;

    p8_pkg::fu_type_t   dec_fu;
    p8_pkg::alu_op_t    dec_alu_op;
    p8_pkg::bru_op_t    dec_bru_op;
    logic               dec_is_word_op;
    logic               dec_is_load;
    logic               dec_is_store;
    logic               dec_is_amo;
    logic               dec_mem_unsigned;
    p8_pkg::mem_size_t  dec_mem_size;
    logic [1:0]         dec_csr_op;
    logic               dec_csr_use_imm;
    p8_pkg::sys_op_t    dec_sys_op;
    logic               dec_is_serial;
    logic               dec_rs1_re;
    logic               dec_rs2_re;
    logic               dec_rd_we;
    logic               dec_use_imm;
    logic [2:0]         dec_imm_fmt;
    logic [p_xlen-1:0]  dec_imm;
    logic               dec_illegal;

    // Direct bit-mapped load/store/AMO size & signedness (0 LUTs)
    assign dec_mem_size     = p8_pkg::mem_size_t'({1'b0, funct3[1:0]});
    assign dec_mem_unsigned = funct3[2];
    assign dec_csr_use_imm  = funct3[2];

    always_comb begin
        dec_fu         = p8_pkg::FU_NONE;
        dec_alu_op     = p8_pkg::alu_op_t'('x);
        dec_bru_op     = p8_pkg::bru_op_t'('x);
        dec_is_word_op = 1'b0;
        dec_is_load    = 1'b0;
        dec_is_store   = 1'b0;
        dec_is_amo     = 1'b0;
        dec_csr_op     = 2'b00;
        dec_sys_op     = p8_pkg::sys_op_t'('x);
        dec_is_serial  = 1'b0;
        dec_rs1_re     = 1'b0;
        dec_rs2_re     = 1'b0;
        dec_rd_we      = 1'b0;
        dec_use_imm    = 1'b0;
        dec_imm_fmt    = 3'bxxx;
        dec_illegal    = 1'b0;

        if (rvc_illegal || (opcode[1:0] != 2'b11)) begin
            dec_illegal = 1'b1;
        end
        else begin
            case (opcode[6:2])
                p_op_lui[6:2]: begin
                    dec_fu      = p8_pkg::FU_ALU;
                    dec_alu_op  = p8_pkg::ALU_LUI;
                    dec_rd_we   = rd_nz;
                    dec_use_imm = 1'b1;
                    dec_imm_fmt = p_imm_u;
                end

                p_op_auipc[6:2]: begin
                    dec_fu      = p8_pkg::FU_ALU;
                    dec_alu_op  = p8_pkg::ALU_AUIPC;
                    dec_rd_we   = rd_nz;
                    dec_use_imm = 1'b1;
                    dec_imm_fmt = p_imm_u;
                end

                p_op_jal[6:2]: begin
                    dec_fu      = p8_pkg::FU_BRU;
                    dec_bru_op  = p8_pkg::BR_JAL;
                    dec_rd_we   = rd_nz;
                    dec_use_imm = 1'b1;
                    dec_imm_fmt = p_imm_j;
                end

                p_op_jalr[6:2]: begin
                    if (funct3 == 3'b000) begin
                        dec_fu      = p8_pkg::FU_BRU;
                        dec_bru_op  = p8_pkg::BR_JALR;
                        dec_rs1_re  = rs1_nz;
                        dec_rd_we   = rd_nz;
                        dec_use_imm = 1'b1;
                        dec_imm_fmt = p_imm_i;
                    end
                    else begin
                        dec_illegal = 1'b1;
                    end
                end

                p_op_branch[6:2]: begin
                    dec_fu      = p8_pkg::FU_BRU;
                    dec_rs1_re  = rs1_nz;
                    dec_rs2_re  = rs2_nz;
                    dec_use_imm = 1'b1;
                    dec_imm_fmt = p_imm_b;

                    unique case (funct3)
                        3'b000: dec_bru_op = p8_pkg::BR_BEQ;
                        3'b001: dec_bru_op = p8_pkg::BR_BNE;
                        3'b100: dec_bru_op = p8_pkg::BR_BLT;
                        3'b101: dec_bru_op = p8_pkg::BR_BGE;
                        3'b110: dec_bru_op = p8_pkg::BR_BLTU;
                        3'b111: dec_bru_op = p8_pkg::BR_BGEU;
                        default: begin
                            dec_illegal = 1'b1;
                        end
                    endcase
                end

                p_op_load[6:2]: begin
                    dec_fu      = p8_pkg::FU_LSU;
                    dec_is_load = 1'b1;
                    dec_rs1_re  = rs1_nz;
                    dec_rd_we   = rd_nz;
                    dec_use_imm = 1'b1;
                    dec_imm_fmt = p_imm_i;

                    if (P_XLEN == 64) begin
                        if (funct3 == 3'b111) begin
                            dec_illegal = 1'b1;
                        end
                    end
                    else begin
                        if ((funct3 == 3'b011) || (funct3 == 3'b110) || (funct3 == 3'b111)) begin
                            dec_illegal = 1'b1;
                        end
                    end
                end

                p_op_store[6:2]: begin
                    dec_fu       = p8_pkg::FU_LSU;
                    dec_is_store = 1'b1;
                    dec_rs1_re   = rs1_nz;
                    dec_rs2_re   = rs2_nz;
                    dec_use_imm  = 1'b1;
                    dec_imm_fmt  = p_imm_s;

                    if (P_XLEN == 64) begin
                        if (funct3[2]) begin
                            dec_illegal = 1'b1;
                        end
                    end
                    else begin
                        if (funct3[2] || (funct3[1:0] == 2'b11)) begin
                            dec_illegal = 1'b1;
                        end
                    end
                end

                p_op_imm[6:2]: begin
                    dec_fu      = p8_pkg::FU_ALU;
                    dec_rs1_re  = rs1_nz;
                    dec_rd_we   = rd_nz;
                    dec_use_imm = 1'b1;
                    dec_imm_fmt = p_imm_i;

                    unique case (funct3)
                        3'b000: dec_alu_op = p8_pkg::ALU_ADD;
                        3'b010: dec_alu_op = p8_pkg::ALU_SLT;
                        3'b011: dec_alu_op = p8_pkg::ALU_SLTU;
                        3'b100: dec_alu_op = p8_pkg::ALU_XOR;
                        3'b110: dec_alu_op = p8_pkg::ALU_OR;
                        3'b111: dec_alu_op = p8_pkg::ALU_AND;
                        3'b001: begin
                            dec_alu_op = p8_pkg::ALU_SLL;
                            if (!is_shift_imm_zero) begin
                                dec_illegal = 1'b1;
                            end
                        end
                        3'b101: begin
                            dec_alu_op = is_shift_imm_sra ? p8_pkg::ALU_SRA : p8_pkg::ALU_SRL;
                            if ((!is_shift_imm_zero) && (!is_shift_imm_sra)) begin
                                dec_illegal = 1'b1;
                            end
                        end
                    endcase
                end

                p_op_imm32[6:2]: begin
                    if (P_XLEN == 64) begin
                        dec_fu         = p8_pkg::FU_ALU;
                        dec_is_word_op = 1'b1;
                        dec_rs1_re     = rs1_nz;
                        dec_rd_we      = rd_nz;
                        dec_use_imm    = 1'b1;
                        dec_imm_fmt    = p_imm_i;

                        unique case (funct3)
                            3'b000: dec_alu_op = p8_pkg::ALU_ADD;
                            3'b001: begin
                                dec_alu_op = p8_pkg::ALU_SLL;
                                if (!is_funct7_zero) begin
                                    dec_illegal = 1'b1;
                                end
                            end
                            3'b101: begin
                                dec_alu_op = is_funct7_sub ? p8_pkg::ALU_SRA : p8_pkg::ALU_SRL;
                                if ((!is_funct7_zero) && (!is_funct7_sub)) begin
                                    dec_illegal = 1'b1;
                                end
                            end
                            default: begin
                                dec_illegal = 1'b1;
                            end
                        endcase
                    end
                    else begin
                        dec_illegal = 1'b1;
                    end
                end

                p_op_reg[6:2]: begin
                    dec_rs1_re = rs1_nz;
                    dec_rs2_re = rs2_nz;
                    dec_rd_we  = rd_nz;

                    if (is_funct7_muldiv) begin
                        dec_fu = funct3[2] ? p8_pkg::FU_DIV : p8_pkg::FU_MUL;
                    end
                    else if (is_funct7_zero) begin
                        dec_fu = p8_pkg::FU_ALU;
                        unique case (funct3)
                            3'b000: dec_alu_op = p8_pkg::ALU_ADD;
                            3'b001: dec_alu_op = p8_pkg::ALU_SLL;
                            3'b010: dec_alu_op = p8_pkg::ALU_SLT;
                            3'b011: dec_alu_op = p8_pkg::ALU_SLTU;
                            3'b100: dec_alu_op = p8_pkg::ALU_XOR;
                            3'b101: dec_alu_op = p8_pkg::ALU_SRL;
                            3'b110: dec_alu_op = p8_pkg::ALU_OR;
                            3'b111: dec_alu_op = p8_pkg::ALU_AND;
                        endcase
                    end
                    else if (is_funct7_sub) begin
                        dec_fu = p8_pkg::FU_ALU;
                        if (funct3 == 3'b000) begin
                            dec_alu_op = p8_pkg::ALU_SUB;
                        end
                        else if (funct3 == 3'b101) begin
                            dec_alu_op = p8_pkg::ALU_SRA;
                        end
                        else begin
                            dec_illegal = 1'b1;
                        end
                    end
                    else begin
                        dec_illegal = 1'b1;
                    end
                end

                p_op_reg32[6:2]: begin
                    if (P_XLEN == 64) begin
                        dec_is_word_op = 1'b1;
                        dec_rs1_re     = rs1_nz;
                        dec_rs2_re     = rs2_nz;
                        dec_rd_we      = rd_nz;

                        if (is_funct7_muldiv) begin
                            if (funct3 == 3'b000) begin
                                dec_fu = p8_pkg::FU_MUL;
                            end
                            else if (funct3[2] == 1'b1) begin
                                dec_fu = p8_pkg::FU_DIV;
                            end
                            else begin
                                dec_illegal = 1'b1;
                            end
                        end
                        else if (is_funct7_zero) begin
                            dec_fu = p8_pkg::FU_ALU;
                            unique case (funct3)
                                3'b000: dec_alu_op = p8_pkg::ALU_ADD;
                                3'b001: dec_alu_op = p8_pkg::ALU_SLL;
                                3'b101: dec_alu_op = p8_pkg::ALU_SRL;
                                default: begin
                                    dec_illegal = 1'b1;
                                end
                            endcase
                        end
                        else if (is_funct7_sub) begin
                            dec_fu = p8_pkg::FU_ALU;
                            if (funct3 == 3'b000) begin
                                dec_alu_op = p8_pkg::ALU_SUB;
                            end
                            else if (funct3 == 3'b101) begin
                                dec_alu_op = p8_pkg::ALU_SRA;
                            end
                            else begin
                                dec_illegal = 1'b1;
                            end
                        end
                        else begin
                            dec_illegal = 1'b1;
                        end
                    end
                    else begin
                        dec_illegal = 1'b1;
                    end
                end

                p_op_misc_mem[6:2]: begin
                    if (funct3[2:1] == 2'b00) begin
                        dec_fu        = p8_pkg::FU_SYS;
                        dec_sys_op    = funct3[0] ? p8_pkg::SYS_FENCE_I : p8_pkg::SYS_FENCE;
                        dec_is_serial = 1'b1;
                    end
                    else begin
                        dec_illegal = 1'b1;
                    end
                end

                p_op_amo[6:2]: begin
                    if (is_amo_size_valid && is_amo_op_valid) begin
                        dec_fu       = p8_pkg::FU_LSU;
                        dec_is_amo   = 1'b1;
                        dec_rs1_re   = rs1_nz;
                        dec_rs2_re   = (!is_amo_lr) && rs2_nz;
                        dec_rd_we    = rd_nz;
                    end
                    else begin
                        dec_illegal = 1'b1;
                    end
                end

                p_op_system[6:2]: begin
                    if (funct3 == 3'b000) begin
                        dec_fu        = p8_pkg::FU_SYS;
                        dec_is_serial = 1'b1;
                        if ((!rs1_nz) && (!rd_nz)) begin
                            case (csr_addr)
                                12'h000: dec_sys_op = p8_pkg::SYS_ECALL;
                                12'h001: dec_sys_op = p8_pkg::SYS_EBREAK;
                                12'h302: dec_sys_op = p8_pkg::SYS_MRET;
                                12'h102: dec_sys_op = p8_pkg::SYS_SRET;
                                12'h105: dec_sys_op = p8_pkg::SYS_NONE;
                                default: begin
                                    if (is_sfence_vma) begin
                                        dec_sys_op = p8_pkg::SYS_SFENCE_VMA;
                                    end
                                    else begin
                                        dec_illegal = 1'b1;
                                    end
                                end
                            endcase
                        end
                        else if (is_sfence_vma) begin
                            dec_sys_op = p8_pkg::SYS_SFENCE_VMA;
                            dec_rs1_re = rs1_nz;
                            dec_rs2_re = rs2_nz;
                        end
                        else begin
                            dec_illegal = 1'b1;
                        end
                    end
                    else if (funct3 != 3'b100) begin
                        dec_fu        = p8_pkg::FU_CSR;
                        dec_csr_op    = funct3[1:0];
                        dec_is_serial = 1'b1;
                        dec_rs1_re    = (!funct3[2]) && rs1_nz;
                        dec_rd_we     = rd_nz;
                        dec_use_imm   = funct3[2];
                        dec_imm_fmt   = p_imm_csr;
                    end
                    else begin
                        dec_illegal = 1'b1;
                    end
                end

                default: begin
                    dec_illegal = 1'b1;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // Shared bit-slice immediate builder (collapses 6x64-bit muxes)
    // ------------------------------------------------------------------------
    logic imm_sign;
    logic imm_sel_u;
    logic imm_sel_uj;

    assign imm_sign   = (dec_imm_fmt == p_imm_csr) ? 1'b0 : inst[31];
    assign imm_sel_u  = (dec_imm_fmt == p_imm_u);
    assign imm_sel_uj = imm_sel_u || (dec_imm_fmt == p_imm_j);

    always_comb begin
        if (P_XLEN == 64) begin
            dec_imm[p_xlen-1:32] = {(p_xlen - 32){imm_sign}};
        end
        dec_imm[31:20] = imm_sel_u  ? inst[31:20] : {12{imm_sign}};
        dec_imm[19:12] = imm_sel_uj ? inst[19:12] : {8{imm_sign}};

        unique case (dec_imm_fmt)
            p_imm_i, p_imm_s: dec_imm[11] = inst[31];
            p_imm_b:          dec_imm[11] = inst[7];
            p_imm_j:          dec_imm[11] = inst[20];
            p_imm_u, p_imm_csr: dec_imm[11] = 1'b0;
            default:          dec_imm[11] = 1'bx;
        endcase

        dec_imm[10:5] = (imm_sel_u || (dec_imm_fmt == p_imm_csr)) ? 6'd0 : inst[30:25];

        unique case (dec_imm_fmt)
            p_imm_i, p_imm_j: dec_imm[4:1] = inst[24:21];
            p_imm_s, p_imm_b: dec_imm[4:1] = inst[11:8];
            p_imm_u:          dec_imm[4:1] = 4'd0;
            p_imm_csr:        dec_imm[4:1] = rs1[4:1];
            default:          dec_imm[4:1] = 4'bxxxx;
        endcase

        unique case (dec_imm_fmt)
            p_imm_i:                  dec_imm[0] = inst[20];
            p_imm_s:                  dec_imm[0] = inst[7];
            p_imm_csr:                dec_imm[0] = rs1[0];
            p_imm_b, p_imm_u, p_imm_j: dec_imm[0] = 1'b0;
            default:                  dec_imm[0] = 1'bx;
        endcase
    end

    // ------------------------------------------------------------------------
    // Optional Z-Family Extension Decoder (Zba, Zbb, Zbs, Zbc, Zicond)
    // Parameter-gated to 0 gates when all P_ENABLE_Z* == 0.
    // ------------------------------------------------------------------------
    localparam bit p_has_any_zext = (P_ENABLE_ZBA != 0) || (P_ENABLE_ZBB != 0)
                                 || (P_ENABLE_ZBS != 0) || (P_ENABLE_ZBC != 0)
                                 || (P_ENABLE_ZICOND != 0);
    logic       z_valid;
    logic       z_is_clmul;
    logic [4:0] z_op;
    logic       z_is_word;
    logic       z_use_imm;
    logic [5:0] z_shamt;
    logic       z_rs2_used;

    generate
        if (p_has_any_zext) begin : g_zext_dec
            p8_zext_dec #(
                .P_XLEN          (P_XLEN),
                .P_ENABLE_ZBA    (P_ENABLE_ZBA),
                .P_ENABLE_ZBB    (P_ENABLE_ZBB),
                .P_ENABLE_ZBS    (P_ENABLE_ZBS),
                .P_ENABLE_ZBC    (P_ENABLE_ZBC),
                .P_ENABLE_ZICOND (P_ENABLE_ZICOND)
            ) u_zext_dec (
                .i_inst       (inst),
                .o_z_valid    (z_valid),
                .o_z_is_clmul (z_is_clmul),
                .o_z_op       (z_op),
                .o_z_is_word  (z_is_word),
                .o_z_use_imm  (z_use_imm),
                .o_z_shamt    (z_shamt),
                .o_z_rs2_used (z_rs2_used)
            );
        end
        else begin : g_no_zext_dec
            assign z_valid    = 1'b0;
            assign z_is_clmul = 1'b0;
            assign z_op       = 5'd0;
            assign z_is_word  = 1'b0;
            assign z_use_imm  = 1'b0;
            assign z_shamt    = 6'd0;
            assign z_rs2_used = 1'b0;
        end
    endgenerate

    // ------------------------------------------------------------------------
    // Exception resolution & output packing
    // Preserve incoming IF exception; suppress side effects on any exception
    // ------------------------------------------------------------------------
    logic                       eff_exc_valid;
    logic [3:0]                 eff_exc_cause;
    logic                       ok_to_exec;
    logic [p8_pkg::p_xlen-1:0]  dec_imm_ext;

    generate
        if (P_XLEN == p8_pkg::p_xlen) begin : g_imm_out_64
            assign dec_imm_ext = dec_imm;
        end
        else begin : g_imm_out_ext
            assign dec_imm_ext = {{(p8_pkg::p_xlen - P_XLEN){dec_imm[P_XLEN-1]}}, dec_imm};
        end
    endgenerate

    logic z_match;
    logic eff_illegal;
    assign z_match       = p_has_any_zext && (!rvc_illegal) && dec_illegal && z_valid;
    assign eff_illegal   = dec_illegal && (!z_match);

    assign eff_exc_valid = i_slot.valid && (i_slot.exc_valid || eff_illegal);
    assign eff_exc_cause = i_slot.exc_valid ? i_slot.exc_cause :
                           eff_illegal      ? p_exc_illegal_inst :
                                              4'd0;
    assign ok_to_exec    = i_slot.valid && !eff_exc_valid;

    always_comb begin
        o_uop              = '0;
        o_uop.valid        = i_slot.valid;
        o_uop.pc           = i_slot.pc;
        o_uop.raw_inst     = inst;
        o_uop.is_rvc       = i_slot.is_rvc;
        o_uop.rs1          = rs1;
        o_uop.rs2          = rs2;
        o_uop.rd           = rd;
        o_uop.csr_addr     = z_match ? {7'd0, z_op} : csr_addr;
        o_uop.imm          = z_match ? {{(p8_pkg::p_xlen - 6){1'b0}}, z_shamt} : dec_imm_ext;
        o_uop.pred_taken   = i_slot.pred_taken;
        o_uop.pred_target  = i_slot.pred_target;
        o_uop.exc_valid    = eff_exc_valid;
        o_uop.exc_cause    = eff_exc_cause;

        // Sub-op fields only consumed when o_uop.fu matches; no ok_to_exec gating needed
        o_uop.alu_op       = z_match ? p8_pkg::ALU_ZEXT : dec_alu_op;
        o_uop.bru_op       = dec_bru_op;
        o_uop.is_word_op   = z_match ? z_is_word : dec_is_word_op;
        o_uop.mem_unsigned = dec_mem_unsigned;
        o_uop.mem_size     = dec_mem_size;
        o_uop.csr_use_imm  = dec_csr_use_imm;
        o_uop.sys_op       = dec_sys_op;

        if (ok_to_exec) begin
            if (z_match) begin
                o_uop.fu         = z_is_clmul ? p8_pkg::FU_MUL : p8_pkg::FU_ALU;
                o_uop.rs1_re     = rs1_nz;
                o_uop.rs2_re     = z_rs2_used && rs2_nz;
                o_uop.rd_we      = rd_nz;
                o_uop.use_imm    = z_use_imm;
            end
            else begin
                o_uop.fu         = dec_fu;
                o_uop.is_load    = dec_is_load;
                o_uop.is_store   = dec_is_store;
                o_uop.is_amo     = dec_is_amo;
                o_uop.csr_op     = dec_csr_op;
                o_uop.is_serial  = dec_is_serial;
                o_uop.rs1_re     = dec_rs1_re;
                o_uop.rs2_re     = dec_rs2_re;
                o_uop.rd_we      = dec_rd_we;
                o_uop.use_imm    = dec_use_imm;
            end
        end
        else begin
            o_uop.fu = p8_pkg::FU_NONE;
        end
    end

    // ------------------------------------------------------------------------
    // Zero-Cycle MV & Late-ALU eligibility sideband detection
    // ------------------------------------------------------------------------
    logic is_imm12_zero;
    logic is_mv_addi;
    logic is_mv_add_r2;
    logic is_mv_add_r1;
    logic is_late_alu_op;

    assign is_imm12_zero = (inst[31:20] == 12'd0);
    assign is_mv_addi    = (opcode == p_op_imm) && (funct3 == 3'b000) && is_imm12_zero && rd_nz && rs1_nz;
    assign is_mv_add_r2  = (opcode == p_op_reg) && is_funct7_zero && (funct3 == 3'b000) && rd_nz && (!rs1_nz) && rs2_nz;
    assign is_mv_add_r1  = (opcode == p_op_reg) && is_funct7_zero && (funct3 == 3'b000) && rd_nz && rs1_nz && (!rs2_nz);

    assign is_late_alu_op =
           (dec_alu_op == p8_pkg::ALU_ADD)
        || (dec_alu_op == p8_pkg::ALU_SUB)
        || (dec_alu_op == p8_pkg::ALU_AND)
        || (dec_alu_op == p8_pkg::ALU_OR)
        || (dec_alu_op == p8_pkg::ALU_XOR)
        || (dec_alu_op == p8_pkg::ALU_SLT)
        || (dec_alu_op == p8_pkg::ALU_SLTU);

    logic slot_ok_fast;
    assign slot_ok_fast     = i_slot.valid && (!i_slot.exc_valid);
    assign o_is_zero_mv     = slot_ok_fast && (is_mv_addi || is_mv_add_r2 || is_mv_add_r1);
    assign o_is_late_alu_ok = ok_to_exec && (!z_match) && (dec_fu == p8_pkg::FU_ALU) && is_late_alu_op;

endmodule

// ============================================================================
// Module: p8_decoder_3w
// Description: 3-way parallel RV64IMAC / RV32IMAC decoder instantiating 3x
//              p8_decoder_lane.
// ============================================================================
module p8_decoder_3w #(
    parameter int          P_DECODE_W      = p8_pkg::p_dec_w,
    parameter int          P_XLEN          = p8_pkg::p_xlen,
    parameter int          P_ENABLE_ZBA    = p8_pkg::p_enable_zba,
    parameter int          P_ENABLE_ZBB    = p8_pkg::p_enable_zbb,
    parameter int          P_ENABLE_ZBS    = p8_pkg::p_enable_zbs,
    parameter int          P_ENABLE_ZBC    = p8_pkg::p_enable_zbc,
    parameter int          P_ENABLE_ZICOND = p8_pkg::p_enable_zicond,
    parameter int unsigned P_DECODE_LANES  = 2
) (
    input  wire p8_pkg::fetch_slot_t   i_slot0,
    input  wire p8_pkg::fetch_slot_t   i_slot1,
    input  wire p8_pkg::fetch_slot_t   i_slot2,

    output p8_pkg::dec_uop_t      o_uop0,
    output p8_pkg::dec_uop_t      o_uop1,
    output p8_pkg::dec_uop_t      o_uop2,

    output logic [P_DECODE_W-1:0] o_is_zero_mv,
    output logic [P_DECODE_W-1:0] o_is_late_alu_ok
);

    // ------------------------------------------------------------------------
    // Instance-boundary signals
    // ------------------------------------------------------------------------
    p8_pkg::fetch_slot_t lane0_i_slot;
    p8_pkg::dec_uop_t    lane0_o_uop;
    logic                lane0_o_is_zero_mv;
    logic                lane0_o_is_late_alu_ok;

    p8_pkg::fetch_slot_t lane1_i_slot;
    p8_pkg::dec_uop_t    lane1_o_uop;
    logic                lane1_o_is_zero_mv;
    logic                lane1_o_is_late_alu_ok;

    p8_pkg::fetch_slot_t lane2_i_slot;
    p8_pkg::dec_uop_t    lane2_o_uop;
    logic                lane2_o_is_zero_mv;
    logic                lane2_o_is_late_alu_ok;

    // ------------------------------------------------------------------------
    // Module / instance connectivity
    // ------------------------------------------------------------------------
    assign lane0_i_slot = i_slot0;
    assign lane1_i_slot = i_slot1;
    assign lane2_i_slot = i_slot2;

    assign o_uop0 = lane0_o_uop;
    assign o_uop1 = lane1_o_uop;
    assign o_uop2 = lane2_o_uop;

    assign o_is_zero_mv     = {lane2_o_is_zero_mv, lane1_o_is_zero_mv, lane0_o_is_zero_mv};
    assign o_is_late_alu_ok = {lane2_o_is_late_alu_ok, lane1_o_is_late_alu_ok, lane0_o_is_late_alu_ok};

    // ------------------------------------------------------------------------
    // 3x parallel decoder lane instances
    // ------------------------------------------------------------------------
    p8_decoder_lane #(
        .P_XLEN          (P_XLEN),
        .P_ENABLE_ZBA    (P_ENABLE_ZBA),
        .P_ENABLE_ZBB    (P_ENABLE_ZBB),
        .P_ENABLE_ZBS    (P_ENABLE_ZBS),
        .P_ENABLE_ZBC    (P_ENABLE_ZBC),
        .P_ENABLE_ZICOND (P_ENABLE_ZICOND)
    ) u_lane0 (
        .i_slot           (lane0_i_slot),
        .o_uop            (lane0_o_uop),
        .o_is_zero_mv     (lane0_o_is_zero_mv),
        .o_is_late_alu_ok (lane0_o_is_late_alu_ok)
    );

    p8_decoder_lane #(
        .P_XLEN          (P_XLEN),
        .P_ENABLE_ZBA    (P_ENABLE_ZBA),
        .P_ENABLE_ZBB    (P_ENABLE_ZBB),
        .P_ENABLE_ZBS    (P_ENABLE_ZBS),
        .P_ENABLE_ZBC    (P_ENABLE_ZBC),
        .P_ENABLE_ZICOND (P_ENABLE_ZICOND)
    ) u_lane1 (
        .i_slot           (lane1_i_slot),
        .o_uop            (lane1_o_uop),
        .o_is_zero_mv     (lane1_o_is_zero_mv),
        .o_is_late_alu_ok (lane1_o_is_late_alu_ok)
    );

    generate
        if (P_DECODE_LANES >= 3) begin : g_lane2_en
            p8_decoder_lane #(
                .P_XLEN          (P_XLEN),
                .P_ENABLE_ZBA    (P_ENABLE_ZBA),
                .P_ENABLE_ZBB    (P_ENABLE_ZBB),
                .P_ENABLE_ZBS    (P_ENABLE_ZBS),
                .P_ENABLE_ZBC    (P_ENABLE_ZBC),
                .P_ENABLE_ZICOND (P_ENABLE_ZICOND)
            ) u_lane2 (
                .i_slot           (lane2_i_slot),
                .o_uop            (lane2_o_uop),
                .o_is_zero_mv     (lane2_o_is_zero_mv),
                .o_is_late_alu_ok (lane2_o_is_late_alu_ok)
            );
        end
        else begin : g_lane2_off
            logic unused_lane2_i_slot;
            assign unused_lane2_i_slot    = ^lane2_i_slot;
            assign lane2_o_uop            = '0;
            assign lane2_o_is_zero_mv     = 1'b0;
            assign lane2_o_is_late_alu_ok = 1'b0;
        end
    endgenerate

endmodule

`default_nettype wire
