`timescale 1ns/1ps

module clint_multihart_cov_tb;
    localparam int ID_WIDTH = 2;
    localparam int DATA_WIDTH = 32;
    localparam int ADDR_WIDTH = 16;

    logic clk;
    logic rst_n;
    logic [ID_WIDTH-1:0] awid;
    logic [ADDR_WIDTH-1:0] awaddr;
    logic [7:0] awlen;
    logic [2:0] awsize;
    logic [1:0] awburst;
    logic awlock;
    logic [3:0] awcache;
    logic [2:0] awprot;
    logic [3:0] awqos;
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
    logic arlock;
    logic [3:0] arcache;
    logic [2:0] arprot;
    logic [3:0] arqos;
    logic arvalid;
    wire arready;
    wire [ID_WIDTH-1:0] rid;
    wire [DATA_WIDTH-1:0] rdata;
    wire [1:0] rresp;
    wire rlast;
    wire rvalid;
    logic rready;
    wire [1:0] timer_irq;
    wire [1:0] soft_irq;
    int pass_count;
    int fail_count;

    clint_swi #(
        .C_S_AXI_ID_WIDTH(ID_WIDTH),
        .C_S_AXI_DATA_WIDTH(DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(ADDR_WIDTH),
        .HART_COUNT(2)
    ) dut (
        .S_AXI_ACLK(clk), .S_AXI_ARESETN(rst_n),
        .S_AXI_AWID(awid), .S_AXI_AWADDR(awaddr),
        .S_AXI_AWLEN(awlen), .S_AXI_AWSIZE(awsize),
        .S_AXI_AWBURST(awburst), .S_AXI_AWLOCK(awlock),
        .S_AXI_AWCACHE(awcache), .S_AXI_AWPROT(awprot),
        .S_AXI_AWQOS(awqos), .S_AXI_AWVALID(awvalid),
        .S_AXI_AWREADY(awready), .S_AXI_WDATA(wdata),
        .S_AXI_WSTRB(wstrb), .S_AXI_WLAST(wlast),
        .S_AXI_WVALID(wvalid), .S_AXI_WREADY(wready),
        .S_AXI_BID(bid), .S_AXI_BRESP(bresp),
        .S_AXI_BVALID(bvalid), .S_AXI_BREADY(bready),
        .S_AXI_ARID(arid), .S_AXI_ARADDR(araddr),
        .S_AXI_ARLEN(arlen), .S_AXI_ARSIZE(arsize),
        .S_AXI_ARBURST(arburst), .S_AXI_ARLOCK(arlock),
        .S_AXI_ARCACHE(arcache), .S_AXI_ARPROT(arprot),
        .S_AXI_ARQOS(arqos), .S_AXI_ARVALID(arvalid),
        .S_AXI_ARREADY(arready), .S_AXI_RID(rid),
        .S_AXI_RDATA(rdata), .S_AXI_RRESP(rresp),
        .S_AXI_RLAST(rlast), .S_AXI_RVALID(rvalid),
        .S_AXI_RREADY(rready), .timer_irq(timer_irq),
        .soft_irq(soft_irq)
    );

    always #5 clk = ~clk;

    task automatic check_bit(input string label, input logic expected,
                             input logic actual);
        if (actual === expected) pass_count++;
        else begin
            fail_count++;
            $error("%s expected=%0b actual=%0b", label, expected, actual);
        end
    endtask

    task automatic check_word(input string label,
                              input logic [31:0] expected,
                              input logic [31:0] actual);
        if (actual === expected) pass_count++;
        else begin
            fail_count++;
            $error("%s expected=%08x actual=%08x", label, expected, actual);
        end
    endtask

    task automatic axi_write(input logic [15:0] addr,
                             input logic [31:0] data,
                             input logic [3:0] strb);
        int cycles;
        begin
            @(negedge clk);
            awid = addr[3:2];
            awaddr = addr;
            awvalid = 1'b1;
            cycles = 0;
            while (awready !== 1'b1) begin
                @(posedge clk);
                if (++cycles > 20) $fatal(1, "CLINT AW timeout");
            end
            @(posedge clk);
            @(negedge clk);
            awvalid = 1'b0;
            wdata = data;
            wstrb = strb;
            wvalid = 1'b1;
            cycles = 0;
            while (wready !== 1'b1) begin
                @(posedge clk);
                if (++cycles > 20) $fatal(1, "CLINT W timeout");
            end
            @(posedge clk);
            @(negedge clk);
            wvalid = 1'b0;
            cycles = 0;
            while (bvalid !== 1'b1) begin
                @(posedge clk);
                if (++cycles > 20) $fatal(1, "CLINT B timeout");
            end
            #1;
            check_word("CLINT write response", 32'd0, {30'd0, bresp});
            check_bit("CLINT write ID", 1'b1, bid == awid);
            @(negedge clk);
            bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            bready = 1'b0;
        end
    endtask

    task automatic axi_read(input logic [15:0] addr,
                            output logic [31:0] data);
        int cycles;
        begin
            @(negedge clk);
            arid = addr[3:2];
            araddr = addr;
            arvalid = 1'b1;
            cycles = 0;
            while (arready !== 1'b1) begin
                @(posedge clk);
                if (++cycles > 20) $fatal(1, "CLINT AR timeout");
            end
            @(posedge clk);
            @(negedge clk);
            arvalid = 1'b0;
            cycles = 0;
            while (rvalid !== 1'b1) begin
                @(posedge clk);
                if (++cycles > 20) $fatal(1, "CLINT R timeout");
            end
            #1;
            data = rdata;
            check_word("CLINT read response", 32'd0, {30'd0, rresp});
            check_bit("CLINT read ID", 1'b1, rid == arid);
            check_bit("CLINT read RLAST", 1'b1, rlast);
            @(negedge clk);
            rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            rready = 1'b0;
        end
    endtask

    logic [31:0] observed;
    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        pass_count = 0;
        fail_count = 0;
        awid = '0;
        awaddr = '0;
        awlen = '0;
        awsize = 3'd2;
        awburst = 2'b01;
        awlock = 1'b0;
        awcache = '0;
        awprot = '0;
        awqos = '0;
        awvalid = 1'b0;
        wdata = '0;
        wstrb = '0;
        wlast = 1'b1;
        wvalid = 1'b0;
        bready = 1'b0;
        arid = '0;
        araddr = '0;
        arlen = '0;
        arsize = 3'd2;
        arburst = 2'b01;
        arlock = 1'b0;
        arcache = '0;
        arprot = '0;
        arqos = '0;
        arvalid = 1'b0;
        rready = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        check_word("reset software interrupts", 32'b0,
                   {30'b0, soft_irq});
        check_word("reset timer interrupts", 32'b0,
                   {30'b0, timer_irq});

        axi_write(16'h0004, 32'h1, 4'hf);
        check_word("hart1 MSIP independent", 32'b10,
                   {30'b0, soft_irq});
        axi_read(16'h0004, observed);
        check_word("hart1 MSIP readback", 32'h1, observed);
        axi_write(16'h0000, 32'h1, 4'hf);
        check_word("both MSIP asserted", 32'b11, {30'b0, soft_irq});
        axi_write(16'h0004, 32'h0, 4'hf);
        check_word("hart1 MSIP clears independently", 32'b01,
                   {30'b0, soft_irq});
        axi_write(16'h0000, 32'h0, 4'hf);
        check_word("both MSIP cleared", 32'b0, {30'b0, soft_irq});

        axi_write(16'h4008, 32'h0, 4'hf);
        axi_write(16'h400c, 32'h0, 4'hf);
        repeat (2) @(posedge clk);
        check_word("hart1 timer independent", 32'b10,
                   {30'b0, timer_irq});
        axi_read(16'h4008, observed);
        check_word("hart1 MTIMECMP low readback", 32'h0, observed);
        axi_write(16'h400c, 32'hffff_ffff, 4'hf);
        axi_write(16'h4008, 32'hffff_ffff, 4'hf);
        repeat (2) @(posedge clk);
        check_word("hart1 timer clears independently", 32'b0,
                   {30'b0, timer_irq});

        if (fail_count == 0) begin
            $display("COV_CASE_PASS module=clint_multihart pass=%0d fail=0",
                     pass_count);
            $finish;
        end else begin
            $fatal(1,
                   "COV_CASE_FAIL module=clint_multihart pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
    end

    initial begin
        #100us;
        $fatal(1, "COV_CASE_TIMEOUT module=clint_multihart");
    end
endmodule
