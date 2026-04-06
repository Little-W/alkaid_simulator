`timescale 1ns/1ps

`include "defines.svh"

module tb_exu_lsu_cache;
    localparam int DATAW = 32;
    localparam int ADDRW = 32;
    localparam int BURSTMAX = 4;
    localparam int CACHE_BYTES = 1024;
    localparam logic [31:0] CacheBaseAddr = 32'h8000_0000;
    localparam logic [31:0] JumpBaseAddr = 32'h8000_1000;
    localparam logic [31:0] CacheSetStride = 32'h0000_0100;
    localparam logic [31:0] JumpStride = 32'h0000_0080;
    localparam int CacheWordsPerLine = 8;
    localparam int TestRamWords = 4096;
    localparam int ContigScanWords = 128;
    localparam int JumpScanCount = 64;
    localparam int WriteSmokeCount = 32;
    localparam int RandomWorkingWords = 32;
    localparam int OutstandingWorkingWords = 512;
    localparam int RandomRWRounds = 1000;
    localparam int RandomOutstandingRounds = 1000;

    reg clk;
    reg rst_n;

    logic [31:0] cycle_cnt;

    axi_lite_if #(
        .ADDR_W(ADDRW),
        .DATA_W(DATAW)
    ) s_axi (
        .clk(clk)
    );

    axi_lite_if #(
        .ADDR_W(ADDRW),
        .DATA_W(DATAW)
    ) m_axi (
        .clk(clk)
    );

    exu_lsu_stream_if #(
        .COMMIT_ID_WIDTH(`COMMIT_ID_WIDTH),
        .BURST_MAX(BURSTMAX)
    ) lsu_bus (
        .clk(clk),
        .cycle_cnt(cycle_cnt)
    );

    localparam int OUTSTANDINGREADS = 8;
    reg [31:0] rd_exp_data [OUTSTANDINGREADS];
    reg [31:0] rd_exp_mem_addr [OUTSTANDINGREADS];
    reg [4:0] rd_exp_addr [OUTSTANDINGREADS];
    reg [`COMMIT_ID_WIDTH-1:0] rd_exp_cid [OUTSTANDINGREADS];
    reg [31:0] rd_issue_cycle [OUTSTANDINGREADS];
    integer rd_issue_count;
    integer rd_resp_count;
    reg [OUTSTANDINGREADS-1:0] rd_seen_mask;
    integer m_ar_handshake_cnt;
    integer m_aw_handshake_cnt;
    integer m_w_handshake_cnt;
    integer m_b_handshake_cnt;
    integer test_stage;
    logic [31:0] rand_state;
    reg [31:0] exp_mem [TestRamWords];

    always #5 clk = ~clk;

    always @(posedge clk) begin
        cycle_cnt <= cycle_cnt + 1;
        if (rst_n && cycle_cnt > 2000000) begin
            $fatal(1, "TB timeout");
        end
    end

    exu_lsu lsu_master (
        .clk(clk),
        .rst_n(rst_n),
        .req_mem_i(lsu_bus.req_mem_i),
        .mem_op_lb_i(lsu_bus.mem_op_lb_i),
        .mem_op_lh_i(lsu_bus.mem_op_lh_i),
        .mem_op_lw_i(lsu_bus.mem_op_lw_i),
        .mem_op_lbu_i(lsu_bus.mem_op_lbu_i),
        .mem_op_lhu_i(lsu_bus.mem_op_lhu_i),
        .mem_op_load_i(lsu_bus.mem_op_load_i),
        .mem_op_store_i(lsu_bus.mem_op_store_i),
        .rd_addr_i(lsu_bus.rd_addr_i),
        .mem_addr_i(lsu_bus.mem_addr_i),
        .mem_wdata_i(lsu_bus.mem_wdata_i),
        .mem_wmask_i(lsu_bus.mem_wmask_i),
        .commit_id_i(lsu_bus.commit_id_i),
        .int_assert_i(lsu_bus.int_assert_i),
        .mem_stall_o(lsu_bus.mem_stall_o),
        .mem_busy_o(lsu_bus.mem_busy_o),
        .reg_wdata_o(lsu_bus.reg_wdata_o),
        .reg_we_o(lsu_bus.reg_we_o),
        .reg_waddr_o(lsu_bus.reg_waddr_o),
        .commit_id_o(lsu_bus.commit_id_o),
        .M_AXI_AWADDR(s_axi.AWADDR),
        .M_AXI_AWPROT(s_axi.AWPROT),
        .M_AXI_AWVALID(s_axi.AWVALID),
        .M_AXI_AWREADY(s_axi.AWREADY),
        .M_AXI_WDATA(s_axi.WDATA),
        .M_AXI_WSTRB(s_axi.WSTRB),
        .M_AXI_WVALID(s_axi.WVALID),
        .M_AXI_WREADY(s_axi.WREADY),
        .M_AXI_BRESP(s_axi.BRESP),
        .M_AXI_BVALID(s_axi.BVALID),
        .M_AXI_BREADY(s_axi.BREADY),
        .M_AXI_ARADDR(s_axi.ARADDR),
        .M_AXI_ARPROT(s_axi.ARPROT),
        .M_AXI_ARVALID(s_axi.ARVALID),
        .M_AXI_ARREADY(s_axi.ARREADY),
        .M_AXI_RDATA(s_axi.RDATA),
        .M_AXI_RRESP(s_axi.RRESP),
        .M_AXI_RVALID(s_axi.RVALID),
        .M_AXI_RREADY(s_axi.RREADY)
    );

    axi_lite_wb_cache_4way #(
        .C_S_AXI_DATA_WIDTH(DATAW),
        .C_S_AXI_ADDR_WIDTH(ADDRW),
        .CACHE_WAYS(4),
        .CACHE_BYTES(CACHE_BYTES),
        .AR_FIFO_DEPTH(4),
        .AW_FIFO_DEPTH(4),
        .W_FIFO_DEPTH(4),
        .R_FIFO_DEPTH(4),
        .B_FIFO_DEPTH(4)
    ) dut (
        .S_AXI_ACLK(clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR(s_axi.AWADDR),
        .S_AXI_AWPROT(s_axi.AWPROT),
        .S_AXI_AWVALID(s_axi.AWVALID),
        .S_AXI_AWREADY(s_axi.AWREADY),
        .S_AXI_WDATA(s_axi.WDATA),
        .S_AXI_WSTRB(s_axi.WSTRB),
        .S_AXI_WVALID(s_axi.WVALID),
        .S_AXI_WREADY(s_axi.WREADY),
        .S_AXI_BRESP(s_axi.BRESP),
        .S_AXI_BVALID(s_axi.BVALID),
        .S_AXI_BREADY(s_axi.BREADY),
        .S_AXI_ARADDR(s_axi.ARADDR),
        .S_AXI_ARPROT(s_axi.ARPROT),
        .S_AXI_ARVALID(s_axi.ARVALID),
        .S_AXI_ARREADY(s_axi.ARREADY),
        .S_AXI_RDATA(s_axi.RDATA),
        .S_AXI_RRESP(s_axi.RRESP),
        .S_AXI_RVALID(s_axi.RVALID),
        .S_AXI_RREADY(s_axi.RREADY),
        .M_AXI_AWADDR(m_axi.AWADDR),
        .M_AXI_AWPROT(m_axi.AWPROT),
        .M_AXI_AWVALID(m_axi.AWVALID),
        .M_AXI_AWREADY(m_axi.AWREADY),
        .M_AXI_WDATA(m_axi.WDATA),
        .M_AXI_WSTRB(m_axi.WSTRB),
        .M_AXI_WVALID(m_axi.WVALID),
        .M_AXI_WREADY(m_axi.WREADY),
        .M_AXI_BRESP(m_axi.BRESP),
        .M_AXI_BVALID(m_axi.BVALID),
        .M_AXI_BREADY(m_axi.BREADY),
        .M_AXI_ARADDR(m_axi.ARADDR),
        .M_AXI_ARPROT(m_axi.ARPROT),
        .M_AXI_ARVALID(m_axi.ARVALID),
        .M_AXI_ARREADY(m_axi.ARREADY),
        .M_AXI_RDATA(m_axi.RDATA),
        .M_AXI_RRESP(m_axi.RRESP),
        .M_AXI_RVALID(m_axi.RVALID),
        .M_AXI_RREADY(m_axi.RREADY)
    );

    axi_lite_sram #(
        .C_S_AXI_DATA_WIDTH(DATAW),
        .C_S_AXI_ADDR_WIDTH(ADDRW),
        .DEPTH_WORDS(TestRamWords)
    ) ram (
        .S_AXI_ACLK(clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR(m_axi.AWADDR),
        .S_AXI_AWPROT(m_axi.AWPROT),
        .S_AXI_AWVALID(m_axi.AWVALID),
        .S_AXI_AWREADY(m_axi.AWREADY),
        .S_AXI_WDATA(m_axi.WDATA),
        .S_AXI_WSTRB(m_axi.WSTRB),
        .S_AXI_WVALID(m_axi.WVALID),
        .S_AXI_WREADY(m_axi.WREADY),
        .S_AXI_BRESP(m_axi.BRESP),
        .S_AXI_BVALID(m_axi.BVALID),
        .S_AXI_BREADY(m_axi.BREADY),
        .S_AXI_ARADDR(m_axi.ARADDR),
        .S_AXI_ARPROT(m_axi.ARPROT),
        .S_AXI_ARVALID(m_axi.ARVALID),
        .S_AXI_ARREADY(m_axi.ARREADY),
        .S_AXI_RDATA(m_axi.RDATA),
        .S_AXI_RRESP(m_axi.RRESP),
        .S_AXI_RVALID(m_axi.RVALID),
        .S_AXI_RREADY(m_axi.RREADY)
    );

    task automatic clear_req;
        begin
            lsu_bus.clear_req();
        end
    endtask

    task automatic wait_store_done;
        integer timeout;
        begin
            timeout = 0;
            while ((s_axi.BVALID !== 1'b1) && timeout < 2000) begin
                @(posedge clk);
                timeout = timeout + 1;
            end
            if (s_axi.BVALID !== 1'b1) begin
                $fatal(1, "store response timeout");
            end
            @(posedge clk);
        end
    endtask

    task automatic wait_load_done;
        integer timeout;
        begin
            timeout = 0;
            while ((lsu_bus.reg_we_o !== 1'b1) && timeout < 2000) begin
                @(posedge clk);
                timeout = timeout + 1;
            end
            if (lsu_bus.reg_we_o !== 1'b1) begin
                $fatal(1, "load response timeout");
            end
        end
    endtask

    function automatic int mem_idx;
        input [31:0] addr;
        begin
            mem_idx = int'((addr - CacheBaseAddr) >> 2);
        end
    endfunction

    function automatic [31:0] init_word_data;
        input int idx;
        begin
            init_word_data = 32'h1000_0000 + 32'(idx);
        end
    endfunction

    function automatic [31:0] make_addr;
        input int word_idx;
        begin
            make_addr = CacheBaseAddr + (32'(word_idx) << 2);
        end
    endfunction
    task automatic init_backing_memory;
        integer i;
        begin
            for (i = 0; i < TestRamWords; i = i + 1) begin
                exp_mem[i] = init_word_data(i);
                ram.mem[i] = exp_mem[i];
            end
        end
    endtask

    task automatic wait_for_downstream_idle;
        integer quiet_cycles;
        integer timeout;
        begin
            quiet_cycles = 0;
            timeout = 0;
            while ((quiet_cycles < 4) && (timeout < 4000)) begin
                @(posedge clk);
                timeout = timeout + 1;
                if (!m_axi.ARVALID && !m_axi.AWVALID && !m_axi.WVALID &&
                    !m_axi.BVALID && !m_axi.RVALID) begin
                    quiet_cycles = quiet_cycles + 1;
                end else begin
                    quiet_cycles = 0;
                end
            end
            if (quiet_cycles < 4) begin
                $fatal(1, "downstream did not become idle");
            end
        end
    endtask

    task automatic update_expected_store;
        input [31:0] addr;
        input [31:0] data;
        input [3:0] wmask;
        integer idx;
        reg [31:0] merged;
        begin
            idx = mem_idx(addr);
            merged = exp_mem[idx];
            if (wmask[0]) merged[7:0] = data[7:0];
            if (wmask[1]) merged[15:8] = data[15:8];
            if (wmask[2]) merged[23:16] = data[23:16];
            if (wmask[3]) merged[31:24] = data[31:24];
            exp_mem[idx] = merged;
            ram.mem[idx] = merged;
        end
    endtask

    task automatic expect_load_hit;
        input [31:0] addr;
        input [4:0] rd;
        input [`COMMIT_ID_WIDTH-1:0] cid;
        input [31:0] exp_data;
        integer ar_before;
        begin
            ar_before = m_ar_handshake_cnt;
            issue_load(addr, rd, cid, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0);
            expect_read(exp_data, rd, cid, "cache hit");
            if (m_ar_handshake_cnt !== ar_before) begin
                $fatal(1, "cache hit unexpectedly reached downstream: addr=%h before=%0d after=%0d",
                       addr, ar_before, m_ar_handshake_cnt);
            end
        end
    endtask

    task automatic expect_load_refill;
        input [31:0] addr;
        input [4:0] rd;
        input [`COMMIT_ID_WIDTH-1:0] cid;
        input [31:0] exp_data;
        input string tag;
        integer ar_before;
        begin
            ar_before = m_ar_handshake_cnt;
            issue_load(addr, rd, cid, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0);
            expect_read(exp_data, rd, cid, tag);
            wait_for_downstream_idle();
            if ((m_ar_handshake_cnt - ar_before) !== CacheWordsPerLine) begin
                  $fatal(1,
                      "refill traffic mismatch for %0s: addr=%h before=%0d after=%0d exp=%0d",
                      tag,
                      addr,
                      ar_before,
                      m_ar_handshake_cnt,
                      CacheWordsPerLine);
            end
        end
    endtask

    task automatic expect_store_writethrough;
        input [31:0] addr;
        input [31:0] data;
        input [3:0] wmask;
        input [`COMMIT_ID_WIDTH-1:0] cid;
        input string tag;
        integer aw_before;
        integer w_before;
        integer b_before;
        begin
            aw_before = m_aw_handshake_cnt;
            w_before = m_w_handshake_cnt;
            b_before = m_b_handshake_cnt;
            issue_store(addr, data, wmask, cid);
            wait_for_downstream_idle();
            update_expected_store(addr, data, wmask);
            if ((m_aw_handshake_cnt - aw_before) !== 1 ||
                (m_w_handshake_cnt - w_before) !== 1 ||
                (m_b_handshake_cnt - b_before) !== 1) begin
                  $fatal(1,
                      "writethrough traffic mismatch (%0s): addr=%h aw=%0d w=%0d b=%0d",
                      tag,
                      addr,
                      m_aw_handshake_cnt - aw_before,
                      m_w_handshake_cnt - w_before,
                      m_b_handshake_cnt - b_before);
            end
        end
    endtask

        task automatic next_rand;
            output logic [31:0] value;
            logic [31:0] x;
            begin
                x = rand_state;
                x ^= (x << 13);
                x ^= (x >> 17);
                x ^= (x << 5);
                if (x == 32'h0000_0000) begin
                    x = 32'h1;
                end
                rand_state = x;
                value = x;
            end
        endtask

        task automatic log_case_start;
            input string case_name;
            begin
                $display("[CASE] %0s START", case_name);
            end
        endtask

        task automatic log_case_pass;
            input string case_name;
            begin
                $display("[CASE] %0s PASS", case_name);
            end
        endtask

        task automatic check_word_read;
            input [31:0] addr;
            input [4:0] rd;
            input [`COMMIT_ID_WIDTH-1:0] cid;
            input string tag;
            begin
                issue_load(addr, rd, cid, 1'b0, 1'b0, 1'b1, 1'b0, 1'b0);
                expect_read(exp_mem[mem_idx(addr)], rd, cid, tag);
            end
        endtask

`include "cases/case_read_contiguous.svh"
`include "cases/case_read_jump_addresses.svh"
`include "cases/case_read_replacement_pressure.svh"
`include "cases/case_write_smoke.svh"
`include "cases/case_random_read_write_regression.svh"
`include "cases/case_random_outstanding_reads.svh"

    task automatic issue_store;
        input [31:0] addr;
        input [31:0] data;
        input [3:0] wmask;
        input [`COMMIT_ID_WIDTH-1:0] cid;
        begin
            @(negedge clk);
            clear_req();
            lsu_bus.req_mem_i = 1'b1;
            lsu_bus.mem_op_store_i = 1'b1;
            lsu_bus.mem_addr_i = addr;
            lsu_bus.mem_wdata_i = data;
            lsu_bus.mem_wmask_i = wmask;
            lsu_bus.commit_id_i = cid;

            @(posedge clk);
            @(negedge clk);
            clear_req();
            wait_store_done();
        end
    endtask

    task automatic issue_load;
        input [31:0] addr;
        input [4:0] rd;
        input [`COMMIT_ID_WIDTH-1:0] cid;
        input lb;
        input lh;
        input lw;
        input lbu;
        input lhu;
        begin
            @(negedge clk);
            clear_req();
            lsu_bus.req_mem_i = 1'b1;
            lsu_bus.mem_op_load_i = 1'b1;
            lsu_bus.mem_op_lb_i = lb;
            lsu_bus.mem_op_lh_i = lh;
            lsu_bus.mem_op_lw_i = lw;
            lsu_bus.mem_op_lbu_i = lbu;
            lsu_bus.mem_op_lhu_i = lhu;
            lsu_bus.rd_addr_i = rd;
            lsu_bus.mem_addr_i = addr;
            lsu_bus.commit_id_i = cid;

            @(posedge clk);
            @(negedge clk);
            clear_req();
        end
    endtask

    task automatic expect_read;
        input [31:0] exp_data;
        input [4:0] exp_rd;
        input [`COMMIT_ID_WIDTH-1:0] exp_cid;
        input string tag;
        begin
            wait_load_done();

            if (lsu_bus.reg_wdata_o !== exp_data) begin
                  $fatal(1, "read data mismatch (%0s): got=%h exp=%h",
                      tag, lsu_bus.reg_wdata_o, exp_data);
            end

            if (lsu_bus.reg_waddr_o !== exp_rd) begin
                  $fatal(1, "read rd mismatch (%0s): got=%0d exp=%0d",
                      tag, lsu_bus.reg_waddr_o, exp_rd);
            end

            if (lsu_bus.commit_id_o !== exp_cid) begin
                  $fatal(1, "read commit mismatch (%0s): got=%0d exp=%0d",
                      tag, lsu_bus.commit_id_o, exp_cid);
            end

            @(posedge clk);
        end
    endtask

    always @(posedge clk) begin
        if (rst_n && rd_issue_count > 0 && lsu_bus.reg_we_o === 1'b1) begin
            integer idx;
            integer match_idx;
            integer seen_match_idx;
            integer latency;

            match_idx = -1;
            seen_match_idx = -1;
            for (idx = 0; idx < rd_issue_count; idx = idx + 1) begin
                if (lsu_bus.reg_waddr_o === rd_exp_addr[idx] &&
                    lsu_bus.commit_id_o === rd_exp_cid[idx]) begin
                    if (!rd_seen_mask[idx] && match_idx < 0) begin
                        match_idx = idx;
                    end
                    if (seen_match_idx < 0) begin
                        seen_match_idx = idx;
                    end
                end
            end

            if (match_idx < 0) begin
                if (seen_match_idx >= 0) begin
                      $fatal(1, "duplicate read response: rd=%0d cid=%0d data=%h idx=%0d",
                          lsu_bus.reg_waddr_o,
                          lsu_bus.commit_id_o,
                          lsu_bus.reg_wdata_o,
                          seen_match_idx);
                end

                $fatal(1, "unexpected read response: rd=%0d cid=%0d data=%h",
                       lsu_bus.reg_waddr_o, lsu_bus.commit_id_o, lsu_bus.reg_wdata_o);
            end

            if (lsu_bus.reg_wdata_o !== rd_exp_data[match_idx]) begin
                $fatal(1, "read data mismatch (outstanding #%0d): got=%h exp=%h",
                       match_idx, lsu_bus.reg_wdata_o, rd_exp_data[match_idx]);
            end

            if (lsu_bus.reg_waddr_o !== rd_exp_addr[match_idx]) begin
                $fatal(1, "read rd mismatch (outstanding #%0d): got=%0d exp=%0d",
                       match_idx, lsu_bus.reg_waddr_o, rd_exp_addr[match_idx]);
            end

            if (lsu_bus.commit_id_o !== rd_exp_cid[match_idx]) begin
                $fatal(1, "read commit mismatch (outstanding #%0d): got=%0d exp=%0d",
                       match_idx, lsu_bus.commit_id_o, rd_exp_cid[match_idx]);
            end

            latency = cycle_cnt - rd_issue_cycle[match_idx];
            $display("[TB] read #%0d addr=0x%08h cid=%0d",
                     match_idx,
                     rd_exp_mem_addr[match_idx],
                     rd_exp_cid[match_idx]);
            $display("[TB] issue=%0d resp=%0d latency=%0d cycles data=0x%08h",
                     rd_issue_cycle[match_idx],
                     cycle_cnt,
                     latency,
                     lsu_bus.reg_wdata_o);

            rd_seen_mask[match_idx] <= 1'b1;
            rd_resp_count <= rd_resp_count + 1;
        end
    end

    always @(posedge clk) begin
        if (rst_n) begin
            if (m_axi.ARVALID && m_axi.ARREADY) begin
                m_ar_handshake_cnt <= m_ar_handshake_cnt + 1;
            end
            if (m_axi.AWVALID && m_axi.AWREADY) begin
                m_aw_handshake_cnt <= m_aw_handshake_cnt + 1;
            end
            if (m_axi.WVALID && m_axi.WREADY) begin
                m_w_handshake_cnt <= m_w_handshake_cnt + 1;
            end
            if (m_axi.BVALID && m_axi.BREADY) begin
                m_b_handshake_cnt <= m_b_handshake_cnt + 1;
            end
        end
    end

    initial begin
        $dumpfile("wave_exu_lsu_cache.vcd");
        $dumpvars(0, tb_exu_lsu_cache);

        clk = 1'b0;
        rst_n = 1'b0;
        cycle_cnt = 0;
        lsu_bus.int_assert_i = 1'b0;
        rd_issue_count = 0;
        rd_resp_count = 0;
        m_ar_handshake_cnt = 0;
        m_aw_handshake_cnt = 0;
        m_w_handshake_cnt = 0;
        m_b_handshake_cnt = 0;
        test_stage = 0;
        rand_state = 32'h1;
        clear_req();

        repeat (6) @(posedge clk);
        init_backing_memory();
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

    `ifdef SINGLE_OUTSTANDING_ONLY
        test_stage = 60;
        case_random_outstanding_reads();

        $display("[TB] single outstanding read test passed.");
        repeat (4) @(posedge clk);
        $finish;
    `else

        test_stage = 10;
        case_read_contiguous();

        test_stage = 20;
        case_read_jump_addresses();

        test_stage = 30;
        case_read_replacement_pressure();

        test_stage = 40;
        case_write_smoke();

        test_stage = 50;
        case_random_read_write_regression();

        test_stage = 60;
        case_random_outstanding_reads();

        $display("[TB] exu_lsu -> cache -> ram integration test passed.");
        repeat (4) @(posedge clk);
        $finish;
`endif
    end

endmodule
