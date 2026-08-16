`timescale 1ns/1ps
`include "defines.svh"

module rvc_unit_cov_tb;
    logic [15:0] inst_i;
    wire [31:0] inst_o;
    int unsigned pass_count;
    int unsigned fail_count;

    rvc_decompressor #(
        .ENABLE_RV64(1'b0)
    ) dut (
        .inst_i,
        .inst_o
    );

`ifndef VERILATOR
    covergroup rvc_cg with function sample(
        bit [1:0] quadrant, bit [2:0] funct3, bit legal);
        option.per_instance = 1;
        cp_quadrant: coverpoint quadrant {
            bins compressed[] = {0, 1, 2};
            ignore_bins native = {3};
        }
        cp_funct3: coverpoint funct3;
        cp_legal: coverpoint legal;
        cx_decode: cross cp_quadrant, cp_funct3;
    endgroup

    rvc_cg functional_coverage = new;
`endif

    task automatic check_directed(
        input logic [15:0] instruction,
        input logic [31:0] expected,
        input string item_name
    );
        inst_i = instruction;
        #1;
        if (inst_o !== expected) begin
            fail_count++;
            $error("%s instruction=%04x actual=%08x expected=%08x",
                   item_name, instruction, inst_o, expected);
        end else begin
            pass_count++;
        end
    endtask

    initial begin
        inst_i = '0;
        check_directed(16'h0001, 32'h0000_0013, "C.NOP");
        check_directed(16'h9002, 32'h0010_0073, "C.EBREAK");
        check_directed(16'h8082, 32'h0000_8067, "C.JR x1");
        check_directed(16'h9082, 32'h0000_80e7, "C.JALR x1");
        check_directed(16'h808a, 32'h0020_00b3, "C.MV x1,x2");
        check_directed(16'h908a, 32'h0020_80b3, "C.ADD x1,x2");
        check_directed(16'h4285, 32'h0010_0293, "C.LI x5,1");
        check_directed(16'h12fd, 32'hfff2_8293, "C.ADDI x5,-1");

        for (int instruction = 0; instruction < 65536; instruction++) begin
            inst_i = instruction[15:0];
            #1ps;
            if (^inst_o === 1'bx) begin
                fail_count++;
                $error("解压缩结果包含未知值，instruction=%04x", inst_i);
            end else begin
                pass_count++;
            end
            if (instruction[1:0] != 2'b11) begin
`ifndef VERILATOR
                functional_coverage.sample(
                    instruction[1:0], instruction[15:13],
                    inst_o != `INST_NONE);
`endif
            end
        end

        if (fail_count != 0) begin
            $fatal(1, "COV_CASE_FAIL module=rvc pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
`ifndef VERILATOR
        $display("COV_CASE_PASS module=rvc pass=%0d fail=0 functional=%.2f",
                 pass_count, functional_coverage.get_inst_coverage());
`else
        $display("COV_CASE_PASS module=rvc pass=%0d fail=0", pass_count);
`endif
        $finish;
    end
endmodule
