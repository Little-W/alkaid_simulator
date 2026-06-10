`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_int_backend;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    always #5 clk = ~clk;

    reg v0, v1;
    reg [31:0] pc0, pc1;
    reg [4:0] s1a0, s2a0, da0, s1a1, s2a1, da1;
    reg s1u0, s2u0, dwe0, s1u1, s2u1, dwe1;
    reg [31:0] imm0, imm1;
    reg op1pc0, op2imm0, op1pc1, op2imm1;
    reg [`ALU_OP_WIDTH-1:0] aluop0, aluop1;
    wire ready;
    wire cv0, cv1;
    wire [31:0] cpc0, cpc1;
    wire rv0, rv1, rwe0, rwe1;
    wire [31:0] rpc0, rpc1, rd0, rd1;
    wire [4:0] ra0, ra1;
    wire empty;
    wire [3:0] count;

    ooo_int_backend dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush),
        .dispatch_valid0_i(v0), .dispatch_pc0_i(pc0),
        .dispatch_src1_arch0_i(s1a0), .dispatch_src2_arch0_i(s2a0),
        .dispatch_src1_used0_i(s1u0), .dispatch_src2_used0_i(s2u0),
        .dispatch_dst_arch0_i(da0), .dispatch_dst_we0_i(dwe0),
        .dispatch_imm0_i(imm0), .dispatch_op1_pc0_i(op1pc0),
        .dispatch_op2_imm0_i(op2imm0), .dispatch_alu_op0_i(aluop0),
        .dispatch_valid1_i(v1), .dispatch_pc1_i(pc1),
        .dispatch_src1_arch1_i(s1a1), .dispatch_src2_arch1_i(s2a1),
        .dispatch_src1_used1_i(s1u1), .dispatch_src2_used1_i(s2u1),
        .dispatch_dst_arch1_i(da1), .dispatch_dst_we1_i(dwe1),
        .dispatch_imm1_i(imm1), .dispatch_op1_pc1_i(op1pc1),
        .dispatch_op2_imm1_i(op2imm1), .dispatch_alu_op1_i(aluop1),
        .dispatch_ready_o(ready),
        .complete_valid0_o(cv0), .complete_pc0_o(cpc0),
        .complete_valid1_o(cv1), .complete_pc1_o(cpc1),
        .retire_valid0_o(rv0), .retire_pc0_o(rpc0),
        .retire_we0_o(rwe0), .retire_arch0_o(ra0), .retire_data0_o(rd0),
        .retire_valid1_o(rv1), .retire_pc1_o(rpc1),
        .retire_we1_o(rwe1), .retire_arch1_o(ra1), .retire_data1_o(rd1),
        .empty_o(empty), .rob_count_o(count)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task clear_dispatch;
        begin
            v0=0; v1=0; pc0=0; pc1=0;
            s1a0=0; s2a0=0; da0=0; s1a1=0; s2a1=0; da1=0;
            s1u0=0; s2u0=0; dwe0=0; s1u1=0; s2u1=0; dwe1=0;
            imm0=0; imm1=0; op1pc0=0; op2imm0=0; op1pc1=0; op2imm1=0;
            aluop0=0; aluop1=0;
        end
    endtask

    task set_addi0;
        input [31:0] pc;
        input [4:0] src;
        input src_used;
        input [4:0] dst;
        input [31:0] imm;
        begin
            v0=1; pc0=pc; s1a0=src; s1u0=src_used; s2a0=0; s2u0=0;
            da0=dst; dwe0=1; imm0=imm; op1pc0=0; op2imm0=1;
            aluop0=0; aluop0[`ALU_OP_ADD]=1'b1;
        end
    endtask

    task set_addi1;
        input [31:0] pc;
        input [4:0] src;
        input src_used;
        input [4:0] dst;
        input [31:0] imm;
        begin
            v1=1; pc1=pc; s1a1=src; s1u1=src_used; s2a1=0; s2u1=0;
            da1=dst; dwe1=1; imm1=imm; op1pc1=0; op2imm1=1;
            aluop1=0; aluop1[`ALU_OP_ADD]=1'b1;
        end
    endtask

    initial begin
        clear_dispatch();
        tick();
        rst_n=1;
        tick();

        // x1=10; x2=x1+1
        set_addi0(32'h1000, 0, 0, 1, 10);
        set_addi1(32'h1004, 1, 1, 2, 1);
        #1;
        if (!ready) $fatal(1, "backend rejected first dual dispatch");
        tick();
        clear_dispatch();

        // x3=x2+1 is older but blocked; x4=40 is independent and may pass it.
        set_addi0(32'h1008, 2, 1, 3, 1);
        set_addi1(32'h100c, 0, 0, 4, 40);
        #1;
        if (!ready) $fatal(1, "backend rejected second dual dispatch");
        tick();
        clear_dispatch();
        #1;
        if (!cv0 || cpc0 != 32'h1000 || cv1)
            $fatal(1, "first producer completion mismatch");

        tick();
        if (!cv0 || !cv1 || cpc0 != 32'h1004 || cpc1 != 32'h100c)
            $fatal(1, "dual issue or younger independent completion failed");
        if (!rv0 || rpc0 != 32'h1000 || rd0 != 10 || rv1)
            $fatal(1, "first in-order retirement mismatch");

        tick();
        if (!cv0 || cpc0 != 32'h1008 || cv1)
            $fatal(1, "dependent instruction did not wake and complete");
        if (!rv0 || rpc0 != 32'h1004 || rd0 != 11 || rv1)
            $fatal(1, "younger instruction retired around blocked older instruction");

        tick();
        if (!rv0 || !rv1 || rpc0 != 32'h1008 || rpc1 != 32'h100c)
            $fatal(1, "completed instructions did not dual-retire in order");
        if (ra0 != 3 || rd0 != 12 || ra1 != 4 || rd1 != 40)
            $fatal(1, "retirement values mismatch");

        tick();
        if (!empty || count != 0) $fatal(1, "backend did not drain");

        // Flush must remove speculative work and restore the committed map.
        set_addi0(32'h2000, 4, 1, 4, 2);
        tick();
        clear_dispatch();
        flush=1;
        tick();
        flush=0;
        tick();
        if (!empty || rv0 || rv1) $fatal(1, "backend flush failed");

        $display("tb_ooo_int_backend: PASS");
        $finish;
    end
endmodule
