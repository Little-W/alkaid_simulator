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

// 两项弹性通道，是 AXI-Lite 可选乒乓缓冲的基本单元
// DATA 和 VALID 在本地寄存器中保存，READY 保持组合传播；满槽被弹出时可以在同拍写入新数据
// 每级只保存两笔传输记录，用于切分长扇出路径，同时限制额外寄存器和选择逻辑
module alkaid_axi_pingpong_stage #(
    parameter int DATA_WIDTH = 1,
    parameter bit FALL_THROUGH = 1'b0
) (
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  in_valid,
    output wire                  in_ready,
    input  wire [DATA_WIDTH-1:0] in_data,
    output wire                  out_valid,
    input  wire                  out_ready,
    output wire [DATA_WIDTH-1:0] out_data
);
    // wr_ptr_q 和 rd_ptr_q 分别记录写入与读取位置，count_q 是判断空满状态的唯一依据
    logic [DATA_WIDTH-1:0] data_q [0:1];
    logic                  wr_ptr_q;
    logic                  rd_ptr_q;
    logic [1:0]            count_q;

    wire push = in_valid && in_ready;
    wire pop  = out_valid && out_ready;

    // 缓冲为空且 FALL_THROUGH 打开时，本拍输入可直接完成握手，停顿时才写入两项缓冲
    assign out_valid = (count_q != 2'd0) || (FALL_THROUGH && in_valid);
    assign out_data  = (count_q != 2'd0) ? data_q[rd_ptr_q] : in_data;
    assign in_ready  = (count_q != 2'd2) || pop;

    // push 表示输入 valid/ready 握手，pop 表示输出 valid/ready 握手
    // 两者同拍发生时，两个指针同时前进，count_q 不变，因此缓冲区每周期可传输一笔记录
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr_q <= 1'b0;
            rd_ptr_q <= 1'b0;
            count_q  <= 2'd0;
        end else begin
            unique case ({push, pop})
                2'b10: begin
                    data_q[wr_ptr_q] <= in_data;
                    wr_ptr_q <= ~wr_ptr_q;
                    count_q  <= count_q + 2'd1;
                end
                2'b01: begin
                    rd_ptr_q <= ~rd_ptr_q;
                    count_q  <= count_q - 2'd1;
                end
                2'b11: begin
                    if (!FALL_THROUGH || (count_q != 2'd0)) begin
                        data_q[wr_ptr_q] <= in_data;
                        wr_ptr_q <= ~wr_ptr_q;
                        rd_ptr_q <= ~rd_ptr_q;
                    end
                end
                default: begin
                    // 输入和输出均未握手时，数据、指针和计数保持当前状态
                end
            endcase
        end
    end
endmodule

// 多级乒乓缓冲封装
// STAGES=0 生成纯直通结构，是默认配置；只有显式启用时才插入寄存器级，保证
// 原有 M0/M1 传输的周期行为与面积保持不变
module alkaid_axi_pingpong_pipeline #(
    parameter int DATA_WIDTH = 1,
    parameter int STAGES     = 0,
    parameter bit FALL_THROUGH = 1'b0
) (
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  in_valid,
    output wire                  in_ready,
    input  wire [DATA_WIDTH-1:0] in_data,
    output wire                  out_valid,
    input  wire                  out_ready,
    output wire [DATA_WIDTH-1:0] out_data
);
    // valid_link、ready_link 和 data_link 的首尾分别连接模块输入输出；生成循环只实例化中间缓冲级
    wire                  valid_link [0:STAGES];
    wire                  ready_link [0:STAGES];
    wire [DATA_WIDTH-1:0] data_link  [0:STAGES];

    assign valid_link[0] = in_valid;
    assign data_link[0]  = in_data;
    assign in_ready      = ready_link[0];
    assign out_valid     = valid_link[STAGES];
    assign out_data      = data_link[STAGES];
    assign ready_link[STAGES] = out_ready;

    for (genvar stage = 0; stage < STAGES; stage = stage + 1) begin : gen_stage
        alkaid_axi_pingpong_stage #(
            .DATA_WIDTH(DATA_WIDTH),
            .FALL_THROUGH(FALL_THROUGH)
        ) u_stage (
            .clk      (clk),
            .rst_n    (rst_n),
            .in_valid (valid_link[stage]),
            .in_ready (ready_link[stage]),
            .in_data  (data_link[stage]),
            .out_valid(valid_link[stage+1]),
            .out_ready(ready_link[stage+1]),
            .out_data (data_link[stage+1])
        );
    end

`ifndef SYNTHESIS
    initial begin
        if ((STAGES < 0) || (STAGES > 2)) begin
            $fatal(1, "AXI ping-pong STAGES must be in the range 0..2");
        end
    end
`endif
endmodule

// 只读 AXI-Lite 接口的可选乒乓缓冲
// AR 是主要的前向时序路径，默认只缓冲 AR 方向，R 方向保持直通
// 这样不会增加读响应延迟和 RREADY 控制扇入，需要时可由 RESPONSE_STAGES 独立启用
module axi_lite_read_pingpong #(
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    parameter int STAGES           = 0,
    parameter int RESPONSE_STAGES  = 0,
    parameter bit FALL_THROUGH     = 1'b0
) (
    input wire clk,
    input wire rst_n,

    input  wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input  wire [                 2:0] S_AXI_ARPROT,
    input  wire                       S_AXI_ARVALID,
    output wire                       S_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [                 1:0] S_AXI_RRESP,
    output wire                       S_AXI_RVALID,
    input  wire                       S_AXI_RREADY,

    output wire [C_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                 2:0] M_AXI_ARPROT,
    output wire                       M_AXI_ARVALID,
    input  wire                       M_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                 1:0] M_AXI_RRESP,
    input  wire                       M_AXI_RVALID,
    output wire                       M_AXI_RREADY
);
    // 本模块将 AR 地址和保护属性打包为一个向量，使通用缓冲单元无需了解 AXI-Lite 字段布局
    localparam int AR_WIDTH = C_AXI_ADDR_WIDTH + 3;
    localparam int R_WIDTH  = C_AXI_DATA_WIDTH + 2;

    wire [AR_WIDTH-1:0] s_ar_payload = {S_AXI_ARADDR, S_AXI_ARPROT};
    wire [AR_WIDTH-1:0] m_ar_payload;
    wire [R_WIDTH-1:0]  m_r_payload = {M_AXI_RDATA, M_AXI_RRESP};
    wire [R_WIDTH-1:0]  s_r_payload;

    alkaid_axi_pingpong_pipeline #(
        .DATA_WIDTH(AR_WIDTH),
        .STAGES    (STAGES),
        .FALL_THROUGH(FALL_THROUGH)
    ) u_ar_pingpong (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (S_AXI_ARVALID),
        .in_ready (S_AXI_ARREADY),
        .in_data  (s_ar_payload),
        .out_valid(M_AXI_ARVALID),
        .out_ready(M_AXI_ARREADY),
        .out_data (m_ar_payload)
    );

    alkaid_axi_pingpong_pipeline #(
        .DATA_WIDTH(R_WIDTH),
        .STAGES    (RESPONSE_STAGES)
    ) u_r_pingpong (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (M_AXI_RVALID),
        .in_ready (M_AXI_RREADY),
        .in_data  (m_r_payload),
        .out_valid(S_AXI_RVALID),
        .out_ready(S_AXI_RREADY),
        .out_data (s_r_payload)
    );

    assign {M_AXI_ARADDR, M_AXI_ARPROT} = m_ar_payload;
    assign {S_AXI_RDATA, S_AXI_RRESP} = s_r_payload;
