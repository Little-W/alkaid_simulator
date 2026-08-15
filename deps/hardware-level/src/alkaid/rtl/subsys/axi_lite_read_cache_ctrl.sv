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

// 本模块控制 ICache 的请求队列、未命中记录和按 AR 发出顺序返回的 R 通道
// 本模块把数据表和标签表置于独立模块，使控制状态不会占用数据表的读写端口
module axi_lite_read_cache_ctrl #(
    parameter int MAX_MISSES = 1,
    parameter int CACHE_WAYS = 1,
    parameter int CACHE_ENTRIES = 64,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    parameter int CACHE_ADDR_WIDTH = 18,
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
    localparam int WAY_INDEX_WIDTH = (CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1;
    localparam int MISS_COUNT_WIDTH = (MAX_MISSES > 1) ? $clog2(MAX_MISSES + 1) : 1;

    // 请求 FIFO 在下游暂时无法接收 AR 时保留两笔上游请求
    wire [AR_WIDTH-1:0] request_in = {S_AXI_ARADDR, S_AXI_ARPROT};
    logic [AR_WIDTH-1:0] request_q0;
    logic [AR_WIDTH-1:0] request_q1;
    logic [1:0] request_count_q;
    wire request_valid = (request_count_q != 2'd0) || S_AXI_ARVALID;
    wire [AR_WIDTH-1:0] request_head =
        (request_count_q != 2'd0) ? request_q0 : request_in;
    wire [C_AXI_ADDR_WIDTH-1:0] request_addr = request_head[AR_WIDTH-1:3];
    wire [2:0] request_prot = request_head[2:0];
    wire request_cacheable =
        request_addr[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
        CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH];
    wire [INDEX_WIDTH-1:0] request_index =
        request_addr[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
    wire [TAG_WIDTH-1:0] request_tag =
        request_addr[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];

    // 标签表逐周期清除有效位，清除期间所有访问都按未命中处理
    logic tag_clear_active_q;
    logic [INDEX_WIDTH-1:0] tag_clear_index_q;
    wire cache_operational = !tag_clear_active_q && !invalidate_i;

    wire [CACHE_WAYS*TAG_WIDTH-1:0] request_tags;
    wire [CACHE_WAYS-1:0] request_tag_valids;
    logic request_hit;
    logic [WAY_INDEX_WIDTH-1:0] request_hit_way;
    logic [WAY_INDEX_WIDTH-1:0] request_fill_way;
    logic request_invalid_found;
    logic replacement_way_q [0:CACHE_ENTRIES-1];

    always_comb begin
        request_hit = 1'b0;
        request_hit_way = '0;
        request_fill_way = (CACHE_WAYS == 1) ? '0 :
                           replacement_way_q[request_index];
        request_invalid_found = 1'b0;
        for (int way = 0; way < CACHE_WAYS; way = way + 1) begin
            if (!request_invalid_found && !request_tag_valids[way]) begin
                request_fill_way = WAY_INDEX_WIDTH'(way);
                request_invalid_found = 1'b1;
            end
            if (!request_hit && cache_operational && request_tag_valids[way] &&
                (request_tags[way*TAG_WIDTH +: TAG_WIDTH] == request_tag)) begin
                request_hit = 1'b1;
                request_hit_way = WAY_INDEX_WIDTH'(way);
            end
        end
    end

    logic response_valid_q;
    logic response_from_cache_q;
    logic [WAY_INDEX_WIDTH-1:0] response_hit_way_q;
    logic [C_AXI_DATA_WIDTH-1:0] response_data_q;
    logic [1:0] response_resp_q;
    wire response_pop = response_valid_q && S_AXI_RREADY;
    wire response_room = !response_valid_q || S_AXI_RREADY;

    logic [MISS_COUNT_WIDTH-1:0] miss_count_q;
    logic miss_cacheable_q [0:1];
    logic [INDEX_WIDTH-1:0] miss_index_q [0:1];
    logic [TAG_WIDTH-1:0] miss_tag_q [0:1];
    logic [WAY_INDEX_WIDTH-1:0] miss_way_q [0:1];
    logic miss_invalidated_q [0:1];
    wire miss_pending = (miss_count_q != '0);
    wire miss_slot_available =
        (miss_count_q != MISS_COUNT_WIDTH'(MAX_MISSES)) || M_AXI_RVALID;

    // 已发出的未命中必须先返回，命中结果不能跨越其前方的 AXI 读请求
    wire hit_candidate = request_valid && !miss_pending && request_hit;
    wire hit_accept = hit_candidate && response_room;
    wire miss_req = request_valid && !request_hit && miss_slot_available &&
                    (miss_pending || response_room);
    wire miss_issue = miss_req && M_AXI_ARREADY;
    wire request_ready = hit_accept || miss_issue;
    wire request_push = S_AXI_ARVALID && S_AXI_ARREADY;
    wire request_pop = request_valid && request_ready;
    wire miss_response = M_AXI_RVALID && M_AXI_RREADY;
    wire cache_fill = miss_response && miss_cacheable_q[0] &&
                      !miss_invalidated_q[0] && !invalidate_i &&
                      !tag_clear_active_q && (M_AXI_RRESP == 2'b00);

    assign S_AXI_ARREADY = (request_count_q != 2'd2) || request_ready;
    assign M_AXI_ARADDR = request_addr;
    assign M_AXI_ARPROT = request_prot;
    assign M_AXI_ARVALID = miss_req;
    assign M_AXI_RREADY = miss_pending && response_room;
    assign S_AXI_RRESP = response_resp_q;
    assign S_AXI_RVALID = response_valid_q;

    wire [CACHE_WAYS*C_AXI_DATA_WIDTH-1:0] cache_read_data;
    wire [C_AXI_DATA_WIDTH-1:0] response_cache_data =
        cache_read_data[response_hit_way_q*C_AXI_DATA_WIDTH +: C_AXI_DATA_WIDTH];
    assign S_AXI_RDATA = response_from_cache_q ? response_cache_data :
                         response_data_q;

    axi_lite_read_cache_tag_valid_ram #(
        .CACHE_WAYS(CACHE_WAYS),
        .SET_COUNT(CACHE_ENTRIES),
        .TAG_WIDTH(TAG_WIDTH),
        .INDEX_WIDTH(INDEX_WIDTH),
        .WAY_INDEX_WIDTH(WAY_INDEX_WIDTH)
    ) u_tag_valid_ram (
        .clk(clk),
        .read_index_i(request_index),
        .read_tags_o(request_tags),
        .read_valids_o(request_tag_valids),
        .clear_enable_i(tag_clear_active_q),
        .clear_index_i(tag_clear_index_q),
        .write_enable_i(cache_fill),
        .write_index_i(miss_index_q[0]),
        .write_tag_i(miss_tag_q[0]),
        .write_way_i(miss_way_q[0])
    );

    axi_lite_read_cache_ram #(
        .CACHE_WAYS(CACHE_WAYS),
        .SET_COUNT(CACHE_ENTRIES),
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .INDEX_WIDTH(INDEX_WIDTH),
        .WAY_INDEX_WIDTH(WAY_INDEX_WIDTH)
    ) u_data_ram (
        .clk(clk),
        .read_enable_i(hit_accept),
        .read_index_i(request_index),
        .read_data_o(cache_read_data),
        .write_enable_i(cache_fill),
        .write_index_i(miss_index_q[0]),
        .write_way_i(miss_way_q[0]),
        .write_data_i(M_AXI_RDATA)
    );

    // 两路 ICache 仅在命中或填充时翻转该组的替换选择位
    wire replacement_write = (CACHE_WAYS == 2) && (hit_accept || cache_fill);
    wire [INDEX_WIDTH-1:0] replacement_write_index =
        cache_fill ? miss_index_q[0] : request_index;
    wire replacement_write_data = cache_fill ?
        (miss_way_q[0][0] ^ 1'b1) : (request_hit_way[0] ^ 1'b1);
    always_ff @(posedge clk) begin
        if (replacement_write) begin
            replacement_way_q[replacement_write_index] <= replacement_write_data;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tag_clear_active_q <= 1'b1;
            tag_clear_index_q <= '0;
        end else if (invalidate_i) begin
            tag_clear_active_q <= 1'b1;
            tag_clear_index_q <= '0;
        end else if (tag_clear_active_q) begin
            if (&tag_clear_index_q) begin
                tag_clear_active_q <= 1'b0;
                tag_clear_index_q <= '0;
            end else begin
                tag_clear_index_q <= tag_clear_index_q + INDEX_WIDTH'(1);
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            request_q0 <= '0;
            request_q1 <= '0;
            request_count_q <= '0;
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
                        2'b01: request_count_q <= '0;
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
            response_from_cache_q <= 1'b0;
            response_hit_way_q <= '0;
            response_data_q <= '0;
            response_resp_q <= 2'b00;
        end else begin
            if (response_pop) begin
                response_valid_q <= 1'b0;
                response_from_cache_q <= 1'b0;
            end
            if (hit_accept) begin
                response_valid_q <= 1'b1;
                response_from_cache_q <= 1'b1;
                response_hit_way_q <= request_hit_way;
                response_resp_q <= 2'b00;
            end
            if (miss_response) begin
                response_valid_q <= 1'b1;
                response_from_cache_q <= 1'b0;
                response_data_q <= M_AXI_RDATA;
                response_resp_q <= M_AXI_RRESP;
            end
        end
    end

    // 未命中记录的第零项始终对应 M_AXI_R 通道将要返回的读请求
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            miss_count_q <= '0;
            for (int item = 0; item < MAX_MISSES; item = item + 1) begin
                miss_cacheable_q[item] <= 1'b0;
                miss_index_q[item] <= '0;
                miss_tag_q[item] <= '0;
                miss_way_q[item] <= '0;
                miss_invalidated_q[item] <= 1'b0;
            end
        end else begin
            if (invalidate_i) begin
                for (int item = 0; item < MAX_MISSES; item = item + 1) begin
                    miss_invalidated_q[item] <= 1'b1;
                end
            end
            unique case ({miss_issue, miss_response})
                2'b10: begin
                    if (miss_count_q == '0) begin
                        miss_cacheable_q[0] <= request_cacheable && cache_operational;
                        miss_index_q[0] <= request_index;
                        miss_tag_q[0] <= request_tag;
                        miss_way_q[0] <= request_fill_way;
                        miss_invalidated_q[0] <= invalidate_i;
                    end else begin
                        miss_cacheable_q[1] <= request_cacheable && cache_operational;
                        miss_index_q[1] <= request_index;
                        miss_tag_q[1] <= request_tag;
                        miss_way_q[1] <= request_fill_way;
                        miss_invalidated_q[1] <= invalidate_i;
                    end
                    miss_count_q <= miss_count_q + MISS_COUNT_WIDTH'(1);
                end
                2'b01: begin
                    if (MAX_MISSES == 2 && miss_count_q == MISS_COUNT_WIDTH'(2)) begin
                        miss_cacheable_q[0] <= miss_cacheable_q[1];
                        miss_index_q[0] <= miss_index_q[1];
                        miss_tag_q[0] <= miss_tag_q[1];
                        miss_way_q[0] <= miss_way_q[1];
                        miss_invalidated_q[0] <= invalidate_i ? 1'b1 :
                                                 miss_invalidated_q[1];
                    end
                    miss_count_q <= miss_count_q - MISS_COUNT_WIDTH'(1);
                end
                2'b11: begin
                    if (MAX_MISSES == 2 && miss_count_q == MISS_COUNT_WIDTH'(2)) begin
                        miss_cacheable_q[0] <= miss_cacheable_q[1];
                        miss_index_q[0] <= miss_index_q[1];
                        miss_tag_q[0] <= miss_tag_q[1];
                        miss_way_q[0] <= miss_way_q[1];
                        miss_invalidated_q[0] <= invalidate_i ? 1'b1 :
                                                 miss_invalidated_q[1];
                        miss_cacheable_q[1] <= request_cacheable && cache_operational;
                        miss_index_q[1] <= request_index;
                        miss_tag_q[1] <= request_tag;
                        miss_way_q[1] <= request_fill_way;
                        miss_invalidated_q[1] <= invalidate_i;
                    end else begin
                        miss_cacheable_q[0] <= request_cacheable && cache_operational;
                        miss_index_q[0] <= request_index;
                        miss_tag_q[0] <= request_tag;
                        miss_way_q[0] <= request_fill_way;
                        miss_invalidated_q[0] <= invalidate_i;
                    end
                end
                default: begin
                end
            endcase
        end
    end

`ifndef SYNTHESIS
    initial begin
        if ((MAX_MISSES < 1) || (MAX_MISSES > 2) ||
            ((CACHE_WAYS != 1) && (CACHE_WAYS != 2)) ||
            (CACHE_ENTRIES < 2) ||
            ((CACHE_ENTRIES & (CACHE_ENTRIES - 1)) != 0) ||
            (CACHE_ADDR_WIDTH >= C_AXI_ADDR_WIDTH) || (TAG_WIDTH < 1)) begin
            $fatal(1, "Unsupported read-cache geometry");
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (miss_count_q <= MISS_COUNT_WIDTH'(MAX_MISSES));
            assert (!(miss_response && !miss_pending));
        end
    end
`endif
endmodule
