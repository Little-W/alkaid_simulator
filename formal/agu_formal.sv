`default_nettype none

`include "defines.svh"

module agu_formal;
    (* anyseq *) reg op_mem;
    (* anyseq *) reg [`DECINFO_WIDTH-1:0] mem_info;
    (* anyseq *) reg [`BUS_ADDR_WIDTH-1:0] mem_addr_i;

    wire mem_op_lb_o;
    wire mem_op_lh_o;
    wire mem_op_lw_o;
    wire mem_op_lbu_o;
    wire mem_op_lhu_o;
    wire mem_op_lwu_o;
    wire mem_op_ld_o;
    wire mem_op_load_o;
    wire mem_op_store_o;
    wire [`BUS_ADDR_WIDTH-1:0] mem_addr_o;
    wire [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_o;
    wire misaligned_load_o;
    wire misaligned_store_o;

    agu #(
        .ENABLE_RV64(1'b0),
        .ENABLE_MISALIGNED_DATA(1'b0)
    ) dut (
        .op_mem(op_mem), .mem_info(mem_info), .mem_addr_i(mem_addr_i),
        .mem_op_lb_o(mem_op_lb_o), .mem_op_lh_o(mem_op_lh_o),
        .mem_op_lw_o(mem_op_lw_o), .mem_op_lbu_o(mem_op_lbu_o),
        .mem_op_lhu_o(mem_op_lhu_o), .mem_op_lwu_o(mem_op_lwu_o),
        .mem_op_ld_o(mem_op_ld_o), .mem_op_load_o(mem_op_load_o),
        .mem_op_store_o(mem_op_store_o), .mem_addr_o(mem_addr_o),
        .mem_wmask_o(mem_wmask_o), .misaligned_load_o(misaligned_load_o),
        .misaligned_store_o(misaligned_store_o)
    );

    wire op_lb = mem_info[`DECINFO_MEM_LB];
    wire op_lh = mem_info[`DECINFO_MEM_LH];
    wire op_lw = mem_info[`DECINFO_MEM_LW];
    wire op_lbu = mem_info[`DECINFO_MEM_LBU];
    wire op_lhu = mem_info[`DECINFO_MEM_LHU];
    wire op_sb = mem_info[`DECINFO_MEM_SB];
    wire op_sh = mem_info[`DECINFO_MEM_SH];
    wire op_sw = mem_info[`DECINFO_MEM_SW];
    wire op_load = mem_info[`DECINFO_MEM_OP_LOAD];
    wire op_store = mem_info[`DECINFO_MEM_OP_STORE];
    wire [1:0] byte_index = mem_addr_i[1:0];
    wire [`BUS_ADDR_WIDTH-1:0] effective_addr =
        op_mem ? mem_addr_i : {`BUS_ADDR_WIDTH{1'b0}};
    wire [3:0] expected_mask =
        ({4{op_mem && op_sb}} & (4'b0001 << byte_index)) |
        ({4{op_mem && op_sh}} & (4'b0011 << byte_index)) |
        ({4{op_mem && op_sw}} & 4'b1111);
    wire expected_misaligned_load = op_load &&
        ((op_lw && (effective_addr[1:0] != 2'b00)) ||
         ((op_lh || op_lhu) && effective_addr[0]));
    wire expected_misaligned_store = op_store &&
        ((op_sw && (effective_addr[1:0] != 2'b00)) ||
         (op_sh && effective_addr[0]));

    always_comb begin
        assert(mem_op_lb_o == op_lb);
        assert(mem_op_lh_o == op_lh);
        assert(mem_op_lw_o == op_lw);
        assert(mem_op_lbu_o == op_lbu);
        assert(mem_op_lhu_o == op_lhu);
        assert(mem_op_lwu_o == 1'b0);
        assert(mem_op_ld_o == 1'b0);
        assert(mem_op_load_o == op_load);
        assert(mem_op_store_o == op_store);
        assert(mem_addr_o == (op_mem ? mem_addr_i : {`BUS_ADDR_WIDTH{1'b0}}));
        assert(mem_wmask_o == expected_mask);
        assert(misaligned_load_o == expected_misaligned_load);
        assert(misaligned_store_o == expected_misaligned_store);

        cover(op_mem && op_sb && (byte_index == 2'd3));
        cover(op_mem && op_sh && mem_addr_i[0]);
        cover(op_mem && op_lw && (mem_addr_i[1:0] != 2'b00));
        cover(!op_mem);
    end
endmodule

`default_nettype wire
