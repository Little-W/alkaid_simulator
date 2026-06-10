/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_fetch_queue (
    input wire clk,
    input wire rst_n,
    input wire flush_i,

    input wire input_valid0_i,
    input wire [`INST_DATA_WIDTH-1:0] input_inst0_i,
    input wire [`INST_ADDR_WIDTH-1:0] input_pc0_i,
    input wire input_pred_branch0_i,
    input wire input_valid1_i,
    input wire [`INST_DATA_WIDTH-1:0] input_inst1_i,
    input wire [`INST_ADDR_WIDTH-1:0] input_pc1_i,
    input wire input_pred_branch1_i,
    output wire input_ready_o,

    input wire [1:0] pop_count_i,
    output wire output_valid0_o,
    output wire [`INST_DATA_WIDTH-1:0] output_inst0_o,
    output wire [`INST_ADDR_WIDTH-1:0] output_pc0_o,
    output wire output_pred_branch0_o,
    output wire output_valid1_o,
    output wire [`INST_DATA_WIDTH-1:0] output_inst1_o,
    output wire [`INST_ADDR_WIDTH-1:0] output_pc1_o,
    output wire output_pred_branch1_o,
    output wire [`OOO_FETCH_QUEUE_INDEX_WIDTH:0] entry_count_o
);

    reg [`INST_DATA_WIDTH-1:0] inst [0:`OOO_FETCH_QUEUE_ENTRIES-1];
    reg [`INST_ADDR_WIDTH-1:0] pc [0:`OOO_FETCH_QUEUE_ENTRIES-1];
    reg [`OOO_FETCH_QUEUE_ENTRIES-1:0] pred_branch;
    reg [`OOO_FETCH_QUEUE_INDEX_WIDTH-1:0] head;
    reg [`OOO_FETCH_QUEUE_INDEX_WIDTH-1:0] tail;
    reg [`OOO_FETCH_QUEUE_INDEX_WIDTH:0] count;
    reg [1:0] pop_count;
    reg [1:0] queued_pop_count;
    reg [1:0] input_pop_count;

    wire [`OOO_FETCH_QUEUE_INDEX_WIDTH-1:0] next_head =
        head + {{(`OOO_FETCH_QUEUE_INDEX_WIDTH-1){1'b0}}, 1'b1};
    wire [`OOO_FETCH_QUEUE_INDEX_WIDTH-1:0] next_tail =
        tail + {{(`OOO_FETCH_QUEUE_INDEX_WIDTH-1){1'b0}}, 1'b1};
    wire [1:0] input_count = input_valid0_i ?
                             (input_valid1_i ? 2'd2 : 2'd1) : 2'd0;
    wire [`OOO_FETCH_QUEUE_INDEX_WIDTH:0] available_count =
        count + {{(`OOO_FETCH_QUEUE_INDEX_WIDTH-1){1'b0}}, input_count};
    wire [`OOO_FETCH_QUEUE_INDEX_WIDTH:0] pop_count_ext =
        {{(`OOO_FETCH_QUEUE_INDEX_WIDTH-1){1'b0}}, pop_count};
    wire [`OOO_FETCH_QUEUE_INDEX_WIDTH:0] space_after_pop =
        `OOO_FETCH_QUEUE_ENTRIES - count + pop_count_ext;
    wire [1:0] accepted_input_count = input_ready_o ? input_count : 2'd0;
    wire [1:0] push_count = accepted_input_count - input_pop_count;
    wire [`OOO_FETCH_QUEUE_INDEX_WIDTH:0] push_count_ext =
        {{(`OOO_FETCH_QUEUE_INDEX_WIDTH-1){1'b0}}, push_count};
    wire [`OOO_FETCH_QUEUE_INDEX_WIDTH:0] queued_pop_count_ext =
        {{(`OOO_FETCH_QUEUE_INDEX_WIDTH-1){1'b0}}, queued_pop_count};

    always @(*) begin
        if ((pop_count_i >= 2) && (available_count >= 2)) begin
            pop_count = 2;
        end else if ((pop_count_i != 0) && (available_count != 0)) begin
            pop_count = 1;
        end else begin
            pop_count = 0;
        end

        if (pop_count >= count) begin
            queued_pop_count = count[1:0];
            input_pop_count = pop_count - count[1:0];
        end else begin
            queued_pop_count = pop_count;
            input_pop_count = 0;
        end
    end

    assign input_ready_o = !flush_i &&
                           (space_after_pop >=
                            {{(`OOO_FETCH_QUEUE_INDEX_WIDTH-1){1'b0}},
                             input_count});
    assign output_valid0_o = (count != 0) || input_valid0_i;
    assign output_inst0_o = (count != 0) ? inst[head] :
                            (input_valid0_i ? input_inst0_i : `INST_NOP);
    assign output_pc0_o = (count != 0) ? pc[head] :
                          (input_valid0_i ? input_pc0_i : 0);
    assign output_pred_branch0_o = (count != 0) ? pred_branch[head] :
                                   (input_valid0_i ?
                                    input_pred_branch0_i : 0);
    assign output_valid1_o = (count > 1) ||
                             ((count == 1) && input_valid0_i) ||
                             ((count == 0) && input_valid0_i &&
                              input_valid1_i);
    assign output_inst1_o = (count > 1) ? inst[next_head] :
                            ((count == 1) ? input_inst0_i :
                             ((input_valid0_i && input_valid1_i) ?
                              input_inst1_i : `INST_NOP));
    assign output_pc1_o = (count > 1) ? pc[next_head] :
                          ((count == 1) ? input_pc0_i :
                           ((input_valid0_i && input_valid1_i) ?
                            input_pc1_i : 0));
    assign output_pred_branch1_o = (count > 1) ? pred_branch[next_head] :
                                   ((count == 1) ?
                                    input_pred_branch0_i :
                                    ((input_valid0_i && input_valid1_i) ?
                                     input_pred_branch1_i : 0));
    assign entry_count_o = count;

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n || flush_i) begin
            head <= 0;
            tail <= 0;
            count <= 0;
            pred_branch <= 0;
            for (i = 0; i < `OOO_FETCH_QUEUE_ENTRIES; i = i + 1) begin
                inst[i] <= `INST_NOP;
                pc[i] <= 0;
            end
        end else begin
            if (push_count != 0) begin
                if (input_pop_count == 0) begin
                    inst[tail] <= input_inst0_i;
                    pc[tail] <= input_pc0_i;
                    pred_branch[tail] <= input_pred_branch0_i;
                end else begin
                    inst[tail] <= input_inst1_i;
                    pc[tail] <= input_pc1_i;
                    pred_branch[tail] <= input_pred_branch1_i;
                end
                if (push_count == 2) begin
                    inst[next_tail] <= input_inst1_i;
                    pc[next_tail] <= input_pc1_i;
                    pred_branch[next_tail] <= input_pred_branch1_i;
                end
                tail <= tail + push_count;
            end
            head <= head + queued_pop_count;
            count <= count + push_count_ext - queued_pop_count_ext;
        end
    end

endmodule
