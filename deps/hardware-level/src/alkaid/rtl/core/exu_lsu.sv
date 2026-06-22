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

// 地址生成单元 - 处理内存访问和相关寄存器操作
module exu_lsu #(
    // AXI接口参数
    parameter C_M_AXI_ID_WIDTH     = 2,
    parameter C_M_AXI_ADDR_WIDTH   = 32,
    parameter C_M_AXI_DATA_WIDTH   = 32,
    parameter C_M_AXI_AWUSER_WIDTH = 1,
    parameter C_M_AXI_ARUSER_WIDTH = 1,
    parameter C_M_AXI_WUSER_WIDTH  = 1,
    parameter C_M_AXI_RUSER_WIDTH  = 1,
    parameter C_M_AXI_BUSER_WIDTH  = 1
) (
    input wire clk,   // 时钟输入
    input wire rst_n,

    input wire req_mem_i,
    input wire mem_op_lb_i,
    input wire mem_op_lh_i,
    input wire mem_op_lw_i,
    input wire mem_op_lbu_i,
    input wire mem_op_lhu_i,
    input wire mem_op_lwu_i,
    input wire mem_op_ld_i,
    input wire       mem_op_load_i,
    input wire       mem_op_store_i,
    input wire [4:0] rd_addr_i,

    // 的输入信号，直接提供写数据相关信号
    input wire [C_M_AXI_ADDR_WIDTH-1:0] mem_addr_i,
    input wire [`REG_DATA_WIDTH-1:0] mem_wdata_i,

    input wire [C_M_AXI_DATA_WIDTH/8-1:0] mem_wmask_i,

    input wire [`COMMIT_ID_WIDTH-1:0] commit_id_i,

    // 中断信号
    input wire int_assert_i,

    // 访存阻塞指示输出
    output wire mem_stall_o,

    // 指示当前是否有未完成的传输事务
    output wire mem_busy_o,

    // 寄存器写回接口
    output wire [`REG_DATA_WIDTH-1:0] reg_wdata_o,
    output wire                       reg_we_o,
    output wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o,

    output wire [`COMMIT_ID_WIDTH-1:0] commit_id_o,

    // AXI-Lite Master接口
    // 写地址通道
    output wire [  C_M_AXI_ADDR_WIDTH-1:0] M_AXI_AWADDR,
    output wire [                     2:0] M_AXI_AWPROT,
    output wire                            M_AXI_AWVALID,
    input  wire                            M_AXI_AWREADY,

    // 写数据通道
    output wire [  C_M_AXI_DATA_WIDTH-1:0] M_AXI_WDATA,
    output wire [C_M_AXI_DATA_WIDTH/8-1:0] M_AXI_WSTRB,
    output wire                            M_AXI_WVALID,
    input  wire                            M_AXI_WREADY,

    // 写响应通道
    input  wire [                    1:0] M_AXI_BRESP,
    input  wire                           M_AXI_BVALID,
    output wire                           M_AXI_BREADY,

    // 读地址通道
    output wire [  C_M_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [                     2:0] M_AXI_ARPROT,
    output wire                            M_AXI_ARVALID,
    input  wire                            M_AXI_ARREADY,

    // 读数据通道
    input  wire [ C_M_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [                   1:0] M_AXI_RRESP,
    input  wire                          M_AXI_RVALID,
    output wire                          M_AXI_RREADY
);
    // 内部信号定义
    localparam int BUS_BYTES = C_M_AXI_DATA_WIDTH / 8;
    localparam int BUS_BYTE_IDX_WIDTH = $clog2(BUS_BYTES);
    localparam logic [C_M_AXI_ADDR_WIDTH-1:0] DTCM_BASE_ADDR_L = `DTCM_BASE_ADDR;
    localparam logic [2:0] LOAD_TYPE_LB  = 3'd0;
    localparam logic [2:0] LOAD_TYPE_LH  = 3'd1;
    localparam logic [2:0] LOAD_TYPE_LW  = 3'd2;
    localparam logic [2:0] LOAD_TYPE_LBU = 3'd3;
    localparam logic [2:0] LOAD_TYPE_LHU = 3'd4;
    localparam logic [2:0] LOAD_TYPE_LWU = 3'd5;
    localparam logic [2:0] LOAD_TYPE_LD  = 3'd6;

    wire [BUS_BYTE_IDX_WIDTH-1:0] mem_addr_index;
    wire       valid_op;  // 有效操作信号（无中断且有内存请求）
    wire       effective_addr_is_dmem;
    wire [2:0] mem_load_type_i =
        mem_op_lb_i ? LOAD_TYPE_LB :
        mem_op_lh_i ? LOAD_TYPE_LH :
        mem_op_lbu_i ? LOAD_TYPE_LBU :
        mem_op_lhu_i ? LOAD_TYPE_LHU :
        (`IS_RV64 && mem_op_lwu_i) ? LOAD_TYPE_LWU :
        (`IS_RV64 && mem_op_ld_i) ? LOAD_TYPE_LD :
        LOAD_TYPE_LW;

    // 添加之前隐式声明的信号
    wire       read_req_valid;
    wire       write_req_valid;

    // 输入请求FIFO相关参数和信号
    localparam INPUT_FIFO_DEPTH = 4;
    localparam INPUT_FIFO_PTR_WIDTH = $clog2(INPUT_FIFO_DEPTH);
    localparam INPUT_FIFO_CNT_WIDTH = $clog2(INPUT_FIFO_DEPTH + 1);

    // 输入请求FIFO指针、计数器和状态
    reg [INPUT_FIFO_PTR_WIDTH-1:0] input_fifo_wr_ptr;
    reg [INPUT_FIFO_PTR_WIDTH-1:0] input_fifo_rd_ptr;
    reg [INPUT_FIFO_CNT_WIDTH-1:0] input_fifo_count;

    // 输入请求FIFO数组
    reg [2:0] input_fifo_load_type[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_load[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_store[0:INPUT_FIFO_DEPTH-1];
    reg [4:0] input_fifo_rd_addr[0:INPUT_FIFO_DEPTH-1];
    reg [C_M_AXI_ADDR_WIDTH-1:0] input_fifo_mem_addr[0:INPUT_FIFO_DEPTH-1];
    reg [`REG_DATA_WIDTH-1:0] input_fifo_mem_wdata[0:INPUT_FIFO_DEPTH-1];
    reg [C_M_AXI_DATA_WIDTH/8-1:0] input_fifo_mem_wmask[0:INPUT_FIFO_DEPTH-1];
    reg [`COMMIT_ID_WIDTH-1:0] input_fifo_commit_id[0:INPUT_FIFO_DEPTH-1];

    // 输入FIFO状态信号
    wire input_fifo_empty;
    wire input_fifo_full;
    wire input_fifo_wr_en;
    wire input_fifo_rd_en;
    wire input_fifo_wr_allow;  // 允许写入
    wire input_fifo_rd_allow;  // 允许读取
    wire [                     1:0] input_fifo_op;        // FIFO操作码：00-无操作，01-只弹出，10-只推入，11-同时推入弹出

    // 输入FIFO状态计算 - 使用计数器
    assign input_fifo_empty = (input_fifo_count == {INPUT_FIFO_CNT_WIDTH{1'b0}});
    assign input_fifo_full = (input_fifo_count == INPUT_FIFO_DEPTH[INPUT_FIFO_CNT_WIDTH-1:0]);

    // 输入FIFO保护机制
    assign input_fifo_wr_allow = !input_fifo_full;
    assign input_fifo_rd_allow = !input_fifo_empty;

    // 输入源选择 - 如果FIFO非空则使用FIFO输出，否则使用直接输入
    wire effective_req_mem_i = input_fifo_empty ? req_mem_i : 1'b1;
    wire [2:0] effective_load_type_i =
        input_fifo_empty ? mem_load_type_i : input_fifo_load_type[input_fifo_rd_ptr];
    wire effective_mem_op_load_i = input_fifo_empty ? mem_op_load_i : input_fifo_mem_op_load[input_fifo_rd_ptr];
    wire effective_mem_op_store_i = input_fifo_empty ? mem_op_store_i : input_fifo_mem_op_store[input_fifo_rd_ptr];
    wire [4:0] effective_rd_addr_i = input_fifo_empty ? rd_addr_i : input_fifo_rd_addr[input_fifo_rd_ptr];
    wire [C_M_AXI_ADDR_WIDTH-1:0] effective_mem_addr_i = input_fifo_empty ? mem_addr_i : input_fifo_mem_addr[input_fifo_rd_ptr];
    wire [`REG_DATA_WIDTH-1:0] effective_mem_wdata_i = input_fifo_empty ? mem_wdata_i : input_fifo_mem_wdata[input_fifo_rd_ptr];
    wire [C_M_AXI_DATA_WIDTH/8-1:0] effective_mem_wmask_i = input_fifo_empty ? mem_wmask_i : input_fifo_mem_wmask[input_fifo_rd_ptr];
    wire [`COMMIT_ID_WIDTH-1:0] effective_commit_id_i = input_fifo_empty ? commit_id_i : input_fifo_commit_id[input_fifo_rd_ptr];

    // 输入FIFO控制逻辑 - 简化为普通请求处理
    wire input_request_accepted = effective_req_mem_i && !int_assert_i &&
                                  ((effective_mem_op_load_i && M_AXI_ARVALID && M_AXI_ARREADY) ||
                                   (effective_mem_op_store_i && M_AXI_AWVALID && M_AXI_AWREADY));

    // MEM请求出现时先写入输入FIFO；若FIFO为空且本拍已被AXI接受，则同拍弹出，
    // 保持直通语义，同时避免FIFO写CE经过AXI ready/IFU/BRU长组合路径。
    wire should_push_input_fifo = req_mem_i && !int_assert_i && input_fifo_wr_allow;

    // 输入FIFO写入使能
    assign input_fifo_wr_en = should_push_input_fifo;

    // 输入FIFO读取使能 - FIFO为空时允许push+pop丢弃已直通接受的当前请求
    assign input_fifo_rd_en = (input_fifo_rd_allow || input_fifo_wr_en) && input_request_accepted;

    // 输入FIFO操作码生成
    assign input_fifo_op    = {input_fifo_wr_en, input_fifo_rd_en};

    // 基本信号计算 - 使用effective信号
    assign mem_addr_index   = effective_mem_addr_i[BUS_BYTE_IDX_WIDTH-1:0];
    assign valid_op         = effective_req_mem_i && !int_assert_i;

    // 直接使用输入的load和store信号 - 使用effective信号
    wire                       is_load_op = effective_mem_op_load_i;
    wire                       is_store_op = effective_mem_op_store_i;

    // AXI请求相关寄存器
    wire [`BUS_DATA_WIDTH-1:0] axi_read_data;

    // FIFO相关参数定义
    localparam FIFO_DEPTH = 4;
    localparam FIFO_PTR_WIDTH = $clog2(FIFO_DEPTH);
    localparam FIFO_CNT_WIDTH = $clog2(FIFO_DEPTH + 1);

    // 读FIFO计数器和状态
    reg [FIFO_PTR_WIDTH-1:0] read_fifo_wr_ptr;
    reg [FIFO_PTR_WIDTH-1:0] read_fifo_rd_ptr;
    reg [FIFO_CNT_WIDTH-1:0] read_fifo_count;
    reg  [            1:0] read_fifo_op;    // FIFO操作码：00-无操作，01-只弹出，10-只推入，11-同时推入弹出

    // 写FIFO计数器和状态
    reg [FIFO_PTR_WIDTH-1:0] write_fifo_wr_ptr;
    reg [FIFO_PTR_WIDTH-1:0] write_fifo_rd_ptr;
    reg [FIFO_CNT_WIDTH-1:0] write_fifo_count;
    reg  [            1:0] write_fifo_op;   // FIFO操作码：00-无操作，01-只弹出，10-只推入，11-同时推入弹出

    // 读取请求FIFO数组 - 改为reg类型
    reg [2:0] read_fifo_load_type[0:FIFO_DEPTH-1];
    reg [4:0] read_fifo_rd_addr[0:FIFO_DEPTH-1];
    reg [BUS_BYTE_IDX_WIDTH-1:0] read_fifo_mem_addr_index[0:FIFO_DEPTH-1];
    reg [`COMMIT_ID_WIDTH-1:0] read_fifo_commit_id[0:FIFO_DEPTH-1];

    // 写请求FIFO数组 - 改为reg类型
    reg [`REG_DATA_WIDTH-1:0] write_fifo_data[0:FIFO_DEPTH-1];
    reg [C_M_AXI_DATA_WIDTH/8-1:0] write_fifo_strb[0:FIFO_DEPTH-1];

    // 输出寄存器 - 改为reg类型
    reg [`REG_DATA_WIDTH-1:0] current_reg_wdata_r;
    reg reg_write_valid_r;
    reg [4:0] reg_waddr_r;
    reg [`COMMIT_ID_WIDTH-1:0] current_commit_id_r;

    // 读写FIFO状态信号
    wire read_fifo_empty;
    wire read_fifo_full;
    wire write_fifo_empty;
    wire write_fifo_full;
    wire read_fifo_wr_allow;  // 允许写入
    wire read_fifo_rd_allow;  // 允许读取
    wire write_fifo_wr_allow;  // 允许写入
	    wire write_fifo_rd_allow;  // 允许读取
	    wire axi_rready;
	    wire axi_bready;
	    localparam int WRITE_RESP_CNT_WIDTH = 4;
	    reg [WRITE_RESP_CNT_WIDTH-1:0] write_resp_count;
	    wire write_resp_pending = |write_resp_count;
	    wire write_resp_full = &write_resp_count;
	    wire write_addr_fire;
	    wire write_resp_fire;
	    wire write_addr_allow;
	    wire read_after_write_clear;

    // FIFO状态计算 - 使用计数器
    assign read_fifo_empty     = (read_fifo_count == {FIFO_CNT_WIDTH{1'b0}});
    assign read_fifo_full      = (read_fifo_count == FIFO_DEPTH[FIFO_CNT_WIDTH-1:0]);
    assign write_fifo_empty    = (write_fifo_count == {FIFO_CNT_WIDTH{1'b0}});
    assign write_fifo_full     = (write_fifo_count == FIFO_DEPTH[FIFO_CNT_WIDTH-1:0]);

    // FIFO保护机制
    assign read_fifo_wr_allow  = !read_fifo_full;
    assign read_fifo_rd_allow  = !read_fifo_empty;
    assign write_fifo_wr_allow = !write_fifo_full;
    assign write_fifo_rd_allow = !write_fifo_empty;

	    // 生成请求有效信号
	    assign read_req_valid      = valid_op && is_load_op;
	    assign write_req_valid     = valid_op && is_store_op;
	    assign write_addr_allow    = !write_fifo_full && !write_resp_full;
	    assign read_after_write_clear = !write_resp_pending && write_fifo_empty;

	    // 访存阻塞信号 - 简化为32位指令处理
	    assign mem_stall_o = req_mem_i && !int_assert_i && input_fifo_full;
	    assign mem_busy_o = write_req_valid || !write_fifo_empty || write_resp_pending;

    // 读请求FIFO操作
    wire read_fifo_wr_en;
    wire read_fifo_rd_en;

    // 写请求FIFO操作
    wire write_fifo_wr_en;
    wire write_fifo_rd_en;

    // 读控制信号逻辑
    assign axi_rready = 1'b1;  // 始终保持读数据通道ready

    // 读FIFO写入使能 - 当地址握手成功但数据未同时到达时，添加保护机制
    wire queued_read_response = M_AXI_RVALID & axi_rready & read_fifo_rd_allow;
    assign read_fifo_wr_en = (M_AXI_ARVALID & M_AXI_ARREADY) &
                             (~(M_AXI_RVALID | read_fifo_full) | read_fifo_rd_allow) &
                             read_fifo_wr_allow;

    // 读FIFO读取使能 - 当等待数据且数据到达时，添加保护机制
    assign read_fifo_rd_en = queued_read_response;

    // 写FIFO写入使能 - 当地址握手成功但数据握手失败时，添加保护机制
	    assign write_fifo_wr_en = write_addr_fire & ~M_AXI_WREADY & write_fifo_wr_allow;

    // 写FIFO读取使能 - 当FIFO非空且数据握手成功时，添加保护机制
    assign write_fifo_rd_en = write_fifo_rd_allow & M_AXI_WREADY;

    // FIFO操作码生成，使用位拼接整理
    assign read_fifo_op = {read_fifo_wr_en, read_fifo_rd_en};
	    assign write_fifo_op = {write_fifo_wr_en, write_fifo_rd_en};
	    assign write_addr_fire = M_AXI_AWVALID && M_AXI_AWREADY;
	    assign write_resp_fire = M_AXI_BVALID && axi_bready;

    // 寄存器写回逻辑 - 修改ldl判断条件
    wire reg_write_valid_set;
    wire reg_write_valid_nxt;

    assign reg_write_valid_set = queued_read_response;
    assign reg_write_valid_nxt = reg_write_valid_set;

    // 直接从AXI读取数据
    assign axi_read_data       = M_AXI_RDATA;

    // 从FIFO中获取当前处理的请求信息 - 使用effective信号
    wire [BUS_BYTE_IDX_WIDTH-1:0] curr_mem_addr_index = read_fifo_mem_addr_index[read_fifo_rd_ptr];
    wire [2:0] curr_load_type = read_fifo_load_type[read_fifo_rd_ptr];
    wire [`REG_ADDR_WIDTH-1:0] curr_rd_addr = read_fifo_rd_addr[read_fifo_rd_ptr];
    wire [`COMMIT_ID_WIDTH-1:0] curr_commit_id = read_fifo_commit_id[read_fifo_rd_ptr];

    logic [`BUS_DATA_WIDTH-1:0] shifted_read_data;
    generate
        if (`IS_RV64) begin : gen_rv64_read_align
            always_comb begin
                unique case (curr_mem_addr_index)
                    3'd0: shifted_read_data = axi_read_data;
                    3'd1: shifted_read_data = axi_read_data >> 6'd8;
                    3'd2: shifted_read_data = axi_read_data >> 6'd16;
                    3'd3: shifted_read_data = axi_read_data >> 6'd24;
                    3'd4: shifted_read_data = axi_read_data >> 6'd32;
                    3'd5: shifted_read_data = axi_read_data >> 6'd40;
                    3'd6: shifted_read_data = axi_read_data >> 6'd48;
                    3'd7: shifted_read_data = axi_read_data >> 6'd56;
                    default: shifted_read_data = {`BUS_DATA_WIDTH{1'b0}};
                endcase
            end
        end else begin : gen_rv32_read_align
            always_comb begin
                unique case (curr_mem_addr_index)
                    2'd0: shifted_read_data = axi_read_data;
                    2'd1: shifted_read_data = axi_read_data >> 5'd8;
                    2'd2: shifted_read_data = axi_read_data >> 5'd16;
                    2'd3: shifted_read_data = axi_read_data >> 5'd24;
                    default: shifted_read_data = {`BUS_DATA_WIDTH{1'b0}};
                endcase
            end
        end
    endgenerate

    wire [`REG_DATA_WIDTH-1:0] lb_data  = {{(`REG_DATA_WIDTH-8){shifted_read_data[7]}}, shifted_read_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] lbu_data = {{(`REG_DATA_WIDTH-8){1'b0}}, shifted_read_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] lh_data  = {{(`REG_DATA_WIDTH-16){shifted_read_data[15]}}, shifted_read_data[15:0]};
    wire [`REG_DATA_WIDTH-1:0] lhu_data = {{(`REG_DATA_WIDTH-16){1'b0}}, shifted_read_data[15:0]};
    wire signed [31:0] lw_data32 = shifted_read_data[31:0];
    wire [`REG_DATA_WIDTH-1:0] lw_data  = $signed(lw_data32);
    wire [`REG_DATA_WIDTH-1:0] lwu_data = shifted_read_data[31:0];
    wire [`REG_DATA_WIDTH-1:0] ld_data  = shifted_read_data[`REG_DATA_WIDTH-1:0];

    logic [`REG_DATA_WIDTH-1:0] current_reg_wdata;
    always_comb begin
        unique case (curr_load_type)
            LOAD_TYPE_LB:  current_reg_wdata = lb_data;
            LOAD_TYPE_LH:  current_reg_wdata = lh_data;
            LOAD_TYPE_LW:  current_reg_wdata = lw_data;
            LOAD_TYPE_LBU: current_reg_wdata = lbu_data;
            LOAD_TYPE_LHU: current_reg_wdata = lhu_data;
            LOAD_TYPE_LWU: current_reg_wdata = `IS_RV64 ? lwu_data : `ZeroWord;
            LOAD_TYPE_LD:  current_reg_wdata = `IS_RV64 ? ld_data : `ZeroWord;
            default:       current_reg_wdata = `ZeroWord;
        endcase
    end

// synthesis translate_off
`ifndef SYNTHESIS
    reg lsu_dbg;
    reg [31:0] perf_cycle;
    reg [31:0] perf_read_req_cycle;
    reg [31:0] perf_read_req_block_store;
    reg [31:0] perf_read_req_block_read_full;
    reg [31:0] perf_read_req_wait_ready;
    reg [31:0] perf_read_latency_1;
    reg [31:0] perf_read_latency_2;
    reg [31:0] perf_read_latency_3;
    reg [31:0] perf_read_latency_4;
    reg [31:0] perf_read_latency_5p;
    reg [31:0] perf_write_resp_pending_cycle;
    reg [31:0] perf_write_fifo_nonempty_cycle;
    reg [31:0] perf_read_block_store_same_word;
    reg [31:0] perf_read_block_store_diff_word;
    reg [31:0] perf_store_pending_overflow;
    reg [31:0] perf_read_issue_cycle[0:FIFO_DEPTH-1];
    reg perf_store_pending_valid[0:15];
    reg [C_M_AXI_ADDR_WIDTH-1:0] perf_store_pending_addr[0:15];
    reg [3:0] perf_store_pending_wr_ptr;
    reg [3:0] perf_store_pending_rd_ptr;
    logic perf_pending_store_same_word;
    wire [31:0] perf_read_latency_now =
        perf_cycle - perf_read_issue_cycle[read_fifo_rd_ptr];

    always_comb begin
        perf_pending_store_same_word = 1'b0;
        for (int perf_store_i = 0; perf_store_i < 16; perf_store_i++) begin
            if (perf_store_pending_valid[perf_store_i] &&
                (perf_store_pending_addr[perf_store_i]
                 [C_M_AXI_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH] ==
                 effective_mem_addr_i[C_M_AXI_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH])) begin
                perf_pending_store_same_word = 1'b1;
            end
        end
    end

    initial lsu_dbg = $test$plusargs("lsu_dbg");

    always_ff @(posedge clk) begin
        if (lsu_dbg && read_req_valid && M_AXI_ARVALID && M_AXI_ARREADY) begin
            $display("LSU_DBG AR  t=%0t addr=0x%08x idx=%0d rd=x%0d cid=%0d load_type=%0d fifo_wr=%0d fifo_rd=%0d fifo_cnt=%0d",
                     $time, effective_mem_addr_i, mem_addr_index, effective_rd_addr_i,
                     effective_commit_id_i, effective_load_type_i, read_fifo_wr_ptr,
                     read_fifo_rd_ptr, read_fifo_count);
        end
        if (lsu_dbg && queued_read_response) begin
            $display("LSU_DBG R   t=%0t idx=%0d rd=x%0d cid=%0d load_type=%0d rdata=0x%08x reg=0x%08x fifo_wr=%0d fifo_rd=%0d fifo_cnt=%0d",
                     $time, curr_mem_addr_index, curr_rd_addr, curr_commit_id,
                     curr_load_type, M_AXI_RDATA, current_reg_wdata,
                     read_fifo_wr_ptr, read_fifo_rd_ptr,
                     read_fifo_count);
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_cycle <= 32'd0;
            perf_read_req_cycle <= 32'd0;
            perf_read_req_block_store <= 32'd0;
            perf_read_req_block_read_full <= 32'd0;
            perf_read_req_wait_ready <= 32'd0;
            perf_read_latency_1 <= 32'd0;
            perf_read_latency_2 <= 32'd0;
            perf_read_latency_3 <= 32'd0;
            perf_read_latency_4 <= 32'd0;
            perf_read_latency_5p <= 32'd0;
            perf_write_resp_pending_cycle <= 32'd0;
            perf_write_fifo_nonempty_cycle <= 32'd0;
            perf_read_block_store_same_word <= 32'd0;
            perf_read_block_store_diff_word <= 32'd0;
            perf_store_pending_overflow <= 32'd0;
            perf_store_pending_wr_ptr <= 4'd0;
            perf_store_pending_rd_ptr <= 4'd0;
            for (int perf_i = 0; perf_i < FIFO_DEPTH; perf_i++) begin
                perf_read_issue_cycle[perf_i] <= 32'd0;
            end
            for (int perf_store_i = 0; perf_store_i < 16; perf_store_i++) begin
                perf_store_pending_valid[perf_store_i] <= 1'b0;
                perf_store_pending_addr[perf_store_i] <= {C_M_AXI_ADDR_WIDTH{1'b0}};
            end
        end else begin
            perf_cycle <= perf_cycle + 32'd1;
            if (read_req_valid) begin
                perf_read_req_cycle <= perf_read_req_cycle + 32'd1;
                if (read_fifo_full) begin
                    perf_read_req_block_read_full <=
                        perf_read_req_block_read_full + 32'd1;
                end
                if (!read_after_write_clear) begin
                    perf_read_req_block_store <=
                        perf_read_req_block_store + 32'd1;
                    if (perf_pending_store_same_word) begin
                        perf_read_block_store_same_word <=
                            perf_read_block_store_same_word + 32'd1;
                    end else begin
                        perf_read_block_store_diff_word <=
                            perf_read_block_store_diff_word + 32'd1;
                    end
                end
                if (M_AXI_ARVALID && !M_AXI_ARREADY) begin
                    perf_read_req_wait_ready <=
                        perf_read_req_wait_ready + 32'd1;
                end
            end
            if (write_resp_pending) begin
                perf_write_resp_pending_cycle <=
                    perf_write_resp_pending_cycle + 32'd1;
            end
            if (!write_fifo_empty) begin
                perf_write_fifo_nonempty_cycle <=
                    perf_write_fifo_nonempty_cycle + 32'd1;
            end
            if (M_AXI_ARVALID && M_AXI_ARREADY) begin
                perf_read_issue_cycle[read_fifo_wr_ptr] <= perf_cycle;
            end
            if (queued_read_response) begin
                unique case (perf_read_latency_now)
                    32'd0, 32'd1: perf_read_latency_1 <= perf_read_latency_1 + 32'd1;
                    32'd2:       perf_read_latency_2 <= perf_read_latency_2 + 32'd1;
                    32'd3:       perf_read_latency_3 <= perf_read_latency_3 + 32'd1;
                    32'd4:       perf_read_latency_4 <= perf_read_latency_4 + 32'd1;
                    default:     perf_read_latency_5p <= perf_read_latency_5p + 32'd1;
                endcase
            end
            if (write_resp_fire) begin
                perf_store_pending_valid[perf_store_pending_rd_ptr] <= 1'b0;
                perf_store_pending_rd_ptr <= perf_store_pending_rd_ptr + 4'd1;
            end
            if (write_addr_fire) begin
                if (perf_store_pending_valid[perf_store_pending_wr_ptr]) begin
                    perf_store_pending_overflow <= perf_store_pending_overflow + 32'd1;
                end
                perf_store_pending_valid[perf_store_pending_wr_ptr] <= 1'b1;
                perf_store_pending_addr[perf_store_pending_wr_ptr] <= effective_mem_addr_i;
                perf_store_pending_wr_ptr <= perf_store_pending_wr_ptr + 4'd1;
            end
        end
    end
`endif
// synthesis translate_on

    // 从FIFO获取或直接使用的写数据 - 使用effective信号
    wire [`REG_DATA_WIDTH-1:0] mem_wdata_out = !write_fifo_empty ? write_fifo_data[write_fifo_rd_ptr] : effective_mem_wdata_i;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] mem_wmask_out = !write_fifo_empty ? write_fifo_strb[write_fifo_rd_ptr] : effective_mem_wmask_i;

    // 输入请求FIFO更新逻辑 - 简化为普通32位指令处理
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            input_fifo_wr_ptr <= {INPUT_FIFO_PTR_WIDTH{1'b0}};
            input_fifo_rd_ptr <= {INPUT_FIFO_PTR_WIDTH{1'b0}};
            input_fifo_count  <= {INPUT_FIFO_CNT_WIDTH{1'b0}};
            // 重置所有输入FIFO条目
            for (int i = 0; i < INPUT_FIFO_DEPTH; i++) begin
                input_fifo_load_type[i]    <= LOAD_TYPE_LW;
                input_fifo_mem_op_load[i]  <= 1'b0;
                input_fifo_mem_op_store[i] <= 1'b0;
                input_fifo_rd_addr[i]      <= 5'b0;
                input_fifo_mem_addr[i]     <= {C_M_AXI_ADDR_WIDTH{1'b0}};
                input_fifo_mem_wdata[i]    <= {`REG_DATA_WIDTH{1'b0}};
                input_fifo_mem_wmask[i]    <= {(C_M_AXI_DATA_WIDTH/8){1'b0}};
                input_fifo_commit_id[i]    <= {`COMMIT_ID_WIDTH{1'b0}};
            end
        end else begin
            case (input_fifo_op)
                2'b10: begin  // 只推入
                    if (input_fifo_wr_allow) begin
                        // 所有指令，推入一个请求
                        input_fifo_wr_ptr <= input_fifo_wr_ptr + 1'b1;
                        input_fifo_count <= input_fifo_count + 1'b1;
                        // 更新当前写指针位置的数据
                        input_fifo_load_type[input_fifo_wr_ptr] <= mem_load_type_i;
                        input_fifo_mem_op_load[input_fifo_wr_ptr] <= mem_op_load_i;
                        input_fifo_mem_op_store[input_fifo_wr_ptr] <= mem_op_store_i;
                        input_fifo_rd_addr[input_fifo_wr_ptr] <= rd_addr_i;
                        input_fifo_mem_addr[input_fifo_wr_ptr] <= mem_addr_i;
                        input_fifo_mem_wdata[input_fifo_wr_ptr] <= mem_wdata_i;
                        input_fifo_mem_wmask[input_fifo_wr_ptr] <= mem_wmask_i;
                        input_fifo_commit_id[input_fifo_wr_ptr] <= commit_id_i;
                    end
                end
                2'b01: begin  // 只弹出
                    if (input_fifo_rd_allow) begin
                        input_fifo_rd_ptr <= input_fifo_rd_ptr + 1'b1;
                        input_fifo_count  <= input_fifo_count - 1'b1;
                    end
                end
                2'b11: begin  // 同时推入弹出
                    // 单推入单弹出
                    input_fifo_wr_ptr <= input_fifo_wr_ptr + 1'b1;
                    input_fifo_rd_ptr <= input_fifo_rd_ptr + 1'b1;
                    // 计数器不变
                    // 更新当前写指针位置的数据
                    input_fifo_load_type[input_fifo_wr_ptr] <= mem_load_type_i;
                    input_fifo_mem_op_load[input_fifo_wr_ptr] <= mem_op_load_i;
                    input_fifo_mem_op_store[input_fifo_wr_ptr] <= mem_op_store_i;
                    input_fifo_rd_addr[input_fifo_wr_ptr] <= rd_addr_i;
                    input_fifo_mem_addr[input_fifo_wr_ptr] <= mem_addr_i;
                    input_fifo_mem_wdata[input_fifo_wr_ptr] <= mem_wdata_i;
                    input_fifo_mem_wmask[input_fifo_wr_ptr] <= mem_wmask_i;
                    input_fifo_commit_id[input_fifo_wr_ptr] <= commit_id_i;
                end
                default: begin
                    // 保持当前状态
                end
            endcase
        end
    end

    // 合并读请求类型FIFO - 更新64位支持
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_fifo_wr_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            read_fifo_rd_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            read_fifo_count  <= {FIFO_CNT_WIDTH{1'b0}};
            // 重置所有读FIFO条目
            for (int i = 0; i < FIFO_DEPTH; i++) begin
                read_fifo_load_type[i]      <= LOAD_TYPE_LW;
                read_fifo_rd_addr[i]        <= 5'b0;
                read_fifo_mem_addr_index[i] <= {BUS_BYTE_IDX_WIDTH{1'b0}};
                read_fifo_commit_id[i]      <= {`COMMIT_ID_WIDTH{1'b0}};
            end
        end else begin
            case (read_fifo_op)
                2'b10: begin  // 只推入
                    if (read_fifo_wr_allow) begin
                        read_fifo_wr_ptr <= read_fifo_wr_ptr + 1'b1;
                        read_fifo_count <= read_fifo_count + 1'b1;

                        // 更新当前写指针位置的数据 - 使用effective信号
                        read_fifo_load_type[read_fifo_wr_ptr] <= effective_load_type_i;
                        read_fifo_rd_addr[read_fifo_wr_ptr] <= effective_rd_addr_i;
                        read_fifo_mem_addr_index[read_fifo_wr_ptr] <= mem_addr_index;
                        read_fifo_commit_id[read_fifo_wr_ptr] <= effective_commit_id_i;
                    end
                end
                2'b01: begin  // 只弹出
                    if (read_fifo_rd_allow) begin
                        read_fifo_rd_ptr <= read_fifo_rd_ptr + 1'b1;
                        read_fifo_count  <= read_fifo_count - 1'b1;
                    end
                end
                2'b11: begin  // 同时推入弹出
                    read_fifo_wr_ptr <= read_fifo_wr_ptr + 1'b1;
                    read_fifo_rd_ptr <= read_fifo_rd_ptr + 1'b1;
                    // 计数器不变

                    // 更新当前写指针位置的数据 - 使用effective信号
                    read_fifo_load_type[read_fifo_wr_ptr] <= effective_load_type_i;
                    read_fifo_rd_addr[read_fifo_wr_ptr] <= effective_rd_addr_i;
                    read_fifo_mem_addr_index[read_fifo_wr_ptr] <= mem_addr_index;
                    read_fifo_commit_id[read_fifo_wr_ptr] <= effective_commit_id_i;
                end
                default: begin
                    // 保持当前状态
                end
            endcase
        end
    end

	    // 合并写数据通道FIFO
	    always_ff @(posedge clk or negedge rst_n) begin
	        if (!rst_n) begin
	            write_fifo_wr_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            write_fifo_rd_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            write_fifo_count  <= {FIFO_CNT_WIDTH{1'b0}};
            // 重置所有写FIFO条目
            for (int i = 0; i < FIFO_DEPTH; i++) begin
                write_fifo_data[i] <= {`REG_DATA_WIDTH{1'b0}};
                write_fifo_strb[i] <= {(C_M_AXI_DATA_WIDTH/8){1'b0}};
            end
        end else begin
            case (write_fifo_op)
                2'b10: begin  // 只推入
                    if (write_fifo_wr_allow) begin
                        write_fifo_wr_ptr <= write_fifo_wr_ptr + 1'b1;
                        write_fifo_count <= write_fifo_count + 1'b1;
                        write_fifo_data[write_fifo_wr_ptr] <= effective_mem_wdata_i;
                        write_fifo_strb[write_fifo_wr_ptr] <= effective_mem_wmask_i;
                    end
                end
                2'b01: begin  // 只弹出
                    if (write_fifo_rd_allow) begin
                        write_fifo_rd_ptr <= write_fifo_rd_ptr + 1'b1;
                        write_fifo_count  <= write_fifo_count - 1'b1;
                    end
                end
                2'b11: begin  // 同时推入弹出
                    write_fifo_wr_ptr                  <= write_fifo_wr_ptr + 1'b1;
                    write_fifo_rd_ptr                  <= write_fifo_rd_ptr + 1'b1;
                    // 计数器不变
                    write_fifo_data[write_fifo_wr_ptr] <= effective_mem_wdata_i;
                    write_fifo_strb[write_fifo_wr_ptr] <= effective_mem_wmask_i;
                end
                default: begin
                    // 保持当前状态
                end
            endcase
	        end
	    end

	    always_ff @(posedge clk or negedge rst_n) begin
	        if (!rst_n) begin
	            write_resp_count <= {WRITE_RESP_CNT_WIDTH{1'b0}};
	        end else begin
	            unique case ({write_addr_fire, write_resp_fire})
	                2'b10: begin
	                    if (!write_resp_full) begin
	                        write_resp_count <= write_resp_count + {{(WRITE_RESP_CNT_WIDTH-1){1'b0}}, 1'b1};
	                    end
	                end
	                2'b01: begin
	                    if (write_resp_pending) begin
	                        write_resp_count <= write_resp_count - {{(WRITE_RESP_CNT_WIDTH-1){1'b0}}, 1'b1};
	                    end
	                end
	                default: begin
	                    write_resp_count <= write_resp_count;
	                end
	            endcase
	        end
	    end

	    // AXI接口信号赋值
    // 写控制信号逻辑
    assign axi_bready    = 1'b1;  // 始终准备接收写响应

	    // 写地址通道 - 使用effective信号，添加write_fifo_full阻塞
	    assign M_AXI_AWADDR  = effective_mem_addr_i;
	    assign M_AXI_AWPROT  = 3'h0;
	    assign M_AXI_AWVALID = write_req_valid && write_addr_allow;

	    // 写数据通道
	    assign M_AXI_WDATA   = mem_wdata_out;
	    assign M_AXI_WSTRB   = mem_wmask_out;
	    assign M_AXI_WVALID  = (write_req_valid && write_addr_allow && M_AXI_AWREADY) ||
	                           !write_fifo_empty;

    // 写响应通道
    assign M_AXI_BREADY  = axi_bready;

	    // 读地址通道 - 使用effective信号，添加read_fifo_full阻塞
	    assign M_AXI_ARADDR  = effective_mem_addr_i;
	    assign M_AXI_ARPROT  = 3'h0;
	    assign M_AXI_ARVALID = read_req_valid && !read_fifo_full && read_after_write_clear;

    // 读数据通道
    assign M_AXI_RREADY  = axi_rready;

    // 寄存器写回信号 - 直接使用组合逻辑连接，支持64位
    assign reg_we_o      = reg_write_valid_nxt;
    assign reg_wdata_o   = current_reg_wdata;
    assign reg_waddr_o   = curr_rd_addr;
    assign commit_id_o   = curr_commit_id;

endmodule
