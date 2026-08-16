`include "defines.svh"

// 检查HDU回滚清除LSU/MUL占用者及新分配清除旧LSU占用者。
module hdu_cov_tb;
    logic clk = 1'b0;
    always #5 clk = ~clk;

    `include "verif/include/coverage_check_tasks.svh"

    logic rst_n;
    logic rd_we_valid;
    logic alloc_cancel_i;
    logic [4:0] rd_addr;
    logic [4:0] rs1_addr;
    logic [4:0] rs2_addr;
    logic id_payload_advance_i;
    logic held_rs1_alloc_match_i;
    logic held_rs2_alloc_match_i;
    logic rd_we;
    logic rs1_re;
    logic rs2_re;
    logic [`EX_INFO_BUS_WIDTH-1:0] ex_info_bus;
    logic inst_valid_i;
    logic is_mem_inst_i;
    logic is_mem_store_i;
    logic bjp_cond_compare_i;
    logic full_barrier_i;
    logic [(1 << `COMMIT_ID_WIDTH)-1:0] agu_forward_valid_i;
    logic lsu_load_bypass_i;
    logic lsu_load_bypass_commit_now_i;
    logic [`COMMIT_ID_WIDTH-1:0] lsu_load_bypass_id_i;
    logic mul_bypass_i;
    logic [`COMMIT_ID_WIDTH-1:0] mul_bypass_id_i;
    logic [4:0] alloc_rd_addr_i;
    logic alloc_rd_we_i;
    logic [`EX_INFO_BUS_WIDTH-1:0] alloc_ex_info_bus_i;
    logic commit_valid_i;
    logic [`COMMIT_ID_WIDTH-1:0] commit_id_i;
    logic flush_pop_i;
    wire [`COMMIT_ID_WIDTH-1:0] commit_id_o;
    wire rs2_dep_valid_o;

    hdu dut (
        .clk,
        .rst_n,
        .rd_we_valid,
        .alloc_cancel_i,
        .rd_addr,
        .id_payload_advance_i,
        .next_rs1_addr_i(rs1_addr),
        .next_rs2_addr_i(rs2_addr),
        .held_rs1_alloc_match_i,
        .held_rs2_alloc_match_i,
        .rd_we,
        .rs1_re,
        .rs2_re,
        .ex_info_bus,
        .inst_valid_i,
        .is_mem_inst_i,
        .is_mem_store_i,
        .bjp_cond_compare_i,
        .full_barrier_i,
        .agu_forward_valid_i,
        .lsu_load_bypass_i,
        .lsu_load_bypass_commit_now_i,
        .lsu_load_bypass_id_i,
        .mul_bypass_i,
        .mul_bypass_id_i,
        .alloc_rd_addr_i,
        .alloc_rd_we_i,
        .alloc_ex_info_bus_i,
        .commit_valid_i,
        .commit_id_i,
        .flush_pop_i,
        .commit_id_o,
        .rs2_dep_valid_o
    );

    task automatic clear_inputs();
        rd_we_valid = 0;
        alloc_cancel_i = 0;
        rd_addr = 0;
        rs1_addr = 0;
        rs2_addr = 0;
        id_payload_advance_i = 0;
        held_rs1_alloc_match_i = 0;
        held_rs2_alloc_match_i = 0;
        rd_we = 0;
        rs1_re = 0;
        rs2_re = 0;
        ex_info_bus = `EX_INFO_ALU;
        inst_valid_i = 0;
        is_mem_inst_i = 0;
        is_mem_store_i = 0;
        bjp_cond_compare_i = 0;
        full_barrier_i = 0;
        agu_forward_valid_i = 0;
        lsu_load_bypass_i = 0;
        lsu_load_bypass_commit_now_i = 0;
        lsu_load_bypass_id_i = 0;
        mul_bypass_i = 0;
        mul_bypass_id_i = 0;
        alloc_rd_addr_i = 0;
        alloc_rd_we_i = 0;
        alloc_ex_info_bus_i = `EX_INFO_ALU;
        commit_valid_i = 0;
        commit_id_i = 0;
        flush_pop_i = 0;
    endtask

    task automatic reset_dut();
        @(negedge clk);
        clear_inputs();
        rst_n = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1;
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;
        rst_n = 0;
        clear_inputs();

        reset_dut();
        commit_valid_i = 1;
        commit_id_i = 2'd1;
        lsu_load_bypass_i = 1;
        lsu_load_bypass_id_i = 2'd1;
        lsu_load_bypass_commit_now_i = 1;
        #1;
        check_bit("HDU current WBU LSU completion retains dependency", 1,
                  dut.lsu_bypass_commit_same);
        check_bit("HDU current WBU removes committed owner", 1,
                  |dut.held_commit_kill_oh);
        check_bit("HDU current WBU without dependency has no local visibility", 0,
                  dut.rs1_lsu_commit_visible);
        lsu_load_bypass_commit_now_i = 0;
        #1;
        check_bit("HDU direct LSU completion is not current WBU", 0,
                  dut.lsu_bypass_commit_same);
        check_bit("HDU direct LSU completion removes committed owner", 1,
                  |dut.held_commit_kill_oh);

        // 先建立同一条 load 的两路源操作数依赖。随后分别检查未资格化的热结果
        // 与已寄存普通 AXI/DTCM 结果，确保宽依赖状态始终删除提交编号。
        reset_dut();
        @(negedge clk);
        clear_inputs();
        rd_we_valid = 1;
        alloc_rd_addr_i = 5'd13;
        alloc_rd_we_i = 1;
        alloc_ex_info_bus_i = `EX_INFO_LOAD;
        @(posedge clk);
        #1;
        check_bit("HDU local LSU test allocates load", 1, dut.fifo_valid[0]);

        @(negedge clk);
        clear_inputs();
        id_payload_advance_i = 1;
        rs1_addr = 5'd13;
        rs2_addr = 5'd13;
        rs1_re = 1;
        rs2_re = 1;
        @(posedge clk);
        #1;
        check_bit("HDU local LSU rs1 dependency installed", 1,
                  dut.rs1_dep_live_q);
        check_bit("HDU local LSU rs2 dependency installed", 1,
                  dut.rs2_dep_live_q);

        @(negedge clk);
        clear_inputs();
        rs1_addr = 5'd13;
        rs2_addr = 5'd13;
        rs1_re = 1;
        rs2_re = 1;
        lsu_load_bypass_i = 1;
        lsu_load_bypass_id_i = 2'd0;
        #1;
        check_bit("HDU hot LSU rs1 bypass stays visible", 1,
                  dut.rs1_lsu_live_bypass);
        check_bit("HDU hot LSU rs2 bypass stays visible", 1,
                  dut.rs2_lsu_live_bypass);

        commit_valid_i = 1;
        commit_id_i = 2'd0;
        #1;
        check_bit("HDU unqualified LSU result is not current WBU", 0,
                  dut.lsu_bypass_commit_same);
        check_bit("HDU unqualified LSU rs1 stays hidden after commit", 0,
                  dut.rs1_latest_live);
        check_bit("HDU unqualified LSU rs2 stays hidden after commit", 0,
                  dut.rs2_latest_live);

        lsu_load_bypass_commit_now_i = 1;
        #1;
        check_bit("HDU qualified LSU result matches current WBU", 1,
                  dut.lsu_bypass_commit_same);
        check_bit("HDU wide rs1 owner remains removed", 0,
                  |dut.rs1_live_oh);
        check_bit("HDU wide rs2 owner remains removed", 0,
                  |dut.rs2_live_oh);
        check_bit("HDU local rs1 LSU visibility restores ready", 1,
                  dut.rs1_lsu_commit_visible);
        check_bit("HDU local rs2 LSU visibility restores ready", 1,
                  dut.rs2_lsu_commit_visible);
        check_bit("HDU qualified LSU rs1 bypass is selected", 1,
                  dut.rs1_lsu_live_bypass);
        check_bit("HDU qualified LSU rs2 bypass is selected", 1,
                  dut.rs2_lsu_live_bypass);
        check_bit("HDU qualified LSU rs1 is not blocked", 0,
                  dut.rs1_dep_blocked_o);
        check_bit("HDU qualified LSU rs2 is not blocked", 0,
                  dut.rs2_dep_blocked_o);

        reset_dut();
        rd_we_valid = 1;
        alloc_rd_addr_i = 5'd7;
        alloc_rd_we_i = 1;
        alloc_ex_info_bus_i = `EX_INFO_LOAD;
        lsu_load_bypass_i = 1;
        lsu_load_bypass_id_i = 0;
        @(posedge clk);
        #1;
        check_bit("HDU LSU owner installed", 1,
                  |dut.lsu_bank_owner_oh);
        @(negedge clk);
        clear_inputs();
        flush_pop_i = 1;
        @(posedge clk);
        #1;
        check_bit("HDU rollback clears LSU owner", 0,
                  |dut.lsu_bank_owner_oh);

        reset_dut();
        rd_we_valid = 1;
        alloc_rd_addr_i = 5'd8;
        alloc_rd_we_i = 1;
        alloc_ex_info_bus_i = `EX_INFO_MUL;
        @(posedge clk);
        #1;
        check_bit("HDU MUL allocation is installed", 1, dut.fifo_valid[0]);

        // 乘法器完成信号在接收请求后的下一周期出现。先建立记分牌项，再施加完成脉冲；
        // P3 使用专用紧凑记分牌，P4/P5 使用本模块的该旁路时序。
        @(negedge clk);
        clear_inputs();
        mul_bypass_i = 1;
        mul_bypass_id_i = 0;
        @(posedge clk);
        #1;
        check_bit("HDU MUL owner installed", 1,
                  |dut.mul_bank_owner_oh);
        @(negedge clk);
        clear_inputs();
        flush_pop_i = 1;
        @(posedge clk);
        #1;
        check_bit("HDU rollback clears MUL owner", 0,
                  |dut.mul_bank_owner_oh);

        reset_dut();
        lsu_load_bypass_i = 1;
        lsu_load_bypass_id_i = 0;
        @(posedge clk);
        #1;
        check_bit("HDU unallocated x0-style LSU completion ignored", 0,
                  |dut.lsu_bank_owner_oh);
        @(negedge clk);
        clear_inputs();
        rd_we_valid = 1;
        alloc_rd_addr_i = 5'd9;
        alloc_rd_we_i = 1;
        alloc_ex_info_bus_i = `EX_INFO_ALU;
        @(posedge clk);
        #1;
        check_bit("HDU new ALU allocation remains free of stale LSU owner", 0,
                  |dut.lsu_bank_owner_oh);

        reset_dut();
        mul_bypass_i = 1;
        mul_bypass_id_i = 0;
        @(posedge clk);
        #1;
        check_bit("HDU unallocated x0-style MUL completion ignored", 0,
                  |dut.mul_bank_owner_oh);

        reset_dut();
        rd_we_valid = 1;
        alloc_cancel_i = 1;
        alloc_rd_addr_i = 5'd11;
        alloc_rd_we_i = 1;
        alloc_ex_info_bus_i = `EX_INFO_ALU;
        @(posedge clk);
        #1;
        check_bit("HDU cancelled allocation leaves scoreboard empty", 0,
                  |dut.fifo_valid);

        reset_dut();
        rd_we_valid = 1;
        alloc_rd_addr_i = 5'd10;
        alloc_rd_we_i = 1;
        alloc_ex_info_bus_i = `EX_INFO_ALU;
        held_rs2_alloc_match_i = 1;
        @(posedge clk);
        #1;
        check_bit("HDU held rs2 allocation response", 0,
                  rs2_dep_valid_o);

        // 检查直接配置独热码译码中的两个或运算项。
        // 寄存配置也使用该函数，因此每种流水线构建都会执行公共辅助代码。
        check32("HDU one-hot decode slot 2", 32'd2,
                dut.onehot_to_id(4'b0100));
        check32("HDU one-hot decode slot 3", 32'd3,
                dut.onehot_to_id(4'b1000));

        finish_case("hdu");
    end

    initial begin
        #1ms;
        $fatal(1, "COV_CASE_TIMEOUT module=hdu");
    end
endmodule
