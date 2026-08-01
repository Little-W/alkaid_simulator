`default_nettype none

`include "defines.svh"

module exu_csr_unit_formal;
    (* anyseq *) reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg req_csr_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] csr_op1_i;
    (* anyseq *) reg csr_csrrw_i;
    (* anyseq *) reg csr_csrrs_i;
    (* anyseq *) reg csr_csrrc_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] csr_rdata_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    (* anyseq *) reg csr_we_i;
    (* anyseq *) reg csr_reg_we_i;
    (* anyseq *) reg [`BUS_ADDR_WIDTH-1:0] csr_waddr_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] reg_waddr_i;
    (* anyseq *) reg wb_ready_i;
    (* anyseq *) reg int_assert_i;

    wire [`REG_DATA_WIDTH-1:0] csr_wdata_o;
    wire csr_we_o;
    wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o;
    wire [`REG_DATA_WIDTH-1:0] reg_wdata_o;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;
    wire csr_reg_we_o;
    wire csr_stall_o;

    exu_csr_unit dut (
        .clk(clk), .rst_n(rst_n), .req_csr_i(req_csr_i), .csr_op1_i(csr_op1_i),
        .csr_csrrw_i(csr_csrrw_i), .csr_csrrs_i(csr_csrrs_i), .csr_csrrc_i(csr_csrrc_i),
        .csr_rdata_i(csr_rdata_i), .commit_id_i(commit_id_i), .csr_we_i(csr_we_i),
        .csr_reg_we_i(csr_reg_we_i), .csr_waddr_i(csr_waddr_i), .reg_waddr_i(reg_waddr_i),
        .wb_ready_i(wb_ready_i), .csr_stall_o(csr_stall_o), .int_assert_i(int_assert_i),
        .csr_wdata_o(csr_wdata_o), .csr_we_o(csr_we_o), .csr_waddr_o(csr_waddr_o),
        .reg_wdata_o(reg_wdata_o), .reg_waddr_o(reg_waddr_o), .commit_id_o(commit_id_o),
        .csr_reg_we_o(csr_reg_we_o)
    );

    wire valid = req_csr_i && !int_assert_i;
    wire [`REG_DATA_WIDTH-1:0] expected_csr_wdata = int_assert_i ? `ZeroWord :
        ({`REG_DATA_WIDTH{csr_csrrw_i}} & csr_op1_i) |
        ({`REG_DATA_WIDTH{csr_csrrs_i}} & (csr_op1_i | csr_rdata_i)) |
        ({`REG_DATA_WIDTH{csr_csrrc_i}} & (csr_rdata_i & ~csr_op1_i));

    always_comb begin
        assert(csr_wdata_o == expected_csr_wdata);
        assert(reg_wdata_o == (int_assert_i ? `ZeroWord : (req_csr_i ? csr_rdata_i : `ZeroWord)));
        assert(csr_we_o == (valid && csr_we_i));
        assert(csr_reg_we_o == (valid && csr_reg_we_i));
        assert(csr_waddr_o == csr_waddr_i);
        assert(reg_waddr_o == reg_waddr_i);
        assert(commit_id_o == commit_id_i);
        assert(csr_stall_o == (csr_reg_we_o && !wb_ready_i));

        cover(valid && csr_csrrw_i && csr_we_i);
        cover(valid && csr_csrrs_i && csr_reg_we_i && !wb_ready_i);
        cover(valid && csr_csrrc_i);
        cover(int_assert_i && req_csr_i);
    end
endmodule

`default_nettype wire
