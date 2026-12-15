`timescale 1ns/1ps
`default_nettype none

// ============================================================================
// 模块名称：simple_axi_ram
// 功能说明：简化 AXI4 RAM 从端存储模型，供验证与小型系统接入使用
//   1. 完成 AW + W 突发写入后返回 B 响应
//   2. 完成 AR 突发地址握手后依次返回 R 数据拍与 RLAST
// ============================================================================
module simple_axi_ram #(
    parameter integer ADDR_WIDTH  = 32,       // 地址位宽
    parameter integer DATA_WIDTH  = 32,       // 数据位宽
    parameter integer ID_WIDTH    = 4,        // AXI 事务 ID 位宽
    parameter integer DEPTH_WORDS = 1 << 18   // 字存储深度
) (
    input  wire                    aclk,           // AXI 时钟
    input  wire                    aresetn,        // AXI 低有效异步复位

    // ---------------- AXI4 写通道 ----------------
    input  wire [ID_WIDTH-1:0]     s_axi_awid,     // 写地址 ID
    input  wire [ADDR_WIDTH-1:0]   s_axi_awaddr,   // 写起始字节地址
    input  wire [7:0]              s_axi_awlen,    // 写突发长度（拍数 - 1）
    input  wire [2:0]              s_axi_awsize,   // 写单拍字节数编码
    input  wire [1:0]              s_axi_awburst,  // 写突发类型
    input  wire                    s_axi_awvalid,  // 写地址有效
    output wire                    s_axi_awready,  // 写地址就绪

    input  wire [DATA_WIDTH-1:0]   s_axi_wdata,    // 写数据
    input  wire [DATA_WIDTH/8-1:0] s_axi_wstrb,    // 写字节掩码
    input  wire                    s_axi_wlast,    // 写突发末拍标志
    input  wire                    s_axi_wvalid,   // 写数据有效
    output wire                    s_axi_wready,   // 写数据就绪

    output wire [ID_WIDTH-1:0]     s_axi_bid,      // 写响应 ID
    output wire [1:0]              s_axi_bresp,    // 写响应状态
    output wire                    s_axi_bvalid,   // 写响应有效
    input  wire                    s_axi_bready,   // 写响应就绪

    // ---------------- AXI4 读通道 ----------------
    input  wire [ID_WIDTH-1:0]     s_axi_arid,     // 读地址 ID
    input  wire [ADDR_WIDTH-1:0]   s_axi_araddr,   // 读起始字节地址
    input  wire [7:0]              s_axi_arlen,    // 读突发长度（拍数 - 1）
    input  wire [2:0]              s_axi_arsize,   // 读单拍字节数编码
    input  wire [1:0]              s_axi_arburst,  // 读突发类型
    input  wire                    s_axi_arvalid,  // 读地址有效
    output wire                    s_axi_arready,  // 读地址就绪

    output wire [ID_WIDTH-1:0]     s_axi_rid,      // 读数据 ID
    output wire [DATA_WIDTH-1:0]   s_axi_rdata,    // 读返回数据
    output wire [1:0]              s_axi_rresp,    // 读响应状态
    output wire                    s_axi_rlast,    // 读突发末拍标志
    output wire                    s_axi_rvalid,   // 读数据有效
    input  wire                    s_axi_rready    // 读数据就绪
);

    // ========================================================================
    // 1. 存储阵列与仿真初始化
    // ========================================================================
    logic [DATA_WIDTH-1:0] mem [0:DEPTH_WORDS-1];

