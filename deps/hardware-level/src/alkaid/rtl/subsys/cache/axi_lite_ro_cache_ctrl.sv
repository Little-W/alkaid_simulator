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

`default_nettype none

// =============================================================================
// 模块名称：axi_lite_ro_cache_ctrl
// 模块功能与架构说明：
//   ICache（只读 AXI-Lite 缓存）核心控制器，负责：
//   1. 输入 Skid 缓存（request_q）：解耦上游 S_AXI_AR 握手与内部探测流水；
//   2. 1 周期热命中流水（probe_*_q）：AR 接受当拍通过组合读 Tag RAM 比较标签并锁存
//      probe_tag_match_q / probe_read_valids_q，同时发起数据 BRAM 同步读；下一拍与
//      BRAM 读出数据配对，队首命中直接旁路交付 S_AXI_R，非队首或 R 反压时写入响应队列；
//   3. 未命中在途队列（u_miss_fifo）与顺序响应队列（u_response_fifo）：支持多笔未命中
//      连续发射与命中/未命中乱序完成、严格按请求顺序返回；
//   4. 失效扫描三段式状态机（inv_state_q）：复位或收到 invalidate_i 时逐组清零 Tag
//      有效位，并保持 1 拍保护周期（INV_CLEAR_GUARD）以消除残留读探测；
//   5. 1 路 / 2 路 generate 隔离：1 路直接映射模式完全移除 LRU 存储与路选择开销，
//      2 路组相联模式采用“无效路优先 + 1-bit 真 LRU”替换策略。
// =============================================================================
module axi_lite_ro_cache_ctrl #(
    parameter int CACHE_WAYS                               = 1,   // 相联路数（支持 1 或 2）
    parameter int CACHE_ENTRIES                            = 64,  // 总缓存行数（所有路合计，2 的幂）
    parameter int OUTSTANDING_DEPTH                        = 2,   // 读未命中与响应队列深度（1~4）
    parameter int C_AXI_DATA_WIDTH                         = 32,  // AXI 数据字宽（32 或 64 位）
    parameter int C_AXI_ADDR_WIDTH                         = 32,  // AXI 地址位宽
    parameter int CACHE_ADDR_WIDTH                         = 18,  // 可缓存地址窗口有效位宽
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = '0   // 可缓存地址区间基地址
) (
    input  logic clk,          // 系统时钟
    input  logic rst_n,        // 低有效异步复位
    input  logic invalidate_i, // 全表失效脉冲（例如 M1 写入 IMEM/ITCM 时拉高）

    // 上游从端 AXI-Lite 读通道（连接 IFU / 主设备）
    input  logic [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,  // 上游读地址
    input  logic [2:0]                  S_AXI_ARPROT,  // 上游读保护属性
    input  logic                        S_AXI_ARVALID, // 上游读地址有效
    output logic                        S_AXI_ARREADY, // 上游读地址就绪
    output logic [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,   // 上游读返回数据
    output logic [1:0]                  S_AXI_RRESP,   // 上游读返回响应码
    output logic                        S_AXI_RVALID,  // 上游读返回有效
    input  logic                        S_AXI_RREADY,  // 上游读返回就绪

    // 下游主端 AXI-Lite 读通道（连接互连 / IMEM）
    output logic [C_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,  // 下游未命中/旁路读地址
    output logic [2:0]                  M_AXI_ARPROT,  // 下游读保护属性
    output logic                        M_AXI_ARVALID, // 下游读地址有效
    input  logic                        M_AXI_ARREADY, // 下游读地址就绪
    input  logic [C_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,   // 下游读返回数据
    input  logic [1:0]                  M_AXI_RRESP,   // 下游读返回响应码
    input  logic                        M_AXI_RVALID,  // 下游读返回有效
    output logic                        M_AXI_RREADY,  // 下游读返回就绪

    // 外部数据 BRAM 与标签 LUTRAM 控制接口
    output logic cache_read_enable_o, // 读阵列使能（常开以缩短关键路径）
    output logic [$clog2(CACHE_ENTRIES/CACHE_WAYS)-1:0] cache_read_index_o, // 读阵列组索引
    input  logic [CACHE_WAYS*C_AXI_DATA_WIDTH-1:0] cache_read_data_i, // 各路数据 BRAM 同步读出值
    input  logic [CACHE_WAYS*(CACHE_ADDR_WIDTH-$clog2(C_AXI_DATA_WIDTH/8)-$clog2(CACHE_ENTRIES/CACHE_WAYS))-1:0] cache_read_tags_i, // 各路标签组合读出值
    input  logic [CACHE_WAYS-1:0] cache_read_valids_i, // 各路有效位组合读出值
    output logic tag_clear_enable_o, // 失效逐组清零使能
    output logic [$clog2(CACHE_ENTRIES/CACHE_WAYS)-1:0] tag_clear_index_o, // 失效清零组索引
    output logic cache_fill_enable_o, // 读未命中回填写使能（同时写 Tag 与 Data）
    output logic [$clog2(CACHE_ENTRIES/CACHE_WAYS)-1:0] cache_fill_index_o, // 回填组索引
    output logic [(CACHE_ADDR_WIDTH-$clog2(C_AXI_DATA_WIDTH/8)-$clog2(CACHE_ENTRIES/CACHE_WAYS))-1:0] cache_fill_tag_o, // 回填标签
    output logic [((CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1)-1:0] cache_fill_way_o // 回填目标路编号
);
    // -------------------------------------------------------------------------
    // 局部几何参数
    // -------------------------------------------------------------------------
    localparam int BYTE_LANES           = C_AXI_DATA_WIDTH / 8;
    localparam int BYTE_BITS            = $clog2(BYTE_LANES);
    localparam int SET_COUNT            = CACHE_ENTRIES / CACHE_WAYS;
    localparam int INDEX_WIDTH          = $clog2(SET_COUNT);
    localparam int TAG_WIDTH            = CACHE_ADDR_WIDTH - BYTE_BITS - INDEX_WIDTH;
    localparam int WAY_INDEX_WIDTH      = (CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1;
    localparam int RESPONSE_INDEX_WIDTH = (OUTSTANDING_DEPTH > 1) ? $clog2(OUTSTANDING_DEPTH) : 1;
    localparam int AR_WIDTH             = C_AXI_ADDR_WIDTH + 3;

    // -------------------------------------------------------------------------
    // 失效扫描三段式 FSM 状态定义
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        INV_CLEAR_ACTIVE = 2'd0, // 正在逐组清零所有路的标签有效位
        INV_CLEAR_GUARD  = 2'd1, // 清零后 1 拍保护期，排除残留探测结果
        INV_READY        = 2'd2  // 缓存就绪，允许命中与回填
    } inv_state_t;

    inv_state_t             inv_state_q;
    inv_state_t             inv_state_nxt;
    logic [INDEX_WIDTH-1:0] tag_clear_index_q;
    logic                   tag_clear_active;
    logic                   cache_operational;

    // -------------------------------------------------------------------------
    // 输入 Skid 缓冲与地址字段拆分
    // -------------------------------------------------------------------------
    logic [AR_WIDTH-1:0]         request_in;
    logic [AR_WIDTH-1:0]         request_q;       // AR Skid 打拍寄存器
    logic                        request_valid_q; // Skid 缓冲有效标志
    logic                        request_valid;
    logic [AR_WIDTH-1:0]         request_head;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [C_AXI_ADDR_WIDTH-1:0] request_addr;    // 低 BYTE_BITS 位为行内字节偏移，不参与索引/标签
    /* verilator lint_on UNUSEDSIGNAL */
    logic                        request_cacheable;
    logic [INDEX_WIDTH-1:0]      request_index;
    logic [TAG_WIDTH-1:0]        request_tag;
    logic                        request_push;
    logic                        request_accept;
    logic                        request_pop;

    // -------------------------------------------------------------------------
    // 探测流水级打拍寄存器（AR 接受后寄存 1 拍，与同步数据 BRAM 输出对齐）
    // -------------------------------------------------------------------------
    logic                            probe_pending_q;
    logic [AR_WIDTH-1:0]             probe_ar_q;
`ifdef ALKAID_CACHE_STATS
    logic                            probe_addr_cacheable_q;
