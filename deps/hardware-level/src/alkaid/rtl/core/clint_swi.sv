`timescale 1 ns / 1 ps
`include "defines.svh"

// CLINT 软件中断 AXI4-Full 从端保存软件中断寄存器并输出中断请求
module clint_swi #(
    parameter integer C_S_AXI_ID_WIDTH   = 2,
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 16,
    parameter integer HART_COUNT         = 1
) (
    input  wire                                S_AXI_ACLK,
    input  wire                                S_AXI_ARESETN,
    input  wire [C_S_AXI_ID_WIDTH-1 : 0]       S_AXI_AWID,
    input  wire [    C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_AWADDR,
    input  wire [                       7 : 0] S_AXI_AWLEN,
    input  wire [                       2 : 0] S_AXI_AWSIZE,
    input  wire [                       1 : 0] S_AXI_AWBURST,
    input  wire                                S_AXI_AWLOCK,
    input  wire [                       3 : 0] S_AXI_AWCACHE,
    input  wire [                       2 : 0] S_AXI_AWPROT,
    input  wire [                       3 : 0] S_AXI_AWQOS,
    input  wire                                S_AXI_AWVALID,
    output wire                                S_AXI_AWREADY,
    input  wire [    C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] S_AXI_WSTRB,
    input  wire                                S_AXI_WLAST,
    input  wire                                S_AXI_WVALID,
    output wire                                S_AXI_WREADY,
    output wire [C_S_AXI_ID_WIDTH-1 : 0]       S_AXI_BID,
    output wire [                       1 : 0] S_AXI_BRESP,
    output wire                                S_AXI_BVALID,
    input  wire                                S_AXI_BREADY,
    input  wire [C_S_AXI_ID_WIDTH-1 : 0]       S_AXI_ARID,
    input  wire [    C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_ARADDR,
    input  wire [                       7 : 0] S_AXI_ARLEN,
    input  wire [                       2 : 0] S_AXI_ARSIZE,
    input  wire [                       1 : 0] S_AXI_ARBURST,
    input  wire                                S_AXI_ARLOCK,
    input  wire [                       3 : 0] S_AXI_ARCACHE,
    input  wire [                       2 : 0] S_AXI_ARPROT,
    input  wire [                       3 : 0] S_AXI_ARQOS,
    input  wire                                S_AXI_ARVALID,
    output wire                                S_AXI_ARREADY,
    output wire [C_S_AXI_ID_WIDTH-1 : 0]       S_AXI_RID,
    output wire [    C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_RDATA,
    output wire [                       1 : 0] S_AXI_RRESP,
    output wire                                S_AXI_RLAST,
    output wire                                S_AXI_RVALID,
    input  wire                                S_AXI_RREADY,
    output wire [HART_COUNT-1:0]               timer_irq,
    output wire [HART_COUNT-1:0]               soft_irq
);

    reg  [C_S_AXI_ADDR_WIDTH-1 : 0] axi_awaddr;
    reg  [C_S_AXI_ID_WIDTH-1 : 0]   axi_awid;
    reg  [C_S_AXI_ID_WIDTH-1 : 0]   axi_arid;
    reg                             axi_awready;
    reg                             axi_wready;
    reg  [                   1 : 0] axi_bresp;
    reg                             axi_bvalid;
    reg                             axi_arready;
    reg  [                   1 : 0] axi_rresp;
    reg                             axi_rvalid;

    // 只有 64 位 AXI 响应需要保存当前访问的是高 32 位还是低 32 位
    // 32 位配置不生成该状态，因为读地址的高位没有接收端
    wire                            axi_read_hi_lane;
    generate
        if (C_S_AXI_DATA_WIDTH >= 64) begin : gen_axi_read_hi_lane
            reg axi_read_hi_lane_q;
            assign axi_read_hi_lane = axi_read_hi_lane_q;
            always @(posedge S_AXI_ACLK) begin
                if (S_AXI_ARESETN == 1'b0) begin
                    axi_read_hi_lane_q <= 1'b0;
                end else if (S_AXI_ARVALID && S_AXI_ARREADY) begin
                    axi_read_hi_lane_q <= S_AXI_ARADDR[2];
                end
            end
        end else begin : gen_axi_read_low_lane
            assign axi_read_hi_lane = 1'b0;
        end
    endgenerate

    // 在将命令译码至 CLINT 寄存器组前，于本地寄存位置完成 AXI 写握手
    // W 通道可能包含较长的 LSU 和互连控制路径，只有 write_cmd_valid 使用该活动状态
    // 定时器寄存器的写使能在下一拍由本地寄存副本驱动，写数据寄存器不复制该时钟使能
    reg                             write_cmd_valid;
    reg [C_S_AXI_DATA_WIDTH-1 : 0] write_cmd_data;
    reg [(C_S_AXI_DATA_WIDTH/8)-1 : 0] write_cmd_strb;


    // CLINT寄存器
    reg [HART_COUNT-1:0] msip;
    reg [31:0] mtimecmp_lo [0:HART_COUNT-1];
    reg [31:0] mtimecmp_hi [0:HART_COUNT-1];
    reg [31:0] mtime_lo, mtime_hi;

    // Each hart owns a standard CLINT MSIP/MTIMECMP slot while MTIME remains
    // shared.  Register the 64-bit comparator output per hart so cross-core
    // timer_irq routing starts from a flop rather than a 64-bit carry chain.
    logic [HART_COUNT-1:0] timer_irq_q;
    for (genvar irq_hart = 0; irq_hart < HART_COUNT; irq_hart++) begin : gen_hart_irq
        always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
            if (!S_AXI_ARESETN) begin
                timer_irq_q[irq_hart] <= 1'b0;
            end else begin
                timer_irq_q[irq_hart] <=
                    ({mtime_hi, mtime_lo} >= {mtimecmp_hi[irq_hart], mtimecmp_lo[irq_hart]});
            end
        end
        assign timer_irq[irq_hart] = timer_irq_q[irq_hart];
        assign soft_irq[irq_hart]  = msip[irq_hart];
    end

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

    always @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            axi_awid <= '0;
            axi_arid <= '0;
        end else begin
            if (S_AXI_AWVALID && S_AXI_AWREADY) axi_awid <= S_AXI_AWID;
            if (S_AXI_ARVALID && S_AXI_ARREADY) axi_arid <= S_AXI_ARID;
        end
    end

    reg [1:0] state_write;
    reg [1:0] state_read;
    localparam Idle = 2'b00, Wresp = 2'b01, Raddr = 2'b10,
               Rdata = 2'b11, Waddr = 2'b10, Wdata = 2'b11;

    wire [31:0] bus_wdata_low = write_cmd_data[31:0];
    wire [ 3:0] bus_wstrb_low = write_cmd_strb[3:0];
    wire [31:0] bus_wdata_high;
    wire [ 3:0] bus_wstrb_high;

    generate
        if (C_S_AXI_DATA_WIDTH >= 64) begin : gen_bus64_lane
            assign bus_wdata_high = write_cmd_data[63:32];
            assign bus_wstrb_high = write_cmd_strb[7:4];
        end else begin : gen_bus32_lane
            assign bus_wdata_high = 32'b0;
            assign bus_wstrb_high = 4'b0;
        end
    endgenerate

    wire        word_hi_lane     = (C_S_AXI_DATA_WIDTH >= 64) && axi_awaddr[2];
    wire [31:0] clint_wdata_word = word_hi_lane ? bus_wdata_high : bus_wdata_low;
    wire [ 3:0] clint_wstrb_word = word_hi_lane ? bus_wstrb_high : bus_wstrb_low;

    always @(posedge S_AXI_ACLK) begin
        if (S_AXI_ARESETN == 1'b0) begin
            write_cmd_valid <= 1'b0;
            write_cmd_data  <= {C_S_AXI_DATA_WIDTH{1'b0}};
            write_cmd_strb  <= {(C_S_AXI_DATA_WIDTH/8){1'b0}};
        end else begin
            write_cmd_valid <= S_AXI_WVALID && S_AXI_WREADY;
            write_cmd_data  <= S_AXI_WDATA;
            write_cmd_strb  <= S_AXI_WSTRB;
        end
    end

    always @(posedge S_AXI_ACLK) begin
        if (S_AXI_ARESETN == 1'b0) begin
            axi_awready <= 0;
            axi_wready  <= 0;
            axi_bvalid  <= 0;
            axi_bresp   <= 0;
            axi_awaddr  <= 0;
            state_write <= Idle;
        end else begin
            if (state_write == Idle) begin
                if (S_AXI_ARESETN == 1'b1) begin
                    axi_awready <= 1'b1;
                    axi_wready  <= 1'b0;
                    state_write <= Waddr;
                end else state_write <= state_write;
            end else if (state_write == Waddr) begin
                if (S_AXI_AWVALID && S_AXI_AWREADY) begin
                    axi_awaddr <= S_AXI_AWADDR;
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
                    // 命令也在该沿执行，因此在寄存器写入前无法观察到响应
                    axi_bvalid <= 1'b1;
                    axi_bresp  <= 2'b00;
                end else if (S_AXI_BREADY && axi_bvalid) begin
                    axi_bvalid  <= 1'b0;
                    axi_awready <= 1'b1;
                    state_write <= Waddr;
                end
            end else begin
                // X/Z 状态不匹配任何合法编码，下一拍恢复到安全空闲状态
                state_write <= Idle;
                axi_awready <= 1'b0;
                axi_wready  <= 1'b0;
                axi_bvalid  <= 1'b0;
            end
        end
    end

    always @(posedge S_AXI_ACLK) begin
        if (S_AXI_ARESETN == 1'b0) begin
            axi_arready <= 1'b0;
            axi_rvalid  <= 1'b0;
            axi_rresp   <= 2'b00;
            state_read  <= Idle;
        end else begin
            case (state_read)
                Idle: begin
                    if (S_AXI_ARESETN == 1'b1) begin
                        state_read  <= Raddr;
                        axi_arready <= 1'b1;
                    end else state_read <= state_read;
                end
                Raddr: begin
                    if (S_AXI_ARVALID && S_AXI_ARREADY) begin
                        state_read  <= Rdata;
                        axi_rvalid  <= 1'b1;
                        axi_arready <= 1'b0;
                    end else state_read <= state_read;
                end
                Rdata: begin
                    if (S_AXI_RVALID && S_AXI_RREADY) begin
                        axi_rvalid  <= 1'b0;
                        axi_arready <= 1'b1;
                        state_read  <= Raddr;
                    end else state_read <= state_read;
                end
                default: begin
                    state_read  <= Idle;
                    axi_arready <= 1'b0;
                    axi_rvalid  <= 1'b0;
                end
            endcase
        end
    end

    // 写操作
    always @(posedge S_AXI_ACLK) begin
        if (S_AXI_ARESETN == 1'b0) begin
            msip <= {HART_COUNT{1'b0}};
            for (int reset_hart = 0; reset_hart < HART_COUNT; reset_hart++) begin
                mtimecmp_lo[reset_hart] <= 32'hFFFF_FFFF;
                mtimecmp_hi[reset_hart] <= 32'hFFFF_FFFF;
            end
            mtime_lo    <= 32'h0;  // 复位低 32 位计时值
            mtime_hi    <= 32'h0;  // 复位高 32 位计时值
        end else begin

            // 每个时钟周期将 64 位 mtime 加一
            {mtime_hi, mtime_lo} <= {mtime_hi, mtime_lo} + 64'd1;

            if (write_cmd_valid) begin
                for (int write_hart = 0; write_hart < HART_COUNT; write_hart++) begin
                    if (axi_awaddr == C_S_AXI_ADDR_WIDTH'(
                        `CLINT_MSIP_ADDR + write_hart * 4)) begin
                        if (clint_wstrb_word[0]) begin
                            msip[write_hart] <= clint_wdata_word[0];
                        end
                    end
                    if (axi_awaddr == C_S_AXI_ADDR_WIDTH'(
                        `CLINT_MTIMECMP_ADDR + write_hart * 8)) begin
                        for (int cmp_lo_byte = 0; cmp_lo_byte < 4; cmp_lo_byte++) begin
                            if (clint_wstrb_word[cmp_lo_byte]) begin
                                mtimecmp_lo[write_hart][cmp_lo_byte*8+:8] <=
                                    clint_wdata_word[cmp_lo_byte*8+:8];
                            end
                            if (bus_wstrb_high[cmp_lo_byte]) begin
                                mtimecmp_hi[write_hart][cmp_lo_byte*8+:8] <=
                                    bus_wdata_high[cmp_lo_byte*8+:8];
                            end
                        end
                    end
                    if (axi_awaddr == C_S_AXI_ADDR_WIDTH'(
                        `CLINT_MTIMECMP_ADDR_H + write_hart * 8)) begin
                        for (int cmp_hi_byte = 0; cmp_hi_byte < 4; cmp_hi_byte++) begin
                            if (clint_wstrb_word[cmp_hi_byte]) begin
                                mtimecmp_hi[write_hart][cmp_hi_byte*8+:8] <=
                                    clint_wdata_word[cmp_hi_byte*8+:8];
                            end
                        end
                    end
                end
                case (axi_awaddr)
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

    // 读操作
    reg [31:0] clint_rdata;

    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            clint_rdata <= 32'b0;
        end else if (S_AXI_ARVALID && S_AXI_ARREADY) begin
            clint_rdata <= 32'b0;
            for (int read_hart = 0; read_hart < HART_COUNT; read_hart++) begin
                if (S_AXI_ARADDR == C_S_AXI_ADDR_WIDTH'(
                    `CLINT_MSIP_ADDR + read_hart * 4)) begin
                    clint_rdata <= {31'b0, msip[read_hart]};
                end
                if (S_AXI_ARADDR == C_S_AXI_ADDR_WIDTH'(
                    `CLINT_MTIMECMP_ADDR + read_hart * 8)) begin
                    clint_rdata <= mtimecmp_lo[read_hart];
                end
                if (S_AXI_ARADDR == C_S_AXI_ADDR_WIDTH'(
                    `CLINT_MTIMECMP_ADDR_H + read_hart * 8)) begin
                    clint_rdata <= mtimecmp_hi[read_hart];
                end
            end
            case (S_AXI_ARADDR)
                `CLINT_MTIME_ADDR:      clint_rdata <= mtime_lo;
                `CLINT_MTIME_ADDR_H:    clint_rdata <= mtime_hi;
                default: ;
            endcase
        end
    end

    generate
        if (C_S_AXI_DATA_WIDTH >= 64) begin : gen_bus64_rdata
            assign S_AXI_RDATA = axi_read_hi_lane ? {clint_rdata, 32'b0} : {{(C_S_AXI_DATA_WIDTH - 32) {1'b0}}, clint_rdata};
        end else begin : gen_bus32_rdata
            assign S_AXI_RDATA = clint_rdata;
        end
    endgenerate

endmodule
