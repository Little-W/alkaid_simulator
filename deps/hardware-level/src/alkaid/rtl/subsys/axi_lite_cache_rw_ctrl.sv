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

// 本模块控制 DCache 的 AXI 请求、命中判断、未命中记录和标签失效扫描
// 本模块把数据 RAM 与标签 RAM 分离，使数据阵列保持 BRAM 所需的一维同步读写形式
module axi_lite_cache_rw_ctrl #(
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

    // 标签失效扫描逐项清除有效位，避免复位和失效信号直接驱动整张标签表
    logic tag_clear_active_q;
    logic [INDEX_WIDTH-1:0] tag_clear_index_q;
    wire cache_operational = !tag_clear_active_q && !invalidate_i;

    wire request_cacheable =
        S_AXI_ARADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
        CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH];
    wire [INDEX_WIDTH-1:0] request_index =
        S_AXI_ARADDR[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
    wire [TAG_WIDTH-1:0] request_tag =
        S_AXI_ARADDR[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];

    wire [TAG_WIDTH-1:0] cache_read_bram_tag;
    wire cache_read_bram_valid;
    // DTCM 的同拍旁路预测关闭；正式响应仍使用下一拍同步 BRAM 标签结果。
    // 这样标签查找不会把互连的高扇出返回路径接到 1K 项分布式 RAM。
    assign S_AXI_READ_HIT_O = 1'b0;

    // 非缓存读、未命中读和缓存命中共用本地响应槽。
    // tag/data BRAM 的输出只驱动该槽寄存器，不再组合穿透到 core。
    logic response_valid_q;
    logic [C_AXI_DATA_WIDTH-1:0] response_data_q;
    logic [1:0] response_resp_q;
    wire response_pop = response_valid_q && S_AXI_RREADY;
    wire response_room = !response_valid_q || S_AXI_RREADY;

    // AR 握手后，标签和数据 BRAM 在同一沿锁存，lookup_hit 在下一周期有效。
    // 命中响应保持到 RREADY。当前查找完成前不同拍接收下一 AR，
    // 避免同步 BRAM 命中结果经 ARREADY 反向进入 LSU/dispatch 关键路径。
    logic lookup_pending_q;
    logic lookup_accounted_q;
    logic lookup_invalidated_q;
    logic [INDEX_WIDTH-1:0] lookup_index_q;
    logic [TAG_WIDTH-1:0] lookup_tag_q;
    logic [C_AXI_ADDR_WIDTH-1:0] lookup_addr_q;
    logic [2:0] lookup_prot_q;
    // Miss response is first captured, then committed to both cache RAMs on
    // the following edge. This removes the interconnect response mux from the
    // BRAM write-data/address setup path.
    logic cache_fill_pending_q;
    logic cache_fill_invalidated_q;
    logic [INDEX_WIDTH-1:0] cache_fill_index_q;
    logic [TAG_WIDTH-1:0] cache_fill_tag_q;
    logic [C_AXI_DATA_WIDTH-1:0] cache_fill_data_q;
    wire lookup_hit = lookup_pending_q && !lookup_invalidated_q &&
                      cache_operational && cache_read_bram_valid &&
                      (cache_read_bram_tag == lookup_tag_q);
    wire lookup_result_valid = lookup_pending_q && !lookup_accounted_q;
    wire lookup_miss_start = lookup_result_valid && !lookup_hit;
    wire request_start_room = !response_valid_q && !cache_fill_pending_q &&
                              !lookup_pending_q;

    logic miss_pending_q;
    logic miss_cacheable_q;
    logic [INDEX_WIDTH-1:0] miss_index_q;
    logic [TAG_WIDTH-1:0] miss_tag_q;
    logic miss_invalidated_q;
    // 未命中 AR 使用独立寄存器驱动下游接口，命中判断不会延伸至全局 AXI 仲裁
    logic miss_ar_valid_q;
    logic [C_AXI_ADDR_WIDTH-1:0] miss_ar_addr_q;
    logic [2:0] miss_ar_prot_q;
    logic miss_issued_q;

    // AW 地址和 W 数据各自保存，使 AXI 合法的先后到达顺序不影响写事务
    logic [C_AXI_ADDR_WIDTH-1:0] aw_addr_q;
    logic [2:0] aw_prot_q;
    logic [C_AXI_DATA_WIDTH-1:0] w_data_q;
    logic [BYTE_LANES-1:0] w_strb_q;
    logic aw_info_valid_q;
    logic w_info_valid_q;
    logic aw_issued_q;
    logic w_issued_q;
    logic write_cache_checked_q;
    logic write_cache_update_allowed_q;
    wire aw_info_space = !aw_info_valid_q;
    wire w_info_space = !w_info_valid_q;
    logic write_commit_pending_q;
    logic write_commit_update_q;
    logic [INDEX_WIDTH-1:0] write_commit_index_q;
    logic [TAG_WIDTH-1:0] write_commit_tag_q;
    logic [C_AXI_DATA_WIDTH-1:0] write_commit_data_q;
    logic [BYTE_LANES-1:0] write_commit_strb_q;
    logic write_response_valid_q;
    logic [1:0] write_response_resp_q;
    wire read_busy = miss_pending_q || response_valid_q || lookup_pending_q ||
                     cache_fill_pending_q || write_commit_pending_q ||
                     write_response_valid_q;

    // AW/W 先进入本地寄存器，再独立发往下游。上游 READY 不再依赖下游
    // READY/BVALID，从物理上切断 LSU -> 互连 -> 存储器 -> LSU 的长组合路径。
    assign S_AXI_AWREADY = aw_info_space && !read_busy;
    assign S_AXI_WREADY  = w_info_space && !read_busy;
    wire aw_push = S_AXI_AWVALID && S_AXI_AWREADY;
    wire w_push = S_AXI_WVALID && S_AXI_WREADY;

    assign M_AXI_AWADDR  = aw_addr_q;
    assign M_AXI_AWPROT  = aw_prot_q;
    assign M_AXI_AWVALID = aw_info_valid_q && !aw_issued_q;
    assign M_AXI_WDATA   = w_data_q;
    assign M_AXI_WSTRB   = w_strb_q;
    assign M_AXI_WVALID  = w_info_valid_q && !w_issued_q;
    wire aw_issue = M_AXI_AWVALID && M_AXI_AWREADY;
    wire w_issue = M_AXI_WVALID && M_AXI_WREADY;
    // B 响应也以本地寄存器切断；下游 BVALID/BRESP 不直通 LSU。
    assign S_AXI_BRESP = write_response_resp_q;
    assign S_AXI_BVALID = write_response_valid_q;
    assign M_AXI_BREADY = !write_response_valid_q &&
                          aw_issued_q && w_issued_q;
    wire write_response = M_AXI_BVALID && M_AXI_BREADY;
    wire write_response_pop = S_AXI_BVALID && S_AXI_BREADY;

    // 未完成写入和输入写请求会阻止 AR，避免同一项被读填充和写入同时更新
    wire write_busy = aw_info_valid_q || w_info_valid_q ||
                      S_AXI_AWVALID || S_AXI_WVALID;
    wire request_can_start = !miss_pending_q && request_start_room && !write_busy;
    assign M_AXI_ARADDR  = miss_ar_addr_q;
    assign M_AXI_ARPROT  = miss_ar_prot_q;
    assign M_AXI_ARVALID = miss_ar_valid_q;
    // 命中与未命中均可在本地接收 AR；命中先查同步 BRAM，未命中随后访问下游。
    assign S_AXI_ARREADY = request_can_start;
    wire read_accept = S_AXI_ARVALID && S_AXI_ARREADY;
    wire cache_lookup_start = read_accept && request_cacheable &&
                              cache_operational;
    wire bypass_accept = read_accept && !request_cacheable;
    wire miss_issue = miss_ar_valid_q && M_AXI_ARREADY;

    assign M_AXI_RREADY = miss_pending_q && miss_issued_q && response_room;
    wire miss_response = M_AXI_RVALID && M_AXI_RREADY;
    wire cache_fill_response = miss_response && miss_cacheable_q &&
                               (M_AXI_RRESP == 2'b00);
    wire cache_fill = cache_fill_pending_q && !cache_fill_invalidated_q &&
                      cache_operational;

    wire [C_AXI_DATA_WIDTH-1:0] cache_read_data;
    wire lookup_hit_capture = lookup_result_valid && lookup_hit &&
                              response_room;
    wire [C_AXI_ADDR_WIDTH-1:0] write_addr = aw_addr_q;
    wire write_cacheable =
        write_addr[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
        CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH];
    wire [INDEX_WIDTH-1:0] write_index =
        write_addr[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
    wire [TAG_WIDTH-1:0] write_tag =
        write_addr[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];
    // 只保留一个最近行记录，用于 store-after-load 的部分写。
    // 未知行的部分写使标签失效，整字写则可直接建立新行。
    logic recent_line_valid_q;
    logic [INDEX_WIDTH-1:0] recent_line_index_q;
    logic [TAG_WIDTH-1:0] recent_line_tag_q;
    wire write_recent_line_match = recent_line_valid_q &&
        (recent_line_index_q == write_index) &&
        (recent_line_tag_q == write_tag);
    wire write_cache_check = aw_info_valid_q && w_info_valid_q &&
                             !write_cache_checked_q;
    // B 响应先进入 write_commit_* 寄存器，下一拍才写 BRAM。
    // 响应选择和互连控制不再进入 BRAM 的建立时间路径。
    wire write_commit = write_commit_pending_q && cache_operational;
    wire tag_write = cache_fill || write_commit;
    wire [INDEX_WIDTH-1:0] tag_write_index =
        cache_fill ? cache_fill_index_q : write_commit_index_q;
    wire [TAG_WIDTH-1:0] tag_write_tag =
        cache_fill ? cache_fill_tag_q : write_commit_tag_q;
    wire tag_write_valid = cache_fill || write_commit_update_q;
    wire data_write = cache_fill || (write_commit && write_commit_update_q);
    wire [INDEX_WIDTH-1:0] data_write_index =
        cache_fill ? cache_fill_index_q : write_commit_index_q;
    wire [C_AXI_DATA_WIDTH-1:0] data_write_data =
        cache_fill ? cache_fill_data_q : write_commit_data_q;
    wire [BYTE_LANES-1:0] data_write_strb =
        cache_fill ? {BYTE_LANES{1'b1}} : write_commit_strb_q;

    axi_lite_cache_rw_tag_valid_ram #(
        .SET_COUNT(CACHE_ENTRIES),
        .TAG_WIDTH(TAG_WIDTH),
        .INDEX_WIDTH(INDEX_WIDTH)
    ) u_tag_valid_ram (
        .clk(clk),
        .read_enable_i(cache_lookup_start),
        .read_bram_index_i(request_index),
        .read_bram_tag_o(cache_read_bram_tag),
        .read_bram_valid_o(cache_read_bram_valid),
        .clear_enable_i(tag_clear_active_q),
        .clear_index_i(tag_clear_index_q),
        .write_enable_i(tag_write),
        .write_index_i(tag_write_index),
        .write_tag_i(tag_write_tag),
        .write_valid_i(tag_write_valid)
    );

    axi_lite_cache_rw_ram #(
        .SET_COUNT(CACHE_ENTRIES),
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .INDEX_WIDTH(INDEX_WIDTH)
    ) u_data_ram (
        .clk(clk),
        .read_enable_i(cache_lookup_start),
        .read_index_i(request_index),
        .read_data_o(cache_read_data),
        .write_enable_i(data_write),
        .write_index_i(data_write_index),
        .write_data_i(data_write_data),
        .write_strb_i(data_write_strb)
    );

    assign S_AXI_RDATA = response_data_q;
    assign S_AXI_RRESP = response_resp_q;
    assign S_AXI_RVALID = response_valid_q;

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
            end else if (lookup_hit_capture) begin
                response_valid_q <= 1'b1;
                response_data_q <= cache_read_data;
                response_resp_q <= 2'b00;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            write_response_valid_q <= 1'b0;
            write_response_resp_q <= 2'b00;
        end else begin
            if (write_response_pop) begin
                write_response_valid_q <= 1'b0;
            end
            if (write_response) begin
                write_response_valid_q <= 1'b1;
                write_response_resp_q <= M_AXI_BRESP;
            end
        end
    end

    // Pipeline a successful refill before writing the BRAMs. The response
    // remains available to the requester immediately; only cache visibility
    // is delayed by one internal edge.
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cache_fill_pending_q <= 1'b0;
            cache_fill_invalidated_q <= 1'b0;
            cache_fill_index_q <= '0;
            cache_fill_tag_q <= '0;
            cache_fill_data_q <= '0;
        end else if (cache_fill_response) begin
            cache_fill_pending_q <= 1'b1;
            cache_fill_invalidated_q <= miss_invalidated_q || invalidate_i ||
                                        !cache_operational;
            cache_fill_index_q <= miss_index_q;
            cache_fill_tag_q <= miss_tag_q;
            cache_fill_data_q <= M_AXI_RDATA;
        end else if (cache_fill_pending_q) begin
            cache_fill_pending_q <= 1'b0;
            cache_fill_invalidated_q <= 1'b0;
        end
    end

    // 将成功写响应及待更新的缓存行先寄存，BRAM 写端只看
    // 本地寄存器。错误响应保留原缓存行，不会建立错误数据。
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            write_commit_pending_q <= 1'b0;
            write_commit_update_q <= 1'b0;
            write_commit_index_q <= '0;
            write_commit_tag_q <= '0;
            write_commit_data_q <= '0;
            write_commit_strb_q <= '0;
        end else begin
            if (write_commit_pending_q) begin
                write_commit_pending_q <= 1'b0;
            end
            if (write_response && (M_AXI_BRESP == 2'b00) &&
                write_cacheable && cache_operational) begin
                write_commit_pending_q <= 1'b1;
                write_commit_update_q <= write_cache_update_allowed_q;
                write_commit_index_q <= write_index;
                write_commit_tag_q <= write_tag;
                write_commit_data_q <= w_data_q;
                write_commit_strb_q <= w_strb_q;
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            recent_line_valid_q <= 1'b0;
            recent_line_index_q <= '0;
            recent_line_tag_q <= '0;
        end else if (!cache_operational) begin
            recent_line_valid_q <= 1'b0;
        end else if (cache_fill) begin
            recent_line_valid_q <= 1'b1;
            recent_line_index_q <= cache_fill_index_q;
            recent_line_tag_q <= cache_fill_tag_q;
        end else if (write_commit) begin
            if (write_commit_update_q) begin
                recent_line_valid_q <= 1'b1;
                recent_line_index_q <= write_commit_index_q;
                recent_line_tag_q <= write_commit_tag_q;
            end else if (recent_line_index_q == write_commit_index_q) begin
                recent_line_valid_q <= 1'b0;
            end
        end
    end

    // 保存同步查找的请求上下文。命中数据在查找结果沿进入
    // 本地响应槽；未命中同样在该沿产生下游 AR。因此 tag 比较
    // 只到 DCache 内部寄存器为止。
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lookup_pending_q <= 1'b0;
            lookup_accounted_q <= 1'b0;
            lookup_invalidated_q <= 1'b0;
            lookup_index_q <= '0;
            lookup_tag_q <= '0;
            lookup_addr_q <= '0;
            lookup_prot_q <= '0;
        end else begin
            if (lookup_pending_q && invalidate_i) begin
                lookup_invalidated_q <= 1'b1;
            end

            if (cache_lookup_start) begin
                lookup_pending_q <= 1'b1;
                lookup_accounted_q <= 1'b0;
                lookup_invalidated_q <= 1'b0;
                lookup_index_q <= request_index;
                lookup_tag_q <= request_tag;
                lookup_addr_q <= S_AXI_ARADDR;
                lookup_prot_q <= S_AXI_ARPROT;
            end else if (lookup_miss_start || lookup_hit_capture) begin
                lookup_pending_q <= 1'b0;
                lookup_accounted_q <= 1'b1;
            end else if (lookup_pending_q) begin
                lookup_accounted_q <= 1'b1;
            end
        end
    end

    // 未命中记录把返回数据与本地接收 AR 时的标签和组号重新对应，失效后的旧返回不会重新填充
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            miss_pending_q <= 1'b0;
            miss_cacheable_q <= 1'b0;
            miss_index_q <= '0;
            miss_tag_q <= '0;
            miss_invalidated_q <= 1'b0;
            miss_ar_valid_q <= 1'b0;
            miss_ar_addr_q <= '0;
            miss_ar_prot_q <= '0;
            miss_issued_q <= 1'b0;
        end else begin
            if (bypass_accept || lookup_miss_start) begin
                miss_pending_q <= 1'b1;
                miss_cacheable_q <= bypass_accept ?
                                    1'b0 :
                                    (!lookup_invalidated_q && cache_operational);
                miss_index_q <= bypass_accept ? request_index : lookup_index_q;
                miss_tag_q <= bypass_accept ? request_tag : lookup_tag_q;
                miss_invalidated_q <= bypass_accept ? invalidate_i :
                                      (lookup_invalidated_q || invalidate_i ||
                                       !cache_operational);
                miss_ar_valid_q <= 1'b1;
                miss_ar_addr_q <= bypass_accept ? S_AXI_ARADDR : lookup_addr_q;
                miss_ar_prot_q <= bypass_accept ? S_AXI_ARPROT : lookup_prot_q;
                miss_issued_q <= 1'b0;
            end else begin
                if (miss_issue) begin
                    miss_ar_valid_q <= 1'b0;
                    miss_issued_q <= 1'b1;
                end
                if (miss_response) begin
                    miss_pending_q <= 1'b0;
                    miss_issued_q <= 1'b0;
                    miss_invalidated_q <= 1'b0;
                end else if (invalidate_i && miss_pending_q) begin
                    miss_invalidated_q <= 1'b1;
                end
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_info_valid_q <= 1'b0;
            w_info_valid_q <= 1'b0;
            aw_issued_q <= 1'b0;
            w_issued_q <= 1'b0;
            write_cache_checked_q <= 1'b0;
            write_cache_update_allowed_q <= 1'b0;
            aw_addr_q <= '0;
            aw_prot_q <= '0;
            w_data_q <= '0;
            w_strb_q <= '0;
        end else begin
            if (write_response) begin
                aw_info_valid_q <= 1'b0;
                w_info_valid_q <= 1'b0;
                aw_issued_q <= 1'b0;
                w_issued_q <= 1'b0;
                write_cache_checked_q <= 1'b0;
                write_cache_update_allowed_q <= 1'b0;
            end else begin
                if (aw_issue) begin
                    aw_issued_q <= 1'b1;
                end
                if (w_issue) begin
                    w_issued_q <= 1'b1;
                end
                if (write_cache_check) begin
                    write_cache_checked_q <= 1'b1;
                    write_cache_update_allowed_q <=
                        (&w_strb_q) || write_recent_line_match;
                end
            end
            if (aw_push) begin
                aw_info_valid_q <= 1'b1;
                aw_addr_q <= S_AXI_AWADDR;
                aw_prot_q <= S_AXI_AWPROT;
            end
            if (w_push) begin
                w_info_valid_q <= 1'b1;
                w_data_q <= S_AXI_WDATA;
                w_strb_q <= S_AXI_WSTRB;
            end
        end
    end

`ifdef ALKAID_CACHE_STATS
    // 仿真计数仅记录可缓存读请求，用于核对实际程序的 DCache 命中率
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
        end else begin
            if (cache_lookup_start) begin
                cache_stats_request_count <= cache_stats_request_count + 1;
            end
            if (lookup_result_valid) begin
                if (lookup_hit) begin
                    cache_stats_hit_count <= cache_stats_hit_count + 1;
                end else begin
                    cache_stats_miss_count <= cache_stats_miss_count + 1;
                end
            end
            if (bypass_accept) begin
                cache_stats_bypass_count <= cache_stats_bypass_count + 1;
            end
        end
    end

    final begin
        $display("CACHE_RW_STATS: entries=%0d requests=%0d hits=%0d miss=%0d bypass=%0d",
                 CACHE_ENTRIES, cache_stats_request_count,
                 cache_stats_hit_count, cache_stats_miss_count,
                 cache_stats_bypass_count);
    end
`endif

`ifndef SYNTHESIS
    initial begin
        if (C_AXI_DATA_WIDTH < 8 ||
            (C_AXI_DATA_WIDTH & (C_AXI_DATA_WIDTH - 1)) != 0 ||
            CACHE_ENTRIES < 2 ||
            ((CACHE_ENTRIES & (CACHE_ENTRIES - 1)) != 0) ||
            CACHE_ENTRIES > 1024 ||
            CACHE_ADDR_WIDTH >= C_AXI_ADDR_WIDTH || TAG_WIDTH < 1) begin
            $fatal(1, "Unsupported read-write cache geometry");
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (!(write_response && (!aw_issued_q || !w_issued_q)));
            assert (!(miss_response && (!miss_pending_q || !miss_issued_q)));
            assert (!(miss_issued_q && !miss_pending_q));
            assert (!(read_accept && write_busy));
        end
    end
`endif
endmodule
