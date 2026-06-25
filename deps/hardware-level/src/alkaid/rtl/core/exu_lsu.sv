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
    input wire       mem_op_amo_i,
    input wire       mem_op_lr_i,
    input wire       mem_op_sc_i,
    input wire       mem_op_amoswap_i,
    input wire       mem_op_amoadd_i,
    input wire       mem_op_amoxor_i,
    input wire       mem_op_amoand_i,
    input wire       mem_op_amoor_i,
    input wire       mem_op_amomin_i,
    input wire       mem_op_amomax_i,
    input wire       mem_op_amominu_i,
    input wire       mem_op_amomaxu_i,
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
    localparam logic [2:0] LOAD_TYPE_LB  = 3'd0;
    localparam logic [2:0] LOAD_TYPE_LH  = 3'd1;
    localparam logic [2:0] LOAD_TYPE_LW  = 3'd2;
    localparam logic [2:0] LOAD_TYPE_LBU = 3'd3;
    localparam logic [2:0] LOAD_TYPE_LHU = 3'd4;
    localparam logic [2:0] LOAD_TYPE_LWU = 3'd5;
    localparam logic [2:0] LOAD_TYPE_LD  = 3'd6;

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
`ifdef ALKAID_ENABLE_A
	    wire atomic_req = req_mem_i && mem_op_amo_i;
`else
	    wire atomic_req = 1'b0;