`endif
    logic                            probe_fill_allowed_q;
    logic [INDEX_WIDTH-1:0]          probe_index_q;
    logic [TAG_WIDTH-1:0]            probe_tag_q;
    logic [RESPONSE_INDEX_WIDTH-1:0] probe_response_index_q;
    logic                            probe_response_is_head_q;
    logic [CACHE_WAYS-1:0]           probe_tag_match_q;
    logic [CACHE_WAYS-1:0]           probe_read_valids_q;

    // 探测级命中判断与替换路选择输出
    logic                        probe_hit;
    logic [WAY_INDEX_WIDTH-1:0]  probe_fill_way;
    logic [C_AXI_DATA_WIDTH-1:0] probe_hit_data;

    // -------------------------------------------------------------------------
    // 未命中 FIFO 与顺序响应 FIFO 互连信号
    // -------------------------------------------------------------------------
    /* verilator lint_off UNUSEDSIGNAL */
    logic                            miss_fifo_empty;
    logic [AR_WIDTH-1:0]             unused_miss_head_ar;
    /* verilator lint_on UNUSEDSIGNAL */
    logic                            miss_fifo_enqueue_ready;
    logic                            miss_fifo_response_valid;
    logic                            miss_head_cacheable;
    logic [INDEX_WIDTH-1:0]          miss_head_index;
    logic [TAG_WIDTH-1:0]            miss_head_tag;
    logic [WAY_INDEX_WIDTH-1:0]      miss_head_way;
    logic                            miss_head_invalidated;
    logic [RESPONSE_INDEX_WIDTH-1:0] miss_head_response_index;
    logic                            miss_response;

    logic                            response_allocate_ready;
    logic [RESPONSE_INDEX_WIDTH-1:0] response_allocate_index;
    logic                            response_allocate_is_head;
    logic                            response_head_valid;
    logic                            response_head_allocated;
    logic [RESPONSE_INDEX_WIDTH-1:0] response_head_index;
    logic [C_AXI_DATA_WIDTH-1:0]     response_head_data;
    logic [1:0]                      response_head_resp;

    // 命中延迟写回寄存器：当命中与未命中同拍竞争响应队列写口时，未命中优先，命中暂存 1 拍
    logic                            hit_deferred_valid_q;
    logic [RESPONSE_INDEX_WIDTH-1:0] hit_deferred_index_q;
    logic [C_AXI_DATA_WIDTH-1:0]     hit_deferred_data_q;

    // 控制与旁路交付握手信号
    logic                            miss_start;
    logic                            probe_complete;
    logic                            probe_ready;
    logic                            hit_direct_valid;
    logic                            miss_direct_valid;
    logic                            response_pop;
    logic                            hit_direct_pop;
    logic                            miss_direct_pop;
    logic                            hit_capture;
    logic                            miss_response_capture;
    logic                            hit_collision;
    logic                            hit_deferred_write;
    logic                            hit_current_write;
    logic                            response_hit_write_valid;
    logic [RESPONSE_INDEX_WIDTH-1:0] response_hit_write_index;
    logic [C_AXI_DATA_WIDTH-1:0]     response_hit_write_data;

    // -------------------------------------------------------------------------
    // 输入 Skid 缓冲与地址解码
    // -------------------------------------------------------------------------
    assign request_in        = {S_AXI_ARADDR, S_AXI_ARPROT};
    assign request_valid     = request_valid_q || S_AXI_ARVALID;
    assign request_head      = request_valid_q ? request_q : request_in;
    assign request_addr      = request_head[AR_WIDTH-1:3];
    assign request_cacheable = (request_addr[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);
    assign request_index     = request_addr[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
    assign request_tag       = request_addr[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];
    assign S_AXI_ARREADY     = !request_valid_q;
    assign request_push      = S_AXI_ARVALID && S_AXI_ARREADY;

    // -------------------------------------------------------------------------
    // 失效扫描三段式 FSM
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            inv_state_q       <= INV_CLEAR_ACTIVE;
            tag_clear_index_q <= '0;
        end else begin
            inv_state_q <= inv_state_nxt;
            if (invalidate_i) begin
                tag_clear_index_q <= '0;
            end else if (inv_state_q == INV_CLEAR_ACTIVE) begin
                if (&tag_clear_index_q) begin
                    tag_clear_index_q <= '0;
                end else begin
                    tag_clear_index_q <= tag_clear_index_q + INDEX_WIDTH'(1);
                end
            end
        end
    end

    always_comb begin
        inv_state_nxt = inv_state_q;
        if (invalidate_i) begin
            inv_state_nxt = INV_CLEAR_ACTIVE;
        end else begin
            case (inv_state_q)
                INV_CLEAR_ACTIVE: begin
                    if (&tag_clear_index_q) begin
                        inv_state_nxt = INV_CLEAR_GUARD;
                    end
                end
                INV_CLEAR_GUARD: begin
                    inv_state_nxt = INV_READY;
                end
                INV_READY: begin
                    inv_state_nxt = INV_READY;
                end
                default: begin
                    inv_state_nxt = INV_CLEAR_ACTIVE;
                end
            endcase
        end
    end

    assign tag_clear_active   = (inv_state_q == INV_CLEAR_ACTIVE);
    assign cache_operational  = (inv_state_q == INV_READY) && !invalidate_i;
    assign tag_clear_enable_o = tag_clear_active;
    assign tag_clear_index_o  = tag_clear_index_q;

    // -------------------------------------------------------------------------
    // 1 路 / 2 路命中选择与替换策略隔离（generate）
    // -------------------------------------------------------------------------
    generate
        if (CACHE_WAYS == 2) begin : g_way2_lru
            // 2 路组相联：每组 1 bit 记录下一次优先替换路（真 LRU）
            logic                       replacement_way_mem_q [0:SET_COUNT-1];
            logic                       probe_replacement_way_q;
            logic                       way0_hit;
            logic                       way1_hit;
            logic [WAY_INDEX_WIDTH-1:0] probe_hit_way;
            logic                       replacement_write;
            logic [INDEX_WIDTH-1:0]     replacement_write_index;
            logic [WAY_INDEX_WIDTH-1:0] replacement_access_way;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    probe_replacement_way_q <= 1'b0;
                end else if (request_accept) begin
                    probe_replacement_way_q <= replacement_way_mem_q[request_index];
                end
            end

            assign way0_hit      = probe_fill_allowed_q && probe_read_valids_q[0] && probe_tag_match_q[0];
            assign way1_hit      = probe_fill_allowed_q && probe_read_valids_q[1] && probe_tag_match_q[1];
            assign probe_hit     = way0_hit || way1_hit;
            assign probe_hit_way = way1_hit ? 1'b1 : 1'b0;
            assign probe_hit_data = way1_hit ?
                cache_read_data_i[C_AXI_DATA_WIDTH +: C_AXI_DATA_WIDTH] :
                cache_read_data_i[0 +: C_AXI_DATA_WIDTH];

            // 替换路选择：优先填充无效路（路 0 -> 路 1），两路均有效时选用 LRU 路
            always_comb begin
                if (!probe_read_valids_q[0]) begin
                    probe_fill_way = 1'b0;
                end else if (!probe_read_valids_q[1]) begin
                    probe_fill_way = 1'b1;
                end else begin
                    probe_fill_way = probe_replacement_way_q;
                end
            end

            // 命中或回填时翻转该组 LRU 指向另一路（回填优先于命中）
            assign replacement_write       = (probe_pending_q && probe_hit) || cache_fill_enable_o;
            assign replacement_write_index = cache_fill_enable_o ? miss_head_index : probe_index_q;
            assign replacement_access_way  = cache_fill_enable_o ? miss_head_way   : probe_hit_way;

            always_ff @(posedge clk) begin
                if (replacement_write) begin
                    replacement_way_mem_q[replacement_write_index] <=
                        replacement_access_way[0] ^ 1'b1;
                end
            end
        end else begin : g_way1_direct
            // 1 路直接映射：零 LRU 存储与路多路器开销
            assign probe_hit      = probe_fill_allowed_q && probe_read_valids_q[0] && probe_tag_match_q[0];
            assign probe_fill_way = '0;
            assign probe_hit_data = cache_read_data_i[0 +: C_AXI_DATA_WIDTH];
        end
    endgenerate

    // -------------------------------------------------------------------------
    // 探测推进与请求受理条件
    // -------------------------------------------------------------------------
    assign miss_start     = probe_pending_q && !probe_hit && miss_fifo_enqueue_ready;
    assign probe_complete = probe_pending_q && (probe_hit || miss_fifo_enqueue_ready);
    assign probe_ready    = !probe_pending_q || probe_complete;
    assign request_accept = request_valid && probe_ready &&
                            response_allocate_ready && !hit_deferred_valid_q;
    assign request_pop    = request_accept;

    // -------------------------------------------------------------------------
    // 未命中在途环形队列实例化
    // -------------------------------------------------------------------------
    axi_lite_cache_outstanding_fifo #(
        .DEPTH                (OUTSTANDING_DEPTH),
        .AR_WIDTH             (AR_WIDTH),
        .INDEX_WIDTH          (INDEX_WIDTH),
        .TAG_WIDTH            (TAG_WIDTH),
        .WAY_INDEX_WIDTH      (WAY_INDEX_WIDTH),
        .RESPONSE_INDEX_WIDTH (RESPONSE_INDEX_WIDTH)
    ) u_miss_fifo (
        .clk                      (clk),
        .rst_n                    (rst_n),
        .invalidate_i             (invalidate_i),
        .enqueue_valid_i          (miss_start),
        .enqueue_ready_o          (miss_fifo_enqueue_ready),
        .enqueue_ar_i             (probe_ar_q),
        .enqueue_cacheable_i      (probe_fill_allowed_q),
        .enqueue_index_i          (probe_index_q),
        .enqueue_tag_i            (probe_tag_q),
        .enqueue_way_i            (probe_fill_way),
        .enqueue_response_index_i (probe_response_index_q),
        .empty_o                  (miss_fifo_empty),
        .issue_ar_o               ({M_AXI_ARADDR, M_AXI_ARPROT}),
        .issue_valid_o            (M_AXI_ARVALID),
        .issue_ready_i            (M_AXI_ARREADY),
        .response_valid_o         (miss_fifo_response_valid),
        .response_pop_i           (miss_response),
        .response_ar_o            (unused_miss_head_ar),
        .response_cacheable_o     (miss_head_cacheable),
        .response_index_o         (miss_head_index),
        .response_tag_o           (miss_head_tag),
        .response_way_o           (miss_head_way),
        .response_invalidated_o   (miss_head_invalidated),
        .response_index_id_o      (miss_head_response_index)
    );

    // 仅当下游返回 OKAY、请求可缓存、未在途失效且缓存处于就绪态时才回填 RAM
    assign cache_fill_enable_o = miss_response && miss_head_cacheable &&
                                 !miss_head_invalidated && cache_operational &&
                                 (M_AXI_RRESP == 2'b00);
    assign cache_fill_index_o  = miss_head_index;
    assign cache_fill_tag_o    = miss_head_tag;
    assign cache_fill_way_o    = miss_head_way;

    // -------------------------------------------------------------------------
    // 队首直接旁路交付与顺序响应 FIFO 仲裁
    // -------------------------------------------------------------------------
    assign hit_direct_valid         = probe_pending_q && probe_hit &&
                                      !response_head_valid && probe_response_is_head_q;
    assign miss_direct_valid        = M_AXI_RVALID && miss_fifo_response_valid &&
                                      response_head_allocated && !response_head_valid &&
                                      (miss_head_response_index == response_head_index);
    assign response_pop             = S_AXI_RVALID && S_AXI_RREADY;
    assign hit_direct_pop           = hit_direct_valid && S_AXI_RREADY;
    assign miss_direct_pop          = miss_direct_valid && S_AXI_RREADY;
    assign hit_capture              = probe_pending_q && probe_hit && !hit_direct_pop;
    assign M_AXI_RREADY             = miss_fifo_response_valid;
    assign miss_response            = M_AXI_RVALID && M_AXI_RREADY;
    assign miss_response_capture    = miss_response && !miss_direct_pop;
    assign hit_collision            = hit_capture && miss_response_capture;
    assign hit_deferred_write       = hit_deferred_valid_q && !miss_response_capture;
    assign hit_current_write        = hit_capture && !miss_response_capture && !hit_deferred_valid_q;
    assign response_hit_write_valid = hit_deferred_write || hit_current_write;
    assign response_hit_write_index = hit_deferred_valid_q ? hit_deferred_index_q : probe_response_index_q;
    assign response_hit_write_data  = hit_deferred_valid_q ? hit_deferred_data_q  : probe_hit_data;

    axi_lite_cache_response_fifo #(
        .DEPTH       (OUTSTANDING_DEPTH),
        .DATA_WIDTH  (C_AXI_DATA_WIDTH),
        .INDEX_WIDTH (RESPONSE_INDEX_WIDTH)
    ) u_response_fifo (
        .clk                (clk),
        .rst_n              (rst_n),
        .allocate_valid_i   (request_accept),
        .allocate_ready_o   (response_allocate_ready),
        .allocate_index_o   (response_allocate_index),
        .allocate_is_head_o (response_allocate_is_head),
        .hit_write_valid_i  (response_hit_write_valid),
        .hit_write_index_i  (response_hit_write_index),
        .hit_write_data_i   (response_hit_write_data),
        .hit_write_resp_i   (2'b00),
        .miss_write_valid_i (miss_response_capture),
        .miss_write_index_i (miss_head_response_index),
        .miss_write_data_i  (M_AXI_RDATA),
        .miss_write_resp_i  (M_AXI_RRESP),
        .head_valid_o       (response_head_valid),
        .head_allocated_o   (response_head_allocated),
        .head_index_o       (response_head_index),
        .head_data_o        (response_head_data),
        .head_resp_o        (response_head_resp),
        .head_pop_i         (response_pop)
    );

    // RAM 读口与上游 R 通道输出多路选择（队列已就绪项 > 队首命中旁路 > 队首未命中旁路）
    assign cache_read_enable_o = 1'b1;
    assign cache_read_index_o  = request_index;
    assign S_AXI_RDATA         = response_head_valid ? response_head_data :
                                 hit_direct_valid    ? probe_hit_data     : M_AXI_RDATA;
    assign S_AXI_RRESP         = response_head_valid ? response_head_resp :
                                 miss_direct_valid   ? M_AXI_RRESP        : 2'b00;
    assign S_AXI_RVALID        = response_head_valid || hit_direct_valid || miss_direct_valid;

    // -------------------------------------------------------------------------
    // 命中延迟写回打拍寄存器更新
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            hit_deferred_valid_q <= 1'b0;
            hit_deferred_index_q <= '0;
            hit_deferred_data_q  <= '0;
        end else begin
            if (hit_deferred_write) begin
                hit_deferred_valid_q <= 1'b0;
            end
            if (hit_collision) begin
                hit_deferred_valid_q <= 1'b1;
                hit_deferred_index_q <= probe_response_index_q;
                hit_deferred_data_q  <= probe_hit_data;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 探测流水级打拍寄存器更新（AR 受理当拍锁存 Tag 比较结果与有效位）
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            probe_pending_q          <= 1'b0;
            probe_ar_q               <= '0;
`ifdef ALKAID_CACHE_STATS
            probe_addr_cacheable_q   <= 1'b0;
