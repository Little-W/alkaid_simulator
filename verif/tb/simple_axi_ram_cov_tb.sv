`timescale 1ns/1ps

// Self-checking AXI4 traffic for the simple simulation RAM.  The test holds
// both response channels for a cycle, runs multi-beat bursts, and varies every
// byte strobe so the RAM behavior remains visible in the final VDB.
module simple_axi_ram_cov_tb;
    localparam int ADDR_WIDTH = 12;
    localparam int DATA_WIDTH = 32;
    localparam int ID_WIDTH = 2;

    logic clk = 1'b0;
    logic rst_n;
    logic [ID_WIDTH-1:0] awid;
    logic [ADDR_WIDTH-1:0] awaddr;
    logic [7:0] awlen;
    logic [2:0] awsize;
    logic [1:0] awburst;
    logic awvalid;
    wire awready;
    logic [DATA_WIDTH-1:0] wdata;
    logic [DATA_WIDTH/8-1:0] wstrb;
    logic wlast;
    logic wvalid;
    wire wready;
    wire [ID_WIDTH-1:0] bid;
    wire [1:0] bresp;
    wire bvalid;
    logic bready;
    logic [ID_WIDTH-1:0] arid;
    logic [ADDR_WIDTH-1:0] araddr;
    logic [7:0] arlen;
    logic [2:0] arsize;
    logic [1:0] arburst;
    logic arvalid;
    wire arready;
    wire [ID_WIDTH-1:0] rid;
    wire [DATA_WIDTH-1:0] rdata;
    wire [1:0] rresp;
    wire rlast;
    wire rvalid;
    logic rready;

    int pass_count;
    int fail_count;

    always #5 clk = ~clk;

    simple_axi_ram #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .ID_WIDTH(ID_WIDTH),
        .DEPTH_WORDS(32)
    ) dut (
        .aclk(clk), .aresetn(rst_n),
        .s_axi_awid(awid), .s_axi_awaddr(awaddr), .s_axi_awlen(awlen),
        .s_axi_awsize(awsize), .s_axi_awburst(awburst),
        .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wlast(wlast),
        .s_axi_wvalid(wvalid), .s_axi_wready(wready), .s_axi_bid(bid),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_arid(arid), .s_axi_araddr(araddr), .s_axi_arlen(arlen),
        .s_axi_arsize(arsize), .s_axi_arburst(arburst),
        .s_axi_arvalid(arvalid), .s_axi_arready(arready), .s_axi_rid(rid),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rlast(rlast),
        .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );

    task automatic expect32(
        input string label,
        input logic [31:0] expected,
        input logic [31:0] actual
    );
        begin
            if (actual === expected) begin
                pass_count++;
                $display("COV_PASS %s expected=%08x actual=%08x",
                         label, expected, actual);
            end else begin
                fail_count++;
                $error("COV_FAIL %s expected=%08x actual=%08x",
                       label, expected, actual);
            end
        end
    endtask

    task automatic expect_bit(
        input string label,
        input logic expected,
        input logic actual
    );
        begin
            if (actual === expected) begin
                pass_count++;
                $display("COV_PASS %s expected=%0b actual=%0b",
                         label, expected, actual);
            end else begin
                fail_count++;
                $error("COV_FAIL %s expected=%0b actual=%0b",
                       label, expected, actual);
            end
        end
    endtask

    task automatic wait_aw;
        integer cycles;
        begin
            cycles = 0;
            while (!awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "simple RAM AW timeout");
            end
        end
    endtask

    task automatic wait_w;
        integer cycles;
        begin
            cycles = 0;
            while (!wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "simple RAM W timeout");
            end
        end
    endtask

    task automatic send_aw(
        input logic [ID_WIDTH-1:0] id,
        input logic [ADDR_WIDTH-1:0] address,
        input logic [7:0] beats_minus_one
    );
        begin
            @(negedge clk);
            awid = id;
            awaddr = address;
            awlen = beats_minus_one;
            awsize = 3'd2;
            awburst = 2'b01;
            awvalid = 1'b1;
            wait_aw();
            @(posedge clk);
            @(negedge clk);
            awvalid = 1'b0;
        end
    endtask

    task automatic send_w(
        input logic [31:0] data,
        input logic [3:0] strobe,
        input logic last
    );
        begin
            @(negedge clk);
            wdata = data;
            wstrb = strobe;
            wlast = last;
            wvalid = 1'b1;
            wait_w();
            @(posedge clk);
            @(negedge clk);
            wvalid = 1'b0;
            wlast = 1'b0;
            wstrb = '0;
        end
    endtask

    task automatic consume_b(input logic [ID_WIDTH-1:0] expected_id);
        integer cycles;
        begin
            cycles = 0;
            while (!bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "simple RAM B timeout");
            end
            #1;
            expect32("simple RAM B response", 32'd0, {30'd0, bresp});
            expect32("simple RAM BID", {30'd0, expected_id}, {30'd0, bid});
            // Keep BVALID high through a full cycle before completing it.
            @(negedge clk);
            bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            bready = 1'b0;
            expect_bit("simple RAM B retires", 1'b0, bvalid);
        end
    endtask

    task automatic send_ar(
        input logic [ID_WIDTH-1:0] id,
        input logic [ADDR_WIDTH-1:0] address,
        input logic [7:0] beats_minus_one
    );
        integer cycles;
        begin
            @(negedge clk);
            arid = id;
            araddr = address;
            arlen = beats_minus_one;
            arsize = 3'd2;
            arburst = 2'b01;
            arvalid = 1'b1;
            cycles = 0;
            while (!arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "simple RAM AR timeout");
            end
            @(posedge clk);
            @(negedge clk);
            arvalid = 1'b0;
        end
    endtask

    task automatic consume_r(
        input logic [ID_WIDTH-1:0] expected_id,
        input logic [31:0] expected_data,
        input logic expected_last
    );
        integer cycles;
        begin
            cycles = 0;
            while (!rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 20) $fatal(1, "simple RAM R timeout");
            end
            #1;
            expect32("simple RAM R response", 32'd0, {30'd0, rresp});
            expect32("simple RAM RID", {30'd0, expected_id}, {30'd0, rid});
            expect32("simple RAM read data", expected_data, rdata);
            expect_bit("simple RAM RLAST", expected_last, rlast);
            // RVALID remains asserted across this deliberate one-cycle hold.
            @(negedge clk);
            rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rready = 1'b0;
        end
    endtask

    initial begin
        rst_n = 1'b0;
        awid = '0;
        awaddr = '0;
        awlen = '0;
        awsize = '0;
        awburst = '0;
        awvalid = 1'b0;
        wdata = '0;
        wstrb = '0;
        wlast = 1'b0;
        wvalid = 1'b0;
        bready = 1'b0;
        arid = '0;
        araddr = '0;
        arlen = '0;
        arsize = '0;
        arburst = '0;
        arvalid = 1'b0;
        rready = 1'b0;
        pass_count = 0;
        fail_count = 0;

        repeat (2) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);
        expect_bit("simple RAM reset AWREADY", 1'b1, awready);
        expect_bit("simple RAM reset ARREADY", 1'b1, arready);

        // Verify initialized RAM and a two-beat read burst.
        send_ar(2'h1, 12'h010, 8'd1);
        consume_r(2'h1, 32'hc0ff_ee04, 1'b0);
        consume_r(2'h1, 32'hc0ff_ee05, 1'b1);

        // A two-beat write executes all four byte-write enables both asserted
        // and deasserted, then holds BVALID until the explicit handshake.
        send_aw(2'h2, 12'h020, 8'd1);
        send_w(32'h1122_3344, 4'b1111, 1'b0);
        send_w(32'haabb_ccdd, 4'b0000, 1'b1);
        consume_b(2'h2);

        // A final one-beat partial write proves independent byte preservation.
        send_aw(2'h3, 12'h024, 8'd0);
        send_w(32'h5566_7788, 4'b0101, 1'b1);
        consume_b(2'h3);

        send_ar(2'h2, 12'h020, 8'd1);
        consume_r(2'h2, 32'h1122_3344, 1'b0);
        consume_r(2'h2, 32'hc066_ee88, 1'b1);
        send_ar(2'h3, 12'h024, 8'd0);
        consume_r(2'h3, 32'hc066_ee88, 1'b1);

        if (fail_count != 0)
            $fatal(1, "COV_CASE_FAIL module=simple_axi_ram pass=%0d fail=%0d",
                   pass_count, fail_count);
        $display("COV_CASE_PASS module=simple_axi_ram pass=%0d fail=0", pass_count);
        $finish;
    end

    initial begin
        #50us;
        $fatal(1, "COV_CASE_TIMEOUT module=simple_axi_ram");
    end
endmodule
