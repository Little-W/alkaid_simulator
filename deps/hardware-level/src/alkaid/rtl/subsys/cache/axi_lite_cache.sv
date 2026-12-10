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
// 模块名称：axi_lite_cache
// 模块功能与架构说明：
//   AXI 入口可选缓存统一包装顶层，在 elaboration 阶段通过 generate 选择三种形态：
//   1. ENABLE_CACHE=0            ：纯直通旁路模式，5 个 AXI 通道全部直接连线，
//                                  零缓存状态与存储资源开销；
//   2. ENABLE_CACHE=1, READ_ONLY=1：只读 ICache 模式，写通道完整直通，读通道接入
//                                  axi_lite_ro_cache；
//   3. ENABLE_CACHE=1, READ_ONLY=0：读写直写 DCache 模式，读写通道全部接入
//                                  axi_lite_rw_cache。
//   当缓存启用时，RO 与 RW 分支共享同一个顺序读响应 ID 队列（response_id_q），确保本地
//   命中响应与下游未命中响应均严格携带原始上游 S_AXI_ARID 返回，并输出 S_AXI_RLAST=1。
// =============================================================================
module axi_lite_cache #(
    parameter bit ENABLE_CACHE                             = 1'b0, // 1=启用缓存，0=纯直通旁路
    parameter bit READ_ONLY                                = 1'b0, // 1=只读 ICache，0=读写直写 DCache
    parameter int CACHE_WAYS                               = 2,    // 相联路数（支持 1 或 2）
    parameter int CACHE_ENTRIES                            = 64,   // 总缓存行数（所有路合计，2 的幂）
    parameter int READ_OUTSTANDING_DEPTH                   = 2,    // 读未命中与响应队列深度（1~4）
    parameter bit ENABLE_READ_PREFETCH                     = 1'b0, // 是否启用 DCache 单字下一行预取
    parameter int C_AXI_DATA_WIDTH                         = 32,   // AXI 数据位宽（32 或 64 位）
    parameter int C_AXI_ADDR_WIDTH                         = 32,   // AXI 地址位宽
    parameter int C_AXI_ID_WIDTH                           = 1,    // AXI 事务 ID 位宽
    parameter int CACHE_ADDR_WIDTH                         = 18,   // 可缓存地址窗口位宽
    parameter logic [C_AXI_ADDR_WIDTH-1:0] CACHE_BASE_ADDR = '0    // 可缓存地址区间基地址
) (
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic                            clk,          // 系统时钟（ENABLE_CACHE=0 时未使用）
    input  logic                            rst_n,        // 低有效异步复位（ENABLE_CACHE=0 时未使用）
    input  logic                            invalidate_i, // 全表失效脉冲（阻止在途未命中回填）
    /* verilator lint_on UNUSEDSIGNAL */

    // 上游从端 AXI4 通道（连接 CPU IFU/LSU 主设备）
    input  logic [C_AXI_ID_WIDTH-1:0]       S_AXI_AWID,    // 上游写事务 ID
    input  logic [C_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,  // 上游写地址
    input  logic [7:0]                      S_AXI_AWLEN,   // 上游写突发长度
    input  logic [2:0]                      S_AXI_AWSIZE,  // 上游写突发宽度
    input  logic [1:0]                      S_AXI_AWBURST, // 上游写突发类型
    input  logic                            S_AXI_AWLOCK,  // 上游写原子锁标志
    input  logic [3:0]                      S_AXI_AWCACHE, // 上游写缓存属性
    input  logic [2:0]                      S_AXI_AWPROT,  // 上游写保护属性
    input  logic [3:0]                      S_AXI_AWQOS,   // 上游写 QoS
    input  logic                            S_AXI_AWVALID, // 上游写地址有效
    output logic                            S_AXI_AWREADY, // 上游写地址就绪
    input  logic [C_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,   // 上游写数据
    input  logic [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,   // 上游写字节使能
    input  logic                            S_AXI_WLAST,   // 上游写末拍标志
    input  logic                            S_AXI_WVALID,  // 上游写数据有效
    output logic                            S_AXI_WREADY,  // 上游写数据就绪
    output logic [C_AXI_ID_WIDTH-1:0]       S_AXI_BID,     // 上游写响应 ID
    output logic [1:0]                      S_AXI_BRESP,   // 上游写响应码
    output logic                            S_AXI_BVALID,  // 上游写响应有效
    input  logic                            S_AXI_BREADY,  // 上游写响应就绪
    input  logic [C_AXI_ID_WIDTH-1:0]       S_AXI_ARID,    // 上游读事务 ID
    input  logic [C_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,  // 上游读地址
    input  logic [7:0]                      S_AXI_ARLEN,   // 上游读突发长度
    input  logic [2:0]                      S_AXI_ARSIZE,  // 上游读突发宽度
    input  logic [1:0]                      S_AXI_ARBURST, // 上游读突发类型
    input  logic                            S_AXI_ARLOCK,  // 上游读原子锁标志
    input  logic [3:0]                      S_AXI_ARCACHE, // 上游读缓存属性
    input  logic [2:0]                      S_AXI_ARPROT,  // 上游读保护属性
    input  logic [3:0]                      S_AXI_ARQOS,   // 上游读 QoS
    input  logic                            S_AXI_ARVALID, // 上游读地址有效
    output logic                            S_AXI_ARREADY, // 上游读地址就绪
    output logic [C_AXI_ID_WIDTH-1:0]       S_AXI_RID,     // 上游读响应 ID
    output logic [C_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,   // 上游读数据
    output logic [1:0]                      S_AXI_RRESP,   // 上游读响应码
    output logic                            S_AXI_RLAST,   // 上游读末拍标志
    output logic                            S_AXI_RVALID,  // 上游读响应有效
    input  logic                            S_AXI_RREADY,  // 上游读响应就绪

    // 下游主端 AXI4 通道（连接 Pingpong 缓冲 / 互连）
    output logic [C_AXI_ID_WIDTH-1:0]       M_AXI_AWID,    // 下游写事务 ID
    output logic [C_AXI_ADDR_WIDTH-1:0]     M_AXI_AWADDR,  // 下游写地址
    output logic [7:0]                      M_AXI_AWLEN,   // 下游写突发长度
    output logic [2:0]                      M_AXI_AWSIZE,  // 下游写突发宽度
    output logic [1:0]                      M_AXI_AWBURST, // 下游写突发类型
    output logic                            M_AXI_AWLOCK,  // 下游写原子锁标志
    output logic [3:0]                      M_AXI_AWCACHE, // 下游写缓存属性
    output logic [2:0]                      M_AXI_AWPROT,  // 下游写保护属性
    output logic [3:0]                      M_AXI_AWQOS,   // 下游写 QoS
    output logic                            M_AXI_AWVALID, // 下游写地址有效
    input  logic                            M_AXI_AWREADY, // 下游写地址就绪
    output logic [C_AXI_DATA_WIDTH-1:0]     M_AXI_WDATA,   // 下游写数据
    output logic [(C_AXI_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,   // 下游写字节使能
    output logic                            M_AXI_WLAST,   // 下游写末拍标志
    output logic                            M_AXI_WVALID,  // 下游写数据有效
    input  logic                            M_AXI_WREADY,  // 下游写数据就绪
    input  logic [C_AXI_ID_WIDTH-1:0]       M_AXI_BID,     // 下游写响应 ID
    input  logic [1:0]                      M_AXI_BRESP,   // 下游写响应码
    input  logic                            M_AXI_BVALID,  // 下游写响应有效
    output logic                            M_AXI_BREADY,  // 下游写响应就绪
    output logic [C_AXI_ID_WIDTH-1:0]       M_AXI_ARID,    // 下游读事务 ID
    output logic [C_AXI_ADDR_WIDTH-1:0]     M_AXI_ARADDR,  // 下游读地址
    output logic [7:0]                      M_AXI_ARLEN,   // 下游读突发长度
    output logic [2:0]                      M_AXI_ARSIZE,  // 下游读突发宽度
    output logic [1:0]                      M_AXI_ARBURST, // 下游读突发类型
    output logic                            M_AXI_ARLOCK,  // 下游读原子锁标志
    output logic [3:0]                      M_AXI_ARCACHE, // 下游读缓存属性
    output logic [2:0]                      M_AXI_ARPROT,  // 下游读保护属性
    output logic [3:0]                      M_AXI_ARQOS,   // 下游读 QoS
    output logic                            M_AXI_ARVALID, // 下游读地址有效
    input  logic                            M_AXI_ARREADY, // 下游读地址就绪
    input  logic [C_AXI_ID_WIDTH-1:0]       M_AXI_RID,     // 下游读响应 ID
    input  logic [C_AXI_DATA_WIDTH-1:0]     M_AXI_RDATA,   // 下游读数据
    input  logic [1:0]                      M_AXI_RRESP,   // 下游读响应码
    input  logic                            M_AXI_RLAST,   // 下游读末拍标志
    input  logic                            M_AXI_RVALID,  // 下游读响应有效
    output logic                            M_AXI_RREADY   // 下游读响应就绪
);
    generate
        if (!ENABLE_CACHE) begin : gen_bypass
            // -----------------------------------------------------------------
            // 模式 1：缓存关闭，5 个 AXI 通道全信号直通
            // -----------------------------------------------------------------
            assign M_AXI_AWID    = S_AXI_AWID;
            assign M_AXI_AWADDR  = S_AXI_AWADDR;
            assign M_AXI_AWLEN   = S_AXI_AWLEN;
            assign M_AXI_AWSIZE  = S_AXI_AWSIZE;
            assign M_AXI_AWBURST = S_AXI_AWBURST;
            assign M_AXI_AWLOCK  = S_AXI_AWLOCK;
            assign M_AXI_AWCACHE = S_AXI_AWCACHE;
            assign M_AXI_AWPROT  = S_AXI_AWPROT;
            assign M_AXI_AWQOS   = S_AXI_AWQOS;
            assign M_AXI_AWVALID = S_AXI_AWVALID;
            assign S_AXI_AWREADY = M_AXI_AWREADY;
            assign M_AXI_WDATA   = S_AXI_WDATA;
            assign M_AXI_WSTRB   = S_AXI_WSTRB;
            assign M_AXI_WLAST   = S_AXI_WLAST;
            assign M_AXI_WVALID  = S_AXI_WVALID;
            assign S_AXI_WREADY  = M_AXI_WREADY;
            assign S_AXI_BID     = M_AXI_BID;
            assign S_AXI_BRESP   = M_AXI_BRESP;
            assign S_AXI_BVALID  = M_AXI_BVALID;
            assign M_AXI_BREADY  = S_AXI_BREADY;
            assign M_AXI_ARID    = S_AXI_ARID;
            assign M_AXI_ARADDR  = S_AXI_ARADDR;
            assign M_AXI_ARLEN   = S_AXI_ARLEN;
            assign M_AXI_ARSIZE  = S_AXI_ARSIZE;
            assign M_AXI_ARBURST = S_AXI_ARBURST;
            assign M_AXI_ARLOCK  = S_AXI_ARLOCK;
            assign M_AXI_ARCACHE = S_AXI_ARCACHE;
            assign M_AXI_ARPROT  = S_AXI_ARPROT;
            assign M_AXI_ARQOS   = S_AXI_ARQOS;
            assign M_AXI_ARVALID = S_AXI_ARVALID;
            assign S_AXI_ARREADY = M_AXI_ARREADY;
            assign S_AXI_RID     = M_AXI_RID;
            assign S_AXI_RDATA   = M_AXI_RDATA;
            assign S_AXI_RRESP   = M_AXI_RRESP;
            assign S_AXI_RLAST   = M_AXI_RLAST;
            assign S_AXI_RVALID  = M_AXI_RVALID;
            assign M_AXI_RREADY  = S_AXI_RREADY;
        end else begin : gen_cache_enabled
            // -----------------------------------------------------------------
            // 公共顺序读响应 ID 队列（RO / RW 缓存共享，消除重复逻辑）
            // 由于本地命中不会访问下游 M_AXI，必须按请求顺序保存上游 S_AXI_ARID，
            // 在对应 R 响应返回时还原 S_AXI_RID。单拍缓存事务固定输出 S_AXI_RLAST=1。
            // -----------------------------------------------------------------
            localparam int ID_PTR_WIDTH   = (READ_OUTSTANDING_DEPTH > 1) ?
                                            $clog2(READ_OUTSTANDING_DEPTH) : 1;
            localparam int ID_COUNT_WIDTH = $clog2(READ_OUTSTANDING_DEPTH + 1);

            logic [C_AXI_ID_WIDTH-1:0] response_id_q [0:READ_OUTSTANDING_DEPTH-1];
            logic [ID_PTR_WIDTH-1:0]   response_id_read_ptr_q;
            logic [ID_PTR_WIDTH-1:0]   response_id_write_ptr_q;
            logic [ID_COUNT_WIDTH-1:0] response_id_count_q;

            logic response_id_empty;
            logic response_id_full;
            logic cache_s_arready;
            logic cache_s_arvalid;
            logic cache_s_rvalid;
            logic response_id_push;
            logic response_id_pop;
            logic response_id_direct;

            /* verilator lint_off UNUSEDSIGNAL */
            logic [C_AXI_ID_WIDTH-1:0] unused_m_axi_rid;
            logic                      unused_m_axi_rlast;
            /* verilator lint_on UNUSEDSIGNAL */

            assign unused_m_axi_rid   = M_AXI_RID;
            assign unused_m_axi_rlast = M_AXI_RLAST;

            assign response_id_empty  = (response_id_count_q == '0);
            assign response_id_full   = (response_id_count_q == ID_COUNT_WIDTH'(READ_OUTSTANDING_DEPTH));
            assign cache_s_arvalid    = S_AXI_ARVALID && !response_id_full;
            assign response_id_push   = cache_s_arvalid && cache_s_arready;
            assign response_id_pop    = cache_s_rvalid && S_AXI_RREADY;
            assign response_id_direct = response_id_empty && response_id_push && cache_s_rvalid;

            assign S_AXI_ARREADY = cache_s_arready && !response_id_full;
            assign S_AXI_RVALID  = cache_s_rvalid;
            assign S_AXI_RID     = response_id_direct ? S_AXI_ARID :
                                   response_id_q[response_id_read_ptr_q];
            assign S_AXI_RLAST   = 1'b1;

            // 下游读侧边带透传（缓存仅服务单拍访问）
            assign M_AXI_ARID    = S_AXI_ARID;
            assign M_AXI_ARLEN   = S_AXI_ARLEN;
            assign M_AXI_ARSIZE  = S_AXI_ARSIZE;
            assign M_AXI_ARBURST = S_AXI_ARBURST;
            assign M_AXI_ARLOCK  = S_AXI_ARLOCK;
            assign M_AXI_ARCACHE = S_AXI_ARCACHE;
            assign M_AXI_ARQOS   = S_AXI_ARQOS;

            // 读响应 ID 环形队列指针与计数更新
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    response_id_read_ptr_q  <= '0;
                    response_id_write_ptr_q <= '0;
                    response_id_count_q     <= '0;
                end else begin
                    case ({response_id_push, response_id_pop})
                        2'b10:   response_id_count_q <= response_id_count_q + ID_COUNT_WIDTH'(1);
                        2'b01:   response_id_count_q <= response_id_count_q - ID_COUNT_WIDTH'(1);
                        default: ;
                    endcase

                    if (response_id_push) begin
                        response_id_q[response_id_write_ptr_q] <= S_AXI_ARID;
                        if ((READ_OUTSTANDING_DEPTH == 1) ||
                            (response_id_write_ptr_q == ID_PTR_WIDTH'(READ_OUTSTANDING_DEPTH - 1))) begin
                            response_id_write_ptr_q <= '0;
                        end else begin
                            response_id_write_ptr_q <= response_id_write_ptr_q + ID_PTR_WIDTH'(1);
                        end
                    end

                    if (response_id_pop) begin
                        if ((READ_OUTSTANDING_DEPTH == 1) ||
                            (response_id_read_ptr_q == ID_PTR_WIDTH'(READ_OUTSTANDING_DEPTH - 1))) begin
                            response_id_read_ptr_q <= '0;
                        end else begin
                            response_id_read_ptr_q <= response_id_read_ptr_q + ID_PTR_WIDTH'(1);
                        end
                    end
                end
            end

            if (READ_ONLY) begin : gen_read_only_cache
                // -------------------------------------------------------------
                // 模式 2：只读 ICache（写通道完整直通，读通道接入只读缓存）
                // -------------------------------------------------------------
                assign M_AXI_AWID    = S_AXI_AWID;
                assign M_AXI_AWADDR  = S_AXI_AWADDR;
                assign M_AXI_AWLEN   = S_AXI_AWLEN;
                assign M_AXI_AWSIZE  = S_AXI_AWSIZE;
                assign M_AXI_AWBURST = S_AXI_AWBURST;
                assign M_AXI_AWLOCK  = S_AXI_AWLOCK;
                assign M_AXI_AWCACHE = S_AXI_AWCACHE;
                assign M_AXI_AWPROT  = S_AXI_AWPROT;
                assign M_AXI_AWQOS   = S_AXI_AWQOS;
                assign M_AXI_AWVALID = S_AXI_AWVALID;
                assign S_AXI_AWREADY = M_AXI_AWREADY;
                assign M_AXI_WDATA   = S_AXI_WDATA;
                assign M_AXI_WSTRB   = S_AXI_WSTRB;
                assign M_AXI_WLAST   = S_AXI_WLAST;
                assign M_AXI_WVALID  = S_AXI_WVALID;
                assign S_AXI_WREADY  = M_AXI_WREADY;
                assign S_AXI_BID     = M_AXI_BID;
                assign S_AXI_BRESP   = M_AXI_BRESP;
                assign S_AXI_BVALID  = M_AXI_BVALID;
                assign M_AXI_BREADY  = S_AXI_BREADY;

                axi_lite_ro_cache #(
                    .CACHE_WAYS        (CACHE_WAYS),
                    .CACHE_ENTRIES     (CACHE_ENTRIES),
                    .OUTSTANDING_DEPTH (READ_OUTSTANDING_DEPTH),
                    .ENABLE_PREFETCH   (ENABLE_READ_PREFETCH),
                    .C_AXI_DATA_WIDTH  (C_AXI_DATA_WIDTH),
                    .C_AXI_ADDR_WIDTH  (C_AXI_ADDR_WIDTH),
                    .CACHE_ADDR_WIDTH  (CACHE_ADDR_WIDTH),
                    .CACHE_BASE_ADDR   (CACHE_BASE_ADDR)
                ) u_read_cache (
                    .clk           (clk),
                    .rst_n         (rst_n),
                    .invalidate_i  (invalidate_i),
                    .S_AXI_ARADDR  (S_AXI_ARADDR),
                    .S_AXI_ARPROT  (S_AXI_ARPROT),
                    .S_AXI_ARVALID (cache_s_arvalid),
                    .S_AXI_ARREADY (cache_s_arready),
                    .S_AXI_RDATA   (S_AXI_RDATA),
                    .S_AXI_RRESP   (S_AXI_RRESP),
                    .S_AXI_RVALID  (cache_s_rvalid),
                    .S_AXI_RREADY  (S_AXI_RREADY),
                    .M_AXI_ARADDR  (M_AXI_ARADDR),
                    .M_AXI_ARPROT  (M_AXI_ARPROT),
                    .M_AXI_ARVALID (M_AXI_ARVALID),
                    .M_AXI_ARREADY (M_AXI_ARREADY),
                    .M_AXI_RDATA   (M_AXI_RDATA),
                    .M_AXI_RRESP   (M_AXI_RRESP),
                    .M_AXI_RVALID  (M_AXI_RVALID),
                    .M_AXI_RREADY  (M_AXI_RREADY)
                );
            end else begin : gen_read_write_cache
                // -------------------------------------------------------------
                // 模式 3：读写直写 DCache（写侧边带透传，核心读写通道接入 DCache）
                // -------------------------------------------------------------
                assign M_AXI_AWID    = S_AXI_AWID;
                assign M_AXI_AWLEN   = S_AXI_AWLEN;
                assign M_AXI_AWSIZE  = S_AXI_AWSIZE;
                assign M_AXI_AWBURST = S_AXI_AWBURST;
                assign M_AXI_AWLOCK  = S_AXI_AWLOCK;
                assign M_AXI_AWCACHE = S_AXI_AWCACHE;
                assign M_AXI_AWQOS   = S_AXI_AWQOS;
                assign M_AXI_WLAST   = S_AXI_WLAST;
                assign S_AXI_BID     = M_AXI_BID;

                axi_lite_rw_cache #(
                    .CACHE_WAYS        (CACHE_WAYS),
                    .CACHE_ENTRIES     (CACHE_ENTRIES),
                    .OUTSTANDING_DEPTH (READ_OUTSTANDING_DEPTH),
                    .ENABLE_PREFETCH   (ENABLE_READ_PREFETCH),
                    .C_AXI_DATA_WIDTH  (C_AXI_DATA_WIDTH),
                    .C_AXI_ADDR_WIDTH  (C_AXI_ADDR_WIDTH),
                    .CACHE_ADDR_WIDTH  (CACHE_ADDR_WIDTH),
                    .CACHE_BASE_ADDR   (CACHE_BASE_ADDR)
                ) u_read_write_cache (
                    .clk           (clk),
                    .rst_n         (rst_n),
                    .invalidate_i  (invalidate_i),
                    .S_AXI_AWADDR  (S_AXI_AWADDR),
                    .S_AXI_AWPROT  (S_AXI_AWPROT),
                    .S_AXI_AWVALID (S_AXI_AWVALID),
                    .S_AXI_AWREADY (S_AXI_AWREADY),
                    .S_AXI_WDATA   (S_AXI_WDATA),
                    .S_AXI_WSTRB   (S_AXI_WSTRB),
                    .S_AXI_WVALID  (S_AXI_WVALID),
                    .S_AXI_WREADY  (S_AXI_WREADY),
                    .S_AXI_BRESP   (S_AXI_BRESP),
                    .S_AXI_BVALID  (S_AXI_BVALID),
                    .S_AXI_BREADY  (S_AXI_BREADY),
                    .S_AXI_ARADDR  (S_AXI_ARADDR),
                    .S_AXI_ARPROT  (S_AXI_ARPROT),
                    .S_AXI_ARVALID (cache_s_arvalid),
                    .S_AXI_ARREADY (cache_s_arready),
                    .S_AXI_RDATA   (S_AXI_RDATA),
                    .S_AXI_RRESP   (S_AXI_RRESP),
                    .S_AXI_RVALID  (cache_s_rvalid),
                    .S_AXI_RREADY  (S_AXI_RREADY),
                    .M_AXI_AWADDR  (M_AXI_AWADDR),
                    .M_AXI_AWPROT  (M_AXI_AWPROT),
                    .M_AXI_AWVALID (M_AXI_AWVALID),
                    .M_AXI_AWREADY (M_AXI_AWREADY),
                    .M_AXI_WDATA   (M_AXI_WDATA),
                    .M_AXI_WSTRB   (M_AXI_WSTRB),
                    .M_AXI_WVALID  (M_AXI_WVALID),
                    .M_AXI_WREADY  (M_AXI_WREADY),
                    .M_AXI_BRESP   (M_AXI_BRESP),
                    .M_AXI_BVALID  (M_AXI_BVALID),
                    .M_AXI_BREADY  (M_AXI_BREADY),
                    .M_AXI_ARADDR  (M_AXI_ARADDR),
                    .M_AXI_ARPROT  (M_AXI_ARPROT),
                    .M_AXI_ARVALID (M_AXI_ARVALID),
                    .M_AXI_ARREADY (M_AXI_ARREADY),
                    .M_AXI_RDATA   (M_AXI_RDATA),
                    .M_AXI_RRESP   (M_AXI_RRESP),
                    .M_AXI_RVALID  (M_AXI_RVALID),
                    .M_AXI_RREADY  (M_AXI_RREADY)
                );
            end
        end
    endgenerate
endmodule

`default_nettype wire
