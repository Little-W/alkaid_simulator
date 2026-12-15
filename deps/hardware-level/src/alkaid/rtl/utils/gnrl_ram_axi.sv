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
 */

`include "defines.svh"
`timescale 1ns/1ps
`default_nettype none

// ============================================================================
// 模块名称：gnrl_ram_axi
// 功能说明：原生 AXI4-Full 片上 RAM 从端控制器
//   1. AW/W/B 与 AR/R 通道使用独立描述符队列，消除 AWVALID/BREADY -> WREADY 组合直通
//   2. 采用无乘法器的分段 AXI4 WRAP/INCR 突发地址递推，降低面积开销并保持读通道零气泡
//   3. 保留顶层伪双端口存储阵列 mem_r（无异步复位）与仿真镜像加载接口，匹配块 RAM 综合推断模板
// ============================================================================
module gnrl_ram_axi #(
    parameter integer ADDR_WIDTH         = 16,          // 存储体字节地址宽度
    parameter integer DATA_WIDTH         = 32,          // 存储体数据位宽
    parameter bit     INIT_MEM           = 1'b1,        // 是否初始化内存
    parameter         INIT_FILE          = "prog.mem",  // 初始化文件路径
    parameter integer C_S_AXI_ID_WIDTH   = 4,           // AXI4 事务 ID 位宽
    parameter integer C_S_AXI_DATA_WIDTH = 32,          // AXI4 数据位宽
    parameter integer C_S_AXI_ADDR_WIDTH = 16,          // AXI4 地址位宽
    parameter integer OUTSTANDING_DEPTH  = 4            // 未完成事务队列深度
) (
    input  wire                              S_AXI_ACLK,     // AXI 时钟
    input  wire                              S_AXI_ARESETN,  // AXI 低有效异步复位

    // ---------------- AXI4-Full 写通道 ----------------
    input  wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_AWID,     // 写地址 ID
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,   // 写起始字节地址
    input  wire [7:0]                        S_AXI_AWLEN,    // 写突发长度（拍数 - 1）
    input  wire [2:0]                        S_AXI_AWSIZE,   // 写单拍字节数编码
    input  wire [1:0]                        S_AXI_AWBURST,  // 写突发类型
    input  wire                              S_AXI_AWLOCK,   // 写独占锁标志
    input  wire [3:0]                        S_AXI_AWCACHE,  // 写缓存属性
    input  wire [2:0]                        S_AXI_AWPROT,   // 写保护属性
    input  wire [3:0]                        S_AXI_AWQOS,    // 写服务质量
    input  wire                              S_AXI_AWVALID,  // 写地址有效
    output wire                              S_AXI_AWREADY,  // 写地址就绪
    input  wire [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,    // 写数据
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,    // 写字节掩码
    input  wire                              S_AXI_WLAST,    // 写突发末拍标志
    input  wire                              S_AXI_WVALID,   // 写数据有效
    output wire                              S_AXI_WREADY,   // 写数据就绪
    output wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_BID,      // 写响应 ID
    output wire [1:0]                        S_AXI_BRESP,    // 写响应状态
    output wire                              S_AXI_BVALID,   // 写响应有效
    input  wire                              S_AXI_BREADY,   // 写响应就绪

    // ---------------- AXI4-Full 读通道 ----------------
    input  wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_ARID,     // 读地址 ID
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,   // 读起始字节地址
    input  wire [7:0]                        S_AXI_ARLEN,    // 读突发长度（拍数 - 1）
    input  wire [2:0]                        S_AXI_ARSIZE,   // 读单拍字节数编码
    input  wire [1:0]                        S_AXI_ARBURST,  // 读突发类型
    input  wire                              S_AXI_ARLOCK,   // 读独占锁标志
    input  wire [3:0]                        S_AXI_ARCACHE,  // 读缓存属性
    input  wire [2:0]                        S_AXI_ARPROT,   // 读保护属性
    input  wire [3:0]                        S_AXI_ARQOS,    // 读服务质量
    input  wire                              S_AXI_ARVALID,  // 读地址有效
    output wire                              S_AXI_ARREADY,  // 读地址就绪
    output wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_RID,      // 读数据 ID
    output wire [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,    // 读返回数据
    output wire [1:0]                        S_AXI_RRESP,    // 读响应状态
    output wire                              S_AXI_RLAST,    // 读突发末拍标志
    output wire                              S_AXI_RVALID,   // 读数据有效
    input  wire                              S_AXI_RREADY    // 读数据就绪
);

    // ========================================================================
    // 1. 局部参数与队列状态寄存器定义
    // ========================================================================
    localparam integer DATA_BYTES  = C_S_AXI_DATA_WIDTH / 8;
    localparam integer ADDR_LSB    = $clog2(DATA_BYTES);
    localparam integer PTR_WIDTH   = (OUTSTANDING_DEPTH <= 2) ? 1 : $clog2(OUTSTANDING_DEPTH);
    localparam integer COUNT_WIDTH = $clog2(OUTSTANDING_DEPTH + 1);
    localparam integer MEM_DEPTH   = (1 << (ADDR_WIDTH - ADDR_LSB));
    localparam logic [PTR_WIDTH-1:0]   LAST_PTR   = PTR_WIDTH'(OUTSTANDING_DEPTH - 1);
    localparam logic [COUNT_WIDTH-1:0] FULL_COUNT = COUNT_WIDTH'(OUTSTANDING_DEPTH);

    // 写描述符队列（W 拍严格按 AW 入队顺序消费）
    logic [C_S_AXI_ID_WIDTH-1:0]   w_id       [0:OUTSTANDING_DEPTH-1];
    logic [C_S_AXI_ADDR_WIDTH-1:0] w_addr     [0:OUTSTANDING_DEPTH-1];
    logic [7:0]                    w_left     [0:OUTSTANDING_DEPTH-1];
    logic [OUTSTANDING_DEPTH-1:0]  w_last_q;   // 预计算写突发末拍标志，避免 WREADY 路径做 8 位比较
    logic [3:0]                    w_wrap_len [0:OUTSTANDING_DEPTH-1]; // AXI4 WRAP 仅支持 len=1/3/7/15
    logic [1:0]                    w_size     [0:OUTSTANDING_DEPTH-1]; // 32/64 位总线仅需 size[1:0]
    logic [1:0]                    w_burst    [0:OUTSTANDING_DEPTH-1];
    logic [PTR_WIDTH-1:0]          w_rd_ptr;
    logic [PTR_WIDTH-1:0]          w_wr_ptr;
    logic [COUNT_WIDTH-1:0]        w_count;

    // 读描述符队列
    logic [C_S_AXI_ID_WIDTH-1:0]   r_id       [0:OUTSTANDING_DEPTH-1];
    logic [C_S_AXI_ADDR_WIDTH-1:0] r_addr     [0:OUTSTANDING_DEPTH-1];
    logic [7:0]                    r_left     [0:OUTSTANDING_DEPTH-1];
    logic [OUTSTANDING_DEPTH-1:0]  r_last_q;   // 预计算读突发末拍标志
    logic [3:0]                    r_wrap_len [0:OUTSTANDING_DEPTH-1];
    logic [1:0]                    r_size     [0:OUTSTANDING_DEPTH-1];
    logic [1:0]                    r_burst    [0:OUTSTANDING_DEPTH-1];
    logic [PTR_WIDTH-1:0]          r_rd_ptr;
    logic [PTR_WIDTH-1:0]          r_wr_ptr;
    logic [COUNT_WIDTH-1:0]        r_count;

    // 仅对当前活跃队头读突发寄存下一拍地址（单寄存器替代整组 r_next_addr 阵列）
    logic [C_S_AXI_ADDR_WIDTH-1:0] r_head_next_addr_q;

    // 写响应 FIFO（BRESP 仅可能为 OKAY=2'b00 或 SLVERR=2'b10，仅存 1 位错误标志）
    logic [C_S_AXI_ID_WIDTH-1:0]   b_id       [0:OUTSTANDING_DEPTH-1];
    logic [OUTSTANDING_DEPTH-1:0]  b_err;
    logic [PTR_WIDTH-1:0]          b_rd_ptr;
    logic [PTR_WIDTH-1:0]          b_wr_ptr;
    logic [COUNT_WIDTH-1:0]        b_count;

    // 同步 BRAM 读出有效标志与读数据打拍寄存器
    logic                          r_data_valid;
    logic [DATA_WIDTH-1:0]         ram_rdata;

    // 保留顶层 mem_r 存储阵列与 INIT_MEM/INIT_FILE 初始化接口以兼容仿真镜像加载
    logic [DATA_WIDTH-1:0]         mem_r [0:MEM_DEPTH-1];
    integer                        i;

`ifndef SYNTHESIS
    integer                        init_fd;
    initial begin
        if (INIT_MEM) begin
            init_fd = $fopen(INIT_FILE, "r");
            if (init_fd != 0) begin
                $fclose(init_fd);
                $readmemh(INIT_FILE, mem_r);
            end else begin
                $display("WARNING: %m could not open %s, skip RAM init.", INIT_FILE);
            end
        end
    end
