/*
 The MIT License (MIT)

 Copyright (c) 2025 Yusen Wang @yusen.w@qq.com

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

/* 增强预测器组合 BTB、全局历史、gshare、RAS 与可选 TAGE 表
 * 预测读取和训练写入分开处理；未选用表由参数排除，避免基础配置承担额外面积
 * 索引计算与标签比较并行进行，设计目标是控制预测能力带来的取指延迟
 */
module enhanced_bpu #(
    parameter bit ENABLE_C              = 1'b0,
    parameter int BPU_BTB_SETS          = 128,
    parameter int BPU_GSHARE_ENTRIES    = 256,
    parameter int BPU_GHR_BITS          = 2,
    parameter bit ENABLE_BPU_LOOP_PRED  = 1'b1,
    parameter int BPU_LOOP_ENTRIES      = 8,
    parameter int BPU_LOOP_TAG_WIDTH    = 10,
    parameter int BPU_LOOP_COUNT_WIDTH  = 5,
    parameter int BPU_ENH_RAS_DEPTH     = 2,
    parameter bit ENABLE_BPU_TAGE       = 1'b0,
    parameter int BPU_TAGE_TABLES       = 4,
    parameter int BPU_TAGE_ENTRIES      = 128,
    parameter int BPU_TAGE_TAG_WIDTH    = 7,
    parameter int BPU_TAGE_HIST0        = 4,
    parameter int BPU_TAGE_HIST1        = 8,
    parameter int BPU_TAGE_HIST2        = 12,
    parameter int BPU_TAGE_HIST3        = 16
) (
    input wire clk,
    input wire rst_n,

    // 当前取指地址用于压缩指令模式，以及未命中时提供默认顺序地址。
    input wire [`INST_ADDR_WIDTH-1:0] pc_i,
    input wire                        pc_valid_i,
    // 当前取指地址被接受时允许普通查询前进。
    input wire                        lookup_advance_i,
    // IFU 在上一个时钟沿已把取指 PC 改为“预测错误时回滚的地址”或“中断入口”时，
    // 该一拍标记在本周期有效。它覆盖 BRU 对预测目标、JAL/JALR 或 fence 的地址
    // 修正，以及中断入口切换；条件分支仅方向预测错误时使用下方保存的专用恢复
    // 信息，不走该路径。固定宽度模式只在本周期使用这个已寄存标记关闭预测，并以
    // 已寄存 IFU PC 的 PC+4 更新查询状态；不会把当前 BRU 的地址或控制接入
    // query_pc_q 的数据选择或唯一预测表的读地址选择。
    input wire                        suspend_after_jump_token_i,
    // 条件分支方向预测错误时，发射级流水寄存器预先保存的实际下一条地址。
    // 该地址不经过 BRU 的实际跳转地址总线，所以条件方向错误可以立即更新 qPC。
    input wire [`INST_ADDR_WIDTH-1:0] cond_recovery_pc_i,
    // 条件分支方向预测失败时，IFU 已保存实际方向对应的全局历史。
    // 该历史用于下一次查询；本模块不再为另一地址单独读取预测表。
    input wire [BPU_GHR_BITS-1:0]     cond_recovery_ghr_i,
    // 条件分支方向预测失败时置位。本模块在同一时钟沿采样
    // `cond_recovery_pc_i` 与 `cond_recovery_ghr_i`，使下一周期从
    // 条件分支实际下一条地址查询。
    input wire                        cond_recovery_select_i,
    output wire                        branch_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,
    output wire                        pred_taken_o,
    output wire                        is_pred_branch_o,
    output wire                        is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] pred_target_o,
    output wire [BPU_GHR_BITS-1:0]     pred_ghr_o,

    // 非压缩 IFU 在 AXI 请求时预测宽预测数据项保留在预测器旁，AXI 请求/数据 FIFO 仅传递双槽编号及握手，
    // 从而保持原有请求/响应对应关系，避免 PC 经预测器再到 AXI 请求地址表 RAM 写入的长路径跨越 IFU
    input wire                         fetch_meta_addr_push_i,
    input wire                         fetch_meta_addr_push_ptr_i,
    input wire                         fetch_meta_addr_rd_ptr_i,
    input wire                         fetch_meta_inst_push_i,
    input wire                         fetch_meta_inst_wr_ptr_i,
    input wire                         fetch_meta_inst_rd_ptr_i,
    input wire                         fetch_meta_inst_empty_i,
    output wire                        fetch_pred_taken_o,
    output wire                        fetch_is_pred_branch_o,
    output wire                        fetch_is_pred_jalr_o,
    output wire [`INST_ADDR_WIDTH-1:0] fetch_pred_target_o,
    output wire [BPU_GHR_BITS-1:0]     fetch_pred_ghr_o,

    input wire                        update_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_pc_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_target_i,
    input wire [`INST_ADDR_WIDTH-1:0] update_next_i,
    input wire [`BP_KIND_WIDTH-1:0]   update_kind_i,
    input wire                        real_taken_i,
    input wire                        update_backward_i,
    input wire [BPU_GHR_BITS-1:0]     update_ghr_i
);
    localparam int BTB_SETS_REQ = (BPU_BTB_SETS < 2) ? 2 : BPU_BTB_SETS;
    localparam int BTB_INDEX_WIDTH = $clog2(BTB_SETS_REQ);
    localparam int BTB_SETS = (1 << BTB_INDEX_WIDTH);
    // 128 项非压缩 BTB 保持既有的静态折叠取址规则；它不是可运行时选择的功能。
    localparam bit BTB_INDEX_FOLD_ACTIVE =
        !ENABLE_C && (BTB_INDEX_WIDTH == 7);
    localparam [BTB_INDEX_WIDTH-1:0] BTB_LAST_INDEX =
        BTB_INDEX_WIDTH'(BTB_SETS - 1);
    localparam int PC_ALIGN_BITS = ENABLE_C ? 1 : 2;
    localparam int BTB_TAG_WIDTH = `INST_ADDR_WIDTH - BTB_INDEX_WIDTH - PC_ALIGN_BITS;
    localparam int BHT_REQ = (BPU_GSHARE_ENTRIES < 2) ? 2 : BPU_GSHARE_ENTRIES;
    localparam int BHT_INDEX_WIDTH = $clog2(BHT_REQ);
    localparam int BHT_ENTRIES = (1 << BHT_INDEX_WIDTH);
    localparam [BHT_INDEX_WIDTH-1:0] BHT_LAST_INDEX =
        BHT_INDEX_WIDTH'(BHT_ENTRIES - 1);
    localparam int GHR_WIDTH = (BPU_GHR_BITS < 1) ? 1 : BPU_GHR_BITS;
    localparam bit ENABLE_LOOP_PRED = ENABLE_BPU_LOOP_PRED;
    localparam int LOOP_REQUESTED_ENTRIES =
        (BPU_LOOP_ENTRIES < 2) ? 2 : BPU_LOOP_ENTRIES;
    localparam int LOOP_INDEX_WIDTH = $clog2(LOOP_REQUESTED_ENTRIES);
    localparam int LOOP_ENTRIES = (1 << LOOP_INDEX_WIDTH);
    localparam int LOOP_TAG_WIDTH =
        (BPU_LOOP_TAG_WIDTH < 1) ? 1 : BPU_LOOP_TAG_WIDTH;
    localparam int LOOP_COUNT_WIDTH =
        (BPU_LOOP_COUNT_WIDTH < 1) ? 1 : BPU_LOOP_COUNT_WIDTH;
    localparam int LOOP_TAG_LSB = PC_ALIGN_BITS + LOOP_INDEX_WIDTH;
    localparam int TAGE_REQ = (BPU_TAGE_ENTRIES < 2) ? 2 : BPU_TAGE_ENTRIES;
    localparam int TAGE_INDEX_WIDTH = $clog2(TAGE_REQ);
    localparam int TAGE_ENTRIES = (1 << TAGE_INDEX_WIDTH);
    localparam int TAGE_TAG_WIDTH = (BPU_TAGE_TAG_WIDTH < 1) ? 1 : BPU_TAGE_TAG_WIDTH;
    localparam int RAS_DEPTH = (BPU_ENH_RAS_DEPTH < 1) ? 1 : BPU_ENH_RAS_DEPTH;
    localparam int RAS_INDEX_WIDTH = (RAS_DEPTH <= 1) ? 1 : $clog2(RAS_DEPTH);
    localparam int RAS_PTR_WIDTH = RAS_INDEX_WIDTH + 1;
    localparam [RAS_PTR_WIDTH-1:0] RAS_DEPTH_VALUE = RAS_PTR_WIDTH'(RAS_DEPTH);
    localparam [RAS_INDEX_WIDTH-1:0] RAS_LAST_INDEX =
        RAS_INDEX_WIDTH'(RAS_DEPTH - 1);
    localparam bit RAS_ENABLED = (BPU_ENH_RAS_DEPTH > 0);
    localparam int BTB_TARGET_LSB = 0;
    localparam int BTB_KIND_LSB = BTB_TARGET_LSB + `INST_ADDR_WIDTH;
    localparam int BTB_TAG_LSB = BTB_KIND_LSB + `BP_KIND_WIDTH;
    localparam int BTB_BACKWARD_LSB = BTB_TAG_LSB + BTB_TAG_WIDTH;
    localparam int BTB_VALID_LSB = BTB_BACKWARD_LSB + 1;
    localparam int BTB_ENTRY_WIDTH = BTB_VALID_LSB + 1;

    localparam logic [1:0] STRONG_NOT_TAKEN = 2'b00;
    localparam logic [1:0] WEAK_NOT_TAKEN   = 2'b01;
    localparam logic [1:0] WEAK_TAKEN       = 2'b10;
    localparam logic [1:0] STRONG_TAKEN     = 2'b11;

    // 当前取指地址经折叠索引后异步读取，
    // 训练在时钟沿写回同一份存储。这样保留当前索引规则和训练行为，
    // 同时避免为备用地址和预测跳转目标重复保存完整 BTB。
    reg btb_init_done;
    reg [BTB_INDEX_WIDTH-1:0] btb_init_idx;

    // 单份 BHT 的两个异步读端分别用于当前预测和训练前读取旧计数器。
    reg bht_init_done;
    reg [BHT_INDEX_WIDTH-1:0] bht_init_idx;
    reg loop_valid [0:LOOP_ENTRIES-1];
    reg [LOOP_TAG_WIDTH-1:0] loop_tag [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_trip [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_iter [0:LOOP_ENTRIES-1];
    reg [1:0] loop_conf [0:LOOP_ENTRIES-1];

    // RAS 保存调用返回地址；栈指针饱和处理由后续时序块完成
    reg [`INST_ADDR_WIDTH-1:0] ras_stack [0:RAS_DEPTH-1];
    reg [RAS_PTR_WIDTH-1:0] ras_sp;

    // `predictor_pc` 始终表示本周期要查询的地址。两种指令宽度模式在
    // 下方生成块中各自提供来源，未选中的状态不会参与综合。
    wire [`INST_ADDR_WIDTH-1:0] predictor_pc;

    // 当前候选地址的标签读取、目标读取和命中比较并行发生。折叠使能和
    // 索引宽度均为静态参数；非折叠配置在综合前化简为线性取位。
    wire [BTB_INDEX_WIDTH-1:0] btb_idx =
        predictor_pc[BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
        (BTB_INDEX_FOLD_ACTIVE ?
            BTB_INDEX_WIDTH'({5'b0, predictor_pc[9], predictor_pc[10]}) :
            {BTB_INDEX_WIDTH{1'b0}});
    wire [BTB_TAG_WIDTH-1:0] btb_pc_tag =
        predictor_pc[`INST_ADDR_WIDTH-1:BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] btb_hit_entry;
    wire [BTB_TAG_WIDTH-1:0] btb_hit_tag =
        btb_hit_entry[BTB_TAG_LSB +: BTB_TAG_WIDTH];
    wire btb_hit_valid = btb_hit_entry[BTB_VALID_LSB];
    wire btb_tag_match;
    wire btb_hit = btb_init_done && btb_hit_valid && btb_tag_match;
    wire [`BP_KIND_WIDTH-1:0] btb_hit_kind =
        btb_hit_entry[BTB_KIND_LSB +: `BP_KIND_WIDTH];
    wire [`INST_ADDR_WIDTH-1:0] btb_hit_target =
        btb_hit_entry[BTB_TARGET_LSB +: `INST_ADDR_WIDTH];
    wire btb_hit_backward = btb_hit_entry[BTB_BACKWARD_LSB];

    // 标签比较仅针对当前查询地址进行；每张 BTB 表项只保存一份。
    assign btb_tag_match = (btb_hit_tag == btb_pc_tag);

    // 压缩指令模式使用提交顺序的历史；固定宽度模式使用查询地址配套保存的
    // 投机历史。两种状态在生成阶段分开，固定宽度配置不会留下无负载寄存器。
    wire [GHR_WIDTH-1:0] predictor_ghr;
    wire [BHT_INDEX_WIDTH-1:0] predictor_ghr_bht_fold;
    wire [BHT_INDEX_WIDTH-1:0] update_ghr_bht_fold;
    // 历史折叠只取决于静态宽度。短历史直接连线或零扩展；长历史才展开
    // 固定异或项，避免引入独立组合模块边界。
    generate
        if (GHR_WIDTH == BHT_INDEX_WIDTH) begin : gen_bht_ghr_fold_direct
            assign predictor_ghr_bht_fold = predictor_ghr;
            assign update_ghr_bht_fold = update_ghr_i;
        end else if (GHR_WIDTH < BHT_INDEX_WIDTH) begin : gen_bht_ghr_fold_extend
            assign predictor_ghr_bht_fold =
                {{(BHT_INDEX_WIDTH-GHR_WIDTH){1'b0}}, predictor_ghr};
            assign update_ghr_bht_fold =
                {{(BHT_INDEX_WIDTH-GHR_WIDTH){1'b0}}, update_ghr_i};
        end else begin : gen_bht_ghr_fold_xor
            for (genvar fold_bit = 0;
                 fold_bit < BHT_INDEX_WIDTH;
                 fold_bit = fold_bit + 1) begin : gen_bht_fold_bit
                wire [GHR_WIDTH-1:0] predictor_terms;
                wire [GHR_WIDTH-1:0] update_terms;

                for (genvar hist_bit = 0;
                     hist_bit < GHR_WIDTH;
                     hist_bit = hist_bit + 1) begin : gen_bht_hist_bit
                    if ((hist_bit % BHT_INDEX_WIDTH) == fold_bit) begin
                        assign predictor_terms[hist_bit] =
                            predictor_ghr[hist_bit];
                        assign update_terms[hist_bit] = update_ghr_i[hist_bit];
                    end else begin
                        assign predictor_terms[hist_bit] = 1'b0;
                        assign update_terms[hist_bit] = 1'b0;
                    end
                end

                assign predictor_ghr_bht_fold[fold_bit] = ^predictor_terms;
                assign update_ghr_bht_fold[fold_bit] = ^update_terms;
            end
        end
    endgenerate

    wire [BHT_INDEX_WIDTH-1:0] bht_idx =
        predictor_pc[BHT_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
        predictor_ghr_bht_fold;
    wire [1:0] bht_ctr_raw;
    wire [1:0] bht_ctr = bht_init_done ? bht_ctr_raw : WEAK_NOT_TAKEN;
    wire bht_pred_taken = bht_ctr[1];
    wire bht_weak = (bht_ctr == WEAK_NOT_TAKEN) || (bht_ctr == WEAK_TAKEN);
    // BTB 条目的前向或后向属性保持不变更新时记录该属性，可移除每次预测读取中的 32 位目标/PC 进位链
    wire btfn_pred_taken = btb_hit_backward;
    wire [LOOP_INDEX_WIDTH-1:0] loop_pred_index =
        predictor_pc[PC_ALIGN_BITS+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] loop_pred_tag =
        predictor_pc[LOOP_TAG_LSB+:LOOP_TAG_WIDTH];
    // 方向仅在独立寄存的 BTB 译码确认分支时使用将该译码移出方向组合锥；对已确认分支，
    // 两个移除的条件均已为真
    wire loop_pred_hit =
        ENABLE_LOOP_PRED && btb_hit_backward &&
        loop_valid[loop_pred_index] &&
        (loop_tag[loop_pred_index] == loop_pred_tag);
    wire loop_pred_ready =
        loop_pred_hit &&
        loop_conf[loop_pred_index][1] &&
        (loop_trip[loop_pred_index] != {LOOP_COUNT_WIDTH{1'b0}});
    wire loop_pred_last_iter =
        loop_iter[loop_pred_index] ==
        (loop_trip[loop_pred_index] - {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire loop_pred_taken = !loop_pred_last_iter;

    // BHT 的第二读端专用于训练时读取旧计数器。预测地址只占用第一读端。
    wire [BHT_INDEX_WIDTH-1:0] update_bht_idx =
        update_pc_i[BHT_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
        update_ghr_bht_fold;
    wire [1:0] bht_update_ctr_raw;
    // TAGE 只读取当前查询地址；它的第二读端同样用于训练。
    wire tage_pred_taken;

    // TAGE 全部表项、读取和训练逻辑只在启用参数为真时生成，基础预测器不承担其资源
    generate
        if (ENABLE_BPU_TAGE) begin : gen_tage
            localparam int TAGE_CTR_LSB = 0;
            localparam int TAGE_USEFUL_LSB = TAGE_CTR_LSB + 2;
            localparam int TAGE_TAG_LSB = TAGE_USEFUL_LSB + 2;
            localparam int TAGE_VALID_LSB = TAGE_TAG_LSB + TAGE_TAG_WIDTH;
            localparam int TAGE_ENTRY_WIDTH = TAGE_VALID_LSB + 1;
            localparam int TAGE_TABLE_COUNT =
                (BPU_TAGE_TABLES < 2) ? 2 :
                ((BPU_TAGE_TABLES > 4) ? 4 : BPU_TAGE_TABLES);
            // 当每个启用历史长度均覆盖完整 GHR 时，所有 TAGE 表的折叠更新地址和标签相同
            // 此时只保存一份寄存副本这是预测器参数能力而非流水级特例，并保持每表 RAM 读写行为
            localparam bit TAGE_UPDATE_METADATA_SHARED =
                (BPU_TAGE_HIST0 >= GHR_WIDTH) &&
                (BPU_TAGE_HIST1 >= GHR_WIDTH) &&
                (BPU_TAGE_HIST2 >= GHR_WIDTH) &&
                (BPU_TAGE_HIST3 >= GHR_WIDTH);
            localparam [TAGE_INDEX_WIDTH-1:0] TAGE_LAST_INDEX =
                TAGE_INDEX_WIDTH'(TAGE_ENTRIES - 1);
            reg tage_init_done;
            reg [TAGE_INDEX_WIDTH-1:0] tage_init_idx;

            wire [TAGE_INDEX_WIDTH-1:0] pc_tage_idx =
                predictor_pc[TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] pc_tage_tag =
                predictor_pc[TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                     TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] tage_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] tage_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_pred_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] tage_pred_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_pred_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_pred_useful [0:TAGE_TABLE_COUNT-1];
            wire tage_pred_valid [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TABLE_COUNT-1:0] pred_hit_vec;
            wire [TAGE_TABLE_COUNT-1:0] pred_ctr_taken_vec;
            wire [TAGE_TABLE_COUNT-1:0] pred_ctr_weak_vec;
            wire [TAGE_TABLE_COUNT-1:0] pred_useful_zero_vec;
            wire [TAGE_INDEX_WIDTH-1:0]
                tage_pred_idx_fold [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0]
                tage_pred_tag_fold [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_INDEX_WIDTH-1:0]
                tage_upd_idx_fold [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0]
                tage_upd_tag_fold [0:TAGE_TABLE_COUNT-1];

            genvar pred_t;
            // 每张 TAGE 表只读取当前查询地址。第二个读端保留给训练逻辑。
            for (pred_t = 0; pred_t < TAGE_TABLE_COUNT; pred_t = pred_t + 1) begin : gen_tage_pred_read
                localparam int TABLE_HIST_LEN =
                    (pred_t == 0) ? BPU_TAGE_HIST0 :
                    (pred_t == 1) ? BPU_TAGE_HIST1 :
                    (pred_t == 2) ? BPU_TAGE_HIST2 : BPU_TAGE_HIST3;
                // 每个表的有效历史长度为静态常量。短历史只形成连线；只有
                // 宽历史配置生成固定异或树，不保留独立 helper 层次。
                if (TABLE_HIST_LEN <= 0) begin : gen_zero_tage_index_fold
                    assign tage_pred_idx_fold[pred_t] =
                        {TAGE_INDEX_WIDTH{1'b0}};
                    assign tage_upd_idx_fold[pred_t] =
                        {TAGE_INDEX_WIDTH{1'b0}};
                end else if ((TABLE_HIST_LEN >= GHR_WIDTH) &&
                             (GHR_WIDTH == TAGE_INDEX_WIDTH)) begin : gen_direct_tage_index_fold
                    assign tage_pred_idx_fold[pred_t] = predictor_ghr;
                    assign tage_upd_idx_fold[pred_t] = update_ghr_i;
                end else if ((TABLE_HIST_LEN >= GHR_WIDTH) &&
                             (GHR_WIDTH < TAGE_INDEX_WIDTH)) begin : gen_extend_tage_index_fold
                    assign tage_pred_idx_fold[pred_t] =
                        {{(TAGE_INDEX_WIDTH-GHR_WIDTH){1'b0}}, predictor_ghr};
                    assign tage_upd_idx_fold[pred_t] =
                        {{(TAGE_INDEX_WIDTH-GHR_WIDTH){1'b0}}, update_ghr_i};
                end else begin : gen_xor_tage_index_fold
                    for (genvar fold_bit = 0;
                         fold_bit < TAGE_INDEX_WIDTH;
                         fold_bit = fold_bit + 1) begin : gen_tage_index_fold_bit
                        wire [GHR_WIDTH-1:0] predictor_terms;
                        wire [GHR_WIDTH-1:0] update_terms;

                        for (genvar hist_bit = 0;
                             hist_bit < GHR_WIDTH;
                             hist_bit = hist_bit + 1) begin : gen_tage_index_hist_bit
                            if ((hist_bit < TABLE_HIST_LEN) &&
                                ((hist_bit % TAGE_INDEX_WIDTH) == fold_bit)) begin
                                assign predictor_terms[hist_bit] =
                                    predictor_ghr[hist_bit];
                                assign update_terms[hist_bit] = update_ghr_i[hist_bit];
                            end else begin
                                assign predictor_terms[hist_bit] = 1'b0;
                                assign update_terms[hist_bit] = 1'b0;
                            end
                        end

                        assign tage_pred_idx_fold[pred_t][fold_bit] =
                            ^predictor_terms;
                        assign tage_upd_idx_fold[pred_t][fold_bit] =
                            ^update_terms;
                    end
                end

                if (TABLE_HIST_LEN <= 0) begin : gen_zero_tage_tag_fold
                    assign tage_pred_tag_fold[pred_t] =
                        {TAGE_TAG_WIDTH{1'b0}};
                    assign tage_upd_tag_fold[pred_t] =
                        {TAGE_TAG_WIDTH{1'b0}};
                end else if ((TABLE_HIST_LEN >= GHR_WIDTH) &&
                             (GHR_WIDTH == TAGE_TAG_WIDTH)) begin : gen_direct_tage_tag_fold
                    assign tage_pred_tag_fold[pred_t] = predictor_ghr;
                    assign tage_upd_tag_fold[pred_t] = update_ghr_i;
                end else if ((TABLE_HIST_LEN >= GHR_WIDTH) &&
                             (GHR_WIDTH < TAGE_TAG_WIDTH)) begin : gen_extend_tage_tag_fold
                    assign tage_pred_tag_fold[pred_t] =
                        {{(TAGE_TAG_WIDTH-GHR_WIDTH){1'b0}}, predictor_ghr};
                    assign tage_upd_tag_fold[pred_t] =
                        {{(TAGE_TAG_WIDTH-GHR_WIDTH){1'b0}}, update_ghr_i};
                end else begin : gen_xor_tage_tag_fold
                    for (genvar fold_bit = 0;
                         fold_bit < TAGE_TAG_WIDTH;
                         fold_bit = fold_bit + 1) begin : gen_tage_tag_fold_bit
                        wire [GHR_WIDTH-1:0] predictor_terms;
                        wire [GHR_WIDTH-1:0] update_terms;

                        for (genvar hist_bit = 0;
                             hist_bit < GHR_WIDTH;
                             hist_bit = hist_bit + 1) begin : gen_tage_tag_hist_bit
                            if ((hist_bit < TABLE_HIST_LEN) &&
                                ((hist_bit % TAGE_TAG_WIDTH) == fold_bit)) begin
                                assign predictor_terms[hist_bit] =
                                    predictor_ghr[hist_bit];
                                assign update_terms[hist_bit] = update_ghr_i[hist_bit];
                            end else begin
                                assign predictor_terms[hist_bit] = 1'b0;
                                assign update_terms[hist_bit] = 1'b0;
                            end
                        end

                        assign tage_pred_tag_fold[pred_t][fold_bit] =
                            ^predictor_terms;
                        assign tage_upd_tag_fold[pred_t][fold_bit] =
                            ^update_terms;
                    end
                end
                assign tage_idx[pred_t] =
                    pc_tage_idx ^ tage_pred_idx_fold[pred_t];
                assign tage_tag[pred_t] =
                    pc_tage_tag ^ tage_pred_tag_fold[pred_t];
                assign tage_pred_tag[pred_t] =
                    tage_pred_entry[pred_t][TAGE_TAG_LSB +: TAGE_TAG_WIDTH];
                assign tage_pred_ctr[pred_t] =
                    tage_pred_entry[pred_t][TAGE_CTR_LSB +: 2];
                assign tage_pred_useful[pred_t] =
                    tage_pred_entry[pred_t][TAGE_USEFUL_LSB +: 2];
                assign tage_pred_valid[pred_t] =
                    tage_pred_entry[pred_t][TAGE_VALID_LSB];
                assign pred_hit_vec[pred_t] =
                    tage_init_done && tage_pred_valid[pred_t] &&
                    (tage_pred_tag[pred_t] == tage_tag[pred_t]);
                assign pred_ctr_taken_vec[pred_t] =
                    tage_pred_ctr[pred_t][1];
                assign pred_ctr_weak_vec[pred_t] =
                    (tage_pred_ctr[pred_t] == WEAK_NOT_TAKEN) ||
                    (tage_pred_ctr[pred_t] == WEAK_TAKEN);
                assign pred_useful_zero_vec[pred_t] =
                    (tage_pred_useful[pred_t] == 2'b00);
            end

            // 赋值会对变宽 TAGE 向量补零该向量扩展表达式不能使用复制次数：受支持的四表配置会生成零次复制
            wire [3:0] pred_hit_pad = pred_hit_vec;
            wire [3:0] pred_taken_pad = pred_ctr_taken_vec;
            wire [3:0] pred_weak_pad = pred_ctr_weak_vec;
            wire [3:0] pred_useful_zero_pad = pred_useful_zero_vec;
            wire base_direction =
                bht_weak ? btfn_pred_taken : bht_pred_taken;

            // 最高编号命中表提供方向预测。若该表项处于弱状态且 useful 为零，
            // 则直接采用编号更低的第一个命中表的原始计数器结果。
            wire pred_fallback3 = pred_hit_pad[2] ? pred_taken_pad[2] :
                                  pred_hit_pad[1] ? pred_taken_pad[1] :
                                  pred_hit_pad[0] ? pred_taken_pad[0] :
                                                    bht_pred_taken;
            wire pred_fallback2 = pred_hit_pad[1] ? pred_taken_pad[1] :
                                  pred_hit_pad[0] ? pred_taken_pad[0] :
                                                    bht_pred_taken;
            wire pred_fallback1 = pred_hit_pad[0] ? pred_taken_pad[0] :
                                                    bht_pred_taken;
            assign tage_pred_taken = pred_hit_pad[3] ?
                ((pred_weak_pad[3] && pred_useful_zero_pad[3]) ?
                    pred_fallback3 : pred_taken_pad[3]) :
                pred_hit_pad[2] ?
                ((pred_weak_pad[2] && pred_useful_zero_pad[2]) ?
                    pred_fallback2 : pred_taken_pad[2]) :
                pred_hit_pad[1] ?
                ((pred_weak_pad[1] && pred_useful_zero_pad[1]) ?
                    pred_fallback1 : pred_taken_pad[1]) :
                pred_hit_pad[0] ?
                ((pred_weak_pad[0] && pred_useful_zero_pad[0]) ?
                    bht_pred_taken : pred_taken_pad[0]) :
                base_direction;

            wire [TAGE_INDEX_WIDTH-1:0] upd_base =
                update_pc_i[TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] upd_tag_base =
                update_pc_i[TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                            TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] upd_idx_in [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] upd_tag_in [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_INDEX_WIDTH-1:0] upd_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] upd_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0] tage_upd_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] tage_upd_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_upd_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0] tage_upd_useful [0:TAGE_TABLE_COUNT-1];
            wire tage_upd_valid [0:TAGE_TABLE_COUNT-1];
            wire upd_hit [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TABLE_COUNT-1:0] upd_hit_vec;
            wire [TAGE_TABLE_COUNT-1:0] upd_ctr_taken_vec;
            wire [TAGE_TABLE_COUNT-1:0] alloc_eligible_vec;
            reg tage_update_valid_q;
            reg tage_real_taken_q;
            reg tage_base_pred_q;

            wire tage_update_capture =
                tage_init_done && update_valid_i &&
                (update_kind_i == `BPKIND_BRANCH);
            wire tage_base_pred_in =
                bht_init_done ? bht_update_ctr_raw[1] : 1'b0;

            genvar upd_t;
            // 训练读取与预测读取分离，避免恢复写入占用取指时刻的异步读端口
            for (upd_t = 0; upd_t < TAGE_TABLE_COUNT; upd_t = upd_t + 1) begin : gen_tage_update_read
                assign upd_idx_in[upd_t] =
                    upd_base ^ tage_upd_idx_fold[upd_t];
                assign upd_tag_in[upd_t] =
                    upd_tag_base ^ tage_upd_tag_fold[upd_t];
                assign tage_upd_tag[upd_t] =
                    tage_upd_entry[upd_t][TAGE_TAG_LSB +: TAGE_TAG_WIDTH];
                assign tage_upd_ctr[upd_t] =
                    tage_upd_entry[upd_t][TAGE_CTR_LSB +: 2];
                assign tage_upd_useful[upd_t] =
                    tage_upd_entry[upd_t][TAGE_USEFUL_LSB +: 2];
                assign tage_upd_valid[upd_t] =
                    tage_upd_entry[upd_t][TAGE_VALID_LSB];
                assign upd_hit[upd_t] =
                    tage_init_done && tage_upd_valid[upd_t] &&
                    (tage_upd_tag[upd_t] == upd_tag[upd_t]);
                assign upd_hit_vec[upd_t] = upd_hit[upd_t];
                assign upd_ctr_taken_vec[upd_t] = tage_upd_ctr[upd_t][1];
                assign alloc_eligible_vec[upd_t] =
                    !upd_hit[upd_t] &&
                    (!tage_upd_valid[upd_t] ||
                     (tage_upd_useful[upd_t] == 2'b00));

            end

            // 在每张表旁寄存完整折叠地址和标签新的训练事件可每拍替换折叠地址和标签；前一事件在同一沿经 LUTRAM 端口写入，
            // 因此相邻更新会在自身读改写拍前观察到前次写入
            if (TAGE_UPDATE_METADATA_SHARED) begin : gen_shared_tage_update_metadata
                reg [TAGE_INDEX_WIDTH-1:0] upd_idx_state_q;
                reg [TAGE_TAG_WIDTH-1:0] upd_tag_state_q;
                for (genvar shared_t = 0;
                     shared_t < TAGE_TABLE_COUNT;
                     shared_t = shared_t + 1) begin : gen_shared_tage_update_read
                    assign upd_idx[shared_t] = upd_idx_state_q;
                    assign upd_tag[shared_t] = upd_tag_state_q;
                end
                always_ff @(posedge clk) begin
                    upd_idx_state_q <= upd_idx_in[0];
                    upd_tag_state_q <= upd_tag_in[0];
                end
            end else begin : gen_per_table_tage_update_metadata
                for (genvar update_t = 0;
                     update_t < TAGE_TABLE_COUNT;
                     update_t = update_t + 1) begin : gen_tage_update_metadata
                    reg [TAGE_INDEX_WIDTH-1:0] upd_idx_state_q;
                    reg [TAGE_TAG_WIDTH-1:0] upd_tag_state_q;
                    assign upd_idx[update_t] = upd_idx_state_q;
                    assign upd_tag[update_t] = upd_tag_state_q;
                    always_ff @(posedge clk) begin
                        upd_idx_state_q <= upd_idx_in[update_t];
                        upd_tag_state_q <= upd_tag_in[update_t];
                    end
                end
            end

            // TAGE 初始化状态机逐项清空有效位，避免大规模复位网络进入表数据端口
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_update_valid_q <= 1'b0;
                end else begin
                    tage_update_valid_q <= tage_update_capture;
                end
            end

            // 在本分支更新 BHT 前快照非 TAGE 备用结果TAGE 表查询刻意延后一拍，
            // 位于前一次流水化 TAGE 写入之后，从而保持连续训练事件的顺序语义
            always_ff @(posedge clk) begin
                tage_real_taken_q <= real_taken_i;
                tage_base_pred_q <= tage_base_pred_in;
            end

            // 将两类训练优先级解析为静态独热向量逐位循环会为每个 RAM 写使能位形成跨表优先级串联；
            // 此归约直接呈现固定二至四表结构，同时保持最高编号的匹配或可替换表策略
            wire [TAGE_TABLE_COUNT-1:0] provider_sel;
            wire [TAGE_TABLE_COUNT-1:0] alloc_sel;
            wire provider_found;
            wire upd_pred;
            wire tage_update;
            wire tage_miss;
            genvar priority_t;
            for (priority_t = 0;
                 priority_t < TAGE_TABLE_COUNT;
                 priority_t = priority_t + 1) begin : gen_tage_update_priority
                if (priority_t == TAGE_TABLE_COUNT-1) begin : gen_highest
                    assign provider_sel[priority_t] = upd_hit_vec[priority_t];
                    assign alloc_sel[priority_t] =
                        tage_miss && alloc_eligible_vec[priority_t];
                end else begin : gen_lower
                    assign provider_sel[priority_t] =
                        upd_hit_vec[priority_t] &&
                        !(|upd_hit_vec[TAGE_TABLE_COUNT-1:priority_t+1]);
                    assign alloc_sel[priority_t] =
                        tage_miss && alloc_eligible_vec[priority_t] &&
                        !(|alloc_eligible_vec[
                            TAGE_TABLE_COUNT-1:priority_t+1]);
                end
            end

            assign provider_found = |provider_sel;
            assign upd_pred = provider_found ?
                (|(provider_sel & upd_ctr_taken_vec)) : tage_base_pred_q;
            assign tage_update =
                tage_init_done && tage_update_valid_q;
            assign tage_miss = tage_update && (upd_pred != tage_real_taken_q);
            wire [TAGE_TABLE_COUNT-1:0] provider_wr_sel;
            wire [TAGE_TABLE_COUNT-1:0] tage_wr;
            wire [TAGE_ENTRY_WIDTH-1:0] tage_wr_entry [0:TAGE_TABLE_COUNT-1];
            reg [TAGE_TABLE_COUNT-1:0] tage_wr_q;
            wire [TAGE_INDEX_WIDTH-1:0]
                tage_wr_idx_q [0:TAGE_TABLE_COUNT-1];
            wire tage_wr_update_index_match_q [0:TAGE_TABLE_COUNT-1];
            // 实际写入时 valid 恒为一，直接复用已对齐的写使能位；
            // payload 寄存器只保存其余字段，不改变写入节拍或前递选择。
            reg [TAGE_VALID_LSB-1:0]
                tage_wr_payload_q [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0]
                tage_wr_entry_q [0:TAGE_TABLE_COUNT-1];
            assign provider_wr_sel =
                {TAGE_TABLE_COUNT{tage_update}} & provider_sel;
            assign tage_wr = provider_wr_sel | alloc_sel;

            // 寄存完整写入决定RAM 写使能和地址仅来自该级；异步表读取、标签比较及跨表优先级均在这些触发器结束，
            // 不再于同拍驱动 LUTRAM WE 引脚
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_wr_q <= {TAGE_TABLE_COUNT{1'b0}};
                end else if (!tage_init_done) begin
                    tage_wr_q <= {TAGE_TABLE_COUNT{1'b0}};
                end else begin
                    tage_wr_q <= tage_wr;
                end
            end

            // 写地址级使用同一份折叠地址更新信息当前级由参数证明相同时可共享，
            // 表数据项和使能仍各自独立
            if (TAGE_UPDATE_METADATA_SHARED) begin : gen_shared_tage_write_index
                reg [TAGE_INDEX_WIDTH-1:0] tage_wr_idx_state_q;
                reg tage_wr_update_index_match_state_q;
                for (genvar shared_t = 0;
                     shared_t < TAGE_TABLE_COUNT;
                     shared_t = shared_t + 1) begin : gen_shared_tage_write_index_view
                    assign tage_wr_idx_q[shared_t] = tage_wr_idx_state_q;
                    assign tage_wr_update_index_match_q[shared_t] =
                        tage_wr_update_index_match_state_q;
                end
                always_ff @(posedge clk) begin
                    tage_wr_idx_state_q <= upd_idx[0];
                    tage_wr_update_index_match_state_q <=
                        (upd_idx[0] == upd_idx_in[0]);
                end
            end else begin : gen_per_table_tage_write_index
                for (genvar index_t = 0;
                     index_t < TAGE_TABLE_COUNT;
                     index_t = index_t + 1) begin : gen_tage_write_index
                    reg [TAGE_INDEX_WIDTH-1:0] tage_wr_idx_state_q;
                    reg tage_wr_update_index_match_state_q;
                    assign tage_wr_idx_q[index_t] = tage_wr_idx_state_q;
                    assign tage_wr_update_index_match_q[index_t] =
                        tage_wr_update_index_match_state_q;
                    always_ff @(posedge clk) begin
                        tage_wr_idx_state_q <= upd_idx[index_t];
                        tage_wr_update_index_match_state_q <=
                            (upd_idx[index_t] == upd_idx_in[index_t]);
                    end
                end
            end

            genvar table_t;
            // 每张 TAGE 表保留一份可综合为分布式 RAM 的双读端存储。
            // 两个读端分别服务当前预测和训练读取旧表项。
            for (table_t = 0; table_t < TAGE_TABLE_COUNT; table_t = table_t + 1) begin : gen_tage_table
                wire [1:0] provider_wr_useful =
                    (!tage_miss && (upd_pred == tage_real_taken_q)) ?
                    ((tage_upd_useful[table_t] == 2'b11) ?
                        tage_upd_useful[table_t] :
                        tage_upd_useful[table_t] + 2'b01) :
                    tage_upd_useful[table_t];
                wire [1:0] provider_wr_ctr = tage_real_taken_q ?
                    ((tage_upd_ctr[table_t] == STRONG_TAKEN) ?
                        tage_upd_ctr[table_t] :
                        tage_upd_ctr[table_t] + 2'b01) :
                    ((tage_upd_ctr[table_t] == STRONG_NOT_TAKEN) ?
                        tage_upd_ctr[table_t] :
                        tage_upd_ctr[table_t] - 2'b01);
                wire [TAGE_ENTRY_WIDTH-1:0] provider_wr_entry =
                    {1'b1, tage_upd_tag[table_t], provider_wr_useful,
                     provider_wr_ctr};
                wire [TAGE_ENTRY_WIDTH-1:0] alloc_wr_entry =
                    {1'b1, upd_tag[table_t], 2'b00,
                     tage_real_taken_q ? STRONG_TAKEN : STRONG_NOT_TAKEN};

                assign tage_wr_entry[table_t] =
                    alloc_sel[table_t] ? alloc_wr_entry :
                    provider_wr_sel[table_t] ? provider_wr_entry :
                    tage_upd_entry[table_t];

                // 数据项仅在配套 tage_wr_q 置位时有效每拍都捕获 payload，
                // 写入和前递时由同拍对齐的 tage_wr_q 恢复 valid 位。
                // 非阻塞语义使物理 RAM 写入沿时的前一数据项与先前置位的 tage_wr_q 对齐
                always_ff @(posedge clk) begin
                    tage_wr_payload_q[table_t] <=
                        tage_wr_entry[table_t][TAGE_VALID_LSB-1:0];
                end
                assign tage_wr_entry_q[table_t] =
                    {tage_wr_q[table_t], tage_wr_payload_q[table_t]};

                // 单表版本只保存当前预测和训练所需的两个异步读端。
                // 初始化与同址前递仍留在表旁，避免将训练控制扩展到 RAM 接口。
                wire [TAGE_INDEX_WIDTH-1:0] tage_ram_write_idx =
                    tage_init_done ? tage_wr_idx_q[table_t] : tage_init_idx;
                wire tage_ram_write_enable =
                    !tage_init_done || tage_wr_q[table_t];
                wire [TAGE_ENTRY_WIDTH-1:0] tage_ram_write_entry =
                    tage_init_done ? tage_wr_entry_q[table_t] :
                    {TAGE_ENTRY_WIDTH{1'b0}};
                wire [TAGE_INDEX_WIDTH-1:0] tage_ram_pred_addr;
                wire [TAGE_INDEX_WIDTH-1:0] tage_ram_update_addr;
                wire [TAGE_INDEX_WIDTH-1:0] tage_ram_write_addr;
                for (genvar ram_addr_bit = 0;
                     ram_addr_bit < TAGE_INDEX_WIDTH;
                     ram_addr_bit = ram_addr_bit + 1) begin : gen_tage_ram_addr_bit
                    if ((TAGE_INDEX_WIDTH >= 7) &&
                             (ram_addr_bit == (table_t[0] ? 0 : 1))) begin
                        assign tage_ram_pred_addr[ram_addr_bit] =
                            tage_idx[table_t][TAGE_INDEX_WIDTH-1];
                        assign tage_ram_update_addr[ram_addr_bit] =
                            upd_idx[table_t][TAGE_INDEX_WIDTH-1];
                        assign tage_ram_write_addr[ram_addr_bit] =
                            tage_ram_write_idx[TAGE_INDEX_WIDTH-1];
                    end else if ((TAGE_INDEX_WIDTH >= 7) &&
                                 (ram_addr_bit == (TAGE_INDEX_WIDTH - 1))) begin
                        assign tage_ram_pred_addr[ram_addr_bit] =
                            tage_idx[table_t][table_t[0] ? 0 : 1];
                        assign tage_ram_update_addr[ram_addr_bit] =
                            upd_idx[table_t][table_t[0] ? 0 : 1];
                        assign tage_ram_write_addr[ram_addr_bit] =
                            tage_ram_write_idx[table_t[0] ? 0 : 1];
                    end else begin
                        assign tage_ram_pred_addr[ram_addr_bit] =
                            tage_idx[table_t][ram_addr_bit];
                        assign tage_ram_update_addr[ram_addr_bit] =
                            upd_idx[table_t][ram_addr_bit];
                        assign tage_ram_write_addr[ram_addr_bit] =
                            tage_ram_write_idx[ram_addr_bit];
                    end
                end
                wire tage_pred_forward =
                    tage_init_done && tage_wr_q[table_t] &&
                    (tage_wr_idx_q[table_t] == tage_idx[table_t]);
                wire tage_update_forward =
                    tage_init_done && tage_wr_q[table_t] &&
                    tage_wr_update_index_match_q[table_t];
                wire [TAGE_ENTRY_WIDTH-1:0] tage_pred_entry_mem;
                wire [TAGE_ENTRY_WIDTH-1:0] tage_update_entry_mem;
                gnrl_ram_2r1w_async #(
                    .DATA_WIDTH (TAGE_ENTRY_WIDTH),
                    .ADDR_WIDTH (TAGE_INDEX_WIDTH),
                    .DEPTH      (TAGE_ENTRIES)
                ) u_tage_ram (
                    .clk            (clk),
                    .write_enable_i (tage_ram_write_enable),
                    .write_addr_i   (tage_ram_write_addr),
                    .write_data_i   (tage_ram_write_entry),
                    .read0_addr_i   (tage_ram_pred_addr),
                    .read0_data_o   (tage_pred_entry_mem),
                    .read1_addr_i   (tage_ram_update_addr),
                    .read1_data_o   (tage_update_entry_mem)
                );

                assign tage_pred_entry[table_t] = tage_pred_forward ?
                    tage_wr_entry_q[table_t] : tage_pred_entry_mem;
                assign tage_upd_entry[table_t] = tage_update_forward ?
                    tage_wr_entry_q[table_t] : tage_update_entry_mem;
            end

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    tage_init_done <= 1'b0;
                    tage_init_idx <= {TAGE_INDEX_WIDTH{1'b0}};
                end else if (!tage_init_done) begin
                    if (tage_init_idx == TAGE_LAST_INDEX) begin
                        tage_init_done <= 1'b1;
                    end else begin
                        tage_init_idx <= tage_init_idx + 1'b1;
                    end
                end
            end

        end else begin : gen_no_tage
            assign tage_pred_taken = bht_weak ? btfn_pred_taken : bht_pred_taken;
        end
    endgenerate

    wire base_branch_dir_pred =
        ENABLE_BPU_TAGE ? tage_pred_taken :
        (bht_weak ? btfn_pred_taken : bht_pred_taken);
    wire branch_dir_pred = loop_pred_ready ? loop_pred_taken : base_branch_dir_pred;
    wire ras_nonempty = RAS_ENABLED && |ras_sp;
    wire [RAS_PTR_WIDTH-1:0] ras_top_ptr =
        ras_sp - {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
    wire [RAS_INDEX_WIDTH-1:0] ras_top_index =
        ras_nonempty ? ras_top_ptr[RAS_INDEX_WIDTH-1:0] :
                       {RAS_INDEX_WIDTH{1'b0}};
    wire [`INST_ADDR_WIDTH-1:0] ras_target =
        ras_nonempty ? ras_stack[ras_top_index] : btb_hit_target;
    reg predict_taken;
    reg predict_branch;
    reg predict_jalr;
    reg [`INST_ADDR_WIDTH-1:0] predict_target;
    // C 扩展和固定宽度取指分别在下面的生成块中提供已发布的预测结果。
    // 固定宽度模式由查询地址寄存器 query_pc_q 和查询全局历史寄存器 query_ghr_q
    // 驱动 BTB、BHT 和可选 TAGE 的异步读端，并在本周期产生 query_pc_q 的预测结果。
    wire published_pred_taken;
    wire published_pred_branch;
    wire published_pred_jalr;
    wire [`INST_ADDR_WIDTH-1:0] published_pred_target;
    wire [GHR_WIDTH-1:0] published_pred_ghr;
    wire fetch_meta_live_taken;
    wire fetch_meta_live_branch;
    wire fetch_meta_live_jalr;
    wire [GHR_WIDTH-1:0] fetch_meta_live_ghr;
    // 固定宽度模式在“预测错误时回滚的地址”或中断入口之后，需要先跳过
    // 该地址本身的预测。prediction_suspended 由 IFU 延迟一周期的
    // suspend_after_jump_token_i 与本地 suspend_after_jump_hold_q 组成，
    // 不直接接收当前周期的 BRU 或中断组合控制。
    wire prediction_suspended;

    // 当前候选先按 BTB 类别生成基础预测，再叠加方向预测器的结果
    always_comb begin
        predict_taken = 1'b0;
        predict_branch = 1'b0;
        predict_jalr = 1'b0;
        // 目标总线仅在 predict_taken 置位时使用若在该总线上保留顺序 PC，
        // 会在 IFU 自身跳转选择器之前增加冗余的 PC+4/BTB 目标选择器
        predict_target = btb_hit_target;

        if (btb_hit) begin
            unique case (btb_hit_kind)
                `BPKIND_BRANCH: begin
                    predict_taken = branch_dir_pred;
                    predict_branch = branch_dir_pred;
                end
                `BPKIND_JAL,
                `BPKIND_CALL: begin
                    predict_taken = 1'b1;
                    predict_target = btb_hit_target;
                end
                `BPKIND_RET: begin
                    predict_taken = 1'b1;
                    predict_jalr = 1'b1;
                    predict_target = ras_target;
                end
                `BPKIND_INDIRECT,
                `BPKIND_ICALL: begin
                    predict_taken = 1'b1;
                    predict_jalr = 1'b1;
                    predict_target = btb_hit_target;
                end
                default: begin
                end
            endcase
        end
    end

    assign branch_taken_o =
        pc_valid_i && !prediction_suspended && published_pred_taken;
    assign branch_addr_o = prediction_suspended ?
        {`INST_ADDR_WIDTH{1'b0}} : published_pred_target;
    assign pred_taken_o =
        pc_valid_i && !prediction_suspended && published_pred_taken;
    assign is_pred_branch_o =
        pc_valid_i && !prediction_suspended && published_pred_branch;
    assign is_pred_jalr_o =
        pc_valid_i && !prediction_suspended && published_pred_jalr;
    // prediction_suspended 有效时，针对“预测错误时回滚的地址”或中断入口地址的
    // AXI 请求仅保存查询 GHR；预测方向、条件分支/JALR 类别和目标地址均置零。
    // 发生地址重定向的周期，AXI AR 通道仍可能接受重定向前 PC 的请求；AXI 清理
    // 逻辑会丢弃该请求所属的批次，因此保留其原有预测类别，避免当前 BRU 或中断
    // 的组合控制扇入预测元数据 RAM 的写数据。
    assign fetch_meta_live_taken =
        !prediction_suspended && published_pred_taken;
    assign fetch_meta_live_branch =
        !prediction_suspended && published_pred_branch;
    assign fetch_meta_live_jalr =
        !prediction_suspended && published_pred_jalr;
    assign pred_target_o = prediction_suspended ?
        {`INST_ADDR_WIDTH{1'b0}} : published_pred_target;
    assign pred_ghr_o = fetch_meta_live_ghr;

    // 每个已接受的 AXI 读地址都要保存与该地址对应的预测方向、控制流类别、
    // 目标地址和 GHR，直到同一请求的指令响应到达。地址 FIFO 与指令 FIFO 使用
    // 相同的槽编号传递这份元数据；地址写入与响应侧复制均使用非阻塞赋值，因此
    // 响应在同一时钟沿只能观察到写入前的槽内容，不会与新请求交叉配对。
    generate
        if (!ENABLE_C) begin : gen_fetch_meta_fifo
            localparam int FETCH_META_FLAGS_WIDTH = 3;
            localparam int FETCH_META_DATA_WIDTH =
                `INST_ADDR_WIDTH + BPU_GHR_BITS;
            localparam int FETCH_META_WIDTH =
                FETCH_META_FLAGS_WIDTH + FETCH_META_DATA_WIDTH;
            function automatic logic [FETCH_META_FLAGS_WIDTH-1:0]
            fetch_meta_flags_code(
                input logic [FETCH_META_FLAGS_WIDTH-1:0] flags_i
            );
                begin
                    case (flags_i)
                        3'b000: fetch_meta_flags_code = 3'b000;
                        3'b001: fetch_meta_flags_code = 3'b001;
                        3'b010: fetch_meta_flags_code = 3'b110;
                        3'b011: fetch_meta_flags_code = 3'b111;
                        3'b100: fetch_meta_flags_code = 3'b100;
                        3'b101: fetch_meta_flags_code = 3'b101;
                        3'b110: fetch_meta_flags_code = 3'b010;
                        3'b111: fetch_meta_flags_code = 3'b011;
                        default: fetch_meta_flags_code = flags_i;
                    endcase
                end
            endfunction
            wire [FETCH_META_FLAGS_WIDTH-1:0] live_fetch_meta_flags = {
                fetch_meta_live_taken,
                fetch_meta_live_branch,
                fetch_meta_live_jalr
            };
            wire [FETCH_META_FLAGS_WIDTH-1:0] stored_live_fetch_meta_flags =
                fetch_meta_flags_code(live_fetch_meta_flags);
            wire [FETCH_META_DATA_WIDTH-1:0] live_fetch_meta_data = {
                prediction_suspended ? {`INST_ADDR_WIDTH{1'b0}} :
                                       pred_target_o,
                fetch_meta_live_ghr
            };
            // 方向和控制流类别是窄的控制字段。将它们拆成显式双槽寄存器，
            // 避免 qGHR--TAGE 预测路径再进入宽元数据 LUTRAM 的数据端；地址
            // 和历史仍使用原有异步读槽阵列。不能把以下四个槽改回索引数组，
            // 否则综合会重新推断为 LUTRAM。
            reg [FETCH_META_FLAGS_WIDTH-1:0] fetch_addr_meta_flags0_q;
            reg [FETCH_META_FLAGS_WIDTH-1:0] fetch_addr_meta_flags1_q;
            reg [FETCH_META_FLAGS_WIDTH-1:0] fetch_inst_meta_flags0_q;
            reg [FETCH_META_FLAGS_WIDTH-1:0] fetch_inst_meta_flags1_q;
            reg [FETCH_META_DATA_WIDTH-1:0] fetch_addr_meta_data [0:1];
            reg [FETCH_META_DATA_WIDTH-1:0] fetch_inst_meta_data [0:1];

            // 保留原有层次化观察名，供定向回归检查地址 FIFO 的完整元数据。
            // 这些拼接 wire 不作为综合逻辑的输入，运行时数据使用上面的分离存储。
            wire [FETCH_META_WIDTH-1:0] fetch_addr_meta [0:1];
            wire [FETCH_META_WIDTH-1:0] fetch_inst_meta [0:1];
            assign fetch_addr_meta[0] = {
                fetch_meta_flags_code(fetch_addr_meta_flags0_q),
                fetch_addr_meta_data[0]};
            assign fetch_addr_meta[1] = {
                fetch_meta_flags_code(fetch_addr_meta_flags1_q),
                fetch_addr_meta_data[1]};
            assign fetch_inst_meta[0] = {
                fetch_meta_flags_code(fetch_inst_meta_flags0_q),
                fetch_inst_meta_data[0]};
            assign fetch_inst_meta[1] = {
                fetch_meta_flags_code(fetch_inst_meta_flags1_q),
                fetch_inst_meta_data[1]};

            // memory[1'bx] 的读结果是 X，而三元选择在两个槽相同时会错误地
            // 返回已知值。因此显式保留未知读指针的 memory 语义。
            reg [FETCH_META_FLAGS_WIDTH-1:0] selected_fetch_addr_stored_flags;
            reg [FETCH_META_FLAGS_WIDTH-1:0] selected_fetch_inst_stored_flags;
            always_comb begin
                case (fetch_meta_addr_rd_ptr_i)
                    1'b0: selected_fetch_addr_stored_flags =
                        fetch_addr_meta_flags0_q;
                    1'b1: selected_fetch_addr_stored_flags =
                        fetch_addr_meta_flags1_q;
                    default: selected_fetch_addr_stored_flags =
                        {FETCH_META_FLAGS_WIDTH{1'bx}};
                endcase

                case (fetch_meta_inst_rd_ptr_i)
                    1'b0: selected_fetch_inst_stored_flags =
                        fetch_inst_meta_flags0_q;
                    1'b1: selected_fetch_inst_stored_flags =
                        fetch_inst_meta_flags1_q;
                    default: selected_fetch_inst_stored_flags =
                        {FETCH_META_FLAGS_WIDTH{1'bx}};
                endcase
            end

            wire [FETCH_META_FLAGS_WIDTH-1:0] selected_fetch_addr_flags =
                fetch_meta_flags_code(selected_fetch_addr_stored_flags);
            wire [FETCH_META_FLAGS_WIDTH-1:0] selected_fetch_inst_flags =
                fetch_meta_flags_code(selected_fetch_inst_stored_flags);

            wire [FETCH_META_DATA_WIDTH-1:0] selected_fetch_meta_data =
                fetch_meta_inst_empty_i ?
                    fetch_addr_meta_data[fetch_meta_addr_rd_ptr_i] :
                    fetch_inst_meta_data[fetch_meta_inst_rd_ptr_i];
            wire [FETCH_META_FLAGS_WIDTH-1:0] selected_fetch_meta_flags =
                fetch_meta_inst_empty_i ?
                    selected_fetch_addr_flags : selected_fetch_inst_flags;
            wire [FETCH_META_WIDTH-1:0] selected_fetch_meta = {
                selected_fetch_meta_flags, selected_fetch_meta_data};

            always_ff @(posedge clk) begin
                if (fetch_meta_addr_push_i) begin
                    fetch_addr_meta_data[fetch_meta_addr_push_ptr_i] <=
                        live_fetch_meta_data;
                    // memory[1'bx] <= value 不写入任何槽；不能用 if (ptr)，
                    // 后者会把 X/Z 当作假而错误改写 slot0。
                    case (fetch_meta_addr_push_ptr_i)
                        1'b0: fetch_addr_meta_flags0_q <=
                            stored_live_fetch_meta_flags;
                        1'b1: fetch_addr_meta_flags1_q <=
                            stored_live_fetch_meta_flags;
                        default: begin
                        end
                    endcase
                end

                if (fetch_meta_inst_push_i) begin
                    fetch_inst_meta_data[fetch_meta_inst_wr_ptr_i] <=
                        fetch_addr_meta_data[fetch_meta_addr_rd_ptr_i];
                    case (fetch_meta_inst_wr_ptr_i)
                        1'b0: fetch_inst_meta_flags0_q <=
                            selected_fetch_addr_stored_flags;
                        1'b1: fetch_inst_meta_flags1_q <=
                            selected_fetch_addr_stored_flags;
                        default: begin
                        end
                    endcase
                end
            end

            assign {
                fetch_pred_taken_o,
                fetch_is_pred_branch_o,
                fetch_is_pred_jalr_o,
                fetch_pred_target_o,
                fetch_pred_ghr_o
            } = selected_fetch_meta;
        end else begin : gen_no_fetch_meta_fifo
            assign fetch_pred_taken_o = 1'b0;
            assign fetch_is_pred_branch_o = 1'b0;
            assign fetch_is_pred_jalr_o = 1'b0;
            assign fetch_pred_target_o = {`INST_ADDR_WIDTH{1'b0}};
            assign fetch_pred_ghr_o = {BPU_GHR_BITS{1'b0}};
        end
    endgenerate

    wire [BTB_INDEX_WIDTH-1:0] update_btb_idx =
        update_pc_i[BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
        (BTB_INDEX_FOLD_ACTIVE ?
            BTB_INDEX_WIDTH'({5'b0, update_pc_i[9], update_pc_i[10]}) :
            {BTB_INDEX_WIDTH{1'b0}});
    wire [BTB_TAG_WIDTH-1:0] update_btb_tag =
        update_pc_i[`INST_ADDR_WIDTH-1:BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] update_btb_entry =
        {(update_kind_i != `BPKIND_INVALID),
         update_backward_i, update_btb_tag, update_kind_i, update_target_i};
    wire update_is_branch = update_valid_i && (update_kind_i == `BPKIND_BRANCH);
    wire update_backward = update_backward_i;
    wire [1:0] bht_update_ctr = real_taken_i ?
        ((bht_update_ctr_raw == STRONG_TAKEN) ?
            bht_update_ctr_raw : bht_update_ctr_raw + 2'b01) :
        ((bht_update_ctr_raw == STRONG_NOT_TAKEN) ?
            bht_update_ctr_raw : bht_update_ctr_raw - 2'b01);

    // 初始化写优先于训练写，与原单端口数组的同沿语义保持一致。
    wire bht_write_enable = !bht_init_done || update_is_branch;
    wire [BHT_INDEX_WIDTH-1:0] bht_write_idx =
        bht_init_done ? update_bht_idx : bht_init_idx;
    wire [1:0] bht_write_entry =
        bht_init_done ? bht_update_ctr : WEAK_NOT_TAKEN;

    gnrl_ram_2r1w_async #(
        .DATA_WIDTH (2),
        .ADDR_WIDTH (BHT_INDEX_WIDTH),
        .DEPTH      (BHT_ENTRIES)
    ) u_bht (
        .clk            (clk),
        .write_enable_i (bht_write_enable),
        .write_addr_i   (bht_write_idx),
        .write_data_i   (bht_write_entry),
        .read0_addr_i   (bht_idx),
        .read0_data_o   (bht_ctr_raw),
        .read1_addr_i   (update_bht_idx),
        .read1_data_o   (bht_update_ctr_raw)
    );

    wire btb_update_write = update_valid_i &&
        ((update_kind_i != `BPKIND_BRANCH) || real_taken_i);
    wire btb_write_enable = !btb_init_done || btb_update_write;
    wire [BTB_INDEX_WIDTH-1:0] btb_write_idx =
        btb_init_done ? update_btb_idx : btb_init_idx;
    wire [BTB_ENTRY_WIDTH-1:0] btb_write_entry =
        btb_init_done ? update_btb_entry : {BTB_ENTRY_WIDTH{1'b0}};

    gnrl_ram_1r1w_async #(
        .DATA_WIDTH (BTB_ENTRY_WIDTH),
        .ADDR_WIDTH (BTB_INDEX_WIDTH),
        .DEPTH      (BTB_SETS)
    ) u_btb (
        .clk            (clk),
        .write_enable_i (btb_write_enable),
        .write_addr_i   (btb_write_idx),
        .write_data_i   (btb_write_entry),
        .read_addr_i    (btb_idx),
        .read_data_o    (btb_hit_entry)
    );

    wire [LOOP_INDEX_WIDTH-1:0] loop_update_index =
        update_pc_i[PC_ALIGN_BITS+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] loop_update_tag =
        update_pc_i[LOOP_TAG_LSB+:LOOP_TAG_WIDTH];
    wire loop_update_hit =
        ENABLE_LOOP_PRED &&
        loop_valid[loop_update_index] &&
        (loop_tag[loop_update_index] == loop_update_tag);
    wire loop_iter_sat = &loop_iter[loop_update_index];
    wire [LOOP_COUNT_WIDTH-1:0] loop_observed_trip =
        loop_iter_sat ? {LOOP_COUNT_WIDTH{1'b1}} :
                        (loop_iter[loop_update_index] +
                         {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});

    integer loop_i;
    // 循环预测训练状态机只更新已恢复的后向分支，饱和计数避免迭代次数回绕
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (loop_i = 0; loop_i < LOOP_ENTRIES; loop_i = loop_i + 1) begin
                loop_valid[loop_i] <= 1'b0;
                loop_tag[loop_i] <= {LOOP_TAG_WIDTH{1'b0}};
                loop_trip[loop_i] <= {LOOP_COUNT_WIDTH{1'b0}};
                loop_iter[loop_i] <= {LOOP_COUNT_WIDTH{1'b0}};
                loop_conf[loop_i] <= 2'b00;
            end
        end else begin
            if (ENABLE_LOOP_PRED && update_is_branch && update_backward) begin
                if (!loop_update_hit) begin
                    loop_valid[loop_update_index] <= 1'b1;
                    loop_tag[loop_update_index] <= loop_update_tag;
                    loop_trip[loop_update_index] <= {LOOP_COUNT_WIDTH{1'b0}};
                    loop_iter[loop_update_index] <=
                        real_taken_i ? {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1} :
                                       {LOOP_COUNT_WIDTH{1'b0}};
                    loop_conf[loop_update_index] <= 2'b00;
                end else if (real_taken_i) begin
                    if (!loop_iter_sat) begin
                        loop_iter[loop_update_index] <=
                            loop_iter[loop_update_index] +
                            {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1};
                    end
                end else begin
                    if ((loop_trip[loop_update_index] == loop_observed_trip) &&
                        (loop_trip[loop_update_index] != {LOOP_COUNT_WIDTH{1'b0}})) begin
                        if (loop_conf[loop_update_index] != 2'b11) begin
                            loop_conf[loop_update_index] <= loop_conf[loop_update_index] + 2'b01;
                        end
                    end else begin
                        loop_trip[loop_update_index] <= loop_observed_trip;
                        loop_conf[loop_update_index] <= 2'b00;
                    end
                    loop_iter[loop_update_index] <= {LOOP_COUNT_WIDTH{1'b0}};
                end
            end
        end
    end

    // 压缩指令模式使用提交顺序的全局历史；固定宽度模式将查询地址和投机
    // 历史成对保存。两组状态由静态参数隔离，未选中的寄存器不会进入硬件。
    generate
        if (ENABLE_C) begin : gen_c_predictor_state
            reg [GHR_WIDTH-1:0] c_ghr_q;
            wire [GHR_WIDTH-1:0] c_ghr_after_update;
            wire c_update_is_control =
                update_valid_i && (update_kind_i != `BPKIND_INVALID);

            if (GHR_WIDTH == 1) begin : gen_single_bit_c_ghr_update
                assign c_ghr_after_update = real_taken_i;
            end else begin : gen_multi_bit_c_ghr_update
                assign c_ghr_after_update =
                    {c_ghr_q[GHR_WIDTH-2:0], real_taken_i};
            end

            // 训练在当前时钟沿写入时，当前查询可见的历史与更新后的状态保持一致。
            assign predictor_ghr =
                (update_valid_i && (update_kind_i != `BPKIND_INVALID)) ?
                c_ghr_after_update : c_ghr_q;
            assign predictor_pc = pc_i;
            assign published_pred_taken = predict_taken;
            assign published_pred_branch = predict_branch;
            assign published_pred_jalr = predict_jalr;
            assign published_pred_target = predict_target;
            assign published_pred_ghr = predictor_ghr;
            assign fetch_meta_live_ghr = predictor_ghr;
            assign prediction_suspended = 1'b0;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    c_ghr_q <= {GHR_WIDTH{1'b0}};
                end else if (c_update_is_control) begin
                    c_ghr_q <= c_ghr_after_update;
                end
            end
        end else begin : gen_no_c_predictor_state
            // 固定宽度模式保存下一次查询的地址和条件分支历史。下一周期由
            // 这组寄存器驱动唯一的异步 BTB、BHT 和 TAGE 读取。
            reg [`INST_ADDR_WIDTH-1:0] query_pc_q;
            reg [GHR_WIDTH-1:0]        query_ghr_q;
            // 每一拍保存当前查询历史的上一拍值。IFU 的恢复标记在 BRU 或中断
            // 改写架构 PC 后才于下一拍到达本模块；因此标记首次有效时，这个值正是
            // 地址改写发生前的查询历史。它是查询状态快照，不是与发生重定向的那条
            // 指令绑定的精确提交历史；若要精确恢复，需要另行提供与 BRU 对齐的
            // 历史信息。
            reg [GHR_WIDTH-1:0]        previous_query_ghr_q;
            // IFU 的一拍恢复标记在 AXI 读地址通道背压时不足以覆盖整个恢复窗口。
            // 此寄存器只在“预测错误时回滚的地址”或中断入口尚未完成 AXI 地址
            // 握手时延长预测关闭状态；它不接收当前 BRU 的组合控制。
            reg                        suspend_after_jump_hold_q;
            wire [GHR_WIDTH-1:0]       query_ghr_after_predict;
            wire                        normal_query_pred_taken;
            wire [`INST_ADDR_WIDTH-1:0] normal_query_pc_next;
            wire [`INST_ADDR_WIDTH-1:0] suspend_after_jump_query_pc;
            wire [GHR_WIDTH-1:0]       suspend_after_jump_query_ghr;
            wire                        suspend_after_jump_active;
            wire                        normal_query_advance;

            // 只有已识别为条件分支的预测结果会推进查询历史。条件方向错误
            // 由下方的专用恢复分支写入执行级已经计算好的历史值。
            if (GHR_WIDTH == 1) begin : gen_single_bit_query_ghr
                assign query_ghr_after_predict = branch_dir_pred;
            end else begin : gen_multi_bit_query_ghr
                assign query_ghr_after_predict =
                    {query_ghr_q[GHR_WIDTH-2:0], branch_dir_pred};
            end

            assign predictor_pc = query_pc_q;
            assign predictor_ghr = query_ghr_q;
            assign published_pred_taken = predict_taken;
            assign published_pred_branch = predict_branch;
            assign published_pred_jalr = predict_jalr;
            assign published_pred_target = predict_target;
            assign published_pred_ghr = query_ghr_q;

            // 普通取指的 qPC 后继在预测器内部形成：预测为跳转时采用最终目标
            // 地址，顺序执行时采用当前 qPC 加 4。这里故意不使用 pc_valid_i：
            // pc_valid_i 会因 BRU 地址重定向而被清零，若把它接入这个选择器，
            // BRU 的控制又会进入 query_pc_q 的数据路径。这里使用的预测结果只
            // 更新 query_pc_q；它不驱动架构取指 PC、AXI 清理或取指元数据。
            // `published_pred_target` 已包含 RAS 选择后的 RET 目标，不能替换为
            // 原始 BTB 目标地址。
            assign normal_query_pred_taken = published_pred_taken;
            assign normal_query_pc_next = normal_query_pred_taken ?
                published_pred_target : query_pc_q + `INST_ADDR_WIDTH'd4;

            // `pc_i` 是 IFU 已寄存的架构取指 PC。suspend 有效时，BPU 不查询
            // “预测错误时回滚的地址”或中断入口本身，而是把查询地址预置为该
            // 已寄存 PC 的顺序后继 PC+4。该加法器不接收 BRU 的跳转地址总线。
            assign suspend_after_jump_query_pc = pc_i + `INST_ADDR_WIDTH'd4;

            // 预测关闭状态由 IFU 已寄存的一拍恢复标记和本地背压保持状态组成。
            // 没有背压时只持续一个周期；若“预测错误时回滚的地址”或中断入口
            // 尚未完成 AXI 地址握手，本地保持状态会延长关闭时间。二者都不会
            // 选择当前 BRU 的地址，也不参与唯一预测表的读地址选择。
            assign suspend_after_jump_active = suspend_after_jump_token_i ||
                                                suspend_after_jump_hold_q;
            assign prediction_suspended = suspend_after_jump_active;
            assign normal_query_advance = lookup_advance_i &&
                                          !suspend_after_jump_active;

            // 预测被关闭时，首个回滚地址或中断入口请求携带地址改写前保存的
            // qGHR；若背压使关闭状态延长，则 qGHR 已在首个关闭周期恢复，可直接
            // 继续使用。其他预测元数据已在模块公共输出处置零。
            assign fetch_meta_live_ghr = prediction_suspended ?
                suspend_after_jump_query_ghr : query_ghr_q;
            assign suspend_after_jump_query_ghr = suspend_after_jump_token_i ?
                previous_query_ghr_q : query_ghr_q;

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    query_pc_q <= `PC_RESET_ADDR;
                    query_ghr_q <= {GHR_WIDTH{1'b0}};
                    previous_query_ghr_q <= {GHR_WIDTH{1'b0}};
                    suspend_after_jump_hold_q <= 1'b0;
                end else begin
                    // 无条件保存本拍更新前的 qGHR。该寄存器的数据和写使能不依赖
                    // 当前 BRU 或中断控制，因此它为下一拍恢复标记提供时序边界。
                    previous_query_ghr_q <= query_ghr_q;

                    // 条件方向预测错误拥有独立的早期恢复信息。中断优先时，上层
                    // 不会同时请求该专用恢复，所以它可以取消此前因背压延长的关闭状态。
                    if (cond_recovery_select_i) begin
                        suspend_after_jump_hold_q <= 1'b0;
                    end else if (suspend_after_jump_token_i) begin
                        // 当 token 首次有效且 lookup_advance_i 为 0 时，继续关闭预测，
                        // 直到 AXI AR 通道接受已寄存 IFU PC（回滚地址或中断入口）的请求。
                        suspend_after_jump_hold_q <= !lookup_advance_i;
                    end else if (suspend_after_jump_hold_q &&
                                 lookup_advance_i) begin
                        suspend_after_jump_hold_q <= 1'b0;
                    end

                    if (cond_recovery_select_i) begin
                        // 条件分支的实际下一条地址和该分支的预测历史由发射级同一项
                        // 流水数据保存，二者在此同步更新，不经过 BRU 的实际跳转地址总线。
                        query_pc_q <= cond_recovery_pc_i;
                        query_ghr_q <= cond_recovery_ghr_i;
                    end else if (suspend_after_jump_active) begin
                        // IFU 在上一拍已经把架构 PC 写为预测错误时回滚的地址或中断
                        // 入口。本周期 qPC 预置为这个已寄存地址的 PC+4，预测输出
                        // 保持关闭；不会读取或转发当前 BRU 的实际跳转地址。
                        query_pc_q <= suspend_after_jump_query_pc;
                        query_ghr_q <= suspend_after_jump_query_ghr;
                    end else if (normal_query_advance) begin
                        query_pc_q <= normal_query_pc_next;
                        if (btb_hit && (btb_hit_kind == `BPKIND_BRANCH)) begin
                            query_ghr_q <= query_ghr_after_predict;
                        end
                    end
                end
            end
        end
    endgenerate

    // BHT 与 RAS 时序块维护初始化和返回栈状态。
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bht_init_done <= 1'b0;
            bht_init_idx <= {BHT_INDEX_WIDTH{1'b0}};
            ras_sp <= {RAS_PTR_WIDTH{1'b0}};
        end else begin
            if (!bht_init_done) begin
                if (bht_init_idx == BHT_LAST_INDEX) begin
                    bht_init_done <= 1'b1;
                end
                bht_init_idx <= bht_init_idx + 1'b1;
            end

            if (RAS_ENABLED && update_valid_i &&
                ((update_kind_i == `BPKIND_CALL) ||
                 (update_kind_i == `BPKIND_ICALL))) begin
                if (ras_sp < RAS_DEPTH_VALUE) begin
                    ras_sp <= ras_sp + {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
                end
            end else if (RAS_ENABLED && update_valid_i && (update_kind_i == `BPKIND_RET)) begin
                if (ras_sp != {RAS_PTR_WIDTH{1'b0}}) begin
                    ras_sp <= ras_sp - {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
                end
            end
        end
    end

    // BTB 初始化状态机只清除有效位，目标与标签数据在无效时无需复位
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            btb_init_done <= 1'b0;
            btb_init_idx <= {BTB_INDEX_WIDTH{1'b0}};
        end else if (!btb_init_done) begin
            if (btb_init_idx == BTB_LAST_INDEX) begin
                btb_init_done <= 1'b1;
            end else begin
                btb_init_idx <= btb_init_idx + 1'b1;
            end
        end
    end

    // RAS 写入保留独立时序块；BTB 写入由其三个一读一写副本承担。
    always_ff @(posedge clk) begin
        if (RAS_ENABLED && update_valid_i &&
            ((update_kind_i == `BPKIND_CALL) ||
             (update_kind_i == `BPKIND_ICALL))) begin
            ras_stack[ras_sp[RAS_INDEX_WIDTH-1:0]] <= update_next_i;
        end
    end
endmodule
