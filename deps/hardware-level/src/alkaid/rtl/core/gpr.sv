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
module gpr #(
    parameter bit ENABLE_SUPERSCALAR = 1'b1
) (

    input wire clk,
    input wire rst_n,

    // from ex
    input wire                       we_i,     // 写寄存器标志
    input wire [`REG_ADDR_WIDTH-1:0] waddr_i,  // 写寄存器地址
    input wire [`REG_DATA_WIDTH-1:0] wdata_i,  // 写寄存器数据
    input wire                       we2_i,
    input wire [`REG_ADDR_WIDTH-1:0] waddr2_i,
    input wire [`REG_DATA_WIDTH-1:0] wdata2_i,

    // from id
    input wire [`REG_ADDR_WIDTH-1:0] raddr1_i,  // 读寄存器1地址

    // to id
    output wire [`REG_DATA_WIDTH-1:0] rdata1_o,  // 读寄存器1数据

    // from id
    input wire [`REG_ADDR_WIDTH-1:0] raddr2_i,  // 读寄存器2地址

    // to id
    output wire [`REG_DATA_WIDTH-1:0] rdata2_o,  // 读寄存器2数据

    // second decode lane read ports
    input wire [`REG_ADDR_WIDTH-1:0] raddr3_i,
    output wire [`REG_DATA_WIDTH-1:0] rdata3_o,
    input wire [`REG_ADDR_WIDTH-1:0] raddr4_i,
    output wire [`REG_DATA_WIDTH-1:0] rdata4_o

);

    (* ram_style = "distributed" *) reg [`REG_DATA_WIDTH-1:0] regs_rp1[0:`REG_NUM-1];
    (* ram_style = "distributed" *) reg [`REG_DATA_WIDTH-1:0] regs_rp2[0:`REG_NUM-1];

    wire write_en = rst_n && (we_i == `WriteEnable) && (waddr_i != `ZeroReg);
    wire write2_en = rst_n && (we2_i == `WriteEnable) && (waddr2_i != `ZeroReg);

    always_ff @(posedge clk) begin
        if (write_en) begin
            regs_rp1[waddr_i] <= wdata_i;
            regs_rp2[waddr_i] <= wdata_i;
        end
        if (write2_en) begin
            regs_rp1[waddr2_i] <= wdata2_i;
            regs_rp2[waddr2_i] <= wdata2_i;
        end
    end

    wire [`REG_DATA_WIDTH-1:0] rdata1_ram = regs_rp1[raddr1_i];
    wire [`REG_DATA_WIDTH-1:0] rdata2_ram = regs_rp2[raddr2_i];

    // 读寄存器1
    // 如果读地址为零寄存器，则返回零
    // 如果读地址等于写地址，并且正在写操作，则直接返回写数据
    // 否则返回寄存器值
    assign rdata1_o = (raddr1_i == `ZeroReg) ? `ZeroWord :
                      ((raddr1_i == waddr2_i) && (we2_i == `WriteEnable)) ? wdata2_i :
                      ((raddr1_i == waddr_i) && (we_i == `WriteEnable)) ? wdata_i :
                      rdata1_ram;

    // 读寄存器2
    // 如果读地址为零寄存器，则返回零
    // 如果读地址等于写地址，并且正在写操作，则直接返回写数据
    // 否则返回寄存器值
    assign rdata2_o = (raddr2_i == `ZeroReg) ? `ZeroWord :
                      ((raddr2_i == waddr2_i) && (we2_i == `WriteEnable)) ? wdata2_i :
                      ((raddr2_i == waddr_i) && (we_i == `WriteEnable)) ? wdata_i :
                      rdata2_ram;

    generate
        if (ENABLE_SUPERSCALAR) begin : gen_lane1_read_ports
            (* ram_style = "distributed" *) reg [`REG_DATA_WIDTH-1:0] regs_rp3[0:`REG_NUM-1];
            (* ram_style = "distributed" *) reg [`REG_DATA_WIDTH-1:0] regs_rp4[0:`REG_NUM-1];

            always_ff @(posedge clk) begin
                if (write_en) begin
                    regs_rp3[waddr_i] <= wdata_i;
                    regs_rp4[waddr_i] <= wdata_i;
                end
                if (write2_en) begin
                    regs_rp3[waddr2_i] <= wdata2_i;
                    regs_rp4[waddr2_i] <= wdata2_i;
                end
            end

            wire [`REG_DATA_WIDTH-1:0] rdata3_ram = regs_rp3[raddr3_i];
            wire [`REG_DATA_WIDTH-1:0] rdata4_ram = regs_rp4[raddr4_i];

            assign rdata3_o = (raddr3_i == `ZeroReg) ? `ZeroWord :
                              ((raddr3_i == waddr2_i) && (we2_i == `WriteEnable)) ? wdata2_i :
                              ((raddr3_i == waddr_i) && (we_i == `WriteEnable)) ? wdata_i :
                              rdata3_ram;

            assign rdata4_o = (raddr4_i == `ZeroReg) ? `ZeroWord :
                              ((raddr4_i == waddr2_i) && (we2_i == `WriteEnable)) ? wdata2_i :
                              ((raddr4_i == waddr_i) && (we_i == `WriteEnable)) ? wdata_i :
                              rdata4_ram;
        end else begin : gen_scalar_read_ports
            assign rdata3_o = `ZeroWord;
            assign rdata4_o = `ZeroWord;
        end
    endgenerate

endmodule
