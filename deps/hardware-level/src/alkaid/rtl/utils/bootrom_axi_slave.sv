/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com
 */

`include "config.svh"
`default_nettype none

`ifndef BOOTROM_ADDR_WIDTH
`define BOOTROM_ADDR_WIDTH 12
`endif

// ============================================================================
// 模块名称：bootrom_axi_slave
// 功能说明：只读 AXI4-Full 启动只读存储器（BootROM）从端模块
//   1. 支持单拍及 INCR 突发读事务（ARLEN），采用纯可综合 1 拍同步 ROM 查表结构
//   2. 32 位字查表函数 bootrom_lookup_word 通过 `include "bootrom_rom_data.svh" 注入内容；
//      当 DATA_WIDTH == 64 时通过 generate 块并行拼装高低 32 位字输出
//   3. 写通道完整接收 AW 与 W（直至 WLAST）后返回 SLVERR（2'b10）并回显 BID，防止总线挂死
// ============================================================================
module bootrom_axi_slave #(
    parameter int ADDR_WIDTH         = `BOOTROM_ADDR_WIDTH,  // 字节地址宽度（默认 12 位 = 4 KB）
    parameter int DATA_WIDTH         = `BUS_DATA_WIDTH,      // 数据位宽（32 或 64）
    parameter int C_S_AXI_ID_WIDTH   = `BUS_ID_WIDTH,        // AXI4 事务 ID 位宽
    parameter int C_S_AXI_ADDR_WIDTH = `BUS_ADDR_WIDTH       // AXI4 地址位宽
) (
    input  wire                              clk,            // 系统时钟
    input  wire                              rst_n,          // 低有效异步复位

    // ---------------- AXI4-Full 写通道（只读返回 SLVERR） ----------------
    input  wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_AWID,     // 写地址 ID
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,   // 写起始字节地址
    input  wire [7:0]                        S_AXI_AWLEN,    // 写突发长度（拍数 - 1）
    input  wire [2:0]                        S_AXI_AWSIZE,   // 写单拍字节数编码
    input  wire [1:0]                        S_AXI_AWBURST,  // 写突发类型
    input  wire                              S_AXI_AWVALID,  // 写地址有效
    output wire                              S_AXI_AWREADY,  // 写地址就绪

    input  wire [DATA_WIDTH-1:0]             S_AXI_WDATA,    // 写数据（忽略）
    input  wire [(DATA_WIDTH/8)-1:0]         S_AXI_WSTRB,    // 写字节掩码（忽略）
    input  wire                              S_AXI_WLAST,    // 写突发末拍标志
    input  wire                              S_AXI_WVALID,   // 写数据有效
    output wire                              S_AXI_WREADY,   // 写数据就绪

    output wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_BID,      // 写响应 ID
    output wire [1:0]                        S_AXI_BRESP,    // 写响应状态（固定 SLVERR）
    output wire                              S_AXI_BVALID,   // 写响应有效
    input  wire                              S_AXI_BREADY,   // 写响应就绪

    // ---------------- AXI4-Full 读通道（1 拍同步 ROM） ----------------
    input  wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_ARID,     // 读地址 ID
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,   // 读起始字节地址
    input  wire [7:0]                        S_AXI_ARLEN,    // 读突发长度（拍数 - 1）
    input  wire [2:0]                        S_AXI_ARSIZE,   // 读单拍字节数编码
    input  wire [1:0]                        S_AXI_ARBURST,  // 读突发类型（支持 FIXED / INCR）
    input  wire                              S_AXI_ARVALID,  // 读地址有效
    output wire                              S_AXI_ARREADY,  // 读地址就绪

    output wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_RID,      // 读数据 ID
    output wire [DATA_WIDTH-1:0]             S_AXI_RDATA,    // 读返回数据
    output wire [1:0]                        S_AXI_RRESP,    // 读响应状态（固定 OKAY）
    output wire                              S_AXI_RLAST,    // 读突发末拍标志
    output wire                              S_AXI_RVALID,   // 读数据有效
    input  wire                              S_AXI_RREADY    // 读数据就绪
);

    localparam logic [1:0]            AXI_RESP_OKAY   = 2'b00;
    localparam logic [1:0]            AXI_RESP_SLVERR = 2'b10;
    localparam logic [1:0]            AXI_BURST_FIXED = 2'b00;
    localparam logic [ADDR_WIDTH-1:0] ADDR_ONE        = {{(ADDR_WIDTH - 1){1'b0}}, 1'b1};

    // ========================================================================
    // 1. 纯可综合 BootROM 32-bit 字查表函数（数据表由 bootrom_rom_data.svh 提供）
    // ========================================================================
    function automatic logic [31:0] bootrom_lookup_word(input logic [9:0] word_idx);
        `include "bootrom_rom_data.svh"
    endfunction

    // ========================================================================
    // 2. AXI4 读通道状态机（1 拍同步 ROM 读取，单查表端口支持零等待突发输出）
    // ========================================================================
    typedef enum logic [0:0] {
        R_IDLE = 1'b0,
        R_DATA = 1'b1
    } r_state_t;

    r_state_t                    r_state_q;
    logic [C_S_AXI_ID_WIDTH-1:0] ar_id_q;
    logic [ADDR_WIDTH-1:0]       ar_addr_q;
    logic [7:0]                  ar_len_q;
    logic [3:0]                  ar_step_q;
    logic [1:0]                  ar_burst_q;
    logic [7:0]                  ar_beat_cnt_q;
    logic [8:0]                  ar_addr_lo_sum;  // 两段进位选择低 8 位和，缩短读突发地址递增进位链
    logic [DATA_WIDTH-1:0]       r_data_q;        // 同步 ROM 读数据打拍寄存器
    logic                        r_last_q;

    logic                        ar_ready_comb;
    logic                        r_valid_comb;
    logic [ADDR_WIDTH-1:0]       ar_addr_init;
    logic [ADDR_WIDTH-1:0]       rom_lookup_addr;
    logic [11:0]                 rom_addr12;
    logic [DATA_WIDTH-1:0]       rom_rdata_comb;

    assign ar_addr_lo_sum  = {1'b0, ar_addr_q[7:0]} + {5'd0, ar_step_q};
    assign ar_ready_comb   = (r_state_q == R_IDLE);
    assign r_valid_comb    = (r_state_q == R_DATA);
    assign ar_addr_init    = S_AXI_ARADDR[ADDR_WIDTH-1:0];
    assign rom_lookup_addr = (r_state_q == R_IDLE) ? ar_addr_init : ar_addr_q;

    // 将字节地址规范化为 12 位（对应 4 KB ROM 空间）
    generate
        if (ADDR_WIDTH >= 12) begin : g_addr_ge12
            assign rom_addr12 = rom_lookup_addr[11:0];
        end else begin : g_addr_lt12
            assign rom_addr12 = {{(12 - ADDR_WIDTH){1'b0}}, rom_lookup_addr};
        end
    endgenerate

    // 按总线数据位宽（32 位 / 64 位）组合生成 ROM 查表数据，随后在时序块中同步寄存一拍
    generate
        if (DATA_WIDTH == 64) begin : g_rom_64b
            logic [8:0] word64_idx;
            assign word64_idx = rom_addr12[11:3];

            always_comb begin
                rom_rdata_comb = {
                    bootrom_lookup_word({word64_idx, 1'b1}),
                    bootrom_lookup_word({word64_idx, 1'b0})
                };
            end
        end else begin : g_rom_32b
            logic [9:0] word32_idx;
            assign word32_idx = rom_addr12[11:2];

            always_comb begin
                rom_rdata_comb = bootrom_lookup_word(word32_idx);
            end
        end
    endgenerate

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_state_q     <= R_IDLE;
            ar_id_q       <= '0;
            ar_addr_q     <= '0;
            ar_len_q      <= 8'd0;
            ar_step_q     <= 4'd0;
            ar_burst_q    <= 2'd0;
            ar_beat_cnt_q <= 8'd0;
            r_data_q      <= '0;
            r_last_q      <= 1'b0;
        end else begin
            case (r_state_q)
                R_IDLE: begin
                    if (S_AXI_ARVALID) begin
                        ar_id_q       <= S_AXI_ARID;
                        ar_len_q      <= S_AXI_ARLEN;
                        ar_step_q     <= (4'd1 << S_AXI_ARSIZE[1:0]);
                        ar_burst_q    <= S_AXI_ARBURST;
                        ar_beat_cnt_q <= 8'd0;
                        // 同步寄存首拍 ROM 查表结果，并预先推进后续突发地址
                        r_data_q      <= rom_rdata_comb;
                        r_last_q      <= (S_AXI_ARLEN == 8'd0);
                        if (S_AXI_ARBURST != AXI_BURST_FIXED) begin
                            ar_addr_q <= ar_addr_init + {{(ADDR_WIDTH-4){1'b0}}, (4'd1 << S_AXI_ARSIZE[1:0])};
                        end else begin
                            ar_addr_q <= ar_addr_init;
                        end
                        r_state_q     <= R_DATA;
                    end
                end

                R_DATA: begin
                    if (S_AXI_RREADY) begin
                        if (r_last_q) begin
                            r_state_q <= R_IDLE;
                        end else begin
                            ar_beat_cnt_q <= ar_beat_cnt_q + 8'd1;
                            r_data_q      <= rom_rdata_comb;
                            r_last_q      <= ((ar_beat_cnt_q + 8'd1) == ar_len_q);
                            if (ar_burst_q != AXI_BURST_FIXED) begin
                                ar_addr_q <= {
                                    (ar_addr_lo_sum[8] ? (ar_addr_q[ADDR_WIDTH-1:8] + {{(ADDR_WIDTH-9){1'b0}}, 1'b1})
                                                       : ar_addr_q[ADDR_WIDTH-1:8]),
                                    ar_addr_lo_sum[7:0]
                                };
                            end
                        end
                    end
                end

                default: begin
                    r_state_q <= R_IDLE;
                end
            endcase
        end
    end

    assign S_AXI_ARREADY = ar_ready_comb;
    assign S_AXI_RID     = ar_id_q;
    assign S_AXI_RDATA   = r_data_q;
    assign S_AXI_RRESP   = AXI_RESP_OKAY;
    assign S_AXI_RLAST   = r_last_q;
    assign S_AXI_RVALID  = r_valid_comb;

    // ========================================================================
    // 3. AXI4 写通道状态机（接收完整写突发并返回 SLVERR）
    // ========================================================================
    typedef enum logic [1:0] {
        W_IDLE = 2'd0,
        W_DATA = 2'd1,
        W_RESP = 2'd2
    } w_state_t;

    w_state_t                    w_state_q;
    logic [C_S_AXI_ID_WIDTH-1:0] aw_id_q;
    logic [7:0]                  aw_len_q;
    logic [7:0]                  w_beat_cnt_q;

    logic                        aw_ready_comb;
    logic                        w_ready_comb;
    logic                        b_valid_comb;

    assign aw_ready_comb = (w_state_q == W_IDLE);
    assign w_ready_comb  = (w_state_q == W_DATA);
    assign b_valid_comb  = (w_state_q == W_RESP);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_state_q    <= W_IDLE;
            aw_id_q      <= '0;
            aw_len_q     <= 8'd0;
            w_beat_cnt_q <= 8'd0;
        end else begin
            case (w_state_q)
                W_IDLE: begin
                    if (S_AXI_AWVALID) begin
                        aw_id_q      <= S_AXI_AWID;
                        aw_len_q     <= S_AXI_AWLEN;
                        w_beat_cnt_q <= 8'd0;
                        w_state_q    <= W_DATA;
                    end
                end

                W_DATA: begin
                    if (S_AXI_WVALID) begin
                        if (S_AXI_WLAST || (w_beat_cnt_q == aw_len_q)) begin
                            w_state_q <= W_RESP;
                        end else begin
                            w_beat_cnt_q <= w_beat_cnt_q + 8'd1;
                        end
                    end
                end

                W_RESP: begin
                    if (S_AXI_BREADY) begin
                        w_state_q <= W_IDLE;
                    end
                end

                default: begin
                    w_state_q <= W_IDLE;
                end
            endcase
        end
    end

    assign S_AXI_AWREADY = aw_ready_comb;
    assign S_AXI_WREADY  = w_ready_comb;
    assign S_AXI_BID     = aw_id_q;
    assign S_AXI_BRESP   = AXI_RESP_SLVERR;
    assign S_AXI_BVALID  = b_valid_comb;

endmodule

`default_nettype wire
