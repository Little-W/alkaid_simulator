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

`default_nettype none

`include "defines.svh"

// -----------------------------------------------------------------------------
// 面向片上存储与外设的原生 AXI4-Full 互连
// -----------------------------------------------------------------------------
// M0 为取指只读主端（访问统一总线 SRAM 与片上 BootROM，未命中返回 DECERR）
// M1 为数据和系统读写主端（访问全部 10 个从端：SRAM、BootROM、ITCM、DTCM、
//    DM、OM0/APB、OM1/CLINT、OM2/PLIC、OM3/NPU 控制、内部模拟 DDR）
// M2 为可选 64 位 NPU DMA 读写主端（访问 SRAM 与 DTCM）
// 共享从端（SRAM、BootROM、DTCM）使用显式归属 FIFO/锁跟踪在途事务，防止响应串扰
// ICache/DCache 仅缓存统一总线 SRAM 地址窗口，TCM/BootROM/外设自动旁路非缓存。
// -----------------------------------------------------------------------------
module axi_interconnect #(
    parameter int C_AXI_ID_WIDTH   = 2,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    // 两个设置分别控制 crossbar 的 master/slave 边界；每个边界的
    // AW、W、B、AR、R 五通道都使用相同的准确 FIFO 深度。
    parameter int AXI_PINGPONG_MASTER_STAGES = 1,
    parameter int AXI_PINGPONG_SLAVE_STAGES  = 0,
    // 外部 ICache/DCache 与 LSU 热缓存互不依赖
    // ICache 服务 M0 指令访问（仅缓存 SRAM），DCache 服务 M1 数据访问（仅缓存 SRAM）
    parameter bit ENABLE_ICACHE = 1'b0,
    parameter int ICACHE_ENTRIES = 64,
    parameter int ICACHE_WAYS = 1,
    parameter int ICACHE_OUTSTANDING_DEPTH = 2,
    parameter bit ICACHE_PREFETCH = 1'b1,
    parameter bit ENABLE_DCACHE = 1'b0,
    parameter int DCACHE_ENTRIES = 64,
    parameter int DCACHE_WAYS = 2,
    parameter int DCACHE_OUTSTANDING_DEPTH = 2,
    parameter bit DCACHE_PREFETCH = 1'b0,
    // 是否挂载独立的 AXI 调试模块从端（DM_AXI）；未挂载时关闭，使其地址窗口走 DECERR 响应
    parameter bit ENABLE_DM_AXI = 1'b1,
    // M2 为 NPU DMA 主端，OM3 为 NPU 控制从端；默认关闭以保持单核集成零开销
    parameter bit ENABLE_NPU_AXI = 1'b0,
    parameter logic [C_AXI_ADDR_WIDTH-1:0] NPU_BASE_ADDR = 32'h9000_0000,
    parameter int unsigned NPU_ADDR_WIDTH = 24,
    // 可选稀疏行为级外部 DDR 从端，位于高地址窗口以避免干扰低地址存储/外设
    parameter bit ENABLE_DDR_SIM = 1'b0,
    parameter logic [C_AXI_ADDR_WIDTH-1:0] DDR_SIM_BASE_ADDR = 64'h0000_0010_0000_0000,
    parameter logic [63:0] DDR_SIM_SIZE_BYTES = 64'd2 * 1024 * 1024 * 1024,
    parameter bit DDR_SIM_ENABLE_TIMING = 1'b1,
    parameter int unsigned DDR_SIM_BANK_COUNT = 8,
    parameter int unsigned DDR_SIM_ROW_BYTES = 8192,
    parameter int unsigned DDR_SIM_T_RCD = 6,
    parameter int unsigned DDR_SIM_T_CL = 6,
    parameter int unsigned DDR_SIM_T_RP = 6,
    parameter int unsigned DDR_SIM_T_CCD = 2
) (
    // clk 驱动互连中的所有选择寄存器和计数器；rst_n 为低时清空在途事务状态
    input wire clk,
    input wire rst_n,

    // Master 0: AXI4-Full 取指只读主端接口
    input  wire [C_AXI_ID_WIDTH-1:0]   M0_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] M0_AXI_ARADDR,
    input  wire [7:0]                  M0_AXI_ARLEN,
    input  wire [2:0]                  M0_AXI_ARSIZE,
    input  wire [1:0]                  M0_AXI_ARBURST,
    input  wire                        M0_AXI_ARLOCK,
    input  wire [3:0]                  M0_AXI_ARCACHE,
    input  wire [                 2:0] M0_AXI_ARPROT,
    input  wire [3:0]                  M0_AXI_ARQOS,
    input  wire                        M0_AXI_ARVALID,
    output wire                        M0_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]   M0_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] M0_AXI_RDATA,
    output wire [                 1:0] M0_AXI_RRESP,
    output wire                        M0_AXI_RLAST,
    output wire                        M0_AXI_RVALID,
    input  wire                        M0_AXI_RREADY,

    // Master 1: AXI4-Full LSU 数据与系统读写主端接口
    input  wire [C_AXI_ID_WIDTH-1:0]       M1_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     M1_AXI_AWADDR,
    input  wire [7:0]                      M1_AXI_AWLEN,
    input  wire [2:0]                      M1_AXI_AWSIZE,
    input  wire [1:0]                      M1_AXI_AWBURST,
    input  wire                            M1_AXI_AWLOCK,
    input  wire [3:0]                      M1_AXI_AWCACHE,
    input  wire [                 2:0]     M1_AXI_AWPROT,
    input  wire [3:0]                      M1_AXI_AWQOS,
    input  wire                            M1_AXI_AWVALID,
    output wire                            M1_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     M1_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] M1_AXI_WSTRB,
    input  wire                            M1_AXI_WLAST,
    input  wire                            M1_AXI_WVALID,
    output wire                            M1_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       M1_AXI_BID,
    output wire [                 1:0]     M1_AXI_BRESP,
    output wire                            M1_AXI_BVALID,
    input  wire                            M1_AXI_BREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       M1_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     M1_AXI_ARADDR,
    input  wire [7:0]                      M1_AXI_ARLEN,
    input  wire [2:0]                      M1_AXI_ARSIZE,
    input  wire [1:0]                      M1_AXI_ARBURST,
    input  wire                            M1_AXI_ARLOCK,
    input  wire [3:0]                      M1_AXI_ARCACHE,
    input  wire [                 2:0]     M1_AXI_ARPROT,
    input  wire [3:0]                      M1_AXI_ARQOS,
    input  wire                            M1_AXI_ARVALID,
    output wire                            M1_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       M1_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0]     M1_AXI_RDATA,
    output wire [                 1:0]     M1_AXI_RRESP,
    output wire                            M1_AXI_RLAST,
    output wire                            M1_AXI_RVALID,
    input  wire                            M1_AXI_RREADY,

    // Master 2: NPU DMA 64 位 AXI4-Full 读写主端接口（访问 SRAM 与 DTCM）
    input  wire [C_AXI_ID_WIDTH-1:0]       M2_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     M2_AXI_AWADDR,
    input  wire [7:0]                      M2_AXI_AWLEN,
    input  wire [2:0]                      M2_AXI_AWSIZE,
    input  wire [1:0]                      M2_AXI_AWBURST,
    input  wire                            M2_AXI_AWLOCK,
    input  wire [3:0]                      M2_AXI_AWCACHE,
    input  wire [2:0]                      M2_AXI_AWPROT,
    input  wire [3:0]                      M2_AXI_AWQOS,
    input  wire                            M2_AXI_AWVALID,
    output wire                            M2_AXI_AWREADY,
    input  wire [63:0]                     M2_AXI_WDATA,
    input  wire [7:0]                      M2_AXI_WSTRB,
    input  wire                            M2_AXI_WLAST,
    input  wire                            M2_AXI_WVALID,
    output wire                            M2_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       M2_AXI_BID,
    output wire [1:0]                      M2_AXI_BRESP,
    output wire                            M2_AXI_BVALID,
    input  wire                            M2_AXI_BREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       M2_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     M2_AXI_ARADDR,
    input  wire [7:0]                      M2_AXI_ARLEN,
    input  wire [2:0]                      M2_AXI_ARSIZE,
    input  wire [1:0]                      M2_AXI_ARBURST,
    input  wire                            M2_AXI_ARLOCK,
    input  wire [3:0]                      M2_AXI_ARCACHE,
    input  wire [2:0]                      M2_AXI_ARPROT,
    input  wire [3:0]                      M2_AXI_ARQOS,
    input  wire                            M2_AXI_ARVALID,
    output wire                            M2_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       M2_AXI_RID,
    output wire [63:0]                     M2_AXI_RDATA,
    output wire [1:0]                      M2_AXI_RRESP,
    output wire                            M2_AXI_RLAST,
    output wire                            M2_AXI_RVALID,
    input  wire                            M2_AXI_RREADY,

    // OM0_AXI_* 连接 AXI2APB 桥，承载 M1 对 APB 外设地址窗口的访问
    output wire                                  OM0_AXI_ACLK,
    output wire                                  OM0_AXI_ARESETN,
    output wire [C_AXI_ID_WIDTH-1:0]             OM0_AXI_AWID,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM0_AXI_AWADDR,
    output wire [7:0]                            OM0_AXI_AWLEN,
    output wire [2:0]                            OM0_AXI_AWSIZE,
    output wire [1:0]                            OM0_AXI_AWBURST,
    output wire                                  OM0_AXI_AWLOCK,
    output wire [3:0]                            OM0_AXI_AWCACHE,
    output wire [                         2 : 0] OM0_AXI_AWPROT,
    output wire [3:0]                            OM0_AXI_AWQOS,
    output wire                                  OM0_AXI_AWVALID,
    input  wire                                  OM0_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0]     OM0_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0]     OM0_AXI_WSTRB,
    output wire                                  OM0_AXI_WLAST,
    output wire                                  OM0_AXI_WVALID,
    input  wire                                  OM0_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]             OM0_AXI_BID,
    input  wire [                         1 : 0] OM0_AXI_BRESP,
    input  wire                                  OM0_AXI_BVALID,
    output wire                                  OM0_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]             OM0_AXI_ARID,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM0_AXI_ARADDR,
    output wire [7:0]                            OM0_AXI_ARLEN,
    output wire [2:0]                            OM0_AXI_ARSIZE,
    output wire [1:0]                            OM0_AXI_ARBURST,
    output wire                                  OM0_AXI_ARLOCK,
    output wire [3:0]                            OM0_AXI_ARCACHE,
    output wire [                         2 : 0] OM0_AXI_ARPROT,
    output wire [3:0]                            OM0_AXI_ARQOS,
    output wire                                  OM0_AXI_ARVALID,
    input  wire                                  OM0_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]             OM0_AXI_RID,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0]     OM0_AXI_RDATA,
    input  wire [                         1 : 0] OM0_AXI_RRESP,
    input  wire                                  OM0_AXI_RLAST,
    input  wire                                  OM0_AXI_RVALID,
    output wire                                  OM0_AXI_RREADY,

    // OM1_AXI_* 连接 CLINT 寄存器从端，承载 M1 对软件和定时中断寄存器的访问
    output wire                                  OM1_AXI_ACLK,
    output wire                                  OM1_AXI_ARESETN,
    output wire [C_AXI_ID_WIDTH-1:0]             OM1_AXI_AWID,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM1_AXI_AWADDR,
    output wire [7:0]                            OM1_AXI_AWLEN,
    output wire [2:0]                            OM1_AXI_AWSIZE,
    output wire [1:0]                            OM1_AXI_AWBURST,
    output wire                                  OM1_AXI_AWLOCK,
    output wire [3:0]                            OM1_AXI_AWCACHE,
    output wire [                         2 : 0] OM1_AXI_AWPROT,
    output wire [3:0]                            OM1_AXI_AWQOS,
    output wire                                  OM1_AXI_AWVALID,
    input  wire                                  OM1_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0]     OM1_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0]     OM1_AXI_WSTRB,
    output wire                                  OM1_AXI_WLAST,
    output wire                                  OM1_AXI_WVALID,
    input  wire                                  OM1_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]             OM1_AXI_BID,
    input  wire [                         1 : 0] OM1_AXI_BRESP,
    input  wire                                  OM1_AXI_BVALID,
    output wire                                  OM1_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]             OM1_AXI_ARID,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM1_AXI_ARADDR,
    output wire [7:0]                            OM1_AXI_ARLEN,
    output wire [2:0]                            OM1_AXI_ARSIZE,
    output wire [1:0]                            OM1_AXI_ARBURST,
    output wire                                  OM1_AXI_ARLOCK,
    output wire [3:0]                            OM1_AXI_ARCACHE,
    output wire [                         2 : 0] OM1_AXI_ARPROT,
    output wire [3:0]                            OM1_AXI_ARQOS,
    output wire                                  OM1_AXI_ARVALID,
    input  wire                                  OM1_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]             OM1_AXI_RID,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0]     OM1_AXI_RDATA,
    input  wire [                         1 : 0] OM1_AXI_RRESP,
    input  wire                                  OM1_AXI_RLAST,
    input  wire                                  OM1_AXI_RVALID,
    output wire                                  OM1_AXI_RREADY,

    // OM2_AXI_* 连接 PLIC 寄存器从端，承载 M1 对外部中断控制寄存器的访问
    output wire                                  OM2_AXI_ACLK,
    output wire                                  OM2_AXI_ARESETN,
    output wire [C_AXI_ID_WIDTH-1:0]             OM2_AXI_AWID,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM2_AXI_AWADDR,
    output wire [7:0]                            OM2_AXI_AWLEN,
    output wire [2:0]                            OM2_AXI_AWSIZE,
    output wire [1:0]                            OM2_AXI_AWBURST,
    output wire                                  OM2_AXI_AWLOCK,
    output wire [3:0]                            OM2_AXI_AWCACHE,
    output wire [                         2 : 0] OM2_AXI_AWPROT,
    output wire [3:0]                            OM2_AXI_AWQOS,
    output wire                                  OM2_AXI_AWVALID,
    input  wire                                  OM2_AXI_AWREADY,
    output wire [    C_AXI_DATA_WIDTH-1 : 0]     OM2_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1 : 0]     OM2_AXI_WSTRB,
    output wire                                  OM2_AXI_WLAST,
    output wire                                  OM2_AXI_WVALID,
    input  wire                                  OM2_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]             OM2_AXI_BID,
    input  wire [                         1 : 0] OM2_AXI_BRESP,
    input  wire                                  OM2_AXI_BVALID,
    output wire                                  OM2_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]             OM2_AXI_ARID,
    output wire [    C_AXI_ADDR_WIDTH-1 : 0]     OM2_AXI_ARADDR,
    output wire [7:0]                            OM2_AXI_ARLEN,
    output wire [2:0]                            OM2_AXI_ARSIZE,
    output wire [1:0]                            OM2_AXI_ARBURST,
    output wire                                  OM2_AXI_ARLOCK,
    output wire [3:0]                            OM2_AXI_ARCACHE,
    output wire [                         2 : 0] OM2_AXI_ARPROT,
    output wire [3:0]                            OM2_AXI_ARQOS,
    output wire                                  OM2_AXI_ARVALID,
    input  wire                                  OM2_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]             OM2_AXI_RID,
    input  wire [    C_AXI_DATA_WIDTH-1 : 0]     OM2_AXI_RDATA,
    input  wire [                         1 : 0] OM2_AXI_RRESP,
    input  wire                                  OM2_AXI_RLAST,
    input  wire                                  OM2_AXI_RVALID,
    output wire                                  OM2_AXI_RREADY,

    // OM3_AXI_* 连接可选 64 位 NPU 控制从端
    output wire                                  OM3_AXI_ACLK,
    output wire                                  OM3_AXI_ARESETN,
    output wire [C_AXI_ID_WIDTH-1:0]             OM3_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]           OM3_AXI_AWADDR,
    output wire [7:0]                            OM3_AXI_AWLEN,
    output wire [2:0]                            OM3_AXI_AWSIZE,
    output wire [1:0]                            OM3_AXI_AWBURST,
    output wire                                  OM3_AXI_AWLOCK,
    output wire [3:0]                            OM3_AXI_AWCACHE,
    output wire [2:0]                            OM3_AXI_AWPROT,
    output wire [3:0]                            OM3_AXI_AWQOS,
    output wire                                  OM3_AXI_AWVALID,
    input  wire                                  OM3_AXI_AWREADY,
    output wire [63:0]                           OM3_AXI_WDATA,
    output wire [7:0]                            OM3_AXI_WSTRB,
    output wire                                  OM3_AXI_WLAST,
    output wire                                  OM3_AXI_WVALID,
    input  wire                                  OM3_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]             OM3_AXI_BID,
    input  wire [1:0]                            OM3_AXI_BRESP,
    input  wire                                  OM3_AXI_BVALID,
    output wire                                  OM3_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]             OM3_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]           OM3_AXI_ARADDR,
    output wire [7:0]                            OM3_AXI_ARLEN,
    output wire [2:0]                            OM3_AXI_ARSIZE,
    output wire [1:0]                            OM3_AXI_ARBURST,
    output wire                                  OM3_AXI_ARLOCK,
    output wire [3:0]                            OM3_AXI_ARCACHE,
    output wire [2:0]                            OM3_AXI_ARPROT,
    output wire [3:0]                            OM3_AXI_ARQOS,
    output wire                                  OM3_AXI_ARVALID,
    input  wire                                  OM3_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]             OM3_AXI_RID,
    input  wire [63:0]                           OM3_AXI_RDATA,
    input  wire [1:0]                            OM3_AXI_RRESP,
    input  wire                                  OM3_AXI_RLAST,
    input  wire                                  OM3_AXI_RVALID,
    output wire                                  OM3_AXI_RREADY,

    // SRAM_AXI_* 连接统一总线主 SRAM 从端（0x8000_0000，256 KB）；由 M0/M1/M2 共享
    output wire [C_AXI_ID_WIDTH-1:0]       SRAM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     SRAM_AXI_AWADDR,
    output wire [7:0]                      SRAM_AXI_AWLEN,
    output wire [2:0]                      SRAM_AXI_AWSIZE,
    output wire [1:0]                      SRAM_AXI_AWBURST,
    output wire                            SRAM_AXI_AWLOCK,
    output wire [3:0]                      SRAM_AXI_AWCACHE,
    output wire [                 2:0]     SRAM_AXI_AWPROT,
    output wire [3:0]                      SRAM_AXI_AWQOS,
    output wire                            SRAM_AXI_AWVALID,
    input  wire                            SRAM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     SRAM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] SRAM_AXI_WSTRB,
    output wire                            SRAM_AXI_WLAST,
    output wire                            SRAM_AXI_WVALID,
    input  wire                            SRAM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       SRAM_AXI_BID,
    input  wire [                 1:0]     SRAM_AXI_BRESP,
    input  wire                            SRAM_AXI_BVALID,
    output wire                            SRAM_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       SRAM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     SRAM_AXI_ARADDR,
    output wire [7:0]                      SRAM_AXI_ARLEN,
    output wire [2:0]                      SRAM_AXI_ARSIZE,
    output wire [1:0]                      SRAM_AXI_ARBURST,
    output wire                            SRAM_AXI_ARLOCK,
    output wire [3:0]                      SRAM_AXI_ARCACHE,
    output wire [                 2:0]     SRAM_AXI_ARPROT,
    output wire [3:0]                      SRAM_AXI_ARQOS,
    output wire                            SRAM_AXI_ARVALID,
    input  wire                            SRAM_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       SRAM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]     SRAM_AXI_RDATA,
    input  wire [                 1:0]     SRAM_AXI_RRESP,
    input  wire                            SRAM_AXI_RLAST,
    input  wire                            SRAM_AXI_RVALID,
    output wire                            SRAM_AXI_RREADY,

    // BOOTROM_AXI_* 连接片上 BootROM 从端（0x0001_0000，4 KB）；由 M0/M1 共享
    output wire [C_AXI_ID_WIDTH-1:0]       BOOTROM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     BOOTROM_AXI_AWADDR,
    output wire [7:0]                      BOOTROM_AXI_AWLEN,
    output wire [2:0]                      BOOTROM_AXI_AWSIZE,
    output wire [1:0]                      BOOTROM_AXI_AWBURST,
    output wire                            BOOTROM_AXI_AWLOCK,
    output wire [3:0]                      BOOTROM_AXI_AWCACHE,
    output wire [                 2:0]     BOOTROM_AXI_AWPROT,
    output wire [3:0]                      BOOTROM_AXI_AWQOS,
    output wire                            BOOTROM_AXI_AWVALID,
    input  wire                            BOOTROM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     BOOTROM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] BOOTROM_AXI_WSTRB,
    output wire                            BOOTROM_AXI_WLAST,
    output wire                            BOOTROM_AXI_WVALID,
    input  wire                            BOOTROM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       BOOTROM_AXI_BID,
    input  wire [                 1:0]     BOOTROM_AXI_BRESP,
    input  wire                            BOOTROM_AXI_BVALID,
    output wire                            BOOTROM_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       BOOTROM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     BOOTROM_AXI_ARADDR,
    output wire [7:0]                      BOOTROM_AXI_ARLEN,
    output wire [2:0]                      BOOTROM_AXI_ARSIZE,
    output wire [1:0]                      BOOTROM_AXI_ARBURST,
    output wire                            BOOTROM_AXI_ARLOCK,
    output wire [3:0]                      BOOTROM_AXI_ARCACHE,
    output wire [                 2:0]     BOOTROM_AXI_ARPROT,
    output wire [3:0]                      BOOTROM_AXI_ARQOS,
    output wire                            BOOTROM_AXI_ARVALID,
    input  wire                            BOOTROM_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       BOOTROM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]     BOOTROM_AXI_RDATA,
    input  wire [                 1:0]     BOOTROM_AXI_RRESP,
    input  wire                            BOOTROM_AXI_RLAST,
    input  wire                            BOOTROM_AXI_RVALID,
    output wire                            BOOTROM_AXI_RREADY,

    // ITCM_AXI_* 连接 ITCM AXI4 后门从端（0x0800_0000，32 KB）；仅由 M1 访问
    output wire [C_AXI_ID_WIDTH-1:0]       ITCM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     ITCM_AXI_AWADDR,
    output wire [7:0]                      ITCM_AXI_AWLEN,
    output wire [2:0]                      ITCM_AXI_AWSIZE,
    output wire [1:0]                      ITCM_AXI_AWBURST,
    output wire                            ITCM_AXI_AWLOCK,
    output wire [3:0]                      ITCM_AXI_AWCACHE,
    output wire [                 2:0]     ITCM_AXI_AWPROT,
    output wire [3:0]                      ITCM_AXI_AWQOS,
    output wire                            ITCM_AXI_AWVALID,
    input  wire                            ITCM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     ITCM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] ITCM_AXI_WSTRB,
    output wire                            ITCM_AXI_WLAST,
    output wire                            ITCM_AXI_WVALID,
    input  wire                            ITCM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       ITCM_AXI_BID,
    input  wire [                 1:0]     ITCM_AXI_BRESP,
    input  wire                            ITCM_AXI_BVALID,
    output wire                            ITCM_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       ITCM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     ITCM_AXI_ARADDR,
    output wire [7:0]                      ITCM_AXI_ARLEN,
    output wire [2:0]                      ITCM_AXI_ARSIZE,
    output wire [1:0]                      ITCM_AXI_ARBURST,
    output wire                            ITCM_AXI_ARLOCK,
    output wire [3:0]                      ITCM_AXI_ARCACHE,
    output wire [                 2:0]     ITCM_AXI_ARPROT,
    output wire [3:0]                      ITCM_AXI_ARQOS,
    output wire                            ITCM_AXI_ARVALID,
    input  wire                            ITCM_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       ITCM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]     ITCM_AXI_RDATA,
    input  wire [                 1:0]     ITCM_AXI_RRESP,
    input  wire                            ITCM_AXI_RLAST,
    input  wire                            ITCM_AXI_RVALID,
    output wire                            ITCM_AXI_RREADY,

    // DTCM_AXI_* 连接 DTCM AXI4 后门从端（0x0900_0000，16 KB）；由 M1 与可选 M2 共享
    output wire [C_AXI_ID_WIDTH-1:0]       DTCM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DTCM_AXI_AWADDR,
    output wire [7:0]                      DTCM_AXI_AWLEN,
    output wire [2:0]                      DTCM_AXI_AWSIZE,
    output wire [1:0]                      DTCM_AXI_AWBURST,
    output wire                            DTCM_AXI_AWLOCK,
    output wire [3:0]                      DTCM_AXI_AWCACHE,
    output wire [                 2:0]     DTCM_AXI_AWPROT,
    output wire [3:0]                      DTCM_AXI_AWQOS,
    output wire                            DTCM_AXI_AWVALID,
    input  wire                            DTCM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     DTCM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DTCM_AXI_WSTRB,
    output wire                            DTCM_AXI_WLAST,
    output wire                            DTCM_AXI_WVALID,
    input  wire                            DTCM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       DTCM_AXI_BID,
    input  wire [                 1:0]     DTCM_AXI_BRESP,
    input  wire                            DTCM_AXI_BVALID,
    output wire                            DTCM_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       DTCM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DTCM_AXI_ARADDR,
    output wire [7:0]                      DTCM_AXI_ARLEN,
    output wire [2:0]                      DTCM_AXI_ARSIZE,
    output wire [1:0]                      DTCM_AXI_ARBURST,
    output wire                            DTCM_AXI_ARLOCK,
    output wire [3:0]                      DTCM_AXI_ARCACHE,
    output wire [                 2:0]     DTCM_AXI_ARPROT,
    output wire [3:0]                      DTCM_AXI_ARQOS,
    output wire                            DTCM_AXI_ARVALID,
    input  wire                            DTCM_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       DTCM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]     DTCM_AXI_RDATA,
    input  wire [                 1:0]     DTCM_AXI_RRESP,
    input  wire                            DTCM_AXI_RLAST,
    input  wire                            DTCM_AXI_RVALID,
    output wire                            DTCM_AXI_RREADY,

    // DM_AXI_* 连接调试模块从端（0x0000_0000，4 KB）
    output wire [C_AXI_ID_WIDTH-1:0]       DM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DM_AXI_AWADDR,
    output wire [7:0]                      DM_AXI_AWLEN,
    output wire [2:0]                      DM_AXI_AWSIZE,
    output wire [1:0]                      DM_AXI_AWBURST,
    output wire                            DM_AXI_AWLOCK,
    output wire [3:0]                      DM_AXI_AWCACHE,
    output wire [                 2:0]     DM_AXI_AWPROT,
    output wire [3:0]                      DM_AXI_AWQOS,
    output wire                            DM_AXI_AWVALID,
    input  wire                            DM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     DM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DM_AXI_WSTRB,
    output wire                            DM_AXI_WLAST,
    output wire                            DM_AXI_WVALID,
    input  wire                            DM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       DM_AXI_BID,
    input  wire [                 1:0]     DM_AXI_BRESP,
    input  wire                            DM_AXI_BVALID,
    output wire                            DM_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       DM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DM_AXI_ARADDR,
    output wire [7:0]                      DM_AXI_ARLEN,
    output wire [2:0]                      DM_AXI_ARSIZE,
    output wire [1:0]                      DM_AXI_ARBURST,
    output wire                            DM_AXI_ARLOCK,
    output wire [3:0]                      DM_AXI_ARCACHE,
    output wire [                 2:0]     DM_AXI_ARPROT,
    output wire [3:0]                      DM_AXI_ARQOS,
    output wire                            DM_AXI_ARVALID,
    input  wire                            DM_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       DM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]     DM_AXI_RDATA,
    input  wire [                 1:0]     DM_AXI_RRESP,
    input  wire                            DM_AXI_RLAST,
    input  wire                            DM_AXI_RVALID,
    output wire                            DM_AXI_RREADY
);
    // 可选 NPU 接口遵循原生 64 位 AXI 数据契约，禁止在 32 位总线上静默截断
    generate
        if (ENABLE_NPU_AXI && (C_AXI_DATA_WIDTH != 64)) begin : gen_npu_width_error
            initial $fatal(1, "%s%s",
                "ENABLE_NPU_AXI requires C_AXI_DATA_WIDTH=64; ",
                "add an explicit AXI width converter for a 32-bit fabric");
        end
        if (ENABLE_DDR_SIM && (C_AXI_ADDR_WIDTH != 64)) begin : gen_ddr_address_width_error
            initial $fatal(1, "ENABLE_DDR_SIM requires a 64-bit physical-address fabric");
        end
    endgenerate

    // -------------------------------------------------------------------------
    // 地址布局：统一总线 SRAM、BootROM、ITCM、DTCM 与系统外设窗口
    // -------------------------------------------------------------------------
