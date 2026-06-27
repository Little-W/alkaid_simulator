`include "defines.svh"

module ifu_c_stream (
    input  wire                        clk,
    input  wire                        rst_n,
    input  wire                        flush_i,
    input  wire                        stall_i,
    input  wire [`INST_DATA_WIDTH-1:0] fetch_inst_i,
    input  wire [`INST_ADDR_WIDTH-1:0] fetch_addr_i,
    input  wire                        fetch_valid_i,
    output wire                        fetch_stall_o,
    output wire [`INST_DATA_WIDTH-1:0] inst_o,
    output wire [`INST_ADDR_WIDTH-1:0] inst_addr_o,
    output wire                        inst_len_2_o,
    output wire                        inst_valid_o
);
    reg                        upper_valid;
    reg [15:0]                 upper_half;
    reg [`INST_ADDR_WIDTH-1:0] upper_pc;

    wire pending_is_32 = upper_half[1:0] == 2'b11;
    wire fetch_starts_upper = fetch_addr_i[1];
    wire [15:0] fetch_low_half = fetch_inst_i[15:0];
    wire [15:0] fetch_high_half = fetch_inst_i[31:16];
    wire fetch_low_is_32 = fetch_low_half[1:0] == 2'b11;
    wire fetch_high_is_32 = fetch_high_half[1:0] == 2'b11;

    wire [31:0] pending_full_inst = {fetch_low_half, upper_half};
    wire [31:0] direct_full_inst = fetch_inst_i;

    wire [31:0] pending_compressed_inst = {16'b0, upper_half};
    wire [31:0] fetch_upper_compressed_inst = {16'b0, fetch_high_half};
    wire [31:0] fetch_low_compressed_inst = {16'b0, fetch_low_half};

    wire output_pending_compressed =
        upper_valid && !pending_is_32;
    wire output_pending_full =
        upper_valid && pending_is_32 && fetch_valid_i;
    wire output_fetch_upper_compressed =
        !upper_valid && fetch_valid_i && fetch_starts_upper && !fetch_high_is_32;
    wire output_fetch_low_compressed =
        !upper_valid && fetch_valid_i && !fetch_starts_upper && !fetch_low_is_32;
    wire output_fetch_low_full =
        !upper_valid && fetch_valid_i && !fetch_starts_upper && fetch_low_is_32;

    assign inst_valid_o =
        !stall_i &&
        (output_pending_compressed || output_pending_full ||
         output_fetch_upper_compressed || output_fetch_low_compressed ||
         output_fetch_low_full);

    assign inst_o =
        output_pending_full ? pending_full_inst :
        output_fetch_low_full ? direct_full_inst :
        output_pending_compressed ? pending_compressed_inst :
        output_fetch_upper_compressed ? fetch_upper_compressed_inst :
        fetch_low_compressed_inst;

    assign inst_addr_o =
        upper_valid ? upper_pc :
        fetch_addr_i;

    assign inst_len_2_o =
        output_pending_compressed || output_fetch_upper_compressed ||
        output_fetch_low_compressed;

    // Hold the AXI-word side while emitting a buffered 16-bit instruction or
    // while the downstream IF/ID pipe is stalled. A pending 32-bit instruction
    // intentionally allows the next fetch word to arrive so it can be joined.
    assign fetch_stall_o =
        stall_i ||
        (upper_valid && !pending_is_32);

    wire accept_fetch = fetch_valid_i && !fetch_stall_o;
    wire save_upper_from_low_compressed =
        accept_fetch && !upper_valid && !fetch_starts_upper && !fetch_low_is_32;
    wire save_upper_from_upper_full =
        accept_fetch && !upper_valid && fetch_starts_upper && fetch_high_is_32;
    wire save_upper_from_pending_full =
        accept_fetch && upper_valid && pending_is_32;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            upper_valid <= 1'b0;
        end else if (flush_i) begin
            upper_valid <= 1'b0;
        end else if (!stall_i) begin
            if (output_pending_compressed) begin
                upper_valid <= 1'b0;
            end else if (save_upper_from_low_compressed) begin
                upper_valid <= 1'b1;
            end else if (save_upper_from_upper_full) begin
                upper_valid <= 1'b1;
            end else if (save_upper_from_pending_full) begin
                upper_valid <= 1'b1;
            end else if (output_fetch_low_full || output_fetch_upper_compressed) begin
                upper_valid <= 1'b0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!stall_i) begin
            if (save_upper_from_low_compressed) begin
                upper_half <= fetch_high_half;
                upper_pc <= fetch_addr_i + `INST_ADDR_WIDTH'd2;
            end else if (save_upper_from_upper_full) begin
                upper_half <= fetch_high_half;
                upper_pc <= fetch_addr_i;
            end else if (save_upper_from_pending_full) begin
                upper_half <= fetch_high_half;
                upper_pc <= upper_pc + `INST_ADDR_WIDTH'd4;
            end
        end
    end
endmodule
