`default_nettype none

`include "defines.svh"

module inst_reserve_stack_formal;
    localparam int FIFO_DEPTH = 2;
    localparam int BPU_GHR_BITS = 2;

    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg push_req_i;
    (* anyseq *) reg fifo_stall_i;
    (* anyseq *) reg fifo_flush_i;
    (* anyseq *) reg [`INST_DATA_WIDTH-1:0] inst_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] inst_addr_i;
    (* anyseq *) reg inst_len_2_i;
    (* anyseq *) reg pred_taken_i;
    (* anyseq *) reg is_pred_branch_i;
    (* anyseq *) reg is_pred_jalr_i;
    (* anyseq *) reg [`INST_ADDR_WIDTH-1:0] pred_target_i;
    (* anyseq *) reg [BPU_GHR_BITS-1:0] pred_ghr_i;
    (* anyseq *) reg inst_valid_i;

    wire fifo_full_o;
    wire [`INST_DATA_WIDTH-1:0] inst_o;
    wire [`INST_ADDR_WIDTH-1:0] inst_addr_o;
    wire inst_len_2_o;
    wire pred_taken_o;
    wire is_pred_branch_o;
    wire is_pred_jalr_o;
    wire [`INST_ADDR_WIDTH-1:0] pred_target_o;
    wire [BPU_GHR_BITS-1:0] pred_ghr_o;
    wire inst_valid_o;

    inst_reserve_stack #(
        .FIFO_DEPTH(FIFO_DEPTH),
        .ENABLE_C(1'b1),
        .ENABLE_BPU_ENHANCED(1'b1),
        .BPU_GHR_BITS(BPU_GHR_BITS)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .push_req_i(push_req_i),
        .fifo_stall_i(fifo_stall_i),
        .fifo_flush_i(fifo_flush_i),
        .fifo_full_o(fifo_full_o),
        .inst_i(inst_i),
        .inst_addr_i(inst_addr_i),
        .inst_len_2_i(inst_len_2_i),
        .pred_taken_i(pred_taken_i),
        .is_pred_branch_i(is_pred_branch_i),
        .is_pred_jalr_i(is_pred_jalr_i),
        .pred_target_i(pred_target_i),
        .pred_ghr_i(pred_ghr_i),
        .inst_valid_i(inst_valid_i),
        .inst_o(inst_o),
        .inst_addr_o(inst_addr_o),
        .inst_len_2_o(inst_len_2_o),
        .pred_taken_o(pred_taken_o),
        .is_pred_branch_o(is_pred_branch_o),
        .is_pred_jalr_o(is_pred_jalr_o),
        .pred_target_o(pred_target_o),
        .pred_ghr_o(pred_ghr_o),
        .inst_valid_o(inst_valid_o)
    );

    reg [`INST_DATA_WIDTH-1:0] model_inst0;
    reg [`INST_DATA_WIDTH-1:0] model_inst1;
    reg [`INST_ADDR_WIDTH-1:0] model_addr0;
    reg [`INST_ADDR_WIDTH-1:0] model_addr1;
    reg model_len0;
    reg model_len1;
    reg model_taken0;
    reg model_taken1;
    reg model_branch0;
    reg model_branch1;
    reg model_jalr0;
    reg model_jalr1;
    reg [`INST_ADDR_WIDTH-1:0] model_target0;
    reg [`INST_ADDR_WIDTH-1:0] model_target1;
    reg [BPU_GHR_BITS-1:0] model_ghr0;
    reg [BPU_GHR_BITS-1:0] model_ghr1;
    reg model_wr_ptr = 1'b0;
    reg model_rd_ptr = 1'b0;
    reg [1:0] model_count = 2'd0;
    reg f_past_valid = 1'b0;

    wire model_empty = model_count == 2'd0;
    wire model_full = model_count == 2'd2;
    wire push_en = inst_valid_i && (push_req_i || !model_empty);
    wire pop_en = !model_empty && !fifo_stall_i;
    wire push_do = push_en && !model_full;
    wire [1:0] fifo_op = {push_do, pop_en};

    wire [`INST_DATA_WIDTH-1:0] expected_inst =
        model_empty ? inst_i : (model_rd_ptr ? model_inst1 : model_inst0);
    wire [`INST_ADDR_WIDTH-1:0] expected_addr =
        model_empty ? inst_addr_i : (model_rd_ptr ? model_addr1 : model_addr0);
    wire expected_len =
        model_empty ? inst_len_2_i : (model_rd_ptr ? model_len1 : model_len0);
    wire expected_taken =
        model_empty ? pred_taken_i : (model_rd_ptr ? model_taken1 : model_taken0);
    wire expected_branch =
        model_empty ? is_pred_branch_i : (model_rd_ptr ? model_branch1 : model_branch0);
    wire expected_jalr =
        model_empty ? is_pred_jalr_i : (model_rd_ptr ? model_jalr1 : model_jalr0);
    wire [`INST_ADDR_WIDTH-1:0] expected_target =
        model_empty ? pred_target_i : (model_rd_ptr ? model_target1 : model_target0);
    wire [BPU_GHR_BITS-1:0] expected_ghr =
        model_empty ? pred_ghr_i : (model_rd_ptr ? model_ghr1 : model_ghr0);

    initial assume(!rst_n);

    always_ff @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_valid) begin
            assume(rst_n);
        end

        if (f_past_valid) begin
            assert(fifo_full_o == model_full);
            assert(inst_valid_o == (model_empty ? inst_valid_i : 1'b1));
            assert(inst_o == expected_inst);
            assert(inst_addr_o == expected_addr);
            assert(inst_len_2_o == expected_len);
            assert(pred_taken_o == expected_taken);
            assert(is_pred_branch_o == expected_branch);
            assert(is_pred_jalr_o == expected_jalr);
            assert(pred_target_o == expected_target);
            assert(pred_ghr_o == expected_ghr);
            assert(model_count <= 2'd2);
        end

        cover(f_past_valid && model_empty && inst_valid_i && !push_req_i);
        cover(f_past_valid && push_do && !pop_en);
        cover(f_past_valid && pop_en && !push_do);
        cover(f_past_valid && push_do && pop_en);
        cover(f_past_valid && model_full);
        cover(f_past_valid && fifo_flush_i && !model_empty);

        if (!rst_n || fifo_flush_i) begin
            model_wr_ptr <= 1'b0;
            model_rd_ptr <= 1'b0;
            model_count <= 2'd0;
        end else begin
            if (push_do) begin
                if (model_wr_ptr) begin
                    model_inst1 <= inst_i;
                    model_addr1 <= inst_addr_i;
                    model_len1 <= inst_len_2_i;
                    model_taken1 <= pred_taken_i;
                    model_branch1 <= is_pred_branch_i;
                    model_jalr1 <= is_pred_jalr_i;
                    model_target1 <= pred_target_i;
                    model_ghr1 <= pred_ghr_i;
                end else begin
                    model_inst0 <= inst_i;
                    model_addr0 <= inst_addr_i;
                    model_len0 <= inst_len_2_i;
                    model_taken0 <= pred_taken_i;
                    model_branch0 <= is_pred_branch_i;
                    model_jalr0 <= is_pred_jalr_i;
                    model_target0 <= pred_target_i;
                    model_ghr0 <= pred_ghr_i;
                end
            end

            case (fifo_op)
                2'b10: begin
                    model_wr_ptr <= ~model_wr_ptr;
                    model_count <= model_count + 2'd1;
                end
                2'b01: begin
                    model_rd_ptr <= ~model_rd_ptr;
                    model_count <= model_count - 2'd1;
                end
                2'b11: begin
                    model_wr_ptr <= ~model_wr_ptr;
                    model_rd_ptr <= ~model_rd_ptr;
                end
                default: begin
                end
            endcase
        end
    end
endmodule

`default_nettype wire
