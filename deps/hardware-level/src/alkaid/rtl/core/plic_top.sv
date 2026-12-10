`timescale 1 ns / 1 ps
`include "defines.svh"

// ============================================================================
// 模块名称: plic_top
// 功能描述: PLIC 顶层封装模块
//           提供 AXI4-Full 从接口，将总线读写事务转换为伪双端口寄存器访问，
//           并例化 plic 核心完成外部中断汇聚与优先级仲裁。
// ============================================================================
module plic_top #(
    parameter int C_S_AXI_ID_WIDTH   = 2,
    parameter int C_S_AXI_DATA_WIDTH = 32,
    parameter int C_S_AXI_ADDR_WIDTH = 16
) (
    input  logic                                S_AXI_ACLK,
    input  logic                                S_AXI_ARESETN,
    input  logic [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_AWID,
    input  logic [ C_S_AXI_ADDR_WIDTH-1:0]      S_AXI_AWADDR,
    input  logic [7:0]                          S_AXI_AWLEN,
    input  logic [2:0]                          S_AXI_AWSIZE,
    input  logic [1:0]                          S_AXI_AWBURST,
    input  logic                                S_AXI_AWLOCK,
    input  logic [3:0]                          S_AXI_AWCACHE,
    input  logic [2:0]                          S_AXI_AWPROT,
    input  logic [3:0]                          S_AXI_AWQOS,
    input  logic                                S_AXI_AWVALID,
    output logic                                S_AXI_AWREADY,
    input  logic [ C_S_AXI_DATA_WIDTH-1:0]      S_AXI_WDATA,
    input  logic [(C_S_AXI_DATA_WIDTH/8)-1:0]   S_AXI_WSTRB,
    input  logic                                S_AXI_WLAST,
    input  logic                                S_AXI_WVALID,
    output logic                                S_AXI_WREADY,
    output logic [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_BID,
    output logic [1:0]                          S_AXI_BRESP,
    output logic                                S_AXI_BVALID,
    input  logic                                S_AXI_BREADY,
    input  logic [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_ARID,
    input  logic [ C_S_AXI_ADDR_WIDTH-1:0]      S_AXI_ARADDR,
    input  logic [7:0]                          S_AXI_ARLEN,
    input  logic [2:0]                          S_AXI_ARSIZE,
    input  logic [1:0]                          S_AXI_ARBURST,
    input  logic                                S_AXI_ARLOCK,
    input  logic [3:0]                          S_AXI_ARCACHE,
    input  logic [2:0]                          S_AXI_ARPROT,
    input  logic [3:0]                          S_AXI_ARQOS,
    input  logic                                S_AXI_ARVALID,
    output logic                                S_AXI_ARREADY,
    output logic [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_RID,
    output logic [ C_S_AXI_DATA_WIDTH-1:0]      S_AXI_RDATA,
    output logic [1:0]                          S_AXI_RRESP,
    output logic                                S_AXI_RLAST,
    output logic                                S_AXI_RVALID,
    input  logic                                S_AXI_RREADY,

    // 外部中断源与仲裁结果输出
    input  logic [`PLIC_NUM_SOURCES-1:0]        irq_sources,
    output logic                                irq_valid
);

    // AXI 通道状态与地址/ID 锁存寄存器
    logic [C_S_AXI_ADDR_WIDTH-1:0] axi_awaddr;
    logic [  C_S_AXI_ID_WIDTH-1:0] axi_awid;
    logic [  C_S_AXI_ID_WIDTH-1:0] axi_arid;
    logic                          axi_awready;
    logic                          axi_wready;
    logic [1:0]                    axi_bresp;
    logic                          axi_bvalid;
    logic [C_S_AXI_ADDR_WIDTH-1:0] axi_araddr;
    logic                          axi_arready;
    logic [1:0]                    axi_rresp;
    logic                          axi_rvalid;

    assign S_AXI_AWREADY = axi_awready;
    assign S_AXI_WREADY  = axi_wready;
    assign S_AXI_BID     = axi_awid;
    assign S_AXI_BRESP   = axi_bresp;
    assign S_AXI_BVALID  = axi_bvalid;
    assign S_AXI_ARREADY = axi_arready;
    assign S_AXI_RID     = axi_arid;
    assign S_AXI_RRESP   = axi_rresp;
    assign S_AXI_RVALID  = axi_rvalid;
    assign S_AXI_RLAST   = axi_rvalid;

    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            axi_awid <= '0;
            axi_arid <= '0;
        end else begin
            if (S_AXI_AWVALID && S_AXI_AWREADY) axi_awid <= S_AXI_AWID;
            if (S_AXI_ARVALID && S_AXI_ARREADY) axi_arid <= S_AXI_ARID;
        end
    end

    // AXI 读写状态机编码
    logic [1:0] state_write;
    logic [1:0] state_read;
    localparam logic [1:0] Idle  = 2'b00;
    localparam logic [1:0] Raddr = 2'b10;
    localparam logic [1:0] Rdata = 2'b11;
    localparam logic [1:0] Waddr = 2'b10;
    localparam logic [1:0] Wdata = 2'b11;

    // AXI 写通道状态机
    always_ff @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            axi_awready <= 1'b0;
            axi_wready  <= 1'b0;
            axi_bvalid  <= 1'b0;
            axi_bresp   <= 2'b00;
            axi_awaddr  <= {C_S_AXI_ADDR_WIDTH{1'b0}};
            state_write <= Idle;
        end else begin
            case (state_write)
                Idle: begin
                    axi_awready <= 1'b1;
                    axi_wready  <= 1'b1;
                    state_write <= Waddr;
                end
                Waddr: begin
                    if (S_AXI_AWVALID && S_AXI_AWREADY) begin
                        axi_awaddr <= S_AXI_AWADDR;
                        if (S_AXI_WVALID) begin
                            axi_awready <= 1'b1;
                            state_write <= Waddr;
                            axi_bvalid  <= 1'b1;
                        end else begin
                            axi_awready <= 1'b0;
                            state_write <= Wdata;
                            if (S_AXI_BREADY && axi_bvalid) axi_bvalid <= 1'b0;
                        end
                    end else begin
                        if (S_AXI_BREADY && axi_bvalid) axi_bvalid <= 1'b0;
                    end
                end
                Wdata: begin
                    if (S_AXI_WVALID) begin
                        state_write <= Waddr;
                        axi_bvalid  <= 1'b1;
                        axi_awready <= 1'b1;
                    end else begin
                        if (S_AXI_BREADY && axi_bvalid) axi_bvalid <= 1'b0;
                    end
                end
                default: begin
                    state_write <= Idle;
                    axi_awready <= 1'b0;
                    axi_wready  <= 1'b0;
                    axi_bvalid  <= 1'b0;
                end
            endcase
        end
    end

    // AXI 读通道状态机
    always_ff @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            axi_arready <= 1'b0;
            axi_rvalid  <= 1'b0;
            axi_rresp   <= 2'b00;
            axi_araddr  <= {C_S_AXI_ADDR_WIDTH{1'b0}};
            state_read  <= Idle;
        end else begin
            case (state_read)
                Idle: begin
                    state_read  <= Raddr;
                    axi_arready <= 1'b1;
                end
                Raddr: begin
                    if (S_AXI_ARVALID && S_AXI_ARREADY) begin
                        state_read  <= Rdata;
                        axi_araddr  <= S_AXI_ARADDR;
                        axi_rvalid  <= 1'b0;
                        axi_arready <= 1'b0;
                    end
                end
                Rdata: begin
                    if (!axi_rvalid) begin
                        axi_rvalid <= 1'b1;
                    end else if (S_AXI_RVALID && S_AXI_RREADY) begin
                        axi_rvalid  <= 1'b0;
                        axi_arready <= 1'b1;
                        state_read  <= Raddr;
                    end
                end
                default: begin
                    state_read  <= Idle;
                    axi_arready <= 1'b0;
                    axi_rvalid  <= 1'b0;
                end
            endcase
        end
    end

    // 伪双端口 PLIC 接口打拍
    logic [`PLIC_AXI_DATA_WIDTH-1:0] plic_rdata;
    logic [`PLIC_AXI_ADDR_WIDTH-1:0] plic_waddr_wire;
    logic [`PLIC_AXI_ADDR_WIDTH-1:0] plic_raddr;
    logic [`PLIC_AXI_DATA_WIDTH-1:0] plic_wdata_wire;
    logic [3:0]                      plic_wstrb_wire;
    logic                            plic_wen_wire;

    assign plic_waddr_wire = S_AXI_AWVALID ?
                             S_AXI_AWADDR[`PLIC_AXI_ADDR_WIDTH-1:0] :
                             axi_awaddr[`PLIC_AXI_ADDR_WIDTH-1:0];
    assign plic_wdata_wire = S_AXI_WDATA[`PLIC_AXI_DATA_WIDTH-1:0];
    assign plic_wstrb_wire = S_AXI_WSTRB[3:0];
    assign plic_wen_wire   = S_AXI_WVALID && axi_wready;

    logic [`PLIC_AXI_ADDR_WIDTH-1:0] plic_waddr;
    logic [`PLIC_AXI_DATA_WIDTH-1:0] plic_wdata;
    logic [3:0]                      plic_wstrb;
    logic                            plic_wen;

    always_ff @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            plic_waddr <= {`PLIC_AXI_ADDR_WIDTH{1'b0}};
            plic_wdata <= {`PLIC_AXI_DATA_WIDTH{1'b0}};
            plic_wstrb <= 4'b0;
            plic_wen   <= 1'b0;
        end else begin
            plic_waddr <= plic_waddr_wire;
            plic_wdata <= plic_wdata_wire;
            plic_wstrb <= plic_wstrb_wire;
            plic_wen   <= plic_wen_wire;
        end
    end

    assign plic_raddr = axi_araddr[`PLIC_AXI_ADDR_WIDTH-1:0];

    // 读数据同步寄存
    logic [`PLIC_AXI_DATA_WIDTH-1:0] plic_rdata_reg;
    always_ff @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            plic_rdata_reg <= {`PLIC_AXI_DATA_WIDTH{1'b0}};
        end else if ((state_read == Rdata) && !axi_rvalid) begin
            plic_rdata_reg <= plic_rdata;
        end
    end

    generate
        if (C_S_AXI_DATA_WIDTH > `PLIC_AXI_DATA_WIDTH) begin : gen_wide_rdata
            assign S_AXI_RDATA = {{(C_S_AXI_DATA_WIDTH - `PLIC_AXI_DATA_WIDTH){1'b0}}, plic_rdata_reg};
        end else begin : gen_exact_rdata
            assign S_AXI_RDATA = plic_rdata_reg[C_S_AXI_DATA_WIDTH-1:0];
        end
    endgenerate

    // 例化 PLIC 核心
    plic u_plic (
        .clk        (S_AXI_ACLK),
        .rst_n      (S_AXI_ARESETN),
        .waddr      (plic_waddr),
        .wdata      (plic_wdata),
        .wstrb      (plic_wstrb),
        .wen        (plic_wen),
        .raddr      (plic_raddr),
        .rdata      (plic_rdata),
        .irq_sources(irq_sources),
        .irq_valid  (irq_valid)
    );

endmodule
