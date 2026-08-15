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
    // IMEM 写请求到达后，当前已完成标签读取的取指可以完成，下一周期起不再使用旧缓存行
    logic tag_clear_active_q;
    logic [INDEX_WIDTH-1:0] tag_clear_index_q;
    wire cache_operational = !tag_clear_active_q;

    // 查询级在接收 AR 时同时读取标签 BRAM 和数据 BRAM，下一周期再判断命中结果
    // 该寄存器级使标签比较不再形成从上游 AR 到下游 AXI 的组合路径
    logic lookup_valid_q;
    logic [AR_WIDTH-1:0] lookup_ar_q;
    logic lookup_cacheable_q;
    logic [INDEX_WIDTH-1:0] lookup_index_q;
    logic [TAG_WIDTH-1:0] lookup_tag_q;

    wire [CACHE_WAYS*TAG_WIDTH-1:0] lookup_tags;
    wire [CACHE_WAYS-1:0] lookup_tag_valids;
    logic lookup_hit;
    logic [WAY_INDEX_WIDTH-1:0] lookup_hit_way;
    logic lookup_tag_match;
    logic [WAY_INDEX_WIDTH-1:0] lookup_data_way;
    logic [WAY_INDEX_WIDTH-1:0] lookup_fill_way;
    logic lookup_invalid_found;
    logic replacement_way_q [0:CACHE_ENTRIES-1];

    always_comb begin
        lookup_hit = 1'b0;
        lookup_hit_way = '0;
        lookup_tag_match = 1'b0;
        lookup_data_way = '0;
        lookup_fill_way = (CACHE_WAYS == 1) ? '0 :
                          replacement_way_q[lookup_index_q];
        lookup_invalid_found = 1'b0;
        for (int way = 0; way < CACHE_WAYS; way = way + 1) begin
            if (!lookup_invalid_found && !lookup_tag_valids[way]) begin
                lookup_fill_way = WAY_INDEX_WIDTH'(way);
                lookup_invalid_found = 1'b1;
            end
            if (!lookup_tag_match && lookup_tag_valids[way] &&
                (lookup_tags[way*TAG_WIDTH +: TAG_WIDTH] == lookup_tag_q)) begin
                lookup_tag_match = 1'b1;
                lookup_data_way = WAY_INDEX_WIDTH'(way);
            end
            if (!lookup_hit && cache_operational && lookup_cacheable_q &&
                lookup_tag_valids[way] &&
                (lookup_tags[way*TAG_WIDTH +: TAG_WIDTH] == lookup_tag_q)) begin
                lookup_hit = 1'b1;
                lookup_hit_way = WAY_INDEX_WIDTH'(way);
            end
        end
    end

    logic response_valid_q;
    logic [C_AXI_DATA_WIDTH-1:0] response_data_q;
    logic [1:0] response_resp_q;
    wire response_pop = response_valid_q && S_AXI_RREADY;
    wire response_room = !response_valid_q || S_AXI_RREADY;

    // `miss_ar_q` 先保存未命中 AR 地址，再由该寄存器驱动下游 AXI
    // 因此预测 PC、标签读取和命中比较不会直接延伸到下游 AR 握手
    logic [AR_WIDTH-1:0] miss_ar_q;
    logic miss_ar_valid_q;

    // 未命中记录保存标签、组号与替换路，并在 AR 握手后等待对应的 R 返回
    logic miss_cacheable_q;
    logic [INDEX_WIDTH-1:0] miss_index_q;
    logic [TAG_WIDTH-1:0] miss_tag_q;
    logic [WAY_INDEX_WIDTH-1:0] miss_way_q;
    logic miss_invalidated_q;
    logic miss_pending_q;
    logic miss_issued_q;

    wire miss_pending = miss_pending_q;
    wire miss_issue = miss_ar_valid_q && M_AXI_ARREADY;
    wire miss_response = M_AXI_RVALID && M_AXI_RREADY;
    // 已发出的未命中必须先返回，后续命中结果不能跨越其前方的 AXI 读请求
    // 命中结果在标签 BRAM 输出后的当前周期直接送往 R 通道，不再经过额外响应寄存器
    wire lookup_hit_response = lookup_valid_q && lookup_hit;
    wire lookup_hit_accept = lookup_hit_response && S_AXI_RREADY;
    wire lookup_miss_enqueue = lookup_valid_q && !lookup_hit;
    // 当前查找先在时钟沿完成，不用 BRAM 命中结果同拍复用 lookup 槽。
    // 前端仍可写入两项请求 FIFO，但 tag->ARREADY 组合路径被彻底切断。
    wire lookup_can_reuse = !lookup_valid_q;
    wire lookup_start = request_valid && !miss_pending && !miss_ar_valid_q &&
                        response_room && lookup_can_reuse;
    wire request_push = S_AXI_ARVALID && S_AXI_ARREADY;
    wire request_pop = request_valid && lookup_start;
    wire cache_fill = miss_response && miss_cacheable_q &&
                      !miss_invalidated_q &&
                      !tag_clear_active_q && (M_AXI_RRESP == 2'b00);

    assign S_AXI_ARREADY = (request_count_q != 2'd2);
    assign M_AXI_ARADDR = miss_ar_q[AR_WIDTH-1:3];
    assign M_AXI_ARPROT = miss_ar_q[2:0];
    assign M_AXI_ARVALID = miss_ar_valid_q;
    assign M_AXI_RREADY = miss_pending && miss_issued_q && response_room;
    assign S_AXI_RRESP = lookup_hit_response ? 2'b00 : response_resp_q;
    assign S_AXI_RVALID = lookup_hit_response || response_valid_q;

    wire [CACHE_WAYS*C_AXI_DATA_WIDTH-1:0] cache_read_data;
    wire [C_AXI_DATA_WIDTH-1:0] lookup_cache_data =
        cache_read_data[lookup_data_way*C_AXI_DATA_WIDTH +: C_AXI_DATA_WIDTH];
    // 失效信号仅决定当前访问是否命中，读数据仍按保存的标签比较结果选择
    // 这样写入 IMEM 的失效控制不会穿过 32 位读数据选择进入 IFU 的地址计算
    wire lookup_data_available = lookup_valid_q && lookup_tag_match;
    assign S_AXI_RDATA = lookup_data_available ? lookup_cache_data : response_data_q;

    axi_lite_read_cache_tag_valid_ram #(
        .CACHE_WAYS(CACHE_WAYS),
        .SET_COUNT(CACHE_ENTRIES),
        .TAG_WIDTH(TAG_WIDTH),
        .INDEX_WIDTH(INDEX_WIDTH),
        .WAY_INDEX_WIDTH(WAY_INDEX_WIDTH)
    ) u_tag_valid_ram (
        .clk(clk),
        .read_enable_i(lookup_start),
        .read_index_i(request_index),
        .read_tags_o(lookup_tags),
        .read_valids_o(lookup_tag_valids),
        .clear_enable_i(tag_clear_active_q),
        .clear_index_i(tag_clear_index_q),
        .write_enable_i(cache_fill),
        .write_index_i(miss_index_q),
        .write_tag_i(miss_tag_q),
        .write_way_i(miss_way_q)
    );

    axi_lite_read_cache_ram #(
        .CACHE_WAYS(CACHE_WAYS),
        .SET_COUNT(CACHE_ENTRIES),
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .INDEX_WIDTH(INDEX_WIDTH),
        .WAY_INDEX_WIDTH(WAY_INDEX_WIDTH)
    ) u_data_ram (
        .clk(clk),
        .read_enable_i(lookup_start),
        .read_index_i(request_index),
        .read_data_o(cache_read_data),
        .write_enable_i(cache_fill),
        .write_index_i(miss_index_q),
        .write_way_i(miss_way_q),
        .write_data_i(M_AXI_RDATA)
    );

    // 两路 ICache 仅在命中完成或填充时翻转该组的替换选择位
    wire replacement_write = (CACHE_WAYS == 2) && (lookup_hit_accept || cache_fill);
    wire [INDEX_WIDTH-1:0] replacement_write_index =
        cache_fill ? miss_index_q : lookup_index_q;
    wire replacement_write_data = cache_fill ?
        (miss_way_q[0] ^ 1'b1) : (lookup_hit_way[0] ^ 1'b1);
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

    // 查询寄存器保存与 BRAM 读地址对应的完整请求，命中判断只使用这一拍保存的信息
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lookup_valid_q <= 1'b0;
            lookup_ar_q <= '0;
            lookup_cacheable_q <= 1'b0;
            lookup_index_q <= '0;
            lookup_tag_q <= '0;
        end else begin
            if (lookup_hit_accept || lookup_miss_enqueue) begin
                lookup_valid_q <= 1'b0;
            end
            if (lookup_start) begin
                lookup_valid_q <= 1'b1;
                lookup_ar_q <= request_head;
                lookup_cacheable_q <= request_cacheable;
                lookup_index_q <= request_index;
                lookup_tag_q <= request_tag;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            response_valid_q <= 1'b0;
            response_data_q <= '0;
            response_resp_q <= 2'b00;
        end else begin
            if (response_pop) begin
                response_valid_q <= 1'b0;
            end
            if (miss_response) begin
                response_valid_q <= 1'b1;
                response_data_q <= M_AXI_RDATA;
                response_resp_q <= M_AXI_RRESP;
            end
        end
    end

    // 标签判断结束后先保存下游 AR 地址，下一周期才向下游发出 AR
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            miss_ar_q <= '0;
            miss_ar_valid_q <= 1'b0;
        end else begin
            if (miss_issue) begin
                miss_ar_valid_q <= 1'b0;
            end
            if (lookup_miss_enqueue) begin
                miss_ar_q <= lookup_ar_q;
                miss_ar_valid_q <= 1'b1;
            end
        end
    end

    // 未命中记录在标签判断完成时写入，后续 `M_AXI_ARREADY` 只更新 AR 是否已发出
    // 下游 AXI 仲裁不会直接驱动标签、组号和替换路寄存器
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            miss_cacheable_q <= 1'b0;
            miss_index_q <= '0;
            miss_tag_q <= '0;
            miss_way_q <= '0;
            miss_invalidated_q <= 1'b0;
            miss_pending_q <= 1'b0;
            miss_issued_q <= 1'b0;
        end else begin
            if (lookup_miss_enqueue) begin
                miss_cacheable_q <= lookup_cacheable_q && cache_operational;
                miss_index_q <= lookup_index_q;
                miss_tag_q <= lookup_tag_q;
                miss_way_q <= lookup_fill_way;
                miss_invalidated_q <= invalidate_i;
                miss_pending_q <= 1'b1;
                miss_issued_q <= 1'b0;
            end
            if (miss_response) begin
                miss_pending_q <= 1'b0;
                miss_issued_q <= 1'b0;
                miss_invalidated_q <= 1'b0;
            end else if (miss_issue) begin
                miss_issued_q <= 1'b1;
            end
            if (invalidate_i && miss_pending) begin
                miss_invalidated_q <= 1'b1;
            end
        end
    end

