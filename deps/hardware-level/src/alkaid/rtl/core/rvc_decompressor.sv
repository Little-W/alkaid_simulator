`include "defines.svh"

module rvc_decompressor #(
    parameter bit ENABLE_RV64 = 1'b0
) (
    input  wire [15:0] inst_i,
    output logic [31:0] inst_o
);
    wire [1:0] op = inst_i[1:0];
    wire [2:0] funct3 = inst_i[15:13];
    wire [4:0] rd = inst_i[11:7];
    wire [4:0] rs1 = inst_i[11:7];
    wire [4:0] rs2 = inst_i[6:2];
    wire [4:0] rd_p = {2'b01, inst_i[4:2]};
    wire [4:0] rs1_p = {2'b01, inst_i[9:7]};
    wire [4:0] rs2_p = {2'b01, inst_i[4:2]};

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
        input [6:0]  funct7_f;
        input [4:0]  rs2_f;
        input [4:0]  rs1_f;
        input [2:0]  funct3_f;
        input [4:0]  rd_f;
        input [6:0]  opcode_f;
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

    function automatic [31:0] enc_u;
        input [19:0] imm;
        input [4:0]  rd_f;
        input [6:0]  opcode_f;
        begin
            enc_u = {imm, rd_f, opcode_f};
        end
    endfunction

    function automatic [31:0] enc_j;
        input [20:0] imm;
        input [4:0]  rd_f;
        begin
            enc_j = {imm[20], imm[10:1], imm[11], imm[19:12], rd_f, 7'b1101111};
        end
    endfunction

    wire [11:0] imm_addi = {{6{inst_i[12]}}, inst_i[12], inst_i[6:2]};
    wire [11:0] imm_addi4spn =
        {2'b00, inst_i[10:7], inst_i[12:11], inst_i[5], inst_i[6], 2'b00};
    wire [11:0] imm_addi16sp =
        {{3{inst_i[12]}}, inst_i[4:3], inst_i[5], inst_i[2], inst_i[6], 4'b0000};
    wire [19:0] imm_lui =
        {{14{inst_i[12]}}, inst_i[12], inst_i[6:2]};
    wire [11:0] imm_lw =
        {5'b00000, inst_i[5], inst_i[12:10], inst_i[6], 2'b00};
    wire [11:0] imm_ld =
        {4'b0000, inst_i[6:5], inst_i[12:10], 3'b000};
    wire [11:0] imm_lwsp =
        {4'b0000, inst_i[3:2], inst_i[12], inst_i[6:4], 2'b00};
    wire [11:0] imm_ldsp =
        {3'b000, inst_i[4:2], inst_i[12], inst_i[6:5], 3'b000};
    wire [11:0] imm_swsp =
        {4'b0000, inst_i[8:7], inst_i[12:9], 2'b00};
    wire [11:0] imm_sdsp =
        {3'b000, inst_i[9:7], inst_i[12:10], 3'b000};
    wire [20:0] imm_j =
        {{9{inst_i[12]}}, inst_i[12], inst_i[8], inst_i[10:9], inst_i[6],
         inst_i[7], inst_i[2], inst_i[11], inst_i[5:3], 1'b0};
    wire [12:0] imm_b =
        {{4{inst_i[12]}}, inst_i[12], inst_i[6:5], inst_i[2],
         inst_i[11:10], inst_i[4:3], 1'b0};
    wire [11:0] shamt =
        {6'b000000, inst_i[12], inst_i[6:2]};

    always_comb begin
        inst_o = `INST_NONE;
        unique case (op)
            2'b00: begin
                unique case (funct3)
                    3'b000: begin
                        if (imm_addi4spn != 12'b0) begin
                            inst_o = enc_i(imm_addi4spn, 5'd2, 3'b000, rd_p, 7'b0010011);
                        end
                    end
                    3'b010: inst_o = enc_i(imm_lw, rs1_p, 3'b010, rd_p, 7'b0000011);
                    3'b011: begin
                        if (ENABLE_RV64) begin
                            inst_o = enc_i(imm_ld, rs1_p, 3'b011, rd_p, 7'b0000011);
                        end
                    end
                    3'b110: inst_o = enc_s(imm_lw, rs2_p, rs1_p, 3'b010);
                    3'b111: begin
                        if (ENABLE_RV64) begin
                            inst_o = enc_s(imm_ld, rs2_p, rs1_p, 3'b011);
                        end
                    end
                    default: inst_o = `INST_NONE;
                endcase
            end
            2'b01: begin
                unique case (funct3)
                    3'b000: inst_o = enc_i(imm_addi, rs1, 3'b000, rd, 7'b0010011);
                    3'b001: begin
                        if (ENABLE_RV64) begin
                            inst_o = enc_i(imm_addi, rs1, 3'b000, rd, 7'b0011011);
                        end else begin
                            inst_o = enc_j(imm_j, 5'd1);
                        end
                    end
                    3'b010: inst_o = enc_i(imm_addi, 5'd0, 3'b000, rd, 7'b0010011);
                    3'b011: begin
                        if (rd == 5'd2) begin
                            inst_o = enc_i(imm_addi16sp, 5'd2, 3'b000, 5'd2, 7'b0010011);
                        end else if (rd != 5'd0) begin
                            inst_o = enc_u(imm_lui, rd, 7'b0110111);
                        end
                    end
                    3'b100: begin
                        unique case (inst_i[11:10])
                            2'b00: inst_o = enc_i({6'b000000, inst_i[12], inst_i[6:2]},
                                                  rs1_p, 3'b101, rs1_p, 7'b0010011);
                            2'b01: inst_o = enc_i({6'b010000, inst_i[12], inst_i[6:2]},
                                                  rs1_p, 3'b101, rs1_p, 7'b0010011);
                            2'b10: inst_o = enc_i(imm_addi, rs1_p, 3'b111, rs1_p, 7'b0010011);
                            default: begin
                                unique case ({inst_i[12], inst_i[6:5]})
                                    3'b000: inst_o = enc_r(7'b0100000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0110011);
                                    3'b001: inst_o = enc_r(7'b0000000, rs2_p, rs1_p, 3'b100, rs1_p, 7'b0110011);
                                    3'b010: inst_o = enc_r(7'b0000000, rs2_p, rs1_p, 3'b110, rs1_p, 7'b0110011);
                                    3'b011: inst_o = enc_r(7'b0000000, rs2_p, rs1_p, 3'b111, rs1_p, 7'b0110011);
                                    3'b100: begin
                                        if (ENABLE_RV64) begin
                                            inst_o = enc_r(7'b0100000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0111011);
                                        end
                                    end
                                    3'b101: begin
                                        if (ENABLE_RV64) begin
                                            inst_o = enc_r(7'b0000000, rs2_p, rs1_p, 3'b000, rs1_p, 7'b0111011);
                                        end
                                    end
                                    default: inst_o = `INST_NONE;
                                endcase
                            end
                        endcase
                    end
                    3'b101: inst_o = enc_j(imm_j, 5'd0);
                    3'b110: inst_o = enc_b(imm_b, 5'd0, rs1_p, 3'b000);
                    3'b111: inst_o = enc_b(imm_b, 5'd0, rs1_p, 3'b001);
                    default: inst_o = `INST_NONE;
                endcase
            end
            2'b10: begin
                unique case (funct3)
                    3'b000: inst_o = enc_i(shamt, rs1, 3'b001, rd, 7'b0010011);
                    3'b010: begin
                        if (rd != 5'd0) begin
                            inst_o = enc_i(imm_lwsp, 5'd2, 3'b010, rd, 7'b0000011);
                        end
                    end
                    3'b011: begin
                        if (ENABLE_RV64 && (rd != 5'd0)) begin
                            inst_o = enc_i(imm_ldsp, 5'd2, 3'b011, rd, 7'b0000011);
                        end
                    end
                    3'b100: begin
                        if (!inst_i[12] && (rs2 == 5'd0) && (rs1 != 5'd0)) begin
                            inst_o = enc_i(12'b0, rs1, 3'b000, 5'd0, 7'b1100111);
                        end else if (!inst_i[12] && (rs2 != 5'd0)) begin
                            inst_o = enc_r(7'b0000000, rs2, 5'd0, 3'b000, rd, 7'b0110011);
                        end else if (inst_i[12] && (rd == 5'd0) && (rs2 == 5'd0)) begin
                            inst_o = `INST_EBREAK;
                        end else if (inst_i[12] && (rs2 == 5'd0) && (rs1 != 5'd0)) begin
                            inst_o = enc_i(12'b0, rs1, 3'b000, 5'd1, 7'b1100111);
                        end else if (inst_i[12] && (rs2 != 5'd0)) begin
                            inst_o = enc_r(7'b0000000, rs2, rd, 3'b000, rd, 7'b0110011);
                        end
                    end
                    3'b110: inst_o = enc_s(imm_swsp, rs2, 5'd2, 3'b010);
                    3'b111: begin
                        if (ENABLE_RV64) begin
                            inst_o = enc_s(imm_sdsp, rs2, 5'd2, 3'b011);
                        end
                    end
                    default: inst_o = `INST_NONE;
                endcase
            end
            default: inst_o = `INST_NONE;
        endcase
    end
endmodule
