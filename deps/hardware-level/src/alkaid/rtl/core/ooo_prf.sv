/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_prf (
    input wire clk,
    input wire rst_n,

    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] raddr0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] raddr1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] raddr2_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] raddr3_i,
    output wire [`REG_DATA_WIDTH-1:0] rdata0_o,
    output wire [`REG_DATA_WIDTH-1:0] rdata1_o,
    output wire [`REG_DATA_WIDTH-1:0] rdata2_o,
    output wire [`REG_DATA_WIDTH-1:0] rdata3_o,

    input wire wb_valid0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wb_addr0_i,
    input wire [`REG_DATA_WIDTH-1:0] wb_data0_i,
    input wire wb_valid1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wb_addr1_i,
    input wire [`REG_DATA_WIDTH-1:0] wb_data1_i
);

    reg [`REG_DATA_WIDTH-1:0] phys_regs [0:`OOO_PHYS_REG_NUM-1];
    integer i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < `OOO_PHYS_REG_NUM; i = i + 1) begin
                phys_regs[i] <= {`REG_DATA_WIDTH{1'b0}};
            end
        end else begin
            if (wb_valid0_i && (wb_addr0_i != 0)) begin
                phys_regs[wb_addr0_i] <= wb_data0_i;
            end
            if (wb_valid1_i && (wb_addr1_i != 0)) begin
                phys_regs[wb_addr1_i] <= wb_data1_i;
            end
            phys_regs[0] <= {`REG_DATA_WIDTH{1'b0}};
        end
    end

    function automatic [`REG_DATA_WIDTH-1:0] read_phys;
        input [`OOO_PHYS_REG_ADDR_WIDTH-1:0] addr;
        input [`REG_DATA_WIDTH-1:0] stored_data;
        input wb_valid0;
        input [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wb_addr0;
        input [`REG_DATA_WIDTH-1:0] wb_data0;
        input wb_valid1;
        input [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wb_addr1;
        input [`REG_DATA_WIDTH-1:0] wb_data1;
        begin
            if (addr == 0) begin
                read_phys = {`REG_DATA_WIDTH{1'b0}};
            end else if (wb_valid1 && (wb_addr1 == addr)) begin
                read_phys = wb_data1;
            end else if (wb_valid0 && (wb_addr0 == addr)) begin
                read_phys = wb_data0;
            end else begin
                read_phys = stored_data;
            end
        end
    endfunction

    assign rdata0_o = read_phys(raddr0_i, phys_regs[raddr0_i],
                                wb_valid0_i, wb_addr0_i, wb_data0_i,
                                wb_valid1_i, wb_addr1_i, wb_data1_i);
    assign rdata1_o = read_phys(raddr1_i, phys_regs[raddr1_i],
                                wb_valid0_i, wb_addr0_i, wb_data0_i,
                                wb_valid1_i, wb_addr1_i, wb_data1_i);
    assign rdata2_o = read_phys(raddr2_i, phys_regs[raddr2_i],
                                wb_valid0_i, wb_addr0_i, wb_data0_i,
                                wb_valid1_i, wb_addr1_i, wb_data1_i);
    assign rdata3_o = read_phys(raddr3_i, phys_regs[raddr3_i],
                                wb_valid0_i, wb_addr0_i, wb_data0_i,
                                wb_valid1_i, wb_addr1_i, wb_data1_i);

endmodule
