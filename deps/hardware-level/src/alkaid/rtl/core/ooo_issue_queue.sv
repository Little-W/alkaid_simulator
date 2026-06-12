/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_issue_queue #(
    parameter PAYLOAD_WIDTH = 128
) (
    input wire clk,
    input wire rst_n,
    input wire flush_i,
    input wire dispatch_accept_i,
    input wire dispatch_bypass0_i,
    input wire dispatch_bypass1_i,

    input wire dispatch_valid0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dispatch_src1_0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dispatch_src2_0_i,
    input wire dispatch_src1_ready0_i,
    input wire dispatch_src2_ready0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dispatch_dst0_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] dispatch_rob_tag0_i,
    input wire [`OOO_FU_MASK_WIDTH-1:0] dispatch_fu_mask0_i,
    input wire [PAYLOAD_WIDTH-1:0] dispatch_payload0_i,

    input wire dispatch_valid1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dispatch_src1_1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dispatch_src2_1_i,
    input wire dispatch_src1_ready1_i,
    input wire dispatch_src2_ready1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dispatch_dst1_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] dispatch_rob_tag1_i,
    input wire [`OOO_FU_MASK_WIDTH-1:0] dispatch_fu_mask1_i,
    input wire [PAYLOAD_WIDTH-1:0] dispatch_payload1_i,
    output reg dispatch_ready_o,

    input wire wakeup_valid0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wakeup_dst0_i,
    input wire wakeup_valid1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wakeup_dst1_i,

    input wire issue_accept0_i,
    input wire [`OOO_FU_MASK_WIDTH-1:0] issue_fu_mask0_i,
    output reg issue_valid0_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_src1_0_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_src2_0_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_dst0_o,
    output reg [`OOO_ROB_TAG_WIDTH-1:0] issue_rob_tag0_o,
    output reg [`OOO_FU_MASK_WIDTH-1:0] issue_fu_mask0_o,
    output reg [PAYLOAD_WIDTH-1:0] issue_payload0_o,

    input wire issue_accept1_i,
    input wire [`OOO_FU_MASK_WIDTH-1:0] issue_fu_mask1_i,
    output reg issue_valid1_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_src1_1_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_src2_1_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] issue_dst1_o,
    output reg [`OOO_ROB_TAG_WIDTH-1:0] issue_rob_tag1_o,
    output reg [`OOO_FU_MASK_WIDTH-1:0] issue_fu_mask1_o,
    output reg [PAYLOAD_WIDTH-1:0] issue_payload1_o,
    output wire empty_o
);

    reg [`OOO_IQ_ENTRIES-1:0] valid;
    reg [`OOO_IQ_ENTRIES-1:0] src1_ready;
    reg [`OOO_IQ_ENTRIES-1:0] src2_ready;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src1_tag [0:`OOO_IQ_ENTRIES-1];
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src2_tag [0:`OOO_IQ_ENTRIES-1];
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dst_tag [0:`OOO_IQ_ENTRIES-1];
    reg [`OOO_ROB_TAG_WIDTH-1:0] rob_tag [0:`OOO_IQ_ENTRIES-1];
    reg [`OOO_FU_MASK_WIDTH-1:0] fu_mask [0:`OOO_IQ_ENTRIES-1];
    reg [PAYLOAD_WIDTH-1:0] payload [0:`OOO_IQ_ENTRIES-1];
    reg [15:0] age [0:`OOO_IQ_ENTRIES-1];
    reg [15:0] next_age;

    reg [`OOO_IQ_ENTRIES-1:0] ready_now;
    reg slot0_found;
    reg slot1_found;
    reg [`OOO_IQ_INDEX_WIDTH-1:0] slot0;
    reg [`OOO_IQ_INDEX_WIDTH-1:0] slot1;
    reg [`OOO_IQ_INDEX_WIDTH:0] free_count;
    reg [1:0] dispatch_count;

    reg select0_found;
    reg select1_found;
    reg [`OOO_IQ_INDEX_WIDTH-1:0] select0;
    reg [`OOO_IQ_INDEX_WIDTH-1:0] select1;
    reg [15:0] best_age0;
    reg [15:0] best_age1;

    integer i;
    assign empty_o = (valid == {`OOO_IQ_ENTRIES{1'b0}});

    function automatic age_older;
        input [15:0] lhs;
        input [15:0] rhs;
        begin
            age_older = $signed(lhs - rhs) < 0;
        end
    endfunction

    always @(*) begin
        free_count = 0;
        slot0_found = 1'b0;
        slot1_found = 1'b0;
        slot0 = 0;
        slot1 = 0;
        for (i = 0; i < `OOO_IQ_ENTRIES; i = i + 1) begin
            if (!valid[i]) begin
                free_count = free_count + 1;
                if (!slot0_found) begin
                    slot0_found = 1'b1;
                    slot0 = i[`OOO_IQ_INDEX_WIDTH-1:0];
                end else if (!slot1_found) begin
                    slot1_found = 1'b1;
                    slot1 = i[`OOO_IQ_INDEX_WIDTH-1:0];
                end
            end
            ready_now[i] = valid[i] &&
                           (src1_ready[i] ||
                            (wakeup_valid0_i && (wakeup_dst0_i == src1_tag[i])) ||
                            (wakeup_valid1_i && (wakeup_dst1_i == src1_tag[i]))) &&
                           (src2_ready[i] ||
                            (wakeup_valid0_i && (wakeup_dst0_i == src2_tag[i])) ||
                            (wakeup_valid1_i && (wakeup_dst1_i == src2_tag[i])));
        end
        dispatch_count = (dispatch_valid0_i ? 1 : 0) +
                         (dispatch_valid1_i ? 1 : 0);
        dispatch_ready_o = !flush_i &&
                           (free_count >=
                            {{(`OOO_IQ_INDEX_WIDTH-1){1'b0}},
                             dispatch_count});

        select0_found = 1'b0;
        select1_found = 1'b0;
        select0 = 0;
        select1 = 0;
        best_age0 = 16'hffff;
        best_age1 = 16'hffff;

        for (i = 0; i < `OOO_IQ_ENTRIES; i = i + 1) begin
            if (ready_now[i] && ((fu_mask[i] & issue_fu_mask0_i) != 0) &&
                (!select0_found || age_older(age[i], best_age0))) begin
                select0_found = 1'b1;
                select0 = i[`OOO_IQ_INDEX_WIDTH-1:0];
                best_age0 = age[i];
            end
        end
        for (i = 0; i < `OOO_IQ_ENTRIES; i = i + 1) begin
            if (ready_now[i] && ((fu_mask[i] & issue_fu_mask1_i) != 0) &&
                (!select0_found ||
                 (i[`OOO_IQ_INDEX_WIDTH-1:0] != select0)) &&
                (!select1_found || age_older(age[i], best_age1))) begin
                select1_found = 1'b1;
                select1 = i[`OOO_IQ_INDEX_WIDTH-1:0];
                best_age1 = age[i];
            end
        end

        issue_valid0_o = select0_found;
        issue_src1_0_o = select0_found ? src1_tag[select0] : 0;
        issue_src2_0_o = select0_found ? src2_tag[select0] : 0;
        issue_dst0_o = select0_found ? dst_tag[select0] : 0;
        issue_rob_tag0_o = select0_found ? rob_tag[select0] : 0;
        issue_fu_mask0_o = select0_found ? fu_mask[select0] : 0;
        issue_payload0_o = select0_found ? payload[select0] : 0;

        issue_valid1_o = select1_found;
        issue_src1_1_o = select1_found ? src1_tag[select1] : 0;
        issue_src2_1_o = select1_found ? src2_tag[select1] : 0;
        issue_dst1_o = select1_found ? dst_tag[select1] : 0;
        issue_rob_tag1_o = select1_found ? rob_tag[select1] : 0;
        issue_fu_mask1_o = select1_found ? fu_mask[select1] : 0;
        issue_payload1_o = select1_found ? payload[select1] : 0;
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid <= {`OOO_IQ_ENTRIES{1'b0}};
            src1_ready <= {`OOO_IQ_ENTRIES{1'b0}};
            src2_ready <= {`OOO_IQ_ENTRIES{1'b0}};
            next_age <= 0;
            for (i = 0; i < `OOO_IQ_ENTRIES; i = i + 1) begin
                src1_tag[i] <= 0;
                src2_tag[i] <= 0;
                dst_tag[i] <= 0;
                rob_tag[i] <= 0;
                fu_mask[i] <= 0;
                payload[i] <= 0;
                age[i] <= 0;
            end
        end else if (flush_i) begin
            valid <= {`OOO_IQ_ENTRIES{1'b0}};
        end else begin
            for (i = 0; i < `OOO_IQ_ENTRIES; i = i + 1) begin
                if (valid[i]) begin
                    if ((wakeup_valid0_i && (wakeup_dst0_i == src1_tag[i])) ||
                        (wakeup_valid1_i && (wakeup_dst1_i == src1_tag[i]))) begin
                        src1_ready[i] <= 1'b1;
                    end
                    if ((wakeup_valid0_i && (wakeup_dst0_i == src2_tag[i])) ||
                        (wakeup_valid1_i && (wakeup_dst1_i == src2_tag[i]))) begin
                        src2_ready[i] <= 1'b1;
                    end
                end
            end

            if (issue_valid0_o && issue_accept0_i) begin
                valid[select0] <= 1'b0;
            end
            if (issue_valid1_o && issue_accept1_i) begin
                valid[select1] <= 1'b0;
            end

            if (dispatch_ready_o && dispatch_accept_i) begin
                if (dispatch_valid0_i && !dispatch_bypass0_i) begin
                    valid[slot0] <= 1'b1;
                    src1_tag[slot0] <= dispatch_src1_0_i;
                    src2_tag[slot0] <= dispatch_src2_0_i;
                    src1_ready[slot0] <= dispatch_src1_ready0_i ||
                        (wakeup_valid0_i && (wakeup_dst0_i == dispatch_src1_0_i)) ||
                        (wakeup_valid1_i && (wakeup_dst1_i == dispatch_src1_0_i));
                    src2_ready[slot0] <= dispatch_src2_ready0_i ||
                        (wakeup_valid0_i && (wakeup_dst0_i == dispatch_src2_0_i)) ||
                        (wakeup_valid1_i && (wakeup_dst1_i == dispatch_src2_0_i));
                    dst_tag[slot0] <= dispatch_dst0_i;
                    rob_tag[slot0] <= dispatch_rob_tag0_i;
                    fu_mask[slot0] <= dispatch_fu_mask0_i;
                    payload[slot0] <= dispatch_payload0_i;
                    age[slot0] <= next_age;
                end
                if (dispatch_valid1_i && !dispatch_bypass1_i) begin
                    valid[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                          slot1 : slot0] <= 1'b1;
                    src1_tag[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                             slot1 : slot0] <= dispatch_src1_1_i;
                    src2_tag[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                             slot1 : slot0] <= dispatch_src2_1_i;
                    src1_ready[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                               slot1 : slot0] <= dispatch_src1_ready1_i ||
                        (wakeup_valid0_i && (wakeup_dst0_i == dispatch_src1_1_i)) ||
                        (wakeup_valid1_i && (wakeup_dst1_i == dispatch_src1_1_i));
                    src2_ready[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                               slot1 : slot0] <= dispatch_src2_ready1_i ||
                        (wakeup_valid0_i && (wakeup_dst0_i == dispatch_src2_1_i)) ||
                        (wakeup_valid1_i && (wakeup_dst1_i == dispatch_src2_1_i));
                    dst_tag[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                            slot1 : slot0] <= dispatch_dst1_i;
                    rob_tag[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                            slot1 : slot0] <= dispatch_rob_tag1_i;
                    fu_mask[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                            slot1 : slot0] <= dispatch_fu_mask1_i;
                    payload[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                            slot1 : slot0] <= dispatch_payload1_i;
                    age[(dispatch_valid0_i && !dispatch_bypass0_i) ?
                        slot1 : slot0] <=
                        next_age + (dispatch_valid0_i ? 1 : 0);
                end
                next_age <= next_age + {{14{1'b0}}, dispatch_count};
            end
        end
    end

endmodule
