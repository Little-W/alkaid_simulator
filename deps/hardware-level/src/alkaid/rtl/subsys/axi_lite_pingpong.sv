/*
 * Elastic AXI4-Full channel pipelines.
 *
 * The historical file name is retained for source-list compatibility.  Both
 * public wrappers below now carry the complete AXI4 metadata, including ID,
 * burst shape and lock.  No AXI4-to-Lite conversion happens in this path.
 */

// 两项弹性通道，是AXI4-Full可选乒乓缓冲的基本单元
// DATA 和 VALID 在本地寄存器中保存。输入 ready 只依赖本地占用，避免
// 下游 READY（包括地址译码和响应状态）反向进入上游发起路径。
// 每级只保存两笔传输记录，用于切分长扇出路径，同时限制额外寄存器和选择逻辑。
module alkaid_axi_pingpong_stage #(
    parameter int DATA_WIDTH = 1,
    parameter bit FALL_THROUGH = 1'b0
) (
    input wire clk, input wire rst_n,
    input wire in_valid, output wire in_ready,
    input wire [DATA_WIDTH-1:0] in_data,
    output wire out_valid, input wire out_ready,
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

module axi_pingpong_pipeline #(
    parameter int DATA_WIDTH = 1,
    parameter int STAGES = 0,
    parameter bit FALL_THROUGH = 1'b0
) (
    input wire clk, input wire rst_n,
    input wire in_valid, output wire in_ready,
    input wire [DATA_WIDTH-1:0] in_data,
    output wire out_valid, input wire out_ready,
    output wire [DATA_WIDTH-1:0] out_data
);
    wire valid_link [0:STAGES];
    wire ready_link [0:STAGES];
    wire [DATA_WIDTH-1:0] data_link [0:STAGES];
    assign valid_link[0] = in_valid;
    assign data_link[0] = in_data;
    assign in_ready = ready_link[0];
    assign out_valid = valid_link[STAGES];
    assign out_data = data_link[STAGES];
    assign ready_link[STAGES] = out_ready;
    for (genvar stage = 0; stage < STAGES; stage++) begin : g_stage
        alkaid_axi_pingpong_stage #(.DATA_WIDTH(DATA_WIDTH), .FALL_THROUGH(FALL_THROUGH)) u_stage (
            .clk(clk), .rst_n(rst_n), .in_valid(valid_link[stage]),
            .in_ready(ready_link[stage]), .in_data(data_link[stage]),
            .out_valid(valid_link[stage+1]), .out_ready(ready_link[stage+1]),
            .out_data(data_link[stage+1])
        );
    end
`ifndef SYNTHESIS
    if ((STAGES < 0) || (STAGES > 2)) begin : g_invalid_stage_count
        initial $fatal(1, "AXI ping-pong STAGES must be in the range 0..2");
    end
`endif
endmodule

