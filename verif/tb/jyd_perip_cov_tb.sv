`timescale 1ns/1ps

`include "defines.svh"

// Direct APB coverage for the optional JYD peripheral replacement.  It is
// compiled independently of the default perip_top configuration so the final
// VDB retains the local peripheral hierarchy and its display helpers.
module jyd_perip_cov_tb;
    localparam int DEV_COUNT = `APB_DEV_COUNT;

    logic hclk = 1'b0;
    logic cntclk = 1'b0;
    logic hresetn;
    logic [`APB_SLAVE_ADDR_WIDTH-1:0] paddr;
    logic [31:0] pwdata;
    logic pwrite;
    logic [DEV_COUNT-1:0] psel;
    logic penable;
    wire [31:0] prdata [DEV_COUNT];
    wire [DEV_COUNT-1:0] pready;
    wire [DEV_COUNT-1:0] pslverr;
    logic [63:0] virtual_sw;
    logic [7:0] virtual_key;
    wire [39:0] virtual_seg;
    wire [31:0] virtual_seg_raw;
    wire [31:0] virtual_counter_ms;
    wire [31:0] virtual_led;

    always #5 hclk = ~hclk;
    always #3 cntclk = ~cntclk;

    `include "coverage_check_tasks.svh"

    jyd_perip_apb #(
        .COUNTER_TICKS_PER_MS(2)
    ) dut (
        .HCLK(hclk),
        .HRESETn(hresetn),
        .CNTCLK(cntclk),
        .PADDR(paddr),
        .PWDATA(pwdata),
        .PWRITE(pwrite),
        .PSEL(psel),
        .PENABLE(penable),
        .PRDATA(prdata),
        .PREADY(pready),
        .PSLVERR(pslverr),
        .virtual_sw_input(virtual_sw),
        .virtual_key_input(virtual_key),
        .virtual_seg_output(virtual_seg),
        .virtual_seg_raw_output(virtual_seg_raw),
        .virtual_counter_ms_output(virtual_counter_ms),
        .virtual_led_output(virtual_led)
    );

    task automatic apb_write(
        input logic [`APB_SLAVE_ADDR_WIDTH-1:0] address,
        input logic [31:0] data
    );
        begin
            @(negedge hclk);
            paddr = address;
            pwdata = data;
            pwrite = 1'b1;
            psel = 8'b0000_0001;
            penable = 1'b1;
            @(posedge hclk);
            @(negedge hclk);
            pwrite = 1'b0;
            psel = '0;
            penable = 1'b0;
            paddr = '0;
            pwdata = '0;
        end
    endtask

    task automatic apb_read(
        input logic [`APB_SLAVE_ADDR_WIDTH-1:0] address,
        input logic [31:0] expected,
        input string label
    );
        begin
            @(negedge hclk);
            paddr = address;
            pwrite = 1'b0;
            psel = 8'b0000_0001;
            penable = 1'b1;
            #1;
            check32(label, expected, prdata[0]);
            check_bit("JYD APB ready", 1'b1, pready[0]);
            check_bit("JYD APB error", 1'b0, pslverr[0]);
            @(negedge hclk);
            psel = '0;
            penable = 1'b0;
            paddr = '0;
        end
    endtask

    task automatic write_display_digits(input logic [31:0] value);
        begin
            apb_write(20'h00020, value);
            check32("JYD raw display", value, virtual_seg_raw);
        end
    endtask

    integer cycles;
    initial begin
        hresetn = 1'b0;
        paddr = '0;
        pwdata = '0;
        pwrite = 1'b0;
        psel = '0;
        penable = 1'b0;
        virtual_sw = 64'h0123_4567_89ab_cdef;
        virtual_key = 8'h5a;

        repeat (2) @(posedge hclk);
        hresetn = 1'b1;
        repeat (3) @(posedge cntclk);

        apb_read(20'h00000, 32'h89ab_cdef, "JYD switch low read");
        apb_read(20'h00004, 32'h0123_4567, "JYD switch high read");
        apb_read(20'h00010, 32'h0000_005a, "JYD key read");
        apb_read(20'h00030, 32'hdead_beef, "JYD default read");

        apb_write(20'h00040, 32'hc001_c0de);
        check32("JYD LED write", 32'hc001_c0de, virtual_led);
        write_display_digits(32'h0123_4567);
        repeat (18) @(posedge hclk);
        write_display_digits(32'h89ab_cdef);
        // An unknown display payload is an APB data-fault test for the
        // explicit default branch in each seven-segment decoder.
        apb_write(20'h00020, 32'hxxxx_xxxx);
        write_display_digits(32'h0123_4567);

        apb_write(20'h00050, 32'h8000_0000);
        repeat (8) @(posedge cntclk);
        check_bit("JYD counter advances", 1'b1, virtual_counter_ms != 0);
        apb_read(20'h00050, virtual_counter_ms, "JYD counter read");
        apb_write(20'h00050, 32'hffff_ffff);
        cycles = virtual_counter_ms;
        repeat (4) @(posedge cntclk);
        check32("JYD counter stop", cycles, virtual_counter_ms);
        apb_write(20'h00030, 32'hdeaf_beef);

        finish_case("jyd_perip");
    end

    initial begin
        #2ms;
        $fatal(1, "COV_CASE_TIMEOUT module=jyd_perip");
    end
endmodule