`ifdef SRAM_BASE_ADDR
    localparam logic [C_AXI_ADDR_WIDTH-1:0] SRAM_BASE_ADDR_L = `SRAM_BASE_ADDR;
`else
    localparam logic [C_AXI_ADDR_WIDTH-1:0] SRAM_BASE_ADDR_L = C_AXI_ADDR_WIDTH'(32'h8000_0000);
`endif

`ifdef HAS_LINUX_SOC
    localparam int unsigned SRAM_ADDR_WIDTH_L = (`HAS_LINUX_SOC) ? `DDR_LINUX_ADDR_WIDTH : `SRAM_ADDR_WIDTH;
`elsif SRAM_ADDR_WIDTH
    localparam int unsigned SRAM_ADDR_WIDTH_L = `SRAM_ADDR_WIDTH;
`else
    localparam int unsigned SRAM_ADDR_WIDTH_L = 18;
`endif

`ifdef BOOTROM_BASE_ADDR
    localparam logic [C_AXI_ADDR_WIDTH-1:0] BOOTROM_BASE_ADDR_L = `BOOTROM_BASE_ADDR;
`else
    localparam logic [C_AXI_ADDR_WIDTH-1:0] BOOTROM_BASE_ADDR_L = C_AXI_ADDR_WIDTH'(32'h0001_0000);
`endif

`ifdef BOOTROM_ADDR_WIDTH
    localparam int unsigned BOOTROM_ADDR_WIDTH_L = `BOOTROM_ADDR_WIDTH;
`else
    localparam int unsigned BOOTROM_ADDR_WIDTH_L = 12;
`endif

`ifdef ITCM_BASE_ADDR
    localparam logic [C_AXI_ADDR_WIDTH-1:0] ITCM_BASE_ADDR_L = `ITCM_BASE_ADDR;
`else
    localparam logic [C_AXI_ADDR_WIDTH-1:0] ITCM_BASE_ADDR_L = C_AXI_ADDR_WIDTH'(32'h0800_0000);
`endif

`ifdef ITCM_ADDR_WIDTH
    localparam int unsigned ITCM_ADDR_WIDTH_L = `ITCM_ADDR_WIDTH;
`else
    localparam int unsigned ITCM_ADDR_WIDTH_L = 15;
`endif

`ifdef DTCM_BASE_ADDR
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DTCM_BASE_ADDR_L = `DTCM_BASE_ADDR;
`else
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DTCM_BASE_ADDR_L = C_AXI_ADDR_WIDTH'(32'h0900_0000);
`endif

`ifdef DTCM_ADDR_WIDTH
    localparam int unsigned DTCM_ADDR_WIDTH_L = `DTCM_ADDR_WIDTH;
`else
    localparam int unsigned DTCM_ADDR_WIDTH_L = 14;
`endif

`ifdef DM_BASE_ADDR
    localparam logic HAS_DM_L = 1'b1;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DM_BASE_ADDR_L = `DM_BASE_ADDR;
`elsif DEBUG_BASE_ADDR
    localparam logic HAS_DM_L = 1'b1;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DM_BASE_ADDR_L = `DEBUG_BASE_ADDR;
`else
    localparam logic HAS_DM_L = 1'b0;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DM_BASE_ADDR_L = '0;
`endif

`ifdef DM_ADDR_WIDTH
    localparam int unsigned DM_ADDR_WIDTH_L = `DM_ADDR_WIDTH;
`elsif DM_AXI_ADDR_WIDTH
    localparam int unsigned DM_ADDR_WIDTH_L = `DM_AXI_ADDR_WIDTH;
`elsif DEBUG_ADDR_WIDTH
    localparam int unsigned DM_ADDR_WIDTH_L = `DEBUG_ADDR_WIDTH;
`else
    localparam int unsigned DM_ADDR_WIDTH_L = 12;
`endif

    localparam logic [C_AXI_ADDR_WIDTH-1:0] APB_BASE_ADDR_L   = `APB_BASE_ADDR;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] CLINT_BASE_ADDR_L = `CLINT_BASE_ADDR;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] PLIC_BASE_ADDR_L  = `PLIC_BASE_ADDR;

`ifdef APB_ADDR_WIDTH
    localparam int unsigned APB_ADDR_WIDTH_L = `APB_ADDR_WIDTH;
`elsif APB_AXI_ADDR_WIDTH
    localparam int unsigned APB_ADDR_WIDTH_L = `APB_AXI_ADDR_WIDTH;
`else
    localparam int unsigned APB_ADDR_WIDTH_L = 16;
`endif

`ifdef CLINT_ADDR_WIDTH
    localparam int unsigned CLINT_ADDR_WIDTH_L = `CLINT_ADDR_WIDTH;
`elsif CLINT_AXI_ADDR_WIDTH
    localparam int unsigned CLINT_ADDR_WIDTH_L = `CLINT_AXI_ADDR_WIDTH;
`else
    localparam int unsigned CLINT_ADDR_WIDTH_L = 16;
`endif

`ifdef PLIC_ADDR_WIDTH
    localparam int unsigned PLIC_ADDR_WIDTH_L = `PLIC_ADDR_WIDTH;
`elsif PLIC_AXI_ADDR_WIDTH
    localparam int unsigned PLIC_ADDR_WIDTH_L = `PLIC_AXI_ADDR_WIDTH;
`else
    localparam int unsigned PLIC_ADDR_WIDTH_L = 20;
`endif

    // -------------------------------------------------------------------------
    // 可选主端入口缓存与乒乓寄存器隔离
    // -------------------------------------------------------------------------
    logic [C_AXI_ID_WIDTH-1:0]   m0_fabric_axi_arid, m0_fabric_axi_rid;
    logic [C_AXI_ADDR_WIDTH-1:0] m0_fabric_axi_araddr;
    logic [7:0]                  m0_fabric_axi_arlen;
    logic [2:0]                  m0_fabric_axi_arsize, m0_fabric_axi_arprot;
    logic [1:0]                  m0_fabric_axi_arburst;
    logic                        m0_fabric_axi_arlock;
    logic [3:0]                  m0_fabric_axi_arcache, m0_fabric_axi_arqos;
    logic                        m0_fabric_axi_arvalid, m0_fabric_axi_arready;
    logic [C_AXI_DATA_WIDTH-1:0] m0_fabric_axi_rdata;
    logic [1:0]                  m0_fabric_axi_rresp;
    logic                        m0_fabric_axi_rlast, m0_fabric_axi_rvalid, m0_fabric_axi_rready;

    logic [C_AXI_ID_WIDTH-1:0]       m1_cache_axi_awid, m1_cache_axi_bid;
    logic [C_AXI_ADDR_WIDTH-1:0]     m1_cache_axi_awaddr;
    logic [7:0]                      m1_cache_axi_awlen;
    logic [2:0]                      m1_cache_axi_awsize, m1_cache_axi_awprot;
    logic [1:0]                      m1_cache_axi_awburst;
    logic                            m1_cache_axi_awlock;
    logic [3:0]                      m1_cache_axi_awcache, m1_cache_axi_awqos;
    logic                            m1_cache_axi_awvalid, m1_cache_axi_awready;
    logic [C_AXI_DATA_WIDTH-1:0]     m1_cache_axi_wdata;
    logic [(C_AXI_DATA_WIDTH/8)-1:0] m1_cache_axi_wstrb;
    logic                            m1_cache_axi_wlast, m1_cache_axi_wvalid, m1_cache_axi_wready;
    logic [1:0]                      m1_cache_axi_bresp;
    logic                            m1_cache_axi_bvalid, m1_cache_axi_bready;
    logic [C_AXI_ID_WIDTH-1:0]       m1_cache_axi_arid, m1_cache_axi_rid;
    logic [C_AXI_ADDR_WIDTH-1:0]     m1_cache_axi_araddr;
    logic [7:0]                      m1_cache_axi_arlen;
    logic [2:0]                      m1_cache_axi_arsize, m1_cache_axi_arprot;
    logic [1:0]                      m1_cache_axi_arburst;
    logic                            m1_cache_axi_arlock;
    logic [3:0]                      m1_cache_axi_arcache, m1_cache_axi_arqos;
    logic                            m1_cache_axi_arvalid, m1_cache_axi_arready;
    logic [C_AXI_DATA_WIDTH-1:0]     m1_cache_axi_rdata;
    logic [1:0]                      m1_cache_axi_rresp;
    logic                            m1_cache_axi_rlast, m1_cache_axi_rvalid, m1_cache_axi_rready;

    logic [C_AXI_ID_WIDTH-1:0]       m1_fabric_axi_awid, m1_fabric_axi_bid;
    logic [C_AXI_ADDR_WIDTH-1:0]     m1_fabric_axi_awaddr;
    logic [7:0]                      m1_fabric_axi_awlen;
    logic [2:0]                      m1_fabric_axi_awsize, m1_fabric_axi_awprot;
    logic [1:0]                      m1_fabric_axi_awburst;
    logic                            m1_fabric_axi_awlock;
    logic [3:0]                      m1_fabric_axi_awcache, m1_fabric_axi_awqos;
    logic                            m1_fabric_axi_awvalid, m1_fabric_axi_awready;
    logic [C_AXI_DATA_WIDTH-1:0]     m1_fabric_axi_wdata;
    logic [(C_AXI_DATA_WIDTH/8)-1:0] m1_fabric_axi_wstrb;
    logic                            m1_fabric_axi_wlast, m1_fabric_axi_wvalid, m1_fabric_axi_wready;
    logic [1:0]                      m1_fabric_axi_bresp;
    logic                            m1_fabric_axi_bvalid, m1_fabric_axi_bready;
    logic [C_AXI_ID_WIDTH-1:0]       m1_fabric_axi_arid, m1_fabric_axi_rid;
    logic [C_AXI_ADDR_WIDTH-1:0]     m1_fabric_axi_araddr;
    logic [7:0]                      m1_fabric_axi_arlen;
    logic [2:0]                      m1_fabric_axi_arsize, m1_fabric_axi_arprot;
    logic [1:0]                      m1_fabric_axi_arburst;
    logic                            m1_fabric_axi_arlock;
    logic [3:0]                      m1_fabric_axi_arcache, m1_fabric_axi_arqos;
    logic                            m1_fabric_axi_arvalid, m1_fabric_axi_arready;
    logic [C_AXI_DATA_WIDTH-1:0]     m1_fabric_axi_rdata;
    logic [1:0]                      m1_fabric_axi_rresp;
    logic                            m1_fabric_axi_rlast, m1_fabric_axi_rvalid, m1_fabric_axi_rready;

    // 各从端内部链路与外部端口之间统一通过五通道 AXI4-Full 乒乓边界隔离
`define ALKAID_DECLARE_AXI_LINK(PREFIX) \
    logic [C_AXI_ID_WIDTH-1:0] PREFIX``_AWID; \
    logic [C_AXI_ADDR_WIDTH-1:0] PREFIX``_AWADDR; \
    logic [7:0] PREFIX``_AWLEN; \
    logic [2:0] PREFIX``_AWSIZE; \
    logic [1:0] PREFIX``_AWBURST; \
    logic PREFIX``_AWLOCK; \
    logic [3:0] PREFIX``_AWCACHE; \
    logic [2:0] PREFIX``_AWPROT; \
    logic [3:0] PREFIX``_AWQOS; \
    logic PREFIX``_AWVALID, PREFIX``_AWREADY; \
    logic [C_AXI_DATA_WIDTH-1:0] PREFIX``_WDATA; \
    logic [(C_AXI_DATA_WIDTH/8)-1:0] PREFIX``_WSTRB; \
    logic PREFIX``_WLAST, PREFIX``_WVALID, PREFIX``_WREADY; \
    logic [C_AXI_ID_WIDTH-1:0] PREFIX``_BID; \
    logic [1:0] PREFIX``_BRESP; \
    logic PREFIX``_BVALID, PREFIX``_BREADY; \
    logic [C_AXI_ID_WIDTH-1:0] PREFIX``_ARID; \
    logic [C_AXI_ADDR_WIDTH-1:0] PREFIX``_ARADDR; \
    logic [7:0] PREFIX``_ARLEN; \
    logic [2:0] PREFIX``_ARSIZE; \
    logic [1:0] PREFIX``_ARBURST; \
    logic PREFIX``_ARLOCK; \
    logic [3:0] PREFIX``_ARCACHE; \
    logic [2:0] PREFIX``_ARPROT; \
    logic [3:0] PREFIX``_ARQOS; \
    logic PREFIX``_ARVALID, PREFIX``_ARREADY; \
    logic [C_AXI_ID_WIDTH-1:0] PREFIX``_RID; \
    logic [C_AXI_DATA_WIDTH-1:0] PREFIX``_RDATA; \
    logic [1:0] PREFIX``_RRESP; \
    logic PREFIX``_RLAST, PREFIX``_RVALID, PREFIX``_RREADY;

    `ALKAID_DECLARE_AXI_LINK(sram_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(bootrom_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(itcm_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(dtcm_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(dm_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(om0_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(om1_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(om2_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(om3_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(om4_xbar_axi)
    `ALKAID_DECLARE_AXI_LINK(ddr_sim_AXI)

