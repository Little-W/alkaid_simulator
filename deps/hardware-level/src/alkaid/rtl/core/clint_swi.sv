`timescale 1 ns / 1 ps
`include "defines.svh"

// ============================================================================
// 模块名称: clint_swi
// 功能描述: CLINT 软件中断与定时器 AXI4-Full 从端模块
//           实现 msip、mtime、mtimecmp 寄存器的读写访问，输出 timer_irq、
//           soft_irq 以及 64 位实时计数器 mtime_o（供 CSR time/timeh 读取）。
// ============================================================================
`default_nettype none

module clint_swi #(
    parameter int C_S_AXI_ID_WIDTH   = 2,
    parameter int C_S_AXI_DATA_WIDTH = 32,
    parameter int C_S_AXI_ADDR_WIDTH = 16
) (
    input  wire                                 S_AXI_ACLK,
    input  wire                                 S_AXI_ARESETN,
    input  wire  [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_AWID,
    input  wire  [ C_S_AXI_ADDR_WIDTH-1:0]      S_AXI_AWADDR,
    input  wire  [7:0]                          S_AXI_AWLEN,
    input  wire  [2:0]                          S_AXI_AWSIZE,
    input  wire  [1:0]                          S_AXI_AWBURST,
    input  wire                                 S_AXI_AWLOCK,
    input  wire  [3:0]                          S_AXI_AWCACHE,
    input  wire  [2:0]                          S_AXI_AWPROT,
    input  wire  [3:0]                          S_AXI_AWQOS,
    input  wire                                 S_AXI_AWVALID,
    output logic                                S_AXI_AWREADY,
    input  wire  [ C_S_AXI_DATA_WIDTH-1:0]      S_AXI_WDATA,
    input  wire  [(C_S_AXI_DATA_WIDTH/8)-1:0]   S_AXI_WSTRB,
    input  wire                                 S_AXI_WLAST,
    input  wire                                 S_AXI_WVALID,
    output logic                                S_AXI_WREADY,
    output logic [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_BID,
    output logic [1:0]                          S_AXI_BRESP,
    output logic                                S_AXI_BVALID,
    input  wire                                 S_AXI_BREADY,
    input  wire  [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_ARID,
    input  wire  [ C_S_AXI_ADDR_WIDTH-1:0]      S_AXI_ARADDR,
    input  wire  [7:0]                          S_AXI_ARLEN,
    input  wire  [2:0]                          S_AXI_ARSIZE,
    input  wire  [1:0]                          S_AXI_ARBURST,
    input  wire                                 S_AXI_ARLOCK,
    input  wire  [3:0]                          S_AXI_ARCACHE,
    input  wire  [2:0]                          S_AXI_ARPROT,
    input  wire  [3:0]                          S_AXI_ARQOS,
    input  wire                                 S_AXI_ARVALID,
    output logic                                S_AXI_ARREADY,
    output logic [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_RID,
    output logic [ C_S_AXI_DATA_WIDTH-1:0]      S_AXI_RDATA,
    output logic [1:0]                          S_AXI_RRESP,
    output logic                                S_AXI_RLAST,
    output logic                                S_AXI_RVALID,
    input  wire                                 S_AXI_RREADY,
    output logic                                timer_irq,      // 机器定时器中断输出
    output logic                                soft_irq,       // 机器软件中断输出
    output logic [63:0]                         mtime_o         // 64 位实时计数器输出（供 time CSR 使用）
);

    // AXI 通道状态与地址/ID 锁存寄存器
    logic [C_S_AXI_ADDR_WIDTH-1:0] axi_awaddr;
    logic [  C_S_AXI_ID_WIDTH-1:0] axi_awid;
    logic [  C_S_AXI_ID_WIDTH-1:0] axi_arid;
    logic                          axi_awready;
    logic                          axi_wready;
    logic [1:0]                    axi_bresp;
    logic                          axi_bvalid;
    logic                          axi_arready;
    logic [1:0]                    axi_rresp;
    logic                          axi_rvalid;

    // 64 位总线高/低 32 位通道选择（32 位配置不生成该寄存器）
    logic axi_read_hi_lane;
    generate
        if (C_S_AXI_DATA_WIDTH >= 64) begin : gen_axi_read_hi_lane
            logic axi_read_hi_lane_q;
            assign axi_read_hi_lane = axi_read_hi_lane_q;
            always_ff @(posedge S_AXI_ACLK) begin
                if (!S_AXI_ARESETN) begin
                    axi_read_hi_lane_q <= 1'b0;
                end else if (S_AXI_ARVALID && S_AXI_ARREADY) begin
                    axi_read_hi_lane_q <= S_AXI_ARADDR[2];
                end
            end
        end else begin : gen_axi_read_low_lane
            assign axi_read_hi_lane = 1'b0;
        end
    endgenerate

    // 本地写命令打拍寄存器（隔离 W 通道与定时器寄存器写使能）
    logic                              write_cmd_valid;
    logic [  C_S_AXI_DATA_WIDTH-1:0]   write_cmd_data;
    logic [(C_S_AXI_DATA_WIDTH/8)-1:0] write_cmd_strb;

    // CLINT 架构寄存器
    logic        msip;
    logic [31:0] mtimecmp_lo;
    logic [31:0] mtimecmp_hi;
    logic [31:0] mtime_lo;
    logic [31:0] mtime_hi;

    // 寄存定时器比较结果（32+32 并行比较后打拍），切断 64 位比较器 -> clint.take_mti -> int_assert_q 长路径
    logic timer_irq_q;
    logic mtime_hi_gt;
    logic mtime_hi_eq;
    logic mtime_lo_ge;
    logic mtimecmp_wr_hit;

    assign mtime_hi_gt     = (mtime_hi > mtimecmp_hi);
    assign mtime_hi_eq     = (mtime_hi == mtimecmp_hi);
    assign mtime_lo_ge     = (mtime_lo >= mtimecmp_lo);
    assign mtimecmp_wr_hit = write_cmd_valid &&
                             ((axi_awaddr == `CLINT_MTIMECMP_ADDR) || (axi_awaddr == `CLINT_MTIMECMP_ADDR_H));

    // 32+32 并行分段递增 mtime，将 64 位进位链减半至 <=7 级 6-LUT
    logic [31:0] mtime_lo_plus1;
    logic [31:0] mtime_hi_plus1;
    logic        mtime_lo_all1;
    assign mtime_lo_plus1 = mtime_lo + 32'd1;
    assign mtime_hi_plus1 = mtime_hi + 32'd1;
    assign mtime_lo_all1  = &mtime_lo;

    always_ff @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            timer_irq_q <= 1'b0;
        end else if (mtimecmp_wr_hit) begin
            // 写 mtimecmp 当拍清零，次拍按新阈值重新评估，杜绝清中断后的 1 拍伪挂起窗口
            timer_irq_q <= 1'b0;
        end else begin
            timer_irq_q <= mtime_hi_gt || (mtime_hi_eq && mtime_lo_ge);
        end
    end

    assign timer_irq     = timer_irq_q;
    assign soft_irq      = msip;
    assign mtime_o       = {mtime_hi, mtime_lo};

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

    // AXI 读/写通道状态机编码（保留 state_write/state_read 信号名供验证探针使用）
    logic [1:0] state_write;
    logic [1:0] state_read;
    localparam logic [1:0] Idle  = 2'b00;
    localparam logic [1:0] Wresp = 2'b01;
    localparam logic [1:0] Raddr = 2'b10;
    localparam logic [1:0] Rdata = 2'b11;
    localparam logic [1:0] Waddr = 2'b10;
    localparam logic [1:0] Wdata = 2'b11;

    logic [31:0] bus_wdata_low;
    logic [ 3:0] bus_wstrb_low;
    logic [31:0] bus_wdata_high;
    logic [ 3:0] bus_wstrb_high;
    assign bus_wdata_low = write_cmd_data[31:0];
    assign bus_wstrb_low = write_cmd_strb[3:0];

    generate
        if (C_S_AXI_DATA_WIDTH >= 64) begin : gen_bus64_lane
            assign bus_wdata_high = write_cmd_data[63:32];
            assign bus_wstrb_high = write_cmd_strb[7:4];
        end else begin : gen_bus32_lane
            assign bus_wdata_high = 32'b0;
            assign bus_wstrb_high = 4'b0;
        end
    endgenerate

    logic        word_hi_lane;
    logic [31:0] clint_wdata_word;
    logic [ 3:0] clint_wstrb_word;
    assign word_hi_lane     = (C_S_AXI_DATA_WIDTH >= 64) && axi_awaddr[2];
    assign clint_wdata_word = word_hi_lane ? bus_wdata_high : bus_wdata_low;
    assign clint_wstrb_word = word_hi_lane ? bus_wstrb_high : bus_wstrb_low;

    // 写命令打拍
    always_ff @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            write_cmd_valid <= 1'b0;
            write_cmd_data  <= {C_S_AXI_DATA_WIDTH{1'b0}};
            write_cmd_strb  <= {(C_S_AXI_DATA_WIDTH/8){1'b0}};
        end else begin
            write_cmd_valid <= S_AXI_WVALID && S_AXI_WREADY;
            write_cmd_data  <= S_AXI_WDATA;
            write_cmd_strb  <= S_AXI_WSTRB;
        end
    end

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
            if (state_write == Idle) begin
                axi_awready <= 1'b1;
                axi_wready  <= 1'b0;
                state_write <= Waddr;
            end else if (state_write == Waddr) begin
                if (S_AXI_AWVALID && S_AXI_AWREADY) begin
                    axi_awaddr  <= S_AXI_AWADDR;
                    axi_awready <= 1'b0;
                    axi_wready  <= 1'b1;
                    state_write <= Wdata;
                end
            end else if (state_write == Wdata) begin
                if (S_AXI_WVALID && S_AXI_WREADY) begin
                    axi_wready  <= 1'b0;
                    state_write <= Wresp;
                end
            end else if (state_write == Wresp) begin
                if (write_cmd_valid) begin
                    axi_bvalid <= 1'b1;
                    axi_bresp  <= 2'b00;
                end else if (S_AXI_BREADY && axi_bvalid) begin
                    axi_bvalid  <= 1'b0;
                    axi_awready <= 1'b1;
                    state_write <= Waddr;
                end
            end else begin
                state_write <= Idle;
                axi_awready <= 1'b0;
                axi_wready  <= 1'b0;
                axi_bvalid  <= 1'b0;
            end
        end
    end

    // AXI 读通道状态机
    always_ff @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            axi_arready <= 1'b0;
            axi_rvalid  <= 1'b0;
            axi_rresp   <= 2'b00;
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
                        axi_rvalid  <= 1'b1;
                        axi_arready <= 1'b0;
                    end
                end
                Rdata: begin
                    if (S_AXI_RVALID && S_AXI_RREADY) begin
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

    // CLINT 寄存器写操作与 mtime 递增
    always_ff @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            msip        <= 1'b0;
            mtimecmp_lo <= 32'hFFFF_FFFF;
            mtimecmp_hi <= 32'hFFFF_FFFF;
            mtime_lo    <= 32'h0;
            mtime_hi    <= 32'h0;
        end else begin
            mtime_lo <= mtime_lo_plus1;
            mtime_hi <= mtime_lo_all1 ? mtime_hi_plus1 : mtime_hi;

            if (write_cmd_valid) begin
                case (axi_awaddr)
                    `CLINT_MSIP_ADDR: begin
                        if (clint_wstrb_word[0]) msip <= clint_wdata_word[0];
                    end
                    `CLINT_MTIMECMP_ADDR: begin
                        for (int i = 0; i < 4; i = i + 1)
                            if (clint_wstrb_word[i]) mtimecmp_lo[i*8+:8] <= clint_wdata_word[i*8+:8];
                        for (int i = 0; i < 4; i = i + 1)
                            if (bus_wstrb_high[i]) mtimecmp_hi[i*8+:8] <= bus_wdata_high[i*8+:8];
                    end
                    `CLINT_MTIMECMP_ADDR_H: begin
                        for (int i = 0; i < 4; i = i + 1)
                            if (clint_wstrb_word[i]) mtimecmp_hi[i*8+:8] <= clint_wdata_word[i*8+:8];
                    end
                    `CLINT_MTIME_ADDR: begin
                        for (int i = 0; i < 4; i = i + 1)
                            if (clint_wstrb_word[i]) mtime_lo[i*8+:8] <= clint_wdata_word[i*8+:8];
                        for (int i = 0; i < 4; i = i + 1)
                            if (bus_wstrb_high[i]) mtime_hi[i*8+:8] <= bus_wdata_high[i*8+:8];
                    end
                    `CLINT_MTIME_ADDR_H: begin
                        for (int i = 0; i < 4; i = i + 1)
                            if (clint_wstrb_word[i]) mtime_hi[i*8+:8] <= clint_wdata_word[i*8+:8];
                    end
                    default: ;
                endcase
            end
        end
    end

    // CLINT 寄存器读操作
    logic [31:0] clint_rdata;

    always_ff @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            clint_rdata <= 32'b0;
        end else if (S_AXI_ARVALID && S_AXI_ARREADY) begin
            case (S_AXI_ARADDR)
                `CLINT_MSIP_ADDR:       clint_rdata <= {31'b0, msip};
                `CLINT_MTIMECMP_ADDR:   clint_rdata <= mtimecmp_lo;
                `CLINT_MTIMECMP_ADDR_H: clint_rdata <= mtimecmp_hi;
                `CLINT_MTIME_ADDR:      clint_rdata <= mtime_lo;
                `CLINT_MTIME_ADDR_H:    clint_rdata <= mtime_hi;
                default:                clint_rdata <= 32'b0;
            endcase
        end
    end

    // RV64/64位总线扩展：访问低 64 位对齐地址时同拍锁存高 32 位，防止 64 位读高半字补 0 或跨拍撕裂
    generate
        if (C_S_AXI_DATA_WIDTH >= 64) begin : gen_bus64_rdata
            logic [31:0] clint_rdata_hi;

            always_ff @(posedge S_AXI_ACLK) begin
                if (!S_AXI_ARESETN) begin
                    clint_rdata_hi <= 32'b0;
                end else if (S_AXI_ARVALID && S_AXI_ARREADY) begin
                    case (S_AXI_ARADDR)
                        `CLINT_MTIMECMP_ADDR: clint_rdata_hi <= mtimecmp_hi;
                        `CLINT_MTIME_ADDR:    clint_rdata_hi <= mtime_hi;
                        default:              clint_rdata_hi <= 32'b0;
                    endcase
                end
            end

            if (C_S_AXI_DATA_WIDTH > 64) begin : gen_bus_gt64_rdata
                assign S_AXI_RDATA = axi_read_hi_lane ?
                                     {{(C_S_AXI_DATA_WIDTH - 64){1'b0}}, clint_rdata, 32'b0} :
                                     {{(C_S_AXI_DATA_WIDTH - 64){1'b0}}, clint_rdata_hi, clint_rdata};
            end else begin : gen_bus_eq64_rdata
                assign S_AXI_RDATA = axi_read_hi_lane ?
                                     {clint_rdata, 32'b0} :
                                     {clint_rdata_hi, clint_rdata};
            end
        end else begin : gen_bus32_rdata
            assign S_AXI_RDATA = clint_rdata;
        end
    endgenerate

endmodule

`default_nettype wire
