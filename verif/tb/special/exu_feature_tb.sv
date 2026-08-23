`include "defines.svh"

// 完整 EXU 功能矩阵默认例化五级执行配置，并在每个外层覆盖率配置中运行。
// P3 定向测试覆盖该宏，使被测模块例化三级流水线的提交编号处理。
`ifndef EXU_FEATURE_DUT_PIPELINE_STAGES
`define EXU_FEATURE_DUT_PIPELINE_STAGES 5
`endif

// EXU级验证只通过exu公开的分发、写回、控制和AXI接口激励各子单元。
module exu_feature_tb;
    localparam int UNIT_ALU    = 0;
    localparam int UNIT_BRU    = 1;
    localparam int UNIT_MUL    = 2;
    localparam int UNIT_DIV    = 3;
    localparam int UNIT_LSU    = 4;
    localparam int UNIT_CSR    = 5;
    localparam int UNIT_BYPASS = 6;
    localparam int UNIT_TOP    = 7;

    logic clk = 1'b0;
    logic rst_n;
    bit lsu_state_recovery_cov_mode;
    always #5 clk = ~clk;

    logic [`INST_ADDR_WIDTH-1:0] inst_addr_i;
    logic inst_len_2_i;
    logic reg_we_i;
    logic [`REG_ADDR_WIDTH-1:0] reg_waddr_i;
    logic csr_we_i;
    logic [`BUS_ADDR_WIDTH-1:0] csr_waddr_i;
    logic [`REG_DATA_WIDTH-1:0] csr_rdata_i;
    logic int_assert_i;
    logic int_jump_i;
    logic [`REG_DATA_WIDTH-1:0] dec_imm_i;
    logic [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    logic alu_wb_ready_i;
    logic mul_wb_ready_i;
    logic div_wb_ready_i;
    logic csr_wb_ready_i;
    logic is_pred_branch_i;
    logic is_pred_jalr_i;
    logic [`INST_ADDR_WIDTH-1:0] pred_target_i;
    logic pred_taken_i;
    logic [1:0] pred_ghr_i;
    logic [`INST_DATA_WIDTH-1:0] inst_i;
    logic [`REG_DATA_WIDTH-1:0] reg1_rdata_i;
    logic hazard_stall_i;
    logic stage3_issue_ticket_valid_i;

    logic req_alu_i;
    logic [`REG_DATA_WIDTH-1:0] alu_op1_i;
    logic [`REG_DATA_WIDTH-1:0] alu_op2_i;
    logic [`ALU_OP_WIDTH-1:0] alu_op_info_i;
    logic [`ALU_RESULT_SEL_WIDTH-1:0] alu_result_sel_i;
    logic [`BYPASS_SRC_WIDTH-1:0] bypass_src_op1_i;
    logic [`BYPASS_SRC_WIDTH-1:0] bypass_src_op2_i;
    logic bypass_bank_op1_i;
    logic bypass_bank_op2_i;
    logic alu_result_bank_i;

    logic req_bjp_i;
    logic bjp_op_jal_i;
    logic bjp_op_beq_i;
    logic bjp_op_bne_i;
    logic bjp_op_blt_i;
    logic bjp_op_bltu_i;
    logic bjp_op_bge_i;
    logic bjp_op_bgeu_i;
    logic bjp_op_jalr_i;
    logic [`INST_ADDR_WIDTH-1:0] bjp_adder_result_i;

    logic [`REG_DATA_WIDTH-1:0] mul_op1_i;
    logic [`REG_DATA_WIDTH-1:0] mul_op2_i;
    logic mul_op_mul_i;
    logic mul_op_mulh_i;
    logic mul_op_mulhsu_i;
    logic mul_op_mulhu_i;
    logic mul_op_clmul_i;
    logic mul_op_clmulh_i;
    logic mul_op_clmulr_i;
    logic req_mul_i;
    logic [`COMMIT_ID_WIDTH-1:0] mul_commit_id_i;

    logic [`REG_DATA_WIDTH-1:0] div_op1_i;
    logic [`REG_DATA_WIDTH-1:0] div_op2_i;
    logic div_op_div_i;
    logic div_op_divu_i;
    logic div_op_rem_i;
    logic div_op_remu_i;
    logic div_op_word_i;
    logic req_div_i;
    logic [`COMMIT_ID_WIDTH-1:0] div_commit_id_i;

    logic req_csr_i;
    logic [`REG_DATA_WIDTH-1:0] csr_op1_i;
    logic csr_csrrw_i;
    logic csr_csrrs_i;
    logic csr_csrrc_i;

    logic req_mem_i;
    logic [`COMMIT_ID_WIDTH-1:0] mem_commit_id_i;
    logic mem_op_lb_i;
    logic mem_op_lh_i;
    logic mem_op_lw_i;
    logic mem_op_lbu_i;
    logic mem_op_lhu_i;
    logic mem_op_lwu_i;
    logic mem_op_ld_i;
    logic mem_op_load_i;
    logic mem_op_store_i;
    logic mem_op_sb_i;
    logic mem_op_sh_i;
    logic mem_op_sw_i;
    logic mem_op_sd_i;
    logic mem_op_amo_i;
    logic [`AMO_OP_WIDTH-1:0] mem_amo_op_i;
    logic mem_op_amo_d_i;
    logic [`BUS_ADDR_WIDTH-1:0] mem_addr_i;
    logic [`REG_DATA_WIDTH-1:0] mem_wdata_i;
    logic [(`BUS_DATA_WIDTH/8)-1:0] mem_wmask_i;
    logic mem_misaligned_load_i;
    logic mem_misaligned_store_i;
    logic lsu_hot_cache_hit_i;
    logic lsu_hot_cache_way_i;
    logic lsu_hot_cache_snoop_valid_i;
    logic [`BUS_ADDR_WIDTH-1:0] lsu_hot_cache_snoop_addr_i;

    logic sys_op_nop_i;
    logic sys_op_mret_i;
    logic sys_op_ecall_i;
    logic sys_op_ebreak_i;
    logic sys_op_fence_i;
    logic sys_op_dret_i;

    wire mem_stall_o;
    wire [`REG_DATA_WIDTH-1:0] alu_reg_wdata_o;
    wire alu_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] alu_reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] alu_commit_id_o;
    wire alu_agu_forward_valid_o;
    wire [`BUS_ADDR_WIDTH-1:0] alu_agu_forward_data_o;
    wire alu_bypass_valid_o;
    wire alu_agu_forward_arch_valid_o;
    wire [`REG_DATA_WIDTH-1:0] mul_reg_wdata_o;
    wire mul_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] mul_reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] mul_commit_id_o;
    wire [`REG_DATA_WIDTH-1:0] div_reg_wdata_o;
    wire div_reg_we_o;
    wire [`REG_ADDR_WIDTH-1:0] div_reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] div_commit_id_o;
    wire [`REG_DATA_WIDTH-1:0] lsu_reg_wdata_o;
    wire lsu_reg_we_o;
    wire lsu_bypass_hot_valid_o;
    wire lsu_bypass_ticket_valid_o;
    wire lsu_dtcm_bypass_lookahead_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] lsu_dtcm_bypass_lookahead_commit_id_o;
    wire [`REG_ADDR_WIDTH-1:0] lsu_reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] lsu_commit_id_o;
    wire alu_bypass_bank_o;
    wire mul_bypass_valid_o;
    wire [`COMMIT_ID_WIDTH-1:0] mul_bypass_commit_id_o;
    wire [`REG_DATA_WIDTH-1:0] csr_reg_wdata_o;
    wire [`REG_ADDR_WIDTH-1:0] csr_reg_waddr_o;
    wire [`COMMIT_ID_WIDTH-1:0] csr_commit_id_o;
    wire csr_reg_we_o;
    wire [`REG_DATA_WIDTH-1:0] csr_wdata_o;
    wire csr_we_o;
    wire [`BUS_ADDR_WIDTH-1:0] csr_waddr_o;
    wire stall_flag_o;
    wire jump_flag_o;
    wire [`INST_ADDR_WIDTH-1:0] bru_jump_addr_o;
    wire [`INST_ADDR_WIDTH-1:0] jump_sequential_addr_o;
    wire bp_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] bp_update_pc_o;
    wire bp_update_taken_o;
    wire bp_update_static_taken_o;
    wire bp_update_backward_o;
    wire jalr_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] jalr_update_pc_o;
    wire [`INST_ADDR_WIDTH-1:0] jalr_update_target_o;
    wire bp_enh_update_valid_o;
    wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_pc_o;
    wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_target_o;
    wire [`INST_ADDR_WIDTH-1:0] bp_enh_update_next_o;
    wire [`BP_KIND_WIDTH-1:0] bp_enh_update_kind_o;
    wire bp_enh_update_taken_o;
    wire [1:0] bp_enh_update_ghr_o;
    wire mem_store_busy_o;
    wire lsu_hot_cache_ready_o;
    wire lsu_hot_cache_meta_valid_o;
    wire [`BUS_ADDR_WIDTH-1:0] lsu_hot_cache_meta_addr_o;
    wire lsu_hot_cache_meta_way_o;
    wire lsu_hot_cache_meta_clear_o;
    wire lsu_hot_cache_meta_live_store_valid_o;
    wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
        lsu_hot_cache_meta_live_store_beat_o;
    wire lsu_hot_cache_meta_queued_store_valid_o;
    wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
        lsu_hot_cache_meta_queued_store_beat_o;
    wire lsu_hot_cache_meta_split_store_valid_o;
    wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
        lsu_hot_cache_meta_split_store_beat_o;
    wire lsu_hot_cache_meta_fill_valid_o;
    wire [`DTCM_ADDR_WIDTH-$clog2(`BUS_DATA_WIDTH/8)-1:0]
        lsu_hot_cache_meta_fill_beat_o;
    wire exu_op_ecall_o;
    wire exu_op_ebreak_o;
    wire exu_op_mret_o;
    wire misaligned_load_o;
    wire misaligned_store_o;
    wire misaligned_fetch_o;
    wire flush_flag_o;

    wire [`BUS_ID_WIDTH-1:0] M_AXI_AWID;
    wire [`BUS_ADDR_WIDTH-1:0] M_AXI_AWADDR;
    wire [7:0] M_AXI_AWLEN;
    wire [2:0] M_AXI_AWSIZE;
    wire [1:0] M_AXI_AWBURST;
    wire M_AXI_AWLOCK;
    wire [`AMO_OP_WIDTH-1:0] M_AXI_AWATOP;
    wire [3:0] M_AXI_AWCACHE;
    wire [2:0] M_AXI_AWPROT;
    wire [3:0] M_AXI_AWQOS;
    wire M_AXI_AWVALID;
    logic M_AXI_AWREADY;
    wire [`BUS_DATA_WIDTH-1:0] M_AXI_WDATA;
    wire [(`BUS_DATA_WIDTH/8)-1:0] M_AXI_WSTRB;
    wire M_AXI_WLAST;
    wire M_AXI_WVALID;
    logic M_AXI_WREADY;
    logic [`BUS_ID_WIDTH-1:0] M_AXI_BID;
    logic [1:0] M_AXI_BRESP;
    logic M_AXI_BVALID;
    wire M_AXI_BREADY;
    wire [`BUS_ID_WIDTH-1:0] M_AXI_ARID;
    wire [`BUS_ADDR_WIDTH-1:0] M_AXI_ARADDR;
    wire [7:0] M_AXI_ARLEN;
    wire [2:0] M_AXI_ARSIZE;
    wire [1:0] M_AXI_ARBURST;
    wire M_AXI_ARLOCK;
    wire [`AMO_OP_WIDTH-1:0] M_AXI_ARATOP;
    wire [3:0] M_AXI_ARCACHE;
    wire [2:0] M_AXI_ARPROT;
    wire [3:0] M_AXI_ARQOS;
    wire M_AXI_ARVALID;
    logic M_AXI_ARREADY;
    logic [`BUS_ID_WIDTH-1:0] M_AXI_RID;
    logic [`BUS_DATA_WIDTH-1:0] M_AXI_RDATA;
    logic [1:0] M_AXI_RRESP;
    logic M_AXI_RLAST;
    logic M_AXI_RVALID;
    wire M_AXI_RREADY;
    // 当前 EXU/LSU 接口包含 DTCM 读取命中信号。
    // 使用 AXI 的功能用例保持该信号为低，片上系统用例另行检查命中行为。
    logic axi_arready_enable;
    // AXI 读地址和读数据使用独立通道。
    // 前一笔 R 响应被接受时允许新的 AR 请求进入，以检查 LSU 读 FIFO 的并发推入和弹出。
    assign M_AXI_ARREADY = axi_arready_enable;

    logic [`BUS_DATA_WIDTH-1:0] axi_read_word;
    bit axi_auto_read_response_enable;
    logic [`BUS_ADDR_WIDTH-1:0] captured_awaddr;
    logic [`BUS_DATA_WIDTH-1:0] captured_wdata;
    logic [(`BUS_DATA_WIDTH/8)-1:0] captured_wstrb;
    logic captured_aw;
    logic captured_w;
    logic [`BUS_ADDR_WIDTH-1:0] captured_awaddr_log [0:7];
    logic [`BUS_ADDR_WIDTH-1:0] captured_araddr_log [0:7];
    logic [`BUS_DATA_WIDTH-1:0] captured_wdata_log [0:7];
    logic [(`BUS_DATA_WIDTH/8)-1:0] captured_wstrb_log [0:7];
    int captured_aw_count;
    int captured_ar_count;
    int captured_w_count;
    bit paired_write_response_mode;
    logic paired_write_aw_seen;
    logic paired_write_w_seen;

    int pass_count;
    int fail_count;

    covergroup exu_cg with function sample(
        int unit_id, int alu_kind, int branch_kind, int mul_kind,
        int div_kind, bit divzero, int lsu_kind, int csr_kind,
        bit backpressure);
        option.per_instance = 1;
        cp_unit: coverpoint unit_id {
            bins units[] = {[0:7]};
            ignore_bins p3_no_bypass = {UNIT_BYPASS}
                iff (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3);
        }
        cp_alu: coverpoint alu_kind iff (unit_id == UNIT_ALU) {
            bins base_ops[] = {[0:12]};
            bins zba_ops[] = {[13:15]};
            bins zbb_ops[] = {[16:32]};
            bins zbs_ops[] = {[33:36]};
        }
        cp_branch: coverpoint branch_kind iff (unit_id == UNIT_BRU) {
            bins branch_ops[] = {[0:11]};
        }
        cp_mul: coverpoint mul_kind iff (unit_id == UNIT_MUL) {
            bins architectural_ops[] = {[0:3]};
            bins pipeline_features[] = {[4:7]};
            bins invalid_op_protection = {8};
            bins combined_low_result_select = {9};
            ignore_bins p3_unavailable_features = {4, 6}
                iff (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3);
        }
        cp_div: coverpoint div_kind iff (unit_id == UNIT_DIV) {
            bins div_ops[] = {[0:3]};
        }
        cp_divzero: coverpoint divzero iff (unit_id == UNIT_DIV);
        cp_lsu: coverpoint lsu_kind iff (unit_id == UNIT_LSU) {
            bins aligned_load_store[] = {[0:7]};
            bins split_access[] = {[8:9]};
            bins hot_cache[] = {[10:11]};
            bins lr_sc[] = {[12:14]};
            bins amo_rmw[] = {[15:23]};
        }
        cp_csr: coverpoint csr_kind iff (unit_id == UNIT_CSR) {
            bins csr_ops[] = {[0:2]};
        }
        cp_backpressure: coverpoint backpressure;
    endgroup

    exu_cg coverage = new;

    exu #(
        .PIPELINE_STAGES(`EXU_FEATURE_DUT_PIPELINE_STAGES),
        .ENABLE_RV64(`IS_RV64),
        .ENABLE_ZBA(1'b1),
        .ENABLE_ZBB(1'b1),
        .ENABLE_ZBS(1'b1),
        .ENABLE_ZBC(1'b1),
        .ENABLE_C(1'b1),
        .ENABLE_A(1'b1),
        .ENABLE_MISALIGNED_DATA(1'b1),
        .ENABLE_LSU_HOT_CACHE(1'b1),
        .ENABLE_DTCM_LOAD_LOOKAHEAD(1'b1),
        .LSU_HOT_CACHE_DEPTH(4),
        .LSU_HOT_CACHE_WAYS(2),
        .ENABLE_BPU_LEGACY(1'b0),
        .ENABLE_BPU_ENHANCED(1'b1),
        .BPU_GHR_BITS(2)
    ) dut (
        // 单元测试接口使用具名连接，新增接口信号时不会静默改变原有端口连接关系。
        .alu_ticket_valid_o(),
        .mul_ticket_valid_o(),
        .div_ticket_valid_o(),
        .lsu_bypass_hot_valid_o(lsu_bypass_hot_valid_o),
        .lsu_hot_cache_ready_o(lsu_hot_cache_ready_o),
        .lsu_pending_reg_waddr_o(),
        .lsu_pending_commit_id_o(),
        .lsu_pending_ticket_valid_o(),
        .lsu_hot_reg_waddr_o(),
        .lsu_hot_commit_id_o(),
        .lsu_hot_ticket_valid_o(),
        .lsu_dtcm_bypass_lookahead_valid_o
            (lsu_dtcm_bypass_lookahead_valid_o),
        .lsu_dtcm_bypass_lookahead_commit_id_o
            (lsu_dtcm_bypass_lookahead_commit_id_o),
        .lsu_bypass_bank_data_o(),
        .csr_ticket_valid_o(),
        .bru_jump_flag_o(),
        .bru_jump_addr_o(bru_jump_addr_o),
        .bru_ifu_generic_redirect_o(),
        .bru_cond_taken_redirect_o(),
        .bru_cond_rollback_redirect_o(),
        .*
    );

    // 额外例化产品实际使用参数的 LSU。功能矩阵例化启用全部扩展，
    // 其生成结构与产品配置不同，不能直接为产品配置的公共写通道提供覆盖数据。
    // 该例化复用相同访存激励，输出端口不参与检查，仅用于记录产品参数下的状态更新。
    wire product_lsu_mem_stall;
    wire product_lsu_mem_busy;
    wire [4:0] product_lsu_rd_addr = reg_waddr_i;
    exu_lsu #(
        .ENABLE_RV64(`IS_RV64),
        .ENABLE_A(1'b0),
        .ENABLE_MISALIGNED_DATA(1'b0),
        .ENABLE_LSU_HOT_CACHE(1'b0),
        .LSU_HOT_CACHE_DEPTH(2),
        .LSU_HOT_CACHE_WAYS(1),
        .COMPACT_STAGE3_WADDR(`EXU_FEATURE_DUT_PIPELINE_STAGES == 3),
        .PIPELINE_STAGES(`EXU_FEATURE_DUT_PIPELINE_STAGES),
        .ENABLE_BPU_ENHANCED(1'b0),
        .ENABLE_DTCM_LOAD_LOOKAHEAD(1'b0)
    ) product_lsu_cov (
        .clk,
        .rst_n,
        .req_mem_i,
        .mem_op_lb_i,
        .mem_op_lh_i,
        .mem_op_lw_i,
        .mem_op_lbu_i,
        .mem_op_lhu_i,
        .mem_op_lwu_i,
        .mem_op_ld_i,
        .mem_op_load_i,
        .mem_op_store_i,
        .mem_op_sb_i,
        .mem_op_sh_i,
        .mem_op_sw_i,
        .mem_op_sd_i,
        .mem_op_amo_i,
        .mem_amo_op_i,
        .mem_op_amo_d_i,
        .rd_addr_i(product_lsu_rd_addr),
        .mem_addr_i,
        .mem_wdata_i,
        .mem_wmask_i,
        .commit_id_i(mem_commit_id_i),
        .stage3_ticket_valid_i(stage3_issue_ticket_valid_i),
        .int_assert_i(int_assert_i),
        .mem_stall_o(product_lsu_mem_stall),
        .mem_busy_o(product_lsu_mem_busy),
        .lsu_hot_cache_hit_i(1'b0),
        .lsu_hot_cache_way_i(1'b0),
        .lsu_hot_cache_ready_o(),
        .lsu_hot_cache_meta_valid_o(),
        .lsu_hot_cache_meta_addr_o(),
        .lsu_hot_cache_meta_way_o(),
        .lsu_hot_cache_meta_clear_o(),
        .lsu_hot_cache_meta_live_store_valid_o(),
        .lsu_hot_cache_meta_live_store_beat_o(),
        .lsu_hot_cache_meta_queued_store_valid_o(),
        .lsu_hot_cache_meta_queued_store_beat_o(),
        .lsu_hot_cache_meta_split_store_valid_o(),
        .lsu_hot_cache_meta_split_store_beat_o(),
        .lsu_hot_cache_meta_fill_valid_o(),
        .lsu_hot_cache_meta_fill_beat_o(),
        .reg_wdata_o(),
        .reg_we_o(),
        .reg_hot_we_o(),
        .reg_pending_waddr_o(),
        .pending_commit_id_o(),
        .pending_ticket_valid_o(),
        .reg_hot_waddr_o(),
        .hot_commit_id_o(),
        .hot_ticket_valid_o(),
        .reg_dtcm_bypass_lookahead_valid_o(),
        .reg_dtcm_bypass_lookahead_commit_id_o(),
        .reg_waddr_o(),
        .commit_id_o(),
        .M_AXI_AWADDR(),
        .M_AXI_AWPROT(),
        .M_AXI_AWVALID(),
        .M_AXI_AWREADY(M_AXI_AWREADY),
        .M_AXI_WDATA(),
        .M_AXI_WSTRB(),
        .M_AXI_WVALID(),
        .M_AXI_WREADY(M_AXI_WREADY),
        .M_AXI_BRESP(M_AXI_BRESP),
        .M_AXI_BVALID(M_AXI_BVALID),
        .M_AXI_BREADY(),
        .M_AXI_ARADDR(),
        .M_AXI_ARPROT(),
        .M_AXI_ARVALID(),
        .M_AXI_ARREADY(M_AXI_ARREADY),
        .M_AXI_RDATA(M_AXI_RDATA),
        .M_AXI_RRESP(M_AXI_RRESP),
        .M_AXI_RVALID(M_AXI_RVALID),
        .M_AXI_RREADY()
    );

    task automatic clear_requests();
        req_alu_i = 0;
        alu_op_info_i = '0;
        alu_result_sel_i = `ALU_RESULT_ZERO;
        bypass_src_op1_i = `BYPASS_SRC_NONE;
        bypass_src_op2_i = `BYPASS_SRC_NONE;
        req_bjp_i = 0;
        bjp_op_jal_i = 0;
        bjp_op_beq_i = 0;
        bjp_op_bne_i = 0;
        bjp_op_blt_i = 0;
        bjp_op_bltu_i = 0;
        bjp_op_bge_i = 0;
        bjp_op_bgeu_i = 0;
        bjp_op_jalr_i = 0;
        req_mul_i = 0;
        mul_op_mul_i = 0;
        mul_op_mulh_i = 0;
        mul_op_mulhsu_i = 0;
        mul_op_mulhu_i = 0;
        mul_op_clmul_i = 0;
        mul_op_clmulh_i = 0;
        mul_op_clmulr_i = 0;
        req_div_i = 0;
        div_op_div_i = 0;
        div_op_divu_i = 0;
        div_op_rem_i = 0;
        div_op_remu_i = 0;
        req_csr_i = 0;
        csr_csrrw_i = 0;
        csr_csrrs_i = 0;
        csr_csrrc_i = 0;
        req_mem_i = 0;
        mem_op_lb_i = 0;
        mem_op_lh_i = 0;
        mem_op_lw_i = 0;
        mem_op_lbu_i = 0;
        mem_op_lhu_i = 0;
        mem_op_lwu_i = 0;
        mem_op_ld_i = 0;
        mem_op_load_i = 0;
        mem_op_store_i = 0;
        mem_op_sb_i = 0;
        mem_op_sh_i = 0;
        mem_op_sw_i = 0;
        mem_op_sd_i = 0;
        mem_op_amo_i = 0;
        mem_amo_op_i = `AMO_OP_NONE;
        mem_op_amo_d_i = 0;
        mem_misaligned_load_i = 0;
        mem_misaligned_store_i = 0;
        lsu_hot_cache_hit_i = 0;
        lsu_hot_cache_way_i = 0;
        lsu_hot_cache_snoop_valid_i = 0;
        lsu_hot_cache_snoop_addr_i = 0;
        sys_op_fence_i = 0;
        is_pred_branch_i = 0;
        is_pred_jalr_i = 0;
        pred_taken_i = 0;
        pred_target_i = 0;
        pred_ghr_i = 0;
    endtask

    task automatic check32(
        input string name, input logic [31:0] expected,
        input logic [31:0] actual);
        if (actual === expected) begin
            pass_count++;
            $display("EXU_PASS %s expected=%08x actual=%08x",
                     name, expected, actual);
        end else begin
            fail_count++;
            $error("EXU_FAIL %s expected=%08x actual=%08x",
                   name, expected, actual);
        end
    endtask

    task automatic check_bit(
        input string name, input logic expected, input logic actual);
        if (actual === expected) begin
            pass_count++;
            $display("EXU_PASS %s expected=%0b actual=%0b",
                     name, expected, actual);
        end else begin
            fail_count++;
            $error("EXU_FAIL %s expected=%0b actual=%0b",
                   name, expected, actual);
        end
    endtask

    function automatic logic [`REG_ADDR_WIDTH-1:0]
        expected_completion_waddr(input logic [`REG_ADDR_WIDTH-1:0] waddr);
        if (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) begin
            expected_completion_waddr = `ZeroReg;
        end else begin
            expected_completion_waddr = waddr;
        end
    endfunction

    task automatic run_alu(
        input int kind, input int op_bit, input logic [4:0] result_sel,
        input logic [31:0] a, input logic [31:0] b,
        input logic [31:0] expected, input string name);
        @(negedge clk);
        clear_requests();
        reg_we_i = 1;
        reg_waddr_i = 5'd9;
        commit_id_i = 3'd3;
        alu_op1_i = a;
        alu_op2_i = b;
        alu_op_info_i[op_bit] = 1'b1;
        alu_result_sel_i = result_sel;
        req_alu_i = 1;
        #1;
        check_bit({name, " valid"}, 1'b1, alu_reg_we_o);
        check32({name, " result"}, expected, alu_reg_wdata_o);
        check32({name, " rd/cid"},
                {24'd0, 3'd3, expected_completion_waddr(5'd9)},
                {24'd0, alu_commit_id_o, alu_reg_waddr_o});
        check_bit(
            {name, " AGU-forward valid"},
            (op_bit == `ALU_OP_ADD) || (op_bit == `ALU_OP_SUB) ||
            (op_bit == `ALU_OP_LUI) || (op_bit == `ALU_OP_AUIPC) ||
            (op_bit == `ALU_OP_SH1ADD) || (op_bit == `ALU_OP_SH2ADD) ||
            (op_bit == `ALU_OP_SH3ADD),
            alu_agu_forward_valid_o);
        if ((op_bit == `ALU_OP_ADD) || (op_bit == `ALU_OP_SUB) ||
            (op_bit == `ALU_OP_LUI) || (op_bit == `ALU_OP_AUIPC) ||
            (op_bit == `ALU_OP_SH1ADD) || (op_bit == `ALU_OP_SH2ADD) ||
            (op_bit == `ALU_OP_SH3ADD)) begin
            check32({name, " AGU-forward data"}, expected,
                    alu_agu_forward_data_o);
        end
        coverage.sample(UNIT_ALU, kind, 0, 0, 0, 0, 0, 0, 0);
        @(negedge clk);
        clear_requests();
    endtask

    task automatic run_branch(
        input int kind, input logic [31:0] a, input logic [31:0] b,
        input logic expected_taken, input string name);
        logic actual_branch_taken;
        @(negedge clk);
        clear_requests();
        inst_addr_i = 32'h0000_1000;
        bjp_adder_result_i = 32'h0000_1800;
        dec_imm_i = 0;
        alu_op1_i = a;
        alu_op2_i = b;
        req_bjp_i = 1;
        case (kind)
            0: bjp_op_beq_i = 1;
            1: bjp_op_bne_i = 1;
            2: bjp_op_blt_i = 1;
            3: bjp_op_bge_i = 1;
            4: bjp_op_bltu_i = 1;
            5: bjp_op_bgeu_i = 1;
            6: bjp_op_jalr_i = 1;
            default: begin
                bjp_op_beq_i = 1;
                is_pred_branch_i = 1;
                pred_taken_i = 1;
                pred_target_i = 32'h0000_1800;
            end
        endcase
        // 三级流水线复用算术逻辑单元比较结果，testbench 必须提供 dispatch 已经生成的比较操作位。
        if (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) begin
            case (kind)
                0, 1: alu_op_info_i[`ALU_OP_SUB] = 1'b1;
                2, 3: alu_op_info_i[`ALU_OP_SLT] = 1'b1;
                4, 5: alu_op_info_i[`ALU_OP_SLTU] = 1'b1;
                default: alu_op_info_i = alu_op_info_i;
            endcase
        end
        if (kind == 6) begin
            reg1_rdata_i = a;
            dec_imm_i = b;
        end
        #1;
        check_bit({name, " redirect"}, expected_taken, jump_flag_o);
        if (expected_taken) begin
            check32({name, " target"},
                    (kind == 6) ? ((a + b) & 32'hffff_fffe) :
                                  ((kind == 7) ? 32'h0000_1004 :
                                                 32'h0000_1800),
                    bru_jump_addr_o);
        end
        coverage.sample(UNIT_BRU, 0, kind, 0, 0, 0, 0, 0, 0);
        @(negedge clk);
        actual_branch_taken = (kind == 7) ? 1'b0 : expected_taken;
        if ((kind <= 5) || (kind == 7)) begin
            check_bit({name, " predictor update valid"}, 1,
                      bp_update_valid_o);
            check32({name, " predictor update PC"}, 32'h0000_1000,
                    bp_update_pc_o);
            check_bit({name, " predictor update taken"},
                      actual_branch_taken, bp_update_taken_o);
            check_bit({name, " predictor static-taken"},
                      (kind == 1) || (kind == 5),
                      bp_update_static_taken_o);
            check_bit({name, " predictor backward"}, 0,
                      bp_update_backward_o);
            check_bit({name, " enhanced update valid"}, 1,
                      bp_enh_update_valid_o);
            check32({name, " enhanced update PC"}, 32'h0000_1000,
                    bp_enh_update_pc_o);
            check32({name, " enhanced update target"}, 32'h0000_1800,
                    bp_enh_update_target_o);
            check32({name, " enhanced update next"}, 32'h0000_1004,
                    bp_enh_update_next_o);
            check32({name, " enhanced update kind"}, `BPKIND_BRANCH,
                    bp_enh_update_kind_o);
            check_bit({name, " enhanced update taken"},
                      actual_branch_taken, bp_enh_update_taken_o);
        end
        if (kind == 6) begin
            check_bit("JALR update valid", 1, jalr_update_valid_o);
            check32("JALR update PC", 32'h0000_1000,
                    jalr_update_pc_o);
            check32("JALR update target", (a + b) & 32'hffff_fffe,
                    jalr_update_target_o);
            check_bit("JALR enhanced update valid", 1,
                      bp_enh_update_valid_o);
            check32("JALR enhanced update kind", `BPKIND_INDIRECT,
                    bp_enh_update_kind_o);
        end
        clear_requests();
    endtask

    task automatic run_bru_controls();
        @(negedge clk);
        clear_requests();
        inst_addr_i = 32'h0000_3000;
        sys_op_fence_i = 1;
        #1;
        check_bit("FENCE redirect valid", 1, jump_flag_o);
        check32("FENCE redirect address", 32'h0000_3004,
                bru_jump_addr_o);
        check32("FENCE sequential address", 32'h0000_3008,
                jump_sequential_addr_o);
        coverage.sample(UNIT_BRU, 0, 8, 0, 0, 0, 0, 0, 0);

        @(negedge clk);
        clear_requests();
        inst_addr_i = 32'h0000_4000;
        req_bjp_i = 1;
        bjp_op_jalr_i = 1;
        reg1_rdata_i = 32'h0000_5001;
        dec_imm_i = 32'd4;
        is_pred_jalr_i = 1;
        pred_target_i = 32'h0000_6000;
        #1;
        check_bit("predicted JALR target-miss redirect", 1, jump_flag_o);
        check32("predicted JALR corrected target", 32'h0000_5004,
                bru_jump_addr_o);
        check32("predicted JALR sequential target", 32'h0000_5008,
                jump_sequential_addr_o);
        coverage.sample(UNIT_BRU, 0, 9, 0, 0, 0, 0, 0, 0);
        @(negedge clk);
        check_bit("predicted JALR update valid", 1, jalr_update_valid_o);
        check32("predicted JALR update target", 32'h0000_5004,
                jalr_update_target_o);

        clear_requests();
        inst_addr_i = 32'h0000_7000;
        bjp_adder_result_i = 32'h0000_7801;
        alu_op1_i = 32'd11;
        alu_op2_i = 32'd11;
        req_bjp_i = 1;
        bjp_op_beq_i = 1;
        #1;
        check_bit("misaligned branch exception", 1, misaligned_fetch_o);
        check_bit("misaligned branch redirect suppressed", 0, jump_flag_o);
        check_bit("misaligned branch flush retained", 1, flush_flag_o);
        coverage.sample(UNIT_BRU, 0, 10, 0, 0, 0, 0, 0, 0);
        @(negedge clk);
        clear_requests();

        inst_addr_i = 32'h0000_7100;
        inst_len_2_i = 1;
        bjp_adder_result_i = 32'h0000_7802;
        alu_op1_i = 32'd11;
        alu_op2_i = 32'd11;
        req_bjp_i = 1;
        bjp_op_beq_i = 1;
        pred_taken_i = 0;
        #1;
        check_bit("compressed-aligned branch accepted", 1, jump_flag_o);
        check_bit("compressed-aligned branch exception", 0,
                  misaligned_fetch_o);
        check32("compressed branch sequential target", 32'h0000_7806,
                jump_sequential_addr_o);
        coverage.sample(UNIT_BRU, 0, 11, 0, 0, 0, 0, 0, 0);
        @(negedge clk);
        inst_len_2_i = 0;
        clear_requests();
    endtask

    task automatic run_mul(
        input int kind, input logic [31:0] a, input logic [31:0] b,
        input logic [31:0] expected);
        int timeout;
        @(negedge clk);
        clear_requests();
        reg_waddr_i = 5'd10 + kind;
        mul_commit_id_i = kind[2:0];
        mul_op1_i = a;
        mul_op2_i = b;
        case (kind)
            0: mul_op_mul_i = 1;
            1: mul_op_mulh_i = 1;
            2: mul_op_mulhsu_i = 1;
            default: mul_op_mulhu_i = 1;
        endcase
        req_mul_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!mul_reg_we_o && timeout < 100) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!mul_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL MUL%0d timed out", kind);
        end else begin
            check32($sformatf("MUL%0d result", kind),
                    expected, mul_reg_wdata_o);
            check32($sformatf("MUL%0d rd/cid", kind),
                    ((kind & ((1 << `COMMIT_ID_WIDTH) - 1)) << 5) |
                    expected_completion_waddr(10 + kind),
                    {24'd0, mul_commit_id_o, mul_reg_waddr_o});
            check_bit($sformatf("MUL%0d bypass valid", kind),
                      (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) ? 1'b0 : 1'b1,
                      mul_bypass_valid_o);
            check32($sformatf("MUL%0d bypass commit", kind),
                    kind & ((1 << `COMMIT_ID_WIDTH) - 1),
                    mul_bypass_commit_id_o);
        end
        coverage.sample(UNIT_MUL, 0, 0, kind, 0, 0, 0, 0, 0);
        @(negedge clk);
    endtask

    task automatic run_zbc(
        input int kind, input logic [31:0] a, input logic [31:0] b,
        input logic [31:0] expected);
        int timeout;
        @(negedge clk);
        clear_requests();
        reg_waddr_i = 5'd22 + kind;
        mul_commit_id_i = kind[2:0];
        mul_op1_i = a;
        mul_op2_i = b;
        case (kind)
            0: mul_op_clmul_i = 1;
            1: mul_op_clmulh_i = 1;
            default: mul_op_clmulr_i = 1;
        endcase
        req_mul_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!mul_reg_we_o && timeout < 100) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!mul_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL ZBC%0d timed out", kind);
        end else begin
            check32($sformatf("ZBC%0d result", kind), expected,
                    mul_reg_wdata_o);
            check32($sformatf("ZBC%0d rd/cid", kind),
                    ((kind & ((1 << `COMMIT_ID_WIDTH) - 1)) << 5) |
                    (22 + kind),
                    {24'd0, mul_commit_id_o, mul_reg_waddr_o});
            check_bit($sformatf("ZBC%0d bypass valid", kind),
                      (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) ? 1'b0 : 1'b1,
                      mul_bypass_valid_o);
            // P5 单独寄存 Zbc 提交编号，因此旁路提交编号不依赖响应写地址选择信号。
            if (`EXU_FEATURE_DUT_PIPELINE_STAGES != 3) begin
                check32($sformatf("ZBC%0d bypass commit", kind),
                        kind & ((1 << `COMMIT_ID_WIDTH) - 1),
                        mul_bypass_commit_id_o);
            end
        end
        @(negedge clk);
    endtask

    task automatic run_zbc_backpressure();
        int timeout;
        logic [31:0] held_wdata;
        logic [`REG_ADDR_WIDTH-1:0] held_waddr;
        logic [`COMMIT_ID_WIDTH-1:0] held_commit_id;

        // Zbc 按本地十六位分段完成计算，在共享 MUL 写回端口接受结果前必须保持结果数据和提交编号。
        @(negedge clk);
        clear_requests();
        mul_wb_ready_i = 1'b1;
        reg_waddr_i = 5'd28;
        mul_commit_id_i = 3'd5;
        mul_op1_i = 32'h8000_0001;
        mul_op2_i = 32'h0001_0001;
        mul_op_clmul_i = 1'b1;
        req_mul_i = 1'b1;

        @(negedge clk);
        clear_requests();
        mul_wb_ready_i = 1'b0;
        timeout = 0;
        while (!mul_reg_we_o && timeout < 100) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!mul_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL ZBC backpressure timed out");
        end else begin
            check32("ZBC backpressure held result", 32'h8001_0001,
                    mul_reg_wdata_o);
            check32("ZBC backpressure held rd/cid",
                    ((5 & ((1 << `COMMIT_ID_WIDTH) - 1)) << 5) | 28,
                    {24'd0, mul_commit_id_o, mul_reg_waddr_o});
            check_bit("ZBC backpressure no dispatch stall", 1'b0,
                      stall_flag_o);
            check_bit("ZBC backpressure bypass suppressed", 1'b0,
                      mul_bypass_valid_o);
            held_wdata = mul_reg_wdata_o;
            held_waddr = mul_reg_waddr_o;
            held_commit_id = mul_commit_id_o;
        end

        @(posedge clk);
        #1;
        check_bit("ZBC backpressure remains valid", 1'b1, mul_reg_we_o);
        check32("ZBC backpressure result stable", held_wdata,
                mul_reg_wdata_o);
        check32("ZBC backpressure metadata stable",
                {24'd0, held_commit_id, held_waddr},
                {24'd0, mul_commit_id_o, mul_reg_waddr_o});

        @(negedge clk);
        mul_wb_ready_i = 1'b1;
        #1;
        check_bit("ZBC backpressure release bypass",
                  (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) ? 1'b0 : 1'b1,
                  mul_bypass_valid_o);
        @(posedge clk);
        #1;
        check_bit("ZBC backpressure completion consumed", 1'b0,
                  mul_reg_we_o);
        @(negedge clk);
    endtask

    task automatic run_zbc_zero_destination();
        // P3 使用已经接受的提交编号标识该请求，rd=x0 请求没有有效提交编号，因此此处应为零。
        @(negedge clk);
        clear_requests();
        mul_wb_ready_i = 1'b1;
        if (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) begin
            stage3_issue_ticket_valid_i = 1'b0;
        end
        reg_waddr_i = `ZeroReg;
        mul_commit_id_i = 3'd7;
        mul_op1_i = 32'h8000_0001;
        mul_op2_i = 32'h0001_0001;
        mul_op_clmulh_i = 1'b1;
        req_mul_i = 1'b1;
        @(negedge clk);
        clear_requests();
        repeat (6) begin
            @(posedge clk);
            #1;
            check_bit("ZBC rd=x0 write suppressed", 1'b0, mul_reg_we_o);
            check_bit("ZBC rd=x0 bypass suppressed", 1'b0,
                      mul_bypass_valid_o);
        end
        if (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) begin
            stage3_issue_ticket_valid_i = 1'b1;
        end
        @(negedge clk);
    endtask

    task automatic run_zbc_p3_ticket();
        int timeout;

        if (`EXU_FEATURE_DUT_PIPELINE_STAGES != 3) begin
            return;
        end
        // 请求被接受后立即撤销输入提交编号，已经寄存的 Zbc 结果仍须保持接收时的提交编号。
        @(negedge clk);
        clear_requests();
        stage3_issue_ticket_valid_i = 1'b1;
        reg_waddr_i = 5'd29;
        mul_commit_id_i = 3'd6;
        mul_op1_i = 32'h8000_0001;
        mul_op2_i = 32'h0001_0001;
        mul_op_clmulr_i = 1'b1;
        req_mul_i = 1'b1;
        @(posedge clk);
        #1;
        stage3_issue_ticket_valid_i = 1'b0;
        clear_requests();
        timeout = 0;
        while (!mul_reg_we_o && timeout < 100) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check_bit("P3 ZBC ticket completion", 1'b1, mul_reg_we_o);
        if (mul_reg_we_o) begin
            check32("P3 ZBC ticket result", 32'h0001_0001,
                    mul_reg_wdata_o);
            check32("P3 ZBC ticket rd/cid",
                    ((6 & ((1 << `COMMIT_ID_WIDTH) - 1)) << 5) | 29,
                    {24'd0, mul_commit_id_o, mul_reg_waddr_o});
        end
        @(negedge clk);
        stage3_issue_ticket_valid_i = 1'b1;
    endtask

    task automatic run_mul_invalid_op();
        int timeout;

        // 提交未选择任何乘法类型的无效请求，检查保护分支返回零，
        // 同时确认结果附属信息仍与该请求一致。
        @(negedge clk);
        clear_requests();
        reg_waddr_i = 5'd19;
        mul_commit_id_i = 3'd3;
        mul_op1_i = 32'h1234_5678;
        mul_op2_i = 32'h8765_4321;
        req_mul_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!mul_reg_we_o && timeout < 20) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!mul_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL invalid MUL operation timed out");
        end else begin
            check32("invalid MUL operation result", 32'd0,
                    mul_reg_wdata_o);
            check32("invalid MUL operation rd/cid",
                    {24'd0, 3'd3, expected_completion_waddr(5'd19)},
                    {24'd0, mul_commit_id_o, mul_reg_waddr_o});
            check_bit("invalid MUL operation bypass valid",
                      (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) ? 1'b0 : 1'b1,
                      mul_bypass_valid_o);
            check32("invalid MUL operation bypass commit", 3'd3,
                    mul_bypass_commit_id_o);
        end
        coverage.sample(UNIT_MUL, 0, 0, 8, 0, 0, 0, 0, 0);
        @(negedge clk);
    endtask

    task automatic run_mul_combined_low_select();
        int timeout;

        // 同时选择MUL与MULH会形成0011操作码，该输入组合属于公开接口功能，
        // 必须保留低32位结果选择，不能按不可执行代码处理。
        @(negedge clk);
        clear_requests();
        reg_waddr_i = 5'd20;
        mul_commit_id_i = 2'd2;
        mul_op1_i = 32'h8000_0001;
        mul_op2_i = 32'h0000_0003;
        mul_op_mul_i = 1'b1;
        mul_op_mulh_i = 1'b1;
        req_mul_i = 1'b1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!mul_reg_we_o && timeout < 20) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!mul_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL combined MUL low-result select timed out");
        end else begin
            check32("combined MUL low-result select result",
                    32'h8000_0003, mul_reg_wdata_o);
            check32("combined MUL low-result select rd/cid",
                    {25'd0, 2'd2, expected_completion_waddr(5'd20)},
                    {25'd0, mul_commit_id_o, mul_reg_waddr_o});
            check_bit("combined MUL low-result select bypass valid",
                      (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) ? 1'b0 : 1'b1,
                      mul_bypass_valid_o);
            check32("combined MUL low-result select bypass commit",
                    2'd2, mul_bypass_commit_id_o);
        end
        coverage.sample(UNIT_MUL, 0, 0, 9, 0, 0, 0, 0, 0);
        @(negedge clk);
    endtask

    task automatic run_mul_fast_pipeline();
        if (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) begin
            return;
        end
        // 快速输入级深度为1，连续两个时钟提交窄位乘法请求。
        // 流水填充后必须连续两个时钟各完成一个请求。
        @(negedge clk);
        clear_requests();
        mul_wb_ready_i = 1;
        reg_waddr_i = 5'd14;
        mul_commit_id_i = 3'd4;
        mul_op1_i = 32'd7;
        mul_op2_i = 32'd9;
        mul_op_mul_i = 1;
        req_mul_i = 1;

        @(negedge clk);
        reg_waddr_i = 5'd15;
        mul_commit_id_i = 3'd5;
        mul_op1_i = 32'd11;
        mul_op2_i = 32'd13;
        #1;

        @(posedge clk);
        #1;
        check_bit("MUL fast pipeline first valid", 1, mul_reg_we_o);
        check32("MUL fast pipeline first result", 32'd63,
                mul_reg_wdata_o);
        check32("MUL fast pipeline first rd/cid",
                ((4 & ((1 << `COMMIT_ID_WIDTH) - 1)) << 5) | 14,
                {24'd0, mul_commit_id_o, mul_reg_waddr_o});

        @(negedge clk);
        clear_requests();
        @(posedge clk);
        #1;
        check_bit("MUL fast pipeline second valid", 1, mul_reg_we_o);
        check32("MUL fast pipeline second result", 32'd143,
                mul_reg_wdata_o);
        check32("MUL fast pipeline second rd/cid",
                ((5 & ((1 << `COMMIT_ID_WIDTH) - 1)) << 5) | 15,
                {24'd0, mul_commit_id_o, mul_reg_waddr_o});
        coverage.sample(UNIT_MUL, 0, 0, 4, 0, 0, 0, 0, 0);
        @(negedge clk);
    endtask

    task automatic run_mul_backpressure();
        // 先填充快速通道，在完成前撤销写回允许。
        // 恢复允许之前，结果和附属信息必须保持不变。
        @(negedge clk);
        clear_requests();
        mul_wb_ready_i = 1;
        reg_waddr_i = 5'd16;
        mul_commit_id_i = 3'd6;
        mul_op1_i = 32'd17;
        mul_op2_i = 32'd19;
        mul_op_mul_i = 1;
        req_mul_i = 1;

        @(negedge clk);
        clear_requests();
        mul_wb_ready_i = 0;
        @(posedge clk);
        #1;
        check_bit("MUL backpressure result valid", 1, mul_reg_we_o);
        check_bit("MUL backpressure no dispatch stall", 0, stall_flag_o);
        check_bit("MUL backpressure bypass suppressed", 0,
                  mul_bypass_valid_o);
        check32("MUL backpressure held result", 32'd323,
                mul_reg_wdata_o);
        check32("MUL backpressure held rd/cid",
                ((6 & ((1 << `COMMIT_ID_WIDTH) - 1)) << 5) |
                expected_completion_waddr(5'd16),
                {24'd0, mul_commit_id_o, mul_reg_waddr_o});

        @(posedge clk);
        #1;
        check_bit("MUL backpressure remains valid", 1, mul_reg_we_o);
        check32("MUL backpressure result stable", 32'd323,
                mul_reg_wdata_o);
        @(negedge clk);
        mul_wb_ready_i = 1;
        #1;
        check_bit("MUL backpressure release bypass",
                  (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) ? 1'b0 : 1'b1,
                  mul_bypass_valid_o);
        coverage.sample(UNIT_MUL, 0, 0, 5, 0, 0, 0, 0, 1);
        @(posedge clk);
        #1;
        check_bit("MUL backpressure completion consumed", 0,
                  mul_reg_we_o);
        @(negedge clk);
    endtask

    task automatic run_mul_bypass_buffer();
        int timeout;

        if (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) begin
            return;
        end

        // 通过EXU公开ALU接口将-4写入ALU bank 0。
        @(negedge clk);
        clear_requests();
        alu_result_bank_i = 0;
        reg_we_i = 1;
        reg_waddr_i = 5'd1;
        commit_id_i = 3'd1;
        alu_op1_i = 32'hffff_fffc;
        alu_op2_i = 0;
        alu_op_info_i[`ALU_OP_ADD] = 1;
        alu_result_sel_i = `ALU_RESULT_ADDER;
        req_alu_i = 1;
        @(posedge clk);
        #1;

        // 旁路提供的高半部乘法请求先写入exu_mul本地缓冲。
        // 发送首个请求的同周期写入下一项，以检查捕获与发送后补入操作。
        @(negedge clk);
        clear_requests();
        bypass_src_op1_i = `BYPASS_SRC_ALU;
        bypass_bank_op1_i = 0;
        reg_waddr_i = 5'd17;
        mul_commit_id_i = 3'd1;
        mul_op1_i = 32'hdead_beef;
        mul_op2_i = 32'd3;
        mul_op_mulh_i = 1;
        req_mul_i = 1;

        @(negedge clk);
        bypass_src_op1_i = `BYPASS_SRC_ALU;
        bypass_bank_op1_i = 0;
        reg_waddr_i = 5'd18;
        mul_commit_id_i = 3'd2;
        mul_op1_i = 32'hdead_beef;
        mul_op2_i = 32'd5;
        mul_op_mulh_i = 0;
        mul_op_mulhu_i = 1;
        req_mul_i = 1;

        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!mul_reg_we_o && timeout < 20) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!mul_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL buffered MULH timed out");
        end else begin
            check32("buffered bypass MULH result", 32'hffff_ffff,
                    mul_reg_wdata_o);
            check32("buffered bypass MULH rd/cid",
                    {24'd0, 3'd1, 5'd17},
                    {24'd0, mul_commit_id_o, mul_reg_waddr_o});
        end

        // 允许首个结果退出，并让队列中的请求进入慢速通道，再等待其完成。
        @(posedge clk);
        #1;
        timeout = 0;
        while (!mul_reg_we_o && timeout < 20) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!mul_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL buffered MULHU timed out");
        end else begin
            check32("buffered bypass MULHU result", 32'h0000_0004,
                    mul_reg_wdata_o);
            check32("buffered bypass MULHU rd/cid",
                    {24'd0, 3'd2, 5'd18},
                    {24'd0, mul_commit_id_o, mul_reg_waddr_o});
        end
        coverage.sample(UNIT_MUL, 0, 0, 6, 0, 0, 0, 0, 0);
        @(negedge clk);
    endtask

    task automatic run_mul_zero_destination();
        // rd=x0仍会占用并释放乘法流水，但不得产生寄存器写入或旁路完成事件。
        @(negedge clk);
        clear_requests();
        mul_wb_ready_i = 1;
        if (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) begin
            stage3_issue_ticket_valid_i = 1'b0;
        end
        reg_waddr_i = `ZeroReg;
        mul_commit_id_i = 3'd7;
        mul_op1_i = 32'd23;
        mul_op2_i = 32'd29;
        mul_op_mul_i = 1;
        req_mul_i = 1;
        @(negedge clk);
        clear_requests();
        repeat (4) begin
            @(posedge clk);
            #1;
            check_bit("MUL rd=x0 write suppressed", 0, mul_reg_we_o);
            check_bit("MUL rd=x0 bypass suppressed", 0,
                      mul_bypass_valid_o);
        end
        coverage.sample(UNIT_MUL, 0, 0, 7, 0, 0, 0, 0, 0);
        if (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) begin
            stage3_issue_ticket_valid_i = 1'b1;
        end
        @(negedge clk);
    endtask

    task automatic run_div(
        input int kind, input logic [31:0] a, input logic [31:0] b,
        input logic [31:0] expected);
        int timeout;
        @(negedge clk);
        clear_requests();
        reg_waddr_i = 5'd20 + kind;
        div_commit_id_i = kind[2:0];
        div_op1_i = a;
        div_op2_i = b;
        case (kind)
            0: div_op_div_i = 1;
            1: div_op_divu_i = 1;
            2: div_op_rem_i = 1;
            default: div_op_remu_i = 1;
        endcase
        req_div_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!div_reg_we_o && timeout < 100) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!div_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL DIV%0d timed out", kind);
        end else begin
            check32($sformatf("DIV%0d result", kind),
                    expected, div_reg_wdata_o);
            check32($sformatf("DIV%0d rd/cid", kind),
                    ((kind & ((1 << `COMMIT_ID_WIDTH) - 1)) << 5) |
                    expected_completion_waddr(20 + kind),
                    {24'd0, div_commit_id_o, div_reg_waddr_o});
        end
        coverage.sample(UNIT_DIV, 0, 0, 0, kind, b == 0, 0, 0, 0);
        @(negedge clk);
    endtask

    task automatic run_p3_ticket();
        int timeout;
        if (`EXU_FEATURE_DUT_PIPELINE_STAGES != 3) begin
            return;
        end
        @(negedge clk);
        clear_requests();
        stage3_issue_ticket_valid_i = 1'b1;
        reg_waddr_i = 5'd27;
        mul_commit_id_i = 3'd6;
        mul_op1_i = 32'd17;
        mul_op2_i = 32'd19;
        mul_op_mul_i = 1'b1;
        req_mul_i = 1'b1;
        @(posedge clk);
        #1;
        stage3_issue_ticket_valid_i = 1'b0;
        clear_requests();
        timeout = 0;
        while (!mul_reg_we_o && timeout < 20) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check_bit("P3 MUL ticket completion", 1'b1, mul_reg_we_o);
        if (mul_reg_we_o) begin
            check32("P3 MUL ticket result", 32'd323, mul_reg_wdata_o);
        end
        @(negedge clk);
        stage3_issue_ticket_valid_i = 1'b1;
    endtask

    task automatic run_csr(
        input int kind, input logic [31:0] old_value,
        input logic [31:0] operand, input logic [31:0] expected_write);
        @(negedge clk);
        clear_requests();
        req_csr_i = 1;
        csr_we_i = 1;
        reg_we_i = 1;
        csr_rdata_i = old_value;
        csr_op1_i = operand;
        csr_waddr_i = 32'h0000_0305;
        reg_waddr_i = 5'd7;
        commit_id_i = 3'd5;
        case (kind)
            0: csr_csrrw_i = 1;
            1: csr_csrrs_i = 1;
            default: csr_csrrc_i = 1;
        endcase
        #1;
        check_bit($sformatf("CSR%0d reg valid", kind), 1, csr_reg_we_o);
        check_bit($sformatf("CSR%0d csr valid", kind), 1, csr_we_o);
        check32($sformatf("CSR%0d old value", kind),
                old_value, csr_reg_wdata_o);
        check32($sformatf("CSR%0d new value", kind),
                expected_write, csr_wdata_o);
        check32($sformatf("CSR%0d address", kind),
                32'h0000_0305, csr_waddr_o);
        coverage.sample(UNIT_CSR, 0, 0, 0, 0, 0, 0, kind, 0);
        @(negedge clk);
        clear_requests();
    endtask

    task automatic set_mem_kind(input int kind);
        mem_op_load_i = kind < 5;
        mem_op_store_i = kind >= 5;
        case (kind)
            0: mem_op_lb_i = 1;
            1: mem_op_lbu_i = 1;
            2: mem_op_lh_i = 1;
            3: mem_op_lhu_i = 1;
            4: mem_op_lw_i = 1;
            5: mem_op_sb_i = 1;
            6: mem_op_sh_i = 1;
            default: mem_op_sw_i = 1;
        endcase
    endtask

    task automatic run_load(
        input int kind, input logic [31:0] address,
        input logic [31:0] response, input logic [31:0] expected);
        int timeout;
        @(negedge clk);
        clear_requests();
        axi_read_word = response;
        reg_waddr_i = 5'd12 + kind;
        mem_commit_id_i = kind[2:0];
        mem_addr_i = address;
        set_mem_kind(kind);
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!lsu_reg_we_o && timeout < 50) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!lsu_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL LSU load%0d timed out", kind);
        end else begin
            check32($sformatf("LSU load%0d data", kind),
                    expected, lsu_reg_wdata_o);
            check32($sformatf("LSU load%0d rd/cid", kind),
                    ((kind & ((1 << `COMMIT_ID_WIDTH) - 1)) << 5) |
                    expected_completion_waddr(12 + kind),
                    {24'd0, lsu_commit_id_o, lsu_reg_waddr_o});
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, kind, 0, 0);
        @(negedge clk);
    endtask

    task automatic run_direct_read_response();
        logic saved_ticket_valid;

        @(negedge clk);
        clear_requests();
        saved_ticket_valid = stage3_issue_ticket_valid_i;
        stage3_issue_ticket_valid_i = 1'b1;
        axi_auto_read_response_enable = 1'b0;
        reg_waddr_i = 5'd24;
        mem_commit_id_i = 2'd3;
        mem_addr_i = 32'h0000_0080;
        mem_op_load_i = 1'b1;
        mem_op_lw_i = 1'b1;
        req_mem_i = 1'b1;
        M_AXI_RDATA = 32'h6c3a_95e1;
        M_AXI_RRESP = 2'b00;
        M_AXI_RVALID = 1'b1;
        #1;
        check_bit("LSU direct response address valid", 1'b1,
                  M_AXI_ARVALID);
        check_bit("LSU direct response write valid", 1'b1,
                  lsu_reg_we_o);
        check_bit("LSU direct response fast bypass", 1'b1,
                  lsu_bypass_hot_valid_o);
        check32("LSU direct response data", 32'h6c3a_95e1,
                lsu_reg_wdata_o);
        check32("LSU direct response rd/cid",
                {25'd0, 2'd3, expected_completion_waddr(5'd24)},
                {25'd0, lsu_commit_id_o, lsu_reg_waddr_o});

        @(posedge clk);
        #1;
        @(negedge clk);
        clear_requests();
        M_AXI_RVALID = 1'b0;
        axi_auto_read_response_enable = 1'b1;
        stage3_issue_ticket_valid_i = saved_ticket_valid;
    endtask

    task automatic run_store(
        input int kind, input logic [31:0] address,
        input logic [31:0] data, input logic [3:0] mask,
        input logic [31:0] expected_bus_data);
        int timeout;
        @(negedge clk);
        clear_requests();
        captured_aw = 0;
        captured_w = 0;
        captured_aw_count = 0;
        captured_w_count = 0;
        mem_addr_i = address;
        mem_wdata_i = data;
        mem_wmask_i = mask;
        set_mem_kind(kind);
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while ((!captured_aw || !captured_w) && timeout < 50) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!captured_aw || !captured_w) begin
            fail_count++;
            $error("EXU_FAIL LSU store%0d timed out", kind);
        end else begin
            check32($sformatf("LSU store%0d address", kind),
                    address, captured_awaddr);
            check32($sformatf("LSU store%0d data", kind),
                    expected_bus_data, captured_wdata);
            check32($sformatf("LSU store%0d strobe", kind),
                    {28'd0, mask}, {28'd0, captured_wstrb});
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, kind, 0, 0);
        repeat (3) @(posedge clk);
    endtask

    // 单个普通存储请求的数据先被接收时，写数据有效信号必须停止，直到地址完成握手。
    task automatic run_store_data_before_address();
        int timeout;

        @(negedge clk);
        clear_requests();
        captured_aw = 1'b0;
        captured_w = 1'b0;
        captured_aw_count = 0;
        captured_w_count = 0;
        paired_write_response_mode = 1'b1;
        M_AXI_AWREADY = 1'b0;
        M_AXI_WREADY = 1'b1;
        mem_addr_i = 32'h0000_6800;
        mem_wdata_i = 32'h5a5a_a5a5;
        mem_wmask_i = 4'b1111;
        mem_op_store_i = 1'b1;
        mem_op_sw_i = 1'b1;
        req_mem_i = 1'b1;

        @(negedge clk);
        clear_requests();
        repeat (4) begin
            @(posedge clk);
            #1;
        end
        check32("LSU data-first store has no address handshake", 32'd0,
                captured_aw_count);
        check32("LSU data-first store has one data handshake", 32'd1,
                captured_w_count);

        @(negedge clk);
        M_AXI_AWREADY = 1'b1;
        timeout = 0;
        while ((captured_aw_count != 1 ||
                dut.u_lsu_lsu.write_resp_pending || M_AXI_BVALID) &&
               timeout < 40) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check32("LSU data-first store address handshake count", 32'd1,
                captured_aw_count);
        check32("LSU data-first store final data handshake count", 32'd1,
                captured_w_count);
        check32("LSU data-first store address", 32'h0000_6800,
                captured_awaddr);
        check32("LSU data-first store data", 32'h5a5a_a5a5,
                captured_wdata);
        check_bit("LSU data-first store drains write FIFO", 1'b1,
                  dut.u_lsu_lsu.write_fifo_empty);
        check_bit("LSU data-first store drains write response", 1'b0,
                  dut.u_lsu_lsu.write_resp_pending);

        @(negedge clk);
        paired_write_response_mode = 1'b0;
        M_AXI_AWREADY = 1'b1;
        M_AXI_WREADY = 1'b1;
        clear_requests();
    endtask

    // 通过AXI backpressure覆盖LSU的输入队列、写数据队列和写响应计数器。
    // 测试只控制EXU公开AXI端口，不修改LSU内部状态。
    task automatic run_lsu_queue_backpressure();
        int timeout;

        // 连续两个load在AR通道暂停时进入输入队列，随后逐项弹出。
        @(negedge clk);
        clear_requests();
        axi_arready_enable = 0;
        axi_read_word = 32'h1234_5678;
        reg_waddr_i = 5'd25;
        mem_commit_id_i = 2'd1;
        mem_addr_i = 32'h0000_5000;
        mem_op_load_i = 1;
        mem_op_lw_i = 1;
        req_mem_i = 1;
        @(posedge clk);
        #1;

        @(negedge clk);
        reg_waddr_i = 5'd26;
        mem_commit_id_i = 2'd2;
        mem_addr_i = 32'h0000_5004;
        @(posedge clk);
        #1;
        check_bit("LSU input FIFO full under AR backpressure", 1,
                  mem_stall_o);

        @(negedge clk);
        clear_requests();
        axi_arready_enable = 1;
        timeout = 0;
        while ((!dut.u_lsu_lsu.input_fifo_empty ||
                !dut.u_lsu_lsu.read_fifo_empty) &&
               timeout < 40) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check_bit("LSU input FIFO drains after AR release", 1,
                  dut.u_lsu_lsu.input_fifo_empty);
        check_bit("LSU read FIFO drains after responses", 1,
                  dut.u_lsu_lsu.read_fifo_empty);

        // AW可接收而W暂停时缓存两个store，恢复W后分别弹出。
        @(negedge clk);
        M_AXI_AWREADY = 1;
        M_AXI_WREADY = 0;
        clear_requests();
        mem_addr_i = 32'h0000_6000;
        mem_wdata_i = 32'haaaa_1111;
        mem_wmask_i = 4'b1111;
        mem_op_store_i = 1;
        mem_op_sw_i = 1;
        req_mem_i = 1;
        @(posedge clk);
        #1;

        @(negedge clk);
        mem_addr_i = 32'h0000_6004;
        mem_wdata_i = 32'hbbbb_2222;
        @(posedge clk);
        #1;
        check_bit("LSU write FIFO full under W backpressure", 1,
                  dut.u_lsu_lsu.write_fifo_full);

        @(negedge clk);
        clear_requests();
        M_AXI_WREADY = 1;
        timeout = 0;
        while ((!dut.u_lsu_lsu.write_fifo_empty ||
                dut.u_lsu_lsu.write_resp_pending) &&
               timeout < 40) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check_bit("LSU write FIFO drains after W release", 1,
                  dut.u_lsu_lsu.write_fifo_empty);
        check_bit("LSU write responses drain", 0,
                  dut.u_lsu_lsu.write_resp_pending);

        // 保留一个store数据项，同时接受新AW并发送旧W，覆盖同拍push/pop。
        @(negedge clk);
        M_AXI_WREADY = 0;
        mem_addr_i = 32'h0000_6010;
        mem_wdata_i = 32'hcccc_3333;
        mem_wmask_i = 4'b1111;
        mem_op_store_i = 1;
        mem_op_sw_i = 1;
        req_mem_i = 1;
        @(posedge clk);
        #1;

        @(negedge clk);
        M_AXI_WREADY = 1;
        mem_addr_i = 32'h0000_6014;
        mem_wdata_i = 32'hdddd_4444;
        @(posedge clk);
        #1;
        check_bit("LSU simultaneous write FIFO push/pop keeps one item", 0,
                  dut.u_lsu_lsu.write_fifo_empty);

        @(negedge clk);
        clear_requests();
        timeout = 0;
        while ((!dut.u_lsu_lsu.write_fifo_empty ||
                dut.u_lsu_lsu.write_resp_pending) &&
               timeout < 40) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check_bit("LSU simultaneous case drains", 1,
                  dut.u_lsu_lsu.write_fifo_empty);
        M_AXI_AWREADY = 1;
        M_AXI_WREADY = 1;
    endtask

    task automatic run_split_load(
        input logic [1:0] byte_index,
        input logic [31:0] expected);
        int timeout;
        logic [31:0] address;
        string prefix;
        address = 32'h0000_2000 + byte_index;
        prefix = $sformatf("LSU split load index%0d", byte_index);
        @(negedge clk);
        clear_requests();
        captured_ar_count = 0;
        axi_read_word = 32'h4433_2211;
        reg_waddr_i = 5'd18;
        mem_commit_id_i = 2'd2;
        mem_addr_i = address;
        mem_op_load_i = 1;
        mem_op_lw_i = 1;
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!lsu_reg_we_o && timeout < 80) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!lsu_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL %s timed out", prefix);
        end else begin
            check32({prefix, " data"}, expected,
                    lsu_reg_wdata_o);
            check32({prefix, " rd/cid"},
                    {25'd0, 2'd2, expected_completion_waddr(5'd18)},
                    {25'd0, lsu_commit_id_o, lsu_reg_waddr_o});
            check32({prefix, " AR count"}, 32'd2,
                    captured_ar_count);
            check32({prefix, " first address"}, address,
                    captured_araddr_log[0]);
            check32({prefix, " second address"}, 32'h0000_2004,
                    captured_araddr_log[1]);
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, 8, 0, 0);
        @(negedge clk);
        clear_requests();
    endtask

    task automatic run_split_store();
        int timeout;
        @(negedge clk);
        clear_requests();
        captured_aw = 0;
        captured_w = 0;
        captured_aw_count = 0;
        captured_w_count = 0;
        mem_addr_i = 32'h8010_0041;
        mem_wdata_i = 32'h1122_3344;
        mem_wmask_i = 4'b1111;
        mem_op_store_i = 1;
        mem_op_sw_i = 1;
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while ((captured_aw_count < 2 || captured_w_count < 2) &&
               timeout < 80) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (captured_aw_count < 2 || captured_w_count < 2) begin
            fail_count++;
            $error("EXU_FAIL LSU split store timed out");
        end else begin
            check32("LSU split store first address", 32'h8010_0041,
                    captured_awaddr_log[0]);
            check32("LSU split store first data", 32'h2233_4400,
                    captured_wdata_log[0]);
            check32("LSU split store first strobe", 32'h0000_000e,
                    captured_wstrb_log[0]);
            check32("LSU split store second address", 32'h8010_0044,
                    captured_awaddr_log[1]);
            check32("LSU split store second data", 32'h0000_0011,
                    captured_wdata_log[1]);
            check32("LSU split store second strobe", 32'h0000_0001,
                    captured_wstrb_log[1]);
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, 9, 0, 0);
        repeat (3) @(posedge clk);
    endtask

    task automatic run_split_half_store();
        int timeout;
        @(negedge clk);
        clear_requests();
        captured_aw = 0;
        captured_w = 0;
        captured_aw_count = 0;
        captured_w_count = 0;
        mem_addr_i = 32'h8010_0043;
        mem_wdata_i = 32'h0000_beef;
        mem_wmask_i = 4'b1000;
        mem_op_store_i = 1;
        mem_op_sh_i = 1;
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while ((captured_aw_count < 2 || captured_w_count < 2) &&
               timeout < 80) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (captured_aw_count < 2 || captured_w_count < 2) begin
            fail_count++;
            $error("EXU_FAIL LSU split half store timed out");
        end else begin
            check32("LSU split half first address", 32'h8010_0043,
                    captured_awaddr_log[0]);
            check32("LSU split half first data", 32'hef00_0000,
                    captured_wdata_log[0]);
            check32("LSU split half first strobe", 32'h0000_0008,
                    captured_wstrb_log[0]);
            check32("LSU split half second address", 32'h8010_0044,
                    captured_awaddr_log[1]);
            check32("LSU split half second data", 32'h0000_00be,
                    captured_wdata_log[1]);
            check32("LSU split half second strobe", 32'h0000_0001,
                    captured_wstrb_log[1]);
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, 9, 0, 0);
        repeat (3) @(posedge clk);
    endtask

    task automatic run_hot_cache();
        int timeout;
        int ar_before_hit;
        @(negedge clk);
        clear_requests();
        captured_ar_count = 0;
        axi_read_word = 32'h89ab_cdef;
        reg_waddr_i = 5'd19;
        mem_commit_id_i = 2'd3;
        mem_addr_i = 32'h8010_0020;
        mem_op_load_i = 1;
        mem_op_lw_i = 1;
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!lsu_reg_we_o && timeout < 50) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!lsu_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL LSU hot-cache fill timed out");
        end else begin
            check32("LSU hot-cache fill data", 32'h89ab_cdef,
                    lsu_reg_wdata_o);
            check_bit("LSU hot-cache fill metadata", 1,
                      lsu_hot_cache_meta_fill_valid_o);
            check_bit("LSU hot-cache fill metadata valid", 1,
                      lsu_hot_cache_meta_valid_o);
            check32("LSU hot-cache fill metadata address",
                    32'h8010_0020, lsu_hot_cache_meta_addr_o);
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, 10, 0, 0);

        @(negedge clk);
        clear_requests();
        ar_before_hit = captured_ar_count;
        reg_waddr_i = 5'd20;
        mem_commit_id_i = 2'd0;
        mem_addr_i = 32'h8010_0020;
        mem_op_load_i = 1;
        mem_op_lw_i = 1;
        lsu_hot_cache_hit_i = 1;
        lsu_hot_cache_way_i = 0;
        req_mem_i = 1;
        #1;
        check_bit("LSU hot-cache hit write valid", 1, lsu_reg_we_o);
        check_bit("LSU hot-cache ready", 1, lsu_hot_cache_ready_o);
        check_bit("LSU hot-cache direct bypass valid", 1,
                  lsu_bypass_hot_valid_o);
        check32("LSU hot-cache hit data", 32'h89ab_cdef,
                lsu_reg_wdata_o);
        check32("LSU hot-cache hit rd/cid",
                {25'd0, 2'd0, expected_completion_waddr(5'd20)},
                {25'd0, lsu_commit_id_o, lsu_reg_waddr_o});
        check_bit("LSU hot-cache hit suppresses AXI read", 0,
                  M_AXI_ARVALID);
        check32("LSU hot-cache hit AR count unchanged", ar_before_hit,
                captured_ar_count);
        int_assert_i = 1;
        #1;
        check_bit("LSU hot-cache interrupt suppresses bypass", 0,
                  lsu_bypass_hot_valid_o);
        check_bit("LSU hot-cache interrupt suppresses write", 0,
                  lsu_reg_we_o);
        int_assert_i = 0;
        #1;
        check_bit("LSU hot-cache bypass restores after interrupt", 1,
                  lsu_bypass_hot_valid_o);
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, 11, 0, 0);
        @(negedge clk);
        clear_requests();
    endtask

    // 较早读取的总线响应晚于同组不同地址存储到达时，该响应只能完成原读取，不能覆盖存储写入的新数据。
    task automatic run_hot_cache_store_before_old_response();
        int timeout;
        logic store_way;

        @(negedge clk);
        clear_requests();
        axi_auto_read_response_enable = 1'b0;
        captured_ar_count = 0;
        captured_aw_count = 0;
        captured_w_count = 0;
        reg_waddr_i = 5'd21;
        mem_commit_id_i = 2'd1;
        mem_addr_i = 32'h8010_0068;
        mem_op_load_i = 1'b1;
        mem_op_lw_i = 1'b1;
        req_mem_i = 1'b1;

        @(posedge clk);
        #1;
        check32("LSU delayed hot-cache load address count", 32'd1,
                captured_ar_count);
        check32("LSU delayed hot-cache read FIFO count", 32'd1,
                dut.u_lsu_lsu.read_fifo_count);

        @(negedge clk);
        clear_requests();
        mem_addr_i = 32'h8010_0060;
        mem_wdata_i = 32'h1357_9bdf;
        mem_wmask_i = 4'b1111;
        mem_op_store_i = 1'b1;
        mem_op_sw_i = 1'b1;
        req_mem_i = 1'b1;
        #1;
        check_bit("LSU different-word store before old response metadata valid", 1'b1,
                  lsu_hot_cache_meta_live_store_valid_o);
        store_way = lsu_hot_cache_meta_way_o;

        @(posedge clk);
        #1;
        check32("LSU different-word store before old response address count", 32'd1,
                captured_aw_count);
        check32("LSU different-word store before old response data count", 32'd1,
                captured_w_count);

        @(negedge clk);
        clear_requests();
        M_AXI_RDATA = 32'h2468_ace0;
        M_AXI_RRESP = 2'b00;
        M_AXI_RVALID = 1'b1;

        @(posedge clk);
        check_bit("LSU delayed old response completes load", 1'b1,
                  lsu_reg_we_o);
        check32("LSU delayed old response load data", 32'h2468_ace0,
                lsu_reg_wdata_o);
        #1;
        check32("LSU delayed old response releases read FIFO", 32'd0,
                dut.u_lsu_lsu.read_fifo_count);

        timeout = 0;
        while ((dut.u_lsu_lsu.write_resp_pending || M_AXI_BVALID) &&
               timeout < 20) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check_bit("LSU store response completes before cache hit", 1'b0,
                  dut.u_lsu_lsu.write_resp_pending);

        @(negedge clk);
        clear_requests();
        reg_waddr_i = 5'd22;
        mem_commit_id_i = 2'd2;
        mem_addr_i = 32'h8010_0068;
        mem_op_load_i = 1'b1;
        mem_op_lw_i = 1'b1;
        lsu_hot_cache_hit_i = 1'b1;
        lsu_hot_cache_way_i = store_way;
        req_mem_i = 1'b1;
        #1;
        check_bit("LSU store data remains available in hot cache", 1'b1,
                  lsu_reg_we_o);
        check32("LSU old response does not replace store data",
                32'h1357_9bdf, lsu_reg_wdata_o);
        check_bit("LSU hot-cache hit does not issue AXI read", 1'b0,
                  M_AXI_ARVALID);

        @(negedge clk);
        clear_requests();
        axi_auto_read_response_enable = 1'b1;
    endtask

    task automatic run_dtcm_lookahead_ticket();
        // DTCM 提前完成只允许已取得完成编号的读取发布。
        @(negedge clk);
        clear_requests();
        axi_arready_enable = 1'b1;
        axi_read_word = 32'h5a5a_a5a5;
        stage3_issue_ticket_valid_i = 1'b0;
        reg_waddr_i = `ZeroReg;
        mem_commit_id_i = 2'd1;
        mem_addr_i = 32'h8010_0040;
        mem_op_load_i = 1'b1;
        mem_op_lw_i = 1'b1;
        req_mem_i = 1'b1;
        #1;
        check_bit("DTCM lookahead suppresses x0 completion", 1'b0,
                  lsu_dtcm_bypass_lookahead_valid_o);

        @(negedge clk);
        clear_requests();
        repeat (2) @(posedge clk);

        @(negedge clk);
        stage3_issue_ticket_valid_i = 1'b1;
        reg_waddr_i = 5'd17;
        mem_commit_id_i = 2'd2;
        mem_addr_i = 32'h8010_0044;
        mem_op_load_i = 1'b1;
        mem_op_lw_i = 1'b1;
        req_mem_i = 1'b1;
        #1;
        check_bit("DTCM lookahead accepts completed load", 1'b1,
                  lsu_dtcm_bypass_lookahead_valid_o);
        check32("DTCM lookahead preserves completion id", 32'd2,
                lsu_dtcm_bypass_lookahead_commit_id_o);

        @(negedge clk);
        clear_requests();
        repeat (2) @(posedge clk);
        stage3_issue_ticket_valid_i =
            (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3);
    endtask

    task automatic run_amo_rmw(
        input int coverage_kind,
        input logic [`AMO_OP_WIDTH-1:0] amo_op,
        input logic [31:0] old_value,
        input logic [31:0] rs2_value,
        input logic [31:0] expected_store,
        input string name);
        int timeout;
        @(negedge clk);
        clear_requests();
        captured_aw = 0;
        captured_w = 0;
        captured_aw_count = 0;
        captured_w_count = 0;
        axi_read_word = old_value;
        reg_waddr_i = 5'd21;
        mem_commit_id_i = 2'd1;
        mem_addr_i = 32'h0000_3000;
        mem_wdata_i = rs2_value;
        mem_wmask_i = 4'b1111;
        mem_op_sw_i = 1;
        mem_op_amo_i = 1;
        mem_amo_op_i = amo_op;
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!lsu_reg_we_o && timeout < 80) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        if (!lsu_reg_we_o) begin
            fail_count++;
            $error("EXU_FAIL %s timed out", name);
        end else begin
            check32({name, " old value"}, old_value, lsu_reg_wdata_o);
            check32({name, " rd/cid"},
                    {25'd0, 2'd1, expected_completion_waddr(5'd21)},
                    {25'd0, lsu_commit_id_o, lsu_reg_waddr_o});
            check32({name, " write address"}, 32'h0000_3000,
                    captured_awaddr);
            check32({name, " write data"}, expected_store,
                    captured_wdata);
            check32({name, " write strobe"}, 32'h0000_000f,
                    captured_wstrb);
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0,
                        coverage_kind, 0, 0);
        repeat (2) @(posedge clk);
    endtask

    task automatic run_lr_sc();
        int timeout;
        @(negedge clk);
        clear_requests();
        captured_aw_count = 0;
        captured_w_count = 0;
        axi_read_word = 32'h1357_9bdf;
        reg_waddr_i = 5'd22;
        mem_commit_id_i = 2'd2;
        mem_addr_i = 32'h0000_4000;
        mem_wdata_i = 0;
        mem_wmask_i = 4'b1111;
        mem_op_sw_i = 1;
        mem_op_amo_i = 1;
        mem_amo_op_i = `AMO_OP_LR;
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!lsu_reg_we_o && timeout < 80) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check_bit("LR completion", 1, lsu_reg_we_o);
        if (lsu_reg_we_o) begin
            check32("LR old value", 32'h1357_9bdf, lsu_reg_wdata_o);
            check32("LR has no write address", 32'd0,
                    captured_aw_count);
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, 12, 0, 0);
        repeat (2) @(posedge clk);

        @(negedge clk);
        clear_requests();
        captured_aw_count = 0;
        captured_w_count = 0;
        reg_waddr_i = 5'd23;
        mem_commit_id_i = 2'd3;
        mem_addr_i = 32'h0000_4000;
        mem_wdata_i = 32'h2468_ace0;
        mem_wmask_i = 4'b1111;
        mem_op_sw_i = 1;
        mem_op_amo_i = 1;
        mem_amo_op_i = `AMO_OP_SC;
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!lsu_reg_we_o && timeout < 80) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check_bit("SC success completion", 1, lsu_reg_we_o);
        if (lsu_reg_we_o) begin
            check32("SC success result", 32'd0, lsu_reg_wdata_o);
            check32("SC success write data", 32'h2468_ace0,
                    captured_wdata);
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, 13, 0, 0);
        repeat (2) @(posedge clk);

        @(negedge clk);
        clear_requests();
        captured_aw_count = 0;
        captured_w_count = 0;
        reg_waddr_i = 5'd24;
        mem_commit_id_i = 2'd0;
        mem_addr_i = 32'h0000_4004;
        mem_wdata_i = 32'hffff_ffff;
        mem_wmask_i = 4'b1111;
        mem_op_sw_i = 1;
        mem_op_amo_i = 1;
        mem_amo_op_i = `AMO_OP_SC;
        req_mem_i = 1;
        @(negedge clk);
        clear_requests();
        timeout = 0;
        while (!lsu_reg_we_o && timeout < 40) begin
            @(posedge clk);
            #1;
            timeout++;
        end
        check_bit("SC failure completion", 1, lsu_reg_we_o);
        if (lsu_reg_we_o) begin
            check32("SC failure result", 32'd1, lsu_reg_wdata_o);
            check32("SC failure has no write address", 32'd0,
                    captured_aw_count);
        end
        coverage.sample(UNIT_LSU, 0, 0, 0, 0, 0, 14, 0, 0);
        repeat (2) @(posedge clk);
    endtask

    task automatic run_bypass();
        if (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3) begin
            return;
        end
        @(negedge clk);
        clear_requests();
        reg_we_i = 1;
        reg_waddr_i = 5'd8;
        commit_id_i = 3'd1;
        alu_result_bank_i = 1'b1;
        alu_op1_i = 32'd40;
        alu_op2_i = 32'd2;
        alu_op_info_i[`ALU_OP_ADD] = 1;
        alu_result_sel_i = `ALU_RESULT_ADDER;
        req_alu_i = 1;
        @(posedge clk);
        #1;
        check_bit("EXU bypass ALU bank select", 1, alu_bypass_bank_o);
        @(negedge clk);
        alu_result_bank_i = 1'b0;
        alu_op1_i = 32'hdead_beef;
        alu_op2_i = 32'd8;
        bypass_src_op1_i = `BYPASS_SRC_ALU;
        bypass_bank_op1_i = 1'b1;
        alu_op_info_i = '0;
        alu_op_info_i[`ALU_OP_ADD] = 1;
        alu_result_sel_i = `ALU_RESULT_ADDER;
        req_alu_i = 1;
        #1;
        check32("EXU bypass ALU-bank", 32'd50, alu_reg_wdata_o);

        @(negedge clk);
        clear_requests();
        reg_we_i = 1;
        reg_waddr_i = 5'd8;
        commit_id_i = 3'd2;
        alu_op1_i = 32'hdead_beef;
        alu_op2_i = 32'hdead_beef;
        bypass_src_op1_i = `BYPASS_SRC_LSU;
        bypass_src_op2_i = `BYPASS_SRC_MUL;
        alu_op_info_i[`ALU_OP_ADD] = 1;
        alu_result_sel_i = `ALU_RESULT_ADDER;
        req_alu_i = 1;
        #1;
        check32("EXU bypass LSU+MUL sources", 32'h80ff_7f02,
                alu_reg_wdata_o);

        @(negedge clk);
        clear_requests();
        inst_addr_i = 32'h0000_9000;
        bjp_adder_result_i = 32'h0000_9800;
        alu_op1_i = 32'h1111_1111;
        alu_op2_i = 32'h2222_2222;
        bypass_src_op1_i = `BYPASS_SRC_LSU;
        bypass_src_op2_i = `BYPASS_SRC_LSU;
        req_bjp_i = 1;
        bjp_op_beq_i = 1;
        #1;
        check_bit("EXU bypass branch compare", 1, jump_flag_o);
        check32("EXU bypass branch target", 32'h0000_9800,
                bru_jump_addr_o);
        coverage.sample(UNIT_BYPASS, 0, 0, 0, 0, 0, 0, 0, 0);
        @(negedge clk);
        clear_requests();
    endtask

    // 简化AXI存储响应器仅通过EXU公开AXI接口返回数据，
    // 不强制或观察LSU内部信号。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            M_AXI_RVALID <= 0;
            M_AXI_BVALID <= 0;
            captured_aw <= 0;
            captured_w <= 0;
            captured_aw_count <= 0;
            captured_ar_count <= 0;
            captured_w_count <= 0;
            paired_write_aw_seen <= 1'b0;
            paired_write_w_seen <= 1'b0;
        end else begin
            if (M_AXI_RVALID && M_AXI_RREADY) M_AXI_RVALID <= 0;
            if (M_AXI_ARVALID && M_AXI_ARREADY) begin
                if (captured_ar_count < 8) begin
                    captured_araddr_log[captured_ar_count] <= M_AXI_ARADDR;
                end
                captured_ar_count <= captured_ar_count + 1;
                if (axi_auto_read_response_enable &&
                    (!M_AXI_RVALID || M_AXI_RREADY)) begin
                    M_AXI_RDATA <= axi_read_word;
                    M_AXI_RRESP <= 2'b00;
                    M_AXI_RVALID <= 1;
                end
            end
            if (M_AXI_BVALID && M_AXI_BREADY) M_AXI_BVALID <= 0;
            if (M_AXI_AWVALID && M_AXI_AWREADY) begin
                captured_awaddr <= M_AXI_AWADDR;
                captured_aw <= 1;
                if (captured_aw_count < 8) begin
                    captured_awaddr_log[captured_aw_count] <= M_AXI_AWADDR;
                end
                captured_aw_count <= captured_aw_count + 1;
            end
            if (M_AXI_WVALID && M_AXI_WREADY) begin
                captured_wdata <= M_AXI_WDATA;
                captured_wstrb <= M_AXI_WSTRB;
                captured_w <= 1;
                if (captured_w_count < 8) begin
                    captured_wdata_log[captured_w_count] <= M_AXI_WDATA;
                    captured_wstrb_log[captured_w_count] <= M_AXI_WSTRB;
                end
                captured_w_count <= captured_w_count + 1;
                if (!paired_write_response_mode) begin
                    M_AXI_BRESP <= 2'b00;
                    M_AXI_BVALID <= 1;
                end
            end
            // 定向写响应模式等待写地址和写数据各完成一次握手后再返回写响应。
            if (paired_write_response_mode) begin
                if ((paired_write_aw_seen ||
                     (M_AXI_AWVALID && M_AXI_AWREADY)) &&
                    (paired_write_w_seen ||
                     (M_AXI_WVALID && M_AXI_WREADY)) &&
                    (!M_AXI_BVALID || M_AXI_BREADY)) begin
                    paired_write_aw_seen <= 1'b0;
                    paired_write_w_seen <= 1'b0;
                    M_AXI_BRESP <= 2'b00;
                    M_AXI_BVALID <= 1'b1;
                end else begin
                    if (M_AXI_AWVALID && M_AXI_AWREADY) begin
                        paired_write_aw_seen <= 1'b1;
                    end
                    if (M_AXI_WVALID && M_AXI_WREADY) begin
                        paired_write_w_seen <= 1'b1;
                    end
                end
            end else begin
                paired_write_aw_seen <= 1'b0;
                paired_write_w_seen <= 1'b0;
            end
        end
    end

    initial begin
        pass_count = 0;
        fail_count = 0;
        lsu_state_recovery_cov_mode =
            $test$plusargs("EXU_LSU_STATE_RECOVERY_COV");
        // 独立恢复用例在首个时钟前不施加复位，使未初始化的AMO状态
        // 通过RTL已有的default分支恢复；随后仍执行正常复位和全部功能用例。
        rst_n = lsu_state_recovery_cov_mode ? 1'b1 : 1'b0;
        inst_addr_i = 0;
        inst_len_2_i = 0;
        reg_we_i = 1;
        reg_waddr_i = 0;
        csr_we_i = 0;
        csr_waddr_i = 0;
        csr_rdata_i = 0;
        int_assert_i = 0;
        int_jump_i = 0;
        dec_imm_i = 0;
        commit_id_i = 0;
        alu_wb_ready_i = 1;
        mul_wb_ready_i = 1;
        div_wb_ready_i = 1;
        csr_wb_ready_i = 1;
        is_pred_branch_i = 0;
        is_pred_jalr_i = 0;
        pred_target_i = 0;
        pred_taken_i = 0;
        pred_ghr_i = 0;
        inst_i = 0;
        reg1_rdata_i = 0;
        hazard_stall_i = 0;
        stage3_issue_ticket_valid_i = 0;
        alu_op1_i = 0;
        alu_op2_i = 0;
        alu_op_info_i = 0;
        alu_result_sel_i = 0;
        bypass_src_op1_i = 0;
        bypass_src_op2_i = 0;
        bypass_bank_op1_i = 0;
        bypass_bank_op2_i = 0;
        alu_result_bank_i = 0;
        bjp_adder_result_i = 0;
        mul_op1_i = 0;
        mul_op2_i = 0;
        mul_commit_id_i = 0;
        div_op1_i = 0;
        div_op2_i = 0;
        div_op_word_i = 0;
        div_commit_id_i = 0;
        csr_op1_i = 0;
        mem_commit_id_i = 0;
        mem_op_lwu_i = 0;
        mem_op_ld_i = 0;
        mem_op_sd_i = 0;
        mem_op_amo_i = 0;
        mem_amo_op_i = '0;
        mem_op_amo_d_i = 0;
        mem_addr_i = 0;
        mem_wdata_i = 0;
        mem_wmask_i = 0;
        mem_misaligned_load_i = 0;
        mem_misaligned_store_i = 0;
        lsu_hot_cache_hit_i = 0;
        lsu_hot_cache_way_i = 0;
        sys_op_nop_i = 0;
        sys_op_mret_i = 0;
        sys_op_ecall_i = 0;
        sys_op_ebreak_i = 0;
        sys_op_fence_i = 0;
        sys_op_dret_i = 0;
        M_AXI_AWREADY = 1;
        M_AXI_WREADY = 1;
        M_AXI_BID = 0;
        M_AXI_BRESP = 0;
        M_AXI_BVALID = 0;
        M_AXI_RID = 0;
        M_AXI_RDATA = 0;
        M_AXI_RRESP = 0;
        M_AXI_RLAST = 1;
        M_AXI_RVALID = 0;
        axi_arready_enable = 1;
        axi_read_word = 0;
        axi_auto_read_response_enable = 1'b1;
        captured_awaddr = 0;
        captured_wdata = 0;
        captured_wstrb = 0;
        captured_aw = 0;
        captured_w = 0;
        captured_aw_count = 0;
        captured_ar_count = 0;
        captured_w_count = 0;
        paired_write_response_mode = 1'b0;
        paired_write_aw_seen = 1'b0;
        paired_write_w_seen = 1'b0;
        clear_requests();

        if (lsu_state_recovery_cov_mode) begin
            @(posedge clk);
            #1;
            check_bit("LSU AMO power-on recovery stimulus", 1'b1, 1'b1);
            @(negedge clk);
            rst_n = 1'b0;
        end
        repeat (5) @(posedge clk);
        rst_n = 1;
        repeat (2) @(posedge clk);
        stage3_issue_ticket_valid_i = (`EXU_FEATURE_DUT_PIPELINE_STAGES == 3);

        // 当热缓存完成有效位为未知值时，旁路完成编号仍由目标寄存器号决定。
        // 该四态输入只用于检查组合选择器的默认分支，不参与正常指令执行。
        force dut.lsu_bypass_hot_valid_o = 1'bx;
        force dut.lsu_reg_waddr = 5'd23;
        #1;
        check_bit("LSU unknown hot-valid keeps nonzero completion", 1'b1,
                  lsu_bypass_ticket_valid_o);
        release dut.lsu_reg_waddr;
        release dut.lsu_bypass_hot_valid_o;

        if ($test$plusargs("EXU_ZBC_P3_ONLY")) begin
            if ((`PIPELINE_STAGES != 3) ||
                (`EXU_FEATURE_DUT_PIPELINE_STAGES != 3)) begin
                $fatal(1, "EXU_ZBC_P3_ONLY requires a P3 DUT");
            end
            run_zbc(0, 32'h0000_0003, 32'h0000_0005, 32'h0000_000f);
            run_zbc(1, 32'h8000_0000, 32'h0000_0003, 32'h0000_0001);
            run_zbc(2, 32'h8000_0000, 32'h0000_0003, 32'h0000_0003);
            run_zbc_backpressure();
            run_zbc_zero_destination();
            run_zbc_p3_ticket();
            if (fail_count != 0) begin
                $fatal(1, "EXU_ZBC_P3_TEST_FAIL pass=%0d fail=%0d",
                       pass_count, fail_count);
            end
            $display("EXU_ZBC_P3_TEST_PASS pass=%0d fail=%0d",
                     pass_count, fail_count);
            $finish;
        end

        if ($test$plusargs("EXU_LSU_DATA_FIRST_ONLY")) begin
            run_store_data_before_address();
            if (fail_count != 0) begin
                $fatal(1, "EXU_LSU_DATA_FIRST_TEST_FAIL pass=%0d fail=%0d",
                       pass_count, fail_count);
            end
            $display("EXU_LSU_DATA_FIRST_TEST_PASS pass=%0d fail=%0d",
                     pass_count, fail_count);
            $finish;
        end

        if ($test$plusargs("EXU_LSU_HOT_STORE_ORDER_ONLY")) begin
            run_hot_cache_store_before_old_response();
            if (fail_count != 0) begin
                $fatal(1, "EXU_LSU_HOT_STORE_ORDER_TEST_FAIL pass=%0d fail=%0d",
                       pass_count, fail_count);
            end
            $display("EXU_LSU_HOT_STORE_ORDER_TEST_PASS pass=%0d fail=%0d",
                     pass_count, fail_count);
            $finish;
        end

        if ($test$plusargs("EXU_LSU_DIRECT_RESPONSE_ONLY")) begin
            run_direct_read_response();
            if (fail_count != 0) begin
                $fatal(1, "EXU_LSU_DIRECT_RESPONSE_TEST_FAIL pass=%0d fail=%0d",
                       pass_count, fail_count);
            end
            $display("EXU_LSU_DIRECT_RESPONSE_TEST_PASS pass=%0d fail=%0d",
                     pass_count, fail_count);
            $finish;
        end

        if ($test$plusargs("EXU_LSU_QUEUE_EDGE_ONLY")) begin
            run_lsu_queue_backpressure();
            if (fail_count != 0) begin
                $fatal(1, "EXU_LSU_QUEUE_EDGE_TEST_FAIL pass=%0d fail=%0d",
                       pass_count, fail_count);
            end
            $display("EXU_LSU_QUEUE_EDGE_TEST_PASS pass=%0d fail=%0d",
                     pass_count, fail_count);
            $finish;
        end

        run_alu(0, `ALU_OP_ADD, `ALU_RESULT_ADDER,
                32'd10, 32'd20, 32'd30, "ADD");
        run_alu(1, `ALU_OP_SUB, `ALU_RESULT_ADDER,
                32'd10, 32'd20, 32'hffff_fff6, "SUB");
        run_alu(2, `ALU_OP_SLL, `ALU_RESULT_SLL,
                32'h1, 32'd7, 32'h80, "SLL");
        run_alu(3, `ALU_OP_SLT, `ALU_RESULT_SLT,
                32'hffff_ffff, 32'd1, 32'd1, "SLT");
        run_alu(4, `ALU_OP_SLTU, `ALU_RESULT_SLTU,
                32'hffff_ffff, 32'd1, 32'd0, "SLTU");
        run_alu(5, `ALU_OP_XOR, `ALU_RESULT_XOR,
                32'h55aa_00ff, 32'h0f0f_f0f0, 32'h5aa5_f00f, "XOR");
        run_alu(6, `ALU_OP_SRL, `ALU_RESULT_SRL,
                32'h8000_0000, 32'd4, 32'h0800_0000, "SRL");
        run_alu(7, `ALU_OP_SRA, `ALU_RESULT_SRA,
                32'h8000_0000, 32'd4, 32'hf800_0000, "SRA");
        run_alu(8, `ALU_OP_OR, `ALU_RESULT_OR,
                32'h5500_00ff, 32'h00aa_ff00, 32'h55aa_ffff, "OR");
        run_alu(9, `ALU_OP_AND, `ALU_RESULT_AND,
                32'h55aa_00ff, 32'h0f0f_f0f0, 32'h050a_00f0, "AND");
        run_alu(10, `ALU_OP_LUI, `ALU_RESULT_LUI,
                32'hdead_beef, 32'h1234_5000, 32'h1234_5000, "LUI");
        run_alu(11, `ALU_OP_AUIPC, `ALU_RESULT_ADDER,
                32'h0000_1000, 32'h0000_0234, 32'h0000_1234, "AUIPC");
        run_alu(12, `ALU_OP_JUMP, `ALU_RESULT_ADDER,
                32'h0000_2000, 32'd4, 32'h0000_2004, "JUMP link");
        run_alu(13, `ALU_OP_SH1ADD, `ALU_RESULT_ADDER,
                32'd3, 32'd10, 32'd16, "SH1ADD");
        run_alu(14, `ALU_OP_SH2ADD, `ALU_RESULT_ADDER,
                32'd3, 32'd10, 32'd22, "SH2ADD");
        run_alu(15, `ALU_OP_SH3ADD, `ALU_RESULT_ADDER,
                32'd3, 32'd10, 32'd34, "SH3ADD");
        run_alu(16, `ALU_OP_ANDN, `ALU_RESULT_ANDN,
                32'hffff_00ff, 32'h0f0f_0f0f, 32'hf0f0_00f0, "ANDN");
        run_alu(17, `ALU_OP_ORN, `ALU_RESULT_ORN,
                32'h0000_00ff, 32'h0f0f_0f0f, 32'hf0f0_f0ff, "ORN");
        run_alu(18, `ALU_OP_XNOR, `ALU_RESULT_XNOR,
                32'h55aa_00ff, 32'h0f0f_f0f0, 32'ha55a_0ff0, "XNOR");
        run_alu(19, `ALU_OP_CLZ, `ALU_RESULT_CLZ,
                32'h0010_0000, 32'd0, 32'd11, "CLZ");
        run_alu(20, `ALU_OP_CTZ, `ALU_RESULT_CTZ,
                32'h0010_0000, 32'd0, 32'd20, "CTZ");
        run_alu(21, `ALU_OP_CPOP, `ALU_RESULT_CPOP,
                32'hf0f0_0f0f, 32'd0, 32'd16, "CPOP");
        run_alu(19, `ALU_OP_CLZ, `ALU_RESULT_CLZ,
                32'd0, 32'd0, 32'd32, "CLZ zero");
        run_alu(19, `ALU_OP_CLZ, `ALU_RESULT_CLZ,
                32'h8000_0000, 32'd0, 32'd0, "CLZ high bit");
        run_alu(20, `ALU_OP_CTZ, `ALU_RESULT_CTZ,
                32'd0, 32'd0, 32'd32, "CTZ zero");
        run_alu(20, `ALU_OP_CTZ, `ALU_RESULT_CTZ,
                32'h8000_0000, 32'd0, 32'd31, "CTZ high bit");
        run_alu(21, `ALU_OP_CPOP, `ALU_RESULT_CPOP,
                32'hffff_ffff, 32'd0, 32'd32, "CPOP all ones");
        run_alu(22, `ALU_OP_MIN, `ALU_RESULT_MIN,
                32'hffff_fffe, 32'd1, 32'hffff_fffe, "MIN");
        run_alu(23, `ALU_OP_MAX, `ALU_RESULT_MAX,
                32'hffff_fffe, 32'd1, 32'd1, "MAX");
        run_alu(24, `ALU_OP_MINU, `ALU_RESULT_MINU,
                32'hffff_fffe, 32'd1, 32'd1, "MINU");
        run_alu(25, `ALU_OP_MAXU, `ALU_RESULT_MAXU,
                32'hffff_fffe, 32'd1, 32'hffff_fffe, "MAXU");
        run_alu(26, `ALU_OP_SEXT_B, `ALU_RESULT_SEXT_B,
                32'h0000_0080, 32'd0, 32'hffff_ff80, "SEXT.B");
        run_alu(27, `ALU_OP_SEXT_H, `ALU_RESULT_SEXT_H,
                32'h0000_8001, 32'd0, 32'hffff_8001, "SEXT.H");
        run_alu(28, `ALU_OP_ZEXT_H, `ALU_RESULT_ZEXT_H,
                32'hffff_8001, 32'd0, 32'h0000_8001, "ZEXT.H");
        run_alu(29, `ALU_OP_ORC_B, `ALU_RESULT_ORC_B,
                32'h1200_0080, 32'd0, 32'hff00_00ff, "ORC.B");
        run_alu(30, `ALU_OP_REV8, `ALU_RESULT_REV8,
                32'h1122_3344, 32'd0, 32'h4433_2211, "REV8");
        run_alu(31, `ALU_OP_ROL, `ALU_RESULT_ROL,
                32'h1234_5678, 32'd8, 32'h3456_7812, "ROL");
        run_alu(32, `ALU_OP_ROR, `ALU_RESULT_ROR,
                32'h1234_5678, 32'd8, 32'h7812_3456, "ROR");
        run_alu(33, `ALU_OP_BSET, `ALU_RESULT_BSET,
                32'd0, 32'd5, 32'h0000_0020, "BSET");
        run_alu(34, `ALU_OP_BEXT, `ALU_RESULT_BEXT,
                32'h0000_0020, 32'd5, 32'd1, "BEXT");
        run_alu(35, `ALU_OP_BCLR, `ALU_RESULT_BCLR,
                32'hffff_ffff, 32'd5, 32'hffff_ffdf, "BCLR");
        run_alu(36, `ALU_OP_BINV, `ALU_RESULT_BINV,
                32'd0, 32'd5, 32'h0000_0020, "BINV");

        @(negedge clk);
        clear_requests();
        req_alu_i = 1;
        reg_we_i = 1;
        alu_op_info_i[`ALU_OP_ADD] = 1;
        alu_result_sel_i = `ALU_RESULT_ADDER;
        alu_wb_ready_i = 0;
        #1;
        check_bit("ALU backpressure stall", 1, stall_flag_o);
        coverage.sample(UNIT_TOP, 0, 0, 0, 0, 0, 0, 0, 1);
        alu_wb_ready_i = 1;
        clear_requests();

        run_branch(0, 32'd9, 32'd9, 1, "BEQ");
        run_branch(1, 32'd9, 32'd8, 1, "BNE");
        run_branch(2, 32'hffff_ffff, 32'd1, 1, "BLT");
        run_branch(3, 32'd2, 32'd1, 1, "BGE");
        run_branch(4, 32'd1, 32'hffff_ffff, 1, "BLTU");
        run_branch(5, 32'hffff_ffff, 32'd1, 1, "BGEU");
        run_branch(6, 32'h0000_2001, 32'd8, 1, "JALR");
        run_branch(7, 32'd1, 32'd2, 1, "predicted rollback");
        run_bru_controls();

        run_mul(0, 32'hffff_fffe, 32'd3, 32'hffff_fffa);
        run_mul(1, 32'hffff_fffe, 32'd3, 32'hffff_ffff);
        run_mul(2, 32'hffff_fffe, 32'd3, 32'hffff_ffff);
        run_mul(3, 32'hffff_ffff, 32'd2, 32'h0000_0001);
        run_zbc(0, 32'h0000_0003, 32'h0000_0005, 32'h0000_000f);
        run_zbc(1, 32'h8000_0000, 32'h0000_0003, 32'h0000_0001);
        run_zbc(2, 32'h8000_0000, 32'h0000_0003, 32'h0000_0003);
        run_zbc_backpressure();
        run_zbc_zero_destination();
        run_zbc_p3_ticket();

        run_div(0, -32'sd7, 32'd3, 32'hffff_fffe);
        run_div(1, 32'd7, 32'd3, 32'd2);
        run_div(2, -32'sd7, 32'd3, 32'hffff_ffff);
        run_div(3, 32'd7, 32'd3, 32'd1);
        // 通过EXU接口命中除零功能覆盖点。
        run_div(1, 32'd7, 32'd0, 32'hffff_ffff);
        run_div(2, 32'd7, 32'd0, 32'd7);
        // RISC-V规定有符号除法溢出不产生异常。
        run_div(0, 32'h8000_0000, 32'hffff_ffff, 32'h8000_0000);
        run_div(2, 32'h8000_0000, 32'hffff_ffff, 32'h0000_0000);

        run_csr(0, 32'ha5a5_5a5a, 32'h1234_5678, 32'h1234_5678);
        run_csr(1, 32'ha5a5_5a5a, 32'h0000_00f0, 32'ha5a5_5afa);
        run_csr(2, 32'ha5a5_5a5a, 32'h0000_00f0, 32'ha5a5_5a0a);

        @(negedge clk);
        clear_requests();
        req_csr_i = 1;
        csr_we_i = 1;
        reg_we_i = 1;
        csr_csrrw_i = 1;
        csr_wb_ready_i = 0;
        #1;
        check_bit("CSR backpressure stall", 1, stall_flag_o);
        csr_wb_ready_i = 1;
        clear_requests();

        run_load(0, 32'h0000_0002, 32'h80ff_7f01, 32'hffff_ffff);
        run_load(1, 32'h0000_0003, 32'h80ff_7f01, 32'h0000_0080);
        run_load(2, 32'h0000_0002, 32'h80ff_7f01, 32'hffff_80ff);
        run_load(3, 32'h0000_0002, 32'h80ff_7f01, 32'h0000_80ff);
        run_load(4, 32'h0000_0000, 32'h80ff_7f01, 32'h80ff_7f01);
        run_store(5, 32'h0000_0101, 32'h0000_00aa, 4'b0010,
                  32'haaaa_aa00);
        run_store(6, 32'h0000_0102, 32'h0000_beef, 4'b1100,
                  32'hbeef_0000);
        run_store(7, 32'h0000_0104, 32'h1122_3344, 4'b1111,
                  32'h1122_3344);
        run_store_data_before_address();

        // 明确更新 MUL 旁路寄存器组，避免前面的 Zbc 写回结果影响当前检查。
        run_mul(0, 32'd1, 32'd1, 32'd1);
        run_bypass();
        run_direct_read_response();
        // 使用无法缩减为16位的操作数检查分段乘法器低位结果。
        run_mul(0, 32'h1234_5678, 32'h0001_0001, 32'h68ac_5678);
        run_mul_invalid_op();
        run_mul_combined_low_select();
        run_mul_fast_pipeline();
        run_mul_backpressure();
        run_mul_bypass_buffer();
        run_mul_zero_destination();
        run_p3_ticket();
        run_lsu_queue_backpressure();

        run_split_load(2'd1, 32'h1144_3322);
        run_split_load(2'd2, 32'h2211_4433);
        run_split_load(2'd3, 32'h3322_1144);
        run_split_store();
        run_split_half_store();
        run_hot_cache();
        run_hot_cache_store_before_old_response();
        run_dtcm_lookahead_ticket();
        run_lr_sc();
        run_amo_rmw(15, `AMO_OP_SWAP, 32'h0000_0010, 32'h0000_0003,
                    32'h0000_0003, "AMOSWAP.W");
        run_amo_rmw(16, `AMO_OP_ADD, 32'h0000_0010, 32'h0000_0003,
                    32'h0000_0013, "AMOADD.W");
        run_amo_rmw(17, `AMO_OP_XOR, 32'h0000_0010, 32'h0000_0003,
                    32'h0000_0013, "AMOXOR.W");
        run_amo_rmw(18, `AMO_OP_AND, 32'h0000_0010, 32'h0000_0003,
                    32'h0000_0000, "AMOAND.W");
        run_amo_rmw(19, `AMO_OP_OR, 32'h0000_0010, 32'h0000_0003,
                    32'h0000_0013, "AMOOR.W");
        run_amo_rmw(20, `AMO_OP_MIN, 32'hffff_fffe, 32'h0000_0003,
                    32'hffff_fffe, "AMOMIN.W");
        run_amo_rmw(21, `AMO_OP_MAX, 32'hffff_fffe, 32'h0000_0003,
                    32'h0000_0003, "AMOMAX.W");
        run_amo_rmw(22, `AMO_OP_MINU, 32'hffff_fffe, 32'h0000_0003,
                    32'h0000_0003, "AMOMINU.W");
        run_amo_rmw(23, `AMO_OP_MAXU, 32'hffff_fffe, 32'h0000_0003,
                    32'hffff_fffe, "AMOMAXU.W");

        @(negedge clk);
        clear_requests();
        req_mem_i = 1;
        mem_misaligned_load_i = 1;
        mem_misaligned_store_i = 1;
        #1;
        check_bit("misaligned load export", 1, misaligned_load_o);
        check_bit("misaligned store export", 1, misaligned_store_o);
        req_mem_i = 0;
        mem_misaligned_load_i = 0;
        mem_misaligned_store_i = 0;

        req_alu_i = 1;
        req_csr_i = 1;
        reg_we_i = 1;
        csr_we_i = 1;
        alu_op_info_i[`ALU_OP_ADD] = 1;
        alu_result_sel_i = `ALU_RESULT_ADDER;
        csr_csrrw_i = 1;
        int_assert_i = 1;
        #1;
        check_bit("interrupt suppresses ALU write", 0, alu_reg_we_o);
        check_bit("interrupt suppresses CSR register write", 0,
                  csr_reg_we_o);
        check_bit("interrupt suppresses CSR state write", 0, csr_we_o);
        @(posedge clk);
        #1;
        int_assert_i = 0;
        clear_requests();

        int_jump_i = 1;
        #1;
        check_bit("interrupt redirect valid", 1, jump_flag_o);
        sys_op_ecall_i = 1;
        sys_op_ebreak_i = 1;
        sys_op_mret_i = 1;
        check_bit("ECALL export", 1, exu_op_ecall_o);
        check_bit("EBREAK export", 1, exu_op_ebreak_o);
        check_bit("MRET export", 1, exu_op_mret_o);
        coverage.sample(UNIT_TOP, 0, 0, 0, 0, 0, 0, 0, 0);

        $display("EXU_FUNCTIONAL_COVERAGE %.2f%%",
                 coverage.get_inst_coverage());
        if (coverage.get_inst_coverage() < 99.0) begin
            fail_count++;
            $error("EXU functional coverage below 99%%");
        end
        if (fail_count != 0) begin
            $fatal(1, "EXU_FEATURE_TEST_FAIL pass=%0d fail=%0d",
                   pass_count, fail_count);
        end
        $display("EXU_FEATURE_TEST_PASS pass=%0d fail=%0d",
                 pass_count, fail_count);
        $finish;
    end

    initial begin
        #2ms;
        $fatal(1, "EXU_FEATURE_TEST_TIMEOUT");
    end
endmodule
