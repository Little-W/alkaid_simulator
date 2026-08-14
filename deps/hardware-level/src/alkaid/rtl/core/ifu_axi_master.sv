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
    parameter C_M_AXI_DATA_WIDTH = 32  // AXI数据宽度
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
    // 直接分支/JAL 目标在响应/FIFO 选择器前计算遗留预测器仅在关闭压缩指令时使用它；
    // C 模式仍在流对齐后计算目标
    output wire [`INST_ADDR_WIDTH-1:0] direct_target_o,
    input  wire                        jalr_request_hit_i,
    output wire                        jalr_hit_meta_o,
    output wire                        inst_valid_o,  // 指令有效信号输出
    output wire                        pc_stall_o,    // PC暂停信号输出

    // 预测器本地请求表的地址指针和指令入队控制信号
    output wire                        meta_addr_push_o,
    output wire                        meta_addr_push_ptr_o,
    output wire                        meta_addr_rd_ptr_o,
    output wire                        meta_inst_push_o,
    output wire                        meta_inst_wr_ptr_o,
    output wire                        meta_inst_rd_ptr_o,
    output wire                        meta_inst_fifo_empty_o,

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
    reg [`INST_DATA_WIDTH-1:0] inst_fifo_data[INST_FIFO_DEPTH];  // 指令数据FIFO
    reg [`INST_ADDR_WIDTH-1:0] inst_fifo_addr[INST_FIFO_DEPTH];  // 指令地址FIFO
    reg [`INST_ADDR_WIDTH-1:0] inst_fifo_direct_target[INST_FIFO_DEPTH];
    reg [$clog2(INST_FIFO_DEPTH)-1:0] inst_rd_ptr;  // 指令FIFO读指针
    reg [$clog2(INST_FIFO_DEPTH)-1:0] inst_wr_ptr;  // 指令FIFO写指针
    reg [$clog2(INST_FIFO_DEPTH):0] inst_fifo_count;  // 指令FIFO中数据数量
    wire inst_fifo_empty;  // 指令FIFO为空标志
    wire inst_fifo_full;  // 指令FIFO已满标志

    // 跳转地址修正立即更新取指事务编号，但通过本地清理有效位使两个数据 FIFO 逻辑为空
    // 物理状态在下一拍由该有效位重建，使较晚到达的跳转控制不进入 FIFO 计数和指针寄存器的组合输入
    reg fifo_cleanup_pending_q;
    wire [$clog2(ADDR_FIFO_DEPTH)-1:0] addr_rd_ptr_live;
    wire [$clog2(ADDR_FIFO_DEPTH)-1:0] addr_wr_ptr_live;
    wire [$clog2(ADDR_FIFO_DEPTH):0] addr_fifo_count_live;
    wire [$clog2(INST_FIFO_DEPTH)-1:0] inst_rd_ptr_live;
    wire [$clog2(INST_FIFO_DEPTH)-1:0] inst_wr_ptr_live;
    wire [$clog2(INST_FIFO_DEPTH):0] inst_fifo_count_live;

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
    wire [`INST_ADDR_WIDTH-1:0] resp_addr_meta;
    wire [C_M_AXI_ADDR_WIDTH-1:0] resp_addr;
    wire [`INST_ADDR_WIDTH-1:0] selected_inst_addr_meta;
    wire [`INST_DATA_WIDTH-1:0] selected_inst_data;
    wire [`INST_ADDR_WIDTH-1:0] raw_branch_imm;
    wire [`INST_ADDR_WIDTH-1:0] raw_jal_imm;
    wire [`INST_ADDR_WIDTH-1:0] raw_direct_imm;
    wire [`INST_ADDR_WIDTH-1:0] raw_direct_target;
    wire ar_ready_for_req;
    wire axi_ar_req;
    wire [ID_WIDTH-1:0] live_arid;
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

    // 跳转地址修正后的地址和指令 FIFO 都表现为空下一拍再把空状态写回物理指针和计数寄存器，
    // 避免跳转控制直接进入多组 FIFO 寄存器的组合输入
    assign addr_rd_ptr_live = fifo_cleanup_pending_q ?
        {$clog2(ADDR_FIFO_DEPTH){1'b0}} : addr_rd_ptr;
    assign addr_wr_ptr_live = fifo_cleanup_pending_q ?
        {$clog2(ADDR_FIFO_DEPTH){1'b0}} : addr_wr_ptr;
    assign addr_fifo_count_live = fifo_cleanup_pending_q ?
        {($clog2(ADDR_FIFO_DEPTH)+1){1'b0}} :
        addr_fifo_count;
    assign inst_rd_ptr_live = fifo_cleanup_pending_q ?
        {$clog2(INST_FIFO_DEPTH){1'b0}} : inst_rd_ptr;
    assign inst_wr_ptr_live = fifo_cleanup_pending_q ?
        {$clog2(INST_FIFO_DEPTH){1'b0}} : inst_wr_ptr;
    assign inst_fifo_count_live = fifo_cleanup_pending_q ?
        {($clog2(INST_FIFO_DEPTH)+1){1'b0}} : inst_fifo_count;

    // FIFO状态信号
    assign addr_fifo_empty = (addr_fifo_count_live == 0);
    assign addr_fifo_full = (addr_fifo_count_live == ADDR_FIFO_DEPTH);

    // 指令FIFO状态信号
    assign inst_fifo_empty = (inst_fifo_count_live == 0);
    assign inst_fifo_full = (inst_fifo_count_live == INST_FIFO_DEPTH);

    // 请求批次FIFO状态信号
    assign req_id_fifo_empty = (req_id_fifo_count == 0);
    assign req_id_fifo_full = (req_id_fifo_count == REQ_ID_FIFO_DEPTH);
    assign req_id_fifo_top = req_id_fifo[req_id_rd_ptr];

    assign resp_accept = M_AXI_RVALID && M_AXI_RREADY;

    assign read_hsked = resp_accept && !M_AXI_RRESP[1];

    // 物理批处理寄存器在本地清理有效位捕获跳转修正后一拍提交将待处理的一单位增量加入每处可见事务编号使用，
    // 使响应过滤及请求编号保持逐拍等价，同时较晚到达的跳转修正不再进入 arid_reg 时钟使能组合锥
    assign live_arid = arid_reg +
        {{(ID_WIDTH-1){1'b0}}, fifo_cleanup_pending_q};
    assign resp_batch_match =
        !req_id_fifo_empty && req_id_fifo_top == live_arid;

    assign valid_resp = read_hsked && resp_batch_match;
    // 固定宽度模式中，处理器执行的每条指令地址的位 0 固定为零模块复用两个既有地址存储中的该物理位保存请求拍 JALR 命中，
    // 并在地址加法、AXI 地址输出和取指 PC 输出前，将该位恢复为零
    assign resp_addr_meta = addr_fifo[addr_rd_ptr_live];
    assign resp_addr = {
        resp_addr_meta[C_M_AXI_ADDR_WIDTH-1:1],
        1'b0
    };
    assign selected_inst_data = pick_inst_data(M_AXI_RDATA, resp_addr);

    // 在原始 AXI 响应上译码两个 PC 相对直接控制立即数，随后才与指令 FIFO 头合并每个 FIFO 项仅保留一个目标字，
    // 每个 FIFO 项仅保存一个目标字，以控制新增状态规模对于非直接控制指令，该目标字不会被遗留预测器读取，
    // 因为遗留预测器的操作码和有效位条件会禁止使用它
    assign raw_branch_imm = {
        {(`INST_ADDR_WIDTH-12){selected_inst_data[31]}},
        selected_inst_data[7], selected_inst_data[30:25],
        selected_inst_data[11:8], 1'b0
    };
    assign raw_jal_imm = {
        {(`INST_ADDR_WIDTH-20){selected_inst_data[31]}},
        selected_inst_data[19:12], selected_inst_data[20],
        selected_inst_data[30:21], 1'b0
    };
    // JAL 和分支在指令位 3 不同其他操作码不会读取 direct_target 字段，
    // 因此该字段对应的立即数位无需参与后续逻辑计算
    assign raw_direct_imm =
        selected_inst_data[3] ? raw_jal_imm : raw_branch_imm;
    assign raw_direct_target = resp_addr + raw_direct_imm;

    assign inst_fifo_pop_room = !inst_fifo_full || (!stall_axi_i && !inst_fifo_empty);
    assign inst_fifo_push_room = !inst_fifo_full;

    // PC暂停信号输出 - 指令FIFO可边弹边取，只有队列或AR握手真正满时暂停PC
    assign pc_stall_o = (M_AXI_ARVALID && !M_AXI_ARREADY) || addr_fifo_full ||
                        req_id_fifo_full || !inst_fifo_pop_room;
    assign meta_addr_push_o = push_addr_fifo;
    assign meta_addr_push_ptr_o = addr_push_ptr;
    assign meta_addr_rd_ptr_o = addr_rd_ptr_live;
    assign meta_inst_push_o = push_inst_fifo;
    assign meta_inst_wr_ptr_o = inst_wr_ptr_live;
    assign meta_inst_rd_ptr_o = inst_rd_ptr_live;
    assign meta_inst_fifo_empty_o = inst_fifo_empty;

    assign ar_ready_for_req =
        !stall_axi_i && !addr_fifo_full && !req_id_fifo_full &&
        inst_fifo_pop_room;
    assign axi_ar_req = ar_ready_for_req;
    assign push_addr_fifo = axi_ar_req && M_AXI_ARREADY && !addr_fifo_full;

    // 响应一旦匹配当前批次就弹出地址；缓存指令地址由inst FIFO保存
    assign pop_addr_fifo = valid_resp && !addr_fifo_empty;
    assign addr_push_ptr = addr_wr_ptr_live;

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
    assign M_AXI_ARADDR = pc_i;
    assign M_AXI_ARPROT = 3'h0;
    assign M_AXI_ARVALID = axi_ar_req;
    assign M_AXI_RREADY = inst_fifo_push_room;  // RREADY不吃flush/stall组合路径
    assign arid_push_value = live_arid;

    // 读响应错误检测
    wire read_resp_error;
    assign read_resp_error   = resp_accept & M_AXI_RRESP[1] & resp_batch_match;
    assign read_resp_error_o = error_reg;  // 输出错误状态

    always_ff @(posedge clk) begin
        if (push_inst_fifo) begin
            inst_fifo_data[inst_wr_ptr_live] <= selected_inst_data;
            inst_fifo_addr[inst_wr_ptr_live] <= resp_addr_meta;
            inst_fifo_direct_target[inst_wr_ptr_live] <= raw_direct_target;
        end

        if (push_addr_fifo) begin
            addr_fifo[addr_push_ptr] <= {
                M_AXI_ARADDR[`INST_ADDR_WIDTH-1:1],
                jalr_request_hit_i
            };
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
            fifo_cleanup_pending_q <= 1'b0;
            req_id_rd_ptr   <= 0;
            req_id_wr_ptr   <= 0;
            req_id_fifo_count <= 0;
            error_reg       <= 1'b0;
            arid_reg        <= {ID_WIDTH{1'b0}};  // 初始化ARID
        end else begin
            // 当前拍的跳转地址修正只更新本地清理有效位live_arid 在本拍加入该位，
            // arid_reg 在下一拍写入新编号连续出现跳转地址修正时，每拍都只增加一个编号
            fifo_cleanup_pending_q <= jump_flag_i;
            if (fifo_cleanup_pending_q) begin
                arid_reg <= live_arid;
            end

            // 跳转修正拍优先于粘滞错误输出；该逻辑独立于批处理/FIFO 事务编号更新
            if (!jump_flag_i && read_resp_error) begin
                error_reg <= 1'b1;
            end

            // 实体化活动指令 FIFO 状态清理拍的默认分支很重要：即便没有传输，
            // 仍将清理有效位对应的空状态复制到物理寄存器
            case (inst_fifo_op)
                2'b10: begin  // 只推入
                    inst_rd_ptr <= (inst_fifo_count_live == 0) ?
                                   inst_wr_ptr_live : inst_rd_ptr_live;
                    inst_wr_ptr <= inst_wr_ptr_live + 1'd1;
                    inst_fifo_count <= inst_fifo_count_live + 1'd1;
                end
                2'b01: begin  // 只弹出
                    if (inst_fifo_count_live > 0) begin
                        inst_rd_ptr <= inst_rd_ptr_live + 1'd1;
                        inst_wr_ptr <= inst_wr_ptr_live;
                        inst_fifo_count <= inst_fifo_count_live - 1'd1;
                    end
                end
                2'b11: begin  // 同时推入和弹出
                    inst_wr_ptr <= inst_wr_ptr_live + 1'd1;
                    inst_rd_ptr <= inst_rd_ptr_live + 1'd1;
                    inst_fifo_count <= inst_fifo_count_live;
                end
                default: begin  // 2'b00: 无操作
                    if (fifo_cleanup_pending_q) begin
                        inst_rd_ptr <= inst_rd_ptr_live;
                        inst_wr_ptr <= inst_wr_ptr_live;
                        inst_fifo_count <= inst_fifo_count_live;
                    end
                end
            endcase

            // 以相同入队/出队规则实体化活动地址 FIFO 状态，从而在清理有效位所在拍自然保持新的目标/顺序 AR 入队及匹配响应
            case (addr_fifo_op)
                2'b10: begin  // 只推入
                    addr_rd_ptr <= (addr_fifo_count_live == 0) ?
                                   addr_wr_ptr_live : addr_rd_ptr_live;
                    addr_wr_ptr <= addr_wr_ptr_live + 1'd1;
                    addr_fifo_count <= addr_fifo_count_live + 1'd1;
                end
                2'b01: begin  // 只弹出
                    if (addr_fifo_count_live > 0) begin
                        addr_rd_ptr <= addr_rd_ptr_live + 1'd1;
                        addr_wr_ptr <= addr_wr_ptr_live;
                        addr_fifo_count <= addr_fifo_count_live - 1'd1;
                    end
                end
                2'b11: begin  // 同时推入和弹出
                    addr_wr_ptr <= addr_wr_ptr_live + 1'd1;
                    addr_rd_ptr <= addr_rd_ptr_live + 1'd1;
                    addr_fifo_count <= addr_fifo_count_live;
                end
                default: begin  // 2'b00: 无操作
                    if (fifo_cleanup_pending_q) begin
                        addr_rd_ptr <= addr_rd_ptr_live;
                        addr_wr_ptr <= addr_wr_ptr_live;
                        addr_fifo_count <= addr_fifo_count_live;
                    end
                end
            endcase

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
    assign inst_data_o = !inst_fifo_empty ? inst_fifo_data[inst_rd_ptr_live] : selected_inst_data;
    assign selected_inst_addr_meta = !inst_fifo_empty ?
        inst_fifo_addr[inst_rd_ptr_live] : resp_addr_meta;
    assign inst_addr_o = {
        selected_inst_addr_meta[`INST_ADDR_WIDTH-1:1],
        1'b0
    };
    assign jalr_hit_meta_o = selected_inst_addr_meta[0];
    assign direct_target_o = !inst_fifo_empty ?
        inst_fifo_direct_target[inst_rd_ptr_live] : raw_direct_target;
    assign inst_valid_o = !inst_fifo_empty || valid_resp;

endmodule
