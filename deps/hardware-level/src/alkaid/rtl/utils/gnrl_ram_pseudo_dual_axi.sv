/*
 The MIT License (MIT)

 Copyright © 2025 Yusen Wang @yusen.w@qq.com
 */

`timescale 1ns/1ps
`include "defines.svh"
`default_nettype none

// ============================================================================
// 模块名称：gnrl_ram_pseudo_dual_axi
// 功能说明：伪双端口 AXI4-Full RAM 顶层包装模块
//   1. 兼容历史接口并将全部 AXI4-Full 读写通道透传至原生从端控制器 gnrl_ram_axi
//   2. 保留历史观测输出端口（S_AXI_RDATA_RAW / FIFO_HEAD / FIFO_NONEMPTY）
// ============================================================================
module gnrl_ram_pseudo_dual_axi #(
    parameter integer ADDR_WIDTH         = 16,          // 存储体字节地址宽度
    parameter integer DATA_WIDTH         = 32,          // 存储体数据位宽
    parameter bit     INIT_MEM           = 1'b1,        // 是否初始化内存
    parameter         INIT_FILE          = "prog.mem",  // 初始化文件路径
    parameter integer C_S_AXI_ID_WIDTH   = 2,           // AXI4 事务 ID 位宽
    parameter integer C_S_AXI_DATA_WIDTH = 32,          // AXI4 数据位宽
    parameter integer C_S_AXI_ADDR_WIDTH = 16,          // AXI4 地址位宽
    parameter bit     REGISTER_RDATA     = 1'b0,        // 历史兼容参数（保留）
    parameter integer OUTSTANDING_DEPTH  = 4            // 未完成事务队列深度
) (
    input  wire                              S_AXI_ACLK,                 // AXI 时钟
    input  wire                              S_AXI_ARESETN,              // AXI 低有效复位

    // ---------------- AXI4-Full 写通道 ----------------
    input  wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_AWID,                 // 写地址 ID
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,               // 写起始字节地址
    input  wire [7:0]                        S_AXI_AWLEN,                // 写突发长度
    input  wire [2:0]                        S_AXI_AWSIZE,               // 写单拍字节数编码
    input  wire [1:0]                        S_AXI_AWBURST,              // 写突发类型
    input  wire                              S_AXI_AWLOCK,               // 写独占锁标志
    input  wire [3:0]                        S_AXI_AWCACHE,              // 写缓存属性
    input  wire [2:0]                        S_AXI_AWPROT,               // 写保护属性
    input  wire [3:0]                        S_AXI_AWQOS,                // 写服务质量
    input  wire                              S_AXI_AWVALID,              // 写地址有效
    output wire                              S_AXI_AWREADY,              // 写地址就绪
    input  wire [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,                // 写数据
    input  wire [C_S_AXI_DATA_WIDTH/8-1:0]   S_AXI_WSTRB,                // 写字节掩码
    input  wire                              S_AXI_WLAST,                // 写突发末拍标志
    input  wire                              S_AXI_WVALID,               // 写数据有效
    output wire                              S_AXI_WREADY,               // 写数据就绪
    output wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_BID,                  // 写响应 ID
    output wire [1:0]                        S_AXI_BRESP,                // 写响应状态
    output wire                              S_AXI_BVALID,               // 写响应有效
    input  wire                              S_AXI_BREADY,               // 写响应就绪

    // ---------------- AXI4-Full 读通道 ----------------
    input  wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_ARID,                 // 读地址 ID
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,               // 读起始字节地址
    input  wire [7:0]                        S_AXI_ARLEN,                // 读突发长度
    input  wire [2:0]                        S_AXI_ARSIZE,               // 读单拍字节数编码
    input  wire [1:0]                        S_AXI_ARBURST,              // 读突发类型
    input  wire                              S_AXI_ARLOCK,               // 读独占锁标志
    input  wire [3:0]                        S_AXI_ARCACHE,              // 读缓存属性
    input  wire [2:0]                        S_AXI_ARPROT,               // 读保护属性
    input  wire [3:0]                        S_AXI_ARQOS,                // 读服务质量
    input  wire                              S_AXI_ARVALID,              // 读地址有效
    output wire                              S_AXI_ARREADY,              // 读地址就绪
    output wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_RID,                  // 读数据 ID
    output wire [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,                // 读返回数据
    output wire [1:0]                        S_AXI_RRESP,                // 读响应状态
    output wire                              S_AXI_RLAST,                // 读突发末拍标志
    output wire                              S_AXI_RVALID,               // 读数据有效
    input  wire                              S_AXI_RREADY,               // 读数据就绪

    // ---------------- 历史兼容观测端口 ----------------
    output wire [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA_RAW,            // 原始读数据观测
    output wire [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA_FIFO_HEAD,      // 读 FIFO 队首观测
    output wire                              S_AXI_RDATA_FIFO_NONEMPTY   // 读 FIFO 非空观测
);

    // ========================================================================
    // 1. 内部信号声明与兼容参数吸收
    // ========================================================================
    logic unused_register_rdata;

    assign unused_register_rdata = REGISTER_RDATA;

    // ========================================================================
    // 2. 原生 AXI4-Full RAM 控制器例化（显式命名端口连接）
    // ========================================================================
    gnrl_ram_axi #(
        .ADDR_WIDTH         (ADDR_WIDTH),
        .DATA_WIDTH         (DATA_WIDTH),
        .INIT_MEM           (INIT_MEM),
        .INIT_FILE          (INIT_FILE),
        .C_S_AXI_ID_WIDTH   (C_S_AXI_ID_WIDTH),
        .C_S_AXI_DATA_WIDTH (C_S_AXI_DATA_WIDTH),
        .C_S_AXI_ADDR_WIDTH (C_S_AXI_ADDR_WIDTH),
        .OUTSTANDING_DEPTH  (OUTSTANDING_DEPTH)
    ) ram_inst (
        .S_AXI_ACLK    (S_AXI_ACLK),
        .S_AXI_ARESETN (S_AXI_ARESETN),
        .S_AXI_AWID    (S_AXI_AWID),
        .S_AXI_AWADDR  (S_AXI_AWADDR),
        .S_AXI_AWLEN   (S_AXI_AWLEN),
        .S_AXI_AWSIZE  (S_AXI_AWSIZE),
        .S_AXI_AWBURST (S_AXI_AWBURST),
        .S_AXI_AWLOCK  (S_AXI_AWLOCK),
        .S_AXI_AWCACHE (S_AXI_AWCACHE),
        .S_AXI_AWPROT  (S_AXI_AWPROT),
        .S_AXI_AWQOS   (S_AXI_AWQOS),
        .S_AXI_AWVALID (S_AXI_AWVALID),
        .S_AXI_AWREADY (S_AXI_AWREADY),
        .S_AXI_WDATA   (S_AXI_WDATA),
        .S_AXI_WSTRB   (S_AXI_WSTRB),
        .S_AXI_WLAST   (S_AXI_WLAST),
        .S_AXI_WVALID  (S_AXI_WVALID),
        .S_AXI_WREADY  (S_AXI_WREADY),
        .S_AXI_BID     (S_AXI_BID),
        .S_AXI_BRESP   (S_AXI_BRESP),
        .S_AXI_BVALID  (S_AXI_BVALID),
        .S_AXI_BREADY  (S_AXI_BREADY),
        .S_AXI_ARID    (S_AXI_ARID),
        .S_AXI_ARADDR  (S_AXI_ARADDR),
        .S_AXI_ARLEN   (S_AXI_ARLEN),
        .S_AXI_ARSIZE  (S_AXI_ARSIZE),
        .S_AXI_ARBURST (S_AXI_ARBURST),
        .S_AXI_ARLOCK  (S_AXI_ARLOCK),
        .S_AXI_ARCACHE (S_AXI_ARCACHE),
        .S_AXI_ARPROT  (S_AXI_ARPROT),
        .S_AXI_ARQOS   (S_AXI_ARQOS),
        .S_AXI_ARVALID (S_AXI_ARVALID),
        .S_AXI_ARREADY (S_AXI_ARREADY),
        .S_AXI_RID     (S_AXI_RID),
        .S_AXI_RDATA   (S_AXI_RDATA),
        .S_AXI_RRESP   (S_AXI_RRESP),
        .S_AXI_RLAST   (S_AXI_RLAST),
        .S_AXI_RVALID  (S_AXI_RVALID),
        .S_AXI_RREADY  (S_AXI_RREADY)
    );

    // ========================================================================
    // 3. 兼容观测端口驱动
    // ========================================================================
    assign S_AXI_RDATA_RAW           = S_AXI_RDATA;
    assign S_AXI_RDATA_FIFO_HEAD     = S_AXI_RDATA;
    assign S_AXI_RDATA_FIFO_NONEMPTY = S_AXI_RVALID;

endmodule

`default_nettype wire
