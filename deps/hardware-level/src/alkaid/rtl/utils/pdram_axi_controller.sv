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

// 面向片上伪双口 RAM 的 AXI-Lite 控制器
//
// 写地址进入小型 FIFO，写数据到达时驱动 RAM 并生成 B 响应；读地址可以连续接收
// 响应 FIFO 用来吸收主端 RREADY 背压，REGISTER_RDATA 可以在 RAM 输出后增加一拍数据寄存器
// 该寄存器专门用于 RAM 到互连的数据路径较长的配置，默认直读保持单拍延迟和最小面积
module pdram_axi_controller #(
    parameter ADDR_WIDTH = 16,  // 地址宽度参数
    parameter DATA_WIDTH = 32,  // 数据宽度参数

    // AXI-Lite接口参数
    parameter integer C_S_AXI_DATA_WIDTH = 32,  // AXI数据宽度
    parameter integer C_S_AXI_ADDR_WIDTH = 16,  // AXI地址宽度
    parameter bit REGISTER_RDATA = 1'b0
) (
    // S_AXI_ACLK 驱动本控制器的全部状态寄存器；S_AXI_ARESETN 为低时清空未完成事务
    input wire S_AXI_ACLK,
    input wire S_AXI_ARESETN,

    // S_AXI_AW* 接收写地址，并在地址握手后将地址保存到写地址 FIFO
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [                   2:0] S_AXI_AWPROT,
    input  wire                          S_AXI_AWVALID,
    output wire                          S_AXI_AWREADY,

    // S_AXI_W* 接收写数据和字节写使能；该通道可与写地址通道在不同周期握手
    input  wire [    C_S_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                              S_AXI_WVALID,
    output wire                              S_AXI_WREADY,

    // S_AXI_B* 向主端返回已完成写操作的响应码，并遵循 valid/ready 握手规则
    output wire [1:0] S_AXI_BRESP,
    output wire       S_AXI_BVALID,
    input  wire       S_AXI_BREADY,

    // S_AXI_AR* 接收读地址；读地址握手后启动一次 RAM 读取并记录未完成读请求
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                   2:0] S_AXI_ARPROT,
    input  wire                          S_AXI_ARVALID,
    output wire                          S_AXI_ARREADY,

    // S_AXI_R* 按读地址接收顺序返回 RAM 数据；主端背压时，响应 FIFO 保存已返回的数据
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                   1:0] S_AXI_RRESP,
    output wire                          S_AXI_RVALID,
    input  wire                          S_AXI_RREADY,

    // 内部读数据辅助输出直接给出响应 FIFO 队首和 RAM 直读两类数据源，不改变 valid/ready 协议
    // 上级互连可以将两级优先选择合并到一个 LUT 层内
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA_RAW,
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA_FIFO_HEAD,
    output wire                          S_AXI_RDATA_FIFO_NONEMPTY,

    // ram_* 端口连接片上伪双口 RAM；写端使用字节写掩码，读端提供当前 AR 地址的数据
    output wire [ADDR_WIDTH-1:0] ram_waddr,
    output wire [ADDR_WIDTH-1:0] ram_raddr,
    output wire [DATA_WIDTH-1:0] ram_wdata,
    output wire [(DATA_WIDTH/8)-1:0] ram_we_mask,
    output wire                  ram_we,
    input  wire [DATA_WIDTH-1:0] ram_rdata
);

    // 深度为四的 FIFO 吸收短暂的 AXI 背压，同时将指针和计数器保持为较小的面积开销
    localparam integer FIFO_DEPTH = 4;
    localparam integer PTR_WIDTH = $clog2(FIFO_DEPTH);

    wire ar_fire;

    reg read_pipe_valid_q;
    wire response_pipe_valid;
    wire [C_S_AXI_DATA_WIDTH-1:0] response_pipe_data;
    reg [PTR_WIDTH:0] read_outstanding_count;
    reg [PTR_WIDTH-1:0] rdata_fifo_rd_ptr;
    reg [PTR_WIDTH-1:0] rdata_fifo_wr_ptr;
    reg [PTR_WIDTH:0] rdata_fifo_count;
    reg [C_S_AXI_DATA_WIDTH-1:0] rdata_fifo[0:FIFO_DEPTH-1];
    wire [1:0] rdata_fifo_op;
    wire rdata_fifo_empty;
    wire read_outstanding_full;
    wire read_response_valid;
    wire read_response_fire;
    wire rdata_fifo_pop;
    wire pipe_response_push;

    // 读数据寄存器仅在参数启用时生成，基础模式不承担额外 FF 与一拍延迟
    generate
        if (REGISTER_RDATA) begin : gen_registered_read_response
            reg response_valid_q;
            reg [C_S_AXI_DATA_WIDTH-1:0] response_data_q;

            // 有效位延后一拍与寄存器化数据配对，固定 RAM 输出采样时刻
            always @(posedge S_AXI_ACLK) begin
                if (!S_AXI_ARESETN) begin
                    response_valid_q <= 1'b0;
                end else begin
                    response_valid_q <= read_pipe_valid_q;
                end
            end

    // 数据只在 response_valid_q 有效时被使用，因此数据寄存器可以自由运行
    // 复位和使能控制不进入 BRAM 到响应端的数据路径
            always @(posedge S_AXI_ACLK) begin
                response_data_q <= ram_rdata;
            end

            assign response_pipe_valid = response_valid_q;
            assign response_pipe_data = response_data_q;
        end else begin : gen_direct_read_response
            assign response_pipe_valid = read_pipe_valid_q;
            assign response_pipe_data = ram_rdata;
        end
    endgenerate

    // wfifo_* 保存已经握手的 AW 地址，使 RAM 写入可等待稍后到达的 W 数据，
    // 从而不假设 AXI-Lite 的地址和数据必须在同一周期出现
    reg [PTR_WIDTH-1:0] wfifo_rd_ptr;
    reg [PTR_WIDTH-1:0] wfifo_wr_ptr;
    reg [PTR_WIDTH:0] wr_fifo_count;
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_fifo_addr[0:FIFO_DEPTH-1];
    wire [1:0] wr_fifo_op;
    localparam [PTR_WIDTH:0] FIFO_FULL_COUNT = (PTR_WIDTH+1)'(FIFO_DEPTH - 1);
    wire wfifo_full = (wr_fifo_count == FIFO_FULL_COUNT);

    // bfifo_* 在主端暂不接收 B 响应时保存已完成写操作的返回码，避免阻塞后续写数据
    reg [PTR_WIDTH-1:0] bfifo_rd_ptr;
    reg [PTR_WIDTH-1:0] bfifo_wr_ptr;
    reg [PTR_WIDTH:0] bfifo_count;
    reg [1:0] bfifo_resp[0:FIFO_DEPTH-1];
    reg [FIFO_DEPTH-1:0] bfifo_valid;

    wire bfifo_full = (bfifo_count == FIFO_FULL_COUNT);

    wire bvalid;
    wire [1:0] bvalid_resp;

    // wr_fifo_op 以 {地址入队, 地址出队} 编码；前者由 AW 握手触发，后者由 W 握手触发
    assign wr_fifo_op = {
        S_AXI_AWVALID && S_AXI_AWREADY,  // AW 握手完成时，将写地址加入 wfifo_*
        S_AXI_WVALID && S_AXI_WREADY     // W 握手完成时，消费最早保存的写地址
    };

    assign ar_fire = S_AXI_ARVALID && S_AXI_ARREADY;

    // bfifo_op 以 {响应入队, 响应出队} 编码；入队保存新写响应，出队表示主端已接收响应
    wire [1:0] bfifo_op;
    assign bfifo_op = {
        bvalid && (!S_AXI_BREADY || (bfifo_count > 0)),  // 新响应不能直通 B 通道时保存到 FIFO
        S_AXI_BREADY && S_AXI_BVALID  // B 握手完成时，从 FIFO 释放最早响应
    };

    assign rdata_fifo_empty = (rdata_fifo_count == {PTR_WIDTH+1{1'b0}});
    assign read_outstanding_full = (read_outstanding_count == FIFO_DEPTH[PTR_WIDTH:0]);
    assign read_response_valid = !rdata_fifo_empty || response_pipe_valid;
    assign read_response_fire = read_response_valid && S_AXI_RREADY;
    assign rdata_fifo_pop = !rdata_fifo_empty && S_AXI_RREADY;
    assign pipe_response_push = response_pipe_valid && (!rdata_fifo_empty || !S_AXI_RREADY);
    assign rdata_fifo_op = {pipe_response_push, rdata_fifo_pop};

    // 读未完成计数限制 AR 准入；返回 FIFO 保证多个读响应按请求顺序输出
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            read_pipe_valid_q <= 1'b0;
            read_outstanding_count <= {PTR_WIDTH+1{1'b0}};
            rdata_fifo_rd_ptr <= {PTR_WIDTH{1'b0}};
            rdata_fifo_wr_ptr <= {PTR_WIDTH{1'b0}};
            rdata_fifo_count <= {PTR_WIDTH+1{1'b0}};
        end else begin
            read_pipe_valid_q <= ar_fire;

            case ({ar_fire, read_response_fire})
                2'b10: read_outstanding_count <= read_outstanding_count + {{PTR_WIDTH{1'b0}}, 1'b1};
                2'b01: read_outstanding_count <= read_outstanding_count - {{PTR_WIDTH{1'b0}}, 1'b1};
                default: read_outstanding_count <= read_outstanding_count;
            endcase

            case (rdata_fifo_op)
                2'b10: begin
                    rdata_fifo[rdata_fifo_wr_ptr] <= response_pipe_data;
                    rdata_fifo_wr_ptr <= rdata_fifo_wr_ptr + 1'b1;
                    rdata_fifo_count <= rdata_fifo_count + {{PTR_WIDTH{1'b0}}, 1'b1};
                end
                2'b01: begin
                    rdata_fifo_rd_ptr <= rdata_fifo_rd_ptr + 1'b1;
                    rdata_fifo_count <= rdata_fifo_count - {{PTR_WIDTH{1'b0}}, 1'b1};
                end
                2'b11: begin
                    rdata_fifo[rdata_fifo_wr_ptr] <= response_pipe_data;
                    rdata_fifo_wr_ptr <= rdata_fifo_wr_ptr + 1'b1;
                    rdata_fifo_rd_ptr <= rdata_fifo_rd_ptr + 1'b1;
                end
                default: begin
                end
            endcase
        end
    end

    assign S_AXI_RVALID = read_response_valid;
    assign S_AXI_RRESP = 2'b00;
    assign S_AXI_RDATA = !rdata_fifo_empty ? rdata_fifo[rdata_fifo_rd_ptr] : response_pipe_data;
    assign S_AXI_RDATA_RAW = response_pipe_data;
    assign S_AXI_RDATA_FIFO_HEAD = rdata_fifo[rdata_fifo_rd_ptr];
    assign S_AXI_RDATA_FIFO_NONEMPTY = !rdata_fifo_empty;
    assign S_AXI_ARREADY = !read_outstanding_full || read_response_fire;

    // S_AXI_AWREADY 仅在写地址 FIFO 与响应 FIFO 均有空间时置位，允许多笔写地址排队，
    // 同时保证稍后产生的 B 响应仍有保存位置
    assign S_AXI_AWREADY = !(wfifo_full || bfifo_full);

    // W 通道只在已有 AW 地址或本拍 AW 握手时接收数据，避免独立缓冲使 W 早于 AW 到达时写入错误地址
    assign S_AXI_WREADY = (wr_fifo_count > 0) ||
                          (S_AXI_AWVALID && S_AXI_AWREADY);

    // 此时序块维护 wfifo_* 指针、地址存储和计数；AW 进入队列后等待 W，
    // 因而支持 AXI-Lite 地址与数据分拍出现
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            wfifo_rd_ptr  <= 0;
            wfifo_wr_ptr  <= 0;
            wr_fifo_count <= 0;
        end else begin
            // 根据 wr_fifo_op 同步更新写地址 FIFO，避免组合读写产生额外控制逻辑
            case (wr_fifo_op)
                2'b10: begin  // 仅发生 AW 握手，保存新写地址
                    wr_fifo_addr[wfifo_wr_ptr] <= S_AXI_AWADDR;  // 将 AW 地址写入当前尾部位置
                    wfifo_wr_ptr               <= wfifo_wr_ptr + 1'd1;  // 尾指针循环前进一个条目
                    wr_fifo_count              <= wr_fifo_count + 1'd1;
                end
                2'b01: begin  // 仅发生 W 握手，消费最早写地址
                    if (wr_fifo_count > 0) begin
                        // 写地址 FIFO 非空时才移动头指针，避免空队列下错误减少计数
                        wfifo_rd_ptr  <= wfifo_rd_ptr + 1'd1;  // 头指针循环前进一个条目
                        wr_fifo_count <= wr_fifo_count - 1'd1;
                    end
                end
                2'b11: begin  // AW 与 W 同拍握手，替换一个队列条目
                    wr_fifo_addr[wfifo_wr_ptr] <= S_AXI_AWADDR;  // 将新 AW 地址写入当前尾部位置
                    wfifo_wr_ptr               <= wfifo_wr_ptr + 1'd1;
                    wfifo_rd_ptr               <= wfifo_rd_ptr + 1'd1;
                    // 同拍入队和出队数量相同，因此 wr_fifo_count 不变
                end
                default: begin  // AW 与 W 均未握手，保持写地址 FIFO 状态
                end
            endcase
        end
    end

    assign bvalid      = (S_AXI_WVALID && S_AXI_WREADY);
    assign bvalid_resp = 2'b00;

    // 此时序块依据 bfifo_op 维护 bfifo_* 指针、有效位和响应码
    // B 通道同拍消费一个响应并接收新响应时，可以直接替换队列条目，避免连续写操作出现空闲周期
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            bfifo_rd_ptr <= 0;
            bfifo_wr_ptr <= 0;
            bfifo_count  <= 0;
        end else begin
            case (bfifo_op)
                2'b10: begin  // 新写响应进入 FIFO，主端尚未同时取走响应
                    bfifo_resp[bfifo_wr_ptr]  <= bvalid_resp;
                    bfifo_valid[bfifo_wr_ptr] <= 1'b1;
                    bfifo_wr_ptr              <= bfifo_wr_ptr + 1'd1;
                    bfifo_count               <= bfifo_count + 1'd1;
                end
                2'b01: begin  // 主端仅取走最早的已保存写响应
                    if (bfifo_count > 0) begin
                        // 响应 FIFO 非空时才释放头部条目，避免空队列下错误减少计数
                        bfifo_valid[bfifo_rd_ptr] <= 1'b0;
                        bfifo_rd_ptr              <= bfifo_rd_ptr + 1'd1;
                        bfifo_count               <= bfifo_count - 1'd1;
                    end
                end
                2'b11: begin  // 主端取走旧响应，同时将新写响应保存到 FIFO
                    bfifo_resp[bfifo_wr_ptr]  <= bvalid_resp;
                    bfifo_valid[bfifo_wr_ptr] <= 1'b1;
                    bfifo_wr_ptr              <= bfifo_wr_ptr + 1'd1;
                    bfifo_valid[bfifo_rd_ptr] <= 1'b0;
                    bfifo_rd_ptr              <= bfifo_rd_ptr + 1'd1;
                    // 同拍入队和出队数量相同，因此 bfifo_count 不变
                end
                default: begin  // 没有新的写响应且主端未握手，保持响应 FIFO 状态
                end
            endcase
        end
    end

    // S_AXI_B* 优先输出 bfifo_* 头部的历史响应；FIFO 为空时，新写响应可以直接返回主端
    assign S_AXI_BVALID = (bfifo_count > 0) ? bfifo_valid[bfifo_rd_ptr] : bvalid;
    assign S_AXI_BRESP = (bfifo_count > 0) ? bfifo_resp[bfifo_rd_ptr] : bvalid_resp;

    // RAM 写端从 wfifo_* 选择最早保存的 AW 地址；FIFO 为空时使用当前 AW 地址，
    // 以维持地址和数据同拍到达时的原有写延迟
    assign ram_waddr = (wr_fifo_count > 0) ?
                       wr_fifo_addr[wfifo_rd_ptr][ADDR_WIDTH-1:0] :
                       S_AXI_AWADDR[ADDR_WIDTH-1:0];
    assign ram_wdata = S_AXI_WDATA;
    assign ram_we_mask = S_AXI_WSTRB;
    assign ram_we = (S_AXI_WVALID && S_AXI_WREADY) ? 1'b1 : 1'b0;

    // RAM 在 AR 握手的时钟沿采样当前地址，使未启用 REGISTER_RDATA 的配置维持单拍读延迟
    assign ram_raddr = S_AXI_ARADDR[ADDR_WIDTH-1:0];

endmodule
