// Optional debug hooks for the Verilator testbench.
// Keep these probes out of tb_top.sv so the main testbench stays readable.

`ifdef DEBUG_DISPLAY_REGS
    // Monitor GPR/CSR writes and dump the architectural state on demand.
    wire        write_gpr_reg = alkaid_soc_top_0.u_core.u_gpr.we_i;
    wire [ 4:0] write_gpr_addr = alkaid_soc_top_0.u_core.u_gpr.waddr_i;
    wire        write_csr_reg = alkaid_soc_top_0.u_core.u_csr.we_i;
    wire [31:0] write_csr_addr = alkaid_soc_top_0.u_core.u_csr.waddr_i;

    always @(posedge clk) begin
        if (write_gpr_reg && (write_gpr_addr == 5'd31)) begin
            $display("\n");
            $display("GPR Register Status:");
            for (r = 0; r < 32; r = r + 1)
                $display("x%2d = 0x%x", r, alkaid_soc_top_0.u_core.u_gpr.regs[r]);
        end else if (write_csr_reg && (write_csr_addr[11:0] == 12'hc00)) begin
            $display("\n");
            $display("CSR Register Status:");
            $display("cycle = 0x%x", alkaid_soc_top_0.u_core.u_csr.cycle[31:0]);
            $display("cycleh = 0x%x", alkaid_soc_top_0.u_core.u_csr.cycle[63:32]);
            $display("mtvec = 0x%x", alkaid_soc_top_0.u_core.u_csr.mtvec);
            $display("mstatus = 0x%x", alkaid_soc_top_0.u_core.u_csr.mstatus);
            $display("mepc = 0x%x", alkaid_soc_top_0.u_core.u_csr.mepc);
            $display("mie = 0x%x", alkaid_soc_top_0.u_core.u_csr.mie);
            $display("mcause = 0x%x", alkaid_soc_top_0.u_core.u_csr.mcause);
            $display("mscratch = 0x%x", alkaid_soc_top_0.u_core.u_csr.mscratch);
        end
    end
`endif

