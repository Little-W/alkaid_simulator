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

// IFU AXI4-Full 取指主机模块
// 功能：
//   1. 支持最多 2 笔在途（outstanding）AXI 读请求与 2 项指令响应缓存；
//   2. 通过批次号（arid_reg / live_arid）和单拍延迟清理标志（fifo_cleanup_pending_q）
//      过滤跳转冲刷后仍返回的旧路径 AXI 响应，避免跳转控制进入宽 FIFO 写使能关键路径；
//   3. 将原独立维护的 2 项地址 FIFO 与 2 项指令地址 FIFO 合并为统一 4 项 pc_ring，
//      同时按参数隔离定宽遗留 BPU 所需的直接目标预计算与 JALR 命中元数据。
`default_nettype none

module ifu_axi_master #(
    parameter int ID_WIDTH             = 2,    // AXI 事务 ID 位宽（兼作请求批次号）
    parameter int C_M_AXI_ADDR_WIDTH   = 32,   // AXI 地址总线位宽
    parameter int C_M_AXI_DATA_WIDTH   = 32,   // AXI 数据总线位宽
    parameter bit ENABLE_C             = 1'b0, // 使能 RVC 压缩指令（影响 PC 最低有效位裁剪）
    parameter bit ENABLE_DIRECT_TARGET = 1'b1, // 使能响应侧直接跳转目标预计算与缓存
    parameter bit ENABLE_JALR_META     = 1'b1, // 使能地址环低位复用保存 JALR 命中元数据
    parameter bit ENABLE_MMU_SV39      = 1'b0  // 使能 Sv39 MMU 取指地址翻译与异常注入
) (
    // 时钟与异步低有效复位
    input  wire                        clk,
    input  wire                        rst_n,

    // 流水线控制输入与错误状态输出
    input  wire                        stall_axi_i,        // 下游停顿或阻塞取指标志
    input  wire                        jump_flag_i,        // 跳转冲刷标志（推进批次号）
    input  wire [`INST_ADDR_WIDTH-1:0] pc_i,               // 当前取指 PC
    output wire                        read_resp_error_o,  // 粘滞 AXI 读响应错误标志

    // 指令输出与背压接口
    output wire [`INST_DATA_WIDTH-1:0] inst_data_o,        // 取出的 32 位指令字
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,        // 对应指令 PC
    output wire [`INST_ADDR_WIDTH-1:0] direct_target_o,    // 预计算的直接跳转/分支目标地址
    input  wire                        jalr_request_hit_i, // 请求拍的 JALR 预测命中标志
    output wire                        jalr_hit_meta_o,    // 随指令返回的 JALR 命中标志
    output wire                        inst_valid_o,       // 输出指令有效标志
    output wire                        pc_stall_o,         // 反馈给 IFetch 的 PC 停顿信号

    // Sv39 MMU 取指翻译响应与异常注入接口（ENABLE_MMU_SV39=1 生效）
    input  wire                        mmu_sfence_busy_i,      // MMU SFENCE.VMA 冲刷忙标志
    input  wire                        mmu_stall_i,            // MMU TLB 缺失/PTW 停顿标志
    input  wire                        mmu_resp_valid_i,       // MMU 取指翻译响应有效
    input  wire [55:0]                 mmu_resp_pa_i,          // MMU 翻译后 56 位物理地址
    input  wire                        mmu_resp_fault_i,       // MMU 取指异常标志
    input  wire [3:0]                  mmu_resp_fault_cause_i, // MMU 取指异常原因（12/1）
    output wire                        axi_buf_full_o,         // AXI 缓冲满信号（无组合环，供 MMU 请求门控）
    output wire                        fault_hold_o,           // 已锁存/已注入取指异常保持标志
    output wire                        inst_fault_valid_o,     // 注入的取指异常有效标志
    output wire                        inst_fault_is_access_o, // 1=取指访问异常(1)，0=取指页异常(12)

    // 同步给分支预测器本地元数据 FIFO 的指针与状态信号
    output wire                        meta_addr_push_o,
    output wire                        meta_addr_push_ptr_o,
    output wire                        meta_addr_rd_ptr_o,
    output wire                        meta_inst_push_o,
    output wire                        meta_inst_wr_ptr_o,
    output wire                        meta_inst_rd_ptr_o,
    output wire                        meta_inst_fifo_empty_o,

    // AXI4-Full 读地址通道
    output wire [ID_WIDTH-1:0]           M_AXI_ARID,
    output wire [C_M_AXI_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [7:0]                    M_AXI_ARLEN,
    output wire [2:0]                    M_AXI_ARSIZE,
    output wire [1:0]                    M_AXI_ARBURST,
    output wire                          M_AXI_ARLOCK,
    output wire [3:0]                    M_AXI_ARCACHE,
    output wire [2:0]                    M_AXI_ARPROT,
    output wire [3:0]                    M_AXI_ARQOS,
    output wire                          M_AXI_ARVALID,
    input  wire                          M_AXI_ARREADY,

    // AXI4-Full 读数据通道
    input  wire [ID_WIDTH-1:0]           M_AXI_RID,
    input  wire [C_M_AXI_DATA_WIDTH-1:0] M_AXI_RDATA,
    input  wire [1:0]                    M_AXI_RRESP,
    input  wire                          M_AXI_RLAST,
    input  wire                          M_AXI_RVALID,
    output wire                          M_AXI_RREADY
);

    // 内部深度与位宽派生参数
    localparam int ADDR_FIFO_DEPTH    = 2;
    localparam int INST_FIFO_DEPTH    = 2;
    localparam int REQ_ID_FIFO_DEPTH  = 2;
    localparam int PC_RING_DEPTH      = ADDR_FIFO_DEPTH + INST_FIFO_DEPTH; // 4 项合并地址环
    localparam int INSTS_PER_AXI_BEAT = C_M_AXI_DATA_WIDTH / `INST_DATA_WIDTH;
    localparam int AXI_ARSIZE_INT     = $clog2(C_M_AXI_DATA_WIDTH / 8);
    // 启用 JALR 元数据时保留完整 PC 位宽（位 0 存 JALR 命中）；否则裁剪恒零 PC 低位
    localparam int PC_RING_LSB        = ENABLE_JALR_META ? 0 : (ENABLE_C ? 1 : 2);
    localparam int PC_RING_WIDTH      = `INST_ADDR_WIDTH - PC_RING_LSB;

    // 内部状态寄存器
    logic                error_reg;
    logic [ID_WIDTH-1:0] arid_reg;
    logic                fifo_cleanup_pending_q;

    // 合并 4 项 PC 环形缓存（替代原 2 项 addr_fifo + 2 项 inst_fifo_addr）
    // 不变量：
    //   (ring_wr_ptr   - ring_resp_ptr) mod 4 == addr_fifo_count（在途 AXI 请求数，0..2）
    //   (ring_resp_ptr - ring_out_ptr)  mod 4 == inst_fifo_count（已缓存响应数，0..2）
    // 因此当 inst_fifo 为空时 ring_out_ptr == ring_resp_ptr，可直接读出当前响应 PC，无需输出 32 位选择器
    logic [PC_RING_WIDTH-1:0] pc_ring [0:PC_RING_DEPTH-1];
    logic [1:0]               ring_wr_ptr;
    logic [1:0]               ring_resp_ptr;
    logic [1:0]               ring_out_ptr;
    logic [1:0]               addr_fifo_count;

    // 2 项指令数据 FIFO（缓存下游 stall 期间到达的 AXI 指令字）
    logic [`INST_DATA_WIDTH-1:0] inst_fifo_rd_data;
    logic                        inst_rd_ptr;
    logic                        inst_wr_ptr;
    logic [1:0]                  inst_fifo_count;

    // 2 项在途请求批次 ID FIFO（按 AXI 握手顺序退休旧批次响应）
    logic [ID_WIDTH-1:0] req_id_fifo_0_q;
    logic [ID_WIDTH-1:0] req_id_fifo_1_q;
    logic [ID_WIDTH-1:0] req_id_fifo_top;
    logic                req_id_rd_ptr;
    logic                req_id_wr_ptr;
    logic [1:0]          req_id_fifo_count;

    // 经单拍延迟清理屏蔽后的实时指针与计数
    logic [1:0] ring_wr_ptr_live;
    logic [1:0] ring_resp_ptr_live;
    logic [1:0] ring_out_ptr_live;
    logic [1:0] addr_fifo_count_live;
    logic       inst_rd_ptr_live;
    logic       inst_wr_ptr_live;
    logic [1:0] inst_fifo_count_live;

    assign ring_wr_ptr_live     = fifo_cleanup_pending_q ? 2'd0 : ring_wr_ptr;
    assign ring_resp_ptr_live   = fifo_cleanup_pending_q ? 2'd0 : ring_resp_ptr;
    assign ring_out_ptr_live    = fifo_cleanup_pending_q ? 2'd0 : ring_out_ptr;
    assign addr_fifo_count_live = fifo_cleanup_pending_q ? 2'd0 : addr_fifo_count;
    assign inst_rd_ptr_live     = fifo_cleanup_pending_q ? 1'b0 : inst_rd_ptr;
    assign inst_wr_ptr_live     = fifo_cleanup_pending_q ? 1'b0 : inst_wr_ptr;
    assign inst_fifo_count_live = fifo_cleanup_pending_q ? 2'd0 : inst_fifo_count;

    // 各 FIFO 空/满状态
    logic addr_fifo_empty;
    logic addr_fifo_full;
    logic inst_fifo_empty;
    logic inst_fifo_full;
    logic req_id_fifo_empty;
    logic req_id_fifo_full;

    assign addr_fifo_empty   = (addr_fifo_count_live == 2'd0);
    assign addr_fifo_full    = (addr_fifo_count_live == 2'd2);
    assign inst_fifo_empty   = (inst_fifo_count_live == 2'd0);
    assign inst_fifo_full    = (inst_fifo_count_live == 2'd2);
    assign req_id_fifo_empty = (req_id_fifo_count == 2'd0);
    assign req_id_fifo_full  = (req_id_fifo_count == 2'd2);
    assign req_id_fifo_top   = req_id_rd_ptr ? req_id_fifo_1_q : req_id_fifo_0_q;

    // AXI 响应握手与批次过滤
    logic                resp_accept;
    logic                read_hsked;
    logic [ID_WIDTH-1:0] live_arid;
    logic                resp_batch_match;
    logic                valid_resp;

    assign resp_accept      = M_AXI_RVALID && M_AXI_RREADY;
    assign read_hsked       = resp_accept && !M_AXI_RRESP[1];
    assign live_arid        = arid_reg + {{(ID_WIDTH-1){1'b0}}, fifo_cleanup_pending_q};
    assign resp_batch_match = !req_id_fifo_empty &&
                              (req_id_fifo_top == M_AXI_RID) &&
                              (M_AXI_RID == live_arid);
    assign valid_resp       = read_hsked && resp_batch_match;

    // 合并地址环写入值与读出值重构（始终保存虚拟地址 pc_i，保证架构 PC 语义）
    logic [PC_RING_WIDTH-1:0]   pc_ring_wr_entry;
    logic [PC_RING_WIDTH-1:0]   pc_ring_out_entry;
    logic [`INST_ADDR_WIDTH-1:0] out_addr_full;
    logic                        out_jalr_meta;

    assign pc_ring_out_entry = pc_ring[ring_out_ptr_live];

    generate
        if (ENABLE_JALR_META) begin : gen_pc_ring_with_jalr_meta
            assign pc_ring_wr_entry = {pc_i[`INST_ADDR_WIDTH-1:1], jalr_request_hit_i};
            assign out_addr_full    = {pc_ring_out_entry[`INST_ADDR_WIDTH-1:1], 1'b0};
            assign out_jalr_meta    = pc_ring_out_entry[0];
        end else if (ENABLE_C) begin : gen_pc_ring_c_only
            assign pc_ring_wr_entry = pc_i[`INST_ADDR_WIDTH-1:1];
            assign out_addr_full    = {pc_ring_out_entry, 1'b0};
            assign out_jalr_meta    = 1'b0;
        end else begin : gen_pc_ring_word_aligned
            // 定宽无 JALR 元数据模式：非对齐请求已被 IFU 阻塞，低 2 位恒为 2'b00
            assign pc_ring_wr_entry = pc_i[`INST_ADDR_WIDTH-1:2];
            assign out_addr_full    = {pc_ring_out_entry, 2'b00};
            assign out_jalr_meta    = 1'b0;
        end
    endgenerate

    // 响应侧地址（仅在宽总线子字选择或定宽直接目标预计算启用时读取 pc_ring 第二个读端口）
    logic [`INST_ADDR_WIDTH-1:0] resp_addr;
    generate
        if ((INSTS_PER_AXI_BEAT > 1) || ENABLE_DIRECT_TARGET) begin : gen_resp_addr_port
            logic [PC_RING_WIDTH-1:0] pc_ring_resp_entry;
            assign pc_ring_resp_entry = pc_ring[ring_resp_ptr_live];
            if (ENABLE_JALR_META) begin : gen_resp_addr_jalr
                assign resp_addr = {pc_ring_resp_entry[`INST_ADDR_WIDTH-1:1], 1'b0};
            end else if (ENABLE_C) begin : gen_resp_addr_c
                assign resp_addr = {pc_ring_resp_entry, 1'b0};
            end else begin : gen_resp_addr_w
                assign resp_addr = {pc_ring_resp_entry, 2'b00};
            end
        end else begin : gen_no_resp_addr_port
            assign resp_addr = {`INST_ADDR_WIDTH{1'b0}};
        end
    endgenerate

    // 从 AXI 数据拍中提取 32 位指令字（支持 32 位与 64 位总线，无位宽截断告警）
    logic [`INST_DATA_WIDTH-1:0] selected_inst_data;
    generate
        if (INSTS_PER_AXI_BEAT > 1) begin : gen_wide_beat_pick
            localparam int BEAT_IDX_W = $clog2(INSTS_PER_AXI_BEAT);
            logic [BEAT_IDX_W-1:0] inst_beat_idx;
            assign inst_beat_idx      = resp_addr[2 +: BEAT_IDX_W];
            assign selected_inst_data = M_AXI_RDATA[inst_beat_idx * `INST_DATA_WIDTH +: `INST_DATA_WIDTH];
        end else begin : gen_narrow_beat_pick
            assign selected_inst_data = M_AXI_RDATA[`INST_DATA_WIDTH-1:0];
        end
    endgenerate

    // FIFO 入队/出队与背压控制信号
    logic       inst_fifo_pop_room;
    logic       inst_fifo_push_room;
    logic       ar_ready_for_req;
    logic       axi_ar_req;
    logic       push_addr_fifo;
    logic       pop_addr_fifo;
    logic [1:0] addr_fifo_op;
    logic       push_inst_fifo;
    logic       pop_inst_fifo;
    logic [1:0] inst_fifo_op;
    logic       push_req_id_fifo;
    logic       pop_req_id_fifo;
    logic [1:0] req_id_fifo_op;
    logic       ring_out_inc;

    // Sv39 MMU 取指异常锁存与按序注入控制（仅 ENABLE_MMU_SV39=1 生成有效逻辑）
    logic                        fault_pending_q;
    logic                        fault_pending_is_access_q;
    logic [`INST_ADDR_WIDTH-1:0] fault_pending_va_q;
    logic                        fault_injected_q;
    logic                        fault_pending_live;
    logic                        fault_injected_live;
    logic                        fault_inject_now;
    logic                        fault_inject_out;
    logic                        fault_can_inject;
    logic                        fault_inject_fire;
    logic                        fault_inject_is_access;
    logic [`INST_ADDR_WIDTH-1:0] fault_inject_va;

    generate
        if (ENABLE_MMU_SV39) begin : gen_mmu_ifetch_fault
            // 复用单拍延迟清理标志 fifo_cleanup_pending_q 屏蔽旧路径异常状态，
            // 彻底避免晚到的 jump_flag_i 进入 fault_pending_va_q/fault_pending_q 的使能关键路径
            assign fault_pending_live  = fifo_cleanup_pending_q ? 1'b0 : fault_pending_q;
            assign fault_injected_live = fifo_cleanup_pending_q ? 1'b0 : fault_injected_q;
            // 在途 AXI 请求与指令 FIFO 全部排空后，按程序顺序向下游注入取指异常包
            assign fault_inject_now = mmu_resp_valid_i && mmu_resp_fault_i &&
                                      !fault_injected_live && !fault_pending_live;
            // 统一将取指异常脉冲寄存 1 拍至 fault_pending_q 后再注入下游，
            // 彻底切断 jump_flag -> ifu_mmu_req_valid -> MMU -> ifu_c_stream -> ifu_pipe 组合路径（正常执行零开销）；
            // 输出选择 fault_inject_out 仅依赖纯寄存 FIFO 空与 fault_pending_live，切断 stall_axi_i -> inst_data_o -> RVC 解压路径
            assign fault_inject_out = addr_fifo_empty && inst_fifo_empty && fault_pending_live;
            assign fault_can_inject = addr_fifo_empty && inst_fifo_empty &&
                                      !stall_axi_i;
            assign fault_inject_fire      = fault_can_inject && fault_pending_live;
            assign fault_inject_is_access = fault_pending_is_access_q;
            assign fault_inject_va        = fault_pending_va_q;
            assign fault_hold_o           = fault_pending_live || fault_injected_live;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fault_pending_q  <= 1'b0;
                    fault_injected_q <= 1'b0;
                end else if (fault_inject_fire) begin
                    fault_pending_q  <= 1'b0;
                    fault_injected_q <= 1'b1;
                end else if (fault_inject_now) begin
                    // 锁存 1 拍故障脉冲等待下游排空（若同拍处于清理拍，同步清零 fault_injected_q）
                    fault_pending_q  <= 1'b1;
                    fault_injected_q <= 1'b0;
                end else if (fifo_cleanup_pending_q) begin
                    fault_pending_q  <= 1'b0;
                    fault_injected_q <= 1'b0;
                end
            end

            // 故障地址与类型载荷仅在捕获新故障时更新，无需受 jump_flag_i 门控
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    fault_pending_is_access_q <= 1'b0;
                    fault_pending_va_q        <= {`INST_ADDR_WIDTH{1'b0}};
                end else if (fault_inject_now) begin
                    fault_pending_is_access_q <= (mmu_resp_fault_cause_i == 4'd1);
                    fault_pending_va_q        <= pc_i;
                end
            end
        end else begin : gen_no_mmu_ifetch_fault
            assign fault_pending_q           = 1'b0;
            assign fault_pending_is_access_q = 1'b0;
            assign fault_pending_va_q        = {`INST_ADDR_WIDTH{1'b0}};
            assign fault_injected_q          = 1'b0;
            assign fault_pending_live        = 1'b0;
            assign fault_injected_live       = 1'b0;
            assign fault_inject_now          = 1'b0;
            assign fault_inject_out          = 1'b0;
            assign fault_can_inject          = 1'b0;
            assign fault_inject_fire         = 1'b0;
            assign fault_inject_is_access    = 1'b0;
            assign fault_inject_va           = {`INST_ADDR_WIDTH{1'b0}};
            assign fault_hold_o              = 1'b0;
            logic unused_mmu_ifetch_sigs;
            assign unused_mmu_ifetch_sigs = mmu_sfence_busy_i ^ mmu_stall_i ^
                                            mmu_resp_valid_i ^ (^mmu_resp_pa_i) ^
                                            mmu_resp_fault_i ^ (^mmu_resp_fault_cause_i);
        end
    endgenerate

    assign inst_fifo_pop_room  = !inst_fifo_full || (!stall_axi_i && !inst_fifo_empty);
    assign inst_fifo_push_room = !inst_fifo_full;
    // 仅使用纯寄存 FIFO 满标志门控 MMU 取指请求，切断 stall_axi_i（含 ifu_c_stream / stall_if）
    // 经 ifu_mmu_req_valid_o -> MMU -> ifu_mmu_stall_i -> pc_stall_o 绕回 pc_next 的 14 级组合路径
    assign axi_buf_full_o      = addr_fifo_full || req_id_fifo_full || inst_fifo_full;
    // 布尔吸收化简：stall_pc = stall_axi_i | F | ((!stall_axi_i & !F) & !ARREADY) === stall_axi_i | F | !ARREADY，
    // 消除 M_AXI_ARVALID 经 pc_stall_o 绕回 pc_next 的 4 级冗余 LUT 路径（逐拍完全等价）
    // ifu_ifetch 与 ifu 内部已直接并入 !axi_arready_i，此处移除冗余的 !M_AXI_ARREADY，
    // 切断 ITLB -> hit_itcm -> S_AXI_ARREADY -> pc_stall_o -> stall_pc -> pc_next 重复串行级
    assign pc_stall_o          = addr_fifo_full ||
                                 req_id_fifo_full || !inst_fifo_pop_room ||
                                 (ENABLE_MMU_SV39 && (mmu_stall_i || mmu_sfence_busy_i ||
                                  mmu_resp_fault_i || fault_pending_live ||
                                  fault_injected_live || !mmu_resp_valid_i));

    logic ar_pre_ok;
    logic ar_fire_pre;
    assign ar_ready_for_req = !stall_axi_i && !addr_fifo_full && !req_id_fifo_full &&
                              inst_fifo_pop_room;
    assign ar_pre_ok        = ENABLE_MMU_SV39 ?
                              (ar_ready_for_req && !mmu_sfence_busy_i && !fault_hold_o) :
                              ar_ready_for_req;
    assign ar_fire_pre      = ar_pre_ok && M_AXI_ARREADY;
    assign axi_ar_req       = ENABLE_MMU_SV39 ?
                              (ar_pre_ok && mmu_resp_valid_i && !mmu_resp_fault_i) :
                              ar_pre_ok;
    // 与 M_AXI_ARVALID 并行 1 级 LUT 折叠握手推进，避免经 M_AXI_ARVALID 串行至 FIFO 计数
    assign push_addr_fifo   = ENABLE_MMU_SV39 ?
                              (ar_fire_pre && mmu_resp_valid_i && !mmu_resp_fault_i) :
                              ar_fire_pre;
    assign pop_addr_fifo    = valid_resp && !addr_fifo_empty;
    assign addr_fifo_op     = {push_addr_fifo, pop_addr_fifo};

    assign push_inst_fifo   = valid_resp && (stall_axi_i || !inst_fifo_empty) &&
                              inst_fifo_push_room;
    assign pop_inst_fifo    = !stall_axi_i && !inst_fifo_empty;
    assign inst_fifo_op     = {push_inst_fifo, pop_inst_fifo};

    // ring_out_ptr 在指令 FIFO 弹出或空队列直通消费时推进 1（两条件互斥）
    assign ring_out_inc     = pop_inst_fifo || (pop_addr_fifo && !push_inst_fifo);

    assign push_req_id_fifo = push_addr_fifo;
    assign pop_req_id_fifo  = resp_accept && !req_id_fifo_empty;
    assign req_id_fifo_op   = {push_req_id_fifo, pop_req_id_fifo};

    // 预测器元数据同步接口（使用合并地址环指针低位，与 2 项元数据表严格对齐）
    assign meta_addr_push_o       = push_addr_fifo;
    assign meta_addr_push_ptr_o   = ring_wr_ptr_live[0];
    assign meta_addr_rd_ptr_o     = ring_resp_ptr_live[0];
    assign meta_inst_push_o       = push_inst_fifo;
    assign meta_inst_wr_ptr_o     = inst_wr_ptr_live;
    assign meta_inst_rd_ptr_o     = inst_rd_ptr_live;
    assign meta_inst_fifo_empty_o = inst_fifo_empty;

    // 可选直接跳转/分支目标地址预计算与缓存（仅定宽遗留 BPU 模式生成）
    generate
        if (ENABLE_DIRECT_TARGET) begin : gen_direct_target
            logic [`INST_ADDR_WIDTH-1:0] raw_branch_imm;
            logic [`INST_ADDR_WIDTH-1:0] raw_jal_imm;
            logic [`INST_ADDR_WIDTH-1:0] raw_direct_imm;
            logic [`INST_ADDR_WIDTH-1:0] raw_direct_target;
            logic [`INST_ADDR_WIDTH-1:0] inst_fifo_direct_target [0:INST_FIFO_DEPTH-1];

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
            assign raw_direct_imm    = selected_inst_data[3] ? raw_jal_imm : raw_branch_imm;
            assign raw_direct_target = resp_addr + raw_direct_imm;

            always_ff @(posedge clk) begin
                if (push_inst_fifo) begin
                    inst_fifo_direct_target[inst_wr_ptr_live] <= raw_direct_target;
                end
            end

            assign direct_target_o = !inst_fifo_empty ?
                inst_fifo_direct_target[inst_rd_ptr_live] : raw_direct_target;
        end else begin : gen_no_direct_target
            assign direct_target_o = {`INST_ADDR_WIDTH{1'b0}};
        end
    endgenerate

    // AXI4-Full 通道输出驱动（启用 MMU 时向总线发送翻译后的物理地址）
    logic [C_M_AXI_ADDR_WIDTH-1:0] mmu_araddr_ext;
    generate
        if (ENABLE_MMU_SV39) begin : gen_mmu_araddr
            if (C_M_AXI_ADDR_WIDTH > 56) begin : gen_pa_zext
                assign mmu_araddr_ext = {{(C_M_AXI_ADDR_WIDTH-56){1'b0}}, mmu_resp_pa_i};
            end else begin : gen_pa_trunc
                assign mmu_araddr_ext = mmu_resp_pa_i[C_M_AXI_ADDR_WIDTH-1:0];
            end
        end else begin : gen_no_mmu_araddr
            assign mmu_araddr_ext = pc_i;
        end
    endgenerate

    assign M_AXI_ARID    = live_arid;
    assign M_AXI_ARADDR  = ENABLE_MMU_SV39 ? mmu_araddr_ext : pc_i;
    assign M_AXI_ARLEN   = 8'd0;
    assign M_AXI_ARSIZE  = AXI_ARSIZE_INT[2:0];
    assign M_AXI_ARBURST = 2'b01;
    assign M_AXI_ARLOCK  = 1'b0;
    assign M_AXI_ARCACHE = 4'b0000;
    assign M_AXI_ARPROT  = 3'h0;
    assign M_AXI_ARQOS   = 4'b0000;
    assign M_AXI_ARVALID = axi_ar_req;
    assign M_AXI_RREADY  = inst_fifo_push_room;

    // 读响应错误检测
    logic read_resp_error;
    assign read_resp_error   = resp_accept & M_AXI_RRESP[1] & resp_batch_match;
    assign read_resp_error_o = error_reg;

    // 2 项指令数据 FIFO 存储体：启用 C 扩展或 Sv39 MMU 时显式拆分为双复位寄存器，
    // 消除 RAMD32 读端口延迟与高扇出 inst_rd_ptr_live 地址总线；裸机模式保持分布式 RAM 形态。
    generate
        if (ENABLE_C || ENABLE_MMU_SV39) begin : gen_inst_fifo_ff
            logic [`INST_DATA_WIDTH-1:0] inst_fifo_0_q;
            logic [`INST_DATA_WIDTH-1:0] inst_fifo_1_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    inst_fifo_0_q <= {`INST_DATA_WIDTH{1'b0}};
                    inst_fifo_1_q <= {`INST_DATA_WIDTH{1'b0}};
                end else if (push_inst_fifo) begin
                    if (inst_wr_ptr_live) begin
                        inst_fifo_1_q <= selected_inst_data;
                    end else begin
                        inst_fifo_0_q <= selected_inst_data;
                    end
                end
            end

            // 当 !inst_fifo_empty 时必有 fifo_cleanup_pending_q == 1'b0，直接以 inst_rd_ptr 选择，省去 1 级 LUT2
            assign inst_fifo_rd_data = inst_rd_ptr ? inst_fifo_1_q : inst_fifo_0_q;
        end else begin : gen_inst_fifo_ram
            logic [`INST_DATA_WIDTH-1:0] inst_fifo_data [0:INST_FIFO_DEPTH-1];

            always_ff @(posedge clk) begin
                if (push_inst_fifo) begin
                    inst_fifo_data[inst_wr_ptr_live] <= selected_inst_data;
                end
            end

            assign inst_fifo_rd_data = inst_fifo_data[inst_rd_ptr_live];
        end
    endgenerate

    // 在途请求批次 ID 写入时序
    always_ff @(posedge clk) begin
        // 同理 !req_id_fifo_full 时 req_id_wr_ptr 必指向空闲槽位，仅在 push_req_id_fifo 时推进写指针
        if (!req_id_fifo_full) begin
            if (req_id_wr_ptr) begin
                req_id_fifo_1_q <= live_arid;
            end else begin
                req_id_fifo_0_q <= live_arid;
            end
        end
    end

    // 不变量保证 !addr_fifo_full 时 ring_wr_ptr_live 必指向空闲槽位（总占用 <=3 < 4），
    // 提前以纯寄存满标志预写可彻底切断 ITLB -> hit_itcm -> M_AXI_ARREADY -> pc_ring 写使能长路径；
    // 启用 C 扩展或 Sv39 MMU 时为 pc_ring 添加异步复位，使 Vivado 将 4 项地址环综合为 FF + 4:1 LUT6，
    // 消除 RAMD32 读端口延迟与高扇出；裸机模式下保持无复位分布式 RAM 形态。
    generate
        if (ENABLE_C || ENABLE_MMU_SV39) begin : gen_pc_ring_ff
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    for (int idx = 0; idx < PC_RING_DEPTH; idx = idx + 1) begin
                        pc_ring[idx] <= {PC_RING_WIDTH{1'b0}};
                    end
                end else if (!addr_fifo_full) begin
                    pc_ring[ring_wr_ptr_live] <= pc_ring_wr_entry;
                end
            end
        end else begin : gen_pc_ring_ram
            always_ff @(posedge clk) begin
                if (!addr_fifo_full) begin
                    pc_ring[ring_wr_ptr_live] <= pc_ring_wr_entry;
                end
            end
        end
    endgenerate

    // FIFO 指针、计数与批次号控制状态机
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ring_wr_ptr            <= 2'd0;
            ring_resp_ptr          <= 2'd0;
            ring_out_ptr           <= 2'd0;
            addr_fifo_count        <= 2'd0;
            inst_rd_ptr            <= 1'b0;
            inst_wr_ptr            <= 1'b0;
            inst_fifo_count        <= 2'd0;
            fifo_cleanup_pending_q <= 1'b0;
            req_id_rd_ptr          <= 1'b0;
            req_id_wr_ptr          <= 1'b0;
            req_id_fifo_count      <= 2'd0;
            error_reg              <= 1'b0;
            arid_reg               <= {ID_WIDTH{1'b0}};
        end else begin
            // 跳转冲刷打一拍为本地清理有效位，并在清理拍回写新批次号
            fifo_cleanup_pending_q <= jump_flag_i;
            if (fifo_cleanup_pending_q) begin
                arid_reg <= live_arid;
            end

            if (!jump_flag_i && read_resp_error) begin
                error_reg <= 1'b1;
            end

            // 指令数据 FIFO 指针与计数更新
            case (inst_fifo_op)
                2'b10: begin // 仅入队
                    inst_rd_ptr     <= (inst_fifo_count_live == 2'd0) ?
                                       inst_wr_ptr_live : inst_rd_ptr_live;
                    inst_wr_ptr     <= ~inst_wr_ptr_live;
                    inst_fifo_count <= inst_fifo_count_live + 2'd1;
                end
                2'b01: begin // 仅出队
                    if (inst_fifo_count_live != 2'd0) begin
                        inst_rd_ptr     <= ~inst_rd_ptr_live;
                        inst_wr_ptr     <= inst_wr_ptr_live;
                        inst_fifo_count <= inst_fifo_count_live - 2'd1;
                    end
                end
                2'b11: begin // 同时入队与出队
                    inst_wr_ptr     <= ~inst_wr_ptr_live;
                    inst_rd_ptr     <= ~inst_rd_ptr_live;
                    inst_fifo_count <= inst_fifo_count_live;
                end
                default: begin // 无操作（清理拍回写清零状态）
                    if (fifo_cleanup_pending_q) begin
                        inst_rd_ptr     <= inst_rd_ptr_live;
                        inst_wr_ptr     <= inst_wr_ptr_live;
                        inst_fifo_count <= inst_fifo_count_live;
                    end
                end
            endcase

            // 合并地址环写指针/响应指针与在途请求计数更新
            case (addr_fifo_op)
                2'b10: begin // 仅发起新请求
                    ring_wr_ptr     <= ring_wr_ptr_live + 2'd1;
                    ring_resp_ptr   <= ring_resp_ptr_live;
                    addr_fifo_count <= addr_fifo_count_live + 2'd1;
                end
                2'b01: begin // 仅回收响应
                    if (addr_fifo_count_live != 2'd0) begin
                        ring_wr_ptr     <= ring_wr_ptr_live;
                        ring_resp_ptr   <= ring_resp_ptr_live + 2'd1;
                        addr_fifo_count <= addr_fifo_count_live - 2'd1;
                    end
                end
                2'b11: begin // 同拍发起与回收
                    ring_wr_ptr     <= ring_wr_ptr_live + 2'd1;
                    ring_resp_ptr   <= ring_resp_ptr_live + 2'd1;
                    addr_fifo_count <= addr_fifo_count_live;
                end
                default: begin // 无操作（清理拍回写清零状态）
                    if (fifo_cleanup_pending_q) begin
                        ring_wr_ptr     <= ring_wr_ptr_live;
                        ring_resp_ptr   <= ring_resp_ptr_live;
                        addr_fifo_count <= addr_fifo_count_live;
                    end
                end
            endcase

            // 合并地址环输出指针更新
            if (ring_out_inc) begin
                ring_out_ptr <= ring_out_ptr_live + 2'd1;
            end else if (fifo_cleanup_pending_q) begin
                ring_out_ptr <= ring_out_ptr_live;
            end

            // 在途请求批次 ID FIFO 更新（独立于跳转清理，严格按 AXI 握手退休）
            case (req_id_fifo_op)
                2'b10: begin
                    req_id_wr_ptr     <= ~req_id_wr_ptr;
                    req_id_fifo_count <= req_id_fifo_count + 2'd1;
                end
                2'b01: begin
                    if (req_id_fifo_count != 2'd0) begin
                        req_id_rd_ptr     <= ~req_id_rd_ptr;
                        req_id_fifo_count <= req_id_fifo_count - 2'd1;
                    end
                end
                2'b11: begin
                    req_id_wr_ptr <= ~req_id_wr_ptr;
                    req_id_rd_ptr <= ~req_id_rd_ptr;
                end
                default: begin
                end
            endcase
        end
    end

    // 下游指令与地址输出：故障注入时输出 NOP 与故障虚拟地址（使用纯寄存 fault_inject_out 避免 stall_axi_i 串入数据通路）
    assign inst_data_o            = fault_inject_out ? 32'h0000_0013 :
                                    (!inst_fifo_empty ? inst_fifo_rd_data : selected_inst_data);
    assign inst_addr_o            = fault_inject_out ? fault_inject_va : out_addr_full;
    assign jalr_hit_meta_o        = fault_inject_out ? 1'b0 : out_jalr_meta;
    assign inst_valid_o           = fault_inject_out || !inst_fifo_empty || valid_resp;
    assign inst_fault_valid_o     = fault_inject_out;
    assign inst_fault_is_access_o = fault_inject_out ? fault_inject_is_access : 1'b0;

endmodule

`default_nettype wire
