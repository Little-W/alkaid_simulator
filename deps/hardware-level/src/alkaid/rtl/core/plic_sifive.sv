`timescale 1 ns / 1 ps

// ============================================================================
// 模块名称: plic_sifive
// 功能描述: 标准 SiFive 兼容 PLIC（Platform-Level Interrupt Controller）
//           地址窗口 4MB（基址 0x0C00_0000，C_S_AXI_ADDR_WIDTH=22），
//           提供标准 AXI4-Full 从端接口（兼容 32 位与 64 位数据总线）。
//
// 寄存器映射（32 位寄存器，4 字节对齐）:
//   0x000000 + 4*id : 中断源优先级 Priority[id]（id = 1..NUM_SOURCES，3 位 0..7）
//   0x001000        : 中断挂起位图 Pending[31:0]（只读，bit0 恒为 0）
//   0x002000        : Context 0（M-mode）使能位图 Enable0[31:0]（bit0 恒为 0）
//   0x002080        : Context 1（S-mode）使能位图 Enable1[31:0]（bit0 恒为 0）
//   0x200000        : Context 0（M-mode）优先级阈值 Threshold0[2:0]
//   0x200004        : Context 0（M-mode）Claim（读）/ Complete（写）
//   0x201000        : Context 1（S-mode）优先级阈值 Threshold1[2:0]
//   0x201004        : Context 1（S-mode）Claim（读）/ Complete（写）
// ============================================================================
module plic_sifive #(
    parameter int                   C_S_AXI_ID_WIDTH   = 2,   // AXI ID 位宽
    parameter int                   C_S_AXI_DATA_WIDTH = 64,  // AXI 数据位宽（32 或 64）
    parameter int                   C_S_AXI_ADDR_WIDTH = 22,  // AXI 地址位宽（22 位 = 4MB）
    parameter int                   NUM_SOURCES        = 31,  // 外部中断源数量（ID 1..31）
    parameter bit [NUM_SOURCES:1]   EDGE_TRIGGERED     = '0   // 0: 电平触发，1: 上升沿触发
) (
    // AXI4-Full 时钟与复位
    input  wire                                S_AXI_ACLK,
    input  wire                                S_AXI_ARESETN,

    // AXI4-Full 写地址通道
    input  wire [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_AWID,
    input  wire [ C_S_AXI_ADDR_WIDTH-1:0]      S_AXI_AWADDR,
    input  wire [7:0]                          S_AXI_AWLEN,
    input  wire [2:0]                          S_AXI_AWSIZE,
    input  wire [1:0]                          S_AXI_AWBURST,
    input  wire                                S_AXI_AWLOCK,
    input  wire [3:0]                          S_AXI_AWCACHE,
    input  wire [2:0]                          S_AXI_AWPROT,
    input  wire [3:0]                          S_AXI_AWQOS,
    input  wire                                S_AXI_AWVALID,
    output wire                                S_AXI_AWREADY,

    // AXI4-Full 写数据通道
    input  wire [ C_S_AXI_DATA_WIDTH-1:0]      S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0]   S_AXI_WSTRB,
    input  wire                                S_AXI_WLAST,
    input  wire                                S_AXI_WVALID,
    output wire                                S_AXI_WREADY,

    // AXI4-Full 写响应通道
    output wire [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_BID,
    output wire [1:0]                          S_AXI_BRESP,
    output wire                                S_AXI_BVALID,
    input  wire                                S_AXI_BREADY,

    // AXI4-Full 读地址通道
    input  wire [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_ARID,
    input  wire [ C_S_AXI_ADDR_WIDTH-1:0]      S_AXI_ARADDR,
    input  wire [7:0]                          S_AXI_ARLEN,
    input  wire [2:0]                          S_AXI_ARSIZE,
    input  wire [1:0]                          S_AXI_ARBURST,
    input  wire                                S_AXI_ARLOCK,
    input  wire [3:0]                          S_AXI_ARCACHE,
    input  wire [2:0]                          S_AXI_ARPROT,
    input  wire [3:0]                          S_AXI_ARQOS,
    input  wire                                S_AXI_ARVALID,
    output wire                                S_AXI_ARREADY,

    // AXI4-Full 读数据通道
    output wire [   C_S_AXI_ID_WIDTH-1:0]      S_AXI_RID,
    output wire [ C_S_AXI_DATA_WIDTH-1:0]      S_AXI_RDATA,
    output wire [1:0]                          S_AXI_RRESP,
    output wire                                S_AXI_RLAST,
    output wire                                S_AXI_RVALID,
    input  wire                                S_AXI_RREADY,

    // 外部中断源输入（位下标 1..NUM_SOURCES 对应 PLIC 中断 ID 1..NUM_SOURCES）
    input  wire [NUM_SOURCES:1]                irq_sources_i,

    // 中断输出至处理器核：Context 0 -> M-mode 外部中断，Context 1 -> S-mode 外部中断
    output wire                                meip_o,
    output wire                                seip_o
);

    // ------------------------------------------------------------------------
    // 寄存器地址常量（22 位偏移，4 字节对齐）
    // ------------------------------------------------------------------------
    localparam logic [21:0] ADDR_PENDING_0   = 22'h00_1000;
    localparam logic [21:0] ADDR_ENABLE_C0   = 22'h00_2000;
    localparam logic [21:0] ADDR_ENABLE_C1   = 22'h00_2080;
    localparam logic [21:0] ADDR_THRESH_C0   = 22'h20_0000;
    localparam logic [21:0] ADDR_CLAIM_C0    = 22'h20_0004;
    localparam logic [21:0] ADDR_THRESH_C1   = 22'h20_1000;
    localparam logic [21:0] ADDR_CLAIM_C1    = 22'h20_1004;

    // ------------------------------------------------------------------------
    // 内部架构寄存器
    // ------------------------------------------------------------------------
    // 各中断源优先级（3 位 0..7，0 表示永不触发）
    logic [2:0]              priority_q [1:NUM_SOURCES];
    // 网关状态：pending_q 表示等待响应，claimed_q 表示已被 Claim 但尚未 Complete
    logic [NUM_SOURCES:1]    pending_q;
    logic [NUM_SOURCES:1]    claimed_q;
    // 输入打拍（防止异步毛刺并提供上升沿检测）
    logic [NUM_SOURCES:1]    irq_sync_q;
    logic [NUM_SOURCES:1]    irq_prev_q;
    // Context 0（M 态）与 Context 1（S 态）使能位图及优先级阈值
    logic [NUM_SOURCES:1]    enable_c0_q;
    logic [NUM_SOURCES:1]    enable_c1_q;
    logic [2:0]              threshold_c0_q;
    logic [2:0]              threshold_c1_q;

    // ------------------------------------------------------------------------
    // 组合优先级仲裁逻辑（Context 0 与 Context 1 独立仲裁）
    // 规则：仅考虑 pending && !claimed && enable && (priority > threshold)；
    //       优先级高者胜出，优先级相同时中断号小者胜出。
    // ------------------------------------------------------------------------
    logic [5:0]              c0_best_id;
    logic [2:0]              c0_best_prio;
    logic                    c0_best_valid;

    logic [5:0]              c1_best_id;
    logic [2:0]              c1_best_prio;
    logic                    c1_best_valid;

    // 5 级平衡二叉树优先级仲裁（将 31 级串行比较链从 ~50 级 6-LUT 压至 <=10 级，零周期开销，严格保持同优先级小 ID 胜出）
    logic [31:0] c0_elig;
    logic [31:0] c1_elig;

    // 树节点打包：每节点 10 bit = {valid[9], prio[8:6], id[5:0]}
    logic [9:0] c0_l0 [0:31];
    logic [9:0] c0_l1 [0:15];
    logic [9:0] c0_l2 [0:7];
    logic [9:0] c0_l3 [0:3];
    logic [9:0] c0_l4 [0:1];
    logic [9:0] c0_l5;

    logic [9:0] c1_l0 [0:31];
    logic [9:0] c1_l1 [0:15];
    logic [9:0] c1_l2 [0:7];
    logic [9:0] c1_l3 [0:3];
    logic [9:0] c1_l4 [0:1];
    logic [9:0] c1_l5;

    function automatic logic [9:0] plic_pick_better(
        input logic [9:0] left_node,
        input logic [9:0] right_node
    );
        logic take_right;
        begin
            // 左子树 ID 严格小于右子树 ID：仅当右有效且（左无效或右优先级严格大于左）时选右
            take_right = right_node[9] && (!left_node[9] || (right_node[8:6] > left_node[8:6]));
            plic_pick_better = take_right ? right_node : left_node;
        end
    endfunction

    always_comb begin
        c0_elig  = 32'd0;
        c1_elig  = 32'd0;
        c0_l0[0] = 10'd0;
        c1_l0[0] = 10'd0;
        for (int s = 1; s < 32; s = s + 1) begin
            if (s <= NUM_SOURCES) begin
                c0_elig[s] = pending_q[s] && !claimed_q[s] && enable_c0_q[s] &&
                             (priority_q[s] > threshold_c0_q);
                c1_elig[s] = pending_q[s] && !claimed_q[s] && enable_c1_q[s] &&
                             (priority_q[s] > threshold_c1_q);
                c0_l0[s]   = c0_elig[s] ? {1'b1, priority_q[s], s[5:0]} : 10'd0;
                c1_l0[s]   = c1_elig[s] ? {1'b1, priority_q[s], s[5:0]} : 10'd0;
            end else begin
                c0_l0[s]   = 10'd0;
                c1_l0[s]   = 10'd0;
            end
        end

        for (int i = 0; i < 16; i = i + 1) begin
            c0_l1[i] = plic_pick_better(c0_l0[2*i], c0_l0[2*i+1]);
            c1_l1[i] = plic_pick_better(c1_l0[2*i], c1_l0[2*i+1]);
        end
        for (int i = 0; i < 8; i = i + 1) begin
            c0_l2[i] = plic_pick_better(c0_l1[2*i], c0_l1[2*i+1]);
            c1_l2[i] = plic_pick_better(c1_l1[2*i], c1_l1[2*i+1]);
        end
        for (int i = 0; i < 4; i = i + 1) begin
            c0_l3[i] = plic_pick_better(c0_l2[2*i], c0_l2[2*i+1]);
            c1_l3[i] = plic_pick_better(c1_l2[2*i], c1_l2[2*i+1]);
        end
        for (int i = 0; i < 2; i = i + 1) begin
            c0_l4[i] = plic_pick_better(c0_l3[2*i], c0_l3[2*i+1]);
            c1_l4[i] = plic_pick_better(c1_l3[2*i], c1_l3[2*i+1]);
        end
        c0_l5         = plic_pick_better(c0_l4[0], c0_l4[1]);
        c1_l5         = plic_pick_better(c1_l4[0], c1_l4[1]);

        c0_best_valid = c0_l5[9];
        c0_best_prio  = c0_l5[8:6];
        c0_best_id    = c0_l5[5:0];

        c1_best_valid = c1_l5[9];
        c1_best_prio  = c1_l5[8:6];
        c1_best_id    = c1_l5[5:0];
    end

    // 中断挂起标志直接由并行合格位向量归约生成（仅 2~3 级 LUT，无需等待优先级仲裁树）
    assign meip_o = |c0_elig;
    assign seip_o = |c1_elig;

    // ------------------------------------------------------------------------
    // AXI4-Full 写通道状态机（单事务寄存器访问，支持 32/64 位数据通道对齐）
    // ------------------------------------------------------------------------
    typedef enum logic [1:0] {
        W_IDLE = 2'b00,
        W_DATA = 2'b01,
        W_RESP = 2'b10
    } w_state_t;

    w_state_t                         w_state_q;
    logic [C_S_AXI_ID_WIDTH-1:0]      w_id_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0]    w_addr_q;

    wire aw_fire = S_AXI_AWVALID && S_AXI_AWREADY;
    wire w_fire  = S_AXI_WVALID  && S_AXI_WREADY;
    wire b_fire  = S_AXI_BVALID  && S_AXI_BREADY;

    assign S_AXI_AWREADY = (w_state_q == W_IDLE);
    assign S_AXI_WREADY  = (w_state_q == W_DATA) || ((w_state_q == W_IDLE) && S_AXI_AWVALID);
    assign S_AXI_BID     = w_id_q;
    assign S_AXI_BRESP   = 2'b00;
    assign S_AXI_BVALID  = (w_state_q == W_RESP);

    // 本拍有效写地址与 32 位写数据/字节使能提取
    wire [C_S_AXI_ADDR_WIDTH-1:0] w_eff_addr = (w_state_q == W_IDLE) ? S_AXI_AWADDR : w_addr_q;
    wire [21:0]                   w_off      = { {(22 - C_S_AXI_ADDR_WIDTH){1'b0}}, w_eff_addr };
    wire                          w_hi_lane  = (C_S_AXI_DATA_WIDTH >= 64) && w_eff_addr[2];

    logic [31:0] w_data32;
    logic [3:0]  w_strb4;
    generate
        if (C_S_AXI_DATA_WIDTH >= 64) begin : gen_w_lane64
            assign w_data32 = w_hi_lane ? S_AXI_WDATA[63:32] : S_AXI_WDATA[31:0];
            assign w_strb4  = w_hi_lane ? S_AXI_WSTRB[7:4]   : S_AXI_WSTRB[3:0];
        end else begin : gen_w_lane32
            assign w_data32 = S_AXI_WDATA[31:0];
            assign w_strb4  = S_AXI_WSTRB[3:0];
        end
    endgenerate

    wire wr_en = w_fire;

    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            w_state_q <= W_IDLE;
            w_id_q    <= '0;
            w_addr_q  <= '0;
        end else begin
            case (w_state_q)
                W_IDLE: begin
                    if (aw_fire) begin
                        w_id_q   <= S_AXI_AWID;
                        w_addr_q <= S_AXI_AWADDR;
                        if (w_fire) begin
                            w_state_q <= W_RESP;
                        end else begin
                            w_state_q <= W_DATA;
                        end
                    end
                end
                W_DATA: begin
                    if (w_fire) begin
                        w_state_q <= W_RESP;
                    end
                end
                W_RESP: begin
                    if (b_fire) begin
                        w_state_q <= W_IDLE;
                    end
                end
                default: begin
                    w_state_q <= W_IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // AXI4-Full 读通道状态机（AR 握手拍完成读数据锁存与 Claim 原子副作用）
    // ------------------------------------------------------------------------
    logic                        r_valid_q;
    logic [C_S_AXI_ID_WIDTH-1:0] r_id_q;
    logic [31:0]                 r_data32_q;
    logic                        r_hi_lane_q;

    wire ar_fire = S_AXI_ARVALID && S_AXI_ARREADY;
    wire r_fire  = S_AXI_RVALID  && S_AXI_RREADY;

    assign S_AXI_ARREADY = !r_valid_q;
    assign S_AXI_RID     = r_id_q;
    assign S_AXI_RRESP   = 2'b00;
    assign S_AXI_RLAST   = r_valid_q;
    assign S_AXI_RVALID  = r_valid_q;

    generate
        if (C_S_AXI_DATA_WIDTH >= 64) begin : gen_r_lane64
            assign S_AXI_RDATA = r_hi_lane_q ? {r_data32_q, 32'd0} : {32'd0, r_data32_q};
        end else begin : gen_r_lane32
            assign S_AXI_RDATA = r_data32_q;
        end
    endgenerate

    wire [21:0] r_off = { {(22 - C_S_AXI_ADDR_WIDTH){1'b0}}, S_AXI_ARADDR };

    // 读组合译码（在 ar_fire 拍锁存至 r_data32_q）
    logic [31:0] r_data32_comb;
    logic [31:0] pending_word;
    logic [31:0] enable_c0_word;
    logic [31:0] enable_c1_word;

    always_comb begin
        pending_word   = 32'd0;
        enable_c0_word = 32'd0;
        enable_c1_word = 32'd0;
        for (int s = 1; s <= NUM_SOURCES; s = s + 1) begin
            pending_word[s]   = pending_q[s];
            enable_c0_word[s] = enable_c0_q[s];
            enable_c1_word[s] = enable_c1_q[s];
        end
    end

    always_comb begin
        r_data32_comb = 32'd0;
        // 优先级寄存器窗口: 0x000004 .. 0x00007C (id = 1..31)
        if ((r_off[21:7] == 15'd0) && (r_off[1:0] == 2'b00)) begin
            if ((r_off[6:2] >= 5'd1) && (int'(r_off[6:2]) <= NUM_SOURCES)) begin
                r_data32_comb = {29'd0, priority_q[r_off[6:2]]};
            end
        end else begin
            case (r_off)
                ADDR_PENDING_0: r_data32_comb = pending_word;
                ADDR_ENABLE_C0: r_data32_comb = enable_c0_word;
                ADDR_ENABLE_C1: r_data32_comb = enable_c1_word;
                ADDR_THRESH_C0: r_data32_comb = {29'd0, threshold_c0_q};
                ADDR_CLAIM_C0:  r_data32_comb = c0_best_valid ? {26'd0, c0_best_id} : 32'd0;
                ADDR_THRESH_C1: r_data32_comb = {29'd0, threshold_c1_q};
                ADDR_CLAIM_C1:  r_data32_comb = c1_best_valid ? {26'd0, c1_best_id} : 32'd0;
                default:        r_data32_comb = 32'd0;
            endcase
        end
    end

    wire claim_c0_fire = ar_fire && (r_off == ADDR_CLAIM_C0) && c0_best_valid;
    wire claim_c1_fire = ar_fire && (r_off == ADDR_CLAIM_C1) && c1_best_valid;

    // Complete ID 必须处于有效范围（高位全 0），消除高位别名误清 claimed_q
    wire complete_id_in_range = (w_data32[31:6] == 26'd0);
    wire complete_c0_fire = wr_en && (w_off == ADDR_CLAIM_C0) && w_strb4[0] && complete_id_in_range;
    wire complete_c1_fire = wr_en && (w_off == ADDR_CLAIM_C1) && w_strb4[0] && complete_id_in_range;
    wire [5:0] complete_id = w_data32[5:0];

    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            r_valid_q   <= 1'b0;
            r_id_q      <= '0;
            r_data32_q  <= 32'd0;
            r_hi_lane_q <= 1'b0;
        end else begin
            if (ar_fire) begin
                r_valid_q   <= 1'b1;
                r_id_q      <= S_AXI_ARID;
                r_data32_q  <= r_data32_comb;
                r_hi_lane_q <= (C_S_AXI_DATA_WIDTH >= 64) ? S_AXI_ARADDR[2] : 1'b0;
            end else if (r_fire) begin
                r_valid_q <= 1'b0;
            end
        end
    end

    // ------------------------------------------------------------------------
    // PLIC 控制寄存器与中断网关状态更新
    // ------------------------------------------------------------------------
    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            irq_sync_q     <= '0;
            irq_prev_q     <= '0;
            pending_q      <= '0;
            claimed_q      <= '0;
            enable_c0_q    <= '0;
            enable_c1_q    <= '0;
            threshold_c0_q <= 3'd0;
            threshold_c1_q <= 3'd0;
            for (int s = 1; s <= NUM_SOURCES; s = s + 1) begin
                priority_q[s] <= 3'd0;
            end
        end else begin
            // 外部中断输入打拍与边沿记录
            irq_sync_q <= irq_sources_i;
            irq_prev_q <= irq_sync_q;

            // 1) 中断网关逻辑：捕获挂起、处理 Claim 清除挂起并置位 claimed、处理 Complete 清除 claimed
            for (int s = 1; s <= NUM_SOURCES; s = s + 1) begin
                logic gw_trigger;
                gw_trigger = EDGE_TRIGGERED[s] ? (irq_sync_q[s] && !irq_prev_q[s]) : irq_sync_q[s];

                if ((claim_c0_fire && (int'(c0_best_id) == s)) ||
                    (claim_c1_fire && (int'(c1_best_id) == s))) begin
                    // Claim 原子清除 pending 并标记为处理中，阻止重复上报
                    pending_q[s] <= 1'b0;
                    claimed_q[s] <= 1'b1;
                end else if ((complete_c0_fire && enable_c0_q[s] && (int'(complete_id) == s)) ||
                             (complete_c1_fire && enable_c1_q[s] && (int'(complete_id) == s))) begin
                    // Complete 释放网关，允许下一拍重新采样中断源
                    claimed_q[s] <= 1'b0;
                end else if (!claimed_q[s] && gw_trigger) begin
                    pending_q[s] <= 1'b1;
                end
            end

            // 2) 软件寄存器写操作
            if (wr_en) begin
                // 优先级寄存器写：0x000004 .. 0x00007C
                if ((w_off[21:7] == 15'd0) && (w_off[1:0] == 2'b00)) begin
                    if ((w_off[6:2] >= 5'd1) && (int'(w_off[6:2]) <= NUM_SOURCES) && w_strb4[0]) begin
                        priority_q[w_off[6:2]] <= w_data32[2:0];
                    end
                end else begin
                    case (w_off)
                        ADDR_ENABLE_C0: begin
                            for (int s = 1; s <= NUM_SOURCES; s = s + 1) begin
                                if (w_strb4[s / 8]) begin
                                    enable_c0_q[s] <= w_data32[s];
                                end
                            end
                        end
                        ADDR_ENABLE_C1: begin
                            for (int s = 1; s <= NUM_SOURCES; s = s + 1) begin
                                if (w_strb4[s / 8]) begin
                                    enable_c1_q[s] <= w_data32[s];
                                end
                            end
                        end
                        ADDR_THRESH_C0: begin
                            if (w_strb4[0]) threshold_c0_q <= w_data32[2:0];
                        end
                        ADDR_THRESH_C1: begin
                            if (w_strb4[0]) threshold_c1_q <= w_data32[2:0];
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

    // 保留未使用的 AXI 辅助属性端口以消除 lint 告警
    wire unused_axi_attrs = &{1'b0,
        S_AXI_AWLEN, S_AXI_AWSIZE, S_AXI_AWBURST, S_AXI_AWLOCK,
        S_AXI_AWCACHE, S_AXI_AWPROT, S_AXI_AWQOS, S_AXI_WLAST,
        S_AXI_ARLEN, S_AXI_ARSIZE, S_AXI_ARBURST, S_AXI_ARLOCK,
        S_AXI_ARCACHE, S_AXI_ARPROT, S_AXI_ARQOS, w_hi_lane, r_hi_lane_q};

endmodule
