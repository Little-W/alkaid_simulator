/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

module gnrl_ram_pseudo_dual_async #(
    parameter integer ADDR_WIDTH = 16,
    parameter integer DATA_WIDTH = 32,
    parameter integer INIT_MEM   = 1,
    parameter string  INIT_FILE  = "prog.mem"
) (
    input  wire                      clk,
    input  wire                      rst_n,
    input  wire                      we_i,
    input  wire [(DATA_WIDTH/8)-1:0] we_mask_i,
    input  wire [ADDR_WIDTH-1:0]     waddr_i,
    input  wire [DATA_WIDTH-1:0]     data_i,
    input  wire [ADDR_WIDTH-1:0]     raddr_i,
    output wire [DATA_WIDTH-1:0]     data_o
);
    localparam integer ADDROFFSET = 2;
    localparam integer DEPTHWORDS = (1 << (ADDR_WIDTH - ADDROFFSET));

    (* ram_style = "block" *) reg [DATA_WIDTH-1:0] mem_r [0:DEPTHWORDS-1];
    integer init_fd;

    initial begin
        if (INIT_MEM) begin
            init_fd = $fopen(INIT_FILE, "r");
            if (init_fd != 0) begin
                $fclose(init_fd);
                $readmemh(INIT_FILE, mem_r);
            end else begin
                $display("WARNING: %m could not open %s, skip RAM init.", INIT_FILE);
            end
        end
    end

    wire [ADDR_WIDTH-ADDROFFSET-1:0] rword_addr;
    wire [ADDR_WIDTH-ADDROFFSET-1:0] wword_addr;

    assign rword_addr = raddr_i[ADDR_WIDTH-1:ADDROFFSET];
    assign wword_addr = waddr_i[ADDR_WIDTH-1:ADDROFFSET];
    assign data_o     = rst_n ? mem_r[rword_addr] : {DATA_WIDTH{1'b0}};

    integer byte_idx;
    always @(posedge clk) begin
        if (we_i) begin
            for (byte_idx = 0; byte_idx < (DATA_WIDTH/8); byte_idx = byte_idx + 1) begin
                if (we_mask_i[byte_idx]) begin
                    mem_r[wword_addr][byte_idx*8 +: 8] <= data_i[byte_idx*8 +: 8];
                end
            end
        end
    end
endmodule
