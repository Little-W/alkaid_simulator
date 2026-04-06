        task automatic case_read_replacement_pressure;
            integer i;
            logic [31:0] addr;
            logic [4:0] rd;
            logic [`COMMIT_ID_WIDTH-1:0] cid;
            begin
                log_case_start("read replacement pressure");
                for (i = 0; i < 5; i = i + 1) begin
                    addr = CacheBaseAddr + (32'(i) * CacheSetStride);
                    rd = 5'(i + 8);
                    cid = `COMMIT_ID_WIDTH'(i + 1);
                    expect_load_refill(addr, rd, cid, exp_mem[mem_idx(addr)], "same-set refill");
                end
                expect_load_refill(CacheBaseAddr,
                                   5'd31,
                                   `COMMIT_ID_WIDTH'(6),
                                   exp_mem[mem_idx(CacheBaseAddr)],
                                   "same-set eviction check");
                log_case_pass("read replacement pressure");
            end
        endtask