`ifdef COREMARK_PERF_PROBE
    reg [2:0]  coremark_probe_csr_reads;
    reg        coremark_probe_active;
    reg        coremark_probe_done;
    reg [63:0] coremark_probe_cycles;
    reg [63:0] coremark_probe_commits;
    reg [63:0] coremark_probe_ctrl_if_stall;
    reg [63:0] coremark_probe_ctrl_id_stall;
    reg [63:0] coremark_probe_ctrl_dispatch_stall;
    reg [63:0] coremark_probe_ctrl_flush;
    reg [63:0] coremark_probe_hdu_stall;
    reg [63:0] coremark_probe_exu_stall;
    reg [63:0] coremark_probe_mem_stall;
    reg [63:0] coremark_probe_ifu_ar_hsk;
    reg [63:0] coremark_probe_ifu_r_hsk;
    reg [63:0] coremark_probe_ifu_high_hit;
    reg [63:0] coremark_probe_ifu_high_fill_hold;
    reg [63:0] coremark_probe_lsu_ar_hsk;
    reg [63:0] coremark_probe_lsu_r_hsk;
    reg [63:0] coremark_probe_lsu_aw_hsk;
    reg [63:0] coremark_probe_lsu_b_hsk;
    reg [63:0] coremark_probe_lsu_read_cooldown;
    reg [63:0] coremark_probe_lsu_write_cooldown;
    reg [63:0] coremark_probe_branch_feedback;

    wire coremark_probe_cycle_csr =
        alkaid_soc_top_0.u_core.dispatch_req_csr &&
        ((alkaid_soc_top_0.u_core.dispatch_csr_addr[11:0] == `CSR_CYCLE) ||
         (alkaid_soc_top_0.u_core.dispatch_csr_addr[11:0] == `CSR_CYCLEH));
`ifdef ALKAID_RV64
    wire coremark_probe_start_read = coremark_probe_cycle_csr && (coremark_probe_csr_reads == 3'd0);
    wire coremark_probe_stop_read  = coremark_probe_cycle_csr && (coremark_probe_csr_reads == 3'd1);
`else
    wire coremark_probe_start_read = coremark_probe_cycle_csr && (coremark_probe_csr_reads == 3'd1);
    wire coremark_probe_stop_read  = coremark_probe_cycle_csr && (coremark_probe_csr_reads == 3'd3);
`endif

    always @(posedge clk) begin
        if (!rst_n) begin
            coremark_probe_csr_reads <= 3'd0;
            coremark_probe_active <= 1'b0;
            coremark_probe_done <= 1'b0;
            coremark_probe_cycles <= 64'd0;
            coremark_probe_commits <= 64'd0;
            coremark_probe_ctrl_if_stall <= 64'd0;
            coremark_probe_ctrl_id_stall <= 64'd0;
            coremark_probe_ctrl_dispatch_stall <= 64'd0;
            coremark_probe_ctrl_flush <= 64'd0;
            coremark_probe_hdu_stall <= 64'd0;
            coremark_probe_exu_stall <= 64'd0;
            coremark_probe_mem_stall <= 64'd0;
            coremark_probe_ifu_ar_hsk <= 64'd0;
            coremark_probe_ifu_r_hsk <= 64'd0;
            coremark_probe_ifu_high_hit <= 64'd0;
            coremark_probe_ifu_high_fill_hold <= 64'd0;
            coremark_probe_lsu_ar_hsk <= 64'd0;
            coremark_probe_lsu_r_hsk <= 64'd0;
            coremark_probe_lsu_aw_hsk <= 64'd0;
            coremark_probe_lsu_b_hsk <= 64'd0;
            coremark_probe_lsu_read_cooldown <= 64'd0;
            coremark_probe_lsu_write_cooldown <= 64'd0;
            coremark_probe_branch_feedback <= 64'd0;
        end else begin
            if (coremark_probe_cycle_csr && !coremark_probe_done) begin
                coremark_probe_csr_reads <= coremark_probe_csr_reads + 3'd1;
            end
            if (coremark_probe_start_read && !coremark_probe_done) begin
                coremark_probe_active <= 1'b1;
            end
            if (coremark_probe_stop_read && coremark_probe_active && !coremark_probe_done) begin
                coremark_probe_active <= 1'b0;
                coremark_probe_done <= 1'b1;
                $display("COREMARK_PROBE cycles=%0d commits=%0d if_stall=%0d id_stall=%0d dispatch_stall=%0d flush=%0d hdu_stall=%0d exu_stall=%0d mem_stall=%0d ifu_ar=%0d ifu_r=%0d ifu_high_hit=%0d ifu_high_fill_hold=%0d lsu_ar=%0d lsu_r=%0d lsu_aw=%0d lsu_b=%0d lsu_read_cooldown=%0d lsu_write_cooldown=%0d branch_feedback=%0d",
                         coremark_probe_cycles,
                         coremark_probe_commits,
                         coremark_probe_ctrl_if_stall,
                         coremark_probe_ctrl_id_stall,
                         coremark_probe_ctrl_dispatch_stall,
                         coremark_probe_ctrl_flush,
                         coremark_probe_hdu_stall,
                         coremark_probe_exu_stall,
                         coremark_probe_mem_stall,
                         coremark_probe_ifu_ar_hsk,
                         coremark_probe_ifu_r_hsk,
                         coremark_probe_ifu_high_hit,
                         coremark_probe_ifu_high_fill_hold,
                         coremark_probe_lsu_ar_hsk,
                         coremark_probe_lsu_r_hsk,
                         coremark_probe_lsu_aw_hsk,
                         coremark_probe_lsu_b_hsk,
                         coremark_probe_lsu_read_cooldown,
                         coremark_probe_lsu_write_cooldown,
                         coremark_probe_branch_feedback);
            end
            if (coremark_probe_active) begin
                coremark_probe_cycles <= coremark_probe_cycles + 64'd1;
                if (alkaid_soc_top_0.u_core.u_wbu.commit_valid_o) begin
                    coremark_probe_commits <= coremark_probe_commits + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.ctrl_stall_flag_o[`CU_STALL_IF]) begin
                    coremark_probe_ctrl_if_stall <= coremark_probe_ctrl_if_stall + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.ctrl_stall_flag_o[`CU_STALL_ID]) begin
                    coremark_probe_ctrl_id_stall <= coremark_probe_ctrl_id_stall + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.ctrl_stall_flag_o[`CU_STALL_DISPATCH]) begin
                    coremark_probe_ctrl_dispatch_stall <= coremark_probe_ctrl_dispatch_stall + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.ctrl_stall_flag_o[`CU_FLUSH]) begin
                    coremark_probe_ctrl_flush <= coremark_probe_ctrl_flush + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.dispatch_stall_flag_o) begin
                    coremark_probe_hdu_stall <= coremark_probe_hdu_stall + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.exu_stall_flag_o) begin
                    coremark_probe_exu_stall <= coremark_probe_exu_stall + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.exu_mem_stall_o) begin
                    coremark_probe_mem_stall <= coremark_probe_mem_stall + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.u_ifu.M_AXI_ARVALID &&
                    alkaid_soc_top_0.u_core.u_ifu.M_AXI_ARREADY) begin
                    coremark_probe_ifu_ar_hsk <= coremark_probe_ifu_ar_hsk + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.u_ifu.M_AXI_RVALID &&
                    alkaid_soc_top_0.u_core.u_ifu.M_AXI_RREADY) begin
                    coremark_probe_ifu_r_hsk <= coremark_probe_ifu_r_hsk + 64'd1;
                end
