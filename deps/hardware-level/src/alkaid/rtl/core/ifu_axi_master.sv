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
    parameter C_M_AXI_DATA_WIDTH = 32,  // AXI数据宽度
    parameter bit ENABLE_BPU_ENHANCED = 1'b0,
    parameter int BPU_GHR_BITS = 2
) (
    // 基本信号
    input wire clk,
    input wire rst_n,

    // 控制信号
    input wire stall_axi_i,  // 无法接受新的指令(Flush或者Stall)
    input wire jump_flag_i,  // 跳转标志信号
    input wire fast_redirect_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] fast_redirect_addr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,  // PC指针
    input wire                        pred_taken_i,
    input wire                        is_pred_branch_i,
    input wire                        is_pred_jalr_i,
    input wire [`INST_ADDR_WIDTH-1:0] pred_target_i,
    input wire [BPU_GHR_BITS-1:0]     pred_ghr_i,
    output wire read_resp_error_o,  // 读响应错误信号

    // 输出
    output wire [`INST_DATA_WIDTH-1:0] inst_data_o,   // 指令数据输出
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,   // 指令地址输出
    output wire                        pred_taken_o,
    output wire                        is_pred_branch_o,
    output wire                        is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [BPU_GHR_BITS-1:0]     pred_ghr_o,
    output wire                        inst_valid_o,  // 指令有效信号输出
    output wire [`INST_DATA_WIDTH-1:0] inst1_data_o,
    output wire [`INST_ADDR_WIDTH-1:0] inst1_addr_o,
    output wire                        inst1_valid_o,
    output wire                        pc_stall_o,    // PC暂停信号输出
    output wire                        fast_redirect_fire_o,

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

    localparam ADDR_FIFO_DEPTH = 2;  // 地址FIFO深度参数化
    localparam INST_FIFO_DEPTH = 2;  // 指令FIFO深度
    localparam REQ_ID_FIFO_DEPTH = 2;  // 请求批次FIFO深度
    localparam int INSTS_PER_AXI_BEAT = C_M_AXI_DATA_WIDTH / `INST_DATA_WIDTH;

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
    reg [C_M_AXI_DATA_WIDTH-1:0] inst_fifo_data[INST_FIFO_DEPTH];  // 指令取指beat FIFO
    reg [`INST_ADDR_WIDTH-1:0] inst_fifo_addr[INST_FIFO_DEPTH];  // 指令地址FIFO
    reg [$clog2(INST_FIFO_DEPTH)-1:0] inst_rd_ptr;  // 指令FIFO读指针
    reg [$clog2(INST_FIFO_DEPTH)-1:0] inst_wr_ptr;  // 指令FIFO写指针
    reg [$clog2(INST_FIFO_DEPTH):0] inst_fifo_count;  // 指令FIFO中数据数量
    wire inst_fifo_empty;  // 指令FIFO为空标志
    wire inst_fifo_full;  // 指令FIFO已满标志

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
    wire resp_accept;  // 接收到了AXI响应
    wire resp_batch_match;  // 响应批次是否与当前批次匹配
    wire [1:0] addr_fifo_op;  // 地址FIFO操作类型: {push, pop}
    wire [1:0] inst_fifo_op;  // 指令FIFO操作类型: {push, pop}
    wire [1:0] req_id_fifo_op;  // 请求批次FIFO操作类型: {push, pop}
    wire read_hsked;  // 读握手完成
    wire valid_resp;  // 有效响应信号
    wire inst_fifo_pop_room;
    wire inst_fifo_push_room;
    wire [C_M_AXI_ADDR_WIDTH-1:0] resp_addr;
    wire [C_M_AXI_DATA_WIDTH-1:0] output_fetch_data;
    wire [`INST_DATA_WIDTH-1:0] selected_inst_data;
    wire [`INST_DATA_WIDTH-1:0] selected_inst1_data;
    wire selected_inst1_valid;
    wire ar_ready_for_req;
    wire fast_redirect_req;
    wire axi_ar_req;
    wire fast_redirect_fire;
    wire [ID_WIDTH-1:0] arid_push_value;
    wire [$clog2(ADDR_FIFO_DEPTH)-1:0] addr_push_ptr;

    function automatic [`INST_DATA_WIDTH-1:0] pick_inst_data;
        input [C_M_AXI_DATA_WIDTH-1:0] data;
        input [C_M_AXI_ADDR_WIDTH-1:0] addr;
        integer inst_index;
        begin
            inst_index = (INSTS_PER_AXI_BEAT > 1) ? ((addr / 4) % INSTS_PER_AXI_BEAT) : 0;
            pick_inst_data = data[inst_index*`INST_DATA_WIDTH+:`INST_DATA_WIDTH];
        end
    endfunction

    function automatic [`INST_DATA_WIDTH-1:0] pick_next_inst_data;
        input [C_M_AXI_DATA_WIDTH-1:0] data;
        input [C_M_AXI_ADDR_WIDTH-1:0] addr;
        integer inst_index;
        begin
            inst_index = (INSTS_PER_AXI_BEAT > 1) ? ((addr / 4) % INSTS_PER_AXI_BEAT) : 0;
            if ((INSTS_PER_AXI_BEAT > 1) && (inst_index < (INSTS_PER_AXI_BEAT - 1))) begin
                pick_next_inst_data = data[(inst_index + 1)*`INST_DATA_WIDTH+:`INST_DATA_WIDTH];
            end else begin
                pick_next_inst_data = {`INST_DATA_WIDTH{1'b0}};
            end
        end
    endfunction

    function automatic logic has_next_inst;
        input [C_M_AXI_ADDR_WIDTH-1:0] addr;
        integer inst_index;
        begin
            inst_index = (INSTS_PER_AXI_BEAT > 1) ? ((addr / 4) % INSTS_PER_AXI_BEAT) : 0;
            has_next_inst = (INSTS_PER_AXI_BEAT > 1) &&
                            (inst_index < (INSTS_PER_AXI_BEAT - 1));
        end
    endfunction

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

    // 同步RAM响应必须匹配已入队请求批次，不支持AR/R同周期返回。
    assign resp_batch_match = !req_id_fifo_empty && req_id_fifo_top == arid_reg;

    assign valid_resp = read_hsked && resp_batch_match;
    assign resp_addr = addr_fifo[addr_rd_ptr];
    assign selected_inst_data = pick_inst_data(M_AXI_RDATA, resp_addr);

    assign inst_fifo_pop_room = !inst_fifo_full || (!stall_axi_i && !inst_fifo_empty);
    assign inst_fifo_push_room = !inst_fifo_full;

    // PC暂停信号输出 - 指令FIFO可边弹边取，只有队列或AR握手真正满时暂停PC
    assign pc_stall_o = (M_AXI_ARVALID && !M_AXI_ARREADY) || addr_fifo_full ||
                        req_id_fifo_full || !inst_fifo_pop_room;
    assign fast_redirect_fire_o = fast_redirect_fire;

    assign ar_ready_for_req =
        !stall_axi_i && !addr_fifo_full && !req_id_fifo_full &&
        inst_fifo_pop_room;
    assign fast_redirect_req = ar_ready_for_req && fast_redirect_valid_i;
    assign axi_ar_req = ar_ready_for_req;
    assign fast_redirect_fire = fast_redirect_req && M_AXI_ARREADY;

    assign push_addr_fifo = axi_ar_req && M_AXI_ARREADY && !addr_fifo_full;

    // 响应一旦匹配当前批次就弹出地址；缓存指令地址由inst FIFO保存
    assign pop_addr_fifo = valid_resp && !addr_fifo_empty;
    assign addr_push_ptr = fast_redirect_fire ?
                           {$clog2(ADDR_FIFO_DEPTH){1'b0}} :
                           addr_wr_ptr;

    // 地址FIFO操作类型
    assign addr_fifo_op = {push_addr_fifo, pop_addr_fifo};

    // 指令FIFO控制信号
    // 推入条件：响应无法直通给下游，或者前面已有缓存指令需要保持顺序
    assign push_inst_fifo = valid_resp && (stall_axi_i || !inst_fifo_empty) &&
                            inst_fifo_push_room;

    // 弹出条件：不处于stall状态且指令FIFO非空
    assign pop_inst_fifo = !stall_axi_i && !inst_fifo_empty;

    // 指令FIFO操作类型
    assign inst_fifo_op = {push_inst_fifo, pop_inst_fifo};

    assign push_req_id_fifo = axi_ar_req && M_AXI_ARREADY && !req_id_fifo_full;
    assign pop_req_id_fifo = resp_accept && !req_id_fifo_empty;

    // 请求批次FIFO操作类型
    assign req_id_fifo_op = {push_req_id_fifo, pop_req_id_fifo};

    // I/O连接
    // 读地址通道
    assign M_AXI_ARADDR = fast_redirect_req ? fast_redirect_addr_i : pc_i;
    assign M_AXI_ARPROT = 3'h0;
    assign M_AXI_ARVALID = axi_ar_req;
    assign M_AXI_RREADY = inst_fifo_push_room;  // RREADY不吃flush/stall组合路径
    assign arid_push_value =
        fast_redirect_req ? (arid_reg + {{(ID_WIDTH-1){1'b0}}, 1'b1}) :
        arid_reg;

    // 读响应错误检测
    wire read_resp_error;
    assign read_resp_error   = resp_accept & M_AXI_RRESP[1] & resp_batch_match;
    assign read_resp_error_o = error_reg;  // 输出错误状态

    always_ff @(posedge clk) begin
        if (push_inst_fifo) begin
            inst_fifo_data[inst_wr_ptr] <= M_AXI_RDATA;
            inst_fifo_addr[inst_wr_ptr] <= resp_addr;
        end

        if (push_addr_fifo) begin
            addr_fifo[addr_push_ptr] <= M_AXI_ARADDR;
        end

        if (push_req_id_fifo) begin
            req_id_fifo[req_id_wr_ptr] <= arid_push_value;
        end
    end

    // FIFO管理和ARID控制逻辑
    always_ff @(posedge clk or negedge rst_n) begin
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
            error_reg       <= 1'b0;
            arid_reg        <= {ID_WIDTH{1'b0}};  // 初始化ARID
        end else begin
            // 跳转处理：翻转批次标识，清空已缓存指令和地址FIFO。
            // fast redirect 发出的请求属于跳转后的新批次，需要保留。
            if (fast_redirect_fire) begin
                arid_reg        <= arid_reg + 1;
                addr_rd_ptr     <= 0;
                addr_wr_ptr     <= 1;
                addr_fifo_count <= 1;
                inst_rd_ptr     <= 0;
                inst_wr_ptr     <= 0;
                inst_fifo_count <= 0;
            end else if (jump_flag_i) begin
                arid_reg        <= arid_reg + 1;  // 循环切换ID
                // Empty queues do not require pointer reset. Keeping the write
                // pointers out of the prediction flush cone shortens the IFU path.
                addr_fifo_count <= 0;
                inst_fifo_count <= 0;
            end else begin
                // 错误寄存器更新
                if (read_resp_error) begin
                    error_reg <= 1'b1;
                end

                // 指令FIFO管理 - 使用统一的操作逻辑
                case (inst_fifo_op)
                    2'b10: begin  // 只推入
                        if (inst_fifo_count == 0) begin
                            inst_rd_ptr <= inst_wr_ptr;
                        end
                        inst_wr_ptr <= inst_wr_ptr + 1'd1;
                        inst_fifo_count <= inst_fifo_count + 1'd1;
                    end
                    2'b01: begin  // 只弹出
                        if (inst_fifo_count > 0) begin
                            // 仅当FIFO非空时才弹出
                            inst_rd_ptr <= inst_rd_ptr + 1'd1;
                            inst_fifo_count <= inst_fifo_count - 1'd1;
                        end
                    end
                    2'b11: begin  // 同时推入和弹出
                        inst_wr_ptr <= inst_wr_ptr + 1'd1;
                        inst_rd_ptr <= inst_rd_ptr + 1'd1;
                        // inst_fifo_count保持不变
                    end
                    default: begin  // 2'b00: 无操作
                        // 保持当前状态
                    end
                endcase

                // 处理FIFO推入和弹出
                case (addr_fifo_op)
                    2'b10: begin  // 只推入
                        if (addr_fifo_count == 0) begin
                            addr_rd_ptr <= addr_wr_ptr;
                        end
                        addr_wr_ptr     <= addr_wr_ptr + 1'd1;
                        addr_fifo_count <= addr_fifo_count + 1'd1;
                    end
                    2'b01: begin  // 只弹出
                        if (addr_fifo_count > 0) begin
                            // 仅当FIFO非空时才弹出
                            addr_rd_ptr <= addr_rd_ptr + 1'd1;
                            addr_fifo_count <= addr_fifo_count - 1'd1;
                        end
                    end
                    2'b11: begin  // 同时推入和弹出
                        addr_wr_ptr <= addr_wr_ptr + 1'd1;
                        addr_rd_ptr <= addr_rd_ptr + 1'd1;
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
                    req_id_wr_ptr <= req_id_wr_ptr + 1'd1;
                    req_id_fifo_count <= req_id_fifo_count + 1'd1;
                end
                2'b01: begin  // 只弹出
                    if (req_id_fifo_count > 0) begin
                        req_id_rd_ptr <= req_id_rd_ptr + 1'd1;
                        req_id_fifo_count <= req_id_fifo_count - 1'd1;
                    end
                end
                2'b11: begin  // 同时推入和弹出
                    req_id_wr_ptr <= req_id_wr_ptr + 1'd1;
                    req_id_rd_ptr <= req_id_rd_ptr + 1'd1;
                end
                default: begin  // 2'b00: 无操作
                    // 保持当前状态
                end
            endcase
        end
    end

    // 输出逻辑 - 当指令FIFO不空时从FIFO输出，否则直接输出
    assign output_fetch_data = !inst_fifo_empty ? inst_fifo_data[inst_rd_ptr] : M_AXI_RDATA;
    assign inst_data_o = !inst_fifo_empty ?
                         pick_inst_data(inst_fifo_data[inst_rd_ptr], inst_fifo_addr[inst_rd_ptr]) :
                         selected_inst_data;
    assign inst_addr_o = !inst_fifo_empty ? inst_fifo_addr[inst_rd_ptr] : resp_addr;
    assign inst_valid_o = !inst_fifo_empty || valid_resp;
    assign selected_inst1_data = pick_next_inst_data(output_fetch_data, inst_addr_o);
    assign selected_inst1_valid = has_next_inst(inst_addr_o);
    assign inst1_data_o = selected_inst1_data;
    assign inst1_addr_o = inst_addr_o + `INST_ADDR_WIDTH'd4;
`ifdef ALKAID_ENABLE_C
    assign inst1_valid_o = 1'b0;
`else
    assign inst1_valid_o = inst_valid_o && selected_inst1_valid;
`endif

    generate
        if (ENABLE_BPU_ENHANCED) begin : gen_enhanced_bpu_meta_fifo
            reg addr_fifo_pred_taken [ADDR_FIFO_DEPTH];
            reg addr_fifo_is_pred_branch [ADDR_FIFO_DEPTH];
            reg addr_fifo_is_pred_jalr [ADDR_FIFO_DEPTH];
            reg [`INST_ADDR_WIDTH-1:0] addr_fifo_pred_target [ADDR_FIFO_DEPTH];
            reg [BPU_GHR_BITS-1:0] addr_fifo_pred_ghr [ADDR_FIFO_DEPTH];

            reg inst_fifo_pred_taken [INST_FIFO_DEPTH];
            reg inst_fifo_is_pred_branch [INST_FIFO_DEPTH];
            reg inst_fifo_is_pred_jalr [INST_FIFO_DEPTH];
            reg [`INST_ADDR_WIDTH-1:0] inst_fifo_pred_target [INST_FIFO_DEPTH];
            reg [BPU_GHR_BITS-1:0] inst_fifo_pred_ghr [INST_FIFO_DEPTH];

            always_ff @(posedge clk) begin
                if (push_addr_fifo) begin
                    addr_fifo_pred_taken[addr_push_ptr] <= pred_taken_i;
                    addr_fifo_is_pred_branch[addr_push_ptr] <= is_pred_branch_i;
                    addr_fifo_is_pred_jalr[addr_push_ptr] <= is_pred_jalr_i;
                    addr_fifo_pred_target[addr_push_ptr] <= pred_target_i;
                    addr_fifo_pred_ghr[addr_push_ptr] <= pred_ghr_i;
                end

                if (push_inst_fifo) begin
                    inst_fifo_pred_taken[inst_wr_ptr] <=
                        addr_fifo_pred_taken[addr_rd_ptr];
                    inst_fifo_is_pred_branch[inst_wr_ptr] <=
                        addr_fifo_is_pred_branch[addr_rd_ptr];
                    inst_fifo_is_pred_jalr[inst_wr_ptr] <=
                        addr_fifo_is_pred_jalr[addr_rd_ptr];
                    inst_fifo_pred_target[inst_wr_ptr] <=
                        addr_fifo_pred_target[addr_rd_ptr];
                    inst_fifo_pred_ghr[inst_wr_ptr] <=
                        addr_fifo_pred_ghr[addr_rd_ptr];
                end
            end

            assign pred_taken_o =
                !inst_fifo_empty ? inst_fifo_pred_taken[inst_rd_ptr] :
                                   addr_fifo_pred_taken[addr_rd_ptr];
            assign is_pred_branch_o =
                !inst_fifo_empty ? inst_fifo_is_pred_branch[inst_rd_ptr] :
                                   addr_fifo_is_pred_branch[addr_rd_ptr];
            assign is_pred_jalr_o =
                !inst_fifo_empty ? inst_fifo_is_pred_jalr[inst_rd_ptr] :
                                   addr_fifo_is_pred_jalr[addr_rd_ptr];
            assign pred_target_o =
                !inst_fifo_empty ? inst_fifo_pred_target[inst_rd_ptr] :
                                   addr_fifo_pred_target[addr_rd_ptr];
            assign pred_ghr_o =
                !inst_fifo_empty ? inst_fifo_pred_ghr[inst_rd_ptr] :
                                   addr_fifo_pred_ghr[addr_rd_ptr];
        end else begin : gen_no_enhanced_bpu_meta_fifo
            assign pred_taken_o = 1'b0;
            assign is_pred_branch_o = 1'b0;
            assign is_pred_jalr_o = 1'b0;
            assign pred_target_o = {`INST_ADDR_WIDTH{1'b0}};
            assign pred_ghr_o = {BPU_GHR_BITS{1'b0}};
        end
    endgenerate

endmodule
