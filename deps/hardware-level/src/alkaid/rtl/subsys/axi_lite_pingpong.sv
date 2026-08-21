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
// DATA 和 VALID 在本地寄存器中保存。输入 ready 只依赖本地占用，避免
// 下游 READY（包括地址译码和响应状态）反向进入上游发起路径。
// 每级只保存两笔传输记录，用于切分长扇出路径，同时限制额外寄存器和选择逻辑。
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
    // The registered path is a conventional output slot plus skid slot.  It
    // keeps the legacy two-entry capacity and full-stage backpressure policy,
    // but records occupancy locally instead of deriving it from a pointer and
    // two-bit counter.  That leaves upstream response control with a narrow,
    // local state cone while preserving the non-fall-through cycle boundary.
    if (!FALL_THROUGH) begin : gen_registered_stage
        logic [DATA_WIDTH-1:0] out_data_q;
        logic [DATA_WIDTH-1:0] skid_data_q;
        logic                  out_valid_q;
        logic                  skid_valid_q;

        wire push = in_valid && in_ready;
        wire pop  = out_valid_q && out_ready;

        assign out_valid = out_valid_q;
        assign out_data  = out_data_q;
        // As before, a full stage takes the newly freed slot only on the next
        // cycle.  Keeping READY independent of out_ready avoids a reverse
        // combinational path through the elastic boundary.
        assign in_ready  = !skid_valid_q;

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                out_valid_q  <= 1'b0;
                skid_valid_q <= 1'b0;
            end else begin
                if (!out_valid_q) begin
                    if (push) begin
                        out_valid_q <= 1'b1;
                    end
                end else if (skid_valid_q) begin
                    if (pop) begin
                        skid_valid_q <= 1'b0;
                    end
                end else if (pop) begin
                    if (push) begin
                    end else begin
                        out_valid_q <= 1'b0;
                    end
                end else if (push) begin
                    skid_valid_q <= 1'b1;
                end
            end
        end

        // Payload is meaningful only while its associated valid bit is set.
        // Keep it out of the asynchronous-reset process so synthesis does
        // not infer a reset/set priority for data that intentionally has no
        // reset value.  The three writes exactly mirror the valid-state
        // transitions above: fill an empty output slot, replace a consumed
        // single entry, or promote the skid entry after a full-stage pop.
        always_ff @(posedge clk) begin
            if (!out_valid_q) begin
                if (push) begin
                    out_data_q <= in_data;
                end
            end else if (skid_valid_q) begin
                if (pop) begin
                    out_data_q <= skid_data_q;
                end
            end else if (pop && push) begin
                out_data_q <= in_data;
            end else if (push) begin
                skid_data_q <= in_data;
            end
        end
    end else begin : gen_fall_through_stage
        // Fall-through retains the same two-entry capacity and local-ready
        // policy as the registered path, but exposes a first transfer directly
        // while the output slot is empty.  Its state is still output+skid,
        // rather than a pointer/count FIFO, so the response-ready cone stays
        // local when this form is used to hide a response-cycle boundary.
        logic [DATA_WIDTH-1:0] out_data_q;
        logic [DATA_WIDTH-1:0] skid_data_q;
        logic                  out_valid_q;
        logic                  skid_valid_q;

        wire push = in_valid && in_ready;
        wire pop  = out_valid && out_ready;

        assign out_valid = out_valid_q || in_valid;
        assign out_data  = out_valid_q ? out_data_q : in_data;
        // A full stage deliberately waits a cycle after its pop before
        // accepting another transfer, matching the original two-entry policy
        // and keeping input READY independent of downstream READY.
        assign in_ready  = !skid_valid_q;

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                out_valid_q  <= 1'b0;
                skid_valid_q <= 1'b0;
            end else begin
                if (!out_valid_q) begin
                    // Empty + ready performs a direct push/pop and leaves no
                    // state behind; otherwise capture the first item locally.
                    if (push && !out_ready) begin
                        out_valid_q <= 1'b1;
                    end
                end else if (skid_valid_q) begin
                    if (pop) begin
                        skid_valid_q <= 1'b0;
                    end
                end else if (pop) begin
                    if (push) begin
                    end else begin
                        out_valid_q <= 1'b0;
                    end
                end else if (push) begin
                    skid_valid_q <= 1'b1;
                end
            end
        end

        always_ff @(posedge clk) begin
            if (!out_valid_q) begin
                if (push && !out_ready) begin
                    out_data_q <= in_data;
                end
            end else if (skid_valid_q) begin
                if (pop) begin
                    out_data_q <= skid_data_q;
                end
            end else if (pop && push) begin
                out_data_q <= in_data;
            end else if (push) begin
                skid_data_q <= in_data;
            end
        end
    end
endmodule

