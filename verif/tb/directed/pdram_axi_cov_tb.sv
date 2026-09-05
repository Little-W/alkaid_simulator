`timescale 1ns/1ps

// Native AXI4-Full regression for the external pseudo-dual RAM controller.
// It queues multiple descriptors before retiring B/R, checks IDs, burst
// progression, lock retention, RLAST and WLAST error handling.
module pdram_axi_cov_tb;
    localparam int ADDR_WIDTH = 8;
    localparam int DATA_WIDTH = 32;
    localparam int ID_WIDTH = 3;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic [ID_WIDTH-1:0] awid;
    logic [ADDR_WIDTH-1:0] awaddr;
    logic [7:0] awlen;
    logic [2:0] awsize;
    logic [1:0] awburst;
    logic awlock;
    logic [3:0] awcache, awqos;
    logic [2:0] awprot;
    logic awvalid;
    wire awready;
    logic [DATA_WIDTH-1:0] wdata;
    logic [DATA_WIDTH/8-1:0] wstrb;
    logic wlast, wvalid;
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
    logic arlock;
    logic [3:0] arcache, arqos;
    logic [2:0] arprot;
    logic arvalid;
    wire arready;
    wire [ID_WIDTH-1:0] rid;
    wire [DATA_WIDTH-1:0] rdata;
    wire [1:0] rresp;
    wire rlast, rvalid;
    logic rready;
    wire [DATA_WIDTH-1:0] rdata_raw;
    wire [DATA_WIDTH-1:0] rdata_fifo_head;
    wire rdata_fifo_nonempty;
    wire [ADDR_WIDTH-1:0] ram_waddr, ram_raddr;
    wire [DATA_WIDTH-1:0] ram_wdata, ram_rdata;
    wire [DATA_WIDTH/8-1:0] ram_we_mask;
    wire ram_we;
    int checks;
    int fails;

    // The WRAP write below updates only the low half-word at 0xa8.  Seed that
    // word explicitly so its unchanged upper half has a defined architectural
    // value; INIT_MEM=0 deliberately leaves the RAM array unspecified.
    initial begin
        ram.mem_r[8'hA8 >> 2] = '0;
    end

    always #5 clk = ~clk;

    pdram_axi_controller #(
        .ADDR_WIDTH(ADDR_WIDTH), .DATA_WIDTH(DATA_WIDTH),
        .C_S_AXI_ID_WIDTH(ID_WIDTH), .C_S_AXI_DATA_WIDTH(DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(ADDR_WIDTH), .OUTSTANDING_DEPTH(4)
    ) dut (
        .S_AXI_ACLK(clk), .S_AXI_ARESETN(rst_n),
        .S_AXI_AWID(awid), .S_AXI_AWADDR(awaddr), .S_AXI_AWLEN(awlen),
        .S_AXI_AWSIZE(awsize), .S_AXI_AWBURST(awburst), .S_AXI_AWLOCK(awlock),
        .S_AXI_AWCACHE(awcache), .S_AXI_AWPROT(awprot), .S_AXI_AWQOS(awqos),
        .S_AXI_AWVALID(awvalid), .S_AXI_AWREADY(awready),
        .S_AXI_WDATA(wdata), .S_AXI_WSTRB(wstrb), .S_AXI_WLAST(wlast),
        .S_AXI_WVALID(wvalid), .S_AXI_WREADY(wready), .S_AXI_BID(bid),
        .S_AXI_BRESP(bresp), .S_AXI_BVALID(bvalid), .S_AXI_BREADY(bready),
        .S_AXI_ARID(arid), .S_AXI_ARADDR(araddr), .S_AXI_ARLEN(arlen),
        .S_AXI_ARSIZE(arsize), .S_AXI_ARBURST(arburst), .S_AXI_ARLOCK(arlock),
        .S_AXI_ARCACHE(arcache), .S_AXI_ARPROT(arprot), .S_AXI_ARQOS(arqos),
        .S_AXI_ARVALID(arvalid), .S_AXI_ARREADY(arready), .S_AXI_RID(rid),
        .S_AXI_RDATA(rdata), .S_AXI_RRESP(rresp), .S_AXI_RLAST(rlast),
        .S_AXI_RVALID(rvalid), .S_AXI_RREADY(rready),
        .S_AXI_RDATA_RAW(rdata_raw), .S_AXI_RDATA_FIFO_HEAD(rdata_fifo_head),
        .S_AXI_RDATA_FIFO_NONEMPTY(rdata_fifo_nonempty),
        .ram_waddr(ram_waddr), .ram_raddr(ram_raddr), .ram_wdata(ram_wdata),
        .ram_we_mask(ram_we_mask), .ram_we(ram_we), .ram_rdata(ram_rdata)
    );

    gnrl_ram_pseudo_dual #(
        .ADDR_WIDTH(ADDR_WIDTH), .DATA_WIDTH(DATA_WIDTH), .INIT_MEM(0)
    ) ram (
        .clk(clk), .rst_n(rst_n), .we_i(ram_we), .we_mask_i(ram_we_mask),
        .waddr_i(ram_waddr), .data_i(ram_wdata), .raddr_i(ram_raddr),
        .data_o(ram_rdata)
    );

    task automatic check(input string name, input logic condition);
        begin
            if (condition !== 1'b1) begin
                fails++;
                $display("COV_FAIL %s", name);
                $fatal(1, "COV_FAIL %s", name);
            end
            checks++;
            $display("COV_PASS %s", name);
        end
    endtask

    task automatic send_aw(
        input logic [ID_WIDTH-1:0] id, input logic [ADDR_WIDTH-1:0] addr,
        input logic [7:0] len, input logic [1:0] burst, input logic lock
    );
        int cycles;
        begin
            @(negedge clk);
            awid=id; awaddr=addr; awlen=len; awsize=3'd2; awburst=burst;
            awlock=lock; awvalid=1'b1; cycles=0;
            while (!awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for AWREADY");
            end
            @(posedge clk);
            @(negedge clk); awvalid=1'b0;
        end
    endtask

    task automatic send_w(
        input logic [DATA_WIDTH-1:0] data, input logic [3:0] strb,
        input logic last
    );
        int cycles;
        begin
            @(negedge clk);
            wdata=data; wstrb=strb; wlast=last; wvalid=1'b1; cycles=0;
            while (!wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for WREADY");
            end
            @(posedge clk);
            @(negedge clk); wvalid=1'b0; wlast=1'b0;
        end
    endtask

    task automatic send_ar(
        input logic [ID_WIDTH-1:0] id, input logic [ADDR_WIDTH-1:0] addr,
        input logic [7:0] len, input logic [1:0] burst, input logic lock
    );
        int cycles;
        begin
            @(negedge clk);
            arid=id; araddr=addr; arlen=len; arsize=3'd2; arburst=burst;
            arlock=lock; arvalid=1'b1; cycles=0;
            while (!arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 32) $fatal(1, "timeout waiting for ARREADY");
            end
            @(posedge clk);
            @(negedge clk); arvalid=1'b0;
        end
    endtask

    task automatic expect_b(
        input logic [ID_WIDTH-1:0] id, input logic [1:0] response
    );
        int cycles;
        begin
            cycles=0;
            while (!bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 64) $fatal(1, "timeout waiting for BVALID");
            end
            #1;
            check("BID", bid == id);
            check("BRESP", bresp == response);
            @(negedge clk); bready=1'b1;
            @(posedge clk); @(negedge clk); bready=1'b0;
        end
    endtask

    task automatic expect_r(
        input logic [ID_WIDTH-1:0] id, input logic [DATA_WIDTH-1:0] data,
        input logic last
    );
        int cycles;
        begin
            cycles=0;
            while (!rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 96) $fatal(1, "timeout waiting for RVALID");
            end
            #1;
            check("RID", rid == id);
            check("RDATA", rdata == data);
            check("RRESP", rresp == 2'b00);
            check("RLAST", rlast == last);
            check("R sideband valid", rdata_fifo_nonempty &&
                  (rdata_fifo_head == rdata) && (rdata_raw == rdata));
            @(negedge clk); rready=1'b1;
            @(posedge clk); @(negedge clk); rready=1'b0;
        end
    endtask

    initial begin
        awid='0; awaddr='0; awlen='0; awsize='0; awburst='0; awlock=0;
        awcache='0; awqos='0; awprot='0; awvalid=0;
        wdata='0; wstrb='0; wlast=0; wvalid=0; bready=0;
        arid='0; araddr='0; arlen='0; arsize='0; arburst='0; arlock=0;
        arcache='0; arqos='0; arprot='0; arvalid=0; rready=0;
        checks=0; fails=0;
        repeat (3) @(posedge clk);
        rst_n=1'b1;
        @(posedge clk);
        check("AW outstanding ready after reset", awready);
        check("AR outstanding ready after reset", arready);
        check("W waits for native AW descriptor", !wready);

        // Queue writes while BREADY is low; AWLOCK must remain in the first
        // descriptor even after a following unlocked request is accepted.
        send_aw(3'h1, 8'h40, 8'd3, 2'b01, 1'b1);
        send_aw(3'h6, 8'h80, 8'd0, 2'b01, 1'b0);
        check("two write descriptors outstanding", dut.w_count == 2);
        check("AWLOCK retained in descriptor", dut.w_lock[0] == 1'b1);
        send_w(32'h1111_0000, 4'hf, 1'b0);
        send_w(32'h2222_0001, 4'hf, 1'b0);
        send_w(32'h3333_0002, 4'hf, 1'b0);
        send_w(32'h4444_0003, 4'hf, 1'b1);
        send_w(32'haaaa_bbbb, 4'hf, 1'b1);
        check("two B responses pending", bvalid && (dut.b_count == 2));
        expect_b(3'h1, 2'b00);
        expect_b(3'h6, 2'b00);

        // AR requests are accepted before any R handshakes.  The first is a
        // locked INCR burst, proving both outstanding queueing and RLAST.
        send_ar(3'h1, 8'h40, 8'd3, 2'b01, 1'b1);
        send_ar(3'h6, 8'h80, 8'd0, 2'b01, 1'b0);
        send_ar(3'h2, 8'h4c, 8'd0, 2'b00, 1'b0);
        check("three read descriptors outstanding", dut.r_count == 3);
        check("ARLOCK retained in descriptor", dut.r_lock[0] == 1'b1);
        expect_r(3'h1, 32'h1111_0000, 1'b0);
        expect_r(3'h1, 32'h2222_0001, 1'b0);
        expect_r(3'h1, 32'h3333_0002, 1'b0);
        expect_r(3'h1, 32'h4444_0003, 1'b1);
        expect_r(3'h6, 32'haaaa_bbbb, 1'b1);
        expect_r(3'h2, 32'h4444_0003, 1'b1);

        // A two-beat WRAP burst returns 0xac then wraps to 0xa8.  The second
        // beat uses byte strobes, so only the low half-word changes.
        send_aw(3'h3, 8'hac, 8'd1, 2'b10, 1'b0);
        send_w(32'hdead_beef, 4'hf, 1'b0);
        send_w(32'h1122_3344, 4'h3, 1'b1);
        expect_b(3'h3, 2'b00);
        send_ar(3'h3, 8'hac, 8'd1, 2'b10, 1'b0);
        expect_r(3'h3, 32'hdead_beef, 1'b0);
        expect_r(3'h3, 32'h0000_3344, 1'b1);

        // WLAST mismatch is reported as SLVERR instead of silently becoming
        // an AXI-Lite-style single beat write response.
        send_aw(3'h4, 8'hc0, 8'd0, 2'b01, 1'b1);
        send_w(32'hface_cafe, 4'hf, 1'b0);
        expect_b(3'h4, 2'b10);

        $display("COV_CASE_PASS module=pdram_axi pass=%0d fail=%0d", checks, fails);
        $finish;
    end

    initial begin
        #100us;
        $fatal(1, "COV_CASE_TIMEOUT module=pdram_axi");
    end
endmodule
