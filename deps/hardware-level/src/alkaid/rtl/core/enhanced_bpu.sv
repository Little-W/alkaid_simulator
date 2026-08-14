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
    // 固定宽度模式的正常预测地址来自上一拍已经保存的预测结果。
    input wire [`INST_ADDR_WIDTH-1:0] pc_next_i,
    input wire                        pc_valid_i,
    // 该使能只控制 IFU 是否可以采用已寄存的跳转预测结果。它与
    // pc_valid_i 分开后，执行级发出的跳转请求仍会取消 AXI 取指，
    // 但不会从该请求绕回 PC 选择器并延长条件分支比较路径。
    input wire                        pc_select_enable_i,
    // 背压可保持PC，但只允许影响查询数据项寄存器使能，绝不能影响预测器读地址
    input wire                        lookup_advance_i,
    // lookup_recovery_valid_i 在 IFU 的 PC 寄存位置采样当前拍的跳转修正不得驱动增强 BPU 状态；PC 修正后的下一拍，本地恢复有效标志才可见
    input wire                        lookup_recovery_valid_i,
    // IFU 在前一拍已经写入修正后的 PC。本输入是该 PC 的顺序地址，供普通
    // 跳转、JAL、JALR 和中断之后的首次预测查询使用。
    input wire [`INST_ADDR_WIDTH-1:0] lookup_recovery_sequential_i,
    // 备用查询地址仅来自发射寄存位置；较晚的分支解析绝不选择 RAM 地址
    input wire                        lookahead_alt_valid_i,
    input wire [`INST_ADDR_WIDTH-1:0] lookahead_alt_pc_i,
    input wire [BPU_GHR_BITS-1:0]     lookahead_alt_ghr_i,
    // lookahead_alt_select_i 与直接条件恢复在同一沿寄存使用该选择状态位选择备用路，而不在下一拍进行 32 位 PC 比较
    input wire                        lookahead_alt_select_i,

    output wire                        branch_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,
    // 未门控的寄存预测用于形成常规投机查询地址；与 branch_taken_o 不同，它不依赖较晚到达的跳转修正或 pc_valid 门控
    output wire                        lookahead_taken_o,
    output wire [`INST_ADDR_WIDTH-1:0] lookahead_target_o,
    output wire [`INST_ADDR_WIDTH-1:0] lookahead_sequential_o,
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

    // BTB 的当前、备用和后继查询各使用一个独立的一读一写副本。
    reg btb_init_done;
    reg [BTB_INDEX_WIDTH-1:0] btb_init_idx;

    // 三份 BHT 副本各提供一个预测读取端和一个训练读取端。
    reg bht_init_done;
    reg [BHT_INDEX_WIDTH-1:0] bht_init_idx;
    reg [GHR_WIDTH-1:0] ghr;
    reg loop_valid [0:LOOP_ENTRIES-1];
    reg [LOOP_TAG_WIDTH-1:0] loop_tag [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_trip [0:LOOP_ENTRIES-1];
    reg [LOOP_COUNT_WIDTH-1:0] loop_iter [0:LOOP_ENTRIES-1];
    reg [1:0] loop_conf [0:LOOP_ENTRIES-1];

    // RAS 保存调用返回地址；栈指针饱和处理由后续时序块完成
    reg [`INST_ADDR_WIDTH-1:0] ras_stack [0:RAS_DEPTH-1];
    reg [RAS_PTR_WIDTH-1:0] ras_sp;

    // 普通跳转处理完成后，IFU 已在前一拍保存修正后的 PC。恢复查询只读取这个
    // 已寄存的顺序地址，避免本拍的执行级跳转结果进入预测器内部寄存器。
    wire [`INST_ADDR_WIDTH-1:0] recovery_lookup_pc =
        lookup_recovery_sequential_i;

    // 在非压缩时序目标中，predictor_pc 是已选定的下一取指地址预测结果先寄存，
    // 之后才能引导架构取指 PCC 模式保持原有解压后的查询方式
    wire [`INST_ADDR_WIDTH-1:0] predictor_pc;
    wire [`INST_ADDR_WIDTH-1:0] alternate_predictor_pc = lookahead_alt_pc_i;
    // 非压缩预读并行读取已寄存的顺序地址和跳转地址候选跳转通道保留预测器本地备用目标副本：
    // 处理器目标地址还会通过 IFU 预测信息扇出，不适合作为全部下一地址 BTB/BHT/TAGE 读地址的
    // 物理来源
    wire [`INST_ADDR_WIDTH-1:0] successor_predictor_pc;
    wire [`INST_ADDR_WIDTH-1:0] successor_predictor_lookup_pc;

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

    wire [BTB_INDEX_WIDTH-1:0] alt_btb_idx =
        alternate_predictor_pc[
            BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
        (BTB_INDEX_FOLD_ACTIVE ?
            BTB_INDEX_WIDTH'(
                {5'b0, alternate_predictor_pc[9], alternate_predictor_pc[10]}) :
            {BTB_INDEX_WIDTH{1'b0}});
    wire [BTB_TAG_WIDTH-1:0] alt_btb_pc_tag =
        alternate_predictor_pc[`INST_ADDR_WIDTH-1:
                               BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] alt_btb_hit_entry;
    wire [BTB_TAG_WIDTH-1:0] alt_btb_hit_tag =
        alt_btb_hit_entry[BTB_TAG_LSB +: BTB_TAG_WIDTH];
    wire alt_btb_hit_valid = alt_btb_hit_entry[BTB_VALID_LSB];
    wire alt_btb_tag_match;
    wire alt_btb_hit = btb_init_done && alt_btb_hit_valid &&
                       alt_btb_tag_match;
    wire [`BP_KIND_WIDTH-1:0] alt_btb_hit_kind =
        alt_btb_hit_entry[BTB_KIND_LSB +: `BP_KIND_WIDTH];
    wire [`INST_ADDR_WIDTH-1:0] alt_btb_hit_target =
        alt_btb_hit_entry[BTB_TARGET_LSB +: `INST_ADDR_WIDTH];
    wire alt_btb_hit_backward = alt_btb_hit_entry[BTB_BACKWARD_LSB];

    // 非压缩前瞻路径在每个下一地址候选旁保存按路独立的散列索引最终路选择状态只选择索引，
    // 避免其经过选择器、散列和 LUTRAMC 模式在对应生成分支中直接给出组合索引
    wire [BTB_INDEX_WIDTH-1:0] successor_btb_idx;
    wire [BTB_TAG_WIDTH-1:0] successor_btb_pc_tag =
        successor_predictor_lookup_pc[`INST_ADDR_WIDTH-1:
                                      BTB_INDEX_WIDTH+PC_ALIGN_BITS];
    wire [BTB_ENTRY_WIDTH-1:0] successor_btb_hit_entry;
    wire [BTB_TAG_WIDTH-1:0] successor_btb_hit_tag =
        successor_btb_hit_entry[BTB_TAG_LSB +: BTB_TAG_WIDTH];
    wire successor_btb_hit_valid =
        successor_btb_hit_entry[BTB_VALID_LSB];
    wire successor_btb_tag_match;
    // 三个查询地址各自完成 BTB 标签比较。综合器可将比较器与相邻的 LUTRAM
    // 输出逻辑合并，避免生成额外的中间信号和寄存器。
    assign btb_tag_match = (btb_hit_tag == btb_pc_tag);
    assign alt_btb_tag_match = (alt_btb_hit_tag == alt_btb_pc_tag);
    assign successor_btb_tag_match =
        (successor_btb_hit_tag == successor_btb_pc_tag);
    wire successor_btb_hit = btb_init_done && successor_btb_hit_valid &&
        successor_btb_tag_match;
    wire [`BP_KIND_WIDTH-1:0] successor_btb_hit_kind =
        successor_btb_hit_entry[BTB_KIND_LSB +: `BP_KIND_WIDTH];
    wire [`INST_ADDR_WIDTH-1:0] successor_btb_hit_target =
        successor_btb_hit_entry[BTB_TARGET_LSB +: `INST_ADDR_WIDTH];
    wire successor_btb_hit_backward =
        successor_btb_hit_entry[BTB_BACKWARD_LSB];

    // 非 C 查询与预测器状态更新在同一沿捕获，并使用捕获沿后可见的预测器状态
    // update_* 已在 EXU 寄存，因此可保持原有 GHR 语义，且不让当前分支比较组合锥进入预测器状态更新逻辑
    // 预测查询使用本拍训练后可见的历史值，保证相邻分支的历史次序正确
    wire [GHR_WIDTH-1:0] ghr_after_update;
    generate
        if (GHR_WIDTH == 1) begin : gen_single_bit_ghr_update
            assign ghr_after_update = real_taken_i;
        end else begin : gen_multi_bit_ghr_update
            assign ghr_after_update =
                {ghr[GHR_WIDTH-2:0], real_taken_i};
        end
    endgenerate

    wire [GHR_WIDTH-1:0] predictor_ghr =
        (!ENABLE_C && update_valid_i &&
         (update_kind_i != `BPKIND_INVALID)) ?
            ghr_after_update : ghr;
    // 备用路属于正在解析的直接分支发射数据项携带该分支预测时已按相反结果推进的历史，
    // 避免活动全局更新组合锥进入备用预测路的历史选择逻辑
    wire [GHR_WIDTH-1:0] alternate_predictor_ghr = lookahead_alt_ghr_i;

    wire [BHT_INDEX_WIDTH-1:0] predictor_ghr_bht_fold;
    wire [BHT_INDEX_WIDTH-1:0] alternate_ghr_bht_fold;
    wire [BHT_INDEX_WIDTH-1:0] update_ghr_bht_fold;
    // 历史折叠只取决于静态宽度。短历史直接连线或零扩展；长历史才展开
    // 固定异或项，避免引入独立组合模块边界。
    generate
        if (GHR_WIDTH == BHT_INDEX_WIDTH) begin : gen_bht_ghr_fold_direct
            assign predictor_ghr_bht_fold = predictor_ghr;
            assign alternate_ghr_bht_fold = alternate_predictor_ghr;
            assign update_ghr_bht_fold = update_ghr_i;
        end else if (GHR_WIDTH < BHT_INDEX_WIDTH) begin : gen_bht_ghr_fold_extend
            assign predictor_ghr_bht_fold =
                {{(BHT_INDEX_WIDTH-GHR_WIDTH){1'b0}}, predictor_ghr};
            assign alternate_ghr_bht_fold =
                {{(BHT_INDEX_WIDTH-GHR_WIDTH){1'b0}}, alternate_predictor_ghr};
            assign update_ghr_bht_fold =
                {{(BHT_INDEX_WIDTH-GHR_WIDTH){1'b0}}, update_ghr_i};
        end else begin : gen_bht_ghr_fold_xor
            for (genvar fold_bit = 0;
                 fold_bit < BHT_INDEX_WIDTH;
                 fold_bit = fold_bit + 1) begin : gen_bht_fold_bit
                wire [GHR_WIDTH-1:0] predictor_terms;
                wire [GHR_WIDTH-1:0] alternate_terms;
                wire [GHR_WIDTH-1:0] update_terms;

                for (genvar hist_bit = 0;
                     hist_bit < GHR_WIDTH;
                     hist_bit = hist_bit + 1) begin : gen_bht_hist_bit
                    if ((hist_bit % BHT_INDEX_WIDTH) == fold_bit) begin
                        assign predictor_terms[hist_bit] =
                            predictor_ghr[hist_bit];
                        assign alternate_terms[hist_bit] =
                            alternate_predictor_ghr[hist_bit];
                        assign update_terms[hist_bit] = update_ghr_i[hist_bit];
                    end else begin
                        assign predictor_terms[hist_bit] = 1'b0;
                        assign alternate_terms[hist_bit] = 1'b0;
                        assign update_terms[hist_bit] = 1'b0;
                    end
                end

                assign predictor_ghr_bht_fold[fold_bit] = ^predictor_terms;
                assign alternate_ghr_bht_fold[fold_bit] = ^alternate_terms;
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

    wire [BHT_INDEX_WIDTH-1:0] alt_bht_idx =
        alternate_predictor_pc[
            BHT_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
        alternate_ghr_bht_fold;
    wire [1:0] alt_bht_ctr_raw;
    wire [1:0] alt_bht_ctr =
        bht_init_done ? alt_bht_ctr_raw : WEAK_NOT_TAKEN;
    wire alt_bht_pred_taken = alt_bht_ctr[1];
    wire alt_bht_weak = (alt_bht_ctr == WEAK_NOT_TAKEN) ||
                        (alt_bht_ctr == WEAK_TAKEN);
    wire alt_btfn_pred_taken = alt_btb_hit_backward;
    wire [LOOP_INDEX_WIDTH-1:0] alt_loop_pred_index =
        alternate_predictor_pc[PC_ALIGN_BITS+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] alt_loop_pred_tag =
        alternate_predictor_pc[LOOP_TAG_LSB+:LOOP_TAG_WIDTH];
    wire alt_loop_pred_hit =
        ENABLE_LOOP_PRED &&
        alt_btb_hit &&
        (alt_btb_hit_kind == `BPKIND_BRANCH) &&
        alt_btb_hit_backward &&
        loop_valid[alt_loop_pred_index] &&
        (loop_tag[alt_loop_pred_index] == alt_loop_pred_tag);
    wire alt_loop_pred_ready =
        alt_loop_pred_hit &&
        loop_conf[alt_loop_pred_index][1] &&
        (loop_trip[alt_loop_pred_index] != {LOOP_COUNT_WIDTH{1'b0}});
    wire alt_loop_pred_last_iter =
        loop_iter[alt_loop_pred_index] ==
        (loop_trip[alt_loop_pred_index] -
         {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire alt_loop_pred_taken = !alt_loop_pred_last_iter;

    wire [BHT_INDEX_WIDTH-1:0] successor_bht_idx =
        successor_predictor_lookup_pc[
            BHT_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
        predictor_ghr_bht_fold;
    wire [BHT_INDEX_WIDTH-1:0] update_bht_idx =
        update_pc_i[BHT_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
        update_ghr_bht_fold;
    wire [1:0] successor_bht_ctr_raw;
    wire [1:0] bht_update_ctr_raw;
    wire [1:0] successor_bht_ctr =
        bht_init_done ? successor_bht_ctr_raw : WEAK_NOT_TAKEN;
    wire successor_bht_pred_taken = successor_bht_ctr[1];
    wire successor_bht_weak =
        (successor_bht_ctr == WEAK_NOT_TAKEN) ||
        (successor_bht_ctr == WEAK_TAKEN);
    wire successor_btfn_pred_taken = successor_btb_hit_backward;
    wire [LOOP_INDEX_WIDTH-1:0] successor_loop_pred_index =
        successor_predictor_lookup_pc[PC_ALIGN_BITS+:LOOP_INDEX_WIDTH];
    wire [LOOP_TAG_WIDTH-1:0] successor_loop_pred_tag =
        successor_predictor_lookup_pc[LOOP_TAG_LSB+:LOOP_TAG_WIDTH];
    // 此方向仅由下方最终命中资格化的 BRANCH 译码使用循环表资格独立于 BTB 标签命中与类别：
    // 重复这些条件会使 BTB 标签比较位于循环/基础方向选择器及最终译码之前
    // 对已译码分支，这些条件本已为真，移除重复门控后所有可见输出逐位不变
    wire successor_loop_pred_hit =
        ENABLE_LOOP_PRED && successor_btb_hit_backward &&
        loop_valid[successor_loop_pred_index] &&
        (loop_tag[successor_loop_pred_index] == successor_loop_pred_tag);
    wire successor_loop_pred_ready =
        successor_loop_pred_hit &&
        loop_conf[successor_loop_pred_index][1] &&
        (loop_trip[successor_loop_pred_index] !=
         {LOOP_COUNT_WIDTH{1'b0}});
    wire successor_loop_pred_last_iter =
        loop_iter[successor_loop_pred_index] ==
        (loop_trip[successor_loop_pred_index] -
         {{(LOOP_COUNT_WIDTH-1){1'b0}}, 1'b1});
    wire successor_loop_pred_taken = !successor_loop_pred_last_iter;

    // TAGE 上下文先分别读取三个候选，再由已寄存选择位挑出当前结果
    wire tage_pred_taken;
    wire alt_tage_pred_taken;
    wire successor_tage_pred_taken;
    // 非压缩路径将 TAGE 决定跨既有预测寄存位置重定时两个异步读取候选并行存入数据组，
    // 再由已寄存的路选择状态在 Q 侧选择上下文这替换而非新增原最终方向寄存器，因此预测可见时刻不变
    wire [3:0] tage_normal_hit_context;
    wire [3:0] tage_normal_taken_context;
    wire [3:0] tage_normal_weak_context;
    wire [3:0] tage_normal_useful_zero_context;
    wire       tage_normal_raw_bht_context;
    wire       tage_normal_base_context;
    wire [3:0] tage_alt_hit_context;
    wire [3:0] tage_alt_taken_context;
    wire [3:0] tage_alt_weak_context;
    wire [3:0] tage_alt_useful_zero_context;
    wire       tage_alt_raw_bht_context;
    wire       tage_alt_base_context;
    wire [3:0] tage_successor_hit_context;
    wire [3:0] tage_successor_taken_context;
    wire [3:0] tage_successor_weak_context;
    wire [3:0] tage_successor_useful_zero_context;
    wire       tage_successor_raw_bht_context;
    wire       tage_successor_base_context;
    localparam int TAGE_LOOKUP_CONTEXT_WIDTH = 20;
    wire [TAGE_LOOKUP_CONTEXT_WIDTH-1:0] lookup_tage_normal_context_bank;
    wire [TAGE_LOOKUP_CONTEXT_WIDTH-1:0] lookup_tage_successor_context_bank;
    wire [TAGE_LOOKUP_CONTEXT_WIDTH-1:0] alt_lookup_tage_context_bank;
    wire       lookup_tage_successor_selected_bank;
    wire [TAGE_LOOKUP_CONTEXT_WIDTH-1:0] lookup_tage_context =
        lookup_tage_successor_selected_bank ?
            lookup_tage_successor_context_bank :
            lookup_tage_normal_context_bank;
    wire [3:0] lookup_tage_hit_context =
        lookup_tage_context[19:16];
    wire [3:0] lookup_tage_taken_context =
        lookup_tage_context[15:12];
    wire [3:0] lookup_tage_weak_context =
        lookup_tage_context[11:8];
    wire [3:0] lookup_tage_useful_zero_context =
        lookup_tage_context[7:4];
    wire lookup_tage_raw_bht_context = lookup_tage_context[3];
    wire lookup_tage_base_context = lookup_tage_context[2];
    wire lookup_loop_ready_context = lookup_tage_context[1];
    wire lookup_loop_taken_context = lookup_tage_context[0];
    wire lookup_tage_context_direction;
    wire [3:0] alt_lookup_tage_hit_context =
        alt_lookup_tage_context_bank[19:16];
    wire [3:0] alt_lookup_tage_taken_context =
        alt_lookup_tage_context_bank[15:12];
    wire [3:0] alt_lookup_tage_weak_context =
        alt_lookup_tage_context_bank[11:8];
    wire [3:0] alt_lookup_tage_useful_zero_context =
        alt_lookup_tage_context_bank[7:4];
    wire alt_lookup_tage_raw_bht_context =
        alt_lookup_tage_context_bank[3];
    wire alt_lookup_tage_base_context = alt_lookup_tage_context_bank[2];
    wire alt_lookup_loop_ready_context = alt_lookup_tage_context_bank[1];
    wire alt_lookup_loop_taken_context = alt_lookup_tage_context_bank[0];
    wire alt_lookup_tage_context_direction;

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
            wire [TAGE_INDEX_WIDTH-1:0] alt_pc_tage_idx =
                alternate_predictor_pc[
                    TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] alt_pc_tage_tag =
                alternate_predictor_pc[
                    TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
                    TAGE_INDEX_WIDTH+PC_ALIGN_BITS];
            wire [TAGE_INDEX_WIDTH-1:0] successor_pc_tage_idx =
                successor_predictor_lookup_pc[
                    TAGE_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS];
            wire [TAGE_TAG_WIDTH-1:0] successor_pc_tage_tag =
                successor_predictor_lookup_pc[
                    TAGE_INDEX_WIDTH+TAGE_TAG_WIDTH+PC_ALIGN_BITS-1:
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
            wire [TAGE_INDEX_WIDTH-1:0] alt_tage_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] alt_tage_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0] alt_tage_pred_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0] alt_tage_pred_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0] alt_tage_pred_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0] alt_tage_pred_useful [0:TAGE_TABLE_COUNT-1];
            wire alt_tage_pred_valid [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TABLE_COUNT-1:0] alt_pred_hit_vec;
            wire [TAGE_TABLE_COUNT-1:0] alt_pred_ctr_taken_vec;
            wire [TAGE_TABLE_COUNT-1:0] alt_pred_ctr_weak_vec;
            wire [TAGE_TABLE_COUNT-1:0] alt_pred_useful_zero_vec;
            wire [TAGE_INDEX_WIDTH-1:0]
                successor_tage_idx [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0]
                successor_tage_tag [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_ENTRY_WIDTH-1:0]
                successor_tage_pred_entry [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0]
                successor_tage_pred_tag [0:TAGE_TABLE_COUNT-1];
            wire [1:0]
                successor_tage_pred_ctr [0:TAGE_TABLE_COUNT-1];
            wire [1:0]
                successor_tage_pred_useful [0:TAGE_TABLE_COUNT-1];
            wire successor_tage_pred_valid [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TABLE_COUNT-1:0] successor_pred_hit_vec;
            wire [TAGE_TABLE_COUNT-1:0] successor_pred_ctr_taken_vec;
            wire [TAGE_TABLE_COUNT-1:0] successor_pred_ctr_weak_vec;
            wire [TAGE_TABLE_COUNT-1:0] successor_pred_useful_zero_vec;
            wire [TAGE_INDEX_WIDTH-1:0]
                tage_pred_idx_fold [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0]
                tage_pred_tag_fold [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_INDEX_WIDTH-1:0]
                tage_alt_idx_fold [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0]
                tage_alt_tag_fold [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_INDEX_WIDTH-1:0]
                tage_upd_idx_fold [0:TAGE_TABLE_COUNT-1];
            wire [TAGE_TAG_WIDTH-1:0]
                tage_upd_tag_fold [0:TAGE_TABLE_COUNT-1];

            genvar pred_t;
            // 每张 TAGE 表并行读取当前、备用和下一地址候选，后续只选择已准备的上下文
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
                    assign tage_alt_idx_fold[pred_t] =
                        {TAGE_INDEX_WIDTH{1'b0}};
                    assign tage_upd_idx_fold[pred_t] =
                        {TAGE_INDEX_WIDTH{1'b0}};
                end else if ((TABLE_HIST_LEN >= GHR_WIDTH) &&
                             (GHR_WIDTH == TAGE_INDEX_WIDTH)) begin : gen_direct_tage_index_fold
                    assign tage_pred_idx_fold[pred_t] = predictor_ghr;
                    assign tage_alt_idx_fold[pred_t] = alternate_predictor_ghr;
                    assign tage_upd_idx_fold[pred_t] = update_ghr_i;
                end else if ((TABLE_HIST_LEN >= GHR_WIDTH) &&
                             (GHR_WIDTH < TAGE_INDEX_WIDTH)) begin : gen_extend_tage_index_fold
                    assign tage_pred_idx_fold[pred_t] =
                        {{(TAGE_INDEX_WIDTH-GHR_WIDTH){1'b0}}, predictor_ghr};
                    assign tage_alt_idx_fold[pred_t] =
                        {{(TAGE_INDEX_WIDTH-GHR_WIDTH){1'b0}}, alternate_predictor_ghr};
                    assign tage_upd_idx_fold[pred_t] =
                        {{(TAGE_INDEX_WIDTH-GHR_WIDTH){1'b0}}, update_ghr_i};
                end else begin : gen_xor_tage_index_fold
                    for (genvar fold_bit = 0;
                         fold_bit < TAGE_INDEX_WIDTH;
                         fold_bit = fold_bit + 1) begin : gen_tage_index_fold_bit
                        wire [GHR_WIDTH-1:0] predictor_terms;
                        wire [GHR_WIDTH-1:0] alternate_terms;
                        wire [GHR_WIDTH-1:0] update_terms;

                        for (genvar hist_bit = 0;
                             hist_bit < GHR_WIDTH;
                             hist_bit = hist_bit + 1) begin : gen_tage_index_hist_bit
                            if ((hist_bit < TABLE_HIST_LEN) &&
                                ((hist_bit % TAGE_INDEX_WIDTH) == fold_bit)) begin
                                assign predictor_terms[hist_bit] =
                                    predictor_ghr[hist_bit];
                                assign alternate_terms[hist_bit] =
                                    alternate_predictor_ghr[hist_bit];
                                assign update_terms[hist_bit] = update_ghr_i[hist_bit];
                            end else begin
                                assign predictor_terms[hist_bit] = 1'b0;
                                assign alternate_terms[hist_bit] = 1'b0;
                                assign update_terms[hist_bit] = 1'b0;
                            end
                        end

                        assign tage_pred_idx_fold[pred_t][fold_bit] =
                            ^predictor_terms;
                        assign tage_alt_idx_fold[pred_t][fold_bit] =
                            ^alternate_terms;
                        assign tage_upd_idx_fold[pred_t][fold_bit] =
                            ^update_terms;
                    end
                end

                if (TABLE_HIST_LEN <= 0) begin : gen_zero_tage_tag_fold
                    assign tage_pred_tag_fold[pred_t] =
                        {TAGE_TAG_WIDTH{1'b0}};
                    assign tage_alt_tag_fold[pred_t] =
                        {TAGE_TAG_WIDTH{1'b0}};
                    assign tage_upd_tag_fold[pred_t] =
                        {TAGE_TAG_WIDTH{1'b0}};
                end else if ((TABLE_HIST_LEN >= GHR_WIDTH) &&
                             (GHR_WIDTH == TAGE_TAG_WIDTH)) begin : gen_direct_tage_tag_fold
                    assign tage_pred_tag_fold[pred_t] = predictor_ghr;
                    assign tage_alt_tag_fold[pred_t] = alternate_predictor_ghr;
                    assign tage_upd_tag_fold[pred_t] = update_ghr_i;
                end else if ((TABLE_HIST_LEN >= GHR_WIDTH) &&
                             (GHR_WIDTH < TAGE_TAG_WIDTH)) begin : gen_extend_tage_tag_fold
                    assign tage_pred_tag_fold[pred_t] =
                        {{(TAGE_TAG_WIDTH-GHR_WIDTH){1'b0}}, predictor_ghr};
                    assign tage_alt_tag_fold[pred_t] =
                        {{(TAGE_TAG_WIDTH-GHR_WIDTH){1'b0}}, alternate_predictor_ghr};
                    assign tage_upd_tag_fold[pred_t] =
                        {{(TAGE_TAG_WIDTH-GHR_WIDTH){1'b0}}, update_ghr_i};
                end else begin : gen_xor_tage_tag_fold
                    for (genvar fold_bit = 0;
                         fold_bit < TAGE_TAG_WIDTH;
                         fold_bit = fold_bit + 1) begin : gen_tage_tag_fold_bit
                        wire [GHR_WIDTH-1:0] predictor_terms;
                        wire [GHR_WIDTH-1:0] alternate_terms;
                        wire [GHR_WIDTH-1:0] update_terms;

                        for (genvar hist_bit = 0;
                             hist_bit < GHR_WIDTH;
                             hist_bit = hist_bit + 1) begin : gen_tage_tag_hist_bit
                            if ((hist_bit < TABLE_HIST_LEN) &&
                                ((hist_bit % TAGE_TAG_WIDTH) == fold_bit)) begin
                                assign predictor_terms[hist_bit] =
                                    predictor_ghr[hist_bit];
                                assign alternate_terms[hist_bit] =
                                    alternate_predictor_ghr[hist_bit];
                                assign update_terms[hist_bit] = update_ghr_i[hist_bit];
                            end else begin
                                assign predictor_terms[hist_bit] = 1'b0;
                                assign alternate_terms[hist_bit] = 1'b0;
                                assign update_terms[hist_bit] = 1'b0;
                            end
                        end

                        assign tage_pred_tag_fold[pred_t][fold_bit] =
                            ^predictor_terms;
                        assign tage_alt_tag_fold[pred_t][fold_bit] =
                            ^alternate_terms;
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
                assign alt_tage_idx[pred_t] =
                    alt_pc_tage_idx ^ tage_alt_idx_fold[pred_t];
                assign alt_tage_tag[pred_t] =
                    alt_pc_tage_tag ^ tage_alt_tag_fold[pred_t];
                assign alt_tage_pred_tag[pred_t] =
                    alt_tage_pred_entry[pred_t][
                        TAGE_TAG_LSB +: TAGE_TAG_WIDTH];
                assign alt_tage_pred_ctr[pred_t] =
                    alt_tage_pred_entry[pred_t][TAGE_CTR_LSB +: 2];
                assign alt_tage_pred_useful[pred_t] =
                    alt_tage_pred_entry[pred_t][TAGE_USEFUL_LSB +: 2];
                assign alt_tage_pred_valid[pred_t] =
                    alt_tage_pred_entry[pred_t][TAGE_VALID_LSB];
                assign alt_pred_hit_vec[pred_t] =
                    tage_init_done && alt_tage_pred_valid[pred_t] &&
                    (alt_tage_pred_tag[pred_t] == alt_tage_tag[pred_t]);
                assign alt_pred_ctr_taken_vec[pred_t] =
                    alt_tage_pred_ctr[pred_t][1];
                assign alt_pred_ctr_weak_vec[pred_t] =
                    (alt_tage_pred_ctr[pred_t] == WEAK_NOT_TAKEN) ||
                    (alt_tage_pred_ctr[pred_t] == WEAK_TAKEN);
                assign alt_pred_useful_zero_vec[pred_t] =
                    (alt_tage_pred_useful[pred_t] == 2'b00);
                assign successor_tage_idx[pred_t] =
                    successor_pc_tage_idx ^ tage_pred_idx_fold[pred_t];
                assign successor_tage_tag[pred_t] =
                    successor_pc_tage_tag ^ tage_pred_tag_fold[pred_t];
                assign successor_tage_pred_tag[pred_t] =
                    successor_tage_pred_entry[pred_t][
                        TAGE_TAG_LSB +: TAGE_TAG_WIDTH];
                assign successor_tage_pred_ctr[pred_t] =
                    successor_tage_pred_entry[pred_t][TAGE_CTR_LSB +: 2];
                assign successor_tage_pred_useful[pred_t] =
                    successor_tage_pred_entry[pred_t][TAGE_USEFUL_LSB +: 2];
                assign successor_tage_pred_valid[pred_t] =
                    successor_tage_pred_entry[pred_t][TAGE_VALID_LSB];
                assign successor_pred_hit_vec[pred_t] =
                    tage_init_done && successor_tage_pred_valid[pred_t] &&
                    (successor_tage_pred_tag[pred_t] ==
                     successor_tage_tag[pred_t]);
                assign successor_pred_ctr_taken_vec[pred_t] =
                    successor_tage_pred_ctr[pred_t][1];
                assign successor_pred_ctr_weak_vec[pred_t] =
                    (successor_tage_pred_ctr[pred_t] == WEAK_NOT_TAKEN) ||
                    (successor_tage_pred_ctr[pred_t] == WEAK_TAKEN);
                assign successor_pred_useful_zero_vec[pred_t] =
                    (successor_tage_pred_useful[pred_t] == 2'b00);
            end

            // 赋值会对变宽 TAGE 向量补零该向量扩展表达式不能使用复制次数：受支持的四表配置会生成零次复制
            wire [3:0] pred_hit_pad = pred_hit_vec;
            wire [3:0] pred_taken_pad = pred_ctr_taken_vec;
            wire [3:0] pred_weak_pad = pred_ctr_weak_vec;
            wire [3:0] pred_useful_zero_pad = pred_useful_zero_vec;
            wire base_direction =
                bht_weak ? btfn_pred_taken : bht_pred_taken;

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

            wire [3:0] alt_pred_hit_pad = alt_pred_hit_vec;
            wire [3:0] alt_pred_taken_pad = alt_pred_ctr_taken_vec;
            wire [3:0] alt_pred_weak_pad = alt_pred_ctr_weak_vec;
            wire [3:0] alt_pred_useful_zero_pad = alt_pred_useful_zero_vec;
            wire alt_base_direction =
                alt_bht_weak ? alt_btfn_pred_taken : alt_bht_pred_taken;

            wire alt_pred_fallback3 =
                alt_pred_hit_pad[2] ? alt_pred_taken_pad[2] :
                alt_pred_hit_pad[1] ? alt_pred_taken_pad[1] :
                alt_pred_hit_pad[0] ? alt_pred_taken_pad[0] :
                                      alt_bht_pred_taken;
            wire alt_pred_fallback2 =
                alt_pred_hit_pad[1] ? alt_pred_taken_pad[1] :
                alt_pred_hit_pad[0] ? alt_pred_taken_pad[0] :
                                      alt_bht_pred_taken;
            wire alt_pred_fallback1 =
                alt_pred_hit_pad[0] ? alt_pred_taken_pad[0] :
                                      alt_bht_pred_taken;
            assign alt_tage_pred_taken = alt_pred_hit_pad[3] ?
                ((alt_pred_weak_pad[3] && alt_pred_useful_zero_pad[3]) ?
                    alt_pred_fallback3 : alt_pred_taken_pad[3]) :
                alt_pred_hit_pad[2] ?
                ((alt_pred_weak_pad[2] && alt_pred_useful_zero_pad[2]) ?
                    alt_pred_fallback2 : alt_pred_taken_pad[2]) :
                alt_pred_hit_pad[1] ?
                ((alt_pred_weak_pad[1] && alt_pred_useful_zero_pad[1]) ?
                    alt_pred_fallback1 : alt_pred_taken_pad[1]) :
                alt_pred_hit_pad[0] ?
                ((alt_pred_weak_pad[0] && alt_pred_useful_zero_pad[0]) ?
                    alt_bht_pred_taken : alt_pred_taken_pad[0]) :
                alt_base_direction;

            wire [3:0] successor_pred_hit_pad = successor_pred_hit_vec;
            wire [3:0] successor_pred_taken_pad = successor_pred_ctr_taken_vec;
            wire [3:0] successor_pred_weak_pad = successor_pred_ctr_weak_vec;
            wire [3:0] successor_pred_useful_zero_pad =
                successor_pred_useful_zero_vec;
            wire successor_base_direction =
                successor_bht_weak ? successor_btfn_pred_taken :
                                     successor_bht_pred_taken;

            wire successor_pred_fallback3 =
                successor_pred_hit_pad[2] ? successor_pred_taken_pad[2] :
                successor_pred_hit_pad[1] ? successor_pred_taken_pad[1] :
                successor_pred_hit_pad[0] ? successor_pred_taken_pad[0] :
                                            successor_bht_pred_taken;
            wire successor_pred_fallback2 =
                successor_pred_hit_pad[1] ? successor_pred_taken_pad[1] :
                successor_pred_hit_pad[0] ? successor_pred_taken_pad[0] :
                                            successor_bht_pred_taken;
            wire successor_pred_fallback1 =
                successor_pred_hit_pad[0] ? successor_pred_taken_pad[0] :
                                            successor_bht_pred_taken;
            assign successor_tage_pred_taken = successor_pred_hit_pad[3] ?
                ((successor_pred_weak_pad[3] &&
                  successor_pred_useful_zero_pad[3]) ?
                    successor_pred_fallback3 : successor_pred_taken_pad[3]) :
                successor_pred_hit_pad[2] ?
                ((successor_pred_weak_pad[2] &&
                  successor_pred_useful_zero_pad[2]) ?
                    successor_pred_fallback2 : successor_pred_taken_pad[2]) :
                successor_pred_hit_pad[1] ?
                ((successor_pred_weak_pad[1] &&
                  successor_pred_useful_zero_pad[1]) ?
                    successor_pred_fallback1 : successor_pred_taken_pad[1]) :
                successor_pred_hit_pad[0] ?
                ((successor_pred_weak_pad[0] &&
                  successor_pred_useful_zero_pad[0]) ?
                    successor_bht_pred_taken : successor_pred_taken_pad[0]) :
                successor_base_direction;

            assign tage_normal_hit_context = pred_hit_pad;
            assign tage_normal_taken_context = pred_taken_pad;
            assign tage_normal_weak_context = pred_weak_pad;
            assign tage_normal_useful_zero_context =
                pred_useful_zero_pad;
            assign tage_normal_raw_bht_context = bht_pred_taken;
            assign tage_normal_base_context = base_direction;
            assign tage_alt_hit_context = alt_pred_hit_pad;
            assign tage_alt_taken_context = alt_pred_taken_pad;
            assign tage_alt_weak_context = alt_pred_weak_pad;
            assign tage_alt_useful_zero_context =
                alt_pred_useful_zero_pad;
            assign tage_alt_raw_bht_context = alt_bht_pred_taken;
            assign tage_alt_base_context = alt_base_direction;
            assign tage_successor_hit_context = successor_pred_hit_pad;
            assign tage_successor_taken_context = successor_pred_taken_pad;
            assign tage_successor_weak_context = successor_pred_weak_pad;
            assign tage_successor_useful_zero_context =
                successor_pred_useful_zero_pad;
            assign tage_successor_raw_bht_context =
                successor_bht_pred_taken;
            assign tage_successor_base_context = successor_base_direction;
            wire lookup_tage_fallback3 =
                lookup_tage_hit_context[2] ? lookup_tage_taken_context[2] :
                lookup_tage_hit_context[1] ? lookup_tage_taken_context[1] :
                lookup_tage_hit_context[0] ? lookup_tage_taken_context[0] :
                                              lookup_tage_raw_bht_context;
            wire lookup_tage_fallback2 =
                lookup_tage_hit_context[1] ? lookup_tage_taken_context[1] :
                lookup_tage_hit_context[0] ? lookup_tage_taken_context[0] :
                                              lookup_tage_raw_bht_context;
            wire lookup_tage_fallback1 =
                lookup_tage_hit_context[0] ? lookup_tage_taken_context[0] :
                                              lookup_tage_raw_bht_context;
            assign lookup_tage_context_direction =
                lookup_tage_hit_context[3] ?
                ((lookup_tage_weak_context[3] &&
                  lookup_tage_useful_zero_context[3]) ?
                    lookup_tage_fallback3 : lookup_tage_taken_context[3]) :
                lookup_tage_hit_context[2] ?
                ((lookup_tage_weak_context[2] &&
                  lookup_tage_useful_zero_context[2]) ?
                    lookup_tage_fallback2 : lookup_tage_taken_context[2]) :
                lookup_tage_hit_context[1] ?
                ((lookup_tage_weak_context[1] &&
                  lookup_tage_useful_zero_context[1]) ?
                    lookup_tage_fallback1 : lookup_tage_taken_context[1]) :
                lookup_tage_hit_context[0] ?
                ((lookup_tage_weak_context[0] &&
                  lookup_tage_useful_zero_context[0]) ?
                    lookup_tage_raw_bht_context :
                    lookup_tage_taken_context[0]) :
                lookup_tage_base_context;
            wire alt_lookup_tage_fallback3 =
                alt_lookup_tage_hit_context[2] ?
                    alt_lookup_tage_taken_context[2] :
                alt_lookup_tage_hit_context[1] ?
                    alt_lookup_tage_taken_context[1] :
                alt_lookup_tage_hit_context[0] ?
                    alt_lookup_tage_taken_context[0] :
                    alt_lookup_tage_raw_bht_context;
            wire alt_lookup_tage_fallback2 =
                alt_lookup_tage_hit_context[1] ?
                    alt_lookup_tage_taken_context[1] :
                alt_lookup_tage_hit_context[0] ?
                    alt_lookup_tage_taken_context[0] :
                    alt_lookup_tage_raw_bht_context;
            wire alt_lookup_tage_fallback1 =
                alt_lookup_tage_hit_context[0] ?
                    alt_lookup_tage_taken_context[0] :
                    alt_lookup_tage_raw_bht_context;
            assign alt_lookup_tage_context_direction =
                alt_lookup_tage_hit_context[3] ?
                ((alt_lookup_tage_weak_context[3] &&
                  alt_lookup_tage_useful_zero_context[3]) ?
                    alt_lookup_tage_fallback3 :
                    alt_lookup_tage_taken_context[3]) :
                alt_lookup_tage_hit_context[2] ?
                ((alt_lookup_tage_weak_context[2] &&
                  alt_lookup_tage_useful_zero_context[2]) ?
                    alt_lookup_tage_fallback2 :
                    alt_lookup_tage_taken_context[2]) :
                alt_lookup_tage_hit_context[1] ?
                ((alt_lookup_tage_weak_context[1] &&
                  alt_lookup_tage_useful_zero_context[1]) ?
                    alt_lookup_tage_fallback1 :
                    alt_lookup_tage_taken_context[1]) :
                alt_lookup_tage_hit_context[0] ?
                ((alt_lookup_tage_weak_context[0] &&
                  alt_lookup_tage_useful_zero_context[0]) ?
                    alt_lookup_tage_raw_bht_context :
                    alt_lookup_tage_taken_context[0]) :
                alt_lookup_tage_base_context;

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
            reg [TAGE_ENTRY_WIDTH-1:0]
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
            // 每张表使用自身折叠索引和标签，写入广播到预测所需的 RAM 副本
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

                // 数据项仅在配套 tage_wr_q 置位时有效每拍都捕获数据项，使较晚的预测器选择/分配决定不再驱动全部宽写数据项寄存器的 CE
                // 非阻塞语义使物理 RAM 写入沿时的前一数据项与先前置位的 tage_wr_q 对齐
                always_ff @(posedge clk) begin
                    tage_wr_entry_q[table_t] <= tage_wr_entry[table_t];
                end

                // 四个读地址使用一份通用四读一写异步 RAM；写入广播到各副本，
                // 初始化与同址前递仍留在表旁，避免将训练控制扩展到 RAM 接口。
                wire [TAGE_INDEX_WIDTH-1:0] tage_ram_write_idx =
                    tage_init_done ? tage_wr_idx_q[table_t] : tage_init_idx;
                wire tage_ram_write_enable =
                    !tage_init_done || tage_wr_q[table_t];
                wire [TAGE_ENTRY_WIDTH-1:0] tage_ram_write_entry =
                    tage_init_done ? tage_wr_entry_q[table_t] :
                    {TAGE_ENTRY_WIDTH{1'b0}};
                wire tage_pred_forward =
                    tage_init_done && tage_wr_q[table_t] &&
                    (tage_wr_idx_q[table_t] == tage_idx[table_t]);
                wire tage_alt_pred_forward =
                    tage_init_done && tage_wr_q[table_t] &&
                    (tage_wr_idx_q[table_t] == alt_tage_idx[table_t]);
                wire tage_successor_pred_forward =
                    tage_init_done && tage_wr_q[table_t] &&
                    (tage_wr_idx_q[table_t] == successor_tage_idx[table_t]);
                wire tage_update_forward =
                    tage_init_done && tage_wr_q[table_t] &&
                    tage_wr_update_index_match_q[table_t];
                wire [TAGE_ENTRY_WIDTH-1:0] tage_pred_entry_mem;
                wire [TAGE_ENTRY_WIDTH-1:0] tage_alt_pred_entry_mem;
                wire [TAGE_ENTRY_WIDTH-1:0] tage_successor_pred_entry_mem;
                wire [TAGE_ENTRY_WIDTH-1:0] tage_update_entry_mem;

                gnrl_ram_4r1w_async #(
                    .DATA_WIDTH (TAGE_ENTRY_WIDTH),
                    .ADDR_WIDTH (TAGE_INDEX_WIDTH),
                    .DEPTH      (TAGE_ENTRIES)
                ) u_tage_ram (
                    .clk            (clk),
                    .write_enable_i (tage_ram_write_enable),
                    .write_addr_i   (tage_ram_write_idx),
                    .write_data_i   (tage_ram_write_entry),
                    .read0_addr_i   (tage_idx[table_t]),
                    .read0_data_o   (tage_pred_entry_mem),
                    .read1_addr_i   (alt_tage_idx[table_t]),
                    .read1_data_o   (tage_alt_pred_entry_mem),
                    .read2_addr_i   (successor_tage_idx[table_t]),
                    .read2_data_o   (tage_successor_pred_entry_mem),
                    .read3_addr_i   (upd_idx[table_t]),
                    .read3_data_o   (tage_update_entry_mem)
                );

                assign tage_pred_entry[table_t] = tage_pred_forward ?
                    tage_wr_entry_q[table_t] : tage_pred_entry_mem;
                assign alt_tage_pred_entry[table_t] = tage_alt_pred_forward ?
                    tage_wr_entry_q[table_t] : tage_alt_pred_entry_mem;
                assign successor_tage_pred_entry[table_t] =
                    tage_successor_pred_forward ? tage_wr_entry_q[table_t] :
                    tage_successor_pred_entry_mem;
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
            assign alt_tage_pred_taken =
                alt_bht_weak ? alt_btfn_pred_taken : alt_bht_pred_taken;
            assign successor_tage_pred_taken =
                successor_bht_weak ? successor_btfn_pred_taken :
                                     successor_bht_pred_taken;
            assign tage_normal_hit_context = 4'b0000;
            assign tage_normal_taken_context = 4'b0000;
            assign tage_normal_weak_context = 4'b0000;
            assign tage_normal_useful_zero_context = 4'b0000;
            assign tage_normal_raw_bht_context = 1'b0;
            assign tage_normal_base_context = 1'b0;
            assign tage_alt_hit_context = 4'b0000;
            assign tage_alt_taken_context = 4'b0000;
            assign tage_alt_weak_context = 4'b0000;
            assign tage_alt_useful_zero_context = 4'b0000;
            assign tage_alt_raw_bht_context = 1'b0;
            assign tage_alt_base_context = 1'b0;
            assign tage_successor_hit_context = 4'b0000;
            assign tage_successor_taken_context = 4'b0000;
            assign tage_successor_weak_context = 4'b0000;
            assign tage_successor_useful_zero_context = 4'b0000;
            assign tage_successor_raw_bht_context = 1'b0;
            assign tage_successor_base_context = 1'b0;
            assign lookup_tage_context_direction = 1'b0;
            assign alt_lookup_tage_context_direction = 1'b0;
        end
    endgenerate

    wire base_branch_dir_pred =
        ENABLE_BPU_TAGE ? tage_pred_taken :
        (bht_weak ? btfn_pred_taken : bht_pred_taken);
    wire branch_dir_pred = loop_pred_ready ? loop_pred_taken : base_branch_dir_pred;
    wire alt_base_branch_dir_pred =
        ENABLE_BPU_TAGE ? alt_tage_pred_taken :
        (alt_bht_weak ? alt_btfn_pred_taken : alt_bht_pred_taken);
    wire alt_branch_dir_pred =
        alt_loop_pred_ready ? alt_loop_pred_taken :
                              alt_base_branch_dir_pred;
    wire successor_base_branch_dir_pred =
        ENABLE_BPU_TAGE ? successor_tage_pred_taken :
        (successor_bht_weak ? successor_btfn_pred_taken :
                              successor_bht_pred_taken);
    wire successor_branch_dir_pred =
        successor_loop_pred_ready ? successor_loop_pred_taken :
                                    successor_base_branch_dir_pred;
    wire ras_nonempty = RAS_ENABLED && |ras_sp;
    wire [RAS_PTR_WIDTH-1:0] ras_top_ptr =
        ras_sp - {{(RAS_PTR_WIDTH-1){1'b0}}, 1'b1};
    wire [RAS_INDEX_WIDTH-1:0] ras_top_index =
        ras_nonempty ? ras_top_ptr[RAS_INDEX_WIDTH-1:0] :
                       {RAS_INDEX_WIDTH{1'b0}};
    wire [`INST_ADDR_WIDTH-1:0] ras_target =
        ras_nonempty ? ras_stack[ras_top_index] : btb_hit_target;
    wire [`INST_ADDR_WIDTH-1:0] alt_ras_target =
        ras_nonempty ? ras_stack[ras_top_index] : alt_btb_hit_target;
    reg predict_taken;
    reg predict_branch;
    reg predict_jalr;
    reg [`INST_ADDR_WIDTH-1:0] predict_target;
    reg alt_predict_taken;
    reg alt_predict_branch;
    reg alt_predict_jalr;
    reg [`INST_ADDR_WIDTH-1:0] alt_predict_target;
    wire successor_predict_taken;
    wire successor_predict_branch;
    wire successor_predict_jalr;
    wire fetch_meta_live_taken;
    wire fetch_meta_live_branch;
    wire fetch_meta_live_jalr;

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

    // 替代候选独立计算，供错误方向恢复时直接使用而无需重新读取预测表
    always_comb begin
        alt_predict_taken = 1'b0;
        alt_predict_branch = 1'b0;
        alt_predict_jalr = 1'b0;
        alt_predict_target = alt_btb_hit_target;

        if (alt_btb_hit) begin
            unique case (alt_btb_hit_kind)
                `BPKIND_BRANCH: begin
                    alt_predict_taken = alt_branch_dir_pred;
                    alt_predict_branch = alt_branch_dir_pred;
                end
                `BPKIND_JAL,
                `BPKIND_CALL: begin
                    alt_predict_taken = 1'b1;
                    alt_predict_target = alt_btb_hit_target;
                end
                `BPKIND_RET: begin
                    alt_predict_taken = 1'b1;
                    alt_predict_jalr = 1'b1;
                    alt_predict_target = alt_ras_target;
                end
                `BPKIND_INDIRECT,
                `BPKIND_ICALL: begin
                    alt_predict_taken = 1'b1;
                    alt_predict_jalr = 1'b1;
                    alt_predict_target = alt_btb_hit_target;
                end
                default: begin
                end
            endcase
        end
    end

    // 在最终寄存位置仅译码一次下一地址 BTB尤其是 successor_branch_dir_pred 不再含第二份标签命中/类别判断，
    // 标签比较器只驱动一层浅资格条件，而非资格条件、方向选择器、资格条件的串接
    wire successor_is_branch = successor_btb_hit &&
        (successor_btb_hit_kind == `BPKIND_BRANCH);
    wire successor_is_jal = successor_btb_hit &&
        ((successor_btb_hit_kind == `BPKIND_JAL) ||
         (successor_btb_hit_kind == `BPKIND_CALL));
    wire successor_is_ret = successor_btb_hit &&
        (successor_btb_hit_kind == `BPKIND_RET);
    wire successor_is_indirect = successor_btb_hit &&
        ((successor_btb_hit_kind == `BPKIND_INDIRECT) ||
         (successor_btb_hit_kind == `BPKIND_ICALL));
    wire predict_is_branch = btb_hit &&
        (btb_hit_kind == `BPKIND_BRANCH);
    wire predict_is_unconditional = btb_hit &&
        ((btb_hit_kind == `BPKIND_JAL) ||
         (btb_hit_kind == `BPKIND_CALL) ||
         (btb_hit_kind == `BPKIND_RET) ||
         (btb_hit_kind == `BPKIND_INDIRECT) ||
         (btb_hit_kind == `BPKIND_ICALL));
    wire alt_predict_is_branch = alt_btb_hit &&
        (alt_btb_hit_kind == `BPKIND_BRANCH);
    wire alt_predict_is_unconditional = alt_btb_hit &&
        ((alt_btb_hit_kind == `BPKIND_JAL) ||
         (alt_btb_hit_kind == `BPKIND_CALL) ||
         (alt_btb_hit_kind == `BPKIND_RET) ||
         (alt_btb_hit_kind == `BPKIND_INDIRECT) ||
         (alt_btb_hit_kind == `BPKIND_ICALL));
    wire successor_branch_taken =
        successor_is_branch && successor_branch_dir_pred;

    assign successor_predict_taken = successor_branch_taken ||
        successor_is_jal || successor_is_ret || successor_is_indirect;
    assign successor_predict_branch = successor_branch_taken;
    assign successor_predict_jalr =
        successor_is_ret || successor_is_indirect;
    // 固定宽度取指预读顺序和替代候选，压缩指令模式继续使用原有单地址流程
    generate
        if (!ENABLE_C) begin : gen_sequential_lookahead
            reg                        lookup_pred_valid_r;
            reg [`INST_ADDR_WIDTH-1:0] lookup_pred_sequential_r;
            // 并行捕获 BTB 控制和分支方向寄存 Q 侧重建结果与原跳转及分支数据项相同，
            // 任一 D 输入均不同时包含 TAGE 主预测器网络和最终 BTB 类别/命中译码
            // 并行捕获初始化资格化的 BTB 有效位及原始标签匹配/类别输出Q 侧资格条件用一个 LUT 重建精确命中类别，
            // 任一 D 端点均不同时含标签比较器和类别/选中路译码
            reg                        lookup_pred_btb_valid_r;
            reg                        lookup_pred_btb_tag_match_r;
            reg                        lookup_pred_unconditional_kind_r;
            reg                        lookup_pred_branch_kind_r;
            wire                       lookup_pred_direction_r;
            reg [TAGE_LOOKUP_CONTEXT_WIDTH-1:0]
                                       lookup_tage_normal_context_r;
            reg [TAGE_LOOKUP_CONTEXT_WIDTH-1:0]
                                       lookup_tage_successor_context_r;
            reg                        lookup_tage_successor_selected_r;
            // 在命中资格化的无条件跳转有效位旁保存原始间接类别对两个寄存 Q 位进行资格控制与原 D 侧标签命中/类别译码等价，
            // 但可使 BTB 标签比较器不进入该端点
            reg                        lookup_pred_jalr_kind_r;
            reg [`INST_ADDR_WIDTH-1:0] lookup_pred_target_r;
            // 返回目标与 BTB 目标分别存入数据组一位选择器仅在 lookup_pred_taken_r 有效时有意义；
            // 将 RAS/BTB 选择移出宽目标 D 组合锥，可避免把下一地址标签比较放在 32 个端点之前
            reg [`INST_ADDR_WIDTH-1:0] lookup_pred_return_target_r;
            reg                        lookup_pred_return_kind_r;
            reg [BTB_INDEX_WIDTH-1:0]
                                       lookup_pred_target_btb_idx_r;
            reg [BTB_INDEX_WIDTH-1:0]
                                       lookup_pred_return_btb_idx_r;
            reg [GHR_WIDTH-1:0]        lookup_pred_ghr_r;
            reg                        alt_lookup_pred_valid_r;
            reg [`INST_ADDR_WIDTH-1:0] alt_lookup_pred_sequential_r;
            // 备用请求来自已寄存的发射数据项，但其异步 TAGE 查询需要经过完整预测器和 BTB 译码
            // 与常规前瞻路相同，并行捕获原始方向上下文和 BTB 类别，再从 Q 输出重建跳转/分支而不增加可见流水级
            reg                        alt_lookup_pred_btb_valid_r;
            reg                        alt_lookup_pred_btb_tag_match_r;
            reg                        alt_lookup_pred_unconditional_kind_r;
            reg                        alt_lookup_pred_branch_kind_r;
            wire                       alt_lookup_pred_direction_r;
            reg [TAGE_LOOKUP_CONTEXT_WIDTH-1:0]
                                       alt_lookup_tage_context_r;
            reg                        alt_lookup_pred_jalr_kind_r;
            reg [`INST_ADDR_WIDTH-1:0] alt_lookup_pred_target_r;
            reg [GHR_WIDTH-1:0]        alt_lookup_pred_ghr_r;
            reg                        alt_lookup_selected_r;
            // 该副本刻意不复位：在配套有效标志被选择前会被忽略；省略复位可让面向 RAM 的副本与可复位处理器预测数据项保持独立，
            // 无需实现专用属性
            reg [`INST_ADDR_WIDTH-1:0] alt_successor_lookup_pc_r;
            reg [BTB_INDEX_WIDTH-1:0]
                                       alt_successor_lookup_btb_idx_r;
            // The successor lookup only consumes this address after the
            // separately registered hit/valid controls accept the alternate
            // prediction.  Form its data from the local BTB entry directly:
            // only returns select the RAS target, while every other kind uses
            // the stored BTB target.  This keeps the alternate tag compare
            // out of the two wide successor-register D cones without changing
            // the tag-qualified prediction controls.
            wire alt_successor_is_return =
                alt_btb_hit_kind == `BPKIND_RET;
            wire [`INST_ADDR_WIDTH-1:0] alt_successor_target_d =
                alt_successor_is_return ? alt_ras_target : alt_btb_hit_target;
            wire [BTB_INDEX_WIDTH-1:0] alt_successor_btb_idx_d =
                alt_successor_target_d[
                    BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
                (BTB_INDEX_FOLD_ACTIVE ?
                    BTB_INDEX_WIDTH'({5'b0, alt_successor_target_d[9],
                                      alt_successor_target_d[10]}) :
                    {BTB_INDEX_WIDTH{1'b0}});
            wire [`INST_ADDR_WIDTH-1:0] reset_lookup_pc =
                `PC_RESET_ADDR + `INST_ADDR_WIDTH'd4;
            wire [BTB_INDEX_WIDTH-1:0] reset_lookup_btb_idx =
                reset_lookup_pc[
                    BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
                (BTB_INDEX_FOLD_ACTIVE ?
                    BTB_INDEX_WIDTH'(
                        {5'b0, reset_lookup_pc[9], reset_lookup_pc[10]}) :
                    {BTB_INDEX_WIDTH{1'b0}});
            wire [BTB_INDEX_WIDTH-1:0] lookup_recovery_btb_idx =
                recovery_lookup_pc[
                    BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
                (BTB_INDEX_FOLD_ACTIVE ?
                    BTB_INDEX_WIDTH'({5'b0, recovery_lookup_pc[9],
                                      recovery_lookup_pc[10]}) :
                    {BTB_INDEX_WIDTH{1'b0}});

            // 常规恢复仅在 IFU 的 PC 寄存位置已保存恢复有效标志及目标 PC 后才在此可见它屏蔽陈旧路一拍，
            // 并查询修正 PC 已寄存的 +4 下一地址直接条件恢复不会置位该有效标志，继续使用并行备用路且不增加气泡
            wire lookup_match = lookup_pred_valid_r &&
                                !lookup_recovery_valid_i;
            wire alt_lookup_match = alt_lookup_selected_r &&
                                    alt_lookup_pred_valid_r &&
                                    !lookup_recovery_valid_i;
            wire use_alt_lookup = alt_lookup_selected_r &&
                                  !lookup_recovery_valid_i;
            assign lookup_tage_normal_context_bank =
                lookup_tage_normal_context_r;
            assign lookup_tage_successor_context_bank =
                lookup_tage_successor_context_r;
            assign alt_lookup_tage_context_bank =
                alt_lookup_tage_context_r;
            assign lookup_tage_successor_selected_bank =
                lookup_tage_successor_selected_r;
            wire selected_lookup_match = use_alt_lookup ?
                alt_lookup_match : lookup_match;
            wire lookup_pred_retimed_direction = ENABLE_BPU_TAGE ?
                (lookup_loop_ready_context ? lookup_loop_taken_context :
                                             lookup_tage_context_direction) :
                lookup_pred_direction_r;
            wire lookup_pred_hit_r = lookup_pred_btb_valid_r &&
                lookup_pred_btb_tag_match_r;
            wire lookup_pred_unconditional_r = lookup_pred_hit_r &&
                lookup_pred_unconditional_kind_r;
            wire lookup_pred_branch_r =
                lookup_pred_hit_r && lookup_pred_branch_kind_r &&
                lookup_pred_retimed_direction;
            wire lookup_pred_taken_r =
                lookup_pred_unconditional_r || lookup_pred_branch_r;
            wire alt_lookup_pred_retimed_direction = ENABLE_BPU_TAGE ?
                (alt_lookup_loop_ready_context ?
                    alt_lookup_loop_taken_context :
                    alt_lookup_tage_context_direction) :
                alt_lookup_pred_direction_r;
            wire alt_lookup_pred_hit_r = alt_lookup_pred_btb_valid_r &&
                alt_lookup_pred_btb_tag_match_r;
            wire alt_lookup_pred_unconditional_r = alt_lookup_pred_hit_r &&
                alt_lookup_pred_unconditional_kind_r;
            wire alt_lookup_pred_branch_r =
                alt_lookup_pred_hit_r && alt_lookup_pred_branch_kind_r &&
                alt_lookup_pred_retimed_direction;
            wire alt_lookup_pred_taken_r =
                alt_lookup_pred_unconditional_r ||
                alt_lookup_pred_branch_r;
            wire selected_lookup_taken = use_alt_lookup ?
                alt_lookup_pred_taken_r : lookup_pred_taken_r;
            wire selected_lookup_branch = use_alt_lookup ?
                alt_lookup_pred_branch_r : lookup_pred_branch_r;
            wire lookup_pred_jalr_r = lookup_pred_unconditional_r &&
                lookup_pred_jalr_kind_r;
            wire alt_lookup_pred_jalr_r =
                alt_lookup_pred_unconditional_r &&
                alt_lookup_pred_jalr_kind_r;
            wire selected_lookup_jalr = use_alt_lookup ?
                alt_lookup_pred_jalr_r : lookup_pred_jalr_r;
            wire lookup_pred_return_selected_r =
                lookup_pred_unconditional_r &&
                lookup_pred_return_kind_r;
            wire [`INST_ADDR_WIDTH-1:0] normal_lookup_target =
                lookup_pred_return_selected_r ?
                    lookup_pred_return_target_r : lookup_pred_target_r;
            wire [`INST_ADDR_WIDTH-1:0] selected_lookup_target =
                use_alt_lookup ? alt_lookup_pred_target_r :
                                 normal_lookup_target;
            wire [`INST_ADDR_WIDTH-1:0] normal_lookup_sequential =
                lookup_recovery_valid_i ?
                    recovery_lookup_pc :
                    lookup_pred_sequential_r;
            wire [`INST_ADDR_WIDTH-1:0] selected_lookup_sequential =
                use_alt_lookup ? alt_lookup_pred_sequential_r :
                                 normal_lookup_sequential;
            wire [GHR_WIDTH-1:0] selected_lookup_ghr = use_alt_lookup ?
                alt_lookup_pred_ghr_r : lookup_pred_ghr_r;
            wire use_lookup = pc_valid_i && selected_lookup_match;

            // 并行读取两个已寄存的下一地址候选当前预测的跳转/有效状态仅在该目标寄存沿选择两份已计算数据项，
            // 不再选择 RAM 地址或穿过 TAGE
            assign predictor_pc = selected_lookup_sequential;
            assign successor_predictor_pc = selected_lookup_target;
            // 返回目标与原始 BTB 目标分别存入数据组为下一地址 RAM 选择已寄存 Q 侧目标，
            // 使捕获预测数据项与 capture_predictor_pc 对应同一 PC，也不会把活动 RAS/标签/类别选择器放回宽预测数据项 D 组合锥
            assign successor_predictor_lookup_pc = use_alt_lookup ?
                alt_successor_lookup_pc_r : normal_lookup_target;
            wire [BTB_INDEX_WIDTH-1:0] normal_successor_btb_idx =
                lookup_pred_return_selected_r ?
                    lookup_pred_return_btb_idx_r :
                    lookup_pred_target_btb_idx_r;
            assign successor_btb_idx = use_alt_lookup ?
                alt_successor_lookup_btb_idx_r :
                normal_successor_btb_idx;
            wire capture_successor_lane =
                selected_lookup_match && selected_lookup_taken;
            wire [`INST_ADDR_WIDTH-1:0] capture_predictor_pc =
                capture_successor_lane ? successor_predictor_pc : predictor_pc;
            wire [`INST_ADDR_WIDTH-1:0] predictor_sequential_pc =
                predictor_pc + `INST_ADDR_WIDTH'd4;
            wire [`INST_ADDR_WIDTH-1:0] successor_predictor_sequential_pc =
                successor_predictor_pc + `INST_ADDR_WIDTH'd4;
            wire [`INST_ADDR_WIDTH-1:0] capture_predictor_sequential_pc =
                capture_successor_lane ? successor_predictor_sequential_pc :
                                         predictor_sequential_pc;
            wire capture_predict_btb_valid = btb_init_done &&
                (capture_successor_lane ? successor_btb_hit_valid :
                                          btb_hit_valid);
            wire capture_predict_btb_tag_match = capture_successor_lane ?
                successor_btb_tag_match : btb_tag_match;
            wire capture_predict_hit = capture_predict_btb_valid &&
                capture_predict_btb_tag_match;
            wire capture_predict_unconditional_kind =
                capture_successor_lane ?
                    ((successor_btb_hit_kind == `BPKIND_JAL) ||
                     (successor_btb_hit_kind == `BPKIND_CALL) ||
                     (successor_btb_hit_kind == `BPKIND_RET) ||
                     (successor_btb_hit_kind == `BPKIND_INDIRECT) ||
                     (successor_btb_hit_kind == `BPKIND_ICALL)) :
                    ((btb_hit_kind == `BPKIND_JAL) ||
                     (btb_hit_kind == `BPKIND_CALL) ||
                     (btb_hit_kind == `BPKIND_RET) ||
                     (btb_hit_kind == `BPKIND_INDIRECT) ||
                     (btb_hit_kind == `BPKIND_ICALL));
            wire capture_predict_branch_kind = capture_successor_lane ?
                (successor_btb_hit_kind == `BPKIND_BRANCH) :
                (btb_hit_kind == `BPKIND_BRANCH);
            wire capture_predict_direction = capture_successor_lane ?
                successor_branch_dir_pred : branch_dir_pred;
            wire capture_predict_unconditional = capture_predict_hit &&
                capture_predict_unconditional_kind;
            wire capture_predict_branch = capture_predict_hit &&
                capture_predict_branch_kind && capture_predict_direction;
            wire capture_predict_jalr_kind = capture_successor_lane ?
                ((successor_btb_hit_kind == `BPKIND_RET) ||
                 (successor_btb_hit_kind == `BPKIND_INDIRECT) ||
                 (successor_btb_hit_kind == `BPKIND_ICALL)) :
                ((btb_hit_kind == `BPKIND_RET) ||
                 (btb_hit_kind == `BPKIND_INDIRECT) ||
                 (btb_hit_kind == `BPKIND_ICALL));
            // 两个查询路均在宽数据组捕获原始 BTB 目标RET 在下一拍选择并行寄存的 RAS 数据组，
            // 使常规标签/类别/返回译码不进入全部 32 个目标 D 输入，与下一地址路径相同
            // 仅按类别的下一地址选择器在标签未命中时仍安全：此时 successor_predict_taken 为假，
            // 所有目标输出及下一地址路径均被处理器忽略
            wire [`INST_ADDR_WIDTH-1:0] capture_predict_target =
                capture_successor_lane ? successor_btb_hit_target :
                                         btb_hit_target;
            wire capture_predict_return_kind = ras_nonempty &&
                (capture_successor_lane ?
                    (successor_btb_hit_kind == `BPKIND_RET) :
                    (btb_hit_kind == `BPKIND_RET));
            wire capture_predict_return = capture_predict_unconditional &&
                capture_predict_return_kind;
            wire [BTB_INDEX_WIDTH-1:0] capture_predict_target_btb_idx =
                capture_predict_target[
                    BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
                (BTB_INDEX_FOLD_ACTIVE ?
                    BTB_INDEX_WIDTH'({5'b0, capture_predict_target[9],
                                      capture_predict_target[10]}) :
                    {BTB_INDEX_WIDTH{1'b0}});
            wire [`INST_ADDR_WIDTH-1:0] capture_predict_return_target =
                ras_stack[ras_top_index];
            wire [BTB_INDEX_WIDTH-1:0] capture_predict_return_btb_idx =
                capture_predict_return_target[
                    BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
                (BTB_INDEX_FOLD_ACTIVE ?
                    BTB_INDEX_WIDTH'({5'b0, capture_predict_return_target[9],
                                      capture_predict_return_target[10]}) :
                    {BTB_INDEX_WIDTH{1'b0}});

            // 发射模块给出已寄存备用路后，立即在下一地址存储器旁捕获备用目标较晚的已解析分支有效位只选择已本地保存的地址，
            // 不会使能或写入这组宽寄存器
            always_ff @(posedge clk) begin
                if (lookahead_alt_valid_i) begin
                    alt_successor_lookup_pc_r <= alt_successor_target_d;
                    alt_successor_lookup_btb_idx_r <=
                        alt_successor_btb_idx_d;
                end
            end

            // 原始 BTB 方向状态仅由非 TAGE 预测器使用，只为该能力生成TAGE 使用下方寄存的主预测器上下文，
            // 不应在每个启用实例中生成两个无用方向触发器
            if (ENABLE_BPU_TAGE) begin : gen_tage_direction_context
                assign lookup_pred_direction_r = 1'b0;
                assign alt_lookup_pred_direction_r = 1'b0;
            end else begin : gen_raw_direction_context
                reg lookup_pred_direction_state_q;
                reg alt_lookup_pred_direction_state_q;
                assign lookup_pred_direction_r =
                    lookup_pred_direction_state_q;
                assign alt_lookup_pred_direction_r =
                    alt_lookup_pred_direction_state_q;
                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        lookup_pred_direction_state_q <= 1'b0;
                        alt_lookup_pred_direction_state_q <= 1'b0;
                    end else begin
                        if (lookup_advance_i) begin
                            lookup_pred_direction_state_q <=
                                capture_predict_direction;
                        end else if (lookup_recovery_valid_i) begin
                            lookup_pred_direction_state_q <= 1'b0;
                        end
                        if (lookahead_alt_valid_i) begin
                            alt_lookup_pred_direction_state_q <=
                                alt_branch_dir_pred;
                        end
                    end
                end
            end

            // 全部 RAM 地址在分支解析前形成顺序/跳转路跟随已寄存 IFU 投机状态，备用路从发射数据项寄存器读取相反直接条件 PC
            // 非备用处理器跳转修正先在 IFU 的 PC 寄存器中登记，解析拍不能驱动 BPU 状态或 RAM 地址
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    lookup_pred_valid_r <= 1'b0;
                    lookup_pred_sequential_r <= reset_lookup_pc;
                    lookup_pred_btb_valid_r <= 1'b0;
                    lookup_pred_btb_tag_match_r <= 1'b0;
                    lookup_pred_unconditional_kind_r <= 1'b0;
                    lookup_pred_branch_kind_r <= 1'b0;
                    lookup_tage_normal_context_r <=
                        {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                    lookup_tage_successor_context_r <=
                        {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                    lookup_tage_successor_selected_r <= 1'b0;
                    lookup_pred_jalr_kind_r <= 1'b0;
                    lookup_pred_target_r <= reset_lookup_pc;
                    // 此数据项只会随可复位返回类别有效位被选择，但仍一并初始化若该成员不复位而配套控制有效位复位，
                    // Vivado 会为目标选择器推断互相冲突的置位/复位意图
                    lookup_pred_return_target_r <= reset_lookup_pc;
                    lookup_pred_return_kind_r <= 1'b0;
                    lookup_pred_target_btb_idx_r <= reset_lookup_btb_idx;
                    lookup_pred_return_btb_idx_r <= reset_lookup_btb_idx;
                    lookup_pred_ghr_r <= {GHR_WIDTH{1'b0}};
                    alt_lookup_pred_valid_r <= 1'b0;
                    alt_lookup_pred_sequential_r <=
                        `PC_RESET_ADDR + `INST_ADDR_WIDTH'd4;
                    alt_lookup_pred_btb_valid_r <= 1'b0;
                    alt_lookup_pred_btb_tag_match_r <= 1'b0;
                    alt_lookup_pred_unconditional_kind_r <= 1'b0;
                    alt_lookup_pred_branch_kind_r <= 1'b0;
                    alt_lookup_tage_context_r <=
                        {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                    alt_lookup_pred_jalr_kind_r <= 1'b0;
                    alt_lookup_pred_target_r <=
                        `PC_RESET_ADDR + `INST_ADDR_WIDTH'd4;
                    alt_lookup_pred_ghr_r <= {GHR_WIDTH{1'b0}};
                    alt_lookup_selected_r <= 1'b0;
                end else begin
                    // 复位是唯一无效状态当前拍的跳转修正控制不进入该 D 输入；寄存恢复有效位在下方本地数据项修正前，
                    // 以组合方式屏蔽陈旧路
                    lookup_pred_valid_r <= 1'b1;
                    // 普通跳转后的第一个周期只记录修正 PC 的顺序地址，并把原有
                    // 查询结果标记为无效。下一次请求再使用这个已稳定的地址读取
                    // 预测表，避免 IFU 的 PC 寄存器直接驱动 BTB 标签比较寄存器。
                    // 条件分支方向错误使用备用查询数据，不会进入本分支。
                    if (lookup_recovery_valid_i && !lookup_advance_i) begin
                        lookup_pred_sequential_r <=
                            recovery_lookup_pc;
                        lookup_pred_btb_valid_r <= 1'b0;
                        lookup_pred_btb_tag_match_r <= 1'b0;
                        lookup_pred_unconditional_kind_r <= 1'b0;
                        lookup_pred_branch_kind_r <= 1'b0;
                        lookup_tage_normal_context_r <=
                            {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                        lookup_tage_successor_context_r <=
                            {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
                        lookup_tage_successor_selected_r <= 1'b0;
                        lookup_pred_jalr_kind_r <= 1'b0;
                        lookup_pred_target_r <=
                            recovery_lookup_pc;
                        lookup_pred_target_btb_idx_r <=
                            lookup_recovery_btb_idx;
                        lookup_pred_return_btb_idx_r <=
                            lookup_recovery_btb_idx;
                        lookup_pred_return_kind_r <= 1'b0;
                        lookup_pred_ghr_r <= ghr;
                    end else if (lookup_advance_i) begin
                        lookup_pred_sequential_r <=
                            capture_predictor_sequential_pc;
                        lookup_pred_btb_valid_r <=
                            capture_predict_btb_valid;
                        lookup_pred_btb_tag_match_r <=
                            capture_predict_btb_tag_match;
                        lookup_pred_unconditional_kind_r <=
                            capture_predict_unconditional_kind;
                        lookup_pred_branch_kind_r <=
                            capture_predict_branch_kind;
                        lookup_tage_normal_context_r <= {
                            tage_normal_hit_context,
                            tage_normal_taken_context,
                            tage_normal_weak_context,
                            tage_normal_useful_zero_context,
                            tage_normal_raw_bht_context,
                            tage_normal_base_context,
                            loop_pred_ready,
                            loop_pred_taken
                        };
                        lookup_tage_successor_context_r <= {
                            tage_successor_hit_context,
                            tage_successor_taken_context,
                            tage_successor_weak_context,
                            tage_successor_useful_zero_context,
                            tage_successor_raw_bht_context,
                            tage_successor_base_context,
                            successor_loop_pred_ready,
                            successor_loop_pred_taken
                        };
                        lookup_tage_successor_selected_r <=
                            capture_successor_lane;
                        lookup_pred_jalr_kind_r <=
                            capture_predict_jalr_kind;
                        lookup_pred_target_r <= capture_predict_target;
                        lookup_pred_target_btb_idx_r <=
                            capture_predict_target_btb_idx;
                        lookup_pred_return_target_r <=
                            capture_predict_return_target;
                        lookup_pred_return_btb_idx_r <=
                            capture_predict_return_btb_idx;
                        lookup_pred_return_kind_r <=
                            capture_predict_return_kind;
                        lookup_pred_ghr_r <= predictor_ghr;
                    end
                    if (lookahead_alt_select_i) begin
                        alt_lookup_selected_r <= 1'b1;
                    end else if (lookup_recovery_valid_i ||
                                 lookup_advance_i) begin
                        alt_lookup_selected_r <= 1'b0;
                    end
                    if (lookahead_alt_valid_i) begin
                        // 条件分支专用 PC 修正与处理器 PC 一样优先于同拍 AXI 保持；否则保持期间维持此数据项，
                        // 它可能是条件分支专用 PC 修正后唯一匹配的预测
                        alt_lookup_pred_valid_r <= 1'b1;
                        alt_lookup_pred_sequential_r <=
                            alternate_predictor_pc + `INST_ADDR_WIDTH'd4;
                        alt_lookup_pred_btb_valid_r <=
                            btb_init_done && alt_btb_hit_valid;
                        alt_lookup_pred_btb_tag_match_r <=
                            alt_btb_tag_match;
                        alt_lookup_pred_unconditional_kind_r <=
                            (alt_btb_hit_kind == `BPKIND_JAL) ||
                            (alt_btb_hit_kind == `BPKIND_CALL) ||
                            (alt_btb_hit_kind == `BPKIND_RET) ||
                            (alt_btb_hit_kind == `BPKIND_INDIRECT) ||
                            (alt_btb_hit_kind == `BPKIND_ICALL);
                        alt_lookup_pred_branch_kind_r <=
                            (alt_btb_hit_kind == `BPKIND_BRANCH);
                        alt_lookup_tage_context_r <= {
                            tage_alt_hit_context,
                            tage_alt_taken_context,
                            tage_alt_weak_context,
                            tage_alt_useful_zero_context,
                            tage_alt_raw_bht_context,
                            tage_alt_base_context,
                            alt_loop_pred_ready,
                            alt_loop_pred_taken
                        };
                        alt_lookup_pred_jalr_kind_r <=
                            (alt_btb_hit_kind == `BPKIND_RET) ||
                            (alt_btb_hit_kind == `BPKIND_INDIRECT) ||
                            (alt_btb_hit_kind == `BPKIND_ICALL);
                        alt_lookup_pred_target_r <= alt_predict_target;
                        alt_lookup_pred_ghr_r <= alternate_predictor_ghr;
                    end else if (lookup_advance_i) begin
                        alt_lookup_pred_valid_r <= 1'b0;
                    end
                end
            end


            assign branch_taken_o = pc_select_enable_i &&
                                    selected_lookup_match &&
                                    selected_lookup_taken;
            assign branch_addr_o = selected_lookup_match ?
                                   selected_lookup_target :
                                   (pc_i + `INST_ADDR_WIDTH'd4);
            assign lookahead_taken_o = selected_lookup_match &&
                                       selected_lookup_taken;
            // 仅在 lookahead_taken_o 置位时使用顺序路拥有自己的寄存总线，因此未命中不能在下一次预测器查询前，
            // 将 pc+4 重新引入该目标总线
            assign lookahead_target_o = selected_lookup_target;
            assign lookahead_sequential_o = selected_lookup_sequential;
            assign pred_taken_o = use_lookup && selected_lookup_taken;
            assign is_pred_branch_o = use_lookup && selected_lookup_branch;
            assign is_pred_jalr_o = use_lookup && selected_lookup_jalr;
            // 已接收的非跳转修正请求必然置位 pc_valid_i，因此这些未门控状态位与该请求写入的预测方向、目标地址和类别相同
            // 较晚到达跳转修正时 AXI 地址槽在同一沿失效；允许无效槽捕获寄存状态位，可使跳转修正有效组合锥远离每个预测信息 RAM 数据输入
            assign fetch_meta_live_taken =
                selected_lookup_match && selected_lookup_taken;
            assign fetch_meta_live_branch =
                selected_lookup_match && selected_lookup_branch;
            assign fetch_meta_live_jalr =
                selected_lookup_match && selected_lookup_jalr;
            assign pred_target_o = selected_lookup_match ?
                                   selected_lookup_target :
                                   (pc_i + `INST_ADDR_WIDTH'd4);
            assign pred_ghr_o = selected_lookup_match ?
                                selected_lookup_ghr : ghr;
        end else begin : gen_direct_c_prediction
            assign predictor_pc = pc_i;
            assign lookup_tage_normal_context_bank =
                {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
            assign lookup_tage_successor_context_bank =
                {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
            assign alt_lookup_tage_context_bank =
                {TAGE_LOOKUP_CONTEXT_WIDTH{1'b0}};
            assign lookup_tage_successor_selected_bank = 1'b0;
            assign successor_predictor_pc = pc_i;
            assign successor_predictor_lookup_pc = pc_i;
            assign successor_btb_idx =
                pc_i[BTB_INDEX_WIDTH+PC_ALIGN_BITS-1:PC_ALIGN_BITS] ^
                (BTB_INDEX_FOLD_ACTIVE ?
                    BTB_INDEX_WIDTH'({5'b0, pc_i[9], pc_i[10]}) :
                    {BTB_INDEX_WIDTH{1'b0}});
            assign branch_taken_o = pc_valid_i && predict_taken;
            assign branch_addr_o = predict_target;
            assign lookahead_taken_o = predict_taken;
            assign lookahead_target_o = predict_target;
            assign lookahead_sequential_o =
                pc_i + `INST_ADDR_WIDTH'd4;
            assign pred_taken_o = pc_valid_i && predict_taken;
            assign is_pred_branch_o = pc_valid_i && predict_branch;
            assign is_pred_jalr_o = pc_valid_i && predict_jalr;
            assign fetch_meta_live_taken = predict_taken;
            assign fetch_meta_live_branch = predict_branch;
            assign fetch_meta_live_jalr = predict_jalr;
            assign pred_target_o = predict_target;
            assign pred_ghr_o = ghr;
        end
    endgenerate

    // 请求地址、预测方向、目标类别和命中状态保持至对应 AXI 响应若响应须等待较早指令，按原 AXI 本地预测信息数组的方式，
    // 将寄存数据项复制到指令 FIFO 槽并发地址写和响应复制使用非阻塞语义，故响应总是观察到旧槽值
    // 取指预测信息 FIFO 将请求拍的预测方向、目标地址和类别随地址和指令传递到响应拍
    generate
        if (!ENABLE_C) begin : gen_fetch_meta_fifo
            localparam int FETCH_META_WIDTH =
                3 + `INST_ADDR_WIDTH + BPU_GHR_BITS;
            wire [FETCH_META_WIDTH-1:0] live_fetch_meta = {
                fetch_meta_live_taken,
                fetch_meta_live_branch,
                fetch_meta_live_jalr,
                pred_target_o,
                pred_ghr_o
            };
            reg [FETCH_META_WIDTH-1:0] fetch_addr_meta [0:1];
            reg [FETCH_META_WIDTH-1:0] fetch_inst_meta [0:1];
            wire [FETCH_META_WIDTH-1:0] selected_fetch_meta =
                fetch_meta_inst_empty_i ?
                    fetch_addr_meta[fetch_meta_addr_rd_ptr_i] :
                    fetch_inst_meta[fetch_meta_inst_rd_ptr_i];

            always_ff @(posedge clk) begin
                if (fetch_meta_addr_push_i) begin
                    fetch_addr_meta[fetch_meta_addr_push_ptr_i] <= live_fetch_meta;
                end

                if (fetch_meta_inst_push_i) begin
                    fetch_inst_meta[fetch_meta_inst_wr_ptr_i] <=
                        fetch_addr_meta[fetch_meta_addr_rd_ptr_i];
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
    wire update_is_control = update_valid_i && (update_kind_i != `BPKIND_INVALID);
    wire update_backward = update_backward_i;
    wire [1:0] bht_update_ctr = real_taken_i ?
        ((bht_update_ctr_raw == STRONG_TAKEN) ?
            bht_update_ctr_raw : bht_update_ctr_raw + 2'b01) :
        ((bht_update_ctr_raw == STRONG_NOT_TAKEN) ?
            bht_update_ctr_raw : bht_update_ctr_raw - 2'b01);

    // 三条 BHT 查询副本初始化后始终接收同一写地址和数据。训练读只需保留
    // 一次，另外两个读口用于正常和备用预测查询，避免重复的更新读 RAM。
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
        .read1_addr_i   (alt_bht_idx),
        .read1_data_o   (alt_bht_ctr_raw)
    );

    gnrl_ram_2r1w_async #(
        .DATA_WIDTH (2),
        .ADDR_WIDTH (BHT_INDEX_WIDTH),
        .DEPTH      (BHT_ENTRIES)
    ) u_bht_successor (
        .clk            (clk),
        .write_enable_i (bht_write_enable),
        .write_addr_i   (bht_write_idx),
        .write_data_i   (bht_write_entry),
        .read0_addr_i   (successor_bht_idx),
        .read0_data_o   (successor_bht_ctr_raw),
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

    gnrl_ram_1r1w_async #(
        .DATA_WIDTH (BTB_ENTRY_WIDTH),
        .ADDR_WIDTH (BTB_INDEX_WIDTH),
        .DEPTH      (BTB_SETS)
    ) u_btb_alt (
        .clk            (clk),
        .write_enable_i (btb_write_enable),
        .write_addr_i   (btb_write_idx),
        .write_data_i   (btb_write_entry),
        .read_addr_i    (alt_btb_idx),
        .read_data_o    (alt_btb_hit_entry)
    );

    gnrl_ram_1r1w_async #(
        .DATA_WIDTH (BTB_ENTRY_WIDTH),
        .ADDR_WIDTH (BTB_INDEX_WIDTH),
        .DEPTH      (BTB_SETS)
    ) u_btb_successor (
        .clk            (clk),
        .write_enable_i (btb_write_enable),
        .write_addr_i   (btb_write_idx),
        .write_data_i   (btb_write_entry),
        .read_addr_i    (successor_btb_idx),
        .read_data_o    (successor_btb_hit_entry)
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

    // BHT 与 RAS 时序块维护全局历史、返回栈和方向计数器的架构顺序
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            bht_init_done <= 1'b0;
            bht_init_idx <= {BHT_INDEX_WIDTH{1'b0}};
            ghr <= {GHR_WIDTH{1'b0}};
            ras_sp <= {RAS_PTR_WIDTH{1'b0}};
        end else begin
            if (!bht_init_done) begin
                if (bht_init_idx == BHT_LAST_INDEX) begin
                    bht_init_done <= 1'b1;
                end
                bht_init_idx <= bht_init_idx + 1'b1;
            end

            if (update_is_control) begin
                ghr <= ghr_after_update;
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