endmodule

// 完整 M1 AXI-Lite 的可选乒乓缓冲
// AW 与 W 使用独立弹性通道，不假设两个通道在同一周期出现
// B 和 R 默认直通，入口寄存器不会把响应消费变成新请求的接收条件
// 每类响应只有一个目标选择寄存器，因此启用缓冲时可以选择串行处理事务；默认
// STAGES=0 且 SERIALIZE_TRANSACTIONS=0，生成结果仍为纯直通
module axi_lite_pingpong #(
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    parameter int STAGES           = 0,
    parameter int RESPONSE_STAGES  = 0,
    parameter bit FALL_THROUGH = 1'b0,
    parameter bit WRITE_FALL_THROUGH = 1'b0,
    parameter bit SERIALIZE_TRANSACTIONS = 1'b0
) (
    input wire clk,
    input wire rst_n,

    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire [                 2:0]     S_AXI_AWPROT,
    input  wire                           S_AXI_AWVALID,
    output wire                           S_AXI_AWREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                           S_AXI_WVALID,
    output wire                           S_AXI_WREADY,
    output wire [                 1:0]     S_AXI_BRESP,
    output wire                           S_AXI_BVALID,
    input  wire                           S_AXI_BREADY,
    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  wire [                 2:0]     S_AXI_ARPROT,
    input  wire                           S_AXI_ARVALID,
    output wire                           S_AXI_ARREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,
    output wire [                 1:0]     S_AXI_RRESP,
    output wire                           S_AXI_RVALID,
    input  wire                           S_AXI_RREADY,

    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_AWADDR,
    output wire [                 2:0]     M_AXI_AWPROT,
    output wire                           M_AXI_AWVALID,
    input  wire                           M_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,
    output wire                           M_AXI_WVALID,
    input  wire                           M_AXI_WREADY,
    input  wire [                 1:0]     M_AXI_BRESP,
    input  wire                           M_AXI_BVALID,
    output wire                           M_AXI_BREADY,
    output wire [C_AXI_ADDR_WIDTH-1:0]     M_AXI_ARADDR,
    output wire [                 2:0]     M_AXI_ARPROT,
    output wire                           M_AXI_ARVALID,
    input  wire                           M_AXI_ARREADY,
    input  wire [C_AXI_DATA_WIDTH-1:0]     M_AXI_RDATA,
    input  wire [                 1:0]     M_AXI_RRESP,
    input  wire                           M_AXI_RVALID,
    output wire                           M_AXI_RREADY
);
    // 本模块将 AW、W、B、AR 和 R 五个 AXI-Lite 通道分别打包为向量，使通用缓冲单元无需了解字段布局
    localparam int AW_WIDTH = C_AXI_ADDR_WIDTH + 3;
    localparam int W_WIDTH  = C_AXI_DATA_WIDTH + (C_AXI_DATA_WIDTH / 8);
    localparam int B_WIDTH  = 2;
    localparam int AR_WIDTH = C_AXI_ADDR_WIDTH + 3;
    localparam int R_WIDTH  = C_AXI_DATA_WIDTH + 2;

    wire [AW_WIDTH-1:0] s_aw_payload = {S_AXI_AWADDR, S_AXI_AWPROT};
    wire [AW_WIDTH-1:0] m_aw_payload;
    wire [W_WIDTH-1:0]  s_w_payload = {S_AXI_WDATA, S_AXI_WSTRB};
    wire [W_WIDTH-1:0]  m_w_payload;
    wire [B_WIDTH-1:0]  m_b_payload = M_AXI_BRESP;
    wire [B_WIDTH-1:0]  s_b_payload;
    wire [AR_WIDTH-1:0] s_ar_payload = {S_AXI_ARADDR, S_AXI_ARPROT};
    wire [AR_WIDTH-1:0] m_ar_payload;
    wire [R_WIDTH-1:0]  m_r_payload = {M_AXI_RDATA, M_AXI_RRESP};
    wire [R_WIDTH-1:0]  s_r_payload;

    wire raw_s_aw_ready;
    wire raw_s_w_ready;
    wire raw_s_ar_ready;
    wire read_response_pop = S_AXI_RVALID && S_AXI_RREADY;
    wire write_response_pop = S_AXI_BVALID && S_AXI_BREADY;
    wire allow_read;
    wire allow_aw;
    wire allow_w;

    assign S_AXI_AWREADY = raw_s_aw_ready && allow_aw;
    assign S_AXI_WREADY  = raw_s_w_ready  && allow_w;
    assign S_AXI_ARREADY = raw_s_ar_ready && allow_read;

    wire aw_accept = S_AXI_AWVALID && S_AXI_AWREADY;
    wire w_accept = S_AXI_WVALID && S_AXI_WREADY;
    wire ar_accept = S_AXI_ARVALID && S_AXI_ARREADY;

    // 仅当 SERIALIZE_TRANSACTIONS 为真时生成接收状态寄存器，以适配每类响应一次只允许一个未完成事务的互连
    generate
        if (SERIALIZE_TRANSACTIONS) begin : gen_serialized_admission
            logic read_busy_q;
            logic write_aw_seen_q;
            logic write_w_seen_q;

            // AXI-Lite 允许 AW 和 W 以任意先后到达，因此两个通道分别保持接收状态，直到各自的字段到齐
            // 读和写可以并存，但同一方向必须等待对应的 B 或 R 响应被主端接收
            assign allow_read = !read_busy_q;
            assign allow_aw = !write_aw_seen_q;
            assign allow_w = !write_w_seen_q;

            // STAGES=0 表示直连，最后一个请求拍可能与 B 或 R 响应同拍返回
            // 下一个忙状态同时考虑请求和响应握手，避免零延迟访问在响应结束后遗留忙标志
            wire read_busy_n =
                (read_busy_q || ar_accept) && !read_response_pop;
            wire write_aw_seen_n =
                (write_aw_seen_q || aw_accept) && !write_response_pop;
            wire write_w_seen_n =
                (write_w_seen_q || w_accept) && !write_response_pop;

            // read_busy_q、write_aw_seen_q 和 write_w_seen_q 在复位后清零，并在对应响应握手后释放请求通道
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    read_busy_q     <= 1'b0;
                    write_aw_seen_q <= 1'b0;
                    write_w_seen_q  <= 1'b0;
                end else begin
                    read_busy_q     <= read_busy_n;
                    write_aw_seen_q <= write_aw_seen_n;
                    write_w_seen_q  <= write_w_seen_n;
                end
            end

