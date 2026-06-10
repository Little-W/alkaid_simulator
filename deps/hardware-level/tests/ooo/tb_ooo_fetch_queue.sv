`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_fetch_queue;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    always #5 clk = ~clk;

    reg in_valid0, in_pred0, in_valid1, in_pred1;
    reg [31:0] in_inst0, in_pc0, in_inst1, in_pc1;
    wire in_ready;
    reg [1:0] pop_count;
    wire v0, v1, p0, p1;
    wire [31:0] inst0, inst1, pc0, pc1;
    wire [2:0] count;

    ooo_fetch_queue dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush),
        .input_valid0_i(in_valid0), .input_inst0_i(in_inst0),
        .input_pc0_i(in_pc0), .input_pred_branch0_i(in_pred0),
        .input_valid1_i(in_valid1), .input_inst1_i(in_inst1),
        .input_pc1_i(in_pc1), .input_pred_branch1_i(in_pred1),
        .input_ready_o(in_ready), .pop_count_i(pop_count),
        .output_valid0_o(v0), .output_inst0_o(inst0), .output_pc0_o(pc0),
        .output_pred_branch0_o(p0),
        .output_valid1_o(v1), .output_inst1_o(inst1), .output_pc1_o(pc1),
        .output_pred_branch1_o(p1), .entry_count_o(count)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task push;
        input [31:0] pc;
        input [31:0] inst;
        input pred;
        begin
            in_valid0=1; in_pc0=pc; in_inst0=inst; in_pred0=pred;
            #1;
            if (!in_ready) $fatal(1, "fetch queue rejected input");
            tick();
            in_valid0=0;
        end
    endtask

    initial begin
        in_valid0=0; in_pred0=0; in_inst0=0; in_pc0=0;
        in_valid1=0; in_pred1=0; in_inst1=0; in_pc1=0; pop_count=0;
        tick();
        rst_n=1;
        tick();

        in_valid0=1; in_pc0=32'h1000; in_inst0=32'h00000013; in_pred0=0;
        in_valid1=1; in_pc1=32'h1004; in_inst1=32'h00100093; in_pred1=1;
        tick();
        in_valid0=0; in_valid1=0;
        if (!v0 || !v1 || pc0 != 32'h1000 || pc1 != 32'h1004 || !p1)
            $fatal(1, "fetch queue dual output mismatch");

        // Pop two while accepting a new instruction; ordering must be preserved.
        pop_count=2; in_valid0=1; in_pc0=32'h1008; in_inst0=32'h00200113; in_pred0=0;
        tick();
        pop_count=0; in_valid0=0;
        #1;
        if (!v0 || v1 || pc0 != 32'h1008 || count != 1)
            $fatal(1, "fetch queue simultaneous pop/push mismatch");

        push(32'h100c, 32'h00300193, 0);
        push(32'h1010, 32'h00400213, 0);
        pop_count=1;
        tick();
        pop_count=0;
        if (!v0 || !v1 || pc0 != 32'h100c || pc1 != 32'h1010)
            $fatal(1, "fetch queue single-pop mismatch");

        flush=1;
        tick();
        flush=0;
        if (v0 || v1 || count != 0) $fatal(1, "fetch queue flush failed");

        // Empty queue must expose and consume both incoming instructions
        // without first writing them into the FIFO.
        in_valid0=1; in_pc0=32'h2000; in_inst0=32'h00500293; in_pred0=0;
        in_valid1=1; in_pc1=32'h2004; in_inst1=32'h00600313; in_pred1=1;
        pop_count=2;
        #1;
        if (!in_ready || !v0 || !v1 || pc0 != 32'h2000 ||
            pc1 != 32'h2004 || !p1)
            $fatal(1, "fetch queue empty bypass mismatch");
        tick();
        in_valid0=0; in_valid1=0; pop_count=0;
        #1;
        if (v0 || v1 || count != 0)
            $fatal(1, "fetch queue bypassed inputs were retained");

        // A queued head and a fresh input must form a dual output; only the
        // second fresh input remains queued after both outputs are consumed.
        push(32'h3000, 32'h00700393, 0);
        in_valid0=1; in_pc0=32'h3004; in_inst0=32'h00800413; in_pred0=1;
        in_valid1=1; in_pc1=32'h3008; in_inst1=32'h00900493; in_pred1=0;
        pop_count=2;
        #1;
        if (!v0 || !v1 || pc0 != 32'h3000 || pc1 != 32'h3004 || !p1)
            $fatal(1, "fetch queue partial bypass mismatch");
        tick();
        in_valid0=0; in_valid1=0; pop_count=0;
        #1;
        if (!v0 || v1 || pc0 != 32'h3008 || count != 1)
            $fatal(1, "fetch queue partial bypass retention mismatch");

        $display("tb_ooo_fetch_queue: PASS");
        $finish;
    end
endmodule
