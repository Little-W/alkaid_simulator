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
// 模块名称：axi_lite_cache_outstanding_fifo
// 模块功能与架构说明：
//   读未命中在途（Outstanding）环形队列，采用三指针结构管理多笔并发读未命中：
//   - 写指针 write_ptr_q ：接收控制器新入队的未命中/不可缓存读请求；
//   - 发出指针 issue_ptr_q：驱动下游 M_AXI_AR 通道；无待发库存项时支持入队直发，
//     避免额外一拍延迟，并允许下游连续 ARREADY 时逐周期背靠背发射；
//   - 读指针 read_ptr_q  ：按 AXI-Lite 顺序返回约定，在下游 R 握手时释放队首条目，
//     提供回填所需的组索引、标签、目标路、失效标记及对应响应队列槽位编号。
//   - 失效规则：invalidate_i 有效时将队列中所有在途条目标记为 invalidated_q=1，
//     这些请求仍会完成下游 R 交付，但返回数据不再写入缓存。
// =============================================================================
module axi_lite_cache_outstanding_fifo #(
    parameter int DEPTH                = 2,  // 队列深度（支持 1~4）
    parameter int AR_WIDTH             = 35, // AR 通道打包位宽（{ARADDR, ARPROT}）
    parameter int INDEX_WIDTH          = 6,  // 缓存组索引位宽
    parameter int TAG_WIDTH            = 10, // 缓存标签位宽
    parameter int WAY_INDEX_WIDTH      = 1,  // 填充路编号位宽
    parameter int RESPONSE_INDEX_WIDTH = 1   // 顺序响应 FIFO 槽位编号位宽
) (
    input  wire                             clk,                      // 系统时钟
    input  wire                             rst_n,                    // 低有效异步复位
    input  wire                             invalidate_i,             // 缓存失效脉冲（标记所有在途项不可回填）

    // 未命中请求入队接口
    input  wire                             enqueue_valid_i,          // 入队请求有效
    output logic                            enqueue_ready_o,          // 队列可接收新请求（非满或同拍弹出）
    input  wire  [AR_WIDTH-1:0]             enqueue_ar_i,             // 入队 {ARADDR, ARPROT}
    input  wire                             enqueue_cacheable_i,      // 入队请求是否允许回填缓存
    input  wire  [INDEX_WIDTH-1:0]          enqueue_index_i,          // 入队请求的组索引
    input  wire  [TAG_WIDTH-1:0]            enqueue_tag_i,            // 入队请求的标签
    input  wire  [WAY_INDEX_WIDTH-1:0]      enqueue_way_i,            // 预选填充目标路编号
    input  wire  [RESPONSE_INDEX_WIDTH-1:0] enqueue_response_index_i, // 预留的响应 FIFO 槽位编号

    // 下游 AR 发射接口
    output logic                            empty_o,                  // 队列空标志（无任何未完成未命中）
    output logic [AR_WIDTH-1:0]             issue_ar_o,               // 待发往下游的 {ARADDR, ARPROT}
    output logic                            issue_valid_o,            // 下游 AR 发射有效
    input  wire                             issue_ready_i,            // 下游 AR 就绪（M_AXI_ARREADY）

    // 下游 R 返回配对与弹出接口
    output logic                            response_valid_o,         // 存在已发出且等待返回的队首项
    input  wire                             response_pop_i,           // 下游 R 完成握手，弹出队首项
    output logic [AR_WIDTH-1:0]             response_ar_o,            // 队首项的 {ARADDR, ARPROT}
    output logic                            response_cacheable_o,     // 队首项是否允许回填
    output logic [INDEX_WIDTH-1:0]          response_index_o,         // 队首项组索引
    output logic [TAG_WIDTH-1:0]            response_tag_o,           // 队首项标签
    output logic [WAY_INDEX_WIDTH-1:0]      response_way_o,           // 队首项填充路编号
    output logic                            response_invalidated_o,   // 队首项在等待期间是否被失效
    output logic [RESPONSE_INDEX_WIDTH-1:0] response_index_id_o       // 队首项对应的响应 FIFO 槽位编号
);
    localparam int PTR_WIDTH   = (DEPTH > 1) ? $clog2(DEPTH) : 1;
    localparam int COUNT_WIDTH = $clog2(DEPTH + 1);

    // 环形队列存储寄存器组
    logic [AR_WIDTH-1:0]             ar_q             [0:DEPTH-1];
    logic                            cacheable_q      [0:DEPTH-1];
    logic [INDEX_WIDTH-1:0]          index_q          [0:DEPTH-1];
    logic [TAG_WIDTH-1:0]            tag_q            [0:DEPTH-1];
    logic [WAY_INDEX_WIDTH-1:0]      way_q            [0:DEPTH-1];
    logic                            invalidated_q    [0:DEPTH-1];
    logic [RESPONSE_INDEX_WIDTH-1:0] response_index_q [0:DEPTH-1];

    // 三指针与计数状态寄存器
    logic [PTR_WIDTH-1:0]   read_ptr_q;      // 队首返回指针（对应最早已发出的请求）
    logic [PTR_WIDTH-1:0]   write_ptr_q;     // 队尾入队指针
    logic [PTR_WIDTH-1:0]   issue_ptr_q;     // 下一个待发射到下游 AR 的指针
    logic [COUNT_WIDTH-1:0] count_q;         // 队列总有效项数（含未发出 + 已发出未返回）
    logic [COUNT_WIDTH-1:0] issued_count_q;  // 已完成下游 AR 握手、等待 R 返回的项数
    // 局部状态位：等价于 (issued_count_q < count_q)，指示队列中存在尚未发出 AR 的库存项。
    // 单独打拍寄存可避免将宽计数比较器置于 AR 地址/仲裁关键路径上，同时保留空队列直发。
    logic                   issue_pending_q;

    // 内部控制握手信号
    logic enqueue_fire;
    logic stored_request_ready;
    logic direct_issue_ready;
    logic issue_fire;

    // 环形指针递增辅助函数（兼容非 2 的幂深度，如 DEPTH=3）
    function automatic logic [PTR_WIDTH-1:0] next_ptr(
        input logic [PTR_WIDTH-1:0] ptr
    );
        if ((DEPTH == 1) || (ptr == PTR_WIDTH'(DEPTH - 1))) begin
            next_ptr = '0;
        end else begin
            next_ptr = ptr + PTR_WIDTH'(1);
        end
    endfunction

    // 入队与发射组合控制逻辑
    assign empty_o              = (count_q == '0);
    assign enqueue_ready_o      = (count_q != COUNT_WIDTH'(DEPTH)) || response_pop_i;
    assign enqueue_fire         = enqueue_valid_i && enqueue_ready_o;

    // 优先发出已入队等待的库存项；无库存待发项时允许新入队请求同拍直通发射
    assign stored_request_ready = issue_pending_q;
    assign direct_issue_ready   = enqueue_valid_i && enqueue_ready_o;
    assign issue_valid_o        = stored_request_ready || direct_issue_ready;
    assign issue_ar_o           = stored_request_ready ? ar_q[issue_ptr_q] : enqueue_ar_i;
    assign issue_fire           = issue_valid_o && issue_ready_i;

    // 队首返回信息输出
    assign response_valid_o       = (issued_count_q != '0);
    assign response_ar_o          = ar_q[read_ptr_q];
    assign response_cacheable_o   = cacheable_q[read_ptr_q];
    assign response_index_o       = index_q[read_ptr_q];
    assign response_tag_o         = tag_q[read_ptr_q];
    assign response_way_o         = way_q[read_ptr_q];
    assign response_invalidated_o = invalidated_q[read_ptr_q];
    assign response_index_id_o    = response_index_q[read_ptr_q];

    // 指针、计数与条目存储更新
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_ptr_q      <= '0;
            write_ptr_q     <= '0;
            issue_ptr_q     <= '0;
            count_q         <= '0;
            issued_count_q  <= '0;
            issue_pending_q <= 1'b0;
            for (int entry = 0; entry < DEPTH; entry = entry + 1) begin
                invalidated_q[entry] <= 1'b0;
            end
        end else begin
            // 维护总项数 count_q
            case ({enqueue_fire, response_pop_i})
                2'b10:   count_q <= count_q + COUNT_WIDTH'(1);
                2'b01:   count_q <= count_q - COUNT_WIDTH'(1);
                default: ;
            endcase

            // 维护已发出未返回项数 issued_count_q
            case ({issue_fire, response_pop_i})
                2'b10:   issued_count_q <= issued_count_q + COUNT_WIDTH'(1);
                2'b01:   issued_count_q <= issued_count_q - COUNT_WIDTH'(1);
                default: ;
            endcase

            // 维护库存待发标志：入队未同拍直发置 1，发出库存且无同拍新入队清 0
            case ({enqueue_fire, issue_fire})
                2'b10:   issue_pending_q <= 1'b1;
                2'b01:   issue_pending_q <= 1'b0;
                default: ;
            endcase

            // 失效期间标记所有已有条目，阻止后续回填污染缓存
            if (invalidate_i) begin
                for (int entry = 0; entry < DEPTH; entry = entry + 1) begin
                    invalidated_q[entry] <= 1'b1;
                end
            end

            if (response_pop_i) begin
                read_ptr_q <= next_ptr(read_ptr_q);
            end

            if (issue_fire) begin
                issue_ptr_q <= next_ptr(issue_ptr_q);
            end

            if (enqueue_fire) begin
                ar_q[write_ptr_q]             <= enqueue_ar_i;
                cacheable_q[write_ptr_q]      <= enqueue_cacheable_i;
                index_q[write_ptr_q]          <= enqueue_index_i;
                tag_q[write_ptr_q]            <= enqueue_tag_i;
                way_q[write_ptr_q]            <= enqueue_way_i;
                invalidated_q[write_ptr_q]    <= invalidate_i;
                response_index_q[write_ptr_q] <= enqueue_response_index_i;
                write_ptr_q                   <= next_ptr(write_ptr_q);
            end
        end
    end

`ifdef ALKAID_CACHE_STATS
    // 仿真统计：背靠背发射次数与内部气泡检测
    logic            issue_will_have_next;
    longint unsigned fifo_stats_issue_count;
    longint unsigned fifo_stats_b2b_count;
    longint unsigned fifo_stats_no_next_count;
    longint unsigned fifo_stats_internal_gap_count;
    logic            fifo_stats_prev_issue_q;
    logic            fifo_stats_prev_had_next_q;

    assign issue_will_have_next =
        ((count_q - issued_count_q) > COUNT_WIDTH'(1)) || enqueue_fire;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fifo_stats_issue_count        <= '0;
            fifo_stats_b2b_count          <= '0;
            fifo_stats_no_next_count      <= '0;
            fifo_stats_internal_gap_count <= '0;
            fifo_stats_prev_issue_q       <= 1'b0;
            fifo_stats_prev_had_next_q    <= 1'b0;
        end else begin
            if (issue_fire) begin
                fifo_stats_issue_count <= fifo_stats_issue_count + 1;
                if (fifo_stats_prev_issue_q) begin
                    fifo_stats_b2b_count <= fifo_stats_b2b_count + 1;
                end
                if (!issue_will_have_next) begin
                    fifo_stats_no_next_count <= fifo_stats_no_next_count + 1;
                end
            end
            if (fifo_stats_prev_had_next_q && !issue_valid_o) begin
                fifo_stats_internal_gap_count <= fifo_stats_internal_gap_count + 1;
            end
            fifo_stats_prev_issue_q    <= issue_fire;
            fifo_stats_prev_had_next_q <= issue_fire && issue_will_have_next;
        end
    end

    final begin
        $display("CACHE_FIFO_STATS: instance=%m depth=%0d issue=%0d b2b=%0d no_next=%0d internal_gap=%0d",
                 DEPTH, fifo_stats_issue_count, fifo_stats_b2b_count,
                 fifo_stats_no_next_count, fifo_stats_internal_gap_count);
    end
`endif

`ifndef SYNTHESIS
    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (count_q <= COUNT_WIDTH'(DEPTH));
            assert (issued_count_q <= count_q);
            assert (issue_pending_q == (issued_count_q < count_q));
            assert (!(response_pop_i && !response_valid_o));
        end
    end
`endif
endmodule

// =============================================================================
// 模块名称：axi_lite_cache_response_fifo
// 模块功能与架构说明：
//   顺序读响应（Reorder/In-Order Retirement）环形队列。
//   - 上游每接受一笔 AR 请求即通过 allocate_valid_i 预留一个槽位编号；
//   - 命中完成（hit_write_*）与未命中完成（miss_write_*）可乱序写入各自槽位；
//   - 仅当队首槽位（read_ptr_q）就绪或由控制器直接旁路交付后，才推进队首指针，
//     从而严格保证 AXI-Lite 读响应顺序与请求顺序一致。
// =============================================================================
/* verilator lint_off DECLFILENAME */
module axi_lite_cache_response_fifo #(
    parameter int DEPTH       = 2,                                 // 响应队列深度（支持 1~4）
    parameter int DATA_WIDTH  = 32,                                // 读数据位宽（32 或 64 位）
    parameter int INDEX_WIDTH = (DEPTH > 1) ? $clog2(DEPTH) : 1    // 槽位编号位宽
) (
    input  wire                    clk,                // 系统时钟
    input  wire                    rst_n,              // 低有效异步复位

    // 槽位预留接口（上游 AR 接受时调用）
    input  wire                    allocate_valid_i,   // 预留请求有效
    output logic                   allocate_ready_o,   // 队列可预留（非满或同拍弹出）
    output logic [INDEX_WIDTH-1:0] allocate_index_o,   // 分配得到的槽位编号
    output logic                   allocate_is_head_o, // 本次分配的槽位是否立即成为队首

    // 命中结果写入端口（与未命中写入端口互斥，由控制器仲裁）
    input  wire                    hit_write_valid_i,  // 命中写入有效
    input  wire  [INDEX_WIDTH-1:0] hit_write_index_i,  // 命中目标槽位编号
    input  wire  [DATA_WIDTH-1:0]  hit_write_data_i,   // 命中读数据
    input  wire  [1:0]             hit_write_resp_i,   // 命中响应码（通常为 OKAY=2'b00）

    // 未命中结果写入端口
    input  wire                    miss_write_valid_i, // 未命中写入有效
    input  wire  [INDEX_WIDTH-1:0] miss_write_index_i, // 未命中目标槽位编号
    input  wire  [DATA_WIDTH-1:0]  miss_write_data_i,  // 下游返回的读数据
    input  wire  [1:0]             miss_write_resp_i,  // 下游返回的 RRESP

    // 队首顺序交付与弹出接口
    output logic                   head_valid_o,       // 队首槽位已分配且数据已就绪
    output logic                   head_allocated_o,   // 队列非空（存在已分配队首槽位）
    output logic [INDEX_WIDTH-1:0] head_index_o,       // 当前队首槽位编号
    output logic [DATA_WIDTH-1:0]  head_data_o,        // 当前队首读数据
    output logic [1:0]             head_resp_o,        // 当前队首响应码
    input  wire                    head_pop_i          // 上游 R 通道完成握手，弹出队首
);
    localparam int COUNT_WIDTH = $clog2(DEPTH + 1);
    localparam int ENTRY_WIDTH = DATA_WIDTH + 2;

    // 响应数据与状态寄存器阵列（深度仅 1~4，自然映射为寄存器或分布式 RAM）
    logic [ENTRY_WIDTH-1:0] entry_q [0:DEPTH-1];
    logic                   ready_q [0:DEPTH-1];
    logic [INDEX_WIDTH-1:0] read_ptr_q;
    logic [INDEX_WIDTH-1:0] write_ptr_q;
    logic [COUNT_WIDTH-1:0] count_q;

    // 内部组合控制信号
    logic                   allocate_fire;
    logic                   completion_valid;
    logic [INDEX_WIDTH-1:0] completion_index;
    logic [DATA_WIDTH-1:0]  completion_data;
    logic [1:0]             completion_resp;

    // 环形指针递增辅助函数
    function automatic logic [INDEX_WIDTH-1:0] next_ptr(
        input logic [INDEX_WIDTH-1:0] ptr
    );
        if ((DEPTH == 1) || (ptr == INDEX_WIDTH'(DEPTH - 1))) begin
            next_ptr = '0;
        end else begin
            next_ptr = ptr + INDEX_WIDTH'(1);
        end
    endfunction

    // 预留接口输出
    assign allocate_ready_o   = (count_q != COUNT_WIDTH'(DEPTH)) || head_pop_i;
    assign allocate_index_o   = write_ptr_q;
    assign allocate_is_head_o = (count_q == '0) ||
                                ((count_q == COUNT_WIDTH'(1)) && head_pop_i);
    assign allocate_fire      = allocate_valid_i && allocate_ready_o;

    // 队首输出
    assign head_allocated_o   = (count_q != '0);
    assign head_index_o       = read_ptr_q;
    assign head_valid_o       = head_allocated_o && ready_q[read_ptr_q];
    assign head_data_o        = entry_q[read_ptr_q][DATA_WIDTH-1:0];
    assign head_resp_o        = entry_q[read_ptr_q][ENTRY_WIDTH-1:DATA_WIDTH];

    // 写口复用：控制器保证 hit_write_valid_i 与 miss_write_valid_i 不同时有效
    assign completion_valid = hit_write_valid_i || miss_write_valid_i;
    assign completion_index = miss_write_valid_i ? miss_write_index_i : hit_write_index_i;
    assign completion_data  = miss_write_valid_i ? miss_write_data_i  : hit_write_data_i;
    assign completion_resp  = miss_write_valid_i ? miss_write_resp_i  : hit_write_resp_i;

    // 指针、计数与槽位就绪状态更新
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_ptr_q  <= '0;
            write_ptr_q <= '0;
            count_q     <= '0;
            for (int entry = 0; entry < DEPTH; entry = entry + 1) begin
                ready_q[entry] <= 1'b0;
            end
        end else begin
            case ({allocate_fire, head_pop_i})
                2'b10:   count_q <= count_q + COUNT_WIDTH'(1);
                2'b01:   count_q <= count_q - COUNT_WIDTH'(1);
                default: ;
            endcase

            if (head_pop_i) begin
                ready_q[read_ptr_q] <= 1'b0;
                read_ptr_q          <= next_ptr(read_ptr_q);
            end

            if (completion_valid) begin
                entry_q[completion_index] <= {completion_resp, completion_data};
                ready_q[completion_index] <= 1'b1;
            end

            // 新分配槽位清除就绪标志（注意：放在 completion_valid 之后，防止同拍弹出复用时残留旧就绪位）
            if (allocate_fire) begin
                ready_q[write_ptr_q] <= 1'b0;
                write_ptr_q          <= next_ptr(write_ptr_q);
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if ((DEPTH < 1) || (DEPTH > 4)) begin
            $fatal(1, "Unsupported cache response FIFO depth");
        end
    end

    always_ff @(posedge clk) begin
        if (rst_n) begin
            assert (count_q <= COUNT_WIDTH'(DEPTH));
            assert (!(head_pop_i && (count_q == '0)));
            assert (!(hit_write_valid_i && miss_write_valid_i));
        end
    end
`endif
endmodule
/* verilator lint_on DECLFILENAME */

`default_nettype wire
