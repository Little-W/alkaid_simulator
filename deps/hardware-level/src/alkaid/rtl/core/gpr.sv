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

// 通用寄存器模块
module gpr (

    input wire clk,
    input wire rst_n,

    // from ex
    input wire                       we_i,     // 写寄存器标志
    input wire [`REG_ADDR_WIDTH-1:0] waddr_i,  // 写寄存器地址
    input wire [`REG_DATA_WIDTH-1:0] wdata_i,  // 写寄存器数据

    // from id
    input wire [`REG_ADDR_WIDTH-1:0] raddr1_i,  // 读寄存器1地址

    // to id
    output wire [`REG_DATA_WIDTH-1:0] rdata1_o,  // 读寄存器1数据

    // from id
    input wire [`REG_ADDR_WIDTH-1:0] raddr2_i,  // 读寄存器2地址

    // to id
    output wire [`REG_DATA_WIDTH-1:0] rdata2_o  // 读寄存器2数据

);

    (* ram_style = "distributed" *) reg [`REG_DATA_WIDTH-1:0] regs_rp1[0:`REG_NUM-1];
    (* ram_style = "distributed" *) reg [`REG_DATA_WIDTH-1:0] regs_rp2[0:`REG_NUM-1];

    wire write_en = rst_n && (we_i == `WriteEnable) && (waddr_i != `ZeroReg);

    always_ff @(posedge clk) begin
        if (write_en) begin
            regs_rp1[waddr_i] <= wdata_i;
            regs_rp2[waddr_i] <= wdata_i;
        end
    end

    wire [`REG_DATA_WIDTH-1:0] rdata1_ram = regs_rp1[raddr1_i];
    wire [`REG_DATA_WIDTH-1:0] rdata2_ram = regs_rp2[raddr2_i];

    // 读寄存器1
    // 如果读地址为零寄存器，则返回零
    // 如果读地址等于写地址，并且正在写操作，则直接返回写数据
    // 否则返回寄存器值
    assign rdata1_o = (raddr1_i == `ZeroReg) ? `ZeroWord :
                      ((raddr1_i == waddr_i) && write_en) ? wdata_i :
                      rdata1_ram;

    // 读寄存器2
    // 如果读地址为零寄存器，则返回零
    // 如果读地址等于写地址，并且正在写操作，则直接返回写数据
    // 否则返回寄存器值
    assign rdata2_o = (raddr2_i == `ZeroReg) ? `ZeroWord :
                      ((raddr2_i == waddr_i) && write_en) ? wdata_i :
                      rdata2_ram;

`ifdef FORMAL
    (* anyconst *) reg [`REG_ADDR_WIDTH-1:0] formal_addr;

    reg [`REG_DATA_WIDTH-1:0] formal_shadow;
    reg                       formal_shadow_valid = 1'b0;

    wire formal_write = write_en && (waddr_i == formal_addr);

    always_comb begin
        assume(formal_addr != `ZeroReg);
    end

    always_ff @(posedge clk) begin
        if (raddr1_i == `ZeroReg) begin
            assert(rdata1_o == `ZeroWord);
        end

        if (raddr2_i == `ZeroReg) begin
            assert(rdata2_o == `ZeroWord);
        end

        if (write_en && (raddr1_i == waddr_i)) begin
            assert(rdata1_o == wdata_i);
        end

        if (write_en && (raddr2_i == waddr_i)) begin
            assert(rdata2_o == wdata_i);
        end

        if (formal_shadow_valid) begin
            assert(regs_rp1[formal_addr] == formal_shadow);
            assert(regs_rp2[formal_addr] == formal_shadow);

            if (raddr1_i == formal_addr) begin
                if (formal_write) begin
                    assert(rdata1_o == wdata_i);
                end else begin
                    assert(rdata1_o == formal_shadow);
                end
            end

            if (raddr2_i == formal_addr) begin
                if (formal_write) begin
                    assert(rdata2_o == wdata_i);
                end else begin
                    assert(rdata2_o == formal_shadow);
                end
            end

            if (!rst_n && (we_i == `WriteEnable) && (waddr_i == formal_addr)) begin
                if (raddr1_i == formal_addr) begin
                    assert(rdata1_o == formal_shadow);
                end
                if (raddr2_i == formal_addr) begin
                    assert(rdata2_o == formal_shadow);
                end
            end
        end

        cover(write_en && (waddr_i != `ZeroReg) && (raddr1_i == waddr_i));
        cover(formal_shadow_valid && (raddr1_i == formal_addr) && (raddr2_i == formal_addr));
        cover(formal_shadow_valid && !rst_n && (we_i == `WriteEnable) && (waddr_i == formal_addr));

        if (formal_write) begin
            formal_shadow <= wdata_i;
            formal_shadow_valid <= 1'b1;
        end
    end
`endif

endmodule
