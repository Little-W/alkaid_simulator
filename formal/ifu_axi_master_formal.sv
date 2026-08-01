`default_nettype none

`include "defines.svh"

module ifu_axi_master_formal;
    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg stall_axi_i;
    (* anyseq *) reg jump_flag_i;
    (* anyseq *) reg fast_redirect_valid_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] fast_redirect_addr_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] pc_i;
    (* anyseq *) reg pred_taken_i;
    (* anyseq *) reg is_pred_branch_i;
    (* anyseq *) reg is_pred_jalr_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] pred_target_i;
    (* anyseq *) reg [1:0] pred_ghr_i;
    (* anyseq *) reg M_AXI_ARREADY;
    (* anyseq *) reg [`INST_DATA_WIDTH-1:0] M_AXI_RDATA;
    (* anyseq *) reg [1:0] M_AXI_RRESP;
    (* anyseq *) reg M_AXI_RVALID;

    wire read_resp_error_o;
    wire [`INST_DATA_WIDTH-1:0] inst_data_o;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr_o;
    wire pred_taken_o;
    wire is_pred_branch_o;
    wire is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] pred_target_o;
    wire [1:0] pred_ghr_o;
    wire inst_valid_o;
    wire pc_stall_o;
    wire fast_redirect_fire_o;
    wire [`INST_ADDR_WIDTH-1:0] M_AXI_ARADDR;
    wire [2:0] M_AXI_ARPROT;
    wire M_AXI_ARVALID;
    wire M_AXI_RREADY;

    reg f_past_valid = 1'b0;

    initial assume(!rst_n);

    ifu_axi_master #(
        .ID_WIDTH(2),
        .C_M_AXI_ADDR_WIDTH(`INST_ADDR_WIDTH),
        .C_M_AXI_DATA_WIDTH(`INST_DATA_WIDTH),
        .ENABLE_BPU_ENHANCED(1'b0),
        .BPU_GHR_BITS(2)
    ) dut (
        .clk(clk), .rst_n(rst_n), .stall_axi_i(stall_axi_i), .jump_flag_i(jump_flag_i),
        .fast_redirect_valid_i(fast_redirect_valid_i),
        .fast_redirect_addr_i(fast_redirect_addr_i), .pc_i(pc_i),
        .pred_taken_i(pred_taken_i), .is_pred_branch_i(is_pred_branch_i),
        .is_pred_jalr_i(is_pred_jalr_i), .pred_target_i(pred_target_i),
        .pred_ghr_i(pred_ghr_i), .read_resp_error_o(read_resp_error_o),
        .inst_data_o(inst_data_o), .inst_addr_o(inst_addr_o),
        .pred_taken_o(pred_taken_o), .is_pred_branch_o(is_pred_branch_o),
        .is_pred_jalr_o(is_pred_jalr_o), .pred_target_o(pred_target_o),
        .pred_ghr_o(pred_ghr_o), .inst_valid_o(inst_valid_o), .pc_stall_o(pc_stall_o),
        .fast_redirect_fire_o(fast_redirect_fire_o), .M_AXI_ARADDR(M_AXI_ARADDR),
        .M_AXI_ARPROT(M_AXI_ARPROT), .M_AXI_ARVALID(M_AXI_ARVALID),
        .M_AXI_ARREADY(M_AXI_ARREADY), .M_AXI_RDATA(M_AXI_RDATA),
        .M_AXI_RRESP(M_AXI_RRESP), .M_AXI_RVALID(M_AXI_RVALID),
        .M_AXI_RREADY(M_AXI_RREADY)
    );

    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_valid)
            assume(rst_n);

        assert(M_AXI_ARPROT == 3'b000);
        assert(pred_taken_o == 1'b0);
        assert(is_pred_branch_o == 1'b0);
        assert(is_pred_jalr_o == 1'b0);
        assert(pred_target_o == {`INST_ADDR_WIDTH{1'b0}});
        assert(pred_ghr_o == 2'b00);

        if (stall_axi_i)
            assert(!M_AXI_ARVALID);

        if (M_AXI_ARVALID && fast_redirect_valid_i) begin
            assert(M_AXI_ARADDR == fast_redirect_addr_i);
            assert(fast_redirect_fire_o == M_AXI_ARREADY);
        end

        if (M_AXI_ARVALID && !fast_redirect_valid_i)
            assert(M_AXI_ARADDR == pc_i);

        if (M_AXI_ARVALID && !M_AXI_ARREADY)
            assert(pc_stall_o);

        if (!M_AXI_RREADY)
            assert(pc_stall_o);

        if (f_past_valid && $past(rst_n) && $past(read_resp_error_o)) begin
            assert(read_resp_error_o);
        end

        cover(M_AXI_ARVALID && M_AXI_ARREADY);
        cover(M_AXI_ARVALID && M_AXI_ARREADY && fast_redirect_valid_i && fast_redirect_fire_o);
        cover(inst_valid_o);
        cover(read_resp_error_o);
    end
endmodule

`default_nettype wire
