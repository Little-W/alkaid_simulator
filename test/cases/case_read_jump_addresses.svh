        task automatic case_read_jump_addresses;
            integer i;
            integer word_idx;
            logic [31:0] addr;
            logic [4:0] rd;
            logic [`COMMIT_ID_WIDTH-1:0] cid;
            begin
                log_case_start("read jump addresses");
                for (i = 0; i < JumpScanCount; i = i + 1) begin
                    addr = JumpBaseAddr + (32'(i) * JumpStride);
                    word_idx = mem_idx(addr);
                    rd = 5'(i);
                    cid = `COMMIT_ID_WIDTH'(i);
                    expect_load_refill(addr, rd, cid, exp_mem[word_idx], "jump read");
                    if ((i % 16) == 15) begin
                        $display("[CASE] read jump addresses progress %0d/%0d", i + 1, JumpScanCount);
                    end
                end
                log_case_pass("read jump addresses");
            end
        endtask