`ifdef ALKAID_RV64
                if (alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.rv64_high_hit) begin
                    coremark_probe_ifu_high_hit <= coremark_probe_ifu_high_hit + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.rv64_cache_fill_hold) begin
                    coremark_probe_ifu_high_fill_hold <= coremark_probe_ifu_high_fill_hold + 64'd1;
                end
`endif
                if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.M_AXI_ARVALID &&
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.M_AXI_ARREADY) begin
                    coremark_probe_lsu_ar_hsk <= coremark_probe_lsu_ar_hsk + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.M_AXI_RVALID &&
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.M_AXI_RREADY) begin
                    coremark_probe_lsu_r_hsk <= coremark_probe_lsu_r_hsk + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.M_AXI_AWVALID &&
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.M_AXI_AWREADY) begin
                    coremark_probe_lsu_aw_hsk <= coremark_probe_lsu_aw_hsk + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.M_AXI_BVALID &&
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.M_AXI_BREADY) begin
                    coremark_probe_lsu_b_hsk <= coremark_probe_lsu_b_hsk + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_cooldown_r) begin
                    coremark_probe_lsu_read_cooldown <= coremark_probe_lsu_read_cooldown + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.write_cooldown_r) begin
                    coremark_probe_lsu_write_cooldown <= coremark_probe_lsu_write_cooldown + 64'd1;
                end
                if (alkaid_soc_top_0.u_core.exu_branch_feedback_valid_o) begin
                    coremark_probe_branch_feedback <= coremark_probe_branch_feedback + 64'd1;
                end
            end
        end
    end
