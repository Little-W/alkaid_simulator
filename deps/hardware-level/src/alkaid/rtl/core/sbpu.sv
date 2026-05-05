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

// 动态分支预测模块
// BTB + optimized tagged skewed GShare BHT + RAS
module sbpu (
    input wire clk,
    input wire rst_n,

    input wire [`INST_ADDR_WIDTH-1:0] pc_i,          // 当前 PC
    input wire                        pc_valid_i,    // 当前 PC 是否有效

    output wire                       branch_taken_o,   // 预测是否跳
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,   // 预测目标
    output wire                       is_pred_branch_o, // 本条是否为预测分支
    output wire [`GHR_WIDTH-1:0]      pred_ghr_o,       // 预测时的 GHR 快照

    // -------- EXU -> predictor 回写接口 --------
    input wire                        update_valid_i,   // 需更新?
    input wire [`INST_ADDR_WIDTH-1:0] update_pc_i,      // 被更新 PC
    input wire [`INST_ADDR_WIDTH-1:0] update_target_i,  // 实际目标
    input wire [  `BP_KIND_WIDTH-1:0] update_kind_i,    // 实际类型
    input wire                        real_taken_i,     // 实际结果
    input wire [`GHR_WIDTH-1:0]       update_ghr_i      // 预测时 GHR 快照
);

    typedef enum logic [`BHT_CNT_WIDTH-1:0] {
        STRONG_NOT_TAKEN = 2'b00,
        WEAK_NOT_TAKEN   = 2'b01,
        WEAK_TAKEN       = 2'b10,
        STRONG_TAKEN     = 2'b11
    } bht_cnt_t;

    localparam int BHT_WAY_WIDTH = (`BHT_WAYS <= 1) ? 1 : $clog2(`BHT_WAYS);

    // ------------------------------------------------------------------------
    // BTB: 记录分支/跳转的历史目标，采用原有 2 路组相联结构
    // ------------------------------------------------------------------------
    logic                         btb_valid  [`BTB_WAYS][`BTB_SETS];
    logic [`BTB_TAG_WIDTH-1:0]    btb_tag    [`BTB_WAYS][`BTB_SETS];
    logic [  `BP_KIND_WIDTH-1:0]  btb_kind   [`BTB_WAYS][`BTB_SETS];
    logic [`INST_ADDR_WIDTH-1:0]  btb_target [`BTB_WAYS][`BTB_SETS];
    logic                         btb_lru    [`BTB_SETS];

    // ------------------------------------------------------------------------
    // Optimized tagged skewed GShare BHT
    //
    // 每个 way 是一张独立 bank：
    // - 每个 way 使用不同 PC hash + 不同 GHR fold；
    // - 每个 entry 保存 valid + tag + 2-bit counter；
    // - tag 命中才使用该 way 的预测；
    // - 多个 way 命中时采用固定优先级：高编号 way 优先；
    // - tag miss 时回退到 BTFN；
    // - 仅 fallback 预测错误时分配新 entry，减少表项抖动。
    //
    // 时序优化：
    // - 预测路径使用 ghr_idx_fold_way / ghr_tag_fold_way 寄存器；
    // - 不在 pc_i -> branch_taken_o 的路径上展开长 GHR fold 网络。
    // ------------------------------------------------------------------------
    logic                         bht_valid [`BHT_WAYS][`BHT_ENTRIES];
    logic [`BHT_TAG_WIDTH-1:0]    bht_tag   [`BHT_WAYS][`BHT_ENTRIES];
    logic [`BHT_CNT_WIDTH-1:0]    bht_ctr   [`BHT_WAYS][`BHT_ENTRIES];

    logic [`BHT_IDX_WIDTH-1:0]    bht_ridx_way       [`BHT_WAYS];
    logic [`BHT_TAG_WIDTH-1:0]    bht_rtag_way       [`BHT_WAYS];

    logic [`BHT_IDX_WIDTH-1:0]    update_bht_idx_way [`BHT_WAYS];
    logic [`BHT_TAG_WIDTH-1:0]    update_bht_tag_way [`BHT_WAYS];

    logic                         bht_way_hit        [`BHT_WAYS];
    logic                         bht_update_way_hit [`BHT_WAYS];

    logic                         bht_tag_hit;
    logic [BHT_WAY_WIDTH-1:0]     bht_hit_way;
    logic                         bht_pred_taken;

    logic                         bht_update_hit;
    logic [BHT_WAY_WIDTH-1:0]     bht_update_hit_way;

    logic                         bht_has_invalid;
    logic [BHT_WAY_WIDTH-1:0]     bht_invalid_way;

    logic                         bht_has_weak;
    logic [BHT_WAY_WIDTH-1:0]     bht_weak_way;

    logic [BHT_WAY_WIDTH-1:0]     bht_alloc_way;
    logic                         bht_need_alloc;

    logic [BHT_WAY_WIDTH-1:0]     bht_replace_ptr [`BHT_ENTRIES];
    logic [BHT_WAY_WIDTH-1:0]     bht_replace_next;
    logic [`BHT_IDX_WIDTH-1:0]    bht_replace_idx;

    logic                         bht_fallback_pred;
    logic                         update_fallback_pred;

    integer                       bht_find_i;

    logic [`GHR_WIDTH-1:0]        ghr;

    // 预折叠 GHR 寄存器，专门优化预测路径
    logic [`BHT_IDX_WIDTH-1:0]    ghr_idx_fold_way      [`BHT_WAYS];
    logic [`BHT_TAG_WIDTH-1:0]    ghr_tag_fold_way      [`BHT_WAYS];
    logic [`BHT_IDX_WIDTH-1:0]    ghr_idx_fold_next_way [`BHT_WAYS];
    logic [`BHT_TAG_WIDTH-1:0]    ghr_tag_fold_next_way [`BHT_WAYS];

    // ------------------------------------------------------------------------
    // RAS: 只服务于函数返回，CALL 入栈、RET 出栈
    // ------------------------------------------------------------------------
