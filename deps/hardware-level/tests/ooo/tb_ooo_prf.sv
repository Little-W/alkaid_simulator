`timescale 1ns/1ps
`include "defines.svh"

module tb_ooo_prf;
    reg clk = 0;
    reg rst_n = 0;
    always #5 clk = ~clk;

    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] raddr0, raddr1, raddr2, raddr3;
    wire [31:0] rdata0, rdata1, rdata2, rdata3;
    reg wb_valid0, wb_valid1;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wb_addr0, wb_addr1;
    reg [31:0] wb_data0, wb_data1;

    ooo_prf dut (
        .clk(clk), .rst_n(rst_n),
        .raddr0_i(raddr0), .raddr1_i(raddr1),
        .raddr2_i(raddr2), .raddr3_i(raddr3),
        .rdata0_o(rdata0), .rdata1_o(rdata1),
        .rdata2_o(rdata2), .rdata3_o(rdata3),
        .wb_valid0_i(wb_valid0), .wb_addr0_i(wb_addr0), .wb_data0_i(wb_data0),
        .wb_valid1_i(wb_valid1), .wb_addr1_i(wb_addr1), .wb_data1_i(wb_data1)
    );

    task tick;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    initial begin
        raddr0 = 0; raddr1 = 32; raddr2 = 33; raddr3 = 0;
        wb_valid0 = 0; wb_valid1 = 0;
        wb_addr0 = 0; wb_addr1 = 0; wb_data0 = 0; wb_data1 = 0;
        tick();
        rst_n = 1;
        tick();

        wb_valid0 = 1; wb_addr0 = 32; wb_data0 = 32'h12345678;
        #1;
        if (rdata1 !== 32'h12345678) $fatal(1, "PRF writeback bypass failed");
        tick();
        wb_valid0 = 0;
        if (rdata1 !== 32'h12345678) $fatal(1, "PRF stored value failed");

        wb_valid0 = 1; wb_addr0 = 0; wb_data0 = 32'hffffffff;
        wb_valid1 = 1; wb_addr1 = 33; wb_data1 = 32'h89abcdef;
        tick();
        wb_valid0 = 0; wb_valid1 = 0;
        if (rdata0 !== 0 || rdata3 !== 0) $fatal(1, "physical zero changed");
        if (rdata2 !== 32'h89abcdef) $fatal(1, "PRF second write port failed");

        $display("tb_ooo_prf: PASS");
        $finish;
    end
endmodule