// 多级乒乓缓冲封装
// STAGES=0 生成纯直通结构，是默认配置；只有显式启用时才插入寄存器级，保证
// 原有 M0/M1 传输的周期行为与面积保持不变
module axi_pingpong_pipeline #(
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
    if ((STAGES < 0) || (STAGES > 2)) begin : gen_invalid_stage_count
        initial begin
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

    axi_pingpong_pipeline #(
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

    axi_pingpong_pipeline #(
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
// B 默认直通；R 与请求方向使用同样的弹性级数，用于切断
// 同步 Cache BRAM 输出到 LSU 控制的长组合路径
// 读写请求的顺序和未完成事务数量由上游 Cache 或 AXI 主设备控制
// 本模块不记录跨通道事务计数，避免 READY 路径和响应选择逻辑进入核心关键路径
module axi_lite_pingpong #(
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    parameter int STAGES           = 0,
    // Keep route metadata in lockstep with the AW payload.  This is an
    // internal sideband only: it lets an interconnect retain a decoded AW
    // target across an elastic boundary without feeding address bits back
    // into a same-cycle B response mux.
    parameter int AW_ROUTE_WIDTH   = 1
) (
    input wire clk,
    input wire rst_n,

    input  wire [C_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire [                 2:0]     S_AXI_AWPROT,
    input  wire [AW_ROUTE_WIDTH-1:0]       S_AXI_AWROUTE,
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
    output wire [AW_ROUTE_WIDTH-1:0]       M_AXI_AWROUTE,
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
    localparam int AW_WIDTH = C_AXI_ADDR_WIDTH + 3 + AW_ROUTE_WIDTH;
    localparam int W_WIDTH  = C_AXI_DATA_WIDTH + (C_AXI_DATA_WIDTH / 8);
    localparam int B_WIDTH  = 2;
    localparam int AR_WIDTH = C_AXI_ADDR_WIDTH + 3;
    localparam int R_WIDTH  = C_AXI_DATA_WIDTH + 2;

    wire [AW_WIDTH-1:0] s_aw_payload = {S_AXI_AWADDR, S_AXI_AWPROT,
                                         S_AXI_AWROUTE};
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

    assign S_AXI_AWREADY = raw_s_aw_ready;
    assign S_AXI_WREADY  = raw_s_w_ready;
    assign S_AXI_ARREADY = raw_s_ar_ready;

    // AW、W、B、AR 和 R 通道各自实例化缓冲单元，使 AXI-Lite 五个通道继续遵守独立握手规则
    axi_pingpong_pipeline #(
        .DATA_WIDTH(AW_WIDTH), .STAGES(STAGES)
    ) u_aw_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(S_AXI_AWVALID), .in_ready(raw_s_aw_ready),
        .in_data(s_aw_payload), .out_valid(M_AXI_AWVALID),
        .out_ready(M_AXI_AWREADY), .out_data(m_aw_payload)
    );
    axi_pingpong_pipeline #(
        .DATA_WIDTH(W_WIDTH), .STAGES(STAGES)
    ) u_w_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(S_AXI_WVALID), .in_ready(raw_s_w_ready),
        .in_data(s_w_payload), .out_valid(M_AXI_WVALID),
        .out_ready(M_AXI_WREADY), .out_data(m_w_payload)
    );
    // A write response only feeds the write-completion bookkeeping.  Let its
    // first response fall through the otherwise registered M1 boundary to
    // avoid an avoidable completion bubble; its two-entry local skid still
    // isolates READY once the boundary is occupied.
    axi_pingpong_pipeline #(
        .DATA_WIDTH(B_WIDTH), .STAGES(STAGES), .FALL_THROUGH(1'b1)
    ) u_b_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(M_AXI_BVALID), .in_ready(M_AXI_BREADY),
        .in_data(m_b_payload), .out_valid(S_AXI_BVALID),
        .out_ready(S_AXI_BREADY), .out_data(s_b_payload)
    );
    axi_pingpong_pipeline #(
        .DATA_WIDTH(AR_WIDTH), .STAGES(STAGES)
    ) u_ar_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(S_AXI_ARVALID), .in_ready(raw_s_ar_ready),
        .in_data(s_ar_payload), .out_valid(M_AXI_ARVALID),
        .out_ready(M_AXI_ARREADY), .out_data(m_ar_payload)
    );
    axi_pingpong_pipeline #(.DATA_WIDTH(R_WIDTH), .STAGES(STAGES)) u_r_pingpong (
        .clk(clk), .rst_n(rst_n),
        .in_valid(M_AXI_RVALID), .in_ready(M_AXI_RREADY),
        .in_data(m_r_payload), .out_valid(S_AXI_RVALID),
        .out_ready(S_AXI_RREADY), .out_data(s_r_payload)
    );

    assign {M_AXI_AWADDR, M_AXI_AWPROT, M_AXI_AWROUTE} = m_aw_payload;
    assign {M_AXI_WDATA, M_AXI_WSTRB} = m_w_payload;
    assign S_AXI_BRESP = s_b_payload;
    assign {M_AXI_ARADDR, M_AXI_ARPROT} = m_ar_payload;
    assign {S_AXI_RDATA, S_AXI_RRESP} = s_r_payload;

endmodule
