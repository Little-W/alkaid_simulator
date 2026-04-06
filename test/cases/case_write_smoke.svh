        task automatic case_write_smoke;
            integer i;
            logic [31:0] rnd;
            logic [31:0] addr;
            logic [31:0] data;
            logic [3:0] wmask;
            logic [4:0] rd;
            logic [`COMMIT_ID_WIDTH-1:0] cid;
            begin
                log_case_start("write smoke with random data");
                for (i = 0; i < WriteSmokeCount; i = i + 1) begin
                    next_rand(rnd);
                    addr = make_addr(int'(rnd % RandomWorkingWords));
                    next_rand(data);
                    wmask = 4'hF;
                    rd = 5'(i + 4);
                    cid = `COMMIT_ID_WIDTH'(i);
                    expect_store_writethrough(addr, data, wmask, cid, "write smoke");
                    check_word_read(addr, rd, cid, "write smoke readback");
                end
                log_case_pass("write smoke with random data");
            end
        endtask