`endif

`ifdef DEBUG_TRAP_STATE
    reg trap_state_dumped;
    reg [31:0] trapdbg_m1_araddr;
    reg [31:0] trapdbg_m1_awaddr;
    wire [31:0] trapdbg_m1_waddr =
        (alkaid_soc_top_0.M1_AXI_AWVALID && alkaid_soc_top_0.M1_AXI_AWREADY) ?
        alkaid_soc_top_0.M1_AXI_AWADDR : trapdbg_m1_awaddr;
    always @(posedge clk) begin
        if (!rst_n) begin
            trap_state_dumped <= 1'b0;
            trapdbg_m1_araddr <= 32'h0;
            trapdbg_m1_awaddr <= 32'h0;
        end else begin
            if (alkaid_soc_top_0.u_core.u_gpr.we_i &&
                (alkaid_soc_top_0.u_core.u_gpr.waddr_i == 5'd1)) begin
                $display(
                    "TRAPDBG x1_write cycle=%0d pc=%08x wdata=0x%x dispatch_pc=%08x dispatch_inst=%08x",
                    cycle, pc,
                    alkaid_soc_top_0.u_core.u_gpr.wdata_i,
                    alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                    alkaid_soc_top_0.u_core.dispatch_inst_o);
            end
            if (alkaid_soc_top_0.u_core.u_gpr.we_i &&
                (alkaid_soc_top_0.u_core.u_gpr.waddr_i == 5'd2)) begin
                $display(
                    "TRAPDBG x2_write cycle=%0d pc=%08x wdata=0x%x dispatch_pc=%08x dispatch_inst=%08x",
                    cycle, pc,
                    alkaid_soc_top_0.u_core.u_gpr.wdata_i,
                    alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                    alkaid_soc_top_0.u_core.dispatch_inst_o);
            end
            if (alkaid_soc_top_0.u_core.u_gpr.we_i &&
                (alkaid_soc_top_0.u_core.u_gpr.waddr_i == 5'd10)) begin
                $display(
                    "TRAPDBG x10_write cycle=%0d pc=%08x wdata=0x%x dispatch_pc=%08x dispatch_inst=%08x",
                    cycle, pc,
                    alkaid_soc_top_0.u_core.u_gpr.wdata_i,
                    alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                    alkaid_soc_top_0.u_core.dispatch_inst_o);
            end
            if (rst_n &&
                (((alkaid_soc_top_0.u_core.dispatch_inst_addr_o >= 32'h8000_b3ac) &&
                  (alkaid_soc_top_0.u_core.dispatch_inst_addr_o <= 32'h8000_b400)) ||
                 ((alkaid_soc_top_0.u_core.dispatch_inst_addr_o >= 32'h8000_b6f4) &&
                  (alkaid_soc_top_0.u_core.dispatch_inst_addr_o <= 32'h8000_b70c)) ||
                 ((alkaid_soc_top_0.u_core.dispatch_inst_addr_o >= 32'h8000_ae54) &&
                  (alkaid_soc_top_0.u_core.dispatch_inst_addr_o <= 32'h8000_aed0)) ||
                 ((alkaid_soc_top_0.u_core.dispatch_inst_addr_o >= 32'h8000_afe0) &&
                  (alkaid_soc_top_0.u_core.dispatch_inst_addr_o <= 32'h8000_b080)) ||
                 ((alkaid_soc_top_0.u_core.dispatch_inst_addr_o >= 32'h8000_8d48) &&
                  (alkaid_soc_top_0.u_core.dispatch_inst_addr_o <= 32'h8000_8d90)))) begin
                $display(
                    "TRAPDBG pipe cycle=%0d pc=%08x inst=%08x ra=0x%x sp=0x%x a0=0x%x s0=0x%x t2=0x%x a7=0x%x t3=0x%x t4=0x%x t5=0x%x rs1=0x%x rs2=0x%x mem_addr=%08x mem_wdata=0x%x bjp=%0b bne=%0b ispred=%0b pred=%08x badder=%08x bnext=%08x beq=%0b brtake=%0b rb=%0b wrong=%0b exjump=%0b exjaddr=%08x ctrljump=%0b ctrljaddr=%08x ctrl=%b hdu=%0b exstall=%0b memstall=%0b wbu=%0b/%0d/0x%x",
                    cycle,
                    alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                    alkaid_soc_top_0.u_core.dispatch_inst_o,
                    alkaid_soc_top_0.u_core.u_gpr.regs[1],
                    alkaid_soc_top_0.u_core.u_gpr.regs[2],
                    alkaid_soc_top_0.u_core.u_gpr.regs[10],
                    alkaid_soc_top_0.u_core.u_gpr.regs[8],
                    alkaid_soc_top_0.u_core.u_gpr.regs[7],
                    alkaid_soc_top_0.u_core.u_gpr.regs[17],
                    alkaid_soc_top_0.u_core.u_gpr.regs[28],
                    alkaid_soc_top_0.u_core.u_gpr.regs[29],
                    alkaid_soc_top_0.u_core.u_gpr.regs[30],
                    alkaid_soc_top_0.u_core.dispatch_rs1_rdata,
                    alkaid_soc_top_0.u_core.dispatch_rs2_rdata,
                    alkaid_soc_top_0.u_core.dispatch_mem_addr,
                    alkaid_soc_top_0.u_core.dispatch_mem_wdata,
                    alkaid_soc_top_0.u_core.dispatch_req_bjp,
                    alkaid_soc_top_0.u_core.dispatch_bjp_op_bne,
                    alkaid_soc_top_0.u_core.dis_is_pred_branch_o,
                    alkaid_soc_top_0.u_core.dispatch_pred_jump_addr,
                    alkaid_soc_top_0.u_core.dispatch_bjp_adder_result,
                    alkaid_soc_top_0.u_core.dispatch_bjp_next_pc,
                    alkaid_soc_top_0.u_core.u_exu.u_bru.op1_eq_op2,
                    alkaid_soc_top_0.u_core.u_exu.u_bru.branch_taken,
                    alkaid_soc_top_0.u_core.u_exu.u_bru.pred_branch_rollback,
                    alkaid_soc_top_0.u_core.u_exu.u_bru.pred_branch_wrong_target,
                    alkaid_soc_top_0.u_core.exu_jump_flag_o,
                    alkaid_soc_top_0.u_core.exu_jump_addr_o,
                    alkaid_soc_top_0.u_core.ctrl_jump_flag_o,
                    alkaid_soc_top_0.u_core.ctrl_jump_addr_o,
                    alkaid_soc_top_0.u_core.ctrl_stall_flag_o,
                    alkaid_soc_top_0.u_core.dispatch_stall_flag_o,
                    alkaid_soc_top_0.u_core.exu_stall_flag_o,
                    alkaid_soc_top_0.u_core.exu_mem_stall_o,
                    alkaid_soc_top_0.u_core.wbu_reg_we_o,
                    alkaid_soc_top_0.u_core.wbu_reg_waddr_o,
                    alkaid_soc_top_0.u_core.wbu_reg_wdata_o);
            end
            if (rst_n &&
                ((cycle >= 64'd1190 && cycle <= 64'd1235) ||
                 (alkaid_soc_top_0.u_core.dispatch_inst_addr_o == 32'h8000_b3e8))) begin
                $display(
                    "TRAPDBG ifu cycle=%0d pc=%08x if_pc=%08x if_inst_addr=%08x if_inst=%08x if_valid=%0b ar=%0b/%0b araddr=%08x r=%0b/%0b ridcnt=%0d ridtop=%0d arid=%0d addrcnt=%0d instcnt=%0d vresp=%0b match=%0b jump=%0b stall_axi=%0b m1ar=%0b/%0b m1addr=%08x m1r=%0b/%0b muxcnt=%0d/%0d muxact=%0b/%0b muxgrant=%0b/%0b muxar=%0b/%0b muxaddr=%08x ppbar=%0b/%0b ppbaddr=%08x demuxact=%b demuxsel=%b demuxar=%0b/%0b demuxaddr=%08x dmar=%0b/%0b imemar=%0b/%0b",
                    cycle,
                    alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_ifetch.pc_o,
                    alkaid_soc_top_0.u_core.u_ifu.inst_addr,
                    alkaid_soc_top_0.u_core.u_ifu.inst_data,
                    alkaid_soc_top_0.u_core.u_ifu.inst_valid,
                    alkaid_soc_top_0.u_core.u_ifu.M_AXI_ARVALID,
                    alkaid_soc_top_0.u_core.u_ifu.M_AXI_ARREADY,
                    alkaid_soc_top_0.u_core.u_ifu.M_AXI_ARADDR,
                    alkaid_soc_top_0.u_core.u_ifu.M_AXI_RVALID,
                    alkaid_soc_top_0.u_core.u_ifu.M_AXI_RREADY,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.req_id_fifo_count,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.req_id_fifo_top,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.arid_reg,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.addr_fifo_count,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.inst_fifo_count,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.valid_resp,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.resp_batch_match,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.jump_flag_i,
                    alkaid_soc_top_0.u_core.u_ifu.u_ifu_axi_master.stall_axi_i,
                    alkaid_soc_top_0.M1_AXI_ARVALID,
                    alkaid_soc_top_0.M1_AXI_ARREADY,
                    alkaid_soc_top_0.M1_AXI_ARADDR,
                    alkaid_soc_top_0.M1_AXI_RVALID,
                    alkaid_soc_top_0.M1_AXI_RREADY,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_master_mux.m0_r_outstanding_cnt,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_master_mux.m1_r_outstanding_cnt,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_master_mux.m0_has_active_r,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_master_mux.m1_has_active_r,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_master_mux.m0_ar_grant,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_master_mux.m1_ar_grant,
                    alkaid_soc_top_0.u_axi_interconnect.mux_s_axi_arvalid,
                    alkaid_soc_top_0.u_axi_interconnect.mux_s_axi_arready,
                    alkaid_soc_top_0.u_axi_interconnect.mux_s_axi_araddr,
                    alkaid_soc_top_0.u_axi_interconnect.ppb_m_axi_arvalid,
                    alkaid_soc_top_0.u_axi_interconnect.ppb_m_axi_arready,
                    alkaid_soc_top_0.u_axi_interconnect.ppb_m_axi_araddr,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.has_active_r,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.select_r,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.S_AXI_ARVALID,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.S_AXI_ARREADY,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.S_AXI_ARADDR,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.DM_AXI_ARVALID,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.DM_AXI_ARREADY,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.IMEM_AXI_ARVALID,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.IMEM_AXI_ARREADY);
            end
            if (rst_n && (cycle >= 64'd13388) && (cycle <= 64'd13408)) begin
                $display(
                    "TRAPDBG bus cycle=%0d pc=%08x dpc=%08x inst=%08x lsu_req=%0b load=%0b store=%0b ld=%0b lw=%0b rd=%0d memaddr=%08x ar=%0b/%0b araddr=%08x r=%0b/%0b muxar=%0b/%0b muxaddr=%08x ppbar=%0b/%0b ppbaddr=%08x demuxar=%0b/%0b demuxaddr=%08x dmar=%0b/%0b imemar=%0b/%0b muxcnt=%0d/%0d demuxact=%b demuxsel=%b",
                    cycle, pc,
                    alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                    alkaid_soc_top_0.u_core.dispatch_inst_o,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.req_mem_i,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.mem_op_load_i,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.mem_op_store_i,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.mem_op_ld_i,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.mem_op_lw_i,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.rd_addr_i,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.mem_addr_i,
                    alkaid_soc_top_0.M1_AXI_ARVALID,
                    alkaid_soc_top_0.M1_AXI_ARREADY,
                    alkaid_soc_top_0.M1_AXI_ARADDR,
                    alkaid_soc_top_0.M1_AXI_RVALID,
                    alkaid_soc_top_0.M1_AXI_RREADY,
                    alkaid_soc_top_0.u_axi_interconnect.mux_s_axi_arvalid,
                    alkaid_soc_top_0.u_axi_interconnect.mux_s_axi_arready,
                    alkaid_soc_top_0.u_axi_interconnect.mux_s_axi_araddr,
                    alkaid_soc_top_0.u_axi_interconnect.ppb_m_axi_arvalid,
                    alkaid_soc_top_0.u_axi_interconnect.ppb_m_axi_arready,
                    alkaid_soc_top_0.u_axi_interconnect.ppb_m_axi_araddr,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.S_AXI_ARVALID,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.S_AXI_ARREADY,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.S_AXI_ARADDR,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.DM_AXI_ARVALID,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.DM_AXI_ARREADY,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.IMEM_AXI_ARVALID,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.IMEM_AXI_ARREADY,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_master_mux.m0_r_outstanding_cnt,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_master_mux.m1_r_outstanding_cnt,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.has_active_r,
                    alkaid_soc_top_0.u_axi_interconnect.i_axi_slave_demux.select_r);
            end
            if (alkaid_soc_top_0.M1_AXI_AWVALID && alkaid_soc_top_0.M1_AXI_AWREADY &&
                ((alkaid_soc_top_0.M1_AXI_AWADDR >= 32'h8010_ff50) ||
                 ((alkaid_soc_top_0.M1_AXI_AWADDR >= 32'h8010_2040) &&
                  (alkaid_soc_top_0.M1_AXI_AWADDR <= 32'h8010_2250)))) begin
                trapdbg_m1_awaddr <= alkaid_soc_top_0.M1_AXI_AWADDR;
                $display(
                    "TRAPDBG m1_aw cycle=%0d pc=%08x addr=%08x",
                    cycle, pc, alkaid_soc_top_0.M1_AXI_AWADDR);
            end
            if (alkaid_soc_top_0.M1_AXI_WVALID && alkaid_soc_top_0.M1_AXI_WREADY &&
                ((trapdbg_m1_waddr >= 32'h8010_ff50) ||
                 ((trapdbg_m1_waddr >= 32'h8010_2040) &&
                  (trapdbg_m1_waddr <= 32'h8010_2250)))) begin
                $display(
                    "TRAPDBG m1_w cycle=%0d pc=%08x awaddr=%08x data=0x%x strb=%0h",
                    cycle, pc,
                    trapdbg_m1_waddr,
                    alkaid_soc_top_0.M1_AXI_WDATA,
                    alkaid_soc_top_0.M1_AXI_WSTRB);
            end
            if (alkaid_soc_top_0.M1_AXI_ARVALID && alkaid_soc_top_0.M1_AXI_ARREADY) begin
                trapdbg_m1_araddr <= alkaid_soc_top_0.M1_AXI_ARADDR;
                if (alkaid_soc_top_0.M1_AXI_ARADDR >= 32'h8010_ff50) begin
                    $display(
                        "TRAPDBG m1_ar cycle=%0d pc=%08x dispatch_pc=%08x inst=%08x addr=%08x issue_rd=%0d rd_ptr=%0d wr_ptr=%0d count=%0d",
                        cycle, pc,
                        alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                        alkaid_soc_top_0.u_core.dispatch_inst_o,
                        alkaid_soc_top_0.M1_AXI_ARADDR,
                        alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.issue_rd_addr_i,
                        alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_rd_ptr,
                        alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_wr_ptr,
                        alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_count);
                end
                if ((alkaid_soc_top_0.M1_AXI_ARADDR >= 32'h8010_2040) &&
                    (alkaid_soc_top_0.M1_AXI_ARADDR <= 32'h8010_2250)) begin
                    $display(
                        "TRAPDBG m1_ar cycle=%0d pc=%08x dispatch_pc=%08x inst=%08x addr=%08x issue_rd=%0d rd_ptr=%0d wr_ptr=%0d count=%0d",
                        cycle, pc,
                        alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                        alkaid_soc_top_0.u_core.dispatch_inst_o,
                        alkaid_soc_top_0.M1_AXI_ARADDR,
                        alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.issue_rd_addr_i,
                        alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_rd_ptr,
                        alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_wr_ptr,
                        alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_count);
                end
            end
            if (alkaid_soc_top_0.M1_AXI_RVALID && alkaid_soc_top_0.M1_AXI_RREADY &&
                ((trapdbg_m1_araddr >= 32'h8010_ff50) ||
                 ((trapdbg_m1_araddr >= 32'h8010_2040) &&
                  (trapdbg_m1_araddr <= 32'h8010_2250)))) begin
                $display(
                    "TRAPDBG m1_r cycle=%0d pc=%08x araddr=%08x data=0x%x curr_rd=%0d rd_ptr=%0d wr_ptr=%0d count=%0d",
                    cycle, pc, trapdbg_m1_araddr, alkaid_soc_top_0.M1_AXI_RDATA,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.curr_rd_addr,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_rd_ptr,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_wr_ptr,
                    alkaid_soc_top_0.u_core.u_exu.u_lsu_lsu.read_fifo_count);
            end
            if (alkaid_soc_top_0.u_core.u_csr.we_i &&
                (alkaid_soc_top_0.u_core.u_csr.waddr_i[11:0] == 12'h341)) begin
                $display(
                    "TRAPDBG mepc_ex_write cycle=%0d pc=%08x data=0x%x sp=0x%x",
                    cycle, pc,
                    alkaid_soc_top_0.u_core.u_csr.data_i,
                    alkaid_soc_top_0.u_core.u_gpr.regs[2]);
            end
            if (alkaid_soc_top_0.u_core.u_csr.clint_we_i &&
                (alkaid_soc_top_0.u_core.u_csr.clint_waddr_i[11:0] == 12'h341)) begin
                $display(
                    "TRAPDBG mepc_clint_write cycle=%0d pc=%08x data=0x%x sp=0x%x",
                    cycle, pc,
                    alkaid_soc_top_0.u_core.u_csr.clint_data_i,
                    alkaid_soc_top_0.u_core.u_gpr.regs[2]);
            end
            if (pc == 32'h8000_01f8) begin
                $display(
                    "TRAPDBG mret cycle=%0d pc=%08x mepc=0x%x mstatus=0x%x sp=0x%x ra=0x%x",
                    cycle, pc,
                    alkaid_soc_top_0.u_core.u_csr.mepc,
                    alkaid_soc_top_0.u_core.u_csr.mstatus,
                    alkaid_soc_top_0.u_core.u_gpr.regs[2],
                    alkaid_soc_top_0.u_core.u_gpr.regs[1]);
            end
            if (!trap_state_dumped && (pc == 32'h8000_04c0)) begin
            $display(
                "TRAPDBG cycle=%0d pc=%08x mcause=0x%x mepc=0x%x mtval=0x%x mtvec=0x%x mstatus=0x%x mie=0x%x mip=0x%x mscratch=0x%x",
                cycle, pc,
                alkaid_soc_top_0.u_core.u_csr.mcause,
                alkaid_soc_top_0.u_core.u_csr.mepc,
                alkaid_soc_top_0.u_core.u_csr.mtval,
                alkaid_soc_top_0.u_core.u_csr.mtvec,
                alkaid_soc_top_0.u_core.u_csr.mstatus,
                alkaid_soc_top_0.u_core.u_csr.mie,
                alkaid_soc_top_0.u_core.u_csr.mip,
                alkaid_soc_top_0.u_core.u_csr.mscratch);
            trap_state_dumped <= 1'b1;
            end
        end
    end
`endif

`ifdef DEBUG_PIPE_TRACE
    always @(posedge clk) begin
        if (rst_n && (cycle < 64'd4000) &&
            (alkaid_soc_top_0.u_core.exu_jump_flag_o ||
             alkaid_soc_top_0.u_core.if_is_pred_branch_o ||
             alkaid_soc_top_0.u_core.exu_ras_push_valid_o ||
             alkaid_soc_top_0.u_core.exu_ras_pop_valid_o)) begin
            $display(
                "RASDBG cycle=%0d pc=%08x if_pred=%0b pred_addr=%08x inst=%08x exu_jump=%0b exu_jump_addr=%08x ras_push=%0b ras_push_addr=%08x ras_pop=%0b",
                cycle, pc, alkaid_soc_top_0.u_core.if_is_pred_branch_o,
                alkaid_soc_top_0.u_core.if_pred_jump_addr_o,
                alkaid_soc_top_0.u_core.dispatch_inst_o,
                alkaid_soc_top_0.u_core.exu_jump_flag_o,
                alkaid_soc_top_0.u_core.exu_jump_addr_o,
                alkaid_soc_top_0.u_core.exu_ras_push_valid_o,
                alkaid_soc_top_0.u_core.exu_ras_push_addr_o,
                alkaid_soc_top_0.u_core.exu_ras_pop_valid_o);
        end
    end
`endif

`ifdef DEBUG_XPUTC_TRACE
    always @(posedge clk) begin
        if (rst_n &&
            (alkaid_soc_top_0.u_core.dispatch_inst_addr_o >= 32'h8000_06b4) &&
            (alkaid_soc_top_0.u_core.dispatch_inst_addr_o <= 32'h8000_0738)) begin
            $display(
                "XPUTCDBG cycle=%0d pc=%08x inst=%08x rs1=%016x rs2=%016x mem_addr=%08x jump=%0b jump_addr=%08x ctrl_stall=%b dis_stall=%0b exu_stall=%0b mem_stall=%0b commit=%0b",
                cycle, alkaid_soc_top_0.u_core.dispatch_inst_addr_o,
                alkaid_soc_top_0.u_core.dispatch_inst_o,
                alkaid_soc_top_0.u_core.dispatch_rs1_rdata,
                alkaid_soc_top_0.u_core.dispatch_rs2_rdata,
                alkaid_soc_top_0.u_core.dispatch_mem_addr,
                alkaid_soc_top_0.u_core.exu_jump_flag_o,
                alkaid_soc_top_0.u_core.exu_jump_addr_o,
                alkaid_soc_top_0.u_core.ctrl_stall_flag_o,
                alkaid_soc_top_0.u_core.dispatch_stall_flag_o,
                alkaid_soc_top_0.u_core.exu_stall_flag_o,
                alkaid_soc_top_0.u_core.exu_mem_stall_o,
                alkaid_soc_top_0.u_core.wbu_commit_valid_o);
        end
    end
`endif

`ifdef ENABLE_IRQ_MONITOR
    reg swi_last;
    always @(posedge clk) begin
        if (!rst_n) begin
            swi_last <= 1'b0;
        end else if (swi != swi_last) begin
            $display("------------------------------------------------------------");
            $display("swi changed to %b at pc=0x%08x, cycle=%0d", swi, pc, cycle);
            $display("------------------------------------------------------------");
            swi_last <= swi;
        end
    end

    reg timer_irq_last;
    always @(posedge clk) begin
        if (!rst_n) begin
            timer_irq_last <= 1'b0;
        end else if (timer_irq != timer_irq_last) begin
            $display("------------------------------------------------------------");
            $display("timer_irq changed to %b at pc=0x%08x, cycle=%0d", timer_irq, pc, cycle);
            $display("------------------------------------------------------------");
            timer_irq_last <= timer_irq;
        end
    end
`endif

`ifdef ENABLE_EXT_IRQ_MONITOR
    reg [10:0] irq_sources_last;
    reg        irq_valid_last;
    always @(posedge clk) begin
        if (!rst_n) begin
            irq_sources_last <= 11'b0;
            irq_valid_last   <= 1'b0;
        end else begin
            if (irq_sources != irq_sources_last) begin
                $display("------------------------------------------------------------");
                $display("irq_sources changed to %b at pc=0x%08x, cycle=%0d", irq_sources, pc,
                         cycle);
                $display("------------------------------------------------------------");
                irq_sources_last <= irq_sources;
            end
            if (irq_valid != irq_valid_last) begin
                $display("------------------------------------------------------------");
                $display("irq_valid changed to %b at pc=0x%08x, cycle=%0d", irq_valid, pc, cycle);
                $display("------------------------------------------------------------");
                irq_valid_last <= irq_valid;
            end
        end
    end
`endif

`ifdef DEBUG_CLINT_AXI
    reg swi_dbg_last;
    reg msip_dbg_last;

    always @(posedge clk) begin
        if (!rst_n) begin
            swi_dbg_last <= 1'b0;
            msip_dbg_last <= 1'b0;
        end else begin
            if (alkaid_soc_top_0.OM1_AXI_AWVALID && alkaid_soc_top_0.OM1_AXI_AWREADY) begin
                $display("CLINTDBG AW cycle=%0d pc=%08x addr=%08x", cycle, pc,
                         alkaid_soc_top_0.OM1_AXI_AWADDR);
            end
            if (alkaid_soc_top_0.OM1_AXI_WVALID && alkaid_soc_top_0.OM1_AXI_WREADY) begin
                $display("CLINTDBG W  cycle=%0d pc=%08x data=%016x strb=%0h", cycle, pc,
                         alkaid_soc_top_0.OM1_AXI_WDATA, alkaid_soc_top_0.OM1_AXI_WSTRB);
            end
            if (alkaid_soc_top_0.OM1_AXI_BVALID && alkaid_soc_top_0.OM1_AXI_BREADY) begin
                $display("CLINTDBG B  cycle=%0d pc=%08x resp=%0h", cycle, pc,
                         alkaid_soc_top_0.OM1_AXI_BRESP);
            end
            if (alkaid_soc_top_0.OM1_AXI_ARVALID && alkaid_soc_top_0.OM1_AXI_ARREADY) begin
                $display("CLINTDBG AR cycle=%0d pc=%08x addr=%08x", cycle, pc,
                         alkaid_soc_top_0.OM1_AXI_ARADDR);
            end
            if (alkaid_soc_top_0.OM1_AXI_RVALID && alkaid_soc_top_0.OM1_AXI_RREADY) begin
                $display("CLINTDBG R  cycle=%0d pc=%08x data=%016x resp=%0h", cycle, pc,
                         alkaid_soc_top_0.OM1_AXI_RDATA, alkaid_soc_top_0.OM1_AXI_RRESP);
            end
            if (swi != swi_dbg_last) begin
                $display("CLINTDBG SWI cycle=%0d pc=%08x swi=%0b", cycle, pc, swi);
                swi_dbg_last <= swi;
            end
            if (alkaid_soc_top_0.u_clint.u_clint_swi.msip != msip_dbg_last) begin
                $display("CLINTDBG MSIP cycle=%0d pc=%08x msip=%0b", cycle, pc,
                         alkaid_soc_top_0.u_clint.u_clint_swi.msip);
                msip_dbg_last <= alkaid_soc_top_0.u_clint.u_clint_swi.msip;
            end
        end
    end
`endif

`ifdef DEBUG_SWIRQ_TRACE
    always @(posedge clk) begin
        if (rst_n &&
            (alkaid_soc_top_0.u_core.u_dispatch.pipe_inst_addr_o >= 32'h8000_0e30) &&
            (alkaid_soc_top_0.u_core.u_dispatch.pipe_inst_addr_o <= 32'h8000_0e68)) begin
            $display(
                "SWIRQDBG cycle=%0d pc=%08x inst=%08x mem_addr=%08x exu_stall=%0b mem_stall=%0b M1_AW=%0b/%0b %08x M1_W=%0b/%0b %016x st=%0h M1_B=%0b/%0b OM1_AW=%0b/%0b %08x OM1_W=%0b/%0b %016x st=%0h OM1_B=%0b/%0b msip=%0b swi=%0b",
                cycle,
                alkaid_soc_top_0.u_core.u_dispatch.pipe_inst_addr_o,
                alkaid_soc_top_0.u_core.dispatch_inst_o,
                alkaid_soc_top_0.u_core.dispatch_mem_addr,
                alkaid_soc_top_0.u_core.exu_stall_flag_o,
                alkaid_soc_top_0.u_core.exu_mem_stall_o,
                alkaid_soc_top_0.M1_AXI_AWVALID,
                alkaid_soc_top_0.M1_AXI_AWREADY,
                alkaid_soc_top_0.M1_AXI_AWADDR,
                alkaid_soc_top_0.M1_AXI_WVALID,
                alkaid_soc_top_0.M1_AXI_WREADY,
                alkaid_soc_top_0.M1_AXI_WDATA,
                alkaid_soc_top_0.M1_AXI_WSTRB,
                alkaid_soc_top_0.M1_AXI_BVALID,
                alkaid_soc_top_0.M1_AXI_BREADY,
                alkaid_soc_top_0.OM1_AXI_AWVALID,
                alkaid_soc_top_0.OM1_AXI_AWREADY,
                alkaid_soc_top_0.OM1_AXI_AWADDR,
                alkaid_soc_top_0.OM1_AXI_WVALID,
                alkaid_soc_top_0.OM1_AXI_WREADY,
                alkaid_soc_top_0.OM1_AXI_WDATA,
                alkaid_soc_top_0.OM1_AXI_WSTRB,
                alkaid_soc_top_0.OM1_AXI_BVALID,
                alkaid_soc_top_0.OM1_AXI_BREADY,
                alkaid_soc_top_0.u_clint.u_clint_swi.msip,
                swi);
        end
    end
`endif
