`default_nettype none

`include "defines.svh"

module reg_wb_fifo_formal;
    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] wdata_i;
    (* anyseq *) reg [`REG_ADDR_WIDTH-1:0] waddr_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    (* anyseq *) reg push;
    (* anyseq *) reg pop;

    wire [`REG_DATA_WIDTH-1:0] wdata1_o;
    wire [`REG_ADDR_WIDTH-1:0] waddr1_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id1_o;
    wire full1;
    wire empty1;
    wire [0:0] count1;

    wire [`REG_DATA_WIDTH-1:0] wdata2_o;
    wire [`REG_ADDR_WIDTH-1:0] waddr2_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id2_o;
    wire full2;
    wire empty2;
    wire [1:0] count2;

    reg f_past_valid = 1'b0;

    reg model1_valid = 1'b0;
    reg [`REG_DATA_WIDTH-1:0] model1_wdata;
    reg [`REG_ADDR_WIDTH-1:0] model1_waddr;
    reg [`COMMIT_ID_WIDTH-1:0] model1_commit_id;

    reg model2_0_valid = 1'b0;
    reg model2_1_valid = 1'b0;
    reg [`REG_DATA_WIDTH-1:0] model2_0_wdata;
    reg [`REG_DATA_WIDTH-1:0] model2_1_wdata;
    reg [`REG_ADDR_WIDTH-1:0] model2_0_waddr;
    reg [`REG_ADDR_WIDTH-1:0] model2_1_waddr;
    reg [`COMMIT_ID_WIDTH-1:0] model2_0_commit_id;
    reg [`COMMIT_ID_WIDTH-1:0] model2_1_commit_id;

    initial assume(!rst_n);

    reg_wb_fifo #(.FIFO_DEPTH(1)) dut_depth1 (
        .clk(clk), .rst_n(rst_n), .wdata_i(wdata_i), .waddr_i(waddr_i),
        .commit_id_i(commit_id_i), .push(push), .pop(pop),
        .wdata_o(wdata1_o), .waddr_o(waddr1_o), .commit_id_o(commit_id1_o),
        .full(full1), .empty(empty1), .count(count1)
    );

    reg_wb_fifo #(.FIFO_DEPTH(2)) dut_depth2 (
        .clk(clk), .rst_n(rst_n), .wdata_i(wdata_i), .waddr_i(waddr_i),
        .commit_id_i(commit_id_i), .push(push), .pop(pop),
        .wdata_o(wdata2_o), .waddr_o(waddr2_o), .commit_id_o(commit_id2_o),
        .full(full2), .empty(empty2), .count(count2)
    );

    always @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_valid)
            assume(rst_n);

        if (!rst_n) begin
            model1_valid <= 1'b0;
            model2_0_valid <= 1'b0;
            model2_1_valid <= 1'b0;
        end else begin
            case ({push, pop})
                2'b10: begin
                    if (!model1_valid) begin
                        model1_valid <= 1'b1;
                        model1_wdata <= wdata_i;
                        model1_waddr <= waddr_i;
                        model1_commit_id <= commit_id_i;
                    end
                end
                2'b01: begin
                    if (model1_valid)
                        model1_valid <= 1'b0;
                end
                2'b11: begin
                    if (model1_valid) begin
                        model1_wdata <= wdata_i;
                        model1_waddr <= waddr_i;
                        model1_commit_id <= commit_id_i;
                    end
                end
                default: begin
                end
            endcase

            case ({push, pop})
                2'b10: begin
                    if (!model2_0_valid) begin
                        model2_0_valid <= 1'b1;
                        model2_0_wdata <= wdata_i;
                        model2_0_waddr <= waddr_i;
                        model2_0_commit_id <= commit_id_i;
                    end else if (!model2_1_valid) begin
                        model2_1_valid <= 1'b1;
                        model2_1_wdata <= wdata_i;
                        model2_1_waddr <= waddr_i;
                        model2_1_commit_id <= commit_id_i;
                    end
                end
                2'b01: begin
                    if (model2_1_valid) begin
                        model2_0_wdata <= model2_1_wdata;
                        model2_0_waddr <= model2_1_waddr;
                        model2_0_commit_id <= model2_1_commit_id;
                        model2_1_valid <= 1'b0;
                    end else if (model2_0_valid) begin
                        model2_0_valid <= 1'b0;
                    end
                end
                2'b11: begin
                    if (model2_0_valid) begin
                        if (model2_1_valid) begin
                            model2_0_wdata <= model2_1_wdata;
                            model2_0_waddr <= model2_1_waddr;
                            model2_0_commit_id <= model2_1_commit_id;
                            model2_1_wdata <= wdata_i;
                            model2_1_waddr <= waddr_i;
                            model2_1_commit_id <= commit_id_i;
                        end else begin
                            model2_0_wdata <= wdata_i;
                            model2_0_waddr <= waddr_i;
                            model2_0_commit_id <= commit_id_i;
                        end
                    end
                end
                default: begin
                end
            endcase
        end

        if (f_past_valid) begin
            assert(empty1 == !model1_valid);
            assert(full1 == model1_valid);
            assert(count1 == model1_valid);
            if (model1_valid) begin
                assert(wdata1_o == model1_wdata);
                assert(waddr1_o == model1_waddr);
                assert(commit_id1_o == model1_commit_id);
            end

            assert(empty2 == !model2_0_valid);
            assert(full2 == (model2_0_valid && model2_1_valid));
            assert(count2 == {model2_1_valid, model2_0_valid && !model2_1_valid});
            if (model2_0_valid) begin
                assert(wdata2_o == model2_0_wdata);
                assert(waddr2_o == model2_0_waddr);
                assert(commit_id2_o == model2_0_commit_id);
            end
        end

        cover(model1_valid && push && pop);
        cover(model2_0_valid && model2_1_valid);
        cover(model2_0_valid && model2_1_valid && push && pop);
    end
endmodule

`default_nettype wire
