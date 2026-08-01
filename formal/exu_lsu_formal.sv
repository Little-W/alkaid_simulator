`default_nettype none

`include "defines.svh"

module exu_lsu_formal;
    reg clk;
    (* anyseq *) reg rst_n;
    (* anyseq *) reg req_mem_i;
    (* anyseq *) reg mem_op_lb_i;
    (* anyseq *) reg mem_op_lh_i;
    (* anyseq *) reg mem_op_lw_i;
    (* anyseq *) reg mem_op_lbu_i;
    (* anyseq *) reg mem_op_lhu_i;
    wire mem_op_lwu_i = 1'b0;
    wire mem_op_ld_i = 1'b0;
    (* anyseq *) reg mem_op_load_i;
    (* anyseq *) reg mem_op_store_i;
    (* anyseq *) reg mem_op_sb_i;
    (* anyseq *) reg mem_op_sh_i;
    (* anyseq *) reg mem_op_sw_i;
    wire mem_op_sd_i = 1'b0;
    wire mem_op_amo_i = 1'b0;
    wire [`AMO_OP_WIDTH-1:0] mem_amo_op_i = `AMO_OP_NONE;
    wire mem_op_amo_d_i = 1'b0;
    (* anyseq *) reg [4:0] rd_addr_i;
    (* anyseq *) reg [31:0] mem_addr_i;
    (* anyseq *) reg [`REG_DATA_WIDTH-1:0] mem_wdata_i;
    (* anyseq *) reg [3:0] mem_wmask_i;
    (* anyseq *) reg [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    (* anyseq *) reg int_assert_i;

    wire mem_stall_o;
    wire mem_busy_o;
    wire lsu_hot_cache_ready_o;
    wire lsu_hot_cache_meta_valid_o;
    wire [31:0] lsu_hot_cache_meta_addr_o;
    wire lsu_hot_cache_meta_way_o;
    wire lsu_hot_cache_meta_clear_o;
    wire [`REG_DATA_WIDTH-1:0] reg_wdata_o;
    wire reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;
    wire [31:0] M_AXI_AWADDR;
    wire [2:0] M_AXI_AWPROT;
    wire M_AXI_AWVALID;
    (* anyseq *) reg M_AXI_AWREADY;
    wire [31:0] M_AXI_WDATA;
    wire [3:0] M_AXI_WSTRB;
    wire M_AXI_WVALID;
    (* anyseq *) reg M_AXI_WREADY;
    (* anyseq *) reg [1:0] M_AXI_BRESP;
    (* anyseq *) reg M_AXI_BVALID;
    wire M_AXI_BREADY;
    wire [31:0] M_AXI_ARADDR;
    wire [2:0] M_AXI_ARPROT;
    wire M_AXI_ARVALID;
    (* anyseq *) reg M_AXI_ARREADY;
    (* anyseq *) reg [31:0] M_AXI_RDATA;
    (* anyseq *) reg [1:0] M_AXI_RRESP;
    (* anyseq *) reg M_AXI_RVALID;
    wire M_AXI_RREADY;

    exu_lsu #(
        .C_M_AXI_ID_WIDTH(2),
        .C_M_AXI_ADDR_WIDTH(32),
        .C_M_AXI_DATA_WIDTH(32),
        .ENABLE_RV64(1'b0),
        .ENABLE_A(1'b0),
        .ENABLE_MISALIGNED_DATA(1'b0),
        .ENABLE_LSU_HOT_CACHE(1'b0)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .req_mem_i(req_mem_i),
        .mem_op_lb_i(mem_op_lb_i),
        .mem_op_lh_i(mem_op_lh_i),
        .mem_op_lw_i(mem_op_lw_i),
        .mem_op_lbu_i(mem_op_lbu_i),
        .mem_op_lhu_i(mem_op_lhu_i),
        .mem_op_lwu_i(mem_op_lwu_i),
        .mem_op_ld_i(mem_op_ld_i),
        .mem_op_load_i(mem_op_load_i),
        .mem_op_store_i(mem_op_store_i),
        .mem_op_sb_i(mem_op_sb_i),
        .mem_op_sh_i(mem_op_sh_i),
        .mem_op_sw_i(mem_op_sw_i),
        .mem_op_sd_i(mem_op_sd_i),
        .mem_op_amo_i(mem_op_amo_i),
        .mem_amo_op_i(mem_amo_op_i),
        .mem_op_amo_d_i(mem_op_amo_d_i),
        .rd_addr_i(rd_addr_i),
        .mem_addr_i(mem_addr_i),
        .mem_wdata_i(mem_wdata_i),
        .mem_wmask_i(mem_wmask_i),
        .commit_id_i(commit_id_i),
        .int_assert_i(int_assert_i),
        .mem_stall_o(mem_stall_o),
        .mem_busy_o(mem_busy_o),
        .lsu_hot_cache_hit_i(1'b0),
        .lsu_hot_cache_way_i(1'b0),
        .lsu_hot_cache_ready_o(lsu_hot_cache_ready_o),
        .lsu_hot_cache_meta_valid_o(lsu_hot_cache_meta_valid_o),
        .lsu_hot_cache_meta_addr_o(lsu_hot_cache_meta_addr_o),
        .lsu_hot_cache_meta_way_o(lsu_hot_cache_meta_way_o),
        .lsu_hot_cache_meta_clear_o(lsu_hot_cache_meta_clear_o),
        .reg_wdata_o(reg_wdata_o),
        .reg_we_o(reg_we_o),
        .reg_waddr_o(reg_waddr_o),
        .commit_id_o(commit_id_o),
        .M_AXI_AWADDR(M_AXI_AWADDR),
        .M_AXI_AWPROT(M_AXI_AWPROT),
        .M_AXI_AWVALID(M_AXI_AWVALID),
        .M_AXI_AWREADY(M_AXI_AWREADY),
        .M_AXI_WDATA(M_AXI_WDATA),
        .M_AXI_WSTRB(M_AXI_WSTRB),
        .M_AXI_WVALID(M_AXI_WVALID),
        .M_AXI_WREADY(M_AXI_WREADY),
        .M_AXI_BRESP(M_AXI_BRESP),
        .M_AXI_BVALID(M_AXI_BVALID),
        .M_AXI_BREADY(M_AXI_BREADY),
        .M_AXI_ARADDR(M_AXI_ARADDR),
        .M_AXI_ARPROT(M_AXI_ARPROT),
        .M_AXI_ARVALID(M_AXI_ARVALID),
        .M_AXI_ARREADY(M_AXI_ARREADY),
        .M_AXI_RDATA(M_AXI_RDATA),
        .M_AXI_RRESP(M_AXI_RRESP),
        .M_AXI_RVALID(M_AXI_RVALID),
        .M_AXI_RREADY(M_AXI_RREADY)
    );

    reg f_past_valid = 1'b0;
    reg pending_read = 1'b0;
    reg pending_store = 1'b0;
    reg [2:0] pending_load_type;
    reg [1:0] pending_addr_index;
    reg [`REG_ADDR_WIDTH-1:0] pending_rd;
    reg [`COMMIT_ID_WIDTH-1:0] pending_commit;

    wire [2:0] load_type =
        mem_op_lb_i ? 3'd0 :
        mem_op_lh_i ? 3'd1 :
        mem_op_lbu_i ? 3'd3 :
        mem_op_lhu_i ? 3'd4 :
        3'd2;
    initial assume(!rst_n);

    always_comb begin
        assume(!(mem_op_load_i && mem_op_store_i));
        assume(!mem_op_load_i || (mem_op_lb_i + mem_op_lh_i + mem_op_lw_i +
                                  mem_op_lbu_i + mem_op_lhu_i == 1));
        assume(!mem_op_store_i || (mem_op_sb_i + mem_op_sh_i + mem_op_sw_i == 1));
        assume(!M_AXI_RVALID || pending_read);
        assume(!M_AXI_BVALID || M_AXI_BRESP == 2'b00);
        assume(!M_AXI_RVALID || M_AXI_RRESP == 2'b00);
        assume(M_AXI_AWREADY);
        assume(M_AXI_WREADY);
        assume(M_AXI_ARREADY);
    end

    always_ff @(posedge clk) begin
        f_past_valid <= 1'b1;
        if (f_past_valid) begin
            assume(rst_n);
            if ($past(req_mem_i)) begin
                assume(!req_mem_i);
            end
        end

        if (f_past_valid) begin
            assert(M_AXI_AWPROT == 3'b000);
            assert(M_AXI_ARPROT == 3'b000);
            assert(M_AXI_BREADY);
            assert(M_AXI_RREADY);
            assert(!lsu_hot_cache_ready_o);
            assert(!lsu_hot_cache_meta_valid_o);
            assert(!lsu_hot_cache_meta_way_o);
            assert(!lsu_hot_cache_meta_clear_o);
            assert(lsu_hot_cache_meta_addr_o == 32'b0);

            if (int_assert_i && !pending_store) begin
                assert(!M_AXI_AWVALID);
                assert(!M_AXI_ARVALID);
            end

            if (M_AXI_RVALID && pending_read) begin
                assert(reg_we_o);
            end
        end

        cover(f_past_valid && M_AXI_ARVALID && M_AXI_ARREADY);
        cover(f_past_valid && M_AXI_RVALID && reg_we_o);
        cover(f_past_valid && M_AXI_AWVALID && M_AXI_AWREADY &&
              M_AXI_WVALID && M_AXI_WREADY);
        cover(f_past_valid && mem_busy_o);
        cover(f_past_valid && int_assert_i && req_mem_i);

        if (!rst_n) begin
            pending_read <= 1'b0;
            pending_store <= 1'b0;
        end else begin
            if (M_AXI_ARVALID && M_AXI_ARREADY) begin
                pending_read <= 1'b1;
                pending_load_type <= load_type;
                pending_addr_index <= mem_addr_i[1:0];
                pending_rd <= rd_addr_i;
                pending_commit <= commit_id_i;
            end
            if (M_AXI_RVALID && M_AXI_RREADY) begin
                pending_read <= 1'b0;
            end
            if (M_AXI_AWVALID && M_AXI_AWREADY) begin
                pending_store <= 1'b1;
            end
            if (M_AXI_BVALID && M_AXI_BREADY) begin
                pending_store <= 1'b0;
            end
        end
    end
endmodule

`default_nettype wire
