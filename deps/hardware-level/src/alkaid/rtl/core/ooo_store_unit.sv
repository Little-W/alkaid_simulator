/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_store_unit (
    input wire clk,
    input wire rst_n,
    input wire flush_i,

    input wire alloc_accept_i,
    input wire alloc_valid0_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] alloc_rob_tag0_i,
    input wire alloc_valid1_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] alloc_rob_tag1_i,

    input wire req_valid_i,
    output wire req_ready_o,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] req_rob_tag_i,
    input wire [`REG_DATA_WIDTH-1:0] req_addr_i,
    input wire [`REG_DATA_WIDTH-1:0] req_data_i,
    input wire [2:0] req_op_i,

    input wire commit_valid_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] commit_rob_tag_i,
    output reg commit_done_o,
    output reg [`OOO_ROB_TAG_WIDTH-1:0] commit_done_rob_tag_o,
    output wire busy_o,

    input wire load_query_valid_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] load_query_rob_tag_i,
    input wire [`REG_DATA_WIDTH-1:0] load_query_addr_i,
    input wire [4:0] load_query_op_i,
    output reg load_query_safe_o,

    output wire [31:0] M_AXI_AWADDR,
    output wire [2:0] M_AXI_AWPROT,
    output wire M_AXI_AWVALID,
    input wire M_AXI_AWREADY,
    output wire [31:0] M_AXI_WDATA,
    output wire [3:0] M_AXI_WSTRB,
    output wire M_AXI_WVALID,
    input wire M_AXI_WREADY,
    input wire [1:0] M_AXI_BRESP,
    input wire M_AXI_BVALID,
    output wire M_AXI_BREADY
);

    localparam STATE_IDLE = 3'd0;
    localparam STATE_REQ_FIRST = 3'd1;
    localparam STATE_RESP_FIRST = 3'd2;
    localparam STATE_REQ_SECOND = 3'd3;
    localparam STATE_RESP_SECOND = 3'd4;

    reg [`OOO_ROB_ENTRIES-1:0] valid;
    reg [`OOO_ROB_ENTRIES-1:0] ready;
    reg [`OOO_ROB_TAG_WIDTH-1:0] stored_tag [0:`OOO_ROB_ENTRIES-1];
    reg [`REG_DATA_WIDTH-1:0] addr [0:`OOO_ROB_ENTRIES-1];
    reg [`REG_DATA_WIDTH-1:0] data [0:`OOO_ROB_ENTRIES-1];
    reg [2:0] op [0:`OOO_ROB_ENTRIES-1];

    reg [2:0] state;
    reg [`OOO_ROB_TAG_WIDTH-1:0] active_tag;
    reg [`REG_DATA_WIDTH-1:0] active_addr;
    reg [63:0] active_data_window;
    reg [7:0] active_byte_mask;
    reg active_cross_word;
    reg aw_sent;
    reg w_sent;

    wire [`OOO_ROB_INDEX_WIDTH-1:0] req_index =
        req_rob_tag_i[`OOO_ROB_INDEX_WIDTH-1:0];
    wire [`OOO_ROB_INDEX_WIDTH-1:0] alloc_index0 =
        alloc_rob_tag0_i[`OOO_ROB_INDEX_WIDTH-1:0];
    wire [`OOO_ROB_INDEX_WIDTH-1:0] alloc_index1 =
        alloc_rob_tag1_i[`OOO_ROB_INDEX_WIDTH-1:0];
    wire [`OOO_ROB_INDEX_WIDTH-1:0] commit_index =
        commit_rob_tag_i[`OOO_ROB_INDEX_WIDTH-1:0];
    wire [`OOO_ROB_INDEX_WIDTH-1:0] active_index =
        active_tag[`OOO_ROB_INDEX_WIDTH-1:0];
    wire req_fire = req_valid_i && req_ready_o;
    wire start_commit = !flush_i && (state == STATE_IDLE) &&
                        commit_valid_i && valid[commit_index] &&
                        ready[commit_index] &&
                        (stored_tag[commit_index] == commit_rob_tag_i);

    wire [3:0] commit_base_mask =
        op[commit_index][2] ? 4'hf :
        op[commit_index][1] ? 4'h3 :
        op[commit_index][0] ? 4'h1 : 4'h0;
    wire [7:0] commit_byte_mask =
        {4'b0, commit_base_mask} << addr[commit_index][1:0];
    wire [63:0] commit_data_window =
        {32'b0, data[commit_index]} <<
        {addr[commit_index][1:0], 3'b000};

    wire second_phase = (state == STATE_REQ_SECOND) ||
                        (state == STATE_RESP_SECOND);
    wire aw_fire = M_AXI_AWVALID && M_AXI_AWREADY;
    wire w_fire = M_AXI_WVALID && M_AXI_WREADY;
    wire request_complete = (aw_sent || aw_fire) &&
                            (w_sent || w_fire);
    wire response_fire = M_AXI_BVALID && M_AXI_BREADY;

    assign req_ready_o = !flush_i;
    assign busy_o = (state != STATE_IDLE);
    assign M_AXI_AWADDR = start_commit ?
                          {addr[commit_index][31:2], 2'b00} :
                          {active_addr[31:2], 2'b00} +
                          (second_phase ? 32'd4 : 32'd0);
    assign M_AXI_AWPROT = 3'b0;
    assign M_AXI_AWVALID = start_commit ||
                           ((state == STATE_REQ_FIRST) ||
                            (state == STATE_REQ_SECOND)) && !aw_sent;
    assign M_AXI_WDATA = start_commit ? commit_data_window[31:0] :
                         second_phase ?
                         active_data_window[63:32] :
                         active_data_window[31:0];
    assign M_AXI_WSTRB = start_commit ? commit_byte_mask[3:0] :
                         second_phase ?
                         active_byte_mask[7:4] :
                         active_byte_mask[3:0];
    assign M_AXI_WVALID = start_commit ||
                          ((state == STATE_REQ_FIRST) ||
                           (state == STATE_REQ_SECOND)) && !w_sent;
    assign M_AXI_BREADY = start_commit ||
                          (state == STATE_REQ_FIRST) ||
                          (state == STATE_RESP_FIRST) ||
                          (state == STATE_REQ_SECOND) ||
                          (state == STATE_RESP_SECOND);

    /* verilator lint_off UNUSEDSIGNAL */
    wire [1:0] unused_bresp = M_AXI_BRESP;
    /* verilator lint_on UNUSEDSIGNAL */

    integer i;
    integer query_i;
    reg [`OOO_ROB_TAG_WIDTH-1:0] query_age;
    reg [31:0] query_last_addr;
    reg [31:0] store_last_addr;

    function automatic [31:0] load_size;
        input [4:0] load_op;
        begin
            load_size = load_op[2] ? 32'd4 :
                        (load_op[1] || load_op[4]) ? 32'd2 : 32'd1;
        end
    endfunction

    function automatic [31:0] store_size;
        input [2:0] store_op;
        begin
            store_size = store_op[2] ? 32'd4 :
                         store_op[1] ? 32'd2 : 32'd1;
        end
    endfunction

    always @(*) begin
        load_query_safe_o = 1'b1;
        query_last_addr = load_query_addr_i +
                          load_size(load_query_op_i) - 1'b1;
        store_last_addr = 0;
        query_age = 0;
        if (load_query_valid_i) begin
            for (query_i = 0; query_i < `OOO_ROB_ENTRIES;
                 query_i = query_i + 1) begin
                query_age = load_query_rob_tag_i - stored_tag[query_i];
                store_last_addr = addr[query_i] + store_size(op[query_i]) -
                                  1'b1;
                if (valid[query_i] && (query_age != 0) &&
                    (query_age <= `OOO_ROB_ENTRIES) &&
                    (!ready[query_i] ||
                     ((load_query_addr_i <= store_last_addr) &&
                      (addr[query_i] <= query_last_addr))))
                    load_query_safe_o = 1'b0;
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid <= 0;
            ready <= 0;
            state <= STATE_IDLE;
            active_tag <= 0;
            active_addr <= 0;
            active_data_window <= 0;
            active_byte_mask <= 0;
            active_cross_word <= 1'b0;
            aw_sent <= 1'b0;
            w_sent <= 1'b0;
            commit_done_o <= 1'b0;
            commit_done_rob_tag_o <= 0;
            for (i = 0; i < `OOO_ROB_ENTRIES; i = i + 1) begin
                stored_tag[i] <= 0;
                addr[i] <= 0;
                data[i] <= 0;
                op[i] <= 0;
            end
        end else begin
            commit_done_o <= 1'b0;

            if (state == STATE_IDLE) begin
                if (start_commit) begin
                    active_tag <= commit_rob_tag_i;
                    active_addr <= addr[commit_index];
                    active_data_window <= commit_data_window;
                    active_byte_mask <= commit_byte_mask;
                    active_cross_word <= (commit_byte_mask[7:4] != 0);
                    aw_sent <= aw_fire;
                    w_sent <= w_fire;
                    if (request_complete) begin
                        aw_sent <= 1'b0;
                        w_sent <= 1'b0;
                        if (commit_byte_mask[7:4] == 0) begin
                            commit_done_o <= 1'b1;
                            commit_done_rob_tag_o <= commit_rob_tag_i;
                        end
                        if (response_fire) begin
                            if (commit_byte_mask[7:4] != 0) begin
                                state <= STATE_REQ_SECOND;
                            end else begin
                                state <= STATE_IDLE;
                                aw_sent <= 1'b0;
                                w_sent <= 1'b0;
                                valid[commit_index] <= 1'b0;
                                ready[commit_index] <= 1'b0;
                            end
                        end else begin
                            state <= STATE_RESP_FIRST;
                        end
                    end else begin
                        state <= STATE_REQ_FIRST;
                    end
                end
            end else if (state == STATE_REQ_FIRST) begin
                if (aw_fire) aw_sent <= 1'b1;
                if (w_fire) w_sent <= 1'b1;
                if (request_complete) begin
                    if (!active_cross_word) begin
                        commit_done_o <= 1'b1;
                        commit_done_rob_tag_o <= active_tag;
                    end
                    if (response_fire) begin
                        if (active_cross_word) begin
                            state <= STATE_REQ_SECOND;
                            aw_sent <= 1'b0;
                            w_sent <= 1'b0;
                        end else begin
                            state <= STATE_IDLE;
                            aw_sent <= 1'b0;
                            w_sent <= 1'b0;
                            if (stored_tag[active_index] == active_tag) begin
                                valid[active_index] <= 1'b0;
                                ready[active_index] <= 1'b0;
                            end
                        end
                    end else begin
                        state <= STATE_RESP_FIRST;
                    end
                end
            end else if ((state == STATE_RESP_FIRST) && response_fire) begin
                if (active_cross_word) begin
                    state <= STATE_REQ_SECOND;
                    aw_sent <= 1'b0;
                    w_sent <= 1'b0;
                end else begin
                    state <= STATE_IDLE;
                    aw_sent <= 1'b0;
                    w_sent <= 1'b0;
                    if (stored_tag[active_index] == active_tag) begin
                        valid[active_index] <= 1'b0;
                        ready[active_index] <= 1'b0;
                    end
                end
            end else if (state == STATE_REQ_SECOND) begin
                if (aw_fire) aw_sent <= 1'b1;
                if (w_fire) w_sent <= 1'b1;
                if (request_complete) begin
                    commit_done_o <= 1'b1;
                    commit_done_rob_tag_o <= active_tag;
                    if (response_fire) begin
                        state <= STATE_IDLE;
                        aw_sent <= 1'b0;
                        w_sent <= 1'b0;
                        if (stored_tag[active_index] == active_tag) begin
                            valid[active_index] <= 1'b0;
                            ready[active_index] <= 1'b0;
                        end
                    end else begin
                        state <= STATE_RESP_SECOND;
                    end
                end
            end else if ((state == STATE_RESP_SECOND) && response_fire) begin
                state <= STATE_IDLE;
                aw_sent <= 1'b0;
                w_sent <= 1'b0;
                if (stored_tag[active_index] == active_tag) begin
                    valid[active_index] <= 1'b0;
                    ready[active_index] <= 1'b0;
                end
            end

            if (flush_i) begin
                valid <= 0;
                ready <= 0;
            end else begin
                if (alloc_accept_i && alloc_valid0_i) begin
                    valid[alloc_index0] <= 1'b1;
                    ready[alloc_index0] <= 1'b0;
                    stored_tag[alloc_index0] <= alloc_rob_tag0_i;
                end
                if (alloc_accept_i && alloc_valid1_i) begin
                    valid[alloc_index1] <= 1'b1;
                    ready[alloc_index1] <= 1'b0;
                    stored_tag[alloc_index1] <= alloc_rob_tag1_i;
                end
            end
            if (!flush_i && req_fire) begin
                ready[req_index] <= 1'b1;
                stored_tag[req_index] <= req_rob_tag_i;
                addr[req_index] <= req_addr_i;
                data[req_index] <= req_data_i;
                op[req_index] <= req_op_i;
            end
        end
    end

endmodule
