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

// -----------------------------------------------------------------------------
// 面向片上存储与外设的原生 AXI4-Full 互连
// -----------------------------------------------------------------------------
// M0 是取指使用的只读主端，M1 是数据和系统访问使用的读写主端
// M0 和 M1 共享 IMEM/ITCM 读端，M1 优先
// M1 还可访问 DMEM、调试模块、APB、CLINT 和 PLIC
// 每个从端保存未完成事务计数和响应选择状态，使 R、W、B 通道在主端 stall 时返回正确主端
// 本模块不实例化 RAM，只将 IMEM 和 DMEM 作为 AXI4-Full 从端口导出
// ICache、DCache 和乒乓缓冲保留为可选性能模块；基础路径不经过协议转换。
// -----------------------------------------------------------------------------
module axi_interconnect #(
    parameter int C_AXI_ID_WIDTH   = 2,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    // 每一级对应一个深度为二的弹性缓冲。数值 0、1、2 分别表示直通、
    // 一层和两层 ping-pong 缓冲。
    parameter int M0_AXI_PINGPONG_STAGES = 0,
    parameter int M1_AXI_PINGPONG_STAGES = 0,
    parameter bit M0_AXI_PINGPONG_FALL_THROUGH = 1'b0,
    // 外部 ICache/DCache 与 LSU 热缓存互不依赖
    // ICache 服务 M0 指令访问，DCache 服务 M1 数据访问
    parameter bit ENABLE_ICACHE = 1'b0,
    parameter int ICACHE_ENTRIES = 64,
    parameter int ICACHE_WAYS = 1,
    parameter int ICACHE_OUTSTANDING_DEPTH = 2,
    parameter bit ICACHE_PREFETCH = 1'b1,
    parameter bit ENABLE_DCACHE = 1'b0,
    parameter int DCACHE_ENTRIES = 64,
    parameter int DCACHE_WAYS = 2,
    parameter int DCACHE_OUTSTANDING_DEPTH = 2
) (
    // clk 驱动互连中的所有选择寄存器和计数器；rst_n 为低时清空在途事务状态
    input wire clk,
    input wire rst_n,

    // Master 0: AXI4-Full read interface
    input  wire [C_AXI_ID_WIDTH-1:0]   M0_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0] M0_AXI_ARADDR,
    input  wire [7:0]                  M0_AXI_ARLEN,
    input  wire [2:0]                  M0_AXI_ARSIZE,
    input  wire [1:0]                  M0_AXI_ARBURST,
    input  wire                        M0_AXI_ARLOCK,
    input  wire [3:0]                  M0_AXI_ARCACHE,
    input  wire [                 2:0] M0_AXI_ARPROT,
    input  wire [3:0]                  M0_AXI_ARQOS,
    input  wire                       M0_AXI_ARVALID,
    output wire                       M0_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]  M0_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] M0_AXI_RDATA,
    output wire [                 1:0] M0_AXI_RRESP,
    output wire                       M0_AXI_RLAST,
    output wire                       M0_AXI_RVALID,
    input  wire                       M0_AXI_RREADY,

    // Master 1: AXI4-Full read/write interface
    input  wire [C_AXI_ID_WIDTH-1:0]       M1_AXI_AWID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     M1_AXI_AWADDR,
    input  wire [7:0]                      M1_AXI_AWLEN,
    input  wire [2:0]                      M1_AXI_AWSIZE,
    input  wire [1:0]                      M1_AXI_AWBURST,
    input  wire                            M1_AXI_AWLOCK,
    input  wire [3:0]                      M1_AXI_AWCACHE,
    input  wire [                 2:0]     M1_AXI_AWPROT,
    input  wire [3:0]                      M1_AXI_AWQOS,
    input  wire                           M1_AXI_AWVALID,
    output wire                           M1_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     M1_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] M1_AXI_WSTRB,
    input  wire                            M1_AXI_WLAST,
    input  wire                           M1_AXI_WVALID,
    output wire                           M1_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       M1_AXI_BID,
    output wire [                 1:0]     M1_AXI_BRESP,
    output wire                           M1_AXI_BVALID,
    input  wire                           M1_AXI_BREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       M1_AXI_ARID,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     M1_AXI_ARADDR,
    input  wire [7:0]                      M1_AXI_ARLEN,
    input  wire [2:0]                      M1_AXI_ARSIZE,
    input  wire [1:0]                      M1_AXI_ARBURST,
    input  wire                            M1_AXI_ARLOCK,
    input  wire [3:0]                      M1_AXI_ARCACHE,
    input  wire [                 2:0]     M1_AXI_ARPROT,
    input  wire [3:0]                      M1_AXI_ARQOS,
    input  wire                           M1_AXI_ARVALID,
    output wire                           M1_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       M1_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0]     M1_AXI_RDATA,
    output wire [                 1:0]     M1_AXI_RRESP,
    output wire                            M1_AXI_RLAST,
    output wire                           M1_AXI_RVALID,
    input  wire                           M1_AXI_RREADY,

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

    // IMEM_AXI_* 连接指令存储器从端；M0 和 M1 的读请求会在该端口前进行仲裁
    output wire [C_AXI_ID_WIDTH-1:0]       IMEM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     IMEM_AXI_AWADDR,
    output wire [7:0]                      IMEM_AXI_AWLEN,
    output wire [2:0]                      IMEM_AXI_AWSIZE,
    output wire [1:0]                      IMEM_AXI_AWBURST,
    output wire                            IMEM_AXI_AWLOCK,
    output wire [3:0]                      IMEM_AXI_AWCACHE,
    output wire [                 2:0]     IMEM_AXI_AWPROT,
    output wire [3:0]                      IMEM_AXI_AWQOS,
    output wire                           IMEM_AXI_AWVALID,
    input  wire                           IMEM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     IMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] IMEM_AXI_WSTRB,
    output wire                            IMEM_AXI_WLAST,
    output wire                           IMEM_AXI_WVALID,
    input  wire                           IMEM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       IMEM_AXI_BID,
    input  wire [                 1:0]     IMEM_AXI_BRESP,
    input  wire                           IMEM_AXI_BVALID,
    output wire                           IMEM_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       IMEM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     IMEM_AXI_ARADDR,
    output wire [7:0]                      IMEM_AXI_ARLEN,
    output wire [2:0]                      IMEM_AXI_ARSIZE,
    output wire [1:0]                      IMEM_AXI_ARBURST,
    output wire                            IMEM_AXI_ARLOCK,
    output wire [3:0]                      IMEM_AXI_ARCACHE,
    output wire [                 2:0]     IMEM_AXI_ARPROT,
    output wire [3:0]                      IMEM_AXI_ARQOS,
    output wire                           IMEM_AXI_ARVALID,
    input  wire                           IMEM_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       IMEM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]     IMEM_AXI_RDATA,
    input  wire [                 1:0]     IMEM_AXI_RRESP,
    input  wire                            IMEM_AXI_RLAST,
    input  wire                           IMEM_AXI_RVALID,
    output wire                           IMEM_AXI_RREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     IMEM_AXI_RDATA_RAW,
    input  wire [C_AXI_DATA_WIDTH-1:0]     IMEM_AXI_RDATA_FIFO_HEAD,
    input  wire                           IMEM_AXI_RDATA_FIFO_NONEMPTY,

    // DMEM_AXI_* 连接数据存储器从端；只有 M1 可通过该端口发起读写访问
    output wire [C_AXI_ID_WIDTH-1:0]       DMEM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DMEM_AXI_AWADDR,
    output wire [7:0]                      DMEM_AXI_AWLEN,
    output wire [2:0]                      DMEM_AXI_AWSIZE,
    output wire [1:0]                      DMEM_AXI_AWBURST,
    output wire                            DMEM_AXI_AWLOCK,
    output wire [3:0]                      DMEM_AXI_AWCACHE,
    output wire [                 2:0]     DMEM_AXI_AWPROT,
    output wire [3:0]                      DMEM_AXI_AWQOS,
    output wire                           DMEM_AXI_AWVALID,
    input  wire                           DMEM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     DMEM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DMEM_AXI_WSTRB,
    output wire                            DMEM_AXI_WLAST,
    output wire                           DMEM_AXI_WVALID,
    input  wire                           DMEM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       DMEM_AXI_BID,
    input  wire [                 1:0]     DMEM_AXI_BRESP,
    input  wire                           DMEM_AXI_BVALID,
    output wire                           DMEM_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       DMEM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DMEM_AXI_ARADDR,
    output wire [7:0]                      DMEM_AXI_ARLEN,
    output wire [2:0]                      DMEM_AXI_ARSIZE,
    output wire [1:0]                      DMEM_AXI_ARBURST,
    output wire                            DMEM_AXI_ARLOCK,
    output wire [3:0]                      DMEM_AXI_ARCACHE,
    output wire [                 2:0]     DMEM_AXI_ARPROT,
    output wire [3:0]                      DMEM_AXI_ARQOS,
    output wire                           DMEM_AXI_ARVALID,
    input  wire                           DMEM_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       DMEM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]     DMEM_AXI_RDATA,
    input  wire [                 1:0]     DMEM_AXI_RRESP,
    input  wire                            DMEM_AXI_RLAST,
    input  wire                           DMEM_AXI_RVALID,
    output wire                           DMEM_AXI_RREADY,

    // 调试模块 AXI-Lite 接口
    output wire [C_AXI_ID_WIDTH-1:0]       DM_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DM_AXI_AWADDR,
    output wire [7:0]                      DM_AXI_AWLEN,
    output wire [2:0]                      DM_AXI_AWSIZE,
    output wire [1:0]                      DM_AXI_AWBURST,
    output wire                            DM_AXI_AWLOCK,
    output wire [3:0]                      DM_AXI_AWCACHE,
    output wire [                 2:0]     DM_AXI_AWPROT,
    output wire [3:0]                      DM_AXI_AWQOS,
    output wire                           DM_AXI_AWVALID,
    input  wire                           DM_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     DM_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] DM_AXI_WSTRB,
    output wire                            DM_AXI_WLAST,
    output wire                           DM_AXI_WVALID,
    input  wire                           DM_AXI_WREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       DM_AXI_BID,
    input  wire [                 1:0]     DM_AXI_BRESP,
    input  wire                           DM_AXI_BVALID,
    output wire                           DM_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0]       DM_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0]     DM_AXI_ARADDR,
    output wire [7:0]                      DM_AXI_ARLEN,
    output wire [2:0]                      DM_AXI_ARSIZE,
    output wire [1:0]                      DM_AXI_ARBURST,
    output wire                            DM_AXI_ARLOCK,
    output wire [3:0]                      DM_AXI_ARCACHE,
    output wire [                 2:0]     DM_AXI_ARPROT,
    output wire [3:0]                      DM_AXI_ARQOS,
    output wire                           DM_AXI_ARVALID,
    input  wire                           DM_AXI_ARREADY,
    input  wire [C_AXI_ID_WIDTH-1:0]       DM_AXI_RID,
    input  wire [C_AXI_DATA_WIDTH-1:0]     DM_AXI_RDATA,
    input  wire [                 1:0]     DM_AXI_RRESP,
    input  wire                            DM_AXI_RLAST,
    input  wire                           DM_AXI_RVALID,
    output wire                           DM_AXI_RREADY
);
    // -------------------------------------------------------------------------
    // 地址布局：优先使用 axi_interconnect 命名，缺省时回退到 mems 命名
    // -------------------------------------------------------------------------
`ifdef IMEM_BASE_ADDR
    localparam logic [C_AXI_ADDR_WIDTH-1:0] IMEM_BASE_ADDR_L = `IMEM_BASE_ADDR;
