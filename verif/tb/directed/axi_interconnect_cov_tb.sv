`timescale 1ns/1ps

// 本测试平台直接检查 AXI4-Full 互连。
// 每个地址目标均连接协议响应模型，主设备分别提交 AW 和 W，并在接受前保持读写响应。
module axi_interconnect_cov_tb #(
    parameter bit BUFFERED_CONFIG = 1'b1,
    parameter bit ENABLE_NPU_AXI = 1'b0,
    parameter bit ENABLE_DDR_SIM = 1'b0,
    // 参数默认覆盖 crossbar 两侧各一级 FIFO，也支持分别检查 0、1、2 项深度。
    parameter int AXI_PINGPONG_MASTER_STAGES = BUFFERED_CONFIG ? 1 : 0,
    parameter int AXI_PINGPONG_SLAVE_STAGES = BUFFERED_CONFIG ? 1 : 0
);
    localparam int TARGETS = 7;
    localparam int IMEM_T  = 0;
    localparam int DMEM_T  = 1;
    localparam int DM_T    = 2;
    localparam int APB_T   = 3;
    localparam int CLINT_T = 4;
    localparam int PLIC_T  = 5;
    localparam int NPU_T   = 6;
    // The NPU test uses the real 64-bit DMA/control data contract together
    // with a 64-bit physical-address fabric.  Legacy M0/M1-only variants
    // remain the compact RV32 configuration.
    localparam int C_AXI_DATA_WIDTH = (ENABLE_NPU_AXI || ENABLE_DDR_SIM) ? 64 : 32;
    localparam int C_AXI_ADDR_WIDTH = (ENABLE_NPU_AXI || ENABLE_DDR_SIM) ? 64 : 32;

    localparam logic [C_AXI_ADDR_WIDTH-1:0] IMEM_BASE  = `ITCM_BASE_ADDR;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DMEM_BASE  = `DTCM_BASE_ADDR;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DM_BASE    = `DM_BASE_ADDR;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] APB_BASE   = `APB_BASE_ADDR;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] CLINT_BASE = `CLINT_BASE_ADDR;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] PLIC_BASE  = `PLIC_BASE_ADDR;
    // In the NPU variant, place OM3 above 4 GiB.  A successful access proves
    // that the RV64 physical-address high half reaches the decoder rather
    // than being silently truncated to the legacy 32-bit map.
    localparam logic [C_AXI_ADDR_WIDTH-1:0] NPU_BASE = ENABLE_NPU_AXI ?
        64'h0000_0001_9000_0000 : 32'h9000_0000;
    localparam logic [C_AXI_ADDR_WIDTH-1:0] DDR_BASE = 64'h0000_0010_0000_0000;

    logic clk;
    logic rst_n;
    int pass_count;
    int fail_count;

    always #5 clk = ~clk;

    function automatic logic [C_AXI_DATA_WIDTH-1:0] target_tag(input int target);
        case (target)
            IMEM_T:  target_tag = 64'ha000_0000_a000_0000;
            DMEM_T:  target_tag = 64'hb000_0000_b000_0000;
            DM_T:    target_tag = 64'hc000_0000_c000_0000;
            APB_T:   target_tag = 64'hd000_0000_d000_0000;
            CLINT_T: target_tag = 64'he000_0000_e000_0000;
            PLIC_T:  target_tag = 64'hf000_0000_f000_0000;
            default: target_tag = 64'h9000_0000_9000_0000;
        endcase
    endfunction

    task automatic check32(
        input string label,
        input logic [31:0] expected,
        input logic [31:0] actual
    );
        if (actual === expected) begin
            pass_count++;
        end else begin
            fail_count++;
            $error("%s expected=%08x actual=%08x", label, expected, actual);
        end
    endtask

    task automatic check64(
        input string label,
        input logic [63:0] expected,
        input logic [63:0] actual
    );
        if (actual === expected) begin
            pass_count++;
        end else begin
            fail_count++;
            $error("%s expected=%016x actual=%016x", label, expected, actual);
        end
    endtask

    task automatic check2(
        input string label,
        input logic [1:0] expected,
        input logic [1:0] actual
    );
        if (actual === expected) begin
            pass_count++;
        end else begin
            fail_count++;
            $error("%s expected=%02x actual=%02x", label, expected, actual);
        end
    endtask

    // 主设备零对应只读取指端口。所有默认事务均为单拍 INCR，
    // 但显式驱动 Full 旁带，避免未连接字段掩盖互连实现问题。
    logic [1:0]  m0_arid;
    logic [C_AXI_ADDR_WIDTH-1:0] m0_araddr;
    logic [7:0]  m0_arlen;
    logic [2:0]  m0_arsize;
    logic [1:0]  m0_arburst;
    logic        m0_arlock;
    logic [3:0]  m0_arcache;
    logic [2:0]  m0_arprot;
    logic [3:0]  m0_arqos;
    logic        m0_arvalid;
    wire         m0_arready;
    wire [1:0]   m0_rid;
    wire [C_AXI_DATA_WIDTH-1:0] m0_rdata;
    wire [1:0]   m0_rresp;
    wire         m0_rlast;
    wire         m0_rvalid;
    logic        m0_rready;

    // 主设备一对应数据和系统读写端口。
    logic [1:0]  m1_awid;
    logic [C_AXI_ADDR_WIDTH-1:0] m1_awaddr;
    logic [7:0]  m1_awlen;
    logic [2:0]  m1_awsize;
    logic [1:0]  m1_awburst;
    logic        m1_awlock;
    logic [3:0]  m1_awcache;
    logic [2:0]  m1_awprot;
    logic [3:0]  m1_awqos;
    logic        m1_awvalid;
    wire         m1_awready;
    logic [C_AXI_DATA_WIDTH-1:0] m1_wdata;
    logic [(C_AXI_DATA_WIDTH/8)-1:0] m1_wstrb;
    logic        m1_wlast;
    logic        m1_wvalid;
    wire         m1_wready;
    wire [1:0]   m1_bid;
    wire [1:0]   m1_bresp;
    wire         m1_bvalid;
    logic        m1_bready;
    logic [1:0]  m1_arid;
    logic [C_AXI_ADDR_WIDTH-1:0] m1_araddr;
    logic [7:0]  m1_arlen;
    logic [2:0]  m1_arsize;
    logic [1:0]  m1_arburst;
    logic        m1_arlock;
    logic [3:0]  m1_arcache;
    logic [2:0]  m1_arprot;
    logic [3:0]  m1_arqos;
    logic        m1_arvalid;
    wire         m1_arready;
    wire [1:0]   m1_rid;
    wire [C_AXI_DATA_WIDTH-1:0] m1_rdata;
    wire [1:0]   m1_rresp;
    wire         m1_rlast;
    wire         m1_rvalid;
    logic        m1_rready;

    // NPU DMA master.  The NPU-focused variant of this test drives both the
    // read and write paths and checks that DTCM responses return only here.
    logic [7:0]  m2_awid;
    logic [C_AXI_ADDR_WIDTH-1:0] m2_awaddr;
    logic [7:0]  m2_awlen;
    logic [2:0]  m2_awsize;
    logic [1:0]  m2_awburst;
    logic        m2_awlock;
    logic [3:0]  m2_awcache;
    logic [2:0]  m2_awprot;
    logic [3:0]  m2_awqos;
    logic        m2_awvalid;
    wire         m2_awready;
    logic [63:0] m2_wdata;
    logic [7:0]  m2_wstrb;
    logic        m2_wlast;
    logic        m2_wvalid;
    wire         m2_wready;
    wire [7:0]   m2_bid;
    wire [1:0]   m2_bresp;
    wire         m2_bvalid;
    logic        m2_bready;
    logic [7:0]  m2_arid;
    logic [C_AXI_ADDR_WIDTH-1:0] m2_araddr;
    logic [7:0]  m2_arlen;
    logic [2:0]  m2_arsize;
    logic [1:0]  m2_arburst;
    logic        m2_arlock;
    logic [3:0]  m2_arcache;
    logic [2:0]  m2_arprot;
    logic [3:0]  m2_arqos;
    logic        m2_arvalid;
    wire         m2_arready;
    wire [7:0]   m2_rid;
    wire [63:0]  m2_rdata;
    wire [1:0]   m2_rresp;
    wire         m2_rlast;
    wire         m2_rvalid;
    logic        m2_rready;

    // 从设备编号依次对应 IMEM、DMEM、调试模块、APB、CLINT 和 PLIC。
    logic [C_AXI_DATA_WIDTH-1:0] t_last_wdata [0:TARGETS-1];
    logic [(C_AXI_DATA_WIDTH/8)-1:0] t_last_wstrb [0:TARGETS-1];
    wire [1:0]   t_awid [0:TARGETS-1];
    wire [C_AXI_ADDR_WIDTH-1:0] t_awaddr [0:TARGETS-1];
    wire [7:0]  t_awlen [0:TARGETS-1];
    wire [2:0]  t_awsize [0:TARGETS-1];
    wire [1:0]  t_awburst [0:TARGETS-1];
    wire        t_awlock [0:TARGETS-1];
    wire [3:0]  t_awcache [0:TARGETS-1];
    wire [2:0]  t_awprot [0:TARGETS-1];
    wire [3:0]  t_awqos [0:TARGETS-1];
    wire [TARGETS-1:0] t_awvalid;
    wire [TARGETS-1:0] t_awready;
    wire [C_AXI_DATA_WIDTH-1:0] t_wdata [0:TARGETS-1];
    wire [(C_AXI_DATA_WIDTH/8)-1:0] t_wstrb [0:TARGETS-1];
    wire        t_wlast [0:TARGETS-1];
    wire [TARGETS-1:0] t_wvalid;
    wire [TARGETS-1:0] t_wready;
    wire [1:0] t_bid [0:TARGETS-1];
    logic [1:0] t_bresp [0:TARGETS-1];
    logic [TARGETS-1:0] t_bvalid;
    wire [TARGETS-1:0] t_bready;
    wire [1:0]  t_arid [0:TARGETS-1];
    wire [C_AXI_ADDR_WIDTH-1:0] t_araddr [0:TARGETS-1];
    wire [7:0]  t_arlen [0:TARGETS-1];
    wire [2:0]  t_arsize [0:TARGETS-1];
    wire [1:0]  t_arburst [0:TARGETS-1];
    wire        t_arlock [0:TARGETS-1];
    wire [3:0]  t_arcache [0:TARGETS-1];
    wire [2:0]  t_arprot [0:TARGETS-1];
    wire [3:0]  t_arqos [0:TARGETS-1];
    wire [TARGETS-1:0] t_arvalid;
    wire [TARGETS-1:0] t_arready;
    wire [1:0]   t_rid [0:TARGETS-1];
    logic [C_AXI_DATA_WIDTH-1:0] t_rdata [0:TARGETS-1];
    logic [1:0]  t_rresp [0:TARGETS-1];
    wire         t_rlast [0:TARGETS-1];
    logic [7:0] t_read_remaining [0:TARGETS-1];
    logic [C_AXI_ADDR_WIDTH-1:0] t_read_addr [0:TARGETS-1];
    logic [2:0] t_read_size [0:TARGETS-1];
    logic [TARGETS-1:0] t_rvalid;
    wire [TARGETS-1:0] t_rready;
    logic [TARGETS-1:0] t_error_read;
    logic [TARGETS-1:0] t_error_write;
    logic [TARGETS-1:0] t_aw_seen;
    logic [TARGETS-1:0] t_w_seen;
    logic [31:0] t_ar_count [0:TARGETS-1];
    logic [31:0] t_aw_count [0:TARGETS-1];
    logic [31:0] t_w_count [0:TARGETS-1];

    // 专项次序检查允许每个从设备保存多笔请求，并在全部请求进入互连后统一开放响应。
    // 这样可以直接检查 DMEM、APB、DMEM 请求的读数据、写数据和写响应次序。
    localparam int ORDER_QUEUE_DEPTH = 4;
    logic order_test_mode;
    logic order_read_response_release;
    logic order_write_response_release;
    logic [C_AXI_ADDR_WIDTH-1:0] t_order_ar_queue [0:TARGETS-1][0:ORDER_QUEUE_DEPTH-1];
    logic [1:0] t_order_ar_write_pointer [0:TARGETS-1];
    logic [1:0] t_order_ar_read_pointer [0:TARGETS-1];
    logic [2:0] t_order_ar_pending [0:TARGETS-1];
    logic [2:0] t_order_aw_pending [0:TARGETS-1];
    logic [2:0] t_order_w_pending [0:TARGETS-1];
    integer order_w_sequence_count;
    integer order_w_target [0:4];
    logic [C_AXI_DATA_WIDTH-1:0] order_w_data [0:4];

    for (genvar target = 0; target < TARGETS; target = target + 1) begin : gen_target_ready
        assign t_awready[target] = order_test_mode ? 1'b1 : !t_bvalid[target];
        assign t_wready[target] = order_test_mode ? 1'b1 : !t_bvalid[target];
        assign t_arready[target] = order_test_mode ? 1'b1 : !t_rvalid[target];
        assign t_bid[target] = 2'b00;
        assign t_rid[target] = 2'b00;
        assign t_rlast[target] = order_test_mode || (t_read_remaining[target] == 0);
    end

    // 每个从设备允许 AW 和 W 以任意次序到达，并保持 B 和 R 响应直至互连接受。
    // 不同响应标记用于直接检查返回方向选择。
    integer target_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            t_bvalid <= '0;
            t_rvalid <= '0;
            t_aw_seen <= '0;
            t_w_seen <= '0;
            order_w_sequence_count <= 0;
            for (target_i = 0; target_i < TARGETS; target_i = target_i + 1) begin
                t_bresp[target_i] <= 2'b00;
                t_rdata[target_i] <= '0;
                t_read_remaining[target_i] <= '0;
                t_read_addr[target_i] <= '0;
                t_read_size[target_i] <= '0;
                t_rresp[target_i] <= 2'b00;
                t_ar_count[target_i] <= '0;
                t_aw_count[target_i] <= '0;
                t_w_count[target_i] <= '0;
                t_order_ar_write_pointer[target_i] <= '0;
                t_order_ar_read_pointer[target_i] <= '0;
                t_order_ar_pending[target_i] <= '0;
                t_order_aw_pending[target_i] <= '0;
                t_order_w_pending[target_i] <= '0;
            end
        end else begin
            if (order_test_mode) begin
                for (target_i = 0; target_i < TARGETS; target_i = target_i + 1) begin
                    if (t_bvalid[target_i] && t_bready[target_i]) begin
                        t_bvalid[target_i] <= 1'b0;
                    end
                    if (t_awvalid[target_i] && t_awready[target_i]) begin
                        t_order_aw_pending[target_i] <=
                            t_order_aw_pending[target_i] + 1'b1;
                        t_aw_count[target_i] <= t_aw_count[target_i] + 1'b1;
                    end
                    if (t_wvalid[target_i] && t_wready[target_i]) begin
                        t_order_w_pending[target_i] <=
                            t_order_w_pending[target_i] + 1'b1;
                        t_w_count[target_i] <= t_w_count[target_i] + 1'b1;
                        if (order_w_sequence_count < 5) begin
                            order_w_target[order_w_sequence_count] <= target_i;
                            order_w_data[order_w_sequence_count] <= t_wdata[target_i];
                            order_w_sequence_count <= order_w_sequence_count + 1;
                        end
                    end
                    if (!t_bvalid[target_i] && order_write_response_release &&
                        (t_order_aw_pending[target_i] != 0) &&
                        (t_order_w_pending[target_i] != 0)) begin
                        t_bvalid[target_i] <= 1'b1;
                        t_bresp[target_i] <=
                            t_error_write[target_i] ? 2'b10 : 2'b00;
                        t_order_aw_pending[target_i] <=
                            t_order_aw_pending[target_i] - 1'b1;
                        t_order_w_pending[target_i] <=
                            t_order_w_pending[target_i] - 1'b1;
                    end
                    if (t_rvalid[target_i] && t_rready[target_i]) begin
                        t_rvalid[target_i] <= 1'b0;
                    end
                    if (t_arvalid[target_i] && t_arready[target_i]) begin
                        t_order_ar_queue[target_i]
                            [t_order_ar_write_pointer[target_i]] <= t_araddr[target_i];
                        t_order_ar_write_pointer[target_i] <=
                            t_order_ar_write_pointer[target_i] + 1'b1;
                        t_order_ar_pending[target_i] <=
                            t_order_ar_pending[target_i] + 1'b1;
                        t_ar_count[target_i] <= t_ar_count[target_i] + 1'b1;
                    end
                    if (!t_rvalid[target_i] && order_read_response_release &&
                        (t_order_ar_pending[target_i] != 0)) begin
                        t_rvalid[target_i] <= 1'b1;
                        t_rdata[target_i] <= target_tag(target_i) ^
                            t_order_ar_queue[target_i]
                                [t_order_ar_read_pointer[target_i]];
                        t_rresp[target_i] <=
                            t_error_read[target_i] ? 2'b10 : 2'b00;
                        t_order_ar_read_pointer[target_i] <=
                            t_order_ar_read_pointer[target_i] + 1'b1;
                        t_order_ar_pending[target_i] <=
                            t_order_ar_pending[target_i] - 1'b1;
                    end
                end
            end else begin
                for (target_i = 0; target_i < TARGETS; target_i = target_i + 1) begin
                    if (t_bvalid[target_i] && t_bready[target_i]) begin
                        t_bvalid[target_i] <= 1'b0;
                        t_aw_seen[target_i] <= 1'b0;
                        t_w_seen[target_i] <= 1'b0;
                    end
                    if (t_awvalid[target_i] && t_awready[target_i]) begin
                        t_aw_seen[target_i] <= 1'b1;
                        t_aw_count[target_i] <= t_aw_count[target_i] + 1'b1;
                    end
                    if (t_wvalid[target_i] && t_wready[target_i]) begin
                        t_last_wdata[target_i] <= t_wdata[target_i];
                        t_last_wstrb[target_i] <= t_wstrb[target_i];
                        t_w_seen[target_i] <= t_wlast[target_i];
                        t_w_count[target_i] <= t_w_count[target_i] + 1'b1;
                    end
                    if (!t_bvalid[target_i] &&
                        (t_aw_seen[target_i] ||
                         (t_awvalid[target_i] && t_awready[target_i])) &&
                        (t_w_seen[target_i] ||
                         (t_wvalid[target_i] && t_wready[target_i] && t_wlast[target_i]))) begin
                        t_bvalid[target_i] <= 1'b1;
                        t_bresp[target_i] <=
                            t_error_write[target_i] ? 2'b10 : 2'b00;
                    end
                    if (t_rvalid[target_i] && t_rready[target_i]) begin
                        if (t_read_remaining[target_i] != 0) begin
                            t_read_remaining[target_i] <= t_read_remaining[target_i] - 1'b1;
                            t_read_addr[target_i] <= t_read_addr[target_i] + (C_AXI_ADDR_WIDTH'(1) << t_read_size[target_i]);
                            t_rdata[target_i] <= target_tag(target_i) ^
                                (t_read_addr[target_i] + (C_AXI_ADDR_WIDTH'(1) << t_read_size[target_i]));
                        end else begin
                            t_rvalid[target_i] <= 1'b0;
                        end
                    end
                    if (t_arvalid[target_i] && t_arready[target_i]) begin
                        t_rvalid[target_i] <= 1'b1;
                        t_read_remaining[target_i] <= t_arlen[target_i];
                        t_read_addr[target_i] <= t_araddr[target_i];
                        t_read_size[target_i] <= t_arsize[target_i];
                        t_rdata[target_i] <=
                            target_tag(target_i) ^ t_araddr[target_i];
                        t_rresp[target_i] <=
                            t_error_read[target_i] ? 2'b10 : 2'b00;
                        t_ar_count[target_i] <= t_ar_count[target_i] + 1'b1;
                    end
                end
            end
        end
    end

    // Same native ID8 FIFO/ID-retention boundary used by alkaid_soc_top.
    wire [1:0] m2_link_awid;
    wire [63:0] m2_link_awaddr;
    wire [7:0] m2_link_awlen;
    wire [2:0] m2_link_awsize;
    wire [1:0] m2_link_awburst;
    wire m2_link_awlock;
    wire [3:0] m2_link_awcache;
    wire [2:0] m2_link_awprot;
    wire [3:0] m2_link_awqos;
    wire m2_link_awvalid;
    wire m2_link_awready;
    wire [63:0] m2_link_wdata;
    wire [7:0] m2_link_wstrb;
    wire m2_link_wlast;
    wire m2_link_wvalid;
    wire m2_link_wready;
    wire [1:0] m2_link_bid;
    wire [1:0] m2_link_bresp;
    wire m2_link_bvalid;
    wire m2_link_bready;
    wire [1:0] m2_link_arid;
    wire [63:0] m2_link_araddr;
    wire [7:0] m2_link_arlen;
    wire [2:0] m2_link_arsize;
    wire [1:0] m2_link_arburst;
    wire m2_link_arlock;
    wire [3:0] m2_link_arcache;
    wire [2:0] m2_link_arprot;
    wire [3:0] m2_link_arqos;
    wire m2_link_arvalid;
    wire m2_link_arready;
    wire [1:0] m2_link_rid;
    wire [63:0] m2_link_rdata;
    wire [1:0] m2_link_rresp;
    wire m2_link_rlast;
    wire m2_link_rvalid;
    wire m2_link_rready;
    npu_axi_master_boundary #(.STAGES(AXI_PINGPONG_MASTER_STAGES)) npu_boundary (
        .clk(clk), .rst_n(rst_n),
        .S_AXI_AWID(m2_awid),
        .M_AXI_AWID(m2_link_awid),
        .S_AXI_AWADDR(m2_awaddr),
        .M_AXI_AWADDR(m2_link_awaddr),
        .S_AXI_AWLEN(m2_awlen),
        .M_AXI_AWLEN(m2_link_awlen),
        .S_AXI_AWSIZE(m2_awsize),
        .M_AXI_AWSIZE(m2_link_awsize),
        .S_AXI_AWBURST(m2_awburst),
        .M_AXI_AWBURST(m2_link_awburst),
        .S_AXI_AWLOCK(m2_awlock),
        .M_AXI_AWLOCK(m2_link_awlock),
        .S_AXI_AWCACHE(m2_awcache),
        .M_AXI_AWCACHE(m2_link_awcache),
        .S_AXI_AWPROT(m2_awprot),
        .M_AXI_AWPROT(m2_link_awprot),
        .S_AXI_AWQOS(m2_awqos),
        .M_AXI_AWQOS(m2_link_awqos),
        .S_AXI_AWVALID(m2_awvalid),
        .M_AXI_AWVALID(m2_link_awvalid),
        .S_AXI_AWREADY(m2_awready),
        .M_AXI_AWREADY(m2_link_awready),
        .S_AXI_WDATA(m2_wdata),
        .M_AXI_WDATA(m2_link_wdata),
        .S_AXI_WSTRB(m2_wstrb),
        .M_AXI_WSTRB(m2_link_wstrb),
        .S_AXI_WLAST(m2_wlast),
        .M_AXI_WLAST(m2_link_wlast),
        .S_AXI_WVALID(m2_wvalid),
        .M_AXI_WVALID(m2_link_wvalid),
        .S_AXI_WREADY(m2_wready),
        .M_AXI_WREADY(m2_link_wready),
        .S_AXI_BID(m2_bid),
        .M_AXI_BID(m2_link_bid),
        .S_AXI_BRESP(m2_bresp),
        .M_AXI_BRESP(m2_link_bresp),
        .S_AXI_BVALID(m2_bvalid),
        .M_AXI_BVALID(m2_link_bvalid),
        .S_AXI_BREADY(m2_bready),
        .M_AXI_BREADY(m2_link_bready),
        .S_AXI_ARID(m2_arid),
        .M_AXI_ARID(m2_link_arid),
        .S_AXI_ARADDR(m2_araddr),
        .M_AXI_ARADDR(m2_link_araddr),
        .S_AXI_ARLEN(m2_arlen),
        .M_AXI_ARLEN(m2_link_arlen),
        .S_AXI_ARSIZE(m2_arsize),
        .M_AXI_ARSIZE(m2_link_arsize),
        .S_AXI_ARBURST(m2_arburst),
        .M_AXI_ARBURST(m2_link_arburst),
        .S_AXI_ARLOCK(m2_arlock),
        .M_AXI_ARLOCK(m2_link_arlock),
        .S_AXI_ARCACHE(m2_arcache),
        .M_AXI_ARCACHE(m2_link_arcache),
        .S_AXI_ARPROT(m2_arprot),
        .M_AXI_ARPROT(m2_link_arprot),
        .S_AXI_ARQOS(m2_arqos),
        .M_AXI_ARQOS(m2_link_arqos),
        .S_AXI_ARVALID(m2_arvalid),
        .M_AXI_ARVALID(m2_link_arvalid),
        .S_AXI_ARREADY(m2_arready),
        .M_AXI_ARREADY(m2_link_arready),
        .S_AXI_RID(m2_rid),
        .M_AXI_RID(m2_link_rid),
        .S_AXI_RDATA(m2_rdata),
        .M_AXI_RDATA(m2_link_rdata),
        .S_AXI_RRESP(m2_rresp),
        .M_AXI_RRESP(m2_link_rresp),
        .S_AXI_RLAST(m2_rlast),
        .M_AXI_RLAST(m2_link_rlast),
        .S_AXI_RVALID(m2_rvalid),
        .M_AXI_RVALID(m2_link_rvalid),
        .S_AXI_RREADY(m2_rready),
        .M_AXI_RREADY(m2_link_rready)
    );

    axi_interconnect #(
        .C_AXI_DATA_WIDTH(C_AXI_DATA_WIDTH),
        .C_AXI_ADDR_WIDTH(C_AXI_ADDR_WIDTH),
        .AXI_PINGPONG_MASTER_STAGES(AXI_PINGPONG_MASTER_STAGES),
        .AXI_PINGPONG_SLAVE_STAGES (AXI_PINGPONG_SLAVE_STAGES),
        .ENABLE_DCACHE(BUFFERED_CONFIG),
        .DCACHE_ENTRIES(4),
        .ENABLE_NPU_AXI(ENABLE_NPU_AXI),
        .NPU_BASE_ADDR(NPU_BASE),
        .ENABLE_DDR_SIM(ENABLE_DDR_SIM),
        .DDR_SIM_BASE_ADDR(DDR_BASE),
        .DDR_SIM_SIZE_BYTES(64'd16 * 1024 * 1024 * 1024),
        .DDR_SIM_T_RCD(3), .DDR_SIM_T_CL(2), .DDR_SIM_T_RP(4)
    ) dut (
        .clk,
        .rst_n,
        .M0_AXI_ARID(m0_arid),
        .M0_AXI_ARADDR(m0_araddr),
        .M0_AXI_ARLEN(m0_arlen), .M0_AXI_ARSIZE(m0_arsize),
        .M0_AXI_ARBURST(m0_arburst), .M0_AXI_ARLOCK(m0_arlock),
        .M0_AXI_ARCACHE(m0_arcache), .M0_AXI_ARQOS(m0_arqos),
        .M0_AXI_ARPROT(m0_arprot),
        .M0_AXI_ARVALID(m0_arvalid),
        .M0_AXI_ARREADY(m0_arready),
        .M0_AXI_RID(m0_rid), .M0_AXI_RDATA(m0_rdata),
        .M0_AXI_RRESP(m0_rresp),
        .M0_AXI_RLAST(m0_rlast),
        .M0_AXI_RVALID(m0_rvalid),
        .M0_AXI_RREADY(m0_rready),
        .M1_AXI_AWID(m1_awid), .M1_AXI_AWADDR(m1_awaddr),
        .M1_AXI_AWLEN(m1_awlen), .M1_AXI_AWSIZE(m1_awsize),
        .M1_AXI_AWBURST(m1_awburst), .M1_AXI_AWLOCK(m1_awlock),
        .M1_AXI_AWCACHE(m1_awcache), .M1_AXI_AWQOS(m1_awqos),
        .M1_AXI_AWPROT(m1_awprot),
        .M1_AXI_AWVALID(m1_awvalid),
        .M1_AXI_AWREADY(m1_awready),
        .M1_AXI_WDATA(m1_wdata), .M1_AXI_WLAST(m1_wlast),
        .M1_AXI_WSTRB(m1_wstrb),
        .M1_AXI_WVALID(m1_wvalid),
        .M1_AXI_WREADY(m1_wready),
        .M1_AXI_BID(m1_bid), .M1_AXI_BRESP(m1_bresp),
        .M1_AXI_BVALID(m1_bvalid),
        .M1_AXI_BREADY(m1_bready),
        .M1_AXI_ARID(m1_arid), .M1_AXI_ARADDR(m1_araddr),
        .M1_AXI_ARLEN(m1_arlen), .M1_AXI_ARSIZE(m1_arsize),
        .M1_AXI_ARBURST(m1_arburst), .M1_AXI_ARLOCK(m1_arlock),
        .M1_AXI_ARCACHE(m1_arcache), .M1_AXI_ARQOS(m1_arqos),
        .M1_AXI_ARPROT(m1_arprot),
        .M1_AXI_ARVALID(m1_arvalid),
        .M1_AXI_ARREADY(m1_arready),
        .M1_AXI_RID(m1_rid), .M1_AXI_RDATA(m1_rdata),
        .M1_AXI_RRESP(m1_rresp),
        .M1_AXI_RLAST(m1_rlast),
        .M1_AXI_RVALID(m1_rvalid),
        .M1_AXI_RREADY(m1_rready),
        .M2_AXI_AWID(m2_link_awid), .M2_AXI_AWADDR(m2_link_awaddr),
        .M2_AXI_AWLEN(m2_link_awlen), .M2_AXI_AWSIZE(m2_link_awsize),
        .M2_AXI_AWBURST(m2_link_awburst), .M2_AXI_AWLOCK(m2_link_awlock),
        .M2_AXI_AWCACHE(m2_link_awcache), .M2_AXI_AWQOS(m2_link_awqos),
        .M2_AXI_AWPROT(m2_link_awprot),
        .M2_AXI_AWVALID(m2_link_awvalid), .M2_AXI_AWREADY(m2_link_awready),
        .M2_AXI_WDATA(m2_link_wdata), .M2_AXI_WLAST(m2_link_wlast),
        .M2_AXI_WSTRB(m2_link_wstrb), .M2_AXI_WVALID(m2_link_wvalid),
        .M2_AXI_WREADY(m2_link_wready), .M2_AXI_BID(m2_link_bid),
        .M2_AXI_BRESP(m2_link_bresp), .M2_AXI_BVALID(m2_link_bvalid),
        .M2_AXI_BREADY(m2_link_bready),
        .M2_AXI_ARID(m2_link_arid), .M2_AXI_ARADDR(m2_link_araddr),
        .M2_AXI_ARLEN(m2_link_arlen), .M2_AXI_ARSIZE(m2_link_arsize),
        .M2_AXI_ARBURST(m2_link_arburst), .M2_AXI_ARLOCK(m2_link_arlock),
        .M2_AXI_ARCACHE(m2_link_arcache), .M2_AXI_ARQOS(m2_link_arqos),
        .M2_AXI_ARPROT(m2_link_arprot),
        .M2_AXI_ARVALID(m2_link_arvalid), .M2_AXI_ARREADY(m2_link_arready),
        .M2_AXI_RID(m2_link_rid), .M2_AXI_RDATA(m2_link_rdata),
        .M2_AXI_RRESP(m2_link_rresp), .M2_AXI_RLAST(m2_link_rlast),
        .M2_AXI_RVALID(m2_link_rvalid), .M2_AXI_RREADY(m2_link_rready),
        .OM0_AXI_ACLK(),
        .OM0_AXI_ARESETN(),
        .OM0_AXI_AWID(t_awid[APB_T]), .OM0_AXI_AWADDR(t_awaddr[APB_T]),
        .OM0_AXI_AWLEN(t_awlen[APB_T]), .OM0_AXI_AWSIZE(t_awsize[APB_T]),
        .OM0_AXI_AWBURST(t_awburst[APB_T]), .OM0_AXI_AWLOCK(t_awlock[APB_T]),
        .OM0_AXI_AWCACHE(t_awcache[APB_T]), .OM0_AXI_AWQOS(t_awqos[APB_T]),
        .OM0_AXI_AWPROT(t_awprot[APB_T]),
        .OM0_AXI_AWVALID(t_awvalid[APB_T]),
        .OM0_AXI_AWREADY(t_awready[APB_T]),
        .OM0_AXI_WDATA(t_wdata[APB_T]), .OM0_AXI_WLAST(t_wlast[APB_T]),
        .OM0_AXI_WSTRB(t_wstrb[APB_T]),
        .OM0_AXI_WVALID(t_wvalid[APB_T]),
        .OM0_AXI_WREADY(t_wready[APB_T]),
        .OM0_AXI_BID(t_bid[APB_T]), .OM0_AXI_BRESP(t_bresp[APB_T]),
        .OM0_AXI_BVALID(t_bvalid[APB_T]),
        .OM0_AXI_BREADY(t_bready[APB_T]),
        .OM0_AXI_ARID(t_arid[APB_T]), .OM0_AXI_ARADDR(t_araddr[APB_T]),
        .OM0_AXI_ARLEN(t_arlen[APB_T]), .OM0_AXI_ARSIZE(t_arsize[APB_T]),
        .OM0_AXI_ARBURST(t_arburst[APB_T]), .OM0_AXI_ARLOCK(t_arlock[APB_T]),
        .OM0_AXI_ARCACHE(t_arcache[APB_T]), .OM0_AXI_ARQOS(t_arqos[APB_T]),
        .OM0_AXI_ARPROT(t_arprot[APB_T]),
        .OM0_AXI_ARVALID(t_arvalid[APB_T]),
        .OM0_AXI_ARREADY(t_arready[APB_T]),
        .OM0_AXI_RID(t_rid[APB_T]), .OM0_AXI_RDATA(t_rdata[APB_T]),
        .OM0_AXI_RRESP(t_rresp[APB_T]),
        .OM0_AXI_RLAST(t_rlast[APB_T]),
        .OM0_AXI_RVALID(t_rvalid[APB_T]),
        .OM0_AXI_RREADY(t_rready[APB_T]),
        .OM1_AXI_ACLK(),
        .OM1_AXI_ARESETN(),
        .OM1_AXI_AWID(t_awid[CLINT_T]), .OM1_AXI_AWADDR(t_awaddr[CLINT_T]),
        .OM1_AXI_AWLEN(t_awlen[CLINT_T]), .OM1_AXI_AWSIZE(t_awsize[CLINT_T]),
        .OM1_AXI_AWBURST(t_awburst[CLINT_T]), .OM1_AXI_AWLOCK(t_awlock[CLINT_T]),
        .OM1_AXI_AWCACHE(t_awcache[CLINT_T]), .OM1_AXI_AWQOS(t_awqos[CLINT_T]),
        .OM1_AXI_AWPROT(t_awprot[CLINT_T]),
        .OM1_AXI_AWVALID(t_awvalid[CLINT_T]),
        .OM1_AXI_AWREADY(t_awready[CLINT_T]),
        .OM1_AXI_WDATA(t_wdata[CLINT_T]), .OM1_AXI_WLAST(t_wlast[CLINT_T]),
        .OM1_AXI_WSTRB(t_wstrb[CLINT_T]),
        .OM1_AXI_WVALID(t_wvalid[CLINT_T]),
        .OM1_AXI_WREADY(t_wready[CLINT_T]),
        .OM1_AXI_BID(t_bid[CLINT_T]), .OM1_AXI_BRESP(t_bresp[CLINT_T]),
        .OM1_AXI_BVALID(t_bvalid[CLINT_T]),
        .OM1_AXI_BREADY(t_bready[CLINT_T]),
        .OM1_AXI_ARID(t_arid[CLINT_T]), .OM1_AXI_ARADDR(t_araddr[CLINT_T]),
        .OM1_AXI_ARLEN(t_arlen[CLINT_T]), .OM1_AXI_ARSIZE(t_arsize[CLINT_T]),
        .OM1_AXI_ARBURST(t_arburst[CLINT_T]), .OM1_AXI_ARLOCK(t_arlock[CLINT_T]),
        .OM1_AXI_ARCACHE(t_arcache[CLINT_T]), .OM1_AXI_ARQOS(t_arqos[CLINT_T]),
        .OM1_AXI_ARPROT(t_arprot[CLINT_T]),
        .OM1_AXI_ARVALID(t_arvalid[CLINT_T]),
        .OM1_AXI_ARREADY(t_arready[CLINT_T]),
        .OM1_AXI_RID(t_rid[CLINT_T]), .OM1_AXI_RDATA(t_rdata[CLINT_T]),
        .OM1_AXI_RRESP(t_rresp[CLINT_T]),
        .OM1_AXI_RLAST(t_rlast[CLINT_T]),
        .OM1_AXI_RVALID(t_rvalid[CLINT_T]),
        .OM1_AXI_RREADY(t_rready[CLINT_T]),
        .OM2_AXI_ACLK(),
        .OM2_AXI_ARESETN(),
        .OM2_AXI_AWID(t_awid[PLIC_T]), .OM2_AXI_AWADDR(t_awaddr[PLIC_T]),
        .OM2_AXI_AWLEN(t_awlen[PLIC_T]), .OM2_AXI_AWSIZE(t_awsize[PLIC_T]),
        .OM2_AXI_AWBURST(t_awburst[PLIC_T]), .OM2_AXI_AWLOCK(t_awlock[PLIC_T]),
        .OM2_AXI_AWCACHE(t_awcache[PLIC_T]), .OM2_AXI_AWQOS(t_awqos[PLIC_T]),
        .OM2_AXI_AWPROT(t_awprot[PLIC_T]),
        .OM2_AXI_AWVALID(t_awvalid[PLIC_T]),
        .OM2_AXI_AWREADY(t_awready[PLIC_T]),
        .OM2_AXI_WDATA(t_wdata[PLIC_T]), .OM2_AXI_WLAST(t_wlast[PLIC_T]),
        .OM2_AXI_WSTRB(t_wstrb[PLIC_T]),
        .OM2_AXI_WVALID(t_wvalid[PLIC_T]),
        .OM2_AXI_WREADY(t_wready[PLIC_T]),
        .OM2_AXI_BID(t_bid[PLIC_T]), .OM2_AXI_BRESP(t_bresp[PLIC_T]),
        .OM2_AXI_BVALID(t_bvalid[PLIC_T]),
        .OM2_AXI_BREADY(t_bready[PLIC_T]),
        .OM2_AXI_ARID(t_arid[PLIC_T]), .OM2_AXI_ARADDR(t_araddr[PLIC_T]),
        .OM2_AXI_ARLEN(t_arlen[PLIC_T]), .OM2_AXI_ARSIZE(t_arsize[PLIC_T]),
        .OM2_AXI_ARBURST(t_arburst[PLIC_T]), .OM2_AXI_ARLOCK(t_arlock[PLIC_T]),
        .OM2_AXI_ARCACHE(t_arcache[PLIC_T]), .OM2_AXI_ARQOS(t_arqos[PLIC_T]),
        .OM2_AXI_ARPROT(t_arprot[PLIC_T]),
        .OM2_AXI_ARVALID(t_arvalid[PLIC_T]),
        .OM2_AXI_ARREADY(t_arready[PLIC_T]),
        .OM2_AXI_RID(t_rid[PLIC_T]), .OM2_AXI_RDATA(t_rdata[PLIC_T]),
        .OM2_AXI_RRESP(t_rresp[PLIC_T]),
        .OM2_AXI_RLAST(t_rlast[PLIC_T]),
        .OM2_AXI_RVALID(t_rvalid[PLIC_T]),
        .OM2_AXI_RREADY(t_rready[PLIC_T]),
        .OM3_AXI_ACLK(),
        .OM3_AXI_ARESETN(),
        .OM3_AXI_AWID(t_awid[NPU_T]), .OM3_AXI_AWADDR(t_awaddr[NPU_T]),
        .OM3_AXI_AWLEN(t_awlen[NPU_T]), .OM3_AXI_AWSIZE(t_awsize[NPU_T]),
        .OM3_AXI_AWBURST(t_awburst[NPU_T]), .OM3_AXI_AWLOCK(t_awlock[NPU_T]),
        .OM3_AXI_AWCACHE(t_awcache[NPU_T]), .OM3_AXI_AWQOS(t_awqos[NPU_T]),
        .OM3_AXI_AWPROT(t_awprot[NPU_T]), .OM3_AXI_AWVALID(t_awvalid[NPU_T]),
        .OM3_AXI_AWREADY(t_awready[NPU_T]),
        .OM3_AXI_WDATA(t_wdata[NPU_T]), .OM3_AXI_WLAST(t_wlast[NPU_T]),
        .OM3_AXI_WSTRB(t_wstrb[NPU_T]), .OM3_AXI_WVALID(t_wvalid[NPU_T]),
        .OM3_AXI_WREADY(t_wready[NPU_T]), .OM3_AXI_BID(t_bid[NPU_T]),
        .OM3_AXI_BRESP(t_bresp[NPU_T]), .OM3_AXI_BVALID(t_bvalid[NPU_T]),
        .OM3_AXI_BREADY(t_bready[NPU_T]),
        .OM3_AXI_ARID(t_arid[NPU_T]), .OM3_AXI_ARADDR(t_araddr[NPU_T]),
        .OM3_AXI_ARLEN(t_arlen[NPU_T]), .OM3_AXI_ARSIZE(t_arsize[NPU_T]),
        .OM3_AXI_ARBURST(t_arburst[NPU_T]), .OM3_AXI_ARLOCK(t_arlock[NPU_T]),
        .OM3_AXI_ARCACHE(t_arcache[NPU_T]), .OM3_AXI_ARQOS(t_arqos[NPU_T]),
        .OM3_AXI_ARPROT(t_arprot[NPU_T]), .OM3_AXI_ARVALID(t_arvalid[NPU_T]),
        .OM3_AXI_ARREADY(t_arready[NPU_T]), .OM3_AXI_RID(t_rid[NPU_T]),
        .OM3_AXI_RDATA(t_rdata[NPU_T]), .OM3_AXI_RRESP(t_rresp[NPU_T]),
        .OM3_AXI_RLAST(t_rlast[NPU_T]), .OM3_AXI_RVALID(t_rvalid[NPU_T]),
        .OM3_AXI_RREADY(t_rready[NPU_T]),
        .IMEM_AXI_AWID(t_awid[IMEM_T]), .IMEM_AXI_AWADDR(t_awaddr[IMEM_T]),
        .IMEM_AXI_AWLEN(t_awlen[IMEM_T]), .IMEM_AXI_AWSIZE(t_awsize[IMEM_T]),
        .IMEM_AXI_AWBURST(t_awburst[IMEM_T]), .IMEM_AXI_AWLOCK(t_awlock[IMEM_T]),
        .IMEM_AXI_AWCACHE(t_awcache[IMEM_T]), .IMEM_AXI_AWQOS(t_awqos[IMEM_T]),
        .IMEM_AXI_AWPROT(t_awprot[IMEM_T]),
        .IMEM_AXI_AWVALID(t_awvalid[IMEM_T]),
        .IMEM_AXI_AWREADY(t_awready[IMEM_T]),
        .IMEM_AXI_WDATA(t_wdata[IMEM_T]), .IMEM_AXI_WLAST(t_wlast[IMEM_T]),
        .IMEM_AXI_WSTRB(t_wstrb[IMEM_T]),
        .IMEM_AXI_WVALID(t_wvalid[IMEM_T]),
        .IMEM_AXI_WREADY(t_wready[IMEM_T]),
        .IMEM_AXI_BID(t_bid[IMEM_T]), .IMEM_AXI_BRESP(t_bresp[IMEM_T]),
        .IMEM_AXI_BVALID(t_bvalid[IMEM_T]),
        .IMEM_AXI_BREADY(t_bready[IMEM_T]),
        .IMEM_AXI_ARID(t_arid[IMEM_T]), .IMEM_AXI_ARADDR(t_araddr[IMEM_T]),
        .IMEM_AXI_ARLEN(t_arlen[IMEM_T]), .IMEM_AXI_ARSIZE(t_arsize[IMEM_T]),
        .IMEM_AXI_ARBURST(t_arburst[IMEM_T]), .IMEM_AXI_ARLOCK(t_arlock[IMEM_T]),
        .IMEM_AXI_ARCACHE(t_arcache[IMEM_T]), .IMEM_AXI_ARQOS(t_arqos[IMEM_T]),
        .IMEM_AXI_ARPROT(t_arprot[IMEM_T]),
        .IMEM_AXI_ARVALID(t_arvalid[IMEM_T]),
        .IMEM_AXI_ARREADY(t_arready[IMEM_T]),
        .IMEM_AXI_RID(t_rid[IMEM_T]), .IMEM_AXI_RDATA(t_rdata[IMEM_T]),
        .IMEM_AXI_RRESP(t_rresp[IMEM_T]),
        .IMEM_AXI_RLAST(t_rlast[IMEM_T]),
        .IMEM_AXI_RVALID(t_rvalid[IMEM_T]),
        .IMEM_AXI_RREADY(t_rready[IMEM_T]),
        .IMEM_AXI_RDATA_RAW(t_rdata[IMEM_T]),
        .IMEM_AXI_RDATA_FIFO_HEAD({C_AXI_DATA_WIDTH{1'b0}}),
        .IMEM_AXI_RDATA_FIFO_NONEMPTY(1'b0),
        .DMEM_AXI_AWID(t_awid[DMEM_T]), .DMEM_AXI_AWADDR(t_awaddr[DMEM_T]),
        .DMEM_AXI_AWLEN(t_awlen[DMEM_T]), .DMEM_AXI_AWSIZE(t_awsize[DMEM_T]),
        .DMEM_AXI_AWBURST(t_awburst[DMEM_T]), .DMEM_AXI_AWLOCK(t_awlock[DMEM_T]),
        .DMEM_AXI_AWCACHE(t_awcache[DMEM_T]), .DMEM_AXI_AWQOS(t_awqos[DMEM_T]),
        .DMEM_AXI_AWPROT(t_awprot[DMEM_T]),
        .DMEM_AXI_AWVALID(t_awvalid[DMEM_T]),
        .DMEM_AXI_AWREADY(t_awready[DMEM_T]),
        .DMEM_AXI_WDATA(t_wdata[DMEM_T]), .DMEM_AXI_WLAST(t_wlast[DMEM_T]),
        .DMEM_AXI_WSTRB(t_wstrb[DMEM_T]),
        .DMEM_AXI_WVALID(t_wvalid[DMEM_T]),
        .DMEM_AXI_WREADY(t_wready[DMEM_T]),
        .DMEM_AXI_BID(t_bid[DMEM_T]), .DMEM_AXI_BRESP(t_bresp[DMEM_T]),
        .DMEM_AXI_BVALID(t_bvalid[DMEM_T]),
        .DMEM_AXI_BREADY(t_bready[DMEM_T]),
        .DMEM_AXI_ARID(t_arid[DMEM_T]), .DMEM_AXI_ARADDR(t_araddr[DMEM_T]),
        .DMEM_AXI_ARLEN(t_arlen[DMEM_T]), .DMEM_AXI_ARSIZE(t_arsize[DMEM_T]),
        .DMEM_AXI_ARBURST(t_arburst[DMEM_T]), .DMEM_AXI_ARLOCK(t_arlock[DMEM_T]),
        .DMEM_AXI_ARCACHE(t_arcache[DMEM_T]), .DMEM_AXI_ARQOS(t_arqos[DMEM_T]),
        .DMEM_AXI_ARPROT(t_arprot[DMEM_T]),
        .DMEM_AXI_ARVALID(t_arvalid[DMEM_T]),
        .DMEM_AXI_ARREADY(t_arready[DMEM_T]),
        .DMEM_AXI_RID(t_rid[DMEM_T]), .DMEM_AXI_RDATA(t_rdata[DMEM_T]),
        .DMEM_AXI_RRESP(t_rresp[DMEM_T]),
        .DMEM_AXI_RLAST(t_rlast[DMEM_T]),
        .DMEM_AXI_RVALID(t_rvalid[DMEM_T]),
        .DMEM_AXI_RREADY(t_rready[DMEM_T]),
        .DM_AXI_AWID(t_awid[DM_T]), .DM_AXI_AWADDR(t_awaddr[DM_T]),
        .DM_AXI_AWLEN(t_awlen[DM_T]), .DM_AXI_AWSIZE(t_awsize[DM_T]),
        .DM_AXI_AWBURST(t_awburst[DM_T]), .DM_AXI_AWLOCK(t_awlock[DM_T]),
        .DM_AXI_AWCACHE(t_awcache[DM_T]), .DM_AXI_AWQOS(t_awqos[DM_T]),
        .DM_AXI_AWPROT(t_awprot[DM_T]),
        .DM_AXI_AWVALID(t_awvalid[DM_T]),
        .DM_AXI_AWREADY(t_awready[DM_T]),
        .DM_AXI_WDATA(t_wdata[DM_T]), .DM_AXI_WLAST(t_wlast[DM_T]),
        .DM_AXI_WSTRB(t_wstrb[DM_T]),
        .DM_AXI_WVALID(t_wvalid[DM_T]),
        .DM_AXI_WREADY(t_wready[DM_T]),
        .DM_AXI_BID(t_bid[DM_T]), .DM_AXI_BRESP(t_bresp[DM_T]),
        .DM_AXI_BVALID(t_bvalid[DM_T]),
        .DM_AXI_BREADY(t_bready[DM_T]),
        .DM_AXI_ARID(t_arid[DM_T]), .DM_AXI_ARADDR(t_araddr[DM_T]),
        .DM_AXI_ARLEN(t_arlen[DM_T]), .DM_AXI_ARSIZE(t_arsize[DM_T]),
        .DM_AXI_ARBURST(t_arburst[DM_T]), .DM_AXI_ARLOCK(t_arlock[DM_T]),
        .DM_AXI_ARCACHE(t_arcache[DM_T]), .DM_AXI_ARQOS(t_arqos[DM_T]),
        .DM_AXI_ARPROT(t_arprot[DM_T]),
        .DM_AXI_ARVALID(t_arvalid[DM_T]),
        .DM_AXI_ARREADY(t_arready[DM_T]),
        .DM_AXI_RID(t_rid[DM_T]), .DM_AXI_RDATA(t_rdata[DM_T]),
        .DM_AXI_RRESP(t_rresp[DM_T]),
        .DM_AXI_RLAST(t_rlast[DM_T]),
        .DM_AXI_RVALID(t_rvalid[DM_T]),
        .DM_AXI_RREADY(t_rready[DM_T])
    );

    task automatic m0_read(
        input logic [C_AXI_ADDR_WIDTH-1:0] addr,
        input logic [31:0] expected_data,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            @(negedge clk);
            m0_araddr = addr;
            m0_arprot = 3'b000;
            m0_arvalid = 1'b1;
            cycles = 0;
            while (!m0_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout waiting for M0 ARREADY");
            end
            @(posedge clk);
            @(negedge clk);
            m0_arvalid = 1'b0;
            cycles = 0;
            while (!m0_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 100) $fatal(1, "timeout waiting for M0 RVALID");
            end
            @(negedge clk);
            check32("M0 read data", expected_data, m0_rdata);
            check2("M0 read response", expected_resp, m0_rresp);
            repeat (2) @(posedge clk);
            @(negedge clk);
            m0_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m0_rready = 1'b0;
        end
    endtask

    task automatic m1_read(
        input logic [C_AXI_ADDR_WIDTH-1:0] addr,
        input logic [C_AXI_DATA_WIDTH-1:0] expected_data,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            @(negedge clk);
            m1_araddr = addr;
            m1_arprot = 3'b000;
            m1_arvalid = 1'b1;
            cycles = 0;
            while (!m1_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout waiting for M1 ARREADY");
            end
            @(posedge clk);
            @(negedge clk);
            m1_arvalid = 1'b0;
            cycles = 0;
            while (!m1_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for M1 RVALID");
            end
            @(negedge clk);
            check64("M1 read data", 64'(expected_data), 64'(m1_rdata));
            check2("M1 read response", expected_resp, m1_rresp);
            repeat (2) @(posedge clk);
            @(negedge clk);
            m1_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_rready = 1'b0;
        end
    endtask

    task automatic m0_issue(input logic [C_AXI_ADDR_WIDTH-1:0] addr);
        int cycles;
        begin
            @(negedge clk);
            m0_araddr = addr;
            m0_arprot = 3'b000;
            m0_arvalid = 1'b1;
            cycles = 0;
            while (!m0_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 100) $fatal(1, "timeout issuing buffered M0 read");
            end
            @(posedge clk);
            @(negedge clk);
            m0_arvalid = 1'b0;
        end
    endtask

    task automatic m0_drain(input logic [31:0] expected_data);
        int cycles;
        begin
            cycles = 0;
            while (!m0_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 160) $fatal(1, "timeout draining buffered M0 read");
            end
            @(negedge clk);
            check32("M0 buffered read data", expected_data, m0_rdata);
            m0_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m0_rready = 1'b0;
        end
    endtask

    task automatic m1_write(
        input logic [C_AXI_ADDR_WIDTH-1:0] addr,
        input logic [C_AXI_DATA_WIDTH-1:0] data,
        input logic w_first,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            if (w_first) begin
                @(negedge clk);
                m1_wdata = data;
                m1_wstrb = (ENABLE_NPU_AXI && (addr[C_AXI_ADDR_WIDTH-1:24] == NPU_BASE[C_AXI_ADDR_WIDTH-1:24])) ? 8'hff : 8'h0f;
                m1_wvalid = 1'b1;
                cycles = 0;
                while (!m1_wready) begin
                    @(posedge clk);
                    cycles++;
                    if (cycles > 80) $fatal(1, "timeout waiting for M1 WREADY addr=%08x", addr);
                end
                @(posedge clk);
                @(negedge clk);
                m1_wvalid = 1'b0;
            end
            @(negedge clk);
            m1_awaddr = addr;
            m1_awprot = 3'b000;
            m1_awvalid = 1'b1;
            cycles = 0;
            while (!m1_awready) begin
                @(posedge clk);
                cycles++;
                    if (cycles > 80) $fatal(1, "timeout waiting for M1 AWREADY addr=%08x", addr);
            end
            @(posedge clk);
            @(negedge clk);
            m1_awvalid = 1'b0;
            if (!w_first) begin
                m1_wdata = data;
                m1_wstrb = (ENABLE_NPU_AXI && (addr[C_AXI_ADDR_WIDTH-1:24] == NPU_BASE[C_AXI_ADDR_WIDTH-1:24])) ? 8'hff : 8'h0f;
                m1_wvalid = 1'b1;
                cycles = 0;
                while (!m1_wready) begin
                    @(posedge clk);
                    cycles++;
                    if (cycles > 80) $fatal(1, "timeout waiting for M1 WREADY addr=%08x", addr);
                end
                @(posedge clk);
                @(negedge clk);
                m1_wvalid = 1'b0;
            end
            cycles = 0;
            while (!m1_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for M1 BVALID");
            end
            @(negedge clk);
            check2("M1 write response", expected_resp, m1_bresp);
            repeat (2) @(posedge clk);
            @(negedge clk);
            m1_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_bready = 1'b0;
        end
    endtask

    task automatic npu_write_bursts_with_cpu_contention;
        logic [63:0] addr;
        int cycles;
        begin
            addr = DMEM_BASE + 64'h0400;
            fork
                begin
                    // A four-beat write followed by another ID.  Both may be
                    // queued while the first B is held at the external FIFO.
                    for (int txn = 0; txn < 2; txn++) begin
                        @(negedge clk);
                        m2_awid = txn == 0 ? 8'hf2 : 8'h6d;
                        m2_awaddr = addr + 64'(txn * 128);
                        m2_awlen = txn == 0 ? 3 : 0;
                        m2_awvalid = 1'b1;
                        do @(posedge clk); while (!m2_awready);
                        @(negedge clk);
                        m2_awvalid = 1'b0;
                        for (int beat = 0; beat < (txn == 0 ? 4 : 1); beat++) begin
                            m2_wdata = 64'hdead_beef_cafe_0000 | 64'(txn * 16 + beat);
                            m2_wstrb = 8'hff;
                            m2_wlast = txn != 0 || beat == 3;
                            m2_wvalid = 1'b1;
                            do @(posedge clk); while (!m2_wready);
                            @(negedge clk);
                            m2_wvalid = 1'b0;
                        end
                    end
                    for (int txn = 0; txn < 2; txn++) begin
                        cycles = 0;
                        while (!m2_bvalid) begin
                            @(negedge clk);
                            if (cycles++ > 150) $fatal(1,
                                "NPU write burst timeout: src_aw=%b/%b src_w=%b/%b link_aw=%b/%b link_w=%b/%b link_b=%b/%b m2_active=%b dmem_b=%b/%b target_aw_seen=%b target_w_seen=%b target_b=%b/%b aw_count=%0d w_count=%0d",
                                m2_awvalid, m2_awready, m2_wvalid, m2_wready,
                                m2_link_awvalid, m2_link_awready, m2_link_wvalid, m2_link_wready,
                                m2_link_bvalid, m2_link_bready, dut.m2_dmem_w_active_q,
                                dut.dmem_xbar_axi_BVALID, dut.dmem_xbar_axi_BREADY,
                                t_aw_seen[DMEM_T], t_w_seen[DMEM_T], t_bvalid[DMEM_T], t_bready[DMEM_T],
                                t_aw_count[DMEM_T], t_w_count[DMEM_T]);
                        end
                        check32("NPU write burst native ID", txn == 0 ? 32'hf2 : 32'h6d, {24'd0, m2_bid});
                        repeat (4) @(posedge clk);
                        @(negedge clk);
                        check32("NPU write burst stalled ID", txn == 0 ? 32'hf2 : 32'h6d, {24'd0, m2_bid});
                        m2_bready = 1'b1;
                        @(posedge clk);
                        @(negedge clk);
                        m2_bready = 1'b0;
                    end
                    m2_awlen = 0;
                    m2_awid = 8'ha5;
                end
                begin
                    m1_write(DMEM_BASE + 64'h0580, 64'h1234_0001, 1'b0, 2'b00);
                end
            join
        end
    endtask

    task automatic npu_read_burst_with_cpu_contention;
        int cycles;
        logic [63:0] addr;
        begin
            addr = DMEM_BASE + 64'h0200;
            fork
                begin
                    @(negedge clk);
                    m2_arid = 8'he7;
                    m2_araddr = addr;
                    m2_arlen = 3;
                    m2_arvalid = 1'b1;
                    do @(posedge clk); while (!m2_arready);
                    @(negedge clk);
                    m2_arvalid = 1'b0;
                    // Queue an independent ID while the first burst is backpressured.
                    m2_arid = 8'h9c;
                    m2_araddr = addr + 64'h80;
                    m2_arlen = 0;
                    m2_arvalid = 1'b1;
                    do @(posedge clk); while (!m2_arready);
                    @(negedge clk);
                    m2_arvalid = 1'b0;
                    for (int beat = 0; beat < 5; beat++) begin
                        cycles = 0;
                        while (!m2_rvalid) begin
                            @(negedge clk);
                            if (cycles++ > 150) $fatal(1, "NPU read burst timeout");
                        end
                        check64("NPU burst payload", target_tag(DMEM_T) ^
                                (beat < 4 ? addr + 64'(beat * 8) : addr + 64'h80), m2_rdata);
                        check32("NPU burst native ID", beat < 4 ? 32'he7 : 32'h9c, {24'd0, m2_rid});
                        check2("NPU burst RLAST", beat >= 3 ? 2'b01 : 2'b00, {1'b0, m2_rlast});
                        repeat (3) @(posedge clk);
                        @(negedge clk);
                        check32("NPU burst stalled ID", beat < 4 ? 32'he7 : 32'h9c, {24'd0, m2_rid});
                        m2_rready = 1'b1;
                        @(posedge clk);
                        @(negedge clk);
                        m2_rready = 1'b0;
                    end
                    m2_arid = 8'hd3;
                end
                begin
                    m1_read(DMEM_BASE + 64'h0380,
                            target_tag(DMEM_T) ^ (DMEM_BASE + 64'h0380), 2'b00);
                end
            join
        end
    endtask

    task automatic m2_read(input logic [C_AXI_ADDR_WIDTH-1:0] addr, input logic [63:0] expected_data);
        int cycles;
        begin
            @(negedge clk);
            m2_araddr = addr;
            m2_arvalid = 1'b1;
            cycles = 0;
            while (!m2_arready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout waiting for M2 ARREADY");
            end
            @(posedge clk);
            @(negedge clk);
            m2_arvalid = 1'b0;
            cycles = 0;
            while (!m2_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for M2 RVALID");
            end
            @(negedge clk);
            check64("M2 DTCM read data", expected_data, m2_rdata);
            check32("M2 native read ID", 32'hd3, {24'd0, m2_rid});
            repeat (4) @(posedge clk);
            @(negedge clk);
            check64("M2 stalled read payload", expected_data, m2_rdata);
            check32("M2 stalled read ID", 32'hd3, {24'd0, m2_rid});
            check2("M2 DTCM read response", 2'b00, m2_rresp);
            check2("M2 DTCM read last", 2'b01, {1'b0, m2_rlast});
            m2_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m2_rready = 1'b0;
        end
    endtask

    task automatic m2_write(input logic [C_AXI_ADDR_WIDTH-1:0] addr, input logic [63:0] data);
        int cycles;
        begin
            @(negedge clk);
            m2_awaddr = addr;
            m2_awvalid = 1'b1;
            cycles = 0;
            while (!m2_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout waiting for M2 AWREADY");
            end
            @(posedge clk);
            @(negedge clk);
            m2_awvalid = 1'b0;
            m2_wdata = data;
            m2_wstrb = 8'hff;
            m2_wvalid = 1'b1;
            cycles = 0;
            while (!m2_wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout waiting for M2 WREADY");
            end
            @(posedge clk);
            @(negedge clk);

            m2_wvalid = 1'b0;
            cycles = 0;
            while (!m2_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for M2 BVALID");
            end
            @(negedge clk);
            check2("M2 DTCM write response", 2'b00, m2_bresp);
            check32("M2 native write ID", 32'ha5, {24'd0, m2_bid});
            check64("M2 full-width write payload", data, t_last_wdata[DMEM_T]);
            check32("M2 full-width write strobes", 32'hff, 32'(t_last_wstrb[DMEM_T]));
            repeat (4) @(posedge clk);
            @(negedge clk);
            check32("M2 stalled write ID", 32'ha5, {24'd0, m2_bid});
            m2_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m2_bready = 1'b0;
        end
    endtask

    task automatic m1_issue_read(input logic [C_AXI_ADDR_WIDTH-1:0] addr);
        int cycles;
        begin
            @(negedge clk);
            m1_araddr = addr;
            m1_arprot = 3'b000;
            m1_arvalid = 1'b1;
            cycles = 0;
            do begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout issuing direct M1 read");
            end while (!m1_arready);
            @(negedge clk);
            m1_arvalid = 1'b0;
        end
    endtask

    task automatic m1_drain_read(input logic [31:0] expected_data);
        int cycles;
        begin
            cycles = 0;
            while (!m1_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout draining direct M1 read");
            end
            @(negedge clk);
            check32("direct M1 read data", expected_data, m1_rdata);
            m1_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_rready = 1'b0;
        end
    endtask

    task automatic m1_issue_write(
        input logic [C_AXI_ADDR_WIDTH-1:0] addr,
        input logic [31:0] data
    );
        int cycles;
        begin
            @(negedge clk);
            m1_awaddr = addr;
            m1_awprot = 3'b000;
            m1_awvalid = 1'b1;
            cycles = 0;
            while (!m1_awready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout issuing direct M1 AW");
            end
            @(posedge clk);
            @(negedge clk);
            m1_awvalid = 1'b0;
            m1_wdata = data;
            m1_wstrb = 4'hf;
            m1_wvalid = 1'b1;
            cycles = 0;
            while (!m1_wready) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout issuing direct M1 W");
            end
            @(posedge clk);
            @(negedge clk);
            m1_wvalid = 1'b0;
        end
    endtask

    task automatic m1_drain_write(input logic [1:0] expected_resp);
        int cycles;
        begin
            cycles = 0;
            while (!m1_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout draining direct M1 write");
            end
            @(negedge clk);
            check2("direct M1 write response", expected_resp, m1_bresp);
            m1_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_bready = 1'b0;
        end
    endtask

    task automatic m1_issue_aw_only(input logic [C_AXI_ADDR_WIDTH-1:0] addr);
        int cycles;
        begin
            @(negedge clk);
            m1_awaddr = addr;
            m1_awprot = 3'b000;
            m1_awvalid = 1'b1;
            cycles = 0;
            do begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout issuing direct AW-only request");
            end while (!m1_awready);
            @(negedge clk);
            m1_awvalid = 1'b0;
        end
    endtask

    task automatic m1_issue_w_only(input logic [31:0] data);
        int cycles;
        begin
            @(negedge clk);
            m1_wdata = data;
            m1_wstrb = 4'hf;
            m1_wvalid = 1'b1;
            cycles = 0;
            do begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) begin
                    $fatal(1, "timeout issuing M1 W-only request");
                end
            end while (!m1_wready);
            @(negedge clk);
            m1_wvalid = 1'b0;
        end
    endtask

    task automatic m1_drain_order_read(
        input logic [31:0] expected_data,
        input logic [1:0] expected_resp
    );
        int cycles;
        begin
            cycles = 0;
            while (!m1_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 160) begin
                    $fatal(1, "timeout draining M1 ordered read response");
                end
            end
            @(negedge clk);
            check32("M1 ordered read data", expected_data, m1_rdata);
            check2("M1 ordered read response", expected_resp, m1_rresp);
            m1_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_rready = 1'b0;
        end
    endtask

    task automatic m1_drain_order_write(input logic [1:0] expected_resp);
        int cycles;
        begin
            cycles = 0;
            while (!m1_bvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 160) begin
                    $fatal(1, "timeout draining M1 ordered write response");
                end
            end
            @(negedge clk);
            check2("M1 ordered write response", expected_resp, m1_bresp);
            m1_bready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_bready = 1'b0;
        end
    endtask

    task automatic release_same_target_read_responses;
        int cycles;
        begin
            cycles = 0;
            while ((t_ar_count[DMEM_T] < 2) && (cycles < 30)) begin
                @(posedge clk);
                cycles++;
            end
            check32("two pending DMEM read addresses",
                    32'd2, t_ar_count[DMEM_T]);
            check32("no APB read address during DMEM read burst",
                    32'd0, t_ar_count[APB_T]);
            @(negedge clk);
            order_read_response_release = 1'b1;
        end
    endtask

    task automatic release_same_target_write_responses;
        int cycles;
        begin
            cycles = 0;
            while (((t_aw_count[DMEM_T] < 2) ||
                    (t_w_count[DMEM_T] < 2)) && (cycles < 40)) begin
                @(posedge clk);
                cycles++;
            end
            check32("two pending DMEM write addresses",
                    32'd2, t_aw_count[DMEM_T]);
            check32("two DMEM write data transfers",
                    32'd2, t_w_count[DMEM_T]);
            check32("no APB write address during DMEM write burst",
                    32'd0, t_aw_count[APB_T]);
            @(negedge clk);
            order_write_response_release = 1'b1;
        end
    endtask

    task automatic release_ordered_read_responses;
        int cycles;
        begin
            cycles = 0;
            while ((t_ar_count[DMEM_T] < 3) && (cycles < 30)) begin
                @(posedge clk);
                cycles++;
            end
            if (t_ar_count[DMEM_T] < 3) begin
                $fatal(1, "timeout waiting for first DMEM read address");
            end
            repeat (12) @(posedge clk);
            check32("APB read address blocked by pending DMEM read",
                    32'd0, t_ar_count[APB_T]);
            @(negedge clk);
            order_read_response_release = 1'b1;
        end
    endtask

    task automatic release_ordered_write_responses;
        int cycles;
        begin
            cycles = 0;
            while ((t_aw_count[DMEM_T] < 3) && (cycles < 30)) begin
                @(posedge clk);
                cycles++;
            end
            if (t_aw_count[DMEM_T] < 3) begin
                $fatal(1, "timeout waiting for first DMEM write address");
            end
            repeat (16) @(posedge clk);
            check32("APB write address blocked by pending DMEM write",
                    32'd0, t_aw_count[APB_T]);
            @(negedge clk);
            order_write_response_release = 1'b1;
        end
    endtask

    task automatic m1_cross_target_order_sequences;
        logic [31:0] dmem_burst_addr_first;
        logic [31:0] dmem_burst_addr_second;
        logic [31:0] dmem_addr_first;
        logic [31:0] apb_addr;
        logic [31:0] dmem_addr_second;
        begin
            dmem_burst_addr_first = DMEM_BASE + 32'h0080;
            dmem_burst_addr_second = DMEM_BASE + 32'h0084;
            dmem_addr_first = DMEM_BASE + 32'h0100;
            apb_addr = APB_BASE + 32'h0104;
            dmem_addr_second = DMEM_BASE + 32'h0108;

            if (BUFFERED_CONFIG || (AXI_PINGPONG_MASTER_STAGES < 0) ||
                (AXI_PINGPONG_MASTER_STAGES > 2) ||
                (AXI_PINGPONG_SLAVE_STAGES < 0) ||
                (AXI_PINGPONG_SLAVE_STAGES > 2)) begin
                $fatal(1, "M1 ordered access test requires disabled DCache and zero to two FIFO stages per crossbar side");
            end

            // 响应暂停期间，两笔同目标读请求都必须进入 DMEM。
            fork
                begin
                    m1_issue_read(dmem_burst_addr_first);
                    m1_issue_read(dmem_burst_addr_second);
                end
                release_same_target_read_responses();
                begin
                    wait (order_read_response_release);
                    m1_drain_order_read(
                        target_tag(DMEM_T) ^ dmem_burst_addr_first, 2'b00);
                    m1_drain_order_read(
                        target_tag(DMEM_T) ^ dmem_burst_addr_second, 2'b00);
                end
            join
            @(negedge clk);
            order_read_response_release = 1'b0;
            repeat (4) @(posedge clk);

            // APB 使用错误响应码，使三个读响应的目标次序可以同时由数据和响应码检查。
            t_error_read[APB_T] = 1'b1;
            fork
                begin
                    m1_issue_read(dmem_addr_first);
                    m1_issue_read(apb_addr);
                    m1_issue_read(dmem_addr_second);
                end
                release_ordered_read_responses();
                begin
                    wait (order_read_response_release);
                    m1_drain_order_read(
                        target_tag(DMEM_T) ^ dmem_addr_first, 2'b00);
                    m1_drain_order_read(
                        target_tag(APB_T) ^ apb_addr, 2'b10);
                    m1_drain_order_read(
                        target_tag(DMEM_T) ^ dmem_addr_second, 2'b00);
                end
            join
            t_error_read[APB_T] = 1'b0;
            check32("DMEM read addresses after ordered completion",
                    32'd4, t_ar_count[DMEM_T]);
            check32("APB read address after DMEM completion",
                    32'd1, t_ar_count[APB_T]);

            repeat (4) @(posedge clk);

            // AW 和 W 仍然独立发送，同时确认两笔同目标写请求可以保持未完成状态。
            fork
                begin
                    m1_issue_aw_only(dmem_burst_addr_first);
                    m1_issue_aw_only(dmem_burst_addr_second);
                end
                begin
                    repeat (4) @(posedge clk);
                    m1_issue_w_only(32'haaaa_0080);
                    m1_issue_w_only(32'hbbbb_0084);
                end
                release_same_target_write_responses();
                begin
                    wait (order_write_response_release);
                    m1_drain_order_write(2'b00);
                    m1_drain_order_write(2'b00);
                end
            join
            @(negedge clk);
            order_write_response_release = 1'b0;
            repeat (4) @(posedge clk);

            // AW 和 W 各由一个独立发送过程提交，用于检查地址与数据分拍到达时的目标次序。
            t_error_write[APB_T] = 1'b1;
            fork
                begin
                    m1_issue_aw_only(dmem_addr_first);
                    m1_issue_aw_only(apb_addr);
                    m1_issue_aw_only(dmem_addr_second);
                end
                begin
                    repeat (8) @(posedge clk);
                    m1_issue_w_only(32'h1111_0100);
                    m1_issue_w_only(32'h2222_0104);
                    m1_issue_w_only(32'h3333_0108);
                end
                release_ordered_write_responses();
                begin
                    wait (order_write_response_release);
                    m1_drain_order_write(2'b00);
                    m1_drain_order_write(2'b10);
                    m1_drain_order_write(2'b00);
                end
            join
            t_error_write[APB_T] = 1'b0;
            check32("DMEM write addresses after ordered completion",
                    32'd4, t_aw_count[DMEM_T]);
            check32("APB write address after DMEM completion",
                    32'd1, t_aw_count[APB_T]);

            check32("first M1 W target", DMEM_T, order_w_target[2]);
            check32("second M1 W target", APB_T, order_w_target[3]);
            check32("third M1 W target", DMEM_T, order_w_target[4]);
            check32("first M1 W data", 32'h1111_0100, order_w_data[2]);
            check32("second M1 W data", 32'h2222_0104, order_w_data[3]);
            check32("third M1 W data", 32'h3333_0108, order_w_data[4]);
        end
    endtask

    task automatic direct_multi_target_sequences;
        begin
            // 无缓冲传输也要求前一个从设备的响应完成后，下一类从设备请求才能进入。
            m1_issue_read(DM_BASE + 32'h0040);
            m1_drain_read(target_tag(DM_T) ^ (DM_BASE + 32'h0040));
            m1_issue_read(APB_BASE + 32'h0040);
            m1_drain_read(target_tag(APB_T) ^ (APB_BASE + 32'h0040));

            m1_issue_write(CLINT_BASE + 32'h0040, 32'hc1e0_0040);
            m1_drain_write(2'b00);
            m1_issue_write(PLIC_BASE + 32'h0040, 32'hf11c_0040);
            m1_drain_write(2'b00);
        end
    endtask

    task automatic m0_m1_imem_contention;
        int cycles;
        begin
            @(negedge clk);
            m0_araddr = IMEM_BASE + 32'h40;
            m0_arprot = 3'b000;
            m0_arvalid = 1'b1;
            m1_araddr = IMEM_BASE + 32'h44;
            m1_arprot = 3'b000;
            m1_arvalid = 1'b1;
            cycles = 0;
            while (!(m0_arready && m1_arready)) begin
                @(posedge clk);
                cycles++;
                if (cycles > 80) $fatal(1, "timeout accepting IMEM contention");
            end
            @(posedge clk);
            @(negedge clk);
            m0_arvalid = 1'b0;
            m1_arvalid = 1'b0;
            cycles = 0;
            while (!m1_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for priority M1 response");
            end
            @(negedge clk);
            check32("M1 wins simultaneous IMEM read", target_tag(IMEM_T) ^
                    (IMEM_BASE + 32'h44), m1_rdata);
            m1_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m1_rready = 1'b0;
            cycles = 0;
            while (!m0_rvalid) begin
                @(posedge clk);
                cycles++;
                if (cycles > 120) $fatal(1, "timeout waiting for deferred M0 response");
            end
            @(negedge clk);
            check32("M0 receives deferred IMEM read", target_tag(IMEM_T) ^
                    (IMEM_BASE + 32'h40), m0_rdata);
            m0_rready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m0_rready = 1'b0;
        end
    endtask

    task automatic exercise_internal_hold_paths;
        // 多目标编码不会由合法仲裁结果产生，这里只检查选择寄存器的保持分支。
        // 该激励不改变主设备事务，仅让四态防护代码在覆盖数据库中留下执行记录。
        begin
            // 逐个注入六个合法的一位目标编码，覆盖读、写响应和写数据
            // 三组选择寄存器的全部分支。注入只作用于覆盖率测试实例，
            // 不改变外部总线上的事务结果。
            force dut.m1_active_r_nxt = 6'b000001;
            force dut.m1_active_b_nxt = 6'b000001;
            force dut.m1_active_w_nxt = 6'b000001;
            @(posedge clk);
            force dut.m1_active_r_nxt = 6'b000010;
            force dut.m1_active_b_nxt = 6'b000010;
            force dut.m1_active_w_nxt = 6'b000010;
            @(posedge clk);
            force dut.m1_active_r_nxt = 6'b000100;
            force dut.m1_active_b_nxt = 6'b000100;
            force dut.m1_active_w_nxt = 6'b000100;
            @(posedge clk);
            force dut.m1_active_r_nxt = 6'b001000;
            force dut.m1_active_b_nxt = 6'b001000;
            force dut.m1_active_w_nxt = 6'b001000;
            @(posedge clk);
            force dut.m1_active_r_nxt = 6'b010000;
            force dut.m1_active_b_nxt = 6'b010000;
            force dut.m1_active_w_nxt = 6'b010000;
            @(posedge clk);
            force dut.m1_active_r_nxt = 6'b100000;
            force dut.m1_active_b_nxt = 6'b100000;
            force dut.m1_active_w_nxt = 6'b100000;
            @(posedge clk);
            release dut.m1_active_r_nxt;
            release dut.m1_active_b_nxt;
            release dut.m1_active_w_nxt;
            @(negedge clk);
            force dut.m1_active_r_nxt = 6'b000011;
            force dut.m1_active_b_nxt = 6'b000011;
            force dut.m1_active_w_nxt = 6'b000011;
            @(posedge clk);
            #1;
            release dut.m1_active_r_nxt;
            release dut.m1_active_b_nxt;
            release dut.m1_active_w_nxt;

            // 读响应先进先出存储器同拍推入和取出时，两个指针都必须前移。
            // 直接施加内部握手结果，不向从设备模型注入额外事务。
            @(negedge clk);
            force dut.m0_rdata_push = 1'b1;
            force dut.m0_rdata_pop = 1'b1;
            force dut.IMEM_AXI_RDATA = 32'h5a5a_a5a5;
            force dut.IMEM_AXI_RRESP = 2'b00;
            @(posedge clk);
            #1;
            release dut.m0_rdata_push;
            release dut.m0_rdata_pop;
            release dut.IMEM_AXI_RDATA;
            release dut.IMEM_AXI_RRESP;
        end
    endtask

    initial begin
        clk = 1'b0;
        rst_n = 1'b0;
        pass_count = 0;
        fail_count = 0;
        m0_arid = '0;
        m0_araddr = '0;
        m0_arlen = '0;
        m0_arsize = 3'b010;
        m0_arburst = 2'b01;
        m0_arlock = 1'b0;
        m0_arcache = '0;
        m0_arprot = '0;
        m0_arqos = '0;
        m0_arvalid = 1'b0;
        m0_rready = 1'b0;
        m1_awid = '0;
        m1_awaddr = '0;
        m1_awlen = '0;
        m1_awsize = 3'b010;
        m1_awburst = 2'b01;
        m1_awlock = 1'b0;
        m1_awcache = '0;
        m1_awprot = '0;
        m1_awqos = '0;
        m1_awvalid = 1'b0;
        m1_wdata = '0;
        m1_wstrb = '0;
        m1_wlast = 1'b1;
        m1_wvalid = 1'b0;
        m1_bready = 1'b0;
        m1_arid = '0;
        m1_araddr = '0;
        m1_arlen = '0;
        m1_arsize = 3'b010;
        m1_arburst = 2'b01;
        m1_arlock = 1'b0;
        m1_arcache = '0;
        m1_arprot = '0;
        m1_arqos = '0;
        m1_arvalid = 1'b0;
        m1_rready = 1'b0;
        m2_awid = 8'ha5;
        m2_awaddr = '0;
        m2_awlen = '0;
        m2_awsize = 3'b011;
        m2_awburst = 2'b01;
        m2_awlock = 1'b0;
        m2_awcache = '0;
        m2_awprot = '0;
        m2_awqos = '0;
        m2_awvalid = 1'b0;
        m2_wdata = '0;
        m2_wstrb = '0;
        m2_wlast = 1'b1;
        m2_wvalid = 1'b0;
        m2_bready = 1'b0;
        m2_arid = 8'hd3;
        m2_araddr = '0;
        m2_arlen = '0;
        m2_arsize = 3'b011;
        m2_arburst = 2'b01;
        m2_arlock = 1'b0;
        m2_arcache = '0;
        m2_arprot = '0;
        m2_arqos = '0;
        m2_arvalid = 1'b0;
        m2_rready = 1'b0;
        t_error_read = '0;
        t_error_write = '0;
        order_test_mode = $test$plusargs("M1_CROSS_TARGET_ORDER_ONLY");
        order_read_response_release = 1'b0;
        order_write_response_release = 1'b0;

        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        if (order_test_mode) begin
            m1_cross_target_order_sequences();
        end else begin
            m0_read(IMEM_BASE + 32'h0004, target_tag(IMEM_T) ^
                    (IMEM_BASE + 32'h0004), 2'b00);
            m1_read(DMEM_BASE + 32'h0008, target_tag(DMEM_T) ^
                    (DMEM_BASE + 32'h0008), 2'b00);
            check32("DMEM cache miss count", 32'd1, t_ar_count[DMEM_T]);
            m1_read(DMEM_BASE + 32'h0008, target_tag(DMEM_T) ^
                    (DMEM_BASE + 32'h0008), 2'b00);
            if (BUFFERED_CONFIG) begin
                check32("DMEM cache hit count", 32'd1, t_ar_count[DMEM_T]);
            end else begin
                check32("DMEM direct read count", 32'd2, t_ar_count[DMEM_T]);
            end
            m1_read(DM_BASE + 32'h0004, target_tag(DM_T) ^
                    (DM_BASE + 32'h0004), 2'b00);
            m1_read(APB_BASE + 32'h0020, target_tag(APB_T) ^
                    (APB_BASE + 32'h0020), 2'b00);
            m1_read(CLINT_BASE + 32'h0004, target_tag(CLINT_T) ^
                    (CLINT_BASE + 32'h0004), 2'b00);
            t_error_read[PLIC_T] = 1'b1;
            m1_read(PLIC_BASE + 32'h0004, target_tag(PLIC_T) ^
                    (PLIC_BASE + 32'h0004), 2'b10);
            t_error_read[PLIC_T] = 1'b0;

            if (ENABLE_NPU_AXI) begin
                // CPU reaches the NPU control aperture through OM3, while the
                // accelerator itself reaches DTCM through the independent M2
                // AXI master.  Both are checked with real ready/valid stalls.
                m1_arsize = 3'b011;
                m1_read(NPU_BASE + 32'h0010, target_tag(NPU_T) ^
                        (NPU_BASE + 32'h0010), 2'b00);
                m1_arsize = 3'b010;
                m2_read(DMEM_BASE + 32'h0040, target_tag(DMEM_T) ^
                        (DMEM_BASE + 32'h0040));
            end

            if (ENABLE_DDR_SIM) begin
                // The DDR target is internal to the crossbar, so a read and
                // a partial write here verify the high 64-bit decode plus the
                // sparse backing store without adding a mock external slave.
                m1_read(DDR_BASE + 64'h0080, '0, 2'b00);
                m1_write(DDR_BASE + 64'h0080, 64'h0000_0000_dead_beef,
                         1'b0, 2'b00);
                m1_read(DDR_BASE + 64'h0080, 64'h0000_0000_dead_beef, 2'b00);
            end

            m1_write(IMEM_BASE + 32'h0008, 32'h1111_0001, 1'b0, 2'b00);
            m1_write(DMEM_BASE + 32'h0010, 32'h2222_0002, BUFFERED_CONFIG, 2'b00);
            m1_write(DM_BASE + 32'h0008, 32'h3333_0003, 1'b0, 2'b00);
            m1_write(APB_BASE + 32'h0024, 32'h4444_0004, BUFFERED_CONFIG, 2'b00);
            m1_write(CLINT_BASE + 32'h0008, 32'h5555_0005, 1'b0, 2'b00);
            t_error_write[PLIC_T] = 1'b1;
            m1_write(PLIC_BASE + 32'h0008, 32'h6666_0006, BUFFERED_CONFIG, 2'b10);
            t_error_write[PLIC_T] = 1'b0;
            if (ENABLE_NPU_AXI) begin
                m1_awsize = 3'b011;
                m1_write(NPU_BASE + 32'h0008, 64'hc0de_9999_7654_0009, 1'b0, 2'b00);
                check64("NPU control full-width write", 64'hc0de_9999_7654_0009, t_last_wdata[NPU_T]);
                check32("NPU control full-width strobes", 32'hff, 32'(t_last_wstrb[NPU_T]));
                m1_awsize = 3'b010;
                m2_write(DMEM_BASE + 32'h0048, 64'ha2a2_0048_5a5a_0048);
            end

            m0_m1_imem_contention();

            // 填满输入响应寄存器和互连侧 M0 FIFO，再按顺序接受响应。
            // 该过程检查取指端口暂时受到背压时的响应保存行为。
            m0_issue(IMEM_BASE + 32'h0080);
            m0_issue(IMEM_BASE + 32'h0084);
            m0_issue(IMEM_BASE + 32'h0088);
            m0_issue(IMEM_BASE + 32'h008c);
            repeat (4) @(posedge clk);
            m0_drain(target_tag(IMEM_T) ^ (IMEM_BASE + 32'h0080));
            m0_drain(target_tag(IMEM_T) ^ (IMEM_BASE + 32'h0084));
            m0_drain(target_tag(IMEM_T) ^ (IMEM_BASE + 32'h0088));
            m0_drain(target_tag(IMEM_T) ^ (IMEM_BASE + 32'h008c));

            check32("IMEM reads", 32'd7, t_ar_count[IMEM_T]);
            check32("DMEM reads", (BUFFERED_CONFIG ? 32'd1 : 32'd2) +
                    (ENABLE_NPU_AXI ? 32'd1 : 32'd0),
                    t_ar_count[DMEM_T]);
            check32("DM reads", 32'd1, t_ar_count[DM_T]);
            check32("APB reads", 32'd1, t_ar_count[APB_T]);
            check32("CLINT reads", 32'd1, t_ar_count[CLINT_T]);
            check32("PLIC reads", 32'd1, t_ar_count[PLIC_T]);
            check32("NPU reads", ENABLE_NPU_AXI ? 32'd1 : 32'd0,
                    t_ar_count[NPU_T]);
            for (int target = 0; target < TARGETS; target++) begin
                check32("target AW count",
                        (target == DMEM_T && ENABLE_NPU_AXI) ? 32'd2 :
                        (target == NPU_T && !ENABLE_NPU_AXI) ? 32'd0 : 32'd1,
                        t_aw_count[target]);
                check32("target W count",
                        (target == DMEM_T && ENABLE_NPU_AXI) ? 32'd2 :
                        (target == NPU_T && !ENABLE_NPU_AXI) ? 32'd0 : 32'd1,
                        t_w_count[target]);
            end

            if (!BUFFERED_CONFIG) begin
                direct_multi_target_sequences();
            end
        end

        if (ENABLE_NPU_AXI && !order_test_mode) begin
            npu_read_burst_with_cpu_contention();
            npu_write_bursts_with_cpu_contention();
        end
        exercise_internal_hold_paths();

        if (fail_count != 0) begin
            $fatal(1, "COV_CASE_FAIL module=axi_interconnect pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
        $display("COV_CASE_PASS module=axi_interconnect pass=%0d fail=%0d",
                 pass_count, fail_count);
        $finish;
    end

    initial begin
        #100us;
        $fatal(1, "COV_CASE_TIMEOUT module=axi_interconnect");
    end
endmodule
