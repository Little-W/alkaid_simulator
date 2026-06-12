`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_issue_queue;
    localparam P = 32;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    always #5 clk = ~clk;

    reg dv0, dv1, ds1r0, ds2r0, ds1r1, ds2r1;
    reg [5:0] ds10, ds20, dd0, ds11, ds21, dd1;
    reg [`OOO_ROB_TAG_WIDTH-1:0] dr0, dr1;
    reg [4:0] df0, df1;
    reg [P-1:0] dpayload0, dpayload1;
    reg bypass0, bypass1;
    wire dready;
    reg wv0, wv1;
    reg [5:0] wd0, wd1;
    reg ia0, ia1;
    reg [4:0] if0, if1;
    wire iv0, iv1;
    wire [5:0] is10, is20, id0, is11, is21, id1;
    wire [`OOO_ROB_TAG_WIDTH-1:0] ir0, ir1;
    wire [4:0] iof0, iof1;
    wire [P-1:0] ip0, ip1;
    wire empty;

    ooo_issue_queue #(.PAYLOAD_WIDTH(P)) dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush), .dispatch_accept_i(1'b1),
        .dispatch_bypass0_i(bypass0), .dispatch_bypass1_i(bypass1),
        .dispatch_valid0_i(dv0), .dispatch_src1_0_i(ds10), .dispatch_src2_0_i(ds20),
        .dispatch_src1_ready0_i(ds1r0), .dispatch_src2_ready0_i(ds2r0),
        .dispatch_dst0_i(dd0), .dispatch_rob_tag0_i(dr0),
        .dispatch_fu_mask0_i(df0), .dispatch_payload0_i(dpayload0),
        .dispatch_valid1_i(dv1), .dispatch_src1_1_i(ds11), .dispatch_src2_1_i(ds21),
        .dispatch_src1_ready1_i(ds1r1), .dispatch_src2_ready1_i(ds2r1),
        .dispatch_dst1_i(dd1), .dispatch_rob_tag1_i(dr1),
        .dispatch_fu_mask1_i(df1), .dispatch_payload1_i(dpayload1),
        .dispatch_ready_o(dready),
        .wakeup_valid0_i(wv0), .wakeup_dst0_i(wd0),
        .wakeup_valid1_i(wv1), .wakeup_dst1_i(wd1),
        .issue_accept0_i(ia0), .issue_fu_mask0_i(if0),
        .issue_valid0_o(iv0), .issue_src1_0_o(is10), .issue_src2_0_o(is20),
        .issue_dst0_o(id0), .issue_rob_tag0_o(ir0), .issue_fu_mask0_o(iof0),
        .issue_payload0_o(ip0),
        .issue_accept1_i(ia1), .issue_fu_mask1_i(if1),
        .issue_valid1_o(iv1), .issue_src1_1_o(is11), .issue_src2_1_o(is21),
        .issue_dst1_o(id1), .issue_rob_tag1_o(ir1), .issue_fu_mask1_o(iof1),
        .issue_payload1_o(ip1), .empty_o(empty)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task clear_dispatch;
        begin
            dv0=0; dv1=0; ds10=0; ds20=0; dd0=0; ds11=0; ds21=0; dd1=0;
            ds1r0=0; ds2r0=0; ds1r1=0; ds2r1=0; dr0=0; dr1=0; df0=0; df1=0;
            dpayload0=0; dpayload1=0;
            bypass0=0; bypass1=0;
        end
    endtask

    initial begin
        clear_dispatch();
        wv0=0; wv1=0; wd0=0; wd1=0; ia0=1; ia1=1;
        if0=5'b11111; if1=5'b11111;
        tick();
        rst_n=1;
        tick();

        dv0=1; ds1r0=1; ds2r0=1; dd0=32; dr0=0; df0=1; dpayload0=32'hA;
        dv1=1; ds11=32; ds1r1=0; ds2r1=1; dd1=33; dr1=1; df1=1; dpayload1=32'hB;
        #1;
        if (!dready) $fatal(1, "IQ did not accept dual dispatch");
        tick();
        clear_dispatch();
        #1;
        if (!iv0 || ip0 != 32'hA || iv1) $fatal(1, "IQ issued unready dependent op");
        tick();
        #1;
        if (iv0 || iv1) $fatal(1, "dependent op issued before wakeup");

        wv0=1; wd0=32;
        #1;
        if (!iv0 || ip0 != 32'hB) $fatal(1, "wakeup did not make dependent op issuable");
        tick();
        wv0=0;

        // A younger ready instruction must bypass an older blocked one.
        dv0=1; ds10=40; ds1r0=0; ds2r0=1; dd0=36; dr0=2; df0=1; dpayload0=32'hE;
        dv1=1; ds1r1=1; ds2r1=1; dd1=37; dr1=3; df1=1; dpayload1=32'hF;
        tick();
        clear_dispatch();
        #1;
        if (!iv0 || ip0 != 32'hF || iv1)
            $fatal(1, "younger ready op did not bypass blocked older op");
        tick();

        wv0=1; wd0=40;
        #1;
        if (!iv0 || ip0 != 32'hE)
            $fatal(1, "bypassed older op did not issue after wakeup");
        tick();
        wv0=0;

        dv0=1; ds1r0=1; ds2r0=1; dd0=34; dr0=2; df0=1; dpayload0=32'hC;
        dv1=1; ds1r1=1; ds2r1=1; dd1=35; dr1=3; df1=1; dpayload1=32'hD;
        tick();
        clear_dispatch();
        #1;
        if (!iv0 || !iv1 || ip0 != 32'hC || ip1 != 32'hD)
            $fatal(1, "age-ordered dual issue failed");
        tick();
        flush=1;
        tick();
        flush=0;
        if (iv0 || iv1) $fatal(1, "IQ flush failed");

        dv0=1; ds1r0=1; ds2r0=1; dd0=36; dr0=4; df0=1;
        dpayload0=32'hE; bypass0=1;
        #1;
        if (!dready || !empty) $fatal(1, "IQ bypass readiness mismatch");
        tick();
        clear_dispatch();
        #1;
        if (!empty || iv0 || iv1)
            $fatal(1, "IQ retained a directly issued uop");

        // Age ordering must remain correct when the sequence counter wraps.
        flush=1;
        tick();
        flush=0;
        dut.next_age=16'hfffe;
        ia0=0;
        ia1=0;
        dv0=1; ds1r0=1; ds2r0=1; dr0=5; df0=1; dpayload0=32'h11;
        dv1=1; ds1r1=1; ds2r1=1; dr1=6; df1=1; dpayload1=32'h12;
        tick();
        clear_dispatch();
        dv0=1; ds1r0=1; ds2r0=1; dr0=7; df0=1; dpayload0=32'h13;
        tick();
        clear_dispatch();
        #1;
        if (!iv0 || !iv1 || ip0 != 32'h11 || ip1 != 32'h12)
            $fatal(1, "IQ age ordering failed across counter wrap");

        $display("tb_ooo_issue_queue: PASS");
        $finish;
    end
endmodule
