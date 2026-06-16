`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_load_unit;
    reg clk = 0;
    reg rst_n = 0;
    reg flush = 0;
    always #5 clk = ~clk;

    reg req_valid = 0;
    wire req_ready;
    reg [31:0] req_pc = 0;
    reg [`OOO_ROB_TAG_WIDTH-1:0] req_rob_tag = 0;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] req_dst = 0;
    reg [31:0] req_addr = 0;
    reg [4:0] req_op = 0;
    reg [3:0] req_forward_mask = 0;
    reg [31:0] req_forward_data = 0;
    wire done;
    wire [31:0] done_pc;
    wire [`OOO_ROB_TAG_WIDTH-1:0] done_rob_tag;
    wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] done_dst;
    wire [31:0] done_data;
    wire busy;
    wire [31:0] araddr;
    wire [2:0] arprot;
    wire arvalid;
    reg arready = 0;
    reg [31:0] rdata = 0;
    reg rvalid = 0;
    wire rready;

    ooo_load_unit dut (
        .clk(clk), .rst_n(rst_n), .flush_i(flush),
        .req_valid_i(req_valid), .req_ready_o(req_ready),
        .req_pc_i(req_pc), .req_rob_tag_i(req_rob_tag),
        .req_dst_i(req_dst), .req_addr_i(req_addr), .req_op_i(req_op),
        .req_forward_mask_i(req_forward_mask),
        .req_forward_data_i(req_forward_data),
        .done_o(done), .done_pc_o(done_pc), .done_rob_tag_o(done_rob_tag),
        .done_dst_o(done_dst), .done_data_o(done_data), .busy_o(busy),
        .M_AXI_ARADDR(araddr), .M_AXI_ARPROT(arprot),
        .M_AXI_ARVALID(arvalid), .M_AXI_ARREADY(arready),
        .M_AXI_RDATA(rdata), .M_AXI_RRESP(2'b0), .M_AXI_RVALID(rvalid),
        .M_AXI_RREADY(rready)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task start_load;
        input [31:0] pc;
        input [`OOO_ROB_TAG_WIDTH-1:0] tag;
        input [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dst;
        input [31:0] addr;
        input [4:0] op;
        begin
            req_pc = pc;
            req_rob_tag = tag;
            req_dst = dst;
            req_addr = addr;
            req_op = op;
            req_forward_mask = 0;
            req_forward_data = 0;
            req_valid = 1;
            if (!req_ready) $fatal(1, "load unit rejected idle request");
            tick();
            req_valid = 0;
        end
    endtask

    task start_forwarded_load;
        input [31:0] pc;
        input [`OOO_ROB_TAG_WIDTH-1:0] tag;
        input [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dst;
        input [31:0] addr;
        input [4:0] op;
        input [3:0] mask;
        input [31:0] data;
        begin
            req_pc = pc;
            req_rob_tag = tag;
            req_dst = dst;
            req_addr = addr;
            req_op = op;
            req_forward_mask = mask;
            req_forward_data = data;
            req_valid = 1;
            if (!req_ready) $fatal(1, "load unit rejected forwarded request");
            tick();
            req_valid = 0;
            req_forward_mask = 0;
            req_forward_data = 0;
        end
    endtask

    task respond;
        input [31:0] expected_addr;
        input [31:0] data;
        begin
            if (!arvalid || (araddr != expected_addr))
                $fatal(1, "load address mismatch");
            arready = 1;
            rvalid = 1;
            rdata = data;
            tick();
            arready = 0;
            rvalid = 0;
        end
    endtask

    task accept_addr;
        input [31:0] expected_addr;
        begin
            if (!arvalid || (araddr != expected_addr))
                $fatal(1, "load address mismatch");
            arready = 1;
            tick();
            arready = 0;
        end
    endtask

    task send_response;
        input [31:0] data;
        begin
            if (!rready) $fatal(1, "load response was not accepted");
            rvalid = 1;
            rdata = data;
            tick();
            rvalid = 0;
        end
    endtask

    initial begin
        tick();
        rst_n = 1;
        tick();

        start_load(32'h1000, 4'h3, 6'd35, 32'h2001, 5'b01000);
        respond(32'h2000, 32'h44332211);
        if (!done || done_pc != 32'h1000 || done_rob_tag != 4'h3 ||
            done_dst != 6'd35 || done_data != 32'h22)
            $fatal(1, "byte load completion mismatch");
        tick();

        start_load(32'h1004, 4'h4, 6'd36, 32'h2002, 5'b00100);
        respond(32'h2000, 32'h44332211);
        if (!busy || done) $fatal(1, "cross-word load completed early");
        respond(32'h2004, 32'h88776655);
        if (!done || done_data != 32'h66554433)
            $fatal(1, "cross-word load result mismatch");
        tick();

        start_load(32'h1008, 4'h5, 6'd37, 32'h3000, 5'b00100);
        accept_addr(32'h3000);
        start_load(32'h100c, 4'h6, 6'd38, 32'h3004, 5'b00100);
        accept_addr(32'h3004);
        if (!busy) $fatal(1, "multiple outstanding loads were not held");
        send_response(32'hdeadbeef);
        if (!done || done_rob_tag != 4'h5 || done_data != 32'hdeadbeef)
            $fatal(1, "first outstanding load completion mismatch");
        send_response(32'h12345678);
        if (!done || done_rob_tag != 4'h6 || done_data != 32'h12345678)
            $fatal(1, "second outstanding load completion mismatch");
        tick();

        start_load(32'h1008, 4'h5, 6'd37, 32'h3000, 5'b00100);
        if (!arvalid) $fatal(1, "discard test did not request address");
        arready = 1;
        tick();
        arready = 0;
        flush = 1;
        tick();
        tick();
        flush = 0;
        if (!busy || done) $fatal(1, "flushed outstanding load was not held");
        rvalid = 1;
        rdata = 32'hdeadbeef;
        tick();
        rvalid = 0;
        if (done || busy) $fatal(1, "flushed load response was not discarded");

        start_forwarded_load(32'h1010, 4'h7, 6'd39, 32'h4000,
                             5'b00100, 4'b1111, 32'hdeadbeef);
        if (arvalid) $fatal(1, "fully forwarded load accessed memory");
        tick();
        if (!done || done_rob_tag != 4'h7 || done_data != 32'hdeadbeef)
            $fatal(1, "fully forwarded load completion mismatch");
        tick();

        start_forwarded_load(32'h1014, 4'h8, 6'd40, 32'h4000,
                             5'b00100, 4'b0101, 32'h00cc00aa);
        respond(32'h4000, 32'h44332211);
        if (!done || done_rob_tag != 4'h8 || done_data != 32'h44cc22aa)
            $fatal(1, "partially forwarded load merge mismatch");
        tick();

        $display("tb_ooo_load_unit: PASS");
        $finish;
    end
endmodule
