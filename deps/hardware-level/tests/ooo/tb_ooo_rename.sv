`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_rename;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    always #5 clk = ~clk;

    reg v0, v1, s1u0, s2u0, dwen0, s1u1, s2u1, dwen1;
    reg [4:0] s1a0, s2a0, da0, s1a1, s2a1, da1;
    wire ready;
    wire [5:0] s1p0, s2p0, dp0, stale0, s1p1, s2p1, dp1, stale1;
    wire s1r0, s2r0, s1r1, s2r1;

    reg cv0, cwe0, cv1, cwe1;
    reg [4:0] ca0, ca1;
    reg [5:0] cp0, cs0, cp1, cs1;
    reg wbv0, wbv1;
    reg [5:0] wbp0, wbp1;

    ooo_rename dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush), .rename_accept_i(1'b1),
        .sync_valid_i(1'b0), .sync_arch_i(5'b0), .sync_phys_o(),
        .rename_valid0_i(v0), .src1_arch0_i(s1a0), .src2_arch0_i(s2a0),
        .src1_used0_i(s1u0), .src2_used0_i(s2u0),
        .dst_arch0_i(da0), .dst_we0_i(dwen0),
        .rename_valid1_i(v1), .src1_arch1_i(s1a1), .src2_arch1_i(s2a1),
        .src1_used1_i(s1u1), .src2_used1_i(s2u1),
        .dst_arch1_i(da1), .dst_we1_i(dwen1),
        .rename_ready_o(ready),
        .src1_phys0_o(s1p0), .src2_phys0_o(s2p0),
        .src1_ready0_o(s1r0), .src2_ready0_o(s2r0),
        .dst_phys0_o(dp0), .stale_phys0_o(stale0),
        .src1_phys1_o(s1p1), .src2_phys1_o(s2p1),
        .src1_ready1_o(s1r1), .src2_ready1_o(s2r1),
        .dst_phys1_o(dp1), .stale_phys1_o(stale1),
        .commit_valid0_i(cv0), .commit_we0_i(cwe0),
        .commit_arch0_i(ca0), .commit_phys0_i(cp0), .commit_stale0_i(cs0),
        .commit_valid1_i(cv1), .commit_we1_i(cwe1),
        .commit_arch1_i(ca1), .commit_phys1_i(cp1), .commit_stale1_i(cs1),
        .wb_valid0_i(wbv0), .wb_phys0_i(wbp0),
        .wb_valid1_i(wbv1), .wb_phys1_i(wbp1)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task clear_inputs;
        begin
            v0=0; v1=0; s1u0=0; s2u0=0; dwen0=0; s1u1=0; s2u1=0; dwen1=0;
            s1a0=0; s2a0=0; da0=0; s1a1=0; s2a1=0; da1=0;
            cv0=0; cwe0=0; cv1=0; cwe1=0; ca0=0; ca1=0; cp0=0; cs0=0; cp1=0; cs1=0;
            wbv0=0; wbv1=0; wbp0=0; wbp1=0; flush=0;
        end
    endtask

    initial begin
        clear_inputs();
        tick();
        rst_n = 1;
        tick();

        v0=1; dwen0=1; da0=1;
        v1=1; s1u1=1; s1a1=1; dwen1=1; da1=1;
        #1;
        if (!ready || dp0 != 32 || dp1 != 33) $fatal(1, "dual allocation failed");
        if (s1p1 != dp0 || s1r1) $fatal(1, "lane-1 RAW rename bypass failed");
        if (stale0 != 1 || stale1 != dp0) $fatal(1, "lane-1 WAW stale mapping failed");
        tick();
        clear_inputs();

        v0=1; s1u0=1; s1a0=1;
        #1;
        if (s1p0 != 33 || s1r0) $fatal(1, "speculative map/busy state failed");
        wbv0=1; wbp0=33;
        #1;
        if (!s1r0) $fatal(1, "writeback readiness bypass failed");
        tick();
        clear_inputs();

        cv0=1; cwe0=1; ca0=1; cp0=32; cs0=1;
        cv1=1; cwe1=1; ca1=1; cp1=33; cs1=32;
        tick();
        clear_inputs();

        v0=1; dwen0=1; da0=1;
        #1;
        if (dp0 != 1) $fatal(1, "retired stale destination was not freed");
        tick();
        clear_inputs();

        v0=1; s1u0=1; s1a0=1;
        #1;
        if (s1p0 != 1) $fatal(1, "speculative rename update failed");
        flush=1;
        tick();
        clear_inputs();

        v0=1; s1u0=1; s1a0=1;
        #1;
        if (s1p0 != 33 || !s1r0) $fatal(1, "committed-map recovery failed");
        dwen0=1; da0=3; s1u0=0;
        #1;
        if (dp0 != 1) $fatal(1, "free-list recovery failed");

        $display("tb_ooo_rename: PASS");
        $finish;
    end
endmodule
