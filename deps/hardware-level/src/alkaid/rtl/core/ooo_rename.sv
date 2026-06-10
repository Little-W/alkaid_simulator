/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_rename (
    input wire clk,
    input wire rst_n,
    input wire flush_i,
    input wire rename_accept_i,
    input wire sync_valid_i,
    input wire [`REG_ADDR_WIDTH-1:0] sync_arch_i,
    output wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] sync_phys_o,

    input wire rename_valid0_i,
    input wire [`REG_ADDR_WIDTH-1:0] src1_arch0_i,
    input wire [`REG_ADDR_WIDTH-1:0] src2_arch0_i,
    input wire src1_used0_i,
    input wire src2_used0_i,
    input wire [`REG_ADDR_WIDTH-1:0] dst_arch0_i,
    input wire dst_we0_i,

    input wire rename_valid1_i,
    input wire [`REG_ADDR_WIDTH-1:0] src1_arch1_i,
    input wire [`REG_ADDR_WIDTH-1:0] src2_arch1_i,
    input wire src1_used1_i,
    input wire src2_used1_i,
    input wire [`REG_ADDR_WIDTH-1:0] dst_arch1_i,
    input wire dst_we1_i,

    output reg rename_ready_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src1_phys0_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src2_phys0_o,
    output reg src1_ready0_o,
    output reg src2_ready0_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dst_phys0_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] stale_phys0_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src1_phys1_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] src2_phys1_o,
    output reg src1_ready1_o,
    output reg src2_ready1_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dst_phys1_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] stale_phys1_o,

    input wire commit_valid0_i,
    input wire commit_we0_i,
    input wire [`REG_ADDR_WIDTH-1:0] commit_arch0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] commit_phys0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] commit_stale0_i,
    input wire commit_valid1_i,
    input wire commit_we1_i,
    input wire [`REG_ADDR_WIDTH-1:0] commit_arch1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] commit_phys1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] commit_stale1_i,

    input wire wb_valid0_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wb_phys0_i,
    input wire wb_valid1_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] wb_phys1_i
);

    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] map_table [0:`REG_NUM-1];
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] committed_map [0:`REG_NUM-1];
    reg [`OOO_PHYS_REG_NUM-1:0] free_mask;
    reg [`OOO_PHYS_REG_NUM-1:0] ready_mask;
    reg [`OOO_PHYS_REG_NUM-1:0] recovered_free_mask;

    reg alloc0_found;
    reg alloc1_found;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] alloc0;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] alloc1;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] lane1_src1_map;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] lane1_src2_map;
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] lane1_stale_map;

    wire need_dst0 = rename_valid0_i && dst_we0_i && (dst_arch0_i != 0);
    wire need_dst1 = rename_valid1_i && dst_we1_i && (dst_arch1_i != 0);
    wire rename_fire = rename_accept_i && rename_ready_o &&
                       (rename_valid0_i || rename_valid1_i);
    assign sync_phys_o = committed_map[sync_arch_i];

    integer i;
    always @(*) begin
        recovered_free_mask = {`OOO_PHYS_REG_NUM{1'b1}};
        for (i = 0; i < `REG_NUM; i = i + 1) begin
            recovered_free_mask[committed_map[i]] = 1'b0;
        end
        recovered_free_mask[0] = 1'b0;
    end

    always @(*) begin
        alloc0_found = !need_dst0;
        alloc1_found = !need_dst1;
        alloc0 = {`OOO_PHYS_REG_ADDR_WIDTH{1'b0}};
        alloc1 = {`OOO_PHYS_REG_ADDR_WIDTH{1'b0}};

        if (need_dst0) begin
            alloc0_found = 1'b0;
            for (i = 1; i < `OOO_PHYS_REG_NUM; i = i + 1) begin
                if (!alloc0_found && free_mask[i]) begin
                    alloc0 = i[`OOO_PHYS_REG_ADDR_WIDTH-1:0];
                    alloc0_found = 1'b1;
                end
            end
        end

        if (need_dst1) begin
            alloc1_found = 1'b0;
            for (i = 1; i < `OOO_PHYS_REG_NUM; i = i + 1) begin
                if (!alloc1_found && free_mask[i] &&
                    (!need_dst0 ||
                     (i[`OOO_PHYS_REG_ADDR_WIDTH-1:0] != alloc0))) begin
                    alloc1 = i[`OOO_PHYS_REG_ADDR_WIDTH-1:0];
                    alloc1_found = 1'b1;
                end
            end
        end

        rename_ready_o = alloc0_found && alloc1_found && !flush_i;

        src1_phys0_o = src1_used0_i ? map_table[src1_arch0_i] : 0;
        src2_phys0_o = src2_used0_i ? map_table[src2_arch0_i] : 0;
        dst_phys0_o = need_dst0 ? alloc0 : 0;
        stale_phys0_o = need_dst0 ? map_table[dst_arch0_i] : 0;

        lane1_src1_map = map_table[src1_arch1_i];
        lane1_src2_map = map_table[src2_arch1_i];
        lane1_stale_map = map_table[dst_arch1_i];
        if (need_dst0 && rename_ready_o) begin
            if (src1_used1_i && (src1_arch1_i == dst_arch0_i)) begin
                lane1_src1_map = alloc0;
            end
            if (src2_used1_i && (src2_arch1_i == dst_arch0_i)) begin
                lane1_src2_map = alloc0;
            end
            if (need_dst1 && (dst_arch1_i == dst_arch0_i)) begin
                lane1_stale_map = alloc0;
            end
        end

        src1_phys1_o = src1_used1_i ? lane1_src1_map : 0;
        src2_phys1_o = src2_used1_i ? lane1_src2_map : 0;
        dst_phys1_o = need_dst1 ? alloc1 : 0;
        stale_phys1_o = need_dst1 ? lane1_stale_map : 0;

        src1_ready0_o = !src1_used0_i || ready_mask[src1_phys0_o] ||
                        (wb_valid0_i && (wb_phys0_i == src1_phys0_o)) ||
                        (wb_valid1_i && (wb_phys1_i == src1_phys0_o));
        src2_ready0_o = !src2_used0_i || ready_mask[src2_phys0_o] ||
                        (wb_valid0_i && (wb_phys0_i == src2_phys0_o)) ||
                        (wb_valid1_i && (wb_phys1_i == src2_phys0_o));
        src1_ready1_o = !src1_used1_i ||
                        ((!need_dst0 || (src1_arch1_i != dst_arch0_i)) &&
                         (ready_mask[src1_phys1_o] ||
                          (wb_valid0_i && (wb_phys0_i == src1_phys1_o)) ||
                          (wb_valid1_i && (wb_phys1_i == src1_phys1_o))));
        src2_ready1_o = !src2_used1_i ||
                        ((!need_dst0 || (src2_arch1_i != dst_arch0_i)) &&
                         (ready_mask[src2_phys1_o] ||
                          (wb_valid0_i && (wb_phys0_i == src2_phys1_o)) ||
                          (wb_valid1_i && (wb_phys1_i == src2_phys1_o))));
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            free_mask <= {`OOO_PHYS_REG_NUM{1'b0}};
            ready_mask <= {`OOO_PHYS_REG_NUM{1'b1}};
            for (i = 0; i < `REG_NUM; i = i + 1) begin
                map_table[i] <= i[`OOO_PHYS_REG_ADDR_WIDTH-1:0];
                committed_map[i] <= i[`OOO_PHYS_REG_ADDR_WIDTH-1:0];
            end
            for (i = `REG_NUM; i < `OOO_PHYS_REG_NUM; i = i + 1) begin
                free_mask[i] <= 1'b1;
            end
            free_mask[0] <= 1'b0;
            ready_mask[0] <= 1'b1;
        end else if (flush_i) begin
            free_mask <= recovered_free_mask;
            ready_mask <= {`OOO_PHYS_REG_NUM{1'b1}};
            for (i = 0; i < `REG_NUM; i = i + 1) begin
                map_table[i] <= committed_map[i];
            end
        end else begin
            if (commit_valid0_i && commit_we0_i && (commit_arch0_i != 0)) begin
                committed_map[commit_arch0_i] <= commit_phys0_i;
                if (commit_stale0_i != 0) begin
                    free_mask[commit_stale0_i] <= 1'b1;
                    ready_mask[commit_stale0_i] <= 1'b1;
                end
            end
            if (commit_valid1_i && commit_we1_i && (commit_arch1_i != 0)) begin
                committed_map[commit_arch1_i] <= commit_phys1_i;
                if (commit_stale1_i != 0) begin
                    free_mask[commit_stale1_i] <= 1'b1;
                    ready_mask[commit_stale1_i] <= 1'b1;
                end
            end

            if (wb_valid0_i && (wb_phys0_i != 0)) begin
                ready_mask[wb_phys0_i] <= 1'b1;
            end
            if (wb_valid1_i && (wb_phys1_i != 0)) begin
                ready_mask[wb_phys1_i] <= 1'b1;
            end
            if (sync_valid_i && (sync_arch_i != 0)) begin
                ready_mask[sync_phys_o] <= 1'b1;
            end

            if (rename_fire) begin
                if (need_dst0) begin
                    map_table[dst_arch0_i] <= alloc0;
                    free_mask[alloc0] <= 1'b0;
                    ready_mask[alloc0] <= 1'b0;
                end
                if (need_dst1) begin
                    map_table[dst_arch1_i] <= alloc1;
                    free_mask[alloc1] <= 1'b0;
                    ready_mask[alloc1] <= 1'b0;
                end
            end

            free_mask[0] <= 1'b0;
            ready_mask[0] <= 1'b1;
        end
    end

endmodule