`endif
	    wire normal_req_mem = req_mem_i && !atomic_req;

    // 添加之前隐式声明的信号
    wire       read_req_valid;
    wire       write_req_valid;

    // 输入请求FIFO相关参数和信号
    localparam INPUT_FIFO_DEPTH = 2;
    localparam INPUT_FIFO_PTR_WIDTH = $clog2(INPUT_FIFO_DEPTH);
    localparam INPUT_FIFO_CNT_WIDTH = $clog2(INPUT_FIFO_DEPTH + 1);

    // 输入请求FIFO指针、计数器和状态
    reg [INPUT_FIFO_PTR_WIDTH-1:0] input_fifo_wr_ptr;
    reg [INPUT_FIFO_PTR_WIDTH-1:0] input_fifo_rd_ptr;
    reg [INPUT_FIFO_CNT_WIDTH-1:0] input_fifo_count;

    // 显式2-entry寄存器队列，避免浅数组被Vivado推成LUTRAM。
    reg [2:0] input_fifo0_load_type;
    reg [2:0] input_fifo1_load_type;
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
    wire effective_req_mem_i = input_fifo_empty ? normal_req_mem : 1'b1;
    wire [2:0] input_fifo_load_type_rd =
        input_fifo_rd_ptr ? input_fifo1_load_type : input_fifo0_load_type;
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
        input_fifo_empty ? mem_load_type_i : input_fifo_load_type_rd;
    wire effective_mem_op_load_i =
        input_fifo_empty ? mem_op_load_i : !input_fifo_is_store_rd;
    wire effective_mem_op_store_i =
        input_fifo_empty ? mem_op_store_i : input_fifo_is_store_rd;
    wire [4:0] effective_rd_addr_i =
        input_fifo_empty ? rd_addr_i : input_fifo_rd_addr_rd;
    wire [C_M_AXI_ADDR_WIDTH-1:0] effective_mem_addr_i =
        input_fifo_empty ? mem_addr_i : input_fifo_mem_addr_rd;
    wire [`REG_DATA_WIDTH-1:0] effective_mem_wdata_i =
        input_fifo_empty ? mem_wdata_i : input_fifo_mem_wdata_rd;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] effective_mem_wmask_i =
        input_fifo_empty ? mem_wmask_i : input_fifo_mem_wmask_rd;
    wire [`COMMIT_ID_WIDTH-1:0] effective_commit_id_i =
        input_fifo_empty ? commit_id_i : input_fifo_commit_id_rd;

    // 输入FIFO控制逻辑 - 简化为普通请求处理
    wire normal_awvalid;
    wire normal_wvalid;
    wire normal_arvalid;
    wire normal_bready;
    wire normal_rready;

    wire input_request_accepted = effective_req_mem_i && !int_assert_i &&
                                  ((effective_mem_op_load_i && normal_arvalid && M_AXI_ARREADY) ||
                                   (effective_mem_op_store_i && normal_awvalid && M_AXI_AWREADY));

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

    reg [`REG_DATA_WIDTH-1:0] write_fifo0_data;
    reg [`REG_DATA_WIDTH-1:0] write_fifo1_data;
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
	    assign mem_stall_o = (normal_req_mem && !int_assert_i && input_fifo_full) ||
                          atomic_stall;
	    assign mem_busy_o = write_req_valid || !write_fifo_empty ||
                         write_resp_pending || atomic_busy;

    // 读请求FIFO操作
    wire read_fifo_wr_en;
    wire read_fifo_rd_en;

    // 写请求FIFO操作
    wire write_fifo_wr_en;
    wire write_fifo_rd_en;

    // 读控制信号逻辑
    assign axi_rready = 1'b1;  // 始终保持读数据通道ready

    // 读FIFO写入使能 - 当地址握手成功但数据未同时到达时，添加保护机制
    wire queued_read_response = M_AXI_RVALID & normal_rready & read_fifo_rd_allow;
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

    assign reg_write_valid_set = queued_read_response;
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

    // 从FIFO获取或直接使用的写数据 - 使用effective信号
    wire [`REG_DATA_WIDTH-1:0] write_fifo_data_rd =
        write_fifo_rd_ptr ? write_fifo1_data : write_fifo0_data;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] write_fifo_strb_rd =
        write_fifo_rd_ptr ? write_fifo1_strb : write_fifo0_strb;
    wire [`REG_DATA_WIDTH-1:0] mem_wdata_out =
        !write_fifo_empty ? write_fifo_data_rd : effective_mem_wdata_i;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] mem_wmask_out =
        !write_fifo_empty ? write_fifo_strb_rd : effective_mem_wmask_i;

    always_ff @(posedge clk) begin
        if (input_fifo_wr_en) begin
            if (input_fifo_wr_ptr) begin
                input_fifo1_load_type <= mem_load_type_i;
                input_fifo1_is_store  <= mem_op_store_i;
                input_fifo1_rd_addr   <= rd_addr_i;
                input_fifo1_mem_addr  <= mem_addr_i;
                input_fifo1_mem_wdata <= mem_wdata_i;
                input_fifo1_mem_wmask <= mem_wmask_i;
                input_fifo1_commit_id <= commit_id_i;
            end else begin
                input_fifo0_load_type <= mem_load_type_i;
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
        end else begin
            case (input_fifo_op)
                2'b10: begin  // 只推入
                    if (input_fifo_wr_allow) begin
                        // 所有指令，推入一个请求
                        input_fifo_wr_ptr <= input_fifo_wr_ptr + 1'b1;
                        input_fifo_count <= input_fifo_count + 1'b1;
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
            end else begin
                read_fifo0_load_type      <= effective_load_type_i;
                read_fifo0_rd_addr        <= effective_rd_addr_i;
                read_fifo0_mem_addr_index <= mem_addr_index;
                read_fifo0_commit_id      <= effective_commit_id_i;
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
                write_fifo1_data <= effective_mem_wdata_i;
                write_fifo1_strb <= effective_mem_wmask_i;
            end else begin
                write_fifo0_data <= effective_mem_wdata_i;
                write_fifo0_strb <= effective_mem_wmask_i;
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

`ifdef ALKAID_ENABLE_A
	    localparam logic [2:0] AMO_IDLE = 3'd0;
	    localparam logic [2:0] AMO_AR   = 3'd1;
	    localparam logic [2:0] AMO_R    = 3'd2;
    localparam logic [2:0] AMO_AW   = 3'd3;
    localparam logic [2:0] AMO_B    = 3'd4;
    localparam logic [2:0] AMO_DONE = 3'd5;

    reg [2:0] amo_state;
    reg       amo_lr;
    reg       amo_amoswap;
    reg       amo_amoadd;
    reg       amo_amoxor;
    reg       amo_amoand;
    reg       amo_amoor;
    reg       amo_amomin;
    reg       amo_amomax;
    reg       amo_amominu;
    reg       amo_amomaxu;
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
        !write_resp_pending;
    wire amo_idle_accept =
        atomic_req && !int_assert_i && normal_path_idle && (amo_state == AMO_IDLE);
    wire amo_sc_success =
        reservation_valid && (reservation_addr == mem_addr_i);
    wire amo_has_read_phase = mem_op_lr_i || !(mem_op_sc_i);
    wire amo_read_fire = (amo_state == AMO_AR) && M_AXI_ARREADY;
    wire amo_resp_fire = (amo_state == AMO_R) && M_AXI_RVALID;
    wire amo_aw_fire = (amo_state == AMO_AW) && !amo_aw_done && M_AXI_AWREADY;
    wire amo_w_fire = (amo_state == AMO_AW) && !amo_w_done && M_AXI_WREADY;
    wire amo_b_fire = (amo_state == AMO_B) && M_AXI_BVALID;
    wire amo_bus_active = (amo_state != AMO_IDLE) && (amo_state != AMO_DONE);
    wire amo_d;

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

    wire [BUS_BYTE_IDX_WIDTH-1:0] amo_addr_index = amo_addr[BUS_BYTE_IDX_WIDTH-1:0];
    logic [`BUS_DATA_WIDTH-1:0] amo_shifted_read_data;
    generate
        if (`IS_RV64) begin : gen_rv64_amo_read_align
            always_comb begin
                unique case (amo_addr_index)
                    3'd0: amo_shifted_read_data = M_AXI_RDATA;
                    3'd1: amo_shifted_read_data = M_AXI_RDATA >> 6'd8;
                    3'd2: amo_shifted_read_data = M_AXI_RDATA >> 6'd16;
                    3'd3: amo_shifted_read_data = M_AXI_RDATA >> 6'd24;
                    3'd4: amo_shifted_read_data = M_AXI_RDATA >> 6'd32;
                    3'd5: amo_shifted_read_data = M_AXI_RDATA >> 6'd40;
                    3'd6: amo_shifted_read_data = M_AXI_RDATA >> 6'd48;
                    3'd7: amo_shifted_read_data = M_AXI_RDATA >> 6'd56;
                    default: amo_shifted_read_data = {`BUS_DATA_WIDTH{1'b0}};
                endcase
            end
        end else begin : gen_rv32_amo_read_align
            always_comb begin
                unique case (amo_addr_index)
                    2'd0: amo_shifted_read_data = M_AXI_RDATA;
                    2'd1: amo_shifted_read_data = M_AXI_RDATA >> 5'd8;
                    2'd2: amo_shifted_read_data = M_AXI_RDATA >> 5'd16;
                    2'd3: amo_shifted_read_data = M_AXI_RDATA >> 5'd24;
                    default: amo_shifted_read_data = {`BUS_DATA_WIDTH{1'b0}};
                endcase
            end
        end
    endgenerate

    wire [31:0] amo_old_w = amo_shifted_read_data[31:0];
    wire [31:0] amo_rs2_w = amo_rs2_data[31:0];
    wire signed [31:0] amo_old_w_signed = amo_old_w;
    wire signed [31:0] amo_rs2_w_signed = amo_rs2_w;
    wire [31:0] amo_min_w = (amo_old_w_signed < amo_rs2_w_signed) ? amo_old_w : amo_rs2_w;
    wire [31:0] amo_max_w = (amo_old_w_signed < amo_rs2_w_signed) ? amo_rs2_w : amo_old_w;
    wire [31:0] amo_minu_w = (amo_old_w < amo_rs2_w) ? amo_old_w : amo_rs2_w;
    wire [31:0] amo_maxu_w = (amo_old_w < amo_rs2_w) ? amo_rs2_w : amo_old_w;
    wire [31:0] amo_new_w =
        amo_amoswap ? amo_rs2_w :
        amo_amoadd  ? (amo_old_w + amo_rs2_w) :
        amo_amoxor  ? (amo_old_w ^ amo_rs2_w) :
        amo_amoand  ? (amo_old_w & amo_rs2_w) :
        amo_amoor   ? (amo_old_w | amo_rs2_w) :
        amo_amomin  ? amo_min_w :
        amo_amomax  ? amo_max_w :
        amo_amominu ? amo_minu_w :
        amo_amomaxu ? amo_maxu_w :
        amo_rs2_w;

    wire [`REG_DATA_WIDTH-1:0] amo_old_word_result;
    wire [`REG_DATA_WIDTH-1:0] amo_old_value;
    wire [`REG_DATA_WIDTH-1:0] amo_new_xlen;
    wire [`REG_DATA_WIDTH-1:0] amo_new_store_value;
    generate
        if (`IS_RV64) begin : gen_rv64_amo_values
            wire [63:0] amo_old_d = amo_shifted_read_data[63:0];
            wire signed [63:0] amo_old_d_signed = amo_old_d;
            wire signed [63:0] amo_rs2_d_signed = amo_rs2_data;
            wire [63:0] amo_min_d =
                (amo_old_d_signed < amo_rs2_d_signed) ? amo_old_d : amo_rs2_data;
            wire [63:0] amo_max_d =
                (amo_old_d_signed < amo_rs2_d_signed) ? amo_rs2_data : amo_old_d;
            wire [63:0] amo_minu_d = (amo_old_d < amo_rs2_data) ? amo_old_d : amo_rs2_data;
            wire [63:0] amo_maxu_d = (amo_old_d < amo_rs2_data) ? amo_rs2_data : amo_old_d;
            assign amo_old_word_result = {{32{amo_old_w[31]}}, amo_old_w};
            assign amo_old_value = amo_d ? amo_old_d : amo_old_word_result;
            assign amo_new_xlen =
                amo_amoswap ? amo_rs2_data :
                amo_amoadd  ? (amo_old_d + amo_rs2_data) :
                amo_amoxor  ? (amo_old_d ^ amo_rs2_data) :
                amo_amoand  ? (amo_old_d & amo_rs2_data) :
                amo_amoor   ? (amo_old_d | amo_rs2_data) :
                amo_amomin  ? amo_min_d :
                amo_amomax  ? amo_max_d :
                amo_amominu ? amo_minu_d :
                amo_amomaxu ? amo_maxu_d :
                amo_rs2_data;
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
	            amo_lr <= mem_op_lr_i;
            amo_amoswap <= mem_op_amoswap_i;
            amo_amoadd <= mem_op_amoadd_i;
            amo_amoxor <= mem_op_amoxor_i;
            amo_amoand <= mem_op_amoand_i;
            amo_amoor <= mem_op_amoor_i;
            amo_amomin <= mem_op_amomin_i;
            amo_amomax <= mem_op_amomax_i;
            amo_amominu <= mem_op_amominu_i;
            amo_amomaxu <= mem_op_amomaxu_i;
            amo_reg_we <= (rd_addr_i != `ZeroReg);
            amo_addr <= mem_addr_i;
            amo_rs2_data <= mem_wdata_i;
            amo_store_data <= mem_wdata_i;
            amo_wmask <= mem_wmask_i;
            amo_rd_addr <= rd_addr_i;
            amo_commit_id <= commit_id_i;
            if (mem_op_sc_i) begin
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
                        if (mem_op_sc_i) begin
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
                                read_after_write_clear && !amo_bus_active;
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
	    assign reg_we_o      = (amo_state == AMO_DONE) ? amo_reg_we : reg_write_valid_nxt;
	    assign reg_wdata_o   = (amo_state == AMO_DONE) ? amo_result_data : current_reg_wdata;
	    assign reg_waddr_o   = (amo_state == AMO_DONE) ? amo_rd_addr : curr_rd_addr;
	    assign commit_id_o   = (amo_state == AMO_DONE) ? amo_commit_id : curr_commit_id;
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
	                            read_after_write_clear;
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

	    assign reg_we_o      = reg_write_valid_nxt;
	    assign reg_wdata_o   = current_reg_wdata;
	    assign reg_waddr_o   = curr_rd_addr;
	    assign commit_id_o   = curr_commit_id;
`endif

	endmodule
