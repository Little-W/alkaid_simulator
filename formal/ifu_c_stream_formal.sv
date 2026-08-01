`default_nettype none

`include "defines.svh"

module ifu_c_stream_formal;
    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg flush_i;
    (* anyseq *) reg stall_i;
    (* anyseq *) reg [`INST_DATA_WIDTH-1:0] fetch_inst_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] fetch_addr_i;
    (* anyseq *) reg fetch_valid_i;

    wire fetch_stall_o;
    wire [`INST_DATA_WIDTH-1:0] inst_o;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr_o;
    wire inst_len_2_o;
    wire inst_valid_o;

    ifu_c_stream dut (
        .clk(clk),
        .rst_n(rst_n),
        .flush_i(flush_i),
        .stall_i(stall_i),
        .fetch_inst_i(fetch_inst_i),
        .fetch_addr_i(fetch_addr_i),
        .fetch_valid_i(fetch_valid_i),
        .fetch_stall_o(fetch_stall_o),
        .inst_o(inst_o),
        .inst_addr_o(inst_addr_o),
        .inst_len_2_o(inst_len_2_o),
        .inst_valid_o(inst_valid_o)
    );

    reg f_past_valid = 1'b0;
    reg model_upper_valid = 1'b0;
    reg [15:0] model_upper_half;
    reg [`INST_ADDR_WIDTH-1:0] model_upper_pc;

    wire model_pending_is_32 = model_upper_half[1:0] == 2'b11;
    wire fetch_starts_upper = fetch_addr_i[1];
    wire [15:0] fetch_low_half = fetch_inst_i[15:0];
    wire [15:0] fetch_high_half = fetch_inst_i[31:16];
    wire fetch_low_is_32 = fetch_low_half[1:0] == 2'b11;
    wire fetch_high_is_32 = fetch_high_half[1:0] == 2'b11;

    wire output_pending_compressed =
        model_upper_valid && !model_pending_is_32;
    wire output_pending_full =
        model_upper_valid && model_pending_is_32 && fetch_valid_i;
    wire output_fetch_upper_compressed =
        !model_upper_valid && fetch_valid_i && fetch_starts_upper && !fetch_high_is_32;
    wire output_fetch_low_compressed =
        !model_upper_valid && fetch_valid_i && !fetch_starts_upper && !fetch_low_is_32;
    wire output_fetch_low_full =
        !model_upper_valid && fetch_valid_i && !fetch_starts_upper && fetch_low_is_32;

    wire expected_inst_valid =
        !stall_i &&
        (output_pending_compressed || output_pending_full ||
         output_fetch_upper_compressed || output_fetch_low_compressed ||
         output_fetch_low_full);
    wire [`INST_DATA_WIDTH-1:0] expected_inst =
        output_pending_full ? {fetch_low_half, model_upper_half} :
        output_fetch_low_full ? fetch_inst_i :
        output_pending_compressed ? {16'b0, model_upper_half} :
        output_fetch_upper_compressed ? {16'b0, fetch_high_half} :
        {16'b0, fetch_low_half};
    wire [`INST_ADDR_WIDTH-1:0] expected_addr =
        model_upper_valid ? model_upper_pc : fetch_addr_i;
    wire expected_len_2 =
        output_pending_compressed || output_fetch_upper_compressed ||
        output_fetch_low_compressed;
    wire expected_fetch_stall =
        stall_i || (model_upper_valid && !model_pending_is_32);

    wire accept_fetch = fetch_valid_i && !expected_fetch_stall;
    wire save_upper_from_low_compressed =
        accept_fetch && !model_upper_valid && !fetch_starts_upper && !fetch_low_is_32;
    wire save_upper_from_upper_full =
        accept_fetch && !model_upper_valid && fetch_starts_upper && fetch_high_is_32;
    wire save_upper_from_pending_full =
        accept_fetch && model_upper_valid && model_pending_is_32;

    initial assume(!rst_n);

    always_ff @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_valid) begin
            assume(rst_n);
        end

        if (f_past_valid) begin
            assert(fetch_stall_o == expected_fetch_stall);
            assert(inst_valid_o == expected_inst_valid);
            assert(inst_o == expected_inst);
            assert(inst_addr_o == expected_addr);
            assert(inst_len_2_o == expected_len_2);
            if (stall_i) begin
                assert(!inst_valid_o);
                assert(fetch_stall_o);
            end
        end

        cover(f_past_valid && output_fetch_low_full && inst_valid_o);
        cover(f_past_valid && output_fetch_low_compressed && inst_valid_o);
        cover(f_past_valid && output_fetch_upper_compressed && inst_valid_o);
        cover(f_past_valid && output_pending_compressed && inst_valid_o);
        cover(f_past_valid && output_pending_full && inst_valid_o);
        cover(f_past_valid && flush_i && model_upper_valid);
        cover(f_past_valid && stall_i && fetch_stall_o);

        if (!rst_n || flush_i) begin
            model_upper_valid <= 1'b0;
        end else if (!stall_i) begin
            if (output_pending_compressed) begin
                model_upper_valid <= 1'b0;
            end else if (save_upper_from_low_compressed) begin
                model_upper_valid <= 1'b1;
            end else if (save_upper_from_upper_full) begin
                model_upper_valid <= 1'b1;
            end else if (save_upper_from_pending_full) begin
                model_upper_valid <= 1'b1;
            end else if (output_fetch_low_full || output_fetch_upper_compressed) begin
                model_upper_valid <= 1'b0;
            end
        end

        if (!stall_i) begin
            if (save_upper_from_low_compressed) begin
                model_upper_half <= fetch_high_half;
                model_upper_pc <= fetch_addr_i + `INST_ADDR_WIDTH'd2;
            end else if (save_upper_from_upper_full) begin
                model_upper_half <= fetch_high_half;
                model_upper_pc <= fetch_addr_i;
            end else if (save_upper_from_pending_full) begin
                model_upper_half <= fetch_high_half;
                model_upper_pc <= model_upper_pc + `INST_ADDR_WIDTH'd4;
            end
        end
    end
endmodule

`default_nettype wire