`ifndef SYNTHESIS
            // 仿真时验证 B 或 R 响应不会在未接收相应请求的情况下被主端消费
            always_ff @(posedge clk) begin
                if (rst_n) begin
                    assert (!write_response_pop ||
                            ((write_aw_seen_q || aw_accept) &&
                             (write_w_seen_q || w_accept)));
                    assert (!read_response_pop || read_busy_q || ar_accept);
                end
            end
`endif
        end else begin : gen_unserialized_admission
            assign allow_read = 1'b1;
            assign allow_aw = 1'b1;
            assign allow_w = 1'b1;
        end
    endgenerate

    // AW、W、B、AR 和 R 通道各自实例化缓冲单元，使 AXI-Lite 五个通道继续遵守独立握手规则
    alkaid_axi_pingpong_pipeline #(
        .DATA_WIDTH(AW_WIDTH), .STAGES(STAGES),
        .FALL_THROUGH(WRITE_FALL_THROUGH)
    ) u_aw_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(S_AXI_AWVALID && allow_aw), .in_ready(raw_s_aw_ready),
        .in_data(s_aw_payload), .out_valid(M_AXI_AWVALID),
        .out_ready(M_AXI_AWREADY), .out_data(m_aw_payload)
    );
    alkaid_axi_pingpong_pipeline #(
        .DATA_WIDTH(W_WIDTH), .STAGES(STAGES),
        .FALL_THROUGH(WRITE_FALL_THROUGH)
    ) u_w_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(S_AXI_WVALID && allow_w), .in_ready(raw_s_w_ready),
        .in_data(s_w_payload), .out_valid(M_AXI_WVALID),
        .out_ready(M_AXI_WREADY), .out_data(m_w_payload)
    );
    alkaid_axi_pingpong_pipeline #(.DATA_WIDTH(B_WIDTH), .STAGES(RESPONSE_STAGES)) u_b_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(M_AXI_BVALID), .in_ready(M_AXI_BREADY),
        .in_data(m_b_payload), .out_valid(S_AXI_BVALID),
        .out_ready(S_AXI_BREADY), .out_data(s_b_payload)
    );
    alkaid_axi_pingpong_pipeline #(
        .DATA_WIDTH(AR_WIDTH), .STAGES(STAGES),
        .FALL_THROUGH(FALL_THROUGH)
    ) u_ar_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(S_AXI_ARVALID && allow_read), .in_ready(raw_s_ar_ready),
        .in_data(s_ar_payload), .out_valid(M_AXI_ARVALID),
        .out_ready(M_AXI_ARREADY), .out_data(m_ar_payload)
    );
    alkaid_axi_pingpong_pipeline #(.DATA_WIDTH(R_WIDTH), .STAGES(RESPONSE_STAGES)) u_r_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(M_AXI_RVALID), .in_ready(M_AXI_RREADY),
        .in_data(m_r_payload), .out_valid(S_AXI_RVALID),
        .out_ready(S_AXI_RREADY), .out_data(s_r_payload)
    );

    assign {M_AXI_AWADDR, M_AXI_AWPROT} = m_aw_payload;
    assign {M_AXI_WDATA, M_AXI_WSTRB} = m_w_payload;
    assign S_AXI_BRESP = s_b_payload;
    assign {M_AXI_ARADDR, M_AXI_ARPROT} = m_ar_payload;
    assign {S_AXI_RDATA, S_AXI_RRESP} = s_r_payload;

endmodule
