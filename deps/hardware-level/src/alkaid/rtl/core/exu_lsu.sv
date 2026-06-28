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
    input wire       mem_op_sb_i,
    input wire       mem_op_sh_i,
    input wire       mem_op_sw_i,
    input wire       mem_op_sd_i,
    input wire       mem_op_amo_i,
    input wire [`AMO_OP_WIDTH-1:0] mem_amo_op_i,
    input wire       mem_op_amo_d_i,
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
    localparam logic [BUS_BYTE_IDX_WIDTH:0] BUS_BYTES_U =
        BUS_BYTES[BUS_BYTE_IDX_WIDTH:0];
    localparam logic [2:0] LOAD_TYPE_LB  = 3'd0;
    localparam logic [2:0] LOAD_TYPE_LH  = 3'd1;
    localparam logic [2:0] LOAD_TYPE_LW  = 3'd2;
    localparam logic [2:0] LOAD_TYPE_LBU = 3'd3;
    localparam logic [2:0] LOAD_TYPE_LHU = 3'd4;
    localparam logic [2:0] LOAD_TYPE_LWU = 3'd5;
    localparam logic [2:0] LOAD_TYPE_LD  = 3'd6;
    localparam logic [1:0] MEM_SIZE_BYTE = 2'd0;
    localparam logic [1:0] MEM_SIZE_HALF = 2'd1;
    localparam logic [1:0] MEM_SIZE_WORD = 2'd2;
    localparam logic [1:0] MEM_SIZE_DWORD = 2'd3;
    localparam int LSU_HOT_CACHE_DEPTH = 256;
    localparam int LSU_HOT_CACHE_IDX_WIDTH = $clog2(LSU_HOT_CACHE_DEPTH);
    localparam int LSU_HOT_CACHE_TAG_WIDTH =
        C_M_AXI_ADDR_WIDTH - BUS_BYTE_IDX_WIDTH - LSU_HOT_CACHE_IDX_WIDTH;
    localparam logic [C_M_AXI_ADDR_WIDTH-1:0] LSU_HOT_CACHE_DTCM_BASE =
        `DTCM_BASE_ADDR;
    localparam logic [C_M_AXI_ADDR_WIDTH-1:0] LSU_HOT_CACHE_DTCM_END =
        `DTCM_BASE_ADDR + `DTCM_SIZE;

    wire [BUS_BYTE_IDX_WIDTH-1:0] mem_addr_index;
    wire       valid_op;  // 有效操作信号（无中断且有内存请求）
    wire [2:0] mem_load_type_i =
        mem_op_lb_i ? LOAD_TYPE_LB :
        mem_op_lh_i ? LOAD_TYPE_LH :
        mem_op_lbu_i ? LOAD_TYPE_LBU :
        mem_op_lhu_i ? LOAD_TYPE_LHU :
        (`IS_RV64 && mem_op_lwu_i) ? LOAD_TYPE_LWU :
        (`IS_RV64 && mem_op_ld_i) ? LOAD_TYPE_LD :
        LOAD_TYPE_LW;
    wire [1:0] mem_store_size_i =
        (`IS_RV64 && mem_op_sd_i) ? MEM_SIZE_DWORD :
        mem_op_sw_i ? MEM_SIZE_WORD :
        mem_op_sh_i ? MEM_SIZE_HALF :
        MEM_SIZE_BYTE;
`ifdef ALKAID_ENABLE_A
	    wire atomic_req = req_mem_i && mem_op_amo_i;
`else
	    wire atomic_req = 1'b0;
`endif
	    wire normal_req_mem = req_mem_i && !atomic_req;

    // 添加之前隐式声明的信号
    wire       read_req_valid;
    wire       write_req_valid;

    function automatic [C_M_AXI_DATA_WIDTH-1:0] align_store_bus(
        input [`REG_DATA_WIDTH-1:0] data_i,
        input [BUS_BYTE_IDX_WIDTH-1:0] idx_i
    );
        integer store_byte_i;
        integer bus_byte_i;
        begin
            align_store_bus = {C_M_AXI_DATA_WIDTH{1'b0}};
            for (store_byte_i = 0; store_byte_i < (`REG_DATA_WIDTH / 8); store_byte_i = store_byte_i + 1) begin
                bus_byte_i = idx_i + store_byte_i;
                if (bus_byte_i < BUS_BYTES) begin
                    align_store_bus[bus_byte_i*8+:8] = data_i[store_byte_i*8+:8];
                end
            end
        end
    endfunction

`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    reg                            split_second_valid;
    reg                            split_second_is_store;
    reg [2:0]                      split_second_load_type;
    reg [1:0]                      split_second_store_size;
    reg [`REG_ADDR_WIDTH-1:0]      split_second_rd_addr;
    reg [C_M_AXI_ADDR_WIDTH-1:0]   split_second_mem_addr;
    reg [`REG_DATA_WIDTH-1:0]      split_second_mem_wdata;
    reg [C_M_AXI_DATA_WIDTH/8-1:0] split_second_mem_wmask;
    reg [`COMMIT_ID_WIDTH-1:0]     split_second_commit_id;
    reg [BUS_BYTE_IDX_WIDTH-1:0]   split_second_orig_index;

	    reg                            split_read_hold_valid;
	    reg [C_M_AXI_DATA_WIDTH-1:0]   split_read_hold_data;
	    reg [BUS_BYTE_IDX_WIDTH-1:0]   split_read_hold_index;
	`else
	    wire                           split_second_valid = 1'b0;
	    wire                           split_second_is_store = 1'b0;
    wire [2:0]                     split_second_load_type = LOAD_TYPE_LW;
    wire [1:0]                     split_second_store_size = MEM_SIZE_BYTE;
    wire [`REG_ADDR_WIDTH-1:0]     split_second_rd_addr = {`REG_ADDR_WIDTH{1'b0}};
    wire [C_M_AXI_ADDR_WIDTH-1:0]  split_second_mem_addr = {C_M_AXI_ADDR_WIDTH{1'b0}};
    wire [`REG_DATA_WIDTH-1:0]     split_second_mem_wdata = {`REG_DATA_WIDTH{1'b0}};
    wire [C_M_AXI_DATA_WIDTH/8-1:0] split_second_mem_wmask =
        {(C_M_AXI_DATA_WIDTH/8){1'b0}};
    wire [`COMMIT_ID_WIDTH-1:0]    split_second_commit_id = {`COMMIT_ID_WIDTH{1'b0}};
    wire [BUS_BYTE_IDX_WIDTH-1:0]  split_second_orig_index = {BUS_BYTE_IDX_WIDTH{1'b0}};
`endif

    // 输入请求FIFO相关参数和信号
    localparam INPUT_FIFO_DEPTH = 2;
    localparam INPUT_FIFO_PTR_WIDTH = $clog2(INPUT_FIFO_DEPTH);
    localparam INPUT_FIFO_CNT_WIDTH = $clog2(INPUT_FIFO_DEPTH + 1);
    localparam [INPUT_FIFO_CNT_WIDTH-1:0] INPUT_FIFO_COUNT_ONE = 1;
    localparam [INPUT_FIFO_CNT_WIDTH-1:0] INPUT_FIFO_COUNT_PRE_FULL =
        INPUT_FIFO_DEPTH - 1;

    // 输入请求FIFO指针、计数器和状态
    reg [INPUT_FIFO_PTR_WIDTH-1:0] input_fifo_wr_ptr;
    reg [INPUT_FIFO_PTR_WIDTH-1:0] input_fifo_rd_ptr;
    reg [INPUT_FIFO_CNT_WIDTH-1:0] input_fifo_count;
    reg input_fifo_empty;
    reg input_fifo_full;

    // 显式2-entry寄存器队列，避免浅数组被Vivado推成LUTRAM。
    reg [2:0] input_fifo0_load_type;
    reg [2:0] input_fifo1_load_type;
    reg [1:0] input_fifo0_store_size;
    reg [1:0] input_fifo1_store_size;
    reg input_fifo0_is_store;
    reg input_fifo1_is_store;
    reg [4:0] input_fifo0_rd_addr;
    reg [4:0] input_fifo1_rd_addr;
    reg [C_M_AXI_ADDR_WIDTH-1:0] input_fifo0_mem_addr;
    reg [C_M_AXI_ADDR_WIDTH-1:0] input_fifo1_mem_addr;
    reg [`REG_DATA_WIDTH-1:0] input_fifo0_mem_wdata;
    reg [`REG_DATA_WIDTH-1:0] input_fifo1_mem_wdata;
    reg [C_M_AXI_DATA_WIDTH/8-1:0] input_fifo0_mem_wmask;
    reg [C_M_AXI_DATA_WIDTH/8-1:0] input_fifo1_mem_wmask;
    reg [`COMMIT_ID_WIDTH-1:0] input_fifo0_commit_id;
    reg [`COMMIT_ID_WIDTH-1:0] input_fifo1_commit_id;

    // 输入FIFO状态信号
    wire input_fifo_wr_en;
    wire input_fifo_rd_en;
    wire input_fifo_wr_allow;  // 允许写入
    wire input_fifo_rd_allow;  // 允许读取
    wire [                     1:0] input_fifo_op;        // FIFO操作码：00-无操作，01-只弹出，10-只推入，11-同时推入弹出

    // 输入FIFO保护机制
    assign input_fifo_wr_allow = !input_fifo_full;
    assign input_fifo_rd_allow = !input_fifo_empty;

    // 输入源选择 - 如果FIFO非空则使用FIFO输出，否则使用直接输入
`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    wire effective_from_split_second = split_second_valid;
`else
    wire effective_from_split_second = 1'b0;
`endif

    wire effective_req_mem_i =
        effective_from_split_second ? 1'b1 :
        (input_fifo_empty ? normal_req_mem : 1'b1);
    wire [2:0] input_fifo_load_type_rd =
        input_fifo_rd_ptr ? input_fifo1_load_type : input_fifo0_load_type;
    wire [1:0] input_fifo_store_size_rd =
        input_fifo_rd_ptr ? input_fifo1_store_size : input_fifo0_store_size;
    wire input_fifo_is_store_rd =
        input_fifo_rd_ptr ? input_fifo1_is_store : input_fifo0_is_store;
    wire [4:0] input_fifo_rd_addr_rd =
        input_fifo_rd_ptr ? input_fifo1_rd_addr : input_fifo0_rd_addr;
    wire [C_M_AXI_ADDR_WIDTH-1:0] input_fifo_mem_addr_rd =
        input_fifo_rd_ptr ? input_fifo1_mem_addr : input_fifo0_mem_addr;
    wire [`REG_DATA_WIDTH-1:0] input_fifo_mem_wdata_rd =
        input_fifo_rd_ptr ? input_fifo1_mem_wdata : input_fifo0_mem_wdata;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] input_fifo_mem_wmask_rd =
        input_fifo_rd_ptr ? input_fifo1_mem_wmask : input_fifo0_mem_wmask;
    wire [`COMMIT_ID_WIDTH-1:0] input_fifo_commit_id_rd =
        input_fifo_rd_ptr ? input_fifo1_commit_id : input_fifo0_commit_id;
    wire [2:0] effective_load_type_i =
        effective_from_split_second ? split_second_load_type :
        (input_fifo_empty ? mem_load_type_i : input_fifo_load_type_rd);
    wire [1:0] effective_store_size_i =
        effective_from_split_second ? split_second_store_size :
        (input_fifo_empty ? mem_store_size_i : input_fifo_store_size_rd);
    wire effective_mem_op_load_i =
        effective_from_split_second ? !split_second_is_store :
        (input_fifo_empty ? mem_op_load_i : !input_fifo_is_store_rd);
    wire effective_mem_op_store_i =
        effective_from_split_second ? split_second_is_store :
        (input_fifo_empty ? mem_op_store_i : input_fifo_is_store_rd);
    wire [4:0] effective_rd_addr_i =
        effective_from_split_second ? split_second_rd_addr :
        (input_fifo_empty ? rd_addr_i : input_fifo_rd_addr_rd);
    wire [C_M_AXI_ADDR_WIDTH-1:0] effective_mem_addr_i =
        effective_from_split_second ? split_second_mem_addr :
        (input_fifo_empty ? mem_addr_i : input_fifo_mem_addr_rd);
    wire [`REG_DATA_WIDTH-1:0] effective_mem_wdata_i =
        effective_from_split_second ? split_second_mem_wdata :
        (input_fifo_empty ? mem_wdata_i : input_fifo_mem_wdata_rd);
    wire [C_M_AXI_DATA_WIDTH/8-1:0] effective_mem_wmask_i =
        effective_from_split_second ? split_second_mem_wmask :
        (input_fifo_empty ? mem_wmask_i : input_fifo_mem_wmask_rd);
    wire [`COMMIT_ID_WIDTH-1:0] effective_commit_id_i =
        effective_from_split_second ? split_second_commit_id :
        (input_fifo_empty ? commit_id_i : input_fifo_commit_id_rd);

    // 输入FIFO控制逻辑 - 简化为普通请求处理
    wire normal_awvalid;
    wire normal_wvalid;
    wire normal_arvalid;
    wire normal_bready;
    wire normal_rready;
    wire lsu_hot_cache_hit;
    wire lsu_hot_cache_hit_accept;

    wire effective_request_accepted = effective_req_mem_i && !int_assert_i &&
                                      ((effective_mem_op_load_i &&
                                        ((normal_arvalid && M_AXI_ARREADY) ||
                                         lsu_hot_cache_hit_accept)) ||
                                       (effective_mem_op_store_i && normal_awvalid && M_AXI_AWREADY));
    wire input_request_accepted = !effective_from_split_second &&
                                  effective_request_accepted;
    wire split_second_accepted = effective_from_split_second &&
                                 effective_request_accepted;

    // MEM请求出现时先写入输入FIFO；若FIFO为空且本拍已被AXI接受，则同拍弹出，
    // 保持直通语义，同时避免FIFO写CE经过AXI ready/IFU/BRU长组合路径。
    wire should_push_input_fifo = normal_req_mem && !int_assert_i && input_fifo_wr_allow;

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
    localparam FIFO_DEPTH = 2;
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

    // 读/写响应跟踪同样保持显式2-entry寄存器，避免LUTRAM。
    reg [2:0] read_fifo0_load_type;
    reg [2:0] read_fifo1_load_type;
    reg [4:0] read_fifo0_rd_addr;
    reg [4:0] read_fifo1_rd_addr;
    reg [BUS_BYTE_IDX_WIDTH-1:0] read_fifo0_mem_addr_index;
    reg [BUS_BYTE_IDX_WIDTH-1:0] read_fifo1_mem_addr_index;
    reg [`COMMIT_ID_WIDTH-1:0] read_fifo0_commit_id;
    reg [`COMMIT_ID_WIDTH-1:0] read_fifo1_commit_id;
    reg read_fifo0_cacheable;
    reg read_fifo1_cacheable;
    reg [LSU_HOT_CACHE_IDX_WIDTH-1:0] read_fifo0_cache_idx;
    reg [LSU_HOT_CACHE_IDX_WIDTH-1:0] read_fifo1_cache_idx;
    reg [LSU_HOT_CACHE_TAG_WIDTH-1:0] read_fifo0_cache_tag;
    reg [LSU_HOT_CACHE_TAG_WIDTH-1:0] read_fifo1_cache_tag;
`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    reg read_fifo0_split_first;
    reg read_fifo1_split_first;
    reg read_fifo0_split_second;
    reg read_fifo1_split_second;
    reg [BUS_BYTE_IDX_WIDTH-1:0] read_fifo0_split_index;
    reg [BUS_BYTE_IDX_WIDTH-1:0] read_fifo1_split_index;
`endif

    reg [C_M_AXI_DATA_WIDTH-1:0] write_fifo0_data;
    reg [C_M_AXI_DATA_WIDTH-1:0] write_fifo1_data;
    reg [C_M_AXI_DATA_WIDTH/8-1:0] write_fifo0_strb;
    reg [C_M_AXI_DATA_WIDTH/8-1:0] write_fifo1_strb;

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
	    localparam int WRITE_RESP_DEPTH = 4;
	    localparam int WRITE_RESP_CNT_WIDTH = $clog2(WRITE_RESP_DEPTH + 1);
	    reg [WRITE_RESP_CNT_WIDTH-1:0] write_resp_count;
	    wire write_resp_pending = |write_resp_count;
	    wire write_resp_full =
	        (write_resp_count == WRITE_RESP_DEPTH[WRITE_RESP_CNT_WIDTH-1:0]);
	    wire write_addr_fire;
	    wire write_resp_fire;
	    wire write_addr_allow;
	    wire read_after_write_clear;
    wire atomic_stall;
    wire atomic_busy;
    reg [LSU_HOT_CACHE_DEPTH-1:0] lsu_hot_cache_valid;
    reg [BUS_BYTES-1:0] lsu_hot_cache_byte_valid [0:LSU_HOT_CACHE_DEPTH-1];
    reg [LSU_HOT_CACHE_TAG_WIDTH-1:0] lsu_hot_cache_tag
        [0:LSU_HOT_CACHE_DEPTH-1];
    reg [C_M_AXI_DATA_WIDTH-1:0] lsu_hot_cache_data
        [0:LSU_HOT_CACHE_DEPTH-1];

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

`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    wire effective_load_half =
        (effective_load_type_i == LOAD_TYPE_LH) ||
        (effective_load_type_i == LOAD_TYPE_LHU);
    wire effective_load_word =
        effective_load_type_i == LOAD_TYPE_LW;
    wire effective_store_half = effective_store_size_i == MEM_SIZE_HALF;
    wire effective_store_word = effective_store_size_i == MEM_SIZE_WORD;
    wire effective_access_half =
        is_load_op ? effective_load_half : effective_store_half;
    wire effective_access_word =
        is_load_op ? effective_load_word : effective_store_word;
    wire [3:0] effective_access_bytes =
        effective_access_word ? 4'd4 :
        effective_access_half ? 4'd2 :
        4'd1;
    wire [BUS_BYTE_IDX_WIDTH:0] split_end_byte =
        {1'b0, mem_addr_index} + effective_access_bytes[BUS_BYTE_IDX_WIDTH:0];
    wire split_rv32_supported = `IS_RV32;
    wire split_cross = split_end_byte > BUS_BYTES_U;

    wire split_req = !effective_from_split_second && split_rv32_supported &&
                     valid_op && (is_load_op || is_store_op) &&
                     split_cross;
    wire split_first_accepted = split_req && effective_request_accepted;
    wire [C_M_AXI_ADDR_WIDTH-BUS_BYTE_IDX_WIDTH-1:0] split_next_addr_hi =
        effective_mem_addr_i[C_M_AXI_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH] + 1'b1;
    wire [C_M_AXI_ADDR_WIDTH-1:0] split_next_addr =
        {split_next_addr_hi, {BUS_BYTE_IDX_WIDTH{1'b0}}};
    wire [31:0] split_store_word = effective_mem_wdata_i[31:0];
    logic [31:0] split_store_second_data32;
    logic [C_M_AXI_DATA_WIDTH/8-1:0] split_first_wstrb_full;
    logic [C_M_AXI_DATA_WIDTH/8-1:0] split_second_wstrb_full;

    always_comb begin
        split_store_second_data32 = 32'b0;
        split_first_wstrb_full = {(C_M_AXI_DATA_WIDTH/8){1'b0}};
        split_second_wstrb_full = {(C_M_AXI_DATA_WIDTH/8){1'b0}};
        for (int store_byte_i = 0; store_byte_i < 4; store_byte_i++) begin
            if (store_byte_i < effective_access_bytes) begin
                if ((mem_addr_index + store_byte_i) < BUS_BYTES) begin
                    split_first_wstrb_full[mem_addr_index + store_byte_i] = 1'b1;
                end else begin
                    split_second_wstrb_full[mem_addr_index + store_byte_i - BUS_BYTES] = 1'b1;
                    split_store_second_data32[(mem_addr_index + store_byte_i - BUS_BYTES) * 8+:8] =
                        split_store_word[store_byte_i * 8+:8];
                end
            end
        end
    end

    wire [`REG_DATA_WIDTH-1:0] split_store_first_data = split_store_word;
    wire [`REG_DATA_WIDTH-1:0] split_store_second_data = split_store_second_data32;
    wire [C_M_AXI_DATA_WIDTH-1:0] normal_store_data_bus =
        align_store_bus(effective_mem_wdata_i, mem_addr_index);
    wire [C_M_AXI_DATA_WIDTH-1:0] effective_mem_wdata_bus =
        split_req && is_store_op ? align_store_bus(split_store_first_data, mem_addr_index) :
        normal_store_data_bus;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] effective_mem_wmask_bus =
        split_req && is_store_op ? split_first_wstrb_full :
        effective_mem_wmask_i;

    wire read_issue_split_first = split_req && is_load_op;
    wire read_issue_split_second = effective_from_split_second && is_load_op;
    wire [BUS_BYTE_IDX_WIDTH-1:0] read_issue_split_index =
        effective_from_split_second ? split_second_orig_index : mem_addr_index;
    wire split_pending_busy = split_second_valid || split_read_hold_valid;
`else
    wire split_req = 1'b0;
    wire [C_M_AXI_DATA_WIDTH-1:0] effective_mem_wdata_bus =
        align_store_bus(effective_mem_wdata_i, mem_addr_index);
    wire [C_M_AXI_DATA_WIDTH/8-1:0] effective_mem_wmask_bus = effective_mem_wmask_i;
    wire [`REG_DATA_WIDTH-1:0] split_store_second_data = {`REG_DATA_WIDTH{1'b0}};
    wire [C_M_AXI_DATA_WIDTH/8-1:0] split_second_wstrb_full =
        {(C_M_AXI_DATA_WIDTH/8){1'b0}};
    wire [C_M_AXI_ADDR_WIDTH-1:0] split_next_addr = {C_M_AXI_ADDR_WIDTH{1'b0}};
    wire read_issue_split_first = 1'b0;
    wire read_issue_split_second = 1'b0;
	    wire [BUS_BYTE_IDX_WIDTH-1:0] read_issue_split_index = {BUS_BYTE_IDX_WIDTH{1'b0}};
	    wire split_pending_busy = 1'b0;
	`endif

		    // 生成请求有效信号
		    assign read_req_valid      = valid_op && is_load_op;
		    assign write_req_valid     = valid_op && is_store_op;
		    assign write_addr_allow    = !write_fifo_full && !write_resp_full;
		    assign read_after_write_clear = !write_resp_pending && write_fifo_empty;

    wire lsu_hot_cache_req_cacheable =
        (effective_mem_addr_i >= LSU_HOT_CACHE_DTCM_BASE) &&
        (effective_mem_addr_i < LSU_HOT_CACHE_DTCM_END);
    wire [C_M_AXI_ADDR_WIDTH-BUS_BYTE_IDX_WIDTH-1:0] lsu_hot_cache_beat_addr =
        effective_mem_addr_i[C_M_AXI_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH];
    wire [LSU_HOT_CACHE_IDX_WIDTH-1:0] lsu_hot_cache_req_idx =
        lsu_hot_cache_beat_addr[LSU_HOT_CACHE_IDX_WIDTH-1:0];
    wire [LSU_HOT_CACHE_TAG_WIDTH-1:0] lsu_hot_cache_req_tag =
        lsu_hot_cache_beat_addr[
            C_M_AXI_ADDR_WIDTH-BUS_BYTE_IDX_WIDTH-1:LSU_HOT_CACHE_IDX_WIDTH];
    wire lsu_hot_cache_load_half =
        (effective_load_type_i == LOAD_TYPE_LH) ||
        (effective_load_type_i == LOAD_TYPE_LHU);
    wire lsu_hot_cache_load_word =
        (effective_load_type_i == LOAD_TYPE_LW) ||
        (effective_load_type_i == LOAD_TYPE_LWU);
    wire lsu_hot_cache_load_dword =
        effective_load_type_i == LOAD_TYPE_LD;
    wire [3:0] lsu_hot_cache_load_bytes =
        (`IS_RV64 && lsu_hot_cache_load_dword) ? 4'd8 :
        lsu_hot_cache_load_word ? 4'd4 :
        lsu_hot_cache_load_half ? 4'd2 :
        4'd1;

    logic [BUS_BYTES-1:0] lsu_hot_cache_load_mask;
    integer lsu_hot_cache_mask_i;
    always_comb begin
        lsu_hot_cache_load_mask = {BUS_BYTES{1'b0}};
        for (lsu_hot_cache_mask_i = 0;
             lsu_hot_cache_mask_i < BUS_BYTES;
             lsu_hot_cache_mask_i = lsu_hot_cache_mask_i + 1) begin
            if ((lsu_hot_cache_mask_i >= mem_addr_index) &&
                (lsu_hot_cache_mask_i <
                 (mem_addr_index + lsu_hot_cache_load_bytes))) begin
                lsu_hot_cache_load_mask[lsu_hot_cache_mask_i] = 1'b1;
            end
        end
    end

    wire [C_M_AXI_DATA_WIDTH-1:0] lsu_hot_cache_line_data =
        lsu_hot_cache_data[lsu_hot_cache_req_idx];
    wire lsu_hot_cache_line_match =
        lsu_hot_cache_valid[lsu_hot_cache_req_idx] &&
        (lsu_hot_cache_tag[lsu_hot_cache_req_idx] == lsu_hot_cache_req_tag) &&
        ((lsu_hot_cache_byte_valid[lsu_hot_cache_req_idx] &
          lsu_hot_cache_load_mask) == lsu_hot_cache_load_mask);
    wire lsu_hot_cache_write_safe =
        read_after_write_clear || lsu_hot_cache_line_match;
    assign lsu_hot_cache_hit =
        read_req_valid &&
        lsu_hot_cache_req_cacheable &&
        !effective_from_split_second &&
        !split_req &&
        lsu_hot_cache_write_safe &&
        read_fifo_empty &&
        !M_AXI_RVALID &&
        lsu_hot_cache_line_match;
    assign lsu_hot_cache_hit_accept = lsu_hot_cache_hit;

		    // 访存阻塞信号 - 简化为32位指令处理
	    assign mem_stall_o = (normal_req_mem && !int_assert_i && input_fifo_full) ||
                          atomic_stall;
	    assign mem_busy_o = write_req_valid || !write_fifo_empty ||
	                         write_resp_pending || atomic_busy ||
	                         split_req || split_pending_busy;

    // 读请求FIFO操作
    wire read_fifo_wr_en;
    wire read_fifo_rd_en;

    // 写请求FIFO操作
    wire write_fifo_wr_en;
    wire write_fifo_rd_en;

    // 读控制信号逻辑
    assign axi_rready = 1'b1;  // 始终保持读数据通道ready

	    // 读FIFO写入使能 - 当地址握手成功但数据未同时到达时，添加保护机制
`ifdef ALKAID_ENABLE_A
	    wire normal_read_response = M_AXI_RVALID & normal_rready;
`else
	    wire normal_read_response = M_AXI_RVALID;
`endif
	    wire queued_read_response = normal_read_response & read_fifo_rd_allow;
    assign read_fifo_wr_en = (normal_arvalid & M_AXI_ARREADY) &
                             (~(M_AXI_RVALID | read_fifo_full) | read_fifo_rd_allow) &
                             read_fifo_wr_allow;

    // 读FIFO读取使能 - 当等待数据且数据到达时，添加保护机制
    assign read_fifo_rd_en = queued_read_response;

    // 写FIFO写入使能 - 当地址握手成功但数据握手失败时，添加保护机制
	    assign write_fifo_wr_en = write_addr_fire & ~M_AXI_WREADY & write_fifo_wr_allow;

    // 写FIFO读取使能 - 当FIFO非空且数据握手成功时，添加保护机制
    assign write_fifo_rd_en = write_fifo_rd_allow & normal_wvalid & M_AXI_WREADY;

    // FIFO操作码生成，使用位拼接整理
    assign read_fifo_op = {read_fifo_wr_en, read_fifo_rd_en};
	    assign write_fifo_op = {write_fifo_wr_en, write_fifo_rd_en};
	    assign write_addr_fire = normal_awvalid && M_AXI_AWREADY;
	    assign write_resp_fire = M_AXI_BVALID && normal_bready;

    // 寄存器写回逻辑 - 修改ldl判断条件
    wire reg_write_valid_set;
    wire reg_write_valid_nxt;

`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    wire curr_split_first =
        read_fifo_rd_ptr ? read_fifo1_split_first : read_fifo0_split_first;
    wire curr_split_second =
        read_fifo_rd_ptr ? read_fifo1_split_second : read_fifo0_split_second;
    wire [BUS_BYTE_IDX_WIDTH-1:0] curr_split_index =
        read_fifo_rd_ptr ? read_fifo1_split_index : read_fifo0_split_index;
`else
    wire curr_split_first = 1'b0;
    wire curr_split_second = 1'b0;
    wire [BUS_BYTE_IDX_WIDTH-1:0] curr_split_index = {BUS_BYTE_IDX_WIDTH{1'b0}};
    wire split_read_hold_valid = 1'b0;
`endif

	    assign reg_write_valid_set =
	        (normal_read_response && !curr_split_first) ||
	        lsu_hot_cache_hit_accept;
    assign reg_write_valid_nxt = reg_write_valid_set;

    // 直接从AXI读取数据
    assign axi_read_data       = M_AXI_RDATA;

    // 从FIFO中获取当前处理的请求信息 - 使用effective信号
    wire [BUS_BYTE_IDX_WIDTH-1:0] curr_mem_addr_index =
        read_fifo_rd_ptr ? read_fifo1_mem_addr_index : read_fifo0_mem_addr_index;
    wire [2:0] curr_load_type =
        read_fifo_rd_ptr ? read_fifo1_load_type : read_fifo0_load_type;
    wire [`REG_ADDR_WIDTH-1:0] curr_rd_addr =
        read_fifo_rd_ptr ? read_fifo1_rd_addr : read_fifo0_rd_addr;
    wire [`COMMIT_ID_WIDTH-1:0] curr_commit_id =
        read_fifo_rd_ptr ? read_fifo1_commit_id : read_fifo0_commit_id;
    wire curr_read_cacheable =
        read_fifo_rd_ptr ? read_fifo1_cacheable : read_fifo0_cacheable;
    wire [LSU_HOT_CACHE_IDX_WIDTH-1:0] curr_cache_idx =
        read_fifo_rd_ptr ? read_fifo1_cache_idx : read_fifo0_cache_idx;
    wire [LSU_HOT_CACHE_TAG_WIDTH-1:0] curr_cache_tag =
        read_fifo_rd_ptr ? read_fifo1_cache_tag : read_fifo0_cache_tag;

    logic [C_M_AXI_DATA_WIDTH-1:0] shifted_read_data;
    generate
        if (BUS_BYTES == 8) begin : gen_bus64_read_align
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
                    default: shifted_read_data = {C_M_AXI_DATA_WIDTH{1'b0}};
                endcase
            end
        end else begin : gen_bus32_read_align
            always_comb begin
                unique case (curr_mem_addr_index)
                    2'd0: shifted_read_data = axi_read_data;
                    2'd1: shifted_read_data = axi_read_data >> 5'd8;
                    2'd2: shifted_read_data = axi_read_data >> 5'd16;
                    2'd3: shifted_read_data = axi_read_data >> 5'd24;
                    default: shifted_read_data = {C_M_AXI_DATA_WIDTH{1'b0}};
                endcase
            end
        end
    endgenerate

    logic [C_M_AXI_DATA_WIDTH-1:0] lsu_hot_cache_shifted_data;
    generate
        if (BUS_BYTES == 8) begin : gen_hot_cache_bus64_read_align
            always_comb begin
                unique case (mem_addr_index)
                    3'd0: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data;
                    3'd1: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 6'd8;
                    3'd2: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 6'd16;
                    3'd3: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 6'd24;
                    3'd4: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 6'd32;
                    3'd5: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 6'd40;
                    3'd6: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 6'd48;
                    3'd7: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 6'd56;
                    default: lsu_hot_cache_shifted_data = {C_M_AXI_DATA_WIDTH{1'b0}};
                endcase
            end
        end else begin : gen_hot_cache_bus32_read_align
            always_comb begin
                unique case (mem_addr_index)
                    2'd0: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data;
                    2'd1: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 5'd8;
                    2'd2: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 5'd16;
                    2'd3: lsu_hot_cache_shifted_data = lsu_hot_cache_line_data >> 5'd24;
                    default: lsu_hot_cache_shifted_data = {C_M_AXI_DATA_WIDTH{1'b0}};
                endcase
            end
        end
    endgenerate

    wire [`REG_DATA_WIDTH-1:0] lsu_hot_cache_lb_data =
        {{(`REG_DATA_WIDTH-8){lsu_hot_cache_shifted_data[7]}},
         lsu_hot_cache_shifted_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] lsu_hot_cache_lbu_data =
        {{(`REG_DATA_WIDTH-8){1'b0}}, lsu_hot_cache_shifted_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] lsu_hot_cache_lh_data =
        {{(`REG_DATA_WIDTH-16){lsu_hot_cache_shifted_data[15]}},
         lsu_hot_cache_shifted_data[15:0]};
    wire [`REG_DATA_WIDTH-1:0] lsu_hot_cache_lhu_data =
        {{(`REG_DATA_WIDTH-16){1'b0}}, lsu_hot_cache_shifted_data[15:0]};
    wire signed [31:0] lsu_hot_cache_lw_data32 =
        lsu_hot_cache_shifted_data[31:0];
    wire [`REG_DATA_WIDTH-1:0] lsu_hot_cache_lw_data =
        $signed(lsu_hot_cache_lw_data32);
    wire [`REG_DATA_WIDTH-1:0] lsu_hot_cache_lwu_data =
        lsu_hot_cache_shifted_data[31:0];
    wire [`REG_DATA_WIDTH-1:0] lsu_hot_cache_ld_data =
        lsu_hot_cache_shifted_data[`REG_DATA_WIDTH-1:0];
    wire [`REG_DATA_WIDTH-1:0] lsu_hot_cache_reg_wdata =
        (effective_load_type_i == LOAD_TYPE_LB) ? lsu_hot_cache_lb_data :
        (effective_load_type_i == LOAD_TYPE_LH) ? lsu_hot_cache_lh_data :
        (effective_load_type_i == LOAD_TYPE_LW) ? lsu_hot_cache_lw_data :
        (effective_load_type_i == LOAD_TYPE_LBU) ? lsu_hot_cache_lbu_data :
        (effective_load_type_i == LOAD_TYPE_LHU) ? lsu_hot_cache_lhu_data :
        (effective_load_type_i == LOAD_TYPE_LWU) ?
            (`IS_RV64 ? lsu_hot_cache_lwu_data : `ZeroWord) :
        (effective_load_type_i == LOAD_TYPE_LD) ?
            (`IS_RV64 ? lsu_hot_cache_ld_data : `ZeroWord) :
        `ZeroWord;

    wire [`REG_DATA_WIDTH-1:0] lb_data  = {{(`REG_DATA_WIDTH-8){shifted_read_data[7]}}, shifted_read_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] lbu_data = {{(`REG_DATA_WIDTH-8){1'b0}}, shifted_read_data[7:0]};
    wire [`REG_DATA_WIDTH-1:0] lh_data  = {{(`REG_DATA_WIDTH-16){shifted_read_data[15]}}, shifted_read_data[15:0]};
    wire [`REG_DATA_WIDTH-1:0] lhu_data = {{(`REG_DATA_WIDTH-16){1'b0}}, shifted_read_data[15:0]};
    wire signed [31:0] lw_data32 = shifted_read_data[31:0];
    wire [`REG_DATA_WIDTH-1:0] lw_data  = $signed(lw_data32);
    wire [`REG_DATA_WIDTH-1:0] lwu_data = shifted_read_data[31:0];
    wire [`REG_DATA_WIDTH-1:0] ld_data  = shifted_read_data[`REG_DATA_WIDTH-1:0];

`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    wire curr_load_half =
        (curr_load_type == LOAD_TYPE_LH) ||
        (curr_load_type == LOAD_TYPE_LHU);
    wire curr_load_word = curr_load_type == LOAD_TYPE_LW;
    wire [3:0] curr_load_bytes =
        curr_load_word ? 4'd4 :
        curr_load_half ? 4'd2 :
        4'd1;

    logic [31:0] split_load_result32;
    always_comb begin
        split_load_result32 = 32'b0;
        for (int load_byte_i = 0; load_byte_i < 4; load_byte_i++) begin
            if (load_byte_i < curr_load_bytes) begin
                if ((split_read_hold_index + load_byte_i) < BUS_BYTES) begin
                    split_load_result32[load_byte_i * 8+:8] =
                        split_read_hold_data[(split_read_hold_index + load_byte_i) * 8+:8];
                end else begin
                    split_load_result32[load_byte_i * 8+:8] =
                        M_AXI_RDATA[(split_read_hold_index + load_byte_i - BUS_BYTES) * 8+:8];
                end
            end
        end
    end

    wire [15:0] split_half_result16 = split_load_result32[15:0];
    wire [`REG_DATA_WIDTH-1:0] split_lh_result =
        {{(`REG_DATA_WIDTH-16){split_half_result16[15]}}, split_half_result16};
    wire [`REG_DATA_WIDTH-1:0] split_lhu_result =
        {{(`REG_DATA_WIDTH-16){1'b0}}, split_half_result16};
    wire signed [31:0] split_lw_signed = split_load_result32;
    wire [`REG_DATA_WIDTH-1:0] split_lw_result = $signed(split_lw_signed);
    wire [`REG_DATA_WIDTH-1:0] split_load_result =
        (curr_load_type == LOAD_TYPE_LH) ? split_lh_result :
        (curr_load_type == LOAD_TYPE_LHU) ? split_lhu_result :
        split_lw_result;
`else
    wire [`REG_DATA_WIDTH-1:0] split_load_result = {`REG_DATA_WIDTH{1'b0}};
`endif

    logic [`REG_DATA_WIDTH-1:0] current_reg_wdata;
	    always_comb begin
	        if (curr_split_second) begin
	            current_reg_wdata = split_load_result;
        end else begin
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
	    end

	    // 从FIFO获取或直接使用的写数据 - 使用effective信号
		    wire [C_M_AXI_DATA_WIDTH-1:0] write_fifo_data_rd =
        write_fifo_rd_ptr ? write_fifo1_data : write_fifo0_data;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] write_fifo_strb_rd =
        write_fifo_rd_ptr ? write_fifo1_strb : write_fifo0_strb;
    wire [C_M_AXI_DATA_WIDTH-1:0] mem_wdata_out =
        !write_fifo_empty ? write_fifo_data_rd : effective_mem_wdata_bus;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] mem_wmask_out =
        !write_fifo_empty ? write_fifo_strb_rd : effective_mem_wmask_bus;

    always_ff @(posedge clk) begin
        if (input_fifo_wr_en) begin
            if (input_fifo_wr_ptr) begin
                input_fifo1_load_type <= mem_load_type_i;
                input_fifo1_store_size <= mem_store_size_i;
                input_fifo1_is_store  <= mem_op_store_i;
                input_fifo1_rd_addr   <= rd_addr_i;
                input_fifo1_mem_addr  <= mem_addr_i;
                input_fifo1_mem_wdata <= mem_wdata_i;
                input_fifo1_mem_wmask <= mem_wmask_i;
                input_fifo1_commit_id <= commit_id_i;
            end else begin
                input_fifo0_load_type <= mem_load_type_i;
                input_fifo0_store_size <= mem_store_size_i;
                input_fifo0_is_store  <= mem_op_store_i;
                input_fifo0_rd_addr   <= rd_addr_i;
                input_fifo0_mem_addr  <= mem_addr_i;
                input_fifo0_mem_wdata <= mem_wdata_i;
                input_fifo0_mem_wmask <= mem_wmask_i;
                input_fifo0_commit_id <= commit_id_i;
            end
        end
    end

    // 输入请求FIFO更新逻辑 - 简化为普通32位指令处理
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            input_fifo_wr_ptr <= {INPUT_FIFO_PTR_WIDTH{1'b0}};
            input_fifo_rd_ptr <= {INPUT_FIFO_PTR_WIDTH{1'b0}};
            input_fifo_count  <= {INPUT_FIFO_CNT_WIDTH{1'b0}};
            input_fifo_empty  <= 1'b1;
            input_fifo_full   <= 1'b0;
        end else begin
            case (input_fifo_op)
                2'b10: begin  // 只推入
                    if (input_fifo_wr_allow) begin
                        // 所有指令，推入一个请求
                        input_fifo_wr_ptr <= input_fifo_wr_ptr + 1'b1;
                        input_fifo_count <= input_fifo_count + 1'b1;
                        input_fifo_empty <= 1'b0;
                        input_fifo_full <=
                            (input_fifo_count == INPUT_FIFO_COUNT_PRE_FULL);
                    end
                end
                2'b01: begin  // 只弹出
                    if (input_fifo_rd_allow) begin
                        input_fifo_rd_ptr <= input_fifo_rd_ptr + 1'b1;
                        input_fifo_count  <= input_fifo_count - 1'b1;
                        input_fifo_empty <=
                            (input_fifo_count == INPUT_FIFO_COUNT_ONE);
                        input_fifo_full <= 1'b0;
                    end
                end
                2'b11: begin  // 同时推入弹出
                    // 单推入单弹出
                    input_fifo_wr_ptr <= input_fifo_wr_ptr + 1'b1;
                    input_fifo_rd_ptr <= input_fifo_rd_ptr + 1'b1;
                    // 计数器不变
                end
                default: begin
                    // 保持当前状态
                end
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (read_fifo_wr_en) begin
            if (read_fifo_wr_ptr) begin
	                read_fifo1_load_type      <= effective_load_type_i;
	                read_fifo1_rd_addr        <= effective_rd_addr_i;
	                read_fifo1_mem_addr_index <= mem_addr_index;
	                read_fifo1_commit_id      <= effective_commit_id_i;
	                read_fifo1_cacheable      <= lsu_hot_cache_req_cacheable &&
	                                             !split_req &&
	                                             !effective_from_split_second;
	                read_fifo1_cache_idx      <= lsu_hot_cache_req_idx;
	                read_fifo1_cache_tag      <= lsu_hot_cache_req_tag;
`ifdef ALKAID_ENABLE_MISALIGNED_DATA
                read_fifo1_split_first    <= read_issue_split_first;
                read_fifo1_split_second   <= read_issue_split_second;
                read_fifo1_split_index    <= read_issue_split_index;
`endif
            end else begin
	                read_fifo0_load_type      <= effective_load_type_i;
	                read_fifo0_rd_addr        <= effective_rd_addr_i;
	                read_fifo0_mem_addr_index <= mem_addr_index;
	                read_fifo0_commit_id      <= effective_commit_id_i;
	                read_fifo0_cacheable      <= lsu_hot_cache_req_cacheable &&
	                                             !split_req &&
	                                             !effective_from_split_second;
	                read_fifo0_cache_idx      <= lsu_hot_cache_req_idx;
	                read_fifo0_cache_tag      <= lsu_hot_cache_req_tag;
`ifdef ALKAID_ENABLE_MISALIGNED_DATA
                read_fifo0_split_first    <= read_issue_split_first;
                read_fifo0_split_second   <= read_issue_split_second;
                read_fifo0_split_index    <= read_issue_split_index;
`endif
            end
        end
    end

	    // 合并读请求类型FIFO - 更新64位支持
	    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            read_fifo_wr_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            read_fifo_rd_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            read_fifo_count  <= {FIFO_CNT_WIDTH{1'b0}};
        end else begin
            case (read_fifo_op)
                2'b10: begin  // 只推入
                    if (read_fifo_wr_allow) begin
                        read_fifo_wr_ptr <= read_fifo_wr_ptr + 1'b1;
                        read_fifo_count <= read_fifo_count + 1'b1;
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
                end
                default: begin
                    // 保持当前状态
                end
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (write_fifo_wr_en) begin
            if (write_fifo_wr_ptr) begin
                write_fifo1_data <= effective_mem_wdata_bus;
                write_fifo1_strb <= effective_mem_wmask_bus;
            end else begin
                write_fifo0_data <= effective_mem_wdata_bus;
                write_fifo0_strb <= effective_mem_wmask_bus;
            end
        end
    end

	    // 合并写数据通道FIFO
	    always_ff @(posedge clk or negedge rst_n) begin
	        if (!rst_n) begin
	            write_fifo_wr_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            write_fifo_rd_ptr <= {FIFO_PTR_WIDTH{1'b0}};
            write_fifo_count  <= {FIFO_CNT_WIDTH{1'b0}};
        end else begin
            case (write_fifo_op)
                2'b10: begin  // 只推入
                    if (write_fifo_wr_allow) begin
                        write_fifo_wr_ptr <= write_fifo_wr_ptr + 1'b1;
                        write_fifo_count <= write_fifo_count + 1'b1;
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

`ifdef ALKAID_ENABLE_MISALIGNED_DATA
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            split_second_valid <= 1'b0;
        end else if (split_second_accepted) begin
            split_second_valid <= 1'b0;
        end else if (split_first_accepted) begin
            split_second_valid <= 1'b1;
            split_second_is_store <= is_store_op;
            split_second_load_type <= effective_load_type_i;
            split_second_store_size <= effective_store_size_i;
            split_second_rd_addr <= effective_rd_addr_i;
            split_second_mem_addr <= split_next_addr;
            split_second_mem_wdata <= split_store_second_data;
            split_second_mem_wmask <= split_second_wstrb_full;
            split_second_commit_id <= effective_commit_id_i;
            split_second_orig_index <= mem_addr_index;
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            split_read_hold_valid <= 1'b0;
        end else if (queued_read_response && curr_split_first) begin
            split_read_hold_valid <= 1'b1;
            split_read_hold_data <= M_AXI_RDATA;
            split_read_hold_index <= curr_split_index;
        end else if (queued_read_response && curr_split_second) begin
            split_read_hold_valid <= 1'b0;
        end
    end
`endif

    integer lsu_hot_cache_i;
    integer lsu_hot_cache_byte_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lsu_hot_cache_valid <= {LSU_HOT_CACHE_DEPTH{1'b0}};
            for (lsu_hot_cache_i = 0;
                 lsu_hot_cache_i < LSU_HOT_CACHE_DEPTH;
                 lsu_hot_cache_i = lsu_hot_cache_i + 1) begin
                lsu_hot_cache_byte_valid[lsu_hot_cache_i] <= {BUS_BYTES{1'b0}};
            end
        end else begin
            if (queued_read_response && curr_read_cacheable &&
                !curr_split_first && !curr_split_second) begin
                lsu_hot_cache_valid[curr_cache_idx] <= 1'b1;
                lsu_hot_cache_byte_valid[curr_cache_idx] <= {BUS_BYTES{1'b1}};
                lsu_hot_cache_tag[curr_cache_idx] <= curr_cache_tag;
                lsu_hot_cache_data[curr_cache_idx] <= M_AXI_RDATA;
            end

            if (write_addr_fire && lsu_hot_cache_req_cacheable) begin
                lsu_hot_cache_valid[lsu_hot_cache_req_idx] <= 1'b1;
                lsu_hot_cache_tag[lsu_hot_cache_req_idx] <= lsu_hot_cache_req_tag;

                if (lsu_hot_cache_valid[lsu_hot_cache_req_idx] &&
                    (lsu_hot_cache_tag[lsu_hot_cache_req_idx] ==
                     lsu_hot_cache_req_tag)) begin
                    for (lsu_hot_cache_byte_i = 0;
                         lsu_hot_cache_byte_i < BUS_BYTES;
                         lsu_hot_cache_byte_i = lsu_hot_cache_byte_i + 1) begin
                        if (effective_mem_wmask_bus[lsu_hot_cache_byte_i]) begin
                            lsu_hot_cache_data[lsu_hot_cache_req_idx]
                                [lsu_hot_cache_byte_i*8+:8] <=
                                effective_mem_wdata_bus[lsu_hot_cache_byte_i*8+:8];
                            lsu_hot_cache_byte_valid[lsu_hot_cache_req_idx]
                                [lsu_hot_cache_byte_i] <= 1'b1;
                        end
                    end
                end else begin
                    lsu_hot_cache_byte_valid[lsu_hot_cache_req_idx] <=
                        effective_mem_wmask_bus;
                    for (lsu_hot_cache_byte_i = 0;
                         lsu_hot_cache_byte_i < BUS_BYTES;
                         lsu_hot_cache_byte_i = lsu_hot_cache_byte_i + 1) begin
                        if (effective_mem_wmask_bus[lsu_hot_cache_byte_i]) begin
                            lsu_hot_cache_data[lsu_hot_cache_req_idx]
                                [lsu_hot_cache_byte_i*8+:8] <=
                                effective_mem_wdata_bus[lsu_hot_cache_byte_i*8+:8];
                        end
                    end
                end
            end
        end
    end

`ifdef ALKAID_ENABLE_A
	    localparam logic [2:0] AMO_IDLE = 3'd0;
	    localparam logic [2:0] AMO_AR   = 3'd1;
	    localparam logic [2:0] AMO_R    = 3'd2;
    localparam logic [2:0] AMO_AW   = 3'd3;
    localparam logic [2:0] AMO_B    = 3'd4;
    localparam logic [2:0] AMO_DONE = 3'd5;

    reg [2:0] amo_state;
    reg [`AMO_OP_WIDTH-1:0] amo_op;
    reg       amo_reg_we;
    reg       amo_aw_done;
    reg       amo_w_done;
    reg [C_M_AXI_ADDR_WIDTH-1:0] amo_addr;
    reg [`REG_DATA_WIDTH-1:0]    amo_rs2_data;
    reg [`REG_DATA_WIDTH-1:0]    amo_store_data;
    reg [`REG_DATA_WIDTH-1:0]    amo_result_data;
    reg [C_M_AXI_DATA_WIDTH/8-1:0] amo_wmask;
    reg [`REG_ADDR_WIDTH-1:0]    amo_rd_addr;
    reg [`COMMIT_ID_WIDTH-1:0]   amo_commit_id;
    reg                          reservation_valid;
    reg [C_M_AXI_ADDR_WIDTH-1:0] reservation_addr;

	    wire normal_path_idle =
	        input_fifo_empty && read_fifo_empty && write_fifo_empty &&
	        !write_resp_pending && !split_pending_busy;
    wire amo_idle_accept =
        atomic_req && !int_assert_i && normal_path_idle && (amo_state == AMO_IDLE);
    wire amo_sc_success =
        reservation_valid && (reservation_addr == mem_addr_i);
    wire amo_req_sc = mem_amo_op_i == `AMO_OP_SC;
    wire amo_has_read_phase = mem_amo_op_i == `AMO_OP_LR || !amo_req_sc;
    wire amo_read_fire = (amo_state == AMO_AR) && M_AXI_ARREADY;
    wire amo_resp_fire = (amo_state == AMO_R) && M_AXI_RVALID;
    wire amo_aw_fire = (amo_state == AMO_AW) && !amo_aw_done && M_AXI_AWREADY;
    wire amo_w_fire = (amo_state == AMO_AW) && !amo_w_done && M_AXI_WREADY;
    wire amo_b_fire = (amo_state == AMO_B) && M_AXI_BVALID;
    wire amo_bus_active = (amo_state != AMO_IDLE) && (amo_state != AMO_DONE);
    wire amo_d;
    wire amo_lr = amo_op == `AMO_OP_LR;

    assign atomic_busy = (amo_state != AMO_IDLE) || atomic_req;
    assign atomic_stall =
        (atomic_req && !int_assert_i && (amo_state == AMO_IDLE)) ||
        ((amo_state != AMO_IDLE) && (amo_state != AMO_DONE));

    generate
        if (`IS_RV64) begin : gen_amo_d_hold
            reg amo_d_q;
            assign amo_d = amo_d_q;

            always_ff @(posedge clk) begin
                if (amo_idle_accept) begin
                    amo_d_q <= mem_op_amo_d_i;
                end
            end
        end else begin : gen_no_amo_d_hold
            assign amo_d = 1'b0;
        end
    endgenerate

    wire [31:0] amo_old_w;
    generate
        if (`IS_RV64) begin : gen_rv64_amo_word_select
            assign amo_old_w = amo_addr[2] ? M_AXI_RDATA[63:32] : M_AXI_RDATA[31:0];
        end else begin : gen_rv32_amo_word_select
            assign amo_old_w = M_AXI_RDATA[31:0];
        end
    endgenerate

    wire [31:0] amo_rs2_w = amo_rs2_data[31:0];

    function automatic [31:0] amo_calc32;
        input [`AMO_OP_WIDTH-1:0] op_i;
        input [31:0] old_i;
        input [31:0] rs2_i;
        logic old_lt_u;
        logic old_lt_s;
        begin
            old_lt_u = old_i < rs2_i;
            old_lt_s = (old_i[31] ^ rs2_i[31]) ? old_i[31] : old_lt_u;
            unique case (op_i)
                `AMO_OP_SWAP: amo_calc32 = rs2_i;
                `AMO_OP_ADD:  amo_calc32 = old_i + rs2_i;
                `AMO_OP_XOR:  amo_calc32 = old_i ^ rs2_i;
                `AMO_OP_AND:  amo_calc32 = old_i & rs2_i;
                `AMO_OP_OR:   amo_calc32 = old_i | rs2_i;
                `AMO_OP_MIN:  amo_calc32 = old_lt_s ? old_i : rs2_i;
                `AMO_OP_MAX:  amo_calc32 = old_lt_s ? rs2_i : old_i;
                `AMO_OP_MINU: amo_calc32 = old_lt_u ? old_i : rs2_i;
                `AMO_OP_MAXU: amo_calc32 = old_lt_u ? rs2_i : old_i;
                default:      amo_calc32 = rs2_i;
            endcase
        end
    endfunction

    function automatic [`REG_DATA_WIDTH-1:0] amo_calc_xlen;
        input [`AMO_OP_WIDTH-1:0] op_i;
        input [`REG_DATA_WIDTH-1:0] old_i;
        input [`REG_DATA_WIDTH-1:0] rs2_i;
        logic old_lt_u;
        logic old_lt_s;
        begin
            old_lt_u = old_i < rs2_i;
            old_lt_s = (old_i[`REG_DATA_WIDTH-1] ^ rs2_i[`REG_DATA_WIDTH-1]) ?
                       old_i[`REG_DATA_WIDTH-1] : old_lt_u;
            unique case (op_i)
                `AMO_OP_SWAP: amo_calc_xlen = rs2_i;
                `AMO_OP_ADD:  amo_calc_xlen = old_i + rs2_i;
                `AMO_OP_XOR:  amo_calc_xlen = old_i ^ rs2_i;
                `AMO_OP_AND:  amo_calc_xlen = old_i & rs2_i;
                `AMO_OP_OR:   amo_calc_xlen = old_i | rs2_i;
                `AMO_OP_MIN:  amo_calc_xlen = old_lt_s ? old_i : rs2_i;
                `AMO_OP_MAX:  amo_calc_xlen = old_lt_s ? rs2_i : old_i;
                `AMO_OP_MINU: amo_calc_xlen = old_lt_u ? old_i : rs2_i;
                `AMO_OP_MAXU: amo_calc_xlen = old_lt_u ? rs2_i : old_i;
                default:      amo_calc_xlen = rs2_i;
            endcase
        end
    endfunction

    wire [31:0] amo_new_w = amo_calc32(amo_op, amo_old_w, amo_rs2_w);

    wire [`REG_DATA_WIDTH-1:0] amo_old_word_result;
    wire [`REG_DATA_WIDTH-1:0] amo_old_value;
    wire [`REG_DATA_WIDTH-1:0] amo_new_xlen;
    wire [`REG_DATA_WIDTH-1:0] amo_new_store_value;
    generate
        if (`IS_RV64) begin : gen_rv64_amo_values
            wire [63:0] amo_old_d = M_AXI_RDATA[63:0];
            assign amo_old_word_result = {{32{amo_old_w[31]}}, amo_old_w};
            assign amo_old_value = amo_d ? amo_old_d : amo_old_word_result;
            assign amo_new_xlen = amo_calc_xlen(amo_op, amo_old_d, amo_rs2_data);
            assign amo_new_store_value = amo_d ? amo_new_xlen : {2{amo_new_w}};
        end else begin : gen_rv32_amo_values
            assign amo_old_word_result = amo_old_w;
            assign amo_old_value = amo_old_word_result;
            assign amo_new_xlen = amo_new_w;
            assign amo_new_store_value = amo_new_w;
        end
    endgenerate

	    always_ff @(posedge clk) begin
	        if (amo_idle_accept) begin
            amo_op <= mem_amo_op_i;
            amo_reg_we <= (rd_addr_i != `ZeroReg);
            amo_addr <= mem_addr_i;
            amo_rs2_data <= mem_wdata_i;
            amo_store_data <= mem_wdata_i;
            amo_wmask <= mem_wmask_i;
            amo_rd_addr <= rd_addr_i;
            amo_commit_id <= commit_id_i;
            if (amo_req_sc) begin
                amo_result_data <= {{(`REG_DATA_WIDTH-1){1'b0}}, !amo_sc_success};
            end
        end else if (amo_resp_fire) begin
            amo_result_data <= amo_old_value;
            if (!amo_lr) begin
                amo_store_data <= amo_new_store_value;
            end
	        end
	    end

	    always_ff @(posedge clk) begin
	        if (amo_resp_fire && amo_lr) begin
	            reservation_addr <= amo_addr;
	        end
	    end

	    always_ff @(posedge clk or negedge rst_n) begin
	        if (!rst_n) begin
            amo_state <= AMO_IDLE;
            amo_aw_done <= 1'b0;
            amo_w_done <= 1'b0;
            reservation_valid <= 1'b0;
        end else if (int_assert_i && (amo_state == AMO_IDLE)) begin
            reservation_valid <= 1'b0;
        end else begin
            unique case (amo_state)
                AMO_IDLE: begin
                    amo_aw_done <= 1'b0;
                    amo_w_done <= 1'b0;
                    if (amo_idle_accept) begin
                        if (amo_req_sc) begin
                            reservation_valid <= 1'b0;
                            amo_state <= amo_sc_success ? AMO_AW : AMO_DONE;
                        end else begin
                            amo_state <= amo_has_read_phase ? AMO_AR : AMO_DONE;
                        end
                    end
                end
                AMO_AR: begin
                    if (amo_read_fire) begin
                        amo_state <= AMO_R;
                    end
                end
	                AMO_R: begin
	                    if (amo_resp_fire) begin
	                        if (amo_lr) begin
	                            reservation_valid <= 1'b1;
	                            amo_state <= AMO_DONE;
	                        end else begin
                            reservation_valid <= 1'b0;
                            amo_state <= AMO_AW;
                        end
                    end
                end
                AMO_AW: begin
                    if (amo_aw_fire) begin
                        amo_aw_done <= 1'b1;
                    end
                    if (amo_w_fire) begin
                        amo_w_done <= 1'b1;
                    end
                    if ((amo_aw_done || amo_aw_fire) && (amo_w_done || amo_w_fire)) begin
                        amo_state <= AMO_B;
                        amo_aw_done <= 1'b0;
                        amo_w_done <= 1'b0;
                    end
                end
                AMO_B: begin
                    if (amo_b_fire) begin
                        amo_state <= AMO_DONE;
                    end
                end
                AMO_DONE: begin
                    amo_state <= AMO_IDLE;
                end
                default: begin
                    amo_state <= AMO_IDLE;
                end
            endcase
        end
    end

	    // AXI接口信号赋值
    // 写控制信号逻辑
    assign axi_bready    = 1'b1;  // 始终准备接收写响应

	    // 写地址通道 - 使用effective信号，添加write_fifo_full阻塞
	    assign normal_awvalid = write_req_valid && write_addr_allow && !amo_bus_active;
	    assign normal_wvalid  = ((write_req_valid && write_addr_allow && M_AXI_AWREADY) ||
	                             !write_fifo_empty) && !amo_bus_active;
	    assign normal_arvalid = read_req_valid && !read_fifo_full &&
                                read_after_write_clear && !lsu_hot_cache_hit &&
                                !amo_bus_active;
    assign normal_bready = axi_bready && !amo_bus_active;
    assign normal_rready = axi_rready && !amo_bus_active;

    wire amo_arvalid = (amo_state == AMO_AR);
    wire amo_awvalid = (amo_state == AMO_AW) && !amo_aw_done;
    wire amo_wvalid = (amo_state == AMO_AW) && !amo_w_done;
    wire amo_bready = (amo_state == AMO_B);
    wire amo_rready = (amo_state == AMO_R);

	    assign M_AXI_AWADDR  = amo_bus_active ? amo_addr : effective_mem_addr_i;
	    assign M_AXI_AWPROT  = 3'h0;
	    assign M_AXI_AWVALID = amo_awvalid || normal_awvalid;

	    // 写数据通道
	    assign M_AXI_WDATA   = amo_bus_active ? amo_store_data : mem_wdata_out;
	    assign M_AXI_WSTRB   = amo_bus_active ? amo_wmask : mem_wmask_out;
	    assign M_AXI_WVALID  = amo_wvalid || normal_wvalid;

    // 写响应通道
    assign M_AXI_BREADY  = amo_bready || normal_bready;

	    // 读地址通道 - 使用effective信号，添加read_fifo_full阻塞
	    assign M_AXI_ARADDR  = amo_bus_active ? amo_addr : effective_mem_addr_i;
	    assign M_AXI_ARPROT  = 3'h0;
	    assign M_AXI_ARVALID = amo_arvalid || normal_arvalid;

    // 读数据通道
    assign M_AXI_RREADY  = amo_rready || normal_rready;

	    // 寄存器写回信号 - 直接使用组合逻辑连接，支持64位
		    assign reg_we_o = (amo_state == AMO_DONE) ? amo_reg_we : reg_write_valid_nxt;
		    assign reg_wdata_o =
                (amo_state == AMO_DONE) ? amo_result_data :
                lsu_hot_cache_hit_accept ? lsu_hot_cache_reg_wdata :
                current_reg_wdata;
		    assign reg_waddr_o =
                (amo_state == AMO_DONE) ? amo_rd_addr :
                lsu_hot_cache_hit_accept ? effective_rd_addr_i :
                curr_rd_addr;
		    assign commit_id_o =
                (amo_state == AMO_DONE) ? amo_commit_id :
                lsu_hot_cache_hit_accept ? effective_commit_id_i :
                curr_commit_id;
`else
	    assign atomic_busy = 1'b0;
	    assign atomic_stall = 1'b0;

	    // AXI接口信号赋值
	    assign axi_bready = 1'b1;

	    // 写地址通道 - 使用effective信号，添加write_fifo_full阻塞
	    assign normal_awvalid = write_req_valid && write_addr_allow;
	    assign normal_wvalid  = (write_req_valid && write_addr_allow && M_AXI_AWREADY) ||
	                            !write_fifo_empty;
	    assign normal_arvalid = read_req_valid && !read_fifo_full &&
	                            read_after_write_clear && !lsu_hot_cache_hit;
	    assign normal_bready = axi_bready;
	    assign normal_rready = axi_rready;

	    assign M_AXI_AWADDR  = effective_mem_addr_i;
	    assign M_AXI_AWPROT  = 3'h0;
	    assign M_AXI_AWVALID = normal_awvalid;

	    assign M_AXI_WDATA   = mem_wdata_out;
	    assign M_AXI_WSTRB   = mem_wmask_out;
	    assign M_AXI_WVALID  = normal_wvalid;

	    assign M_AXI_BREADY  = normal_bready;

	    assign M_AXI_ARADDR  = effective_mem_addr_i;
	    assign M_AXI_ARPROT  = 3'h0;
	    assign M_AXI_ARVALID = normal_arvalid;

	    assign M_AXI_RREADY  = normal_rready;

		    assign reg_we_o = reg_write_valid_nxt;
		    assign reg_wdata_o =
                lsu_hot_cache_hit_accept ? lsu_hot_cache_reg_wdata :
                current_reg_wdata;
		    assign reg_waddr_o =
                lsu_hot_cache_hit_accept ? effective_rd_addr_i :
                curr_rd_addr;
		    assign commit_id_o =
                lsu_hot_cache_hit_accept ? effective_commit_id_i :
                curr_commit_id;
`endif

	endmodule
