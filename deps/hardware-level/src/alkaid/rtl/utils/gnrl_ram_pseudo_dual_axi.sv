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

// gnrl_ram_pseudo_dual_axi 将 AXI-Lite 读写请求接入伪双端口 RAM，使读端和写端使用独立地址
module gnrl_ram_pseudo_dual_axi #(
    parameter ADDR_WIDTH = 16,  // 地址宽度参数
    parameter DATA_WIDTH = 32,  // 数据宽度参数
    parameter INIT_MEM = 1,  // 是否初始化内存，1表示初始化，0表示不初始化
    parameter INIT_FILE = "prog.mem",  // 初始化文件路径

    // 以下参数定义 AXI-Lite 数据和地址位宽；REGISTER_RDATA 控制读数据是否增加一拍寄存器
    parameter integer C_S_AXI_DATA_WIDTH = 32,  // AXI数据宽度
    parameter integer C_S_AXI_ADDR_WIDTH = 16,  // AXI地址宽度
    parameter bit REGISTER_RDATA = 1'b0
) (
    // S_AXI_ACLK 驱动 AXI-Lite 控制器和 RAM；S_AXI_ARESETN 为低时清空未完成事务
    input wire S_AXI_ACLK,
    input wire S_AXI_ARESETN,

    // S_AXI_AW* 接收写地址，控制器在地址握手后保存地址以等待独立到达的写数据
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [                   2:0] S_AXI_AWPROT,
    input  wire                          S_AXI_AWVALID,
    output wire                          S_AXI_AWREADY,

    // S_AXI_W* 接收写数据和字节使能；数据握手后写入伪双端口 RAM 的写端
    input  wire [    C_S_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                              S_AXI_WVALID,
    output wire                              S_AXI_WREADY,

    // S_AXI_B* 在写数据被接收后返回 AXI-Lite 写响应，并遵循 valid/ready 握手规则
    output wire [1:0] S_AXI_BRESP,
    output wire       S_AXI_BVALID,
    input  wire       S_AXI_BREADY,

    // S_AXI_AR* 接收读地址，控制器用该地址驱动伪双端口 RAM 的独立读端
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                   2:0] S_AXI_ARPROT,
    input  wire                          S_AXI_ARVALID,
    output wire                          S_AXI_ARREADY,

    // S_AXI_R* 返回读端数据；主端背压时，内部响应 FIFO 保存已返回的数据
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                   1:0] S_AXI_RRESP,
    output wire                          S_AXI_RVALID,
    input  wire                          S_AXI_RREADY,

    // 内部读数据源旁带；AXI 协议行为仍保持在上方端口不需要合并选择器的
    // 使用者可将这些端口悬空
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA_RAW,
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA_FIFO_HEAD,
    output wire                          S_AXI_RDATA_FIFO_NONEMPTY
);

    // ram_* 将 AXI-Lite 控制器的读写地址、数据和字节使能接到伪双端口 RAM
    wire [ADDR_WIDTH-1:0] ram_waddr;
    wire [ADDR_WIDTH-1:0] ram_raddr;
    wire [DATA_WIDTH-1:0] ram_wdata;
    wire [(DATA_WIDTH/8)-1:0] ram_we_mask;
    wire                  ram_we;
    wire [DATA_WIDTH-1:0] ram_rdata;

    // axi_controller_inst 负责将独立的 AXI-Lite 五通道握手转换为 RAM 读写操作
    pdram_axi_controller #(
        .ADDR_WIDTH        (ADDR_WIDTH),
        .DATA_WIDTH        (DATA_WIDTH),
        .C_S_AXI_DATA_WIDTH(C_S_AXI_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH(C_S_AXI_ADDR_WIDTH),
        .REGISTER_RDATA    (REGISTER_RDATA)
    ) axi_controller_inst (
        .S_AXI_ACLK   (S_AXI_ACLK),
        .S_AXI_ARESETN(S_AXI_ARESETN),

        // 将上层写地址通道直接连接到 AXI-Lite 控制器
        .S_AXI_AWADDR (S_AXI_AWADDR),
        .S_AXI_AWPROT (S_AXI_AWPROT),
        .S_AXI_AWVALID(S_AXI_AWVALID),
        .S_AXI_AWREADY(S_AXI_AWREADY),

        // 将上层写数据通道直接连接到 AXI-Lite 控制器
        .S_AXI_WDATA (S_AXI_WDATA),
        .S_AXI_WSTRB (S_AXI_WSTRB),
        .S_AXI_WVALID(S_AXI_WVALID),
        .S_AXI_WREADY(S_AXI_WREADY),

        // 将控制器产生的写响应返回到上层 AXI-Lite 主端
        .S_AXI_BRESP (S_AXI_BRESP),
        .S_AXI_BVALID(S_AXI_BVALID),
        .S_AXI_BREADY(S_AXI_BREADY),

        // 将上层读地址通道直接连接到 AXI-Lite 控制器
        .S_AXI_ARADDR (S_AXI_ARADDR),
        .S_AXI_ARPROT (S_AXI_ARPROT),
        .S_AXI_ARVALID(S_AXI_ARVALID),
        .S_AXI_ARREADY(S_AXI_ARREADY),

        // 将控制器产生的读数据和读响应返回到上层 AXI-Lite 主端
        .S_AXI_RDATA (S_AXI_RDATA),
        .S_AXI_RRESP (S_AXI_RRESP),
        .S_AXI_RVALID(S_AXI_RVALID),
        .S_AXI_RREADY(S_AXI_RREADY),
        .S_AXI_RDATA_RAW          (S_AXI_RDATA_RAW),
        .S_AXI_RDATA_FIFO_HEAD    (S_AXI_RDATA_FIFO_HEAD),
        .S_AXI_RDATA_FIFO_NONEMPTY(S_AXI_RDATA_FIFO_NONEMPTY),

        // 将控制器的 RAM 侧读写端口连接到下方存储阵列
        .ram_waddr  (ram_waddr),
        .ram_raddr  (ram_raddr),
        .ram_wdata  (ram_wdata),
        .ram_we_mask(ram_we_mask),
        .ram_we     (ram_we),
        .ram_rdata  (ram_rdata)
    );

    // ram_inst 以独立读写地址实现伪双端口 RAM；初始化文件仅在 INIT_MEM 为真时加载
    gnrl_ram_pseudo_dual #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .INIT_MEM  (INIT_MEM),
        .INIT_FILE (INIT_FILE)
    ) ram_inst (
        .clk      (S_AXI_ACLK),
        .rst_n    (S_AXI_ARESETN),
        .we_i     (ram_we),
        .we_mask_i(ram_we_mask),
        .waddr_i  (ram_waddr),
        .data_i   (ram_wdata),
        .raddr_i  (ram_raddr),
        .data_o   (ram_rdata)
    );

endmodule
