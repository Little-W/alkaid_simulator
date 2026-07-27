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

// AXI-Lite接口控制器模块
module pdram_axi_controller #(
    parameter ADDR_WIDTH = 16,  // 地址宽度参数
    parameter DATA_WIDTH = 32,  // 数据宽度参数

    // AXI-Lite接口参数
    parameter integer C_S_AXI_DATA_WIDTH = 32,  // AXI数据宽度
    parameter integer C_S_AXI_ADDR_WIDTH = 16,  // AXI地址宽度
    parameter bit REGISTER_RDATA = 1'b0
) (
    // 全局时钟和复位信号
    input wire S_AXI_ACLK,
    input wire S_AXI_ARESETN,

    // AXI写地址通道
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [                   2:0] S_AXI_AWPROT,
    input  wire                          S_AXI_AWVALID,
    output wire                          S_AXI_AWREADY,

    // AXI写数据通道
    input  wire [    C_S_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                              S_AXI_WVALID,
    output wire                              S_AXI_WREADY,

    // AXI写响应通道
    output wire [1:0] S_AXI_BRESP,
    output wire       S_AXI_BVALID,
    input  wire       S_AXI_BREADY,

    // AXI读地址通道
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                   2:0] S_AXI_ARPROT,
    input  wire                          S_AXI_ARVALID,
    output wire                          S_AXI_ARREADY,

    // AXI读数据通道
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                   1:0] S_AXI_RRESP,
    output wire                          S_AXI_RVALID,
    input  wire                          S_AXI_RREADY,

    // Internal read-data sideband.  These expose the two sources of the AXI
    // response mux without changing its valid/ready protocol, allowing a
    // parent interconnect to combine this priority with its own response FIFO
    // in one LUT layer.
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA_RAW,
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA_FIFO_HEAD,
    output wire                          S_AXI_RDATA_FIFO_NONEMPTY,

    // RAM接口信号
    output wire [ADDR_WIDTH-1:0] ram_waddr,
    output wire [ADDR_WIDTH-1:0] ram_raddr,
    output wire [DATA_WIDTH-1:0] ram_wdata,
    output wire [(DATA_WIDTH/8)-1:0] ram_we_mask,
    output wire                  ram_we,
    input  wire [DATA_WIDTH-1:0] ram_rdata
);

    // 定义FIFO深度和指针位宽
    localparam integer FIFO_DEPTH = 4;
    localparam integer PTR_WIDTH = $clog2(FIFO_DEPTH);

    wire ar_fire;

    reg read_pipe_valid_q;
    wire response_pipe_valid;
    wire [C_S_AXI_DATA_WIDTH-1:0] response_pipe_data;
    reg [PTR_WIDTH:0] read_outstanding_count;
    reg [PTR_WIDTH-1:0] rdata_fifo_rd_ptr;
    reg [PTR_WIDTH-1:0] rdata_fifo_wr_ptr;
    reg [PTR_WIDTH:0] rdata_fifo_count;
    reg [C_S_AXI_DATA_WIDTH-1:0] rdata_fifo[0:FIFO_DEPTH-1];
    wire [1:0] rdata_fifo_op;
    wire rdata_fifo_empty;
    wire read_outstanding_full;
    wire read_response_valid;
    wire read_response_fire;
    wire rdata_fifo_pop;
    wire pipe_response_push;

    generate
        if (REGISTER_RDATA) begin : gen_registered_read_response
            reg response_valid_q;
            reg [C_S_AXI_DATA_WIDTH-1:0] response_data_q;

            always @(posedge S_AXI_ACLK) begin
                if (!S_AXI_ARESETN) begin
                    response_valid_q <= 1'b0;
                end else begin
                    response_valid_q <= read_pipe_valid_q;
                end
            end

            // Data is meaningful only when response_valid_q is asserted.  A
            // free-running data register avoids placing reset/enable control
            // on the BRAM-to-response timing cut.
            always @(posedge S_AXI_ACLK) begin
                response_data_q <= ram_rdata;
            end

            assign response_pipe_valid = response_valid_q;
            assign response_pipe_data = response_data_q;
        end else begin : gen_direct_read_response
            assign response_pipe_valid = read_pipe_valid_q;
            assign response_pipe_data = ram_rdata;
        end
    endgenerate

    // 写FIFO相关信号定义
    reg [PTR_WIDTH-1:0] wfifo_rd_ptr;
    reg [PTR_WIDTH-1:0] wfifo_wr_ptr;
    reg [PTR_WIDTH:0] wr_fifo_count;
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_fifo_addr[0:FIFO_DEPTH-1];
    wire [1:0] wr_fifo_op;
    wire wfifo_full = (wr_fifo_count == FIFO_DEPTH - 1);

    // 写响应FIFO相关信号定义
    reg [PTR_WIDTH-1:0] bfifo_rd_ptr;
    reg [PTR_WIDTH-1:0] bfifo_wr_ptr;
    reg [PTR_WIDTH:0] bfifo_count;
    reg [1:0] bfifo_resp[0:FIFO_DEPTH-1];
    reg [FIFO_DEPTH-1:0] bfifo_valid;

    wire bfifo_full = (bfifo_count == FIFO_DEPTH - 1);

    wire bvalid;
    wire [1:0] bvalid_resp;

    // 写FIFO操作控制: {push, pop}
    assign wr_fifo_op = {
        S_AXI_AWVALID && S_AXI_AWREADY,  // 写地址有效并握手完成 - 推入操作条件 [1]
        S_AXI_WVALID && S_AXI_WREADY     // 写数据输入有效且握手完成 - 弹出操作条件 [0]
    };

    assign ar_fire = S_AXI_ARVALID && S_AXI_ARREADY;

    // 写响应FIFO操作控制: {push, pop}
    wire [1:0] bfifo_op;
    assign bfifo_op = {
        bvalid && (!S_AXI_BREADY || (bfifo_count > 0)),  // 推入操作条件 [1]: bvalid有效但握手失败
        S_AXI_BREADY && S_AXI_BVALID  // 弹出操作条件 [0]: FIFO非空且握手成功
    };

    assign rdata_fifo_empty = (rdata_fifo_count == {PTR_WIDTH+1{1'b0}});
    assign read_outstanding_full = (read_outstanding_count == FIFO_DEPTH[PTR_WIDTH:0]);
    assign read_response_valid = !rdata_fifo_empty || response_pipe_valid;
    assign read_response_fire = read_response_valid && S_AXI_RREADY;
    assign rdata_fifo_pop = !rdata_fifo_empty && S_AXI_RREADY;
    assign pipe_response_push = response_pipe_valid && (!rdata_fifo_empty || !S_AXI_RREADY);
    assign rdata_fifo_op = {pipe_response_push, rdata_fifo_pop};

    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            read_pipe_valid_q <= 1'b0;
            read_outstanding_count <= {PTR_WIDTH+1{1'b0}};
            rdata_fifo_rd_ptr <= {PTR_WIDTH{1'b0}};
            rdata_fifo_wr_ptr <= {PTR_WIDTH{1'b0}};
            rdata_fifo_count <= {PTR_WIDTH+1{1'b0}};
        end else begin
            read_pipe_valid_q <= ar_fire;

            case ({ar_fire, read_response_fire})
                2'b10: read_outstanding_count <= read_outstanding_count + {{PTR_WIDTH{1'b0}}, 1'b1};
                2'b01: read_outstanding_count <= read_outstanding_count - {{PTR_WIDTH{1'b0}}, 1'b1};
                default: read_outstanding_count <= read_outstanding_count;
            endcase

            case (rdata_fifo_op)
                2'b10: begin
                    rdata_fifo[rdata_fifo_wr_ptr] <= response_pipe_data;
                    rdata_fifo_wr_ptr <= rdata_fifo_wr_ptr + 1'b1;
                    rdata_fifo_count <= rdata_fifo_count + {{PTR_WIDTH{1'b0}}, 1'b1};
                end
                2'b01: begin
                    rdata_fifo_rd_ptr <= rdata_fifo_rd_ptr + 1'b1;
                    rdata_fifo_count <= rdata_fifo_count - {{PTR_WIDTH{1'b0}}, 1'b1};
                end
                2'b11: begin
                    rdata_fifo[rdata_fifo_wr_ptr] <= response_pipe_data;
                    rdata_fifo_wr_ptr <= rdata_fifo_wr_ptr + 1'b1;
                    rdata_fifo_rd_ptr <= rdata_fifo_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase
        end
    end

    assign S_AXI_RVALID = read_response_valid;
    assign S_AXI_RRESP = 2'b00;
    assign S_AXI_RDATA = !rdata_fifo_empty ? rdata_fifo[rdata_fifo_rd_ptr] : response_pipe_data;
    assign S_AXI_RDATA_RAW = response_pipe_data;
    assign S_AXI_RDATA_FIFO_HEAD = rdata_fifo[rdata_fifo_rd_ptr];
    assign S_AXI_RDATA_FIFO_NONEMPTY = !rdata_fifo_empty;
    assign S_AXI_ARREADY = !read_outstanding_full || read_response_fire;

    // 修改S_AXI_AWREADY的赋值逻辑，支持outstanding写入
    // 当写地址FIFO未满时才接受新的写请求
    assign S_AXI_AWREADY = !(wfifo_full || bfifo_full);

    // S_AXI_WREADY始终为1
    assign S_AXI_WREADY = 1'b1;

    // 写FIFO处理逻辑
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            wfifo_rd_ptr  <= 0;
            wfifo_wr_ptr  <= 0;
            wr_fifo_count <= 0;
        end else begin
            // 处理写FIFO推入和弹出
            case (wr_fifo_op)
                2'b10: begin  // 只推入
                    wr_fifo_addr[wfifo_wr_ptr] <= S_AXI_AWADDR;  // 保存写请求地址
                    wfifo_wr_ptr               <= wfifo_wr_ptr + 1'd1;  // 循环指针
                    wr_fifo_count              <= wr_fifo_count + 1'd1;
                end
                2'b01: begin  // 只弹出
                    if (wr_fifo_count > 0) begin
                        // 仅当FIFO有数据时才进行弹出操作
                        wfifo_rd_ptr  <= wfifo_rd_ptr + 1'd1;  // 循环指针
                        wr_fifo_count <= wr_fifo_count - 1'd1;
                    end
                end
                2'b11: begin  // 同时推入和弹出
                    wr_fifo_addr[wfifo_wr_ptr] <= S_AXI_AWADDR;  // 保存写请求地址
                    wfifo_wr_ptr               <= wfifo_wr_ptr + 1'd1;
                    wfifo_rd_ptr               <= wfifo_rd_ptr + 1'd1;
                    // wr_fifo_count保持不变
                end
                default: begin  // 2'b00: 无操作
                    // 保持当前状态
                end
            endcase
        end
    end

    assign bvalid      = (S_AXI_WVALID && S_AXI_WREADY);
    assign bvalid_resp = 2'b00;

    // 写响应FIFO推入/弹出逻辑，使用bfifo_op控制
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            bfifo_rd_ptr <= 0;
            bfifo_wr_ptr <= 0;
            bfifo_count  <= 0;
        end else begin
            case (bfifo_op)
                2'b10: begin  // 只推入
                    bfifo_resp[bfifo_wr_ptr]  <= bvalid_resp;
                    bfifo_valid[bfifo_wr_ptr] <= 1'b1;
                    bfifo_wr_ptr              <= bfifo_wr_ptr + 1'd1;
                    bfifo_count               <= bfifo_count + 1'd1;
                end
                2'b01: begin  // 只弹出
                    if (bfifo_count > 0) begin
                        // 仅当FIFO有数据时才进行弹出操作
                        bfifo_valid[bfifo_rd_ptr] <= 1'b0;
                        bfifo_rd_ptr              <= bfifo_rd_ptr + 1'd1;
                        bfifo_count               <= bfifo_count - 1'd1;
                    end
                end
                2'b11: begin  // 同时推入和弹出
                    bfifo_resp[bfifo_wr_ptr]  <= bvalid_resp;
                    bfifo_valid[bfifo_wr_ptr] <= 1'b1;
                    bfifo_wr_ptr              <= bfifo_wr_ptr + 1'd1;
                    bfifo_valid[bfifo_rd_ptr] <= 1'b0;
                    bfifo_rd_ptr              <= bfifo_rd_ptr + 1'd1;
                    // bfifo_count保持不变
                end
                default: begin  // 2'b00: 无操作
                    // 保持当前状态
                end
            endcase
        end
    end

    // 写响应输出选择：优先输出FIFO内容
    assign S_AXI_BVALID = (bfifo_count > 0) ? bfifo_valid[bfifo_rd_ptr] : bvalid;
    assign S_AXI_BRESP = (bfifo_count > 0) ? bfifo_resp[bfifo_rd_ptr] : bvalid_resp;

    // 写逻辑连接
    assign ram_waddr = (wr_fifo_count > 0) ?
                       wr_fifo_addr[wfifo_rd_ptr][ADDR_WIDTH-1:0] :
                       S_AXI_AWADDR[ADDR_WIDTH-1:0];
    assign ram_wdata = S_AXI_WDATA;
    assign ram_we_mask = S_AXI_WSTRB;
    assign ram_we = (S_AXI_WVALID && S_AXI_WREADY) ? 1'b1 : 1'b0;

    // 读逻辑连接 - 直接使用输入地址
    assign ram_raddr = S_AXI_ARADDR[ADDR_WIDTH-1:0];

endmodule
