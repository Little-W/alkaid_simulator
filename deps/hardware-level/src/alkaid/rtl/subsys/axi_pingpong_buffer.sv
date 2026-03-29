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

// 通用2-entry乒乓缓冲器
module axi_pingpong_chan #(
    parameter int unsigned DATA_WIDTH = 32,
    parameter int unsigned FIFO_DEPTH = 2,
    parameter int unsigned FIFO_PTR_WIDTH = $clog2(FIFO_DEPTH),
    parameter int unsigned FIFO_CNT_WIDTH = $clog2(FIFO_DEPTH + 1)
) (
    input  wire                 clk,
    input  wire                 rst_n,
    input  wire                 in_valid,
    output wire                 in_ready,
    input  wire [DATA_WIDTH-1:0] in_data,
    output wire                 out_valid,
    input  wire                 out_ready,
    output wire [DATA_WIDTH-1:0] out_data
);

    reg [DATA_WIDTH-1:0] fifo_data [FIFO_DEPTH];
    reg [FIFO_PTR_WIDTH-1:0] wr_ptr;
    reg [FIFO_PTR_WIDTH-1:0] rd_ptr;
    reg [FIFO_CNT_WIDTH-1:0] entry_count;
    integer i;

    wire push_fire = in_valid && in_ready;
    wire pop_fire = out_valid && out_ready;

    assign out_valid = (entry_count != '0);
    assign out_data = out_valid ? fifo_data[rd_ptr] : '0;
    assign in_ready = (entry_count < FIFO_DEPTH) || out_ready;

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            entry_count <= '0;
            for (i = 0; i < FIFO_DEPTH; i = i + 1) begin
                fifo_data[i] <= '0;
            end
        end else begin
            case ({push_fire, pop_fire})
                2'b10: begin
                    fifo_data[wr_ptr] <= in_data;
                    wr_ptr <= wr_ptr + 1'd1;
                    entry_count <= entry_count + 1'd1;
                end
                2'b01: begin
                    rd_ptr <= rd_ptr + 1'd1;
                    entry_count <= entry_count - 1'd1;
                end
                2'b11: begin
                    fifo_data[wr_ptr] <= in_data;
                    wr_ptr <= wr_ptr + 1'd1;
                    rd_ptr <= rd_ptr + 1'd1;
                end
                default: begin
                    // 保持当前状态
                end
            endcase
        end
    end

endmodule

//



// AXI全通道乒乓buffer
// 用于把AXI Master侧到Slave侧的组合路径切开
module axi_pingpong_buffer #(
    parameter int C_AXI_ID_WIDTH   = 2,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32
) (
    input wire clk,
    input wire rst_n,

    // Slave侧输入接口（上游Master）
    input  wire [  C_AXI_ID_WIDTH-1:0] S_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [                 7:0] S_AXI_AWLEN,
    input  wire [                 2:0] S_AXI_AWSIZE,
    input  wire [                 1:0] S_AXI_AWBURST,
    input  wire                        S_AXI_AWLOCK,
    input  wire [                 3:0] S_AXI_AWCACHE,
    input  wire [                 2:0] S_AXI_AWPROT,
    input  wire [                 3:0] S_AXI_AWQOS,
    input  wire [                 3:0] S_AXI_AWUSER,
    input  wire                        S_AXI_AWVALID,
    output wire                        S_AXI_AWREADY,

    input  wire [    C_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                            S_AXI_WLAST,
    input  wire                            S_AXI_WVALID,
    output wire                            S_AXI_WREADY,

    output wire [C_AXI_ID_WIDTH-1:0] S_AXI_BID,
    output wire [               1:0] S_AXI_BRESP,
    output wire                      S_AXI_BVALID,
    input  wire                      S_AXI_BREADY,

    input  wire [  C_AXI_ID_WIDTH-1:0] S_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                 7:0] S_AXI_ARLEN,
    input  wire [                 2:0] S_AXI_ARSIZE,
    input  wire [                 1:0] S_AXI_ARBURST,
    input  wire                        S_AXI_ARLOCK,
    input  wire [                 3:0] S_AXI_ARCACHE,
    input  wire [                 2:0] S_AXI_ARPROT,
    input  wire [                 3:0] S_AXI_ARQOS,
    input  wire [                 3:0] S_AXI_ARUSER,
    input  wire                        S_AXI_ARVALID,
    output wire                        S_AXI_ARREADY,

    output wire [  C_AXI_ID_WIDTH-1:0] S_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                 1:0] S_AXI_RRESP,
    output wire                        S_AXI_RLAST,
    output wire [                 3:0] S_AXI_RUSER,
    output wire                        S_AXI_RVALID,
    input  wire                        S_AXI_RREADY,

    // Master侧输出接口（下游Slave）
    output wire [  C_AXI_ID_WIDTH-1:0] M_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0] M_AXI_AWADDR,
    output wire [                 7:0] M_AXI_AWLEN,
    output wire [                 2:0] M_AXI_AWSIZE,
    output wire [                 1:0] M_AXI_AWBURST,
    output wire                        M_AXI_AWLOCK,
    output wire [                 3:0] M_AXI_AWCACHE,
    output wire [                 2:0] M_AXI_AWPROT,
    output wire [                 3:0] M_AXI_AWQOS,
    output wire [                 3:0] M_AXI_AWUSER,
    output wire                        M_AXI_AWVALID,
    input  wire                        M_AXI_AWREADY,

    output wire [    C_AXI_DATA_WIDTH-1:0] M_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,
    output wire                            M_AXI_WLAST,
    output wire                            M_AXI_WVALID,
    input  wire                            M_AXI_WREADY,

    input  wire [C_AXI_ID_WIDTH-1:0] M_AXI_BID,
    input  wire [               1:0] M_AXI_BRESP,
    input  wire                      M_AXI_BVALID,
    output wire                      M_AXI_BREADY,

    output wire [  C_AXI_ID_WIDTH-1:0] M_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                 7:0] M_AXI_ARLEN,
    output wire [                 2:0] M_AXI_ARSIZE,
    output wire [                 1:0] M_AXI_ARBURST,
    output wire                        M_AXI_ARLOCK,
    output wire [                 3:0] M_AXI_ARCACHE,
    output wire [                 2:0] M_AXI_ARPROT,
    output wire [                 3:0] M_AXI_ARQOS,
    output wire [                 3:0] M_AXI_ARUSER,
    output wire                        M_AXI_ARVALID,
    input  wire                        M_AXI_ARREADY,

    input  wire [  C_AXI_ID_WIDTH-1:0] M_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                 1:0] M_AXI_RRESP,
    input  wire                        M_AXI_RLAST,
    input  wire [                 3:0] M_AXI_RUSER,
    input  wire                        M_AXI_RVALID,
    output wire                        M_AXI_RREADY
);

    localparam int unsigned AwChanWidth =
        C_AXI_ID_WIDTH + C_AXI_ADDR_WIDTH + 8 + 3 + 2 + 1 + 4 + 3 + 4 + 4;
    localparam int unsigned WChanWidth = C_AXI_DATA_WIDTH + (C_AXI_DATA_WIDTH / 8) + 1;
    localparam int unsigned BChanWidth = C_AXI_ID_WIDTH + 2;
    localparam int unsigned ArChanWidth =
        C_AXI_ID_WIDTH + C_AXI_ADDR_WIDTH + 8 + 3 + 2 + 1 + 4 + 3 + 4 + 4;
    localparam int unsigned RChanWidth = C_AXI_ID_WIDTH + C_AXI_DATA_WIDTH + 2 + 1 + 4;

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

    assign s_aw_data = {
        S_AXI_AWID,
        S_AXI_AWADDR,
        S_AXI_AWLEN,
        S_AXI_AWSIZE,
        S_AXI_AWBURST,
        S_AXI_AWLOCK,
        S_AXI_AWCACHE,
        S_AXI_AWPROT,
        S_AXI_AWQOS,
        S_AXI_AWUSER
    };

    assign s_w_data = {
        S_AXI_WDATA,
        S_AXI_WSTRB,
        S_AXI_WLAST
    };

    assign s_ar_data = {
        S_AXI_ARID,
        S_AXI_ARADDR,
        S_AXI_ARLEN,
        S_AXI_ARSIZE,
        S_AXI_ARBURST,
        S_AXI_ARLOCK,
        S_AXI_ARCACHE,
        S_AXI_ARPROT,
        S_AXI_ARQOS,
        S_AXI_ARUSER
    };

    assign m_b_data = {
        M_AXI_BID,
        M_AXI_BRESP
    };

    assign m_r_data = {
        M_AXI_RID,
        M_AXI_RDATA,
        M_AXI_RRESP,
        M_AXI_RLAST,
        M_AXI_RUSER
    };

    axi_pingpong_chan #(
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

    axi_pingpong_chan #(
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

    axi_pingpong_chan #(
        .DATA_WIDTH(BChanWidth)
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

    axi_pingpong_chan #(
        .DATA_WIDTH(ArChanWidth)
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

    axi_pingpong_chan #(
        .DATA_WIDTH(RChanWidth)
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

    assign {
        M_AXI_AWID,
        M_AXI_AWADDR,
        M_AXI_AWLEN,
        M_AXI_AWSIZE,
        M_AXI_AWBURST,
        M_AXI_AWLOCK,
        M_AXI_AWCACHE,
        M_AXI_AWPROT,
        M_AXI_AWQOS,
        M_AXI_AWUSER
    } = m_aw_data;

    assign {
        M_AXI_WDATA,
        M_AXI_WSTRB,
        M_AXI_WLAST
    } = m_w_data;

    assign {
        S_AXI_BID,
        S_AXI_BRESP
    } = s_b_data;

    assign {
        M_AXI_ARID,
        M_AXI_ARADDR,
        M_AXI_ARLEN,
        M_AXI_ARSIZE,
        M_AXI_ARBURST,
        M_AXI_ARLOCK,
        M_AXI_ARCACHE,
        M_AXI_ARPROT,
        M_AXI_ARQOS,
        M_AXI_ARUSER
    } = m_ar_data;

    assign {
        S_AXI_RID,
        S_AXI_RDATA,
        S_AXI_RRESP,
        S_AXI_RLAST,
        S_AXI_RUSER
    } = s_r_data;

endmodule