`endif

    // ========================================================================
    // 2. 辅助地址递推与指针递增函数
    // ========================================================================
    function automatic logic [PTR_WIDTH-1:0] ptr_inc(input logic [PTR_WIDTH-1:0] ptr);
        begin
            if (ptr == LAST_PTR) begin
                ptr_inc = '0;
            end else begin
                ptr_inc = ptr + 1'b1;
            end
        end
    endfunction

    // 无乘法器的分段 AXI4 突发地址递推：
    // wrap_len<=15 且 size<=3 时最大 WRAP 边界为 128B（低 7 位），故仅低 7 位参与步进加法与 WRAP 回绕，
    // 高位与低 7 位并行预加 1 并按低位进位选择（FIXED/WRAP 高位保持不变），缩短 CARRY4 链并消除高位掩码 LUT。
    function automatic logic [C_S_AXI_ADDR_WIDTH-1:0] burst_next_addr(
        input logic [C_S_AXI_ADDR_WIDTH-1:0] current,
        input logic [3:0]                    wrap_len,
        input logic [1:0]                    size,
        input logic [1:0]                    burst
    );
        logic [3:0]                    low_step;
        logic [7:0]                    low_sum;
        logic [6:0]                    low_wrap_mask;
        logic [6:0]                    low_next;
        logic [C_S_AXI_ADDR_WIDTH-1:0] hi_cur;
        logic [C_S_AXI_ADDR_WIDTH-1:0] hi_inc;
        logic [C_S_AXI_ADDR_WIDTH-1:0] hi_next;
        logic                          is_incr;
        begin
            low_step      = 4'd1 << size;
            low_sum       = {1'b0, current[6:0]} + {4'd0, low_step};
            low_wrap_mask = ({3'd0, wrap_len} << size) | ({3'd0, low_step} - 7'd1);
            case (burst)
                2'b00:   low_next = current[6:0]; // FIXED
                2'b10:   low_next = (current[6:0] & ~low_wrap_mask) | (low_sum[6:0] & low_wrap_mask); // WRAP
                default: low_next = low_sum[6:0]; // INCR
            endcase

            is_incr         = (burst != 2'b00) && (burst != 2'b10);
            hi_cur          = current >> 7;
            hi_inc          = hi_cur + {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1};
            hi_next         = (is_incr && low_sum[7]) ? hi_inc : hi_cur;
            burst_next_addr = (hi_next << 7) | {{(C_S_AXI_ADDR_WIDTH-7){1'b0}}, low_next};
        end
    endfunction

    // ========================================================================
    // 3. 组合握手信号与读写地址生成
    // ========================================================================
    logic                          aw_fire;
    logic                          ar_fire;
    logic                          b_fire;
    logic                          r_fire;
    logic                          w_last_expected;
    logic                          w_fire;
    logic                          write_response_push;
    logic                          r_last;
    logic                          r_issue_from_new;
    logic                          r_issue_from_head;
    logic                          r_issue;
    logic [C_S_AXI_ADDR_WIDTH-1:0] r_issue_addr;
    logic [3:0]                    r_issue_wrap_len;
    logic [1:0]                    r_issue_size;
    logic [1:0]                    r_issue_burst;
    logic [ADDR_WIDTH-ADDR_LSB-1:0] w_word_addr;
    logic [ADDR_WIDTH-ADDR_LSB-1:0] r_word_addr;
    logic                          unused_axi_attrs;

    assign aw_fire             = S_AXI_AWVALID && S_AXI_AWREADY;
    assign ar_fire             = S_AXI_ARVALID && S_AXI_ARREADY;
    assign b_fire              = S_AXI_BVALID  && S_AXI_BREADY;
    assign r_fire              = r_data_valid  && S_AXI_RREADY;

    assign w_last_expected     = (w_count != 0) && w_last_q[w_rd_ptr];
    assign w_fire              = S_AXI_WVALID && S_AXI_WREADY;
    assign write_response_push = w_fire && w_last_expected;

    assign r_last              = (r_count != 0) && r_last_q[r_rd_ptr];
    // 末拍消费同时接受新 AR 时直接下发新地址至 BRAM，保持单拍取指吞吐不降
    assign r_issue_from_new    = ar_fire && ((r_count == 0) || (r_fire && r_last));
    assign r_issue_from_head   = (r_count != 0) && !(r_fire && r_last);
    assign r_issue             = (!r_data_valid || r_fire) &&
                                 (r_issue_from_new || r_issue_from_head);

    assign r_issue_addr        = r_issue_from_new ? S_AXI_ARADDR :
                                 (r_fire          ? r_head_next_addr_q : r_addr[r_rd_ptr]);
    assign r_issue_wrap_len    = r_issue_from_new ? S_AXI_ARLEN[3:0]  : r_wrap_len[r_rd_ptr];
    assign r_issue_size        = r_issue_from_new ? S_AXI_ARSIZE[1:0] : r_size[r_rd_ptr];
    assign r_issue_burst       = r_issue_from_new ? S_AXI_ARBURST     : r_burst[r_rd_ptr];

    assign w_word_addr         = w_addr[w_rd_ptr][ADDR_WIDTH-1:ADDR_LSB];
    assign r_word_addr         = r_issue_addr[ADDR_WIDTH-1:ADDR_LSB];

    // 显式吸收未使用的 AXI 属性位，保持 Verilator lint 清洁
    assign unused_axi_attrs    = &{
        1'b0,
        S_AXI_AWLOCK, S_AXI_AWCACHE, S_AXI_AWPROT, S_AXI_AWQOS, S_AXI_AWSIZE[2],
        S_AXI_ARLOCK, S_AXI_ARCACHE, S_AXI_ARPROT, S_AXI_ARQOS, S_AXI_ARSIZE[2]
    };

    // 所有握手 READY 信号均仅依赖已寄存状态，彻底消除 AWVALID/BREADY -> WREADY 组合路径
    assign S_AXI_AWREADY = (w_count < FULL_COUNT);
    assign S_AXI_ARREADY = (r_count < FULL_COUNT);
    assign S_AXI_WREADY  = (w_count != 0) && (!w_last_q[w_rd_ptr] || (b_count < FULL_COUNT));

    assign S_AXI_BVALID  = (b_count != 0);
    assign S_AXI_BID     = b_id[b_rd_ptr];
    assign S_AXI_BRESP   = {b_err[b_rd_ptr], 1'b0};

    assign S_AXI_RVALID  = r_data_valid;
    assign S_AXI_RID     = r_id[r_rd_ptr];
    assign S_AXI_RDATA   = ram_rdata;
    assign S_AXI_RRESP   = 2'b00;
    assign S_AXI_RLAST   = r_last;

    // ========================================================================
    // 4. 伪双端口同步读写存储体（无异步复位以匹配综合工具块 RAM 推导模板）
    // ========================================================================
    always_ff @(posedge S_AXI_ACLK) begin
        if (w_fire) begin
            for (i = 0; i < DATA_BYTES; i = i + 1) begin
                if (S_AXI_WSTRB[i]) begin
                    mem_r[w_word_addr][i*8+:8] <= S_AXI_WDATA[i*8+:8];
                end
            end
        end
    end

    always_ff @(posedge S_AXI_ACLK) begin
        if (r_issue) begin
            ram_rdata <= mem_r[r_word_addr];
        end
    end

    // ========================================================================
    // 5. 描述符队列与响应 FIFO 主时序逻辑
    // ========================================================================
    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            w_rd_ptr           <= '0;
            w_wr_ptr           <= '0;
            w_count            <= '0;
            w_last_q           <= '0;
            r_rd_ptr           <= '0;
            r_wr_ptr           <= '0;
            r_count            <= '0;
            r_last_q           <= '0;
            r_data_valid       <= 1'b0;
            r_head_next_addr_q <= '0;
            b_rd_ptr           <= '0;
            b_wr_ptr           <= '0;
            b_count            <= '0;
            b_err              <= '0;
        end else begin
            if (r_issue) begin
                r_data_valid       <= 1'b1;
                r_head_next_addr_q <= burst_next_addr(
                    r_issue_addr, r_issue_wrap_len, r_issue_size, r_issue_burst);
            end else if (r_fire) begin
                r_data_valid <= 1'b0;
            end

            // 写描述符队列更新
            case ({aw_fire, write_response_push})
                2'b10:   w_count <= w_count + 1'b1;
                2'b01:   w_count <= w_count - 1'b1;
                default: w_count <= w_count;
            endcase
            if (aw_fire) begin
                w_id[w_wr_ptr]       <= S_AXI_AWID;
                w_addr[w_wr_ptr]     <= S_AXI_AWADDR;
                w_left[w_wr_ptr]     <= S_AXI_AWLEN;
                w_last_q[w_wr_ptr]   <= (S_AXI_AWLEN == 8'd0);
                w_wrap_len[w_wr_ptr] <= S_AXI_AWLEN[3:0];
                w_size[w_wr_ptr]     <= S_AXI_AWSIZE[1:0];
                w_burst[w_wr_ptr]    <= S_AXI_AWBURST;
                w_wr_ptr             <= ptr_inc(w_wr_ptr);
            end
            if (w_fire) begin
                if (w_last_expected) begin
                    w_rd_ptr <= ptr_inc(w_rd_ptr);
                end else begin
                    w_addr[w_rd_ptr]   <= burst_next_addr(
                        w_addr[w_rd_ptr], w_wrap_len[w_rd_ptr],
                        w_size[w_rd_ptr], w_burst[w_rd_ptr]);
                    w_left[w_rd_ptr]   <= w_left[w_rd_ptr] - 8'd1;
                    w_last_q[w_rd_ptr] <= (w_left[w_rd_ptr] == 8'd1);
                end
            end

            // 读描述符队列更新
            case ({ar_fire, r_fire && r_last})
                2'b10:   r_count <= r_count + 1'b1;
                2'b01:   r_count <= r_count - 1'b1;
                default: r_count <= r_count;
            endcase
            if (ar_fire) begin
                r_id[r_wr_ptr]       <= S_AXI_ARID;
                r_addr[r_wr_ptr]     <= S_AXI_ARADDR;
                r_left[r_wr_ptr]     <= S_AXI_ARLEN;
                r_last_q[r_wr_ptr]   <= (S_AXI_ARLEN == 8'd0);
                r_wrap_len[r_wr_ptr] <= S_AXI_ARLEN[3:0];
                r_size[r_wr_ptr]     <= S_AXI_ARSIZE[1:0];
                r_burst[r_wr_ptr]    <= S_AXI_ARBURST;
                r_wr_ptr             <= ptr_inc(r_wr_ptr);
            end
            if (r_fire) begin
                if (r_last) begin
                    r_rd_ptr <= ptr_inc(r_rd_ptr);
                end else begin
                    r_addr[r_rd_ptr]   <= r_head_next_addr_q;
                    r_left[r_rd_ptr]   <= r_left[r_rd_ptr] - 8'd1;
                    r_last_q[r_rd_ptr] <= (r_left[r_rd_ptr] == 8'd1);
                end
            end

            // 写响应 FIFO 更新
            case ({write_response_push, b_fire})
                2'b10:   b_count <= b_count + 1'b1;
                2'b01:   b_count <= b_count - 1'b1;
                default: b_count <= b_count;
            endcase
            if (write_response_push) begin
                b_id[b_wr_ptr]  <= w_id[w_rd_ptr];
                b_err[b_wr_ptr] <= (S_AXI_WLAST != w_last_expected);
                b_wr_ptr        <= ptr_inc(b_wr_ptr);
            end
            if (b_fire) begin
                b_rd_ptr <= ptr_inc(b_rd_ptr);
            end
        end
    end

endmodule

`default_nettype wire
