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
`default_nettype none

// ============================================================================
// 模块名称：reg_wb_fifo
// 功能说明：寄存器写回 FIFO，暂存写回数据、目标寄存器编号与提交编号，
//           支持深度 1（单槽寄存器）与深度 2（分布式 RAM + 低位显式触发器槽）配置
// ============================================================================
module reg_wb_fifo #(
    parameter int unsigned FIFO_DEPTH     = 2,                 // FIFO 深度（1 或 2）
    parameter int unsigned FIFO_PTR_WIDTH = $clog2(FIFO_DEPTH) // 指针位宽
) (
    input  wire                        clk,          // 系统时钟
    input  wire                        rst_n,        // 低有效异步复位

    // ---------------- 入队数据与控制 ----------------
    input  wire [`REG_DATA_WIDTH-1:0]  wdata_i,      // 待写回数据
    input  wire [`REG_ADDR_WIDTH-1:0]  waddr_i,      // 目标寄存器编号
    input  wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,  // 提交编号
    input  wire                        push,         // 入队请求
    input  wire                        pop,          // 出队请求（与 push 同拍时允许直接替换队首）

    // ---------------- 出队队首与状态 ----------------
    output wire [`REG_DATA_WIDTH-1:0]  wdata_o,      // 队首写回数据
    output wire [`REG_ADDR_WIDTH-1:0]  waddr_o,      // 队首目标寄存器编号
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,  // 队首提交编号
    output wire                        full,         // 队列满标志
    output wire                        empty,        // 队列空标志
    output wire [FIFO_PTR_WIDTH:0]     count         // 当前已存条目数
);

    // ========================================================================
    // 1. 按深度生成最小硬件实现（深度 1 寄存器 / 深度 2 分布式 RAM）
    // ========================================================================
    generate
        if (FIFO_DEPTH == 1) begin : gen_depth1
            logic [`REG_DATA_WIDTH-1:0]  fifo0_wdata;
            logic [`REG_ADDR_WIDTH-1:0]  fifo0_waddr;
            logic [`COMMIT_ID_WIDTH-1:0] fifo0_commit_id;
            logic                        fifo0_valid;

            // 深度一分支在同拍推入和取出时直接替换数据，保持无空泡吞吐
            always_ff @(posedge clk) begin
                case ({push, pop})
                    2'b10: begin
                        if (!full) begin
                            fifo0_wdata     <= wdata_i;
                            fifo0_waddr     <= waddr_i;
                            fifo0_commit_id <= commit_id_i;
                        end
                    end
                    2'b11: begin
                        if (!empty) begin
                            fifo0_wdata     <= wdata_i;
                            fifo0_waddr     <= waddr_i;
                            fifo0_commit_id <= commit_id_i;
                        end
                    end
                    default: begin
                    end
                endcase
            end

            // fifo0_valid 单独复位；数据寄存器无需复位，因为无效状态不会被接收端读取，可减少复位控制逻辑
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fifo0_valid <= 1'b0;
                end else begin
                    case ({push, pop})
                        2'b10: begin
                            if (!full) begin
                                fifo0_valid <= 1'b1;
                            end
                        end
                        2'b01: begin
                            if (!empty) begin
                                fifo0_valid <= 1'b0;
                            end
                        end
                        2'b11: begin
                            if (!empty) begin
                                fifo0_valid <= 1'b1;
                            end
                        end
                        default: begin
                        end
                    endcase
                end
            end

            assign full        = fifo0_valid;
            assign empty       = !fifo0_valid;
            assign count       = fifo0_valid;
            assign wdata_o     = fifo0_wdata;
            assign waddr_o     = fifo0_waddr;
            assign commit_id_o = fifo0_commit_id;
        end else begin : gen_depth2
            // 深度为二的 ALU 写回 FIFO 使用浅层存储器保存记录，环形指针选择队首并维持 FIFO 顺序
            localparam int unsigned FIFO_DATA_WIDTH =
                `REG_DATA_WIDTH + `REG_ADDR_WIDTH + `COMMIT_ID_WIDTH;

            // 深度为二的 FIFO 使用该存储编码，使 Vivado 将写回记录实现为 LUTRAM
            // RV32 CPOP 结果占 wdata[5:0]（6 位），RV64 CPOP 结果占 wdata[6:0]（7 位）；
            // 将对应低位拆到两个显式触发器槽中，避免最高有效位落入 RAMD32 分布式 RAM 建立时间瓶颈，
            // 其余字段仍保留在分布式 RAM 中，RV32 保持 6 位零改动。
            localparam int unsigned FIFO_SCALAR_WIDTH = (`REG_DATA_WIDTH == 64) ? 7 : 6;

            (* ram_style = "distributed" *)
            logic [FIFO_DATA_WIDTH-FIFO_SCALAR_WIDTH-1:0] fifo_mem [0:1];
            logic [FIFO_SCALAR_WIDTH-1:0]                 fifo_wdata_lo_slot0_q;
            logic [FIFO_SCALAR_WIDTH-1:0]                 fifo_wdata_lo_slot1_q;
            logic                                         read_ptr_q;
            logic                                         write_ptr_q;
            logic [1:0]                                   count_q;

            logic [FIFO_DATA_WIDTH-FIFO_SCALAR_WIDTH-1:0] fifo_mem_wdata;
            logic [FIFO_SCALAR_WIDTH-1:0]                 fifo_head_wdata_lo;
            logic                                         accept_push;
            logic                                         accept_pop;

            assign fifo_mem_wdata = {
                commit_id_i,
                waddr_i,
                wdata_i[`REG_DATA_WIDTH-1:FIFO_SCALAR_WIDTH]
            };
            assign accept_push = push && ((!pop && !full) || (pop && !empty));
            assign accept_pop  = pop && !empty;

            // 深度二数据阵列只在成功入队时写入，读端始终指向最早元素
            always_ff @(posedge clk) begin
                if (accept_push) begin
                    fifo_mem[write_ptr_q] <= fifo_mem_wdata;
                    case (write_ptr_q)
                        1'b0: fifo_wdata_lo_slot0_q <= wdata_i[FIFO_SCALAR_WIDTH-1:0];
                        1'b1: fifo_wdata_lo_slot1_q <= wdata_i[FIFO_SCALAR_WIDTH-1:0];
                        default: begin
                        end
                    endcase
                end
            end

            // 两个指针和计数器共同维护空满状态，允许同拍取出并补入一条记录
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    read_ptr_q  <= 1'b0;
                    write_ptr_q <= 1'b0;
                    count_q     <= 2'd0;
                end else begin
                    if (accept_pop) begin
                        read_ptr_q <= ~read_ptr_q;
                    end
                    if (accept_push) begin
                        write_ptr_q <= ~write_ptr_q;
                    end

                    case ({accept_push, accept_pop})
                        2'b10: count_q <= count_q + 2'd1;
                        2'b01: count_q <= count_q - 2'd1;
                        default: begin
                        end
                    endcase
                end
            end

            assign full  = (count_q == 2'd2);
            assign empty = (count_q == 2'd0);
            assign count = count_q;

            // 未知读指针时，显式槽与原数组未知地址读取一样返回 X
            always_comb begin
                case (read_ptr_q)
                    1'b0:    fifo_head_wdata_lo = fifo_wdata_lo_slot0_q;
                    1'b1:    fifo_head_wdata_lo = fifo_wdata_lo_slot1_q;
                    default: fifo_head_wdata_lo = {FIFO_SCALAR_WIDTH{1'bx}};
                endcase
            end

            assign {commit_id_o, waddr_o, wdata_o[`REG_DATA_WIDTH-1:FIFO_SCALAR_WIDTH]} =
                fifo_mem[read_ptr_q];
            assign wdata_o[FIFO_SCALAR_WIDTH-1:0] = fifo_head_wdata_lo;
        end
    endgenerate

