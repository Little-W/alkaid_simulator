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
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FITCM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
 */

`include "defines.svh"

// 指令获取模块的AXI主机接口
module ifu_axi_master #(
    parameter ID_WIDTH   = 2,   // AXI ID宽度
    parameter C_M_AXI_ADDR_WIDTH = 32,  // AXI地址宽度
    parameter C_M_AXI_DATA_WIDTH = 32   // AXI数据宽度
) (
    // 基本信号
    input wire clk,
    input wire rst_n,

    // 控制信号
    input wire stall_axi_i,  // 无法接受新的指令(Flush或者Stall)
    input wire jump_flag_i,  // 跳转标志信号
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,  // PC指针
    output wire read_resp_error_o,  // 读响应错误信号

    // 输出
    output wire [`INST_DATA_WIDTH-1:0] inst_data_o,   // 指令数据输出
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,   // 指令地址输出
    output wire                        inst_valid_o,  // 指令有效信号输出
    output wire                        pc_stall_o,    // PC暂停信号输出
    output wire                        pc_step_8_o,   // RV64缓存命中且下一取指已发出

    // AXI-Lite读地址通道
    output wire [C_M_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                   2:0] M_AXI_ARPROT,
    output wire                          M_AXI_ARVALID,
    input  wire                          M_AXI_ARREADY,

    // AXI-Lite读数据通道
    input  wire [C_M_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                   1:0] M_AXI_RRESP,
    input  wire                          M_AXI_RVALID,
    output wire                          M_AXI_RREADY
);
    localparam bit WIDE_FETCH = (C_M_AXI_DATA_WIDTH >= 64);

    localparam ADDR_FIFO_DEPTH = 4;  // 地址FIFO深度参数化
    localparam INST_FIFO_DEPTH = 4;  // 指令FIFO深度
    localparam REQ_ID_FIFO_DEPTH = 4;  // 请求批次FIFO深度
    // AXI参数定义
    localparam C_M_AXI_BURST_LEN = 1;  // 突发长度为1，每次只读取一条指令

    // 内部寄存器
    reg error_reg;  // 错误寄存器
    reg [ID_WIDTH-1:0] arid_reg;  // 本地批次标识

    // 地址FIFO实现 - 保存待处理的地址请求
    reg [`INST_ADDR_WIDTH-1:0] addr_fifo[ADDR_FIFO_DEPTH];  // 地址FIFO
    reg [$clog2(ADDR_FIFO_DEPTH)-1:0] addr_rd_ptr;  // 地址FIFO读指针
    reg [$clog2(ADDR_FIFO_DEPTH)-1:0] addr_wr_ptr;  // 地址FIFO写指针
    reg [$clog2(ADDR_FIFO_DEPTH):0] addr_fifo_count;  // 地址FIFO中数据数量
    wire addr_fifo_empty;  // 地址FIFO为空标志
    wire addr_fifo_full;  // 地址FIFO已满标志

    // 指令FIFO实现 - 用于在stall期间缓存收到的指令响应
    reg [`INST_DATA_WIDTH-1:0] inst_fifo_data[INST_FIFO_DEPTH];  // 指令数据FIFO
    reg [`INST_ADDR_WIDTH-1:0] inst_fifo_addr[INST_FIFO_DEPTH];  // 指令地址FIFO
    reg [$clog2(INST_FIFO_DEPTH)-1:0] inst_rd_ptr;  // 指令FIFO读指针
    reg [$clog2(INST_FIFO_DEPTH)-1:0] inst_wr_ptr;  // 指令FIFO写指针
    reg [$clog2(INST_FIFO_DEPTH):0] inst_fifo_count;  // 指令FIFO中数据数量
    wire inst_fifo_empty;  // 指令FIFO为空标志
    wire inst_fifo_full;  // 指令FIFO已满标志
    reg stall_prev;  // 前一周期的stall状态

    reg                        rv64_high_valid;
    reg [`INST_DATA_WIDTH-1:0] rv64_high_inst;
    reg [`INST_ADDR_WIDTH-1:0] rv64_high_addr;

    // 请求批次FIFO - 跟踪尚未返回的请求批次
    reg [ID_WIDTH-1:0] req_id_fifo[REQ_ID_FIFO_DEPTH];  // 请求批次FIFO
    wire [ID_WIDTH-1:0] req_id_fifo_top;  // 请求批次FIFO顶部元素
    reg [$clog2(REQ_ID_FIFO_DEPTH)-1:0] req_id_rd_ptr;  // 请求批次FIFO读指针
    reg [$clog2(REQ_ID_FIFO_DEPTH)-1:0] req_id_wr_ptr;  // 请求批次FIFO写指针
    reg [$clog2(REQ_ID_FIFO_DEPTH):0] req_id_fifo_count;  // 请求批次FIFO中数据数量
    wire req_id_fifo_empty;  // 请求批次FIFO为空标志
    wire req_id_fifo_full;  // 请求批次FIFO已满标志

    // 控制信号
    wire push_addr_fifo;  // 推入数据到地址FIFO
    wire pop_addr_fifo;  // 从地址FIFO读取数据
    wire push_inst_fifo;  // 推入数据到指令FIFO
    wire pop_inst_fifo;  // 从指令FIFO读取数据
    wire push_req_id_fifo;  // 推入数据到请求批次FIFO
    wire pop_req_id_fifo;  // 从请求批次FIFO读取数据
    wire same_cycle_resp;  // 同一周期响应
    wire resp_accept;  // 接收到了AXI响应
    wire resp_batch_match;  // 响应批次是否与当前批次匹配
    wire [1:0] addr_fifo_op;  // 地址FIFO操作类型: {push, pop}
    wire [1:0] inst_fifo_op;  // 指令FIFO操作类型: {push, pop}
    wire [1:0] req_id_fifo_op;  // 请求批次FIFO操作类型: {push, pop}
    wire read_hsked;  // 读握手完成
    wire valid_resp;  // 有效响应信号
    wire [`INST_ADDR_WIDTH-1:0] resp_addr;
    wire [`INST_DATA_WIDTH-1:0] resp_inst_data;
    wire [`INST_DATA_WIDTH-1:0] axi_low_word;
    wire [`INST_DATA_WIDTH-1:0] axi_high_word;
    wire rv64_high_hit;
    wire rv64_high_pending;
    wire rv64_high_wait_fifo;
    wire rv64_cache_fill_hold;
    wire [`INST_ADDR_WIDTH-1:0] next_pair_addr;
    wire inst_fifo_room_after_pop;

    // FIFO状态信号
    assign addr_fifo_empty = (addr_fifo_count == 0);
    assign addr_fifo_full = (addr_fifo_count == ADDR_FIFO_DEPTH);

    // 指令FIFO状态信号
    assign inst_fifo_empty = (inst_fifo_count == 0);
    assign inst_fifo_full = (inst_fifo_count == INST_FIFO_DEPTH);

    // 请求批次FIFO状态信号
    assign req_id_fifo_empty = (req_id_fifo_count == 0);
    assign req_id_fifo_full = (req_id_fifo_count == REQ_ID_FIFO_DEPTH);
    assign req_id_fifo_top = req_id_fifo[req_id_rd_ptr];

    assign resp_accept = M_AXI_RVALID && M_AXI_RREADY;

    assign read_hsked = resp_accept && !M_AXI_RRESP[1];

    // 同一周期响应或FIFO头部批次与当前批次匹配，才认为是当前批次响应
    assign resp_batch_match = same_cycle_resp ||
                              (!req_id_fifo_empty && req_id_fifo_top == arid_reg);

    assign valid_resp = read_hsked && resp_batch_match;
    assign resp_addr = (!addr_fifo_empty) ? addr_fifo[addr_rd_ptr] :
                       (same_cycle_resp ? M_AXI_ARADDR : pc_i);
    assign axi_low_word = M_AXI_RDATA[31:0];
    generate
        if (C_M_AXI_DATA_WIDTH >= 64) begin : gen_axi_high_word
            assign axi_high_word = M_AXI_RDATA[63:32];
        end else begin : gen_axi_high_word_tieoff
            assign axi_high_word = M_AXI_RDATA[31:0];
        end
    endgenerate
    assign resp_inst_data = (WIDE_FETCH && resp_addr[2]) ? axi_high_word : axi_low_word;

    // 同一周期响应检测
    assign same_cycle_resp = M_AXI_ARVALID && M_AXI_ARREADY && resp_accept && req_id_fifo_empty;

    // 推入条件：收到有效地址响应且RID匹配且不是同一周期响应且FIFO未满
    assign push_addr_fifo = M_AXI_ARVALID && M_AXI_ARREADY && !same_cycle_resp && !addr_fifo_full;

    // 地址FIFO只跟踪尚未返回的读请求，收到对应响应后再弹出。
    // 不能在消费inst_fifo缓存指令时一起弹出，否则会把后续响应地址提前错位。
    assign pop_addr_fifo = !same_cycle_resp && valid_resp && !addr_fifo_empty;

    // 地址FIFO操作类型
    assign addr_fifo_op = {push_addr_fifo, pop_addr_fifo && !same_cycle_resp};

    // 指令FIFO控制信号
    // 推入条件： 收到有效响应且处于stall状态，或者指令FIFO非空，且FIFO未满
    assign inst_fifo_room_after_pop = !inst_fifo_full || pop_inst_fifo;
    assign push_inst_fifo = ((valid_resp && (stall_axi_i || !inst_fifo_empty)) &&
                             inst_fifo_room_after_pop);

    // 弹出条件：不处于stall状态且指令FIFO非空
    assign pop_inst_fifo = !stall_axi_i && !inst_fifo_empty;

    // 指令FIFO操作类型
    assign inst_fifo_op = {push_inst_fifo, pop_inst_fifo};

    assign push_req_id_fifo = M_AXI_ARVALID && M_AXI_ARREADY && !same_cycle_resp &&
                              !req_id_fifo_full;
    assign pop_req_id_fifo = resp_accept && !same_cycle_resp && !req_id_fifo_empty;

    // 请求批次FIFO操作类型
    assign req_id_fifo_op = {push_req_id_fifo, pop_req_id_fifo};

    // I/O连接
    // 读地址通道
    assign rv64_high_hit = WIDE_FETCH && rv64_high_valid && !stall_axi_i &&
                           inst_fifo_empty && (pc_i == rv64_high_addr);
    assign rv64_high_pending = WIDE_FETCH && rv64_high_valid && (pc_i == rv64_high_addr);
    assign rv64_high_wait_fifo = rv64_high_pending && !inst_fifo_empty;
    assign rv64_cache_fill_hold = WIDE_FETCH && valid_resp && !stall_axi_i &&
                                  inst_fifo_empty && !resp_addr[2] &&
                                  (pc_i == (resp_addr + {{(`INST_ADDR_WIDTH-3){1'b0}}, 3'd4}));
    assign next_pair_addr = pc_i + {{(`INST_ADDR_WIDTH-3){1'b0}}, 3'd4};

    assign M_AXI_ARADDR = rv64_high_hit ? next_pair_addr : pc_i;
    assign M_AXI_ARPROT = 3'h0;
    assign M_AXI_ARVALID = !stall_axi_i && !addr_fifo_full && !req_id_fifo_full &&
                           inst_fifo_room_after_pop &&
                           !rv64_high_wait_fifo && !rv64_cache_fill_hold;
    assign M_AXI_RREADY = inst_fifo_room_after_pop;  // 当指令FIFO有空间时才接收数据
    assign pc_step_8_o = rv64_high_hit && M_AXI_ARVALID && M_AXI_ARREADY;

    // RV64高半字缓存命中时即使下一取指未被接受，也允许PC先前进到下一条指令，
    // 之后再补发对应取指；cache fill拍保持PC以便下一拍输出高半字。
    assign pc_stall_o = rv64_cache_fill_hold ||
                        (!rv64_high_hit &&
                         ((M_AXI_ARVALID && !M_AXI_ARREADY) || addr_fifo_full ||
                          req_id_fifo_full || inst_fifo_full || rv64_high_wait_fifo));

    // 读响应错误检测
    wire read_resp_error;
    assign read_resp_error   = resp_accept & M_AXI_RRESP[1] & resp_batch_match;
    assign read_resp_error_o = error_reg;  // 输出错误状态

    // FIFO管理和ARID控制逻辑
    always @(posedge clk) begin
        if (rst_n == 1'b0) begin
            addr_rd_ptr     <= 0;
            addr_wr_ptr     <= 0;
            addr_fifo_count <= 0;
            inst_rd_ptr     <= 0;
            inst_wr_ptr     <= 0;
            inst_fifo_count <= 0;
            req_id_rd_ptr   <= 0;
            req_id_wr_ptr   <= 0;
            req_id_fifo_count <= 0;
            rv64_high_valid <= 1'b0;
            rv64_high_inst  <= `INST_NOP;
            rv64_high_addr  <= `ZeroWord;
            error_reg       <= 1'b0;
            arid_reg        <= {ID_WIDTH{1'b0}};  // 初始化ARID
            stall_prev      <= 1'b0;
        end else begin
            stall_prev <= stall_axi_i;

            // 跳转处理：翻转批次标识，清空已缓存指令和地址FIFO
            if (jump_flag_i) begin
                arid_reg        <= arid_reg + 1;  // 循环切换ID
                addr_rd_ptr     <= 0;
                addr_wr_ptr     <= 0;
                addr_fifo_count <= 0;
                inst_rd_ptr     <= 0;
                inst_wr_ptr     <= 0;
                inst_fifo_count <= 0;
                rv64_high_valid <= 1'b0;
            end else begin
                if (rv64_high_hit) begin
                    rv64_high_valid <= 1'b0;
                end
                if (rv64_cache_fill_hold) begin
                    rv64_high_valid <= 1'b1;
                    rv64_high_inst  <= axi_high_word;
                    rv64_high_addr  <= resp_addr + {{(`INST_ADDR_WIDTH-3){1'b0}}, 3'd4};
                end

                // 错误寄存器更新
                if (read_resp_error) begin
                    error_reg <= 1'b1;
                end

                // 指令FIFO管理 - 使用统一的操作逻辑
                case (inst_fifo_op)
                    2'b10: begin  // 只推入
                        inst_fifo_data[inst_wr_ptr] <= resp_inst_data;
                        inst_fifo_addr[inst_wr_ptr] <= resp_addr;
                        inst_wr_ptr <= inst_wr_ptr + 1'd1;
                        if (inst_wr_ptr == INST_FIFO_DEPTH - 1) inst_wr_ptr <= 0;
                        inst_fifo_count <= inst_fifo_count + 1'd1;
                    end
                    2'b01: begin  // 只弹出
                        if (inst_fifo_count > 0) begin
                            // 仅当FIFO非空时才弹出
                            inst_rd_ptr <= inst_rd_ptr + 1'd1;
                            if (inst_rd_ptr == INST_FIFO_DEPTH - 1) inst_rd_ptr <= 0;
                            inst_fifo_count <= inst_fifo_count - 1'd1;
                        end
                    end
                    2'b11: begin  // 同时推入和弹出
                        inst_fifo_data[inst_wr_ptr] <= resp_inst_data;
                        inst_fifo_addr[inst_wr_ptr] <= resp_addr;
                        inst_wr_ptr <= inst_wr_ptr + 1'd1;
                        if (inst_wr_ptr == INST_FIFO_DEPTH - 1) inst_wr_ptr <= 0;
                        inst_rd_ptr <= inst_rd_ptr + 1'd1;
                        if (inst_rd_ptr == INST_FIFO_DEPTH - 1) inst_rd_ptr <= 0;
                        // inst_fifo_count保持不变
                    end
                    default: begin  // 2'b00: 无操作
                        // 保持当前状态
                    end
                endcase

                // 处理FIFO推入和弹出
                case (addr_fifo_op)
                    2'b10: begin  // 只推入
                        addr_fifo[addr_wr_ptr] <= M_AXI_ARADDR;  // 仅保存地址
                        addr_wr_ptr            <= addr_wr_ptr + 1'd1;  // 循环指针
                        if (addr_wr_ptr == ADDR_FIFO_DEPTH - 1) addr_wr_ptr <= 0;  // 循环回到0
                        addr_fifo_count <= addr_fifo_count + 1'd1;
                    end
                    2'b01: begin  // 只弹出
                        if (addr_fifo_count > 0) begin
                            // 仅当FIFO非空时才弹出
                            addr_rd_ptr <= addr_rd_ptr + 1'd1;  // 循环指针
                            if (addr_rd_ptr == ADDR_FIFO_DEPTH - 1)
                                addr_rd_ptr <= 0;  // 循环回到0
                            addr_fifo_count <= addr_fifo_count - 1'd1;
                        end
                    end
                    2'b11: begin  // 同时推入和弹出
                        addr_fifo[addr_wr_ptr] <= M_AXI_ARADDR;  // 仅保存地址
                        addr_wr_ptr            <= addr_wr_ptr + 1'd1;
                        if (addr_wr_ptr == ADDR_FIFO_DEPTH - 1) addr_wr_ptr <= 0;  // 循环回到0
                        addr_rd_ptr <= addr_rd_ptr + 1'd1;
                        if (addr_rd_ptr == ADDR_FIFO_DEPTH - 1) addr_rd_ptr <= 0;  // 循环回到0
                        // addr_fifo_count保持不变
                    end
                    default: begin  // 2'b00: 无操作
                        // 保持当前状态
                    end
                endcase
            end

            // 请求批次FIFO管理：不受jump_flag_i控制
            case (req_id_fifo_op)
                2'b10: begin  // 只推入
                    req_id_fifo[req_id_wr_ptr] <= arid_reg;
                    req_id_wr_ptr <= req_id_wr_ptr + 1'd1;
                    if (req_id_wr_ptr == REQ_ID_FIFO_DEPTH - 1) req_id_wr_ptr <= 0;
                    req_id_fifo_count <= req_id_fifo_count + 1'd1;
                end
                2'b01: begin  // 只弹出
                    if (req_id_fifo_count > 0) begin
                        req_id_rd_ptr <= req_id_rd_ptr + 1'd1;
                        if (req_id_rd_ptr == REQ_ID_FIFO_DEPTH - 1) req_id_rd_ptr <= 0;
                        req_id_fifo_count <= req_id_fifo_count - 1'd1;
                    end
                end
                2'b11: begin  // 同时推入和弹出
                    req_id_fifo[req_id_wr_ptr] <= arid_reg;
                    req_id_wr_ptr <= req_id_wr_ptr + 1'd1;
                    if (req_id_wr_ptr == REQ_ID_FIFO_DEPTH - 1) req_id_wr_ptr <= 0;
                    req_id_rd_ptr <= req_id_rd_ptr + 1'd1;
                    if (req_id_rd_ptr == REQ_ID_FIFO_DEPTH - 1) req_id_rd_ptr <= 0;
                end
                default: begin  // 2'b00: 无操作
                    // 保持当前状态
                end
            endcase
        end
    end

    // 输出逻辑 - 当指令FIFO不空时从FIFO输出，否则直接输出
    assign inst_data_o = !inst_fifo_empty ? inst_fifo_data[inst_rd_ptr] :
                         (rv64_high_hit ? rv64_high_inst : resp_inst_data);
    assign inst_addr_o = !inst_fifo_empty ? inst_fifo_addr[inst_rd_ptr] :
                         (rv64_high_hit ? rv64_high_addr : resp_addr);
    assign inst_valid_o = !inst_fifo_empty || rv64_high_hit || valid_resp;

endmodule
