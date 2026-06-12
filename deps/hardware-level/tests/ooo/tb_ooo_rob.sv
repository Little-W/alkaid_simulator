`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_rob;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    always #5 clk = ~clk;

    reg av0, av1, awe0, awe1, aser0, aser1, astore0, astore1;
    reg abr0, abr1, acbr0, acbr1;
    reg [31:0] apc0, apc1;
    reg [31:0] anpc0, anpc1;
    reg [4:0] aa0, aa1;
    reg [5:0] aph0, aph1, ast0, ast1;
    wire aready;
    wire [`OOO_ROB_TAG_WIDTH-1:0] at0, at1;
    reg cv0, cv1;
    reg [`OOO_ROB_TAG_WIDTH-1:0] ct0, ct1;
    wire rv0, rv1;
    wire [31:0] rpc0, rpc1;
    wire [31:0] rnpc0, rnpc1;
    wire rwe0, rwe1, rser0, rser1, rbr0, rbr1, rmp0, rmp1;
    wire [4:0] ra0, ra1;
    wire [5:0] rph0, rph1, rst0, rst1;
    wire empty;
    wire [`OOO_ROB_INDEX_WIDTH:0] count;
    reg store_done;
    reg [`OOO_ROB_TAG_WIDTH-1:0] store_done_tag;
    wire store_head_valid;
    wire [`OOO_ROB_TAG_WIDTH-1:0] store_head_tag;
    wire store_pending;

    ooo_rob dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush), .alloc_accept_i(1'b1),
        .alloc_valid0_i(av0), .alloc_pc0_i(apc0), .alloc_we0_i(awe0),
        .alloc_arch0_i(aa0), .alloc_phys0_i(aph0), .alloc_stale0_i(ast0),
        .alloc_serial0_i(aser0), .alloc_store0_i(astore0),
        .alloc_branch0_i(abr0),
        .alloc_cond_branch0_i(acbr0),
        .alloc_next_pc0_i(anpc0),
        .alloc_valid1_i(av1), .alloc_pc1_i(apc1), .alloc_we1_i(awe1),
        .alloc_arch1_i(aa1), .alloc_phys1_i(aph1), .alloc_stale1_i(ast1),
        .alloc_serial1_i(aser1), .alloc_store1_i(astore1),
        .alloc_branch1_i(abr1),
        .alloc_cond_branch1_i(acbr1),
        .alloc_next_pc1_i(anpc1),
        .alloc_ready_o(aready), .alloc_tag0_o(at0), .alloc_tag1_o(at1),
        .complete_valid0_i(cv0), .complete_tag0_i(ct0), .complete_data0_i(32'h11111111),
        .complete_valid1_i(cv1), .complete_tag1_i(ct1), .complete_data1_i(32'h22222222),
        .store_commit_done_i(store_done), .store_commit_tag_i(store_done_tag),
        .store_head_valid_o(store_head_valid),
        .store_head_tag_o(store_head_tag), .store_pending_o(store_pending),
        .retire_valid0_o(rv0), .retire_pc0_o(rpc0), .retire_we0_o(rwe0),
        .retire_arch0_o(ra0), .retire_phys0_o(rph0), .retire_stale0_o(rst0),
        .retire_data0_o(),
        .retire_serial0_o(rser0), .retire_branch0_o(rbr0),
        .retire_mispredict0_o(rmp0),
        .retire_next_pc0_o(rnpc0),
        .retire_valid1_o(rv1), .retire_pc1_o(rpc1), .retire_we1_o(rwe1),
        .retire_arch1_o(ra1), .retire_phys1_o(rph1), .retire_stale1_o(rst1),
        .retire_data1_o(),
        .retire_serial1_o(rser1), .retire_branch1_o(rbr1),
        .retire_mispredict1_o(rmp1),
        .retire_next_pc1_o(rnpc1),
        .empty_o(empty), .entry_count_o(count)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task clear_inputs;
        begin
            av0=0; av1=0; awe0=0; awe1=0; aser0=0; aser1=0;
            astore0=0; astore1=0; abr0=0; abr1=0;
            acbr0=0; acbr1=0;
            apc0=0; apc1=0; aa0=0; aa1=0; aph0=0; aph1=0; ast0=0; ast1=0;
            anpc0=0; anpc1=0;
            cv0=0; cv1=0; ct0=0; ct1=0; flush=0;
            store_done=0; store_done_tag=0;
        end
    endtask

    initial begin
        clear_inputs();
        tick();
        rst_n=1;
        tick();

        av0=1; apc0=32'h1000; anpc0=32'h2000; abr0=1;
        awe0=1; aa0=1; aph0=32; ast0=1;
        av1=1; apc1=32'h1004; anpc1=32'h1008;
        awe1=1; aa1=2; aph1=33; ast1=2;
        #1;
        if (!aready || at0 != 0 || at1 != 1) $fatal(1, "ROB dual allocation failed");
        tick();
        clear_inputs();
        if (count != 2) $fatal(1, "ROB count after allocation failed");

        cv1=1; ct1=1;
        tick();
        clear_inputs();
        if (rv0 || rv1) $fatal(1, "ROB retired around incomplete head");

        cv0=1; ct0=0;
        #1;
        if (!rv0 || !rv1) $fatal(1, "ROB did not dual-retire completed head pair");
        if (rpc0 != 32'h1000 || rpc1 != 32'h1004 || ra0 != 1 || ra1 != 2)
            $fatal(1, "ROB retirement metadata failed");
        if (!rbr0 || rnpc0 != 32'h2000 || rbr1 || rnpc1 != 32'h1008)
            $fatal(1, "ROB control-flow metadata failed");
        tick();
        clear_inputs();
        if (!empty || count != 0) $fatal(1, "ROB did not become empty");

        av0=1; apc0=32'h2000;
        tick();
        clear_inputs();
        flush=1;
        tick();
        flush=0;
        if (!empty || count != 0) $fatal(1, "ROB flush failed");

        av0=1; apc0=32'h3000; astore0=1;
        tick();
        clear_inputs();
        cv0=1; ct0=0;
        #1;
        if (rv0 || !store_head_valid || store_head_tag != 0 ||
            !store_pending)
            $fatal(1, "ROB store did not wait for ordered commit");
        tick();
        clear_inputs();
        if (rv0 || !store_head_valid)
            $fatal(1, "ROB store retired before write response");
        store_done=1; store_done_tag=0;
        #1;
        if (!rv0) $fatal(1, "ROB store did not retire after write response");
        tick();
        clear_inputs();
        if (!empty || store_pending) $fatal(1, "ROB store did not drain");

        $display("tb_ooo_rob: PASS");
        $finish;
    end
endmodule
