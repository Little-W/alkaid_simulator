/*
 The MIT License (MIT)

 Copyright (c) 2026 Yusen Wang

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.
 */

`timescale 1ns/1ps
`default_nettype none

// ============================================================================
// 模块名称：ddr_sim_axi_controller
// 功能说明：稀疏存储 AXI4-Full DDR 行为级仿真从端控制器
//   1. 默认提供 2 GiB 地址空间，底层在仿真宏保护内采用关联数组按写分配，未写位置返回 0
//   2. ENABLE_DDR_TIMING=0 时退化为固定 1 拍响应的大容量 RAM 模型；
//      ENABLE_DDR_TIMING=1 时采用 Open-Page 模型模拟 Bank 命中（tCL）、关闭（tRCD+tCL）
//      与行冲突（tRP+tRCD+tCL）及连续拍间隔（tCCD）
//   3. 串行受理单个读突发与单个写突发，保持确定性的 AXI 事务顺序
// ============================================================================
module ddr_sim_axi_controller #(
    parameter int          C_S_AXI_ID_WIDTH   = 4,                              // AXI4 事务 ID 位宽
    parameter int          C_S_AXI_DATA_WIDTH = 64,                             // AXI4 数据位宽
    parameter int          C_S_AXI_ADDR_WIDTH = 64,                             // AXI4 地址位宽
    parameter logic [63:0] BASE_ADDR          = 64'h0000_0010_0000_0000,        // 存储基地址
    parameter logic [63:0] MEMORY_BYTES       = 64'd2 * 1024 * 1024 * 1024,     // 地址空间字节容量
    parameter bit          ENABLE_DDR_TIMING  = 1'b1,                           // 是否启用 DDR 时序模型
    parameter int unsigned BANK_COUNT         = 8,                              // Bank 数量（2 的幂）
    parameter int unsigned ROW_BYTES          = 8192,                           // 单行字节数（2 的幂）
    parameter int unsigned DDR_T_RCD          = 6,                              // 行激活到列访问延迟
    parameter int unsigned DDR_T_CL           = 6,                              // 列访问潜伏期
    parameter int unsigned DDR_T_RP           = 6,                              // 预充电延迟
    parameter int unsigned DDR_T_CCD          = 2                               // 同行连续列访问间隔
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
    input  wire [C_S_AXI_DATA_WIDTH/8-1:0]   S_AXI_WSTRB,    // 写字节掩码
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
    // 1. 局部参数、稀疏存储体与内部状态寄存器定义
    // ========================================================================
    localparam int unsigned BYTE_LANES       = C_S_AXI_DATA_WIDTH / 8;
    localparam int unsigned BYTE_SHIFT       = $clog2(BYTE_LANES);
    localparam int unsigned BANK_BITS        = (BANK_COUNT <= 1) ? 1 : $clog2(BANK_COUNT);
    localparam int unsigned ROW_SHIFT        = $clog2(ROW_BYTES);
    localparam logic [63:0] MAX_MEMORY_BYTES = 64'd16 * 1024 * 1024 * 1024;

    // 关联数组仅在仿真模式下生效，综合阶段保持确定性的零读占位壳
`ifndef SYNTHESIS
`ifdef ALKAID_ENABLE_LINUX_SOC
    // Linux SoC 仿真采用 128MB 定长平坦数组：O(1) 直接索引提速且原生兼容 Verilator --savable 快照
    localparam int unsigned FLAT_WORDS = (128 * 1024 * 1024) / BYTE_LANES;
    logic [C_S_AXI_DATA_WIDTH-1:0] flat_mem [0:FLAT_WORDS-1];