endmodule

// ============================================================================
// 模块名称：reg_wb_ticket_fifo
// 功能说明：面向 P3 提交编号配置的紧凑两项写回队列（仅存数据与提交编号）
//   1. P3 只在 HDU 的提交编号表中记录一次目标寄存器，因此排队的 ALU 结果省去地址字段
//   2. 与 reg_wb_fifo 采用相同两项环形协议，支持同拍 pop/push 替换已释放槽位
// ============================================================================
module reg_wb_ticket_fifo (
    input  wire                        clk,          // 系统时钟
    input  wire                        rst_n,        // 低有效异步复位

    input  wire [`REG_DATA_WIDTH-1:0]  wdata_i,      // 待写回数据
    input  wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,  // 提交编号
    input  wire                        push,         // 入队请求
    input  wire                        pop,          // 出队请求

    output wire [`REG_DATA_WIDTH-1:0]  wdata_o,      // 队首写回数据
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,  // 队首提交编号
    output wire                        full,         // 队列满标志
    output wire                        empty         // 队列空标志
);

    // ========================================================================
    // 1. 局部参数与存储阵列定义（保留分布式 RAM 综合属性）
    // ========================================================================
    localparam int unsigned FIFO_DATA_WIDTH =
        `REG_DATA_WIDTH + `COMMIT_ID_WIDTH;

    (* ram_style = "distributed" *)
    logic [FIFO_DATA_WIDTH-1:0] fifo_mem [0:1];
    logic                       read_ptr_q;
    logic                       write_ptr_q;
    logic [1:0]                 count_q;

    logic                       accept_push;
    logic                       accept_pop;

    // ========================================================================
    // 2. 握手条件与时序更新逻辑
    // ========================================================================
    assign accept_push = push && ((!pop && !full) || (pop && !empty));
    assign accept_pop  = pop && !empty;

    // 仅数据的写回 FIFO 使用同样的两项存储方式，省去不需要的地址字段
    always_ff @(posedge clk) begin
        if (accept_push) begin
            fifo_mem[write_ptr_q] <= {commit_id_i, wdata_i};
        end
    end

    // 读写指针及计数在复位后清空，之后按接受的 push/pop 独立推进
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_ptr_q  <= 1'b0;
            write_ptr_q <= 1'b0;
            count_q     <= 2'd0;
        end else begin
            if (accept_pop) begin
                read_ptr_q <= ~read_ptr_q;
            end
            if (accept_push) begin
                write_ptr_q <= ~write_ptr_q;
            end

            case ({accept_push, accept_pop})
                2'b10: count_q <= count_q + 2'd1;
                2'b01: count_q <= count_q - 2'd1;
                default: begin
                end
            endcase
        end
    end

    // ========================================================================
    // 3. 输出端口连接
    // ========================================================================
    assign full                   = (count_q == 2'd2);
    assign empty                  = (count_q == 2'd0);
    assign {commit_id_o, wdata_o} = fifo_mem[read_ptr_q];

endmodule

`default_nettype wire
