`timescale 1ns/1ps
`include "defines.svh"

module tb_axi_interconnect_write_order;
    reg clk = 0;
    reg rst_n = 0;
    always #5 clk = ~clk;

    reg [31:0] M1_AXI_AWADDR = 0;
    reg [2:0] M1_AXI_AWPROT = 0;
    reg M1_AXI_AWVALID = 0;
    wire M1_AXI_AWREADY;
    reg [31:0] M1_AXI_WDATA = 0;
    reg [3:0] M1_AXI_WSTRB = 4'hf;
    reg M1_AXI_WVALID = 0;
    wire M1_AXI_WREADY;
    wire [1:0] M1_AXI_BRESP;
    wire M1_AXI_BVALID;
    reg M1_AXI_BREADY = 1;

    wire IMEM_AXI_AWVALID;
    wire IMEM_AXI_WVALID;
    reg IMEM_AXI_AWREADY = 1;
    reg IMEM_AXI_WREADY = 1;
    reg IMEM_AXI_BVALID = 0;
    wire IMEM_AXI_BREADY;
    wire DMEM_AXI_AWVALID;
    wire DMEM_AXI_WVALID;
    reg DMEM_AXI_AWREADY = 1;
    reg DMEM_AXI_WREADY = 1;
    reg DMEM_AXI_BVALID = 0;
    wire DMEM_AXI_BREADY;

    axi_interconnect dut (
        .clk(clk), .rst_n(rst_n),
        .M0_AXI_ARADDR(32'b0), .M0_AXI_ARPROT(3'b0),
        .M0_AXI_ARVALID(1'b0), .M0_AXI_RREADY(1'b0),
        .M1_AXI_AWADDR(M1_AXI_AWADDR), .M1_AXI_AWPROT(M1_AXI_AWPROT),
        .M1_AXI_AWVALID(M1_AXI_AWVALID), .M1_AXI_AWREADY(M1_AXI_AWREADY),
        .M1_AXI_WDATA(M1_AXI_WDATA), .M1_AXI_WSTRB(M1_AXI_WSTRB),
        .M1_AXI_WVALID(M1_AXI_WVALID), .M1_AXI_WREADY(M1_AXI_WREADY),
        .M1_AXI_BRESP(M1_AXI_BRESP), .M1_AXI_BVALID(M1_AXI_BVALID),
        .M1_AXI_BREADY(M1_AXI_BREADY),
        .M1_AXI_ARADDR(32'b0), .M1_AXI_ARPROT(3'b0),
        .M1_AXI_ARVALID(1'b0), .M1_AXI_RREADY(1'b0),
        .IMEM_AXI_AWVALID(IMEM_AXI_AWVALID), .IMEM_AXI_AWREADY(IMEM_AXI_AWREADY),
        .IMEM_AXI_WVALID(IMEM_AXI_WVALID), .IMEM_AXI_WREADY(IMEM_AXI_WREADY),
        .IMEM_AXI_BRESP(2'b0), .IMEM_AXI_BVALID(IMEM_AXI_BVALID),
        .IMEM_AXI_BREADY(IMEM_AXI_BREADY),
        .IMEM_AXI_ARREADY(1'b0), .IMEM_AXI_RDATA(32'b0),
        .IMEM_AXI_RRESP(2'b0), .IMEM_AXI_RVALID(1'b0),
        .DMEM_AXI_AWVALID(DMEM_AXI_AWVALID), .DMEM_AXI_AWREADY(DMEM_AXI_AWREADY),
        .DMEM_AXI_WVALID(DMEM_AXI_WVALID), .DMEM_AXI_WREADY(DMEM_AXI_WREADY),
        .DMEM_AXI_BRESP(2'b0), .DMEM_AXI_BVALID(DMEM_AXI_BVALID),
        .DMEM_AXI_BREADY(DMEM_AXI_BREADY),
        .DMEM_AXI_ARREADY(1'b0), .DMEM_AXI_RDATA(32'b0),
        .DMEM_AXI_RRESP(2'b0), .DMEM_AXI_RVALID(1'b0),
        .DM_AXI_AWREADY(1'b0), .DM_AXI_WREADY(1'b0),
        .DM_AXI_BRESP(2'b0), .DM_AXI_BVALID(1'b0),
        .DM_AXI_ARREADY(1'b0), .DM_AXI_RDATA(32'b0),
        .DM_AXI_RRESP(2'b0), .DM_AXI_RVALID(1'b0),
        .OM0_AXI_AWREADY(1'b0), .OM0_AXI_WREADY(1'b0),
        .OM0_AXI_BRESP(2'b0), .OM0_AXI_BVALID(1'b0),
        .OM0_AXI_ARREADY(1'b0), .OM0_AXI_RDATA(32'b0),
        .OM0_AXI_RRESP(2'b0), .OM0_AXI_RVALID(1'b0),
        .OM1_AXI_AWREADY(1'b0), .OM1_AXI_WREADY(1'b0),
        .OM1_AXI_BRESP(2'b0), .OM1_AXI_BVALID(1'b0),
        .OM1_AXI_ARREADY(1'b0), .OM1_AXI_RDATA(32'b0),
        .OM1_AXI_RRESP(2'b0), .OM1_AXI_RVALID(1'b0),
        .OM2_AXI_AWREADY(1'b0), .OM2_AXI_WREADY(1'b0),
        .OM2_AXI_BRESP(2'b0), .OM2_AXI_BVALID(1'b0),
        .OM2_AXI_ARREADY(1'b0), .OM2_AXI_RDATA(32'b0),
        .OM2_AXI_RRESP(2'b0), .OM2_AXI_RVALID(1'b0)
    );

    task tick;
        begin
            @(posedge clk);
            #2;
        end
    endtask

    task send_write;
        input [31:0] address;
        begin
            M1_AXI_AWADDR = address;
            M1_AXI_AWVALID = 1;
            M1_AXI_WVALID = 1;
            #1;
            if (!M1_AXI_AWREADY || !M1_AXI_WREADY)
                $fatal(1, "write request was not accepted");
            tick();
            M1_AXI_AWVALID = 0;
            M1_AXI_WVALID = 0;
        end
    endtask

    initial begin
        tick();
        rst_n = 1;
        tick();

        // An accepted AW must keep its delayed W beat routed to the original
        // target, even if the master presents a different address afterward.
        IMEM_AXI_WREADY = 0;
        M1_AXI_AWADDR = `ITCM_BASE_ADDR;
        M1_AXI_AWVALID = 1;
        M1_AXI_WVALID = 1;
        #1;
        if (!M1_AXI_AWREADY || M1_AXI_WREADY)
            $fatal(1, "independent AW/W backpressure setup failed");
        tick();
        M1_AXI_AWVALID = 0;
        M1_AXI_AWADDR = `DTCM_BASE_ADDR;
        #1;
        if (!IMEM_AXI_WVALID || DMEM_AXI_WVALID || M1_AXI_WREADY)
            $fatal(1, "delayed W beat lost its accepted-AW target");
        IMEM_AXI_WREADY = 1;
        tick();
        M1_AXI_WVALID = 0;
        IMEM_AXI_BVALID = 1;
        tick();
        IMEM_AXI_BVALID = 0;
        if (dut.m1_imem_b_outstanding_cnt != 0)
            $fatal(1, "backpressured write response did not drain");

        send_write(`ITCM_BASE_ADDR);
        send_write(`ITCM_BASE_ADDR + 4);
        if (dut.m1_imem_b_outstanding_cnt != 2)
            $fatal(1, "same-target outstanding writes were not counted: %0d",
                   dut.m1_imem_b_outstanding_cnt);

        M1_AXI_AWADDR = `DTCM_BASE_ADDR;
        M1_AXI_AWVALID = 1;
        M1_AXI_WVALID = 1;
        #1;
        if (M1_AXI_AWREADY || M1_AXI_WREADY || DMEM_AXI_AWVALID ||
            DMEM_AXI_WVALID)
            $fatal(1, "cross-target write bypassed response lock");

        IMEM_AXI_BVALID = 1;
        tick();
        if (!IMEM_AXI_BREADY || dut.m1_imem_b_outstanding_cnt != 1)
            $fatal(1, "first IMEM response did not drain");
        tick();
        IMEM_AXI_BVALID = 0;
        #1;
        if (!M1_AXI_AWREADY || !M1_AXI_WREADY || !DMEM_AXI_AWVALID ||
            !DMEM_AXI_WVALID)
            $fatal(1, "DMEM write did not issue after lock drained");
        tick();
        M1_AXI_AWVALID = 0;
        M1_AXI_WVALID = 0;

        DMEM_AXI_BVALID = 1;
        tick();
        DMEM_AXI_BVALID = 0;
        if (dut.m1_dmem_b_outstanding_cnt != 0)
            $fatal(1, "DMEM response did not drain");

        $display("tb_axi_interconnect_write_order: PASS");
        $finish;
    end
endmodule