`else
    logic [C_S_AXI_DATA_WIDTH-1:0] sparse_mem [longint unsigned];
`endif
`endif

    // Bank Open-Page 状态寄存器
    logic [BANK_COUNT-1:0]           bank_open_q;
    logic [63:0]                     bank_row_q [0:BANK_COUNT-1];

    // 写通道事务与延迟状态寄存器
    logic                            w_active_q;
    logic [C_S_AXI_ID_WIDTH-1:0]     w_id_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0]   w_addr_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0]   w_start_q;
    logic [7:0]                      w_len_q;
    logic [7:0]                      w_left_q;
    logic [2:0]                      w_size_q;
    logic [1:0]                      w_burst_q;
    logic [15:0]                     w_response_latency_q;
    logic                            w_error_q;

    // 写响应通道状态寄存器
    logic                            b_pending_q;
    logic [15:0]                     b_wait_q;
    logic                            b_valid_q;
    logic [C_S_AXI_ID_WIDTH-1:0]     b_id_q;
    logic [1:0]                      b_resp_q;

    // 读通道事务与输出打拍寄存器
    logic                            r_active_q;
    logic [C_S_AXI_ID_WIDTH-1:0]     r_id_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0]   r_addr_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0]   r_start_q;
    logic [7:0]                      r_len_q;
    logic [7:0]                      r_left_q;
    logic [2:0]                      r_size_q;
    logic [1:0]                      r_burst_q;
    logic [15:0]                     r_wait_q;
    logic                            r_valid_q;
    logic [C_S_AXI_ID_WIDTH-1:0]     r_id_response_q;
    logic [C_S_AXI_DATA_WIDTH-1:0]   r_data_q;
    logic [1:0]                      r_resp_q;
    logic                            r_last_q;

    // ========================================================================
    // 2. 地址解码、突发递推与 DDR 时序计算辅助函数
    // ========================================================================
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
                    wrap_bytes      = ({{(C_S_AXI_ADDR_WIDTH-8){1'b0}}, len} + 1'b1) << size;
                    wrap_base       = start & ~(wrap_bytes - 1'b1);
                    burst_next_addr = ((candidate & ~(wrap_bytes - 1'b1)) != wrap_base) ?
                                      wrap_base : candidate;
                end
                default: burst_next_addr = candidate;
            endcase
        end
    endfunction

    function automatic logic [63:0] address_offset(input logic [C_S_AXI_ADDR_WIDTH-1:0] addr);
        logic [63:0] full_addr;
        begin
            full_addr      = addr;
            address_offset = full_addr - BASE_ADDR;
        end
    endfunction

    function automatic logic address_in_range(input logic [C_S_AXI_ADDR_WIDTH-1:0] addr);
        logic [63:0] full_addr;
        begin
            full_addr        = addr;
            address_in_range = (full_addr >= BASE_ADDR) &&
                               ((full_addr - BASE_ADDR) < MEMORY_BYTES);
        end
    endfunction

    function automatic logic [BANK_BITS-1:0] address_bank(input logic [C_S_AXI_ADDR_WIDTH-1:0] addr);
        logic [63:0] offset;
        begin
            offset       = address_offset(addr);
            // BANK_COUNT 为 2 的幂，直接截取行偏移之上的低 BANK_BITS 位作为 Bank 索引
            address_bank = BANK_BITS'(offset >> ROW_SHIFT);
        end
    endfunction

    function automatic logic [63:0] address_row(input logic [C_S_AXI_ADDR_WIDTH-1:0] addr);
        logic [63:0] offset;
        begin
            offset      = address_offset(addr);
            address_row = offset >> (ROW_SHIFT + BANK_BITS);
        end
    endfunction

    function automatic logic [15:0] first_access_latency(input logic [C_S_AXI_ADDR_WIDTH-1:0] addr);
        logic [BANK_BITS-1:0] bank;
        logic [63:0]          row;
        begin
            if (!ENABLE_DDR_TIMING) begin
                first_access_latency = 16'd1;
            end else begin
                bank = address_bank(addr);
                row  = address_row(addr);
                if (bank_open_q[bank] && (bank_row_q[bank] == row)) begin
                    first_access_latency = 16'(DDR_T_CL);
                end else if (bank_open_q[bank]) begin
                    first_access_latency = 16'(DDR_T_RP + DDR_T_RCD + DDR_T_CL);
                end else begin
                    first_access_latency = 16'(DDR_T_RCD + DDR_T_CL);
                end
            end
        end
    endfunction

    function automatic logic [15:0] next_beat_latency();
        begin
            next_beat_latency = ENABLE_DDR_TIMING ? 16'(DDR_T_CCD) : 16'd1;
        end
    endfunction

    function automatic longint unsigned word_key(input logic [C_S_AXI_ADDR_WIDTH-1:0] addr);
        begin
            word_key = address_offset(addr) >> BYTE_SHIFT;
        end
    endfunction

    function automatic logic [C_S_AXI_DATA_WIDTH-1:0] merge_wstrb(
        input logic [C_S_AXI_DATA_WIDTH-1:0] old_data,
        input logic [C_S_AXI_DATA_WIDTH-1:0] new_data,
        input logic [BYTE_LANES-1:0]         strb
    );
        integer byte_idx;
        begin
            merge_wstrb = old_data;
            for (byte_idx = 0; byte_idx < BYTE_LANES; byte_idx = byte_idx + 1) begin
                if (strb[byte_idx]) begin
                    merge_wstrb[byte_idx*8 +: 8] = new_data[byte_idx*8 +: 8];
                end
            end
        end
    endfunction

    function automatic logic [C_S_AXI_DATA_WIDTH-1:0] memory_read(input logic [C_S_AXI_ADDR_WIDTH-1:0] addr);
`ifndef SYNTHESIS
        longint unsigned key;
