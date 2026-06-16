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
    output wire commit_done_o,
    output wire [`OOO_ROB_TAG_WIDTH-1:0] commit_done_rob_tag_o,
    output wire busy_o,

    input wire load_query_valid_i,
    input wire [`OOO_ROB_TAG_WIDTH-1:0] load_query_rob_tag_i,
    input wire [`REG_DATA_WIDTH-1:0] load_query_addr_i,
    input wire [4:0] load_query_op_i,
    output reg load_query_safe_o,
    output reg [3:0] load_query_forward_mask_o,
    output reg [31:0] load_query_forward_data_o,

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

    localparam RESP_ENTRIES = 4;
    localparam RESP_INDEX_WIDTH = 2;
    localparam RESP_COUNT_WIDTH = 3;

    reg [`OOO_ROB_ENTRIES-1:0] valid;
    reg [`OOO_ROB_ENTRIES-1:0] ready;
    reg [`OOO_ROB_ENTRIES-1:0] issued;
    reg [`OOO_ROB_ENTRIES-1:0] responded;
    reg [`OOO_ROB_TAG_WIDTH-1:0] stored_tag [0:`OOO_ROB_ENTRIES-1];
    reg [`REG_DATA_WIDTH-1:0] addr [0:`OOO_ROB_ENTRIES-1];
    reg [`REG_DATA_WIDTH-1:0] data [0:`OOO_ROB_ENTRIES-1];
    reg [2:0] op [0:`OOO_ROB_ENTRIES-1];

    // Only one write beat is presented at a time. Completed beats wait for B
    // responses in this FIFO, allowing the next committed store to drain.
    reg active_valid;
    reg [`OOO_ROB_TAG_WIDTH-1:0] active_tag;
    reg [`REG_DATA_WIDTH-1:0] active_addr;
    reg [63:0] active_data_window;
    reg [7:0] active_byte_mask;
    reg active_second;
    reg aw_sent;
    reg w_sent;

    reg [`OOO_ROB_TAG_WIDTH-1:0] resp_tag [0:RESP_ENTRIES-1];
    reg resp_last [0:RESP_ENTRIES-1];
    reg [RESP_INDEX_WIDTH-1:0] resp_head;
    reg [RESP_INDEX_WIDTH-1:0] resp_tail;
    reg [RESP_COUNT_WIDTH-1:0] resp_count;
    reg commit_done_pulse;
    reg [`OOO_ROB_TAG_WIDTH-1:0] commit_done_pulse_tag;
    wire [2:0] state = active_valid ? (active_second ? 3'd3 : 3'd1) :
                       ((resp_count != 0) ? 3'd2 : 3'd0);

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

    wire [3:0] commit_base_mask =
        op[commit_index][2] ? 4'hf :
        op[commit_index][1] ? 4'h3 :
        op[commit_index][0] ? 4'h1 : 4'h0;
    wire [7:0] commit_byte_mask =
        {4'b0, commit_base_mask} << addr[commit_index][1:0];
    wire [63:0] commit_data_window =
        {32'b0, data[commit_index]} <<
        {addr[commit_index][1:0], 3'b000};

    wire can_start_commit = !flush_i && !active_valid &&
                            (resp_count < RESP_ENTRIES) &&
                            commit_valid_i && valid[commit_index] &&
                            ready[commit_index] &&
                            !issued[commit_index] &&
                            (stored_tag[commit_index] == commit_rob_tag_i);
    wire beat_valid = active_valid || can_start_commit;
    wire beat_second = active_valid && active_second;
    wire [`OOO_ROB_TAG_WIDTH-1:0] beat_tag =
        active_valid ? active_tag : commit_rob_tag_i;
    wire [31:0] beat_addr = active_valid ? active_addr : addr[commit_index];
    wire [63:0] beat_data_window =
        active_valid ? active_data_window : commit_data_window;
    wire [7:0] beat_byte_mask =
        active_valid ? active_byte_mask : commit_byte_mask;
    wire beat_cross = (beat_byte_mask[7:4] != 0);
    wire aw_fire = M_AXI_AWVALID && M_AXI_AWREADY;
    wire w_fire = M_AXI_WVALID && M_AXI_WREADY;
    wire beat_complete = beat_valid && (aw_sent || aw_fire) &&
                         (w_sent || w_fire);
    wire beat_last = !beat_cross || beat_second;

    wire response_fire = M_AXI_BVALID && M_AXI_BREADY;
    wire [`OOO_ROB_TAG_WIDTH-1:0] response_tag = resp_tag[resp_head];
    wire response_last = resp_last[resp_head];
    wire [`OOO_ROB_INDEX_WIDTH-1:0] response_index =
        response_tag[`OOO_ROB_INDEX_WIDTH-1:0];
    wire response_pop = response_fire;
    wire response_push = beat_complete;
    wire committed_entry_released =
        commit_valid_i && valid[commit_index] && issued[commit_index] &&
        (stored_tag[commit_index] == commit_rob_tag_i);

    assign req_ready_o = !flush_i;
    assign busy_o = active_valid || (resp_count != 0);
    // Keep completion visible until the ROB advances past the issued store.
    // This prevents an early B response from deleting the forwarding entry
    // before the ROB has sampled the retirement notification.
    assign commit_done_o = commit_done_pulse || committed_entry_released;
    assign commit_done_rob_tag_o =
        commit_done_pulse ? commit_done_pulse_tag : commit_rob_tag_i;
    assign M_AXI_AWADDR = {beat_addr[31:2], 2'b00} +
                          (beat_second ? 32'd4 : 32'd0);
    assign M_AXI_AWPROT = 3'b0;
    assign M_AXI_AWVALID = beat_valid && !aw_sent &&
                           (resp_count < RESP_ENTRIES);
    assign M_AXI_WDATA = beat_second ? beat_data_window[63:32] :
                         beat_data_window[31:0];
    assign M_AXI_WSTRB = beat_second ? beat_byte_mask[7:4] :
                         beat_byte_mask[3:0];
    assign M_AXI_WVALID = beat_valid && !w_sent &&
                          (resp_count < RESP_ENTRIES);
    // A completed AW/W beat enters the metadata FIFO before its B response is
    // accepted. Keeping BREADY registered through resp_count avoids a
    // combinational path from AW/W acceptance back into the slave B channel.
    assign M_AXI_BREADY = (resp_count != 0);

    /* verilator lint_off UNUSEDSIGNAL */
    wire [1:0] unused_bresp = M_AXI_BRESP;
    /* verilator lint_on UNUSEDSIGNAL */

    function automatic [2:0] load_size;
        input [4:0] load_op;
        begin
            load_size = load_op[2] ? 3'd4 :
                        (load_op[1] || load_op[4]) ? 3'd2 : 3'd1;
        end
    endfunction

    function automatic [2:0] store_size;
        input [2:0] store_op;
        begin
            store_size = store_op[2] ? 3'd4 :
                         store_op[1] ? 3'd2 : 3'd1;
        end
    endfunction

    function automatic normal_memory;
        input [31:0] access_addr;
        begin
            normal_memory =
                ((access_addr >= `ITCM_BASE_ADDR) &&
                 (access_addr < (`ITCM_BASE_ADDR + `ITCM_SIZE))) ||
                ((access_addr >= `DTCM_BASE_ADDR) &&
                 (access_addr < (`DTCM_BASE_ADDR + `DTCM_SIZE)));
        end
    endfunction

    integer i;
    integer query_i;
    integer load_byte_i;
    reg [`OOO_ROB_TAG_WIDTH-1:0] query_age;
    reg [`OOO_ROB_TAG_WIDTH-1:0] best_age [0:3];
    reg [31:0] query_byte_addr;
    reg [31:0] store_byte_offset;

    // Produce bytes in load-result order. Each byte independently selects the
    // youngest matching older store, so overlapping stores merge correctly.
    always @(*) begin
        load_query_safe_o = 1'b1;
        load_query_forward_mask_o = 4'b0;
        load_query_forward_data_o = 32'b0;
        query_age = 0;
        query_byte_addr = 0;
        store_byte_offset = 0;
        for (load_byte_i = 0; load_byte_i < 4; load_byte_i = load_byte_i + 1)
            best_age[load_byte_i] = {`OOO_ROB_TAG_WIDTH{1'b1}};

        if (load_query_valid_i) begin
            if (active_valid &&
                (!valid[active_index] ||
                 (stored_tag[active_index] != active_tag)))
                load_query_safe_o = 1'b0;
            for (query_i = 0; query_i < `OOO_ROB_ENTRIES;
                 query_i = query_i + 1) begin
                query_age = load_query_rob_tag_i - stored_tag[query_i];
                if (valid[query_i] && (query_age != 0) &&
                    (query_age <= `OOO_ROB_ENTRIES)) begin
                    if (!ready[query_i]) begin
                        load_query_safe_o = 1'b0;
                    end else if (!normal_memory(load_query_addr_i) ||
                                 !normal_memory(addr[query_i])) begin
                        // MMIO accesses remain strictly ordered behind stores.
                        load_query_safe_o = 1'b0;
                    end else begin
                        for (load_byte_i = 0; load_byte_i < 4;
                             load_byte_i = load_byte_i + 1) begin
                            if (load_byte_i < load_size(load_query_op_i)) begin
                                query_byte_addr =
                                    load_query_addr_i + load_byte_i;
                                store_byte_offset =
                                    query_byte_addr - addr[query_i];
                                if ((query_byte_addr >= addr[query_i]) &&
                                    (store_byte_offset <
                                     store_size(op[query_i])) &&
                                    (query_age < best_age[load_byte_i])) begin
                                    best_age[load_byte_i] = query_age;
                                    load_query_forward_mask_o[load_byte_i] =
                                        1'b1;
                                    load_query_forward_data_o[
                                        load_byte_i * 8 +: 8] =
                                            data[query_i] >>
                                            (store_byte_offset * 8);
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid <= 0;
            ready <= 0;
            issued <= 0;
            responded <= 0;
            active_valid <= 1'b0;
            active_tag <= 0;
            active_addr <= 0;
            active_data_window <= 0;
            active_byte_mask <= 0;
            active_second <= 1'b0;
            aw_sent <= 1'b0;
            w_sent <= 1'b0;
            resp_head <= 0;
            resp_tail <= 0;
            resp_count <= 0;
            commit_done_pulse <= 1'b0;
            commit_done_pulse_tag <= 0;
            for (i = 0; i < `OOO_ROB_ENTRIES; i = i + 1) begin
                stored_tag[i] <= 0;
                addr[i] <= 0;
                data[i] <= 0;
                op[i] <= 0;
            end
            for (i = 0; i < RESP_ENTRIES; i = i + 1) begin
                resp_tag[i] <= 0;
                resp_last[i] <= 1'b0;
            end
        end else begin
            commit_done_pulse <= 1'b0;

            if (beat_valid) begin
                if (aw_fire) aw_sent <= 1'b1;
                if (w_fire) w_sent <= 1'b1;
                if (!active_valid && !beat_complete) begin
                    active_valid <= 1'b1;
                    active_tag <= commit_rob_tag_i;
                    active_addr <= addr[commit_index];
                    active_data_window <= commit_data_window;
                    active_byte_mask <= commit_byte_mask;
                    active_second <= 1'b0;
                end
                if (beat_complete) begin
                    aw_sent <= 1'b0;
                    w_sent <= 1'b0;
                    if (beat_cross && !beat_second) begin
                        active_valid <= 1'b1;
                        active_tag <= beat_tag;
                        active_addr <= beat_addr;
                        active_data_window <= beat_data_window;
                        active_byte_mask <= beat_byte_mask;
                        active_second <= 1'b1;
                    end else begin
                        active_valid <= 1'b0;
                        active_second <= 1'b0;
                        issued[beat_tag[`OOO_ROB_INDEX_WIDTH-1:0]] <= 1'b1;
                        commit_done_pulse <= 1'b1;
                        commit_done_pulse_tag <= beat_tag;
                    end
                end
            end

            if (response_push) begin
                resp_tag[resp_tail] <= beat_tag;
                resp_last[resp_tail] <= beat_last;
                resp_tail <= resp_tail + 1'b1;
            end
            if (response_pop)
                resp_head <= resp_head + 1'b1;
            case ({response_push, response_pop})
                2'b10: resp_count <= resp_count + 1'b1;
                2'b01: resp_count <= resp_count - 1'b1;
                default: resp_count <= resp_count;
            endcase

            if (response_fire && response_last &&
                valid[response_index] &&
                (stored_tag[response_index] == response_tag))
                responded[response_index] <= 1'b1;

            if (flush_i) begin
                valid <= 0;
                ready <= 0;
                issued <= 0;
                responded <= 0;
            end else begin
                for (i = 0; i < `OOO_ROB_ENTRIES; i = i + 1) begin
                    if (valid[i] && issued[i] && responded[i] &&
                        !(commit_valid_i &&
                          (stored_tag[i] == commit_rob_tag_i))) begin
                        valid[i] <= 1'b0;
                        ready[i] <= 1'b0;
                        issued[i] <= 1'b0;
                        responded[i] <= 1'b0;
                    end
                end
                if (alloc_accept_i && alloc_valid0_i) begin
                    valid[alloc_index0] <= 1'b1;
                    ready[alloc_index0] <= 1'b0;
                    issued[alloc_index0] <= 1'b0;
                    responded[alloc_index0] <= 1'b0;
                    stored_tag[alloc_index0] <= alloc_rob_tag0_i;
                end
                if (alloc_accept_i && alloc_valid1_i) begin
                    valid[alloc_index1] <= 1'b1;
                    ready[alloc_index1] <= 1'b0;
                    issued[alloc_index1] <= 1'b0;
                    responded[alloc_index1] <= 1'b0;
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
