        task automatic case_read_contiguous;
            integer line;
            integer word;
            integer base_word;
            logic [31:0] addr;
            logic [4:0] rd;
            logic [`COMMIT_ID_WIDTH-1:0] cid;
            begin
                log_case_start("read contiguous addresses");
                for (line = 0; line < (ContigScanWords / CacheWordsPerLine); line = line + 1) begin
                    base_word = line * CacheWordsPerLine;
                    addr = make_addr(base_word);
                    rd = 5'(base_word);
                    cid = `COMMIT_ID_WIDTH'(line);
                    expect_load_refill(addr, rd, cid, exp_mem[base_word], "contiguous refill");

                    for (word = 1; word < CacheWordsPerLine; word = word + 1) begin
                        addr = make_addr(base_word + word);
                        rd = 5'(base_word + word);
                        cid = `COMMIT_ID_WIDTH'(base_word + word);
                        expect_load_hit(addr, rd, cid, exp_mem[base_word + word]);
                    end
                end
                log_case_pass("read contiguous addresses");
            end
        endtask
