`timescale 1 ns / 1 ps

// Lightweight behavioral SPI / QSPI Flash model for Verilator simulation.
// Supports SPI Mode 0:
//   - 0x03: Standard 1-1-1 Read Data (24-bit addr, 0 dummy cycles, MSB-first on spi_sdi[1])
//   - 0x05: Read Status Register (returns 8'h00 ready status on spi_sdi[1])
//   - 0x0B: Fast 1-1-1 Read (24-bit addr, 8 dummy cycles, MSB-first on spi_sdi[1])
//   - 0x38: Enter 4-4-4 QPI Mode
//   - 0x66: Reset Enable
//   - 0x99: Reset Memory (exits QPI mode when preceded by 0x66)
//   - 0xFF: Exit 4-4-4 QPI Mode
//   - 0xEB: 4-4-4 QPI Fast Read (24-bit addr, QPI_DUMMY_CYCLES dummy cycles, MSB-nibble-first on spi_sdi[3:0])
module tb_qspi_flash_model #(
    parameter integer MEM_BYTES        = 1048576,  // 1 MB
    parameter integer QPI_DUMMY_CYCLES = 6
) (
    input  wire       spi_clk,
    input  wire       spi_csn,
    input  wire [3:0] spi_sdo,
    input  wire [3:0] spi_oe,
    output wire [3:0] spi_sdi
);
    localparam [2:0] ST_CMD    = 3'd0;
    localparam [2:0] ST_ADDR   = 3'd1;
    localparam [2:0] ST_DUMMY  = 3'd2;
    localparam [2:0] ST_DATA   = 3'd3;
    localparam [2:0] ST_IDLE   = 3'd4;
    localparam [2:0] ST_STATUS = 3'd5;

    localparam integer ADDR_BITS = $clog2(MEM_BYTES);

    wire unused_spi_oe = &{1'b0, spi_oe};

    reg [7:0] mem [0:MEM_BYTES-1];

    reg [8*300:1] flash_img_path;
    integer flash_fd;
    integer fi;

    initial begin
        for (fi = 0; fi < MEM_BYTES; fi = fi + 1) begin
            mem[fi] = 8'hff;
        end
        if ($value$plusargs("flash_img=%s", flash_img_path)) begin
            flash_fd = $fopen(flash_img_path, "r");
            if (flash_fd != 0) begin
                $fclose(flash_fd);
                $readmemh(flash_img_path, mem);
                $display("[QSPI_FLASH] Loaded image: %0s", flash_img_path);
            end else begin
                $display("[QSPI_FLASH] WARNING: Cannot open flash_img: %0s", flash_img_path);
            end
        end
    end

    reg        qpi_mode;
    reg        reset_en;
    reg [2:0]  state;
    reg [6:0]  cmd_shift;
    reg [22:0] addr_shift;
    reg [23:0] cur_addr;
    reg [5:0]  bit_cnt;
    reg [5:0]  dummy_target;
    reg        is_quad_data;
    reg [2:0]  tx_bit_idx;
    reg        tx_nibble_hi;
    reg [3:0]  spi_sdi_r;

    assign spi_sdi = spi_sdi_r;

    wire [7:0]  cmd_next  = qpi_mode ? {cmd_shift[3:0], spi_sdo[3:0]}
                                     : {cmd_shift[6:0], spi_sdo[0]};
    wire [23:0] addr_next = qpi_mode ? {addr_shift[19:0], spi_sdo[3:0]}
                                     : {addr_shift[22:0], spi_sdo[0]};

    initial begin
        qpi_mode     = 1'b0;
        reset_en     = 1'b0;
        state        = ST_CMD;
        cmd_shift    = 7'h00;
        addr_shift   = 23'h0;
        cur_addr     = 24'h0;
        bit_cnt      = 6'd0;
        dummy_target = 6'd0;
        is_quad_data = 1'b0;
        tx_bit_idx   = 3'd7;
        tx_nibble_hi = 1'b1;
        spi_sdi_r    = 4'b0000;
    end

    // Rising edge of SCK: sample MOSI / IO[3:0] and advance internal address/bit counters.
    // Asynchronous reset of transaction state when CSN deasserts (goes high).
    always @(posedge spi_clk or posedge spi_csn) begin
        if (spi_csn) begin
            state        <= ST_CMD;
            cmd_shift    <= 7'h00;
            addr_shift   <= 23'h0;
            cur_addr     <= 24'h0;
            bit_cnt      <= 6'd0;
            dummy_target <= 6'd0;
            is_quad_data <= 1'b0;
            tx_bit_idx   <= 3'd7;
            tx_nibble_hi <= 1'b1;
        end else begin
            case (state)
                ST_CMD: begin
                    cmd_shift <= cmd_next[6:0];
                    if ((!qpi_mode && (bit_cnt == 6'd7)) || (qpi_mode && (bit_cnt == 6'd1))) begin
                        bit_cnt <= 6'd0;
                        if (!qpi_mode) begin
                            case (cmd_next)
                                8'h03: begin
                                    reset_en     <= 1'b0;
                                    state        <= ST_ADDR;
                                    dummy_target <= 6'd0;
                                    is_quad_data <= 1'b0;
                                end
                                8'h05: begin
                                    reset_en     <= 1'b0;
                                    state        <= ST_STATUS;
                                    tx_bit_idx   <= 3'd7;
                                    is_quad_data <= 1'b0;
                                end
                                8'h0B: begin
                                    reset_en     <= 1'b0;
                                    state        <= ST_ADDR;
                                    dummy_target <= 6'd8;
                                    is_quad_data <= 1'b0;
                                end
                                8'h38: begin
                                    reset_en <= 1'b0;
                                    qpi_mode <= 1'b1;
                                    state    <= ST_IDLE;
                                end
                                8'h66: begin
                                    reset_en <= 1'b1;
                                    state    <= ST_IDLE;
                                end
                                8'h99: begin
                                    if (reset_en) begin
                                        qpi_mode <= 1'b0;
                                    end
                                    reset_en <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                                8'hFF: begin
                                    reset_en <= 1'b0;
                                    qpi_mode <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                                default: begin
                                    reset_en <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                            endcase
                        end else begin
                            case (cmd_next)
                                8'hEB, 8'h0B: begin
                                    reset_en     <= 1'b0;
                                    state        <= ST_ADDR;
                                    dummy_target <= QPI_DUMMY_CYCLES[5:0];
                                    is_quad_data <= 1'b1;
                                end
                                8'h66: begin
                                    reset_en <= 1'b1;
                                    state    <= ST_IDLE;
                                end
                                8'h99: begin
                                    if (reset_en) begin
                                        qpi_mode <= 1'b0;
                                    end
                                    reset_en <= 1'b0;
                                    state    <= ST_IDLE;
                                end
                                8'hFF: begin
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
                    if ((!qpi_mode && (bit_cnt == 6'd23)) || (qpi_mode && (bit_cnt == 6'd5))) begin
                        cur_addr     <= addr_next;
                        bit_cnt      <= 6'd0;
                        tx_bit_idx   <= 3'd7;
                        tx_nibble_hi <= 1'b1;
                        if (dummy_target != 6'd0) begin
                            state <= ST_DUMMY;
                        end else begin
                            state <= ST_DATA;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                    end
                end

                ST_DUMMY: begin
                    if (bit_cnt + 6'd1 >= dummy_target) begin
                        state   <= ST_DATA;
                        bit_cnt <= 6'd0;
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                    end
                end

                ST_DATA: begin
                    // Advance after master samples current bit/nibble on posedge SCK
                    if (!is_quad_data) begin
                        if (tx_bit_idx == 3'd0) begin
                            tx_bit_idx <= 3'd7;
                            cur_addr   <= cur_addr + 24'd1;
                        end else begin
                            tx_bit_idx <= tx_bit_idx - 3'd1;
                        end
                    end else begin
                        if (tx_nibble_hi) begin
                            tx_nibble_hi <= 1'b0;
                        end else begin
                            tx_nibble_hi <= 1'b1;
                            cur_addr     <= cur_addr + 24'd1;
                        end
                    end
                end

                ST_STATUS: begin
                    if (tx_bit_idx == 3'd0) begin
                        tx_bit_idx <= 3'd7;
                    end else begin
                        tx_bit_idx <= tx_bit_idx - 3'd1;
                    end
                end

                default: begin
                    state <= ST_IDLE;
                end
            endcase
        end
    end

    // Falling edge of SCK: drive next output bit/nibble so master samples on next posedge SCK.
    wire [7:0] cur_byte    = mem[cur_addr[ADDR_BITS-1:0]];
    wire [7:0] status_byte = 8'h00; // WIP=0 (ready), WEL=0
    always @(negedge spi_clk or posedge spi_csn) begin
        if (spi_csn) begin
            spi_sdi_r <= 4'b0000;
        end else if (state == ST_DATA) begin
            if (!is_quad_data) begin
                spi_sdi_r <= {2'b00, cur_byte[tx_bit_idx], 1'b0};
            end else begin
                spi_sdi_r <= tx_nibble_hi ? cur_byte[7:4] : cur_byte[3:0];
            end
        end else if (state == ST_STATUS) begin
            spi_sdi_r <= {2'b00, status_byte[tx_bit_idx], 1'b0};
        end else begin
            spi_sdi_r <= 4'b0000;
        end
    end

endmodule
