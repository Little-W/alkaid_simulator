`timescale 1ns/1ps

interface axi_lite_if #(
    parameter int ADDR_W = 32,
    parameter int DATA_W = 32
) (
    input logic clk
);
    localparam int STRBW = DATA_W / 8;

    logic [ADDR_W-1:0] AWADDR;
    logic [2:0] AWPROT;
    logic AWVALID;
    logic AWREADY;

    logic [DATA_W-1:0] WDATA;
    logic [STRBW-1:0] WSTRB;
    logic WVALID;
    logic WREADY;

    logic [1:0] BRESP;
    logic BVALID;
    logic BREADY;

    logic [ADDR_W-1:0] ARADDR;
    logic [2:0] ARPROT;
    logic ARVALID;
    logic ARREADY;

    logic [DATA_W-1:0] RDATA;
    logic [1:0] RRESP;
    logic RVALID;
    logic RREADY;

    modport master (
        input clk,
        output AWADDR, AWPROT, AWVALID, WDATA, WSTRB, WVALID, BREADY,
        output ARADDR, ARPROT, ARVALID, RREADY,
        input AWREADY, WREADY, BRESP, BVALID, ARREADY, RDATA, RRESP, RVALID
    );

    modport slave (
        input clk,
        input AWADDR, AWPROT, AWVALID, WDATA, WSTRB, WVALID, BREADY,
        input ARADDR, ARPROT, ARVALID, RREADY,
        output AWREADY, WREADY, BRESP, BVALID, ARREADY, RDATA, RRESP, RVALID
    );
endinterface
