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

`timescale 1ns/1ps
`default_nettype none

// 面向片上伪双口 RAM 的原生 AXI4-Full 控制器
//
// 写通路：AW 接收写描述符并入队，W 按写数据顺序写入 RAM，B 返回对应描述符 ID 与响应码。
// 读通路：AR 接收读描述符并支持 0 拍旁路发起同步 RAM 读取；
//   - REGISTER_RDATA = 0 时，AR 握手后下一拍直接输出同步 RAM 读出结果（1 周期延迟、背靠背 1 拍/周期）；
//   - REGISTER_RDATA = 1 时，在 RAM 输出后增加一级数据寄存器以改善时序（2 周期延迟、背靠背 1 拍/周期）；
//   - 当下游 RREADY 反压时，读响应 FIFO 自动锁存并保持已返回数据，确保 AXI4 握手语义完整。
module pdram_axi_controller #(
    parameter integer ADDR_WIDTH = 16,
    parameter integer DATA_WIDTH = 32,
    parameter integer C_S_AXI_ID_WIDTH   = 4,
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 16,
    parameter bit     REGISTER_RDATA = 1'b0,
    parameter integer OUTSTANDING_DEPTH = 8
) (
    input  logic                              S_AXI_ACLK,
    input  logic                              S_AXI_ARESETN,

    input  logic [C_S_AXI_ID_WIDTH-1:0]       S_AXI_AWID,
    input  logic [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  logic [7:0]                        S_AXI_AWLEN,
    input  logic [2:0]                        S_AXI_AWSIZE,
    input  logic [1:0]                        S_AXI_AWBURST,
    input  logic                              S_AXI_AWLOCK,
    input  logic [3:0]                        S_AXI_AWCACHE,
    input  logic [2:0]                        S_AXI_AWPROT,
    input  logic [3:0]                        S_AXI_AWQOS,
    input  logic                              S_AXI_AWVALID,
    output logic                              S_AXI_AWREADY,

    input  logic [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  logic [C_S_AXI_DATA_WIDTH/8-1:0]   S_AXI_WSTRB,
    input  logic                              S_AXI_WLAST,
    input  logic                              S_AXI_WVALID,
    output logic                              S_AXI_WREADY,

    output logic [C_S_AXI_ID_WIDTH-1:0]       S_AXI_BID,
    output logic [1:0]                        S_AXI_BRESP,
    output logic                              S_AXI_BVALID,
    input  logic                              S_AXI_BREADY,

    input  logic [C_S_AXI_ID_WIDTH-1:0]       S_AXI_ARID,
    input  logic [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  logic [7:0]                        S_AXI_ARLEN,
    input  logic [2:0]                        S_AXI_ARSIZE,
    input  logic [1:0]                        S_AXI_ARBURST,
    input  logic                              S_AXI_ARLOCK,
    input  logic [3:0]                        S_AXI_ARCACHE,
    input  logic [2:0]                        S_AXI_ARPROT,
    input  logic [3:0]                        S_AXI_ARQOS,
    input  logic                              S_AXI_ARVALID,
    output logic                              S_AXI_ARREADY,

    output logic [C_S_AXI_ID_WIDTH-1:0]       S_AXI_RID,
    output logic [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,
    output logic [1:0]                        S_AXI_RRESP,
    output logic                              S_AXI_RLAST,
    output logic                              S_AXI_RVALID,
    input  logic                              S_AXI_RREADY,

    output logic [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA_RAW,
    output logic [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA_FIFO_HEAD,
    output logic                              S_AXI_RDATA_FIFO_NONEMPTY,

    output logic [ADDR_WIDTH-1:0]             ram_waddr,
    output logic [ADDR_WIDTH-1:0]             ram_raddr,
    output logic [DATA_WIDTH-1:0]             ram_wdata,
    output logic [DATA_WIDTH/8-1:0]           ram_we_mask,
    output logic                              ram_we,
    input  logic [DATA_WIDTH-1:0]             ram_rdata
);

    // -------------------------------------------------------------------------
    // 本地常量定义
    // -------------------------------------------------------------------------
    localparam int p_ptr_w       = (OUTSTANDING_DEPTH <= 2) ? 1 : $clog2(OUTSTANDING_DEPTH);
    localparam int p_cnt_w       = $clog2(OUTSTANDING_DEPTH + 1);
    localparam logic [p_ptr_w-1:0] p_last_ptr  = p_ptr_w'(OUTSTANDING_DEPTH - 1);
    localparam logic [p_cnt_w-1:0] p_full_cnt  = p_cnt_w'(OUTSTANDING_DEPTH);

    // 读响应缓冲 FIFO 深度固定为 4，用于吸收 RREADY 反压与流水线在途拍数
    localparam int p_rfifo_depth = 4;
    localparam int p_rfifo_ptr_w = $clog2(p_rfifo_depth);
    localparam int p_rfifo_cnt_w = $clog2(p_rfifo_depth + 1);

    // -------------------------------------------------------------------------
    // 辅助函数：指针循环递增与 AXI4 突发地址计算
    // -------------------------------------------------------------------------
    function automatic logic [p_ptr_w-1:0] ptr_inc(input logic [p_ptr_w-1:0] ptr);
        begin
            if (ptr == p_last_ptr) begin
                ptr_inc = '0;
            end else begin
                ptr_inc = ptr + p_ptr_w'(1);
            end
        end
    endfunction

    function automatic logic [C_S_AXI_ADDR_WIDTH-1:0] burst_next_addr(
        input logic [C_S_AXI_ADDR_WIDTH-1:0] current,
        input logic [C_S_AXI_ADDR_WIDTH-1:0] start,
        input logic [7:0]                    len,
        input logic [2:0]                    size,
        input logic [1:0]                    burst
    );
        logic [C_S_AXI_ADDR_WIDTH-1:0] bytes_per_beat;
        logic [C_S_AXI_ADDR_WIDTH-1:0] wrap_bytes;
        logic [C_S_AXI_ADDR_WIDTH-1:0] wrap_base;
        logic [C_S_AXI_ADDR_WIDTH-1:0] candidate;
        begin
            bytes_per_beat = {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1} << size;
            candidate      = current + bytes_per_beat;
            case (burst)
                2'b00: burst_next_addr = current;
                2'b10: begin
                    // WRAP 突发边界通过移位构造，避免通用乘法器进入地址路径
                    wrap_bytes = ({{(C_S_AXI_ADDR_WIDTH-8){1'b0}}, len} + {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1}) << size;
                    wrap_base  = start & ~(wrap_bytes - {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1});
                    burst_next_addr = ((candidate & ~(wrap_bytes - {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1})) != wrap_base) ?
                                      wrap_base : candidate;
                end
                default: burst_next_addr = candidate;
            endcase
        end
    endfunction

    // -------------------------------------------------------------------------
    // 写描述符队列、写响应队列与状态寄存器
    // -------------------------------------------------------------------------
    logic [C_S_AXI_ID_WIDTH-1:0]   w_id       [0:OUTSTANDING_DEPTH-1];
    logic [C_S_AXI_ADDR_WIDTH-1:0] w_addr     [0:OUTSTANDING_DEPTH-1];
    logic [C_S_AXI_ADDR_WIDTH-1:0] w_start    [0:OUTSTANDING_DEPTH-1];
    logic [7:0]                    w_left     [0:OUTSTANDING_DEPTH-1];
    logic [7:0]                    w_len      [0:OUTSTANDING_DEPTH-1];
    logic [2:0]                    w_size     [0:OUTSTANDING_DEPTH-1];
    logic [1:0]                    w_burst    [0:OUTSTANDING_DEPTH-1];
    logic                          w_lock     [0:OUTSTANDING_DEPTH-1];
    logic [p_ptr_w-1:0]            w_rd_ptr;
    logic [p_ptr_w-1:0]            w_wr_ptr;
    logic [p_cnt_w-1:0]            w_count;

    logic [C_S_AXI_ID_WIDTH-1:0]   b_id       [0:OUTSTANDING_DEPTH-1];
    logic [1:0]                    b_resp     [0:OUTSTANDING_DEPTH-1];
    logic [p_ptr_w-1:0]            b_rd_ptr;
    logic [p_ptr_w-1:0]            b_wr_ptr;
    logic [p_cnt_w-1:0]            b_count;

    // -------------------------------------------------------------------------
    // 读事务在途计数与 RAM 发射队列
    // -------------------------------------------------------------------------
    // r_count / r_lock 跟踪已接收但尚未在 R 通道完成最后一拍的读事务总数
    logic                          r_lock     [0:OUTSTANDING_DEPTH-1];
    logic [p_ptr_w-1:0]            r_rd_ptr;
    logic [p_ptr_w-1:0]            r_wr_ptr;
    logic [p_cnt_w-1:0]            r_count;

    // ri_* 队列保存尚有节拍未向 RAM 发射的读描述符
    logic [C_S_AXI_ID_WIDTH-1:0]   ri_id_q        [0:OUTSTANDING_DEPTH-1];
    logic [C_S_AXI_ADDR_WIDTH-1:0] ri_addr_q      [0:OUTSTANDING_DEPTH-1];
    logic [C_S_AXI_ADDR_WIDTH-1:0] ri_next_addr_q [0:OUTSTANDING_DEPTH-1];
    logic [C_S_AXI_ADDR_WIDTH-1:0] ri_start_q     [0:OUTSTANDING_DEPTH-1];
    logic [7:0]                    ri_left_q      [0:OUTSTANDING_DEPTH-1];
    logic [7:0]                    ri_len_q       [0:OUTSTANDING_DEPTH-1];
    logic [2:0]                    ri_size_q      [0:OUTSTANDING_DEPTH-1];
    logic [1:0]                    ri_burst_q     [0:OUTSTANDING_DEPTH-1];
    logic [p_ptr_w-1:0]            ri_rd_ptr_q;
    logic [p_ptr_w-1:0]            ri_wr_ptr_q;
    logic [p_cnt_w-1:0]            ri_count_q;

    // -------------------------------------------------------------------------
    // 读响应流水线与背压缓冲 FIFO
    // -------------------------------------------------------------------------
    logic                          pipe1_valid_q;
    logic [C_S_AXI_ID_WIDTH-1:0]   pipe1_id_q;
    logic                          pipe1_last_q;

    logic                          resp_valid;
    logic [C_S_AXI_DATA_WIDTH-1:0] resp_data;
    logic [C_S_AXI_ID_WIDTH-1:0]   resp_id;
    logic                          resp_last;
    logic [1:0]                    in_flight_cnt;

    logic [C_S_AXI_DATA_WIDTH-1:0] r_fifo_data_q [0:p_rfifo_depth-1];
    logic [C_S_AXI_ID_WIDTH-1:0]   r_fifo_id_q   [0:p_rfifo_depth-1];
    logic [p_rfifo_depth-1:0]      r_fifo_last_q;
    logic [p_rfifo_ptr_w-1:0]      r_fifo_rd_ptr_q;
    logic [p_rfifo_ptr_w-1:0]      r_fifo_wr_ptr_q;
    logic [p_rfifo_cnt_w-1:0]      r_fifo_count_q;

    // -------------------------------------------------------------------------
    // 组合控制信号
    // -------------------------------------------------------------------------
    logic aw_fire;
    logic ar_fire;
    logic b_fire;
    logic r_fire;
    logic w_use_new_aw;
    logic w_last_expected;
    logic w_fire;
    logic b_push;

    logic [C_S_AXI_ADDR_WIDTH-1:0] active_waddr;

    logic                          ri_empty;
    logic                          ram_rd_can_issue;
    logic                          ram_rd_issue;
    logic [C_S_AXI_ID_WIDTH-1:0]   issue_id;
    logic                          issue_last;
    logic [C_S_AXI_ADDR_WIDTH-1:0] ar_beat1_addr;
    logic [C_S_AXI_ADDR_WIDTH-1:0] ar_beat2_addr;
    logic [C_S_AXI_ADDR_WIDTH-1:0] ri_adv_next_addr;

    logic                          r_fifo_empty;
    logic                          r_fifo_pop;
    logic                          r_fifo_push;
    logic [1:0]                    r_fifo_op;

    logic                          unused_attrs;

    assign aw_fire         = S_AXI_AWVALID && S_AXI_AWREADY;
    assign ar_fire         = S_AXI_ARVALID && S_AXI_ARREADY;
    assign b_fire          = S_AXI_BVALID && S_AXI_BREADY;
    assign r_fire          = S_AXI_RVALID && S_AXI_RREADY;
    assign w_use_new_aw    = (w_count == '0) && aw_fire;
    assign w_last_expected = w_use_new_aw ? (S_AXI_AWLEN == 8'd0) :
                                            ((w_count != '0) && (w_left[w_rd_ptr] == 8'd0));
    assign w_fire          = S_AXI_WVALID && S_AXI_WREADY;
    assign b_push          = w_fire && w_last_expected;

    assign active_waddr    = w_use_new_aw ? S_AXI_AWADDR : w_addr[w_rd_ptr];

    // 读发射准入：确保 r_fifo 已存数量 + 流水线在途数量 + 新发射 1 拍 <= p_rfifo_depth
    assign ri_empty         = (ri_count_q == '0);
    assign ram_rd_can_issue = (({1'b0, r_fifo_count_q} + {2'b00, in_flight_cnt}) < 4'(p_rfifo_depth));
    assign ram_rd_issue     = ram_rd_can_issue && (!ri_empty || ar_fire);
    assign issue_id         = ri_empty ? S_AXI_ARID : ri_id_q[ri_rd_ptr_q];
    assign issue_last       = ri_empty ? (S_AXI_ARLEN == 8'd0) : (ri_left_q[ri_rd_ptr_q] == 8'd0);

    // 预先计算新 AR 的后续突发地址，使队列空闲时可直接旁路第 0 拍
    assign ar_beat1_addr = burst_next_addr(
        S_AXI_ARADDR, S_AXI_ARADDR, S_AXI_ARLEN, S_AXI_ARSIZE, S_AXI_ARBURST
    );
    assign ar_beat2_addr = burst_next_addr(
        ar_beat1_addr, S_AXI_ARADDR, S_AXI_ARLEN, S_AXI_ARSIZE, S_AXI_ARBURST
    );
    assign ri_adv_next_addr = burst_next_addr(
        ri_next_addr_q[ri_rd_ptr_q], ri_start_q[ri_rd_ptr_q],
        ri_len_q[ri_rd_ptr_q], ri_size_q[ri_rd_ptr_q], ri_burst_q[ri_rd_ptr_q]
    );

    assign r_fifo_empty = (r_fifo_count_q == '0);
    assign r_fifo_pop   = !r_fifo_empty && S_AXI_RREADY;
    assign r_fifo_push  = resp_valid && (!r_fifo_empty || !S_AXI_RREADY);
    assign r_fifo_op    = {r_fifo_push, r_fifo_pop};

    // -------------------------------------------------------------------------
    // 可选读数据输出寄存器（REGISTER_RDATA = 0 直通 / 1 打拍）
    // -------------------------------------------------------------------------
    generate
        if (REGISTER_RDATA) begin : g_registered_rdata
            logic                          pipe2_valid_q;
            logic [C_S_AXI_DATA_WIDTH-1:0] pipe2_data_q;
            logic [C_S_AXI_ID_WIDTH-1:0]   pipe2_id_q;
            logic                          pipe2_last_q;

            always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
                if (!S_AXI_ARESETN) begin
                    pipe2_valid_q <= 1'b0;
                    pipe2_data_q  <= '0;
                    pipe2_id_q    <= '0;
                    pipe2_last_q  <= 1'b0;
                end else begin
                    pipe2_valid_q <= pipe1_valid_q;
                    if (pipe1_valid_q) begin
                        pipe2_data_q <= ram_rdata;
                        pipe2_id_q   <= pipe1_id_q;
                        pipe2_last_q <= pipe1_last_q;
                    end
                end
            end

            assign resp_valid    = pipe2_valid_q;
            assign resp_data     = pipe2_data_q;
            assign resp_id       = pipe2_id_q;
            assign resp_last     = pipe2_last_q;
            assign in_flight_cnt = {1'b0, pipe1_valid_q} + {1'b0, pipe2_valid_q};
        end else begin : g_direct_rdata
            assign resp_valid    = pipe1_valid_q;
            assign resp_data     = ram_rdata;
            assign resp_id       = pipe1_id_q;
            assign resp_last     = pipe1_last_q;
            assign in_flight_cnt = {1'b0, pipe1_valid_q};
        end
    endgenerate

    // -------------------------------------------------------------------------
    // AXI4 与 RAM 端口连接
    // -------------------------------------------------------------------------
    assign S_AXI_AWREADY = (w_count < p_full_cnt);
    assign S_AXI_ARREADY = (r_count < p_full_cnt);
    assign S_AXI_WREADY  = ((w_count != '0) || (S_AXI_AWVALID && S_AXI_AWREADY)) &&
                           (!w_last_expected || (b_count < p_full_cnt) || b_fire);

    assign S_AXI_BVALID = (b_count != '0);
    assign S_AXI_BID    = b_id[b_rd_ptr];
    assign S_AXI_BRESP  = b_resp[b_rd_ptr];

    assign S_AXI_RVALID = !r_fifo_empty || resp_valid;
    assign S_AXI_RID    = !r_fifo_empty ? r_fifo_id_q[r_fifo_rd_ptr_q]   : resp_id;
    assign S_AXI_RDATA  = !r_fifo_empty ? r_fifo_data_q[r_fifo_rd_ptr_q] : resp_data;
    assign S_AXI_RRESP  = 2'b00;
    assign S_AXI_RLAST  = !r_fifo_empty ? r_fifo_last_q[r_fifo_rd_ptr_q] : resp_last;

    // 兼容互连旁路与旧版观测接口
    assign S_AXI_RDATA_RAW           = S_AXI_RDATA;
    assign S_AXI_RDATA_FIFO_HEAD     = S_AXI_RDATA;
    assign S_AXI_RDATA_FIFO_NONEMPTY = S_AXI_RVALID;

    assign ram_waddr   = active_waddr[ADDR_WIDTH-1:0];
    assign ram_wdata   = S_AXI_WDATA;
    assign ram_we_mask = S_AXI_WSTRB;
    assign ram_we      = w_fire;
    // 发射队列为空时直接将 S_AXI_ARADDR 送入 RAM，使 REGISTER_RDATA=0 实现单拍读延迟
    assign ram_raddr   = ri_empty ? S_AXI_ARADDR[ADDR_WIDTH-1:0] : ri_addr_q[ri_rd_ptr_q][ADDR_WIDTH-1:0];

    assign unused_attrs = &{1'b0, S_AXI_AWCACHE, S_AXI_AWPROT, S_AXI_AWQOS,
                            S_AXI_ARCACHE, S_AXI_ARPROT, S_AXI_ARQOS,
                            w_lock[w_rd_ptr], r_lock[r_rd_ptr]};

    // -------------------------------------------------------------------------
    // 时序逻辑：写通路、读描述符与读发射流水线
    // -------------------------------------------------------------------------
    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            w_rd_ptr        <= '0;
            w_wr_ptr        <= '0;
            w_count         <= '0;
            b_rd_ptr        <= '0;
            b_wr_ptr        <= '0;
            b_count         <= '0;
            r_rd_ptr        <= '0;
            r_wr_ptr        <= '0;
            r_count         <= '0;
            ri_rd_ptr_q     <= '0;
            ri_wr_ptr_q     <= '0;
            ri_count_q      <= '0;
            pipe1_valid_q   <= 1'b0;
            pipe1_id_q      <= '0;
            pipe1_last_q    <= 1'b0;
            r_fifo_last_q   <= '0;
            r_fifo_rd_ptr_q <= '0;
            r_fifo_wr_ptr_q <= '0;
            r_fifo_count_q  <= '0;
        end else begin
            // 写描述符队列更新
            case ({aw_fire, w_fire && w_last_expected})
                2'b10:   w_count <= w_count + p_cnt_w'(1);
                2'b01:   w_count <= w_count - p_cnt_w'(1);
                default: w_count <= w_count;
            endcase

            if (aw_fire) begin
                w_id[w_wr_ptr]    <= S_AXI_AWID;
                w_addr[w_wr_ptr]  <= (w_fire && w_use_new_aw && !w_last_expected) ?
                    burst_next_addr(S_AXI_AWADDR, S_AXI_AWADDR, S_AXI_AWLEN,
                                    S_AXI_AWSIZE, S_AXI_AWBURST) : S_AXI_AWADDR;
                w_start[w_wr_ptr] <= S_AXI_AWADDR;
                w_left[w_wr_ptr]  <= (w_fire && w_use_new_aw && !w_last_expected) ?
                    (S_AXI_AWLEN - 8'd1) : S_AXI_AWLEN;
                w_len[w_wr_ptr]   <= S_AXI_AWLEN;
                w_size[w_wr_ptr]  <= S_AXI_AWSIZE;
                w_burst[w_wr_ptr] <= S_AXI_AWBURST;
                w_lock[w_wr_ptr]  <= S_AXI_AWLOCK;
                w_wr_ptr          <= ptr_inc(w_wr_ptr);
            end

            if (w_fire) begin
                if (w_last_expected && !w_use_new_aw) begin
                    w_rd_ptr <= ptr_inc(w_rd_ptr);
                end else if (!w_use_new_aw) begin
                    w_addr[w_rd_ptr] <= burst_next_addr(
                        w_addr[w_rd_ptr], w_start[w_rd_ptr], w_len[w_rd_ptr],
                        w_size[w_rd_ptr], w_burst[w_rd_ptr]);
                    w_left[w_rd_ptr] <= w_left[w_rd_ptr] - 8'd1;
                end
            end

            // 写响应 FIFO 更新
            case ({b_push, b_fire})
                2'b10:   b_count <= b_count + p_cnt_w'(1);
                2'b01:   b_count <= b_count - p_cnt_w'(1);
                default: b_count <= b_count;
            endcase

            if (b_push) begin
                b_id[b_wr_ptr]   <= w_use_new_aw ? S_AXI_AWID : w_id[w_rd_ptr];
                b_resp[b_wr_ptr] <= (S_AXI_WLAST == w_last_expected) ? 2'b00 : 2'b10;
                b_wr_ptr         <= ptr_inc(b_wr_ptr);
            end
            if (b_fire) begin
                b_rd_ptr <= ptr_inc(b_rd_ptr);
            end

            // AXI 读在途事务计数与锁属性跟踪
            case ({ar_fire, r_fire && S_AXI_RLAST})
                2'b10:   r_count <= r_count + p_cnt_w'(1);
                2'b01:   r_count <= r_count - p_cnt_w'(1);
                default: r_count <= r_count;
            endcase

            if (ar_fire) begin
                r_lock[r_wr_ptr] <= S_AXI_ARLOCK;
                r_wr_ptr         <= ptr_inc(r_wr_ptr);
            end
            if (r_fire && S_AXI_RLAST) begin
                r_rd_ptr <= ptr_inc(r_rd_ptr);
            end

            // RAM 读发射队列更新（支持队列为空时的 0 拍旁路）
            if (ri_empty) begin
                if (ar_fire && (!ram_rd_can_issue || (S_AXI_ARLEN != 8'd0))) begin
                    ri_id_q[ri_wr_ptr_q]        <= S_AXI_ARID;
                    ri_addr_q[ri_wr_ptr_q]      <= ram_rd_can_issue ? ar_beat1_addr : S_AXI_ARADDR;
                    ri_next_addr_q[ri_wr_ptr_q] <= ram_rd_can_issue ? ar_beat2_addr : ar_beat1_addr;
                    ri_start_q[ri_wr_ptr_q]     <= S_AXI_ARADDR;
                    ri_left_q[ri_wr_ptr_q]      <= ram_rd_can_issue ? (S_AXI_ARLEN - 8'd1) : S_AXI_ARLEN;
                    ri_len_q[ri_wr_ptr_q]       <= S_AXI_ARLEN;
                    ri_size_q[ri_wr_ptr_q]      <= S_AXI_ARSIZE;
                    ri_burst_q[ri_wr_ptr_q]     <= S_AXI_ARBURST;
                    ri_wr_ptr_q                 <= ptr_inc(ri_wr_ptr_q);
                    ri_count_q                  <= p_cnt_w'(1);
                end
            end else begin
                case ({ar_fire, ram_rd_issue && issue_last})
                    2'b10:   ri_count_q <= ri_count_q + p_cnt_w'(1);
                    2'b01:   ri_count_q <= ri_count_q - p_cnt_w'(1);
                    default: ri_count_q <= ri_count_q;
                endcase

                if (ar_fire) begin
                    ri_id_q[ri_wr_ptr_q]        <= S_AXI_ARID;
                    ri_addr_q[ri_wr_ptr_q]      <= S_AXI_ARADDR;
                    ri_next_addr_q[ri_wr_ptr_q] <= ar_beat1_addr;
                    ri_start_q[ri_wr_ptr_q]     <= S_AXI_ARADDR;
                    ri_left_q[ri_wr_ptr_q]      <= S_AXI_ARLEN;
                    ri_len_q[ri_wr_ptr_q]       <= S_AXI_ARLEN;
                    ri_size_q[ri_wr_ptr_q]      <= S_AXI_ARSIZE;
                    ri_burst_q[ri_wr_ptr_q]     <= S_AXI_ARBURST;
                    ri_wr_ptr_q                 <= ptr_inc(ri_wr_ptr_q);
                end

                if (ram_rd_issue) begin
                    if (issue_last) begin
                        ri_rd_ptr_q <= ptr_inc(ri_rd_ptr_q);
                    end else begin
                        ri_addr_q[ri_rd_ptr_q]      <= ri_next_addr_q[ri_rd_ptr_q];
                        ri_next_addr_q[ri_rd_ptr_q] <= ri_adv_next_addr;
                        ri_left_q[ri_rd_ptr_q]      <= ri_left_q[ri_rd_ptr_q] - 8'd1;
                    end
                end
            end

            // 第 1 级读响应流水线：与同步 RAM 的 1 拍读出延迟严格对齐
            pipe1_valid_q <= ram_rd_issue;
            if (ram_rd_issue) begin
                pipe1_id_q   <= issue_id;
                pipe1_last_q <= issue_last;
            end

            // 读响应缓冲 FIFO：吸收 RREADY 反压，保证直通与缓冲顺序一致
            case (r_fifo_op)
                2'b10: begin
                    r_fifo_data_q[r_fifo_wr_ptr_q] <= resp_data;
                    r_fifo_id_q[r_fifo_wr_ptr_q]   <= resp_id;
                    r_fifo_last_q[r_fifo_wr_ptr_q] <= resp_last;
                    r_fifo_wr_ptr_q                <= r_fifo_wr_ptr_q + p_rfifo_ptr_w'(1);
                    r_fifo_count_q                 <= r_fifo_count_q + p_rfifo_cnt_w'(1);
                end
                2'b01: begin
                    r_fifo_rd_ptr_q <= r_fifo_rd_ptr_q + p_rfifo_ptr_w'(1);
                    r_fifo_count_q  <= r_fifo_count_q - p_rfifo_cnt_w'(1);
                end
                2'b11: begin
                    r_fifo_data_q[r_fifo_wr_ptr_q] <= resp_data;
                    r_fifo_id_q[r_fifo_wr_ptr_q]   <= resp_id;
                    r_fifo_last_q[r_fifo_wr_ptr_q] <= resp_last;
                    r_fifo_wr_ptr_q                <= r_fifo_wr_ptr_q + p_rfifo_ptr_w'(1);
                    r_fifo_rd_ptr_q                <= r_fifo_rd_ptr_q + p_rfifo_ptr_w'(1);
                end
                default: begin
                end
            endcase
        end
    end

endmodule

`default_nettype wire
