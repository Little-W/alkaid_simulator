/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_commit_gpr (
    input wire clk,
    input wire rst_n,

    input wire commit_valid0_i,
    input wire commit_we0_i,
    input wire [`REG_ADDR_WIDTH-1:0] commit_arch0_i,
    input wire [`REG_DATA_WIDTH-1:0] commit_data0_i,
    input wire commit_valid1_i,
    input wire commit_we1_i,
    input wire [`REG_ADDR_WIDTH-1:0] commit_arch1_i,
    input wire [`REG_DATA_WIDTH-1:0] commit_data1_i,
    input wire serial_we_i,
    input wire [`REG_ADDR_WIDTH-1:0] serial_arch_i,
    input wire [`REG_DATA_WIDTH-1:0] serial_data_i,

    input wire [`REG_ADDR_WIDTH-1:0] raddr1_i,
    output wire [`REG_DATA_WIDTH-1:0] rdata1_o,
    input wire [`REG_ADDR_WIDTH-1:0] raddr2_i,
    output wire [`REG_DATA_WIDTH-1:0] rdata2_o
);

    reg [`REG_DATA_WIDTH-1:0] regs [0:`REG_NUM-1];

    function automatic [`REG_DATA_WIDTH-1:0] read_arch;
        input [`REG_ADDR_WIDTH-1:0] addr;
        input [`REG_DATA_WIDTH-1:0] stored_data;
        input commit_valid0;
        input commit_we0;
        input [`REG_ADDR_WIDTH-1:0] commit_arch0;
        input [`REG_DATA_WIDTH-1:0] commit_data0;
        input commit_valid1;
        input commit_we1;
        input [`REG_ADDR_WIDTH-1:0] commit_arch1;
        input [`REG_DATA_WIDTH-1:0] commit_data1;
        input serial_we;
        input [`REG_ADDR_WIDTH-1:0] serial_arch;
        input [`REG_DATA_WIDTH-1:0] serial_data;
        begin
            if (addr == 0) begin
                read_arch = 0;
            end else if (serial_we && (serial_arch == addr)) begin
                read_arch = serial_data;
            end else if (commit_valid1 && commit_we1 &&
                         (commit_arch1 == addr)) begin
                read_arch = commit_data1;
            end else if (commit_valid0 && commit_we0 &&
                         (commit_arch0 == addr)) begin
                read_arch = commit_data0;
            end else begin
                read_arch = stored_data;
            end
        end
    endfunction

    assign rdata1_o = read_arch(
        raddr1_i, regs[raddr1_i],
        commit_valid0_i, commit_we0_i, commit_arch0_i, commit_data0_i,
        commit_valid1_i, commit_we1_i, commit_arch1_i, commit_data1_i,
        serial_we_i, serial_arch_i, serial_data_i
    );
    assign rdata2_o = read_arch(
        raddr2_i, regs[raddr2_i],
        commit_valid0_i, commit_we0_i, commit_arch0_i, commit_data0_i,
        commit_valid1_i, commit_we1_i, commit_arch1_i, commit_data1_i,
        serial_we_i, serial_arch_i, serial_data_i
    );

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < `REG_NUM; i = i + 1) begin
                regs[i] <= 0;
            end
        end else begin
            if (commit_valid0_i && commit_we0_i && (commit_arch0_i != 0)) begin
                regs[commit_arch0_i] <= commit_data0_i;
            end
            if (commit_valid1_i && commit_we1_i && (commit_arch1_i != 0)) begin
                regs[commit_arch1_i] <= commit_data1_i;
            end
            if (serial_we_i && (serial_arch_i != 0)) begin
                regs[serial_arch_i] <= serial_data_i;
            end
            regs[0] <= 0;
        end
    end

endmodule
