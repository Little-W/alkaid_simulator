`timescale 1 ns / 1 ps

// 美光（Micron MT25QL128ABA / N25Q128A, 128 Mb / 16 MB）行为级 QSPI Flash 仿真模型
// 仅用于 Verilator 仿真测试平台，支持 SPI Mode 0（SCK 上升沿采样、下降沿输出，MSB-first）：
//   - 复位与状态/ID：
//       * 0x66: Reset Enable（复位使能）
//       * 0x99: Reset Memory（复位器件，须紧跟 0x66；退出 QPI、清 WEL、恢复默认 dummy）
//       * 0x05: Read Status Register（bit0=WIP, bit1=WEL，支持 1-1-1 与 4-4-4 QPI）
//       * 0x70: Read Flag Status Register（美光特有，bit7=Ready=~WIP，返回 0x80）
//       * 0x9F / 0xAF: Read JEDEC ID（默认返回 0x20, 0xBA, 0x18，美光 3V 128 Mb）
//       * 0x85 / 0x81: 读/写 Volatile Configuration Register（动态配置 dummy 周期数）
//   - 美光 QPI 模式切换：
//       * 0x35: Enter Quad I/O Mode（进入 4-4-4 QPI 模式）
//       * 0xF5: Reset Quad I/O Mode（退出 4-4-4 QPI 模式）
//   - 读命令：
//       * 0x03: 1-1-1 标准读（24-bit 地址，0 dummy）
//       * 0x0B: 快速读（Extended SPI 下 1-1-1 8 dummy；QPI 下 4-4-4 vcr_dummy）
//       * 0x3B: 1-1-2 双输出快速读（24-bit 地址，8 dummy，输出在 spi_sdi[1:0]）
//       * 0x6B: 1-1-4 四输出快速读（24-bit 地址，8 dummy，输出在 spi_sdi[3:0]）
//       * 0xEB: 四线 I/O 快速读（1-4-4 或 4-4-4，默认 10 dummy，可通过 0x81 修改）
//   - 写/擦除命令（遵循 NOR Flash 与门编程、256 B 页回绕及 WEL 门控）：
//       * 0x06 / 0x04: Write Enable / Write Disable
//       * 0x02 / 0x32: 1-1-1 页编程 / 1-1-4 四输入快速页编程
//       * 0x20 / 0xD8 / 0xC7: 4 KB 子扇区擦除 / 64 KB 扇区擦除 / 全片擦除
//   - 运行参数：
//       * +flash_img=<hex>      : 加载镜像文件
//       * +flash_base_addr=<hex>: 镜像加载起始偏移（默认 0，如 600000 对应 6 MB 偏移）
module tb_qspi_flash_model #(
    parameter integer MEM_BYTES        = 16777216,  // 默认 16 MB（128 Mb，匹配 MT25QL128A）
    parameter integer QPI_DUMMY_CYCLES = 10,        // 美光 MT25Q/N25Q 0xEB 出厂默认 10 dummy
    parameter [23:0]  JEDEC_ID         = 24'h20BA18 // 厂商 0x20(Micron) / 类型 0xBA / 容量 0x18(128Mb)
) (
    input  wire       spi_clk, // SPI 串行时钟（Mode 0）
    input  wire       spi_csn, // SPI 片选信号（低有效）
    input  wire [3:0] spi_sdo, // 主机输出数据线 IO[3:0]（单线模式使用 bit0）
    input  wire [3:0] spi_oe,  // 主机输出使能（仿真模型观测用）
    output wire [3:0] spi_sdi  // 返回主机数据线 IO[3:0]（单线模式使用 bit1=MISO）
);
    localparam [3:0] ST_CMD      = 4'd0;
    localparam [3:0] ST_ADDR     = 4'd1;
    localparam [3:0] ST_DUMMY    = 4'd2;
    localparam [3:0] ST_DATA_RD  = 4'd3;
    localparam [3:0] ST_DATA_WR  = 4'd4;
    localparam [3:0] ST_STATUS   = 4'd5;
    localparam [3:0] ST_FLAG_SR  = 4'd6;
    localparam [3:0] ST_JEDEC_ID = 4'd7;
    localparam [3:0] ST_VCR_RD   = 4'd8;
    localparam [3:0] ST_VCR_WR   = 4'd9;
    localparam [3:0] ST_IDLE     = 4'd10;

    localparam [1:0] WIDTH_1BIT  = 2'd0;
    localparam [1:0] WIDTH_2BIT  = 2'd1;
    localparam [1:0] WIDTH_4BIT  = 2'd2;

    localparam [1:0] OP_READ     = 2'd0;
    localparam [1:0] OP_PROG     = 2'd1;
    localparam [1:0] OP_ERASE_4K = 2'd2;
    localparam [1:0] OP_ERASE_64K= 2'd3;

    localparam integer ADDR_BITS = $clog2(MEM_BYTES);

    wire unused_spi_oe = &{1'b0, spi_oe};

    // 外部 Flash 存储阵列（擦除态为 0xFF）
    reg [7:0] mem [0:MEM_BYTES-1];

    reg [8*300:1] flash_img_path;
    reg [31:0]    flash_base_addr;
    integer       flash_fd;
    integer       fi;

    initial begin
        for (fi = 0; fi < MEM_BYTES; fi = fi + 1) begin
            mem[fi] = 8'hFF;
        end
`ifdef SOC_FLASH_APP_OFFSET
        flash_base_addr = `SOC_FLASH_APP_OFFSET;
`else
        flash_base_addr = 32'h00E00000;