`define ALKAID_AXI_TARGET_PINGPONG(INST, FABRIC, PORT) \
    axi_full_pingpong #( \
        .C_AXI_ID_WIDTH(C_AXI_ID_WIDTH), \
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH), \
        .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH), \
        .STAGES(AXI_PINGPONG_SLAVE_STAGES) \
    ) u_``INST``_axi_pingpong ( \
        .clk(clk), .rst_n(rst_n), \
        .S_AXI_AWID(FABRIC``_AWID), .S_AXI_AWADDR(FABRIC``_AWADDR), \
        .S_AXI_AWLEN(FABRIC``_AWLEN), .S_AXI_AWSIZE(FABRIC``_AWSIZE), \
        .S_AXI_AWBURST(FABRIC``_AWBURST), .S_AXI_AWLOCK(FABRIC``_AWLOCK), \
        .S_AXI_AWCACHE(FABRIC``_AWCACHE), .S_AXI_AWQOS(FABRIC``_AWQOS), \
        .S_AXI_AWPROT(FABRIC``_AWPROT), .S_AXI_AWVALID(FABRIC``_AWVALID), \
        .S_AXI_AWREADY(FABRIC``_AWREADY), \
        .S_AXI_WDATA(FABRIC``_WDATA), .S_AXI_WLAST(FABRIC``_WLAST), \
        .S_AXI_WSTRB(FABRIC``_WSTRB), .S_AXI_WVALID(FABRIC``_WVALID), \
        .S_AXI_WREADY(FABRIC``_WREADY), \
        .S_AXI_BID(FABRIC``_BID), .S_AXI_BRESP(FABRIC``_BRESP), \
        .S_AXI_BVALID(FABRIC``_BVALID), .S_AXI_BREADY(FABRIC``_BREADY), \
        .S_AXI_ARID(FABRIC``_ARID), .S_AXI_ARADDR(FABRIC``_ARADDR), \
        .S_AXI_ARLEN(FABRIC``_ARLEN), .S_AXI_ARSIZE(FABRIC``_ARSIZE), \
        .S_AXI_ARBURST(FABRIC``_ARBURST), .S_AXI_ARLOCK(FABRIC``_ARLOCK), \
        .S_AXI_ARCACHE(FABRIC``_ARCACHE), .S_AXI_ARQOS(FABRIC``_ARQOS), \
        .S_AXI_ARPROT(FABRIC``_ARPROT), .S_AXI_ARVALID(FABRIC``_ARVALID), \
        .S_AXI_ARREADY(FABRIC``_ARREADY), \
        .S_AXI_RID(FABRIC``_RID), .S_AXI_RDATA(FABRIC``_RDATA), \
        .S_AXI_RRESP(FABRIC``_RRESP), .S_AXI_RLAST(FABRIC``_RLAST), \
        .S_AXI_RVALID(FABRIC``_RVALID), .S_AXI_RREADY(FABRIC``_RREADY), \
        .M_AXI_AWID(PORT``_AXI_AWID), .M_AXI_AWADDR(PORT``_AXI_AWADDR), \
        .M_AXI_AWLEN(PORT``_AXI_AWLEN), .M_AXI_AWSIZE(PORT``_AXI_AWSIZE), \
        .M_AXI_AWBURST(PORT``_AXI_AWBURST), .M_AXI_AWLOCK(PORT``_AXI_AWLOCK), \
        .M_AXI_AWCACHE(PORT``_AXI_AWCACHE), .M_AXI_AWQOS(PORT``_AXI_AWQOS), \
        .M_AXI_AWPROT(PORT``_AXI_AWPROT), .M_AXI_AWVALID(PORT``_AXI_AWVALID), \
        .M_AXI_AWREADY(PORT``_AXI_AWREADY), \
        .M_AXI_WDATA(PORT``_AXI_WDATA), .M_AXI_WLAST(PORT``_AXI_WLAST), \
        .M_AXI_WSTRB(PORT``_AXI_WSTRB), .M_AXI_WVALID(PORT``_AXI_WVALID), \
        .M_AXI_WREADY(PORT``_AXI_WREADY), \
        .M_AXI_BID(PORT``_AXI_BID), .M_AXI_BRESP(PORT``_AXI_BRESP), \
        .M_AXI_BVALID(PORT``_AXI_BVALID), .M_AXI_BREADY(PORT``_AXI_BREADY), \
        .M_AXI_ARID(PORT``_AXI_ARID), .M_AXI_ARADDR(PORT``_AXI_ARADDR), \
        .M_AXI_ARLEN(PORT``_AXI_ARLEN), .M_AXI_ARSIZE(PORT``_AXI_ARSIZE), \
        .M_AXI_ARBURST(PORT``_AXI_ARBURST), .M_AXI_ARLOCK(PORT``_AXI_ARLOCK), \
        .M_AXI_ARCACHE(PORT``_AXI_ARCACHE), .M_AXI_ARQOS(PORT``_AXI_ARQOS), \
        .M_AXI_ARPROT(PORT``_AXI_ARPROT), .M_AXI_ARVALID(PORT``_AXI_ARVALID), \
        .M_AXI_ARREADY(PORT``_AXI_ARREADY), \
        .M_AXI_RID(PORT``_AXI_RID), .M_AXI_RDATA(PORT``_AXI_RDATA), \
        .M_AXI_RRESP(PORT``_AXI_RRESP), .M_AXI_RLAST(PORT``_AXI_RLAST), \
        .M_AXI_RVALID(PORT``_AXI_RVALID), .M_AXI_RREADY(PORT``_AXI_RREADY) \
    );

    // 默认配置不生成 ICache；启用后仅缓存统一总线 SRAM（BootROM 自动旁路）
    generate
        if (ENABLE_ICACHE) begin : gen_m0_icache
            logic [C_AXI_ID_WIDTH-1:0]   m0_cache_axi_arid, m0_cache_axi_rid;
            logic [C_AXI_ADDR_WIDTH-1:0] m0_cache_axi_araddr;
            logic [7:0]                  m0_cache_axi_arlen;
            logic [2:0]                  m0_cache_axi_arsize, m0_cache_axi_arprot;
            logic [1:0]                  m0_cache_axi_arburst;
            logic                        m0_cache_axi_arlock;
            logic [3:0]                  m0_cache_axi_arcache, m0_cache_axi_arqos;
            logic                        m0_cache_axi_arvalid, m0_cache_axi_arready;
            logic [C_AXI_DATA_WIDTH-1:0] m0_cache_axi_rdata;
            logic [                 1:0] m0_cache_axi_rresp;
            logic                        m0_cache_axi_rlast, m0_cache_axi_rvalid, m0_cache_axi_rready;

            // 当 M1 写地址落入统一总线 SRAM 窗口时立即失效 ICache，避免取到陈旧指令
            logic m0_icache_invalidate;

            assign m0_icache_invalidate = 
                m1_fabric_axi_awvalid &&
                (m1_fabric_axi_awaddr[C_AXI_ADDR_WIDTH-1:SRAM_ADDR_WIDTH_L] ==
                 SRAM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:SRAM_ADDR_WIDTH_L]);

            // M0 只读指令缓存：CACHE 窗口限定为统一总线 SRAM
            axi_lite_cache #(
                .ENABLE_CACHE          (1'b1),
                .READ_ONLY             (1'b1),
                .CACHE_WAYS            (ICACHE_WAYS),
                .CACHE_ENTRIES         (ICACHE_ENTRIES),
                .READ_OUTSTANDING_DEPTH(ICACHE_OUTSTANDING_DEPTH),
                .ENABLE_READ_PREFETCH  (ICACHE_PREFETCH),
                .C_AXI_DATA_WIDTH      (C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH      (C_AXI_ADDR_WIDTH),
                .C_AXI_ID_WIDTH        (C_AXI_ID_WIDTH),
                .CACHE_ADDR_WIDTH      (SRAM_ADDR_WIDTH_L),
                .CACHE_BASE_ADDR       (SRAM_BASE_ADDR_L)
            ) u_m0_axi_icache (
                .clk          (clk),
                .rst_n        (rst_n),
                .invalidate_i (m0_icache_invalidate),
                .S_AXI_AWID   ('0), .S_AXI_AWADDR ('0), .S_AXI_AWLEN('0),
                .S_AXI_AWSIZE ('0), .S_AXI_AWBURST('0), .S_AXI_AWLOCK(1'b0),
                .S_AXI_AWCACHE('0), .S_AXI_AWQOS('0),
                .S_AXI_AWPROT (3'b000),
                .S_AXI_AWVALID(1'b0),
                .S_AXI_AWREADY(),
                .S_AXI_WDATA  ('0), .S_AXI_WLAST(1'b1),
                .S_AXI_WSTRB  ('0),
                .S_AXI_WVALID (1'b0),
                .S_AXI_WREADY (),
                .S_AXI_BID    (), .S_AXI_BRESP  (),
                .S_AXI_BVALID (),
                .S_AXI_BREADY (),
                .S_AXI_ARID   (M0_AXI_ARID), .S_AXI_ARADDR (M0_AXI_ARADDR),
                .S_AXI_ARLEN  (M0_AXI_ARLEN), .S_AXI_ARSIZE(M0_AXI_ARSIZE),
                .S_AXI_ARBURST(M0_AXI_ARBURST), .S_AXI_ARLOCK(M0_AXI_ARLOCK),
                .S_AXI_ARCACHE(M0_AXI_ARCACHE), .S_AXI_ARQOS(M0_AXI_ARQOS),
                .S_AXI_ARPROT (M0_AXI_ARPROT),
                .S_AXI_ARVALID(M0_AXI_ARVALID),
                .S_AXI_ARREADY(M0_AXI_ARREADY),
                .S_AXI_RID    (M0_AXI_RID), .S_AXI_RDATA(M0_AXI_RDATA),
                .S_AXI_RRESP  (M0_AXI_RRESP),
                .S_AXI_RLAST  (M0_AXI_RLAST),
                .S_AXI_RVALID (M0_AXI_RVALID),
                .S_AXI_RREADY (M0_AXI_RREADY),
                .M_AXI_AWID   (), .M_AXI_AWADDR (), .M_AXI_AWLEN(),
                .M_AXI_AWSIZE (), .M_AXI_AWBURST(), .M_AXI_AWLOCK(),
                .M_AXI_AWCACHE(), .M_AXI_AWQOS(),
                .M_AXI_AWPROT (),
                .M_AXI_AWVALID(),
                .M_AXI_AWREADY(1'b0),
                .M_AXI_WDATA  (), .M_AXI_WLAST(),
                .M_AXI_WSTRB  (),
                .M_AXI_WVALID (),
                .M_AXI_WREADY (1'b0),
                .M_AXI_BID    ('0), .M_AXI_BRESP(2'b00),
                .M_AXI_BVALID (1'b0),
                .M_AXI_BREADY (),
                .M_AXI_ARID   (m0_cache_axi_arid), .M_AXI_ARADDR(m0_cache_axi_araddr),
                .M_AXI_ARLEN  (m0_cache_axi_arlen), .M_AXI_ARSIZE(m0_cache_axi_arsize),
                .M_AXI_ARBURST(m0_cache_axi_arburst), .M_AXI_ARLOCK(m0_cache_axi_arlock),
                .M_AXI_ARCACHE(m0_cache_axi_arcache), .M_AXI_ARQOS(m0_cache_axi_arqos),
                .M_AXI_ARPROT (m0_cache_axi_arprot),
                .M_AXI_ARVALID(m0_cache_axi_arvalid),
                .M_AXI_ARREADY(m0_cache_axi_arready),
                .M_AXI_RID    (m0_cache_axi_rid), .M_AXI_RDATA(m0_cache_axi_rdata),
                .M_AXI_RRESP  (m0_cache_axi_rresp),
                .M_AXI_RLAST  (m0_cache_axi_rlast),
                .M_AXI_RVALID (m0_cache_axi_rvalid),
                .M_AXI_RREADY (m0_cache_axi_rready)
            );

            axi_full_read_pingpong #(
                .C_AXI_ID_WIDTH  (C_AXI_ID_WIDTH),
                .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
                .STAGES          (AXI_PINGPONG_MASTER_STAGES)
            ) u_m0_axi_pingpong (
                .clk          (clk),
                .rst_n        (rst_n),
                .S_AXI_ARID(m0_cache_axi_arid), .S_AXI_ARADDR(m0_cache_axi_araddr),
                .S_AXI_ARLEN(m0_cache_axi_arlen), .S_AXI_ARSIZE(m0_cache_axi_arsize),
                .S_AXI_ARBURST(m0_cache_axi_arburst), .S_AXI_ARLOCK(m0_cache_axi_arlock),
                .S_AXI_ARCACHE(m0_cache_axi_arcache), .S_AXI_ARQOS(m0_cache_axi_arqos),
                .S_AXI_ARPROT (m0_cache_axi_arprot),
                .S_AXI_ARVALID(m0_cache_axi_arvalid),
                .S_AXI_ARREADY(m0_cache_axi_arready),
                .S_AXI_RID(m0_cache_axi_rid), .S_AXI_RDATA(m0_cache_axi_rdata),
                .S_AXI_RRESP  (m0_cache_axi_rresp),
                .S_AXI_RLAST(m0_cache_axi_rlast),
                .S_AXI_RVALID (m0_cache_axi_rvalid),
                .S_AXI_RREADY (m0_cache_axi_rready),
                .M_AXI_ARID(m0_fabric_axi_arid), .M_AXI_ARADDR(m0_fabric_axi_araddr),
                .M_AXI_ARLEN(m0_fabric_axi_arlen), .M_AXI_ARSIZE(m0_fabric_axi_arsize),
                .M_AXI_ARBURST(m0_fabric_axi_arburst), .M_AXI_ARLOCK(m0_fabric_axi_arlock),
                .M_AXI_ARCACHE(m0_fabric_axi_arcache), .M_AXI_ARQOS(m0_fabric_axi_arqos),
                .M_AXI_ARPROT (m0_fabric_axi_arprot),
                .M_AXI_ARVALID(m0_fabric_axi_arvalid),
                .M_AXI_ARREADY(m0_fabric_axi_arready),
                .M_AXI_RID(m0_fabric_axi_rid), .M_AXI_RDATA(m0_fabric_axi_rdata),
                .M_AXI_RRESP  (m0_fabric_axi_rresp),
                .M_AXI_RLAST(m0_fabric_axi_rlast),
                .M_AXI_RVALID (m0_fabric_axi_rvalid),
                .M_AXI_RREADY (m0_fabric_axi_rready)
            );
        end else begin : gen_m0_legacy_ingress
            // 未启用 ICache 时直接接入主端乒乓边界
            axi_full_read_pingpong #(
                .C_AXI_ID_WIDTH  (C_AXI_ID_WIDTH),
                .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
                .STAGES          (AXI_PINGPONG_MASTER_STAGES)
            ) u_m0_axi_pingpong (
                .clk          (clk),
                .rst_n        (rst_n),
                .S_AXI_ARID(M0_AXI_ARID), .S_AXI_ARADDR(M0_AXI_ARADDR),
                .S_AXI_ARLEN(M0_AXI_ARLEN), .S_AXI_ARSIZE(M0_AXI_ARSIZE),
                .S_AXI_ARBURST(M0_AXI_ARBURST), .S_AXI_ARLOCK(M0_AXI_ARLOCK),
                .S_AXI_ARCACHE(M0_AXI_ARCACHE), .S_AXI_ARQOS(M0_AXI_ARQOS),
                .S_AXI_ARPROT (M0_AXI_ARPROT),
                .S_AXI_ARVALID(M0_AXI_ARVALID),
                .S_AXI_ARREADY(M0_AXI_ARREADY),
                .S_AXI_RID(M0_AXI_RID), .S_AXI_RDATA(M0_AXI_RDATA),
                .S_AXI_RRESP  (M0_AXI_RRESP),
                .S_AXI_RLAST(M0_AXI_RLAST),
                .S_AXI_RVALID (M0_AXI_RVALID),
                .S_AXI_RREADY (M0_AXI_RREADY),
                .M_AXI_ARID(m0_fabric_axi_arid), .M_AXI_ARADDR(m0_fabric_axi_araddr),
                .M_AXI_ARLEN(m0_fabric_axi_arlen), .M_AXI_ARSIZE(m0_fabric_axi_arsize),
                .M_AXI_ARBURST(m0_fabric_axi_arburst), .M_AXI_ARLOCK(m0_fabric_axi_arlock),
                .M_AXI_ARCACHE(m0_fabric_axi_arcache), .M_AXI_ARQOS(m0_fabric_axi_arqos),
                .M_AXI_ARPROT (m0_fabric_axi_arprot),
                .M_AXI_ARVALID(m0_fabric_axi_arvalid),
                .M_AXI_ARREADY(m0_fabric_axi_arready),
                .M_AXI_RID(m0_fabric_axi_rid), .M_AXI_RDATA(m0_fabric_axi_rdata),
                .M_AXI_RRESP  (m0_fabric_axi_rresp),
                .M_AXI_RLAST(m0_fabric_axi_rlast),
                .M_AXI_RVALID (m0_fabric_axi_rvalid),
                .M_AXI_RREADY (m0_fabric_axi_rready)
            );
        end
    endgenerate

    // M1 的 DCache 仅缓存统一总线 SRAM（0x8000_0000）；ITCM/DTCM/BootROM/外设自动非缓存旁路
    axi_lite_cache #(
        .ENABLE_CACHE          (ENABLE_DCACHE),
        .READ_ONLY             (1'b0),
        .CACHE_WAYS            (DCACHE_WAYS),
        .CACHE_ENTRIES         (DCACHE_ENTRIES),
        .READ_OUTSTANDING_DEPTH(DCACHE_OUTSTANDING_DEPTH),
        .ENABLE_READ_PREFETCH  (DCACHE_PREFETCH),
        .C_AXI_DATA_WIDTH      (C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH      (C_AXI_ADDR_WIDTH),
        .C_AXI_ID_WIDTH        (C_AXI_ID_WIDTH),
        .CACHE_ADDR_WIDTH      (SRAM_ADDR_WIDTH_L),
        .CACHE_BASE_ADDR       (SRAM_BASE_ADDR_L)
    ) u_m1_axi_dcache (
        .clk          (clk),
        .rst_n        (rst_n),
        .invalidate_i (1'b0),
        .S_AXI_AWID(M1_AXI_AWID), .S_AXI_AWADDR(M1_AXI_AWADDR),
        .S_AXI_AWLEN(M1_AXI_AWLEN), .S_AXI_AWSIZE(M1_AXI_AWSIZE),
        .S_AXI_AWBURST(M1_AXI_AWBURST), .S_AXI_AWLOCK(M1_AXI_AWLOCK),
        .S_AXI_AWCACHE(M1_AXI_AWCACHE), .S_AXI_AWQOS(M1_AXI_AWQOS),
        .S_AXI_AWPROT (M1_AXI_AWPROT),
        .S_AXI_AWVALID(M1_AXI_AWVALID),
        .S_AXI_AWREADY(M1_AXI_AWREADY),
        .S_AXI_WDATA(M1_AXI_WDATA), .S_AXI_WLAST(M1_AXI_WLAST),
        .S_AXI_WSTRB  (M1_AXI_WSTRB),
        .S_AXI_WVALID (M1_AXI_WVALID),
        .S_AXI_WREADY (M1_AXI_WREADY),
        .S_AXI_BID(M1_AXI_BID), .S_AXI_BRESP(M1_AXI_BRESP),
        .S_AXI_BVALID (M1_AXI_BVALID),
        .S_AXI_BREADY (M1_AXI_BREADY),
        .S_AXI_ARID(M1_AXI_ARID), .S_AXI_ARADDR(M1_AXI_ARADDR),
        .S_AXI_ARLEN(M1_AXI_ARLEN), .S_AXI_ARSIZE(M1_AXI_ARSIZE),
        .S_AXI_ARBURST(M1_AXI_ARBURST), .S_AXI_ARLOCK(M1_AXI_ARLOCK),
        .S_AXI_ARCACHE(M1_AXI_ARCACHE), .S_AXI_ARQOS(M1_AXI_ARQOS),
        .S_AXI_ARPROT (M1_AXI_ARPROT),
        .S_AXI_ARVALID(M1_AXI_ARVALID),
        .S_AXI_ARREADY(M1_AXI_ARREADY),
        .S_AXI_RID(M1_AXI_RID), .S_AXI_RDATA(M1_AXI_RDATA),
        .S_AXI_RRESP  (M1_AXI_RRESP),
        .S_AXI_RLAST(M1_AXI_RLAST),
        .S_AXI_RVALID (M1_AXI_RVALID),
        .S_AXI_RREADY (M1_AXI_RREADY),
        .M_AXI_AWID(m1_cache_axi_awid), .M_AXI_AWADDR(m1_cache_axi_awaddr),
        .M_AXI_AWLEN(m1_cache_axi_awlen), .M_AXI_AWSIZE(m1_cache_axi_awsize),
        .M_AXI_AWBURST(m1_cache_axi_awburst), .M_AXI_AWLOCK(m1_cache_axi_awlock),
        .M_AXI_AWCACHE(m1_cache_axi_awcache), .M_AXI_AWQOS(m1_cache_axi_awqos),
        .M_AXI_AWPROT (m1_cache_axi_awprot),
        .M_AXI_AWVALID(m1_cache_axi_awvalid),
        .M_AXI_AWREADY(m1_cache_axi_awready),
        .M_AXI_WDATA(m1_cache_axi_wdata), .M_AXI_WLAST(m1_cache_axi_wlast),
        .M_AXI_WSTRB  (m1_cache_axi_wstrb),
        .M_AXI_WVALID (m1_cache_axi_wvalid),
        .M_AXI_WREADY (m1_cache_axi_wready),
        .M_AXI_BID(m1_cache_axi_bid), .M_AXI_BRESP(m1_cache_axi_bresp),
        .M_AXI_BVALID (m1_cache_axi_bvalid),
        .M_AXI_BREADY (m1_cache_axi_bready),
        .M_AXI_ARID(m1_cache_axi_arid), .M_AXI_ARADDR(m1_cache_axi_araddr),
        .M_AXI_ARLEN(m1_cache_axi_arlen), .M_AXI_ARSIZE(m1_cache_axi_arsize),
        .M_AXI_ARBURST(m1_cache_axi_arburst), .M_AXI_ARLOCK(m1_cache_axi_arlock),
        .M_AXI_ARCACHE(m1_cache_axi_arcache), .M_AXI_ARQOS(m1_cache_axi_arqos),
        .M_AXI_ARPROT (m1_cache_axi_arprot),
        .M_AXI_ARVALID(m1_cache_axi_arvalid),
        .M_AXI_ARREADY(m1_cache_axi_arready),
        .M_AXI_RID(m1_cache_axi_rid), .M_AXI_RDATA(m1_cache_axi_rdata),
        .M_AXI_RRESP  (m1_cache_axi_rresp),
        .M_AXI_RLAST(m1_cache_axi_rlast),
        .M_AXI_RVALID (m1_cache_axi_rvalid),
        .M_AXI_RREADY (m1_cache_axi_rready)
    );

    // M1 主端入口乒乓缓冲
    axi_full_pingpong #(
        .C_AXI_ID_WIDTH  (C_AXI_ID_WIDTH),
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
        .STAGES          (AXI_PINGPONG_MASTER_STAGES)
    ) u_m1_axi_pingpong (
        .clk          (clk),
        .rst_n        (rst_n),
        .S_AXI_AWID(m1_cache_axi_awid), .S_AXI_AWADDR(m1_cache_axi_awaddr),
        .S_AXI_AWLEN(m1_cache_axi_awlen), .S_AXI_AWSIZE(m1_cache_axi_awsize),
        .S_AXI_AWBURST(m1_cache_axi_awburst), .S_AXI_AWLOCK(m1_cache_axi_awlock),
        .S_AXI_AWCACHE(m1_cache_axi_awcache), .S_AXI_AWQOS(m1_cache_axi_awqos),
        .S_AXI_AWPROT (m1_cache_axi_awprot),
        .S_AXI_AWVALID(m1_cache_axi_awvalid),
        .S_AXI_AWREADY(m1_cache_axi_awready),
        .S_AXI_WDATA(m1_cache_axi_wdata), .S_AXI_WLAST(m1_cache_axi_wlast),
        .S_AXI_WSTRB  (m1_cache_axi_wstrb),
        .S_AXI_WVALID (m1_cache_axi_wvalid),
        .S_AXI_WREADY (m1_cache_axi_wready),
        .S_AXI_BID(m1_cache_axi_bid), .S_AXI_BRESP(m1_cache_axi_bresp),
        .S_AXI_BVALID (m1_cache_axi_bvalid),
        .S_AXI_BREADY (m1_cache_axi_bready),
        .S_AXI_ARID(m1_cache_axi_arid), .S_AXI_ARADDR(m1_cache_axi_araddr),
        .S_AXI_ARLEN(m1_cache_axi_arlen), .S_AXI_ARSIZE(m1_cache_axi_arsize),
        .S_AXI_ARBURST(m1_cache_axi_arburst), .S_AXI_ARLOCK(m1_cache_axi_arlock),
        .S_AXI_ARCACHE(m1_cache_axi_arcache), .S_AXI_ARQOS(m1_cache_axi_arqos),
        .S_AXI_ARPROT (m1_cache_axi_arprot),
        .S_AXI_ARVALID(m1_cache_axi_arvalid),
        .S_AXI_ARREADY(m1_cache_axi_arready),
        .S_AXI_RID(m1_cache_axi_rid), .S_AXI_RDATA(m1_cache_axi_rdata),
        .S_AXI_RRESP  (m1_cache_axi_rresp),
        .S_AXI_RLAST(m1_cache_axi_rlast),
        .S_AXI_RVALID (m1_cache_axi_rvalid),
        .S_AXI_RREADY (m1_cache_axi_rready),
        .M_AXI_AWID(m1_fabric_axi_awid), .M_AXI_AWADDR(m1_fabric_axi_awaddr),
        .M_AXI_AWLEN(m1_fabric_axi_awlen), .M_AXI_AWSIZE(m1_fabric_axi_awsize),
        .M_AXI_AWBURST(m1_fabric_axi_awburst), .M_AXI_AWLOCK(m1_fabric_axi_awlock),
        .M_AXI_AWCACHE(m1_fabric_axi_awcache), .M_AXI_AWQOS(m1_fabric_axi_awqos),
        .M_AXI_AWPROT (m1_fabric_axi_awprot),
        .M_AXI_AWVALID(m1_fabric_axi_awvalid),
        .M_AXI_AWREADY(m1_fabric_axi_awready),
        .M_AXI_WDATA(m1_fabric_axi_wdata), .M_AXI_WLAST(m1_fabric_axi_wlast),
        .M_AXI_WSTRB  (m1_fabric_axi_wstrb),
        .M_AXI_WVALID (m1_fabric_axi_wvalid),
        .M_AXI_WREADY (m1_fabric_axi_wready),
        .M_AXI_BID(m1_fabric_axi_bid), .M_AXI_BRESP(m1_fabric_axi_bresp),
        .M_AXI_BVALID (m1_fabric_axi_bvalid),
        .M_AXI_BREADY (m1_fabric_axi_bready),
        .M_AXI_ARID(m1_fabric_axi_arid), .M_AXI_ARADDR(m1_fabric_axi_araddr),
        .M_AXI_ARLEN(m1_fabric_axi_arlen), .M_AXI_ARSIZE(m1_fabric_axi_arsize),
        .M_AXI_ARBURST(m1_fabric_axi_arburst), .M_AXI_ARLOCK(m1_fabric_axi_arlock),
        .M_AXI_ARCACHE(m1_fabric_axi_arcache), .M_AXI_ARQOS(m1_fabric_axi_arqos),
        .M_AXI_ARPROT (m1_fabric_axi_arprot),
        .M_AXI_ARVALID(m1_fabric_axi_arvalid),
        .M_AXI_ARREADY(m1_fabric_axi_arready),
        .M_AXI_RID(m1_fabric_axi_rid), .M_AXI_RDATA(m1_fabric_axi_rdata),
        .M_AXI_RRESP  (m1_fabric_axi_rresp),
        .M_AXI_RLAST(m1_fabric_axi_rlast),
        .M_AXI_RVALID (m1_fabric_axi_rvalid),
        .M_AXI_RREADY (m1_fabric_axi_rready)
    );

    // -------------------------------------------------------------------------
    // 静态地址译码：M0（SRAM / BootROM / DECERR）、M1（10 路从端 / DECERR）、M2（SRAM / DTCM）
    // -------------------------------------------------------------------------
    // 将 [31:0] 按 6-bit 分组平衡比较，使 12~20 位前缀比较稳定收敛至 2 级 LUT6；
    // 当 C_AXI_ADDR_WIDTH > 32（RV64）时自动校验高 32 位前缀，保持 RV32/RV64 统一无告警。
    function automatic logic addr_match_window(
        input logic [C_AXI_ADDR_WIDTH-1:0] addr,
        input logic [C_AXI_ADDR_WIDTH-1:0] base,
        input int unsigned                 width
    );
        logic [C_AXI_ADDR_WIDTH-1:0] mask;
        logic [C_AXI_ADDR_WIDTH-1:0] diff;
        logic                        lo_match;
        logic                        hi_match;
        begin
            mask     = ({C_AXI_ADDR_WIDTH{1'b1}} << width);
            diff     = (addr ^ base) & mask;
            lo_match = (diff[31:26] == 6'd0) &&
                       (diff[25:20] == 6'd0) &&
                       (diff[19:14] == 6'd0) &&
                       (diff[13:8]  == 6'd0) &&
                       (diff[7:0]   == 8'd0);
            hi_match = (C_AXI_ADDR_WIDTH <= 32) ? 1'b1 :
                       ((diff >> ((C_AXI_ADDR_WIDTH > 32) ? 32 : 0)) == '0);
            addr_match_window = lo_match && hi_match;
        end
    endfunction

    // M0（取指只读主端）读地址窗口译码
    logic is_m0_sram_r;
    logic is_m0_bootrom_r;
    logic is_m0_decerr_r;

    assign is_m0_sram_r    = addr_match_window(m0_fabric_axi_araddr, SRAM_BASE_ADDR_L,    SRAM_ADDR_WIDTH_L);
    assign is_m0_bootrom_r = addr_match_window(m0_fabric_axi_araddr, BOOTROM_BASE_ADDR_L, BOOTROM_ADDR_WIDTH_L);
    assign is_m0_decerr_r  = !is_m0_sram_r && !is_m0_bootrom_r;

    // M1（数据与系统读写主端）读地址窗口译码
    logic is_m1_sram_r;
    logic is_m1_bootrom_r;
    logic is_m1_itcm_r;
    logic is_m1_dtcm_r;
    logic is_m1_dm_r;
    logic is_m1_apb_r;
    logic is_m1_clint_r;
    logic is_m1_plic_r;
    logic is_m1_npu_r;
    logic is_m1_ddr_r;
    logic is_m1_decerr_r;

    assign is_m1_sram_r    = addr_match_window(m1_fabric_axi_araddr, SRAM_BASE_ADDR_L,    SRAM_ADDR_WIDTH_L);
    assign is_m1_bootrom_r = addr_match_window(m1_fabric_axi_araddr, BOOTROM_BASE_ADDR_L, BOOTROM_ADDR_WIDTH_L);
    assign is_m1_itcm_r    = addr_match_window(m1_fabric_axi_araddr, ITCM_BASE_ADDR_L,    ITCM_ADDR_WIDTH_L);
    assign is_m1_dtcm_r    = addr_match_window(m1_fabric_axi_araddr, DTCM_BASE_ADDR_L,    DTCM_ADDR_WIDTH_L);
    assign is_m1_dm_r      = ENABLE_DM_AXI && HAS_DM_L &&
                           addr_match_window(m1_fabric_axi_araddr, DM_BASE_ADDR_L,      DM_ADDR_WIDTH_L);
    assign is_m1_apb_r     = addr_match_window(m1_fabric_axi_araddr, APB_BASE_ADDR_L,     APB_ADDR_WIDTH_L);
    assign is_m1_clint_r   = addr_match_window(m1_fabric_axi_araddr, CLINT_BASE_ADDR_L,   CLINT_ADDR_WIDTH_L);
    assign is_m1_plic_r    = addr_match_window(m1_fabric_axi_araddr, PLIC_BASE_ADDR_L,    PLIC_ADDR_WIDTH_L);
    assign is_m1_npu_r     = ENABLE_NPU_AXI &&
                           addr_match_window(m1_fabric_axi_araddr, NPU_BASE_ADDR,       NPU_ADDR_WIDTH);
    assign is_m1_ddr_r     = ENABLE_DDR_SIM &&
                           (m1_fabric_axi_araddr >= DDR_SIM_BASE_ADDR) &&
                           ((m1_fabric_axi_araddr - DDR_SIM_BASE_ADDR) < DDR_SIM_SIZE_BYTES);
    assign is_m1_decerr_r  = !is_m1_sram_r && !is_m1_bootrom_r && !is_m1_itcm_r &&
                           !is_m1_dtcm_r && !is_m1_dm_r && !is_m1_apb_r &&
                           !is_m1_clint_r && !is_m1_plic_r && !is_m1_npu_r && !is_m1_ddr_r;

    // M1（数据与系统读写主端）写地址窗口译码
    logic is_m1_sram_w;
    logic is_m1_bootrom_w;
    logic is_m1_itcm_w;
    logic is_m1_dtcm_w;
    logic is_m1_dm_w;
    logic is_m1_apb_w;
    logic is_m1_clint_w;
    logic is_m1_plic_w;
    logic is_m1_npu_w;
    logic is_m1_ddr_w;
    logic is_m1_decerr_w;

    assign is_m1_sram_w    = addr_match_window(m1_fabric_axi_awaddr, SRAM_BASE_ADDR_L,    SRAM_ADDR_WIDTH_L);
    assign is_m1_bootrom_w = addr_match_window(m1_fabric_axi_awaddr, BOOTROM_BASE_ADDR_L, BOOTROM_ADDR_WIDTH_L);
    assign is_m1_itcm_w    = addr_match_window(m1_fabric_axi_awaddr, ITCM_BASE_ADDR_L,    ITCM_ADDR_WIDTH_L);
    assign is_m1_dtcm_w    = addr_match_window(m1_fabric_axi_awaddr, DTCM_BASE_ADDR_L,    DTCM_ADDR_WIDTH_L);
    assign is_m1_dm_w      = ENABLE_DM_AXI && HAS_DM_L &&
                           addr_match_window(m1_fabric_axi_awaddr, DM_BASE_ADDR_L,      DM_ADDR_WIDTH_L);
    assign is_m1_apb_w     = addr_match_window(m1_fabric_axi_awaddr, APB_BASE_ADDR_L,     APB_ADDR_WIDTH_L);
    assign is_m1_clint_w   = addr_match_window(m1_fabric_axi_awaddr, CLINT_BASE_ADDR_L,   CLINT_ADDR_WIDTH_L);
    assign is_m1_plic_w    = addr_match_window(m1_fabric_axi_awaddr, PLIC_BASE_ADDR_L,    PLIC_ADDR_WIDTH_L);
    assign is_m1_npu_w     = ENABLE_NPU_AXI &&
                           addr_match_window(m1_fabric_axi_awaddr, NPU_BASE_ADDR,       NPU_ADDR_WIDTH);
    assign is_m1_ddr_w     = ENABLE_DDR_SIM &&
                           (m1_fabric_axi_awaddr >= DDR_SIM_BASE_ADDR) &&
                           ((m1_fabric_axi_awaddr - DDR_SIM_BASE_ADDR) < DDR_SIM_SIZE_BYTES);
    assign is_m1_decerr_w  = !is_m1_sram_w && !is_m1_bootrom_w && !is_m1_itcm_w &&
                           !is_m1_dtcm_w && !is_m1_dm_w && !is_m1_apb_w &&
                           !is_m1_clint_w && !is_m1_plic_w && !is_m1_npu_w && !is_m1_ddr_w;

    // M2（NPU DMA 主端）读/写地址窗口译码（仅访问 SRAM 与 DTCM）
    logic is_m2_sram_r;
    logic is_m2_sram_w;
    logic is_m2_dtcm_r;
    logic is_m2_dtcm_w;

    assign is_m2_sram_r    = ENABLE_NPU_AXI &&
                           addr_match_window(M2_AXI_ARADDR, SRAM_BASE_ADDR_L, SRAM_ADDR_WIDTH_L);
    assign is_m2_sram_w    = ENABLE_NPU_AXI &&
                           addr_match_window(M2_AXI_AWADDR, SRAM_BASE_ADDR_L, SRAM_ADDR_WIDTH_L);
    assign is_m2_dtcm_r    = ENABLE_NPU_AXI &&
                           addr_match_window(M2_AXI_ARADDR, DTCM_BASE_ADDR_L, DTCM_ADDR_WIDTH_L);
    assign is_m2_dtcm_w    = ENABLE_NPU_AXI &&
                           addr_match_window(M2_AXI_AWADDR, DTCM_BASE_ADDR_L, DTCM_ADDR_WIDTH_L);

    // -------------------------------------------------------------------------
    // 请求、授权与选择信号声明
    // -------------------------------------------------------------------------
    logic m0_has_sram_ar_req;
    logic m0_has_bootrom_ar_req;
    logic m0_sram_ar_grant;
    logic m0_bootrom_ar_grant;
    logic m0_decerr_ar_grant;

    logic m1_has_sram_ar_req;
    logic m1_has_bootrom_ar_req;
    logic m1_has_itcm_ar_req;
    logic m1_has_dtcm_ar_req;
    logic m1_has_dm_ar_req;
    logic m1_has_apb_ar_req;
    logic m1_has_clint_ar_req;
    logic m1_has_plic_ar_req;
    logic m1_has_npu_ar_req;
    logic m1_has_ddr_ar_req;

    logic m1_sram_ar_grant;
    logic m1_bootrom_ar_grant;
    logic m1_itcm_ar_grant;
    logic m1_dtcm_ar_grant;
    logic m1_dm_ar_grant;
    logic m1_apb_ar_grant;
    logic m1_clint_ar_grant;
    logic m1_plic_ar_grant;
    logic m1_npu_ar_grant;
    logic m1_ddr_ar_grant;
    logic m1_decerr_ar_grant;

    logic m0_select_sram_r;
    logic m0_select_bootrom_r;
    logic m1_select_sram_r;
    logic m1_select_sram_r_ctrl;
    logic m1_select_bootrom_r;
    logic m1_select_itcm_r;
    logic m1_select_dtcm_r;
    logic m1_select_dm_r;
    logic m1_select_apb_r;
    logic m1_select_clint_r;
    logic m1_select_plic_r;
    logic m1_select_npu_r;
    logic m1_select_ddr_r;

    logic m0_sram_rready;
    logic m0_bootrom_rready;
    logic m1_sram_rready;
    logic m1_bootrom_rready;
    logic m1_itcm_rready;
    logic m1_dtcm_rready;
    logic m1_dm_rready;
    logic m1_apb_rready;
    logic m1_clint_rready;
    logic m1_plic_rready;
    logic m1_npu_rready;
    logic m1_ddr_rready;

    logic m1_has_sram_aw_req;
    logic m1_has_bootrom_aw_req;
    logic m1_has_itcm_aw_req;
    logic m1_has_dtcm_aw_req;
    logic m1_has_dm_aw_req;
    logic m1_has_apb_aw_req;
    logic m1_has_clint_aw_req;
    logic m1_has_plic_aw_req;
    logic m1_has_npu_aw_req;
    logic m1_has_ddr_aw_req;

    logic m1_sram_aw_grant;
    logic m1_bootrom_aw_grant;
    logic m1_itcm_aw_grant;
    logic m1_dtcm_aw_grant;
    logic m1_dm_aw_grant;
    logic m1_apb_aw_grant;
    logic m1_clint_aw_grant;
    logic m1_plic_aw_grant;
    logic m1_npu_aw_grant;
    logic m1_ddr_aw_grant;
    logic m1_decerr_aw_grant;

    logic m1_select_sram_w;
    logic m1_select_bootrom_w;
    logic m1_select_itcm_w;
    logic m1_select_dtcm_w;
    logic m1_select_dm_w;
    logic m1_select_apb_w;
    logic m1_select_clint_w;
    logic m1_select_plic_w;
    logic m1_select_npu_w;
    logic m1_select_ddr_w;

    logic m1_select_sram_b;
    logic m1_select_bootrom_b;
    logic m1_select_itcm_b;
    logic m1_select_dtcm_b;
    logic m1_select_dm_b;
    logic m1_select_apb_b;
    logic m1_select_clint_b;
    logic m1_select_plic_b;
    logic m1_select_npu_b;
    logic m1_select_ddr_b;

    // -------------------------------------------------------------------------
    // 在途事务计数器（M0：SRAM/BootROM；M1：10 路从端 R/W/B）
    // -------------------------------------------------------------------------
    logic [3:0] m0_sram_r_outstanding_cnt;
    logic [3:0] m0_bootrom_r_outstanding_cnt;

    logic [3:0] m1_sram_r_outstanding_cnt;
    logic [3:0] m1_bootrom_r_outstanding_cnt;
    logic [3:0] m1_itcm_r_outstanding_cnt;
    logic [3:0] m1_dtcm_r_outstanding_cnt;
    logic [3:0] m1_dm_r_outstanding_cnt;
    logic [3:0] m1_apb_r_outstanding_cnt;
    logic [3:0] m1_clint_r_outstanding_cnt;
    logic [3:0] m1_plic_r_outstanding_cnt;
    logic [3:0] m1_npu_r_outstanding_cnt;
    logic [3:0] m1_ddr_r_outstanding_cnt;

    logic m0_has_active_sram_r;
    logic m0_has_active_bootrom_r;

    assign m0_has_active_sram_r    = m0_sram_r_outstanding_cnt > 0;
    assign m0_has_active_bootrom_r = m0_bootrom_r_outstanding_cnt > 0;

    logic m1_has_active_sram_r;
    logic m1_has_active_bootrom_r;
    logic m1_has_active_itcm_r;
    logic m1_has_active_dtcm_r;
    logic m1_has_active_dm_r;
    logic m1_has_active_apb_r;
    logic m1_has_active_clint_r;
    logic m1_has_active_plic_r;
    logic m1_has_active_npu_r;
    logic m1_has_active_ddr_r;

    assign m1_has_active_sram_r    = m1_sram_r_outstanding_cnt > 0;
    assign m1_has_active_bootrom_r = m1_bootrom_r_outstanding_cnt > 0;
    assign m1_has_active_itcm_r    = m1_itcm_r_outstanding_cnt > 0;
    assign m1_has_active_dtcm_r    = m1_dtcm_r_outstanding_cnt > 0;
    assign m1_has_active_dm_r      = m1_dm_r_outstanding_cnt > 0;
    assign m1_has_active_apb_r     = m1_apb_r_outstanding_cnt > 0;
    assign m1_has_active_clint_r   = m1_clint_r_outstanding_cnt > 0;
    assign m1_has_active_plic_r    = m1_plic_r_outstanding_cnt > 0;
    assign m1_has_active_npu_r     = m1_npu_r_outstanding_cnt > 0;
    assign m1_has_active_ddr_r     = m1_ddr_r_outstanding_cnt > 0;

    // M0 未命中地址 DECERR 响应状态（单事务串行返回 DECERR，防止总线挂死）
    logic                      m0_decerr_r_active_q;
    logic [C_AXI_ID_WIDTH-1:0] m0_decerr_rid_q;
    logic [7:0]                m0_decerr_len_q;

    // -------------------------------------------------------------------------
    // M1 未命中地址 DECERR 响应状态机（读写分离，单事务串行返回 2'b11 DECERR）
    // -------------------------------------------------------------------------
    // 当 M1 访问未映射地址窗口时，互连在清空实体从端在途事务后接管该笔请求：
    //   - 读通道：按 ARLEN 逐拍返回全零数据与 RRESP=DECERR，末拍置位 RLAST；
    //   - 写通道：先接收并吞掉全部 W beat 直至 WLAST，再返回 BRESP=DECERR，防止总线/SBA 挂死。
    logic                      m1_decerr_r_active_q;
    logic [C_AXI_ID_WIDTH-1:0] m1_decerr_rid_q;
    logic [7:0]                m1_decerr_rlen_q;
    logic                      m1_decerr_w_active_q;
    logic                      m1_decerr_b_active_q;
    logic [C_AXI_ID_WIDTH-1:0] m1_decerr_bid_q;
    logic                      m1_decerr_wb_active;
    assign m1_decerr_wb_active = m1_decerr_w_active_q || m1_decerr_b_active_q;

    logic m0_sram_ar_trans;
    logic m0_bootrom_ar_trans;
    logic m0_sram_r_trans;
    logic m0_bootrom_r_trans;

    assign m0_sram_ar_trans    = m0_sram_ar_grant    && sram_xbar_axi_ARREADY;
    assign m0_bootrom_ar_trans = m0_bootrom_ar_grant && bootrom_xbar_axi_ARREADY;
    assign m0_sram_r_trans     = m0_fabric_axi_rvalid && m0_fabric_axi_rready &&
                               m0_fabric_axi_rlast && m0_has_active_sram_r;
    assign m0_bootrom_r_trans  = m0_fabric_axi_rvalid && m0_fabric_axi_rready &&
                               m0_fabric_axi_rlast && m0_has_active_bootrom_r;

    logic m1_sram_ar_trans;
    logic m1_bootrom_ar_trans;
    logic m1_itcm_ar_trans;
    logic m1_dtcm_ar_trans;
    logic m1_dm_ar_trans;
    logic m1_apb_ar_trans;
    logic m1_clint_ar_trans;
    logic m1_plic_ar_trans;
    logic m1_npu_ar_trans;
    logic m1_ddr_ar_trans;

    assign m1_sram_ar_trans    = m1_sram_ar_grant    && sram_xbar_axi_ARREADY;
    assign m1_bootrom_ar_trans = m1_bootrom_ar_grant && bootrom_xbar_axi_ARREADY;
    assign m1_itcm_ar_trans    = m1_itcm_ar_grant    && itcm_xbar_axi_ARREADY;
    assign m1_dtcm_ar_trans    = m1_dtcm_ar_grant    && dtcm_xbar_axi_ARREADY;
    assign m1_dm_ar_trans      = m1_dm_ar_grant      && dm_xbar_axi_ARREADY;
    assign m1_apb_ar_trans     = m1_apb_ar_grant     && om0_xbar_axi_ARREADY;
    assign m1_clint_ar_trans   = m1_clint_ar_grant   && om1_xbar_axi_ARREADY;
    assign m1_plic_ar_trans    = m1_plic_ar_grant    && om2_xbar_axi_ARREADY;
    assign m1_npu_ar_trans     = m1_npu_ar_grant     && om3_xbar_axi_ARREADY;
    assign m1_ddr_ar_trans     = m1_ddr_ar_grant     && om4_xbar_axi_ARREADY;

    // 10 位 one-hot 槽位映射：
    // [0]=SRAM, [1]=BOOTROM, [2]=ITCM, [3]=DTCM, [4]=DM,
    // [5]=OM0(APB), [6]=OM1(CLINT), [7]=OM2(PLIC), [8]=OM3(NPU), [9]=DDR_SIM
    logic [9:0] m1_ar_trans_target;

    assign m1_ar_trans_target = {
        m1_ddr_ar_trans, m1_npu_ar_trans, m1_plic_ar_trans, m1_clint_ar_trans, m1_apb_ar_trans,
        m1_dm_ar_trans, m1_dtcm_ar_trans, m1_itcm_ar_trans, m1_bootrom_ar_trans, m1_sram_ar_trans
    };

    // 各从端读完成脉冲直接采用本从端 RVALID，避免经由 10 路 RVALID 合路树回环
    logic m1_sram_r_trans;
    logic m1_bootrom_r_trans;
    logic m1_itcm_r_trans;
    logic m1_dtcm_r_trans;
    logic m1_dm_r_trans;
    logic m1_apb_r_trans;
    logic m1_clint_r_trans;
    logic m1_plic_r_trans;
    logic m1_npu_r_trans;
    logic m1_ddr_r_trans;

    assign m1_sram_r_trans    = sram_xbar_axi_RVALID    && m1_fabric_axi_rready &&
        m1_select_sram_r_ctrl && sram_xbar_axi_RLAST;
    assign m1_bootrom_r_trans = bootrom_xbar_axi_RVALID && m1_fabric_axi_rready &&
        m1_select_bootrom_r && bootrom_xbar_axi_RLAST;
    assign m1_itcm_r_trans    = itcm_xbar_axi_RVALID    && m1_fabric_axi_rready &&
        m1_select_itcm_r    && itcm_xbar_axi_RLAST;
    assign m1_dtcm_r_trans    = dtcm_xbar_axi_RVALID    && m1_fabric_axi_rready &&
        m1_select_dtcm_r    && dtcm_xbar_axi_RLAST;
    assign m1_dm_r_trans      = dm_xbar_axi_RVALID      && m1_fabric_axi_rready &&
        m1_select_dm_r      && dm_xbar_axi_RLAST;
    assign m1_apb_r_trans     = om0_xbar_axi_RVALID     && m1_fabric_axi_rready &&
        m1_select_apb_r     && om0_xbar_axi_RLAST;
    assign m1_clint_r_trans   = om1_xbar_axi_RVALID     && m1_fabric_axi_rready &&
        m1_select_clint_r   && om1_xbar_axi_RLAST;
    assign m1_plic_r_trans    = om2_xbar_axi_RVALID     && m1_fabric_axi_rready &&
        m1_select_plic_r    && om2_xbar_axi_RLAST;
    assign m1_npu_r_trans     = om3_xbar_axi_RVALID     && m1_fabric_axi_rready &&
        m1_select_npu_r     && om3_xbar_axi_RLAST;
    assign m1_ddr_r_trans     = om4_xbar_axi_RVALID     && m1_fabric_axi_rready &&
        m1_select_ddr_r     && om4_xbar_axi_RLAST;

    // 已接受 AW 但尚未完成最后一个 W beat 的写事务计数
    logic [3:0] m1_sram_w_outstanding_cnt;
    logic [3:0] m1_bootrom_w_outstanding_cnt;
    logic [3:0] m1_itcm_w_outstanding_cnt;
    logic [3:0] m1_dtcm_w_outstanding_cnt;
    logic [3:0] m1_dm_w_outstanding_cnt;
    logic [3:0] m1_apb_w_outstanding_cnt;
    logic [3:0] m1_clint_w_outstanding_cnt;
    logic [3:0] m1_plic_w_outstanding_cnt;
    logic [3:0] m1_npu_w_outstanding_cnt;
    logic [3:0] m1_ddr_w_outstanding_cnt;

    logic m1_has_active_sram_w;
    logic m1_has_active_bootrom_w;
    logic m1_has_active_itcm_w;
    logic m1_has_active_dtcm_w;
    logic m1_has_active_dm_w;
    logic m1_has_active_apb_w;
    logic m1_has_active_clint_w;
    logic m1_has_active_plic_w;
    logic m1_has_active_npu_w;
    logic m1_has_active_ddr_w;

    assign m1_has_active_sram_w    = m1_sram_w_outstanding_cnt > 0;
    assign m1_has_active_bootrom_w = m1_bootrom_w_outstanding_cnt > 0;
    assign m1_has_active_itcm_w    = m1_itcm_w_outstanding_cnt > 0;
    assign m1_has_active_dtcm_w    = m1_dtcm_w_outstanding_cnt > 0;
    assign m1_has_active_dm_w      = m1_dm_w_outstanding_cnt > 0;
    assign m1_has_active_apb_w     = m1_apb_w_outstanding_cnt > 0;
    assign m1_has_active_clint_w   = m1_clint_w_outstanding_cnt > 0;
    assign m1_has_active_plic_w    = m1_plic_w_outstanding_cnt > 0;
    assign m1_has_active_npu_w     = m1_npu_w_outstanding_cnt > 0;
    assign m1_has_active_ddr_w     = m1_ddr_w_outstanding_cnt > 0;

    logic m1_sram_aw_trans;
    logic m1_bootrom_aw_trans;
    logic m1_itcm_aw_trans;
    logic m1_dtcm_aw_trans;
    logic m1_dm_aw_trans;
    logic m1_apb_aw_trans;
    logic m1_clint_aw_trans;
    logic m1_plic_aw_trans;
    logic m1_npu_aw_trans;
    logic m1_ddr_aw_trans;

    assign m1_sram_aw_trans    = m1_sram_aw_grant    && sram_xbar_axi_AWREADY;
    assign m1_bootrom_aw_trans = m1_bootrom_aw_grant && bootrom_xbar_axi_AWREADY;
    assign m1_itcm_aw_trans    = m1_itcm_aw_grant    && itcm_xbar_axi_AWREADY;
    assign m1_dtcm_aw_trans    = m1_dtcm_aw_grant    && dtcm_xbar_axi_AWREADY;
    assign m1_dm_aw_trans      = m1_dm_aw_grant      && dm_xbar_axi_AWREADY;
    assign m1_apb_aw_trans     = m1_apb_aw_grant     && om0_xbar_axi_AWREADY;
    assign m1_clint_aw_trans   = m1_clint_aw_grant   && om1_xbar_axi_AWREADY;
    assign m1_plic_aw_trans    = m1_plic_aw_grant    && om2_xbar_axi_AWREADY;
    assign m1_npu_aw_trans     = m1_npu_aw_grant     && om3_xbar_axi_AWREADY;
    assign m1_ddr_aw_trans     = m1_ddr_aw_grant     && om4_xbar_axi_AWREADY;

    logic [9:0] m1_aw_trans_target;

    assign m1_aw_trans_target = {
        m1_ddr_aw_trans, m1_npu_aw_trans, m1_plic_aw_trans, m1_clint_aw_trans, m1_apb_aw_trans,
        m1_dm_aw_trans, m1_dtcm_aw_trans, m1_itcm_aw_trans, m1_bootrom_aw_trans, m1_sram_aw_trans
    };

    logic m1_sram_w_trans;
    logic m1_bootrom_w_trans;
    logic m1_itcm_w_trans;
    logic m1_dtcm_w_trans;
    logic m1_dm_w_trans;
    logic m1_apb_w_trans;
    logic m1_clint_w_trans;
    logic m1_plic_w_trans;
    logic m1_npu_w_trans;
    logic m1_ddr_w_trans;

    assign m1_sram_w_trans    = m1_fabric_axi_wvalid && sram_xbar_axi_WREADY &&
        m1_select_sram_w    && m1_fabric_axi_wlast;
    assign m1_bootrom_w_trans = m1_fabric_axi_wvalid && bootrom_xbar_axi_WREADY &&
        m1_select_bootrom_w && m1_fabric_axi_wlast;
    assign m1_itcm_w_trans    = m1_fabric_axi_wvalid && itcm_xbar_axi_WREADY &&
        m1_select_itcm_w    && m1_fabric_axi_wlast;
    assign m1_dtcm_w_trans    = m1_fabric_axi_wvalid && dtcm_xbar_axi_WREADY &&
        m1_select_dtcm_w    && m1_fabric_axi_wlast;
    assign m1_dm_w_trans      = m1_fabric_axi_wvalid && dm_xbar_axi_WREADY &&
        m1_select_dm_w      && m1_fabric_axi_wlast;
    assign m1_apb_w_trans     = m1_fabric_axi_wvalid && om0_xbar_axi_WREADY &&
        m1_select_apb_w     && m1_fabric_axi_wlast;
    assign m1_clint_w_trans   = m1_fabric_axi_wvalid && om1_xbar_axi_WREADY &&
        m1_select_clint_w   && m1_fabric_axi_wlast;
    assign m1_plic_w_trans    = m1_fabric_axi_wvalid && om2_xbar_axi_WREADY &&
        m1_select_plic_w    && m1_fabric_axi_wlast;
    assign m1_npu_w_trans     = m1_fabric_axi_wvalid && om3_xbar_axi_WREADY &&
        m1_select_npu_w     && m1_fabric_axi_wlast;
    assign m1_ddr_w_trans     = m1_fabric_axi_wvalid && om4_xbar_axi_WREADY &&
        m1_select_ddr_w     && m1_fabric_axi_wlast;

    // 已完成最后一个 W beat 但尚未向 M1 返回 B 响应的写事务计数
    logic [3:0] m1_sram_b_outstanding_cnt;
    logic [3:0] m1_bootrom_b_outstanding_cnt;
    logic [3:0] m1_itcm_b_outstanding_cnt;
    logic [3:0] m1_dtcm_b_outstanding_cnt;
    logic [3:0] m1_dm_b_outstanding_cnt;
    logic [3:0] m1_apb_b_outstanding_cnt;
    logic [3:0] m1_clint_b_outstanding_cnt;
    logic [3:0] m1_plic_b_outstanding_cnt;
    logic [3:0] m1_npu_b_outstanding_cnt;
    logic [3:0] m1_ddr_b_outstanding_cnt;

    logic m1_has_active_sram_b;
    logic m1_has_active_bootrom_b;
    logic m1_has_active_itcm_b;
    logic m1_has_active_dtcm_b;
    logic m1_has_active_dm_b;
    logic m1_has_active_apb_b;
    logic m1_has_active_clint_b;
    logic m1_has_active_plic_b;
    logic m1_has_active_npu_b;
    logic m1_has_active_ddr_b;

    assign m1_has_active_sram_b    = m1_sram_b_outstanding_cnt > 0;
    assign m1_has_active_bootrom_b = m1_bootrom_b_outstanding_cnt > 0;
    assign m1_has_active_itcm_b    = m1_itcm_b_outstanding_cnt > 0;
    assign m1_has_active_dtcm_b    = m1_dtcm_b_outstanding_cnt > 0;
    assign m1_has_active_dm_b      = m1_dm_b_outstanding_cnt > 0;
    assign m1_has_active_apb_b     = m1_apb_b_outstanding_cnt > 0;
    assign m1_has_active_clint_b   = m1_clint_b_outstanding_cnt > 0;
    assign m1_has_active_plic_b    = m1_plic_b_outstanding_cnt > 0;
    assign m1_has_active_npu_b     = m1_npu_b_outstanding_cnt > 0;
    assign m1_has_active_ddr_b     = m1_ddr_b_outstanding_cnt > 0;

    logic m1_sram_b_trans;
    logic m1_bootrom_b_trans;
    logic m1_itcm_b_trans;
    logic m1_dtcm_b_trans;
    logic m1_dm_b_trans;
    logic m1_apb_b_trans;
    logic m1_clint_b_trans;
    logic m1_plic_b_trans;
    logic m1_npu_b_trans;
    logic m1_ddr_b_trans;

    assign m1_sram_b_trans    = sram_xbar_axi_BVALID    && m1_fabric_axi_bready && m1_select_sram_b;
    assign m1_bootrom_b_trans = bootrom_xbar_axi_BVALID && m1_fabric_axi_bready && m1_select_bootrom_b;
    assign m1_itcm_b_trans    = itcm_xbar_axi_BVALID    && m1_fabric_axi_bready && m1_select_itcm_b;
    assign m1_dtcm_b_trans    = dtcm_xbar_axi_BVALID    && m1_fabric_axi_bready && m1_select_dtcm_b;
    assign m1_dm_b_trans      = dm_xbar_axi_BVALID      && m1_fabric_axi_bready && m1_select_dm_b;
    assign m1_apb_b_trans     = om0_xbar_axi_BVALID     && m1_fabric_axi_bready && m1_select_apb_b;
    assign m1_clint_b_trans   = om1_xbar_axi_BVALID     && m1_fabric_axi_bready && m1_select_clint_b;
    assign m1_plic_b_trans    = om2_xbar_axi_BVALID     && m1_fabric_axi_bready && m1_select_plic_b;
    assign m1_npu_b_trans     = om3_xbar_axi_BVALID     && m1_fabric_axi_bready && m1_select_npu_b;
    assign m1_ddr_b_trans     = om4_xbar_axi_BVALID     && m1_fabric_axi_bready && m1_select_ddr_b;

    logic [3:0] m0_sram_r_outstanding_cnt_nxt;
    logic [3:0] m0_bootrom_r_outstanding_cnt_nxt;

    logic [3:0] m1_sram_r_outstanding_cnt_nxt;
    logic [3:0] m1_bootrom_r_outstanding_cnt_nxt;
    logic [3:0] m1_itcm_r_outstanding_cnt_nxt;
    logic [3:0] m1_dtcm_r_outstanding_cnt_nxt;
    logic [3:0] m1_dm_r_outstanding_cnt_nxt;
    logic [3:0] m1_apb_r_outstanding_cnt_nxt;
    logic [3:0] m1_clint_r_outstanding_cnt_nxt;
    logic [3:0] m1_plic_r_outstanding_cnt_nxt;
    logic [3:0] m1_npu_r_outstanding_cnt_nxt;
    logic [3:0] m1_ddr_r_outstanding_cnt_nxt;

    logic [3:0] m1_sram_w_outstanding_cnt_nxt;
    logic [3:0] m1_bootrom_w_outstanding_cnt_nxt;
    logic [3:0] m1_itcm_w_outstanding_cnt_nxt;
    logic [3:0] m1_dtcm_w_outstanding_cnt_nxt;
    logic [3:0] m1_dm_w_outstanding_cnt_nxt;
    logic [3:0] m1_apb_w_outstanding_cnt_nxt;
    logic [3:0] m1_clint_w_outstanding_cnt_nxt;
    logic [3:0] m1_plic_w_outstanding_cnt_nxt;
    logic [3:0] m1_npu_w_outstanding_cnt_nxt;
    logic [3:0] m1_ddr_w_outstanding_cnt_nxt;

    logic [3:0] m1_sram_b_outstanding_cnt_nxt;
    logic [3:0] m1_bootrom_b_outstanding_cnt_nxt;
    logic [3:0] m1_itcm_b_outstanding_cnt_nxt;
    logic [3:0] m1_dtcm_b_outstanding_cnt_nxt;
    logic [3:0] m1_dm_b_outstanding_cnt_nxt;
    logic [3:0] m1_apb_b_outstanding_cnt_nxt;
    logic [3:0] m1_clint_b_outstanding_cnt_nxt;
    logic [3:0] m1_plic_b_outstanding_cnt_nxt;
    logic [3:0] m1_npu_b_outstanding_cnt_nxt;
    logic [3:0] m1_ddr_b_outstanding_cnt_nxt;

    // 通用 4 位在途计数增减函数
    function automatic logic [3:0] cnt_nxt(
        input logic [3:0] cnt,
        input logic       inc_trans,
        input logic       dec_trans
    );
        begin
            cnt_nxt = ({4{ inc_trans & ~dec_trans}} & (cnt + 4'd1)) |
                      ({4{~inc_trans &  dec_trans}} & (cnt - 4'd1)) |
                      ({4{(inc_trans & dec_trans) | (~inc_trans & ~dec_trans)}} & cnt);
        end
    endfunction

    assign m0_sram_r_outstanding_cnt_nxt    =
        cnt_nxt(m0_sram_r_outstanding_cnt, m0_sram_ar_trans, m0_sram_r_trans);
    assign m0_bootrom_r_outstanding_cnt_nxt =
        cnt_nxt(m0_bootrom_r_outstanding_cnt, m0_bootrom_ar_trans, m0_bootrom_r_trans);

    assign m1_sram_r_outstanding_cnt_nxt    =
        cnt_nxt(m1_sram_r_outstanding_cnt, m1_sram_ar_trans, m1_sram_r_trans);
    assign m1_bootrom_r_outstanding_cnt_nxt =
        cnt_nxt(m1_bootrom_r_outstanding_cnt, m1_bootrom_ar_trans, m1_bootrom_r_trans);
    assign m1_itcm_r_outstanding_cnt_nxt    =
        cnt_nxt(m1_itcm_r_outstanding_cnt, m1_itcm_ar_trans, m1_itcm_r_trans);
    assign m1_dtcm_r_outstanding_cnt_nxt    =
        cnt_nxt(m1_dtcm_r_outstanding_cnt, m1_dtcm_ar_trans, m1_dtcm_r_trans);
    assign m1_dm_r_outstanding_cnt_nxt      = cnt_nxt(m1_dm_r_outstanding_cnt,      m1_dm_ar_trans,      m1_dm_r_trans);
    assign m1_apb_r_outstanding_cnt_nxt     =
        cnt_nxt(m1_apb_r_outstanding_cnt, m1_apb_ar_trans, m1_apb_r_trans);
    assign m1_clint_r_outstanding_cnt_nxt   =
        cnt_nxt(m1_clint_r_outstanding_cnt, m1_clint_ar_trans, m1_clint_r_trans);
    assign m1_plic_r_outstanding_cnt_nxt    =
        cnt_nxt(m1_plic_r_outstanding_cnt, m1_plic_ar_trans, m1_plic_r_trans);
    assign m1_npu_r_outstanding_cnt_nxt     =
        cnt_nxt(m1_npu_r_outstanding_cnt, m1_npu_ar_trans, m1_npu_r_trans);
    assign m1_ddr_r_outstanding_cnt_nxt     =
        cnt_nxt(m1_ddr_r_outstanding_cnt, m1_ddr_ar_trans, m1_ddr_r_trans);

    assign m1_sram_w_outstanding_cnt_nxt    =
        cnt_nxt(m1_sram_w_outstanding_cnt, m1_sram_aw_trans, m1_sram_w_trans);
    assign m1_bootrom_w_outstanding_cnt_nxt =
        cnt_nxt(m1_bootrom_w_outstanding_cnt, m1_bootrom_aw_trans, m1_bootrom_w_trans);
    assign m1_itcm_w_outstanding_cnt_nxt    =
        cnt_nxt(m1_itcm_w_outstanding_cnt, m1_itcm_aw_trans, m1_itcm_w_trans);
    assign m1_dtcm_w_outstanding_cnt_nxt    =
        cnt_nxt(m1_dtcm_w_outstanding_cnt, m1_dtcm_aw_trans, m1_dtcm_w_trans);
    assign m1_dm_w_outstanding_cnt_nxt      = cnt_nxt(m1_dm_w_outstanding_cnt,      m1_dm_aw_trans,      m1_dm_w_trans);
    assign m1_apb_w_outstanding_cnt_nxt     =
        cnt_nxt(m1_apb_w_outstanding_cnt, m1_apb_aw_trans, m1_apb_w_trans);
    assign m1_clint_w_outstanding_cnt_nxt   =
        cnt_nxt(m1_clint_w_outstanding_cnt, m1_clint_aw_trans, m1_clint_w_trans);
    assign m1_plic_w_outstanding_cnt_nxt    =
        cnt_nxt(m1_plic_w_outstanding_cnt, m1_plic_aw_trans, m1_plic_w_trans);
    assign m1_npu_w_outstanding_cnt_nxt     =
        cnt_nxt(m1_npu_w_outstanding_cnt, m1_npu_aw_trans, m1_npu_w_trans);
    assign m1_ddr_w_outstanding_cnt_nxt     =
        cnt_nxt(m1_ddr_w_outstanding_cnt, m1_ddr_aw_trans, m1_ddr_w_trans);

    assign m1_sram_b_outstanding_cnt_nxt    =
        cnt_nxt(m1_sram_b_outstanding_cnt, m1_sram_w_trans, m1_sram_b_trans);
    assign m1_bootrom_b_outstanding_cnt_nxt =
        cnt_nxt(m1_bootrom_b_outstanding_cnt, m1_bootrom_w_trans, m1_bootrom_b_trans);
    assign m1_itcm_b_outstanding_cnt_nxt    =
        cnt_nxt(m1_itcm_b_outstanding_cnt, m1_itcm_w_trans, m1_itcm_b_trans);
    assign m1_dtcm_b_outstanding_cnt_nxt    =
        cnt_nxt(m1_dtcm_b_outstanding_cnt, m1_dtcm_w_trans, m1_dtcm_b_trans);
    assign m1_dm_b_outstanding_cnt_nxt      = cnt_nxt(m1_dm_b_outstanding_cnt,      m1_dm_w_trans,       m1_dm_b_trans);
    assign m1_apb_b_outstanding_cnt_nxt     =
        cnt_nxt(m1_apb_b_outstanding_cnt, m1_apb_w_trans, m1_apb_b_trans);
    assign m1_clint_b_outstanding_cnt_nxt   =
        cnt_nxt(m1_clint_b_outstanding_cnt, m1_clint_w_trans, m1_clint_b_trans);
    assign m1_plic_b_outstanding_cnt_nxt    =
        cnt_nxt(m1_plic_b_outstanding_cnt, m1_plic_w_trans, m1_plic_b_trans);
    assign m1_npu_b_outstanding_cnt_nxt     =
        cnt_nxt(m1_npu_b_outstanding_cnt, m1_npu_w_trans, m1_npu_b_trans);
    assign m1_ddr_b_outstanding_cnt_nxt     =
        cnt_nxt(m1_ddr_b_outstanding_cnt, m1_ddr_w_trans, m1_ddr_b_trans);

    // -------------------------------------------------------------------------
    // 10 路从端目标选择寄存器（one-hot 编码）
    // -------------------------------------------------------------------------
    // 位 0..9 依次对应 SRAM、BOOTROM、ITCM、DTCM、DM、APB、CLINT、PLIC、NPU 和 DDR_SIM
    logic [9:0] m1_slave_sel_r;
    logic [9:0] m1_slave_sel_b;
    logic [9:0] m1_slave_sel_w;

    logic [9:0] m1_active_r;
    logic [9:0] m1_active_w;
    logic [9:0] m1_active_b;

    assign m1_active_r = {
        m1_has_active_ddr_r,
        m1_has_active_npu_r,
        m1_has_active_plic_r,
        m1_has_active_clint_r,
        m1_has_active_apb_r,
        m1_has_active_dm_r,
        m1_has_active_dtcm_r,
        m1_has_active_itcm_r,
        m1_has_active_bootrom_r,
        m1_has_active_sram_r
    };
    assign m1_active_w = {
        m1_has_active_ddr_w,
        m1_has_active_npu_w,
        m1_has_active_plic_w,
        m1_has_active_clint_w,
        m1_has_active_apb_w,
        m1_has_active_dm_w,
        m1_has_active_dtcm_w,
        m1_has_active_itcm_w,
        m1_has_active_bootrom_w,
        m1_has_active_sram_w
    };
    assign m1_active_b = {
        m1_has_active_ddr_b,
        m1_has_active_npu_b,
        m1_has_active_plic_b,
        m1_has_active_clint_b,
        m1_has_active_apb_b,
        m1_has_active_dm_b,
        m1_has_active_dtcm_b,
        m1_has_active_itcm_b,
        m1_has_active_bootrom_b,
        m1_has_active_sram_b
    };

    // 保留次态观测向量供互连定向测试使用
    logic [9:0] m1_active_r_nxt;
    logic [9:0] m1_active_w_nxt;
    logic [9:0] m1_active_b_nxt;

    assign m1_active_r_nxt = {
        (m1_ddr_r_outstanding_cnt_nxt     > 0),
        (m1_npu_r_outstanding_cnt_nxt     > 0),
        (m1_plic_r_outstanding_cnt_nxt    > 0),
        (m1_clint_r_outstanding_cnt_nxt   > 0),
        (m1_apb_r_outstanding_cnt_nxt     > 0),
        (m1_dm_r_outstanding_cnt_nxt      > 0),
        (m1_dtcm_r_outstanding_cnt_nxt    > 0),
        (m1_itcm_r_outstanding_cnt_nxt    > 0),
        (m1_bootrom_r_outstanding_cnt_nxt > 0),
        (m1_sram_r_outstanding_cnt_nxt    > 0)
    };
    assign m1_active_w_nxt = {
        (m1_ddr_w_outstanding_cnt_nxt     > 0),
        (m1_npu_w_outstanding_cnt_nxt     > 0),
        (m1_plic_w_outstanding_cnt_nxt    > 0),
        (m1_clint_w_outstanding_cnt_nxt   > 0),
        (m1_apb_w_outstanding_cnt_nxt     > 0),
        (m1_dm_w_outstanding_cnt_nxt      > 0),
        (m1_dtcm_w_outstanding_cnt_nxt    > 0),
        (m1_itcm_w_outstanding_cnt_nxt    > 0),
        (m1_bootrom_w_outstanding_cnt_nxt > 0),
        (m1_sram_w_outstanding_cnt_nxt    > 0)
    };
    assign m1_active_b_nxt = {
        (m1_ddr_b_outstanding_cnt_nxt     > 0),
        (m1_npu_b_outstanding_cnt_nxt     > 0),
        (m1_plic_b_outstanding_cnt_nxt    > 0),
        (m1_clint_b_outstanding_cnt_nxt   > 0),
        (m1_apb_b_outstanding_cnt_nxt     > 0),
        (m1_dm_b_outstanding_cnt_nxt      > 0),
        (m1_dtcm_b_outstanding_cnt_nxt    > 0),
        (m1_itcm_b_outstanding_cnt_nxt    > 0),
        (m1_bootrom_b_outstanding_cnt_nxt > 0),
        (m1_sram_b_outstanding_cnt_nxt    > 0)
    };

    logic [9:0] m1_active_write_target;
    logic [9:0] m1_ar_target;
    logic [9:0] m1_aw_target;

    assign m1_active_write_target = m1_active_w | m1_active_b;
    assign m1_ar_target = {
        is_m1_ddr_r, is_m1_npu_r, is_m1_plic_r, is_m1_clint_r, is_m1_apb_r,
        is_m1_dm_r, is_m1_dtcm_r, is_m1_itcm_r, is_m1_bootrom_r, is_m1_sram_r
    };
    assign m1_aw_target = {
        is_m1_ddr_w, is_m1_npu_w, is_m1_plic_w, is_m1_clint_w, is_m1_apb_w,
        is_m1_dm_w, is_m1_dtcm_w, is_m1_itcm_w, is_m1_bootrom_w, is_m1_sram_w
    };

    // -------------------------------------------------------------------------
    // M1 读/写活跃计数与从设备选择解耦（仅统计 10 路实体从端，DECERR 独立串行隔离）
    // -------------------------------------------------------------------------
    // AR/AW 发起脉冲直接由 10 路实体从端握手向量归约，彻底剥离 is_m1_decerr_r/w 与 11 路 READY 合路链
    logic m1_any_ar_trans;
    logic m1_any_r_trans;
    logic m1_any_aw_trans;
    logic m1_any_w_trans;
    logic m1_any_b_trans;

    assign m1_any_ar_trans = |m1_ar_trans_target;
    assign m1_any_r_trans  = m1_fabric_axi_rvalid && m1_fabric_axi_rready &&
        m1_fabric_axi_rlast && !m1_decerr_r_active_q;
    assign m1_any_aw_trans = |m1_aw_trans_target;
    assign m1_any_w_trans  = m1_fabric_axi_wvalid && m1_fabric_axi_wready &&
        m1_fabric_axi_wlast && !m1_decerr_w_active_q;
    assign m1_any_b_trans  = m1_fabric_axi_bvalid && m1_fabric_axi_bready && !m1_decerr_b_active_q;

    logic [3:0] m1_r_total_cnt_q;
    logic [3:0] m1_w_total_cnt_q;
    logic [3:0] m1_wb_total_cnt_q;
    logic       m1_r_any_active_q;
    logic       m1_w_any_active_q;
    logic       m1_wb_any_active_q;

    // 在途写数据计数更新：空闲同拍 AW+W 直通仅决定 bit[0]，避免 aw_trans -> wready 串入 4-bit 加减器
    logic m1_wready_active;
    logic m1_any_w_trans_active;

    assign m1_wready_active = 
        (m1_slave_sel_w[0] && sram_xbar_axi_WREADY)    ||
        (m1_slave_sel_w[1] && bootrom_xbar_axi_WREADY) ||
        (m1_slave_sel_w[2] && itcm_xbar_axi_WREADY)    ||
        (m1_slave_sel_w[3] && dtcm_xbar_axi_WREADY)    ||
        (m1_slave_sel_w[4] && dm_xbar_axi_WREADY)      ||
        (m1_slave_sel_w[5] && om0_xbar_axi_WREADY)     ||
        (m1_slave_sel_w[6] && om1_xbar_axi_WREADY)     ||
        (m1_slave_sel_w[7] && om2_xbar_axi_WREADY)     ||
        (m1_slave_sel_w[8] && om3_xbar_axi_WREADY)     ||
        (m1_slave_sel_w[9] && om4_xbar_axi_WREADY);
    assign m1_any_w_trans_active = m1_fabric_axi_wvalid && m1_wready_active && m1_fabric_axi_wlast;

    logic [3:0] m1_r_total_cnt_nxt;
    logic [3:0] m1_w_total_cnt_nxt;
    logic [3:0] m1_wb_total_cnt_nxt;

    assign m1_r_total_cnt_nxt  = cnt_nxt(m1_r_total_cnt_q,  m1_any_ar_trans, m1_any_r_trans);
    assign m1_w_total_cnt_nxt  = m1_w_any_active_q
                                   ? cnt_nxt(m1_w_total_cnt_q, m1_any_aw_trans, m1_any_w_trans_active)
                                   : {3'd0, (m1_any_aw_trans && !m1_any_w_trans)};
    assign m1_wb_total_cnt_nxt = cnt_nxt(m1_wb_total_cnt_q, m1_any_aw_trans, m1_any_b_trans);

    logic m1_r_any_active_nxt;
    logic m1_w_any_active_nxt;
    logic m1_wb_any_active_nxt;

    assign m1_r_any_active_nxt  = (|m1_r_total_cnt_q[3:1]) ||
                                (m1_r_total_cnt_q[0]  ? (m1_any_ar_trans || !m1_any_r_trans) :
                                                        (m1_any_ar_trans && !m1_any_r_trans));
    assign m1_w_any_active_nxt  = (|m1_w_total_cnt_q[3:1]) ||
                                (m1_w_total_cnt_q[0]  ? (m1_any_aw_trans || !m1_any_w_trans) :
                                                        (m1_any_aw_trans && !m1_any_w_trans));
    assign m1_wb_any_active_nxt = (|m1_wb_total_cnt_q[3:1]) ||
                                (m1_wb_total_cnt_q[0] ? (m1_any_aw_trans || !m1_any_b_trans) :
                                                        (m1_any_aw_trans && !m1_any_b_trans));

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_r_total_cnt_q   <= 4'd0;
            m1_w_total_cnt_q   <= 4'd0;
            m1_wb_total_cnt_q  <= 4'd0;
            m1_r_any_active_q  <= 1'b0;
            m1_w_any_active_q  <= 1'b0;
            m1_wb_any_active_q <= 1'b0;
        end else begin
            m1_r_total_cnt_q   <= m1_r_total_cnt_nxt;
            m1_w_total_cnt_q   <= m1_w_total_cnt_nxt;
            m1_wb_total_cnt_q  <= m1_wb_total_cnt_nxt;
            m1_r_any_active_q  <= m1_r_any_active_nxt;
            m1_w_any_active_q  <= m1_w_any_active_nxt;
            m1_wb_any_active_q <= m1_wb_any_active_nxt;
        end
    end

    // 纯寄存器驱动的 10 路逐从端允许掩码（DECERR 活跃期间暂停向实体从端派发新事务）
    logic [9:0] m1_ar_allow_mask;
    logic [9:0] m1_aw_allow_mask;

    assign m1_ar_allow_mask = m1_decerr_r_active_q ? 10'h000 :
                                  (m1_r_any_active_q   ? m1_slave_sel_r : 10'h3FF);
    assign m1_aw_allow_mask = m1_decerr_wb_active  ? 10'h000 :
                                  (m1_wb_any_active_q  ? m1_slave_sel_b : 10'h3FF);

    // 逐从端解耦 m1_select_r_q[9:2] 次态：
    // - 空闲态（m1_r_any_active_q==0）：仅由本从端 m1_ar_trans_target[i] 置位，无需跨从端 10 路归约；
    // - 活跃态（m1_r_any_active_q==1）：m1_ar_allow_mask 已锁定单从端 m1_slave_sel_r，仅本槽可维持或续发。
    logic [9:2] m1_select_r_q;
    logic [9:0] m1_slave_sel_r_nxt;
    logic m1_r_stay_active_no_ar;

    assign m1_slave_sel_r_nxt     = (|m1_ar_trans_target) ? m1_ar_trans_target : m1_slave_sel_r;
    assign m1_r_stay_active_no_ar = (|m1_r_total_cnt_q[3:1]) || !m1_any_r_trans;

    integer sel_r_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_slave_sel_r <= 10'b00_0000_0001;
            m1_select_r_q  <= 8'h00;
        end else begin
            m1_slave_sel_r <= m1_slave_sel_r_nxt;
            for (sel_r_i = 2; sel_r_i <= 9; sel_r_i = sel_r_i + 1) begin
                m1_select_r_q[sel_r_i] <= m1_r_any_active_q
                    ? (m1_slave_sel_r[sel_r_i] && (m1_r_stay_active_no_ar || m1_ar_trans_target[sel_r_i]))
                    : (m1_ar_trans_target[sel_r_i] && !m1_any_r_trans);
            end
        end
    end

    // 写数据与写响应通道目标从端锁存（随 AW 握手切换，串行保证同拍仅命中单一从端）
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_slave_sel_b <= 10'b00_0000_0001;
            m1_slave_sel_w <= 10'b00_0000_0001;
        end else if (|m1_aw_trans_target) begin
            m1_slave_sel_b <= m1_aw_trans_target;
            m1_slave_sel_w <= m1_aw_trans_target;
        end
    end

    // 在途计数寄存器组
    gnrl_dfflr #(.DW(4)) m0_sram_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m0_sram_r_outstanding_cnt_nxt), .qout(m0_sram_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m0_bootrom_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m0_bootrom_r_outstanding_cnt_nxt), .qout(m0_bootrom_r_outstanding_cnt)
    );

    gnrl_dfflr #(.DW(4)) m1_sram_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_sram_r_outstanding_cnt_nxt), .qout(m1_sram_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_bootrom_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_bootrom_r_outstanding_cnt_nxt), .qout(m1_bootrom_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_itcm_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_itcm_r_outstanding_cnt_nxt), .qout(m1_itcm_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_dtcm_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_dtcm_r_outstanding_cnt_nxt), .qout(m1_dtcm_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_dm_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_dm_r_outstanding_cnt_nxt), .qout(m1_dm_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_apb_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_apb_r_outstanding_cnt_nxt), .qout(m1_apb_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_clint_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_clint_r_outstanding_cnt_nxt), .qout(m1_clint_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_plic_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_plic_r_outstanding_cnt_nxt), .qout(m1_plic_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_npu_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_npu_r_outstanding_cnt_nxt), .qout(m1_npu_r_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_ddr_r_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_ddr_r_outstanding_cnt_nxt), .qout(m1_ddr_r_outstanding_cnt)
    );

    gnrl_dfflr #(.DW(4)) m1_sram_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_sram_w_outstanding_cnt_nxt), .qout(m1_sram_w_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_bootrom_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_bootrom_w_outstanding_cnt_nxt), .qout(m1_bootrom_w_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_itcm_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_itcm_w_outstanding_cnt_nxt), .qout(m1_itcm_w_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_dtcm_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_dtcm_w_outstanding_cnt_nxt), .qout(m1_dtcm_w_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_dm_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_dm_w_outstanding_cnt_nxt), .qout(m1_dm_w_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_apb_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_apb_w_outstanding_cnt_nxt), .qout(m1_apb_w_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_clint_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_clint_w_outstanding_cnt_nxt), .qout(m1_clint_w_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_plic_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_plic_w_outstanding_cnt_nxt), .qout(m1_plic_w_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_npu_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_npu_w_outstanding_cnt_nxt), .qout(m1_npu_w_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_ddr_w_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_ddr_w_outstanding_cnt_nxt), .qout(m1_ddr_w_outstanding_cnt)
    );

    gnrl_dfflr #(.DW(4)) m1_sram_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_sram_b_outstanding_cnt_nxt), .qout(m1_sram_b_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_bootrom_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_bootrom_b_outstanding_cnt_nxt), .qout(m1_bootrom_b_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_itcm_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_itcm_b_outstanding_cnt_nxt), .qout(m1_itcm_b_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_dtcm_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_dtcm_b_outstanding_cnt_nxt), .qout(m1_dtcm_b_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_dm_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_dm_b_outstanding_cnt_nxt), .qout(m1_dm_b_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_apb_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_apb_b_outstanding_cnt_nxt), .qout(m1_apb_b_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_clint_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_clint_b_outstanding_cnt_nxt), .qout(m1_clint_b_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_plic_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_plic_b_outstanding_cnt_nxt), .qout(m1_plic_b_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_npu_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_npu_b_outstanding_cnt_nxt), .qout(m1_npu_b_outstanding_cnt)
    );
    gnrl_dfflr #(.DW(4)) m1_ddr_b_cnt_dfflr (
        .clk(clk), .rst_n(rst_n), .lden(1'b1),
        .dnxt(m1_ddr_b_outstanding_cnt_nxt), .qout(m1_ddr_b_outstanding_cnt)
    );

    // -------------------------------------------------------------------------
    // M2（NPU DMA）在 SRAM 与 DTCM 上的显式归属状态（单读单写串行化）
    // -------------------------------------------------------------------------
    logic  m2_sram_r_active_q;
    logic  m2_sram_w_active_q;
    logic  m2_dtcm_r_active_q;
    logic  m2_dtcm_w_active_q;
    logic m2_sram_ar_grant;
    logic m2_sram_aw_grant;
    logic m2_sram_ar_trans;
    logic m2_sram_aw_trans;
    logic m2_sram_r_trans;
    logic m2_sram_b_trans;
    logic m2_dtcm_ar_grant;
    logic m2_dtcm_aw_grant;
    logic m2_dtcm_ar_trans;
    logic m2_dtcm_aw_trans;
    logic m2_dtcm_r_owned;
    logic m2_dtcm_r_trans;
    logic m2_dtcm_b_trans;

    // -------------------------------------------------------------------------
    // 共享从端读响应归属 FIFO：确保 SRAM（M0/M1/M2）与 BootROM（M0/M1）R 通道严格保序不串扰
    // -------------------------------------------------------------------------
    localparam int OWNER_FIFO_DEPTH = 8;
    localparam int OWNER_FIFO_AW    = $clog2(OWNER_FIFO_DEPTH);
    localparam [OWNER_FIFO_AW:0]   OWNER_FIFO_FULL = (OWNER_FIFO_AW+1)'(OWNER_FIFO_DEPTH);
    localparam [OWNER_FIFO_AW-1:0] OWNER_FIFO_LAST = OWNER_FIFO_AW'(OWNER_FIFO_DEPTH - 1);
    localparam [1:0] OWNER_M0 = 2'd0;
    localparam [1:0] OWNER_M1 = 2'd1;
    localparam [1:0] OWNER_M2 = 2'd2;

    // -------------------------------------------------------------------------
    // SRAM / BootROM 读归属移位队列与预寄存标志（队头恒为 index 0）
    // -------------------------------------------------------------------------
    // 队列存储与预寄存 1-bit 状态标志：将判空/深度比较前移至寄存器，避免串入 AR 关键路径
    logic [1:0]             sram_r_owner_mem [OWNER_FIFO_DEPTH-1:0];
    logic [OWNER_FIFO_AW:0] sram_r_owner_count;
    logic                   sram_r_owner_empty_q;
    logic                   sram_r_owner_cnt_eq1_q;
    logic                   sram_r_owner_cnt_gt1_q;
    logic                   sram_r_owner_is_m0_q;
    logic                   sram_r_owner_is_m1_q;
    logic                   sram_r_owner_is_m1_ctrl_q;
    logic                   sram_r_owner_is_m2_q;

    logic                   bootrom_r_owner_mem [OWNER_FIFO_DEPTH-1:0];
    logic [OWNER_FIFO_AW:0] bootrom_r_owner_count;
    logic                   bootrom_r_owner_empty_q;
    logic                   bootrom_r_owner_cnt_eq1_q;
    logic                   bootrom_r_owner_cnt_gt1_q;
    logic                   bootrom_r_owner_is_m0_q;
    logic                   bootrom_r_owner_is_m1_q;

    // 队列入队/出队与深度次态
    logic sram_r_owner_empty;
    logic sram_r_owner_full;
    logic [1:0] sram_r_owner_head;
    logic sram_r_owner_push;
    logic [1:0] sram_r_owner_din;
    logic sram_r_owner_pop;

    assign sram_r_owner_empty    = sram_r_owner_empty_q;
    assign sram_r_owner_full     = (sram_r_owner_count == OWNER_FIFO_FULL);
    assign sram_r_owner_head     = sram_r_owner_mem[0];
    assign sram_r_owner_push     = m1_sram_ar_trans || m0_sram_ar_trans || m2_sram_ar_trans;
    assign sram_r_owner_din      = m1_sram_ar_trans ? OWNER_M1 :
                                       m0_sram_ar_trans ? OWNER_M0 : OWNER_M2;
    assign sram_r_owner_pop      = !sram_r_owner_empty &&
                                       sram_xbar_axi_RVALID && sram_xbar_axi_RREADY && sram_xbar_axi_RLAST;

    logic bootrom_r_owner_empty;
    logic bootrom_r_owner_full;
    logic bootrom_r_owner_head;
    logic bootrom_r_owner_push;
    logic bootrom_r_owner_din;
    logic bootrom_r_owner_pop;

    assign bootrom_r_owner_empty = bootrom_r_owner_empty_q;
    assign bootrom_r_owner_full  = (bootrom_r_owner_count == OWNER_FIFO_FULL);
    assign bootrom_r_owner_head  = bootrom_r_owner_mem[0];
    assign bootrom_r_owner_push  = m1_bootrom_ar_trans || m0_bootrom_ar_trans;
    assign bootrom_r_owner_din   = m1_bootrom_ar_trans ? 1'b1 : 1'b0;
    assign bootrom_r_owner_pop   = !bootrom_r_owner_empty &&
                                       bootrom_xbar_axi_RVALID && bootrom_xbar_axi_RREADY && bootrom_xbar_axi_RLAST;

    logic [OWNER_FIFO_AW:0] sram_r_owner_count_nxt;

    assign sram_r_owner_count_nxt = 
        (sram_r_owner_push && sram_r_owner_pop)   ? sram_r_owner_count :
        (sram_r_owner_push && !sram_r_owner_full) ? (sram_r_owner_count + (OWNER_FIFO_AW+1)'(1)) :
        sram_r_owner_pop                          ? (sram_r_owner_count - (OWNER_FIFO_AW+1)'(1)) :
                                                    sram_r_owner_count;

    logic [OWNER_FIFO_AW:0] bootrom_r_owner_count_nxt;

    assign bootrom_r_owner_count_nxt = 
        (bootrom_r_owner_push && bootrom_r_owner_pop)   ? bootrom_r_owner_count :
        (bootrom_r_owner_push && !bootrom_r_owner_full) ? (bootrom_r_owner_count + (OWNER_FIFO_AW+1)'(1)) :
        bootrom_r_owner_pop                             ? (bootrom_r_owner_count - (OWNER_FIFO_AW+1)'(1)) :
                                                          bootrom_r_owner_count;

    // 队头直选控制与保持值均不依赖本拍 AR 握手，使 *_ar_trans 到 *_owner_is_*_q 仅余 1 级 2:1 LUT
    logic sram_r_head_takes_din;
    logic sram_r_head_hold_m0;
    logic sram_r_head_hold_m1;
    logic sram_r_head_hold_m2;

    assign sram_r_head_takes_din    = sram_r_owner_empty_q || (sram_r_owner_cnt_eq1_q && sram_r_owner_pop);
    assign sram_r_head_hold_m0      = sram_r_owner_pop
                                  ? (sram_r_owner_cnt_gt1_q && (sram_r_owner_mem[1] == OWNER_M0))
                                  : sram_r_owner_is_m0_q;
    assign sram_r_head_hold_m1      = sram_r_owner_pop
                                  ? (sram_r_owner_cnt_gt1_q && (sram_r_owner_mem[1] == OWNER_M1))
                                  : sram_r_owner_is_m1_q;
    assign sram_r_head_hold_m2      = sram_r_owner_pop
                                  ? (sram_r_owner_cnt_gt1_q && (sram_r_owner_mem[1] == OWNER_M2))
                                  : sram_r_owner_is_m2_q;

    logic bootrom_r_head_takes_din;
    logic bootrom_r_head_hold_m0;
    logic bootrom_r_head_hold_m1;

    assign bootrom_r_head_takes_din = bootrom_r_owner_empty_q || (bootrom_r_owner_cnt_eq1_q && bootrom_r_owner_pop);
    assign bootrom_r_head_hold_m0   = bootrom_r_owner_pop
                                  ? (bootrom_r_owner_cnt_gt1_q && (bootrom_r_owner_mem[1] == 1'b0))
                                  : bootrom_r_owner_is_m0_q;
    assign bootrom_r_head_hold_m1   = bootrom_r_owner_pop
                                  ? (bootrom_r_owner_cnt_gt1_q && (bootrom_r_owner_mem[1] == 1'b1))
                                  : bootrom_r_owner_is_m1_q;

    integer owner_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sram_r_owner_count        <= '0;
            sram_r_owner_empty_q      <= 1'b1;
            sram_r_owner_cnt_eq1_q    <= 1'b0;
            sram_r_owner_cnt_gt1_q    <= 1'b0;
            sram_r_owner_is_m0_q      <= 1'b0;
            sram_r_owner_is_m1_q      <= 1'b0;
            sram_r_owner_is_m1_ctrl_q <= 1'b0;
            sram_r_owner_is_m2_q      <= 1'b0;

            bootrom_r_owner_count     <= '0;
            bootrom_r_owner_empty_q   <= 1'b1;
            bootrom_r_owner_cnt_eq1_q <= 1'b0;
            bootrom_r_owner_cnt_gt1_q <= 1'b0;
            bootrom_r_owner_is_m0_q   <= 1'b0;
            bootrom_r_owner_is_m1_q   <= 1'b0;

            for (owner_i = 0; owner_i < OWNER_FIFO_DEPTH; owner_i = owner_i + 1) begin
                sram_r_owner_mem[owner_i]    <= OWNER_M0;
                bootrom_r_owner_mem[owner_i] <= 1'b0;
            end
        end else begin
            // 1) SRAM 读归属移位队列与深度标志更新
            if (sram_r_owner_push && sram_r_owner_pop) begin
                for (owner_i = 0; owner_i < OWNER_FIFO_DEPTH - 1; owner_i = owner_i + 1) begin
                    if (sram_r_owner_count == (OWNER_FIFO_AW+1)'(owner_i + 1)) begin
                        sram_r_owner_mem[owner_i] <= sram_r_owner_din;
                    end else begin
                        sram_r_owner_mem[owner_i] <= sram_r_owner_mem[owner_i + 1];
                    end
                end
                if (sram_r_owner_count == OWNER_FIFO_FULL) begin
                    sram_r_owner_mem[OWNER_FIFO_DEPTH - 1] <= sram_r_owner_din;
                end
            end else if (sram_r_owner_push && !sram_r_owner_full) begin
                sram_r_owner_mem[sram_r_owner_count[OWNER_FIFO_AW-1:0]] <= sram_r_owner_din;
            end else if (sram_r_owner_pop) begin
                for (owner_i = 0; owner_i < OWNER_FIFO_DEPTH - 1; owner_i = owner_i + 1) begin
                    sram_r_owner_mem[owner_i] <= sram_r_owner_mem[owner_i + 1];
                end
            end
            sram_r_owner_count        <= sram_r_owner_count_nxt;
            sram_r_owner_empty_q      <= (sram_r_owner_count_nxt == '0);
            sram_r_owner_cnt_eq1_q    <= (sram_r_owner_count_nxt == (OWNER_FIFO_AW+1)'(1));
            sram_r_owner_cnt_gt1_q    <= (sram_r_owner_count_nxt >  (OWNER_FIFO_AW+1)'(1));

            // 2) BootROM 读归属移位队列与深度标志更新
            if (bootrom_r_owner_push && bootrom_r_owner_pop) begin
                for (owner_i = 0; owner_i < OWNER_FIFO_DEPTH - 1; owner_i = owner_i + 1) begin
                    if (bootrom_r_owner_count == (OWNER_FIFO_AW+1)'(owner_i + 1)) begin
                        bootrom_r_owner_mem[owner_i] <= bootrom_r_owner_din;
                    end else begin
                        bootrom_r_owner_mem[owner_i] <= bootrom_r_owner_mem[owner_i + 1];
                    end
                end
                if (bootrom_r_owner_count == OWNER_FIFO_FULL) begin
                    bootrom_r_owner_mem[OWNER_FIFO_DEPTH - 1] <= bootrom_r_owner_din;
                end
            end else if (bootrom_r_owner_push && !bootrom_r_owner_full) begin
                bootrom_r_owner_mem[bootrom_r_owner_count[OWNER_FIFO_AW-1:0]] <= bootrom_r_owner_din;
            end else if (bootrom_r_owner_pop) begin
                for (owner_i = 0; owner_i < OWNER_FIFO_DEPTH - 1; owner_i = owner_i + 1) begin
                    bootrom_r_owner_mem[owner_i] <= bootrom_r_owner_mem[owner_i + 1];
                end
            end
            bootrom_r_owner_count     <= bootrom_r_owner_count_nxt;
            bootrom_r_owner_empty_q   <= (bootrom_r_owner_count_nxt == '0);
            bootrom_r_owner_cnt_eq1_q <= (bootrom_r_owner_count_nxt == (OWNER_FIFO_AW+1)'(1));
            bootrom_r_owner_cnt_gt1_q <= (bootrom_r_owner_count_nxt >  (OWNER_FIFO_AW+1)'(1));

            // 3) 预寄存 1-bit 队头归属标志更新（R 通道直接消费）
            sram_r_owner_is_m0_q      <= sram_r_head_takes_din    ? m0_sram_ar_trans    : sram_r_head_hold_m0;
            sram_r_owner_is_m1_q      <= sram_r_head_takes_din    ? m1_sram_ar_trans    : sram_r_head_hold_m1;
            sram_r_owner_is_m1_ctrl_q <= sram_r_head_takes_din    ? m1_sram_ar_trans    : sram_r_head_hold_m1;
            sram_r_owner_is_m2_q      <= sram_r_head_takes_din    ? m2_sram_ar_trans    : sram_r_head_hold_m2;
            bootrom_r_owner_is_m0_q   <= bootrom_r_head_takes_din ? m0_bootrom_ar_trans : bootrom_r_head_hold_m0;
            bootrom_r_owner_is_m1_q   <= bootrom_r_head_takes_din ? m1_bootrom_ar_trans : bootrom_r_head_hold_m1;
        end
    end

    // -------------------------------------------------------------------------
    // M0 读响应缓冲 FIFO（深度 4）：在 IFU stall 时暂存 SRAM/BootROM 返回数据，
    // 避免阻塞共享从端的后续 M1/M2 读响应
    // -------------------------------------------------------------------------
    localparam int RDATA_FIFO_DEPTH = 4;
    localparam int RDATA_FIFO_ADDR_WIDTH = $clog2(RDATA_FIFO_DEPTH);
    localparam [RDATA_FIFO_ADDR_WIDTH:0] RDATA_FIFO_FULL_COUNT =
        (RDATA_FIFO_ADDR_WIDTH+1)'(RDATA_FIFO_DEPTH);
    localparam [RDATA_FIFO_ADDR_WIDTH-1:0] RDATA_FIFO_LAST_INDEX =
        RDATA_FIFO_ADDR_WIDTH'(RDATA_FIFO_DEPTH - 1);

    logic [C_AXI_DATA_WIDTH-1:0]      m0_rdata_rdata [RDATA_FIFO_DEPTH-1:0];
    logic [1:0]                       m0_rdata_rresp [RDATA_FIFO_DEPTH-1:0];
    logic [C_AXI_ID_WIDTH-1:0]        m0_rdata_rid   [RDATA_FIFO_DEPTH-1:0];
    logic                             m0_rdata_rlast [RDATA_FIFO_DEPTH-1:0];
    logic [RDATA_FIFO_ADDR_WIDTH-1:0] m0_rdata_wr_ptr;
    logic [RDATA_FIFO_ADDR_WIDTH-1:0] m0_rdata_rd_ptr;
    logic [RDATA_FIFO_ADDR_WIDTH:0]   m0_rdata_count;

    logic m0_rdata_empty;
    logic m0_rdata_full;

    assign m0_rdata_empty = (m0_rdata_count == 0);
    assign m0_rdata_full  = (m0_rdata_count == RDATA_FIFO_FULL_COUNT);

    // M0 串行访问 SRAM 与 BootROM，同一拍至多有一个从端向 M0 返回有效数据
    logic m0_slave_rvalid;
    logic [C_AXI_DATA_WIDTH-1:0] m0_slave_rdata;
    logic [1:0] m0_slave_rresp;
    logic [C_AXI_ID_WIDTH-1:0] m0_slave_rid;
    logic m0_slave_rlast;

    assign m0_slave_rvalid = (m0_select_sram_r && sram_xbar_axi_RVALID) ||
                                                  (m0_select_bootrom_r && bootrom_xbar_axi_RVALID);
    assign m0_slave_rdata  = m0_select_bootrom_r ? bootrom_xbar_axi_RDATA : sram_xbar_axi_RDATA;
    assign m0_slave_rresp  = m0_select_bootrom_r ? bootrom_xbar_axi_RRESP : sram_xbar_axi_RRESP;
    assign m0_slave_rid    = m0_select_bootrom_r ? bootrom_xbar_axi_RID   : sram_xbar_axi_RID;
    assign m0_slave_rlast  = m0_select_bootrom_r ? bootrom_xbar_axi_RLAST : sram_xbar_axi_RLAST;

    logic m0_rdata_push;
    logic m0_rdata_pop;

    assign m0_rdata_push = m0_slave_rvalid && ((!m0_fabric_axi_rready) || (m0_rdata_count > 0));
    assign m0_rdata_pop  = !m0_rdata_empty && m0_fabric_axi_rready;

    integer fifo_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m0_rdata_wr_ptr <= '0;
            m0_rdata_rd_ptr <= '0;
            m0_rdata_count  <= '0;
            for (fifo_i = 0; fifo_i < RDATA_FIFO_DEPTH; fifo_i = fifo_i + 1) begin
                m0_rdata_rdata[fifo_i] <= '0;
                m0_rdata_rresp[fifo_i] <= '0;
                m0_rdata_rid[fifo_i]   <= '0;
                m0_rdata_rlast[fifo_i] <= 1'b0;
            end
        end else begin
            if (m0_rdata_push && m0_rdata_pop) begin
                m0_rdata_rdata[m0_rdata_wr_ptr] <= m0_slave_rdata;
                m0_rdata_rresp[m0_rdata_wr_ptr] <= m0_slave_rresp;
                m0_rdata_rid[m0_rdata_wr_ptr]   <= m0_slave_rid;
                m0_rdata_rlast[m0_rdata_wr_ptr] <= m0_slave_rlast;
                m0_rdata_wr_ptr <= (m0_rdata_wr_ptr == RDATA_FIFO_LAST_INDEX) ? '0 : m0_rdata_wr_ptr + 1'b1;
                m0_rdata_rd_ptr <= (m0_rdata_rd_ptr == RDATA_FIFO_LAST_INDEX) ? '0 : m0_rdata_rd_ptr + 1'b1;
            end else if (m0_rdata_push && !m0_rdata_full) begin
                m0_rdata_rdata[m0_rdata_wr_ptr] <= m0_slave_rdata;
                m0_rdata_rresp[m0_rdata_wr_ptr] <= m0_slave_rresp;
                m0_rdata_rid[m0_rdata_wr_ptr]   <= m0_slave_rid;
                m0_rdata_rlast[m0_rdata_wr_ptr] <= m0_slave_rlast;
                m0_rdata_wr_ptr <= (m0_rdata_wr_ptr == RDATA_FIFO_LAST_INDEX) ? '0 : m0_rdata_wr_ptr + 1'b1;
                m0_rdata_count  <= m0_rdata_count + 1'b1;
            end else if (m0_rdata_pop) begin
                m0_rdata_rd_ptr <= (m0_rdata_rd_ptr == RDATA_FIFO_LAST_INDEX) ? '0 : m0_rdata_rd_ptr + 1'b1;
                m0_rdata_count  <= m0_rdata_count - 1'b1;
            end
        end
    end

    // M0 未命中地址 DECERR 状态更新
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m0_decerr_r_active_q <= 1'b0;
            m0_decerr_rid_q      <= '0;
            m0_decerr_len_q      <= 8'd0;
        end else if (m0_decerr_ar_grant) begin
            m0_decerr_r_active_q <= 1'b1;
            m0_decerr_rid_q      <= m0_fabric_axi_arid;
            m0_decerr_len_q      <= m0_fabric_axi_arlen;
        end else if (m0_decerr_r_active_q && m0_fabric_axi_rready) begin
            if (m0_decerr_len_q == 8'd0) begin
                m0_decerr_r_active_q <= 1'b0;
            end else begin
                m0_decerr_len_q <= m0_decerr_len_q - 8'd1;
            end
        end
    end

    // M1 未命中地址 DECERR 读状态更新
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_decerr_r_active_q <= 1'b0;
            m1_decerr_rid_q      <= '0;
            m1_decerr_rlen_q     <= 8'd0;
        end else if (m1_decerr_ar_grant) begin
            m1_decerr_r_active_q <= 1'b1;
            m1_decerr_rid_q      <= m1_fabric_axi_arid;
            m1_decerr_rlen_q     <= m1_fabric_axi_arlen;
        end else if (m1_decerr_r_active_q && m1_fabric_axi_rready) begin
            if (m1_decerr_rlen_q == 8'd0) begin
                m1_decerr_r_active_q <= 1'b0;
            end else begin
                m1_decerr_rlen_q <= m1_decerr_rlen_q - 8'd1;
            end
        end
    end

    // M1 未命中地址 DECERR 写状态更新（先吞掉 W burst 至 WLAST，再返回 BRESP=DECERR）
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_decerr_w_active_q <= 1'b0;
            m1_decerr_b_active_q <= 1'b0;
            m1_decerr_bid_q      <= '0;
        end else begin
            if (m1_decerr_aw_grant) begin
                m1_decerr_w_active_q <= 1'b1;
                m1_decerr_bid_q      <= m1_fabric_axi_awid;
            end else if (m1_decerr_w_active_q && m1_fabric_axi_wvalid && m1_fabric_axi_wlast) begin
                m1_decerr_w_active_q <= 1'b0;
                m1_decerr_b_active_q <= 1'b1;
            end else if (m1_decerr_b_active_q && m1_fabric_axi_bready) begin
                m1_decerr_b_active_q <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // AXI4 通道稳定性锁与共享从端 AR/AW 仲裁（优先级：M1 > M0 > M2）
    // -------------------------------------------------------------------------
    localparam [1:0] LOCK_NONE = 2'd0;
    localparam [1:0] LOCK_M0   = 2'd1;
    localparam [1:0] LOCK_M1   = 2'd2;
    localparam [1:0] LOCK_M2   = 2'd3;

    logic [1:0] sram_ar_lock_q;
    logic [1:0] bootrom_ar_lock_q;
    logic       sram_ar_m1_prio_q;
    logic       bootrom_ar_m1_prio_q;
    logic       sram_aw_lock_m2_q;
    logic       dtcm_ar_lock_m2_q;
    logic       dtcm_aw_lock_m2_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sram_ar_lock_q       <= LOCK_NONE;
            bootrom_ar_lock_q    <= LOCK_NONE;
            sram_ar_m1_prio_q    <= 1'b0;
            bootrom_ar_m1_prio_q <= 1'b0;
            sram_aw_lock_m2_q    <= 1'b0;
            dtcm_ar_lock_m2_q    <= 1'b0;
            dtcm_aw_lock_m2_q    <= 1'b0;
        end else begin
            // SRAM AR 锁定直至握手完成
            if (sram_ar_lock_q != LOCK_NONE) begin
                if (sram_xbar_axi_ARREADY) begin
                    sram_ar_lock_q <= LOCK_NONE;
                end
            end else if (!sram_xbar_axi_ARREADY) begin
                if (m1_sram_ar_grant)      sram_ar_lock_q <= LOCK_M1;
                else if (m0_sram_ar_grant) sram_ar_lock_q <= LOCK_M0;
                else if (m2_sram_ar_grant) sram_ar_lock_q <= LOCK_M2;
            end

            // BootROM AR 锁定直至握手完成
            if (bootrom_ar_lock_q != LOCK_NONE) begin
                if (bootrom_xbar_axi_ARREADY) begin
                    bootrom_ar_lock_q <= LOCK_NONE;
                end
            end else if (!bootrom_xbar_axi_ARREADY) begin
                if (m1_bootrom_ar_grant)      bootrom_ar_lock_q <= LOCK_M1;
                else if (m0_bootrom_ar_grant) bootrom_ar_lock_q <= LOCK_M0;
            end

            // M1 共享从端 AR 寄存优先级令牌：默认 M0 优先以切断 M1->M0_ARREADY 组合路径，
            // 若 M1 同拍被阻塞则下一拍独占优先权，保证无饥饿且零额外空闲延迟
            if (m1_sram_ar_trans || !m1_sram_ar_req_elig) begin
                sram_ar_m1_prio_q <= 1'b0;
            end else if (m1_sram_ar_req_elig && !m1_sram_ar_grant) begin
                sram_ar_m1_prio_q <= 1'b1;
            end

            if (m1_bootrom_ar_trans || !m1_bootrom_ar_req_elig) begin
                bootrom_ar_m1_prio_q <= 1'b0;
            end else if (m1_bootrom_ar_req_elig && !m1_bootrom_ar_grant) begin
                bootrom_ar_m1_prio_q <= 1'b1;
            end

            // M2 SRAM AW 锁定
            if (sram_xbar_axi_AWREADY || !M2_AXI_AWVALID) begin
                sram_aw_lock_m2_q <= 1'b0;
            end else if (m2_sram_aw_grant) begin
                sram_aw_lock_m2_q <= 1'b1;
            end

            // M2 DTCM AR 锁定
            if (dtcm_xbar_axi_ARREADY || !M2_AXI_ARVALID) begin
                dtcm_ar_lock_m2_q <= 1'b0;
            end else if (m2_dtcm_ar_grant) begin
                dtcm_ar_lock_m2_q <= 1'b1;
            end

            // M2 DTCM AW 锁定
            if (dtcm_xbar_axi_AWREADY || !M2_AXI_AWVALID) begin
                dtcm_aw_lock_m2_q <= 1'b0;
            end else if (m2_dtcm_aw_grant) begin
                dtcm_aw_lock_m2_q <= 1'b1;
            end
        end
    end

    // 读地址请求判定
    assign m0_has_sram_ar_req    = m0_fabric_axi_arvalid && is_m0_sram_r;
    assign m0_has_bootrom_ar_req = m0_fabric_axi_arvalid && is_m0_bootrom_r;

    assign m1_has_sram_ar_req    = m1_fabric_axi_arvalid && is_m1_sram_r;
    assign m1_has_bootrom_ar_req = m1_fabric_axi_arvalid && is_m1_bootrom_r;
    assign m1_has_itcm_ar_req    = m1_fabric_axi_arvalid && is_m1_itcm_r;
    assign m1_has_dtcm_ar_req    = m1_fabric_axi_arvalid && is_m1_dtcm_r;
    assign m1_has_dm_ar_req      = m1_fabric_axi_arvalid && is_m1_dm_r;
    assign m1_has_apb_ar_req     = m1_fabric_axi_arvalid && is_m1_apb_r;
    assign m1_has_clint_ar_req   = m1_fabric_axi_arvalid && is_m1_clint_r;
    assign m1_has_plic_ar_req    = m1_fabric_axi_arvalid && is_m1_plic_r;
    assign m1_has_npu_ar_req     = m1_fabric_axi_arvalid && is_m1_npu_r;
    assign m1_has_ddr_ar_req     = m1_fabric_axi_arvalid && is_m1_ddr_r;

    // 具备发起资格的共享从端读请求（用于在同拍仲裁中区分优先级）
    logic m1_sram_ar_req_elig;
    logic m0_sram_ar_req_elig;
    logic m2_sram_ar_req_elig;

    assign m1_sram_ar_req_elig    = m1_has_sram_ar_req    && m1_ar_allow_mask[0];
    assign m0_sram_ar_req_elig    = m0_has_sram_ar_req    && !m0_has_active_bootrom_r && !m0_decerr_r_active_q;
    assign m2_sram_ar_req_elig    = is_m2_sram_r && M2_AXI_ARVALID &&
                                  !m2_sram_r_active_q && !m2_dtcm_r_active_q && !dtcm_ar_lock_m2_q;

    logic m1_bootrom_ar_req_elig;
    logic m0_bootrom_ar_req_elig;

    assign m1_bootrom_ar_req_elig = m1_has_bootrom_ar_req && m1_ar_allow_mask[1];
    assign m0_bootrom_ar_req_elig = m0_has_bootrom_ar_req && !m0_has_active_sram_r && !m0_decerr_r_active_q;

    // SRAM AR 仲裁：默认 M0 > M1 > M2，M1 冲突后由 sram_ar_m1_prio_q 提升为 M1 > M0 > M2
    assign m0_sram_ar_grant = (sram_ar_lock_q == LOCK_M0) ||
                              ((sram_ar_lock_q == LOCK_NONE) && !sram_ar_m1_prio_q &&
                               m0_sram_ar_req_elig && !sram_r_owner_full);
    assign m1_sram_ar_grant = (sram_ar_lock_q == LOCK_M1) ||
                              ((sram_ar_lock_q == LOCK_NONE) && m1_sram_ar_req_elig &&
                               (sram_ar_m1_prio_q || !m0_sram_ar_req_elig) && !sram_r_owner_full);
    assign m2_sram_ar_grant = (sram_ar_lock_q == LOCK_M2) ||
                              ((sram_ar_lock_q == LOCK_NONE) && !sram_ar_m1_prio_q &&
                               m2_sram_ar_req_elig && !m1_sram_ar_req_elig &&
                               !m0_sram_ar_req_elig && !sram_r_owner_full);

    // BootROM AR 仲裁：默认 M0 > M1，M1 冲突后由 bootrom_ar_m1_prio_q 提升为 M1 > M0
    assign m0_bootrom_ar_grant = (bootrom_ar_lock_q == LOCK_M0) ||
                                 ((bootrom_ar_lock_q == LOCK_NONE) && !bootrom_ar_m1_prio_q &&
                                  m0_bootrom_ar_req_elig && !bootrom_r_owner_full);
    assign m1_bootrom_ar_grant = (bootrom_ar_lock_q == LOCK_M1) ||
                                 ((bootrom_ar_lock_q == LOCK_NONE) && m1_bootrom_ar_req_elig &&
                                  (bootrom_ar_m1_prio_q || !m0_bootrom_ar_req_elig) && !bootrom_r_owner_full);

    // M0 未命中地址时串行进入 DECERR 响应
    assign m0_decerr_ar_grant = m0_fabric_axi_arvalid && is_m0_decerr_r &&
                                !m0_has_active_sram_r && !m0_has_active_bootrom_r && !m0_decerr_r_active_q;

    // 其余从端 M1 AR 授权（DTCM 与 M2 共享，M1 优先）
    assign m1_itcm_ar_grant  = m1_has_itcm_ar_req  && m1_ar_allow_mask[2];
    assign m1_dtcm_ar_grant  = m1_has_dtcm_ar_req  && m1_ar_allow_mask[3] &&
                               !m2_dtcm_r_active_q && !dtcm_ar_lock_m2_q;
    assign m1_dm_ar_grant    = m1_has_dm_ar_req    && m1_ar_allow_mask[4];
    assign m1_apb_ar_grant   = m1_has_apb_ar_req   && m1_ar_allow_mask[5];
    assign m1_clint_ar_grant = m1_has_clint_ar_req && m1_ar_allow_mask[6];
    assign m1_plic_ar_grant  = m1_has_plic_ar_req  && m1_ar_allow_mask[7];
    assign m1_npu_ar_grant    = m1_has_npu_ar_req   && m1_ar_allow_mask[8];
    assign m1_ddr_ar_grant    = m1_has_ddr_ar_req   && m1_ar_allow_mask[9];
    assign m1_decerr_ar_grant = m1_fabric_axi_arvalid && is_m1_decerr_r &&
                                !m1_r_any_active_q && !m1_decerr_r_active_q;

    assign m2_dtcm_ar_grant = dtcm_ar_lock_m2_q ||
                              (is_m2_dtcm_r && M2_AXI_ARVALID &&
                               !m2_dtcm_r_active_q && !m2_sram_r_active_q && (sram_ar_lock_q != LOCK_M2) &&
                               !m1_has_active_dtcm_r && !m1_has_dtcm_ar_req);

    assign m2_sram_ar_trans = m2_sram_ar_grant && sram_xbar_axi_ARREADY;
    assign m2_dtcm_ar_trans = m2_dtcm_ar_grant && dtcm_xbar_axi_ARREADY;
    assign m2_dtcm_r_owned  = m2_dtcm_r_active_q || m2_dtcm_ar_trans;

    // -------------------------------------------------------------------------
    // 读响应选择与 RREADY 分发
    // -------------------------------------------------------------------------
    // 直接使用预寄存的 1-bit 队头归属与从端选择标志，消除 R 通道上的归约与高扇出 LUT
    logic m2_sram_r_selected;

    assign m2_sram_r_selected    = sram_r_owner_is_m2_q;

    assign m0_select_sram_r      = sram_r_owner_is_m0_q;
    assign m0_select_bootrom_r   = bootrom_r_owner_is_m0_q;

    assign m1_select_sram_r      = sram_r_owner_is_m1_q;
    assign m1_select_sram_r_ctrl = sram_r_owner_is_m1_ctrl_q;
    assign m1_select_bootrom_r   = bootrom_r_owner_is_m1_q;
    assign m1_select_itcm_r      = m1_select_r_q[2];
    assign m1_select_dtcm_r      = m1_select_r_q[3];
    assign m1_select_dm_r        = m1_select_r_q[4];
    assign m1_select_apb_r       = m1_select_r_q[5];
    assign m1_select_clint_r     = m1_select_r_q[6];
    assign m1_select_plic_r      = m1_select_r_q[7];
    assign m1_select_npu_r       = m1_select_r_q[8];
    assign m1_select_ddr_r       = m1_select_r_q[9];

    // M0 RREADY 与从端 RVALID 解耦：FIFO 未满或 M0 就绪即可接收
    logic m0_can_accept_r;

    assign m0_can_accept_r    = !m0_rdata_full || m0_fabric_axi_rready;
    assign m0_sram_rready    = m0_select_sram_r    && m0_can_accept_r;
    assign m0_bootrom_rready = m0_select_bootrom_r && m0_can_accept_r;

    assign m1_sram_rready    = m1_select_sram_r_ctrl && m1_fabric_axi_rready;
    assign m1_bootrom_rready = m1_select_bootrom_r && m1_fabric_axi_rready;
    assign m1_itcm_rready    = m1_select_itcm_r    && m1_fabric_axi_rready;
    assign m1_dtcm_rready    = m1_select_dtcm_r    && m1_fabric_axi_rready;
    assign m1_dm_rready      = m1_select_dm_r      && m1_fabric_axi_rready;
    assign m1_apb_rready     = m1_select_apb_r     && m1_fabric_axi_rready;
    assign m1_clint_rready   = m1_select_clint_r   && m1_fabric_axi_rready;
    assign m1_plic_rready    = m1_select_plic_r    && m1_fabric_axi_rready;
    assign m1_npu_rready     = m1_select_npu_r     && m1_fabric_axi_rready;
    assign m1_ddr_rready     = m1_select_ddr_r     && m1_fabric_axi_rready;

    // -------------------------------------------------------------------------
    // 写地址授权（M1 优先于 M2；SRAM 与 DTCM 由 M1/M2 共享）
    // -------------------------------------------------------------------------
    assign m1_has_sram_aw_req    = m1_fabric_axi_awvalid && is_m1_sram_w;
    assign m1_has_bootrom_aw_req = m1_fabric_axi_awvalid && is_m1_bootrom_w;
    assign m1_has_itcm_aw_req    = m1_fabric_axi_awvalid && is_m1_itcm_w;
    assign m1_has_dtcm_aw_req    = m1_fabric_axi_awvalid && is_m1_dtcm_w;
    assign m1_has_dm_aw_req      = m1_fabric_axi_awvalid && is_m1_dm_w;
    assign m1_has_apb_aw_req     = m1_fabric_axi_awvalid && is_m1_apb_w;
    assign m1_has_clint_aw_req   = m1_fabric_axi_awvalid && is_m1_clint_w;
    assign m1_has_plic_aw_req    = m1_fabric_axi_awvalid && is_m1_plic_w;
    assign m1_has_npu_aw_req     = m1_fabric_axi_awvalid && is_m1_npu_w;
    assign m1_has_ddr_aw_req     = m1_fabric_axi_awvalid && is_m1_ddr_w;

    assign m1_sram_aw_grant    = m1_has_sram_aw_req    && m1_aw_allow_mask[0] &&
                                 !m2_sram_w_active_q   && !sram_aw_lock_m2_q;
    assign m1_bootrom_aw_grant = m1_has_bootrom_aw_req && m1_aw_allow_mask[1];
    assign m1_itcm_aw_grant    = m1_has_itcm_aw_req    && m1_aw_allow_mask[2];
    assign m1_dtcm_aw_grant    = m1_has_dtcm_aw_req    && m1_aw_allow_mask[3] &&
                                 !m2_dtcm_w_active_q   && !dtcm_aw_lock_m2_q;
    assign m1_dm_aw_grant      = m1_has_dm_aw_req      && m1_aw_allow_mask[4];
    assign m1_apb_aw_grant     = m1_has_apb_aw_req     && m1_aw_allow_mask[5];
    assign m1_clint_aw_grant   = m1_has_clint_aw_req   && m1_aw_allow_mask[6];
    assign m1_plic_aw_grant    = m1_has_plic_aw_req    && m1_aw_allow_mask[7];
    assign m1_npu_aw_grant     = m1_has_npu_aw_req     && m1_aw_allow_mask[8];
    assign m1_ddr_aw_grant     = m1_has_ddr_aw_req     && m1_aw_allow_mask[9];
    assign m1_decerr_aw_grant  = m1_fabric_axi_awvalid && is_m1_decerr_w &&
                                 !m1_wb_any_active_q && !m1_decerr_wb_active;

    assign m2_sram_aw_grant = sram_aw_lock_m2_q ||
                              (is_m2_sram_w && M2_AXI_AWVALID &&
                               !m2_sram_w_active_q && !m2_dtcm_w_active_q && !dtcm_aw_lock_m2_q &&
                               !m1_has_active_sram_w && !m1_has_active_sram_b &&
                               !m1_has_sram_aw_req);
    assign m2_dtcm_aw_grant = dtcm_aw_lock_m2_q ||
                              (is_m2_dtcm_w && M2_AXI_AWVALID &&
                               !m2_dtcm_w_active_q && !m2_sram_w_active_q && !sram_aw_lock_m2_q &&
                               !m1_has_active_dtcm_w && !m1_has_active_dtcm_b &&
                               !m1_has_dtcm_aw_req);

    assign m2_sram_aw_trans = m2_sram_aw_grant && sram_xbar_axi_AWREADY;
    assign m2_dtcm_aw_trans = m2_dtcm_aw_grant && dtcm_xbar_axi_AWREADY;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m2_sram_r_active_q <= 1'b0;
            m2_sram_w_active_q <= 1'b0;
            m2_dtcm_r_active_q <= 1'b0;
            m2_dtcm_w_active_q <= 1'b0;
        end else begin
            if (m2_sram_ar_trans)
                m2_sram_r_active_q <= 1'b1;
            else if (m2_sram_r_trans)
                m2_sram_r_active_q <= 1'b0;

            if (m2_sram_aw_trans)
                m2_sram_w_active_q <= 1'b1;
            else if (m2_sram_b_trans)
                m2_sram_w_active_q <= 1'b0;

            if (m2_dtcm_ar_trans)
                m2_dtcm_r_active_q <= 1'b1;
            else if (m2_dtcm_r_trans)
                m2_dtcm_r_active_q <= 1'b0;

            if (m2_dtcm_aw_trans)
                m2_dtcm_w_active_q <= 1'b1;
            else if (m2_dtcm_b_trans)
                m2_dtcm_w_active_q <= 1'b0;
        end
    end

    // W/B 通道目标选择
    // 结合 1-bit 写数据活跃寄存器与独热从端锁存信号生成 W 选择，消除 4-bit 计数器归约
    assign m1_select_sram_w    = m1_w_any_active_q ? m1_slave_sel_w[0] : m1_sram_aw_trans;
    assign m1_select_bootrom_w = m1_w_any_active_q ? m1_slave_sel_w[1] : m1_bootrom_aw_trans;
    assign m1_select_itcm_w    = m1_w_any_active_q ? m1_slave_sel_w[2] : m1_itcm_aw_trans;
    assign m1_select_dtcm_w    = m1_w_any_active_q ? m1_slave_sel_w[3] : m1_dtcm_aw_trans;
    assign m1_select_dm_w      = m1_w_any_active_q ? m1_slave_sel_w[4] : m1_dm_aw_trans;
    assign m1_select_apb_w     = m1_w_any_active_q ? m1_slave_sel_w[5] : m1_apb_aw_trans;
    assign m1_select_clint_w   = m1_w_any_active_q ? m1_slave_sel_w[6] : m1_clint_aw_trans;
    assign m1_select_plic_w    = m1_w_any_active_q ? m1_slave_sel_w[7] : m1_plic_aw_trans;
    assign m1_select_npu_w     = m1_w_any_active_q ? m1_slave_sel_w[8] : m1_npu_aw_trans;
    assign m1_select_ddr_w     = m1_w_any_active_q ? m1_slave_sel_w[9] : m1_ddr_aw_trans;

    // 结合 1-bit 写活跃寄存器与独热从端锁存信号生成写响应选择
    assign m1_select_sram_b    = m1_slave_sel_b[0] && m1_wb_any_active_q;
    assign m1_select_bootrom_b = m1_slave_sel_b[1] && m1_wb_any_active_q;
    assign m1_select_itcm_b    = m1_slave_sel_b[2] && m1_wb_any_active_q;
    assign m1_select_dtcm_b    = m1_slave_sel_b[3] && m1_wb_any_active_q;
    assign m1_select_dm_b      = m1_slave_sel_b[4] && m1_wb_any_active_q;
    assign m1_select_apb_b     = m1_slave_sel_b[5] && m1_wb_any_active_q;
    assign m1_select_clint_b   = m1_slave_sel_b[6] && m1_wb_any_active_q;
    assign m1_select_plic_b    = m1_slave_sel_b[7] && m1_wb_any_active_q;
    assign m1_select_npu_b     = m1_slave_sel_b[8] && m1_wb_any_active_q;
    assign m1_select_ddr_b     = m1_slave_sel_b[9] && m1_wb_any_active_q;

    // -------------------------------------------------------------------------
    // 外设从端时钟复位直连
    // -------------------------------------------------------------------------
    assign OM0_AXI_ACLK    = clk;
    assign OM0_AXI_ARESETN = rst_n;
    assign OM1_AXI_ACLK    = clk;
    assign OM1_AXI_ARESETN = rst_n;
    assign OM2_AXI_ACLK    = clk;
    assign OM2_AXI_ARESETN = rst_n;
    assign OM3_AXI_ACLK    = clk;
    assign OM3_AXI_ARESETN = rst_n;

    // -------------------------------------------------------------------------
    // AR 通道路由至 10 路从端
    // -------------------------------------------------------------------------
    logic sram_ar_sel_m1;
    logic sram_ar_sel_m2;

    assign sram_ar_sel_m1 = (sram_ar_lock_q == LOCK_M1) ||
                          ((sram_ar_lock_q == LOCK_NONE) && m1_sram_ar_req_elig &&
                           (sram_ar_m1_prio_q || !m0_sram_ar_req_elig));
    assign sram_ar_sel_m2 = (sram_ar_lock_q == LOCK_M2) ||
                          ((sram_ar_lock_q == LOCK_NONE) && !sram_ar_m1_prio_q &&
                           m2_sram_ar_req_elig && !m1_sram_ar_req_elig && !m0_sram_ar_req_elig);

    assign sram_xbar_axi_ARADDR  = sram_ar_sel_m1 ? m1_fabric_axi_araddr  :
        (sram_ar_sel_m2 ? M2_AXI_ARADDR  : m0_fabric_axi_araddr);
    assign sram_xbar_axi_ARID    = sram_ar_sel_m1 ? m1_fabric_axi_arid    :
        (sram_ar_sel_m2 ? M2_AXI_ARID    : m0_fabric_axi_arid);
    assign sram_xbar_axi_ARLEN   = sram_ar_sel_m1 ? m1_fabric_axi_arlen   :
        (sram_ar_sel_m2 ? M2_AXI_ARLEN   : m0_fabric_axi_arlen);
    assign sram_xbar_axi_ARSIZE  = sram_ar_sel_m1 ? m1_fabric_axi_arsize  :
        (sram_ar_sel_m2 ? M2_AXI_ARSIZE  : m0_fabric_axi_arsize);
    assign sram_xbar_axi_ARBURST = sram_ar_sel_m1 ? m1_fabric_axi_arburst :
        (sram_ar_sel_m2 ? M2_AXI_ARBURST : m0_fabric_axi_arburst);
    assign sram_xbar_axi_ARLOCK  = sram_ar_sel_m1 ? m1_fabric_axi_arlock  :
        (sram_ar_sel_m2 ? M2_AXI_ARLOCK  : m0_fabric_axi_arlock);
    assign sram_xbar_axi_ARCACHE = sram_ar_sel_m1 ? m1_fabric_axi_arcache :
        (sram_ar_sel_m2 ? M2_AXI_ARCACHE : m0_fabric_axi_arcache);
    assign sram_xbar_axi_ARPROT  = sram_ar_sel_m1 ? m1_fabric_axi_arprot  :
        (sram_ar_sel_m2 ? M2_AXI_ARPROT  : m0_fabric_axi_arprot);
    assign sram_xbar_axi_ARQOS   = sram_ar_sel_m1 ? m1_fabric_axi_arqos   :
        (sram_ar_sel_m2 ? M2_AXI_ARQOS   : m0_fabric_axi_arqos);
    assign sram_xbar_axi_ARVALID = m1_sram_ar_grant || m0_sram_ar_grant || m2_sram_ar_grant;

    logic bootrom_ar_sel_m1;

    assign bootrom_ar_sel_m1 = (bootrom_ar_lock_q == LOCK_M1) ||
                             ((bootrom_ar_lock_q == LOCK_NONE) && m1_bootrom_ar_req_elig &&
                              (bootrom_ar_m1_prio_q || !m0_bootrom_ar_req_elig));

    assign bootrom_xbar_axi_ARADDR  = bootrom_ar_sel_m1 ? m1_fabric_axi_araddr  : m0_fabric_axi_araddr;
    assign bootrom_xbar_axi_ARID    = bootrom_ar_sel_m1 ? m1_fabric_axi_arid    : m0_fabric_axi_arid;
    assign bootrom_xbar_axi_ARLEN   = bootrom_ar_sel_m1 ? m1_fabric_axi_arlen   : m0_fabric_axi_arlen;
    assign bootrom_xbar_axi_ARSIZE  = bootrom_ar_sel_m1 ? m1_fabric_axi_arsize  : m0_fabric_axi_arsize;
    assign bootrom_xbar_axi_ARBURST = bootrom_ar_sel_m1 ? m1_fabric_axi_arburst : m0_fabric_axi_arburst;
    assign bootrom_xbar_axi_ARLOCK  = bootrom_ar_sel_m1 ? m1_fabric_axi_arlock  : m0_fabric_axi_arlock;
    assign bootrom_xbar_axi_ARCACHE = bootrom_ar_sel_m1 ? m1_fabric_axi_arcache : m0_fabric_axi_arcache;
    assign bootrom_xbar_axi_ARPROT  = bootrom_ar_sel_m1 ? m1_fabric_axi_arprot  : m0_fabric_axi_arprot;
    assign bootrom_xbar_axi_ARQOS   = bootrom_ar_sel_m1 ? m1_fabric_axi_arqos   : m0_fabric_axi_arqos;
    assign bootrom_xbar_axi_ARVALID = m1_bootrom_ar_grant || m0_bootrom_ar_grant;

    assign itcm_xbar_axi_ARADDR  = m1_fabric_axi_araddr;
    assign itcm_xbar_axi_ARID    = m1_fabric_axi_arid;
    assign itcm_xbar_axi_ARLEN   = m1_fabric_axi_arlen;
    assign itcm_xbar_axi_ARSIZE  = m1_fabric_axi_arsize;
    assign itcm_xbar_axi_ARBURST = m1_fabric_axi_arburst;
    assign itcm_xbar_axi_ARLOCK  = m1_fabric_axi_arlock;
    assign itcm_xbar_axi_ARCACHE = m1_fabric_axi_arcache;
    assign itcm_xbar_axi_ARPROT  = m1_fabric_axi_arprot;
    assign itcm_xbar_axi_ARQOS   = m1_fabric_axi_arqos;
    assign itcm_xbar_axi_ARVALID = m1_itcm_ar_grant;

    assign dtcm_xbar_axi_ARADDR  = m2_dtcm_ar_grant ? M2_AXI_ARADDR  : m1_fabric_axi_araddr;
    assign dtcm_xbar_axi_ARID    = m2_dtcm_ar_grant ? M2_AXI_ARID    : m1_fabric_axi_arid;
    assign dtcm_xbar_axi_ARLEN   = m2_dtcm_ar_grant ? M2_AXI_ARLEN   : m1_fabric_axi_arlen;
    assign dtcm_xbar_axi_ARSIZE  = m2_dtcm_ar_grant ? M2_AXI_ARSIZE  : m1_fabric_axi_arsize;
    assign dtcm_xbar_axi_ARBURST = m2_dtcm_ar_grant ? M2_AXI_ARBURST : m1_fabric_axi_arburst;
    assign dtcm_xbar_axi_ARLOCK  = m2_dtcm_ar_grant ? M2_AXI_ARLOCK  : m1_fabric_axi_arlock;
    assign dtcm_xbar_axi_ARCACHE = m2_dtcm_ar_grant ? M2_AXI_ARCACHE : m1_fabric_axi_arcache;
    assign dtcm_xbar_axi_ARPROT  = m2_dtcm_ar_grant ? M2_AXI_ARPROT  : m1_fabric_axi_arprot;
    assign dtcm_xbar_axi_ARQOS   = m2_dtcm_ar_grant ? M2_AXI_ARQOS   : m1_fabric_axi_arqos;
    assign dtcm_xbar_axi_ARVALID = m1_dtcm_ar_grant || m2_dtcm_ar_grant;

    assign dm_xbar_axi_ARADDR    = m1_fabric_axi_araddr;
    assign dm_xbar_axi_ARID      = m1_fabric_axi_arid;
    assign dm_xbar_axi_ARLEN     = m1_fabric_axi_arlen;
    assign dm_xbar_axi_ARSIZE    = m1_fabric_axi_arsize;
    assign dm_xbar_axi_ARBURST   = m1_fabric_axi_arburst;
    assign dm_xbar_axi_ARLOCK    = m1_fabric_axi_arlock;
    assign dm_xbar_axi_ARCACHE   = m1_fabric_axi_arcache;
    assign dm_xbar_axi_ARPROT    = m1_fabric_axi_arprot;
    assign dm_xbar_axi_ARQOS     = m1_fabric_axi_arqos;
    assign dm_xbar_axi_ARVALID   = m1_dm_ar_grant;

    assign om0_xbar_axi_ARADDR   = m1_fabric_axi_araddr;
    assign om0_xbar_axi_ARID     = m1_fabric_axi_arid;
    assign om0_xbar_axi_ARLEN    = m1_fabric_axi_arlen;
    assign om0_xbar_axi_ARSIZE   = m1_fabric_axi_arsize;
    assign om0_xbar_axi_ARBURST  = m1_fabric_axi_arburst;
    assign om0_xbar_axi_ARLOCK   = m1_fabric_axi_arlock;
    assign om0_xbar_axi_ARCACHE  = m1_fabric_axi_arcache;
    assign om0_xbar_axi_ARPROT   = m1_fabric_axi_arprot;
    assign om0_xbar_axi_ARQOS    = m1_fabric_axi_arqos;
    assign om0_xbar_axi_ARVALID  = m1_apb_ar_grant;

    assign om1_xbar_axi_ARADDR   = m1_fabric_axi_araddr;
    assign om1_xbar_axi_ARID     = m1_fabric_axi_arid;
    assign om1_xbar_axi_ARLEN    = m1_fabric_axi_arlen;
    assign om1_xbar_axi_ARSIZE   = m1_fabric_axi_arsize;
    assign om1_xbar_axi_ARBURST  = m1_fabric_axi_arburst;
    assign om1_xbar_axi_ARLOCK   = m1_fabric_axi_arlock;
    assign om1_xbar_axi_ARCACHE  = m1_fabric_axi_arcache;
    assign om1_xbar_axi_ARPROT   = m1_fabric_axi_arprot;
    assign om1_xbar_axi_ARQOS    = m1_fabric_axi_arqos;
    assign om1_xbar_axi_ARVALID  = m1_clint_ar_grant;

    assign om2_xbar_axi_ARADDR   = m1_fabric_axi_araddr;
    assign om2_xbar_axi_ARID     = m1_fabric_axi_arid;
    assign om2_xbar_axi_ARLEN    = m1_fabric_axi_arlen;
    assign om2_xbar_axi_ARSIZE   = m1_fabric_axi_arsize;
    assign om2_xbar_axi_ARBURST  = m1_fabric_axi_arburst;
    assign om2_xbar_axi_ARLOCK   = m1_fabric_axi_arlock;
    assign om2_xbar_axi_ARCACHE  = m1_fabric_axi_arcache;
    assign om2_xbar_axi_ARPROT   = m1_fabric_axi_arprot;
    assign om2_xbar_axi_ARQOS    = m1_fabric_axi_arqos;
    assign om2_xbar_axi_ARVALID  = m1_plic_ar_grant;

    assign om3_xbar_axi_ARADDR   = m1_fabric_axi_araddr;
    assign om3_xbar_axi_ARID     = m1_fabric_axi_arid;
    assign om3_xbar_axi_ARLEN    = m1_fabric_axi_arlen;
    assign om3_xbar_axi_ARSIZE   = m1_fabric_axi_arsize;
    assign om3_xbar_axi_ARBURST  = m1_fabric_axi_arburst;
    assign om3_xbar_axi_ARLOCK   = m1_fabric_axi_arlock;
    assign om3_xbar_axi_ARCACHE  = m1_fabric_axi_arcache;
    assign om3_xbar_axi_ARPROT   = m1_fabric_axi_arprot;
    assign om3_xbar_axi_ARQOS    = m1_fabric_axi_arqos;
    assign om3_xbar_axi_ARVALID  = m1_npu_ar_grant;

    assign om4_xbar_axi_ARADDR   = m1_fabric_axi_araddr;
    assign om4_xbar_axi_ARID     = m1_fabric_axi_arid;
    assign om4_xbar_axi_ARLEN    = m1_fabric_axi_arlen;
    assign om4_xbar_axi_ARSIZE   = m1_fabric_axi_arsize;
    assign om4_xbar_axi_ARBURST  = m1_fabric_axi_arburst;
    assign om4_xbar_axi_ARLOCK   = m1_fabric_axi_arlock;
    assign om4_xbar_axi_ARCACHE  = m1_fabric_axi_arcache;
    assign om4_xbar_axi_ARPROT   = m1_fabric_axi_arprot;
    assign om4_xbar_axi_ARQOS    = m1_fabric_axi_arqos;
    assign om4_xbar_axi_ARVALID  = m1_ddr_ar_grant;

    // ARREADY 与本端 ARVALID 解耦，且 M0_ARREADY 不依赖组合 M1 AR 请求（仅受寄存令牌门控）
    assign m0_fabric_axi_arready =
        (((sram_ar_lock_q == LOCK_M0) ||
          ((sram_ar_lock_q == LOCK_NONE) && !sram_ar_m1_prio_q && is_m0_sram_r &&
           !m0_has_active_bootrom_r && !m0_decerr_r_active_q &&
           !sram_r_owner_full)) && sram_xbar_axi_ARREADY) ||
        (((bootrom_ar_lock_q == LOCK_M0) ||
          ((bootrom_ar_lock_q == LOCK_NONE) && !bootrom_ar_m1_prio_q && is_m0_bootrom_r &&
           !m0_has_active_sram_r && !m0_decerr_r_active_q &&
           !bootrom_r_owner_full)) && bootrom_xbar_axi_ARREADY) ||
        (is_m0_decerr_r && !m0_has_active_sram_r && !m0_has_active_bootrom_r && !m0_decerr_r_active_q);

    assign m1_fabric_axi_arready =
        (((sram_ar_lock_q == LOCK_M1) ||
          ((sram_ar_lock_q == LOCK_NONE) && is_m1_sram_r && m1_ar_allow_mask[0] &&
           (sram_ar_m1_prio_q || !m0_sram_ar_req_elig) && !sram_r_owner_full)) && sram_xbar_axi_ARREADY) ||
        (((bootrom_ar_lock_q == LOCK_M1) ||
          ((bootrom_ar_lock_q == LOCK_NONE) && is_m1_bootrom_r && m1_ar_allow_mask[1] &&
           (bootrom_ar_m1_prio_q || !m0_bootrom_ar_req_elig) && !bootrom_r_owner_full)) && bootrom_xbar_axi_ARREADY) ||
        (is_m1_itcm_r  && m1_ar_allow_mask[2] && itcm_xbar_axi_ARREADY) ||
        (is_m1_dtcm_r  && m1_ar_allow_mask[3] && !m2_dtcm_r_active_q && !dtcm_ar_lock_m2_q && dtcm_xbar_axi_ARREADY) ||
        (is_m1_dm_r    && m1_ar_allow_mask[4] && dm_xbar_axi_ARREADY)   ||
        (is_m1_apb_r   && m1_ar_allow_mask[5] && om0_xbar_axi_ARREADY)  ||
        (is_m1_clint_r && m1_ar_allow_mask[6] && om1_xbar_axi_ARREADY)  ||
        (is_m1_plic_r  && m1_ar_allow_mask[7] && om2_xbar_axi_ARREADY)  ||
        (is_m1_npu_r   && m1_ar_allow_mask[8] && om3_xbar_axi_ARREADY)  ||
        (is_m1_ddr_r   && m1_ar_allow_mask[9] && om4_xbar_axi_ARREADY)  ||
        (is_m1_decerr_r && !m1_r_any_active_q && !m1_decerr_r_active_q);

    assign M2_AXI_ARREADY =
        (((sram_ar_lock_q == LOCK_M2) ||
          ((sram_ar_lock_q == LOCK_NONE) && !sram_ar_m1_prio_q && is_m2_sram_r &&
           !m2_sram_r_active_q && !m2_dtcm_r_active_q && !dtcm_ar_lock_m2_q &&
           !m1_sram_ar_req_elig && !m0_sram_ar_req_elig && !sram_r_owner_full)) && sram_xbar_axi_ARREADY) ||
        ((dtcm_ar_lock_m2_q ||
          (is_m2_dtcm_r && !m2_dtcm_r_active_q && !m2_sram_r_active_q && (sram_ar_lock_q != LOCK_M2) &&
           !m1_has_active_dtcm_r && !m1_has_dtcm_ar_req)) && dtcm_xbar_axi_ARREADY);

    // -------------------------------------------------------------------------
    // R 通道返回路由
    // -------------------------------------------------------------------------
    assign m0_fabric_axi_rdata  = m0_decerr_r_active_q ? '0 :
                                  (!m0_rdata_empty ? m0_rdata_rdata[m0_rdata_rd_ptr] : m0_slave_rdata);
    assign m0_fabric_axi_rresp  = m0_decerr_r_active_q ? 2'b11 :
                                  (!m0_rdata_empty ? m0_rdata_rresp[m0_rdata_rd_ptr] : m0_slave_rresp);
    assign m0_fabric_axi_rvalid = m0_decerr_r_active_q ? 1'b1 :
                                  (!m0_rdata_empty || m0_slave_rvalid);
    assign m0_fabric_axi_rid    = m0_decerr_r_active_q ? m0_decerr_rid_q :
                                  (!m0_rdata_empty ? m0_rdata_rid[m0_rdata_rd_ptr] : m0_slave_rid);
    assign m0_fabric_axi_rlast  = m0_decerr_r_active_q ? (m0_decerr_len_q == 8'd0) :
                                  (!m0_rdata_empty ? m0_rdata_rlast[m0_rdata_rd_ptr] : m0_slave_rlast);

    assign sram_xbar_axi_RREADY    = m0_sram_rready || m1_sram_rready || (m2_sram_r_selected && M2_AXI_RREADY);
    assign bootrom_xbar_axi_RREADY = m0_bootrom_rready || m1_bootrom_rready;
    assign itcm_xbar_axi_RREADY    = m1_itcm_rready;
    assign dtcm_xbar_axi_RREADY    = m1_dtcm_rready || (m2_dtcm_r_owned && M2_AXI_RREADY);
    assign dm_xbar_axi_RREADY      = m1_dm_rready;
    assign om0_xbar_axi_RREADY     = m1_apb_rready;
    assign om1_xbar_axi_RREADY     = m1_clint_rready;
    assign om2_xbar_axi_RREADY     = m1_plic_rready;
    assign om3_xbar_axi_RREADY     = m1_npu_rready;
    assign om4_xbar_axi_RREADY     = m1_ddr_rready;

    assign M2_AXI_RID    = m2_dtcm_r_owned    ? dtcm_xbar_axi_RID :
                           m2_sram_r_selected ? sram_xbar_axi_RID : '0;
    assign M2_AXI_RDATA  = m2_dtcm_r_owned    ? 64'(dtcm_xbar_axi_RDATA) :
                           m2_sram_r_selected ? 64'(sram_xbar_axi_RDATA) : 64'd0;
    assign M2_AXI_RRESP  = m2_dtcm_r_owned    ? dtcm_xbar_axi_RRESP :
                           m2_sram_r_selected ? sram_xbar_axi_RRESP : 2'b00;
    assign M2_AXI_RLAST  = m2_dtcm_r_owned    ? dtcm_xbar_axi_RLAST :
                           m2_sram_r_selected ? sram_xbar_axi_RLAST : 1'b0;
    assign M2_AXI_RVALID = (m2_dtcm_r_owned    && dtcm_xbar_axi_RVALID) ||
                           (m2_sram_r_selected && sram_xbar_axi_RVALID);
    assign m2_sram_r_trans = m2_sram_r_selected && sram_xbar_axi_RVALID && M2_AXI_RREADY && sram_xbar_axi_RLAST;
    assign m2_dtcm_r_trans = m2_dtcm_r_owned    && dtcm_xbar_axi_RVALID && M2_AXI_RREADY && dtcm_xbar_axi_RLAST;

    // m1_select_*_r 与 m1_decerr_r_active_q 严格互斥独热，采用平衡与或树替代优先链
    assign m1_fabric_axi_rdata = m1_decerr_r_active_q ? '0 : (
        ({C_AXI_DATA_WIDTH{m1_select_sram_r}}    & sram_xbar_axi_RDATA)    |
        ({C_AXI_DATA_WIDTH{m1_select_bootrom_r}} & bootrom_xbar_axi_RDATA) |
        ({C_AXI_DATA_WIDTH{m1_select_itcm_r}}    & itcm_xbar_axi_RDATA)    |
        ({C_AXI_DATA_WIDTH{m1_select_dtcm_r}}    & dtcm_xbar_axi_RDATA)    |
        ({C_AXI_DATA_WIDTH{m1_select_dm_r}}      & dm_xbar_axi_RDATA)      |
        ({C_AXI_DATA_WIDTH{m1_select_apb_r}}     & om0_xbar_axi_RDATA)     |
        ({C_AXI_DATA_WIDTH{m1_select_clint_r}}   & om1_xbar_axi_RDATA)     |
        ({C_AXI_DATA_WIDTH{m1_select_plic_r}}    & om2_xbar_axi_RDATA)     |
        ({C_AXI_DATA_WIDTH{m1_select_npu_r}}     & om3_xbar_axi_RDATA)     |
        ({C_AXI_DATA_WIDTH{m1_select_ddr_r}}     & om4_xbar_axi_RDATA));

    assign m1_fabric_axi_rresp = m1_decerr_r_active_q ? 2'b11 : (
        ({2{m1_select_sram_r}}    & sram_xbar_axi_RRESP)    |
        ({2{m1_select_bootrom_r}} & bootrom_xbar_axi_RRESP) |
        ({2{m1_select_itcm_r}}    & itcm_xbar_axi_RRESP)    |
        ({2{m1_select_dtcm_r}}    & dtcm_xbar_axi_RRESP)    |
        ({2{m1_select_dm_r}}      & dm_xbar_axi_RRESP)      |
        ({2{m1_select_apb_r}}     & om0_xbar_axi_RRESP)     |
        ({2{m1_select_clint_r}}   & om1_xbar_axi_RRESP)     |
        ({2{m1_select_plic_r}}    & om2_xbar_axi_RRESP)     |
        ({2{m1_select_npu_r}}     & om3_xbar_axi_RRESP)     |
        ({2{m1_select_ddr_r}}     & om4_xbar_axi_RRESP));

    assign m1_fabric_axi_rvalid = m1_decerr_r_active_q ||
        (m1_select_sram_r_ctrl && sram_xbar_axi_RVALID)  ||
        (m1_select_bootrom_r && bootrom_xbar_axi_RVALID) ||
        (m1_select_itcm_r    && itcm_xbar_axi_RVALID)    ||
        (m1_select_dtcm_r    && dtcm_xbar_axi_RVALID)    ||
        (m1_select_dm_r      && dm_xbar_axi_RVALID)      ||
        (m1_select_apb_r     && om0_xbar_axi_RVALID)     ||
        (m1_select_clint_r   && om1_xbar_axi_RVALID)     ||
        (m1_select_plic_r    && om2_xbar_axi_RVALID)     ||
        (m1_select_npu_r     && om3_xbar_axi_RVALID)     ||
        (m1_select_ddr_r     && om4_xbar_axi_RVALID);

    assign m1_fabric_axi_rid = m1_decerr_r_active_q ? m1_decerr_rid_q : (
        ({C_AXI_ID_WIDTH{m1_select_sram_r}}    & sram_xbar_axi_RID)    |
        ({C_AXI_ID_WIDTH{m1_select_bootrom_r}} & bootrom_xbar_axi_RID) |
        ({C_AXI_ID_WIDTH{m1_select_itcm_r}}    & itcm_xbar_axi_RID)    |
        ({C_AXI_ID_WIDTH{m1_select_dtcm_r}}    & dtcm_xbar_axi_RID)    |
        ({C_AXI_ID_WIDTH{m1_select_dm_r}}      & dm_xbar_axi_RID)      |
        ({C_AXI_ID_WIDTH{m1_select_apb_r}}     & om0_xbar_axi_RID)     |
        ({C_AXI_ID_WIDTH{m1_select_clint_r}}   & om1_xbar_axi_RID)     |
        ({C_AXI_ID_WIDTH{m1_select_plic_r}}    & om2_xbar_axi_RID)     |
        ({C_AXI_ID_WIDTH{m1_select_npu_r}}     & om3_xbar_axi_RID)     |
        ({C_AXI_ID_WIDTH{m1_select_ddr_r}}     & om4_xbar_axi_RID));

    assign m1_fabric_axi_rlast = m1_decerr_r_active_q ? (m1_decerr_rlen_q == 8'd0) : (
        (m1_select_sram_r    && sram_xbar_axi_RLAST)    ||
        (m1_select_bootrom_r && bootrom_xbar_axi_RLAST) ||
        (m1_select_itcm_r    && itcm_xbar_axi_RLAST)    ||
        (m1_select_dtcm_r    && dtcm_xbar_axi_RLAST)    ||
        (m1_select_dm_r      && dm_xbar_axi_RLAST)      ||
        (m1_select_apb_r     && om0_xbar_axi_RLAST)     ||
        (m1_select_clint_r   && om1_xbar_axi_RLAST)     ||
        (m1_select_plic_r    && om2_xbar_axi_RLAST)     ||
        (m1_select_npu_r     && om3_xbar_axi_RLAST)     ||
        (m1_select_ddr_r     && om4_xbar_axi_RLAST));

    // -------------------------------------------------------------------------
    // AW 通道路由至 10 路从端
    // -------------------------------------------------------------------------
    assign sram_xbar_axi_AWADDR  = m2_sram_aw_grant ? M2_AXI_AWADDR  : m1_fabric_axi_awaddr;
    assign sram_xbar_axi_AWID    = m2_sram_aw_grant ? M2_AXI_AWID    : m1_fabric_axi_awid;
    assign sram_xbar_axi_AWLEN   = m2_sram_aw_grant ? M2_AXI_AWLEN   : m1_fabric_axi_awlen;
    assign sram_xbar_axi_AWSIZE  = m2_sram_aw_grant ? M2_AXI_AWSIZE  : m1_fabric_axi_awsize;
    assign sram_xbar_axi_AWBURST = m2_sram_aw_grant ? M2_AXI_AWBURST : m1_fabric_axi_awburst;
    assign sram_xbar_axi_AWLOCK  = m2_sram_aw_grant ? M2_AXI_AWLOCK  : m1_fabric_axi_awlock;
    assign sram_xbar_axi_AWCACHE = m2_sram_aw_grant ? M2_AXI_AWCACHE : m1_fabric_axi_awcache;
    assign sram_xbar_axi_AWPROT  = m2_sram_aw_grant ? M2_AXI_AWPROT  : m1_fabric_axi_awprot;
    assign sram_xbar_axi_AWQOS   = m2_sram_aw_grant ? M2_AXI_AWQOS   : m1_fabric_axi_awqos;
    assign sram_xbar_axi_AWVALID = m1_sram_aw_grant || m2_sram_aw_grant;

    assign bootrom_xbar_axi_AWADDR  = m1_fabric_axi_awaddr;
    assign bootrom_xbar_axi_AWID    = m1_fabric_axi_awid;
    assign bootrom_xbar_axi_AWLEN   = m1_fabric_axi_awlen;
    assign bootrom_xbar_axi_AWSIZE  = m1_fabric_axi_awsize;
    assign bootrom_xbar_axi_AWBURST = m1_fabric_axi_awburst;
    assign bootrom_xbar_axi_AWLOCK  = m1_fabric_axi_awlock;
    assign bootrom_xbar_axi_AWCACHE = m1_fabric_axi_awcache;
    assign bootrom_xbar_axi_AWPROT  = m1_fabric_axi_awprot;
    assign bootrom_xbar_axi_AWQOS   = m1_fabric_axi_awqos;
    assign bootrom_xbar_axi_AWVALID = m1_bootrom_aw_grant;

    assign itcm_xbar_axi_AWADDR  = m1_fabric_axi_awaddr;
    assign itcm_xbar_axi_AWID    = m1_fabric_axi_awid;
    assign itcm_xbar_axi_AWLEN   = m1_fabric_axi_awlen;
    assign itcm_xbar_axi_AWSIZE  = m1_fabric_axi_awsize;
    assign itcm_xbar_axi_AWBURST = m1_fabric_axi_awburst;
    assign itcm_xbar_axi_AWLOCK  = m1_fabric_axi_awlock;
    assign itcm_xbar_axi_AWCACHE = m1_fabric_axi_awcache;
    assign itcm_xbar_axi_AWPROT  = m1_fabric_axi_awprot;
    assign itcm_xbar_axi_AWQOS   = m1_fabric_axi_awqos;
    assign itcm_xbar_axi_AWVALID = m1_itcm_aw_grant;

    assign dtcm_xbar_axi_AWADDR  = m2_dtcm_aw_grant ? M2_AXI_AWADDR  : m1_fabric_axi_awaddr;
    assign dtcm_xbar_axi_AWID    = m2_dtcm_aw_grant ? M2_AXI_AWID    : m1_fabric_axi_awid;
    assign dtcm_xbar_axi_AWLEN   = m2_dtcm_aw_grant ? M2_AXI_AWLEN   : m1_fabric_axi_awlen;
    assign dtcm_xbar_axi_AWSIZE  = m2_dtcm_aw_grant ? M2_AXI_AWSIZE  : m1_fabric_axi_awsize;
    assign dtcm_xbar_axi_AWBURST = m2_dtcm_aw_grant ? M2_AXI_AWBURST : m1_fabric_axi_awburst;
    assign dtcm_xbar_axi_AWLOCK  = m2_dtcm_aw_grant ? M2_AXI_AWLOCK  : m1_fabric_axi_awlock;
    assign dtcm_xbar_axi_AWCACHE = m2_dtcm_aw_grant ? M2_AXI_AWCACHE : m1_fabric_axi_awcache;
    assign dtcm_xbar_axi_AWPROT  = m2_dtcm_aw_grant ? M2_AXI_AWPROT  : m1_fabric_axi_awprot;
    assign dtcm_xbar_axi_AWQOS   = m2_dtcm_aw_grant ? M2_AXI_AWQOS   : m1_fabric_axi_awqos;
    assign dtcm_xbar_axi_AWVALID = m1_dtcm_aw_grant || m2_dtcm_aw_grant;

    assign dm_xbar_axi_AWADDR    = m1_fabric_axi_awaddr;
    assign dm_xbar_axi_AWID      = m1_fabric_axi_awid;
    assign dm_xbar_axi_AWLEN     = m1_fabric_axi_awlen;
    assign dm_xbar_axi_AWSIZE    = m1_fabric_axi_awsize;
    assign dm_xbar_axi_AWBURST   = m1_fabric_axi_awburst;
    assign dm_xbar_axi_AWLOCK    = m1_fabric_axi_awlock;
    assign dm_xbar_axi_AWCACHE   = m1_fabric_axi_awcache;
    assign dm_xbar_axi_AWPROT    = m1_fabric_axi_awprot;
    assign dm_xbar_axi_AWQOS     = m1_fabric_axi_awqos;
    assign dm_xbar_axi_AWVALID   = m1_dm_aw_grant;

    assign om0_xbar_axi_AWADDR   = m1_fabric_axi_awaddr;
    assign om0_xbar_axi_AWID     = m1_fabric_axi_awid;
    assign om0_xbar_axi_AWLEN    = m1_fabric_axi_awlen;
    assign om0_xbar_axi_AWSIZE   = m1_fabric_axi_awsize;
    assign om0_xbar_axi_AWBURST  = m1_fabric_axi_awburst;
    assign om0_xbar_axi_AWLOCK   = m1_fabric_axi_awlock;
    assign om0_xbar_axi_AWCACHE  = m1_fabric_axi_awcache;
    assign om0_xbar_axi_AWPROT   = m1_fabric_axi_awprot;
    assign om0_xbar_axi_AWQOS    = m1_fabric_axi_awqos;
    assign om0_xbar_axi_AWVALID  = m1_apb_aw_grant;

    assign om1_xbar_axi_AWADDR   = m1_fabric_axi_awaddr;
    assign om1_xbar_axi_AWID     = m1_fabric_axi_awid;
    assign om1_xbar_axi_AWLEN    = m1_fabric_axi_awlen;
    assign om1_xbar_axi_AWSIZE   = m1_fabric_axi_awsize;
    assign om1_xbar_axi_AWBURST  = m1_fabric_axi_awburst;
    assign om1_xbar_axi_AWLOCK   = m1_fabric_axi_awlock;
    assign om1_xbar_axi_AWCACHE  = m1_fabric_axi_awcache;
    assign om1_xbar_axi_AWPROT   = m1_fabric_axi_awprot;
    assign om1_xbar_axi_AWQOS    = m1_fabric_axi_awqos;
    assign om1_xbar_axi_AWVALID  = m1_clint_aw_grant;

    assign om2_xbar_axi_AWADDR   = m1_fabric_axi_awaddr;
    assign om2_xbar_axi_AWID     = m1_fabric_axi_awid;
    assign om2_xbar_axi_AWLEN    = m1_fabric_axi_awlen;
    assign om2_xbar_axi_AWSIZE   = m1_fabric_axi_awsize;
    assign om2_xbar_axi_AWBURST  = m1_fabric_axi_awburst;
    assign om2_xbar_axi_AWLOCK   = m1_fabric_axi_awlock;
    assign om2_xbar_axi_AWCACHE  = m1_fabric_axi_awcache;
    assign om2_xbar_axi_AWPROT   = m1_fabric_axi_awprot;
    assign om2_xbar_axi_AWQOS    = m1_fabric_axi_awqos;
    assign om2_xbar_axi_AWVALID  = m1_plic_aw_grant;

    assign om3_xbar_axi_AWADDR   = m1_fabric_axi_awaddr;
    assign om3_xbar_axi_AWID     = m1_fabric_axi_awid;
    assign om3_xbar_axi_AWLEN    = m1_fabric_axi_awlen;
    assign om3_xbar_axi_AWSIZE   = m1_fabric_axi_awsize;
    assign om3_xbar_axi_AWBURST  = m1_fabric_axi_awburst;
    assign om3_xbar_axi_AWLOCK   = m1_fabric_axi_awlock;
    assign om3_xbar_axi_AWCACHE  = m1_fabric_axi_awcache;
    assign om3_xbar_axi_AWPROT   = m1_fabric_axi_awprot;
    assign om3_xbar_axi_AWQOS    = m1_fabric_axi_awqos;
    assign om3_xbar_axi_AWVALID  = m1_npu_aw_grant;

    assign om4_xbar_axi_AWADDR   = m1_fabric_axi_awaddr;
    assign om4_xbar_axi_AWID     = m1_fabric_axi_awid;
    assign om4_xbar_axi_AWLEN    = m1_fabric_axi_awlen;
    assign om4_xbar_axi_AWSIZE   = m1_fabric_axi_awsize;
    assign om4_xbar_axi_AWBURST  = m1_fabric_axi_awburst;
    assign om4_xbar_axi_AWLOCK   = m1_fabric_axi_awlock;
    assign om4_xbar_axi_AWCACHE  = m1_fabric_axi_awcache;
    assign om4_xbar_axi_AWPROT   = m1_fabric_axi_awprot;
    assign om4_xbar_axi_AWQOS    = m1_fabric_axi_awqos;
    assign om4_xbar_axi_AWVALID  = m1_ddr_aw_grant;

    // AWREADY 与本端 AWVALID 解耦，避免组合回环
    assign m1_fabric_axi_awready =
        (is_m1_sram_w    && m1_aw_allow_mask[0] && !m2_sram_w_active_q && !sram_aw_lock_m2_q &&
         sram_xbar_axi_AWREADY) ||
        (is_m1_bootrom_w && m1_aw_allow_mask[1] && bootrom_xbar_axi_AWREADY) ||
        (is_m1_itcm_w    && m1_aw_allow_mask[2] && itcm_xbar_axi_AWREADY)    ||
        (is_m1_dtcm_w    && m1_aw_allow_mask[3] && !m2_dtcm_w_active_q && !dtcm_aw_lock_m2_q &&
         dtcm_xbar_axi_AWREADY) ||
        (is_m1_dm_w      && m1_aw_allow_mask[4] && dm_xbar_axi_AWREADY)      ||
        (is_m1_apb_w     && m1_aw_allow_mask[5] && om0_xbar_axi_AWREADY)     ||
        (is_m1_clint_w   && m1_aw_allow_mask[6] && om1_xbar_axi_AWREADY)     ||
        (is_m1_plic_w    && m1_aw_allow_mask[7] && om2_xbar_axi_AWREADY)     ||
        (is_m1_npu_w     && m1_aw_allow_mask[8] && om3_xbar_axi_AWREADY)     ||
        (is_m1_ddr_w     && m1_aw_allow_mask[9] && om4_xbar_axi_AWREADY)     ||
        (is_m1_decerr_w  && !m1_wb_any_active_q && !m1_decerr_wb_active);

    assign M2_AXI_AWREADY =
        ((sram_aw_lock_m2_q ||
          (is_m2_sram_w && !m2_sram_w_active_q && !m2_dtcm_w_active_q && !dtcm_aw_lock_m2_q &&
           !m1_has_active_sram_w && !m1_has_active_sram_b && !m1_has_sram_aw_req)) && sram_xbar_axi_AWREADY) ||
        ((dtcm_aw_lock_m2_q ||
          (is_m2_dtcm_w && !m2_dtcm_w_active_q && !m2_sram_w_active_q && !sram_aw_lock_m2_q &&
           !m1_has_active_dtcm_w && !m1_has_active_dtcm_b && !m1_has_dtcm_aw_req)) && dtcm_xbar_axi_AWREADY);

    // -------------------------------------------------------------------------
    // W 通道路由至 10 路从端
    // -------------------------------------------------------------------------
    assign sram_xbar_axi_WDATA  = m2_sram_w_active_q ? M2_AXI_WDATA[C_AXI_DATA_WIDTH-1:0]      : m1_fabric_axi_wdata;
    assign sram_xbar_axi_WSTRB  = m2_sram_w_active_q ? M2_AXI_WSTRB[(C_AXI_DATA_WIDTH/8)-1:0]  : m1_fabric_axi_wstrb;
    assign sram_xbar_axi_WLAST  = m2_sram_w_active_q ? M2_AXI_WLAST                            : m1_fabric_axi_wlast;
    assign sram_xbar_axi_WVALID = m2_sram_w_active_q ? M2_AXI_WVALID                           :
                                                       (m1_fabric_axi_wvalid && m1_select_sram_w);

    assign bootrom_xbar_axi_WDATA  = m1_fabric_axi_wdata;
    assign bootrom_xbar_axi_WSTRB  = m1_fabric_axi_wstrb;
    assign bootrom_xbar_axi_WLAST  = m1_fabric_axi_wlast;
    assign bootrom_xbar_axi_WVALID = m1_fabric_axi_wvalid && m1_select_bootrom_w;

    assign itcm_xbar_axi_WDATA  = m1_fabric_axi_wdata;
    assign itcm_xbar_axi_WSTRB  = m1_fabric_axi_wstrb;
    assign itcm_xbar_axi_WLAST  = m1_fabric_axi_wlast;
    assign itcm_xbar_axi_WVALID = m1_fabric_axi_wvalid && m1_select_itcm_w;

    assign dtcm_xbar_axi_WDATA  = m2_dtcm_w_active_q ? M2_AXI_WDATA[C_AXI_DATA_WIDTH-1:0]      : m1_fabric_axi_wdata;
    assign dtcm_xbar_axi_WSTRB  = m2_dtcm_w_active_q ? M2_AXI_WSTRB[(C_AXI_DATA_WIDTH/8)-1:0]  : m1_fabric_axi_wstrb;
    assign dtcm_xbar_axi_WLAST  = m2_dtcm_w_active_q ? M2_AXI_WLAST                            : m1_fabric_axi_wlast;
    assign dtcm_xbar_axi_WVALID = m2_dtcm_w_active_q ? M2_AXI_WVALID                           :
                                                       (m1_fabric_axi_wvalid && m1_select_dtcm_w);

    assign dm_xbar_axi_WDATA    = m1_fabric_axi_wdata;
    assign dm_xbar_axi_WSTRB    = m1_fabric_axi_wstrb;
    assign dm_xbar_axi_WLAST    = m1_fabric_axi_wlast;
    assign dm_xbar_axi_WVALID   = m1_fabric_axi_wvalid && m1_select_dm_w;

    assign om0_xbar_axi_WDATA   = m1_fabric_axi_wdata;
    assign om0_xbar_axi_WSTRB   = m1_fabric_axi_wstrb;
    assign om0_xbar_axi_WLAST   = m1_fabric_axi_wlast;
    assign om0_xbar_axi_WVALID  = m1_fabric_axi_wvalid && m1_select_apb_w;

    assign om1_xbar_axi_WDATA   = m1_fabric_axi_wdata;
    assign om1_xbar_axi_WSTRB   = m1_fabric_axi_wstrb;
    assign om1_xbar_axi_WLAST   = m1_fabric_axi_wlast;
    assign om1_xbar_axi_WVALID  = m1_fabric_axi_wvalid && m1_select_clint_w;

    assign om2_xbar_axi_WDATA   = m1_fabric_axi_wdata;
    assign om2_xbar_axi_WSTRB   = m1_fabric_axi_wstrb;
    assign om2_xbar_axi_WLAST   = m1_fabric_axi_wlast;
    assign om2_xbar_axi_WVALID  = m1_fabric_axi_wvalid && m1_select_plic_w;

    assign om3_xbar_axi_WDATA   = m1_fabric_axi_wdata;
    assign om3_xbar_axi_WSTRB   = m1_fabric_axi_wstrb;
    assign om3_xbar_axi_WLAST   = m1_fabric_axi_wlast;
    assign om3_xbar_axi_WVALID  = m1_fabric_axi_wvalid && m1_select_npu_w;

    assign om4_xbar_axi_WDATA   = m1_fabric_axi_wdata;
    assign om4_xbar_axi_WSTRB   = m1_fabric_axi_wstrb;
    assign om4_xbar_axi_WLAST   = m1_fabric_axi_wlast;
    assign om4_xbar_axi_WVALID  = m1_fabric_axi_wvalid && m1_select_ddr_w;

    assign m1_fabric_axi_wready = (m1_select_sram_w    && sram_xbar_axi_WREADY)    ||
                                  (m1_select_bootrom_w && bootrom_xbar_axi_WREADY) ||
                                  (m1_select_itcm_w    && itcm_xbar_axi_WREADY)    ||
                                  (m1_select_dtcm_w    && dtcm_xbar_axi_WREADY)    ||
                                  (m1_select_dm_w      && dm_xbar_axi_WREADY)      ||
                                  (m1_select_apb_w     && om0_xbar_axi_WREADY)     ||
                                  (m1_select_clint_w   && om1_xbar_axi_WREADY)     ||
                                  (m1_select_plic_w    && om2_xbar_axi_WREADY)     ||
                                  (m1_select_npu_w     && om3_xbar_axi_WREADY)     ||
                                  (m1_select_ddr_w     && om4_xbar_axi_WREADY)     ||
                                  m1_decerr_w_active_q;

    assign M2_AXI_WREADY = (m2_sram_w_active_q && sram_xbar_axi_WREADY) ||
                           (m2_dtcm_w_active_q && dtcm_xbar_axi_WREADY);

    // -------------------------------------------------------------------------
    // B 通道响应路由
    // -------------------------------------------------------------------------
    assign sram_xbar_axi_BREADY    = (m1_fabric_axi_bready && m1_select_sram_b) ||
                                     (m2_sram_w_active_q   && M2_AXI_BREADY);
    assign bootrom_xbar_axi_BREADY = m1_fabric_axi_bready && m1_select_bootrom_b;
    assign itcm_xbar_axi_BREADY    = m1_fabric_axi_bready && m1_select_itcm_b;
    assign dtcm_xbar_axi_BREADY    = (m1_fabric_axi_bready && m1_select_dtcm_b) ||
                                     (m2_dtcm_w_active_q   && M2_AXI_BREADY);
    assign dm_xbar_axi_BREADY      = m1_fabric_axi_bready && m1_select_dm_b;
    assign om0_xbar_axi_BREADY     = m1_fabric_axi_bready && m1_select_apb_b;
    assign om1_xbar_axi_BREADY     = m1_fabric_axi_bready && m1_select_clint_b;
    assign om2_xbar_axi_BREADY     = m1_fabric_axi_bready && m1_select_plic_b;
    assign om3_xbar_axi_BREADY     = m1_fabric_axi_bready && m1_select_npu_b;
    assign om4_xbar_axi_BREADY     = m1_fabric_axi_bready && m1_select_ddr_b;

    assign M2_AXI_BID    = m2_dtcm_w_active_q ? dtcm_xbar_axi_BID   :
                           m2_sram_w_active_q ? sram_xbar_axi_BID   : '0;
    assign M2_AXI_BRESP  = m2_dtcm_w_active_q ? dtcm_xbar_axi_BRESP :
                           m2_sram_w_active_q ? sram_xbar_axi_BRESP : 2'b00;
    assign M2_AXI_BVALID = (m2_dtcm_w_active_q && dtcm_xbar_axi_BVALID) ||
                           (m2_sram_w_active_q && sram_xbar_axi_BVALID);
    assign m2_sram_b_trans = m2_sram_w_active_q && sram_xbar_axi_BVALID && M2_AXI_BREADY;
    assign m2_dtcm_b_trans = m2_dtcm_w_active_q && dtcm_xbar_axi_BVALID && M2_AXI_BREADY;

    // m1_select_*_b 与 m1_decerr_b_active_q 严格互斥独热，采用平衡与或树替代优先链
    assign m1_fabric_axi_bresp = m1_decerr_b_active_q ? 2'b11 : (
        ({2{m1_select_sram_b}}    & sram_xbar_axi_BRESP)    |
        ({2{m1_select_bootrom_b}} & bootrom_xbar_axi_BRESP) |
        ({2{m1_select_itcm_b}}    & itcm_xbar_axi_BRESP)    |
        ({2{m1_select_dtcm_b}}    & dtcm_xbar_axi_BRESP)    |
        ({2{m1_select_dm_b}}      & dm_xbar_axi_BRESP)      |
        ({2{m1_select_apb_b}}     & om0_xbar_axi_BRESP)     |
        ({2{m1_select_clint_b}}   & om1_xbar_axi_BRESP)     |
        ({2{m1_select_plic_b}}    & om2_xbar_axi_BRESP)     |
        ({2{m1_select_npu_b}}     & om3_xbar_axi_BRESP)     |
        ({2{m1_select_ddr_b}}     & om4_xbar_axi_BRESP));

    assign m1_fabric_axi_bvalid = m1_decerr_b_active_q ||
        (m1_select_sram_b    && sram_xbar_axi_BVALID)    ||
        (m1_select_bootrom_b && bootrom_xbar_axi_BVALID) ||
        (m1_select_itcm_b    && itcm_xbar_axi_BVALID)    ||
        (m1_select_dtcm_b    && dtcm_xbar_axi_BVALID)    ||
        (m1_select_dm_b      && dm_xbar_axi_BVALID)      ||
        (m1_select_apb_b     && om0_xbar_axi_BVALID)     ||
        (m1_select_clint_b   && om1_xbar_axi_BVALID)     ||
        (m1_select_plic_b    && om2_xbar_axi_BVALID)     ||
        (m1_select_npu_b     && om3_xbar_axi_BVALID)     ||
        (m1_select_ddr_b     && om4_xbar_axi_BVALID);

    assign m1_fabric_axi_bid = m1_decerr_b_active_q ? m1_decerr_bid_q : (
        ({C_AXI_ID_WIDTH{m1_select_sram_b}}    & sram_xbar_axi_BID)    |
        ({C_AXI_ID_WIDTH{m1_select_bootrom_b}} & bootrom_xbar_axi_BID) |
        ({C_AXI_ID_WIDTH{m1_select_itcm_b}}    & itcm_xbar_axi_BID)    |
        ({C_AXI_ID_WIDTH{m1_select_dtcm_b}}    & dtcm_xbar_axi_BID)    |
        ({C_AXI_ID_WIDTH{m1_select_dm_b}}      & dm_xbar_axi_BID)      |
        ({C_AXI_ID_WIDTH{m1_select_apb_b}}     & om0_xbar_axi_BID)     |
        ({C_AXI_ID_WIDTH{m1_select_clint_b}}   & om1_xbar_axi_BID)     |
        ({C_AXI_ID_WIDTH{m1_select_plic_b}}    & om2_xbar_axi_BID)     |
        ({C_AXI_ID_WIDTH{m1_select_npu_b}}     & om3_xbar_axi_BID)     |
        ({C_AXI_ID_WIDTH{m1_select_ddr_b}}     & om4_xbar_axi_BID));

    // -------------------------------------------------------------------------
    // 可选内部行为级外部 DDR 从端（位于 OM4 乒乓边界之后）
    // -------------------------------------------------------------------------
    generate
        if (ENABLE_DDR_SIM) begin : gen_ddr_sim_target
            ddr_sim_axi_controller #(
                .C_S_AXI_ID_WIDTH  (C_AXI_ID_WIDTH),
                .C_S_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
                .C_S_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
                .BASE_ADDR         (DDR_SIM_BASE_ADDR),
                .MEMORY_BYTES      (DDR_SIM_SIZE_BYTES),
                .ENABLE_DDR_TIMING (DDR_SIM_ENABLE_TIMING),
                .BANK_COUNT        (DDR_SIM_BANK_COUNT),
                .ROW_BYTES         (DDR_SIM_ROW_BYTES),
                .DDR_T_RCD         (DDR_SIM_T_RCD),
                .DDR_T_CL          (DDR_SIM_T_CL),
                .DDR_T_RP          (DDR_SIM_T_RP),
                .DDR_T_CCD         (DDR_SIM_T_CCD)
            ) u_ddr_sim_axi_controller (
                .S_AXI_ACLK(clk), .S_AXI_ARESETN(rst_n),
                .S_AXI_AWID(ddr_sim_AXI_AWID), .S_AXI_AWADDR(ddr_sim_AXI_AWADDR),
                .S_AXI_AWLEN(ddr_sim_AXI_AWLEN), .S_AXI_AWSIZE(ddr_sim_AXI_AWSIZE),
                .S_AXI_AWBURST(ddr_sim_AXI_AWBURST), .S_AXI_AWLOCK(ddr_sim_AXI_AWLOCK),
                .S_AXI_AWCACHE(ddr_sim_AXI_AWCACHE), .S_AXI_AWPROT(ddr_sim_AXI_AWPROT),
                .S_AXI_AWQOS(ddr_sim_AXI_AWQOS), .S_AXI_AWVALID(ddr_sim_AXI_AWVALID),
                .S_AXI_AWREADY(ddr_sim_AXI_AWREADY), .S_AXI_WDATA(ddr_sim_AXI_WDATA),
                .S_AXI_WSTRB(ddr_sim_AXI_WSTRB), .S_AXI_WLAST(ddr_sim_AXI_WLAST),
                .S_AXI_WVALID(ddr_sim_AXI_WVALID), .S_AXI_WREADY(ddr_sim_AXI_WREADY),
                .S_AXI_BID(ddr_sim_AXI_BID), .S_AXI_BRESP(ddr_sim_AXI_BRESP),
                .S_AXI_BVALID(ddr_sim_AXI_BVALID), .S_AXI_BREADY(ddr_sim_AXI_BREADY),
                .S_AXI_ARID(ddr_sim_AXI_ARID), .S_AXI_ARADDR(ddr_sim_AXI_ARADDR),
                .S_AXI_ARLEN(ddr_sim_AXI_ARLEN), .S_AXI_ARSIZE(ddr_sim_AXI_ARSIZE),
                .S_AXI_ARBURST(ddr_sim_AXI_ARBURST), .S_AXI_ARLOCK(ddr_sim_AXI_ARLOCK),
                .S_AXI_ARCACHE(ddr_sim_AXI_ARCACHE), .S_AXI_ARPROT(ddr_sim_AXI_ARPROT),
                .S_AXI_ARQOS(ddr_sim_AXI_ARQOS), .S_AXI_ARVALID(ddr_sim_AXI_ARVALID),
                .S_AXI_ARREADY(ddr_sim_AXI_ARREADY), .S_AXI_RID(ddr_sim_AXI_RID),
                .S_AXI_RDATA(ddr_sim_AXI_RDATA), .S_AXI_RRESP(ddr_sim_AXI_RRESP),
                .S_AXI_RLAST(ddr_sim_AXI_RLAST), .S_AXI_RVALID(ddr_sim_AXI_RVALID),
                .S_AXI_RREADY(ddr_sim_AXI_RREADY)
            );
        end else begin : gen_no_ddr_sim_target
            assign ddr_sim_AXI_AWREADY = 1'b0;
            assign ddr_sim_AXI_WREADY  = 1'b0;
            assign ddr_sim_AXI_BID     = '0;
            assign ddr_sim_AXI_BRESP   = 2'b00;
            assign ddr_sim_AXI_BVALID  = 1'b0;
            assign ddr_sim_AXI_ARREADY = 1'b0;
            assign ddr_sim_AXI_RID     = '0;
            assign ddr_sim_AXI_RDATA   = '0;
            assign ddr_sim_AXI_RRESP   = 2'b00;
            assign ddr_sim_AXI_RLAST   = 1'b1;
            assign ddr_sim_AXI_RVALID  = 1'b0;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // 全部 10 路从端统一通过 AXI4-Full 五通道乒乓边界隔离
    // -------------------------------------------------------------------------
    `ALKAID_AXI_TARGET_PINGPONG(sram,    sram_xbar_axi,    SRAM)
    `ALKAID_AXI_TARGET_PINGPONG(bootrom, bootrom_xbar_axi, BOOTROM)
    `ALKAID_AXI_TARGET_PINGPONG(itcm,    itcm_xbar_axi,    ITCM)
    `ALKAID_AXI_TARGET_PINGPONG(dtcm,    dtcm_xbar_axi,    DTCM)
    `ALKAID_AXI_TARGET_PINGPONG(dm,      dm_xbar_axi,      DM)
    `ALKAID_AXI_TARGET_PINGPONG(om0,     om0_xbar_axi,     OM0)
    `ALKAID_AXI_TARGET_PINGPONG(om1,     om1_xbar_axi,     OM1)
    `ALKAID_AXI_TARGET_PINGPONG(om2,     om2_xbar_axi,     OM2)
    `ALKAID_AXI_TARGET_PINGPONG(om3,     om3_xbar_axi,     OM3)
    `ALKAID_AXI_TARGET_PINGPONG(ddr_sim, om4_xbar_axi,     ddr_sim)

`undef ALKAID_AXI_TARGET_PINGPONG
`undef ALKAID_DECLARE_AXI_LINK

endmodule

`default_nettype wire