`endif
        begin
            if (!address_in_range(addr)) begin
                memory_read = '0;
            end else begin
`ifndef SYNTHESIS
                key = word_key(addr);
`ifdef ALKAID_ENABLE_LINUX_SOC
                memory_read = (key < FLAT_WORDS) ? flat_mem[int'(key)] : '0;
`else
                memory_read = (sparse_mem.exists(key) != 0) ? sparse_mem[key] : '0;
`endif
`else
                // 仅用于仿真目标，综合阶段返回确定性零值占位
                memory_read = '0;
`endif
            end
        end
    endfunction

    // ========================================================================
    // 3. 组合握手信号与 AXI4 输出端口驱动
    // ========================================================================
    logic aw_fire;
    logic w_fire;
    logic ar_fire;
    logic b_fire;
    logic r_fire;
    logic w_last_expected;
    logic unused_attrs;

    assign aw_fire         = S_AXI_AWVALID && S_AXI_AWREADY;
    assign w_fire          = S_AXI_WVALID  && S_AXI_WREADY;
    assign ar_fire         = S_AXI_ARVALID && S_AXI_ARREADY;
    assign b_fire          = S_AXI_BVALID  && S_AXI_BREADY;
    assign r_fire          = S_AXI_RVALID  && S_AXI_RREADY;
    assign w_last_expected = (w_left_q == 8'd0);

    assign S_AXI_AWREADY = !w_active_q && !b_pending_q && !b_valid_q;
    assign S_AXI_WREADY  = w_active_q && !b_pending_q && !b_valid_q;
    assign S_AXI_BID     = b_id_q;
    assign S_AXI_BRESP   = b_resp_q;
    assign S_AXI_BVALID  = b_valid_q;

    assign S_AXI_ARREADY = !r_active_q && !r_valid_q;
    assign S_AXI_RID     = r_id_response_q;
    assign S_AXI_RDATA   = r_data_q;
    assign S_AXI_RRESP   = r_resp_q;
    assign S_AXI_RLAST   = r_last_q;
    assign S_AXI_RVALID  = r_valid_q;

    // 显式吸收保留的协议属性位，保持 lint 清洁
    assign unused_attrs  = &{
        1'b0,
        S_AXI_AWLOCK, S_AXI_AWCACHE, S_AXI_AWPROT, S_AXI_AWQOS,
        S_AXI_ARLOCK, S_AXI_ARCACHE, S_AXI_ARPROT, S_AXI_ARQOS
    };

    // ========================================================================
    // 4. 仿真参数合法性检查（保留在仿真宏保护内）
    // ========================================================================
    integer bank_index;
`ifndef SYNTHESIS
    // 仿真专用：从二进制镜像文件按字节加载至稀疏主存 sparse_mem
    // 按 64 位/总线字缓冲聚合写入，兼顾任意对齐与大镜像（如 Linux Image）加载速度
    task automatic load_binary_file(
        input string           filename,
        input longint unsigned base_addr
    );
        integer fd;
        integer ch;
        longint unsigned cur_addr;
        longint unsigned word_idx;
        longint unsigned cached_idx;
        bit              has_cached;
        int unsigned     lane;
        logic [C_S_AXI_DATA_WIDTH-1:0] cur_word;
        begin
            fd = $fopen(filename, "rb");
            if (fd == 0) begin
                $fatal(1, "ddr_sim_axi_controller: 无法打开镜像文件 %s", filename);
            end
            cur_addr   = base_addr;
            cached_idx = 64'd0;
            has_cached = 1'b0;
            cur_word   = '0;
            ch = $fgetc(fd);
            while (ch != -1) begin
                if ((cur_addr < BASE_ADDR) || ((cur_addr - BASE_ADDR) >= MEMORY_BYTES)) begin
                    $fclose(fd);
                    $fatal(1, "ddr_sim_axi_controller: 镜像地址 0x%016h 超出主存窗口 [0x%016h, 0x%016h)",
                           cur_addr, BASE_ADDR, BASE_ADDR + MEMORY_BYTES);
                end
                word_idx = (cur_addr - BASE_ADDR) >> BYTE_SHIFT;
                lane     = int'(cur_addr[BYTE_SHIFT-1:0]);
                if (!has_cached || (word_idx != cached_idx)) begin
                    if (has_cached) begin
