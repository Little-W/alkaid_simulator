`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_store_unit;
    localparam [`OOO_ROB_TAG_WIDTH-1:0] NEXT_GENERATION_TAG =
        `OOO_ROB_ENTRIES;

    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    always #5 clk = ~clk;

    reg alloc_accept = 0;
    reg alloc_valid0 = 0;
    reg alloc_valid1 = 0;
    reg [`OOO_ROB_TAG_WIDTH-1:0] alloc_tag0 = 0;
    reg [`OOO_ROB_TAG_WIDTH-1:0] alloc_tag1 = 0;
    reg req_valid = 0;
    wire req_ready;
    reg [`OOO_ROB_TAG_WIDTH-1:0] req_tag = 0;
    reg [31:0] req_addr = 0;
    reg [31:0] req_data = 0;
    reg [2:0] req_op = 0;
    reg commit_valid = 0;
    reg [`OOO_ROB_TAG_WIDTH-1:0] commit_tag = 0;
    wire commit_done;
    wire [`OOO_ROB_TAG_WIDTH-1:0] commit_done_tag;
    wire busy;
    reg load_query_valid = 0;
    reg [`OOO_ROB_TAG_WIDTH-1:0] load_query_tag = 0;
    reg [31:0] load_query_addr = 0;
    reg [4:0] load_query_op = 0;
    wire load_query_safe;
    wire [3:0] load_query_forward_mask;
    wire [31:0] load_query_forward_data;
    wire [31:0] awaddr;
    wire awvalid;
    reg awready = 0;
    wire [31:0] wdata;
    wire [3:0] wstrb;
    wire wvalid;
    reg wready = 0;
    reg bvalid = 0;
    wire bready;

    ooo_store_unit dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush),
        .alloc_accept_i(alloc_accept), .alloc_valid0_i(alloc_valid0),
        .alloc_rob_tag0_i(alloc_tag0), .alloc_valid1_i(alloc_valid1),
        .alloc_rob_tag1_i(alloc_tag1),
        .req_valid_i(req_valid), .req_ready_o(req_ready),
        .req_rob_tag_i(req_tag), .req_addr_i(req_addr),
        .req_data_i(req_data), .req_op_i(req_op),
        .commit_valid_i(commit_valid), .commit_rob_tag_i(commit_tag),
        .commit_done_o(commit_done),
        .commit_done_rob_tag_o(commit_done_tag), .busy_o(busy),
        .load_query_valid_i(load_query_valid),
        .load_query_rob_tag_i(load_query_tag),
        .load_query_addr_i(load_query_addr), .load_query_op_i(load_query_op),
        .load_query_safe_o(load_query_safe),
        .load_query_forward_mask_o(load_query_forward_mask),
        .load_query_forward_data_o(load_query_forward_data),
        .M_AXI_AWADDR(awaddr), .M_AXI_AWPROT(), .M_AXI_AWVALID(awvalid),
        .M_AXI_AWREADY(awready), .M_AXI_WDATA(wdata),
        .M_AXI_WSTRB(wstrb), .M_AXI_WVALID(wvalid),
        .M_AXI_WREADY(wready), .M_AXI_BRESP(2'b0),
        .M_AXI_BVALID(bvalid), .M_AXI_BREADY(bready)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    initial begin
        tick();
        rst_n = 1;
        tick();

        alloc_accept = 1;
        alloc_valid0 = 1;
        alloc_tag0 = 4'h3;
        tick();
        alloc_accept = 0;
        alloc_valid0 = 0;
        load_query_valid = 1;
        load_query_tag = 4'h4;
        load_query_addr = 32'h8010_2000;
        load_query_op = 5'b00100;
        #1;
        if (load_query_safe)
            $fatal(1, "load bypassed unresolved older store");

        req_valid = 1;
        req_tag = 4'h3;
        req_addr = 32'h8010_1001;
        req_data = 32'haabbccdd;
        req_op = 3'b100;
        if (!req_ready) $fatal(1, "store request not ready");
        tick();
        req_valid = 0;
        #1;
        if (!load_query_safe)
            $fatal(1, "non-alias load did not bypass resolved store");
        load_query_addr = 32'h8010_1002;
        #1;
        if (!load_query_safe || load_query_forward_mask != 4'b0111 ||
            load_query_forward_data != 32'h00aabbcc)
            $fatal(1, "alias load forwarding mismatch");
        load_query_valid = 0;

        if (awvalid || wvalid || busy)
            $fatal(1, "store became visible before ROB commit");

        commit_valid = 1;
        commit_tag = 4'h3;
        tick();
        commit_valid = 0;
        if (!busy || !awvalid || !wvalid || awaddr != 32'h8010_1000 ||
            wdata != 32'hbbccdd00 || wstrb != 4'b1110)
            $fatal(1, "first cross-word store beat mismatch");

        awready = 1;
        wready = 1;
        tick();
        awready = 0;
        wready = 0;
        if (!bready) $fatal(1, "store response channel not ready");
        bvalid = 1;
        tick();
        bvalid = 0;
        if (!awvalid || !wvalid || awaddr != 32'h8010_1004 ||
            wdata != 32'h000000aa || wstrb != 4'b0001)
            $fatal(1, "second cross-word store beat mismatch");

        awready = 1;
        wready = 1;
        tick();
        awready = 0;
        wready = 0;
        if (!commit_done || commit_done_tag != 4'h3 || !busy)
            $fatal(1, "cross-word store did not release ROB after request");
        bvalid = 1;
        tick();
        bvalid = 0;
        if (busy)
            $fatal(1, "cross-word store did not drain after response");
        tick();

        alloc_accept = 1;
        alloc_valid0 = 1;
        alloc_tag0 = 4'h4;
        tick();
        alloc_accept = 0;
        alloc_valid0 = 0;
        req_valid = 1;
        req_tag = 4'h4;
        req_addr = 32'h8010_2000;
        req_data = 32'h12345678;
        req_op = 3'b100;
        tick();
        req_valid = 0;
        flush = 1;
        tick();
        flush = 0;
        commit_valid = 1;
        commit_tag = 4'h4;
        tick();
        commit_valid = 0;
        if (busy || awvalid || wvalid)
            $fatal(1, "flushed speculative store became visible");

        alloc_accept = 1;
        alloc_valid0 = 1;
        alloc_tag0 = 4'h0;
        tick();
        alloc_accept = 0;
        alloc_valid0 = 0;
        req_valid = 1;
        req_tag = 4'h0;
        req_addr = 32'h8010_3000;
        req_data = 32'hdeadbeef;
        req_op = 3'b100;
        tick();
        req_valid = 0;
        commit_valid = 1;
        commit_tag = 4'h0;
        tick();
        commit_valid = 0;
        awready = 1;
        wready = 1;
        tick();
        awready = 0;
        wready = 0;
        if (!commit_done || !busy)
            $fatal(1, "store did not release ROB before response");

        flush = 1;
        tick();
        flush = 0;
        alloc_accept = 1;
        alloc_valid0 = 1;
        alloc_tag0 = NEXT_GENERATION_TAG;
        tick();
        alloc_accept = 0;
        alloc_valid0 = 0;
        req_valid = 1;
        req_tag = NEXT_GENERATION_TAG;
        req_addr = 32'h8010_4000;
        req_data = 32'hcafef00d;
        req_op = 3'b100;
        tick();
        req_valid = 0;
        bvalid = 1;
        tick();
        bvalid = 0;
        if (busy)
            $fatal(1, "old store response did not drain");

        commit_valid = 1;
        commit_tag = NEXT_GENERATION_TAG;
        tick();
        commit_valid = 0;
        if (!busy || !awvalid || !wvalid || awaddr != 32'h8010_4000 ||
            wdata != 32'hcafef00d || wstrb != 4'b1111)
            $fatal(1, "old response cleared reallocated store entry");
        awready = 1;
        wready = 1;
        tick();
        awready = 0;
        wready = 0;
        if (!commit_done)
            $fatal(1, "reallocated store did not release ROB");
        bvalid = 1;
        tick();
        bvalid = 0;
        if (busy)
            $fatal(1, "reallocated store did not drain");

        // Two older stores may contribute bytes; the youngest matching store
        // wins for each byte independently.
        alloc_accept = 1;
        alloc_valid0 = 1;
        alloc_valid1 = 1;
        alloc_tag0 = 5'h5;
        alloc_tag1 = 5'h6;
        tick();
        alloc_accept = 0;
        alloc_valid0 = 0;
        alloc_valid1 = 0;
        req_valid = 1;
        req_tag = 5'h5;
        req_addr = 32'h8010_5000;
        req_data = 32'h11223344;
        req_op = 3'b100;
        tick();
        req_tag = 5'h6;
        req_addr = 32'h8010_5001;
        req_data = 32'h000000aa;
        req_op = 3'b001;
        tick();
        req_valid = 0;
        load_query_valid = 1;
        load_query_tag = 5'h7;
        load_query_addr = 32'h8010_5000;
        load_query_op = 5'b00100;
        #1;
        if (!load_query_safe || load_query_forward_mask != 4'b1111 ||
            load_query_forward_data != 32'h1122aa44)
            $fatal(1, "youngest-store byte merge mismatch");

        load_query_addr = `APB_BASE_ADDR;
        #1;
        if (load_query_safe || load_query_forward_mask != 0)
            $fatal(1, "MMIO load bypassed older stores");
        load_query_valid = 0;

        // The second committed store may issue before the first B response.
        commit_valid = 1;
        commit_tag = 5'h5;
        tick();
        awready = 1;
        wready = 1;
        tick();
        awready = 0;
        wready = 0;
        if (!commit_done)
            $fatal(1, "first outstanding store did not release ROB");
        commit_tag = 5'h6;
        #1;
        if (!awvalid || !wvalid || awaddr != 32'h8010_5000 ||
            wdata != 32'h0000aa00 || wstrb != 4'b0010)
            $fatal(1, "second store did not issue before first response");
        awready = 1;
        wready = 1;
        tick();
        commit_valid = 0;
        awready = 0;
        wready = 0;
        if (!commit_done || dut.resp_count != 2)
            $fatal(1, "multiple outstanding write beats were not tracked");
        bvalid = 1;
        tick();
        if (!busy || dut.resp_count != 1)
            $fatal(1, "first outstanding response drained incorrectly");
        tick();
        bvalid = 0;
        if (busy || dut.resp_count != 0)
            $fatal(1, "second outstanding response did not drain");

        // Fill all four response FIFO entries before allowing any B response.
        for (integer outstanding_i = 0; outstanding_i < 4;
             outstanding_i = outstanding_i + 1) begin
            alloc_accept = 1;
            alloc_valid0 = 1;
            alloc_tag0 = 5'h8 + outstanding_i;
            tick();
            alloc_accept = 0;
            alloc_valid0 = 0;
            req_valid = 1;
            req_tag = 5'h8 + outstanding_i;
            req_addr = 32'h8010_6000 + outstanding_i * 4;
            req_data = 32'h60000000 + outstanding_i;
            req_op = 3'b100;
            tick();
            req_valid = 0;
        end
        commit_valid = 1;
        awready = 1;
        wready = 1;
        for (integer outstanding_i = 0; outstanding_i < 4;
             outstanding_i = outstanding_i + 1) begin
            commit_tag = 5'h8 + outstanding_i;
            tick();
            if (!commit_done)
                $fatal(1, "outstanding store %0d did not release ROB",
                       outstanding_i);
        end
        commit_valid = 0;
        awready = 0;
        wready = 0;
        if (dut.resp_count != 4 || !busy)
            $fatal(1, "response FIFO did not reach depth four: %0d",
                   dut.resp_count);
        bvalid = 1;
        repeat (4) tick();
        bvalid = 0;
        if (dut.resp_count != 0 || busy)
            $fatal(1, "four outstanding responses did not drain");

        $display("tb_ooo_store_unit: PASS");
        $finish;
    end
endmodule
