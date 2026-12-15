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

`default_nettype none
`include "defines.svh"

// ============================================================================
// 模块名称: jtag_dtm
// 功能描述: RISC-V Debug Transport Module (v0.13.2) 与 IEEE 1149.1 JTAG TAP。
//           采用系统时钟域过采样方案（对 TCK/TMS/TDI/TRST_N 进行多级触发器同步），
//           避免跨时钟域 FIFO 与下降沿触发器，支持 IDCODE、DTMCS、DMI 与 BYPASS。
// ============================================================================
module jtag_dtm #(
    parameter logic [31:0] IDCODE_VALUE = 32'h1E20_0A6D, // JTAG 器件标识码（LSB 恒为 1）
    parameter int          ABITS        = 7              // DMI 地址位宽（与 DM 保持一致）
) (
    // 系统时钟与低有效异步复位
    input  wire              clk,
    input  wire              rst_n,

    // 标准 JTAG 外部引脚
    input  wire              jtag_tck_i,
    input  wire              jtag_tms_i,
    input  wire              jtag_tdi_i,
    output wire              jtag_tdo_o,
    input  wire              jtag_trst_n_i,

    // DMI 主端接口（连接 jtag_dm）
    output wire              dmi_req_valid_o,
    input  wire              dmi_req_ready_i,
    output wire [ABITS-1:0]  dmi_req_addr_o,
    output wire [31:0]       dmi_req_data_o,
    output wire [1:0]        dmi_req_op_o,

    input  wire              dmi_resp_valid_i,
    input  wire [31:0]       dmi_resp_data_i,
    input  wire [1:0]        dmi_resp_op_i
);

    // ========================================================================
    // 1. 常量与 IEEE 1149.1 TAP 状态机编码
    // ========================================================================
    localparam int IR_BITS     = 5;
    localparam int DMI_SHIFT_W = ABITS + 32 + 2; // 7 + 32 + 2 = 41 位

    localparam logic [IR_BITS-1:0] IR_IDCODE = 5'h01;
    localparam logic [IR_BITS-1:0] IR_DTMCS  = 5'h10;
    localparam logic [IR_BITS-1:0] IR_DMI    = 5'h11;
    localparam logic [IR_BITS-1:0] IR_BYPASS = 5'h1F;

    localparam logic [1:0] DMI_OP_NOP    = 2'b00;
    localparam logic [1:0] DMI_OP_READ   = 2'b01;
    localparam logic [1:0] DMI_OP_WRITE  = 2'b10;

    localparam logic [1:0] DMI_RESP_OK   = 2'b00;
    localparam logic [1:0] DMI_RESP_BUSY = 2'b11;

    typedef enum logic [3:0] {
        TAP_TEST_LOGIC_RESET = 4'h0,
        TAP_RUN_TEST_IDLE    = 4'h1,
        TAP_SELECT_DR_SCAN   = 4'h2,
        TAP_CAPTURE_DR       = 4'h3,
        TAP_SHIFT_DR         = 4'h4,
        TAP_EXIT1_DR         = 4'h5,
        TAP_PAUSE_DR         = 4'h6,
        TAP_EXIT2_DR         = 4'h7,
        TAP_UPDATE_DR        = 4'h8,
        TAP_SELECT_IR_SCAN   = 4'h9,
        TAP_CAPTURE_IR       = 4'hA,
        TAP_SHIFT_IR         = 4'hB,
        TAP_EXIT1_IR         = 4'hC,
        TAP_PAUSE_IR         = 4'hD,
        TAP_EXIT2_IR         = 4'hE,
        TAP_UPDATE_IR        = 4'hF
    } tap_state_e;

    // ========================================================================
    // 2. JTAG 输入引脚同步与 TCK 边沿检测（单时钟域，零 negedge clk）
    // ========================================================================
    logic [2:0] tck_sync_q;
    logic [1:0] tms_sync_q;
    logic [1:0] tdi_sync_q;
    logic [1:0] trst_n_sync_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tck_sync_q    <= 3'b000;
            tms_sync_q    <= 2'b11;
            tdi_sync_q    <= 2'b00;
            trst_n_sync_q <= 2'b00;
        end else begin
            tck_sync_q    <= {tck_sync_q[1:0], jtag_tck_i};
            tms_sync_q    <= {tms_sync_q[0], jtag_tms_i};
            tdi_sync_q    <= {tdi_sync_q[0], jtag_tdi_i};
            trst_n_sync_q <= {trst_n_sync_q[0], jtag_trst_n_i};
        end
    end

    logic tck_rise;
    logic tck_fall;
    logic tms_s;
    logic tdi_s;
    logic trst_n_s;

    assign tck_rise = tck_sync_q[1] && !tck_sync_q[2];
    assign tck_fall = !tck_sync_q[1] && tck_sync_q[2];
    assign tms_s    = tms_sync_q[1];
    assign tdi_s    = tdi_sync_q[1];
    assign trst_n_s = trst_n_sync_q[1];

    // ========================================================================
    // 3. TAP 状态机、IR/DR 移位寄存器与 DMI 事务寄存器
    // ========================================================================
    tap_state_e             tap_state_q;
    tap_state_e             tap_state_d;
    logic [IR_BITS-1:0]     ir_reg_q;
    logic [IR_BITS-1:0]     ir_shift_q;
    logic [DMI_SHIFT_W-1:0] dr_shift_q;
    logic                   tdo_q;

    // DMI 事务状态寄存器
    logic                   dmi_busy_q;
    logic                   dmi_req_valid_q;
    logic [ABITS-1:0]       dmi_req_addr_q;
    logic [31:0]            dmi_req_data_q;
    logic [1:0]             dmi_req_op_q;
    logic [31:0]            dmi_resp_data_q;
    logic [1:0]             dmi_resp_op_q;
    logic [1:0]             sticky_dmistat_q;

    // DTMCS 寄存器读值（version=1 对应 v0.13，abits=7，idle=3）
    logic [31:0] dtmcs_rdata;
    assign dtmcs_rdata = {
        14'd0,
        1'b0,             // dmihardreset (W1C)
        1'b0,             // dmireset (W1C)
        1'b0,
        3'd3,             // idle = 3
        sticky_dmistat_q, // dmistat[11:10]
        ABITS[5:0],       // abits[9:4]
        4'd1              // version[3:0] = 1 (v0.13)
    };

    // TAP 次态组合逻辑（按 IEEE 1149.1 标准状态转移图译码）
    always_comb begin
        tap_state_d = tap_state_q;
        case (tap_state_q)
            TAP_TEST_LOGIC_RESET: tap_state_d = tms_s ? TAP_TEST_LOGIC_RESET : TAP_RUN_TEST_IDLE;
            TAP_RUN_TEST_IDLE:    tap_state_d = tms_s ? TAP_SELECT_DR_SCAN   : TAP_RUN_TEST_IDLE;
            TAP_SELECT_DR_SCAN:   tap_state_d = tms_s ? TAP_SELECT_IR_SCAN   : TAP_CAPTURE_DR;
            TAP_CAPTURE_DR:       tap_state_d = tms_s ? TAP_EXIT1_DR         : TAP_SHIFT_DR;
            TAP_SHIFT_DR:         tap_state_d = tms_s ? TAP_EXIT1_DR         : TAP_SHIFT_DR;
            TAP_EXIT1_DR:         tap_state_d = tms_s ? TAP_UPDATE_DR        : TAP_PAUSE_DR;
            TAP_PAUSE_DR:         tap_state_d = tms_s ? TAP_EXIT2_DR         : TAP_PAUSE_DR;
            TAP_EXIT2_DR:         tap_state_d = tms_s ? TAP_UPDATE_DR        : TAP_SHIFT_DR;
            TAP_UPDATE_DR:        tap_state_d = tms_s ? TAP_SELECT_DR_SCAN   : TAP_RUN_TEST_IDLE;
            TAP_SELECT_IR_SCAN:   tap_state_d = tms_s ? TAP_TEST_LOGIC_RESET : TAP_CAPTURE_IR;
            TAP_CAPTURE_IR:       tap_state_d = tms_s ? TAP_EXIT1_IR         : TAP_SHIFT_IR;
            TAP_SHIFT_IR:         tap_state_d = tms_s ? TAP_EXIT1_IR         : TAP_SHIFT_IR;
            TAP_EXIT1_IR:         tap_state_d = tms_s ? TAP_UPDATE_IR        : TAP_PAUSE_IR;
            TAP_PAUSE_IR:         tap_state_d = tms_s ? TAP_EXIT2_IR         : TAP_PAUSE_IR;
            TAP_EXIT2_IR:         tap_state_d = tms_s ? TAP_UPDATE_IR        : TAP_SHIFT_IR;
            TAP_UPDATE_IR:        tap_state_d = tms_s ? TAP_SELECT_DR_SCAN   : TAP_RUN_TEST_IDLE;
            default:              tap_state_d = TAP_TEST_LOGIC_RESET;
        endcase
    end

    // ========================================================================
    // 4. TAP 主时序与 DMI 事务调度
    // ========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tap_state_q      <= TAP_TEST_LOGIC_RESET;
            ir_reg_q         <= IR_IDCODE;
            ir_shift_q       <= 5'b00001;
            dr_shift_q       <= {DMI_SHIFT_W{1'b0}};
            tdo_q            <= 1'b0;
            dmi_busy_q       <= 1'b0;
            dmi_req_valid_q  <= 1'b0;
            dmi_req_addr_q   <= {ABITS{1'b0}};
            dmi_req_data_q   <= 32'd0;
            dmi_req_op_q     <= DMI_OP_NOP;
            dmi_resp_data_q  <= 32'd0;
            dmi_resp_op_q    <= DMI_RESP_OK;
            sticky_dmistat_q <= DMI_RESP_OK;
        end else if (!trst_n_s) begin
            tap_state_q      <= TAP_TEST_LOGIC_RESET;
            ir_reg_q         <= IR_IDCODE;
            ir_shift_q       <= 5'b00001;
            dr_shift_q       <= {DMI_SHIFT_W{1'b0}};
            tdo_q            <= 1'b0;
            dmi_busy_q       <= 1'b0;
            dmi_req_valid_q  <= 1'b0;
            dmi_req_op_q     <= DMI_OP_NOP;
            dmi_resp_op_q    <= DMI_RESP_OK;
            sticky_dmistat_q <= DMI_RESP_OK;
        end else begin
            // 1) DMI 请求握手与响应接收（系统时钟域每拍检查）
            if (dmi_req_valid_q && dmi_req_ready_i) begin
                dmi_req_valid_q <= 1'b0;
            end
            if (dmi_busy_q && dmi_resp_valid_i) begin
                dmi_busy_q      <= 1'b0;
                dmi_resp_data_q <= dmi_resp_data_i;
                dmi_resp_op_q   <= dmi_resp_op_i;
                if (dmi_resp_op_i != DMI_RESP_OK && sticky_dmistat_q == DMI_RESP_OK) begin
                    sticky_dmistat_q <= dmi_resp_op_i;
                end
            end

            // 2) TCK 上升沿采样 TMS/TDI 并推进 TAP 状态机
            if (tck_rise) begin
                tap_state_q <= tap_state_d;

                case (tap_state_q)
                    TAP_TEST_LOGIC_RESET: begin
                        ir_reg_q <= IR_IDCODE;
                    end

                    TAP_CAPTURE_IR: begin
                        ir_shift_q <= 5'b00001; // IEEE 1149.1 要求最低两位为 2'b01
                    end

                    TAP_SHIFT_IR: begin
                        ir_shift_q <= {tdi_s, ir_shift_q[IR_BITS-1:1]};
                    end

                    TAP_UPDATE_IR: begin
                        ir_reg_q <= ir_shift_q;
                    end

                    TAP_CAPTURE_DR: begin
                        dr_shift_q <= {DMI_SHIFT_W{1'b0}};
                        case (ir_reg_q)
                            IR_IDCODE: begin
                                dr_shift_q[31:0] <= IDCODE_VALUE;
                            end
                            IR_DTMCS: begin
                                dr_shift_q[31:0] <= dtmcs_rdata;
                            end
                            IR_DMI: begin
                                if (dmi_busy_q) begin
                                    dr_shift_q       <= {dmi_req_addr_q, 32'd0, DMI_RESP_BUSY};
                                    sticky_dmistat_q <= DMI_RESP_BUSY;
                                end else if (sticky_dmistat_q != DMI_RESP_OK) begin
                                    dr_shift_q <= {dmi_req_addr_q, dmi_resp_data_q, sticky_dmistat_q};
                                end else begin
                                    dr_shift_q <= {dmi_req_addr_q, dmi_resp_data_q, dmi_resp_op_q};
                                end
                            end
                            default: begin
                                dr_shift_q[0] <= 1'b0; // BYPASS
                            end
                        endcase
                    end

                    TAP_SHIFT_DR: begin
                        case (ir_reg_q)
                            IR_IDCODE,
                            IR_DTMCS: begin
                                dr_shift_q[31:0] <= {tdi_s, dr_shift_q[31:1]};
                            end
                            IR_DMI: begin
                                dr_shift_q <= {tdi_s, dr_shift_q[DMI_SHIFT_W-1:1]};
                            end
                            default: begin
                                dr_shift_q[0] <= tdi_s; // BYPASS 1 位移位
                            end
                        endcase
                    end

                    TAP_UPDATE_DR: begin
                        if (ir_reg_q == IR_DTMCS) begin
                            if (dr_shift_q[16] || dr_shift_q[17]) begin
                                sticky_dmistat_q <= DMI_RESP_OK;
                                dmi_resp_op_q    <= DMI_RESP_OK;
                            end
                            if (dr_shift_q[17]) begin
                                dmi_busy_q      <= 1'b0;
                                dmi_req_valid_q <= 1'b0;
                            end
                        end else if (ir_reg_q == IR_DMI) begin
                            if ((dr_shift_q[1:0] == DMI_OP_READ) ||
                                (dr_shift_q[1:0] == DMI_OP_WRITE)) begin
                                if (!dmi_busy_q && (sticky_dmistat_q == DMI_RESP_OK)) begin
                                    dmi_busy_q      <= 1'b1;
                                    dmi_req_valid_q <= 1'b1;
                                    dmi_req_addr_q  <= dr_shift_q[DMI_SHIFT_W-1:34];
                                    dmi_req_data_q  <= dr_shift_q[33:2];
                                    dmi_req_op_q    <= dr_shift_q[1:0];
                                end else begin
                                    sticky_dmistat_q <= DMI_RESP_BUSY;
                                end
                            end
                        end
                    end

                    default: begin
                    end
                endcase
            end

            // 3) TCK 下降沿更新 TDO 输出，满足标准 JTAG 时序建立保持要求
            if (tck_fall) begin
                if (tap_state_q == TAP_SHIFT_IR) begin
                    tdo_q <= ir_shift_q[0];
                end else if (tap_state_q == TAP_SHIFT_DR) begin
                    tdo_q <= dr_shift_q[0];
                end else begin
                    tdo_q <= 1'b0;
                end
            end
        end
    end

    // ========================================================================
    // 5. 输出端口连接
    // ========================================================================
    assign jtag_tdo_o      = tdo_q;
    assign dmi_req_valid_o = dmi_req_valid_q;
    assign dmi_req_addr_o  = dmi_req_addr_q;
    assign dmi_req_data_o  = dmi_req_data_q;
    assign dmi_req_op_o    = dmi_req_op_q;

endmodule

`default_nettype wire