`ifdef ALKAID_ENABLE_LINUX_SOC
                        if (cached_idx < FLAT_WORDS) flat_mem[int'(cached_idx)] = cur_word;
`else
                        sparse_mem[cached_idx] = cur_word;
`endif
                    end
                    cached_idx = word_idx;
                    has_cached = 1'b1;
`ifdef ALKAID_ENABLE_LINUX_SOC
                    cur_word   = (word_idx < FLAT_WORDS) ? flat_mem[int'(word_idx)] : '0;
`else
                    cur_word   = (sparse_mem.exists(word_idx) != 0) ? sparse_mem[word_idx] : '0;
`endif
                end
                cur_word[lane*8 +: 8] = ch[7:0];
                cur_addr = cur_addr + 64'd1;
                ch = $fgetc(fd);
            end
            if (has_cached) begin
`ifdef ALKAID_ENABLE_LINUX_SOC
                if (cached_idx < FLAT_WORDS) flat_mem[int'(cached_idx)] = cur_word;
`else
                sparse_mem[cached_idx] = cur_word;
`endif
            end
            $fclose(fd);
        end
    endtask

    // 仿真专用：读取指定物理地址处的 64 位字（用于 tohost 监测与调试校验）
    function automatic logic [63:0] sim_read_word64(input longint unsigned addr);
        longint unsigned key;
        logic [C_S_AXI_DATA_WIDTH-1:0] word_val;
        begin
            if ((addr < BASE_ADDR) || ((addr - BASE_ADDR) >= MEMORY_BYTES)) begin
                sim_read_word64 = 64'd0;
            end else begin
                key = (addr - BASE_ADDR) >> BYTE_SHIFT;
`ifdef ALKAID_ENABLE_LINUX_SOC
                word_val = (key < FLAT_WORDS) ? flat_mem[int'(key)] : '0;
`else
                word_val = (sparse_mem.exists(key) != 0) ? sparse_mem[key] : '0;
`endif
                sim_read_word64 = 64'(word_val);
            end
        end
    endfunction
`endif

`ifndef SYNTHESIS
    initial begin
        if ((BANK_COUNT & (BANK_COUNT - 1)) != 0) begin
            $fatal(1, "ddr_sim_axi_controller: BANK_COUNT must be a power of two");
        end
        if ((ROW_BYTES & (ROW_BYTES - 1)) != 0 || ROW_BYTES < BYTE_LANES) begin
            $fatal(1, "ddr_sim_axi_controller: ROW_BYTES must be a power of two and at least one bus word");
        end
        if (MEMORY_BYTES == 0 || MEMORY_BYTES > MAX_MEMORY_BYTES) begin
            $fatal(1, "ddr_sim_axi_controller: MEMORY_BYTES must be in 1..MAX_MEMORY_BYTES");
        end
    end
`endif

    // ========================================================================
    // 5. DDR 事务与时序状态机主时序逻辑
    // ========================================================================
    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            bank_open_q <= '0;
            for (bank_index = 0; bank_index < BANK_COUNT; bank_index = bank_index + 1) begin
                bank_row_q[bank_index] <= '0;
            end
            w_active_q           <= 1'b0;
            w_id_q               <= '0;
            w_addr_q             <= '0;
            w_start_q            <= '0;
            w_len_q              <= '0;
            w_left_q             <= '0;
            w_size_q             <= '0;
            w_burst_q            <= '0;
            w_response_latency_q <= 16'd1;
            w_error_q            <= 1'b0;
            b_pending_q          <= 1'b0;
            b_wait_q             <= '0;
            b_valid_q            <= 1'b0;
            b_id_q               <= '0;
            b_resp_q             <= 2'b00;
            r_active_q           <= 1'b0;
            r_id_q               <= '0;
            r_addr_q             <= '0;
            r_start_q            <= '0;
            r_len_q              <= '0;
            r_left_q             <= '0;
            r_size_q             <= '0;
            r_burst_q            <= '0;
            r_wait_q             <= '0;
            r_valid_q            <= 1'b0;
            r_id_response_q      <= '0;
            r_data_q             <= '0;
            r_resp_q             <= 2'b00;
            r_last_q             <= 1'b0;
        end else begin
            if (aw_fire) begin
                w_active_q                                <= 1'b1;
                w_id_q                                    <= S_AXI_AWID;
                w_addr_q                                  <= S_AXI_AWADDR;
                w_start_q                                 <= S_AXI_AWADDR;
                w_len_q                                   <= S_AXI_AWLEN;
                w_left_q                                  <= S_AXI_AWLEN;
                w_size_q                                  <= S_AXI_AWSIZE;
                w_burst_q                                 <= S_AXI_AWBURST;
                w_response_latency_q                      <= first_access_latency(S_AXI_AWADDR);
                w_error_q                                 <= !address_in_range(S_AXI_AWADDR);
                bank_open_q[address_bank(S_AXI_AWADDR)]   <= 1'b1;
                bank_row_q[address_bank(S_AXI_AWADDR)]    <= address_row(S_AXI_AWADDR);
            end

            if (ar_fire) begin
                r_active_q                                <= 1'b1;
                r_id_q                                    <= S_AXI_ARID;
                r_addr_q                                  <= S_AXI_ARADDR;
                r_start_q                                 <= S_AXI_ARADDR;
                r_len_q                                   <= S_AXI_ARLEN;
                r_left_q                                  <= S_AXI_ARLEN;
                r_size_q                                  <= S_AXI_ARSIZE;
                r_burst_q                                 <= S_AXI_ARBURST;
                r_wait_q                                  <= (first_access_latency(S_AXI_ARADDR) > 0) ?
                                                             (first_access_latency(S_AXI_ARADDR) - 16'd1) : 16'd0;
                bank_open_q[address_bank(S_AXI_ARADDR)]   <= 1'b1;
                bank_row_q[address_bank(S_AXI_ARADDR)]    <= address_row(S_AXI_ARADDR);
            end

            if (w_fire) begin
`ifndef SYNTHESIS
                if (address_in_range(w_addr_q)) begin
                    /* verilator lint_off BLKSEQ */
                    // 仿真稀疏内存同时支持 DPI-C 镜像加载（阻塞赋值），此处统一使用阻塞赋值以避免 BLKANDNBLK
`ifdef ALKAID_ENABLE_LINUX_SOC
                    if (word_key(w_addr_q) < FLAT_WORDS) begin
                        flat_mem[int'(word_key(w_addr_q))] = merge_wstrb(
                            memory_read(w_addr_q), S_AXI_WDATA, S_AXI_WSTRB);
                    end
`else
                    sparse_mem[word_key(w_addr_q)] = merge_wstrb(
                        memory_read(w_addr_q), S_AXI_WDATA, S_AXI_WSTRB);
`endif
                    /* verilator lint_on BLKSEQ */
                end
`endif
                if (w_last_expected) begin
                    w_active_q  <= 1'b0;
                    b_pending_q <= 1'b1;
                    b_wait_q    <= (w_response_latency_q > 0) ?
                                   (w_response_latency_q - 16'd1) : 16'd0;
                    b_id_q      <= w_id_q;
                    b_resp_q    <= (w_error_q || !address_in_range(w_addr_q) ||
                                    (S_AXI_WLAST != 1'b1)) ? 2'b10 : 2'b00;
                end else begin
                    w_addr_q  <= burst_next_addr(w_addr_q, w_start_q, w_len_q,
                                                 w_size_q, w_burst_q);
                    w_left_q  <= w_left_q - 8'd1;
                    w_error_q <= w_error_q || !address_in_range(w_addr_q);
                end
            end

            if (b_valid_q && b_fire) begin
                b_valid_q <= 1'b0;
            end
            if (!b_valid_q && b_pending_q) begin
                if (b_wait_q == 16'd0) begin
                    b_valid_q   <= 1'b1;
                    b_pending_q <= 1'b0;
                end else begin
                    b_wait_q <= b_wait_q - 16'd1;
                end
            end

            if (r_valid_q && r_fire) begin
                r_valid_q <= 1'b0;
                if (r_last_q) begin
                    r_active_q <= 1'b0;
                end else begin
                    r_addr_q <= burst_next_addr(r_addr_q, r_start_q, r_len_q,
                                                r_size_q, r_burst_q);
                    r_left_q <= r_left_q - 8'd1;
                    r_wait_q <= (next_beat_latency() > 0) ?
                                (next_beat_latency() - 16'd1) : 16'd0;
                end
            end else if (r_active_q && !r_valid_q) begin
                if (r_wait_q == 16'd0) begin
                    r_valid_q       <= 1'b1;
                    r_id_response_q <= r_id_q;
                    r_data_q        <= memory_read(r_addr_q);
                    r_resp_q        <= address_in_range(r_addr_q) ? 2'b00 : 2'b11;
                    r_last_q        <= (r_left_q == 8'd0);
                end else begin
                    r_wait_q <= r_wait_q - 16'd1;
                end
            end
        end
    end

endmodule

`default_nettype wire
