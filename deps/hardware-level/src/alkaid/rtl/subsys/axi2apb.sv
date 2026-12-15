`default_nettype none

`include "defines.svh"

// =============================================================================
// 模块名称：axi2apb
// 功能说明：AXI4-Full 到 APB 的单事务协议桥接器
// 设计要点：
//   1. 写地址与写数据可独立到达，桥接器在 AW/W 齐备后启动 APB 两拍（SETUP/ACCESS）访问。
//   2. 读写通道共享同一 APB 主状态机，一类访问完成后才允许另一类访问占用 APB。
//   3. 状态寄存器保持 PSEL、PENABLE 与 PADDR 稳定，避免外设选择与读数据跨过多层组合逻辑。
//   4. 地址位 [14:12] 译码 8 个固定 4 KiB APB 外设槽位，未命中时产生全零 PSEL。
// =============================================================================
module axi2apb #(
    parameter integer C_S_AXI_ID_WIDTH   = 2,
    parameter integer C_S_AXI_DATA_WIDTH = 32,
    parameter integer C_S_AXI_ADDR_WIDTH = 20,
    parameter integer C_APB_ADDR_WIDTH   = 20
) (
    // 原生 AXI4-Full 从端（将单拍 AW/AR 描述符序列化到 APB，完整保留事务 ID 响应）
    input  wire                                S_AXI_ACLK,
    input  wire                                S_AXI_ARESETN,
    input  wire [C_S_AXI_ID_WIDTH-1 : 0]       S_AXI_AWID,
    input  wire [C_S_AXI_ADDR_WIDTH-1 : 0]     S_AXI_AWADDR,
    input  wire [7 : 0]                        S_AXI_AWLEN,
    input  wire [2 : 0]                        S_AXI_AWSIZE,
    input  wire [1 : 0]                        S_AXI_AWBURST,
    input  wire                                S_AXI_AWLOCK,
    input  wire [3 : 0]                        S_AXI_AWCACHE,
    input  wire [2 : 0]                        S_AXI_AWPROT,
    input  wire [3 : 0]                        S_AXI_AWQOS,
    input  wire                                S_AXI_AWVALID,
    output wire                                S_AXI_AWREADY,
    input  wire [C_S_AXI_DATA_WIDTH-1 : 0]     S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] S_AXI_WSTRB,
    input  wire                                S_AXI_WLAST,
    input  wire                                S_AXI_WVALID,
    output wire                                S_AXI_WREADY,
    output wire [C_S_AXI_ID_WIDTH-1 : 0]       S_AXI_BID,
    output wire [1 : 0]                        S_AXI_BRESP,
    output wire                                S_AXI_BVALID,
    input  wire                                S_AXI_BREADY,
    input  wire [C_S_AXI_ID_WIDTH-1 : 0]       S_AXI_ARID,
    input  wire [C_S_AXI_ADDR_WIDTH-1 : 0]     S_AXI_ARADDR,
    input  wire [7 : 0]                        S_AXI_ARLEN,
    input  wire [2 : 0]                        S_AXI_ARSIZE,
    input  wire [1 : 0]                        S_AXI_ARBURST,
    input  wire                                S_AXI_ARLOCK,
    input  wire [3 : 0]                        S_AXI_ARCACHE,
    input  wire [2 : 0]                        S_AXI_ARPROT,
    input  wire [3 : 0]                        S_AXI_ARQOS,
    input  wire                                S_AXI_ARVALID,
    output wire                                S_AXI_ARREADY,
    output wire [C_S_AXI_ID_WIDTH-1 : 0]       S_AXI_RID,
    output wire [C_S_AXI_DATA_WIDTH-1 : 0]     S_AXI_RDATA,
    output wire [1 : 0]                        S_AXI_RRESP,
    output wire                                S_AXI_RLAST,
    output wire                                S_AXI_RVALID,
    input  wire                                S_AXI_RREADY,

    // APB 主端接口（数组形式的 PRDATA/PREADY/PSLVERR 对应多个外设槽位）
    output wire                                PCLK,
    output wire                                PRESETn,
    output wire [`APB_DEV_COUNT-1:0]           PSEL,
    output wire                                PENABLE,
    output wire [C_APB_ADDR_WIDTH-1:0]         PADDR,
    output wire                                PWRITE,
    output wire [31:0]                         PWDATA,
    input  wire [31:0]                         PRDATA [`APB_DEV_COUNT],
    input  wire [`APB_DEV_COUNT-1:0]           PREADY,
    input  wire [`APB_DEV_COUNT-1:0]           PSLVERR
);

    // -------------------------------------------------------------------------
    // 状态机类型定义
    // -------------------------------------------------------------------------
    // APB 主状态机：先进入 SETUP 建立阶段，再在 ACCESS 阶段等待目标外设 PREADY
    typedef enum logic [1:0] {
        IDLE   = 2'b00,
        SETUP  = 2'b01,
        ACCESS = 2'b10
    } apb_state_t;

    // 写状态机：分别记录 AW/W 到达，在 B 通道握手完成后释放资源
    typedef enum logic [2:0] {
        WRITE_IDLE = 3'b000,
        WRITE_ADDR = 3'b001,
        WRITE_DATA = 3'b010,
        WRITE_RESP = 3'b011,
        WRITE_WAIT = 3'b100
    } write_state_t;

    // 读状态机：锁存 AR 地址，APB 返回后按字节偏移回填至 AXI 读数据总线
    typedef enum logic [2:0] {
        READ_IDLE = 3'b000,
        READ_ADDR = 3'b001,
        READ_DATA = 3'b010,
        READ_RESP = 3'b011,
        READ_WAIT = 3'b100
    } read_state_t;

    // -------------------------------------------------------------------------
    // 内部寄存器与组合信号声明
    // -------------------------------------------------------------------------
    apb_state_t                            apb_state;
    write_state_t                          write_state;
    read_state_t                           read_state;

    // 已握手事务的地址、ID、数据与外设选择锁存
    logic [C_APB_ADDR_WIDTH-1:0]           awaddr_reg;
    logic [C_APB_ADDR_WIDTH-1:0]           araddr_reg;
    logic [C_S_AXI_ID_WIDTH-1:0]           awid_reg;
    logic [C_S_AXI_ID_WIDTH-1:0]           arid_reg;
    logic [C_APB_ADDR_WIDTH-1:0]           paddr_reg;
    logic [31:0]                           wdata_reg;
    logic [C_S_AXI_DATA_WIDTH-1:0]         rdata_reg;
    logic                                  write_reg;
    logic [1:0]                            resp_reg;
    logic [`APB_DEV_COUNT-1:0]             dev_sel_write;
    logic [`APB_DEV_COUNT-1:0]             dev_sel_read;

    // AXI 握手与响应输出寄存器
    logic                                  awready_reg;
    logic                                  wready_reg;
    logic [1:0]                            bresp_reg;
    logic                                  bvalid_reg;
    logic                                  arready_reg;
    logic [1:0]                            rresp_reg;
    logic                                  rvalid_reg;

    // APB 控制输出寄存器（SETUP/ACCESS 期间保持稳定）
    logic                                  penable_reg;
    logic [`APB_DEV_COUNT-1:0]             psel_reg;
    logic                                  pwrite_reg;

    // 共享 APB 启动请求、归属标志与完成脉冲
    logic                                  apb_start_write;
    logic                                  apb_start_read;
    logic                                  apb_start;
    logic                                  axi_write;
    logic                                  axi_read;
    logic                                  apb_read_done;
    logic                                  apb_write_done;
    logic                                  apb_ready;
    logic                                  apb_slverr;
    logic [31:0]                           rdata_mux;

    // -------------------------------------------------------------------------
    // 辅助函数：APB 静态地址译码与宽总线 32-bit 字对齐
    // -------------------------------------------------------------------------
    // 地址译码只产生独热 PSEL；未命中窗口返回全零，外层可据此报告错误
    function automatic logic [`APB_DEV_COUNT-1:0] addr_decode(
        input logic [C_APB_ADDR_WIDTH-1:0] addr
    );
        logic [2:0] dev_idx;
        begin
            addr_decode = '0;
            // 地址位 [14:12] 选择 APB 外设编号；每个编号对应 4 KiB 软件可见窗口
            dev_idx = addr[14:12];
            case (dev_idx)
                3'd0: addr_decode[0] = 1'b1;  // 槽位 0：定时器
                3'd1: addr_decode[1] = 1'b1;  // 槽位 1：SPI
                3'd2: addr_decode[2] = 1'b1;  // 槽位 2：I2C0
                3'd3: addr_decode[3] = 1'b1;  // 槽位 3：I2C1
                3'd4: addr_decode[4] = 1'b1;  // 槽位 4：UART0
                3'd5: addr_decode[5] = 1'b1;  // 槽位 5：UART1
                3'd6: addr_decode[6] = 1'b1;  // 槽位 6：GPIO0
                3'd7: addr_decode[7] = 1'b1;  // 槽位 7：GPIO1
            endcase
        end
    endfunction

    // 宽 AXI 数据总线访问 32 位 APB 时，按地址低位提取对应 32-bit 写字
    function automatic logic [31:0] select_apb_wdata(
        input logic [C_S_AXI_DATA_WIDTH-1:0] data,
        input logic [C_APB_ADDR_WIDTH-1:0]   addr
    );
        integer byte_offset;
        integer bit_offset;
        begin
            byte_offset      = int'($unsigned(addr)) % (C_S_AXI_DATA_WIDTH / 8);
            bit_offset       = (byte_offset & 32'hffff_fffc) * 8;
            select_apb_wdata = data[bit_offset+:32];
        end
    endfunction

    // APB 读出的 32 位数据按相同字节偏移回填至 AXI 读数据总线
    function automatic logic [C_S_AXI_DATA_WIDTH-1:0] align_apb_rdata(
        input logic [31:0]                 data,
        input logic [C_APB_ADDR_WIDTH-1:0] addr
    );
        integer byte_offset;
        integer bit_offset;
        begin
            byte_offset                     = int'($unsigned(addr)) % (C_S_AXI_DATA_WIDTH / 8);
            bit_offset                      = (byte_offset & 32'hffff_fffc) * 8;
            align_apb_rdata                 = {C_S_AXI_DATA_WIDTH{1'b0}};
            align_apb_rdata[bit_offset+:32] = data;
        end
    endfunction

    // -------------------------------------------------------------------------
    // 端口映射与共享 APB 完成条件组合逻辑
    // -------------------------------------------------------------------------
    // PCLK 与 PRESETn 直接继承 AXI 时钟与复位，保持桥接器与外设同域
    assign PCLK           = S_AXI_ACLK;
    assign PRESETn        = S_AXI_ARESETN;

    assign apb_start      = apb_start_write | apb_start_read;

    // AXI 与 APB 输出均由已寄存事务状态驱动，减少译码与外设返回信号的组合扇入
    assign S_AXI_AWREADY  = awready_reg;
    assign S_AXI_WREADY   = wready_reg;
    assign S_AXI_BID      = awid_reg;
    assign S_AXI_BRESP    = bresp_reg;
    assign S_AXI_BVALID   = bvalid_reg | apb_write_done;
    assign S_AXI_ARREADY  = arready_reg;
    assign S_AXI_RID      = arid_reg;
    assign S_AXI_RDATA    = rdata_reg;
    assign S_AXI_RRESP    = rresp_reg;
    assign S_AXI_RVALID   = rvalid_reg;
    assign S_AXI_RLAST    = rvalid_reg;

    assign PSEL           = psel_reg;
    assign PENABLE        = penable_reg;
    assign PADDR          = paddr_reg;
    assign PWRITE         = pwrite_reg;
    assign PWDATA         = wdata_reg;

    // 仅观察当前读/写事务选中外设的 PREADY 与 PSLVERR
    assign apb_ready      = pwrite_reg ? (|(PREADY  & dev_sel_write)) : (|(PREADY  & dev_sel_read));
    assign apb_slverr     = pwrite_reg ? (|(PSLVERR & dev_sel_write)) : (|(PSLVERR & dev_sel_read));
    assign apb_read_done  = (apb_state == ACCESS) && (!pwrite_reg) && apb_ready;
    assign apb_write_done = (apb_state == ACCESS) && (pwrite_reg)  && apb_ready;

    // -------------------------------------------------------------------------
    // 地址译码与外设读数据多路选择组合逻辑
    // -------------------------------------------------------------------------
    // 分别对已锁存的 AW/AR 地址译码，使读写请求在等待共享 APB 时保持各自选择结果
    always_comb begin
        dev_sel_write = addr_decode(awaddr_reg);
        dev_sel_read  = addr_decode(araddr_reg);
    end

    // 按当前独热 psel_reg 选择对应外设槽位的 PRDATA
    always_comb begin
        rdata_mux = 32'd0;
        for (int i = 0; i < `APB_DEV_COUNT; i++) begin
            if (psel_reg[i]) begin
                rdata_mux = PRDATA[i];
            end
        end
    end

    // -------------------------------------------------------------------------
    // 事务 ID 锁存（在 AW/AR 握手拍捕获，供延迟返回响应时匹配）
    // -------------------------------------------------------------------------
    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            awid_reg <= '0;
            arid_reg <= '0;
        end else begin
            if (S_AXI_AWVALID && S_AXI_AWREADY) begin
                awid_reg <= S_AXI_AWID;
            end
            if (S_AXI_ARVALID && S_AXI_ARREADY) begin
                arid_reg <= S_AXI_ARID;
            end
        end
    end

    // -------------------------------------------------------------------------
    // AXI 写状态机（AW/W 独立接收，APB 写完成后等待 BREADY 释放）
    // -------------------------------------------------------------------------
    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            write_state     <= WRITE_IDLE;
            awready_reg     <= 1'b0;
            wready_reg      <= 1'b0;
            bvalid_reg      <= 1'b0;
            bresp_reg       <= 2'b00;  // OKAY
            axi_write       <= 1'b0;
            apb_start_write <= 1'b0;
            wdata_reg       <= 32'd0;
            awaddr_reg      <= '0;
        end else begin
            case (write_state)
                WRITE_IDLE: begin
                    awready_reg     <= 1'b1;
                    wready_reg      <= 1'b1;
                    axi_write       <= 1'b0;  // 写状态机空闲时不申请共享 APB
                    apb_start_write <= 1'b0;

                    if (S_AXI_AWVALID && S_AXI_AWREADY) begin
                        awaddr_reg  <= S_AXI_AWADDR[C_APB_ADDR_WIDTH-1:0];
                        awready_reg <= 1'b0;

                        if (S_AXI_WVALID) begin
                            wdata_reg  <= select_apb_wdata(
                                S_AXI_WDATA, S_AXI_AWADDR[C_APB_ADDR_WIDTH-1:0]
                            );
                            wready_reg <= 1'b0;
                            if ((apb_state == IDLE) && (read_state == READ_IDLE)) begin
                                write_state     <= WRITE_RESP;
                                axi_write       <= 1'b1;
                                apb_start_write <= 1'b1;
                            end else begin
                                write_state     <= WRITE_WAIT;
                                axi_write       <= 1'b1;
                                apb_start_write <= 1'b0;
                            end
                        end else begin
                            write_state <= WRITE_DATA;
                        end
                    end
                end

                WRITE_DATA: begin
                    if (S_AXI_WVALID) begin
                        wdata_reg  <= select_apb_wdata(S_AXI_WDATA, awaddr_reg);
                        wready_reg <= 1'b0;
                        if ((apb_state == IDLE) && (read_state == READ_IDLE)) begin
                            write_state     <= WRITE_RESP;
                            axi_write       <= 1'b1;
                            apb_start_write <= 1'b1;
                        end else begin
                            write_state     <= WRITE_WAIT;
                            axi_write       <= 1'b1;
                            apb_start_write <= 1'b0;
                        end
                    end
                end

                WRITE_WAIT: begin
                    if (apb_state == IDLE) begin
                        write_state     <= WRITE_RESP;
                        apb_start_write <= 1'b1;
                    end else begin
                        apb_start_write <= 1'b0;
                    end
                end

                WRITE_RESP: begin
                    apb_start_write <= 1'b0;

                    if (apb_write_done) begin
                        bvalid_reg <= 1'b1;
                        bresp_reg  <= apb_slverr ? 2'b10 : 2'b00;  // SLVERR / OKAY
                    end

                    if (S_AXI_BREADY && S_AXI_BVALID) begin
                        bvalid_reg      <= 1'b0;
                        write_state     <= WRITE_IDLE;
                        awready_reg     <= 1'b1;
                        wready_reg      <= 1'b1;
                        axi_write       <= 1'b0;
                        apb_start_write <= 1'b0;
                    end
                end

                default: begin
                    write_state <= WRITE_IDLE;
                end
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // AXI 读状态机（AR 握手后独占 APB，ACCESS 完成时锁存读数据与响应码）
    // -------------------------------------------------------------------------
    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            read_state     <= READ_IDLE;
            arready_reg    <= 1'b0;
            rvalid_reg     <= 1'b0;
            rresp_reg      <= 2'b00;  // OKAY
            rdata_reg      <= '0;
            araddr_reg     <= '0;
            axi_read       <= 1'b0;
            apb_start_read <= 1'b0;
        end else begin
            case (read_state)
                READ_IDLE: begin
                    arready_reg    <= 1'b1;
                    axi_read       <= 1'b0;
                    apb_start_read <= 1'b0;

                    if (S_AXI_ARVALID && S_AXI_ARREADY) begin
                        araddr_reg  <= S_AXI_ARADDR[C_APB_ADDR_WIDTH-1:0];
                        arready_reg <= 1'b0;
                        if ((apb_state == IDLE) && (write_state == WRITE_IDLE) &&
                            !(S_AXI_AWVALID && S_AXI_AWREADY)) begin
                            read_state     <= READ_DATA;
                            axi_read       <= 1'b1;
                            apb_start_read <= 1'b1;
                        end else begin
                            read_state     <= READ_WAIT;
                            axi_read       <= 1'b1;
                            apb_start_read <= 1'b0;
                        end
                    end
                end

                READ_WAIT: begin
                    if ((apb_state == IDLE) && (write_state == WRITE_IDLE)) begin
                        read_state     <= READ_DATA;
                        apb_start_read <= 1'b1;
                    end else begin
                        apb_start_read <= 1'b0;
                    end
                end

                READ_DATA: begin
                    apb_start_read <= 1'b0;
                    rvalid_reg     <= 1'b0;
                    if (apb_read_done) begin
                        rvalid_reg <= 1'b1;
                        rresp_reg  <= apb_slverr ? 2'b10 : 2'b00;  // SLVERR / OKAY
                        rdata_reg  <= align_apb_rdata(rdata_mux, araddr_reg);
                        read_state <= READ_RESP;
                    end
                end

                READ_RESP: begin
                    if (S_AXI_RREADY && S_AXI_RVALID) begin
                        rvalid_reg     <= 1'b0;
                        read_state     <= READ_IDLE;
                        arready_reg    <= 1'b1;
                        axi_read       <= 1'b0;
                        apb_start_read <= 1'b0;
                    end
                end

                default: begin
                    read_state <= READ_IDLE;
                end
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // 共享 APB 主状态机（严格执行 IDLE -> SETUP -> ACCESS 两拍时序）
    // -------------------------------------------------------------------------
    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            apb_state   <= IDLE;
            psel_reg    <= '0;
            penable_reg <= 1'b0;
            pwrite_reg  <= 1'b0;
            paddr_reg   <= '0;
        end else begin
            case (apb_state)
                IDLE: begin
                    penable_reg <= 1'b0;
                    psel_reg    <= '0;

                    if (apb_start) begin
                        apb_state  <= SETUP;
                        psel_reg   <= axi_write ? dev_sel_write : (axi_read ? dev_sel_read : '0);
                        paddr_reg  <= axi_write ? awaddr_reg : araddr_reg;
                        pwrite_reg <= axi_write;
                    end
                end

                SETUP: begin
                    apb_state   <= ACCESS;
                    penable_reg <= 1'b1;
                end

                ACCESS: begin
                    if (apb_ready) begin
                        apb_state   <= IDLE;
                        penable_reg <= 1'b0;
                        psel_reg    <= '0;
                    end
                end

                default: begin
                    apb_state <= IDLE;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
