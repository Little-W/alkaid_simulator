`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_commit_gpr;
    reg clk=0, rst_n=0;
    always #5 clk=~clk;
    reg cv0, cw0, cv1, cw1, sw;
    reg [4:0] ca0, ca1, sa, r1, r2;
    reg [31:0] cd0, cd1, sd;
    wire [31:0] d1, d2;

    ooo_commit_gpr dut (
        .clk(clk), .rst_n(rst_n),
        .commit_valid0_i(cv0), .commit_we0_i(cw0), .commit_arch0_i(ca0),
        .commit_data0_i(cd0), .commit_valid1_i(cv1), .commit_we1_i(cw1),
        .commit_arch1_i(ca1), .commit_data1_i(cd1),
        .serial_we_i(sw), .serial_arch_i(sa), .serial_data_i(sd),
        .raddr1_i(r1), .rdata1_o(d1), .raddr2_i(r2), .rdata2_o(d2)
    );

    task tick;
        begin @(posedge clk); #1; end
    endtask

    initial begin
        cv0=0; cw0=0; cv1=0; cw1=0; sw=0; ca0=0; ca1=0; sa=0;
        cd0=0; cd1=0; sd=0; r1=1; r2=0;
        tick(); rst_n=1; tick();

        cv0=1; cw0=1; ca0=1; cd0=11;
        cv1=1; cw1=1; ca1=2; cd1=22;
        #1;
        if (d1 != 11) $fatal(1, "commit bypass failed");
        tick();
        cv0=0; cv1=0; r1=1; r2=2;
        #1;
        if (d1 != 11 || d2 != 22) $fatal(1, "dual commit failed");

        cv0=1; cw0=1; ca0=1; cd0=33;
        cv1=1; cw1=1; ca1=1; cd1=44;
        tick();
        cv0=0; cv1=0;
        #1;
        if (d1 != 44) $fatal(1, "lane-1 commit priority failed");

        sw=1; sa=1; sd=55;
        #1;
        if (d1 != 55) $fatal(1, "serial bypass failed");
        tick();
        sw=0; r2=0;
        #1;
        if (d1 != 55 || d2 != 0) $fatal(1, "serial write or x0 failed");

        $display("tb_ooo_commit_gpr: PASS");
        $finish;
    end
endmodule
