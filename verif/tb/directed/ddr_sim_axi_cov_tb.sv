`timescale 1ns/1ps

module ddr_sim_axi_cov_tb #(
    parameter bit TEST_DDR_TIMING = 1'b1
);
    localparam logic [63:0] BASE_ADDR = 64'h0000_0010_0000_0000;
    localparam logic [63:0] LAST_WORD_ADDR = BASE_ADDR +
                                              (64'd16 * 1024 * 1024 * 1024) - 64'd8;
    localparam int ROW_BYTES = 4096;
    localparam int BANK_COUNT = 4;

    reg S_AXI_ACLK = 1'b0;
    reg S_AXI_ARESETN = 1'b0;
    always #5 S_AXI_ACLK = ~S_AXI_ACLK;

    reg [3:0] S_AXI_AWID;
    reg [63:0] S_AXI_AWADDR;
    reg [7:0] S_AXI_AWLEN;
    reg [2:0] S_AXI_AWSIZE;
    reg [1:0] S_AXI_AWBURST;
    reg S_AXI_AWLOCK;
    reg [3:0] S_AXI_AWCACHE;
    reg [2:0] S_AXI_AWPROT;
    reg [3:0] S_AXI_AWQOS;
    reg S_AXI_AWVALID;
    wire S_AXI_AWREADY;
    reg [63:0] S_AXI_WDATA;
    reg [7:0] S_AXI_WSTRB;
    reg S_AXI_WLAST;
    reg S_AXI_WVALID;
    wire S_AXI_WREADY;
    wire [3:0] S_AXI_BID;
    wire [1:0] S_AXI_BRESP;
    wire S_AXI_BVALID;
    reg S_AXI_BREADY;

    reg [3:0] S_AXI_ARID;
    reg [63:0] S_AXI_ARADDR;
    reg [7:0] S_AXI_ARLEN;
    reg [2:0] S_AXI_ARSIZE;
    reg [1:0] S_AXI_ARBURST;
    reg S_AXI_ARLOCK;
    reg [3:0] S_AXI_ARCACHE;
    reg [2:0] S_AXI_ARPROT;
    reg [3:0] S_AXI_ARQOS;
    reg S_AXI_ARVALID;
    wire S_AXI_ARREADY;
    wire [3:0] S_AXI_RID;
    wire [63:0] S_AXI_RDATA;
    wire [1:0] S_AXI_RRESP;
    wire S_AXI_RLAST;
    wire S_AXI_RVALID;
    reg S_AXI_RREADY;

    ddr_sim_axi_controller #(
        .C_S_AXI_ID_WIDTH(4), .C_S_AXI_DATA_WIDTH(64), .C_S_AXI_ADDR_WIDTH(64),
        .BASE_ADDR(BASE_ADDR), .MEMORY_BYTES(64'd16 * 1024 * 1024 * 1024),
        .ENABLE_DDR_TIMING(TEST_DDR_TIMING), .BANK_COUNT(BANK_COUNT),
        .ROW_BYTES(ROW_BYTES), .DDR_T_RCD(3), .DDR_T_CL(2),
        .DDR_T_RP(4), .DDR_T_CCD(2)
    ) dut (.*);

    task automatic fail(input string reason);
        begin
            $display("FAIL: %s", reason);
            $fatal(1);
        end
    endtask

    task automatic axi_write(input logic [63:0] addr, input logic [63:0] data);
        begin
            S_AXI_AWID = 4'ha;
            S_AXI_AWADDR = addr;
            S_AXI_AWLEN = 0;
            S_AXI_AWSIZE = 3'd3;
            S_AXI_AWBURST = 2'b01;
            S_AXI_AWVALID = 1'b1;
            while (!S_AXI_AWREADY) @(posedge S_AXI_ACLK);
            @(posedge S_AXI_ACLK);
            S_AXI_AWVALID = 1'b0;

            S_AXI_WDATA = data;
            S_AXI_WSTRB = 8'hff;
            S_AXI_WLAST = 1'b1;
            S_AXI_WVALID = 1'b1;
            while (!S_AXI_WREADY) @(posedge S_AXI_ACLK);
            @(posedge S_AXI_ACLK);
            S_AXI_WVALID = 1'b0;

            while (!S_AXI_BVALID) @(posedge S_AXI_ACLK);
            if (S_AXI_BID != 4'ha || S_AXI_BRESP != 2'b00) fail("write response");
            S_AXI_BREADY = 1'b1;
            @(posedge S_AXI_ACLK);
            S_AXI_BREADY = 1'b0;
        end
    endtask

    task automatic axi_read(
        input logic [63:0] addr,
        output logic [63:0] data,
        output integer latency
    );
        begin
            S_AXI_ARID = 4'h5;
            S_AXI_ARADDR = addr;
            S_AXI_ARLEN = 0;
            S_AXI_ARSIZE = 3'd3;
            S_AXI_ARBURST = 2'b01;
            S_AXI_ARVALID = 1'b1;
            while (!S_AXI_ARREADY) @(posedge S_AXI_ACLK);
            @(posedge S_AXI_ACLK);
            S_AXI_ARVALID = 1'b0;
            latency = 0;
            while (!S_AXI_RVALID) begin
                @(posedge S_AXI_ACLK);
                latency = latency + 1;
            end
            if (S_AXI_RID != 4'h5 || S_AXI_RRESP != 2'b00 || !S_AXI_RLAST)
                fail("read response metadata");
            data = S_AXI_RDATA;
            S_AXI_RREADY = 1'b1;
            @(posedge S_AXI_ACLK);
            S_AXI_RREADY = 1'b0;
        end
    endtask

    logic [63:0] read_data;
    integer latency;
    initial begin
        S_AXI_AWID = '0;
        S_AXI_AWADDR = '0;
        S_AXI_AWLEN = '0;
        S_AXI_AWSIZE = '0;
        S_AXI_AWBURST = '0;
        S_AXI_AWLOCK = '0;
        S_AXI_AWCACHE = '0;
        S_AXI_AWPROT = '0;
        S_AXI_AWQOS = '0;
        S_AXI_AWVALID = 1'b0;
        S_AXI_WDATA = '0;
        S_AXI_WSTRB = '0;
        S_AXI_WLAST = 1'b0;
        S_AXI_WVALID = 1'b0;
        S_AXI_BREADY = 1'b0;
        S_AXI_ARID = '0;
        S_AXI_ARADDR = '0;
        S_AXI_ARLEN = '0;
        S_AXI_ARSIZE = '0;
        S_AXI_ARBURST = '0;
        S_AXI_ARLOCK = '0;
        S_AXI_ARCACHE = '0;
        S_AXI_ARPROT = '0;
        S_AXI_ARQOS = '0;
        S_AXI_ARVALID = 1'b0;
        S_AXI_RREADY = 1'b0;

        repeat (3) @(posedge S_AXI_ACLK);
        S_AXI_ARESETN = 1'b1;
        @(posedge S_AXI_ACLK);

        axi_read(BASE_ADDR, read_data, latency);
        if (read_data != 0) fail("unwritten sparse word must read zero");
        if (latency != (TEST_DDR_TIMING ? 5 : 1)) fail("closed-bank/read-RAM latency");

        axi_read(BASE_ADDR + 64'd8, read_data, latency);
        if (latency != (TEST_DDR_TIMING ? 2 : 1)) fail("row-hit/read-RAM latency");

        if (TEST_DDR_TIMING) begin
            // Same bank, next row: ROW_BYTES*BANK_COUNT advances the row field.
            axi_read(BASE_ADDR + ROW_BYTES*BANK_COUNT, read_data, latency);
            if (latency != 9) fail("row-conflict latency");
            // One ROW_BYTES step selects the adjacent bank with a closed row;
            // it must not inherit the preceding bank's open-page hit.
            axi_read(BASE_ADDR + ROW_BYTES, read_data, latency);
            if (latency != 5) fail("cross-bank closed-row latency");
        end

        axi_write(BASE_ADDR + 64'h80, 64'h0123_4567_89ab_cdef);
        axi_read(BASE_ADDR + 64'h80, read_data, latency);
        if (read_data != 64'h0123_4567_89ab_cdef) fail("sparse write/read data");

        // Exercise the last aligned word in the 16 GiB aperture.  This checks
        // that a large configured window is both decoded and stored sparsely,
        // rather than merely accepting the size parameter at elaboration.
        axi_write(LAST_WORD_ADDR, 64'hfedc_ba98_7654_3210);
        axi_read(LAST_WORD_ADDR, read_data, latency);
        if (read_data != 64'hfedc_ba98_7654_3210) fail("16GiB upper-bound data");

        $display("PASS: ddr_sim_axi_cov_tb timing=%0d", TEST_DDR_TIMING);
        $finish;
    end

    initial begin
        #5000;
        fail("timeout");
    end
endmodule
