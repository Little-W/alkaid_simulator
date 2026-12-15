`timescale 1ns/1ps
`default_nettype none

// =============================================================================
// 模块名称：npu_axi_master_boundary
// 功能说明：NPU DMA 主端 AXI4-Full 边界适配与 ID 映射模块
// 设计要点：
//   1. ID 位宽映射：上游 NPU DMA 使用原生 8-bit ID（64-bit 地址/数据），而下游互联矩阵
//      M2 端口采用较窄的 FABRIC_ID_WIDTH，且单次仅允许 1 笔在途读与 1 笔在途写。
//      本模块在下游 AR/AW 握手时锁存原始 8-bit ID（read_id_q / write_id_q），向下游
//      固定输出全零 ID，并在 R/B 响应返回时还原 8-bit ID，避免扩宽全系统 CPU 互联 ID。
//   2. 零延迟目标直通：当下游目标在 AR/AW 同拍返回首拍 R/B 响应时，组合直通当前
//      fifo_ARID / fifo_AWID，保证同拍响应 ID 精确匹配。
//   3. 单在途写准入门控：五通道乒乓缓冲可暂存多拍 W 数据，为防止后续写事务的 W 数据
//      在前序写事务 B 响应返回前越界，仅在上游 AW 准入端以 write_admitted_q 门控，
//      既保持通用乒乓缓冲零组合路径特性，又严格维护 M2 单写归属契约。
// =============================================================================
module npu_axi_master_boundary #(
    parameter int FABRIC_ID_WIDTH = 2,  // 下游互联矩阵 M2 端口 ID 位宽
    parameter int STAGES          = 1   // 五通道弹性缓冲打拍级数（0/1/2）
) (
    input  wire                       clk,            // 系统时钟
    input  wire                       rst_n,          // 低有效异步复位

    // 上游从端接口（连接 NPU DMA 主端，原生 8-bit ID / 64-bit 地址与数据）
    input  wire [7:0]                 S_AXI_AWID,
    input  wire [63:0]                S_AXI_AWADDR,
    input  wire [7:0]                 S_AXI_AWLEN,
    input  wire [2:0]                 S_AXI_AWSIZE,
    input  wire [1:0]                 S_AXI_AWBURST,
    input  wire                       S_AXI_AWLOCK,
    input  wire [3:0]                 S_AXI_AWCACHE,
    input  wire [2:0]                 S_AXI_AWPROT,
    input  wire [3:0]                 S_AXI_AWQOS,
    input  wire                       S_AXI_AWVALID,
    output wire                       S_AXI_AWREADY,
    input  wire [63:0]                S_AXI_WDATA,
    input  wire [7:0]                 S_AXI_WSTRB,
    input  wire                       S_AXI_WLAST,
    input  wire                       S_AXI_WVALID,
    output wire                       S_AXI_WREADY,
    output wire [7:0]                 S_AXI_BID,
    output wire [1:0]                 S_AXI_BRESP,
    output wire                       S_AXI_BVALID,
    input  wire                       S_AXI_BREADY,
    input  wire [7:0]                 S_AXI_ARID,
    input  wire [63:0]                S_AXI_ARADDR,
    input  wire [7:0]                 S_AXI_ARLEN,
    input  wire [2:0]                 S_AXI_ARSIZE,
    input  wire [1:0]                 S_AXI_ARBURST,
    input  wire                       S_AXI_ARLOCK,
    input  wire [3:0]                 S_AXI_ARCACHE,
    input  wire [2:0]                 S_AXI_ARPROT,
    input  wire [3:0]                 S_AXI_ARQOS,
    input  wire                       S_AXI_ARVALID,
    output wire                       S_AXI_ARREADY,
    output wire [7:0]                 S_AXI_RID,
    output wire [63:0]                S_AXI_RDATA,
    output wire [1:0]                 S_AXI_RRESP,
    output wire                       S_AXI_RLAST,
    output wire                       S_AXI_RVALID,
    input  wire                       S_AXI_RREADY,

    // 下游主端接口（连接互联矩阵 M2 端口，压缩为 FABRIC_ID_WIDTH 位宽 ID）
    output wire [FABRIC_ID_WIDTH-1:0] M_AXI_AWID,
    output wire [63:0]                M_AXI_AWADDR,
    output wire [7:0]                 M_AXI_AWLEN,
    output wire [2:0]                 M_AXI_AWSIZE,
    output wire [1:0]                 M_AXI_AWBURST,
    output wire                       M_AXI_AWLOCK,
    output wire [3:0]                 M_AXI_AWCACHE,
    output wire [2:0]                 M_AXI_AWPROT,
    output wire [3:0]                 M_AXI_AWQOS,
    output wire                       M_AXI_AWVALID,
    input  wire                       M_AXI_AWREADY,
    output wire [63:0]                M_AXI_WDATA,
    output wire [7:0]                 M_AXI_WSTRB,
    output wire                       M_AXI_WLAST,
    output wire                       M_AXI_WVALID,
    input  wire                       M_AXI_WREADY,
    input  wire [FABRIC_ID_WIDTH-1:0] M_AXI_BID,
    input  wire [1:0]                 M_AXI_BRESP,
    input  wire                       M_AXI_BVALID,
    output wire                       M_AXI_BREADY,
    output wire [FABRIC_ID_WIDTH-1:0] M_AXI_ARID,
    output wire [63:0]                M_AXI_ARADDR,
    output wire [7:0]                 M_AXI_ARLEN,
    output wire [2:0]                 M_AXI_ARSIZE,
    output wire [1:0]                 M_AXI_ARBURST,
    output wire                       M_AXI_ARLOCK,
    output wire [3:0]                 M_AXI_ARCACHE,
    output wire [2:0]                 M_AXI_ARPROT,
    output wire [3:0]                 M_AXI_ARQOS,
    output wire                       M_AXI_ARVALID,
    input  wire                       M_AXI_ARREADY,
    input  wire [FABRIC_ID_WIDTH-1:0] M_AXI_RID,
    input  wire [63:0]                M_AXI_RDATA,
    input  wire [1:0]                 M_AXI_RRESP,
    input  wire                       M_AXI_RLAST,
    input  wire                       M_AXI_RVALID,
    output wire                       M_AXI_RREADY
);

    // -------------------------------------------------------------------------
    // 五通道乒乓缓冲内部边界信号声明
    // -------------------------------------------------------------------------
    logic [7:0]  fifo_AWID;
    logic [63:0] fifo_AWADDR;
    logic [7:0]  fifo_AWLEN;
    logic [2:0]  fifo_AWSIZE;
    logic [1:0]  fifo_AWBURST;
    logic        fifo_AWLOCK;
    logic [3:0]  fifo_AWCACHE;
    logic [2:0]  fifo_AWPROT;
    logic [3:0]  fifo_AWQOS;
    logic        fifo_AWVALID;
    logic        fifo_AWREADY;
    logic        fifo_S_AXI_AWREADY;
    logic        fifo_s_axi_awvalid;
    logic [63:0] fifo_WDATA;
    logic [7:0]  fifo_WSTRB;
    logic        fifo_WLAST;
    logic        fifo_WVALID;
    logic        fifo_WREADY;
    logic [7:0]  fifo_BID;
    logic [1:0]  fifo_BRESP;
    logic        fifo_BVALID;
    logic        fifo_BREADY;
    logic [7:0]  fifo_ARID;
    logic [63:0] fifo_ARADDR;
    logic [7:0]  fifo_ARLEN;
    logic [2:0]  fifo_ARSIZE;
    logic [1:0]  fifo_ARBURST;
    logic        fifo_ARLOCK;
    logic [3:0]  fifo_ARCACHE;
    logic [2:0]  fifo_ARPROT;
    logic [3:0]  fifo_ARQOS;
    logic        fifo_ARVALID;
    logic        fifo_ARREADY;
    logic [7:0]  fifo_RID;
    logic [63:0] fifo_RDATA;
    logic [1:0]  fifo_RRESP;
    logic        fifo_RLAST;
    logic        fifo_RVALID;
    logic        fifo_RREADY;

    // -------------------------------------------------------------------------
    // ID 映射寄存器与单写准入门控状态
    // -------------------------------------------------------------------------
    logic        write_admitted_q;  // 写准入锁：1 表示已有在途写事务，等待下游 B 握手释放
    logic [7:0]  read_id_q;         // 锁存的当前在途读事务 8-bit ARID
    logic [7:0]  write_id_q;        // 锁存的当前在途写事务 8-bit AWID
    logic        s_aw_fire;         // 上游 AW 通道完成握手脉冲
    logic        m_b_capture;       // 下游 B 通道完成响应捕获脉冲

    assign s_aw_fire          = S_AXI_AWVALID && S_AXI_AWREADY;
    assign m_b_capture        = M_AXI_BVALID && M_AXI_BREADY;
    assign S_AXI_AWREADY      = fifo_S_AXI_AWREADY && !write_admitted_q;
    assign fifo_s_axi_awvalid = S_AXI_AWVALID && !write_admitted_q;

    // 下游地址握手时保存原始 8-bit ID，并按 AW 准入与 B 响应维护单写互斥标志
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_id_q        <= '0;
            write_id_q       <= '0;
            write_admitted_q <= 1'b0;
        end else begin
            if (M_AXI_ARVALID && M_AXI_ARREADY) begin
                read_id_q <= fifo_ARID;
            end
            if (M_AXI_AWVALID && M_AXI_AWREADY) begin
                write_id_q <= fifo_AWID;
            end
            if (s_aw_fire) begin
                write_admitted_q <= 1'b1;
            end else if (m_b_capture) begin
                write_admitted_q <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 8-bit <-> FABRIC_ID_WIDTH ID 映射与下游五通道直连
    // -------------------------------------------------------------------------
    // 零延迟从端可能在 AR/AW 握手同拍返回首拍响应，此时优先直通当前 fifo_ARID/AWID
    assign fifo_RID      = (M_AXI_ARVALID && M_AXI_ARREADY) ? fifo_ARID : read_id_q;
    assign fifo_BID      = (M_AXI_AWVALID && M_AXI_AWREADY) ? fifo_AWID : write_id_q;
    assign M_AXI_ARID    = '0;
    assign M_AXI_AWID    = '0;

    assign M_AXI_AWADDR  = fifo_AWADDR;
    assign M_AXI_AWLEN   = fifo_AWLEN;
    assign M_AXI_AWSIZE  = fifo_AWSIZE;
    assign M_AXI_AWBURST = fifo_AWBURST;
    assign M_AXI_AWLOCK  = fifo_AWLOCK;
    assign M_AXI_AWCACHE = fifo_AWCACHE;
    assign M_AXI_AWPROT  = fifo_AWPROT;
    assign M_AXI_AWQOS   = fifo_AWQOS;
    assign M_AXI_AWVALID = fifo_AWVALID;
    assign fifo_AWREADY  = M_AXI_AWREADY;

    assign M_AXI_WDATA   = fifo_WDATA;
    assign M_AXI_WSTRB   = fifo_WSTRB;
    assign M_AXI_WLAST   = fifo_WLAST;
    assign M_AXI_WVALID  = fifo_WVALID;
    assign fifo_WREADY   = M_AXI_WREADY;

    assign fifo_BRESP    = M_AXI_BRESP;
    assign fifo_BVALID   = M_AXI_BVALID;
    assign M_AXI_BREADY  = fifo_BREADY;

    assign M_AXI_ARADDR  = fifo_ARADDR;
    assign M_AXI_ARLEN   = fifo_ARLEN;
    assign M_AXI_ARSIZE  = fifo_ARSIZE;
    assign M_AXI_ARBURST = fifo_ARBURST;
    assign M_AXI_ARLOCK  = fifo_ARLOCK;
    assign M_AXI_ARCACHE = fifo_ARCACHE;
    assign M_AXI_ARPROT  = fifo_ARPROT;
    assign M_AXI_ARQOS   = fifo_ARQOS;
    assign M_AXI_ARVALID = fifo_ARVALID;
    assign fifo_ARREADY  = M_AXI_ARREADY;

    assign fifo_RDATA    = M_AXI_RDATA;
    assign fifo_RRESP    = M_AXI_RRESP;
    assign fifo_RLAST    = M_AXI_RLAST;
    assign fifo_RVALID   = M_AXI_RVALID;
    assign M_AXI_RREADY  = fifo_RREADY;

    // -------------------------------------------------------------------------
    // 五通道 AXI4-Full 乒乓弹性缓冲实例（携带完整 8-bit 原始 ID）
    // -------------------------------------------------------------------------
    axi_full_pingpong #(
        .C_AXI_ID_WIDTH   (8),
        .C_AXI_ADDR_WIDTH (64),
        .C_AXI_DATA_WIDTH (64),
        .STAGES           (STAGES)
    ) u_fifo (
        .clk           (clk),
        .rst_n         (rst_n),
        .S_AXI_AWID    (S_AXI_AWID),
        .M_AXI_AWID    (fifo_AWID),
        .S_AXI_AWADDR  (S_AXI_AWADDR),
        .M_AXI_AWADDR  (fifo_AWADDR),
        .S_AXI_AWLEN   (S_AXI_AWLEN),
        .M_AXI_AWLEN   (fifo_AWLEN),
        .S_AXI_AWSIZE  (S_AXI_AWSIZE),
        .M_AXI_AWSIZE  (fifo_AWSIZE),
        .S_AXI_AWBURST (S_AXI_AWBURST),
        .M_AXI_AWBURST (fifo_AWBURST),
        .S_AXI_AWLOCK  (S_AXI_AWLOCK),
        .M_AXI_AWLOCK  (fifo_AWLOCK),
        .S_AXI_AWCACHE (S_AXI_AWCACHE),
        .M_AXI_AWCACHE (fifo_AWCACHE),
        .S_AXI_AWPROT  (S_AXI_AWPROT),
        .M_AXI_AWPROT  (fifo_AWPROT),
        .S_AXI_AWQOS   (S_AXI_AWQOS),
        .M_AXI_AWQOS   (fifo_AWQOS),
        .S_AXI_AWVALID (fifo_s_axi_awvalid),
        .M_AXI_AWVALID (fifo_AWVALID),
        .S_AXI_AWREADY (fifo_S_AXI_AWREADY),
        .M_AXI_AWREADY (fifo_AWREADY),
        .S_AXI_WDATA   (S_AXI_WDATA),
        .M_AXI_WDATA   (fifo_WDATA),
        .S_AXI_WSTRB   (S_AXI_WSTRB),
        .M_AXI_WSTRB   (fifo_WSTRB),
        .S_AXI_WLAST   (S_AXI_WLAST),
        .M_AXI_WLAST   (fifo_WLAST),
        .S_AXI_WVALID  (S_AXI_WVALID),
        .M_AXI_WVALID  (fifo_WVALID),
        .S_AXI_WREADY  (S_AXI_WREADY),
        .M_AXI_WREADY  (fifo_WREADY),
        .S_AXI_BID     (S_AXI_BID),
        .M_AXI_BID     (fifo_BID),
        .S_AXI_BRESP   (S_AXI_BRESP),
        .M_AXI_BRESP   (fifo_BRESP),
        .S_AXI_BVALID  (S_AXI_BVALID),
        .M_AXI_BVALID  (fifo_BVALID),
        .S_AXI_BREADY  (S_AXI_BREADY),
        .M_AXI_BREADY  (fifo_BREADY),
        .S_AXI_ARID    (S_AXI_ARID),
        .M_AXI_ARID    (fifo_ARID),
        .S_AXI_ARADDR  (S_AXI_ARADDR),
        .M_AXI_ARADDR  (fifo_ARADDR),
        .S_AXI_ARLEN   (S_AXI_ARLEN),
        .M_AXI_ARLEN   (fifo_ARLEN),
        .S_AXI_ARSIZE  (S_AXI_ARSIZE),
        .M_AXI_ARSIZE  (fifo_ARSIZE),
        .S_AXI_ARBURST (S_AXI_ARBURST),
        .M_AXI_ARBURST (fifo_ARBURST),
        .S_AXI_ARLOCK  (S_AXI_ARLOCK),
        .M_AXI_ARLOCK  (fifo_ARLOCK),
        .S_AXI_ARCACHE (S_AXI_ARCACHE),
        .M_AXI_ARCACHE (fifo_ARCACHE),
        .S_AXI_ARPROT  (S_AXI_ARPROT),
        .M_AXI_ARPROT  (fifo_ARPROT),
        .S_AXI_ARQOS   (S_AXI_ARQOS),
        .M_AXI_ARQOS   (fifo_ARQOS),
        .S_AXI_ARVALID (S_AXI_ARVALID),
        .M_AXI_ARVALID (fifo_ARVALID),
        .S_AXI_ARREADY (S_AXI_ARREADY),
        .M_AXI_ARREADY (fifo_ARREADY),
        .S_AXI_RID     (S_AXI_RID),
        .M_AXI_RID     (fifo_RID),
        .S_AXI_RDATA   (S_AXI_RDATA),
        .M_AXI_RDATA   (fifo_RDATA),
        .S_AXI_RRESP   (S_AXI_RRESP),
        .M_AXI_RRESP   (fifo_RRESP),
        .S_AXI_RLAST   (S_AXI_RLAST),
        .M_AXI_RLAST   (fifo_RLAST),
        .S_AXI_RVALID  (S_AXI_RVALID),
        .M_AXI_RVALID  (fifo_RVALID),
        .S_AXI_RREADY  (S_AXI_RREADY),
        .M_AXI_RREADY  (fifo_RREADY)
    );

endmodule

`default_nettype wire