`endif
            probe_fill_allowed_q     <= 1'b0;
            probe_index_q            <= '0;
            probe_tag_q              <= '0;
            probe_response_index_q   <= '0;
            probe_response_is_head_q <= 1'b0;
            probe_tag_match_q        <= '0;
            probe_read_valids_q      <= '0;
        end else begin
            if (invalidate_i) begin
                probe_fill_allowed_q <= 1'b0;
            end

            case ({request_accept, probe_complete})
                2'b10:   probe_pending_q <= 1'b1;
                2'b01:   probe_pending_q <= 1'b0;
                default: ;
            endcase

            if (request_accept) begin
                probe_ar_q               <= request_head;
`ifdef ALKAID_CACHE_STATS
                probe_addr_cacheable_q   <= request_cacheable;
`endif
                probe_fill_allowed_q     <= request_cacheable && cache_operational;
                probe_index_q            <= request_index;
                probe_tag_q              <= request_tag;
                probe_response_index_q   <= response_allocate_index;
                probe_response_is_head_q <= response_allocate_is_head;
                for (int way = 0; way < CACHE_WAYS; way = way + 1) begin
                    probe_tag_match_q[way] <=
                        (cache_read_tags_i[way*TAG_WIDTH +: TAG_WIDTH] == request_tag);
                end
                probe_read_valids_q      <= cache_read_valids_i;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 输入 Skid 缓冲寄存器更新
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            request_q       <= '0;
            request_valid_q <= 1'b0;
        end else begin
            if (request_valid_q && request_pop) begin
                request_valid_q <= 1'b0;
            end else if (request_push && !request_pop) begin
                request_q       <= request_in;
                request_valid_q <= 1'b1;
            end
        end
    end

`ifdef ALKAID_CACHE_STATS
    longint unsigned             cache_stats_request_count;
    longint unsigned             cache_stats_hit_count;
    longint unsigned             cache_stats_miss_count;
    longint unsigned             cache_stats_bypass_count;
    longint unsigned             cache_stats_replacement_count;
    longint unsigned             cache_stats_seq1_miss_count;
    longint unsigned             cache_stats_chain_count;
    logic                        cache_stats_prev_miss_valid_q;
    logic [C_AXI_ADDR_WIDTH-1:0] cache_stats_prev_miss_addr_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cache_stats_request_count     <= '0;
            cache_stats_hit_count         <= '0;
            cache_stats_miss_count        <= '0;
            cache_stats_bypass_count      <= '0;
            cache_stats_replacement_count <= '0;
            cache_stats_seq1_miss_count   <= '0;
            cache_stats_chain_count       <= '0;
            cache_stats_prev_miss_valid_q <= 1'b0;
            cache_stats_prev_miss_addr_q  <= '0;
        end else if (probe_complete) begin
            if (probe_addr_cacheable_q) begin
                cache_stats_request_count <= cache_stats_request_count + 1;
                if (probe_hit) begin
                    cache_stats_hit_count <= cache_stats_hit_count + 1;
                end else begin
                    cache_stats_miss_count <= cache_stats_miss_count + 1;
                    if (&probe_read_valids_q) begin
                        cache_stats_replacement_count <= cache_stats_replacement_count + 1;
                    end
                    if (cache_stats_prev_miss_valid_q &&
                        (probe_ar_q[AR_WIDTH-1:3] ==
                         cache_stats_prev_miss_addr_q + C_AXI_ADDR_WIDTH'(BYTE_LANES))) begin
                        cache_stats_seq1_miss_count <= cache_stats_seq1_miss_count + 1;
                    end
                    cache_stats_prev_miss_valid_q <= 1'b1;
                    cache_stats_prev_miss_addr_q  <= probe_ar_q[AR_WIDTH-1:3];
                end
            end else begin
                cache_stats_bypass_count <= cache_stats_bypass_count + 1;
            end
            if (miss_start && !miss_fifo_empty) begin
                cache_stats_chain_count <= cache_stats_chain_count + 1;
            end
        end
    end

    final begin
        $display("CACHE_STATS: ways=%0d entries=%0d requests=%0d hits=%0d miss=%0d bypass=%0d replace=%0d seq1=%0d chain=%0d",
                 CACHE_WAYS, CACHE_ENTRIES,
                 cache_stats_request_count, cache_stats_hit_count,
                 cache_stats_miss_count, cache_stats_bypass_count,
                 cache_stats_replacement_count,
                 cache_stats_seq1_miss_count,
                 cache_stats_chain_count);
    end
`endif

`ifndef SYNTHESIS
    initial begin
        if (((CACHE_WAYS != 1) && (CACHE_WAYS != 2)) ||
            (C_AXI_DATA_WIDTH < 8) ||
            ((C_AXI_DATA_WIDTH & (C_AXI_DATA_WIDTH - 1)) != 0) ||
            (CACHE_ENTRIES < 2) ||
            ((CACHE_ENTRIES & (CACHE_ENTRIES - 1)) != 0) ||
            (CACHE_ENTRIES > 8192) ||
            (CACHE_ENTRIES < (2 * CACHE_WAYS)) ||
            ((CACHE_ENTRIES % CACHE_WAYS) != 0) ||
            (OUTSTANDING_DEPTH < 1) || (OUTSTANDING_DEPTH > 4) ||
            (CACHE_ADDR_WIDTH >= C_AXI_ADDR_WIDTH) || (TAG_WIDTH < 1)) begin
            $fatal(1, "Unsupported read-cache geometry");
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (!(miss_response && !miss_fifo_response_valid));
        end
    end
`endif
endmodule

`default_nettype wire
