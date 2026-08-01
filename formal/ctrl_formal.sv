`default_nettype none

`include "defines.svh"

module ctrl_formal;
    (* anyseq *) reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg jump_flag_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] jump_addr_i;
    (* anyseq *) reg stall_flag_ex_i;
    (* anyseq *) reg atom_opt_busy_i;
    (* anyseq *) reg flush_flag_clint_i;
    (* anyseq *) reg stall_flag_hdu_i;
    (* anyseq *) reg stall_flag_irs_i;

    wire [`CU_BUS_WIDTH-1:0] stall_flag_o;
    wire jump_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] jump_addr_o;

    ctrl dut (
        .clk(clk),
        .rst_n(rst_n),
        .jump_flag_i(jump_flag_i),
        .jump_addr_i(jump_addr_i),
        .stall_flag_ex_i(stall_flag_ex_i),
        .atom_opt_busy_i(atom_opt_busy_i),
        .flush_flag_clint_i(flush_flag_clint_i),
        .stall_flag_hdu_i(stall_flag_hdu_i),
        .stall_flag_irs_i(stall_flag_irs_i),
        .stall_flag_o(stall_flag_o),
        .jump_flag_o(jump_flag_o),
        .jump_addr_o(jump_addr_o)
    );

    always_comb begin
        assert(jump_addr_o == jump_addr_i);
        assert(jump_flag_o == (jump_flag_i && !stall_flag_ex_i));
        assert(stall_flag_o[`CU_STALL_IF] == stall_flag_irs_i);
        assert(stall_flag_o[`CU_STALL_ID] == (stall_flag_ex_i || stall_flag_hdu_i));
        assert(stall_flag_o[`CU_FLUSH] == (jump_flag_o || flush_flag_clint_i));
        assert(stall_flag_o[`CU_STALL_DISPATCH] == stall_flag_ex_i);

        cover(jump_flag_i && !stall_flag_ex_i && jump_flag_o);
        cover(jump_flag_i && stall_flag_ex_i && !jump_flag_o);
        cover(flush_flag_clint_i && stall_flag_o[`CU_FLUSH]);
        cover(stall_flag_hdu_i && stall_flag_o[`CU_STALL_ID]);
    end
endmodule

`default_nettype wire
