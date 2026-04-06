        task automatic case_random_read_write_regression;
            integer round;
            logic [31:0] rnd;
            logic [31:0] addr;
            logic [31:0] data;
            logic [3:0] wmask;
            logic [4:0] rd;
            logic [`COMMIT_ID_WIDTH-1:0] cid;
            integer word_idx;
            begin
                log_case_start("random read/write regression (1000 rounds)");
                for (round = 0; round < RandomRWRounds; round = round + 1) begin
                    next_rand(rnd);
                    word_idx = int'(rnd % RandomWorkingWords);
                    addr = make_addr(word_idx);
                    rd = 5'((round + word_idx) & 5'h1f);
                    cid = `COMMIT_ID_WIDTH'((round + word_idx) & 7);

                    if (rnd[0]) begin
                        check_word_read(addr, rd, cid, $sformatf("random read addr=%h idx=%0d", addr, word_idx));
                    end else begin
                        next_rand(data);
                        wmask = 4'hF;
                        expect_store_writethrough(addr, data, wmask, cid, $sformatf("random write addr=%h idx=%0d", addr, word_idx));
                        check_word_read(addr, rd, cid, $sformatf("random write readback addr=%h idx=%0d", addr, word_idx));
                    end

                    if ((round % 200) == 199) begin
                        $display("[CASE] random read/write progress %0d/%0d", round + 1, RandomRWRounds);
                    end
                end
                log_case_pass("random read/write regression (1000 rounds)");
            end
        endtask
