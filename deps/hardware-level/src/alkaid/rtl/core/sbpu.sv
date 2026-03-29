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
module sbpu (
    input wire clk,
    input wire rst_n,

    input wire [`INST_ADDR_WIDTH-1:0] pc_i,          // 当前 PC
    input wire                        pc_valid_i,     // 当前PC是否有效

    output wire                        branch_taken_o,   // 预测是否跳
    output wire [`INST_ADDR_WIDTH-1:0] branch_addr_o,    // 预测目标
    output wire                        is_pred_branch_o, // 本条是否为预测分支
    output wire [`GHR_WIDTH-1:0]       pred_ghr_o,       // 预测时的GHR快照

    // -------- EXU -> predictor 回写接口 --------
    input wire                        update_valid_i,   // 需更新?
    input wire [`INST_ADDR_WIDTH-1:0] update_pc_i,      // 被更新 PC
    input wire [`INST_ADDR_WIDTH-1:0] update_target_i,  // 实际目标
    input wire [  `BP_KIND_WIDTH-1:0] update_kind_i,    // 实际类型
    input wire                        real_taken_i,     // 实际结果
    input wire [`GHR_WIDTH-1:0]       update_ghr_i      // 预测时GHR快照
);

    typedef enum logic [`BHT_CNT_WIDTH-1:0] {
        STRONG_NOT_TAKEN = 2'b00,
        WEAK_NOT_TAKEN   = 2'b01,
        WEAK_TAKEN       = 2'b10,
        STRONG_TAKEN     = 2'b11
    } bht_cnt_t;

    // BTB: 记录分支/跳转的历史目标，采用 2 路组相联降低冲突替换
    logic btb_valid [`BTB_WAYS][`BTB_SETS];
    logic [`BTB_TAG_WIDTH-1:0] btb_tag [`BTB_WAYS][`BTB_SETS];
    logic [  `BP_KIND_WIDTH-1:0] btb_kind [`BTB_WAYS][`BTB_SETS];
    logic [`INST_ADDR_WIDTH-1:0] btb_target [`BTB_WAYS][`BTB_SETS];
    logic                        btb_lru  [`BTB_SETS];

    // loop predictor: 只对回跳循环分支生效，用 trip_count + iter_count 预测最后一次不跳
    logic                        loop_valid [`BTB_WAYS][`BTB_SETS];
    logic [`INST_ADDR_WIDTH-1:0]  loop_target [`BTB_WAYS][`BTB_SETS];
    // trip_count: 该循环历史上“连续 taken 的总次数”，也就是本轮预计要跳几次
    logic [`LOOP_CNT_WIDTH-1:0]   loop_trip_count [`BTB_WAYS][`BTB_SETS];
    // iter_count: 当前这一轮已经观察到的 taken 次数，用来判断是否该在本次退出
    logic [`LOOP_CNT_WIDTH-1:0]   loop_iter_count [`BTB_WAYS][`BTB_SETS];
    // confidence: 只有当循环长度足够稳定后，loop predictor 才接管 BHT 结果
    logic [1:0]                  loop_confidence [`BTB_WAYS][`BTB_SETS];

    // TAGE: 多级历史表，用 tagged geometric history 提升条件分支方向预测准确率
    logic                         tage_valid [`TAGE_TABLES][`TAGE_TABLE_ENTRIES];
    logic [`TAGE_TAG_WIDTH-1:0]    tage_tag   [`TAGE_TABLES][`TAGE_TABLE_ENTRIES];
    logic [`TAGE_CTR_WIDTH-1:0]    tage_ctr   [`TAGE_TABLES][`TAGE_TABLE_ENTRIES];
    logic [`TAGE_USEFUL_WIDTH-1:0] tage_useful[`TAGE_TABLES][`TAGE_TABLE_ENTRIES];
    logic [`TAGE_IDX_WIDTH-1:0]    tage_ridx  [`TAGE_TABLES];
    logic [`TAGE_TAG_WIDTH-1:0]    tage_rtag  [`TAGE_TABLES];
    logic [`TAGE_IDX_WIDTH-1:0]    tage_uidx  [`TAGE_TABLES];
    logic [`TAGE_TAG_WIDTH-1:0]    tage_utag  [`TAGE_TABLES];

    logic                         tage_pred_taken;

    logic                         tage_update_hit;
    logic                         tage_update_taken;
    logic [$clog2(`TAGE_TABLES)-1:0] tage_update_table;
    logic [`TAGE_IDX_WIDTH-1:0]    tage_update_idx;
    logic                         tage_alloc_en;
    logic                         tage_alloc_found;
    logic [$clog2(`TAGE_TABLES)-1:0] tage_alloc_table;

    // BHT + GHR: 用全局历史对条件分支做方向预测
    logic [`BHT_CNT_WIDTH-1:0]    bht [`BHT_ENTRIES];
    logic [`GHR_WIDTH-1:0]        ghr;

    // RAS: 只服务于函数返回，CALL 入栈、RET 出栈，减少 return 目标误判
    logic [`INST_ADDR_WIDTH-1:0]  ras_stack [`RAS_DEPTH];
    logic [`RAS_PTR_WIDTH:0]      ras_count;

    logic [`BTB_IDX_WIDTH-1:0] btb_ridx;
    logic [`BTB_TAG_WIDTH-1:0] btb_rtag;
    logic                      btb_hit_way0;
    logic                      btb_hit_way1;
    logic                      btb_hit;
    logic                      btb_pred_way;
    logic [`BHT_IDX_WIDTH-1:0] pc_bht_idx;
    logic [`BHT_IDX_WIDTH-1:0] ghr_ext;
    logic [`BHT_IDX_WIDTH-1:0] bht_ridx;
    logic [`INST_ADDR_WIDTH-1:0] ras_top;
    logic [`RAS_PTR_WIDTH-1:0] ras_top_idx;

    logic predict_taken_r;
    logic [`INST_ADDR_WIDTH-1:0] predict_addr_r;

    logic [`BTB_IDX_WIDTH-1:0] update_btb_idx;
    logic [`BTB_TAG_WIDTH-1:0] update_btb_tag;
    logic                      update_hit_way0;
    logic                      update_hit_way1;
    logic                      update_way;
    logic [`BHT_IDX_WIDTH-1:0] update_pc_idx;
    logic [`BHT_IDX_WIDTH-1:0] update_bht_idx;

    logic [`BHT_CNT_WIDTH-1:0] bht_wval;
    logic [`GHR_WIDTH-1:0] ghr_next;

    function automatic logic [`BHT_CNT_WIDTH-1:0] bht_cnt_inc(
        input logic [`BHT_CNT_WIDTH-1:0] value
    );
        if (value == STRONG_TAKEN) begin
            bht_cnt_inc = value;
        end else begin
            bht_cnt_inc = value + 1'b1;
        end
    endfunction

    function automatic logic [`BHT_CNT_WIDTH-1:0] bht_cnt_dec(
        input logic [`BHT_CNT_WIDTH-1:0] value
    );
        if (value == STRONG_NOT_TAKEN) begin
            bht_cnt_dec = value;
        end else begin
            bht_cnt_dec = value - 1'b1;
        end
    endfunction

    function automatic logic [`LOOP_CNT_WIDTH-1:0] loop_cnt_inc(
        input logic [`LOOP_CNT_WIDTH-1:0] value
    );
        if (value == {`LOOP_CNT_WIDTH{1'b1}}) begin
            loop_cnt_inc = value;
        end else begin
            loop_cnt_inc = value + 1'b1;
        end
    endfunction

    function automatic logic [1:0] loop_conf_inc(input logic [1:0] value);
        if (value == 2'b11) begin
            loop_conf_inc = value;
        end else begin
            loop_conf_inc = value + 1'b1;
        end
    endfunction

    function automatic integer tage_hist_len(input integer table_idx);
        case (table_idx)
            0: tage_hist_len = `TAGE_HIST0;
            1: tage_hist_len = `TAGE_HIST1;
            2: tage_hist_len = `TAGE_HIST2;
            default: tage_hist_len = `TAGE_HIST3;
        endcase
    endfunction

    function automatic logic [`TAGE_IDX_WIDTH-1:0] tage_fold_idx(
        input logic [`GHR_WIDTH-1:0] history,
        input integer table_idx
    );
        logic [`TAGE_IDX_WIDTH-1:0] folded;
        integer k;
        integer hist_len;
        begin
            hist_len = tage_hist_len(table_idx);
            folded = '0;
            for (k = 0; k < hist_len; k = k + 1) begin
                folded[k % `TAGE_IDX_WIDTH] ^= history[k];
            end
            tage_fold_idx = folded;
        end
    endfunction

    function automatic logic [`TAGE_TAG_WIDTH-1:0] tage_fold_tag(
        input logic [`GHR_WIDTH-1:0] history,
        input integer table_idx
    );
        logic [`TAGE_TAG_WIDTH-1:0] folded;
        integer k;
        integer hist_len;
        begin
            hist_len = tage_hist_len(table_idx);
            folded = '0;
            for (k = 0; k < hist_len; k = k + 1) begin
                folded[k % `TAGE_TAG_WIDTH] ^= history[k];
            end
            tage_fold_tag = folded;
        end
    endfunction

    function automatic logic [`TAGE_IDX_WIDTH-1:0] tage_index(
        input logic [`TAGE_IDX_WIDTH-1:0] pc_idx,
        input logic [`GHR_WIDTH-1:0] history,
        input integer table_idx
    );
        begin
            tage_index = pc_idx ^ tage_fold_idx(history, table_idx);
        end
    endfunction

    function automatic logic [`TAGE_TAG_WIDTH-1:0] tage_tag_calc(
        input logic [`TAGE_TAG_WIDTH-1:0] pc_tag,
        input logic [`GHR_WIDTH-1:0] history,
        input integer table_idx
    );
        begin
            tage_tag_calc = pc_tag ^ tage_fold_tag(history, table_idx);
        end
    endfunction

    // 用 PC 低位索引 BTB；tag 用高位区分同组内不同地址
    assign btb_ridx      = pc_i[`BTB_IDX_WIDTH+1:2];
    assign btb_rtag      = pc_i[`INST_ADDR_WIDTH-1:(`BTB_IDX_WIDTH+2)];
    assign btb_hit_way0  = btb_valid[0][btb_ridx] && (btb_tag[0][btb_ridx] == btb_rtag);
    assign btb_hit_way1  = btb_valid[1][btb_ridx] && (btb_tag[1][btb_ridx] == btb_rtag);
    assign btb_hit       = btb_hit_way0 || btb_hit_way1;
    assign btb_pred_way  = btb_hit_way0 ? 1'b0 : 1'b1;

    // BHT 采用 PC XOR GHR 的经典索引方式，降低同向分支的别名冲突
    assign pc_bht_idx = pc_i[`BHT_IDX_WIDTH+1:2];
    assign ghr_ext    = ghr[`BHT_IDX_WIDTH-1:0];
    assign bht_ridx   = pc_bht_idx ^ ghr_ext;

    genvar tage_t;
    generate
        for (tage_t = 0; tage_t < `TAGE_TABLES; tage_t = tage_t + 1) begin : g_tage_lookup
            assign tage_ridx[tage_t] = tage_index(pc_i[`TAGE_IDX_WIDTH+1:2], ghr, tage_t);
            assign tage_rtag[tage_t] = tage_tag_calc(pc_i[`INST_ADDR_WIDTH-1 -: `TAGE_TAG_WIDTH],
                                                     ghr,
                                                     tage_t);
            assign tage_uidx[tage_t] = tage_index(update_pc_i[`TAGE_IDX_WIDTH+1:2],
                                                  update_ghr_i,
                                                  tage_t);
            assign tage_utag[tage_t] = tage_tag_calc(update_pc_i[`INST_ADDR_WIDTH-1 -: `TAGE_TAG_WIDTH],
                                                     update_ghr_i,
                                                     tage_t);
        end
    endgenerate

    // 默认返回地址是顺序执行 PC+4；只有预测为 RET 时才改用 RAS 顶部值
    assign ras_top_idx = ras_count[`RAS_PTR_WIDTH-1:0] - 1'b1;
    assign ras_top     = (ras_count == 0)
        ? (pc_i + 32'd4)
        : ras_stack[ras_top_idx];

    always_comb begin
        integer tage_search_idx;

        predict_taken_r = 1'b0;
        predict_addr_r  = pc_i + 32'd4;
        tage_pred_taken = bht[bht_ridx][`BHT_CNT_WIDTH-1];
        for (tage_search_idx = 0; tage_search_idx < `TAGE_TABLES;
             tage_search_idx = tage_search_idx + 1) begin
            if (tage_valid[tage_search_idx][tage_ridx[tage_search_idx]] &&
                (tage_tag[tage_search_idx][tage_ridx[tage_search_idx]] ==
                 tage_rtag[tage_search_idx])) begin
                tage_pred_taken  =
                    tage_ctr[tage_search_idx][tage_ridx[tage_search_idx]][`TAGE_CTR_WIDTH-1];
            end
        end

        if (btb_hit) begin
            case (btb_kind[btb_pred_way][btb_ridx])
                BPKIND_BRANCH: begin
                    // 条件分支先看 TAGE；如果 loop predictor 已经收敛，则由 loop 结果覆盖 TAGE
                    predict_taken_r = tage_pred_taken;
                    if (btb_valid[btb_pred_way][btb_ridx] &&
                        loop_valid[btb_pred_way][btb_ridx] &&
                        (loop_confidence[btb_pred_way][btb_ridx] >= 2'd2) &&
                        (loop_trip_count[btb_pred_way][btb_ridx] != {`LOOP_CNT_WIDTH{1'b0}})) begin
                        // 当已学到稳定循环时，当前迭代次数达到 trip_count 就预测退出，否则继续跳回
                        predict_taken_r = (loop_iter_count[btb_pred_way][btb_ridx] + 1'b1) <
                                          loop_trip_count[btb_pred_way][btb_ridx];
                    end
                    if (predict_taken_r) begin
                        predict_addr_r = btb_target[btb_pred_way][btb_ridx];
                    end
                end
                BPKIND_JAL,
                BPKIND_CALL,
                BPKIND_INDIRECT: begin
                    // JAL/CALL/INDIRECT 都是“直接给出目标”的跳转，目标直接取 BTB
                    predict_taken_r = 1'b1;
                    predict_addr_r  = btb_target[btb_pred_way][btb_ridx];
                end
                BPKIND_RET: begin
                    // RET 不靠 BTB 目标，而是优先使用 RAS 顶部的返回地址
                    predict_taken_r = 1'b1;
                    predict_addr_r  = ras_top;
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

    assign update_btb_idx = update_pc_i[`BTB_IDX_WIDTH+1:2];
    assign update_btb_tag = update_pc_i[`INST_ADDR_WIDTH-1:(`BTB_IDX_WIDTH+2)];
    assign update_pc_idx  = update_pc_i[`BHT_IDX_WIDTH+1:2];
    // 回写阶段必须使用“预测时快照 GHR”，否则在流水线并发下 BHT 索引会漂移
    assign update_bht_idx = update_pc_idx ^ update_ghr_i[`BHT_IDX_WIDTH-1:0];
    assign update_hit_way0 = btb_valid[0][update_btb_idx] &&
                             (btb_tag[0][update_btb_idx] == update_btb_tag);
    assign update_hit_way1 = btb_valid[1][update_btb_idx] &&
                             (btb_tag[1][update_btb_idx] == update_btb_tag);
    assign update_way     = update_hit_way0 ? 1'b0 :
                            update_hit_way1 ? 1'b1 :
                            btb_lru[update_btb_idx];

    always_comb begin
        integer tage_update_search_idx;
        integer tage_alloc_search_idx;
        logic [2:0] tage_min_table;

        bht_wval = bht[update_bht_idx];
        ghr_next  = ghr;
        tage_update_hit = 1'b0;
        tage_update_taken = bht[update_bht_idx][`BHT_CNT_WIDTH-1];
        tage_update_table = '0;
        tage_update_idx = '0;
        tage_alloc_en = 1'b0;
        tage_alloc_found = 1'b0;
        tage_alloc_table = '0;
        tage_min_table = 3'd0;

        if (update_valid_i && (update_kind_i != BPKIND_INVALID)) begin
            ghr_next = {ghr[`GHR_WIDTH-2:0], real_taken_i};

            if (update_kind_i == BPKIND_BRANCH) begin
                for (tage_update_search_idx = 0; tage_update_search_idx < `TAGE_TABLES;
                     tage_update_search_idx = tage_update_search_idx + 1) begin
                    if (tage_valid[tage_update_search_idx][tage_uidx[tage_update_search_idx]] &&
                        (tage_tag[tage_update_search_idx][tage_uidx[tage_update_search_idx]] ==
                         tage_utag[tage_update_search_idx])) begin
                        tage_update_hit    = 1'b1;
                        tage_update_taken  =
                            tage_ctr[tage_update_search_idx][tage_uidx[tage_update_search_idx]]
                                [`TAGE_CTR_WIDTH-1];
                        tage_update_table  = tage_update_search_idx[$clog2(`TAGE_TABLES)-1:0];
                        tage_update_idx    = tage_uidx[tage_update_search_idx];
                    end
                end

                tage_alloc_en = (tage_update_hit && (tage_update_taken != real_taken_i)) ||
                                (!tage_update_hit &&
                                 (bht[update_bht_idx][`BHT_CNT_WIDTH-1] != real_taken_i));

                if (tage_alloc_en) begin
                    tage_min_table = tage_update_hit ?
                                     ({1'b0, tage_update_table} + 3'd1) :
                                     3'd0;
                    for (tage_alloc_search_idx = `TAGE_TABLES - 1;
                         tage_alloc_search_idx >= 0;
                         tage_alloc_search_idx = tage_alloc_search_idx - 1) begin
                        if (!tage_alloc_found && (tage_alloc_search_idx >= tage_min_table) &&
                            (!tage_valid[tage_alloc_search_idx][tage_uidx[tage_alloc_search_idx]] ||
                             (tage_useful[tage_alloc_search_idx][tage_uidx[tage_alloc_search_idx]]
                              == {`TAGE_USEFUL_WIDTH{1'b0}}))) begin
                            tage_alloc_found = 1'b1;
                            tage_alloc_table  = tage_alloc_search_idx[$clog2(`TAGE_TABLES)-1:0];
                        end
                    end
                end

                // 只有条件分支才更新 BHT 计数器；跳转类只更新 BTB/RAS/loop 元数据
                if (real_taken_i) begin
                    bht_wval = bht_cnt_inc(bht[update_bht_idx]);
                end else begin
                    bht_wval = bht_cnt_dec(bht[update_bht_idx]);
                end
            end
        end
    end

    integer i;
    integer j;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < `BHT_ENTRIES; i = i + 1) begin
                bht[i] <= WEAK_NOT_TAKEN;
            end
            for (i = 0; i < `TAGE_TABLES; i = i + 1) begin
                for (j = 0; j < `TAGE_TABLE_ENTRIES; j = j + 1) begin
                    tage_valid[i][j]  <= 1'b0;
                    tage_tag[i][j]    <= {`TAGE_TAG_WIDTH{1'b0}};
                    tage_ctr[i][j]    <= WEAK_NOT_TAKEN;
                    tage_useful[i][j] <= {`TAGE_USEFUL_WIDTH{1'b0}};
                end
            end
            for (i = 0; i < `BTB_SETS; i = i + 1) begin
                btb_lru[i] <= 1'b0;
                for (j = 0; j < `BTB_WAYS; j = j + 1) begin
                    btb_valid[j][i]      <= 1'b0;
                    btb_tag[j][i]        <= {`BTB_TAG_WIDTH{1'b0}};
                    btb_kind[j][i]       <= BPKIND_BRANCH;
                    btb_target[j][i]     <= {`INST_ADDR_WIDTH{1'b0}};
                    loop_valid[j][i]     <= 1'b0;
                    loop_target[j][i]    <= {`INST_ADDR_WIDTH{1'b0}};
                    loop_trip_count[j][i]<= {`LOOP_CNT_WIDTH{1'b0}};
                    loop_iter_count[j][i]<= {`LOOP_CNT_WIDTH{1'b0}};
                    loop_confidence[j][i]<= 2'b00;
                end
            end
            for (i = 0; i < `RAS_DEPTH; i = i + 1) begin
                ras_stack[i] <= {`INST_ADDR_WIDTH{1'b0}};
            end
            ghr       <= {`GHR_WIDTH{1'b0}};
            ras_count <= {(`RAS_PTR_WIDTH+1){1'b0}};
        end else if (update_valid_i) begin
            if (update_kind_i == BPKIND_INVALID) begin
                btb_valid[update_way][update_btb_idx]   <= 1'b0;
                loop_valid[update_way][update_btb_idx]  <= 1'b0;
                loop_target[update_way][update_btb_idx] <= {`INST_ADDR_WIDTH{1'b0}};
                loop_trip_count[update_way][update_btb_idx] <= {`LOOP_CNT_WIDTH{1'b0}};
                loop_iter_count[update_way][update_btb_idx] <= {`LOOP_CNT_WIDTH{1'b0}};
                loop_confidence[update_way][update_btb_idx] <= 2'b00;
            end else begin
                btb_valid[update_way][update_btb_idx]  <= 1'b1;
                btb_tag[update_way][update_btb_idx]    <= update_btb_tag;
                btb_kind[update_way][update_btb_idx]   <= update_kind_i;
                btb_target[update_way][update_btb_idx] <= update_target_i;
                btb_lru[update_btb_idx]                <= ~update_way;

                if (update_kind_i == BPKIND_BRANCH) begin
                    // loop predictor 只记录“后跳”分支，因为前向分支不形成稳定循环
                    bht[update_bht_idx] <= bht_wval;

                    if (tage_update_hit) begin
                        tage_ctr[tage_update_table][tage_update_idx] <=
                            real_taken_i ?
                                bht_cnt_inc(tage_ctr[tage_update_table][tage_update_idx]) :
                                bht_cnt_dec(tage_ctr[tage_update_table][tage_update_idx]);
                        if (tage_update_taken == real_taken_i) begin
                            tage_useful[tage_update_table][tage_update_idx] <=
                                bht_cnt_inc(tage_useful[tage_update_table][tage_update_idx]);
                        end else begin
                            tage_useful[tage_update_table][tage_update_idx] <=
                                bht_cnt_dec(tage_useful[tage_update_table][tage_update_idx]);
                        end
                    end

                    if (tage_alloc_en && tage_alloc_found) begin
                        tage_valid[tage_alloc_table][tage_uidx[tage_alloc_table]]  <= 1'b1;
                        tage_tag[tage_alloc_table][tage_uidx[tage_alloc_table]]    <=
                            tage_utag[tage_alloc_table];
                        tage_ctr[tage_alloc_table][tage_uidx[tage_alloc_table]]    <=
                            real_taken_i ? WEAK_TAKEN : WEAK_NOT_TAKEN;
                        tage_useful[tage_alloc_table][tage_uidx[tage_alloc_table]] <=
                            {`TAGE_USEFUL_WIDTH{1'b0}};
                    end

                    if (update_target_i < update_pc_i) begin
                        if (!loop_valid[update_way][update_btb_idx] ||
                            (loop_target[update_way][update_btb_idx] != update_target_i)) begin
                            // 第一次看到这个回跳边，先建立循环项；trip_count 先空着，等完整跑一轮再学习
                            loop_valid[update_way][update_btb_idx]  <= 1'b1;
                            loop_target[update_way][update_btb_idx] <= update_target_i;
                            loop_trip_count[update_way][update_btb_idx] <=
                                {`LOOP_CNT_WIDTH{1'b0}};
                            loop_iter_count[update_way][update_btb_idx] <=
                                {{(`LOOP_CNT_WIDTH-1){1'b0}}, 1'b1};
                            loop_confidence[update_way][update_btb_idx] <= 2'b00;
                        end else if (real_taken_i) begin
                            // 循环体内每次跳回都累加迭代次数
                            loop_iter_count[update_way][update_btb_idx] <=
                                loop_cnt_inc(loop_iter_count[update_way][update_btb_idx]);
                        end else begin
                            // 遇到最终不跳时，更新本轮 trip_count，并根据稳定度提升 confidence
                            if (loop_trip_count[update_way][update_btb_idx] ==
                                {`LOOP_CNT_WIDTH{1'b0}}) begin
                                // 第一次收集到完整循环长度，用当前迭代次数 + 1 作为 trip_count
                                loop_trip_count[update_way][update_btb_idx] <=
                                    loop_iter_count[update_way][update_btb_idx] + 1'b1;
                                loop_confidence[update_way][update_btb_idx] <= 2'b01;
                            end else if (loop_trip_count[update_way][update_btb_idx] ==
                                         (loop_iter_count[update_way][update_btb_idx] + 1'b1)) begin
                                // 多次观测到相同循环长度，说明这个 loop 已经比较稳定，逐步提高置信度
                                loop_confidence[update_way][update_btb_idx] <=
                                    loop_conf_inc(loop_confidence[update_way][update_btb_idx]);
                            end else begin
                                // 观察到新的循环长度，说明模式变化，重新学习 trip_count 并降低置信度
                                loop_trip_count[update_way][update_btb_idx] <=
                                    loop_iter_count[update_way][update_btb_idx] + 1'b1;
                                loop_confidence[update_way][update_btb_idx] <= 2'b00;
                            end
                            loop_iter_count[update_way][update_btb_idx] <= {`LOOP_CNT_WIDTH{1'b0}};
                        end
                    end else begin
                        loop_valid[update_way][update_btb_idx]      <= 1'b0;
                        loop_target[update_way][update_btb_idx]     <= {`INST_ADDR_WIDTH{1'b0}};
                        loop_trip_count[update_way][update_btb_idx] <= {`LOOP_CNT_WIDTH{1'b0}};
                        loop_iter_count[update_way][update_btb_idx] <= {`LOOP_CNT_WIDTH{1'b0}};
                        loop_confidence[update_way][update_btb_idx] <= 2'b00;
                    end
                end else begin
                    loop_valid[update_way][update_btb_idx]      <= 1'b0;
                    loop_target[update_way][update_btb_idx]     <= {`INST_ADDR_WIDTH{1'b0}};
                    loop_trip_count[update_way][update_btb_idx] <= {`LOOP_CNT_WIDTH{1'b0}};
                    loop_iter_count[update_way][update_btb_idx] <= {`LOOP_CNT_WIDTH{1'b0}};
                    loop_confidence[update_way][update_btb_idx] <= 2'b00;
                end

                ghr <= ghr_next;

                if (update_kind_i == BPKIND_CALL) begin
                    // CALL 入栈：记录下一条顺序地址，RET 预测时从这里取返回目标
                    if (ras_count < `RAS_DEPTH) begin
                        ras_stack[ras_count[`RAS_PTR_WIDTH-1:0]] <= update_pc_i + 32'd4;
                        ras_count <= ras_count + 1'b1;
                    end
                end else if (update_kind_i == BPKIND_RET) begin
                    // RET 出栈：返回地址已被消费，计数减一即可
                    if (ras_count != 0) begin
                        ras_count <= ras_count - 1'b1;
                    end
                end
            end
        end
    end

endmodule
