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

// 除法模块
// 试商法实现32位整数除法
// 每次除法运算至少需要33个时钟周期才能完成
module div (
    input wire clk,
    input wire rst_n,

    // from ex
    input wire [`REG_DATA_WIDTH-1:0] dividend_i,    // 被除数
    input wire [`REG_DATA_WIDTH-1:0] divisor_i,     // 除数
    input wire                       start_i,       // 开始信号，仅用于触发计算开始
    input wire                       ctrl_ready_i,  // 控制器准备好信号
    input wire [                3:0] op_i,          // 操作类型

    // to ex
    output reg [`REG_DATA_WIDTH-1:0] result_o,  // 除法结果，高32位是余数，低32位是商
    output reg busy_o,  // 正在运算信号
    output reg valid_o  // 输出有效信号
);

    // 状态定义
    typedef enum logic [1:0] {
        STATE_IDLE  = 2'd0,
        STATE_START = 2'd1,
        STATE_CALC  = 2'd2,
        STATE_END   = 2'd3
    } state_t;

    localparam int DIV_WIDTH = `REG_DATA_WIDTH;
    localparam int DIV_COUNT_WIDTH = $clog2(DIV_WIDTH + 1);
    localparam bit SUPPORT_WORD_OPS = (`REG_DATA_WIDTH == 64);

    state_t state;
    reg [`REG_DATA_WIDTH-1:0] dividend_r;
    reg [`REG_DATA_WIDTH-1:0] divisor_r;
    reg [3:0] op_r;
    reg [DIV_COUNT_WIDTH-1:0] count;
    reg [`REG_DATA_WIDTH-1:0] div_result;
    reg [`REG_DATA_WIDTH-1:0] div_remain;
    reg invert_result;

    // 从op_i解析具体操作类型
    wire op_div = (op_r == 4'b0001) | (SUPPORT_WORD_OPS && (op_r == 4'b1001));
    wire op_divu = (op_r == 4'b0010) | (SUPPORT_WORD_OPS && (op_r == 4'b1010));
    wire op_rem = (op_r == 4'b0100) | (SUPPORT_WORD_OPS && (op_r == 4'b1100));
    wire op_remu = (op_r == 4'b1000) | (SUPPORT_WORD_OPS && (op_r == 4'b1111));
    wire op_word = SUPPORT_WORD_OPS && ((op_r == 4'b1001) | (op_r == 4'b1010) |
                                        (op_r == 4'b1100) | (op_r == 4'b1111));
    wire op_signed = op_div | op_rem;
    wire op_quotient = op_div | op_divu;

    function automatic [`REG_DATA_WIDTH-1:0] zext32;
        input [31:0] data;
        begin
            zext32 = `REG_DATA_WIDTH'(data);
        end
    endfunction

    function automatic [`REG_DATA_WIDTH-1:0] sext32;
        input [31:0] data;
        begin
            sext32 = `REG_DATA_WIDTH'($signed(data));
        end
    endfunction

    wire dividend_sign = op_word ? dividend_r[31] : dividend_r[DIV_WIDTH-1];
    wire divisor_sign  = op_word ? divisor_r[31] : divisor_r[DIV_WIDTH-1];
    wire [`REG_DATA_WIDTH-1:0] dividend_full_abs =
        dividend_r[DIV_WIDTH-1] ? (~dividend_r + {{(DIV_WIDTH-1){1'b0}}, 1'b1}) : dividend_r;
    wire [`REG_DATA_WIDTH-1:0] divisor_full_abs =
        divisor_r[DIV_WIDTH-1] ? (~divisor_r + {{(DIV_WIDTH-1){1'b0}}, 1'b1}) : divisor_r;
    wire [31:0] dividend_word_abs =
        dividend_r[31] ? (~dividend_r[31:0] + 32'b1) : dividend_r[31:0];
    wire [31:0] divisor_word_abs =
        divisor_r[31] ? (~divisor_r[31:0] + 32'b1) : divisor_r[31:0];

    wire [`REG_DATA_WIDTH-1:0] dividend_abs =
        op_signed ? (op_word ? zext32(dividend_word_abs) : dividend_full_abs) :
                    (op_word ? zext32(dividend_r[31:0]) : dividend_r);
    wire [`REG_DATA_WIDTH-1:0] divisor_abs =
        op_signed ? (op_word ? zext32(divisor_word_abs) : divisor_full_abs) :
                    (op_word ? zext32(divisor_r[31:0]) : divisor_r);
    wire [`REG_DATA_WIDTH-1:0] dividend_abs_aligned =
        op_word ? (dividend_abs << (DIV_WIDTH - 32)) : dividend_abs;
    wire divisor_is_zero = op_word ? (divisor_r[31:0] == 32'b0) : (divisor_r == `ZeroWord);

    wire [`REG_DATA_WIDTH:0] trial_remainder = {div_remain, dividend_r[DIV_WIDTH-1]};
    wire [`REG_DATA_WIDTH:0] divisor_ext = {1'b0, divisor_r};
    wire [`REG_DATA_WIDTH:0] trial_remainder_sub = trial_remainder - divisor_ext;
    wire trial_ge_divisor = ~trial_remainder_sub[DIV_WIDTH];
    wire [`REG_DATA_WIDTH-1:0] div_remain_tmp =
        trial_ge_divisor ? trial_remainder_sub[DIV_WIDTH-1:0] : trial_remainder[DIV_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] div_result_tmp = {div_result[DIV_WIDTH-2:0], trial_ge_divisor};
    wire [`REG_DATA_WIDTH-1:0] dividend_shift_tmp = {dividend_r[DIV_WIDTH-2:0], 1'b0};

    wire [`REG_DATA_WIDTH-1:0] div_result_signed =
        invert_result ? (~div_result + {{(DIV_WIDTH-1){1'b0}}, 1'b1}) : div_result;
    wire [`REG_DATA_WIDTH-1:0] div_remain_signed =
        invert_result ? (~div_remain + {{(DIV_WIDTH-1){1'b0}}, 1'b1}) : div_remain;
    wire [`REG_DATA_WIDTH-1:0] quotient_result =
        op_word ? sext32(div_result_signed[31:0]) : div_result_signed;
    wire [`REG_DATA_WIDTH-1:0] remainder_result =
        op_word ? sext32(div_remain_signed[31:0]) : div_remain_signed;

    // 状态机实现
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= STATE_IDLE;
            result_o      <= `ZeroWord;
            div_result    <= `ZeroWord;
            div_remain    <= `ZeroWord;
            op_r          <= 4'h0;
            dividend_r    <= `ZeroWord;
            divisor_r     <= `ZeroWord;
            invert_result <= 1'b0;
            busy_o        <= 1'b0;
            valid_o       <= 1'b0;
            count         <= {DIV_COUNT_WIDTH{1'b0}};
        end else begin
            case (state)
                STATE_IDLE: begin
                    if (ctrl_ready_i) begin
                        valid_o <= 1'b0;
                        if (start_i == 1'b1) begin
                            op_r       <= op_i;
                            dividend_r <= dividend_i;
                            divisor_r  <= divisor_i;
                            state      <= STATE_START;
                            busy_o     <= 1'b1;
                        end else begin
                            op_r       <= 3'h0;
                            dividend_r <= `ZeroWord;
                            divisor_r  <= `ZeroWord;
                            result_o   <= `ZeroWord;
                            busy_o     <= 1'b0;
                        end
                    end
                end

                STATE_START: begin
                    valid_o <= 1'b0;
                    // 除数为0
                    if (divisor_is_zero) begin
                        if (op_quotient) begin
                            result_o <= op_word ? sext32(32'hffff_ffff) : {`REG_DATA_WIDTH{1'b1}};
                        end else begin
                            result_o <= op_word ? sext32(dividend_r[31:0]) : dividend_r;
                        end
                        state   <= STATE_IDLE;
                        busy_o  <= 1'b0;
                        valid_o <= 1'b1;
                        // 除数不为0
                    end else begin
                        busy_o     <= 1'b1;
                        count      <= op_word ? DIV_COUNT_WIDTH'(32) : DIV_COUNT_WIDTH'(DIV_WIDTH);
                        state      <= STATE_CALC;
                        div_result <= `ZeroWord;
                        div_remain <= `ZeroWord;
                        dividend_r <= dividend_abs_aligned;
                        divisor_r  <= divisor_abs;

                        // 运算结束后是否要对结果取补码
                        if ((op_div && (dividend_sign ^ divisor_sign)) || (op_rem && dividend_sign)) begin
                            invert_result <= 1'b1;
                        end else begin
                            invert_result <= 1'b0;
                        end
                    end
                end

                STATE_CALC: begin
                    busy_o     <= 1'b1;
                    dividend_r <= dividend_shift_tmp;
                    div_result <= div_result_tmp;
                    div_remain <= div_remain_tmp;
                    count      <= count - {{(DIV_COUNT_WIDTH-1){1'b0}}, 1'b1};
                    if (count == {{(DIV_COUNT_WIDTH-1){1'b0}}, 1'b1}) begin
                        state <= STATE_END;
                    end
                end

                STATE_END: begin
                    state   <= STATE_IDLE;
                    busy_o  <= 1'b0;
                    valid_o <= 1'b1;
                    if (op_quotient) begin
                        result_o <= quotient_result;
                    end else begin
                        result_o <= remainder_result;
                    end
                end

            endcase
        end
    end

endmodule