// Kept under the legacy name to avoid source-list churn.  This is a native
// AXI4-Full read pipeline: all AR and R metadata travels with each beat.
module axi_lite_read_pingpong #(
    parameter int C_AXI_ID_WIDTH = 1,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    parameter int STAGES = 0,
    parameter int RESPONSE_STAGES = 0,
    parameter bit FALL_THROUGH = 1'b0
) (
    input wire clk, input wire rst_n,
    input wire [C_AXI_ID_WIDTH-1:0] S_AXI_ARID,
    input wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input wire [7:0] S_AXI_ARLEN,
    input wire [2:0] S_AXI_ARSIZE,
    input wire [1:0] S_AXI_ARBURST,
    input wire S_AXI_ARLOCK,
    input wire [3:0] S_AXI_ARCACHE,
    input wire [2:0] S_AXI_ARPROT,
    input wire [3:0] S_AXI_ARQOS,
    input wire S_AXI_ARVALID, output wire S_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0] S_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [1:0] S_AXI_RRESP, output wire S_AXI_RLAST,
    output wire S_AXI_RVALID, input wire S_AXI_RREADY,
    output wire [C_AXI_ID_WIDTH-1:0] M_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [7:0] M_AXI_ARLEN,
    output wire [2:0] M_AXI_ARSIZE,
    output wire [1:0] M_AXI_ARBURST,
    output wire M_AXI_ARLOCK,
    output wire [3:0] M_AXI_ARCACHE,
    output wire [2:0] M_AXI_ARPROT,
    output wire [3:0] M_AXI_ARQOS,
    output wire M_AXI_ARVALID, input wire M_AXI_ARREADY,
    input wire [C_AXI_ID_WIDTH-1:0] M_AXI_RID,
    input wire [C_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input wire [1:0] M_AXI_RRESP, input wire M_AXI_RLAST,
    input wire M_AXI_RVALID, output wire M_AXI_RREADY
);
    localparam int AR_WIDTH = C_AXI_ID_WIDTH + C_AXI_ADDR_WIDTH + 25;
    localparam int R_WIDTH = C_AXI_ID_WIDTH + C_AXI_DATA_WIDTH + 3;
    wire [AR_WIDTH-1:0] s_ar_payload = {S_AXI_ARID, S_AXI_ARADDR, S_AXI_ARLEN,
        S_AXI_ARSIZE, S_AXI_ARBURST, S_AXI_ARLOCK, S_AXI_ARCACHE, S_AXI_ARPROT, S_AXI_ARQOS};
    wire [AR_WIDTH-1:0] m_ar_payload;
    wire [R_WIDTH-1:0] m_r_payload = {M_AXI_RID, M_AXI_RDATA, M_AXI_RRESP, M_AXI_RLAST};
    wire [R_WIDTH-1:0] s_r_payload;
    axi_pingpong_pipeline #(.DATA_WIDTH(AR_WIDTH), .STAGES(STAGES), .FALL_THROUGH(FALL_THROUGH)) u_ar (
        .clk(clk), .rst_n(rst_n), .in_valid(S_AXI_ARVALID), .in_ready(S_AXI_ARREADY),
        .in_data(s_ar_payload), .out_valid(M_AXI_ARVALID), .out_ready(M_AXI_ARREADY), .out_data(m_ar_payload));
    axi_pingpong_pipeline #(.DATA_WIDTH(R_WIDTH), .STAGES(RESPONSE_STAGES)) u_r (
        .clk(clk), .rst_n(rst_n), .in_valid(M_AXI_RVALID), .in_ready(M_AXI_RREADY),
        .in_data(m_r_payload), .out_valid(S_AXI_RVALID), .out_ready(S_AXI_RREADY), .out_data(s_r_payload));
    assign {M_AXI_ARID, M_AXI_ARADDR, M_AXI_ARLEN, M_AXI_ARSIZE, M_AXI_ARBURST,
        M_AXI_ARLOCK, M_AXI_ARCACHE, M_AXI_ARPROT, M_AXI_ARQOS} = m_ar_payload;
    assign {S_AXI_RID, S_AXI_RDATA, S_AXI_RRESP, S_AXI_RLAST} = s_r_payload;
endmodule

