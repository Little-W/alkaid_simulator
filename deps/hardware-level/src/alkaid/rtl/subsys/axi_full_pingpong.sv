`default_nettype none

// =============================================================================
// 文件说明：axi_full_pingpong.sv
// 功能概述：原生 AXI4-Full 通道弹性缓冲与主/从端边界切拍模块集合
// 包含模块：
//   1. alkaid_axi_fifo_stage  : 单级双槽移位头弹性缓冲（全输出直连触发器 Q 端）
//   2. axi_channel_fifo       : 参数化单通道切拍封装（STAGES = 0/1/2）
//   3. axi_full_read_pingpong : 只读主端（M0）两通道（AR/R）切拍封装
//   4. axi_full_pingpong      : 完整主/从端五通道（AW/W/B/AR/R）切拍封装
// 设计说明：
//   - 所有封装均完整透传 AXI4-Full 元数据（ID、burst 形态、lock、cache/QoS 等），
//     不做任何 AXI4-to-Lite 降级。
//   - STAGES 指定每通道的寄存切拍级数：0 为零延迟组合直通，1 为单级双槽全吞吐切拍，
//     2 为两级级联切拍，用于隔离主端核内/缓存路径与互联矩阵地址译码关键路径。
// =============================================================================

// =============================================================================
// 模块名称：alkaid_axi_fifo_stage
// 功能说明：单级双槽移位头弹性缓冲（shift-head 2-entry elastic buffer）
// 设计要点：
//   1. out_valid_q / in_ready_q 与 count_q 同步寄存更新，out_valid、in_ready、
//      out_data 均直接由触发器 Q 端驱动（零输出组合 LUT），彻底隔离上下游 AXI
//      握手与地址译码关键路径。
//   2. slot0_q 始终保存队头（presentation）数据，slot1_q 保存备选（reserve）槽；
//      满态弹出时将 slot1_q 移入 slot0_q，单槽同时读写时新数据直写 slot0_q，
//      与双指针环形缓冲保持逐拍 100% 功能等价且零 IPC 损失。
// =============================================================================
module alkaid_axi_fifo_stage #(
    parameter int DATA_WIDTH = 1  // 通道有效载荷位宽
) (
    input  wire                  clk,        // 时钟
    input  wire                  rst_n,      // 低有效异步复位
    input  wire                  in_valid,   // 上游有效
    output wire                  in_ready,   // 向上游就绪（直接源自触发器）
    input  wire [DATA_WIDTH-1:0] in_data,    // 上游输入载荷
    output wire                  out_valid,  // 向下游有效（直接源自触发器）
    input  wire                  out_ready,  // 下游就绪
    output wire [DATA_WIDTH-1:0] out_data    // 向下游输出载荷（直接源自队头触发器）
);

    // -------------------------------------------------------------------------
    // 内部状态寄存器与握手信号声明
    // -------------------------------------------------------------------------
    logic [DATA_WIDTH-1:0] slot0_q;      // 队头数据槽（直接驱动 out_data）
    logic [DATA_WIDTH-1:0] slot1_q;      // 备选数据槽（深度为 2 时暂存第二拍）
    logic [1:0]            count_q;      // 当前已占槽位数（0/1/2）
    logic                  out_valid_q;  // 寄存态输出有效标志（count_q != 2'd0）
    logic                  in_ready_q;   // 寄存态输入就绪标志（count_q != 2'd2）
    logic                  push;         // 本拍上游写入握手
    logic                  pop;          // 本拍下游弹出握手

    // -------------------------------------------------------------------------
    // 组合握手与零组合输出映射
    // -------------------------------------------------------------------------
    assign push      = in_valid && in_ready_q;
    assign pop       = out_valid_q && out_ready;

    // 三个输出全部直连触发器 Q 端，消除输出比较器与读指针多路器
    assign out_valid = out_valid_q;
    assign in_ready  = in_ready_q;
    assign out_data  = slot0_q;

    // -------------------------------------------------------------------------
    // 双槽移位头弹性缓冲时序更新
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            slot0_q     <= '0;
            slot1_q     <= '0;
            count_q     <= 2'd0;
            out_valid_q <= 1'b0;
            in_ready_q  <= 1'b1;
        end else begin
            case ({push, pop})
                2'b10: begin
                    // 仅写入：空时直入队头 slot0_q，已有 1 项时写入备选槽 slot1_q
                    if (count_q == 2'd0) begin
                        slot0_q <= in_data;
                    end else begin
                        slot1_q <= in_data;
                    end
                    count_q     <= count_q + 2'd1;
                    out_valid_q <= 1'b1;
                    in_ready_q  <= (count_q == 2'd0);
                end
                2'b01: begin
                    // 仅弹出：满态时将备选槽 slot1_q 移入队头 slot0_q
                    if (count_q == 2'd2) begin
                        slot0_q <= slot1_q;
                    end
                    count_q     <= count_q - 2'd1;
                    out_valid_q <= (count_q == 2'd2);
                    in_ready_q  <= 1'b1;
                end
                2'b11: begin
                    // 同时读写仅发生在 count_q == 1：队头弹出，新数据直接替换队头
                    slot0_q <= in_data;
                end
                default: begin
                    // 保持原状态
                end
            endcase
        end
    end

endmodule

// =============================================================================
// 模块名称：axi_channel_fifo
// 功能说明：单通道参数化切拍器（支持 STAGES = 0 直通 / 1 单级切拍 / 2 两级切拍）
// =============================================================================
module axi_channel_fifo #(
    parameter int DATA_WIDTH = 1,  // 通道有效载荷位宽
    parameter int STAGES     = 0   // 切拍级数：0=直通，1=单级双槽，2=两级级联
) (
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  in_valid,
    output wire                  in_ready,
    input  wire [DATA_WIDTH-1:0] in_data,
    output wire                  out_valid,
    input  wire                  out_ready,
    output wire [DATA_WIDTH-1:0] out_data
);

    // -------------------------------------------------------------------------
    // 按 STAGES 生成直通、单级或两级弹性缓冲
    // -------------------------------------------------------------------------
    generate
        if (STAGES == 0) begin : g_bypass
            // 0 级切拍：保留原生组合直通链路，零额外周期延迟
            assign in_ready  = out_ready;
            assign out_valid = in_valid;
            assign out_data  = in_data;
        end else if (STAGES == 1) begin : g_one_cycle
            // 1 级切拍：单级双槽弹性缓冲，主/从端 Valid/Ready/Data 全向打断组合路径
            alkaid_axi_fifo_stage #(
                .DATA_WIDTH (DATA_WIDTH)
            ) u_stage (
                .clk       (clk),
                .rst_n     (rst_n),
                .in_valid  (in_valid),
                .in_ready  (in_ready),
                .in_data   (in_data),
                .out_valid (out_valid),
                .out_ready (out_ready),
                .out_data  (out_data)
            );
        end else if (STAGES == 2) begin : g_two_cycles
            // 2 级切拍：两级双槽弹性缓冲级联，适用于长线跨区时序隔离
            logic                  stage0_valid;
            logic                  stage0_ready;
            logic [DATA_WIDTH-1:0] stage0_data;

            alkaid_axi_fifo_stage #(
                .DATA_WIDTH (DATA_WIDTH)
            ) u_stage0 (
                .clk       (clk),
                .rst_n     (rst_n),
                .in_valid  (in_valid),
                .in_ready  (in_ready),
                .in_data   (in_data),
                .out_valid (stage0_valid),
                .out_ready (stage0_ready),
                .out_data  (stage0_data)
            );

            alkaid_axi_fifo_stage #(
                .DATA_WIDTH (DATA_WIDTH)
            ) u_stage1 (
                .clk       (clk),
                .rst_n     (rst_n),
                .in_valid  (stage0_valid),
                .in_ready  (stage0_ready),
                .in_data   (stage0_data),
                .out_valid (out_valid),
                .out_ready (out_ready),
                .out_data  (out_data)
            );
        end
    endgenerate

`ifndef SYNTHESIS
    if ((STAGES < 0) || (STAGES > 2)) begin : g_invalid_stage_count
        initial $fatal(1, "AXI channel FIFO STAGES must be in the range 0..2");
    end
