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

module div (
    input wire clk,
    input wire rst_n,

    input wire [`REG_DATA_WIDTH-1:0] dividend_i,
    input wire [`REG_DATA_WIDTH-1:0] divisor_i,
    input wire                       start_i,
    input wire                       ctrl_ready_i,
    input wire [                3:0] op_i,

    output reg [`REG_DATA_WIDTH-1:0] result_o,
    output reg busy_o,
    output reg valid_o
);

    generate
        if (`REG_DATA_WIDTH == 64) begin : gen_rv64_small_div
            typedef enum logic [2:0] {
                STATE_IDLE    = 3'd0,
                STATE_START   = 3'd1,
                STATE_STEP_LO = 3'd2,
                STATE_STEP_HI = 3'd3,
                STATE_END     = 3'd4
            } state_t;

            localparam int COUNT_WIDTH = $clog2(`REG_DATA_WIDTH + 1);

            state_t state;
            reg [63:0] dividend_r;
            reg [63:0] divisor_r;
            reg [3:0] op_r;
            reg [COUNT_WIDTH-1:0] count;
            reg [63:0] quotient_r;
            reg [64:0] remain_r;
            reg invert_quotient_r;
            reg invert_remainder_r;
            reg op_word_r;
            reg op_quotient_r;
            reg [64:0] trial_r;
            reg [31:0] sub_low_r;
            reg borrow_low_r;

            function automatic [63:0] zext32;
                input [31:0] data;
                begin
                    zext32 = {32'b0, data};
                end
            endfunction

            function automatic [63:0] sext32;
                input [31:0] data;
                begin
                    sext32 = 64'($signed(data));
                end
            endfunction

            wire op_div = (op_r == 4'b0001) | (op_r == 4'b1001);
            wire op_divu = (op_r == 4'b0010) | (op_r == 4'b1010);
            wire op_rem = (op_r == 4'b0100) | (op_r == 4'b1100);
            wire op_remu = (op_r == 4'b1000) | (op_r == 4'b1111);
            wire op_word = (op_r == 4'b1001) | (op_r == 4'b1010) |
                           (op_r == 4'b1100) | (op_r == 4'b1111);
            wire op_signed = op_div | op_rem;
            wire op_quotient = op_div | op_divu;

            wire dividend_sign = op_word ? dividend_r[31] : dividend_r[63];
            wire divisor_sign = op_word ? divisor_r[31] : divisor_r[63];
            wire [63:0] dividend_full_abs =
                dividend_r[63] ? (~dividend_r + 64'd1) : dividend_r;
            wire [63:0] divisor_full_abs =
                divisor_r[63] ? (~divisor_r + 64'd1) : divisor_r;
            wire [31:0] dividend_word_abs =
                dividend_r[31] ? (~dividend_r[31:0] + 32'd1) : dividend_r[31:0];
            wire [31:0] divisor_word_abs =
                divisor_r[31] ? (~divisor_r[31:0] + 32'd1) : divisor_r[31:0];
            wire [63:0] dividend_abs =
                op_signed ? (op_word ? zext32(dividend_word_abs) : dividend_full_abs) :
                            (op_word ? zext32(dividend_r[31:0]) : dividend_r);
            wire [63:0] divisor_abs =
                op_signed ? (op_word ? zext32(divisor_word_abs) : divisor_full_abs) :
                            (op_word ? zext32(divisor_r[31:0]) : divisor_r);
            wire [63:0] dividend_abs_aligned =
                op_word ? {dividend_abs[31:0], 32'b0} : dividend_abs;
            wire divisor_is_zero =
                op_word ? (divisor_r[31:0] == 32'b0) : (divisor_r == 64'b0);

            wire [64:0] trial_next = {remain_r[63:0], dividend_r[63]};
            wire [32:0] sub_low_next =
                {1'b0, trial_next[31:0]} - {1'b0, divisor_r[31:0]};
            wire [33:0] sub_high_next =
                {1'b0, trial_r[64:32]} -
                {1'b0, 1'b0, divisor_r[63:32]} -
                {{33{1'b0}}, borrow_low_r};
            wire trial_ge_divisor = ~sub_high_next[33];
            wire [64:0] remain_sub_next =
                {sub_high_next[32:0], sub_low_r};
            wire [64:0] remain_after_step =
                trial_ge_divisor ? remain_sub_next : trial_r;
            wire [63:0] quotient_after_step =
                {quotient_r[62:0], trial_ge_divisor};
            wire [63:0] quotient_signed =
                invert_quotient_r ? (~quotient_r + 64'd1) : quotient_r;
            wire [63:0] remainder_signed =
                invert_remainder_r ? (~remain_r[63:0] + 64'd1) : remain_r[63:0];
            wire [63:0] quotient_result =
                op_word_r ? sext32(quotient_signed[31:0]) : quotient_signed;
            wire [63:0] remainder_result =
                op_word_r ? sext32(remainder_signed[31:0]) : remainder_signed;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    state   <= STATE_IDLE;
                    busy_o  <= 1'b0;
                    valid_o <= 1'b0;
                end else begin
                    case (state)
                        STATE_IDLE: begin
                            if (ctrl_ready_i) begin
                                valid_o <= 1'b0;
                                if (start_i) begin
                                    state  <= STATE_START;
                                    busy_o <= 1'b1;
                                end else begin
                                    busy_o <= 1'b0;
                                end
                            end
                        end

                        STATE_START: begin
                            valid_o <= 1'b0;
                            if (divisor_is_zero) begin
                                state   <= STATE_IDLE;
                                busy_o  <= 1'b0;
                                valid_o <= 1'b1;
                            end else begin
                                state  <= STATE_STEP_LO;
                                busy_o <= 1'b1;
                            end
                        end

                        STATE_STEP_LO: begin
                            busy_o <= 1'b1;
                            state  <= STATE_STEP_HI;
                        end

                        STATE_STEP_HI: begin
                            busy_o <= 1'b1;
                            if (count == COUNT_WIDTH'(1)) begin
                                state <= STATE_END;
                            end else begin
                                state <= STATE_STEP_LO;
                            end
                        end

                        STATE_END: begin
                            state   <= STATE_IDLE;
                            busy_o  <= 1'b0;
                            valid_o <= 1'b1;
                        end

                        default: begin
                            state   <= STATE_IDLE;
                            busy_o  <= 1'b0;
                            valid_o <= 1'b0;
                        end
                    endcase
                end
            end

            always_ff @(posedge clk) begin
                case (state)
                    STATE_IDLE: begin
                        if (ctrl_ready_i && start_i) begin
                            op_r       <= op_i;
                            dividend_r <= dividend_i;
                            divisor_r  <= divisor_i;
                        end
                    end

                    STATE_START: begin
                        if (divisor_is_zero) begin
                            if (op_quotient) begin
                                result_o <= op_word ? sext32(32'hffff_ffff) : 64'hffff_ffff_ffff_ffff;
                            end else begin
                                result_o <= op_word ? sext32(dividend_r[31:0]) : dividend_r;
                            end
                        end else begin
                            count              <= op_word ? COUNT_WIDTH'(32) : COUNT_WIDTH'(64);
                            quotient_r         <= 64'b0;
                            remain_r           <= 65'b0;
                            dividend_r         <= dividend_abs_aligned;
                            divisor_r          <= divisor_abs;
                            op_word_r          <= op_word;
                            op_quotient_r      <= op_quotient;
                            invert_quotient_r  <= op_signed && (dividend_sign ^ divisor_sign);
                            invert_remainder_r <= op_signed && dividend_sign;
                        end
                    end

                    STATE_STEP_LO: begin
                        trial_r      <= trial_next;
                        sub_low_r    <= sub_low_next[31:0];
                        borrow_low_r <= sub_low_next[32];
                        dividend_r   <= {dividend_r[62:0], 1'b0};
                    end

                    STATE_STEP_HI: begin
                        quotient_r <= quotient_after_step;
                        remain_r   <= remain_after_step;
                        count      <= count - COUNT_WIDTH'(1);
                    end

                    STATE_END: begin
                        result_o <= op_quotient_r ? quotient_result : remainder_result;
                    end

                    default: begin
                    end
                endcase
            end
        end else begin : gen_rv32_div
            typedef enum logic [1:0] {
                STATE_IDLE  = 2'd0,
                STATE_START = 2'd1,
                STATE_CALC  = 2'd2,
                STATE_END   = 2'd3
            } state_t;

            localparam int DIV_WIDTH = `REG_DATA_WIDTH;
            localparam int DIV_COUNT_WIDTH = $clog2(DIV_WIDTH + 1);
            localparam bit SUPPORT_WORD_OPS = 1'b0;

            state_t state;
            reg [`REG_DATA_WIDTH-1:0] dividend_r;
            reg [`REG_DATA_WIDTH-1:0] divisor_r;
            reg [3:0] op_r;
            reg [DIV_COUNT_WIDTH-1:0] count;
            reg [`REG_DATA_WIDTH-1:0] div_result;
            reg [`REG_DATA_WIDTH-1:0] div_remain;
            reg invert_result;

            wire op_div = (op_r == 4'b0001) | (SUPPORT_WORD_OPS && (op_r == 4'b1001));
            wire op_divu = (op_r == 4'b0010) | (SUPPORT_WORD_OPS && (op_r == 4'b1010));
            wire op_rem = (op_r == 4'b0100) | (SUPPORT_WORD_OPS && (op_r == 4'b1100));
            wire op_remu = (op_r == 4'b1000) | (SUPPORT_WORD_OPS && (op_r == 4'b1111));
            wire op_word = 1'b0;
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

            wire dividend_sign = dividend_r[DIV_WIDTH-1];
            wire divisor_sign  = divisor_r[DIV_WIDTH-1];
            wire [`REG_DATA_WIDTH-1:0] dividend_full_abs =
                dividend_r[DIV_WIDTH-1] ? (~dividend_r + {{(DIV_WIDTH-1){1'b0}}, 1'b1}) : dividend_r;
            wire [`REG_DATA_WIDTH-1:0] divisor_full_abs =
                divisor_r[DIV_WIDTH-1] ? (~divisor_r + {{(DIV_WIDTH-1){1'b0}}, 1'b1}) : divisor_r;

            wire [`REG_DATA_WIDTH-1:0] dividend_abs =
                op_signed ? dividend_full_abs : dividend_r;
            wire [`REG_DATA_WIDTH-1:0] divisor_abs =
                op_signed ? divisor_full_abs : divisor_r;
            wire [`REG_DATA_WIDTH-1:0] dividend_abs_aligned = dividend_abs;
            wire divisor_is_zero = (divisor_r == `ZeroWord);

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
            wire [`REG_DATA_WIDTH-1:0] quotient_result = div_result_signed;
            wire [`REG_DATA_WIDTH-1:0] remainder_result = div_remain_signed;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    state         <= STATE_IDLE;
                    busy_o        <= 1'b0;
                    valid_o       <= 1'b0;
                end else begin
                    case (state)
                        STATE_IDLE: begin
                            if (ctrl_ready_i) begin
                                valid_o <= 1'b0;
                                if (start_i == 1'b1) begin
                                    state      <= STATE_START;
                                    busy_o     <= 1'b1;
                                end else begin
                                    busy_o     <= 1'b0;
                                end
                            end
                        end

                        STATE_START: begin
                            valid_o <= 1'b0;
                            if (divisor_is_zero) begin
                                state   <= STATE_IDLE;
                                busy_o  <= 1'b0;
                                valid_o <= 1'b1;
                            end else begin
                                busy_o     <= 1'b1;
                                state      <= STATE_CALC;
                            end
                        end

                        STATE_CALC: begin
                            busy_o     <= 1'b1;
                            if (count == {{(DIV_COUNT_WIDTH-1){1'b0}}, 1'b1}) begin
                                state <= STATE_END;
                            end
                        end

                        STATE_END: begin
                            state   <= STATE_IDLE;
                            busy_o  <= 1'b0;
                            valid_o <= 1'b1;
                        end

                        default: begin
                        end
                    endcase
                end
            end

            always_ff @(posedge clk) begin
                case (state)
                    STATE_IDLE: begin
                        if (ctrl_ready_i && start_i) begin
                            op_r       <= op_i;
                            dividend_r <= dividend_i;
                            divisor_r  <= divisor_i;
                        end
                    end

                    STATE_START: begin
                        if (divisor_is_zero) begin
                            if (op_quotient) begin
                                result_o <= {`REG_DATA_WIDTH{1'b1}};
                            end else begin
                                result_o <= dividend_r;
                            end
                        end else begin
                            count      <= DIV_COUNT_WIDTH'(DIV_WIDTH);
                            div_result <= `ZeroWord;
                            div_remain <= `ZeroWord;
                            dividend_r <= dividend_abs_aligned;
                            divisor_r  <= divisor_abs;

                            if ((op_div && (dividend_sign ^ divisor_sign)) ||
                                (op_rem && dividend_sign)) begin
                                invert_result <= 1'b1;
                            end else begin
                                invert_result <= 1'b0;
                            end
                        end
                    end

                    STATE_CALC: begin
                        dividend_r <= dividend_shift_tmp;
                        div_result <= div_result_tmp;
                        div_remain <= div_remain_tmp;
                        count      <= count - {{(DIV_COUNT_WIDTH-1){1'b0}}, 1'b1};
                    end

                    STATE_END: begin
                        if (op_quotient) begin
                            result_o <= quotient_result;
                        end else begin
                            result_o <= remainder_result;
                        end
                    end

                    default: begin
                    end
                endcase
            end
        end
    endgenerate

endmodule
