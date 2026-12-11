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
// 模块名称：axi_lite_rw_cache_ctrl
// 模块功能与架构说明：
//   DCache（读写直写 AXI-Lite 缓存）核心控制器，采用写通（Write-Through）无脏位策略：
//   1. 读通路：输入环形请求队列（request_fifo_q）+ 1 周期热命中探测级（read_probe_*_q）
//      + 未命中在途队列（u_miss_fifo）+ 顺序响应队列（u_response_fifo），支持队首命中与
//      队首未命中直接旁路交付；
//   2. 写通通路：独立锁存 AW/W 通道并透传至下游，并发执行写地址 Tag 探测（write_probe_*），
//      仅在下游 B 通道返回 OKAY（2'b00）后提交本地缓存更新：
//      - 整字写（&WSTRB）：命中则覆盖，未命中则按无效路优先/LRU 分配；
//      - 部分字节写：仅命中时按 WSTRB 字节掩码更新，未命中不分配；
//      - 非 OKAY 响应：不修改本地缓存；
//   3. 写口仲裁：读回填（cache_fill_pending_q）优先级高于写提交（write_commit_pending_q），
//      并在同地址新写入到达时通过 aw_cache_fill_conflict 取消过期回填；
//   4. 可选单字下一行预取（ENABLE_PREFETCH）：通过 generate 彻底隔离，启用时作为低优先级
//      推测读在需求队列空闲时发射，不占用响应队列；
//   5. 1 路 / 2 路 generate 隔离与三段式失效扫描状态机（inv_state_q）。
// =============================================================================
module axi_lite_rw_cache_ctrl #(
    parameter int CACHE_WAYS                               = 1,    // 相联路数（1 或 2）
    parameter int CACHE_ENTRIES                            = 64,   // 总缓存行数（所有路合计，2 的幂）
    parameter int OUTSTANDING_DEPTH                        = 2,    // 读请求/未命中/响应队列深度（1~4）
    parameter bit ENABLE_PREFETCH                          = 1'b0, // 是否启用单字下一行推测预取
    parameter int C_AXI_DATA_WIDTH                         = 32,   // AXI 数据字宽（32 或 64 位）
    parameter int C_AXI_ADDR_WIDTH                         = 32,   // AXI 地址位宽
    parameter int CACHE_ADDR_WIDTH                         = 18,   // 可缓存地址窗口位宽
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = '0    // 可缓存地址基址
) (
    input  wire  clk,          // 系统时钟
    input  wire  rst_n,        // 低有效异步复位
    input  wire  invalidate_i, // 全表失效脉冲

    // 上游从端 AXI-Lite 读写通道（连接 LSU / 主设备）
    input  wire  [C_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,  // 上游写地址
    input  wire  [2:0]                      S_AXI_AWPROT,  // 上游写保护属性
    input  wire                             S_AXI_AWVALID, // 上游写地址有效
    output logic                            S_AXI_AWREADY, // 上游写地址就绪
    input  wire  [C_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,   // 上游写数据
    input  wire  [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,   // 上游字节写使能
    input  wire                             S_AXI_WVALID,  // 上游写数据有效
    output logic                            S_AXI_WREADY,  // 上游写数据就绪
    output logic [1:0]                      S_AXI_BRESP,   // 上游写响应码
    output logic                            S_AXI_BVALID,  // 上游写响应有效
    input  wire                             S_AXI_BREADY,  // 上游写响应就绪
    input  wire  [C_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,  // 上游读地址
    input  wire  [2:0]                      S_AXI_ARPROT,  // 上游读保护属性
    input  wire                             S_AXI_ARVALID, // 上游读地址有效
    output logic                            S_AXI_ARREADY, // 上游读地址就绪
    output logic [C_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,   // 上游读返回数据
    output logic [1:0]                      S_AXI_RRESP,   // 上游读返回响应码
    output logic                            S_AXI_RVALID,  // 上游读返回有效
    input  wire                             S_AXI_RREADY,  // 上游读返回就绪

    // 下游主端 AXI-Lite 读写通道（连接互连 / DMEM / 外设）
    output logic [C_AXI_ADDR_WIDTH-1:0]     M_AXI_AWADDR,  // 下游写地址
    output logic [2:0]                      M_AXI_AWPROT,  // 下游写保护属性
    output logic                            M_AXI_AWVALID, // 下游写地址有效
    input  wire                             M_AXI_AWREADY, // 下游写地址就绪
    output logic [C_AXI_DATA_WIDTH-1:0]     M_AXI_WDATA,   // 下游写数据
    output logic [(C_AXI_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,   // 下游字节写使能
    output logic                            M_AXI_WVALID,  // 下游写数据有效
    input  wire                             M_AXI_WREADY,  // 下游写数据就绪
    input  wire  [1:0]                      M_AXI_BRESP,   // 下游写响应码
    input  wire                             M_AXI_BVALID,  // 下游写响应有效
    output logic                            M_AXI_BREADY,  // 下游写响应就绪
    output logic [C_AXI_ADDR_WIDTH-1:0]     M_AXI_ARADDR,  // 下游读地址
    output logic [2:0]                      M_AXI_ARPROT,  // 下游读保护属性
    output logic                            M_AXI_ARVALID, // 下游读地址有效
    input  wire                             M_AXI_ARREADY, // 下游读地址就绪
    input  wire  [C_AXI_DATA_WIDTH-1:0]     M_AXI_RDATA,   // 下游读数据
    input  wire  [1:0]                      M_AXI_RRESP,   // 下游读响应码
    input  wire                             M_AXI_RVALID,  // 下游读响应有效
    output logic                            M_AXI_RREADY,  // 下游读响应就绪

    // 外部数据 BRAM 与双读口标签 LUTRAM 控制接口
    output logic cache_read_enable_o, // 读阵列使能
    output logic [$clog2(CACHE_ENTRIES/CACHE_WAYS)-1:0] cache_read_index_o, // 读阵列组索引
    input  wire  [CACHE_WAYS*C_AXI_DATA_WIDTH-1:0] cache_read_data_i, // 数据 BRAM 同步读出值
    input  wire  [CACHE_WAYS*(CACHE_ADDR_WIDTH-$clog2(C_AXI_DATA_WIDTH/8)-$clog2(CACHE_ENTRIES/CACHE_WAYS))-1:0] cache_read_tags_i, // 读端口 A 标签
    input  wire  [CACHE_WAYS-1:0] cache_read_valids_i, // 读端口 A 有效位
    output logic write_probe_enable_o, // 写探测读使能
    output logic [$clog2(CACHE_ENTRIES/CACHE_WAYS)-1:0] write_probe_index_o, // 写探测组索引
    input  wire  [CACHE_WAYS*(CACHE_ADDR_WIDTH-$clog2(C_AXI_DATA_WIDTH/8)-$clog2(CACHE_ENTRIES/CACHE_WAYS))-1:0] write_probe_tags_i, // 读端口 B 写探测标签
    input  wire  [CACHE_WAYS-1:0] write_probe_valids_i, // 读端口 B 写探测有效位
    output logic tag_clear_enable_o, // 失效逐组清零使能
    output logic [$clog2(CACHE_ENTRIES/CACHE_WAYS)-1:0] tag_clear_index_o, // 失效清零组索引
    output logic tag_write_enable_o, // 标签写使能（读回填或写提交）
    output logic [$clog2(CACHE_ENTRIES/CACHE_WAYS)-1:0] tag_write_index_o, // 标签写组索引
    output logic [(CACHE_ADDR_WIDTH-$clog2(C_AXI_DATA_WIDTH/8)-$clog2(CACHE_ENTRIES/CACHE_WAYS))-1:0] tag_write_tag_o, // 标签写入值
    output logic [((CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1)-1:0] tag_write_way_o, // 标签写目标路
    output logic data_write_enable_o, // 数据 BRAM 写使能
    output logic [$clog2(CACHE_ENTRIES/CACHE_WAYS)-1:0] data_write_index_o, // 数据 BRAM 写组索引
    output logic [((CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1)-1:0] data_write_way_o, // 数据 BRAM 写目标路
    output logic [C_AXI_DATA_WIDTH-1:0] data_write_data_o, // 数据 BRAM 写入数据
    output logic [(C_AXI_DATA_WIDTH/8)-1:0] data_write_strb_o // 数据 BRAM 字节写使能
);
    // -------------------------------------------------------------------------
    // 局部几何参数
    // -------------------------------------------------------------------------
    localparam int BYTE_LANES           = C_AXI_DATA_WIDTH / 8;
    localparam int BYTE_BITS            = $clog2(BYTE_LANES);
    localparam int SET_COUNT            = CACHE_ENTRIES / CACHE_WAYS;
    localparam int INDEX_WIDTH          = $clog2(SET_COUNT);
    localparam int TAG_WIDTH            = CACHE_ADDR_WIDTH - BYTE_BITS - INDEX_WIDTH;
    localparam int AR_WIDTH             = C_AXI_ADDR_WIDTH + 3;
    localparam int REQUEST_PTR_WIDTH    = (OUTSTANDING_DEPTH > 1) ? $clog2(OUTSTANDING_DEPTH) : 1;
    localparam int REQUEST_COUNT_WIDTH  = $clog2(OUTSTANDING_DEPTH + 1);
    localparam int WAY_INDEX_WIDTH      = (CACHE_WAYS > 1) ? $clog2(CACHE_WAYS) : 1;
    localparam int RESPONSE_INDEX_WIDTH = (OUTSTANDING_DEPTH > 1) ? $clog2(OUTSTANDING_DEPTH) : 1;

    // -------------------------------------------------------------------------
    // 失效扫描三段式 FSM 状态定义
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        INV_CLEAR_ACTIVE = 2'd0, // 正在逐组清零所有路的标签有效位
        INV_CLEAR_GUARD  = 2'd1, // 清零后 1 拍保护期，消除残留探测
        INV_READY        = 2'd2  // 缓存正常工作状态
    } inv_state_t;

    inv_state_t             inv_state_q;
    inv_state_t             inv_state_nxt;
    logic [INDEX_WIDTH-1:0] tag_clear_index_q;
    logic                   tag_clear_active;
    logic                   cache_operational;

    // -------------------------------------------------------------------------
    // 读请求输入环形队列与地址字段拆分
    // -------------------------------------------------------------------------
    logic [AR_WIDTH-1:0]            request_in;
    logic [AR_WIDTH-1:0]            request_fifo_q [0:OUTSTANDING_DEPTH-1];
    logic [REQUEST_PTR_WIDTH-1:0]   request_read_ptr_q;
    logic [REQUEST_PTR_WIDTH-1:0]   request_write_ptr_q;
    logic [REQUEST_COUNT_WIDTH-1:0] request_count_q;
    logic                           request_valid;
    logic [AR_WIDTH-1:0]            request_head;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [C_AXI_ADDR_WIDTH-1:0]    request_addr; // 低 BYTE_BITS 位为字内字节偏移
    /* verilator lint_on UNUSEDSIGNAL */
    logic                           request_cacheable;
    logic [INDEX_WIDTH-1:0]         request_index;
    logic [TAG_WIDTH-1:0]           request_tag;
    logic                           request_push;
    logic                           read_accept;
    logic                           request_pop;

    // -------------------------------------------------------------------------
    // 写通通道打拍寄存器（AW/W 独立接收与发出）
    // -------------------------------------------------------------------------
    logic [C_AXI_ADDR_WIDTH-1:0] aw_addr_q;
    logic [2:0]                  aw_prot_q;
    logic [C_AXI_DATA_WIDTH-1:0] w_data_q;
    logic [BYTE_LANES-1:0]       w_strb_q;
    logic                        aw_info_valid_q;
    logic                        w_info_valid_q;
    logic                        aw_issued_q;
    logic                        w_issued_q;
    logic                        write_cache_checked_q;
    logic                        write_cache_update_allowed_q;
    logic [WAY_INDEX_WIDTH-1:0]  write_cache_way_q;
    logic                        write_probe_pending_q;
    logic                        write_probe_allowed_q;
    logic                        write_commit_pending_q;

    /* verilator lint_off UNUSEDSIGNAL */
    logic [C_AXI_ADDR_WIDTH-1:0] write_addr; // 低 BYTE_BITS 位为字内字节偏移
    /* verilator lint_on UNUSEDSIGNAL */
    logic                        write_cacheable;
    logic [INDEX_WIDTH-1:0]      write_index;
    logic [TAG_WIDTH-1:0]        write_tag;
    logic                        aw_push;
    logic                        w_push;
    logic                        aw_issue;
    logic                        w_issue;
    logic                        write_probe_request;
    logic                        write_response_valid_q;
    logic [1:0]                  write_response_resp_q;
    logic                        write_response;
    logic                        write_response_pop;

    // -------------------------------------------------------------------------
    // 读探测流水级打拍寄存器（与同步数据 BRAM 输出对齐）
    // -------------------------------------------------------------------------
    logic                            read_probe_pending_q;
    logic [AR_WIDTH-1:0]             read_probe_ar_q;
`ifdef ALKAID_CACHE_STATS
    logic                            read_probe_addr_cacheable_q;
`endif
    logic                            read_probe_fill_allowed_q;
    logic [INDEX_WIDTH-1:0]          read_probe_index_q;
    logic [TAG_WIDTH-1:0]            read_probe_tag_q;
    logic [RESPONSE_INDEX_WIDTH-1:0] read_probe_response_index_q;
    logic                            read_probe_response_is_head_q;
    logic [CACHE_WAYS-1:0]           read_probe_tag_match_q;
    logic [CACHE_WAYS-1:0]           read_probe_valids_q;

    // 读探测与写探测命中/替换路结果
    logic                        read_probe_hit;
    logic [WAY_INDEX_WIDTH-1:0]  read_probe_fill_way;
    logic [C_AXI_DATA_WIDTH-1:0] read_probe_hit_data;
    logic                        write_hit;
    logic [WAY_INDEX_WIDTH-1:0]  write_hit_way;
    logic [WAY_INDEX_WIDTH-1:0]  write_fill_way;

    // -------------------------------------------------------------------------
    // 未命中 FIFO、预取状态与顺序响应 FIFO 互连信号
    // -------------------------------------------------------------------------
    /* verilator lint_off UNUSEDSIGNAL */
    logic                            miss_fifo_empty;
    logic [AR_WIDTH-1:0]             miss_head_ar;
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

    logic [AR_WIDTH-1:0]             miss_issue_ar;
    logic                            miss_issue_valid;
    logic                            miss_issue_ready;

    // 预取接口信号（ENABLE_PREFETCH=0 时由 generate 恒置为 0）
    logic                            prefetch_arvalid;
    logic                            prefetch_issued;
    logic                            prefetch_fill_response;
    logic [AR_WIDTH-1:0]             prefetch_ar;
    logic [INDEX_WIDTH-1:0]          prefetch_index;
    logic [TAG_WIDTH-1:0]            prefetch_tag;
    logic [WAY_INDEX_WIDTH-1:0]      prefetch_way;

    // 响应 FIFO 与命中延迟写回信号
    logic                            response_allocate_ready;
    logic [RESPONSE_INDEX_WIDTH-1:0] response_allocate_index;
    logic                            response_allocate_is_head;
    logic                            response_head_valid;
    logic                            response_head_allocated;
    logic [RESPONSE_INDEX_WIDTH-1:0] response_head_index;
    logic [C_AXI_DATA_WIDTH-1:0]     response_head_data;
    logic [1:0]                      response_head_resp;
    logic                            hit_deferred_valid_q;
    logic [RESPONSE_INDEX_WIDTH-1:0] hit_deferred_index_q;
    logic [C_AXI_DATA_WIDTH-1:0]     hit_deferred_data_q;

    // 读回填打拍缓冲（解耦下游 R 通道与 RAM 写端口）
    logic                        cache_fill_pending_q;
    logic                        cache_fill_invalidated_q;
    logic [INDEX_WIDTH-1:0]      cache_fill_index_q;
    logic [TAG_WIDTH-1:0]        cache_fill_tag_q;
    logic [WAY_INDEX_WIDTH-1:0]  cache_fill_way_q;
    logic [C_AXI_DATA_WIDTH-1:0] cache_fill_data_q;

    // 写通提交打拍缓冲（在下游 B=OKAY 后等待 RAM 写端口空闲执行更新）
    logic                        write_commit_update_q;
    logic [INDEX_WIDTH-1:0]      write_commit_index_q;
    logic [TAG_WIDTH-1:0]        write_commit_tag_q;
    logic [WAY_INDEX_WIDTH-1:0]  write_commit_way_q;
    logic [C_AXI_DATA_WIDTH-1:0] write_commit_data_q;
    logic [BYTE_LANES-1:0]       write_commit_strb_q;

    // 内部仲裁与握手信号
    logic                            read_miss_start;
    logic                            read_probe_complete;
    logic                            read_probe_ready;
    logic                            cache_port_ready;
    logic                            write_probe_start;
    logic                            cache_fill_response;
    logic                            aw_cache_fill_conflict;
    logic                            cache_fill;
    logic                            write_commit_ready;
    logic                            write_commit;
    logic                            cache_update_commit;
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

    // 环形请求队列指针递增函数
    function automatic logic [REQUEST_PTR_WIDTH-1:0] next_request_ptr(
        input logic [REQUEST_PTR_WIDTH-1:0] ptr
    );
        if ((OUTSTANDING_DEPTH == 1) ||
            (ptr == REQUEST_PTR_WIDTH'(OUTSTANDING_DEPTH - 1))) begin
            next_request_ptr = '0;
        end else begin
            next_request_ptr = ptr + REQUEST_PTR_WIDTH'(1);
        end
    endfunction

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
    // 读请求地址解码与写通道控制解码
    // -------------------------------------------------------------------------
    assign request_in        = {S_AXI_ARADDR, S_AXI_ARPROT};
    assign request_valid     = (request_count_q != '0) || S_AXI_ARVALID;
    assign request_head      = (request_count_q != '0) ?
                               request_fifo_q[request_read_ptr_q] : request_in;
    assign request_addr      = request_head[AR_WIDTH-1:3];
    assign request_cacheable = (request_addr[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);
    assign request_index     = request_addr[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
    assign request_tag       = request_addr[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];
    assign S_AXI_ARREADY     = (request_count_q != REQUEST_COUNT_WIDTH'(OUTSTANDING_DEPTH));
    assign request_push      = S_AXI_ARVALID && S_AXI_ARREADY;

    assign write_addr          = aw_addr_q;
    assign write_cacheable     = (write_addr[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                  CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);
    assign write_index         = write_addr[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
    assign write_tag           = write_addr[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];
    assign S_AXI_AWREADY       = !aw_info_valid_q;
    assign S_AXI_WREADY        = !w_info_valid_q;
    assign aw_push             = S_AXI_AWVALID && S_AXI_AWREADY;
    assign w_push              = S_AXI_WVALID && S_AXI_WREADY;
    assign M_AXI_AWADDR        = aw_addr_q;
    assign M_AXI_AWPROT        = aw_prot_q;
    assign M_AXI_AWVALID       = aw_info_valid_q && !aw_issued_q;
    assign M_AXI_WDATA         = w_data_q;
    assign M_AXI_WSTRB         = w_strb_q;
    assign M_AXI_WVALID        = w_info_valid_q && !w_issued_q;
    assign aw_issue            = M_AXI_AWVALID && M_AXI_AWREADY;
    assign w_issue             = M_AXI_WVALID && M_AXI_WREADY;
    assign write_probe_request = aw_info_valid_q && w_info_valid_q &&
                                 !write_cache_checked_q && !write_probe_pending_q;

    assign S_AXI_BRESP        = write_response_resp_q;
    assign S_AXI_BVALID       = write_response_valid_q;
    assign M_AXI_BREADY       = !write_response_valid_q && !write_commit_pending_q &&
                                (write_cache_checked_q || write_probe_pending_q) &&
                                aw_issued_q && w_issued_q;
    assign write_response     = M_AXI_BVALID && M_AXI_BREADY;
    assign write_response_pop = S_AXI_BVALID && S_AXI_BREADY;

    // -------------------------------------------------------------------------
    // 1 路 / 2 路读写探测命中选择与真 LRU 隔离（generate）
    // -------------------------------------------------------------------------
    generate
        if (CACHE_WAYS == 2) begin : g_way2_lru
            // 2 路组相联：每组 1 bit 真 LRU 状态
            logic                       replacement_way_q [0:SET_COUNT-1];
            logic                       r_way0_hit;
            logic                       r_way1_hit;
            logic                       w_way0_hit;
            logic                       w_way1_hit;
            logic [WAY_INDEX_WIDTH-1:0] read_probe_hit_way;
            logic                       replacement_write;
            logic [INDEX_WIDTH-1:0]     replacement_write_index;
            logic [WAY_INDEX_WIDTH-1:0] replacement_access_way;

            // 读探测两路并行命中与数据选择
            assign r_way0_hit          = read_probe_fill_allowed_q && read_probe_valids_q[0] && read_probe_tag_match_q[0];
            assign r_way1_hit          = read_probe_fill_allowed_q && read_probe_valids_q[1] && read_probe_tag_match_q[1];
            assign read_probe_hit      = r_way0_hit || r_way1_hit;
            assign read_probe_hit_way  = r_way1_hit ? 1'b1 : 1'b0;
            assign read_probe_hit_data = r_way1_hit ?
                cache_read_data_i[C_AXI_DATA_WIDTH +: C_AXI_DATA_WIDTH] :
                cache_read_data_i[0 +: C_AXI_DATA_WIDTH];

            // 读未命中填充路：无效路优先，否则选用 LRU 路
            always_comb begin
                if (!read_probe_valids_q[0]) begin
                    read_probe_fill_way = 1'b0;
                end else if (!read_probe_valids_q[1]) begin
                    read_probe_fill_way = 1'b1;
                end else begin
                    read_probe_fill_way = replacement_way_q[read_probe_index_q];
                end
            end

            // 写探测两路并行标签比对与替换路选择
            assign w_way0_hit = write_probe_pending_q && write_probe_allowed_q &&
                                write_probe_valids_i[0] &&
                                (write_probe_tags_i[0 +: TAG_WIDTH] == write_tag);
            assign w_way1_hit = write_probe_pending_q && write_probe_allowed_q &&
                                write_probe_valids_i[1] &&
                                (write_probe_tags_i[TAG_WIDTH +: TAG_WIDTH] == write_tag);
            assign write_hit     = w_way0_hit || w_way1_hit;
            assign write_hit_way = w_way1_hit ? 1'b1 : 1'b0;

            always_comb begin
                if (!write_probe_valids_i[0]) begin
                    write_fill_way = 1'b0;
                end else if (!write_probe_valids_i[1]) begin
                    write_fill_way = 1'b1;
                end else begin
                    write_fill_way = replacement_way_q[write_index];
                end
            end

            // LRU 更新优先级：读回填 > 写通提交 > 读命中
            assign replacement_write       = (read_probe_pending_q && read_probe_hit) ||
                                             cache_fill || cache_update_commit;
            assign replacement_write_index = cache_fill          ? cache_fill_index_q   :
                                             cache_update_commit ? write_commit_index_q :
                                                                   read_probe_index_q;
            assign replacement_access_way  = cache_fill          ? cache_fill_way_q     :
                                             cache_update_commit ? write_commit_way_q   :
                                                                   read_probe_hit_way;

            always_ff @(posedge clk) begin
                if (replacement_write) begin
                    replacement_way_q[replacement_write_index] <=
                        replacement_access_way[0] ^ 1'b1;
                end
            end
        end else begin : g_way1_direct
            // 1 路直接映射：零 LRU 存储与多路选择逻辑
            assign read_probe_hit      = read_probe_fill_allowed_q && read_probe_valids_q[0] && read_probe_tag_match_q[0];
            assign read_probe_fill_way = '0;
            assign read_probe_hit_data = cache_read_data_i[0 +: C_AXI_DATA_WIDTH];

            assign write_hit      = write_probe_pending_q && write_probe_allowed_q &&
                                    write_probe_valids_i[0] &&
                                    (write_probe_tags_i[0 +: TAG_WIDTH] == write_tag);
            assign write_hit_way  = '0;
            assign write_fill_way = '0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // 读探测与写探测流水控制
    // -------------------------------------------------------------------------
    assign read_miss_start     = read_probe_pending_q && !read_probe_hit && miss_fifo_enqueue_ready;
    assign read_probe_complete = read_probe_pending_q && (read_probe_hit || miss_fifo_enqueue_ready);
    assign read_probe_ready    = !read_probe_pending_q || read_probe_complete;
    assign cache_port_ready    = !cache_fill_pending_q && !write_commit_pending_q;
    assign write_probe_start   = write_probe_request && cache_port_ready;
    assign read_accept         = request_valid && cache_port_ready &&
                                 read_probe_ready && response_allocate_ready &&
                                 !hit_deferred_valid_q;
    assign request_pop         = read_accept;

    // -------------------------------------------------------------------------
    // 未命中在途队列实例化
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
        .enqueue_valid_i          (read_miss_start),
        .enqueue_ready_o          (miss_fifo_enqueue_ready),
        .enqueue_ar_i             (read_probe_ar_q),
        .enqueue_cacheable_i      (read_probe_fill_allowed_q),
        .enqueue_index_i          (read_probe_index_q),
        .enqueue_tag_i            (read_probe_tag_q),
        .enqueue_way_i            (read_probe_fill_way),
        .enqueue_response_index_i (read_probe_response_index_q),
        .empty_o                  (miss_fifo_empty),
        .issue_ar_o               (miss_issue_ar),
        .issue_valid_o            (miss_issue_valid),
        .issue_ready_i            (miss_issue_ready),
        .response_valid_o         (miss_fifo_response_valid),
        .response_pop_i           (miss_response),
        .response_ar_o            (miss_head_ar),
        .response_cacheable_o     (miss_head_cacheable),
        .response_index_o         (miss_head_index),
        .response_tag_o           (miss_head_tag),
        .response_way_o           (miss_head_way),
        .response_invalidated_o   (miss_head_invalidated),
        .response_index_id_o      (miss_head_response_index)
    );

    // -------------------------------------------------------------------------
    // 可选单字下一行推测预取单元（generate 隔离）
    // -------------------------------------------------------------------------
    assign cache_fill_response = miss_response && miss_head_cacheable && (M_AXI_RRESP == 2'b00);

    generate
        if (ENABLE_PREFETCH) begin : g_prefetch
            // 预取请求独立于需求响应 FIFO：仅在需求 FIFO 空且无写冲突时低优先级发射，
            // 返回数据不交给上游，仅用于回填缓存。
            logic                        prefetch_pending_q;
            logic                        prefetch_issued_q;
            logic                        prefetch_invalidated_q;
            logic [AR_WIDTH-1:0]         prefetch_ar_q;
            logic [INDEX_WIDTH-1:0]      prefetch_index_q;
            logic [TAG_WIDTH-1:0]        prefetch_tag_q;
            logic [WAY_INDEX_WIDTH-1:0]  prefetch_way_q;
            logic                        prefetch_issue;
            logic                        prefetch_response;
            /* verilator lint_off UNUSEDSIGNAL */
            logic [C_AXI_ADDR_WIDTH-1:0] prefetch_candidate_addr;
            /* verilator lint_on UNUSEDSIGNAL */
            logic                        prefetch_candidate_cacheable;
            logic [INDEX_WIDTH-1:0]      prefetch_candidate_index;
            logic [TAG_WIDTH-1:0]        prefetch_candidate_tag;
            logic                        aw_prefetch_conflict;

            assign prefetch_arvalid = prefetch_pending_q && !prefetch_issued_q &&
                                      !miss_issue_valid && miss_fifo_empty &&
                                      !cache_fill_pending_q && cache_operational;
            assign prefetch_issue   = prefetch_arvalid && M_AXI_ARREADY;
            assign prefetch_issued  = prefetch_issued_q;
            assign prefetch_ar      = prefetch_ar_q;
            assign prefetch_index   = prefetch_index_q;
            assign prefetch_tag     = prefetch_tag_q;
            assign prefetch_way     = prefetch_way_q;

            assign prefetch_candidate_addr      = miss_head_ar[AR_WIDTH-1:3] + C_AXI_ADDR_WIDTH'(BYTE_LANES);
            assign prefetch_candidate_cacheable = (prefetch_candidate_addr[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                                                   CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH]);
            assign prefetch_candidate_index     = prefetch_candidate_addr[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS];
            assign prefetch_candidate_tag       = prefetch_candidate_addr[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH];

            // 同地址写请求到达时标记在途预取失效，防止旧预取数据覆盖新写入
            assign aw_prefetch_conflict = aw_push &&
                (S_AXI_AWADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
                 CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH]) &&
                (S_AXI_AWADDR[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS] == prefetch_index_q) &&
                (S_AXI_AWADDR[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH] == prefetch_tag_q);

            assign prefetch_response      = M_AXI_RVALID && prefetch_issued_q;
            assign prefetch_fill_response = prefetch_response && !prefetch_invalidated_q &&
                                            !aw_prefetch_conflict && (M_AXI_RRESP == 2'b00);

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    prefetch_pending_q     <= 1'b0;
                    prefetch_issued_q      <= 1'b0;
                    prefetch_invalidated_q <= 1'b0;
                    prefetch_ar_q          <= '0;
                    prefetch_index_q       <= '0;
                    prefetch_tag_q         <= '0;
                    prefetch_way_q         <= '0;
                end else begin
                    if (invalidate_i) begin
                        prefetch_pending_q <= 1'b0;
                    end
                    if (prefetch_issue) begin
                        prefetch_pending_q     <= 1'b0;
                        prefetch_issued_q      <= 1'b1;
                        prefetch_invalidated_q <= 1'b0;
                    end
                    if (prefetch_response) begin
                        prefetch_issued_q      <= 1'b0;
                        prefetch_invalidated_q <= 1'b0;
                    end
                    if (aw_prefetch_conflict) begin
                        prefetch_invalidated_q <= 1'b1;
                    end
                    if (cache_fill_response &&
                        !prefetch_pending_q && !prefetch_issued_q &&
                        !aw_info_valid_q && !w_info_valid_q &&
                        !write_commit_pending_q && prefetch_candidate_cacheable &&
                        cache_operational) begin
                        prefetch_pending_q     <= 1'b1;
                        prefetch_invalidated_q <= 1'b0;
                        prefetch_ar_q          <= {prefetch_candidate_addr, miss_head_ar[2:0]};
                        prefetch_index_q       <= prefetch_candidate_index;
                        prefetch_tag_q         <= prefetch_candidate_tag;
                        prefetch_way_q         <= '0;
                    end
                end
            end
        end else begin : g_no_prefetch
            // 关闭预取时零额外状态机与地址加法器开销
            assign prefetch_arvalid       = 1'b0;
            assign prefetch_issued        = 1'b0;
            assign prefetch_fill_response = 1'b0;
            assign prefetch_ar            = '0;
            assign prefetch_index         = '0;
            assign prefetch_tag           = '0;
            assign prefetch_way           = '0;
        end
    endgenerate

    // 下游 AR 通道复用：需求未命中始终优先于推测预取
    assign M_AXI_ARVALID                 = miss_issue_valid || prefetch_arvalid;
    assign {M_AXI_ARADDR, M_AXI_ARPROT}  = miss_issue_valid ? miss_issue_ar : prefetch_ar;
    assign miss_issue_ready              = M_AXI_ARREADY && !prefetch_arvalid;

    // -------------------------------------------------------------------------
    // RAM 写端口仲裁（读回填 > 写通提交）与同地址写冲突拦截
    // -------------------------------------------------------------------------
    // 当同地址新写地址握手与待提交读回填重叠时，拦截过期读回填以维护读写一致性
    assign aw_cache_fill_conflict = aw_push &&
        (S_AXI_AWADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH] ==
         CACHE_BASE_ADDR[C_AXI_ADDR_WIDTH-1:CACHE_ADDR_WIDTH]) &&
        (S_AXI_AWADDR[BYTE_BITS+INDEX_WIDTH-1:BYTE_BITS] == cache_fill_index_q) &&
        (S_AXI_AWADDR[CACHE_ADDR_WIDTH-1:BYTE_BITS+INDEX_WIDTH] == cache_fill_tag_q);

    assign cache_fill          = cache_fill_pending_q && !aw_cache_fill_conflict &&
                                 !cache_fill_invalidated_q && cache_operational;
    assign write_commit_ready  = write_commit_pending_q && !cache_fill_pending_q;
    assign write_commit        = write_commit_ready && cache_operational;
    assign cache_update_commit = write_commit && write_commit_update_q;

    assign tag_write_enable_o  = cache_fill || cache_update_commit;
    assign tag_write_index_o   = cache_fill ? cache_fill_index_q  : write_commit_index_q;
    assign tag_write_tag_o     = cache_fill ? cache_fill_tag_q    : write_commit_tag_q;
    assign tag_write_way_o     = cache_fill ? cache_fill_way_q    : write_commit_way_q;
    assign data_write_enable_o = tag_write_enable_o;
    assign data_write_index_o  = tag_write_index_o;
    assign data_write_way_o    = tag_write_way_o;
    assign data_write_data_o   = cache_fill ? cache_fill_data_q   : write_commit_data_q;
    assign data_write_strb_o   = cache_fill ? {BYTE_LANES{1'b1}}  : write_commit_strb_q;

    // -------------------------------------------------------------------------
    // 队首直接旁路交付与顺序响应 FIFO
    // -------------------------------------------------------------------------
    assign hit_direct_valid         = read_probe_pending_q && read_probe_hit &&
                                      !response_head_valid && read_probe_response_is_head_q;
    assign miss_direct_valid        = M_AXI_RVALID && miss_fifo_response_valid &&
                                      !prefetch_issued && response_head_allocated &&
                                      !response_head_valid &&
                                      (miss_head_response_index == response_head_index);
    assign response_pop             = S_AXI_RVALID && S_AXI_RREADY;
    assign hit_direct_pop           = hit_direct_valid && S_AXI_RREADY;
    assign miss_direct_pop          = miss_direct_valid && S_AXI_RREADY;
    assign hit_capture              = read_probe_pending_q && read_probe_hit && !hit_direct_pop;
    assign M_AXI_RREADY             = prefetch_issued ? 1'b1 : miss_fifo_response_valid;
    assign miss_response            = M_AXI_RVALID && M_AXI_RREADY && !prefetch_issued;
    assign miss_response_capture    = miss_response && !miss_direct_pop;
    assign hit_collision            = hit_capture && miss_response_capture;
    assign hit_deferred_write       = hit_deferred_valid_q && !miss_response_capture;
    assign hit_current_write        = hit_capture && !miss_response_capture && !hit_deferred_valid_q;
    assign response_hit_write_valid = hit_deferred_write || hit_current_write;
    assign response_hit_write_index = hit_deferred_valid_q ? hit_deferred_index_q : read_probe_response_index_q;
    assign response_hit_write_data  = hit_deferred_valid_q ? hit_deferred_data_q  : read_probe_hit_data;

    axi_lite_cache_response_fifo #(
        .DEPTH       (OUTSTANDING_DEPTH),
        .DATA_WIDTH  (C_AXI_DATA_WIDTH),
        .INDEX_WIDTH (RESPONSE_INDEX_WIDTH)
    ) u_response_fifo (
        .clk                (clk),
        .rst_n              (rst_n),
        .allocate_valid_i   (read_accept),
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

    assign cache_read_enable_o  = 1'b1;
    assign cache_read_index_o   = request_index;
    assign write_probe_enable_o = write_probe_start;
    assign write_probe_index_o  = write_index;
    assign S_AXI_RDATA          = response_head_valid ? response_head_data  :
                                  hit_direct_valid    ? read_probe_hit_data : M_AXI_RDATA;
    assign S_AXI_RRESP          = response_head_valid ? response_head_resp  :
                                  miss_direct_valid   ? M_AXI_RRESP         : 2'b00;
    assign S_AXI_RVALID         = response_head_valid || hit_direct_valid || miss_direct_valid;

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
                hit_deferred_index_q <= read_probe_response_index_q;
                hit_deferred_data_q  <= read_probe_hit_data;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 读请求输入环形队列更新
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            request_read_ptr_q  <= '0;
            request_write_ptr_q <= '0;
            request_count_q     <= '0;
        end else begin
            case ({request_push, request_pop})
                2'b10:   request_count_q <= request_count_q + REQUEST_COUNT_WIDTH'(1);
                2'b01:   request_count_q <= request_count_q - REQUEST_COUNT_WIDTH'(1);
                default: ;
            endcase

            if (request_push && !((request_count_q == '0) && request_pop)) begin
                request_fifo_q[request_write_ptr_q] <= request_in;
                request_write_ptr_q                 <= next_request_ptr(request_write_ptr_q);
            end
            if (request_pop && (request_count_q != '0)) begin
                request_read_ptr_q <= next_request_ptr(request_read_ptr_q);
            end
        end
    end

    // -------------------------------------------------------------------------
    // 读探测流水级打拍寄存器更新
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_probe_pending_q          <= 1'b0;
            read_probe_ar_q               <= '0;
`ifdef ALKAID_CACHE_STATS
            read_probe_addr_cacheable_q   <= 1'b0;
`endif
            read_probe_fill_allowed_q     <= 1'b0;
            read_probe_index_q            <= '0;
            read_probe_tag_q              <= '0;
            read_probe_response_index_q   <= '0;
            read_probe_response_is_head_q <= 1'b0;
            read_probe_tag_match_q        <= '0;
            read_probe_valids_q           <= '0;
        end else begin
            if (invalidate_i) begin
                read_probe_fill_allowed_q <= 1'b0;
            end

            case ({read_accept, read_probe_complete})
                2'b10:   read_probe_pending_q <= 1'b1;
                2'b01:   read_probe_pending_q <= 1'b0;
                default: ;
            endcase

            if (read_accept) begin
                read_probe_ar_q               <= request_head;
`ifdef ALKAID_CACHE_STATS
                read_probe_addr_cacheable_q   <= request_cacheable;
`endif
                read_probe_fill_allowed_q     <= request_cacheable && cache_operational;
                read_probe_index_q            <= request_index;
                read_probe_tag_q              <= request_tag;
                read_probe_response_index_q   <= response_allocate_index;
                read_probe_response_is_head_q <= response_allocate_is_head;
                for (int way = 0; way < CACHE_WAYS; way = way + 1) begin
                    read_probe_tag_match_q[way] <=
                        (cache_read_tags_i[way*TAG_WIDTH +: TAG_WIDTH] == request_tag);
                end
                read_probe_valids_q           <= cache_read_valids_i;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 写探测状态打拍更新
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            write_probe_pending_q <= 1'b0;
            write_probe_allowed_q <= 1'b0;
        end else begin
            if (write_probe_pending_q) begin
                write_probe_pending_q <= 1'b0;
            end
            if (invalidate_i) begin
                write_probe_allowed_q <= 1'b0;
            end
            if (write_probe_start) begin
                write_probe_pending_q <= 1'b1;
                write_probe_allowed_q <= write_cacheable && cache_operational;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 读回填打拍寄存器更新（接收需求未命中或预取返回，下一拍写入 RAM）
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cache_fill_pending_q     <= 1'b0;
            cache_fill_invalidated_q <= 1'b0;
            cache_fill_index_q       <= '0;
            cache_fill_tag_q         <= '0;
            cache_fill_way_q         <= '0;
            cache_fill_data_q        <= '0;
        end else if (cache_fill_response || prefetch_fill_response) begin
            cache_fill_pending_q     <= 1'b1;
            cache_fill_invalidated_q <= cache_fill_response ?
                (miss_head_invalidated || invalidate_i || !cache_operational) :
                (invalidate_i || !cache_operational);
            cache_fill_index_q       <= cache_fill_response ? miss_head_index : prefetch_index;
            cache_fill_tag_q         <= cache_fill_response ? miss_head_tag   : prefetch_tag;
            cache_fill_way_q         <= cache_fill_response ? miss_head_way   : prefetch_way;
            cache_fill_data_q        <= M_AXI_RDATA;
        end else if (cache_fill_pending_q) begin
            cache_fill_pending_q     <= 1'b0;
            cache_fill_invalidated_q <= 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // 写响应打拍寄存器更新
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            write_response_valid_q <= 1'b0;
            write_response_resp_q  <= 2'b00;
        end else begin
            if (write_response_pop) begin
                write_response_valid_q <= 1'b0;
            end
            if (write_response) begin
                write_response_valid_q <= 1'b1;
                write_response_resp_q  <= M_AXI_BRESP;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 写通提交打拍缓冲更新（下游 B=OKAY 后锁存待写入的标签、数据与字节掩码）
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            write_commit_pending_q <= 1'b0;
            write_commit_update_q  <= 1'b0;
            write_commit_index_q   <= '0;
            write_commit_tag_q     <= '0;
            write_commit_way_q     <= '0;
            write_commit_data_q    <= '0;
            write_commit_strb_q    <= '0;
        end else begin
            if (write_commit_ready) begin
                write_commit_pending_q <= 1'b0;
            end
            if (write_response && (M_AXI_BRESP == 2'b00) &&
                write_cacheable && cache_operational) begin
                write_commit_pending_q <= 1'b1;
                write_commit_update_q  <= write_probe_pending_q ?
                    ((&w_strb_q) || write_hit) : write_cache_update_allowed_q;
                write_commit_index_q   <= write_index;
                write_commit_tag_q     <= write_tag;
                write_commit_way_q     <= write_probe_pending_q ?
                    (write_hit ? write_hit_way : write_fill_way) : write_cache_way_q;
                write_commit_data_q    <= w_data_q;
                write_commit_strb_q    <= w_strb_q;
            end
        end
    end

    // -------------------------------------------------------------------------
    // AW/W 通道接收、透传状态与写探测结果打拍更新
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_info_valid_q              <= 1'b0;
            w_info_valid_q               <= 1'b0;
            aw_issued_q                  <= 1'b0;
            w_issued_q                   <= 1'b0;
            write_cache_checked_q        <= 1'b0;
            write_cache_update_allowed_q <= 1'b0;
            write_cache_way_q            <= '0;
            aw_addr_q                    <= '0;
            aw_prot_q                    <= '0;
            w_data_q                     <= '0;
            w_strb_q                     <= '0;
        end else begin
            if (write_response) begin
                aw_info_valid_q              <= 1'b0;
                w_info_valid_q               <= 1'b0;
                aw_issued_q                  <= 1'b0;
                w_issued_q                   <= 1'b0;
                write_cache_checked_q        <= 1'b0;
                write_cache_update_allowed_q <= 1'b0;
            end else begin
                if (aw_issue) begin
                    aw_issued_q <= 1'b1;
                end
                if (w_issue) begin
                    w_issued_q <= 1'b1;
                end
                if (write_probe_pending_q) begin
                    write_cache_checked_q        <= 1'b1;
                    write_cache_update_allowed_q <= cache_operational && ((&w_strb_q) || write_hit);
                    write_cache_way_q            <= write_hit ? write_hit_way : write_fill_way;
                end
            end
            if (aw_push) begin
                aw_info_valid_q <= 1'b1;
                aw_addr_q       <= S_AXI_AWADDR;
                aw_prot_q       <= S_AXI_AWPROT;
            end
            if (w_push) begin
                w_info_valid_q <= 1'b1;
                w_data_q       <= S_AXI_WDATA;
                w_strb_q       <= S_AXI_WSTRB;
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
            cache_stats_prev_miss_valid_q <= 1'b0;
            cache_stats_prev_miss_addr_q  <= '0;
        end else if (read_probe_complete) begin
            if (read_probe_addr_cacheable_q) begin
                cache_stats_request_count <= cache_stats_request_count + 1;
                if (read_probe_hit) begin
                    cache_stats_hit_count <= cache_stats_hit_count + 1;
                end else begin
                    cache_stats_miss_count <= cache_stats_miss_count + 1;
                    if (&read_probe_valids_q) begin
                        cache_stats_replacement_count <= cache_stats_replacement_count + 1;
                    end
                    if (cache_stats_prev_miss_valid_q &&
                        (read_probe_ar_q[AR_WIDTH-1:3] ==
                         cache_stats_prev_miss_addr_q + C_AXI_ADDR_WIDTH'(BYTE_LANES))) begin
                        cache_stats_seq1_miss_count <= cache_stats_seq1_miss_count + 1;
                    end
                    cache_stats_prev_miss_valid_q <= 1'b1;
                    cache_stats_prev_miss_addr_q  <= read_probe_ar_q[AR_WIDTH-1:3];
                end
            end else begin
                cache_stats_bypass_count <= cache_stats_bypass_count + 1;
            end
        end
    end

    final begin
        $display("CACHE_RW_STATS: entries=%0d ways=%0d requests=%0d hits=%0d miss=%0d bypass=%0d replace=%0d seq1=%0d",
                 CACHE_ENTRIES, CACHE_WAYS, cache_stats_request_count,
                 cache_stats_hit_count, cache_stats_miss_count,
                 cache_stats_bypass_count, cache_stats_replacement_count,
                 cache_stats_seq1_miss_count);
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
            $fatal(1, "Unsupported read-write cache geometry");
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (!(write_response && (!aw_issued_q || !w_issued_q)));
            assert (!(miss_response && !miss_fifo_response_valid));
        end
    end
`endif
endmodule

`default_nettype wire