`else
    localparam logic [C_AXI_ADDR_WIDTH-1:0] IMEM_BASE_ADDR_L = `ITCM_BASE_ADDR;
`endif

`ifdef IMEM_ADDR_WIDTH
    localparam int unsigned IMEM_ADDR_WIDTH_L = `IMEM_ADDR_WIDTH;
`else
    localparam int unsigned IMEM_ADDR_WIDTH_L = `ITCM_ADDR_WIDTH;
`endif

`ifdef DMEM_BASE_ADDR
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DMEM_BASE_ADDR_L = `DMEM_BASE_ADDR;
`else
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DMEM_BASE_ADDR_L = `DTCM_BASE_ADDR;
`endif

`ifdef DMEM_ADDR_WIDTH
    localparam int unsigned DMEM_ADDR_WIDTH_L = `DMEM_ADDR_WIDTH;
`else
    localparam int unsigned DMEM_ADDR_WIDTH_L = `DTCM_ADDR_WIDTH;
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
    // 可选主端入口寄存器隔离
    //
    // 公共 M0/M1 端口和既有互连实现保留在本模块，以保持验证层级稳定。
    // 下方别名仅连接原生 AXI4-Full 弹性/缓存路径；每个通道的元数据与
    // valid 同步保存，直通配置保持零额外周期。
    // -------------------------------------------------------------------------
    wire [C_AXI_ID_WIDTH-1:0] m0_fabric_axi_arid, m0_fabric_axi_rid;
    wire [C_AXI_ADDR_WIDTH-1:0] m0_fabric_axi_araddr;
    wire [7:0] m0_fabric_axi_arlen;
    wire [2:0] m0_fabric_axi_arsize, m0_fabric_axi_arprot;
    wire [1:0] m0_fabric_axi_arburst;
    wire m0_fabric_axi_arlock;
    wire [3:0] m0_fabric_axi_arcache, m0_fabric_axi_arqos;
    wire m0_fabric_axi_arvalid, m0_fabric_axi_arready;
    wire [C_AXI_DATA_WIDTH-1:0] m0_fabric_axi_rdata;
    wire [1:0] m0_fabric_axi_rresp;
    wire m0_fabric_axi_rlast, m0_fabric_axi_rvalid, m0_fabric_axi_rready;

    wire [C_AXI_ID_WIDTH-1:0] m1_cache_axi_awid, m1_cache_axi_bid;
    wire [C_AXI_ADDR_WIDTH-1:0] m1_cache_axi_awaddr;
    wire [7:0] m1_cache_axi_awlen;
    wire [2:0] m1_cache_axi_awsize, m1_cache_axi_awprot;
    wire [1:0] m1_cache_axi_awburst;
    wire m1_cache_axi_awlock;
    wire [3:0] m1_cache_axi_awcache, m1_cache_axi_awqos;
    wire m1_cache_axi_awvalid, m1_cache_axi_awready;
    wire [C_AXI_DATA_WIDTH-1:0] m1_cache_axi_wdata;
    wire [(C_AXI_DATA_WIDTH/8)-1:0] m1_cache_axi_wstrb;
    wire m1_cache_axi_wlast, m1_cache_axi_wvalid, m1_cache_axi_wready;
    wire [1:0] m1_cache_axi_bresp;
    wire m1_cache_axi_bvalid, m1_cache_axi_bready;
    wire [C_AXI_ID_WIDTH-1:0] m1_cache_axi_arid, m1_cache_axi_rid;
    wire [C_AXI_ADDR_WIDTH-1:0] m1_cache_axi_araddr;
    wire [7:0] m1_cache_axi_arlen;
    wire [2:0] m1_cache_axi_arsize, m1_cache_axi_arprot;
    wire [1:0] m1_cache_axi_arburst;
    wire m1_cache_axi_arlock;
    wire [3:0] m1_cache_axi_arcache, m1_cache_axi_arqos;
    wire m1_cache_axi_arvalid, m1_cache_axi_arready;
    wire [C_AXI_DATA_WIDTH-1:0] m1_cache_axi_rdata;
    wire [1:0] m1_cache_axi_rresp;
    wire m1_cache_axi_rlast, m1_cache_axi_rvalid, m1_cache_axi_rready;

    wire [C_AXI_ID_WIDTH-1:0] m1_fabric_axi_awid, m1_fabric_axi_bid;
    wire [C_AXI_ADDR_WIDTH-1:0] m1_fabric_axi_awaddr;
    wire [7:0] m1_fabric_axi_awlen;
    wire [2:0] m1_fabric_axi_awsize, m1_fabric_axi_awprot;
    wire [1:0] m1_fabric_axi_awburst;
    wire m1_fabric_axi_awlock;
    wire [3:0] m1_fabric_axi_awcache, m1_fabric_axi_awqos;
    wire [5:0] m1_fabric_axi_awroute;
    wire m1_fabric_axi_awvalid, m1_fabric_axi_awready;
    wire [C_AXI_DATA_WIDTH-1:0] m1_fabric_axi_wdata;
    wire [(C_AXI_DATA_WIDTH/8)-1:0] m1_fabric_axi_wstrb;
    wire m1_fabric_axi_wlast, m1_fabric_axi_wvalid, m1_fabric_axi_wready;
    wire [1:0] m1_fabric_axi_bresp;
    wire m1_fabric_axi_bvalid, m1_fabric_axi_bready;
    wire [C_AXI_ID_WIDTH-1:0] m1_fabric_axi_arid, m1_fabric_axi_rid;
    wire [C_AXI_ADDR_WIDTH-1:0] m1_fabric_axi_araddr;
    wire [7:0] m1_fabric_axi_arlen;
    wire [2:0] m1_fabric_axi_arsize, m1_fabric_axi_arprot;
    wire [1:0] m1_fabric_axi_arburst;
    wire m1_fabric_axi_arlock;
    wire [3:0] m1_fabric_axi_arcache, m1_fabric_axi_arqos;
    wire m1_fabric_axi_arvalid, m1_fabric_axi_arready;
    wire [C_AXI_DATA_WIDTH-1:0] m1_fabric_axi_rdata;
    wire [1:0] m1_fabric_axi_rresp;
    wire m1_fabric_axi_rlast, m1_fabric_axi_rvalid, m1_fabric_axi_rready;

    // The route tag is captured as part of the AW elastic payload.  It stays
    // aligned with the queue head even when two write addresses are buffered,
    // unlike a separately sampled address decode.
    wire [5:0] m1_cache_axi_awroute = {
        (m1_cache_axi_awaddr[C_AXI_ADDR_WIDTH-1:PLIC_ADDR_WIDTH_L] ==
         PLIC_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:PLIC_ADDR_WIDTH_L]),
        (m1_cache_axi_awaddr[C_AXI_ADDR_WIDTH-1:CLINT_ADDR_WIDTH_L] ==
         CLINT_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:CLINT_ADDR_WIDTH_L]),
        (m1_cache_axi_awaddr[C_AXI_ADDR_WIDTH-1:APB_ADDR_WIDTH_L] ==
         APB_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:APB_ADDR_WIDTH_L]),
        (m1_cache_axi_awaddr[C_AXI_ADDR_WIDTH-1:DM_ADDR_WIDTH_L] ==
         DM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:DM_ADDR_WIDTH_L]),
        (m1_cache_axi_awaddr[C_AXI_ADDR_WIDTH-1:DMEM_ADDR_WIDTH_L] ==
         DMEM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:DMEM_ADDR_WIDTH_L]),
        (m1_cache_axi_awaddr[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L] ==
         IMEM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L])
    };

    // 默认配置不生成 ICache，独立保留 M0 直通生成分支
    // 基础 P3/P4/P5 配置不会带入缓存状态、失效比较和额外 AXI 包装逻辑
    generate
        if (ENABLE_ICACHE) begin : gen_m0_icache
            wire [C_AXI_ID_WIDTH-1:0] m0_cache_axi_arid, m0_cache_axi_rid;
            wire [C_AXI_ADDR_WIDTH-1:0] m0_cache_axi_araddr;
            wire [7:0] m0_cache_axi_arlen;
            wire [2:0] m0_cache_axi_arsize, m0_cache_axi_arprot;
            wire [1:0] m0_cache_axi_arburst;
            wire m0_cache_axi_arlock;
            wire [3:0] m0_cache_axi_arcache, m0_cache_axi_arqos;
            wire m0_cache_axi_arvalid, m0_cache_axi_arready;
            wire [C_AXI_DATA_WIDTH-1:0] m0_cache_axi_rdata;
            wire [                 1:0] m0_cache_axi_rresp;
            wire m0_cache_axi_rlast, m0_cache_axi_rvalid, m0_cache_axi_rready;
            wire m0_icache_invalidate =
                m1_fabric_axi_awvalid && m1_fabric_axi_awready &&
                (m1_fabric_axi_awaddr[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L] ==
                 IMEM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L]);

            // M0 没有写通道，但通用缓存仍使用统一接口
            // READ_ONLY 将写侧信号固定为零并直接通过，同时保留可缓存的取指读访问
            axi_lite_cache #(
                .ENABLE_CACHE     (1'b1),
                .READ_ONLY        (1'b1),
                .CACHE_WAYS       (ICACHE_WAYS),
                .CACHE_ENTRIES    (ICACHE_ENTRIES),
                .READ_OUTSTANDING_DEPTH(ICACHE_OUTSTANDING_DEPTH),
                .ENABLE_READ_PREFETCH(ICACHE_PREFETCH),
                .C_AXI_DATA_WIDTH (C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH (C_AXI_ADDR_WIDTH),
                .C_AXI_ID_WIDTH   (C_AXI_ID_WIDTH),
                .CACHE_ADDR_WIDTH (IMEM_ADDR_WIDTH_L),
                .CACHE_BASE_ADDR  (IMEM_BASE_ADDR_L)
            ) u_m0_axi_icache (
                .clk          (clk),
                .rst_n        (rst_n),
                .invalidate_i (m0_icache_invalidate),
                .snoop_invalidate_valid_i(1'b0),
                .snoop_invalidate_addr_i('0),
                .S_AXI_AWID   ('0), .S_AXI_AWADDR ('0), .S_AXI_AWLEN('0),
                .S_AXI_AWSIZE ('0), .S_AXI_AWBURST('0), .S_AXI_AWLOCK(1'b0),
                .S_AXI_AWCACHE('0), .S_AXI_AWQOS('0),
                .S_AXI_AWPROT (3'b000), .S_AXI_AWATOP('0),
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
                .S_AXI_ARPROT (M0_AXI_ARPROT), .S_AXI_ARATOP('0),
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
                .M_AXI_AWPROT (), .M_AXI_AWATOP(),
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
                .M_AXI_ARPROT (m0_cache_axi_arprot), .M_AXI_ARATOP(),
                .M_AXI_ARVALID(m0_cache_axi_arvalid),
                .M_AXI_ARREADY(m0_cache_axi_arready),
                .M_AXI_RID    (m0_cache_axi_rid), .M_AXI_RDATA(m0_cache_axi_rdata),
                .M_AXI_RRESP  (m0_cache_axi_rresp),
                .M_AXI_RLAST  (m0_cache_axi_rlast),
                .M_AXI_RVALID (m0_cache_axi_rvalid),
                .M_AXI_RREADY (m0_cache_axi_rready)
            );

            axi_lite_read_pingpong #(
                .C_AXI_ID_WIDTH(C_AXI_ID_WIDTH),
                .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
                .STAGES          (M0_AXI_PINGPONG_STAGES),
                .FALL_THROUGH    (M0_AXI_PINGPONG_FALL_THROUGH)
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
            // 原样保留 ICache 引入前的基础连接
            axi_lite_read_pingpong #(
                .C_AXI_ID_WIDTH(C_AXI_ID_WIDTH),
                .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
                .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
                .STAGES          (M0_AXI_PINGPONG_STAGES),
                .FALL_THROUGH    (M0_AXI_PINGPONG_FALL_THROUGH)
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

    // M1 的 DCache 固定为读写直写模式，写响应成功后才更新本地数据
    axi_lite_cache #(
        .ENABLE_CACHE      (ENABLE_DCACHE),
        .READ_ONLY         (1'b0),
        .CACHE_WAYS        (DCACHE_WAYS),
        .CACHE_ENTRIES     (DCACHE_ENTRIES),
        .READ_OUTSTANDING_DEPTH(DCACHE_OUTSTANDING_DEPTH),
        .C_AXI_DATA_WIDTH  (C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH  (C_AXI_ADDR_WIDTH),
        .C_AXI_ID_WIDTH    (C_AXI_ID_WIDTH),
        .CACHE_ADDR_WIDTH  (DMEM_ADDR_WIDTH_L),
        .CACHE_BASE_ADDR   (DMEM_BASE_ADDR_L)
    ) u_m1_axi_dcache (
        .clk          (clk),
        .rst_n        (rst_n),
        .invalidate_i (1'b0),
        .snoop_invalidate_valid_i(1'b0),
        .snoop_invalidate_addr_i('0),
        .S_AXI_AWID(M1_AXI_AWID), .S_AXI_AWADDR(M1_AXI_AWADDR),
        .S_AXI_AWLEN(M1_AXI_AWLEN), .S_AXI_AWSIZE(M1_AXI_AWSIZE),
        .S_AXI_AWBURST(M1_AXI_AWBURST), .S_AXI_AWLOCK(M1_AXI_AWLOCK),
        .S_AXI_AWCACHE(M1_AXI_AWCACHE), .S_AXI_AWQOS(M1_AXI_AWQOS),
        .S_AXI_AWPROT (M1_AXI_AWPROT), .S_AXI_AWATOP('0),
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
        .S_AXI_ARPROT (M1_AXI_ARPROT), .S_AXI_ARATOP('0),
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
        .M_AXI_AWPROT (m1_cache_axi_awprot), .M_AXI_AWATOP(),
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
        .M_AXI_ARPROT (m1_cache_axi_arprot), .M_AXI_ARATOP(),
        .M_AXI_ARVALID(m1_cache_axi_arvalid),
        .M_AXI_ARREADY(m1_cache_axi_arready),
        .M_AXI_RID(m1_cache_axi_rid), .M_AXI_RDATA(m1_cache_axi_rdata),
        .M_AXI_RRESP  (m1_cache_axi_rresp),
        .M_AXI_RLAST(m1_cache_axi_rlast),
        .M_AXI_RVALID (m1_cache_axi_rvalid),
        .M_AXI_RREADY (m1_cache_axi_rready)
    );

    // M1 各 AXI-Lite 通道独立缓冲，DCache 和 AXI 主设备各自限制未完成事务数量
    // pingpong 不记录跨通道事务计数
    axi_lite_pingpong #(
        .C_AXI_ID_WIDTH(C_AXI_ID_WIDTH),
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
        .STAGES          (M1_AXI_PINGPONG_STAGES),
        .AW_ROUTE_WIDTH  (6)
    ) u_m1_axi_pingpong (
        .clk          (clk),
        .rst_n        (rst_n),
        .S_AXI_AWID(m1_cache_axi_awid), .S_AXI_AWADDR(m1_cache_axi_awaddr),
        .S_AXI_AWLEN(m1_cache_axi_awlen), .S_AXI_AWSIZE(m1_cache_axi_awsize),
        .S_AXI_AWBURST(m1_cache_axi_awburst), .S_AXI_AWLOCK(m1_cache_axi_awlock),
        .S_AXI_AWCACHE(m1_cache_axi_awcache), .S_AXI_AWQOS(m1_cache_axi_awqos),
        .S_AXI_AWPROT (m1_cache_axi_awprot),
        .S_AXI_AWROUTE(m1_cache_axi_awroute),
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
        .M_AXI_AWROUTE(m1_fabric_axi_awroute),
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

    wire is_m0_imem_r = (m0_fabric_axi_araddr[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L] ==
                         IMEM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L]);

    wire is_m1_imem_r  = (m1_fabric_axi_araddr[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L]  ==
                          IMEM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L]);
    wire is_m1_dmem_r  = (m1_fabric_axi_araddr[C_AXI_ADDR_WIDTH-1:DMEM_ADDR_WIDTH_L]  ==
                          DMEM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:DMEM_ADDR_WIDTH_L]);
    wire is_m1_dm_r    = HAS_DM_L &&
                         (m1_fabric_axi_araddr[C_AXI_ADDR_WIDTH-1:DM_ADDR_WIDTH_L] ==
                          DM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:DM_ADDR_WIDTH_L]);
    wire is_m1_apb_r   = (m1_fabric_axi_araddr[C_AXI_ADDR_WIDTH-1:APB_ADDR_WIDTH_L]   ==
                          APB_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:APB_ADDR_WIDTH_L]);
    wire is_m1_clint_r = (m1_fabric_axi_araddr[C_AXI_ADDR_WIDTH-1:CLINT_ADDR_WIDTH_L] ==
                          CLINT_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:CLINT_ADDR_WIDTH_L]);
    wire is_m1_plic_r  = (m1_fabric_axi_araddr[C_AXI_ADDR_WIDTH-1:PLIC_ADDR_WIDTH_L]  ==
                          PLIC_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:PLIC_ADDR_WIDTH_L]);

    wire is_m1_imem_w  = (m1_fabric_axi_awaddr[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L]  ==
                          IMEM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:IMEM_ADDR_WIDTH_L]);
    wire is_m1_dmem_w  = (m1_fabric_axi_awaddr[C_AXI_ADDR_WIDTH-1:DMEM_ADDR_WIDTH_L]  ==
                          DMEM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:DMEM_ADDR_WIDTH_L]);
    wire is_m1_dm_w    = HAS_DM_L &&
                         (m1_fabric_axi_awaddr[C_AXI_ADDR_WIDTH-1:DM_ADDR_WIDTH_L] ==
                          DM_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:DM_ADDR_WIDTH_L]);
    wire is_m1_apb_w   = (m1_fabric_axi_awaddr[C_AXI_ADDR_WIDTH-1:APB_ADDR_WIDTH_L]   ==
                          APB_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:APB_ADDR_WIDTH_L]);
    wire is_m1_clint_w = (m1_fabric_axi_awaddr[C_AXI_ADDR_WIDTH-1:CLINT_ADDR_WIDTH_L] ==
                          CLINT_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:CLINT_ADDR_WIDTH_L]);
    wire is_m1_plic_w  = (m1_fabric_axi_awaddr[C_AXI_ADDR_WIDTH-1:PLIC_ADDR_WIDTH_L]  ==
                          PLIC_BASE_ADDR_L[C_AXI_ADDR_WIDTH-1:PLIC_ADDR_WIDTH_L]);

    // 以下信号描述 M0/M1 访问 IMEM 时的读地址请求和授权；同拍冲突时由 M1 优先
    wire m0_has_imem_ar_req;
    wire m1_has_imem_ar_req;
    wire m0_imem_ar_grant;
    wire m1_imem_ar_grant;

    // 以下信号根据 M1 读地址选择 DMEM、调试模块、APB、CLINT 或 PLIC，并产生对应授权
    wire m1_has_dmem_ar_req;
    wire m1_has_dm_ar_req;
    wire m1_has_apb_ar_req;
    wire m1_has_clint_ar_req;
    wire m1_has_plic_ar_req;
    wire m1_dmem_ar_grant;
    wire m1_dm_ar_grant;
    wire m1_apb_ar_grant;
    wire m1_clint_ar_grant;
    wire m1_plic_ar_grant;

    // 以下信号选择当前应返回给 M0 或 M1 的读响应，并只对被选从端施加 RREADY
    wire m0_select_imem_r;
    wire m1_select_imem_r;
    wire m1_select_dmem_r;
    wire m1_select_dm_r;
    wire m1_select_apb_r;
    wire m1_select_clint_r;
    wire m1_select_plic_r;
    wire m0_imem_rready;
    wire m1_imem_rready;
    wire m1_dmem_rready;
    wire m1_dm_rready;
    wire m1_apb_rready;
    wire m1_clint_rready;
    wire m1_plic_rready;

    // 以下信号根据 M1 写地址选择从端，并保存选择结果以支持 AW 和 W 分拍握手
    wire m1_has_imem_aw_req;
    wire m1_has_dmem_aw_req;
    wire m1_has_dm_aw_req;
    wire m1_has_apb_aw_req;
    wire m1_has_clint_aw_req;
    wire m1_has_plic_aw_req;
    wire m1_imem_aw_grant;
    wire m1_dmem_aw_grant;
    wire m1_dm_aw_grant;
    wire m1_apb_aw_grant;
    wire m1_clint_aw_grant;
    wire m1_plic_aw_grant;
    wire m1_select_imem_w;
    wire m1_select_dmem_w;
    wire m1_select_dm_w;
    wire m1_select_apb_w;
    wire m1_select_clint_w;
    wire m1_select_plic_w;
    wire m1_select_imem_b;
    wire m1_select_dmem_b;
    wire m1_select_dm_b;
    wire m1_select_apb_b;
    wire m1_select_clint_b;
    wire m1_select_plic_b;

    // 以下计数器记录各读从端尚未返回的事务数；对应传输信号只在 valid/ready 握手完成时置位
    wire [3:0] m0_imem_r_outstanding_cnt;
    wire [3:0] m1_imem_r_outstanding_cnt;
    wire [3:0] m1_dmem_r_outstanding_cnt;
    wire [3:0] m1_dm_r_outstanding_cnt;
    wire [3:0] m1_apb_r_outstanding_cnt;
    wire [3:0] m1_clint_r_outstanding_cnt;
    wire [3:0] m1_plic_r_outstanding_cnt;

    wire m0_has_active_imem_r = m0_imem_r_outstanding_cnt > 0;
    wire m1_has_active_imem_r = m1_imem_r_outstanding_cnt > 0;
    wire m1_has_active_dmem_r = m1_dmem_r_outstanding_cnt > 0;
    wire m1_has_active_dm_r = m1_dm_r_outstanding_cnt > 0;
    wire m1_has_active_apb_r = m1_apb_r_outstanding_cnt > 0;
    wire m1_has_active_clint_r = m1_clint_r_outstanding_cnt > 0;
    wire m1_has_active_plic_r = m1_plic_r_outstanding_cnt > 0;

    wire m0_imem_ar_trans = m0_imem_ar_grant && IMEM_AXI_ARREADY;
    wire m0_imem_r_trans  = m0_fabric_axi_rvalid && m0_fabric_axi_rready && m0_fabric_axi_rlast;

    wire m1_imem_ar_trans  = m1_imem_ar_grant  && IMEM_AXI_ARREADY;
    wire m1_dmem_ar_trans  = m1_dmem_ar_grant  && DMEM_AXI_ARREADY;
    wire m1_dm_ar_trans    = m1_dm_ar_grant    && DM_AXI_ARREADY;
    wire m1_apb_ar_trans   = m1_apb_ar_grant   && OM0_AXI_ARREADY;
    wire m1_clint_ar_trans = m1_clint_ar_grant && OM1_AXI_ARREADY;
    wire m1_plic_ar_trans  = m1_plic_ar_grant  && OM2_AXI_ARREADY;

    wire m1_imem_r_trans  = m1_fabric_axi_rvalid && m1_fabric_axi_rready && m1_select_imem_r && IMEM_AXI_RLAST;
    wire m1_dmem_r_trans  = m1_fabric_axi_rvalid && m1_fabric_axi_rready && m1_select_dmem_r && DMEM_AXI_RLAST;
    wire m1_dm_r_trans    = m1_fabric_axi_rvalid && m1_fabric_axi_rready && m1_select_dm_r && DM_AXI_RLAST;
    wire m1_apb_r_trans   = m1_fabric_axi_rvalid && m1_fabric_axi_rready && m1_select_apb_r && OM0_AXI_RLAST;
    wire m1_clint_r_trans = m1_fabric_axi_rvalid && m1_fabric_axi_rready && m1_select_clint_r && OM1_AXI_RLAST;
    wire m1_plic_r_trans  = m1_fabric_axi_rvalid && m1_fabric_axi_rready && m1_select_plic_r && OM2_AXI_RLAST;

    // 以下计数器记录已接受 AW 但尚未接收 W 数据的写事务，并保持 W 通道目标不变
    wire [3:0] m1_imem_w_outstanding_cnt;
    wire [3:0] m1_dmem_w_outstanding_cnt;
    wire [3:0] m1_dm_w_outstanding_cnt;
    wire [3:0] m1_apb_w_outstanding_cnt;
    wire [3:0] m1_clint_w_outstanding_cnt;
    wire [3:0] m1_plic_w_outstanding_cnt;

    wire m1_has_active_imem_w = m1_imem_w_outstanding_cnt > 0;
    wire m1_has_active_dmem_w = m1_dmem_w_outstanding_cnt > 0;
    wire m1_has_active_dm_w = m1_dm_w_outstanding_cnt > 0;
    wire m1_has_active_apb_w = m1_apb_w_outstanding_cnt > 0;
    wire m1_has_active_clint_w = m1_clint_w_outstanding_cnt > 0;
    wire m1_has_active_plic_w = m1_plic_w_outstanding_cnt > 0;

    wire m1_imem_aw_trans  = m1_imem_aw_grant  && IMEM_AXI_AWREADY;
    wire m1_dmem_aw_trans  = m1_dmem_aw_grant  && DMEM_AXI_AWREADY;
    wire m1_dm_aw_trans    = m1_dm_aw_grant    && DM_AXI_AWREADY;
    wire m1_apb_aw_trans   = m1_apb_aw_grant   && OM0_AXI_AWREADY;
    wire m1_clint_aw_trans = m1_clint_aw_grant && OM1_AXI_AWREADY;
    wire m1_plic_aw_trans  = m1_plic_aw_grant  && OM2_AXI_AWREADY;

    wire m1_imem_w_trans  = m1_fabric_axi_wvalid && IMEM_AXI_WREADY && m1_select_imem_w && m1_fabric_axi_wlast;
    wire m1_dmem_w_trans  = m1_fabric_axi_wvalid && DMEM_AXI_WREADY && m1_select_dmem_w && m1_fabric_axi_wlast;
    wire m1_dm_w_trans    = m1_fabric_axi_wvalid && DM_AXI_WREADY   && m1_select_dm_w && m1_fabric_axi_wlast;
    wire m1_apb_w_trans   = m1_fabric_axi_wvalid && OM0_AXI_WREADY  && m1_select_apb_w && m1_fabric_axi_wlast;
    wire m1_clint_w_trans = m1_fabric_axi_wvalid && OM1_AXI_WREADY  && m1_select_clint_w && m1_fabric_axi_wlast;
    wire m1_plic_w_trans  = m1_fabric_axi_wvalid && OM2_AXI_WREADY  && m1_select_plic_w && m1_fabric_axi_wlast;

    // 以下计数器记录已写入从端但尚未向 M1 返回 B 响应的写事务
    wire [3:0] m1_imem_b_outstanding_cnt;
    wire [3:0] m1_dmem_b_outstanding_cnt;
    wire [3:0] m1_dm_b_outstanding_cnt;
    wire [3:0] m1_apb_b_outstanding_cnt;
    wire [3:0] m1_clint_b_outstanding_cnt;
    wire [3:0] m1_plic_b_outstanding_cnt;

    wire m1_has_active_imem_b = m1_imem_b_outstanding_cnt > 0;
    wire m1_has_active_dmem_b = m1_dmem_b_outstanding_cnt > 0;
    wire m1_has_active_dm_b = m1_dm_b_outstanding_cnt > 0;
    wire m1_has_active_apb_b = m1_apb_b_outstanding_cnt > 0;
    wire m1_has_active_clint_b = m1_clint_b_outstanding_cnt > 0;
    wire m1_has_active_plic_b = m1_plic_b_outstanding_cnt > 0;

    wire m1_imem_b_trans  = IMEM_AXI_BVALID && m1_fabric_axi_bready && m1_select_imem_b;
    wire m1_dmem_b_trans  = DMEM_AXI_BVALID && m1_fabric_axi_bready && m1_select_dmem_b;
    wire m1_dm_b_trans    = DM_AXI_BVALID   && m1_fabric_axi_bready && m1_select_dm_b;
    wire m1_apb_b_trans   = OM0_AXI_BVALID  && m1_fabric_axi_bready && m1_select_apb_b;
    wire m1_clint_b_trans = OM1_AXI_BVALID  && m1_fabric_axi_bready && m1_select_clint_b;
    wire m1_plic_b_trans  = OM2_AXI_BVALID  && m1_fabric_axi_bready && m1_select_plic_b;

    // bus_trans_cnt 根据地址接受和响应消费事件更新各从端未完成事务数，避免响应被路由到错误主端
    wire [3:0] m0_imem_r_outstanding_cnt_nxt;
    wire [3:0] m1_imem_r_outstanding_cnt_nxt;
    wire [3:0] m1_dmem_r_outstanding_cnt_nxt;
    wire [3:0] m1_dm_r_outstanding_cnt_nxt;
    wire [3:0] m1_apb_r_outstanding_cnt_nxt;
    wire [3:0] m1_clint_r_outstanding_cnt_nxt;
    wire [3:0] m1_plic_r_outstanding_cnt_nxt;

    wire [3:0] m1_imem_w_outstanding_cnt_nxt;
    wire [3:0] m1_dmem_w_outstanding_cnt_nxt;
    wire [3:0] m1_dm_w_outstanding_cnt_nxt;
    wire [3:0] m1_apb_w_outstanding_cnt_nxt;
    wire [3:0] m1_clint_w_outstanding_cnt_nxt;
    wire [3:0] m1_plic_w_outstanding_cnt_nxt;

    wire [3:0] m1_imem_b_outstanding_cnt_nxt;
    wire [3:0] m1_dmem_b_outstanding_cnt_nxt;
    wire [3:0] m1_dm_b_outstanding_cnt_nxt;
    wire [3:0] m1_apb_b_outstanding_cnt_nxt;
    wire [3:0] m1_clint_b_outstanding_cnt_nxt;
    wire [3:0] m1_plic_b_outstanding_cnt_nxt;

    // 各从端未完成计数共用此增减函数，用于将响应送回正确主端并防止计数溢出
    function automatic [3:0] cnt_nxt(
        input [3:0] cnt,
        input       inc_trans,
        input       dec_trans
    );
        begin
            cnt_nxt = ({4{ inc_trans & ~dec_trans}} & (cnt + 4'd1)) |
                      ({4{~inc_trans &  dec_trans}} & (cnt - 4'd1)) |
                      ({4{(inc_trans & dec_trans) | (~inc_trans & ~dec_trans)}} & cnt);
        end
    endfunction

    assign m0_imem_r_outstanding_cnt_nxt  = cnt_nxt(m0_imem_r_outstanding_cnt,  m0_imem_ar_trans,  m0_imem_r_trans);
    assign m1_imem_r_outstanding_cnt_nxt  = cnt_nxt(m1_imem_r_outstanding_cnt,  m1_imem_ar_trans,  m1_imem_r_trans);
    assign m1_dmem_r_outstanding_cnt_nxt  = cnt_nxt(m1_dmem_r_outstanding_cnt,  m1_dmem_ar_trans,  m1_dmem_r_trans);
    assign m1_dm_r_outstanding_cnt_nxt    = cnt_nxt(m1_dm_r_outstanding_cnt,    m1_dm_ar_trans,    m1_dm_r_trans);
    assign m1_apb_r_outstanding_cnt_nxt   = cnt_nxt(m1_apb_r_outstanding_cnt,   m1_apb_ar_trans,   m1_apb_r_trans);
    assign m1_clint_r_outstanding_cnt_nxt = cnt_nxt(m1_clint_r_outstanding_cnt, m1_clint_ar_trans, m1_clint_r_trans);
    assign m1_plic_r_outstanding_cnt_nxt  = cnt_nxt(m1_plic_r_outstanding_cnt,  m1_plic_ar_trans,  m1_plic_r_trans);

    assign m1_imem_w_outstanding_cnt_nxt  = cnt_nxt(m1_imem_w_outstanding_cnt,  m1_imem_aw_trans,  m1_imem_w_trans);
    assign m1_dmem_w_outstanding_cnt_nxt  = cnt_nxt(m1_dmem_w_outstanding_cnt,  m1_dmem_aw_trans,  m1_dmem_w_trans);
    assign m1_dm_w_outstanding_cnt_nxt    = cnt_nxt(m1_dm_w_outstanding_cnt,    m1_dm_aw_trans,    m1_dm_w_trans);
    assign m1_apb_w_outstanding_cnt_nxt   = cnt_nxt(m1_apb_w_outstanding_cnt,   m1_apb_aw_trans,   m1_apb_w_trans);
    assign m1_clint_w_outstanding_cnt_nxt = cnt_nxt(m1_clint_w_outstanding_cnt, m1_clint_aw_trans, m1_clint_w_trans);
    assign m1_plic_w_outstanding_cnt_nxt  = cnt_nxt(m1_plic_w_outstanding_cnt,  m1_plic_aw_trans,  m1_plic_w_trans);

    assign m1_imem_b_outstanding_cnt_nxt  = cnt_nxt(m1_imem_b_outstanding_cnt,  m1_imem_aw_trans,  m1_imem_b_trans);
    assign m1_dmem_b_outstanding_cnt_nxt  = cnt_nxt(m1_dmem_b_outstanding_cnt,  m1_dmem_aw_trans,  m1_dmem_b_trans);
    assign m1_dm_b_outstanding_cnt_nxt    = cnt_nxt(m1_dm_b_outstanding_cnt,    m1_dm_aw_trans,    m1_dm_b_trans);
    assign m1_apb_b_outstanding_cnt_nxt   = cnt_nxt(m1_apb_b_outstanding_cnt,   m1_apb_aw_trans,   m1_apb_b_trans);
    assign m1_clint_b_outstanding_cnt_nxt = cnt_nxt(m1_clint_b_outstanding_cnt, m1_clint_aw_trans, m1_clint_b_trans);
    assign m1_plic_b_outstanding_cnt_nxt  = cnt_nxt(m1_plic_b_outstanding_cnt,  m1_plic_aw_trans,  m1_plic_b_trans);

    wire m1_has_active_imem_r_nxt  = (m1_imem_r_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dmem_r_nxt  = (m1_dmem_r_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dm_r_nxt    = (m1_dm_r_outstanding_cnt_nxt    > 0);
    wire m1_has_active_apb_r_nxt   = (m1_apb_r_outstanding_cnt_nxt   > 0);
    wire m1_has_active_clint_r_nxt = (m1_clint_r_outstanding_cnt_nxt > 0);
    wire m1_has_active_plic_r_nxt  = (m1_plic_r_outstanding_cnt_nxt  > 0);

    wire m1_has_active_imem_w_nxt  = (m1_imem_w_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dmem_w_nxt  = (m1_dmem_w_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dm_w_nxt    = (m1_dm_w_outstanding_cnt_nxt    > 0);
    wire m1_has_active_apb_w_nxt   = (m1_apb_w_outstanding_cnt_nxt   > 0);
    wire m1_has_active_clint_w_nxt = (m1_clint_w_outstanding_cnt_nxt > 0);
    wire m1_has_active_plic_w_nxt  = (m1_plic_w_outstanding_cnt_nxt  > 0);

    wire m1_has_active_imem_b_nxt  = (m1_imem_b_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dmem_b_nxt  = (m1_dmem_b_outstanding_cnt_nxt  > 0);
    wire m1_has_active_dm_b_nxt    = (m1_dm_b_outstanding_cnt_nxt    > 0);
    wire m1_has_active_apb_b_nxt   = (m1_apb_b_outstanding_cnt_nxt   > 0);
    wire m1_has_active_clint_b_nxt = (m1_clint_b_outstanding_cnt_nxt > 0);
    wire m1_has_active_plic_b_nxt  = (m1_plic_b_outstanding_cnt_nxt  > 0);

    // ==================== 优先级跟踪寄存器 ====================
    // 位零至位五依次对应 IMEM、DMEM、DM、APB、CLINT 和 PLIC
    reg [5:0] m1_slave_sel_r;
    reg [5:0] m1_slave_sel_b;
    reg [5:0] m1_slave_sel_w;

    wire [5:0] m1_active_r = {
        m1_has_active_plic_r,
        m1_has_active_clint_r,
        m1_has_active_apb_r,
        m1_has_active_dm_r,
        m1_has_active_dmem_r,
        m1_has_active_imem_r
    };
    wire [5:0] m1_active_w = {
        m1_has_active_plic_w,
        m1_has_active_clint_w,
        m1_has_active_apb_w,
        m1_has_active_dm_w,
        m1_has_active_dmem_w,
        m1_has_active_imem_w
    };
    wire [5:0] m1_active_b = {
        m1_has_active_plic_b,
        m1_has_active_clint_b,
        m1_has_active_apb_b,
        m1_has_active_dm_b,
        m1_has_active_dmem_b,
        m1_has_active_imem_b
    };

    wire [5:0] m1_active_r_nxt = {
        m1_has_active_plic_r_nxt,
        m1_has_active_clint_r_nxt,
        m1_has_active_apb_r_nxt,
        m1_has_active_dm_r_nxt,
        m1_has_active_dmem_r_nxt,
        m1_has_active_imem_r_nxt
    };
    wire [5:0] m1_active_w_nxt = {
        m1_has_active_plic_w_nxt,
        m1_has_active_clint_w_nxt,
        m1_has_active_apb_w_nxt,
        m1_has_active_dm_w_nxt,
        m1_has_active_dmem_w_nxt,
        m1_has_active_imem_w_nxt
    };
    wire [5:0] m1_active_b_nxt = {
        m1_has_active_plic_b_nxt,
        m1_has_active_clint_b_nxt,
        m1_has_active_apb_b_nxt,
        m1_has_active_dm_b_nxt,
        m1_has_active_dmem_b_nxt,
        m1_has_active_imem_b_nxt
    };

    // 读写地址准入只允许当前未完成事务所属的目标继续接收请求。
    // m1_slave_sel_* 已在接收首个事务时锁存目标；用这个窄 one-hot token
    // 做匹配，避免把每个未完成计数器的比较器重新接回 AXI 地址 READY 路径。
    // 当前没有同类未完成事务时，任意有效目标都可以开始新的事务。
    wire [5:0] m1_active_write_target = m1_active_w | m1_active_b;
    wire [5:0] m1_ar_target = {
        is_m1_plic_r, is_m1_clint_r, is_m1_apb_r,
        is_m1_dm_r, is_m1_dmem_r, is_m1_imem_r
    };
    wire [5:0] m1_aw_target = {
        is_m1_plic_w, is_m1_clint_w, is_m1_apb_w,
        is_m1_dm_w, is_m1_dmem_w, is_m1_imem_w
    };
    wire m1_ar_target_allowed =
        !(|m1_active_r) ||
        (|(m1_slave_sel_r & m1_ar_target));

    // 写地址同时锁定尚未发送 W 数据和等待 B 响应的目标；m1_slave_sel_b
    // 覆盖整个 AW 到 B 生命周期，因此同一窄 token 可安全复用为写目标锁。
    wire m1_aw_target_allowed =
        !(|m1_active_write_target) ||
        (|(m1_slave_sel_b & m1_aw_target));

    // 有 ping-pong 级时，读地址准入确保 m1_active_r_nxt 始终是零或 one-hot，
    // 直接锁存可避免宽状态 case 的 CE 控制锥。零级直通保留原有自保持编码，
    // 与该配置的零延迟通道状态行为保持一致。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_slave_sel_r <= 6'b000001;
        end else if (M1_AXI_PINGPONG_STAGES != 0) begin
            m1_slave_sel_r <= m1_active_r_nxt;
        end else begin
            case (m1_active_r_nxt)
                6'b000000: m1_slave_sel_r <= 6'b000000;
                6'b000001: m1_slave_sel_r <= 6'b000001;
                6'b000010: m1_slave_sel_r <= 6'b000010;
                6'b000100: m1_slave_sel_r <= 6'b000100;
                6'b001000: m1_slave_sel_r <= 6'b001000;
                6'b010000: m1_slave_sel_r <= 6'b010000;
                6'b100000: m1_slave_sel_r <= 6'b100000;
                default:   m1_slave_sel_r <= m1_slave_sel_r;
            endcase
        end
    end

    // 有 ping-pong 级时，写地址准入在 AW 至 B 的整个生命周期中保持目标唯一，
    // m1_active_b_nxt 因而为零或 one-hot；直接锁存可避免 CE 控制锥。零级
    // 直通保留原有自保持编码，避免改变无缓冲通道的历史交叉通道时序。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_slave_sel_b <= 6'b000001;
        end else if (M1_AXI_PINGPONG_STAGES != 0) begin
            m1_slave_sel_b <= m1_active_b_nxt;
        end else begin
            case (m1_active_b_nxt)
                6'b000000: m1_slave_sel_b <= 6'b000000;
                6'b000001: m1_slave_sel_b <= 6'b000001;
                6'b000010: m1_slave_sel_b <= 6'b000010;
                6'b000100: m1_slave_sel_b <= 6'b000100;
                6'b001000: m1_slave_sel_b <= 6'b001000;
                6'b010000: m1_slave_sel_b <= 6'b010000;
                6'b100000: m1_slave_sel_b <= 6'b100000;
                default:   m1_slave_sel_b <= m1_slave_sel_b;
            endcase
        end
    end

    // W 从端选择寄存器锁定 AW 已选中的目标，支持地址和数据分拍到达
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m1_slave_sel_w <= 6'b000001;
        end else if (M1_AXI_PINGPONG_STAGES != 0) begin
            // 写地址准入保证从 AW 发出到 B 返回期间只有一个目标活动；
            // m1_active_w_nxt 因而是零或 one-hot，可直接登记而无需宽 case
            // 控制锥。W 通道的数据选择仍保留同拍 AW 的既有回退逻辑，支持
            // AW/W 同拍到达及分拍到达两种 AXI-Lite 时序。
            m1_slave_sel_w <= m1_active_w_nxt;
        end else begin
            case (m1_active_w_nxt)
                6'b000000: m1_slave_sel_w <= 6'b000000;
                6'b000001: m1_slave_sel_w <= 6'b000001;
                6'b000010: m1_slave_sel_w <= 6'b000010;
                6'b000100: m1_slave_sel_w <= 6'b000100;
                6'b001000: m1_slave_sel_w <= 6'b001000;
                6'b010000: m1_slave_sel_w <= 6'b010000;
                6'b100000: m1_slave_sel_w <= 6'b100000;
                default:   m1_slave_sel_w <= m1_slave_sel_w;
            endcase
        end
    end

    // 以下触发器组保存各从端当前未完成事务数，供下一周期选择目标从端并限制新的读地址、写地址和响应接收
    gnrl_dfflr #(.DW(4)) m0_imem_r_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m0_imem_r_outstanding_cnt_nxt),  .qout(m0_imem_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_imem_r_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_imem_r_outstanding_cnt_nxt),  .qout(m1_imem_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dmem_r_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dmem_r_outstanding_cnt_nxt),  .qout(m1_dmem_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dm_r_cnt_dfflr    (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dm_r_outstanding_cnt_nxt),    .qout(m1_dm_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_apb_r_cnt_dfflr   (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_apb_r_outstanding_cnt_nxt),   .qout(m1_apb_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_clint_r_cnt_dfflr (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_clint_r_outstanding_cnt_nxt), .qout(m1_clint_r_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_plic_r_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_plic_r_outstanding_cnt_nxt),  .qout(m1_plic_r_outstanding_cnt));

    gnrl_dfflr #(.DW(4)) m1_imem_w_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_imem_w_outstanding_cnt_nxt),  .qout(m1_imem_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dmem_w_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dmem_w_outstanding_cnt_nxt),  .qout(m1_dmem_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dm_w_cnt_dfflr    (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dm_w_outstanding_cnt_nxt),    .qout(m1_dm_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_apb_w_cnt_dfflr   (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_apb_w_outstanding_cnt_nxt),   .qout(m1_apb_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_clint_w_cnt_dfflr (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_clint_w_outstanding_cnt_nxt), .qout(m1_clint_w_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_plic_w_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_plic_w_outstanding_cnt_nxt),  .qout(m1_plic_w_outstanding_cnt));

    gnrl_dfflr #(.DW(4)) m1_imem_b_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_imem_b_outstanding_cnt_nxt),  .qout(m1_imem_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dmem_b_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dmem_b_outstanding_cnt_nxt),  .qout(m1_dmem_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_dm_b_cnt_dfflr    (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_dm_b_outstanding_cnt_nxt),    .qout(m1_dm_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_apb_b_cnt_dfflr   (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_apb_b_outstanding_cnt_nxt),   .qout(m1_apb_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_clint_b_cnt_dfflr (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_clint_b_outstanding_cnt_nxt), .qout(m1_clint_b_outstanding_cnt));
    gnrl_dfflr #(.DW(4)) m1_plic_b_cnt_dfflr  (.clk(clk), .rst_n(rst_n), .lden(1'b1), .dnxt(m1_plic_b_outstanding_cnt_nxt),  .qout(m1_plic_b_outstanding_cnt));

    // m0_rdata_* 组成深度四的 M0 读响应 FIFO，用于在 IFU stall 时保存 IMEM 返回数据
    // FIFO 仅在上游暂不能消费 IMEM 返回时保存数据，避免把 M1 响应选择条件
    // 直接扇入 M0 的 RREADY；深度四可覆盖短暂仲裁冲突且面积很小
    localparam int RDATA_FIFO_DEPTH = 4;
    localparam int RDATA_FIFO_ADDR_WIDTH = $clog2(RDATA_FIFO_DEPTH);
    localparam [RDATA_FIFO_ADDR_WIDTH:0] RDATA_FIFO_FULL_COUNT =
        (RDATA_FIFO_ADDR_WIDTH+1)'(RDATA_FIFO_DEPTH);
    localparam [RDATA_FIFO_ADDR_WIDTH-1:0] RDATA_FIFO_LAST_INDEX =
        RDATA_FIFO_ADDR_WIDTH'(RDATA_FIFO_DEPTH - 1);

    reg [C_AXI_DATA_WIDTH-1:0] m0_rdata_rdata [RDATA_FIFO_DEPTH-1:0];
    reg [1:0]                  m0_rdata_rresp [RDATA_FIFO_DEPTH-1:0];
    reg [C_AXI_ID_WIDTH-1:0]   m0_rdata_rid   [RDATA_FIFO_DEPTH-1:0];
    reg                         m0_rdata_rlast [RDATA_FIFO_DEPTH-1:0];
    reg [RDATA_FIFO_ADDR_WIDTH-1:0] m0_rdata_wr_ptr;
    reg [RDATA_FIFO_ADDR_WIDTH-1:0] m0_rdata_rd_ptr;
    reg [RDATA_FIFO_ADDR_WIDTH:0]   m0_rdata_count;

    wire m0_rdata_empty = (m0_rdata_count == 0);
    wire m0_rdata_full  = (m0_rdata_count == RDATA_FIFO_FULL_COUNT);
    wire m0_rdata_all_cached = ({1'b0, m0_rdata_count} == m0_imem_r_outstanding_cnt);

    wire m0_rdata_push = IMEM_AXI_RVALID && m0_select_imem_r &&
                         ((!m0_fabric_axi_rready) || (m0_rdata_count > 0));
    wire m0_rdata_pop = !m0_rdata_empty && m0_fabric_axi_rready;

    integer fifo_i;
    // FIFO 同拍推入和取出时两个指针前移，保持连续取指返回吞吐
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m0_rdata_wr_ptr <= '0;
            m0_rdata_rd_ptr <= '0;
            m0_rdata_count  <= '0;
            for (fifo_i = 0; fifo_i < RDATA_FIFO_DEPTH; fifo_i = fifo_i + 1) begin
                m0_rdata_rdata[fifo_i] <= '0;
                m0_rdata_rresp[fifo_i] <= '0;
                m0_rdata_rid[fifo_i] <= '0;
                m0_rdata_rlast[fifo_i] <= 1'b0;
            end
        end else begin
            if (m0_rdata_push && m0_rdata_pop) begin
                m0_rdata_rdata[m0_rdata_wr_ptr] <= IMEM_AXI_RDATA;
                m0_rdata_rresp[m0_rdata_wr_ptr] <= IMEM_AXI_RRESP;
                m0_rdata_rid[m0_rdata_wr_ptr] <= IMEM_AXI_RID;
                m0_rdata_rlast[m0_rdata_wr_ptr] <= IMEM_AXI_RLAST;
                m0_rdata_wr_ptr <= (m0_rdata_wr_ptr == RDATA_FIFO_LAST_INDEX) ? '0 : m0_rdata_wr_ptr + 1'b1;
                m0_rdata_rd_ptr <= (m0_rdata_rd_ptr == RDATA_FIFO_LAST_INDEX) ? '0 : m0_rdata_rd_ptr + 1'b1;
            end else if (m0_rdata_push && !m0_rdata_full) begin
                m0_rdata_rdata[m0_rdata_wr_ptr] <= IMEM_AXI_RDATA;
                m0_rdata_rresp[m0_rdata_wr_ptr] <= IMEM_AXI_RRESP;
                m0_rdata_rid[m0_rdata_wr_ptr] <= IMEM_AXI_RID;
                m0_rdata_rlast[m0_rdata_wr_ptr] <= IMEM_AXI_RLAST;
                m0_rdata_wr_ptr <= (m0_rdata_wr_ptr == RDATA_FIFO_LAST_INDEX) ? '0 : m0_rdata_wr_ptr + 1'b1;
                m0_rdata_count <= m0_rdata_count + 1'b1;
            end else if (m0_rdata_pop) begin
                m0_rdata_rd_ptr <= (m0_rdata_rd_ptr == RDATA_FIFO_LAST_INDEX) ? '0 : m0_rdata_rd_ptr + 1'b1;
                m0_rdata_count <= m0_rdata_count - 1'b1;
            end
        end
    end

    // 此处对 M0 和 M1 的 IMEM 读地址进行仲裁；M1 优先以避免数据访问等待取指返回
    assign m0_has_imem_ar_req = m0_fabric_axi_arvalid && is_m0_imem_r;
    assign m1_has_imem_ar_req = m1_fabric_axi_arvalid && is_m1_imem_r;

    // M1 优先；M0 仅在 M1 没有同目标请求且没有 IMEM 未完成读时才能发起
    assign m0_imem_ar_grant = m0_has_imem_ar_req && !m1_has_imem_ar_req && !m1_has_active_imem_r;
    assign m1_imem_ar_grant = m1_has_imem_ar_req && m1_ar_target_allowed;

    // 本块根据 M1 当前读地址生成从端请求和授权
    // 地址不属于任何从端窗口时，不发起读事务
    assign m1_has_dmem_ar_req  = m1_fabric_axi_arvalid && is_m1_dmem_r;
    assign m1_has_dm_ar_req    = m1_fabric_axi_arvalid && is_m1_dm_r;
    assign m1_has_apb_ar_req   = m1_fabric_axi_arvalid && is_m1_apb_r;
    assign m1_has_clint_ar_req = m1_fabric_axi_arvalid && is_m1_clint_r;
    assign m1_has_plic_ar_req  = m1_fabric_axi_arvalid && is_m1_plic_r;

    assign m1_dmem_ar_grant  = m1_has_dmem_ar_req  && m1_ar_target_allowed;
    assign m1_dm_ar_grant    = m1_has_dm_ar_req    && m1_ar_target_allowed;
    assign m1_apb_ar_grant   = m1_has_apb_ar_req   && m1_ar_target_allowed;
    assign m1_clint_ar_grant = m1_has_clint_ar_req && m1_ar_target_allowed;
    assign m1_plic_ar_grant  = m1_has_plic_ar_req  && m1_ar_target_allowed;

    // 本块从选中的从端取回 RDATA、RRESP 和 RVALID，只向该从端发送 RREADY
    // 全部 M0 指令响应已保存在本地 FIFO 时，外部 IMEM R 通道不再接收 M0 响应
    // 因此 M0 RREADY 不会与 IFU PC 的组合逻辑形成新的长路径
    wire m0_imem_response_eligible =
        m0_has_active_imem_r && !m0_rdata_all_cached;
    assign m0_select_imem_r = m0_imem_response_eligible;
    assign m1_select_imem_r = m1_slave_sel_r[0] && m1_has_active_imem_r && m0_rdata_all_cached;
    assign m1_select_dmem_r = m1_slave_sel_r[1] && m1_has_active_dmem_r;
    assign m1_select_dm_r   = m1_slave_sel_r[2] && m1_has_active_dm_r;
    assign m1_select_apb_r  = m1_slave_sel_r[3] && m1_has_active_apb_r;
    assign m1_select_clint_r= m1_slave_sel_r[4] && m1_has_active_clint_r;
    assign m1_select_plic_r = m1_slave_sel_r[5] && m1_has_active_plic_r;

    assign m0_imem_rready = ((m0_select_imem_r && m0_fabric_axi_rready) || m0_rdata_push) &&
                            !(m0_rdata_full && !m0_fabric_axi_rready);
    assign m1_imem_rready = m1_select_imem_r && m1_fabric_axi_rready;
    assign m1_dmem_rready = m1_select_dmem_r && m1_fabric_axi_rready;
    assign m1_dm_rready   = m1_select_dm_r   && m1_fabric_axi_rready;
    assign m1_apb_rready  = m1_select_apb_r  && m1_fabric_axi_rready;
    assign m1_clint_rready= m1_select_clint_r&& m1_fabric_axi_rready;
    assign m1_plic_rready = m1_select_plic_r && m1_fabric_axi_rready;

    // 此处根据 M1 当前写地址产生各从端 AW 授权，并保留写数据与写响应所需的目标选择
    assign m1_has_imem_aw_req  = m1_fabric_axi_awvalid && is_m1_imem_w;
    assign m1_has_dmem_aw_req  = m1_fabric_axi_awvalid && is_m1_dmem_w;
    assign m1_has_dm_aw_req    = m1_fabric_axi_awvalid && is_m1_dm_w;
    assign m1_has_apb_aw_req   = m1_fabric_axi_awvalid && is_m1_apb_w;
    assign m1_has_clint_aw_req = m1_fabric_axi_awvalid && is_m1_clint_w;
    assign m1_has_plic_aw_req  = m1_fabric_axi_awvalid && is_m1_plic_w;

    assign m1_imem_aw_grant  = m1_has_imem_aw_req  && m1_aw_target_allowed;
    assign m1_dmem_aw_grant  = m1_has_dmem_aw_req  && m1_aw_target_allowed;
    assign m1_dm_aw_grant    = m1_has_dm_aw_req    && m1_aw_target_allowed;
    assign m1_apb_aw_grant   = m1_has_apb_aw_req   && m1_aw_target_allowed;
    assign m1_clint_aw_grant = m1_has_clint_aw_req && m1_aw_target_allowed;
    assign m1_plic_aw_grant  = m1_has_plic_aw_req  && m1_aw_target_allowed;

    // m1_select_*_w 使用实际 AW 握手事件而非单纯授权，防止 AW 尚未被从端接收而 W 先到达时错误减少计数
    assign m1_select_imem_w  = (m1_slave_sel_w[0] && m1_has_active_imem_w)  || ((~|m1_active_w) && m1_imem_aw_trans);
    assign m1_select_dmem_w  = (m1_slave_sel_w[1] && m1_has_active_dmem_w)  || ((~|m1_active_w) && m1_dmem_aw_trans);
    assign m1_select_dm_w    = (m1_slave_sel_w[2] && m1_has_active_dm_w)    || ((~|m1_active_w) && m1_dm_aw_trans);
    assign m1_select_apb_w   = (m1_slave_sel_w[3] && m1_has_active_apb_w)   || ((~|m1_active_w) && m1_apb_aw_trans);
    assign m1_select_clint_w = (m1_slave_sel_w[4] && m1_has_active_clint_w) || ((~|m1_active_w) && m1_clint_aw_trans);
    assign m1_select_plic_w  = (m1_slave_sel_w[5] && m1_has_active_plic_w)  || ((~|m1_active_w) && m1_plic_aw_trans);

    generate
        if (M1_AXI_PINGPONG_STAGES != 0) begin : gen_registered_m1_b_select
            // With an M1 elastic stage, m1_slave_sel_b is written from the
            // one-hot active-B state and stays valid from the accepted AW
            // until its B handshake.  Rechecking all six outstanding counters
            // here only puts those wide response counters on the B mux path.
            // The zero-selector fallback covers a same-cycle first AW/B
            // response before m1_slave_sel_b is captured.  Its target is
            // carried in the AW elastic payload, rather than re-decoded from
            // the queue output in this response cone.
            assign m1_select_imem_b  = m1_slave_sel_b[0] ||
                                       ((~|m1_slave_sel_b) && m1_fabric_axi_awvalid &&
                                        m1_fabric_axi_awroute[0]);
            assign m1_select_dmem_b  = m1_slave_sel_b[1] ||
                                       ((~|m1_slave_sel_b) && m1_fabric_axi_awvalid &&
                                        m1_fabric_axi_awroute[1]);
            assign m1_select_dm_b    = m1_slave_sel_b[2] ||
                                       ((~|m1_slave_sel_b) && m1_fabric_axi_awvalid &&
                                        m1_fabric_axi_awroute[2]);
            assign m1_select_apb_b   = m1_slave_sel_b[3] ||
                                       ((~|m1_slave_sel_b) && m1_fabric_axi_awvalid &&
                                        m1_fabric_axi_awroute[3]);
            assign m1_select_clint_b = m1_slave_sel_b[4] ||
                                       ((~|m1_slave_sel_b) && m1_fabric_axi_awvalid &&
                                        m1_fabric_axi_awroute[4]);
            assign m1_select_plic_b  = m1_slave_sel_b[5] ||
                                       ((~|m1_slave_sel_b) && m1_fabric_axi_awvalid &&
                                        m1_fabric_axi_awroute[5]);
        end else begin : gen_direct_m1_b_select
            // Preserve the pre-existing live-counter selection for a zero
            // stage interface, where the response path intentionally remains
            // fully combinational and does not own a registered selector.
            assign m1_select_imem_b  = (m1_slave_sel_b[0] && m1_has_active_imem_b)  || ((~|m1_active_b) && m1_imem_aw_trans);
            assign m1_select_dmem_b  = (m1_slave_sel_b[1] && m1_has_active_dmem_b)  || ((~|m1_active_b) && m1_dmem_aw_trans);
            assign m1_select_dm_b    = (m1_slave_sel_b[2] && m1_has_active_dm_b)    || ((~|m1_active_b) && m1_dm_aw_trans);
            assign m1_select_apb_b   = (m1_slave_sel_b[3] && m1_has_active_apb_b)   || ((~|m1_active_b) && m1_apb_aw_trans);
            assign m1_select_clint_b = (m1_slave_sel_b[4] && m1_has_active_clint_b) || ((~|m1_active_b) && m1_clint_aw_trans);
            assign m1_select_plic_b  = (m1_slave_sel_b[5] && m1_has_active_plic_b)  || ((~|m1_active_b) && m1_plic_aw_trans);
        end
    endgenerate

    // 以下赋值将内部选择结果连接到各 AXI4-Full 从端端口，所有从端均使用系统时钟和复位
    assign OM0_AXI_ACLK    = clk;
    assign OM0_AXI_ARESETN = rst_n;
    assign OM1_AXI_ACLK    = clk;
    assign OM1_AXI_ARESETN = rst_n;
    assign OM2_AXI_ACLK    = clk;
    assign OM2_AXI_ARESETN = rst_n;

    // 读地址通道将获准的 M0 或 M1 请求送到目标从端，并仅向发起端返回对应 ARREADY
    assign IMEM_AXI_ARADDR  = m1_imem_ar_grant ? m1_fabric_axi_araddr : (m0_imem_ar_grant ? m0_fabric_axi_araddr : '0);
    assign IMEM_AXI_ARID    = m1_imem_ar_grant ? m1_fabric_axi_arid    : (m0_imem_ar_grant ? m0_fabric_axi_arid    : '0);
    assign IMEM_AXI_ARLEN   = m1_imem_ar_grant ? m1_fabric_axi_arlen   : (m0_imem_ar_grant ? m0_fabric_axi_arlen   : '0);
    assign IMEM_AXI_ARSIZE  = m1_imem_ar_grant ? m1_fabric_axi_arsize  : (m0_imem_ar_grant ? m0_fabric_axi_arsize  : '0);
    assign IMEM_AXI_ARBURST = m1_imem_ar_grant ? m1_fabric_axi_arburst : (m0_imem_ar_grant ? m0_fabric_axi_arburst : '0);
    assign IMEM_AXI_ARLOCK  = m1_imem_ar_grant ? m1_fabric_axi_arlock  : (m0_imem_ar_grant ? m0_fabric_axi_arlock  : 1'b0);
    assign IMEM_AXI_ARCACHE = m1_imem_ar_grant ? m1_fabric_axi_arcache : (m0_imem_ar_grant ? m0_fabric_axi_arcache : '0);
    assign IMEM_AXI_ARPROT  = m1_imem_ar_grant ? m1_fabric_axi_arprot : (m0_imem_ar_grant ? m0_fabric_axi_arprot : '0);
    assign IMEM_AXI_ARQOS   = m1_imem_ar_grant ? m1_fabric_axi_arqos   : (m0_imem_ar_grant ? m0_fabric_axi_arqos   : '0);
    assign IMEM_AXI_ARVALID = m1_imem_ar_grant ? m1_fabric_axi_arvalid : (m0_imem_ar_grant ? m0_fabric_axi_arvalid : 1'b0);

    assign DMEM_AXI_ARADDR  = m1_fabric_axi_araddr;
    assign DMEM_AXI_ARID    = m1_fabric_axi_arid;
    assign DMEM_AXI_ARLEN   = m1_fabric_axi_arlen;
    assign DMEM_AXI_ARSIZE  = m1_fabric_axi_arsize;
    assign DMEM_AXI_ARBURST = m1_fabric_axi_arburst;
    assign DMEM_AXI_ARLOCK  = m1_fabric_axi_arlock;
    assign DMEM_AXI_ARCACHE = m1_fabric_axi_arcache;
    assign DMEM_AXI_ARPROT  = m1_fabric_axi_arprot;
    assign DMEM_AXI_ARQOS   = m1_fabric_axi_arqos;
    assign DMEM_AXI_ARVALID = m1_dmem_ar_grant;

    assign DM_AXI_ARADDR    = m1_fabric_axi_araddr;
    assign DM_AXI_ARID      = m1_fabric_axi_arid;
    assign DM_AXI_ARLEN     = m1_fabric_axi_arlen;
    assign DM_AXI_ARSIZE    = m1_fabric_axi_arsize;
    assign DM_AXI_ARBURST   = m1_fabric_axi_arburst;
    assign DM_AXI_ARLOCK    = m1_fabric_axi_arlock;
    assign DM_AXI_ARCACHE   = m1_fabric_axi_arcache;
    assign DM_AXI_ARPROT    = m1_fabric_axi_arprot;
    assign DM_AXI_ARQOS     = m1_fabric_axi_arqos;
    assign DM_AXI_ARVALID   = m1_dm_ar_grant;

    assign OM0_AXI_ARADDR   = m1_fabric_axi_araddr;
    assign OM0_AXI_ARID     = m1_fabric_axi_arid;
    assign OM0_AXI_ARLEN    = m1_fabric_axi_arlen;
    assign OM0_AXI_ARSIZE   = m1_fabric_axi_arsize;
    assign OM0_AXI_ARBURST  = m1_fabric_axi_arburst;
    assign OM0_AXI_ARLOCK   = m1_fabric_axi_arlock;
    assign OM0_AXI_ARCACHE  = m1_fabric_axi_arcache;
    assign OM0_AXI_ARPROT   = m1_fabric_axi_arprot;
    assign OM0_AXI_ARQOS    = m1_fabric_axi_arqos;
    assign OM0_AXI_ARVALID  = m1_apb_ar_grant;

    assign OM1_AXI_ARADDR   = m1_fabric_axi_araddr;
    assign OM1_AXI_ARID     = m1_fabric_axi_arid;
    assign OM1_AXI_ARLEN    = m1_fabric_axi_arlen;
    assign OM1_AXI_ARSIZE   = m1_fabric_axi_arsize;
    assign OM1_AXI_ARBURST  = m1_fabric_axi_arburst;
    assign OM1_AXI_ARLOCK   = m1_fabric_axi_arlock;
    assign OM1_AXI_ARCACHE  = m1_fabric_axi_arcache;
    assign OM1_AXI_ARPROT   = m1_fabric_axi_arprot;
    assign OM1_AXI_ARQOS    = m1_fabric_axi_arqos;
    assign OM1_AXI_ARVALID  = m1_clint_ar_grant;

    assign OM2_AXI_ARADDR   = m1_fabric_axi_araddr;
    assign OM2_AXI_ARID     = m1_fabric_axi_arid;
    assign OM2_AXI_ARLEN    = m1_fabric_axi_arlen;
    assign OM2_AXI_ARSIZE   = m1_fabric_axi_arsize;
    assign OM2_AXI_ARBURST  = m1_fabric_axi_arburst;
    assign OM2_AXI_ARLOCK   = m1_fabric_axi_arlock;
    assign OM2_AXI_ARCACHE  = m1_fabric_axi_arcache;
    assign OM2_AXI_ARPROT   = m1_fabric_axi_arprot;
    assign OM2_AXI_ARQOS    = m1_fabric_axi_arqos;
    assign OM2_AXI_ARVALID  = m1_plic_ar_grant;

    assign m0_fabric_axi_arready = is_m0_imem_r ? (IMEM_AXI_ARREADY && m0_imem_ar_grant) : 1'b0;
    assign m1_fabric_axi_arready = (m1_imem_ar_grant  && IMEM_AXI_ARREADY) ||
                            (m1_dmem_ar_grant  && DMEM_AXI_ARREADY) ||
                            (m1_dm_ar_grant    && DM_AXI_ARREADY)   ||
                            (m1_apb_ar_grant   && OM0_AXI_ARREADY)  ||
                            (m1_clint_ar_grant && OM1_AXI_ARREADY)  ||
                            (m1_plic_ar_grant  && OM2_AXI_ARREADY);

    // 读响应通道从当前选中的从端返回数据，M0 优先读取本地 FIFO，再读取 IMEM 的直接响应
    // 三个数据源按同一层优先级选择：先选 M0 FIFO，再选 IMEM FIFO，最后选 IMEM 原始响应
    // 该选择逻辑不改变状态机或 AXI 握手行为
    // 每个 RDATA 位只经过一个 LUT6，避免依次经过 pdram 响应选择器和本互连选择器
    assign m0_fabric_axi_rdata  = !m0_rdata_empty ?
                              m0_rdata_rdata[m0_rdata_rd_ptr] :
                           IMEM_AXI_RDATA_FIFO_NONEMPTY ?
                              IMEM_AXI_RDATA_FIFO_HEAD :
                              IMEM_AXI_RDATA_RAW;
    assign m0_fabric_axi_rresp  = !m0_rdata_empty ? m0_rdata_rresp[m0_rdata_rd_ptr] : IMEM_AXI_RRESP;
    assign m0_fabric_axi_rvalid = !m0_rdata_empty || (IMEM_AXI_RVALID && m0_select_imem_r);

    assign IMEM_AXI_RREADY = m0_imem_rready || m1_imem_rready;
    assign DMEM_AXI_RREADY = m1_dmem_rready;
    assign DM_AXI_RREADY   = m1_dm_rready;
    assign OM0_AXI_RREADY  = m1_apb_rready;
    assign OM1_AXI_RREADY  = m1_clint_rready;
    assign OM2_AXI_RREADY  = m1_plic_rready;

    assign m1_fabric_axi_rdata = m1_select_dmem_r  ? DMEM_AXI_RDATA :
                          m1_select_imem_r  ? IMEM_AXI_RDATA :
                          m1_select_dm_r    ? DM_AXI_RDATA :
                          m1_select_apb_r   ? OM0_AXI_RDATA :
                          m1_select_clint_r ? OM1_AXI_RDATA :
                          m1_select_plic_r  ? OM2_AXI_RDATA : '0;

    assign m1_fabric_axi_rresp = m1_select_dmem_r  ? DMEM_AXI_RRESP :
                          m1_select_imem_r  ? IMEM_AXI_RRESP :
                          m1_select_dm_r    ? DM_AXI_RRESP :
                          m1_select_apb_r   ? OM0_AXI_RRESP :
                          m1_select_clint_r ? OM1_AXI_RRESP :
                          m1_select_plic_r  ? OM2_AXI_RRESP : 2'b00;

    assign m1_fabric_axi_rvalid = m1_select_dmem_r  ? DMEM_AXI_RVALID :
                           m1_select_imem_r  ? IMEM_AXI_RVALID :
                           m1_select_dm_r    ? DM_AXI_RVALID :
                           m1_select_apb_r   ? OM0_AXI_RVALID :
                           m1_select_clint_r ? OM1_AXI_RVALID :
                           m1_select_plic_r  ? OM2_AXI_RVALID : 1'b0;

    // 写地址通道把 M1 的 AW 字段广播到从端，仅由目标从端的 AWVALID 接收请求
    assign IMEM_AXI_AWADDR  = m1_fabric_axi_awaddr;
    assign IMEM_AXI_AWID    = m1_fabric_axi_awid;
    assign IMEM_AXI_AWLEN   = m1_fabric_axi_awlen;
    assign IMEM_AXI_AWSIZE  = m1_fabric_axi_awsize;
    assign IMEM_AXI_AWBURST = m1_fabric_axi_awburst;
    assign IMEM_AXI_AWLOCK  = m1_fabric_axi_awlock;
    assign IMEM_AXI_AWCACHE = m1_fabric_axi_awcache;
    assign IMEM_AXI_AWPROT  = m1_fabric_axi_awprot;
    assign IMEM_AXI_AWQOS   = m1_fabric_axi_awqos;
    assign IMEM_AXI_AWVALID = m1_imem_aw_grant;

    assign DMEM_AXI_AWADDR  = m1_fabric_axi_awaddr;
    assign DMEM_AXI_AWID    = m1_fabric_axi_awid;
    assign DMEM_AXI_AWLEN   = m1_fabric_axi_awlen;
    assign DMEM_AXI_AWSIZE  = m1_fabric_axi_awsize;
    assign DMEM_AXI_AWBURST = m1_fabric_axi_awburst;
    assign DMEM_AXI_AWLOCK  = m1_fabric_axi_awlock;
    assign DMEM_AXI_AWCACHE = m1_fabric_axi_awcache;
    assign DMEM_AXI_AWPROT  = m1_fabric_axi_awprot;
    assign DMEM_AXI_AWQOS   = m1_fabric_axi_awqos;
    assign DMEM_AXI_AWVALID = m1_dmem_aw_grant;

    assign DM_AXI_AWADDR    = m1_fabric_axi_awaddr;
    assign DM_AXI_AWID      = m1_fabric_axi_awid;
    assign DM_AXI_AWLEN     = m1_fabric_axi_awlen;
    assign DM_AXI_AWSIZE    = m1_fabric_axi_awsize;
    assign DM_AXI_AWBURST   = m1_fabric_axi_awburst;
    assign DM_AXI_AWLOCK    = m1_fabric_axi_awlock;
    assign DM_AXI_AWCACHE   = m1_fabric_axi_awcache;
    assign DM_AXI_AWPROT    = m1_fabric_axi_awprot;
    assign DM_AXI_AWQOS     = m1_fabric_axi_awqos;
    assign DM_AXI_AWVALID   = m1_dm_aw_grant;

    assign OM0_AXI_AWADDR   = m1_fabric_axi_awaddr;
    assign OM0_AXI_AWID     = m1_fabric_axi_awid;
    assign OM0_AXI_AWLEN    = m1_fabric_axi_awlen;
    assign OM0_AXI_AWSIZE   = m1_fabric_axi_awsize;
    assign OM0_AXI_AWBURST  = m1_fabric_axi_awburst;
    assign OM0_AXI_AWLOCK   = m1_fabric_axi_awlock;
    assign OM0_AXI_AWCACHE  = m1_fabric_axi_awcache;
    assign OM0_AXI_AWPROT   = m1_fabric_axi_awprot;
    assign OM0_AXI_AWQOS    = m1_fabric_axi_awqos;
    assign OM0_AXI_AWVALID  = m1_apb_aw_grant;

    assign OM1_AXI_AWADDR   = m1_fabric_axi_awaddr;
    assign OM1_AXI_AWID     = m1_fabric_axi_awid;
    assign OM1_AXI_AWLEN    = m1_fabric_axi_awlen;
    assign OM1_AXI_AWSIZE   = m1_fabric_axi_awsize;
    assign OM1_AXI_AWBURST  = m1_fabric_axi_awburst;
    assign OM1_AXI_AWLOCK   = m1_fabric_axi_awlock;
    assign OM1_AXI_AWCACHE  = m1_fabric_axi_awcache;
    assign OM1_AXI_AWPROT   = m1_fabric_axi_awprot;
    assign OM1_AXI_AWQOS    = m1_fabric_axi_awqos;
    assign OM1_AXI_AWVALID  = m1_clint_aw_grant;

    assign OM2_AXI_AWADDR   = m1_fabric_axi_awaddr;
    assign OM2_AXI_AWID     = m1_fabric_axi_awid;
    assign OM2_AXI_AWLEN    = m1_fabric_axi_awlen;
    assign OM2_AXI_AWSIZE   = m1_fabric_axi_awsize;
    assign OM2_AXI_AWBURST  = m1_fabric_axi_awburst;
    assign OM2_AXI_AWLOCK   = m1_fabric_axi_awlock;
    assign OM2_AXI_AWCACHE  = m1_fabric_axi_awcache;
    assign OM2_AXI_AWPROT   = m1_fabric_axi_awprot;
    assign OM2_AXI_AWQOS    = m1_fabric_axi_awqos;
    assign OM2_AXI_AWVALID  = m1_plic_aw_grant;

    assign m1_fabric_axi_awready = (m1_imem_aw_grant  && IMEM_AXI_AWREADY) ||
                            (m1_dmem_aw_grant  && DMEM_AXI_AWREADY) ||
                            (m1_dm_aw_grant    && DM_AXI_AWREADY)   ||
                            (m1_apb_aw_grant   && OM0_AXI_AWREADY)  ||
                            (m1_clint_aw_grant && OM1_AXI_AWREADY)  ||
                            (m1_plic_aw_grant  && OM2_AXI_AWREADY);

    // 写数据通道使用已保存的写目标，将 M1 的 W 字段只发送到对应从端
    assign IMEM_AXI_WDATA  = m1_fabric_axi_wdata;
    assign IMEM_AXI_WSTRB  = m1_fabric_axi_wstrb;
    assign IMEM_AXI_WLAST  = m1_fabric_axi_wlast;
    assign IMEM_AXI_WVALID = m1_fabric_axi_wvalid && m1_select_imem_w;

    assign DMEM_AXI_WDATA  = m1_fabric_axi_wdata;
    assign DMEM_AXI_WSTRB  = m1_fabric_axi_wstrb;
    assign DMEM_AXI_WLAST  = m1_fabric_axi_wlast;
    assign DMEM_AXI_WVALID = m1_fabric_axi_wvalid && m1_select_dmem_w;

    assign DM_AXI_WDATA    = m1_fabric_axi_wdata;
    assign DM_AXI_WSTRB    = m1_fabric_axi_wstrb;
    assign DM_AXI_WLAST    = m1_fabric_axi_wlast;
    assign DM_AXI_WVALID   = m1_fabric_axi_wvalid && m1_select_dm_w;

    assign OM0_AXI_WDATA   = m1_fabric_axi_wdata;
    assign OM0_AXI_WSTRB   = m1_fabric_axi_wstrb;
    assign OM0_AXI_WLAST   = m1_fabric_axi_wlast;
    assign OM0_AXI_WVALID  = m1_fabric_axi_wvalid && m1_select_apb_w;

    assign OM1_AXI_WDATA   = m1_fabric_axi_wdata;
    assign OM1_AXI_WSTRB   = m1_fabric_axi_wstrb;
    assign OM1_AXI_WLAST   = m1_fabric_axi_wlast;
    assign OM1_AXI_WVALID  = m1_fabric_axi_wvalid && m1_select_clint_w;

    assign OM2_AXI_WDATA   = m1_fabric_axi_wdata;
    assign OM2_AXI_WSTRB   = m1_fabric_axi_wstrb;
    assign OM2_AXI_WLAST   = m1_fabric_axi_wlast;
    assign OM2_AXI_WVALID  = m1_fabric_axi_wvalid && m1_select_plic_w;

    assign m1_fabric_axi_wready = (m1_select_imem_w  && IMEM_AXI_WREADY) ||
                           (m1_select_dmem_w  && DMEM_AXI_WREADY) ||
                           (m1_select_dm_w    && DM_AXI_WREADY)   ||
                           (m1_select_apb_w   && OM0_AXI_WREADY)  ||
                           (m1_select_clint_w && OM1_AXI_WREADY)  ||
                           (m1_select_plic_w  && OM2_AXI_WREADY);

    // 写响应通道只允许当前写目标与 M1 进行 B 通道握手，并把该从端的响应码返回 M1
    assign IMEM_AXI_BREADY = m1_fabric_axi_bready && m1_select_imem_b;
    assign DMEM_AXI_BREADY = m1_fabric_axi_bready && m1_select_dmem_b;
    assign DM_AXI_BREADY   = m1_fabric_axi_bready && m1_select_dm_b;
    assign OM0_AXI_BREADY  = m1_fabric_axi_bready && m1_select_apb_b;
    assign OM1_AXI_BREADY  = m1_fabric_axi_bready && m1_select_clint_b;
    assign OM2_AXI_BREADY  = m1_fabric_axi_bready && m1_select_plic_b;

    assign m1_fabric_axi_bresp = m1_select_imem_b  ? IMEM_AXI_BRESP :
                          m1_select_dmem_b  ? DMEM_AXI_BRESP :
                          m1_select_dm_b    ? DM_AXI_BRESP :
                          m1_select_apb_b   ? OM0_AXI_BRESP :
                          m1_select_clint_b ? OM1_AXI_BRESP :
                          m1_select_plic_b  ? OM2_AXI_BRESP : 2'b00;

    assign m1_fabric_axi_bvalid = m1_select_imem_b  ? IMEM_AXI_BVALID :
                           m1_select_dmem_b  ? DMEM_AXI_BVALID :
                           m1_select_dm_b    ? DM_AXI_BVALID :
                           m1_select_apb_b   ? OM0_AXI_BVALID :
                           m1_select_clint_b ? OM1_AXI_BVALID :
                           m1_select_plic_b  ? OM2_AXI_BVALID : 1'b0;

    // IDs and RLAST always originate at the native target response; they are
    // never reconstructed from the current address channel.  The cache and
    // ping-pong wrappers then transport them together with the response.
    assign m0_fabric_axi_rid   = !m0_rdata_empty ? m0_rdata_rid[m0_rdata_rd_ptr] : IMEM_AXI_RID;
    assign m0_fabric_axi_rlast = !m0_rdata_empty ? m0_rdata_rlast[m0_rdata_rd_ptr] : IMEM_AXI_RLAST;
    assign m1_fabric_axi_bid   = m1_select_imem_b  ? IMEM_AXI_BID :
                          m1_select_dmem_b  ? DMEM_AXI_BID :
                          m1_select_dm_b    ? DM_AXI_BID :
                          m1_select_apb_b   ? OM0_AXI_BID :
                          m1_select_clint_b ? OM1_AXI_BID :
                          m1_select_plic_b  ? OM2_AXI_BID : '0;
    assign m1_fabric_axi_rid   = m1_select_dmem_r  ? DMEM_AXI_RID :
                          m1_select_imem_r  ? IMEM_AXI_RID :
                          m1_select_dm_r    ? DM_AXI_RID :
                          m1_select_apb_r   ? OM0_AXI_RID :
                          m1_select_clint_r ? OM1_AXI_RID :
                          m1_select_plic_r  ? OM2_AXI_RID : '0;
    assign m1_fabric_axi_rlast = m1_select_dmem_r  ? DMEM_AXI_RLAST :
                          m1_select_imem_r  ? IMEM_AXI_RLAST :
                          m1_select_dm_r    ? DM_AXI_RLAST :
                          m1_select_apb_r   ? OM0_AXI_RLAST :
                          m1_select_clint_r ? OM1_AXI_RLAST :
                          m1_select_plic_r  ? OM2_AXI_RLAST : 1'b0;

endmodule
