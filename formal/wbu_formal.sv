`default_nettype none

`include "defines.svh"

module wbu_formal;
    reg clk;
    (* anyseq *) reg rst_n;

    (* anyseq *) reg alloc_valid_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] alloc_waddr_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] alloc_commit_id_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] alu_reg_wdata_i;
    (* anyseq *) reg alu_reg_we_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] alu_reg_waddr_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] alu_commit_id_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] mul_reg_wdata_i;
    (* anyseq *) reg mul_reg_we_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] mul_reg_waddr_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] mul_commit_id_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] div_reg_wdata_i;
    (* anyseq *) reg div_reg_we_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] div_reg_waddr_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] div_commit_id_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] csr_wdata_i;
    (* anyseq *) reg csr_we_i;
    (* anyseq *) reg [`BUS_ADDR_WIDTH-1:0] csr_waddr_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] csr_commit_id_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] csr_reg_wdata_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] csr_reg_waddr_i;
    (* anyseq *) reg csr_reg_we_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] lsu_reg_wdata_i;
    (* anyseq *) reg lsu_reg_we_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] lsu_reg_waddr_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] lsu_commit_id_i;

    wire alu_ready_o;
    wire mul_ready_o;
    wire div_ready_o;
    wire csr_ready_o;
    wire commit_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;
    wire [`REG_DATA_WIDTH-1:0] reg_wdata_o;
    wire reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o;
    wire [`REG_DATA_WIDTH-1:0] csr_wdata_o;
    wire csr_we_o;
    wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o;

    reg f_past_valid = 1'b0;

    initial assume(!rst_n);

    wbu dut (
        .clk(clk), .rst_n(rst_n),
        .alloc_valid_i(alloc_valid_i), .alloc_waddr_i(alloc_waddr_i),
        .alloc_commit_id_i(alloc_commit_id_i),
        .alu_reg_wdata_i(alu_reg_wdata_i), .alu_reg_we_i(alu_reg_we_i),
        .alu_reg_waddr_i(alu_reg_waddr_i), .alu_commit_id_i(alu_commit_id_i),
        .alu_ready_o(alu_ready_o),
        .mul_reg_wdata_i(mul_reg_wdata_i), .mul_reg_we_i(mul_reg_we_i),
        .mul_reg_waddr_i(mul_reg_waddr_i), .mul_commit_id_i(mul_commit_id_i),
        .mul_ready_o(mul_ready_o),
        .div_reg_wdata_i(div_reg_wdata_i), .div_reg_we_i(div_reg_we_i),
        .div_reg_waddr_i(div_reg_waddr_i), .div_commit_id_i(div_commit_id_i),
        .div_ready_o(div_ready_o),
        .csr_wdata_i(csr_wdata_i), .csr_we_i(csr_we_i),
        .csr_waddr_i(csr_waddr_i), .csr_commit_id_i(csr_commit_id_i),
        .csr_ready_o(csr_ready_o),
        .csr_reg_wdata_i(csr_reg_wdata_i), .csr_reg_waddr_i(csr_reg_waddr_i),
        .csr_reg_we_i(csr_reg_we_i),
        .lsu_reg_wdata_i(lsu_reg_wdata_i), .lsu_reg_we_i(lsu_reg_we_i),
        .lsu_reg_waddr_i(lsu_reg_waddr_i), .lsu_commit_id_i(lsu_commit_id_i),
        .commit_valid_o(commit_valid_o), .commit_id_o(commit_id_o),
        .reg_wdata_o(reg_wdata_o), .reg_we_o(reg_we_o), .reg_waddr_o(reg_waddr_o),
        .csr_wdata_o(csr_wdata_o), .csr_we_o(csr_we_o), .csr_waddr_o(csr_waddr_o)
    );

    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_valid)
            assume(rst_n);

        if (!rst_n) begin
            assert(!reg_we_o);
            assert(!commit_valid_o);
            assert(!csr_we_o);
        end

        if (!div_reg_we_i)
            assert(div_ready_o);
        if (!csr_reg_we_i)
            assert(csr_ready_o);

        if (f_past_valid && $past(rst_n)) begin
            assert(csr_wdata_o == $past(csr_wdata_i));
            assert(csr_waddr_o == $past(csr_waddr_i));

            if ($past(!csr_reg_we_i))
                assert(csr_we_o == $past(csr_we_i));

            if ($past(lsu_reg_we_i)) begin
                assert(commit_valid_o);
                assert(commit_id_o == $past(lsu_commit_id_i));
                assert(reg_wdata_o == $past(lsu_reg_wdata_i));
                assert(reg_waddr_o == $past(lsu_reg_waddr_i));
            end

        end

        cover(f_past_valid && $past(rst_n) && $past(lsu_reg_we_i) && commit_valid_o);
        cover(f_past_valid && $past(rst_n) && $past(csr_we_i && !csr_reg_we_i) && csr_we_o);
        cover(!mul_ready_o);
        cover(!alu_ready_o);
    end
endmodule

`default_nettype wire
