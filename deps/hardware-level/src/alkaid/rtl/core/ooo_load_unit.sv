/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_load_unit (
    input wire clk,
    input wire rst_n,
    input wire flush_i,

    input wire req_valid_i,
    output wire req_ready_o,
    input wire [`INST_ADDR_WIDTH-1:0] req_pc_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] req_rob_tag_i,
    input wire [`OOO_PHYS_REG_ADDR_WIDTH-1:0] req_dst_i,
    input wire [`REG_DATA_WIDTH-1:0] req_addr_i,
    input wire [4:0] req_op_i,
    input wire [3:0] req_forward_mask_i,
    input wire [31:0] req_forward_data_i,

    output reg done_o,
    output reg [`INST_ADDR_WIDTH-1:0] done_pc_o,
    output reg [`OOO_ROB_TAG_WIDTH-1:0] done_rob_tag_o,
    output reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] done_dst_o,
    output reg [`REG_DATA_WIDTH-1:0] done_data_o,
    output wire busy_o,

    output wire [31:0] M_AXI_ARADDR,
    output wire [2:0] M_AXI_ARPROT,
    output wire M_AXI_ARVALID,
    input wire M_AXI_ARREADY,
    input wire [31:0] M_AXI_RDATA,
    input wire [1:0] M_AXI_RRESP,
    input wire M_AXI_RVALID,
    output wire M_AXI_RREADY
);

    localparam QUEUE_ENTRIES = 8;
    localparam QUEUE_INDEX_WIDTH = 3;
    localparam QUEUE_COUNT_WIDTH = 4;
    localparam BEAT_COUNT_WIDTH = 5;

    reg [`INST_ADDR_WIDTH-1:0] pc [0:QUEUE_ENTRIES-1];
    reg [`OOO_ROB_TAG_WIDTH-1:0] rob_tag [0:QUEUE_ENTRIES-1];
    reg [`OOO_PHYS_REG_ADDR_WIDTH-1:0] dst [0:QUEUE_ENTRIES-1];
    reg [`REG_DATA_WIDTH-1:0] addr [0:QUEUE_ENTRIES-1];
    reg [4:0] op [0:QUEUE_ENTRIES-1];
    reg [QUEUE_ENTRIES-1:0] cross_word;
    reg [QUEUE_ENTRIES-1:0] fully_forwarded;
    reg [QUEUE_ENTRIES-1:0] first_received;
    reg [31:0] first_word [0:QUEUE_ENTRIES-1];
    reg [3:0] forward_mask [0:QUEUE_ENTRIES-1];
    reg [31:0] forward_data [0:QUEUE_ENTRIES-1];

    reg [QUEUE_INDEX_WIDTH-1:0] head_ptr;
    reg [QUEUE_INDEX_WIDTH-1:0] tail_ptr;
    reg [QUEUE_INDEX_WIDTH-1:0] send_ptr;
    reg [QUEUE_COUNT_WIDTH-1:0] entry_count;
    reg [QUEUE_COUNT_WIDTH-1:0] to_send_count;
    reg [BEAT_COUNT_WIDTH-1:0] outstanding_beats;
    reg [BEAT_COUNT_WIDTH-1:0] discard_beats;
    reg send_second;

    wire req_cross =
        (req_op_i[2] && (req_addr_i[1:0] != 0)) ||
        ((req_op_i[1] || req_op_i[4]) &&
         (req_addr_i[1:0] == 2'b11));
    wire [3:0] req_byte_mask =
        req_op_i[2] ? 4'b1111 :
        (req_op_i[1] || req_op_i[4]) ? 4'b0011 : 4'b0001;
    wire req_fully_forwarded =
        ((req_forward_mask_i & req_byte_mask) == req_byte_mask);
    wire req_fire = req_valid_i && req_ready_o;
    wire addr_fire = M_AXI_ARVALID && M_AXI_ARREADY;
    wire response_fire = M_AXI_RVALID && M_AXI_RREADY;
    wire skip_forwarded_send = !flush_i && !discarding &&
                               (to_send_count != 0) &&
                               fully_forwarded[send_ptr];
    wire send_entry_complete = skip_forwarded_send ||
                               (addr_fire &&
                                (!cross_word[send_ptr] || send_second));
    wire forwarded_complete = !flush_i && !discarding &&
                              (entry_count != 0) &&
                              fully_forwarded[head_ptr];
    wire response_entry_complete = response_fire &&
                                   !discarding &&
                                   (!cross_word[head_ptr] ||
                                    first_received[head_ptr]) ||
                                   forwarded_complete;
    wire discarding = (discard_beats != 0);

    wire [4:0] head_op = op[head_ptr];
    wire [63:0] single_window =
        {32'b0, M_AXI_RDATA} >> {addr[head_ptr][1:0], 3'b000};
    wire [63:0] cross_window =
        {M_AXI_RDATA, first_word[head_ptr]} >>
        {addr[head_ptr][1:0], 3'b000};
    wire [63:0] memory_window = cross_word[head_ptr] ?
                                cross_window : single_window;
    reg [31:0] merged_data;
    integer merge_i;
    always @(*) begin
        merged_data = memory_window[31:0];
        for (merge_i = 0; merge_i < 4; merge_i = merge_i + 1) begin
            if (forward_mask[head_ptr][merge_i])
                merged_data[merge_i * 8 +: 8] =
                    forward_data[head_ptr][merge_i * 8 +: 8];
        end
    end
    wire [7:0] load_byte = merged_data[7:0];
    wire [15:0] load_half = merged_data[15:0];
    wire [31:0] load_result =
        head_op[0] ? {{24{load_byte[7]}}, load_byte} :
        head_op[3] ? {24'b0, load_byte} :
        head_op[1] ? {{16{load_half[15]}}, load_half} :
        head_op[4] ? {16'b0, load_half} :
        head_op[2] ? merged_data : 32'b0;

    assign req_ready_o = !flush_i && !discarding &&
                         (entry_count < QUEUE_ENTRIES);
    assign busy_o = (entry_count != 0) || discarding;
    assign M_AXI_ARADDR = {addr[send_ptr][31:2], 2'b00} +
                          (send_second ? 32'd4 : 32'd0);
    assign M_AXI_ARPROT = 3'b0;
    assign M_AXI_ARVALID = !flush_i && !discarding &&
                           (to_send_count != 0) &&
                           !fully_forwarded[send_ptr];
    assign M_AXI_RREADY = discarding ||
                          (!forwarded_complete &&
                           ((outstanding_beats != 0) || addr_fire));

    /* verilator lint_off UNUSEDSIGNAL */
    wire [1:0] unused_rresp = M_AXI_RRESP;
    /* verilator lint_on UNUSEDSIGNAL */

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cross_word <= 0;
            fully_forwarded <= 0;
            first_received <= 0;
            head_ptr <= 0;
            tail_ptr <= 0;
            send_ptr <= 0;
            entry_count <= 0;
            to_send_count <= 0;
            outstanding_beats <= 0;
            discard_beats <= 0;
            send_second <= 1'b0;
            done_o <= 1'b0;
            done_pc_o <= 0;
            done_rob_tag_o <= 0;
            done_dst_o <= 0;
            done_data_o <= 0;
            for (i = 0; i < QUEUE_ENTRIES; i = i + 1) begin
                pc[i] <= 0;
                rob_tag[i] <= 0;
                dst[i] <= 0;
                addr[i] <= 0;
                op[i] <= 0;
                first_word[i] <= 0;
                forward_mask[i] <= 0;
                forward_data[i] <= 0;
            end
        end else begin
            done_o <= 1'b0;

            if (flush_i) begin
                cross_word <= 0;
                fully_forwarded <= 0;
                first_received <= 0;
                head_ptr <= 0;
                tail_ptr <= 0;
                send_ptr <= 0;
                entry_count <= 0;
                to_send_count <= 0;
                outstanding_beats <= 0;
                discard_beats <= discard_beats + outstanding_beats +
                                 (addr_fire ? 1'b1 : 1'b0) -
                                 (response_fire ? 1'b1 : 1'b0);
                send_second <= 1'b0;
            end else if (discarding) begin
                if (response_fire)
                    discard_beats <= discard_beats - 1'b1;
            end else begin
                if (req_fire) begin
                    pc[tail_ptr] <= req_pc_i;
                    rob_tag[tail_ptr] <= req_rob_tag_i;
                    dst[tail_ptr] <= req_dst_i;
                    addr[tail_ptr] <= req_addr_i;
                    op[tail_ptr] <= req_op_i;
                    cross_word[tail_ptr] <= req_cross;
                    fully_forwarded[tail_ptr] <= req_fully_forwarded;
                    first_received[tail_ptr] <= 1'b0;
                    first_word[tail_ptr] <= 0;
                    forward_mask[tail_ptr] <= req_forward_mask_i;
                    forward_data[tail_ptr] <= req_forward_data_i;
                    tail_ptr <= tail_ptr + 1'b1;
                end

                if (skip_forwarded_send) begin
                    send_second <= 1'b0;
                    send_ptr <= send_ptr + 1'b1;
                end else if (addr_fire) begin
                    if (cross_word[send_ptr] && !send_second) begin
                        send_second <= 1'b1;
                    end else begin
                        send_second <= 1'b0;
                        send_ptr <= send_ptr + 1'b1;
                    end
                end

                if (forwarded_complete) begin
                    done_o <= 1'b1;
                    done_pc_o <= pc[head_ptr];
                    done_rob_tag_o <= rob_tag[head_ptr];
                    done_dst_o <= dst[head_ptr];
                    done_data_o <= load_result;
                    fully_forwarded[head_ptr] <= 1'b0;
                    cross_word[head_ptr] <= 1'b0;
                    first_received[head_ptr] <= 1'b0;
                    head_ptr <= head_ptr + 1'b1;
                end else if (response_fire) begin
                    if (cross_word[head_ptr] &&
                        !first_received[head_ptr]) begin
                        first_received[head_ptr] <= 1'b1;
                        first_word[head_ptr] <= M_AXI_RDATA;
                    end else begin
                        done_o <= 1'b1;
                        done_pc_o <= pc[head_ptr];
                        done_rob_tag_o <= rob_tag[head_ptr];
                        done_dst_o <= dst[head_ptr];
                        done_data_o <= load_result;
                        fully_forwarded[head_ptr] <= 1'b0;
                        cross_word[head_ptr] <= 1'b0;
                        first_received[head_ptr] <= 1'b0;
                        head_ptr <= head_ptr + 1'b1;
                    end
                end

                entry_count <= entry_count +
                               (req_fire ? 1'b1 : 1'b0) -
                               (response_entry_complete ? 1'b1 : 1'b0);
                to_send_count <= to_send_count +
                                 (req_fire ? 1'b1 : 1'b0) -
                                 (send_entry_complete ? 1'b1 : 1'b0);
                outstanding_beats <= outstanding_beats +
                                     (addr_fire ? 1'b1 : 1'b0) -
                                     (response_fire ? 1'b1 : 1'b0);
            end
        end
    end

endmodule
