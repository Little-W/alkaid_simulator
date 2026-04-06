        task automatic case_random_outstanding_reads;
            integer round;
            logic [31:0] rnd;
            logic [31:0] addr0;
            logic [31:0] addr1;
            logic [31:0] addr2;
            logic [31:0] addr3;
            logic [31:0] issue0;
            logic [31:0] issue1;
            logic [31:0] issue2;
            logic [31:0] issue3;
            logic [4:0] rd0;
            logic [4:0] rd1;
            logic [4:0] rd2;
            logic [4:0] rd3;
            logic [`COMMIT_ID_WIDTH-1:0] cid0;
            logic [`COMMIT_ID_WIDTH-1:0] cid1;
            logic [`COMMIT_ID_WIDTH-1:0] cid2;
            logic [`COMMIT_ID_WIDTH-1:0] cid3;
            integer idx0;
            integer idx1;
            integer idx2;
            integer idx3;
            integer timeout;
            begin
                log_case_start("random outstanding read bursts (1000 rounds)");
                clear_req();
                rd_issue_count = 0;
                rd_resp_count = 0;
                rd_seen_mask = '0;
                wait_for_downstream_idle();
                while (lsu_bus.reg_we_o === 1'b1) begin
                    @(posedge clk);
                end
                repeat (2) @(posedge clk);
                for (round = 0; round < RandomOutstandingRounds; round = round + 1) begin
                    next_rand(rnd);
                    idx0 = int'(rnd % OutstandingWorkingWords);
                    next_rand(rnd);
                    idx1 = int'(rnd % OutstandingWorkingWords);
                    next_rand(rnd);
                    idx2 = int'(rnd % OutstandingWorkingWords);
                    next_rand(rnd);
                    idx3 = int'(rnd % OutstandingWorkingWords);

                    addr0 = make_addr(idx0);
                    addr1 = make_addr(idx1);
                    addr2 = make_addr(idx2);
                    addr3 = make_addr(idx3);

                    if (round < 2) begin
                        $display("[CASE] round %0d addrs: %h %h %h %h",
                                 round,
                                 addr0,
                                 addr1,
                                 addr2,
                                 addr3);
                    end

                    rd0 = 5'((round + 0) & 5'h1f);
                    rd1 = 5'((round + 1) & 5'h1f);
                    rd2 = 5'((round + 2) & 5'h1f);
                    rd3 = 5'((round + 3) & 5'h1f);

                    cid0 = `COMMIT_ID_WIDTH'((round + 0) & 7);
                    cid1 = `COMMIT_ID_WIDTH'((round + 1) & 7);
                    cid2 = `COMMIT_ID_WIDTH'((round + 2) & 7);
                    cid3 = `COMMIT_ID_WIDTH'((round + 3) & 7);

                    rd_exp_data[0] = exp_mem[idx0];
                    rd_exp_data[1] = exp_mem[idx1];
                    rd_exp_data[2] = exp_mem[idx2];
                    rd_exp_data[3] = exp_mem[idx3];

                    rd_exp_mem_addr[0] = addr0;
                    rd_exp_mem_addr[1] = addr1;
                    rd_exp_mem_addr[2] = addr2;
                    rd_exp_mem_addr[3] = addr3;

                    rd_exp_addr[0] = rd0;
                    rd_exp_addr[1] = rd1;
                    rd_exp_addr[2] = rd2;
                    rd_exp_addr[3] = rd3;

                    rd_exp_cid[0] = cid0;
                    rd_exp_cid[1] = cid1;
                    rd_exp_cid[2] = cid2;
                    rd_exp_cid[3] = cid3;

                    rd_issue_count = 4;
                    rd_resp_count = 0;
                    rd_seen_mask = '0;

                    lsu_bus.issue_load_burst4(
                        '{
                            addr: addr0,
                            rd: rd0,
                            cid: cid0,
                            lb: 1'b0,
                            lh: 1'b0,
                            lw: 1'b1,
                            lbu: 1'b0,
                            lhu: 1'b0
                        },
                        '{
                            addr: addr1,
                            rd: rd1,
                            cid: cid1,
                            lb: 1'b0,
                            lh: 1'b0,
                            lw: 1'b1,
                            lbu: 1'b0,
                            lhu: 1'b0
                        },
                        '{
                            addr: addr2,
                            rd: rd2,
                            cid: cid2,
                            lb: 1'b0,
                            lh: 1'b0,
                            lw: 1'b1,
                            lbu: 1'b0,
                            lhu: 1'b0
                        },
                        '{
                            addr: addr3,
                            rd: rd3,
                            cid: cid3,
                            lb: 1'b0,
                            lh: 1'b0,
                            lw: 1'b1,
                            lbu: 1'b0,
                            lhu: 1'b0
                        },
                        issue0,
                        issue1,
                        issue2,
                        issue3
                    );

                    rd_issue_cycle[0] = issue0;
                    rd_issue_cycle[1] = issue1;
                    rd_issue_cycle[2] = issue2;
                    rd_issue_cycle[3] = issue3;

                    timeout = 0;
                    while ((rd_resp_count < rd_issue_count) && timeout < 4000) begin
                        @(posedge clk);
                        timeout = timeout + 1;
                    end
                    if (rd_resp_count != rd_issue_count) begin
                        $fatal(1, "random outstanding round %0d timeout", round);
                    end

                    wait_for_downstream_idle();
                    while (lsu_bus.reg_we_o === 1'b1) begin
                        @(posedge clk);
                    end
                    repeat (2) @(posedge clk);

                    rd_issue_count = 0;
                    rd_resp_count = 0;
                    rd_seen_mask = '0;

                    if ((round % 200) == 199) begin
                        $display("[CASE] random outstanding progress %0d/%0d",
                                 round + 1,
                                 RandomOutstandingRounds);
                    end
                end
                log_case_pass("random outstanding read bursts (1000 rounds)");
            end
        endtask
