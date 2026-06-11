/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_rob (
    input wire clk,
    input wire rst_n,
    input wire flush_i,
    input wire alloc_accept_i,

    input wire alloc_valid0_i,
    input wire [`INST_ADDR_WIDTH-1:0] alloc_pc0_i,
    input wire alloc_we0_i,
    input wire [`REG_ADDR_WIDTH-1:0] alloc_arch0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] alloc_phys0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] alloc_stale0_i,
    input wire alloc_serial0_i,
    input wire alloc_store0_i,
    input wire alloc_branch0_i,
    input wire alloc_cond_branch0_i,
    input wire [`INST_ADDR_WIDTH-1:0] alloc_next_pc0_i,

    input wire alloc_valid1_i,
    input wire [`INST_ADDR_WIDTH-1:0] alloc_pc1_i,
    input wire alloc_we1_i,
    input wire [`REG_ADDR_WIDTH-1:0] alloc_arch1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] alloc_phys1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] alloc_stale1_i,
    input wire alloc_serial1_i,
    input wire alloc_store1_i,
    input wire alloc_branch1_i,
    input wire alloc_cond_branch1_i,
    input wire [`INST_ADDR_WIDTH-1:0] alloc_next_pc1_i,

    output reg alloc_ready_o,
    output reg [`OOO_ROB_TAG_WIDTH-1:0] alloc_tag0_o,
    output reg [`OOO_ROB_TAG_WIDTH-1:0] alloc_tag1_o,

    input wire complete_valid0_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] complete_tag0_i,
    input wire [`REG_DATA_WIDTH-1:0] complete_data0_i,
    input wire complete_valid1_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] complete_tag1_i,
    input wire [`REG_DATA_WIDTH-1:0] complete_data1_i,

    input wire store_commit_done_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] store_commit_tag_i,
    output wire store_head_valid_o,
    output wire [`OOO_ROB_TAG_WIDTH-1:0] store_head_tag_o,
    output wire store_pending_o,

    output reg retire_valid0_o,
    output reg [`INST_ADDR_WIDTH-1:0] retire_pc0_o,
    output reg retire_we0_o,
    output reg [`REG_ADDR_WIDTH-1:0] retire_arch0_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] retire_phys0_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] retire_stale0_o,
    output reg [`REG_DATA_WIDTH-1:0] retire_data0_o,
    output reg retire_serial0_o,
    output reg retire_branch0_o,
    output reg retire_cond_branch0_o,
    output reg retire_mispredict0_o,
    output reg [`INST_ADDR_WIDTH-1:0] retire_next_pc0_o,

    output reg retire_valid1_o,
    output reg [`INST_ADDR_WIDTH-1:0] retire_pc1_o,
    output reg retire_we1_o,
    output reg [`REG_ADDR_WIDTH-1:0] retire_arch1_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] retire_phys1_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] retire_stale1_o,
    output reg [`REG_DATA_WIDTH-1:0] retire_data1_o,
    output reg retire_serial1_o,
    output reg retire_branch1_o,
    output reg retire_cond_branch1_o,
    output reg retire_mispredict1_o,
    output reg [`INST_ADDR_WIDTH-1:0] retire_next_pc1_o,

    output wire empty_o,
    output wire [`OOO_ROB_INDEX_WIDTH:0] entry_count_o
);

    reg [`OOO_ROB_ENTRIES-1:0] valid;
    reg [`OOO_ROB_ENTRIES-1:0] done;
    reg [`OOO_ROB_TAG_WIDTH-1:0] stored_tag [0:`OOO_ROB_ENTRIES-1];
    reg [`INST_ADDR_WIDTH-1:0] pc [0:`OOO_ROB_ENTRIES-1];
    reg [`REG_ADDR_WIDTH-1:0] arch_dst [0:`OOO_ROB_ENTRIES-1];
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] phys_dst [0:`OOO_ROB_ENTRIES-1];
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] stale_dst [0:`OOO_ROB_ENTRIES-1];
    reg [`REG_DATA_WIDTH-1:0] result [0:`OOO_ROB_ENTRIES-1];
    reg [`INST_ADDR_WIDTH-1:0] next_pc [0:`OOO_ROB_ENTRIES-1];
    reg [`OOO_ROB_ENTRIES-1:0] writes_reg;
    reg [`OOO_ROB_ENTRIES-1:0] serial;
    reg [`OOO_ROB_ENTRIES-1:0] store;
    reg [`OOO_ROB_ENTRIES-1:0] branch;
    reg [`OOO_ROB_ENTRIES-1:0] cond_branch;

    reg [`OOO_ROB_TAG_WIDTH-1:0] head_ptr;
    reg [`OOO_ROB_TAG_WIDTH-1:0] tail_ptr;
    reg [`OOO_ROB_INDEX_WIDTH:0] count;

    reg [1:0] alloc_count;
    reg [1:0] retire_count;
    wire [`OOO_ROB_INDEX_WIDTH-1:0] head_index;
    wire [`OOO_ROB_INDEX_WIDTH-1:0] next_head_index;
    wire [`OOO_ROB_INDEX_WIDTH-1:0] alloc_index0;
    wire [`OOO_ROB_INDEX_WIDTH-1:0] alloc_index1;
    reg [`OOO_ROB_INDEX_WIDTH:0] available_count;
    reg retire_candidate1;
    reg head_mispredict;
    reg next_mispredict;
    reg head_complete0;
    reg head_complete1;
    reg next_complete0;
    reg next_complete1;
    reg head_done_now;
    reg next_done_now;
    reg head_store_commit_done;
    reg [`REG_DATA_WIDTH-1:0] head_result_now;
    reg [`REG_DATA_WIDTH-1:0] next_result_now;
    wire alloc_fire = alloc_ready_o && alloc_accept_i;
    integer i;

    assign empty_o = (count == 0);
    assign entry_count_o = count;
    assign store_head_valid_o = (count != 0) && valid[head_index] &&
                                store[head_index] && head_done_now;
    assign store_head_tag_o = stored_tag[head_index];
    assign store_pending_o = |(valid & store);
    assign head_index = head_ptr[`OOO_ROB_INDEX_WIDTH-1:0];
    assign next_head_index = head_ptr[`OOO_ROB_INDEX_WIDTH-1:0] +
                             {{(`OOO_ROB_INDEX_WIDTH-1){1'b0}}, 1'b1};
    assign alloc_index0 = tail_ptr[`OOO_ROB_INDEX_WIDTH-1:0];
    assign alloc_index1 = tail_ptr[`OOO_ROB_INDEX_WIDTH-1:0] +
                          {{(`OOO_ROB_INDEX_WIDTH-1){1'b0}},
                           alloc_valid0_i};

    always @(*) begin
        head_complete0 = complete_valid0_i && valid[head_index] &&
                         (stored_tag[head_index] == complete_tag0_i);
        head_complete1 = complete_valid1_i && valid[head_index] &&
                         (stored_tag[head_index] == complete_tag1_i);
        next_complete0 = complete_valid0_i && valid[next_head_index] &&
                         (stored_tag[next_head_index] == complete_tag0_i);
        next_complete1 = complete_valid1_i && valid[next_head_index] &&
                         (stored_tag[next_head_index] == complete_tag1_i);
        head_done_now = done[head_index] || head_complete0 || head_complete1;
        next_done_now = done[next_head_index] || next_complete0 ||
                        next_complete1;
        head_store_commit_done = store_commit_done_i &&
                                 valid[head_index] &&
                                 (stored_tag[head_index] ==
                                  store_commit_tag_i);
        head_result_now = head_complete1 ? complete_data1_i :
                          head_complete0 ? complete_data0_i :
                          result[head_index];
        next_result_now = next_complete1 ? complete_data1_i :
                          next_complete0 ? complete_data0_i :
                          result[next_head_index];

        retire_valid0_o = (count != 0) && valid[head_index] && head_done_now &&
                          (!store[head_index] || head_store_commit_done);
        retire_candidate1 = retire_valid0_o && (count > 1) &&
                            valid[next_head_index] && next_done_now &&
                            !store[next_head_index];
        head_mispredict = retire_valid0_o && cond_branch[head_index] &&
                          (head_result_now != next_pc[head_index]);
        next_mispredict = retire_candidate1 && cond_branch[next_head_index] &&
                          (next_result_now != next_pc[next_head_index]);
        retire_valid1_o = retire_candidate1 && !head_mispredict &&
                          !next_mispredict;
        retire_count = (retire_valid0_o ? 1 : 0) + (retire_valid1_o ? 1 : 0);

        retire_pc0_o = retire_valid0_o ? pc[head_index] : 0;
        retire_we0_o = retire_valid0_o ? writes_reg[head_index] : 0;
        retire_arch0_o = retire_valid0_o ? arch_dst[head_index] : 0;
        retire_phys0_o = retire_valid0_o ? phys_dst[head_index] : 0;
        retire_stale0_o = retire_valid0_o ? stale_dst[head_index] : 0;
        retire_data0_o = retire_valid0_o ? head_result_now : 0;
        retire_serial0_o = retire_valid0_o ? serial[head_index] : 0;
        retire_branch0_o = retire_valid0_o ? branch[head_index] : 0;
        retire_cond_branch0_o = retire_valid0_o ? cond_branch[head_index] : 0;
        retire_mispredict0_o = head_mispredict;
        retire_next_pc0_o = retire_valid0_o ?
            (cond_branch[head_index] ? head_result_now :
             next_pc[head_index]) : 0;

        retire_pc1_o = retire_valid1_o ? pc[next_head_index] : 0;
        retire_we1_o = retire_valid1_o ? writes_reg[next_head_index] : 0;
        retire_arch1_o = retire_valid1_o ? arch_dst[next_head_index] : 0;
        retire_phys1_o = retire_valid1_o ? phys_dst[next_head_index] : 0;
        retire_stale1_o = retire_valid1_o ? stale_dst[next_head_index] : 0;
        retire_data1_o = retire_valid1_o ? next_result_now : 0;
        retire_serial1_o = retire_valid1_o ? serial[next_head_index] : 0;
        retire_branch1_o = retire_valid1_o ? branch[next_head_index] : 0;
        retire_cond_branch1_o = retire_valid1_o ?
                                cond_branch[next_head_index] : 0;
        retire_mispredict1_o = 1'b0;
        retire_next_pc1_o = retire_valid1_o ?
            (cond_branch[next_head_index] ? next_result_now :
             next_pc[next_head_index]) : 0;
    end

    always @(*) begin
        alloc_count = (alloc_valid0_i ? 1 : 0) + (alloc_valid1_i ? 1 : 0);
        available_count = `OOO_ROB_ENTRIES - count +
                          {{(`OOO_ROB_INDEX_WIDTH-1){1'b0}}, retire_count};
        alloc_ready_o = !flush_i &&
                        (available_count >=
                         {{(`OOO_ROB_INDEX_WIDTH-1){1'b0}}, alloc_count});
        alloc_tag0_o = tail_ptr;
        alloc_tag1_o = tail_ptr +
                       {{(`OOO_ROB_TAG_WIDTH-1){1'b0}}, alloc_valid0_i};
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid <= {`OOO_ROB_ENTRIES{1'b0}};
            done <= {`OOO_ROB_ENTRIES{1'b0}};
            writes_reg <= {`OOO_ROB_ENTRIES{1'b0}};
            serial <= {`OOO_ROB_ENTRIES{1'b0}};
            store <= {`OOO_ROB_ENTRIES{1'b0}};
            branch <= {`OOO_ROB_ENTRIES{1'b0}};
            cond_branch <= {`OOO_ROB_ENTRIES{1'b0}};
            head_ptr <= 0;
            tail_ptr <= 0;
            count <= 0;
            for (i = 0; i < `OOO_ROB_ENTRIES; i = i + 1) begin
                stored_tag[i] <= 0;
                pc[i] <= 0;
                arch_dst[i] <= 0;
                phys_dst[i] <= 0;
                stale_dst[i] <= 0;
                result[i] <= 0;
                next_pc[i] <= 0;
            end
        end else if (flush_i) begin
            valid <= {`OOO_ROB_ENTRIES{1'b0}};
            done <= {`OOO_ROB_ENTRIES{1'b0}};
            store <= {`OOO_ROB_ENTRIES{1'b0}};
            head_ptr <= 0;
            tail_ptr <= 0;
            count <= 0;
        end else begin
            if (complete_valid0_i &&
                valid[complete_tag0_i[`OOO_ROB_INDEX_WIDTH-1:0]] &&
                (stored_tag[complete_tag0_i[`OOO_ROB_INDEX_WIDTH-1:0]] ==
                 complete_tag0_i)) begin
                done[complete_tag0_i[`OOO_ROB_INDEX_WIDTH-1:0]] <= 1'b1;
                result[complete_tag0_i[`OOO_ROB_INDEX_WIDTH-1:0]] <=
                    complete_data0_i;
            end
            if (complete_valid1_i &&
                valid[complete_tag1_i[`OOO_ROB_INDEX_WIDTH-1:0]] &&
                (stored_tag[complete_tag1_i[`OOO_ROB_INDEX_WIDTH-1:0]] ==
                 complete_tag1_i)) begin
                done[complete_tag1_i[`OOO_ROB_INDEX_WIDTH-1:0]] <= 1'b1;
                result[complete_tag1_i[`OOO_ROB_INDEX_WIDTH-1:0]] <=
                    complete_data1_i;
            end

            if (retire_valid0_o) begin
                valid[head_index] <= 1'b0;
                done[head_index] <= 1'b0;
            end
            if (retire_valid1_o) begin
                valid[next_head_index] <= 1'b0;
                done[next_head_index] <= 1'b0;
            end

            if (alloc_fire) begin
                if (alloc_valid0_i) begin
                    valid[alloc_index0] <= 1'b1;
                    done[alloc_index0] <= 1'b0;
                    stored_tag[alloc_index0] <= alloc_tag0_o;
                    pc[alloc_index0] <= alloc_pc0_i;
                    writes_reg[alloc_index0] <= alloc_we0_i;
                    arch_dst[alloc_index0] <= alloc_arch0_i;
                    phys_dst[alloc_index0] <= alloc_phys0_i;
                    stale_dst[alloc_index0] <= alloc_stale0_i;
                    result[alloc_index0] <= 0;
                    serial[alloc_index0] <= alloc_serial0_i;
                    store[alloc_index0] <= alloc_store0_i;
                    branch[alloc_index0] <= alloc_branch0_i;
                    cond_branch[alloc_index0] <= alloc_cond_branch0_i;
                    next_pc[alloc_index0] <= alloc_next_pc0_i;
                end
                if (alloc_valid1_i) begin
                    valid[alloc_index1] <= 1'b1;
                    done[alloc_index1] <= 1'b0;
                    stored_tag[alloc_index1] <= alloc_tag1_o;
                    pc[alloc_index1] <= alloc_pc1_i;
                    writes_reg[alloc_index1] <= alloc_we1_i;
                    arch_dst[alloc_index1] <= alloc_arch1_i;
                    phys_dst[alloc_index1] <= alloc_phys1_i;
                    stale_dst[alloc_index1] <= alloc_stale1_i;
                    result[alloc_index1] <= 0;
                    serial[alloc_index1] <= alloc_serial1_i;
                    store[alloc_index1] <= alloc_store1_i;
                    branch[alloc_index1] <= alloc_branch1_i;
                    cond_branch[alloc_index1] <= alloc_cond_branch1_i;
                    next_pc[alloc_index1] <= alloc_next_pc1_i;
                end
            end

            head_ptr <= head_ptr +
                        {{(`OOO_ROB_TAG_WIDTH-2){1'b0}}, retire_count};
            if (alloc_fire) begin
                tail_ptr <= tail_ptr +
                            {{(`OOO_ROB_TAG_WIDTH-2){1'b0}}, alloc_count};
            end
            count <= count +
                     {{(`OOO_ROB_INDEX_WIDTH-1){1'b0}},
                      (alloc_fire ? alloc_count : 2'b00)} -
                     {{(`OOO_ROB_INDEX_WIDTH-1){1'b0}}, retire_count};
        end
    end

endmodule