`endif
        void'($value$plusargs("flash_base_addr=%h", flash_base_addr));
        if ($value$plusargs("flash_img=%s", flash_img_path)) begin
            flash_fd = $fopen(flash_img_path, "r");
            if (flash_fd != 0) begin
                $fclose(flash_fd);
                if (flash_base_addr == 32'h0) begin
                    $readmemh(flash_img_path, mem);
                end else begin
                    $readmemh(flash_img_path, mem, flash_base_addr);
                end
                $display("[QSPI_FLASH] Loaded Micron MT25Q image: %0s (base=0x%06x)",
                         flash_img_path, flash_base_addr[23:0]);
            end else begin
                $display("[QSPI_FLASH] WARNING: Cannot open flash_img: %0s", flash_img_path);
            end
        end
    end

    // 器件持久状态寄存器
    reg        qpi_mode;
    reg        reset_en;
    reg        wel;
    reg        clear_wel_on_csn;
    reg [3:0]  vcr_dummy_cycles;

    // 单次事务状态机与移位寄存器
    reg [3:0]  state;
    reg [6:0]  cmd_shift;
    reg [22:0] addr_shift;
    reg [23:0] cur_addr;
    reg [6:0]  wr_shift;
    reg [5:0]  bit_cnt;
    reg [5:0]  dummy_target;
    reg        addr_is_quad;
    reg [1:0]  data_width_mode;
    reg [1:0]  addr_op;
    reg [2:0]  tx_bit_idx;
    reg [1:0]  jedec_byte_idx;
    reg [3:0]  spi_sdi_r;

    assign spi_sdi = spi_sdi_r;

    wire [7:0]  cmd_next  = qpi_mode     ? {cmd_shift[3:0], spi_sdo[3:0]}
                                         : {cmd_shift[6:0], spi_sdo[0]};
    wire [23:0] addr_next = addr_is_quad ? {addr_shift[19:0], spi_sdo[3:0]}
                                         : {addr_shift[22:0], spi_sdo[0]};
    wire [7:0]  wr_next   = (data_width_mode == WIDTH_4BIT)
                                         ? {wr_shift[3:0], spi_sdo[3:0]}
                                         : {wr_shift[6:0], spi_sdo[0]};

    integer ei;

    initial begin
        qpi_mode         = 1'b0;
        reset_en         = 1'b0;
        wel              = 1'b0;
        clear_wel_on_csn = 1'b0;
        vcr_dummy_cycles = QPI_DUMMY_CYCLES[3:0];
        state            = ST_CMD;
        cmd_shift        = 7'h00;
        addr_shift       = 23'h0;
        cur_addr         = 24'h0;
        wr_shift         = 7'h00;
        bit_cnt          = 6'd0;
        dummy_target     = 6'd0;
        addr_is_quad     = 1'b0;
        data_width_mode  = WIDTH_1BIT;
        addr_op          = OP_READ;
        tx_bit_idx       = 3'd7;
        jedec_byte_idx   = 2'd0;
        spi_sdi_r        = 4'b0000;
    end

    // SCK 上升沿采样主机命令/地址/写入数据，并在 CSN 拉高时复位单次事务状态
    always @(posedge spi_clk or posedge spi_csn) begin
        if (spi_csn) begin
            if (clear_wel_on_csn) begin
                wel <= 1'b0;
            end
            clear_wel_on_csn <= 1'b0;
            state            <= ST_CMD;
            cmd_shift        <= 7'h00;
            addr_shift       <= 23'h0;
            cur_addr         <= 24'h0;
            wr_shift         <= 7'h00;
            bit_cnt          <= 6'd0;
            dummy_target     <= 6'd0;
            addr_is_quad     <= 1'b0;
            data_width_mode  <= WIDTH_1BIT;
            addr_op          <= OP_READ;
            tx_bit_idx       <= 3'd7;
            jedec_byte_idx   <= 2'd0;
        end else begin
            case (state)
                ST_CMD: begin
                    cmd_shift <= cmd_next[6:0];
                    if ((!qpi_mode && (bit_cnt == 6'd7)) || (qpi_mode && (bit_cnt == 6'd1))) begin
                        bit_cnt        <= 6'd0;
                        tx_bit_idx     <= 3'd7;
                        jedec_byte_idx <= 2'd0;
                        if (!qpi_mode) begin
                            case (cmd_next)
                                8'h03: begin // 1-1-1 标准读
                                    reset_en        <= 1'b0;
                                    state           <= ST_ADDR;
                                    addr_is_quad    <= 1'b0;
                                    addr_op         <= OP_READ;
                                    dummy_target    <= 6'd0;
                                    data_width_mode <= WIDTH_1BIT;
                                end
                                8'h0B: begin // 1-1-1 快速读（8 dummy）
                                    reset_en        <= 1'b0;
                                    state           <= ST_ADDR;
                                    addr_is_quad    <= 1'b0;
                                    addr_op         <= OP_READ;
                                    dummy_target    <= 6'd8;
                                    data_width_mode <= WIDTH_1BIT;
                                end
                                8'h3B: begin // 1-1-2 双输出快速读（8 dummy）
                                    reset_en        <= 1'b0;
                                    state           <= ST_ADDR;
                                    addr_is_quad    <= 1'b0;
                                    addr_op         <= OP_READ;
                                    dummy_target    <= 6'd8;
                                    data_width_mode <= WIDTH_2BIT;
                                end
                                8'h6B: begin // 1-1-4 四输出快速读（8 dummy）
                                    reset_en        <= 1'b0;
                                    state           <= ST_ADDR;
                                    addr_is_quad    <= 1'b0;
                                    addr_op         <= OP_READ;
                                    dummy_target    <= 6'd8;
                                    data_width_mode <= WIDTH_4BIT;
                                end
                                8'hEB: begin // 1-4-4 四线 I/O 快速读（默认 10 dummy）
                                    reset_en        <= 1'b0;
                                    state           <= ST_ADDR;
                                    addr_is_quad    <= 1'b1;
                                    addr_op         <= OP_READ;
                                    dummy_target    <= {2'b00, vcr_dummy_cycles};
                                    data_width_mode <= WIDTH_4BIT;
                                end
                                8'h05: begin // 读状态寄存器
                                    reset_en        <= 1'b0;
                                    state           <= ST_STATUS;
                                    data_width_mode <= WIDTH_1BIT;
                                end
                                8'h70: begin // 读美光标志状态寄存器
                                    reset_en        <= 1'b0;
                                    state           <= ST_FLAG_SR;
                                    data_width_mode <= WIDTH_1BIT;
                                end
                                8'h9F: begin // 读 JEDEC ID
                                    reset_en        <= 1'b0;
                                    state           <= ST_JEDEC_ID;
                                    data_width_mode <= WIDTH_1BIT;
                                end
                                8'h85: begin // 读易失性配置寄存器（VCR）
                                    reset_en        <= 1'b0;
                                    state           <= ST_VCR_RD;
                                    data_width_mode <= WIDTH_1BIT;
                                end
                                8'h81: begin // 写易失性配置寄存器（需 WEL=1）
                                    reset_en        <= 1'b0;
                                    data_width_mode <= WIDTH_1BIT;
                                    if (wel) begin
                                        state            <= ST_VCR_WR;
                                        clear_wel_on_csn <= 1'b1;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                8'h06: begin // 写使能
                                    reset_en <= 1'b0;
                                    wel      <= 1'b1;
                                    state    <= ST_IDLE;
                                end
                                8'h04: begin // 写禁止
                                    reset_en <= 1'b0;
                                    wel      <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                                8'h02: begin // 1-1-1 页编程
                                    reset_en        <= 1'b0;
                                    addr_is_quad    <= 1'b0;
                                    addr_op         <= OP_PROG;
                                    data_width_mode <= WIDTH_1BIT;
                                    if (wel) begin
                                        state            <= ST_ADDR;
                                        clear_wel_on_csn <= 1'b1;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                8'h32: begin // 1-1-4 四输入快速页编程
                                    reset_en        <= 1'b0;
                                    addr_is_quad    <= 1'b0;
                                    addr_op         <= OP_PROG;
                                    data_width_mode <= WIDTH_4BIT;
                                    if (wel) begin
                                        state            <= ST_ADDR;
                                        clear_wel_on_csn <= 1'b1;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                8'h20: begin // 4 KB 子扇区擦除
                                    reset_en        <= 1'b0;
                                    addr_is_quad    <= 1'b0;
                                    addr_op         <= OP_ERASE_4K;
                                    data_width_mode <= WIDTH_1BIT;
                                    if (wel) begin
                                        state            <= ST_ADDR;
                                        clear_wel_on_csn <= 1'b1;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                8'hD8: begin // 64 KB 扇区擦除
                                    reset_en        <= 1'b0;
                                    addr_is_quad    <= 1'b0;
                                    addr_op         <= OP_ERASE_64K;
                                    data_width_mode <= WIDTH_1BIT;
                                    if (wel) begin
                                        state            <= ST_ADDR;
                                        clear_wel_on_csn <= 1'b1;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                8'hC7: begin // 全片擦除
                                    reset_en <= 1'b0;
                                    if (wel) begin
                                        for (ei = 0; ei < MEM_BYTES; ei = ei + 1) begin
                                            mem[ei] = 8'hFF;
                                        end
                                        clear_wel_on_csn <= 1'b1;
                                    end
                                    state <= ST_IDLE;
                                end
                                8'h35: begin // 美光进入 4-4-4 QPI 模式
                                    reset_en <= 1'b0;
                                    qpi_mode <= 1'b1;
                                    state    <= ST_IDLE;
                                end
                                8'h66: begin // 复位使能
                                    reset_en <= 1'b1;
                                    state    <= ST_IDLE;
                                end
                                8'h99: begin // 软复位（须紧跟 0x66）
                                    if (reset_en) begin
                                        qpi_mode         <= 1'b0;
                                        wel              <= 1'b0;
                                        vcr_dummy_cycles <= QPI_DUMMY_CYCLES[3:0];
                                    end
                                    reset_en <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                                default: begin
                                    reset_en <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                            endcase
                        end else begin
                            // 4-4-4 QPI 模式命令译码
                            case (cmd_next)
                                8'hEB, 8'h0B: begin // 4-4-4 快速读（使用 VCR 配置的 dummy 周期）
                                    reset_en        <= 1'b0;
                                    state           <= ST_ADDR;
                                    addr_is_quad    <= 1'b1;
                                    addr_op         <= OP_READ;
                                    dummy_target    <= {2'b00, vcr_dummy_cycles};
                                    data_width_mode <= WIDTH_4BIT;
                                end
                                8'h05: begin // 4-4-4 读状态寄存器
                                    reset_en        <= 1'b0;
                                    state           <= ST_STATUS;
                                    data_width_mode <= WIDTH_4BIT;
                                end
                                8'h70: begin // 4-4-4 读标志状态寄存器
                                    reset_en        <= 1'b0;
                                    state           <= ST_FLAG_SR;
                                    data_width_mode <= WIDTH_4BIT;
                                end
                                8'hAF: begin // 4-4-4 多线读 JEDEC ID（美光 QPI 专用）
                                    reset_en        <= 1'b0;
                                    state           <= ST_JEDEC_ID;
                                    data_width_mode <= WIDTH_4BIT;
                                end
                                8'h85: begin // 4-4-4 读 VCR
                                    reset_en        <= 1'b0;
                                    state           <= ST_VCR_RD;
                                    data_width_mode <= WIDTH_4BIT;
                                end
                                8'h81: begin // 4-4-4 写 VCR
                                    reset_en        <= 1'b0;
                                    data_width_mode <= WIDTH_4BIT;
                                    if (wel) begin
                                        state            <= ST_VCR_WR;
                                        clear_wel_on_csn <= 1'b1;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                8'h06: begin // 写使能
                                    reset_en <= 1'b0;
                                    wel      <= 1'b1;
                                    state    <= ST_IDLE;
                                end
                                8'h04: begin // 写禁止
                                    reset_en <= 1'b0;
                                    wel      <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                                8'h02: begin // 4-4-4 页编程
                                    reset_en        <= 1'b0;
                                    addr_is_quad    <= 1'b1;
                                    addr_op         <= OP_PROG;
                                    data_width_mode <= WIDTH_4BIT;
                                    if (wel) begin
                                        state            <= ST_ADDR;
                                        clear_wel_on_csn <= 1'b1;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                8'h20: begin // 4-4-4 4 KB 子扇区擦除
                                    reset_en        <= 1'b0;
                                    addr_is_quad    <= 1'b1;
                                    addr_op         <= OP_ERASE_4K;
                                    data_width_mode <= WIDTH_4BIT;
                                    if (wel) begin
                                        state            <= ST_ADDR;
                                        clear_wel_on_csn <= 1'b1;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                8'hD8: begin // 4-4-4 64 KB 扇区擦除
                                    reset_en        <= 1'b0;
                                    addr_is_quad    <= 1'b1;
                                    addr_op         <= OP_ERASE_64K;
                                    data_width_mode <= WIDTH_4BIT;
                                    if (wel) begin
                                        state            <= ST_ADDR;
                                        clear_wel_on_csn <= 1'b1;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                8'h66: begin // 复位使能
                                    reset_en <= 1'b1;
                                    state    <= ST_IDLE;
                                end
                                8'h99: begin // 软复位
                                    if (reset_en) begin
                                        qpi_mode         <= 1'b0;
                                        wel              <= 1'b0;
                                        vcr_dummy_cycles <= QPI_DUMMY_CYCLES[3:0];
                                    end
                                    reset_en <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                                8'hF5: begin // 美光退出 4-4-4 QPI 模式
                                    reset_en <= 1'b0;
                                    qpi_mode <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                                default: begin
                                    reset_en <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                            endcase
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                    end
                end

                ST_ADDR: begin
                    addr_shift <= addr_next[22:0];
                    if ((!addr_is_quad && (bit_cnt == 6'd23)) || (addr_is_quad && (bit_cnt == 6'd5))) begin
                        cur_addr   <= addr_next;
                        bit_cnt    <= 6'd0;
                        tx_bit_idx <= 3'd7;
                        case (addr_op)
                            OP_READ: begin
                                if (dummy_target != 6'd0) begin
                                    state <= ST_DUMMY;
                                end else begin
                                    state <= ST_DATA_RD;
                                end
                            end
                            OP_PROG: begin
                                state <= ST_DATA_WR;
                            end
                            OP_ERASE_4K: begin
                                for (ei = 0; ei < 4096; ei = ei + 1) begin
                                    mem[{addr_next[ADDR_BITS-1:12], 12'd0} + ei[ADDR_BITS-1:0]] = 8'hFF;
                                end
                                state <= ST_IDLE;
                            end
                            OP_ERASE_64K: begin
                                for (ei = 0; ei < 65536; ei = ei + 1) begin
                                    mem[{addr_next[ADDR_BITS-1:16], 16'd0} + ei[ADDR_BITS-1:0]] = 8'hFF;
                                end
                                state <= ST_IDLE;
                            end
                        endcase
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                    end
                end

                ST_DUMMY: begin
                    if (bit_cnt + 6'd1 >= dummy_target) begin
                        state      <= ST_DATA_RD;
                        bit_cnt    <= 6'd0;
                        tx_bit_idx <= 3'd7;
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                    end
                end

                ST_DATA_RD: begin
                    // 主机在 SCK 上升沿完成采样后，推进位/半字节指针与字节地址
                    case (data_width_mode)
                        WIDTH_1BIT: begin
                            if (tx_bit_idx == 3'd0) begin
                                tx_bit_idx <= 3'd7;
                                cur_addr   <= cur_addr + 24'd1;
                            end else begin
                                tx_bit_idx <= tx_bit_idx - 3'd1;
                            end
                        end
                        WIDTH_2BIT: begin
                            if (tx_bit_idx <= 3'd1) begin
                                tx_bit_idx <= 3'd7;
                                cur_addr   <= cur_addr + 24'd1;
                            end else begin
                                tx_bit_idx <= tx_bit_idx - 3'd2;
                            end
                        end
                        default: begin // WIDTH_4BIT
                            if (tx_bit_idx <= 3'd3) begin
                                tx_bit_idx <= 3'd7;
                                cur_addr   <= cur_addr + 24'd1;
                            end else begin
                                tx_bit_idx <= tx_bit_idx - 3'd4;
                            end
                        end
                    endcase
                end

                ST_DATA_WR: begin
                    // 页编程：按 NOR Flash 规则执行与门写入，并在 256 字节页内回绕
                    wr_shift <= wr_next[6:0];
                    if (((data_width_mode != WIDTH_4BIT) && (bit_cnt == 6'd7)) ||
                        ((data_width_mode == WIDTH_4BIT) && (bit_cnt == 6'd1))) begin
                        bit_cnt <= 6'd0;
                        mem[cur_addr[ADDR_BITS-1:0]] = mem[cur_addr[ADDR_BITS-1:0]] & wr_next;
                        cur_addr <= {cur_addr[23:8], cur_addr[7:0] + 8'd1};
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                    end
                end

                ST_STATUS, ST_FLAG_SR, ST_VCR_RD: begin
                    if (data_width_mode == WIDTH_4BIT) begin
                        tx_bit_idx <= (tx_bit_idx <= 3'd3) ? 3'd7 : (tx_bit_idx - 3'd4);
                    end else begin
                        tx_bit_idx <= (tx_bit_idx == 3'd0) ? 3'd7 : (tx_bit_idx - 3'd1);
                    end
                end

                ST_JEDEC_ID: begin
                    if (data_width_mode == WIDTH_4BIT) begin
                        if (tx_bit_idx <= 3'd3) begin
                            tx_bit_idx <= 3'd7;
                            if (jedec_byte_idx != 2'd3) begin
                                jedec_byte_idx <= jedec_byte_idx + 2'd1;
                            end
                        end else begin
                            tx_bit_idx <= tx_bit_idx - 3'd4;
                        end
                    end else begin
                        if (tx_bit_idx == 3'd0) begin
                            tx_bit_idx <= 3'd7;
                            if (jedec_byte_idx != 2'd3) begin
                                jedec_byte_idx <= jedec_byte_idx + 2'd1;
                            end
                        end else begin
                            tx_bit_idx <= tx_bit_idx - 3'd1;
                        end
                    end
                end

                ST_VCR_WR: begin
                    // 写 VCR 高 4 位设置 dummy 周期数（0 或 15 恢复美光默认 10）
                    wr_shift <= wr_next[6:0];
                    if (((data_width_mode != WIDTH_4BIT) && (bit_cnt == 6'd7)) ||
                        ((data_width_mode == WIDTH_4BIT) && (bit_cnt == 6'd1))) begin
                        bit_cnt <= 6'd0;
                        if ((wr_next[7:4] == 4'h0) || (wr_next[7:4] == 4'hF)) begin
                            vcr_dummy_cycles <= QPI_DUMMY_CYCLES[3:0];
                        end else begin
                            vcr_dummy_cycles <= wr_next[7:4];
                        end
                        state <= ST_IDLE;
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                    end
                end

                default: begin
                    state <= ST_IDLE;
                end
            endcase
        end
    end

    // 当前待输出字节选择
    wire [7:0] cur_byte    = mem[cur_addr[ADDR_BITS-1:0]];
    wire [7:0] status_byte = {6'b000000, wel, 1'b0};   // bit0=WIP(0), bit1=WEL
    wire [7:0] flag_byte   = 8'h80;                    // bit7=1 (Program/Erase Controller Ready)
    wire [7:0] vcr_byte    = {vcr_dummy_cycles, 4'hB}; // bit[7:4]=dummy, bit[3]=XIP(1), bit[1:0]=wrap(11)
    wire [7:0] jedec_byte  = (jedec_byte_idx == 2'd0) ? JEDEC_ID[23:16] :
                             (jedec_byte_idx == 2'd1) ? JEDEC_ID[15:8]  :
                             (jedec_byte_idx == 2'd2) ? JEDEC_ID[7:0]   : 8'h00;

    wire [7:0] out_byte = (state == ST_DATA_RD)  ? cur_byte    :
                          (state == ST_STATUS)   ? status_byte :
                          (state == ST_FLAG_SR)  ? flag_byte   :
                          (state == ST_JEDEC_ID) ? jedec_byte  :
                          (state == ST_VCR_RD)   ? vcr_byte    : 8'h00;

    wire out_active = (state == ST_DATA_RD)  || (state == ST_STATUS) ||
                      (state == ST_FLAG_SR)  || (state == ST_JEDEC_ID) ||
                      (state == ST_VCR_RD);

    // SCK 下降沿驱动输出，确保主机在下一个 SCK 上升沿稳定采样
    always @(negedge spi_clk or posedge spi_csn) begin
        if (spi_csn || !out_active) begin
            spi_sdi_r <= 4'b0000;
        end else begin
            case (data_width_mode)
                WIDTH_1BIT: begin
                    spi_sdi_r <= {2'b00, out_byte[tx_bit_idx], 1'b0};
                end
                WIDTH_2BIT: begin
                    spi_sdi_r <= {2'b00, out_byte[tx_bit_idx], out_byte[tx_bit_idx - 3'd1]};
                end
                default: begin // WIDTH_4BIT
                    spi_sdi_r <= (tx_bit_idx >= 3'd4) ? out_byte[7:4] : out_byte[3:0];
                end
            endcase
        end
    end

endmodule
