`timescale 1 ns / 1 ps

// ============================================================================
// 模块名称: ns16550a_uart_apb
// 功能描述: 标准 Linux ns16550a 兼容 APB 串口控制器（reg-shift=<2>, reg-io-width=<4>）
//           完整实现 16550A 寄存器组与中断语义：
//             0x00 : RBR（读）/ THR（写）/ DLL（DLAB=1 读写）
//             0x04 : IER（读写）/ DLM（DLAB=1 读写）
//             0x08 : IIR（只读，含 FIFO 标志 bit[7:6] 与严格优先级）/ FCR（只写）
//             0x0C : LCR（读写，bit7=DLAB）
//             0x10 : MCR（读写，bit4=Loopback 内部环回，供 Linux 8250 自动探测）
//             0x14 : LSR（只读，DR/OE/THRE/TEMT）
//             0x18 : MSR（只读，环回映射与 Modem 状态）
//             0x1C : SCR（读写，8 位暂存寄存器）
//           提供 Verilator 仿真旁路收发端口（sim_tx_* / sim_rx_*），支持实时打印
//           TX 字符与零波特率延迟注入 RX 命令（如 "uname -a\n"），并内置 CTI 超时中断。
// ============================================================================
module ns16550a_uart_apb #(
    parameter int APB_ADDR_WIDTH  = 12,   // APB 从端地址位宽（默认 4KB）
    parameter int FIFO_DEPTH      = 16,   // TX/RX FIFO 深度（标准 16550A 为 16 字节）
    parameter int RX_TIMEOUT_CYC  = 64,   // RX 字符超时中断（CTI）计数阈值（拍）
    parameter bit SIM_INSTANT_TX  = 1'b1  // 1: 仿真高速模式（每拍排出 1 字节 TX FIFO）
) (
    // APB 时钟与复位
    input  wire                      PCLK,
    input  wire                      PRESETn,

    // 标准 APB 从端接口
    input  wire [APB_ADDR_WIDTH-1:0] PADDR,
    input  wire [31:0]               PWDATA,
    input  wire                      PWRITE,
    input  wire                      PSEL,
    input  wire                      PENABLE,
    output wire [31:0]               PRDATA,
    output wire                      PREADY,
    output wire                      PSLVERR,

    // 传统串行引脚（空闲高电平，保持与 SoC 顶层端口兼容）
    input  wire                      rx_i,
    output wire                      tx_o,

    // 中断输出至 PLIC（高电平有效）
    output wire                      irq_o,

    // 仿真旁路 TX 输出接口（软件写 THR 且非环回时单拍有效，便于 Verilator 实时打印 stdout）
    output wire                      sim_tx_valid_o,
    output wire [7:0]                sim_tx_data_o,

    // 仿真旁路 RX 注入接口（Verilator 通过 valid/ready 握手向 RX FIFO 注入字节）
    input  wire                      sim_rx_valid_i,
    input  wire [7:0]                sim_rx_data_i,
    output wire                      sim_rx_ready_o
);

    localparam int PTR_W = $clog2(FIFO_DEPTH);
    localparam int CNT_W = $clog2(FIFO_DEPTH + 1);
    localparam logic [CNT_W-1:0] FIFO_DEPTH_U = CNT_W'(FIFO_DEPTH);

    // 寄存器字地址偏移（reg-shift = 2 -> PADDR[4:2]）
    localparam logic [2:0] REG_RBR_THR_DLL = 3'd0;
    localparam logic [2:0] REG_IER_DLM     = 3'd1;
    localparam logic [2:0] REG_IIR_FCR     = 3'd2;
    localparam logic [2:0] REG_LCR         = 3'd3;
    localparam logic [2:0] REG_MCR         = 3'd4;
    localparam logic [2:0] REG_LSR         = 3'd5;
    localparam logic [2:0] REG_MSR         = 3'd6;
    localparam logic [2:0] REG_SCR         = 3'd7;

    // ------------------------------------------------------------------------
    // APB 访问握手信号
    // ------------------------------------------------------------------------
    wire       apb_wr   = PSEL && PENABLE && PWRITE;
    wire       apb_rd   = PSEL && PENABLE && !PWRITE;
    wire [2:0] reg_addr = PADDR[4:2];

    assign PREADY  = 1'b1;
    assign PSLVERR = 1'b0;

    // ------------------------------------------------------------------------
    // 架构寄存器定义
    // ------------------------------------------------------------------------
    logic [7:0] dll_q;
    logic [7:0] dlm_q;
    logic [3:0] ier_q;          // [3]:EDSSI, [2]:ELSI, [1]:ETBEI, [0]:ERBFI
    logic [7:0] lcr_q;          // [7]:DLAB
    logic [4:0] mcr_q;          // [4]:LOOP, [3]:OUT2, [2]:OUT1, [1]:RTS, [0]:DTR
    logic [7:0] scr_q;          // 8 位暂存寄存器
    logic       fcr_fifo_en_q;  // FCR[0] FIFO 使能
    logic [1:0] fcr_trig_q;     // FCR[7:6] RX 触发阈值
    logic       lsr_oe_q;       // LSR[1] 接收溢出标志
    logic [3:0] msr_delta_q;    // MSR[3:0] Modem 状态变化标志
    logic [3:0] msr_prev_q;     // 上一拍 Modem 状态高位
    logic       thre_ip_q;      // THRE 中断挂起锁存

    // ------------------------------------------------------------------------
    // TX FIFO（环形队列）与仿真高速排出逻辑
    // ------------------------------------------------------------------------
    logic [7:0]       tx_mem_q [0:FIFO_DEPTH-1];
    logic [PTR_W-1:0] tx_wr_ptr_q;
    logic [PTR_W-1:0] tx_rd_ptr_q;
    logic [CNT_W-1:0] tx_cnt_q;

    wire tx_empty = (tx_cnt_q == '0);
    wire tx_full  = (tx_cnt_q == FIFO_DEPTH_U);

    // 仿真高速 TX 旁路输出寄存（打一拍输出，避免组合路径）
    logic       sim_tx_valid_q;
    logic [7:0] sim_tx_data_q;
    assign sim_tx_valid_o = sim_tx_valid_q;
    assign sim_tx_data_o  = sim_tx_data_q;
    assign tx_o           = 1'b1; // 空闲高电平（仿真输出经由 sim_tx_* 端口）

    // ------------------------------------------------------------------------
    // RX FIFO（环形队列）与 CTI 超时计数器
    // ------------------------------------------------------------------------
    logic [7:0]       rx_mem_q [0:FIFO_DEPTH-1];
    logic [PTR_W-1:0] rx_wr_ptr_q;
    logic [PTR_W-1:0] rx_rd_ptr_q;
    logic [CNT_W-1:0] rx_cnt_q;
    logic [15:0]      rx_timeout_cnt_q;
    logic             rx_cti_q;

    wire rx_empty = (rx_cnt_q == '0);
    wire rx_full  = (rx_cnt_q == FIFO_DEPTH_U);

    // 非环回模式且 RX FIFO 未满时接收外部仿真注入字节
    assign sim_rx_ready_o = !rx_full && !mcr_q[4];

    // ------------------------------------------------------------------------
    // 状态寄存器（LSR / MSR）与中断仲裁（IIR）组合逻辑
    // ------------------------------------------------------------------------
    wire [7:0] lsr_val = {
        1'b0,       // [7] RX FIFO 错误
        tx_empty,   // [6] TEMT：发送移位器与 FIFO 均为空
        tx_empty,   // [5] THRE：发送保持寄存器/FIFO 为空
        1'b0,       // [4] BI
        1'b0,       // [3] FE
        1'b0,       // [2] PE
        lsr_oe_q,   // [1] OE：接收溢出
        !rx_empty   // [0] DR：接收数据就绪
    };

    // 环回模式下按 16550A 规范将 MCR[3:0] 映射到 MSR[7:4]：{OUT2, OUT1, RTS, DTR} -> {DCD, RI, DSR, CTS}
    wire [3:0] msr_high_now = mcr_q[4] ? {mcr_q[3], mcr_q[2], mcr_q[0], mcr_q[1]} : 4'b1011;
    wire [7:0] msr_val      = {msr_high_now, msr_delta_q};

    // RX FIFO 触发阈值判定
    logic [CNT_W-1:0] rx_trig_level;
    always_comb begin
        if (!fcr_fifo_en_q) begin
            rx_trig_level = CNT_W'(1);
        end else begin
            case (fcr_trig_q)
                2'b00:   rx_trig_level = CNT_W'(1);
                2'b01:   rx_trig_level = CNT_W'(4);
                2'b10:   rx_trig_level = CNT_W'(8);
                default: rx_trig_level = CNT_W'(14);
            endcase
        end
    end

    wire int_rls  = ier_q[2] && lsr_oe_q;
    wire int_rda  = ier_q[0] && (rx_cnt_q >= rx_trig_level);
    wire int_cti  = ier_q[0] && fcr_fifo_en_q && !rx_empty && rx_cti_q;
    wire int_thre = ier_q[1] && thre_ip_q;
    wire int_msi  = ier_q[3] && (|msr_delta_q);

    // 标准 16550A IIR 编码（严格按优先级：RLS > RDA > CTI > THRE > MSI > 无中断）
    logic [3:0] iir_id;
    always_comb begin
        if (int_rls) begin
            iir_id = 4'b0110; // Receiver Line Status
        end else if (int_rda) begin
            iir_id = 4'b0100; // Received Data Available
        end else if (int_cti) begin
            iir_id = 4'b1100; // Character Timeout Indication
        end else if (int_thre) begin
            iir_id = 4'b0010; // Transmitter Holding Register Empty
        end else if (int_msi) begin
            iir_id = 4'b0000; // Modem Status
        end else begin
            iir_id = 4'b0001; // No Interrupt Pending
        end
    end

    wire [7:0] iir_val = {fcr_fifo_en_q, fcr_fifo_en_q, 2'b00, iir_id};
    assign irq_o = ~iir_id[0];

    // ------------------------------------------------------------------------
    // APB 读数据组合译码
    // ------------------------------------------------------------------------
    logic [31:0] prdata_comb;
    always_comb begin
        prdata_comb = 32'd0;
        if (PSEL && !PWRITE) begin
            case (reg_addr)
                REG_RBR_THR_DLL: prdata_comb = lcr_q[7] ? {24'd0, dll_q} :
                                               (rx_empty ? 32'd0 : {24'd0, rx_mem_q[rx_rd_ptr_q]});
                REG_IER_DLM:     prdata_comb = lcr_q[7] ? {24'd0, dlm_q} : {28'd0, ier_q};
                REG_IIR_FCR:     prdata_comb = {24'd0, iir_val};
                REG_LCR:         prdata_comb = {24'd0, lcr_q};
                REG_MCR:         prdata_comb = {27'd0, mcr_q};
                REG_LSR:         prdata_comb = {24'd0, lsr_val};
                REG_MSR:         prdata_comb = {24'd0, msr_val};
                REG_SCR:         prdata_comb = {24'd0, scr_q};
                default:         prdata_comb = 32'd0;
            endcase
        end
    end

    assign PRDATA = prdata_comb;

    // ------------------------------------------------------------------------
    // 主时序逻辑：寄存器读写、TX/RX FIFO 维护及中断状态更新
    // ------------------------------------------------------------------------
    wire thr_write      = apb_wr && (reg_addr == REG_RBR_THR_DLL) && !lcr_q[7];
    wire rbr_read       = apb_rd && (reg_addr == REG_RBR_THR_DLL) && !lcr_q[7];
    wire ier_write      = apb_wr && (reg_addr == REG_IER_DLM)     && !lcr_q[7];
    wire fcr_write      = apb_wr && (reg_addr == REG_IIR_FCR);
    wire iir_read       = apb_rd && (reg_addr == REG_IIR_FCR);
    wire lsr_read       = apb_rd && (reg_addr == REG_LSR);
    wire msr_read       = apb_rd && (reg_addr == REG_MSR);

    wire rx_fifo_clr    = fcr_write && PWDATA[1];
    wire tx_fifo_clr    = fcr_write && PWDATA[2];

    wire tx_push        = thr_write && !mcr_q[4] && !tx_full;
    wire tx_pop         = SIM_INSTANT_TX && !tx_empty && !tx_fifo_clr;

    wire rx_push_loop   = thr_write && mcr_q[4];
    wire rx_push_sim    = sim_rx_valid_i && sim_rx_ready_o;
    wire rx_push_req    = rx_push_loop || rx_push_sim;
    wire [7:0] rx_push_data = rx_push_loop ? PWDATA[7:0] : sim_rx_data_i;
    wire rx_pop         = rbr_read && !rx_empty && !rx_fifo_clr;

    always_ff @(posedge PCLK or negedge PRESETn) begin
        if (!PRESETn) begin
            dll_q            <= 8'h00;
            dlm_q            <= 8'h00;
            ier_q            <= 4'h0;
            lcr_q            <= 8'h00;
            mcr_q            <= 5'h00;
            scr_q            <= 8'h00;
            fcr_fifo_en_q    <= 1'b0;
            fcr_trig_q       <= 2'b00;
            lsr_oe_q         <= 1'b0;
            msr_delta_q      <= 4'h0;
            msr_prev_q       <= 4'b1011;
            thre_ip_q        <= 1'b1;
            tx_wr_ptr_q      <= '0;
            tx_rd_ptr_q      <= '0;
            tx_cnt_q         <= '0;
            rx_wr_ptr_q      <= '0;
            rx_rd_ptr_q      <= '0;
            rx_cnt_q         <= '0;
            rx_timeout_cnt_q <= 16'd0;
            rx_cti_q         <= 1'b0;
            sim_tx_valid_q   <= 1'b0;
            sim_tx_data_q    <= 8'h00;
            for (int k = 0; k < FIFO_DEPTH; k = k + 1) begin
                tx_mem_q[k] <= 8'h00;
                rx_mem_q[k] <= 8'h00;
            end
        end else begin
            // 默认清除单拍仿真 TX 脉冲
            sim_tx_valid_q <= 1'b0;

            // 1) APB 控制寄存器写操作
            if (apb_wr) begin
                case (reg_addr)
                    REG_RBR_THR_DLL: begin
                        if (lcr_q[7]) dll_q <= PWDATA[7:0];
                    end
                    REG_IER_DLM: begin
                        if (lcr_q[7]) dlm_q <= PWDATA[7:0];
                        else          ier_q <= PWDATA[3:0];
                    end
                    REG_IIR_FCR: begin
                        fcr_fifo_en_q <= PWDATA[0];
                        fcr_trig_q    <= PWDATA[7:6];
                    end
                    REG_LCR: lcr_q <= PWDATA[7:0];
                    REG_MCR: mcr_q <= PWDATA[4:0];
                    REG_SCR: scr_q <= PWDATA[7:0];
                    default: ;
                endcase
            end

            // 2) TX FIFO 读写与仿真高速输出
            if (tx_fifo_clr) begin
                tx_wr_ptr_q <= '0;
                tx_rd_ptr_q <= '0;
                tx_cnt_q    <= '0;
            end else begin
                if (tx_push) begin
                    tx_mem_q[tx_wr_ptr_q] <= PWDATA[7:0];
                    tx_wr_ptr_q           <= tx_wr_ptr_q + PTR_W'(1);
                end
                if (tx_pop) begin
                    sim_tx_valid_q <= 1'b1;
                    sim_tx_data_q  <= tx_mem_q[tx_rd_ptr_q];
                    tx_rd_ptr_q    <= tx_rd_ptr_q + PTR_W'(1);
                end
                case ({tx_push, tx_pop})
                    2'b10:   tx_cnt_q <= tx_cnt_q + CNT_W'(1);
                    2'b01:   tx_cnt_q <= tx_cnt_q - CNT_W'(1);
                    default: ;
                endcase
            end

            // 3) THRE 中断挂起锁存（写 THR 清除；读 IIR 命中 THRE 清除；TX 变空或使能 ETBEI 且为空时置位）
            if (thr_write && !mcr_q[4]) begin
                thre_ip_q <= 1'b0;
            end else if (iir_read && (iir_id == 4'b0010)) begin
                thre_ip_q <= 1'b0;
            end else if ((tx_pop && !tx_push && (tx_cnt_q == CNT_W'(1))) ||
                         tx_fifo_clr ||
                         (ier_write && PWDATA[1] && tx_empty)) begin
                thre_ip_q <= 1'b1;
            end

            // 4) RX FIFO 读写与溢出标志维护
            if (rx_fifo_clr) begin
                rx_wr_ptr_q      <= '0;
                rx_rd_ptr_q      <= '0;
                rx_cnt_q         <= '0;
                rx_timeout_cnt_q <= 16'd0;
                rx_cti_q         <= 1'b0;
            end else begin
                if (rx_push_req && (!rx_full || rx_pop)) begin
                    rx_mem_q[rx_wr_ptr_q] <= rx_push_data;
                    rx_wr_ptr_q           <= rx_wr_ptr_q + PTR_W'(1);
                end else if (rx_push_req && rx_full && !rx_pop) begin
                    lsr_oe_q <= 1'b1;
                end

                if (rx_pop) begin
                    rx_rd_ptr_q <= rx_rd_ptr_q + PTR_W'(1);
                end

                case ({(rx_push_req && (!rx_full || rx_pop)), rx_pop})
                    2'b10:   rx_cnt_q <= rx_cnt_q + CNT_W'(1);
                    2'b01:   rx_cnt_q <= rx_cnt_q - CNT_W'(1);
                    default: ;
                endcase

                // CTI 字符超时计数器：RX 非空且未达触发阈值时递增，避免少量字节输入被阻塞
                if (rx_empty || rx_pop || rx_push_req) begin
                    rx_timeout_cnt_q <= 16'd0;
                    rx_cti_q         <= 1'b0;
                end else if (rx_timeout_cnt_q >= 16'(RX_TIMEOUT_CYC)) begin
                    rx_cti_q <= 1'b1;
                end else begin
                    rx_timeout_cnt_q <= rx_timeout_cnt_q + 16'd1;
                end
            end

            // 读 LSR 清除溢出错误标志
            if (lsr_read) begin
                lsr_oe_q <= 1'b0;
            end

            // 5) Modem 状态变化检测（读 MSR 清除 delta 位）
            msr_prev_q <= msr_high_now;
            if (msr_read) begin
                msr_delta_q <= (msr_high_now ^ msr_prev_q);
            end else begin
                msr_delta_q <= msr_delta_q | (msr_high_now ^ msr_prev_q);
            end
        end
    end

    // 保留未使用的地址高位、写数据高位与传统串行输入引脚，消除 lint 告警
    wire unused_sigs = &{1'b0, PADDR, PWDATA[31:8], rx_i};

endmodule
