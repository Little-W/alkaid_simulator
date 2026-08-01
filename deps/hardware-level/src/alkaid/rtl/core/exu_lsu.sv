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
    parameter C_M_AXI_BUSER_WIDTH  = 1,
    parameter bit ENABLE_RV64            = 1'b0,
    parameter bit ENABLE_A               = 1'b0,
    parameter bit ENABLE_MISALIGNED_DATA = 1'b0,
    parameter bit ENABLE_LSU_HOT_CACHE   = 1'b0,
    parameter int LSU_HOT_CACHE_DEPTH    = 2,
    parameter int LSU_HOT_CACHE_WAYS     = 1,
    // P3's retained transport tag maps back to rd in HDU.  Keep all memory
    // queues/concurrency intact while dropping only their duplicate rd
    // sidecars from that elaboration.
    parameter bit COMPACT_STAGE3_WADDR   = 1'b0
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
    // P3 allocation proof.  This is intentionally independent of the
    // recycled commit-ID value and is carried with every deferred load path.
    input wire                        stage3_ticket_valid_i,

    // 中断信号
    input wire int_assert_i,

    // 访存阻塞指示输出
    output wire mem_stall_o,

    // 指示当前是否有未完成的传输事务
    output wire mem_busy_o,

    input wire lsu_hot_cache_hit_i,
    input wire lsu_hot_cache_way_i,
    output wire lsu_hot_cache_ready_o,
    output wire lsu_hot_cache_meta_valid_o,
    output wire [C_M_AXI_ADDR_WIDTH-1:0] lsu_hot_cache_meta_addr_o,
    output wire lsu_hot_cache_meta_way_o,
    output wire lsu_hot_cache_meta_clear_o,
    // Keep every mutually exclusive metadata owner separate for the
    // dispatch-pipe collision check.  Publishing their compact beat
    // addresses avoids selecting live/queued/split/fill payloads and
    // rebuilding a full AXI address before a set comparison at the opposite
    // side of the core.
    output wire lsu_hot_cache_meta_live_store_valid_o,
    output wire [`DTCM_ADDR_WIDTH-$clog2(C_M_AXI_DATA_WIDTH/8)-1:0]
                lsu_hot_cache_meta_live_store_beat_o,
    output wire lsu_hot_cache_meta_queued_store_valid_o,
    output wire [`DTCM_ADDR_WIDTH-$clog2(C_M_AXI_DATA_WIDTH/8)-1:0]
                lsu_hot_cache_meta_queued_store_beat_o,
    output wire lsu_hot_cache_meta_split_store_valid_o,
    output wire [`DTCM_ADDR_WIDTH-$clog2(C_M_AXI_DATA_WIDTH/8)-1:0]
                lsu_hot_cache_meta_split_store_beat_o,
    output wire lsu_hot_cache_meta_fill_valid_o,
    output wire [`DTCM_ADDR_WIDTH-$clog2(C_M_AXI_DATA_WIDTH/8)-1:0]
                lsu_hot_cache_meta_fill_beat_o,

    // 寄存器写回接口
    output wire [`REG_DATA_WIDTH-1:0] reg_wdata_o,
    output wire                       reg_we_o,
    output wire                       reg_hot_we_o,
    // Metadata for the two mutually exclusive LSU completion classes.  The
    // pending metadata comes from registered response/AMO state and is stable
    // before a normal response arrives; the hot metadata comes directly from
    // the current, self-qualified hot-load payload.
    output wire [`REG_ADDR_WIDTH-1:0] reg_pending_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] pending_commit_id_o,
    output wire                       pending_ticket_valid_o,
    output wire [`REG_ADDR_WIDTH-1:0] reg_hot_waddr_o,
    output wire [`COMMIT_ID_WIDTH-1:0] hot_commit_id_o,
    output wire                       hot_ticket_valid_o,
    output wire                       reg_dtcm_bypass_lookahead_valid_o,
    output wire [`COMMIT_ID_WIDTH-1:0] reg_dtcm_bypass_lookahead_commit_id_o,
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
    localparam logic [1:0] MEM_SIZE_BYTE = 2'd0;
    localparam logic [1:0] MEM_SIZE_HALF = 2'd1;
    localparam logic [1:0] MEM_SIZE_WORD = 2'd2;
    localparam logic [1:0] MEM_SIZE_DWORD = 2'd3;
    localparam int HOT_CACHE_DEPTH_REQ =
        (LSU_HOT_CACHE_DEPTH < 1) ? 1 : LSU_HOT_CACHE_DEPTH;
    localparam int HOT_CACHE_DEPTH =
        (HOT_CACHE_DEPTH_REQ <= 1)  ? 1  :
        (HOT_CACHE_DEPTH_REQ <= 2)  ? 2  :
        (HOT_CACHE_DEPTH_REQ <= 4)  ? 4  :
        (HOT_CACHE_DEPTH_REQ <= 8)  ? 8  :
        (HOT_CACHE_DEPTH_REQ <= 16)  ? 16  :
        (HOT_CACHE_DEPTH_REQ <= 32)  ? 32  :
        (HOT_CACHE_DEPTH_REQ <= 64)  ? 64  : 128;
    localparam int HOT_CACHE_WAYS_REQ =
        (LSU_HOT_CACHE_WAYS < 2) ? 1 : 2;
    localparam int HOT_CACHE_WAYS =
        (HOT_CACHE_DEPTH <= 1) ? 1 : HOT_CACHE_WAYS_REQ;
    localparam int HOT_CACHE_SETS =
        HOT_CACHE_DEPTH / HOT_CACHE_WAYS;
    localparam int HOT_CACHE_INDEX_BITS =
        (HOT_CACHE_SETS <= 1) ? 0 : $clog2(HOT_CACHE_SETS);
    localparam int HOT_CACHE_IDX_WIDTH =
        (HOT_CACHE_INDEX_BITS == 0) ? 1 : HOT_CACHE_INDEX_BITS;
    localparam int HOT_CACHE_ENTRY_BITS =
        (HOT_CACHE_DEPTH <= 1) ? 0 : $clog2(HOT_CACHE_DEPTH);
    localparam int HOT_CACHE_ENTRY_WIDTH =
        (HOT_CACHE_ENTRY_BITS == 0) ? 1 : HOT_CACHE_ENTRY_BITS;
    localparam int HOT_CACHE_BEAT_ADDR_WIDTH =
        C_M_AXI_ADDR_WIDTH - BUS_BYTE_IDX_WIDTH;
    localparam int HOT_CACHE_TAG_WIDTH =
        `DTCM_ADDR_WIDTH - BUS_BYTE_IDX_WIDTH - HOT_CACHE_INDEX_BITS;
    localparam int HOT_CACHE_OFFSET_BEAT_WIDTH =
        `DTCM_ADDR_WIDTH - BUS_BYTE_IDX_WIDTH;
    localparam int HOT_CACHE_DTCM_TAG_WIDTH =
        C_M_AXI_ADDR_WIDTH - `DTCM_ADDR_WIDTH;
    localparam logic [C_M_AXI_ADDR_WIDTH-1:0] HOT_CACHE_DTCM_BASE =
        `DTCM_BASE_ADDR;
    localparam logic [HOT_CACHE_DTCM_TAG_WIDTH-1:0] HOT_CACHE_DTCM_TAG =
        HOT_CACHE_DTCM_BASE[C_M_AXI_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH];

    wire [BUS_BYTE_IDX_WIDTH-1:0] mem_addr_index;
    wire       valid_op;  // 有效操作信号（无中断且有内存请求）
    wire       rv64_mem_op_lwu;
    wire       rv64_mem_op_ld;
    wire       rv64_mem_op_sd;
    wire [`REG_DATA_WIDTH-1:0] normal_store_data_bus;

    generate
        if (ENABLE_RV64) begin : gen_rv64_mem_ops
            assign rv64_mem_op_lwu = mem_op_lwu_i;
            assign rv64_mem_op_ld = mem_op_ld_i;
            assign rv64_mem_op_sd = mem_op_sd_i;
        end else begin : gen_rv32_mem_ops
            assign rv64_mem_op_lwu = 1'b0;
            assign rv64_mem_op_ld = 1'b0;
            assign rv64_mem_op_sd = 1'b0;
        end
    endgenerate

    wire [2:0] mem_load_type_i =
        mem_op_lb_i ? LOAD_TYPE_LB :
        mem_op_lh_i ? LOAD_TYPE_LH :
        mem_op_lbu_i ? LOAD_TYPE_LBU :
        mem_op_lhu_i ? LOAD_TYPE_LHU :
        rv64_mem_op_lwu ? LOAD_TYPE_LWU :
        rv64_mem_op_ld ? LOAD_TYPE_LD :
        LOAD_TYPE_LW;
    wire [1:0] mem_store_size_i =
        rv64_mem_op_sd ? MEM_SIZE_DWORD :
        mem_op_sw_i ? MEM_SIZE_WORD :
        mem_op_sh_i ? MEM_SIZE_HALF :
        MEM_SIZE_BYTE;
    wire atomic_req;
    generate
        if (ENABLE_A) begin : gen_a_req_gate
            assign atomic_req = req_mem_i && mem_op_amo_i;
        end else begin : gen_no_a_req_gate
            assign atomic_req = 1'b0;
        end
    endgenerate
	    wire normal_req_mem = req_mem_i && !atomic_req;

    // 添加之前隐式声明的信号
    wire       read_req_valid;
    wire       write_req_valid;

    wire                           split_second_valid;
    wire                           split_second_is_store;
    wire [2:0]                     split_second_load_type;
    wire [1:0]                     split_second_store_size;
    wire [`REG_ADDR_WIDTH-1:0]     split_second_rd_addr;
    wire [C_M_AXI_ADDR_WIDTH-1:0]  split_second_mem_addr;
    wire [`REG_DATA_WIDTH-1:0]     split_second_mem_wdata;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] split_second_mem_wmask;
    wire [`COMMIT_ID_WIDTH-1:0]    split_second_commit_id;
    wire                           split_second_ticket_valid;
    wire [1:0]                     split_second_orig_index;

	    wire                           split_read_hold_valid;
	    wire [31:0]                    split_read_hold_data;
	    wire [1:0]                     split_read_hold_index;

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
    // The hot-cache metadata event is consumed back in dispatch.  Preserve
    // the compact address classification at the same boundary as the input
    // request so a queued store does not have to rebuild it from the wide AXI
    // address payload on its dequeue cycle.
    reg input_fifo0_hot_cacheable;
    reg input_fifo1_hot_cacheable;
    reg [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] input_fifo0_hot_beat;
    reg [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] input_fifo1_hot_beat;
    reg input_fifo0_hot_mask_full;
    reg input_fifo1_hot_mask_full;
    reg input_fifo0_hot_mask_any;
    reg input_fifo1_hot_mask_any;
    reg input_fifo0_hot_split_word_first;
    reg input_fifo1_hot_split_word_first;
    reg [`REG_DATA_WIDTH-1:0] input_fifo0_mem_wdata;
    reg [`REG_DATA_WIDTH-1:0] input_fifo1_mem_wdata;
    reg [C_M_AXI_DATA_WIDTH/8-1:0] input_fifo0_mem_wmask;
    reg [C_M_AXI_DATA_WIDTH/8-1:0] input_fifo1_mem_wmask;
    reg [`COMMIT_ID_WIDTH-1:0] input_fifo0_commit_id;
    reg [`COMMIT_ID_WIDTH-1:0] input_fifo1_commit_id;
    reg                         input_fifo0_ticket_valid;
    reg                         input_fifo1_ticket_valid;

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
    wire effective_from_split_second;
    generate
        if (ENABLE_MISALIGNED_DATA) begin : gen_misaligned_split_second_gate
            assign effective_from_split_second = split_second_valid;
        end else begin : gen_no_misaligned_split_second_gate
            assign effective_from_split_second = 1'b0;
        end
    endgenerate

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
    wire input_fifo_ticket_valid_rd =
        input_fifo_rd_ptr ? input_fifo1_ticket_valid :
                            input_fifo0_ticket_valid;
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
    wire [4:0] effective_rd_addr_i = COMPACT_STAGE3_WADDR ? `ZeroReg :
        (effective_from_split_second ? split_second_rd_addr :
         (input_fifo_empty ? rd_addr_i : input_fifo_rd_addr_rd));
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
    wire effective_ticket_valid_i =
        effective_from_split_second ? split_second_ticket_valid :
        (input_fifo_empty ? stage3_ticket_valid_i :
                            input_fifo_ticket_valid_rd);

    // 输入FIFO控制逻辑 - 简化为普通请求处理
    wire normal_awvalid;
    wire normal_wvalid;
    wire normal_arvalid;
    wire normal_bready;
    wire normal_rready;
    wire lsu_hot_cache_hit;
    wire [C_M_AXI_DATA_WIDTH-1:0] lsu_hot_cache_rdata;

    wire effective_request_accepted = effective_req_mem_i && !int_assert_i &&
                                      ((effective_mem_op_load_i &&
                                        ((normal_arvalid && M_AXI_ARREADY) ||
                                         lsu_hot_cache_hit)) ||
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
    reg                         read_fifo0_ticket_valid;
    reg                         read_fifo1_ticket_valid;
    wire curr_split_first;
    wire curr_split_second;
    wire [1:0] curr_split_index;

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
    wire write_data_fire;
    wire write_resp_fire;
    wire write_addr_allow;
    wire read_after_write_clear;
    wire normal_read_response;
    wire queued_read_response;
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

    // 从FIFO中获取当前处理的请求信息 - 使用effective信号
    wire [BUS_BYTE_IDX_WIDTH-1:0] curr_mem_addr_index =
        read_fifo_rd_ptr ? read_fifo1_mem_addr_index : read_fifo0_mem_addr_index;
    wire [2:0] curr_load_type =
        read_fifo_rd_ptr ? read_fifo1_load_type : read_fifo0_load_type;
    wire [`REG_ADDR_WIDTH-1:0] curr_rd_addr =
        read_fifo_rd_ptr ? read_fifo1_rd_addr : read_fifo0_rd_addr;
    wire [`COMMIT_ID_WIDTH-1:0] curr_commit_id =
        read_fifo_rd_ptr ? read_fifo1_commit_id : read_fifo0_commit_id;
    wire curr_ticket_valid =
        read_fifo_rd_ptr ? read_fifo1_ticket_valid :
                           read_fifo0_ticket_valid;

    wire split_req;
    wire split_load_req;
    wire split_store_req;
    wire [`REG_DATA_WIDTH-1:0] effective_mem_wdata_bus;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] effective_mem_wmask_bus;
    wire [`REG_DATA_WIDTH-1:0] split_store_second_data;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] split_second_wstrb_full;
    wire [C_M_AXI_ADDR_WIDTH-1:0] split_next_addr;
    wire read_issue_split_first;
    wire read_issue_split_second;
    wire [1:0] read_issue_split_index;
    wire [`REG_DATA_WIDTH-1:0] split_load_result;
    wire split_pending_busy;
    // Only a split-second response crosses a register boundary.  Normal
    // non-split loads retain their original response-cycle completion.
    reg split_load_valid_q;
    reg [31:0] split_load_first_data_q;
    reg [31:0] split_load_second_data_q;
    reg [1:0] split_load_index_q;
    reg [2:0] split_load_type_q;
    reg [`REG_ADDR_WIDTH-1:0] split_load_rd_addr_q;
    reg [`COMMIT_ID_WIDTH-1:0] split_load_commit_id_q;
    reg                         split_load_ticket_valid_q;
    wire split_load_capture;

    generate
        if (ENABLE_MISALIGNED_DATA) begin : gen_misaligned_split_path
            function automatic [31:0] assemble_split_word32(
                input [1:0] idx,
                input [31:0] first_word,
                input [31:0] second_word
            );
                begin
                    unique case (idx)
                        2'd1: assemble_split_word32 = {second_word[7:0], first_word[31:8]};
                        2'd2: assemble_split_word32 = {second_word[15:0], first_word[31:16]};
                        2'd3: assemble_split_word32 = {second_word[23:0], first_word[31:24]};
                        default: assemble_split_word32 = first_word;
                    endcase
                end
            endfunction

            function automatic [`REG_DATA_WIDTH-1:0] align_store_rv32(
                input [`REG_DATA_WIDTH-1:0] data_i,
                input [1:0] idx_i
            );
                begin
                    unique case (idx_i)
                        2'd1: align_store_rv32 = data_i << 5'd8;
                        2'd2: align_store_rv32 = data_i << 5'd16;
                        2'd3: align_store_rv32 = data_i << 5'd24;
                        default: align_store_rv32 = data_i;
                    endcase
                end
            endfunction

            wire effective_load_half =
                (effective_load_type_i == LOAD_TYPE_LH) ||
                (effective_load_type_i == LOAD_TYPE_LHU);
            wire effective_load_word =
                effective_load_type_i == LOAD_TYPE_LW;
            wire effective_store_half = effective_store_size_i == MEM_SIZE_HALF;
            wire effective_store_word = effective_store_size_i == MEM_SIZE_WORD;
            wire split_rv32_supported = !ENABLE_RV64;
            wire split_load_half_cross =
                effective_load_half && (mem_addr_index == 2'd3);
            wire split_load_word_cross =
                effective_load_word && (mem_addr_index != 2'd0);
            wire split_store_half_cross =
                effective_store_half && (mem_addr_index == 2'd3);
            wire split_store_word_cross =
                effective_store_word && (mem_addr_index != 2'd0);
            wire split_first_accepted;
            wire split_second_accepted =
                effective_from_split_second && effective_request_accepted;
            wire [1:0] split_addr_index2 = mem_addr_index[1:0];
            wire [31:0] split_store_word = effective_mem_wdata_i[31:0];
            logic [31:0] split_store_first_data32;
            logic [31:0] split_store_second_data32;
            logic [3:0] split_first_wstrb4;
            logic [3:0] split_second_wstrb4;
            wire [C_M_AXI_DATA_WIDTH/8-1:0] split_first_wstrb_full;
            wire [`REG_DATA_WIDTH-1:0] split_store_first_data;
            wire [31:0] split_word_result32;
            wire [15:0] split_half_result16;
            wire [`REG_DATA_WIDTH-1:0] split_lh_result;
            wire [`REG_DATA_WIDTH-1:0] split_lhu_result;
            wire signed [31:0] split_lw_signed;
            wire [`REG_DATA_WIDTH-1:0] split_lw_result;
            reg                            split_second_valid_q;
            reg                            split_second_is_store_q;
            reg [2:0]                      split_second_load_type_q;
            reg [1:0]                      split_second_store_size_q;
            reg [`REG_ADDR_WIDTH-1:0]      split_second_rd_addr_q;
            reg [C_M_AXI_ADDR_WIDTH-1:0]   split_second_mem_addr_q;
            reg [`REG_DATA_WIDTH-1:0]      split_second_mem_wdata_q;
            reg [C_M_AXI_DATA_WIDTH/8-1:0] split_second_mem_wmask_q;
            reg [`COMMIT_ID_WIDTH-1:0]     split_second_commit_id_q;
            reg                             split_second_ticket_valid_q;
            reg [1:0]                      split_second_orig_index_q;
            reg                            split_read_hold_valid_q;
            reg [31:0]                     split_read_hold_data_q;
            reg [1:0]                      split_read_hold_index_q;

            // Keep load and store split classification independent.  The old
            // effective_access_* mux let load_type drive store-data masks and
            // the hot-cache metadata event before the final is_store gate.
            assign split_load_req =
                !effective_from_split_second && split_rv32_supported &&
                valid_op && is_load_op &&
                (split_load_half_cross || split_load_word_cross);
            assign split_store_req =
                !effective_from_split_second && split_rv32_supported &&
                valid_op && is_store_op &&
                (split_store_half_cross || split_store_word_cross);
            assign split_req = split_load_req || split_store_req;
            assign split_first_accepted = split_req && effective_request_accepted;
            assign split_next_addr =
                {effective_mem_addr_i[C_M_AXI_ADDR_WIDTH-1:2] + 1'b1, 2'b00};

            always_comb begin
                unique case (split_addr_index2)
                    2'd1: begin
                        split_store_first_data32 = {split_store_word[23:0], 8'b0};
                        split_store_second_data32 = {24'b0, split_store_word[31:24]};
                        split_first_wstrb4 = 4'b1110;
                        split_second_wstrb4 = 4'b0001;
                    end
                    2'd2: begin
                        split_store_first_data32 = {split_store_word[15:0], 16'b0};
                        split_store_second_data32 = {16'b0, split_store_word[31:16]};
                        split_first_wstrb4 = 4'b1100;
                        split_second_wstrb4 = 4'b0011;
                    end
                    default: begin
                        split_store_first_data32 = {split_store_word[7:0], 24'b0};
                        split_first_wstrb4 = 4'b1000;
                        if (effective_store_half) begin
                            split_store_second_data32 = {24'b0, split_store_word[15:8]};
                            split_second_wstrb4 = 4'b0001;
                        end else begin
                            split_store_second_data32 = {8'b0, split_store_word[31:8]};
                            split_second_wstrb4 = 4'b0111;
                        end
                    end
                endcase
            end

            assign split_first_wstrb_full = split_first_wstrb4;
            assign split_second_wstrb_full = split_second_wstrb4;
            assign split_store_first_data = split_store_first_data32;
            assign split_store_second_data = split_store_second_data32;

            if (ENABLE_RV64) begin : gen_rv64_store_data
                assign normal_store_data_bus = effective_mem_wdata_i;
            end else begin : gen_rv32_store_data
                assign normal_store_data_bus =
                    align_store_rv32(effective_mem_wdata_i, mem_addr_index[1:0]);
            end

            assign effective_mem_wdata_bus =
                split_store_req ? split_store_first_data : normal_store_data_bus;
            assign effective_mem_wmask_bus =
                split_store_req ? split_first_wstrb_full : effective_mem_wmask_i;

            assign split_word_result32 =
                assemble_split_word32(split_load_index_q,
                                      split_load_first_data_q,
                                      split_load_second_data_q);
            assign split_half_result16 =
                {split_load_second_data_q[7:0],
                 split_load_first_data_q[31:24]};
            assign split_lh_result =
                {{(`REG_DATA_WIDTH-16){split_half_result16[15]}}, split_half_result16};
            assign split_lhu_result =
                {{(`REG_DATA_WIDTH-16){1'b0}}, split_half_result16};
            assign split_lw_signed = split_word_result32;
            assign split_lw_result = $signed(split_lw_signed);

            assign split_load_result =
                (split_load_type_q == LOAD_TYPE_LH) ? split_lh_result :
                (split_load_type_q == LOAD_TYPE_LHU) ? split_lhu_result :
                split_lw_result;

            assign read_issue_split_first = split_load_req;
            assign read_issue_split_second = effective_from_split_second && is_load_op;
            assign read_issue_split_index =
                effective_from_split_second ? split_second_orig_index : mem_addr_index[1:0];
            assign split_pending_busy = split_second_valid || split_read_hold_valid;
            assign split_second_valid = split_second_valid_q;
            assign split_second_is_store = split_second_is_store_q;
            assign split_second_load_type = split_second_load_type_q;
            assign split_second_store_size = split_second_store_size_q;
            assign split_second_rd_addr = split_second_rd_addr_q;
            assign split_second_mem_addr = split_second_mem_addr_q;
            assign split_second_mem_wdata = split_second_mem_wdata_q;
            assign split_second_mem_wmask = split_second_mem_wmask_q;
            assign split_second_commit_id = split_second_commit_id_q;
            assign split_second_ticket_valid = split_second_ticket_valid_q;
            assign split_second_orig_index = split_second_orig_index_q;
            assign split_read_hold_valid = split_read_hold_valid_q;
            assign split_read_hold_data = split_read_hold_data_q;
            assign split_read_hold_index = split_read_hold_index_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    split_second_valid_q <= 1'b0;
                end else if (split_second_accepted) begin
                    split_second_valid_q <= 1'b0;
                end else if (split_first_accepted) begin
                    split_second_valid_q <= 1'b1;
                end
            end

            // While no split request is pending, keep the next split payload
            // warm from the current effective request.  At the acceptance edge
            // split_second_valid_q is still low, so this captures exactly the
            // same payload as the old split_first_accepted-qualified write.
            // Once valid goes high the payload holds locally until the second
            // transfer is accepted.  This keeps the late AXI acceptance cone
            // on the one-bit valid state instead of every wide payload CE/R.
            always_ff @(posedge clk) begin
                if (!split_second_valid_q) begin
                    split_second_is_store_q <= is_store_op;
                    split_second_load_type_q <= effective_load_type_i;
                    split_second_store_size_q <= effective_store_size_i;
                    split_second_rd_addr_q <= effective_rd_addr_i;
                    split_second_mem_addr_q <= split_next_addr;
                    split_second_mem_wdata_q <= split_store_second_data;
                    split_second_mem_wmask_q <= split_second_wstrb_full;
                    split_second_commit_id_q <= effective_commit_id_i;
                    split_second_ticket_valid_q <= effective_ticket_valid_i;
                    split_second_orig_index_q <= mem_addr_index[1:0];
                end
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    split_read_hold_valid_q <= 1'b0;
                end else if (queued_read_response && curr_split_first) begin
                    split_read_hold_valid_q <= 1'b1;
                    split_read_hold_data_q <= M_AXI_RDATA[31:0];
                    split_read_hold_index_q <= curr_split_index;
                end else if (queued_read_response && curr_split_second) begin
                    split_read_hold_valid_q <= 1'b0;
                end
            end
        end else begin : gen_no_misaligned_split_req
            assign split_req = 1'b0;
            assign split_load_req = 1'b0;
            assign split_store_req = 1'b0;
            assign normal_store_data_bus = effective_mem_wdata_i;
            assign effective_mem_wdata_bus = effective_mem_wdata_i;
            assign effective_mem_wmask_bus = effective_mem_wmask_i;
            assign split_store_second_data = {`REG_DATA_WIDTH{1'b0}};
            assign split_second_wstrb_full = {(C_M_AXI_DATA_WIDTH/8){1'b0}};
            assign split_next_addr = {C_M_AXI_ADDR_WIDTH{1'b0}};
            assign read_issue_split_first = 1'b0;
            assign read_issue_split_second = 1'b0;
            assign read_issue_split_index = 2'b00;
            assign split_load_result = {`REG_DATA_WIDTH{1'b0}};
            assign split_pending_busy = 1'b0;
            assign split_second_valid = 1'b0;
            assign split_second_is_store = 1'b0;
            assign split_second_load_type = LOAD_TYPE_LW;
            assign split_second_store_size = MEM_SIZE_BYTE;
            assign split_second_rd_addr = {`REG_ADDR_WIDTH{1'b0}};
            assign split_second_mem_addr = {C_M_AXI_ADDR_WIDTH{1'b0}};
            assign split_second_mem_wdata = {`REG_DATA_WIDTH{1'b0}};
            assign split_second_mem_wmask = {(C_M_AXI_DATA_WIDTH/8){1'b0}};
            assign split_second_commit_id = {`COMMIT_ID_WIDTH{1'b0}};
            assign split_second_ticket_valid = 1'b0;
            assign split_second_orig_index = 2'b00;
            assign split_read_hold_valid = 1'b0;
            assign split_read_hold_data = 32'b0;
            assign split_read_hold_index = 2'b00;
        end
    endgenerate

    assign split_load_capture =
        normal_read_response && read_fifo_rd_allow && curr_split_second;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            split_load_valid_q <= 1'b0;
            split_load_ticket_valid_q <= 1'b0;
        end else begin
            // RREADY and new AR issuance are both blocked while this token is
            // live, so it exclusively owns the normal LSU writeback port.
            split_load_valid_q <= split_load_capture;
            if (split_load_capture) begin
                split_load_ticket_valid_q <= curr_ticket_valid;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (split_load_capture) begin
            split_load_first_data_q <= split_read_hold_data;
            split_load_second_data_q <= M_AXI_RDATA[31:0];
            split_load_index_q <= curr_split_index;
            split_load_type_q <= curr_load_type;
            split_load_rd_addr_q <= curr_rd_addr;
            split_load_commit_id_q <= curr_commit_id;
        end
    end

		    // 生成请求有效信号
		    assign read_req_valid      = valid_op && is_load_op;
	    assign write_req_valid     = valid_op && is_store_op;
	    assign write_addr_allow    = !write_fifo_full && !write_resp_full;
	    assign read_after_write_clear = !write_resp_pending && write_fifo_empty;
	    // 访存阻塞信号 - 简化为32位指令处理
	    assign mem_stall_o = (normal_req_mem && !int_assert_i && input_fifo_full) ||
                          atomic_stall;
	    assign mem_busy_o = write_req_valid || !write_fifo_empty ||
	                         write_resp_pending || atomic_busy ||
	                         split_req || split_pending_busy ||
                             split_load_valid_q;

    // Declare the read FIFO controls before the DTCM lookahead logic that
    // qualifies its fixed-latency completion token.
    wire read_fifo_wr_en;
    wire read_fifo_rd_en;

    // The in-tree DTCM controller returns a read exactly one cycle after an
    // accepted AR.  When no older read remains, publish that completion token
    // one cycle early from the AR handshake.  This preserves the live bypass
    // latency without putting the late RVALID on global dispatch control.
    wire dtcm_read_issue =
        normal_arvalid && M_AXI_ARREADY &&
        (effective_mem_addr_i[C_M_AXI_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
         HOT_CACHE_DTCM_TAG) &&
        !read_issue_split_first &&
        !read_issue_split_second &&
        (read_fifo_empty ||
         ((read_fifo_count == {{(FIFO_CNT_WIDTH-1){1'b0}}, 1'b1}) &&
          normal_read_response));
    // This is intentionally a narrow lookahead interface.  Its only consumer
    // registers it inside dispatch, placing the high-fanout timing source next
    // to HDU/issue control instead of in the LSU/interconnect region.
    assign reg_dtcm_bypass_lookahead_valid_o = dtcm_read_issue;
    assign reg_dtcm_bypass_lookahead_commit_id_o = effective_commit_id_i;

    // 写请求FIFO操作
    wire write_fifo_wr_en;
    wire write_fifo_data_wr_en;
    wire write_fifo_rd_en;

    // 读控制信号逻辑
    assign axi_rready = 1'b1;  // 始终保持读数据通道ready

	    // 读FIFO写入使能 - 当地址握手成功但数据未同时到达时，添加保护机制
	    assign normal_read_response = M_AXI_RVALID & normal_rready;
	    assign queued_read_response = normal_read_response & read_fifo_rd_allow;
    assign read_fifo_wr_en = (normal_arvalid & M_AXI_ARREADY) &
                             (~(M_AXI_RVALID | read_fifo_full) | read_fifo_rd_allow) &
                             read_fifo_wr_allow;

    // 读FIFO读取使能 - 当等待数据且数据到达时，添加保护机制
    assign read_fifo_rd_en = queued_read_response;

	    // FIFO 为空且 W 同拍握手时仍走直通；否则地址握手后缓存写数据。
	    // WVALID 不能等待 AWREADY，否则部分 AXI 从设备的 AW FIFO 满后会形成
	    // AWVALID=1/WVALID=0/AWREADY=0 的死锁。
	    assign write_fifo_wr_en = write_addr_fire &
	                              (!write_fifo_empty || !write_data_fire) &
	                              write_fifo_wr_allow;
	    assign write_fifo_data_wr_en = write_addr_fire & write_fifo_wr_allow;

    // 写FIFO读取使能 - 当FIFO非空且数据握手成功时，添加保护机制
    assign write_fifo_rd_en = write_fifo_rd_allow & normal_wvalid & M_AXI_WREADY;

    // FIFO操作码生成，使用位拼接整理
    assign read_fifo_op = {read_fifo_wr_en, read_fifo_rd_en};
	    assign write_fifo_op = {write_fifo_wr_en, write_fifo_rd_en};
	    assign write_addr_fire = normal_awvalid && M_AXI_AWREADY;
	    assign write_data_fire = normal_wvalid && M_AXI_WREADY;
	    assign write_resp_fire = M_AXI_BVALID && normal_bready;

    generate
        if (ENABLE_LSU_HOT_CACHE) begin : gen_lsu_hot_cache
            reg read_fifo0_hot_cacheable;
            reg read_fifo1_hot_cacheable;
            reg [HOT_CACHE_IDX_WIDTH-1:0] read_fifo0_hot_idx;
            reg [HOT_CACHE_IDX_WIDTH-1:0] read_fifo1_hot_idx;
            reg [HOT_CACHE_TAG_WIDTH-1:0] read_fifo0_hot_tag;
            reg [HOT_CACHE_TAG_WIDTH-1:0] read_fifo1_hot_tag;
            reg read_fifo0_hot_way;
            reg read_fifo1_hot_way;
            reg [HOT_CACHE_SETS-1:0] hot_victim_way;
            wire [C_M_AXI_DATA_WIDTH-1:0] hot_data_rdata;

            wire hot_req_cacheable =
                effective_mem_addr_i[C_M_AXI_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                HOT_CACHE_DTCM_TAG;
            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] hot_req_beat =
                effective_mem_addr_i[`DTCM_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH];
            // Build the metadata address from the compact live/queued/split
            // lanes directly.  The general effective-address mux also feeds
            // AXI and split payload generation; reusing it here made the
            // high-fanout input_fifo_empty state traverse that wide cone and
            // then return to dispatch conflict control.  input_fifo_count is
            // the equivalent local owner state, while queued/split addresses
            // are already registered payloads.
            wire store_meta_live_owner =
                input_fifo_count == {INPUT_FIFO_CNT_WIDTH{1'b0}};
            wire live_store_hot_cacheable =
                mem_addr_i[C_M_AXI_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                HOT_CACHE_DTCM_TAG;
            wire queued_store_hot_cacheable =
                input_fifo_rd_ptr ? input_fifo1_hot_cacheable :
                                    input_fifo0_hot_cacheable;
            wire split_store_hot_cacheable =
                split_second_mem_addr[
                    C_M_AXI_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                HOT_CACHE_DTCM_TAG;
            wire store_meta_cacheable =
                effective_from_split_second ? split_store_hot_cacheable :
                (store_meta_live_owner ? live_store_hot_cacheable :
                                         queued_store_hot_cacheable);
            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] live_store_meta_beat =
                mem_addr_i[`DTCM_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH];
            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] queued_store_meta_beat =
                input_fifo_rd_ptr ? input_fifo1_hot_beat :
                                    input_fifo0_hot_beat;
            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] split_store_meta_beat =
                split_second_mem_addr[
                    `DTCM_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH];
            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] store_meta_beat =
                effective_from_split_second ? split_store_meta_beat :
                (store_meta_live_owner ? live_store_meta_beat :
                                         queued_store_meta_beat);
            wire [HOT_CACHE_IDX_WIDTH-1:0] hot_req_idx;
            wire [HOT_CACHE_TAG_WIDTH-1:0] hot_req_tag;
            wire [HOT_CACHE_IDX_WIDTH-1:0] store_meta_idx;
            wire [HOT_CACHE_TAG_WIDTH-1:0] store_meta_tag;
            wire hot_req_way = (HOT_CACHE_WAYS == 2) ? lsu_hot_cache_way_i : 1'b0;
            wire hot_req_alloc_way =
                (HOT_CACHE_WAYS == 2) ? hot_victim_way[hot_req_idx] : 1'b0;
            wire store_meta_alloc_way =
                (HOT_CACHE_WAYS == 2) ? hot_victim_way[store_meta_idx] : 1'b0;
            wire [HOT_CACHE_ENTRY_WIDTH-1:0] hot_req_entry;

            if (HOT_CACHE_INDEX_BITS == 0) begin : gen_hot_single_entry_index
                assign hot_req_idx = {HOT_CACHE_IDX_WIDTH{1'b0}};
                assign hot_req_tag = hot_req_beat;
                assign store_meta_idx = {HOT_CACHE_IDX_WIDTH{1'b0}};
                assign store_meta_tag = store_meta_beat;
            end else begin : gen_hot_multi_entry_index
                assign hot_req_idx = hot_req_beat[HOT_CACHE_INDEX_BITS-1:0];
                assign hot_req_tag =
                    hot_req_beat[HOT_CACHE_OFFSET_BEAT_WIDTH-1:HOT_CACHE_INDEX_BITS];
                assign store_meta_idx =
                    store_meta_beat[HOT_CACHE_INDEX_BITS-1:0];
                assign store_meta_tag =
                    store_meta_beat[
                        HOT_CACHE_OFFSET_BEAT_WIDTH-1:HOT_CACHE_INDEX_BITS];
            end

            if (HOT_CACHE_WAYS == 1) begin : gen_hot_direct_entry
                assign hot_req_entry = hot_req_idx;
            end else if (HOT_CACHE_INDEX_BITS == 0) begin : gen_hot_two_way_single_set_entry
                assign hot_req_entry = hot_req_way;
            end else begin : gen_hot_two_way_multi_set_entry
                assign hot_req_entry = {hot_req_way, hot_req_idx};
            end

            wire hot_cache_can_serve =
                input_fifo_empty &&
                read_fifo_empty &&
                write_fifo_empty &&
                !atomic_busy &&
                !split_pending_busy &&
                !split_load_valid_q;
            // Dispatch supplies a registered, self-qualified load-hit token.
            // Do not rebuild its validity from the live request controls: that
            // creates a hot completion -> dispatch wakeup -> next AGU feedback
            // cone.  The architectural interrupt kill remains independent of
            // request qualification.  LSU-local queue/atomic/split state still
            // decides whether the token can complete now or must fall back to
            // the normal read.
            wire hot_load_dispatch_hit =
                lsu_hot_cache_hit_i && !int_assert_i && hot_cache_can_serve;
            wire curr_hot_cacheable =
                read_fifo_rd_ptr ? read_fifo1_hot_cacheable : read_fifo0_hot_cacheable;
            wire [HOT_CACHE_IDX_WIDTH-1:0] curr_hot_idx =
                read_fifo_rd_ptr ? read_fifo1_hot_idx : read_fifo0_hot_idx;
            wire [HOT_CACHE_TAG_WIDTH-1:0] curr_hot_tag =
                read_fifo_rd_ptr ? read_fifo1_hot_tag : read_fifo0_hot_tag;
            wire curr_hot_way =
                read_fifo_rd_ptr ? read_fifo1_hot_way : read_fifo0_hot_way;
            // Every valid store has a non-empty raw mask.  For RV32 only a
            // word store has a full raw mask, and only its misaligned first
            // half must be downgraded from allocate to clear.  Capture that
            // one-bit exception with the input request instead of rebuilding
            // generic split_req from the load-type/store-size mux on dequeue.
            // This keeps load split classification out of the store metadata
            // event returned to dispatch.
            wire hot_store_split_second =
                effective_from_split_second && split_second_is_store;
            wire live_store_mask_full = &mem_wmask_i;
            wire live_store_mask_any = |mem_wmask_i;
            wire queued_store_mask_full =
                input_fifo_rd_ptr ? input_fifo1_hot_mask_full :
                                    input_fifo0_hot_mask_full;
            wire queued_store_mask_any =
                input_fifo_rd_ptr ? input_fifo1_hot_mask_any :
                                    input_fifo0_hot_mask_any;
            wire live_store_split_word_first =
                ENABLE_MISALIGNED_DATA && !ENABLE_RV64 &&
                live_store_mask_full && (|mem_addr_i[1:0]);
            wire queued_store_split_word_first =
                input_fifo_rd_ptr ? input_fifo1_hot_split_word_first :
                                    input_fifo0_hot_split_word_first;
            wire store_split_word_first =
                store_meta_live_owner ? live_store_split_word_first :
                                        queued_store_split_word_first;
            wire nonsplit_store_mask_full =
                store_meta_live_owner ? live_store_mask_full :
                                        queued_store_mask_full;
            wire nonsplit_store_mask_any =
                store_meta_live_owner ? live_store_mask_any :
                                        queued_store_mask_any;
            wire hot_store_nonsplit_full =
                !store_split_word_first && nonsplit_store_mask_full;
            wire hot_store_nonsplit_any = nonsplit_store_mask_any;

            // Form the split-second lane explicitly from its registered
            // address/class token.  The normal lane covers live, queued and
            // split-first stores, whose owner and mask reductions are also
            // evaluated before this narrow selection.
            wire hot_store_split_second_req =
                write_addr_fire &&
                hot_store_split_second &&
                split_store_hot_cacheable &&
                !(atomic_req || atomic_busy);
            wire hot_store_nonsplit_req =
                write_addr_fire &&
                !effective_from_split_second &&
                (store_meta_live_owner ? live_store_hot_cacheable :
                                         queued_store_hot_cacheable) &&
                !(atomic_req || atomic_busy);
            wire hot_store_clear_req =
                hot_store_split_second_req ||
                (hot_store_nonsplit_req &&
                 hot_store_nonsplit_any &&
                 !hot_store_nonsplit_full);
            wire hot_store_alloc_req =
                hot_store_nonsplit_req && hot_store_nonsplit_full;
            wire hot_store_meta_req =
                hot_store_split_second_req ||
                (hot_store_nonsplit_req && hot_store_nonsplit_any);
            // read_fifo*_hot_cacheable is written only for a non-split read.
            // Keep that compact eligibility bit as the sole fill classifier
            // at response time; rechecking the split payload here lets the
            // load-type/split-decode cone feed the metadata event returned to
            // dispatch even though those terms are implied by the token.
            wire hot_fill_req =
                queued_read_response && curr_hot_cacheable;
            wire hot_wr_store = hot_store_alloc_req;
            wire hot_wr_fill = hot_fill_req && !hot_store_clear_req && !hot_wr_store;
            wire hot_wr_en = hot_wr_fill || hot_wr_store;
            wire [HOT_CACHE_IDX_WIDTH-1:0] hot_wr_idx =
                hot_wr_store ? store_meta_idx : curr_hot_idx;
            wire [HOT_CACHE_TAG_WIDTH-1:0] hot_wr_tag =
                hot_wr_store ? store_meta_tag : curr_hot_tag;
            wire hot_wr_way =
                hot_wr_store ? store_meta_alloc_way : curr_hot_way;
            wire [HOT_CACHE_ENTRY_WIDTH-1:0] hot_wr_entry;
            wire [C_M_AXI_DATA_WIDTH-1:0] hot_wr_data =
                hot_wr_store ? effective_mem_wdata_bus : M_AXI_RDATA;
            wire hot_mem_wr_en = hot_wr_en && !(atomic_req || atomic_busy);
            wire [HOT_CACHE_OFFSET_BEAT_WIDTH-1:0] hot_wr_beat;


            if (HOT_CACHE_WAYS == 1) begin : gen_hot_wr_direct_entry
                assign hot_wr_entry = hot_wr_idx;
            end else if (HOT_CACHE_INDEX_BITS == 0) begin : gen_hot_wr_two_way_single_set_entry
                assign hot_wr_entry = hot_wr_way;
            end else begin : gen_hot_wr_two_way_multi_set_entry
                assign hot_wr_entry = {hot_wr_way, hot_wr_idx};
            end

            if (HOT_CACHE_INDEX_BITS == 0) begin : gen_hot_wr_single_beat
                assign hot_wr_beat = hot_wr_tag;
            end else begin : gen_hot_wr_multi_beat
                assign hot_wr_beat = {hot_wr_tag, hot_wr_idx[HOT_CACHE_INDEX_BITS-1:0]};
            end

            assign lsu_hot_cache_hit = hot_load_dispatch_hit;
            assign lsu_hot_cache_rdata = hot_data_rdata;
            assign lsu_hot_cache_ready_o = hot_cache_can_serve;
            // Publish the metadata event from the compact store/fill classes,
            // independently of the replicated byte-RAM write enables.  This
            // is algebraically identical to hot_mem_wr_en || clear: stores
            // are represented by hot_store_meta_req, while an eligible fill
            // is the only remaining data-RAM write class.
            assign lsu_hot_cache_meta_valid_o =
                hot_store_meta_req ||
                (hot_fill_req && !(atomic_req || atomic_busy));
            assign lsu_hot_cache_meta_addr_o =
                hot_store_meta_req ?
                {HOT_CACHE_DTCM_TAG, store_meta_beat,
                 {BUS_BYTE_IDX_WIDTH{1'b0}}} :
                {HOT_CACHE_DTCM_TAG, hot_wr_beat, {BUS_BYTE_IDX_WIDTH{1'b0}}};
            assign lsu_hot_cache_meta_way_o =
                hot_store_clear_req ? 1'b0 : hot_wr_way;
            assign lsu_hot_cache_meta_clear_o =
                atomic_req || atomic_busy || hot_store_clear_req;
            // A simultaneous store mutation owns the single architectural
            // metadata event and suppresses a fill data write.  Preserve that
            // priority explicitly while keeping all four beat payloads out of
            // the owner mux used by lsu_hot_cache_meta_addr_o.
            assign lsu_hot_cache_meta_live_store_valid_o =
                hot_store_nonsplit_req && store_meta_live_owner &&
                hot_store_nonsplit_any;
            assign lsu_hot_cache_meta_live_store_beat_o =
                live_store_meta_beat;
            assign lsu_hot_cache_meta_queued_store_valid_o =
                hot_store_nonsplit_req && !store_meta_live_owner &&
                hot_store_nonsplit_any;
            assign lsu_hot_cache_meta_queued_store_beat_o =
                queued_store_meta_beat;
            assign lsu_hot_cache_meta_split_store_valid_o =
                hot_store_split_second_req;
            assign lsu_hot_cache_meta_split_store_beat_o =
                split_store_meta_beat;
            assign lsu_hot_cache_meta_fill_valid_o =
                !hot_store_meta_req && hot_fill_req &&
                !(atomic_req || atomic_busy);
            // Do not use hot_wr_beat here: that data-RAM write address still
            // carries the store/fill priority mux.  A fill always owns the
            // already-registered response FIFO tag and index directly.
            if (HOT_CACHE_INDEX_BITS == 0) begin : gen_meta_fill_single_beat
                assign lsu_hot_cache_meta_fill_beat_o = curr_hot_tag;
            end else begin : gen_meta_fill_multi_beat
                assign lsu_hot_cache_meta_fill_beat_o =
                    {curr_hot_tag,
                     curr_hot_idx[HOT_CACHE_INDEX_BITS-1:0]};
            end

            always_ff @(posedge clk) begin
                if (read_fifo_wr_en) begin
                    if (read_fifo_wr_ptr) begin
                        read_fifo1_hot_cacheable <= hot_req_cacheable &&
                                                    !split_req &&
                                                    !effective_from_split_second;
                        read_fifo1_hot_idx <= hot_req_idx;
                        read_fifo1_hot_tag <= hot_req_tag;
                        read_fifo1_hot_way <= hot_req_alloc_way;
                    end else begin
                        read_fifo0_hot_cacheable <= hot_req_cacheable &&
                                                    !split_req &&
                                                    !effective_from_split_second;
                        read_fifo0_hot_idx <= hot_req_idx;
                        read_fifo0_hot_tag <= hot_req_tag;
                        read_fifo0_hot_way <= hot_req_alloc_way;
                    end
                end
            end


            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    hot_victim_way <= {HOT_CACHE_SETS{1'b0}};
                end else if (HOT_CACHE_WAYS == 2) begin
                    if (hot_mem_wr_en) begin
                        hot_victim_way[hot_wr_idx] <= ~hot_wr_way;
                    end else if (hot_load_dispatch_hit) begin
                        hot_victim_way[hot_req_idx] <= ~hot_req_way;
                    end
                end
            end

            genvar hot_byte_g;
            for (hot_byte_g = 0; hot_byte_g < BUS_BYTES; hot_byte_g = hot_byte_g + 1) begin : gen_hot_data_byte
                (* ram_style = "distributed" *)
                reg [7:0] hot_data_byte [0:HOT_CACHE_DEPTH-1];

                assign hot_data_rdata[hot_byte_g*8+:8] = hot_data_byte[hot_req_entry];

                always_ff @(posedge clk) begin
                    if (hot_mem_wr_en) begin
                        hot_data_byte[hot_wr_entry] <= hot_wr_data[hot_byte_g*8+:8];
                    end
                end
            end
        end else begin : gen_no_lsu_hot_cache
            assign lsu_hot_cache_hit = 1'b0;
            assign lsu_hot_cache_rdata = {C_M_AXI_DATA_WIDTH{1'b0}};
            assign lsu_hot_cache_ready_o = 1'b0;
            assign lsu_hot_cache_meta_valid_o = 1'b0;
            assign lsu_hot_cache_meta_addr_o = {C_M_AXI_ADDR_WIDTH{1'b0}};
            assign lsu_hot_cache_meta_way_o = 1'b0;
            assign lsu_hot_cache_meta_clear_o = 1'b0;
            assign lsu_hot_cache_meta_live_store_valid_o = 1'b0;
            assign lsu_hot_cache_meta_live_store_beat_o =
                {HOT_CACHE_OFFSET_BEAT_WIDTH{1'b0}};
            assign lsu_hot_cache_meta_queued_store_valid_o = 1'b0;
            assign lsu_hot_cache_meta_queued_store_beat_o =
                {HOT_CACHE_OFFSET_BEAT_WIDTH{1'b0}};
            assign lsu_hot_cache_meta_split_store_valid_o = 1'b0;
            assign lsu_hot_cache_meta_split_store_beat_o =
                {HOT_CACHE_OFFSET_BEAT_WIDTH{1'b0}};
            assign lsu_hot_cache_meta_fill_valid_o = 1'b0;
            assign lsu_hot_cache_meta_fill_beat_o =
                {HOT_CACHE_OFFSET_BEAT_WIDTH{1'b0}};
        end
    endgenerate

    // Each call is inlined on its own source: normal AXI data never passes
    // through a hot-data mux (or vice versa) before the lane selection.
    function automatic [`REG_DATA_WIDTH-1:0] format_rv32_shallow_load(
        input logic [31:0] data_i,
        input logic [1:0] index_i,
        input logic [2:0] load_type_i
    );
        logic [7:0] byte_lane;
        logic [15:0] half_lane;
        logic [31:0] word_lane;
        begin
            unique case (index_i)
                2'd0: byte_lane = data_i[7:0];
                2'd1: byte_lane = data_i[15:8];
                2'd2: byte_lane = data_i[23:16];
                default: byte_lane = data_i[31:24];
            endcase
            unique case (index_i)
                2'd0: half_lane = data_i[15:0];
                2'd1: half_lane = data_i[23:8];
                2'd2: half_lane = data_i[31:16];
                default: half_lane = {8'b0, data_i[31:24]};
            endcase
            unique case (index_i)
                2'd0: word_lane = data_i;
                2'd1: word_lane = {8'b0, data_i[31:8]};
                2'd2: word_lane = {16'b0, data_i[31:16]};
                default: word_lane = {24'b0, data_i[31:24]};
            endcase
            unique case (load_type_i)
                LOAD_TYPE_LB:
                    format_rv32_shallow_load =
                        {{(`REG_DATA_WIDTH-8){byte_lane[7]}}, byte_lane};
                LOAD_TYPE_LH:
                    format_rv32_shallow_load =
                        {{(`REG_DATA_WIDTH-16){half_lane[15]}}, half_lane};
                LOAD_TYPE_LW:
                    format_rv32_shallow_load =
                        {{(`REG_DATA_WIDTH-32){word_lane[31]}}, word_lane};
                LOAD_TYPE_LBU:
                    format_rv32_shallow_load =
                        {{(`REG_DATA_WIDTH-8){1'b0}}, byte_lane};
                LOAD_TYPE_LHU:
                    format_rv32_shallow_load =
                        {{(`REG_DATA_WIDTH-16){1'b0}}, half_lane};
                default: format_rv32_shallow_load = `ZeroWord;
            endcase
        end
    endfunction

    function automatic [63:0] format_rv64_shallow_load(
        input logic [63:0] data_i,
        input logic [2:0] index_i,
        input logic [2:0] load_type_i
    );
        logic [63:0] lane_data;
        begin
            // Constant shifts selected by a small case infer the same shallow
            // mux structure as explicit slices without a variable shifter.
            unique case (index_i)
                3'd0: lane_data = data_i;
                3'd1: lane_data = data_i >> 6'd8;
                3'd2: lane_data = data_i >> 6'd16;
                3'd3: lane_data = data_i >> 6'd24;
                3'd4: lane_data = data_i >> 6'd32;
                3'd5: lane_data = data_i >> 6'd40;
                3'd6: lane_data = data_i >> 6'd48;
                default: lane_data = data_i >> 6'd56;
            endcase
            unique case (load_type_i)
                LOAD_TYPE_LB:
                    format_rv64_shallow_load =
                        {{56{lane_data[7]}}, lane_data[7:0]};
                LOAD_TYPE_LH:
                    format_rv64_shallow_load =
                        {{48{lane_data[15]}}, lane_data[15:0]};
                LOAD_TYPE_LW:
                    format_rv64_shallow_load =
                        {{32{lane_data[31]}}, lane_data[31:0]};
                LOAD_TYPE_LBU:
                    format_rv64_shallow_load = {56'b0, lane_data[7:0]};
                LOAD_TYPE_LHU:
                    format_rv64_shallow_load = {48'b0, lane_data[15:0]};
                LOAD_TYPE_LWU:
                    format_rv64_shallow_load = {32'b0, lane_data[31:0]};
                LOAD_TYPE_LD:
                    format_rv64_shallow_load = lane_data;
                default: format_rv64_shallow_load = 64'b0;
            endcase
        end
    endfunction

    wire [`REG_DATA_WIDTH-1:0] normal_load_data;
    wire [`REG_DATA_WIDTH-1:0] hot_load_data;
    generate
        if (ENABLE_RV64) begin : gen_rv64_shallow_load_data
            assign normal_load_data =
                format_rv64_shallow_load(M_AXI_RDATA[63:0],
                                          curr_mem_addr_index,
                                          curr_load_type);
            assign hot_load_data =
                format_rv64_shallow_load(lsu_hot_cache_rdata[63:0],
                                          mem_addr_index,
                                          effective_load_type_i);
        end else begin : gen_rv32_shallow_load_data
            assign normal_load_data =
                format_rv32_shallow_load(M_AXI_RDATA[31:0],
                                          curr_mem_addr_index[1:0],
                                          curr_load_type);
            assign hot_load_data =
                format_rv32_shallow_load(lsu_hot_cache_rdata[31:0],
                                          mem_addr_index[1:0],
                                          effective_load_type_i);
        end
    endgenerate

    wire normal_nonsplit_load_response =
        normal_read_response && !curr_split_first && !curr_split_second;
    wire reg_write_valid_set =
        normal_nonsplit_load_response || split_load_valid_q ||
        lsu_hot_cache_hit;
    wire reg_write_valid_nxt = reg_write_valid_set;
    // Qualify a zero-latency hot result at its source so downstream timing
    // isolation can keep its metadata path separate from AXI-backed results.
    assign reg_hot_we_o = lsu_hot_cache_hit;
    assign reg_hot_waddr_o = effective_rd_addr_i;
    assign hot_commit_id_o = effective_commit_id_i;
    assign hot_ticket_valid_o = lsu_hot_cache_hit &&
                                effective_ticket_valid_i;

    wire [`REG_ADDR_WIDTH-1:0] pending_wb_rd_addr =
        split_load_valid_q ? split_load_rd_addr_q : curr_rd_addr;
    wire [`COMMIT_ID_WIDTH-1:0] pending_wb_commit_id =
        split_load_valid_q ? split_load_commit_id_q : curr_commit_id;
    wire pending_wb_ticket_valid =
        split_load_valid_q ? split_load_ticket_valid_q : curr_ticket_valid;
    wire [`REG_ADDR_WIDTH-1:0] wb_rd_addr =
        lsu_hot_cache_hit ? effective_rd_addr_i : pending_wb_rd_addr;
    wire [`COMMIT_ID_WIDTH-1:0] wb_commit_id =
        lsu_hot_cache_hit ? effective_commit_id_i : pending_wb_commit_id;

    logic [`REG_DATA_WIDTH-1:0] current_reg_wdata;
    always_comb begin
        if (lsu_hot_cache_hit) begin
            current_reg_wdata = hot_load_data;
        end else if (split_load_valid_q) begin
            current_reg_wdata = split_load_result;
        end else begin
            current_reg_wdata = normal_load_data;
        end
    end

	    // 从FIFO获取或直接使用的写数据 - 使用effective信号
	    wire [`REG_DATA_WIDTH-1:0] write_fifo_data_rd =
        write_fifo_rd_ptr ? write_fifo1_data : write_fifo0_data;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] write_fifo_strb_rd =
        write_fifo_rd_ptr ? write_fifo1_strb : write_fifo0_strb;
    wire [`REG_DATA_WIDTH-1:0] mem_wdata_out =
        !write_fifo_empty ? write_fifo_data_rd : effective_mem_wdata_bus;
    wire [C_M_AXI_DATA_WIDTH/8-1:0] mem_wmask_out =
        !write_fifo_empty ? write_fifo_strb_rd : effective_mem_wmask_bus;

    always_ff @(posedge clk) begin
        if (input_fifo_wr_en) begin
            if (input_fifo_wr_ptr) begin
                input_fifo1_load_type <= mem_load_type_i;
                input_fifo1_store_size <= mem_store_size_i;
                input_fifo1_is_store  <= mem_op_store_i;
                input_fifo1_rd_addr   <= COMPACT_STAGE3_WADDR ?
                                         `ZeroReg : rd_addr_i;
                input_fifo1_mem_addr  <= mem_addr_i;
                input_fifo1_hot_cacheable <=
                    mem_addr_i[C_M_AXI_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                    HOT_CACHE_DTCM_TAG;
                input_fifo1_hot_beat <=
                    mem_addr_i[`DTCM_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH];
                input_fifo1_hot_mask_full <= &mem_wmask_i;
                input_fifo1_hot_mask_any <= |mem_wmask_i;
                input_fifo1_hot_split_word_first <=
                    ENABLE_MISALIGNED_DATA && !ENABLE_RV64 &&
                    (&mem_wmask_i) && (|mem_addr_i[1:0]);
                input_fifo1_mem_wdata <= mem_wdata_i;
                input_fifo1_mem_wmask <= mem_wmask_i;
                input_fifo1_commit_id <= commit_id_i;
                input_fifo1_ticket_valid <= stage3_ticket_valid_i;
            end else begin
                input_fifo0_load_type <= mem_load_type_i;
                input_fifo0_store_size <= mem_store_size_i;
                input_fifo0_is_store  <= mem_op_store_i;
                input_fifo0_rd_addr   <= COMPACT_STAGE3_WADDR ?
                                         `ZeroReg : rd_addr_i;
                input_fifo0_mem_addr  <= mem_addr_i;
                input_fifo0_hot_cacheable <=
                    mem_addr_i[C_M_AXI_ADDR_WIDTH-1:`DTCM_ADDR_WIDTH] ==
                    HOT_CACHE_DTCM_TAG;
                input_fifo0_hot_beat <=
                    mem_addr_i[`DTCM_ADDR_WIDTH-1:BUS_BYTE_IDX_WIDTH];
                input_fifo0_hot_mask_full <= &mem_wmask_i;
                input_fifo0_hot_mask_any <= |mem_wmask_i;
                input_fifo0_hot_split_word_first <=
                    ENABLE_MISALIGNED_DATA && !ENABLE_RV64 &&
                    (&mem_wmask_i) && (|mem_addr_i[1:0]);
                input_fifo0_mem_wdata <= mem_wdata_i;
                input_fifo0_mem_wmask <= mem_wmask_i;
                input_fifo0_commit_id <= commit_id_i;
                input_fifo0_ticket_valid <= stage3_ticket_valid_i;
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
                read_fifo1_ticket_valid   <= effective_ticket_valid_i;
            end else begin
                read_fifo0_load_type      <= effective_load_type_i;
                read_fifo0_rd_addr        <= effective_rd_addr_i;
                read_fifo0_mem_addr_index <= mem_addr_index;
                read_fifo0_commit_id      <= effective_commit_id_i;
                read_fifo0_ticket_valid   <= effective_ticket_valid_i;
            end
        end
    end

    generate
        if (ENABLE_MISALIGNED_DATA) begin : gen_misaligned_read_fifo_split_meta
            reg read_fifo0_split_first;
            reg read_fifo1_split_first;
            reg read_fifo0_split_second;
            reg read_fifo1_split_second;
            reg [1:0] read_fifo0_split_index;
            reg [1:0] read_fifo1_split_index;

            always_ff @(posedge clk) begin
                if (read_fifo_wr_en) begin
                    if (read_fifo_wr_ptr) begin
                        read_fifo1_split_first  <= read_issue_split_first;
                        read_fifo1_split_second <= read_issue_split_second;
                        read_fifo1_split_index  <= read_issue_split_index;
                    end else begin
                        read_fifo0_split_first  <= read_issue_split_first;
                        read_fifo0_split_second <= read_issue_split_second;
                        read_fifo0_split_index  <= read_issue_split_index;
                    end
                end
            end

            assign curr_split_first =
                read_fifo_rd_ptr ? read_fifo1_split_first : read_fifo0_split_first;
            assign curr_split_second =
                read_fifo_rd_ptr ? read_fifo1_split_second : read_fifo0_split_second;
            assign curr_split_index =
                read_fifo_rd_ptr ? read_fifo1_split_index : read_fifo0_split_index;
        end else begin : gen_no_misaligned_read_fifo_split_meta
            assign curr_split_first = 1'b0;
            assign curr_split_second = 1'b0;
            assign curr_split_index = 2'b00;
        end
    endgenerate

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
        if (write_fifo_data_wr_en) begin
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

    generate
        if (ENABLE_A) begin : gen_atomic_path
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
            reg                          amo_ticket_valid;
            reg                          reservation_valid;
            reg [C_M_AXI_ADDR_WIDTH-1:0] reservation_addr;

	        wire normal_path_idle =
	            input_fifo_empty && read_fifo_empty && write_fifo_empty &&
	            !write_resp_pending && !split_pending_busy &&
                !split_load_valid_q;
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

            if (ENABLE_RV64) begin : gen_amo_d_hold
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

            wire [31:0] amo_old_w;
            if (ENABLE_RV64) begin : gen_rv64_amo_word_select
                assign amo_old_w = amo_addr[2] ? M_AXI_RDATA[63:32] : M_AXI_RDATA[31:0];
            end else begin : gen_rv32_amo_word_select
                assign amo_old_w = M_AXI_RDATA[31:0];
            end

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
            if (ENABLE_RV64) begin : gen_rv64_amo_values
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

	        always_ff @(posedge clk) begin
	            if (amo_idle_accept) begin
                    amo_op <= mem_amo_op_i;
                    amo_reg_we <= (rd_addr_i != `ZeroReg);
                    amo_addr <= mem_addr_i;
                    amo_rs2_data <= mem_wdata_i;
                    amo_store_data <= mem_wdata_i;
                    amo_wmask <= mem_wmask_i;
                    amo_rd_addr <= COMPACT_STAGE3_WADDR ?
                                   `ZeroReg : rd_addr_i;
                    amo_commit_id <= commit_id_i;
                    amo_ticket_valid <= stage3_ticket_valid_i;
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
	        assign normal_wvalid  = (((write_req_valid && write_addr_allow &&
	                                   write_fifo_empty) ||
	                                  !write_fifo_empty) && !amo_bus_active);
	        assign normal_arvalid = read_req_valid && !read_fifo_full &&
	                                    read_after_write_clear && !lsu_hot_cache_hit &&
	                                    !amo_bus_active && !split_load_valid_q &&
                                        (effective_from_split_second ||
                                         !split_pending_busy);
            assign normal_bready = axi_bready && !amo_bus_active;
            assign normal_rready = axi_rready && !amo_bus_active &&
                                   !split_load_valid_q;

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
		    assign reg_pending_waddr_o =
		        (amo_state == AMO_DONE) ? amo_rd_addr : pending_wb_rd_addr;
		    assign pending_commit_id_o =
		        (amo_state == AMO_DONE) ? amo_commit_id : pending_wb_commit_id;
		    assign pending_ticket_valid_o =
		        (amo_state == AMO_DONE) ? amo_ticket_valid :
		                                  pending_wb_ticket_valid;
		    assign reg_waddr_o   = (amo_state == AMO_DONE) ? amo_rd_addr : wb_rd_addr;
		    assign commit_id_o   = (amo_state == AMO_DONE) ? amo_commit_id : wb_commit_id;
        end else begin : gen_no_atomic_path
	        assign atomic_busy = 1'b0;
	        assign atomic_stall = 1'b0;

	        assign axi_bready = 1'b1;

	        assign normal_awvalid = write_req_valid && write_addr_allow;
	        assign normal_wvalid  = (write_req_valid && write_addr_allow &&
	                                 write_fifo_empty) ||
	                                !write_fifo_empty;
	        assign normal_arvalid = read_req_valid && !read_fifo_full &&
	                                read_after_write_clear && !lsu_hot_cache_hit &&
                                    !split_load_valid_q &&
                                    (effective_from_split_second ||
                                     !split_pending_busy);
	        assign normal_bready = axi_bready;
	        assign normal_rready = axi_rready && !split_load_valid_q;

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
		    assign reg_pending_waddr_o = pending_wb_rd_addr;
		    assign pending_commit_id_o = pending_wb_commit_id;
		    assign pending_ticket_valid_o = pending_wb_ticket_valid;
		    assign reg_waddr_o   = wb_rd_addr;
		    assign commit_id_o   = wb_commit_id;
        end
    endgenerate


	endmodule
