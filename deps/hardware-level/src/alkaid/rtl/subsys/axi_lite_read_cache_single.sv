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

// 单未命中只读缓存两项请求 FIFO 吸收 AR 背压；命中和未命中均经由
// 寄存器化响应槽返回，避免 AR 到 R 的同拍组合返回
module axi_lite_read_cache_single #(
    parameter int CACHE_ENTRIES         = 64,
    parameter int C_AXI_DATA_WIDTH      = 32,
    parameter int C_AXI_ADDR_WIDTH      = 32,
    parameter int CACHE_ADDR_WIDTH      = 18,
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = '0
) (
    input wire clk,
    input wire rst_n,
    input wire invalidate_i,

    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                 2:0] S_AXI_ARPROT,
    input  wire                       S_AXI_ARVALID,
    output wire                       S_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                 1:0] S_AXI_RRESP,
    output wire                       S_AXI_RVALID,
    input  wire                       S_AXI_RREADY,

    output wire [C_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                 2:0] M_AXI_ARPROT,
    output wire                       M_AXI_ARVALID,
    input  wire                       M_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                 1:0] M_AXI_RRESP,
    input  wire                       M_AXI_RVALID,
    output wire                       M_AXI_RREADY
);
    localparam int BYTE_LANES = C_AXI_DATA_WIDTH / 8;
    localparam int BYTE_BITS = $clog2(BYTE_LANES);
    localparam int INDEX_WIDTH = $clog2(CACHE_ENTRIES);
    localparam int TAG_WIDTH = CACHE_ADDR_WIDTH - BYTE_BITS - INDEX_WIDTH;
    localparam int AR_WIDTH = C_AXI_ADDR_WIDTH + 3;

    (* ram_style = "distributed" *)
    logic [C_AXI_DATA_WIDTH-1:0] cache_data_q [0:CACHE_ENTRIES-1];
    (* ram_style = "distributed" *)
    logic [TAG_WIDTH-1:0] cache_tag_q [0:CACHE_ENTRIES-1];
    logic [CACHE_ENTRIES-1:0] cache_valid_q;

    // FIFO 记录由地址和保护属性组成
    // FIFO 为空时，request_head 直接使用当前 AR 通道的数据
    wire [AR_WIDTH-1:0] request_in = {S_AXI_ARADDR, S_AXI_ARPROT};
    logic [AR_WIDTH-1:0] request_q0;
    logic [AR_WIDTH-1:0] request_q1;
    logic [1:0] request_count_q;
    wire request_valid = (request_count_q != 2'd0) || S_AXI_ARVALID;
    wire [AR_WIDTH-1:0] request_head =
        (request_count_q != 2'd0) ? request_q0 : request_in;
    wire [C_AXI_ADDR_WIDTH-1:0] request_addr =
        request_head[AR_WIDTH-1:3];
    wire [2:0] request_prot = request_head[2:0];
    wire request_cacheable =
        request_addr[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
        CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH];
    wire [INDEX_WIDTH-1:0] request_index =
        request_addr[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
    wire [TAG_WIDTH-1:0] request_tag =
        request_addr[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];

    logic response_valid_q;
    logic [C_AXI_DATA_WIDTH-1:0] response_data_q;
    logic [1:0] response_resp_q;
    logic miss_pending_q;
    logic miss_cacheable_q;
    logic [INDEX_WIDTH-1:0] miss_index_q;
    logic [TAG_WIDTH-1:0] miss_tag_q;
    logic miss_invalidated_q;

    wire response_pop = response_valid_q && S_AXI_RREADY;
    wire response_room = !response_valid_q || S_AXI_RREADY;
    wire request_hit = !invalidate_i && request_cacheable &&
                       cache_valid_q[request_index] &&
                       (cache_tag_q[request_index] == request_tag);

    // 本地命中不能越过已发出的未命中，确保 AXI-Lite 返回顺序不变
    wire hit_candidate = request_valid && !miss_pending_q && request_hit;
    wire hit_accept;
    wire hit_buffer;
    wire miss_req = request_valid && !miss_pending_q &&
                        !request_hit && response_room;
    wire miss_issue = miss_req && M_AXI_ARREADY;
    wire request_ready = hit_accept || miss_issue;
    wire request_push = S_AXI_ARVALID && S_AXI_ARREADY;
    wire request_pop = request_valid && request_ready;

    assign S_AXI_ARREADY = (request_count_q != 2'd2) || request_ready;
    assign M_AXI_ARADDR  = request_addr;
    assign M_AXI_ARPROT  = request_prot;
    assign M_AXI_ARVALID = miss_req;
    assign M_AXI_RREADY  = miss_pending_q && response_room;

    wire miss_response = M_AXI_RVALID && M_AXI_RREADY;

    assign S_AXI_RDATA = response_valid_q ? response_data_q :
                         cache_data_q[request_index];
    assign S_AXI_RRESP = response_valid_q ? response_resp_q : 2'b00;
    assign hit_accept = hit_candidate && response_room;
    assign hit_buffer = hit_candidate && response_room;
    assign S_AXI_RVALID = response_valid_q;

    // FIFO 已满时，pop 的同一拍可以用新输入替换头项，从而保持两项缓冲的既有行为
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            request_q0 <= '0;
            request_q1 <= '0;
            request_count_q <= 2'd0;
        end else begin
            unique case (request_count_q)
                2'd0: begin
                    if (request_push && !request_pop) begin
                        request_q0 <= request_in;
                        request_count_q <= 2'd1;
                    end
                end
                2'd1: begin
                    unique case ({request_push, request_pop})
                        2'b10: begin
                            request_q1 <= request_in;
                            request_count_q <= 2'd2;
                        end
                        2'b01: request_count_q <= 2'd0;
                        2'b11: request_q0 <= request_in;
                        default: begin
                        end
                    endcase
                end
                default: begin
                    if (request_pop) begin
                        request_q0 <= request_q1;
                        if (request_push) begin
                            request_q1 <= request_in;
                        end else begin
                            request_count_q <= 2'd1;
                        end
                    end
                end
            endcase
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            response_valid_q <= 1'b0;
            response_data_q  <= '0;
            response_resp_q  <= 2'b00;
        end else begin
            if (response_pop) begin
                response_valid_q <= 1'b0;
            end
            if (hit_buffer) begin
                response_valid_q <= 1'b1;
                response_data_q  <= cache_data_q[request_index];
                response_resp_q  <= 2'b00;
            end
            if (miss_response) begin
                response_valid_q <= 1'b1;
                response_data_q  <= M_AXI_RDATA;
                response_resp_q  <= M_AXI_RRESP;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            miss_pending_q     <= 1'b0;
            miss_cacheable_q   <= 1'b0;
            miss_index_q       <= '0;
            miss_tag_q         <= '0;
            miss_invalidated_q <= 1'b0;
        end else begin
            if (miss_issue) begin
                miss_pending_q     <= 1'b1;
                miss_cacheable_q   <= request_cacheable;
                miss_index_q       <= request_index;
                miss_tag_q         <= request_tag;
                miss_invalidated_q <= invalidate_i;
            end else if (miss_response) begin
                miss_pending_q     <= 1'b0;
                miss_invalidated_q <= 1'b0;
            end else if (invalidate_i && miss_pending_q) begin
                miss_invalidated_q <= 1'b1;
            end
        end
    end

    // 只有 valid 位具有复位/失效路径；成功返回才写入标签和数据
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cache_valid_q <= '0;
        end else if (invalidate_i) begin
            cache_valid_q <= '0;
        end else if (miss_response && miss_cacheable_q &&
                     !miss_invalidated_q && (M_AXI_RRESP == 2'b00)) begin
            cache_valid_q[miss_index_q] <= 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (!invalidate_i && miss_response && miss_cacheable_q &&
            !miss_invalidated_q && (M_AXI_RRESP == 2'b00)) begin
            cache_tag_q[miss_index_q] <= miss_tag_q;
            cache_data_q[miss_index_q] <= M_AXI_RDATA;
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (C_AXI_DATA_WIDTH < 8 ||
            (C_AXI_DATA_WIDTH & (C_AXI_DATA_WIDTH - 1)) != 0) begin
            $fatal(1, "Read cache data width must be a power of two >= 8");
        end
        if (CACHE_ENTRIES < 2 ||
            (CACHE_ENTRIES & (CACHE_ENTRIES - 1)) != 0) begin
            $fatal(1, "Read cache CACHE_ENTRIES must be a power of two >= 2");
        end
        if (CACHE_ADDR_WIDTH >= C_AXI_ADDR_WIDTH || TAG_WIDTH < 1) begin
            $fatal(1, "Read cache address geometry leaves no valid tag");
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (!(miss_response && !miss_pending_q));
            if ((request_count_q == 2'd0) &&
                S_AXI_ARVALID && !miss_pending_q && request_hit &&
                !response_valid_q) begin
                assert (S_AXI_ARREADY && hit_accept && !S_AXI_RVALID);
            end
        end
    end
`endif
endmodule
