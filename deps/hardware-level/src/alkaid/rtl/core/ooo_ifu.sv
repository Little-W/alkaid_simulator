/*
 The MIT License (MIT)

 Copyright (c) 2026 Alkaid contributors
*/

`include "defines.svh"

module ooo_ifu (
    input wire clk,
    input wire rst_n,
    input wire flush_i,
    input wire jump_flag_i,
    input wire [`INST_ADDR_WIDTH-1:0] jump_addr_i,
    input wire invalidate_i,
    input wire output_ready_i,
    input wire branch_update_valid0_i,
    input wire [`INST_ADDR_WIDTH-1:0] branch_update_pc0_i,
    input wire branch_update_taken0_i,
    input wire branch_update_valid1_i,
    input wire [`INST_ADDR_WIDTH-1:0] branch_update_pc1_i,
    input wire branch_update_taken1_i,

    output wire output_valid0_o,
    output wire [`INST_DATA_WIDTH-1:0] output_inst0_o,
    output wire [`INST_ADDR_WIDTH-1:0] output_pc0_o,
    output wire output_pred_branch0_o,
    output wire output_valid1_o,
    output wire [`INST_DATA_WIDTH-1:0] output_inst1_o,
    output wire [`INST_ADDR_WIDTH-1:0] output_pc1_o,
    output wire output_pred_branch1_o,
    output wire read_resp_error_o,

    output wire [`INST_ADDR_WIDTH-1:0] M_AXI_ARADDR,
    output wire [2:0] M_AXI_ARPROT,
    output wire M_AXI_ARVALID,
    input wire M_AXI_ARREADY,
    input wire [`INST_DATA_WIDTH-1:0] M_AXI_RDATA,
    input wire [1:0] M_AXI_RRESP,
    input wire M_AXI_RVALID,
    output wire M_AXI_RREADY
);

    localparam CACHE_ENTRIES = 1024;
    localparam CACHE_INDEX_WIDTH = 10;
    localparam CACHE_TAG_WIDTH = `INST_ADDR_WIDTH - CACHE_INDEX_WIDTH - 2;
    localparam OUTSTANDING_DEPTH = 8;
    localparam OUTSTANDING_INDEX_WIDTH = 3;
    localparam PREFETCH_BYTES = 64;
    localparam BHT_ENTRIES = 1024;
    localparam BHT_INDEX_WIDTH = 10;

    reg [`INST_DATA_WIDTH-1:0] cache_data [0:CACHE_ENTRIES-1];
    reg [CACHE_TAG_WIDTH-1:0] cache_tag [0:CACHE_ENTRIES-1];
    reg [CACHE_ENTRIES-1:0] cache_valid;

    reg [`INST_ADDR_WIDTH-1:0] fetch_pc;
    reg [`INST_ADDR_WIDTH-1:0] prefetch_pc;
    reg [`INST_ADDR_WIDTH-1:0] outstanding_addr [0:OUTSTANDING_DEPTH-1];
    reg [OUTSTANDING_DEPTH-1:0] outstanding_valid;
    reg [OUTSTANDING_DEPTH-1:0] outstanding_discard;
    reg [OUTSTANDING_INDEX_WIDTH-1:0] outstanding_head;
    reg [OUTSTANDING_INDEX_WIDTH-1:0] outstanding_tail;
    reg [OUTSTANDING_INDEX_WIDTH:0] outstanding_count;
    reg read_resp_error;
    reg [1:0] branch_history [0:BHT_ENTRIES-1];
    reg [BHT_ENTRIES-1:0] branch_history_valid;

    wire [`INST_ADDR_WIDTH-1:0] pc1 = fetch_pc + 4;
    wire [CACHE_INDEX_WIDTH-1:0] index0 =
        fetch_pc[CACHE_INDEX_WIDTH+1:2];
    wire [CACHE_INDEX_WIDTH-1:0] index1 =
        pc1[CACHE_INDEX_WIDTH+1:2];
    wire [BHT_INDEX_WIDTH-1:0] bht_index0 =
        fetch_pc[BHT_INDEX_WIDTH+1:2];
    wire [BHT_INDEX_WIDTH-1:0] bht_index1 =
        pc1[BHT_INDEX_WIDTH+1:2];
    wire [CACHE_TAG_WIDTH-1:0] tag0 =
        fetch_pc[`INST_ADDR_WIDTH-1:CACHE_INDEX_WIDTH+2];
    wire [CACHE_TAG_WIDTH-1:0] tag1 =
        pc1[`INST_ADDR_WIDTH-1:CACHE_INDEX_WIDTH+2];
    wire hit0 = cache_valid[index0] && (cache_tag[index0] == tag0);
    wire hit1 = cache_valid[index1] && (cache_tag[index1] == tag1);
    wire [`INST_DATA_WIDTH-1:0] inst0 = cache_data[index0];
    wire [`INST_DATA_WIDTH-1:0] inst1 = cache_data[index1];

    function automatic is_backward_branch;
        input [`INST_DATA_WIDTH-1:0] inst;
        begin
            is_backward_branch = (inst[6:0] == 7'b1100011) && inst[31];
        end
    endfunction

    function automatic is_branch;
        input [`INST_DATA_WIDTH-1:0] inst;
        begin
            is_branch = (inst[6:0] == 7'b1100011);
        end
    endfunction

    function automatic [1:0] update_counter;
        input [1:0] counter;
        input taken;
        begin
            if (taken) begin
                update_counter = (counter == 2'b11) ? counter :
                                 counter + 1'b1;
            end else begin
                update_counter = (counter == 2'b00) ? counter :
                                 counter - 1'b1;
            end
        end
    endfunction

    function automatic is_jal;
        input [`INST_DATA_WIDTH-1:0] inst;
        begin
            is_jal = (inst[6:0] == 7'b1101111);
        end
    endfunction

    function automatic [`INST_ADDR_WIDTH-1:0] predicted_target;
        input [`INST_ADDR_WIDTH-1:0] pc;
        input [`INST_DATA_WIDTH-1:0] inst;
        reg [`INST_ADDR_WIDTH-1:0] b_imm;
        reg [`INST_ADDR_WIDTH-1:0] j_imm;
        begin
            b_imm = {{20{inst[31]}}, inst[7], inst[30:25],
                     inst[11:8], 1'b0};
            j_imm = {{12{inst[31]}}, inst[19:12], inst[20],
                     inst[30:21], 1'b0};
            predicted_target = pc + (is_jal(inst) ? j_imm : b_imm);
        end
    endfunction

    wire [BHT_INDEX_WIDTH-1:0] branch_update_index0 =
        branch_update_pc0_i[BHT_INDEX_WIDTH+1:2];
    wire [BHT_INDEX_WIDTH-1:0] branch_update_index1 =
        branch_update_pc1_i[BHT_INDEX_WIDTH+1:2];
    wire [1:0] branch_update_base0 =
        branch_history_valid[branch_update_index0] ?
        branch_history[branch_update_index0] : 2'b01;
    wire [1:0] branch_update_value0 =
        update_counter(branch_update_base0, branch_update_taken0_i);
    wire [1:0] branch_update_base1 =
        (branch_update_valid0_i &&
         (branch_update_index0 == branch_update_index1)) ?
        branch_update_value0 :
        (branch_history_valid[branch_update_index1] ?
         branch_history[branch_update_index1] : 2'b01);
    wire [1:0] branch_update_value1 =
        update_counter(branch_update_base1, branch_update_taken1_i);

    wire pred_branch0 = hit0 && is_branch(inst0) &&
        (branch_history_valid[bht_index0] ? branch_history[bht_index0][1] :
         is_backward_branch(inst0));
    wire pred_taken0 = pred_branch0 || (hit0 && is_jal(inst0));
    wire pred_branch1 = hit1 && is_branch(inst1) &&
        (branch_history_valid[bht_index1] ? branch_history[bht_index1][1] :
         is_backward_branch(inst1));
    wire pred_taken1 = pred_branch1 || (hit1 && is_jal(inst1));

    assign output_valid0_o = hit0 && !flush_i && !jump_flag_i;
    assign output_valid1_o = output_valid0_o && hit1 && !pred_taken0;
    assign output_inst0_o = output_valid0_o ? inst0 : `INST_NOP;
    assign output_inst1_o = output_valid1_o ? inst1 : `INST_NOP;
    assign output_pc0_o = fetch_pc;
    assign output_pc1_o = pc1;
    assign output_pred_branch0_o = output_valid0_o && pred_branch0;
    assign output_pred_branch1_o = output_valid1_o && pred_branch1;

    wire output_fire = output_valid0_o && output_ready_i;
    wire [`INST_ADDR_WIDTH-1:0] sequential_next_pc =
        output_valid1_o ? (fetch_pc + 8) : (fetch_pc + 4);
    wire [`INST_ADDR_WIDTH-1:0] predicted_next_pc =
        pred_taken0 ? predicted_target(fetch_pc, inst0) :
        (output_valid1_o && pred_taken1) ? predicted_target(pc1, inst1) :
        sequential_next_pc;
    wire predicted_redirect = output_fire &&
        (pred_taken0 || (output_valid1_o && pred_taken1));

    wire prefetch_behind = (prefetch_pc < fetch_pc);
    wire [`INST_ADDR_WIDTH-1:0] active_prefetch_pc =
        prefetch_behind ? fetch_pc : prefetch_pc;
    wire [CACHE_INDEX_WIDTH-1:0] prefetch_index =
        active_prefetch_pc[CACHE_INDEX_WIDTH+1:2];
    wire [CACHE_TAG_WIDTH-1:0] prefetch_tag =
        active_prefetch_pc[`INST_ADDR_WIDTH-1:CACHE_INDEX_WIDTH+2];
    wire prefetch_hit = cache_valid[prefetch_index] &&
                        (cache_tag[prefetch_index] == prefetch_tag);
    reg prefetch_outstanding;
    integer scan_i;
    always @(*) begin
        prefetch_outstanding = 1'b0;
        for (scan_i = 0; scan_i < OUTSTANDING_DEPTH;
             scan_i = scan_i + 1) begin
            if (outstanding_valid[scan_i] &&
                (outstanding_addr[scan_i] == active_prefetch_pc)) begin
                prefetch_outstanding = 1'b1;
            end
        end
    end

    wire prefetch_in_window =
        prefetch_behind ||
        ((active_prefetch_pc - fetch_pc) < PREFETCH_BYTES);
    wire request_fire = M_AXI_ARVALID && M_AXI_ARREADY;
    wire response_fire = M_AXI_RVALID && M_AXI_RREADY;
    wire [`INST_ADDR_WIDTH-1:0] response_addr =
        outstanding_addr[outstanding_head];
    wire [CACHE_INDEX_WIDTH-1:0] response_index =
        response_addr[CACHE_INDEX_WIDTH+1:2];

    assign M_AXI_ARADDR = active_prefetch_pc;
    assign M_AXI_ARPROT = 3'b0;
    assign M_AXI_ARVALID = !flush_i && !jump_flag_i && !invalidate_i &&
                           prefetch_in_window &&
                           !prefetch_hit && !prefetch_outstanding &&
                           (outstanding_count < OUTSTANDING_DEPTH);
    assign M_AXI_RREADY = (outstanding_count != 0);
    assign read_resp_error_o = read_resp_error;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fetch_pc <= `PC_RESET_ADDR;
            prefetch_pc <= `PC_RESET_ADDR;
            outstanding_valid <= {OUTSTANDING_DEPTH{1'b0}};
            outstanding_discard <= {OUTSTANDING_DEPTH{1'b0}};
            outstanding_head <= 0;
            outstanding_tail <= 0;
            outstanding_count <= 0;
            read_resp_error <= 1'b0;
            cache_valid <= {CACHE_ENTRIES{1'b0}};
            branch_history_valid <= {BHT_ENTRIES{1'b0}};
        end else begin
            if (branch_update_valid0_i) begin
                branch_history[branch_update_index0] <= branch_update_value0;
                branch_history_valid[branch_update_index0] <= 1'b1;
            end
            if (branch_update_valid1_i) begin
                branch_history[branch_update_index1] <= branch_update_value1;
                branch_history_valid[branch_update_index1] <= 1'b1;
            end

            if (invalidate_i) begin
                cache_valid <= {CACHE_ENTRIES{1'b0}};
                outstanding_discard <= outstanding_valid;
            end

            if (jump_flag_i) begin
                fetch_pc <= jump_addr_i;
            end else if (output_fire) begin
                fetch_pc <= predicted_next_pc;
            end

            if (jump_flag_i) begin
                prefetch_pc <= jump_addr_i;
            end else if (invalidate_i) begin
                prefetch_pc <= fetch_pc;
            end else if (predicted_redirect) begin
                prefetch_pc <= predicted_next_pc;
            end else if (prefetch_in_window &&
                         (prefetch_hit || prefetch_outstanding ||
                          request_fire)) begin
                prefetch_pc <= active_prefetch_pc + 4;
            end

            if (request_fire) begin
                outstanding_addr[outstanding_tail] <= active_prefetch_pc;
                outstanding_valid[outstanding_tail] <= 1'b1;
                outstanding_discard[outstanding_tail] <= 1'b0;
                outstanding_tail <= outstanding_tail + 1'b1;
            end
            if (response_fire) begin
                outstanding_valid[outstanding_head] <= 1'b0;
                outstanding_discard[outstanding_head] <= 1'b0;
                outstanding_head <= outstanding_head + 1'b1;
                if (!invalidate_i && !outstanding_discard[outstanding_head] &&
                    !M_AXI_RRESP[1]) begin
                    cache_data[response_index] <= M_AXI_RDATA;
                    cache_tag[response_index] <=
                        response_addr[`INST_ADDR_WIDTH-1:CACHE_INDEX_WIDTH+2];
                    cache_valid[response_index] <= 1'b1;
                end else begin
                    read_resp_error <= 1'b1;
                end
            end

            case ({request_fire, response_fire})
                2'b10: outstanding_count <= outstanding_count + 1'b1;
                2'b01: outstanding_count <= outstanding_count - 1'b1;
                default: outstanding_count <= outstanding_count;
            endcase
        end
    end

endmodule
