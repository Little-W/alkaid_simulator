`include "defines.svh"

module rvc_decompressor_formal;
    (* anyseq *) reg [15:0] inst_i;

    wire [31:0] inst_rv32_o;
    wire [31:0] inst_rv64_o;

    rvc_decompressor #(
        .ENABLE_RV64(1'b0)
    ) u_rv32 (
        .inst_i(inst_i),
        .inst_o(inst_rv32_o)
    );

    rvc_decompressor #(
        .ENABLE_RV64(1'b1)
    ) u_rv64 (
        .inst_i(inst_i),
        .inst_o(inst_rv64_o)
    );

    wire [1:0] op = inst_i[1:0];
    wire [2:0] funct3 = inst_i[15:13];
    wire [4:0] rd = inst_i[11:7];
    wire [4:0] rs1 = inst_i[11:7];
    wire [4:0] rs2 = inst_i[6:2];
    wire [4:0] rd_p = {2'b01, inst_i[4:2]};
    wire [4:0] rs1_p = {2'b01, inst_i[9:7]};
    wire [4:0] rs2_p = {2'b01, inst_i[4:2]};

    wire [11:0] imm_addi = {{6{inst_i[12]}}, inst_i[12], inst_i[6:2]};
    wire [11:0] imm_addi4spn =
        {2'b00, inst_i[10:7], inst_i[12:11], inst_i[5], inst_i[6], 2'b00};
    wire [11:0] imm_lw =
        {5'b00000, inst_i[5], inst_i[12:10], inst_i[6], 2'b00};
    wire [11:0] imm_ld =
        {4'b0000, inst_i[6:5], inst_i[12:10], 3'b000};
    wire [11:0] imm_ldsp =
        {3'b000, inst_i[4:2], inst_i[12], inst_i[6:5], 3'b000};
    wire [11:0] imm_sdsp =
        {3'b000, inst_i[9:7], inst_i[12:10], 3'b000};
    wire [20:0] imm_j =
        {{9{inst_i[12]}}, inst_i[12], inst_i[8], inst_i[10:9], inst_i[6],
         inst_i[7], inst_i[2], inst_i[11], inst_i[5:3], 1'b0};
    wire [12:0] imm_b =
        {{4{inst_i[12]}}, inst_i[12], inst_i[6:5], inst_i[2],
         inst_i[11:10], inst_i[4:3], 1'b0};

    function automatic [31:0] enc_i;
        input [11:0] imm;
        input [4:0]  rs1_f;
        input [2:0]  funct3_f;
        input [4:0]  rd_f;
        input [6:0]  opcode_f;
        begin
            enc_i = {imm, rs1_f, funct3_f, rd_f, opcode_f};
        end
    endfunction

    function automatic [31:0] enc_r;
        input [6:0] funct7_f;
        input [4:0] rs2_f;
        input [4:0] rs1_f;
        input [2:0] funct3_f;
        input [4:0] rd_f;
        input [6:0] opcode_f;
        begin
            enc_r = {funct7_f, rs2_f, rs1_f, funct3_f, rd_f, opcode_f};
        end
    endfunction

    function automatic [31:0] enc_s;
        input [11:0] imm;
        input [4:0]  rs2_f;
        input [4:0]  rs1_f;
        input [2:0]  funct3_f;
        begin
            enc_s = {imm[11:5], rs2_f, rs1_f, funct3_f, imm[4:0], 7'b0100011};
        end
    endfunction

    function automatic [31:0] enc_b;
        input [12:0] imm;
        input [4:0]  rs2_f;
        input [4:0]  rs1_f;
        input [2:0]  funct3_f;
        begin
            enc_b = {imm[12], imm[10:5], rs2_f, rs1_f, funct3_f,
                     imm[4:1], imm[11], 7'b1100011};
        end
    endfunction

    function automatic [31:0] enc_j;
        input [20:0] imm;
        input [4:0]  rd_f;
        begin
            enc_j = {imm[20], imm[10:1], imm[11], imm[19:12], rd_f, 7'b1101111};
        end
    endfunction

    always @* begin
        if (op == 2'b11) begin
            assert(inst_rv32_o == `INST_NONE);
            assert(inst_rv64_o == `INST_NONE);
        end

        if ((op == 2'b00) && (funct3 == 3'b000) && (imm_addi4spn == 12'b0)) begin
            assert(inst_rv32_o == `INST_NONE);
            assert(inst_rv64_o == `INST_NONE);
        end
        if ((op == 2'b00) && (funct3 == 3'b000) && (imm_addi4spn != 12'b0)) begin
            assert(inst_rv32_o == enc_i(imm_addi4spn, 5'd2, 3'b000, rd_p, 7'b0010011));
            assert(inst_rv64_o == enc_i(imm_addi4spn, 5'd2, 3'b000, rd_p, 7'b0010011));
        end
        if ((op == 2'b00) && (funct3 == 3'b010)) begin
            assert(inst_rv32_o == enc_i(imm_lw, rs1_p, 3'b010, rd_p, 7'b0000011));
            assert(inst_rv64_o == enc_i(imm_lw, rs1_p, 3'b010, rd_p, 7'b0000011));
        end
        if ((op == 2'b00) && (funct3 == 3'b011)) begin
            assert(inst_rv32_o == `INST_NONE);
            assert(inst_rv64_o == enc_i(imm_ld, rs1_p, 3'b011, rd_p, 7'b0000011));
        end
        if ((op == 2'b00) && (funct3 == 3'b111)) begin
            assert(inst_rv32_o == `INST_NONE);
            assert(inst_rv64_o == enc_s(imm_ld, rs2_p, rs1_p, 3'b011));
        end

        if ((op == 2'b01) && (funct3 == 3'b000)) begin
            assert(inst_rv32_o == enc_i(imm_addi, rs1, 3'b000, rd, 7'b0010011));
            assert(inst_rv64_o == enc_i(imm_addi, rs1, 3'b000, rd, 7'b0010011));
        end
        if ((op == 2'b01) && (funct3 == 3'b001)) begin
            assert(inst_rv32_o == enc_j(imm_j, 5'd1));
            assert(inst_rv64_o == enc_i(imm_addi, rs1, 3'b000, rd, 7'b0011011));
        end
        if ((op == 2'b01) && (funct3 == 3'b100) && (inst_i[11:10] == 2'b11) &&
            ({inst_i[12], inst_i[6:5]} == 3'b100)) begin
            assert(inst_rv32_o == `INST_NONE);
            assert(inst_rv64_o == enc_r(7'b0100000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0111011));
        end
        if ((op == 2'b01) && (funct3 == 3'b101)) begin
            assert(inst_rv32_o == enc_j(imm_j, 5'd0));
            assert(inst_rv64_o == enc_j(imm_j, 5'd0));
        end
        if ((op == 2'b01) && (funct3 == 3'b110)) begin
            assert(inst_rv32_o == enc_b(imm_b, 5'd0, rs1_p, 3'b000));
            assert(inst_rv64_o == enc_b(imm_b, 5'd0, rs1_p, 3'b000));
        end

        if ((op == 2'b10) && (funct3 == 3'b011) && (rd == 5'd0)) begin
            assert(inst_rv32_o == `INST_NONE);
            assert(inst_rv64_o == `INST_NONE);
        end
        if ((op == 2'b10) && (funct3 == 3'b011) && (rd != 5'd0)) begin
            assert(inst_rv32_o == `INST_NONE);
            assert(inst_rv64_o == enc_i(imm_ldsp, 5'd2, 3'b011, rd, 7'b0000011));
        end
        if ((op == 2'b10) && (funct3 == 3'b100) && !inst_i[12] && (rs2 == 5'd0) && (rs1 != 5'd0)) begin
            assert(inst_rv32_o == enc_i(12'b0, rs1, 3'b000, 5'd0, 7'b1100111));
            assert(inst_rv64_o == enc_i(12'b0, rs1, 3'b000, 5'd0, 7'b1100111));
        end
        if ((op == 2'b10) && (funct3 == 3'b100) && inst_i[12] && (rd == 5'd0) && (rs2 == 5'd0)) begin
            assert(inst_rv32_o == `INST_EBREAK);
            assert(inst_rv64_o == `INST_EBREAK);
        end
        if ((op == 2'b10) && (funct3 == 3'b100) && inst_i[12] && (rs2 == 5'd0) && (rs1 != 5'd0)) begin
            assert(inst_rv32_o == enc_i(12'b0, rs1, 3'b000, 5'd1, 7'b1100111));
            assert(inst_rv64_o == enc_i(12'b0, rs1, 3'b000, 5'd1, 7'b1100111));
        end
        if ((op == 2'b10) && (funct3 == 3'b111)) begin
            assert(inst_rv32_o == `INST_NONE);
            assert(inst_rv64_o == enc_s(imm_sdsp, rs2, 5'd2, 3'b011));
        end
    end

    always @* begin
        cover((op == 2'b00) && (funct3 == 3'b010));
        cover((op == 2'b00) && (funct3 == 3'b011));
        cover((op == 2'b01) && (funct3 == 3'b001));
        cover((op == 2'b01) && (funct3 == 3'b100) && (inst_i[11:10] == 2'b11));
        cover((op == 2'b01) && (funct3 == 3'b101));
        cover((op == 2'b10) && (funct3 == 3'b100) && !inst_i[12] && (rs2 == 5'd0) && (rs1 != 5'd0));
        cover((op == 2'b10) && (funct3 == 3'b100) && inst_i[12] && (rd == 5'd0) && (rs2 == 5'd0));
        cover((op == 2'b10) && (funct3 == 3'b111));
    end
endmodule
