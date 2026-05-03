/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

module sim_mmio_axi #(
    parameter integer C_S_AXI_DATA_WIDTH = `BUS_DATA_WIDTH,
    parameter integer C_S_AXI_ADDR_WIDTH = `SIM_MMIO_ADDR_WIDTH
) (
    input  wire                                 S_AXI_ACLK,
    input  wire                                 S_AXI_ARESETN,
    input  wire [    C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_AWADDR,
    input  wire [                       2 : 0] S_AXI_AWPROT,
    input  wire                                 S_AXI_AWVALID,
    output wire                                 S_AXI_AWREADY,
    input  wire [    C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] S_AXI_WSTRB,
    input  wire                                 S_AXI_WVALID,
    output wire                                 S_AXI_WREADY,
    output wire [                       1 : 0] S_AXI_BRESP,
    output wire                                 S_AXI_BVALID,
    input  wire                                 S_AXI_BREADY,
    input  wire [    C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_ARADDR,
    input  wire [                       2 : 0] S_AXI_ARPROT,
    input  wire                                 S_AXI_ARVALID,
    output wire                                 S_AXI_ARREADY,
    output wire [    C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_RDATA,
    output wire [                       1 : 0] S_AXI_RRESP,
    output wire                                 S_AXI_RVALID,
    input  wire                                 S_AXI_RREADY,

    output reg                                  sim_end_req_o,
    output reg                                  sim_stdout_valid_o,
    output reg [                       7 : 0]   sim_stdout_data_o,
    output reg                                  sim_dump_en_o
);

    localparam [C_S_AXI_ADDR_WIDTH-1:0] SIM_END_OFFSET    = C_S_AXI_ADDR_WIDTH'('h000);
    localparam [C_S_AXI_ADDR_WIDTH-1:0] SIM_STDOUT_OFFSET = C_S_AXI_ADDR_WIDTH'('h004);
    localparam [C_S_AXI_ADDR_WIDTH-1:0] SIM_DUMP_OFFSET   = C_S_AXI_ADDR_WIDTH'('h008);

    reg [C_S_AXI_ADDR_WIDTH-1:0] awaddr_reg;
    reg                          aw_pending;
    reg [C_S_AXI_DATA_WIDTH-1:0] wdata_reg;
    reg [(C_S_AXI_DATA_WIDTH/8)-1:0] wstrb_reg;
    reg                              w_pending;
    reg                              axi_bvalid;
    reg                              axi_rvalid;
    reg [C_S_AXI_DATA_WIDTH-1:0]     axi_rdata;
    reg [7:0]                        sim_stdout_last;

    wire aw_handshake = S_AXI_AWVALID && S_AXI_AWREADY;
    wire w_handshake  = S_AXI_WVALID && S_AXI_WREADY;
    wire ar_handshake = S_AXI_ARVALID && S_AXI_ARREADY;

    wire have_aw = aw_pending || aw_handshake;
    wire have_w  = w_pending || w_handshake;
    wire write_commit = have_aw && have_w && !axi_bvalid;

    wire [C_S_AXI_ADDR_WIDTH-1:0] awaddr_curr = aw_handshake ? S_AXI_AWADDR : awaddr_reg;
    wire [C_S_AXI_DATA_WIDTH-1:0] wdata_curr = w_handshake ? S_AXI_WDATA : wdata_reg;
    wire [(C_S_AXI_DATA_WIDTH/8)-1:0] wstrb_curr = w_handshake ? S_AXI_WSTRB : wstrb_reg;
    wire [C_S_AXI_ADDR_WIDTH-1:0] mmio_waddr = axi_to_mmio_addr(awaddr_curr, wstrb_curr);
    wire [31:0] mmio_wdata = axi_to_mmio_wdata(wdata_curr, wstrb_curr);

    assign S_AXI_AWREADY = !aw_pending && !axi_bvalid;
    assign S_AXI_WREADY  = !w_pending && !axi_bvalid;
    assign S_AXI_BRESP   = 2'b00;
    assign S_AXI_BVALID  = axi_bvalid;
    assign S_AXI_ARREADY = !axi_rvalid;
    assign S_AXI_RRESP   = 2'b00;
    assign S_AXI_RVALID  = axi_rvalid;
    assign S_AXI_RDATA   = axi_rdata;

    function [31:0] axi_to_mmio_wdata;
        input [C_S_AXI_DATA_WIDTH-1:0] axi_wdata;
        input [(C_S_AXI_DATA_WIDTH/8)-1:0] axi_wstrb;
        begin
            if (C_S_AXI_DATA_WIDTH == 64) begin
                axi_to_mmio_wdata = (|axi_wstrb[7:4] && !(|axi_wstrb[3:0])) ?
                    axi_wdata[63:32] : axi_wdata[31:0];
            end else begin
                axi_to_mmio_wdata = axi_wdata[31:0];
            end
        end
    endfunction

    function [C_S_AXI_ADDR_WIDTH-1:0] axi_to_mmio_addr;
        input [C_S_AXI_ADDR_WIDTH-1:0] axi_addr;
        input [(C_S_AXI_DATA_WIDTH/8)-1:0] axi_wstrb;
        begin
            axi_to_mmio_addr = axi_addr;
            if (C_S_AXI_DATA_WIDTH == 64) begin
                if (|axi_wstrb[7:4] && !(|axi_wstrb[3:0])) begin
                    axi_to_mmio_addr = axi_addr + C_S_AXI_ADDR_WIDTH'(4);
                end
            end
        end
    endfunction

    function [31:0] mmio_read_data;
        input [C_S_AXI_ADDR_WIDTH-1:0] mmio_addr;
        begin
            mmio_read_data = 32'b0;
            case (mmio_addr)
                SIM_STDOUT_OFFSET: mmio_read_data = {24'b0, sim_stdout_last};
                SIM_DUMP_OFFSET: mmio_read_data = {31'b0, sim_dump_en_o};
                default: mmio_read_data = 32'b0;
            endcase
        end
    endfunction

    function [C_S_AXI_DATA_WIDTH-1:0] mmio_to_axi_rdata;
        input [31:0] mmio_rdata;
        input [C_S_AXI_ADDR_WIDTH-1:0] axi_addr;
        begin
            if (C_S_AXI_DATA_WIDTH == 64) begin
                mmio_to_axi_rdata = axi_addr[2] ? {mmio_rdata, 32'b0} : {32'b0, mmio_rdata};
            end else begin
                mmio_to_axi_rdata = mmio_rdata;
            end
        end
    endfunction

    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            awaddr_reg         <= {C_S_AXI_ADDR_WIDTH{1'b0}};
            aw_pending         <= 1'b0;
            wdata_reg          <= {C_S_AXI_DATA_WIDTH{1'b0}};
            wstrb_reg          <= {(C_S_AXI_DATA_WIDTH/8){1'b0}};
            w_pending          <= 1'b0;
            axi_bvalid         <= 1'b0;
            axi_rvalid         <= 1'b0;
            axi_rdata          <= {C_S_AXI_DATA_WIDTH{1'b0}};
            sim_end_req_o      <= 1'b0;
            sim_stdout_valid_o <= 1'b0;
            sim_stdout_data_o  <= 8'b0;
            sim_stdout_last    <= 8'b0;
            sim_dump_en_o      <= 1'b0;
        end else begin
            sim_end_req_o      <= 1'b0;
            sim_stdout_valid_o <= 1'b0;

            if (aw_handshake) begin
                awaddr_reg <= S_AXI_AWADDR;
                aw_pending <= 1'b1;
            end

            if (w_handshake) begin
                wdata_reg <= S_AXI_WDATA;
                wstrb_reg <= S_AXI_WSTRB;
                w_pending <= 1'b1;
            end

            if (write_commit) begin
                axi_bvalid <= 1'b1;
                aw_pending <= 1'b0;
                w_pending  <= 1'b0;
                if (|wstrb_curr) begin
                    case (mmio_waddr)
                        SIM_END_OFFSET: begin
                            sim_end_req_o <= 1'b1;
                        end
                        SIM_STDOUT_OFFSET: begin
                            sim_stdout_valid_o <= 1'b1;
                            sim_stdout_data_o  <= mmio_wdata[7:0];
                            sim_stdout_last    <= mmio_wdata[7:0];
                        end
                        SIM_DUMP_OFFSET: begin
                            sim_dump_en_o <= mmio_wdata[0];
                        end
                        default: begin
                        end
                    endcase
                end
            end else if (axi_bvalid && S_AXI_BREADY) begin
                axi_bvalid <= 1'b0;
            end

            if (ar_handshake) begin
                axi_rvalid <= 1'b1;
                axi_rdata  <= mmio_to_axi_rdata(mmio_read_data(S_AXI_ARADDR), S_AXI_ARADDR);
            end else if (axi_rvalid && S_AXI_RREADY) begin
                axi_rvalid <= 1'b0;
            end
        end
    end

endmodule