`endif

endmodule

// =============================================================================
// 模块名称：axi_full_read_pingpong
// 功能说明：原生 AXI4-Full 只读两通道（AR/R）主端切拍封装，用于取指主端 M0 入口隔离
// =============================================================================
module axi_full_read_pingpong #(
    parameter int C_AXI_ID_WIDTH   = 1,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    // AR 与 R 通道各自插入 STAGES 级双槽切拍缓冲，用于隔离 M0 取指主端与互联译码
    parameter int STAGES           = 0
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // 上游从端只读接口（连接主端 M0 或 ICache 输出）
    input  wire [C_AXI_ID_WIDTH-1:0]   S_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [7:0]                  S_AXI_ARLEN,
    input  wire [2:0]                  S_AXI_ARSIZE,
    input  wire [1:0]                  S_AXI_ARBURST,
    input  wire                        S_AXI_ARLOCK,
    input  wire [3:0]                  S_AXI_ARCACHE,
    input  wire [2:0]                  S_AXI_ARPROT,
    input  wire [3:0]                  S_AXI_ARQOS,
    input  wire                        S_AXI_ARVALID,
    output wire                        S_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]   S_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [1:0]                  S_AXI_RRESP,
    output wire                        S_AXI_RLAST,
    output wire                        S_AXI_RVALID,
    input  wire                        S_AXI_RREADY,

    // 下游主端只读接口（连接互联矩阵内部总线）
    output wire [C_AXI_ID_WIDTH-1:0]   M_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [7:0]                  M_AXI_ARLEN,
    output wire [2:0]                  M_AXI_ARSIZE,
    output wire [1:0]                  M_AXI_ARBURST,
    output wire                        M_AXI_ARLOCK,
    output wire [3:0]                  M_AXI_ARCACHE,
    output wire [2:0]                  M_AXI_ARPROT,
    output wire [3:0]                  M_AXI_ARQOS,
    output wire                        M_AXI_ARVALID,
    input  wire                        M_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]   M_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [1:0]                  M_AXI_RRESP,
    input  wire                        M_AXI_RLAST,
    input  wire                        M_AXI_RVALID,
    output wire                        M_AXI_RREADY
);

    // -------------------------------------------------------------------------
    // 通道打包位宽与载荷信号声明
    // -------------------------------------------------------------------------
    localparam int AR_WIDTH = C_AXI_ID_WIDTH + C_AXI_ADDR_WIDTH + 25;
    localparam int R_WIDTH  = C_AXI_ID_WIDTH + C_AXI_DATA_WIDTH + 3;

    logic [AR_WIDTH-1:0] s_ar_payload;
    logic [AR_WIDTH-1:0] m_ar_payload;
    logic [R_WIDTH-1:0]  m_r_payload;
    logic [R_WIDTH-1:0]  s_r_payload;

    // -------------------------------------------------------------------------
    // 通道有效载荷打包与解包
    // -------------------------------------------------------------------------
    assign s_ar_payload = {
        S_AXI_ARID, S_AXI_ARADDR, S_AXI_ARLEN, S_AXI_ARSIZE, S_AXI_ARBURST,
        S_AXI_ARLOCK, S_AXI_ARCACHE, S_AXI_ARPROT, S_AXI_ARQOS
    };
    assign m_r_payload  = {M_AXI_RID, M_AXI_RDATA, M_AXI_RRESP, M_AXI_RLAST};

    assign {
        M_AXI_ARID, M_AXI_ARADDR, M_AXI_ARLEN, M_AXI_ARSIZE, M_AXI_ARBURST,
        M_AXI_ARLOCK, M_AXI_ARCACHE, M_AXI_ARPROT, M_AXI_ARQOS
    } = m_ar_payload;
    assign {S_AXI_RID, S_AXI_RDATA, S_AXI_RRESP, S_AXI_RLAST} = s_r_payload;

    // -------------------------------------------------------------------------
    // AR / R 通道独立切拍缓冲实例
    // -------------------------------------------------------------------------
    axi_channel_fifo #(
        .DATA_WIDTH (AR_WIDTH),
        .STAGES     (STAGES)
    ) u_ar (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (S_AXI_ARVALID),
        .in_ready  (S_AXI_ARREADY),
        .in_data   (s_ar_payload),
        .out_valid (M_AXI_ARVALID),
        .out_ready (M_AXI_ARREADY),
        .out_data  (m_ar_payload)
    );

    axi_channel_fifo #(
        .DATA_WIDTH (R_WIDTH),
        .STAGES     (STAGES)
    ) u_r (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (M_AXI_RVALID),
        .in_ready  (M_AXI_RREADY),
        .in_data   (m_r_payload),
        .out_valid (S_AXI_RVALID),
        .out_ready (S_AXI_RREADY),
        .out_data  (s_r_payload)
    );

endmodule

// =============================================================================
// 模块名称：axi_full_pingpong
// 功能说明：原生 AXI4-Full 五通道（AW/W/B/AR/R）独立切拍封装，用于主端/从端边界隔离
// 设计说明：
//   五条通道各自配置 STAGES 级双槽切拍缓冲，保证在任意非零切拍深度下元数据与数据拍
//   严格绑定、不拆散，并彻底隔离互联矩阵与外部主/从端的握手组合路径。
// =============================================================================
module axi_full_pingpong #(
    parameter int C_AXI_ID_WIDTH   = 1,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    parameter int STAGES           = 0
) (
    input  wire                            clk,
    input  wire                            rst_n,

    // 上游从端五通道接口
    input  wire [C_AXI_ID_WIDTH-1:0]       S_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire [7:0]                      S_AXI_AWLEN,
    input  wire [2:0]                      S_AXI_AWSIZE,
    input  wire [1:0]                      S_AXI_AWBURST,
    input  wire                            S_AXI_AWLOCK,
    input  wire [3:0]                      S_AXI_AWCACHE,
    input  wire [2:0]                      S_AXI_AWPROT,
    input  wire [3:0]                      S_AXI_AWQOS,
    input  wire                            S_AXI_AWVALID,
    output wire                            S_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                            S_AXI_WLAST,
    input  wire                            S_AXI_WVALID,
    output wire                            S_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       S_AXI_BID,
    output wire [1:0]                      S_AXI_BRESP,
    output wire                            S_AXI_BVALID,
    input  wire                            S_AXI_BREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       S_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  wire [7:0]                      S_AXI_ARLEN,
    input  wire [2:0]                      S_AXI_ARSIZE,
    input  wire [1:0]                      S_AXI_ARBURST,
    input  wire                            S_AXI_ARLOCK,
    input  wire [3:0]                      S_AXI_ARCACHE,
    input  wire [2:0]                      S_AXI_ARPROT,
    input  wire [3:0]                      S_AXI_ARQOS,
    input  wire                            S_AXI_ARVALID,
    output wire                            S_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       S_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,
    output wire [1:0]                      S_AXI_RRESP,
    output wire                            S_AXI_RLAST,
    output wire                            S_AXI_RVALID,
    input  wire                            S_AXI_RREADY,

    // 下游主端五通道接口
    output wire [C_AXI_ID_WIDTH-1:0]       M_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_AWADDR,
    output wire [7:0]                      M_AXI_AWLEN,
    output wire [2:0]                      M_AXI_AWSIZE,
    output wire [1:0]                      M_AXI_AWBURST,
    output wire                            M_AXI_AWLOCK,
    output wire [3:0]                      M_AXI_AWCACHE,
    output wire [2:0]                      M_AXI_AWPROT,
    output wire [3:0]                      M_AXI_AWQOS,
    output wire                            M_AXI_AWVALID,
    input  wire                            M_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,
    output wire                            M_AXI_WLAST,
    output wire                            M_AXI_WVALID,
    input  wire                            M_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       M_AXI_BID,
    input  wire [1:0]                      M_AXI_BRESP,
    input  wire                            M_AXI_BVALID,
    output wire                            M_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       M_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_ARADDR,
    output wire [7:0]                      M_AXI_ARLEN,
    output wire [2:0]                      M_AXI_ARSIZE,
    output wire [1:0]                      M_AXI_ARBURST,
    output wire                            M_AXI_ARLOCK,
    output wire [3:0]                      M_AXI_ARCACHE,
    output wire [2:0]                      M_AXI_ARPROT,
    output wire [3:0]                      M_AXI_ARQOS,
    output wire                            M_AXI_ARVALID,
    input  wire                            M_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       M_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_RDATA,
    input  wire [1:0]                      M_AXI_RRESP,
    input  wire                            M_AXI_RLAST,
    input  wire                            M_AXI_RVALID,
    output wire                            M_AXI_RREADY
);

    // -------------------------------------------------------------------------
    // 五通道打包位宽与载荷信号声明
    // -------------------------------------------------------------------------
    localparam int AW_WIDTH = C_AXI_ID_WIDTH + C_AXI_ADDR_WIDTH + 25;
    localparam int W_WIDTH  = C_AXI_DATA_WIDTH + (C_AXI_DATA_WIDTH / 8) + 1;
    localparam int B_WIDTH  = C_AXI_ID_WIDTH + 2;
    localparam int R_WIDTH  = C_AXI_ID_WIDTH + C_AXI_DATA_WIDTH + 3;

    logic [AW_WIDTH-1:0] s_aw_payload;
    logic [AW_WIDTH-1:0] m_aw_payload;
    logic [W_WIDTH-1:0]  s_w_payload;
    logic [W_WIDTH-1:0]  m_w_payload;
    logic [B_WIDTH-1:0]  m_b_payload;
    logic [B_WIDTH-1:0]  s_b_payload;
    logic [AW_WIDTH-1:0] s_ar_payload;
    logic [AW_WIDTH-1:0] m_ar_payload;
    logic [R_WIDTH-1:0]  m_r_payload;
    logic [R_WIDTH-1:0]  s_r_payload;

    // -------------------------------------------------------------------------
    // 五通道有效载荷打包与解包
    // -------------------------------------------------------------------------
    assign s_aw_payload = {
        S_AXI_AWID, S_AXI_AWADDR, S_AXI_AWLEN, S_AXI_AWSIZE, S_AXI_AWBURST,
        S_AXI_AWLOCK, S_AXI_AWCACHE, S_AXI_AWPROT, S_AXI_AWQOS
    };
    assign s_w_payload  = {S_AXI_WDATA, S_AXI_WSTRB, S_AXI_WLAST};
    assign m_b_payload  = {M_AXI_BID, M_AXI_BRESP};
    assign s_ar_payload = {
        S_AXI_ARID, S_AXI_ARADDR, S_AXI_ARLEN, S_AXI_ARSIZE, S_AXI_ARBURST,
        S_AXI_ARLOCK, S_AXI_ARCACHE, S_AXI_ARPROT, S_AXI_ARQOS
    };
    assign m_r_payload  = {M_AXI_RID, M_AXI_RDATA, M_AXI_RRESP, M_AXI_RLAST};

    assign {
        M_AXI_AWID, M_AXI_AWADDR, M_AXI_AWLEN, M_AXI_AWSIZE, M_AXI_AWBURST,
        M_AXI_AWLOCK, M_AXI_AWCACHE, M_AXI_AWPROT, M_AXI_AWQOS
    } = m_aw_payload;
    assign {M_AXI_WDATA, M_AXI_WSTRB, M_AXI_WLAST} = m_w_payload;
    assign {S_AXI_BID, S_AXI_BRESP}                = s_b_payload;
    assign {
        M_AXI_ARID, M_AXI_ARADDR, M_AXI_ARLEN, M_AXI_ARSIZE, M_AXI_ARBURST,
        M_AXI_ARLOCK, M_AXI_ARCACHE, M_AXI_ARPROT, M_AXI_ARQOS
    } = m_ar_payload;
    assign {S_AXI_RID, S_AXI_RDATA, S_AXI_RRESP, S_AXI_RLAST} = s_r_payload;

    // -------------------------------------------------------------------------
    // AW / W / B / AR / R 五通道独立切拍缓冲实例
    // -------------------------------------------------------------------------
    axi_channel_fifo #(
        .DATA_WIDTH (AW_WIDTH),
        .STAGES     (STAGES)
    ) u_aw (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (S_AXI_AWVALID),
        .in_ready  (S_AXI_AWREADY),
        .in_data   (s_aw_payload),
        .out_valid (M_AXI_AWVALID),
        .out_ready (M_AXI_AWREADY),
        .out_data  (m_aw_payload)
    );

    axi_channel_fifo #(
        .DATA_WIDTH (W_WIDTH),
        .STAGES     (STAGES)
    ) u_w (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (S_AXI_WVALID),
        .in_ready  (S_AXI_WREADY),
        .in_data   (s_w_payload),
        .out_valid (M_AXI_WVALID),
        .out_ready (M_AXI_WREADY),
        .out_data  (m_w_payload)
    );

    axi_channel_fifo #(
        .DATA_WIDTH (B_WIDTH),
        .STAGES     (STAGES)
    ) u_b (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (M_AXI_BVALID),
        .in_ready  (M_AXI_BREADY),
        .in_data   (m_b_payload),
        .out_valid (S_AXI_BVALID),
        .out_ready (S_AXI_BREADY),
        .out_data  (s_b_payload)
    );

    axi_channel_fifo #(
        .DATA_WIDTH (AW_WIDTH),
        .STAGES     (STAGES)
    ) u_ar (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (S_AXI_ARVALID),
        .in_ready  (S_AXI_ARREADY),
        .in_data   (s_ar_payload),
        .out_valid (M_AXI_ARVALID),
        .out_ready (M_AXI_ARREADY),
        .out_data  (m_ar_payload)
    );

    axi_channel_fifo #(
        .DATA_WIDTH (R_WIDTH),
        .STAGES     (STAGES)
    ) u_r (
        .clk       (clk),
        .rst_n     (rst_n),
        .in_valid  (M_AXI_RVALID),
        .in_ready  (M_AXI_RREADY),
        .in_data   (m_r_payload),
        .out_valid (S_AXI_RVALID),
        .out_ready (S_AXI_RREADY),
        .out_data  (s_r_payload)
    );

endmodule

`default_nettype wire
