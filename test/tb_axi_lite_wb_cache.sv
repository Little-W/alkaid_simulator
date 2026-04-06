`timescale 1ns/1ps

module tb_axi_lite_wb_cache;
    localparam int DATAW = 32;
    localparam int ADDRW = 32;
    localparam int STRBW = DATAW / 8;
    localparam int STRESSWORDS = 128;
    localparam logic [ADDRW-1:0] CacheableBase = 32'h8000_0000;

    reg                  clk;
    reg                  rst_n;

    // Slave side (drive from TB)
    reg  [ADDRW-1:0]    s_awaddr;
    reg  [2:0]           s_awprot;
    reg                  s_awvalid;
    wire                 s_awready;
    reg  [DATAW-1:0]    s_wdata;
    reg  [STRBW-1:0]    s_wstrb;
    reg                  s_wvalid;
    wire                 s_wready;
    wire [1:0]           s_bresp;
    wire                 s_bvalid;
    reg                  s_bready;
    reg  [ADDRW-1:0]    s_araddr;
    reg  [2:0]           s_arprot;
    reg                  s_arvalid;
    wire                 s_arready;
    wire [DATAW-1:0]    s_rdata;
    wire [1:0]           s_rresp;
    wire                 s_rvalid;
    reg                  s_rready;

    // Master side (connected directly to AXI-Lite SRAM)
    wire [ADDRW-1:0]    m_awaddr;
    wire [2:0]           m_awprot;
    wire                 m_awvalid;
    wire                 m_awready;
    wire [DATAW-1:0]    m_wdata;
    wire [STRBW-1:0]    m_wstrb;
    wire                 m_wvalid;
    wire                 m_wready;
    wire [1:0]           m_bresp;
    wire                 m_bvalid;
    wire                 m_bready;
    wire [ADDRW-1:0]    m_araddr;
    wire [2:0]           m_arprot;
    wire                 m_arvalid;
    wire                 m_arready;
    wire [DATAW-1:0]    m_rdata;
    wire [1:0]           m_rresp;
    wire                 m_rvalid;
    wire                 m_rready;

    reg [63:0] cycle_cnt;
    integer test_stage;
    reg [DATAW-1:0] exp_mem [STRESSWORDS];
    integer m_ar_handshake_cnt;
    integer m_aw_handshake_cnt;
    integer m_w_handshake_cnt;
    integer m_b_handshake_cnt;

    axi_lite_if #(
        .ADDR_W(ADDRW),
        .DATA_W(DATAW)
    ) host_if (
        .clk(clk)
    );

    axi_lite_wb_cache_4way #(
        .C_S_AXI_DATA_WIDTH(DATAW),
        .C_S_AXI_ADDR_WIDTH(ADDRW),
        .CACHE_WAYS(4),
        .CACHE_BYTES(4096),
            .UNCACHE_ENABLE(1'b1),
            .UNCACHE_BASE_ADDR(32'h0000_1000),
            .UNCACHE_END_OFFSET(32'h0000_0fff),
        .AR_FIFO_DEPTH(4),
        .AW_FIFO_DEPTH(4),
        .W_FIFO_DEPTH(4),
        .R_FIFO_DEPTH(4),
        .B_FIFO_DEPTH(4)
    ) dut (
        .S_AXI_ACLK(clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR(s_awaddr),
        .S_AXI_AWPROT(s_awprot),
        .S_AXI_AWVALID(s_awvalid),
        .S_AXI_AWREADY(s_awready),
        .S_AXI_WDATA(s_wdata),
        .S_AXI_WSTRB(s_wstrb),
        .S_AXI_WVALID(s_wvalid),
        .S_AXI_WREADY(s_wready),
        .S_AXI_BRESP(s_bresp),
        .S_AXI_BVALID(s_bvalid),
        .S_AXI_BREADY(s_bready),
        .S_AXI_ARADDR(s_araddr),
        .S_AXI_ARPROT(s_arprot),
        .S_AXI_ARVALID(s_arvalid),
        .S_AXI_ARREADY(s_arready),
        .S_AXI_RDATA(s_rdata),
        .S_AXI_RRESP(s_rresp),
        .S_AXI_RVALID(s_rvalid),
        .S_AXI_RREADY(s_rready),
        .M_AXI_AWADDR(m_awaddr),
        .M_AXI_AWPROT(m_awprot),
        .M_AXI_AWVALID(m_awvalid),
        .M_AXI_AWREADY(m_awready),
        .M_AXI_WDATA(m_wdata),
        .M_AXI_WSTRB(m_wstrb),
        .M_AXI_WVALID(m_wvalid),
        .M_AXI_WREADY(m_wready),
        .M_AXI_BRESP(m_bresp),
        .M_AXI_BVALID(m_bvalid),
        .M_AXI_BREADY(m_bready),
        .M_AXI_ARADDR(m_araddr),
        .M_AXI_ARPROT(m_arprot),
        .M_AXI_ARVALID(m_arvalid),
        .M_AXI_ARREADY(m_arready),
        .M_AXI_RDATA(m_rdata),
        .M_AXI_RRESP(m_rresp),
        .M_AXI_RVALID(m_rvalid),
        .M_AXI_RREADY(m_rready)
    );

    // Cache downstream directly connected to gnrl_ram_pseudo_dual_axi
    gnrl_ram_pseudo_dual_axi #(
        .ADDR_WIDTH(16),
        .DATA_WIDTH(DATAW),
        .INIT_MEM(0),
        .INIT_FILE("prog.mem"),
        .C_S_AXI_DATA_WIDTH(DATAW),
        .C_S_AXI_ADDR_WIDTH(ADDRW)
    ) u_axi_sram (
        .S_AXI_ACLK(clk),
        .S_AXI_ARESETN(rst_n),
        .S_AXI_AWADDR(m_awaddr),
        .S_AXI_AWPROT(m_awprot),
        .S_AXI_AWVALID(m_awvalid),
        .S_AXI_AWREADY(m_awready),
        .S_AXI_WDATA(m_wdata),
        .S_AXI_WSTRB(m_wstrb),
        .S_AXI_WVALID(m_wvalid),
        .S_AXI_WREADY(m_wready),
        .S_AXI_BRESP(m_bresp),
        .S_AXI_BVALID(m_bvalid),
        .S_AXI_BREADY(m_bready),
        .S_AXI_ARADDR(m_araddr),
        .S_AXI_ARPROT(m_arprot),
        .S_AXI_ARVALID(m_arvalid),
        .S_AXI_ARREADY(m_arready),
        .S_AXI_RDATA(m_rdata),
        .S_AXI_RRESP(m_rresp),
        .S_AXI_RVALID(m_rvalid),
        .S_AXI_RREADY(m_rready)
    );

    always_comb begin
        // TB host interface -> DUT slave pins
        s_awaddr  = host_if.AWADDR;
        s_awprot  = host_if.AWPROT;
        s_awvalid = host_if.AWVALID;
        s_wdata   = host_if.WDATA;
        s_wstrb   = host_if.WSTRB;
        s_wvalid  = host_if.WVALID;
        s_bready  = host_if.BREADY;
        s_araddr  = host_if.ARADDR;
        s_arprot  = host_if.ARPROT;
        s_arvalid = host_if.ARVALID;
        s_rready  = host_if.RREADY;

        // DUT slave pins -> TB host interface samples
        host_if.AWREADY = s_awready;
        host_if.WREADY  = s_wready;
        host_if.BRESP   = s_bresp;
        host_if.BVALID  = s_bvalid;
        host_if.ARREADY = s_arready;
        host_if.RDATA   = s_rdata;
        host_if.RRESP   = s_rresp;
        host_if.RVALID  = s_rvalid;
    end

    always #5 clk = ~clk;

    always @(posedge clk) begin
        cycle_cnt <= cycle_cnt + 1;
        if (rst_n) begin
            if (m_arvalid && m_arready) begin
                m_ar_handshake_cnt <= m_ar_handshake_cnt + 1;
            end
            if (m_awvalid && m_awready) begin
                m_aw_handshake_cnt <= m_aw_handshake_cnt + 1;
            end
            if (m_wvalid && m_wready) begin
                m_w_handshake_cnt <= m_w_handshake_cnt + 1;
            end
            if (m_bvalid && m_bready) begin
                m_b_handshake_cnt <= m_b_handshake_cnt + 1;
            end
        end
        if (rst_n && cycle_cnt > 50000) begin
            $fatal(1, "TB timeout at stage %0d", test_stage);
        end
    end

    initial begin
        m_ar_handshake_cnt = 0;
        m_aw_handshake_cnt = 0;
        m_w_handshake_cnt = 0;
        m_b_handshake_cnt = 0;
    end

    function automatic int word_idx;
        input [ADDRW-1:0] addr;
        begin
            word_idx = int'(addr >> 2) % STRESSWORDS;
        end
    endfunction

    task automatic axi_write_issue;
        input [ADDRW-1:0] addr;
        input [DATAW-1:0] data;
        input [STRBW-1:0] strb;
        reg aw_done;
        reg w_done;
        integer timeout;
        begin
            @(negedge clk);
            host_if.AWADDR  = addr;
            host_if.AWPROT  = 3'b000;
            host_if.AWVALID = 1'b1;
            host_if.WDATA   = data;
            host_if.WSTRB   = strb;
            host_if.WVALID  = 1'b1;

            aw_done = 1'b0;
            w_done  = 1'b0;
            timeout = 0;

            while ((!aw_done || !w_done) && timeout < 5000) begin
                @(posedge clk);

                if (!aw_done && (host_if.AWVALID === 1'b1) &&
                    (host_if.AWREADY === 1'b1)) begin
                    aw_done   = 1'b1;
                end

                if (!w_done && (host_if.WVALID === 1'b1) &&
                    (host_if.WREADY === 1'b1)) begin
                    w_done   = 1'b1;
                end

                @(negedge clk);
                if (aw_done) host_if.AWVALID = 1'b0;
                if (w_done) host_if.WVALID = 1'b0;

                timeout = timeout + 1;
            end

            if (!aw_done || !w_done) begin
                $fatal(1, "AXI write address/data handshake timeout");
            end
        end
    endtask

    task automatic axi_write_collect;
        output [1:0] resp;
        integer timeout;
        begin
            @(negedge clk);
            host_if.BREADY = 1'b1;
            timeout = 0;
            while ((host_if.BVALID !== 1'b1) && timeout < 200) begin
                @(posedge clk);
                timeout = timeout + 1;
            end

            if (host_if.BVALID !== 1'b1) begin
                $fatal(1, "AXI write response timeout");
            end

            resp = host_if.BRESP;
            @(negedge clk);
            host_if.BREADY = 1'b0;
        end
    endtask

    task automatic axi_read_issue;
        input [ADDRW-1:0] addr;
        reg hs_done;
        integer timeout;
        begin
            @(negedge clk);
            host_if.ARADDR  = addr;
            host_if.ARPROT  = 3'b000;
            host_if.ARVALID = 1'b1;

            hs_done = 1'b0;
            timeout = 0;
            while (!hs_done && timeout < 200) begin
                @(posedge clk);
                if ((host_if.ARVALID === 1'b1) && (host_if.ARREADY === 1'b1)) begin
                    hs_done = 1'b1;
                end

                if (hs_done) begin
                    @(negedge clk);
                    host_if.ARVALID = 1'b0;
                end

                timeout = timeout + 1;
            end

            if (!hs_done) begin
                $fatal(1, "AXI read address handshake timeout");
            end
        end
    endtask

    task automatic axi_read_collect;
        output [DATAW-1:0] data;
        output [1:0] resp;
        integer timeout;
        begin
            @(negedge clk);
            host_if.RREADY = 1'b1;
            timeout = 0;
            while ((host_if.RVALID !== 1'b1) && timeout < 200) begin
                @(posedge clk);
                timeout = timeout + 1;
            end

            if (host_if.RVALID !== 1'b1) begin
                $fatal(1, "AXI read response timeout");
            end

            data = host_if.RDATA;
            resp = host_if.RRESP;
            @(negedge clk);
            host_if.RREADY = 1'b0;
        end
    endtask

    task automatic axi_write;
        input [ADDRW-1:0] addr;
        input [DATAW-1:0] data;
        input [STRBW-1:0] strb;
        reg [1:0] resp;
        begin
            axi_write_issue(addr, data, strb);
            axi_write_collect(resp);
            if (resp != 2'b00) begin
                $fatal(1, "AXI write response error: %0h", resp);
            end
        end
    endtask

    task automatic axi_read;
        input  [ADDRW-1:0] addr;
        output [DATAW-1:0] data;
        output integer latency;
        reg [63:0] start_cycle;
        integer timeout;
        reg hs_done;
        begin
            @(negedge clk);
            host_if.ARADDR  = addr;
            host_if.ARPROT  = 3'b000;
            host_if.ARVALID = 1'b1;
            host_if.RREADY  = 1'b1;

            hs_done = 1'b0;
            timeout = 0;
            while (!hs_done && timeout < 200) begin
                @(posedge clk);
                if ((host_if.ARVALID === 1'b1) && (host_if.ARREADY === 1'b1)) begin
                    hs_done = 1'b1;
                end
                timeout = timeout + 1;
            end

            if (!hs_done) begin
                $fatal(1, "AXI read address handshake timeout");
            end

            start_cycle = cycle_cnt;
            @(negedge clk);
            host_if.ARVALID = 1'b0;
            timeout = 0;
            while ((host_if.RVALID !== 1'b1) && timeout < 200) begin
                @(posedge clk);
                timeout = timeout + 1;
            end

            if (host_if.RVALID !== 1'b1) begin
                $fatal(1, "AXI read response timeout");
            end

            data = host_if.RDATA;
            latency = integer'(cycle_cnt - start_cycle);
            if (host_if.RRESP != 2'b00) begin
                $fatal(1, "AXI read response error: %0h", host_if.RRESP);
            end
            @(negedge clk);
            host_if.RREADY = 1'b0;
        end
    endtask

    task automatic axi_read_expect_hit_1cycle;
        input [ADDRW-1:0] addr;
        input [DATAW-1:0] exp_data;
        reg hs_done;
        integer timeout;
        begin
            if (host_if.RVALID === 1'b1) begin
                $fatal(1, "Pending R response exists before strict hit check");
            end

            @(negedge clk);
            host_if.ARADDR  = addr;
            host_if.ARPROT  = 3'b000;
            host_if.ARVALID = 1'b1;
            host_if.RREADY  = 1'b1;

            hs_done = 1'b0;
            timeout = 0;
            while (!hs_done && timeout < 200) begin
                @(posedge clk);
                if ((host_if.ARVALID === 1'b1) && (host_if.ARREADY === 1'b1)) begin
                    hs_done = 1'b1;
                end
                timeout = timeout + 1;
            end

            if (!hs_done) begin
                $fatal(1, "Strict hit check AR handshake timeout");
            end

            @(negedge clk);
            host_if.ARVALID = 1'b0;

            // Strict requirement: response must return in the next cycle after AR handshake.
            @(posedge clk);
            if (host_if.RVALID !== 1'b1) begin
                  $fatal(1,
                      "Read-hit latency violation: response is not next-cycle after AR handshake");
            end
            if (host_if.RRESP != 2'b00) begin
                $fatal(1, "Read-hit response error during strict check: %0h", host_if.RRESP);
            end
            if (host_if.RDATA != exp_data) begin
                $fatal(1, "Read-hit data mismatch during strict check: got=%h exp=%h",
                       host_if.RDATA, exp_data);
            end

            @(negedge clk);
            host_if.RREADY = 1'b0;
        end
    endtask

    initial begin
        $dumpfile("wave.vcd");
        $dumpvars(0, tb_axi_lite_wb_cache);

        clk = 1'b0;
        rst_n = 1'b0;
        cycle_cnt = 0;

        host_if.AWADDR = '0;
        host_if.AWPROT = '0;
        host_if.AWVALID = 1'b0;
        host_if.WDATA = '0;
        host_if.WSTRB = '0;
        host_if.WVALID = 1'b0;
        host_if.BREADY = 1'b0;
        host_if.ARADDR = '0;
        host_if.ARPROT = '0;
        host_if.ARVALID = 1'b0;
        host_if.RREADY = 1'b0;

        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        begin : test_seq
            reg [ADDRW-1:0] addr;
            reg [31:0] rd_data;
            reg [31:0] wr_data;
            reg [31:0] exp_read_win [4];
            reg [1:0] resp;
            integer lat;
            integer i;
            integer j;
            integer base;
            integer mixed_win;

            for (i = 0; i < STRESSWORDS; i = i + 1) begin
                exp_mem[i] = '0;
            end

            // 1) 首次读 miss
            test_stage = 20;
            axi_read(CacheableBase, rd_data, lat);
            if (rd_data != 32'h0000_0000) begin
                $fatal(1, "First read mismatch: got=%h exp=%h", rd_data, 32'h0000_0000);
            end
            $display("[TB] first read latency = %0d cycles", lat);

            // Critical-word-first: miss data should come back immediately, then the
            // remaining 32B block is fetched in the background before we expect hits.
            repeat (32) @(posedge clk);

            // 2) 二次读 hit，要求 1 周期
            test_stage = 21;
            axi_read_expect_hit_1cycle(CacheableBase, 32'h0000_0000);
            $display("[TB] read-hit strict next-cycle check passed.");

            // 2.1) 严格校验 hit：地址通道握手后下一周期必须返回
            test_stage = 22;
            repeat (8) begin
                axi_read_expect_hit_1cycle(CacheableBase, 32'h0000_0000);
            end
            $display("[TB] strict one-cycle hit check passed (x8).");

                // 2.2) 显式 uncached 区间应始终直通，下游访问计数每次都要增长
                test_stage = 24;
                begin
                    integer ar_before;
                    ar_before = m_ar_handshake_cnt;
                    axi_read(32'h0000_1000, rd_data, lat);
                    if (m_ar_handshake_cnt != ar_before + 1) begin
                          $fatal(1,
                              "Uncached read should reach downstream once, before=%0d after=%0d",
                              ar_before, m_ar_handshake_cnt);
                    end
                    ar_before = m_ar_handshake_cnt;
                    axi_read(32'h0000_1000, rd_data, lat);
                    if (m_ar_handshake_cnt != ar_before + 1) begin
                          $fatal(1,
                              "Uncached read should not be cached, before=%0d after=%0d",
                              ar_before, m_ar_handshake_cnt);
                    end
                end
                $display("[TB] uncached bypass check passed.");

            // 3) 先预热4个热点地址，后续outstanding写全打在热点上，避免miss主状态机瓶颈
            test_stage = 30;
            for (i = 0; i < 4; i = i + 1) begin
                addr = CacheableBase + ADDRW'(i * STRBW);
                wr_data = 32'h1100_0000 ^ 32'(i);
                axi_write(addr, wr_data, 4'hF);
                exp_mem[word_idx(addr)] = wr_data;
            end

            // 对热点集合再次做严格1周期hit检查
            test_stage = 23;
            for (i = 0; i < 4; i = i + 1) begin
                addr = CacheableBase + ADDRW'(i * STRBW);
                axi_read_expect_hit_1cycle(addr, exp_mem[word_idx(addr)]);
            end
            $display("[TB] strict one-cycle hit check passed (hot-set).");

            // 4) 大规模连续 outstanding 写测试：按窗口发4笔，再收4笔响应（共128写）
            for (base = 0; base < 128; base = base + 4) begin
                for (j = 0; j < 4; j = j + 1) begin
                    i = j % 4;
                    addr = CacheableBase + ADDRW'(i * STRBW);
                    wr_data = 32'hA5A5_0000 ^ (32'((base + j) * 4 + i) * 32'h1F1F_0101);
                    axi_write_issue(addr, wr_data, 4'hF);
                    exp_mem[word_idx(addr)] = wr_data;
                end
                for (j = 0; j < 4; j = j + 1) begin
                    axi_write_collect(resp);
                    if (resp != 2'b00) begin
                           $fatal(1,
                               "Outstanding write response error at window %0d: %0h",
                               base, resp);
                    end
                end
            end
            $display("[TB] outstanding write windows passed (128 writes).");

            // 5) 大规模连续 outstanding 读测试：按窗口发4笔，再收4笔数据（共128读）
            test_stage = 31;
            for (base = 0; base < 128; base = base + 4) begin
                for (j = 0; j < 4; j = j + 1) begin
                    i = j;
                    addr = CacheableBase + ADDRW'(i * STRBW);
                    exp_read_win[j] = exp_mem[word_idx(addr)];
                    axi_read_issue(addr);
                end
                for (j = 0; j < 4; j = j + 1) begin
                    axi_read_collect(rd_data, resp);
                    if (resp != 2'b00) begin
                        $fatal(1, "Outstanding read response error at window %0d: %0h", base, resp);
                    end
                    if (rd_data != exp_read_win[j]) begin
                           $fatal(1,
                               "Outstanding read mismatch w%0d s%0d got=%h exp=%h",
                               base, j, rd_data, exp_read_win[j]);
                    end
                end
            end
            $display("[TB] outstanding read windows passed (128 reads).");

            // 6) 连续混合场景：同一窗口先发2写+2读，再分别收B/R，覆盖读写并发 outstanding
            test_stage = 33;
            for (mixed_win = 0; mixed_win < 256; mixed_win = mixed_win + 1) begin
                for (j = 0; j < 2; j = j + 1) begin
                    i = j;
                    addr = CacheableBase + ADDRW'(i * STRBW);
                    wr_data = 32'h3C3C_0000 ^ (32'((mixed_win * 2) + j) * 32'h1020_3041);
                    axi_write_issue(addr, wr_data, 4'hF);
                    exp_mem[word_idx(addr)] = wr_data;
                end

                for (j = 0; j < 2; j = j + 1) begin
                    i = 2 + j;
                    addr = CacheableBase + ADDRW'(i * STRBW);
                    exp_read_win[j] = exp_mem[word_idx(addr)];
                    axi_read_issue(addr);
                end

                for (j = 0; j < 2; j = j + 1) begin
                    axi_write_collect(resp);
                    if (resp != 2'b00) begin
                           $fatal(1,
                               "Mixed outstanding write response error at window %0d: %0h",
                               mixed_win, resp);
                    end
                end

                for (j = 0; j < 2; j = j + 1) begin
                    axi_read_collect(rd_data, resp);
                    if (resp != 2'b00) begin
                           $fatal(1,
                               "Mixed outstanding read response error at window %0d: %0h",
                               mixed_win, resp);
                    end
                    if (rd_data != exp_read_win[j]) begin
                           $fatal(1,
                               "Mixed read mismatch w%0d s%0d got=%h exp=%h",
                               mixed_win, j, rd_data, exp_read_win[j]);
                    end
                end
            end
            $display("[TB] mixed outstanding read/write windows passed.");

            // 7) 最终一致性扫读（热点集合）
            test_stage = 34;
            for (i = 0; i < 4; i = i + 1) begin
                addr = CacheableBase + ADDRW'(i * STRBW);
                axi_read(addr, rd_data, lat);
                if (rd_data != exp_mem[word_idx(addr)]) begin
                    $fatal(1, "Final sweep mismatch idx=%0d got=%h exp=%h",
                           i, rd_data, exp_mem[word_idx(addr)]);
                end
            end
            $display("[TB] final sweep passed (hot-set 4 words).");

            $display("[TB] axi_lite_wb_cache large-scale outstanding test passed.");
            test_stage = 99;
        end

        repeat (5) @(posedge clk);
        $finish;
    end

endmodule
