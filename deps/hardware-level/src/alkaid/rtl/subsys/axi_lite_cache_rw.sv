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

// 读写直写缓存引擎保存请求、标签、数据和返回响应的全部状态
// 上层只在 ENABLE_CACHE 且 !READ_ONLY 的生成分支中实例化该模块
module axi_lite_cache_rw #(
    parameter int CACHE_ENTRIES         = 64,
    parameter int C_AXI_DATA_WIDTH      = 32,
    parameter int C_AXI_ADDR_WIDTH      = 32,
    parameter int CACHE_ADDR_WIDTH      = 18,
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = '0
) (
    input wire clk,
    input wire rst_n,
    input wire invalidate_i,

    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire [                 2:0]     S_AXI_AWPROT,
    input  wire                           S_AXI_AWVALID,
    output wire                           S_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                           S_AXI_WVALID,
    output wire                           S_AXI_WREADY,
    output wire [                 1:0]     S_AXI_BRESP,
    output wire                           S_AXI_BVALID,
    input  wire                           S_AXI_BREADY,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  wire [                 2:0]     S_AXI_ARPROT,
    input  wire                           S_AXI_ARVALID,
    output wire                           S_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,
    output wire [                 1:0]     S_AXI_RRESP,
    output wire                           S_AXI_RVALID,
    input  wire                           S_AXI_RREADY,
    // 上层用该信号确认本次 DTCM 读取命中缓存并在一个周期后返回
    output wire                           S_AXI_READ_HIT_O,

    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_AWADDR,
    output wire [                 2:0]     M_AXI_AWPROT,
    output wire                           M_AXI_AWVALID,
    input  wire                           M_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,
    output wire                           M_AXI_WVALID,
    input  wire                           M_AXI_WREADY,
    input  wire [                 1:0]     M_AXI_BRESP,
    input  wire                           M_AXI_BVALID,
    output wire                           M_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_ARADDR,
    output wire [                 2:0]     M_AXI_ARPROT,
    output wire                           M_AXI_ARVALID,
    input  wire                           M_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_RDATA,
    input  wire [                 1:0]     M_AXI_RRESP,
    input  wire                           M_AXI_RVALID,
    output wire                           M_AXI_RREADY
);
    localparam int BYTE_LANES = C_AXI_DATA_WIDTH / 8;
    localparam int BYTE_BITS = $clog2(BYTE_LANES);
    localparam int INDEX_WIDTH = $clog2(CACHE_ENTRIES);
    localparam int TAG_WIDTH = CACHE_ADDR_WIDTH - BYTE_BITS - INDEX_WIDTH;

    logic [C_AXI_DATA_WIDTH-1:0] cache_data_q [0:CACHE_ENTRIES-1];
    logic [TAG_WIDTH-1:0] cache_tag_q [0:CACHE_ENTRIES-1];
    logic [CACHE_ENTRIES-1:0] cache_valid_q;

    // 地址窗口比较直接展开为固定高位比较器，避免函数调用和隐式返回类型
    wire request_cacheable =
        S_AXI_ARADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
        CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH];
    wire [INDEX_WIDTH-1:0] request_index =
        S_AXI_ARADDR[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
    wire [TAG_WIDTH-1:0] request_tag =
        S_AXI_ARADDR[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];
    wire request_hit = !invalidate_i && request_cacheable &&
                       cache_valid_q[request_index] &&
                       (cache_tag_q[request_index] == request_tag);

    assign S_AXI_READ_HIT_O = request_hit;

    // 响应槽是唯一向 S 侧暴露的读返回状态，命中和未命中均先写入该槽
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
    // 读写直写模式刻意不在已消费 R 的同拍接受新 AR，保留现有事务边界
    wire request_start_room = !response_valid_q;

    // AW 地址和 W 写数据分开保存，允许合法的 W 先于 AW 到达
    logic [C_AXI_ADDR_WIDTH-1:0] aw_addr_q;
    logic [C_AXI_DATA_WIDTH-1:0] w_data_q;
    logic [BYTE_LANES-1:0] w_strb_q;
    logic aw_meta_valid_q;
    logic w_meta_valid_q;

    wire aw_meta_valid = aw_meta_valid_q;
    wire w_meta_valid = w_meta_valid_q;
    wire aw_meta_space = !aw_meta_valid;
    wire w_meta_space = !w_meta_valid;
    wire read_busy = miss_pending_q || response_valid_q;

    assign M_AXI_AWADDR  = S_AXI_AWADDR;
    assign M_AXI_AWPROT  = S_AXI_AWPROT;
    assign M_AXI_AWVALID = S_AXI_AWVALID && aw_meta_space && !read_busy;
    assign S_AXI_AWREADY = M_AXI_AWREADY && aw_meta_space && !read_busy;
    assign M_AXI_WDATA   = S_AXI_WDATA;
    assign M_AXI_WSTRB   = S_AXI_WSTRB;
    assign M_AXI_WVALID  = S_AXI_WVALID && w_meta_space && !read_busy;
    assign S_AXI_WREADY  = M_AXI_WREADY && w_meta_space && !read_busy;

    wire aw_push = M_AXI_AWVALID && M_AXI_AWREADY;
    wire w_push = M_AXI_WVALID && M_AXI_WREADY;

    assign S_AXI_BRESP = M_AXI_BRESP;
    assign S_AXI_BVALID = M_AXI_BVALID && aw_meta_valid && w_meta_valid;
    assign M_AXI_BREADY = S_AXI_BREADY && aw_meta_valid && w_meta_valid;
    wire write_response = M_AXI_BVALID && M_AXI_BREADY;

    // 未完成写入和输入写请求均阻止 AR，避免 fill 与同地址写入竞争
    wire write_busy = aw_meta_valid || w_meta_valid ||
                      S_AXI_AWVALID || S_AXI_WVALID;
    wire request_can_start =
        !miss_pending_q && request_start_room && !write_busy;
    wire miss_req =
        S_AXI_ARVALID && request_can_start && !request_hit;

    assign M_AXI_ARADDR  = S_AXI_ARADDR;
    assign M_AXI_ARPROT  = S_AXI_ARPROT;
    assign M_AXI_ARVALID = miss_req;
    assign S_AXI_ARREADY = request_can_start &&
                           (request_hit || M_AXI_ARREADY);
    wire read_accept = S_AXI_ARVALID && S_AXI_ARREADY;
    wire miss_issue = read_accept && !request_hit;
    wire hit_accept = read_accept && request_hit;

    assign M_AXI_RREADY = miss_pending_q && response_room;
    wire miss_response = M_AXI_RVALID && M_AXI_RREADY;

    assign S_AXI_RDATA = response_data_q;
    assign S_AXI_RRESP = response_resp_q;
    assign S_AXI_RVALID = response_valid_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            response_valid_q <= 1'b0;
            response_data_q  <= '0;
            response_resp_q  <= 2'b00;
        end else begin
            if (response_pop) begin
                response_valid_q <= 1'b0;
            end
            if (hit_accept) begin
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

    // AR 握手时保存本次未命中请求的地址和返回槽编号；失效后的旧返回仍然交付，但不允许再次写入缓存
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

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_meta_valid_q <= 1'b0;
            w_meta_valid_q  <= 1'b0;
            aw_addr_q       <= '0;
            w_data_q        <= '0;
            w_strb_q        <= '0;
        end else begin
            if (write_response) begin
                aw_meta_valid_q <= 1'b0;
                w_meta_valid_q  <= 1'b0;
            end
            if (aw_push) begin
                aw_meta_valid_q <= 1'b1;
                aw_addr_q       <= S_AXI_AWADDR;
            end
            if (w_push) begin
                w_meta_valid_q <= 1'b1;
                w_data_q       <= S_AXI_WDATA;
                w_strb_q       <= S_AXI_WSTRB;
            end
        end
    end

    wire [C_AXI_ADDR_WIDTH-1:0] write_addr = aw_addr_q;
    wire [C_AXI_DATA_WIDTH-1:0] write_data = w_data_q;
    wire [BYTE_LANES-1:0] write_strb = w_strb_q;
    wire write_cacheable =
        write_addr[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
        CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH];
    wire [INDEX_WIDTH-1:0] write_index =
        write_addr[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
    wire [TAG_WIDTH-1:0] write_tag =
        write_addr[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];
    wire write_line_match = cache_valid_q[write_index] &&
                            (cache_tag_q[write_index] == write_tag);

    // 逐字节生成固定宽度选择器；部分写命中只更新写掩码选择的字节
    wire [C_AXI_DATA_WIDTH-1:0] write_merged_data;
    genvar byte_lane;
    generate
        for (byte_lane = 0; byte_lane < BYTE_LANES;
             byte_lane = byte_lane + 1) begin : gen_partial_write_merge
            assign write_merged_data[byte_lane*8 +: 8] =
                write_strb[byte_lane] ?
                write_data[byte_lane*8 +: 8] :
                cache_data_q[write_index][byte_lane*8 +: 8];
        end
    endgenerate

    // 仅 valid 位复位和失效，标签/数据阵列保持无复位单写口
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cache_valid_q <= '0;
        end else if (invalidate_i) begin
            cache_valid_q <= '0;
        end else begin
            if (miss_response && miss_cacheable_q &&
                !miss_invalidated_q && (M_AXI_RRESP == 2'b00)) begin
                cache_valid_q[miss_index_q] <= 1'b1;
            end
            if (write_response && write_cacheable) begin
                if (M_AXI_BRESP != 2'b00) begin
                    if (write_line_match) begin
                        cache_valid_q[write_index] <= 1'b0;
                    end
                end else if (&write_strb) begin
                    cache_valid_q[write_index] <= 1'b1;
                end else if (!write_line_match) begin
                    cache_valid_q[write_index] <= 1'b0;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!invalidate_i && miss_response && miss_cacheable_q &&
            !miss_invalidated_q && (M_AXI_RRESP == 2'b00)) begin
            cache_tag_q[miss_index_q] <= miss_tag_q;
            cache_data_q[miss_index_q] <= M_AXI_RDATA;
        end
        if (write_response && write_cacheable && (M_AXI_BRESP == 2'b00)) begin
            if (&write_strb) begin
                cache_tag_q[write_index] <= write_tag;
                cache_data_q[write_index] <= write_data;
            end else if (write_line_match) begin
                cache_data_q[write_index] <= write_merged_data;
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (C_AXI_DATA_WIDTH < 8 ||
            (C_AXI_DATA_WIDTH & (C_AXI_DATA_WIDTH - 1)) != 0) begin
            $fatal(1, "Cache data width must be a power of two >= 8");
        end
        if (CACHE_ENTRIES < 2 ||
            (CACHE_ENTRIES & (CACHE_ENTRIES - 1)) != 0) begin
            $fatal(1, "Cache CACHE_ENTRIES must be a power of two >= 2");
        end
        if (CACHE_ADDR_WIDTH >= C_AXI_ADDR_WIDTH || TAG_WIDTH < 1) begin
            $fatal(1, "Cache address geometry leaves no valid tag");
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (!(write_response && (!aw_meta_valid || !w_meta_valid)));
            assert (!(miss_response && !miss_pending_q));
            assert (!(read_accept && write_busy));
        end
    end
`endif
endmodule
