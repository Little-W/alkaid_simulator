`timescale 1ns/1ps

module fetch_meta_flags_codec_equiv_tb;
    logic clk = 1'b0;
    logic addr_push_i;
    logic addr_push_ptr_i;
    logic addr_rd_ptr_i;
    logic inst_push_i;
    logic inst_wr_ptr_i;
    logic inst_rd_ptr_i;
    logic inst_empty_i;
    logic [2:0] live_flags_i;
    logic [2:0] raw_addr0_q;
    logic [2:0] raw_addr1_q;
    logic [2:0] raw_inst0_q;
    logic [2:0] raw_inst1_q;
    logic [2:0] coded_addr0_q;
    logic [2:0] coded_addr1_q;
    logic [2:0] coded_inst0_q;
    logic [2:0] coded_inst1_q;
    logic [2:0] raw_addr_read;
    logic [2:0] raw_inst_read;
    logic [2:0] coded_addr_read;
    logic [2:0] coded_inst_read;
    wire [2:0] raw_selected = inst_empty_i ? raw_addr_read : raw_inst_read;
    wire [2:0] coded_selected = inst_empty_i ? coded_addr_read :
                                               coded_inst_read;
    integer pass_count;
    integer fail_count;
    integer value_index;
    integer addr_rd_state;
    integer inst_rd_state;
    integer empty_state;

    always #1 clk = ~clk;

    function automatic logic [2:0] codec(input logic [2:0] flags_i);
        begin
            case (flags_i)
                3'b000: codec = 3'b000;
                3'b001: codec = 3'b001;
                3'b010: codec = 3'b110;
                3'b011: codec = 3'b111;
                3'b100: codec = 3'b100;
                3'b101: codec = 3'b101;
                3'b110: codec = 3'b010;
                3'b111: codec = 3'b011;
                default: codec = flags_i;
            endcase
        end
    endfunction

    function automatic logic four_state(input integer state);
        begin
            case (state)
                0: four_state = 1'b0;
                1: four_state = 1'b1;
                2: four_state = 1'bx;
                default: four_state = 1'bz;
            endcase
        end
    endfunction

    function automatic logic [2:0] flags_from_index(input integer index);
        begin
            flags_from_index[0] = four_state(index % 4);
            flags_from_index[1] = four_state((index / 4) % 4);
            flags_from_index[2] = four_state((index / 16) % 4);
        end
    endfunction

    always_comb begin
        case (addr_rd_ptr_i)
            1'b0: begin
                raw_addr_read = raw_addr0_q;
                coded_addr_read = codec(coded_addr0_q);
            end
            1'b1: begin
                raw_addr_read = raw_addr1_q;
                coded_addr_read = codec(coded_addr1_q);
            end
            default: begin
                raw_addr_read = 3'bxxx;
                coded_addr_read = codec(3'bxxx);
            end
        endcase
        case (inst_rd_ptr_i)
            1'b0: begin
                raw_inst_read = raw_inst0_q;
                coded_inst_read = codec(coded_inst0_q);
            end
            1'b1: begin
                raw_inst_read = raw_inst1_q;
                coded_inst_read = codec(coded_inst1_q);
            end
            default: begin
                raw_inst_read = 3'bxxx;
                coded_inst_read = codec(3'bxxx);
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (addr_push_i) begin
            case (addr_push_ptr_i)
                1'b0: begin
                    raw_addr0_q <= live_flags_i;
                    coded_addr0_q <= codec(live_flags_i);
                end
                1'b1: begin
                    raw_addr1_q <= live_flags_i;
                    coded_addr1_q <= codec(live_flags_i);
                end
                default: begin
                end
            endcase
        end
        if (inst_push_i) begin
            case (inst_wr_ptr_i)
                1'b0: begin
                    raw_inst0_q <= raw_addr_read;
                    coded_inst0_q <=
                        (addr_rd_ptr_i === 1'b0) ? coded_addr0_q :
                        (addr_rd_ptr_i === 1'b1) ? coded_addr1_q : 3'bxxx;
                end
                1'b1: begin
                    raw_inst1_q <= raw_addr_read;
                    coded_inst1_q <=
                        (addr_rd_ptr_i === 1'b0) ? coded_addr0_q :
                        (addr_rd_ptr_i === 1'b1) ? coded_addr1_q : 3'bxxx;
                end
                default: begin
                end
            endcase
        end
    end

    task automatic check_equal(
        input logic [2:0] expected,
        input logic [2:0] actual,
        input [8*20-1:0] field_name
    );
        begin
            if (expected !== actual) begin
                fail_count = fail_count + 1;
                if (fail_count <= 8) begin
                    $display("CODEC_MISMATCH field=%0s expected=%b actual=%b time=%0t",
                             field_name, expected, actual, $time);
                end
            end else begin
                pass_count = pass_count + 1;
            end
        end
    endtask

    task automatic check_state;
        begin
            check_equal(raw_addr0_q, codec(coded_addr0_q), "addr0");
            check_equal(raw_addr1_q, codec(coded_addr1_q), "addr1");
            check_equal(raw_inst0_q, codec(coded_inst0_q), "inst0");
            check_equal(raw_inst1_q, codec(coded_inst1_q), "inst1");
            check_equal(raw_selected, coded_selected, "selected");
        end
    endtask

    task automatic step(
        input logic next_addr_push,
        input logic next_addr_push_ptr,
        input logic next_addr_rd_ptr,
        input logic next_inst_push,
        input logic next_inst_wr_ptr,
        input logic next_inst_rd_ptr,
        input logic next_inst_empty,
        input logic [2:0] next_live_flags
    );
        begin
            @(negedge clk);
            addr_push_i = next_addr_push;
            addr_push_ptr_i = next_addr_push_ptr;
            addr_rd_ptr_i = next_addr_rd_ptr;
            inst_push_i = next_inst_push;
            inst_wr_ptr_i = next_inst_wr_ptr;
            inst_rd_ptr_i = next_inst_rd_ptr;
            inst_empty_i = next_inst_empty;
            live_flags_i = next_live_flags;
            @(posedge clk);
            #1;
            check_state();
        end
    endtask

    initial begin
        addr_push_i = 1'b0;
        addr_push_ptr_i = 1'b0;
        addr_rd_ptr_i = 1'b0;
        inst_push_i = 1'b0;
        inst_wr_ptr_i = 1'b0;
        inst_rd_ptr_i = 1'b0;
        inst_empty_i = 1'b1;
        live_flags_i = 3'b000;
        pass_count = 0;
        fail_count = 0;

        for (value_index = 0; value_index < 64;
             value_index = value_index + 1) begin
            check_equal(flags_from_index(value_index),
                        codec(codec(flags_from_index(value_index))),
                        "codec_inverse");
            step(1'b1, value_index[0], 1'b0,
                 1'b0, 1'b0, 1'b0, 1'b1,
                 flags_from_index(value_index));
            step(1'b0, 1'b0, value_index[0],
                 1'b1, value_index[1], 1'b0, 1'b1,
                 flags_from_index(value_index));
        end

        for (addr_rd_state = 0; addr_rd_state < 4;
             addr_rd_state = addr_rd_state + 1) begin
            for (inst_rd_state = 0; inst_rd_state < 4;
                 inst_rd_state = inst_rd_state + 1) begin
                for (empty_state = 0; empty_state < 4;
                     empty_state = empty_state + 1) begin
                    step(1'bx, 1'bz, four_state(addr_rd_state),
                         1'bz, 1'bx, four_state(inst_rd_state),
                         four_state(empty_state),
                         flags_from_index(addr_rd_state * 16 +
                                          inst_rd_state * 4 + empty_state));
                end
            end
        end

        if (fail_count != 0) begin
            $fatal(1, "CODEC_EQUIV_FAIL pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
        $display("CODEC_EQUIV_PASS pass=%0d fail=%0d",
                 pass_count, fail_count);
        $finish;
    end
endmodule
