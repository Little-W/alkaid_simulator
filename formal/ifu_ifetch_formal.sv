`default_nettype none

`include "defines.svh"

module ifu_ifetch_formal;
    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg jump_flag_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] jump_addr_i;
    (* anyseq *) reg fast_redirect_fire_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] fast_redirect_next_addr_i;
    (* anyseq *) reg stall_pc_i;
    (* anyseq *) reg axi_arready_i;
    reg f_past_valid = 1'b0;

    initial assume(!rst_n);

    wire [`INST_ADDR_WIDTH-1:0] pc_o;
    wire pc_misaligned_o;

    ifu_ifetch #(.ENABLE_C(1'b0)) dut (
        .clk(clk), .rst_n(rst_n), .jump_flag_i(jump_flag_i), .jump_addr_i(jump_addr_i),
        .fast_redirect_fire_i(fast_redirect_fire_i),
        .fast_redirect_next_addr_i(fast_redirect_next_addr_i), .stall_pc_i(stall_pc_i),
        .axi_arready_i(axi_arready_i), .pc_o(pc_o), .pc_misaligned_o(pc_misaligned_o)
    );

    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_valid)
            assume(rst_n);
        if (f_past_valid) begin
            if (!$past(rst_n))
                assert(pc_o == `PC_RESET_ADDR);
            else if ($past(fast_redirect_fire_i))
                assert(pc_o == $past(fast_redirect_next_addr_i));
            else if ($past(jump_flag_i == `JumpEnable))
                assert(pc_o == $past(jump_addr_i));
            else if ($past(stall_pc_i || !axi_arready_i))
                assert(pc_o == $past(pc_o));
            else
                assert(pc_o == $past(pc_o) + `INST_ADDR_WIDTH'd4);
        end

        assert(pc_misaligned_o == (|pc_o[1:0]));

        cover(f_past_valid && $past(rst_n) && $past(fast_redirect_fire_i));
        cover(f_past_valid && $past(rst_n) && !($past(fast_redirect_fire_i)) &&
              $past(jump_flag_i == `JumpEnable));
        cover(f_past_valid && $past(rst_n) && $past(stall_pc_i));
        cover(f_past_valid && $past(rst_n) && !$past(axi_arready_i));
    end
endmodule

`default_nettype wire
