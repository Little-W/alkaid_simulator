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

// gnrl_ram_axi 将 AXI 突发读写请求转换为片上 RAM 访问，并保存各事务的 AXI ID
// 地址 FIFO 允许地址与数据分拍到达；读侧按突发类型推进地址后，再按原请求顺序返回数据
module gnrl_ram_axi #(
    parameter ADDR_WIDTH = 16,  // 地址宽度参数
    parameter DATA_WIDTH = 32,  // 数据宽度参数
    parameter INIT_MEM = 1,           // 是否初始化内存，1表示初始化，0表示不初始化
    parameter INIT_FILE = "prog.mem",  // 初始化文件路径

    // 以下参数定义 AXI ID、数据和地址位宽，避免模块内部固定总线尺寸
    parameter integer C_S_AXI_ID_WIDTH   = 4,   // AXI ID宽度
    parameter integer C_S_AXI_DATA_WIDTH = 32,  // AXI数据宽度
    parameter integer C_S_AXI_ADDR_WIDTH = 16   // AXI地址宽度
) (
    // S_AXI_ACLK 驱动事务状态；S_AXI_ARESETN 为低时清空地址 FIFO 和突发计数器
    input wire S_AXI_ACLK,
    input wire S_AXI_ARESETN,

    // S_AXI_AW* 接收写事务的 ID、起始地址和突发属性，并在握手后保存这些信息
    input  wire [  C_S_AXI_ID_WIDTH-1:0] S_AXI_AWID,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input  wire [                   7:0] S_AXI_AWLEN,
    input  wire [                   2:0] S_AXI_AWSIZE,
    input  wire [                   1:0] S_AXI_AWBURST,
    input  wire                          S_AXI_AWLOCK,
    input  wire [                   3:0] S_AXI_AWCACHE,
    input  wire [                   2:0] S_AXI_AWPROT,
    input  wire                          S_AXI_AWVALID,
    output wire                          S_AXI_AWREADY,

    // S_AXI_W* 按 AW 指定的突发属性接收写数据；WLAST 指示当前写突发的最后一个数据拍
    input  wire [    C_S_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                              S_AXI_WLAST,
    input  wire                              S_AXI_WVALID,
    output wire                              S_AXI_WREADY,

    // S_AXI_B* 在最后一个写数据拍被 RAM 接收后向主端返回写响应和原始事务 ID
    output wire [C_S_AXI_ID_WIDTH-1:0] S_AXI_BID,
    output wire [                 1:0] S_AXI_BRESP,
    output wire                        S_AXI_BVALID,
    input  wire                        S_AXI_BREADY,

    // S_AXI_AR* 接收读事务的 ID、起始地址和突发属性，并在握手后开始产生读数据拍
    input  wire [  C_S_AXI_ID_WIDTH-1:0] S_AXI_ARID,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                   7:0] S_AXI_ARLEN,
    input  wire [                   2:0] S_AXI_ARSIZE,
    input  wire [                   1:0] S_AXI_ARBURST,
    input  wire                          S_AXI_ARLOCK,
    input  wire [                   3:0] S_AXI_ARCACHE,
    input  wire [                   2:0] S_AXI_ARPROT,
    input  wire                          S_AXI_ARVALID,
    output wire                          S_AXI_ARREADY,

    // S_AXI_R* 按读事务的 ID 返回 RAM 数据；RLAST 指出当前读突发的最后一个数据拍
    output wire [  C_S_AXI_ID_WIDTH-1:0] S_AXI_RID,
    output wire [C_S_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                   1:0] S_AXI_RRESP,
    output wire                          S_AXI_RLAST,
    output wire                          S_AXI_RVALID,
    input  wire                          S_AXI_RREADY
);

    // ADDR_LSB 将字节地址转换为 RAM 字地址时需要忽略的低位数，由数据总线宽度决定
    localparam integer ADDR_LSB = (C_S_AXI_DATA_WIDTH / 32) + 1;
    
    // FIFO_DEPTH 为地址 FIFO 的条目数；PTR_WIDTH 只覆盖该深度所需的循环指针位数
    localparam integer FIFO_DEPTH = 4;
    localparam integer PTR_WIDTH = $clog2(FIFO_DEPTH);

    // rfifo_* 保存尚未完成的读地址和读事务 ID，以便 R 通道按请求顺序返回数据
    reg [PTR_WIDTH-1:0] rfifo_rd_ptr;
    reg [PTR_WIDTH-1:0] rfifo_wr_ptr;
    reg [PTR_WIDTH:0] fifo_count;
    reg [C_S_AXI_ADDR_WIDTH-1:0] fifo_addr[0:FIFO_DEPTH-1];
    reg [C_S_AXI_ID_WIDTH-1:0] fifo_id[0:FIFO_DEPTH-1];  // 每个读地址条目同时保存对应的 AXI ID
    wire [1:0] rd_fifo_op;

    // wfifo_* 保存尚未与 W 数据配对的写地址和写事务 ID，支持 AW 与 W 分拍到达
    reg [PTR_WIDTH-1:0] wfifo_rd_ptr;
    reg [PTR_WIDTH-1:0] wfifo_wr_ptr;
    reg [PTR_WIDTH:0] wr_fifo_count;
    reg [C_S_AXI_ADDR_WIDTH-1:0] wr_fifo_addr[0:FIFO_DEPTH-1];
    reg [C_S_AXI_ID_WIDTH-1:0] wr_fifo_id[0:FIFO_DEPTH-1]; // 每个写地址条目同时保存对应的 AXI ID
    wire [1:0] wr_fifo_op;

    // axi_ar* 寄存器保存当前读突发的属性和进度，用于驱动每个 R 数据拍的地址与 RLAST
    reg [C_S_AXI_ID_WIDTH-1:0] axi_arid_r;
    reg [7:0] axi_arlen;
    reg [7:0] axi_arlen_cntr;
    reg [1:0] axi_arburst;
    reg [C_S_AXI_ADDR_WIDTH-1:0] axi_araddr;
    reg axi_ar_flag;
    wire axi_rlast_signal;

    // axi_aw* 与 axi_w_flag 保存当前写突发的属性和进度，用于把连续 W 数据拍写入正确地址
    reg [C_S_AXI_ID_WIDTH-1:0] axi_awid_r;
    reg [C_S_AXI_ADDR_WIDTH-1:0] axi_awaddr;
    reg [C_S_AXI_ADDR_WIDTH-1:0] axi_awaddr_next;
    reg [7:0] axi_awlen;
    reg [7:0] axi_awlen_cntr;
    reg [1:0] axi_awburst;
    reg axi_aw_flag;
    reg axi_w_flag;
    reg wlast_received;

    // addr_increment 表示一个数据拍的字节跨度，所有 INCR 和 WRAP 地址计算均使用该值
    wire [C_S_AXI_ADDR_WIDTH-1:0] addr_increment;
    
    // ar_wrap_* 根据当前读突发长度计算 WRAP 回绕范围，并在地址达到范围末端时发出回绕条件
    wire [C_S_AXI_ADDR_WIDTH-1:0] ar_wrap_size;
    wire ar_wrap_en;

    // aw_wrap_* 根据当前写突发长度计算 WRAP 回绕范围，并在地址达到范围末端时发出回绕条件
    wire [C_S_AXI_ADDR_WIDTH-1:0] aw_wrap_size;
    wire aw_wrap_en;

    // 本 RAM 每拍传输一个完整数据字，因此地址增量固定为一个数据字的字节数
    assign addr_increment = (1 << ADDR_LSB);

    // 以下组合逻辑给出读 WRAP 突发的范围大小和当前地址是否需要回绕
    assign ar_wrap_size = ((axi_arlen + 1) * addr_increment);
    assign ar_wrap_en = ((axi_araddr & ar_wrap_size) == ar_wrap_size);

    // 以下组合逻辑给出写 WRAP 突发的范围大小和当前地址是否需要回绕
    assign aw_wrap_size = ((axi_awlen + 1) * addr_increment);
    assign aw_wrap_en = ((axi_awaddr_next & aw_wrap_size) == aw_wrap_size);

    // rd_fifo_op 以 {读地址入队, 读突发完成出队} 编码；AR 握手加入请求，最后一个 R 拍握手释放请求
    assign rd_fifo_op = {
        S_AXI_ARVALID && S_AXI_ARREADY,  // AR 握手时保存读地址和读 ID
        S_AXI_RVALID && S_AXI_RREADY && S_AXI_RLAST  // 最后一个 R 拍握手时释放读地址条目
    };

    // wr_fifo_op 以 {写地址入队, 写数据出队} 编码；写数据拍使用队首地址访问 RAM
    assign wr_fifo_op = {
        S_AXI_AWVALID && S_AXI_AWREADY,  // AW 握手时保存写地址和写 ID
        S_AXI_WVALID && S_AXI_WREADY     // W 握手时释放与该数据拍配对的队首写地址
    };

    // 此时序块维护读地址 FIFO；AR 握手加入读请求，最后一个 R 数据拍被主端接收时释放请求
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            rfifo_rd_ptr <= 0;
            rfifo_wr_ptr <= 0;
            fifo_count   <= 0;
        end else begin
            // 根据 rd_fifo_op 更新读地址 FIFO 的存储内容、头尾指针和已占用条目数
            case (rd_fifo_op)
                2'b10: begin  // 仅 AR 握手，将新的读事务加入 FIFO
                    fifo_addr[rfifo_wr_ptr] <= S_AXI_ARADDR;  // 保存读事务的起始地址
                    fifo_id[rfifo_wr_ptr] <= S_AXI_ARID;  // 保存读事务 ID，供 R 通道返回
                    rfifo_wr_ptr <= rfifo_wr_ptr + 1'd1;  // 写指针循环前进到下一个空条目
                    fifo_count <= fifo_count + 1'd1;
                end
                2'b01: begin  // 仅最后一个 R 拍握手，释放已完成读事务
                    rfifo_rd_ptr <= rfifo_rd_ptr + 1'd1;  // 读指针循环前进到下一读事务
                    fifo_count   <= fifo_count - 1'd1;
                end
                2'b11: begin  // 新读请求到达时，前一读突发恰好完成
                    fifo_addr[rfifo_wr_ptr] <= S_AXI_ARADDR;  // 将新读事务起始地址写入尾部
                    fifo_id[rfifo_wr_ptr] <= S_AXI_ARID;  // 将新读事务 ID 写入尾部
                    rfifo_wr_ptr <= rfifo_wr_ptr + 1'd1;
                    rfifo_rd_ptr <= rfifo_rd_ptr + 1'd1;
                    // 同拍入队和出队数量相同，因此 fifo_count 保持不变
                end
                default: begin  // 没有新的 AR 或完成的 RLAST，保持读地址 FIFO 状态
                end
            endcase

            // R 通道每成功发送一个数据拍时，更新 FIFO 头部地址以反映当前突发进度
            if (S_AXI_RVALID && S_AXI_RREADY) begin
                if (axi_arlen_cntr < axi_arlen) begin
                    // 将 FIFO 头部地址更新为当前读地址，供同一突发的下一数据拍继续使用
                    fifo_addr[rfifo_rd_ptr] <= axi_araddr;
                    // 同一突发的所有数据拍使用相同 ID，因此 fifo_id 不需要更新
                end
            end
        end
    end

    // 此时序块保存当前读突发的属性，并在每个 R 数据拍被接收后推进读地址和拍计数
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            axi_ar_flag    <= 1'b0;
            axi_arid_r     <= 'b0;
            axi_araddr     <= 'b0;
            axi_arlen      <= 8'b0;
            axi_arburst    <= 2'b0;
            axi_arlen_cntr <= 8'b0;
        end else begin
            // AR 握手时锁存读突发属性，后续 R 通道无需依赖可能变化的输入总线
            if (S_AXI_ARVALID && S_AXI_ARREADY) begin
                // 将读 ID、地址、长度和突发类型写入寄存器，用于后续 RAM 访问
                axi_ar_flag    <= 1'b1;
                axi_arid_r     <= S_AXI_ARID;
                axi_araddr     <= S_AXI_ARADDR + addr_increment;
                axi_arlen      <= S_AXI_ARLEN;
                axi_arburst    <= S_AXI_ARBURST;
                axi_arlen_cntr <= 8'b0;
            end

            // R 数据拍握手后推进读突发计数，并为下一拍计算 RAM 读地址
            if (S_AXI_RVALID && S_AXI_RREADY) begin
                if (axi_arlen_cntr < axi_arlen) begin
                    axi_arlen_cntr <= axi_arlen_cntr + 1;

                    // 根据 AXI 突发类型计算下一拍读地址，确保 FIXED、INCR 和 WRAP 行为正确
                    case (axi_arburst)
                        2'b00: begin  // FIXED 突发的各数据拍使用同一地址
                        end
                        2'b01: begin  // INCR 突发的下一拍地址增加一个数据字
                            axi_araddr[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] <= axi_araddr[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] + 1;
                            axi_araddr[ADDR_LSB-1:0] <= {ADDR_LSB{1'b0}};
                        end
                        2'b10: begin  // WRAP 突发到达范围末端时回到本次突发起始范围
                            if (ar_wrap_en) begin
                                axi_araddr <= (axi_araddr - ar_wrap_size);
                            end else begin
                                axi_araddr[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] <= axi_araddr[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] + 1;
                                axi_araddr[ADDR_LSB-1:0] <= {ADDR_LSB{1'b0}};
                            end
                        end
                        default: begin  // 保留突发类型按 INCR 方式推进地址，保持可预测访问行为
                            axi_araddr[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] <= axi_araddr[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] + 1;
                            axi_araddr[ADDR_LSB-1:0] <= {ADDR_LSB{1'b0}};
                        end
                    endcase

                end else begin
                    axi_ar_flag    <= 1'b0;
                    axi_arlen_cntr <= 8'b0;
                end
            end
        end
    end

    // axi_rlast_signal 在当前读拍的计数达到 ARLEN 时置位，标识读突发的最后一个数据拍
    assign axi_rlast_signal = (axi_arlen_cntr == axi_arlen) ? 1'b1 : 1'b0;

    // 读地址 FIFO 非空时，R 通道输出队首事务的 ID、RAM 数据和最后一拍指示
    assign S_AXI_RVALID = (fifo_count > 0);
    assign S_AXI_RID = fifo_id[rfifo_rd_ptr];  // 从 FIFO 队首取出当前读事务 ID
    assign S_AXI_RRESP = 2'b00;  // RAM 正常完成访问时返回 AXI OKAY 响应
    assign S_AXI_RLAST = axi_rlast_signal;

    // S_AXI_ARREADY 仅在读地址 FIFO 未满且上一读突发已到最后一拍时置位，
    // 从而避免两个突发同时更新 axi_ar* 进度寄存器
    assign S_AXI_ARREADY = (fifo_count < FIFO_DEPTH) && S_AXI_RLAST;

    // 此时序块维护写地址 FIFO；AW 握手加入地址，W 握手使用并释放最早的地址条目
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            wfifo_rd_ptr  <= 0;
            wfifo_wr_ptr  <= 0;
            wr_fifo_count <= 0;
        end else begin
            // 根据 wr_fifo_op 更新写地址 FIFO 的存储内容、头尾指针和已占用条目数
            case (wr_fifo_op)
                2'b10: begin  // 仅 AW 握手，将新的写事务加入 FIFO
                    wr_fifo_addr[wfifo_wr_ptr] <= S_AXI_AWADDR;  // 保存写事务的起始地址
                    wr_fifo_id[wfifo_wr_ptr] <= S_AXI_AWID;  // 保存写事务 ID，供 B 通道返回
                    wfifo_wr_ptr <= wfifo_wr_ptr + 1'd1;  // 写指针循环前进到下一个空条目
                    wr_fifo_count <= wr_fifo_count + 1'd1;
                end
                2'b01: begin  // 仅 W 握手，消费与当前数据拍配对的写地址
                    wfifo_rd_ptr  <= wfifo_rd_ptr + 1'd1;  // 读指针循环前进到下一写事务
                    wr_fifo_count <= wr_fifo_count - 1'd1;
                end
                2'b11: begin  // 新 AW 与 W 同拍握手，替换一个已消费写地址条目
                    wr_fifo_addr[wfifo_wr_ptr] <= S_AXI_AWADDR;  // 将新写事务起始地址写入尾部
                    wr_fifo_id[wfifo_wr_ptr] <= S_AXI_AWID;  // 将新写事务 ID 写入尾部
                    wfifo_wr_ptr <= wfifo_wr_ptr + 1'd1;
                    wfifo_rd_ptr <= wfifo_rd_ptr + 1'd1;
                    // 同拍入队和出队数量相同，因此 wr_fifo_count 保持不变
                end
                default: begin  // 没有新的 AW 或 W 握手，保持写地址 FIFO 状态
                end
            endcase
        end
    end

    // 此时序块保存当前写突发的属性，并在每个 W 数据拍被接收后推进写地址和拍计数
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            axi_aw_flag     <= 1'b0;
            axi_awid_r      <= 'b0;
            axi_awaddr      <= 'b0;
            axi_awaddr_next <= 'b0;
            axi_awlen       <= 8'b0;
            axi_awlen_cntr  <= 8'b0;
            axi_awburst     <= 2'b0;
        end else begin
            if (S_AXI_AWVALID && S_AXI_AWREADY && !axi_aw_flag) begin
                axi_aw_flag     <= 1'b1;
                axi_awid_r      <= S_AXI_AWID;
                axi_awaddr      <= S_AXI_AWADDR;
                axi_awaddr_next <= S_AXI_AWADDR;
                axi_awlen       <= S_AXI_AWLEN;
                axi_awlen_cntr  <= 8'b0;
                axi_awburst     <= S_AXI_AWBURST;
            end else if (S_AXI_WVALID && S_AXI_WREADY && axi_aw_flag) begin
                if (axi_awlen_cntr < axi_awlen) begin
                    axi_awlen_cntr <= axi_awlen_cntr + 1;

                    // 根据 AXI 突发类型计算下一拍写地址，确保 FIXED、INCR 和 WRAP 行为正确
                    case (axi_awburst)
                        2'b00: begin  // FIXED 突发的各数据拍使用同一地址
                        end
                        2'b01: begin  // INCR 突发的下一拍地址增加一个数据字
                            axi_awaddr_next[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] <= axi_awaddr_next[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] + 1;
                            axi_awaddr_next[ADDR_LSB-1:0] <= {ADDR_LSB{1'b0}};
                        end
                        2'b10: begin  // WRAP 突发到达范围末端时回到本次突发起始范围
                            if (aw_wrap_en) begin
                                axi_awaddr_next <= (axi_awaddr_next - aw_wrap_size);
                            end else begin
                                axi_awaddr_next[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] <= axi_awaddr_next[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] + 1;
                                axi_awaddr_next[ADDR_LSB-1:0] <= {ADDR_LSB{1'b0}};
                            end
                        end
                        default: begin
                            axi_awaddr_next[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] <= axi_awaddr_next[C_S_AXI_ADDR_WIDTH-1:ADDR_LSB] + 1;
                            axi_awaddr_next[ADDR_LSB-1:0] <= {ADDR_LSB{1'b0}};
                        end
                    endcase
                end

                if (S_AXI_WLAST) begin
                    axi_aw_flag    <= 1'b0;
                    axi_awlen_cntr <= 8'b0;
                end
            end
        end
    end

    // 此时序块记录写数据通道是否正在服务突发，并在 WLAST 握手后等待 B 响应完成
    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            axi_w_flag     <= 1'b0;
            wlast_received <= 1'b0;
        end else begin
            if (S_AXI_WVALID && S_AXI_WREADY && !axi_w_flag) begin
                axi_w_flag <= 1'b1;
            end

            if (S_AXI_WLAST && S_AXI_WVALID && S_AXI_WREADY) begin
                wlast_received <= 1'b1;
                axi_w_flag     <= 1'b0;
            end else if (S_AXI_BREADY && S_AXI_BVALID) begin
                wlast_received <= 1'b0;
            end
        end
    end

    // bvalid 与 bvalid_id 保存完成写突发的响应状态；最后一个 W 拍到达后置位，
    // 主端通过 BREADY 接收响应后清除，确保每个写突发只产生一次 B 响应
    reg [C_S_AXI_ID_WIDTH-1:0] bvalid_id;
    reg                        bvalid;

    always @(posedge S_AXI_ACLK) begin
        if (!S_AXI_ARESETN) begin
            bvalid    <= 1'b0;
            bvalid_id <= 'b0;
        end else begin
            if (wlast_received && !bvalid) begin
                bvalid    <= 1'b1;
                bvalid_id <= axi_awid_r;
            end else if (S_AXI_BREADY && bvalid) begin
                bvalid <= 1'b0;
            end
        end
    end

    assign S_AXI_BVALID = bvalid;
    assign S_AXI_BID    = bvalid_id;
    assign S_AXI_BRESP  = 2'b00;  // OKAY

    // 写地址 FIFO 未满时置位 S_AXI_AWREADY，使多个尚未收到数据的写地址可以排队
    assign S_AXI_AWREADY = (wr_fifo_count < FIFO_DEPTH);
    
    // S_AXI_WREADY 始终为高，因为 RAM 写端可以在每个周期接收一个完整数据拍
    assign S_AXI_WREADY = 1'b1;

    // ram_* 将已仲裁的读写地址、写数据和字节使能连接到内部通用 RAM 实例
    wire [ADDR_WIDTH-1:0] ram_addr;
    wire [DATA_WIDTH-1:0] ram_wdata;
    wire [(DATA_WIDTH/8)-1:0] ram_we_mask;
    wire ram_we;
    wire [DATA_WIDTH-1:0] ram_rdata;

    // 有 W 数据拍时，ram_addr 选择当前写突发地址；否则优先选择读地址 FIFO 队首
    // 队列为空时使用 axi_araddr，该优先级使单端口 RAM 在同拍读写时优先完成写入
    assign ram_addr = (S_AXI_WVALID && S_AXI_WREADY) ? 
                      axi_awaddr_next[ADDR_WIDTH-1:0] : 
                      (fifo_count > 0) ? 
                      fifo_addr[rfifo_rd_ptr][ADDR_WIDTH-1:0] : 
                      axi_araddr[ADDR_WIDTH-1:0];
    
    assign ram_wdata = S_AXI_WDATA;
    assign ram_we_mask = S_AXI_WSTRB;
    assign ram_we = (S_AXI_WVALID && S_AXI_WREADY) ? 1'b1 : 1'b0;
    assign S_AXI_RDATA = ram_rdata;

    // ram_inst 提供按字节写入、组合读出的存储阵列，初始化行为由 INIT_MEM 和 INIT_FILE 控制
    gnrl_ram #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .INIT_MEM  (INIT_MEM),
        .INIT_FILE (INIT_FILE)
    ) ram_inst (
        .clk      (S_AXI_ACLK),
        .rst_n    (S_AXI_ARESETN),
        .we_i     (ram_we),
        .we_mask_i(ram_we_mask),
        .addr_i   (ram_addr),
        .data_i   (ram_wdata),
        .data_o   (ram_rdata)
    );

endmodule
