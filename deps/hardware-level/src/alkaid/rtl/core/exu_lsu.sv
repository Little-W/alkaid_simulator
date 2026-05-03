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
    input wire mem_op_ld_i,
    input wire mem_op_lbu_i,
    input wire mem_op_lhu_i,
    input wire mem_op_lwu_i,

    input wire       mem_op_load_i,
    input wire       mem_op_store_i,
    input wire [4:0] rd_addr_i,

    // 的输入信号，直接提供写数据相关信号
    input wire [`BUS_ADDR_WIDTH-1:0] mem_addr_i,
    input wire [`BUS_DATA_WIDTH-1:0] mem_wdata_i,

    input wire [`MEM_WMASK_WIDTH-1:0] mem_wmask_i,
    input wire       mem_split_i,
    input wire       mem_split_second_valid_i,
    input wire [`BUS_ADDR_WIDTH-1:0] mem_second_addr_i,
    input wire [`BUS_DATA_WIDTH-1:0] mem_second_wdata_i,
    input wire [`MEM_WMASK_WIDTH-1:0] mem_second_wmask_i,
    input wire [`MEM_OFFSET_WIDTH-1:0] mem_load_offset_i,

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
    wire [`MEM_OFFSET_WIDTH-1:0] mem_addr_index;
    wire       valid_op;  // 有效操作信号（无中断且有内存请求）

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
    reg input_fifo_req_mem[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_lb[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_lh[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_lw[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_ld[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_lbu[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_lhu[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_lwu[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_load[0:INPUT_FIFO_DEPTH-1];
    reg input_fifo_mem_op_store[0:INPUT_FIFO_DEPTH-1];
    reg [4:0] input_fifo_rd_addr[0:INPUT_FIFO_DEPTH-1];
    reg [`BUS_ADDR_WIDTH-1:0] input_fifo_mem_addr[0:INPUT_FIFO_DEPTH-1];
    reg [`BUS_DATA_WIDTH-1:0] input_fifo_mem_wdata[0:INPUT_FIFO_DEPTH-1];
    reg [`MEM_WMASK_WIDTH-1:0] input_fifo_mem_wmask[0:INPUT_FIFO_DEPTH-1];
    reg [`COMMIT_ID_WIDTH-1:0] input_fifo_commit_id[0:INPUT_FIFO_DEPTH-1];

    // 输入FIFO状态信号
    wire input_fifo_empty;
    wire input_fifo_full;
    wire input_fifo_wr_en;
    wire input_fifo_rd_en;
    wire input_fifo_wr_allow;  // 允许写入
    wire input_fifo_rd_allow;  // 允许读取
    wire input_fifo_has_space_for_two;  // 是否有空间容纳两个请求
    wire [                     1:0] input_fifo_op;        // FIFO操作码：00-无操作，01-只弹出，10-只推入，11-同时推入弹出

    // 输入FIFO状态计算 - 使用计数器
    assign input_fifo_empty = (input_fifo_count == {INPUT_FIFO_CNT_WIDTH{1'b0}});
    assign input_fifo_full = (input_fifo_count == INPUT_FIFO_DEPTH[INPUT_FIFO_CNT_WIDTH-1:0]);

    // 输入FIFO保护机制
    assign input_fifo_wr_allow = !input_fifo_full;
    assign input_fifo_rd_allow = !input_fifo_empty;
    assign input_fifo_has_space_for_two = (input_fifo_count <= INPUT_FIFO_DEPTH[INPUT_FIFO_CNT_WIDTH-1:0] - 2);

    localparam int DIRECT_REQ_SIG_W = 7 + 2 + `REG_ADDR_WIDTH + `BUS_ADDR_WIDTH +
                                      `BUS_DATA_WIDTH + `MEM_WMASK_WIDTH + `COMMIT_ID_WIDTH;
    reg direct_req_issued_r;
    reg [DIRECT_REQ_SIG_W-1:0] direct_req_sig_r;
    wire [DIRECT_REQ_SIG_W-1:0] direct_req_sig = {
        mem_op_lb_i, mem_op_lh_i, mem_op_lw_i, mem_op_ld_i,
        mem_op_lbu_i, mem_op_lhu_i, mem_op_lwu_i,
        mem_op_load_i, mem_op_store_i,
        rd_addr_i, mem_addr_i, mem_wdata_i, mem_wmask_i, commit_id_i
    };
    wire direct_req_replayed = direct_req_issued_r && req_mem_i &&
                               (direct_req_sig == direct_req_sig_r);

    // 输入源选择 - 如果FIFO非空则使用FIFO输出，否则使用直接输入
    wire effective_req_mem_i = input_fifo_empty ? (direct_req_replayed ? 1'b0 : req_mem_i)
                                                : input_fifo_req_mem[input_fifo_rd_ptr];
    wire effective_mem_op_lb_i = input_fifo_empty ? mem_op_lb_i : input_fifo_mem_op_lb[input_fifo_rd_ptr];
    wire effective_mem_op_lh_i = input_fifo_empty ? mem_op_lh_i : input_fifo_mem_op_lh[input_fifo_rd_ptr];
    wire effective_mem_op_lw_i = input_fifo_empty ? mem_op_lw_i : input_fifo_mem_op_lw[input_fifo_rd_ptr];
    wire effective_mem_op_ld_i = input_fifo_empty ? mem_op_ld_i : input_fifo_mem_op_ld[input_fifo_rd_ptr];
    wire effective_mem_op_lbu_i = input_fifo_empty ? mem_op_lbu_i : input_fifo_mem_op_lbu[input_fifo_rd_ptr];
    wire effective_mem_op_lhu_i = input_fifo_empty ? mem_op_lhu_i : input_fifo_mem_op_lhu[input_fifo_rd_ptr];
    wire effective_mem_op_lwu_i = input_fifo_empty ? mem_op_lwu_i : input_fifo_mem_op_lwu[input_fifo_rd_ptr];
    wire effective_mem_op_load_i = input_fifo_empty ? mem_op_load_i : input_fifo_mem_op_load[input_fifo_rd_ptr];
    wire effective_mem_op_store_i = input_fifo_empty ? mem_op_store_i : input_fifo_mem_op_store[input_fifo_rd_ptr];
    wire [4:0] effective_rd_addr_i = input_fifo_empty ? rd_addr_i : input_fifo_rd_addr[input_fifo_rd_ptr];
    wire [`BUS_ADDR_WIDTH-1:0] effective_mem_addr_i = input_fifo_empty ? mem_addr_i : input_fifo_mem_addr[input_fifo_rd_ptr];
    wire [`BUS_DATA_WIDTH-1:0] effective_mem_wdata_i = input_fifo_empty ? mem_wdata_i : input_fifo_mem_wdata[input_fifo_rd_ptr];
    wire [`MEM_WMASK_WIDTH-1:0] effective_mem_wmask_i = input_fifo_empty ? mem_wmask_i : input_fifo_mem_wmask[input_fifo_rd_ptr];
    wire [`COMMIT_ID_WIDTH-1:0] effective_commit_id_i = input_fifo_empty ? commit_id_i : input_fifo_commit_id[input_fifo_rd_ptr];
    wire effective_mem_split_i = input_fifo_empty ? mem_split_i : 1'b0;
    wire effective_mem_split_second_valid_i = input_fifo_empty ? mem_split_second_valid_i : 1'b0;
    wire [`BUS_ADDR_WIDTH-1:0] effective_mem_second_addr_i = mem_second_addr_i;
    wire [`BUS_DATA_WIDTH-1:0] effective_mem_second_wdata_i = mem_second_wdata_i;
    wire [`MEM_WMASK_WIDTH-1:0] effective_mem_second_wmask_i = mem_second_wmask_i;
    wire [`MEM_OFFSET_WIDTH-1:0] effective_mem_load_offset_i = input_fifo_empty ? mem_load_offset_i : '0;

    reg split_second_pending_r;
    reg split_first_pending_r;
    reg split_first_is_load_r;
    reg split_first_is_store_r;
    reg split_first_mem_op_lb_r;
    reg split_first_mem_op_lh_r;
    reg split_first_mem_op_lw_r;
    reg split_first_mem_op_ld_r;
    reg split_first_mem_op_lbu_r;
    reg split_first_mem_op_lhu_r;
    reg split_first_mem_op_lwu_r;
    reg [4:0] split_first_rd_addr_r;
    reg [`BUS_ADDR_WIDTH-1:0] split_first_mem_addr_r;
    reg [`BUS_DATA_WIDTH-1:0] split_first_mem_wdata_r;
    reg [`MEM_WMASK_WIDTH-1:0] split_first_mem_wmask_r;
    reg [`COMMIT_ID_WIDTH-1:0] split_first_commit_id_r;
    reg split_first_second_valid_r;
    reg [`BUS_ADDR_WIDTH-1:0] split_first_second_addr_r;
    reg [`BUS_DATA_WIDTH-1:0] split_first_second_wdata_r;
    reg [`MEM_WMASK_WIDTH-1:0] split_first_second_wmask_r;
    reg [`MEM_OFFSET_WIDTH-1:0] split_first_load_offset_r;

    reg split_second_is_load_r;
    reg split_second_is_store_r;
    reg split_second_mem_op_lb_r;
    reg split_second_mem_op_lh_r;
    reg split_second_mem_op_lw_r;
    reg split_second_mem_op_ld_r;
    reg split_second_mem_op_lbu_r;
    reg split_second_mem_op_lhu_r;
    reg split_second_mem_op_lwu_r;
    reg [4:0] split_second_rd_addr_r;
    reg [`BUS_ADDR_WIDTH-1:0] split_second_mem_addr_r;
    reg [`BUS_DATA_WIDTH-1:0] split_second_mem_wdata_r;
    reg [`MEM_WMASK_WIDTH-1:0] split_second_mem_wmask_r;
    reg [`COMMIT_ID_WIDTH-1:0] split_second_commit_id_r;

    reg split_load_wait_second_r;
    reg split_load_first_done_r;
    reg [`BUS_DATA_WIDTH-1:0] split_load_first_data_r;
    reg [`MEM_OFFSET_WIDTH-1:0] split_load_offset_r;

    wire issue_from_split_first = split_first_pending_r;
    wire issue_from_split_second = split_second_pending_r;

    wire issue_req_mem_i = (issue_from_split_first || issue_from_split_second) ? 1'b1 : effective_req_mem_i;
    wire issue_mem_op_lb_i = issue_from_split_first ? split_first_mem_op_lb_r :
                             (issue_from_split_second ? split_second_mem_op_lb_r : effective_mem_op_lb_i);
    wire issue_mem_op_lh_i = issue_from_split_first ? split_first_mem_op_lh_r :
                             (issue_from_split_second ? split_second_mem_op_lh_r : effective_mem_op_lh_i);
    wire issue_mem_op_lw_i = issue_from_split_first ? split_first_mem_op_lw_r :
                             (issue_from_split_second ? split_second_mem_op_lw_r : effective_mem_op_lw_i);
    wire issue_mem_op_ld_i = issue_from_split_first ? split_first_mem_op_ld_r :
                             (issue_from_split_second ? split_second_mem_op_ld_r : effective_mem_op_ld_i);
    wire issue_mem_op_lbu_i = issue_from_split_first ? split_first_mem_op_lbu_r :
                              (issue_from_split_second ? split_second_mem_op_lbu_r : effective_mem_op_lbu_i);
    wire issue_mem_op_lhu_i = issue_from_split_first ? split_first_mem_op_lhu_r :
                              (issue_from_split_second ? split_second_mem_op_lhu_r : effective_mem_op_lhu_i);
    wire issue_mem_op_lwu_i = issue_from_split_first ? split_first_mem_op_lwu_r :
                              (issue_from_split_second ? split_second_mem_op_lwu_r : effective_mem_op_lwu_i);
    wire issue_mem_op_load_i = issue_from_split_first ? split_first_is_load_r :
                               (issue_from_split_second ? split_second_is_load_r : effective_mem_op_load_i);
    wire issue_mem_op_store_i = issue_from_split_first ? split_first_is_store_r :
                                (issue_from_split_second ? split_second_is_store_r : effective_mem_op_store_i);
    wire [4:0] issue_rd_addr_i = issue_from_split_first ? split_first_rd_addr_r :
                                 (issue_from_split_second ? split_second_rd_addr_r : effective_rd_addr_i);
    wire [`BUS_ADDR_WIDTH-1:0] issue_mem_addr_i = issue_from_split_first ? split_first_mem_addr_r :
                                                  (issue_from_split_second ? split_second_mem_addr_r : effective_mem_addr_i);
    wire [`BUS_DATA_WIDTH-1:0] issue_mem_wdata_i = issue_from_split_first ? split_first_mem_wdata_r :
                                                   (issue_from_split_second ? split_second_mem_wdata_r : effective_mem_wdata_i);
    wire [`MEM_WMASK_WIDTH-1:0] issue_mem_wmask_i = issue_from_split_first ? split_first_mem_wmask_r :
                                                    (issue_from_split_second ? split_second_mem_wmask_r : effective_mem_wmask_i);
    wire [`COMMIT_ID_WIDTH-1:0] issue_commit_id_i = issue_from_split_first ? split_first_commit_id_r :
                                                    (issue_from_split_second ? split_second_commit_id_r : effective_commit_id_i);
    wire [`MEM_OFFSET_WIDTH-1:0] issue_mem_addr_index = issue_mem_addr_i[`MEM_OFFSET_WIDTH-1:0];

    // 输入FIFO控制逻辑 - 简化为普通请求处理
    wire input_request_accepted = !issue_from_split_first && !issue_from_split_second && effective_req_mem_i && !int_assert_i &&
                                  ((issue_mem_op_load_i && M_AXI_ARVALID && M_AXI_ARREADY) ||
                                   (issue_mem_op_store_i && M_AXI_AWVALID && M_AXI_AWREADY));

    wire split_first_request_accepted = issue_from_split_first && !int_assert_i &&
                                        ((issue_mem_op_load_i && M_AXI_ARVALID && M_AXI_ARREADY) ||
                                         (issue_mem_op_store_i && M_AXI_AWVALID && M_AXI_AWREADY));

    wire split_second_request_accepted = issue_from_split_second && !int_assert_i &&
                                         ((issue_mem_op_load_i && M_AXI_ARVALID && M_AXI_ARREADY) ||
                                          (issue_mem_op_store_i && M_AXI_AWVALID && M_AXI_AWREADY));

    wire split_load_launch_now = input_request_accepted && effective_mem_split_i &&
                                 effective_mem_split_second_valid_i && input_fifo_empty &&
                                 effective_mem_op_load_i;
    wire split_load_first_resp_now = split_load_launch_now && (axi_rready & M_AXI_RVALID);
    wire split_request_buffered = !split_first_pending_r && !split_second_pending_r &&
                                  input_fifo_empty && effective_req_mem_i &&
                                  effective_mem_split_i && !input_request_accepted;
    wire direct_request_accepted = input_fifo_empty &&
                                   !issue_from_split_first &&
                                   !issue_from_split_second &&
                                   req_mem_i && !int_assert_i &&
                                   (((mem_op_load_i && M_AXI_ARVALID && M_AXI_ARREADY)) ||
                                    ((mem_op_store_i && M_AXI_AWVALID && M_AXI_AWREADY)));

    // 推入条件：所有指令都按32位指令处理
    wire should_push_input_fifo = req_mem_i && !direct_req_replayed &&
                                  !int_assert_i && !mem_split_i && input_fifo_wr_allow &&
                                  (!input_request_accepted || !input_fifo_empty);

    // 输入FIFO写入使能
    assign input_fifo_wr_en = should_push_input_fifo;

    // 输入FIFO读取使能 - 当FIFO非空且能够处理请求时
    assign input_fifo_rd_en = input_fifo_rd_allow && input_request_accepted;

    // 输入FIFO操作码生成
    assign input_fifo_op    = {input_fifo_wr_en, input_fifo_rd_en};

    // 基本信号计算 - 使用effective信号
    assign mem_addr_index   = issue_mem_addr_i[`MEM_OFFSET_WIDTH-1:0];
    assign valid_op         = issue_req_mem_i && !int_assert_i;

    // 直接使用输入的load和store信号 - 使用effective信号
    wire                       is_load_op = issue_mem_op_load_i;
    wire                       is_store_op = issue_mem_op_store_i;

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
    reg read_outstanding_r;
    reg read_cooldown_r;
    reg  [            1:0] read_fifo_op;    // FIFO操作码：00-无操作，01-只弹出，10-只推入，11-同时推入弹出

    // 写FIFO计数器和状态
    reg [FIFO_PTR_WIDTH-1:0] write_fifo_wr_ptr;
    reg [FIFO_PTR_WIDTH-1:0] write_fifo_rd_ptr;
    reg [FIFO_CNT_WIDTH-1:0] write_fifo_count;
    reg write_outstanding_r;
    reg write_cooldown_r;
    reg  [            1:0] write_fifo_op;   // FIFO操作码：00-无操作，01-只弹出，10-只推入，11-同时推入弹出

    // 读取请求FIFO数组 - 改为reg类型
    reg read_fifo_mem_op_lb[0:FIFO_DEPTH-1];
    reg read_fifo_mem_op_lh[0:FIFO_DEPTH-1];
    reg read_fifo_mem_op_lw[0:FIFO_DEPTH-1];
    reg read_fifo_mem_op_ld[0:FIFO_DEPTH-1];
    reg read_fifo_mem_op_lbu[0:FIFO_DEPTH-1];
    reg read_fifo_mem_op_lhu[0:FIFO_DEPTH-1];
    reg read_fifo_mem_op_lwu[0:FIFO_DEPTH-1];
    reg [4:0] read_fifo_rd_addr[0:FIFO_DEPTH-1];
    reg [`MEM_OFFSET_WIDTH-1:0] read_fifo_mem_addr_index[0:FIFO_DEPTH-1];
    reg [`COMMIT_ID_WIDTH-1:0] read_fifo_commit_id[0:FIFO_DEPTH-1];

    // 写请求FIFO数组 - 改为reg类型
    reg [`BUS_DATA_WIDTH-1:0] write_fifo_data[0:FIFO_DEPTH-1];
    reg [`MEM_WMASK_WIDTH-1:0] write_fifo_strb[0:FIFO_DEPTH-1];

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
    assign read_req_valid      = valid_op && is_load_op &&
                                 !write_outstanding_r && !write_cooldown_r &&
                                 !read_outstanding_r && !read_cooldown_r;
    assign write_req_valid     = valid_op && is_store_op;

    // 同周期响应判断
    wire same_cycle_response;
    assign same_cycle_response = 1'b0;

    // 访存阻塞信号 - 简化为32位指令处理
    assign mem_stall_o = req_mem_i && !int_assert_i &&
                         (input_fifo_full || split_first_pending_r || split_second_pending_r ||
                          split_load_wait_second_r ||
                          read_outstanding_r || read_cooldown_r ||
                          write_outstanding_r || write_cooldown_r ||
                          (effective_req_mem_i && effective_mem_split_i &&
                           !split_first_pending_r && !split_second_pending_r &&
                           !split_load_wait_second_r &&
                           (!input_fifo_empty || !input_request_accepted)));
    assign mem_busy_o = !read_fifo_empty || !write_fifo_empty || read_outstanding_r || write_outstanding_r;

    // 读请求FIFO操作
    wire read_fifo_wr_en;
    wire read_fifo_rd_en;

    // 写请求FIFO操作
    wire write_fifo_wr_en;
    wire write_fifo_rd_en;

    // AXI控制信号
    wire axi_rready;
    wire axi_bready;

    // 读控制信号逻辑
    assign axi_rready = 1'b1;  // 始终保持读数据通道ready

    // 读FIFO写入使能 - 当地址握手成功但数据未同时到达时，添加保护机制
    assign read_fifo_wr_en = (M_AXI_ARVALID & M_AXI_ARREADY) & read_fifo_wr_allow;

    // 读FIFO读取使能 - 当等待数据且数据到达时，添加保护机制
    assign read_fifo_rd_en = M_AXI_RVALID & axi_rready & read_fifo_rd_allow;

    // 写FIFO写入使能 - 当地址握手成功但数据握手失败时，添加保护机制
    assign write_fifo_wr_en = write_req_valid & M_AXI_AWREADY & ~M_AXI_WREADY & write_fifo_wr_allow;

    // 写FIFO读取使能 - 当FIFO非空且数据握手成功时，添加保护机制
    assign write_fifo_rd_en = write_fifo_rd_allow & M_AXI_WREADY;

    // FIFO操作码生成，使用位拼接整理
    assign read_fifo_op = {read_fifo_wr_en, read_fifo_rd_en};
    assign write_fifo_op = {write_fifo_wr_en, write_fifo_rd_en};

    wire write_req_accepted = write_req_valid && M_AXI_AWVALID && M_AXI_AWREADY;

    // 寄存器写回逻辑 - 修改ldl判断条件
    wire reg_write_valid_set;
    wire reg_write_valid_nxt;

    assign reg_write_valid_set = (axi_rready & M_AXI_RVALID) &&
                                 !(split_load_wait_second_r && !split_load_first_done_r) &&
                                 !split_load_first_resp_now;
    assign reg_write_valid_nxt = reg_write_valid_set;

    // 直接从AXI读取数据
    assign axi_read_data       = M_AXI_RDATA;

    // 从FIFO中获取当前处理的请求信息 - 使用effective信号
    wire [`MEM_OFFSET_WIDTH-1:0] curr_mem_addr_index = same_cycle_response ? issue_mem_addr_index : read_fifo_mem_addr_index[read_fifo_rd_ptr];
    wire curr_mem_op_lb = same_cycle_response ? issue_mem_op_lb_i : read_fifo_mem_op_lb[read_fifo_rd_ptr];
    wire curr_mem_op_lh = same_cycle_response ? issue_mem_op_lh_i : read_fifo_mem_op_lh[read_fifo_rd_ptr];
    wire curr_mem_op_lw = same_cycle_response ? issue_mem_op_lw_i : read_fifo_mem_op_lw[read_fifo_rd_ptr];
    wire curr_mem_op_ld = same_cycle_response ? issue_mem_op_ld_i : read_fifo_mem_op_ld[read_fifo_rd_ptr];
    wire curr_mem_op_lbu = same_cycle_response ? issue_mem_op_lbu_i : read_fifo_mem_op_lbu[read_fifo_rd_ptr];
    wire curr_mem_op_lhu = same_cycle_response ? issue_mem_op_lhu_i : read_fifo_mem_op_lhu[read_fifo_rd_ptr];
    wire curr_mem_op_lwu = same_cycle_response ? issue_mem_op_lwu_i : read_fifo_mem_op_lwu[read_fifo_rd_ptr];
    wire [`REG_ADDR_WIDTH-1:0] curr_rd_addr = same_cycle_response ? issue_rd_addr_i : read_fifo_rd_addr[read_fifo_rd_ptr];
    wire [`COMMIT_ID_WIDTH-1:0] curr_commit_id = same_cycle_response ? issue_commit_id_i : read_fifo_commit_id[read_fifo_rd_ptr];

    wire [(2*`BUS_DATA_WIDTH)-1:0] split_concat_data = {axi_read_data, split_load_first_data_r};
    wire [6:0] split_shift_bits = split_load_offset_r * 8;
    wire [(2*`BUS_DATA_WIDTH)-1:0] split_shifted_data = split_concat_data >> split_shift_bits;
    wire [`BUS_DATA_WIDTH-1:0] split_aligned_data = split_shifted_data[`BUS_DATA_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] split_lb_data = {{(`REG_DATA_WIDTH-8){split_aligned_data[7]}}, split_aligned_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] split_lbu_data = {{(`REG_DATA_WIDTH-8){1'b0}}, split_aligned_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] split_lh_data = {{(`REG_DATA_WIDTH-16){split_aligned_data[15]}}, split_aligned_data[15:0]};
    wire [`REG_DATA_WIDTH-1:0] split_lhu_data = {{(`REG_DATA_WIDTH-16){1'b0}}, split_aligned_data[15:0]};
    wire [`REG_DATA_WIDTH-1:0] split_lw_data = {{(`REG_DATA_WIDTH-32){split_aligned_data[31]}}, split_aligned_data[31:0]};
    wire [`REG_DATA_WIDTH-1:0] split_lwu_data = {{(`REG_DATA_WIDTH-32){1'b0}}, split_aligned_data[31:0]};
    wire [`REG_DATA_WIDTH-1:0] split_ld_data = split_aligned_data[`REG_DATA_WIDTH-1:0];
    wire split_second_resp = split_load_wait_second_r && split_load_first_done_r && (axi_rready & M_AXI_RVALID);

    // 字节加载数据的与或逻辑
    wire [6:0] load_shift_bits = curr_mem_addr_index * 8;
    wire [`BUS_DATA_WIDTH-1:0] aligned_load_data = axi_read_data >> load_shift_bits;
    wire [`REG_DATA_WIDTH-1:0] lb_data = {{(`REG_DATA_WIDTH-8){aligned_load_data[7]}}, aligned_load_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] lbu_data = {{(`REG_DATA_WIDTH-8){1'b0}}, aligned_load_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] lh_data = {{(`REG_DATA_WIDTH-16){aligned_load_data[15]}}, aligned_load_data[15:0]};
    wire [`REG_DATA_WIDTH-1:0] lhu_data = {{(`REG_DATA_WIDTH-16){1'b0}}, aligned_load_data[15:0]};
    wire [`REG_DATA_WIDTH-1:0] lw_data = {{(`REG_DATA_WIDTH-32){aligned_load_data[31]}}, aligned_load_data[31:0]};
    wire [`REG_DATA_WIDTH-1:0] lwu_data = {{(`REG_DATA_WIDTH-32){1'b0}}, aligned_load_data[31:0]};
    wire [`REG_DATA_WIDTH-1:0] ld_data = aligned_load_data[`REG_DATA_WIDTH-1:0];

    // 与或逻辑并行选择当前读取数据的寄存器写回值
    wire [`REG_DATA_WIDTH-1:0] normal_reg_wdata =
       ({`REG_DATA_WIDTH{curr_mem_op_lb}} & lb_data) |
       ({`REG_DATA_WIDTH{curr_mem_op_lbu}} & lbu_data) |
       ({`REG_DATA_WIDTH{curr_mem_op_lh}} & lh_data) |
       ({`REG_DATA_WIDTH{curr_mem_op_lhu}} & lhu_data) |
       ({`REG_DATA_WIDTH{curr_mem_op_lw}} & lw_data) |
       ({`REG_DATA_WIDTH{curr_mem_op_lwu}} & lwu_data) |
       ({`REG_DATA_WIDTH{curr_mem_op_ld}} & ld_data);

    wire split_curr_mem_op_lb = split_second_mem_op_lb_r;
    wire split_curr_mem_op_lh = split_second_mem_op_lh_r;
    wire split_curr_mem_op_lw = split_second_mem_op_lw_r;
    wire split_curr_mem_op_ld = split_second_mem_op_ld_r;
    wire split_curr_mem_op_lbu = split_second_mem_op_lbu_r;
    wire split_curr_mem_op_lhu = split_second_mem_op_lhu_r;
    wire split_curr_mem_op_lwu = split_second_mem_op_lwu_r;

    wire [`REG_DATA_WIDTH-1:0] split_reg_wdata =
        ({`REG_DATA_WIDTH{split_curr_mem_op_lb}} & split_lb_data) |
        ({`REG_DATA_WIDTH{split_curr_mem_op_lbu}} & split_lbu_data) |
        ({`REG_DATA_WIDTH{split_curr_mem_op_lh}} & split_lh_data) |
        ({`REG_DATA_WIDTH{split_curr_mem_op_lhu}} & split_lhu_data) |
        ({`REG_DATA_WIDTH{split_curr_mem_op_lw}} & split_lw_data) |
        ({`REG_DATA_WIDTH{split_curr_mem_op_lwu}} & split_lwu_data) |
        ({`REG_DATA_WIDTH{split_curr_mem_op_ld}} & split_ld_data);

        wire [`REG_DATA_WIDTH-1:0] current_reg_wdata = split_second_resp ? split_reg_wdata : normal_reg_wdata;

    // 从FIFO获取或直接使用的写数据 - 使用effective信号
    wire [`BUS_DATA_WIDTH-1:0] mem_wdata_out = !write_fifo_empty ? write_fifo_data[write_fifo_rd_ptr] : issue_mem_wdata_i;
    wire [`MEM_WMASK_WIDTH-1:0] mem_wmask_out = !write_fifo_empty ? write_fifo_strb[write_fifo_rd_ptr] : issue_mem_wmask_i;

    // 输入请求FIFO更新逻辑 - 简化为普通32位指令处理
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            direct_req_issued_r <= 1'b0;
            direct_req_sig_r <= '0;
            input_fifo_wr_ptr <= {INPUT_FIFO_PTR_WIDTH{1'b0}};
            input_fifo_rd_ptr <= {INPUT_FIFO_PTR_WIDTH{1'b0}};
            input_fifo_count  <= {INPUT_FIFO_CNT_WIDTH{1'b0}};
            // 重置所有输入FIFO条目
            for (int i = 0; i < INPUT_FIFO_DEPTH; i++) begin
                input_fifo_req_mem[i]      <= 1'b0;
                input_fifo_mem_op_lb[i]    <= 1'b0;
                input_fifo_mem_op_lh[i]    <= 1'b0;
                input_fifo_mem_op_lw[i]    <= 1'b0;
                input_fifo_mem_op_ld[i]    <= 1'b0;
                input_fifo_mem_op_lbu[i]   <= 1'b0;
                input_fifo_mem_op_lhu[i]   <= 1'b0;
                input_fifo_mem_op_lwu[i]   <= 1'b0;
                input_fifo_mem_op_load[i]  <= 1'b0;
                input_fifo_mem_op_store[i] <= 1'b0;
                input_fifo_rd_addr[i]      <= 5'b0;
                input_fifo_mem_addr[i]     <= '0;
                input_fifo_mem_wdata[i]    <= '0;
                input_fifo_mem_wmask[i]    <= '0;
                input_fifo_commit_id[i]    <= {`COMMIT_ID_WIDTH{1'b0}};
            end
        end else begin
            if (int_assert_i) begin
                direct_req_issued_r <= 1'b0;
            end else begin
                if (!req_mem_i || (direct_req_sig != direct_req_sig_r)) begin
                    direct_req_issued_r <= 1'b0;
                end
                if (direct_request_accepted || should_push_input_fifo || split_request_buffered) begin
                    direct_req_issued_r <= 1'b1;
                    direct_req_sig_r <= direct_req_sig;
                end
            end
            case (input_fifo_op)
                2'b10: begin  // 只推入
                    if (input_fifo_wr_allow) begin
                        // 所有指令，推入一个请求
                        input_fifo_wr_ptr <= (input_fifo_wr_ptr + 1'b1) % INPUT_FIFO_DEPTH;
                        input_fifo_count <= input_fifo_count + 1'b1;
                        // 更新当前写指针位置的数据
                        input_fifo_req_mem[input_fifo_wr_ptr] <= req_mem_i;
                        input_fifo_mem_op_lb[input_fifo_wr_ptr] <= mem_op_lb_i;
                        input_fifo_mem_op_lh[input_fifo_wr_ptr] <= mem_op_lh_i;
                        input_fifo_mem_op_lw[input_fifo_wr_ptr] <= mem_op_lw_i;
                        input_fifo_mem_op_ld[input_fifo_wr_ptr] <= mem_op_ld_i;
                        input_fifo_mem_op_lbu[input_fifo_wr_ptr] <= mem_op_lbu_i;
                        input_fifo_mem_op_lhu[input_fifo_wr_ptr] <= mem_op_lhu_i;
                        input_fifo_mem_op_lwu[input_fifo_wr_ptr] <= mem_op_lwu_i;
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
                        input_fifo_rd_ptr <= (input_fifo_rd_ptr + 1'b1) % INPUT_FIFO_DEPTH;
                        input_fifo_count  <= input_fifo_count - 1'b1;
                    end
                end
                2'b11: begin  // 同时推入弹出
                    // 单推入单弹出
                    input_fifo_wr_ptr <= (input_fifo_wr_ptr + 1'b1) % INPUT_FIFO_DEPTH;
                    input_fifo_rd_ptr <= (input_fifo_rd_ptr + 1'b1) % INPUT_FIFO_DEPTH;
                    // 计数器不变
                    // 更新当前写指针位置的数据
                    input_fifo_req_mem[input_fifo_wr_ptr] <= req_mem_i;
                    input_fifo_mem_op_lb[input_fifo_wr_ptr] <= mem_op_lb_i;
                    input_fifo_mem_op_lh[input_fifo_wr_ptr] <= mem_op_lh_i;
                    input_fifo_mem_op_lw[input_fifo_wr_ptr] <= mem_op_lw_i;
                    input_fifo_mem_op_ld[input_fifo_wr_ptr] <= mem_op_ld_i;
                    input_fifo_mem_op_lbu[input_fifo_wr_ptr] <= mem_op_lbu_i;
                    input_fifo_mem_op_lhu[input_fifo_wr_ptr] <= mem_op_lhu_i;
                    input_fifo_mem_op_lwu[input_fifo_wr_ptr] <= mem_op_lwu_i;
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

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            split_first_pending_r <= 1'b0;
            split_first_is_load_r <= 1'b0;
            split_first_is_store_r <= 1'b0;
            split_first_mem_op_lb_r <= 1'b0;
            split_first_mem_op_lh_r <= 1'b0;
            split_first_mem_op_lw_r <= 1'b0;
            split_first_mem_op_ld_r <= 1'b0;
            split_first_mem_op_lbu_r <= 1'b0;
            split_first_mem_op_lhu_r <= 1'b0;
            split_first_mem_op_lwu_r <= 1'b0;
            split_first_rd_addr_r <= 5'b0;
            split_first_mem_addr_r <= '0;
            split_first_mem_wdata_r <= '0;
            split_first_mem_wmask_r <= '0;
            split_first_commit_id_r <= {`COMMIT_ID_WIDTH{1'b0}};
            split_first_second_valid_r <= 1'b0;
            split_first_second_addr_r <= '0;
            split_first_second_wdata_r <= '0;
            split_first_second_wmask_r <= '0;
            split_first_load_offset_r <= '0;

            split_second_pending_r <= 1'b0;
            split_second_is_load_r <= 1'b0;
            split_second_is_store_r <= 1'b0;
            split_second_mem_op_lb_r <= 1'b0;
            split_second_mem_op_lh_r <= 1'b0;
            split_second_mem_op_lw_r <= 1'b0;
            split_second_mem_op_ld_r <= 1'b0;
            split_second_mem_op_lbu_r <= 1'b0;
            split_second_mem_op_lhu_r <= 1'b0;
            split_second_mem_op_lwu_r <= 1'b0;
            split_second_rd_addr_r <= 5'b0;
            split_second_mem_addr_r <= '0;
            split_second_mem_wdata_r <= '0;
            split_second_mem_wmask_r <= '0;
            split_second_commit_id_r <= {`COMMIT_ID_WIDTH{1'b0}};
            split_load_wait_second_r <= 1'b0;
            split_load_first_done_r <= 1'b0;
            split_load_first_data_r <= '0;
            split_load_offset_r <= '0;
        end else begin
            if (int_assert_i) begin
                split_first_pending_r <= 1'b0;
                split_second_pending_r <= 1'b0;
                split_load_wait_second_r <= 1'b0;
                split_load_first_done_r <= 1'b0;
            end else begin
                if (split_request_buffered) begin
                    split_first_pending_r <= 1'b1;
                    split_first_is_load_r <= mem_op_load_i;
                    split_first_is_store_r <= mem_op_store_i;
                    split_first_mem_op_lb_r <= mem_op_lb_i;
                    split_first_mem_op_lh_r <= mem_op_lh_i;
                    split_first_mem_op_lw_r <= mem_op_lw_i;
                    split_first_mem_op_ld_r <= mem_op_ld_i;
                    split_first_mem_op_lbu_r <= mem_op_lbu_i;
                    split_first_mem_op_lhu_r <= mem_op_lhu_i;
                    split_first_mem_op_lwu_r <= mem_op_lwu_i;
                    split_first_rd_addr_r <= rd_addr_i;
                    split_first_mem_addr_r <= mem_addr_i;
                    split_first_mem_wdata_r <= mem_wdata_i;
                    split_first_mem_wmask_r <= mem_wmask_i;
                    split_first_commit_id_r <= commit_id_i;
                    split_first_second_valid_r <= mem_split_second_valid_i;
                    split_first_second_addr_r <= mem_second_addr_i;
                    split_first_second_wdata_r <= mem_second_wdata_i;
                    split_first_second_wmask_r <= mem_second_wmask_i;
                    split_first_load_offset_r <= mem_load_offset_i;
                end

                if (input_request_accepted && effective_mem_split_i && effective_mem_split_second_valid_i && input_fifo_empty) begin
                    split_second_pending_r <= 1'b1;
                    split_second_is_load_r <= effective_mem_op_load_i;
                    split_second_is_store_r <= effective_mem_op_store_i;
                    split_second_mem_op_lb_r <= effective_mem_op_lb_i;
                    split_second_mem_op_lh_r <= effective_mem_op_lh_i;
                    split_second_mem_op_lw_r <= effective_mem_op_lw_i;
                    split_second_mem_op_ld_r <= effective_mem_op_ld_i;
                    split_second_mem_op_lbu_r <= effective_mem_op_lbu_i;
                    split_second_mem_op_lhu_r <= effective_mem_op_lhu_i;
                    split_second_mem_op_lwu_r <= effective_mem_op_lwu_i;
                    split_second_rd_addr_r <= effective_rd_addr_i;
                    split_second_mem_addr_r <= effective_mem_second_addr_i;
                    split_second_mem_wdata_r <= effective_mem_second_wdata_i;
                    split_second_mem_wmask_r <= effective_mem_second_wmask_i;
                    split_second_commit_id_r <= effective_commit_id_i;

                    if (effective_mem_op_load_i) begin
                        split_load_wait_second_r <= 1'b1;
                        split_load_first_done_r <= split_load_first_resp_now;
                        if (split_load_first_resp_now) begin
                            split_load_first_data_r <= axi_read_data;
                        end
                        split_load_offset_r <= effective_mem_load_offset_i;
                    end
                end else if (split_first_request_accepted) begin
                    split_first_pending_r <= 1'b0;
                    if (split_first_second_valid_r) begin
                        split_second_pending_r <= 1'b1;
                        split_second_is_load_r <= split_first_is_load_r;
                        split_second_is_store_r <= split_first_is_store_r;
                        split_second_mem_op_lb_r <= split_first_mem_op_lb_r;
                        split_second_mem_op_lh_r <= split_first_mem_op_lh_r;
                        split_second_mem_op_lw_r <= split_first_mem_op_lw_r;
                        split_second_mem_op_ld_r <= split_first_mem_op_ld_r;
                        split_second_mem_op_lbu_r <= split_first_mem_op_lbu_r;
                        split_second_mem_op_lhu_r <= split_first_mem_op_lhu_r;
                        split_second_mem_op_lwu_r <= split_first_mem_op_lwu_r;
                        split_second_rd_addr_r <= split_first_rd_addr_r;
                        split_second_mem_addr_r <= split_first_second_addr_r;
                        split_second_mem_wdata_r <= split_first_second_wdata_r;
                        split_second_mem_wmask_r <= split_first_second_wmask_r;
                        split_second_commit_id_r <= split_first_commit_id_r;

                        if (split_first_is_load_r) begin
                            split_load_wait_second_r <= 1'b1;
                            split_load_first_done_r <= 1'b0;
                            split_load_offset_r <= split_first_load_offset_r;
                        end
                    end
                end else if (split_second_request_accepted) begin
                    split_second_pending_r <= 1'b0;
                end

                if (split_load_wait_second_r && (axi_rready & M_AXI_RVALID)) begin
                    if (!split_load_first_done_r) begin
                        split_load_first_done_r <= 1'b1;
                        split_load_first_data_r <= axi_read_data;
                    end else begin
                        split_load_wait_second_r <= 1'b0;
                        split_load_first_done_r <= 1'b0;
                    end
                end
            end
        end
    end

    // 合并读请求类型FIFO - 更新64位支持
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            read_fifo_wr_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            read_fifo_rd_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            read_fifo_count  <= {FIFO_CNT_WIDTH{1'b0}};
            read_outstanding_r <= 1'b0;
            read_cooldown_r <= 1'b0;
            // 重置所有读FIFO条目
            for (int i = 0; i < FIFO_DEPTH; i++) begin
                read_fifo_mem_op_lb[i]      <= 1'b0;
                read_fifo_mem_op_lh[i]      <= 1'b0;
                read_fifo_mem_op_lw[i]      <= 1'b0;
                read_fifo_mem_op_ld[i]      <= 1'b0;
                read_fifo_mem_op_lbu[i]     <= 1'b0;
                read_fifo_mem_op_lhu[i]     <= 1'b0;
                read_fifo_mem_op_lwu[i]     <= 1'b0;
                read_fifo_rd_addr[i]        <= 5'b0;
                read_fifo_mem_addr_index[i] <= '0;
                read_fifo_commit_id[i]      <= {`COMMIT_ID_WIDTH{1'b0}};
            end
        end else begin
            read_cooldown_r <= 1'b0;
            if (M_AXI_RVALID && axi_rready) begin
                read_outstanding_r <= 1'b0;
                read_cooldown_r <= 1'b1;
            end
            if (M_AXI_ARVALID && M_AXI_ARREADY) begin
                read_outstanding_r <= 1'b1;
            end
            case (read_fifo_op)
                2'b10: begin  // 只推入
                    if (read_fifo_wr_allow) begin
                        read_fifo_wr_ptr <= (read_fifo_wr_ptr + 1'b1) % FIFO_DEPTH;
                        read_fifo_count <= read_fifo_count + 1'b1;

                        // 更新当前写指针位置的数据 - 使用issue信号
                        read_fifo_mem_op_lb[read_fifo_wr_ptr] <= issue_mem_op_lb_i;
                        read_fifo_mem_op_lh[read_fifo_wr_ptr] <= issue_mem_op_lh_i;
                        read_fifo_mem_op_lw[read_fifo_wr_ptr] <= issue_mem_op_lw_i;
                        read_fifo_mem_op_ld[read_fifo_wr_ptr] <= issue_mem_op_ld_i;
                        read_fifo_mem_op_lbu[read_fifo_wr_ptr] <= issue_mem_op_lbu_i;
                        read_fifo_mem_op_lhu[read_fifo_wr_ptr] <= issue_mem_op_lhu_i;
                        read_fifo_mem_op_lwu[read_fifo_wr_ptr] <= issue_mem_op_lwu_i;
                        read_fifo_rd_addr[read_fifo_wr_ptr] <= issue_rd_addr_i;
                        read_fifo_mem_addr_index[read_fifo_wr_ptr] <= issue_mem_addr_index;
                        read_fifo_commit_id[read_fifo_wr_ptr] <= issue_commit_id_i;
                    end
                end
                2'b01: begin  // 只弹出
                    if (read_fifo_rd_allow) begin
                        read_fifo_rd_ptr <= (read_fifo_rd_ptr + 1'b1) % FIFO_DEPTH;
                        read_fifo_count  <= read_fifo_count - 1'b1;
                    end
                end
                2'b11: begin  // 同时推入弹出
                    read_fifo_wr_ptr <= (read_fifo_wr_ptr + 1'b1) % FIFO_DEPTH;
                    read_fifo_rd_ptr <= (read_fifo_rd_ptr + 1'b1) % FIFO_DEPTH;
                    // 计数器不变

                    // 更新当前写指针位置的数据 - 使用issue信号
                    read_fifo_mem_op_lb[read_fifo_wr_ptr] <= issue_mem_op_lb_i;
                    read_fifo_mem_op_lh[read_fifo_wr_ptr] <= issue_mem_op_lh_i;
                    read_fifo_mem_op_lw[read_fifo_wr_ptr] <= issue_mem_op_lw_i;
                    read_fifo_mem_op_ld[read_fifo_wr_ptr] <= issue_mem_op_ld_i;
                    read_fifo_mem_op_lbu[read_fifo_wr_ptr] <= issue_mem_op_lbu_i;
                    read_fifo_mem_op_lhu[read_fifo_wr_ptr] <= issue_mem_op_lhu_i;
                    read_fifo_mem_op_lwu[read_fifo_wr_ptr] <= issue_mem_op_lwu_i;
                    read_fifo_rd_addr[read_fifo_wr_ptr] <= issue_rd_addr_i;
                    read_fifo_mem_addr_index[read_fifo_wr_ptr] <= issue_mem_addr_index;
                    read_fifo_commit_id[read_fifo_wr_ptr] <= issue_commit_id_i;
                end
                default: begin
                    // 保持当前状态
                end
            endcase
        end
    end

    // 合并写数据通道FIFO
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            write_fifo_wr_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            write_fifo_rd_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            write_fifo_count  <= {FIFO_CNT_WIDTH{1'b0}};
            write_outstanding_r <= 1'b0;
            write_cooldown_r <= 1'b0;
            // 重置所有写FIFO条目
            for (int i = 0; i < FIFO_DEPTH; i++) begin
                write_fifo_data[i] <= '0;
                write_fifo_strb[i] <= '0;
            end
        end else begin
            write_cooldown_r <= 1'b0;
            if (M_AXI_BVALID && M_AXI_BREADY) begin
                write_outstanding_r <= 1'b0;
            end
            if (write_req_accepted) begin
                write_outstanding_r <= 1'b1;
                write_cooldown_r <= 1'b1;
            end
            case (write_fifo_op)
                2'b10: begin  // 只推入
                    if (write_fifo_wr_allow) begin
                        write_fifo_wr_ptr <= (write_fifo_wr_ptr + 1'b1) % FIFO_DEPTH;
                        write_fifo_count <= write_fifo_count + 1'b1;
                        write_fifo_data[write_fifo_wr_ptr] <= issue_mem_wdata_i;
                        write_fifo_strb[write_fifo_wr_ptr] <= issue_mem_wmask_i;
                    end
                end
                2'b01: begin  // 只弹出
                    if (write_fifo_rd_allow) begin
                        write_fifo_rd_ptr <= (write_fifo_rd_ptr + 1'b1) % FIFO_DEPTH;
                        write_fifo_count  <= write_fifo_count - 1'b1;
                    end
                end
                2'b11: begin  // 同时推入弹出
                    write_fifo_wr_ptr                  <= (write_fifo_wr_ptr + 1'b1) % FIFO_DEPTH;
                    write_fifo_rd_ptr                  <= (write_fifo_rd_ptr + 1'b1) % FIFO_DEPTH;
                    // 计数器不变
                    write_fifo_data[write_fifo_wr_ptr] <= issue_mem_wdata_i;
                    write_fifo_strb[write_fifo_wr_ptr] <= issue_mem_wmask_i;
                end
                default: begin
                    // 保持当前状态
                end
            endcase
        end
    end

    // AXI接口信号赋值
    // 写控制信号逻辑
    assign axi_bready    = 1'b1;  // 始终准备接收写响应

    // 写地址通道 - 使用effective信号，添加write_fifo_full阻塞
    assign M_AXI_AWADDR  = issue_mem_addr_i;
    assign M_AXI_AWPROT  = 3'h0;
    assign M_AXI_AWVALID = write_req_valid && !write_fifo_full;  // 写FIFO满时不发送写请求

    // 写数据通道
    assign M_AXI_WDATA   = mem_wdata_out;
    assign M_AXI_WSTRB   = mem_wmask_out;
    assign M_AXI_WVALID  = write_req_valid || !write_fifo_empty;

    // 写响应通道
    assign M_AXI_BREADY  = axi_bready;

    // 读地址通道 - 使用effective信号，添加read_fifo_full阻塞
    assign M_AXI_ARADDR  = issue_mem_addr_i;
    assign M_AXI_ARPROT  = 3'h0;
    assign M_AXI_ARVALID = read_req_valid &&
                           !read_fifo_full &&
                           !write_outstanding_r && !write_cooldown_r &&
                           !read_outstanding_r && !read_cooldown_r;

    // 读数据通道
    assign M_AXI_RREADY  = axi_rready;

    // 寄存器写回信号 - 直接使用组合逻辑连接，支持64位
    assign reg_we_o      = reg_write_valid_nxt;
    assign reg_wdata_o   = current_reg_wdata;
    assign reg_waddr_o   = split_second_resp ? split_second_rd_addr_r : curr_rd_addr;
    assign commit_id_o   = split_second_resp ? split_second_commit_id_r : curr_commit_id;

`ifdef DEBUG_RV64_LSU_LOAD
    always_ff @(posedge clk) begin
        if (rst_n && reg_write_valid_nxt && (curr_mem_op_lw || curr_mem_op_lwu || curr_mem_op_ld)) begin
            $display("DEBUG_LSU load idx=%0d axi=%h lw=%0d lwu=%0d ld=%0d out=%h",
                     curr_mem_addr_index, axi_read_data, curr_mem_op_lw, curr_mem_op_lwu, curr_mem_op_ld, current_reg_wdata);
        end
    end
`endif

endmodule
