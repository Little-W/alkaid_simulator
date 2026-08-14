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

// reg_wb_fifo 暂存寄存器写回数据、目标寄存器编号和提交编号，使结果来源与写回端可独立握手
module reg_wb_fifo #(
    parameter int unsigned FIFO_DEPTH = 2,
    parameter int unsigned FIFO_PTR_WIDTH = $clog2(FIFO_DEPTH)
) (
    input wire clk,
    input wire rst_n,

    // wdata_i、waddr_i 和 commit_id_i 构成一条待写回记录，push 握手时将其加入 FIFO
    input wire [`REG_DATA_WIDTH-1:0] wdata_i,
    input wire [`REG_ADDR_WIDTH-1:0] waddr_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // push 请求写回记录入队，pop 请求队首记录出队；二者同拍时允许直接替换队首
    input wire push,
    input wire pop,

    // wdata_o、waddr_o 和 commit_id_o 始终给出 FIFO 队首的待写回记录
    output wire [`REG_DATA_WIDTH-1:0] wdata_o,
    output wire [`REG_ADDR_WIDTH-1:0] waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,

    // full、empty 和 count 分别反映 FIFO 容量状态和当前已保存记录数量
    output wire full,
    output wire empty,
    output wire [FIFO_PTR_WIDTH:0] count
);

    // 深度一和深度二分别生成最小寄存器实现，避免小队列推导成通用 RAM
    generate
        if (FIFO_DEPTH == 1) begin : gen_depth1
            reg [`REG_DATA_WIDTH-1:0] fifo0_wdata;
            reg [`REG_ADDR_WIDTH-1:0] fifo0_waddr;
            reg [`COMMIT_ID_WIDTH-1:0] fifo0_commit_id;
            reg fifo0_valid;

            // 深度一分支在同拍推入和取出时直接替换数据，保持无空泡吞吐
            always_ff @(posedge clk) begin
                case ({push, pop})
                    2'b10: begin
                        if (!full) begin
                            fifo0_wdata <= wdata_i;
                            fifo0_waddr <= waddr_i;
                            fifo0_commit_id <= commit_id_i;
                        end
                    end
                    2'b11: begin
                        if (!empty) begin
                            fifo0_wdata <= wdata_i;
                            fifo0_waddr <= waddr_i;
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

            assign full = fifo0_valid;
            assign empty = !fifo0_valid;
            assign count = fifo0_valid;

            assign wdata_o = fifo0_wdata;
            assign waddr_o = fifo0_waddr;
            assign commit_id_o = fifo0_commit_id;
        end else begin : gen_depth2
            // 多项用途仅为两项 ALU 写回队列数据项保存为浅层存储器，而不是每次
            // 直接移动 39 位头寄存器会在每个头位前增加数据选择器；
            // 环形表示将选择并入存储器读取，同时保持队列顺序
            localparam int unsigned FIFO_DATA_WIDTH =
                `REG_DATA_WIDTH + `REG_ADDR_WIDTH + `COMMIT_ID_WIDTH;

            // 采用既有两项指令保留 FIFO 的编码风格，使 Vivado 将数据项存储实现为
            // LUTRAM，而非重新构建由独立选择器驱动的触发器组
            (* ram_style = "distributed" *)
            reg [FIFO_DATA_WIDTH-1:0] fifo_mem [0:1];
            reg                        read_ptr_q;
            reg                        write_ptr_q;
            reg [1:0]                  count_q;

            wire accept_push = push && ((!pop && !full) || (pop && !empty));
            wire accept_pop  = pop && !empty;

            // 深度二数据阵列只在成功入队时写入，读端始终指向最早元素
            always_ff @(posedge clk) begin
                if (accept_push) begin
                    fifo_mem[write_ptr_q] <= {commit_id_i, waddr_i, wdata_i};
                end
            end

            // 双项指针和计数共同维护空满状态，允许同拍消费并补入数据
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

            assign {commit_id_o, waddr_o, wdata_o} = fifo_mem[read_ptr_q];
        end
    endgenerate

endmodule

// 面向 P3 提交编号配置的紧凑两项写回队列
//
// P3 只在 HDU 的提交编号表记录一次目标寄存器，因此排队的 ALU 结果只需要数据和
// 提交编号，不需要重复保存五位 rd 编号该模块与 reg_wb_fifo 分开，使既有配置继续
// 生成原 FIFO 并维持原有时序和面积特征reg_wb_ticket_fifo 仅保存提交编号和数据，
// 供需要较小数据项的旁路场景使用
module reg_wb_ticket_fifo (
    input wire clk,
    input wire rst_n,

    input wire [`REG_DATA_WIDTH-1:0] wdata_i,
    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,
    input wire push,
    input wire pop,

    output wire [`REG_DATA_WIDTH-1:0] wdata_o,
    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,
    output wire full,
    output wire empty
);
    localparam int unsigned FIFO_DATA_WIDTH =
        `REG_DATA_WIDTH + `COMMIT_ID_WIDTH;

    // 此处刻意匹配 reg_wb_fifo 的两项环形协议尤其是同拍 pop/push 会在同一
    // 时钟沿替换已释放项，保持每周期排出一个结果的吞吐
    (* ram_style = "distributed" *)
    reg [FIFO_DATA_WIDTH-1:0] fifo_mem [0:1];
    reg read_ptr_q;
    reg write_ptr_q;
    reg [1:0] count_q;

    wire accept_push = push && ((!pop && !full) || (pop && !empty));
    wire accept_pop = pop && !empty;

    // 仅数据的写回 FIFO 使用同样的两项存储方式，省去不需要的地址字段
    always_ff @(posedge clk) begin
        if (accept_push)
            fifo_mem[write_ptr_q] <= {commit_id_i, wdata_i};
    end

    // 读写指针及有效位在复位后清空，之后按接受的 push/pop 独立推进
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_ptr_q <= 1'b0;
            write_ptr_q <= 1'b0;
            count_q <= 2'd0;
        end else begin
            if (accept_pop)
                read_ptr_q <= ~read_ptr_q;
            if (accept_push)
                write_ptr_q <= ~write_ptr_q;

            case ({accept_push, accept_pop})
                2'b10: count_q <= count_q + 2'd1;
                2'b01: count_q <= count_q - 2'd1;
                default: begin
                end
            endcase
        end
    end

    assign full = (count_q == 2'd2);
    assign empty = (count_q == 2'd0);
    assign {commit_id_o, wdata_o} = fifo_mem[read_ptr_q];

endmodule