`ifndef DISABLE_BP_RAS
    logic [`INST_ADDR_WIDTH-1:0]  ras_stack [`RAS_DEPTH];
    logic [`RAS_PTR_WIDTH:0]      ras_count;
`endif

    logic [`BTB_IDX_WIDTH-1:0]    btb_ridx;
    logic [`BTB_TAG_WIDTH-1:0]    btb_rtag;
    logic                         btb_hit_way0;
    logic                         btb_hit_way1;
    logic                         btb_hit;
    logic                         btb_pred_way;

`ifndef DISABLE_BP_RAS
    logic [`INST_ADDR_WIDTH-1:0]  ras_top;
`endif

    logic                         predict_taken_r;
    logic [`INST_ADDR_WIDTH-1:0]  predict_addr_r;

    logic [`BTB_IDX_WIDTH-1:0]    update_btb_idx;
    logic [`BTB_TAG_WIDTH-1:0]    update_btb_tag;
    logic                         update_hit_way0;
    logic                         update_hit_way1;
    logic                         update_way;

    logic [`BTB_IDX_WIDTH-1:0]    update_btb_idx_q;
    logic [`BTB_TAG_WIDTH-1:0]    update_btb_tag_q;
    logic [`BHT_IDX_WIDTH-1:0]    update_pc_idx_q;

    logic [`GHR_WIDTH-1:0]        ghr_next;

    logic                         update_valid_q;
    logic [`INST_ADDR_WIDTH-1:0]  update_pc_q;
    logic [`INST_ADDR_WIDTH-1:0]  update_target_q;
    logic [  `BP_KIND_WIDTH-1:0]  update_kind_q;
    logic                         real_taken_q;
    logic [`GHR_WIDTH-1:0]        update_ghr_q;

    // ------------------------------------------------------------------------
    // Hash / update helper functions
    // ------------------------------------------------------------------------

    // 慢速 GHR fold：只用于更新路径和 fold 寄存器更新，不在预测输出关键路径上
    function automatic logic [`BHT_IDX_WIDTH-1:0] fold_hist_idx_slow;
        input logic [`GHR_WIDTH-1:0] hist;
        input int unsigned           way_id;

        integer k;
        integer pos;
        begin
            fold_hist_idx_slow = {`BHT_IDX_WIDTH{1'b0}};

            for (k = 0; k < `GHR_WIDTH; k = k + 1) begin
                pos = (k * (2 * way_id + 1) + way_id) % `BHT_IDX_WIDTH;
                fold_hist_idx_slow[pos] = fold_hist_idx_slow[pos] ^ hist[k];
            end
        end
    endfunction

    function automatic logic [`BHT_TAG_WIDTH-1:0] fold_hist_tag_slow;
        input logic [`GHR_WIDTH-1:0] hist;
        input int unsigned           way_id;

        integer k;
        integer pos;
        begin
            fold_hist_tag_slow = {`BHT_TAG_WIDTH{1'b0}};

            for (k = 0; k < `GHR_WIDTH; k = k + 1) begin
                pos = (k * (2 * way_id + 3) + 1) % `BHT_TAG_WIDTH;
                fold_hist_tag_slow[pos] = fold_hist_tag_slow[pos] ^ hist[k];
            end
        end
    endfunction

    // 快速 PC index hash：预测路径使用，只做少量移位和异或
    function automatic logic [`BHT_IDX_WIDTH-1:0] fast_pc_idx_hash;
        input logic [`INST_ADDR_WIDTH-1:0] pc;
        input int unsigned                 way_id;

        logic [`INST_ADDR_WIDTH-1:0] pc_word;
        logic [`INST_ADDR_WIDTH-1:0] mix0;
        logic [`INST_ADDR_WIDTH-1:0] mix1;
        logic [31:0]                 salt32;
        begin
            pc_word = pc >> 2;

            mix0   = pc_word;
            mix1   = (pc_word >> (way_id + 1)) ^
                     (pc_word >> (`BHT_IDX_WIDTH + way_id + 1));

            salt32 = 32'h9e37_79b9 ^ (way_id * 32'h7f4a_7c15);

            fast_pc_idx_hash = mix0[`BHT_IDX_WIDTH-1:0] ^
                               mix1[`BHT_IDX_WIDTH-1:0] ^
                               salt32[`BHT_IDX_WIDTH-1:0];
        end
    endfunction

    // 快速 PC tag hash：预测路径使用
    function automatic logic [`BHT_TAG_WIDTH-1:0] fast_pc_tag_hash;
        input logic [`INST_ADDR_WIDTH-1:0] pc;
        input int unsigned                 way_id;

        logic [`INST_ADDR_WIDTH-1:0] pc_word;
        logic [`INST_ADDR_WIDTH-1:0] mix0;
        logic [`INST_ADDR_WIDTH-1:0] mix1;
        logic [`INST_ADDR_WIDTH-1:0] mix2;
        logic [31:0]                 salt32;
        begin
            pc_word = pc >> 2;

            mix0   = pc_word;
            mix1   = pc_word >> (`BHT_IDX_WIDTH + way_id + 1);
            mix2   = pc_word >> ((2 * `BHT_IDX_WIDTH) + way_id + 1);

            salt32 = 32'h5a5a_a5a5 ^ (way_id * 32'h85eb_ca6b);

            fast_pc_tag_hash = mix0[`BHT_TAG_WIDTH-1:0] ^
                               mix1[`BHT_TAG_WIDTH-1:0] ^
                               mix2[`BHT_TAG_WIDTH-1:0] ^
                               salt32[`BHT_TAG_WIDTH-1:0];
        end
    endfunction

    function automatic logic [`BHT_IDX_WIDTH-1:0] make_bht_idx_fast;
        input logic [`INST_ADDR_WIDTH-1:0] pc;
        input logic [`BHT_IDX_WIDTH-1:0]   hist_fold;
        input int unsigned                 way_id;

        begin
            make_bht_idx_fast = fast_pc_idx_hash(pc, way_id) ^ hist_fold;
        end
    endfunction

    function automatic logic [`BHT_TAG_WIDTH-1:0] make_bht_tag_fast;
        input logic [`INST_ADDR_WIDTH-1:0] pc;
        input logic [`BHT_TAG_WIDTH-1:0]   hist_fold;
        input int unsigned                 way_id;

        begin
            make_bht_tag_fast = fast_pc_tag_hash(pc, way_id) ^ hist_fold;
        end
    endfunction

    function automatic logic [`BHT_CNT_WIDTH-1:0] bht_sat_update;
        input logic [`BHT_CNT_WIDTH-1:0] old_cnt;
        input logic                      taken;

        begin
            if (taken) begin
                if (old_cnt == STRONG_TAKEN) begin
                    bht_sat_update = old_cnt;
                end else begin
                    bht_sat_update = old_cnt + 1'b1;
                end
            end else begin
                if (old_cnt == STRONG_NOT_TAKEN) begin
                    bht_sat_update = old_cnt;
                end else begin
                    bht_sat_update = old_cnt - 1'b1;
                end
            end
        end
    endfunction

    function automatic logic bht_is_weak;
        input logic [`BHT_CNT_WIDTH-1:0] cnt;

        begin
            bht_is_weak = (cnt == WEAK_NOT_TAKEN) ||
                          (cnt == WEAK_TAKEN);
        end
    endfunction

    function automatic logic [BHT_WAY_WIDTH-1:0] bht_way_next;
        input logic [BHT_WAY_WIDTH-1:0] way;

        begin
            if (`BHT_WAYS <= 1) begin
                bht_way_next = {BHT_WAY_WIDTH{1'b0}};
            end else if (way == (`BHT_WAYS - 1)) begin
                bht_way_next = {BHT_WAY_WIDTH{1'b0}};
            end else begin
                bht_way_next = way + {{(BHT_WAY_WIDTH-1){1'b0}}, 1'b1};
            end
        end
    endfunction

    // ------------------------------------------------------------------------
    // BTB 预测路径
    // ------------------------------------------------------------------------
    assign btb_ridx     = pc_i[`BTB_IDX_WIDTH+1:2];
    assign btb_rtag     = pc_i[`INST_ADDR_WIDTH-1:(`BTB_IDX_WIDTH+2)];
    assign btb_hit_way0 = btb_valid[0][btb_ridx] &&
                          (btb_tag[0][btb_ridx] == btb_rtag);
    assign btb_hit_way1 = btb_valid[1][btb_ridx] &&
                          (btb_tag[1][btb_ridx] == btb_rtag);
    assign btb_hit      = btb_hit_way0 || btb_hit_way1;
    assign btb_pred_way = btb_hit_way0 ? 1'b0 : 1'b1;

    // ------------------------------------------------------------------------
    // Optimized tagged skewed GShare 预测路径
    // ------------------------------------------------------------------------
    genvar g_hash_way;
    generate
        for (g_hash_way = 0; g_hash_way < `BHT_WAYS; g_hash_way = g_hash_way + 1) begin : GEN_BHT_HASH
            localparam int BHT_WAY_ID = g_hash_way;

            // 预测路径：使用预折叠 GHR，减少 pc_i -> prediction 的组合路径
            assign bht_ridx_way[BHT_WAY_ID] =
                make_bht_idx_fast(
                    pc_i,
                    ghr_idx_fold_way[BHT_WAY_ID],
                    BHT_WAY_ID
                );

            assign bht_rtag_way[BHT_WAY_ID] =
                make_bht_tag_fast(
                    pc_i,
                    ghr_tag_fold_way[BHT_WAY_ID],
                    BHT_WAY_ID
                );

            // 更新路径：使用 update_ghr_q，保证和预测时历史一致
            assign update_bht_idx_way[BHT_WAY_ID] =
                make_bht_idx_fast(
                    update_pc_q,
                    fold_hist_idx_slow(update_ghr_q, BHT_WAY_ID),
                    BHT_WAY_ID
                );

            assign update_bht_tag_way[BHT_WAY_ID] =
                make_bht_tag_fast(
                    update_pc_q,
                    fold_hist_tag_slow(update_ghr_q, BHT_WAY_ID),
                    BHT_WAY_ID
                );

            assign bht_way_hit[BHT_WAY_ID] =
                bht_valid[BHT_WAY_ID][bht_ridx_way[BHT_WAY_ID]] &&
                (bht_tag[BHT_WAY_ID][bht_ridx_way[BHT_WAY_ID]] ==
                 bht_rtag_way[BHT_WAY_ID]);

            assign bht_update_way_hit[BHT_WAY_ID] =
                bht_valid[BHT_WAY_ID][update_bht_idx_way[BHT_WAY_ID]] &&
                (bht_tag[BHT_WAY_ID][update_bht_idx_way[BHT_WAY_ID]] ==
                 update_bht_tag_way[BHT_WAY_ID]);

            // 下一拍 GHR 对应的预折叠值
            assign ghr_idx_fold_next_way[BHT_WAY_ID] =
                fold_hist_idx_slow(ghr_next, BHT_WAY_ID);

            assign ghr_tag_fold_next_way[BHT_WAY_ID] =
                fold_hist_tag_slow(ghr_next, BHT_WAY_ID);
        end
    endgenerate

    always_comb begin
        bht_tag_hit    = 1'b0;
        bht_hit_way    = {BHT_WAY_WIDTH{1'b0}};
        bht_pred_taken = 1'b0;

        // 固定优先级：高编号 way 优先
        for (bht_find_i = `BHT_WAYS - 1; bht_find_i >= 0; bht_find_i = bht_find_i - 1) begin
            if (!bht_tag_hit && bht_way_hit[bht_find_i]) begin
                bht_tag_hit    = 1'b1;
                bht_hit_way    = bht_find_i[BHT_WAY_WIDTH-1:0];
                bht_pred_taken = bht_ctr[bht_find_i][bht_ridx_way[bht_find_i]][`BHT_CNT_WIDTH-1];
            end
        end
    end

    // tag miss 时的冷启动 fallback：BTFN
    assign bht_fallback_pred = (btb_target[btb_pred_way][btb_ridx] < pc_i);

`ifndef DISABLE_BP_RAS
    assign ras_top = (ras_count == 0)
        ? (pc_i + 32'd4)
        : ras_stack[ras_count - 1'b1];
`endif

    always_comb begin
        predict_taken_r = 1'b0;
        predict_addr_r  = pc_i + 32'd4;

        if (btb_hit) begin
            case (btb_kind[btb_pred_way][btb_ridx])
                BPKIND_BRANCH: begin
                    if (bht_tag_hit) begin
                        predict_taken_r = bht_pred_taken;
                    end else begin
                        predict_taken_r = bht_fallback_pred;
                    end

                    if (predict_taken_r) begin
                        predict_addr_r = btb_target[btb_pred_way][btb_ridx];
                    end
                end

                BPKIND_JAL,
                BPKIND_CALL,
                BPKIND_INDIRECT: begin
                    predict_taken_r = 1'b1;
                    predict_addr_r  = btb_target[btb_pred_way][btb_ridx];
                end

                BPKIND_RET: begin
                    predict_taken_r = 1'b1;
`ifdef DISABLE_BP_RAS
                    predict_addr_r  = btb_target[btb_pred_way][btb_ridx];
`else
                    predict_addr_r  = ras_top;
`endif
                end

                default: begin
                    predict_taken_r = 1'b0;
                    predict_addr_r  = pc_i + 32'd4;
                end
            endcase
        end
    end

    assign branch_taken_o   = predict_taken_r & pc_valid_i;
    assign branch_addr_o    = predict_addr_r;
    assign is_pred_branch_o = branch_taken_o;
    assign pred_ghr_o       = ghr;

    // ------------------------------------------------------------------------
    // 更新路径
    // ------------------------------------------------------------------------
    assign update_btb_idx = update_btb_idx_q;
    assign update_btb_tag = update_btb_tag_q;

    always_comb begin
        bht_update_hit     = 1'b0;
        bht_update_hit_way = {BHT_WAY_WIDTH{1'b0}};

        bht_has_invalid    = 1'b0;
        bht_invalid_way    = {BHT_WAY_WIDTH{1'b0}};

        bht_has_weak       = 1'b0;
        bht_weak_way       = {BHT_WAY_WIDTH{1'b0}};

        // 更新命中检测：高编号 way 优先
        for (bht_find_i = `BHT_WAYS - 1; bht_find_i >= 0; bht_find_i = bht_find_i - 1) begin
            if (!bht_update_hit && bht_update_way_hit[bht_find_i]) begin
                bht_update_hit     = 1'b1;
                bht_update_hit_way = bht_find_i[BHT_WAY_WIDTH-1:0];
            end
        end

        // invalid way 检测：低编号 way 优先
        for (bht_find_i = 0; bht_find_i < `BHT_WAYS; bht_find_i = bht_find_i + 1) begin
            if (!bht_has_invalid &&
                !bht_valid[bht_find_i][update_bht_idx_way[bht_find_i]]) begin
                bht_has_invalid = 1'b1;
                bht_invalid_way = bht_find_i[BHT_WAY_WIDTH-1:0];
            end
        end

        // weak way 检测：低编号 way 优先
        for (bht_find_i = 0; bht_find_i < `BHT_WAYS; bht_find_i = bht_find_i + 1) begin
            if (!bht_has_weak &&
                bht_valid[bht_find_i][update_bht_idx_way[bht_find_i]] &&
                bht_is_weak(bht_ctr[bht_find_i][update_bht_idx_way[bht_find_i]])) begin
                bht_has_weak = 1'b1;
                bht_weak_way = bht_find_i[BHT_WAY_WIDTH-1:0];
            end
        end

        if (bht_update_hit) begin
            bht_alloc_way = bht_update_hit_way;
        end else if (bht_has_invalid) begin
            bht_alloc_way = bht_invalid_way;
        end else if (bht_has_weak) begin
            bht_alloc_way = bht_weak_way;
        end else begin
            bht_alloc_way = bht_replace_ptr[bht_replace_idx];
        end

        bht_replace_next = bht_way_next(bht_alloc_way);
    end

    assign update_fallback_pred = (update_target_q < update_pc_q);

    assign bht_need_alloc = update_valid_q &&
                            (update_kind_q == BPKIND_BRANCH) &&
                            !bht_update_hit &&
                            (update_fallback_pred != real_taken_q);

    // replacement pointer 使用 way0 的 skewed index 作为上下文索引
    assign bht_replace_idx = update_bht_idx_way[0];

    assign update_hit_way0 = btb_valid[0][update_btb_idx] &&
                             (btb_tag[0][update_btb_idx] == update_btb_tag);
    assign update_hit_way1 = btb_valid[1][update_btb_idx] &&
                             (btb_tag[1][update_btb_idx] == update_btb_tag);

    assign update_way = update_hit_way0 ? 1'b0 :
                        update_hit_way1 ? 1'b1 :
                        btb_lru[update_btb_idx];

    assign ghr_next = (update_valid_q && (update_kind_q != BPKIND_INVALID))
        ? {ghr[`GHR_WIDTH-2:0], real_taken_q}
        : ghr;

    // ------------------------------------------------------------------------
    // 更新信息打一拍
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            update_valid_q   <= 1'b0;
            update_pc_q      <= {`INST_ADDR_WIDTH{1'b0}};
            update_target_q  <= {`INST_ADDR_WIDTH{1'b0}};
            update_kind_q    <= BPKIND_INVALID;
            real_taken_q     <= 1'b0;
            update_ghr_q     <= {`GHR_WIDTH{1'b0}};
            update_btb_idx_q <= {`BTB_IDX_WIDTH{1'b0}};
            update_btb_tag_q <= {`BTB_TAG_WIDTH{1'b0}};
            update_pc_idx_q  <= {`BHT_IDX_WIDTH{1'b0}};
        end else begin
            update_valid_q   <= update_valid_i;
            update_pc_q      <= update_pc_i;
            update_target_q  <= update_target_i;
            update_kind_q    <= update_kind_i;
            real_taken_q     <= real_taken_i;
            update_ghr_q     <= update_ghr_i;
            update_btb_idx_q <= update_pc_i[`BTB_IDX_WIDTH+1:2];
            update_btb_tag_q <= update_pc_i[`INST_ADDR_WIDTH-1:(`BTB_IDX_WIDTH+2)];
            update_pc_idx_q  <= update_pc_i[`BHT_IDX_WIDTH+1:2];
        end
    end

    // ------------------------------------------------------------------------
    // Tagged skewed BHT entry array
    // generate 逐项生成，避免 Verilator BLKLOOPINIT
    // ------------------------------------------------------------------------
    genvar g_bht_way;
    genvar g_bht_entry;
    generate
        for (g_bht_way = 0; g_bht_way < `BHT_WAYS; g_bht_way = g_bht_way + 1) begin : GEN_BHT_WAY
            for (g_bht_entry = 0; g_bht_entry < `BHT_ENTRIES; g_bht_entry = g_bht_entry + 1) begin : GEN_BHT_ENTRY
                localparam logic [BHT_WAY_WIDTH-1:0]  BHT_WAY_IDX   = g_bht_way[BHT_WAY_WIDTH-1:0];
                localparam logic [`BHT_IDX_WIDTH-1:0] BHT_ENTRY_IDX = g_bht_entry[`BHT_IDX_WIDTH-1:0];

                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        bht_valid[g_bht_way][g_bht_entry] <= 1'b0;
                        bht_tag[g_bht_way][g_bht_entry]   <= {`BHT_TAG_WIDTH{1'b0}};
                        bht_ctr[g_bht_way][g_bht_entry]   <= WEAK_NOT_TAKEN;
                    end else if (update_valid_q &&
                                 (update_kind_q == BPKIND_BRANCH) &&
                                 (bht_alloc_way == BHT_WAY_IDX) &&
                                 (update_bht_idx_way[g_bht_way] == BHT_ENTRY_IDX)) begin
                        if (bht_update_hit) begin
                            bht_ctr[g_bht_way][g_bht_entry] <=
                                bht_sat_update(
                                    bht_ctr[g_bht_way][g_bht_entry],
                                    real_taken_q
                                );
                        end else if (bht_need_alloc) begin
                            bht_valid[g_bht_way][g_bht_entry] <= 1'b1;
                            bht_tag[g_bht_way][g_bht_entry]   <= update_bht_tag_way[g_bht_way];
                            bht_ctr[g_bht_way][g_bht_entry]   <=
                                real_taken_q ? WEAK_TAKEN : WEAK_NOT_TAKEN;
                        end
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // BHT replacement pointer
    // 仅在真正分配新 entry 时推进
    // ------------------------------------------------------------------------
    genvar g_bht_rr;
    generate
        for (g_bht_rr = 0; g_bht_rr < `BHT_ENTRIES; g_bht_rr = g_bht_rr + 1) begin : GEN_BHT_REPLACE_PTR
            localparam logic [`BHT_IDX_WIDTH-1:0] BHT_RR_IDX = g_bht_rr[`BHT_IDX_WIDTH-1:0];

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    bht_replace_ptr[g_bht_rr] <= {BHT_WAY_WIDTH{1'b0}};
                end else if (bht_need_alloc &&
                             (bht_replace_idx == BHT_RR_IDX)) begin
                    bht_replace_ptr[g_bht_rr] <= bht_replace_next;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // BTB entry array
    // ------------------------------------------------------------------------
    genvar g_way;
    genvar g_set;
    generate
        for (g_way = 0; g_way < `BTB_WAYS; g_way = g_way + 1) begin : GEN_BTB_WAY
            for (g_set = 0; g_set < `BTB_SETS; g_set = g_set + 1) begin : GEN_BTB_SET
                localparam logic [`BTB_IDX_WIDTH-1:0] BTB_SET_IDX = g_set[`BTB_IDX_WIDTH-1:0];
                localparam logic                      BTB_WAY_IDX = g_way[0];

                always_ff @(posedge clk or negedge rst_n) begin
                    if (!rst_n) begin
                        btb_valid[g_way][g_set]  <= 1'b0;
                        btb_tag[g_way][g_set]    <= {`BTB_TAG_WIDTH{1'b0}};
                        btb_kind[g_way][g_set]   <= BPKIND_BRANCH;
                        btb_target[g_way][g_set] <= {`INST_ADDR_WIDTH{1'b0}};
                    end else if (update_valid_q &&
                                 (update_btb_idx == BTB_SET_IDX) &&
                                 (update_way == BTB_WAY_IDX)) begin
                        if (update_kind_q == BPKIND_INVALID) begin
                            btb_valid[g_way][g_set] <= 1'b0;
                        end else begin
                            btb_valid[g_way][g_set]  <= 1'b1;
                            btb_tag[g_way][g_set]    <= update_btb_tag;
                            btb_kind[g_way][g_set]   <= update_kind_q;
                            btb_target[g_way][g_set] <= update_target_q;
                        end
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // BTB LRU
    // ------------------------------------------------------------------------
    genvar g_lru;
    generate
        for (g_lru = 0; g_lru < `BTB_SETS; g_lru = g_lru + 1) begin : GEN_BTB_LRU
            localparam logic [`BTB_IDX_WIDTH-1:0] BTB_LRU_IDX = g_lru[`BTB_IDX_WIDTH-1:0];

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    btb_lru[g_lru] <= 1'b0;
                end else if (update_valid_q &&
                             (update_kind_q != BPKIND_INVALID) &&
                             (update_btb_idx == BTB_LRU_IDX)) begin
                    btb_lru[g_lru] <= ~update_way;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // GHR + 预折叠 GHR 寄存器
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ghr <= {`GHR_WIDTH{1'b0}};
        end else if (update_valid_q) begin
            ghr <= ghr_next;
        end
    end

    genvar g_ghr_fold;
    generate
        for (g_ghr_fold = 0; g_ghr_fold < `BHT_WAYS; g_ghr_fold = g_ghr_fold + 1) begin : GEN_GHR_FOLD_REG
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    ghr_idx_fold_way[g_ghr_fold] <= {`BHT_IDX_WIDTH{1'b0}};
                    ghr_tag_fold_way[g_ghr_fold] <= {`BHT_TAG_WIDTH{1'b0}};
                end else if (update_valid_q) begin
                    ghr_idx_fold_way[g_ghr_fold] <= ghr_idx_fold_next_way[g_ghr_fold];
                    ghr_tag_fold_way[g_ghr_fold] <= ghr_tag_fold_next_way[g_ghr_fold];
                end
            end
        end
    endgenerate

`ifndef DISABLE_BP_RAS
    // ------------------------------------------------------------------------
    // RAS stack
    // ------------------------------------------------------------------------
    genvar g_ras;
    generate
        for (g_ras = 0; g_ras < `RAS_DEPTH; g_ras = g_ras + 1) begin : GEN_RAS_STACK
            localparam logic [`RAS_PTR_WIDTH:0] RAS_IDX = g_ras[`RAS_PTR_WIDTH:0];

            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    ras_stack[g_ras] <= {`INST_ADDR_WIDTH{1'b0}};
                end else if (update_valid_q &&
                             (update_kind_q == BPKIND_CALL) &&
                             (ras_count < `RAS_DEPTH) &&
                             (ras_count == RAS_IDX)) begin
                    ras_stack[g_ras] <= update_pc_q + 32'd4;
                end
            end
        end
    endgenerate

    // ------------------------------------------------------------------------
    // RAS count
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ras_count <= {(`RAS_PTR_WIDTH+1){1'b0}};
        end else if (update_valid_q) begin
            if (update_kind_q == BPKIND_CALL) begin
                if (ras_count < `RAS_DEPTH) begin
                    ras_count <= ras_count + 1'b1;
                end
            end else if (update_kind_q == BPKIND_RET) begin
                if (ras_count != 0) begin
                    ras_count <= ras_count - 1'b1;
                end
            end
        end
    end
`endif

endmodule