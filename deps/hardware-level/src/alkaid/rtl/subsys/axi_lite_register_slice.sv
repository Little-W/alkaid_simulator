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

module axi_reg_slice_chan #(
    parameter int unsigned DATA_WIDTH = 32,
    parameter bit          FALL_THROUGH = 1'b0
) (
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  in_valid,
    output wire                  in_ready,
    input  wire [DATA_WIDTH-1:0] in_data,
    output wire                  out_valid,
    input  wire                  out_ready,
    output wire [DATA_WIDTH-1:0] out_data
);

    reg                  valid_q;
    reg [DATA_WIDTH-1:0] data_q;

    assign in_ready  = !valid_q || out_ready;
    assign out_valid = FALL_THROUGH ? (valid_q || in_valid) : valid_q;
    assign out_data  = FALL_THROUGH ? (valid_q ? data_q : in_data) : (valid_q ? data_q : '0);

    wire in_fire = in_valid && in_ready;
    wire out_fire = out_valid && out_ready;

    always @(posedge clk) begin
        if (!rst_n) begin
            valid_q <= 1'b0;
            data_q  <= '0;
        end else begin
            if (FALL_THROUGH) begin
                if (valid_q) begin
                    if (out_ready) begin
                        valid_q <= in_valid;
                        data_q  <= in_valid ? in_data : '0;
                    end
                end else begin
                    valid_q <= in_valid && !out_ready;
                    data_q  <= (in_valid && !out_ready) ? in_data : '0;
                end
            end else begin
                case ({in_fire, out_fire})
                    2'b10: begin
                        valid_q <= 1'b1;
                        data_q  <= in_data;
                    end
                    2'b01: begin
                        valid_q <= 1'b0;
                    end
                    2'b11: begin
                        valid_q <= 1'b1;
                        data_q  <= in_data;
                    end
                    default: begin
                    end
                endcase
                if (!valid_q && !in_fire) begin
                    data_q <= '0;
                end
            end
        end
    end

endmodule

module axi_lite_register_slice #(
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    parameter int C_AXI_ID_WIDTH   = 3
) (
    input wire clk,
    input wire rst_n,

    input  wire [C_AXI_ID_WIDTH-1:0]        S_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]      S_AXI_AWADDR,
    input  wire [2:0]                       S_AXI_AWPROT,
    input  wire                             S_AXI_AWVALID,
    output wire                             S_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]      S_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0]  S_AXI_WSTRB,
    input  wire                             S_AXI_WVALID,
    output wire                             S_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0]        S_AXI_BID,
    output wire [1:0]                       S_AXI_BRESP,
    output wire                             S_AXI_BVALID,
    input  wire                             S_AXI_BREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]        S_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]      S_AXI_ARADDR,
    input  wire [2:0]                       S_AXI_ARPROT,
    input  wire                             S_AXI_ARVALID,
    output wire                             S_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]        S_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0]      S_AXI_RDATA,
    output wire [1:0]                       S_AXI_RRESP,
    output wire                             S_AXI_RVALID,
    input  wire                             S_AXI_RREADY,

    output wire [C_AXI_ID_WIDTH-1:0]        M_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]      M_AXI_AWADDR,
    output wire [2:0]                       M_AXI_AWPROT,
    output wire                             M_AXI_AWVALID,
    input  wire                             M_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]      M_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0]  M_AXI_WSTRB,
    output wire                             M_AXI_WVALID,
    input  wire                             M_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]        M_AXI_BID,
    input  wire [1:0]                       M_AXI_BRESP,
    input  wire                             M_AXI_BVALID,
    output wire                             M_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]        M_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]      M_AXI_ARADDR,
    output wire [2:0]                       M_AXI_ARPROT,
    output wire                             M_AXI_ARVALID,
    input  wire                             M_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]        M_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]      M_AXI_RDATA,
    input  wire [1:0]                       M_AXI_RRESP,
    input  wire                             M_AXI_RVALID,
    output wire                             M_AXI_RREADY
);

    localparam int unsigned AwChanWidth = C_AXI_ID_WIDTH + C_AXI_ADDR_WIDTH + 3;
    localparam int unsigned WChanWidth  = C_AXI_DATA_WIDTH + (C_AXI_DATA_WIDTH / 8);
    localparam int unsigned BChanWidth  = C_AXI_ID_WIDTH + 2;
    localparam int unsigned ArChanWidth = C_AXI_ID_WIDTH + C_AXI_ADDR_WIDTH + 3;
    localparam int unsigned RChanWidth  = C_AXI_ID_WIDTH + C_AXI_DATA_WIDTH + 2;

    wire [AwChanWidth-1:0] s_aw_data;
    wire [AwChanWidth-1:0] m_aw_data;
    wire [WChanWidth-1:0]  s_w_data;
    wire [WChanWidth-1:0]  m_w_data;
    wire [BChanWidth-1:0]  s_b_data;
    wire [BChanWidth-1:0]  m_b_data;
    wire [ArChanWidth-1:0] s_ar_data;
    wire [ArChanWidth-1:0] m_ar_data;
    wire [RChanWidth-1:0]  s_r_data;
    wire [RChanWidth-1:0]  m_r_data;

    assign s_aw_data = {S_AXI_AWID, S_AXI_AWADDR, S_AXI_AWPROT};
    assign s_w_data  = {S_AXI_WDATA, S_AXI_WSTRB};
    assign s_ar_data = {S_AXI_ARID, S_AXI_ARADDR, S_AXI_ARPROT};
    assign m_b_data  = {M_AXI_BID, M_AXI_BRESP};
    assign m_r_data  = {M_AXI_RID, M_AXI_RDATA, M_AXI_RRESP};

    axi_reg_slice_chan #(
        .DATA_WIDTH(AwChanWidth)
    ) i_aw_chan (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (S_AXI_AWVALID),
        .in_ready (S_AXI_AWREADY),
        .in_data  (s_aw_data),
        .out_valid(M_AXI_AWVALID),
        .out_ready(M_AXI_AWREADY),
        .out_data (m_aw_data)
    );

    axi_reg_slice_chan #(
        .DATA_WIDTH(WChanWidth)
    ) i_w_chan (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (S_AXI_WVALID),
        .in_ready (S_AXI_WREADY),
        .in_data  (s_w_data),
        .out_valid(M_AXI_WVALID),
        .out_ready(M_AXI_WREADY),
        .out_data (m_w_data)
    );

    axi_reg_slice_chan #(
        .DATA_WIDTH(BChanWidth),
        .FALL_THROUGH(1'b1)
    ) i_b_chan (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (M_AXI_BVALID),
        .in_ready (M_AXI_BREADY),
        .in_data  (m_b_data),
        .out_valid(S_AXI_BVALID),
        .out_ready(S_AXI_BREADY),
        .out_data (s_b_data)
    );

    axi_reg_slice_chan #(
        .DATA_WIDTH(ArChanWidth),
        .FALL_THROUGH(1'b1)
    ) i_ar_chan (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (S_AXI_ARVALID),
        .in_ready (S_AXI_ARREADY),
        .in_data  (s_ar_data),
        .out_valid(M_AXI_ARVALID),
        .out_ready(M_AXI_ARREADY),
        .out_data (m_ar_data)
    );

    axi_reg_slice_chan #(
        .DATA_WIDTH(RChanWidth),
        .FALL_THROUGH(1'b1)
    ) i_r_chan (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (M_AXI_RVALID),
        .in_ready (M_AXI_RREADY),
        .in_data  (m_r_data),
        .out_valid(S_AXI_RVALID),
        .out_ready(S_AXI_RREADY),
        .out_data (s_r_data)
    );

    assign {M_AXI_AWID, M_AXI_AWADDR, M_AXI_AWPROT} = m_aw_data;
    assign {M_AXI_WDATA, M_AXI_WSTRB}   = m_w_data;
    assign {S_AXI_BID, S_AXI_BRESP}     = s_b_data;
    assign {M_AXI_ARID, M_AXI_ARADDR, M_AXI_ARPROT} = m_ar_data;
    assign {S_AXI_RID, S_AXI_RDATA, S_AXI_RRESP}    = s_r_data;

endmodule