`ifdef ALKAID_CACHE_STATS
    // 仿真计数仅记录可缓存读请求，用于核对实际程序的 cache 命中率
    longint unsigned cache_stats_request_count;
    longint unsigned cache_stats_hit_count;
    longint unsigned cache_stats_miss_count;
    longint unsigned cache_stats_bypass_count;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cache_stats_request_count <= '0;
            cache_stats_hit_count <= '0;
            cache_stats_miss_count <= '0;
            cache_stats_bypass_count <= '0;
        end else if (lookup_hit_accept || lookup_miss_enqueue) begin
            if (lookup_cacheable_q) begin
                cache_stats_request_count <= cache_stats_request_count + 1;
                if (lookup_hit_accept) begin
                    cache_stats_hit_count <= cache_stats_hit_count + 1;
                end else begin
                    cache_stats_miss_count <= cache_stats_miss_count + 1;
                end
            end else begin
                cache_stats_bypass_count <= cache_stats_bypass_count + 1;
            end
        end
    end

    final begin
        $display("CACHE_STATS: ways=%0d entries=%0d requests=%0d hits=%0d miss=%0d bypass=%0d",
                 CACHE_WAYS, CACHE_ENTRIES,
                 cache_stats_request_count, cache_stats_hit_count,
                 cache_stats_miss_count, cache_stats_bypass_count);
    end
`endif

`ifndef SYNTHESIS
    initial begin
        if (((CACHE_WAYS != 1) && (CACHE_WAYS != 2)) ||
            (CACHE_ENTRIES < 2) ||
            ((CACHE_ENTRIES & (CACHE_ENTRIES - 1)) != 0) ||
            (CACHE_ENTRIES > 1024) ||
            (CACHE_ADDR_WIDTH >= C_AXI_ADDR_WIDTH) || (TAG_WIDTH < 1)) begin
            $fatal(1, "Unsupported read-cache geometry");
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (!(miss_response && !miss_pending));
            assert (!(miss_issued_q && !miss_pending_q));
        end
    end
`endif
endmodule
