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

// PC寄存器模块
module ifu_ifetch #(
    parameter bit ENABLE_C = 1'b0,
    parameter bit ENABLE_DIRECT_PC_BANK = 1'b0
) (

    input wire clk,
    input wire rst_n,

    // 通用取指地址修正处理目标地址预测错误、JAL/JALR 和系统指令等情况
    input wire                        resolved_jump_flag_i,
    // BRU 已完成资格化的通用 PC 修正事件。
    input wire                        bru_pc_redirect_i,
    input wire [`INST_ADDR_WIDTH-1:0] resolved_jump_addr_i,
    // 条件分支方向预测错误使用两项专用输入：
    // - cond_taken：预测为不跳转、实际跳转；
    // - cond_rollback：预测为跳转、实际不跳转。
    input wire                        cond_taken_redirect_i,
    input wire                        cond_rollback_redirect_i,
    input wire [`INST_ADDR_WIDTH-1:0] direct_cond_pc_i,
    input wire                        interrupt_jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] interrupt_jump_addr_i,
    input wire                        direct_predict_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] direct_predict_addr_i,
    input wire                        predict_jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] predict_jump_addr_i,
    // 当通用跳转地址修正或中断需要重新查询预测器时，
    // IFU 在写入 pc_r 的同一时钟沿保存 normal_recovery_fire_i
    // 下一拍，normal_recovery_valid_o 表示 pc_r 已保存正确的取指地址；增强预测器
    // 使用该寄存器值继续查询这样，本拍才得到的跳转控制不会直接改变预测表地址
    input wire                        normal_recovery_fire_i,
    input wire                        stall_pc_i,    // PC暂停信号
    input wire                        axi_arready_i, // AXI读地址通道准备好信号

    output wire [`INST_ADDR_WIDTH-1:0] pc_o,  // PC指针
    output wire [`INST_ADDR_WIDTH-1:0] pc_next_o,
    output wire [`INST_ADDR_WIDTH-1:0] pc_sequential_o,
    // 增强预测器在普通跳转或中断后继续查询时使用该地址。此时可见 PC
    // 必然来自 pc_r，因此无需经过预测地址和条件地址的选择器。
    output wire [`INST_ADDR_WIDTH-1:0] normal_pc_sequential_o,
    output wire                        normal_recovery_valid_o,
    // 输出：非对齐取指信号
    output wire pc_misaligned_o
);

    // PC寄存器和下一个PC值
    reg  [`INST_ADDR_WIDTH-1:0] pc_r;
    reg                         normal_recovery_valid_r;
    wire [`INST_ADDR_WIDTH-1:0] pc_nxt;
    wire [`INST_ADDR_WIDTH-1:0] normal_pc_nxt;

    // 计算实际的PC暂停信号：原有暂停信号或AXI未就绪
    wire                        stall_pc_actual = stall_pc_i || !axi_arready_i;
    // 根据控制信号计算下一个PC值
    wire [`INST_ADDR_WIDTH-1:0] pc_next_seq;

    generate
        if (ENABLE_C) begin : gen_c_pc_step
            wire [`INST_ADDR_WIDTH-1:0] pc_next_word =
                {pc_o[`INST_ADDR_WIDTH-1:2] + {{(`INST_ADDR_WIDTH-3){1'b0}}, 1'b1}, 2'b00};

            assign pc_next_seq = pc_next_word;
            assign pc_misaligned_o = pc_o[0];
        end else begin : gen_rv32_pc_step
            assign pc_next_seq = pc_o + `INST_ADDR_WIDTH'd4;
            assign pc_misaligned_o = |pc_o[1:0];
        end
    endgenerate

    // 已确认的跳转和普通预测都可能在本拍更新 PC。
    // 优先级必须保证执行结果高于预测结果：中断最高；条件方向错误使用已保存的地址；
    // 其余 BRU 地址修正随后处理，最后才允许采用新的预测地址。
    // 当 AXI 未接受取指地址时，PC 保持不变
    wire direct_cond_pc_select =
        cond_taken_redirect_i || cond_rollback_redirect_i;
    wire bru_recovery_fire = bru_pc_redirect_i && !direct_cond_pc_select;
    wire direct_predict_accept =
        direct_predict_flag_i &&
        !interrupt_jump_flag_i &&
        !bru_recovery_fire;

    assign normal_pc_nxt =
        interrupt_jump_flag_i ? interrupt_jump_addr_i :
        direct_cond_pc_select ? direct_cond_pc_i :
        bru_recovery_fire ? resolved_jump_addr_i :
        predict_jump_flag_i ? predict_jump_addr_i :
        stall_pc_actual ? pc_o :
        pc_next_seq;
    assign pc_nxt =
        direct_predict_accept ? direct_predict_addr_i : normal_pc_nxt;

    generate
        if (ENABLE_DIRECT_PC_BANK) begin : gen_direct_pc_bank
            localparam logic [1:0] PC_BANK_NORMAL = 2'b00;
            localparam logic [1:0] PC_BANK_PRED   = 2'b01;
            localparam logic [1:0] PC_BANK_COND   = 2'b10;

            reg [`INST_ADDR_WIDTH-1:0] predict_pc_r;
            reg [`INST_ADDR_WIDTH-1:0] cond_pc_r;
            reg [1:0] pc_bank_sel_r;

            // 常规数据组仅使用较早或已寄存的下一地址，条件和预测数据保存在并行数据组
            //
            // 无预测请求时，预测数据组采样可见 PCAXI 背压可选择该数据组作为保持副本，
            // 无需第五组 32 位寄存器跳转修正和预测请求优先于此备用行为，较晚就绪决定仅改变窄选择器
            wire [`INST_ADDR_WIDTH-1:0] background_pc_nxt =
                interrupt_jump_flag_i ? interrupt_jump_addr_i :
                resolved_jump_flag_i ? resolved_jump_addr_i :
                pc_next_seq;

            reg [1:0] pc_bank_sel_nxt;
            always_comb begin
                pc_bank_sel_nxt = PC_BANK_NORMAL;
                if (interrupt_jump_flag_i) begin
                    pc_bank_sel_nxt = PC_BANK_NORMAL;
                end else if (cond_rollback_redirect_i) begin
                    pc_bank_sel_nxt = PC_BANK_COND;
                end else if (cond_taken_redirect_i) begin
                    pc_bank_sel_nxt = PC_BANK_COND;
                end else if (resolved_jump_flag_i) begin
                    pc_bank_sel_nxt = PC_BANK_NORMAL;
                end else if (direct_predict_flag_i ||
                             predict_jump_flag_i ||
                             stall_pc_actual) begin
                    pc_bank_sel_nxt = PC_BANK_PRED;
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    pc_r <= `PC_RESET_ADDR;
                    pc_bank_sel_r <= PC_BANK_NORMAL;
                    normal_recovery_valid_r <= 1'b0;
                end else begin
                    pc_r <= background_pc_nxt;
                    pc_bank_sel_r <= pc_bank_sel_nxt;
                    normal_recovery_valid_r <= normal_recovery_fire_i;
                end
            end

            always_ff @(posedge clk) begin
                predict_pc_r <= direct_predict_flag_i ?
                    direct_predict_addr_i :
                    predict_jump_flag_i ? predict_jump_addr_i : pc_o;
                cond_pc_r <= direct_cond_pc_i;
            end

            reg [`INST_ADDR_WIDTH-1:0] banked_pc;
            always_comb begin
                case (pc_bank_sel_r)
                    PC_BANK_PRED:   banked_pc = predict_pc_r;
                    PC_BANK_COND:   banked_pc = cond_pc_r;
                    default:        banked_pc = pc_r;
                endcase
            end
            assign pc_o = banked_pc;
            if (ENABLE_C) begin : gen_direct_pc_c_sequential
                assign normal_pc_sequential_o = pc_next_seq;
            end else begin : gen_direct_pc_rv32_sequential
                assign normal_pc_sequential_o =
                    pc_r + `INST_ADDR_WIDTH'd4;
            end

        end else begin : gen_single_pc_bank
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    pc_r <= `PC_RESET_ADDR;
                    normal_recovery_valid_r <= 1'b0;
                end else begin
                    pc_r <= pc_nxt;
                    normal_recovery_valid_r <= normal_recovery_fire_i;
                end
            end

            assign pc_o = pc_r;
            assign normal_pc_sequential_o = pc_next_seq;
        end
    endgenerate

    assign pc_next_o = pc_nxt;
    // pc_r 是唯一由当前拍的跳转修正写入的宽预测恢复状态，其顺序地址完全由下一拍已寄存的 IFU PC 提供
    assign pc_sequential_o = pc_next_seq;
    assign normal_recovery_valid_o = normal_recovery_valid_r;

`ifndef SYNTHESIS
`ifndef DISABLE_SV_ASSERTION
    always @(posedge clk) begin
        if (rst_n === 1'b1) begin
            assert (!(cond_taken_redirect_i && cond_rollback_redirect_i))
                else $error("conditional redirects overlap");
            if (interrupt_jump_flag_i) begin
                assert (pc_nxt == interrupt_jump_addr_i)
                    else $error("interrupt PC priority mismatch");
            end else if (direct_cond_pc_select) begin
                assert (pc_nxt == direct_cond_pc_i)
                    else $error("conditional PC select mismatch");
            end else if (bru_recovery_fire) begin
                assert (pc_nxt == resolved_jump_addr_i)
                    else $error("recovery PC priority mismatch");
            end
        end
    end
`endif
`endif

endmodule
