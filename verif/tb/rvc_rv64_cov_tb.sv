`timescale 1ns/1ps

module rvc_rv64_cov_tb;
    logic [15:0] inst_i;
    logic [31:0] inst_o;
    logic [31:0] inst_o_rv32;
    int unsigned pass_count;
    int unsigned fail_count;

    rvc_decompressor #(
        .ENABLE_RV64(1'b1)
    ) dut (
        .inst_i,
        .inst_o
    );

    rvc_decompressor #(
        .ENABLE_RV64(1'b0)
    ) dut_rv32 (
        .inst_i,
        .inst_o(inst_o_rv32)
    );

    function automatic logic [31:0] enc_i(
        input logic [11:0] imm,
        input logic [4:0] rs1,
        input logic [2:0] funct3,
        input logic [4:0] rd,
        input logic [6:0] opcode
    );
        enc_i = {imm, rs1, funct3, rd, opcode};
    endfunction

    function automatic logic [31:0] enc_r(
        input logic [6:0] funct7,
        input logic [4:0] rs2,
        input logic [4:0] rs1,
        input logic [2:0] funct3,
        input logic [4:0] rd,
        input logic [6:0] opcode
    );
        enc_r = {funct7, rs2, rs1, funct3, rd, opcode};
    endfunction

    function automatic logic [31:0] enc_s(
        input logic [11:0] imm,
        input logic [4:0] rs2,
        input logic [4:0] rs1,
        input logic [2:0] funct3
    );
        enc_s = {imm[11:5], rs2, rs1, funct3, imm[4:0], 7'b0100011};
    endfunction

    task automatic check_directed(
        input logic [15:0] inst,
        input logic [31:0] expected,
        input string name
    );
        begin
            inst_i = inst;
            #1;
            if (inst_o !== expected) begin
                fail_count++;
                $error("%s: inst=%h got=%h expected=%h", name, inst, inst_o,
                       expected);
            end else begin
                pass_count++;
            end
        end
    endtask

    task automatic check_directed_rv32(
        input logic [15:0] inst,
        input logic [31:0] expected,
        input string name
    );
        begin
            inst_i = inst;
            #1;
            if (inst_o_rv32 !== expected) begin
                fail_count++;
                $error("%s: inst=%h got=%h expected=%h", name, inst, inst_o_rv32,
                       expected);
            end else begin
                pass_count++;
            end
        end
    endtask

    initial begin
        inst_i = '0;
        pass_count = 0;
        fail_count = 0;

        check_directed(16'h6084, enc_i(12'h000, 5'd9, 3'b011, 5'd9,
                                       7'b0000011), "c.ld");
        check_directed(16'he084, enc_s(12'h000, 5'd9, 5'd9, 3'b011),
                       "c.sd");
        check_directed(16'h2085, enc_i(12'h001, 5'd1, 3'b000, 5'd1,
                                       7'b0011011), "c.addiw");
        check_directed_rv32(16'h2085, 32'h060000ef, "c.jal");
        check_directed(16'h9c89, enc_r(7'b0100000, 5'd10, 5'd9, 3'b000,
                                       5'd9, 7'b0111011), "c.subw");
        check_directed(16'h9ca9, enc_r(7'b0000000, 5'd10, 5'd9, 3'b000,
                                       5'd9, 7'b0111011), "c.addw");
        check_directed(16'h6082, enc_i(12'h000, 5'd2, 3'b011, 5'd1,
                                       7'b0000011), "c.ldsp");
        check_directed(16'he006, enc_s(12'h000, 5'd1, 5'd2, 3'b011),
                       "c.sdsp");
        // An unknown funct3 exercises the defensive default in quadrant 1.
        check_directed(16'bxxx_00000000000_01, 32'h00000000,
                       "q1_unknown_funct3_default");

        for (int value = 0; value < 65536; value++) begin
            inst_i = value[15:0];
            #0;
            if (^inst_o === 1'bx) begin
                fail_count++;
                $error("rvc output contains X for inst=%h", inst_i);
            end else begin
                pass_count++;
            end
        end

        if (fail_count != 0) begin
            $fatal(1, "COV_CASE_FAIL module=rvc_rv64 pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
        $display("COV_CASE_PASS module=rvc_rv64 pass=%0d fail=0", pass_count);
        $finish;
    end
endmodule
