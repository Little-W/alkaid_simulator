`timescale 1 ns / 1 ps

// ============================================================================
// 模块名称: linux_bootrom_axi
// 功能描述: Linux 最小启动只读 BootROM（4KB，基址 0x0001_0000，AXI4-Full 从端）
//           内置经 riscv64-unknown-elf-gcc 汇编验证的 RV64I 极简引导程序：
//             0x00: f1402573  csrrs a0, mhartid, zero    // a0 = mhartid (0)
//             0x04: 000015b7  lui   a1, 0x1              // a1 = 0x1000
//             0x08: 87f5859b  addiw a1, a1, -1921        // a1 = 0x087F
//             0x0C: 01459593  slli  a1, a1, 20           // a1 = 0x87F0_0000 (DTB)
//             0x10: 0010029b  addiw t0, zero, 1          // t0 = 1
//             0x14: 01f29293  slli  t0, t0, 31           // t0 = 0x8000_0000 (OpenSBI)
//             0x18: 00028067  jalr  zero, 0(t0)          // 跳转至 OpenSBI 入口
//             0x1C: 00000013  addi  zero, zero, 0        // nop 对齐填充
//           支持单拍及突发读（FIXED/INCR/WRAP），兼容 32/64 位 AXI 数据宽度；
//           写访问完整握手并返回 SLVERR（2'b10），不阻塞总线。
// ============================================================================
module linux_bootrom_axi #(
    parameter int C_S_AXI_ID_WIDTH   = 2,   // AXI ID 位宽
    parameter int C_S_AXI_DATA_WIDTH = 64,  // AXI 数据位宽（支持 32 或 64）
    parameter int C_S_AXI_ADDR_WIDTH = 12   // 4KB 地址宽度（2^12 = 4096B）
) (
    // AXI4-Full 时钟与复位
    input  wire                              S_AXI_ACLK,
    input  wire                              S_AXI_ARESETN,

    // AXI4-Full 写地址通道（只读 ROM，写操作返回 SLVERR）
    input  wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_AWID,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_AWADDR,
    input  wire [7:0]                        S_AXI_AWLEN,
    input  wire [2:0]                        S_AXI_AWSIZE,
    input  wire [1:0]                        S_AXI_AWBURST,
    input  wire                              S_AXI_AWLOCK,
    input  wire [3:0]                        S_AXI_AWCACHE,
    input  wire [2:0]                        S_AXI_AWPROT,
    input  wire [3:0]                        S_AXI_AWQOS,
    input  wire                              S_AXI_AWVALID,
    output wire                              S_AXI_AWREADY,

    // AXI4-Full 写数据通道
    input  wire [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_WDATA,
    input  wire [(C_S_AXI_DATA_WIDTH/8)-1:0] S_AXI_WSTRB,
    input  wire                              S_AXI_WLAST,
    input  wire                              S_AXI_WVALID,
    output wire                              S_AXI_WREADY,

    // AXI4-Full 写响应通道
    output wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_BID,
    output wire [1:0]                        S_AXI_BRESP,
    output wire                              S_AXI_BVALID,
    input  wire                              S_AXI_BREADY,

    // AXI4-Full 读地址通道
    input  wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_ARID,
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     S_AXI_ARADDR,
    input  wire [7:0]                        S_AXI_ARLEN,
    input  wire [2:0]                        S_AXI_ARSIZE,
    input  wire [1:0]                        S_AXI_ARBURST,
    input  wire                              S_AXI_ARLOCK,
    input  wire [3:0]                        S_AXI_ARCACHE,
    input  wire [2:0]                        S_AXI_ARPROT,
    input  wire [3:0]                        S_AXI_ARQOS,
    input  wire                              S_AXI_ARVALID,
    output wire                              S_AXI_ARREADY,

    // AXI4-Full 读数据通道
    output wire [C_S_AXI_ID_WIDTH-1:0]       S_AXI_RID,
    output wire [C_S_AXI_DATA_WIDTH-1:0]     S_AXI_RDATA,
    output wire [1:0]                        S_AXI_RRESP,
    output wire                              S_AXI_RLAST,
    output wire                              S_AXI_RVALID,
    input  wire                              S_AXI_RREADY
);

    // ------------------------------------------------------------------------
    // 经工具链验证的 32 位指令查找函数
    // ------------------------------------------------------------------------
    function automatic logic [31:0] rom_word32(input logic [9:0] word_idx);
        begin
            case (word_idx)
                10'd0:   rom_word32 = 32'hF140_2573; // csrrs a0, mhartid, zero
                10'd1:   rom_word32 = 32'h0000_15B7; // lui   a1, 0x1
                10'd2:   rom_word32 = 32'h87F5_859B; // addiw a1, a1, -1921
                10'd3:   rom_word32 = 32'h0145_9593; // slli  a1, a1, 20  -> 0x87F00000
                10'd4:   rom_word32 = 32'h0010_029B; // addiw t0, zero, 1
                10'd5:   rom_word32 = 32'h01F2_9293; // slli  t0, t0, 31  -> 0x80000000
                10'd6:   rom_word32 = 32'h0002_8067; // jalr  zero, 0(t0)
                default: rom_word32 = 32'h0000_0013; // nop (addi x0, x0, 0)
            endcase
        end
    endfunction

    // 突发下一拍地址计算函数（支持 FIXED / INCR / WRAP）
    function automatic logic [C_S_AXI_ADDR_WIDTH-1:0] next_burst_addr(
        input logic [C_S_AXI_ADDR_WIDTH-1:0] cur_addr,
        input logic [C_S_AXI_ADDR_WIDTH-1:0] start_addr,
        input logic [7:0]                    burst_len,
        input logic [2:0]                    burst_size,
        input logic [1:0]                    burst_type
    );
        logic [C_S_AXI_ADDR_WIDTH-1:0] step_bytes;
        logic [C_S_AXI_ADDR_WIDTH-1:0] wrap_bytes;
        logic [C_S_AXI_ADDR_WIDTH-1:0] wrap_base;
        logic [C_S_AXI_ADDR_WIDTH-1:0] inc_addr;
        begin
            step_bytes = {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1} << burst_size;
            inc_addr   = cur_addr + step_bytes;
            case (burst_type)
                2'b00: next_burst_addr = cur_addr;
                2'b10: begin
                    wrap_bytes = ({{(C_S_AXI_ADDR_WIDTH-8){1'b0}}, burst_len} + {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1}) << burst_size;
                    wrap_base  = start_addr & ~(wrap_bytes - {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1});
                    next_burst_addr = ((inc_addr & ~(wrap_bytes - {{(C_S_AXI_ADDR_WIDTH-1){1'b0}}, 1'b1})) != wrap_base)
                                      ? wrap_base : inc_addr;
                end
                default: next_burst_addr = inc_addr;
            endcase
        end
    endfunction

    // ------------------------------------------------------------------------
    // AXI4-Full 读通道状态机（支持单拍与任意长度突发读）
    // ------------------------------------------------------------------------
    logic                          r_active_q;
    logic [C_S_AXI_ID_WIDTH-1:0]   r_id_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0] r_addr_q;
    logic [C_S_AXI_ADDR_WIDTH-1:0] r_start_q;
    logic [7:0]                    r_len_q;
    logic [7:0]                    r_left_q;
    logic [2:0]                    r_size_q;
    logic [1:0]                    r_burst_q;

    wire ar_fire = S_AXI_ARVALID && S_AXI_ARREADY;
    wire r_fire  = S_AXI_RVALID  && S_AXI_RREADY;

    assign S_AXI_ARREADY = !r_active_q;
    assign S_AXI_RID     = r_id_q;
    assign S_AXI_RRESP   = 2'b00;
    assign S_AXI_RLAST   = r_active_q && (r_left_q == 8'd0);
    assign S_AXI_RVALID  = r_active_q;

    // 按当前读地址输出 32 位或 64 位 ROM 指令数据
    logic [11:0] r_addr12;
    assign r_addr12 = {{(12 - C_S_AXI_ADDR_WIDTH){1'b0}}, r_addr_q};

    generate
        if (C_S_AXI_DATA_WIDTH >= 64) begin : gen_rom_rdata64
            wire [9:0] lo_word_idx = {r_addr12[11:3], 1'b0};
            wire [9:0] hi_word_idx = {r_addr12[11:3], 1'b1};
            assign S_AXI_RDATA = {rom_word32(hi_word_idx), rom_word32(lo_word_idx)};
        end else begin : gen_rom_rdata32
            wire [9:0] word_idx = r_addr12[11:2];
            assign S_AXI_RDATA = rom_word32(word_idx);
        end
    endgenerate

    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            r_active_q <= 1'b0;
            r_id_q     <= '0;
            r_addr_q   <= '0;
            r_start_q  <= '0;
            r_len_q    <= 8'd0;
            r_left_q   <= 8'd0;
            r_size_q   <= 3'd0;
            r_burst_q  <= 2'd0;
        end else begin
            if (ar_fire) begin
                r_active_q <= 1'b1;
                r_id_q     <= S_AXI_ARID;
                r_addr_q   <= S_AXI_ARADDR;
                r_start_q  <= S_AXI_ARADDR;
                r_len_q    <= S_AXI_ARLEN;
                r_left_q   <= S_AXI_ARLEN;
                r_size_q   <= S_AXI_ARSIZE;
                r_burst_q  <= S_AXI_ARBURST;
            end else if (r_fire) begin
                if (r_left_q == 8'd0) begin
                    r_active_q <= 1'b0;
                end else begin
                    r_addr_q <= next_burst_addr(r_addr_q, r_start_q, r_len_q, r_size_q, r_burst_q);
                    r_left_q <= r_left_q - 8'd1;
                end
            end
        end
    end

    // ------------------------------------------------------------------------
    // AXI4-Full 写通道状态机（只读保护：吞掉所有写拍后返回 SLVERR）
    // ------------------------------------------------------------------------
    typedef enum logic [1:0] {
        W_IDLE = 2'b00,
        W_DRAIN = 2'b01,
        W_RESP = 2'b10
    } w_state_t;

    w_state_t                    w_state_q;
    logic [C_S_AXI_ID_WIDTH-1:0] w_id_q;
    logic [7:0]                  w_left_q;

    wire aw_fire = S_AXI_AWVALID && S_AXI_AWREADY;
    wire w_fire  = S_AXI_WVALID  && S_AXI_WREADY;
    wire b_fire  = S_AXI_BVALID  && S_AXI_BREADY;

    assign S_AXI_AWREADY = (w_state_q == W_IDLE);
    assign S_AXI_WREADY  = (w_state_q == W_DRAIN);
    assign S_AXI_BID     = w_id_q;
    assign S_AXI_BRESP   = 2'b10; // SLVERR：只读 BootROM 禁止写入
    assign S_AXI_BVALID  = (w_state_q == W_RESP);

    always_ff @(posedge S_AXI_ACLK or negedge S_AXI_ARESETN) begin
        if (!S_AXI_ARESETN) begin
            w_state_q <= W_IDLE;
            w_id_q    <= '0;
            w_left_q  <= 8'd0;
        end else begin
            case (w_state_q)
                W_IDLE: begin
                    if (aw_fire) begin
                        w_id_q    <= S_AXI_AWID;
                        w_left_q  <= S_AXI_AWLEN;
                        w_state_q <= W_DRAIN;
                    end
                end
                W_DRAIN: begin
                    if (w_fire) begin
                        if ((w_left_q == 8'd0) || S_AXI_WLAST) begin
                            w_state_q <= W_RESP;
                        end else begin
                            w_left_q <= w_left_q - 8'd1;
                        end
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

    // 保留未使用的 AXI 信号以消除 lint 告警
    wire unused_axi_sigs = &{1'b0,
        S_AXI_AWADDR, S_AXI_AWSIZE, S_AXI_AWBURST, S_AXI_AWLOCK,
        S_AXI_AWCACHE, S_AXI_AWPROT, S_AXI_AWQOS,
        S_AXI_WDATA, S_AXI_WSTRB,
        S_AXI_ARLOCK, S_AXI_ARCACHE, S_AXI_ARPROT, S_AXI_ARQOS, r_addr12[2:0]};

endmodule
