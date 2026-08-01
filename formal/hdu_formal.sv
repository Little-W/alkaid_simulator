`default_nettype none

`include "defines.svh"

module hdu_formal;
    reg clk;

    (* anyseq *) reg rst_n;
    (* anyseq *) reg rd_we_valid;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] rd_addr;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] rs1_addr;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] rs2_addr;
    (* anyseq *) reg rd_we;
    (* anyseq *) reg rs1_re;
    (* anyseq *) reg rs2_re;
    (* anyseq *) reg [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus;
    (* anyseq *) reg inst_valid_i;
    (* anyseq *) reg is_mem_inst_i;
    (* anyseq *) reg is_mem_store_i;
    (* anyseq *) reg bjp_cond_compare_i;
    (* anyseq *) reg full_barrier_i;
    (* anyseq *) reg [(1 << `COMMIT_ID_WIDTH)-1:0] agu_forward_valid_i;
    (* anyseq *) reg lsu_load_bypass_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] lsu_load_bypass_id_i;
    (* anyseq *) reg mul_bypass_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] mul_bypass_id_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] alloc_rd_addr_i;
    (* anyseq *) reg alloc_rd_we_i;
    (* anyseq *) reg [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i;
    (* anyseq *) reg commit_valid_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    (* anyseq *) reg flush_pop_i;

    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;
    wire long_inst_atom_lock_o;
    wire non_alu_busy_o;
    wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_o;
    wire [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_o;
    wire bypass_bank_op1_o;
    wire bypass_bank_op2_o;
    wire alu_result_bank_o;
    wire waw_hazard_o;
    wire waw_blocked_o;
    wire fifo_full_o;
    wire struct_hazard_o;
    wire barrier_hazard_o;
    wire raw_hazard_o;
    wire hazard_blocked_o;
    wire rs1_dep_blocked_o;
    wire rs2_dep_blocked_o;
    wire agu_forward_op1_o;
    wire rs1_dep_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] rs1_dep_id_o;
    wire rs1_dep_has_older_o;
    wire rs2_dep_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] rs2_dep_id_o;
    wire rs2_dep_has_older_o;

    hdu dut (
        .clk(clk),
        .rst_n(rst_n),
        .rd_we_valid(rd_we_valid),
        .rd_addr(rd_addr),
        .rs1_addr(rs1_addr),
        .rs2_addr(rs2_addr),
        .rd_we(rd_we),
        .rs1_re(rs1_re),
        .rs2_re(rs2_re),
        .ex_info_bus(ex_info_bus),
        .inst_valid_i(inst_valid_i),
        .is_mem_inst_i(is_mem_inst_i),
        .is_mem_store_i(is_mem_store_i),
        .bjp_cond_compare_i(bjp_cond_compare_i),
        .full_barrier_i(full_barrier_i),
        .agu_forward_valid_i(agu_forward_valid_i),
        .lsu_load_bypass_i(lsu_load_bypass_i),
        .lsu_load_bypass_id_i(lsu_load_bypass_id_i),
        .mul_bypass_i(mul_bypass_i),
        .mul_bypass_id_i(mul_bypass_id_i),
        .alloc_rd_addr_i(alloc_rd_addr_i),
        .alloc_rd_we_i(alloc_rd_we_i),
        .alloc_ex_info_bus_i(alloc_ex_info_bus_i),
        .commit_valid_i(commit_valid_i),
        .commit_id_i(commit_id_i),
        .flush_pop_i(flush_pop_i),
        .commit_id_o(commit_id_o),
        .long_inst_atom_lock_o(long_inst_atom_lock_o),
        .non_alu_busy_o(non_alu_busy_o),
        .bypass_src_op1_o(bypass_src_op1_o),
        .bypass_src_op2_o(bypass_src_op2_o),
        .bypass_bank_op1_o(bypass_bank_op1_o),
        .bypass_bank_op2_o(bypass_bank_op2_o),
        .alu_result_bank_o(alu_result_bank_o),
        .waw_hazard_o(waw_hazard_o),
        .waw_blocked_o(waw_blocked_o),
        .fifo_full_o(fifo_full_o),
        .struct_hazard_o(struct_hazard_o),
        .barrier_hazard_o(barrier_hazard_o),
        .raw_hazard_o(raw_hazard_o),
        .hazard_blocked_o(hazard_blocked_o),
        .rs1_dep_blocked_o(rs1_dep_blocked_o),
        .rs2_dep_blocked_o(rs2_dep_blocked_o),
        .agu_forward_op1_o(agu_forward_op1_o),
        .rs1_dep_valid_o(rs1_dep_valid_o),
        .rs1_dep_id_o(rs1_dep_id_o),
        .rs1_dep_has_older_o(rs1_dep_has_older_o),
        .rs2_dep_valid_o(rs2_dep_valid_o),
        .rs2_dep_id_o(rs2_dep_id_o),
        .rs2_dep_has_older_o(rs2_dep_has_older_o)
    );

    always @(posedge clk) begin
        assert(hazard_blocked_o == (raw_hazard_o || waw_blocked_o ||
                                    struct_hazard_o || barrier_hazard_o));
        assert(waw_blocked_o == (inst_valid_i && waw_hazard_o));
        assert(struct_hazard_o == (inst_valid_i && rd_we && fifo_full_o));
        assert(rs1_dep_blocked_o == (rs1_dep_valid_o && !(agu_forward_op1_o ||
                                                          (bypass_src_op1_o != `BYPASS_SRC_NONE))));
        assert(rs2_dep_blocked_o == (rs2_dep_valid_o &&
                                     (bypass_src_op2_o == `BYPASS_SRC_NONE)));
        assert(raw_hazard_o == (inst_valid_i && (rs1_dep_blocked_o ||
                                                 rs2_dep_blocked_o)));
        assert(rs1_dep_has_older_o == 1'b0);
        assert(rs2_dep_has_older_o == 1'b0);

        if (!inst_valid_i) begin
            assert(raw_hazard_o == 1'b0);
            assert(waw_blocked_o == 1'b0);
            assert(struct_hazard_o == 1'b0);
            assert(barrier_hazard_o == 1'b0);
            assert(hazard_blocked_o == 1'b0);
        end

        if (!rs1_dep_valid_o) begin
            assert(rs1_dep_id_o == {`COMMIT_ID_WIDTH{1'b0}});
        end
        if (!rs2_dep_valid_o) begin
            assert(rs2_dep_id_o == {`COMMIT_ID_WIDTH{1'b0}});
        end

        cover(rst_n && rd_we_valid && !fifo_full_o);
        cover(rst_n && raw_hazard_o);
        cover(rst_n && waw_hazard_o);
        cover(rst_n && barrier_hazard_o);
        cover(rst_n && agu_forward_op1_o);
    end
endmodule

`default_nettype wire