`ifndef SYNTHESIS
    integer j;
    initial begin
        for (j = 0; j < DEPTH_WORDS; j = j + 1) begin
            mem[j] = 32'hC0FFEE00 + j[15:0];
        end
    end
`endif

    // ========================================================================
    // 2. 内部状态与输出打拍寄存器定义
    // ========================================================================
    logic [ADDR_WIDTH-1:0] ar_qaddr;         // 读突发当前地址寄存
    logic [7:0]            ar_qlen;          // 读突发总拍数寄存
    logic [ID_WIDTH-1:0]   ar_qid;           // 读事务 ID 寄存
    logic [7:0]            ar_beat;          // 读突发当前拍计数
    logic                  ar_busy;          // 读突发进行中标志

    logic [ADDR_WIDTH-1:0] aw_qaddr;         // 写突发当前地址寄存
    logic [7:0]            aw_qlen;          // 写突发总拍数寄存
    logic [ID_WIDTH-1:0]   aw_qid;           // 写事务 ID 寄存
    logic [7:0]            aw_beat;          // 写突发当前拍计数
    logic                  aw_busy;          // 写突发进行中标志

    logic                  s_axi_awready_q;  // AWREADY 输出打拍寄存
    logic                  s_axi_wready_q;   // WREADY 输出打拍寄存
    logic [ID_WIDTH-1:0]   s_axi_bid_q;      // BID 输出打拍寄存
    logic [1:0]            s_axi_bresp_q;    // BRESP 输出打拍寄存
    logic                  s_axi_bvalid_q;   // BVALID 输出打拍寄存
    logic                  s_axi_arready_q;  // ARREADY 输出打拍寄存
    logic [ID_WIDTH-1:0]   s_axi_rid_q;      // RID 输出打拍寄存
    logic [DATA_WIDTH-1:0] s_axi_rdata_q;    // RDATA 输出打拍寄存
    logic [1:0]            s_axi_rresp_q;    // RRESP 输出打拍寄存
    logic                  s_axi_rlast_q;    // RLAST 输出打拍寄存
    logic                  s_axi_rvalid_q;   // RVALID 输出打拍寄存

    // ========================================================================
    // 3. AXI4 读写通道主时序控制逻辑
    // ========================================================================
    // 单个时序块保存 AW、W、AR 的握手状态并驱动同步 RAM 读写返回
    always_ff @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            s_axi_awready_q <= 1'b1;
            s_axi_wready_q  <= 1'b0;
            s_axi_bvalid_q  <= 1'b0;
            s_axi_arready_q <= 1'b1;
            s_axi_rvalid_q  <= 1'b0;
            s_axi_rlast_q   <= 1'b0;
            ar_busy         <= 1'b0;
            aw_busy         <= 1'b0;
        end else begin
            if (s_axi_rvalid_q && s_axi_rready) begin
                s_axi_rvalid_q <= 1'b0;
                s_axi_rlast_q  <= 1'b0;
            end
            if (s_axi_bvalid_q && s_axi_bready) begin
                s_axi_bvalid_q <= 1'b0;
            end

            if (!ar_busy && s_axi_arvalid && s_axi_arready_q) begin
                ar_qaddr        <= s_axi_araddr;
                ar_qlen         <= s_axi_arlen;
                ar_qid          <= s_axi_arid;
                ar_beat         <= 8'd0;
                ar_busy         <= 1'b1;
                s_axi_arready_q <= 1'b0;
            end

            if (ar_busy && (!s_axi_rvalid_q || s_axi_rready)) begin
                s_axi_rid_q    <= ar_qid;
                s_axi_rdata_q  <= mem[ar_qaddr[ADDR_WIDTH-1:2]];
                s_axi_rresp_q  <= 2'b00;
                s_axi_rlast_q  <= (ar_beat == ar_qlen);
                s_axi_rvalid_q <= 1'b1;
                if (ar_beat == ar_qlen) begin
                    ar_busy         <= 1'b0;
                    s_axi_arready_q <= 1'b1;
                end else begin
                    ar_beat  <= ar_beat + 8'd1;
                    ar_qaddr <= ar_qaddr + 32'd4;
                end
            end

            if (!aw_busy && s_axi_awvalid && s_axi_awready_q) begin
                aw_qaddr        <= s_axi_awaddr;
                aw_qlen         <= s_axi_awlen;
                aw_qid          <= s_axi_awid;
                aw_beat         <= 8'd0;
                aw_busy         <= 1'b1;
                s_axi_awready_q <= 1'b0;
                s_axi_wready_q  <= 1'b1;
            end

            if (aw_busy && s_axi_wvalid && s_axi_wready_q) begin
                if (s_axi_wstrb[0]) begin
                    mem[aw_qaddr[ADDR_WIDTH-1:2]][7:0] <= s_axi_wdata[7:0];
                end
                if (s_axi_wstrb[1]) begin
                    mem[aw_qaddr[ADDR_WIDTH-1:2]][15:8] <= s_axi_wdata[15:8];
                end
                if (s_axi_wstrb[2]) begin
                    mem[aw_qaddr[ADDR_WIDTH-1:2]][23:16] <= s_axi_wdata[23:16];
                end
                if (s_axi_wstrb[3]) begin
                    mem[aw_qaddr[ADDR_WIDTH-1:2]][31:24] <= s_axi_wdata[31:24];
                end

                if (aw_beat == aw_qlen) begin
                    aw_busy         <= 1'b0;
                    s_axi_wready_q  <= 1'b0;
                    s_axi_awready_q <= 1'b1;
                    s_axi_bid_q     <= aw_qid;
                    s_axi_bresp_q   <= 2'b00;
                    s_axi_bvalid_q  <= 1'b1;
                end else begin
                    aw_beat  <= aw_beat + 8'd1;
                    aw_qaddr <= aw_qaddr + 32'd4;
                end
            end
        end
    end

    // ========================================================================
    // 4. AXI4 输出端口连接
    // ========================================================================
    assign s_axi_awready = s_axi_awready_q;
    assign s_axi_wready  = s_axi_wready_q;
    assign s_axi_bid     = s_axi_bid_q;
    assign s_axi_bresp   = s_axi_bresp_q;
    assign s_axi_bvalid  = s_axi_bvalid_q;
    assign s_axi_arready = s_axi_arready_q;
    assign s_axi_rid     = s_axi_rid_q;
    assign s_axi_rdata   = s_axi_rdata_q;
    assign s_axi_rresp   = s_axi_rresp_q;
    assign s_axi_rlast   = s_axi_rlast_q;
    assign s_axi_rvalid  = s_axi_rvalid_q;

endmodule

`default_nettype wire