// Kept under the legacy name to avoid source-list churn.  All five AXI4-Full
// channels are elastic independently; metadata cannot be detached from a
// request when STAGES is nonzero.
module axi_lite_pingpong #(
    parameter int C_AXI_ID_WIDTH = 1,
    parameter int C_AXI_DATA_WIDTH = 32,
    parameter int C_AXI_ADDR_WIDTH = 32,
    parameter int STAGES           = 0,
    parameter int B_RESPONSE_STAGES = STAGES,
    parameter int R_RESPONSE_STAGES = STAGES,
    parameter bit FALL_THROUGH     = 1'b0,
    // Keep route metadata in lockstep with the AW payload.  This is an
    // internal sideband only: it lets an interconnect retain a decoded AW
    // target across an elastic boundary without feeding address bits back
    // into a same-cycle B response mux.
    parameter int AW_ROUTE_WIDTH   = 1
) (
    input wire clk, input wire rst_n,
    input wire [C_AXI_ID_WIDTH-1:0] S_AXI_AWID,
    input wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_AWADDR,
    input wire [7:0] S_AXI_AWLEN,
    input wire [2:0] S_AXI_AWSIZE,
    input wire [1:0] S_AXI_AWBURST,
    input wire S_AXI_AWLOCK,
    input wire [3:0] S_AXI_AWCACHE,
    input wire [2:0] S_AXI_AWPROT,
    input wire [3:0] S_AXI_AWQOS,
    input wire [AW_ROUTE_WIDTH-1:0] S_AXI_AWROUTE,
    input wire S_AXI_AWVALID, output wire S_AXI_AWREADY,
    input wire [C_AXI_DATA_WIDTH-1:0] S_AXI_WDATA,
    input wire [(C_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input wire S_AXI_WLAST, input wire S_AXI_WVALID, output wire S_AXI_WREADY,
    output wire [C_AXI_ID_WIDTH-1:0] S_AXI_BID,
    output wire [1:0] S_AXI_BRESP, output wire S_AXI_BVALID, input wire S_AXI_BREADY,
    input wire [C_AXI_ID_WIDTH-1:0] S_AXI_ARID,
    input wire [C_AXI_ADDR_WIDTH-1:0] S_AXI_ARADDR,
    input wire [7:0] S_AXI_ARLEN,
    input wire [2:0] S_AXI_ARSIZE,
    input wire [1:0] S_AXI_ARBURST,
    input wire S_AXI_ARLOCK,
    input wire [3:0] S_AXI_ARCACHE,
    input wire [2:0] S_AXI_ARPROT,
    input wire [3:0] S_AXI_ARQOS,
    input wire S_AXI_ARVALID, output wire S_AXI_ARREADY,
    output wire [C_AXI_ID_WIDTH-1:0] S_AXI_RID,
    output wire [C_AXI_DATA_WIDTH-1:0] S_AXI_RDATA,
    output wire [1:0] S_AXI_RRESP, output wire S_AXI_RLAST,
    output wire S_AXI_RVALID, input wire S_AXI_RREADY,
    output wire [C_AXI_ID_WIDTH-1:0] M_AXI_AWID,
    output wire [C_AXI_ADDR_WIDTH-1:0] M_AXI_AWADDR,
    output wire [7:0] M_AXI_AWLEN,
    output wire [2:0] M_AXI_AWSIZE,
    output wire [1:0] M_AXI_AWBURST,
    output wire M_AXI_AWLOCK,
    output wire [3:0] M_AXI_AWCACHE,
    output wire [2:0] M_AXI_AWPROT,
    output wire [3:0] M_AXI_AWQOS,
    output wire [AW_ROUTE_WIDTH-1:0] M_AXI_AWROUTE,
    output wire M_AXI_AWVALID, input wire M_AXI_AWREADY,
    output wire [C_AXI_DATA_WIDTH-1:0] M_AXI_WDATA,
    output wire [(C_AXI_DATA_WIDTH/8)-1:0] M_AXI_WSTRB,
    output wire M_AXI_WLAST, output wire M_AXI_WVALID, input wire M_AXI_WREADY,
    input wire [C_AXI_ID_WIDTH-1:0] M_AXI_BID,
    input wire [1:0] M_AXI_BRESP, input wire M_AXI_BVALID, output wire M_AXI_BREADY,
    output wire [C_AXI_ID_WIDTH-1:0] M_AXI_ARID,
    output wire [C_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [7:0] M_AXI_ARLEN,
    output wire [2:0] M_AXI_ARSIZE,
    output wire [1:0] M_AXI_ARBURST,
    output wire M_AXI_ARLOCK,
    output wire [3:0] M_AXI_ARCACHE,
    output wire [2:0] M_AXI_ARPROT,
    output wire [3:0] M_AXI_ARQOS,
    output wire M_AXI_ARVALID, input wire M_AXI_ARREADY,
    input wire [C_AXI_ID_WIDTH-1:0] M_AXI_RID,
    input wire [C_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input wire [1:0] M_AXI_RRESP, input wire M_AXI_RLAST,
    input wire M_AXI_RVALID, output wire M_AXI_RREADY
);
    localparam int AW_WIDTH = C_AXI_ID_WIDTH + C_AXI_ADDR_WIDTH + 25 + AW_ROUTE_WIDTH;
    localparam int W_WIDTH = C_AXI_DATA_WIDTH + (C_AXI_DATA_WIDTH/8) + 1;
    localparam int B_WIDTH = C_AXI_ID_WIDTH + 2;
    localparam int AR_WIDTH = C_AXI_ID_WIDTH + C_AXI_ADDR_WIDTH + 25;
    localparam int R_WIDTH = C_AXI_ID_WIDTH + C_AXI_DATA_WIDTH + 3;
    wire [AW_WIDTH-1:0] s_aw_payload = {S_AXI_AWID, S_AXI_AWADDR, S_AXI_AWLEN,
        S_AXI_AWSIZE, S_AXI_AWBURST, S_AXI_AWLOCK, S_AXI_AWCACHE, S_AXI_AWPROT,
        S_AXI_AWQOS, S_AXI_AWROUTE};
    wire [AW_WIDTH-1:0] m_aw_payload;
    wire [W_WIDTH-1:0] s_w_payload = {S_AXI_WDATA, S_AXI_WSTRB, S_AXI_WLAST};
    wire [W_WIDTH-1:0] m_w_payload;
    wire [B_WIDTH-1:0] m_b_payload = {M_AXI_BID, M_AXI_BRESP};
    wire [B_WIDTH-1:0] s_b_payload;
    wire [AR_WIDTH-1:0] s_ar_payload = {S_AXI_ARID, S_AXI_ARADDR, S_AXI_ARLEN,
        S_AXI_ARSIZE, S_AXI_ARBURST, S_AXI_ARLOCK, S_AXI_ARCACHE, S_AXI_ARPROT, S_AXI_ARQOS};
    wire [AR_WIDTH-1:0] m_ar_payload;
    wire [R_WIDTH-1:0] m_r_payload = {M_AXI_RID, M_AXI_RDATA, M_AXI_RRESP, M_AXI_RLAST};
    wire [R_WIDTH-1:0] s_r_payload;
    axi_pingpong_pipeline #(
        .DATA_WIDTH(AW_WIDTH), .STAGES(STAGES),
        .FALL_THROUGH(FALL_THROUGH)
    ) u_aw (
        .clk(clk), .rst_n(rst_n), .in_valid(S_AXI_AWVALID), .in_ready(S_AXI_AWREADY),
        .in_data(s_aw_payload), .out_valid(M_AXI_AWVALID), .out_ready(M_AXI_AWREADY), .out_data(m_aw_payload));
    axi_pingpong_pipeline #(
        .DATA_WIDTH(W_WIDTH), .STAGES(STAGES),
        .FALL_THROUGH(FALL_THROUGH)
    ) u_w (
        .clk(clk), .rst_n(rst_n), .in_valid(S_AXI_WVALID), .in_ready(S_AXI_WREADY),
        .in_data(s_w_payload), .out_valid(M_AXI_WVALID), .out_ready(M_AXI_WREADY), .out_data(m_w_payload));
    axi_pingpong_pipeline #(
        .DATA_WIDTH(B_WIDTH), .STAGES(B_RESPONSE_STAGES),
        .FALL_THROUGH(FALL_THROUGH)
    ) u_b (
        .clk(clk), .rst_n(rst_n), .in_valid(M_AXI_BVALID), .in_ready(M_AXI_BREADY),
        .in_data(m_b_payload), .out_valid(S_AXI_BVALID), .out_ready(S_AXI_BREADY), .out_data(s_b_payload));
    axi_pingpong_pipeline #(
        .DATA_WIDTH(AR_WIDTH), .STAGES(STAGES),
        .FALL_THROUGH(FALL_THROUGH)
    ) u_ar (
        .clk(clk), .rst_n(rst_n), .in_valid(S_AXI_ARVALID), .in_ready(S_AXI_ARREADY),
        .in_data(s_ar_payload), .out_valid(M_AXI_ARVALID), .out_ready(M_AXI_ARREADY), .out_data(m_ar_payload));
    axi_pingpong_pipeline #(
        .DATA_WIDTH(R_WIDTH), .STAGES(R_RESPONSE_STAGES),
        .FALL_THROUGH(FALL_THROUGH)
    ) u_r (
        .clk(clk), .rst_n(rst_n), .in_valid(M_AXI_RVALID), .in_ready(M_AXI_RREADY),
        .in_data(m_r_payload), .out_valid(S_AXI_RVALID), .out_ready(S_AXI_RREADY), .out_data(s_r_payload));
    assign {M_AXI_AWID, M_AXI_AWADDR, M_AXI_AWLEN, M_AXI_AWSIZE, M_AXI_AWBURST,
        M_AXI_AWLOCK, M_AXI_AWCACHE, M_AXI_AWPROT, M_AXI_AWQOS,
        M_AXI_AWROUTE} = m_aw_payload;
    assign {M_AXI_WDATA, M_AXI_WSTRB, M_AXI_WLAST} = m_w_payload;
    assign {S_AXI_BID, S_AXI_BRESP} = s_b_payload;
    assign {M_AXI_ARID, M_AXI_ARADDR, M_AXI_ARLEN, M_AXI_ARSIZE, M_AXI_ARBURST,
        M_AXI_ARLOCK, M_AXI_ARCACHE, M_AXI_ARPROT, M_AXI_ARQOS} = m_ar_payload;
    assign {S_AXI_RID, S_AXI_RDATA, S_AXI_RRESP, S_AXI_RLAST} = s_r_payload;
endmodule
